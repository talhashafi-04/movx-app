from functools import lru_cache
from pathlib import Path

from pydantic import Field
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    """All configuration comes from the environment (or a .env file). See deploy/.env.example."""

    model_config = SettingsConfigDict(env_prefix="MOVX_", env_file=".env", extra="ignore")

    database_url: str = "sqlite:///./movx.db"
    jwt_secret: str = Field(default="dev-only-change-me", min_length=16)
    access_token_minutes: int = 15
    refresh_token_days: int = 30
    media_dir: Path = Path("./media")
    cors_origins: list[str] = []
    # Largest frames upload accepted, in MB. A 150-frame delivery window is usually 5 to 15 MB.
    max_frames_upload_mb: int = 80
    login_attempts_per_minute: int = 10
    # Phones older than this get 426 on every API call and are told to update (FR-M6-09). Empty: no check.
    # 1.16+ phones send their version as X-Movx-App; older phones send none, so they count as too old once set.
    min_app_version: str = ""
    environment: str = "development"  # "production" refuses the default secret

    @property
    def is_production(self) -> bool:
        return self.environment == "production"


@lru_cache
def get_settings() -> Settings:
    s = Settings()
    if s.is_production and s.jwt_secret == "dev-only-change-me":
        raise RuntimeError("Set MOVX_JWT_SECRET to a long random value in production.")
    return s
