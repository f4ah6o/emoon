{
  description = "emoon — single-binary Electron-compatible runtime (f4ah6o/heme + Crater + gpui.mbt)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs = { self, nixpkgs, flake-utils }:
    flake-utils.lib.eachSystem [ "x86_64-linux" "aarch64-linux" "aarch64-darwin" "x86_64-darwin" ] (system:
      let
        pkgs = import nixpkgs { inherit system; };
        isLinux = pkgs.stdenv.isLinux;

        linuxGuiDeps = pkgs.lib.optionals isLinux [
          pkgs.wayland
          pkgs.libxkbcommon
          pkgs.xorg.libX11
          pkgs.xorg.libxcb
          pkgs.xorg.xorgserver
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
        devShells.default = pkgs.mkShell {
          name = "emoon-dev";

          packages = [
            # Native C11 / packed binary toolchain
            pkgs.pkg-config
            pkgs.python3
            pkgs.binutils
            pkgs.lld
            pkgs.zstd
            pkgs.openssl

            # Acceptance tests and workspace bootstrap scripts
            pkgs.nodejs_22
            pkgs.pnpm
            pkgs.jq
            pkgs.git
            pkgs.curl
          ] ++ linuxGuiDeps;

          shellHook = ''
            export PATH="$HOME/.moon/bin:$PATH"
            echo "emoon devShell ready (target=${system}, engine=f4ah6o/heme)"
            if ! command -v moon >/dev/null 2>&1; then
              echo "Note: install MoonBit CLI (0.1.20261207) via https://cli.moonbitlang.com/install/unix.sh"
            fi
          '';
        };
      }
    );
}
