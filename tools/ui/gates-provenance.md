# tools/ui's gates are yard's

`harbor ui` runs under yard's TypeScript profile (harbor#737, the operator's decision of 2026-11-29). These files are copies of
yard's `templates/base` templates (renamed to harbor's file-name standard: `tsconfig-base.json`, `eslint-profile.mjs`), rendered for a node project (the `{{#if node}}` wrapper removed), taken from yard at `7f76f83`.
A yard upgrade does not reach a copy by itself, so lint `status.ui-gates-copied` holds each one to its template:

- each copy, less any `# harbor: begin` … `# harbor: end` block, hashes to the sha256 below, so a local edit is red;
- where a yard checkout is on the box, the sha256 below equals that template rendered today, so a yard change that has not reached
  this copy is red.

To take a yard change: copy the template again, keep harbor's marked block, and write the new sha256 here in the same commit.

| file | yard template | sha256 |
|---|---|---|
| `tsconfig-base.json` | `templates/base/tsconfig.base.json.tmpl` | `4dd189f95e8986e1738a6f673d8650e6c02b30f3cd88a8934467e84a5de1247e` |
| `eslint-profile.mjs` | `templates/base/eslint.config.mjs.tmpl` | `19d61225912f3af1cbef318a97be42b66f5122ee3d545177bc24c92d3ecab9a1` |
| `bunfig.toml` | `templates/base/bunfig.toml.tmpl` | `5c082c2ac4084ca53bb9bcb2576d4c17cf28f32e2fa345988214e5d4042098b2` |

What harbor adds stays outside the copies, or inside a marked block:

- `eslint.config.mjs` spreads `eslint-profile.mjs` and adds the Svelte rules: `svelte/no-at-html-tags` at error, and
  `svelte/require-each-key` off because the page never hydrates.
- `bunfig.toml` preloads `svelte-plugin.ts` for `bun test`, inside its marked block.
- `tsconfig.json` is harbor's own. Yard's is project-shaped; this one adds bun's types and the `.svelte` files.
- Biome is not used: yard's `biome.json` formats only `src/**` and `tests/**`, and it is a formatter, not a gate.
