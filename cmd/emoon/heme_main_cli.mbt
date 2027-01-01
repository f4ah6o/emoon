///|
/// Execute `ELECTRON_RUN_AS_NODE=1` CLI mode purely on `f4ah6o/heme` without
/// initializing GPUI/X11/AppKit or linking `libnode`.
fn run_heme_node_cli(args : Array[String]) -> Int {
  let cli_realm = match @heme_renderer.create_heme_renderer_realm() {
    Ok(r) => r
    Err(e) => {
      @host_ffi.stderr_write("emoon: failed to create heme CLI realm: " + e + "\n")
      return 1
    }
  }
  defer (cli_realm.dispose)()

  let exit_code : Ref[Int?] = { val: None }
  let cli_next_timer_due : Ref[UInt64?] = { val: None }
  ignore((cli_realm.install_host_function)("__emoonMainWindowCall", fn(_req) {
    "{\"rc\":-1,\"doc\":\"0\"}"
  }))
  ignore((cli_realm.install_host_function)("__emoonMainTimerWake", fn(due_str) {
    if due_str == "" {
      cli_next_timer_due.val = None
    } else {
      cli_next_timer_due.val = Some(parse_u64_decimal(due_str))
    }
    ""
  }))
  ignore((cli_realm.install_host_function)("__emoonGetEsmTransformJs", fn(_unused) {
    @heme_renderer.esm_transform_js()
  }))
  ignore((cli_realm.install_host_function)("__emoonGetNodeExtraBuiltinsJs", fn(_unused) {
    heme_main_node_builtins_extra_js()
  }))
  install_heme_os_host_functions(cli_realm, exit_code, true)

  match (cli_realm.eval_script)(heme_main_bootstrap_js(), "<heme-node-cli-bootstrap>") {
    Ok(_) => ()
    Err(e) => {
      @host_ffi.stderr_write("emoon: heme CLI bootstrap error: " + e + "\n")
      return 1
    }
  }

  let raw_exec = if args.length() > 0 { args[0] } else { "emoon" }
  let exec_path = if raw_exec.has_prefix("/") {
    raw_exec
  } else {
    match @host_ffi.real_path(raw_exec) {
      Some(p) => p
      None => raw_exec
    }
  }
  let cwd = match @host_ffi.real_path(".") {
    Some(p) => p
    None => "/"
  }
  let cli_args : Array[Json] = []
  for i in 1..<args.length() {
    cli_args.push(Json::string(args[i]))
  }
  let cfg_json = Json::object(
    Map([
      ("execPath", Json::string(exec_path)),
      ("cwd", Json::string(cwd)),
      ("args", Json::array(cli_args)),
    ]),
  ).stringify()

  let call = "__emoonNodeCliRun(" + Json::string(cfg_json).stringify() + ")"
  match (cli_realm.eval_script)(call, "<heme-node-cli>") {
    Ok(_) => ()
    Err(e) => {
      if exit_code.val is Some(c) {
        return c
      }
      @host_ffi.stderr_write("emoon: " + e + "\n")
      return 1
    }
  }
  ignore((cli_realm.drain_microtasks)())

  while exit_code.val is None {
    let mut ran = false
    if (cli_realm.eval_json)("__emoonMainPollFds()", "<cli-poll-fds>") == Some("true") {
      ran = true
      ignore((cli_realm.drain_microtasks)())
    }
    if (cli_realm.eval_json)("__emoonMainPollAsync()", "<cli-poll-async>") == Some("true") {
      ran = true
      ignore((cli_realm.drain_microtasks)())
    }
    let timer_due = match cli_next_timer_due.val {
      Some(due) => due == 0UL || @host_ffi.now_ms() >= due
      None => false
    }
    if timer_due {
      if (cli_realm.eval_json)("__emoonMainRunTimers()", "<cli-timers>") == Some("true") {
        ran = true
        ignore((cli_realm.drain_microtasks)())
      }
    }
    if exit_code.val is Some(_) {
      break
    }
    if cli_next_timer_due.val is None {
      let has_work = (cli_realm.eval_json)("__emoonMainHasWork()", "<cli-has-work>")
      if has_work != Some("true") {
        if @env.get_env_var("EMOON_IPC_DIAGNOSTICS") == Some("1") {
          let hw = match has_work { Some(s) => s; None => "<none>" }
          let probe = match (cli_realm.eval_json)("1+1", "<diag-probe>") { Some(s) => s; None => "<none>" }
          @host_ffi.stderr_write("emoon-cli-break(no-timer) has_work=" + hw + " probe=" + probe + " ran=" + ran.to_string() + "\n")
        }
        break
      }
    } else if !ran {
      let has_work = (cli_realm.eval_json)("__emoonMainHasWork()", "<cli-has-work>")
      if has_work != Some("true") {
        if @env.get_env_var("EMOON_IPC_DIAGNOSTICS") == Some("1") {
          let hw = match has_work { Some(s) => s; None => "<none>" }
          @host_ffi.stderr_write("emoon-cli-break(timer) has_work=" + hw + " ran=" + ran.to_string() + "\n")
        }
        break
      }
    }
    if !ran {
      @host_ffi.sleep_ms(4)
    }
  }

  if @env.get_env_var("EMOON_IPC_DIAGNOSTICS") == Some("1") {
    let d_connected = match (cli_realm.eval_json)("String(globalThis.process && globalThis.process.connected)", "<diag>") { Some(s) => s; None => "err" }
    let d_haswork = match (cli_realm.eval_json)("String(__emoonMainHasWork())", "<diag>") { Some(s) => s; None => "err" }
    let d_async = match (cli_realm.eval_json)("String(typeof __emoonMainHasAsyncWork === 'function' && __emoonMainHasAsyncWork())", "<diag>") { Some(s) => s; None => "err" }
    let d_fds = match (cli_realm.eval_json)("String(typeof __emoonMainHasActiveFds === 'function' && __emoonMainHasActiveFds())", "<diag>") { Some(s) => s; None => "err" }
    let d_exit = match exit_code.val { Some(_) => "some"; None => "none" }
    @host_ffi.stderr_write("emoon-cli-loop-end exit=" + d_exit + " connected=" + d_connected + " haswork=" + d_haswork + " async=" + d_async + " fds=" + d_fds + "\n")
  }
  match exit_code.val {
    Some(c) => c
    None =>
      match (cli_realm.eval_json)("Number(globalThis.process && globalThis.process.exitCode) || 0", "<cli-exit-code>") {
        Some(s) => parse_int_decimal(s)
        None => 0
      }
  }
}
