# DevShell hygiene: what belongs in the shell, and what it costs

A devShell is a set of packages plus a hook. Every package in it must be realised before the shell opens, so each one is a claim on first-entry latency.

## What belongs

- Toolchains you run by hand: compiler, runtime, package manager, formatter, linter.
- One or two repo-specific CLIs a contributor needs on PATH.
- A short hook that sets paths or environment, guarded so it is a no-op when nothing changed.

## What to be suspicious of

**Your own built package.** Putting the project's built binary in `packages` means a cold store compiles the project to open a shell. That is fine when the binary is cached and painful when it is not — and it is the reason a source-filter change must be paired with a cache push. If the binary is only needed for one workflow, build it on demand rather than at shell entry.

**A second flake's package set.** Referencing `other-flake.packages.<system>.foo` from the devShell forces evaluation of that flake's own nixpkgs. It is legitimate when the tool is genuinely shared, but it costs seconds per cache miss; check whether the same tool exists in your own nixpkgs before taking the dependency.

**An overlay applied by re-importing nixpkgs.**

```nix
packagesFor = system: import nixpkgs { inherit system; overlays = [ overlay ]; };
```

This discards the flake input's eval cache. Prefer:

```nix
packagesFor = system: nixpkgs.legacyPackages.${system}.extend overlay;
```

`legacyPackages` is the input's own package set and is cached by the input's fingerprint; `.extend` applies the overlay without re-instantiating the whole set.

**Pins that drift from the lockfile.** A flake constant guarding a cache shortcut (a grammar bundle, a schema, a generated asset) stops matching the lockfile version and the shortcut silently disabled itself. Compare the constant with `Cargo.lock`/`package.json` on every dependency bump; a warning printed on entry is the symptom.

```bash
awk '$0 == "name = \"tree-sitter-language-pack\"" { getline; print }' Cargo.lock
```

When bumping such a pin, re-prefetch its hash rather than copying one:

```bash
nix store prefetch-file --json --hash-type sha256 <url>
nix hash convert --from sri --to base16 "sha256-…"
```

## Hooks

A hook runs on every entry, so anything it does is part of the latency floor. Guard side effects on a cheap file test, and keep the extraction/creation path idempotent. A hook that unzips a bundle on every entry is a bug even if it is only a second.

Keep `unset` lines for variables the builder leaks into the shell (`LD_FOR_BUILD`, `PROJECT_ROOT`) — they are cheap and prevent wrong-toolchain bugs.

## When to prefer direnv

`nix develop` is the portable entry point; a `use flake` direnv setup caches the environment keyed on `flake.lock` and is faster on `cd`. Neither replaces the other: fix the flake first, because direnv inherits every evaluation cost.
