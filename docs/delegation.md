# Linking agents across apps

Agent Monitor can read a provider's own subagent tree. A separate CLI launched from a shell often has no record of who started it. A short task can also finish between the five-second scans. Use the bundled `agent-run` for **new, noninteractive CLI workers** to record the relationship independently of the menu bar app.

## Quick start

After installing in `~/Applications`, run this inside a Codex thread that has permission to start a worker. The example uses the configured Claude account and may consume quota.

```sh
run="$HOME/Applications/Agent.app/Contents/MacOS/agent-run"
"$run" --identify codex
"$run" --from codex claude -p "Review README.md for broken links. Do not edit files."
```

The first command prints the parent identifier locally. The second starts a worker. The list should show the worker under that thread once both sessions are visible. Keep identifiers out of public issues.

## Configure your agents

Choose the file for each **calling** app. Append the following guidance, replacing `ORIGIN` with the value from the table. Use your actual installation path. The app installer never edits your instructions.

| Calling app | Global instructions | ORIGIN | Required evidence |
| --- | --- | --- | --- |
| Codex | `~/.codex/AGENTS.md` | `codex` | `CODEX_THREAD_ID` in the calling shell |
| Claude Code | `~/.claude/CLAUDE.md` | `claude` | `CLAUDE_CODE_SESSION_ID` in the calling shell |
| Antigravity | `~/.gemini/GEMINI.md` | `agy` | A verified CLI ancestor with an open conversation lock |

```text
When already authorized to delegate, prefix a new external CLI worker command
with "$HOME/Applications/Agent.app/Contents/MacOS/agent-run" --from ORIGIN.
Use this for fresh claude -p, agy -p and codex exec tasks only.
Keep native subagents, interactive sessions and resumes unchanged.
Never guess a parent ID or repeat work merely to repair a missing link.
```

Some desktop shells have no CLI ancestor. If you know the exact immediate parent, replace `--from ORIGIN` with `--parent provider:UUID`. If it cannot be verified, leave the task unlinked. An invalid parent stops the launch before the worker starts. The launcher passes the requested tools, model and permission options to the provider. It does not grant permission to delegate.

## How recording works

| Worker | Registration point | Output |
| --- | --- | --- |
| Claude Code | A fresh UUID is registered before startup and passed as `--session-id` | Original CLI output |
| Antigravity CLI | An open presence file during execution or the final JSON `conversation_id` | JSON |
| Codex | A `thread.started` event containing `thread_id` | JSON Lines |

The launcher strips inherited Codex and Claude session IDs from the child environment so a grandparent cannot be mistaken for the immediate caller. It forwards output and preserves the provider exit code. The sibling [agent-report](reference.md#report-a-task-locally) writes the IDs locally. It never creates a visible task by itself. A failed Claude launch can leave an unused ID mapping.

If the worker exits before publishing its ID, the output is malformed, or a JSON response exceeds the 16 MiB parsing limit, a link can be missing. A warning after startup does not mean the task should be retried. [Link the existing sessions](reference.md#link-two-existing-sessions) if both IDs are known. Reports remain local until removed. Commands that bypass the launcher rely on [best-effort detection](reference.md#how-agent-links-workers).
