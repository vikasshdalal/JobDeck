# Jobdeck architecture

[README](../README.md) · [Setup](Setup.md) · [Development](Development.md) · [Security and data handling](../SECURITY.md)

**Scope** · Jobdeck 9.3 for Mac, the optional Pocket targets, the bundled job engine and the separate integrations in this repository. These maps describe the source distribution. A particular installation can have fewer services, model packs or grants.

[Logical map](#logical-map) · [Technical map](#technical-map) · [Request paths](#request-paths) · [Smart Home](#smart-home) · [Storage and lifetime](#storage-and-lifetime) · [Maintenance](#maintenance)

## Logical map

The Mac owns the interactive session. A source supplies readings, a feature interprets them and the interface presents a result or a review. Authority to change something depends on the feature. For example, asking about a robot can return a count. Docking one requires selecting the robot and approving a specific command.

[![Inputs converge on the Mac dashboard. Six feature groups lead to display, review or separately authorized execution.](images/architecture-logical.svg)](images/architecture-logical.svg)

### Who owns what

| Area | Responsibility and source entry points |
| --- | --- |
| App shell | [JobdeckApp](../macOS/App/Jobdeck.swift) creates the shared [Dashboard](../macOS/App/Model.swift). [LaunchSequence](../macOS/App/LaunchSequence.swift) coordinates startup readings and narration. [Nexus](../macOS/App/Nexus.swift) selects tools. |
| Signals and displays | [Pulse](../macOS/App/Pulse.swift) collects samples. [Mac history](../macOS/App/MacHistory.swift) summarizes trends. [Orbit](../macOS/App/Orbit.swift), [menu bar](../macOS/App/Widget.swift), [displays](../macOS/App/Display.swift) and [Flight Deck](Flight.md) present selected signals. The [screen saver](../macOS/Saver/) builds separately. |
| Jobs, operations and storage | [Job manager](../job_manager.py) owns schedule handling. [Workflows](../macOS/App/Workflow.swift), [Operations](Operations.md) and [Deep Clean](../macOS/App/DeepClean.swift) have their own review and verification rules. |
| Personal context | [Personal sources](../macOS/App/PersonalSources.swift), [Horizon](../macOS/App/Horizon.swift), [task planner](../macOS/App/TaskPlanner.swift) and [Chief of Staff](Chief.md) combine available commitments, timing, private memory and feedback. |
| Privacy and security | [Sentinel](../macOS/App/SentinelMonitor.swift) coordinates observations. [CareMonitor](../macOS/App/CareMonitor.swift) handles concealment. [ControlRoom](../macOS/App/ControlRoom.swift) manages grants and local records. [Provider checks](../macOS/App/Providers.swift) include optional Microsoft Graph and Have I Been Pwned requests. |
| Voice and models | [Questions](../macOS/App/Questions.swift) routes requests. [Conversation](../macOS/App/Conversation.swift) resolves follow-ups and reviewed plans. [Local learning](Guide.md#local-learning) and [neural speech](NeuralVoice.md) run independently. |
| Messaging | [Local forms](../macOS/App/LocalForms.swift), [account channels](../macOS/App/LocalChannel.swift) and the [communication adapter](../macOS/communication.py) connect the Mac to the optional [WhatsApp runtime](WhatsApp.md). |
| Smart Home | [HomeStation](../macOS/App/HomeStation.swift) owns the hub connection. [HomeSignals](../macOS/App/HomeSignals.swift) projects states and limits actions. [Habitat](../macOS/App/HomeHabitat.swift) renders rooms. |
| Companion | [PhoneHost](../macOS/App/PhoneHost.swift) handles the Mac listener. [Link](../macOS/App/Link.swift) defines the shared messages. [Pocket](../Companion/Pocket.swift) connects the phone and [Apple platform features](../Companion/Ecosystem.swift). |

## Technical map

Read each row left to right to locate the code that crosses a boundary. Some adapters run inside the Mac app, others are child processes or independently installed services. Arrows show the interaction and its return path. They do not grant the dependency authority to run commands on the Mac.

[![Mac feature, adapter and dependency for jobs, personal data, speech, learning, messaging, home, Pocket and online checks.](images/architecture-runtime.svg)](images/architecture-runtime.svg)

| Deployment unit | How it runs | Lifetime |
| --- | --- | --- |
| Jobdeck.app | SwiftUI and AppKit with native macOS permissions. WebKit loads bundled forms through the private `jdlocal` scheme. | Mac app session. The job dashboard has no HTTP server dependency. |
| JobdeckEngine | [C entry point](../macOS/engine.c) starts isolated CPython 3.11 with bundled code. The [dispatcher](../macOS/desktop.py) accepts a JSON request on stdin and returns a JSON response on stdout. | One process per interactive request. Managed cron invocations use the same binary with `--cron`. |
| Optional Python children | [LocalChannel](../macOS/App/LocalChannel.swift) uses newline-delimited JSON with dedicated processes for account slots, the queue and the learner. [NeuralWorker](../macOS/App/NeuralSpeech.swift) uses its own speech environment and length-prefixed audio responses. | Started as needed. These workers have separate dependencies from the embedded job runtime. |
| WhatsApp services | The [installer](../scripts/whatsapp.py) provisions per-account data and Go bridges. The conversation workers and optional dispatcher use user LaunchAgents. | Can run after the window closes or Jobdeck quits. An active login, reachable bridge and eligible account still matter. |
| Home Assistant | Separately administered hub. A container inside a Mac VM can publish a loopback port. A dedicated host can use trusted HTTPS. Vendor integrations belong on this hub. | Independent of Jobdeck. A Mac-hosted VM depends on the host and its service manager. |
| Pocket and Watch | [Xcode targets](../Companion/JobdeckPocket.xcodeproj/) ship separately. The Mac uses Network.framework. Pocket forwards selected readings through WatchConnectivity and supplies the [widget](../Companion/Snapshot.swift) and [Live Activity](../Companion/Live.swift). | Fresh Mac data requires an awake, sharing Mac and a successful refresh. Previously shown readings can become stale. |
| External providers | Individual adapters handle optional weather, route, exposure and file reviews. [Model comparisons](../macOS/App/SkillReview.swift), [advisor requests](Chief.md) and the [WhatsApp writer](WhatsApp.md) are separate data disclosures. | Consult each feature's consent and retention rules. A local model selection does not configure the other providers. |

## Request paths

### Job inventory and execution

1. Dashboard sends an operation and relevant identifiers through `Engine.request`. The engine dispatches inventory, log, diagnostics, Sentinel or job operations.
2. [JobManager](../job_manager.py) reads or updates the appropriate LaunchAgent or crontab. The OS owns the schedule. [cron_runner.py](../cron_runner.py) and [process_state.py](../process_state.py) support run tracking.
3. The decoded response updates the dashboard. A start request alone cannot establish completion. Check the exit status and logs. Recovery and Pocket runs recheck the managed definition before starting it.

### Speech, answers and actions

1. [VoiceInput](../macOS/App/Voice.swift) feeds 16 kHz mono audio to on-device recognition. A pause detector measures 50 ms frames. The default quiet interval is 0.9 seconds. Quiet or noisy input can take longer.
2. On completion the final transcript is submitted once. Hands-free mode additionally checks the wake phrase or a permitted follow-up window. A wake phrase does not establish identity.
3. Briefing resolves supported destinations, local answers or a proposed change. It can navigate to Smart Home or ask for its current readings. Status queries have no command authority. Explicit device requests go to the [Pilot router](../macOS/App/HomePilot.swift). [Pilot controls](../macOS/App/HomePilotView.swift) manage reviewed targets and session grants.
4. [VoiceReply](../macOS/App/AssistantVoice.swift) applies playback settings. Apple speech or the optional [Kokoro worker](../macOS/neural_voice.py) speaks the selected answer. The microphone stream stays separate from synthesis.

### WhatsApp delivery and local learning

| Path | Route and checks |
| --- | --- |
| Dashboard | The bundled form posts an allowed request to Swift. The selected account or schedule adapter receives it through a pipe. Account adapters use separate directories and credentials. |
| Incoming conversation | The [Go bridge](../Integrations/WhatsAppConversationAssistant/headless/main.go) receives linked-device events. The [conversation runtime](../Integrations/WhatsAppConversationAssistant/conversation_assistant/) applies eligibility, pause, context and review rules. A separately authorized ChatGPT writer can receive selected conversation context. |
| Outgoing reply | Eligible replies go through the account's authenticated loopback bridge. A server acknowledgement is distinct from delivery or reading. Check the current receipt before considering a retry. |
| Contact expectations | [Reply settings](../Integrations/WhatsAppConversationAssistant/conversation_assistant/reply_preferences.py) validate the per-chat revision and store optional priorities and boundaries in that chat’s journal. The [worker](../Integrations/WhatsAppConversationAssistant/conversation_assistant/live_worker.py) adds them to the selected context as untrusted style data. Direct chats only. |
| Owner-directed message | The Conversations form can open the [native editor](../macOS/App/ConversationComposer.swift) for one enrolled chat. The [adapter](../macOS/communication.py) separates generation, review and delivery. An unanswered incoming message uses the existing reply transport. A new message needs a [one-time review proof](../Integrations/WhatsAppConversationAssistant/headless/reviewed.go) before the same durable outbox and acknowledgment checks. |
| Catch-up | [Briefing](../macOS/App/Questions.swift) or the [native recap pane](../macOS/App/WhatsAppRecap.swift) requests a time window over the selected account’s private channel. The [adapter](../macOS/communication.py) matches journal entries to verified message IDs and extracts short passages. The native view filters names locally. Only totals can reach speech. |
| Scheduled message | A reviewed draft enters the [SQLite queue](../Integrations/WhatsAppScheduler/queue_store.py). The [dispatcher](../Integrations/WhatsAppScheduler/scheduler.py) checks readiness and pause state again before the headless adapter submits it. Quit and pause have different effects. |
| Learning | The adapters derive numeric patterns and outcomes. [learner.py](../macOS/learner.py) evaluates models and stores aggregate policy data. This learning path excludes message text. The separate conversation stores can contain private messages. Optional local Qwen inference uses MLX. |

### Pocket requests

The phone pairs privately and stores pairing material in Keychain. Discovery uses Bonjour on the local network or a configured direct private route. Requests use paired TLS over TCP. A direct route requires existing network reachability.

Reading a summary, transferring a file and approving an action have different checks. For an action, the Mac offers an eligible job or approved routine. Pocket shows the offer and obtains biometric approval. The Mac verifies the signed challenge, consumes it and checks eligibility again. The phone cannot supply an arbitrary command. See [Pocket permissions](Pocket.md) and [connected scenarios](Connected.md).

## Smart Home

[![Three paths compare voice status, hub discovery and mapping, and one biometric device command. A separate iPhone path shares a short-lived Apple Home snapshot.](images/architecture-home.svg)](images/architecture-home.svg)

| Step | Interface | Failure behavior |
| --- | --- | --- |
| Discover | A vendor or protocol integration exposes entities to Home Assistant. Jobdeck reads `GET /api/states` using the account's bearer token. | Check the hub's entity list first. Unsupported domains, device classes and invalid values are filtered locally. |
| Refresh | Normally every 30 seconds while connected and visible. After a failure the polling interval increases to about 90 seconds. | A failed refresh, concealment or a snapshot older than 90 seconds prevents use as fresh hub data. A recent poll cannot guarantee a device recently reported. |
| Map | [Sources](../macOS/App/HomeSources.swift) assigns entity IDs to rooms. [Floor plans](../macOS/App/HomePlan.swift) and pins remain local. | Saved assignments can survive an outage. An offline inventory does not establish current device state. |
| Preview | [Camera preview](../macOS/App/HomeCamera.swift) requests a still or stream from the hub camera proxy on demand. | Integration support varies. A camera entity alone cannot guarantee a live stream. |
| Act | The user confirms with biometrics. Direct light voice requests can use a session grant approved for that specific light. Scenes require a fresh review. The app checks eligibility and reads `GET /api/states/{entity_id}` before one `POST /api/services/{domain}/{service}`. | A changed reading or expired review blocks submission. After submission Jobdeck checks the state again after about two seconds. Unconfirmed results need physical or vendor verification. No automatic retry. |

[Home Pilot](SmartHome.md#home-pilot) supports device discovery, voice controls, read-only sensor imports and scene suggestions. Each action is verified separately. A direct voice request can use an existing session grant only for explicitly approved lights.\n\nApple Home uses HomeKit on the phone. A separately approved snapshot of one room can appear in the Mac overview for five minutes. It does not populate the Home Assistant floor plan. See [voice examples and missing devices](SmartHome.md#missing-devices).

## Storage and lifetime

| Owner | Persistent data | Transient data |
| --- | --- | --- |
| Mac app | UserDefaults, controls, room assignments and floor images, observations, local settings and history under the user's data directories | Active prompts, capture buffers, camera previews, live readings and one-command grants |
| Operating system | LaunchAgents, cron definitions, logs, app permissions and Keychain items including the optional verified hub credential | Child processes and active connections |
| Optional runtimes | Independent account stores, queue, receipts, local models, aggregate learning records and voice packs | Inference requests, pipe responses and in-memory playback |
| Hub and phone | Hub integrations and vendor credentials live with their respective services. Pocket has its own pairing and platform permissions. | Mac sharing approvals, session snapshots and incoming room previews |

Replacing the app normally preserves external data. Moving it can break paths used by cron. The [release manager](../macOS/App/ReleaseManager.swift) and [exchange helper](../macOS/Exchange.swift) check staged app replacements separately from user data. Consult [Security](../SECURITY.md) before exporting logs or backing up these stores.

## Maintenance

Edit the SVGs directly in [docs/images](images/). They contain readable text and vector paths with no external resources. When a process, permission or transport changes, update its row and its request path together. Keep diagrams free of real hosts, rooms, identifiers and credentials. Check [the source allowlist](../scripts/release.files), run [the release checks](Development.md) and verify the rendered diagrams before publishing.
