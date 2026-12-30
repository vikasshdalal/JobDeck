"""Import the selected conversation from Studio's date/direction/body JSON export."""

from collections import Counter
from .live_worker import ui_lease
from .types import AssistantError, digest, instant


def import_conversation(worker, data):
    cid, rows = data.get("contact_id"), data.get("rows")
    identity = worker.identities.get(cid) if isinstance(cid, str) else None
    if not identity or data.get("confirmed_label") != identity.label:
        raise AssistantError("confirm_the_contact_for_this_export")
    if not isinstance(rows, list) or not 1 <= len(rows) <= 5000:
        raise AssistantError("choose_a_studio_export_with_up_to_5000_messages")
    with ui_lease(worker.store.root):
        if worker.state(cid)["hold"]:
            raise AssistantError("contact_on_hold")
        existing = Counter(
            (instant(m["message_timestamp"]), m["direction"], m["text"])
            for m in worker.archive.latest(cid).values()
            if m["message_timestamp"] and m["kind"] == "text"
        )
        counts = Counter()
        wanted = []
        for item in rows:
            if not isinstance(item, dict) or set(item) != {"date", "direction", "body"}:
                raise AssistantError("choose_a_studio_conversation_json_export")
            stamp = instant(item["date"])
            body, direction = item["body"], item["direction"]
            if (
                direction not in ("incoming", "outgoing")
                or not isinstance(body, str)
                or len(body.encode()) > 32000
            ):
                raise AssistantError("invalid_studio_conversation_row")
            if not body.strip():
                continue
            key = (stamp, direction, body)
            counts[key] += 1
            if counts[key] <= existing[key]:
                continue
            rowid = "studio-export-" + digest(
                [cid, stamp.isoformat(), direction, body, counts[key]]
            )
            wanted.append(
                dict(
                    id=rowid,
                    direction=direction,
                    kind="text",
                    text=body,
                    source_time=stamp.isoformat(),
                    source_type="studio_export",
                    timestamp_format="iso8601",
                )
            )
        result = worker.archive.add_page(
            cid,
            dict(label=identity.label, address=identity.address, messages=wanted),
            date_order="MDY",
            timezone_name="America/Toronto",
        )
    return {
        "status": "studio_history_imported",
        "added": result["new_messages"],
        "total": result["total_unique_messages"],
    }
