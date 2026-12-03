#!/usr/bin/env bash
# Tests for check-internal-docs-hidden.sh.
#
# Each case says how a help site answers, puts a stand-in `curl` first on PATH
# that answers that way, runs the check against it and compares the check's
# exit status with what the case should give (0 = passes, non-zero = fails).
# The pages checked are this repo's own files, as the real check reads them.
#
# Run: bash scripts/check-internal-docs-hidden.test.sh
set -u

here="$(cd "$(dirname "$0")" && pwd)"
check="$here/check-internal-docs-hidden.sh"
site="https://help-site.test"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Stand-in for `curl ... -w '%{http_code}' <url>`: prints the status the case
# gave for the URL's path, or the site's usual answer: 200 for a page under
# /help/, 404 for anything else. A case with FAKE_SITE_DOWN set answers like
# curl does when nothing is listening: status 000 and exit 7.
mkdir -p "$work/bin"
cat > "$work/bin/curl" <<'FAKE'
#!/usr/bin/env bash
url="${*: -1}"
if [ -n "${FAKE_SITE_DOWN:-}" ]; then printf '000'; exit 7; fi
path="/${url#*://*/}"
code="$(awk -v p="$path" '$1 == p { print $2; exit }' "$FAKE_ANSWERS")"
if [ -z "$code" ]; then
  case "$path" in
    /help/*) code=200 ;;
    *) code=404 ;;
  esac
fi
printf '%s' "$code"
FAKE
chmod +x "$work/bin/curl"

passed=0
failed=0
answers="$work/answers"

new_case() { : > "$answers"; unset FAKE_SITE_DOWN GIT_DIR; }
answer() { echo "$1 $2" >> "$answers"; } # answer <path> <status>

expect() { # expect pass|fail <description> [check arguments...]
  local want="$1" desc="$2" out status
  shift 2
  out="$(PATH="$work/bin:$PATH" FAKE_ANSWERS="$answers" bash "$check" "$@" 2>&1)"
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

new_case
expect pass "every internal doc answers 404 and every help page answers 200" "$site"

new_case
expect pass "a site address ending in a slash is read the same way" "$site/"

new_case
answer /docs/CONTEXT 200
expect fail "an internal doc is published (docs/CONTEXT answers 200)" "$site"

new_case
answer /docs/internal/alignment-register-stub 200
expect fail "a doc under docs/internal is published" "$site"

new_case
answer /AGENTS 200
expect fail "the repo's agent instructions at the root are published" "$site"

new_case
answer /AGENTS.md 200
expect fail "an internal doc is published as raw Markdown (AGENTS.md answers 200)" "$site"

new_case
answer /docs/CONTEXT 500
expect fail "an internal doc answers neither 404 nor 200: only 404 proves it is gone" "$site"

new_case
answer /.mintlify/workflows/draft-feature-docs 200
expect pass "Mintlify's own folder is not read as docs (an older mint dev serves it, the site does not)" "$site"

new_case
answer /help/guides/onboarding 404
expect fail "a real help page is missing (the exclusions reach too far)" "$site"

new_case
FAKE_SITE_DOWN=1
export FAKE_SITE_DOWN
expect fail "nothing answers at the site address" "$site"

# The check lists the pages to ask for from git. Outside a git checkout (an
# unpacked download of the repo) git lists nothing, and a check that asked the
# site about no pages must not pass.
new_case
GIT_DIR="$work/not-a-git-checkout"
export GIT_DIR
expect fail "outside a git checkout, where there are no pages to check" "$site"

new_case
expect fail "no site address given"

echo
echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
