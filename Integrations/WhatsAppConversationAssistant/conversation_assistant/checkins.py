"""Conservative, opt-in idle check-ins. All decisions are local and deterministic."""

import hashlib
import re
from datetime import timedelta
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError
from .policy import triage
from .types import AssistantError, instant

AFTER = timedelta(hours=3)
CHECK_INTERVAL = timedelta(hours=1)
MAX_AGE = timedelta(hours=24)
SPACING = timedelta(minutes=10)


def validate_policy(value, contact_ids):
    if value is None:
        return None
    if not isinstance(value, dict) or type(value.get("enabled")) is not bool:
        raise AssistantError("invalid_checkin_configuration")
    if not value["enabled"]:
        return None
    try:
        ids = value["contact_ids"]
        instant(value["activated_at"])
        ZoneInfo(value["timezone"])
        if (
            not isinstance(ids, list)
            or not ids
            or len(set(ids)) != len(ids)
            or not set(ids) <= set(contact_ids)
            or value["after_seconds"] != 10800
            or type(value["after_seconds"]) is not int
            or value["quiet_start_hour"] != 21
            or value["quiet_end_hour"]
            != (8 if value.get("timing_mode") == "last_activity_hourly" else 9)
            or value.get("timing_mode") not in {None, "last_activity_hourly"}
        ):
            raise ValueError()
    except (KeyError, ValueError, TypeError, ZoneInfoNotFoundError):
        raise AssistantError("invalid_checkin_configuration") from None
    return value.copy()


def quiet(policy, now):
    hour = instant(now).astimezone(ZoneInfo(policy["timezone"])).hour
    return hour >= policy["quiet_start_hour"] or hour < policy["quiet_end_hour"]


def hourly_slot(policy, now):
    """Return the current eligible Toronto hour and next daily-window hour.

    Instants are stored in UTC; local wall hours preserve DST and the daily window.
    A late worker catches up at most one current slot, never replays missed hours.
    """
    current = instant(now).astimezone(ZoneInfo(policy["timezone"]))
    hour = current.replace(minute=0, second=0, microsecond=0)
    start, end = policy["quiet_end_hour"], policy["quiet_start_hour"]
    slot = hour if start <= hour.hour < end else None
    if hour.hour < start:
        following = hour.replace(hour=start)
    elif hour.hour >= end - 1:
        following = (hour + timedelta(days=1)).replace(hour=start)
    else:
        following = hour + CHECK_INTERVAL
    from datetime import timezone

    return (
        slot.astimezone(timezone.utc).isoformat() if slot else None,
        following.astimezone(timezone.utc).isoformat(),
    )


def latest_activity(messages):
    """All captured sent/received events contribute; reject bad source times."""
    if not messages:
        raise AssistantError("checkin_unverified_source_time")
    return max(instant(m["timestamp"]) for m in messages)


def target_key(incoming_id):
    return "checkin:" + hashlib.sha256(incoming_id.encode()).hexdigest()


def checkin_reason(messages, policy, now, *, ignore_timing=False):
    """Only a recently active, answered text conversation may get a check-in."""
    current = instant(now)
    if not ignore_timing and quiet(policy, now):
        return "checkin_quiet_hours"
    latest_mode = policy.get("timing_mode") == "last_activity_hourly"
    if latest_mode and not ignore_timing and current < instant(policy["activated_at"]):
        return "checkin_activation_pending"
    if (
        not latest_mode
        and not ignore_timing
        and current - instant(policy["activated_at"]) < AFTER
    ):
        return "checkin_activation_grace"
    ordinary = [m for m in messages if m["kind"] != "reaction"]
    if not ordinary or ordinary[-1]["direction"] != "outgoing":
        return "checkin_no_answered_conversation"
    latest = ordinary[-1]
    incoming = next(
        (m for m in reversed(ordinary) if m["direction"] == "incoming"), None
    )
    if not incoming:
        return "checkin_no_recent_incoming"
    if incoming["kind"] != "text" or latest["kind"] != "text":
        return "checkin_unavailable_context"
    try:
        last_at = (
            latest_activity(messages)
            if latest_mode
            else instant(messages[-1]["timestamp"])
        )
        in_at = instant(incoming["timestamp"])
    except (AssistantError, KeyError, TypeError):
        return "checkin_unverified_source_time"
    if last_at > current or in_at > last_at:
        return "checkin_unverified_source_time"
    if not ignore_timing and current - last_at < AFTER:
        return "checkin_waiting_for_three_hours"
    if not latest_mode and (
        current - last_at > MAX_AGE or current - in_at > MAX_AGE or in_at > last_at
    ):
        return "checkin_stale_conversation"
    # Explicit opt-outs and sensitive topics remain relevant after an
    # owner or assistant has written an outgoing message.
    for message in messages:
        try:
            if current - instant(message["timestamp"]) > MAX_AGE:
                continue
        except (AssistantError, KeyError, TypeError):
            return "checkin_unverified_source_time"
        body = message["text"]
        if any(char in body for char in "😢😭😞😔😟😥😰😨😱💔🆘") or re.search(
            r"\b(sad|upset|hurt|crying|depressed|scared|afraid|lonely|hopeless|overwhelmed|grief|died|death|not okay|not ok|can.t cope|cannot cope|help me)\b",
            body,
            re.I,
        ):
            return "sensitive_owner_review"
        reason = triage(
            body, "text" if message["kind"] == "reaction" else message["kind"]
        )
        if reason:
            return reason
    return None


INSTRUCTIONS = """The owner authorized ONE gentle check-in after at least three hours of silence.
This is not a reply to a new incoming message. The recipient has not responded to
the last outgoing message. Keep it easy to ignore, with no demand or implied duty
to reply. Use only this person's grounded context. Be warm and, only if clearly
reciprocal, lightly playful or affectionate. Do not manufacture attachment,
feelings, intimacy, exclusivity or dependence. Never guilt, chase, ask why they
haven't replied, escalate sexual content, promise availability, or make plans.
Do not invent an activity, a memory, a hug you gave, or an emotion the owner feels.
Use one short sentence, at most one appropriate emoji. No generic pet names.
Do not issue an invitation. If no respectful grounded check-in fits, return an
empty text to suppress this attempt safely. Use intent reply, with the exact
provided output binding; the synthetic reply_to is an idempotency key, not a
message to quote. This authorization does not override privacy or safety rules.
"""


def verified_continuity(value, now):
    """Accept only a fresh, independently sampled bridge capture epoch."""
    if (
        not isinstance(value, dict)
        or value.get("version") != 1
        or value.get("verified") is not True
    ):
        return None
    generation = value.get("generation")
    if not isinstance(generation, str) or not re.fullmatch(r"[a-f0-9]{64}", generation):
        return None
    try:
        since = instant(value["since"])
        observed = instant(value["observed_at"])
        current = instant(now)
        if (
            since > observed
            or observed > current + timedelta(seconds=2)
            or current - observed > timedelta(seconds=15)
        ):
            return None
    except (AssistantError, KeyError, TypeError):
        return None
    return {
        "generation": generation,
        "since": since.isoformat(),
        "observed_at": observed.isoformat(),
    }
