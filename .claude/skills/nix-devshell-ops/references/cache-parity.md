# Cache parity: why a local build is never the cached one

A binary cache keys on the **derivation output path**, which is a hash of the derivation: builder, args, env, inputs. If any input differs by one byte — including a source tree's directory layout — the path differs, the cache has nothing to serve, and Nix builds locally without complaint.

## Symptom

```bash
nix eval --raw .#packages.x86_64-linux.default.outPath
# /nix/store/52gb2…-comment-checker-0.3.7      built locally

nix eval --raw "github:owner/repo/$(git rev-parse HEAD)#packages.x86_64-linux.default.outPath"
# /nix/store/i6c9yg…-comment-checker-0.3.7     what CI pushed

nix path-info --store https://cache.example /nix/store/i6c9yg…   # present
nix path-info --store https://cache.example /nix/store/52gb2…   # absent
```

## Locating the difference

```bash
nix derivation show <local-drv>  > /tmp/local.json
nix derivation show <remote-drv> > /tmp/remote.json
# compare bodies, not top-level keys (the key is the path itself)
jq -S 'to_entries[0].value' /tmp/local.json > /tmp/l
jq -S 'to_entries[0].value' /tmp/remote.json > /tmp/r
diff /tmp/l /tmp/r
```

Then diff the two `src` store paths named in `env`:

```bash
diff -rq /nix/store/<local-src> /nix/store/<remote-src>
```

## The usual cause: `export-ignore` plus a permissive filter

`.gitattributes` entries such as

```
/repos/ export-ignore
```

make GitHub archives (and Nix's git fetcher) omit that subtree. A local `lib.cleanSourceWith` filter that admits **every directory**

```nix
filter = path: type:
  (type == "directory") || …   # admits repos/, keeping it as an empty dir
```

keeps the directory in the local source, so the two trees differ by one empty directory and every downstream path diverges.

Fix: exclude it explicitly, and keep the `export-ignore` (consumers should not download the subtree):

```nix
filter = path: type:
  let rel = lib.removePrefix (toString ./. + "/") (toString path); in
  !(rel == "repos" || lib.hasPrefix "repos/" rel)
  && ((type == "directory") || …);
```

## Proving the fix without a merge

Evaluate `cleanSourceWith` directly against the remote source:

```bash
nix eval --impure --raw --expr '
  let lib = (builtins.getFlake "path:/abs/repo").inputs.nixpkgs.lib;
      src = /nix/store/<remote-flake-source>;
      filter = path: type: … ;   # candidate filter
  in (lib.cleanSourceWith { inherit src filter; }).outPath'
```

If that equals the `src` named in the remote derivation's `env`, the local flake will produce the remote path once the same filter is in `flake.nix`.

## Other causes worth checking

- Two different nixpkgs revisions (a `follows` that does not follow).
- `--impure` env vars that reach a derivation (`NIX_*`, `HOME`).
- A devShell package built from the working tree rather than a pinned source.
- A stale `flake.lock` on one side.

## After the fix

Adding `nixConfig` makes the cache reachable, but it cannot create a derivation the cache never built. Parity first, configuration second, and the next push to the default branch fills the new paths.
