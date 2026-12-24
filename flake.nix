{
  description = "comment-checker dev shell: Rust + JS toolchain, no ad-hoc installs";

  nixConfig = {
    extra-substituters = "https://nix.systemfsoftware.com";
    extra-trusted-public-keys = "nix-cache-1:wXA8I4DayNW9q6enUyQA/P/nT38pGSTLt374t3gsn7M=";
    fallback = true;
  };

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # The shared release toolchain. Its own nixpkgs stays its own: the apps it
    # builds assert the pnpm version its lockfile was resolved with.
    pnpm-release-management = {
      url = "github:systemfsoftware/pnpm-release-management";
      inputs.comment-checker.follows = "";
    };
    tool-sandbox = {
      url = "github:systemfsoftware/tool-sandbox";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, rust-overlay, pnpm-release-management, tool-sandbox }:
    let
      lib = nixpkgs.lib;
      systems = [ "x86_64-linux" "aarch64-linux" "aarch64-darwin" ];
      linuxSystems = [ "x86_64-linux" "aarch64-linux" ];
      packagesFor = system: nixpkgs.legacyPackages.${system}.extend (import rust-overlay);
      forEachSystem = f: lib.genAttrs systems (system: f (packagesFor system));
      version = "0.3.8";
      # tree-sitter-language-pack's build.rs downloads a parser-sources
      # tarball at compile time; the nix sandbox has no network, so the
      # bundle rides in as a hash-pinned fetchurl (like Cargo.lock —
      # drift fails the build loudly). Keep tslpVersion equal to the
      # tree-sitter-language-pack version in Cargo.lock, and tslpSha256
      # equal to this tarball's real hash. TSLP_SOURCE_BUNDLE_URL also
      # accepts file://, which is how the sandboxed build reads it.
      tslpVersion = "1.21.0";
      tslpSha256 = "dd34a501dd698c41447d41948f0c3c1132089ecffe0eb60dd5974853b4cfd0bf";
      tslpParserSources = pkgs: pkgs.fetchurl {
        url = "https://github.com/xberg-io/tree-sitter-language-pack/releases/download/v${tslpVersion}/parser-sources-${tslpVersion}.tar.zst";
        sha256 = tslpSha256;
      };
      # Source build: no fetchurl of the released *binary*, so no binary hash
      # to go stale (that fixed-output caching was the #81 failure).
      #
      # The toolchain pin is the repo's own: rust-toolchain.toml, from rust-overlay.
      mkCommentChecker = pkgs:
        let
          toolchain = pkgs.rust-bin.fromRustupToolchainFile ./rust-toolchain.toml;
          rustPlatform = pkgs.makeRustPlatform { cargo = toolchain; rustc = toolchain; };
          # build.rs (as of 1.20.0) refuses a bundle without a `<url>.sha256`
          # sidecar beside it; write one from the same pinned digest.
          tslpBundle = pkgs.runCommand "tslp-parser-sources-${tslpVersion}" { } ''
            mkdir $out
            ln -s ${tslpParserSources pkgs} $out/parser-sources.tar.zst
            echo ${tslpSha256} > $out/parser-sources.tar.zst.sha256
          '';
        in rustPlatform.buildRustPackage {
          pname = "comment-checker";
          inherit version;
          src = lib.cleanSourceWith {
            src = ./.;
            filter = path: type:
              let rel = lib.removePrefix (toString ./. + "/") (toString path); in
              !(rel == "repos" || lib.hasPrefix "repos/" rel)
              && ((type == "directory") ||
                (builtins.elem (baseNameOf path) [ "Cargo.toml" "Cargo.lock" ]) ||
                (builtins.match ".*/.cargo/.*" path != null) ||
                (builtins.match ".*/crates/.*" path != null));
          };
          cargoLock.lockFile = ./Cargo.lock;
          nativeBuildInputs = [ pkgs.pkg-config ];
          buildInputs = [ pkgs.zstd ];
          # The repo's quality gates (cargo test, mutation) run in CI, not in
          # this derivation; doCheck defaults to true in buildRustPackage and
          # would run the whole suite inside the nix sandbox.
          doCheck = false;
          TSLP_SOURCE_BUNDLE_URL = "file://${tslpBundle}/parser-sources.tar.zst";
          # cargo defaults CARGO_HOME to $HOME/.cargo. Without a sandbox
          # nix's HOME=/homeless-shelter is the real host path,
          # so the build would create it and every later rebuild would fail
          # nix's purity check. Keep cargo's home inside the build directory.
          preBuild = ''
            export HOME="$TMPDIR/home"
          '';
          meta = with lib; {
            description = "Claude Code PostToolUse hook that flags unnecessary comments";
            homepage = "https://github.com/systemfsoftware/comment-checker";
            license = licenses.asl20;
            platforms = platforms.unix;
            mainProgram = "comment-checker";
          };
        };

      sandbox = { name = "comment-checker"; cwdAccess = "ro"; };
      wrap = pkgs: args: tool-sandbox.lib.wrapSandboxed pkgs (sandbox // args);

      # The probe that proves the sandbox, run once unwrapped and once through
      # tool-sandbox by scripts/sandbox-conformance.sh.
      probe = pkgs: pkgs.writeShellScriptBin "sandbox-probe" (builtins.readFile ./nix/sandbox-probe.sh);
    in
    {
      # workspace-tarballs (plus one attribute per public pnpm member) is what
      # the shared release workflow packs and tags; the pnpm it builds with must
      # equal package.json's packageManager pin. The npm packaging is a Linux CI
      # concern, so it is exported only there.
      packages = forEachSystem (pkgs:
        let
          unwrapped = mkCommentChecker pkgs;
          sandboxed = wrap pkgs { binary = "${unwrapped}/bin/comment-checker"; };
          own = {
            comment-checker = sandboxed;
            comment-checker-unwrapped = unwrapped;
            default = sandboxed;
          };
        in
        own // lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux (
          let
            workspace = pnpm-release-management.lib.mkPnpmWorkspacePackages {
              inherit pkgs;
              src = self;
              pname = "comment-checker";
              members = [ "@systemfsoftware/claude-code-comment-checker" ];
              pnpm = pkgs.pnpm_12;
            };
          in
          workspace));

      checks = forEachSystem (pkgs:
        let
          raw = probe pkgs;
        in
        {
          sandbox-probe-raw = raw;
          sandbox-probe = wrap pkgs { name = "sandbox-probe"; binary = "${raw}/bin/sandbox-probe"; };
        } // lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux (tool-sandbox.lib.mkSandboxChecks pkgs sandbox));

      devShells = lib.genAttrs linuxSystems (system:
        let
          pkgs = packagesFor system;
        in
        {
          default = pkgs.mkShell {
            packages = [
              (pkgs.rust-bin.fromRustupToolchainFile ./rust-toolchain.toml)
              pkgs.cargo-mutants
              pkgs.gcc
              pkgs.nodejs
              pkgs.pnpm_12
              pkgs.zstd
              pkgs.actionlint
              (wrap pkgs { binary = "${mkCommentChecker pkgs}/bin/comment-checker"; })
              # github-release-management, version-management, changeset-management:
              # the shared release workflow runs them through `nix develop`.
              pnpm-release-management.packages.${pkgs.stdenv.hostPlatform.system}.release-tools
            ];
            # stdenv exports LD_FOR_BUILD, and Deno refuses to spawn under a
            # scoped --allow-run while any LD_*/DYLD_* var is set, which breaks
            # every scripts/tools/*.ts that shells out (tar, …).
            #
            # tree-sitter-language-pack 1.20.0's build.rs never finds its own
            # OUT_DIR cache when TSLP_LANGUAGES is set, so it re-downloads and
            # re-extracts the bundle on every run, which marks it dirty again:
            # every cargo command recompiles all grammars. A pre-extracted
            # bundle at PROJECT_ROOT short-circuits that. Export it only when
            # Cargo.lock names the pinned version: a stale PROJECT_ROOT would
            # compile another release's grammar sources without complaint.
            shellHook = ''
              unset LD_FOR_BUILD
              unset PROJECT_ROOT
              tslp_locked=$(awk '$0 == "name = \"tree-sitter-language-pack\"" { getline; gsub(/version = |"/, ""); print; exit }' Cargo.lock 2>/dev/null)
              if [ "$tslp_locked" = "${tslpVersion}" ]; then
                tslp_root="''${XDG_CACHE_HOME:-$HOME/.cache}/comment-checker/tslp-${tslpVersion}"
                if [ ! -f "$tslp_root/parsers/python/src/parser.c" ]; then
                  rm -rf "$tslp_root.tmp" && mkdir -p "$tslp_root.tmp" \
                    && tar --zstd -xf ${tslpParserSources pkgs} -C "$tslp_root.tmp" \
                    && rm -rf "$tslp_root" && mv "$tslp_root.tmp" "$tslp_root"
                fi
                [ -f "$tslp_root/parsers/python/src/parser.c" ] && export PROJECT_ROOT="$tslp_root"
              else
                echo "comment-checker devShell: Cargo.lock has tree-sitter-language-pack ''${tslp_locked:-?}, flake.nix pins ${tslpVersion}; grammar builds fall back to per-build downloads" >&2
              fi
            '';
          };
        });
    };
}
