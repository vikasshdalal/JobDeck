"""Synthetic end-to-end composer checks. Neither the writer nor WhatsApp is contacted."""
from contextlib import nullcontext
from pathlib import Path
import hashlib
import json
import sys
import tempfile
import time
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from macOS.communication import Assistant, Composer, Unavailable, dispatch
from macOS.forms import package

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "Integrations" if (ROOT / "Integrations").is_dir() else ROOT.parent)
SOURCE = SOURCE / "WhatsAppConversationAssistant"


class ComposePackage(unittest.TestCase):
    def test_only_opens_native_editor(self):
        with tempfile.TemporaryDirectory() as tmp:
            package(Path(tmp))
            ui = Path(tmp) / "Controls"
            script = (ui / "account/app.js").read_text()
            self.assertIn("path:'compose',contact:state.contact", script)
            self.assertNotIn("/native/compose/", script)
            self.assertIn('id="ask-composer"', (ui / "account/index.html").read_text())
            self.assertNotIn('id="ask-composer"', (ui / "queue/index.html").read_text())


@unittest.skipUnless(SOURCE.is_dir(), "Requires optional WhatsApp integration")
class ComposerTest(unittest.TestCase):
    def setUp(self):
        sys.path.insert(0, str(SOURCE))
        self.addCleanup(sys.path.remove, str(SOURCE))
        from conversation_assistant import types
        from conversation_assistant.live_worker import LiveWorker

        class Fixture:
            dispatch = LiveWorker.dispatch

        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        root = Path(self.tmp.name).resolve()
        self.enterContext(patch("macOS.communication.REPOS", root))
        self.enterContext(patch("conversation_assistant.live_worker.away.active", return_value=None))
        self.types = types
        worker = self.worker = Fixture()
        worker.store = Mock(root=root)
        worker.store.lock.return_value = nullcontext()
        worker.store.controls.return_value = {"paused":False}
        worker.archive = Mock()
        worker.enabled = worker.automatic = True
        worker.ready = lambda: True
        worker.epoch = time.time
        worker.clock = types.utcnow
        worker.total_limit, worker.contact_limit = 20, 4
        worker._today_count = len
        worker._waiting_for_owner = lambda cid, state: False
        identity = SimpleNamespace(contact_id="a", label="Sample contact", account="sender", address="recipient")
        worker.identities = {"a":identity}
        self.state = dict(hold=False, paused=False, reserved=set(), processed=set(),
                          preferences=dict(daily_limit=4, revision=1), contact_pause_revision=0,
                          generations=[], send_attempts=[])
        worker.state = lambda cid:self.state
        worker.provider = Mock(processing_authorized=True, synthetic_only=False)
        def writer(context):
            self.assertEqual(context.history, ())
            self.assertNotIn(identity.label, context.instructions)
            self.assertIn("Warm", context.instructions)
            return types.Candidate("a","sender",context.fingerprint,context.reply_to,"Running a bit late.")
        worker.provider.propose.side_effect = writer
        self.page = dict(fingerprint="a"*64, messages=[])
        worker.context = lambda i,m,**kw: types.Context("a","sender","recipient",m["id"],"fp",(),{},"")
        worker.transport = Mock(enrolled=True, send_authorized=True, clock=time.time)
        worker.transport.client.token_file = root / "auth.token"
        worker.transport.capture.return_value = self.page
        worker.transport.client.call.side_effect = self.receipt
        self.model = Assistant.__new__(Assistant)
        self.model.composer, self.model.api, self.model.slot = Composer(), types, 1
        self.model.model = Mock()
        self.model.model.worker.return_value = (worker,None)
        self.args = dict(contact="a")
        self.args.update(scope=self.call("open")["scope"],text="Running ten minutes late.")

    def receipt(self, path, *, data):
        self.assertEqual(path,"/v1/send")
        self.assertEqual(data["body"],self.args["text"])
        proof = Path(self.tmp.name) / ("review-"+data["nonce"])
        binding = "\n".join(str(data[k]) for k in
                            ("purpose","contact_id","nonce","context_token","body_hash","expires_at_ms"))
        self.assertEqual(proof.read_text(),hashlib.sha256(binding.encode()).hexdigest())
        self.assertEqual(proof.stat().st_mode & 0o777,0o600)
        return dict(data, status="sent", evidence="server_acknowledged", message_id="receipt",
                    source_time=self.types.utcnow(),kind="text")

    def call(self, name, **changes):
        return dispatch(self.model,dict(method="POST",path="/native/compose/"+name,
                                        body=json.dumps({**self.args,**changes})))

    def test_edit_approve_send_once(self):
        self.assertEqual(self.call("draft",tone="Warm",instructions="Say I am late")["text"],
                         "Running a bit late.")
        ticket = self.call("review")["ticket"]
        self.worker.transport.client.call.assert_not_called()
        self.assertEqual(self.call("send",ticket=ticket)["status"],"sent")
        with self.assertRaises(Unavailable):
            self.call("send",ticket=ticket)
        self.worker.transport.client.call.assert_called_once()
        self.assertFalse(list(Path(self.tmp.name).glob("review-*")))

    def test_changed_text_and_context(self):
        ticket = self.call("review")["ticket"]
        with self.assertRaises(Unavailable):
            self.call("send",ticket=ticket,text="Different text")
        ticket = self.call("review")["ticket"]
        self.page["fingerprint"]="b"*64
        with self.assertRaises(Unavailable):
            self.call("send",ticket=ticket)
        self.worker.transport.client.call.assert_not_called()

    def test_expired_and_paused(self):
        ticket = self.call("review")["ticket"]
        with patch("macOS.communication.time.monotonic",return_value=float("inf")):
            with self.assertRaises(Unavailable):
                self.call("send",ticket=ticket)
        ticket = self.call("review")["ticket"]
        self.state["paused"]=True
        with self.assertRaises(Unavailable):
            self.call("send",ticket=ticket)
        self.worker.transport.client.call.assert_not_called()

    def test_incoming_uses_original_transport(self):
        self.page["messages"]=[dict(id="question",kind="text",direction="incoming",text="Hello")]
        def ordinary(identity, *, body, nonce, durable_claim, expected_fingerprint, **other):
            self.assertTrue(durable_claim(nonce,self.types.digest(body),expected_fingerprint))
            return dict(status="sent",contact_id="a",nonce=nonce,body_hash=self.types.digest(body),
                        message_id="accepted",source_time=self.types.utcnow())
        self.worker.transport.send_once.side_effect = ordinary
        ticket = self.call("review")["ticket"]
        self.assertEqual(self.call("send",ticket=ticket)["status"],"sent")
        self.worker.transport.send_once.assert_called_once()
        self.worker.transport.client.call.assert_not_called()

    def test_uncertain_never_replays(self):
        self.worker.transport.client.call.side_effect = self.types.AssistantError("offline")
        ticket = self.call("review")["ticket"]
        for _ in range(2):
            with self.assertRaises(Unavailable):
                self.call("send",ticket=ticket)
        self.worker.transport.client.call.assert_called_once()
        self.assertFalse(list(Path(self.tmp.name).glob("review-*")))

    def test_bad_account_policy_limits_and_duplicate(self):
        with self.assertRaises(Unavailable):
            self.call("open",contact="unverified")
        with self.assertRaises(self.types.AssistantError):
            self.call("review",text="I'm in [your field]")
        with self.assertRaises(Unavailable):
            self.call("draft",tone="Warm",instructions="Email x@example.org")
        self.state["generations"] = [{}]*4
        with self.assertRaises(Unavailable):
            self.call("draft",tone="Warm",instructions="Say hi")
        self.worker.provider.propose.assert_not_called()
        self.page["messages"]=[dict(id="prior",kind="text",direction="outgoing",
                                   text=self.args["text"],source_time=self.types.utcnow())]
        with self.assertRaises(Unavailable):
            self.call("review")
        self.worker.transport.client.call.assert_not_called()
