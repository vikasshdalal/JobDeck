"""Reusable recipient names and numbers for the two local dashboard accounts."""

import fcntl
import os
import re

from .live_cli import read_private, write_private

from .store import open_private
from .types import AssistantError


def contact_fields(data):
    label, address = data.get("label"), data.get("address")
    if (
        not isinstance(label, str)
        or not 1 <= len(label.strip()) <= 80
        or any(ord(c) < 32 for c in label)
    ):
        raise AssistantError("invalid_contact_name")
    if not isinstance(address, str) or not re.fullmatch(r"\+[1-9][0-9]{7,14}", address):
        raise AssistantError("international_phone_required")
    return {"label": label.strip(), "address": address}


def saved(project):
    path = project / ".private/contact-book.json"
    return read_private(path) if path.exists() else {}


def save(project, data):
    contact = contact_fields(data)
    root = project / ".private"
    with os.fdopen(
        open_private(root / "contact-book.lock", write=True, create=True), "r+b"
    ) as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        book = saved(project)
        book[contact["address"]] = contact["label"]
        write_private(root / "contact-book.json", book)
    return contact


def sync(worker, project, current):
    result = worker.transport.client.call("/v1/contacts", data={})
    rows = result.get("contacts")
    if result.get("account") != worker.account or not isinstance(rows, dict):
        raise AssistantError("linked_contacts_unavailable")
    book = {}
    for phone, name in rows.items():
        if phone == worker.account:
            continue
        item = contact_fields({"label": name, "address": phone})
        book[phone] = item["label"]
    path = worker.store.root / "linked-contacts.json"
    if not book and path.exists():
        raise AssistantError("no_linked_contacts_returned_previous_list_kept")
    write_private(path, {"account": worker.account, "contacts": book})
    return {
        "count": len(book),
        "fresh": result.get("fresh") is True,
        "contacts": directory(project, current),
    }


def directory(project, current):
    """Only directory and enrollment metadata belongs in the shared picker."""
    choices = saved(project)
    second = project / ".private/second-account"
    for workspace in (second, project) if current == 2 else (project, second):
        identity = workspace / ".setup/identity-observations.json"
        if not identity.exists():
            continue
        root = workspace / ".private"
        scope_path, settings_path = root / "scope.json", root / "control-settings.json"
        scope = read_private(scope_path) if scope_path.exists() else {}
        settings = read_private(settings_path) if settings_path.exists() else {}
        entries = [
            (item["observed_address"], item["display_label"])
            for item in read_private(identity).get("contacts", [])
        ]
        entries.extend(
            (scope["contacts"][cid]["address"], item["label"])
            for cid, item in scope.get("enrollments", {}).items()
        )
        entries.extend(
            (item["address"], item["label"])
            for item in settings.get("requested_contacts", [])
        )
        for address, label in entries:
            if re.fullmatch(r"\+[1-9][0-9]{7,14}", address):
                choices.setdefault(address, label)
    local = second if current == 2 else project
    snapshot = local / ".private/linked-contacts.json"
    observation = local / ".setup/identity-observations.json"
    if snapshot.exists() and observation.exists():
        book = read_private(snapshot)
        if book["account"] == read_private(observation)["observed_sending_account"]:
            for number, name in book["contacts"].items():
                choices.setdefault(number, name)
    return [
        {"address": number, "label": name}
        for number, name in sorted(
            choices.items(), key=lambda item: (item[1].casefold(), item[0])
        )
    ]
