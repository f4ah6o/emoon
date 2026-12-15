use std::collections::HashMap;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::slice;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Mutex, OnceLock};

#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct EmoonDrawCmd {
    pub op: i32,
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
    pub rgba: u32,
    pub radius: f32,
    pub border_width: f32,
}

#[repr(C)]
#[derive(Clone, Copy, Debug, Default)]
pub struct EmoonImeState {
    pub composing: i32,
    pub cursor_x: f32,
    pub cursor_y: f32,
    pub cursor_h: f32,
}

struct WindowRecord {
    title: String,
    width: f64,
    height: f64,
    last_draw_count: usize,
    ime: EmoonImeState,
}

struct GpuiState {
    windows: HashMap<u64, WindowRecord>,
    clipboard: Vec<u8>,
}

static INITIALIZED: AtomicBool = AtomicBool::new(false);
static NEXT_WIN_ID: AtomicU64 = AtomicU64::new(1);
static WAKEUP_COUNT: AtomicU64 = AtomicU64::new(0);
static STATE: OnceLock<Mutex<GpuiState>> = OnceLock::new();

fn state() -> &'static Mutex<GpuiState> {
    STATE.get_or_init(|| {
        Mutex::new(GpuiState {
            windows: HashMap::new(),
            clipboard: Vec::new(),
        })
    })
}

fn guard_i32<F: FnOnce() -> i32>(f: F) -> i32 {
    catch_unwind(AssertUnwindSafe(f)).unwrap_or(-1)
}

#[no_mangle]
pub extern "C" fn emoon_gpui_init() -> i32 {
    guard_i32(|| {
        INITIALIZED.store(true, Ordering::SeqCst);
        let _ = state();
        0
    })
}

#[no_mangle]
pub extern "C" fn emoon_gpui_shutdown() -> i32 {
    guard_i32(|| {
        if let Ok(mut s) = state().lock() {
            s.windows.clear();
        }
        INITIALIZED.store(false, Ordering::SeqCst);
        0
    })
}

#[no_mangle]
pub extern "C" fn emoon_gpui_window_create(
    title_ptr: *const u8,
    title_len: usize,
    width: f64,
    height: f64,
) -> u64 {
    catch_unwind(AssertUnwindSafe(|| {
        if !INITIALIZED.load(Ordering::SeqCst) {
            return 0;
        }
        let title = if !title_ptr.is_null() && title_len > 0 {
            let bytes = unsafe { slice::from_raw_parts(title_ptr, title_len) };
            String::from_utf8_lossy(bytes).into_owned()
        } else {
            String::from("emoon")
        };
        let id = NEXT_WIN_ID.fetch_add(1, Ordering::SeqCst);
        if let Ok(mut s) = state().lock() {
            s.windows.insert(
                id,
                WindowRecord {
                    title,
                    width,
                    height,
                    last_draw_count: 0,
                    ime: EmoonImeState::default(),
                },
            );
            id
        } else {
            0
        }
    }))
    .unwrap_or(0)
}

#[no_mangle]
pub extern "C" fn emoon_gpui_window_destroy(win: u64) -> i32 {
    guard_i32(|| {
        if let Ok(mut s) = state().lock() {
            if s.windows.remove(&win).is_some() {
                0
            } else {
                1
            }
        } else {
            -1
        }
    })
}

#[no_mangle]
pub extern "C" fn emoon_gpui_window_set_title(
    win: u64,
    title_ptr: *const u8,
    title_len: usize,
) -> i32 {
    guard_i32(|| {
        let title = if !title_ptr.is_null() && title_len > 0 {
            let bytes = unsafe { slice::from_raw_parts(title_ptr, title_len) };
            String::from_utf8_lossy(bytes).into_owned()
        } else {
            String::new()
        };
        if let Ok(mut s) = state().lock() {
            if let Some(rec) = s.windows.get_mut(&win) {
                rec.title = title;
                0
            } else {
                1
            }
        } else {
            -1
        }
    })
}

#[no_mangle]
pub extern "C" fn emoon_gpui_window_submit_display_list(
    win: u64,
    cmds: *const EmoonDrawCmd,
    count: usize,
) -> i32 {
    guard_i32(|| {
        if count > 0 && cmds.is_null() {
            return -2;
        }
        if let Ok(mut s) = state().lock() {
            if let Some(rec) = s.windows.get_mut(&win) {
                rec.last_draw_count = count;
                let _ = (rec.width, rec.height, &rec.title);
                0
            } else {
                1
            }
        } else {
            -1
        }
    })
}

#[no_mangle]
pub extern "C" fn emoon_gpui_window_set_ime_state(
    win: u64,
    ime_ptr: *const EmoonImeState,
) -> i32 {
    guard_i32(|| {
        if ime_ptr.is_null() {
            return -2;
        }
        let ime = unsafe { *ime_ptr };
        if let Ok(mut s) = state().lock() {
            if let Some(rec) = s.windows.get_mut(&win) {
                rec.ime = ime;
                let _ = rec.ime.composing;
                0
            } else {
                1
            }
        } else {
            -1
        }
    })
}

#[no_mangle]
pub extern "C" fn emoon_gpui_wakeup() -> i32 {
    WAKEUP_COUNT.fetch_add(1, Ordering::SeqCst);
    0
}

#[no_mangle]
pub extern "C" fn emoon_gpui_wakeup_count() -> u64 {
    WAKEUP_COUNT.load(Ordering::SeqCst)
}

#[no_mangle]
pub extern "C" fn emoon_gpui_clipboard_write(ptr: *const u8, len: usize) -> i32 {
    guard_i32(|| {
        if len > 0 && ptr.is_null() {
            return -2;
        }
        let data = if len > 0 {
            unsafe { slice::from_raw_parts(ptr, len) }.to_vec()
        } else {
            Vec::new()
        };
        if let Ok(mut s) = state().lock() {
            s.clipboard = data;
            0
        } else {
            -1
        }
    })
}

#[no_mangle]
pub extern "C" fn emoon_gpui_native_theme_is_dark() -> i32 {
    guard_i32(|| 1)
}
