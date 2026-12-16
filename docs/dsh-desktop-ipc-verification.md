# Preload ↔ Main IPC 実装・実証（第2段階）

## 1. 結論

汎用かつ決定論的な `ipcRenderer.invoke` → `ipcMain.handle` → 呼び出し元
preload Promise の非同期往復を、通常の `emoon --app-dir` 経路に実装した。
無改造の DSH Desktop `0.3.0-rc.2` を起動し、Welcome の実 Main handler が
`dsh-welcome:take-notice` と `dsh-welcome:analytics-enabled` を実行して
正常完了し、その結果が元の preload Promise を充足して renderer の DOM に
反映されることを、実 X11 クリックとスクリーンショットで 3 回連続実証した。
同じアプリを別配置へコピーした実行でも同一結果を得た。入力 1,165 ファイルと
`lib/main.js`（SHA-256 `e82fe64425f60a1450b6cb69c2f62b79e54fdc1815350e53c4378d515187ab80`）は
変更していない。実 API キー入力・ログイン・外部送信は行っていない。

| 項目 | 値 |
| --- | --- |
| 実行バイナリ | `_build/native/release/build/cmd/emoon/emoon.exe` |
| サイズ | 163,931,296 bytes |
| SHA-256 | `28917a360d740617f58e97cb75e323e76875fa370a43ae149364f9bca9a381e9` |
| DSH 実行結果 | `_work/dsh-desktop-ipc-verify/results.json` |
| DSH 別配置結果 | `_work/dsh-desktop-moved-ipc-verify/results.json` |
| 汎用最小アプリ結果 | `_work/ipc-fixture-verify/run-1/summary.json` |

## 2. 実装した経路

### 2.1 Preload（`cmd/emoon/preload.mbt`）

preload realm 内にだけ次を置く。

- `pendingInvokes`: JS 側の要求 ID → `{ resolve, reject, channel }`。
- `ipcOutbox`: `ipcRenderer.invoke(channel, ...args)` が
  `JSON.stringify(args)` を作り、`[jsId, channel, argsJson]` を積む。
  channel は 256 UTF-16 code unit、args は 65,536 UTF-16 code unit 以下。
- `__emoonTakeIpcOutbox()`: owner が load 中・load 後に回収する。
- `__emoonSettleIpc(jsId, success, payloadJson)`: owner が正しい preload
  realm で呼ぶ。成功時は JSON を解析して resolve、失敗時は reject する。
  `undefined` は wire 上 `'undefined'` として区別し、`JSON.stringify`
  では表現できない `BigInt`・関数・循環参照は reject になる。
- `__emoonTakeIpcOutcomes()`: 実際に Promise が settle した後に
  `promise.then` から `[jsId, channel, ok, typeof value]` を回収する。
  診断はこの観測結果だけを使い、戻り値本文は記録しない。

`contextBridge` 公開 API は従来どおり renderer 側の Promise を返す。
preload Promise が settle すると、既存の contextBridge Promise 転送が
renderer Promise を解決し、renderer の microtask と React 更新が走る。

### 2.2 Owner（`cmd/emoon/ipc_host.mbt`、`window_host.mbt`、`electron_api.mbt`）

- load 開始時、`begin_document()` の後で
  `emoon_node_current_document()` の native document token を window に結び、
  旧 document の pending を捨てる。
- preload 実行後と renderer の script/event/microtask 完了後に outbox を
  回収し、load 中は既存の `window_call` の staged batch に
  `emoon_node_stage_invoke(document, channel, args)` で積む。Main の handler は
  load 成功で document が commit された後にだけ `enqueue` を呼ばれる。
- load 確定後の pump では `emoon_node_stage_live_invoke(window, document,
  channel, args)` を使い、worker 側で live document token を再確認してから
  Main に渡す。これでクリック後などの `invoke` も同じ往復に入る。
- owner 側は `Map<requestId, { jsId, document, channel }>` を持ち、返答ごとに
  window / native document / request / pending を照合する。古い document、
  未知の request、重複返答は preload に入れず破棄する。
- 返答を受理したら **preload の `__emoonSettleIpc` をその realm で評価**し、
  isolate の microtask checkpoint を 8 回進め、preload の Promise 観測結果を
  回収してから `sync_renderer_dom` で DOM を再描画する。
- load 中は `wait_dispatch_pump` ではなく
  `NodeEnv::wait_dispatch_pump_replies` を使う。owner は同期 window 呼び出しの
  中で Main の返答を待たず、返答は native queue から callback として届く。

### 2.3 Native worker（`native/libnode_shim/src/emoon_node_shim.cpp`）

- 既存の `WindowCalls` / `InvokeReplyQueue<64>` / `DocumentAuthority` /
  `observe` / `take_reply` / `snapshot` を再利用した。
- `emoon_node_stage_live_invoke` は owner の `owner_invokes` に積み、
  `uv_async_send` で worker を起こす。worker は `documents` の window/token を
  再確認し、Main の `enqueue(channel, args, documentId, requestId)` を呼ぶ。
- `enqueue` が Promise を返し、CallbackScope の microtask で未確定なら
  `observe` に保持する。worker 自身の libuv timer（2ms、unref）が
  `take_reply` を poll し、確定した結果だけを queue に publish する。
  timer は pending がなくなれば停止する。owner は Main を再入実行しない。
- 64 件の native pending 上限・queue 上限・文書差し替え/破棄時の revoke は
  既存の仕組みをそのまま使い、reload 後の遅延返答は document token 不一致で
  破棄される。

### 2.4 Main（`electron_v2/electron_module_js.mbt`、`cmd/emoon/main_loader_dir.mbt`）

- `--app-dir` loader は `allowRegisteredHandlers: true` を渡す。ただし
  `allowInvoke` が関数として渡された場合は従来どおりそれを優先する
  （ホストテストの合成ポリシーは不変）。本番では「現在の window/document が
  生きており、`ipcMain.handle` が登録した channel である」場合だけ許可する。
  未登録 channel・revoke 済み document は `IPC denied` で拒否する。
- `receiver.start` は登録 handler を `await` し、成功・例外の双方で
  `main-handler-start` / `main-handler-done`（request、window、generation、
  native document、channel、ok、値の型のみ）を診断ログに出す。
- 返答は JSON 文字列。`undefined` は特別値 `'undefined'` として送り、
  BigInt・関数・循環参照など JSON 化できない返答は失敗になる。
  handler 例外の理由本文は wire に載せず、preload は汎用 Error で reject する。

## 3. 実測（無改造 DSH Welcome）

コマンド:

```sh
ROOT=$(pwd -P)
DISPLAY=:10.0 TMPDIR="$ROOT/_work/tmp" node tests/acceptance/dsh_desktop_startup.mjs \
  --binary "$ROOT/_build/native/release/build/cmd/emoon/emoon.exe" \
  --app-dir "$ROOT/../../deepseek-harness/.worktrees/latest/apps/desktop" \
  --dsh-root "$ROOT/../../deepseek-harness/.worktrees/latest" \
  --out "$ROOT/_work/dsh-desktop-ipc-verify" --runs 3
```

結果: 3/3 成功（`_work/logs/dsh-ipc-final-3.log`）。各 run で:

- `takeNotice`: 1 要求、stage mode `load`（load 中に preload が発行）、
  Main handler start/done `ok=true type=undefined`、preload-settled
  `ok=true type=undefined`。request `9`、document `8`、window `2`。
- `analyticsEnabled`: 2 要求（Add API Key クリック時の request `10` と
  Back 後の request `12`、いずれも mode `live`）、各々 handler start/done
  `ok=true type=boolean`、preload-settled `ok=true type=boolean`。
- 全 IPC stage 5 件（`take-notice` 1、`analytics-enabled` 2、app の
  `dsh-welcome:analytics` 2）がすべて handler 実行・正常完了・preload 充足まで
  検証され、失敗 0・drop 0・stage-failed 0。`IPC unavailable` は出ない。
- 操作は **Add API Key 1 クリック、Back 1 クリック**のみ（再送なし）。
  `clickAddAttempts: 1`, `clickBackAttempts: 1`。
- RGBA: 初期 `02116879…`、API key 画面 `29722bb7…`（差分 11,525 px）、
  Back 復帰 `02116879…`（初期と 0 px 差分）。
- 終了: テスト起点の `SIGTERM`、`initiatedByTest: true`、`forcedKill: false`、
  host 残存 0、window 残存なし、入力不変
  （`inputSnapshotSha256: b4729a89…`、1,165 files）。

別配置（`dsh_desktop_moved_path.mjs`、`_work/dsh-desktop-moved-ipc-verify`）でも
初期/API key/復帰の RGBA ハッシュ、IPC stage 数 5・verified 5、
`takeNotice` 1・`analyticsEnabled` 2、クリック 1 回ずつ、host 残存 0 が一致し、
配置元・配置先の入力スナップショットは実行前後で同一だった。

DSH 側の product analytics は無改造のまま有効だが、隔離テストでは
DSH が公式に提供する `DSH_PRODUCT_ANALYTICS_OTLP_URL` を閉じた loopback
`http://127.0.0.1:9/v1/logs` に向け、`DSH_TELEMETRY_DISABLED=1` を設定して
外部送信を防いでいる。したがって `dsh-welcome:analytics` の往復も実アプリの
実 handler で検証でき、外部 collector には送らない。

## 4. 実測（汎用最小アプリ・異常系・分離）

コマンド:

```sh
ROOT=$(pwd -P)
DISPLAY=:10.0 TMPDIR="$ROOT/_work/tmp" node tests/acceptance/app_dir_ipc.mjs \
  --binary "$ROOT/_build/native/release/build/cmd/emoon/emoon.exe" \
  --out "$ROOT/_work/ipc-fixture-verify"
```

フィクスチャは DSH 非依存の `tests/fixtures/app-dir-ipc/`（420x360 の主窓と
240x160 の隠し副窓）。実 X11 クリック 1 回ずつで次を実測した
（`_work/ipc-fixture-verify/run-1/`、stdout/stderr は診断ログ）。

- load 中の初回 `ipc:bootstrap`（mode `load`）と、その解決後に呼ぶ
  `ipc:whoami`（mode `live`）が往復し、`#result`/`#who` の画素が変化。
- クリック後の非同期 `ipc:add`（40ms 遅延）が解決し、画素が `#8250df` に変化。
- 並行 3 要求 `ipc:ordered` は stage 順 `15,16,17`、Main 完了順 `16,17,15`
  （逆順完了）で、`Promise.all` の値順は `A,B,C` のまま画素 `#bf8700`。
- エラー系:
  - 未登録 `ipc:missing-channel`: handler は起動されず、reply failure、
    preload reject（`ok=false type=error`）。
  - handler 例外 `ipc:boom`: handler done `ok=false type=error`、preload reject。
  - JSON 化不能返答 `ipc:big`（BigInt）、`ipc:function`: handler done は
    ok だが reply failure、preload reject。
  - `ipc:nothing`（`undefined`）: handler done `ok=true type=undefined`、
    reply success、preload 充足 `ok=true type=undefined`。
  最終画素 `#cf222e` は「4 reject + undefined 成功」を示す。
- 別窓: 副窓の `ipc:whoami` は main handler が
  `event.sender === secondary.webContents` かつ `senderFrame === mainFrame`
  を確認して成功。主窓の `ipc:whoami` も別 request で成功し、取り違えなし。
- reload 相当（`loadFile` による document 置換）: 旧 document `8` の
  `ipc:slow`（request `23`）を pending のまま新 document `25` を load。
  遅延 handler は後で完了するが、旧 request の reply / preload-settled は
  0 件。新 document の `ipc:bootstrap`（request `29`）は成功し、画素は
  初期色 `#1f6feb` に復帰。
- 破棄: 副窓の `ipc:destroy-slow`（request `12`）を pending のまま
  `BrowserWindow.destroy()`。後で handler は完了するが reply /
  preload-settled は 0 件。副窓は破棄済み。

`tests/acceptance/app_dir_ipc.mjs` はクリック再送をせず、入力スナップショット、
クリック回数（target ログ各 1 回）を検証し、失敗時は非ゼロで終了する。

## 5. 回帰テスト（最終バイナリで実行）

| テスト | 結果 |
| --- | --- |
| `moon check --target native` | 0 errors |
| `moon test` 8 CI packages（assets, paint_bridge, electron, host, libnode_ffi, gpui_rs, display_list, electron_v2） | 41/41 PASS |
| `moon test -p f4ah6o/emoon/assets -p f4ah6o/emoon/paint_bridge -p f4ah6o/emoon/electron -p f4ah6o/emoon/host` | 18/18 PASS |
| `moon test -p f4ah6o/emoon/cmd/emoon` | 3/3 PASS |
| `tests/acceptance/app_dir_ipc.mjs`（汎用 IPC fixture） | PASS（3 回） |
| `tests/acceptance/app_dir_minimal.mjs` | PASS |
| `tests/acceptance/dsh_desktop_startup.mjs --runs 3` | PASS（3/3） |
| `tests/acceptance/dsh_desktop_moved_path.mjs` | PASS |
| `bash scripts/test_hosted_node_ipc.sh`（main_reply, electron_virtual_module, main_loader_ipc, main_loader_authority, preload_sandbox_isolation） | PASS |
| `bash scripts/test_owner_reply.sh` | PASS |
| `tests/acceptance/react19_v8_vertical_slice.mjs` | PASS |
| `tests/acceptance/normal_entry.mjs --minimal/--renderer/--renderer-failure` | PASS（3/3） |
| `tests/acceptance/run_suite.mjs` | PASS |
| `targets/deepseek-harness/gate2_host_ipc.mjs <emoon>` | PASS |
| `tests/acceptance/host_crash_recovery.mjs <emoon>` | PASS |
| `targets/deepseek-harness/audit_api_coverage.mjs` | PASS |
| `tests/acceptance/v8_crater_gpui_e2e.mjs` | PASS（vrtMae 0） |
| `moon run scripts/vlmkit_diff.mbtx --target native -- --self-test` | PASS |
| `moon run scripts/size_report.mbtx --target native` | PASS |
| `native/libnode_shim/build/emoon_node_smoke`（実 libnode 24.22.3） | PASS |

ログは `_work/logs/`（`dsh-ipc-final-3.log`、`app-dir-ipc-final.log`、
`dsh-ipc-moved-final.log`、`hosted-ipc-final.log`、`moon-final-phase2.log`、
`regression-phase2.log`、`regression2-phase2.log`、`regression3-phase2.log`）。

## 6. 値の範囲・認可・制限

- 認可: 本番 `--app-dir` は「現在の window と document が有効」かつ
  「`ipcMain.handle` 登録済み channel」だけ許可。`allowInvoke` 合成フックは
  ホストテスト用に従来どおり優先される。sender の同一性は Main handler が
  `event.sender` / `event.senderFrame` を見て検証できる（DSH の
  `assertSender` と汎用 fixture の別窓テストで実証）。
- 引数: JSON array のみ。channel 256、args JSON 65,536 UTF-16 code unit。
  `undefined` 要素は `null` に、関数・シンボル等は JSON 変換規則に従う。
  `Date`/Map/Set/TypedArray/transferable/循環参照は Electron の structured
  clone と同等には対応しない（循環は reject）。
- 返答: JSON で表現できる primitive / object / array / null。`undefined` は
  成功した空値として区別する。BigInt・関数・循環参照は失敗。NaN/Infinity は
  JSON により `null` になる。handler 例外の理由文字列は伝播しない。
- 64 件上限: Main 側 pending 64、native observed 64、返答 queue 64。
- `webContents.send` の一般的な通知配送、`ipcRenderer.on` への Main 起点
  イベント配送（preload の listener 登録はローカル Map のみ）、
  `webContents.reload()` の汎用実装、`loadURL` の一般描画、認証機能は今回の
  範囲外。reload 相当は `loadFile` による document 置換で検証し、破棄は
  `BrowserWindow.destroy()` で検証した。
- Main の `BrowserWindow.destroy()` は native worker の document を revoke
  して遅延返答を破棄するが、owner 側 `ManagedWindow` の pending を即座に
  消す通知はまだない（owner の `begin_document` / `discard_document` と
  worker revoke で古い返答は採用されない）。長期運用での owner pending の
  明示解放は今後の整備項目。
- embedded VFS ローダ（`cmd/emoon/main_loader.mbt`）は
  `allowRegisteredHandlers` を渡さないため、組み込み最小アプリの
  `ipcRenderer.invoke` は従来どおり未許可のまま。今回の対象は通常の
  `--app-dir` 経路。
- 診断ログは `EMOON_IPC_DIAGNOSTICS=1` のときだけ有効。要求 ID、窓、
  document、channel 名、処理段階、成功/失敗、値の型だけを出し、引数や
  戻り値の本文、トークン、API キー、個人情報は出さない。
- DSH の入力は読み取り専用で、作業ツリー外の DSH チェックアウトを変更しない。
  テスト用 profile は `_work/...` 配下に隔離し、各 run 後に一時認証ファイルを
  削除する。
