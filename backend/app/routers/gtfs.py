import json

from fastapi import APIRouter, Depends, HTTPException, Query, Request
from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncSession

from app.database import get_db
from app.dependencies import require_jwt
from app.middleware.rate_limit import AUTHENTICATED_RATE, limiter

router = APIRouter(prefix="/api/v1/gtfs")


@router.get("/departures")
@limiter.limit(AUTHENTICATED_RATE)
async def departures(
    request: Request,
    stop_id: str = Query(..., description="stop_area:IDFM:xxxxx"),
    date: str = Query(..., description="YYYYMMDD"),
    line_id: str | None = Query(None, description="IDFM:Cxxxxx"),
    db: AsyncSession = Depends(get_db),
    _auth: dict = Depends(require_jwt),
):
    """Grille horaire filtree par arret, date, et optionnellement ligne."""
    # Convert date string to date object for query
    try:
        from datetime import datetime as dt
        query_date = dt.strptime(date, "%Y%m%d").date()
    except ValueError:
        raise HTTPException(400, "Invalid date format, expected YYYYMMDD")

    # Extract numeric stop area id for parent_station matching
    # stop_id can be "stop_area:IDFM:43047" → parent_station "monomodalStopPlace:43047"
    stop_area_num = stop_id.split(":")[-1] if ":" in stop_id else stop_id

    sql = """
        SELECT st.departure_time, t.trip_headsign, t.trip_id, t.route_id, t.direction_id
        FROM gtfs_stop_times st
        JOIN gtfs_trips t ON st.trip_id = t.trip_id
        LEFT JOIN gtfs_calendar_dates cd
            ON t.service_id = cd.service_id AND cd.date = :query_date
        LEFT JOIN gtfs_calendar cal
            ON t.service_id = cal.service_id
        WHERE st.stop_id IN (
            SELECT stop_id FROM gtfs_stops
            WHERE parent_station LIKE '%' || :stop_num || '%'
               OR stop_id LIKE '%' || :stop_num || '%'
        )
        AND (
            (cd.exception_type = 1)
            OR (
                cal.service_id IS NOT NULL
                AND cal.start_date <= :query_date
                AND cal.end_date >= :query_date
                AND cd.exception_type IS DISTINCT FROM 2
                AND CASE EXTRACT(DOW FROM CAST(:query_date AS date))
                    WHEN 0 THEN cal.sunday
                    WHEN 1 THEN cal.monday
                    WHEN 2 THEN cal.tuesday
                    WHEN 3 THEN cal.wednesday
                    WHEN 4 THEN cal.thursday
                    WHEN 5 THEN cal.friday
                    WHEN 6 THEN cal.saturday
                END = true
            )
        )
    """
    params = {"stop_num": stop_area_num, "query_date": query_date}

    if line_id:
        sql += " AND t.route_id = :line_id"
        params["line_id"] = line_id

    sql += " ORDER BY st.departure_time"

    result = await db.execute(text(sql), params)
    rows = result.fetchall()

    return {
        "stop_id": stop_id,
        "date": date,
        "departures": [
            {
                "departure_time": row[0],
                "headsign": row[1],
                "trip_id": row[2],
                "route_id": row[3],
                "direction_id": row[4],
            }
            for row in rows
        ],
    }


@router.get("/trip/{trip_id}/stop_times")
@limiter.limit(AUTHENTICATED_RATE)
async def trip_stop_times(
    trip_id: str,
    request: Request,
    db: AsyncSession = Depends(get_db),
    _auth: dict = Depends(require_jwt),
):
    """Itineraire complet d'un train."""
    # Get trip info
    trip_result = await db.execute(
        text("SELECT trip_id, route_id, trip_headsign FROM gtfs_trips WHERE trip_id = :tid"),
        {"tid": trip_id},
    )
    trip = trip_result.fetchone()
    if not trip:
        raise HTTPException(404, "Trip not found")

    # Get stop times with stop names
    result = await db.execute(
        text("""
            SELECT st.stop_id, s.stop_name, st.departure_time, st.stop_sequence
            FROM gtfs_stop_times st
            JOIN gtfs_stops s ON st.stop_id = s.stop_id
            WHERE st.trip_id = :tid
            ORDER BY st.stop_sequence
        """),
        {"tid": trip_id},
    )
    rows = result.fetchall()

    return {
        "trip_id": trip[0],
        "route_id": trip[1],
        "headsign": trip[2],
        "stops": [
            {
                "stop_id": row[0],
                "stop_name": row[1],
                "departure_time": row[2],
                "stop_sequence": row[3],
            }
            for row in rows
        ],
    }


@router.get("/stops")
@limiter.limit(AUTHENTICATED_RATE)
async def stops_by_line(
    request: Request,
    line_id: str = Query(..., description="Route ID, e.g. IDFM:C01742"),
    db: AsyncSession = Depends(get_db),
    _auth: dict = Depends(require_jwt),
):
    """Tous les arrets d'une ligne."""
    result = await db.execute(
        text("""
            SELECT DISTINCT s.stop_id, s.stop_name, s.stop_lat, s.stop_lon
            FROM gtfs_stops s
            JOIN gtfs_stop_times st ON s.stop_id = st.stop_id
            JOIN gtfs_trips t ON st.trip_id = t.trip_id
            WHERE t.route_id = :line_id
            ORDER BY s.stop_name
        """),
        {"line_id": line_id},
    )
    rows = result.fetchall()

    return {
        "line_id": line_id,
        "stops": [
            {
                "stop_id": row[0],
                "stop_name": row[1],
                "lat": row[2],
                "lon": row[3],
            }
            for row in rows
        ],
    }


@router.get("/status")
@limiter.limit(AUTHENTICATED_RATE)
async def status(
    request: Request,
    db: AsyncSession = Depends(get_db),
    _auth: dict = Depends(require_jwt),
):
    """Metadonnees du dernier import GTFS."""
    result = await db.execute(
        text("SELECT imported_at, feed_date, row_counts, duration_sec FROM gtfs_import_meta ORDER BY id DESC LIMIT 1")
    )
    row = result.fetchone()
    if not row:
        return {"last_import": None, "feed_date": None, "rows": {}, "duration_seconds": 0}

    return {
        "last_import": row[0],
        "feed_date": str(row[1]) if row[1] else None,
        "rows": json.loads(row[2]) if row[2] else {},
        "duration_seconds": row[3],
    }
