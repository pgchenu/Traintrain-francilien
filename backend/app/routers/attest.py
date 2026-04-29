import logging
import secrets
import time

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel

from app.config import settings
from app.services.attest import verify_assertion, verify_attestation
from app.services.token import create_jwt

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/api/v1/attest")

# In-memory challenge store (TTL ~5min, sufficient for single instance)
_challenges: dict[str, float] = {}
_CHALLENGE_TTL = 300  # 5 minutes


class ChallengeResponse(BaseModel):
    nonce: str


class VerifyRequest(BaseModel):
    keyId: str
    attestation: str
    challenge: str


class TokenResponse(BaseModel):
    jwt: str
    expires_in: int


def _cleanup_challenges():
    """Remove expired challenges."""
    now = time.time()
    expired = [k for k, v in _challenges.items() if now - v > _CHALLENGE_TTL]
    for k in expired:
        del _challenges[k]


@router.post("/challenge", response_model=ChallengeResponse)
async def challenge():
    """Issue a random challenge nonce (no auth required)."""
    _cleanup_challenges()
    nonce = secrets.token_urlsafe(32)
    _challenges[nonce] = time.time()
    return ChallengeResponse(nonce=nonce)


@router.post("/verify", response_model=TokenResponse)
async def verify(body: VerifyRequest):
    """Verify App Attest attestation and issue JWT."""
    # Dev bypass
    if settings.environment == "development" and settings.app_attest_bypass:
        token, expires_in = create_jwt(body.keyId or "dev-key")
        return TokenResponse(jwt=token, expires_in=expires_in)

    # Validate challenge exists and is fresh
    issued_at = _challenges.pop(body.challenge, None)
    if issued_at is None:
        raise HTTPException(400, "Invalid or expired challenge")
    if time.time() - issued_at > _CHALLENGE_TTL:
        raise HTTPException(400, "Challenge expired")

    # Real App Attest verification
    try:
        kid_hash = verify_attestation(body.keyId, body.attestation, body.challenge)
    except ValueError as e:
        logger.warning("Attestation verification failed: %s", e)
        raise HTTPException(400, f"Attestation verification failed: {e}")

    token, expires_in = create_jwt(body.keyId)
    return TokenResponse(jwt=token, expires_in=expires_in)


@router.post("/assert", response_model=TokenResponse)
async def assert_token(body: VerifyRequest):
    """Refresh JWT via App Attest assertion."""
    if settings.environment == "development" and settings.app_attest_bypass:
        token, expires_in = create_jwt(body.keyId or "dev-key")
        return TokenResponse(jwt=token, expires_in=expires_in)

    # Validate challenge
    issued_at = _challenges.pop(body.challenge, None)
    if issued_at is None:
        raise HTTPException(400, "Invalid or expired challenge")
    if time.time() - issued_at > _CHALLENGE_TTL:
        raise HTTPException(400, "Challenge expired")

    # Real assertion verification
    try:
        kid_hash = verify_assertion(body.keyId, body.attestation, body.challenge)
    except ValueError as e:
        logger.warning("Assertion verification failed: %s", e)
        raise HTTPException(400, f"Assertion verification failed: {e}")

    token, expires_in = create_jwt(body.keyId)
    return TokenResponse(jwt=token, expires_in=expires_in)
