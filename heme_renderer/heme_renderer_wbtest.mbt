///|
test "heme renderer realm evaluates scripts, JSON, measure hook, microtasks, and disposes cleanly" {
  let realm = match create_heme_renderer_realm() {
    Ok(r) => r
    Err(e) => fail(e)
  }
  assert_eq(realm.backend_name, "heme")
  assert_true((realm.eval_script)("globalThis.x = 20 + 22;", "<test>") is Ok(_))
  assert_eq((realm.eval_json)("globalThis.x", "<test>"), Some("42"))
  assert_eq((realm.eval_json)("undefined", "<test>"), None)
  assert_true((realm.install_measure)(fn(req) { "ok:" + req }))
  assert_false((realm.install_measure)(fn(req) { req }))
  assert_eq(
    (realm.eval_json)("__emoonMeasureSnapshot('box')", "<measure>"),
    Some("\"ok:box\""),
  )
  assert_true(
    (realm.eval_script)(
      "globalThis.p = 0; Promise.resolve(7).then(v => { globalThis.p = v; });",
      "<promise>",
    )
      is Ok(_),
  )
  assert_true((realm.drain_microtasks)() is Ok(_))
  assert_eq((realm.eval_json)("globalThis.p", "<promise>"), Some("7"))
  (realm.dispose)()
  assert_true((realm.eval_script)("1", "<after-dispose>") is Err(_))
  assert_eq((realm.eval_json)("1", "<after-dispose>"), None)
}

///|
test "separate heme preload and renderer contexts isolate globals, symbols, and prototypes" {
  let preload = match create_heme_renderer_realm() {
    Ok(r) => r
    Err(e) => fail(e)
  }
  let renderer = match create_heme_renderer_realm() {
    Ok(r) => r
    Err(e) => fail(e)
  }
  defer {
    (preload.dispose)()
    (renderer.dispose)()
  }
  assert_true(
    (preload.eval_script)(
      "globalThis.__secretPreload = 'top-secret'; globalThis.__secretSym = Symbol('s'); Function('x', 'globalThis.__fnOk = x * 2')(21);",
      "<preload>",
    )
      is Ok(_),
  )
  assert_eq((preload.eval_json)("globalThis.__fnOk", "<preload>"), Some("42"))
  assert_eq(
    (renderer.eval_json)("typeof globalThis.__secretPreload", "<renderer>"),
    Some("\"undefined\""),
  )
  assert_eq(
    (renderer.eval_json)("typeof globalThis.__secretSym", "<renderer>"),
    Some("\"undefined\""),
  )
  assert_true(
    (renderer.eval_script)("Object.prototype.__polluted = 'yes';", "<renderer>")
      is Ok(_),
  )
  assert_eq(
    (preload.eval_json)("typeof ({}).__polluted", "<preload>"),
    Some("\"undefined\""),
  )
}

///|
test "CompiledScript cache shares AST across realms without leaking mutable state" {
  let pad = StringBuilder::new()
  for i = 0; i < 60; i = i + 1 {
    pad.write_string("// padding comment line for cache threshold " + i.to_string() + "\n")
  }
  let shared_script = pad.to_string() +
    "globalThis.__cachedCounter = (globalThis.__cachedCounter || 0) + 1; globalThis.__arr = [1, 2, 3];"
  assert_true(shared_script.length() >= 1024)

  let r1 = match create_heme_renderer_realm() {
    Ok(r) => r
    Err(e) => fail(e)
  }
  let r2 = match create_heme_renderer_realm() {
    Ok(r) => r
    Err(e) => fail(e)
  }
  defer {
    (r1.dispose)()
    (r2.dispose)()
  }

  assert_true((r1.eval_script)(shared_script, "<shared-bootstrap>") is Ok(_))
  assert_true((r1.eval_script)("globalThis.__arr.push(99);", "<mutate>") is Ok(_))
  assert_eq((r1.eval_json)("globalThis.__arr.length", "<check>"), Some("4"))

  assert_true((r2.eval_script)(shared_script, "<shared-bootstrap>") is Ok(_))
  assert_eq((r2.eval_json)("globalThis.__cachedCounter", "<check>"), Some("1"))
  assert_eq((r2.eval_json)("globalThis.__arr.length", "<check>"), Some("3"))
}

///|
test "heme renderer realm supports ES modules (named, default, namespace, re-export, import.meta.url, dynamic import)" {
  let realm = match create_heme_renderer_realm() {
    Ok(r) => r
    Err(e) => fail(e)
  }
  defer {
    (realm.dispose)()
  }
  assert_true(
    (realm.register_module)(
      "file:///app/index.js",
      "./math.js",
      "file:///app/math.js",
      "export const base = 40; export const mathMain = import.meta.main; export function add(a, b) { return a + b; } export default 'math-default';",
    )
      is Ok(_),
  )
  assert_true(
    (realm.register_module)(
      "file:///app/index.js",
      "./reexport.js",
      "file:///app/reexport.js",
      "export { base as baseVal } from './math.js'; export const tag = 'import should stay in string';",
    )
      is Ok(_),
  )
  assert_true(
    (realm.register_module)(
      "file:///app/reexport.js",
      "./math.js",
      "file:///app/math.js",
      "export const base = 40; export const mathMain = import.meta.main; export function add(a, b) { return a + b; } export default 'math-default';",
    )
      is Ok(_),
  )
  assert_true(
    (realm.register_module)(
      "file:///app/index.js",
      "./lazy.js",
      "file:///app/lazy.js",
      "export const loaded = 'lazy-ok';",
    )
      is Ok(_),
  )
  let entry =
    #|import defName, { add, mathMain } from './math.js';
    #|import * as re from './reexport.js';
    #|globalThis.__esmResult = {
    #|  defName,
    #|  sum: add(re.baseVal, 2),
    #|  tag: re.tag,
    #|  metaUrl: import.meta.url,
    #|  metaMain: import.meta.main,
    #|  depMain: mathMain,
    #|};
    #|import('./lazy.js').then(m => { globalThis.__esmLazy = m.loaded; });
  match (realm.eval_module)(entry, "file:///app/index.js") {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  assert_true((realm.drain_microtasks)() is Ok(_))
  assert_eq(
    (realm.eval_json)("globalThis.__esmResult.sum", "<check>"),
    Some("42"),
  )
  assert_eq(
    (realm.eval_json)("globalThis.__esmResult.defName", "<check>"),
    Some("\"math-default\""),
  )
  assert_eq(
    (realm.eval_json)("globalThis.__esmResult.tag", "<check>"),
    Some("\"import should stay in string\""),
  )
  assert_eq(
    (realm.eval_json)("globalThis.__esmResult.metaUrl", "<check>"),
    Some("\"file:///app/index.js\""),
  )
  assert_eq(
    (realm.eval_json)("globalThis.__esmResult.metaMain", "<check>"),
    Some("true"),
  )
  assert_eq(
    (realm.eval_json)("globalThis.__esmResult.depMain", "<check>"),
    Some("false"),
  )
  assert_eq(
    (realm.eval_json)("globalThis.__esmLazy", "<check>"),
    Some("\"lazy-ok\""),
  )
}

///|
test "heme renderer ESM scanner preserves regex literals and handles multi/destructured/deferred exports" {
  let realm = match create_heme_renderer_realm() {
    Ok(r) => r
    Err(e) => fail(e)
  }
  defer {
    (realm.dispose)()
  }
  let mod_src =
    #|export { lateVal };
    #|export const a = 1, b = 2;
    #|export const { p, q: qAlias } = { p: 10, q: 20 };
    #|export const [first, second] = [3, 4];
    #|const reQuote = /don't/;
    #|const reKeyword = /export default /;
    #|export const regexOk = reQuote.test("don't") && reKeyword.test("export default 1");
    #|const lateVal = 99;
  assert_true(
    (realm.register_module)(
      "file:///app/edge-entry.js",
      "./edge.js",
      "file:///app/edge.js",
      mod_src,
    )
      is Ok(_),
  )
  let entry =
    #|import { a /* keep */, b, p, qAlias, first, second, regexOk, lateVal } from './edge.js';
    #|globalThis.__esmEdge = {
    #|  sum: a + b + p + qAlias + first + second,
    #|  regexOk,
    #|  lateVal,
    #|};
  match (realm.eval_module)(entry, "file:///app/edge-entry.js") {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  assert_eq(
    (realm.eval_json)("globalThis.__esmEdge.sum", "<check>"),
    Some("40"),
  )
  assert_eq(
    (realm.eval_json)("globalThis.__esmEdge.regexOk", "<check>"),
    Some("true"),
  )
  assert_eq(
    (realm.eval_json)("globalThis.__esmEdge.lateVal", "<check>"),
    Some("99"),
  )
}

///|
test "heme renderer set_module_resolver resolves unpreloaded relative modules on demand" {
  let realm = match create_heme_renderer_realm() {
    Ok(r) => r
    Err(e) => fail(e)
  }
  defer {
    (realm.dispose)()
  }
  (realm.set_module_resolver)(
    Some(fn(parent, spec) {
      if parent == "app/entry.js" && spec == "./dep.js" {
        Some(("app/dep.js", "export const answer = 42;"))
      } else {
        None
      }
    }),
  )
  let entry =
    #|import { answer } from './dep.js';
    #|globalThis.__resolvedAnswer = answer;
  match (realm.eval_module)(entry, "app/entry.js") {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  assert_eq(
    (realm.eval_json)("globalThis.__resolvedAnswer", "<check>"),
    Some("42"),
  )
}

///|
test "heme renderer ESM transformer handles ES2022 string names, import attributes, regex control parens, methods, templates, and shebang" {
  let realm = match create_heme_renderer_realm() {
    Ok(r) => r
    Err(e) => fail(e)
  }
  defer {
    (realm.dispose)()
  }
  let dep_src =
    #|#!/usr/bin/env node
    #|const val = 7;
    #|const pair = 35;
    #|export { val as "default", pair as "a,b" };
    #|export function* gen() { yield 10; }
  assert_true(
    (realm.register_module)(
      "file:///app/modern.js",
      "./dep.js",
      "file:///app/dep.js",
      dep_src,
    )
      is Ok(_),
  )
  assert_true(
    (realm.register_module)(
      "file:///app/modern.js",
      "./side.js",
      "file:///app/side.js",
      "globalThis.__sideRan = true;",
    )
      is Ok(_),
  )
  assert_true(
    (realm.register_module)(
      "file:///app/modern.js",
      "./lazy.js",
      "file:///app/lazy.js",
      "export const v = 'ok';",
    )
      is Ok(_),
  )
  let entry =
    #|#!/usr/bin/env node
    #|import "./side.js" with { type: "json" };
    #|import { "default" as defVal, "a,b" as pairVal, gen } from "./dep.js" assert { type: "json" };
    #|const helper = { export: 1, import(x) { return x + 2; } };
    #|class Importer { import(x) { return x + 3; } }
    #|let idx = 10;
    #|const half = idx++ / 2;
    #|let reHit = false;
    #|if (half === 5) reHit = /don't/.test("don't");
    #|const tplUrl = `${import.meta.url}`;
    #|const dynP = import("./lazy.js");
    #|globalThis.__modern = {
    #|  sum: defVal + pairVal,
    #|  genVal: gen().next().value,
    #|  helperVal: helper.import(4),
    #|  classVal: new Importer().import(5),
    #|  reHit,
    #|  tplUrl,
    #|  sideRan: !!globalThis.__sideRan,
    #|};
    #|dynP.then(m => { globalThis.__modernLazy = m.v; });
  match (realm.eval_module)(entry, "file:///app/modern.js") {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  assert_true((realm.drain_microtasks)() is Ok(_))
  assert_eq(
    (realm.eval_json)("globalThis.__modern.sum", "<check>"),
    Some("42"),
  )
  assert_eq(
    (realm.eval_json)("globalThis.__modern.genVal", "<check>"),
    Some("10"),
  )
  assert_eq(
    (realm.eval_json)("globalThis.__modern.helperVal", "<check>"),
    Some("6"),
  )
  assert_eq(
    (realm.eval_json)("globalThis.__modern.classVal", "<check>"),
    Some("8"),
  )
  assert_eq(
    (realm.eval_json)("globalThis.__modern.reHit", "<check>"),
    Some("true"),
  )
  assert_eq(
    (realm.eval_json)("globalThis.__modern.tplUrl", "<check>"),
    Some("\"file:///app/modern.js\""),
  )
  assert_eq(
    (realm.eval_json)("globalThis.__modern.sideRan", "<check>"),
    Some("true"),
  )
  assert_eq(
    (realm.eval_json)("globalThis.__modernLazy", "<check>"),
    Some("\"ok\""),
  )
}

///|
test "heme renderer ESM transformer handles ASI regex after import/reexport, regex in method params, and string escape bounds" {
  let realm = match create_heme_renderer_realm() {
    Ok(r) => r
    Err(e) => fail(e)
  }
  defer {
    (realm.dispose)()
  }
  assert_true(
    (realm.register_module)(
      "file:///app/p1.js",
      "./side.js",
      "file:///app/side.js",
      "globalThis.__p1Side = 1;",
    )
      is Ok(_),
  )
  assert_true(
    (realm.register_module)(
      "file:///app/p1.js",
      "./ns.js",
      "file:///app/ns.js",
      "export const k = 99;",
    )
      is Ok(_),
  )
  let entry =
    #|import "./side.js"
    #|/don't/.test("don't")
    #|export * as "ns\u{41}\x42" from "./ns.js"
    #|/won't/.test("won't")
    #|class RegexParam { import(x = /[)]/.source) { return x; } }
    #|export const rp = new RegexParam().import();
    #|globalThis.__p1Out = { side: globalThis.__p1Side, rp };
  match (realm.eval_module)(entry, "file:///app/p1.js") {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  assert_eq(
    (realm.eval_json)("globalThis.__p1Out.side", "<check>"),
    Some("1"),
  )
  assert_eq(
    (realm.eval_json)("globalThis.__p1Out.rp", "<check>"),
    Some("\"[)]\""),
  )
}

///|
test "heme renderer ESM transformer keeps named imports live across circular modules" {
  let realm = match create_heme_renderer_realm() {
    Ok(r) => r
    Err(e) => fail(e)
  }
  defer {
    (realm.dispose)()
  }
  let core_src =
    #|import { members } from './util.js';
    #|export const globalConfig = { jitless: false };
    #|export function probe() { return members(); }
  let util_src =
    #|import { globalConfig } from './core.js';
    #|export function members() { return globalConfig.jitless === false ? 'live' : 'stale'; }
  assert_true(
    (realm.register_module)(
      "file:///app/live-entry.js",
      "./core.js",
      "file:///app/core.js",
      core_src,
    )
      is Ok(_),
  )
  assert_true(
    (realm.register_module)(
      "file:///app/core.js",
      "./util.js",
      "file:///app/util.js",
      util_src,
    )
      is Ok(_),
  )
  let entry =
    #|import { probe, globalConfig } from './core.js';
    #|const box = { globalConfig };
    #|const keys = { globalConfig: 1 };
    #|globalThis.__liveCycle = probe() === 'live' && box.globalConfig === globalConfig && keys.globalConfig === 1 && ({ ...globalConfig }).jitless === false;
  match (realm.eval_module)(entry, "file:///app/live-entry.js") {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  assert_eq(
    (realm.eval_json)("globalThis.__liveCycle", "<check>"),
    Some("true"),
  )
}
