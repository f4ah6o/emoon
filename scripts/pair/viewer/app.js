;(() => {
  'use strict'
  const $ = (id) => document.getElementById(id)
  const el = (tag, text, cls) => {
    const item = document.createElement(tag)
    if (text != null) item.textContent = text
    if (cls) item.className = cls
    return item
  }
  const icon = (id) => {
    const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg')
    const use = document.createElementNS(svg.namespaceURI, 'use')
    use.setAttribute('href', '#i-' + id)
    svg.setAttribute('aria-hidden', 'true')
    svg.append(use)
    return svg
  }
  const btn = (text, click, cls) => {
    const b = el('button', text, cls)
    b.onclick = click
    return b
  }
  const data = JSON.parse($('data').textContent)
  const bundles = data.bundles ?? [{ report: data, base: '' }]
  const release = data.release
  const states = { pass: '許容内', difference: '差分あり', error: '計測未完了' }
  const directions = { down: '下', up: '上', left: '左', right: '右' }
  const sides = ['reference', 'candidate']
  const labels = {
    click: 'クリック',
    move: 'ポインター移動',
    resize: 'リサイズ',
    key: 'キー操作',
    type: 'テキスト入力',
    observe: '画面を確認',
  }
  const format = (n, sign = false) =>
    n == null
      ? '—'
      : (sign && n > 0 ? '+' : '') +
        Number(n.toFixed(2)).toLocaleString('ja-JP', { maximumFractionDigits: 2 }).replace('-', '−')
  const pct = (n) => (n * 100).toFixed(2) + '%'
  const label = (k) => (k === '$scroll' ? 'window.scroll' : k)
  const pair = (v) => (v ? v.map((n) => format(n, true)).join('  /  ') : '—')
  const dims = (box) => (box ? [box.x, box.y, box.width, box.height].map((n) => format(n)).join('  /  ') : '—')
  const eng = (k) => (k === 'electron' ? 'Electron' : 'emoon')
  const indexOfMax = (items) => items.reduce((best, v, i) => (v > items[best] ? i : best), 0)
  const axis = (step) => (['left', 'right'].includes(step.reference?.input?.direction) ? 0 : 1)
  const options = (select, items, value) => {
    select.replaceChildren(...items.map(([id, title]) => new Option(title, id)))
    select.value = String(value)
  }
  const pressed = (node, yes) => node.setAttribute('aria-pressed', String(yes))
  const group = (id, prop, value) =>
    $(id)
      .querySelectorAll('button')
      .forEach((b) => pressed(b, b.dataset[prop] === value))
  const badge = (status) => el('span', states[status] ?? status, 'badge ' + status)
  let b,
    r,
    run,
    step,
    which = 0,
    n = 0,
    at = 0,
    focus = '',
    mode = 'pair',
    unit = 'motion',
    outline = true,
    before = false,
    playing
  const validImage = (path) =>
    typeof path === 'string' && /^[0-9]{2}\/(reference|candidate|diff)-[A-Za-z0-9_-]{1,64}\.png$/.test(path)
  function asset(path) {
    if (!validImage(path)) return ''
    if (b.images) return data.assets?.[b.images[path]] ?? b.images[path] ?? ''
    return (b.base ?? '') + path
  }
  function choose(i, keep = false) {
    pause()
    which = i
    b = bundles[i]
    r = b.report
    if (!keep) n = 0
    run = r.runs[n]
    const first = run.steps.findIndex((st) => st.reference?.input?.type === 'wheel' && st.candidate?.complete)
    const preferred = run.steps.findIndex((st) => st.id === b.start)
    if (!keep) at = preferred >= 0 ? preferred : Math.max(0, first)
    $('title').textContent = b.title ?? r.name
    document.title = (b.title ?? r.name) + ' · emoon Pair'
    options(
      $('cases'),
      bundles.map((entry, j) => [j, entry.short ?? entry.report.name]),
      which,
    )
    $('caseSelect').hidden = bundles.length < 2
    $('share').hidden = !b.id || !/^https?:$/.test(location.protocol)
    options(
      $('runs'),
      r.runs.map((t, j) => [j, '試行 ' + t.run + ' / ' + r.runs.length]),
      n,
    )
    $('runSelect').hidden = r.runs.length < 2
    const stable = r.instability.length === 0,
      complete = r.status !== 'error'
    $('repeat').textContent = !complete
      ? '計測未完了'
      : r.runs.length === 1
        ? '1 回計測'
        : stable
          ? r.runs.length + ' 回とも再現'
          : '反復差 ' + r.instability.length + ' 件'
    $('repeat').classList.toggle('unstable', !stable || !complete)
    const warnings = run.errors.slice()
    if (!stable)
      warnings.push('同一ランタイムで異なる試行があります。下の「実行環境と判定条件」で詳細を確認できます。')
    $('notice').textContent = warnings.join(' / ')
    $('notice').hidden = warnings.length === 0
    const nav = $('steps')
    nav.replaceChildren()
    run.steps.forEach((st, j) => {
      const button = btn(
        '',
        () => {
          pause()
          setStep(j)
        },
        st.status === 'error' ? 'err' : '',
      )
      button.title = st.title + ' · ' + states[st.status]
      button.append(el('span', j + 1, 'num'), document.createTextNode(b.stepLabels?.[st.id] ?? st.title))
      nav.append(button)
    })
    $('foot').textContent = r.locale + ' · ' + r.runs.length + ' 試行 × ' + run.steps.length + ' ステップ'
    $('play').disabled = run.steps.length < 2
    renderMeta()
    setStep(at, !keep)
  }
  function setStep(i, reset = false) {
    at = i
    step = run.steps[at]
    before = false
    const selected = [...$('steps').children]
    selected.forEach((btn, j) => btn.setAttribute('aria-current', i === j ? 'step' : 'false'))
    const nav = $('steps'),
      rect = selected[i].getBoundingClientRect(),
      clip = nav.getBoundingClientRect()
    if (rect.left < clip.left || rect.right > clip.right)
      nav.scrollLeft += rect.left - clip.left - (clip.width - rect.width) / 2
    const rows = step.rows
    const probes = rows.filter((row) => row.key !== '$scroll')
    const a = axis(step)
    const hasMoves = rows.some((row) => row.refMove)
    unit = hasMoves && step.reference?.input?.type === 'wheel' ? 'motion' : 'layout'
    const canGoBack = i > 0 && step.window === run.steps[i - 1].window
    $('before').disabled = !canGoBack
    $('units').querySelector('[data-unit=motion]').disabled = !hasMoves
    if (reset || !rows.some((p) => p.key === focus)) {
      const values = probes.map((row) =>
        unit === 'motion'
          ? Math.abs(row.motion?.[a] ?? 0)
          : Math.max(0, ...Object.values(row.offset ?? {}).map(Math.abs)),
      )
      focus = probes.find((p) => p.key === b.focus)?.key ?? probes[indexOfMax(values)]?.key ?? ''
    }
    options(
      $('probes'),
      rows.map((p) => [p.key, label(p.key)]),
      focus,
    )
    $('probes').disabled = !rows.length
    $('result').className = 'badge ' + step.status
    $('result').textContent = states[step.status]
    const input = step.reference?.input ?? step.candidate?.input
    let text = step.title
    if (input?.type === 'wheel' && step.title === step.id)
      text = directions[input.direction] + 'へ ' + input.ticks + ' ノッチ'
    else if (input && step.title === step.id)
      text = (labels[input.type] ?? '操作') + (input.target ? ' · ' + input.target : '')
    $('action').textContent = text
    const points = input?.point?.join(', ')
    const pointB = step.candidate?.input?.point?.join(', ')
    $('coords').textContent =
      (points ? '(' + points + ')' + (pointB && pointB !== points ? ' / (' + pointB + ')' : '') + '  ·  ' : '') +
      step.size.join(' × ')
    const totals = $('totals')
    totals.replaceChildren()
    for (const [key, value] of [
      ['画素差分', step.metrics ? pct(step.metrics.ratio) : '—'],
      ['最大レイアウト差', step.maxLayout != null ? format(step.maxLayout) + ' px' : '—'],
      ['最大移動差', step.maxMotion != null ? format(step.maxMotion) + ' px' : '—'],
    ]) {
      const container = el('span', key)
      container.append(el('strong', value))
      totals.append(container)
    }
    $('problems').hidden = !step.errors.length
    $('problems').textContent = step.errors.join(' / ')
    renderScreens()
    renderTable()
  }
  function caption(side, f) {
    const engine = r.engines[side === 'reference' ? 0 : 1]
    const item = el('span', null, 'engine ' + engine)
    item.append(icon(engine === 'electron' ? 'atom' : 'moon'), document.createTextNode(eng(engine)))
    const hint = r.engines[0] === r.engines[1] ? (side === 'reference' ? '基準' : '比較') : b.labels?.[engine]
    if (hint) item.append(el('small', hint))
    const box = el('div', null, 'screen-title')
    box.append(item)
    const row = step.rows.find((z) => z.key === focus),
      a = axis(step)
    const value = side === 'reference' ? row?.refMove : row?.candMove
    const info = el('span', null, 'screen-readout')
    if (f?.boxes?.[focus] || (focus === '$scroll' && f)) {
      const delta = !before && value && unit === 'motion'
      const prop = a ? 'y' : 'x'
      info.append(
        el('small', label(focus) + ' · ' + (delta ? 'Δ' + prop : prop)),
        el(
          'b',
          format(delta ? value[a] : focus === '$scroll' ? f.scroll[a] : f.boxes[focus][prop], !!delta) + ' px',
        ),
      )
    }
    box.append(info)
    return box
  }
  function renderScreens() {
    const shown = before ? run.steps[at - 1] : step
    const screens = $('screens')
    screens.replaceChildren()
    screens.className = mode === 'pair' ? '' : 'single'
    group('modes', 'mode', mode)
    pressed($('boxes'), outline)
    pressed($('before'), before)
    $('before').lastChild.textContent = before ? '操作後' : '操作前'
    const [w, h] = shown.size
    function frame(head) {
      const card = el('figure', null, 'screen'),
        canvas = el('div', null, 'canvas')
      canvas.style.aspectRatio = w + ' / ' + h
      canvas.style.width = 'min(100%, ' + w + 'px, calc(var(--screen-height, 80vh) * ' + w / h + '))'
      card.append(head, canvas)
      screens.append(card)
      return canvas
    }
    function layer(side, canvas) {
      const f = shown[side],
        path = asset(side === 'diff' ? shown.diff : f?.file)
      const layer = el('div', null, 'layer ' + side)
      canvas.append(layer)
      if (!path) {
        layer.append(el('div', 'この画面は未取得です', 'missing'))
        return layer
      }
      const img = el('img')
      img.alt = shown.title + ' · ' + (side === 'diff' ? '差分画像' : eng(r.engines[side === 'reference' ? 0 : 1]))
      img.onerror = () => layer.replaceChildren(el('div', '画像を読み込めません', 'missing'))
      img.src = path
      layer.append(img)
      if (!outline || side === 'diff') return layer
      const b = f.boxes[focus]
      if (b) {
        const rect = el('div', null, 'bound')
        Object.assign(rect.style, {
          left: pct(b.x / w),
          top: pct(b.y / h),
          width: pct(b.width / w),
          height: pct(b.height / h),
        })
        layer.append(rect)
      }
      const p = step[side]?.input?.point
      if (p && run.steps[at - 1]?.window === step.window) {
        const dot = el('div', null, 'point')
        dot.style.left = pct(p[0] / w)
        dot.style.top = pct(p[1] / h)
        layer.append(dot)
      }
      return layer
    }
    if (mode === 'pair') {
      for (const side of sides) layer(side, frame(caption(side, shown[side])))
    } else if (mode === 'diff') {
      const head = el('div', null, 'screen-title')
      head.append(
        el('strong', '画素差分'),
        el('span', '赤は RGB の最大差が ' + r.thresholds.channel + ' を超えた画素', 'screen-readout'),
      )
      layer('diff', frame(head))
    } else {
      const head = el('div', null, 'screen-title')
      for (const k of sides) head.append(caption(k, shown[k]).firstChild)
      const canvas = frame(head)
      layer('candidate', canvas)
      const front = layer('reference', canvas)
      const bar = el('div', null, 'curtain'),
        slider = el('input', null, 'wiper')
      slider.type = 'range'
      slider.min = 0
      slider.max = 100
      slider.value = 50
      slider.setAttribute('aria-label', '左右の比較境界')
      slider.oninput = () => {
        front.style.clipPath = 'inset(0 ' + (100 - slider.value) + '% 0 0)'
        bar.style.left = slider.value + '%'
      }
      canvas.append(bar, slider)
      slider.oninput()
    }
  }
  function selectProbe(key) {
    focus = key
    outline = true
    $('probes').value = key
    renderScreens()
    renderTrend()
    for (const tr of $('measurements').tBodies[0].rows) {
      tr.classList.toggle('selected', tr.dataset.key === key)
      const control = tr.querySelector('button')
      if (control) pressed(control, tr.dataset.key === key)
    }
  }
  function renderTable() {
    renderTrend()
    group('units', 'unit', unit)
    const motion = unit === 'motion'
    const table = $('measurements'),
      head = el('tr')
    const titles = motion
      ? ['要素', 'Δx / Δy', 'Δx / Δy', '移動差', '判定']
      : ['要素', 'x / y / 幅 / 高さ', 'x / y / 幅 / 高さ', '最大差', '判定']
    titles[1] = eng(r.engines[0]) + '  ' + titles[1]
    titles[2] = eng(r.engines[1]) + '  ' + titles[2]
    for (const s of titles) head.append(el('th', s))
    table.tHead.replaceChildren(head)
    const body = table.tBodies[0]
    body.replaceChildren()
    for (const row of step.rows) {
      const root = row.key === '$scroll'
      const tr = el('tr', null, row.key === focus ? 'selected' : '')
      tr.dataset.key = row.key
      const name = el('td')
      {
        const select = () => selectProbe(row.key)
        const control = btn(label(row.key), select)
        pressed(control, row.key === focus)
        name.append(control)
        tr.onclick = (e) => {
          if (e.target !== control) select()
        }
      }
      tr.append(name)
      const val = motion ? row.motion : row.offset
      const distance = val && Math.max(...Object.values(val).map(Math.abs))
      const limit = motion || root ? r.thresholds.motion : r.thresholds.layout
      const over = distance != null && distance > limit
      for (const side of sides) {
        const f = step[side]
        tr.append(
          el(
            'td',
            motion
              ? pair(side === 'reference' ? row.refMove : row.candMove)
              : root
                ? pair(f.scroll)
                : dims(f.boxes[row.key]),
          ),
        )
      }
      tr.append(el('td', distance != null ? format(distance) + ' px' : '—', over ? 'hot' : ''))
      const cell = el('td')
      if (distance == null) cell.textContent = row.reasons.length ? '未検出' : '—'
      else cell.append(badge(over ? 'difference' : 'pass'))
      tr.append(cell)
      body.append(tr)
    }
    $('description').textContent =
      (motion
        ? '直前の画面からの移動量です。右と下が正、左と上が負です。'
        : '左上を原点とした座標です。window.scroll はページ全体のスクロール位置です。') +
      '単位は px。許容差は ' +
      format(motion ? r.thresholds.motion : r.thresholds.layout) +
      ' px です。'
    const checks = $('checks')
    checks.replaceChildren()
    for (const c of step.checks) {
      const ok = c.refOK && c.candOK
      const verdict = ok ? '合格' : !c.refOK ? '基準外' : '不一致'
      const line =
        label(c.probe) + ' Δ' + c.axis + '  ' + format(c.ref, true) + ' / ' + format(c.cand, true) + ' px'
      const tag = el('span', verdict + ' · ' + line, ok ? '' : 'bad')
      tag.title = c.from + ' からの許容範囲 ' + c.range.join(' ～ ') + ' px'
      checks.append(tag)
    }
    if (step.reference?.input?.type === 'wheel') {
      const vals = sides.map((side) => step[side]?.input?.lastWheel?.[axis(step) + 2])
      checks.append(el('span', 'ホイールの受信値  ' + vals.map((v) => format(v, true)).join(' / ')))
      for (const [key, v] of Object.entries(step.reference.scrollers ?? {})) {
        const a = axis(step)
        if (v.extent[a] <= v.client[a]) continue
        const c = step.candidate?.scrollers?.[key]
        const describe = (s) => format(s.offset[a]) + ' / ' + format(s.extent[a] - s.client[a]) + ' px'
        checks.append(
          el('span', key + (a ? '  scrollTop' : '  scrollLeft') + '（位置 / 上限）  ' +
            eng(r.engines[0]) + ' ' + describe(v) +
            (c ? '　' + eng(r.engines[1]) + ' ' + describe(c) : '')),
        )
      }
    }
  }
  function renderMeta() {
    const box = $('metadata'),
      v = r.versions ?? {},
      app = v.app ?? {},
      t = r.thresholds,
      p = r.settle
    const lines = [
      [app.name, app.version, app.revision?.slice(0, 12)].filter(Boolean).join(' · '),
      [
        'emoon Pair ' + (v.runner ?? ''),
        v.platform,
        v.arch,
        v.node ? 'Node.js ' + v.node : null,
        r.locale,
        'UTC',
        'X11 · 96 dpi',
      ]
        .filter(Boolean)
        .join(' · '),
      '全試行の集計　許容内 ' +
        r.counts.pass +
        ' 件、差分あり ' +
        r.counts.difference +
        ' 件、計測未完了 ' +
        r.counts.error +
        ' 件',
      '各画面で ' +
        p.intervalMs +
        ' ms 間隔を目安に、画像と座標が ' +
        p.samples +
        ' 回連続で一致するまで待機。制限時間は ' +
        format(p.timeoutMs / 1000) +
        ' 秒です。',
      'RGB のいずれかが ' +
        t.channel +
        ' を超えて異なる画素が ' +
        pct(t.pixelRatio) +
        ' を超えると差分です。位置とサイズは ' +
        format(t.layout) +
        ' px、移動量とページのスクロール位置は ' +
        format(t.motion) +
        ' px まで許容します。',
      '反復試験では、同じ側の初回と画像のハッシュ、要素、スクロール状態、操作記録を完全一致で照合します。',
    ]
    for (const step of run.steps) {
      if (step.masks?.length)
        lines.push(step.title + ' のマスク (x, y, 幅, 高さ)　' + step.masks.map((m) => m.join(', ')).join(' / '))
    }
    for (const x of r.instability) {
      const side = x.side === 'reference' ? '基準' : '比較'
      const note = x.pixels
        ? '（' + x.pixels.changed + ' 画素が許容濃度差を超過、最大濃度差 ' + x.pixels.peak + '）'
        : ''
      lines.push('試行 ' + x.run + '　' + x.step + ' · ' + side + ' · ' + x.changed.join(', ') + ' ' + note)
    }
    for (const [k, hash] of Object.entries(v.binaries ?? {})) lines.push(eng(k) + ' · SHA-256　' + hash)
    box.replaceChildren(...lines.filter(Boolean).map((s) => el('p', s)))
  }
  // Show displacement from the first shared observation in this window, not a
  // change in the distance between the two renderers. Leave gaps for missing data.
  function renderTrend() {
    const host = $('trend')
    const root = focus === '$scroll'
    const points = run.steps
      .map((st, j) => ({ st, j }))
      .filter(({ st }) => st.window === step.window && st.rows.some((row) => row.key === focus))
    const a = axis(step)
    function value(frame) {
      if (!frame?.complete) return null
      if (root) return frame.scroll[a]
      const box = frame.boxes[focus]
      return box ? box[a ? 'y' : 'x'] : null
    }
    const initial = points.find(({ st }) => sides.every((k) => value(st[k]) != null))
    if (!initial || points.length < 2) {
      host.hidden = true
      return
    }
    const series = sides.map((k) =>
      points.map(({ st }) => {
        const before = value(initial.st[k]),
          current = value(st[k])
        return current == null ? null : current - before
      }),
    )
    const values = series.flat().filter((v) => v != null)
    const high = Math.max(0, ...values),
      low = Math.min(0, ...values)
    if (high === low) {
      host.hidden = true
      return
    }
    host.hidden = false
    $('trendTitle').textContent = label(focus) + ' の' + (a ? '縦' : '横') + '方向の変位'
    $('trendBase').textContent =
      '「' + (b.stepLabels?.[initial.st.id] ?? initial.st.title) + '」を 0 px とした各ステップの差'
    const legend = $('legend')
    legend.replaceChildren()
    for (const [i, e] of r.engines.entries()) {
      const both = r.engines[0] === r.engines[1]
      legend.append(el('span', eng(e) + (both ? (i ? ' 比較' : ' 基準') : ''), sides[i]))
    }
    const area = $('chart')
    area.replaceChildren()
    const W = Math.max(720, Math.round($('trend').clientWidth - 40), points.length * 114)
    const H = 196,
      x = (i) => 90 + (i * (W - 159)) / (points.length - 1),
      y = (v) => 20 + 126 * ((high - v) / (high - low))
    const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg')
    svg.setAttribute('viewBox', '0 0 ' + W + ' ' + H)
    svg.setAttribute('aria-hidden', 'true')
    svg.style.width = W + 'px'
    svg.style.height = H + 'px'
    const panel = el('div', null, 'plot')
    panel.style.width = W + 'px'
    area.append(panel)
    panel.append(svg)
    function draw(name, attrs, text) {
      const node = document.createElementNS(svg.namespaceURI, name)
      for (const [key, val] of Object.entries(attrs)) node.setAttribute(key, val)
      if (text != null) node.textContent = text
      svg.append(node)
      return node
    }
    const ticks = low < 0 && high > 0 ? [low, 0, high] : [low, (low + high) / 2, high]
    for (const v of ticks) {
      draw('line', { x1: 65, x2: W - 36, y1: y(v), y2: y(v), class: v === 0 ? 'zero' : 'grid' })
      draw('text', { x: 55, y: y(v) + 5, 'text-anchor': 'end' }, format(v))
    }
    const selected = points.findIndex((p) => p.j === at)
    if (selected >= 0)
      draw('rect', { x: x(selected) - 25, y: 6, width: 50, height: 155, rx: 7, class: 'highlight' })
    for (const [i, values] of series.entries()) {
      let path = ''
      for (const [n, v] of values.entries()) {
        if (v === null) continue
        path += (values[n - 1] == null ? 'M' : 'L') + x(n) + ' ' + y(v) + ' '
      }
      draw('path', { d: path, class: sides[i] + ' path' })
      for (const [n, v] of values.entries())
        if (v != null) {
          draw('circle', { cx: x(n), cy: y(v), r: i ? 3.5 : 6, class: sides[i] })
        }
    }
    for (const [i, { st, j }] of points.entries()) {
      const name = b.stepLabels?.[st.id] ?? st.title
      const caption =
        name + ' · ' + series.map((vals, k) => eng(r.engines[k]) + ' ' + format(vals[i], true) + ' px').join(' / ')
      const hit = btn(name, () => {
        pause()
        setStep(j)
        $('chart').querySelector('[aria-current=step]')?.focus({ preventScroll: true })
      })
      hit.style.left = x(i) + 'px'
      hit.style.width = Math.min(150, (W - 159) / (points.length - 1) - 6) + 'px'
      hit.title = caption
      hit.setAttribute('aria-label', caption)
      hit.setAttribute('aria-current', at === j ? 'step' : 'false')
      panel.append(hit)
    }
    if (selected >= 0) area.scrollLeft = x(selected) - area.clientWidth / 2
  }
  function viewURL() {
    const url = new URL(location.pathname, location.origin)
    url.hash = new URLSearchParams({ case: b.id, step: step.id, probe: focus, mode, run: n + 1 }).toString()
    return url.href
  }
  async function copyView() {
    const link = viewURL()
    try {
      await navigator.clipboard.writeText(link)
      $('copied').textContent = 'リンクをコピーしました'
      $('copied').hidden = false
      setTimeout(() => {
        $('copied').hidden = true
      }, 2200)
    } catch {
      sheet('この表示のリンク').append(snippet(link))
    }
  }
  function start() {
    const p = new URLSearchParams(location.hash.slice(1))
    const i = bundles.findIndex((item) => item.id && item.id === p.get('case'))
    if (i < 0) {
      choose(0)
      return
    }
    n = Number(p.get('run')) - 1
    if (!Number.isInteger(n) || n < 0 || n >= bundles[i].report.runs.length) n = 0
    const j = bundles[i].report.runs[n].steps.findIndex((st) => st.id === p.get('step'))
    if (j < 0) {
      choose(i)
      return
    }
    at = j
    focus = p.get('probe') ?? ''
    mode = ['pair', 'wipe', 'diff'].includes(p.get('mode')) ? p.get('mode') : 'pair'
    choose(i, true)
  }

  function pause() {
    if (playing) window.clearInterval(playing)
    playing = null
    const play = $('play')
    play.replaceChildren(icon('play'))
    play.title = 'ステップを再生'
    play.setAttribute('aria-label', play.title)
  }
  function play() {
    if (playing) return pause()
    if (at === run.steps.length - 1) setStep(0)
    const p = $('play')
    p.replaceChildren(icon('pause'))
    p.title = '再生を一時停止'
    p.setAttribute('aria-label', p.title)
    playing = window.setInterval(() => {
      if (at < run.steps.length - 1) setStep(at + 1)
      if (at >= run.steps.length - 1) pause()
    }, 1600)
  }
  function expand(on) {
    $('stage').classList.toggle('expanded', on)
    pressed($('maximize'), on)
    $('maximize').title = on ? '元の表示に戻す' : '表示を拡大'
    $('maximize').setAttribute('aria-label', $('maximize').title)
    $('maximize').replaceChildren(icon(on ? 'close' : 'expand'))
    for (const node of document.querySelectorAll('.top,.wrap> :not(#stage)')) {
      if (!node.contains($('stage'))) node.inert = on
    }
    $('maximize').focus({ preventScroll: true })
  }
  function sheet(title) {
    pause()
    $('sheetTitle').textContent = title
    const content = $('sheetBody')
    content.replaceChildren()
    $('sheet').showModal()
    $('sheet').scrollTop = 0
    return content
  }
  function snippet(text) {
    const block = el('div', null, 'snippet')
    const button = btn(
      '',
      async () => {
        try {
          await navigator.clipboard.writeText(text)
          button.textContent = 'コピー済み'
          setTimeout(() => button.replaceChildren(icon('copy')), 1600)
        } catch {
          const range = document.createRange()
          range.selectNodeContents(block.querySelector('pre'))
          const selection = getSelection()
          selection.removeAllRanges()
          selection.addRange(range)
        }
      },
      'icon',
    )
    button.setAttribute('aria-label', 'コピー')
    button.title = 'コピー'
    button.append(icon('copy'))
    block.append(el('pre', text), button)
    return block
  }
  function guide() {
    const panel = sheet('比較レポートの使い方')
    panel.append(
      el(
        'p',
        '同じアプリに同じ順序で操作を送り、画面が落ち着いた時点で左右の実測値を比べます。表示中のデータは記録済みのものです。',
      ),
      el('h3', 'スクロールとレイアウトを調べる'),
      el(
        'p',
        '操作を選ぶか、左右の矢印キーで前後のステップへ移動します。「操作前」で画像を切り替えられます。下の表は常に操作後の比較結果です。',
      ),
      el(
        'p',
        '要素名を選ぶと、画面上の青と紫の枠がその要素を示します。オレンジの点は操作座標です。「重ねる」で境界をドラッグすると、同じ位置のずれを確認できます。「差分」の赤は閾値を超えた画素、灰色の塗りつぶしはマスクです。',
      ),
      el(
        'p',
        '移動量は右と下が正です。固定要素が動いた場合や上下端で止まらない場合も検出します。window.scroll はページ全体の値で、リスト内部の移動量は子要素の座標で確認します。',
      ),
      el('h3', '別のアプリを Linux で計測する'),
      el(
        'p',
        'Node.js 22.18 以降、Xvfb、xdotool、xwd、xauth、Electron 本体と計測対応の emoon が必要です。まず付属サンプルで動作を確認し、JSON に画面サイズ、要素、操作を指定してください。',
      ),
      snippet(
        'npm ci\nnpm test\nnode cli.mjs run --scenario examples/scroll.json \\\n  --app examples/scroll-app --electron "$ELECTRON_BIN" \\\n  --emoon "$EMOON_BIN" --repeat 3 --out result',
      ),
      el(
        'p',
        '終了コードは 0 が許容内、1 が差分または反復の不一致、2 が計測の失敗です。実行方法と dsh の準備手順は README.md にあります。',
      ),
      el('h3', '結果を読み込む'),
      el(
        'p',
        '「結果を開く」で report.json と 01 などの画像フォルダーが入ったディレクトリを選びます。ファイルの処理はこのタブ内で完結します。共有前に画面、シナリオ、入力内容に秘密情報が含まれていないか確認してください。',
      ),
    )
  }
  function saveJSON() {
    const link = el('a')
    const url = URL.createObjectURL(new Blob([JSON.stringify(r, null, 2) + '\n'], { type: 'application/json' }))
    link.href = url
    link.download = 'report.json'
    link.click()
    setTimeout(() => URL.revokeObjectURL(url), 30000)
  }
  function downloadRow(title, note, link, name, buttonLabel) {
    const row = el('div', null, 'download-row'),
      label = el('div')
    label.append(el('strong', title), el('small', note))
    const a = el('a', buttonLabel ?? '保存', 'btn')
    a.href = link
    a.download = name
    row.append(label, a)
    return row
  }
  function downloads() {
    const panel = sheet('ダウンロード')
    if (release) {
      panel.append(el('p', release.description))
      for (const f of release.files) panel.append(downloadRow(f.title, f.note, f.url, f.name, f.label))
    }
    panel.append(el('h3', '表示中の計測結果'))
    const list = el('div', null, 'download-row')
    list.append(el('div', r.name), btn('JSON', saveJSON))
    panel.append(list)
    if (b.trace) {
      panel.append(
        downloadRow(
          '計測の生データ',
          '全試行の入力と座標。再採点には PNG も必要です。',
          b.trace,
          'trace.json',
          'JSON',
        ),
      )
    }
    if (b.scenario) {
      panel.append(
        downloadRow(
          'シナリオ',
          '同じ操作を再実行するための定義です。',
          b.scenario,
          b.scenario.split('/').pop(),
          'JSON',
        ),
      )
    }
    for (const side of [...sides, 'diff']) {
      const file = side === 'diff' ? step.diff : step[side]?.file
      const path = asset(file)
      if (!path) continue
      const title =
        side === 'diff'
          ? '画素差分'
          : eng(r.engines[side === 'reference' ? 0 : 1]) + ' · ' + (side === 'reference' ? '基準' : '比較')
      panel.append(downloadRow(title, '試行 ' + run.run + '　' + step.title, path, file.split('/').pop(), 'PNG'))
    }
    if (release?.handoff) panel.append(el('h3', 'dot への引き継ぎ用メモ'), snippet(release.handoff))
  }

  // Imported folders stay in memory. Never resolve URLs from a local report.
  // Use filenames strictly relative to the report and image blobs of type PNG.
  async function openFolder(list) {
    const files = [...list]
    const relative = (f) => f.webkitRelativePath || f.name
    const roots = files.filter((f) => f.name === 'report.json')
    if (roots.length !== 1) throw Error('report.json が 1 つ入った計測結果のフォルダーを選んでください。')
    const entry = roots[0],
      root = relative(entry).slice(0, -11)
    if (entry.size > 64 * 1024 * 1024) throw Error('report.json のサイズが大きすぎます。')
    const report = JSON.parse(await entry.text())
    if (
      report.schema !== 1 ||
      !Array.isArray(report.runs) ||
      !report.runs.length ||
      report.runs.length > 20 ||
      !Array.isArray(report.engines) ||
      report.engines.length !== 2 ||
      !report.engines.every((k) => ['electron', 'emoon'].includes(k)) ||
      !report.thresholds ||
      !report.settle ||
      !report.counts ||
      !Array.isArray(report.instability) ||
      !report.runs.every(
        (item) =>
          Array.isArray(item.steps) &&
          item.steps.length > 0 &&
          item.steps.length <= 200 &&
          Array.isArray(item.errors) &&
          item.steps.every(
            (st) =>
              Array.isArray(st.rows) &&
              Array.isArray(st.checks) &&
              Array.isArray(st.errors) &&
              Array.isArray(st.size) &&
              st.size.length === 2 &&
              st.size.every((x) => Number.isInteger(x) && x > 0 && x <= 3840),
          ),
      )
    )
      throw Error('emoon Pair のレポート形式を確認してください。')
    const images = Object.create(null)
    const old = which
    try {
      for (const f of files) {
        const path = relative(f)
        if (!path.startsWith(root)) continue
        const key = path.slice(root.length)
        if (!validImage(key)) continue
        images[key] = URL.createObjectURL(f.slice(0, f.size, 'image/png'))
      }
      for (const run of report.runs)
        for (const st of run.steps) {
          for (const path of [st.diff, st.reference?.file, st.candidate?.file])
            if (path && !images[path]) throw Error('画像が見つかりません。 ' + path)
        }
      bundles.push({ report, images, short: 'ローカル · ' + report.name })
      choose(bundles.length - 1)
    } catch (e) {
      if (bundles.at(-1).images === images) {
        bundles.pop()
        choose(old)
      }
      for (const url of Object.values(images)) URL.revokeObjectURL(url)
      throw e
    }
  }
  $('cases').onchange = (e) => choose(Number(e.target.value))
  $('runs').onchange = (e) => {
    n = Number(e.target.value)
    choose(which, true)
  }
  $('probes').onchange = (e) => selectProbe(e.target.value)
  $('play').onclick = play
  $('boxes').onclick = () => {
    outline = !outline
    renderScreens()
  }
  $('before').onclick = () => {
    pause()
    before = !before
    renderScreens()
  }
  $('maximize').onclick = () => expand(!$('stage').classList.contains('expanded'))
  for (const button of $('modes').querySelectorAll('button'))
    button.onclick = () => {
      mode = button.dataset.mode
      renderScreens()
    }
  for (const button of $('units').querySelectorAll('button'))
    button.onclick = () => {
      unit = button.dataset.unit
      renderTable()
      renderScreens()
    }
  $('guide').onclick = guide
  $('downloads').onclick = downloads
  $('json').onclick = saveJSON
  $('close').onclick = () => $('sheet').close()
  $('open').onclick = () => {
    pause()
    $('files').click()
  }
  $('files').onchange = async (e) => {
    try {
      if (e.target.files.length) await openFolder(e.target.files)
    } catch (err) {
      sheet('結果を開けません').append(el('p', err.message))
    } finally {
      e.target.value = ''
    }
  }
  document.addEventListener('keydown', (e) => {
    if ($('sheet').open) return
    if (e.key === 'Escape' && $('stage').classList.contains('expanded')) return expand(false)
    if (
      ['INPUT', 'SELECT', 'TEXTAREA'].includes(e.target?.tagName) ||
      e.altKey ||
      e.ctrlKey ||
      e.metaKey ||
      e.shiftKey
    )
      return
    if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') {
      e.preventDefault()
      pause()
      const i = at + (e.key === 'ArrowLeft' ? -1 : 1)
      if (i >= 0 && i < run.steps.length) setStep(i)
    }
  })
  $('share').onclick = copyView
  window.addEventListener('hashchange', start)
  let timer
  window.addEventListener('resize', () => {
    clearTimeout(timer)
    timer = setTimeout(renderTrend, 120)
  })
  start()
})()
