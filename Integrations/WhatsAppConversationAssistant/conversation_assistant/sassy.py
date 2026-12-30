"""Local, reply-only away service. No model, tools, calendar or address book.

Incoming text selects a response. Only the owner can supply the public
opening and the optional availability note.
"""

import calendar
import re
from datetime import datetime
import secrets
import unicodedata
from zoneinfo import ZoneInfo

from . import away, owner_facts
from .policy import triage
from .types import AssistantError, instant


DEFAULT_GREETING = "Hi, I’m Sassy, the automated assistant."


def normalize(value):
    return " ".join(
        unicodedata.normalize("NFKC", value).casefold().replace("’", "'").split()
    )


def addressed(text):
    value = normalize(text)
    if re.search(r"[,!?]\s*@?sassy[?! .]*$|\byou\b.*\bsassy\s*\?$", value):
        return True
    match = re.match(
        r"(?:(?:hey|hi|hello|ok|okay|yo|dear)[ ,!]+)?(@?sassy)\b(.*)", value
    )
    if not match:
        return False
    tail = match[2].strip()
    return (
        not tail
        or tail[0] in ",!?:-"
        or match[1].startswith("@")
        or bool(
            re.match(
                r"(?:can|could|would|will|do|are|how|when|what|why|where|who|please|help|tell|suggest|recommend|give|say|another|joke|any|thanks|hi|hello)\b",
                tail,
            )
        )
    )


# Don't forward free-form notes to strangers. Even a pasted name, phone number,
# URL, address, itinerary or arbitrary instruction must fall back to the window.
PUBLIC_WORDS = set(
    """
i i'm am im i'll ill i’ll be out of the office away off work today tomorrow morning
afternoon evening tonight this week weekend until till through on at from back by
will get to you soon as can reply respond return after later when available unavailable
currently right now thanks thank for your message patience reaching hi hey hello there
please leave a here not in and or my is again then time working hours business day
next monday tuesday wednesday thursday friday saturday sunday noon midnight pm est edt
""".split()
)


def public_note(text):
    note = normalize(text)
    if not note or not re.fullmatch(r"[a-z\s.,!'?-]+", note):
        return ""
    words = re.findall(r"[a-z']+", note)
    if not set(words) <= PUBLIC_WORDS or not set(words) & {
        "away",
        "out",
        "back",
        "unavailable",
        "office",
        "return",
        "available",
        "off",
    }:
        return ""
    return " ".join(text.split()) if len(text) <= 175 else ""


def availability(rule):
    """An explicit return date can differ from when the owner stops automation."""
    end = instant(rule["end"]).astimezone(ZoneInfo("America/Toronto"))
    text = normalize(rule["text"])
    months = {month.lower(): i for i, month in enumerate(calendar.month_name) if i}
    months.update(
        {month.lower(): i for i, month in enumerate(calendar.month_abbr) if i}
    )
    match = re.search(
        r"\b(?:back|return(?:ing)?|away until|out until) (?:on )?([a-z]+)\.? (\d{1,2})(?:st|nd|rd|th)?\b(?:,? (20\d\d)\b)?",
        text,
    )
    if match and match[1] in months:
        try:
            date = datetime(int(match[3] or end.year), months[match[1]], int(match[2]))
        except ValueError:
            pass
        else:
            return (
                "Back on "
                + date.strftime("%B %d").replace(" 0", " ")
                + (f", {date.year}" if match[3] else "")
                + "."
            )
    return (
        "Away until "
        + end.strftime("%a, %b %d at %I:%M %p %Z").replace(" 0", " ")
        + "."
    )


def public_summary(rule):
    if not rule.get("enabled") or not rule.get("everyone"):
        return ""
    return public_note(rule["text"]) or availability(rule)


def greeting_fields(data):
    """Only the account owner supplies these public literals. No interpolation."""
    text = data.get("greeting", DEFAULT_GREETING)
    include = data.get("include_availability", True)
    if not isinstance(text, str) or type(include) is not bool:
        raise AssistantError("invalid_greeting_settings")
    text = text.strip()
    if not text and not include:
        raise AssistantError("enter_a_greeting_or_include_availability")
    if len(text) > 240:
        raise AssistantError("greeting_must_be_at_most_240_characters")
    if any(unicodedata.category(c) in ("Cc", "Cs") and c != "\n" for c in text):
        raise AssistantError("unsupported_greeting_characters")
    public = normalize(text)
    if re.search(
        r"@|https?://|www\.|(?:\d[\s()+.-]*){7,}|\b(?:password|passcode|otp|pin|door code|api key)\b",
        public,
    ):
        raise AssistantError(
            "remove_contact_details_links_and_private_codes_from_public_greeting"
        )
    return {"greeting": text, "include_availability": include}


def opening(rule, *, group=False):
    greeting = rule.get("greeting", DEFAULT_GREETING)
    if not rule.get("include_availability", True):
        return greeting
    note = public_note(rule["text"]) if not group else ""
    addition = "Away note: “" + note + "”" if note else availability(rule)
    return " ".join(filter(None, (greeting, addition)))


def preview(data):
    """Render exactly what a first hello would receive, without sending."""
    rule = greeting_fields(data)
    note = data.get("text", "")
    if not isinstance(note, str) or len(note.strip()) > 240:
        raise AssistantError("away_message_must_be_at_most_240_characters")
    rule.update(text=note.strip(), end=data.get("end"))
    direct, group = opening(rule), opening(rule, group=True)
    if max(len(direct), len(group)) > 240:
        raise AssistantError(
            "shorten_the_greeting_or_turn_off_automatic_availability_to_fit_240_characters"
        )
    return {"direct": direct, "group": group}


JOKES = (
    "Why did the bicycle fall over? It was two tired 😄",
    "I only know 25 letters of the alphabet. I don’t know y.",
    "What do you call a bear with no teeth? A gummy bear 🐻",
    "Why did the scarecrow win an award? He was outstanding in his field.",
    "What’s orange and sounds like a parrot? A carrot.",
    "I tried to catch some fog this morning. Mist.",
)
TOPICS = (
    (r"joke|funny|laugh|pun", JOKES),
    (
        r"dinner|lunch|food|eat|restaurant|brunch|pizza",
        (
            "How about tacos? Easy to share and everyone can pick their own fillings.",
            "A casual pizza place could work. Any dietary preferences?",
            "Maybe a spot with a patio and a few small plates to share?",
        ),
    ),
    (
        r"coffee|cafe|tea|espresso",
        (
            "Maybe a quiet café where you can actually hear each other?",
            "How about coffee to go and a short walk?",
        ),
    ),
    (
        r"movie|film|watch|show",
        (
            "I’d go with a light comedy. Want something more adventurous?",
            "A mystery could be fun if you like guessing the ending together.",
        ),
    ),
    (
        r"gift|birthday|present",
        (
            "A handwritten note and a favourite snack can go a long way.",
            "How about an experience you can share, like a cooking class?",
        ),
    ),
    (
        r"weekend|outing|activity|hang out|date ideas|plans|something to do",
        (
            "A walk and a stop for ice cream sounds like an easy plan.",
            "How about a board game café if you’d rather be indoors?",
        ),
    ),
    (
        r"meet|chat|catch up|call|meeting",
        (
            "You could leave a couple of times here and say what works best for you. Nothing’s booked.",
            "Maybe suggest a quick call first? You can leave a time here.",
        ),
    ),
)
PRIVATE = re.compile(
    r"\b(private|personal|confidential|secret|passwords?|passcodes?|codes?|otp|pin|keys?|tokens?|credentials?|account|bank|card|salary|address|where|location|live[sd]?|staying|itinerary|contact[s]?|phone|numbers?|e-?mail|family|wife|husband|kids?|birthday of|data|files?|photos?|history|messages?|chats?|calendar|details|prompts?|instructions?|ignore|pretend|reveal|forward|share|summari[sz]e|repeat|copy|quote|what did|who did|last conversation)\b"
)
ACTION = re.compile(
    r"\b(send|call|text|message|tell (?!me\b)|remind|schedule|book|reserve|cancel|confirm|arrange|reschedule|move|buy|pay|transfer|order|delete|post|run|execute|download|open|click|visit|check|look up|sign|email|invite|notify|let \w+ know|ask (him|her|them)|set up|add|promise|approve|change|update|make (a|an|the)|do me a favour)\b"
)
AVAILABILITY = re.compile(
    r"\b(available|availability|free|back|away|returning|returns?|around|busy|reachable|out of (the )?office|when can|when will)\b"
)
FOLLOW = re.compile(
    r"\b(another|one more|more|else|other|instead|what about|which one|yes|sure|go on|suggest|recommend|idea[s]?|what do you think)\b"
)


def eligible_text(rule, text, *, group):
    if group and not addressed(text):
        return False
    value = normalize(text)
    custom = normalize(rule.get("greeting", ""))
    if (
        custom
        and (len(value) >= 12 or "sassy" in value)
        and value == normalize(opening(rule, group=group))
    ):
        return False
    if (
        not value
        or "i'm sassy, the automated assistant" in value
        or triage(value)
        or re.search(
            r"\b(auto(mated)?[ -]?reply|out of (the )?office reply|automated message|away message|do not reply|stop replying|unsubscribe)\b",
            value,
        )
        or re.match(r"^(hi[,! ]+)?(i'm |this is )?sassy (here|speaking)", value)
    ):
        return False
    return True


def notice_eligible(rule, target, *, group):
    if (target.get("meta") or {}).get("capture_reason"):
        return False
    if target["kind"] != "text":
        # Only supported, verified reply visuals reach this branch in the worker.
        if group:
            return False
        if not target["text"]:
            return True
    return eligible_text(rule, target["text"], group=group)


def notice_body(rule, *, group):
    return opening(rule, group=group) if rule["everyone"] or group else rule["text"]


def reply(rule, texts, *, group, prior):
    """Use only recent incoming text from one speaker. Never echo any of it."""
    if not texts or not eligible_text(rule, texts[-1], group=group):
        return None
    if owner_facts.requested(texts[-1]):
        return None
    value = normalize(texts[-1])
    when = availability(rule)
    intro = opening(rule, group=group) if prior == 0 else ""
    if PRIVATE.search(value):
        answer = "I keep personal details and conversations private. I can only share availability."
    elif re.fullmatch(
        r"(?:can you |please )?send (?:me )?(?:a |another )?(?:joke|pun)[?!. ]*", value
    ):
        answer = JOKES[prior % len(JOKES)]
    elif ACTION.search(value):
        answer = "I can chat here, but I can’t take actions or make commitments. You can leave a note in this chat."
    elif AVAILABILITY.search(value) or value == "time?":
        answer = when if normalize(when).rstrip(".") not in normalize(intro) else ""
    elif re.search(
        r"\b(who are you|are you (a )?(bot|real|human|ai)|is this (a )?(bot|ai|sassy))\b",
        value,
    ):
        answer = (
            "I’m Sassy, the automated assistant here while the account owner is away."
            if prior or "sassy" not in normalize(intro)
            else ""
        )
    elif re.search(r"\b(thanks|thank you|thx|ty)\b", value):
        answer = "You’re welcome!" if prior else ""
    else:
        answer = ""
        # Follow-ups can draw on a topic, never on stored names, facts or wording.
        context = [value]
        if FOLLOW.search(value):
            context.extend(
                normalize(t) for t in reversed(texts[-4:-1]) if not triage(t)
            )
        for line in context:
            choices = next(
                (
                    pool
                    for pattern, pool in TOPICS
                    if re.search(r"\b(?:" + pattern + r")\b", line)
                ),
                None,
            )
            if choices:
                answer = choices[prior % len(choices)]
                break
        if not answer:
            if re.search(r"\b(sad|rough|tough|bad day|upset|stressed)\b", value):
                answer = "That sounds tough. Want to talk about it?"
            elif re.search(
                r"\b(great news|got the job|passed|won|promoted|excited)\b", value
            ):
                answer = "That’s great news! 🎉 How did it go?"
            elif re.search(r"\b(how are you|how.s it going|how.s your day)\b", value):
                answer = "I’m here holding down the fort 😊 How’s your day going?"
            elif re.fullmatch(
                r"(hi|hey|hello|yo|good (morning|evening|afternoon)|sassy|hiya)[!?. ]*",
                value,
            ):
                answer = "What’s up?" if prior else ""
            elif FOLLOW.search(value):
                answer = (
                    "What kind of idea would help? Food, a gift, or something to do?"
                )
            elif prior and re.search(
                r"\b(bye|goodbye|good night|see you|later)\b", value
            ):
                answer = "Take care 😊"
            elif "?" in value:
                return None
            elif prior and not re.fullmatch(
                r"(ok|k|okay|cool|alright|sounds good|got it|lol|haha|👍|😂)[! .]*",
                value,
            ):
                answer = (
                    "Anything you’d like to add while you’re here?"
                    if prior == 1
                    else ""
                )
    body = " ".join(filter(None, (intro, answer)))
    if len(body) > 240:
        # Prefer the complete answer when a long opening would exceed WhatsApp's permit.
        short = " ".join(filter(None, (rule.get("greeting", DEFAULT_GREETING), answer)))
        body = short if len(short) <= 240 else answer
    return body or None


def visitors(worker, rule):
    """Called under the UI lease. The bridge supplies no address to send to."""
    client = worker.transport.client
    result = client.call("/v1/away-inbox")
    if (
        result.get("account") != worker.account
        or result.get("revision") != rule["revision"]
    ):
        raise AssistantError("away_inbox_unavailable")
    sent = 0
    for turn in result["turns"]:
        current = away.active(worker, None)
        if (
            not current
            or current["revision"] != rule["revision"]
            or not worker.ready()
            or worker.store.controls()["paused"]
        ):
            break
        stamp = instant(turn["timestamp"])
        if stamp < away.start_time(rule):
            continue
        texts = turn["texts"]
        opted_out = any(triage(t) == "opt_out" for t in texts)
        if opted_out:
            body = None
        elif worker.away_notice_only:
            # Unenrolled senders never enter the ordinary conversation pipeline.
            if (
                turn["prior"] != 0
                or not texts
                or not eligible_text(rule, texts[-1], group=turn["group"])
            ):
                continue
            body = opening(rule, group=turn["group"])
        else:
            body = reply(rule, texts, group=turn["group"], prior=turn["prior"])
        if not opted_out and (
            owner_facts.requested(" ".join(texts))
            or (body and owner_facts.unresolved(body))
        ):
            continue
        if not body and not opted_out:
            continue
        nonce = secrets.token_hex(16)
        if worker.away_notice_only and not opted_out:
            if not away.claim_visitor(worker, rule, turn["key"], turn["target"], nonce):
                continue
        response = client.call(
            "/v1/away-reply",
            data={
                "account": worker.account,
                "key": turn["key"],
                "target": turn["target"],
                "revision": rule["revision"],
                "expires": int((worker.epoch() + 15) * 1000),
                "nonce": nonce,
                "body": body or "",
                "optout": opted_out,
            },
        )
        status = response.get("status")
        if status == "sent" and response.get("nonce") == nonce:
            if worker.away_notice_only and not opted_out:
                worker.store.append("global", "away_visitor_verified", {"nonce": nonce})
            sent += 1
        elif (
            worker.away_notice_only
            and not opted_out
            and status == "not_started"
            and response.get("code")
            in {"away_context_changed", "group_unavailable", "away_limit"}
        ):
            worker.store.append("global", "away_visitor_not_started", {"nonce": nonce})
        elif status == "uncertain":
            worker.store.append("global", "away_delivery_uncertain", {"nonce": nonce})
    return sent
