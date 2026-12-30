"""Local-only analysis. The text provider receives no pixels or observations."""

from dataclasses import dataclass, field, replace
import base64
import json
import re
import subprocess

from .account_profile import SOURCE
from .types import Candidate, AssistantError
from .policy import VisualReview, validate_candidate

BINARY = SOURCE / ".tools/local-visual"
OPTIONS = ("if_color", "if_smile", "if_subject")


@dataclass(frozen=True)
class VisualCandidate(Candidate):
    # All variants are hypothetical. Choose and validate only on this Mac.
    visual_number: int = 0
    alternatives: dict = field(default_factory=dict, repr=False)


def observe(jpegs):
    """Order matches visual_number, starting at 1. Fail to text-only processing."""
    if not 1 <= len(jpegs) <= 4:
        return []
    try:
        result = subprocess.run(
            [str(BINARY)],
            input=json.dumps(
                [base64.b64encode(j).decode("ascii") for j in jpegs]
            ).encode("ascii"),
            env={"PATH": "/usr/bin:/bin"},
            timeout=12,
            capture_output=True,
            check=True,
        )
        observations = json.loads(result.stdout)
        if not isinstance(observations, list) or len(observations) != len(jpegs):
            return []
        for item in observations:
            if (
                not isinstance(item, dict)
                or type(item.get("review")) is not bool
                or type(item.get("smile")) is not bool
                or not all(
                    re.fullmatch(r"[a-z ]{0,28}", item[k]) for k in ("subject", "color")
                )
            ):
                return []
    except (OSError, subprocess.SubprocessError, ValueError, TypeError, KeyError):
        return []
    if any(item["review"] for item in observations):
        raise VisualReview("sensitive_visual_needs_owner")
    return observations


def select(candidate, context, observations):
    """Use only supported substitutions. Never send an unresolved template."""
    if not isinstance(candidate, VisualCandidate):
        return candidate
    default = replace(candidate, alternatives={})
    if any(k in default.text for k in ("{{", "}}", "{color}", "{subject}")):
        raise AssistantError("invalid_visual_fallback")
    if (
        candidate.intent != "reply"
        or type(candidate.visual_number) is not int
        or not 1 <= candidate.visual_number <= len(observations)
    ):
        return default
    item = observations[candidate.visual_number - 1]
    for key in ("color", "smile", "subject"):
        value = item[key]
        template = candidate.alternatives.get("if_" + key)
        if not value or not isinstance(template, str) or not template.strip():
            continue
        if key != "smile":
            tag = "{{" + key + "}}"
            if template.count(tag) != 1:
                continue
            template = template.replace(tag, value)
        if "{" in template or "}" in template:
            continue
        chosen = replace(default, text=template.strip())
        try:
            validate_candidate(chosen, context)
        except AssistantError:
            continue
        return chosen
    return default
