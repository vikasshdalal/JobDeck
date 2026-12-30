"""Local, transactional outbox. No network or browser access in this module."""

from __future__ import annotations
import contextlib
import fcntl
import hashlib
import json
import os
import re
import sqlite3
import time
import uuid
from datetime import datetime, timezone
from pathlib import Path
from zoneinfo import ZoneInfo
from wake_state import sleep_marker, changed as wake_changed

ZONE = ZoneInfo("America/Toronto")
DEFAULT_DATA = Path(__file__).resolve().parent / ".runtime"
TERMINAL = {"sent", "cancelled", "missed", "blocked", "uncertain"}


class QueueError(ValueError):
    pass


def phone(value):
    if not isinstance(value, str) or not re.fullmatch(r"\+[1-9][0-9]{7,14}", value):
        raise QueueError(
            "Use a full international phone number, for example +14165550123."
        )
    return value


def local_time(value, fold=None):
    """Reject nonexistent local dates; require an explicit fold during DST overlap."""
    try:
        naive = datetime.fromisoformat(value)
    except (ValueError, TypeError):
        raise QueueError("Enter a valid Toronto date and time.") from None
    if naive.tzinfo is not None:
        raise QueueError("Enter a local Toronto time without an offset.")
    candidates = []
    for f in (0, 1):
        aware = naive.replace(tzinfo=ZONE, fold=f)
        if (
            aware.astimezone(timezone.utc).astimezone(ZONE).replace(tzinfo=None)
            == naive
        ):
            if not candidates or aware.utcoffset() != candidates[0][1].utcoffset():
                candidates.append((f, aware))
    if not candidates:
        raise QueueError(
            "This Toronto time does not exist because clocks move forward."
        )
    if len(candidates) > 1 and (type(fold) is not int or fold not in (0, 1)):
        raise QueueError(
            "This Toronto time occurs twice. Choose first or second occurrence."
        )
    chosen = next((a for f, a in candidates if f == fold), candidates[0][1])
    return chosen.timestamp(), chosen.isoformat(timespec="seconds")


def approval(row):
    exact = {
        k: row[k]
        for k in (
            "id",
            "revision",
            "contact_id",
            "body",
            "due",
            "account",
            "identity_hash",
            "local_time",
        )
    }
    return hashlib.sha256(
        json.dumps(exact, ensure_ascii=False, sort_keys=True).encode()
    ).hexdigest()


def execution_enabled(settings):
    backend = settings.get("execution_backend", "safari")
    return (
        settings.get("headless_enabled", False)
        if backend == "headless"
        else settings.get("android_enabled", False)
        if backend == "android"
        else settings.get("safari_enabled", False)
        if backend == "safari"
        else False
    )


def contact_backend_matches(settings, contact):
    preview = json.loads(contact["preview"])
    backend = settings.get("execution_backend", "safari")
    if backend == "headless":
        binding = settings.get("headless_binding", {})
        return bool(binding.get("migration_id")) and all(
            binding.get(k) == contact[k]
            for k in ("id", "phone", "account", "identity_hash")
        )
    if backend == "android":
        config = settings.get("android_config", {})
        return preview.get("backend") == "android" and all(
            preview.get(k) == config.get(k) for k in ("avd", "serial")
        )
    return backend == "safari" and preview.get("backend", "safari") == "safari"


class Store:
    def __init__(self, path=DEFAULT_DATA, clock=time.time):
        self.path = Path(path).resolve()
        self.path.mkdir(mode=0o700, parents=True, exist_ok=True)
        self.path.chmod(0o700)
        self.db = self.path / "queue.sqlite3"
        self.clock = clock
        with self.connect() as db:
            db.executescript("""
            CREATE TABLE IF NOT EXISTS settings(key TEXT PRIMARY KEY,value TEXT NOT NULL);
            INSERT OR IGNORE INTO settings VALUES('paused','true');
            INSERT OR IGNORE INTO settings VALUES('safety_epoch','0');
            INSERT OR IGNORE INTO settings VALUES('pause_epoch','0');
            CREATE TABLE IF NOT EXISTS contacts(
              id TEXT PRIMARY KEY,name TEXT NOT NULL,phone TEXT NOT NULL UNIQUE,account TEXT NOT NULL,
              identity_hash TEXT NOT NULL,preview TEXT NOT NULL,verified REAL NOT NULL);
            CREATE TABLE IF NOT EXISTS messages(
              id TEXT PRIMARY KEY,revision INTEGER NOT NULL,contact_id TEXT NOT NULL,body TEXT NOT NULL,
              due REAL NOT NULL,local_time TEXT NOT NULL,account TEXT NOT NULL,identity_hash TEXT NOT NULL,
              state TEXT NOT NULL,approval_hash TEXT,attempt TEXT,reason TEXT,evidence TEXT,
              created REAL NOT NULL,updated REAL NOT NULL, FOREIGN KEY(contact_id) REFERENCES contacts(id));
            CREATE TABLE IF NOT EXISTS events(id INTEGER PRIMARY KEY,ts REAL NOT NULL,
              message_id TEXT,state TEXT NOT NULL,reason TEXT);
            """)
        self.db.chmod(0o600)

    @contextlib.contextmanager
    def connect(self):
        db = sqlite3.connect(self.db, timeout=10, isolation_level=None)
        db.row_factory = sqlite3.Row
        db.execute("PRAGMA foreign_keys=ON")
        db.execute("PRAGMA synchronous=FULL")
        try:
            db.execute("BEGIN IMMEDIATE")
            yield db
            db.commit()
        except BaseException:
            db.rollback()
            raise
        finally:
            db.close()

    @contextlib.contextmanager
    def sender_lock(self):
        p = self.path / "sender.lock"
        fd = os.open(p, os.O_RDWR | os.O_CREAT, 0o600)
        try:
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                yield False
            else:
                yield True
        finally:
            os.close(fd)

    def get_setting(self, key, default=None):
        with self.connect() as db:
            row = db.execute(
                "SELECT value FROM settings WHERE key=?", (key,)
            ).fetchone()
            return json.loads(row[0]) if row else default

    def set_setting(self, key, value):
        with self.connect() as db:
            db.execute(
                "INSERT OR REPLACE INTO settings VALUES(?,?)", (key, json.dumps(value))
            )

    def pause(self, paused):
        if type(paused) is not bool:
            raise QueueError("Pause must be true or false.")
        with self.connect() as db:
            db.execute(
                "INSERT OR REPLACE INTO settings VALUES(?,?)",
                ("paused", json.dumps(paused)),
            )
            db.execute(
                "UPDATE settings SET value=CAST(value AS INTEGER)+1 WHERE key='pause_epoch'"
            )
            return (
                [
                    r[0]
                    for r in db.execute("SELECT id FROM messages WHERE state='sending'")
                ]
                if paused
                else []
            )

    def begin_activation_pause(self):
        """Pause internally without overwriting or advancing an owner's intent."""
        with self.connect() as db:
            settings = {
                r["key"]: json.loads(r["value"])
                for r in db.execute("SELECT * FROM settings")
            }
            if settings.get("paused", True):
                raise QueueError("Owner pause preserved; batch activation not started.")
            generation = settings.get("pause_epoch", 0)
            db.execute("INSERT OR REPLACE INTO settings VALUES('paused','true')")
            return generation

    def execution_ready(self):
        with self.connect() as db:
            settings = {
                r["key"]: json.loads(r["value"])
                for r in db.execute("SELECT * FROM settings")
            }
            return bool(execution_enabled(settings))

    def select_android(self, config):
        with self.sender_lock() as locked:
            if not locked:
                raise QueueError("sender_busy")
            with self.connect() as db:
                if db.execute(
                    "SELECT 1 FROM messages WHERE state IN ('dispatching','sending','uncertain')"
                ).fetchone():
                    raise QueueError("resolve_inflight_attempt_first")
                values = {
                    "execution_backend": "android",
                    "android_config": config,
                    "android_enabled": False,
                    "safari_enabled": False,
                    "paused": True,
                    "live_send_tested": False,
                }
                for key, value in values.items():
                    db.execute(
                        "INSERT OR REPLACE INTO settings VALUES(?,?)",
                        (key, json.dumps(value)),
                    )
                pending = [
                    r[0]
                    for r in db.execute(
                        "SELECT id FROM messages WHERE state IN ('draft','armed')"
                    )
                ]
                db.execute(
                    "UPDATE messages SET state='draft',revision=revision+1,approval_hash=NULL WHERE state IN ('draft','armed')"
                )
                for mid in pending:
                    self._event(
                        db,
                        mid,
                        "draft",
                        "execution_backend_changed_requires_verification",
                    )
                db.execute(
                    "UPDATE settings SET value=CAST(value AS INTEGER)+1 WHERE key IN ('safety_epoch','pause_epoch')"
                )
                self._event(
                    db, None, "backend_selected", "android_pending_verification"
                )

    def enable_android(self, expected_epoch):
        with self.connect() as db:
            settings = {
                r["key"]: json.loads(r["value"])
                for r in db.execute("SELECT * FROM settings")
            }
            if (
                settings.get("execution_backend") != "android"
                or settings.get("safety_epoch", 0) != expected_epoch
            ):
                raise QueueError("android_disabled_during_setup")
            db.execute(
                "INSERT OR REPLACE INTO settings VALUES('android_enabled','true')"
            )

    def disable_execution(self):
        inflight = self.disable_safari()
        self.set_setting("android_enabled", False)
        self.set_setting("headless_enabled", False)
        return inflight

    def disable_safari(self):
        with self.connect() as db:
            db.execute("INSERT OR REPLACE INTO settings VALUES('paused','true')")
            db.execute(
                "UPDATE settings SET value=CAST(value AS INTEGER)+1 WHERE key='pause_epoch'"
            )
            db.execute(
                "INSERT OR REPLACE INTO settings VALUES('safari_enabled','false')"
            )
            epoch = (
                json.loads(
                    db.execute(
                        "SELECT value FROM settings WHERE key='safety_epoch'"
                    ).fetchone()[0]
                )
                + 1
            )
            db.execute(
                "UPDATE settings SET value=? WHERE key='safety_epoch'",
                (json.dumps(epoch),),
            )
            return [
                r[0]
                for r in db.execute("SELECT id FROM messages WHERE state='sending'")
            ]

    def enable_safari(self, expected_epoch):
        with self.connect() as db:
            epoch = json.loads(
                db.execute(
                    "SELECT value FROM settings WHERE key='safety_epoch'"
                ).fetchone()[0]
            )
            if epoch != expected_epoch:
                raise QueueError("safari_disabled_during_setup")
            db.execute(
                "INSERT OR REPLACE INTO settings VALUES('safari_enabled','true')"
            )

    def _event(self, db, mid, state, reason=None):
        db.execute(
            "INSERT INTO events(ts,message_id,state,reason) VALUES(?,?,?,?)",
            (self.clock(), mid, state, reason),
        )

    def list_contacts(self):
        with self.connect() as db:
            return [dict(r) for r in db.execute("SELECT * FROM contacts ORDER BY name")]

    def save_contact(self, name, number, account, preview):
        name = name.strip() if isinstance(name, str) else ""
        if not 1 <= len(name) <= 100:
            raise QueueError("Enter a contact name, up to 100 characters.")
        number, account = phone(number), phone(account)
        if (
            preview.get("phone") != number
            or preview.get("account") != account
            or not preview.get("title")
        ):
            raise QueueError("Safari did not verify both phone numbers.")
        identity = hashlib.sha256(
            json.dumps(
                {"phone": number, "account": account, "title": preview["title"]},
                sort_keys=True,
            ).encode()
        ).hexdigest()
        cid = uuid.uuid4().hex
        with self.connect() as db:
            existing = db.execute(
                "SELECT id FROM contacts WHERE phone=?", (number,)
            ).fetchone()
            if existing:
                cid = existing["id"]
                db.execute(
                    "UPDATE contacts SET name=?,account=?,identity_hash=?,preview=?,verified=? WHERE id=?",
                    (name, account, identity, json.dumps(preview), self.clock(), cid),
                )
                pending = [
                    r[0]
                    for r in db.execute(
                        "SELECT id FROM messages WHERE contact_id=? AND state IN ('draft','armed')",
                        (cid,),
                    )
                ]
                db.execute(
                    "UPDATE messages SET account=?,identity_hash=?,revision=revision+1,state='draft',approval_hash=NULL,updated=? WHERE contact_id=? AND state IN ('draft','armed')",
                    (account, identity, self.clock(), cid),
                )
                for mid in pending:
                    self._event(db, mid, "draft", "contact_reverified_requires_review")
            else:
                db.execute(
                    "INSERT INTO contacts VALUES(?,?,?,?,?,?,?)",
                    (
                        cid,
                        name,
                        number,
                        account,
                        identity,
                        json.dumps(preview),
                        self.clock(),
                    ),
                )
            self._event(db, None, "contact_verified")
        return cid

    def contact(self, cid):
        with self.connect() as db:
            r = db.execute("SELECT * FROM contacts WHERE id=?", (cid,)).fetchone()
            if not r:
                raise QueueError("Choose a verified contact.")
            return dict(r)

    def create(self, cid, body, when, fold=None, mid=None):
        contact = self.contact(cid)
        body = self.validate_body(body)
        due, label = local_time(when, fold)
        if due <= self.clock() + 30:
            raise QueueError("Choose a time at least 30 seconds in the future.")
        mid = mid or uuid.uuid4().hex
        if not re.fullmatch(r"[a-f0-9]{32}", mid):
            raise QueueError("Invalid request ID.")
        values = (
            mid,
            1,
            cid,
            body,
            due,
            label,
            contact["account"],
            contact["identity_hash"],
            "draft",
            None,
            None,
            None,
            None,
            self.clock(),
            self.clock(),
        )
        with self.connect() as db:
            existing = db.execute(
                "SELECT * FROM messages WHERE id=?", (mid,)
            ).fetchone()
            if existing:
                if (existing["contact_id"], existing["body"], existing["due"]) != (
                    cid,
                    body,
                    due,
                ):
                    raise QueueError(
                        "This request ID already belongs to a different message."
                    )
                return mid
            db.execute(
                "INSERT INTO messages VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", values
            )
            self._event(db, mid, "draft")
        return mid

    @staticmethod
    def validate_body(body):
        if (
            not isinstance(body, str)
            or not body.strip()
            or len(body) > 4000
            or "\x00" in body
            or "\r" in body
        ):
            raise QueueError("Enter 1–4000 characters; use normal line breaks.")
        return body

    def message(self, mid):
        with self.connect() as db:
            r = db.execute("SELECT * FROM messages WHERE id=?", (mid,)).fetchone()
            if not r:
                raise QueueError("Message not found.")
            return dict(r)

    def preview(self, mid):
        row = self.message(mid)
        row["contact"] = self.contact(row["contact_id"])
        row["review_code"] = approval(row)[:12]
        return row

    def messages(self):
        with self.connect() as db:
            return [
                dict(r)
                for r in db.execute(
                    "SELECT m.*,c.name,c.phone FROM messages m JOIN contacts c ON m.contact_id=c.id WHERE m.state IN ('draft','armed','dispatching','sending') OR m.id IN (SELECT id FROM messages WHERE state NOT IN ('draft','armed','dispatching','sending') ORDER BY due DESC LIMIT 300) ORDER BY m.due DESC"
                )
            ]

    def edit(self, mid, body, when, fold=None):
        body = self.validate_body(body)
        due, label = local_time(when, fold)
        if due <= self.clock() + 30:
            raise QueueError("Choose a future time at least 30 seconds away.")
        with self.connect() as db:
            r = db.execute("SELECT state FROM messages WHERE id=?", (mid,)).fetchone()
            if not r or r["state"] not in {"draft", "armed"}:
                raise QueueError(
                    "Only a draft or a message waiting to dispatch can be edited."
                )
            db.execute(
                "UPDATE messages SET body=?,due=?,local_time=?,revision=revision+1,state='draft',"
                "approval_hash=NULL,updated=? WHERE id=?",
                (body, due, label, self.clock(), mid),
            )
            self._event(db, mid, "draft", "edited_requires_review")

    def arm(self, mid, code):
        if self.get_setting("execution_backend") == "headless":
            with self.sender_lock() as locked:
                if not locked:
                    raise QueueError("sender_busy_retry_review_after_dispatch")
                return self._arm(mid, code)
        return self._arm(mid, code)

    def _arm(self, mid, code):
        with self.connect() as db:
            r = db.execute("SELECT * FROM messages WHERE id=?", (mid,)).fetchone()
            if not r or r["state"] != "draft":
                raise QueueError(
                    "Only drafts can be armed. Reschedule blocked/missed/uncertain messages as a new draft."
                )
            settings = {
                x["key"]: json.loads(x["value"])
                for x in db.execute("SELECT * FROM settings")
            }
            contact = db.execute(
                "SELECT * FROM contacts WHERE id=?", (r["contact_id"],)
            ).fetchone()
            if not contact_backend_matches(settings, contact):
                raise QueueError("selected_backend_contact_verification_required")
            if not isinstance(code, str) or code != approval(r)[:12]:
                raise QueueError(
                    "Review changed. Refresh and enter its current review code."
                )
            if r["due"] <= self.clock() + 10:
                raise QueueError(
                    "This time is too close or passed. Edit the schedule first."
                )
            if settings.get("execution_backend") == "headless":
                from headless_adapter import record_reviewed_entry

                record_reviewed_entry(self, r, approval(r), settings)
            db.execute(
                "UPDATE messages SET state='armed',approval_hash=?,updated=? WHERE id=?",
                (approval(r), self.clock(), mid),
            )
            self._event(db, mid, "armed")

    def cancel(self, mid):
        with self.connect() as db:
            r = db.execute("SELECT state FROM messages WHERE id=?", (mid,)).fetchone()
            if not r or r["state"] not in {"draft", "armed"}:
                raise QueueError(
                    "Only drafts or waiting messages can be cancelled. Dispatch has already started."
                )
            db.execute(
                "UPDATE messages SET state='cancelled',updated=? WHERE id=?",
                (self.clock(), mid),
            )
            self._event(db, mid, "cancelled")

    def finish(self, mid, state, reason=None, evidence=None):
        with self.connect() as db:
            db.execute(
                "UPDATE messages SET state=?,reason=?,evidence=?,updated=? WHERE id=?",
                (
                    state,
                    reason,
                    json.dumps(evidence) if evidence else None,
                    self.clock(),
                    mid,
                ),
            )
            self._event(db, mid, state, reason)

    def recover(self):
        with self.connect() as db:
            ids = [
                r[0]
                for r in db.execute(
                    "SELECT id FROM messages WHERE state IN ('dispatching','sending')"
                )
            ]
            for mid in ids:
                db.execute(
                    "UPDATE messages SET state='uncertain',reason='interrupted_dispatch_no_auto_retry',updated=? WHERE id=?",
                    (self.clock(), mid),
                )
                self._event(db, mid, "uncertain", "interrupted_dispatch_no_auto_retry")

    def commit_send(self, mid, attempt, expected_approval):
        # This is the durable, serialized cancellation boundary. A later pause
        # reports this attempt as already in flight, even if Apple Events has not
        # delivered its click yet. No transaction is held across browser work.
        with self.connect() as db:
            r = db.execute("SELECT * FROM messages WHERE id=?", (mid,)).fetchone()
            if not r or r["state"] != "dispatching" or r["attempt"] != attempt:
                raise QueueError("attempt_no_longer_dispatchable")
            settings = {
                x["key"]: json.loads(x["value"])
                for x in db.execute("SELECT * FROM settings")
            }
            if settings.get("paused", True) or not execution_enabled(settings):
                raise QueueError("paused_or_disabled_before_commit")
            contact = db.execute(
                "SELECT * FROM contacts WHERE id=?", (r["contact_id"],)
            ).fetchone()
            if not contact_backend_matches(settings, contact):
                raise QueueError("execution_contact_verification_changed")
            if not r["due"] <= self.clock() <= r["due"] + 45:
                raise QueueError("outside_approved_send_window")
            if (
                r["approval_hash"] != expected_approval
                or approval(r) != expected_approval
            ):
                raise QueueError("approval_changed")
            db.execute(
                "UPDATE messages SET state='sending',updated=? WHERE id=?",
                (self.clock(), mid),
            )
            self._event(db, mid, "sending", "send_committed_no_automatic_retry")

    def claim(self, gap=False):
        now = self.clock()
        with self.connect() as db:
            rows = db.execute(
                "SELECT * FROM messages WHERE state='armed' AND due<=? ORDER BY due",
                (now,),
            ).fetchall()
            paused = json.loads(
                db.execute("SELECT value FROM settings WHERE key='paused'").fetchone()[
                    0
                ]
            )
            chosen = None
            for r in rows:
                if paused or gap or now - r["due"] > 45:
                    reason = (
                        "paused_at_due_time" if paused else "scheduler_gap_or_overdue"
                    )
                    db.execute(
                        "UPDATE messages SET state='missed',reason=?,updated=? WHERE id=?",
                        (reason, now, r["id"]),
                    )
                    self._event(db, r["id"], "missed", reason)
                elif chosen is None:
                    if r["approval_hash"] != approval(r):
                        db.execute(
                            "UPDATE messages SET state='blocked',reason='approval_mismatch',updated=? WHERE id=?",
                            (now, r["id"]),
                        )
                        self._event(db, r["id"], "blocked", "approval_mismatch")
                    else:
                        chosen = dict(r)
                        chosen["attempt"] = uuid.uuid4().hex
                        db.execute(
                            "UPDATE messages SET state='dispatching',attempt=?,updated=? WHERE id=?",
                            (chosen["attempt"], now, r["id"]),
                        )
                        self._event(db, r["id"], "dispatching")
                else:
                    # Never dump a batch after a delay, or send simultaneous messages.
                    db.execute(
                        "UPDATE messages SET state='missed',reason='overlapping_send_requires_reschedule',updated=? WHERE id=?",
                        (now, r["id"]),
                    )
                    self._event(
                        db, r["id"], "missed", "overlapping_send_requires_reschedule"
                    )
            return chosen


class Dispatcher:
    def __init__(self, store, browser, ready, wake_clock=sleep_marker):
        self.store, self.browser, self.ready = store, browser, ready
        self.wake_clock = wake_clock

    def tick(self, dry_run=False):
        if dry_run:
            return {
                "dry_run": True,
                "paused": self.store.get_setting("paused", True),
                "counts": {
                    s: sum(m["state"] == s for m in self.store.messages())
                    for s in ["draft", "armed", "sent", "uncertain", "missed"]
                },
                "browser_touched": False,
            }
        with self.store.sender_lock() as acquired:
            if not acquired:
                return {"state": "busy"}
            self.store.recover()
            now = self.store.clock()
            previous = self.store.get_setting("last_tick")
            try:
                marker = self.wake_clock()
            except Exception:
                marker = None
            last_marker = self.store.get_setting("last_wake_marker")
            self.store.set_setting("last_tick", now)
            self.store.set_setting("last_wake_marker", marker)
            # First start or backwards clock changes cannot safely dispatch past-due jobs.
            gap = (
                previous is None
                or now < previous
                or now - previous > 35
                or wake_changed(last_marker, marker)
            )
            row = self.store.claim(gap)
            if not row:
                return {"state": "idle"}
            clicked = False
            try:
                if not self.store.execution_ready():
                    raise QueueError("execution_setup_not_enabled")
                self.ready()
                contact = self.store.contact(row["contact_id"])
                prepared = self.browser.prepare(contact, row)
                # Approval is checked in durable storage immediately before the one send click.
                current = self.store.message(row["id"])
                if (
                    self.store.get_setting("paused", True)
                    or not row["due"] <= self.store.clock() <= row["due"] + 45
                ):
                    raise QueueError("paused_or_expired_during_preparation")
                if current["approval_hash"] != approval(current):
                    raise QueueError("approval_changed")
                self.ready()
                try:
                    current_marker = self.wake_clock()
                except Exception:
                    current_marker = None
                if wake_changed(marker, current_marker):
                    raise QueueError("wake_during_preparation")
                self.store.commit_send(row["id"], row["attempt"], row["approval_hash"])
                # After this durable boundary, pause reports an in-flight send.
                # Any failure is uncertain, including one before the actual click.
                clicked = True
                evidence = self.browser.send(prepared, row["body"])
                if (
                    not evidence
                    or not evidence.get("receipt")
                    or not evidence.get("message_hash")
                ):
                    raise QueueError("send_evidence_not_observed")
                self.store.finish(row["id"], "sent", evidence=evidence)
                try:
                    close = getattr(self.browser, "close_after_sent", None)
                    if callable(close):
                        close()
                except Exception:
                    pass  # Sent is durable; owner focus prevents cleanup, never retries.
                return {"state": "sent", "id": row["id"]}
            except Exception as exc:
                # Never put bodies, raw DOM, AppleScript source or third-party errors in logs.
                reason = (
                    str(exc)
                    if isinstance(exc, QueueError)
                    else "adapter_or_system_error"
                )
                reason = (
                    reason
                    if re.fullmatch(r"[a-z0-9_]{1,100}", reason)
                    else "setup_or_identity_check_failed"
                )
                state = "uncertain" if clicked else "blocked"
                self.store.finish(row["id"], state, reason)
                return {"state": state, "id": row["id"], "reason": reason}
