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
      "export const base = 40; export function add(a, b) { return a + b; } export default 'math-default';",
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
      "export const base = 40; export function add(a, b) { return a + b; } export default 'math-default';",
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
    #|import defName, { add } from './math.js';
    #|import * as re from './reexport.js';
    #|globalThis.__esmResult = {
    #|  defName,
    #|  sum: add(re.baseVal, 2),
    #|  tag: re.tag,
    #|  metaUrl: import.meta.url,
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
