#!/usr/bin/env python3
"""Manual GTFS import script. Run inside Docker: docker compose exec api python scripts/import_gtfs.py"""

import asyncio
import logging
import sys

logging.basicConfig(level=logging.INFO, format="%(asctime)s [%(levelname)s] %(message)s")

# Add parent dir to path for imports
sys.path.insert(0, "/code")


async def main():
    from app.models.gtfs import Base
    from app.database import engine
    from app.services.gtfs_importer import run_import

    # Create tables if they don't exist
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)

    counts = await run_import()
    print(f"\nImport complete: {counts}")


if __name__ == "__main__":
    asyncio.run(main())
