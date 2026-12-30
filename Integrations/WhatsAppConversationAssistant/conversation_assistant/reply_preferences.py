"""Per-conversation web writer preferences saved in the existing contact journal."""

from .types import AssistantError


TONES = (
    "Flirty",
    "Respectful",
    "Playful",
    "Cute",
    "Romantic",
    "Professional",
    "Friendly",
    "Family",
    "Caring",
    "Supportive",
    "Empathetic",
    "Humorous",
    "Witty",
    "Confident",
    "Casual",
    "Formal",
    "Thoughtful",
    "Brief and direct",
    "Neutral",
    "Custom",
)


def preferences(events, default_limit):
    current = {
        "daily_limit": default_limit,
        "delay_seconds": 0,
        "learn_style": True,
        "revision": 0,
    }
    for event in events:
        if event["kind"] == "web_reply_preferences":
            current = {**event["payload"], "revision": event["sequence"]}
    return {
        "tones": {},
        "tone_note": "",
        "manual_voice": False,
        "voice_profile_id": "default",
        **current,
    }


def save_preferences(worker, data):
    cid = data.get("contact_id")
    if not isinstance(cid, str) or cid not in worker.identities:
        raise AssistantError("unknown_contact")
    limit, delay, learn = (
        data.get(k) for k in ("daily_limit", "delay_seconds", "learn_style")
    )
    if type(limit) != int or not 1 <= limit <= 1000:
        raise AssistantError("choose_a_daily_limit_between_1_and_1000")
    if type(delay) != int or not 0 <= delay <= 3600 or type(learn) != bool:
        raise AssistantError("invalid_reply_preferences")
    with worker.store.lock():
        previous = preferences(worker.store.events(cid), worker.contact_limit)
        if data.get("revision") != previous["revision"]:
            raise AssistantError("preferences_changed_reopen_settings")
        tones = data.get("tones", previous["tones"])
        note = data.get("tone_note", previous["tone_note"])
        manual_voice = data.get("manual_voice", previous["manual_voice"])
        if type(manual_voice) != bool:
            raise AssistantError("invalid_manual_voice_preference")
        voice_id = data.get("voice_profile_id", previous["voice_profile_id"])
        from . import voice_profiles

        if not isinstance(voice_id, str) or (
            voice_id not in {"default", "none"}
            and not voice_profiles.selected(worker, voice_id)
        ):
            raise AssistantError("choose_an_existing_voice_profile")
        if not isinstance(tones, dict) or any(
            k not in TONES or type(v) != int or not 1 <= v <= 3
            for k, v in tones.items()
        ):
            raise AssistantError("invalid_contact_tone")
        if not isinstance(note, str) or len(note) > 800:
            raise AssistantError("tone_note_must_be_under_800_characters")
        worker.store._append(
            cid,
            "web_reply_preferences",
            {
                "daily_limit": limit,
                "delay_seconds": delay,
                "learn_style": learn,
                "tones": tones,
                "tone_note": note.strip(),
                "manual_voice": manual_voice,
                "voice_profile_id": voice_id,
            },
        )
    return {"status": "reply_preferences_saved"}
