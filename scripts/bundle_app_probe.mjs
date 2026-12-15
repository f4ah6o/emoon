import { execFileSync } from 'node:child_process'
import { mkdirSync, readFileSync, realpathSync, statSync, writeFileSync } from 'node:fs'
import { basename, dirname, isAbsolute, join, relative, resolve, sep } from 'node:path'

function outside(root, path) {
  const rel = relative(root, path)
  return rel === '..' || rel.startsWith('..' + sep) || isAbsolute(rel)
}

function bundle(args) {
  const [source, entry, destination] = args
  if (args.length !== 3 || !source || !entry || !destination)
    throw Error('Usage: node scripts/bundle_app_probe.mjs APP_DIR RELATIVE_JS_ENTRY FRESH_OUTPUT_DIR')

  const app = realpathSync.native(source)
  if (isAbsolute(entry) || entry.split(sep).includes('..') || !/\.[cm]?js$/i.test(entry))
    throw Error('Expected a relative JavaScript entry without ..')
  const file = realpathSync.native(join(app, entry))
  if (outside(app, file) || !statSync(file).isFile())
    throw Error('Entry must be a file inside the app')

  // Resolve the existing parent before reserving the final component atomically.
  const parent = realpathSync.native(dirname(destination))
  const name = basename(destination)
  if (!outside(app, parent) || !name || name === '.' || name === '..')
    throw Error('Expected a fresh output directory outside the app')
  const output = join(parent, name)
  mkdirSync(output)

  const meta = join(output, 'metafile.json')
  execFileSync('esbuild', ['./' + entry, '--bundle', '--platform=node', '--target=node24',
    '--format=esm', '--external:electron', '--external:*.node',
    '--outfile=' + join(output, 'main.mjs'), '--metafile=' + meta],
    { cwd: app, stdio: 'inherit' })

  // esbuild includes the scratch directory in output keys.
  const data = JSON.parse(readFileSync(meta, 'utf8'))
  data.outputs = Object.fromEntries(Object.entries(data.outputs).map(([path, info]) =>
    [relative(output, resolve(app, path)), info]))
  writeFileSync(meta, JSON.stringify(data, null, 2) + '\n')
}

try {
  bundle(process.argv.slice(2))
} catch (error) {
  console.error(error.message)
  process.exitCode = 1
}
