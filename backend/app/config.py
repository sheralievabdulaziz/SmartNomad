"""Application settings loaded from environment variables / `.env`.

Every secret has an empty default so the app always starts in a safe
DEMO configuration; nothing secret is ever committed to the repository.
"""
from __future__ import annotations

import secrets
from functools import lru_cache

from pydantic import AliasChoices, Field
from pydantic_settings import BaseSettings, SettingsConfigDict

_EPHEMERAL_SECRET = secrets.token_urlsafe(48)


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", env_file_encoding="utf-8", extra="ignore")

    # --- general ---
    app_name: str = "Safe Trek KG"
    environment: str = "development"
    public_base_url: str = "http://localhost:8000"
    database_url: str = "sqlite:///./safetrek.db"
    seed_on_startup: bool = True

    # --- auth ---
    jwt_secret: str = ""
    jwt_algorithm: str = "HS256"
    jwt_expire_minutes: int = 60 * 24 * 7

    # --- rescue dashboard ---
    rescue_password: str = ""
    rescue_session_hours: int = 12

    # --- scheduler / safety engine (all times are UTC) ---
    scheduler_enabled: bool = True
    scheduler_interval_seconds: int = 60
    overdue_grace_minutes: int = 0
    level2_delay_minutes: int = 30
    level3_delay_minutes: int = 30
    # Signal Checkpoints: minutes after a gate's expected time before the segment-overdue alert fires.
    checkpoint_grace_minutes: int = 15

    # --- demo mode ---
    demo_mode_enabled: bool = True
    # 60  => 1 real minute == 1 simulated hour ("1 hour = 1 minute")
    # 12  => 5 real seconds == 1 simulated minute ("1 minute = 5 seconds")
    demo_time_scale: float = 60.0
    demo_tick_seconds: int = 5
    # Demo trips only log notifications. Set true to really deliver demo alerts to linked
    # Telegram chats / your own rescue test channel during a live presentation.
    demo_send_telegram: bool = False

    # --- telegram ---
    telegram_bot_token: str = ""
    telegram_bot_username: str = "SafeTrekKGBot"
    # central rescue chat; TELEGRAM_CHAT_ID is accepted as an alias
    telegram_rescue_chat_id: str = Field(
        default="", validation_alias=AliasChoices("telegram_rescue_chat_id", "telegram_chat_id")
    )
    telegram_webhook_secret: str = ""
    telegram_polling: bool = False

    # --- SMS gateway (offline SOS fallback) ---
    # Shared secret for POST /api/sms/incoming (header X-SMS-Secret or ?secret=). Empty => open (demo).
    sms_webhook_secret: str = ""

    # --- LLM (optional; rule-based engine is used when key is empty) ---
    # auto => Gemini whenever LLM_API_KEY is set (and not "dummy"). Or force: anthropic / gemini.
    llm_provider: str = "auto"
    llm_api_key: str = ""
    llm_model: str = "claude-opus-5-5"
    gemini_model: str = "gemini-2.5-flash"
    # Used when the main model is overloaded (HTTP 429 / 5xx) — "The model is overloaded" is common.
    gemini_fallback_model: str = "gemini-2.5-flash-lite"
    gemini_api_url: str = "https://generativelanguage.googleapis.com/v1beta"
    llm_timeout_seconds: float = 30.0
    llm_max_tool_rounds: int = 4

    # --- weather ---
    open_meteo_url: str = "https://api.open-meteo.com/v1/forecast"
    weather_offline: bool = False
    weather_cache_minutes: int = 30

    cors_origins: list[str] = Field(default_factory=lambda: ["*"])

    @property
    def is_production(self) -> bool:
        return self.environment.lower() in ("production", "prod")

    @property
    def effective_jwt_secret(self) -> str:
        if self.jwt_secret.strip():
            return self.jwt_secret
        if self.is_production:
            # never sign tokens with a public default; tokens die on restart until JWT_SECRET is set
            return _EPHEMERAL_SECRET
        return "dev-only-insecure-secret-change-me-in-production"

    @property
    def effective_rescue_password(self) -> str | None:
        """None => dashboard login disabled (production without RESCUE_PASSWORD)."""
        if self.rescue_password.strip():
            return self.rescue_password
        return None if self.is_production else "rescue-demo"

    @property
    def telegram_enabled(self) -> bool:
        return bool(self.telegram_bot_token.strip())

    @property
    def llm_enabled(self) -> bool:
        """A real key is configured: not empty and not the "dummy" placeholder."""
        key = self.llm_api_key.strip()
        return bool(key) and key.lower() != "dummy"

    @property
    def effective_llm_provider(self) -> str:
        p = self.llm_provider.strip().lower()
        if p in ("gemini", "google"):
            return "gemini"
        if p == "auto":
            # Any real key means Gemini (Google AI Studio keys come as "AIza..." and "AQ...");
            # set LLM_PROVIDER=anthropic explicitly to use Claude instead.
            return "gemini" if self.llm_enabled else "none"
        return p

    @property
    def sqlalchemy_url(self) -> str:
        url = self.database_url
        # Render / Heroku style URLs
        if url.startswith("postgres://"):
            url = "postgresql+psycopg://" + url[len("postgres://"):]
        elif url.startswith("postgresql://"):
            url = "postgresql+psycopg://" + url[len("postgresql://"):]
        return url


@lru_cache
def get_settings() -> Settings:
    return Settings()
