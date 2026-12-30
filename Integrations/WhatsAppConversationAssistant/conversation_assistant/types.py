from __future__ import annotations

from dataclasses import asdict, dataclass
from datetime import datetime, timezone
import hashlib
import json
import re


class AssistantError(ValueError):
    """Only stable, content-free error codes may reach CLI output/audit logs."""


def canonical(value: object) -> bytes:
    return json.dumps(
        value,
        ensure_ascii=False,
        sort_keys=True,
        separators=(",", ":"),
        allow_nan=False,
    ).encode("utf-8")


def digest(value: object) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def instant(value: str) -> datetime:
    try:
        result = datetime.fromisoformat(value)
        if result.tzinfo is None or result.utcoffset() is None:
            raise ValueError()
        return result.astimezone(timezone.utc)
    except (ValueError, TypeError):
        raise AssistantError("timestamp_requires_iso8601_offset") from None


def utcnow() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="microseconds")


def safe_id(value: str) -> str:
    if not isinstance(value, str) or not re.fullmatch(
        r"[a-z0-9][a-z0-9_-]{0,47}", value
    ):
        raise AssistantError("invalid_contact_id")
    return value


def is_group_address(address):
    return (
        isinstance(address, str)
        and re.fullmatch(r"[0-9]{1,20}(?:-[0-9]{1,20})?@g\.us", address) is not None
    )


def valid_recipient_address(address):
    return is_group_address(address) or (
        isinstance(address, str)
        and re.fullmatch(r"\+[1-9][0-9]{7,14}", address) is not None
    )


@dataclass(frozen=True)
class Contact:
    id: str
    label: str
    account: str
    address: str
    synthetic: bool = True

    def validate(self, *, allow_live_archive: bool = False) -> None:
        safe_id(self.id)
        if not self.synthetic and allow_live_archive:
            if (
                not re.fullmatch(r"\+[1-9]\d{7,14}", self.account)
                or not valid_recipient_address(self.address)
                or self.account == self.address
            ):
                raise AssistantError("invalid_live_contact_binding")
        elif (
            not self.synthetic
            or self.account != "fixture:self"
            or self.address != "fixture:" + self.id
        ):
            raise AssistantError("real_contact_enrollment_unavailable")
        if not isinstance(self.label, str) or not 1 <= len(self.label) <= 80:
            raise AssistantError("invalid_contact_label")


@dataclass(frozen=True)
class Message:
    contact_id: str
    account: str
    address: str
    id: str
    direction: str
    text: str
    timestamp: str
    revision: int = 0
    kind: str = "text"
    synthetic: bool = True

    def validate(self, contact: Contact) -> None:
        if (
            self.contact_id != contact.id
            or self.account != contact.account
            or self.address != contact.address
            or self.synthetic != contact.synthetic
        ):
            raise AssistantError("message_identity_mismatch")
        if (
            not isinstance(self.id, str)
            or not 1 <= len(self.id) <= 200
            or self.direction not in {"incoming", "outgoing"}
            or type(self.revision) is not int
            or self.revision < 0
            or self.kind not in {"text", "image", "audio", "video", "deleted", "system"}
            or not isinstance(self.text, str)
            or len(self.text.encode("utf-8")) > 32000
        ):
            raise AssistantError("invalid_message")
        instant(self.timestamp)

    def as_dict(self) -> dict:
        return asdict(self)


@dataclass(frozen=True)
class Context:
    contact_id: str
    account: str
    address: str
    reply_to: str
    fingerprint: str
    history: tuple[dict, ...]
    memory: dict
    instructions: str
    synthetic: bool = True
    # Only message bindings go into the text prompt. Frames stay with the worker.
    visual_ids: tuple[str, ...] = ()
    allow_reaction: bool = True


@dataclass(frozen=True)
class Candidate:
    contact_id: str
    account: str
    context_fingerprint: str
    reply_to: str
    text: str
    intent: str = "reply"


@dataclass(frozen=True)
class Receipt:
    contact_id: str
    account: str
    address: str
    draft_id: str
    body_hash: str
    message_id: str
    timestamp: str
    status: str = "synthetic_sent"
    synthetic: bool = True
