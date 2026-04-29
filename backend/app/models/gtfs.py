from sqlalchemy import Boolean, Column, Date, Double, Integer, String, Text
from sqlalchemy.orm import DeclarativeBase


class Base(DeclarativeBase):
    pass


class GtfsRoute(Base):
    __tablename__ = "gtfs_routes"

    route_id = Column(Text, primary_key=True)
    route_short_name = Column(Text)
    route_long_name = Column(Text)
    route_type = Column(Integer)
    route_color = Column(Text)


class GtfsStop(Base):
    __tablename__ = "gtfs_stops"

    stop_id = Column(Text, primary_key=True)
    stop_name = Column(Text, nullable=False)
    stop_lat = Column(Double)
    stop_lon = Column(Double)
    parent_station = Column(Text, index=True)


class GtfsTrip(Base):
    __tablename__ = "gtfs_trips"

    trip_id = Column(Text, primary_key=True)
    route_id = Column(Text, nullable=False, index=True)
    service_id = Column(Text, nullable=False, index=True)
    trip_headsign = Column(Text)
    direction_id = Column(Integer)


class GtfsStopTime(Base):
    __tablename__ = "gtfs_stop_times"

    id = Column(Integer, primary_key=True, autoincrement=True)
    trip_id = Column(Text, nullable=False, index=True)
    stop_id = Column(Text, nullable=False)
    arrival_time = Column(Text)
    departure_time = Column(Text, nullable=False)
    stop_sequence = Column(Integer, nullable=False)


class GtfsCalendar(Base):
    __tablename__ = "gtfs_calendar"

    service_id = Column(Text, primary_key=True)
    monday = Column(Boolean)
    tuesday = Column(Boolean)
    wednesday = Column(Boolean)
    thursday = Column(Boolean)
    friday = Column(Boolean)
    saturday = Column(Boolean)
    sunday = Column(Boolean)
    start_date = Column(Date)
    end_date = Column(Date)


class GtfsCalendarDate(Base):
    __tablename__ = "gtfs_calendar_dates"

    service_id = Column(Text, primary_key=True)
    date = Column(Date, primary_key=True)
    exception_type = Column(Integer, nullable=False)


class GtfsImportMeta(Base):
    __tablename__ = "gtfs_import_meta"

    id = Column(Integer, primary_key=True, autoincrement=True)
    imported_at = Column(Text)  # ISO timestamp
    feed_date = Column(Date)
    row_counts = Column(Text)  # JSON string
    duration_sec = Column(Double)
