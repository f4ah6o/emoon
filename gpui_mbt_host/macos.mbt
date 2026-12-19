///|
priv struct NativeWindow {
  title : String
  width : Double
  height : Double
  mut handle : @gpui_platform.WindowId?
  mut last_list : @display_list.DisplayList?
}

///|
pub struct MacosPresenter {
  priv host : @gpui_macos.Host
  priv windows : Map[UInt64, NativeWindow]
  priv browser_ids : Map[Int64, UInt64]
  priv background : Bool
}

///|
fn[A] checked(result : Result[A, @diagnostics.FrameworkError]) -> Result[A, String] {
  match result {
    Ok(value) => Ok(value)
    Err(error) => Err("gpui-mbt " + error.operation() + ": " + error.code().label())
  }
}

///|
pub fn MacosPresenter::start(background~ : Bool) -> Result[MacosPresenter, String] {
  let host = match checked(if background {
    @gpui_macos.Host::start_background()
  } else {
    @gpui_macos.Host::start()
  }) {
    Ok(host) => host
    Err(e) => return Err(e + " (macOS Apple Silicon with GPUI_MACOS_LIBRARY sidecar required)")
  }
  Ok({ host, windows: Map([]), browser_ids: Map([]), background })
}

///|
pub fn MacosPresenter::stop(self : MacosPresenter) -> Result[Unit, String] {
  self.windows.clear()
  self.browser_ids.clear()
  checked(self.host.stop())
}

///|
fn MacosPresenter::open(
  self : MacosPresenter,
  id : UInt64,
  title : String,
  width : Double,
  height : Double,
  visible : Bool,
) -> Result[Unit, String] {
  self.windows.set(id, { title, width, height, handle: None, last_list: None })
  match self.visibility(id, visible) {
    Ok(_) => Ok(())
    Err(e) => {
      ignore(self.close(id))
      Err(e)
    }
  }
}

///|
fn MacosPresenter::visibility(self : MacosPresenter, id : UInt64, visible : Bool) -> Result[Unit, String] {
  guard self.windows.get(id) is Some(window) else { return Err("gpui-mbt: unknown BrowserWindow") }
  match (visible, window.handle) {
    (false, Some(handle)) => {
      match checked(self.host.destroy_window(handle)) {
        Err(e) => Err(e)
        Ok(_) => {
          self.browser_ids.remove(handle.value())
          window.handle = None
          Ok(())
        }
      }
    }
    (true, None) => {
      let handle = match checked(self.host.create_window(window.title, window.width, window.height)) {
        Ok(handle) => handle
        Err(e) => return Err(e)
      }
      if self.background {
        match checked(self.host.show_window_unfocused(handle)) {
          Err(e) => {
            ignore(self.host.destroy_window(handle))
            return Err(e)
          }
          Ok(_) => ()
        }
      }
      window.handle = Some(handle)
      self.browser_ids.set(handle.value(), id)
      match window.last_list {
        Some(list) => match self.render(id, list) {
          Ok(_) => Ok(())
          Err(e) => {
            // Do not leave a visible native window when showing it failed.
            ignore(self.visibility(id, false))
            Err(e)
          }
        }
        None => Ok(())
      }
    }
    _ => Ok(())
  }
}

///|
fn MacosPresenter::close(self : MacosPresenter, id : UInt64) -> Result[Unit, String] {
  if self.windows.get(id) is None { return Ok(()) }
  let result = self.visibility(id, false)
  self.windows.remove(id)
  result
}

///|
fn MacosPresenter::render(
  self : MacosPresenter,
  id : UInt64,
  list : @display_list.DisplayList,
) -> Result[Unit, String] {
  guard self.windows.get(id) is Some(window) else { return Err("gpui-mbt: unknown BrowserWindow") }
  window.last_list = Some(list)
  guard window.handle is Some(handle) else { return Ok(()) }
  let (_, _, scale) = match checked(self.host.window_metrics(handle)) {
    Ok(metrics) => metrics
    Err(e) => return Err(e)
  }
  let frame = match convert_scene(list, window.width, window.height, scale) {
    Ok(frame) => frame
    Err(e) => return Err(e)
  }
  let uploaded : Array[UInt64] = []
  defer (for id in uploaded {
    ignore(self.host.release_image(id))
  })
  for image in frame.images {
    match
      checked(
        self.host.upload_image(
          image.id,
          0,
          image.width,
          image.height,
          image.rgba,
        ),
      ) {
      Err(e) => return Err(e)
      Ok(_) => uploaded.push(image.id)
    }
  }
  // Metal presentation is synchronous. Releasing staging after the completed
  // frame bounds retained resources even when the renderer navigates.
  checked(self.host.present(handle, frame.snapshot))
}

///|
fn key_code(key : @primitives.Key, modifiers : @primitives.Modifiers) -> Int? {
  if modifiers.control() || modifiers.meta() { return None }
  match key {
    @primitives.Enter => Some(0xff0d)
    @primitives.Escape => Some(0xff1b)
    @primitives.Tab => Some(0xff09)
    @primitives.Backspace => Some(0xff08)
    @primitives.Delete => Some(0xffff)
    @primitives.Space => Some(32)
    @primitives.Home => Some(0xff50)
    @primitives.End => Some(0xff57)
    @primitives.ArrowLeft => Some(0xff51)
    @primitives.ArrowUp => Some(0xff52)
    @primitives.ArrowRight => Some(0xff53)
    @primitives.ArrowDown => Some(0xff54)
    @primitives.Character(text) => {
      if text.length() != 1 { return None }
      let code = text[0].to_int()
      // The upstream adapter sends charactersIgnoringModifiers.
      if code < 32 || code > 126 { return None }
      if modifiers.shift() && code >= 97 && code <= 122 {
        Some(code - 32)
      } else {
        Some(code)
      }
    }
    _ => None
  }
}

///|
fn MacosPresenter::poll(self : MacosPresenter) -> Result[@electron_v2.NativeUiEvent?, String] {
  // Bound clearing of incidental frame, focus and resize notifications.
  for _i = 0; _i < 32; _i = _i + 1 {
    let event = match checked(self.host.next_event(timeout_ms=0)) {
      Ok(Some(event)) => event
      Ok(None) => return Ok(None)
      Err(e) => return Err(e)
    }
    guard self.browser_ids.get(event.window.value()) is Some(id) else { continue }
    match event.kind {
      @gpui_platform.CloseRequested =>
        return Ok(Some({ window_id: id, kind: 4, x: 0.0, y: 0.0, button: 0 }))
      @gpui_platform.Input(@primitives.PointerButtonPressed(position~, button=@primitives.Primary, ..)) =>
        return Ok(Some({ window_id: id, kind: 1, x: position.x(), y: position.y(), button: 1 }))
      @gpui_platform.Input(@primitives.KeyPressed(key~, modifiers~, ..)) =>
        if key_code(key, modifiers) is Some(code) {
          return Ok(Some({ window_id: id, kind: 3, x: 0.0, y: 0.0, button: code }))
        }
      _ => ()
    }
  }
  Ok(None)
}

///|
pub fn MacosPresenter::presenter(self : MacosPresenter) -> @electron_v2.WindowPresenter {
  {
    name: "gpui-mbt-appkit-metal",
    open: (id, title, width, height, visible) => self.open(id, title, width, height, visible),
    visibility: (id, visible) => self.visibility(id, visible),
    render: (id, list) => self.render(id, list),
    close: id => self.close(id),
    poll: () => self.poll(),
    stop: () => self.stop(),
  }
}

///|
/// Exercise window-scoped synthetic input and read back the native Metal frame,
/// using a separately built test-hooks sidecar. No global events are posted.
pub fn MacosPresenter::smoke_readback(
  self : MacosPresenter,
  id : UInt64,
  width : Int,
  height : Int,
  check_background : Bool,
) -> Result[FixedArray[Byte], String] {
  guard self.background && self.windows.get(id) is Some({ handle: Some(handle), .. }) else {
    return Err("gpui-mbt: native smoke window missing")
  }
  let (pixel_w, pixel_h, _) = match checked(self.host.frame_metrics(handle)) {
    Ok(metrics) => metrics
    Err(e) => return Err(e)
  }
  if pixel_w <= 0 || pixel_h <= 0 || pixel_w > 8192 || pixel_h > 8192 ||
    width < 1 || height < 1 || width > 8192 || height > 8192 {
    return Err("gpui-mbt: invalid framebuffer size")
  }
  let frame : FixedArray[Byte] = FixedArray::make(pixel_w * pixel_h * 4, b'\x00')
  match checked(self.host.copy_frame(handle, frame)) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let output : FixedArray[Byte] = FixedArray::make(width * height * 4, b'\x00')
  for y = 0; y < height; y = y + 1 {
    for x = 0; x < width; x = x + 1 {
      let source = (y * pixel_h / height * pixel_w + x * pixel_w / width) * 4
      let target = (y * width + x) * 4
      for channel = 0; channel < 4; channel = channel + 1 {
        output[target + channel] = frame[source + channel]
      }
    }
  }
  if check_background {
    let sample = (height * 4 / 5 * width + width * 3 / 4) * 4
    if output[sample] != b'\x0d' || output[sample + 1] != b'\x11' ||
      output[sample + 2] != b'\x17' || output[sample + 3] != b'\xff' {
      return Err("gpui-mbt: native background pixel mismatch")
    }
  }
  let point = @primitives.Point::new(30.0, 30.0).unwrap()
  match checked(self.host.post_test_click(handle, point)) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match checked(self.host.post_test_key(handle, @primitives.Enter, @primitives.Modifiers::none())) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match checked(self.host.request_close(handle)) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let mut click = false
  let mut key = false
  let mut closed = false
  for _i = 0; _i < 64; _i = _i + 1 {
    match self.poll() {
      Ok(Some(event)) if event.window_id == id => {
        match event.kind {
          1 => click = true
          3 => key = event.button == 0xff0d
          4 => closed = true
          _ => ()
        }
      }
      Ok(_) => ()
      Err(e) => return Err(e)
    }
    if click && key && closed {
      println("emoon: gpui-mbt native Metal frame, pointer, key and close PASS")
      return Ok(output)
    }
  }
  Err("gpui-mbt: expected window-scoped pointer, key and close events")
}
