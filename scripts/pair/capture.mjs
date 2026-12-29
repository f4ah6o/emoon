import { writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'
import { PNG } from 'pngjs'
import { digest, until, withDisplay } from './x11.mjs'
import { equalPair, withElectron, withEmoon } from './adapters.mjs'
import { inside, aim } from './scenario.mjs'

const buttons = { up: 4, down: 5, left: 6, right: 7 }
// Stable pixels can still belong to the previous action if the renderer is
// busy. Require a submitted frame for this exact native click when supported.
export async function waitForClick(sample, previous, point, timeout) {
  if (previous.clicks === undefined) return
  const frame = await until('click delivery', timeout, async () => {
    const current = await sample()
    if (current && previous.window !== undefined && current.window !== previous.window)
      throw Error('Click reached a different window')
    return current && current.clicks > previous.clicks && current
  }, 30)
  if (frame.clicks !== previous.clicks + 1) throw Error('Unexpected extra click input')
  if (!equalPair(frame.lastClick, point)) throw Error('Click reached different coordinates')
}

async function act(d, a, handle, previous, reference, timeout, changedWindow) {
  const { id, sample } = handle
  const info = { type: a.type }
  d.focus(id)
  if (a.at || a.target) {
    info.point = aim(a, previous, reference)
    info.aim = a.at ? 'absolute' : (a.aim ?? 'reference')
    if (a.target) info.target = a.target
    d.move(id, info.point)
  }
  switch (a.type) {
    case 'move':
    case 'observe':
      break
    case 'click':
      d.x('click', 1)
      // An action that closes the old window is acknowledged by binding
      // the new surface. No further frame is required on a closed window.
      if (!changedWindow) await waitForClick(sample, previous, info.point, timeout)
      break
    case 'key':
      info.key = a.key
      d.x('key', '--clearmodifiers', a.key)
      break
    case 'type':
      info.length = a.text.length
      d.type(a.text)
      break
    case 'resize':
      d.x('windowsize', id, ...a.size)
      break
    case 'wheel': {
      info.direction = a.direction
      info.ticks = a.ticks
      const end = performance.now() + timeout
      // Wait for an actual delivery between ticks, avoiding compositor
      // coalescing and never treating a dropped input as a clamped scroll.
      for (let i = 1; i <= a.ticks; i++) {
        d.x('click', buttons[a.direction])
        const now = await until(
          'wheel delivery ' + i,
          Math.max(1, end - performance.now()),
          async () => {
            const current = await sample()
            return current && current.wheels >= previous.wheels + i && current
          },
          30,
        )
        if (now.wheels !== previous.wheels + i) throw Error('Unexpected extra wheel input')
        if (!equalPair(now.lastWheel, info.point)) throw Error('Wheel reached different coordinates')
        info.lastWheel = now.lastWheel
      }
      break
    }
  }
  return info
}

export async function settle({ sample, readPixels, step, policy, last }) {
  let signature,
    count = 0,
    waiting = 'viewport'
  const end = performance.now() + policy.timeoutMs
  do {
    const data = await sample()
    if (data) {
      const png = readPixels()
      const hash = digest(png.data)
      const next = JSON.stringify([hash, data])
      const missing = step.ready.filter((k) => !inside(data.boxes[k], step.size))
      waiting = missing.length ? 'ready: ' + missing.join(', ') : 'stable pixels and geometry'
      count = missing.length ? 0 : next === signature ? count + 1 : 1
      signature = next
      last.current = { ...data, hash, png }
      if (count >= policy.samples) return last.current
    } else {
      count = 0
      signature = undefined
    }
    await delay(policy.intervalMs)
  } while (performance.now() < end)
  throw Error(step.id + ' timed out waiting for ' + waiting)
}

const cleanError = (e) =>
  String(e.message ?? e)
    .split('\n')[0]
    .replace(/(?:https?|file|[a-z0-9-]+-app):\/\/\S+/gi, '[url]')
    .slice(0, 240)

export async function capture({ s, app, engine, bin, dir, side, setup, libraryDir, reference, onStep, onStderr }) {
  const trace = { engine, steps: [] }
  let active
  try {
    await withDisplay(s, libraryDir, async (d) => {
      if (setup) trace.build = await setup({ app, env: d.env, home: d.home })
      const launch = engine === 'electron' ? withElectron : withEmoon
      await launch({ s, app, bin, d, onStderr }, async (adapter) => {
        let prior, handle
        for (const [i, step] of s.steps.entries()) {
          active = step.id
          const file = side + '-' + step.id + '.png'
          const last = {}
          let input
          function save(frame, complete) {
            const { png, ...fields } = frame
            writeFileSync(join(dir, file), PNG.sync.write(png))
            const snapshot = { id: step.id, size: step.size, file, input, ...fields, complete }
            trace.steps.push(snapshot)
            onStep?.(snapshot)
            return snapshot
          }
          try {
            if (reference && !reference.steps[i]?.complete)
              throw Error('No complete reference step for paired input')
            const changed = !handle || s.steps[i - 1].window !== step.window
            if (step.action)
              input = await act(d, step.action, handle, prior, reference?.steps[i], s.settle.timeoutMs, changed)
            // Reuse the selected surface, but bind the new step's probes.
            handle = await adapter.open(step, s.settle.timeoutMs)
            if (changed) {
              d.focus(handle.id)
              d.move(handle.id, [1, 1])
            }
            const frame = await settle({
              sample: handle.sample,
              step,
              policy: s.settle,
              last,
              readPixels: () => d.frame(handle.id, step),
            })
            prior = save(frame, true)
          } catch (e) {
            if (last.current && trace.steps.at(-1)?.id !== step.id) save(last.current, false)
            throw e
          }
        }
      })
    })
  } catch (e) {
    trace.error = { step: active ?? 'launch', message: cleanError(e) }
  }
  return trace
}
