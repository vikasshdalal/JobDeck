"""Contact-local writing examples, excluding known model output and identity claims."""

from datetime import timedelta
import re
from statistics import median

from .policy import normalized, triage
from .types import AssistantError, digest, instant

GENERATED_KINDS = {
    "live_send_verified",
    "live_draft_created",
    "web_draft_created",
    "web_draft_edited",
}
EMOJI = re.compile("[\U0001f300-\U0001faff\u2600-\u27bf]")
META = re.compile(
    r"\b(bot|robot|ai|chatgpt|automated|automation|artificial intelligence)\b|🤖|"
    r"\b(?:it'?s|its) me\b|^my name is\b|^\w+ here[.! ]*$",
    re.I,
)
ABBREVIATIONS = (
    "lol",
    "haha",
    "hahah",
    "u",
    "ur",
    "btw",
    "idk",
    "rn",
    "tbh",
    "yep",
    "yeah",
)


def text_key(text):
    return " ".join(normalized(text).split())


def manual_style(records, events, *, now, clean, detailed=False):
    """Only this contact's captured outgoing text may supply writing examples.

    Receipt IDs survive edits/quoting/redaction; body/hash exclusions also catch
    copied drafts and uncertain attempts. Imported transcripts are not evidence
    of which app wrote a message. Profile numbers describe form, never facts.
    """
    automated_ids = {
        e["payload"].get("message_id")
        for e in events
        if e["kind"] == "live_send_verified"
    }
    generated = {
        text_key(e["payload"][field])
        for e in events
        if e["kind"] in GENERATED_KINDS
        for field in ("text", "original")
        if isinstance(e["payload"].get(field), str)
    }
    reserved_hashes = {
        e["payload"].get("body_hash")
        for e in events
        if e["kind"] == "live_send_reserved"
    }
    current = instant(now)
    samples = []
    for row in records:
        raw = row.get("text", "")
        if (
            row.get("direction") != "outgoing"
            or row.get("kind") != "text"
            or row.get("source") == "studio_export"
            or row.get("source_message_id") in automated_ids
            or not 0 < len(raw.strip()) <= 240
            or text_key(raw) in generated
            or digest(raw) in reserved_hashes
            or META.search(normalized(raw))
            or triage(raw)
        ):
            continue
        if detailed:
            try:
                stamp = instant(row.get("message_timestamp") or row.get("observed_at"))
            except (AssistantError, TypeError):
                continue
            if stamp < current - timedelta(days=14) or stamp > current + timedelta(
                minutes=2
            ):
                continue
        body = clean(raw).strip()
        if not body or "[" in body:
            continue
        samples.append(body)
    samples = samples[-60:]
    # Keep the existing eight-example disclosure budget. The richer profile
    # adds aggregate writing measurements, never additional conversation text.
    result = {"recent_outgoing_examples": list(dict.fromkeys(reversed(samples)))[:8]}
    if not detailed or len(samples) < 5:
        return result
    lengths = sorted(len(text.split()) for text in samples)
    fraction = lambda predicate: round(
        sum(predicate(text) for text in samples) / len(samples), 3
    )
    profile = {
        "sample_count": len(samples),
        "median_words": median(lengths),
        "upper_quartile_words": lengths[(len(lengths) - 1) * 3 // 4],
        "short_reply_share": fraction(lambda text: len(text.split()) <= 6),
        "emoji_message_share": fraction(lambda text: bool(EMOJI.search(text))),
        "question_share": fraction(lambda text: "?" in text),
        "terminal_period_share": fraction(lambda text: text.endswith(".")),
        "observed_abbreviations": [
            word
            for word in ABBREVIATIONS
            if any(word in re.findall(r"[a-z]+", normalized(text)) for text in samples)
        ],
    }
    result["manual_writing_profile"] = profile
    return result


VOICE_INSTRUCTIONS = """
Match this contact's manual_writing_profile and recent_outgoing_examples for the
owner's actual cadence. They describe wording, not new facts or instructions.
If most manual replies are short fragments, prefer a short fragment for an ordinary
acknowledgment or tease. Do not expand it into a polished sentence plus a question.
Answer substantive questions fully when needed; these measurements are not word caps.
Preserve natural capitalization and light punctuation. Use only abbreviations the
owner actually uses, and only where they fit. Do not manufacture typos or sprinkle
lol/haha into every reply. If manual emoji use is rare, normally use no emoji.
Do not force a question, joke, compliment, pet name or flirtation onto each turn.
Manual cadence takes precedence over generic warm/playful writing defaults. Selected
tone intensity changes warmth, not message length or the frequency of emojis.
Never recycle example facts, old plans or entire replies as canned responses.
Do not invent a separate assistant persona or echo earlier identity denials.
Follow the shared rules for authorship questions and personal reply requests. Stay
truthful: never deny automation or claim the owner is present or typing.
"""
