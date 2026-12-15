///|
/// Renderer P0 DOM / IME / Scroll / Storage state owned per BrowserWindow.
/// Ensures Japanese IME composition (conversion confirmation via Enter) never
/// triggers premature message submission (Spec Section 6 A03).
pub struct DomImeState {
  mut composing : Bool
  mut preedit : String
  mut committed_text : String
  mut scroll_x : Double
  mut scroll_y : Double
  storage_by_origin : Map[String, Map[String, String]]
}

///|
pub fn DomImeState::new() -> DomImeState {
  {
    composing: false,
    preedit: "",
    committed_text: "",
    scroll_x: 0.0,
    scroll_y: 0.0,
    storage_by_origin: {},
  }
}

///|
pub fn DomImeState::composition_start(self : DomImeState) -> Unit {
  self.composing = true
  self.preedit = ""
}

///|
pub fn DomImeState::composition_update(
  self : DomImeState,
  preedit : String,
) -> Unit {
  self.composing = true
  self.preedit = preedit
}

///|
pub fn DomImeState::composition_end(
  self : DomImeState,
  committed : String,
) -> Unit {
  self.composing = false
  self.preedit = ""
  self.committed_text = self.committed_text + committed
}

///|
pub fn DomImeState::insert_newline(self : DomImeState) -> Unit {
  self.committed_text = self.committed_text + "\n"
}

///|
/// Determine whether pressing Enter should submit the current prompt.
/// Returns `false` if IME composition is active (conversion confirmation)
/// or if Shift is held (multiline newline input).
pub fn DomImeState::should_submit_on_enter(
  self : DomImeState,
  shift_key : Bool,
) -> Bool {
  !self.composing && !shift_key
}

///|
pub fn DomImeState::is_composing(self : DomImeState) -> Bool {
  self.composing
}

///|
pub fn DomImeState::text(self : DomImeState) -> String {
  self.committed_text
}

///|
pub fn DomImeState::scroll_to(
  self : DomImeState,
  x : Double,
  y : Double,
) -> Unit {
  self.scroll_x = if x < 0.0 { 0.0 } else { x }
  self.scroll_y = if y < 0.0 { 0.0 } else { y }
}

///|
/// Origin-scoped localStorage write (prevents cross-origin storage leakage, A06).
pub fn DomImeState::storage_set(
  self : DomImeState,
  origin : String,
  key : String,
  value : String,
) -> Unit {
  match self.storage_by_origin.get(origin) {
    Some(tbl) => tbl.set(key, value)
    None => {
      let tbl : Map[String, String] = Map([])
      tbl.set(key, value)
      self.storage_by_origin.set(origin, tbl)
    }
  }
}

///|
/// Origin-scoped localStorage read.
pub fn DomImeState::storage_get(
  self : DomImeState,
  origin : String,
  key : String,
) -> String? {
  match self.storage_by_origin.get(origin) {
    Some(tbl) => tbl.get(key)
    None => None
  }
}
