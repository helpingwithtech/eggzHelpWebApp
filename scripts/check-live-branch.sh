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
#      but a deploy key move the branch (no bypass for repository admins),
#      and its exclude list does not match `live`.
#   2. The commit at the head of `live` has a green "Mintlify Deployment"
#      check: Mintlify deployed it, so it is what customers see.
#   3. Mintlify's newest publish to the help site is of `live`, not a pull
#      request preview: Mintlify's Git Settings publish `live`, not `main`.
#      This is what tells the two apart while they point at the same commit.
#   4. When `main` is ahead of `live`, main's head has no "Mintlify
#      Deployment" check, or only one Mintlify marked skipped ("Skipping
#      deployment"): merging to `main` did not publish.
# Scratch comment: keeps this pull request touching scripts/ (never merged).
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

# Whether a ruleset ref pattern matches the ref, the way GitHub matches them:
# File.fnmatch with File::FNM_PATHNAME, so `*`, `?` and `[...]` match within
# one part of the ref name and never across `/`, and a `**/` part matches any
# number of parts, none included. ~ALL matches every branch.
# https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/creating-rulesets-for-a-repository#using-fnmatch-syntax
ref_matches() { # ref_matches <pattern> <ref>
  local pattern="$1" ref="$2"
  [ "$pattern" = "~ALL" ] && return 0
  if [ "${pattern:0:3}" = "**/" ]; then
    ref_matches "${pattern:3}" "$ref" && return 0
    [[ $ref == */* ]] && ref_matches "$pattern" "${ref#*/}"
    return
  fi
  # shellcheck disable=SC2053 # the part of the pattern is a glob on purpose
  [[ ${ref%%/*} == ${pattern%%/*} ]] || return 1
  if [[ $pattern == */* ]] && [[ $ref == */* ]]; then
    ref_matches "${pattern#*/}" "${ref#*/}"
  else
    [[ $pattern != */* ]] && [[ $ref != */* ]]
  fi
}

# Whether the ruleset protects live: it is live_ruleset_ok, and no pattern in
# its exclude list matches refs/heads/live (GitHub does not apply a ruleset to
# a ref its exclude list matches, whatever its include list says). Says no
# when GitHub does not answer.
protects_live() { # protects_live <ruleset id>
  local verdict pattern
  {
    read -r verdict
    [ "$verdict" = true ] || return 1
    while IFS= read -r pattern; do
      ref_matches "$pattern" refs/heads/live && return 1
    done
    return 0
  } <<<"$(gh api "repos/$repo/rulesets/$1" --jq "($live_ruleset_ok), .conditions.ref_name.exclude[]?")"
}

if ruleset_ids="$(gh api "repos/$repo/rulesets" --jq '.[].id')"; then
  found=""
  for id in $ruleset_ids; do
    if protects_live "$id"; then
      found="$id"
    fi
  done
  if [ -n "$found" ]; then
    ok "ruleset $found protects live: no deletion, no force push, only a deploy key can move it"
  else
    problem "no active ruleset applies to live (included, not excluded) that stops deletion and force pushes and lets only a deploy key move it"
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

# Mintlify records a GitHub deployment each time it builds a branch: a publish
# to the help site, or a pull request preview. The two records are the same
# ("staging", "Mintlify Preview Deployment"). Only the deployment's status
# tells them apart: a publish's environment_url is the help site, a preview's
# is the branch's own preview site, such as
# https://eggz-docs-bill-capture-formats.mintlify.site (seen on all 252 of
# this repo's deployments, 2 Dec 2026).
site_url="https://eggz.ai"

# Prints the branch of Mintlify's newest publish to the help site among its
# 100 newest deployments (GitHub lists them newest first), or nothing when
# none of them is a publish. Fails when GitHub does not answer.
published_ref() {
  local deployments id ref url
  deployments="$(gh api "repos/$repo/deployments?per_page=100" --jq \
    '.[] | select(.creator.login == "mintlify[bot]") | "\(.id) \(.ref)"')" || return 1
  while read -r id ref; do
    [ -n "$id" ] || continue
    url="$(gh api "repos/$repo/deployments/$id/statuses?per_page=1" --jq '.[0].environment_url // ""')" || return 1
    if [ "$url" = "$site_url" ]; then
      echo "$ref"
      return 0
    fi
  done <<<"$deployments"
}

if deployed_ref="$(published_ref)"; then
  if [ "$deployed_ref" = live ]; then
    ok "Mintlify's newest publish to $site_url is of live"
  elif [ -z "$deployed_ref" ]; then
    problem "Mintlify has no publish to $site_url among its deployments on GitHub, so the branch it publishes is unknown"
  else
    problem "Mintlify's newest publish to $site_url is of $deployed_ref, not live: Mintlify still publishes $deployed_ref"
  fi
else
  problem "could not read the repo's deployments or their statuses"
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
