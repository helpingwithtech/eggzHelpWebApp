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
  # The rulesets that require mintlify from GitHub Actions.
  requiring_ids="$(jq -r --argjson app "$github_actions_app_id" '
      .[] | select(.type == "required_status_checks")
      | select(any(.parameters.required_status_checks[]; .context == "mintlify" and .integration_id == $app))
      | .ruleset_id' <<<"$rules")"
  if [ -n "$requiring_ids" ]; then
    ok "main requires the mintlify check from GitHub Actions"
    # Nobody may skip that ruleset. GitHub returns the bypass list only to
    # someone who can edit the ruleset, so a missing list fails too.
    for id in $requiring_ids; do
      bypass="$(gh api "repos/$repo/rulesets/$id" --jq 'if has("bypass_actors") then (.bypass_actors | length) else "unknown" end')"
      case "$bypass" in
        0) ok "nobody can skip ruleset $id" ;;
        unknown | "") problem "could not read who can skip ruleset $id (needs gh signed in as a repo admin)" ;;
        *) problem "ruleset $id lets $bypass actor(s) skip it, so they can merge without the mintlify check" ;;
      esac
    done
  else
    problem "main does not require the mintlify check from GitHub Actions (app id $github_actions_app_id)"
  fi
else
  problem "could not read the rules on main from GitHub"
fi

# 2. Every pull request gets the check -------------------------------------------

# How the workflow's `on:` names pull_request: "unfiltered" (no paths,
# branches, types or other filter under it), "filtered: <its filters>", or
# "missing". Parsed as YAML, so inline mappings and comments count the same as
# the block form. YAML reads a bare `on` key as true.
pull_request_trigger() {
  ruby -ryaml -e '
    on = YAML.safe_load(File.read(ARGV[0])) || {}
    on = on.key?("on") ? on["on"] : on[true]
    case on
    when String then puts(on == "pull_request" ? "unfiltered" : "missing")
    when Array then puts(on.include?("pull_request") ? "unfiltered" : "missing")
    when Hash
      if !on.key?("pull_request") then puts "missing"
      elsif on["pull_request"].nil? || on["pull_request"] == {} then puts "unfiltered"
      elsif on["pull_request"].is_a?(Hash) then puts "filtered: #{on["pull_request"].keys.join(", ")}"
      else puts "filtered: #{on["pull_request"].inspect}"
      end
    else puts "missing"
    end
  ' "$workflow"
}

if [ ! -f "$workflow" ]; then
  problem "no workflow at $workflow"
elif ! trigger="$(pull_request_trigger)"; then
  problem "could not read the workflow at $workflow as YAML"
elif [ "$trigger" = unfiltered ]; then
  ok "the workflow runs the mintlify check on every pull request"
elif [ "$trigger" = missing ]; then
  problem "the workflow does not run on pull requests"
else
  problem "the workflow's pull_request trigger is ${trigger}, so some pull requests never get the mintlify check and cannot merge"
fi

[ "$problems" -eq 0 ]
