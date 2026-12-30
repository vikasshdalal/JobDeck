"""Owner-initiated drafts, tied to one captured message. No transport or dispatch."""

from .live_worker import private_context_text, validate_live_candidate
from .policy import triage
from .types import AssistantError


def saved_drafts(events):
    drafts = {}
    for event in events:
        p = event["payload"]
        if event["kind"] == "web_draft_created":
            drafts[event["sequence"]] = {
                **p,
                "draft_id": event["sequence"],
                "revision": event["sequence"],
                "timestamp": event["recorded_at"],
            }
        elif event["kind"] == "web_draft_edited" and p["draft_id"] in drafts:
            drafts[p["draft_id"]].update(text=p["text"], revision=event["sequence"])
    return drafts


def original_draft(worker, data):
    cid, target = data.get("contact_id"), data.get("message_id")
    if (
        not isinstance(cid, str)
        or cid not in worker.identities
        or not isinstance(target, str)
    ):
        raise AssistantError("choose_an_enrolled_contact_and_incoming_message")
    item = worker.archive.latest(cid).get(target)
    if (
        not item
        or item["direction"] != "incoming"
        or item["kind"] != "text"
        or not item["text"].strip()
    ):
        raise AssistantError("choose_a_captured_incoming_text")
    if item["revision"] != data.get("revision"):
        raise AssistantError("message_changed_refresh_the_conversation")
    if worker.state(cid)["hold"] or triage(item["text"]):
        raise AssistantError("this_conversation_needs_your_own_reply")
    context = worker.context(
        worker.identities[cid], {"id": target}, draft_at_message=True
    )
    candidate = worker.provider.propose(context)
    validate_live_candidate(candidate, context)
    if private_context_text(candidate.text) != candidate.text:
        raise AssistantError("sensitive_output_needs_owner")
    with worker.store.lock():
        fresh = worker.archive.latest(cid).get(target)
        if (
            not fresh
            or fresh["content_hash"] != item["content_hash"]
            or worker.state(cid)["hold"]
        ):
            raise AssistantError("message_changed_refresh_the_conversation")
        event = worker.store._append(
            cid,
            "web_draft_created",
            {
                "reply_to": target,
                "source_hash": item["content_hash"],
                "source_text": item["text"],
                "source_revision": item["revision"],
                "original": candidate.text,
                "text": candidate.text,
                "intent": candidate.intent,
            },
        )
    return saved_drafts([event])[event["sequence"]]


def edit_draft(worker, data):
    cid, key, text = data.get("contact_id"), data.get("draft_id"), data.get("text")
    if not isinstance(cid, str) or cid not in worker.identities or type(key) is not int:
        raise AssistantError("invalid_draft")
    if not isinstance(text, str) or not text.strip() or len(text) > 4000:
        raise AssistantError("enter_a_draft_of_one_to_4000_characters")
    with worker.store.lock():
        row = saved_drafts(worker.store.events(cid)).get(key)
        if not row or row["revision"] != data.get("revision"):
            raise AssistantError("draft_changed_reopen_it")
        event = worker.store._append(
            cid, "web_draft_edited", {"draft_id": key, "text": text.strip()}
        )
    return {**row, "text": text.strip(), "revision": event["sequence"]}


def send_saved_draft(worker, data):
    from .live_worker import ui_lease
    from .types import Candidate

    cid, key, revision = (
        data.get("contact_id"),
        data.get("draft_id"),
        data.get("revision"),
    )
    if (
        not isinstance(cid, str)
        or cid not in worker.identities
        or type(key) != int
        or type(revision) != int
    ):
        raise AssistantError("invalid_draft")
    if (
        not worker.enabled
        or not worker.automatic
        or not worker.ready()
        or worker.store.controls()["paused"]
    ):
        raise AssistantError("web_sending_requires_a_verified_active_connection")
    with ui_lease(worker.store.root):
        state = worker.state(cid)
        if state["paused"] or state["hold"] or state["reserved"]:
            raise AssistantError("web_replies_for_this_contact_are_paused_or_on_hold")
        draft = saved_drafts(worker.store.events(cid)).get(key)
        if not draft or draft["revision"] != revision:
            raise AssistantError("draft_changed_reopen_it")
        if draft["reply_to"] in state["processed"]:
            raise AssistantError("already_answered")
        identity = worker.identities[cid]
        page = worker.transport.capture(identity, archive_only=True)
        worker.archive.add_page(
            cid,
            page,
            date_order=worker.transport.date_order,
            timezone_name=worker.transport.timezone_name,
        )
        messages = [
            m
            for m in page["messages"]
            if m["kind"] != "reaction" and m["direction"] != "system"
        ]
        if (
            not messages
            or messages[-1]["id"] != draft["reply_to"]
            or messages[-1]["direction"] != "incoming"
            or messages[-1]["kind"] != "text"
        ):
            raise AssistantError(
                "only_the_latest_unanswered_message_can_receive_this_reply"
            )
        target = messages[-1]
        for m in reversed(messages):
            if m["direction"] == "outgoing":
                break
            if triage(m["text"], m["kind"]):
                raise AssistantError("this_conversation_needs_your_own_reply")
        if any(
            m["kind"] == "reaction"
            and m["direction"] == "outgoing"
            and (m.get("meta") or {}).get("reaction_target") == target["id"]
            for m in page["messages"]
        ):
            raise AssistantError("already_answered")
        item = worker.archive.latest(cid)[target["id"]]
        if item["content_hash"] != draft["source_hash"]:
            raise AssistantError("original_message_changed_generate_a_new_draft")
        context = worker.context(identity, target, draft_at_message=True)
        intent = draft["intent"] if draft["text"] == draft["original"] else "reply"
        candidate = Candidate(
            cid,
            identity.account,
            context.fingerprint,
            target["id"],
            draft["text"],
            intent,
        )
        validate_live_candidate(candidate, context)
        if private_context_text(candidate.text) != candidate.text:
            raise AssistantError("sensitive_output_needs_owner")

        # An edited draft is a new revision. Check it again inside the durable send claim.
        def still_current():
            return saved_drafts(worker.store.events(cid))[key]["revision"] == revision

        result = worker.dispatch(
            identity,
            page,
            state,
            target,
            context,
            candidate,
            still_current=still_current,
        )
        if result["status"] != "sent":
            raise AssistantError(result.get("reason") or result["status"])
        return {"status": "reply_accepted_by_whatsapp"}
