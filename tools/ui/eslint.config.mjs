// eslint.config.mjs (harbor#737) — tools/ui's lint gates: yard's TypeScript profile verbatim (eslint-profile.mjs, held to its template by lint status.ui-gates-copied,
// tools/ui/gates-provenance.md) plus what harbor adds for its Svelte components. Run: bunx eslint . (in tools/ui).
import svelte from "eslint-plugin-svelte";
import tseslint from "typescript-eslint";
import profile from "./eslint-profile.mjs";

export default [
  ...profile,
  ...svelte.configs.recommended,
  {
    files: ["**/*.svelte"],
    languageOptions: { parserOptions: { parser: tseslint.parser, projectService: true, extraFileExtensions: [".svelte"] } },
    // The page is server-rendered and never hydrates: {@html} would bypass Svelte's escaping, so it is refused outright.
    // Keys tell the client which list item moved; nothing here runs on the client, so a key would only be noise.
    rules: { "svelte/no-at-html-tags": "error", "svelte/require-each-key": "off" },
  },
];
