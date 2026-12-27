# Agent

Track Claude Code, Codex, and Antigravity from the macOS menu bar. See which agents are working, which ones need input, and what each subagent is trying to finish.

Agent checks local session records every five seconds. Monitoring works without an API key. Optional AI summaries are off by default.

![Agent showing a sample release team with one approval pending](docs/team.png)

*The screenshot uses fictional tasks.*

## Build and run

Requires macOS 15 or later and Xcode 16 or later, or the corresponding Command Line Tools.

```sh
git clone https://github.com/takumi0211/agent-monitor.git
cd agent-monitor
bash build.sh
open build/Agent.app
```

Click the circular icon in the menu bar. Quit any running copy before replacing it. The build script signs the app locally with an ad hoc signature. To install outside the repository, run `bash build.sh "$HOME/Applications"`. The installer verifies the staged bundle, swaps it into place on the same volume, and checks the signature again.

## Find tasks that need attention

The list opens on **All** so unrelated agents remain visible alongside the current team. Model names appear when available. The menu bar shows the number of running tasks. When a task needs input or approval, the icon changes to **!** and the number shows how many tasks are waiting. Review and approve requests in the original app.

| View | What it shows |
| --- | --- |
| Team | Descendants of the selected parent, with nested groups |
| All | Running and waiting tasks, plus inactive tasks updated in the last five minutes |
| Live | Running and waiting tasks |
| Wait | Requests for input or approval |

In **All**, click a parent name to focus its tree. Use the arrows beside the tree to move between teams. The chevron beside a parent folds its descendants without hiding their waiting count. Live and Wait stay flat. An expired parent may remain as a dimmed label while its children are active. It does not count as a task.

Click a branch, a leaf row or the info button beside a parent to inspect it. Selecting a branch in All unfolds the path to the task. Choose **View subagents** to explore its team, or **Back** to return to the overview. **Open** tries to bring the relevant thread, terminal, or app forward. A CLI child follows its native parent to the terminal. Codex CLI lookup requires a single matching process with the session log open. An exited process or an ambiguous match can prevent navigation. If macOS Accessibility access is available, Agent can also raise a matching window by title. Monitoring does not require that permission.

The diagram shows up to 26 direct subagents or two levels of a nested team in up to 12 columns. Click an intermediate parent name to explore deeper levels. Open **+N** to inspect additional tasks, including deeper descendants. Each node uses the same provider icon as its row. Top-level threads use the title from the source app when available. Luna can still provide their one-line description and name subtasks. The laptop represents you and is excluded from all counts. Green means running, amber means waiting, a check mark means complete, and an outline means idle or unknown. The list shows the full team.

Right-click a task to edit its goal. Rename top-level threads in their source app. For subtasks or threads without a source title, choose **Edit name & goal** to set a local name. Only edited fields become manual overrides. Manual goals take precedence over direct reports, followed by AI summaries. Choose **Use automatic summary** to clear both overrides. Right-click the menu bar icon to toggle summaries or quit.

## Local data and accuracy

Agent reads recent activity from local records. It generally covers the last 24 hours.

- **Claude Code** uses `~/.claude/sessions` and `~/.claude/projects`. Live sessions stay in All even if their last turn was more than a day ago. Native subagent detection covers direct children with metadata. A child with an open tool call may appear active for up to ten minutes without fresh output.
- **Codex** uses `~/.codex/state_5.sqlite` and `~/.codex/sessions` and reads unarchived threads updated in the last 24 hours plus the three most recent threads. An open tool call can keep a task active for up to an hour. An approval without a matching ID may remain visible until the turn ends.
- **Antigravity** reads the Desktop and CLI indexes under `~/.gemini` in read-only mode. It includes recent conversations and the latest three per store, deduplicates conversation IDs, and combines both sources in Activity. Waiting flags can remain active for up to 24 hours. If an index read fails, Agent displays a warning and retains the last available results. Tool names, waiting reasons, and the originating terminal may be unavailable.

An Antigravity CLI print job can start before its index entry exists. Agent checks for an open conversation presence file held by the current user's `agy` process. It merges the live job with the index by conversation ID. An old lock file alone never counts as activity. Agent reads local process arguments to identify print mode and model flags for supported CLIs. It does not persist command lines. The optional expanded summary scope can use the request following a print flag. Unindexed jobs without an identifiable open presence file can be missed.

**Output / min** estimates output tokens from running tasks over the last 60 seconds. The ≥ symbol indicates partial coverage. A dash means the count is unknown.

Inactive tasks disappear from the list and tree after five minutes. This leaves the original logs untouched. **Activity** combines overlapping intervals per provider over the last 24 hours and can include waiting time. Antigravity estimates rely on step metadata. On restart, only intervals recoverable from available local logs are shown.

Large logs, delayed writes, missing approvals, format changes, and unexpected exits can affect accuracy. Agent does not infer parent relationships for independently launched CLI processes. Use a local report to link them.

## Optional Luna summaries

Open the info panel and enable **Luna summaries** to generate short Japanese task names, one-line descriptions and completion criteria. Agent uses your authenticated Codex CLI and its usage allowance. This requires access to `gpt-6-luna`. Existing preferences carry over across upgrades.

**Keep summaries off for sensitive work.** When enabled, Agent sends the title and opening request excerpt (up to 320 characters each) and up to three recent tool names through Codex CLI. Codex excerpts can include a direct assignment from the parent to that subagent. Indexed Antigravity summaries use the title only. Agent attempts to mask URLs, email addresses, paths, and credentials, but sensitive text can remain. Fully masked requests are skipped. It omits full conversations and tool output. Disabling summaries does not cancel an in-flight request.

Agent prioritizes live work and batches up to 20 tasks. The default scope waits at least five minutes between attempts per task. Expanded scope treats a changed masked request or title as a new task. By default it skips older completed tasks and tasks with manual or directly reported goals. When the recent tool list changes during a run, the description can refresh after five minutes. Descriptions infer intent from limited context and cannot confirm progress.

The additional scope switch includes all listed history, subtasks and tasks with existing goals. It also allows a masked excerpt of the argument immediately following `-p` or `--print` for unindexed Antigravity CLI jobs and live Claude Code jobs missing a logged request. This can increase usage. Both switches are off on fresh installs. Local names and goals take precedence over Luna. Repeated failures increase the retry delay up to one hour. Inactive tasks stop retrying after three failed attempts for the same input.

Summaries are cached in user preferences and may be inaccurate. The summarizer runs in a temporary directory in read-only, ephemeral mode with user configuration, shell tools, apps, hooks, and web search disabled. It cannot approve requests.

## Report a task locally

The bundled `agent-report` tool can supply a task name, goal, parent, state, tool, or waiting reason. It writes local files without requiring a server or changing Claude Code or Codex hooks.

```sh
report=build/Agent.app/Contents/MacOS/agent-report
"$report" --help
"$report" --provider codex --goal "Pass all regression tests" --state running
```

The second command uses `CODEX_THREAD_ID`. Supply `--id UUID` explicitly when running outside a Codex thread. Supported providers are `codex`, `claude`, and `agy`. Use `--parent codex:UUID` or `--parent claude:UUID` to link sessions across providers.

Reports live in `~/Library/Application Support/Agent/Reports` and apply only to detected sessions. State, tool, and reason expire independently after 120 seconds at most. Ordinary output within a running turn preserves the report. A new turn or a later waiting or completion event can supersede it. Names, parents, and goals persist.

## Tests and bug reports

```sh
bash test.sh          # Run synthetic fixtures
bash test.sh --local  # Also check local history, requires at least one session
bash test.sh --ui     # Exercise a real AppKit window with fictional tasks
bash Scripts/check-install.sh  # After building, verify fresh install and replacement
```

Use fictional tasks when filing an issue. Logs, reports, and cached summaries can contain personal information. To produce a sample screenshot, run `build/Agent.app/Contents/MacOS/Agent --capture` after building. It writes `preview.png` using fictional data.

## Development

See [CONTRIBUTING.md](CONTRIBUTING.md) for the source layout, test modes, and release checks.

## License

[MIT](LICENSE) © 2026 takumi0211. Provider icons come from [CodexBar](Assets/provenance.json) under its [MIT license](Assets/CodexBar-LICENSE). Product names and trademarks belong to their respective owners. This is an independent project.
