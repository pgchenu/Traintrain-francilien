"""GTFS importer: download ZIP, parse, bulk insert into PostgreSQL."""

import csv
import io
import json
import logging
import tempfile
import time
import zipfile
from datetime import date, datetime, timedelta

import httpx
from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncSession

from app.database import async_session

logger = logging.getLogger(__name__)

GTFS_URL = "https://eu.ftp.opendatasoft.com/stif/GTFS/IDFM-gtfs.zip"

# Keep services for the next 30 days
WINDOW_DAYS = 30


async def run_import():
    """Full GTFS import pipeline."""
    start = time.time()
    logger.info("GTFS import starting")

    # 1. Download ZIP
    zip_path = await _download_gtfs()

    # 2. Parse and insert
    async with async_session() as db:
        counts = await _parse_and_insert(db, zip_path)

    duration = time.time() - start
    logger.info(f"GTFS import complete in {duration:.1f}s: {counts}")

    # 3. Record metadata
    async with async_session() as db:
        await db.execute(
            text(
                "INSERT INTO gtfs_import_meta (imported_at, feed_date, row_counts, duration_sec) "
                "VALUES (:ts, :fd, :rc, :dur)"
            ),
            {
                "ts": datetime.utcnow().isoformat(),
                "fd": date.today(),
                "rc": json.dumps(counts),
                "dur": round(duration, 1),
            },
        )
        await db.commit()

    return counts


async def _download_gtfs() -> str:
    """Download GTFS ZIP to a temp file. Returns path."""
    logger.info(f"Downloading GTFS from {GTFS_URL}")
    tmp = tempfile.NamedTemporaryFile(suffix=".zip", delete=False)
    async with httpx.AsyncClient(timeout=300.0, follow_redirects=True) as client:
        async with client.stream("GET", GTFS_URL) as resp:
            resp.raise_for_status()
            total = 0
            async for chunk in resp.aiter_bytes(chunk_size=1024 * 1024):
                tmp.write(chunk)
                total += len(chunk)
    tmp.close()
    logger.info(f"Downloaded {total / 1024 / 1024:.1f} MB to {tmp.name}")
    return tmp.name


async def _parse_and_insert(db: AsyncSession, zip_path: str) -> dict:
    """Parse GTFS ZIP and bulk insert into staging tables then swap."""
    counts = {}

    with zipfile.ZipFile(zip_path) as zf:
        # Step 1: Parse routes (all IDF)
        routes = _parse_routes(zf)
        kept_route_ids = set(routes.keys())
        counts["routes"] = len(routes)
        logger.info(f"Parsed {len(routes)} routes")

        # Step 2: Parse calendar_dates → active service_ids for next 30 days
        active_services, calendar_dates_rows = _parse_calendar_dates(zf)
        calendar_rows = _parse_calendar(zf)
        # Extend active services from calendar.txt
        today = date.today()
        window_end = today + timedelta(days=WINDOW_DAYS)
        for row in calendar_rows:
            sd = _parse_date(row["start_date"])
            ed = _parse_date(row["end_date"])
            if ed >= today and sd <= window_end:
                active_services.add(row["service_id"])
        logger.info(f"Active services (30d window): {len(active_services)}")

        # Step 3: Parse trips → keep those matching routes & services
        trips, kept_trip_ids = _parse_trips(zf, kept_route_ids, active_services)
        counts["trips"] = len(trips)
        logger.info(f"Kept {len(trips)} trips from {len(kept_route_ids)} routes")

        # Step 4: Parse stops (all)
        stops = _parse_stops(zf)
        counts["stops"] = len(stops)
        logger.info(f"Parsed {len(stops)} stops")

        # Step 5: Stream stop_times → keep those matching kept trips
        stop_times = _parse_stop_times(zf, kept_trip_ids)
        counts["stop_times"] = len(stop_times)
        logger.info(f"Kept {len(stop_times)} stop_times")

    # Insert into DB (truncate + bulk insert)
    await _bulk_insert(db, routes, trips, stops, stop_times, calendar_rows, calendar_dates_rows)

    return counts


def _parse_routes(zf: zipfile.ZipFile) -> dict:
    """Parse routes.txt → {route_id: row_dict}."""
    routes = {}
    with zf.open("routes.txt") as f:
        reader = csv.DictReader(io.TextIOWrapper(f, encoding="utf-8-sig"))
        for row in reader:
            routes[row["route_id"]] = {
                "route_id": row["route_id"],
                "route_short_name": row.get("route_short_name", ""),
                "route_long_name": row.get("route_long_name", ""),
                "route_type": int(row.get("route_type", 0)),
                "route_color": row.get("route_color", ""),
            }
    return routes


def _parse_calendar(zf: zipfile.ZipFile) -> list[dict]:
    """Parse calendar.txt."""
    try:
        with zf.open("calendar.txt") as f:
            reader = csv.DictReader(io.TextIOWrapper(f, encoding="utf-8-sig"))
            return list(reader)
    except KeyError:
        return []


def _parse_calendar_dates(zf: zipfile.ZipFile) -> tuple[set, list]:
    """Parse calendar_dates.txt → (active_service_ids, all_rows)."""
    active = set()
    rows = []
    today = date.today()
    window_end = today + timedelta(days=WINDOW_DAYS)

    with zf.open("calendar_dates.txt") as f:
        reader = csv.DictReader(io.TextIOWrapper(f, encoding="utf-8-sig"))
        for row in reader:
            d = _parse_date(row["date"])
            rows.append(row)
            if today <= d <= window_end and row["exception_type"] == "1":
                active.add(row["service_id"])
    return active, rows


def _parse_trips(zf: zipfile.ZipFile, route_ids: set, service_ids: set) -> tuple[list, set]:
    """Parse trips.txt → (kept_trips_list, kept_trip_ids_set)."""
    trips = []
    trip_ids = set()
    with zf.open("trips.txt") as f:
        reader = csv.DictReader(io.TextIOWrapper(f, encoding="utf-8-sig"))
        for row in reader:
            if row["route_id"] in route_ids and row["service_id"] in service_ids:
                trips.append({
                    "trip_id": row["trip_id"],
                    "route_id": row["route_id"],
                    "service_id": row["service_id"],
                    "trip_headsign": row.get("trip_headsign", ""),
                    "direction_id": int(row["direction_id"]) if row.get("direction_id") else None,
                })
                trip_ids.add(row["trip_id"])
    return trips, trip_ids


def _parse_stops(zf: zipfile.ZipFile) -> list[dict]:
    """Parse stops.txt → list of stop dicts."""
    stops = []
    with zf.open("stops.txt") as f:
        reader = csv.DictReader(io.TextIOWrapper(f, encoding="utf-8-sig"))
        for row in reader:
            stops.append({
                "stop_id": row["stop_id"],
                "stop_name": row.get("stop_name", ""),
                "stop_lat": float(row["stop_lat"]) if row.get("stop_lat") else None,
                "stop_lon": float(row["stop_lon"]) if row.get("stop_lon") else None,
                "parent_station": row.get("parent_station", ""),
            })
    return stops


def _parse_stop_times(zf: zipfile.ZipFile, trip_ids: set) -> list[dict]:
    """Stream stop_times.txt, keep only matching trip_ids."""
    stop_times = []
    with zf.open("stop_times.txt") as f:
        reader = csv.DictReader(io.TextIOWrapper(f, encoding="utf-8-sig"))
        for row in reader:
            if row["trip_id"] in trip_ids:
                stop_times.append({
                    "trip_id": row["trip_id"],
                    "stop_id": row["stop_id"],
                    "arrival_time": row.get("arrival_time", ""),
                    "departure_time": row.get("departure_time", ""),
                    "stop_sequence": int(row.get("stop_sequence", 0)),
                })
    return stop_times


async def _bulk_insert(
    db: AsyncSession,
    routes: dict,
    trips: list,
    stops: list,
    stop_times: list,
    calendar_rows: list,
    calendar_dates_rows: list,
):
    """Truncate tables and bulk insert all data."""
    # Truncate in correct order (foreign key safe)
    for table in [
        "gtfs_stop_times", "gtfs_trips", "gtfs_stops",
        "gtfs_routes", "gtfs_calendar_dates", "gtfs_calendar",
    ]:
        await db.execute(text(f"TRUNCATE TABLE {table} CASCADE"))

    # Routes
    if routes:
        await db.execute(
            text(
                "INSERT INTO gtfs_routes (route_id, route_short_name, route_long_name, route_type, route_color) "
                "VALUES (:route_id, :route_short_name, :route_long_name, :route_type, :route_color)"
            ),
            list(routes.values()),
        )

    # Stops
    BATCH = 10000
    for i in range(0, len(stops), BATCH):
        await db.execute(
            text(
                "INSERT INTO gtfs_stops (stop_id, stop_name, stop_lat, stop_lon, parent_station) "
                "VALUES (:stop_id, :stop_name, :stop_lat, :stop_lon, :parent_station)"
            ),
            stops[i : i + BATCH],
        )

    # Trips
    for i in range(0, len(trips), BATCH):
        await db.execute(
            text(
                "INSERT INTO gtfs_trips (trip_id, route_id, service_id, trip_headsign, direction_id) "
                "VALUES (:trip_id, :route_id, :service_id, :trip_headsign, :direction_id)"
            ),
            trips[i : i + BATCH],
        )

    # Stop times
    for i in range(0, len(stop_times), BATCH):
        await db.execute(
            text(
                "INSERT INTO gtfs_stop_times (trip_id, stop_id, arrival_time, departure_time, stop_sequence) "
                "VALUES (:trip_id, :stop_id, :arrival_time, :departure_time, :stop_sequence)"
            ),
            stop_times[i : i + BATCH],
        )

    # Calendar
    cal_inserts = []
    for row in calendar_rows:
        cal_inserts.append({
            "service_id": row["service_id"],
            "monday": row.get("monday") == "1",
            "tuesday": row.get("tuesday") == "1",
            "wednesday": row.get("wednesday") == "1",
            "thursday": row.get("thursday") == "1",
            "friday": row.get("friday") == "1",
            "saturday": row.get("saturday") == "1",
            "sunday": row.get("sunday") == "1",
            "start_date": _parse_date(row["start_date"]),
            "end_date": _parse_date(row["end_date"]),
        })
    if cal_inserts:
        for i in range(0, len(cal_inserts), BATCH):
            await db.execute(
                text(
                    "INSERT INTO gtfs_calendar "
                    "(service_id, monday, tuesday, wednesday, thursday, friday, saturday, sunday, start_date, end_date) "
                    "VALUES (:service_id, :monday, :tuesday, :wednesday, :thursday, :friday, :saturday, :sunday, :start_date, :end_date)"
                ),
                cal_inserts[i : i + BATCH],
            )

    # Calendar dates
    cd_inserts = []
    for row in calendar_dates_rows:
        cd_inserts.append({
            "service_id": row["service_id"],
            "date": _parse_date(row["date"]),
            "exception_type": int(row["exception_type"]),
        })
    if cd_inserts:
        for i in range(0, len(cd_inserts), BATCH):
            await db.execute(
                text(
                    "INSERT INTO gtfs_calendar_dates (service_id, date, exception_type) "
                    "VALUES (:service_id, :date, :exception_type) "
                    "ON CONFLICT (service_id, date) DO NOTHING"
                ),
                cd_inserts[i : i + BATCH],
            )

    await db.commit()
    logger.info("Bulk insert complete")


def _parse_date(s: str) -> date:
    """Parse YYYYMMDD to date."""
    return datetime.strptime(s, "%Y%m%d").date()
