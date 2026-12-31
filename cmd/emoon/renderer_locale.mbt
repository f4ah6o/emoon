///|
let renderer_dom_bootstrap_base_cache : Ref[String?] = { val: None }

///|
// Pass only the locale to the renderer and isolated preload worlds, and patch
// DOM layout/motion primitives needed by React 19 chat flow transitions.
fn renderer_dom_bootstrap() -> String {
  let bootstrap = match renderer_dom_bootstrap_base_cache.val {
    Some(cached) => cached
    None => {
      let motion_patch =
        #|;(() => {
        #|  const g = globalThis;
        #|  if (typeof g.Node === 'function') {
        #|    g.Node.DOCUMENT_POSITION_DISCONNECTED = 1;
        #|    g.Node.DOCUMENT_POSITION_PRECEDING = 2;
        #|    g.Node.DOCUMENT_POSITION_FOLLOWING = 4;
        #|    g.Node.DOCUMENT_POSITION_CONTAINS = 8;
        #|    g.Node.DOCUMENT_POSITION_CONTAINED_BY = 16;
        #|    g.Node.DOCUMENT_POSITION_IMPLEMENTATION_SPECIFIC = 32;
        #|    if (typeof g.Node.prototype.compareDocumentPosition !== 'function') {
        #|      g.Node.prototype.compareDocumentPosition = function compareDocumentPosition(other) {
        #|        if (other === this) return 0;
        #|        if (!(other instanceof g.Node)) return 1 | 32;
        #|        if (this.getRootNode() !== other.getRootNode()) {
        #|          return 1 | 32 | ((this._uid || 0) < (other._uid || 0) ? 4 : 2);
        #|        }
        #|        if (this.contains(other)) return 16 | 4;
        #|        if (other.contains(this)) return 8 | 2;
        #|        const ancestorsA = [];
        #|        for (let cur = this; cur; cur = cur.parentNode) ancestorsA.push(cur);
        #|        const ancestorsB = [];
        #|        for (let cur = other; cur; cur = cur.parentNode) ancestorsB.push(cur);
        #|        let i = ancestorsA.length - 1;
        #|        let j = ancestorsB.length - 1;
        #|        while (i >= 0 && j >= 0 && ancestorsA[i] === ancestorsB[j]) { i--; j--; }
        #|        const lca = ancestorsA[i + 1];
        #|        if (!lca) return 1 | 32 | ((this._uid || 0) < (other._uid || 0) ? 4 : 2);
        #|        const idxA = lca.childNodes.indexOf(ancestorsA[i]);
        #|        const idxB = lca.childNodes.indexOf(ancestorsB[j]);
        #|        return idxA < idxB ? 4 : 2;
        #|      };
        #|    }
        #|  }
        #|  if (typeof g.getComputedStyle === 'function') {
        #|    const baseGetComputedStyle = g.getComputedStyle;
        #|    g.getComputedStyle = (el) => {
        #|      const result = baseGetComputedStyle(el);
        #|      for (const key of ['marginLeft', 'marginRight', 'marginTop', 'marginBottom']) {
        #|        if (!(key in result) || result[key] === '') {
        #|          Object.defineProperty(result, key, { value: (el && el.style && el.style[key]) || '0px', enumerable: true, configurable: true });
        #|        }
        #|      }
        #|      return result;
        #|    };
        #|  }
        #|  if (typeof g.setTimeout === 'function' && typeof g.clearTimeout === 'function') {
        #|    g.requestAnimationFrame = (cb) => {
        #|      if (typeof cb !== 'function') throw new TypeError('requestAnimationFrame callback must be a function');
        #|      return g.setTimeout(() => cb(Date.now()), 16);
        #|    };
        #|    g.cancelAnimationFrame = (id) => { g.clearTimeout(id); };
        #|  }
        #|})();
      let compacted = @heme_renderer.compact_js_source(
        @electron_v2.react19_dom_bootstrap_js() + motion_patch,
      )
      renderer_dom_bootstrap_base_cache.val = Some(compacted)
      compacted
    }
  }
  for key in ["LC_ALL", "LC_MESSAGES", "LANG"] {
    if @env.get_env_var(key) is Some(raw) && !raw.is_empty() {
      let setup =
        #|(raw => {
        #|  const tag = raw.split(/[.@]/)[0].replaceAll("_", "-");
        #|  if (!/^[a-z]{2,3}(-[a-z0-9]{2,8})*$/i.test(tag)) return;
        #|  const language = tag.split("-")[0];
        #|  navigator.language = tag;
        #|  navigator.languages = tag === language ? [tag] : [tag, language];
        #|})
      return bootstrap + ";" + setup + "(" + Json::string(raw).stringify() + ");"
    }
  }
  bootstrap
}
