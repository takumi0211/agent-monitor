# Contributing to Agent

Agent runs on macOS 15 or later. The app and the report tool build with the Swift compiler and system frameworks. Start with `bash test.sh` and `bash build.sh` from the repository root.

## Where behavior lives

| Directory | Responsibility |
| --- | --- |
| `Sources/App` | Menu bar lifecycle, settings, polling and focus routing |
| `Sources/Domain` | Session identity, ordering, selection, drafts and activity intervals |
| `Sources/Providers` | Read-only provider adapters and report reconciliation |
| `Sources/Summaries` | Input filtering, scheduling, CLI invocation and response validation |
| `Sources/Views` | SwiftUI presentation and accessibility |
| `Run` | Parent identification, child launch and provider output parsing |
| `Report` | The standalone local reporting command |
| `Tests` | Synthetic provider histories, CLI checks, model and window tests |
| `Scripts` | App bundle replacement and upgrade checks |

## Before opening a pull request

1. Reproduce the problem with a small fictional event stream or database. Include the expected state after each relevant event. Keep time and identifiers deterministic where possible.
2. Run `bash test.sh`. The default suite uses synthetic data, a temporary report directory and isolated settings. It does not run a model. A failing assertion stops the suite.
3. For visual changes, run `bash test.sh --ui` in an unlocked desktop session. It opens a temporary window, sends events inside that process and saves sample screenshots in `build/qa-*.png`. Check the layout at normal size. For provider changes, `bash test.sh --local` also reads local session records and prints aggregate checks. Never attach private logs to an issue.
4. Run `bash build.sh` followed by `bash Scripts/check-install.sh`. A clean checkout should pass both. Keep the bundle identifier stable to preserve existing preferences.
5. Check `git diff --check`. Use `xcrun swift-format format -i -r Sources Report Run Tests Scripts` when formatting Swift sources. Keep unrelated reformatting out of focused fixes.

The optional `bash test.sh --live` sends two fictional tasks to the configured Codex CLI. It requires model access and consumes quota. Use it only when testing that integration. Never enable it in CI.

## Launcher tests

`bash test.sh` builds the launcher and runs `Tests/LauncherChecks.sh` with isolated fake providers and a fake report sink. The nine explicit parent/child combinations exercise protocol handling. These checks do not establish support for every desktop shell. Verify that nested launches keep their immediate parent, that malformed output never triggers a retry, and that caller IDs are removed before starting a new worker.

## Review checklist

- A pending action must stay associated with its own tool call. If ownership is ambiguous, omit the tool name.
- A session can outlive its process. Check both the session and the process lifetime before marking a resumed child active.
- Keep local monitoring independent of summaries. Add redaction tests for changes to outbound fields. Never include raw prompts, tool responses or account data in diagnostics.
- Keep generated bundles, local settings and real session records out of Git. Use the fictional team in `--capture` for documentation.
