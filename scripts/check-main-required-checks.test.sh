#!/usr/bin/env bash
# Tests for check-main-required-checks.sh.
#
# Each case saves GitHub's answer for the rules on `main` and a copy of the
# "Validate docs" workflow for one situation, puts a stand-in `gh` first on
# PATH that replays the answer, runs the check and compares its exit status
# with what the situation should give (0 = passes, non-zero = fails).
#
# Run: bash scripts/check-main-required-checks.test.sh
set -u

here="$(cd "$(dirname "$0")" && pwd)"
check="$here/check-main-required-checks.sh"
repo="helpingwithtech/eggzHelpWebApp"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Stand-in for `gh api <path> [--jq <expr>]`: prints the answer saved for
# <path>, or fails like gh does on a 404.
mkdir -p "$work/bin"
cat > "$work/bin/gh" <<'FAKE'
#!/usr/bin/env bash
[ "${1:-}" = api ] || { echo "fake gh: only 'gh api' is faked" >&2; exit 2; }
file="$FAKE_GH_DIR/$(printf '%s' "$2" | tr '/' '_').json"
if [ ! -f "$file" ]; then
  echo "gh: Not Found (HTTP 404)" >&2
  exit 1
fi
if [ "${3:-}" = --jq ]; then jq -r "$4" "$file"; else cat "$file"; fi
FAKE
chmod +x "$work/bin/gh"

# --- GitHub answers used by the cases ---------------------------------------

# What `gh api repos/<repo>/rules/branches/main` answers: every active rule on
# main, one entry per rule. GitHub adds where each rule came from; the check
# reads only type and parameters.
rules_of() { # rules_of <ruleset json>
  jq -c '[.rules[] | . + {ruleset_source_type: "Repository", ruleset_source: "helpingwithtech/eggzHelpWebApp", ruleset_id: 27448097}]' <<<"$1"
}

# The ruleset on main as it was before this change (read 3 Dec 2026): a pull
# request, no force push, no deletion, and no required check.
RULES_BEFORE="$(rules_of '{"rules":[{"type":"pull_request","parameters":{"required_approving_review_count":0}},{"type":"non_fast_forward"},{"type":"deletion"}]}')"

# The ruleset on main from scripts/main-branch-ruleset.json.
RULES_AFTER="$(rules_of "$(cat "$here/main-branch-ruleset.json")")"

# The same, with the mintlify check posted by some app other than GitHub
# Actions (15368), which anyone with such an app could post.
RULES_OTHER_APP="$(jq -c 'map(if .type == "required_status_checks" then .parameters.required_status_checks = [{context: "mintlify", integration_id: 99}] else . end)' <<<"$RULES_AFTER")"

# The same, with the required check but without the pull request rule.
RULES_NO_PULL_REQUEST="$(jq -c 'map(select(.type != "pull_request"))' <<<"$RULES_AFTER")"

# --- Workflows used by the cases ---------------------------------------------

WORKFLOW_NOW="$here/../.github/workflows/validate-docs.yml"

# The workflow as it was before this change: pull requests ran the check only
# when they changed one of these paths.
workflow_with_paths() {
  cat <<'YAML'
name: Validate docs

on:
  pull_request:
    paths:
      - "help/**"
      - "docs.json"
  push:
    branches: [main]
    paths:
      - "help/**"

jobs:
  mintlify:
    runs-on: ubuntu-latest
YAML
}

workflow_with_paths_ignore() {
  cat <<'YAML'
name: Validate docs

on:
  pull_request:
    paths-ignore:
      - "README.md"
  push:
    branches: [main]

jobs:
  mintlify:
    runs-on: ubuntu-latest
YAML
}

workflow_without_pull_request() {
  cat <<'YAML'
name: Validate docs

on:
  push:
    branches: [main]

jobs:
  mintlify:
    runs-on: ubuntu-latest
YAML
}

# --- helpers -----------------------------------------------------------------

case_dir=""
new_case() { # new_case <name> <rules json>
  case_dir="$work/case-$1"
  mkdir -p "$case_dir"
  printf '%s' "$2" > "$case_dir/$(printf '%s' "repos/$repo/rules/branches/main" | tr '/' '_').json"
}

failures=0
expect() { # expect <pass|fail> <description> <workflow file>
  local want="$1" description="$2" workflow="$3" output status
  output="$(PATH="$work/bin:$PATH" FAKE_GH_DIR="$case_dir" HELP_REPO="$repo" \
    VALIDATE_DOCS_WORKFLOW="$workflow" bash "$check" 2>&1)"
  status=$?
  if { [ "$want" = pass ] && [ "$status" -eq 0 ]; } || { [ "$want" = fail ] && [ "$status" -ne 0 ]; }; then
    echo "ok:   $description"
  else
    echo "FAIL: $description (wanted $want, exit $status)"
    printf '%s\n' "$output" | sed 's/^/      /'
    failures=$((failures + 1))
  fi
}

# --- cases -------------------------------------------------------------------

workflow_with_paths > "$work/with-paths.yml"
workflow_with_paths_ignore > "$work/with-paths-ignore.yml"
workflow_without_pull_request > "$work/without-pull-request.yml"

new_case before "$RULES_BEFORE"
expect fail "before: no required check and a paths filter on pull requests" "$work/with-paths.yml"

new_case after "$RULES_AFTER"
expect pass "after: main requires mintlify and every pull request runs it" "$WORKFLOW_NOW"

new_case no-required-check "$RULES_BEFORE"
expect fail "main does not require the mintlify check" "$WORKFLOW_NOW"

new_case other-app "$RULES_OTHER_APP"
expect fail "main requires a mintlify check from an app other than GitHub Actions" "$WORKFLOW_NOW"

new_case no-pull-request "$RULES_NO_PULL_REQUEST"
expect fail "main no longer requires a pull request" "$WORKFLOW_NOW"

new_case paths "$RULES_AFTER"
expect fail "pull requests run the check only when they change listed paths" "$work/with-paths.yml"

new_case paths-ignore "$RULES_AFTER"
expect fail "pull requests that change only ignored paths skip the check" "$work/with-paths-ignore.yml"

new_case no-pull-request-trigger "$RULES_AFTER"
expect fail "the workflow does not run on pull requests at all" "$work/without-pull-request.yml"

case_dir="$work/case-no-answer"
mkdir -p "$case_dir"
expect fail "GitHub does not answer" "$WORKFLOW_NOW"

if [ "$failures" -gt 0 ]; then
  echo "$failures case(s) failed"
  exit 1
fi
echo "all cases passed"
