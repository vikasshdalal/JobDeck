"""Loopback-only history and controls. This server never reads WhatsApp UI or sends."""

import os
from pathlib import Path
import re
import secrets
import subprocess
import sys
import threading

from . import rhythm
from .live_cli import PROJECT, make_worker, read_private, write_private, WorkerFactory
from .types import AssistantError, utcnow, instant, is_group_address
from .enrollment import joined_groups
from .live_archive import LiveArchive
from .headless_transport import HeadlessClient
from .live_worker import ui_lease
from .policy import triage
from .web_drafts import edit_draft, original_draft, saved_drafts, send_saved_draft
from .reply_preferences import TONES, preferences, save_preferences
from . import accounts, assistant_intro, contact_book, voice_profiles, headless_service

from .account_profile import SECOND, SOURCE, SERVICE, WEB_PORT

PORT = WEB_PORT
LABEL = SERVICE
STATIC = Path(__file__).with_name("control_web")


def automation_status(
    contact, *, controls, config, settings, service, ready, send_enabled
):
    """Describe current eligibility, never a promise that a message will be sent."""
    blockers = []

    def block(state, label, reason):
        blockers.append({"state": state, "label": label, "reason": reason})

    if contact["enrollment"] == "pending":
        block(
            "not_enrolled",
            "Not automated",
            "Contact verification and enrollment are pending.",
        )
    if contact["uncertain"]:
        block(
            "needs_owner",
            "Needs owner",
            "An uncertain send outcome needs reconciliation; it will not be retried.",
        )
    if contact["hold"] and contact["enrollment"] != "pending":
        hold = contact["hold"]
        if hold == "opt_out":
            label = "Contact opted out"
            block(
                "needs_owner",
                label,
                label
                + ". Do not resume automatically. Fresh, genuine renewed consent and owner review are needed; a manual outgoing message does not clear this hold.",
            )
        else:
            block(
                "needs_owner",
                "Needs owner",
                "Safety hold: "
                + hold.replace("_", " ")
                + ". Review the conversation before taking any action.",
            )
    if contact.get("daily_usage", 0) >= contact.get("preferences", {}).get(
        "daily_limit", 1001
    ):
        block(
            "needs_owner",
            "Daily reply limit reached",
            "The daily send limit resets at midnight in the configured time zone.",
        )
    if settings.get("stop_requested"):
        block(
            "stopped",
            "Automation stopped",
            "Worker stop requested; an in-flight operation may finish.",
        )
    elif not service.get("running"):
        block("stopped", "Automation stopped", "The worker service is not running.")
    if controls.get("paused", True):
        block("paused", "Automation paused", "All conversations are paused.")
    if contact["paused"] and contact["enrollment"] != "pending":
        block("paused", "Automation paused", "This conversation is paused.")
    if config.get("enabled") is not True or config.get("automatic_replies") is not True:
        block(
            "disabled",
            "Automation disabled",
            "Automatic replies are disabled in configuration.",
        )
    if config.get("cloud_processing_authorized") is not True:
        block(
            "disabled",
            "Automation disabled",
            "Conversation processing is not authorized in configuration.",
        )
    if not send_enabled:
        block(
            "disabled",
            "Automation disabled",
            "Bridge sending is disabled or its configuration is unavailable.",
        )
    if not ready:
        block(
            "offline",
            "Automation offline",
            "The account connection or transport verification is not ready.",
        )
    status = contact.get("last_status", "")
    detail = contact.get("checkin") or {}
    unavailable = {
        "unsupported_message_type",
        "media_visual_content_unavailable",
        "deleted_message_unavailable",
        "checkin_unavailable_context",
    }
    nudge_review = (
        not contact["hold"]
        and not contact["uncertain"]
        and status == "needs_owner"
        and contact.get("last_reason") in unavailable
        and detail.get("context_block_reason") == contact.get("last_reason")
    )
    if nudge_review:
        block(
            "checkin_review",
            "Nudges need review",
            "Nudges are blocked by unavailable content in recent context. Inspect the original unavailable item in WhatsApp and reply manually if appropriate. Older unavailable content blocks nudges while it remains in recent context. This is not a sticky safety hold: a new ordinary incoming text can still receive an automatic reply if eligible and all other safety checks pass.",
        )
    elif (
        not contact["hold"]
        and not contact["uncertain"]
        and status
        in {
            "checkin_capture_unverified",
            "checkin_unverified_source_time",
            "checkin_clock_unverified",
        }
    ):
        block(
            "checkin_review",
            "Nudges need review",
            "Nudge timing or capture cannot be verified. Wait for healthy verified capture and review the source timestamps. This is a nudge-only block, not a sticky safety hold; ordinary incoming text replies remain subject to their own eligibility and safety checks.",
        )
    # This combined result also describes a routine pause. Current pause,
    # hold and uncertainty flags above are authoritative after an owner resumes.
    elif contact.get("last_reason") != "space_requested" and (
        ("needs_owner" in status and status != "paused_or_needs_owner")
        or status
        in {
            "blocked",
            "daily_or_target_generation_limit",
            "history_backfill_required_before_reply",
        }
    ):
        reason = contact.get("last_reason") or status
        block(
            "needs_owner",
            "Needs owner",
            "Latest cycle requires review: " + reason.replace("_", " ") + ".",
        )
    if not blockers:
        return {
            "state": "enabled",
            "label": "Automation enabled",
            "reason": "Enrolled and enabled. Each reply still requires fresh context and safety checks.",
            "blockers": [],
        }
    return {
        **blockers[0],
        "reason": " ".join(b["reason"] for b in blockers),
        "blockers": blockers,
    }


def captured_history(events):
    """Project a single journal snapshot, preserving first-capture tie order."""
    records = {}
    revision = 0
    for event in events:
        if event["kind"] != "captured_message":
            continue
        revision = max(revision, event["sequence"])
        item = event["payload"]
        previous = records.get(item["source_message_id"])
        if (
            previous
            and LiveArchive.placeholder(item)
            and not LiveArchive.placeholder(previous)
        ):
            continue
        records[item["source_message_id"]] = item
    return records, revision


def message_time(item):
    try:
        return instant(item.get("message_timestamp"))
    except AssistantError:
        return None


def recent_activity(records):
    times = [
        message_time(item)
        for item in records.values()
        if item.get("direction") in {"incoming", "outgoing"}
    ]
    known = [value for value in times if value is not None]
    return max(known).isoformat() if known else None


def history_order(item):
    # Known protocol/source time wins. Unknown time falls back only for history
    # placement, never for a contact's actual recent-activity sort.
    timestamp = message_time(item)
    if timestamp is None:
        try:
            timestamp = instant(item.get("observed_at"))
        except AssistantError:
            return float("-inf")
    return timestamp.timestamp()


class PanelModel:
    def __init__(self, project=PROJECT, *, factory=make_worker, runner=subprocess.run):
        self.project, self.factory, self.runner = Path(project), factory, runner
        self.lock = threading.RLock()
        self.writing = set()
        self.workers = WorkerFactory(self.project)

    def settings(self):
        path = self.project / ".private/control-settings.json"
        return (
            read_private(path)
            if path.exists()
            else {
                "schema_version": 1,
                "transport": "headless",
                "interval_seconds": 180,
                "setup_status": "software_and_pairing_approval_pending",
                "requested_contacts": [],
            }
        )

    def service(self):
        r = self.runner(
            ["/bin/launchctl", "print", f"gui/{os.getuid()}/{LABEL}"],
            capture_output=True,
            text=True,
            timeout=8,
        )
        field = lambda name: re.search(
            r"^\s*" + re.escape(name) + r" = ([^\n]+)", r.stdout, re.M
        )
        return {
            "loaded": r.returncode == 0,
            "running": bool(field("state") and field("state").group(1) == "running"),
            "runs": int(field("runs").group(1)) if field("runs") else 0,
            "last_exit": field("last exit code").group(1)
            if field("last exit code")
            else None,
        }

    def worker(self):
        return self.workers.get(self.factory)

    def pairing(self):
        client = HeadlessClient(self.project / ".private/headless/auth.token")
        if not client.configured:
            return {
                "state": "not_started",
                "qr_available": False,
                "revision": 0,
                "paired": False,
                "connected": False,
            }
        marker = self.project / ".private/headless/relink-state.json"
        recovery = read_private(marker) if marker.exists() else {}
        pending = recovery.get("phase") == "pairing"
        details = {
            "second_number": SECOND,
            "preserve_web_controls": recovery.get("preserve_web_controls", False),
            "expected_ending": recovery.get("account", "")[-4:],
        }
        try:
            result = client.call("/v1/status")
            proof = self.project / ".private/headless/verification.json"
            values = read_private(proof) if proof.exists() else {}
            scope = read_private(self.project / ".private/scope.json")
            verified = (
                values.get("account") == result.get("account")
                and values.get("no_send_rehearsal_passed") is True
                and values.get("contacts")
                == {k: v["address"] for k, v in scope["contacts"].items()}
            )
            return {
                **details,
                "wrong_number": bool(
                    result.get("account")
                    and pending
                    and result["account"] != recovery.get("account")
                ),
                "state": result.get("pairing_state")
                or ("linked" if result.get("paired") else "logged_out"),
                "relink_pending": pending,
                "qr_available": result.get("pairing_qr_available", False),
                "revision": result.get("pairing_revision", 0),
                "paired": result.get("paired", False),
                "connected": result.get("connected", False),
                "verified": verified and not pending,
                "read_receipts_supported": "read_receipts_v1"
                in result.get("capabilities", []),
            }
        except AssistantError:
            service = headless_service.reconnect_state(self.project, self.runner)
            stopped = service in {"stopped", "unloaded"}
            return {
                **details,
                "relink_pending": pending,
                "bridge_service": service,
                "can_start_bridge": stopped,
                "state": "bridge_stopped" if stopped else "connecting",
                "qr_available": False,
                "revision": 0,
                "paired": False,
                "connected": False,
            }

    def status(self):
        with self.lock:
            worker, config = self.worker()
            settings = self.settings()
            last = {}
            path = self.project / ".private/last-tick.json"
            if path.exists():
                last = read_private(path)
            controls = worker.store.controls()
            contacts = []
            for cid, identity in worker.identities.items():
                state = worker.state(cid)
                events = worker.store.events(cid)
                records, history_revision = captured_history(events)
                review = next(
                    (
                        e["payload"].get("reason")
                        for e in reversed(events)
                        if e["kind"] == "live_incoming_owner_review"
                    ),
                    None,
                )
                contacts.append(
                    {
                        "id": cid,
                        "label": identity.label,
                        "kind": "group"
                        if is_group_address(identity.address)
                        else "contact",
                        "address_hint": (
                            "group ending " + identity.address.split("@")[0][-6:]
                        )
                        if is_group_address(identity.address)
                        else "ending " + identity.address[-4:],
                        "records": len(records),
                        "last_activity_at": recent_activity(records),
                        "history_revision": history_revision,
                        "paused": state["paused"],
                        "hold": state["hold"],
                        "uncertain": len(state["reserved"]),
                        "sent": len(state["sends"]),
                        "preferences": preferences(
                            events, getattr(worker, "contact_limit", 30)
                        ),
                        "daily_usage": worker._today_count(state["send_attempts"])
                        if "send_attempts" in state
                        else 0,
                        "last_status": last.get("contacts", {})
                        .get(cid, {})
                        .get("status", "not_checked"),
                        "greeting_history": rhythm.history(events),
                        "checkin": last.get("contacts", {}).get(cid, {}).get("checkin"),
                        "last_reason": last.get("contacts", {})
                        .get(cid, {})
                        .get("reason"),
                        "last_review_reason": review,
                        "enrollment": "verified_existing_session",
                        "path": str(
                            self.project / ".private" / cid / "conversation.jsonl"
                        ),
                    }
                )
            for pending in settings["requested_contacts"]:
                if pending["id"] in worker.identities:
                    continue
                contacts.append(
                    {
                        "id": pending["id"],
                        "label": pending["label"],
                        "kind": "group"
                        if is_group_address(pending["address"])
                        else "contact",
                        "address_hint": (
                            "group ending " + pending["address"].split("@")[0][-6:]
                        )
                        if is_group_address(pending["address"])
                        else "ending " + pending["address"][-4:],
                        "records": 0,
                        "last_activity_at": None,
                        "history_revision": 0,
                        "paused": True,
                        "hold": "contact_verification_pending",
                        "uncertain": 0,
                        "sent": 0,
                        "last_status": "pending_headless_verification",
                        "enrollment": "pending",
                        "path": None,
                    }
                )
            contacts.sort(
                key=lambda c: (
                    -(instant(c["last_activity_at"]).timestamp())
                    if c["last_activity_at"]
                    else float("inf"),
                    c["label"].casefold(),
                    c["id"],
                )
            )
            transport = getattr(worker, "transport", None)
            ready = bool(transport and transport.enrolled and worker.ready())
            service = self.service()
            bridge_path = self.project / ".private/headless/config.json"
            bridge = read_private(bridge_path) if bridge_path.exists() else {}
            send_enabled = (
                bridge.get("sending_enabled") is True
                and getattr(transport, "send_authorized", False) is True
            )
            shared_root = voice_profiles.root_for(worker) or self.project / ".private"
            voices = voice_profiles.load(shared_root)
            for contact in contacts:
                contact["automation"] = automation_status(
                    contact,
                    controls=controls,
                    config=config,
                    settings=settings,
                    service=service,
                    ready=ready,
                    send_enabled=send_enabled,
                )
            return {
                "tone_options": TONES,
                "voice_profiles": voices,
                "assistant_introduction": assistant_intro.load(shared_root),
                "read_receipts": {
                    "enabled": bridge.get("read_receipts_enabled") is True
                },
                "account_hint": getattr(worker, "account", "")[-4:],
                "account_slot": 2 if SECOND else 1,
                "updated_at": utcnow(),
                "paused": controls["paused"],
                "service": service,
                "transport": settings["transport"],
                "setup_status": settings["setup_status"],
                "pairing": self.pairing(),
                "interval_seconds": settings["interval_seconds"],
                "ready_to_start": ready,
                "stop_requested": settings.get("stop_requested", False),
                "last_tick_at": last.get("recorded_at"),
                "contacts": contacts,
                "archive_root": str(self.project / ".private"),
                "project": str(self.project),
                "total_records": sum(c["records"] for c in contacts),
                "total_sent": sum(c["sent"] for c in contacts),
                "total_uncertain": sum(c["uncertain"] for c in contacts),
                "desktop_note": "The headless bridge is connected and verified. Your browser, mouse and keyboard are free to use."
                if ready
                else "The headless backend does not navigate your browser or use desktop input. Pairing and verification must complete before replies can start.",
            }

    def history(self, cid, query="", offset=0, snapshot=None):
        with self.lock:
            if type(offset) is not int or not 0 <= offset <= 100000:
                raise AssistantError("invalid_history_offset")
            if snapshot is not None and (
                type(snapshot) is not int or not 0 <= snapshot <= 2**63 - 1
            ):
                raise AssistantError("invalid_history_snapshot")
            worker, _ = self.worker()
            if cid not in worker.identities:
                if any(c["id"] == cid for c in self.settings()["requested_contacts"]):
                    return {
                        "messages": [],
                        "drafts": [],
                        "events": [],
                        "total": 0,
                        "offset": offset,
                        "page_size": 200,
                        "snapshot": 0,
                        "current_snapshot": 0,
                        "has_newer_changes": False,
                        "coverage": "pending_verification",
                    }
                raise AssistantError("unknown_contact")
            events = worker.store.events(cid)
            _, current_snapshot = captured_history(events)
            if snapshot is None:
                snapshot = current_snapshot
            if snapshot > current_snapshot:
                raise AssistantError("history_snapshot_no_longer_available")
            frozen = [event for event in events if event["sequence"] <= snapshot]
            records, _ = captured_history(frozen)
            # Reverse also reverses first-capture order for equal timestamps.
            rows = list(reversed(sorted(records.values(), key=history_order)))
            messages = [
                {
                    "id": m["source_message_id"],
                    "direction": m["direction"],
                    "kind": m["kind"],
                    "text": m["text"],
                    **({"speaker": m["speaker"]} if "speaker" in m else {}),
                    "excerpt": m.get("visible_excerpt"),
                    "quote": m.get("quoted_text"),
                    "timestamp": m["message_timestamp"],
                    "observed_at": m["observed_at"],
                    "source_time": m["source_timestamp_text"],
                    "revision": m["revision"],
                    "capture_reason": m.get("capture_reason"),
                    "reaction_target": m.get("reaction_target"),
                    "reaction_at_ms": m.get("reaction_at_ms"),
                }
                for m in rows
            ]
            if query:
                messages = [
                    m
                    for m in messages
                    if query.casefold()
                    in (m["text"] + " " + (m["excerpt"] or "")).casefold()
                ]
            drafts = [
                {
                    "text": e["payload"]["text"],
                    "timestamp": e["recorded_at"],
                    "reply_to": e["payload"]["reply_to"],
                }
                for e in events
                if e["kind"] == "live_draft_created"
            ][-8:]
            audit = [
                {
                    "kind": e["kind"],
                    "timestamp": e["recorded_at"],
                    "reason": e["payload"].get("reason"),
                    "outcome": e["payload"].get("outcome"),
                }
                for e in events
                if e["kind"].startswith("live_")
            ][-30:]
            return {
                "messages": messages[offset : offset + 200],
                "total": len(messages),
                "offset": offset,
                "page_size": 200,
                "snapshot": snapshot,
                "current_snapshot": current_snapshot,
                "has_newer_changes": current_snapshot > snapshot,
                "web_drafts": list(saved_drafts(events).values())[-20:][::-1],
                "drafts": drafts,
                "events": audit,
                "coverage": "partial_captured_history",
                "note": "Newest messages first. Older pages keep a fixed captured-history snapshot. Earlier web captures can have minute precision; headless captures retain protocol timestamps. Capture gaps, expired messages and media content may be unavailable.",
            }

    def action(self, name, data):
        if name == "start_bridge":
            with self.lock:
                current = self.pairing()
                if (
                    current.get("connected")
                    and not current.get("relink_pending")
                    and not current.get("wrong_number")
                ):
                    return {"status": "bridge_already_connected"}
                if not current.get("can_start_bridge"):
                    raise AssistantError("bridge_is_connecting_or_needs_linking")
                return headless_service.start_existing(self.project)
        if name == "preview_away":
            from .sassy import preview

            return preview(data)
        if name in {
            "sync_contacts",
            "contact_choices",
            "save_shared_contact",
            "request_account_contact",
        }:
            project = SOURCE if SECOND else self.project
            current = 2 if SECOND else 1
            if name == "sync_contacts":
                with self.lock:
                    worker, _ = self.worker()
                    return contact_book.sync(worker, project, current)
            if name == "save_shared_contact":
                return contact_book.save(project, data)
            configured = [
                row for row in accounts.roster(project)["accounts"] if row["ending"]
            ]
            if name == "contact_choices":
                return {
                    "current": current,
                    "accounts": configured,
                    "contacts": contact_book.directory(project, current),
                }
            slot = data.get("slot")
            if type(slot) is not int or slot not in {row["slot"] for row in configured}:
                raise AssistantError("choose_a_configured_account")
            contact = contact_book.contact_fields(data)
            if slot == current:
                return self.action("add_contact", {**contact, "reuse_existing": True})
            raise AssistantError("use_the_selected_jobdeck_account")
        if name == "list_groups":
            worker, _ = self.worker()
            return {"groups": joined_groups(worker)}
        if name in {"add_second_account", "open_second_account"}:
            if SECOND:
                raise AssistantError("open_accounts_from_the_primary_console")
            with self.lock:
                if name == "add_second_account":
                    accounts.create_secondary(self.project, data.get("phone"))
                if not accounts.roster(self.project)["accounts"][1]["ending"]:
                    raise AssistantError("add_the_second_number_first")

            return {"status": "second_workspace_ready", "url": "jdlocal://second/"}
        if name == "send_web_draft":
            worker, _ = self.worker()
            return send_saved_draft(worker, data)
        if name == "edit_web_draft":
            worker, _ = self.worker()
            return edit_draft(worker, data)
        if name == "original_draft":
            cid = data.get("contact_id")
            if not isinstance(cid, str):
                raise AssistantError("unknown_contact")
            with self.lock:
                if cid in self.writing:
                    raise AssistantError("already_writing_for_this_contact")
                self.writing.add(cid)
            try:
                worker, _ = self.worker()
                return original_draft(worker, data)
            finally:
                with self.lock:
                    self.writing.discard(cid)
        with self.lock:
            worker, config = self.worker()
            settings = self.settings()
            if name == "voice_profile_save":
                return voice_profiles.save(
                    voice_profiles.root_for(worker) or self.project / ".private", data
                )
            if name == "assistant_introduction":
                return assistant_intro.save(
                    voice_profiles.root_for(worker) or self.project / ".private", data
                )
            if name == "read_receipts":
                enabled = data.get("enabled")
                if type(enabled) != bool:
                    raise AssistantError("invalid_read_receipt_setting")
                path = self.project / ".private/headless/config.json"
                if not path.exists():
                    raise AssistantError("headless_setup_required")
                status = HeadlessClient(
                    self.project / ".private/headless/auth.token"
                ).call("/v1/status")
                if enabled and "read_receipts_v1" not in status.get("capabilities", []):
                    raise AssistantError("bridge_update_required_for_read_receipts")
                with worker.store.lock():
                    values = read_private(path)
                    if enabled and not values.get("read_receipts_enabled"):
                        values["read_receipts_activated_at"] = utcnow()
                    values["read_receipts_enabled"] = enabled
                    write_private(path, values)
                    worker.store._append(
                        "global", "read_receipt_settings", {"enabled": enabled}
                    )
                return {"status": "read_receipt_settings_saved", "enabled": enabled}
            if name in {"relink_device", "finish_relink"}:
                from . import relink

                if (
                    name == "relink_device"
                    and data.get("pause_web_contacts") is not True
                ):
                    raise AssistantError("confirm_pairing_with_web_replies_paused")
                return (
                    relink.start(self.project, worker)
                    if name == "relink_device"
                    else relink.finish(self.project, worker)
                )
            if name == "import_studio_chat":
                from .studio_import import import_conversation

                return import_conversation(worker, data)
            if name == "save_away":
                from . import away

                return away.save(worker, data)
            if name == "reply_preferences":
                return save_preferences(worker, data)
            if name == "sync_contact":
                cid = data.get("contact_id")
                if not isinstance(cid, str) or cid not in worker.identities:
                    raise AssistantError("unknown_contact")
                if not worker.ready():
                    raise AssistantError("link_and_verify_whatsapp_before_syncing")
                with ui_lease(worker.store.root):
                    before = worker.archive.latest(cid)
                    page = worker.transport.capture(
                        worker.identities[cid], archive_only=True
                    )
                    result = worker.archive.add_page(
                        cid,
                        page,
                        date_order=worker.transport.date_order,
                        timezone_name=worker.transport.timezone_name,
                    )
                    state = worker.state(cid)
                    if state["baseline_at"] and not state["hold"]:
                        for mid, row in worker.archive.latest(cid).items():
                            if (
                                row["direction"] != "incoming"
                                or before.get(mid, {}).get("content_hash")
                                == row["content_hash"]
                            ):
                                continue
                            if not row["message_timestamp"] or instant(
                                row["message_timestamp"]
                            ) < instant(state["baseline_at"]):
                                continue
                            reason = triage(row["text"])
                            if reason == "opt_out":
                                worker.store.append(
                                    cid,
                                    "live_contact_hold",
                                    {"reason": reason, "reply_to": mid},
                                )
                                break
                return {
                    "status": "history_synced",
                    "new_messages": result["new_messages"],
                    "total": result["total_unique_messages"],
                }
            if name == "pause":
                worker.store.pause_all()
                bridge = self.project / ".private/headless/config.json"
                if bridge.exists():
                    values = read_private(bridge)
                    values["sending_enabled"] = False
                    write_private(bridge, values)
                return {"status": "paused", "in_flight_may_finish": True}
            if name == "refresh_pairing":
                if not worker.store.controls()["paused"]:
                    raise AssistantError("pause_replies_before_pairing_refresh")
                self.command("headless_service", "refresh")
                return {"status": "pairing_refresh_started"}
            if name == "stop":
                worker.store.pause_all()
                service = self.service()
                settings["stop_requested"] = True
                write_private(self.project / ".private/control-settings.json", settings)
                bridge = self.project / ".private/headless/config.json"
                if bridge.exists():
                    values = read_private(bridge)
                    values["sending_enabled"] = False
                    write_private(bridge, values)
                if service["running"]:
                    return {
                        "status": "stopping_after_current_cycle",
                        "in_flight_may_finish": True,
                    }
                if service["loaded"]:
                    self.command("live_service", "unload")
                return {"status": "stopped"}
            if name in {"start_assistant", "resume"}:
                transport = getattr(worker, "transport", None)
                if not transport or not transport.enrolled or not worker.ready():
                    raise AssistantError("headless_pairing_and_verification_required")
                service = self.service()
                if name == "start_assistant" and service["running"]:
                    if settings.get("stop_requested"):
                        raise AssistantError("assistant_still_stopping_try_again_soon")
                    if not worker.store.controls()["paused"]:
                        return {"status": "assistant_already_running"}
                try:
                    self.command("live_cli", "resume")
                    if not service["loaded"]:
                        agent = Path.home() / "Library/LaunchAgents" / f"{LABEL}.plist"
                        self.command(
                            "live_service", "load" if agent.exists() else "install"
                        )
                    elif not service["running"]:
                        self.command("live_service", "start")
                except (AssistantError, OSError, subprocess.TimeoutExpired):
                    # A failed launch must not leave an authorization for a later
                    # automatic restart. Preserve all per-contact holds.
                    worker.store.pause_all()
                    bridge = self.project / ".private/headless/config.json"
                    if bridge.exists():
                        values = read_private(bridge)
                        values["sending_enabled"] = False
                        write_private(bridge, values)
                    raise AssistantError(
                        "assistant_start_failed_replies_paused"
                    ) from None
                return {
                    "status": "running"
                    if service["running"]
                    else "assistant_start_requested"
                }
            if name == "interval":
                value = data.get("seconds")
                if type(value) is not int or not 30 <= value <= 3600:
                    raise AssistantError("interval_must_be_30_to_3600_seconds")
                settings["interval_seconds"] = value
                write_private(self.project / ".private/control-settings.json", settings)
                worker.store.append(
                    "global",
                    "control_interval_changed",
                    {"seconds": value, "applies_to": "headless_worker"},
                )
                return {
                    "status": "interval_saved",
                    "seconds": value,
                    "applies_on_next_cycle": True,
                }
            if name == "contact_pause":
                cid = data.get("contact_id")
                paused = data.get("paused")
                if cid not in worker.identities or type(paused) is not bool:
                    raise AssistantError("invalid_contact_control")
                if not paused and (
                    worker.state(cid)["hold"] or worker.state(cid)["reserved"]
                ):
                    raise AssistantError("safety_hold_cannot_be_cleared_here")
                worker.store.append(
                    cid,
                    "live_contact_pause",
                    {
                        "paused": paused,
                        "reason": "owner_control_panel",
                        **({"resume_after": utcnow()} if not paused else {}),
                    },
                )
                return {"status": "contact_paused" if paused else "contact_resumed"}
            if name in {"add_contact", "add_group"}:
                label = data.get("label", "")
                address = data.get("address", "")
                if name == "add_group":
                    if not is_group_address(address):
                        raise AssistantError("select_a_joined_group")
                    match = next(
                        (
                            row
                            for row in joined_groups(worker)
                            if row["address"] == address
                        ),
                        None,
                    )
                    if not match:
                        raise AssistantError(
                            "group_membership_or_posting_permission_unverified"
                        )
                    label = match["label"][:80]
                if name == "add_contact":
                    contact_book.contact_fields(data)
                    if "expected_slot" in data and data["expected_slot"] != (
                        2 if SECOND else 1
                    ):
                        raise AssistantError("account_dashboard_mismatch")
                    if data.get("reuse_existing") is True:
                        for identity in worker.identities.values():
                            if identity.address == address:
                                return {
                                    "status": "already_enrolled",
                                    "contact_id": identity.contact_id,
                                }
                        for item in settings["requested_contacts"]:
                            if item["address"] == address:
                                return {
                                    "status": "already_pending_verification",
                                    "contact_id": item["id"],
                                }
                elif (
                    not isinstance(label, str)
                    or not 1 <= len(label.strip()) <= 80
                    or any(ord(c) < 32 for c in label)
                ):
                    raise AssistantError("invalid_contact_name")
                if address in {i.address for i in worker.identities.values()} or any(
                    c["address"] == address for c in settings["requested_contacts"]
                ):
                    raise AssistantError("contact_already_present")
                if name == "add_contact" and label.strip().casefold() in {
                    i.label.casefold() for i in worker.identities.values()
                } | {c["label"].casefold() for c in settings["requested_contacts"]}:
                    raise AssistantError("duplicate_contact_name_use_distinct_label")
                if len(worker.identities) + len(settings["requested_contacts"]) >= 100:
                    raise AssistantError("contact_limit_reached")
                if address == getattr(worker, "account", None) or address in {
                    i.account for i in worker.identities.values()
                }:
                    raise AssistantError("own_number_cannot_be_contact")
                cid = "contact-" + secrets.token_hex(6)
                settings["requested_contacts"].append(
                    {
                        "id": cid,
                        "label": label.strip(),
                        "address": address,
                        "requested_at": utcnow(),
                        "verified": False,
                    }
                )
                write_private(self.project / ".private/control-settings.json", settings)
                worker.store.append(
                    "global",
                    "contact_enrollment_requested",
                    {"contact_id": cid, "verification": "pending"},
                )
                return {
                    "status": "group_added_pending_verification"
                    if name == "add_group"
                    else "contact_added_pending_verification",
                    "contact_id": cid,
                }
            if name in {"verify_contact", "confirm_contact", "cancel_contact"}:
                from .enrollment import ContactEnrollment

                enrollment = ContactEnrollment(self.project, worker, settings)
                if name == "verify_contact":
                    return enrollment.verify(data.get("contact_id"))
                if name == "confirm_contact":
                    return enrollment.confirm(data.get("contact_id"), data)
                return enrollment.cancel(data.get("contact_id"))
            raise AssistantError("unknown_control")

    def command(self, module, verb):
        result = self.runner(
            [sys.executable, "-m", "conversation_assistant." + module, verb],
            cwd=SOURCE if SECOND else self.project,
            capture_output=True,
            text=True,
            timeout=20,
        )
        if result.returncode:
            raise AssistantError("service_control_failed")
