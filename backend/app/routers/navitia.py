import re

from fastapi import APIRouter, Depends, HTTPException, Request, Response

from app.dependencies import get_proxy, require_jwt
from app.middleware.rate_limit import AUTHENTICATED_RATE, limiter
from app.services.proxy import UpstreamProxy

router = APIRouter(prefix="/api/v1/navitia")

# Validation patterns
STOP_AREA_RE = re.compile(r"^stop_area:IDFM:\d+$")
LINE_RE = re.compile(r"^line:IDFM:C\d+$")
ROUTE_RE = re.compile(r"^route:IDFM:[A-Za-z0-9:._-]+$")
VJ_RE = re.compile(r"^vehicle_journey:IDFM:.+$")


def _make_response(content: bytes, status: int, cache_hit: bool) -> Response:
    return Response(
        content=content,
        status_code=status,
        media_type="application/json",
        headers={"X-Cache": "HIT" if cache_hit else "MISS"},
    )


@router.get("/lines")
@limiter.limit(AUTHENTICATED_RATE)
async def lines(
    request: Request,
    proxy: UpstreamProxy = Depends(get_proxy),
    _auth: dict = Depends(require_jwt),
):
    content, status, hit = await proxy.proxy_navitia(
        "lines", dict(request.query_params)
    )
    return _make_response(content, status, hit)


@router.get("/lines/{line_id}/stop_areas")
@limiter.limit(AUTHENTICATED_RATE)
async def line_stop_areas(
    line_id: str,
    request: Request,
    proxy: UpstreamProxy = Depends(get_proxy),
    _auth: dict = Depends(require_jwt),
):
    if not LINE_RE.match(line_id):
        raise HTTPException(400, "Invalid line_id format")
    content, status, hit = await proxy.proxy_navitia(
        f"lines/{line_id}/stop_areas", dict(request.query_params)
    )
    return _make_response(content, status, hit)


@router.get("/lines/{line_id}/routes")
@limiter.limit(AUTHENTICATED_RATE)
async def line_routes(
    line_id: str,
    request: Request,
    proxy: UpstreamProxy = Depends(get_proxy),
    _auth: dict = Depends(require_jwt),
):
    if not LINE_RE.match(line_id):
        raise HTTPException(400, "Invalid line_id format")
    content, status, hit = await proxy.proxy_navitia(
        f"lines/{line_id}/routes", dict(request.query_params)
    )
    return _make_response(content, status, hit)


@router.get("/routes/{route_id}/stop_areas")
@limiter.limit(AUTHENTICATED_RATE)
async def route_stop_areas(
    route_id: str,
    request: Request,
    proxy: UpstreamProxy = Depends(get_proxy),
    _auth: dict = Depends(require_jwt),
):
    if not ROUTE_RE.match(route_id):
        raise HTTPException(400, "Invalid route_id format")
    content, status, hit = await proxy.proxy_navitia(
        f"routes/{route_id}/stop_areas", dict(request.query_params)
    )
    return _make_response(content, status, hit)


@router.get("/stop_areas/{stop_area_id}/departures")
@limiter.limit(AUTHENTICATED_RATE)
async def departures(
    stop_area_id: str,
    request: Request,
    proxy: UpstreamProxy = Depends(get_proxy),
    _auth: dict = Depends(require_jwt),
):
    if not STOP_AREA_RE.match(stop_area_id):
        raise HTTPException(400, "Invalid stop_area_id format")
    content, status, hit = await proxy.proxy_navitia(
        f"stop_areas/{stop_area_id}/departures", dict(request.query_params)
    )
    return _make_response(content, status, hit)


@router.get("/vehicle_journeys/{vj_id}")
@limiter.limit(AUTHENTICATED_RATE)
async def vehicle_journey(
    vj_id: str,
    request: Request,
    proxy: UpstreamProxy = Depends(get_proxy),
    _auth: dict = Depends(require_jwt),
):
    if not VJ_RE.match(vj_id):
        raise HTTPException(400, "Invalid vehicle_journey id format")
    content, status, hit = await proxy.proxy_navitia(
        f"vehicle_journeys/{vj_id}", dict(request.query_params)
    )
    return _make_response(content, status, hit)
