// svelte-plugin.ts (harbor#737) — Svelte components compile for the server at import: `harbor ui` and `bun test` preload this, so a .svelte file
// imports like a module and renders with svelte/server's render(). No build step and no client bundle: the page ships no Svelte runtime.
import { plugin } from "bun";
import { compile } from "svelte/compiler";

plugin({
  name: "svelte-server",
  setup(build) {
    build.onLoad({ filter: /\.svelte$/ }, async ({ path }) => {
      const { js } = compile(await Bun.file(path).text(), { filename: path, generate: "server", dev: false });
      return { contents: js.code, loader: "js" };
    });
  },
});
