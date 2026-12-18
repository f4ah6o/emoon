import { createHash } from 'node:crypto'
import { readFileSync, readdirSync, statSync } from 'node:fs'

export function sha256(buf) {
  return createHash('sha256').update(buf).digest('hex')
}

export function collectExpected(dir) {
  const out = []
  function walk(absDir, prefix) {
    const names = readdirSync(absDir, { encoding: 'buffer' })
    for (const nameBytes of names) {
      const name = nameBytes.toString('utf8')
      const full = Buffer.concat([Buffer.from(absDir), Buffer.from('/'), nameBytes])
      const rel = prefix ? `${prefix}/${name}` : name
      const st = statSync(full)
      if (st.isDirectory()) {
        walk(full.toString(), rel)
      } else if (st.isFile()) {
        const content = readFileSync(full)
        out.push({
          path: rel, executable: (st.mode & 0o111) !== 0,
          size: content.length, sha256: sha256(content),
        })
      } else {
        throw new Error(`unexpected file type for ${rel}`)
      }
    }
  }
  walk(dir, '')
  out.sort((a, b) => Buffer.compare(Buffer.from(a.path, 'utf8'), Buffer.from(b.path, 'utf8')))
  return out
}
