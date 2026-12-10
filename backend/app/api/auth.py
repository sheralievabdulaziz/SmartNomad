from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.database import get_db
from app.models import User
from app.schemas.auth import LoginRequest, RegisterRequest, TokenResponse, UserOut, UserUpdate
from app.security.deps import get_current_user
from app.security.jwt_tokens import create_access_token
from app.security.passwords import hash_password, verify_password
from app.utils import utcnow

router = APIRouter(prefix="/api/auth", tags=["auth"])


def _normalize_phone(phone: str) -> str:
    keep = "".join(ch for ch in phone if ch.isdigit() or ch == "+")
    return keep


def _token_response(user: User) -> TokenResponse:
    token, expires_in = create_access_token(user.id)
    return TokenResponse(access_token=token, expires_in=expires_in, user=UserOut.from_user(user))


@router.post("/register", response_model=TokenResponse, status_code=status.HTTP_201_CREATED)
def register(body: RegisterRequest, db: Session = Depends(get_db)) -> TokenResponse:
    phone = _normalize_phone(body.phone)
    if db.scalar(select(User).where(User.phone == phone)):
        raise HTTPException(status.HTTP_409_CONFLICT, "Phone already registered")
    data = body.model_dump(exclude={"password", "phone", "pledge_accepted"})
    user = User(**data, phone=phone, password_hash=hash_password(body.password))
    if body.pledge_accepted:
        user.pledge_accepted_at = utcnow()
    db.add(user)
    db.commit()
    db.refresh(user)
    return _token_response(user)


@router.post("/login", response_model=TokenResponse)
def login(body: LoginRequest, db: Session = Depends(get_db)) -> TokenResponse:
    user = db.scalar(select(User).where(User.phone == _normalize_phone(body.phone)))
    if user is None or not verify_password(body.password, user.password_hash):
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Invalid phone or password")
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
