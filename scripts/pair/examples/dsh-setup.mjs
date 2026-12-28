// Optional trusted hook for deepseek-ai/deepseek-harness development builds.
// Keep all app-specific preparation here. The runner does not load hooks
// named in JSON. A fresh project and profile are created for each process.
import { execFileSync } from 'node:child_process'
import { readFileSync, writeFileSync, existsSync, mkdirSync, symlinkSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { pathToFileURL } from 'node:url'

const json = (path) => JSON.parse(readFileSync(path, 'utf8'))
export function setup({ app, env, home }) {
  // DSH asks xdg-user-dir for DOCUMENTS on first use. Keep that folder
  // inside the disposable home, even on a machine without a desktop session.
  const xdg = execFileSync('which', ['xdg-user-dir'], { encoding: 'utf8' }).trim()
  mkdirSync(join(home, 'bin'))
  symlinkSync(xdg, join(home, 'bin', 'xdg-user-dir'))
  env.PATH = join(home, 'bin') + ':' + env.PATH
  // The desktop host re-reads a login shell before starting the workspace.
  for (const file of ['.profile', '.zprofile']) {
    writeFileSync(join(home, file), 'export PATH="$HOME/bin:$PATH"\n')
  }
  const root = resolve(app, '../..')
  const version = json(join(app, 'package.json')).version
  const dep = join(root, 'node_modules/.pnpm/node_modules')
  const projectDir = join(home, 'project')
  const options = {
    projectDir,
    target: 'linux-x64',
    cliDir: join(root, 'apps/cli'),
    hostDir: join(root, 'apps/desktop-host'),
    dependencyDir: dep,
    release: {
      schemaVersion: 1,
      version,
      hostProtocolVersion: 5,
      nodeVersion: '24.22.3',
      pnpmVersion: json(join(app, 'node_modules/pnpm/package.json')).version,
    },
  }
  const script = join(home, 'prepare.mts')
  const helper = pathToFileURL(join(app, 'scripts/development-project.ts')).href
  writeFileSync(
    script,
    'import {prepareDevelopmentProject} from ' +
      JSON.stringify(helper) +
      '\nprepareDevelopmentProject(' +
      JSON.stringify(options) +
      ')\n',
  )
  execFileSync(join(root, 'node_modules/.bin/tsx'), [script], { env, cwd: home, timeout: 45000, stdio: 'pipe' })
  Object.assign(env, {
    DSH_HOME: join(home, '.dsh'),
    DSH_DESKTOP_PRIMARY_RUNTIME_DIR: join(home, 'primary'),
    DSH_DESKTOP_OPEN_DEVTOOLS: '0',
    DSH_DESKTOP_DSH_DIR: projectDir,
    DSH_PRODUCT_ANALYTICS_OTLP_URL: 'http://127.0.0.1:9/v1/logs',
    DSH_TELEMETRY_DISABLED: '1',
  })
  const build = join(root, '.dsh-build/client-build-environment.json')
  if (existsSync(build)) {
    const meta = json(build)
    return { revision: meta.environment.DSH_CLIENT_COMMIT_HASH, assets: meta.artifacts?.sha256 }
  }
  return {}
}
