#!/usr/bin/env node
// structuredClone acceptance test for the real isolated preload and renderer
// V8 contexts exposed by native/libnode_shim. The test builds a tiny local
// harness against the already-built shim so both context kinds are exercised
// without Node globals or a DOM bootstrap.

import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import {
  existsSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  rmSync,
  writeFileSync,
} from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'

const ROOT = resolve(import.meta.dirname, '../..')
const includeDir = join(ROOT, 'native/libnode_shim/include')
const shimLib = process.env.EMOON_SHIM_LIB ?? join(ROOT, 'native/libnode_shim/build/libemoon_node_shim.a')
const libnodeDir = join(ROOT, 'third_party/libnode-v24.22.3-linux-x64')
const libnodeInclude = join(libnodeDir, 'include/node')

function skip(message) {
  console.log(`structuredClone test skipped: ${message}`)
  process.exit(0)
}

if (process.platform !== 'linux') skip('this acceptance harness currently targets Linux')
if (!existsSync(shimLib)) skip('native/libnode_shim is not built')
if (!existsSync(join(includeDir, 'emoon_node_shim.h'))) skip('shim headers are missing')
if (!existsSync(join(libnodeInclude, 'v8.h'))) skip('static libnode headers are missing')

const compiler = process.env.CXX || 'c++'
const compilerProbe = spawnSync(compiler, ['--version'], { stdio: 'ignore' })
if (compilerProbe.error) skip(`C++ compiler not available: ${compilerProbe.error.message}`)

const harnessSource = String.raw`
#include "emoon_node_shim.h"

#include <cstdio>
#include <string>

namespace {

EmoonSlice make_slice(const std::string& value) {
  return EmoonSlice{reinterpret_cast<const uint8_t*>(value.data()), value.size()};
}

void print_result_error(const char* stage, const EmoonResult& result) {
  std::fprintf(stderr, "%s failed (%d): %.*s\n", stage, result.status,
               static_cast<int>(result.error.len),
               result.error.ptr ? reinterpret_cast<const char*>(result.error.ptr) : "");
}

struct Runtime {
  bool platform = false;
  EmoonV8IsolateHandle isolate = 0;
  EmoonV8ContextHandle preload = 0;
  EmoonV8ContextHandle renderer = 0;

  ~Runtime() {
    if (preload) (void)emoon_v8_context_destroy(preload);
    if (renderer) (void)emoon_v8_context_destroy(renderer);
    if (isolate) (void)emoon_v8_isolate_destroy(isolate);
    if (platform) (void)emoon_node_platform_shutdown();
  }
};

const std::string& probe_source() {
  static const std::string source = R"emoonjs((() => {
  const checks = {}
  const rejections = {}
  const finish = (pass, error) => ({ pass, error, checks, rejections })
  const requireCheck = (condition, name) => {
    if (!condition) throw new Error('check failed: ' + name)
    checks[name] = true
  }
  const capture = (name, fn) => {
    try {
      fn()
      rejections[name] = { threw: false }
    } catch (error) {
      rejections[name] = {
        threw: true,
        instance: error instanceof Error,
        name: String(error && error.name),
        message: String(error && error.message || error),
        text: String(error),
      }
    }
  }

  try {
    requireCheck(typeof structuredClone === 'function', 'available')
    requireCheck(Object.getOwnPropertyDescriptor(globalThis, 'structuredClone'), 'global-descriptor')
    requireCheck(structuredClone.length === 1, 'function-length')
    requireCheck(structuredClone.name === 'structuredClone', 'function-name')

    for (const name of ['process', 'require', 'Buffer', 'module', 'exports', 'global', 'setImmediate']) {
      requireCheck(typeof globalThis[name] === 'undefined', 'no-node-global-' + name)
    }

    requireCheck(structuredClone(undefined) === undefined, 'undefined')
    requireCheck(structuredClone() === undefined, 'undefined-missing-input')
    requireCheck(structuredClone(null) === null, 'null')
    requireCheck(structuredClone(true) === true, 'boolean')
    requireCheck(structuredClone(42.5) === 42.5, 'number')
    requireCheck(Object.is(structuredClone(NaN), NaN), 'nan')
    requireCheck(Object.is(structuredClone(-0), -0), 'negative-zero')
    requireCheck(structuredClone(12345678901234567890n) === 12345678901234567890n, 'bigint')
    requireCheck(structuredClone('text') === 'text', 'string')

    const buffer = new ArrayBuffer(8)
    new Uint8Array(buffer).set([1, 2, 3, 4, 5, 6, 7, 8])
    const shared = { nested: 'shared' }
    const original = {
      undef: undefined,
      nil: null,
      array: [1, 'two', { nested: true }],
      date: new Date(1700000000123),
      regexp: /a+/gi,
      map: new Map([['key', { deep: 1 }]]),
      set: new Set([2, 3, 5]),
      buffer,
      typed: new Uint8Array(buffer, 2, 4),
      view: new DataView(buffer, 1, 4),
      error: new TypeError('typed failure'),
      shared,
    }
    original.cycle = original
    original.again = shared

    const clone = structuredClone(original)
    requireCheck(clone !== original, 'object-identity')
    requireCheck(Object.getPrototypeOf(clone) === Object.prototype, 'plain-object-prototype')
    requireCheck(Object.prototype.hasOwnProperty.call(clone, 'undef'), 'undefined-property')
    requireCheck(clone.undef === undefined && clone.nil === null, 'trivial-properties')
    requireCheck(Array.isArray(clone.array) && clone.array !== original.array, 'array-type-identity')
    requireCheck(clone.array[0] === 1 && clone.array[1] === 'two', 'array-primitives')
    requireCheck(clone.array[2] !== original.array[2] && clone.array[2].nested === true, 'array-nested-object')
    requireCheck(clone.date instanceof Date && clone.date !== original.date, 'date-type-identity')
    requireCheck(clone.date.getTime() === 1700000000123, 'date-value')
    requireCheck(clone.regexp instanceof RegExp && clone.regexp !== original.regexp, 'regexp-type-identity')
    requireCheck(clone.regexp.source === 'a+' && clone.regexp.flags === 'gi', 'regexp-value')
    requireCheck(clone.map instanceof Map && clone.map !== original.map, 'map-type-identity')
    const clonedMapValue = clone.map.get('key')
    requireCheck(clonedMapValue && clonedMapValue !== original.map.get('key') && clonedMapValue.deep === 1, 'map-nested-value')
    requireCheck(clone.set instanceof Set && clone.set !== original.set, 'set-type-identity')
    requireCheck(clone.set.has(2) && clone.set.has(3) && clone.set.has(5) && clone.set.size === 3, 'set-values')
    requireCheck(clone.buffer instanceof ArrayBuffer && clone.buffer !== buffer, 'array-buffer-type-identity')
    requireCheck(Array.from(new Uint8Array(clone.buffer)).join(',') === '1,2,3,4,5,6,7,8', 'array-buffer-bytes')
    requireCheck(clone.typed instanceof Uint8Array && clone.typed !== original.typed, 'typed-array-type-identity')
    requireCheck(clone.typed.buffer === clone.buffer, 'typed-array-buffer-identity')
    requireCheck(Array.from(clone.typed).join(',') === '3,4,5,6', 'typed-array-window')
    requireCheck(clone.view instanceof DataView && clone.view !== original.view, 'data-view-type-identity')
    requireCheck(clone.view.buffer === clone.buffer && clone.view.byteOffset === 1 && clone.view.byteLength === 4, 'data-view-window')
    requireCheck(clone.error instanceof TypeError && clone.error !== original.error, 'error-type-identity')
    requireCheck(clone.error.message === 'typed failure', 'error-message')
    requireCheck(clone.cycle === clone, 'cycle-identity')
    requireCheck(clone.shared === clone.again, 'shared-reference-identity')
    requireCheck(clone.shared !== shared && clone.shared.nested === 'shared', 'shared-reference-cloned')

    clone.array[0] = 99
    requireCheck(original.array[0] === 1, 'clone-independence')

    const emptyTransfer = structuredClone({ x: 7 }, { transfer: [] })
    requireCheck(emptyTransfer.x === 7, 'empty-transfer-options')

    if (typeof SharedArrayBuffer === 'function') {
      const sharedBuffer = new SharedArrayBuffer(2)
      const sharedBytes = new Uint8Array(sharedBuffer)
      sharedBytes[0] = 11
      const sharedPair = structuredClone([sharedBuffer, sharedBuffer])
      requireCheck(sharedPair[0] instanceof SharedArrayBuffer && sharedPair[0] !== sharedBuffer, 'shared-array-buffer-type-identity')
      requireCheck(sharedPair[0] === sharedPair[1], 'shared-array-buffer-reference-identity')
      requireCheck(new Uint8Array(sharedPair[0])[0] === 11, 'shared-array-buffer-reads-shared-memory')
      new Uint8Array(sharedPair[0])[1] = 12
      requireCheck(sharedBytes[1] === 12, 'shared-array-buffer-writes-shared-memory')
    }

    if (typeof WebAssembly === 'object' && typeof WebAssembly.Module === 'function') {
      const emptyModuleBytes = new Uint8Array([0, 97, 115, 109, 1, 0, 0, 0])
      const wasmModule = new WebAssembly.Module(emptyModuleBytes)
      const wasmPair = structuredClone([wasmModule, wasmModule])
      requireCheck(wasmPair[0] instanceof WebAssembly.Module && wasmPair[0] !== wasmModule, 'wasm-module-type-identity')
      requireCheck(wasmPair[0] === wasmPair[1], 'wasm-module-reference-identity')
    }

    capture('function', () => structuredClone(function unsupported() {}))
    capture('symbol', () => structuredClone(Symbol('unsupported')))
    capture('promise', () => structuredClone(Promise.resolve(1)))
    capture('weakMap', () => structuredClone(new WeakMap()))
    capture('proxy', () => structuredClone(new Proxy({}, {})))
    capture('transfer', () => structuredClone({ x: 1 }, { transfer: [new ArrayBuffer(1)] }))
    for (const name of ['function', 'symbol', 'promise', 'weakMap', 'proxy', 'transfer']) {
      requireCheck(rejections[name].threw, 'rejects-' + name)
      requireCheck(rejections[name].instance, 'rejection-error-realm-' + name)
      requireCheck(rejections[name].name === 'DataCloneError', 'rejection-name-' + name)
      requireCheck(rejections[name].text.startsWith('DataCloneError:'), 'rejection-string-' + name)
      requireCheck(!rejections[name].text.startsWith('DataCloneError: DataCloneError:'), 'rejection-string-no-duplicate-' + name)
    }

    const getterError = new Error('getter boom')
    let getterOriginal = false
    try {
      structuredClone({ get value() { throw getterError } })
    } catch (error) {
      getterOriginal = error === getterError
    }
    requireCheck(getterOriginal, 'getter-exception-propagates')

    return finish(true)
  } catch (error) {
    return finish(false, String(error && error.message || error))
  }
})()
)emoonjs";
  return source;
}

bool eval_probe(EmoonV8ContextHandle context, const char* label,
                const std::string& source) {
  const std::string filename = std::string(label) + "-structured-clone.js";
  EmoonOwnedBuf out{nullptr, 0};
  EmoonResult result = emoon_v8_eval_script(
      context, make_slice(source), make_slice(filename), &out);
  if (result.status != EMOON_OK) {
    print_result_error(label, result);
    emoon_buf_free(result.error);
    return false;
  }
  if (!out.ptr || !out.len) {
    std::fprintf(stderr, "%s probe returned no JSON\n", label);
    return false;
  }
  std::printf("%s=%.*s\n", label, static_cast<int>(out.len),
              reinterpret_cast<const char*>(out.ptr));
  emoon_buf_free(out);
  return true;
}

}  // namespace

int main() {
  EmoonSlice version = emoon_node_shim_version();
  const std::string version_text(
      reinterpret_cast<const char*>(version.ptr), version.len);
  if (version_text.rfind("shim-stub:", 0) == 0) {
    std::printf("stub=1\n");
    return 0;
  }

  Runtime runtime;
  EmoonResult init = emoon_node_platform_init(2);
  if (init.status != EMOON_OK) {
    print_result_error("platform init", init);
    emoon_buf_free(init.error);
    return 2;
  }
  runtime.platform = true;

  EmoonResult isolate = emoon_v8_isolate_create();
  if (isolate.status != EMOON_OK) {
    print_result_error("isolate create", isolate);
    emoon_buf_free(isolate.error);
    return 3;
  }
  runtime.isolate = isolate.handle;

  EmoonResult preload = emoon_v8_context_create(
      runtime.isolate, EMOON_CTX_PRELOAD, nullptr, nullptr);
  if (preload.status != EMOON_OK) {
    print_result_error("preload context create", preload);
    emoon_buf_free(preload.error);
    return 4;
  }
  runtime.preload = preload.handle;

  EmoonResult renderer = emoon_v8_context_create(
      runtime.isolate, EMOON_CTX_RENDERER, nullptr, nullptr);
  if (renderer.status != EMOON_OK) {
    print_result_error("renderer context create", renderer);
    emoon_buf_free(renderer.error);
    return 5;
  }
  runtime.renderer = renderer.handle;

  const std::string& source = probe_source();
  const bool preload_ok = eval_probe(runtime.preload, "preload", source);
  const bool renderer_ok = eval_probe(runtime.renderer, "renderer", source);
  return preload_ok && renderer_ok ? 0 : 6;
}
`

const scratchRoot = process.env.EMOON_STRUCTURED_CLONE_SCRATCH ??
  tmpdir()
mkdirSync(scratchRoot, { recursive: true })
const work = mkdtempSync(join(scratchRoot, 'structured-clone-'))

try {
  const harnessCpp = join(work, 'structured_clone_harness.cpp')
  const harnessBin = join(work, 'structured_clone_harness')
  writeFileSync(harnessCpp, harnessSource)

  const baseArgs = [
    '-std=c++20',
    '-O0',
    '-I', includeDir,
    '-I', libnodeInclude,
    harnessCpp,
    '-o', harnessBin,
  ]
  const attempts = [
    [...baseArgs, shimLib, '-pthread', '-ldl', '-lm'],
  ]
  const libDir = join(libnodeDir, 'lib')
  if (existsSync(libDir)) {
    const libs = readdirSync(libDir)
      .filter((name) => name.endsWith('.a'))
      .sort()
      .map((name) => join(libDir, name))
    if (libs.length > 0) {
      attempts.push([
        ...baseArgs,
        '-Wl,--start-group', shimLib, ...libs, '-Wl,--end-group',
        '-pthread', '-ldl', '-lm',
      ])
    }
  }

  const compileErrors = []
  let compiled = false
  for (const args of attempts) {
    const compile = spawnSync(compiler, args, { encoding: 'utf8', timeout: 120000 })
    if (!compile.error && compile.status === 0) {
      compiled = true
      break
    }
    compileErrors.push(compile.error?.message ?? compile.stderr ?? `exit ${compile.status}`)
  }
  assert.ok(compiled, `structuredClone harness build failed:\n${compileErrors.join('\n---\n')}`)

  const run = spawnSync(harnessBin, [], { encoding: 'utf8', timeout: 15000 })
  assert.ifError(run.error)
  if (run.stdout.includes('stub=1')) {
    console.log('structuredClone test skipped: shim was built without static libnode')
  } else {
    assert.equal(run.status, 0, `harness failed\nstdout:\n${run.stdout}\nstderr:\n${run.stderr}`)
    const observed = {}
    for (const line of run.stdout.trim().split('\n')) {
      const separator = line.indexOf('=')
      if (separator > 0) observed[line.slice(0, separator)] = line.slice(separator + 1)
    }
    const summary = {}
    for (const label of ['preload', 'renderer']) {
      assert.ok(observed[label], `${label} probe output missing\nstdout:\n${run.stdout}\nstderr:\n${run.stderr}`)
      const outcome = JSON.parse(observed[label])
      assert.equal(
        outcome.pass,
        true,
        `${label} structuredClone probe failed: ${outcome.error}\n${JSON.stringify(outcome, null, 2)}`,
      )
      summary[label] = {
        checks: Object.keys(outcome.checks).length,
        rejections: Object.keys(outcome.rejections).length,
      }
    }
    console.log('structuredClone isolated preload/renderer PASS:', JSON.stringify(summary))
  }
} finally {
  rmSync(work, { recursive: true, force: true })
}
