"""Parse preserved historical web timestamps; no browser access."""

from datetime import datetime, timezone
import re
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError
from .types import AssistantError


def source_timestamp(value: str, *, date_order: str, timezone_name: str) -> str:
    """Require explicit locale/timezone; refuse DST ambiguity and missing metadata."""
    match = re.match(
        r"^\[(\d{1,2}):(\d{2})(?::(\d{2}))?\s*(AM|PM|am|pm)?,\s*(\d{1,2})/(\d{1,2})/(\d{2}|\d{4})\]",
        value or "",
    )
    if not match or date_order not in {"MDY", "DMY"}:
        raise AssistantError("source_timestamp_missing_or_locale_unknown")
    hour, minute, second, ampm, first, second_date, year = match.groups()
    hour, minute, second = int(hour), int(minute), int(second or 0)
    if ampm:
        if not 1 <= hour <= 12:
            raise AssistantError("source_timestamp_invalid")
        hour = hour % 12 + (12 if ampm.lower() == "pm" else 0)
    month, day = (
        (int(first), int(second_date))
        if date_order == "MDY"
        else (int(second_date), int(first))
    )
    year = int(year) + (2000 if len(year) == 2 else 0)
    try:
        zone = ZoneInfo(timezone_name)
        naive = datetime(year, month, day, hour, minute, second)
        early = naive.replace(tzinfo=zone, fold=0)
        late = naive.replace(tzinfo=zone, fold=1)
        if (
            early.utcoffset() != late.utcoffset()
            or early.astimezone(timezone.utc).astimezone(zone).replace(tzinfo=None)
            != naive
        ):
            raise AssistantError("source_timestamp_dst_ambiguous_or_nonexistent")
        return early.astimezone(timezone.utc).isoformat()
    except AssistantError:
        raise
    except (ValueError, TypeError, ZoneInfoNotFoundError):
        raise AssistantError("source_timestamp_invalid") from None
