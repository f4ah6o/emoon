///|
/// Pure MoonBit `f4ah6o/heme` JS realm adapter for `f4ah6o/emoon`.
///
/// Uses `@engine.Context` directly and depends only on `f4ah6o/heme/engine` and
/// `f4ah6o/emoon/host_ffi`, releasing all transient `JsHandle` roots on every
/// eval/callback boundary.
///
/// Optimizations:
/// - Clones a pre-initialized `@js.Runtime` bootstrap template via
///   `@engine.Context::new()` (skipping repeated `init_atoms` & 13 builtin
///   installers after process-wide template warmup).
/// - Shares immutable `CompiledScript` ASTs across Main/Preload/Renderer realms
///   and document reloads via a bounded process-wide cache (max 64 entries).
/// - Lazily resolves `JSON.stringify` via `get_global`/`get_property` (zero JS
///   parse/eval at realm creation).
/// - Emits decomposed `EMOON_PROFILE` timing lines when `EMOON_STARTUP_PROFILE=1`.

///|
pub(all) struct HemeRealm {
  backend_name : String
  eval_script : (String, String) -> Result[Unit, String]
  eval_module : (String, String) -> Result[Unit, String]
  register_module : (String, String, String, String) -> Result[Unit, String]
  set_module_resolver : (((String, String) -> (String, String)?)?) -> Unit
  eval_json : (String, String) -> String?
  call_global_str : (String, Array[String]) -> Result[String?, String]
  collect_garbage : () -> Unit
  install_measure : ((String) -> String) -> Bool
  install_host_function : (String, (String) -> String) -> Bool
  drain_microtasks : () -> Result[Unit, String]
  dispose : () -> Unit
}

///|
let startup_profile_flag : Ref[Bool?] = { val: None }

///|
let use_cold_ctx_flag : Ref[Bool?] = { val: None }

///|
let disable_compiled_cache_flag : Ref[Bool?] = { val: None }

///|
let resource_counters_flag : Ref[Bool?] = { val: None }

///|
let live_contexts : Ref[Int] = { val: 0 }

///|
let total_contexts_created : Ref[Int] = { val: 0 }

///|
let total_contexts_disposed : Ref[Int] = { val: 0 }

///|
let live_handles : Ref[Int] = { val: 0 }

///|
let live_host_functions : Ref[Int] = { val: 0 }

///|
let bootstrap_template_warmed : Ref[Bool] = { val: false }

///|
let compiled_script_cache : Map[String, @engine.CompiledScript] = {}

///|
let compiled_script_cache_max_entries : Int = 64

///|
let compiled_script_cache_min_bytes : Int = 1024

///|
let compiled_script_cache_max_bytes : Int = 524288

///|
let eval_json_compiled_cache : Map[String, @engine.CompiledScript] = {}

///|
let eval_json_cache_max_entries : Int = 32

///|
let eval_json_cache_max_bytes : Int = 128

///|
/// Strip leading indentation, blank lines, and whole-line `//` comments from
/// static embedded JS bootstraps to reduce `heme` lex/parse overhead on cold
/// startup. Preserves multi-line template literals verbatim.
pub fn compact_js_source(src : String) -> String {
  let n = src.length()
  let buf = StringBuilder::new(size_hint=n)
  let mut i = 0
  let mut in_template = false
  while i < n {
    let mut line_end = i
    while line_end < n && src.code_unit_at(line_end).to_int() != 10 {
      line_end += 1
    }
    if in_template {
      buf.write_string(src[i:line_end].to_owned())
      if line_end < n {
        buf.write_char('\n')
      }
      let mut k = i
      while k < line_end {
        let cu = src.code_unit_at(k).to_int()
        if cu == 92 {
          k += 2
          continue
        }
        if cu == 96 {
          in_template = !in_template
        }
        k += 1
      }
    } else {
      let mut j = i
      while j < line_end {
        let cu = src.code_unit_at(j).to_int()
        if cu == 32 || cu == 9 {
          j += 1
        } else {
          break
        }
      }
      let is_empty = j == line_end
      let is_comment = j + 1 < line_end &&
        src.code_unit_at(j).to_int() == 47 &&
        src.code_unit_at(j + 1).to_int() == 47
      if !is_empty && !is_comment {
        buf.write_string(src[j:line_end].to_owned())
        if line_end < n {
          buf.write_char('\n')
        }
        let mut k = j
        let mut in_sq = false
        let mut in_dq = false
        while k < line_end {
          let cu = src.code_unit_at(k).to_int()
          if in_sq {
            if cu == 92 {
              k += 2
              continue
            }
            if cu == 39 {
              in_sq = false
            }
          } else if in_dq {
            if cu == 92 {
              k += 2
              continue
            }
            if cu == 34 {
              in_dq = false
            }
          } else if cu == 47 &&
            k + 1 < line_end &&
            src.code_unit_at(k + 1).to_int() == 47 {
            break
          } else if cu == 39 {
            in_sq = true
          } else if cu == 34 {
            in_dq = true
          } else if cu == 96 {
            in_template = !in_template
          }
          k += 1
        }
      }
    }
    i = if line_end < n { line_end + 1 } else { n }
  }
  buf.to_string()
}

///|
pub fn startup_profile_enabled() -> Bool {
  match startup_profile_flag.val {
    Some(v) => v
    None => {
      let enabled = @env.get_env_var("EMOON_STARTUP_PROFILE") == Some("1")
      startup_profile_flag.val = Some(enabled)
      enabled
    }
  }
}

///|
fn use_cold_ctx_enabled() -> Bool {
  match use_cold_ctx_flag.val {
    Some(v) => v
    None => {
      let enabled = @env.get_env_var("EMOON_HEME_USE_COLD_CTX") == Some("1")
      use_cold_ctx_flag.val = Some(enabled)
      enabled
    }
  }
}

///|
fn disable_compiled_cache_enabled() -> Bool {
  match disable_compiled_cache_flag.val {
    Some(v) => v
    None => {
      let enabled = @env.get_env_var("EMOON_HEME_DISABLE_COMPILED_CACHE") == Some("1")
      disable_compiled_cache_flag.val = Some(enabled)
      enabled
    }
  }
}

///|
pub fn startup_profile_now_ms() -> UInt64 {
  @host_ffi.now_ms()
}

///|
pub fn startup_profile_log(phase : String, detail : String) -> Unit {
  if startup_profile_enabled() {
    println("EMOON_PROFILE " + phase + " " + detail)
  }
}

///|
pub fn resource_counters_enabled() -> Bool {
  match resource_counters_flag.val {
    Some(v) => v
    None => {
      let enabled = @env.get_env_var("EMOON_RESOURCE_COUNTERS") == Some("1")
      resource_counters_flag.val = Some(enabled)
      enabled
    }
  }
}

///|
fn emit_resource_counters(event : String) -> Unit {
  if resource_counters_enabled() {
    println(
      "EMOON_COUNTERS event=" +
      event +
      " live_contexts=" +
      live_contexts.val.to_string() +
      " total_created=" +
      total_contexts_created.val.to_string() +
      " total_disposed=" +
      total_contexts_disposed.val.to_string() +
      " live_handles=" +
      live_handles.val.to_string() +
      " live_host_functions=" +
      live_host_functions.val.to_string() +
      " compiled_cache_entries=" +
      (compiled_script_cache.length() + eval_json_compiled_cache.length()).to_string(),
    )
  }
}

///|
fn release_if_handle(ctx : @engine.Context, v : @engine.JsValue) -> Unit {
  match v {
    Object(h) | Array(h) | Function(h) | Symbol(h) | Exception(h) =>
      ctx.release_handle(h)
    _ => ()
  }
}

///|
fn format_engine_error(e : @engine.JsError) -> String {
  if e.stack.length() > 0 {
    e.stack
  } else if e.message.length() > 0 {
    e.name + ": " + e.message
  } else {
    e.name
  }
}

///|
fn resolve_json_stringify_handle(
  ctx : @engine.Context,
) -> Result[@engine.JsHandle, String] {
  try {
    let json_val = ctx.get_global("JSON")
    match json_val {
      Object(json_h) => {
        let fn_val = try {
          ctx.get_property(json_h, "stringify")
        } catch {
          @engine.EngineError(e) => {
            ctx.release_handle(json_h)
            return Err("heme: JSON.stringify lookup failed: " + format_engine_error(e))
          }
        }
        ctx.release_handle(json_h)
        match fn_val {
          Function(h) => Ok(h)
          other => {
            release_if_handle(ctx, other)
            Err("heme: JSON.stringify is not a function")
          }
        }
      }
      other => {
        release_if_handle(ctx, other)
        Err("heme: global JSON is not an object")
      }
    }
  } catch {
    @engine.EngineError(e) => Err("heme: JSON.stringify lookup failed: " + format_engine_error(e))
  }
}

///|
fn eval_with_compiled_cache(
  ctx : @engine.Context,
  source : String,
  filename : String,
) -> Result[Unit, String] {
  let profile = startup_profile_enabled()
  let src_len = source.length()
  let eligible = !disable_compiled_cache_enabled() &&
    src_len >= compiled_script_cache_min_bytes &&
    src_len <= compiled_script_cache_max_bytes
  if eligible {
    match compiled_script_cache.get(source) {
      Some(compiled) => {
        let t0 = if profile { startup_profile_now_ms() } else { 0UL }
        try {
          let v = ctx.eval_compiled(compiled, filename~)
          release_if_handle(ctx, v)
          if profile {
            let eval_ms = startup_profile_now_ms() - t0
            startup_profile_log(
              "js.eval",
              "file=" + filename + " bytes=" + src_len.to_string() +
              " cache_hit=true parse_ms=0 eval_ms=" + eval_ms.to_string(),
            )
          }
          Ok(())
        } catch {
          @engine.EngineError(e) => Err(format_engine_error(e))
        }
      }
      None => {
        let t_parse0 = if profile { startup_profile_now_ms() } else { 0UL }
        let compiled = try {
          @engine.compile_script(source, filename~)
        } catch {
          @engine.EngineError(e) => return Err(format_engine_error(e))
        }
        let t_parse1 = if profile { startup_profile_now_ms() } else { 0UL }
        if compiled_script_cache.length() < compiled_script_cache_max_entries {
          compiled_script_cache.set(source, compiled)
        }
        try {
          let v = ctx.eval_compiled(compiled, filename~)
          release_if_handle(ctx, v)
          if profile {
            let t_eval1 = startup_profile_now_ms()
            let parse_ms = t_parse1 - t_parse0
            let eval_ms = t_eval1 - t_parse1
            startup_profile_log(
              "js.eval",
              "file=" + filename + " bytes=" + src_len.to_string() +
              " cache_hit=false parse_ms=" + parse_ms.to_string() +
              " eval_ms=" + eval_ms.to_string(),
            )
          }
          Ok(())
        } catch {
          @engine.EngineError(e) => Err(format_engine_error(e))
        }
      }
    }
  } else {
    let t0 = if profile { startup_profile_now_ms() } else { 0UL }
    try {
      let v = ctx.eval(source, filename~)
      release_if_handle(ctx, v)
      if profile && src_len >= 256 {
        let total_ms = startup_profile_now_ms() - t0
        startup_profile_log(
          "js.eval",
          "file=" + filename + " bytes=" + src_len.to_string() +
          " cache_hit=skip total_ms=" + total_ms.to_string(),
        )
      }
      Ok(())
    } catch {
      @engine.EngineError(e) => Err(format_engine_error(e))
    }
  }
}

///|
/// Token-aware JS ESM-to-host-hook transformer shared by Renderer, Main, and
/// `ELECTRON_RUN_AS_NODE=1` CLI execution. Preserves string literals, template
/// literals (including `${...}` expressions), comments, and regex literals.
pub fn esm_transform_js() -> String {
  let s =
    #|  function skipString(src, i) {
    #|    const q = src[i++];
    #|    while (i < src.length) {
    #|      const c = src[i++];
    #|      if (c === '\\') { i++; continue; }
    #|      if (c === q) return i;
    #|    }
    #|    return i;
    #|  }
    #|  function decodeJsString(lit) {
    #|    const inner = lit.slice(1, -1);
    #|    let out = '';
    #|    for (let i = 0; i < inner.length; i++) {
    #|      const c = inner[i];
    #|      if (c !== '\\') { out += c; continue; }
    #|      i++;
    #|      if (i >= inner.length) break;
    #|      const e = inner[i];
    #|      if (e === '\r') { if (inner[i + 1] === '\n') i++; continue; }
    #|      if (e === '\n' || e === '\u2028' || e === '\u2029') continue;
    #|      if (e === 'n') out += '\n';
    #|      else if (e === 'r') out += '\r';
    #|      else if (e === 't') out += '\t';
    #|      else if (e === 'b') out += '\b';
    #|      else if (e === 'f') out += '\f';
    #|      else if (e === 'v') out += '\v';
    #|      else if (e === '0') out += '\0';
    #|      else if (e === 'x') {
    #|        const hex = inner.slice(i + 1, i + 3);
    #|        if (/^[0-9a-fA-F]{2}$/.test(hex)) {
    #|          out += String.fromCharCode(parseInt(hex, 16));
    #|          i += 2;
    #|        } else {
    #|          out += 'x';
    #|        }
    #|      } else if (e === 'u') {
    #|        if (inner[i + 1] === '{') {
    #|          const end = inner.indexOf('}', i + 2);
    #|          const hex = end > i + 2 ? inner.slice(i + 2, end) : '';
    #|          if (hex && /^[0-9a-fA-F]+$/.test(hex)) {
    #|            const cp = parseInt(hex, 16);
    #|            if (cp >= 0 && cp <= 0x10ffff) {
    #|              out += String.fromCodePoint(cp);
    #|              i = end;
    #|              continue;
    #|            }
    #|          }
    #|          out += 'u';
    #|        } else {
    #|          const hex = inner.slice(i + 1, i + 5);
    #|          if (/^[0-9a-fA-F]{4}$/.test(hex)) {
    #|            out += String.fromCharCode(parseInt(hex, 16));
    #|            i += 4;
    #|          } else {
    #|            out += 'u';
    #|          }
    #|        }
    #|      } else {
    #|        out += e;
    #|      }
    #|    }
    #|    return out;
    #|  }
    #|  function skipRegex(src, i) {
    #|    i++; // opening /
    #|    let inClass = false;
    #|    while (i < src.length) {
    #|      const c = src[i++];
    #|      if (c === '\\') { i++; continue; }
    #|      if (c === '\n' || c === '\r') return i;
    #|      if (inClass) {
    #|        if (c === ']') inClass = false;
    #|        continue;
    #|      }
    #|      if (c === '[') { inClass = true; continue; }
    #|      if (c === '/') {
    #|        while (i < src.length && /[A-Za-z]/.test(src[i])) i++;
    #|        return i;
    #|      }
    #|    }
    #|    return i;
    #|  }
    #|  const REGEX_PREV_KW = new Set([
    #|    'return', 'throw', 'case', 'in', 'instanceof', 'typeof', 'void',
    #|    'delete', 'new', 'else', 'do', 'of', 'await', 'yield',
    #|  ]);
    #|  const CTRL_PAREN_KW = new Set(['if', 'while', 'for', 'with']);
    #|  function canStartRegex(prevTok, prevParenAfterControl) {
    #|    if (!prevTok) return true;
    #|    if (prevTok === '++' || prevTok === '--') return false;
    #|    if (prevTok === ')') return !!prevParenAfterControl;
    #|    if (prevTok === '}') return true;
    #|    if (REGEX_PREV_KW.has(prevTok)) return true;
    #|    return '([{,;:?=!&|^~+-*/%<>'.includes(prevTok[prevTok.length - 1]);
    #|  }
    #|  function isIdentChar(ch) {
    #|    if (!ch) return false;
    #|    const c = ch.charCodeAt(0);
    #|    if (c < 128) return (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c === 95 || c === 36;
    #|    return c !== 0xa0 && c !== 0xfeff && c !== 0x2028 && c !== 0x2029 && !(c >= 0x2000 && c <= 0x200b);
    #|  }
    #|  function skipTemplate(src, i) {
    #|    i++; // `
    #|    while (i < src.length) {
    #|      const c = src[i++];
    #|      if (c === '\\') { i++; continue; }
    #|      if (c === '`') return i;
    #|      if (c === '$' && src[i] === '{') {
    #|        i++;
    #|        let depth = 1;
    #|        let prevTok = '{';
    #|        let prevParenCtrl = false;
    #|        const pStack = [];
    #|        while (i < src.length && depth > 0) {
    #|          const ch = src[i];
    #|          if (ch === ' ' || ch === '\t' || ch === '\r' || ch === '\n') { i++; continue; }
    #|          if (ch === '\'' || ch === '"') { i = skipString(src, i); prevTok = 'str'; prevParenCtrl = false; continue; }
    #|          if (ch === '`') { i = skipTemplate(src, i); prevTok = 'str'; prevParenCtrl = false; continue; }
    #|          if (ch === '/' && src[i + 1] === '/') { while (i < src.length && src[i] !== '\n') i++; continue; }
    #|          if (ch === '/' && src[i + 1] === '*') { i += 2; while (i < src.length && !(src[i] === '*' && src[i + 1] === '/')) i++; i += 2; continue; }
    #|          if (ch === '/' && canStartRegex(prevTok, prevParenCtrl)) { i = skipRegex(src, i); prevTok = 're'; prevParenCtrl = false; continue; }
    #|          if (isIdentChar(ch)) {
    #|            let j = i + 1;
    #|            while (j < src.length && isIdentChar(src[j])) j++;
    #|            prevTok = src.slice(i, j);
    #|            prevParenCtrl = false;
    #|            i = j;
    #|            continue;
    #|          }
    #|          if ((ch === '+' && src[i + 1] === '+') || (ch === '-' && src[i + 1] === '-') || (ch === '?' && src[i + 1] === '.')) {
    #|            prevTok = src.slice(i, i + 2);
    #|            prevParenCtrl = false;
    #|            i += 2;
    #|            continue;
    #|          }
    #|          if (ch === '(') { pStack.push(CTRL_PAREN_KW.has(prevTok)); prevParenCtrl = false; }
    #|          else if (ch === ')') { prevParenCtrl = pStack.length > 0 ? pStack.pop() : false; }
    #|          else { prevParenCtrl = false; }
    #|          if (ch === '{') depth++;
    #|          else if (ch === '}') depth--;
    #|          prevTok = ch;
    #|          i++;
    #|        }
    #|      }
    #|    }
    #|    return i;
    #|  }
    #|  function parseBindingPattern(src, pos, names) {
    #|    const n = src.length;
    #|    function ws(p) {
    #|      while (p < n) {
    #|        const c = src[p];
    #|        if (c === ' ' || c === '\t' || c === '\r' || c === '\n') { p++; continue; }
    #|        if (c === '/' && src[p + 1] === '/') { p += 2; while (p < n && src[p] !== '\n') p++; continue; }
    #|        if (c === '/' && src[p + 1] === '*') { p += 2; while (p < n && !(src[p] === '*' && src[p + 1] === '/')) p++; p += 2; continue; }
    #|        break;
    #|      }
    #|      return p;
    #|    }
    #|    function skipExprUntil(p, stopChars) {
    #|      let paren = 0, brack = 0, brace = 0;
    #|      let prevTok = '=';
    #|      while (p < n) {
    #|        const ch = src[p];
    #|        if (ch === ' ' || ch === '\t' || ch === '\r' || ch === '\n') { p++; continue; }
    #|        if (ch === '\'' || ch === '"') { p = skipString(src, p); prevTok = 'str'; continue; }
    #|        if (ch === '`') { p = skipTemplate(src, p); prevTok = 'str'; continue; }
    #|        if (ch === '/' && src[p + 1] === '/') { p += 2; while (p < n && src[p] !== '\n') p++; continue; }
    #|        if (ch === '/' && src[p + 1] === '*') { p += 2; while (p < n && !(src[p] === '*' && src[p + 1] === '/')) p++; p += 2; continue; }
    #|        if (ch === '/' && canStartRegex(prevTok)) { p = skipRegex(src, p); prevTok = 're'; continue; }
    #|        if (paren === 0 && brack === 0 && brace === 0 && stopChars.includes(ch)) return p;
    #|        if (ch === '(') paren++;
    #|        else if (ch === ')') paren = Math.max(0, paren - 1);
    #|        else if (ch === '[') brack++;
    #|        else if (ch === ']') brack = Math.max(0, brack - 1);
    #|        else if (ch === '{') brace++;
    #|        else if (ch === '}') brace = Math.max(0, brace - 1);
    #|        if (isIdentChar(ch)) {
    #|          let j = p + 1;
    #|          while (j < n && isIdentChar(src[j])) j++;
    #|          prevTok = src.slice(p, j);
    #|          p = j;
    #|          continue;
    #|        }
    #|        prevTok = ch;
    #|        p++;
    #|      }
    #|      return p;
    #|    }
    #|    pos = ws(pos);
    #|    if (pos >= n) return pos;
    #|    const ch = src[pos];
    #|    if (ch === '{') {
    #|      pos++;
    #|      while (pos < n) {
    #|        pos = ws(pos);
    #|        if (pos >= n || src[pos] === '}') { if (src[pos] === '}') pos++; break; }
    #|        if (src.startsWith('...', pos)) {
    #|          pos = parseBindingPattern(src, pos + 3, names);
    #|          pos = ws(pos);
    #|          if (src[pos] === ',') pos++;
    #|          continue;
    #|        }
    #|        let keyIdent = null;
    #|        if (src[pos] === '[') {
    #|          pos = skipExprUntil(pos + 1, ']') + 1;
    #|        } else if (src[pos] === '\'' || src[pos] === '"') {
    #|          pos = skipString(src, pos);
    #|        } else if (isIdentChar(src[pos])) {
    #|          const s0 = pos;
    #|          while (pos < n && isIdentChar(src[pos])) pos++;
    #|          keyIdent = src.slice(s0, pos);
    #|        } else {
    #|          pos++;
    #|          continue;
    #|        }
    #|        pos = ws(pos);
    #|        if (src[pos] === ':') {
    #|          pos = parseBindingPattern(src, pos + 1, names);
    #|        } else if (keyIdent) {
    #|          names.push(keyIdent);
    #|        }
    #|        pos = ws(pos);
    #|        if (src[pos] === '=') {
    #|          pos = skipExprUntil(pos + 1, ',}');
    #|        }
    #|        pos = ws(pos);
    #|        if (src[pos] === ',') pos++;
    #|      }
    #|      return pos;
    #|    }
    #|    if (ch === '[') {
    #|      pos++;
    #|      while (pos < n) {
    #|        pos = ws(pos);
    #|        if (pos >= n || src[pos] === ']') { if (src[pos] === ']') pos++; break; }
    #|        if (src[pos] === ',') { pos++; continue; }
    #|        if (src.startsWith('...', pos)) {
    #|          pos = parseBindingPattern(src, pos + 3, names);
    #|        } else {
    #|          pos = parseBindingPattern(src, pos, names);
    #|        }
    #|        pos = ws(pos);
    #|        if (src[pos] === '=') {
    #|          pos = skipExprUntil(pos + 1, ',]');
    #|        }
    #|        pos = ws(pos);
    #|        if (src[pos] === ',') pos++;
    #|      }
    #|      return pos;
    #|    }
    #|    if (isIdentChar(ch)) {
    #|      const s0 = pos;
    #|      while (pos < n && isIdentChar(src[pos])) pos++;
    #|      names.push(src.slice(s0, pos));
    #|      return pos;
    #|    }
    #|    return pos;
    #|  }
    #|  function collectVarDeclNames(src, afterKwPos) {
    #|    const n = src.length;
    #|    const names = [];
    #|    let pos = afterKwPos;
    #|    function ws(p) {
    #|      while (p < n) {
    #|        const c = src[p];
    #|        if (c === ' ' || c === '\t' || c === '\r' || c === '\n') { p++; continue; }
    #|        if (c === '/' && src[p + 1] === '/') { p += 2; while (p < n && src[p] !== '\n') p++; continue; }
    #|        if (c === '/' && src[p + 1] === '*') { p += 2; while (p < n && !(src[p] === '*' && src[p + 1] === '/')) p++; p += 2; continue; }
    #|        break;
    #|      }
    #|      return p;
    #|    }
    #|    function skipInitializer(p) {
    #|      let paren = 0, brack = 0, brace = 0;
    #|      let prevTok = '=';
    #|      while (p < n) {
    #|        const ch = src[p];
    #|        if (ch === ' ' || ch === '\t' || ch === '\r') { p++; continue; }
    #|        if (ch === '\n') {
    #|          if (paren === 0 && brack === 0 && brace === 0) {
    #|            const next = ws(p + 1);
    #|            const nc = src[next] || '';
    #|            if (nc === '' || nc === ';' || nc === '}' || (isIdentChar(nc) && !src.startsWith('in', next) && !src.startsWith('instanceof', next))) {
    #|              if (!'([{,;:?=!&|^~+-*/%<>'.includes(prevTok[prevTok.length - 1])) return p;
    #|            }
    #|          }
    #|          p++; continue;
    #|        }
    #|        if (ch === '\'' || ch === '"') { p = skipString(src, p); prevTok = 'str'; continue; }
    #|        if (ch === '`') { p = skipTemplate(src, p); prevTok = 'str'; continue; }
    #|        if (ch === '/' && src[p + 1] === '/') { p += 2; while (p < n && src[p] !== '\n') p++; continue; }
    #|        if (ch === '/' && src[p + 1] === '*') { p += 2; while (p < n && !(src[p] === '*' && src[p + 1] === '/')) p++; p += 2; continue; }
    #|        if (ch === '/' && canStartRegex(prevTok)) { p = skipRegex(src, p); prevTok = 're'; continue; }
    #|        if (paren === 0 && brack === 0 && brace === 0 && (ch === ',' || ch === ';')) return p;
    #|        if (ch === '(') paren++;
    #|        else if (ch === ')') paren = Math.max(0, paren - 1);
    #|        else if (ch === '[') brack++;
    #|        else if (ch === ']') brack = Math.max(0, brack - 1);
    #|        else if (ch === '{') brace++;
    #|        else if (ch === '}') brace = Math.max(0, brace - 1);
    #|        if (isIdentChar(ch)) {
    #|          let j = p + 1;
    #|          while (j < n && isIdentChar(src[j])) j++;
    #|          prevTok = src.slice(p, j);
    #|          p = j;
    #|          continue;
    #|        }
    #|        prevTok = ch;
    #|        p++;
    #|      }
    #|      return p;
    #|    }
    #|    while (pos < n) {
    #|      const before = names.length;
    #|      pos = parseBindingPattern(src, pos, names);
    #|      if (names.length === before) break;
    #|      pos = ws(pos);
    #|      if (src[pos] === '=') {
    #|        pos = skipInitializer(pos + 1);
    #|      }
    #|      pos = ws(pos);
    #|      if (src[pos] === ',') {
    #|        pos++;
    #|        continue;
    #|      }
    #|      break;
    #|    }
    #|    return names;
    #|  }
    #|  function transformEsm(source, modUrl, isNested, isEntry, inheritedLive) {
    #|    const out = isNested ? [] : ["'use strict';"];
    #|    let i = 0;
    #|    const n = source.length;
    #|    const __esmProf = typeof process !== 'undefined' && process.env && process.env.EMOON_ESM_PROFILE === '1';
    #|    const __esmT0 = __esmProf ? Date.now() : 0;
    #|    if (!isNested && source.startsWith('#!')) {
    #|      while (i < n && source[i] !== '\n') i++;
    #|    }
    #|    let tmpId = 0;
    #|    const liveImports = inheritedLive || Object.create(null);
    #|    const shadowScopes = [[]];
    #|    const patternStack = [];
    #|    let exprKeyDepth = 0;
    #|    let pendingCatchBody = false;
    #|    let pendingForBody = false;
    #|    function inBindingPosition() {
    #|      if (bindingPatternDepth <= 0 || exprKeyDepth > 0) return false;
    #|      const topP = patternStack[patternStack.length - 1];
    #|      return !!(topP && !topP.expr);
    #|    }
    #|    function restoreShadowScope() {
    #|      const shadowed = shadowScopes.pop() || [];
    #|      for (const [nm, entry] of shadowed) { if (liveImports[nm] === undefined) liveImports[nm] = entry; }
    #|    }
    #|    function recordShadow(name) {
    #|      if (!inBindingPosition()) return;
    #|      const entry = liveImports[name];
    #|      if (!entry) return;
    #|      const scope = shadowScopes[shadowScopes.length - 1];
    #|      if (!scope) return;
    #|      scope.push([name, entry]);
    #|      delete liveImports[name];
    #|    }
    #|    const deferredExports = [];
    #|    const urlLit = JSON.stringify(String(modUrl || ''));
    #|    function skipWs(pos) {
    #|      while (pos < n) {
    #|        const c = source[pos];
    #|        if (c === ' ' || c === '\t' || c === '\r' || c === '\n') { pos++; continue; }
    #|        if (c === '/' && source[pos + 1] === '/') { pos += 2; while (pos < n && source[pos] !== '\n') pos++; continue; }
    #|        if (c === '/' && source[pos + 1] === '*') { pos += 2; while (pos < n && !(source[pos] === '*' && source[pos + 1] === '/')) pos++; pos += 2; continue; }
    #|        break;
    #|      }
    #|      return pos;
    #|    }
    #|    function skipBalancedBrace(pos) {
    #|      let depth = 1;
    #|      pos++;
    #|      while (pos < n && depth > 0) {
    #|        const c = source[pos];
    #|        if (c === '\'' || c === '"') { pos = skipString(source, pos); continue; }
    #|        if (c === '`') { pos = skipTemplate(source, pos); continue; }
    #|        if (c === '/' && source[pos + 1] === '/') { pos += 2; while (pos < n && source[pos] !== '\n') pos++; continue; }
    #|        if (c === '/' && source[pos + 1] === '*') { pos += 2; while (pos < n && !(source[pos] === '*' && source[pos + 1] === '/')) pos++; pos += 2; continue; }
    #|        if (c === '{') depth++;
    #|        else if (c === '}') depth--;
    #|        pos++;
    #|      }
    #|      return pos;
    #|    }
    #|    function skipImportAttrs(pos) {
    #|      const p = skipWs(pos);
    #|      if ((source.startsWith('with', p) && !isIdentChar(source[p + 4])) ||
    #|          (source.startsWith('assert', p) && !isIdentChar(source[p + 6]))) {
    #|        const kwLen = source[p] === 'w' ? 4 : 6;
    #|        const b = skipWs(p + kwLen);
    #|        if (source[b] === '{') {
    #|          return skipBalancedBrace(b);
    #|        }
    #|      }
    #|      return pos;
    #|    }
    #|    function isMethodDefAfterParen(openParenPos) {
    #|      let p = openParenPos + 1;
    #|      let depth = 1;
    #|      let pt = '(';
    #|      let ppc = false;
    #|      const ps = [];
    #|      while (p < n && depth > 0) {
    #|        const c = source[p];
    #|        if (c === ' ' || c === '\t' || c === '\r' || c === '\n') { p++; continue; }
    #|        if (c === '\'' || c === '"') { p = skipString(source, p); pt = 'str'; ppc = false; continue; }
    #|        if (c === '`') { p = skipTemplate(source, p); pt = 'str'; ppc = false; continue; }
    #|        if (c === '/' && source[p + 1] === '/') { p += 2; while (p < n && source[p] !== '\n') p++; continue; }
    #|        if (c === '/' && source[p + 1] === '*') { p += 2; while (p < n && !(source[p] === '*' && source[p + 1] === '/')) p++; p += 2; continue; }
    #|        if (c === '/' && canStartRegex(pt, ppc)) { p = skipRegex(source, p); pt = 're'; ppc = false; continue; }
    #|        if (isIdentChar(c)) {
    #|          let j = p + 1;
    #|          while (j < n && isIdentChar(source[j])) j++;
    #|          pt = source.slice(p, j); ppc = false; p = j; continue;
    #|        }
    #|        if ((c === '+' && source[p + 1] === '+') || (c === '-' && source[p + 1] === '-') || (c === '?' && source[p + 1] === '.')) {
    #|          pt = source.slice(p, p + 2); ppc = false; p += 2; continue;
    #|        }
    #|        if (c === '(') { depth++; ps.push(CTRL_PAREN_KW.has(pt)); ppc = false; }
    #|        else if (c === ')') { depth--; ppc = ps.length > 0 ? ps.pop() : false; }
    #|        else { ppc = false; }
    #|        pt = c;
    #|        p++;
    #|      }
    #|      if (depth !== 0) return false;
    #|      const after = skipWs(p);
    #|      return source[after] === '{';
    #|    }
    #|    function parseSpecList(inner) {
    #|      const items = [];
    #|      let p = 0;
    #|      const len = inner.length;
    #|      function iws(q) {
    #|        while (q < len) {
    #|          const c = inner[q];
    #|          if (c === ' ' || c === '\t' || c === '\r' || c === '\n') { q++; continue; }
    #|          if (c === '/' && inner[q + 1] === '/') { q += 2; while (q < len && inner[q] !== '\n') q++; continue; }
    #|          if (c === '/' && inner[q + 1] === '*') { q += 2; while (q < len && !(inner[q] === '*' && inner[q + 1] === '/')) q++; q += 2; continue; }
    #|          break;
    #|        }
    #|        return q;
    #|      }
    #|      function readName(q) {
    #|        q = iws(q);
    #|        if (q >= len) return [null, q];
    #|        if (inner[q] === '\'' || inner[q] === '"') {
    #|          const end = skipString(inner, q);
    #|          return [decodeJsString(inner.slice(q, end)), end];
    #|        }
    #|        if (isIdentChar(inner[q])) {
    #|          const s0 = q;
    #|          while (q < len && isIdentChar(inner[q])) q++;
    #|          return [inner.slice(s0, q), q];
    #|        }
    #|        return [null, q];
    #|      }
    #|      while (p < len) {
    #|        p = iws(p);
    #|        if (p >= len) break;
    #|        if (inner[p] === ',') { p++; continue; }
    #|        const [first, p1] = readName(p);
    #|        if (first === null) { p++; continue; }
    #|        p = iws(p1);
    #|        if (inner.startsWith('as', p) && !isIdentChar(inner[p + 2])) {
    #|          const [second, p2] = readName(p + 2);
    #|          if (second !== null) {
    #|            items.push([first, second]);
    #|            p = iws(p2);
    #|          } else {
    #|            items.push([first, first]);
    #|          }
    #|        } else {
    #|          items.push([first, first]);
    #|        }
    #|        if (inner[p] === ',') p++;
    #|      }
    #|      return items;
    #|    }
    #|    function collectShadowedNames(src) {
    #|      const names = new Set();
    #|      function addWords(text) {
    #|        const wordRe = /[A-Za-z_$\u00a1-\uffff][\w$\u00a1-\uffff]*/g;
    #|        let m;
    #|        while ((m = wordRe.exec(text)) !== null) names.add(m[0]);
    #|      }
    #|      let m;
    #|      const declRe = /(?:^|[^\w$])(?:const|let|var|function|class)\s+([A-Za-z_$\u00a1-\uffff][\w$\u00a1-\uffff]*)/g;
    #|      while ((m = declRe.exec(src)) !== null) names.add(m[1]);
    #|      const fnRe = /\bfunction\b[^(){]*\(([^)]*)\)/g;
    #|      while ((m = fnRe.exec(src)) !== null) addWords(m[1]);
    #|      const arrowParenRe = /\(([^)]*)\)\s*=>/g;
    #|      while ((m = arrowParenRe.exec(src)) !== null) addWords(m[1]);
    #|      const catchRe = /\bcatch\s*\(\s*([A-Za-z_$\u00a1-\uffff][\w$\u00a1-\uffff]*)/g;
    #|      while ((m = catchRe.exec(src)) !== null) names.add(m[1]);
    #|      const arrowSingleRe = /(?:^|[^\w$.])([A-Za-z_$\u00a1-\uffff][\w$\u00a1-\uffff]*)\s*=>/g;
    #|      while ((m = arrowSingleRe.exec(src)) !== null) names.add(m[1]);
    #|      const methodRe = /(?:^|[;{}])\s*(?:(?:async|static|get|set)\s+)?(?!(?:if|while|for|switch|catch|with|return|typeof|new|await|yield|throw|delete|void|do|else|case)\b)[A-Za-z_$][\w$]*\s*\(([^()]*)\)\s*\{/g;
    #|      while ((m = methodRe.exec(src)) !== null) addWords(m[1]);
    #|      return names;
    #|    }
    #|    function liveRef(entry) {
    #|      return entry.mvar + '[' + JSON.stringify(entry.orig) + ']';
    #|    }
    #|    function transformTemplate(start) {
    #|      let p = start + 1;
    #|      const res = ['`'];
    #|      while (p < n) {
    #|        const c = source[p];
    #|        if (c === '\\') { res.push(source.slice(p, p + 2)); p += 2; continue; }
    #|        if (c === '`') { res.push('`'); return [res.join(''), p + 1]; }
    #|        if (c === '$' && source[p + 1] === '{') {
    #|          res.push('${');
    #|          const exprStart = p + 2;
    #|          p = exprStart;
    #|          let depth = 1;
    #|          let pt = '{';
    #|          let ppc = false;
    #|          const ps = [];
    #|          while (p < n && depth > 0) {
    #|            const ch = source[p];
    #|            if (ch === ' ' || ch === '\t' || ch === '\r' || ch === '\n') { p++; continue; }
    #|            if (ch === '\'' || ch === '"') { p = skipString(source, p); pt = 'str'; ppc = false; continue; }
    #|            if (ch === '`') { p = skipTemplate(source, p); pt = 'str'; ppc = false; continue; }
    #|            if (ch === '/' && source[p + 1] === '/') { while (p < n && source[p] !== '\n') p++; continue; }
    #|            if (ch === '/' && source[p + 1] === '*') { p += 2; while (p < n && !(source[p] === '*' && source[p + 1] === '/')) p++; p += 2; continue; }
    #|            if (ch === '/' && canStartRegex(pt, ppc)) { p = skipRegex(source, p); pt = 're'; ppc = false; continue; }
    #|            if (isIdentChar(ch)) {
    #|              let j = p + 1;
    #|              while (j < n && isIdentChar(source[j])) j++;
    #|              pt = source.slice(p, j); ppc = false; p = j; continue;
    #|            }
    #|            if ((ch === '+' && source[p + 1] === '+') || (ch === '-' && source[p + 1] === '-') || (ch === '?' && source[p + 1] === '.')) {
    #|              pt = source.slice(p, p + 2); ppc = false; p += 2; continue;
    #|            }
    #|            if (ch === '(') { ps.push(CTRL_PAREN_KW.has(pt)); ppc = false; }
    #|            else if (ch === ')') { ppc = ps.length > 0 ? ps.pop() : false; }
    #|            else { ppc = false; }
    #|            if (ch === '{') depth++;
    #|            else if (ch === '}') {
    #|              depth--;
    #|              if (depth === 0) break;
    #|            }
    #|            pt = ch;
    #|            p++;
    #|          }
    #|          const exprSrc = source.slice(exprStart, p);
    #|          res.push(transformEsm(exprSrc, modUrl, true, false, liveImports) + '}');
    #|          if (p < n && source[p] === '}') p++;
    #|          continue;
    #|        }
    #|        res.push(c);
    #|        p++;
    #|      }
    #|      return [res.join(''), p];
    #|    }
    #|    let prevTok = '';
    #|    let prevParenCtrl = false;
    #|    let braceDepth = 0;
    #|    const braceStack = [];
    #|    let bindingPatternDepth = 0;
    #|    let pendingBinding = false;
    #|    let pendingCatch = false;
    #|    let pendingFuncParams = false;
    #|    function matchingCloseFollowedByEquals(openPos) {
    #|      let p = openPos + 1, depth = 1;
    #|      while (p < n) {
    #|        const c = source[p];
    #|        if (c === '\'' || c === '"') { p = skipString(source, p); continue; }
    #|        if (c === '`') { p = skipTemplate(source, p); continue; }
    #|        if (c === '/' && source[p + 1] === '/') { p += 2; while (p < n && source[p] !== '\n') p++; continue; }
    #|        if (c === '/' && source[p + 1] === '*') { p += 2; while (p < n && !(source[p] === '*' && source[p + 1] === '/')) p++; p += 2; continue; }
    #|        if (c === '{' || c === '[') depth++;
    #|        else if (c === '}' || c === ']') { depth--; if (depth === 0) { p++; break; } }
    #|        p++;
    #|      }
    #|      while (p < n && (source[p] === ' ' || source[p] === '\t' || source[p] === '\r' || source[p] === '\n')) p++;
    #|      return source[p] === '=' && source[p + 1] !== '=' && source[p + 1] !== '>';
    #|    }
    #|    function collectPatternBoundNames(src) {
    #|      const names = new Set();
    #|      const slen = src.length;
    #|      function findTopLevelChar(a, b, target) {
    #|        let q = a, depth = 0;
    #|        while (q < b) {
    #|          const c = src[q];
    #|          if (c === '\'' || c === '"') { q = skipString(src, q); continue; }
    #|          if (c === '`') { q = skipTemplate(src, q); continue; }
    #|          if (c === '/' && src[q + 1] === '/') { q += 2; while (q < b && src[q] !== '\n') q++; continue; }
    #|          if (c === '/' && src[q + 1] === '*') { q += 2; while (q < b && !(src[q] === '*' && src[q + 1] === '/')) q++; q += 2; continue; }
    #|          if (c === '{' || c === '[' || c === '(') depth++;
    #|          else if (c === '}' || c === ']' || c === ')') depth--;
    #|          else if (c === target && depth === 0) return q;
    #|          q++;
    #|        }
    #|        return -1;
    #|      }
    #|      function collectPatternNames(start, end, isObject) {
    #|        function collectBindingTarget(a, b) {
    #|          while (a < b && (src[a] === ' ' || src[a] === '\t' || src[a] === '\r' || src[a] === '\n')) a++;
    #|          while (b > a && (src[b - 1] === ' ' || src[b - 1] === '\t' || src[b - 1] === '\r' || src[b - 1] === '\n')) b--;
    #|          if (a >= b) return;
    #|          if (src.startsWith('...', a)) { collectBindingTarget(a + 3, b); return; }
    #|          if (src[a] === '{' || src[a] === '[') {
    #|            const open = src[a], close = open === '{' ? '}' : ']';
    #|            let q = a + 1, depth = 1;
    #|            while (q < b) {
    #|              const c = src[q];
    #|              if (c === '\'' || c === '"') { q = skipString(src, q); continue; }
    #|              if (c === '`') { q = skipTemplate(src, q); continue; }
    #|              if (c === open) depth++;
    #|              else if (c === close) { depth--; if (depth === 0) break; }
    #|              q++;
    #|            }
    #|            collectPatternNames(a + 1, q, open === '{');
    #|            return;
    #|          }
    #|          let q = a;
    #|          while (q < b) {
    #|            const c = src[q];
    #|            if (isIdentChar(c) && !(c >= '0' && c <= '9')) {
    #|              let e = q + 1; while (e < b && isIdentChar(src[e])) e++;
    #|              names.add(src.slice(q, e));
    #|              q = e; continue;
    #|            }
    #|            q++;
    #|          }
    #|        }
    #|        let q = start;
    #|        while (q < end) {
    #|          while (q < end && (src[q] === ' ' || src[q] === '\t' || src[q] === '\r' || src[q] === '\n' || src[q] === ',')) q++;
    #|          if (q >= end) break;
    #|          let j = q, depth = 0;
    #|          while (j < end) {
    #|            const c = src[j];
    #|            if (c === '\'' || c === '"') { j = skipString(src, j); continue; }
    #|            if (c === '`') { j = skipTemplate(src, j); continue; }
    #|            if (c === '/' && src[j + 1] === '/') { j += 2; while (j < end && src[j] !== '\n') j++; continue; }
    #|            if (c === '/' && src[j + 1] === '*') { j += 2; while (j < end && !(src[j] === '*' && src[j + 1] === '/')) j++; j += 2; continue; }
    #|            if (c === '{' || c === '[' || c === '(') depth++;
    #|            else if (c === '}' || c === ']' || c === ')') depth--;
    #|            else if (c === ',' && depth === 0) break;
    #|            j++;
    #|          }
    #|          let a = q, b = j;
    #|          while (a < b && (src[a] === ' ' || src[a] === '\t' || src[a] === '\r' || src[a] === '\n')) a++;
    #|          while (b > a && (src[b - 1] === ' ' || src[b - 1] === '\t' || src[b - 1] === '\r' || src[b - 1] === '\n')) b--;
    #|          if (a < b) {
    #|            if (src.startsWith('...', a)) {
    #|              collectBindingTarget(a + 3, b);
    #|            } else {
    #|              const colon = isObject ? findTopLevelChar(a, b, ':') : -1;
    #|              if (colon >= 0) {
    #|                const eq2 = findTopLevelChar(colon + 1, b, '=');
    #|                collectBindingTarget(colon + 1, eq2 >= 0 ? eq2 : b);
    #|              } else {
    #|                const eq = findTopLevelChar(a, b, '=');
    #|                collectBindingTarget(a, eq >= 0 ? eq : b);
    #|              }
    #|            }
    #|          }
    #|          q = j + 1;
    #|        }
    #|      }
    #|      function regionEnd(openPos) {
    #|        const open = src[openPos], close = open === '{' ? '}' : ']';
    #|        let q = openPos + 1, depth = 1;
    #|        while (q < slen) {
    #|          const c = src[q];
    #|          if (c === '\'' || c === '"') { q = skipString(src, q); continue; }
    #|          if (c === '`') { q = skipTemplate(src, q); continue; }
    #|          if (c === '/' && src[q + 1] === '/') { q += 2; while (q < slen && src[q] !== '\n') q++; continue; }
    #|          if (c === '/' && src[q + 1] === '*') { q += 2; while (q < slen && !(src[q] === '*' && src[q + 1] === '/')) q++; q += 2; continue; }
    #|          if (c === open) depth++;
    #|          else if (c === close) { depth--; if (depth === 0) return q + 1; }
    #|          q++;
    #|        }
    #|        return slen;
    #|      }
    #|      let i = 0;
    #|      let pending = false;
    #|      let funcPending = false;
    #|      const afterParen = [];
    #|      while (i < slen) {
    #|        const c = src[i];
    #|        if (c === ' ' || c === '\t' || c === '\r' || c === '\n') { i++; continue; }
    #|        if (c === '\'' || c === '"') { i = skipString(src, i); continue; }
    #|        if (c === '`') { i = skipTemplate(src, i); continue; }
    #|        if (c === '/' && src[i + 1] === '/') { i += 2; while (i < slen && src[i] !== '\n') i++; continue; }
    #|        if (c === '/' && src[i + 1] === '*') { i += 2; while (i < slen && !(src[i] === '*' && src[i + 1] === '/')) i++; i += 2; continue; }
    #|        if (isIdentChar(c)) {
    #|          let e = i + 1; while (e < slen && isIdentChar(src[e])) e++;
    #|          const w = src.slice(i, e);
    #|          if (w === 'const' || w === 'let' || w === 'var' || w === 'catch') pending = true;
    #|          else if (w === 'function') funcPending = true;
    #|          else if (w !== 'of' && w !== 'in' && w !== 'async') pending = pending && afterParen.length > 0 && afterParen[afterParen.length - 1] === 'P';
    #|          i = e; continue;
    #|        }
    #|        if (c === '(') {
    #|          let param = false;
    #|          if (funcPending) { funcPending = false; param = true; }
    #|          else if (parenFollowedByArrow(i)) param = true;
    #|          else {
    #|            let q = i - 1;
    #|            while (q >= 0 && (src[q] === ' ' || src[q] === '\t' || src[q] === '\r' || src[q] === '\n')) q--;
    #|            let ws = q;
    #|            while (ws >= 0 && isIdentChar(src[ws])) ws--;
    #|            const prevWord = q >= 0 ? src.slice(ws + 1, q + 1) : '';
    #|            const control = prevWord === 'if' || prevWord === 'for' || prevWord === 'while' || prevWord === 'switch' || prevWord === 'catch' || prevWord === 'with' || prevWord === 'function';
    #|            if (!control && parenFollowedByBrace(i)) param = true;
    #|          }
    #|          afterParen.push(param ? 'P' : '(');
    #|          if (param) pending = true;
    #|          i++; continue;
    #|        }
    #|        if (c === ')') {
    #|          const top = afterParen.pop();
    #|          if (top === 'P') pending = false;
    #|          i++; continue;
    #|        }
    #|        if (c === '{' || c === '[') {
    #|          if (pending || matchingCloseFollowedByEquals(i)) {
    #|            const end = regionEnd(i);
    #|            collectPatternNames(i + 1, end - 1, c === '{');
    #|            pending = false;
    #|            i = end; continue;
    #|          }
    #|          i++; continue;
    #|        }
    #|        if (c === ';' || c === '}') pending = false;
    #|        i++;
    #|      }
    #|      return names;
    #|    }
    #|    const patternBoundNames = collectPatternBoundNames(source);
    #|    const __esmT1 = __esmProf ? Date.now() : 0;
    #|    const shadowedNames = collectShadowedNames(source);
    #|    const __esmT2 = __esmProf ? Date.now() : 0;
    #|    function startsAssignOpAt(pos) {
    #|      const a = source[pos], b = source[pos + 1], c = source[pos + 2], d = source[pos + 3];
    #|      if (!a) return false;
    #|      if (a === '>' && b === '>' && c === '>' && d === '=') return true;
    #|      if ((a === '<' && b === '<' && c === '=') || (a === '>' && b === '>' && c === '=')) return true;
    #|      if ((a === '*' || a === '&' || a === '|' || a === '?') && b === a && c === '=') return true;
    #|      if ((a === '+' || a === '-' || a === '*' || a === '/' || a === '%' || a === '&' || a === '|' || a === '^') && b === '=') return true;
    #|      if (a === '=' && b !== '=' && b !== '>') return true;
    #|      if ((a === '+' && b === '+') || (a === '-' && b === '-')) return true;
    #|      return false;
    #|    }
    #|    function startsOfInAfterWs(startPos) {
    #|      let q = startPos;
    #|      while (q < n && (source[q] === ' ' || source[q] === '\t' || source[q] === '\r' || source[q] === '\n')) q++;
    #|      const c0 = source[q], c1 = source[q + 1];
    #|      if (c0 === 'o' && c1 === 'f' && !isIdentChar(source[q + 2])) return true;
    #|      if (c0 === 'i' && c1 === 'n' && !isIdentChar(source[q + 2])) return true;
    #|      return false;
    #|    }
    #|    function parenFollowedByArrow(openPos) {
    #|      let p = openPos + 1, depth = 1;
    #|      while (p < n) {
    #|        const c = source[p];
    #|        if (c === '\'' || c === '"') { p = skipString(source, p); continue; }
    #|        if (c === '`') { p = skipTemplate(source, p); continue; }
    #|        if (c === '/' && source[p + 1] === '/') { p += 2; while (p < n && source[p] !== '\n') p++; continue; }
    #|        if (c === '/' && source[p + 1] === '*') { p += 2; while (p < n && !(source[p] === '*' && source[p + 1] === '/')) p++; p += 2; continue; }
    #|        if (c === '(') depth++;
    #|        else if (c === ')') { depth--; if (depth === 0) { p++; break; } }
    #|        p++;
    #|      }
    #|      while (p < n && (source[p] === ' ' || source[p] === '\t' || source[p] === '\r' || source[p] === '\n')) p++;
    #|      return source.startsWith('=>', p);
    #|    }
    #|    function parenFollowedByBrace(openPos) {
    #|      let p = openPos + 1, depth = 1;
    #|      while (p < n) {
    #|        const c = source[p];
    #|        if (c === '\'' || c === '"') { p = skipString(source, p); continue; }
    #|        if (c === '`') { p = skipTemplate(source, p); continue; }
    #|        if (c === '/' && source[p + 1] === '/') { p += 2; while (p < n && source[p] !== '\n') p++; continue; }
    #|        if (c === '/' && source[p + 1] === '*') { p += 2; while (p < n && !(source[p] === '*' && source[p + 1] === '/')) p++; p += 2; continue; }
    #|        if (c === '(') depth++;
    #|        else if (c === ')') { depth--; if (depth === 0) { p++; break; } }
    #|        p++;
    #|      }
    #|      while (p < n && (source[p] === ' ' || source[p] === '\t' || source[p] === '\r' || source[p] === '\n')) p++;
    #|      return source[p] === '{';
    #|    }
    #|    const parenStack = [];
    #|    while (i < n) {
    #|      const ch = source[i];
    #|      if (ch === ' ' || ch === '\t' || ch === '\r' || ch === '\n') {
    #|        out.push(ch);
    #|        i++;
    #|        continue;
    #|      }
    #|      if (ch === '\'' || ch === '"') {
    #|        const end = skipString(source, i);
    #|        out.push(source.slice(i, end));
    #|        i = end;
    #|        prevTok = 'str';
    #|        prevParenCtrl = false;
    #|        continue;
    #|      }
    #|      if (ch === '`') {
    #|        const [tpl, end] = transformTemplate(i);
    #|        out.push(tpl);
    #|        i = end;
    #|        prevTok = 'str';
    #|        prevParenCtrl = false;
    #|        continue;
    #|      }
    #|      if (ch === '/' && source[i + 1] === '/') {
    #|        let end = i + 2;
    #|        while (end < n && source[end] !== '\n') end++;
    #|        out.push(source.slice(i, end));
    #|        i = end;
    #|        continue;
    #|      }
    #|      if (ch === '/' && source[i + 1] === '*') {
    #|        let end = i + 2;
    #|        while (end < n && !(source[end] === '*' && source[end + 1] === '/')) end++;
    #|        end = Math.min(n, end + 2);
    #|        out.push(source.slice(i, end));
    #|        i = end;
    #|        continue;
    #|      }
    #|      if (ch === '/' && canStartRegex(prevTok, prevParenCtrl)) {
    #|        const end = skipRegex(source, i);
    #|        out.push(source.slice(i, end));
    #|        i = end;
    #|        prevTok = 're';
    #|        prevParenCtrl = false;
    #|        continue;
    #|      }
    #|      if (prevTok !== '.' && prevTok !== '?.') {
    #|        if (source.startsWith('import', i) && !isIdentChar(source[i + 6])) {
    #|          let p = skipWs(i + 6);
    #|          if (source[p] === '.' && source.startsWith('meta', p + 1) && !isIdentChar(source[p + 5])) {
    #|            out.push('globalThis.__emoonMetaInfo(' + urlLit + ',' + (isEntry ? 'true' : 'false') + ')');
    #|            i = p + 5;
    #|            prevTok = ')';
    #|            prevParenCtrl = false;
    #|            continue;
    #|          }
    #|          if (source[p] === '(' && !isMethodDefAfterParen(p)) {
    #|            out.push('__emoonDynImport(' + urlLit + ',');
    #|            parenStack.push(false);
    #|            i = p + 1;
    #|            prevTok = '(';
    #|            prevParenCtrl = false;
    #|            continue;
    #|          }
    #|          if (!isNested && braceDepth === 0) {
    #|            if (source[p] === '\'' || source[p] === '"') {
    #|              const endStr = skipString(source, p);
    #|              const spec = source.slice(p, endStr);
    #|              const afterAttr = skipImportAttrs(endStr);
    #|              out.push('__emoonImport(' + urlLit + ',' + spec + ');');
    #|              i = afterAttr;
    #|              prevTok = ';';
    #|              prevParenCtrl = false;
    #|              continue;
    #|            }
    #|            // import <clause> from <spec> [with { ... }]
    #|            let scan = p;
    #|            let bDepth = 0;
    #|            let fromIdx = -1;
    #|            while (scan < n) {
    #|              const sc = source[scan];
    #|              if (sc === '\'' || sc === '"') { scan = skipString(source, scan); continue; }
    #|              if (sc === '/' && source[scan + 1] === '/') { scan += 2; while (scan < n && source[scan] !== '\n') scan++; continue; }
    #|              if (sc === '/' && source[scan + 1] === '*') { scan += 2; while (scan < n && !(source[scan] === '*' && source[scan + 1] === '/')) scan++; scan += 2; continue; }
    #|              if (sc === '{') bDepth++;
    #|              else if (sc === '}') bDepth--;
    #|              else if (bDepth === 0 && source.startsWith('from', scan) && !isIdentChar(source[scan - 1]) && !isIdentChar(source[scan + 4])) {
    #|                fromIdx = scan;
    #|                break;
    #|              } else if (sc === ';' && bDepth === 0) {
    #|                break;
    #|              }
    #|              scan++;
    #|            }
    #|            if (fromIdx >= 0) {
    #|              const clause = source.slice(p, fromIdx).trim();
    #|              const spStart = skipWs(fromIdx + 4);
    #|              if (source[spStart] === '\'' || source[spStart] === '"') {
    #|                const spEnd = skipString(source, spStart);
    #|                const spec = source.slice(spStart, spEnd);
    #|                const afterAttr = skipImportAttrs(spEnd);
    #|                const mvar = '__emoonMod' + (tmpId++);
    #|                let repl = 'const ' + mvar + '=__emoonImport(' + urlLit + ',' + spec + ');';
    #|                let rest = clause;
    #|                if (rest.startsWith('*')) {
    #|                  const m = /^\*\s*as\s+([A-Za-z_$\u00a1-\uffff][\w$\u00a1-\uffff]*)$/.exec(rest);
    #|                  if (m) repl += 'const ' + m[1] + '=' + mvar + ';';
    #|                } else if (rest.startsWith('{')) {
    #|                  const inner = rest.slice(1, rest.lastIndexOf('}'));
    #|                  for (const [orig, local] of parseSpecList(inner)) {
    #|                    if (local !== 'default' && orig !== 'default' && !shadowedNames.has(local) && !patternBoundNames.has(local)) {
    #|                      liveImports[local] = { mvar: mvar, orig: orig };
    #|                    } else {
    #|                      repl += 'const ' + local + '=' + mvar + '[' + JSON.stringify(orig) + '];';
    #|                    }
    #|                  }
    #|                } else {
    #|                  const comma = rest.indexOf(',');
    #|                  if (comma < 0) {
    #|                    repl += 'const ' + rest.trim() + '=' + mvar + '.default;';
    #|                  } else {
    #|                    const defName = rest.slice(0, comma).trim();
    #|                    repl += 'const ' + defName + '=' + mvar + '.default;';
    #|                    const tail = rest.slice(comma + 1).trim();
    #|                    if (tail.startsWith('*')) {
    #|                      const m = /^\*\s*as\s+([A-Za-z_$\u00a1-\uffff][\w$\u00a1-\uffff]*)$/.exec(tail);
    #|                      if (m) repl += 'const ' + m[1] + '=' + mvar + ';';
    #|                    } else if (tail.startsWith('{')) {
    #|                      const inner = tail.slice(1, tail.lastIndexOf('}'));
    #|                      for (const [orig, local] of parseSpecList(inner)) {
    #|                        if (local !== 'default' && orig !== 'default' && !shadowedNames.has(local) && !patternBoundNames.has(local)) {
    #|                          liveImports[local] = { mvar: mvar, orig: orig };
    #|                        } else {
    #|                          repl += 'const ' + local + '=' + mvar + '[' + JSON.stringify(orig) + '];';
    #|                        }
    #|                      }
    #|                    }
    #|                  }
    #|                }
    #|                out.push(repl);
    #|                i = afterAttr;
    #|                prevTok = ';';
    #|                prevParenCtrl = false;
    #|                continue;
    #|              }
    #|            }
    #|          }
    #|        } else if (!isNested && braceDepth === 0 && source.startsWith('export', i) && !isIdentChar(source[i + 6])) {
    #|          let p = skipWs(i + 6);
    #|          if (source.startsWith('default', p) && !isIdentChar(source[p + 7])) {
    #|            const afterDef = skipWs(p + 7);
    #|            const fnM = /^(async\s+function\s*\*?|function\s*\*?|class)\s+([A-Za-z_$\u00a1-\uffff][\w$\u00a1-\uffff]*)/.exec(source.slice(afterDef, afterDef + 128));
    #|            if (fnM) {
    #|              deferredExports.push('__exports.default=' + fnM[2] + ';');
    #|              i = afterDef;
    #|              prevTok = ';';
    #|              prevParenCtrl = false;
    #|              continue;
    #|            }
    #|            out.push('__exports.default=');
    #|            i = afterDef;
    #|            prevTok = '=';
    #|            prevParenCtrl = false;
    #|            continue;
    #|          }
    #|          if (source[p] === '*') {
    #|            let p2 = skipWs(p + 1);
    #|            if (source.startsWith('as', p2) && !isIdentChar(source[p2 + 2])) {
    #|              let p3 = skipWs(p2 + 2);
    #|              let aliasName = null;
    #|              if (source[p3] === '\'' || source[p3] === '"') {
    #|                const aEnd = skipString(source, p3);
    #|                aliasName = decodeJsString(source.slice(p3, aEnd));
    #|                p3 = aEnd;
    #|              } else if (isIdentChar(source[p3])) {
    #|                const s0 = p3;
    #|                while (p3 < n && isIdentChar(source[p3])) p3++;
    #|                aliasName = source.slice(s0, p3);
    #|              }
    #|              if (aliasName !== null) {
    #|                const pFrom = skipWs(p3);
    #|                if (source.startsWith('from', pFrom) && !isIdentChar(source[pFrom + 4])) {
    #|                  const qPos = skipWs(pFrom + 4);
    #|                  if (source[qPos] === '\'' || source[qPos] === '"') {
    #|                    const qEnd = skipString(source, qPos);
    #|                    const spec = source.slice(qPos, qEnd);
    #|                    const afterAttr = skipImportAttrs(qEnd);
    #|                    out.push('__exports[' + JSON.stringify(aliasName) + ']=__emoonImport(' + urlLit + ',' + spec + ');');
    #|                    i = afterAttr;
    #|                    prevTok = ';';
    #|                    prevParenCtrl = false;
    #|                    continue;
    #|                  }
    #|                }
    #|              }
    #|            } else if (source.startsWith('from', p2) && !isIdentChar(source[p2 + 4])) {
    #|              const qPos = skipWs(p2 + 4);
    #|              if (source[qPos] === '\'' || source[qPos] === '"') {
    #|                const qEnd = skipString(source, qPos);
    #|                const spec = source.slice(qPos, qEnd);
    #|                const afterAttr = skipImportAttrs(qEnd);
    #|                const mvar = '__emoonRe' + (tmpId++);
    #|                out.push('const ' + mvar + '=__emoonImport(' + urlLit + ',' + spec + ');for(const __k of Object.keys(' + mvar + ')){if(__k!=="default")__exports[__k]=' + mvar + '[__k];}');
    #|                i = afterAttr;
    #|                prevTok = ';';
    #|                prevParenCtrl = false;
    #|                continue;
    #|              }
    #|            }
    #|          }
    #|          if (source[p] === '{') {
    #|            const closeAfter = skipBalancedBrace(p);
    #|            const closeIdx = closeAfter - 1;
    #|            if (closeIdx > p && source[closeIdx] === '}') {
    #|              const inner = source.slice(p + 1, closeIdx);
    #|              const afterClose = skipWs(closeAfter);
    #|              if (source.startsWith('from', afterClose) && !isIdentChar(source[afterClose + 4])) {
    #|                const qPos = skipWs(afterClose + 4);
    #|                if (source[qPos] === '\'' || source[qPos] === '"') {
    #|                  const qEnd = skipString(source, qPos);
    #|                  const spec = source.slice(qPos, qEnd);
    #|                  const afterAttr = skipImportAttrs(qEnd);
    #|                  const mvar = '__emoonRe' + (tmpId++);
    #|                  let repl = 'const ' + mvar + '=__emoonImport(' + urlLit + ',' + spec + ');';
    #|                  for (const [orig, expName] of parseSpecList(inner)) {
    #|                    repl += '__exports[' + JSON.stringify(expName) + ']=' + mvar + '[' + JSON.stringify(orig) + '];';
    #|                  }
    #|                  out.push(repl);
    #|                  i = afterAttr;
    #|                  prevTok = ';';
    #|                  prevParenCtrl = false;
    #|                  continue;
    #|                }
    #|              } else {
    #|                for (const [local, expName] of parseSpecList(inner)) {
    #|                  const liveEntry = liveImports[local];
    #|                  deferredExports.push('__exports[' + JSON.stringify(expName) + ']=' + (liveEntry ? liveRef(liveEntry) : local) + ';');
    #|                }
    #|                i = closeAfter;
    #|                prevTok = ';';
    #|                prevParenCtrl = false;
    #|                continue;
    #|              }
    #|            }
    #|          }
    #|          const fnClassM = /^(async\s+function\s*\*?|function\s*\*?|class)\s+([A-Za-z_$\u00a1-\uffff][\w$\u00a1-\uffff]*)/.exec(source.slice(p, p + 128));
    #|          if (fnClassM) {
    #|            deferredExports.push('__exports[' + JSON.stringify(fnClassM[2]) + ']=' + fnClassM[2] + ';');
    #|            i = p;
    #|            prevTok = ';';
    #|            prevParenCtrl = false;
    #|            continue;
    #|          }
    #|          const varKwM = /^(const|let|var)(?![A-Za-z0-9_$])/.exec(source.slice(p, p + 16));
    #|          if (varKwM) {
    #|            const boundNames = collectVarDeclNames(source, p + varKwM[1].length);
    #|            if (boundNames.length > 0) {
    #|              for (const nm of boundNames) {
    #|                deferredExports.push('__exports[' + JSON.stringify(nm) + ']=' + nm + ';');
    #|              }
    #|              i = p;
    #|              prevTok = ';';
    #|              prevParenCtrl = false;
    #|              continue;
    #|            }
    #|          }
    #|        }
    #|      }
    #|      if (isIdentChar(ch)) {
    #|        let j = i + 1;
    #|        while (j < n && isIdentChar(source[j])) j++;
    #|        const ident = source.slice(i, j);
    #|        const wasPendingBinding = pendingBinding;
    #|        if (bindingPatternDepth === 0) {
    #|          if (ident === 'const' || ident === 'let' || ident === 'var') pendingBinding = true;
    #|          else pendingBinding = false;
    #|          if (ident === 'catch') { pendingCatch = true; pendingCatchBody = true; shadowScopes.push([]); }
    #|          else if (ident !== 'function') pendingCatch = false;
    #|          if (ident === 'for') { pendingForBody = true; shadowScopes.push([]); }
    #|          if (ident === 'function') pendingFuncParams = true;
    #|        }
    #|        if (inBindingPosition() && liveImports[ident]) {
    #|          let q = j;
    #|          while (q < n && (source[q] === ' ' || source[q] === '\t' || source[q] === '\r' || source[q] === '\n')) q++;
    #|          const nc = q < n ? source[q] : '';
    #|          if (nc !== ':') recordShadow(ident);
    #|        }
    #|        const liveEntry = liveImports[ident];
    #|        const spreadSpread = prevTok === '.' && source.slice(i - 3, i) === '...';
    #|        if (liveEntry && (prevTok !== '.' || spreadSpread) && prevTok !== '?.') {
    #|          let k = j;
    #|          while (k < n && (source[k] === ' ' || source[k] === '\t' || source[k] === '\r' || source[k] === '\n')) k++;
    #|          const nextCh = k < n ? source[k] : '';
    #|          const assignOp = startsAssignOpAt(k);
    #|          const labelPos = nextCh === ':' && ['{', ',', ';', '}', ''].includes(prevTok);
    #|          const bindingPos = inBindingPosition() || pendingBinding || pendingCatch || assignOp || labelPos ||
    #|            prevTok === 'break' || prevTok === 'continue' || prevTok === '++' || prevTok === '--' ||
    #|            (prevTok === '(' && startsOfInAfterWs(k)) ||
    #|            (prevTok === '=' && nextCh === '>');
    #|          if (bindingPos) {
    #|            out.push(ident);
    #|            prevTok = ident;
    #|            prevParenCtrl = false;
    #|            i = j;
    #|            continue;
    #|          }
    #|          const insideObject = braceStack.length > 0 && braceStack[braceStack.length - 1] === '{object';
    #|          const shorthand = insideObject && (nextCh === ',' || nextCh === '}') && (prevTok === '{' || prevTok === ',');
    #|          let methodDef = false;
    #|          if (nextCh === '(') {
    #|            let d = 0;
    #|            let q = k;
    #|            while (q < n) {
    #|              const c = source[q];
    #|              if (c === '\'' || c === '"') { q = skipString(source, q); continue; }
    #|              if (c === '`') { q = skipTemplate(source, q); continue; }
    #|              if (c === '/' && source[q + 1] === '/') { q += 2; while (q < n && source[q] !== '\n') q++; continue; }
    #|              if (c === '/' && source[q + 1] === '*') { q += 2; while (q < n && !(source[q] === '*' && source[q + 1] === '/')) q++; q += 2; continue; }
    #|              if (c === '(') d++;
    #|              else if (c === ')') { d--; if (d === 0) { q++; break; } }
    #|              q++;
    #|            }
    #|            while (q < n && (source[q] === ' ' || source[q] === '\t' || source[q] === '\r' || source[q] === '\n')) q++;
    #|            if (q < n && source[q] === '{') methodDef = true;
    #|          }
    #|          const fieldPosition = nextCh === '=' && (prevTok === ';' || prevTok === '{' || prevTok === '}');
    #|          const keyColon = nextCh === ':' && (prevTok === '{' || prevTok === ',' || prevTok === ';');
    #|          const propertyKey = !shorthand && (keyColon || methodDef || fieldPosition);
    #|          if (shorthand) {
    #|            out.push(ident + ': ' + liveRef(liveEntry));
    #|          } else if (!propertyKey) {
    #|            out.push(liveRef(liveEntry));
    #|          } else {
    #|            out.push(ident);
    #|          }
    #|          prevTok = ident;
    #|          prevParenCtrl = false;
    #|          i = j;
    #|          continue;
    #|        }
    #|        out.push(ident);
    #|        prevTok = ident;
    #|        prevParenCtrl = false;
    #|        i = j;
    #|        continue;
    #|      }
    #|      if ((ch === '+' && source[i + 1] === '+') || (ch === '-' && source[i + 1] === '-') || (ch === '?' && source[i + 1] === '.')) {
    #|        const two = source.slice(i, i + 2);
    #|        out.push(two);
    #|        prevTok = two;
    #|        prevParenCtrl = false;
    #|        i += 2;
    #|        continue;
    #|      }
    #|      if (ch === '=' && bindingPatternDepth > 0 && exprKeyDepth === 0) {
    #|        const topP = patternStack[patternStack.length - 1];
    #|        if (topP && !topP.expr) topP.expr = true;
    #|      }
    #|      if (ch === ',' && bindingPatternDepth > 0 && exprKeyDepth === 0) {
    #|        const topP = patternStack[patternStack.length - 1];
    #|        if (topP && topP.expr && braceStack.length === topP.baseLen) topP.expr = false;
    #|      }
    #|      if (ch === '{' || ch === '[') {
    #|        const topP = patternStack[patternStack.length - 1];
    #|        const bindNow = inBindingPosition();
    #|        const computedKey = ch === '[' && bindNow && topP && topP.kind === '{' && (prevTok === '{' || prevTok === ',');
    #|        if (computedKey) {
    #|          braceStack.push('[exprKey');
    #|          exprKeyDepth++;
    #|        } else {
    #|          const atParamPosition = braceStack.length > 0 && braceStack[braceStack.length - 1] === '(param' && (prevTok === '(' || prevTok === ',');
    #|          const startsAssignmentPattern = !pendingBinding && !pendingCatch && !bindNow && matchingCloseFollowedByEquals(i);
    #|          const startsPattern = pendingBinding || pendingCatch || atParamPosition || bindNow || startsAssignmentPattern;
    #|          if (startsPattern) {
    #|            braceStack.push(ch === '{' ? '{pattern' : '[pattern');
    #|            bindingPatternDepth++;
    #|            patternStack.push({ expr: false, baseLen: braceStack.length, kind: ch });
    #|            pendingBinding = false;
    #|            pendingCatch = false;
    #|          } else if (ch === '{') {
    #|            const objectPrev = ['=', '(', '[', ',', ':', 'return', 'yield', 'await', '?', '||', '&&', '??', '+', '-', '!', '~', 'typeof', 'void', 'delete', 'throw'];
    #|            let marker = objectPrev.includes(prevTok) ? '{object' : '{block';
    #|            if (marker === '{block' && pendingCatchBody) { marker = '{catchBlock'; pendingCatchBody = false; }
    #|            else if (marker === '{block' && pendingForBody) { marker = '{forBlock'; pendingForBody = false; }
    #|            braceStack.push(marker);
    #|            shadowScopes.push([]);
    #|          } else {
    #|            braceStack.push('[');
    #|          }
    #|        }
    #|        if (ch === '{') braceDepth++;
    #|      } else if (ch === '}' || ch === ']') {
    #|        const top = braceStack.length > 0 ? braceStack[braceStack.length - 1] : '';
    #|        if (ch === '}' && top.startsWith('{')) {
    #|          if (top === '{pattern') {
    #|            bindingPatternDepth = Math.max(0, bindingPatternDepth - 1);
    #|            patternStack.pop();
    #|          } else {
    #|            restoreShadowScope();
    #|            if (top === '{catchBlock' || top === '{forBlock') restoreShadowScope();
    #|          }
    #|          braceStack.pop();
    #|          braceDepth = Math.max(0, braceDepth - 1);
    #|        } else if (ch === ']' && top === '[exprKey') {
    #|          braceStack.pop();
    #|          exprKeyDepth = Math.max(0, exprKeyDepth - 1);
    #|        } else if (ch === ']' && (top === '[' || top === '[pattern')) {
    #|          if (top === '[pattern') {
    #|            bindingPatternDepth = Math.max(0, bindingPatternDepth - 1);
    #|            patternStack.pop();
    #|          }
    #|          braceStack.pop();
    #|        }
    #|      } else if (ch === '(') {
    #|        if (pendingFuncParams) { braceStack.push('(param'); pendingFuncParams = false; }
    #|        else if (parenFollowedByArrow(i)) braceStack.push('(param');
    #|        else braceStack.push('(');
    #|      } else if (ch === ')') {
    #|        if (braceStack.length > 0 && braceStack[braceStack.length - 1].startsWith('(')) braceStack.pop();
    #|      }
    #|      if (ch === '(') { parenStack.push(CTRL_PAREN_KW.has(prevTok)); prevParenCtrl = false; }
    #|      else if (ch === ')') { prevParenCtrl = parenStack.length > 0 ? parenStack.pop() : false; }
    #|      else { prevParenCtrl = false; }
    #|      out.push(ch);
    #|      prevTok = ch;
    #|      i++;
    #|    }
    #|    if (deferredExports.length > 0) {
    #|      out.push('\n;' + deferredExports.join('\n'));
    #|    }
    #|    if (__esmProf) console.error('EMOON_ESM_PROFILE bytes=' + source.length + ' pattern_ms=' + (__esmT1 - __esmT0) + ' shadow_ms=' + (__esmT2 - __esmT1) + ' scan_ms=' + (Date.now() - __esmT2));
    #|    return out.join('');
    #|  }
  s
}

///|
fn esm_runner_bootstrap_js() -> String {
  let head =
    #|(() => {
    #|  if (globalThis.__emoonEsmRun) return true;
    #|  if (typeof globalThis.__emoonMetaInfo !== 'function') {
    #|    globalThis.__emoonMetaInfo = function (url, main) {
    #|      const u = String(url || '');
    #|      const filename = u.startsWith('file://') ? decodeURIComponent(u.slice(7)) : u;
    #|      const dirname = filename.replace(/\/[^/]*$/, '') || '/';
    #|      return { url: u, main: Boolean(main), filename: filename, dirname: dirname, resolve: function (spec) { return new URL(String(spec), u).href; } };
    #|    };
    #|  }
    #|  const rawResolve = globalThis.__emoonEsmResolve;
    #|  delete globalThis.__emoonEsmResolve;
    #|  if (typeof rawResolve !== 'function') throw Error('Missing __emoonEsmResolve host hook');
    #|  const modCache = Object.create(null);
    #|  let entryModuleUrl = null;
  let tail =
    #|  function runModule(url, source) {
    #|    const key = String(url || '<module>');
    #|    if (Object.prototype.hasOwnProperty.call(modCache, key)) {
    #|      return modCache[key];
    #|    }
    #|    const exportsObj = Object.create(null);
    #|    modCache[key] = exportsObj;
    #|    if (entryModuleUrl === null) entryModuleUrl = key;
    #|    const body = transformEsm(String(source || ''), key, false, entryModuleUrl === key);
    #|    const fn = new Function('__exports', '__emoonImport', '__emoonDynImport', body);
    #|    fn(exportsObj, importSync, importAsync);
    #|    return exportsObj;
    #|  }
    #|  function importSync(parentUrl, specifier) {
    #|    const resText = rawResolve(JSON.stringify([String(parentUrl || ''), String(specifier || '')]));
    #|    const info = JSON.parse(String(resText || '{}'));
    #|    if (!info || !info.ok) {
    #|      throw new Error('Cannot resolve ES module ' + JSON.stringify(specifier) + ' from ' + JSON.stringify(parentUrl));
    #|    }
    #|    return runModule(info.url, info.source);
    #|  }
    #|  function importAsync(parentUrl, specifier) {
    #|    return Promise.resolve().then(() => importSync(parentUrl, specifier));
    #|  }
    #|  Object.defineProperty(globalThis, '__emoonEsmRun', {
    #|    value: runModule,
    #|    writable: false,
    #|    enumerable: false,
    #|    configurable: false,
    #|  });
    #|  return true;
    #|})()
  head + "\n" + esm_transform_js() + "\n" + tail
}

///|
pub fn create_heme_renderer_realm() -> Result[HemeRealm, String] {
  let profile = startup_profile_enabled()
  let use_cold = use_cold_ctx_enabled()
  let mut warm_ms = 0UL
  let was_cold = use_cold || !bootstrap_template_warmed.val
  if !use_cold && !bootstrap_template_warmed.val {
    let t_warm0 = if profile { startup_profile_now_ms() } else { 0UL }
    @engine.warm_bootstrap_template()
    bootstrap_template_warmed.val = true
    if profile {
      warm_ms = startup_profile_now_ms() - t_warm0
    }
  }
  let t_clone0 = if profile { startup_profile_now_ms() } else { 0UL }
  let ctx = if use_cold {
    @engine.Context::new_cold()
  } else {
    @engine.Context::new()
  }
  ctx.set_heap_limit(4_294_967_296UL)
  live_contexts.val += 1
  total_contexts_created.val += 1
  emit_resource_counters("create")
  if profile {
    let clone_ms = startup_profile_now_ms() - t_clone0
    startup_profile_log(
      "realm.create",
      "cold_template=" + was_cold.to_string() +
      " runtime_builtins_ms=" + warm_ms.to_string() +
      " context_clone_ms=" + clone_ms.to_string(),
    )
  }
  let json_stringify_handle : Ref[@engine.JsHandle?] = { val: None }
  let ensure_json_stringify : () -> @engine.JsHandle? = fn() {
    match json_stringify_handle.val {
      Some(h) => Some(h)
      None =>
        match resolve_json_stringify_handle(ctx) {
          Ok(h) => {
            json_stringify_handle.val = Some(h)
            live_handles.val += 1
            Some(h)
          }
          Err(_) => None
        }
    }
  }
  let measure_installed : Ref[Bool] = { val: false }
  let esm_installed : Ref[Bool] = { val: false }
  let disposed : Ref[Bool] = { val: false }
  let eval_json_diag_printed : Ref[Bool] = { val: false }
  let eval_json_diag : (String) -> Unit = fn(stage) {
    if !eval_json_diag_printed.val && @env.get_env_var("EMOON_IPC_DIAGNOSTICS") == Some("1") {
      eval_json_diag_printed.val = true
      @host_ffi.stderr_write("emoon-eval-json-fail " + stage + "\n")
    }
  }
  let global_fn_handles : Map[String, @engine.JsHandle] = {}
  let installed_host_fn_names : Map[String, Bool] = {}
  let mod_sources : Map[String, String] = {}
  let mod_specifiers : Map[String, String] = {}
  let module_resolver : Ref[((String, String) -> (String, String)?)?] = {
    val: None,
  }
  let install_host_fn : (String, (String) -> String) -> Bool = fn(name, handler) {
    if disposed.val || ctx.is_disposed() {
      return false
    }
    try {
      ctx.define_global_function(name, arity=1, fn(call) {
        let arg_str = if call.args.length() > 0 {
          match call.args[0] {
            String(s) => s
            Undefined => ""
            Null => "null"
            other =>
              try {
                call.ctx.format_value(other)
              } catch {
                _ => ""
              }
          }
        } else {
          ""
        }
        @engine.JsValue::String(handler(arg_str))
      })
      if !installed_host_fn_names.contains(name) {
        installed_host_fn_names.set(name, true)
        live_host_functions.val += 1
      }
      true
    } catch {
      _ => false
    }
  }
  let ensure_esm_runner : () -> Result[Unit, String] = fn() {
    if esm_installed.val {
      return Ok(())
    }
    let ok = install_host_fn("__emoonEsmResolve", fn(req_json) {
      let parsed = try {
        @json.parse(req_json)
      } catch {
        _ => return "{\"ok\":false}"
      }
      match parsed {
        Array([String(parent), String(spec)]) => {
          let resolved_url = match mod_specifiers.get(parent + "\u0000" + spec) {
            Some(u) => Some(u)
            None =>
              match mod_specifiers.get(spec) {
                Some(u) => Some(u)
                None =>
                  if mod_sources.contains(spec) {
                    Some(spec)
                  } else {
                    None
                  }
              }
          }
          match resolved_url {
            Some(u) =>
              match mod_sources.get(u) {
                Some(src) =>
                  "{\"ok\":true,\"url\":" +
                  Json::string(u).stringify() +
                  ",\"source\":" +
                  Json::string(src).stringify() +
                  "}"
                None => "{\"ok\":false}"
              }
            None =>
              match module_resolver.val {
                Some(resolver) =>
                  match resolver(parent, spec) {
                    Some((u, src)) => {
                      mod_sources.set(u, src)
                      mod_specifiers.set(parent + "\u0000" + spec, u)
                      "{\"ok\":true,\"url\":" +
                      Json::string(u).stringify() +
                      ",\"source\":" +
                      Json::string(src).stringify() +
                      "}"
                    }
                    None => "{\"ok\":false}"
                  }
                None => "{\"ok\":false}"
              }
          }
        }
        _ => "{\"ok\":false}"
      }
    })
    if !ok {
      return Err("heme: failed to install __emoonEsmResolve host hook")
    }
    match eval_with_compiled_cache(ctx, esm_runner_bootstrap_js(), "<heme-esm-runner>") {
      Ok(_) => {
        esm_installed.val = true
        Ok(())
      }
      Err(e) => Err("heme: ESM runner bootstrap failed: " + e)
    }
  }
  Ok({
    backend_name: "heme",
    eval_script: fn(source, filename) {
      if disposed.val || ctx.is_disposed() {
        return Err("heme: renderer context disposed")
      }
      eval_with_compiled_cache(ctx, source, filename)
    },
    eval_module: fn(source, specifier) {
      if disposed.val || ctx.is_disposed() {
        return Err("heme: renderer context disposed")
      }
      match ensure_esm_runner() {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
      mod_sources.set(specifier, source)
      let invoke = "__emoonEsmRun(" +
        Json::string(specifier).stringify() +
        "," +
        Json::string(source).stringify() +
        ");"
      eval_with_compiled_cache(ctx, invoke, specifier)
    },
    register_module: fn(parent, specifier, url, source) {
      mod_sources.set(url, source)
      mod_specifiers.set(parent + "\u0000" + specifier, url)
      if !mod_specifiers.contains(specifier) {
        mod_specifiers.set(specifier, url)
      }
      Ok(())
    },
    set_module_resolver: fn(resolver) { module_resolver.val = resolver },
    eval_json: fn(source, filename) {
      if disposed.val || ctx.is_disposed() {
        eval_json_diag("disposed")
        return None
      }
      let stringify_h = match resolve_json_stringify_handle(ctx) {
        Ok(h) => h
        Err(e) => {
          eval_json_diag("resolve: " + e)
          return None
        }
      }
      let diag_stage : Ref[String] = { val: "eval" }
      try {
        let v = if !disable_compiled_cache_enabled() &&
          source.length() <= eval_json_cache_max_bytes {
          let cache_key = filename + "\u0000" + source
          match eval_json_compiled_cache.get(cache_key) {
            Some(compiled) => ctx.eval_compiled(compiled, filename~)
            None => {
              let compiled = @engine.compile_script(source, filename~)
              if eval_json_compiled_cache.length() < eval_json_cache_max_entries {
                eval_json_compiled_cache.set(cache_key, compiled)
              }
              ctx.eval_compiled(compiled, filename~)
            }
          }
        } else {
          ctx.eval(source, filename~)
        }
        match v {
          Undefined => {
            ctx.release_handle(stringify_h)
            eval_json_diag("undefined-result")
            None
          }
          _ => {
            diag_stage.val = "stringify"
            let res = try {
              ctx.call_function(stringify_h, [v])
            } catch {
              _ => {
                release_if_handle(ctx, v)
                ctx.release_handle(stringify_h)
                eval_json_diag("stringify-throw")
                return None
              }
            }
            release_if_handle(ctx, v)
            ctx.release_handle(stringify_h)
            match res {
              String(s) => Some(s)
              other => {
                release_if_handle(ctx, other)
                eval_json_diag("non-string-result")
                None
              }
            }
          }
        }
      } catch {
        @engine.EngineError(e) => {
          eval_json_diag("outer:" + diag_stage.val + ":" + format_engine_error(e))
          None
        }
        _ => {
          eval_json_diag("outer:" + diag_stage.val + ":unknown")
          None
        }
      }
    },
    call_global_str: fn(name, args) {
      if disposed.val || ctx.is_disposed() {
        return Err("heme: renderer context disposed")
      }
      let fn_h = match global_fn_handles.get(name) {
        Some(h) => h
        None =>
          try {
            match ctx.get_global(name) {
              Function(h) => {
                global_fn_handles.set(name, h)
                live_handles.val += 1
                h
              }
              other => {
                release_if_handle(ctx, other)
                return Err("heme: global " + name + " is not a function")
              }
            }
          } catch {
            @engine.EngineError(e) => return Err(format_engine_error(e))
          }
      }
      let js_args = args.map(fn(s) { @engine.JsValue::String(s) })
      try {
        match ctx.call_function(fn_h, js_args) {
          Undefined => Ok(None)
          Null => Ok(Some("null"))
          Boolean(b) => Ok(Some(if b { "true" } else { "false" }))
          Number(n) => Ok(Some(n.to_string()))
          String(s) => Ok(Some(s))
          other => {
            release_if_handle(ctx, other)
            Ok(None)
          }
        }
      } catch {
        @engine.EngineError(e) => Err(format_engine_error(e))
      }
    },
    collect_garbage: fn() {
      if !disposed.val && !ctx.is_disposed() {
        ctx.collect_garbage()
      }
    },
    install_measure: fn(handler) {
      if measure_installed.val || disposed.val || ctx.is_disposed() {
        return false
      }
      let ok = install_host_fn("__emoonMeasureSnapshot", handler)
      if ok {
        measure_installed.val = true
      }
      ok
    },
    install_host_function: install_host_fn,
    drain_microtasks: fn() {
      if disposed.val || ctx.is_disposed() {
        return Ok(())
      }
      try {
        ctx.drain_microtasks()
        Ok(())
      } catch {
        @engine.EngineError(e) => Err(format_engine_error(e))
      }
    },
    dispose: fn() {
      if !disposed.val {
        disposed.val = true
        module_resolver.val = None
        mod_sources.clear()
        mod_specifiers.clear()
        match json_stringify_handle.val {
          Some(h) => {
            ctx.release_handle(h)
            json_stringify_handle.val = None
            live_handles.val -= 1
          }
          None => ()
        }
        for _, h in global_fn_handles {
          ctx.release_handle(h)
          live_handles.val -= 1
        }
        global_fn_handles.clear()
        let host_fn_count = installed_host_fn_names.length()
        if host_fn_count > 0 {
          live_host_functions.val -= host_fn_count
          installed_host_fn_names.clear()
        }
        ctx.dispose()
        live_contexts.val -= 1
        total_contexts_disposed.val += 1
        emit_resource_counters("dispose")
      }
    },
  })
}
