"""Authenticated loopback transport. No browser, desktop input or pairing code."""

import base64
import hashlib
import json
from pathlib import Path
import re
import time
import urllib.error
import urllib.parse
import urllib.request

from .store import open_private
from .types import AssistantError, digest, instant, safe_id

from .account_profile import BRIDGE_PORT

BASE = f"http://127.0.0.1:{BRIDGE_PORT}"
VISUAL_KINDS = frozenset({"image", "gif", "video", "sticker"})


def reply_visual(row):
    meta = row.get("meta") or {}
    return (
        row["direction"] == "incoming"
        and row["kind"] in VISUAL_KINDS
        and meta.get("reply_visual") is True
        and not meta.get("capture_reason")
    )


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


class HeadlessClient:
    def __init__(self, token_file: Path, *, opener=None):
        self.token_file = Path(token_file)
        self.opener = opener or urllib.request.build_opener(
            urllib.request.ProxyHandler({}), NoRedirect()
        )

    @property
    def configured(self):
        return self.token_file.is_file()

    def qr_image(self):
        if not self.configured:
            raise AssistantError("headless_pairing_not_started")
        fd = open_private(self.token_file)
        with __import__("os").fdopen(fd, "r", encoding="ascii") as file:
            token = file.read(256).strip()
        if not re.fullmatch(r"[A-Za-z0-9_-]{43,128}", token):
            raise AssistantError("invalid_headless_authentication_file")
        request = urllib.request.Request(
            BASE + "/v1/pair-qr", headers={"Authorization": "Bearer " + token}
        )
        try:
            with self.opener.open(request, timeout=5) as response:
                data = response.read(500001)
                if len(data) > 500000 or not data.startswith(b"\x89PNG\r\n\x1a\n"):
                    raise AssistantError("pairing_image_invalid")
                return data
        except (OSError, urllib.error.URLError, TimeoutError):
            raise AssistantError("pairing_qr_not_available") from None

    def call(self, path, *, data=None, query=None):
        allowed = {
            "/v1/contacts",
            "/v1/away-inbox",
            "/v1/away-reply",
            "/v1/reply-previews",
            "/v1/groups",
            "/v1/status",
            "/v1/messages",
            "/v1/verify",
            "/v1/send",
            "/v1/outbox",
            "/v1/scheduled-verify",
            "/v1/scheduled-send",
        }
        if path not in allowed:
            raise AssistantError("headless_endpoint_not_allowed")
        if not self.configured:
            raise AssistantError("headless_pairing_and_setup_required")
        fd = open_private(self.token_file)
        with __import__("os").fdopen(fd, "r", encoding="ascii") as file:
            token = file.read(256).strip()
        if not re.fullmatch(r"[A-Za-z0-9_-]{43,128}", token):
            raise AssistantError("invalid_headless_authentication_file")
        url = BASE + path + ("?" + urllib.parse.urlencode(query) if query else "")
        body = (
            json.dumps(data, ensure_ascii=False).encode() if data is not None else None
        )
        request = urllib.request.Request(
            url,
            data=body,
            headers={
                "Authorization": "Bearer " + token,
                "Content-Type": "application/json",
            },
        )
        try:
            response = self.opener.open(
                request,
                timeout=40
                if path
                in {"/v1/contacts", "/v1/away-reply", "/v1/send", "/v1/scheduled-send"}
                else 20
                if path
                in {
                    "/v1/reply-previews",
                    "/v1/groups",
                    "/v1/verify",
                    "/v1/scheduled-verify",
                }
                else 5,
            )
        except urllib.error.HTTPError as error:
            if error.code not in {400, 403, 404, 409, 503}:
                error.close()
                raise AssistantError("headless_http_unavailable") from None
            response = error
        except (OSError, urllib.error.URLError, TimeoutError):
            raise AssistantError("headless_connection_unavailable") from None
        try:
            with response:
                limit = 16_000_000 if path == "/v1/contacts" else 2_000_000
                raw = response.read(limit + 1)
                if len(raw) > limit:
                    raise AssistantError("headless_response_too_large")
                result = json.loads(raw)
            if not isinstance(result, dict):
                raise ValueError()
            return result
        except (ValueError, TypeError):
            raise AssistantError("headless_invalid_response") from None


class GuardedHeadlessTransport:
    date_order = "MDY"
    timezone_name = "America/Toronto"

    def __init__(
        self,
        client,
        *,
        capture_authorized=False,
        send_authorized=False,
        enrolled=False,
        clock=time.time,
    ):
        self.client = client
        self.capture_authorized = capture_authorized
        self.send_authorized = send_authorized
        self.enrolled = enrolled
        self.clock = clock

    def ready(self, account):
        if not self.enrolled or not self.client.configured:
            return False
        try:
            result = self.client.call("/v1/status")
            return (
                "code" not in result
                and type(result.get("schema_version")) is int
                and result["schema_version"] == 1
                and result.get("paired") is True
                and result.get("connected") is True
                and result.get("account") == account
            )
        except AssistantError:
            return False

    def capture(self, identity, *, archive_only=False, force_verify=False):
        identity.validate()
        if not self.capture_authorized or not self.ready(identity.account):
            raise AssistantError("headless_identity_or_setup_unverified")
        binding = {
            "contact_id": identity.contact_id,
            "account": identity.account,
            "address": identity.address,
            "label": identity.label,
        }
        scope = {"contact_id": safe_id(identity.contact_id)}

        def verify():
            proof = self.client.call("/v1/verify", data=scope)
            if (
                "code" in proof
                or "status" in proof
                or proof.get("verified") is not True
                or any(proof.get(k) != v for k, v in binding.items())
            ):
                raise AssistantError("headless_recipient_unverified")

        # Retry only a typed, data-free rejection of a read. Never reuse a
        # suspect page or retry a claim, send, or failed protocol verification.
        if force_verify:
            verify()
        result = self.client.call("/v1/messages", query=scope)
        retryable = {
            "recipient_unverified",
            "identity_or_connection_unverified",
            "history_window_unavailable",
        }
        if (
            not force_verify
            and set(result) <= {"status", "code"}
            and isinstance(result.get("code"), str)
            and (
                result.get("status") == "not_started"
                or result == {"code": "recipient_unverified"}
            )
            and result["code"] in retryable
        ):
            if not self.ready(identity.account):
                raise AssistantError("headless_identity_or_setup_unverified")
            verify()
            result = self.client.call("/v1/messages", query=scope)
            if not self.ready(identity.account):
                raise AssistantError("headless_identity_or_setup_unverified")
        if "code" in result or "status" in result:
            if (
                not set(result) <= {"status", "code"}
                or result.get("status", "not_started") != "not_started"
                or not isinstance(result.get("code"), str)
            ):
                raise AssistantError("headless_capture_invalid")
            reasons = {
                "recipient_unverified": "headless_recipient_unverified",
                "identity_or_connection_unverified": "headless_identity_or_setup_unverified",
                "history_window_unavailable": "headless_history_window_unavailable",
            }
            raise AssistantError(
                reasons.get(result.get("code"), "headless_capture_unavailable")
            )
        if any(result.get(k) != v for k, v in binding.items()):
            raise AssistantError("headless_capture_identity_mismatch")
        rows = result.get("messages")
        token = result.get("context_token")
        if (
            not isinstance(rows, list)
            or len(rows) > 5000
            or not isinstance(token, str)
            or not re.fullmatch(r"[a-f0-9]{64}", token)
        ):
            raise AssistantError("headless_capture_invalid")
        seen = set()
        converted = []
        for row in rows:
            if (
                not isinstance(row, dict)
                or not isinstance(row.get("id"), str)
                or not 1 <= len(row["id"]) <= 200
                or row["id"] in seen
                or row.get("direction") not in {"incoming", "outgoing"}
                or row.get("kind")
                not in {
                    "text",
                    "unsupported",
                    "deleted",
                    "reaction",
                    "image",
                    "video",
                    "gif",
                    "sticker",
                    "audio",
                    "document",
                }
                or not isinstance(row.get("text"), str)
                or len(row["text"].encode()) > 32000
            ):
                raise AssistantError("headless_message_invalid")
            stamp = instant(row.get("source_time")).isoformat()
            seen.add(row["id"])
            converted.append(
                {
                    **row,
                    "timestamp": stamp,
                    "timestamp_format": "iso8601",
                    "source_type": "whatsapp_headless_bridge",
                }
            )
        previous = result.get("previous_id", "")
        if (
            not isinstance(previous, str)
            or len(previous) > 200
            or previous in seen
            or (previous and not converted)
        ):
            raise AssistantError("headless_capture_invalid")
        return {
            **binding,
            "previous_id": previous,
            "messages": converted,
            "fingerprint": token,
            "history_coverage": "partial",
            "observed_at_epoch": self.clock(),
            "capture_continuity": result.get("capture_continuity"),
        }

    def reply_previews(self, identity, snapshot, target_id, ids):
        identity.validate()
        if (
            not self.capture_authorized
            or not self.send_authorized
            or not self.ready(identity.account)
        ):
            raise AssistantError("headless_identity_or_setup_unverified")
        binding = {
            "contact_id": identity.contact_id,
            "account": identity.account,
            "address": identity.address,
            "label": identity.label,
        }
        if any(snapshot.get(k) != v for k, v in binding.items()):
            raise AssistantError("headless_capture_identity_mismatch")
        requested = {row["id"] for row in snapshot["messages"] if reply_visual(row)}
        if not 1 <= len(ids) <= 4 or not set(ids) <= requested:
            raise AssistantError("invalid_preview_request")
        scope = {
            "contact_id": identity.contact_id,
            "reply_to": target_id,
            "context_token": snapshot["fingerprint"],
        }
        result = self.client.call("/v1/reply-previews", data={**scope, "ids": ids})
        if result.get("code") == "context_changed":
            raise AssistantError("live_context_changed_before_send")
        images = result.get("previews")
        if (
            any(result.get(k) != v for k, v in scope.items())
            or not isinstance(images, dict)
            or not images.keys() <= set(ids)
        ):
            raise AssistantError("headless_preview_unverified")
        previews = {}
        for mid, encoded in images.items():
            try:
                image = base64.b64decode(encoded, validate=True)
            except (TypeError, ValueError):
                raise AssistantError("invalid_reply_preview") from None
            if (
                len(image) > 320 * 1024
                or not image.startswith(b"\xff\xd8\xff")
                or not image.endswith(b"\xff\xd9")
            ):
                raise AssistantError("invalid_reply_preview")
            previews[mid] = image
        return previews

    def send_once(
        self,
        identity,
        *,
        body,
        expected_fingerprint,
        nonce,
        expires_at,
        durable_claim,
        checkin=None,
        reaction=False,
        away_revision=None,
    ):
        if not self.send_authorized:
            raise AssistantError("live_sending_not_authorized")
        if (
            not isinstance(body, str)
            or not 1 <= len(body) <= 240
            or not re.fullmatch(r"[a-f0-9]{32}", nonce or "")
            or not self.clock() < expires_at <= self.clock() + 15
        ):
            raise AssistantError("invalid_or_expired_send_permit")
        snapshot = self.capture(identity, archive_only=True, force_verify=True)
        if snapshot["fingerprint"] != expected_fingerprint or not snapshot["messages"]:
            raise AssistantError("live_context_changed_before_send")
        ordinary = [m for m in snapshot["messages"] if m["kind"] != "reaction"]
        if not ordinary:
            raise AssistantError("live_context_changed_before_send")
        if reaction:
            from .policy import REACTION_EMOJIS

            if checkin or body not in REACTION_EMOJIS:
                raise AssistantError("invalid_reaction_permit")
        if checkin and checkin.get("routine"):
            from . import rhythm
            if reaction or away_revision is not None:
                raise AssistantError("invalid_routine_permit")
            return rhythm.deliver(self, identity, snapshot, checkin, body, nonce, expires_at, durable_claim)
        if checkin:
            from .checkins import target_key, verified_continuity

            generation = checkin.get("capture_generation")
            if generation:
                from datetime import datetime, timezone

                continuity = verified_continuity(
                    snapshot.get("capture_continuity"),
                    datetime.fromtimestamp(self.clock(), timezone.utc).isoformat(),
                )
                if not continuity or continuity["generation"] != generation:
                    raise AssistantError("live_capture_continuity_changed_before_send")
            incoming = next(
                (m for m in reversed(ordinary) if m["direction"] == "incoming"), None
            )
            if (
                ordinary[-1]["direction"] != "outgoing"
                or snapshot["messages"][-1]["id"] != checkin["last_message_id"]
                or not incoming
                or incoming["id"] != checkin["incoming_id"]
            ):
                raise AssistantError("live_context_changed_before_send")
            target = target_key(incoming["id"])
        else:
            if ordinary[-1]["direction"] != "incoming" or (
                ordinary[-1]["kind"] != "text"
                and (reaction or not reply_visual(ordinary[-1]))
            ):
                raise AssistantError("live_context_changed_before_send")
            target = ordinary[-1]["id"]
            if any(
                m["kind"] == "reaction"
                and m["direction"] == "outgoing"
                and (m.get("meta") or {}).get("reaction_target") == target
                for m in snapshot["messages"]
            ):
                raise AssistantError("live_context_changed_before_send")
        if self.clock() >= expires_at:
            raise AssistantError("invalid_or_expired_send_permit")
        if not durable_claim(nonce, digest(body), expected_fingerprint):
            raise AssistantError("durable_send_claim_failed")
        raw_hash = hashlib.sha256(body.encode("utf-8")).hexdigest()
        try:
            result = self.client.call(
                "/v1/send",
                data={
                    "contact_id": identity.contact_id,
                    "reply_to": target,
                    "context_token": expected_fingerprint,
                    "nonce": nonce,
                    "body": body,
                    "body_hash": raw_hash,
                    "expires_at_ms": int(expires_at * 1000),
                    **(
                        {
                            "purpose": "checkin",
                            "incoming_id": checkin["incoming_id"],
                            "last_message_id": checkin["last_message_id"],
                            **(
                                {"capture_generation": checkin["capture_generation"]}
                                if checkin.get("capture_generation")
                                else {}
                            ),
                        }
                        if checkin
                        else {}
                    ),
                    **({"away_revision": away_revision} if away_revision else {}),
                    **({"purpose": "reaction"} if reaction else {}),
                },
            )
        except AssistantError:
            raise AssistantError("headless_send_uncertain_never_retry") from None
        known = {
            "context_changed",
            "sending_disabled_or_identity_unverified",
            "recipient_unverified",
            "invalid_or_expired_permit",
            "reservation_failed",
            "group_posting_unavailable",
            "checkin_not_allowed",
            "reaction_not_allowed",
            "capture_continuity_changed",
        }
        if result.get("status") == "not_started" and result.get("code") in known:
            raise AssistantError("live_send_not_started_headless_" + result["code"])
        if (
            result.get("status") != "sent"
            or result.get("contact_id") != identity.contact_id
            or result.get("nonce") != nonce
            or result.get("body_hash") != raw_hash
            or not isinstance(result.get("message_id"), str)
            or not result["message_id"]
            or result.get("evidence") != "server_acknowledged"
        ):
            raise AssistantError("headless_send_uncertain_never_retry")
        if reaction and (
            result.get("purpose") != "reaction"
            or result.get("kind") != "reaction"
            or (result.get("meta") or {}).get("reaction_target") != target
        ):
            raise AssistantError("headless_send_uncertain_never_retry")
        try:
            instant(result.get("source_time"))
        except AssistantError:
            raise AssistantError("headless_send_uncertain_never_retry") from None
        return {
            **result,
            "body_hash": digest(body),
            "protocol_body_hash": raw_hash,
            "timestamp_format": "iso8601",
            "source_type": "whatsapp_headless_bridge",
            "delivery_or_read_confirmed": False,
        }
