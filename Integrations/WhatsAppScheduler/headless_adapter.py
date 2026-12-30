"""Finite approved scheduler transport through the existing loopback bridge.

No UI, model, account linking, retries, new schedules or credentials are created.
The canonical scheduler queue remains the sole scheduling/cancellation authority.
"""

from __future__ import annotations
import hashlib
import sys
from pathlib import Path
from queue_store import QueueError, approval

ASSISTANT = Path(__file__).resolve().parent.with_name("WhatsAppConversationAssistant")


class Headless:
    def __init__(self, store, client=None):
        self.store = store
        self.before_click = None
        if client is None:
            if str(ASSISTANT) not in sys.path:
                sys.path.insert(0, str(ASSISTANT))
            from conversation_assistant.headless_transport import HeadlessClient

            client = HeadlessClient(ASSISTANT / ".private/headless/auth.token")
        self.client = client

    def call(self, path, **kw):
        try:
            return self.client.call(path, **kw)
        except Exception:
            raise QueueError("headless_bridge_unavailable") from None

    def readiness(self):
        binding = self.store.get_setting("headless_binding", {})
        result = self.call("/v1/status")
        if result.get("schema_version") != 1:
            blocker = "headless_status_unavailable"
        elif result.get("paired") is False:
            blocker = "scheduled_number_needs_whatsapp_link"
        elif (
            result.get("paired") is not True
            or not binding.get("account")
            or result.get("account") != binding["account"]
        ):
            blocker = "scheduled_sending_number_unverified"
        elif result.get("connected") is not True:
            blocker = "scheduled_number_disconnected"
        elif result.get(
            "capture_healthy"
        ) is not True or "scheduled_messages_v1" not in result.get("capabilities", []):
            blocker = "scheduled_bridge_not_ready"
        else:
            blocker = None
        return {
            "backend": "headless",
            "ready": blocker is None,
            "blocker": blocker,
            "browser_touched": False,
            "emulator_touched": False,
        }

    def ready(self):
        status = self.readiness()
        if not status["ready"]:
            raise QueueError(status["blocker"])

    def enroll(self, *args):
        raise QueueError("headless_finite_schedule_binding_requires_migration_review")

    def prepare(self, contact, row):
        binding = self.store.get_setting("headless_binding", {})
        if any(
            binding.get(k) != contact.get(k)
            for k in ("id", "phone", "account", "identity_hash")
        ):
            raise QueueError("headless_contact_binding_changed")
        self.ready()
        result = self.call("/v1/scheduled-verify", data={})
        expected = {
            "contact_id": contact["id"],
            "address": contact["phone"],
            "account": contact["account"],
            "label": contact["name"],
            "migration_id": binding.get("migration_id"),
        }
        if result.get("verified") is not True or any(
            result.get(k) != v for k, v in expected.items()
        ):
            raise QueueError("headless_recipient_unverified")
        return {"row": dict(row), "binding": dict(binding)}

    def send(self, prepared, body):
        row = prepared["row"]
        binding = prepared["binding"]
        current = self.store.message(row["id"])
        if (
            current["state"] != "sending"
            or current["attempt"] != row["attempt"]
            or current["body"] != body
            or current["approval_hash"] != row["approval_hash"]
            or approval(current) != row["approval_hash"]
            or self.store.get_setting("headless_binding", {}) != binding
            or not row["due"] <= self.store.clock() <= row["due"] + 45
        ):
            raise QueueError("headless_send_binding_changed")
        if self.before_click:
            self.before_click()
        body_hash = hashlib.sha256(body.encode("utf-8")).hexdigest()
        expires = min(self.store.clock() + 15, row["due"] + 45)
        try:
            result = self.client.call(
                "/v1/scheduled-send",
                data={
                    "schedule_id": row["id"],
                    "nonce": row["attempt"],
                    "body": body,
                    "body_hash": body_hash,
                    "expires_at_ms": int(expires * 1000),
                    "migration_id": binding["migration_id"],
                },
            )
        except Exception:
            raise QueueError("headless_send_uncertain_never_retry") from None
        expected = {
            "status": "sent",
            "schedule_id": row["id"],
            "contact_id": row["contact_id"],
            "nonce": row["attempt"],
            "body_hash": body_hash,
            "evidence": "server_acknowledged",
        }
        if (
            any(result.get(k) != v for k, v in expected.items())
            or not isinstance(result.get("message_id"), str)
            or not result["message_id"]
            or not isinstance(result.get("source_time"), str)
        ):
            raise QueueError("headless_send_uncertain_never_retry")
        from datetime import datetime

        try:
            stamp = datetime.fromisoformat(result["source_time"].replace("Z", "+00:00"))
            if stamp.tzinfo is None:
                raise ValueError()
        except (TypeError, ValueError):
            raise QueueError("headless_send_uncertain_never_retry") from None
        return {
            "receipt": "server_acknowledged",
            "message_hash": body_hash,
            "message_id": result["message_id"],
            "source_time": result["source_time"],
            "observed_at": self.store.clock(),
            "backend": "headless",
            "delivery_or_read_confirmed": False,
            "schedule_id": row["id"],
        }


def record_reviewed_entry(store, row, expected_approval, settings):
    """Update only this reviewed Scheduled recipient approval, before the queue arm transaction.

    If either write fails, the row remains draft and cannot dispatch. Previous
    terminal IDs cannot enter this path; bridge tombstones additionally reject
    attempts even if an operator were to corrupt their state.
    """
    import json
    import os
    import stat
    import uuid

    binding = settings.get("headless_binding", {})
    path = Path(settings.get("headless_manifest_path", ""))
    if (
        not path.is_absolute()
        or path != ASSISTANT / ".private/scheduled-recipient/manifest.json"
    ):
        raise QueueError("headless_manifest_path_unverified")
    info = path.lstat()
    if (
        not stat.S_ISREG(info.st_mode)
        or info.st_uid != os.getuid()
        or info.st_mode & 0o077
        or info.st_nlink != 1
    ):
        raise QueueError("headless_manifest_permissions_invalid")
    manifest = json.loads(path.read_text())
    if (
        manifest.get("schema_version") != 1
        or manifest.get("contact")
        != {
            "id": binding.get("id"),
            "label": "Scheduled recipient",
            "phone": binding.get("phone"),
        }
        or row["account"] != binding.get("account")
        or row["identity_hash"] != binding.get("identity_hash")
        or manifest.get("migration_id") != binding.get("migration_id")
        or manifest.get("account") != row["account"]
        or manifest.get("contact", {}).get("id") != row["contact_id"]
        or approval(row) != expected_approval
    ):
        raise QueueError("headless_manifest_binding_changed")
    keys = (
        "id",
        "revision",
        "contact_id",
        "body",
        "due",
        "local_time",
        "account",
        "identity_hash",
    )
    entry = {k: row[k] for k in keys}
    entry["approval_hash"] = expected_approval
    entries = manifest.get("entries")
    if not isinstance(entries, list) or len(entries) > 9999:
        raise QueueError("headless_manifest_invalid")
    manifest["entries"] = [v for v in entries if v["id"] != row["id"]] + [entry]
    temp = path.with_name(".manifest-" + uuid.uuid4().hex + ".tmp")
    try:
        fd = os.open(temp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "w") as file:
            json.dump(manifest, file, ensure_ascii=False, sort_keys=True)
            file.write("\n")
            file.flush()
            os.fsync(file.fileno())
        os.replace(temp, path)
        fd = os.open(path.parent, os.O_RDONLY)
        try:
            os.fsync(fd)
        finally:
            os.close(fd)
    finally:
        temp.unlink(missing_ok=True)
