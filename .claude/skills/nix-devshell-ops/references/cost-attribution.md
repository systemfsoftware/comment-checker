# Cost attribution: what each probe separates

Four costs hide behind "`nix develop` is slow". Each probe below isolates one; quote the probe, not the vibe.

## 1. Entry cost, clean vs dirty

```bash
# median of N entries on a clean tree
for i in $(seq 1 7); do /usr/bin/time -f %e nix develop -c true; done

# then dirty: append a unique line to a tracked file before each run
printf '\n<!-- probe %s -->\n' "$i" >> README.md
nix develop -c true
git checkout -- README.md
```

Why dirty matters: a flake's source fingerprint changes when tracked content changes, so the eval cache misses on **every edit** — the state a developer is in all day. A clean-tree number measures a state nobody works in.

No `/usr/bin/time`? Use `date +%s%N` deltas. On a loaded host, record `/proc/loadavg` and `nproc` beside the samples.

## 2. Evaluation vs realisation

```bash
nix eval --raw .#devShells.x86_64-linux.default.drvPath     # eval, cache allowed
nix eval --no-eval-cache --raw .#devShells.x86_64-linux.default.drvPath  # eval, forced
nix print-dev-env > /dev/null                                # env build, no shell
```

- Both eval numbers near the dirty median → the cost is evaluation.
- `print-dev-env` near the dirty median while eval is cheaper → the cost is realising the environment.

Evaluation cost usually comes from importing nixpkgs (`import nixpkgs { overlays = … }`) on every miss. Realisation cost comes from store paths that are not substituted.

## 3. Substitution vs local build

```bash
out=$(nix eval --raw .#packages.x86_64-linux.default.outPath)
nix path-info --store https://cache.example "$out"   # present = substitutable
nix path-info "$out"                                  # present = already built here
```

A path built locally answers present locally even when the cache has never seen it. Only the cache-store query tells you whether a *fresh* machine would substitute.

Cross-check the push workflow: it normally builds `packages.<system>.*` and the devShell's `inputDerivation` on master. If those paths exist in the cache but yours do not, the source differs — go to `references/cache-parity.md`.

## 4. Shell hook

```bash
nix develop -c bash -c 'echo PROJECT_ROOT=$PROJECT_ROOT'
```

A shellHook that extracts or downloads something on entry shows here. It is usually small, but a hook that re-downloads a bundle on every entry (because its version guard fails) costs the same every time and belongs in the pin check.

## Reporting

One line per number, then one line per proposed change naming the number it should move:

```
clean 0.40s | dirty 3.47s | eval 3.15s | cache: absent
→ legacyPackages.extend      moves eval
→ filter excludes repos/     moves dirty parity + cache membership
```
