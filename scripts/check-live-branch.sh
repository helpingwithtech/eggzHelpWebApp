#!/usr/bin/env bash
# Checks that the live help site (eggz.ai/help) publishes only from the `live`
# branch, so a help page merged to `main` stays off the site until its batch
# is released, and that the staging copy of the help site shows the `staging`
# branch, the last cut batch. Exits 0 when every line says "ok", 1 otherwise.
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
#   5. A ruleset on `staging` stops deletion and force pushes for everyone (no
#      bypass), and its exclude list does not match `staging`.
#   6. `staging` exists, and the staging copy's newest build of it (a Mintlify
#      deployment of `staging` to a .mintlify.site address) is of its head and
#      succeeded: the staging copy shows what `staging` holds.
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

# Whether the ruleset protects the ref: the jq verdict on it is true, and no
# pattern in its exclude list matches the ref (GitHub does not apply a ruleset
# to a ref its exclude list matches, whatever its include list says). Says no
# when GitHub does not answer.
protects() { # protects <ruleset id> <ref> <jq verdict>
  local verdict pattern
  {
    read -r verdict
    [ "$verdict" = true ] || return 1
    while IFS= read -r pattern; do
      ref_matches "$pattern" "$2" && return 1
    done
    return 0
  } <<<"$(gh api "repos/$repo/rulesets/$1" --jq "($3), .conditions.ref_name.exclude[]?")"
}

# Prints the id of a ruleset that protects the ref (see protects), or nothing
# when none does. Fails when GitHub does not list the repo's rulesets.
ruleset_protecting() { # ruleset_protecting <ref> <jq verdict>
  local ids id found=""
  ids="$(gh api "repos/$repo/rulesets" --jq '.[].id')" || return 1
  for id in $ids; do
    if protects "$id" "$1" "$2"; then
      found="$id"
    fi
  done
  echo "$found"
}

if found="$(ruleset_protecting refs/heads/live "$live_ruleset_ok")"; then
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

# 5. The staging ruleset ---------------------------------------------------------

# No bypass at all: GitHub lists the bypass actors only to someone who can
# edit the ruleset, so a missing list is not an empty one.
staging_ruleset_ok='
  .target == "branch"
  and .enforcement == "active"
  and any(.conditions.ref_name.include[]; . == "refs/heads/staging")
  and ([.rules[].type] | contains(["deletion", "non_fast_forward"]))
  and (.bypass_actors | type) == "array"
  and (.bypass_actors | length) == 0
'

if found="$(ruleset_protecting refs/heads/staging "$staging_ruleset_ok")"; then
  if [ -n "$found" ]; then
    ok "ruleset $found protects staging: no one can delete or force push it"
  else
    problem "no active ruleset applies to staging (included, not excluded) that stops deletion and force pushes for everyone"
  fi
else
  problem "could not read the repo's rulesets"
fi

# 6. What the staging copy built -----------------------------------------------

# The staging copy is a second Mintlify project that publishes `staging` to its
# own .mintlify.site address. Its builds are Mintlify deployments of staging
# whose status points at that address; a publish of staging to the help site
# is not the staging copy.
staging_site_pattern='^https://[a-z0-9-]+\.mintlify\.site(/.*)?$'

# Prints "<sha> <state> <address>" of the staging copy's newest build of
# staging among Mintlify's 100 newest deployments of staging, or nothing when
# there is none. Fails when GitHub does not answer.
staging_build() {
  local deployments id sha status
  deployments="$(gh api "repos/$repo/deployments?ref=staging&per_page=100" --jq \
    '.[] | select(.creator.login == "mintlify[bot]" and .ref == "staging") | "\(.id) \(.sha)"')" || return 1
  while read -r id sha; do
    [ -n "$id" ] || continue
    status="$(gh api "repos/$repo/deployments/$id/statuses?per_page=1" --jq '.[0] | "\(.state) \(.environment_url // "")"')" || return 1
    if [[ ${status#* } =~ $staging_site_pattern ]]; then
      echo "$sha $status"
      return 0
    fi
  done <<<"$deployments"
}

if staging_sha="$(gh api "repos/$repo/branches/staging" --jq '.commit.sha' 2>/dev/null)"; then
  if ! build="$(staging_build)"; then
    problem "could not read the repo's deployments of staging or their statuses"
  elif [ -z "$build" ]; then
    problem "the staging copy has never built staging: Mintlify has no deployment of staging to a .mintlify.site address"
  else
    read -r built_sha state address <<<"$build"
    if [ "$built_sha" != "$staging_sha" ]; then
      problem "the staging copy's newest build of staging is of $built_sha, not staging's head $staging_sha"
    elif [ "$state" != success ]; then
      problem "the staging copy's newest build of staging's head $staging_sha is $state, not success"
    else
      ok "the staging copy at $address built staging's head $staging_sha"
    fi
  fi
else
  problem "there is no staging branch"
fi

[ "$problems" -eq 0 ]
