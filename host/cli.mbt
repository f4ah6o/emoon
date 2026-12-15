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
/// Resolve which embedded or filesystem Electron app bundle to boot from CLI flags:
/// - `--stretchly-dir <path>`: load unmodified Stretchly assets from disk
/// - `--todometer-real`: boot the real upstream todometer v3.0.3 unmodified db.js + preload/index.js
/// - `--gitify-real`: boot the real upstream Gitify v8.3.0 ESM modules (main handlers + preload + shared)
/// - `--gitify`: boot the Gitify v8.3.0 `window.gitify` compatibility bundle
/// - `--demo`: boot the minimal built-in Stretchly PoC bundle
/// - default / `--stretchly-real`: boot the embedded unmodified Stretchly v1.22.1 `miniBreak` bundle
pub fn resolve_bundle_from_args(
  args : Array[String],
) -> Result[SelectedApp, String] {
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
