///|
/// Resolved CLI bundle selection shared across headless demos, OS GPU window
/// runners (`demo_macos`, `demo_linux`, `demo_x11`, `demo_windows`), and `cmd/snapshot`.
pub struct SelectedApp {
  bundle : @assets.Bundle
  main_entry : String
  default_click_id : String
  label : String
}

///|
fn find_cli_value(args : Array[String], flag : String) -> String? {
  for i = 0; i < args.length(); i = i + 1 {
    if args[i] == flag && i + 1 < args.length() {
      return Some(args[i + 1])
    }
  }
  None
}

///|
fn has_cli_flag(args : Array[String], flag : String) -> Bool {
  for a in args {
    if a == flag {
      return true
    }
  }
  false
}

///|
fn detect_main_entry(bundle : @assets.Bundle, explicit : String?) -> String? {
  match explicit {
    Some(entry) => if bundle.has(entry) { Some(entry) } else { None }
    None => {
      let candidates = [
        "emoon-main.mjs", "emoon-main.js", "main.mjs", "main.js", "index.mjs", "index.js",
      ]
      for c in candidates {
        if bundle.has(c) {
          return Some(c)
        }
      }
      None
    }
  }
}

///|
/// Resolve which embedded or filesystem Electron app bundle to boot from CLI flags:
/// - `--app-dir <path>` (with optional `--main <entry>`): load any prebuilt Electron app directory (including React 19 `dist/` bundles) from disk
/// - `--stretchly-dir <path>`: load unmodified Stretchly assets from disk
/// - `--todometer-real`: boot the real upstream todometer v3.0.3 unmodified db.js + preload/index.js
/// - `--gitify-real`: boot the real upstream Gitify v8.3.0 ESM modules (main handlers + preload + shared)
/// - `--gitify`: boot the Gitify v8.3.0 `window.gitify` compatibility bundle
/// - `--demo`: boot the minimal built-in Stretchly PoC bundle
/// - default / `--stretchly-real`: boot the embedded unmodified Stretchly v1.22.1 `miniBreak` bundle
pub fn resolve_bundle_from_args(
  args : Array[String],
) -> Result[SelectedApp, String] {
  match find_cli_value(args, "--app-dir") {
    Some(dir) =>
      match @assets.Bundle::from_dir(dir) {
        Ok(bundle) => {
          let explicit = find_cli_value(args, "--main")
          match detect_main_entry(bundle, explicit) {
            Some(main_entry) =>
              Ok({
                bundle,
                main_entry,
                default_click_id: match find_cli_value(args, "--click-id") {
                  Some(id) => id
                  None => ""
                },
                label: "app-dir:" + dir,
              })
            None =>
              Err(
                "main entry not found in '" +
                dir +
                "' (pass --main <file> or provide main.js / emoon-main.mjs)",
              )
          }
        }
        Err(msg) => Err(msg)
      }
    None =>
      match find_cli_value(args, "--stretchly-dir") {
        Some(dir) =>
          match @assets.stretchly_from_dir(dir) {
            Ok(bundle) =>
              Ok({
                bundle,
                main_entry: "emoon-stretchly-main.js",
                default_click_id: "postpone",
                label: "stretchly-dir:" + dir,
              })
            Err(msg) => Err(msg)
          }
        None =>
          if has_cli_flag(args, "--todometer-real") {
            Ok({
              bundle: @assets.todometer_real_bundle(),
              main_entry: "emoon-todometer-main.mjs",
              default_click_id: "todo-1-done",
              label: "todometer-v3.0.3-real-sqlite",
            })
          } else if has_cli_flag(args, "--gitify-real") {
            Ok({
              bundle: @assets.gitify_real_bundle(),
              main_entry: "emoon-gitify-real-main.mjs",
              default_click_id: "notif-0",
              label: "gitify-v8.3.0-real-esm",
            })
          } else if has_cli_flag(args, "--gitify") {
            Ok({
              bundle: @assets.gitify_compat_bundle(),
              main_entry: "emoon-gitify-main.js",
              default_click_id: "notif-0",
              label: "gitify-v8.3.0-compat",
            })
          } else if has_cli_flag(args, "--demo") {
            Ok({
              bundle: @assets.stretchly_demo_bundle(),
              main_entry: "main.js",
              default_click_id: "postpone-btn",
              label: "stretchly-demo",
            })
          } else {
            Ok({
              bundle: @assets.stretchly_real_bundle(),
              main_entry: "emoon-stretchly-main.js",
              default_click_id: "postpone",
              label: "stretchly-v1.22.1-unmodified",
            })
          }
      }
  }
}
