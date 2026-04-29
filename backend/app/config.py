from pydantic_settings import BaseSettings


class Settings(BaseSettings):
    # API keys
    prim_api_key: str = ""

    # Database
    database_url: str = "postgresql+asyncpg://traintrain:devpassword@db:5432/traintrain"

    # JWT
    jwt_secret: str = "dev-secret-change-me"

    # Apple App Attest
    apple_team_id: str = ""
    apple_bundle_id: str = "com.pgche.traintrain-francilien"
    environment: str = "development"
    app_attest_bypass: bool = False

    # GTFS
    gtfs_cron_hour: int = 3

    model_config = {"env_file": ".env", "extra": "ignore"}

    def validate_production(self) -> None:
        if self.environment == "production" and self.app_attest_bypass:
            raise RuntimeError(
                "APP_ATTEST_BYPASS=true is forbidden in production"
            )


settings = Settings()
