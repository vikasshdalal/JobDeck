"""Exercise a clean two-account install using fictional numbers, without a listener."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class PortableTests(unittest.TestCase):
    def test_clean_runtime(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp).resolve()
            for slot in (1, 2):
                env = {
                    **os.environ,
                    "HOME": str(home),
                    "CONVERSATION_ACCOUNT": "primary" if slot == 1 else "second",
                }
                subprocess.run(
                    [sys.executable, "-B", __file__, str(slot)],
                    cwd=ROOT,
                    env=env,
                    check=True,
                )


def exercise(slot):
    import shutil
    from unittest.mock import patch

    sys.path.insert(0, str(ROOT))
    from scripts import whatsapp as setup
    from macOS import communication as adapter

    os.umask(0o077)
    assert setup.BASE == adapter.REPOS
    if slot == 1:
        shutil.copytree(setup.SOURCE, setup.BASE)
    sys.path[:0] = [str(setup.APP), str(setup.QUEUE)]
    from conversation_assistant import accounts, live_cli

    if slot == 1:
        setup.initialize("+12025550101")
        accounts.create_secondary(setup.APP, "+12025550102")
        setup.bind("+12025550103")
        with patch(
            "socket.socket.connect", side_effect=AssertionError("Network prohibited")
        ):
            queue = adapter.Schedules()
            assert queue.read("/api/summary", {})["paused"]
            assert not queue.read("/api/summary", {})["enabled"]
            assert len(queue.read("/api/status", {})["contacts"]) == 1
            assert not queue.store.messages()
            assert (
                queue.store.get_setting("headless_binding")["phone"] == "+12025550103"
            )
            assert queue.store.db.stat().st_mode & 0o077 == 0
            # Verify the exact approved draft reaches the Go bridge's private
            # manifest. Keep the queue paused and forbid any network access.
            from queue_store import QueueError
            import json

            store = queue.store
            binding = store.get_setting("headless_binding")
            mid = store.create(binding["id"], "Example only", "2099-06-07T10:00")
            try:
                store.arm(mid, "invalid")
            except QueueError:
                pass
            else:
                raise AssertionError("Accepted an invalid review code")
            store.arm(mid, store.preview(mid)["review_code"])
            manifest = json.loads(
                Path(store.get_setting("headless_manifest_path")).read_text()
            )
            assert (
                manifest["entries"][0]["approval_hash"]
                == store.message(mid)["approval_hash"]
            )
            assert manifest["contact"]["label"] == setup.LABEL
            assert store.get_setting("paused", True) and not store.execution_ready()
            store.cancel(mid)
            assert store.message(mid)["state"] == "cancelled"
            try:
                setup.bind("+12025550104")
            except SystemExit:
                pass
            else:
                raise AssertionError(
                    "Attempted to replace an existing schedule binding"
                )
    account = adapter.Assistant(slot)
    model = account.model
    with patch(
        "socket.socket.connect", side_effect=AssertionError("Network prohibited")
    ):
        worker, cfg = model.worker()
        assert cfg["cloud_processing_authorized"] is False
        assert (
            not worker.automatic
            and not worker.transport.send_authorized
            and not worker.identities
        )
        assert not worker.transport.enrolled and worker.store.controls()["paused"]
        assert worker.account == {1: "+12025550101", 2: "+12025550102"}[slot]
        assert not live_cli.read_private(
            model.project / ".private/headless/config.json"
        )["sending_enabled"]
        with (
            patch.object(
                model, "service", return_value={"loaded": False, "running": False}
            ),
            patch.object(
                model,
                "pairing",
                return_value={
                    "state": "not_started",
                    "connected": False,
                    "verified": False,
                },
            ),
        ):
            result = account.read("/api/summary", {})
            assert result["contacts"] == 0 and result["paused"]
            assert account.read("/api/patterns", {})["samples"] == []
            assert account.read("/api/away", {})["rule"]["enabled"] is False


if __name__ == "__main__":
    exercise(int(sys.argv[1]))
