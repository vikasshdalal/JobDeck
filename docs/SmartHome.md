# Orbit Home · Jobdeck 9.3

[Home architecture](Architecture.md#smart-home) · [Missing devices](#missing-devices) · [Voice and control](#home-voice-and-control)

Open **Nexus → Studio → Smart Home** or say “Open Smart Home” in Briefing. The **house** in Orbit shows a compact room view with anonymous labels. Private mode hides that button. Select **Explore sample house** on an unconnected Mac to try the controls with fictional data. Sample devices can never receive commands.

![Sample home with six fictional rooms and a window to review](images/habitat.png)

## Map your home

1. Open **Floor plan** and pick one of six floors. Start with a blank grid, choose the six-room starter in an empty home or import a local PNG, JPEG, HEIC or PDF up to 32 MB. Each floor accepts one image. Export additional PDF pages separately.
2. Click a light area enclosed by dark walls to suggest a rectangular room. Door gaps, open layouts and annotations can defeat detection. Drag between opposite corners to draw or correct a rectangle. Name it and select **Add room**. Repeat for each space. Split irregular spaces into rectangles if you want more detail.
3. Existing rooms keep their identifiers and assignments. Choose a room in the editor, redraw or rename it and save. **Move to** changes floors. **Clear image** removes the local backdrop and keeps the outlines. Removing a room releases its assignments.
4. Under **Overview**, switch between the 2D plan, a rotatable 3D projection and all floors. Select a room or its summary card. With a current Home Assistant session, choose **Assign** beside each matching device. Name suggestions require review. **Pin** places the icon relative to the room. Use **Sources** to move a device between rooms.
5. The top row counts reported states across the hub, including unassigned entities. A dash means no matching reading. Unavailable devices do not count as off, closed or locked. Temperature shows the range across reporting sensors in the same unit. A bare degree symbol indicates an unspecified thermostat unit. Room cards show assigned readings. Open a room for timestamps, warnings, camera previews and individual command review.

The 3D projection extrudes the reviewed rectangles. It does not infer wall heights or dimensions. Imported images are rasterized locally into private JPEG files alongside the controls file. Treat these files and any backups as sensitive. Jobdeck never sends the plan to Home Assistant or an AI provider.

### Cameras

In **Sources** assign a supported camera entity to a room. Select the room, then **Watch 60s** for the Home Assistant MJPEG stream or **Snapshot** for a still. Jobdeck requests one feed at a time from the verified server using the current session. It does not follow media redirects, save footage or put tokens into URLs. Close the preview to stop early. Leaving the app, leaving the room, disconnecting, concealment or a failed refresh clears the preview.

Some integrations offer only snapshots, cached recordings, or no accessible media. A receipt time shows when Jobdeck received the image. It cannot certify when a vendor captured it. Check the vendor app for security decisions. Home Assistant or the camera provider may record access or contact cloud services.

## Other home tools

1. **Sources → Use this Mac** selects the standard local address for an already running hub. **Open hub** and **Add** links open the configured server in a browser. **Guide** opens documentation.
2. Under **Routines**, add manual checks, select your office and use the meeting preparation view. Connect Calendar in Briefing for timing. When a meeting is imminent, review the end time before enabling Jobdeck focus. Check any configured leave-by time and mark your departure. The away snapshot lasts for the connected session. Returning compares reported states and lists recent changes. It never tracks location.
3. **Upkeep** tracks warranty dates, filters, batteries and other tasks on the Mac. A zero interval is one-time. Completing a recurring task schedules its next due date from the completion date. Check Overview for due items. This does not create a Calendar entry.
4. For Apple Home, pair [Jobdeck Pocket](Pocket.md) and enable sharing on the Mac. Under **Sources**, select **Allow one snapshot**. Within five minutes open **Pocket → Home controls → Connect or refresh Home**. Select a home and preview a room. Check the displayed names and values, then confirm with biometrics. Up to ten compatible readings go to the paired Mac. A preview older than one minute must be refreshed. The Mac displays this separate snapshot under Overview for up to five minutes from capture. It is never a continuous feed. Erase it manually or stop sharing. Existing Apple Home controls still run on the phone.

## Connect Home Assistant

For continuous monitoring use an existing [Home Assistant](https://www.home-assistant.io/installation/) server or dedicated hub. The [macOS installation guide](https://www.home-assistant.io/installation/macos/) describes Home Assistant OS in UTM. Allow space for the guest disk, updates, snapshots and normal Mac activity. A Mac-hosted hub needs the Mac running. Jobdeck can quit independently of the hub.

In Home Assistant complete owner onboarding privately and open **Settings → Devices & services → Add integration**. Use the relevant vendor sign-in there. Some integrations rely on cloud services and individual model support varies.

| Devices | Integration and visible capabilities |
| --- | --- |
| Google Home speakers and displays | [Google Cast](https://www.home-assistant.io/integrations/cast/) reports media state for supported players. Pause is available when playing. Cast does not import a Google Home household. [Google Nest](https://www.home-assistant.io/integrations/nest/) has separate setup. |
| Ring cameras and doorbells | [Ring](https://www.home-assistant.io/integrations/ring/) can expose event or motion entities. Jobdeck reads supported sensor states and timestamps. Camera previews depend on the entity and integration. Alarm commands are excluded. |
| Kasa switches and plugs | [TP-Link Smart Home](https://www.home-assistant.io/integrations/tplink/) exposes supported lights, switches and meter sensors. Check the exact model and load. A non-metering switch cannot provide usage. |
| Ecovacs robots | [Ecovacs](https://www.home-assistant.io/integrations/ecovacs/) supports selected models. Jobdeck displays vacuum state, compatible batteries and errors. During cleaning, supported robots may accept pause or return-to-base requests. |

## Missing devices

Start with the first place the device is missing. A physical device can expose several **entities**, such as a switch, battery level and energy meter. Jobdeck assigns each supported entity separately.

| Symptom | What to do |
| --- | --- |
| The brand is absent from Jobdeck | Open **Smart Home → Sources → Devices & services**. The provider buttons are shortcuts. In the hub select **Add integration**. Search the [Home Assistant integration directory](https://www.home-assistant.io/integrations/) by manufacturer, product family or protocol. |
| The device was not discovered | Start the [integration manually](https://www.home-assistant.io/getting-started/integration/) and check the exact model, prerequisites and network. Discovery broadcasts can be missed across a VM or network boundary. [TP-Link Smart Home](https://www.home-assistant.io/integrations/tplink/) accepts the device host. [Google Cast](https://www.home-assistant.io/integrations/cast/) offers **Known hosts** when multicast discovery fails. Use the device address from its app or your router. |
| No matching integration appears | Check the model's official instructions for a compatible bridge or protocol. A [Matter](https://www.home-assistant.io/integrations/matter/) device needs a Matter controller. Home Assistant Container requires a separate Matter Server for this path. [HomeKit Device](https://www.home-assistant.io/integrations/homekit_controller/) has its own pairing requirements. Only use [YAML configuration](https://www.home-assistant.io/docs/configuration/) if the integration documents it. Without a compatible route, keep using the vendor app. |
| The hub knows the device but the dashboard is blank | Look under **Settings → Devices & services → Entities**. Clear filters, search for the device and check for [disabled entities](https://www.home-assistant.io/docs/configuration/customizing-entities/). Enable only the reading you need. Check its live state and whether the user linked to Jobdeck can read it. Adding a dashboard card is optional. |
| The hub has a live entity but Jobdeck cannot find it | Confirm the right hub is connected. Click **Refresh**, then search **Sources → Inventory** using its exact entity ID. Clear the filter and use **Show more** if needed. **Saved inventory** is an offline record. Check the supported types below. |
| The device appears in Inventory but is missing on the map | Create the room on the intended floor. Choose the room beside the entity in **Sources**, then open the room and use **Pin**. A Home Assistant area does not assign the entity to the Jobdeck floor plan. |
| The entity appears but has no command | Check the current state and the control table below. Readable entities can be display-only. A camera also requires a supported proxy feed. |

For example, a plug might expose `switch.desk_lamp` and `sensor.desk_lamp_power`. Assign both to the same room. The switch controls power. The second entity is useful for consumption if the integration reports a numeric value with the power device class.

### Supported inventory

The [state parser](../macOS/App/HomeSignals.swift) accepts lights, switches, fans, vacuums, media players, locks, weather, covers, camera metadata, current climate temperatures and selected events. Sensor and binary sensor entities require a recognized device class. Examples include temperature, battery, power, energy, motion, door, window and moisture. A numeric sensor needs a valid number or an unknown/unavailable state.

A generic text sensor, scene, script or button can exist in Home Assistant without appearing in Jobdeck. Adding a card or renaming the label cannot add support. For a compatibility report, provide the make, model, integration, domain and device class. Omit credentials, actual entity names, addresses and camera links.

## Home voice and control

In **Briefing → Speak**, ask “Home status”, “Home energy”, “Are any windows open?” or “Is the robot cleaning?” Pause for the answer. “Open Smart Home” navigates to the panel. Spoken summaries omit device names. A spoken command cannot operate equipment in Jobdeck 9.3.

| Current hub entity state | Action available in the Mac interface |
| --- | --- |
| Light or switch, on or off | Turn off or on respectively |
| Vacuum cleaning | Pause or return to base |
| Vacuum paused | Return to base |
| Media player playing | Pause |
| Other types and states | No equipment command |

Choose **Permit one command** beside the entity in **Sources** or its room. Check the target and select **Authenticate and send**. Jobdeck requires Mac biometrics and verifies state before and after the request. Never enable control of a switch connected to critical equipment.

For separate hands-free device control, configure [Home Assistant Assist](https://www.home-assistant.io/voice_control/) and review [which entities are exposed](https://www.home-assistant.io/voice_control/voice_remote_expose_devices/). Start with one noncritical light. Check automatic exposure of new entities as well. [Assist on Apple devices](https://www.home-assistant.io/voice_control/apple/) is one way to issue those commands. Assist runs under Home Assistant's policies. Jobdeck's biometric review does not apply to that route.

## Home Pilot

Open **Smart Home → Pilot** with the intended hub connected and a current reading. First enable one noncritical device in **Devices**. Check its name and entity ID against the physical equipment. Assign a room, save any voice alias, then click **Enable for review**. Editing the alias or room can invalidate a prior permission.

| Feature | How to use it |
| --- | --- |
| H13 · Voice requests | In Briefing use **Speak**, or say the wake phrase in an armed session. Try “turn the reading lamp off”, “pause the speaker” or “send the robot back to its dock”. The supported actions are listed above. Review the proposed targets and use Mac biometrics. |
| H14 · Discovery | The normal hub refresh detects newly exposed entities. Use **New only** for unassigned, unseen devices. **Mark shown as seen** acknowledges only displayed rows. Pairing and network discovery belong to Home Assistant. |
| H15 · Name matching | Give devices unique aliases or use a room and type. “Study lights” targets the assigned lights on that floor plan. Missing or ambiguous matches stop the request. A room with multiple lights needs the plural or a unique name. |
| H16 · Camera viewing | Assign and enable a supported camera. Say “show me the entrance camera” or “snapshot of the entrance camera”. Review and authenticate to open the private feed in Briefing. Close the preview when done. |
| H17 · Scenes | In **Scenes** select one to eight reviewed actions. Save a name such as “Movie night”. Say “run scene movie night” or click **Review**. Already satisfied power steps are skipped. After biometric approval the remaining steps run sequentially. A failure leaves completed changes in place and stops later steps. |
| H18 · Power forecast | Set a tariff in **Energy**. **Pilot → Insights** projects 24-hour usage and cost from up to an hour of observed power. It needs three readings spanning at least 50 seconds. This assumes constant average use. Avoid adding overlapping meters. |
| H19 · Anomalies | Insights flags sustained spikes, long-running loads, potential waste in rooms reporting vacancy and activity while marked away. A sustained spike needs at least eight samples and the last two readings above both 150 W and 2.5 times the prior median. These are advisory signals. |
| H20 · Context | Choose a suggestion trigger when saving a scene. Local time, a busy Calendar event, wet hub weather or an occupancy sensor in a selected room can queue review on a fresh poll. Dismiss a suggestion to silence it until the condition clears. Brief events can be missed. Automation stops at the review step. |
| H21 · Follow-ups | Ask “status of the study lights”, then “turn those off too” within 25 seconds. A verified power action can also establish a selection. A changed binding or expired selection requires naming the devices again. |
| H22 · Permissions | Voice is off per device until enabled. For a noncritical light only, **Allow direct** requests biometric consent for this session. A completed Speak request or explicit wake phrase can then operate the granted light. Typed requests, unprompted follow-ups and scenes always need review. A wake phrase does not identify a person. Nearby voices can issue requests. |
| H23 · Live plan | Active room symbols and pinned device icons pulse in the map. Changes reflect the most recent hub poll. Reduce Motion and Low Power Mode suppress repeating effects. |
| H24 · Integrations | Use **Pilot → Integrations** for provider setup, hub management, missing mappings, filtered domains and optional read-only numeric or binary sensors. Use **Other integration** with an installed provider domain. Vendor onboarding and third-party code installation stay in Home Assistant. |

Direct permissions end on disconnect, failed refresh, concealment, control blocking or app restart. Use **Revoke direct**, **Revoke all** or **Disable** to remove access. Review eligibility, scene definitions, aliases, additional sensor choices and seen IDs are stored locally per hub. Stored settings contain no ongoing authority to execute a physical change. Voice excludes locks, covers, garage doors, alarm actions and arbitrary Home Assistant scripts. Never classify a critical load as a safe light or switch.

## Mac connection

1. For a hub on this Mac use the local address shown under Sources when the server runs on loopback port 8123. For a separate server set up [HTTPS](https://www.home-assistant.io/integrations/http/) with a certificate trusted by macOS. Use the exact server origin including any port, without a path. An ordinary HTTP address on the LAN, including the default address of a separate VM, is refused. Only a service on the Mac's loopback address can use HTTP.
2. Create a dedicated non-administrator account and a long-lived access token in its Home Assistant profile. The token inherits the account's permissions. Keep the token private and revoke it in Home Assistant when finished.
3. Open **Sources**, verify the destination, paste the token in the secure field and authorize the state read. Leave **Remember this hub in Mac Keychain and reconnect on launch** selected for persistence. Clear it for a session-only connection. When upgrading from 9.1, enter the token once because older builds kept it only in memory.
4. Assign each compatible entity to a room. Jobdeck polls the [REST states API](https://developers.home-assistant.io/docs/api/rest/) about every 30 seconds. The server returns its full state list, which may contain private attributes. Jobdeck filters this in memory and displays supported fields only. No home data is submitted to an AI provider or training dataset. Failed refreshes lock controls and remove live readings. The Mac check time describes communication with the server. A device's last update can be older.
5. To control a device, enable **Permit one command** beside its current state. Review the exact entity and attached equipment, then authenticate with biometrics on the Mac. If unavailable, use the vendor app. See [Flight Deck](Flight.md) for the manual override. The app checks the current state before submission and reads it again afterward. Only light or switch power, player pause, and vacuum pause or dock are available. Review unconfirmed requests in the vendor app. There is no automatic retry. Never grant control over critical equipment. Use **Disconnect** to end the connection. Emergency pause also disconnects Jobdeck. Existing Home Assistant automations keep running.

## What survives a restart

Jobdeck retains the selected floor, view and rotation. Room layouts, floor plan references, equipment maintenance and other settings live outside the app bundle. Each hub address keeps its own device assignments, pins, appliance thresholds and meter choice. Returning to that address restores its settings. A trailing slash or an equivalent HTTP loopback address keeps the same mappings. Other saved hubs can be selected in **Sources**.

Once the hub verifies a connection, the latest supported entity IDs and room assignments appear even when the hub is offline. Open a room or **Sources → Saved inventory** to check them. Live values, media, command approvals and Pocket snapshots are excluded from this inventory. A temporarily missing entity keeps its assignment until you unassign it.

Jobdeck remembers one verified token in this Mac’s Keychain. A new remembered hub replaces the previous credential. It is bound to the verified origin. Reconnection cannot activate cameras or grant device control. macOS may ask for Keychain access again after a locally signed build changes. If the Keychain was locked, select **Reconnect saved hub** when unlocked.

**Disconnect** or emergency pause clears live access and pauses automatic reconnect across launches. **Reconnect saved hub** resumes it after verification. Disconnect first to **Remove saved token** while keeping assignments. **Forget all hubs and assignments** also clears the saved hub addresses and mappings after confirmation. Revoke any token you no longer need in Home Assistant.

If another copy changed the controls file, or a saved configuration contains unfamiliar settings, Jobdeck suspends writes. Close duplicate copies and open the latest compatible build. Keep the original settings file intact.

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
