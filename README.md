# Mintlify Starter Kit

Use the starter kit to get your docs deployed and ready to customize.

Click the green **Use this template** button at the top of this repo to copy the Mintlify starter kit. The starter kit contains examples with

- Guide pages
- Navigation
- Customizations
- API reference pages
- Use of popular components

**[Follow the full quickstart guide](https://starter.mintlify.com/quickstart)**

## Development

Install the [Mintlify CLI](https://www.npmjs.com/package/mint) to preview your documentation changes locally. To install, use the following command:

```
npm i -g mint
```

Run the following command at the root of your documentation, where your `docs.json` is located:

```
mint dev
```

View your local preview at `http://localhost:3000`.

## Publishing changes

Merging to `main` does not publish. The live help site at eggz.ai/help is built from the `live` branch, and Mintlify publishes every push to `live`. The help release moves `live` when a batch is released; the ruleset on `live` lets only a deploy key push to it. A page merged to `main` stays off the live site until its batch is released.

The staging copy shows the last cut batch, so a batch's help pages can be read before the batch is released. It is a second Mintlify project that publishes the `staging` branch to its own `.mintlify.site` address, and only members of the Mintlify organization can read it. The batch cut moves `staging`; the ruleset on `staging` stops anyone deleting or force pushing it. The staging address is on that project's Domain setup page in the Mintlify dashboard.

Where to check help pages:

- Before the cut: from help `main`, run `mint dev` and open `http://localhost:3000/help/...` in real Chrome.
- After the cut: on the staging address, in real Chrome, signed in to Mintlify with the agent login.

`bash scripts/check-live-branch.sh` checks that this still holds. The branch, the Mintlify setting, the ruleset on `live` and the check are described in [`docs/workspaces/internal/live-branch.md`](docs/workspaces/internal/live-branch.md); the staging copy in [`docs/workspaces/internal/staging-copy.md`](docs/workspaces/internal/staging-copy.md).

## Need help?

### Troubleshooting

- If your dev environment isn't running: Run `mint update` to ensure you have the most recent version of the CLI.
- If a page loads as a 404: Make sure you are running in a folder with a valid `docs.json`.

### Resources
- [Mintlify documentation](https://mintlify.com/docs)
