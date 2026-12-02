# The staging copy: the help pages of the batch being tested

Last updated: 3 Dec 2026

The CEO reads a batch's help pages on the staging copy before releasing the batch. The staging copy is a second
Mintlify project built from this repo's `staging` branch, on its own `.mintlify.site` address, and only
members of the Mintlify organization can read it. `staging` holds the last cut batch, so the staging copy
shows that batch's help pages while eggz.ai/help still shows the last released batch (`live`).

```text
help pull request  ->  merged to main  ->  batch tag cut  ->  batch released  ->  eggz.ai/help
   check with mint dev                     staging moves        live moves
   on localhost:3000                       (staging copy)       (live site)
```

## Where agents check help pages

- **Before the cut**, a page merged to `main` and not yet in a batch: check out help `main`, run `mint dev`
  and open `http://localhost:3000/help/...` in real Chrome.
- **After the cut**: open the staging address in real Chrome, signed in to Mintlify with the agent login.
  Signed out, the staging address asks for a sign-in and shows no help page.

## The pieces

| Piece | Where | What it holds |
|---|---|---|
| Branch `staging` | GitHub, `helpingwithtech/eggzHelpWebApp` | The last cut batch. It started at live's commit. The batch cut moves it forward; nothing else does. |
| Ruleset on `staging` | GitHub repo Settings, Rules, Rulesets; source file `scripts/staging-branch-ruleset.json` | No deletion and no force push, with no bypass for anyone. A fast-forward push is allowed, which is how the batch cut moves it. |
| Staging project | Mintlify dashboard, a second project in the eggz organization. Its Git Settings: repository `helpingwithtech/eggzHelpWebApp`, branch `staging` | Publishes every push to `staging` to its own `.mintlify.site` address. The live project (Git Settings branch `live`, see [`live-branch.md`](./live-branch.md)) is a separate project and is not changed by it. |
| Private access | The staging project's Settings, Access | Only members of the Mintlify organization can read it ([Mintlify: Authentication setup](https://www.mintlify.com/docs/deploy/authentication-setup)). It must stay private: Mintlify does not hide a `.mintlify.site` address from search engines ([Mintlify](https://www.mintlify.com/docs/help-center/default-subdomain-indexed-alongside-custom-domain)), so an open staging copy would put unreleased help pages in search results. |
| Check script | `scripts/check-live-branch.sh` (its fifth and sixth lines), tests in `scripts/check-live-branch.test.sh` | Fails unless the two facts below are true. |

The staging address is on the staging project's Domain setup page in the Mintlify dashboard, and the check
prints it on its last line ("the staging copy at https://... built staging's head ...").

## The check script

```bash
bash scripts/check-live-branch.sh        # needs gh signed in with admin access to the repo
bash scripts/check-live-branch.test.sh   # its tests; they fake GitHub's answers
```

Besides the four facts about `live` in [`live-branch.md`](./live-branch.md), it fails unless:

5. An active ruleset on `refs/heads/staging` has the deletion and force push rules and an empty bypass list,
   and none of its exclude patterns matches `refs/heads/staging`. GitHub lists a ruleset's bypass actors only
   to someone who can edit it, so a missing list fails too.
6. `staging` exists, and the staging copy's newest build of it is of staging's head and succeeded.

Mintlify records a GitHub deployment each time it builds a branch
(`gh api repos/helpingwithtech/eggzHelpWebApp/deployments`). The staging copy's builds are the deployments of
ref `staging` made by `mintlify[bot]` whose newest status points `environment_url` at a `.mintlify.site`
address. A publish of `staging` to `https://eggz.ai` is not the staging copy: it would mean the live project
publishes `staging`, and the third line fails on it.

## Mintlify plan

The Mintlify organization is on the Free plan (read on its Billing page, 3 Dec 2026). A preview for every
pull request is on a paid plan, so the staging copy and `mint dev` are where help pages are read before
release.

## Undoing the staging copy

In this order, so the staging project never builds from a missing branch:

1. Mintlify dashboard: delete the staging project. Check the project name first; never the live project.
2. Delete the ruleset: `gh api -X DELETE repos/helpingwithtech/eggzHelpWebApp/rulesets/<id>` (the id is in
   `gh api repos/helpingwithtech/eggzHelpWebApp/rulesets`).
3. Delete the branch: `gh api -X DELETE repos/helpingwithtech/eggzHelpWebApp/git/refs/heads/staging`.
