"""Local operational CLI. Configuration and pause journal default to disabled."""

import argparse
import json
import os
from pathlib import Path
import signal
import threading
import time

from .codex_provider import CodexSubscriptionProvider
from .live_archive import LiveArchive
from .live_worker import LiveWorker
from .identity import LiveIdentity
from .headless_transport import HeadlessClient, GuardedHeadlessTransport
from .store import check_path, open_private, private_dir, sync_directory
from .types import AssistantError, Contact, canonical, utcnow

from .account_profile import PROJECT, SECOND, SOURCE

ALLOWLIST = set()
DEFAULT = {
    "schema_version": 2,
    "transport": "headless",
    "enabled": False,
    "automatic_replies": False,
    "interval_seconds": 180,
    "model": "",
    "source_date_order": "MDY",
    "display_timezone": "America/Toronto",
    "limits_timezone": "America/Toronto",
    "per_contact_daily_limit": 30,
    "daily_total_limit": 120,
    "cloud_processing_authorized": False,
    "initial_backlog_replies": False,
}


def completed_background_rehearsal(result, expected_contacts=None):
    captured = {
        "collecting_messages",
        "no_new_unanswered_message",
        "owner_or_assistant_already_replied",
        "ready_for_generation_no_send_rehearsal",
        "initial_baseline_no_reply",
        "no_incoming_message",
        "unavailable_message_needs_owner",
        "source_time_unavailable_needs_owner",
        "old_or_unverified_message_no_backlog_reply",
        "needs_owner",
        "history_backfill_required_before_reply",
        "owner_reaction_already_acknowledged",
        "checkin_activation_grace",
        "checkin_activation_pending",
        "checkin_paused_rehearsal",
        "checkin_quiet_hours",
        "checkin_already_sent_waiting_for_reply",
        "checkin_waiting_for_three_hours",
        "checkin_stale_conversation",
        "checkin_fresh_observation_grace",
        "checkin_global_spacing",
        "checkin_waiting_for_hourly_check",
        "checkin_capture_unverified",
        "checkin_clock_unverified",
        "checkin_no_recent_incoming",
        "checkin_unavailable_context",
        "checkin_unverified_source_time",
        "checkin_no_answered_conversation",
    }
    return (
        result.get("execution_context") == "headless_local_backend"
        and result.get("status") == "completed"
        and result.get("sent") == 0
        and result.get("generation_allowed") is False
        and result.get("sending_allowed") is False
        and set(result.get("contacts", {}))
        == (ALLOWLIST if expected_contacts is None else set(expected_contacts))
        and all(c.get("status") in captured for c in result["contacts"].values())
    )


def read_private(path):
    fd = open_private(path)
    with os.fdopen(fd, "r", encoding="utf-8") as file:
        return json.load(file)


def write_private(path, data):
    check_path(path)
    temporary = path.with_name(path.name + ".tmp")
    fd = open_private(temporary, write=True, create=True)
    with os.fdopen(fd, "wb") as file:
        file.truncate(0)
        file.write(canonical(data) + b"\n")
        file.flush()
        os.fsync(file.fileno())
    if path.exists():
        existing = open_private(path)
        os.close(existing)
    os.replace(temporary, path)
    sync_directory(path.parent)


def background_cycle(project=PROJECT, *, factory=None):
    """An enrollment lease delays a cycle; it must not terminate the daemon."""
    try:
        worker, settings = factory() if factory else make_worker(project)
        return worker.tick(), settings
    except AssistantError as error:
        if str(error) not in {"assistant_busy", "another_capture_or_worker_is_running"}:
            raise
        return {
            "status": "waiting_for_enrollment_or_existing_cycle",
            "reason": str(error),
            "sent": 0,
        }, DEFAULT.copy()


def next_checkin_wake(settings, now=None):
    policy = settings.get("checkins") or {}
    if (
        policy.get("enabled") is not True
        or policy.get("timing_mode") != "last_activity_hourly"
    ):
        return None
    from .checkins import hourly_slot
    from .types import instant

    stamp = now or utcnow()
    _, next_slot = hourly_slot(policy, stamp)
    return max(1, (instant(next_slot) - instant(stamp)).total_seconds())


def cycle_wake(result, settings):
    if result.get("status") == "waiting_for_enrollment_or_existing_cycle":
        return 5
    # A superseded draft never started a send. Recapture the new turn soon,
    # subject to normal eligibility, instead of waiting a full polling interval.
    for outcome in result.get("contacts", {}).values():
        if outcome.get("status") == "collecting_messages" or outcome.get("reason") in {
            "live_context_changed_before_send",
            "live_send_not_started_headless_context_changed",
        }:
            return 2
    wake = next_checkin_wake(settings)
    if any(row.get("routine_active") for row in result.get("contacts", {}).values()):
        return min(120, wake) if wake is not None else 120
    return wake


def wait_for_next_cycle(
    root, stop, interval, clock=time.monotonic, *, retry_after=None, started_at=None
):
    began = clock() if started_at is None else started_at
    # Leave a short idle window even when a slow cycle exceeded its interval.
    earliest = clock() + 1 if started_at is not None else began
    while not stop.is_set():
        control = root / "control-settings.json"
        values = read_private(control) if control.exists() else {}
        if values.get("stop_requested") is True:
            return True
        seconds = values.get("interval_seconds", interval)
        if type(seconds) is not int or not 30 <= seconds <= 3600:
            raise AssistantError("invalid_interval")
        if retry_after is not None:
            seconds = min(seconds, retry_after)
        remaining = max(earliest, began + seconds) - clock()
        if remaining <= 0:
            return False
        if stop.wait(min(5, remaining)):
            return True
    return True


def make_worker(project=PROJECT):
    root = project / ".private"
    private_dir(root)
    settings = (
        read_private(root / "live-config.json")
        if (root / "live-config.json").exists()
        else DEFAULT.copy()
    )
    if (root / "control-settings.json").exists():
        settings = {
            **settings,
            "interval_seconds": read_private(root / "control-settings.json").get(
                "interval_seconds", settings["interval_seconds"]
            ),
        }
    if (
        settings.get("schema_version") not in {1, 2}
        or not isinstance(settings.get("model"), str)
        or settings.get("initial_backlog_replies") is not False
        or settings.get("source_date_order") != "MDY"
        or settings.get("display_timezone") != "America/Toronto"
        or type(settings.get("interval_seconds")) is not int
        or not 30 <= settings["interval_seconds"] <= 3600
    ):
        raise AssistantError("invalid_live_configuration")
    observations = read_private(project / ".setup/identity-observations.json")
    if {c["requested_id"] for c in observations["contacts"]} != (
        set() if SECOND else ALLOWLIST
    ):
        raise AssistantError("unexpected_preconfigured_contacts")
    contacts = tuple(
        Contact(
            c["requested_id"],
            c["display_label"],
            observations["observed_sending_account"],
            c["observed_address"],
            False,
        )
        for c in observations["contacts"]
    )
    from .enrollment import enrolled_contacts

    contacts = enrolled_contacts(
        root, contacts, account=observations["observed_sending_account"]
    )
    identities = tuple(
        LiveIdentity(
            c.id, c.label, c.account, c.address, (observations["sending_profile_name"],)
        )
        for c in contacts
    )
    archive = LiveArchive(
        root, contacts, empty_account=observations["observed_sending_account"]
    )
    client = HeadlessClient(root / "headless/auth.token")
    verification_path = root / "headless/verification.json"
    enrolled = False
    if verification_path.exists():
        proof = read_private(verification_path)
        enrolled = (
            proof.get("schema_version") == 1
            and proof.get("account") == observations["observed_sending_account"]
            and proof.get("contacts") == {i.contact_id: i.address for i in identities}
            and proof.get("no_send_rehearsal_passed") is True
        )
    relink = root / "headless/relink-state.json"
    if relink.exists() and read_private(relink).get("phase") == "pairing":
        enrolled = False
    transport = GuardedHeadlessTransport(
        client,
        capture_authorized=True,
        send_authorized=settings["automatic_replies"],
        enrolled=enrolled,
    )
    ready = lambda: transport.ready(observations["observed_sending_account"])
    provider = CodexSubscriptionProvider(
        root / ".model-work",
        enabled=settings["enabled"],
        synthetic_only=False,
        processing_authorized=settings["cloud_processing_authorized"],
        model=settings["model"],
        allow_exploratory_invitations=settings.get("allow_exploratory_invitations")
        is True,
    )
    worker = LiveWorker(
        archive,
        identities,
        transport,
        provider,
        enabled=settings["enabled"],
        automatic_replies=settings["automatic_replies"],
        away_notice_only=not SECOND and project == SOURCE,
        ready=ready,
        per_contact_daily_limit=settings["per_contact_daily_limit"],
        daily_total_limit=settings["daily_total_limit"],
        limits_timezone=settings["limits_timezone"],
        checkin_policy=settings.get("checkins"),
        observation_gap_seconds=max(900, settings["interval_seconds"] * 2 + 30),
        checkin_ready=lambda: (
            read_private(root / "live-config.json").get("checkins")
            == settings.get("checkins")
        ),
        visual_replies_since=settings.get("visual_replies_since"),
        reactions_activated_at=settings.get("reactions_activated_at")
        if settings.get("reactions_enabled") is True
        else None,
    )
    worker.account = observations["observed_sending_account"]
    worker.voice_profile_root = SOURCE / ".private" if SECOND else root
    return worker, settings


class WorkerFactory:
    """Reuse verified journals until account/configuration bindings change."""

    def __init__(self, project):
        self.project = Path(project)
        self.lock = threading.RLock()
        self.cached = None
        self.revision = None

    def get(self, factory=None):
        factory = factory or make_worker
        paths = [self.project / ".setup/identity-observations.json"]
        paths += [
            self.project / ".private" / name
            for name in (
                "live-config.json",
                "control-settings.json",
                "scope.json",
                "headless/verification.json",
                "headless/relink-state.json",
            )
        ]
        with self.lock:
            revision = [id(factory)]
            for path in paths:
                check_path(path)
                if not path.exists():
                    revision.append(None)
                    continue
                fd = open_private(path)
                try:
                    info = os.fstat(fd)
                    revision.append(
                        (
                            info.st_dev,
                            info.st_ino,
                            info.st_size,
                            info.st_mtime_ns,
                            info.st_ctime_ns,
                        )
                    )
                finally:
                    os.close(fd)
            if self.cached is None or revision != self.revision:
                self.cached = factory(self.project)
                self.revision = revision
            return self.cached


def main(argv=None):
    parser = argparse.ArgumentParser(
        description="Private live WhatsApp worker controls"
    )
    parser.add_argument(
        "command",
        choices=[
            "status",
            "configure-disabled",
            "verify-headless",
            "rehearse",
            "tick",
            "pause",
            "resume",
            "run",
        ],
    )
    args = parser.parse_args(argv)
    root = PROJECT / ".private"
    private_dir(root)
    if args.command == "verify-headless":
        from .headless_setup import verify_enrollment

        print(json.dumps(verify_enrollment(), indent=2))
        return 0
    if args.command == "configure-disabled":
        if not (root / "live-config.json").exists():
            write_private(root / "live-config.json", DEFAULT)
        print(json.dumps({"status": "configured_disabled", "sent": 0}))
        return 0
    factory = WorkerFactory(PROJECT) if args.command == "run" else None
    worker, settings = factory.get() if factory else make_worker()
    if args.command == "status":
        result = {
            "enabled": settings["enabled"],
            "automatic_replies": settings["automatic_replies"],
            "paused": worker.store.controls()["paused"],
            "interval_seconds": settings["interval_seconds"],
            "transport": "headless",
            "headless_verified": worker.transport.enrolled,
            "reactions_enabled": bool(settings.get("reactions_enabled")),
            "checkins": settings.get("checkins", {"enabled": False}),
            "contacts": {
                cid: {
                    "records": len(worker.archive.latest(cid)),
                    "baseline_present": bool(worker.state(cid)["baseline_at"]),
                    "hold": worker.state(cid)["hold"],
                    "unresolved_attempts": len(worker.state(cid)["reserved"]),
                    "verified_sends": len(worker.state(cid)["sends"]),
                }
                for cid in worker.identities
            },
        }
        if (root / "last-tick.json").exists():
            result["last_tick"] = read_private(root / "last-tick.json")
    elif args.command == "pause":
        worker.store.pause_all()
        result = {"status": "paused", "in_flight_attempt_may_complete": True}
        if (root / "headless/config.json").exists():
            bridge = read_private(root / "headless/config.json")
            bridge["sending_enabled"] = False
            write_private(root / "headless/config.json", bridge)
    elif args.command == "resume":
        if not settings.get("cloud_processing_authorized"):
            raise AssistantError("writer_opt_in_required")
        if any(not worker.state(cid)["baseline_at"] for cid in worker.identities):
            raise AssistantError("all_contact_baselines_required")
        if not worker.transport.enrolled or not worker.ready():
            raise AssistantError("headless_pairing_and_no_send_verification_required")
        bridge = read_private(root / "headless/config.json")
        bridge["sending_enabled"] = True
        write_private(root / "headless/config.json", bridge)
        if (root / "control-settings.json").exists():
            control = read_private(root / "control-settings.json")
            control["stop_requested"] = False
            write_private(root / "control-settings.json", control)
        settings.update(
            schema_version=2, transport="headless", enabled=True, automatic_replies=True
        )
        write_private(root / "live-config.json", settings)
        worker.store.append(
            "global",
            "global_pause",
            {"paused": False, "reason": "owner_authorized_automatic_replies"},
        )
        result = {
            "status": "enabled_for_authorized_contacts",
            "interval_seconds": settings["interval_seconds"],
        }
    elif args.command == "run":
        stop = threading.Event()

        def stopping(*_):
            worker.store.append(
                "global", "global_pause", {"paused": True, "reason": "worker_stopped"}
            )
            stop.set()

        signal.signal(signal.SIGTERM, stopping)
        signal.signal(signal.SIGINT, stopping)
        while not stop.is_set():
            if (root / "control-settings.json").exists() and read_private(
                root / "control-settings.json"
            ).get("stop_requested") is True:
                break
            began = time.monotonic()
            result, settings = background_cycle(factory=factory.get)
            if factory.cached is not None:
                worker = factory.cached[0]
            write_private(
                root / "last-tick.json",
                {
                    "recorded_at": utcnow(),
                    "duration_seconds": round(time.monotonic() - began, 3),
                    **result,
                },
            )
            interval = settings["interval_seconds"]
            control = root / "control-settings.json"
            if control.exists():
                interval = read_private(control).get("interval_seconds", interval)
            if type(interval) is not int or not 30 <= interval <= 3600:
                raise AssistantError("invalid_interval")
            retry_after = cycle_wake(result, settings)
            if wait_for_next_cycle(
                root, stop, interval, retry_after=retry_after, started_at=began
            ):
                break
        return 0
    elif args.command == "rehearse":
        # Exercise capture and the worker without model calls, typing or sending.
        worker.enabled = True
        worker.automatic = False
        result = worker.tick(allow_model=False, allow_sends=False, rehearsal=True)
        write_private(
            root / "rehearsal-result.json",
            {
                "recorded_at": utcnow(),
                "generation_allowed": False,
                "sending_allowed": False,
                "execution_context": "headless_local_backend",
                **result,
            },
        )
    else:
        result = worker.tick()
        write_private(root / "last-tick.json", {"recorded_at": utcnow(), **result})
    print(json.dumps(result, indent=2))
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except AssistantError as error:
        print(json.dumps({"status": "blocked", "reason": str(error), "sent": 0}))
        raise SystemExit(2)
    except PermissionError:
        print(
            json.dumps(
                {
                    "status": "blocked",
                    "reason": "local_filesystem_permission_required",
                    "sent": 0,
                }
            )
        )
        raise SystemExit(2)
    except (OSError, ValueError, KeyError, TypeError):
        print(
            json.dumps(
                {
                    "status": "blocked",
                    "reason": "local_configuration_or_state_error",
                    "sent": 0,
                }
            )
        )
        raise SystemExit(2)
