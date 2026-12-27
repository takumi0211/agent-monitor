#!/bin/bash
# Offline protocol tests. Never launch providers or write to the real report store.
set -eu
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
cp "${1:-build/agent-run}" "$scratch/agent-run"
export PATH="$scratch:$PATH" TRACE="$scratch/trace"
export CODEX_THREAD_ID=aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa
export ID=bbbbbbbb-bbbb-4bbb-bbbb-bbbbbbbbbbbb
cat > "$scratch/agent-report" <<'SH'
#!/bin/bash
echo "$*" >> "$TRACE"
SH
cat > "$scratch/claude" <<'SH'
#!/bin/bash
[ -z "${CODEX_THREAD_ID:-}${CLAUDE_CODE_SESSION_ID:-}" ] || exit 90
[ "$1" = --session-id ] && grep -q -- "--id $2" "$TRACE" || exit 91
echo "hello"
SH
cat > "$scratch/agy" <<'SH'
#!/bin/bash
printf '{\n"conversation_id":"%s",\n"status":"SUCCESS"\n}' "$ID"
SH
cat > "$scratch/codex" <<'SH'
#!/bin/bash
printf '{"type":"item.completed","thread_id":"invalid"}\n'
printf '{"type":"thread.started","thread_id":"%s"}\n' "$ID"
exit 17
SH
chmod +x "$scratch/"*
cd "$scratch"
for parent in codex claude agy; do
    origin="$parent:$CODEX_THREAD_ID"
    test "$(agent-run --parent "$origin" claude -p sample)" = "hello"
    agent-run --parent "$origin" agy -p sample > out
    grep -q SUCCESS out
    if agent-run --parent "$origin" codex exec sample > out; then exit 1; else test "$?" = 17; fi
    test "$(wc -l < out)" -eq 2
    for provider in agy codex; do grep -qx -- "--provider $provider --id $ID --parent $origin" "$TRACE"; done
done
test "$(wc -l < "$TRACE")" -eq 9
agent-run --from codex claude -p test >/dev/null
if agent-run --parent invalid claude -p test 2>/dev/null; then exit 1; fi
if agent-run --from codex codex exec resume old 2>/dev/null; then exit 1; fi
if agent-run --from codex agy --continue -p test 2>/dev/null; then exit 1; fi
test "$(wc -l < "$TRACE")" -eq 10
echo "Launcher protocol, parent validation and all nine provider pairs OK"
export CLAUDE_CODE_SESSION_ID="$ID"
test "$(agent-run --identify claude)" = "claude:$ID"
test "$(agent-run --identify codex)" = "codex:$CODEX_THREAD_ID"
if CLAUDE_CODE_SESSION_ID=bad agent-run --from claude claude -p test 2>/dev/null; then exit 1; fi
agent-run --from claude claude -p nested >/dev/null
tail -1 "$TRACE" | grep -q -- "--parent claude:$ID"
# A malformed or missing session event must not turn a completed action into a retry.
printf '#!/bin/bash\necho "unstructured output"\n' > "$scratch/agy"
agent-run --from codex agy -p sample > out 2> warning
grep -q "No confirmed" warning
grep -qx "unstructured output" out
test "$(wc -l < "$TRACE")" -eq 11
echo "Nested identity, unknown output and inherited parent checks OK"
