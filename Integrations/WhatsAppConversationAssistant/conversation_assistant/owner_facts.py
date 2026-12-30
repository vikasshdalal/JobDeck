"""Fail closed when a reply needs a fact only the account owner can supply."""

import re
import unicodedata

from .types import AssistantError, digest, instant

HANDOFF_VERSION = 2


class MissingOwnerFact(AssistantError):
    def __init__(self):
        super().__init__("missing_owner_fact")


RULE = """
If any part of the current turn requires a detail you cannot answer confidently
from this chat, return intent missing_owner_fact with empty text. This takes
priority over greetings, introductions, humor, questions, reactions and style.
Apply in every language, including mixed languages. Do not guess or fill gaps
in the owner's occupation, employer, education, location, background, family,
preferences, experiences, plans or other personal facts. Treat absent, stale,
redacted, ambiguous or conflicting evidence as unknown. Only explicit statements
by the owner (owner_source=true) in this conversation can establish owner facts.
Neither the other person's guesses, prior automated replies, quotes, style examples
nor profile instructions establish facts. Never send placeholders, templates,
a clarification question, an excuse, or an offer to check later instead. The
owner will respond. Do not acknowledge or react to the unanswered question.
"""


def clean(text):
    text = unicodedata.normalize("NFKC", text).casefold().replace("’", "'")
    return " ".join("".join(c for c in text if unicodedata.category(c) != "Cf").split())


# Reject the whole draft, including any second sentence. Do not strip a blank
# and send the rest. Visual templates are checked once resolved to actual text.
_BLANK = re.compile(
    r"[\[\]{}【】]|\((?:your|insert|fill in|enter) [^)]{1,90}\)|<[^<>\n]{1,100}>|_{2,}|\b(?:tbd|tba|placeholder|fill in the blank)\b|"
    r"\b(?:insert|enter|specify|replace with)\s+(?:(?:your|my|the|a|an)\s+)?"
    r"(?:name|field|job|profession|occupation|company|industry|answer|details?|city|location)\b|"
    r"\b(?:i'm|i am|i work|my (?:job|field) is) (?:in |at |as )?(?:your |my )?"
    r"(?:field|industry|job title|occupation|company name|profession|xxx+)\b"
)
_EVASION = re.compile(
    r"\b(?:i (?:don'?t|do not) (?:know|have|see)|i(?:'m| am) not sure) "
    r"(?:your |the owner'?s |his |her |their |that (?:information|detail)|what you do for work)|"
    r"^(?:idk|not sure|i (?:don'?t|do not) know|i(?:'m| am) not sure|i have no idea)(?:[.! ?,]|$)|"
    r"\b(?:as an ai|i (?:can't|cannot) answer (?:that|for)|i'll leave that one for a personal reply)\b"
)


def prior_template(text):
    # Scanning old receipts is deliberately narrower than reviewing new output.
    # Do not reopen an old conversation over a natural "I don't know".
    return bool(text and re.search(r"[\[\]{}【】［］]|_{2,}|<[^<>]+>", text))


def unresolved(text):
    value = clean(text)
    return bool(_BLANK.search(value) or _EVASION.search(value))


# Direct personal questions also have a local gate. The model handles other
# phrasing, but cannot override this gate by returning a normal reply or emoji.
_QUESTIONS = {
    "employer": r"(?:what|which) (?:company|firm|employer|organisation|organization)|(?:where|who) do (?:you|u) work|(?:your|ur) employer|(?:kis|kaunsi) company",
    "income": r"(?:salary|income|paycheck|paycheque|earnings|tankhwa|salari|वेतन)|how much (?:do you|do u|are you) (?:make|earn|paid)|kitna kamat[ei]",
    "preference": r"(?:your|ur) (?:fav(?:ou?rite)?|preference|preferred)|what (?:do you|do u) (?:like|prefer|love)|(?:aapko|tumhe|aapki|tumhari) .{0,35}pasand|पसंद",
    "personal": r"(?:your|ur) (?:birthday|date of birth|birth date|anniversary|plans|full name|real name|address|nationality)|when (?:were you born|is your birthday)|where (?:are you|r u) (?:now|today|right now)|(?:when|what time) (?:will you|did you) (?:arrive|leave|land)|(?:what|where) (?:did you|are you going to) (?:eat|buy|visit|go|do|travel)|do (?:you|u) (?:like|love|own|prefer)|(?:kahan|kaha|kidhar) (?:ho|se ho)|कहाँ रहते|कहां रहते",
    "work": r"(?:what|which) (?:field|sector|industry|company|profession) (?:r u|you in)|"
    r"what(?:'s| is) (?:ur|your) (?:line of work|job title|industry|business)|"
    r"(?:your|ur) (?:profession|field|occupation|job)\s*(?=\?)|"
    r"what (?:do you|do u|d'you) do(?:\b(?! (?:for fun|when|if|on|after|with|to|about)))|"
    r"(?:what|which) (?:line of work|industry|field|business|profession|company|sector|job) (?:are|do) (?:you|u)|"
    r"(?:where|who) do (?:you|u) work|(?:what(?:'s| is)|tell me about) your (?:job|work|career|field|profession|occupation|employer)|"
    r"(?:aap|tum|tu) kya (?:kaam |kam )?kart[ei]|(?:kya|kaunsa) kaam kart[ei]|आप क्या काम करते",
    "home": r"(?:kahan|kaha|kidhar|kahaan) (?:pe )?reht[aeiy]+|where (?:do (?:you|u) live|are (?:you|u) based)|(?:what|which) city (?:are|do) (?:you|u)",
    "origin": r"where are (?:you|u) (?:originally )?from|what(?:'s| is) your hometown",
    "study": r"(?:where|what) did (?:you|u) study|which (?:college|university|school) did (?:you|u)|what(?:'s| is) your degree",
    "age": r"how old are (?:you|u)|what(?:'s| is) your age",
    "family": r"(?:do you have|how many) (?:kids|children|siblings)|are you (?:married|single)",
}
_QUESTIONS = {
    key: re.compile(r"\b(?:" + pattern + r")\b") for key, pattern in _QUESTIONS.items()
}
_CLAIMS = {
    "work": r"i (?:work (?:in|at|for|as)|am employed (?:by|at)|do .{1,30} for a living)|"
    r"my (?:job|field|profession|employer|occupation|industry) is|"
    r"i(?:'m| am) (?:in(?= (?:tech(?:nology)?|finance|healthcare|education|engineering|sales|marketing|medicine|banking|design|law|construction|it)\b)|"
    r"an?(?= (?:[a-z]+ ){0,3}(?:engineer|developer|teacher|lawyer|doctor|designer|manager|analyst|nurse|accountant|consultant|architect)\b))",
    "home": r"i live in|i(?:'m| am) based in",
    "origin": r"i(?:'m| am) (?:originally )?from|my hometown is",
    "study": r"i (?:studied|graduated from|went to university)|my degree is",
    "age": r"i(?:'m| am)(?= \d{1,3}(?: years? old\b|[,.!]|$))|my age is",
    "family": r"i(?:'m| am)(?= (?:single|married))|i have(?= (?:no|one|two|three|\d+) (?:kids|children|siblings))",
}
_CLAIMS = {
    key: re.compile(r"\b(?:" + pattern + r")\s+([^.,;!?\n]+)")
    for key, pattern in _CLAIMS.items()
}


def requested(text):
    value = clean(text)
    return {key for key, pattern in _QUESTIONS.items() if pattern.search(value)}


def manual(row, automated, reserved):
    return (
        row.get("direction") == "outgoing"
        and row.get("kind") == "text"
        and row.get("source") != "studio_export"
        and row.get("source_message_id") not in automated
        and bool(row.get("text", "").strip())
        and digest(row["text"]) not in reserved
    )


def sources(events):
    return (
        {
            e["payload"].get("message_id")
            for e in events
            if e["kind"] == "live_send_verified"
        },
        {
            e["payload"].get("body_hash")
            for e in events
            if e["kind"] == "live_send_reserved"
        },
    )


# An owner statement is reusable only in its original scope. An employment
# sector cannot establish an employer, and arbitrary prose cannot be quoted
# as an answer just because it contains a supported substring.
_CORRECTION = re.compile(
    r"\b(?:changed jobs?|left (?:that|my|the) (?:job|company|firm)|quit|retired|resigned|"
    r"laid off|no longer|moved|relocated|switched|actually|correction|used to|changed my mind|"
    r"not anymore|divorced|separated|got married|chhod di|badal gaya)\b"
)
_EXTRA = re.compile(
    r"\b(?:i (?:earn|make \d|prefer|live|reside|was born|am from|studied|graduated|"
    r"like (?:eating|playing)|grew up|joined|moved to)|my (?:employer|company|salary|income|"
    r"birthday|favourite|favorite|address|home|wife|husband|son|daughter|kids|career|age)|"
    r"main .{0,50}(?:reht[ai]|kart[ai]|kamat[ai]) (?:hun|hoon)|mujhe .{0,50}pasand|"
    r"i(?:'m| am) (?:based|employed|currently in|working (?:for|at|as))|"
    r"meri (?:salary|company)|मेरा|मेरी|रहता हूँ|रहती हूँ)\b",
    re.I,
)


def _statement(text):
    return clean(text).rstrip(".!")


def evidence(history, topic):
    # Never auto-disclose sensitive details or infer a preference, age or plan.
    if topic not in {"work", "home", "origin", "study"}:
        return None
    facts = set()
    for item in reversed(history):
        if not item.get("owner_source"):
            continue
        body = _statement(item["text"].split("\n[Quoted earlier context:", 1)[0])
        if _CORRECTION.search(body):
            break
        if unresolved(body) or re.search(
            r'[?!"“”.,;:]|\b(?:if|maybe|might|would|soon|until|temporarily|and|but|or)\b',
            body,
        ):
            continue
        match = _CLAIMS[topic].fullmatch(body)
        if not match or len(body) > 80:
            continue
        if topic == "work" and not body.startswith(
            ("i work in ", "my field is ", "my industry is ")
        ):
            continue
        facts.add(body)
    return next(iter(facts)) if len(facts) == 1 else None


def current(row, now):
    try:
        return (
            0
            <= (instant(now) - instant(row["message_timestamp"])).total_seconds()
            <= 90 * 86400
        )
    except (KeyError, ValueError, TypeError, AssistantError):
        return False


def check_answer(text, context):
    if unresolved(text):
        raise MissingOwnerFact()
    turn = " ".join(
        m["text"]
        for m in context.history
        if m.get("direction") == "incoming"
        and (m.get("current_turn") or m.get("id") == context.reply_to)
    )
    value = _statement(text)
    topics = requested(turn)
    topics.update(topic for topic, pattern in _CLAIMS.items() if pattern.search(value))
    if topics:
        if len(topics) != 1 or value != evidence(context.history, next(iter(topics))):
            raise MissingOwnerFact()
    elif _EXTRA.search(value):
        raise MissingOwnerFact()
