#!/usr/bin/env bash
# Tests for check-live-branch.sh.
#
# Each case saves the GitHub API answers for one situation, puts a stand-in
# `gh` first on PATH that replays them, runs the check and compares its exit
# status with what the situation should give (0 = passes, non-zero = fails).
#
# Run: bash scripts/check-live-branch.test.sh
set -u

here="$(cd "$(dirname "$0")" && pwd)"
check="$here/check-live-branch.sh"
repo="helpingwithtech/eggzHelpWebApp"
OLD_SHA=1111111111111111111111111111111111111111
NEW_SHA=2222222222222222222222222222222222222222

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Stand-in for `gh api <path> [--jq <expr>]`: prints the answer saved for
# <path> (query string ignored), or fails like gh does on a 404.
mkdir -p "$work/bin"
cat > "$work/bin/gh" <<'FAKE'
#!/usr/bin/env bash
[ "${1:-}" = api ] || { echo "fake gh: only 'gh api' is faked" >&2; exit 2; }
path="${2%%\?*}"
file="$FAKE_GH_DIR/$(printf '%s' "$path" | tr '/' '_').json"
if [ ! -f "$file" ]; then
  echo "gh: Not Found (HTTP 404)" >&2
  exit 1
fi
if [ "${3:-}" = --jq ]; then jq -r "$4" "$file"; else cat "$file"; fi
FAKE
chmod +x "$work/bin/gh"

# --- GitHub answers used by the cases ---------------------------------------

MAIN_RULESET='{"id":1,"name":"Pull request only on main","target":"branch","enforcement":"active","conditions":{"ref_name":{"include":["~DEFAULT_BRANCH"],"exclude":[]}},"rules":[{"type":"pull_request"},{"type":"non_fast_forward"},{"type":"deletion"}],"bypass_actors":[]}'

# The live ruleset, from scripts/live-branch-ruleset.json. GitHub's reply
# adds fields and drops the update rule's parameters; the check reads neither.
LIVE_RULESET="$(jq -c '. + {id: 2}' "$here/live-branch-ruleset.json")"

CHECKS_DEPLOYED='{"total_count":2,"check_runs":[{"name":"mintlify","status":"completed","conclusion":"success","app":{"slug":"github-actions"}},{"name":"Mintlify Deployment","status":"completed","conclusion":"success","app":{"slug":"mintlify"},"output":{"title":"Deployment Succeeded"}}]}'
CHECKS_NOT_DEPLOYED='{"total_count":1,"check_runs":[{"name":"mintlify","status":"completed","conclusion":"success","app":{"slug":"github-actions"}}]}'
# What Mintlify posts on a commit it did not publish (seen on this repo's
# pull request heads, 2 Dec 2026).
CHECKS_SKIPPED='{"total_count":2,"check_runs":[{"name":"mintlify","status":"completed","conclusion":"success","app":{"slug":"github-actions"}},{"name":"Mintlify Deployment","status":"completed","conclusion":"skipped","app":{"slug":"mintlify"},"output":{"title":"Skipping deployment","summary":"No eligible deployments found for changes"}}]}'

# Mintlify's GitHub deployments, newest first as GitHub lists them. Mintlify
# records one each time it builds a branch (seen on this repo, 2 Dec 2026).
mintlify_deployment_of() { # mintlify_deployment_of <ref> <created_at> [creator]
  printf '{"ref":"%s","environment":"staging","description":"Mintlify Preview Deployment","creator":{"login":"%s"},"created_at":"%s"}' "$1" "${3:-mintlify[bot]}" "$2"
}
DEPLOYMENTS_OF_MAIN="[$(mintlify_deployment_of main 2026-11-30T13:32:58Z)]"
DEPLOYMENTS_OF_LIVE="[$(mintlify_deployment_of live 2026-12-02T10:00:00Z),$(mintlify_deployment_of main 2026-11-30T13:32:58Z)]"

# --- helpers -----------------------------------------------------------------

case_dir=""
new_case() {
  case_dir="$work/case-$1"
  mkdir -p "$case_dir"
}
answer() { # answer <api path> <json>
  printf '%s' "$2" > "$case_dir/$(printf '%s' "$1" | tr '/' '_').json"
}
rulesets() { # rulesets <ruleset json>...
  local list="[]" r
  for r in "$@"; do
    answer "repos/$repo/rulesets/$(jq -r .id <<<"$r")" "$r"
    list="$(jq -c --argjson r "$r" '. + [{id: $r.id, name: $r.name, target: $r.target, enforcement: $r.enforcement}]' <<<"$list")"
  done
  answer "repos/$repo/rulesets" "$list"
}
branch() { answer "repos/$repo/branches/$1" "{\"name\":\"$1\",\"commit\":{\"sha\":\"$2\"}}"; }
checks() { answer "repos/$repo/commits/$1/check-runs" "$2"; }
deployments() { answer "repos/$repo/deployments" "$1"; }

passed=0
failed=0
expect() { # expect pass|fail <description>
  local want="$1" desc="$2" out status
  out="$(PATH="$work/bin:$PATH" FAKE_GH_DIR="$case_dir" bash "$check" 2>&1)"
  status=$?
  if { [ "$want" = pass ] && [ "$status" -eq 0 ]; } || { [ "$want" = fail ] && [ "$status" -ne 0 ]; }; then
    passed=$((passed + 1))
    echo "ok   - $desc"
  else
    failed=$((failed + 1))
    echo "FAIL - $desc (wanted the check to $want, it exited $status)"
    while IFS= read -r line; do echo "       $line"; done <<<"$out"
  fi
}

# --- cases -------------------------------------------------------------------

new_case today
rulesets "$MAIN_RULESET"
branch main "$OLD_SHA"
checks "$OLD_SHA" "$CHECKS_DEPLOYED"
deployments "$DEPLOYMENTS_OF_MAIN"
expect fail "before the switch: no live branch and no live ruleset"

new_case switched
rulesets "$MAIN_RULESET" "$LIVE_RULESET"
branch main "$OLD_SHA"
branch live "$OLD_SHA"
checks "$OLD_SHA" "$CHECKS_DEPLOYED"
deployments "$DEPLOYMENTS_OF_LIVE"
expect pass "just after the switch: live is protected and is what Mintlify deployed"

# live and its ruleset are in place, but Mintlify's Git Settings still say
# main. main and live point at the same commit, so only Mintlify's
# deployments tell the two apart.
new_case live-made-but-not-switched
rulesets "$MAIN_RULESET" "$LIVE_RULESET"
branch main "$OLD_SHA"
branch live "$OLD_SHA"
checks "$OLD_SHA" "$CHECKS_DEPLOYED"
deployments "$DEPLOYMENTS_OF_MAIN"
expect fail "live is made and protected, but Mintlify's newest deployment is still of main"

new_case live-deployed-by-someone-else
rulesets "$MAIN_RULESET" "$LIVE_RULESET"
branch main "$OLD_SHA"
branch live "$OLD_SHA"
checks "$OLD_SHA" "$CHECKS_DEPLOYED"
deployments "[$(mintlify_deployment_of live 2026-12-02T10:00:00Z helpingwithtech),$(mintlify_deployment_of main 2026-11-30T13:32:58Z)]"
expect fail "the newest deployment of live was not made by Mintlify, whose newest is still of main"

new_case no-mintlify-deployment
rulesets "$MAIN_RULESET" "$LIVE_RULESET"
branch main "$OLD_SHA"
branch live "$OLD_SHA"
checks "$OLD_SHA" "$CHECKS_DEPLOYED"
deployments "[]"
expect fail "Mintlify has no deployment on GitHub, so the branch it publishes is unknown"

new_case merged-after-switch
rulesets "$MAIN_RULESET" "$LIVE_RULESET"
branch main "$NEW_SHA"
branch live "$OLD_SHA"
checks "$OLD_SHA" "$CHECKS_DEPLOYED"
checks "$NEW_SHA" "$CHECKS_NOT_DEPLOYED"
deployments "$DEPLOYMENTS_OF_LIVE"
expect pass "a help page merged to main after the switch was not deployed"

new_case merged-after-switch-skipped
rulesets "$MAIN_RULESET" "$LIVE_RULESET"
branch main "$NEW_SHA"
branch live "$OLD_SHA"
checks "$OLD_SHA" "$CHECKS_DEPLOYED"
checks "$NEW_SHA" "$CHECKS_SKIPPED"
deployments "$DEPLOYMENTS_OF_LIVE"
expect pass "a merge to main after the switch that Mintlify marked skipped was not deployed"

new_case main-deploy-failed
rulesets "$MAIN_RULESET" "$LIVE_RULESET"
branch main "$NEW_SHA"
branch live "$OLD_SHA"
checks "$OLD_SHA" "$CHECKS_DEPLOYED"
checks "$NEW_SHA" "$(jq -c '(.check_runs[] | select(.name == "Mintlify Deployment")) |= (.conclusion = "failure")' <<<"$CHECKS_DEPLOYED")"
deployments "$DEPLOYMENTS_OF_LIVE"
expect fail "Mintlify tried to deploy main's new head (and failed)"

new_case main-still-deploys
rulesets "$MAIN_RULESET" "$LIVE_RULESET"
branch main "$NEW_SHA"
branch live "$OLD_SHA"
checks "$OLD_SHA" "$CHECKS_DEPLOYED"
checks "$NEW_SHA" "$CHECKS_DEPLOYED"
deployments "$DEPLOYMENTS_OF_LIVE"
expect fail "Mintlify still deploys main: main's new head has a Mintlify Deployment check"

# The switched situation, with the live ruleset changed by a jq filter.
switched_with_ruleset() { # switched_with_ruleset <name> <jq filter>
  new_case "$1"
  rulesets "$MAIN_RULESET" "$(jq -c "$2" <<<"$LIVE_RULESET")"
  branch main "$OLD_SHA"
  branch live "$OLD_SHA"
  checks "$OLD_SHA" "$CHECKS_DEPLOYED"
  deployments "$DEPLOYMENTS_OF_LIVE"
}

switched_with_ruleset admin-bypass '.bypass_actors += [{"actor_id": 5, "actor_type": "RepositoryRole", "bypass_mode": "always"}]'
expect fail "repository admins can bypass the live ruleset"

switched_with_ruleset admin-instead-of-deploy-key '.bypass_actors = [{"actor_id": 5, "actor_type": "RepositoryRole", "bypass_mode": "always"}]'
expect fail "the live ruleset's only bypass is repository admins, not a deploy key"

switched_with_ruleset no-update-rule '.rules |= map(select(.type != "update"))'
expect fail "the live ruleset lets anyone with write access move live"

switched_with_ruleset no-deletion-rule '.rules |= map(select(.type != "deletion"))'
expect fail "the live ruleset lets live be deleted"

switched_with_ruleset no-force-push-rule '.rules |= map(select(.type != "non_fast_forward"))'
expect fail "the live ruleset lets live be force pushed"

switched_with_ruleset evaluate-only '.enforcement = "evaluate"'
expect fail "the live ruleset only reports and does not enforce"

switched_with_ruleset other-branch '.conditions.ref_name.include = ["refs/heads/release"]'
expect fail "the ruleset protects another branch, not live"

# The switched situation, with live's head deployed differently.
switched_with_live_checks() { # switched_with_live_checks <name> <check runs json>
  new_case "$1"
  rulesets "$MAIN_RULESET" "$LIVE_RULESET"
  branch main "$NEW_SHA"
  branch live "$OLD_SHA"
  checks "$OLD_SHA" "$2"
  checks "$NEW_SHA" "$CHECKS_NOT_DEPLOYED"
  deployments "$DEPLOYMENTS_OF_LIVE"
}

switched_with_live_checks live-not-deployed "$CHECKS_NOT_DEPLOYED"
expect fail "live's head was never deployed by Mintlify"

switched_with_live_checks live-deploy-failed "$(jq -c '(.check_runs[] | select(.name == "Mintlify Deployment")) |= (.conclusion = "failure")' <<<"$CHECKS_DEPLOYED")"
expect fail "Mintlify's deployment of live's head failed"

switched_with_live_checks live-deploy-running "$(jq -c '(.check_runs[] | select(.name == "Mintlify Deployment")) |= (.status = "in_progress" | .conclusion = null)' <<<"$CHECKS_DEPLOYED")"
expect fail "Mintlify is still deploying live's head"

switched_with_live_checks deploy-check-from-another-app "$(jq -c '(.check_runs[] | select(.name == "Mintlify Deployment")) |= (.app.slug = "github-actions")' <<<"$CHECKS_DEPLOYED")"
expect fail "the green Mintlify Deployment check on live's head was not made by Mintlify"

new_case main-deploy-running
rulesets "$MAIN_RULESET" "$LIVE_RULESET"
branch main "$NEW_SHA"
branch live "$OLD_SHA"
checks "$OLD_SHA" "$CHECKS_DEPLOYED"
checks "$NEW_SHA" "$(jq -c '(.check_runs[] | select(.name == "Mintlify Deployment")) |= (.status = "in_progress" | .conclusion = null)' <<<"$CHECKS_DEPLOYED")"
deployments "$DEPLOYMENTS_OF_LIVE"
expect fail "Mintlify has started deploying main's new head"

# GitHub does not answer for the checks on main's new head (a rate limit or an
# outage), so whether Mintlify deployed it is unknown.
new_case main-checks-unreadable
rulesets "$MAIN_RULESET" "$LIVE_RULESET"
branch main "$NEW_SHA"
branch live "$OLD_SHA"
checks "$OLD_SHA" "$CHECKS_DEPLOYED"
deployments "$DEPLOYMENTS_OF_LIVE"
expect fail "the checks on main's new head could not be read"

echo
echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
