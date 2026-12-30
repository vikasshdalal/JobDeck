"""One account's owner-written out-of-office interval and reply audience."""

import hashlib
import secrets
from .types import AssistantError, digest, instant


def settings(worker):
    from .live_cli import read_private

    path = worker.store.root / "away.json"
    from .sassy import DEFAULT_GREETING

    values = (
        read_private(path)
        if path.exists()
        else {
            "enabled": False,
            "text": "",
            "start": "",
            "end": "",
            "contacts": [],
            "everyone": True,
            "revision": 0,
            "period": "",
        }
    )
    return {"greeting": DEFAULT_GREETING, "include_availability": True, **values}


def save(worker, data):
    from .sassy import greeting_fields, preview, public_summary
    from .live_cli import write_private

    with worker.store.lock():
        old = settings(worker)
        if type(data.get("revision")) != int or data["revision"] != old["revision"]:
            raise AssistantError("away_settings_changed_reload")
        enabled = data.get("enabled")
        if type(enabled) != bool:
            raise AssistantError("invalid_away_settings")
        record = old.copy()
        # Older dashboards omit both fields. Keep existing preferences, even
        # when turning off automation or changing the selected audience.
        if data.get("everyone", old["everyone"]) is True and (
            "greeting" in data or "include_availability" in data
        ):
            try:
                record.update(greeting_fields({**old, **data}))
            except AssistantError:
                if enabled or not old["enabled"]:
                    raise
                # An invalid unsaved draft must never prevent switching off.
        if enabled:
            text = data.get("text", "")
            contacts = data.get("contacts", [])
            everyone = data.get("everyone", True)
            start, end = instant(data.get("start")), instant(data.get("end"))
            if end <= start or end <= instant(worker.clock()):
                raise AssistantError("choose_an_away_end_after_the_start_and_now")
            if (
                not isinstance(text, str)
                or not (0 if everyone is True else 1) <= len(text.strip()) <= 240
            ):
                raise AssistantError("away_reply_must_be_1_to_240_characters")
            if (
                type(everyone) != bool
                or not isinstance(contacts, list)
                or not all(
                    isinstance(c, str) and c in worker.identities for c in contacts
                )
                or (not contacts and not everyone)
            ):
                raise AssistantError("choose_an_away_audience")
            new_period = (
                not old["enabled"]
                or everyone != old["everyone"]
                or instant(old["end"]) <= start
                or instant(old["end"]) <= instant(worker.clock())
            )
            record.update(
                text=text.strip(),
                start=start.isoformat(),
                end=end.isoformat(),
                everyone=everyone,
                contacts=sorted(set(contacts)),
                period=secrets.token_hex(12) if new_period else old["period"],
                activated_at=worker.clock() if new_period else old["activated_at"],
            )
        if enabled and everyone:
            preview(record)
        record.update(enabled=enabled, revision=old["revision"] + 1)
        write_private(worker.store.root / "away.json", record)
    return {
        "status": "away_settings_saved",
        "public_summary": public_summary(record),
        **record,
    }


def start_time(rule):
    return max(
        instant(rule[key])
        for key in ("activated_at", "start", "sassy_since")
        if rule.get(key)
    )


def active(worker, cid):
    rule = settings(worker)
    if (
        rule["enabled"]
        and (rule["everyone"] or cid in rule["contacts"])
        and instant(rule["start"]) <= instant(worker.clock()) < instant(rule["end"])
    ):
        return rule
    return None


def prior_notices(worker, identity, state, rule):
    """Count only verified receipts in the same chat and absence, across edits/restarts."""
    count = sum(
        e["payload"].get("away_period") == rule["period"] for e in state["sends"]
    )
    if count or not worker.away_notice_only or not rule["everyone"]:
        return count
    # A visitor may be enrolled partway through the absence. Match the exact
    # account/address key used by receiveVisitor in headless/away.go.
    key = (
        "visitor-"
        + hashlib.sha256(
            (identity.account + "|" + identity.address).encode()
        ).hexdigest()
    )
    return worker.store.visitor_notice_count(digest([rule["period"], key]))


def claim_visitor(worker, rule, key, target, nonce):
    # The bridge's prior count includes only acknowledged sends. An ambiguous
    # request must also prevent another notice on a different inbound turn.
    claim = digest([rule["period"], key])
    with worker.store.lock():
        if worker.store.controls()["paused"] or active(worker, None) != rule:
            return False
        if worker.store.visitor_notice_count(claim, target) != 0:
            return False
        worker.store._append(
            "global",
            "away_visitor_claimed",
            {"claim": claim, "target": target, "nonce": nonce},
        )
        return True
