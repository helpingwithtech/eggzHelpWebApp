#!/usr/bin/env bash
# Checks that a help pull request cannot merge to `main` until the help
# site's own check (`mintlify`, job of .github/workflows/validate-docs.yml)
# passes, and that every pull request gets that check, so none is stuck
# waiting for a check that never runs. Exits 0 when every line says "ok",
# 1 otherwise.
#
# Run: bash scripts/check-main-required-checks.sh   (needs `gh` signed in)
#
# What it checks, and why:
#   1. The rules GitHub applies to `main` require a pull request, block force
#      pushes and deletion, and require the `mintlify` check from GitHub
#      Actions (app id 15368), so a red or missing check stops the merge.
#      Requiring the app stops any other app posting a `mintlify` result.
#   2. The workflow's pull_request trigger has no paths or paths-ignore
#      filter. A required check that a pull request never gets keeps that
#      pull request from ever merging, such as one that only changes
#      README.md.
set -u

here="$(cd "$(dirname "$0")" && pwd)"
repo="${HELP_REPO:-helpingwithtech/eggzHelpWebApp}"
workflow="${VALIDATE_DOCS_WORKFLOW:-$here/../.github/workflows/validate-docs.yml}"
github_actions_app_id=15368
problems=0
ok() { echo "ok:   $*"; }
problem() { echo "FAIL: $*"; problems=$((problems + 1)); }

# 1. The rules on main ---------------------------------------------------------

# Every active rule GitHub applies to main, from every ruleset.
if rules="$(gh api "repos/$repo/rules/branches/main")"; then
  for type in pull_request non_fast_forward deletion; do
    if jq -e --arg type "$type" 'any(.[]; .type == $type)' <<<"$rules" >/dev/null; then
      ok "main has the $type rule"
    else
      problem "main has no $type rule"
    fi
  done
  if jq -e --argjson app "$github_actions_app_id" '
      any(.[] | select(.type == "required_status_checks") | .parameters.required_status_checks[];
          .context == "mintlify" and .integration_id == $app)' <<<"$rules" >/dev/null; then
    ok "main requires the mintlify check from GitHub Actions"
  else
    problem "main does not require the mintlify check from GitHub Actions (app id $github_actions_app_id)"
  fi
else
  problem "could not read the rules on main from GitHub"
fi

# 2. Every pull request gets the check -------------------------------------------

# The lines under `pull_request:` in the workflow's `on:` block: from that key
# at two spaces in to the next line at two spaces in or less.
pull_request_block() {
  awk '
    /^on:/ { in_on = 1; next }
    in_on && /^[^ #]/ { in_on = 0 }
    in_on && /^  pull_request:/ { found = 1; in_pr = 1; next }
    in_pr && /^([^ ]| [^ ]|  [^ ])/ { in_pr = 0 }
    in_pr { print }
    END { if (!found) exit 1 }
  ' "$workflow"
}

if [ ! -f "$workflow" ]; then
  problem "no workflow at $workflow"
elif ! block="$(pull_request_block)"; then
  problem "the workflow does not run on pull requests"
elif grep -Eq '^ +paths(-ignore)?:' <<<"$block"; then
  problem "the workflow's pull_request trigger has a paths filter, so a pull request outside those paths never gets the mintlify check and cannot merge"
else
  ok "the workflow runs the mintlify check on every pull request"
fi

[ "$problems" -eq 0 ]
