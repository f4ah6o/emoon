import { randomBytes, createHash } from 'node:crypto'
import { spawn, execFileSync } from 'node:child_process'
import { mkdirSync, mkdtempSync, writeFileSync, rmSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { tmpdir } from 'node:os'
import { setTimeout as delay } from 'node:timers/promises'
import { PNG } from 'pngjs'

export const digest = (bytes) => createHash('sha256').update(bytes).digest('hex')
export async function until(label, timeout, attempt, ms = 60) {
  const end = performance.now() + timeout
  do {
    const value = await attempt()
    if (value) return value
    await delay(ms)
  } while (performance.now() < end)
  throw Error('Timed out waiting for ' + label)
}

// Mid-run masks are not just a scoring preference. Redact before calculating
// stability, hashing or writing images. Never save the unmasked XWD stream.
export function decodeXwd(data, [width, height], masks = []) {
  const word = (offset) => data.readUInt32BE(offset)
  if (
    data.length < 100 ||
    word(0) < 100 ||
    word(4) !== 7 ||
    word(8) !== 2 ||
    word(16) !== width ||
    word(20) !== height ||
    word(24) !== 0 ||
    word(28) !== 0 ||
    word(44) !== 32 ||
    word(56) !== 0xff0000 ||
    word(60) !== 0xff00 ||
    word(64) !== 0xff
  )
    throw Error('Unexpected XWD format or viewport')
  const start = word(0) + word(76) * 12,
    stride = word(48)
  if (stride < width * 4 || start + stride * height > data.length) throw Error('Truncated XWD frame')
  const png = new PNG({ width, height })
  for (let y = 0; y < height; y++) {
    for (let x = 0, i = 4 * y * width, j = start + stride * y; x < width; x++, i += 4, j += 4) {
      png.data[i] = data[j + 2]
      png.data[i + 1] = data[j + 1]
      png.data[i + 2] = data[j]
      png.data[i + 3] = 255
    }
  }
  for (const [x, y, w, h] of masks)
    for (let row = y; row < y + h; row++)
      png.data.fill(Buffer.from([112, 117, 127, 255]), (row * width + x) * 4, (row * width + x + w) * 4)
  return png
}

export function profile(home, locale, libraryDir) {
  for (const dir of ['Documents', 'config', 'run', 'tmp', 'data', 'state', 'cache', 'userdata'])
    mkdirSync(join(home, dir), { recursive: true, mode: 0o700 })
  writeFileSync(join(home, 'config/user-dirs.dirs'), 'XDG_DOCUMENTS_DIR="$HOME/Documents"\n')
  return {
    PATH: dirname(process.execPath) + ':/usr/bin:/bin',
    HOME: home,
    LANG: locale,
    LC_ALL: locale,
    TZ: 'UTC',
    TMPDIR: join(home, 'tmp'),
    XDG_RUNTIME_DIR: join(home, 'run'),
    XDG_CONFIG_HOME: join(home, 'config'),
    XDG_DATA_HOME: join(home, 'data'),
    XDG_STATE_HOME: join(home, 'state'),
    XDG_CACHE_HOME: join(home, 'cache'),
    EMOON_USER_DATA_DIR: join(home, 'userdata'),
    EMOON_COLOR_SCHEME: 'light',
    LIBGL_ALWAYS_SOFTWARE: '1',
    ...(libraryDir ? { LD_LIBRARY_PATH: libraryDir } : {}),
  }
}

function signalGroup(child, signal) {
  if (!child.pid) return
  try {
    process.kill(-child.pid, signal)
  } catch (e) {
    if (e.code !== 'ESRCH') throw e
  }
}
export async function stopGroup(child) {
  signalGroup(child, 'SIGTERM')
  await delay(120)
  signalGroup(child, 'SIGKILL')
}

export async function withDisplay(scenario, libraryDir, fn) {
  const home = mkdtempSync(join(tmpdir(), 'emoon-pair-'))
  let server
  try {
    const env = profile(home, scenario.locale, libraryDir)
    const auth = (env.XAUTHORITY = join(home, 'auth'))
    writeFileSync(auth, '', { mode: 0o600 })
    // The server reads the cookie before choosing a display. Add a second
    // entry for clients after -displayfd reports the actual display number.
    const cookie = randomBytes(16).toString('hex')
    const addCookie = (display) =>
      execFileSync('xauth', ['-q', '-f', auth, 'source', '-'], {
        input: 'add ' + display + ' . ' + cookie + '\n',
        timeout: 4000,
        stdio: 'pipe',
      })
    addCookie(':0')
    const screen = [0, 1].map((i) => Math.max(...scenario.steps.map((s) => s.size[i])) + 128)
    let display = '',
      failure
    const tools = {
      PATH: process.env.PATH,
      LD_LIBRARY_PATH: process.env.LD_LIBRARY_PATH,
      HOME: home,
      LANG: 'C',
      XAUTHORITY: auth,
    }
    server = spawn(
      'Xvfb',
      [
        '-displayfd',
        '1',
        '-auth',
        auth,
        '-nolisten',
        'tcp',
        '-noreset',
        '-dpi',
        '96',
        '-screen',
        '0',
        screen.join('x') + 'x24',
      ],
      { detached: true, cwd: home, env: tools, stdio: ['ignore', 'pipe', 'ignore'] },
    )
    server.on('error', (e) => {
      failure = e
    })
    server.stdout.on('data', (d) => {
      display += d
    })
    await until('Xvfb', 10000, () => {
      if (failure) throw failure
      if (server.exitCode !== null || server.signalCode) throw Error('Xvfb exited at startup')
      return /^\d+\n$/.test(display)
    })
    tools.DISPLAY = env.DISPLAY = ':' + display.trim()
    addCookie(env.DISPLAY)
    function tool(file, args, input) {
      try {
        return execFileSync(file, args, {
          input,
          cwd: home,
          env: tools,
          stdio: 'pipe',
          timeout: 5000,
          maxBuffer: 40 << 20,
        })
      } catch (e) {
        if (e.code === 'ENOENT') throw Error(file + ' is not installed')
        if (file === 'xdotool' && args[0] === 'search' && e.status === 1) return Buffer.alloc(0)
        throw Error(file + ' failed (' + (e.code ?? e.status ?? e.signal) + ')')
      }
    }
    const x = (...args) => tool('xdotool', args.map(String)).toString().trim()
    const geometry = (id) => {
      const attrs = Object.fromEntries(
        x('getwindowgeometry', '--shell', id)
          .split('\n')
          .map((line) => line.split('=')),
      )
      return [Number(attrs.WIDTH), Number(attrs.HEIGHT)]
    }
    const find = (pid, size) => {
      const ids = x('search', '--onlyvisible', '--pid', pid).split('\n').filter(Boolean)
      const matches = ids.filter((id) => {
        try {
          return geometry(id).every((n, i) => n === size[i])
        } catch {
          return false
        } // closed between requests
      })
      if (matches.length > 1) throw Error('Ambiguous X11 windows at ' + size.join('x'))
      return matches[0]
    }
    const frame = (id, step) => decodeXwd(tool('xwd', ['-silent', '-id', String(id)]), step.size, step.masks)
    const focus = (id) => x('windowraise', id, 'windowfocus', id)
    const move = (id, point) => x('mousemove', '--window', id, ...point)
    x('mousemove', 1, 1)
    const type = (text) => tool('xdotool', ['type', '--delay', '90', '--file', '-'], text)
    return await fn({ env, home, x, geometry, find, focus, move, frame, type })
  } finally {
    try {
      if (server) await stopGroup(server)
    } finally {
      rmSync(home, { recursive: true, force: true, maxRetries: 4 })
    }
  }
}
