///|
// Pass only the locale to the renderer and isolated preload worlds.
fn renderer_dom_bootstrap() -> String {
  let bootstrap = @electron_v2.react19_dom_bootstrap_js()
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
