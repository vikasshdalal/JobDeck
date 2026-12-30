"""Owner-authorized local history capture. No model, sending or scheduling code."""

from pathlib import Path
import secrets

from .timestamps import source_timestamp
from .store import MAX_EVENT_BYTES, ZERO_HASH, Store
from .types import (
    AssistantError,
    Contact,
    canonical,
    digest,
    utcnow,
    instant,
    is_group_address,
)


class LiveArchive:
    def __init__(
        self,
        root: Path,
        contacts: tuple[Contact, ...],
        *,
        clock=utcnow,
        empty_account=None,
    ):
        if (not contacts and not empty_account) or any(c.synthetic for c in contacts):
            raise AssistantError("live_archive_requires_bound_contacts")
        self.store = Store(
            root,
            contacts,
            clock=clock,
            allow_live_archive=True,
            empty_account=empty_account,
        )

    def latest(self, contact_id: str) -> dict:
        result = {}
        for event in self.store.events(contact_id):
            if event["kind"] == "captured_message":
                item = event["payload"]
                previous = result.get(item["source_message_id"])
                if (
                    previous
                    and self.placeholder(item)
                    and not self.placeholder(previous)
                ):
                    continue
                result[item["source_message_id"]] = item
        return result

    def ordered(self, contact_id):
        # dict insertion order follows the first capture/bridge sequence. Message
        # IDs are random and must never reorder same-second owner/incoming turns.
        return sorted(
            self.latest(contact_id).values(),
            key=lambda m: m["message_timestamp"] or m["observed_at"],
        )

    @staticmethod
    def placeholder(item):
        return item.get("kind") == "unrendered" or (
            item.get("direction") == "unknown"
            and not item.get("text")
            and not item.get("visible_excerpt")
            and not item.get("source_timestamp_text")
        )

    def add_page(
        self, contact_id: str, snapshot: dict, *, date_order: str, timezone_name: str
    ) -> dict:
        contact = self.store.contact(contact_id)
        if (
            snapshot.get("label") != contact.label
            or snapshot.get("address") != contact.address
        ):
            raise AssistantError("archive_capture_identity_mismatch")
        rows = snapshot.get("messages")
        if not isinstance(rows, list) or len(rows) > 5000:
            raise AssistantError("invalid_archive_page")
        ids = set()
        prepared = []
        for row in rows:
            if (
                not isinstance(row, dict)
                or not isinstance(row.get("id"), str)
                or not 1 <= len(row["id"]) <= 200
                or row["id"] in ids
                or row.get("direction")
                not in {"incoming", "outgoing", "system", "unknown"}
                or not isinstance(row.get("text"), str)
                or len(row["text"].encode("utf-8")) > 32000
                or len(str(row.get("quoted_text") or "").encode("utf-8")) > 12000
                or len(str(row.get("visible_excerpt") or "").encode("utf-8")) > 12000
            ):
                raise AssistantError("invalid_or_oversized_archive_record")
            ids.add(row["id"])
            try:
                if (
                    row.get("source_type")
                    in {"whatsapp_headless_bridge", "studio_export"}
                    and row.get("timestamp_format") == "iso8601"
                ):
                    timestamp = instant(row.get("source_time")).isoformat()
                    timestamp_status = "source_protocol_timestamp"
                else:
                    timestamp = source_timestamp(
                        row.get("source_time"),
                        date_order=date_order,
                        timezone_name=timezone_name,
                    )
                    timestamp_status = "source_ui_parsed"
            except AssistantError:
                timestamp, timestamp_status = (
                    None,
                    "source_ui_timestamp_unavailable_or_ambiguous",
                )
            content = {
                "source_message_id": row["id"],
                "direction": row["direction"],
                "kind": row.get("kind", "unsupported"),
                "text": row["text"],
                "visible_excerpt": row.get("visible_excerpt"),
                "quoted_text": row.get("quoted_text"),
                "message_timestamp": timestamp,
                "source_timestamp_text": row.get("source_time"),
                "timestamp_status": timestamp_status,
                "display_timezone": timezone_name,
                "source": row["source_type"]
                if row.get("source_type")
                in {"whatsapp_headless_bridge", "studio_export"}
                else "existing_whatsapp_rendered_ui",
                "attachments_downloaded": False,
            }
            meta = row.get("meta") or {}
            if (
                is_group_address(contact.address)
                and row["direction"] == "incoming"
                and meta.get("sender_jid")
            ):
                content["speaker"] = (
                    "Member " + digest([contact.id, meta["sender_jid"]])[:8]
                )
            reason = meta.get("capture_reason")
            if reason is not None:
                if reason not in {
                    "disappearing_message",
                    "disappearing_retained",
                    "view_once_message",
                    "privacy_metadata_unavailable",
                    "unsupported_message_type",
                    "content_not_captured",
                    "empty_text",
                    "decrypt_failed",
                    "not_delivered_to_linked_device",
                }:
                    raise AssistantError("invalid_capture_reason")
                content["capture_reason"] = reason
            if row.get("kind") == "reaction":
                meta = row.get("meta") or {}
                target = meta.get("reaction_target", "")
                if not isinstance(target, str) or len(target) > 200:
                    raise AssistantError("invalid_reaction_target")
                stamp = meta.get("reaction_at_ms", 0)
                if type(stamp) is not int or stamp < 0:
                    raise AssistantError("invalid_reaction_time")
                content.update(reaction_target=target, reaction_at_ms=stamp)
            prepared.append(content)
        added = edited = 0
        with self.store.lock():
            existing = self.latest(contact_id)
            # The first omitted row must already belong to this exact archive.
            # Never join disjoint windows and assume missed input was screened.
            previous_id = snapshot.get("previous_id")
            if previous_id:
                anchor = existing.get(previous_id)
                if (
                    not anchor
                    or anchor["source"] != "whatsapp_headless_bridge"
                    or previous_id in ids
                    or not prepared
                    or snapshot.get("contact_id") != contact_id
                    or snapshot.get("account") != contact.account
                ):
                    raise AssistantError("headless_capture_history_gap")
            events = self.store.events(contact_id)
            revisions = {}
            for event in events:
                if event["kind"] == "captured_message":
                    p = event["payload"]
                    revisions[p["source_message_id"]] = max(
                        revisions.get(p["source_message_id"], -1), p["revision"]
                    )
            tail = (len(events), events[-1]["hash"] if events else ZERO_HASH)
            for content in prepared:
                previous = existing.get(content["source_message_id"])
                if (
                    previous
                    and self.placeholder(content)
                    and not self.placeholder(previous)
                ):
                    continue
                if (
                    previous
                    and not content["message_timestamp"]
                    and content["text"] == previous.get("text")
                ):
                    for field in (
                        "message_timestamp",
                        "source_timestamp_text",
                        "timestamp_status",
                    ):
                        content[field] = previous.get(field)
                signature = digest(content)
                if previous and previous["content_hash"] == signature:
                    continue
                # Sequence remains append-only even when latest() ignores a later
                # virtualization placeholder rather than erasing known content.
                revision = revisions.get(content["source_message_id"], -1) + 1
                revisions[content["source_message_id"]] = revision
                payload = {
                    **content,
                    "revision": revision,
                    "content_hash": signature,
                    "observed_at": self.store.clock(),
                }
                event = self.store._append(
                    contact_id, "captured_message", payload, verified_tail=tail
                )
                tail = (event["sequence"], event["hash"])
                existing[content["source_message_id"]] = payload
                added += not bool(previous)
                edited += bool(previous)
        return {
            "new_messages": added,
            "revisions": edited,
            "total_unique_messages": len(existing),
        }

    def mark_capture(self, contact_id: str, *, status: str, details: dict) -> None:
        if status not in {
            "in_progress",
            "earliest_available_ui_reached",
            "capture_limit_reached",
            "blocked",
            "baseline_captured",
        }:
            raise AssistantError("invalid_archive_capture_status")
        payload = {
            "status": status,
            "history_coverage": "partial",
            "older_or_expired_messages_may_be_unavailable": True,
            "details": details,
        }
        if (
            status != "baseline_captured"
            or len(canonical(payload)) <= MAX_EVENT_BYTES // 2
        ):
            self.store.append(contact_id, "archive_capture_status", payload)
            return
        ids = details.get("latest_visible_ids")
        if (
            not isinstance(ids, list)
            or len(ids) > 5000
            or any(not isinstance(mid, str) or not 1 <= len(mid) <= 200 for mid in ids)
            or len(set(ids)) != len(ids)
        ):
            raise AssistantError("invalid_baseline_ids")
        # Preserve every backlog ID without raising the journal record limit.
        # Chunks are inert until the final, hash-bound baseline is committed.
        chunks = []
        part = []
        size = 2
        for mid in ids:
            item_size = len(canonical(mid)) + 1
            if part and size + item_size > MAX_EVENT_BYTES // 2:
                chunks.append(part)
                part = []
                size = 2
            part.append(mid)
            size += item_size
        if part:
            chunks.append(part)
        baseline_id = secrets.token_hex(16)
        payload["details"] = {
            **details,
            "latest_visible_ids": [],
            "baseline_manifest": {
                "id": baseline_id,
                "count": len(ids),
                "chunks": len(chunks),
                "sha256": digest(ids),
            },
        }
        if len(canonical(payload)) > MAX_EVENT_BYTES // 2:
            raise AssistantError("journal_event_too_large")
        with self.store.lock():
            events = self.store.events(contact_id)
            tail = (len(events), events[-1]["hash"] if events else ZERO_HASH)
            for index, part in enumerate(chunks):
                event = self.store._append(
                    contact_id,
                    "archive_baseline_chunk",
                    {"baseline_id": baseline_id, "index": index, "ids": part},
                    verified_tail=tail,
                )
                tail = (event["sequence"], event["hash"])
            self.store._append(
                contact_id, "archive_capture_status", payload, verified_tail=tail
            )
