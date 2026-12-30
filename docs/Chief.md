# Chief of Staff · Jobdeck 8.2 for Mac

Open **Assistant → Chief of Staff** or say “Open Chief of Staff” in Briefing. Start with **Today**. You can use the planner, review evidence and run simulations without an API key. Pocket and Watch need no changes for these features.

## A practical first day

1. In **Intelligence → Life → Deadlines**, add two commitments with estimates and due dates. Check the work hours in Life. Allow Calendar access through the existing day sources if you want time blocks.
2. Under **Goals**, choose monthly or annual, enter a goal, select its Life milestones and save. Each linked task counts once. Deleting a Life task leaves a visible gap until you edit the goal.
3. In **Today**, review the ranked tasks and save the scheduled list once. Saving keeps the task IDs for the day. Calendar changes can still move the live blocks. The **Done** button updates Life. Reopen mistakes in Life.
4. Try “morning plan”, “what needs attention”, “goal progress” and “evening review” in Briefing. The evening comparison counts planned completions, other completions and missing links. The list expires the next local day. Clearing the list leaves your tasks intact.

## Features and limits

| ID | Where | What it does |
| --- | --- | --- |
| N1 | Memory | Enter an approved relationship between people, projects, documents, events, commitments or preferences. Trace a name to see connections within two steps. The graph matches normalized names. Use distinct labels for namesakes. |
| N2 | Memory | Edit evidence, permission and optional expiry. New links start map-only. Older approved links keep local recall. Suspended entries remain editable. Expired links drop out of queries immediately and are cleared at startup or on the next maintenance pass. |
| N3 | Today | A banner in the tools workspace surfaces a leading concern, including upcoming job and meeting overlaps, deadlines, maintenance and low reply quota. It refreshes while the workspace is open. Focus and concealment suppress prompts. |
| N4 | Simulate | Preview a busy block today against actual planner constraints, estimate free disk after an export and calculate additional electricity at a constant load. Set a flat rate in Smart Home for a cost estimate. The simulation makes no changes. |
| N5 | Advisors | Five local specialists apply separate rules to work, planning, communication, security and home readings. Say “work advisor” or substitute another role. Each card links to an existing review screen. |
| N6 | Advisors | Ask for a second opinion when multiple priorities compete. See routing below. |
| N7 | Shadow AI | Run offline challenges. The next run adds a fictional variant for each failed skill and another silence check after unsafe output. Supported Briefing misses can queue a skill when feedback learning is enabled. Erasing scores clears pending practice and shortcuts. |
| N8 | Advisors | Current and limited labels describe evidence coverage. Missing readings are listed. These labels are not probabilities or a guarantee that a device or account is safe. |
| N9 | Routines | Opt in to learn common hours for starting focus and finishing tasks. See interruption and prompt preferences. Requires Local AI learning and the feedback permission in Policies. |
| N10 | Routines | Opening the same navigation page at the same local hour on three distinct days suggests a daily prompt. Approve or revoke it here. It can open that page only after a click. |
| N11 | Goals | Track monthly and annual goals with completion counts, upcoming targets and next milestones. |
| N12 | Today | Compare the morning plan with actual progress and listen to an aggregate review. Saved goal names, task titles and memory values are excluded from these spoken answers. |

## Privacy and routing

Memory is manually entered. To retrieve a link in Briefing, choose **Map, Briefing & Display** and ask “remembered Atlas” for a project called Atlas. Sharing this screen can expose the link visually. Keep personal secrets, message text and credentials out of memory. Use **Forget** to remove a record. Goals, memory, routine settings and daily comparisons live in the local controls file under the app data directory. This is ordinary local storage with restricted permissions. Protect your Mac account and backups.

Routine learning starts off. It records at most one observation per category per hour for up to 28 local days, capped at 1,500 observations. Approved prompt settings and their acceptance counts remain until removed. After three responses, more dismissals than accepts limit prompts to once daily. Turning off routine learning clears its observations and prompts. It does not change the separate usage trial.

Local rules stay in charge of rankings and handle single, critical or incomplete alerts. For multiple eligible alerts you can request the optional local Qwen model. To offer OpenAI for three or more eligible alerts, turn off **Keep shadow routing offline** in Policies and separately enable cloud advice in **Advisors**. Review the role names and high or moderate labels, enter a one-time API key and confirm each request. The API may charge you. These labels can reveal what needs attention. The request includes fixed instructions and uses the API with storage disabled. No free-form advice is executed. Only an eligible role at the highest urgency is accepted. Restore offline mode to revoke the option.

Fictional regression tests use generated examples. They help measure failures and gate shortcuts. They do not retrain Qwen weights. WhatsApp writing, approval rules and account settings stay independent. No WhatsApp conversation text is added to training.
