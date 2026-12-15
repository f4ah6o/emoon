use crate::{EmoonDrawCmd, EmoonImeState};

/// Backend abstraction separating the headless RGBA8 rasterizer (used in CI &
/// automated `vlmkit` visual regression tests) from the real native OS GPU
/// windowing backend (`zed-industries/gpui` owning the OS main thread).
pub trait WindowBackend: Send + Sync {
    fn backend_name(&self) -> &'static str;
    fn on_window_created(&self, window_id: u64, title: &str, width: f64, height: f64);
    fn on_window_destroyed(&self, window_id: u64);
    fn on_title_changed(&self, window_id: u64, title: &str);
    fn on_display_list_submitted(&self, window_id: u64, cmds: &[EmoonDrawCmd], text_pool: &[u8]);
    fn on_ime_updated(&self, window_id: u64, ime: EmoonImeState);
    fn on_wakeup(&self);
}

/// Default headless backend requiring zero OS display/GPU drivers.
#[cfg(not(feature = "real-gpui"))]
pub struct HeadlessRasterBackend;

#[cfg(not(feature = "real-gpui"))]
impl WindowBackend for HeadlessRasterBackend {
    fn backend_name(&self) -> &'static str {
        "headless-rgba8"
    }
    fn on_window_created(&self, _window_id: u64, _title: &str, _width: f64, _height: f64) {}
    fn on_window_destroyed(&self, _window_id: u64) {}
    fn on_title_changed(&self, _window_id: u64, _title: &str) {}
    fn on_display_list_submitted(&self, _window_id: u64, _cmds: &[EmoonDrawCmd], _text_pool: &[u8]) {}
    fn on_ime_updated(&self, _window_id: u64, _ime: EmoonImeState) {}
    fn on_wakeup(&self) {}
}

#[cfg(feature = "real-gpui")]
pub struct RealGpuiBackend;

#[cfg(feature = "real-gpui")]
impl WindowBackend for RealGpuiBackend {
    fn backend_name(&self) -> &'static str {
        "zed-gpui"
    }
    fn on_window_created(&self, _window_id: u64, _title: &str, _width: f64, _height: f64) {}
    fn on_window_destroyed(&self, _window_id: u64) {}
    fn on_title_changed(&self, _window_id: u64, _title: &str) {}
    fn on_display_list_submitted(&self, _window_id: u64, _cmds: &[EmoonDrawCmd], _text_pool: &[u8]) {}
    fn on_ime_updated(&self, _window_id: u64, _ime: EmoonImeState) {}
    fn on_wakeup(&self) {}
}

pub fn default_backend() -> Box<dyn WindowBackend> {
    #[cfg(feature = "real-gpui")]
    {
        Box::new(RealGpuiBackend)
    }
    #[cfg(not(feature = "real-gpui"))]
    {
        Box::new(HeadlessRasterBackend)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn headless_backend_implements_window_backend() {
        let backend = default_backend();
        assert_eq!(backend.backend_name(), "headless-rgba8");
        backend.on_window_created(1, "emoon", 1280.0, 800.0);
        backend.on_title_changed(1, "emoon-updated");
        backend.on_ime_updated(1, EmoonImeState::default());
        backend.on_wakeup();
        backend.on_window_destroyed(1);
    }
}
