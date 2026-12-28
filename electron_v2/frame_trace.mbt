///|
/// Opt-in, window-local diagnostics for desktop comparisons. DOM snapshots alone
/// miss native redraws (especially wheel and resize). Prepare the same tree that
/// GPUI will receive, but publish it only after a successful submission.
priv struct FrameTrace {
  keys : Map[String, Bool]
  suffixes : Array[String]
  mut layout_count : Int32
  mut boxes : Json
  mut pending : Bool
  mut serial : Int32
  mut wheels : Int32
  mut last_wheel : Json
  mut clicks : Int32
  mut last_click : Json
}

///|
fn FrameTrace::from_env() -> FrameTrace? {
  match @env.get_env_var("EMOON_TEST_FRAMES") {
    None => None
    Some(config) => FrameTrace::parse(config)
  }
}

///|
/// The allowlist keeps unrelated IDs and document text out of the event pipe.
/// A caller must explicitly request text for an individual probe.
fn FrameTrace::parse(config : String) -> FrameTrace? {
  let json = @json.parse(config) catch { _ => return None }
  guard json is Array(items) else { return None }
  let keys : Map[String, Bool] = Map([])
  let suffixes = []
  for item in items {
    guard item is { "id": String(id), "text": flag, .. } else { return None }
    let text = match flag {
      True => true
      False => false
      _ => return None
    }
    if id.is_empty() {
      return None
    }
    if id.has_prefix("@class:") && !keys.contains(id) {
      let suffix = id[7:].to_owned()
      if suffix.is_empty() {
        return None
      }
      suffixes.push(suffix)
    }
    keys[id] = text || keys.get(id) == Some(true)
  }
  Some({
    keys,
    suffixes,
    layout_count: -1,
    boxes: Json::array([]),
    pending: false,
    serial: 0,
    wheels: 0,
    last_wheel: Json::null(),
    clicks: 0,
    last_click: Json::null(),
  })
}

///|
fn FrameTrace::prepare(
  self : FrameTrace,
  layout : @display_list.LiveDomLayout,
) -> Unit {
  if !layout.dirty && self.layout_count == layout.layout_pass_count() {
    return
  }
  self.boxes = layout.prepare_frame_probes(self.keys, self.suffixes)
  self.layout_count = layout.layout_pass_count()
  self.pending = true
}

///|
fn FrameTrace::wheel(
  self : FrameTrace,
  x : Double,
  y : Double,
  dx : Double,
  dy : Double,
) -> Unit {
  self.wheels += 1
  self.last_wheel = Json::array([
    Json::number(x),
    Json::number(y),
    Json::number(dx),
    Json::number(dy),
  ])
  // A clamped step still needs an acknowledgement even if layout is clean.
  self.pending = true
}

///|
fn FrameTrace::click(self : FrameTrace, x : Double, y : Double) -> Unit {
  self.clicks += 1
  self.last_click = Json::array([Json::number(x), Json::number(y)])
  // Also acknowledge an input which intentionally left the DOM unchanged.
  self.pending = true
}

///|
/// Record after dispatch, never at dequeue time. Otherwise a queued key or
/// pointer move can publish a frame that predates the click handler.
pub fn ManagedWindow::record_click(self : ManagedWindow, x : Double, y : Double) -> Unit {
  if self.frame_trace is Some(trace) { trace.click(x, y) }
}

///|
fn FrameTrace::submitted(
  self : FrameTrace,
  window_id : UInt64,
  layout : @display_list.LiveDomLayout,
) -> String? {
  guard self.pending else { return None }
  self.serial += 1
  self.pending = false
  let frame = Json::object({
    "version": 1,
    "scrollMetrics": true,
    "window": Json::string(window_id.to_string()),
    "serial": Json::number(self.serial.to_double()),
    "viewport": Json::array([
      Json::number(layout.viewport_w),
      Json::number(layout.viewport_h),
    ]),
    "scroll": Json::array([
      Json::number(layout.scroll_x),
      Json::number(layout.scroll_y),
    ]),
    "wheels": Json::number(self.wheels.to_double()),
    "lastWheel": self.last_wheel,
    "clicks": Json::number(self.clicks.to_double()),
    "lastClick": self.last_click,
    "boxes": self.boxes,
  })
  Some("emoon: frame " + frame.stringify())
}
