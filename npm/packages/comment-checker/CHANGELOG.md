# Changelog

## 0.3.9

### Patch Changes

- Releases are versioned by pnpm from this version on. The code is unchanged.

## 0.3.8

### Patch Changes

- Updated the bundled Effect runtime and its Node platform adapter to the newest release permitted by the 3-day cooldown. The CLI and hook contract are unchanged; the launcher is rebuilt against the newer runtime.

## 0.3.7

### Patch Changes

- Check Nix files: `.nix` maps to the Nix grammar, so comments in a `.nix` edit are reviewed like any other language. The Nix grammar is compiled in, so `.nix` files are checked. The Claude Code plugin loads again: `hooks/hooks.json` now nests its matchers under `hooks`, the shape Claude Code requires. Before, `claude plugin list` reported "Hook load failed: hooks.json must have 'hooks'" and the plugin checked nothing.

## 0.1.1

  - First automated release with pinned Rust toolchain and async workflow scripts.

## 0.1.2

  - Release v0.1.1 with fixed binary smoke test, multiplatform tarball assets, and automated GitHub release notes.

## 0.1.3

  - Release v0.1.2 with cross-platform release scripts and automated GitHub releases.

## 0.1.4

  - Release v0.1.2 with pinned rust-toolchain, cross-platform scripts, direct shebang execution, and automated GitHub releases.

## 0.1.5

  - Fix Windows artifact upload path and execute full release pipeline.

## 0.1.6

  - Comments introduced by an `Edit` or `MultiEdit` are now judged the same way as comments written by a `Write`. Previously an edit reported only what a comment's own wording revealed — a bare `TODO`, commented-out code, a note about the change just made — so a comment that restated the code beside it or narrated the loop below it was reported on a whole-file write but passed on an edit. Nothing to configure; expect edits to existing files to be flagged more often.

## 0.1.7

  - Fix GitHub releases to include platform binaries for every supported operating system and architecture.

## 0.1.8

  - The `--version` flag now reports the same version as the installed package. Previously it always reported `0.1.0` regardless of which release was installed.

## 0.2.0

  - Flagged-comment reports now go to stderr instead of stdout, so the agent that made the edit actually receives them. A blocked verdict previously exited 2 with its report on stdout, which the hook contract discards, so the block arrived carrying no explanation of what was flagged.  If you capture reports yourself, read stderr. Exit codes are unchanged: 0 when nothing is flagged, 2 when something is.

## 0.3.0

  - This repository is also a Claude Code plugin. Enabling it runs a PostToolUse hook that tries `comment-checker --strip`, then `direnv exec`. If both miss and the project has `flake.nix`, the error tells you to run `direnv allow` or `nix develop`.
  - `--strip` deletes whole-line flagged comments from the file named in the hook payload. Without the flag, the hook still only reports. After a strip, the message names a code change to make — rename, extract, or tighten a type — instead of asking you to delete the comment.

## 0.3.1

  - The `PostToolUse` hook is shipped as compiled `run.js` instead of `run.ts`, so it runs on Deno versions that refuse type-stripping inside `node_modules`. Type-checking is preserved through JSDoc annotations and `checkJs` in `hooks/deno.jsonc`.

## 0.3.2

  - The `PostToolUse` hook command now invokes `deno run --config <plugin>/hooks/deno.jsonc … <plugin>/hooks/run.ts` explicitly. The config file is what makes Deno treat the hook as a first-class module instead of node-compat material: without it, a hook living under `node_modules` (as an installed plugin does) cannot resolve `@std/*` or `arktype` and never reaches the checker. Passing the config restores the TypeScript source (`run.ts`) with its real imports, replacing the compiled `run.js` shipped in 0.3.1.

## 0.3.3

  - Build the CLI binary directly from source in the Nix flake instead of fetching release assets, ensuring environments using Nix or direnv run the matching version with full command support.

## 0.3.4

  - The hook no longer crashes on startup in some environments and silently skips every write, and it no longer needs write access to your files — it flags unnecessary comments read-only and reports them to the model.

## 0.3.5

  - The documented Claude Code hook command no longer exits without reading the tool payload, so hosts that pipe large payloads no longer fail with a broken pipe. When `comment-checker` is not on `PATH` it now tries `direnv exec` next. When neither finds the checker, the hook reads the whole payload, prints `comment-checker did not run — nothing checked this write.` and exits 1. When the checker runs but exits with a code other than 0 or 2, for example after a crash, the hook reads the rest of the payload, prints `comment-checker failed (exit <code>) — nothing checked this write.` and exits 1. If you copied an earlier snippet, replace its `command` with the one in the README.
  - The Claude Code plugin hook no longer exits without reading the tool payload, so hosts that pipe large payloads no longer fail with a broken pipe. It passes through only the checker's own exit codes 0 and 2. When the checker cannot be found, or `deno` is missing or fails to start, the hook reads the whole payload, prints `comment-checker did not run — nothing checked this write.` and exits 1. When the checker runs but exits with any other code, the hook prints `comment-checker failed (exit <code>) — nothing checked this write.` and exits 1, where it used to pass that code through.

## 0.3.6

  - The Nix flake build no longer writes to `/homeless-shelter` on machines where Nix runs without a sandbox (the macOS default), so rebuilding the flake or re-entering its direnv shell after an update no longer fails with "home directory /homeless-shelter exists".
