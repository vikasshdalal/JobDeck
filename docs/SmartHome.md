# Orbit Home · Jobdeck 8.1

Open **Nexus → Studio → Smart Home** or say “Open Smart Home” in Briefing. The **house** in Orbit shows a compact room view with anonymous labels. Private mode hides that button. Select **Explore sample house** on an unconnected Mac to try the controls with fictional data. Sample devices can never receive commands.

![Sample home with six fictional rooms and a window to review](images/smart-home.png)

## Start without a home server

1. Choose **Overview → Start with six editable rooms**, or add the first room by name, level, row and column. Each of six floors has nine positions. To move or rename a room, enter its new name and position, expand **Edit rooms**, then apply that change to the original room. This is a schematic. No room scan or camera is needed.
2. Under **Routines**, add manual checks, select your office and use the meeting preparation view. Connect Calendar in Briefing for timing. When a meeting is imminent, review the end time before enabling Jobdeck focus. Check any configured leave-by time and mark your departure. The away snapshot lasts for the connected session. Returning compares reported states and lists recent changes. It never tracks location.
3. **Upkeep** tracks warranty dates, filters, batteries and other tasks on the Mac. A zero interval is one-time. Completing a recurring task schedules its next due date from the completion date. Check Overview for due items. This does not create a Calendar entry.
4. For Apple Home, pair [Jobdeck Pocket](Pocket.md) and enable sharing on the Mac. Under **Sources**, select **Allow one snapshot**. Within five minutes open **Pocket → Home controls → Connect or refresh Home**. Select a home and preview a room. Check the displayed names and values, then confirm with biometrics. Up to ten compatible readings go to the paired Mac. A preview older than one minute must be refreshed. The Mac displays this separate snapshot under Overview for up to five minutes from capture. It is never a continuous feed. Erase it manually or stop sharing. Existing Apple Home controls still run on the phone.

## Connect Home Assistant

For continuous monitoring use an existing [Home Assistant](https://www.home-assistant.io/installation/) server or dedicated hub. The [macOS installation guide](https://www.home-assistant.io/installation/macos/) describes Home Assistant OS in UTM. Allow space for the guest disk, updates, snapshots and normal Mac activity. A Mac-hosted hub needs the Mac running. Jobdeck can quit independently of the hub.

In Home Assistant complete owner onboarding privately and open **Settings → Devices & services → Add integration**. Use the relevant vendor sign-in there. Some integrations rely on cloud services and individual model support varies.

| Devices | Integration and visible capabilities |
| --- | --- |
| Google Home speakers and displays | [Google Cast](https://www.home-assistant.io/integrations/cast/) reports media state for supported players. Pause is available when playing. Cast does not import a Google Home household. [Google Nest](https://www.home-assistant.io/integrations/nest/) has separate setup. |
| Ring cameras and doorbells | [Ring](https://www.home-assistant.io/integrations/ring/) can expose event or motion entities. Jobdeck reads supported sensor states and timestamps. It skips camera entities, video playback, alarm commands and recording links. |
| Kasa switches and plugs | [TP-Link Smart Home](https://www.home-assistant.io/integrations/tplink/) exposes supported lights, switches and meter sensors. Check the exact model and load. A non-metering switch cannot provide usage. |
| Ecovacs robots | [Ecovacs](https://www.home-assistant.io/integrations/ecovacs/) supports selected models. Jobdeck displays vacuum state, compatible batteries and errors. During cleaning, supported robots may accept pause or return-to-base requests. |

### Mac connection

1. Set up [HTTPS](https://www.home-assistant.io/integrations/http/) with a certificate trusted by macOS. Use the exact server origin including any port, without a path. An ordinary HTTP address on the LAN, including the default address of a separate VM, is refused. Only a service on the Mac's loopback address can use HTTP.
2. Create a dedicated non-administrator account and a long-lived access token in its Home Assistant profile. The token inherits the account's permissions. Keep the token private and revoke it in Home Assistant when finished.
3. Open **Sources**. Verify the destination, paste the token in the secure field, and authorize the state read. The initial connection only reads. The session token is held in memory. The server address, assigned entity IDs, custom room layout, meter choices, manual checks and upkeep are stored locally in Jobdeck's protected controls file. Disconnect clears session data. **Forget server and device assignments** removes saved server information. Switching servers resets device assignments.
4. Assign each compatible entity to a room. Jobdeck polls the [REST states API](https://developers.home-assistant.io/docs/api/rest/) about every 30 seconds. The server returns its full state list, which may contain private attributes. Jobdeck filters this in memory and displays supported fields only. No home data is submitted to an AI provider or training dataset. Failed refreshes lock controls and remove live readings. The Mac check time describes communication with the server. A device's last update can be older.
5. To control a device, enable **Permit one command** beside its current state. Review the exact entity and attached equipment, then authenticate with biometrics on the Mac. If unavailable, use the vendor app. See [Flight Deck](Flight.md) for the manual override. The app checks the current state before submission and reads it again afterward. Only light or switch power, player pause, and vacuum pause or dock are available. Review unconfirmed requests in the vendor app. There is no automatic retry. Never grant control over critical equipment. Use **Disconnect** to end the connection. Emergency pause also disconnects Jobdeck. Existing Home Assistant automations keep running.

## H1–H12 reference

| IDs | How to use them |
| --- | --- |
| H1, H2 | Home Assistant session and optional Apple Home room transfer under Sources. |
| H3, H4 | Rotate the projected room volumes, change floors, switch to top view or select a room for readings. Active, idle, review and unavailable states are distinguished. Only mapped server entities drive the map. Occupancy requires a compatible sensor. |
| H5 | Choose your workspace in Routines. Review upcoming meetings, lighting, playing speakers and cleaning robots. Select focus or approve device changes separately. |
| H6, H7 | Mark departure and finish return manually. Check reported openings, active devices, missing readings and changed states. Arrival and departure are advisory. |
| H8 | Select one consumption meter and enter a flat rate per kWh. Energy meters show the session difference. Power meters show the observed peak and one-hour estimate. The display excludes taxes, changing tariffs and delivery charges. |
| H9 | Track the active-power threshold of a single appliance. A run needs three readings above or at the threshold and at least two minutes before three low readings indicate a possible finish. Gaps over 100 seconds reset detection. Long-on switch checks use server change times. |
| H10, H11 | Safety groups available temperature, humidity, air, outdoor weather, occupancy, opening, leak and motion sensors. Short events can be missed between polls. Keep vendor alarms enabled. |
| H12 | Upkeep lists battery readings and your one-time or recurring maintenance. |

Ask Briefing “Home status”, “Home energy”, “Are any windows open?” or “Is the robot cleaning?” Answers show available readings on screen. Speech omits device names. Voice requests never operate equipment.
