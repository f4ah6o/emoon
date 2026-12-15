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
    pub text_offset: u32,
    pub text_len: u32,
    pub font_size: f32,
    pub image_id: u32,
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
    cmds: Vec<EmoonDrawCmd>,
    text_pool: Vec<u8>,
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
                    cmds: Vec::new(),
                    text_pool: Vec::new(),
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
    text_pool_ptr: *const u8,
    text_pool_len: usize,
) -> i32 {
    guard_i32(|| {
        if count > 0 && cmds.is_null() {
            return -2;
        }
        if text_pool_len > 0 && text_pool_ptr.is_null() {
            return -2;
        }
        let cmd_vec = if count > 0 {
            unsafe { slice::from_raw_parts(cmds, count) }.to_vec()
        } else {
            Vec::new()
        };
        let pool_vec = if text_pool_len > 0 {
            unsafe { slice::from_raw_parts(text_pool_ptr, text_pool_len) }.to_vec()
        } else {
            Vec::new()
        };
        if let Ok(mut s) = state().lock() {
            if let Some(rec) = s.windows.get_mut(&win) {
                rec.cmds = cmd_vec;
                rec.text_pool = pool_vec;
                let _ = &rec.title;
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
pub extern "C" fn emoon_gpui_window_capture_rgba(
    win: u64,
    out_rgba: *mut u8,
    out_len: usize,
) -> i32 {
    guard_i32(|| {
        if out_rgba.is_null() {
            return -2;
        }
        let s = match state().lock() {
            Ok(g) => g,
            Err(_) => return -1,
        };
        let rec = match s.windows.get(&win) {
            Some(r) => r,
            None => return -3,
        };
        let w = (rec.width.max(1.0)) as usize;
        let h = (rec.height.max(1.0)) as usize;
        let needed = w.saturating_mul(h).saturating_mul(4);
        if out_len < needed {
            return -4;
        }
        let buf = unsafe { slice::from_raw_parts_mut(out_rgba, needed) };
        buf.fill(0);

        // Clip stack for scroll containers (EMOON_DRAW_PUSH_CLIP / POP_CLIP).
        let mut clips: Vec<(i32, i32, i32, i32)> = vec![(0, 0, w as i32, h as i32)];

        for cmd in &rec.cmds {
            match cmd.op {
                3 => {
                    // PUSH_CLIP
                    let cur = *clips.last().unwrap();
                    let nx0 = cur.0.max(cmd.x as i32);
                    let ny0 = cur.1.max(cmd.y as i32);
                    let nx1 = cur.2.min((cmd.x + cmd.w) as i32);
                    let ny1 = cur.3.min((cmd.y + cmd.h) as i32);
                    clips.push((nx0, ny0, nx1, ny1));
                }
                4 => {
                    // POP_CLIP
                    if clips.len() > 1 {
                        clips.pop();
                    }
                }
                1 | 5 => {
                    // FILL_RECT (1) or TEXT (5)
                    let cur = *clips.last().unwrap();
                    let x0 = (cmd.x as i32).max(cur.0).max(0);
                    let y0 = (cmd.y as i32).max(cur.1).max(0);
                    let x1 = ((cmd.x + cmd.w) as i32).min(cur.2).min(w as i32);
                    let y1 = ((cmd.y + cmd.h) as i32).min(cur.3).min(h as i32);
                    let r = ((cmd.rgba >> 24) & 0xFF) as u8;
                    let g = ((cmd.rgba >> 16) & 0xFF) as u8;
                    let b = ((cmd.rgba >> 8) & 0xFF) as u8;
                    let a = (cmd.rgba & 0xFF) as u8;
                    if a == 0 || x0 >= x1 || y0 >= y1 {
                        continue;
                    }
                    // For TEXT without glyph atlas yet, verify slice bounds in text_pool.
                    if cmd.op == 5 {
                        let start = cmd.text_offset as usize;
                        let end = start.saturating_add(cmd.text_len as usize);
                        if end > rec.text_pool.len() {
                            continue;
                        }
                    }
                    for py in y0..y1 {
                        let row = (py as usize) * w;
                        for px in x0..x1 {
                            let idx = (row + (px as usize)) * 4;
                            buf[idx] = r;
                            buf[idx + 1] = g;
                            buf[idx + 2] = b;
                            buf[idx + 3] = a;
                        }
                    }
                }
                _ => {}
            }
        }
        needed as i32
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
