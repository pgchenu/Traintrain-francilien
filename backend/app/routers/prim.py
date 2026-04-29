from fastapi import APIRouter, Depends, Request, Response

from app.dependencies import get_proxy, require_jwt
from app.middleware.rate_limit import AUTHENTICATED_RATE, limiter
from app.services.proxy import UpstreamProxy

router = APIRouter(prefix="/api/v1/prim")


def _make_response(content: bytes, status: int, cache_hit: bool) -> Response:
    return Response(
        content=content,
        status_code=status,
        media_type="application/json",
        headers={"X-Cache": "HIT" if cache_hit else "MISS"},
    )


@router.get("/stop-monitoring")
@limiter.limit(AUTHENTICATED_RATE)
async def stop_monitoring(
    request: Request,
    proxy: UpstreamProxy = Depends(get_proxy),
    _auth: dict = Depends(require_jwt),
):
    content, status, hit = await proxy.proxy_prim(
        "stop-monitoring", dict(request.query_params)
    )
    return _make_response(content, status, hit)


@router.get("/general-message")
@limiter.limit(AUTHENTICATED_RATE)
async def general_message(
    request: Request,
    proxy: UpstreamProxy = Depends(get_proxy),
    _auth: dict = Depends(require_jwt),
):
    content, status, hit = await proxy.proxy_prim(
        "general-message", dict(request.query_params)
    )
    return _make_response(content, status, hit)
