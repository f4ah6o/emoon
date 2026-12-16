# Main → Renderer 通知と DSH「Set Up Later」境界の実装・実証（第3段階）

## 1. 結論

第1・2段階で作った通常の `emoon --app-dir` 経路に、Main から renderer への
一方向・非同期の `webContents.send(channel, ...args)` 通知を実装した。
Main の送信は待ち合わせも Main の再入も行わず、送信時点の値をコピーして
document generation と送信順を保ったまま owner へ届ける。owner は live な
document を再確認してから preload realm の listener を呼び、renderer の DOM を
再描画する。listener がない通知は未配信として扱い、invoke の戻り値で通知を
代用しない。

判定は次のとおり。

| 判定 | 結果 |
| --- | --- |
| A. DSH に依存しない最小アプリで通知を送受信し、画面へ反映できる | **合格**。7 種の通知契約・負荷・文書差し替え・連続破棄を 3 回連続で実 X11 画素まで確認した。 |
| B. DSH の実クリックから preload 要求 → Main の skip handler → 実際のナビゲーション要求までを追跡し、各段階を記録する | **合格**。Set Up Later の実クリック 1 回、skip handler の完了、文書・窓・通知送信の各段階を記録した。ナビゲーション要求は起動時の既存 `loadURL` を DSH が再利用しており、その因果関係をソースとログの両方で確認した。 |
| C. DSH の実通知を受信し、Workspace を描画する | **未達（境界で停止）**。`dsh-desktop:enter-workspace` は Main から送信されたが、Main 窓には document も preload もなく、`reason=not-sent` で破棄された。受信・描画は未観測であり、到達したとは扱わない。最初の未実装境界は `loadURL`。 |

第3段階の実行バイナリと入力は次のとおり。DSH の入力は変更していない。

| 項目 | 値 |
| --- | --- |
| 実行バイナリ | `_build/native/release/build/cmd/emoon/emoon.exe` |
| サイズ | 163,945,280 bytes |
| SHA-256 | `12d8aae917cc1d689c221c7d9cc93788b3b01251eecfbbee5f409a8642dcdfb8` |
| DSH Desktop | `0.3.0-rc.2`、`apps/desktop/lib/main.js` SHA-256 `e82fe64425f60a1450b6cb69c2f62b79e54fdc1815350e53c4378d515187ab80` |
| DSH 入力 | 1,165 ファイル、変更なし（各実行後に照合） |
| 汎用最小アプリ入力 | 11 ファイル、SHA-256 `3bd39ee17c08606ffc6655f08f124da8a9318dfe88532a801c59d0c1e91b3f5b`、変更なし |
| 汎用最小アプリ結果 | `_work/notify-fixture-final/results.json`（3 runs） |
| DSH 標準配置結果 | `_work/dsh-desktop-notify-verify/results.json`（3 runs） |
| DSH 別配置結果 | `_work/dsh-desktop-moved-notify-verify/results.json`（1 run） |

実 API キー・ログイン・外部送信は行っていない。診断ログには window / document /
request / send_id / channel 名と件数だけを出し、通知値・戻り値本文は出さない。
最小アプリのテストは、送信した payload の値（`ping`、`alpha`）が stdout / stderr に
現れないことも確認している。

## 2. 実装した経路

### 2.1 Main（`electron_v2/electron_module_js.mbt`、`cmd/emoon/main_loader_dir.mbt`）

- `webContents.send(channel, ...args)` を追加した。channel は文字列で 256 UTF-16
  code unit 以下、`JSON.stringify(args)` は成功し 65,536 UTF-16 code unit 以下で
  なければならない。違反は `TypeError` で、`main-send-failed` に
  `reason=channel|serialize|size` を出す。BigInt・循環参照・長すぎる値は送信しない。
- 送信ごとに Main 側の `send_id` を採番し、`{ id, generation, channel, argsJson }`
  を窓ごとの queue に積む。窓ごとの queue 上限は 64 件で、超えた分は
  `main-send-overflow` として破棄する。queue は microtask で flush し、送信時点の
  値コピーを使う。送信は待ち合わせず、Main handler の完了を遅らせない。
- flush 時に現在の document generation を再確認し、変わっていれば
  `main-send-drop ... reason=stale-document` で破棄する。`hostBridge.onIpcSend`
  がある経路では native の `__emoonSendIpc(window, channel, argsJson, sendId)` を
  呼び、`true` のときだけ受理とする。受理できなければ
  `reason=not-sent` で破棄する。
- `BrowserWindow.destroy()` は window を削除する前に `hostBridge.onWindowDestroyed`
  を呼ぶ。`loadURL(url)` は document を `invalidate()` し、URL の origin と path
  だけを `navigation-request` に記録する（query / hash は出さない）。
  `hostBridge.onLoadURL` が false を返した場合は `navigation-done ... ok=false`
  として reject する。成功した `navigation-done ... ok=true` は実 document の
  commit を意味する場合だけ出す。
- 通常の `--app-dir` loader は `__emoonSendIpc` を Main global から回収し、
  `onIpcSend` を native 呼び出しへ、`onWindowDestroyed` を destroy 要求へ接続した。
  `onLoadURL` は現段階では文書を取得できないため
  `Error.code = 'ERR_ABORTED'` の reject を返す。これは「成功」ではなく
  `navigation-done ok=false` の中断であり、`did-finish-load` もダミー文書も
  生成しない。DSH 固有の分岐や識別子はランタイムに入れていない。

### 2.2 Native worker（`native/libnode_shim/src/emoon_node_shim.cpp`、`include/emoon_node_shim.h`）

- `WindowCalls::enqueue_notification(window, channel, args, send_id)` は worker 上で
  window の document token を確認し、channel 256 UTF-16・args 65,536 以下・
  UTF-8 として妥当であることを確認してから、上限 256 件の通知 queue に積む。
  未文書・不正値・容量超過は `false` を返す。
- `send_ipc` global は `args[0]` を window、`args[1]` / `args[2]` を channel / argsJson、
  `args[3]` を send_id として検証し、`enqueue_notification` を呼ぶ。
- owner wait ループは同期 request がなければ通知 queue を 1 件 pop し、lock を解放して
  `EmoonNotificationDispatch(context, window, document, send_id, channel, args)` を
  呼ぶ。dispatch 中と同じく `current_load` は null にして owner callback からの
  Main 再入を防ぐ。callback 失敗は既存の `callback_failed` 経路に乗る。
- 文書差し替え・window 破棄・worker 終了で通知 queue と pending invoke を破棄する。
  owner は通知ごとに live な document token を再確認する。

### 2.3 Owner / preload（`cmd/emoon/ipc_host.mbt`、`preload.mbt`、`window_host.mbt`、`main.mbt`）

- owner は `ipc_handle_notification` で window の存在と document token を照合し、
  古い document・消えた window の通知を `ipc notify-drop ... reason=window-gone|stale-document`
  で破棄する。一致したら preload realm で `__emoonDeliverIpc(channel, argsJson,
  windowId, sendId)` を評価する。
- preload は `ipcRenderer.on` / `once` / `off` / `removeListener` /
  `removeAllListeners` を channel ごとの listener 列で実装した。`once` は実行前に
  live な列から外し、`removeListener` は一致する 1 件だけを後ろから外す。
  `removeAllListeners(channel)` はその channel、引数なしは全 channel を消す。
  listener へは `{ senderId, ports: [] }` を freeze した最小 event と、送信時点の
  値コピーを引数として渡す。renderer から Node や生の IPC は見えない。
- listener の例外は件数として記録し、他の listener や後続通知を止めない。
  実行後は isolate の microtask を進め、実際に配送された listener 数と例外数を
  `__emoonTakeIpcNotifyOutcomes()` で回収する。診断は
  `ipc notify-delivered window=... document=... send_id=... channel=... listeners=... errors=...`
  だけを出し、DOM を `sync_renderer_dom` で更新する。
- document 差し替え開始時と window 破棄時に、owner の pending invoke を明示的に
  解放し、`ipc pending-release window=... reason=document-replacement|destroy
  before=... after=... windows=... total=...` を記録する。差し替え後は旧 document の
  通知を新 document に届けない。閉じた Welcome の invoke Promise の充足は要求しない。
- `dispatch_window` に `destroy` 要求を追加し、Main の `BrowserWindow.destroy()` から
  owner window を実際に破棄する。load 開始時は旧 document の pending を解放する。

### 2.4 通知の順序・コピー・失敗時の扱い

- 同じ窓・同じ document への `send` は Main の flush 順（send_id 昇順）で native
  queue に入り、owner は FIFO で配送する。別窓の相対順は保証しない。
- invoke の返答と通知の相対順は保証しない。owner は待ち中の request / reply を優先して
  処理するため、テストは listener の登録完了を待ってから送信する。
- `webContents.send` は構造化クローンではなく JSON コピーである。送信時点の値が
  固定され、送信後のオブジェクト変更は影響しない。BigInt・循環参照・関数などを含む
  JSON 化不能値は `TypeError`、長すぎる値も `TypeError` になる。配列の `undefined`
  など JSON の規則で落ちる値は JSON の結果になる。
- listener がない・window がない・document token が古い・queue が満杯の場合は、
  Main の `main-send-drop`、owner の `ipc notify-drop`、または preload の
  `listeners=0` として観測できる。成功したように見せる代替イベントは出さない。

## 3. A: DSH 非依存の最小アプリ検証

フィクスチャは `tests/fixtures/app-dir-notify/`、テストは
`tests/acceptance/app_dir_notify.mjs`。実 X11 上で 520x260 の主窓と 260x160 の副窓を
起動し、preload の `ipcRenderer` 購読契約と renderer の描画を、実クリック 1 回
（Replace）を含めて確認する。

再現コマンド:

```sh
ROOT=$(pwd -P)
DISPLAY=:10.0 TMPDIR="$ROOT/_work/tmp" \
  node tests/acceptance/app_dir_notify.mjs \
    --binary "$ROOT/_build/native/release/build/cmd/emoon/emoon.exe" \
    --out "$ROOT/_work/notify-fixture-final" --runs 3
```

3 回とも同じ結果だった（`_work/logs/notify-fixture-final-3d.log`）。

| 項目 | 3 回共通の値 |
| --- | --- |
| 7 個の状態 div | すべて `[31, 111, 235]`（合格色） |
| 初期 main-send / notify-delivered | 96 / 96（全件対応、重複なし、window ごとに send_id 昇順） |
| late subscription の受信数 | send 0 / send 1（登録前は `listeners=0`、登録後は 1） |
| basic の各 listener 数 | `[2, 1, 1]`（重複登録、値コピー、複数引数、送信後の変更） |
| on/once/off/removeListener/removeAllListeners | 各段階で期待した listener 数と受信数。removeAll 後も `notify:done` を再登録して完了 |
| 副窓と主窓の同一 channel | 副窓 2 件、主窓 1 件。送信順・内容とも一致 |
| queue 上限 | accepted 64、`main-send-overflow` 6（70 send 中、容量 64） |
| 送信不能値 | 4 件（BigInt、循環参照、65,537 文字、空 channel）で `main-send-failed`、`notify:bad` の受信 0 |
| listener 例外 | 4 件を `errors=4` で記録し、後続の `notify:errors` は受信 |
| interleave | 通知中の echo invoke が返答し、`notify:echo-reply` を受信 |
| 繰り返し破棄 | window 2（副窓）、3、4、5（churn）で `before=1 after=0 windows=1`。各破棄で `total=1`（主窓の実行中 invoke 分）に戻り、累積しない。文書差し替え時は `before=2 after=0 total=0 windows=1` |
| 文書差し替え | 旧 document `8` の pending 2 件を解放、古い通知 20 件中 19 件を `stale-document` で破棄、新 document `38` への誤配信 0。`notify:post-replace` は 1 件受信、`renderer-replaced.js` と Replace 後の画素（`[31, 111, 235]`）を確認 |
| 操作回数 | Replace のクリックは 1 回だけ。入力 11 ファイルは不変。終了はテストからの SIGTERM、強制 kill なし、残存プロセスなし |

主な証跡は `_work/notify-fixture-final/run-{1,2,3}/initial.png`、
`replaced.png`、`stdout.log`、`stderr.log`、`results.json`。

## 4. B / C: 無改造 DSH での実操作と境界

### 4.1 実行

DSH の読み取り専用コピーを `--app-dir` に渡し、隔離 HOME / TMPDIR / XDG / userData、
`DSH_PRODUCT_ANALYTICS_OTLP_URL=http://127.0.0.1:9/v1/logs`、
`DSH_TELEMETRY_DISABLED=1` の環境で実行した。

```sh
ROOT=$(pwd -P)
DISPLAY=:10.0 TMPDIR="$ROOT/_work/tmp" \
  node tests/acceptance/dsh_desktop_startup.mjs \
    --binary "$ROOT/_build/native/release/build/cmd/emoon/emoon.exe" \
    --app-dir "$ROOT/../../deepseek-harness/.worktrees/latest/apps/desktop" \
    --dsh-root "$ROOT/../../deepseek-harness/.worktrees/latest" \
    --out "$ROOT/_work/dsh-desktop-notify-verify" --runs 3
```

結果は `_work/logs/dsh-notify-final-3b.log`、`_work/dsh-desktop-notify-verify/results.json`。

### 4.2 起動ナビゲーションと既存要求の再利用

DSH は起動時に `reconcileBackend` から `navigateMain(applicationUrl)` を呼び
（`apps/desktop/src/main.ts:713-725`、同 `:714`）、その Promise の後で backend を
起動して Welcome を表示する。本ランタイムの `loadURL` は文書を commit できないため、
`navigation-done window=1 generation=1 kind=loadURL ok=false code="ERR_ABORTED"` を
記録して reject する。DSH の `navigateMain` は `ERR_ABORTED` を中断として扱って
Promise を完了させる（同 `:531-544`）。`did-finish-load` は出さず、ダミー文書も
作らない。

「Set Up Later」のクリック後、DSH の `enterWorkspace` は
`await navigateMain(applicationUrl)` を呼ぶ（同 `:1469-1484`）。`navigateMain` は
同じ window と同じ URL の既存 `navigation` が残っていればその Promise を再利用する
（同 `:534`）。したがって新しい `loadURL` 要求は発生しない。

実行ログで確認した因果関係は次の順序である。

1. 起動時、window 1 / `dsh-app://app` / path `/` の `navigation-request` が 1 件だけ出る。
2. 直後に同じ window の `navigation-done ok=false code="ERR_ABORTED"` が出る。
3. その後、Welcome の `takeNotice` と `analyticsEnabled` の invoke が完了する。
4. 実クリック 1 回で `skip-key` が反応し、`dsh-welcome:skip` の Main handler が始まる。
5. handler 中に Main 窓が 1280x820 で表示され、Welcome window 2 が破棄され、
   pending 1 件が `pending-release window=2 reason=destroy before=1 after=0 windows=1 total=0`
   で解放される。
6. 同じ handler から `dsh-desktop:enter-workspace` が Main 窓へ送信され、
   `main-send-drop ... reason=not-sent` で破棄される。通知の受信ログは出ない。
7. handler は DSH の `enterWorkspace` が `ERR_ABORTED` を中断として扱ったため
   `ok=true type=undefined` で完了する。閉じた Welcome の preload Promise は
   settle せず、reply も出ない（テストはこれを許容し、要求しない）。

これはワークスペース到達の成功ではない。`navigation` は中断し、Main 窓の
document / preload / renderer は一度も実行されていない。workspace 到達フラグは
`false`、最初の未実装境界は `loadURL` と記録した。

### 4.3 DSH の実通知

DSH の実通知は 3 回とも次のように観測された（`dsMainSends` / `dsSendDrops` /
`dsNotifications`）。

| 通知 | 送信 | 結果 |
| --- | --- | --- |
| `dsh-desktop:updates-presentation` → Main 窓（window 1） | 1 件 | 文書がないため `main-send-drop reason=not-sent`。受信ログなし。 |
| `dsh-desktop:updates-presentation` → Welcome（window 2） | 1 件 | preload へ配送。`listeners=0 errors=0`（Welcome はこの channel を購読していない）。 |
| `dsh-desktop:enter-workspace` → Main 窓（window 1） | 1 件 | 文書がないため `main-send-drop reason=not-sent`。受信ログなし。 |

有効な購読先がない通知は欠落とみなさない。Welcome の購読がないことは
listener 数 0 で確認でき、Main 窓には document / preload がないため購読先自体が
存在しない。逆に、購読済みの Welcome に対する `dsh-welcome:take-notice` などは
第2段階どおり全件往復し、`notifyDrops` は 0、listener 例外も 0 だった。

C は未達である。`dsh-desktop:enter-workspace` の送信までは実 DSH の経路で起きたが、
受信・DOM 反映・Workspace 描画は起きていない。

### 4.4 3 回実行と別配置の結果

| 項目 | 標準配置 3 回（各回同じ） | 別配置 1 回 |
| --- | --- | --- |
| Welcome 600x700 RGBA SHA-256 | `02116879256611695a3f10370b949bad3d147d223f5d6b2d9bc10b3f741e0c8b` | 同じ |
| API Key 画面 RGBA SHA-256 | `29722bb71458a563a2b5255b80c13206a460f38f0786d4901401014019eebb90` | 同じ |
| Main 窓 1280x820 RGBA SHA-256 | `525a169c5855dd2d139055c631fb85fb2d9df77b5340dbe214c6d7d89420fcba` | 同じ |
| クリック | Add API Key 2、Back 1、Set Up Later 1（各 1 回だけ） | 同じ |
| takeNotice / analyticsEnabled | 1 件 / 3 件、mode は load / live。handler と preload の型が一致 | 同じ |
| IPC stages | 8、verified 8、skip 1、expectedUnsettled 1、failures 0、drops 0、stageFailures 0 | 同じ |
| navigation | request 1、done 1（ok=false, `ERR_ABORTED`）、reused true、workspaceReached false | 同じ |
| 窓 | skip 後は Main 窓 1 つ（1280x820）。Welcome は破棄、pending release 済み | 同じ |
| 通知 | Main 送信 3、送信破棄 2（Main 窓のみ）、配送 1（Welcome、listeners=0） | 同じ |
| 入力・終了 | 1,165 ファイル不変、テスト起点の SIGTERM、強制 kill なし、host 残存 0 | 同じ |

別配置コマンド:

```sh
ROOT=$(pwd -P)
DISPLAY=:10.0 TMPDIR="$ROOT/_work/tmp" \
  node tests/acceptance/dsh_desktop_moved_path.mjs \
    --binary "$ROOT/_build/native/release/build/cmd/emoon/emoon.exe" \
    --app-dir "$ROOT/../../deepseek-harness/.worktrees/latest/apps/desktop" \
    --dsh-root "$ROOT/../../deepseek-harness/.worktrees/latest" \
    --out "$ROOT/_work/dsh-desktop-moved-notify-verify" \
    --reference-out "$ROOT/_work/dsh-desktop-notify-verify"
```

別配置の結果は `_work/dsh-desktop-moved-notify-verify/results.json` と
`_work/logs/dsh-notify-moved-final.log`。入力の同一性、クリック数、stages、
通知一覧、画面ハッシュ、pending release、終了状態が標準配置と一致した。

## 5. 回帰確認

最終バイナリで次を完了した（ログは `_work/logs/`）。

| 確認 | 結果 |
| --- | --- |
| `moon check --target native` | 0 errors |
| `moon test --target native`（`assets` ほか 8 パッケージ、`cmd/emoon`） | 41 + 3 件すべて合格 |
| `scripts/test_hosted_node_ipc.sh` | PASS（document revocation、createRequire/ESM、preload sandbox を含む） |
| `scripts/test_owner_reply.sh` | PASS（1 件） |
| `tests/acceptance/app_dir_ipc.mjs` | PASS（第2段階フィクスチャ） |
| `tests/acceptance/app_dir_minimal.mjs` | PASS |
| `tests/acceptance/normal_entry.mjs` の minimal / renderer / renderer-failure | すべて PASS |
| `tests/acceptance/run_suite.mjs` | PASS |
| `targets/deepseek-harness/gate2_host_ipc.mjs` | PASS |
| `tests/acceptance/host_crash_recovery.mjs` | PASS |
| `targets/deepseek-harness/audit_api_coverage.mjs` | PASS |
| `tests/acceptance/v8_crater_gpui_e2e.mjs` | PASS（`moon` を PATH に含めた環境で実行） |
| `scripts/vlmkit_diff.mbtx --self-test` | PASS |
| `scripts/size_report.mbtx` | 成功（バイナリ 163,945,280 bytes、stripped 113,679,184 bytes） |
| `native/libnode_shim/build/emoon_node_smoke` | PASS |

## 6. 制限と未実装

- `loadURL` は文書を取得・commit しない。現段階では `ERR_ABORTED` で中断し、
  HTTP ナビゲーション、カスタムスキームの文書取得、Workspace の描画は次段階。
  既存 document の再読み込みも未対応である。
- `webContents.send` の値は JSON コピーであり、Electron の構造化クローン全体では
  ない。Date / Map / Set / ArrayBuffer / 転送オブジェクトは特別扱いしない。
- 通知値は channel 256 UTF-16、JSON 65,536 UTF-16、Main 窓ごとの queue 64 件、
  native queue 256 件に制限される。上限超過は例外または破棄で、再送しない。
- listener がない通知、古い document、消えた window、queue 満杯の通知は配信されない。
  listener のないことをエラーにしない。invoke の戻り値で通知を代用しない。
- 同じ窓の通知は送信順、別窓間・invoke 返答との相対順は保証しない。listener 登録の
  完了はアプリ側で待つ必要がある。
- `ipcRenderer.send` の renderer → Main 一方向送信はまだ実装していない。
  renderer に Node / 生 IPC / 内部配送関数は公開していない。
- 通知の配送は X11 の実クリックと実画面で確認したが、テストのクリックは共有
  ディスプレイ上のウィンドウ安定・フォーカス・ポインタ位置を確認して 1 回だけ
  実行する。位置合わせは再試行するが、クリックの再送はしない。失敗時は非ゼロ終了する。

## 7. 検証中に修正した不具合と注意

- 通知コールバックの初回実装で、reply 用 C context を `NotifyPumpHandler*` に
  キャストして読む箇所と `PumpReplyHandler` のレイアウトが食い違い、reply を通知
  wrapper に渡して SIGSEGV していた。`NotifyPumpHandler` の先頭に
  `PumpReplyHandler` を埋め込み、window / reply / pump / notification の全 callback が
  同じ context レイアウトを共有するよう修正した。
- Set Up Later の検証初期方針では `loadURL` を
  `EMOON_UNIMPLEMENTED_API` で reject させていた。しかし DSH は起動時に
  `reconcileBackend` で `loadURL` を待つため、起動が失敗して Welcome へ到達できず、
  実クリックの検証ができなかった。文書を commit しないという意味を変えずに、
  Electron/Chromium の標準的な中断コード `ERR_ABORTED` を返すようにし、
  `navigation-done ok=false` を記録した。これにより DSH は起動を継続し、skip は
  既存ナビゲーションを再利用して、文書のない Main 窓表示と通知送信まで進む。
  到達扱いにはしていない。
- 共有 X11 ディスプレイでクリックが 1 回だけ root に落ちる事象があったため、
  クリック前に `xwininfo` のクライアント原点と `getmouselocation` の絶対座標が
  一致することを確認し、`windowraise` とクリックを同じ xdotool 接続で送るよう
  テストを強化した。クリック自体は再送しない。最終の 3 回実行・別配置・最小アプリ
  3 回はすべて成功している。

## 8. 成果物

- 実装: `electron_v2/electron_module_js.mbt`、`electron_v2/electron_api.mbt`、
  `cmd/emoon/preload.mbt`、`cmd/emoon/ipc_host.mbt`、`cmd/emoon/window_host.mbt`、
  `cmd/emoon/main.mbt`、`cmd/emoon/main_loader.mbt`、`cmd/emoon/main_loader_dir.mbt`、
  `libnode_ffi/ffi.mbt`、`libnode_ffi/emoon_node_ffi_stub.c`、
  `native/libnode_shim/include/emoon_node_shim.h`、
  `native/libnode_shim/src/emoon_node_shim.cpp`
- テスト: `tests/fixtures/app-dir-notify/`、`tests/acceptance/app_dir_notify.mjs`、
  `tests/acceptance/dsh_desktop_startup.mjs`、`tests/acceptance/dsh_desktop_moved_path.mjs`
- 結果: `_work/notify-fixture-final/results.json`、
  `_work/dsh-desktop-notify-verify/results.json`、
  `_work/dsh-desktop-moved-notify-verify/results.json`
- ログ: `_work/logs/notify-fixture-final-3d.log`、
  `_work/logs/dsh-notify-final-3b.log`、`_work/logs/dsh-notify-moved-final.log`、
  `_work/logs/regression-phase3-moon.log`、`_work/logs/regression-phase3-node.log`、
  `_work/logs/regression-phase3-node2.log`、`_work/logs/hosted-ipc-phase3.log`、
  `_work/logs/owner-reply-phase3.log`、`_work/logs/vlmkit-diff-phase3.log`
