// Run in a fresh hosted Node process. Never evaluate the application graph.
// From the emoon root, with APP pointing to the compiled desktop directory:
// s=$(mktemp -d) && mkdir "$s/home" "$s/profile" && env -i HOME="$s/home" TMPDIR="$s" \
//   "$HOME/.vite-plus/js_runtime/node/24.22.3/bin/node" scripts/probe_main_link.mjs "$APP" "$s/profile"
// Exit 1 reports the first failure or the deliberate STOP_BEFORE_EVALUATION error.
import { createHash } from 'node:crypto'
import { readFileSync, readdirSync } from 'node:fs'
import { createRequire } from 'node:module'
import { join, relative } from 'node:path'

const [app, profile] = process.argv.slice(2)
if (!app || !profile || process.version !== 'v24.22.3')
  throw Error('Usage: Node v24.22.3 probe_main_link.mjs APP FRESH_PROFILE')
function embedded(path) {
  return readFileSync(new URL(path, import.meta.url), 'utf8')
    .split('\n').filter(line => line.trimStart().startsWith('#|'))
    .map(line => line.replace(/^\s*#\|/, '')).join('\n')
}
const pkg = JSON.parse(readFileSync(join(app, 'package.json'), 'utf8'))
const files = Object.create(null)
function read(dir) {
  for (const item of readdirSync(dir, { withFileTypes: true })) {
    const path = join(dir, item.name)
    if (item.isDirectory()) read(path)
    else if (item.isFile() && /\.m?js$/.test(path))
      files[relative(app, path)] = readFileSync(path, 'utf8')
  }
}
read(join(app, 'lib'))
if (!Object.hasOwn(files, pkg.main)) throw Error('Expected a compiled entry under lib/')
console.log(pkg.version, pkg.main, createHash('sha256').update(files[pkg.main]).digest('hex'),
  Object.keys(files).length, 'modules, link probe only')

// A missing named export prevents instantiation even if every import resolves.
// These roots cannot collide with files under lib/. Keep the actual entry intact.
files['probe.js'] = `import ${JSON.stringify('./' + pkg.main)}
import { STOP_BEFORE_EVALUATION } from './empty.js'`
files['empty.js'] = 'export {}'
const bootstrap = Function('require', 'return ' + embedded('../cmd/emoon/main_loader.mbt'))(
  createRequire(import.meta.url))
try {
  bootstrap('probe.js', files, embedded('../electron_v2/electron_module_js.mbt'),
    { appName: pkg.name, appVersion: pkg.version, userDataDir: profile })
  throw Error('Expected link failure')
} catch (error) {
  console.error(error.name, error.message)
  process.exitCode = 1
}
