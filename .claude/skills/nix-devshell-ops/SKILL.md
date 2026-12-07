---
name: nix-devshell-ops
description: "Diagnose and fix slow `nix develop` startup and binary-cache misses in flake repos. Use when a devShell costs seconds per entry, a shared cache never substitutes, or flake pins drift from lockfiles. Triggers on: 'nix develop slow', 'cache miss', 'devShell takes forever'. Do not use for writing Nix packages or general CI debugging."
---

# nix-devshell-ops

Entering a dev shell should cost a few hundred milliseconds. When it costs seconds, the cost is almost never the shell itself: it is flake evaluation repeated on every edit, or a store realisation that should have come from a binary cache. Attribute the cost before changing anything, and never accept "it feels faster" as evidence.

## When to Activate

```yaml
- id: A1
  title: Activate on devShell latency or cache symptoms
  do: activate when `nix develop` is slow, a shared cache never substitutes, a devShell depends on a locally built package, or a flake pin drifts from the lockfile
  dont: treat a slow build as a slow shell; `cargo build` time is not `nix develop` time
  check: the user names `nix develop`, a substituter, or a devShell, and the repo has a flake.nix
- id: A2
  title: Boundary - not for authoring packages or generic CI failures
  do: for writing or debugging a derivation, or for a red workflow unrelated to Nix, use the repo's own build and CI skills instead
  dont: apply this skill's measurement workflow to a failing compilation
  check: the complaint is about time-to-shell or substitution, not about the build output
```

## Decision Tree

```yaml
- id: D1
  title: Pick the workflow from what reproduces the symptom
  do: if the first entry is slow but later ones are fast, work through W; if every entry is slow, C; if the cache exists but nothing is ever substituted, B; if the shell warns about a version, P
  dont: start editing flake.nix before A's numbers exist
  check: you can state the measured seconds for clean and dirty entry before any change
```

## Workflow A: attribute the cost (W)

```yaml
- id: W1
  title: Measure clean and dirty entry separately
  do: run `nix develop -c true` five or more times on a clean tree, then again after appending a line to a tracked file; take medians, not the first sample
  dont: quote one run; a loaded host triples timings (check /proc/loadavg against nproc)
  harm: a clean-tree number hides the cost that appears on every edit, which is the normal working state
  check: two medians exist, and the dirty median is the one you optimize
- id: W2
  title: Isolate evaluation from realisation
  do: time `nix eval --raw .#devShells.<system>.default.drvPath`, and repeat with `--no-eval-cache`; when both are close to the dirty median, evaluation is the cost
  dont: guess that nixpkgs is slow; the flag pair proves it
  check: eval seconds ≈ (dirty median − clean median)
- id: W3
  title: Separate substitution from local build
  do: take the outPath and run `nix path-info --store <cache-url> <outPath>`; "present" means a fresh store will substitute, "absent" means it will compile
  dont: assume a configured substituter is being used; a path that was built locally is present in the local store regardless
  check: the same outPath answers present on the cache and absent locally, or both present
- id: W4
  title: Report each number before proposing a fix
  do: state clean median, dirty median, eval seconds, and cache membership in one line each
  dont: describe a fix without saying which of the four it moves
  check: every proposed change names the number it is expected to move
```

```bash
# median of 7 dirty-tree entries; append a unique line each run so the flake fingerprint changes
nix develop -c true
nix eval --raw .#devShells.x86_64-linux.default.drvPath
nix eval --no-eval-cache --raw .#devShells.x86_64-linux.default.drvPath
nix path-info --store https://cache.example "/nix/store/…-comment-checker-0.0.0"
```

## Workflow B: make the cache hit (B)

```yaml
- id: B1
  title: Compare the local derivation with the cached CI one
  do: evaluate the outPath locally and from the pinned remote ref of the same commit; equal paths mean the cache can serve you, different paths mean it never will
  dont: conclude "the cache is down" from one `nix build` that compiled
  check: both commands print the same `/nix/store/...`
- id: B2
  title: Find the differing input when paths diverge
  do: run `nix derivation show` on both, compare the bodies, then `diff -rq` the two `src` trees named in their `env`
  dont: compare only the `env` keys; the difference is usually a source path inside `inputSrcs`
  check: the diff names one concrete file or directory
- id: B3
  title: Suspect export-ignore when only CI lacks a directory
  do: when the local source has a directory the remote one lacks, check `.gitattributes` for `export-ignore`; archives drop it, while a local `cleanSourceWith` filter that admits every directory keeps it as an empty directory
  dont: assume an empty directory is harmless; it changes the source hash and therefore every downstream derivation
  check: removing that path from the filter makes the two `src` outputs identical
- id: B4
  title: Re-check parity, then declare the cache
  do: after the filter change, re-evaluate both outPaths, then add the fleet `nixConfig` block so machines without system config can substitute
  dont: add `nixConfig` and stop; it cannot help a derivation the cache never built
  check: parity holds, and `nixConfig` names the same substituter and key the push workflow uses
```

```nix
filter = path: type:
  let rel = lib.removePrefix (toString ./. + "/") (toString path); in
  !(rel == "repos" || lib.hasPrefix "repos/" rel)
  && ((type == "directory")
      || (builtins.elem (baseNameOf path) [ "Cargo.toml" "Cargo.lock" ])
      || (builtins.match ".*/.cargo/.*" path != null)
      || (builtins.match ".*/crates/.*" path != null));
```

## Workflow C: cut evaluation cost (C)

```yaml
- id: C1
  title: Read the flake input's cached package set
  do: replace `import nixpkgs { overlays = [ overlay ]; }` with `nixpkgs.legacyPackages.${system}.extend overlay` so the input's eval cache survives a dirty-tree fingerprint
  dont: keep `import nixpkgs { … }` for an overlay alone; it re-instantiates the whole set on every miss
  check: `nix eval` of the devShell drops by seconds while the derivation inputs stay the same
- id: C2
  title: Drop heavy flake-input references from the devShell
  do: when a devShell pulls a package set from another flake input, check whether that input's own nixpkgs is being evaluated; move the reference behind a lazy attribute if it is only needed by a workflow
  dont: reference a second flake's `packages.<system>` from the shell just because it is convenient
  check: the devShell evaluates without forcing the other flake's package set
- id: C3
  title: Keep your own built package out of the shell when you can
  do: a devShell that puts your just-built binary on PATH forces a full build (or a substitution) on a cold store; prefer a wrapper that builds on demand, or accept the cost knowingly
  dont: assume a locally built package is cheap for a fresh checkout
  check: the first entry on an empty cache is explained by the package you put in the shell
```

## Workflow D: align pins (P)

```yaml
- id: P1
  title: Detect pin drift against the lockfile
  do: compare the flake's version constant with `Cargo.lock` (or `package.json`); a shellHook that guards on the pin silently disables its cache when they differ
  dont: leave a mismatch that prints a warning on every entry
  check: the version in flake.nix equals the one in the lockfile
- id: P2
  title: Re-prefetch the hash when bumping a pin
  do: run `nix store prefetch-file --json --hash-type sha256 <url>`, then convert the SRI digest to the format the flake uses with `nix hash convert`
  dont: copy a hash from another release
  check: `nix build` of the pinned fetchurl succeeds without a hash mismatch
```

## Gotchas

```yaml
- id: G1
  title: Empty directories still change the hash
  do: exclude export-ignored subtrees from `cleanSourceWith` filters explicitly
  dont: rely on the directory being empty to be ignored
  harm: every local derivation differs from the cache forever, silently
  check: `diff -rq <local-src> <ci-src>` reports no differences
- id: G2
  title: Measure with the command the user runs
  do: benchmark `nix develop` in the working tree, not `builtins.getFlake "<path>"`; the latter copies ignored files and gives a different source and timing
  dont: compare a `getFlake` number with a `nix develop` number
  check: the measurement command is the one the user complains about
- id: G3
  title: A dirty tree is the normal case
  do: draw conclusions from the dirty-tree median
  dont: optimize only the clean-tree path; developers edit files
  check: the dirty median is quoted in the result
- id: G4
  title: Host load dominates short measurements
  do: check `/proc/loadavg` against `nproc` and use medians over at least five runs
  dont: treat a 3x outlier as a regression
  check: the load average is recorded beside the numbers
- id: G5
  title: A configured substituter is not a used substituter
  do: prove membership with `nix path-info --store <cache> <path>`
  dont: infer a cache hit from the absence of build output
  check: the exact outPath answers on the cache store
```

## Verification

```yaml
- id: V1
  title: Cache parity
  do: local and pinned-ref outPaths are equal, and the cache answers present for that path
  dont: accept "it built" as "it substitutes"
  harm: the next fresh checkout pays the full build again
  check: two identical store paths plus a present answer from the cache store
- id: V2
  title: Speed
  do: re-run A's harness and report the dirty and clean medians beside the baseline
  dont: report a single run
  check: dirty median meets the target and clean median did not regress
- id: V3
  title: Shell contents unchanged
  do: assert every tool the shell documented is still on PATH after the change
  dont: win the timing metric by removing packages from the shell
  check: each expected binary resolves inside `nix develop -c bash -c 'command -v <tool>'`
- id: V4
  title: The build still works
  do: build the package and run the repo's gate after touching the filter or a pin
  dont: assume a source-filter change is inert
  check: the package builds and the repo's verify command exits 0
```

## References (load on demand)

| Reference | When to load (intent) |
|-----------|--------------|
| `references/cost-attribution.md` | When you need the exact probes and what each one isolates before quoting a number. |
| `references/cache-parity.md` | When local and CI store paths differ and you need the mechanism behind export-ignore, source filters and empty directories. |
| `references/devshell-hygiene.md` | When deciding what belongs in a devShell, or why a shell pulls in a second flake's package set. |

## Critical Rules at Document End

```yaml
- id: END1
  title: Parity before configuration
  do: prove local and CI derivations are the same store path before adding cache configuration
  dont: add a substituter and expect a different derivation to appear in it
  harm: the cache stays permanently unused and the cost silently returns
  check: the two outPaths are identical
- id: END2
  title: Never quote one run
  do: measure at least five runs on a loaded host and use the median
  dont: report the fastest or the first sample
  harm: a wrong number drives a wrong fix
  check: a sample list with a median is present
```
