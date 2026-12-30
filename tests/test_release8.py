"""Fictional release checks for both distribution layouts."""
from datetime import datetime, timezone, timedelta
from pathlib import Path
from types import SimpleNamespace
import sys
import unittest

from macOS import learner, communication

ROOT = Path(__file__).resolve().parents[1]
RUNTIME = ROOT / "Integrations" / "WhatsAppConversationAssistant"
if not RUNTIME.is_dir():
    RUNTIME = ROOT.parent / "WhatsAppConversationAssistant"


class EightTests(unittest.TestCase):
    def test_aggregate_excludes_content_and_separates_preflight(self):
        now = datetime.now(timezone.utc)
        def event(kind, key, age=0):
            return dict(kind=kind, recorded_at=now-timedelta(days=age),
                        payload=dict(reply_to=key, reason="missing_owner_fact", text="fictional-private"))
        data = [event("live_incoming_owner_review","a"),
                event("live_generation_started","b"),
                event("live_incoming_owner_review","b"),
                event("live_incoming_owner_review","c",9)]
        worker = SimpleNamespace(clock=lambda:now, identities=["example"],
            state=lambda cid:{}, store=SimpleNamespace(events=lambda cid:data),
            _waiting_for_owner=lambda cid,state:True)
        self.assertEqual(communication.handoff_metrics(worker,SimpleNamespace(instant=lambda v:v)),
                         dict(needsOwner=1,beforeHolds=1,afterHolds=1))

    def test_fictional_scoring(self):
        packet = dict(instruction="Fictional",examples=["Unknown","Unknown"])
        result=learner.skill_batch(packet,lambda *_:"WAIT")
        self.assertEqual(result["answers"],["WAIT","WAIT"])
        self.assertNotIn("instruction",result)
        with self.assertRaises(ValueError):
            learner.skill_batch(dict(examples=["oversize"*300]))

    @unittest.skipUnless(RUNTIME.is_dir(),"Optional conversation runtime missing")
    def test_silent_handoff(self):
        sys.path.insert(0,str(RUNTIME))
        try:
            from conversation_assistant import owner_facts as facts
            from conversation_assistant.live_worker import validate_live_candidate
            from conversation_assistant.codex_provider import SCHEMA
            self.assertIn("missing_owner_fact",SCHEMA["properties"]["intent"]["enum"])
            self.assertEqual(facts.HANDOFF_VERSION,2)
            for prompt, reply in [
                ("What do you do?","I’m in [your field]"),
                ("What do you do?","I work in tech. I work at FictionalCorp."),
                ("What is your salary?","I earn 100."),
                ("Aap kahan rehte ho?","Paris"),
                ("Your favorite food?","Pizza"),
                ("Which company do you work for?","I work in tech."),
            ]:
                ctx=SimpleNamespace(history=[dict(owner_source=True,text="I work in tech."),
                    dict(direction="incoming",id="x",text=prompt)],reply_to="x")
                with self.assertRaises(facts.MissingOwnerFact):
                    facts.check_answer(reply,ctx)
            self.assertIsNone(facts.evidence([dict(owner_source=True,text="I work in tech."),
                              dict(owner_source=True,text="I left that job last month.")],"work"))
        finally:
            sys.path.pop(0)
