# Flight Deck · Jobdeck 9.0 for Mac

Open **Studio → Flight Deck** or ask Briefing to “open Flight Deck”. Use **Now** before leaving, **Desk** for follow-ups and **Safety** to review what Jobdeck can do. Try “my availability”, “when should I depart”, “network readiness” and “overnight report”.

This release uses the existing Mac setup, optional [Smart Home](SmartHome.md) and [Pocket](Pocket.md) connections. It does not require a new phone build. Call estimates, alert filtering, additional route margins, presence selection, task sharing, overnight checks, ambient color changes, floating answers and household counts require your choices.

## Situational awareness

| ID | Use | Boundaries |
| --- | --- | --- |
| R10 | Enable call estimates in Now. A supported meeting app must be running, a camera or mic must report other use, and a supported app must be in front or Calendar busy. | Checks about every ten seconds while visible and Sentinel monitoring is active. No recording. Background apps, browser calls and unrelated camera activity can produce errors. |
| R11 | Turn on routine notice filtering. Review or clear the held counts in Now. | Holds ordinary Intelligence and Operations notifications. Departure, recovery, connectivity and sensor warnings bypass it. Other applications and macOS notifications remain independent. |
| R12 | Compare current focus, busy events, travel, manual away mode and account away settings. | Changes in availability never alter WhatsApp replies or activate devices. Use the review link to change an account yourself. |
| R13 | In Intelligence choose a future arrival or the next meeting, set preparation minutes, then request an Apple Maps driving ETA or use an offline estimate. | Maps gets the entered places and arrival time. The optional margin adds 10 minutes for current rain or fog and 20 for snow or thunderstorms. This is a heuristic using configured regional weather. Refresh the estimate when traffic or the appointment changes. |
| R14 | Select a fresh occupancy or presence sensor with consent from everyone affected. Mark away and check unexpected presence. | One session, no identity inference. A quiet sensor cannot prove an empty house. Disconnect or conceal to clear the selection. |
| R15 | Enable five-minute handoff in iPhone settings. In Desk share one Life task. On Pocket refresh Continue Briefing and ask “resume task”. Return to Desk, open the requested task and optionally pin it. | Only duration and due time go to Pocket. Shared context is replaced on a new task. The phone cannot execute or complete it. Clearing handoff removes the request. |
| R16 | Add a bill, renewal, subscription, warranty or document expiry under Intelligence → Life → Deadlines. Review upcoming items in Desk. | Store a short label and deadline. No identity documents or account numbers are required. |
| R17 | In Intelligence → Sources choose mail, notes or documents. Desk shows requests and commitments and recent WhatsApp owner counts. Mark reviewed items handled. | Mail’s reply flag suppresses already-answered request tags when available. Recheck after replying. Detection is heuristic. No mailbox-wide scan or automatic response. |
| R18 | Check the Mac network path and affected activities in the next hour. Existing optional connectivity samples inform delay and loss warnings. | A network route alone cannot establish internet or server reachability. Jobdeck does not scan server addresses. |
| R19 | Choose Automate or Adaptive in Operations, enable routines in Policies, then review and approve the 02:00 nightly check. Revoke it in Now. | Works while Jobdeck runs and the Mac is awake during the scheduler window. Reads backup status, cache inventory and system health. No cleanup or backup jobs are started. The morning summary covers warning records from 22:00 to 07:00 and distinguishes missed checks. |

## Visual tools

| ID | Where | What to try |
| --- | --- | --- |
| F11 | Atlas | Assign devices to rooms in Smart Home. Rotate the projected room volumes, separate floors and select a room to see readings. |
| F12 | Atlas | Drag the globe or center an approved pin. Routes use approximate coordinates for this session. Weather uses the configured location. Server positions are manual and Mac transfer rates are aggregate. Coastlines are illustrative. |
| F13 | Signals | Inspect actual local activity, memory lookups, inference, speech, checks and jobs. The graph summarizes events and processing states. |
| F14 | Signals | Watch the energy core respond to listening, speech, inference and CPU load. Reduce Motion suppresses moving pulses. |
| F15 | Displays | Coordinate the secondary screens or assign each screen in Studio. Close individual boards or all boards. |
| F16 | Signals → Topology | Inspect logical connections to Pocket, Watch, bridges and the home hub. Manual server pins do not imply a connection. |
| F17 | Timeline | Browse the next 24 hours, seven days or month, filter by source and refresh. Calendar uses today and tomorrow. Job projections cover supported managed daily and weekly schedules. |
| F18 | Displays | Enable a 15-second floating panel for spoken answers and previews. Review sources and approve inside Briefing only. Disable before screen sharing. |
| F19 | Displays or Ambient | Enable color changes with local time of day, weather, focus and load. Private Ambient keeps its manual theme. |
| F20 | Displays | Play four narrated chapters. The next chapter waits for the previous utterance. Focus, quiet settings and concealment can interrupt speech. |
| F21 | Timeline → Incident replay | Select an anchor, adjust the surrounding window and play or scrub events. Timing suggests what to investigate and does not establish causality. |
| F22 | Displays | Choose Household wall on an attached monitor or a tablet extended through Sidecar. The board shows a clock. Allow aggregate home counts for 15 minutes if wanted. Privacy cover blanks it. No public web dashboard is started. |

## Safety and recovery

| ID | Safeguard |
| --- | --- |
| G1 | Safety lists integrations, source settings, agents and standing permissions. Provider and operating system permissions remain under their respective controls. |
| G2 | Expand an approved routine or workspace to preview steps, expected window changes and blockers. Only the existing execution controls can start work. |
| G3 | Automatic routines are held when their saved schedules coincide and steps overlap. Automatic workspace triggers are held if they target the same app at the same trigger. Resolve by editing or revoking one. Independent scripts and external automations are outside this check. |
| G4 | Use layout undo, reviewed Trash recovery and the release rollback tools where available. Messages, launched jobs and submitted physical commands require manual verification. |
| G5 | Check connection freshness, Pocket request and sharing expiry, Microsoft sign-in expiry and Home Assistant authorization errors. For opaque credentials store only a review date. No credentials belong here. |
| G6 | Review local receipts for approval, trigger, conflict and outcome information. Policies shows the full retained history. The event trace is a bounded session view. |
| G7 | Imported evidence, model output and Pocket questions cannot enter the owner action path. Quoted and multi-line instructions are rejected. Text you deliberately paste into Briefing is treated as direct input. Always verify the preview. |
| G8 | Mac device commands require a supported action, individual permission and current readings. [Pilot](SmartHome.md#home-pilot) supports a session-only biometric grant for direct voice power on selected lights. Other changes require a fresh review and biometric confirmation. Use the session block or disconnect to revoke device permissions. On Macs without available biometrics use the vendor controls. Check the physical device after an interrupted request. |

New settings, review dates and up to fourteen overnight summaries use local controls storage. The app does not publish your settings, room data, correspondence or task list. Protect local backups and avoid sharing private screens. Keep a backup of the controls file before downgrading because earlier versions may not recognize new deadline types.
