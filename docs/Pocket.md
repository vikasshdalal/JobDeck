# Jobdeck Pocket 8.1

[Private review, sharing limits and compatibility](Release8.md)

[Widget, Siri, Watch, proximity, file handoff and briefing setup](Connected.md#pocket-70)

Pocket connects one iPhone to a running Jobdeck Mac. The iPhone app includes a Live Activity extension and a companion Watch app. All companion features are optional. Pairing alone does not grant job execution, Apple Health or Home access.

<img src="images/pocket.png" alt="Unpaired Pocket app in the iPhone simulator, ready to scan a Mac code" width="290">

## Build and pair

1. Build and install [Jobdeck for Mac](../README.md). Open `Companion/JobdeckPocket.xcodeproj` in Xcode with the iOS and watchOS platforms installed. Keep the project beside `macOS/` for the shared link source.
2. Set the project’s **POCKET_ID** build setting to your own unique bundle identifier. The iPhone, Live Activity and Watch targets derive their identifiers from it. Use the same development team on all three targets. Keep the shared Keychain group for summary counts on both the phone and widget. Use the same App Identifier Prefix on both targets. Keep HealthKit and HomeKit enabled for the phone app and provision the identifiers with your own account. Signing certificates, device registrations and provisioning profiles are excluded from the repository.
3. Select **JobdeckPocket** and your iPhone running iOS 17 or newer. Enable development access if prompted. Build and run. For watchOS 10 or newer, check the paired iPhone’s Watch app under **Available Apps** if automatic installation is disabled.
4. Use [private pairing](Guide.md#jobdeck-pocket-for-iphone). With an existing pairing, use **⌘K → iPhone → Reconnect saved iPhone** on the Mac. Confirm the timestamp changes in Pocket. Keep the Mac awake with sharing enabled. Pocket normally polls every 20 seconds while active. Check the timestamp before relying on a value.

## P1 · Lock Screen and Dynamic Island

In Pocket open **Lock Screen & Watch**. Choose one to four readings from CPU, memory, running jobs, exit issues, Sentinel priorities and free storage. Confirm **Start Live Activity**. The compact view uses the first selected metric in display order. Use **End Live Activity** to remove it. Readings may be visible without unlocking the phone. The last snapshot becomes stale after 90 seconds. Returning to Pocket refreshes the data. The app has no remote push server.

## P2 · Apple Watch

Enable **Share readings and issue flag** in Pocket and **Alerts** on the Watch. The phone forwards selected metrics and an issue indicator using WatchConnectivity. Refresh requests the phone’s latest snapshot. Alerts occur on a transition into an issue state when a fresh update reaches the running Watch app. A disconnected Watch can retain the last snapshot until it receives the next update or a clear request.

## P3 · Approve or decline a pending action

1. With sharing active, tap **Enable approvals** in Pocket. Compare the displayed fingerprint with the one on the Mac. Only choose **Trust matching key** if both match.
2. On the Mac choose an idle, managed user LaunchAgent or an approved Operations routine. Review the exact command or steps. Choose **Ask once** and confirm **Offer to Pocket**. This creates a pending action for two minutes.
3. Open **Mac approvals** in Pocket. Select the pending item, inspect the label and approve or decline using biometrics. Session alerts can notify you of a pending item when Pocket refreshes. Cancelling the prompt sends no decision.

The phone uses a Secure Enclave key with the current biometric enrollment. The Mac checks the signature and consumes the challenge before attempting execution. The fingerprint comparison is a manual trust step. It does not remotely attest the device. Key trust ends with the Mac sharing session. If the phone app restarts, revoke the old key on the Mac and enroll again.

## P4 · Run a previously allowed action

Choose **Allow during session** for a repeatable action. Each invocation still needs a new biometric confirmation. The Mac checks the current job definition, loaded state and eligibility, or the routine’s current approval and steps. Routines require Assist or higher. A job start request does not confirm successful completion. Verify its exit status before retrying, especially after any connection loss.

Use **Revoke** beside an individual action, **Revoke key and all actions**, or **Stop sharing**. The approval list is session-only, with up to ten entries. The phone cannot supply a command or arguments. A permitted job can have the full side effects of its existing script. Only select non-sensitive, repeatable jobs you understand. Changes inside referenced scripts are outside the LaunchAgent definition check. Keep senders, destructive jobs and privileged tasks off this list.

## P5 · Apple Health briefing

**Apple Health → Read today’s totals** requests read access for steps and exercise minutes. Missing readings can mean no data or unavailable access. The phone can display a summary without pairing. To include totals in Mac Briefing, separately enable **Accept today’s step and exercise totals** on the Mac, then select **Share this summary with my Mac** on the phone. Each share is manual. The Mac keeps totals in memory for up to an hour, until the day changes or sharing stops. Clear them from Pocket or disable acceptance. No Health samples are written, shared with the Watch or used for model training.

## P6 · Continue Briefing

Enable **Share aggregate assistant topics** on the Mac. Try “How much memory do I have?” in Mac Briefing, followed by “And free?” under **Continue Briefing** in Pocket. You can also start on Pocket. CPU, memory, disk, job counts, Sentinel priority counts and WhatsApp quota are supported. The shared session retains up to four standardized topics and aggregate answers for up to five minutes after the Mac enables sharing. Pocket sends typed questions to the Mac for local interpretation. Do not enter secrets. Use **Clear on both devices** to discard context. Personal conversations, chat bodies and arbitrary assistant transcripts do not sync.

## P7 · Home

In Pocket select **Home controls → Connect or refresh Home**. Grant Home access on the iPhone if desired. Review the selected switch, light, outlet or compatible scene, then confirm with biometrics. Only reachable writable power controls and scenes consisting entirely of those changes are offered. Check connected equipment before acting. Control requests stay on the iPhone. To share a one-time preview of room readings and accessory names with a paired Mac, follow the [8.1 room snapshot guide](SmartHome.md). Sharing requires a separate Mac grant and biometric approval.

## P8 · Private network

Pair locally first. Use an existing trusted private network or VPN with routes between the phone and Mac. Jobdeck neither sets up a VPN nor opens router ports.

1. Stop sharing on the Mac. Enable **Reconnect through an existing private network**. Enter the Mac’s private IPv4 address on that network and a port between 1024 and 65535, initially 49764. Select **Reconnect saved iPhone**.
2. In Pocket open **Private network**, enter the same Mac address and port and enable **Connect directly**. A fresh timestamp confirms a reply. If needed, check your VPN connection, Mac firewall and private network policy.
3. For local discovery again, turn off direct mode on Pocket, stop sharing on the Mac and reconnect with private routing off.

Direct mode binds to the chosen private address, accepts private IPv4 peers and uses the paired TLS key. Supported ranges are 10/8, 172.16/12, 192.168/16 and 100.64/10. An address range cannot establish that a VPN is active. Never expose the port to the public internet. No relay, public hostname or third-party routing service is included.
