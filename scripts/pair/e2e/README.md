# 上流 Electron E2E テストの比較

アプリ自身の Playwright Test を使い、同じテストファイル・ヘルパー・操作・期待値を両側で実行します。MarkText では検索、入力、選択、保存、再読込などを選んでいます。複数窓のサンプルでは全件を選びます。全件の母数を維持し、未選択のテストもレポートに残します。

## 対応範囲

- 参照側はアプリがインストールした Playwright の Electron ランチャーと CDP を使います。比較側はテストワーカーだけで `_electron.launch` を差し替えます。元の spec、fixture、expect、アプリの main、preload、renderer は書き換えません。
- 選択・照合では、インストール済み Playwright の InjectedScript をハッシュ検証して使います。locator、role、text、ラベル、属性、表示待ち、入力、選択、キー、評価、矩形、複数窓、スクリーンショット、終了を部分的に実装しています。新しい Playwright 版はバンドル構造と動作の確認を経て追加します。
- emoon は `--app-dir DIR --test-driver ABSOLUTE_CJS -- APP_ARGS` で起動します。親子間のファイル記述子 3 にテスト要求と応答を流します。Web サーバーや外部デバッグポートは開きません。クリックとキー入力には X11、文字列の一括挿入には既存の IME commit 経路を使います。OS 窓の識別には論理窓 ID の X11 プロパティを使います。
- メインプロセス評価と renderer 評価は信頼したテスト用です。テストコードにはアプリと同じ権限があります。配布用起動ではテストドライバーを有効にできません。信頼できるローカルのチェックアウト、バイナリ、ドライバー、fixture、`--setup` のみで実行してください。
- 使い捨ての Xvfb とプロファイルを作ります。これはネットワークやファイルを隔離するサンドボックスではありません。オフライン比較では依存取得後に外向き通信を遮断し、ループバック、X11、合成データだけを使えるテスト環境を用意します。個人のプロファイルや認証情報は渡さないでください。画像は共有前に実物を確認してください。
- 比較側の DOM は Chromium と同一ではありません。支援技術向けの完全なアクセシビリティツリー、任意の JSHandle、ネイティブダイアログ、複雑な選択やドラッグ、別プロセスのフレームには制約があります。未対応の操作を無視したり、待ち時間や期待値を変更したりしないでください。

## Linux x86_64 の準備

[親ディレクトリの手順](../README.md)で `npm ci` と実 libnode 版の最適化ビルドを済ませます。追加で XCB の開発ヘッダーとライブラリ、`xprop`、`xwininfo` が必要です。Debian 系では `libxcb1-dev x11-utils` を追加します。Node.js 24、`git`、UTF-8 ロケール、Noto CJK と DejaVu、Xvfb、xauth、xwd、xdotool を使います。結果ディレクトリは毎回新しく作ります。

```sh
# emoon のルートで実行
REPO="$PWD"
PAIR="$REPO/scripts/pair"
BIN="$REPO/_build/native/release/build/cmd/emoon/emoon.exe"
WORK="$(mktemp -d)"
export REPO PAIR BIN WORK
cd "$PAIR"
npm ci
npm test
```

fixture JSON にリポジトリ、commit、tree、ロックファイルの SHA-256、対象パッケージ、Electron と Playwright の版、検出件数、テスト一覧の SHA-256 があります。テストは上流から取得します。ここにはテスト本文やビルド済みアプリを同梱していません。

### MarkText

[上流の Linux CI](https://github.com/marktext/marktext/blob/b35418715b83cc1f83b66014a1d12c52886966fb/.github/workflows/e2e.yml)と[Playwright 設定](https://github.com/marktext/marktext/blob/b35418715b83cc1f83b66014a1d12c52886966fb/packages/desktop/playwright.config.ts)を参照してください。MIT ライセンス、pnpm 10.33.4、デスクトップ版、ワーカー 1、既定 30 秒です。テスト個別のタイムアウト指定もそのまま使います。

```sh
cd "$WORK"
git clone --no-checkout https://github.com/marktext/marktext.git marktext
cd marktext
git checkout --detach b35418715b83cc1f83b66014a1d12c52886966fb
pnpm install --frozen-lockfile --ignore-scripts
npm_config_user_agent=pnpm USE_ELECTRON_CLANG=0 pnpm tsx scripts/postinstall.ts
pnpm build
MT="$PWD/packages/desktop"
export MT
# 最初に公式の全件コマンドを実行する。JSON 等は非公開の作業用。
(cd "$MT" && pnpm exec playwright test --list --reporter=json > "$WORK/mt-list.json")
for n in 1 2 3
do
  PLAYWRIGHT_JSON_OUTPUT_FILE="$WORK/mt-$n.json" \
  PLAYWRIGHT_JUNIT_OUTPUT_FILE="$WORK/mt-$n.xml" \
    xvfb-run --auto-servernum pnpm test:e2e --reporter=list,json,junit --output="$WORK/mt-$n-artifacts"
done
```

### Electron Multi-Window

[上流のテスト](https://github.com/Tatiwel/electron-multi-window/blob/3dfe5a5a9b72fc985a2e0e2b0df5eb1b91b60467/apps/demo/tests/e2e/sync.spec.ts)は ISC ライセンスです。Bun 1.5.0 でビルドし、ワーカー 1 で実行します。非公開の JSON の採取には、同じアプリディレクトリから Playwright Test を直接実行することもできます。

```sh
cd "$WORK"
git clone --no-checkout https://github.com/Tatiwel/electron-multi-window.git multi
cd multi
git checkout --detach 3dfe5a5a9b72fc985a2e0e2b0df5eb1b91b60467
bun install --frozen-lockfile --ignore-scripts
node apps/demo/node_modules/electron/install.js
bun run build
MW="$PWD/apps/demo"
export MW
xvfb-run --auto-servernum bun run test:e2e
cd "$MW"
node node_modules/@playwright/test/cli.js test --list --reporter=json > "$WORK/mw-list.json"
for n in 1 2 3
do
  PLAYWRIGHT_JSON_OUTPUT_FILE="$WORK/mw-$n.json" \
    xvfb-run --auto-servernum node node_modules/@playwright/test/cli.js test \
      --reporter=list,json --output="$WORK/mw-$n-artifacts"
done
```

## 比較方法

上流の標準コマンドの結果と、ペア実行中に同じ条件で取り直した結果を分けます。前者を集計する例です。`oracle.mjs` は重複した入力やテスト一覧の欠落を拒否します。アプリの入手元と実行条件の証明には別途、実行者の記録が必要です。

```sh
cd "$PAIR"
node e2e/oracle.mjs --fixture e2e/fixtures/marktext.json --list "$WORK/mt-list.json" \
  --report "$WORK/mt-1.json" --report "$WORK/mt-2.json" --report "$WORK/mt-3.json" \
  --out "$WORK/oracle-mt"
node e2e/oracle.mjs --fixture e2e/fixtures/multi-window.json --list "$WORK/mw-list.json" \
  --report "$WORK/mw-1.json" --report "$WORK/mw-2.json" --report "$WORK/mw-3.json" \
  --out "$WORK/oracle-mw"
```

比較では同じフィルターで参照側、比較側の順に起動します。`--case ファイル名[:行番号]` を 1 個以上指定すると fixture の既定選択を置き換えます。テスト間で状態を共有する suite には前提のテストも含めてください。`--case` も fixture の `cases` もなければ全件が対象です。fixture を使わない探索ではソースの固定検査を省くため、配布する結果には固定済み fixture を使ってください。

```sh
cd "$PAIR"
node e2e/run.mjs --app "$MT" --fixture e2e/fixtures/marktext.json \
  --emoon "$BIN" --repeat 3 --out "$WORK/pair-mt"
node e2e/run.mjs --app "$MW" --fixture e2e/fixtures/multi-window.json \
  --emoon "$BIN" --repeat 3 --out "$WORK/pair-mw"

# 画像比較は独立した合成データによる計測
node e2e/run.mjs --app "$MT" --fixture e2e/fixtures/marktext.json \
  --emoon "$BIN" --repeat 3 --capture-only --out "$WORK/views-mt"
node e2e/run.mjs --app "$MW" --fixture e2e/fixtures/multi-window.json \
  --emoon "$BIN" --repeat 3 --capture-only --out "$WORK/views-mw"

# 元ソースを実行せず、expect の位置・形式・式のダイジェストを抽出
# TypeScript 6.0.3 の API を含む MarkText 側の依存を両方に利用
node e2e/inventory.mjs --tests "$MT/test/e2e" --typescript "$MT" \
  --result "$WORK/pair-mt/result.json" --out "$WORK/assertions-mt.json"
node e2e/inventory.mjs --tests "$MW/tests/e2e" --typescript "$MT" \
  --result "$WORK/pair-mw/result.json" --out "$WORK/assertions-mw.json"
```

外部コマンドの場所には `--bin-dir`、共有ライブラリには `--lib-dir`、各試行の直前に同じ設定を加える場合は `--setup TRUSTED.mjs` を指定します。後者の `setup({ home, env, app })` で使い捨て環境を準備できます。setup にテストの代役や合否判定は置きません。

### 出力の読み方

`result.json` と `result.xml` はテスト一覧の全 ID を含みます。列挙したタイムアウトと実行時のタイムアウトは別々に記録します。テスト名とプロジェクト名はダイジェストで残し、元の表題は固定リビジョンの `--list` から参照します。途中で打ち切られた結果は `repeat` と `metadata.requestedRepeats` の不一致で識別できます。

| 判定 | 意味 |
| --- | --- |
| PASS | 全試行で両側が期待どおり成功し、動的な期待状態・タイムアウト・記録した assertion の数と順序が一致した |
| DIFF | 安定した参照に対して失敗または assertion 記録の差が出た。参照単独の集計では上流側の失敗 |
| UNSUPPORTED | 未対応の操作、または通常の成功と比較できない期待状態 |
| INFRA | 参照が成立しない、観測・ワーカーの証明が不足、実行契約が不一致、または実行環境が失敗した |
| FLAKY | 再試行での成功や、試行間の成功・失敗の混在 |
| NOT RUN | 未選択、スキップ、または対になる実行がない |

`oracle` と `emoon` は各実装単独の集計です。`comparison` が比較結果です。両側が同じ失敗になっても PASS にしません。ペア実行の終了値は 0 が選択分の成功、1 が差または不安定、2 が環境エラー、未対応、選択分の未実行のいずれかです。未選択分は 0 を妨げません。`oracle.mjs` では公式スキップを集計に残し、失敗、変動、環境エラーの有無を終了値に反映します。

`inventory.mjs` は静的な呼び出し位置を数えます。ループで生成した複数の ID が同じ宣言行を持つことがあります。共通ヘルパー内など宣言の外にある呼び出しは `declaration: null` です。`steps.cjs` は実行時の Playwright レポーターで、最上位の expect ステップの照合名と行・列から順序のダイジェストを作ります。値の一致は上流の matcher 自身が判定します。ヘルパー内の全分岐やアプリ全体の等価性を証明する機能ではありません。

`--capture-only` は上流テストとは別に、合成入力を使い、最初の窓で可視条件を満たしてから 300 ms 待ちます。`capture/result.json` と両側の XWD 由来 PNG を出力します。窓サイズ、全 RGBA 画素、DOM 件数、矩形、スクロール、テキストと入力値のダイジェスト、タイトル、窓数を比較します。マスク、許容誤差、画像の拡縮はありません。反復間で画素のハッシュが変わったかも記録します。起動時間の `readyMs` はランチャー呼び出し直前から最初の表示条件までの壁時計時間で、ドライバー処理を含みます。IPC の診断件数は emoon 側だけの補助情報です。

## 回帰テスト

```sh
cd "$PAIR"
npm test
EMOON_BIN="$BIN" EMOON_PAIR_PW_ROOT="$MT" node test/e2e-linux.mjs
cd "$REPO"
cmake -S native/libnode_shim -B "$WORK/local-test"
cmake --build "$WORK/local-test" --target emoon_local_modules_test
"$WORK/local-test/emoon_local_modules_test"
```

ネイティブテストでは同じ大きさとタイトルの 2 窓を開き、preload、静的・動的 import、入力、窓の前後関係、IPC によるファイル保存とスクリーンショットを検査します。ローカルモジュールのテストは libnode をリンクせず、相対パスの解決、通常ファイル、読み込み容量とシンボリックリンクの扱いを検査します。実アプリの E2E 比較には実 libnode 版が必要です。
