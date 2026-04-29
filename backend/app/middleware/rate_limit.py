from slowapi import Limiter
from slowapi.util import get_remote_address
from starlette.requests import Request


def _key_func(request: Request) -> str:
    """Rate limit by device_id from JWT state, fallback to IP."""
    auth_state = getattr(request.state, "auth", None)
    if auth_state and isinstance(auth_state, dict):
        return auth_state.get("device_id", get_remote_address(request))
    return get_remote_address(request)


limiter = Limiter(key_func=_key_func)

# Rate limit strings
AUTHENTICATED_RATE = "120/minute"
UNAUTHENTICATED_RATE = "30/minute"
