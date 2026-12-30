"""Private, append-only, hash-chained journals. No third-party dependencies.

The hash chain detects accidental corruption; it is not an authenticated signature
against someone who can rewrite all local files. Keep the whole directory in backup.
"""

from __future__ import annotations

from contextlib import contextmanager
from copy import deepcopy
import fcntl
import json
import os
from pathlib import Path
import stat
import time
import threading

from .types import AssistantError, Contact, Message, canonical, digest, instant, utcnow


MAX_EVENT_BYTES = 65536
ZERO_HASH = "0" * 64


def check_path(path: Path) -> None:
    """Refuse symlinks in every existing path component, without following them."""
    path = path.absolute()
    for part in (path, *path.parents):
        if part.is_symlink():
            raise AssistantError("symlink_path_refused")


def private_dir(path: Path) -> None:
    check_path(path)
    if not path.exists():
        path.mkdir(mode=0o700, parents=False)
    info = path.stat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid():
        raise AssistantError("private_directory_owner_or_type")
    if stat.S_IMODE(info.st_mode) & 0o077:
        raise AssistantError("private_directory_permissions")


def open_private(path: Path, *, write: bool = False, create: bool = False) -> int:
    check_path(path)
    flags = os.O_RDWR if write else os.O_RDONLY
    if create:
        flags |= os.O_CREAT
    flags |= getattr(os, "O_NOFOLLOW", 0)
    fd = os.open(path, flags, 0o600)
    info = os.fstat(fd)
    if (
        not stat.S_ISREG(info.st_mode)
        or info.st_uid != os.getuid()
        or info.st_nlink != 1
        or stat.S_IMODE(info.st_mode) & 0o077
    ):
        os.close(fd)
        raise AssistantError("private_file_owner_type_or_permissions")
    return fd


def sync_directory(path: Path) -> None:
    fd = os.open(path, os.O_RDONLY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


class Store:
    def __init__(
        self,
        root: Path,
        contacts: tuple[Contact, ...],
        *,
        clock=utcnow,
        allow_live_archive=False,
        empty_account=None,
    ):
        self.root = Path(root).absolute()
        self.clock = clock
        self._cache_lock = threading.RLock()
        self._lock_state = threading.local()
        self._journal_cache = {}
        self.contacts: dict[str, Contact] = {}
        self.synthetic = all(c.synthetic for c in contacts) and not (
            allow_live_archive and empty_account and not contacts
        )
        if any(c.synthetic for c in contacts) and not self.synthetic:
            raise AssistantError("mixed_live_fixture_scope_refused")
        for contact in contacts:
            contact.validate(allow_live_archive=allow_live_archive)
            if contact.id in self.contacts:
                raise AssistantError("duplicate_contact_id")
            if any(
                c.address == contact.address and c.account == contact.account
                for c in self.contacts.values()
            ):
                raise AssistantError("duplicate_contact_address")
            self.contacts[contact.id] = contact
        # No recursive parent creation: never chmod or alter a parent directory.
        private_dir(self.root)
        with self.lock():
            scope = self.root / "scope.json"
            expected = {
                "schema_version": 1,
                "scope": "synthetic_only" if self.synthetic else "live_local_archive",
                "contacts": {
                    c.id: {"account": c.account, "address": c.address} for c in contacts
                },
            }
            if scope.exists():
                fd = open_private(scope)
                with os.fdopen(fd, "r", encoding="utf-8") as file:
                    try:
                        actual = json.load(file)
                    except (ValueError, UnicodeError):
                        raise AssistantError("invalid_scope") from None
                # Enrollment metadata accompanies an otherwise exact scope.
                if {k: v for k, v in actual.items() if k != "enrollments"} != expected:
                    raise AssistantError("scope_or_enrollment_changed")
            else:
                # Unknown directories with journals must never be adopted as fixtures.
                if any(p.name != "store.lock" for p in self.root.iterdir()):
                    raise AssistantError("unrecognized_data_directory")
                fd = open_private(scope, write=True, create=True)
                with os.fdopen(fd, "wb") as file:
                    file.write(canonical(expected) + b"\n")
                    file.flush()
                    os.fsync(file.fileno())
                sync_directory(self.root)
            for contact in contacts:
                private_dir(self.root / contact.id)
                self._verified_events(
                    self.root / contact.id / "conversation.jsonl", contact.id
                )
            self._verified_events(self.root / "control.jsonl", "global")

    @contextmanager
    def lock(self):
        fd = open_private(self.root / "store.lock", write=True, create=True)
        acquired = False
        try:
            # Panel reads and journal appends can overlap briefly. Wait only
            # for this short store lock, never remove it or bypass its owner.
            deadline = time.monotonic() + 1.0
            while True:
                try:
                    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    break
                except BlockingIOError:
                    remaining = deadline - time.monotonic()
                    if remaining <= 0:
                        raise AssistantError("assistant_busy") from None
                    time.sleep(min(0.05, remaining))
            acquired = True
            self._lock_state.held = True
            yield
        finally:
            if acquired:
                self._lock_state.held = False
            os.close(fd)

    def contact(self, contact_id: str) -> Contact:
        try:
            return self.contacts[contact_id]
        except (KeyError, TypeError):
            raise AssistantError("contact_not_allowlisted") from None

    def path(self, contact_id: str) -> Path:
        self.contact(contact_id)
        return self.root / contact_id / "conversation.jsonl"

    def _read(self, path: Path, owner: str) -> list[dict]:
        # Callers receive isolated values, never mutable entries from the cache.
        events = self._verified_events(path, owner)
        with self._cache_lock:
            return deepcopy(events)

    @staticmethod
    def _version(info):
        return (
            info.st_dev,
            info.st_ino,
            info.st_size,
            info.st_mtime_ns,
            info.st_ctime_ns,
        )

    def _verified_events(self, path: Path, owner: str) -> list[dict]:
        """Internal read-only view. Revalidate every externally changed journal.

        Only our own locked append can extend a verified cache. An external
        append, rewrite, replacement or truncation triggers full hash validation.
        """
        check_path(path)
        with self._cache_lock:
            if not path.exists():
                self._journal_cache.pop(path, None)
                return []
            fd = open_private(path)
            try:
                version = self._version(os.fstat(fd))
            finally:
                os.close(fd)
            cached = self._journal_cache.get(path)
            if cached and cached["owner"] == owner and cached["version"] == version:
                return cached["events"]
        # A cache miss needs a stable snapshot. Take the process-shared lock
        # before the cache mutex, matching writers' lock order. This prevents
        # normal concurrent appends from turning a read into a busy/error view.
        if getattr(self._lock_state, "held", False):
            with self._cache_lock:
                return self._load_verified_events(path, owner)
        with self.lock():
            with self._cache_lock:
                return self._load_verified_events(path, owner)

    def _load_verified_events(self, path: Path, owner: str) -> list[dict]:
        check_path(path)
        if not path.exists():
            self._journal_cache.pop(path, None)
            return []
        fd = open_private(path)
        version = self._version(os.fstat(fd))
        cached = self._journal_cache.get(path)
        if cached and cached["owner"] == owner and cached["version"] == version:
            os.close(fd)
            return cached["events"]
        events = []
        previous = ZERO_HASH
        try:
            with os.fdopen(fd, "rb") as file:
                for number, line in enumerate(file, 1):
                    if len(line) > MAX_EVENT_BYTES or not line.endswith(b"\n"):
                        raise AssistantError("journal_partial_or_oversized_record")
                    event = json.loads(line)
                    claimed = event.pop("hash")
                    if (
                        event.get("schema_version") != 1
                        or event.get("sequence") != number
                        or event.get("contact_id") != owner
                        or event.get("previous_hash") != previous
                        or digest(event) != claimed
                    ):
                        raise AssistantError("journal_integrity_failed")
                    event["hash"] = claimed
                    events.append(event)
                    previous = claimed
                if self._version(os.fstat(file.fileno())) != version:
                    raise AssistantError("assistant_busy")
            if self._version(path.stat()) != version:
                raise AssistantError("assistant_busy")
        except AssistantError:
            raise
        except (ValueError, UnicodeError, KeyError, AttributeError, TypeError):
            raise AssistantError("journal_integrity_failed") from None
        self._journal_cache[path] = {
            "owner": owner,
            "version": version,
            "events": events,
        }
        return events

    def events(self, contact_id: str) -> list[dict]:
        return self._read(self.path(contact_id), contact_id)

    def _append(
        self, owner: str, kind: str, payload: dict, *, verified_tail=None
    ) -> dict:
        with self._cache_lock:
            return self._append_cached(
                owner, kind, payload, verified_tail=verified_tail
            )

    def _append_cached(
        self, owner: str, kind: str, payload: dict, *, verified_tail=None
    ) -> dict:
        path = self.root / "control.jsonl" if owner == "global" else self.path(owner)
        if verified_tail is None:
            events = self._verified_events(path, owner)
            verified_tail = (len(events), events[-1]["hash"] if events else ZERO_HASH)
        sequence, previous_hash = verified_tail
        event = {
            "schema_version": 1,
            "sequence": sequence + 1,
            "contact_id": owner,
            "recorded_at": self.clock(),
            "kind": kind,
            "synthetic": self.synthetic,
            "payload": payload,
            "previous_hash": previous_hash,
        }
        event["hash"] = digest(event)
        data = canonical(event) + b"\n"
        if len(data) > MAX_EVENT_BYTES:
            raise AssistantError("journal_event_too_large")
        fd = open_private(path, write=True, create=True)
        try:
            cached = self._journal_cache.get(path)
            cache_matches = (
                cached
                and cached["owner"] == owner
                and cached["version"] == self._version(os.fstat(fd))
                and len(cached["events"]) == sequence
                and (cached["events"][-1]["hash"] if sequence else ZERO_HASH)
                == previous_hash
            )
            os.lseek(fd, 0, os.SEEK_END)
            remaining = memoryview(data)
            while remaining:
                written = os.write(fd, remaining)
                if written <= 0:
                    raise AssistantError("journal_write_failed")
                remaining = remaining[written:]
            os.fsync(fd)
            if cache_matches:
                cached["events"].append(deepcopy(event))
                cached["version"] = self._version(os.fstat(fd))
            else:
                self._journal_cache.pop(path, None)
        finally:
            os.close(fd)
        sync_directory(path.parent)
        return event

    def append(self, owner: str, kind: str, payload: dict) -> dict:
        with self.lock():
            return self._append(owner, kind, payload)

    def controls(self) -> dict:
        result = {"paused": True, "reason": "disabled_by_default"}
        events = self._verified_events(self.root / "control.jsonl", "global")
        with self._cache_lock:
            for event in reversed(events):
                if event["kind"] == "global_pause":
                    return deepcopy(event["payload"])
        return result

    def visitor_notice_count(self, claim: str, target: str | None = None) -> int | None:
        """One confirmed notice, zero attempts, or None for an unresolved claim."""
        events = self._verified_events(self.root / "control.jsonl", "global")
        with self._cache_lock:
            outcomes = {}
            for event in reversed(events):
                if event["kind"] == "away_visitor_verified":
                    outcomes[event["payload"]["nonce"]] = 1
                elif event["kind"] == "away_visitor_not_started":
                    outcomes[event["payload"]["nonce"]] = 0
                elif (
                    event["kind"] == "away_visitor_claimed"
                    and event["payload"]["claim"] == claim
                ):
                    outcome = outcomes.get(event["payload"]["nonce"])
                    if outcome != 0:
                        return outcome
                    if target is not None and event["payload"]["target"] == target:
                        return None  # Never attempt the same visitor turn twice.
        return 0

    def latest_capture_block(self, contact_id: str) -> int:
        """Find a failed capture since the last completed contact evaluation."""
        self.contact(contact_id)
        events = self._verified_events(self.root / "control.jsonl", "global")
        with self._cache_lock:
            for event in reversed(events):
                data = event["payload"]
                if (
                    event["kind"] != "live_audit"
                    or data.get("contact_id") != contact_id
                ):
                    continue
                if data.get("status") in {
                    "paused_or_transport_unavailable",
                    "capture_recovery_pending",
                }:
                    continue
                if data.get("status") != "blocked":
                    break
                if data.get("reason") in {
                    "headless_capture_identity_mismatch",
                    "headless_history_window_unavailable",
                    "headless_capture_history_gap",
                    "headless_recipient_unverified",
                    "headless_capture_invalid",
                    "headless_identity_or_setup_unverified",
                    "headless_capture_unavailable",
                }:
                    return event["sequence"]
        return 0

    def checkin_pause_revision(self) -> dict:
        # Worker termination remains paused but is not a capture outage.
        # Explicit owner Pause/Stop still rearms after resume.
        result = {"sequence": 0, "recorded_at": None}
        events = self._verified_events(self.root / "control.jsonl", "global")
        with self._cache_lock:
            for event in reversed(events):
                if (
                    event["kind"] == "global_pause"
                    and event["payload"].get("paused") is True
                    and event["payload"].get("reason") != "worker_stopped"
                ):
                    return {
                        "sequence": event["sequence"],
                        "recorded_at": event["recorded_at"],
                    }
        return result

    def pause_all(self) -> None:
        self.append("global", "global_pause", {"paused": True, "reason": "owner_pause"})

    def enable_fixture_run(self) -> None:
        # This only enables the in-process fixture engine, never WhatsApp.
        self.append(
            "global", "global_pause", {"paused": False, "reason": "synthetic_demo_only"}
        )

    def state(self, contact_id: str) -> dict:
        events = self.events(contact_id)
        result = {
            "paused": False,
            "opted_out": False,
            "hold": None,
            "memory": {"facts": [], "style": {}},
            "history_coverage": "unknown",
            "drafts": {},
            "unresolved": set(),
            "head": ZERO_HASH,
            "poll_failures": 0,
            "next_poll_at": None,
        }
        for event in events:
            kind, payload = event["kind"], event["payload"]
            if kind == "contact_pause":
                result["paused"] = payload["paused"]
            elif kind == "opt_out":
                result["opted_out"] = True
                result["paused"] = True
            elif kind == "owner_hold" and payload["reason"] != "space_requested":
                # Retired keyword holds stay in the audit log but no longer block.
                result["hold"] = payload["reason"]
            elif kind == "memory_set":
                result["memory"] = payload
            elif kind == "capture_coverage":
                result["history_coverage"] = payload["coverage"]
            elif kind == "poll_backoff":
                result["poll_failures"] = payload["failures"]
                result["next_poll_at"] = payload["next_poll_at"]
            elif kind == "draft_created":
                result["drafts"][payload["id"]] = {**payload, "status": "review"}
            elif kind in {"send_reserved", "delivery_uncertain"}:
                draft_id = payload["draft_id"]
                result["unresolved"].add(draft_id)
                result["drafts"][draft_id]["status"] = "uncertain"
            elif kind == "delivery_verified":
                draft_id = payload["draft_id"]
                result["unresolved"].discard(draft_id)
                result["drafts"][draft_id]["status"] = "synthetic_sent"
            result["head"] = event["hash"]
        return result

    def history(self, contact_id: str) -> list[dict]:
        """Latest revisions only; original revisions remain in the journal."""
        messages: dict[str, dict] = {}
        for event in self.events(contact_id):
            if event["kind"] == "message":
                message = event["payload"]
                messages[message["id"]] = message
            elif event["kind"] == "delivery_verified":
                message = event["payload"]["message"]
                messages[message["id"]] = message
        # Stable sorting preserves observation order for equal source timestamps;
        # mixed directions with an equal final timestamp are held by the engine.
        return sorted(messages.values(), key=lambda m: instant(m["timestamp"]))

    def ingest(self, message: Message) -> bool:
        from .policy import triage

        contact = self.contact(message.contact_id)
        message.validate(contact)
        with self.lock():
            previous = next(
                (m for m in self.history(contact.id) if m["id"] == message.id), None
            )
            new = message.as_dict()
            if previous:
                if previous == new or message.revision < previous["revision"]:
                    return False
                if message.revision == previous["revision"]:
                    raise AssistantError("message_id_conflict")
                if any(
                    previous[k] != new[k]
                    for k in ("direction", "timestamp", "account", "address")
                ):
                    raise AssistantError("message_revision_identity_conflict")
            self._append(contact.id, "message", new)
            # If killed before this second append, engine triage rechecks the text.
            reason = (
                triage(message.text, message.kind)
                if message.direction == "incoming"
                else None
            )
            if reason == "opt_out":
                self._append(contact.id, "opt_out", {"message_id": message.id})
            elif reason:
                self._append(
                    contact.id,
                    "owner_hold",
                    {"reason": reason, "message_id": message.id},
                )
            return True

    def mark_coverage(self, contact_id: str, coverage: str) -> None:
        if coverage not in {"unknown", "partial", "gap", "complete_synthetic_fixture"}:
            raise AssistantError("invalid_capture_coverage")
        self.append(contact_id, "capture_coverage", {"coverage": coverage})

    def pause_contact(self, contact_id: str) -> None:
        self.append(contact_id, "contact_pause", {"paused": True})

    def resume_contact(self, contact_id: str) -> None:
        with self.lock():
            state = self.state(contact_id)
            if state["opted_out"] or state["hold"] or state["unresolved"]:
                raise AssistantError("contact_needs_owner_review")
            self._append(contact_id, "contact_pause", {"paused": False})

    def save_memory(self, contact_id: str, facts: list[dict], style: dict) -> None:
        with self.lock():
            history = {m["id"]: m for m in self.history(contact_id)}
            if not isinstance(facts, list) or len(facts) > 100:
                raise AssistantError("invalid_memory")
            for fact in facts:
                if (
                    not isinstance(fact, dict)
                    or set(fact) != {"text", "source_ids"}
                    or not isinstance(fact["text"], str)
                    or not 1 <= len(fact["text"]) <= 500
                    or not isinstance(fact["source_ids"], list)
                    or not fact["source_ids"]
                    or any(i not in history for i in fact["source_ids"])
                ):
                    raise AssistantError("memory_requires_contact_local_sources")
            if (
                not isinstance(style, dict)
                or set(style) - {"language", "tone", "addressing"}
                or any(not isinstance(v, str) or len(v) > 200 for v in style.values())
            ):
                raise AssistantError("invalid_contact_style")
            # Source hashes invalidate facts if messages are later edited/deleted.
            sources = {i: digest(history[i]) for f in facts for i in f["source_ids"]}
            self._append(
                contact_id,
                "memory_set",
                {"facts": facts, "style": style, "source_hashes": sources},
            )
