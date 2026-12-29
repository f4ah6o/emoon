# emoon Pair

既存の Playwright テストを両実装で実行する場合は、[上流 E2E の比較手順](e2e/README.md)を参照してください。アプリを変更せず、テスト ID ごとの判定、未実行件数、画像と矩形の差を記録します。

同じ Electron アプリを Electron と emoon で起動し、同じ X11 入力の前後を比較します。標準出力の最後に判定と件数を JSON で出します。スクリーンショット、要素の座標、移動量、スクロール位置を保存するので、差分の原因を追うたびにアプリを起動する必要はありません。画像や操作の判定にモデルや外部 API は使いません。

## まず結果を見る

結果ディレクトリの `index.html` または `pack` で作った単一 HTML をブラウザで開きます。左右の矢印キーでステップを変更できます。

- **並べる**で対応する要素の位置と移動量を確認します。要素名を選ぶと、画像上にその矩形が表示されます。オレンジの点は入力座標です。枠は保存画像に描き込みません。
- **操作前**で直前の同じウィンドウに戻せます。表と集計値は選択中の操作の結果を示します。
- **変位のグラフ**で同じ要素が最初の共通観測からどれだけ動いたかを追えます。変化がある場合に表示され、グラフのステップ名から画像へ移動できます。
- **重ねる**で境界線をドラッグし、**差分**で閾値を超えた画素を赤で確認します。マスクは灰色です。
- **結果を開く**では `report.json` と画像を含むディレクトリを選びます。選択したファイルはブラウザ内で処理します。
- **実行環境と判定条件**で使用したバイナリの SHA-256、許容差、マスク、試行間の不一致を確認できます。

## Linux x86_64 で実行する

Node.js 22.18 以降と npm、Electron の実行ファイル、`EMOON_TEST_FRAMES` に対応した emoon が必要です。dsh のサンプルは Node.js 24.22.3 で確認しました。展開済みの Electron アプリのディレクトリに `package.json` とビルド済みのエントリーポイントを用意します。ディストリビューションの一般ユーザーで実行してください。

Ubuntu 24.04 / Debian 13 系の実行依存関係を入れる例です。Electron の環境によっては GTK、音声、NSS なども必要です。`ldd` で両方の実行ファイルを確認できます。

```sh
sudo apt-get update
sudo apt-get install -y xvfb xauth x11-apps xdotool xdg-user-dirs \
  libegl1 libgles2 libgl1-mesa-dri libxkbcommon0 libpangoft2-1.0-0 \
  libgtk-3-0t64 libnss3 libasound2t64 libgbm1 libxss1 \
  fonts-dejavu-core fonts-noto-cjk fontconfig
```

### 計測用の実行ファイルを指定する

後述のビルド手順で作った emoon に `EMOON_BIN` を設定します。ランタイムをビルド済みなら、リポジトリのルートから次を実行してください。

```sh
export EMOON_BIN="$PWD/_build/native/release/build/cmd/emoon/emoon.exe"
cd scripts/pair
npm ci
npm test
```

既に Electron がある場合は `ELECTRON_BIN` にその実行ファイルの絶対パスを指定します。以下は別ディレクトリに比較用の Electron を用意する例です。アプリが要求するバージョンを優先してください。

```sh
npm install --prefix ./results/electron electron@44.11.5
node -e "require('./results/electron/node_modules/electron')"
export ELECTRON_BIN="$PWD/results/electron/node_modules/electron/dist/electron"
ELECTRON_RUN_AS_NODE=1 "$ELECTRON_BIN" -p 'process.versions.electron'
```

### 最小例で動作確認する

以下は `scripts/pair` から実行します。`--out` は毎回、新しい名前を使います。

```sh
node cli.mjs check --scenario examples/scroll.json

# まず同じ Electron 同士で計測の揺れを調べる。emoon は不要。
node cli.mjs run --scenario examples/scroll.json --app examples/scroll-app \
  --electron "$ELECTRON_BIN" --control electron --repeat 3 --out control

# 右の一覧だけが動き、ヘッダーと左ペインが固定されることを確認する。
node cli.mjs run --scenario examples/scroll.json --app examples/scroll-app \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" --repeat 3 --out result
```

`examples/scroll-app` は固定ヘッダーと左ペイン、スクロール可能な一覧を持つ小さな Electron アプリです。1 ノッチ下、1 ノッチ上、上端でさらに上、横幅変更の順に比べます。`npm run test:linux` はこのアプリを使い、Electron 同士の一致、両実装への操作、emoon の計測有無での描画一致、オフライン再採点を検査します。比較対象間の差は許容し、入力の欠落・試行ごとの変動・自己比較の差は失敗にします。

同じサンプルで `--scenario examples/wheel.json` を指定すると、上下に 2 ノッチずつ、左右に 3 ノッチずつ送ります。横方向にスクロール領域のない一覧で、ページ全体が横に流れないことも検査します。

入れ子の操作は `examples/panes.json` と `examples/panes-app` で確認できます。横スクロール、wheel のキャンセル、表示範囲外から現れた行のクリック、上限に達した後の親への伝播、JavaScript による移動と scroll 通知を含む12操作です。

```sh
node cli.mjs run --scenario examples/panes.json --app examples/panes-app \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" --repeat 3 --out panes
```

`examples/preferences.json` では、DOM から挿入した段落、単一行の入力欄とリセット操作、ウィンドウの幅に応じたラベルの省略を確認します。省略したラベルもテキストプローブでは全文を検証します。

`examples/pointer.json` では、書棚の上でポインターを動かさずにリサイズやスクロールを行います。`:hover` の対象とプレビューの見出しが一緒に切り替わり、書棚から出ると元に戻ることを確認します。行の見出しには `getBoundingClientRect()` で取得した上端と高さも含めます。下の件数表示は、非表示の状態で `ResizeObserver` からサイズを受け取った後に中央に配置します。ポインターが行に入ってから追加するプレビューも、次の入力を待たずに寸法を取得して配置します。最後はフッターのサイズ通知で件数ボタンを移動し、静止したポインターの下に入ると見出しが変わり、離れると戻ることを確認します。移動中の速度は比較しません。

`examples/measure.json` では、同じ ID の要素が一時的に存在する複製と元の要素を `ResizeObserver` で個別に計測します。枠線と余白を含む外寸を保って余白だけを変え、内容領域の寸法と位置、表示領域の寸法を確認します。監視していない要素の枠線を除いた寸法、親の右端から張り出した複製による内容幅、非表示にした複製の幅 0 と再表示後の幅も比較します。

`examples/nested.json` では、入れ子のスクロール領域を移動した直後と、次のクリックで位置を読み直したときの両方を比較します。同じ ID を持つ一時複製の内容寸法と移動後の座標、下端と右端を超える要求の補正、先頭に戻した後の通知回数も検査します。

`examples/grid-labels.json` では、改行の有無が異なる二つのグリッドでボタンとラベルの位置、改行しない空白の配置を確認します。幅を狭めて高さ 80px の領域を縦にスクロールし、離散入力の通知量 120px、1 回目の移動量 80px と 2 回目の残り 8px、移動後のクリックと再拡大後の位置を検査します。

`examples/resize-page.json` は `page-offsets-app` を使い、ウィンドウ拡大で一時的に短くなったページの移動範囲が元に戻る場合を検査します。縦位置の復元、横位置と内側パネルの独立性、拡大中に別の位置へ移動した場合の座標を確認します。

`examples/page-offsets.json` では、ウィンドウを端より先へ移動した直後に `document.scrollingElement` と `window.scrollX/Y`、`pageXOffset/YOffset`、子要素と固定パネルの矩形を読み取ります。同じ処理中に `scrollBy` で引き返したときの位置と、確定後の document と window への通知回数も検査します。

`examples/resize-scroll.json` では、ページと内部のパネルを同時に移動し、同じイベント処理中に内容の幅と高さを変更します。末尾の指定後に読み取りを挟む場合と挟まない場合、縮小後に位置を読み直してから再び拡大する場合を比べます。移動量と同期的に取得した矩形、内容の寸法、最終的な通知回数を検査します。

`examples/live-size.json` では、子要素の拡大・縮小、追加・削除、親の幅や高さの変更を行います。`overflow: visible` と `overflow: auto` を並べて、各変更の直後と次のクリックで読み取った外寸、内寸、内容の幅と高さ、子要素の矩形、スクロール位置を比較します。

`examples/aligned-items.json` では、flex と grid 内のラベルをクリックし、短い語句と長い語句を交互に表示します。自動列の開始、中央、終了、右から左の配置を比べ、既定の伸縮、固定列、明示した子要素の幅とクリック先も検査します。

`examples/wrapped-text.json` では、ボタン内の折り返しラベルをクリックし、幅を変えて元に戻します。行ごとの中央揃えと右揃え、flex と grid 内の複数行の高さ、後続要素の移動、最終行までのスクロールを確認します。

`examples/ipc-layout.json` では、メインプロセスからの通知で行を16回拡大、12回縮小し、最後に1回拡大します。通知とマイクロタスクの順序、応答を確認し、縮小のたびに直後の `offsetHeight` と `scrollTop` を読み取ります。各操作の完了時には `ResizeObserver` が受け取った高さ、末尾までの移動、周囲の固定位置も照合します。

`examples/ipc-primary.json` は既存の `tests/fixtures/app-dir-ipc` をそのまま起動します。短時間で閉じる副ウィンドウがあるため `urlIncludes` で主ウィンドウを選び、初期応答、加算、完了順の異なる要求、再読み込み後の表示を比較します。既存の IPC 受け入れテストは別途実行します。

`examples/svg-definitions.json` では、SVG の定義を参照する2つのアイコンを表示します。左だけ参照を切り替えて戻し、定義とその子の矩形は 0×0 のまま、右のアイコンとボタンは移動しないことを調べます。

`examples/font-fallback.json` では、未導入のフォントを先頭にした CSS の候補リストと、使用するフォントを直接指定したラベルの幅を比較します。横に32px 移動し、等幅から可変幅に切り替えた直後の `scrollLeft` と `scrollWidth`、等幅に戻したときの位置を検査します。Linux では Liberation フォントを使用します。

`examples/list-markers.json` は、リスト記号を消したパネルと、番号を表示するリストを使います。スクロール前後で行の左余白を押し、`id="list-marker"` を持つ別のボタンが反応しないこと、番号を除く項目名、ホバーとスクロール位置を確認します。

`examples/round-targets.json` では、角丸のパネルを重ねて、透明な角と塗られた部分をクリックし、各パネルをホイールで動かします。クリック先は印の横位置、スクロール先は各行の縦位置で確認します。両方を下端まで動かした後も、同じ角の形で入力先が決まります。

`examples/color-wheels.json` では、インライン SVG の図形で切り抜いた円すいグラデーションと、負の原点を持つ図形を表示します。内部のパネルをスクロールし、幅を縮小して戻る方向へ移動したときの色、重なり、位置を比較します。

`examples/orientation.json` は、回転した SVG の向きと、回転前後で異なる寸法を比較します。幅を縮めて戻すたびに、`getBoundingClientRect()` の外接矩形、`clientWidth`、`offsetWidth`、`ResizeObserver` の枠線と内容の寸法を確認します。

`examples/media-lines.json` では、行内の SVG と小さな画像を並べ、行の高さが変わるときのベースラインとスクロール範囲を比較します。ホイールで下端に到達後、幅を縮めてもう一度下端まで移動し、幅を戻して先頭までスクロールします。SVG の内部図形が余分なスクロール領域を作らないことと、角を丸めた境界線や重ねた内側の影の描画も確認します。

`examples/typography.json` は同じ文字を直接配置した列と、`display:contents` とインラインのフレックス要素を経由する列で比較します。小さいラベルの縦位置、文字の太さ、正負の字間、和欧混植と結合文字、幅の変更後の再配置を確認します。

`examples/overflow.json` は、子の余白とスクロール領域、はみ出した絶対配置の子、空の列を含むグリッド、空の編集欄の初期の高さを比較します。一覧とグリッドを別々にスクロールし、下端で追加入力した際に周囲が動かないことも確認します。

`examples/gutter.json` は、一覧より幅の広い固定見出しと行がスクロールバーを覆わないことを確認します。ホイールで 120px、下端までの残り 12px と移動し、先頭に戻ります。

```sh
node cli.mjs run --scenario examples/preferences.json --app examples/preferences-app \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" --repeat 3 --out preferences
node cli.mjs run --scenario examples/pointer.json --app examples/pointer-app \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" --repeat 3 --out pointer
node cli.mjs run --scenario examples/measure.json --app examples/measure-app \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" --repeat 3 --out measure
node cli.mjs run --scenario examples/nested.json --app examples/nested-app \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" --repeat 3 --out nested
node cli.mjs run --scenario examples/grid-labels.json --app examples/grid-labels-app \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" --repeat 3 --out grid-labels
node cli.mjs run --scenario examples/page-offsets.json --app examples/page-offsets-app \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" --repeat 3 --out page-offsets
node cli.mjs run --scenario examples/resize-page.json --app examples/page-offsets-app \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" --repeat 3 --out resize-page
node cli.mjs run --scenario examples/resize-scroll.json --app examples/resize-scroll-app \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" --repeat 3 --out resize-scroll
node cli.mjs run --scenario examples/live-size.json --app examples/live-size-app \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" --repeat 3 --out live-size
node cli.mjs run --scenario examples/aligned-items.json --app examples/aligned-items-app \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" --repeat 3 --out aligned-items
node cli.mjs run --scenario examples/wrapped-text.json --app examples/wrapped-text-app \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" --repeat 3 --out wrapped-text
node cli.mjs run --scenario examples/ipc-layout.json --app examples/ipc-layout-app \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" --repeat 3 --out ipc-layout
node cli.mjs run --scenario examples/ipc-primary.json --app ../../tests/fixtures/app-dir-ipc \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" --repeat 3 --out ipc-primary
node cli.mjs run --scenario examples/svg-definitions.json --app examples/svg-definitions-app \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" --repeat 3 --out svg-definitions
node cli.mjs run --scenario examples/font-fallback.json --app examples/font-fallback-app \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" --repeat 3 --out font-fallback
node cli.mjs run --scenario examples/list-markers.json --app examples/list-markers-app \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" --repeat 3 --out list-markers
node cli.mjs run --scenario examples/round-targets.json --app examples/round-targets-app \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" --repeat 3 --out round-targets
node cli.mjs run --scenario examples/color-wheels.json --app examples/color-wheels-app \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" --repeat 3 --out color-wheels
node cli.mjs run --scenario examples/orientation.json --app examples/orientation-app \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" --repeat 3 --out orientation
node cli.mjs run --scenario examples/media-lines.json --app examples/media-lines-app \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" --repeat 3 --out media-lines
node cli.mjs run --scenario examples/typography.json --app examples/typography-app \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" --repeat 3 --out typography
node cli.mjs run --scenario examples/overflow.json --app examples/overflow-app \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" --repeat 3 --out overflow
node cli.mjs run --scenario examples/gutter.json --app examples/gutter-app \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" --repeat 3 --out gutter
```

テキスト入力の例は emoon の既存フィクスチャ `tests/fixtures/app-dir-edit` を使います。入力欄に移動してクリックし、`abc`、BackSpace、`d` の順で実際に入力し、アプリが表示した編集履歴を照合します。

```sh
APP=../../tests/fixtures/app-dir-edit
node cli.mjs run --scenario examples/edit.json --app "$APP" \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" --repeat 3 --out edits
```

## パッチを適用してランタイムをビルドする

配布物の `emoon-pair-1.1.0.patch` はリポジトリのルートに適用するフルパッチです。前の `emoon-pair-1.0.0.patch` が適用されていれば、代わりに `emoon-pair-1.0-to-1.1.patch` を一度だけ適用します。パッチ生成元は `f4ah6o/emoon@70f734951afbcf17535fc81d4364a8c8963b535c` です。開発中の変更を残したい場合は新しい checkout を使います。

```sh
PATCH="$PWD/emoon-pair-1.1.0.patch"
git clone https://github.com/f4ah6o/emoon.git
cd emoon
git checkout --detach 70f734951afbcf17535fc81d4364a8c8963b535c
git apply --check "$PATCH"
git apply "$PATCH"
```

上流の Linux ビルド環境と同じく MoonBit CLI、GitHub CLI、C/C++ コンパイラが必要です。計測版では `moon 0.1.20261218` と `moonc v1.1.0-rc3+59b6157b9` を使いました。依存ライブラリの例です。

```sh
sudo apt-get install -y build-essential cmake ninja-build pkg-config ccache gh \
  libx11-dev libssl-dev libzstd-dev libegl1-mesa-dev libgles2-mesa-dev \
  libxkbcommon-dev libpango1.0-dev libfontconfig1-dev libuv1-dev \
  libnghttp2-dev libbrotli-dev libicu-dev
node scripts/pair/build-linux.mjs
export EMOON_BIN="$PWD/_build/native/release/build/cmd/emoon/emoon.exe"
cd scripts/pair
npm ci
npm test
npm run test:linux
```

`build-linux.mjs` は `integration.lock.json` が指定する `f4ah6o/nodecute` の GitHub Actions 成果物を `gh run download` で取得します。読み取り可能な GitHub 認証と成果物の保持期間に依存します。展開済みの同一成果物が手元にある場合は、`--artifact-dir /path/to/extracted-artifact` でダウンロードを省けます。`scripts/stage_producer_sdk.mjs` にリビジョン・プロファイル・エビデンスの SHA-256 を渡して照合し、`scripts/link_with_libnode.mbtx` でリンクします。SDK を上書きしないよう毎回 `third_party/libnode-pair-*` を新規作成します。MoonBit のワークスペース構成では、スクリプトが最後に出力する実行ファイルのパスを使用してください。


Linux の emoon ビルドでは、固定した GPUI X11 バックエンドが未通知のウィンドウ離脱を、emoon の C コンパイラアダプタで同じイベント列に取り込みます。GPUI のソースや依存ピンは変更しません。アダプタ（`script/linux_text_cc.sh`、`script/x11_pointer_leave.h`）の更新後は MoonBit の増分ビルドが外部ヘッダの変更を検知しない場合があるため、既存の native オブジェクトを再利用せず `moon clean` の後にビルドしてください。実 X11 の回帰テストは Fiddle Linux CI が Xvfb 上で実行します。計測フィクスチャもネイティブ emoon 上で初期表示・余白変更・複製の非表示と再表示の確定フレームを検証します。CP14 のスクロール溝と文字組みも、実 X11 のホイール入力、ウィンドウ寸法変更、確定フレームの要素・文字寸法で回帰検証します。CP15 では実 X11 の回転 SVG の非対称な色マーカー、確定フレームの論理寸法、スクロール境界、空の編集欄へのキー入力も検証します。CP16 の画像ベースライン、スクロール境界、メディア切替のインセットリングも実 X11 の確定フレームと色マーカーで検証します。Electron との画像・位置比較は別途 `cli.mjs run` で行います。

## dsh の実アプリを比較する

dsh 固有の要素、起動準備と日本語ラベルは `examples/dsh.json` と `examples/dsh-setup.mjs` にまとめています。CLI や emoon のネイティブ機能は dsh に依存しません。既に対象ビルドがあれば checkout とビルドは省略できます。

Node.js 24.22.3（`include/node/node_api.h` を含む配布物）、pnpm 11.28.5、C コンパイラ、Git、`xdg-user-dir` を使用します。以下は emoon のロックにある Desktop 0.3.0-rc.2 を再現する例です。プロジェクトのルートと `apps/desktop` の関係を保ってください。

```sh
git clone https://github.com/deepseek-ai/deepseek-harness.git
export DSH_ROOT="$PWD/deepseek-harness"
(
  set -e
  cd "$DSH_ROOT"
  git checkout --detach 5cbf6b8d614020bb10f4c1343b0f26c61a40767f
  pnpm install --frozen-lockfile
  pnpm run build:artifacts
  pnpm --filter ./apps/cli --filter ./apps/desktop-host --filter ./apps/desktop build
  pnpm run build:check
)

node cli.mjs run --scenario examples/dsh.json \
  --app "$DSH_ROOT/apps/desktop" --setup examples/dsh-setup.mjs \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" \
  --repeat 3 --out dsh-result
```

この例はクリーンなプロファイルで Welcome を開き、API キー入力をスキップしてプラグイン画面に進みます。右の一覧で下、下、上、上、続いて左ペインで下、上を 1 ノッチずつ送ります。アカウント、API キー、モデル応答は不要です。画面の初期化に必要な開発用プロジェクトは dsh 自身の `prepareDevelopmentProject` で作成します。別リビジョンではプロトコル番号、クラス名やラベルの更新が必要になる場合があります。

追加調査用の `examples/dsh-detail.json` は同じアプリ・セットアップで詳細画面を開き、一覧に戻ってから縮小・再拡大します。既存の10操作とは別の試験として実行してください。

```sh
node cli.mjs run --scenario examples/dsh-detail.json \
  --app "$DSH_ROOT/apps/desktop" --setup examples/dsh-setup.mjs \
  --electron "$ELECTRON_BIN" --emoon "$EMOON_BIN" \
  --repeat 3 --out dsh-detail-result
node cli.mjs score --input dsh-detail-result --out dsh-detail-rescore
```

`inspect` では説明文の `summary` と前後の要素の矩形を確認します。`compact`、`away`、`limit` では縮小後の画像と、右の一覧の表示サイズ、内容サイズ、移動量を照合します。タイマーで遅れて出るプレビューは、最初に安定したフレームに含まれない場合があります。再採点は記録済みのフレームだけを使うため、実行時の変動は `run --repeat 3` の結果で確認してください。

## 他の Electron アプリに適用する

シナリオは UTF-8 の JSON です。`examples/scroll.json` を複製し、`windows`、`probes` と `steps` を変更してください。最小例は以下の通りです。

```json
{
  "schema": 1,
  "name": "Inbox scroll",
  "windows": { "main": { "size": [960, 640] } },
  "probes": {
    "toolbar": { "id": "toolbar" },
    "item": { "id": "@testid:mail-row", "index": 3 }
  },
  "steps": [
    { "id": "start", "window": "main", "observe": ["toolbar", "item"], "ready": ["item"] },
    {
      "id": "down",
      "action": { "type": "wheel", "at": [480, 320], "direction": "down", "ticks": 1 },
      "observe": ["toolbar", "item"],
      "checks": [
        { "probe": "toolbar", "axis": "y", "range": [0, 0] },
        { "probe": "item", "axis": "y", "range": [-200, -1] }
      ]
    }
  ]
}
```

| 項目 | 意味 |
| --- | --- |
| `windows.NAME.size` | 画面の内寸を `[幅, 高さ]` で指定します。emoon が開く実際のビューポートに合わせます。各辺の上限は 3840 と 2160 です。 |
| `windows.NAME.urlIncludes` | Electron で複数ウィンドウが開く場合に URL の部分一致で絞ります。emoon ではプロセス、表示寸法、既に選択したウィンドウ ID によって対応付けます。候補が複数なら停止します。 |
| `probes.NAME.id` | HTML の ID、`data-vrt-probe` の値、`@testid:値`（`data-testid`）、`@class:末尾`、`@tag:button` のような小文字のタグ、`@editor`（`contenteditable="true"`）に対応します。任意の CSS や XPath は使用しません。 |
| `text` / `index` | 必要な場合だけ指定します。空白を正規化してラベル全体を照合し、0 始まりの出現番号で選びます。複数一致を黙って先頭に丸めません。text は入力欄の value とは異なります。 |
| `observe` / `ready` | 記録対象と、画面内に現れるまで待つ対象です。ready は observe の部分集合です。アプリ状態が変わる操作には、変化後のみに現れる要素を ready に指定すると検査が明確になります。 |
| `window` / `action` | 最初はウィンドウを指定して観測だけを行います。以降は直前のウィンドウに 1 操作を送り、その結果を観測します。window を変更すれば、クリックで新しいウィンドウを開く動作も測れます。 |
| `click` / `move` / `wheel` | `at: [x, y]` または直前に観測した `target` を指定します。既定では基準側の中心座標を両方に流します。`aim: "local"` を指定した場合だけ各側の要素中心を使います。wheel には `direction`（up/down/left/right）と `ticks`（1〜40）も指定します。 |
| `key` / `type` | `key` は `BackSpace` や `ctrl+shift+p` のような単一の X11 キー操作です。`type` の `text` は表示可能な ASCII です。実際の IME 試験は範囲外です。 |
| `resize` / `observe` | `size` を指定して実ウィンドウを変更するか、無操作で再測定します。 |
| `checks` | 前回または `from` のステップからの `probe` の `x` または `y` の変位を閉区間 `range` と照合します。`$scroll` はウィンドウ全体のスクロール位置です。 |
| `masks` | ステップごとに `[[x,y,幅,高さ],…]` を指定します。両側の XWD 取得直後、保存・安定判定・ハッシュ計算より前に灰色で塗ります。採点の分母からも除きます。 |
| `locale` | 既定値は `en_US.UTF-8` です。例の dsh は `ja_JP.UTF-8` です。フォント、ロケールとシステムのライブラリを揃えてください。 |
| `settle` | 既定で `samples: 3`、`intervalMs: 110`、`timeoutMs: 30000`。連続する画像と計測値が一致するまで待ちます。アプリの終了やタイムアウトはエラーです。 |

一連の操作で観測する同じ論理要素には常に同じキーを使います。位置はビューポート左上を原点とした px、右と下が正です。スクロールによって内容が上に動くと、要素の Δy は負、対応する scrollTop の変化は正です。矩形はクリッピング前の座標で、他の要素による遮蔽までは判定しません。

クリックの直後は、見た目が安定していても直前の操作の画面が残っている場合があります。`clicks` と `lastClick` を通知する emoon では、同じウィンドウのクリックが 1 回だけ指定座標に届き、ハンドラーの処理後のフレームが提出されてから安定判定を始めます。ウィンドウを切り替える操作では新しい画面を待ちます。旧バイナリや Electron 側の記録にはこの確認がないため、アプリ状態を特定できる `ready` も指定してください。クリック数と座標は対応するトレースの再採点時にも検証します。

## 判定と再採点

| 項目 | 計算方法 | 既定の許容値 |
| --- | --- | --- |
| `layout` | 各要素の x、y、幅、高さを直接比較した絶対差の最大値 | 2 px |
| `motion` | 両側それぞれの前回からの移動量を算出し、その差の絶対値を比較。ページのスクロール位置差にも適用 | 1 px |
| `channel` | RGB いずれかの差がこの値を超えた画素を差分として計上 | 16 / 255 |
| `pixelRatio` | 差分画素数をマスク外の画素数で割った比率 | 0.03 |

厳密な上限はシナリオの `thresholds` で指定できます。例えば `{"channel":0,"pixelRatio":0,"layout":0,"motion":0}` なら 1 画素の差も検出します。しきい値の変更後も試行間の再現性は完全一致で検査します。

```sh
node cli.mjs score --input result --out result-strict \
  --layout 0 --motion 0 --channel 0 --pixel-ratio 0
node cli.mjs pack --input result --out result.html
```

`score` と `pack` はアプリ、セットアップ、X11 を起動しません。`trace.json` からシナリオと記録を検証し、PNG の寸法・ハッシュ、必要な要素、マスク、ホイール受信座標と回数などを確認して採点し直します。`pack` は重複画像を一度だけ埋め込みます。重複を除いて 128 MiB を超える場合はディレクトリごと渡してください。ハッシュは破損や取り違えの検出用で、出所の証明には署名などが別途必要です。

| 終了コード | 意味 |
| --- | --- |
| 0 | 検査がすべて許容内で、同じランタイムの反復結果も一致しました。 |
| 1 | 閾値超過、比較側の観測要素の欠落、比較側の期待値違反、または反復差を検出しました。結果ファイルは利用できます。 |
| 2 | シナリオ不正、起動失敗、入力未達、ready 未成立、基準側の期待値違反、単色画面、証拠の不整合などで比較が成立していません。 |

`check` は構文検証だけを行います。`run`、`score`、`pack` は判定に対応する終了コードを返します。差分が想定される場合でも 2 は失敗として扱ってください。

```sh
# 例。右の一覧と左ペインをそれぞれ操作した直後の移動量を抽出する。
node --input-type=module - dsh-result/report.json <<'JS'
import {readFileSync} from 'node:fs'
const report = JSON.parse(readFileSync(process.argv[2]))
for (const run of report.runs) for (const step of run.steps) {
  if (step.reference?.input?.type !== 'wheel') continue
  for (const r of step.rows) {
    console.log(run.run, step.id, r.key, r.refMove?.[1], r.candMove?.[1])
  }
}
JS
```

## 計測の仕組みと制約

1. 各側・各試行を別の Xvfb（96 dpi、認証付き、TCP 無効）、一時 HOME、XDG ディレクトリ、UTC、ソフトウェア描画で起動します。`--repeat` は 1〜20。`--control electron` または `--control emoon` は同じ実装を 2 回起動します。システム外の共有ライブラリが必要なら `--lib-dir DIR` でアプリ用に指定できます。
2. Electron は Playwright の Electron 接続で表示中の BrowserWindow を選択します。メニューバーを隠し、指定した内寸・位置・倍率 1 に合わせます。DOM から矩形と要素ごとのスクロール情報を読み取り、受動的な wheel リスナーで入力を数えます。emoon は GPUI に提出した描画ツリーから許可された要素の矩形を取得します。フレームはウィンドウ単位で管理し、遅延提出を新しい表示として数えません。通常起動では計測は無効です。
3. `xdotool` で両方に同じ X11 入力を送ります。wheel は 1 ノッチごとに座標と受信数を実測し、上端で止まった操作も受信を検証します。生の delta はランタイムごとに単位や倍率が違うため保存し、実際の移動量を判定に使います。クリックや文字操作のアプリ側の効果は ready や要素の差で確認してください。
4. 表示が安定したら各ウィンドウを同じ `xwd` で取得します。`trace.json` はシナリオ・バイナリ情報・各側の生の記録、`report.json` は両側の比較と再現性、`01/` などは基準画像、比較画像、差分画像です。試行 2 以降では画像ハッシュに加えて矩形、スクロール状態、入力記録を初回と照合します。計測が失敗した場合も取得できた証拠を保存します。

この方式はシナリオの順序、入力、測定、採点を固定します。OS の時刻、アニメーション、Web フォント、ネットワーク応答や乱数を凍結する機能はありません。測るのは安定後の状態で、スクロールの途中の速度や慣性曲線は対象外です。emoon が起動できるアプリ、対応している DOM と描画機能の範囲で使用してください。同じ寸法の複数の emoon ウィンドウは一意に識別できない場合があります。この版の emoon は、観測対象のスクロール要素について scrollTop / scrollLeft、clientHeight / clientWidth、scrollHeight / scrollWidth も記録します。両側で取得したときは位置、可動範囲、表示サイズ、内容サイズを追加で採点します。旧版の欠測値は null のまま残し、従来の要素位置・移動量・画像の判定を継続します。

## 安全に共有するために

- `--setup PATH.mjs` は明示した信頼できるモジュールだけに使用します。`setup({app,home,env})` で一時プロファイルを準備し、必要なら両側で一致するビルド情報を返します。JSON から任意のスクリプトは読み込みません。
- テスト対象アプリとセットアップは実行ユーザーの権限で動きます。一時 HOME はセキュリティサンドボックスではなく、ネットワークは遮断しません。実データ、アカウント、実ユーザープロファイルから分離した環境を使ってください。
- シナリオの `type.text`、ラベル、ファイルパス、画面などは成果物に残り得ます。実際の認証情報を入力せず、共有前に画像と JSON を確認してください。マスクは指定ステップの画像にだけ適用されます。
