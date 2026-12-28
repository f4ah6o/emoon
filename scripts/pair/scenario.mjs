// This file is also used when re-scoring a trace from disk. Scenarios are
// data only. Never interpret shell commands or JavaScript from a scenario.
import { readFileSync } from 'node:fs'

const invalid = (message) => {
  throw new Error('Scenario: ' + message)
}
function requireThat(ok, message) {
  if (!ok) invalid(message)
}
const list = (v, n) => Array.isArray(v) && v.length === n
const finite = (n, min, max) => Number.isFinite(n) && n >= min && n <= max
const integer = (n, min, max) => Number.isInteger(n) && finite(n, min, max)
const name = (v) => typeof v === 'string' && /^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$/.test(v) && !(v in Object.prototype)
const size = (v) => list(v, 2) && integer(v[0], 32, 3840) && integer(v[1], 32, 2160)
const string = (v) => typeof v === 'string' && v.length > 0 && v.length <= 512 && !v.includes('\0')
function keys(obj, allowed, where) {
  requireThat(obj && typeof obj === 'object' && !Array.isArray(obj), where + ' must be an object')
  for (const k of Object.keys(obj)) requireThat(allowed.includes(k), where + ': unknown field ' + k)
}
function dictionary(obj, where) {
  requireThat(
    obj && typeof obj === 'object' && !Array.isArray(obj) && Object.keys(obj).length,
    where + ' must be a non-empty object',
  )
  for (const k of Object.keys(obj)) requireThat(name(k), where + ': bad name ' + k)
}

function checkAction(a, prev, step) {
  const label = 'action at ' + step.id
  if (!prev) return requireThat(a === undefined, 'first step must just observe')
  requireThat(a && typeof a.type === 'string', label + ' is required')
  switch (a.type) {
    case 'click':
    case 'move':
    case 'wheel': {
      const wheel = a.type === 'wheel'
      keys(a, ['type', 'target', 'aim', 'at', ...(wheel ? ['direction', 'ticks'] : [])], label)
      requireThat((a.target === undefined) !== (a.at === undefined), label + ' requires either target or at')
      if (a.target !== undefined) {
        requireThat(prev.observe.includes(a.target), label + ' target must be observed in the previous step')
        requireThat(
          a.aim === undefined || ['reference', 'local'].includes(a.aim),
          label + ' aim must be reference or local',
        )
      } else {
        requireThat(
          a.aim === undefined && list(a.at, 2) && a.at.every((n, i) => integer(n, 0, prev.size[i] - 1)),
          label + ' point outside previous viewport',
        )
      }
      if (wheel) {
        requireThat(
          ['up', 'down', 'left', 'right'].includes(a.direction) && integer(a.ticks, 1, 40),
          label + ' needs direction and 1..40 ticks',
        )
        requireThat(step.window === prev.window, label + ' cannot change windows')
      }
      break
    }
    case 'key':
      keys(a, ['type', 'key'], label)
      requireThat(
        string(a.key) && /^(?:(?:ctrl|shift|alt|super)\+){0,4}[A-Za-z0-9_]+$/.test(a.key),
        label + ' must be a single X11 key chord',
      )
      break
    case 'type':
      keys(a, ['type', 'text'], label)
      requireThat(string(a.text) && /^[\x20-\x7e]+$/.test(a.text), label + ' requires printable ASCII')
      break
    case 'resize':
      keys(a, ['type', 'size'], label)
      requireThat(size(a.size) && prev.window === step.window, label + ' needs a valid size on the same window')
      break
    case 'observe':
      keys(a, ['type'], label)
      break
    default:
      invalid(label + ' has unknown type ' + a.type)
  }
}

export function validate(input) {
  const s = structuredClone(input)
  keys(s, ['schema', 'name', 'locale', 'thresholds', 'settle', 'windows', 'probes', 'steps'], 'scenario')
  requireThat(s.schema === 1 && string(s.name), 'expected schema 1 and a name')
  if (s.locale === undefined) s.locale = 'en_US.UTF-8'
  requireThat(
    typeof s.locale === 'string' && /^[a-z]{2}_[A-Z]{2}\.UTF-8$/.test(s.locale),
    'expected e.g. ja_JP.UTF-8',
  )
  if (s.thresholds === undefined) s.thresholds = {}
  const limits = { channel: 16, pixelRatio: 0.03, layout: 2, motion: 1 }
  keys(s.thresholds, Object.keys(limits), 'thresholds')
  const t = (s.thresholds = { ...limits, ...s.thresholds })
  requireThat(
    integer(t.channel, 0, 255) &&
      finite(t.pixelRatio, 0, 1) &&
      finite(t.layout, 0, 4096) &&
      finite(t.motion, 0, 4096),
    'invalid thresholds',
  )
  if (s.settle === undefined) s.settle = {}
  const defaults = { samples: 3, intervalMs: 110, timeoutMs: 30000 }
  keys(s.settle, Object.keys(defaults), 'settle')
  const p = (s.settle = { ...defaults, ...s.settle })
  requireThat(
    integer(p.samples, 2, 20) &&
      integer(p.intervalMs, 30, 1000) &&
      integer(p.timeoutMs, p.samples * p.intervalMs, 180000),
    'invalid settle limits',
  )
  dictionary(s.windows, 'windows')
  for (const [k, v] of Object.entries(s.windows)) {
    keys(v, ['size', 'urlIncludes'], k)
    requireThat(size(v.size) && (v.urlIncludes === undefined || string(v.urlIncludes)), 'bad window ' + k)
  }
  dictionary(s.probes, 'probes')
  for (const [k, v] of Object.entries(s.probes)) {
    keys(v, ['id', 'text', 'index'], k)
    requireThat(
      string(v.id) &&
        (!v.id.startsWith('@') ||
          v.id === '@editor' ||
          /^@class:[^\s,]+$/.test(v.id) ||
          /^@tag:[a-z][a-z0-9-]*$/.test(v.id) ||
          /^@testid:.+$/.test(v.id)),
      'bad probe ID ' + k,
    )
    requireThat(v.text === undefined || string(v.text), 'bad exact text for ' + k)
    requireThat(v.index === undefined || integer(v.index, 0, 9999), 'bad occurrence index for ' + k)
  }
  requireThat(Buffer.byteLength(traceConfig(s)) <= 65536, 'probe configuration exceeds 64 KiB')
  requireThat(Array.isArray(s.steps) && integer(s.steps.length, 1, 200), 'expected 1..200 steps')
  const seen = new Map(),
    sizes = new Map()
  let prev
  for (const st of s.steps) {
    keys(st, ['id', 'title', 'window', 'action', 'observe', 'ready', 'checks', 'masks'], 'step')
    requireThat(name(st.id) && !seen.has(st.id), 'step ids must be safe and unique')
    if (st.title === undefined) st.title = st.id
    requireThat(string(st.title), 'bad title at ' + st.id)
    if (st.window === undefined) st.window = prev?.window
    requireThat(typeof st.window === 'string' && Object.hasOwn(s.windows, st.window), 'unknown window at ' + st.id)
    requireThat(
      Array.isArray(st.observe) &&
        st.observe.length &&
        new Set(st.observe).size === st.observe.length &&
        st.observe.every((k) => typeof k === 'string' && Object.hasOwn(s.probes, k)),
      'invalid observed probes at ' + st.id,
    )
    if (st.ready === undefined) st.ready = []
    requireThat(
      Array.isArray(st.ready) && st.ready.every((k) => st.observe.includes(k)),
      'ready must be observed at ' + st.id,
    )
    checkAction(st.action, prev, st)
    if (st.action?.type === 'resize') sizes.set(st.window, st.action.size)
    st.size = sizes.get(st.window) ?? s.windows[st.window].size
    if (st.masks === undefined) st.masks = []
    requireThat(
      Array.isArray(st.masks) &&
        st.masks.every(
          (r) =>
            list(r, 4) &&
            r.every((n, i) => integer(n, i < 2 ? 0 : 1, st.size[i % 2])) &&
            r[0] + r[2] <= st.size[0] &&
            r[1] + r[3] <= st.size[1],
        ),
      'bad mask at ' + st.id,
    )
    if (st.checks === undefined) st.checks = []
    requireThat(Array.isArray(st.checks), 'checks must be an array at ' + st.id)
    for (const c of st.checks) {
      keys(c, ['probe', 'axis', 'from', 'range'], 'motion check')
      if (c.from === undefined) c.from = prev?.id
      const old = seen.get(c.from)
      requireThat(
        old &&
          old.window === st.window &&
          (c.probe === '$scroll' || (old.observe.includes(c.probe) && st.observe.includes(c.probe))) &&
          ['x', 'y'].includes(c.axis) &&
          list(c.range, 2) &&
          c.range.every(Number.isFinite) &&
          c.range[0] <= c.range[1],
        'invalid motion check at ' + st.id,
      )
    }
    seen.set(st.id, st)
    prev = st
  }
  return s
}

export const readScenario = (file) => validate(JSON.parse(readFileSync(file, 'utf8')))

export function requestsFor(probes, keys) {
  const requested = new Map()
  for (const k of keys) {
    const p = probes[k]
    requested.set(p.id, { id: p.id, text: p.text !== undefined || !!requested.get(p.id)?.text })
  }
  return [...requested.values()]
}
export const traceConfig = (s) => JSON.stringify(requestsFor(s.probes, Object.keys(s.probes)))
export const inside = (b, [w, h]) => b && b.x < w && b.y < h && b.x + b.width > 0 && b.y + b.height > 0
export const fields = ['x', 'y', 'width', 'height']
const normalize = (v) =>
  String(v ?? '')
    .replace(/\s+/g, ' ')
    .trim()
export function selectBoxes(rows, probes, keys, onMatch) {
  const boxes = {},
    issues = {}
  for (const k of keys) {
    const p = probes[k]
    const matches = rows.filter(
      (b) =>
        b.id === p.id &&
        b.width > 0 &&
        b.height > 0 &&
        (p.text === undefined || normalize(b.text) === normalize(p.text)),
    )
    if (p.index === undefined && matches.length > 1) {
      issues[k] = 'ambiguous (' + matches.length + ')'
      continue
    }
    const b = matches[p.index ?? 0]
    if (!b) {
      issues[k] = 'missing'
      continue
    }
    if (!fields.every((f) => Number.isFinite(b[f]))) throw Error('Invalid rectangle for ' + k)
    onMatch?.(k, b)
    boxes[k] = Object.fromEntries(fields.map((f) => [f, b[f]]))
  }
  return { boxes, issues }
}

const edge = (n, max) => Math.max(0, Math.min(max - 1, Math.floor(n)))

export function aim(a, previous, reference) {
  if (a.at) return a.at
  if (a.aim !== 'local' && reference) {
    if (!reference.input?.point) throw Error('Reference point unavailable')
    return reference.input.point
  }
  const box = previous.boxes[a.target]
  if (!inside(box, previous.size)) throw Error('Input target is unavailable: ' + a.target)
  return [edge(box.x + box.width / 2, previous.size[0]), edge(box.y + box.height / 2, previous.size[1])]
}
