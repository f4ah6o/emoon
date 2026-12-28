// Optional offline inventory. TypeScript parses source text without loading
// its imports. Dynamic tests can share a declaration. Helper assertions are
// indexed separately rather than guessed to belong to every caller.
import { execFileSync } from 'node:child_process'
import { readFileSync, realpathSync, writeFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { join, relative, resolve } from 'node:path'
import { parseArgs } from 'node:util'
import { sha256 } from './results.mjs'

const string = { type: 'string' }
const { values } = parseArgs({ options: {
  result: string, tests: string, out: string, typescript: string,
} })
if (!values.result || !values.tests || !values.out || !values.typescript)
  throw Error('Use --result result.json --tests TEST_DIR --typescript PACKAGE_DIR --out FILE')
const root = realpathSync(values.tests)
const ts = createRequire(resolve(values.typescript, 'package.json'))('typescript')
const result = JSON.parse(readFileSync(values.result, 'utf8'))
if (result.schema !== 1 || result.total !== result.tests.length || !result.metadata.commit)
  throw Error('Expected a pinned E2E report')
const git = (...args) => execFileSync('git', ['-C', root, ...args], { encoding: 'utf8', stdio: 'pipe' })
if (git('rev-parse', 'HEAD').trim() !== result.metadata.commit ||
    git('status', '--porcelain', '--untracked-files=no').length)
  throw Error('Check out the exact, clean upstream revision used for this report')
const locations = new Map()
for (const test of result.tests) {
  const key = test.file + ':' + test.line
  if (!locations.has(key)) locations.set(key, [])
  locations.get(key).push(test.id)
}
const sources = []
const matchers = {}
const declarations = new Set()

function scan(file, text) {
  const source = ts.createSourceFile(file, text, ts.ScriptTarget.Latest, true)
  if (source.parseDiagnostics.length) throw Error('Syntax errors in tracked test source')
  const position = node => {
    const loc = source.getLineAndCharacterOfPosition(node.getStart(source))
    return { line: loc.line + 1, column: loc.character + 1 }
  }
  const assertions = []
  function visit(node, declaration) {
    if (ts.isCallExpression(node)) {
      const name = node.expression.getText(source)
      if (/^test(?:\.(?:only|skip|fixme|fail))?$/.test(name) && node.arguments.length >= 2) {
        const line = position(node).line
        const ids = locations.get(file + ':' + line)
        if (ids) {
          declaration = line
          for (const id of ids) declarations.add(id)
        }
      }
      const target = node.expression
      if (ts.isPropertyAccessExpression(target) && /^to[A-Z][A-Za-z0-9]*$/.test(target.name.text)) {
        let base = target.expression
        const modifiers = []
        while (ts.isPropertyAccessExpression(base)) {
          modifiers.push(base.name.text)
          base = base.expression
        }
        if (ts.isCallExpression(base)) {
          const method = base.expression.getText(source)
          if (/^expect(?:\.(?:poll|soft))?$/.test(method)) {
            const matcher = target.name.text
            matchers[matcher] = (matchers[matcher] ?? 0) + 1
            assertions.push({
              ...position(node), declaration: declaration ?? null, method, matcher,
              negated: modifiers.includes('not'), sha256: sha256(node.getText(source)),
            })
          }
        }
      }
    }
    ts.forEachChild(node, child => visit(child, declaration))
  }
  visit(source)
  return assertions
}

for (const file of git('ls-files', '-z', '--', '.').split('\0').filter(Boolean)) {
  const path = join(root, file)
  if (!/^[A-Za-z0-9_. /-]+$/.test(file) || relative(root, realpathSync(path)) !== file)
    throw Error('Unexpected tracked file name or symbolic link')
  const bytes = readFileSync(path)
  const entry = { file, bytes: bytes.length, sha256: sha256(bytes) }
  if (/\.[cm]?[jt]sx?$/.test(file)) entry.assertions = scan(file, bytes.toString('utf8'))
  sources.push(entry)
}
for (const test of result.tests) {
  if (!sources.some(s => s.file === test.file)) throw Error('Test source missing from tracked files')
}
const inventory = {
  schema: 1, commit: result.metadata.commit, catalogSha256: result.catalogSha256,
  parser: 'typescript@' + ts.version, tests: result.total, mapped: declarations.size,
  unmapped: result.tests.filter(t => !declarations.has(t.id)).map(t => t.id),
  sites: Object.values(matchers).reduce((a, b) => a + b, 0), matchers, sources,
}
writeFileSync(values.out, JSON.stringify(inventory, null, 2) + '\n', { flag: 'wx', mode: 0o600 })
console.log(JSON.stringify({ tests: inventory.tests, mapped: inventory.mapped, sites: inventory.sites }))
