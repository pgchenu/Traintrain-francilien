import asyncio
import logging
import sys
from contextlib import asynccontextmanager

# Configure logging
logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
    stream=sys.stdout,
)

from fastapi import FastAPI
from slowapi import _rate_limit_exceeded_handler
from slowapi.errors import RateLimitExceeded
from slowapi.middleware import SlowAPIMiddleware

from app.config import settings
from app.dependencies import get_proxy
from app.middleware.logging import AccessLogMiddleware
from app.middleware.rate_limit import limiter
from app.routers import attest, gtfs, health, navitia, prim

logger = logging.getLogger(__name__)


@asynccontextmanager
async def lifespan(app: FastAPI):
    settings.validate_production()

    # Create GTFS tables if DB is available
    db_available = False
    try:
        from app.database import engine
        from app.models.gtfs import Base
        async with engine.begin() as conn:
            await conn.run_sync(Base.metadata.create_all)
        db_available = True
    except Exception as e:
        logger.warning("DB not available, skipping GTFS setup: %s", e)

    # Trigger GTFS import at startup if DB is empty
    if db_available:
        try:
            from app.database import async_session
            from app.services.gtfs_importer import run_import
            from sqlalchemy import text
            async with async_session() as db:
                result = await db.execute(text("SELECT COUNT(*) FROM gtfs_trips"))
                count = result.scalar()
            if count == 0:
                logger.info("GTFS DB is empty — triggering initial import in background")
                asyncio.create_task(run_import())
        except Exception as e:
            logger.warning("GTFS startup import check failed: %s", e)

    # Start GTFS cron scheduler (production only, requires DB)
    scheduler = None
    if settings.environment == "production" and db_available:
        try:
            from apscheduler.schedulers.asyncio import AsyncIOScheduler
            from app.services.gtfs_importer import run_import

            scheduler = AsyncIOScheduler(timezone="Europe/Paris")
            scheduler.add_job(
                run_import,
                "cron",
                hour=settings.gtfs_cron_hour,
                minute=0,
                id="gtfs_import",
                misfire_grace_time=3600,
            )
            scheduler.start()
            logger.info("GTFS cron scheduled at %02d:00 Europe/Paris", settings.gtfs_cron_hour)
        except Exception as e:
            logger.warning("GTFS scheduler not started: %s", e)

    yield

    if scheduler:
        scheduler.shutdown(wait=False)
    await get_proxy().close()


app = FastAPI(
    title="Traintrain Francilien API",
    version="0.1.0",
    docs_url=None if settings.environment == "production" else "/docs",
    redoc_url=None if settings.environment == "production" else "/redoc",
    lifespan=lifespan,
)

app.state.limiter = limiter
app.add_exception_handler(RateLimitExceeded, _rate_limit_exceeded_handler)
app.add_middleware(SlowAPIMiddleware)
app.add_middleware(AccessLogMiddleware)

app.include_router(health.router)
app.include_router(attest.router)
app.include_router(navitia.router)
app.include_router(prim.router)
app.include_router(gtfs.router)
