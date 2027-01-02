"""Contact-scoped live worker with durable attempts. Off unless configured.

Model output never controls tools. Only a deterministic transport may dispatch
an authorized ordinary reply after fresh identity/context/input checks.
"""

from contextlib import contextmanager
from dataclasses import dataclass, replace
from datetime import timedelta
import fcntl
from . import local_vision, owner_facts
import re
import secrets
from zoneinfo import ZoneInfo

from . import rhythm
from . import assistant_intro, checkins, away, voice_profiles, sassy
from .reply_preferences import preferences, expectation_style, expectation_review, EXPECTATION_RULES
from .style_learning import manual_style, VOICE_INSTRUCTIONS
from .live_archive import LiveArchive
from .headless_transport import GuardedHeadlessTransport, reply_visual, VISUAL_KINDS
from .policy import (
    AuthorshipReview,
    INSTRUCTIONS,
    SkipAuthorshipQuestion,
    VisualReview,
    triage,
    validate_candidate,
    validate_reaction_context,
)
from .store import open_private
from .types import (
    AssistantError,
    Candidate,
    Context,
    canonical,
    digest,
    instant,
    utcnow,
    is_group_address,
)


@contextmanager
def ui_lease(root, *, name="ui-worker.lock"):
    fd = open_private(root / name, write=True, create=True)
    try:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise AssistantError("another_capture_or_worker_is_running") from None
        yield
    finally:
        __import__("os").close(fd)


@dataclass
class GenerationRequest:
    identity: object
    snapshot: dict
    state: dict
    target: dict
    options: dict
    checkin_detail: dict | None = None


def private_context_text(value):
    """Minimize sensitive body content before an approved OpenAI request."""
    if triage(value) == "sensitive_owner_review":
        return "[Sensitive personal context omitted. Do not infer its details.]"
    value = re.sub(
        r"\+?\d[\d ()-]{7,}\d",
        lambda m: (
            "[private contact detail omitted]"
            if len(re.sub(r"\D", "", m.group())) >= 10
            else m.group()
        ),
        value,
    )
    value = re.sub(
        r"\b[\w.+-]+@[\w.-]+\.[A-Za-z]{2,}\b", "[private email omitted]", value
    )
    value = re.sub(
        r"\b\d{1,6}\s+[A-Za-z][\w .\'-]{1,45}\s(?:street|st|road|rd|avenue|ave|drive|dr|boulevard|blvd|lane|ln|court|ct)\b(?:\s+(?:north|south|east|west))?",
        "[precise address omitted]",
        value,
        flags=re.I,
    )
    return value


def validate_live_candidate(candidate, context):
    validate_candidate(
        replace(candidate, intent="reply")
        if candidate.intent == "invite"
        else candidate,
        context,
    )
    owner_facts.check_answer(candidate.text, context)
    if candidate.intent == "invite":
        if context.memory.get("assistant_mode"):
            raise AssistantError("assistant_cannot_issue_personal_invitation")
        value = candidate.text.lower()
        enough_context = (
            sum(m["direction"] == "incoming" for m in context.history) >= 2
            and sum(m["direction"] == "outgoing" for m in context.history) >= 2
        )
        if not getattr(context, "memory", {}).get("allow_exploratory_invitations"):
            raise AssistantError("invitation_needs_owner_review")
        if not enough_context or re.search(
            r"\d|\b(this|next|today|tomorrow|tonight|book|reserve|confirmed|free|monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b",
            value,
        ):
            raise AssistantError("specific_invitation_or_commitment_needs_owner")


class LiveWorker:
    def __init__(
        self,
        archive: LiveArchive,
        identities,
        transport,
        provider,
        *,
        enabled=False,
        automatic_replies=False,
        ready=lambda: False,
        clock=utcnow,
        epoch=None,
        per_contact_daily_limit=30,
        daily_total_limit=120,
        limits_timezone="Etc/UTC",
        checkin_policy=None,
        observation_gap_seconds=900,
        checkin_ready=lambda: True,
        reactions_activated_at=None,
        visual_replies_since=None,
        away_notice_only=False,
    ):
        self.archive, self.store = archive, archive.store
        self.identities = {i.contact_id: i for i in identities}
        if set(self.identities) != set(self.store.contacts):
            raise AssistantError("worker_allowlist_mismatch")
        self.transport, self.provider = transport, provider
        self.enabled, self.automatic = enabled, automatic_replies
        self.away_notice_only = away_notice_only
        self.ready, self.clock = ready, clock
        self.epoch = epoch or (lambda: instant(self.clock()).timestamp())
        self.contact_limit, self.total_limit = (
            per_contact_daily_limit,
            daily_total_limit,
        )
        self.zone = ZoneInfo(limits_timezone)
        self.checkins = checkins.validate_policy(checkin_policy, self.identities)
        self.observation_gap_seconds = max(900, observation_gap_seconds)
        self.checkin_ready = checkin_ready
        self.reactions_activated_at = reactions_activated_at
        self.visual_replies_since = (
            instant(visual_replies_since) if visual_replies_since else None
        )
        self.voice_profile_root = self.store.root
        self._audit_signatures = {}
        if reactions_activated_at:
            instant(reactions_activated_at)

    def state(self, contact_id):
        result = {
            "baseline_at": None,
            "resume_after": None,
            "baseline_ids": set(),
            "processed": set(),
            "reserved": set(),
            "hold": None,
            "paused": False,
            "contact_pause_revision": 0,
            "generations": [],
            "sends": [],
            "failure_until": None,
            "checkin_observation": None,
            "checkin_last_hourly_slot": None,
        }
        events = self.store.events(contact_id)
        result["preferences"] = preferences(events, self.contact_limit)
        result["send_attempts"] = [
            event for event in events if event["kind"] == "live_send_reserved"
        ]
        result["authorship_review_target"] = None
        result["fact_wait"] = None
        result["recovered_block"] = 0
        baselines = {}
        for event in events:
            kind, p = event["kind"], event["payload"]
            if kind == "live_greeting_status":
                result["last_greeting"] = p
            if kind == "live_incoming_owner_review":
                result["last_owner_review"] = p
            if kind == "archive_baseline_chunk":
                key, index, ids = p.get("baseline_id"), p.get("index"), p.get("ids")
                if (
                    not isinstance(key, str)
                    or not re.fullmatch(r"[a-f0-9]{32}", key)
                    or type(index) is not int
                    or not 0 <= index < 5000
                    or not isinstance(ids, list)
                    or not 1 <= len(ids) <= 5000
                    or any(
                        not isinstance(mid, str) or not 1 <= len(mid) <= 200
                        for mid in ids
                    )
                ):
                    raise AssistantError("invalid_baseline_chunks")
                parts = baselines.setdefault(key, {})
                if index in parts:
                    raise AssistantError("invalid_baseline_chunks")
                parts[index] = ids
            elif (
                kind == "archive_capture_status" and p["status"] == "baseline_captured"
            ):
                ids = p["details"]["latest_visible_ids"]
                manifest = p["details"].get("baseline_manifest")
                if manifest is not None:
                    if (
                        not isinstance(manifest, dict)
                        or type(manifest.get("chunks")) is not int
                        or not isinstance(manifest.get("id"), str)
                        or not re.fullmatch(r"[a-f0-9]{32}", manifest["id"])
                        or not 1 <= manifest["chunks"] <= 5000
                        or type(manifest.get("count")) is not int
                        or not 1 <= manifest["count"] <= 5000
                        or ids != []
                    ):
                        raise AssistantError("invalid_baseline_chunks")
                    parts = baselines.get(manifest.get("id"), {})
                    if set(parts) != set(range(manifest["chunks"])):
                        raise AssistantError("invalid_baseline_chunks")
                    ids = [
                        mid
                        for index in range(manifest["chunks"])
                        for mid in parts[index]
                    ]
                    if (
                        len(ids) != manifest["count"]
                        or len(set(ids)) != len(ids)
                        or digest(ids) != manifest.get("sha256")
                    ):
                        raise AssistantError("invalid_baseline_chunks")
                result["baseline_at"] = p["details"]["captured_at"]
                result["baseline_ids"] = set(ids)
                baselines.clear()
            elif kind == "live_capture_recovered":
                result["recovered_block"] = p["blocked_sequence"]
                if not result["resume_after"] or instant(p["resume_after"]) > instant(
                    result["resume_after"]
                ):
                    result["resume_after"] = p["resume_after"]
            elif kind == "live_contact_pause":
                if (
                    not p["paused"]
                    and p.get("resume_after")
                    and (
                        not result["resume_after"]
                        or instant(p["resume_after"]) > instant(result["resume_after"])
                    )
                ):
                    result["resume_after"] = p["resume_after"]
                result["paused"] = p["paused"]
                result["checkin_observation"] = None
                result["contact_pause_revision"] = event["sequence"]
            elif kind == "live_checkin_observed":
                result["checkin_observation"] = p
                if p.get("eligibility_slot"):
                    result["checkin_last_hourly_slot"] = p["eligibility_slot"]
            elif kind == "live_contact_hold" and p["reason"] != "space_requested":
                # Ignore retired keyword holds without clearing other holds or pauses.
                result["hold"] = p["reason"]
            elif kind == "live_generation_started":
                result["generations"].append(event)
            elif kind == "live_incoming_owner_review":
                result["processed"].add(p["reply_to"])
                if p.get("reason") == "missing_owner_fact":
                    result["fact_wait"] = p.get("wait_for") or p["reply_to"]
                if p.get("reason") == "contact_requested_personal_reply":
                    result["authorship_review_target"] = p["reply_to"]
            elif kind in {"live_authorship_question_skipped", "live_away_skipped"}:
                result["processed"].add(p["reply_to"])
            elif kind == "live_send_reserved":
                result["reserved"].add(p["nonce"])
            elif kind == "live_send_verified":
                # Also protect a conversation whose last automated reply used an old template.
                if p.get("message_id") and owner_facts.prior_template(p.get("text")):
                    result["fact_wait"] = p["message_id"]
                result["reserved"].discard(p["nonce"])
                result["processed"].add(p["reply_to"])
                result["sends"].append(event)
            elif (
                kind == "live_send_reconciled"
                and p.get("outcome") == "not_clicked_owner_replied"
            ):
                result["reserved"].discard(p["nonce"])
                result["processed"].add(p["reply_to"])
            elif kind == "live_send_not_started":
                result["reserved"].discard(p["nonce"])
            elif kind == "live_generation_backoff":
                result["failure_until"] = p["until"]
                result["failure_target"] = p.get("reply_to")
        return result

    def _waiting_for_owner(self, cid, state):
        anchor = state.get("fact_wait")
        if not anchor:
            return False
        sources = owner_facts.sources(self.store.events(cid))
        after = False
        for row in self.archive.ordered(cid):
            if row["source_message_id"] == anchor:
                after = True
            elif after and row.get("message_timestamp"):
                if owner_facts.manual(row, *sources):
                    return False
                if (
                    row.get("direction") == "outgoing"
                    and row.get("kind") == "audio"
                    and row.get("source") == "whatsapp_headless_bridge"
                    and row["source_message_id"] not in sources[0]
                ):
                    return False
        return True

    def _owner_needed(self, cid, target, *, checkin=None, rehearsal=False):
        if not rehearsal:
            anchor = checkin["last_message_id"] if checkin else target["id"]
            self.store.append(
                cid,
                "live_incoming_owner_review",
                {
                    "reason": "missing_owner_fact",
                    "reply_to": target["id"],
                    "wait_for": anchor,
                },
            )
        return {"status": "needs_owner", "reason": "missing_owner_fact"}

    def context(
        self,
        identity,
        target,
        *,
        draft_at_message=False,
        assistant_mode=None,
        turn_ids=(),
        visual_ids=(),
    ):
        if assistant_mode is None:
            assistant_mode = assistant_intro.load(self.voice_profile_root)[
                "assistant_mode"
            ]
        records = self.archive.latest(identity.contact_id)
        ordered = self.archive.ordered(identity.contact_id)
        if draft_at_message:
            index = next(
                (
                    i
                    for i, row in enumerate(ordered)
                    if row["source_message_id"] == target["id"]
                ),
                None,
            )
            if index is None:
                raise AssistantError("unknown_source_message")
            ordered = ordered[: index + 1]
            records = {row["source_message_id"]: row for row in ordered}
        history = []
        reaction_latest = {}
        for item in ordered:
            if item["kind"] == "reaction":
                key = (
                    item["direction"],
                    item.get("speaker"),
                    item.get("reaction_target", ""),
                )
                rank = (
                    item.get("reaction_at_ms")
                    or int(
                        instant(
                            item["message_timestamp"] or item["observed_at"]
                        ).timestamp()
                        * 1000
                    ),
                    item["source_message_id"],
                )
                if key not in reaction_latest or rank > reaction_latest[key][0]:
                    reaction_latest[key] = (rank, item["source_message_id"])
        for item in ordered:
            if self.archive.placeholder(item) or item["direction"] == "system":
                continue
            if item["kind"] == "reaction":
                key = (
                    item["direction"],
                    item.get("speaker"),
                    item.get("reaction_target", ""),
                )
                if reaction_latest[key][1] != item["source_message_id"]:
                    continue
                referenced = records.get(item.get("reaction_target"))
                description = (
                    (
                        "an earlier "
                        + referenced["direction"]
                        + " message: "
                        + private_context_text(referenced["text"])
                    )
                    if referenced and referenced["kind"] == "text"
                    else "an unavailable earlier message; do not infer its content"
                )
                body = (
                    ("[Reacted " + item["text"] + " to " + description + "]")
                    if item["text"]
                    else ("[Removed a reaction to " + description + "]")
                )
            elif item["source_message_id"] in visual_ids:
                body = "[" + item["kind"] + " for local analysis only]"
                if item["text"]:
                    body += " [Caption: " + private_context_text(item["text"]) + "]"
            elif item["kind"] == "text" and item["direction"] in {
                "incoming",
                "outgoing",
            }:
                body = item["text"]
                if item.get("quoted_text"):
                    body += "\n[Quoted earlier context: " + item["quoted_text"] + "]"
                body = private_context_text(body)
            else:
                body = (
                    "[Earlier "
                    + item["kind"]
                    + " content unavailable; do not pretend to have read or heard it.]"
                )
                if (
                    item["kind"]
                    in {"image", "video", "gif", "sticker", "audio", "document"}
                    and item["text"]
                ):
                    body += (
                        " [Sender-provided caption only: "
                        + private_context_text(item["text"])
                        + "]"
                    )
            if item.get("speaker"):
                body = item["speaker"] + ": " + body
            history.append(
                {
                    "id": item["source_message_id"],
                    "direction": item["direction"],
                    "text": body,
                    "timestamp": item["message_timestamp"] or item["observed_at"],
                    "kind": item["kind"],
                }
            )
            if item["source_message_id"] in turn_ids:
                history[-1]["current_turn"] = True
        # Retain the longest recent suffix that fits. Large archives must still be usable.
        available = 180000 - 2
        for index in range(len(history) - 1, -1, -1):
            available -= len(canonical(history[index])) + 1
            if available < 0:
                history = history[index + 1 :]
                break
        if not history:
            raise AssistantError("no_usable_conversation_context")
        memory = self.store.state(identity.contact_id)["memory"].copy()
        memory["facts"] = [
            {**f, "text": private_context_text(f["text"])}
            for f in memory.get("facts", [])
        ]
        if draft_at_message:
            memory["style"] = {}
            visible = {row["id"] for row in history}
            memory["facts"] = [
                fact
                for fact in memory["facts"]
                if fact.get("source_ids") and set(fact["source_ids"]) <= visible
            ]
        events = self.store.events(identity.contact_id)
        sources = owner_facts.sources(events)
        for message in history:
            if owner_facts.manual(
                records[message["id"]], *sources
            ) and owner_facts.current(records[message["id"]], self.clock()):
                message["owner_source"] = True
        profile = preferences(events, self.contact_limit)
        learn_style = profile["learn_style"] and not assistant_mode
        if assistant_mode:
            memory["assistant_mode"] = True
        if learn_style:
            learned = manual_style(
                ordered,
                events,
                now=self.clock(),
                clean=private_context_text,
                detailed=profile["manual_voice"],
            )
            memory["style"] = {**memory.get("style", {}), **learned}
            if not profile["manual_voice"]:
                memory["style"].pop("manual_writing_profile", None)
        elif "style" in memory:
            memory["style"] = {}
        personal_voice = (
            None
            if assistant_mode
            else voice_profiles.selected(self, profile["voice_profile_id"])
        )
        if personal_voice:
            memory["style"] = {
                **memory.get("style", {}),
                "personal_voice_profile": {
                    "name": personal_voice["name"],
                    "guidance": private_context_text(personal_voice["guidance"]),
                    "examples": [
                        private_context_text(text)
                        for text in personal_voice["examples"]
                    ],
                },
            }
            if personal_voice["writing_profile"]:
                memory["style"]["manual_writing_profile"] = personal_voice[
                    "writing_profile"
                ]
        if assistant_mode:
            instructions = assistant_intro.ROLE_INSTRUCTIONS
        else:
            instructions = INSTRUCTIONS
            if getattr(self.provider, "allow_exploratory_invitations", False):
                memory["allow_exploratory_invitations"] = True
                instructions += "\nThe owner permits tentative invitations with no dates or commitments if the other person has expressed interest. Use the invite intent."
        instructions += "\nReaction records are context only, not new requests to answer. Never react to a reaction or infer romantic consent from an emoji. When several reactions refer to the same message, only the latest recorded state is shown.\n"
        if is_group_address(identity.address):
            instructions += "\nThis is a group conversation. Each Member label identifies a different participant. Reply to the latest incoming turn in the group context. Avoid one-to-one courtship or invitations based on another member’s words. Keep private conversations and individual facts out of group replies.\n"
        if not self.reactions_activated_at:
            instructions += "Outgoing reactions are disabled in this worker.\n"
        instructions += "\nAll outgoing messages are part of the owner’s side of this conversation, including manual phone replies. Continue from the latest turn and honor the owner’s latest correction, subject to safety and consent. Never answer or duplicate an outgoing message as though it came from the recipient.\n"
        instructions += (
            "\nPast availability statements are historical, not current free time. Never make up plans or commitments. Current UTC clock: "
            + self.clock()
        )
        if learn_style:
            instructions += "\nUse the recent outgoing examples only for tone, length, spelling and rhythm. Reply to the incoming turn in fresh words. Do not recycle an earlier reply, narrate the exchange or bring back an old topic without a cue.\n"
            if profile["manual_voice"] and not personal_voice:
                instructions += VOICE_INSTRUCTIONS
        if personal_voice:
            instructions += VOICE_INSTRUCTIONS + voice_profiles.INSTRUCTIONS
        if not assistant_mode and (profile["tones"] or profile["tone_note"]):
            memory["style"] = {
                **memory.get("style", {}),
                "owner_selected_tones": profile["tones"],
                "owner_style_note": private_context_text(profile["tone_note"]),
            }
            instructions += "\nFollow the owner-selected tone for this contact over general style defaults. Intensities run from 1 (subtle) to 3 (strong). Keep the response grounded in the message; a tone choice is never permission to invent facts or assume interest.\n"
        guidance = expectation_style(profile, identity.address, private_context_text,
                                     assistant_mode=assistant_mode)
        if guidance:
            memory["style"] = {**memory.get("style", {}), "contact_expectations": guidance}
            instructions += EXPECTATION_RULES
        if turn_ids:
            instructions += """
Reply once to the incoming messages marked current_turn, in order. Read a burst as
one thought, including corrections, captions, emoji and the messages before a final
smiley. Address the question or point, not just the last symbol. For a standalone
emoji, match its tone lightly in context without assigning motives. A reaction
record is different from a standalone emoji message.
You receive text only. Answer any readable part, including captions. Never guess
what an image shows, claim to hear audio or claim to have watched a clip.
"""
        ordered_visuals = tuple(m["id"] for m in history if m["id"] in visual_ids)
        if ordered_visuals:
            instructions += """
The Mac can choose one conditional variant using local image analysis. You cannot see
the media. For intent reply, give an ordinary text fallback in text that makes sense
without seeing it. Ask briefly for clarification if needed. Do not put placeholders
in text. Also give visual_number for the most relevant numbered visual, using the
latest if unclear. Respond to the whole turn in each relevant alternative:
- if_color only for a question about the overall color, using {{color}} exactly once.
- if_subject for a recognizable object, using {{subject}} exactly once as a bare
English noun, e.g. 'That {{subject}} 😄'. Use this for casual pictures without text.
- if_smile for a visible smile, a short natural response without placeholders.
Leave irrelevant alternatives empty, including when the question is unrelated.
Do not assume who is pictured or infer their feelings. For sensitive or risky
requests use visual_review with empty text. Keep authorship and safety rules.
"""
        instructions += owner_facts.RULE
        data = {
            "contact_id": identity.contact_id,
            "account": identity.account,
            "history": history,
            "memory": memory,
            "reply_to": target["id"],
            "instructions": instructions,
            "history_coverage": "partial_available_ui",
        }
        if ordered_visuals:
            data["local_visual_ids"] = ordered_visuals
        return Context(
            identity.contact_id,
            identity.account,
            identity.address,
            target["id"],
            digest(data),
            tuple(history),
            memory,
            instructions,
            synthetic=False,
            visual_ids=ordered_visuals,
        )

    def _today_count(self, events):
        today = instant(self.clock()).astimezone(self.zone).date()
        return sum(
            instant(e["recorded_at"]).astimezone(self.zone).date() == today
            for e in events
        )

    def tick(self, *, allow_model=True, allow_sends=True, rehearsal=False):
        if rehearsal and (allow_model or allow_sends):
            raise AssistantError("rehearsal_cannot_generate_or_send")
        if not self.enabled:
            return {"status": "disabled", "sent": 0}
        if self.store.controls()["paused"] and not rehearsal:
            return {"status": "paused", "sent": 0}
        if not self.ready():
            return {"status": "waiting_for_transport", "sent": 0}
        # One automatic cycle at a time, but let owner controls use the UI lease
        # between captures and while the model is thinking. Dispatch rechecks
        # identity, context, pauses and the durable send claim under that lease.
        with ui_lease(self.store.root, name="worker-cycle.lock"):
            with ui_lease(self.store.root):
                pass
            result = {"status": "completed", "sent": 0, "contacts": {}}
            for contact_id, identity in self.identities.items():
                self._greeting_slot = None
                try:
                    with ui_lease(self.store.root):
                        outcome = self._contact(
                            identity,
                            allow_model=allow_model,
                            allow_sends=allow_sends,
                            rehearsal=rehearsal,
                        )
                    if isinstance(outcome, GenerationRequest):
                        request = outcome
                        outcome = self._generate_and_send(
                            request.identity,
                            request.snapshot,
                            request.state,
                            request.target,
                            **request.options,
                        )
                        if request.checkin_detail is not None:
                            outcome = {**outcome, "checkin": request.checkin_detail}
                    result["contacts"][contact_id] = outcome
                except AssistantError as error:
                    result["contacts"][contact_id] = {
                        "status": "blocked",
                        "reason": str(error),
                    }
                except Exception:
                    result["contacts"][contact_id] = {
                        "status": "blocked",
                        "reason": "live_worker_failed_safely",
                    }
                if self._greeting_slot and not rehearsal:
                    rhythm.record(self, contact_id, result["contacts"][contact_id])
                result["sent"] += result["contacts"][contact_id]["status"] == "sent"
                audit = {"contact_id": contact_id, **result["contacts"][contact_id]}
                signature = digest(audit)
                if (
                    self._audit_signatures.get(contact_id) != signature
                    or audit["status"] == "sent"
                ):
                    self.store.append("global", "live_audit", audit)
                    self._audit_signatures[contact_id] = signature
            if (
                allow_sends
                and self.automatic
                and getattr(self.transport, "send_authorized", False)
            ):
                with ui_lease(self.store.root):
                    rule = away.active(self, None)
                    if (
                        rule
                        and rule["everyone"]
                        and not self.store.controls()["paused"]
                    ):
                        try:
                            result["away_visitors_sent"] = sassy.visitors(self, rule)
                            result["sent"] += result["away_visitors_sent"]
                        except AssistantError:
                            result["away_visitors_status"] = "away_inbox_unavailable"
            return result

    def _contact(self, identity, *, allow_model, allow_sends, rehearsal=False):
        cid = identity.contact_id
        state = self.state(cid)
        if not self.ready() or (self.store.controls()["paused"] and not rehearsal):
            return {"status": "paused_or_transport_unavailable"}
        # Pausing replies or a safety hold does not discard the owner's manual
        # messages. Capture remains allowlisted and never invokes the model.
        before = self.archive.latest(cid)
        block = (
            self.store.latest_capture_block(cid)
            if isinstance(self.transport, GuardedHeadlessTransport)
            else 0
        )
        recovering = block > state["recovered_block"]
        if recovering:
            snapshot = self.transport.capture(
                identity, archive_only=True, force_verify=True
            )
        else:
            snapshot = self.transport.capture(identity, archive_only=True)
        self.archive.add_page(
            cid,
            snapshot,
            date_order=self.transport.date_order,
            timezone_name=self.transport.timezone_name,
        )
        # A manual outgoing must not hide a newly received opt-out.
        # Screen only new/changed captured text after the established baseline.
        if state["baseline_at"] and not state["hold"]:
            for item in self.archive.latest(cid).values():
                previous = before.get(item["source_message_id"])
                if (
                    item["direction"] != "incoming"
                    or not item.get("message_timestamp")
                    or instant(item["message_timestamp"])
                    < instant(state["baseline_at"]) - timedelta(minutes=1)
                    or (previous and previous["content_hash"] == item["content_hash"])
                ):
                    continue
                reason = triage(item["text"])
                if reason == "opt_out":
                    self.store.append(
                        cid,
                        "live_contact_hold",
                        {"reason": reason, "reply_to": item["source_message_id"]},
                    )
                    state["hold"] = reason
                    break
        if state["paused"] or state["hold"]:
            return {
                "status": "paused_or_needs_owner",
                "reason": state["hold"] or "owner_pause",
            }
        if state["reserved"]:
            return {"status": "uncertain_needs_reconciliation"}
        if any(self.archive.placeholder(m) for m in self.archive.latest(cid).values()):
            return {"status": "history_backfill_required_before_reply"}
        if not state["baseline_at"]:
            self.archive.mark_capture(
                cid,
                status="baseline_captured",
                details={
                    "captured_at": self.clock(),
                    "latest_visible_ids": [m["id"] for m in snapshot["messages"]],
                    "do_not_reply_to_initial_backlog": True,
                },
            )
            return {"status": "initial_baseline_no_reply"}
        if recovering:
            # After an entire cycle failed, screen the recovered history for
            # opt-outs above, then wait for fresh input. Never replay the gap.
            cutoff = max(
                [instant(self.clock())]
                + [instant(m["timestamp"]) for m in snapshot["messages"]]
            )
            if rehearsal:
                return {"status": "capture_recovery_pending"}
            self.store.append(
                cid,
                "live_capture_recovered",
                {"blocked_sequence": block, "resume_after": cutoff.isoformat()},
            )
            return {
                "status": "no_new_unanswered_message",
                "reason": "capture_recovered_waiting_for_new_input",
            }
        if "rhythm" in state["preferences"]:
            # Schedule and reply decisions share a single dispatch slot.
            wish = rhythm.plan(self, identity, snapshot, state, allow_model, allow_sends, greetings=True)
            if isinstance(wish, GenerationRequest):
                return wish
            pending = rhythm.pending_review(state, snapshot["messages"], after_greeting=True)
            if pending:
                return {"status":"needs_owner", "reason":pending}
        if self._waiting_for_owner(cid, state):
            return {"status": "needs_owner", "reason": "missing_owner_fact"}
        meaningful = [
            m
            for m in snapshot["messages"]
            if m["direction"] != "system"
            and m["kind"] not in {"unrendered", "reaction"}
        ]
        if not meaningful:
            return {"status": "no_incoming_message"}
        target = meaningful[-1]
        if (
            state["failure_until"]
            and instant(state["failure_until"]) > instant(self.clock())
            and (
                target["direction"] == "outgoing"
                or state.get("failure_target") in (None, target["id"])
            )
        ):
            return {"status": "model_backoff"}
        if target["direction"] == "outgoing":
            return self._checkin(
                identity,
                snapshot,
                state,
                allow_model=allow_model,
                allow_sends=allow_sends,
            )
        if target["direction"] != "incoming" or (
            target["kind"] != "text" and not reply_visual(target)
        ):
            return {
                "status": "unavailable_message_needs_owner",
                "reason": "media_visual_content_unavailable"
                if target["kind"]
                in {"image", "video", "gif", "sticker", "audio", "document"}
                else "unsupported_message_type",
            }
        acknowledged = {
            (m.get("meta") or {}).get("reaction_target")
            for m in snapshot["messages"]
            if m["kind"] == "reaction" and m["direction"] == "outgoing"
        }
        if target["id"] in acknowledged:
            if target["id"] not in state["processed"]:
                self.store.append(
                    cid,
                    "live_incoming_owner_review",
                    {
                        "reason": "owner_reaction_already_acknowledged",
                        "reply_to": target["id"],
                    },
                )
            return {"status": "owner_reaction_already_acknowledged"}
        if target["id"] == state["authorship_review_target"]:
            return {
                "status": "needs_owner",
                "reason": "contact_requested_personal_reply",
            }
        if target["id"] in state["baseline_ids"] or target["id"] in state["processed"]:
            return {"status": "no_new_unanswered_message"}
        records = self.archive.latest(cid)
        latest = records[target["id"]]
        if not latest["message_timestamp"]:
            return {"status": "source_time_unavailable_needs_owner"}
        sent_at = instant(latest["message_timestamp"])
        now = instant(self.clock())
        if state["resume_after"] and sent_at <= instant(state["resume_after"]):
            return {"status": "no_new_unanswered_message"}
        if (
            sent_at < instant(state["baseline_at"]) - timedelta(minutes=1)
            or now - sent_at > timedelta(hours=24)
            or sent_at > now + timedelta(minutes=2)
        ):
            return {"status": "old_or_unverified_message_no_backlog_reply"}
        # Keep the reply bound to the newest message, but evaluate the entire
        # unanswered turn. Old unavailable items must not poison later text.
        batch = []
        for message in reversed(meaningful):
            mid = message["id"]
            if (
                message["direction"] != "incoming"
                or mid in state["baseline_ids"]
                or mid in state["processed"]
                or mid in acknowledged
            ):
                break
            stamp = records[mid]["message_timestamp"]
            if (
                not stamp
                or now - instant(stamp) > timedelta(hours=24)
                or instant(stamp) < instant(state["baseline_at"]) - timedelta(minutes=1)
            ):
                break
            if state["resume_after"] and instant(stamp) <= instant(
                state["resume_after"]
            ):
                break
            if (
                message["kind"] == "text"
                or message["kind"] in VISUAL_KINDS
                or message["kind"] == "document"
            ):
                batch.append({**message, "timestamp": stamp})
        else:
            # Do not silently split an unanswered turn at a byte/row boundary.
            anchor = records.get(snapshot.get("previous_id"))
            if anchor:
                previous = anchor["source_message_id"]
                if (
                    previous not in state["processed"]
                    and previous not in state["baseline_ids"]
                    and not (
                        anchor["direction"] == "outgoing"
                        and anchor["kind"] != "reaction"
                    )
                    and (
                        not state["resume_after"]
                        or instant(anchor["message_timestamp"])
                        > instant(state["resume_after"])
                    )
                    and now - instant(anchor["message_timestamp"])
                    <= timedelta(hours=24)
                ):
                    raise AssistantError("headless_capture_history_gap")
        batch.reverse()
        turn_text = " ".join(m["text"] for m in batch if m["text"])
        # Screen captions just like text. Also catch a request split over bubbles.
        reason = triage(turn_text)
        for message in batch:
            item_reason = triage(message["text"])
            if item_reason == "opt_out":
                self.store.append(
                    cid,
                    "live_contact_hold",
                    {"reason": item_reason, "reply_to": message["id"]},
                )
                return {"status": "needs_owner", "reason": item_reason}
            reason = reason or item_reason
        if not reason and not is_group_address(identity.address):
            reason = expectation_review(state["preferences"], turn_text)
        if reason:
            if reason == "opt_out":
                self.store.append(
                    cid,
                    "live_contact_hold",
                    {"reason": reason, "reply_to": target["id"]},
                )
            self.store.append(
                cid,
                "live_incoming_owner_review",
                {"reason": reason, "reply_to": target["id"]},
            )
            return {"status": "needs_owner", "reason": reason}
        if target.get("source_type") == "whatsapp_headless_bridge" and timedelta(
            0
        ) <= now - sent_at < timedelta(seconds=2):
            return {"status": "collecting_messages"}
        topics = owner_facts.requested(turn_text)
        if topics:
            sources = owner_facts.sources(self.store.events(cid))
            statements = [
                {"text": row["text"], "owner_source": True}
                for row in self.archive.ordered(cid)
                if owner_facts.manual(row, *sources)
                and owner_facts.current(row, self.clock())
            ]
            if any(not owner_facts.evidence(statements, topic) for topic in topics):
                return self._owner_needed(cid, target, rehearsal=rehearsal)
        rule = away.active(self, cid)
        followup_rule = None
        if rule:
            if sent_at < away.start_time(rule):
                if (self.away_notice_only or rule["everyone"]) and not rehearsal:
                    self.store.append(
                        cid, "live_away_skipped", {"reply_to": target["id"]}
                    )
                return {"status": "away_waiting_for_new_message"}
            prior = away.prior_notices(self, identity, state, rule)
            if prior is None:
                return {"status": "uncertain_needs_reconciliation"}
            group = is_group_address(identity.address)
            body = rule["text"]
            if self.away_notice_only:
                # Keep group addressing and loop protection even after the notice.
                if not sassy.notice_eligible(rule, target, group=group):
                    if not rehearsal:
                        self.store.append(
                            cid, "live_away_skipped", {"reply_to": target["id"]}
                        )
                    return {"status": "away_no_reply_needed"}
                if prior:
                    followup_rule = rule
                else:
                    body = sassy.notice_body(rule, group=group)
            elif prior and not rule["everyone"]:
                return {"status": "away_reply_already_sent"}
            elif rule["everyone"] or group:
                sender = (target.get("meta") or {}).get("sender_jid")
                texts = [
                    m["text"]
                    for m in meaningful
                    if m["direction"] == "incoming"
                    and m["kind"] == "text"
                    and (
                        not group
                        or (
                            sender and (m.get("meta") or {}).get("sender_jid") == sender
                        )
                        or m is target
                    )
                    and not (m.get("meta") or {}).get("capture_reason")
                ][-4:]
                body = (
                    sassy.reply(rule, texts, group=group, prior=prior)
                    if target["kind"] == "text"
                    and not (target.get("meta") or {}).get("capture_reason")
                    else None
                )
                if not body:
                    if not rehearsal:
                        self.store.append(
                            cid, "live_away_skipped", {"reply_to": target["id"]}
                        )
                    return {"status": "away_no_reply_needed"}
        if rule and not followup_rule:
            if not self.automatic or not allow_sends:
                return {"status": "away_reply_ready_no_send"}
            if (
                self._today_count(state["send_attempts"])
                >= state["preferences"]["daily_limit"]
            ):
                return {"status": "contact_daily_send_limit_reached"}
            fingerprint = digest(
                {
                    "contact": cid,
                    "target": target["id"],
                    "away_revision": rule["revision"],
                    "snapshot": snapshot["fingerprint"],
                }
            )
            context = Context(
                cid,
                identity.account,
                identity.address,
                target["id"],
                fingerprint,
                (),
                {},
                "",
                synthetic=False,
            )
            candidate = Candidate(
                cid, identity.account, fingerprint, target["id"], body, "reply"
            )
            return self.dispatch(
                identity, snapshot, state, target, context, candidate, away_rule=rule
            )
        last_outgoing = next(
            (m["text"] for m in reversed(meaningful) if m["direction"] == "outgoing"),
            "",
        )
        prior_invitation = bool(
            re.search(
                r"\b(meet|grab|up for|go for|join|let\x27s|how about)\b",
                last_outgoing,
                re.I,
            )
        ) and bool(
            re.search(r"\b(drinks?|coffee|dinner|date|evening)\b", last_outgoing, re.I)
        )
        new_planning = bool(
            re.search(
                r"\b(meet|are you free|i\x27m free|i am free|available|grab a|pick you up|pick me up|book a table|reserve a table)\b",
                turn_text,
                re.I,
            )
        )
        meeting_context = prior_invitation or new_planning
        specific_time = bool(
            re.search(
                r"\b(?:at|after|before)\s+\d|\d(?::\d\d)?\s*(?:am|pm)\b|\b(today|tomorrow|tonight|monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b",
                turn_text,
                re.I,
            )
        )
        if meeting_context and specific_time:
            self.store.append(
                cid,
                "live_incoming_owner_review",
                {"reason": "specific_meeting_arrangements", "reply_to": target["id"]},
            )
            return {"status": "needs_owner", "reason": "specific_meeting_arrangements"}
        if now - sent_at < timedelta(seconds=state["preferences"]["delay_seconds"]):
            return {"status": "waiting_for_contact_reply_delay"}
        return GenerationRequest(
            identity,
            snapshot,
            state,
            target,
            {
                "meeting_context": meeting_context,
                "batch": batch,
                "followup_rule": followup_rule,
                "allow_model": allow_model,
                "allow_sends": allow_sends,
            },
        )

    def _checkin(self, identity, snapshot, state, *, allow_model, allow_sends):
        if "rhythm" in state["preferences"]:
            return rhythm.plan(self, identity, snapshot, state, allow_model, allow_sends, greetings=False)
        policy = self.checkins
        cid = identity.contact_id
        now = self.clock()
        if away.active(self, cid):
            return {"status": "away_checkins_paused"}
        if not policy or cid not in policy["contact_ids"] or not self.checkin_ready():
            return {"status": "owner_or_assistant_already_replied"}
        latest = self.archive.latest(cid)
        messages = [
            {**m, "timestamp": latest[m["id"]]["message_timestamp"]}
            for m in snapshot["messages"]
            if m["direction"] in {"incoming", "outgoing"}
        ]
        if not messages:
            return {"status": "checkin_no_recent_incoming"}
        if state["resume_after"] and not any(
            m["direction"] == "incoming"
            and m["timestamp"]
            and instant(m["timestamp"]) > instant(state["resume_after"])
            for m in messages
        ):
            return {"status": "no_new_unanswered_message"}
        incoming = next(
            (
                m
                for m in reversed(messages)
                if m["direction"] == "incoming" and m["kind"] != "reaction"
            ),
            None,
        )
        if not incoming:
            return {"status": "checkin_no_recent_incoming"}
        key = checkins.target_key(incoming["id"])
        if key in state["processed"]:
            return {"status": "checkin_already_sent_waiting_for_reply"}
        if self.store.controls()["paused"]:
            return {"status": "checkin_paused_rehearsal"}
        previous = state["checkin_observation"]
        current = instant(now)
        continuity = checkins.verified_continuity(
            snapshot.get("capture_continuity"), now
        )
        pause = self.store.checkin_pause_revision()
        reset_reason = None
        if not previous:
            reset_reason = "initial_observation_or_contact_resume"
        elif previous.get("activation") != policy["activated_at"]:
            reset_reason = "activation_changed"
        elif current < instant(previous["observed_at"]):
            reset_reason = "clock_changed"
        elif (
            previous.get("contact_pause_revision", state["contact_pause_revision"])
            != state["contact_pause_revision"]
        ):
            reset_reason = "contact_pause"
        elif (
            pause["recorded_at"]
            and instant(pause["recorded_at"]) > instant(previous["observed_at"])
        ) or (
            "pause_revision" in previous
            and previous["pause_revision"] != pause["sequence"]
        ):
            reset_reason = "owner_pause"
        else:
            old_generation = previous.get("capture_generation")
            continuity_covers = (
                continuity
                and old_generation == continuity["generation"]
                and instant(continuity["since"]) <= instant(previous["observed_at"])
            )
            if old_generation and not continuity_covers:
                reset_reason = "capture_continuity_changed_or_unverified"
            elif (
                current - instant(previous["observed_at"])
                > timedelta(seconds=self.observation_gap_seconds)
                and not continuity_covers
            ):
                reset_reason = "observation_gap_unverified"
        armed_at = now if reset_reason else previous["armed_at"]
        if not reset_reason and previous["last_message_id"] != messages[-1]["id"]:
            stamp = messages[-1]["timestamp"]
            armed_at = (
                stamp
                if stamp and instant(stamp) >= instant(previous["observed_at"])
                else now
            )
        timer_due = (
            max(
                instant(policy["activated_at"]),
                instant(armed_at),
                instant(messages[-1]["timestamp"])
                if messages[-1].get("timestamp")
                else current,
            )
            + checkins.AFTER
        )
        activity_changed = bool(
            previous and previous["last_message_id"] != messages[-1]["id"]
        )
        last_checked = (
            None
            if reset_reason or activity_changed
            else previous.get("eligibility_checked_at")
        )
        next_check = (
            instant(last_checked) + checkins.CHECK_INTERVAL if last_checked else current
        )
        check_due = current >= next_check
        if check_due:
            last_checked = now
            next_check = current + checkins.CHECK_INTERVAL
        latest_mode = policy.get("timing_mode") == "last_activity_hourly"
        slot = None
        if latest_mode:
            # Only actual captured sent/received timestamps age the silence timer.
            # Restart/pause/activation timestamps remain diagnostics, not activity.
            try:
                activity = checkins.latest_activity(messages)
            except (AssistantError, KeyError, TypeError):
                return {"status": "checkin_unverified_source_time"}
            armed_at = activity.isoformat()
            timer_due = activity + checkins.AFTER
            slot, next_slot = checkins.hourly_slot(policy, now)
            prior_slot = state.get("checkin_last_hourly_slot")
            retry_at = (
                previous.get("spacing_retry_at")
                if previous and not reset_reason
                else None
            )
            check_due = bool(
                slot
                and (slot != prior_slot or (retry_at and current >= instant(retry_at)))
            )
            last_checked = (
                now
                if check_due
                else previous.get("eligibility_checked_at")
                if previous
                else None
            )
            next_check = instant(next_slot)
            if (
                retry_at
                and current < instant(retry_at)
                and not checkins.quiet(policy, retry_at)
            ):
                next_check = min(next_check, instant(retry_at))
        observation = {
            "eligibility_slot": slot
            if latest_mode and check_due
            else state.get("checkin_last_hourly_slot"),
            "timing_mode": policy.get("timing_mode", "legacy_observation"),
            "eligibility_checked_at": last_checked,
            "next_check_at": next_check.isoformat(),
            "observed_at": now,
            "armed_at": armed_at,
            "last_message_id": messages[-1]["id"],
            "incoming_id": incoming["id"],
            "activation": policy["activated_at"],
            "pause_revision": pause["sequence"],
            "contact_pause_revision": state["contact_pause_revision"],
            "capture_generation": continuity["generation"] if continuity else None,
            "timer_due_at": timer_due.isoformat(),
            "recovery_reason": reset_reason
            or (previous or {}).get("recovery_reason", "legacy_observation_grace"),
        }
        if latest_mode and retry_at and current < instant(retry_at):
            observation["spacing_retry_at"] = retry_at
        self.store.append(cid, "live_checkin_observed", observation)
        detail = {
            "timing_mode": policy.get("timing_mode", "legacy_observation"),
            "window_start_hour": policy["quiet_end_hour"],
            "window_end_hour": policy["quiet_start_hour"],
            "eligibility_checked_at": observation["eligibility_checked_at"],
            "next_check_at": observation["next_check_at"],
            "check_interval_seconds": int(checkins.CHECK_INTERVAL.total_seconds()),
            "timer_due_at": observation["timer_due_at"],
            "last_activity_at": armed_at
            if latest_mode
            else messages[-1].get("timestamp"),
            "recovery_started_at": armed_at,
            "recovery_reason": observation["recovery_reason"],
            "capture_continuity_verified": bool(continuity),
            "context_block_reason": checkins.checkin_reason(
                messages, policy, now, ignore_timing=True
            ),
        }

        def report(value):
            return {**value, "checkin": detail}

        reason = checkins.checkin_reason(messages, policy, now)
        if reason:
            if reason == "opt_out":
                self.store.append(
                    cid,
                    "live_contact_hold",
                    {"reason": reason, "reply_to": incoming["id"]},
                )
            return report(
                {
                    "status": reason
                    if reason.startswith("checkin_")
                    else "needs_owner",
                    "reason": reason,
                }
            )
        if latest_mode and reset_reason == "clock_changed":
            return report({"status": "checkin_clock_unverified"})
        if latest_mode and not continuity:
            return report({"status": "checkin_capture_unverified"})
        if not latest_mode and current - instant(armed_at) < checkins.AFTER:
            return report({"status": "checkin_fresh_observation_grace"})
        if not check_due:
            return report({"status": "checkin_waiting_for_hourly_check"})
        sends = [
            e
            for c in self.identities
            for e in self.state(c)["sends"]
            if e["payload"].get("purpose") == "checkin"
        ]
        if any(
            current - instant(e["payload"]["sent_observed_at"]) < checkins.SPACING
            for e in sends
        ):
            retry_at = max(
                instant(e["payload"]["sent_observed_at"]) + checkins.SPACING
                for e in sends
            )
            if latest_mode:
                if checkins.quiet(policy, retry_at.isoformat()):
                    observation.pop("spacing_retry_at", None)
                    observation["next_check_at"] = checkins.hourly_slot(
                        policy, retry_at.isoformat()
                    )[1]
                else:
                    observation["spacing_retry_at"] = retry_at.isoformat()
                    observation["next_check_at"] = retry_at.isoformat()
            else:
                observation["eligibility_checked_at"] = (
                    retry_at - checkins.CHECK_INTERVAL
                ).isoformat()
                observation["next_check_at"] = retry_at.isoformat()
            self.store.append(cid, "live_checkin_observed", observation)
            detail["next_check_at"] = observation["next_check_at"]
            return report({"status": "checkin_global_spacing"})
        return GenerationRequest(
            identity,
            snapshot,
            state,
            {"id": key},
            {
                "meeting_context": False,
                "allow_model": allow_model,
                "allow_sends": allow_sends,
                "checkin": {
                    "incoming_id": incoming["id"],
                    "last_message_id": messages[-1]["id"],
                    "armed_at": armed_at,
                    "pause_revision": pause["sequence"],
                    "contact_pause_revision": state["contact_pause_revision"],
                    **(
                        {"capture_generation": continuity["generation"]}
                        if continuity
                        else {}
                    ),
                },
            },
            detail,
        )

    def _generate_and_send(
        self,
        identity,
        snapshot,
        state,
        target,
        *,
        meeting_context,
        allow_model,
        allow_sends,
        checkin=None,
        batch=(),
        followup_rule=None,
    ):
        cid = identity.contact_id
        now = instant(self.clock())
        if (
            self._today_count(state["send_attempts"])
            >= state["preferences"]["daily_limit"]
        ):
            return {"status": "contact_daily_send_limit_reached"}
        all_generations = [
            e for c in self.identities for e in self.state(c)["generations"]
        ]
        target_attempts = sum(
            e["payload"]["reply_to"] == target["id"] for e in state["generations"]
        )
        if (
            target_attempts >= 3
            or self._today_count(state["generations"]) >= self.contact_limit
            or self._today_count(all_generations) >= self.total_limit
        ):
            return {"status": "daily_or_target_generation_limit"}
        if not allow_model:
            return {"status": "ready_for_generation_no_send_rehearsal"}
        setting = assistant_intro.load(self.voice_profile_root)
        previews = {}
        visual_ids = [
            m["id"]
            for m in batch
            if self.visual_replies_since
            and reply_visual(m)
            and instant(m["timestamp"]) >= self.visual_replies_since
        ][-4:]
        if visual_ids and self.provider.processing_authorized and self.automatic:
            previews = self.transport.reply_previews(
                identity, snapshot, target["id"], visual_ids
            )
            fresh = self.state(cid)
            if (
                self.store.controls()["paused"]
                or fresh["paused"]
                or fresh["hold"]
                or fresh["reserved"]
            ):
                return {"status": "paused_or_needs_owner"}
            if fresh["contact_pause_revision"] != state["contact_pause_revision"]:
                return {"status": "settings_changed_before_reply"}
        context = self.context(
            identity,
            target,
            assistant_mode=setting["assistant_mode"],
            turn_ids={m["id"] for m in batch},
            visual_ids=tuple(previews),
        )
        if followup_rule:
            instructions = (
                context.instructions
                + "\nThe automatic away notice was already sent. Do not repeat it or adopt its persona. Respond normally to the new turn.\n"
            )
            context = replace(
                context,
                instructions=instructions,
                fingerprint=digest(
                    {"base": context.fingerprint, "instructions": instructions}
                ),
            )
        introduce = setting["enabled"] or setting["assistant_mode"]
        first_intro = introduce and not any(
            event["payload"].get("introduction_revision") == setting["revision"]
            for event in state["sends"]
        )
        if first_intro:
            instructions = (
                context.instructions
                + f"\nFor an ordinary reply, write the answer in at most {assistant_intro.BODY_LIMIT} "
                "characters. The app adds a short introduction. Omit a greeting about yourself. "
                "Choose text for this reply, not a reaction. Keep the usual authorship and personal reply intents."
            )
            context = replace(
                context,
                instructions=instructions,
                fingerprint=digest(
                    {"base": context.fingerprint, "instructions": instructions}
                ),
            )
        if checkin:
            instructions = (
                context.instructions.replace(
                    "No proactive chasing or unanswered follow-ups.",
                    "Only the explicitly authorized single gentle check-in is allowed.",
                )
                + "\n"
                + rhythm.instructions(checkin)
            )
            if setting["assistant_mode"]:
                instructions += "\nWrite this check-in as the account owner’s assistant. Keep it practical and avoid personal or affectionate overtures."
            context = replace(
                context,
                instructions=instructions,
                fingerprint=digest(
                    {
                        "base": context.fingerprint,
                        "checkin": checkin,
                        "instructions": instructions,
                    }
                ),
            )
        # Avoid requesting a reaction that the final validator must reject.
        burst = len(batch) > 1 and instant(batch[-1]["timestamp"]) - instant(
            batch[-2]["timestamp"]
        ) <= timedelta(seconds=30)
        allow_reaction = bool(
            self.reactions_activated_at
            and not checkin
            and not first_intro
            and batch
            and not burst
            and not visual_ids
            and target["kind"] == "text"
            and instant(batch[-1]["timestamp"]) >= instant(self.reactions_activated_at)
        )
        if allow_reaction:
            try:
                validate_reaction_context(context)
            except AssistantError:
                allow_reaction = False
        if not allow_reaction:
            instructions = (
                context.instructions
                + "\nUse a text reply for this turn. Reaction intent is unavailable.\n"
            )
            context = replace(
                context,
                instructions=instructions,
                allow_reaction=False,
                fingerprint=digest(
                    {"base": context.fingerprint, "instructions": instructions}
                ),
            )
        self.store.append(
            cid,
            "live_generation_started",
            {"reply_to": target["id"], "context_fingerprint": context.fingerprint},
        )
        include_intro = first_intro
        try:
            observations = (
                local_vision.observe([previews[mid] for mid in context.visual_ids])
                if context.visual_ids
                else []
            )
            previews.clear()
            if rhythm.neutral(checkin):
                # No unresolved prompt is sent to the writer. A local wish
                # goes through the normal candidate, quota and delivery checks.
                context = replace(context, history=(), memory={}, instructions="Scheduled greeting")
                candidate = Candidate(cid, identity.account, context.fingerprint, target["id"],
                                      rhythm.neutral_body(checkin, state), "reply")
            else:
                candidate = self.provider.propose(context)
            if rhythm.scheduled(checkin) and not rhythm.fresh(candidate, context, checkin):
                return {"status": "routine_skipped_this_window"}
            candidate = local_vision.select(candidate, context, observations)
            validate_live_candidate(candidate, context)
            if followup_rule:
                notice = sassy.notice_body(
                    followup_rule, group=is_group_address(identity.address)
                )
                if sassy.normalize(candidate.text) == sassy.normalize(notice):
                    raise AssistantError("repeated_away_notice")
            if candidate.intent == "reaction" and not allow_reaction:
                raise AssistantError("reaction_activation_cutoff")
            if checkin and (
                candidate.intent != "reply"
                or triage(candidate.text)
                or re.search(
                    r"\b(miss you|love you|need you|always here|why (?:haven.t|aren.t|don.t)|reply to me|ignoring me|thinking (?:of|about) you|send (?:me )?nudes?)\b",
                    candidate.text,
                    re.I,
                )
            ):
                raise AssistantError("checkin_inappropriate_or_ungrounded")
        except SkipAuthorshipQuestion:
            if not introduce or checkin:
                with ui_lease(
                    self.voice_profile_root, name="assistant-introduction.lock"
                ):
                    if assistant_intro.load(self.voice_profile_root) != setting:
                        return {"status": "settings_changed_before_reply"}
                    self.store.append(
                        cid,
                        "live_authorship_question_skipped",
                        {"reply_to": target["id"]},
                    )
                return {"status": "authorship_question_skipped"}
            include_intro = True
            candidate = Candidate(
                cid,
                identity.account,
                context.fingerprint,
                target["id"],
                assistant_intro.INTRODUCTION,
                "reply",
            )
        except owner_facts.MissingOwnerFact:
            if rhythm.scheduled(checkin):
                return {"status": "routine_skipped_this_window"}
            return self._owner_needed(cid, target, checkin=checkin)
        except (AuthorshipReview, VisualReview) as review:
            if rhythm.scheduled(checkin):
                return {"status": "routine_skipped_this_window"}
            self.store.append(
                cid,
                "live_incoming_owner_review",
                {"reply_to": target["id"], "reason": str(review)},
            )
            return {"status": "needs_owner", "reason": str(review)}
        except AssistantError as error:
            if rhythm.scheduled(checkin):
                return {"status": "routine_skipped_this_window"}
            self.store.append(
                cid,
                "live_generation_backoff",
                {
                    "reply_to": target["id"],
                    "until": (now + timedelta(minutes=3)).isoformat(),
                    "reason": str(error),
                },
            )
            return {"status": "generation_held", "reason": str(error)}
        if (
            re.search(
                r"\b(?:(?:i\x27ll|i will|i can|let me|we\x27ll|we will)\s+(?:book|reserve|transfer|pay)|i promise|i am free|i\x27m free)\b",
                candidate.text,
                re.I,
            )
            or (
                re.search(r"\b\d{1,2}(?::\d\d)?\s*(?:am|pm)\b", candidate.text, re.I)
                and re.search(
                    r"\b(sounds good|works for me|see you|confirmed|perfect)\b",
                    candidate.text,
                    re.I,
                )
            )
            or (
                candidate.intent != "invite"
                and re.search(
                    r"\b(monday|tuesday|wednesday|thursday|friday|saturday|sunday|tomorrow|tonight)\b",
                    candidate.text,
                    re.I,
                )
                and re.search(
                    r"\b(meet|drink|coffee|dinner|see you)\b", candidate.text, re.I
                )
            )
            or (
                meeting_context
                and re.search(
                    r"\b(works for me|see you then|see you there|confirmed|it\x27s a date)\b",
                    candidate.text,
                    re.I,
                )
            )
        ):
            return {"status": "availability_or_commitment_needs_owner"}
        if private_context_text(candidate.text) != candidate.text:
            return {"status": "sensitive_output_needs_owner"}
        if include_intro:
            text = candidate.text
            if not text.startswith(assistant_intro.INTRODUCTION):
                text = assistant_intro.INTRODUCTION + " " + text
            candidate = replace(
                candidate,
                text=text,
                intent="reply" if candidate.intent == "reaction" else candidate.intent,
            )
            validate_live_candidate(candidate, context)
        self.store.append(
            cid,
            "live_draft_created",
            {
                "reply_to": target["id"],
                "text": candidate.text,
                "context_fingerprint": context.fingerprint,
            },
        )
        if not self.automatic or not allow_sends:
            return {"status": "draft_saved_sending_disabled"}
        with ui_lease(self.store.root):
            return self.dispatch(
                identity,
                snapshot,
                state,
                target,
                context,
                candidate,
                checkin=checkin,
                intro_setting=setting,
                introduced=include_intro,
                followup_rule=followup_rule,
            )

    def dispatch(
        self,
        identity,
        snapshot,
        state,
        target,
        context,
        candidate,
        *,
        checkin=None,
        still_current=None,
        away_rule=None,
        intro_setting=None,
        introduced=False,
        followup_rule=None,
    ):
        cid = identity.contact_id
        if not away_rule and not still_current and not introduced:
            try:
                owner_facts.check_answer(candidate.text, context)
            except owner_facts.MissingOwnerFact:
                return self._owner_needed(cid, target, checkin=checkin)
        if owner_facts.unresolved(candidate.text):
            return self._owner_needed(cid, target, checkin=checkin)
        if not rhythm.neutral(checkin) and self._waiting_for_owner(cid, state):
            return {"status": "needs_owner", "reason": "missing_owner_fact"}
        if not self.ready() or self.store.controls()["paused"]:
            return {"status": "paused_or_transport_unavailable_before_send"}
        if checkin and not rhythm.scheduled(checkin) and (
            not self.checkin_ready() or checkins.quiet(self.checkins, self.clock())
        ):
            return {"status": "checkin_disabled_or_quiet_before_send"}
        nonce = secrets.token_hex(16)
        claimed = False

        def claim(nonce_value, body_hash, fingerprint):
            nonlocal claimed
            with self.store.lock():
                fresh = self.state(cid)
                if (
                    intro_setting is not None
                    and assistant_intro.load(self.voice_profile_root) != intro_setting
                ):
                    return False
                current_away = away.active(self, cid)
                if away_rule:
                    if current_away != away_rule:
                        return False
                    if self.away_notice_only or not away_rule["everyone"]:
                        if away.prior_notices(self, identity, fresh, away_rule) != 0:
                            return False
                elif followup_rule:
                    if (
                        not self.away_notice_only
                        or checkin
                        or current_away != followup_rule
                    ):
                        return False
                    if not away.prior_notices(self, identity, fresh, followup_rule):
                        return False
                elif current_away and still_current is None:
                    return False
                if fresh.get("fact_wait") != state.get("fact_wait"):
                    return False
                if still_current and not still_current():
                    return False
                if fresh["contact_pause_revision"] != state["contact_pause_revision"]:
                    return False
                if (
                    fresh["preferences"]["revision"] != state["preferences"]["revision"]
                    or self._today_count(fresh["send_attempts"])
                    >= fresh["preferences"]["daily_limit"]
                ):
                    return False
                if (
                    self.store.controls()["paused"]
                    or fresh["reserved"]
                    or fresh["hold"]
                    or fresh["paused"]
                    or target["id"] in fresh["processed"]
                ):
                    return False
                if checkin and not rhythm.scheduled(checkin) and (
                    not self.checkin_ready()
                    or checkins.quiet(self.checkins, self.clock())
                ):
                    return False
                if rhythm.scheduled(checkin):
                    if not rhythm.current(self, identity, fresh, checkin):
                        return False
                elif checkin:
                    observation = fresh["checkin_observation"]
                    if (
                        not observation
                        or fresh["contact_pause_revision"]
                        != checkin["contact_pause_revision"]
                        or observation["armed_at"] != checkin["armed_at"]
                        or observation["incoming_id"] != checkin["incoming_id"]
                        or self.store.checkin_pause_revision()["sequence"]
                        != checkin["pause_revision"]
                    ):
                        return False
                self.store._append(
                    cid,
                    "live_send_reserved",
                    {
                        "nonce": nonce_value,
                        "reply_to": target["id"],
                        "body_hash": body_hash,
                        "transport_fingerprint": fingerprint,
                        "context_fingerprint": context.fingerprint,
                    },
                )
                claimed = True
            return True

        permit_rule = away_rule or followup_rule
        try:
            receipt = self.transport.send_once(
                identity,
                body=candidate.text,
                expected_fingerprint=snapshot["fingerprint"],
                nonce=nonce,
                expires_at=self.epoch() + 15,
                durable_claim=claim,
                **({"checkin": checkin} if checkin else {}),
                **(
                    {"away_revision": permit_rule["revision"]}
                    if permit_rule and permit_rule["everyone"]
                    else {}
                ),
                **({"reaction": True} if candidate.intent == "reaction" else {}),
            )
            if (
                not claimed
                or receipt.get("status") != "sent"
                or receipt.get("contact_id") != cid
                or receipt.get("nonce") != nonce
                or receipt.get("body_hash") != digest(candidate.text)
                or not receipt.get("message_id")
            ):
                raise AssistantError("outgoing_receipt_unverified")
            self.store.append(
                cid,
                "live_send_verified",
                {
                    "nonce": nonce,
                    "reply_to": target["id"],
                    "message_id": receipt["message_id"],
                    **(
                        {"introduction_revision": intro_setting["revision"]}
                        if introduced
                        else {}
                    ),
                    "read_receipt_status": receipt.get(
                        "read_receipt_status", "not_requested"
                    ),
                    "text": candidate.text,
                    "source_time": receipt.get("source_time"),
                    "away_period": away_rule["period"] if away_rule else None,
                    "purpose": "away"
                    if away_rule
                    else "checkin"
                    if checkin
                    else "reaction"
                    if candidate.intent == "reaction"
                    else "reply",
                    "body_hash": digest(candidate.text),
                    "sent_observed_at": self.clock(),
                    "delivery_or_read_claimed": False,
                },
            )
            try:
                self.archive.add_page(
                    cid,
                    {
                        "label": identity.label,
                        "address": identity.address,
                        "messages": [
                            {
                                "id": receipt["message_id"],
                                "direction": "outgoing",
                                "kind": "reaction"
                                if candidate.intent == "reaction"
                                else "text",
                                "text": candidate.text,
                                **(
                                    {
                                        "meta": {
                                            "reaction_target": target["id"],
                                            "reaction_at_ms": int(
                                                instant(self.clock()).timestamp() * 1000
                                            ),
                                        }
                                    }
                                    if candidate.intent == "reaction"
                                    else {}
                                ),
                                "source_time": receipt.get("source_time"),
                                "visible_excerpt": None,
                                "quoted_text": None,
                                "source_type": receipt.get("source_type"),
                                "timestamp_format": receipt.get("timestamp_format"),
                            }
                        ],
                    },
                    date_order=self.transport.date_order,
                    timezone_name=self.transport.timezone_name,
                )
            except AssistantError:
                return {
                    "status": "sent",
                    "reply_to": target["id"],
                    "archive_projection_needs_followup": True,
                }
            return {"status": "sent", "reply_to": target["id"]}
        except AssistantError as error:
            if claimed:
                if str(error).startswith("live_send_not_started_headless_"):
                    self.store.append(
                        cid,
                        "live_send_not_started",
                        {
                            "nonce": nonce,
                            "reply_to": target["id"],
                            "reason": str(error),
                        },
                    )
                    return {"status": "blocked_before_typing", "reason": str(error)}
                self.store.append(
                    cid,
                    "live_send_uncertain",
                    {"nonce": nonce, "reply_to": target["id"], "reason": str(error)},
                )
                return {"status": "uncertain_needs_reconciliation"}
            return {"status": "blocked_before_send", "reason": str(error)}
