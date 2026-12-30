"""Restore the original dashboard's logged-out device, leaving contacts paused."""

import os
import socket
import time

from . import headless_service as service
from .account_profile import BRIDGE_PORT
from .live_cli import read_private, write_private
from .live_worker import ui_lease
from .enrollment import bridge_address
from .types import AssistantError, utcnow


def wait_for_release():
    end = time.monotonic() + 15
    while time.monotonic() < end:
        try:
            with socket.create_connection(("127.0.0.1", BRIDGE_PORT), timeout=0.25):
                pass
        except ConnectionRefusedError:
            return
        time.sleep(0.2)
    raise AssistantError("previous_bridge_is_still_running")


def start(project, worker, *, preserve_web_controls=False):
    root = project / ".private/headless"
    marker = root / "relink-state.json"
    with ui_lease(worker.store.root):
        proof = service.verify_binary()
        config = read_private(root / "config.json")
        expected = {c.contact_id: c.address for c in worker.identities.values()}
        if {c["id"]: bridge_address(c) for c in config["contacts"]} != expected or any(
            c.account != config["account"] for c in worker.identities.values()
        ):
            raise AssistantError("configured_account_or_contacts_changed")
        recovery = read_private(marker) if marker.exists() else {}
        client = worker.transport.client
        try:
            status = client.call("/v1/status")
        except AssistantError:
            if recovery.get("phase") != "pairing":
                raise
            status = {}
        if status and (
            status.get("paired") is not False or status.get("connected") is not False
        ):
            raise AssistantError("existing_link_is_active")
        if any(worker.state(cid)["reserved"] for cid in expected):
            raise AssistantError("resolve_the_outstanding_send_before_relinking")
        preserve = preserve_web_controls or (
            recovery.get("phase") == "pairing"
            and recovery.get("preserve_web_controls") is True
        )
        restore_sending = (
            recovery.get("restore_sending", False)
            if recovery.get("phase") == "pairing"
            else config.get("sending_enabled") is True
        )
        if not preserve:
            worker.store.pause_all()
        config["sending_enabled"] = False
        write_private(root / "config.json", config)
        for cid in expected:
            if not preserve and not worker.state(cid)["paused"]:
                worker.store.append(
                    cid,
                    "live_contact_pause",
                    {
                        "paused": True,
                        "reason": "relink_select_contacts_after_verification",
                    },
                )
        write_private(
            marker,
            {
                "phase": "pairing",
                "preserve_web_controls": preserve,
                "restore_sending": restore_sending,
                "started_at": utcnow(),
                "account": config["account"],
                "contacts": expected,
            },
        )
        for label in (service.LABEL + ".pair", service.LABEL):
            if service.loaded(label):
                service.execute(
                    ["/bin/launchctl", "bootout", f"gui/{os.getuid()}/" + label]
                )
        wait_for_release()
        write_private(
            root / "pairing-approval.json",
            {
                "approved_at": utcnow(),
                "scope": "one_linked_device_on_this_mac",
                "account": config["account"],
                "contacts": list(expected),
                "binary_sha256": proof["binary_sha256"],
                "sending_enabled": False,
            },
        )
        service.submit(
            root / "pairing.launchagent.plist", service.definition(project, pair=True)
        )
    return {"status": "scan_the_new_qr_code"}


def finish(project, worker):
    root = project / ".private/headless"
    marker = root / "relink-state.json"
    recovery = read_private(marker) if marker.exists() else {}
    if recovery.get("phase") == "complete":
        return {"status": "account_already_verified"}
    if recovery.get("phase") != "pairing":
        raise AssistantError("no_device_relink_in_progress")
    expected = {cid: i.address for cid, i in worker.identities.items()}
    if expected != recovery["contacts"] or (
        not recovery.get("preserve_web_controls")
        and not worker.store.controls()["paused"]
    ):
        raise AssistantError("pairing_scope_or_pause_changed")
    with ui_lease(worker.store.root):
        client = worker.transport.client
        status = client.call("/v1/status")
        if (
            status.get("paired") is not True
            or status.get("connected") is not True
            or status.get("account") != recovery["account"]
            or status.get("sending_enabled") is not False
        ):
            raise AssistantError("scan_with_the_expected_whatsapp_account_first")
        # Reuse the same receipt and recipient checks as the ordinary worker.
        worker.transport.enrolled = True
        worker.transport.send_authorized = False
        for cid, identity in worker.identities.items():
            page = worker.transport.capture(identity, archive_only=True)
            worker.archive.add_page(
                cid,
                page,
                date_order=worker.transport.date_order,
                timezone_name=worker.transport.timezone_name,
            )
            worker.archive.mark_capture(
                cid,
                status="baseline_captured",
                details={
                    "captured_at": utcnow(),
                    "latest_visible_ids": [row["id"] for row in page["messages"]],
                    "do_not_reply_to_initial_backlog": True,
                },
            )
        if service.loaded(service.LABEL + ".pair"):
            service.main(["handoff"])
        if not service.loaded(service.LABEL):
            raise AssistantError("persistent_bridge_is_not_loaded")
        # A restart may briefly disconnect the linked device. Keep the marker for a safe retry.
        end = time.monotonic() + 15
        while not worker.transport.ready(recovery["account"]):
            if time.monotonic() >= end:
                raise AssistantError("bridge_reconnecting_try_finish_again")
            time.sleep(0.25)
        if recovery.get("preserve_web_controls"):
            schedule = read_private(root / "config.json").get("scheduled") or {}
            if schedule.get("enabled"):
                manifest = read_private(
                    project / ".private/scheduled-recipient/manifest.json"
                )
                result = client.call("/v1/scheduled-verify", data={})
                expected_binding = {
                    "account": recovery["account"],
                    "contact_id": manifest["contact"]["id"],
                    "address": manifest["contact"]["phone"],
                    "label": manifest["contact"]["label"],
                    "migration_id": manifest["migration_id"],
                }
                if result.get("verified") is not True or any(
                    result.get(k) != v for k, v in expected_binding.items()
                ):
                    raise AssistantError("scheduled_recipient_not_yet_verified")
                recovery["schedule_verified_at"] = utcnow()
        write_private(
            root / "verification.json",
            {
                "schema_version": 1,
                "verified_at": utcnow(),
                "account": recovery["account"],
                "contacts": expected,
                "no_send_rehearsal_passed": True,
                "capture_gap_recorded": True,
            },
        )
        if (
            recovery.get("preserve_web_controls")
            and recovery.get("restore_sending")
            and not worker.store.controls()["paused"]
        ):
            config = read_private(root / "config.json")
            if config.get("account") != recovery["account"]:
                raise AssistantError("pairing_scope_changed")
            config["sending_enabled"] = True
            write_private(root / "config.json", config)
        control = project / ".private/control-settings.json"
        if control.exists():
            ui = read_private(control)
            ui["setup_status"] = "ready"
            write_private(control, ui)
        write_private(
            marker, {**recovery, "phase": "complete", "verified_at": utcnow()}
        )
    return {"status": "account_verified_select_which_contacts_to_resume"}
