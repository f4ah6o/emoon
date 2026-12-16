import { app, BrowserWindow, ipcMain, protocol } from 'electron'
import { join } from 'node:path'

protocol.registerSchemesAsPrivileged([
  {
    scheme: 'fixture',
    privileges: {
      standard: true,
      secure: true,
      supportFetchAPI: true,
      stream: true,
    },
  },
])

const encoder = new TextEncoder()
const files = new Map()

function file(path, source, status, contentType) {
  files.set(path, {
    bytes: encoder.encode(source),
    status,
    contentType,
  })
}

file(
  '/index.html',
  '<!doctype html><html><head><meta charset="utf-8"><title>emoon Protocol Fixture</title><link rel="stylesheet" href="./assets/site.css"></head><body><div id="status">loading</div><script type="module" src="./assets/main.js"></script></body></html>',
  203,
  'text/html; charset=utf-8',
)
file('/assets/site.css', '@import "./nested.css";\n#status { width: 320px; height: 80px; background: #21262d; color: #ffffff; font: 16px sans-serif; }\n', 200, 'text/css')
file('/assets/nested.css', 'body { box-sizing: border-box; width: 320px; height: 160px; margin: 0; padding-top: 20px; background: #0d1117; color: #ffffff; }\n', 200, 'text/css')
file('/large.js', '/*' + 'x'.repeat(220000) + '*/globalThis.counter += 2', 200, 'text/javascript')
file('/unavailable.js', 'globalThis.counter = -1', 503, 'text/javascript')
file('/assets/main.js', [
  "import { staticValue } from \"./dep.js\";",
  "const status = document.getElementById(\"status\");",
  "async function boot() {",
  "  const xml = new DOMParser().parseFromString('<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 8 8\"><g id=\"icon\"/></svg>', \"image/svg+xml\")",
  "  const icon = document.importNode(xml.documentElement, true)",
  "  if (icon.ownerDocument !== document || icon.getAttribute(\"viewBox\") !== \"0 0 8 8\" || icon.querySelectorAll(\"[id]\").length !== 1) throw Error(\"SVG import failed\")",
  "  const dynamic = await import(\"./dynamic.js\");",
  "  const bytes = new Uint8Array(66).fill(23), view = bytes.subarray(1,65)",
  "  if (crypto.getRandomValues(view) !== view || bytes[0] !== 23 || bytes[65] !== 23 || view.every(x => x === 23)) throw Error(\"random range\")",
  "  crypto.getRandomValues(new Uint32Array(16384))",
  "  for (const [input, expected] of [[new Float32Array(1), \"TypeError\"], [new Uint8Array(65537), \"QuotaExceededError\"]]) {",
  "    try { crypto.getRandomValues(input); throw Error(\"unexpected success\") } catch(e) { if(e.name !== expected) throw e }",
  "  }",
  "  const graph = { data: new Uint16Array([42]) }; graph.self = graph",
  "  const cloned = structuredClone(graph)",
  "  if (cloned === graph || cloned.self !== cloned || cloned.data[0] !== 42 || cloned.data.buffer === graph.data.buffer) throw Error(\"clone graph\")",
  "  let rejected = false",
  "  try { structuredClone(() => {}) } catch { rejected = true }",
  "  if (!rejected) throw Error(\"clone swallowed exception\")",
  "  const inline = document.createElement(\"script\")",
  "  inline.textContent = \"globalThis.counter = 40\"",
  "  document.head.append(inline)",
  "  if (globalThis.counter !== 40) throw Error(\"inline not synchronous\")",
  "  const failed = document.createElement(\"script\")",
  "  failed.src = \"./unavailable.js\"",
  "  let errors = 0, loads = 0, listeners = 0, appended = false",
  "  failed.addEventListener(\"error\", () => { listeners++ })",
  "  await new Promise((resolve, reject) => {",
  "    failed.onerror = () => {",
  "      errors++",
  "      if (!appended) reject(Error(\"synchronous resource error\"))",
  "      else resolve()",
  "    }",
  "    failed.onload = () => { loads++; reject(Error(\"loaded rejected resource\")) }",
  "    document.head.append(failed)",
  "    appended = true",
  "  })",
  "  const external = document.createElement(\"script\")",
  "  external.src = \"./large.js\"",
  "  await new Promise((resolve, reject) => {",
  "    external.onload = resolve",
  "    external.onerror = reject",
  "    document.head.append(external)",
  "  })",
  "  if (globalThis.counter !== 42) throw Error(\"large script failed\")",
  "  if (errors !== 1 || listeners !== 1 || loads !== 0) throw Error(\"resource error delivery mismatch\")",
  "  const outcomes = await Promise.allSettled([",
  "    fetch(\"fixture://other/forbidden\"),",
  "    fetch(\"./forbidden\", {method: \"POST\"}),",
  "    fetch(\"./thrown\"),",
  "    fetch(\"./assets/dep.js\"),",
  "  ])",
  "  if (outcomes.slice(0,3).some(r => r.status !== \"rejected\")) throw Error(\"unexpected resource success\")",
  "  const good = outcomes[3].value",
  "  if (!good.ok || good.headers.get(\"X-Fixture-Protocol\") !== \"async-binary\" || !(await good.text()).includes(\"staticValue\")) throw Error(\"mixed resource replies\")",
  "  const missing = await fetch(\"./absent\")",
  "  if (missing.status !== 404 || await missing.text() !== \"missing\") throw Error(\"missing response\")",
  "  const result = await window.protocolProbe.probe({",
  "    staticValue,",
  "    dynamicValue: dynamic.dynamicValue,",
  "    href: location.href,",
  "    origin: location.origin,",
  "    documentURL: document.URL,",
  "  });",
  "  if (result.origin === \"fixture://fixture\" && result.url === \"fixture://fixture/index.html\") {",
  "    status.textContent = \"protocol ready\";",
  "  } else {",
  "    status.textContent = \"bad frame result\";",
  "  }",
  "}",
  "boot().catch((error) => {",
  "  status.textContent = \"renderer error\";",
  "  console.error(error);",
  "});",
  "",
].join('\n'), 200, 'text/javascript')
file('/assets/dep.js', 'export const staticValue = 42;\n', 200, 'text/javascript')
file('/assets/dynamic.js', 'export const dynamicValue = "雪";\n', 200, 'text/javascript')

app.whenReady().then(async () => {
  let forbiddenCalls = 0
  protocol.handle('fixture', async (request) => {
    await new Promise((resolve) => setTimeout(resolve, 2))
    const url = new URL(request.url)
    if (url.pathname === '/forbidden') forbiddenCalls++
    if (url.pathname === '/thrown') throw Error('fixture rejected request')
    const item = files.get(url.pathname)
    if (!item) {
      return new Response(encoder.encode('missing'), {
        status: 404,
        headers: { 'content-type': 'text/plain' },
      })
    }
    return new Response(item.bytes.slice(), {
      status: item.status,
      headers: {
        'content-type': item.contentType,
        'x-fixture-protocol': 'async-binary',
      },
    })
  })

  const win = new BrowserWindow({
    title: 'emoon Protocol Fixture',
    width: 320,
    height: 160,
    show: true,
    webPreferences: {
      preload: join(app.getAppPath(), 'preload.cjs'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
    },
  })

  ipcMain.handle('fixture:loaded', (event, trace, url) => {
    if (event.sender === win.webContents && trace === 'loading,interactive,complete' &&
        url === 'fixture://fixture/index.html') console.error('protocol-fixture-preload loaded')
  })
  ipcMain.handle('fixture:probe', (event, payload) => {
    if (forbiddenCalls) throw Error('forbidden request reached Main')
    if (event.sender !== win.webContents) throw Error('sender mismatch')
    const frame = event.senderFrame
    if (!frame || frame.url !== 'fixture://fixture/index.html' || frame.origin !== 'fixture://fixture') {
      throw Error('senderFrame mismatch')
    }
    if (!payload || payload.staticValue !== 42 || payload.dynamicValue !== '雪' ||
        payload.href !== 'fixture://fixture/index.html' ||
        payload.origin !== 'fixture://fixture' ||
        payload.documentURL !== 'fixture://fixture/index.html') {
      throw Error('renderer payload mismatch')
    }
    console.error('protocol-fixture-renderer ready')
    return { url: frame.url, origin: frame.origin }
  })

  try {
    await win.loadURL('fixture://fixture/index.html')
  } catch (error) {
    console.error(error)
    app.exit(1)
  }
})
