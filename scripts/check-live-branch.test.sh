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
# The staging ruleset, from scripts/staging-branch-ruleset.json.
STAGING_RULESET="$(jq -c '. + {id: 3}' "$here/staging-branch-ruleset.json")"

CHECKS_DEPLOYED='{"total_count":2,"check_runs":[{"name":"mintlify","status":"completed","conclusion":"success","app":{"slug":"github-actions"}},{"name":"Mintlify Deployment","status":"completed","conclusion":"success","app":{"slug":"mintlify"},"output":{"title":"Deployment Succeeded"}}]}'
CHECKS_NOT_DEPLOYED='{"total_count":1,"check_runs":[{"name":"mintlify","status":"completed","conclusion":"success","app":{"slug":"github-actions"}}]}'
# What Mintlify posts on a commit it did not publish (seen on this repo's
# pull request heads, 2 Dec 2026).
CHECKS_SKIPPED='{"total_count":2,"check_runs":[{"name":"mintlify","status":"completed","conclusion":"success","app":{"slug":"github-actions"}},{"name":"Mintlify Deployment","status":"completed","conclusion":"skipped","app":{"slug":"mintlify"},"output":{"title":"Skipping deployment","summary":"No eligible deployments found for changes"}}]}'

# Mintlify's GitHub deployments, newest first as GitHub lists them. Mintlify
# records one each time it builds a branch, a publish or a pull request
# preview, and the two records are the same. Only the deployment's status
# tells them apart: its environment_url is the help site for a publish and
# the branch's own preview site for a preview (seen on all 252 of this repo's
# deployments, 2 Dec 2026). A deployment printed here carries its statuses
# under "_statuses"; deployments() saves them as the answer for that
# deployment's statuses. Its id comes from created_at, so the deployments in
# one list need different times. The commit built defaults to OLD_SHA and the
# state to success.
deployment_of() { # deployment_of <ref> <created_at> <creator> <environment_url> [<sha> [<state>]]
  printf '{"id":%s,"ref":"%s","sha":"%s","environment":"staging","description":"Mintlify Preview Deployment","creator":{"login":"%s"},"created_at":"%s","_statuses":[{"state":"%s","environment":"staging","description":"Mintlify Preview Deployment","environment_url":"%s"}]}' "${2//[^0-9]/}" "$1" "${5:-$OLD_SHA}" "$3" "$2" "${6:-success}" "$4"
}
# The staging copy is a second Mintlify project that publishes `staging` to
# its own .mintlify.site address. Its real address is in
# docs/workspaces/internal/staging-copy.md; any .mintlify.site address will do
# here.
STAGING_SITE="https://example-help-staging.mintlify.site"
mintlify_staging_build_of() { # mintlify_staging_build_of <sha> <state> <created_at>
  deployment_of staging "$3" "mintlify[bot]" "$STAGING_SITE" "$1" "$2"
}
mintlify_publish_of() { # mintlify_publish_of <ref> <created_at>
  deployment_of "$1" "$2" "mintlify[bot]" "https://eggz.ai"
}
mintlify_preview_of() { # mintlify_preview_of <ref> <created_at>
  deployment_of "$1" "$2" "mintlify[bot]" "https://eggz-${1//\//-}.mintlify.site"
}
DEPLOYMENTS_OF_MAIN="[$(mintlify_publish_of main 2026-11-30T13:32:58Z)]"
DEPLOYMENTS_OF_LIVE="[$(mintlify_publish_of live 2026-12-02T10:00:00Z),$(mintlify_publish_of main 2026-11-30T13:32:58Z)]"

# --- helpers -----------------------------------------------------------------

case_dir=""
new_case() {
  case_dir="$work/case-$1"
  mkdir -p "$case_dir"
}
answer() { # answer <api path> <json>
  printf '%s' "$2" > "$case_dir/$(printf '%s' "$1" | tr '/' '_').json"
}
saved() { # saved <api path> <json when nothing is saved>: the answer saved so far
  local file
  file="$case_dir/$(printf '%s' "$1" | tr '/' '_').json"
  if [ -f "$file" ]; then cat "$file"; else printf '%s' "$2"; fi
}
add_ruleset() { # add_ruleset <ruleset json>: adds it to the case's rulesets
  answer "repos/$repo/rulesets/$(jq -r .id <<<"$1")" "$1"
  answer "repos/$repo/rulesets" "$(saved "repos/$repo/rulesets" "[]" | jq -c --argjson r "$1" '. + [{id: $r.id, name: $r.name, target: $r.target, enforcement: $r.enforcement}]')"
}
rulesets() { # rulesets <ruleset json>...
  local r
  for r in "$@"; do add_ruleset "$r"; done
}
branch() { answer "repos/$repo/branches/$1" "{\"name\":\"$1\",\"commit\":{\"sha\":\"$2\"}}"; }
checks() { answer "repos/$repo/commits/$1/check-runs" "$2"; }
deployments() { # deployments <deployments json>
  local d
  answer "repos/$repo/deployments" "$(jq -c 'map(del(._statuses))' <<<"$1")"
  while IFS= read -r d; do
    answer "repos/$repo/deployments/$(jq -r .id <<<"$d")/statuses" "$(jq -c ._statuses <<<"$d")"
  done < <(jq -c '.[] | select(has("_statuses"))' <<<"$1")
}
add_newest_deployment() { # add_newest_deployment <deployment json>: puts it first in the case's deployments
  deployments "$(saved "repos/$repo/deployments" "[]" | jq -c --argjson d "$1" '[$d] + .')"
}

# The staging copy in place, added to the case so far: `staging` at OLD_SHA,
# protected by the staging ruleset, and the staging copy's newest build of it
# green.
staging_ready() {
  add_ruleset "$STAGING_RULESET"
  branch staging "$OLD_SHA"
  add_newest_deployment "$(mintlify_staging_build_of "$OLD_SHA" success 2026-12-03T12:00:00Z)"
}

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
staging_ready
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
staging_ready
expect fail "live is made and protected, but Mintlify's newest deployment is still of main"

new_case live-deployed-by-someone-else
rulesets "$MAIN_RULESET" "$LIVE_RULESET"
branch main "$OLD_SHA"
branch live "$OLD_SHA"
checks "$OLD_SHA" "$CHECKS_DEPLOYED"
deployments "[$(deployment_of live 2026-12-02T10:00:00Z helpingwithtech https://eggz.ai),$(mintlify_publish_of main 2026-11-30T13:32:58Z)]"
staging_ready
expect fail "the newest deployment of live was not made by Mintlify, whose newest is still of main"

new_case no-mintlify-deployment
rulesets "$MAIN_RULESET" "$LIVE_RULESET"
branch main "$OLD_SHA"
branch live "$OLD_SHA"
checks "$OLD_SHA" "$CHECKS_DEPLOYED"
deployments "[]"
staging_ready
expect fail "Mintlify has no deployment on GitHub, so the branch it publishes is unknown"

new_case merged-after-switch
rulesets "$MAIN_RULESET" "$LIVE_RULESET"
branch main "$NEW_SHA"
branch live "$OLD_SHA"
checks "$OLD_SHA" "$CHECKS_DEPLOYED"
checks "$NEW_SHA" "$CHECKS_NOT_DEPLOYED"
deployments "$DEPLOYMENTS_OF_LIVE"
staging_ready
expect pass "a help page merged to main after the switch was not deployed"

new_case merged-after-switch-skipped
rulesets "$MAIN_RULESET" "$LIVE_RULESET"
branch main "$NEW_SHA"
branch live "$OLD_SHA"
checks "$OLD_SHA" "$CHECKS_DEPLOYED"
checks "$NEW_SHA" "$CHECKS_SKIPPED"
deployments "$DEPLOYMENTS_OF_LIVE"
staging_ready
expect pass "a merge to main after the switch that Mintlify marked skipped was not deployed"

new_case main-deploy-failed
rulesets "$MAIN_RULESET" "$LIVE_RULESET"
branch main "$NEW_SHA"
branch live "$OLD_SHA"
checks "$OLD_SHA" "$CHECKS_DEPLOYED"
checks "$NEW_SHA" "$(jq -c '(.check_runs[] | select(.name == "Mintlify Deployment")) |= (.conclusion = "failure")' <<<"$CHECKS_DEPLOYED")"
deployments "$DEPLOYMENTS_OF_LIVE"
staging_ready
expect fail "Mintlify tried to deploy main's new head (and failed)"

new_case main-still-deploys
rulesets "$MAIN_RULESET" "$LIVE_RULESET"
branch main "$NEW_SHA"
branch live "$OLD_SHA"
checks "$OLD_SHA" "$CHECKS_DEPLOYED"
checks "$NEW_SHA" "$CHECKS_DEPLOYED"
deployments "$DEPLOYMENTS_OF_LIVE"
staging_ready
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
staging_ready
expect fail "repository admins can bypass the live ruleset"

switched_with_ruleset admin-instead-of-deploy-key '.bypass_actors = [{"actor_id": 5, "actor_type": "RepositoryRole", "bypass_mode": "always"}]'
staging_ready
expect fail "the live ruleset's only bypass is repository admins, not a deploy key"

switched_with_ruleset no-update-rule '.rules |= map(select(.type != "update"))'
staging_ready
expect fail "the live ruleset lets anyone with write access move live"

switched_with_ruleset no-deletion-rule '.rules |= map(select(.type != "deletion"))'
staging_ready
expect fail "the live ruleset lets live be deleted"

switched_with_ruleset no-force-push-rule '.rules |= map(select(.type != "non_fast_forward"))'
staging_ready
expect fail "the live ruleset lets live be force pushed"

switched_with_ruleset evaluate-only '.enforcement = "evaluate"'
staging_ready
expect fail "the live ruleset only reports and does not enforce"

switched_with_ruleset other-branch '.conditions.ref_name.include = ["refs/heads/release"]'
staging_ready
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
staging_ready
expect fail "live's head was never deployed by Mintlify"

switched_with_live_checks live-deploy-failed "$(jq -c '(.check_runs[] | select(.name == "Mintlify Deployment")) |= (.conclusion = "failure")' <<<"$CHECKS_DEPLOYED")"
staging_ready
expect fail "Mintlify's deployment of live's head failed"

switched_with_live_checks live-deploy-running "$(jq -c '(.check_runs[] | select(.name == "Mintlify Deployment")) |= (.status = "in_progress" | .conclusion = null)' <<<"$CHECKS_DEPLOYED")"
staging_ready
expect fail "Mintlify is still deploying live's head"

switched_with_live_checks deploy-check-from-another-app "$(jq -c '(.check_runs[] | select(.name == "Mintlify Deployment")) |= (.app.slug = "github-actions")' <<<"$CHECKS_DEPLOYED")"
staging_ready
expect fail "the green Mintlify Deployment check on live's head was not made by Mintlify"

new_case main-deploy-running
rulesets "$MAIN_RULESET" "$LIVE_RULESET"
branch main "$NEW_SHA"
branch live "$OLD_SHA"
checks "$OLD_SHA" "$CHECKS_DEPLOYED"
checks "$NEW_SHA" "$(jq -c '(.check_runs[] | select(.name == "Mintlify Deployment")) |= (.status = "in_progress" | .conclusion = null)' <<<"$CHECKS_DEPLOYED")"
deployments "$DEPLOYMENTS_OF_LIVE"
staging_ready
expect fail "Mintlify has started deploying main's new head"

# GitHub does not answer for the checks on main's new head (a rate limit or an
# outage), so whether Mintlify deployed it is unknown.
new_case main-checks-unreadable
rulesets "$MAIN_RULESET" "$LIVE_RULESET"
branch main "$NEW_SHA"
branch live "$OLD_SHA"
checks "$OLD_SHA" "$CHECKS_DEPLOYED"
deployments "$DEPLOYMENTS_OF_LIVE"
staging_ready
expect fail "the checks on main's new head could not be read"

new_case preview-after-switch
rulesets "$MAIN_RULESET" "$LIVE_RULESET"
branch main "$OLD_SHA"
branch live "$OLD_SHA"
checks "$OLD_SHA" "$CHECKS_DEPLOYED"
deployments "[$(mintlify_preview_of docs/some-preview 2026-12-03T10:00:00Z),$(mintlify_publish_of live 2026-12-02T10:00:00Z)]"
staging_ready
expect pass "after the switch, Mintlify built a pull request preview after its last build of live"

new_case only-previews
rulesets "$MAIN_RULESET" "$LIVE_RULESET"
branch main "$OLD_SHA"
branch live "$OLD_SHA"
checks "$OLD_SHA" "$CHECKS_DEPLOYED"
deployments "[$(mintlify_preview_of docs/some-preview 2026-12-03T10:00:00Z),$(mintlify_preview_of live 2026-12-02T10:00:00Z)]"
staging_ready
expect fail "Mintlify's deployments are all previews, so the branch it publishes is unknown"

# GitHub does not answer for the statuses of Mintlify's newest deployment, so
# whether it was a publish of main is unknown.
new_case deployment-statuses-unreadable
rulesets "$MAIN_RULESET" "$LIVE_RULESET"
branch main "$OLD_SHA"
branch live "$OLD_SHA"
checks "$OLD_SHA" "$CHECKS_DEPLOYED"
deployments "[$(mintlify_publish_of main 2026-12-03T10:00:00Z | jq -c 'del(._statuses)'),$(mintlify_publish_of live 2026-12-02T10:00:00Z)]"
staging_ready
expect fail "the statuses of Mintlify's newest deployment could not be read"

new_case live-excluded
rulesets "$MAIN_RULESET" "$(jq -c '.conditions.ref_name.exclude = ["refs/heads/live"]' <<<"$LIVE_RULESET")"
branch main "$OLD_SHA"
branch live "$OLD_SHA"
checks "$OLD_SHA" "$CHECKS_DEPLOYED"
deployments "$DEPLOYMENTS_OF_LIVE"
staging_ready
expect fail "the live ruleset includes and also excludes refs/heads/live, so it does not protect live"

# GitHub matches a ruleset's ref patterns with File.fnmatch and
# File::FNM_PATHNAME (docs.github.com, "Using fnmatch syntax"): `*`, `?` and
# `[...]` match within one part of the ref name and never across `/`, and
# `**/` matches any number of parts, none included.
switched_with_ruleset live-excluded-by-star '.conditions.ref_name.exclude = ["refs/heads/*"]'
staging_ready
expect fail "the live ruleset excludes refs/heads/*, which matches live"

switched_with_ruleset live-excluded-by-any-folders '.conditions.ref_name.exclude = ["**/live"]'
staging_ready
expect fail "the live ruleset excludes **/live, which matches live"

switched_with_ruleset live-excluded-by-no-folders '.conditions.ref_name.exclude = ["refs/heads/**/live"]'
staging_ready
expect fail "the live ruleset excludes refs/heads/**/live, which matches live"

switched_with_ruleset live-excluded-by-one-character '.conditions.ref_name.exclude = ["refs/heads/l?v[a-e]"]'
staging_ready
expect fail "the live ruleset excludes refs/heads/l?v[a-e], which matches live"

switched_with_ruleset live-excluded-by-all '.conditions.ref_name.exclude = ["~ALL"]'
staging_ready
expect fail "the live ruleset excludes every branch"

switched_with_ruleset star-stops-at-slash '.conditions.ref_name.exclude = ["refs/*"]'
staging_ready
expect pass "the live ruleset excludes refs/*, which does not reach past a slash to live"

switched_with_ruleset other-branches-excluded '.conditions.ref_name.exclude = ["refs/heads/live-*", "~DEFAULT_BRANCH"]'
staging_ready
expect pass "the live ruleset excludes other branches, not live"

# --- the staging copy ----------------------------------------------------------

# The switched situation, with the staging copy left out; each case adds its
# own version of it.
switched_without_staging() { # switched_without_staging <name>
  new_case "$1"
  rulesets "$MAIN_RULESET" "$LIVE_RULESET"
  branch main "$OLD_SHA"
  branch live "$OLD_SHA"
  checks "$OLD_SHA" "$CHECKS_DEPLOYED"
  deployments "$DEPLOYMENTS_OF_LIVE"
}

# The staging copy in place, with the staging ruleset changed by a jq filter.
staging_with_ruleset() { # staging_with_ruleset <name> <jq filter>
  switched_without_staging "$1"
  add_ruleset "$(jq -c "$2" <<<"$STAGING_RULESET")"
  branch staging "$OLD_SHA"
  add_newest_deployment "$(mintlify_staging_build_of "$OLD_SHA" success 2026-12-03T12:00:00Z)"
}

switched_without_staging no-staging-ruleset
branch staging "$OLD_SHA"
add_newest_deployment "$(mintlify_staging_build_of "$OLD_SHA" success 2026-12-03T12:00:00Z)"
expect fail "staging exists and the staging copy built it, but no ruleset protects staging"

staging_with_ruleset staging-no-deletion-rule '.rules |= map(select(.type != "deletion"))'
expect fail "the staging ruleset lets staging be deleted"

staging_with_ruleset staging-no-force-push-rule '.rules |= map(select(.type != "non_fast_forward"))'
expect fail "the staging ruleset lets staging be force pushed"

staging_with_ruleset staging-evaluate-only '.enforcement = "evaluate"'
expect fail "the staging ruleset only reports and does not enforce"

staging_with_ruleset staging-admin-bypass '.bypass_actors = [{"actor_id": 5, "actor_type": "RepositoryRole", "bypass_mode": "always"}]'
expect fail "repository admins can bypass the staging ruleset, so they could delete or force push staging"

# GitHub leaves the bypass list out for someone who cannot edit the ruleset,
# so who can bypass it is unknown.
staging_with_ruleset staging-bypass-unknown 'del(.bypass_actors)'
expect fail "GitHub did not say who can bypass the staging ruleset"

staging_with_ruleset staging-other-branch '.conditions.ref_name.include = ["refs/heads/stage"]'
expect fail "the staging ruleset protects another branch, not staging"

staging_with_ruleset staging-excluded '.conditions.ref_name.exclude = ["refs/heads/*"]'
expect fail "the staging ruleset excludes refs/heads/*, which matches staging"

staging_with_ruleset staging-other-branches-excluded '.conditions.ref_name.exclude = ["refs/heads/staging-*", "~DEFAULT_BRANCH"]'
expect pass "the staging ruleset excludes other branches, not staging"

# The staging copy in place, with staging at <sha> and the staging copy's
# builds given as deployment json, newest first.
staging_with_builds() { # staging_with_builds <name> <staging sha> <deployment json>...
  local name="$1" sha="$2" d
  shift 2
  switched_without_staging "$name"
  add_ruleset "$STAGING_RULESET"
  branch staging "$sha"
  for d in "$@"; do
    add_newest_deployment "$d"
  done
}

switched_without_staging no-staging-branch
add_ruleset "$STAGING_RULESET"
expect fail "the staging ruleset is in place, but there is no staging branch"

staging_with_builds staging-never-built "$OLD_SHA"
expect fail "the staging copy has never built staging"

staging_with_builds staging-moved-and-built "$NEW_SHA" \
  "$(mintlify_staging_build_of "$OLD_SHA" success 2026-12-03T12:00:00Z)" \
  "$(mintlify_staging_build_of "$NEW_SHA" success 2026-12-03T13:00:00Z)"
expect pass "staging moved forward and the staging copy built its new head"

staging_with_builds staging-moved-not-built-yet "$NEW_SHA" \
  "$(mintlify_staging_build_of "$OLD_SHA" success 2026-12-03T12:00:00Z)"
expect fail "staging moved forward and the staging copy has not built its new head yet"

staging_with_builds staging-build-failed "$OLD_SHA" \
  "$(mintlify_staging_build_of "$OLD_SHA" failure 2026-12-03T12:00:00Z)"
expect fail "the staging copy's build of staging's head failed"

staging_with_builds staging-build-running "$OLD_SHA" \
  "$(mintlify_staging_build_of "$OLD_SHA" in_progress 2026-12-03T12:00:00Z)"
expect fail "the staging copy is still building staging's head"

staging_with_builds staging-rebuild-failed "$OLD_SHA" \
  "$(mintlify_staging_build_of "$OLD_SHA" success 2026-12-03T12:00:00Z)" \
  "$(mintlify_staging_build_of "$OLD_SHA" failure 2026-12-03T13:00:00Z)"
expect fail "the staging copy's newest build of staging's head failed, after an earlier one succeeded"

staging_with_builds staging-built-by-someone-else "$OLD_SHA" \
  "$(deployment_of staging 2026-12-03T12:00:00Z helpingwithtech "$STAGING_SITE")"
expect fail "the only build of staging was not made by Mintlify"

# The live project publishing staging to the help site is not the staging
# copy: its build is not on a .mintlify.site address. A later publish of live
# keeps the live lines green, so only the staging line can fail.
staging_with_builds staging-on-the-live-site "$OLD_SHA" \
  "$(deployment_of staging 2026-12-03T12:00:00Z "mintlify[bot]" https://eggz.ai)" \
  "$(mintlify_publish_of live 2026-12-03T14:00:00Z)"
expect fail "Mintlify published staging to the live help site, not to the staging copy's own address"

# Private authentication works on a .mintlify.site address only.
staging_with_builds staging-on-a-custom-domain "$OLD_SHA" \
  "$(deployment_of staging 2026-12-03T12:00:00Z "mintlify[bot]" https://staging.example.com "$OLD_SHA" success)"
expect fail "the staging copy publishes to a custom domain, not to its own .mintlify.site address"

staging_with_builds staging-preview-after-build "$OLD_SHA" \
  "$(mintlify_staging_build_of "$OLD_SHA" success 2026-12-03T12:00:00Z)" \
  "$(deployment_of docs/some-preview 2026-12-03T13:00:00Z "mintlify[bot]" https://eggz-docs-some-preview.mintlify.site "$NEW_SHA" failure)"
expect pass "a failed pull request preview of another branch, built after the staging copy's build, does not count"

# GitHub does not answer for the statuses of the staging copy's newest build,
# so whether it succeeded is unknown. A later publish of live keeps the live
# lines green, so only the staging line can fail.
staging_with_builds staging-statuses-unreadable "$OLD_SHA" \
  "$(mintlify_staging_build_of "$OLD_SHA" success 2026-12-03T12:00:00Z)" \
  "$(mintlify_staging_build_of "$OLD_SHA" success 2026-12-03T13:00:00Z | jq -c 'del(._statuses)')" \
  "$(mintlify_publish_of live 2026-12-03T14:00:00Z)"
expect fail "the statuses of the staging copy's newest build could not be read"

echo
echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
