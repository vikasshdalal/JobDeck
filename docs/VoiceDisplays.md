# Voice and displays in Jobdeck 6.6

Press **⌘K → Studio** to choose conversation and display settings. Use **⌘K → Briefing** for questions. The extra listening options are off by default.

![Studio settings with fictional example data](images/studio.png)

## A first conversation

1. In Studio, allow follow-ups and wake-phrase interruption. Headphones reduce feedback.
2. In Briefing, turn on Speak answers, then click **Hands-free**. Wait for the listening indicator and say “Hello Orbit, start briefing.”
3. While an answer is playing, say “Hello Orbit, how much memory do I have?” Wait for the response. Ask “How much is free?” and then “Resume briefing.”
4. Click **Disarm** or leave Briefing to end capture. Use **Forget context** to clear the topic and section.

| Feature | Controls and limits |
| --- | --- |
| V19 · Conversation | Follow-ups get a 25-second window after each answer. After it expires, use the wake phrase again. Recognition runs in short on-device sessions. Check the listening indicator at the start of each session before speaking. |
| V20 · Interrupt | When enabled, Jobdeck also listens during hands-free playback. Start a new question with your wake phrase. A partial match to the full phrase can stop playback early. Click Stop audio for immediate silence. |
| V21 · Multiple steps | Try “Prepare my meeting, open Notes and remind me in ten minutes.” Review all steps before approving. Up to five supported steps can be joined with “then”. Unknown or duplicate steps block approval. Job changes get individual review. A failure stops later steps. Earlier changes remain in place. |
| V22 · Languages | Choose English (US), English (India) or Hindi in Studio. Try “मेरी मेमोरी कितनी है” or “WhatsApp quota kitna bacha hai”. Hindi and Hinglish support covers common status requests. Commands use English. Recognition depends on installed on-device language support, and Hindi playback needs a Hindi voice. Typed questions work without Dictation. |
| V23 · Adaptive replies | Select a personality. Adaptive speech uses direct phrasing and shortens long answers near calendar events or when resource pressure or Sentinel priorities need attention. Full answers stay visible. |
| V24 · Whisper | With Calendar connected, active timed appointments suppress assistant speech automatically. This is visual-only mode. It depends on available calendar data and cannot detect unscheduled calls. Turn it off in Studio if needed. |
| V25 · Mac actions | Try “Open Notes”, “Arrange windows” or “Run routine 1”. Configure saved workspace apps in Mac insights and allow workspace access in Policies. Positioning needs macOS Accessibility. Routines require existing approval, the routines policy and Assist or higher. The preview shows the actions. |
| V26 · Screen questions | In **Intelligence → Screen**, paste text or capture one frontmost window after the countdown. Screen Recording permission may be required. Check and redact the extract before clicking Ask locally or Speak question. Local Qwen uses the first 2,400 characters and up to 400 characters per question. Questions share that snapshot. Clear it, leave the page or wait five minutes after editing. Suggestions are visual, never commands. |
| V27 · Guided briefing | Start briefing covers the day, memory, jobs, WhatsApp quota and security. Spoken playback advances after each completed section. Ask something else, replay the current section, say “previous section” or resume at the next one. End closes the guide. |

To ask for **“Open the relevant documents”**, first enable meeting titles and add local files to **Intelligence → Library**. Jobdeck matches the next meeting against that session’s indexed documents and lists up to three text, Markdown or PDF paths for approval. Inspect them. Matching words can produce unrelated results. If no documents match, the sequence stays blocked.

## Displays

![Command galaxy with fictional devices and accounts](images/galaxy.png)

![Time tunnel with simulated activity and planned jobs](images/timeline.png)

| Feature | Where to try it |
| --- | --- |
| D9 · Energy core | In Studio and on dedicated displays, the projected sphere tracks listening, reply timing, local reasoning and warnings. The arcs respond to CPU usage. |
| D10 · Command galaxy | In **Devices**, switch between devices, workspace apps, projects represented by managed jobs, and approved relationships. Select a node or choose an entry below the map. |
| D11 · Time tunnel | In **Timeline**, drag through hourly bins covering the last and next 24 hours. Play advances the selection. Recorded activity and planned starts have different colors. Plans include calendar starts, a configured departure and known next daily or weekly job starts. Gaps may reflect missing sources. |
| D12 · Satellite | In **Network**, pick a destination or rotate the globe. Compare home, current and destination clocks. Weather and departure come from the existing Intelligence configuration. Selecting a city performs no weather lookup. Network dots need the optional offline region index and show approximate endpoints. |
| D13 · Adaptive Orbit | Press **⇧⌘D** and enable Adaptive in the sliders menu. The meeting context brings appointment information forward. Low disk space and thermal pressure move their readings to the top. Private mode limits the display to device information. |
| D14 · Multiple displays | In Studio, assign Adaptive, Travel and network, System health, Daily intelligence or Security per monitor. Choose Off to release a display. Assignments last for this session. |
| D15 · Desktop HUD | Turn on the transparent HUD in Studio for an upper-right resource panel with a short status. Click to expand. It shares the command island and can appear above other apps. |
| D16 · Hand navigation | In Orbit’s sliders menu choose **Start camera** and grant Camera permission. Move a visible hand horizontally to browse insights. Click the camera indicator to stop. Detection is local and limited to navigation. Leaving the window or covering the dashboard stops capture. |
| D17 · Priority spotlight | A new urgent Orbit signal briefly takes focus for eight seconds. Dismiss it, inspect it, or turn off the spotlight in the sliders menu. |
| D18 · Screen saver | Explore the interactive display in Orbit with Private on. For the macOS saver choose **Screen saver → Install screen saver** and select Jobdeck Orbit in System Settings. Use the saver options to choose a theme or minute rotation. Low Power Mode and Reduce Motion slow sampling and suspend animation. The separate saver only reads device statistics. macOS handles input, wake and locking. |

Keep the camera off during screen sharing unless you intend to use it. A wake phrase cannot verify a speaker. Review the requested actions and their targets before granting approval.
