#!/usr/bin/env bash
# Checks that the live help site (eggz.ai/help) publishes only from the `live`
# branch, so a help page merged to `main` stays off the site until its batch
# is released. Exits 0 when every line says "ok", 1 otherwise.
#
# Run: bash scripts/check-live-branch.sh   (needs `gh` signed in as a repo
# admin: GitHub returns a ruleset's bypass list only to someone who can edit
# the ruleset)
#
# What it checks, and why:
#   1. A ruleset on `live` stops deletion and force pushes and lets nothing
#      but a deploy key move the branch (no bypass for repository admins).
#   2. The commit at the head of `live` has a green "Mintlify Deployment"
#      check: Mintlify deployed it, so it is what customers see.
#   3. Mintlify's newest GitHub deployment is of `live`: Mintlify's Git
#      Settings publish `live`, not `main`. This is what tells the two apart
#      while they point at the same commit.
#   4. When `main` is ahead of `live`, main's head has no "Mintlify
#      Deployment" check, or only one Mintlify marked skipped ("Skipping
#      deployment"): merging to `main` did not publish.
set -u

repo="${HELP_REPO:-helpingwithtech/eggzHelpWebApp}"
problems=0
ok() { echo "ok:   $*"; }
problem() { echo "FAIL: $*"; problems=$((problems + 1)); }

# 1. The live ruleset ---------------------------------------------------------

live_ruleset_ok='
  .target == "branch"
  and .enforcement == "active"
  and any(.conditions.ref_name.include[]; . == "refs/heads/live")
  and ([.rules[].type] | contains(["deletion", "non_fast_forward", "update"]))
  and (.bypass_actors | length) == 1
  and .bypass_actors[0].actor_type == "DeployKey"
'

if ruleset_ids="$(gh api "repos/$repo/rulesets" --jq '.[].id')"; then
  found=""
  for id in $ruleset_ids; do
    if [ "$(gh api "repos/$repo/rulesets/$id" --jq "$live_ruleset_ok")" = true ]; then
      found="$id"
    fi
  done
  if [ -n "$found" ]; then
    ok "ruleset $found protects live: no deletion, no force push, only a deploy key can move it"
  else
    problem "no active ruleset on live that stops deletion and force pushes and lets only a deploy key move it"
  fi
else
  problem "could not read the repo's rulesets"
fi

# 2. What Mintlify deployed -----------------------------------------------------

# Prints "<status> <conclusion>" of the commit's Mintlify Deployment check,
# or nothing when the commit has none.
mintlify_deployment() {
  gh api "repos/$repo/commits/$1/check-runs?per_page=100" --jq \
    '[.check_runs[] | select(.name == "Mintlify Deployment" and .app.slug == "mintlify")] | first | select(. != null) | "\(.status) \(.conclusion)"'
}

if live_sha="$(gh api "repos/$repo/branches/live" --jq '.commit.sha' 2>/dev/null)"; then
  if [ "$(mintlify_deployment "$live_sha")" = "completed success" ]; then
    ok "live's head $live_sha has a green Mintlify Deployment check"
  else
    problem "live's head $live_sha has no green Mintlify Deployment check"
  fi
else
  live_sha=""
  problem "there is no live branch"
fi

# 3. The branch Mintlify publishes ---------------------------------------------

# Mintlify records a GitHub deployment each time it builds a branch, and GitHub
# lists them newest first. deployed_ref is the branch of Mintlify's newest
# one, or empty when Mintlify has none.
if deployed_ref="$(gh api "repos/$repo/deployments?per_page=100" --jq \
  '[.[] | select(.creator.login == "mintlify[bot]")] | first | select(. != null) | .ref')"; then
  if [ "$deployed_ref" = live ]; then
    ok "Mintlify's newest deployment is of live"
  elif [ -z "$deployed_ref" ]; then
    problem "Mintlify has no deployment on GitHub, so the branch it publishes is unknown"
  else
    problem "Mintlify's newest deployment is of $deployed_ref, not live: Mintlify still publishes $deployed_ref"
  fi
else
  problem "could not read the repo's deployments"
fi

# 4. Merging to main does not publish ------------------------------------------

if main_sha="$(gh api "repos/$repo/branches/main" --jq '.commit.sha')"; then
  if [ "$main_sha" = "$live_sha" ]; then
    ok "main's head is the same commit as live's"
  elif ! main_deployment="$(mintlify_deployment "$main_sha")"; then
    problem "could not read the checks on main's head $main_sha"
  elif [ -z "$main_deployment" ] || [ "$main_deployment" = "completed skipped" ]; then
    ok "main's head $main_sha was not deployed by Mintlify"
  else
    problem "main's head $main_sha has a Mintlify Deployment check ($main_deployment): merging to main still publishes"
  fi
else
  problem "could not read main's head"
fi

[ "$problems" -eq 0 ]
