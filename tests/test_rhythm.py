"""End-to-end per-chat timing with a fictional account and in-memory transport."""
from copy import deepcopy
from datetime import datetime, timedelta, timezone
from pathlib import Path
from types import SimpleNamespace
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
if (ROOT/"Integrations").is_dir():
    sys.path.insert(0, str(ROOT/"Integrations/WhatsAppConversationAssistant"))
from conversation_assistant import rhythm
from conversation_assistant.identity import LiveIdentity
from conversation_assistant.live_archive import LiveArchive
from conversation_assistant.live_worker import LiveWorker
from conversation_assistant.reply_preferences import save_preferences
from conversation_assistant.types import AssistantError, Candidate, Contact, digest


class RoutineTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.folder = Path(self.temp.name).resolve()
        self.clock = datetime(2026,11,5,1,0,tzinfo=timezone.utc)
        self.person = Contact("fictional-person","Example","+12025550199","+12025550101",False)
        c = self.person
        self.identity = LiveIdentity(c.id,c.label,c.account,c.address)
        self.archive = LiveArchive(self.folder/"archive",(c,))
        self.worker = LiveWorker(self.archive,(self.identity,),self,self,enabled=True,automatic_replies=True,
                                 ready=lambda:True,clock=lambda:self.clock.isoformat(),epoch=lambda:self.clock.timestamp())
        self.worker.store.clock = self.worker.clock
        self.worker.store.enable_fixture_run()
        self.sent = []
        self.rows = []
        self.prompts = []
        self.answer = "Good morning! Hope that pottery wheel behaves today."
        self.message("a","incoming","Pottery class was fun")
        self.message("b","outgoing","That sounds great")
        self.worker.tick()
        self.rule = dict(morning=True,night=True,idle=True,wake="07:00",sleep="23:00",zone="UTC")
        self.update()
        self.hook = lambda:None
        self.continuity = True

    date_order = "MDY"
    timezone_name = "UTC"
    def message(self,mid,direction,text):
        self.rows.append(dict(id=mid,direction=direction,text=text,kind="text",
                              source_time=self.clock.isoformat(),timestamp=self.clock.isoformat(),
                              source_type="whatsapp_headless_bridge",timestamp_format="iso8601"))
    def update(self,**changes):
        self.rule.update(changes)
        revision=self.worker.state(self.person.id)["preferences"]["revision"]
        save_preferences(self.worker,dict(contact_id=self.person.id,revision=revision,daily_limit=25,
                                         delay_seconds=0,learn_style=True,rhythm=self.rule))
    def capture(self,identity,archive_only=False,force_verify=False):
        return dict(label=identity.label,address=identity.address,messages=deepcopy(self.rows),
                    fingerprint=digest(self.rows),capture_continuity=dict(
                        version=1,verified=getattr(self,"continuity",True),generation="a"*64,
                        since=self.rows[0]["timestamp"],observed_at=self.clock.isoformat()))
    def propose(self,context):
        self.prompts.append(context)
        self.hook()
        return Candidate(context.contact_id,context.account,context.fingerprint,context.reply_to,self.answer,"reply")
    def send_once(self,identity,**kwargs):
        if digest(self.rows)!=kwargs["expected_fingerprint"] or not kwargs["durable_claim"](
                kwargs["nonce"],digest(kwargs["body"]),kwargs["expected_fingerprint"]):
            raise AssistantError("changed")
        self.sent.append(kwargs["checkin"]["target"])
        mid="fake"+str(len(self.sent))
        self.message(mid,"outgoing",kwargs["body"])
        return dict(status="sent",nonce=kwargs["nonce"],body_hash=digest(kwargs["body"]),
                    message_id=mid,contact_id=identity.contact_id,source_time=self.clock.isoformat())
    def at(self,hour,minute=0):
        self.clock=self.clock.replace(hour=hour,minute=minute)
        return self.worker.tick()["contacts"][self.person.id]

    def test_day_and_night(self):
        self.at(6,59)
        self.assertEqual(self.sent,[])
        result=self.at(7,3)
        self.assertEqual(self.sent,["routine:morning:2026-11-05"],result)
        self.at(7,8)
        self.at(16)
        self.assertEqual(len(self.sent),1)
        self.answer="Good night, sleep well!"
        result=self.at(22,46)
        self.assertEqual(self.sent[-1],"routine:night:2026-11-05",result)
        self.at(22,59)
        self.at(23,3)
        self.assertEqual(len(self.sent),2)
    def test_idle_resets_after_manual_or_reaction_and_never_repeats(self):
        self.clock=self.clock.replace(hour=8)
        self.message("manual","outgoing","How did that vase turn out?")
        self.answer="Was the glazing the fun part?"
        self.at(13,59)
        self.assertFalse(self.sent)
        result=self.at(14)
        self.assertEqual(len(self.sent),1,result)
        self.assertIn("six quiet hours",self.prompts[-1].instructions)
        self.assertTrue(self.sent[0].startswith("routine:idle:"))
        self.at(21)
        self.assertEqual(len(self.sent),1)
    def test_response_while_writing_or_contact_limit_prevents_delivery(self):
        self.hook=lambda:self.message("new","incoming","One more thing")
        self.at(7)
        self.assertFalse(self.sent)
        self.assertEqual(len(self.prompts),1)

    def test_reaction_delays_idle(self):
        self.clock=self.clock.replace(hour=9)
        self.message("reaction","incoming","🙂")
        self.rows[-1].update(kind="reaction",meta=dict(reaction_target="b",reaction_at_ms=int(self.clock.timestamp()*1000)))
        self.answer="Was it the blue glaze this time?"
        self.at(14,59)
        self.assertFalse(self.sent)
        result=self.at(15)
        self.assertEqual(len(self.sent),1,result)

    def test_disabled_first_save_and_stale_revision(self):
        with self.assertRaises(AssistantError):
            save_preferences(self.worker,dict(contact_id=self.person.id,revision=0,daily_limit=10,
                                             delay_seconds=0,learn_style=True,rhythm=self.rule))
        self.assertNotIn("rhythm", rhythm.settings(self.worker,self.person.id,{},{}))

    def test_duplicate_or_bland_output_stays_silent(self):
        self.answer="That sounds great!"
        self.at(7)
        self.at(7,9)
        self.assertEqual(len(self.prompts),1)
        self.assertFalse(self.sent)
        self.assertFalse(self.worker.state(self.person.id)["hold"])
    def test_revision_changed_during_generation(self):
        self.hook=lambda:self.update(morning=False)
        self.at(7)
        self.assertEqual(len(self.prompts),1)
        self.assertFalse(self.sent)
    def test_quiet_disable_and_old_timer(self):
        self.update(morning=False,night=False,idle=False)
        self.worker.checkins={"contact_ids":[self.person.id]}
        self.at(7)
        self.at(15)
        self.assertFalse(self.prompts)
    def test_sleep_wrap_and_dst(self):
        self.update(wake="17:30",sleep="00:05")
        self.assertEqual(rhythm.slot(self.rule,self.clock.replace(hour=23,minute=55),self.clock,"a"),("night","2026-11-06"))
        self.assertIsNone(rhythm.slot(self.rule,self.clock.replace(hour=11),self.clock,"a"))
        self.update(wake="01:15",sleep="18:00",zone="America/New_York")
        first=datetime(2026,11,1,5,20,tzinfo=timezone.utc)
        for when in (first,first+timedelta(hours=1)):
            self.assertEqual(rhythm.slot(self.rule,when,first,"a"),("morning","2026-11-01"))
    def test_legacy_and_invalid_saves(self):
        for change in (dict(sleep="07:00"),dict(wake="25:00"),dict(zone="../bad"),dict(idle=1)):
            with self.assertRaises(AssistantError):
                rhythm.settings(self.worker,self.person.id,{"rhythm":dict(self.rule,**change)}, {})
        self.assertEqual(rhythm.settings(self.worker,self.person.id,{},{}),{})
    def test_hold_continuity_and_queue(self):
        self.continuity=False
        self.at(7)
        self.continuity=True
        with patch.object(rhythm,"queued",return_value=True):
            self.at(7,5)
        self.worker.store.append(self.person.id,"live_contact_pause",{"paused":True})
        self.at(7,9)
        self.assertFalse(self.prompts)
    def test_routine_transport_binds_exact_message(self):
        import hashlib
        self.clock=self.clock.replace(hour=7)
        snap=self.capture(self.identity)
        state=self.worker.state(self.person.id)
        req=rhythm.plan(self.worker,self.identity,snap,state,True,True,greetings=True)
        def call(path,data):
            self.assertEqual(path,"/v1/send")
            self.assertEqual(data["purpose"],"routine")
            body="\n".join(str(data[k]) for k in ("purpose","contact_id","nonce","context_token","reply_to","body_hash","expires_at_ms","capture_generation","routine_window"))
            file=self.folder/("routine-"+data["nonce"])
            self.assertEqual(file.read_text(),hashlib.sha256(body.encode()).hexdigest())
            return dict(data,status="sent",evidence="server_acknowledged",kind="text",message_id="stub",source_time=self.clock.isoformat())
        self.client=SimpleNamespace(token_file=self.folder/"test",call=call)
        transport=SimpleNamespace(clock=self.worker.epoch,client=self.client)
        rhythm.deliver(transport,self.identity,snap,req.options["checkin"],"Good morning","a"*32,self.worker.epoch()+10,lambda *args:True)
        self.assertFalse(list(self.folder.glob("routine-*")))

    def test_queue_matches_account_contact_and_time(self):
        import sqlite3
        db=self.folder/"WhatsAppScheduler/.runtime/queue.sqlite3"
        db.parent.mkdir(parents=True)
        con=sqlite3.connect(db)
        self.addCleanup(con.close)
        con.executescript("""
          CREATE TABLE contacts (id TEXT, phone TEXT);
          CREATE TABLE messages (account TEXT,contact_id TEXT,state TEXT,due REAL,updated REAL);
        """)
        con.execute("INSERT INTO contacts VALUES ('example',?)",(self.identity.address,))
        con.execute("INSERT INTO messages VALUES (?, 'example','armed',?,0)",
                    (self.identity.account,self.clock.timestamp()+1800))
        con.commit()
        with patch.object(rhythm,"SOURCE",self.folder/"assistant"):
            self.assertTrue(rhythm.queued(self.identity,self.clock))
            self.assertFalse(rhythm.queued(self.identity,self.clock+timedelta(hours=2)))
            con.execute("UPDATE messages SET account='other'")
            con.commit()
            self.assertFalse(rhythm.queued(self.identity,self.clock))

    def test_first_idle_timer_starts_at_opt_in(self):
        self.clock=self.clock.replace(hour=9)
        self.update(morning=False)
        self.answer="What colour did the glaze turn out?"
        self.at(14,59)
        self.assertFalse(self.prompts)
        self.at(15)
        self.assertEqual(len(self.sent),1)

    def unanswered(self,reason):
        self.clock=self.clock.replace(hour=1,minute=10)
        self.message("pending","incoming","Which team do you work for?")
        self.worker.store.append(self.person.id,"live_incoming_owner_review",
                                 {"reply_to":"pending","reason":reason})

    def test_pending_fact_does_not_block_or_get_answered_by_wish(self):
        self.unanswered("missing_owner_fact")
        self.at(6,57)
        result=self.at(7,1)
        self.assertEqual(self.sent,["routine:morning:2026-11-05"],result)
        self.assertTrue(rhythm.greeting("morning",self.rows[-1]["text"]))
        self.assertFalse(self.prompts)
        self.assertEqual(self.at(7,8)["reason"],"missing_owner_fact")
        self.assertEqual(self.at(16)["status"],"needs_owner")
        self.at(22,54)
        self.assertEqual(len(self.sent),2)
        self.assertFalse(self.prompts)
        self.assertEqual(self.at(22,59)["reason"],"missing_owner_fact")
        self.assertEqual(self.worker.state(self.person.id)["fact_wait"],"pending")
        history=rhythm.history(self.worker.store.events(self.person.id))
        self.assertEqual(history["morning"]["status"],"sent")
        self.assertEqual(history["night"]["status"],"sent")

    def test_review_survives_both_greetings(self):
        self.unanswered("sensitive_owner_review")
        self.at(7)
        self.assertEqual(self.at(8)["reason"],"sensitive_owner_review")
        self.at(22,46)
        self.assertEqual(self.at(22,51)["reason"],"sensitive_owner_review")
        self.assertEqual(len(self.sent),2)
        self.assertFalse(self.prompts)

    def test_reaction_only_answer_not_an_unanswered_nudge(self):
        self.unanswered("owner_reaction_already_acknowledged")
        self.message("ack","outgoing","👍")
        self.rows[-1].update(kind="reaction",meta=dict(reaction_target="pending",reaction_at_ms=int(self.clock.timestamp()*1000)))
        self.at(7,1)
        self.at(7,9)
        self.at(15)
        self.assertEqual(self.sent,["routine:morning:2026-11-05"])
        self.assertFalse(self.prompts)

    def test_queued_and_manual_greetings_have_priority(self):
        with patch.object(rhythm,"queued",return_value=True):
            self.at(7)
            self.at(7,1)
        events=self.worker.store.events(self.person.id)
        self.assertEqual(rhythm.history(events)["morning"]["status"],"scheduled_message_nearby")
        self.assertEqual(sum(e["kind"]=="live_greeting_status" for e in events),1)
        self.message("own","outgoing","Good morning!")
        self.at(7,10)
        self.assertFalse(self.sent)
        self.assertEqual(rhythm.history(self.worker.store.events(self.person.id))["morning"]["status"],"greeting_already_present")

    def test_explicit_optout_or_hold_always_wins(self):
        self.message("stop","incoming","please do not message me")
        self.at(7)
        self.at(22,55)
        self.assertEqual(self.worker.state(self.person.id)["hold"],"opt_out")
        self.assertFalse(self.sent)

    def test_no_greeting_when_contact_quota_exhausted(self):
        self.at(7,2)
        state=self.worker.state(self.person.id)
        save_preferences(self.worker,dict(contact_id=self.person.id,revision=state["preferences"]["revision"],
                                         daily_limit=1,delay_seconds=0,learn_style=True,rhythm=self.rule))
        self.at(22,50)
        self.assertEqual(len(self.sent),1)
        self.assertEqual(rhythm.history(self.worker.store.events(self.person.id))["night"]["status"],"contact_daily_send_limit_reached")

    def test_new_unhandled_text_runs_normal_reply_before_greeting(self):
        self.clock=self.clock.replace(hour=6,minute=52)
        self.message("new","incoming","hello again")
        state=self.worker.state(self.person.id)
        self.clock=self.clock.replace(hour=7,minute=1)
        result=rhythm.plan(self.worker,self.identity,self.capture(self.identity),state,True,True,greetings=True)
        self.assertIsInstance(result,dict)
        self.assertEqual(self.worker._greeting_slot[1],"reply_first")
