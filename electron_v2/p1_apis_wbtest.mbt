///|
test "DesktopP1Services handles A04 dialog allow/deny, safe shell.openExternal, Menu, and powerMonitor" {
  let svc = DesktopP1Services::new()
  let req : MessageBoxRequest = {
    title: "Permission",
    message: "Allow writing verification file?",
    buttons: ["Allow", "Deny"],
  }
  // Without handler, explicitly fails with diagnostic
  assert_true(svc.show_message_box(req) is Err(_))

  // Attach handler returning Allow (index 0)
  svc.set_message_box_handler(fn(_r) { { response: 0, cancelled: false } })
  assert_eq(
    svc.show_message_box(req),
    Ok({ response: 0, cancelled: false }),
  )

  // shell.openExternal blocks dangerous schemes even with handler attached
  let opened : Array[String] = []
  svc.set_open_external_handler(fn(u) {
    opened.push(u)
    Ok(())
  })
  assert_true(svc.open_external("javascript:alert(1)") is Err(_))
  assert_true(svc.open_external("file:///etc/passwd") is Err(_))
  assert_true(svc.open_external("https://github.com/f4ah6o/emoon") is Ok(_))
  assert_eq(opened.length(), 1)

  // Menu & powerMonitor
  svc.set_application_menu([
    { id: "quit", label: "Quit", accelerator: "CmdOrCtrl+Q", enabled: true },
  ])
  assert_eq(svc.menu_count(), 1)
  svc.emit_power_event(PowerEvent::Suspend)
  svc.emit_power_event(PowerEvent::Resume)
  assert_eq(svc.power_event_count(), 2)
}
