///|
/// Compact snapshot returned by JS `__emoonMainStep`:
/// `"ran|work|childAlive|fd1,fd2,..."`.
struct MainStepSnapshot {
  ran : Bool
  work : Bool
  child_alive : Bool
  fds : FixedArray[Int]
}

///|
fn parse_main_step_snapshot(raw : String) -> MainStepSnapshot {
  let parts = raw.split("|").map(fn(s) { s.to_owned() }).to_array()
  let ran = parts.length() > 0 && parts[0] == "1"
  let work = parts.length() > 1 && parts[1] == "1"
  let child_alive = parts.length() > 2 && parts[2] == "1"
  let fd_list : Array[Int] = []
  if parts.length() > 3 && !parts[3].is_empty() {
    for tok in parts[3].split(",") {
      let t = tok.trim()
      if !t.is_empty() {
        let fd = parse_int_decimal(t.to_owned())
        if fd >= 3 {
          fd_list.push(fd)
        }
      }
    }
  }
  let fds = FixedArray::make(fd_list.length(), 0)
  for i = 0; i < fd_list.length(); i = i + 1 {
    fds[i] = fd_list[i]
  }
  { ran, work, child_alive, fds }
}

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
    // One JS call performs FD polling, async HTTP/TCP polling, due-timer
    // execution, work detection and active-FD collection for this iteration.
    let raw_step = match (cli_realm.call_global_str)("__emoonMainStep", ["0"]) {
      Ok(Some(s)) => s
      _ => "0|0|0|"
    }
    let step = parse_main_step_snapshot(raw_step)
    if step.ran {
      ignore((cli_realm.drain_microtasks)())
    }
    if exit_code.val is Some(_) {
      break
    }
    // `work` is sampled before the microtask drain above; a continuation may
    // have scheduled new timers or I/O. Only stop when this step did nothing
    // and no work remains.
    if !step.work && !step.ran {
      if @env.get_env_var("EMOON_IPC_DIAGNOSTICS") == Some("1") {
        @host_ffi.stderr_write("emoon-cli-break(step) ran=" + step.ran.to_string() + "\n")
      }
      break
    }
    // Block in poll() until the next timer deadline (capped at 250 ms) or an
    // FD becomes readable. Child process waitpid polling needs a 50 ms cap.
    let mut timeout = 250
    match cli_next_timer_due.val {
      Some(due) => {
        let now = @host_ffi.now_ms()
        if due <= now {
          timeout = 0
        } else {
          let rem = due - now
          timeout = if rem < 250UL { rem.to_int() } else { 250 }
        }
      }
      None => ()
    }
    if step.child_alive && timeout > 50 {
      timeout = 50
    }
    if step.ran {
      timeout = 0
    }
    if timeout > 0 {
      ignore(@host_ffi.wait_io(step.fds, step.fds.length(), timeout))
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
