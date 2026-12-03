#!/usr/bin/env bash
# Checks that a help site keeps this repo's internal agent docs unpublished.
# Exits 0 when every line says "ok", 1 otherwise.
#
# Run: bash scripts/check-internal-docs-hidden.sh <site address>
#   A pull request's Mintlify preview  https://eggz-<branch>.mintlify.site
#   A local preview (`mint dev`)       http://localhost:3000
#   The Mintlify address               https://eggz.mintlify.app
#
# What it checks, and why:
#   1. Every Markdown file outside help/ (AGENTS.md, CLAUDE.md, CONTEXT.md,
#      docs/**) answers 404, as a page and as raw Markdown (<page>.md).
#      Mintlify publishes every Markdown file in the repo unless .mintignore
#      (or its own default list) leaves it out, and a page left out of the
#      navigation is still published to anyone who knows its address.
#      Mintlify's own folder, .mintlify/, is not checked: Mintlify leaves it
#      out by default (https://www.mintlify.com/docs/organize/mintignore),
#      though the older `mint dev` that CI pins still serves its Markdown.
#   2. Every help page (help/**/*.mdx) answers 200, so the exclusions do not
#      reach a page customers need, and a site that is down cannot pass.
set -u

site="${1:-}"
if [ -z "$site" ]; then
  echo "usage: bash scripts/check-internal-docs-hidden.sh <site address>" >&2
  exit 2
fi
site="${site%/}"

cd "$(dirname "$0")/.." || exit 2

# The pages to check are listed from git. Outside a git checkout git lists
# none, and a check that asked the site about no pages must not pass.
if [ -z "$(git ls-files -- 'help/*.mdx' 2>/dev/null)" ]; then
  echo "found no help pages to check: run this from a git checkout of the help repo" >&2
  exit 2
fi

problems=0
ok() { echo "ok:   $*"; }
problem() { echo "FAIL: $*"; problems=$((problems + 1)); }
status_of() { curl -s -o /dev/null --max-time 60 -w '%{http_code}' "$site/$1"; }

while IFS= read -r file; do
  page="${file%.*}"
  for path in "$page" "$page.md"; do
    status="$(status_of "$path")"
    if [ "$status" = 404 ]; then
      ok "/$path answers 404"
    else
      problem "/$path answers $status, not 404: $file is published"
    fi
  done
done < <(git ls-files -- '*.md' '*.mdx' | grep -v -e '^help/' -e '^\.mintlify/')

while IFS= read -r file; do
  page="${file%.mdx}"
  status="$(status_of "$page")"
  if [ "$status" = 200 ]; then
    ok "/$page answers 200"
  else
    problem "/$page answers $status, not 200: the help page $file is not published"
  fi
done < <(git ls-files -- 'help/*.mdx')

echo
if [ "$problems" -eq 0 ]; then
  echo "Internal docs are unpublished and every help page is up at $site."
  exit 0
fi
echo "$problems problem(s) at $site."
exit 1
