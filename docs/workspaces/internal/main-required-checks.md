# What a help pull request needs before it can merge to `main`

Last updated: 3 Dec 2026

A help pull request cannot merge to `main` until the help site's own check, `mintlify`, has passed on its
latest commit. Before this, a red `mintlify` run did not stop a merge, so a broken link could land on
`main` even though every agent is told to run `mint broken-links` first.

## The ruleset on `main`

Ruleset 27448097, "Pull request only on main" (GitHub repo Settings, Rules, Rulesets; source file
`scripts/main-branch-ruleset.json`). It applies to the default branch, has no bypass list, so nobody can
skip it, and holds four rules:

| Rule | What it does | Why |
|---|---|---|
| `pull_request` | Every change to `main` comes through a pull request; 0 approvals needed. | Each change runs the checks and leaves a record. |
| `non_fast_forward` | No force push to `main`. | Merged history cannot be rewritten. |
| `deletion` | `main` cannot be deleted. | It is where every help change waits for its batch. |
| `required_status_checks` | The `mintlify` check from GitHub Actions (app id 15368) must pass on the pull request's latest commit. Branches do not have to be up to date with `main` first. | A broken link or a page with no `title` or `description` stops the merge. Naming GitHub Actions means no other app can post a passing `mintlify`. |

Read it with `gh api repos/helpingwithtech/eggzHelpWebApp/rulesets/27448097`. The `live` branch has its own
ruleset; see [`live-branch.md`](./live-branch.md).

## The `mintlify` check

`.github/workflows/validate-docs.yml` ("Validate docs", job `mintlify`) runs `mint broken-links` and checks
that every page under `help/` has a `title` and a `description`. It runs on every pull request, whatever
it changes. It used to run only when a pull request changed `help/**`, `docs.json`, `docs/**`,
`cloudflare/**` or the workflow; with the check required, a pull request outside those paths, such as one
that only changes `README.md`, would never get the check and could never merge.

Keep in mind when editing the workflow:

- The required check is matched by the job's name. Renaming the `mintlify` job, or adding a paths filter
  back to its `pull_request` trigger, stops pull requests merging until the ruleset matches again.
- It runs on Node 22. On Node 26, `mint broken-links` exits 1 with no message (help site issue #80).
- Mintlify's own CI checks are on its Pro and Enterprise plans only
  ([Mintlify: CI checks](https://www.mintlify.com/docs/deploy/ci)), so this GitHub Actions job is the
  check `main` requires.

## Checking it

```bash
bash scripts/check-main-required-checks.sh        # needs gh signed in as a repo admin, and ruby
bash scripts/check-main-required-checks.test.sh   # its tests; they fake GitHub's answers
```

The script reads the rules GitHub applies to `main` (`gh api repos/helpingwithtech/eggzHelpWebApp/rules/branches/main`),
the ruleset that requires the check, and the workflow file. It fails unless `main` requires a pull
request, blocks force pushes and deletion, and requires `mintlify` from GitHub Actions; nobody can skip
that ruleset (GitHub shows the bypass list only to a repo admin); the workflow's `pull_request`
trigger has no filter at all (no paths, branches or types), read as YAML; and its `mintlify` job keeps
that name and has no job-level `if:`.

## When a pull request says merging is blocked

- **`mintlify` is red.** Open its run, fix what it names (a broken link, a missing `title` or
  `description`), and push to the same branch.
- **`mintlify` is missing.** The pull request's latest commit has no run, for example on a pull request
  opened before the check ran on every pull request. Push a commit to its branch, or press "Update
  branch", to start one.

## Changing or undoing it

The ruleset is changed through the rulesets API with the whole ruleset as the body, so every rule it
keeps must be in the file:

```bash
gh api -X PUT repos/helpingwithtech/eggzHelpWebApp/rulesets/27448097 --input scripts/main-branch-ruleset.json
```

To stop requiring the check, remove the `required_status_checks` rule from the file and run the same
command.
