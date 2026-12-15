{
  description = "emoon — single-binary Electron-compatible runtime (libnode + Crater + Rust GPUI) for unmodified DeepSeek Harness Desktop";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs = { self, nixpkgs, flake-utils }:
    flake-utils.lib.eachSystem [ "x86_64-linux" "aarch64-linux" "aarch64-darwin" "x86_64-darwin" ] (system:
      let
        pkgs = import nixpkgs { inherit system; };
        isLinux = pkgs.stdenv.isLinux;

        nodeVersion = "24.22.3";

        # Reproducible static libnode derivation pinned to Electron 44.11.5's exact Node.js version.
        # Built once and reusable from /nix/store or a binary cache (Cachix / GitHub Actions).
        libnodeStatic = pkgs.stdenv.mkDerivation {
          pname = "emoon-libnode-static";
          version = nodeVersion;

          src = pkgs.fetchurl {
            url = "https://nodejs.org/dist/v${nodeVersion}/node-v${nodeVersion}.tar.xz";
            hash = "sha256-SMo6qKmwITM1aSLvT8gCAOAFmMgKTvRG98OaRZIiWT0=";
          };

          nativeBuildInputs = [
            pkgs.python3
            pkgs.pkg-config
            pkgs.gnumake
            pkgs.ninja
          ];

          dontUseCmakeConfigure = true;

          configurePhase = ''
            runHook preConfigure
            python3 ./configure \
              --enable-static \
              --without-npm \
              --without-corepack \
              --without-node-snapshot \
              --with-intl=small-icu
            runHook postConfigure
          '';

          buildPhase = ''
            runHook preBuild
            make -j"$NIX_BUILD_CORES"
            runHook postBuild
          '';

          installPhase = ''
            runHook preInstall
            mkdir -p "$out/lib" "$out/include/node"
            find out/Release/obj.target -name '*.a' -exec cp -f {} "$out/lib/" \;
            cp -f out/Release/libnode.a "$out/lib/" 2>/dev/null || true
            cp -f src/node.h src/node_version.h src/node_api.h src/node_api_types.h \
                  src/js_native_api.h src/js_native_api_types.h "$out/include/node/"
            cp -rf deps/v8/include/* "$out/include/node/"
            cp -rf deps/uv/include/* "$out/include/node/"
            runHook postInstall
          '';

          meta = with pkgs.lib; {
            description = "Static libnode v${nodeVersion} archive matching Electron 44.11.5 for emoon";
            homepage = "https://nodejs.org/";
            license = licenses.mit;
            platforms = platforms.unix;
          };
        };

        linuxGuiDeps = pkgs.lib.optionals isLinux [
          pkgs.wayland
          pkgs.libxkbcommon
          pkgs.xorg.libX11
          pkgs.xorg.libxcb
          pkgs.vulkan-loader
          pkgs.vulkan-headers
          pkgs.fontconfig
          pkgs.freetype
          pkgs.pango
          pkgs.cairo
          pkgs.glib
          pkgs.libGL
        ];
      in
      {
        packages = {
          libnode-static = libnodeStatic;
        };

        devShells.default = pkgs.mkShell {
          name = "emoon-v0.2-dev";

          packages = [
            # C/C++ libnode_shim toolchain
            pkgs.cmake
            pkgs.ninja
            pkgs.pkg-config
            pkgs.python3
            pkgs.binutils
            pkgs.lld

            # Rust gpui_ffi toolchain
            pkgs.rustc
            pkgs.cargo
            pkgs.rustfmt
            pkgs.clippy

            # Upstream DeepSeek Harness baseline build & acceptance scripts
            pkgs.nodejs_22
            pkgs.pnpm
            pkgs.jq
            pkgs.git
            pkgs.curl
          ] ++ linuxGuiDeps;

          shellHook = ''
            export PATH="$HOME/.moon/bin:$PATH"
            export EMOON_NODE_VERSION="${nodeVersion}"
            echo "emoon v0.2 devShell ready (target=${system}, pinned Node=${nodeVersion})"
            if ! command -v moon >/dev/null 2>&1; then
              echo "Note: install MoonBit CLI (0.1.20261207) via https://cli.moonbitlang.com/install/unix.sh"
            fi
          '';
        };
      }
    );
}
