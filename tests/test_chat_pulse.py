"""Fictional conversation fixtures only. No services, credentials or network."""
from contextlib import nullcontext
from datetime import datetime, timedelta, timezone
import json
from pathlib import Path
from types import SimpleNamespace
import tempfile
import unittest
from unittest.mock import Mock, patch

from macOS import chat_pulse as pulse, forms
from macOS.communication import Assistant, Unavailable, dispatch


class PulseTests(unittest.TestCase):
    def setUp(self):
        self.now = datetime(2026, 12, 1, 18, tzinfo=timezone.utc)
        self.events, self.rows = [], {}
        self.add = lambda kind, payload: self.events.append(
            dict(kind=kind, payload=payload, sequence=len(self.events)+1))
        self.worker = SimpleNamespace(
            store=SimpleNamespace(events=lambda cid: list(self.events), lock=nullcontext,
                                  _append=lambda cid, kind, payload: self.add(kind, payload)),
            identities={"a":SimpleNamespace(account="sample",address="direct"),
                        "group":SimpleNamespace(account="sample",address="group")},
            zone=timezone.utc, clock=lambda:self.now)
        self.model = Assistant.__new__(Assistant)
        self.model.model = SimpleNamespace(worker=lambda:(self.worker,{}))
        self.model.api = SimpleNamespace(is_group_address=lambda address:address=="group",
            captured_history=Mock(side_effect=lambda events:(dict(self.rows),len(self.rows))),
            message_time=lambda row:row["time"],instant=lambda time:time)

    def write(self, response, enabled):
        data=dict(contact_id="a",enabled=enabled,revision=response["revision"],binding=response["binding"])
        return dispatch(self.model,dict(method="POST",path="/api/control/pulse",body=json.dumps(data)))

    def read(self, cid="a"):
        return dispatch(self.model,dict(method="GET",path="/api/pulse?contact="+cid))

    def row(self, hour, role, body="Hello", kind="text", assisted=False):
        mid=str(len(self.rows))
        self.rows[mid]=dict(time=self.now+timedelta(hours=hour),direction=role,text=body,kind=kind)
        if assisted:
            self.add("live_send_verified",dict(message_id=mid))

    def report(self):
        return pulse.analyze(self.rows,self.events,self.model.api.message_time,self.now,timezone.utc)

    def test_off_by_default_persistent_reversible_and_no_side_effects(self):
        before=self.read()
        self.assertFalse(before["enabled"])
        self.model.api.captured_history.assert_not_called()
        enabled=self.write(before,True)
        self.assertEqual(self.read(),enabled)
        with self.assertRaises(Unavailable):
            self.write(before,False)
        self.assertNotIn("report",self.write(enabled,False))
        with patch.object(pulse,"analyze",side_effect=AssertionError()):
            self.assertFalse(self.read()["enabled"])
        self.assertEqual([e["kind"] for e in self.events],[pulse.PREFERENCE]*2)
        self.assertTrue(all(set(e["payload"])=={"enabled","binding"} for e in self.events))

    def test_group_unknown_account_rebinding_and_strict_boolean(self):
        for cid in ("group","missing"):
            with self.assertRaises(Unavailable):
                self.read(cid)
        with self.assertRaises(Unavailable):
            self.write(self.read(),1)
        old=self.write(self.read(),True)
        self.worker.identities["a"].account="other"
        self.assertFalse(self.read()["enabled"])
        with self.assertRaises(Unavailable):
            self.write(old,True)

    def test_all_history_and_no_free_text(self):
        for n in range(1100):
            self.row(-n-1,"incoming" if n%2 else "outgoing","FictionalName I enjoy hiking")
        data=self.write(self.read(),True)
        report=data["report"]
        self.assertEqual((report["records"],report["counts"]["them"]),(1100,550))
        self.assertEqual(report["likes"],[("Outdoors",550)])
        self.assertNotIn("FictionalName",json.dumps(data))
        self.assertNotIn("I enjoy",json.dumps(data))
        self.assertIsNone(report["score"])

    def test_known_score_and_response_median(self):
        for d in range(5):
            base=-24*(d+1)
            self.row(base,"outgoing")
            self.row(base+.25,"outgoing")
            self.row(base+.5,"incoming","haha how are you?")
            self.row(base+.75,"outgoing")
            self.row(base+1,"incoming","thank you")
        r=self.report()
        self.assertEqual(r["score"],7.5)
        self.assertEqual(r["medianSeconds"],900)
        self.assertEqual(r["metrics"][0][1:3],(10,10))
        self.assertEqual(r["metrics"][1][1:3],(0,4))
        self.assertEqual(r["activeDays"],5)
        self.assertEqual(r["counts"]["questions"],5)

    def test_automation_cannot_manufacture_engagement(self):
        for n in range(12):
            self.row(-24*n-2,"outgoing","Good morning",assisted=True)
            self.row(-24*n-1,"incoming","hello")
        r=self.report()
        self.assertEqual(r["counts"]["assisted"],12)
        self.assertEqual(r["metrics"][0][2],0)
        self.assertEqual(r["metrics"][1][2],0)
        self.assertIsNone(r["score"])

    def test_mentions_and_likes_are_different(self):
        self.row(-81,"incoming","I don't like coffee")
        self.row(-77,"incoming","Do you think I love football?")
        self.row(-73,"incoming","mujhe chai pasand hai")
        self.row(-72,"outgoing","I love pets")
        self.row(-71,"incoming","I love pets",kind="deleted")
        self.row(-70,"incoming","I love pets",kind="image")
        self.row(-69,"incoming","I love pets",kind="reaction")
        self.row(-68,"incoming","I love pets")
        self.rows["7"]["capture_reason"]="view_once_message"
        self.assertEqual(self.report()["likes"],[("Food & coffee",1)])
        self.assertEqual(self.report()["counts"]["reactions"],1)
        self.assertEqual(dict(self.report()["topics"])["Food & coffee"],2)

    def test_undated_text_not_scored_and_no_penalty_for_open_turn(self):
        self.row(0,"incoming","haha")
        self.rows["0"]["time"]=None
        self.row(-1,"outgoing")
        r=self.report()
        self.assertEqual(r["metrics"][0][2],0)
        self.assertEqual(r["counts"]["untimed"],1)
        self.assertEqual(r["cues"],[("Playfulness",1)])
        self.assertIsNone(r["medianSeconds"])

    def test_packaged_only_for_chats(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            forms.package(root)
            self.assertTrue((root/"chat_pulse.py").is_file())
            for name in ("account","queue"):
                path=root/"Controls"/name
                self.assertEqual("pulse-dialog" in (path/"index.html").read_text(),name=="account")
                self.assertEqual("/api/pulse?" in (path/"app.js").read_text(),name=="account")

    def test_private_journal_reopen_latest_edit_and_account_isolation(self):
        import sys
        root=Path(__file__).resolve().parents[1]
        base=root/"Integrations" if (root/"Integrations").is_dir() else root.parent
        source=base/"WhatsAppConversationAssistant"
        if not source.is_dir():
            self.skipTest("Optional integration is unavailable")
        sys.path.insert(0,str(source))
        self.addCleanup(sys.path.remove,str(source))
        from conversation_assistant import control_panel
        from conversation_assistant.live_archive import LiveArchive
        from conversation_assistant.types import Contact
        self.model.api=control_panel
        self.worker.clock=lambda:self.now.isoformat()
        with tempfile.TemporaryDirectory() as tmp:
            def open_archive(slot):
                contact=Contact("a","Example",{1:"+12025550101",2:"+12025550102"}[slot],"+12025550109",False)
                archive=LiveArchive(Path(tmp).resolve()/str(slot),(contact,))
                self.worker.store=archive.store
                self.worker.identities={"a":contact}
                return archive
            first=open_archive(1)
            body=dict(id="test",direction="incoming",kind="text",
                      source_time=self.now.isoformat(),timestamp_format="iso8601",
                      source_type="whatsapp_headless_bridge",text="I like hiking")
            for line in ("I like hiking","I love reading"):
                first.add_page("a",dict(address="+12025550109",label="Example",
                               messages=[dict(body,text=line)]),date_order="MDY",timezone_name="UTC")
            on=self.write(self.read(),True)
            self.assertEqual(on["report"]["records"],1)
            self.assertEqual(on["report"]["likes"],[("Books",1)])
            open_archive(2)
            self.assertFalse(self.read()["enabled"])
            open_archive(1)
            self.assertEqual(self.read(),on)
            self.write(on,False)
            open_archive(1)
            self.assertFalse(self.read()["enabled"])
