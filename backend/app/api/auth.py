from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException, Response, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.database import get_db
from app.models import User
from app.schemas.auth import LoginRequest, RegisterRequest, TokenResponse, UserOut, UserUpdate
from app.security.deps import get_current_user
from app.security.jwt_tokens import create_access_token
from app.security.passwords import hash_password
from app.utils import new_token, utcnow

router = APIRouter(prefix="/api/auth", tags=["auth"])


DEVICE_PHONE_PREFIX = "dev:"


def _normalize_phone(phone: str | None) -> str | None:
    if not phone:
        return None
    keep = "".join(ch for ch in phone if ch.isdigit() or ch == "+")
    return keep if len(keep.lstrip("+")) >= 5 else None


def _token_response(user: User) -> TokenResponse:
    token, expires_in = create_access_token(user.id)
    return TokenResponse(access_token=token, expires_in=expires_in, user=UserOut.from_user(user))


def _phone_variants(phone: str) -> list[str]:
    """Accounts made by older app versions may hold the number without "+" or with the 0 trunk prefix."""
    digits = phone.lstrip("+")
    out = [phone, digits, "+" + digits]
    if digits.startswith("996"):
        out.append("0" + digits[3:])
    return list(dict.fromkeys(out))


def _find_user(db: Session, phone: str | None, device_id: str | None) -> User | None:
    user = None
    if phone:
        user = db.scalar(select(User).where(User.phone == phone))
        if user is None:
            # Same person, number stored in another format: prefer the account that has Telegram linked.
            same = db.scalars(select(User).where(User.phone.in_(_phone_variants(phone)))).all()
            if same:
                user = max(same, key=lambda u: (bool(u.telegram_chat_id or u.emergency_contact_telegram_chat_id), u.id))
    if user is None and device_id:
        user = db.scalar(select(User).where(User.device_id == device_id).order_by(User.id.desc()))
        if user is None:
            user = db.scalar(select(User).where(User.phone == DEVICE_PHONE_PREFIX + device_id[:28]))
    return user


def _attach_identity(db: Session, user: User, phone: str | None, device_id: str | None) -> None:
    """A device-only account gets its real phone number once the user enters it (if the number is free)."""
    if device_id:
        user.device_id = device_id
    if phone and user.phone != phone and user.phone.startswith(DEVICE_PHONE_PREFIX):
        if db.scalar(select(User.id).where(User.phone == phone)) is None:
            user.phone = phone


def _new_user(phone: str | None, device_id: str | None, **fields) -> User:
    if not phone and not device_id:
        raise HTTPException(422, "Provide phone or device_id")
    return User(
        **fields,
        phone=phone or DEVICE_PHONE_PREFIX + device_id[:28],
        device_id=device_id,
        # No password sign-in any more: store an unusable random hash.
        password_hash=hash_password(new_token(24)),
    )


@router.post("/register", response_model=TokenResponse, status_code=status.HTTP_201_CREATED)
def register(body: RegisterRequest, response: Response, db: Session = Depends(get_db)) -> TokenResponse:
    """Passwordless upsert by phone (or device_id): a known account is updated and signed in, never a 409."""
    phone = _normalize_phone(body.phone)
    sent = body.model_fields_set
    data = body.model_dump(exclude={"password", "phone", "device_id", "pledge_accepted"})
    user = _find_user(db, phone, body.device_id)
    if user is None:
        user = _new_user(phone, body.device_id, **data)
        db.add(user)
    else:
        response.status_code = status.HTTP_200_OK
        for k, v in data.items():
            if k in sent or k == "name":
                setattr(user, k, v)
        _attach_identity(db, user, phone, body.device_id)
    if body.pledge_accepted and not user.pledge_accepted_at:
        user.pledge_accepted_at = utcnow()
    db.commit()
    db.refresh(user)
    return _token_response(user)


@router.post("/login", response_model=TokenResponse)
def login(body: LoginRequest, db: Session = Depends(get_db)) -> TokenResponse:
    """Passwordless: signs in by phone or device_id, creating the account on first use."""
    phone = _normalize_phone(body.phone)
    user = _find_user(db, phone, body.device_id)
    if user is None:
        user = _new_user(phone, body.device_id, name=body.name or "Hiker", language=body.language or "en")
        db.add(user)
    else:
        if body.name:
            user.name = body.name
        if body.language:
            user.language = body.language
        _attach_identity(db, user, phone, body.device_id)
    db.commit()
    db.refresh(user)
    return _token_response(user)


@router.get("/me", response_model=UserOut)
def me(user: User = Depends(get_current_user)) -> UserOut:
    return UserOut.from_user(user)


@router.patch("/me", response_model=UserOut)
def update_me(body: UserUpdate, user: User = Depends(get_current_user), db: Session = Depends(get_db)) -> UserOut:
    data = body.model_dump(exclude_unset=True)
    pledge = data.pop("pledge_accepted", None)
    for k, v in data.items():
        setattr(user, k, v)
    if pledge and not user.pledge_accepted_at:
        user.pledge_accepted_at = utcnow()
    db.commit()
    db.refresh(user)
    return UserOut.from_user(user)
