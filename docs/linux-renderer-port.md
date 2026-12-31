# Linux 描画経路の移植範囲と回帰試験

> **Historical Archive（`heme` 単体統一および `gpui.mbt` v0.11.0 移行前の記録）:** 本文書に記載された組み込み `libnode` / V8 shim / Rust X11 は既に廃止され、現行 `emoon` は純粋 MoonBit `f4ah6o/heme` と `gpui.mbt` v0.11.0（Linux X11 + ネイティブ Wayland / macOS AppKit・Metal）で動作します。以下の表と実測値は当時の移植記録として保存しています。

基点 `6e2ade2`。比較元は `origin/main` の `9e11f1b`。旧 `electron/runtime_wbtest.mbt` の389行（React 19 DOM・イベント委譲と Web API）と538行（19.2.4 のコンストラクタ、select、ルート、アニメーション照会）を比較対象とした。旧ランタイムの一括取り込みではなく、組み込み libnode、MoonBit、Crater、Rust X11 の順を維持した。

| 項目 | 実装箇所と確認方法 | 限界 |
| --- | --- | --- |
| CSS 変数と viewport | `css_prepare` を旧 `paint_bridge` と `display_list` で共有。400×300 の viewport に対する 50vw と 20vh は 200×60。`app_dir_protocol.mjs` で外部 CSS と import の画素を検査 | CSS の全構文や完全なカスケードの検証ではない |
| React DOM とイベント | `electron_v2/react_dom_shim.mbt`。コンストラクタ、イベント捕捉・委譲、再入時の once、dataset、要素挿入・差し替えを `react19_parity.mjs` で検査 | VM 試験のみでは実アプリの描画を証明しない |
| SVG | 名前空間、大小文字、属性列挙、深い文書取り込みを同じ試験で検査 | SVG の解析と描画は別の確認が必要 |
| Web API と資産 | `web_primitives.mbt`、`renderer_resources.mbt`、V8 shim。中止通知、文字符号化、乱数、構造化複製、同一 origin 取得と文書へのスクリプト追加を検査 | 任意の外部通信や全ブラウザ API の互換を意味しない |
| 実キー・終了 | Rust X11 と `native_key.mbt`、DOM 編集処理、WM_DELETE_WINDOW。最小アプリで a → ab → abc → ab → abd の順と Alt+F4 終了を検査 | ASCII の試験であり IME や実 Desktop の合格判定ではない |

## 再現

`linux-packed-runtime.md` の手順で作成した `EMOON` を使い、専用 X11 画面でリポジトリ直下から実行する。出力先には生ログが残るため公開しない。

```sh
set -eu
out=$(mktemp -d)
test -x "$EMOON"
node tests/acceptance/react19_parity.mjs
node tests/acceptance/react19_v8_vertical_slice.mjs
node tests/acceptance/editable_keys.mjs
node tests/acceptance/app_dir_ipc.mjs --binary "$EMOON" --out "$out/ipc"
node tests/acceptance/app_dir_notify.mjs --binary "$EMOON" --out "$out/notify" --runs 3
node tests/acceptance/app_dir_minimal.mjs "$EMOON" --packed --landlock --keys --wm-close
```

`cdedee9` のソースから再ビルドした試験版では IPC の再遷移・別窓破棄後の遅延返信がなく、通知は3回とも各99件配送。各回とも旧文書向け19件を破棄し、新文書への誤配送は0件。通知試験は試験側の SIGTERM 終了で、自然終了の確認は最小アプリで別に行った。
