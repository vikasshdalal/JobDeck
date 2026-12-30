from unittest import TestCase
from macOS import communication, learner
from datetime import datetime, timezone
from types import SimpleNamespace


class StrategyTests(TestCase):
    def test_weights_exclude_test_labels(self):
        prefix = [[i % 4, 1, i % 2, 0, 2, 1, 0, 0, i % 2] for i in range(80)]
        a, b = [
            learner.train(prefix + [[1, 1, 1, 0, 2, 1, 0, 0, n]] * 20) for n in [0, 1]
        ]
        self.assertEqual((a["weights"], a["cutoff"]), (b["weights"], b["cutoff"]))
        self.assertAlmostEqual(sum(a["weights"]), 100, delta=0.21)
        self.assertEqual(a["tested"], 20)
        self.assertEqual(a["tuned"], 20)
        self.assertIsNotNone(a["cutoff"])
        self.assertNotEqual(a["coefficients"], b["coefficients"])
        for result in learner.compare([a, b]):
            self.assertEqual(result["total"], 40)
            self.assertEqual(result["classes"][1]["actual"], 20)
            self.assertEqual(sum(c["predicted"] for c in result["classes"]), 40)
            self.assertTrue(0 <= result["macro"] <= 100)
            self.assertTrue(0 <= result["brier"] <= 2)

    def test_rare_outcomes_and_coverage(self):
        zero = learner.train([])
        self.assertIsNone(learner.compare([zero])[0]["balanced"])
        model = learner.train(
            [[0, 0, 1, 1, 0]] * 79 + [[0, 0, 1, 1, 1]] + [[0, 0, 1, 1, 1]] * 20
        )
        self.assertIsNone(model["cutoff"])
        scores = learner.compare([model])
        self.assertEqual(len(scores), 6)
        self.assertEqual(scores[0]["misses"], 20)
        self.assertEqual(scores[0]["risky"], 20)
        self.assertEqual(scores[0]["classes"][1]["recall"], 0)
        self.assertIsNone(scores[0]["classes"][1]["precision"])
        self.assertEqual(scores[-1]["accuracy"], scores[-2]["accuracy"])

    def test_features_reject_text(self):
        for value in ["words", -1, True, 37]:
            with self.assertRaises(ValueError):
                learner.train([[0, 0, 0, 0, 0, 0, value, 0, 0]])
        events = [
            dict(
                kind=k,
                recorded_at="2026-12-30T00:00:00+00:00",
                payload={"reply_to": "private", "text": "never learn me"},
            )
            for k in (
                "live_generation_started",
                "live_incoming_owner_review",
                "live_generation_started",
                "live_send_verified",
            )
        ]
        worker = SimpleNamespace(
            identities=["private"],
            zone=timezone.utc,
            store=SimpleNamespace(events=lambda _: events),
        )
        data = communication.patterns(
            worker, SimpleNamespace(instant=datetime.fromisoformat), True
        )
        self.assertEqual(
            data["samples"], [[0, 0, 6, 0, 2, 4, 0, 0, 1], [0, 0, 1, 0, 2, 0, 1, 0, 0]]
        )

    def test_projection_delta_follows_the_persisted_model(self):
        from pathlib import Path
        from tempfile import TemporaryDirectory

        with TemporaryDirectory() as folder:
            root = Path(folder).resolve()
            rows = [[i % 4, 0, 0, 1, i % 5] for i in range(40)]
            packet = {"samples": rows}
            learner.update("/train", dict(slot=1, **packet), root)
            account = learner.update("/status", {}, root)["accounts"][0]
            known = account["inputDigest"]
            self.assertEqual(communication.pattern_delta(packet, known), {"unchanged": True})
            self.assertEqual(communication.pattern_delta(packet, None), packet)
            rows.reverse()
            self.assertIs(communication.pattern_delta(packet, known), packet)
            rows.reverse()
            rows[0][-1] = 2
            self.assertIs(communication.pattern_delta(packet, known), packet)
            self.assertEqual(learner.update("/reset", {}, root)["accounts"], [])

    def test_calendar_schedule_is_distinct_from_commands(self):
        self.assertEqual(learner.classify("What is on my schedule tomorrow?"), "calendar")
        self.assertEqual(learner.classify("Show my agenda for today"), "calendar")
        self.assertEqual(learner.classify("Delete my schedule"), "unsupported")

    def test_commands_are_out_of_scope(self):
        for prompt in [
            "Please send this now",
            "turn off reminders",
            "Enable both services",
            "remove an app",
        ]:
            self.assertEqual(learner.classify(prompt), "unsupported")
        self.assertEqual(learner.classify("Which jobs failed yesterday?"), "recent")
        self.assertEqual(learner.classify("What changed this morning?"), "timeline")
        self.assertEqual(
            learner.classify("How fast is the Mac downloading data?"), "network"
        )
        self.assertEqual(
            learner.classify("Could you forward these replies?"), "unsupported"
        )
        run = learner.benchmark(lambda prompt: "unsupported")
        self.assertEqual((run["tested"], run["correct"], run["rejected"]), (24, 4, 4))

    def test_daily_routes_and_private_feedback(self):
        from tempfile import TemporaryDirectory
        from pathlib import Path

        with TemporaryDirectory() as folder:
            root = Path(folder).resolve()
            for prompt, topic in [
                ("How much memory do I have?", "performance"),
                ("How many unread emails?", "mail"),
                ("How many meetings today?", "calendar"),
                ("Any reminders due?", "reminders"),
                ("My day", "day"),
            ]:
                self.assertEqual(learner.classify(prompt), topic)
                learner.update("/rate", dict(intent=topic, helpful=True), root)
                self.assertNotIn(prompt, (root / "policy.json").read_text())
            with self.assertRaises(ValueError):
                learner.update(
                    "/rate", dict(intent="private question", helpful=True), root
                )
