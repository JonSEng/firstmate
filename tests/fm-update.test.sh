#!/usr/bin/env bash
# Tests for bin/fm-update.sh: fast-forward-only self-update of a running
# firstmate repo and every registered secondmate home.
#
# The guarantees under test mirror fm-fleet-sync.sh and prime directive #3:
#   - The running firstmate repo (on its default branch) fast-forwards from
#     origin; a leased secondmate home (detached HEAD on the default branch)
#     fast-forwards the same way.
#   - FAST-FORWARD ONLY: a tracked-dirty, diverged, offline, or wrong-branch
#     target is skipped and reported, never forced or stashed, so unlanded work
#     survives.
#   - Unrelated untracked files do not block an update. An incoming file adopts
#     identical local bytes silently, while different local bytes move to a
#     dated data/ backup and stop with one exact restore command.
#   - The update is a single-parent fast-forward (never a merge commit) and a
#     fast-forward of one worktree never disturbs another worktree's checkout
#     or the shared default branch.
#   - The caller-action summary is correct: reread-firstmate flips to yes only
#     when the instruction surface (AGENTS.md / bin / .agents/skills) changed, and
#     nudge-secondmates lists exactly the live secondmates that advanced.
#   - Secondmate homes resolve from both state/<id>.meta and the
#     data/secondmates.md registry, deduped, and the firstmate repo is never
#     re-processed as one of its own secondmates.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

UPDATE="$ROOT/bin/fm-update.sh"

# Deterministic, isolated git identity for fixture commits.
fm_git_identity fmtest fmtest@example.com

TMP_ROOT=$(fm_test_tmproot fm-update-tests)

# Build a fresh world: a bare origin seeded with one commit, a firstmate repo
# clone checked out on main, and a home dir with state/ and data/. Echoes the
# world dir. Files seeded: AGENTS.md, README.md, bin/tool.sh, and an internal skill note.
new_world() {
  local name=$1 w
  w="$TMP_ROOT/$name"
  mkdir -p "$w/home/state" "$w/home/data"
  # Fresh watcher beacon keeps fm-guard quiet.
  touch "$w/home/state/.last-watcher-beat"

  git init -q --bare "$w/origin.git"
  git -C "$w/origin.git" symbolic-ref HEAD refs/heads/main
  git clone -q "$w/origin.git" "$w/seed" 2>/dev/null

  printf 'v1\n' > "$w/seed/AGENTS.md"
  printf 'r1\n' > "$w/seed/README.md"
  mkdir -p "$w/seed/bin" "$w/seed/.agents/skills"
  printf 'echo a\n' > "$w/seed/bin/tool.sh"
  printf 's1\n' > "$w/seed/.agents/skills/note.md"
  git -C "$w/seed" add -A
  git -C "$w/seed" commit -qm c1
  git -C "$w/seed" push -q origin main

  git clone -q "$w/origin.git" "$w/main"
  git -C "$w/main" remote set-head origin main >/dev/null 2>&1 || true

  printf '%s\n' "$w"
}

# Add a secondmate home as a DETACHED worktree of the firstmate repo (matching
# how treehouse leases a secondmate home), plus its state meta. Args: world id.
add_sm() {
  local w=$1 id=$2
  git -C "$w/main" worktree add -q --detach "$w/$id" main
  {
    printf 'window=main:fm-%s\n' "$id"
    printf 'kind=secondmate\n'
    printf 'home=%s/%s\n' "$w" "$id"
  } > "$w/home/state/$id.meta"
  printf '%s\n' "$id" > "$w/$id/.fm-secondmate-home"
}

# Advance origin by one commit. mode=instr changes the instruction surface
# (AGENTS.md, bin, .agents/skills) plus README; mode=readme changes only README.
bump_origin() {
  local w=$1 mode=$2
  git -C "$w/seed" pull -q origin main >/dev/null 2>&1 || true
  printf 'r-%s\n' "$mode" >> "$w/seed/README.md"
  if [ "$mode" = instr ]; then
    printf 'v2\n' > "$w/seed/AGENTS.md"
    printf 'echo b\n' > "$w/seed/bin/tool.sh"
    printf 's2\n' > "$w/seed/.agents/skills/note.md"
  fi
  git -C "$w/seed" add -A
  git -C "$w/seed" commit -qm "bump-$mode"
  git -C "$w/seed" push -q origin main
}

add_origin_file() {
  local w=$1 path=$2 content=$3
  mkdir -p "$(dirname "$w/seed/$path")"
  printf '%s\n' "$content" > "$w/seed/$path"
  git -C "$w/seed" add -- "$path"
  git -C "$w/seed" commit -qm "add-$path"
  git -C "$w/seed" push -q origin main
}

add_origin_symlink() {
  local w=$1 path=$2 target=$3
  mkdir -p "$(dirname "$w/seed/$path")"
  ln -s "$target" "$w/seed/$path"
  git -C "$w/seed" add -- "$path"
  git -C "$w/seed" commit -qm "add-$path"
  git -C "$w/seed" push -q origin main
}

run_update() {
  local w=$1
  FM_ROOT_OVERRIDE="$w/main" FM_HOME="$w/home" "$UPDATE" 2>/dev/null
}

run_update_with_data_override() {
  local w=$1 data=$2
  FM_ROOT_OVERRIDE="$w/main" FM_HOME="$w/home" FM_DATA_OVERRIDE="$data" "$UPDATE" 2>/dev/null
}

# --- T1: main + secondmate behind, instruction change; FF, not a merge ------
# Combines the former T1 (fast-forward + reread + nudge signalling) and T2
# (the advance is a single-parent fast-forward, never a merge commit) into one
# world so both contracts are proven against the same update run.
test_updates_main_and_secondmate() {
  local w out
  w=$(new_world t1)
  add_sm "$w" sm1
  bump_origin "$w" instr

  out=$(run_update "$w")

  assert_contains "$out" "firstmate: updated " "firstmate fast-forwarded"
  assert_contains "$out" "secondmate sm1: updated " "secondmate fast-forwarded"
  assert_contains "$out" "reread-firstmate: yes" "instruction change triggers reread"
  assert_contains "$out" "nudge-secondmates: fm-sm1" "updated secondmate is nudged"

  # Fast-forward landed: HEAD == origin/main on both targets.
  [ "$(git -C "$w/main" rev-parse HEAD)" = "$(git -C "$w/main" rev-parse origin/main)" ] \
    || fail "firstmate HEAD not at origin/main"
  [ "$(git -C "$w/sm1" rev-parse HEAD)" = "$(git -C "$w/sm1" rev-parse origin/main)" ] \
    || fail "secondmate HEAD not at origin/main"
  # Firstmate stays on its default branch; secondmate stays detached.
  [ "$(git -C "$w/main" symbolic-ref --short HEAD 2>/dev/null)" = "main" ] \
    || fail "firstmate left its default branch"
  git -C "$w/sm1" symbolic-ref -q HEAD >/dev/null \
    && fail "secondmate worktree is no longer detached"
  # A fast-forwarded tip has exactly one parent; a merge commit would have two.
  [ "$(git -C "$w/main" rev-list --parents -n1 HEAD | wc -w | tr -d ' ')" -eq 2 ] \
    || fail "firstmate tip is not a single-parent fast-forward"
  [ "$(git -C "$w/sm1" rev-list --parents -n1 HEAD | wc -w | tr -d ' ')" -eq 2 ] \
    || fail "secondmate tip is not a single-parent fast-forward"
  pass "T1 main + secondmate fast-forward (single-parent), reread + nudge signalled"
}

# --- T3: README-only change does not trigger a reread ----------------------
test_reread_gate_is_instruction_only() {
  local w out
  w=$(new_world t3)
  add_sm "$w" sm1
  bump_origin "$w" readme

  out=$(run_update "$w")

  assert_contains "$out" "firstmate: updated " "firstmate still advanced"
  assert_contains "$out" "reread-firstmate: no" "non-instruction change skips reread"
  # The secondmate still advanced, so it is still nudged (update-based nudge).
  assert_contains "$out" "nudge-secondmates: fm-sm1" "advanced secondmate still nudged"
  pass "T3 reread gates on instruction surface, nudge on advancement"
}

# --- T4: dirty secondmate is skipped, its edit preserved -------------------
test_dirty_secondmate_skipped() {
  local w out
  w=$(new_world t4)
  add_sm "$w" sm1
  bump_origin "$w" instr
  printf 'uncommitted local edit\n' >> "$w/sm1/AGENTS.md"

  out=$(run_update "$w")

  assert_contains "$out" "secondmate sm1: skipped: dirty working tree" "dirty home skipped"
  assert_not_contains "$out" "fm-sm1" "skipped secondmate is not nudged"
  grep -q 'uncommitted local edit' "$w/sm1/AGENTS.md" \
    || fail "dirty edit was discarded"
  pass "T4 dirty secondmate skipped, local edit preserved"
}

test_unrelated_untracked_file_does_not_block_update() {
  local w out
  w=$(new_world untracked-unrelated)
  add_origin_file "$w" ".agents/skills/new-skill/SKILL.md" "upstream skill"
  printf 'operator reference\n' > "$w/main/operator notes.txt"

  out=$(run_update "$w")

  assert_contains "$out" "firstmate: updated " "unrelated untracked file did not block update"
  [ "$(cat "$w/main/operator notes.txt")" = "operator reference" ] \
    || fail "unrelated untracked file changed during update"
  pass "unrelated untracked file survives and does not block a safe update"
}

test_identical_untracked_incoming_file_is_adopted() {
  local w out path
  w=$(new_world untracked-identical)
  path=".agents/skills/ahoy/SKILL.md"
  add_origin_file "$w" "$path" "verified fleet update"
  mkdir -p "$(dirname "$w/main/$path")"
  printf 'verified fleet update\n' > "$w/main/$path"

  out=$(run_update "$w")

  assert_contains "$out" "firstmate: updated " "identical untracked incoming file was adopted"
  assert_not_contains "$out" "untracked incoming collision" "identical bytes were reported as a collision"
  git -C "$w/main" ls-files --error-unmatch -- "$path" >/dev/null 2>&1 \
    || fail "identical incoming file is not tracked after update"
  [ "$(cat "$w/main/$path")" = "verified fleet update" ] \
    || fail "adopted incoming file bytes changed"
  pass "identical untracked incoming file is adopted silently"
}

test_different_untracked_incoming_file_is_backed_up_and_refused() {
  local w out retry path backup_root backup expected_restore before path_display
  w=$(new_world untracked-different)
  path=".agents/skills/ahoy local/SKILL café.md"
  add_origin_file "$w" "$path" "public recap contract"
  mkdir -p "$(dirname "$w/main/$path")"
  printf 'captain verified-fleet contract\n' > "$w/main/$path"
  before=$(git -C "$w/main" rev-parse HEAD)

  out=$(run_update "$w")

  printf -v path_display '%q' "$path"
  assert_contains "$out" "firstmate: skipped: untracked incoming collision at $path_display preserved at " \
    "different untracked incoming file refused with its path"
  [ "$(git -C "$w/main" rev-parse HEAD)" = "$before" ] \
    || fail "refused update moved HEAD"
  [ ! -e "$w/main/$path" ] \
    || fail "different untracked incoming file remained in the collision path"
  backup_root="$w/home/data/update-collision-backups"
  backup=$(find "$backup_root" -type f -name 'SKILL café.md' -print -quit)
  [ -n "$backup" ] || fail "different untracked incoming file was not backed up under data/"
  [ "$(cat "$backup")" = "captain verified-fleet contract" ] \
    || fail "untracked-collision backup did not preserve the local bytes"
  printf -v expected_restore 'mv -- %q %q' "$backup" "$w/main/$path"
  assert_contains "$out" "restore with: $expected_restore" \
    "collision refusal did not provide the exact restore command"

  retry=$(run_update "$w")
  assert_contains "$retry" "firstmate: updated " "update did not succeed after preserving the collision"
  [ "$(cat "$backup")" = "captain verified-fleet contract" ] \
    || fail "successful retry removed the collision backup"
  [ "$(cat "$w/main/$path")" = "public recap contract" ] \
    || fail "successful retry did not adopt the tracked incoming file"
  pass "different untracked incoming file is preserved, refused, and retryable"
}

test_primary_collision_uses_effective_data_override() {
  local w out path backup
  w=$(new_world primary-data-override)
  path='.agents/skills/new/SKILL.md'
  add_origin_file "$w" "$path" "public recap contract"
  mkdir -p "$(dirname "$w/main/$path")"
  printf 'captain verified-fleet contract\n' > "$w/main/$path"

  out=$(run_update_with_data_override "$w" "$w/effective-data")

  assert_contains "$out" "firstmate: skipped: untracked incoming collision at $path preserved at " \
    "primary collision should be preserved under the effective data directory"
  backup=$(find "$w/effective-data/update-collision-backups" -type f -name SKILL.md -print -quit)
  [ -n "$backup" ] || fail "primary collision backup did not use FM_DATA_OVERRIDE"
  [ "$(cat "$backup")" = "captain verified-fleet contract" ] \
    || fail "effective-data collision backup lost primary bytes"
  assert_absent "$w/home/data/update-collision-backups" \
    "primary collision backup ignored FM_DATA_OVERRIDE"
  pass "primary collision backups use the effective data directory"
}

test_symlink_ancestor_refuses_without_touching_target() {
  local w out path before
  w=$(new_world untracked-symlink-ancestor)
  path="incoming/SKILL.md"
  add_origin_file "$w" "$path" "upstream skill"
  mkdir -p "$w/escape"
  printf 'outside bytes\n' > "$w/escape/SKILL.md"
  ln -s "$w/escape" "$w/main/incoming"
  before=$(cat "$w/escape/SKILL.md")

  out=$(run_update "$w")

  assert_contains "$out" "firstmate: skipped: incoming collision has an untracked symlink ancestor at incoming" \
    "symlink ancestor is rejected before collision handling"
  [ "$(cat "$w/escape/SKILL.md")" = "$before" ] \
    || fail "symlink ancestor target changed during collision handling"
  [ ! -e "$w/home/data/update-collision-backups" ] \
    || fail "symlink ancestor collision created a backup"
  pass "symlink ancestors are rejected without touching their targets"
}

test_tracked_symlink_ancestor_transitions_to_directory() {
  local w out path
  w=$(new_world tracked-symlink-ancestor)
  path="incoming/SKILL.md"
  ln -s former-target "$w/seed/incoming"
  git -C "$w/seed" add -- incoming
  git -C "$w/seed" commit -qm tracked-symlink
  git -C "$w/seed" push -q origin main
  git -C "$w/main" pull -q --ff-only origin main
  git -C "$w/seed" rm -q -- incoming
  mkdir -p "$w/seed/incoming"
  printf 'upstream skill\n' > "$w/seed/$path"
  git -C "$w/seed" add -A
  git -C "$w/seed" commit -qm tracked-symlink-to-directory
  git -C "$w/seed" push -q origin main

  out=$(run_update "$w")

  assert_contains "$out" "firstmate: updated " "tracked symlink transition fast-forwarded"
  [ -d "$w/main/incoming" ] || fail "tracked symlink was not replaced by a directory"
  [ "$(cat "$w/main/$path")" = "upstream skill" ] \
    || fail "tracked symlink transition did not install the incoming file"
  pass "tracked symlink ancestors transition safely to directories"
}

test_tracked_directory_transitions_without_relocation() {
  local w out path kind
  for kind in file symlink; do
    w=$(new_world "tracked-directory-$kind")
    path="incoming/$kind"
    mkdir -p "$w/seed/incoming"
    printf 'tracked descendant\n' > "$w/seed/$path"
    git -C "$w/seed" add -- incoming
    git -C "$w/seed" commit -qm "tracked-directory-$kind"
    git -C "$w/seed" push -q origin main
    git -C "$w/main" pull -q --ff-only origin main
    git -C "$w/seed" rm -qr incoming
    if [ "$kind" = file ]; then
      printf 'upstream file\n' > "$w/seed/incoming"
    else
      ln -s upstream-target "$w/seed/incoming"
    fi
    git -C "$w/seed" add -A
    git -C "$w/seed" commit -qm "tracked-directory-to-$kind"
    git -C "$w/seed" push -q origin main

    out=$(run_update "$w")

    assert_contains "$out" "firstmate: updated " "tracked directory transitioned to $kind"
    [ ! -e "$w/home/data/update-collision-backups" ] \
      || fail "tracked directory transition to $kind relocated tracked content"
    if [ "$kind" = file ]; then
      [ "$(cat "$w/main/incoming")" = "upstream file" ] \
        || fail "tracked directory was not replaced by the incoming file"
    else
      [ -L "$w/main/incoming" ] && [ "$(readlink "$w/main/incoming")" = "upstream-target" ] \
        || fail "tracked directory was not replaced by the incoming symlink"
    fi
  done
  pass "tracked directories transition to files and symlinks without relocation"
}

test_tracked_directory_with_untracked_child_refuses_without_relocation() {
  local w out before
  w=$(new_world tracked-directory-with-untracked-child)
  mkdir -p "$w/seed/incoming"
  printf 'tracked descendant\n' > "$w/seed/incoming/tracked"
  git -C "$w/seed" add -- incoming
  git -C "$w/seed" commit -qm tracked-directory
  git -C "$w/seed" push -q origin main
  git -C "$w/main" pull -q --ff-only origin main
  printf 'local child\n' > "$w/main/incoming/local"
  git -C "$w/seed" rm -qr incoming
  printf 'upstream file\n' > "$w/seed/incoming"
  git -C "$w/seed" add -A
  git -C "$w/seed" commit -qm tracked-directory-to-file
  git -C "$w/seed" push -q origin main
  before=$(git -C "$w/main" rev-parse HEAD)

  out=$(run_update "$w")

  assert_contains "$out" "firstmate: skipped: fast-forward failed: " \
    "mixed tracked directory is refused without relocation"
  [ "$(git -C "$w/main" rev-parse HEAD)" = "$before" ] \
    || fail "mixed tracked directory refusal moved HEAD"
  [ "$(cat "$w/main/incoming/tracked")" = "tracked descendant" ] \
    || fail "mixed tracked directory refusal removed tracked content"
  [ "$(cat "$w/main/incoming/local")" = "local child" ] \
    || fail "mixed tracked directory refusal removed untracked content"
  [ ! -e "$w/home/data/update-collision-backups" ] \
    || fail "mixed tracked directory refusal relocated tracked content"
  pass "mixed tracked directories are refused without relocating content"
}

test_untracked_regular_parent_is_backed_up_and_refused() {
  local w out retry path backup expected_restore before
  w=$(new_world untracked-regular-parent)
  path="incoming/SKILL.md"
  add_origin_file "$w" "$path" "upstream skill"
  printf 'local parent blocker\n' > "$w/main/incoming"
  before=$(git -C "$w/main" rev-parse HEAD)

  out=$(run_update "$w")

  assert_contains "$out" "firstmate: skipped: untracked incoming collision at incoming preserved at " \
    "untracked parent blocker was preserved and refused"
  [ "$(git -C "$w/main" rev-parse HEAD)" = "$before" ] \
    || fail "parent-blocker refusal moved HEAD"
  [ ! -e "$w/main/incoming" ] || fail "untracked parent blocker remained in the collision path"
  backup=$(find "$w/home/data/update-collision-backups" -type f -name incoming -print -quit)
  [ -n "$backup" ] || fail "untracked parent blocker was not backed up"
  [ "$(cat "$backup")" = "local parent blocker" ] \
    || fail "untracked parent blocker backup lost local bytes"
  printf -v expected_restore 'mv -- %q %q' "$backup" "$w/main/incoming"
  assert_contains "$out" "restore with: $expected_restore" \
    "parent-blocker refusal did not provide the exact restore command"

  retry=$(run_update "$w")
  assert_contains "$retry" "firstmate: updated " "parent-blocker retry did not succeed"
  [ "$(cat "$w/main/$path")" = "upstream skill" ] \
    || fail "parent-blocker retry did not install the incoming file"
  pass "untracked regular parent blockers are preserved, refused, and retryable"
}

test_incoming_symlink_is_not_adopted() {
  local w out retry path backup
  w=$(new_world untracked-incoming-symlink)
  path=".agents/skills/ahoy/SKILL.md"
  add_origin_symlink "$w" "$path" "identical-local-bytes"
  mkdir -p "$(dirname "$w/main/$path")"
  printf '%s' "identical-local-bytes" > "$w/main/$path"

  out=$(run_update "$w")

  assert_contains "$out" "firstmate: skipped: untracked incoming collision at $path preserved at " \
    "incoming symlink is refused instead of adopted"
  [ ! -e "$w/main/$path" ] \
    || fail "incoming symlink collision remained in the tracked path"
  backup=$(find "$w/home/data/update-collision-backups" -type f -name SKILL.md -print -quit)
  [ "$(cat "$backup")" = "identical-local-bytes" ] \
    || fail "incoming symlink collision backup lost local bytes"

  retry=$(run_update "$w")
  assert_contains "$retry" "firstmate: updated " "retry did not install incoming symlink"
  [ -L "$w/main/$path" ] || fail "incoming symlink was not installed after retry"
  pass "incoming symlinks are never silently adopted"
}

test_adoption_rollback_preserves_original_node() {
  local w path base before_metadata after_metadata
  w=$(new_world untracked-adoption-rollback)
  path=".agents/skills/ahoy/SKILL.md"
  add_origin_file "$w" "$path" "verified fleet update"
  mkdir -p "$(dirname "$w/main/$path")"
  printf 'verified fleet update\n' > "$w/main/$path"
  chmod 0751 "$w/main/$path"
  touch -t 202501010101 "$w/main/$path"
  ln "$w/main/$path" "$w/main/original-witness"
  before_metadata=$(stat -c '%a:%Y' "$w/main/$path")
  git -C "$w/main" fetch -q origin
  base=origin/main
  FM_ROOT="$w/main" FM_HOME="$w/home" . "$ROOT/bin/fm-ff-lib.sh"

  prepare_incoming_untracked_files "$w/main" firstmate "$base" "$w/home/data" \
    || fail "rollback fixture could not prepare identical incoming file"
  remove_adopted_untracked_files "$w/main" firstmate "$base" "$w/home/data" \
    || fail "rollback fixture could not stage identical incoming file"
  restore_adopted_untracked_files "$w/main" \
    || fail "rollback fixture could not restore identical incoming file"

  [ "$w/main/$path" -ef "$w/main/original-witness" ] \
    || fail "rollback replacement lost the original hardlink identity"
  after_metadata=$(stat -c '%a:%Y' "$w/main/$path")
  [ "$after_metadata" = "$before_metadata" ] \
    || fail "rollback replacement lost the original mode or timestamp"
  [ "$(cat "$w/main/$path")" = "verified fleet update" ] \
    || fail "rollback replacement lost the original bytes"
  pass "adoption rollback restores the original node losslessly"
}

test_adoption_revalidates_staged_file_before_discard() {
  local w path base out backup
  w=$(new_world untracked-adoption-revalidation)
  path=".agents/skills/ahoy/SKILL.md"
  add_origin_file "$w" "$path" "verified fleet update"
  mkdir -p "$(dirname "$w/main/$path")"
  printf 'verified fleet update\n' > "$w/main/$path"
  git -C "$w/main" fetch -q origin
  base=origin/main
  FM_ROOT="$w/main" FM_HOME="$w/home" . "$ROOT/bin/fm-ff-lib.sh"

  prepare_incoming_untracked_files "$w/main" firstmate "$base" "$w/home/data" \
    || fail "revalidation fixture could not prepare identical incoming file"
  printf 'changed after comparison\n' > "$w/main/$path"
  out=$(remove_adopted_untracked_files "$w/main" firstmate "$base" "$w/home/data" 2>&1) \
    && fail "staged revalidation accepted changed local content"

  assert_contains "$out" "firstmate: skipped: untracked incoming collision at $path preserved at " \
    "staged revalidation did not report the changed collision"
  [ ! -e "$w/main/$path" ] || fail "changed local content remained in the collision path"
  backup=$(find "$w/home/data/update-collision-backups" -type f -name SKILL.md -print -quit)
  [ "$(cat "$backup")" = "changed after comparison" ] \
    || fail "staged revalidation discarded changed local content"
  pass "adoption revalidates staged files before discarding them"
}

test_collision_diagnostic_escapes_control_paths() {
  local w out path path_display
  w=$(new_world untracked-control-path)
  path=$'.agents/skills/line\nbreak/SKILL.md'
  add_origin_file "$w" "$path" "upstream skill"
  mkdir -p "$(dirname "$w/main/$path")"
  printf 'local skill\n' > "$w/main/$path"

  out=$(run_update "$w")

  printf -v path_display '%q' "$path"
  assert_contains "$out" "collision at $path_display preserved at " \
    "collision diagnostic escapes newline-bearing paths"
  pass "collision diagnostics render control paths unambiguously"
}

# --- T5: diverged secondmate is skipped, its commit preserved --------------
test_diverged_secondmate_skipped() {
  local w out before
  w=$(new_world t5)
  add_sm "$w" sm1
  # Local commit on the secondmate's detached HEAD makes it diverge from origin.
  printf 'fork work\n' > "$w/sm1/AGENTS.md"
  git -C "$w/sm1" add -A
  git -C "$w/sm1" commit -qm local-work
  before=$(git -C "$w/sm1" rev-parse HEAD)
  bump_origin "$w" instr

  out=$(run_update "$w")

  assert_contains "$out" "secondmate sm1: skipped: diverged from origin/main" "diverged home skipped"
  assert_not_contains "$out" "fm-sm1" "diverged secondmate is not nudged"
  [ "$(git -C "$w/sm1" rev-parse HEAD)" = "$before" ] \
    || fail "diverged secondmate HEAD moved (unlanded work at risk)"
  pass "T5 diverged secondmate skipped, local commit preserved"
}

# --- T6: idempotent; second run reports already current --------------------
test_idempotent_already_current() {
  local w out
  w=$(new_world t6)
  add_sm "$w" sm1
  bump_origin "$w" instr
  run_update "$w" >/dev/null   # first run advances both

  out=$(run_update "$w")       # second run: nothing to do

  assert_contains "$out" "firstmate: already current" "firstmate already current"
  assert_contains "$out" "secondmate sm1: already current" "secondmate already current"
  assert_contains "$out" "reread-firstmate: no" "no reread when nothing changed"
  assert_contains "$out" "nudge-secondmates: none" "no nudge when nothing advanced"
  pass "T6 idempotent: a second run is a no-op"
}

# --- T7: registry backstop + dedup + self-exclusion, one world -------------
# One world carries every secondmate-resolution edge at once:
#   reg1 - registered in secondmates.md only, NO live meta (registry backstop);
#   sm1  - present in BOTH meta and the registry (must be processed exactly once);
#   selfish - a bogus registry line pointing the firstmate repo at itself.
# Asserts: reg1 advances but is NOT nudged (no live metadata); sm1 advances,
# is processed once, and IS nudged; the firstmate repo is never re-processed.
test_registry_backstop_dedup_and_self_exclusion() {
  local w out count
  w=$(new_world t7)
  add_sm "$w" sm1
  git -C "$w/main" worktree add -q --detach "$w/reg1" main
  printf 'reg1\n' > "$w/reg1/.fm-secondmate-home"
  {
    printf -- '- reg1 - domain supervisor (home: %s/reg1; scope: things; projects: p; added 2026-06-23)\n' "$w"
    printf -- '- sm1 - dup (home: %s/sm1; scope: x; projects: p; added 2026-06-23)\n' "$w"
    printf -- '- selfish - self (home: %s/main; scope: x; projects: p; added 2026-06-23)\n' "$w"
  } > "$w/home/data/secondmates.md"
  bump_origin "$w" instr

  out=$(run_update "$w")

  assert_contains "$out" "secondmate reg1: updated " "registry-only secondmate fast-forwarded"
  assert_contains "$out" "secondmate sm1: updated " "meta+registry secondmate fast-forwarded"
  count=$(printf '%s\n' "$out" | grep -c '^secondmate sm1:' || true)
  [ "$count" -eq 1 ] || fail "secondmate sm1 processed $count times, expected 1 (dedup across meta+registry)"
  assert_not_contains "$out" "secondmate selfish" "firstmate repo re-processed as its own secondmate"
  # sm1 has live metadata, so it is nudged; reg1 has none, so it is not. Pin the
  # nudge line exactly and confirm reg1 is absent from it (not from the whole
  # output, where 'secondmate reg1: updated' legitimately appears).
  local nudge_line
  nudge_line=$(printf '%s\n' "$out" | grep '^nudge-secondmates:')
  assert_contains "$nudge_line" "fm-sm1" "live-meta secondmate is nudged"
  assert_not_contains "$nudge_line" "reg1" "registry-only secondmate without live metadata is not nudged"
  pass "T7 registry backstop resolves, dedups meta+registry, excludes the firstmate repo"
}

# --- T9: firstmate repo on a feature branch is skipped ---------------------
test_firstmate_wrong_branch_skipped() {
  local w out before
  w=$(new_world t9)
  bump_origin "$w" instr
  # Simulate firstmate mid-shipping its own change: not on the default branch.
  git -C "$w/main" checkout -q -b feature/wip
  before=$(git -C "$w/main" rev-parse HEAD)

  out=$(run_update "$w")

  assert_contains "$out" "firstmate: skipped: on feature/wip, expected main" "off-default firstmate skipped"
  assert_contains "$out" "reread-firstmate: no" "no reread when firstmate was skipped"
  [ "$(git -C "$w/main" rev-parse HEAD)" = "$before" ] \
    || fail "skipped firstmate HEAD moved"
  pass "T9 firstmate off its default branch is skipped, not forced"
}

test_firstmate_detached_head_skipped() {
  local w out before
  w=$(new_world t10)
  bump_origin "$w" instr
  git -C "$w/main" checkout -q --detach HEAD
  before=$(git -C "$w/main" rev-parse HEAD)

  out=$(run_update "$w")

  assert_contains "$out" "firstmate: skipped: detached HEAD, expected main" "detached firstmate skipped"
  assert_contains "$out" "reread-firstmate: no" "no reread when detached firstmate was skipped"
  [ "$(git -C "$w/main" rev-parse HEAD)" = "$before" ] \
    || fail "detached firstmate HEAD moved"
  pass "T10 firstmate detached HEAD is skipped"
}

test_unsafe_secondmate_home_skipped_before_git_update() {
  local w out bad before
  w=$(new_world t11)
  bad="$w/home/projects/bad"
  mkdir -p "$w/home/projects"
  git clone -q "$w/origin.git" "$bad"
  printf 'bad\n' > "$bad/.fm-secondmate-home"
  before=$(git -C "$bad" rev-parse HEAD)
  printf -- '- bad - bad home (home: %s; scope: x; projects: p; added 2026-06-23)\n' \
    "$bad" > "$w/home/data/secondmates.md"
  bump_origin "$w" instr

  out=$(run_update "$w")

  assert_contains "$out" "secondmate bad: skipped: unsafe home: secondmate home cannot be inside the active firstmate home" \
    "unsafe project-like home skipped"
  assert_contains "$out" "nudge-secondmates: none" "unsafe home is not nudged"
  [ "$(git -C "$bad" rev-parse HEAD)" = "$before" ] \
    || fail "unsafe secondmate home HEAD moved"
  pass "T11 unsafe secondmate home is not fast-forwarded"
}

test_updates_main_and_secondmate
test_reread_gate_is_instruction_only
test_dirty_secondmate_skipped
test_unrelated_untracked_file_does_not_block_update
test_identical_untracked_incoming_file_is_adopted
test_different_untracked_incoming_file_is_backed_up_and_refused
test_primary_collision_uses_effective_data_override
test_symlink_ancestor_refuses_without_touching_target
test_tracked_symlink_ancestor_transitions_to_directory
test_tracked_directory_transitions_without_relocation
test_tracked_directory_with_untracked_child_refuses_without_relocation
test_untracked_regular_parent_is_backed_up_and_refused
test_incoming_symlink_is_not_adopted
test_adoption_rollback_preserves_original_node
test_adoption_revalidates_staged_file_before_discard
test_collision_diagnostic_escapes_control_paths
test_diverged_secondmate_skipped
test_idempotent_already_current
test_registry_backstop_dedup_and_self_exclusion
test_firstmate_wrong_branch_skipped
test_firstmate_detached_head_skipped
test_unsafe_secondmate_home_skipped_before_git_update

echo "# all fm-update tests passed"
