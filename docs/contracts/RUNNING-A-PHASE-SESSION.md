# Running a phase session with LLM agents

This contract is for the manager of a Lungfish Genome Explorer (LGE) phase session. `docs/contracts/SCOPE-AND-DELIVERY.md` (SAD) wins over this file. The agent types in `.claude/agents/` set each role's model, effort, stop line and command rules, and a brief or prompt restates none of them (E-RUN-36). A prompt whose stop line differs from the type's says `Stop at N tool calls.` in its own words, never only in a brief (E-RUN-39). A rule here is one sentence that says what to do, tagged `(E-RUN-<n>)` for its reason in `~/lungfish-phase-records/llm/evidence/RUN.md`.

## Roles

- The manager runs on opus at effort xhigh (E-RUN-12). It never reads a contract, report or diff whole, writes no plan or record, drives no walk, runs no chain, package or publish, lands only by fast-forward and edits no code beyond a one-line fix. It writes a brief only for a fix, ruling, data or analysis agent, in at most 3,000 characters, and the planner writes every plan lane brief (E-RUN-28). The targets are 4 manager turns an agent and 15 a landed lane (E-RUN-24). No role runs on haiku.
- `lge-review` is one fresh agent a lane from the field it changes most, plus BIO for scientific output, at most two, none for a lane of only documentation or tests unless it writes a format or schema page a later lane implements (SAD, Bounded reviews, E-RUN-42). It starts after the lane ends, and only a ruling in the event log drops a review the brief names (E-RUN-1).
- `lge-fix` takes a review's findings from the lane head, and a fix that needs judgment runs as `lge-lane-opus` (E-RUN-13). A brief with no review findings goes to the planner as a lane (E-RUN-60).
- `lge-data` runs every staging, reproduction and analysis agent that changes no app code, and none runs as general-purpose (E-RUN-26).
- `llm-efficiency-monitor` runs after the last landing. Spawn it in the message that spawns the release agent (E-RUN-67), and again at the close when landings followed (E-RUN-2).

## Files the session keeps

`SCR` is the session's records folder outside the repository, and agents name its files with literal paths.

| File | Writer | Holds |
|---|---|---|
| `SCR/notes.md` | manager | The STATE block only, at most 3 KB, replaced at every landing and launch with `python3 scripts/session/put_state.py NOTES.md STATE.md`. It names each running agent with its type, model, effort and wait timeouts (E-RUN-10), the next launches and the end steps. A step is done only after its call ran, a text sent only after a transcript check shows it, every time comes from `date '+%H:%M'` or a tool's stamp, and an ended agent's calls from its notification's `tool_uses` (E-RUN-62) |
| `SCR/events.log` | manager | The only chronological record, one stamped line an event |
| `SCR/briefs/lane-<LANE>.md` | planner | The files, the change and the check that proves the lane, as `lge-planner` sets (E-RUN-3). A documentation brief gives each fact with its source, and a release-notes check goes in slices of about 40 claims (E-RUN-4) |

Reports go to `SCR/lanes/`, `SCR/reviews/` and `SCR/land/`, and the monitor's files and `done_ids.txt`, the ended agents' ids, to `SCR/llm/`.

## Session start

Before the first launch run `python3 scripts/session/preflight.py [--doctor] [--session-id ID]`. It exits 1 on an ACT line, which the manager acts on first, and with `--session-id` it prints ACT when the manager's transcript shows any effort but xhigh (E-RUN-29). `--start` fills the START prompt from `scripts/session/start-template.md` and the prompt holds nothing else. Before the first spawn, check that the checkout the agents load types from holds the program head's `.claude/agents/`, and put the stop line of a type that lands after the start into each prompt of that type as `Stop at N tool calls.` (E-RUN-56). Read `get_usage`, loaded by ToolSearch in one message with every other deferred tool except computer-use (E-RUN-20). The owner starts a phase session in bypass permissions (E-RUN-8). In the default mode a new `rm -rf` or git delete form runs only with the owner present.

## Rules for the manager

| Rule | What to do |
|---|---|
| Spawn | Paste each base commit into the prompt in full from `git rev-parse`. Every Agent call names the type, and sets `model` and `effort` where the type names none. The prompt opens with `You run as <agent type> on <model> at effort <level>.`, and a brief that delegates work names the same three for each agent. Every agent keeps each turn under 4 minutes, waits at most 4 minutes a call and writes a file in parts of at most 16,000 characters, one Write then Edits (E-RUN-15, E-RUN-30, E-RUN-48). A fix or plan-fill prompt says that a table a script writes changes only through that script, so the agent edits the script, reruns it and commits both (E-RUN-33). Commit a new type before the session that uses it |
| Queue, don't wait | A lane whose heavy step waits on a shared lock, the PAUSE file or the load launches it under `nohup` with a wrapper that waits, writes a Handoff with the PIDs and next commands, and ends (E-RUN-30). While a build hold stands, spawn no building lane, and a running lane queues its build under `nohup` behind the hold, writes its Handoff and ends (E-RUN-49) |
| Fresh worktrees | Spawn every lane, continuation and fix agent with `isolation: "worktree"`, reset by `lane_start.sh`. Start the longest chains first, and a continuation or a lane that builds on a reviewed lane from the previous head without waiting for a review or a landing |
| Fresh agents | Start each stage, fix round and continuation with a fresh agent briefed with files. Spawn an agent that needs a ruling after the ruling ends, with its items in the prompt, and send no new work to an agent past half its stop line (E-RUN-32). Answer a stopped agent by message within 4 minutes of its last turn, or start a fresh one. Only an agent that waits on the owner or a ruling, with under about 250K of context, resumes later by message (E-RUN-13) |
| Lane scope | A brief names a milestone of at most three work items. A sonnet lane holds at most two rows that each need a test that fails first, and a lane that clears the failing lines of a comparison test gets at most 6 named rows of one side (E-RUN-14). Before a lane spawn, count its milestone's items against this row and send a brief over three back to the planner to split (E-RUN-47) |
| Landing batches | A lane based on the program head whose review reads Merge with no fold lands by `git merge --ff-only`. Any other range waits for a batch of three or 45 minutes and goes to one `lge-land` agent. Land before the batch mark only for a lane spawned when it ends (E-RUN-54). A code milestone lands only in the same range as its Docker or device gate's pass (E-RUN-51). Fold at most two small review fixes into the brief as `path:line` and text. A review with three or more, or a fix that needs a measurement, a new test design or judgment, goes to a fix agent first. The unit tier runs as the Integration row of `docs/contracts/VERIFICATION-ORDER.md` sets, and once before a candidate (E-RUN-17) |
| Rulings | Route each open question as `docs/contracts/EXPERT-PANEL.md` sets under Rulings and disputes. Answer by message a question a recorded rule settles, and give the others to one `lge-ruling` agent a field once 8 gather or 20 minutes pass, unless one is an S1 or blocks a running chain, with `Stop at N tool calls.` in its prompt only where its items need more than the type's line (E-RUN-31, E-RUN-40). Rule a row that reads S1 if reachable before the next chain starts (E-RUN-5). Ask the owner in the wrap-up box or a plain message, name the default taken after 15 minutes, and keep launching the work that does not wait on it. Use AskUserQuestion only when nothing else can run (E-RUN-58) |
| Concurrency | At most 5 building agents (lanes, fix and landing agents, not reviews), launched only at a load average under 40 on galah, at most two cold builds (a fresh worktree's first `swift build`) at a time, each holding a slot under `SCR/build-slots/` that its build wrapper `scripts/session/build_slot.sh` takes and frees, and at most one building spawn a message (E-RUN-6, E-RUN-50). When another session's work runs at nice 15 to 20, judge the load by this session's own processes, while the cap and the memory alarm hold (E-RUN-35). While a peer's announced smoke or XCUI run lasts, renice this session to 20 and run one cold build at a time (E-RUN-65) |
| Quota pacing | Read `get_usage` at every landing. Keep the 5-hour figure under a straight line from the window start (20 points an hour) and hold every spawn at 75%. Project the weekly close from the rows left, each with a low and a high cost, at this week's dollars a point from two readings about 10 points apart (E-RUN-7). When the projection crosses the stop line, ask the owner which rows move on. Start no new lane past 92% of the week |
| Disk and snapshots | Remove a finished lane's build folder with `python3 scripts/session/reap_build.py <worktree> --done-ids SCR/llm/done_ids.txt --execute` once its last agent ended, or put the command in STATE for the owner when the permission mode refuses it. Thin the local snapshots in the same step and at the first reading under about 100 GB with `tmutil thinlocalsnapshots / 400000000000 4` (E-RUN-19). Archives go to `/Volumes/lge_scratch/lge/archive/`, and with that disk missing tell the owner and move none |
| Confirmed end | Start a review, a landing or a check of an agent's work only when `python3 scripts/session/agent_ended.py TRANSCRIPT.jsonl [--worktree DIR]` prints ENDED (E-RUN-37) |
| Own processes only | Stop only a process you started, by PID, never with `pkill` or `killall` (E-RUN-18). End a hung Lungfish app with `python3 scripts/session/end_hung_app.py --list`, then `end_hung_app.py PID [--execute]` |
| GUI walk | An `lge-walker` agent in background control runs the packaged walk of `docs/contracts/VERIFICATION-ORDER.md`, with or without the owner at the Mac (O126). The other rules are the Walk section of `docs/contracts/MACHINES.md`. The manager loads no computer-use tool (E-RUN-59) |

## The manager's context budget

Keep `"autoCompactWindow": 600000` in `~/.claude/settings.json`, never in the tracked `.claude/settings.json` (E-RUN-38).

- While agents or an outside job run over an hour, keep a background command that ends within about 55 minutes, such as the heartbeat, and answer its end with one short turn (E-RUN-22).
- Never load a skill in the manager (E-RUN-21).
- Keep the cwd inside the program worktree and run git there. Run `pwd` in the message that spawns a landing agent (E-RUN-11).
- Run one phase or one named task in a session, and hand an issue that two corrections did not fix to a fresh agent whose brief names the files and what the attempts showed (E-RUN-23).

## End check and heartbeat

While agents run, keep `bash scripts/session/heartbeat.sh --project DIR --session SID [--records SCR/llm]` in the background and `python3 scripts/session/memwatch.py --dir SCR/llm` for the memory alarm. The heartbeat runs `ctx_watch.py --calls` at its start, every 5 minutes and every minute within 75 calls of an agent's line, and ends its round when an agent's ledger calls reach the stop line of its prompt, the brief it names or its type (E-RUN-27, E-RUN-43, E-RUN-46). Relaunch the heartbeat in the message that sends the stop or answers its alarm (E-RUN-45). Add the stopped agent's id to `SCR/llm/stop_sent.txt` in that message, and the heartbeat skips its CALLS line.

| Signal | Threshold | Action |
|---|---|---|
| Pending tool call | over 15 minutes (`ctx_watch.py --stalled 900`) | Ask the agent, and stop it with a Handoff when it hangs |
| Lane size | past its stop line by the ledger's calls (`--calls`) or its token line (`ctx_watch.py --over K --busy`) | Send "Write your Handoff now and stop." at the line, never a later call number (E-RUN-16) |
| Refusals, polling, cache | guard rejections over 1% of turns or a new kind, poll-only turns over 10% of spend, any cache rebuild | Fix the command forms, waits and timeouts in the briefs |
| Burn, load, memory and quota | over about $120 an hour, above the 5-hour line, over 5 building agents, a load average over 40, a `memwatch.alarm` line, or a weekly projection over the stop line | Hold launches and tell the owner of the projection. End by PID the process a RUNAWAY or BIGPROC alarm line names. An OWNER line names a uid 0 process, so tell the owner and end nothing (E-RUN-44) |
| Free disk | under about 100 GB | Follow the row Disk and snapshots |

## End-of-session duty

A session with subagents, builds or over an hour ends with `python3 scripts/llm/session_ledger.py --md <file> <session id>` and a line in the session table. The ledger takes each agent's role from its `lge-` type, and from the description only for a general-purpose agent (E-RUN-34). A commit that changes `scripts/llm/` or `.claude/agents/` lands before the final candidate and runs `python3 -m unittest scripts/tests/test_session_ledger.py`. A commit that changes only `docs/contracts/` is release-neutral.

- A sentence added after one incident carries its date, and the monitor deletes it after two sessions without a repeat unless a script now holds it (E-RUN-25).
