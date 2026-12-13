# Changelog

## 0.3.7

- Check Nix files: `.nix` maps to the Nix grammar, so comments in a `.nix` edit are reviewed like any other language.
- The Nix grammar is compiled in, so `.nix` files are checked.
- The Claude Code plugin loads again: `hooks/hooks.json` now nests its matchers under `hooks`, the shape Claude Code requires. Before, `claude plugin list` reported "Hook load failed: hooks.json must have 'hooks'" and the plugin checked nothing.

## 0.3.8

- Updated the bundled Effect runtime and its Node platform adapter to the newest release permitted by the 3-day cooldown. The CLI and hook contract are unchanged; the launcher is rebuilt against the newer runtime.
