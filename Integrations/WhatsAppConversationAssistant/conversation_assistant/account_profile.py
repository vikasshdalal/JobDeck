"""Fixed, independent local services for the two WhatsApp account workspaces."""

import os
from pathlib import Path

SOURCE = Path(__file__).resolve().parents[1]
SECOND = os.environ.get("CONVERSATION_ACCOUNT") == "second"
SECOND_PROJECT = SOURCE / ".private/second-account"
PROJECT = SECOND_PROJECT if SECOND else SOURCE
SERVICE = "local.codex.whatsapp.conversations" + (".second" if SECOND else "")
BRIDGE_PORT = 8770 if SECOND else 8769
WEB_PORT = 8771 if SECOND else 8768
