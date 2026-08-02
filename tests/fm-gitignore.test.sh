#!/usr/bin/env bash
# Regression coverage for credential, environment, and local log ignores.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

check_ignored() {
  local path=$1 description=$2
  git -C "$ROOT" check-ignore -q --no-index "$path" \
    || fail "$description must be ignored"
}

check_not_ignored() {
  local path=$1 description=$2
  if git -C "$ROOT" check-ignore -q --no-index "$path"; then
    fail "$description must not be ignored"
  fi
}

check_ignored .env ".env"
check_ignored .env.local ".env.local"
check_ignored .env.example "representative .env.* path"
check_ignored logs/firstmate.log "logs path"
check_not_ignored README.md "non-matching path"
pass "gitignore protects environment and logs paths"
