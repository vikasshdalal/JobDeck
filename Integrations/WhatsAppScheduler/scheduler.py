"""Headless scheduler entry point. The native Mac app owns the controls."""

import os
from queue_store import Store, QueueError, Dispatcher
from headless_adapter import Headless


def adapter(store):
    if store.get_setting("execution_backend") != "headless":
        raise QueueError("Choose a verified headless recipient first.")
    return Headless(store)


def dispatcher(store):
    transport = adapter(store)

    def last_check():
        if store.get_setting("paused", True) or not store.execution_ready():
            raise QueueError("paused_or_disabled_before_send")
        transport.ready()

    transport.before_click = last_check
    return Dispatcher(store, transport, transport.ready)


if __name__ == "__main__":
    os.umask(0o077)
    store = Store()
    if not store.get_setting("paused", True) and store.execution_ready():
        dispatcher(store).tick()
