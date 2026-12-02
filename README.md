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

`bash scripts/check-live-branch.sh` checks that this still holds. The branch, the Mintlify setting, the ruleset on `live` and the check are described in [`docs/workspaces/internal/live-branch.md`](docs/workspaces/internal/live-branch.md).

## Need help?

### Troubleshooting

- If your dev environment isn't running: Run `mint update` to ensure you have the most recent version of the CLI.
- If a page loads as a 404: Make sure you are running in a folder with a valid `docs.json`.

### Resources
- [Mintlify documentation](https://mintlify.com/docs)
