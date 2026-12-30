"""Shared exact recipient/account identity contract."""

from dataclasses import dataclass
import re
from .types import AssistantError, valid_recipient_address


@dataclass(frozen=True)
class LiveIdentity:
    contact_id: str
    label: str
    account: str
    address: str
    account_labels: tuple[str, ...] = ()

    def validate(self):
        if not re.fullmatch(
            r"\+[1-9]\d{7,14}", self.account
        ) or not valid_recipient_address(self.address):
            raise AssistantError("invalid_live_phone_binding")
        if self.account == self.address or not self.label.strip():
            raise AssistantError("invalid_live_identity")
