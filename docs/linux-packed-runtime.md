# Linux x86-64: 単体バイナリ構築と梱包ガイド（Pure MoonBit `heme`）

## ランタイムの再ビルド（CMake / libnode / V8 不要）

リポジトリ直下で実行する。MoonBit、C/C++ コンパイラ（`cc` / `c++`、`native/packed` 展開器用）・binutils・`make`、X11 / EGL / GLESv2 / xkbcommon / Pango / Fontconfig / OpenSSL / zstd の開発ファイルが必要。`libnode` / V8 / QuickJS は不要（`host_ffi` は純粋 C11 POSIX のみ）。

```sh
bash scripts/bootstrap_workspace.sh --mode locked --lock "$PWD/integration.lock.json"
BUILD=$(mktemp -d)/runtime
bash scripts/build_linux_runtime.sh "$BUILD"
EMOON="$BUILD/moon/native/release/build/f4ah6o/emoon/cmd/emoon/emoon.exe"
ldd "$EMOON"
node scripts/audit_no_libnode.mjs --binary "$EMOON"
```

スクリプトは新規ディレクトリに MoonBit の成果物をビルドし、最小マニフェスト検証と `--self-test` を実行する。

## 実行環境

- X11 に接続可能なユーザーセッションが必要（CI 検証は Xvfb 上の software EGL/GLESv2 を使用）。
- ランタイム本体の動的リンクは標準的な Linux デスクトップ共有ライブラリ（glibc, X11, EGL/GLESv2, xkbcommon, Pango, Fontconfig, OpenSSL, zstd 等、`native/packed` 用 `libstdc++`）のみ。`libnode` / `libv8` / `libquickjs` はリンクしない。
- 再ビルド時は `ldd` と `node scripts/audit_no_libnode.mjs --binary "$EMOON"` で禁止依存ゼロを確認する。

## アプリ配布ルートの梱包

`resources/app/package.json` とアプリ本体・依存を含む配布ルート `DIST` を用意し、出力先 `OUT` は入力ツリー外に指定する。

```sh
make -C native/packed all
native/packed/build/emoon-pack --runtime "$EMOON" --dir "$DIST" --out "$OUT"
sha256sum "$OUT"
```

既定の zstd レベルは 19。試験では `--level 3` を追加して梱包時間を短縮できる。配布物のハッシュは完成後に計算する。内部の SHA-256 は破損検出用であり、配布元の署名ではない。

## 起動とキャッシュ

出力バイナリを直接実行する（CLI 引数はそのまま展開先アプリの `process.argv` へ渡される）。初回は `$XDG_CACHE_HOME/emoon/packed-v1`（未設定時は `$HOME/.cache/emoon/packed-v1`）に展開する。絶対パスで、展開後の全データを置ける容量と実行権限が必要。未梱包バイナリを `--app-dir` なしで起動した場合は内蔵 VFS（`/@emoon-vfs`）がマウントされる。

同じ配布物の展開はロックで直列化する。公開前にサイズ・ハッシュを照合し、同一ファイルシステム内でディレクトリ名を切り替える。再起動でも既存ツリーの所有者、権限、リンク、内容ハッシュと梱包データを確認するため、再展開しない場合にも読み取り時間がかかる。

## 最小アプリでの隔離回帰試験

Linux x86-64 で X11 / Xvfb、`xdotool`、`xwd` を利用できる環境で以下を実行する。

```sh
node tests/acceptance/heme_main_esm_and_single_binary.mjs --binary "$EMOON"
xvfb-run -a -s "-screen 0 1024x768x24 -nolisten tcp" \
  node tests/acceptance/e0_vertical_x11.mjs --binary "$EMOON" --runs 5
```

