#!/usr/bin/env bash
# Launch-gate tests for the retired Kimi adapter.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

SPAWN="$ROOT/bin/fm-spawn.sh"
TMP_ROOT=$(fm_test_tmproot fm-kimi-harness)

assert_source_line() {
  local line=$1
  grep -Fqx -- "$line" "$SPAWN" || fail "existing launch template changed: $line"
}

test_existing_adapter_templates_remain_available() {
  assert_source_line "    claude) printf '%s' 'CLAUDE_CODE_ENABLE_PROMPT_SUGGESTION=false claude --dangerously-skip-permissions __MODELFLAG____EFFORTFLAG__\"\$(__OPINPUT__ encode launch-brief < __BRIEF__)\"' ;;"
  assert_source_line "    opencode) printf '%s' 'OPENCODE_CONFIG_CONTENT='\\''{\"permission\":{\"*\":\"allow\"}}'\\'' opencode __MODELFLAG__--prompt \"\$(__OPINPUT__ encode launch-brief < __BRIEF__)\"' ;;"
  assert_source_line "    grok) printf '%s' 'grok --always-approve __MODELFLAG____EFFORTFLAG__\"\$(__OPINPUT__ encode launch-brief < __BRIEF__)\"' ;;"
  assert_source_line "    *) return 1 ;;"
  assert_source_line "        printf '%s' 'codex __MODELFLAG____EFFORTFLAG__--dangerously-bypass-hook-trust --dangerously-bypass-approvals-and-sandbox \"\$(__OPINPUT__ encode launch-brief < __BRIEF__)\"'"
  assert_source_line "        printf '%s%s' \"\$harness\" ' __MODELFLAG____EFFORTFLAG__-e __PITURNEND__ -e __PIWATCH__ \"\$(__OPINPUT__ encode launch-brief < __BRIEF__)\"'"
  pass "fm-spawn: the accepted adapter templates remain available"
}

make_home() {
  local name=$1
  local home="$TMP_ROOT/$name/home"
  mkdir -p "$home/data" "$home/state" "$home/config" "$home/projects"
  printf '%s\n' "$home"
}

assert_kimi_refusal() {
  local name=$1 expected=$2 home out rc
  shift 2
  home=$(make_home "$name")
  rc=0
  out=$(HOME="$home" FM_HOME="$home" FM_ROOT_OVERRIDE='' \
    FM_STATE_OVERRIDE="$home/state" FM_DATA_OVERRIDE="$home/data" \
    FM_PROJECTS_OVERRIDE="$home/projects" FM_CONFIG_OVERRIDE="$home/config" \
    FM_SPAWN_NO_GUARD=1 "$SPAWN" "$@" 2>&1) || rc=$?
  [ "$rc" -ne 0 ] || fail "$expected accepted Kimi"
  assert_contains "$out" "kimi is not an accepted adapter: no primary turn-end guard exists" \
    "$expected did not name the missing primary guard"
}

test_kimi_adapter_is_refused_for_all_launch_kinds() {
  assert_kimi_refusal ordinary-crewmate "ordinary crewmate spawn" \
    kimi-ordinary-z1 /tmp/unused-project --harness kimi
  assert_kimi_refusal secondmate "secondmate spawn" \
    kimi-secondmate-z1 --secondmate --harness kimi
  assert_kimi_refusal secondmate-positional "positional secondmate spawn" \
    kimi-secondmate-z2 kimi --secondmate
  pass "fm-spawn: Kimi is refused for ordinary crewmate and secondmate launches"
}

test_harness_detection_prefers_ancestry_to_foreign_markers() {
  local dir fakebin cfg out
  dir="$TMP_ROOT/detection"
  fakebin=$(fm_fakebin "$dir")
  cfg="$dir/config"
  mkdir -p "$cfg"
  cat > "$fakebin/ps" <<'SH'
#!/usr/bin/env bash
set -u
field=
pid=
prev=
for arg in "$@"; do
  [ "$prev" = -o ] && field=$arg
  [ "$prev" = -p ] && pid=$arg
  prev=$arg
done
case "$FM_FAKE_HARNESS:$field" in
  unknown:comm=) printf '/bin/bash\n' ;;
  unknown:ppid=) printf '1\n' ;;
  unknown:args=) printf 'bash\n' ;;
  *:comm=) printf '/opt/%s/bin/%s\n' "$FM_FAKE_HARNESS" "$FM_FAKE_HARNESS" ;;
esac
SH
  chmod +x "$fakebin/ps"

  out=$(env -u CLAUDECODE -u PI_CODING_AGENT -u GROK_AGENT FM_FAKE_HARNESS=codex \
    PATH="$fakebin:$PATH" FM_CONFIG_OVERRIDE="$cfg" "$ROOT/bin/fm-harness.sh")
  [ "$out" = codex ] || fail "codex ancestry detection returned '$out'"
  out=$(CLAUDECODE=1 FM_FAKE_HARNESS=codex PATH="$fakebin:$PATH" \
    FM_CONFIG_OVERRIDE="$cfg" "$ROOT/bin/fm-harness.sh")
  [ "$out" = codex ] || fail "foreign CLAUDECODE overrode codex ancestry, got '$out'"
  out=$(CLAUDECODE=1 FM_FAKE_HARNESS=claude PATH="$fakebin:$PATH" \
    FM_CONFIG_OVERRIDE="$cfg" "$ROOT/bin/fm-harness.sh")
  [ "$out" = claude ] || fail "local claude ancestry returned '$out'"
  out=$(CLAUDECODE=1 FM_FAKE_HARNESS=unknown PATH="$fakebin:$PATH" \
    FM_CONFIG_OVERRIDE="$cfg" "$ROOT/bin/fm-harness.sh")
  [ "$out" = claude ] || fail "CLAUDECODE fallback without known ancestry returned '$out'"
  out=$(CLAUDECODE=1 FM_FAKE_HARNESS=codex PATH="$fakebin:$PATH" \
    FM_HOME="$dir/home" "$ROOT/bin/fm-supervision-instructions.sh" --repair-line)
  assert_contains "$out" "bin/fm-watch-checkpoint.sh" \
    "foreign CLAUDECODE selected the wrong primary supervision guard"
  assert_not_contains "$out" "bin/fm-watch-arm.sh" \
    "Codex supervision must not use the Claude watcher arm"
  pass "fm-harness: ancestry overrides a foreign marker while verified fallback remains intact"
}

test_existing_adapter_templates_remain_available
test_kimi_adapter_is_refused_for_all_launch_kinds
test_harness_detection_prefers_ancestry_to_foreign_markers
