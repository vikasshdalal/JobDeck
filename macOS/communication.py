"""Jobdeck's private stdio adapter. One persistent model per account, no listener."""

import base64
from datetime import timedelta
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
from pathlib import Path
import re
import socket
import sys
import threading
import time
from urllib.parse import parse_qs, urlsplit

REPOS = Path.home() / ".local/share/mac-job-dashboard/integrations"
CONTROL = frozenset(
    """
    start_bridge preview_away sync_contacts contact_choices save_shared_contact
    request_account_contact list_groups add_second_account open_second_account
    send_web_draft edit_web_draft original_draft voice_profile_save assistant_introduction
    read_receipts relink_device finish_relink import_studio_chat save_away reply_preferences
    sync_contact pause refresh_pairing stop start_assistant resume interval contact_pause
    add_contact add_group verify_contact confirm_contact cancel_contact
""".split()
)
SCHEDULE = frozenset(
    "headless-enable pause dry-run contact draft review arm cancel edit safari-disable".split()
)


class Unavailable(Exception):
    pass


def activate(folder):
    root = REPOS / folder
    if not root.is_dir() or root.stat().st_uid != os.getuid():
        raise Unavailable("Workspace not found. Check the local WhatsApp installation.")
    os.chdir(root)
    sys.path.insert(0, str(root))
    return root


def roster(accounts, root):
    rows = accounts.roster(root)["accounts"]
    return {
        "accounts": [
            dict(
                row,
                url="jdlocal://" + ("primary" if row["slot"] == 1 else "second") + "/",
            )
            for row in rows
        ]
    }


EVENT_METRICS = {
    "live_generation_started": "attempts",
    "live_send_verified": "verified",
    "live_generation_backoff": "backoff",
    "live_incoming_owner_review": "withheld",
    "live_send_not_started": "aborted",
    "live_send_uncertain": "uncertain",
    "web_draft_created": "drafts",
    "web_draft_edited": "edits",
}


def patterns(worker, api, expanded=False):
    """Project journal metadata to numeric categories. Never fetch a text field."""
    examples = []
    outcomes = {
        "live_send_verified": 0,
        "live_incoming_owner_review": 1,
        "live_generation_backoff": 2,
        "live_send_not_started": 3,
        "live_send_uncertain": 4,
        "live_authorship_question_skipped": 5,
    }
    for cid in worker.identities:
        recent, previous = 0, 5
        attempts = {}
        tail = []
        last = None
        for e in worker.store.events(cid):
            kind = e["kind"]
            payload = e.get("payload") or {}
            if (
                kind == "captured_message"
                and payload.get("direction") == "incoming"
                and not payload.get("revision")
            ):
                recent = min(4, recent + 1)
            elif kind == "live_generation_started":
                target = payload.get("reply_to")
                if target:
                    at = api.instant(e["recorded_at"]).astimezone(worker.zone)
                    mode = 1 if str(target).startswith("checkin") else 0
                    row = [at.hour // 6, recent, previous, mode]
                    if expanded:
                        if not tail:
                            row[2] = 6
                        gap = (
                            4
                            if last is None
                            else sum(
                                (at - last).total_seconds() >= v
                                for v in (60, 600, 3600)
                            )
                        )
                        row.extend(
                            [
                                at.weekday(),
                                gap,
                                min(3, tail.count(1)),
                                min(3, sum(i in (2, 3, 4) for i in tail)),
                            ]
                        )
                    attempts[target] = row
            elif kind in outcomes:
                label = outcomes[kind]
                key = payload.get("reply_to")
                if key and key in attempts:
                    example = attempts.pop(key)
                    examples.append((api.instant(e["recorded_at"]), example + [label]))
                    previous = label
                    last = api.instant(e["recorded_at"])
                    tail = (tail + [label])[-8:]
                recent = 0
    return {
        "samples": [row for _, row in sorted(examples, key=lambda r: r[0])[-20000:]]
    }


def pattern_delta(packet, known):
    """Skip transferring a matrix already accepted by this account's learner."""
    if known and re.fullmatch(r"[a-f0-9]{64}", known):
        rows = json.dumps(packet["samples"], separators=(",", ":"), allow_nan=False)
        # Same versioned format as learner.update. Mismatches send the full batch.
        if hashlib.sha256(("policy-v1:" + rows).encode()).hexdigest() == known:
            return {"unchanged": True}
    return packet


def bridge_history(folder, client, instant):
    """Reconstruct verified intervals from the bridge's independent watchdog."""
    path = folder / "bridge.stderr.log"
    now = time.time()
    start = now - 86400
    log = []
    try:
        if not path.is_symlink() and path.is_file():
            with path.open("rb") as stream:
                stream.seek(max(0, path.stat().st_size - 4194304))
                for line in stream:
                    if not line.startswith(b"capture_continuity "):
                        continue
                    try:
                        item = json.loads(line[19:])
                        stamp = instant(item["at"]).timestamp()
                        if stamp <= now and item["event"] in (
                            "verified",
                            "invalidated",
                            "watchdog_started",
                        ):
                            log.append((stamp, item["event"], item["reason"]))
                    except (TypeError, ValueError, KeyError):
                        continue
    except OSError:
        pass
    try:
        live = client.call("/v1/status")["capture_continuity"]
        since = instant(live["since"]).timestamp() if live["verified"] else None
        observed = instant(live["observed_at"]).timestamp()
        if now - observed > 20 or observed > now + 5:
            since = None
    except Exception:
        since = None
    verified = down = drops = 0
    reasons = []
    for i, (stamp, event, reason) in enumerate(log):
        if event == "invalidated" and stamp >= start:
            drops += 1
            reasons.append(
                [
                    int(stamp),
                    reason if re.fullmatch("[a-z_]{1,60}", reason) else "unknown",
                ]
            )
        if i + 1 == len(log):
            continue
        stop, next_event, _ = log[i + 1]
        if next_event == "watchdog_started" or stamp > stop:
            continue
        duration = max(0, min(stop, since or now) - max(stamp, start))
        if event == "verified" and next_event == "invalidated":
            verified += duration
        if event == "invalidated" and next_event == "verified":
            down += duration
    if since is not None:
        verified += max(0, now - max(start, since))
    return dict(
        verified=int(verified),
        gap=int(down),
        drops=drops,
        continuous=int(max(0, now - since)) if since else None,
        changes=[dict(at=t, reason=r) for t, r in reasons[-8:][::-1]],
    )


def schedule_receipts():
    import sqlite3

    db = REPOS / "WhatsAppScheduler/.runtime/queue.sqlite3"
    if db.is_symlink() or not db.is_file():
        return None
    try:
        with sqlite3.connect(db.as_uri() + "?mode=ro", uri=True, timeout=1) as con:
            rows = con.execute(
                "SELECT evidence FROM messages WHERE state='sent' AND evidence IS NOT NULL"
            )
            return {
                item["message_id"]
                for row in rows
                if (item := json.loads(row[0])) and item.get("message_id")
            }
    except (sqlite3.Error, TypeError, ValueError, AttributeError):
        return None


def outbox_ids(folder):
    import sqlite3

    path = folder / "messages.db"
    if path.is_symlink() or not path.is_file():
        return None
    try:
        with sqlite3.connect(path.as_uri() + "?mode=ro", uri=True, timeout=1) as con:
            return {
                row[0]
                for row in con.execute(
                    "SELECT message_id FROM outbox WHERE message_id!=''"
                )
            }
    except sqlite3.Error:
        return None


def analytics(worker, api, scheduled=None, outbox=None):
    """Daily totals in the worker zone. No draft texts or conversation identifiers."""
    now = api.instant(worker.clock()).astimezone(worker.zone)
    days = {
        (now.date() - timedelta(days=i)).isoformat(): dict(
            answered=0, waitMinutes=0, later=0, observed=0, continued=0,
            incoming=0,
            outgoing=0,
            other=0,
            scheduled=0,
            manual=0,
            automation=0,
            imported=0,
            external=0,
            bridge=0,
            **dict.fromkeys(EVENT_METRICS.values(), 0),
        )
        for i in range(30)
    }
    held = uncertain = paused = drafts = 0
    activity = dict.fromkeys((1, 7, 30), 0)
    for cid in worker.identities:
        events = worker.store.events(cid)
        history, _ = api.captured_history(events)
        state = worker.state(cid)
        held += bool(state["hold"])
        paused += bool(state["paused"])
        uncertain += len(state["reserved"])
        verified = set()
        manual = set()
        recent = set()
        for e in events:
            kind = e["kind"]
            if kind == "live_send_reconciled":
                payload = e.get("payload", {})
                if payload.get(
                    "outcome"
                ) == "not_clicked_owner_replied" and payload.get("owner_message_id"):
                    manual.add(payload["owner_message_id"])
            if kind not in EVENT_METRICS:
                continue
            payload = e.get("payload", {})
            if kind == "live_send_verified":
                verified.add(payload.get("message_id"))
            key = (
                api.instant(e["recorded_at"]).astimezone(worker.zone).date().isoformat()
            )
            if key in days:
                days[key][EVENT_METRICS[kind]] += 1
                if kind == "live_generation_started":
                    days[key]["later"] += api.instant(e["recorded_at"]).astimezone(worker.zone).time() > now.time()
                if kind == "web_draft_created" and payload.get("reply_to"):
                    recent.add(payload["reply_to"])
        drafts += len(recent.difference(state["processed"]))
        active_days = set()
        turns = []
        for mid, item in history.items():
            stamp = api.message_time(item)
            if stamp is None or stamp > now:
                continue
            row = days.get(stamp.astimezone(worker.zone).date().isoformat())
            direction = item.get("direction")
            if row is not None and direction in ("incoming", "outgoing"):
                active_days.add(stamp.astimezone(worker.zone).date())
                row[direction] += 1
                if item.get("kind") not in ("reaction", "system", "deleted"):
                    turns.append((stamp, direction, row))
                if direction == "outgoing":
                    origin = (
                        "automation"
                        if mid in verified
                        else "scheduled"
                        if scheduled and mid in scheduled
                        else "manual"
                        if mid in manual
                        else "imported"
                        if item.get("source") == "studio_export"
                        else "bridge"
                        if outbox is not None and mid in outbox
                        else "external"
                        if outbox is not None
                        and scheduled is not None
                        and item.get("source") == "whatsapp_headless_bridge"
                        else "other"
                    )
                    row[origin] += 1
        waiting = follow = None
        for stamp, direction, row in sorted(turns, key=lambda t: t[0]):
            if direction == "incoming":
                if follow is not None:
                    answered_at, answered_row = follow
                    if stamp - answered_at <= timedelta(days=1):
                        answered_row["continued"] += 1
                    follow = None
                waiting = waiting or stamp
            elif waiting is not None:
                if now - stamp >= timedelta(days=1):
                    row["observed"] += 1
                    follow = (stamp, row)
                row["answered"] += 1
                row["waitMinutes"] += round((stamp - waiting).total_seconds() / 60)
                waiting = None
        if active_days:
            age = (now.date() - max(active_days)).days
            for period in activity:
                activity[period] += age < period
    return dict(
        activity={str(k): v for k, v in activity.items()},
        days=[dict(day=k, **v) for k, v in days.items()],
        held=held,
        uncertain=uncertain,
        paused=paused,
        drafts=drafts,
        zone=worker.zone.key,
    )


QUESTION = re.compile(r"[?？؟]|\b(?:could you|please|can you|let me know)\b", re.I)
PROMISE = re.compile(
    r"\b(?:i['’]ll|i will|let me|i can|i promise to)\s+(?:check|reply|send|call|confirm|share|look|follow|ask|get back|bring|book|pay|finish|review)\b", re.I)


def opaque(identity, cid, mid=None):
    parts = (getattr(identity, "account", ""), cid, getattr(identity, "address", ""), mid)
    return hashlib.sha256(json.dumps(parts).encode()).hexdigest()


# Keep text in the native foreground review. The learner and dashboard only
# receive their existing aggregate feeds. These are cues, never inferred facts.
RECAP_TOPICS = {
    "Timing": r"today|tonight|tomorrow|yesterday|mon(?:day)?|tuesday|wednesday|thursday|friday|saturday|sunday|weekend|\d{1,2}:\d{2}|\d{1,2}\s?[ap]m",
    "Plans": r"meet(?:ing)?|appointment|schedule|book(?:ing)?|dinner|lunch|invite|reschedule|available",
    "Travel": r"flight|airport|trip|train|ride|pickup|pick up|drop off|driving|hotel",
    "Payments": r"pay(?:ment|ing)?|paid|invoice|transfer|refund|deposit|cost|price",
    "Documents": r"documents?|files?|report|attachment|pdf|contract|resume",
    "Calls": r"call(?:ing)?|phone|video chat|facetime",
}
RECAP_CUES = {key: re.compile(r"\b(?:" + pattern + r")\b", re.I)
              for key, pattern in RECAP_TOPICS.items()}
AGREEMENT = re.compile(
    r"\b(?:i['’]ll|we['’]ll|i will|we will|i promise|count me in|see you (?:at|on|then)|"
    r"works for me|agreed|confirmed|i can make it)\b", re.I)


def recap_digest(lines, context, sent, receipts, pending, flagged):
    """A brief with literal excerpts. Only link a reply using its recorded target."""
    def quote(mid):
        text = lines[mid]["text"]
        return "“" + text[:140] + ("…" if len(text) > 140 else "") + "”"

    parts, used = [], set()
    if sent:
        chosen = next((mid for mid in reversed(flagged) if mid in receipts), sent[-1])
        target = receipts[chosen].get("reply_to")
        if target in lines and lines[target]["role"] == "Incoming":
            parts.append("In response to " + quote(target) + ", the assistant sent " + quote(chosen))
            used.add(target)
        else:
            parts.append("The assistant sent " + quote(chosen))
        used.add(chosen)
    else:
        chosen = context or next(iter(lines))
        parts.append(lines[chosen]["role"] + " · " + quote(chosen))
        used.add(chosen)
    last = next(reversed(lines))
    # Never imply a later message answers an earlier one without evidence.
    follow = pending[-1] if pending else flagged[-1] if flagged and flagged[-1] not in used else last
    if follow not in used:
        parts.append(lines[follow]["role"] + (" · possible commitment" if lines[follow]["commitment"] else "")
                     + " · " + quote(follow))
    return "\n".join(parts)


def recap(worker, api, window):
    """Extract a bounded account-local briefing from existing message journals."""
    now = api.instant(worker.clock())
    if window == "today":
        start = now.astimezone(worker.zone).replace(hour=0, minute=0, second=0, microsecond=0)
    elif window in ("24h", "7d", "30d"):
        start = now - timedelta(days={"24h": 1, "7d": 7, "30d": 30}[window])
    else:
        raise Unavailable("Choose a supported time range.")
    rows = []
    for cid, identity in worker.identities.items():
        events = worker.store.events(cid)
        history, _ = api.captured_history(events)
        receipts = {p["message_id"]: p for e in events if e["kind"] == "live_send_verified"
                    and (p := e["payload"]).get("message_id") and p.get("purpose") != "reaction"}
        # An archived deletion always wins. A verified send can precede its
        # archive write, so include a receipt-only send using the recorded time.
        for mid, receipt in receipts.items():
            if mid not in history and receipt.get("sent_observed_at"):
                history[mid] = dict(direction="outgoing", kind="text", text=receipt.get("text"),
                                    message_timestamp=receipt["sent_observed_at"])
        turns = []
        for mid, item in history.items():
            direction = item.get("direction")
            if direction not in ("incoming", "outgoing") or item.get("kind") in (
                    "reaction", "deleted", "system"):
                continue
            at = api.message_time(item)
            if at and start <= at <= now:
                turns.append((at, mid, item))
        if not turns:
            continue
        turns.sort(key=lambda turn: turn[0])  # Preserve capture order within one second.
        lines, sent, pending, flagged, requests = {}, [], [], [], []
        topics = dict.fromkeys(RECAP_CUES, 0)
        context = {}
        incoming = 0
        for at, mid, item in turns:
            body = " ".join(str(item.get("text") or "").split())
            incoming_turn = item["direction"] == "incoming"
            verified = not incoming_turn and mid in receipts
            role = "Incoming" if incoming_turn else "Assistant" if verified else "Outgoing"
            if verified and receipts[mid].get("purpose") == "away":
                role = "Assistant · away"
            question = incoming_turn and bool(QUESTION.search(body))
            commitment = not incoming_turn and bool(PROMISE.search(body) or AGREEMENT.search(body))
            cues = [name for name, cue in RECAP_CUES.items() if cue.search(body)]
            for name in cues:
                topics[name] += 1
            # Don't lose the substance of a conversation ending in "ok" or "thanks".
            if body and (len(body) >= 20 or cues):
                context[mid] = (cues, min(len(set(body.casefold().split())), 16), len(lines))
            lines[mid] = dict(at=int(at.timestamp()), role=role, question=question,
                              commitment=commitment,
                              text=(body[:220] + ("…" if len(body) > 220 else ""))
                              or "Media or text unavailable")
            if incoming_turn:
                incoming += 1
                if question:
                    requests.append(mid)
                    pending.append(mid)
            else:
                pending.clear()
                if verified:
                    sent.append(mid)
                if commitment:
                    flagged.append(mid)
        # Select the latest exchange, the key request, and any commitment
        # (including an earlier assistant commitment) even after small talk.
        selected = {turns[-1][1]}
        subject = None
        if context:
            def score(mid):
                cues, words, order = context[mid]
                return (sum(topics[cue] for cue in cues), words, order)
            subject = max(context, key=score)
            selected.add(subject)
        for group in (requests, sent, flagged, [mid for mid in flagged if mid in receipts]):
            selected.update(group[-1:])
        if sent:
            target = receipts[sent[-1]].get("reply_to")
            if target in lines:
                selected.add(target)
        if incoming and not any(lines[mid]["role"] == "Incoming" for mid in selected):
            selected.add(next(mid for mid in reversed(lines) if lines[mid]["role"] == "Incoming"))
        highlights = [line for mid, line in lines.items() if mid in selected]
        rows.append(dict(
            id=cid, label=identity.label, at=int(turns[-1][0].timestamp()),
            incoming=incoming, outgoing=len(turns) - incoming, assistant=len(sent),
            commitments=len(flagged), pending=len(pending), owner=bool(awaiting_owner(worker, cid)),
            topics=sorted((name for name in topics if topics[name]), key=topics.get, reverse=True)[:3],
            digest=recap_digest(lines, subject, sent, receipts, pending, flagged),
            highlights=highlights, replies=[lines[mid] for mid in sent[-20:][::-1]]))
    rows.sort(key=lambda row: (row["owner"], bool(row["pending"]), row["at"]), reverse=True)
    return dict(start=int(start.timestamp()), end=int(now.timestamp()), rows=rows)


def catchup(worker, api, cid):
    """Selected chat only. Return short extracts to the foreground view."""
    if cid not in worker.identities:
        raise Unavailable("Choose a contact on this account.")
    now = api.instant(worker.clock())
    history, _ = api.captured_history(worker.store.events(cid))
    turns = []
    for mid, item in history.items():
        at = api.message_time(item)
        if (at and now - timedelta(days=30) <= at <= now
                and item.get("direction") in ("incoming", "outgoing")
                and item.get("kind") not in ("reaction", "system", "deleted")):
            turns.append((at, mid, item))
    pending, promises = [], []
    for at, mid, item in sorted(turns, key=lambda t: t[0]):
        body = " ".join(str(item.get("text") or "").split())
        entry = dict(id=opaque(worker.identities[cid], cid, mid), at=int(at.timestamp()),
                     text=body[:200] or "Media", question=bool(QUESTION.search(body)))
        if item["direction"] == "incoming":
            pending.append(entry)
        else:
            pending.clear()
            if PROMISE.search(body):
                promises.append(entry)
    questions = [p for p in pending if p["question"]]
    return dict(count=len(pending), questions=len(questions), highlights=questions[-5:],
                latest=[p for p in pending if not p["question"]][-3:],
                promises=promises[-12:][::-1])


def normalized(text):
    return " ".join(text.casefold().split())


def check_queue(db, account, address, body, due, exclude=""):
    import sqlite3
    from contextlib import closing

    if db.is_symlink():
        raise Unavailable("Check the local queue before continuing.")
    try:
        with closing(sqlite3.connect(db.as_uri() + "?mode=ro", uri=True, timeout=1)) as con:
            rows = con.execute("""
                SELECT m.body FROM messages m JOIN contacts c ON c.id=m.contact_id
                WHERE m.id<>? AND m.account=? AND c.phone=?
                AND m.state IN ('armed','dispatching','sending','sent','uncertain')
                AND (abs(m.due-?)<=600 OR (m.state IN ('sent','uncertain') AND abs(m.updated-?)<=600))
                """, (exclude, account, address, due, due))
            if any(normalized(row[0]) == normalized(body) for row in rows):
                raise Unavailable("Matching scheduled message within ten minutes. Review the queue.")
    except sqlite3.Error:
        raise Unavailable("Cannot verify the schedule. Review the queue and retry.") from None


def check_reply(worker, api, data):
    from conversation_assistant.web_drafts import saved_drafts

    cid = data.get("contact_id")
    if cid not in worker.identities:
        raise Unavailable("Review the contact again.")
    events = worker.store.events(cid)
    draft = saved_drafts(events).get(data.get("draft_id"))
    if not draft or draft["revision"] != data.get("revision"):
        raise Unavailable("Draft changed. Review it again.")
    now = api.instant(worker.clock())
    identity = worker.identities[cid]
    for item in api.captured_history(events)[0].values():
        at = api.message_time(item)
        if (item.get("direction") == "outgoing" and at and 0 <= (now-at).total_seconds() <= 600
                and normalized(item.get("text") or "") == normalized(draft["text"])):
            raise Unavailable("Matching reply already captured within ten minutes.")
    db = REPOS / "WhatsAppScheduler/.runtime/queue.sqlite3"
    if db.exists() or db.is_symlink():
        check_queue(db, identity.account, identity.address, draft["text"], now.timestamp())


ARM_LOCK = threading.Lock()


def awaiting_owner(worker, cid):
    if not hasattr(worker, "_waiting_for_owner"):
        return None
    return worker._waiting_for_owner(cid, worker.state(cid))


def handoff_metrics(worker, api):
    """Keep owner-only turns separate from generation attempts and outcomes."""
    if not hasattr(worker, "_waiting_for_owner"):
        return {}
    waiting = before = after = 0
    cutoff = api.instant(worker.clock()) - timedelta(days=7)
    for cid in worker.identities:
        waiting += int(awaiting_owner(worker, cid))
        generated = set()
        for event in worker.store.events(cid):
            payload = event.get("payload") or {}
            key = payload.get("reply_to")
            if event["kind"] == "live_generation_started":
                generated.add(key)
            elif (event["kind"] == "live_incoming_owner_review"
                  and payload.get("reason") == "missing_owner_fact"
                  and api.instant(event["recorded_at"]) >= cutoff):
                if key in generated:
                    after += 1
                else:
                    before += 1
    return dict(needsOwner=waiting, beforeHolds=before, afterHolds=after)


def priorities(worker, api):
    """Transient rules over captured turns. Return counts only alongside contact keys."""
    import statistics
    now = api.instant(worker.clock())
    rows, response_times = [], []
    for cid, identity in worker.identities.items():
        history, _ = api.captured_history(worker.store.events(cid))
        turns, waits = [], []
        last = None
        for item in history.values():
            stamp = api.message_time(item)
            direction = item.get("direction")
            if (stamp is not None and stamp <= now
                    and direction in ("incoming", "outgoing")
                    and item.get("kind") not in ("reaction", "system", "deleted")):
                last = max(last or stamp, stamp)
                if stamp >= now - timedelta(days=30):
                    turns.append((stamp, direction, str(item.get("text") or "")))
        pending = questions = inbound = replies = 0
        promise = first = None
        for stamp, direction, text in sorted(turns, key=lambda row: row[0]):
            if direction == "incoming":
                if not pending:
                    first = stamp
                inbound += 1
                pending += 1
                questions += int(bool(QUESTION.search(text)))
            else:
                if pending:
                    replies += 1
                    waits.append((stamp-first).total_seconds()/60)
                    response_times.append(waits[-1])
                pending = questions = 0
                promise = stamp if PROMISE.search(text) else None
        minutes = int((now-first).total_seconds()/60) if pending else 0
        score = (30 if pending else 0) + min(30, minutes//60) + min(30, questions*15) + (10 if promise else 0)
        recent = sum(t[0] >= now-timedelta(days=7) for t in turns)
        prior = sum(t[0] >= now-timedelta(days=14) for t in turns) - recent
        typical = round(statistics.median(waits)) if len(waits) >= 3 else None
        rows.append(dict(id=cid, label=identity.label, score=score, minutes=minutes,
                         needsOwner=awaiting_owner(worker,cid), token=opaque(identity, cid), last=int(last.timestamp()) if last else None,
                         recent=recent, prior=prior, typical=typical,
                         delayed=minutes >= (max(120, typical*2) if typical is not None else 1440),
                         pending=pending, questions=questions, commitment=bool(promise),
                         incoming=inbound, outgoing=len(turns)-inbound, replies=replies))
    rows.sort(key=lambda r: (not r.get("needsOwner"), -r["score"], -r["incoming"], r["label"]))
    return dict(rows=rows, median=round(statistics.median(response_times)) if response_times else None,
                replies=len(response_times))


def account_usage(worker, api):
    """Return aggregate counters only, using the worker's local-day quota rules."""
    now = api.instant(worker.clock()).astimezone(worker.zone)
    records = incoming = outgoing = sent = used = capped = 0
    for cid in worker.identities:
        events = worker.store.events(cid)
        history, _ = api.captured_history(events)
        records += len(history)
        for item in history.values():
            stamp = api.message_time(item)
            if stamp is not None and stamp.astimezone(worker.zone).date() == now.date():
                incoming += item.get("direction") == "incoming"
                outgoing += item.get("direction") == "outgoing"

        # Match LiveWorker._generate_and_send. A generation that failed or was
        # withheld still used an attempt. A scheduled send is not a generation.
        def today(kind):
            return worker._today_count([e for e in events if e["kind"] == kind])

        attempts = today("live_generation_started")
        used += attempts
        sent += today("live_send_verified")
        send_limit = api.preferences(events, worker.contact_limit)["daily_limit"]
        capped += (
            attempts >= worker.contact_limit
            or today("live_send_reserved") >= send_limit
        )
    if api.instant(worker.clock()).astimezone(worker.zone).date() != now.date():
        return None  # Never publish a snapshot that straddles a quota reset.
    return dict(
        records=records,
        incoming=incoming,
        outgoing=outgoing,
        sent=sent,
        capped=capped,
        used=used,
        limit=worker.total_limit,
        contactLimit=worker.contact_limit,
        zone=worker.zone.key,
        day=now.date().isoformat(),
    )


class Assistant:
    def __init__(self, slot):
        if slot not in (1, 2):
            raise ValueError()
        self.slot = slot
        os.environ["CONVERSATION_ACCOUNT"] = "second" if slot == 2 else "primary"
        self.root = activate("WhatsAppConversationAssistant")
        from conversation_assistant import control_panel, away, sassy

        self.api, self.away, self.sassy = control_panel, away, sassy
        if (
            control_panel.SECOND != (slot == 2)
            or not (control_panel.PROJECT / ".private/scope.json").is_file()
        ):
            raise Unavailable("Account unavailable. Check the account link in Jobdeck.")
        self.model = control_panel.PanelModel()
        self.expected = (control_panel.AssistantError, Unavailable)

    def read(self, path, q):
        # Another reader or a worker can briefly own the journal lock. Retry
        # only the read-only summary, never a command or a failed integrity check.
        if path in ("/api/summary", "/api/insights", "/api/patterns", "/native/recap"):
            for delay in (0.3, 0.7):
                try:
                    return self._read(path, q)
                except self.api.AssistantError as exc:
                    if str(exc) != "assistant_busy":
                        raise
                    time.sleep(delay)
        return self._read(path, q)

    def _read(self, path, q):
        m = self.model
        if path == "/api/status":
            return m.status()
        if path == "/api/pairing-status":
            return m.pairing()
        if path == "/api/pairing-qr":
            data = self.api.HeadlessClient(
                m.project / ".private/headless/auth.token"
            ).qr_image()
            return {"png": base64.b64encode(data).decode()}
        if path == "/api/accounts":
            return roster(self.api.accounts, self.root)
        if path == "/api/history":
            return m.history(
                q.get("contact", ""),
                q.get("q", "")[:200],
                int(q.get("offset", 0)),
                int(q["snapshot"]) if "snapshot" in q else None,
            )
        if path == "/api/away":
            worker, _ = m.worker()
            rule = self.away.settings(worker)
            return {
                "ending": worker.account[-4:],
                "rule": rule,
                "default_greeting": self.sassy.DEFAULT_GREETING,
                "public_summary": self.sassy.public_summary(rule),
                "contacts": [
                    {"id": i.contact_id, "label": i.label}
                    for i in worker.identities.values()
                ],
            }
        if path == "/api/summary":
            start = time.monotonic()
            link = m.pairing()
            latency = int((time.monotonic() - start) * 1000)
            worker, _ = m.worker()
            service = m.service()
            rule = self.away.settings(worker)
            from conversation_assistant.types import instant

            active = bool(
                rule["enabled"]
                and instant(rule["start"])
                <= instant(worker.clock())
                < instant(rule["end"])
            )
            try:
                usage = account_usage(worker, self.api)
            except self.api.AssistantError as exc:
                if str(exc) == "assistant_busy":
                    raise
                usage = None
            except (OSError, ValueError, KeyError, TypeError):
                usage = None
            return dict(
                slot=self.slot,
                latency=latency,
                ending=worker.account[-4:],
                connected=bool(link.get("connected")),
                verified=bool(link.get("verified")),
                running=service["running"],
                paused=worker.store.controls()["paused"],
                contacts=len(worker.identities),
                usage=usage,
                safeguards=getattr(sys.modules.get("conversation_assistant.owner_facts"), "HANDOFF_VERSION", 0),
                **handoff_metrics(worker, self.api),
                away="Active"
                if active
                else "Scheduled"
                if rule["enabled"] and instant(rule["start"]) > instant(worker.clock())
                else "Off",
            )
        if path == "/native/recap":
            worker, _ = m.worker()
            return recap(worker, self.api, q.get("window", "24h"))
        if path == "/api/catchup":
            worker, _ = m.worker()
            return catchup(worker, self.api, q.get("contact"))
        if path == "/api/priorities":
            worker, _ = m.worker()
            return priorities(worker, self.api)
        if path == "/api/patterns":
            worker, _ = m.worker()
            packet = patterns(worker, self.api, q.get("version") == "2")
            return pattern_delta(packet, q.get("known"))
        if path == "/api/insights":
            worker, _ = m.worker()
            scheduled = schedule_receipts() if self.slot == 1 else set()
            folder = m.project / ".private/headless"
            result = analytics(worker, self.api, scheduled, outbox_ids(folder))
            result["watchdog"] = bridge_history(
                folder, self.api.HeadlessClient(folder / "auth.token"), self.api.instant
            )
            result["scheduleKnown"] = scheduled is not None
            return result
        raise Unavailable("Unknown account view.")

    def write(self, path, data):
        name = path.removeprefix("/api/control/")
        if not path.startswith("/api/control/") or name not in CONTROL:
            raise Unavailable("Unsupported control.")
        m = self.model
        # Opening the second workspace must never reinstall the former web panel.
        if name in ("open_second_account", "add_second_account"):
            if self.slot != 1:
                raise Unavailable("Open accounts from the first number.")
            with m.lock:
                if name == "add_second_account":
                    self.api.accounts.create_secondary(self.root, data.get("phone"))
                if not roster(self.api.accounts, self.root)["accounts"][1]["ending"]:
                    raise Unavailable("Add the second number first.")
            return {"status": "second_workspace_ready", "url": "jdlocal://second/"}
        # The app directs this one explicit request to the selected owner's pipe.
        # Leave validation, duplicate checks and the pending state to that model.
        if name == "request_account_contact" and (
            type(data.get("slot")) is not int or data["slot"] != self.slot
        ):
            raise Unavailable("Account mismatch. No contact was added.")
        if name == "send_web_draft":
            worker, _ = m.worker()
            check_reply(worker, self.api, data)
        result = m.action(name, data)
        if name == "contact_choices":
            result["accounts"] = [
                a
                for a in roster(self.api.accounts, self.root)["accounts"]
                if a["ending"]
            ]
        return result


class Schedules:
    """Uses the existing outbox, its locks, epoch checks and exact approval rules."""

    def __init__(self):
        root = activate("WhatsAppScheduler")
        if not (root / ".runtime/queue.sqlite3").is_file():
            raise Unavailable("Existing scheduler queue not found.")
        import scheduler

        self.api = scheduler
        self.store = scheduler.Store()
        self.expected = (scheduler.QueueError, Unavailable)

    def read(self, path, q):
        s = self.store
        if path == "/api/status":
            from bulk_preview import list_previews

            get = s.get_setting
            return dict(
                service="whatsapp-scheduler",
                host=socket.gethostname(),
                timezone="America/Toronto",
                paused=get("paused", True),
                safari_enabled=get("safari_enabled", False),
                execution_backend=get("execution_backend", "safari"),
                execution_enabled=s.execution_ready(),
                android_enabled=get("android_enabled", False),
                contacts=s.list_contacts(),
                messages=s.messages(),
                bulk_previews=list_previews(s),
                last_tick=get("last_tick"),
                caffeine_guard={"enabled": False, "active": False},
                caffeine_guard_error=get("caffeine_guard_last_error"),
                live_send_tested=get("live_send_tested", False),
                setup_check=get("setup_check", None),
            )
        if path == "/api/readiness":
            try:
                return self.api.adapter(s).readiness()
            except self.api.QueueError as e:
                return dict(
                    backend=s.get_setting("execution_backend"),
                    ready=False,
                    blocker=str(e),
                )
        if path == "/api/summary":
            rows = s.messages()
            return dict(
                queueProtocol=1 if callable(getattr(s, "execution_ready", None)) else 0,
                armed=sum(r["state"] == "armed" for r in rows),
                count=len(rows),
                paused=s.get_setting("paused", True),
                enabled=s.execution_ready(),
                tick=s.get_setting("last_tick"),
            )
        if re.fullmatch(r"/bulk-preview/[a-f0-9]{64}", path):
            f = s.path / "import-previews" / (path.split("/")[-1] + ".html")
            if f.is_file() and not f.is_symlink():
                return {"document": f.read_text()}
        raise Unavailable("Unknown schedule view.")

    def write(self, path, data):
        key = path.removeprefix("/api/")
        if not path.startswith("/api/") or key not in SCHEDULE:
            raise Unavailable("Unsupported schedule control.")
        s = self.store
        if key == "pause":
            return dict(ok=True, inflight=s.pause(data.get("paused")))
        if key == "safari-disable":
            return dict(ok=True, inflight=s.disable_execution())
        if key == "dry-run":
            return self.api.dispatcher(s).tick(dry_run=True)
        if key == "draft":
            return s.preview(
                s.create(
                    *(
                        data.get(k)
                        for k in ("contact_id", "body", "when", "fold", "request_id")
                    )
                )
            )
        mid = data.get("id")
        if key == "review":
            return s.preview(mid)
        if key == "edit":
            s.edit(mid, data.get("body"), data.get("when"), data.get("fold"))
            return s.preview(mid)
        if key == "cancel":
            s.cancel(mid)
            return {"ok": True}
        if key == "arm":
            if not s.execution_ready():
                raise Unavailable("Verify the sender before arming.")
            with ARM_LOCK:
                row = s.preview(mid)
                check_queue(s.db, row["account"], row["contact"]["phone"], row["body"], row["due"], mid)
                s.arm(mid, data.get("code"))
            return {"ok": True}
        if key == "contact":
            # The installed headless scheduler permits only its approved binding.
            raise Unavailable("Only the existing verified recipient is supported.")
        if s.get_setting("execution_backend") != "headless":
            raise Unavailable("Headless backend not selected.")
        with s.sender_lock() as acquired:
            if not acquired:
                raise Unavailable("Sender busy.")
            epoch = s.get_setting("safety_epoch", 0)
            binding = s.get_setting("headless_binding", {})
            self.api.adapter(s).prepare(s.contact(binding.get("id")), {})
            with s.connect() as db:
                settings = {
                    r["key"]: json.loads(r["value"])
                    for r in db.execute("SELECT * FROM settings")
                }
                if (
                    settings.get("safety_epoch", 0) != epoch
                    or settings.get("headless_binding") != binding
                    or settings.get("execution_backend") != "headless"
                ):
                    raise Unavailable("Scheduler changed during verification.")
                db.execute(
                    "INSERT OR REPLACE INTO settings VALUES('headless_enabled','true')"
                )
                s._event(
                    db,
                    None,
                    "headless_enabled",
                    "exact_existing_binding_reverified_no_send",
                )
        return dict(ok=True, sent=False, paused=s.get_setting("paused", True))


def dispatch(model, packet):
    method = packet["method"]
    url = urlsplit(packet["path"])
    if url.netloc or url.scheme or url.fragment:
        raise Unavailable("Invalid local operation.")
    if method == "GET":
        return model.read(url.path, {k: v[0] for k, v in parse_qs(url.query).items()})
    if method != "POST" or url.query:
        raise Unavailable("Unsupported request.")
    body = packet["body"]
    limit = (
        8388608
        if url.path == "/api/control/import_studio_chat"
        else 65536
        if isinstance(model, Schedules)
        else 18000
    )
    if not isinstance(body, str) or not 0 < len(body.encode()) <= limit:
        raise Unavailable("Invalid request size.")
    data = json.loads(body)
    if not isinstance(data, dict):
        raise Unavailable("Invalid request.")
    return model.write(url.path, data)


def main():
    os.umask(0o077)
    slot = int(sys.argv[1])
    if slot not in (1, 2, 3):
        return 2
    model = Schedules() if slot == 3 else Assistant(slot)
    lock = threading.Lock()
    out = sys.stdout
    sys.stdout = sys.stderr

    def answer(packet):
        result = {"id": packet["id"]}
        try:
            result["value"] = dispatch(model, packet)
        except model.expected as e:
            result["error"] = str(e)
        except Exception:
            result["error"] = (
                "Local request failed. Check current state before trying again."
            )
        encoded = json.dumps(result, separators=(",", ":"))
        with lock:
            print(encoded, file=out, flush=True)

    with ThreadPoolExecutor(max_workers=5) as pool:
        for line in sys.stdin.buffer:
            pool.submit(answer, json.loads(line))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
