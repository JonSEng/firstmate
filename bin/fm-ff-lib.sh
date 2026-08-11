# shellcheck shell=bash
# Shared fast-forward machinery for firstmate self-sync.
# Usage: . bin/fm-ff-lib.sh   (after FM_ROOT and FM_HOME are set)
#
# This is the one implementation of "advance a firstmate checkout to a base by a
# clean fast-forward, never forcing, merging, or stashing" used by every sync
# path:
#   - /updatefirstmate (bin/fm-update.sh) pulls from origin: base_mode "origin".
#   - the local-HEAD secondmate sync (bin/fm-spawn.sh on launch, bin/fm-bootstrap.sh
#     on startup) follows the PRIMARY checkout's current default-branch commit:
#     base_mode is that local commit, with NO fetch and no origin dependency.
#
# A linked-worktree secondmate home already holds the primary's commit in the
# shared object store, so its local-HEAD sync is a purely local fast-forward that
# never touches the network. A standalone clone moves through that path only when
# it already has the target; otherwise it is skipped until the origin path updates it.
# A tracked-files fast-forward never touches the gitignored operational dirs
# (data/, state/, config/, projects/, .no-mistakes/), so it cannot disturb a
# secondmate's backlog, projects, or in-flight work.
# The seeded .fm-secondmate-home identity marker is gitignored too; the local
# sync tolerates only that marker during the one-time upgrade of pre-ignore
# linked-worktree homes.
# Homes are leased at a detached HEAD on the
# default branch, so the fast-forward advances HEAD only and never moves the
# shared default branch or any other worktree's checkout.

SUB_HOME_MARKER="${SUB_HOME_MARKER:-.fm-secondmate-home}"

# --- helpers ---------------------------------------------------------------

first_line() {
  printf '%s\n' "$1" | sed -n '1s/[[:space:]]\{1,\}/ /g;1p'
}

default_branch() {
  local dir=$1 ref branch
  ref=$(git -C "$dir" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || true)
  if [ -n "$ref" ]; then
    echo "${ref#origin/}"
    return 0
  fi
  for branch in main master; do
    if git -C "$dir" show-ref --verify --quiet "refs/heads/$branch"; then
      echo "$branch"
      return 0
    fi
  done
  return 1
}

# Resolve the PRIMARY checkout's current default-branch commit - the local-HEAD
# sync target every secondmate follows. Reads the default branch *ref* rather than
# HEAD, so even a primary stranded on a feature branch (the worktree tangle of
# section 8) still yields the true default-branch tip instead of propagating a
# stray feature branch to the fleet. Echoes the commit SHA, or returns 1.
primary_head_commit() {
  local root=$1 default
  default=$(default_branch "$root") || return 1
  git -C "$root" rev-parse --verify --quiet "refs/heads/$default^{commit}" 2>/dev/null || return 1
}

resolve_path() {
  # Resolve to a canonical absolute path, falling back to the literal input
  # when the directory does not exist (so callers can still dedup/skip on it).
  ( cd "$1" 2>/dev/null && pwd -P ) || printf '%s\n' "$1"
}

resolved_existing_dir() {
  local path=$1
  [ -d "$path" ] || return 1
  cd "$path" && pwd -P
}

path_is_ancestor_of() {
  local ancestor=$1 path=$2
  [ -n "$ancestor" ] || return 1
  [ -n "$path" ] || return 1
  [ "$ancestor" != "$path" ] || return 1
  case "$path" in
    "$ancestor"/*) return 0 ;;
  esac
  return 1
}

VALIDATED_HOME=""
VALIDATION_ERROR=""

validate_operational_dirs() {
  local abs_home=$1 abs_active_home=$2 abs_root=$3 name dir abs_dir
  for name in data state config projects; do
    dir="$abs_home/$name"
    if [ -L "$dir" ] && [ ! -e "$dir" ]; then
      VALIDATION_ERROR="secondmate $name directory must resolve inside the secondmate home"
      return 1
    fi
    if [ -d "$dir" ]; then
      abs_dir=$(cd "$dir" && pwd -P) || {
        VALIDATION_ERROR="secondmate $name directory cannot be resolved"
        return 1
      }
    elif [ -e "$dir" ]; then
      VALIDATION_ERROR="secondmate $name path is not a directory"
      return 1
    else
      abs_dir="$abs_home/$name"
    fi
    if ! path_is_ancestor_of "$abs_home" "$abs_dir"; then
      VALIDATION_ERROR="secondmate $name directory must resolve inside the secondmate home"
      return 1
    fi
    if [ "$abs_dir" = "$abs_active_home" ] || path_is_ancestor_of "$abs_active_home" "$abs_dir"; then
      VALIDATION_ERROR="secondmate $name directory cannot be inside the active firstmate home"
      return 1
    fi
    if [ "$abs_dir" = "$abs_root" ] || path_is_ancestor_of "$abs_root" "$abs_dir"; then
      VALIDATION_ERROR="secondmate $name directory cannot be inside the firstmate repo"
      return 1
    fi
  done
}

validate_secondmate_home() {
  local id=$1 home=$2 abs_home abs_active_home abs_root marker_id
  VALIDATED_HOME=""
  VALIDATION_ERROR=""
  abs_home=$(resolved_existing_dir "$home") || {
    VALIDATION_ERROR="not a directory"
    return 1
  }
  abs_active_home=$(resolved_existing_dir "$FM_HOME") || {
    VALIDATION_ERROR="active firstmate home is not a directory"
    return 1
  }
  abs_root=$(resolved_existing_dir "$FM_ROOT") || {
    VALIDATION_ERROR="firstmate repo is not a directory"
    return 1
  }
  if [ "$abs_home" = "/" ]; then
    VALIDATION_ERROR="secondmate home cannot be the filesystem root"
    return 1
  fi
  if [ "$abs_home" = "$abs_active_home" ]; then
    VALIDATION_ERROR="secondmate home cannot be the active firstmate home"
    return 1
  fi
  if [ "$abs_home" = "$abs_root" ]; then
    VALIDATION_ERROR="secondmate home cannot be the firstmate repo"
    return 1
  fi
  if path_is_ancestor_of "$abs_active_home" "$abs_home"; then
    VALIDATION_ERROR="secondmate home cannot be inside the active firstmate home"
    return 1
  fi
  if path_is_ancestor_of "$abs_root" "$abs_home"; then
    VALIDATION_ERROR="secondmate home cannot be inside the firstmate repo"
    return 1
  fi
  if path_is_ancestor_of "$abs_home" "$abs_active_home"; then
    VALIDATION_ERROR="secondmate home cannot be an ancestor of the active firstmate home"
    return 1
  fi
  if path_is_ancestor_of "$abs_home" "$abs_root"; then
    VALIDATION_ERROR="secondmate home cannot be an ancestor of the firstmate repo"
    return 1
  fi
  validate_operational_dirs "$abs_home" "$abs_active_home" "$abs_root" || return 1
  if [ -L "$abs_home/$SUB_HOME_MARKER" ]; then
    VALIDATION_ERROR="secondmate marker must not be a symlink"
    return 1
  fi
  if [ ! -f "$abs_home/$SUB_HOME_MARKER" ]; then
    VALIDATION_ERROR="not a seeded secondmate home"
    return 1
  fi
  marker_id=$(cat "$abs_home/$SUB_HOME_MARKER" 2>/dev/null || true)
  if [ "$marker_id" != "$id" ]; then
    VALIDATION_ERROR="marked for secondmate ${marker_id:-unknown}, expected $id"
    return 1
  fi
  if [ ! -f "$abs_home/AGENTS.md" ]; then
    VALIDATION_ERROR="not a firstmate home (missing AGENTS.md)"
    return 1
  fi
  if [ ! -d "$abs_home/bin" ]; then
    VALIDATION_ERROR="not a firstmate home (missing bin/)"
    return 1
  fi
  VALIDATED_HOME="$abs_home"
}

# A single fetch refreshes every worktree that shares an object store, so fetch
# each distinct git-common-dir at most once. Used ONLY by the origin base mode;
# the local-HEAD sync never fetches.
FETCHED=""
fetch_once() {
  local dir=$1 common
  common=$(git -C "$dir" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)
  if [ -n "$common" ]; then
    case " $FETCHED " in
      *" $common "*) return 0 ;;
    esac
  fi
  if git -C "$dir" fetch origin --prune --quiet 2>/dev/null; then
    [ -n "$common" ] && FETCHED="$FETCHED $common"
    return 0
  fi
  return 1
}

# Which watched instruction paths changed between HEAD and BASE (comma list).
# These are the files a running agent actually reads or runs: its instructions
# (AGENTS.md, which CLAUDE.md symlinks), its agent-loaded skills
# (.agents/skills/), and its tooling (bin/). Public skills/ is installer-facing
# and intentionally not part of this watched instruction surface.
changed_instr() {
  local dir=$1 base=$2 p out=""
  for p in AGENTS.md bin .agents/skills; do
    if ! git -C "$dir" diff --quiet HEAD "$base" -- "$p" 2>/dev/null; then
      out="$out${out:+, }$p"
    fi
  done
  printf '%s' "$out"
}

dirty_status() {
  local dir=$1 ignore_seed_marker=${2:-no}
  if [ "$ignore_seed_marker" = yes ]; then
    git -C "$dir" status --porcelain 2>/dev/null | awk -v marker="?? $SUB_HOME_MARKER" '$0 != marker { print; exit }'
  else
    git -C "$dir" status --porcelain 2>/dev/null | head -1
  fi
}

tracked_dirty_status() {
  local dir=$1
  git -C "$dir" status --porcelain --untracked-files=no 2>/dev/null | head -1
}

# Find incoming tracked-file collisions with local untracked paths.
# Identical regular files are removed just before the fast-forward so Git can
# adopt the incoming tracked copy.
# A different local file is moved to a dated data/ backup and the update stops
# with one exact command that restores it.
FF_ADOPTED_UNTRACKED=()
FF_ADOPTED_STASHES=()
FF_ADOPTION_COLLISION=no

tracked_path() {
  git -C "$1" ls-files --error-unmatch -- "$2" >/dev/null 2>&1
}

incoming_parent_state() {
  local dir=$1 path=$2
  local current=$dir relative="" component
  local -a components
  IFS=/ read -r -a components <<< "$path"
  for component in "${components[@]:0:${#components[@]} - 1}"; do
    current="$current/$component"
    if [ -n "$relative" ]; then
      relative="$relative/$component"
    else
      relative=$component
    fi
    if [ -L "$current" ]; then
      if tracked_path "$dir" "$relative"; then
        return 2
      fi
      INCOMING_PARENT_PATH=$relative
      INCOMING_PARENT_KIND=symlink
      return 0
    fi
    if [ -e "$current" ] && [ ! -d "$current" ]; then
      if tracked_path "$dir" "$relative"; then
        return 2
      fi
      INCOMING_PARENT_PATH=$relative
      INCOMING_PARENT_KIND=non-directory
      return 0
    fi
  done
  return 1
}

incoming_regular_file() {
  local dir=$1 base=$2 path=$3 record mode
  IFS= read -r -d '' record < <(git -C "$dir" ls-tree -z "$base" -- "$path") || return 1
  mode=${record%% *}
  [ "$mode" = 100644 ] || [ "$mode" = 100755 ]
}

display_path() {
  printf '%q' "$1"
}

preserve_untracked_incoming_collision() {
  local dir=$1 label=$2 data_dir=$3 path=$4 source=$5 restore_path=$6
  local backup_root backup suffix restore path_display backup_display
  path_display=$(display_path "$path")
  backup_root="$data_dir/update-collision-backups/$(date -u +%Y%m%dT%H%M%SZ)"
  backup="$backup_root/$path"
  mkdir -p "$(dirname "$backup")" || {
    echo "$label: skipped: cannot create untracked-collision backup directory"
    return 1
  }
  suffix=0
  while [ -e "$backup" ] || [ -L "$backup" ]; do
    suffix=$((suffix + 1))
    backup="$backup_root/$path.$suffix"
  done
  if ! mv -- "$source" "$backup"; then
    echo "$label: skipped: cannot preserve untracked incoming collision at $path_display"
    return 1
  fi
  printf -v restore 'mv -- %q %q' "$backup" "$restore_path"
  backup_display=$(display_path "$backup")
  echo "$label: skipped: untracked incoming collision at $path_display preserved at $backup_display; restore with: $restore"
}

prepare_incoming_untracked_files() {
  local dir=$1 label=$2 base=$3 data_dir=$4 path local_path parent_state
  FF_ADOPTED_UNTRACKED=()
  FF_ADOPTED_STASHES=()
  FF_ADOPTION_COLLISION=no

  while IFS= read -r -d '' path; do
    local_path="$dir/$path"
    incoming_parent_state "$dir" "$path"
    parent_state=$?
    case "$parent_state" in
      0)
        if [ "$INCOMING_PARENT_KIND" = symlink ]; then
          echo "$label: skipped: incoming collision has an untracked symlink ancestor at $(display_path "$INCOMING_PARENT_PATH")"
          return 1
        fi
        preserve_untracked_incoming_collision "$dir" "$label" "$data_dir" "$INCOMING_PARENT_PATH" \
          "$dir/$INCOMING_PARENT_PATH" "$dir/$INCOMING_PARENT_PATH"
        return 1
        ;;
      2) continue ;;
    esac
    if [ ! -e "$local_path" ] && [ ! -L "$local_path" ]; then
      continue
    fi
    if tracked_path "$dir" "$path"; then
      continue
    fi
    if [ -f "$local_path" ] && [ ! -L "$local_path" ] \
      && incoming_regular_file "$dir" "$base" "$path" \
      && git -C "$dir" cat-file blob "$base:$path" 2>/dev/null | cmp -s "$local_path" -; then
      FF_ADOPTED_UNTRACKED+=("$path")
      continue
    fi

    preserve_untracked_incoming_collision "$dir" "$label" "$data_dir" "$path" "$local_path" "$local_path"
    return 1
  done < <(git -C "$dir" diff --no-renames --diff-filter=A --name-only -z HEAD "$base" --)
}

remove_adopted_untracked_files() {
  local dir=$1 label=$2 base=$3 data_dir=$4 path local_path stash
  for path in "${FF_ADOPTED_UNTRACKED[@]}"; do
    local_path="$dir/$path"
    incoming_parent_state "$dir" "$path"
    if [ "$?" -ne 1 ]; then
      return 1
    fi
    stash=$(mktemp -d "$(dirname "$local_path")/.fm-ff-adopt.XXXXXX") || return 1
    if ! mv -- "$local_path" "$stash/original"; then
      rmdir "$stash" 2>/dev/null || true
      return 1
    fi
    if ! incoming_regular_file "$dir" "$base" "$path" \
      || ! git -C "$dir" cat-file blob "$base:$path" 2>/dev/null | cmp -s "$stash/original" -; then
      if ! preserve_untracked_incoming_collision "$dir" "$label" "$data_dir" "$path" \
        "$stash/original" "$local_path"; then
        if [ ! -e "$local_path" ] && [ ! -L "$local_path" ]; then
          mv -- "$stash/original" "$local_path" 2>/dev/null || true
        fi
        rmdir "$stash" 2>/dev/null || true
        return 1
      fi
      rmdir "$stash" 2>/dev/null || true
      FF_ADOPTION_COLLISION=yes
      return 1
    fi
    FF_ADOPTED_STASHES+=("$stash")
  done
}

restore_adopted_untracked_files() {
  local dir=$1 index path stash local_path
  for index in "${!FF_ADOPTED_STASHES[@]}"; do
    path=${FF_ADOPTED_UNTRACKED[$index]}
    stash=${FF_ADOPTED_STASHES[$index]}
    local_path="$dir/$path"
    if incoming_parent_state "$dir" "$path" \
      || [ -e "$local_path" ] || [ -L "$local_path" ] \
      || [ ! -f "$stash/original" ] || [ -L "$stash/original" ] \
      || ! mv -- "$stash/original" "$local_path" \
      || ! rmdir "$stash"; then
      return 1
    fi
  done
  FF_ADOPTED_STASHES=()
}

discard_adopted_untracked_files() {
  local stash
  for stash in "${FF_ADOPTED_STASHES[@]}"; do
    rm -f -- "$stash/original" && rmdir "$stash" || return 1
  done
  FF_ADOPTED_STASHES=()
}

secondmate_registry_field() {
  local reg=$1 id=$2 key=$3 line value
  [ -f "$reg" ] || return 1
  line=$(grep -E "^- $id( |$)" "$reg" | tail -1 || true)
  [ -n "$line" ] || return 1
  case "$key" in
    home) value=$(printf '%s\n' "$line" | sed -n 's/.*(home:[[:space:]]*\([^;)]*\);.*/\1/p' | sed 's/[[:space:]]*$//') ;;
    projects) value=$(printf '%s\n' "$line" | sed -n 's/.*; projects:[[:space:]]*\([^;)]*\); added .*/\1/p' | sed 's/[[:space:]]*$//') ;;
    *) return 1 ;;
  esac
  [ -n "$value" ] || return 1
  printf '%s\n' "$value"
}

# List this home's LIVE secondmate direct reports from state/<id>.meta records.
# The meta file is the liveness signal; data/secondmates.md is only the fallback
# for durable fields such as home= when an older/incomplete meta lacks them.
# Output is pipe-delimited: id|home|window|meta-file.
live_secondmate_meta_records() {
  local state=$1 registry=${2:-} meta id home window
  [ -d "$state" ] || return 0
  for meta in "$state"/*.meta; do
    [ -f "$meta" ] || continue
    grep -q '^kind=secondmate$' "$meta" 2>/dev/null || continue
    id=$(basename "$meta" .meta)
    home=$(grep '^home=' "$meta" 2>/dev/null | tail -1 | cut -d= -f2- || true)
    if [ -z "$home" ] && [ -n "$registry" ]; then
      home=$(secondmate_registry_field "$registry" "$id" home || true)
    fi
    window=$(grep '^window=' "$meta" 2>/dev/null | tail -1 | cut -d= -f2- || true)
    printf '%s|%s|%s|%s\n' "$id" "$home" "$window" "$meta"
  done
}

# Fast-forward one target to a base. Prints its status line. Sets globals for the
# caller:
#   FF_STATUS = updated|current|skipped
#   FF_INSTR  = comma list of changed instruction paths (only when updated)
#
# base_mode selects where the fast-forward base comes from:
#   origin       - fetch origin and advance to origin/<default> (the /updatefirstmate
#                  path); requires an origin remote and network reachability.
#   <commit-ish> - advance to that LOCAL commit with NO fetch and no origin
#                  dependency (the local-HEAD secondmate sync). The commit must
#                  already exist in the target's object store, which it always does
#                  for a worktree of this same repo; a standalone clone that lacks
#                  it is skipped rather than fetched.
# Guards are identical in both modes: ff-only (never force/merge/stash); skip a
# dirty, diverged, or wrong-branch target and leave its work untouched.
FF_STATUS=""
FF_INSTR=""
ff_target() {
  local dir=$1 label=$2 base_mode=$3 allow_detached=${4:-no} collision_data_dir=${6:-"$FM_HOME/data"}
  FF_STATUS="skipped"
  FF_INSTR=""

  if [ ! -d "$dir" ]; then
    echo "$label: skipped: not a directory"
    return 0
  fi
  if ! git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "$label: skipped: not a git repo"
    return 0
  fi

  local default base cur instr local_rev base_rev before after out
  default=$(default_branch "$dir") || {
    echo "$label: skipped: cannot determine default branch"
    return 0
  }

  # Resolve the fast-forward base from base_mode (see header).
  if [ "$base_mode" = origin ]; then
    if ! git -C "$dir" remote get-url origin >/dev/null 2>&1; then
      echo "$label: skipped: no origin remote"
      return 0
    fi
    if ! fetch_once "$dir"; then
      echo "$label: skipped: fetch failed"
      return 0
    fi
    base="origin/$default"
  else
    base="$base_mode"
  fi

  if ! git -C "$dir" rev-parse --verify --quiet "$base^{commit}" >/dev/null; then
    echo "$label: skipped: $base does not exist"
    return 0
  fi

  cur=$(git -C "$dir" symbolic-ref --short HEAD 2>/dev/null || echo "")
  if [ -z "$cur" ] && [ "$allow_detached" != yes ]; then
    echo "$label: skipped: detached HEAD, expected $default"
    return 0
  fi
  if [ -n "$cur" ] && [ "$cur" != "$default" ]; then
    echo "$label: skipped: on $cur, expected $default"
    return 0
  fi

  if [ -n "$(tracked_dirty_status "$dir")" ]; then
    echo "$label: skipped: dirty working tree"
    return 0
  fi

  local_rev=$(git -C "$dir" rev-parse HEAD 2>/dev/null) || {
    echo "$label: skipped: cannot read HEAD"
    return 0
  }
  base_rev=$(git -C "$dir" rev-parse "$base" 2>/dev/null) || {
    echo "$label: skipped: cannot read $base"
    return 0
  }
  if [ "$local_rev" = "$base_rev" ]; then
    FF_STATUS="current"
    echo "$label: already current"
    return 0
  fi
  if ! git -C "$dir" merge-base --is-ancestor HEAD "$base" 2>/dev/null; then
    echo "$label: skipped: diverged from $base"
    return 0
  fi

  if ! prepare_incoming_untracked_files "$dir" "$label" "$base" "$collision_data_dir"; then
    return 0
  fi

  instr=$(changed_instr "$dir" "$base")
  before=$(git -C "$dir" rev-parse --short HEAD)
  if ! remove_adopted_untracked_files "$dir" "$label" "$base" "$collision_data_dir"; then
    if [ "$FF_ADOPTION_COLLISION" = yes ]; then
      if ! restore_adopted_untracked_files "$dir"; then
        echo "$label: skipped: cannot restore identical untracked incoming file"
      fi
      return 0
    fi
    if ! restore_adopted_untracked_files "$dir"; then
      echo "$label: skipped: cannot restore identical untracked incoming file"
    else
      echo "$label: skipped: cannot adopt identical untracked incoming file"
    fi
    return 0
  fi
  if ! out=$(git -C "$dir" merge --ff-only "$base" 2>&1); then
    if ! restore_adopted_untracked_files "$dir"; then
      echo "$label: skipped: cannot restore identical untracked incoming file after fast-forward failure"
    else
      echo "$label: skipped: fast-forward failed: $(first_line "$out")"
    fi
    return 0
  fi
  if ! discard_adopted_untracked_files; then
    echo "$label: updated $before..$(git -C "$dir" rev-parse --short HEAD), but could not discard an adoption backup"
    FF_STATUS="updated"
    FF_INSTR="$instr"
    return 0
  fi
  after=$(git -C "$dir" rev-parse --short HEAD)
  FF_STATUS="updated"
  FF_INSTR="$instr"
  if [ -n "$instr" ]; then
    echo "$label: updated $before..$after (instructions changed: $instr)"
  else
    echo "$label: updated $before..$after"
  fi
  return 0
}

# Sweep accumulators. The caller resets both before a sweep and reads
# FF_NUDGE_WINDOWS after.
FF_NUDGE_WINDOWS=""
FF_SEEN_HOMES=""

# Validate and fast-forward one secondmate home, accumulating its stable
# fm-<id> task selector into FF_NUDGE_WINDOWS when it should be live-converged.
# Args:
#   id home window base_mode nudge_requires_instr
# A home is nudged only when it ACTUALLY advanced (FF_STATUS=updated) and has a
# live window. With nudge_requires_instr=yes the advance must also have changed
# the instruction surface (FF_INSTR non-empty): an already-current home, or one
# whose only change was non-instruction tracked files, is left undisturbed. The
# firstmate repo itself (FM_ROOT) is never processed as its own secondmate, and
# each resolved home is processed at most once.
process_secondmate() {
  local id=$1 home=$2 window=${3:-} base_mode=$4 nudge_requires_instr=${5:-no} home_real fm_root_real
  [ -n "$id" ] || return 0
  [ -n "$home" ] || return 0
  fm_root_real=$(resolve_path "$FM_ROOT")
  home_real=$(resolve_path "$home")
  [ "$home_real" != "$fm_root_real" ] || return 0
  if ! validate_secondmate_home "$id" "$home"; then
    echo "secondmate $id: skipped: unsafe home: $VALIDATION_ERROR"
    return 0
  fi
  home_real="$VALIDATED_HOME"
  case " $FF_SEEN_HOMES " in
    *" $home_real "*) return 0 ;;
  esac
  FF_SEEN_HOMES="$FF_SEEN_HOMES $home_real"

  ff_target "$home_real" "secondmate $id" "$base_mode" yes yes "$home_real/data"
  if [ "$FF_STATUS" = "updated" ] && [ -n "$window" ]; then
    if [ "$nudge_requires_instr" = yes ] && [ -z "$FF_INSTR" ]; then
      return 0
    fi
    FF_NUDGE_WINDOWS="$FF_NUDGE_WINDOWS fm-$id"
    if [ "$nudge_requires_instr" = yes ] && [ -n "$FF_INSTR" ] \
      && type fm_ff_after_instruction_update >/dev/null 2>&1; then
      fm_ff_after_instruction_update "$id" "$home_real" "$window" "$FF_INSTR"
    fi
  fi
}

# Sweep this home's LIVE secondmate direct reports - state/<id>.meta files with
# kind=secondmate - fast-forwarding each to base_mode. Passes base_mode and
# nudge_requires_instr through to process_secondmate. Accumulates into
# FF_NUDGE_WINDOWS / FF_SEEN_HOMES, which the caller resets before and reads after.
# The registry argument is only for home= fallback on older or incomplete meta records.
sweep_live_secondmate_metas() {
  local state=$1 base_mode=$2 nudge_requires_instr=${3:-no} registry=${4:-$FM_HOME/data/secondmates.md} id home window meta
  [ -d "$state" ] || return 0
  while IFS='|' read -r id home window meta; do
    process_secondmate "$id" "$home" "$window" "$base_mode" "$nudge_requires_instr"
  done < <(live_secondmate_meta_records "$state" "$registry")
}
