"""Opt-in direct-chat routines. The existing worker owns generation and delivery."""
from contextlib import closing
from datetime import datetime, timedelta, timezone
from difflib import SequenceMatcher
import hashlib
import os
import re
import sqlite3
import unicodedata
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from . import away, checkins
from .account_profile import SOURCE
from .types import AssistantError, digest, instant, is_group_address, valid_recipient_address

FLAGS = ("morning", "night", "idle")
FIELDS = {"zone", "wake", "sleep", *FLAGS}
HOUR = timedelta(hours=1)


def binding(identity):
    return digest([identity.account, identity.contact_id, identity.address])


def minute(value):
    if not isinstance(value, str) or not re.fullmatch(r"(?:[01]\d|2[0-3]):[0-5]\d", value):
        raise AssistantError("choose_a_valid_wake_and_sleep_time")
    return int(value[:2])*60 + int(value[3:])


def settings(worker, cid, data, previous):
    old = previous.get("rhythm")
    if "rhythm" not in data:
        return {"rhythm": old} if old else {}
    value = data["rhythm"]
    identity = worker.identities[cid]
    if (not valid_recipient_address(identity.address) or is_group_address(identity.address)
            or not isinstance(value, dict) or set(value) != FIELDS
            or any(type(value[k]) is not bool for k in FLAGS)):
        raise AssistantError("invalid_direct_chat_schedule")
    try:
        if not isinstance(value["zone"], str) or len(value["zone"]) > 80:
            raise ValueError()
        ZoneInfo(value["zone"])
    except (ValueError, ZoneInfoNotFoundError):
        raise AssistantError("choose_a_valid_time_zone") from None
    if (minute(value["sleep"]) - minute(value["wake"])) % 1440 < 60:
        raise AssistantError("choose_at_least_one_hour_awake")
    saved = {**value, "binding": binding(identity)}
    if old and all(old.get(k) == v for k, v in saved.items()):
        return {"rhythm": old}
    return {"rhythm": {**saved, "since": worker.clock()}}


def slot(rule, current, activity, incoming_id):
    """Use local wall time for greetings and elapsed UTC for inactivity."""
    local = current.astimezone(ZoneInfo(rule["zone"]))
    n = local.hour*60 + local.minute
    wake, sleep = minute(rule["wake"]), minute(rule["sleep"])
    elapsed, left = (n-wake) % 1440, (sleep-n) % 1440
    if elapsed >= (sleep-wake) % 1440 or current < activity:
        return None
    # No late greetings after an outage. A night slot belongs to its bedtime date.
    if rule["morning"] and elapsed < 20:
        return "morning", local.date().isoformat()
    if rule["night"] and left <= 15:
        return "night", (local+timedelta(minutes=left)).date().isoformat()
    if (rule["idle"] and current-activity >= 6*HOUR and left > 45
            and (not rule["morning"] or elapsed >= 60)):
        return "idle", hashlib.sha256(incoming_id.encode()).hexdigest()
    return None


def queued(identity, now):
    """Avoid colliding with the separate owner-managed schedule queue."""
    db = SOURCE.parent / "WhatsAppScheduler/.runtime/queue.sqlite3"
    if db.is_symlink():
        return True
    if not db.exists():
        return False
    try:
        with closing(sqlite3.connect(db.as_uri()+"?mode=ro", uri=True, timeout=1)) as con:
            return con.execute("""
                SELECT 1 FROM messages m JOIN contacts c ON c.id=m.contact_id
                WHERE m.account=? AND c.phone=? AND m.state IN
                ('armed','dispatching','sending','sent','uncertain')
                AND (abs(m.due-?)<=3600 OR
                    (m.state IN ('sent','uncertain') AND abs(m.updated-?)<=3600)) LIMIT 1""",
                (identity.account, identity.address, now.timestamp(), now.timestamp())).fetchone() is not None
    except sqlite3.Error:
        return True


def daily(detail):
    return bool(detail and detail.get("routine") in ("morning", "night"))


def neutral(detail):
    return daily(detail) and detail.get("neutral") is True


def neutral_body(detail, state):
    """An independent wish, without a question, claim or reference to a pending turn."""
    lines = {
        "morning": (
            "Good morning! Hope today brings you a little extra sunshine.",
            "Good morning 😊 Hope your day gets off to a lovely start.",
            "Good morning! Wishing you a calm start to the day.",
            "Good morning! Hope something makes you smile today.",
            "Good morning ☀️ Have a beautiful day.",
        ),
        "night": (
            "Good night! Sleep well and wake up refreshed.",
            "Good night 🌙 Wishing you a peaceful sleep.",
            "Good night! Hope you get some good rest.",
            "Good night, sweet dreams 😊",
            "Good night! Rest well and take it easy.",
        ),
    }[detail["routine"]]
    used = [e["payload"].get("text") for e in state["sends"]]
    start = int(digest(detail["target"])[:4], 16) % len(lines)
    ordered = lines[start:] + lines[:start]
    last = {body: i for i, body in enumerate(used)}
    return min(ordered, key=lambda body: last.get(body, -1))


def history(events):
    """Only present the newest decision per greeting. Verified receipts win."""
    result = {}
    for e in reversed(events):
        if e["kind"] not in {"live_greeting_status", "live_send_verified"}:
            continue
        p = e["payload"]
        fields = p.get("reply_to", "").split(":")
        if len(fields) != 3 or fields[0] != "routine" or fields[1] not in ("morning", "night"):
            continue
        result.setdefault(fields[1], dict(day=fields[2], status=p.get("status", "sent")))
        if len(result) == 2:
            break
    return result


def record(worker, cid, outcome):
    slot_info = worker._greeting_slot
    if not slot_info:
        return
    key, reason, previous = slot_info
    status = reason or outcome["status"]
    if status in ("sent", "already_sent") or previous == status:
        return
    worker.store.append(cid, "live_greeting_status", {"reply_to":key, "status":status})


def plan(worker, identity, snapshot, state, allow_model, allow_sends, *, greetings=False):
    """A greeting is a new scheduled turn. Idle messages require an answered text."""
    from .live_worker import GenerationRequest
    rule = state["preferences"]["rhythm"]
    cid = identity.contact_id
    wait = {"status": "owner_or_assistant_already_replied"}
    if (not any(rule[k] for k in FLAGS) or is_group_address(identity.address)
            or rule["binding"] != binding(identity) or not worker.automatic
            or worker.store.controls()["paused"] or state["paused"] or state["reserved"] or state["hold"]):
        return wait
    wait["routine_active"] = True
    now = instant(worker.clock())
    source = snapshot["messages"]
    ordinary = [m for m in source if m["kind"] != "reaction"]
    incoming = next((m for m in reversed(ordinary) if m["direction"] == "incoming"), None)
    try:
        activity = checkins.latest_activity(source)
        due = slot(rule, now, activity, incoming["id"] if incoming else "")
    except (KeyError, TypeError, AssistantError):
        return {"status":"checkin_unverified_source_time"}
    if not due or (due[0] != "idle") != greetings:
        return wait
    kind, token = due
    key = "routine:"+kind+":"+token
    previous = None
    if greetings:
        last = state.get("last_greeting")
        if last and last["reply_to"] == key:
            previous = last["status"]

    def skip(reason):
        if greetings:
            worker._greeting_slot = (key, reason, previous)
        return wait

    if key in state["processed"]:
        return skip("already_sent")
    if any(e["payload"]["reply_to"] == key for e in state["generations"]):
        return skip(previous or "already_attempted")
    if away.active(worker, cid):
        return skip("away_active")
    if not incoming or incoming["kind"] != "text" or ordinary[-1]["kind"] != "text":
        return skip("waiting_for_text")
    received = instant(incoming["timestamp"])
    if received > activity or now-received > 48*HOUR:
        return skip("waiting_for_recent_contact")
    if state["resume_after"] and received <= instant(state["resume_after"]):
        return skip("waiting_after_resume")
    if now < instant(rule["since"]) or now-activity < timedelta(minutes=5):
        return skip("recent_activity")
    recent = [e["payload"] for e in state["sends"] if e["payload"].get("purpose") == "checkin"]
    unanswered = sum(instant(e["sent_observed_at"]) >= received for e in recent)
    if unanswered >= 2:
        return skip("waiting_for_response")
    if kind == "idle":
        if (ordinary[-1]["direction"] != "outgoing" or unanswered or
                now-instant(rule["since"]) < 6*HOUR or
                checkins.target_key(incoming["id"]) in state["processed"]):
            return wait
    if greetings:
        for m in source:
            if (m["direction"] == "outgoing" and now-instant(m["timestamp"]) < 2*HOUR
                    and greeting(kind, m.get("text",""))):
                return skip("greeting_already_present")
        # Never bury an unprocessed incoming message under a new outgoing line.
        if ordinary[-1]["direction"] == "incoming" and incoming["id"] not in state["processed"]:
            return skip("reply_first")
    readable = [m for m in source if m["kind"] in {"text","reaction"}]
    reason = checkins.checkin_reason(readable, {"timing_mode":"last_activity_hourly"}, worker.clock(), ignore_timing=True)
    if not greetings and reason:
        return wait
    if greetings and any(checkins.triage(m["text"]) == "opt_out" for m in readable
                         if m["direction"] == "incoming" and now-instant(m["timestamp"]) <= 48*HOUR):
        return skip("opt_out")
    continuity = checkins.verified_continuity(snapshot.get("capture_continuity"), worker.clock())
    if not continuity:
        return skip("checkin_capture_unverified") if greetings else {"status":"checkin_capture_unverified"}
    if queued(identity, now):
        return skip("scheduled_message_nearby") if greetings else {"status":"scheduled_message_nearby"}
    detail = dict(window="|".join((rule["wake"],rule["sleep"],rule["zone"])), routine=kind, target=key, incoming_id=incoming["id"],
                  last_message_id=source[-1]["id"], activity=activity.isoformat(),
                  capture_generation=continuity["generation"],
                  pause_revision=worker.store.checkin_pause_revision()["sequence"],
                  contact_pause_revision=state["contact_pause_revision"])
    if greetings:
        worker._greeting_slot = (key, None, previous)
        detail["neutral"] = bool(reason or worker._waiting_for_owner(cid, state)
                                 or pending_review(state, source))
    return GenerationRequest(identity,snapshot,state,{"id":key},dict(
        meeting_context=False, allow_model=allow_model, allow_sends=allow_sends, checkin=detail))


def pending_review(state, source, after_greeting=False):
    """An automated greeting cannot resolve an earlier owner review."""
    review = state.get("last_owner_review")
    if not review or review.get("reason") in ("owner_reaction_already_acknowledged", "missing_owner_fact"):
        return None
    wishes = {e["payload"].get("message_id") for e in state["sends"]
              if e["payload"].get("reply_to", "").startswith(("routine:morning:", "routine:night:"))}
    seen = False
    for row in reversed(source):
        if row["id"] in wishes:
            seen = True
            continue
        if row["kind"] == "reaction":
            continue
        if (seen or not after_greeting) and row["id"] == review.get("reply_to") and row["direction"] == "incoming":
            return review.get("reason")
        break
    return None


def scheduled(checkin):
    return bool(checkin and checkin.get("routine"))


def current(worker, identity, state, detail):
    rule = state["preferences"].get("rhythm")
    now = instant(worker.clock())
    if (not rule or rule["binding"] != binding(identity) or away.active(worker,identity.contact_id)
            or worker.store.checkin_pause_revision()["sequence"] != detail["pause_revision"]
            or state["contact_pause_revision"] != detail["contact_pause_revision"]):
        return False
    due = slot(rule,now,instant(detail["activity"]),detail["incoming_id"])
    return bool(due and "routine:"+":".join(due) == detail["target"] and not queued(identity,now))


def instructions(detail):
    if not scheduled(detail):
        return checkins.INSTRUCTIONS
    task = {
        "morning":"Start the day with a natural good morning in their usual language. Add a small, specific wish.",
        "night":"Wind down with a short good night in their usual language. No question or new task.",
        "idle":"After six quiet hours, continue an unfinished light topic or try a fresh angle on an interest they actually shared.",
    }[detail["routine"]]
    choices = ("Try a tiny callback to a detail they found funny.",
               "Notice one detail and react to it without adding a question.",
               "Use one playful contrast if their tone welcomes it.",
               "Pick a different subject they enjoyed talking about.")
    variation = choices[int(digest(detail["target"])[:4],16) % len(choices)]
    return task + " " + variation + """
This is one authorized new message, not a response to an outgoing line. Use intent reply.
Write like this chat, matching its language mix, energy, humor and brevity. Notice
a concrete detail they volunteered. Vary openings, topics and sentence shapes.
A tiny playful callback beats a generic interview question. Never repeat a recent
line, invent memories or plans, mention timing, pressure them to reply, escalate
intimacy or ask why they went quiet. Skip sensitive or stale subjects. Use one or
two short sentences and at most one question. If nothing appropriate fits, leave text empty.
"""


def normalized(text):
    return " ".join(re.findall(r"\w+",unicodedata.normalize("NFKC",text).casefold()))


def greeting(kind, text):
    pattern = r"\b(good ?morning|gm|morning|rise and shine|subah|suprabhat)\b" if kind=="morning" else r"\b(good ?night|gn|sleep well|sweet dreams|shubh ratri|night night)\b"
    return bool(re.search(pattern,normalized(text)))


def fresh(candidate, context, detail):
    text = normalized(candidate.text or "")
    if (candidate.intent != "reply" or not text or candidate.text.count("?") > 1
            or text in {"hey","hi","wyd","what s up","how are you","how is your day","just checking in"}
            or (detail["routine"]=="night" and "?" in candidate.text)):
        return False
    prior = [normalized(m["text"]) for m in context.history if m["direction"]=="outgoing" and m["kind"]=="text"]
    return not any(old == text or (len(text)>18 and SequenceMatcher(None,text,old[:280],autojunk=False).ratio()>.86)
                   for old in prior[-24:])


def deliver(transport,identity,snapshot,detail,body,nonce,expires_at,durable_claim):
    """Issue a single-use routine permit distinct from an owner-reviewed draft."""
    now = datetime.fromtimestamp(transport.clock(),timezone.utc)
    proof = checkins.verified_continuity(snapshot.get("capture_continuity"),now.isoformat())
    if not proof or proof["generation"] != detail["capture_generation"]:
        raise AssistantError("live_capture_continuity_changed_before_send")
    cid, token, key = identity.contact_id, snapshot["fingerprint"], detail["target"]
    raw = hashlib.sha256(body.encode()).hexdigest()
    expiry = int(expires_at*1000)
    payload = dict(routine_window=detail["window"],contact_id=cid,context_token=token,reply_to=key,nonce=nonce,body=body,
                   body_hash=raw,expires_at_ms=expiry,purpose="routine",
                   capture_generation=proof["generation"], incoming_id=detail["incoming_id"],
                   last_message_id=detail["last_message_id"])
    binding_text = "\n".join(("routine",cid,nonce,token,key,raw,str(expiry),proof["generation"],detail["window"]))
    path = transport.client.token_file.parent / ("routine-"+nonce)
    try:
        fd = os.open(path,os.O_CREAT|os.O_EXCL|os.O_WRONLY|os.O_NOFOLLOW,0o600)
    except OSError:
        raise AssistantError("routine_permit_unavailable") from None
    try:
        with os.fdopen(fd,"w") as file:
            file.write(hashlib.sha256(binding_text.encode()).hexdigest())
        if not durable_claim(nonce,digest(body),token):
            raise AssistantError("durable_send_claim_failed")
        result = transport.client.call("/v1/send",data=payload)
    finally:
        path.unlink(missing_ok=True)
    if result.get("status")=="not_started":
        raise AssistantError("live_send_not_started_headless_routine_changed")
    if (result.get("status")!="sent" or result.get("purpose")!="routine" or result.get("kind")!="text"
            or result.get("contact_id")!=cid or result.get("nonce")!=nonce or result.get("body_hash")!=raw
            or not result.get("message_id") or result.get("evidence")!="server_acknowledged"):
        raise AssistantError("headless_send_uncertain_never_retry")
    instant(result["source_time"])
    return {**result,"body_hash":digest(body),"timestamp_format":"iso8601","source_type":"whatsapp_headless_bridge"}
