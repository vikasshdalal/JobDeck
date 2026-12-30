"""Explicit phone selection, protocol check, owner confirmation, paused enrollment.

No model calls or sends. Scope is the atomic roster commit; original bindings
cannot be replaced. Incomplete enrollment fails closed and can be retried.
"""

import hmac
from pathlib import Path
import re
import secrets
import time

from .identity import LiveIdentity
from .live_archive import LiveArchive
from .live_worker import ui_lease
from .store import private_dir
from .types import AssistantError, Contact, digest, instant, utcnow, is_group_address


def verification_method(address):
    return (
        "whatsapp_group_and_owner_confirmation"
        if is_group_address(address)
        else "whatsapp_number_and_owner_confirmation"
    )


def bridge_address(binding):
    return binding.get("group_jid") or binding.get("phone")


def joined_groups(worker):
    account = worker.account
    result = worker.transport.client.call("/v1/groups")
    if result.get("account") != account or not isinstance(result.get("groups"), list):
        raise AssistantError("linked_account_groups_unavailable")
    return [
        row
        for row in result["groups"]
        if isinstance(row, dict)
        and is_group_address(row.get("address"))
        and isinstance(row.get("label"), str)
        and row["label"].strip()
    ]


def enrolled_contacts(root, seeds, *, account=None):
    from .live_cli import read_private

    path = root / "scope.json"
    if not path.exists():
        return seeds
    scope = read_private(path)
    original = {c.id: c for c in seeds}
    bindings = scope.get("contacts", {})
    metadata = scope.get("enrollments", {})
    if (
        not isinstance(bindings, dict)
        or not isinstance(metadata, dict)
        or len(bindings) > 100
    ):
        raise AssistantError("invalid_enrollment_scope")
    if not set(original) <= set(bindings) or set(metadata) != set(bindings) - set(
        original
    ):
        raise AssistantError("original_contact_scope_changed")
    for cid, c in original.items():
        if bindings[cid] != {"account": c.account, "address": c.address}:
            raise AssistantError("original_contact_binding_changed")
    contacts = list(seeds)
    account = seeds[0].account if seeds else account
    if not account:
        raise AssistantError("account_binding_required")
    for cid, item in metadata.items():
        if (
            not re.fullmatch(r"contact-[a-f0-9]{12}", cid)
            or not isinstance(item, dict)
            or item.get("verification")
            != verification_method(bindings[cid].get("address"))
            or not re.fullmatch(r"[a-f0-9]{64}", item.get("selection_hash", ""))
        ):
            raise AssistantError("invalid_enrollment_proof")
        instant(item.get("confirmed_at"))
        binding = bindings[cid]
        if binding.get("account") != account:
            raise AssistantError("enrollment_account_mismatch")
        c = Contact(
            cid, item.get("label", ""), account, binding.get("address", ""), False
        )
        c.validate(allow_live_archive=True)
        LiveIdentity(c.id, c.label, c.account, c.address).validate()
        contacts.append(c)
    return tuple(contacts)


class ContactEnrollment:
    def __init__(self, project, worker, settings, *, clock=time.time):
        self.project = Path(project)
        self.root = self.project / ".private"
        self.worker, self.settings, self.clock = worker, settings, clock

    def pending(self, cid):
        item = next(
            (c for c in self.settings["requested_contacts"] if c["id"] == cid), None
        )
        if item is None:
            raise AssistantError("pending_contact_not_found")
        if not re.fullmatch(r"contact-[a-f0-9]{12}", cid):
            raise AssistantError("invalid_contact_request")
        LiveIdentity(cid, item["label"], self.account, item["address"]).validate()
        return item

    @property
    def account(self):
        return (
            getattr(self.worker, "account", None)
            or next(iter(self.worker.identities.values())).account
        )

    def selection(self, item):
        return digest({k: item[k] for k in ("id", "label", "address", "requested_at")})

    def ready(self):
        if not self.worker.transport.enrolled or not self.worker.ready():
            raise AssistantError("headless_pairing_and_verification_required")

    def _allow(self, item):
        from .live_cli import read_private, write_private

        path = self.root / "headless/config.json"
        config = read_private(path)
        if config["account"] != self.account:
            raise AssistantError("enrollment_account_mismatch")
        desired = {
            "id": item["id"],
            "label": item["label"],
            ("group_jid" if is_group_address(item["address"]) else "phone"): item[
                "address"
            ],
        }
        found = next((c for c in config["contacts"] if c["id"] == item["id"]), None)
        if found and found != desired:
            raise AssistantError("enrollment_binding_changed")
        if not found:
            if len(config["contacts"]) >= 100 or any(
                bridge_address(c) == item["address"] for c in config["contacts"]
            ):
                raise AssistantError("duplicate_or_full_contact_scope")
            config["contacts"].append(desired)
            write_private(path, config)

    def _verify(self, item):
        result = self.worker.transport.client.call(
            "/v1/verify", data={"contact_id": item["id"]}
        )
        expected = {
            "contact_id": item["id"],
            "account": self.account,
            "address": item["address"],
            "label": item["label"],
        }
        if result.get("verified") is not True or any(
            result.get(k) != v for k, v in expected.items()
        ):
            raise AssistantError(
                "group_membership_or_posting_permission_unverified"
                if is_group_address(item["address"])
                else "exact_whatsapp_number_not_verified"
            )

    def verify(self, cid):
        from .live_cli import write_private

        item = self.pending(cid)
        self.ready()
        with ui_lease(self.root):
            group = is_group_address(item["address"])
            if group:
                if not any(
                    row["address"] == item["address"]
                    for row in joined_groups(self.worker)
                ):
                    raise AssistantError(
                        "group_membership_or_posting_permission_unverified"
                    )
            else:
                self._allow(item)
                self._verify(item)
            token = secrets.token_urlsafe(32)
            item["check"] = {
                "selection_hash": self.selection(item),
                "token_hash": digest(token),
                "expires_at": self.clock() + 300,
                "verified_at": utcnow(),
            }
            write_private(self.root / "control-settings.json", self.settings)
        return {
            "kind": "group" if group else "contact",
            "status": "group_verified_owner_confirmation_required"
            if group
            else "number_verified_owner_confirmation_required",
            "contact_id": cid,
            "label": item["label"],
            "address": item["address"],
            "confirmation_token": token,
            "note": "Confirm the selected WhatsApp group."
            if group
            else "WhatsApp confirms this number is registered. Check it against the intended person in your phone; the name above is your label, not independent identity proof.",
        }

    def confirm(self, cid, data):
        from .live_cli import read_private, write_private

        item = self.pending(cid)
        check = item.get("check", {})
        if (
            data.get("confirmed_identity") is not True
            or data.get("address") != item["address"]
            or data.get("label") != item["label"]
            or check.get("selection_hash") != self.selection(item)
            or self.clock() >= check.get("expires_at", 0)
            or not isinstance(data.get("confirmation_token"), str)
            or not hmac.compare_digest(
                check.get("token_hash", ""), digest(data["confirmation_token"])
            )
        ):
            raise AssistantError("fresh_exact_recipient_confirmation_required")
        # A committed contact is recoverable if a process stopped before the
        # verification file or pending-request cleanup was written.
        with ui_lease(self.root):
            self._allow(item)
            self._verify(item)
            scope = read_private(self.root / "scope.json")
            cid = item["id"]
            committed = cid in scope["contacts"]
            if committed:
                if scope.get("enrollments", {}).get(cid, {}).get(
                    "selection_hash"
                ) != self.selection(item):
                    raise AssistantError("enrollment_binding_changed")
            else:
                self.ready()
                destination = self.root / cid
                if destination.exists():
                    # Recover only our exact, confirmed pre-commit artifact.
                    # Unknown folders are never adopted or overwritten.
                    private_dir(destination)
                    events = self.worker.store._read(
                        destination / "conversation.jsonl", cid
                    )
                    confirmations = [
                        e["payload"]
                        for e in events
                        if e["kind"] == "contact_enrollment_confirmed"
                    ]
                    if (
                        set(p.name for p in destination.iterdir())
                        != {"conversation.jsonl"}
                        or len(confirmations) != 1
                        or confirmations[0].get("selection_hash")
                        != self.selection(item)
                        or not events
                        or events[0]["kind"] != "live_contact_pause"
                        or events[0]["payload"].get("paused") is not True
                        or any(
                            e["kind"]
                            not in {
                                "live_contact_pause",
                                "contact_enrollment_confirmed",
                                "captured_message",
                                "archive_capture_status",
                            }
                            for e in events
                        )
                    ):
                        raise AssistantError("unrecognized_contact_directory")
                    recovered = self.root / (
                        ".enrollment-recovered-" + cid + "-" + secrets.token_hex(6)
                    )
                    destination.rename(recovered)
                    self.worker.store.append(
                        "global",
                        "contact_enrollment_precommit_recovered",
                        {"contact_id": cid, "preserved_folder": recovered.name},
                    )
                identity = LiveIdentity(
                    cid, item["label"], self.account, item["address"]
                )
                snapshot = self.worker.transport.capture(identity, archive_only=True)
                stage = self.root / (".enrollment-" + secrets.token_hex(8))
                private_dir(stage)
                contact = Contact(
                    cid, item["label"], self.account, item["address"], False
                )
                archive = LiveArchive(stage, (contact,))
                archive.store.append(
                    cid,
                    "live_contact_pause",
                    {"paused": True, "reason": "new_contact_owner_resume_required"},
                )
                archive.store.append(
                    cid,
                    "contact_enrollment_confirmed",
                    {
                        "verification": verification_method(item["address"]),
                        "selection_hash": self.selection(item),
                        "confirmed_at": utcnow(),
                    },
                )
                archive.add_page(
                    cid, snapshot, date_order="MDY", timezone_name="America/Toronto"
                )
                archive.mark_capture(
                    cid,
                    status="baseline_captured",
                    details={
                        "captured_at": utcnow(),
                        "latest_visible_ids": [m["id"] for m in snapshot["messages"]],
                        "do_not_reply_to_initial_backlog": True,
                        "capture_gap_possible": True,
                    },
                )
                if destination.exists():
                    raise AssistantError("unrecognized_contact_directory")
                with self.worker.store.lock():
                    # Scope is committed last. The folder already has a pause
                    # and baseline, so a reloading daemon cannot answer backlog.
                    (stage / cid).rename(destination)
                    scope["contacts"][cid] = {
                        "account": self.account,
                        "address": item["address"],
                    }
                    scope.setdefault("enrollments", {})[cid] = {
                        "label": item["label"],
                        "confirmed_at": utcnow(),
                        "selection_hash": self.selection(item),
                        "verification": verification_method(item["address"]),
                    }
                    write_private(self.root / "scope.json", scope)
                for name in ("scope.json", "store.lock"):
                    (stage / name).unlink()
                stage.rmdir()
            proof = read_private(self.root / "headless/verification.json")
            if (
                proof.get("account") != self.account
                or proof.get("no_send_rehearsal_passed") is not True
            ):
                raise AssistantError("existing_account_proof_required")
            proof["contacts"] = {
                key: value["address"] for key, value in scope["contacts"].items()
            }
            proof["verified_at"] = utcnow()
            write_private(self.root / "headless/verification.json", proof)
            self.settings["requested_contacts"] = [
                c for c in self.settings["requested_contacts"] if c["id"] != cid
            ]
            write_private(self.root / "control-settings.json", self.settings)
            self.worker.store.append(
                "global",
                "contact_enrollment_completed",
                {"contact_id": cid, "paused": True, "sent": 0},
            )
        return {
            "status": "contact_verified_and_enrolled_paused",
            "contact_id": cid,
            "sent": 0,
        }

    def cancel(self, cid):
        from .live_cli import read_private, write_private

        item = self.pending(cid)
        with ui_lease(self.root):
            scope = read_private(self.root / "scope.json")
            if cid in scope["contacts"]:
                raise AssistantError("enrolled_contact_cannot_be_removed_as_pending")
            path = self.root / "headless/config.json"
            if path.exists():
                config = read_private(path)
                config["contacts"] = [c for c in config["contacts"] if c["id"] != cid]
                write_private(path, config)
            self.settings["requested_contacts"] = [
                c for c in self.settings["requested_contacts"] if c["id"] != cid
            ]
            write_private(self.root / "control-settings.json", self.settings)
            self.worker.store.append(
                "global", "contact_enrollment_cancelled", {"contact_id": item["id"]}
            )
        return {"status": "contact_request_cancelled"}
