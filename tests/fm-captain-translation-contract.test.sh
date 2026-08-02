#!/usr/bin/env bash
# Static regression tests for the captain-facing plain-English translation
# contract owned by AGENTS.md section 9.
# shellcheck disable=SC2016
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

AGENTS="$ROOT/AGENTS.md"
BOOTSTRAP="$ROOT/.agents/skills/bootstrap-diagnostics/SKILL.md"
AFK="$ROOT/.agents/skills/afk/SKILL.md"
DECISION="$ROOT/.agents/skills/decision-hold-lifecycle/SKILL.md"
RECOVERY="$ROOT/.agents/skills/stuck-crewmate-recovery/SKILL.md"
HARNESS="$ROOT/.agents/skills/harness-adapters/SKILL.md"
CODEXAPP="$ROOT/.agents/skills/firstmate-codexapp/SKILL.md"
FMX="$ROOT/.agents/skills/fmx-respond/SKILL.md"
UPDATE="$ROOT/.agents/skills/updatefirstmate/SKILL.md"
AHOY="$ROOT/.agents/skills/ahoy/SKILL.md"
README="$ROOT/README.md"

section_9() {
  awk '
    /^## 9\. Escalation and captain etiquette$/ { found = 1 }
    found && /^## 10\. / { exit }
    found { print }
  ' "$AGENTS"
}

test_section_9_owns_positive_translation_contract() {
  local contract
  contract=$(section_9)
  assert_contains "$contract" "Every captain-facing message must translate internal state into the project outcome, consequence, and next decision." \
    "section 9 does not own the positive captain-facing translation contract"
  assert_contains "$contract" "Use the captain's nouns:" \
    "section 9 does not require captain-owned nouns"
  assert_contains "$contract" "When evidence uses an internal label, rewrite it before sending:" \
    "section 9 does not own the rewrite mapping list"
  pass "section 9 owns the positive captain-facing translation contract"
}

test_scout_remains_allowed_house_vocabulary() {
  local contract
  contract=$(section_9)
  assert_contains "$contract" "Scout and second mate are accepted Firstmate nautical house vocabulary and do not need translation" \
    "section 9 does not preserve scout as allowed Firstmate vocabulary"
  assert_not_contains "$contract" "scout -> investigation" \
    "section 9 must not map scout to investigation"
  assert_not_contains "$contract" "scout, ship" \
    "section 9 must not add scout to the internal-vocabulary ban"
  assert_not_contains "$contract" "secondmate -> domain supervisor" \
    "section 9 must not map secondmate to domain supervisor"
  pass "scout remains allowed in private captain chat"
}

test_compressed_safety_labels_have_plain_renderings() {
  local contract
  contract=$(section_9)
  for phrase in \
    "fail-closed" \
    "fails closed" \
    "fail-open" \
    "fails open" \
    "fail loudly"; do
    assert_contains "$contract" "$phrase" "section 9 does not cover compressed safety label '$phrase'"
  done
  assert_contains "$contract" "stops safely when something goes wrong" \
    "fail-closed behavior lacks a concrete plain rendering"
  assert_contains "$contract" "refuses rather than proceeding" \
    "fail-closed behavior lacks refusal wording"
  assert_contains "$contract" "steps aside and lets work continue when the check cannot complete" \
    "fail-open behavior lacks a concrete plain rendering"
  pass "compressed safety labels require concrete plain renderings"
}

test_mapping_list_covers_high_risk_internal_families() {
  local contract
  contract=$(section_9)
  for phrase in \
    "worktree, checkout, primary checkout, or local-main -> local copy" \
    "teardown -> cleanup" \
    "wake, watcher, heartbeat, stale, signal, or check -> notification" \
    "hold, gate, ask-user, needs-decision, blocked, or paused -> the concrete decision" \
    "done, failed, fix-review, checks-passed, cancelled, validation step, or pipeline state -> the concrete result" \
    "brief -> instructions" \
    "crewmate -> worker" \
    "harness, backend, runtime, or adapter -> worker runtime or tool" \
    "status file, metadata, state, task id, or raw path -> durable record"; do
    assert_contains "$contract" "$phrase" "section 9 mapping list is missing '$phrase'"
  done
  pass "section 9 maps high-risk internal vocabulary families"
}

test_verbatim_internal_evidence_is_rejected_from_chat() {
  local contract
  contract=$(section_9)
  assert_contains "$contract" "Never relay worker reports, status lines, tool output, validation-state labels, or decision records verbatim into captain chat." \
    "section 9 does not reject verbatim internal evidence in captain chat"
  assert_contains "$contract" "Private evidence reports may retain exact identifiers, paths, status lines, validation labels, and internal terms" \
    "section 9 does not preserve private evidence precision"
  assert_contains "$contract" "the captain-facing chat summary that points to the report still follows this translation rule" \
    "section 9 does not keep chat summaries plain English"
  pass "captain chat rejects verbatim internal evidence while private reports stay precise"
}

test_routine_no_action_response_is_event_scoped() {
  local contract
  contract=$(section_9)
  assert_contains "$contract" 'reply exactly `Captain, shipshape.` without characterizing the visible session' \
    "section 9 does not require the exact event-scoped routine no-action response"
  assert_not_contains "$contract" 'Captain, no decision is needed.' \
    "section 9 implies the visible session has no unrelated open decisions"
  pass "routine no-action response is exact and scoped to its event"
}

test_outward_facing_skill_points_reference_section_9_owner() {
  assert_grep "using \`AGENTS.md\` section 9's captain-facing translation contract" "$BOOTSTRAP" \
    "bootstrap diagnostics do not reference section 9 at captain handoff"
  assert_grep "Acknowledge** in \`AGENTS.md\` section 9 language" "$AFK" \
    "afk acknowledgement does not reference section 9"
  assert_grep "Captain, away mode is active; I will batch routine updates" "$AFK" \
    "afk acknowledgement lacks a local plain-English example"
  assert_grep "as decisions from Bearings' Captain's Call section under \`AGENTS.md\` section 9" "$DECISION" \
    "decision relay does not reference section 9"
  assert_grep "using \`AGENTS.md\` section 9; do not mention metadata, harness, window, or worktree" "$RECOVERY" \
    "stuck-worker failure does not reference section 9"
  assert_grep "under \`AGENTS.md\` section 9 that the requested worker runtime is not verified yet" "$HARNESS" \
    "runtime fallback does not reference section 9"
  assert_grep "use firstmate's own verified runtime for current work" "$HARNESS" \
    "runtime fallback does not require the current-work fallback"
  assert_grep "Do not pause current work for that future-verification choice, and never launch an unverified adapter." "$HARNESS" \
    "runtime fallback permits waiting on future verification or launching an unverified adapter"
  assert_grep "translate status prefixes and return-channel evidence through \`AGENTS.md\` section 9" "$CODEXAPP" \
    "Codex Desktop result reporting does not reference section 9"
  assert_grep "It supplements \`AGENTS.md\` section 9; apply both, and this public-channel rule wins wherever it is stricter." "$FMX" \
    "X reply safety does not state that it supplements section 9"
  assert_grep "under \`AGENTS.md\` section 9 without firstmate's internal vocabulary" "$UPDATE" \
    "Firstmate update reporting does not reference section 9"
  pass "outward-facing skill handoffs point to the section 9 owner"
}

test_section_9_owner_is_not_duplicated_into_skills() {
  local duplicate_count file
  duplicate_count=0
  for file in "$BOOTSTRAP" "$AFK" "$DECISION" "$RECOVERY" "$HARNESS" "$CODEXAPP" "$UPDATE"; do
    if grep -Fq "When evidence uses an internal label, rewrite it before sending:" "$file"; then
      duplicate_count=$((duplicate_count + 1))
    fi
  done
  [ "$duplicate_count" -eq 0 ] || fail "skills duplicated section 9's mapping owner"
  pass "skills cross-reference section 9 instead of duplicating the mapping list"
}

test_ahoy_is_an_internal_user_invocable_skill() {
  assert_present "$AHOY" "ahoy skill is missing"
  assert_grep 'name: ahoy' "$AHOY" "ahoy skill metadata has the wrong name"
  assert_grep 'user-invocable: true' "$AHOY" "ahoy skill is not user-invocable"
  assert_grep '  internal: true' "$AHOY" "ahoy skill is not internal"
  [ ! -e "$ROOT/skills/ahoy" ] || fail "ahoy must not exist in the public installer-facing skills directory"
  pass "ahoy is internal, user-invocable, and absent from public skills"
}

test_ahoy_readme_uses_cross_harness_convention() {
  assert_grep 'Claude and grok use the slash form shown here; codex uses the same names with `$`' "$README" \
    "README lost the cross-harness slash and dollar convention"
  assert_grep '| `/ahoy`' "$README" "README built-in skills table does not list /ahoy"
  pass "README lists ahoy under the shared cross-harness invocation convention"
}

test_ahoy_owns_the_verified_fleet_update_contract() {
  assert_grep 'bin/fm-fleet-snapshot.sh --json' "$AHOY" \
    "ahoy does not gather the deterministic live fleet snapshot"
  assert_grep 'independently re-verify every claim before reporting it as fact' "$AHOY" \
    "ahoy does not require independent live verification"
  assert_grep 'verify every PR/MR and every live crew mentioned in the report' "$AHOY" \
    "ahoy permits sampled verification"
  assert_grep 'Every ordinary task worker' "$AHOY" \
    "ahoy does not require live task-worker checks"
  assert_grep 'Every secondmate' "$AHOY" \
    "ahoy does not handle secondmate status separately"
  assert_grep 'never inspect its pane or chat' "$AHOY" \
    "ahoy permits secondmate pane inspection"
  assert_grep 'tmux capture-pane -t <window> -p -S -150' "$AHOY" \
    "ahoy does not name the live pane evidence path"
  assert_grep 'SHIPPED requires explicit terminal evidence.' "$AHOY" \
    "ahoy does not protect the shipped status"
  assert_grep 'Overwrite `data/ahoy-last-report.md` with the exact report just composed' "$AHOY" \
    "ahoy does not persist its verified report for delta checks"
  pass "ahoy owns independently verified live fleet updates"
}

test_ahoy_owns_colored_status_and_reporting_only_safety() {
  local marker
  for marker in SHIPPED "IN PROGRESS" "NEEDS YOUR CALL" WAITING BLOCKED QUEUED; do
    assert_grep "$marker" "$AHOY" "ahoy is missing the $marker status"
  done
  assert_grep 'it never merges, tears down, dispatches, or mutates project or backlog state as a side effect of reporting' "$AHOY" \
    "ahoy does not preserve its reporting-only authority boundary"
  assert_grep 'Never include secret values, tokens, or credentials in the report' "$AHOY" \
    "ahoy does not protect secret material"
  assert_no_grep 'Give the captain a concise session-only recap without gathering fresh state.' "$AHOY" \
    "ahoy regressed to the public session-recap variant"
  pass "ahoy keeps its colored status vocabulary and reporting-only safety"
}

test_ahoy_user_role_injections_share_one_marker() {
  local daemon grok_guard opencode_guard opencode_watch pi_guard pi_watch owner sessionstart spawn
  daemon=$(cat "$ROOT/bin/fm-supervise-daemon.sh")
  grok_guard=$(cat "$ROOT/bin/fm-turnend-guard-grok.sh")
  opencode_guard=$(cat "$ROOT/.opencode/plugins/fm-primary-turnend-guard.js")
  opencode_watch=$(cat "$ROOT/.opencode/plugins/fm-primary-watch-arm.js")
  pi_guard=$(cat "$ROOT/.pi/extensions/fm-primary-turnend-guard.ts")
  pi_watch=$(cat "$ROOT/.pi/extensions/fm-primary-pi-watch.ts")
  owner=$(cat "$ROOT/bin/fm-operational-input.sh")
  sessionstart=$(cat "$ROOT/bin/fm-sessionstart-nudge.sh")
  spawn=$(cat "$ROOT/bin/fm-spawn.sh")

  assert_contains "$owner" 'FM_OPERATIONAL_PREFIX="${FM_OPERATIONAL_MARK}FIRSTMATE_OP: "' \
    "canonical owner lost the landed Ahoy prefix"
  assert_contains "$sessionstart" 'fm_operational_input_encode session-start' \
    "session-start does not use the canonical typed constructor"
  assert_contains "$daemon" 'fm_operational_input_encode away-supervisor' \
    "away-mode does not use the canonical typed constructor"
  assert_contains "$grok_guard" 'fm_operational_input_encode turn-end-guard' \
    "Grok guard does not use the canonical typed constructor"
  assert_contains "$opencode_guard" 'encodeFirstmateOperationalInput(' \
    "OpenCode guard does not use the cross-language constructor"
  assert_contains "$opencode_guard" '"turn-end-guard"' \
    "OpenCode guard does not retain its exact current kind"
  assert_contains "$opencode_watch" 'encodeFirstmateOperationalInput(paths.root, "watcher"' \
    "OpenCode watcher does not retain its exact current kind"
  assert_contains "$pi_guard" 'encodeFirstmateOperationalInput(' \
    "Pi guard does not use the cross-language constructor"
  assert_contains "$pi_guard" '"turn-end-guard"' \
    "Pi guard does not retain its exact current kind"
  assert_contains "$pi_watch" '"watcher"' \
    "Pi watcher does not retain its exact current kind"
  assert_contains "$spawn" 'encode launch-brief' \
    "cross-harness launches do not use the canonical launch-instruction kind"
  for producer in "$daemon" "$grok_guard" "$opencode_guard" "$opencode_watch" "$pi_guard" "$pi_watch" "$sessionstart" "$spawn"; do
    assert_not_contains "$producer" 'FIRSTMATE_OP: ' \
      "a current producer copied the canonical marker grammar"
  done
  pass "ahoy: one canonical owner constructs typed operational input for every Firstmate-controlled user-role producer"
}

test_section_9_owns_positive_translation_contract
test_scout_remains_allowed_house_vocabulary
test_compressed_safety_labels_have_plain_renderings
test_mapping_list_covers_high_risk_internal_families
test_verbatim_internal_evidence_is_rejected_from_chat
test_routine_no_action_response_is_event_scoped
test_outward_facing_skill_points_reference_section_9_owner
test_section_9_owner_is_not_duplicated_into_skills
test_ahoy_is_an_internal_user_invocable_skill
test_ahoy_readme_uses_cross_harness_convention
test_ahoy_owns_the_verified_fleet_update_contract
test_ahoy_owns_colored_status_and_reporting_only_safety
test_ahoy_user_role_injections_share_one_marker
