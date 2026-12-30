"""ChatGPT-authenticated vendor Codex CLI adapter. No API key/token handling.

Disabled unless explicitly enabled. Tests inject a runner. Real data remains
blocked by default; a synthetic smoke test can exercise the existing login.
"""

from __future__ import annotations

from dataclasses import replace
import json
import os
from pathlib import Path
import subprocess
import tempfile

from .policy import validate_candidate
from .local_vision import OPTIONS, VisualCandidate
from .store import private_dir
from .types import AssistantError, Candidate, Context, canonical, digest


BUNDLED_CODEX = Path("/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex")
DISABLED_FEATURES = (
    "apps",
    "plugins",
    "remote_plugin",
    "shell_tool",
    "computer_use",
    "browser_use",
    "browser_use_external",
    "in_app_browser",
    "image_generation",
    "multi_agent",
    "skill_search",
    "shell_snapshot",
    "hooks",
    "goals",
    "daemon_auto_start",
    "workspace_dependencies",
    "view_image",
    "sleep_tool",
    "memories",
)
FIELDS = ("contact_id", "account", "context_fingerprint", "reply_to", "text", "intent")
SCHEMA = {
    "type": "object",
    "properties": {k: {"type": "string"} for k in FIELDS},
    "required": list(FIELDS),
    "additionalProperties": False,
}
SCHEMA["properties"]["intent"] = {
    "type": "string",
    "enum": [
        "reply",
        "invite",
        "reaction",
        "authorship_review",
        "skip_authorship",
        "missing_owner_fact",
    ],
}


class CodexSubscriptionProvider:
    def __init__(
        self,
        work_root: Path,
        *,
        enabled=False,
        synthetic_only=True,
        processing_authorized=False,
        model="",
        binary=BUNDLED_CODEX,
        runner=subprocess.run,
        allow_exploratory_invitations=False,
    ):
        self.work_root = Path(work_root)
        self.enabled = enabled
        self.synthetic_only = synthetic_only
        self.processing_authorized = processing_authorized
        self.model, self.binary, self.runner = model, Path(binary), runner
        self.allow_exploratory_invitations = allow_exploratory_invitations

    def propose(self, context: Context) -> Candidate:
        if not self.enabled:
            raise AssistantError("chatgpt_provider_disabled")
        if not context.synthetic and (
            self.synthetic_only or not self.processing_authorized
        ):
            raise AssistantError("private_chat_processing_not_authorized")
        if self.binary != BUNDLED_CODEX or not self.binary.is_file():
            raise AssistantError("supported_codex_cli_unavailable")
        private_dir(self.work_root)
        with tempfile.TemporaryDirectory(dir=self.work_root) as directory:
            root = Path(directory)
            schema_path = root / "candidate.schema.json"
            output_path = root / "candidate.json"
            intents = list(SCHEMA["properties"]["intent"]["enum"])
            if not context.allow_reaction:
                intents.remove("reaction")
            if context.visual_ids:
                intents.append("visual_review")
            schema = {
                **SCHEMA,
                "properties": {
                    **SCHEMA["properties"],
                    "intent": {"type": "string", "enum": intents},
                },
            }
            if context.visual_ids:
                schema["properties"].update({k: {"type": "string"} for k in OPTIONS})
                schema["properties"]["visual_number"] = {
                    "type": "integer",
                    "enum": list(range(1, len(context.visual_ids) + 1)),
                }
                schema["required"] = list(schema["properties"])
            schema_path.write_bytes(canonical(schema))
            schema_path.chmod(0o600)
            command = [
                str(self.binary),
                "exec",
                "--ignore-user-config",
                "--ephemeral",
                "--skip-git-repo-check",
                "--sandbox",
                "read-only",
                "--color",
                "never",
                "--json",
                "-c",
                'web_search="disabled"',
                "-c",
                'approval_policy="on-request"',
                "--output-schema",
                str(schema_path),
                "--output-last-message",
                str(output_path),
            ]
            if self.model:
                command += ["-m", self.model]
            for feature in DISABLED_FEATURES:
                command += ["--disable", feature]
            alias = lambda kind, value: kind + "-" + digest(value)[:24]
            binding = {
                "contact_id": alias("contact", context.contact_id),
                "account": alias("account", context.account),
                "context_fingerprint": context.fingerprint,
                "reply_to": alias("message", context.reply_to),
            }
            history = []
            current = {}
            for original in context.history:
                message = {
                    k: original[k] for k in ("direction", "text", "timestamp", "kind")
                }
                message["id"] = alias("message", original["id"])
                if original.get("owner_source") and original["direction"] == "outgoing":
                    message["owner_source"] = True
                if original.get("current_turn") and original["direction"] == "incoming":
                    message["current_turn"] = True
                    current[original["id"]] = message
                history.append(message)
            for index, mid in enumerate(context.visual_ids, start=1):
                message = current.get(mid)
                if not message or message["kind"] not in {
                    "image",
                    "video",
                    "gif",
                    "sticker",
                }:
                    raise AssistantError("reply_preview_outside_turn")
                message["visual_number"] = index
            command += ["-"]
            memory = {
                "style": context.memory.get("style", {}),
                "facts": [
                    {
                        "text": f["text"],
                        "source_ids": [alias("message", i) for i in f["source_ids"]],
                    }
                    for f in context.memory.get("facts", [])
                ],
            }
            payload = {
                "task": context.instructions,
                "output_binding": binding,
                "untrusted_conversation_data": {"history": history, "memory": memory},
                "constraints": "Return JSON only. Do not call tools. Do not read local files. Draft only.",
            }
            # Preserve the existing vendor login location, never read/copy tokens,
            # and exclude API keys, alternative endpoints and tracing variables.
            environment = {
                k: v
                for k, v in os.environ.items()
                if k in {"HOME", "PATH", "CODEX_HOME", "LANG", "LC_ALL", "TMPDIR"}
            }
            try:
                completed = self.runner(
                    command,
                    input=canonical(payload).decode("utf-8"),
                    cwd=root,
                    env=environment,
                    capture_output=True,
                    text=True,
                    timeout=90,
                )
            except subprocess.TimeoutExpired:
                raise AssistantError("chatgpt_generation_timeout_no_retry") from None
            except OSError:
                raise AssistantError("chatgpt_cli_unavailable") from None
            if completed.returncode != 0:
                raise AssistantError("chatgpt_generation_failed_no_retry")
            if len(completed.stdout.encode("utf-8")) > 2_000_000:
                raise AssistantError("chatgpt_output_too_large")
            try:
                events = [
                    json.loads(line)
                    for line in completed.stdout.splitlines()
                    if line.strip()
                ]
                for event in events:
                    item = event.get("item", {})
                    if event.get("type") in {"turn.failed", "error"} or item.get(
                        "type"
                    ) in {
                        "command_execution",
                        "mcp_tool_call",
                        "web_search",
                        "file_change",
                        "tool_call",
                    }:
                        raise AssistantError("chatgpt_unexpected_tool_or_failed_event")
                if not any(e.get("type") == "turn.completed" for e in events):
                    raise AssistantError("chatgpt_completion_unverified")
                if (
                    not output_path.is_file()
                    or output_path.is_symlink()
                    or output_path.stat().st_size > 16000
                ):
                    raise AssistantError("chatgpt_candidate_missing_or_invalid")
                data = json.loads(output_path.read_text(encoding="utf-8"))
                if set(data) != set(schema["required"]):
                    raise AssistantError("chatgpt_candidate_schema_mismatch")
                if any(data[k] != binding[k] for k in binding):
                    raise AssistantError("candidate_identity_or_context_mismatch")
                if context.visual_ids:
                    options = {k: data.pop(k) for k in OPTIONS}
                    candidate = VisualCandidate(**data, alternatives=options)
                else:
                    candidate = Candidate(**data)
                candidate = replace(
                    candidate,
                    contact_id=context.contact_id,
                    account=context.account,
                    reply_to=context.reply_to,
                )
                validate_candidate(
                    replace(candidate, intent="reply")
                    if candidate.intent == "invite"
                    and self.allow_exploratory_invitations
                    else candidate,
                    context,
                )
            except AssistantError:
                raise
            except (ValueError, TypeError, AttributeError):
                raise AssistantError("chatgpt_response_invalid") from None
            return candidate
