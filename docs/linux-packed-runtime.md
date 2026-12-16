# Linux x86-64: ディレクトリ配布の単体化

## ランタイムの再ビルド（CMake 不要）

リポジトリ直下で実行する。MoonBit、Cargo、GNU C/C++20・binutils・make、X11、OpenSSL、zstd の開発ファイルと静的 zstd が必要。ヘッダーと静的ライブラリ一式を含む既存の `third_party/libnode-v24.22.3-linux-x64` を使う（別の配置なら `EMOON_LIBNODE_DIR`）。Rust と梱包ツールは既定のビルド先を共有するため並行ビルドは避ける。

```sh
BUILD=$(mktemp -d)/runtime
bash scripts/build_linux_runtime.sh "$BUILD"
EMOON="$BUILD/moon/native/release/build/cmd/emoon/emoon.exe"
ldd "$EMOON"
```

スクリプトは新規ディレクトリに shim と MoonBit の成果物を作り、静的リンク後に最小マニフェストの自己試験を実行する。Cargo の依存取得済み環境では `CARGO_NET_OFFLINE=true` を指定できる。

## 実行環境

- X11 に接続可能なユーザーセッションが必要。検証は Xephyr と xfwm4 で行う。既定の Rust X11 描画経路を使用し、専用 GPU の存在は前提にしない。real-gpui 構成での実窓動作を意味しない。
- 試験ランタイムの ELF が要求する最大シンボル版は GLIBC_2.38、GLIBCXX_3.4.32、CXXABI_1.3.11。動的ローダー、libc、libm、libgcc_s、libstdc++、libX11 が必要。この環境では間接依存に libxcb、libXau、libXdmcp、libbsd、libmd がある。
- これはランタイム本体の検査であり、アプリが動的にロードするアドオンや外部補助ツールの依存までは保証しない。再ビルド時は `ldd` と `readelf -V` で確認する。

## DSH Desktop 0.3.0-rc.2 の配布ルートを作る

ビルド用に依存関係を用意した DSH の作業コピーを `DSH` に指定する。検証したソースは `a686108f3112a8d6156d2bfc9f24d56c4c7793ac`。以下は emoon ルートで実行する。`DIST` は既存の親ディレクトリ内の未作成の絶対パス、`ASAR` は信頼できる `@electron/asar` の JS エントリーの絶対パスとする。検証時は 3.4.1 の `lib/asar.js` を使用した。これらのビルド用ツールを実行先に別途コピーする必要はない。

```sh
set -eu
(cd "$DSH" && DSH_CLIENT_COMMIT_HASH=a686108f3112a8d6156d2bfc9f24d56c4c7793ac pnpm --dir apps/desktop run package:linux:x64:local -- --dir)
LINUX="$DSH/apps/desktop/.desktop-build/targets/linux-x64/unsigned-artifacts/linux-unpacked"
node tests/acceptance/stage_electron_dist.mjs "$ASAR"
node scripts/stage_electron_dist.mjs --dir "$LINUX" --out "$DIST" --asar "$ASAR"
sha256sum "$DIST/resources/app/lib/main.js"
```

復元処理は Electron 本体と元の `resources/app.asar` を除き、`resources/app` にアプリを展開する。`app.asar.unpacked`、同梱ランタイム、補助バイナリ、ライセンスは残す。外部の Node を使わないことと、ベンダーの同梱物に Node が含まれないことは別である。検証時の Main の SHA-256 は `e82fe64425f60a1450b6cb69c2f62b79e54fdc1815350e53c4378d515187ab80`。梱包入力は 32,770 ファイル、1,423,555,810 バイトで、展開先にはファイルシステムの管理領域も必要になる。

## 梱包

信頼できるビルド元から用意した配布ルートに `resources/app/package.json` とアプリの依存、必要な runtime、ネイティブモジュール、ライセンスを含める。出力先は入力ツリー外にする。既存のテキスト用パッカーとは別のコマンドである。

```sh
make -C native/packed all
native/packed/build/emoon-pack --runtime "$EMOON" --dir "$DIST" --out "$OUT"
sha256sum "$OUT"
```

既定の zstd レベルは 19。試験では `--level 3` を追加して梱包時間を短縮できる。配布物のハッシュは完成後に計算する。内部の SHA-256 は破損検出用であり、配布元の署名ではない。

## 起動とキャッシュ

出力を引数なしで直接実行する。初回は `$XDG_CACHE_HOME/emoon/packed-v1`（未設定時は `$HOME/.cache/emoon/packed-v1`）に展開する。絶対パスで、展開後の全データを置ける容量と実行権限が必要。旧版や中断した一時展開がある場合は余分な空き容量を用意する。

同じ配布物の展開はロックで直列化する。公開前にサイズ・ハッシュを照合し、同一ファイルシステム内でディレクトリ名を切り替える。再起動でも既存ツリーの所有者、権限、リンク、内容ハッシュと梱包データを確認するため、再展開しない場合にも読み取り時間がかかる。

## 最小アプリでの隔離回帰試験

Linux x86-64 で Landlock、Python 3、X11、xdotool、xwd を利用できる試験機を使う。`DISPLAY` と `XAUTHORITY` は専用の X セッションを指すこと。

```sh
node tests/acceptance/app_dir_minimal.mjs "$EMOON" --keys --wm-close --packed --landlock
```

試験ドライバーには Node が必要だが、対象プロセスには `PATH=/no-node` を渡し、引数なしの単体ファイルへ直接 exec する。実行前に checkout 内のソースと `/usr/bin/env`、存在する場合は `/usr/bin/node` の読み取り拒否を確認する。これはファイル読み取り・実行の制限であり、ディレクトリ列挙、通信、書き込みの完全隔離ではない。
