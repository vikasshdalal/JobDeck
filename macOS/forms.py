"""Package only reviewed, static interaction code. Never package user state."""

import re
import shutil
from pathlib import Path

SRC = Path(__file__).resolve().parent
SERVICES = SRC.parent / "Integrations"
ASSISTANT = (
    SERVICES / "WhatsAppConversationAssistant/conversation_assistant/control_web"
)
SCHEDULER = SERVICES / "WhatsAppScheduler/static"


def prepare(name, body, queue):
    if queue:
        body = body.replace(
            "crypto.randomUUID().replaceAll('-','')",
            "Array.from(crypto.getRandomValues(new Uint8Array(16)),b=>b.toString(16).padStart(2,'0')).join('')",
        )
        body = body.replace('href="jobdeck://open"', 'href="jdlocal://primary/"')
    body = body.replace("http://127.0.0.1:8768", "jdlocal://primary").replace(
        "http://127.0.0.1:8771", "jdlocal://second"
    )
    body = body.replace("location.port === '8768'", "location.hostname === 'primary'")
    body = body.replace("location.port==='8771'", "location.hostname==='second'")
    body = body.replace("navigator.clipboard.writeText(", "window.jobdeckCopy(")
    if not queue and name == "index.html":
        anchor = '<div class="search-row"><input id="search"'
        if body.count(anchor) != 1:
            raise ValueError("Conversation search bar changed")
        body = body.replace(anchor, '<div class="search-row"><button type="button" '
                            'id="ask-composer" class="primary" disabled>Ask assistant</button>'
                            '<input id="search"')
    if not queue and name == "app.js":
        anchor = "function renderStatus(){const data=state.data;"
        if body.count(anchor) != 1:
            raise ValueError("Conversation controls changed")
        body = body.replace(anchor, anchor + """
        $('ask-composer').disabled=!data.contacts.some(c=>c.id===state.contact && c.enrollment!=='pending');
        """)
        body += """
        $('ask-composer').onclick=async()=>{
          if(!state.contact || $('ask-composer').disabled) return;
          try {
            await window.webkit.messageHandlers.jobdeck.postMessage({path:'compose',contact:state.contact});
          } catch { toast('Reopen the conversation to start a draft.'); }
        };
        """
        start = body.index("const blob=new Blob(")
        end = body.index("};let searchTimer", start)
        body = (
            body[:start]
            + """window.jobdeckExport(JSON.stringify({contact:state.contact,
            coverage:state.history.coverage,messages:state.history.messages},null,2))
            .catch(()=>toast('Unable to export this history.'));"""
            + body[end:]
        )
    if name.endswith(".html"):
        body = body.replace(
            "<head>",
            """<head><meta http-equiv="Content-Security-Policy"
            content="default-src 'none'; script-src jdlocal:; style-src jdlocal:; img-src jdlocal: data:;
                     connect-src 'none'; frame-src 'none'; base-uri 'none'; form-action 'none'">
            <script src="/bridge.js"></script>""",
        )
        body = body.replace(
            "</head>", '<link rel="stylesheet" href="/deck.css"></head>'
        )
    for old, new in [
        ("web replies", "automatic replies"),
        ("Web replies", "Automatic replies"),
        ("web assistant", "conversation assistant"),
        ("web dashboard", "Jobdeck"),
    ]:
        body = body.replace(old, new)
    if re.search(r"127\.0\.0\.1:(8767|8768|8771)", body):
        raise ValueError("Unmigrated URL in " + name)
    return body


def package(resources):
    shutil.copyfile(SRC / "communication.py", resources / "communication.py")
    for folder, source in [("account", ASSISTANT), ("queue", SCHEDULER)]:
        dest = resources / "Controls" / folder
        dest.mkdir(parents=True)
        names = ["app.js", "index.html", "style.css"]
        if folder == "account":
            names += [
                "local_api.js",
                "pair.js",
                "pair.html",
                "away.js",
                "away.html",
                "accounts.js",
                "accounts.html",
            ]
        for name in names:
            (dest / name).write_text(
                prepare(name, (source / name).read_text(), folder == "queue")
            )
        for name in ["bridge.js", "deck.css"]:
            shutil.copyfile(SRC / name, dest / name)
