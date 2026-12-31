///|
/// Pure MoonBit `f4ah6o/heme` Main & CLI runtime host.
///
/// Main executes in a dedicated `heme` `@engine.Context` completely separate
/// from Preload and Renderer, with ZERO `libnode`, ZERO V8, ZERO QuickJS, and
/// ZERO external JS processes. Supports token-aware ESM via
/// `@heme_renderer.esm_transform_js()`, built-in VFS mounting at `/@emoon-vfs`
/// when `app_dir == ""`, and synchronous `ipcRenderer.sendSync`.

///|
fn run_heme_main_backend(
  rt : @electron_v2.ElectronV2Runtime,
  app_dir : String,
  manifest : @electron_v2.AppManifest,
  user_data_dir : String,
  exec_path : String,
  packaged : Bool,
  app_args : Array[String],
  test_driver : String,
) -> Int {
  let effective_app_dir = if app_dir == "" { "/@emoon-vfs" } else { app_dir }
  let resources_path = if app_dir == "" { "/@emoon-vfs" } else { parent_directory(app_dir) }
  let vfs_mount = if app_dir == "" { Some(rt.vfs) } else { None }
  let profile = @heme_renderer.startup_profile_enabled()
  perf_trace("main.realm_create.start", "")
  let t_main0 = if profile { @heme_renderer.startup_profile_now_ms() } else { 0UL }
  let main_realm = match @heme_renderer.create_heme_renderer_realm() {
    Ok(r) => r
    Err(e) => {
      println("emoon: failed to create heme main realm: " + e)
      return 1
    }
  }
  perf_trace("main.realm_create.done", "")
  if profile {
    let dt = @heme_renderer.startup_profile_now_ms() - t_main0
    @heme_renderer.startup_profile_log("main.realm_create", "ms=" + dt.to_string())
  }
  println("emoon: main_backend backend=heme libnode=false v8_main_contexts=0")

  let next_doc_token : Ref[UInt64] = { val: 1UL }
  let current_doc_token : Ref[UInt64] = { val: 0UL }
  let current_load_window : Ref[Int] = { val: 0 }
  let next_req_id : Ref[UInt64] = { val: 1UL }
  let pending_invokes : Array[(Int, UInt64, UInt64, String, String)] = []
  let pending_replies : Array[String] = []
  let pending_notifications : Array[String] = []
  let main_next_timer_due : Ref[UInt64?] = { val: None }
  let pending_closes : Array[UInt64] = []
  let pending_menu_quits : Array[UInt64] = []
  let load_events : Ref[Int] = { val: 0 }
  let exit_code : Ref[Int?] = { val: None }

  let layouts = IpcLayouts::new(
    fn(id, document) {
      if rt.windows.get(id) is Some(win) && win.ipc_document_token() == document {
        ignore(sync_renderer_dom(rt, id))
      }
    },
    stage=fn(id, document) { ipc_stage_document(rt, id, document) },
    service=fn() {
      pump_ui(rt)
      ipc_pump(rt)
    },
  )

  active_host_main_transport.val = Some({
    current_document: fn() { current_doc_token.val },
    stage_invoke: fn(doc, channel, args) {
      if doc == 0UL || current_load_window.val <= 0 {
        return 0UL
      }
      let req = next_req_id.val
      next_req_id.val = req + 1UL
      pending_invokes.push((current_load_window.val, doc, req, channel, args))
      req
    },
    stage_live_invoke: fn(window, doc, channel, args) {
      if doc == 0UL || window <= 0 {
        return 0UL
      }
      let req = next_req_id.val
      next_req_id.val = req + 1UL
      pending_invokes.push((window, doc, req, channel, args))
      req
    },
    send_sync: fn(window, req_json) {
      match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
        Array([String(channel), String(args_json)]) =>
          match (main_realm.call_global_str)(
            "__emoonMainDeliverSendSync",
            [window.to_string(), channel, args_json],
          ) {
            Ok(Some(s)) => s
            _ => "undefined"
          }
        _ => "undefined"
      }
    },
    post_window_close: fn(id) {
      pending_closes.push(id)
      true
    },
    post_menu_quit: fn(id) {
      pending_menu_quits.push(id)
      1
    },
  })
  defer {
    active_host_main_transport.val = None
    (main_realm.dispose)()
  }

  perf_trace("main.host_register.start", "")
  let t_host0 = if profile { @heme_renderer.startup_profile_now_ms() } else { 0UL }
  ignore((main_realm.install_host_function)("__emoonMainWindowCall", fn(req_json) {
    layouts.flush()
    let parsed = try { @json.parse(req_json) } catch { _ => Json::null() }
    let (is_load, load_win_id) = match parsed {
      Array([String("loadFile" | "loadURL"), Number(n, ..), ..]) =>
        (true, n.to_int())
      _ => (false, 0)
    }
    let doc = if is_load {
      let d = next_doc_token.val
      next_doc_token.val = d + 1UL
      current_doc_token.val = d
      current_load_window.val = load_win_id
      d
    } else {
      0UL
    }
    let rc = dispatch_window(rt, req_json, testing=test_driver != "")
    let reply = if test_driver != "" {
      let r = last_test_reply.val
      last_test_reply.val = ""
      r
    } else {
      ""
    }
    if is_load {
      current_doc_token.val = 0UL
      current_load_window.val = 0
      load_events.val += 1
    }
    Json::object(
      Map([
        ("rc", Json::number(rc.to_double())),
        ("doc", Json::string(doc.to_string())),
        ("reply", Json::string(reply)),
      ]),
    ).stringify()
  }))

  install_heme_os_host_functions(main_realm, exit_code, false, vfs=vfs_mount)
  if test_driver != "" {
    ignore(@host_ffi.fd_set_nonblock(3))
    ignore((main_realm.install_host_function)("__emoonMainFdRead", fn(fd_str) {
      @host_ffi.fd_read_nonblock(parse_int_decimal(fd_str))
    }))
    ignore((main_realm.install_host_function)("__emoonMainFdWrite", fn(req_json) {
      match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
        Array([Number(fd_n, ..), String(text)]) =>
          if @host_ffi.fd_write_all(fd_n.to_int(), text) { "true" } else { "false" }
        _ => "false"
      }
    }))
    ignore((main_realm.install_host_function)("__emoonMainFdClose", fn(fd_str) {
      if @host_ffi.fd_close(parse_int_decimal(fd_str)) { "true" } else { "false" }
    }))
  }
  ignore((main_realm.install_host_function)("__emoonMainPushReply", fn(entry_json) {
    pending_replies.push(entry_json)
    ""
  }))
  ignore((main_realm.install_host_function)("__emoonMainPushNotify", fn(entry_json) {
    pending_notifications.push(entry_json)
    ""
  }))
  ignore((main_realm.install_host_function)("__emoonMainTimerWake", fn(due_str) {
    if due_str == "" {
      main_next_timer_due.val = None
    } else {
      main_next_timer_due.val = Some(parse_u64_decimal(due_str))
    }
    ""
  }))
  ignore((main_realm.install_host_function)("__emoonGetEsmTransformJs", fn(_unused) {
    @heme_renderer.esm_transform_js()
  }))
  ignore((main_realm.install_host_function)("__emoonGetNodeExtraBuiltinsJs", fn(_unused) {
    heme_main_node_builtins_extra_js()
  }))
  ignore((main_realm.install_host_function)("__emoonGetWsOwnerJs", fn(_unused) {
    heme_ws_owner_bundle_js()
  }))
  ignore((main_realm.install_host_function)("__emoonGetElectronNetNavJs", fn(_unused) {
    heme_electron_net_nav_js()
  }))
  perf_trace("main.host_register.done", "")
  if profile {
    let dt = @heme_renderer.startup_profile_now_ms() - t_host0
    @heme_renderer.startup_profile_log("main.host_register", "ms=" + dt.to_string())
  }

  perf_trace("main.bootstrap_eval.start", "")
  let t_boot0 = if profile { @heme_renderer.startup_profile_now_ms() } else { 0UL }
  match (main_realm.eval_script)(heme_main_bootstrap_js(), "<heme-main-bootstrap>") {
    Ok(_) => ()
    Err(e) => {
      println("emoon: heme main bootstrap error: " + e)
      return 1
    }
  }
  perf_trace("main.bootstrap_eval.done", "")
  if profile {
    let dt = @heme_renderer.startup_profile_now_ms() - t_boot0
    @heme_renderer.startup_profile_log("main.bootstrap_eval", "ms=" + dt.to_string())
  }

  perf_trace("main.electron_factory_eval.start", "")
  let t_fac0 = if profile { @heme_renderer.startup_profile_now_ms() } else { 0UL }
  let electron_factory_src = prepare_electron_factory_js(
    @electron_v2.electron_virtual_module_js(),
  )
  match (main_realm.eval_script)(electron_factory_src, "<electron-virtual-module>") {
    Ok(_) => ()
    Err(e) => {
      println("emoon: heme electron module error: " + e)
      return 1
    }
  }
  perf_trace("main.electron_factory_eval.done", "")
  if profile {
    let dt = @heme_renderer.startup_profile_now_ms() - t_fac0
    @heme_renderer.startup_profile_log("main.electron_factory_eval", "ms=" + dt.to_string())
  }

  let cfg_json = Json::object(
    Map([
      ("appDir", Json::string(effective_app_dir)),
      ("entry", Json::string(manifest.main_entry)),
      ("appName", Json::string(manifest.name)),
      ("appVersion", Json::string(manifest.version)),
      ("userDataDir", Json::string(user_data_dir)),
      ("resourcesPath", Json::string(resources_path)),
      ("execPath", Json::string(exec_path)),
      ("isPackaged", Json::boolean(packaged)),
      ("appArgs", Json::array(app_args.map(fn(a) { Json::string(a) }))),
      ("testDriver", Json::string(test_driver)),
    ]),
  ).stringify()

  perf_trace("main.entry_eval.start", manifest.main_entry)
  let t_entry0 = if profile { @heme_renderer.startup_profile_now_ms() } else { 0UL }
  let boot_call = "__emoonMainBoot(" + Json::string(cfg_json).stringify() + ")"
  match (main_realm.eval_script)(boot_call, manifest.main_entry) {
    Ok(_) => ()
    Err(e) => {
      @host_ffi.stderr_write("emoon: heme main entry error: " + e + "\n")
      return 1
    }
  }
  ignore((main_realm.drain_microtasks)())
  perf_trace("main.entry_eval.done", manifest.main_entry)
  if profile {
    let dt = @heme_renderer.startup_profile_now_ms() - t_entry0
    @heme_renderer.startup_profile_log("main.entry_eval", "ms=" + dt.to_string())
  }

  let mut last_gc_loads = 0
  while exit_code.val is None {
    let mut did_work = false

    if test_driver != "" &&
      (main_realm.call_global_str)("__emoonMainPollFds", []) == Ok(Some("true")) {
      did_work = true
      ignore((main_realm.drain_microtasks)())
    }

    let main_timer_due = match main_next_timer_due.val {
      Some(due) => due == 0UL || @host_ffi.now_ms() >= due
      None => false
    }
    if main_timer_due &&
      (main_realm.call_global_str)("__emoonMainRunTimers", []) == Ok(Some("true")) {
      did_work = true
      ignore((main_realm.drain_microtasks)())
    }

    if !pending_invokes.is_empty() {
      did_work = true
      let batch = pending_invokes.copy()
      pending_invokes.clear()
      for item in batch {
        let (win_id, doc, req_id, channel, args) = item
        ignore((main_realm.call_global_str)(
          "__emoonMainDeliverInvoke",
          [win_id.to_string(), doc.to_string(), req_id.to_string(), channel, args],
        ))
      }
      ignore((main_realm.drain_microtasks)())
    }

    if !pending_closes.is_empty() {
      did_work = true
      let closes = pending_closes.copy()
      pending_closes.clear()
      for wid in closes {
        ignore((main_realm.call_global_str)("__emoonCloseWindow", [wid.to_string()]))
      }
      ignore((main_realm.drain_microtasks)())
    }

    if !pending_menu_quits.is_empty() {
      did_work = true
      let quits = pending_menu_quits.copy()
      pending_menu_quits.clear()
      for wid in quits {
        ignore((main_realm.call_global_str)("__emoonMenuQuit", [wid.to_string()]))
      }
      ignore((main_realm.drain_microtasks)())
    }

    if !pending_replies.is_empty() {
      did_work = true
      let replies_batch = pending_replies.copy()
      pending_replies.clear()
      for raw_item in replies_batch {
        match (try { @json.parse(raw_item) } catch { _ => Json::null() }) {
          Array([Number(win_n, ..), String(doc_s), String(req_s), ok_j, String(payload)]) => {
            let win_i = win_n.to_int()
            let doc_u = parse_u64_decimal(doc_s)
            let req_u = parse_u64_decimal(req_s)
            let success = ok_j is True
            let reply : @host_ffi.InvokeReply = {
              window: win_i,
              document: doc_u,
              request: req_u,
              success,
              bytes: @utf8.encode(payload),
            }
            layouts.deliver(win_i, doc_u, fn() { ipc_handle_reply(rt, reply) })
          }
          _ => ()
        }
      }
    }

    if !pending_notifications.is_empty() {
      did_work = true
      let notify_batch = pending_notifications.copy()
      pending_notifications.clear()
      for raw_item in notify_batch {
        match (try { @json.parse(raw_item) } catch { _ => Json::null() }) {
          Array([Number(win_n, ..), String(doc_s), Number(send_n, ..), String(channel), String(args)]) => {
            let win_i = win_n.to_int()
            let doc_u = parse_u64_decimal(doc_s)
            let notif : @host_ffi.IpcNotification = {
              window: win_i,
              document: doc_u,
              send_id: send_n.to_int().to_uint64(),
              channel,
              args,
            }
            layouts.deliver(win_i, doc_u, fn() { ipc_handle_notification(rt, notif) })
          }
          _ => ()
        }
      }
    }

    if pending_invokes.is_empty() &&
      pending_replies.is_empty() &&
      pending_notifications.is_empty() {
      layouts.pump()
    }

    if load_events.val - last_gc_loads >= 16 {
      last_gc_loads = load_events.val
      (main_realm.collect_garbage)()
    }

    if exit_code.val is Some(_) {
      break
    }
    if rt.window_count() == 0 &&
      pending_invokes.is_empty() &&
      pending_replies.is_empty() &&
      pending_notifications.is_empty() {
      let has_work = (main_realm.call_global_str)("__emoonMainHasWork", [])
      if has_work != Ok(Some("true")) {
        break
      }
    }
    if !did_work &&
      pending_invokes.is_empty() &&
      pending_replies.is_empty() &&
      pending_notifications.is_empty() {
      let sleep_dur = match main_next_timer_due.val {
        Some(due) => {
          let now = @host_ffi.now_ms()
          if due <= now {
            0
          } else if due - now < 16UL {
            (due - now).to_int()
          } else {
            16
          }
        }
        None => 16
      }
      if sleep_dur > 0 {
        @host_ffi.sleep_ms(sleep_dur)
      }
    }
  }

  layouts.flush()
  exit_code.val.unwrap_or(0)
}
