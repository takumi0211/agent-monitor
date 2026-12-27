# Agent Monitor reference

[Back to the quick start](../README.md#quick-start)

## Local data and accuracy

Agent reads recent activity from local records. It generally covers the last 24 hours.

- **Claude Code** uses `~/.claude/sessions` and `~/.claude/projects`. Live sessions stay in All even if their last turn was more than a day ago. Native subagent detection covers direct children with metadata. A child with an open tool call may appear active for up to ten minutes without fresh output.
- **Codex** uses `~/.codex/state_5.sqlite` and `~/.codex/sessions` and reads unarchived threads updated in the last 24 hours plus the three most recent threads. An open tool call can keep a task active for up to an hour. An approval without a matching ID may remain visible until the turn ends.
- **Antigravity** reads the Desktop and CLI indexes under `~/.gemini` in read-only mode. It includes recent conversations and the latest three per store, deduplicates conversation IDs, and combines both sources in Activity. Waiting flags can remain active for up to 24 hours. If an index read fails, Agent displays a warning and retains the last available results. Tool names, waiting reasons, and the originating terminal may be unavailable.

An Antigravity CLI print job can start before its index entry exists. Agent checks for an open conversation presence file held by the current user's `agy` process. It merges the live job with the index by conversation ID. An old lock file alone never counts as activity. Agent reads local process arguments to identify print mode and model flags for supported CLIs. It does not persist command lines. The optional expanded summary scope can use the request following a print flag. Unindexed jobs without an identifiable open presence file can be missed.

**IN / CACHE / OUT** separates new input, cached reads and output. Hover for unrounded counts. These counts appear only in the session inspector. The k, M and B suffixes represent thousands, millions and billions. Activity keeps its separate 24-hour window.

Codex uses cumulative usage when available for main sessions and subtracts cache reads from input. Child sessions use individual usage events to avoid inheriting the parent’s history. Claude Code counts messages once by ID and includes cache writes in IN. Antigravity only contributes recorded output. Bounded history and missing fields can limit coverage. **≥** marks partial counts and **—** indicates missing data.

**Token/s** shows the average output tokens per second over the last 60 seconds. The dashboard adds the known counts from running tasks before dividing by 60. The ≥ symbol indicates partial coverage. A dash means the count is unknown.

Completed tasks leave the list and tree after ten minutes. Failed, idle and unknown tasks leave after five minutes. This leaves the original logs untouched. **Activity** combines overlapping intervals per provider over the last 24 hours and can include waiting time. Antigravity estimates rely on step metadata. On restart, only intervals recoverable from available local logs are shown.

Large logs, delayed writes, missing approvals, format changes, and unexpected exits can affect accuracy. Independent sessions appear at the top level.

### How Agent links workers

When Codex starts Claude Code or Antigravity CLI with `-p` or `--print`, Agent checks the live process for an inherited `CODEX_THREAD_ID`. It accepts a UUID only when it matches a local Codex thread. Agent checks the exact environment key without decoding unrelated values. It never matches by timing, folder or model name.

Agent keeps the child and parent IDs in local preferences across restarts. Links survive missing scans and expire ten minutes after the last live observation. Jobs that finish between scans, processes that strip the ID, and jobs completed before Agent first observes them may appear separately. Use [a local report](#link-two-existing-sessions) for persistent links or to correct the grouping.

## Optional Luna summaries

Open the info panel and enable **Luna summaries** to generate short Japanese task names, one-line descriptions and completion criteria. Agent uses your authenticated Codex CLI and its usage allowance. This requires access to `gpt-6-luna`. Existing preferences carry over across upgrades. The info panel shows the current state and the latest successful summary in the local cache. The CLI runs in ephemeral mode. Agent writes one local usage receipt per completed request with reported counts under `~/Library/Application Support/Agent/LunaUsage/YYYY/MM/DD` (UTC). Receipts contain a session identifier, timestamp, model and token counts. They omit prompts and answers. Compatible Token Ledger builds can import these receipts without adding summary tasks to Codex. Receipts remain after Luna is disabled. Prior summaries without usage records cannot be priced from their text.

**Keep summaries off for sensitive work.** When enabled, Agent sends the title and opening request excerpt (up to 320 characters each) and up to three recent tool names through Codex CLI. Codex excerpts can include a direct assignment from the parent to that subagent. Indexed Antigravity summaries use the title only. Agent attempts to mask URLs, email addresses, paths, and credentials, but sensitive text can remain. Fully masked requests are skipped. It omits full conversations and tool output. Disabling summaries does not cancel an in-flight request.

Agent prioritizes live work and batches up to 20 tasks. The default scope waits at least five minutes between attempts per task. Expanded scope treats a changed masked request or title as a new task. By default it skips older completed tasks and tasks with manual or directly reported goals. When the recent tool list changes during a run, the description can refresh after five minutes. Descriptions infer intent from limited context and cannot confirm progress.

The additional scope switch includes all listed history, subtasks and tasks with existing goals. It also allows a masked excerpt of the argument immediately following `-p` or `--print` for unindexed Antigravity CLI jobs and live Claude Code jobs missing a logged request. This can increase usage. Both switches are off on fresh installs. Local names and goals take precedence over Luna. Repeated failures increase the retry delay up to one hour. Inactive tasks stop retrying after three failed attempts for the same input.

Turning off Luna stops future requests. Previously generated summaries remain cached in user preferences and can still appear in the app. They may be inaccurate. The summarizer runs in a temporary directory in read-only, ephemeral mode with user configuration, shell tools, apps, hooks, and web search disabled. It cannot approve requests.

## Report a task locally

The bundled `agent-report` tool can supply a task name, goal, parent, state, tool, or waiting reason. It writes local files without requiring a server or changing Claude Code or Codex hooks.

```sh
report=build/Agent.app/Contents/MacOS/agent-report
"$report" --help
"$report" --provider codex --goal "Pass all regression tests" --state running
```

The second command uses `CODEX_THREAD_ID`. Supply `--id UUID` explicitly when running outside a Codex thread. Supported providers are `codex`, `claude`, and `agy`. Use `--parent codex:UUID`, `--parent claude:UUID`, or `--parent agy:UUID` to link sessions across providers.

Reports live in `~/Library/Application Support/Agent/Reports` and apply only to detected sessions. State, tool, and reason expire independently after 120 seconds at most. Ordinary output within a running turn preserves the report. A new turn or a later waiting or completion event can supersede it. Names, parents, and goals persist.

### Link two existing sessions

Right-click each task and choose **Copy session ID**. Replace the two UUID placeholders below with the IDs of the Codex child and the Claude Code parent.

```sh
report=build/Agent.app/Contents/MacOS/agent-report
"$report" --provider codex --id CHILD_UUID --parent claude:PARENT_UUID \
  --name "Database migration" --goal "Apply the reviewed schema"
```

## Opening a task

A CLI child follows its native parent to the terminal. Codex CLI lookup requires a single matching process with the session log open. An exited process or an ambiguous match can prevent navigation. If macOS Accessibility access is available, Agent can also raise a matching window by title. Monitoring does not require that permission.

## Diagram limits

The overview reserves space for independent threads before laying out their children and grandchildren in up to 12 columns. A single flat team can show up to 26 direct subagents. Select an intermediate parent and choose **Team** to explore deeper levels. Open **+N** to inspect additional tasks, including deeper descendants.

## Team history and costs

Agent records stable session IDs, parent links, display names, status, model, project labels, summaries or goals, and timestamps in `~/Library/Application Support/AgentLedger/work-v1.sqlite`. Treat this database as private. Titles and goals can contain sensitive text. The index retains the latest record and daily snapshots beyond the live list and 24-hour activity window. To clear the index, quit Agent and Token Ledger and remove the AgentLedger directory, including its WAL files. This also clears manual project overrides. Existing provider logs may populate the index again.

When enabled, Luna can suggest a project from the same masked input it already receives. Otherwise Agent uses the workspace name where possible. A parent without a project can inherit a majority label from its named children. A manual override in a compatible Token Ledger takes precedence.

Costs come from the companion app. Self covers recorded usage linked to the session. Team includes each known descendant once, even after it leaves the live list. Codex session amounts are allocations of daily model and service-tier estimates. Amounts are API equivalents, not bills. The rate uses changes in native daily spending over up to ten minutes and needs at least two fresh samples. A dash means no linked amount, and ≥ marks an incomplete team subtotal. Cache hit is cache reads divided by all input tokens. Older sessions can lack cost or relationship data.
