use super::{NativeEvent, WindowBackend};
use crate::{EmoonDrawCmd, EmoonImeState};

// Objective-C entry points reject non-main-thread callers. Input is queued
// and returned by the owner's nonblocking poll rather than re-entering Rust.
extern "C" {
    fn emoon_appkit_init() -> i32;
    fn emoon_appkit_is_main_thread() -> i32;
    fn emoon_appkit_shutdown();
    fn emoon_appkit_create(id: u64, title: *const u8, len: usize, w: f64, h: f64);
    fn emoon_appkit_destroy(id: u64);
    fn emoon_appkit_title(id: u64, title: *const u8, len: usize);
    fn emoon_appkit_visible(id: u64, visible: i32);
    fn emoon_appkit_present(id: u64, rgba: *const u8, width: usize, height: usize);
    fn emoon_appkit_poll(event: *mut NativeEvent) -> i32;
}

pub struct AppKitBackend;
impl AppKitBackend {
    pub fn new() -> Option<Self> {
        (unsafe { emoon_appkit_init() } != 0).then_some(Self)
    }
}

impl Drop for AppKitBackend {
    fn drop(&mut self) {
        unsafe { emoon_appkit_shutdown() }
    }
}

impl WindowBackend for AppKitBackend {
    fn can_shutdown(&self) -> bool {
        unsafe { emoon_appkit_is_main_thread() != 0 }
    }
    fn backend_name(&self) -> &'static str { "appkit-rgba8" }
    fn on_window_created(&self, id: u64, title: &str, w: f64, h: f64) {
        unsafe { emoon_appkit_create(id, title.as_ptr(), title.len(), w, h) }
    }
    fn on_window_destroyed(&self, id: u64) { unsafe { emoon_appkit_destroy(id) } }
    fn on_title_changed(&self, id: u64, title: &str) {
        unsafe { emoon_appkit_title(id, title.as_ptr(), title.len()) }
    }
    fn on_display_list_submitted(&self, _: u64, _: &[EmoonDrawCmd], _: &[u8]) {}
    fn on_ime_updated(&self, _: u64, _: EmoonImeState) {}
    fn on_wakeup(&self) {}
    fn set_visible(&self, id: u64, visible: bool) {
        unsafe { emoon_appkit_visible(id, i32::from(visible)) }
    }
    fn present_rgba(&self, id: u64, rgba: &[u8], width: usize, height: usize) {
        if width.checked_mul(height).and_then(|n| n.checked_mul(4)) == Some(rgba.len()) {
            unsafe { emoon_appkit_present(id, rgba.as_ptr(), width, height) }
        }
    }
    fn poll_event(&self) -> Option<NativeEvent> {
        let mut event = NativeEvent::default();
        (unsafe { emoon_appkit_poll(&mut event) } != 0).then_some(event)
    }
}
