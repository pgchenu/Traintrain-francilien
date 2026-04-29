import hashlib
import time

import jwt

from app.config import settings

JWT_ALGORITHM = "HS256"
JWT_EXPIRY_SECONDS = 86400  # 24h


def create_jwt(key_id: str) -> tuple[str, int]:
    """Create a signed JWT for an attested device. Returns (token, expires_in)."""
    now = int(time.time())
    payload = {
        "kid": hashlib.sha256(key_id.encode()).hexdigest()[:16],
        "sub": "traintrain-app",
        "iat": now,
        "exp": now + JWT_EXPIRY_SECONDS,
    }
    token = jwt.encode(payload, settings.jwt_secret, algorithm=JWT_ALGORITHM)
    return token, JWT_EXPIRY_SECONDS


def verify_jwt(token: str) -> dict | None:
    """Verify and decode a JWT. Returns payload or None."""
    try:
        return jwt.decode(token, settings.jwt_secret, algorithms=[JWT_ALGORITHM])
    except jwt.InvalidTokenError:
        return None
