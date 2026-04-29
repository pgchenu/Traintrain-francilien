from fastapi import HTTPException, Request

from app.config import settings
from app.services.proxy import UpstreamProxy
from app.services.token import verify_jwt

_proxy: UpstreamProxy | None = None


def get_proxy() -> UpstreamProxy:
    global _proxy
    if _proxy is None:
        _proxy = UpstreamProxy(settings.prim_api_key)
    return _proxy


async def require_jwt(request: Request) -> dict:
    if settings.environment == "development" and settings.app_attest_bypass:
        return {"device_id": "dev-device"}

    token = request.headers.get("Authorization", "").removeprefix("Bearer ")
    if not token:
        raise HTTPException(401, "Missing authentication token")
    payload = verify_jwt(token)
    if not payload:
        raise HTTPException(401, "Invalid or expired token")
    return payload
