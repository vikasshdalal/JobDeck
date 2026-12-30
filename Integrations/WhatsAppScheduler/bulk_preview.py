"""Read previously reviewed batch metadata from the local queue."""

from __future__ import annotations
import hashlib
import json
import re

COUNT = 100


def digest(obj):
    return hashlib.sha256(
        json.dumps(
            obj, ensure_ascii=False, sort_keys=True, separators=(",", ":")
        ).encode("utf-8")
    ).hexdigest()


def list_previews(store):
    folder = store.path / "import-previews"
    if not folder.is_dir():
        return []
    found = []
    seen = set()
    with store.connect() as db:
        exists = db.execute(
            "SELECT 1 FROM sqlite_master WHERE type='table' AND name='greeting_imports'"
        ).fetchone()
        imported = (
            {
                x["plan_hash"]: x["campaign_key"]
                for x in db.execute(
                    "SELECT plan_hash,campaign_key FROM greeting_imports"
                )
            }
            if exists
            else {}
        )
    for path in sorted(
        folder.glob("*.json"), key=lambda p: p.stat().st_mtime, reverse=True
    )[:20]:
        if not re.fullmatch(r"[a-f0-9]{64}", path.stem):
            continue
        try:
            p = json.loads(path.read_text(encoding="utf-8"))
            if p.get("plan_hash") != path.stem:
                continue
            r = p["recipient"]
            key = (r.get("phone"), r.get("account"), p["start_date"], p["content_hash"])
            if key in seen:
                continue
            seen.add(key)
            states = {}
            campaign = imported.get(path.stem)
            if campaign:
                ids = [
                    digest({"campaign": campaign, "ordinal": i})[:32]
                    for i in range(COUNT * 2)
                ]
                with store.connect() as db:
                    states = dict(
                        db.execute(
                            "SELECT state,count(*) FROM messages WHERE id IN ("
                            + ",".join("?" for _ in ids)
                            + ") GROUP BY state",
                            ids,
                        ).fetchall()
                    )
            found.append(
                {
                    "url": "/bulk-preview/" + path.stem,
                    "plan_hash": path.stem,
                    "recipient": r["requested_name"],
                    "start_date": p["start_date"],
                    "end_date": p["end_date"],
                    "total_count": p["total_count"],
                    "states": states,
                    "state": "scheduled"
                    if states.get("armed")
                    else "imported"
                    if states
                    else "preview_only",
                }
            )
        except (OSError, ValueError, KeyError, TypeError):
            continue
    return found
