# Agent Monitor

[![macOS checks](https://github.com/takumi0211/agent-monitor/actions/workflows/macos.yml/badge.svg)](https://github.com/takumi0211/agent-monitor/actions/workflows/macos.yml)
**macOS 15+** · SwiftUI · [MIT](LICENSE)

See which **Claude Code**, **Codex**, and **Antigravity** tasks need you. Follow a thread from the Mac menu bar to its subagents, inspect a pending tool call, and return to the original app to respond.

![Two teams in Agent Monitor. Database migration is waiting for approval under Release preparation.](docs/team.png)

*Fictional tasks. Codex-launched CLI workers can [link automatically](docs/reference.md#how-agent-links-workers). This mixed-provider example uses [explicit session links](docs/reference.md#link-two-existing-sessions).*

## Quick start

Build from source with Xcode 16 or later, or the corresponding Command Line Tools. Local monitoring needs no API key.

```sh
git clone https://github.com/takumi0211/agent-monitor.git
cd agent-monitor
bash build.sh
open build/Agent.app
```

Start a task in a supported app and click the circular menu bar icon. Agent checks local records every five seconds. **All quiet** means there are no visible tasks. If a task is missing, check [provider coverage](docs/reference.md#local-data-and-accuracy).

To install or update, quit Agent from its menu bar context menu, then run `bash build.sh "$HOME/Applications"` and open `~/Applications/Agent.app`. The script builds and verifies an ad hoc signed app locally.

## When an agent needs you

The menu bar normally counts running tasks. **!** switches the count to tasks waiting for input or approval.

1. Choose **Wait** and click a task to see its goal, current tool and waiting reason when available.
2. Choose **Open** to [locate the thread or terminal](docs/reference.md#opening-a-task). Review the request in the original app.
3. Return to **All** for the overview. Finished tasks leave the list after ten minutes. **Activity** keeps a rolling 24-hour view.

<details>
<summary>See a sample approval request</summary>

![Agent shows a Codex Shell request, its goal, parent thread and Open button.](docs/approval.png)

</details>

| View | What it shows |
| --- | --- |
| Team | Selected parent and its descendants, with collapsible groups |
| All | Running and waiting tasks, plus completed tasks from the last ten minutes and other inactive tasks from the last five minutes |
| Live | Running and waiting tasks |
| Wait | Requests for input or approval |

## Explore a team

- **Follow a thread.** The MacBook represents you. In **All**, independent threads share the first row under your Mac, even when another team is folded. Select a parent and choose **Team** to focus on its descendants. Use the arrows there to switch teams.
- **Read the branches.** Green means running. Amber flags a request for input. A check mark indicates completion. Hover over a node for its name and summary, or click to inspect it.
- **Fold a branch.** Use **−** and **+** in the diagram or the chevron in the list. In **Team**, clicking a parent row also folds or expands its group. Nested groups remember their state when you reopen the parent. The two views fold independently. Swipe horizontally on a row or use its side arrows to [browse large teams](docs/reference.md#diagram-limits).
- **Set a goal.** Right-click a task to edit its goal or give a subtask a local name. Rename titled parent threads in the source app. **Use automatic summary** clears both local overrides.

## Read token usage

Open a task to see **IN** (new input, including cache writes), **CACHE** (reused input) and **OUT** (output). Counts use k, M and B and stay visible for ten minutes after completion. Hover over a count for the full number. **≥** marks incomplete coverage and **—** means unavailable.

### Team costs

With a compatible local Token Ledger build, hover over an agent to see its individual and team costs. Click the dollar icon to vary ring thickness with cost. The inspector shows **Self**, **Team**, and the cache hit percentage. **Cost/h** tracks recent API-equivalent spending across providers. Unavailable values appear as a dash.

Agent keeps a [local history of session metadata](docs/reference.md#team-history-and-costs) after completed tasks leave the monitor. Agent works independently. The companion build that writes cost data is separate from this repository.

## Keep CLI workers under the right thread

Use [the bundled launcher](docs/delegation.md) for new cross-app workers. It records parent and child IDs even when the menu bar app is closed. The guide includes setup for Codex, Claude Code and Antigravity, plus limits for desktop sessions.

## Privacy and summaries

Monitoring reads local session records and infers status. Delayed writes and missing events can affect the results. Agent cannot approve requests.

**Luna is off by default.** Enabling it sends excerpts and tool names through your authenticated Codex CLI and consumes quota. Masking can miss sensitive text. Read [what gets sent and stored](docs/reference.md#optional-luna-summaries) before enabling it. Luna generates Japanese summaries and saves local usage receipts for compatible versions of Token Ledger. Some in-app help and consent text is also in Japanese.

## Development

See the [contributor guide](CONTRIBUTING.md) for test commands, source layout and install checks. To create a safe screenshot, run `build/Agent.app/Contents/MacOS/Agent --capture` after building. It writes fictional tasks to `preview.png`. Keep real prompts, logs and session IDs out of public issues.

## License

[MIT](LICENSE) © 2026 takumi0211. Provider icons come from [CodexBar](Assets/provenance.json) under its [MIT license](Assets/CodexBar-LICENSE). Product names and trademarks belong to their respective owners. This is an independent project.
