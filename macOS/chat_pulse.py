"""Opt-in conversation statistics. No model, network, message excerpts or sending."""
from collections import Counter
from datetime import timedelta
import hashlib
import re
from statistics import median
import unicodedata

PREFERENCE = "jobdeck_chat_pulse"
GAP = timedelta(hours=6)
CUES = {
    "Warmth": r"❤|💕|🥰|🤗|😘|\b(?:miss you|hugs?|love you|yaad aa\w*)\b",
    "Playfulness": r"[😂🤣😜😆]|\b(?:haha\w*|hehe\w*|lol|lmao|mazaak|mazak|hahaha)\b",
    "Support": r"\b(?:take care|here for you|proud of you|feel better|you got this|khayal rakh\w*)\b",
    "Appreciation": r"[🙏]|\b(?:thanks?|thank you|appreciate|shukriya|dhanyavad)\b",
    "Frustration": r"😡|😤|\b(?:annoyed|angry|frustrated|upset|naraz|gussa)\b",
    "Making plans": r"\b(?:let's meet|shall we|can we meet|want to go|free this|milte hain|milna hai)\b",
}
TOPICS = {
    "Food & coffee": r"coffee|tea|chai|pizza|food|baking|cooking|restaurants?|brunch|dinner|lunch|khana",
    "Films & shows": r"movies?|films?|cinema|netflix|shows?|series|bollywood",
    "Music": r"music|songs?|concerts?|singing|guitar|gaane",
    "Travel": r"trips?|travel\w*|flights?|vacations?|beach\w*|holidays?|ghumna",
    "Books": r"books?|reading|novels?|poetry",
    "Sports & fitness": r"running|gym|yoga|cricket|soccer|football|tennis|workouts?|cycling",
    "Outdoors": r"hiking|nature|camping|gardening|mountains?|sunsets?",
    "Art & photos": r"photography|photos?|painting|drawing|pottery|art",
    "Games": r"games?|gaming|chess|puzzles?",
    "Pets": r"cats?|dogs?|puppies|kittens?|pets?",
}
_CUES = {k: re.compile(v) for k, v in CUES.items()}
_TOPICS = {k: re.compile(r"\b(?:" + v + r")\b") for k, v in TOPICS.items()}
# Only report a positive phrase when the speaker explicitly connects it to a topic.
_LIKES = {k: re.compile(
    r"\b(?:i (?:really |absolutely )?(?:love|enjoy|like|adore)|i'm into|my favou?rite is) "
    r"(?:(?:playing|watching|reading|listening to|drinking|eating|the|a|good) )?(?:" + v + r")\b"
    r"|\bmujhe (?:" + v + r") (?:bahut )?pasand (?:hai|hain)\b") for k, v in TOPICS.items()}
_SKIP_LIKE = re.compile(r"[?？]|\b(?:no|not|never|hate|used to|don't|dont|nahi|nahin|said|says|sarcasm|but)\b")
_QUESTION = re.compile(r"[?？]|\b(?:what|where|when|why|how|who|kya|kab|kaise|kaisi|kyun|kahan)\b")


def preference(events, binding):
    last = next((e for e in reversed(events) if e["kind"] == PREFERENCE), None)
    if not last:
        return False, 0
    p = last["payload"]
    return p.get("binding") == binding and p.get("enabled") is True, last["sequence"]


def request(model, api, cid, error, change=None):
    worker, _ = model.worker()
    identity = worker.identities.get(cid) if isinstance(cid, str) else None
    if not identity or api.is_group_address(identity.address):
        raise error("Choose a verified direct chat.")
    binding = hashlib.sha256("\0".join((identity.account, cid, identity.address)).encode()).hexdigest()
    if change is not None:
        if (set(change) != {"contact_id", "enabled", "revision", "binding"} or
                type(change["enabled"]) is not bool or type(change["revision"]) is not int
                or change["binding"] != binding):
            raise error("Reopen this chat before changing its settings.")
        with worker.store.lock():
            events = worker.store.events(cid)
            enabled, revision = preference(events, binding)
            if change["revision"] != revision:
                raise error("Settings changed. Refresh this chat.")
            if enabled != change["enabled"]:
                worker.store._append(cid, PREFERENCE, dict(enabled=change["enabled"], binding=binding))
    events = worker.store.events(cid)
    enabled, revision = preference(events, binding)
    result = dict(enabled=enabled, revision=revision, binding=binding)
    if enabled:
        records, version = api.captured_history(events)
        result["report"] = analyze(records, events, api.message_time, api.instant(worker.clock()), worker.zone)
        result["snapshot"] = version
    return result


def analyze(records, events, timestamp, now, zone):
    """Count latest message revisions only, in stable protocol-time order."""
    receipts = {e["payload"].get("message_id") for e in events if e["kind"] == "live_send_verified"}
    counts, cues, topics, likes = Counter(), Counter(), Counter(), Counter()
    rows, active = [], set()
    today = now.astimezone(zone).date()
    for mid, m in records.items():
        direction, kind = m.get("direction"), m.get("kind")
        if direction not in ("incoming", "outgoing"):
            continue
        if kind == "reaction":
            counts["reactions"] += int(direction == "incoming")
            continue
        if kind != "text" or not (m.get("text") or "").strip() or m.get("capture_reason") in (
                "view_once_message", "deleted", "revoked", "disappearing_retained"):
            continue
        role = "them" if direction == "incoming" else "assisted" if mid in receipts else "you"
        counts[role] += 1
        if role == "them":
            body = unicodedata.normalize("NFKC", m["text"]).casefold().replace("’", "'")
            body = " ".join(re.sub(r"https?://\S+", "", body).split())
            counts["questions"] += int(bool(_QUESTION.search(body)))
            for name, pattern in _CUES.items():
                if pattern.search(body):
                    cues[name] += 1
            for name, pattern in _TOPICS.items():
                if pattern.search(body):
                    topics[name] += 1
                    if not _SKIP_LIKE.search(body) and _LIKES[name].search(body):
                        likes[name] += 1
        at = timestamp(m)
        if not at or at > now:
            counts["untimed"] += 1
            continue
        rows.append((at, role))
        if role == "them":
            day = at.astimezone(zone).date()
            active.add(day)
            age = (today-day).days
            if age < 60:
                counts["recent" if age < 30 else "prior"] += 1
    rows.sort(key=lambda row: row[0])
    # Keep assisted sends as boundaries. Removing them would make a response to
    # an automatic greeting look like a spontaneous opening by the other person.
    sessions, turns = [], []
    for at, role in rows:
        if not turns or at-turns[-1][2] >= GAP:
            sessions.append([])
        elif role == turns[-1][0]:
            turns[-1][2] = at
            continue
        turn = [role, at, at]
        sessions[-1].append(turn)
        turns.append(turn)
    starts = [s[0][0] for s in sessions[1:] if s[0][0] != "assisted"]
    gaps, opportunities, exchanges, sustained = [], 0, 0, 0
    for session in sessions:
        # Only uninterrupted, unassisted stretches count towards depth.
        run = longest = 0
        for role, _, _ in session:
            run = 0 if role == "assisted" else run+1
            longest = max(longest, run)
        if longest >= 2:
            exchanges += 1
            sustained += int(longest >= 4)
    for i, (role, _, end) in enumerate(turns):
        if role != "you":
            continue
        following = turns[i+1] if i+1 < len(turns) else None
        if following and following[1]-end < GAP:
            if following[0] == "assisted":
                continue
            gaps.append((following[1]-end).total_seconds())
        elif now-end < GAP:
            continue
        opportunities += 1
    shared = len({at.astimezone(zone).date() for at, role in rows if role == "you"} & active)
    metrics = [
        ("Replies within 6h", len(gaps), opportunities, 35),
        ("They open after a break", starts.count("them"), len(starts), 25),
        ("Four or more turns", sustained, exchanges, 20),
        ("Two-way active days", shared, len(active), 20),
    ]
    enough = (len(active) >= 3 and len(starts) >= 3 and opportunities >= 5 and exchanges >= 3)
    score = round(sum(k/n*w for _, k, n, w in metrics)/10, 1) if enough else None
    signals = []
    if len(starts) >= 3:
        share = starts.count("them") / len(starts)
        signals.append("They often open" if share >= .65 else "You often open" if share <= .35 else "Shared initiative")
    if exchanges >= 3:
        signals.append("Extended exchanges" if sustained*2 >= exchanges else "Mostly short exchanges")
    if counts["them"] >= 10 and counts["questions"]*4 >= counts["them"]:
        signals.append("Frequent questions")
    return dict(
        records=len(records), counts=dict(counts), score=score, metrics=metrics,
        activeDays=len(active), sessions=len(sessions), signals=signals,
        first=rows[0][0].astimezone(zone).date().isoformat() if rows else None,
        last=rows[-1][0].astimezone(zone).date().isoformat() if rows else None,
        medianSeconds=round(median(gaps)) if gaps else None,
        cues=cues.most_common(), topics=topics.most_common(5), likes=likes.most_common(5),
        trendAvailable=bool(rows and (today-rows[0][0].astimezone(zone).date()).days >= 59),
    )
