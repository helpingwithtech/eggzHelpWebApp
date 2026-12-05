# The `live` branch: what customers see at eggz.ai/help

Last updated: 3 Dec 2026

Merging a help pull request to `main` does not publish it. The live help site is built from the `live`
branch, and only the help release moves `live`, when a batch is released. Until then a merged page waits
on `main`, so the help site never describes a feature customers do not have yet.

## How a help page reaches customers

```text
help pull request  ->  merged to main  ->  batch tag cut  ->  batch released  ->  live moves  ->  eggz.ai/help
                       (not published)                        (help release fast-forwards live to the tag)
```

Moving `live` belongs to the help release ticket
([eggzWebApp#2182](https://github.com/helpingwithtech/eggzWebApp/issues/2182)). Until that ticket adds
its deploy key, nothing can move `live`; that is intended.

## The pieces

| Piece | Where | What it holds |
|---|---|---|
| Branch `live` | GitHub, `helpingwithtech/eggzHelpWebApp` | The commit the live site is built from. It started at main's head on the day of the switch, the commit customers already saw, so customers saw no change. |
| Mintlify deployment branch | Mintlify dashboard, Git Settings (`https://app.mintlify.com/settings/project/git-settings`) | Set to `live` (it was `main`). Every push to `live` publishes. |
| Ruleset on `live` | GitHub repo Settings, Rules, Rulesets; source file `scripts/live-branch-ruleset.json` | No deletion, no force push, and no update except by a deploy key. Repository admins cannot bypass it. |
| Check script | `scripts/check-live-branch.sh`, tests in `scripts/check-live-branch.test.sh` | Fails unless the four facts below are true. |

Mintlify marks each commit it publishes with a `Mintlify Deployment` check from the Mintlify GitHub App
("Your changes are now live at https://eggz.ai!"). That check is how the script tells what Mintlify
published. Mintlify also records a GitHub deployment (`gh api repos/helpingwithtech/eggzHelpWebApp/deployments`)
each time it builds a branch, for a publish and for a pull request preview alike, and the two records look
the same. The deployment's status tells them apart: a publish points `environment_url` at the help site
(`https://eggz.ai`), a preview at the branch's own preview site (`https://eggz-<branch>.mintlify.site`). The
branch of the newest publish is how the script tells which branch Mintlify publishes.

## The check script

```bash
bash scripts/check-live-branch.sh        # needs gh signed in with admin access to the repo
bash scripts/check-live-branch.test.sh   # its tests; they fake GitHub's answers
```

It fails unless all of these are true:

1. An active ruleset on `refs/heads/live` has the deletion, force push and update rules, and its only
   bypass is a deploy key. None of its exclude patterns matches `refs/heads/live`, matched the way GitHub
   does ([Using fnmatch syntax](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/creating-rulesets-for-a-repository#using-fnmatch-syntax)).
2. The head of `live` has a green `Mintlify Deployment` check.
3. Mintlify's newest publish to `https://eggz.ai` is of `live`. Pull request previews built since do not
   count. Until Git Settings say `live`, it is of `main`, and the check fails with "Mintlify's newest
   publish to https://eggz.ai is of main, not live".
4. When `main` is ahead of `live`, main's head has no `Mintlify Deployment` check, or only one that
   Mintlify marked skipped ("Skipping deployment"). Mintlify posts that skipped check on commits it does
   not publish, such as pull request heads.

Until `main` moves past `live`, the second and fourth lines cannot tell `main` and `live` apart, because
both point at the same commit; the third line is what proves the switch. The first merge to `main` after
the switch is the further proof: main's new head must not get a green or running `Mintlify Deployment`
check.

On every pull request that changes `scripts/`, the `Live branch check` workflow
(`.github/workflows/live-branch-check.yml`) runs the script's tests and `shellcheck` on the script and
its tests.

## What changes for Mintlify's own tools

- **Web editor.** Publish commits to the deployment branch. On a protected deployment branch the editor
  offers "Create branch" instead, so an editor publish cannot reach customers
  ([Mintlify: Publish](https://www.mintlify.com/docs/editor/publish)). Make help changes as pull requests to
  `main`.
- **Mintlify agent and automations.** Their pull requests target the deployment branch, now `live`
  ([Mintlify](https://www.mintlify.com/docs/help-center/agent-opens-pull-requests-against-deploy-branch)).
  The ruleset stops them merging there. Change such a pull request's base to `main` before review.
- **Rollbacks** are on Mintlify's Enterprise plan only
  ([Mintlify: Rollbacks](https://www.mintlify.com/docs/deploy/rollbacks)). On this plan, undoing a release
  means moving `live` again.

## Undoing the switch

In this order, so the site never builds from a missing branch:

1. Mintlify dashboard, Git Settings: set the branch back to `main` and save.
2. Delete the ruleset: `gh api -X DELETE repos/helpingwithtech/eggzHelpWebApp/rulesets/<id>` (the id is in
   `gh api repos/helpingwithtech/eggzHelpWebApp/rulesets`).
3. Delete the branch: `gh api -X DELETE repos/helpingwithtech/eggzHelpWebApp/git/refs/heads/live`.
