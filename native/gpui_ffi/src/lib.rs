mod window_backend;

use std::collections::HashMap;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::slice;
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering};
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

struct ImageRecord {
    width: u32,
    height: u32,
    rgba: Vec<u8>,
}

struct GpuiState {
    windows: HashMap<u64, WindowRecord>,
    images: HashMap<u32, ImageRecord>,
    clipboard: Vec<u8>,
    backend: Box<dyn window_backend::WindowBackend>,
}

static INITIALIZED: AtomicBool = AtomicBool::new(false);
static NATIVE_ENABLED: AtomicBool = AtomicBool::new(false);
static LAST_EVENT: Mutex<Option<window_backend::NativeEvent>> = Mutex::new(None);
static NEXT_WIN_ID: AtomicU64 = AtomicU64::new(1);
static NEXT_IMG_ID: AtomicU32 = AtomicU32::new(1);
static WAKEUP_COUNT: AtomicU64 = AtomicU64::new(0);
static STATE: OnceLock<Mutex<GpuiState>> = OnceLock::new();

fn state() -> &'static Mutex<GpuiState> {
    STATE.get_or_init(|| {
        Mutex::new(GpuiState {
            windows: HashMap::new(),
            images: HashMap::new(),
            clipboard: Vec::new(),
            backend: window_backend::default_backend(NATIVE_ENABLED.load(Ordering::SeqCst)),
        })
    })
}

fn guard_i32<F: FnOnce() -> i32>(f: F) -> i32 {
    catch_unwind(AssertUnwindSafe(f)).unwrap_or(-1)
}

/// Minimal 5x7 bitmap glyph rows for headless readable text rendering.
fn glyph_5x7(ch: char) -> [u8; 7] {
    match ch {
        'a' => [0x00, 0x00, 0x0e, 0x01, 0x0f, 0x11, 0x0f],
        'b' => [0x10, 0x10, 0x1e, 0x19, 0x11, 0x11, 0x1e],
        'c' => [0x00, 0x00, 0x0f, 0x11, 0x10, 0x10, 0x0f],
        'd' => [0x01, 0x01, 0x0f, 0x13, 0x11, 0x11, 0x0f],
        'e' => [0x00, 0x00, 0x0e, 0x11, 0x1f, 0x10, 0x0e],
        'f' => [0x06, 0x08, 0x1e, 0x1c, 0x08, 0x08, 0x08],
        'g' => [0x00, 0x00, 0x0f, 0x11, 0x0f, 0x01, 0x0e],
        'h' => [0x10, 0x10, 0x1e, 0x19, 0x11, 0x11, 0x11],
        'i' => [0x04, 0x00, 0x0c, 0x04, 0x04, 0x04, 0x0e],
        'j' => [0x02, 0x00, 0x04, 0x02, 0x02, 0x02, 0x0c],
        'k' => [0x10, 0x10, 0x12, 0x14, 0x18, 0x14, 0x12],
        'l' => [0x0c, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0e],
        'm' => [0x00, 0x00, 0x1a, 0x15, 0x15, 0x15, 0x15],
        'n' => [0x00, 0x00, 0x1e, 0x14, 0x11, 0x11, 0x11],
        'o' => [0x00, 0x00, 0x0e, 0x11, 0x11, 0x11, 0x0e],
        'p' => [0x00, 0x00, 0x1e, 0x11, 0x1e, 0x10, 0x10],
        'q' => [0x00, 0x00, 0x0f, 0x11, 0x0f, 0x01, 0x01],
        'r' => [0x00, 0x00, 0x16, 0x11, 0x10, 0x10, 0x10],
        's' => [0x00, 0x00, 0x0f, 0x10, 0x0e, 0x01, 0x1e],
        't' => [0x08, 0x08, 0x1e, 0x08, 0x08, 0x08, 0x06],
        'u' => [0x00, 0x00, 0x11, 0x11, 0x11, 0x13, 0x0d],
        'v' => [0x00, 0x00, 0x11, 0x11, 0x11, 0x0a, 0x04],
        'w' => [0x00, 0x00, 0x11, 0x11, 0x15, 0x15, 0x0a],
        'x' => [0x00, 0x00, 0x11, 0x0a, 0x04, 0x0a, 0x11],
        'y' => [0x00, 0x00, 0x11, 0x11, 0x0f, 0x01, 0x0e],
        'z' => [0x00, 0x00, 0x1f, 0x02, 0x04, 0x08, 0x1f],
        'J' => [0x07, 0x02, 0x02, 0x02, 0x02, 0x12, 0x0c],
        'Q' => [0x0e, 0x11, 0x11, 0x11, 0x15, 0x12, 0x0c],
        'V' => [0x11, 0x11, 0x11, 0x11, 0x11, 0x0a, 0x04],
        'W' => [0x11, 0x11, 0x11, 0x15, 0x15, 0x15, 0x0a],
        'X' => [0x11, 0x11, 0x0a, 0x04, 0x0a, 0x11, 0x11],
        'Y' => [0x11, 0x11, 0x0a, 0x04, 0x04, 0x04, 0x04],
        'Z' => [0x1f, 0x01, 0x02, 0x04, 0x08, 0x10, 0x1f],
        '1' => [0x04, 0x0c, 0x04, 0x04, 0x04, 0x04, 0x0e],
        '2' => [0x0e, 0x11, 0x01, 0x02, 0x04, 0x08, 0x1f],
        '3' => [0x1e, 0x01, 0x01, 0x0e, 0x01, 0x01, 0x1e],
        '4' => [0x02, 0x06, 0x0a, 0x12, 0x1f, 0x02, 0x02],
        '5' => [0x1f, 0x10, 0x10, 0x1e, 0x01, 0x01, 0x1e],
        '6' => [0x0e, 0x10, 0x10, 0x1e, 0x11, 0x11, 0x0e],
        '7' => [0x1f, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08],
        '8' => [0x0e, 0x11, 0x11, 0x0e, 0x11, 0x11, 0x0e],
        '9' => [0x0e, 0x11, 0x11, 0x0f, 0x01, 0x01, 0x0e],
        'A' => [0x0E, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11],
        'B' => [0x1E, 0x11, 0x11, 0x1E, 0x11, 0x11, 0x1E],
        'C' => [0x0E, 0x11, 0x10, 0x10, 0x10, 0x11, 0x0E],
        'D' => [0x1C, 0x12, 0x11, 0x11, 0x11, 0x12, 0x1C],
        'E' => [0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x1F],
        'F' => [0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x10],
        'G' => [0x0E, 0x11, 0x10, 0x17, 0x11, 0x11, 0x0F],
        'H' => [0x11, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11],
        'I' => [0x0E, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0E],
        'K' => [0x11, 0x12, 0x14, 0x18, 0x14, 0x12, 0x11],
        'L' => [0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x1F],
        'M' => [0x11, 0x1B, 0x15, 0x15, 0x11, 0x11, 0x11],
        'N' => [0x11, 0x19, 0x15, 0x13, 0x11, 0x11, 0x11],
        'O' => [0x0E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E],
        'P' => [0x1E, 0x11, 0x11, 0x1E, 0x10, 0x10, 0x10],
        'R' => [0x1E, 0x11, 0x11, 0x1E, 0x14, 0x12, 0x11],
        'S' => [0x0F, 0x10, 0x10, 0x0E, 0x01, 0x01, 0x1E],
        'T' => [0x1F, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04],
        'U' => [0x11, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E],
        '0' => [0x0E, 0x11, 0x13, 0x15, 0x19, 0x11, 0x0E],
        ' ' => [0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00],
        _ => [0x1F, 0x11, 0x11, 0x11, 0x11, 0x11, 0x1F],
    }
}

#[test]
fn ascii_letters_and_digits_are_distinct() {
    let mut seen = std::collections::HashSet::new();
    for ch in ('a'..='z').chain('A'..='Z').chain('0'..='9') {
        let rows = glyph_5x7(ch);
        assert_ne!(rows, glyph_5x7('�'));
        assert!(seen.insert(rows), "duplicate glyph: {ch}");
    }
}

fn put_pixel(
    buf: &mut [u8],
    w: usize,
    clip: (i32, i32, i32, i32),
    px: i32,
    py: i32,
    rgba: [u8; 4],
) {
    if rgba[3] == 0 || px < clip.0 || py < clip.1 || px >= clip.2 || py >= clip.3 {
        return;
    }
    let idx = ((py as usize) * w + (px as usize)) * 4;
    if idx + 3 < buf.len() {
        buf[idx] = rgba[0];
        buf[idx + 1] = rgba[1];
        buf[idx + 2] = rgba[2];
        buf[idx + 3] = rgba[3];
    }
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
pub extern "C" fn emoon_gpui_init_native(native: i32) -> i32 {
    NATIVE_ENABLED.store(native != 0, Ordering::SeqCst);
    emoon_gpui_init()
}

#[no_mangle]
pub extern "C" fn emoon_gpui_shutdown() -> i32 {
    guard_i32(|| {
        if let Ok(mut s) = state().lock() {
            s.windows.clear();
            s.images.clear();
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
            s.backend.on_window_created(id, &title, width, height);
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
                s.backend.on_window_destroyed(win);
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
            let updated = if let Some(rec) = s.windows.get_mut(&win) {
                rec.title = title.clone();
                true
            } else {
                false
            };
            if updated {
                s.backend.on_title_changed(win, &title);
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
pub extern "C" fn emoon_gpui_image_register(
    rgba_ptr: *const u8,
    rgba_len: usize,
    width: u32,
    height: u32,
) -> u32 {
    catch_unwind(AssertUnwindSafe(|| {
        let expected = (width as usize).saturating_mul(height as usize).saturating_mul(4);
        if rgba_ptr.is_null() || expected == 0 || rgba_len < expected {
            return 0;
        }
        let rgba = unsafe { slice::from_raw_parts(rgba_ptr, expected) }.to_vec();
        let id = NEXT_IMG_ID.fetch_add(1, Ordering::SeqCst);
        if let Ok(mut s) = state().lock() {
            s.images.insert(id, ImageRecord { width, height, rgba });
            id
        } else {
            0
        }
    }))
    .unwrap_or(0)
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
            let exists = s.windows.contains_key(&win);
            if exists {
                s.backend.on_display_list_submitted(win, &cmd_vec, &pool_vec);
                if let Some(rec) = s.windows.get_mut(&win) {
                    rec.cmds = cmd_vec;
                    rec.text_pool = pool_vec;
                    let _ = &rec.title;
                }
                if s.backend.backend_name() != "headless-rgba8" {
                    let (w, h, frame) = if let Some(rec) = s.windows.get(&win) {
                        let w = (rec.width.max(1.0)) as usize;
                        let h = (rec.height.max(1.0)) as usize;
                        let mut frame = vec![0u8; w.saturating_mul(h).saturating_mul(4)];
                        rasterize_window(rec, &s.images, &mut frame);
                        (w, h, frame)
                    } else {
                        (0, 0, Vec::new())
                    };
                    if w > 0 && h > 0 {
                        s.backend.present_rgba(win, &frame, w, h);
                    }
                }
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
            let exists = s.windows.contains_key(&win);
            if exists {
                s.backend.on_ime_updated(win, ime);
                if let Some(rec) = s.windows.get_mut(&win) {
                    rec.ime = ime;
                    let _ = rec.ime.composing;
                }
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
fn rasterize_window(rec: &WindowRecord, images: &HashMap<u32, ImageRecord>, buf: &mut [u8]) -> usize {
    let w = (rec.width.max(1.0)) as usize;
    let h = (rec.height.max(1.0)) as usize;
    let needed = w.saturating_mul(h).saturating_mul(4);
    if buf.len() < needed {
        return 0;
    }
    let buf = &mut buf[..needed];
    buf.fill(0);

    let mut clips: Vec<(i32, i32, i32, i32)> = vec![(0, 0, w as i32, h as i32)];

    for cmd in &rec.cmds {
        let cur = *clips.last().unwrap();
        let rgba = [
            ((cmd.rgba >> 24) & 0xFF) as u8,
            ((cmd.rgba >> 16) & 0xFF) as u8,
            ((cmd.rgba >> 8) & 0xFF) as u8,
            (cmd.rgba & 0xFF) as u8,
        ];
        match cmd.op {
            3 => {
                // PUSH_CLIP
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
            1 => {
                // FILL_RECT
                let x0 = (cmd.x as i32).max(cur.0).max(0);
                let y0 = (cmd.y as i32).max(cur.1).max(0);
                let x1 = ((cmd.x + cmd.w) as i32).min(cur.2).min(w as i32);
                let y1 = ((cmd.y + cmd.h) as i32).min(cur.3).min(h as i32);
                if rgba[3] == 0 || x0 >= x1 || y0 >= y1 {
                    continue;
                }
                for py in y0..y1 {
                    for px in x0..x1 {
                        put_pixel(buf, w, cur, px, py, rgba);
                    }
                }
            }
            2 => {
                // BORDER_RECT
                let bw = (cmd.border_width.max(1.0)) as i32;
                let x0 = cmd.x as i32;
                let y0 = cmd.y as i32;
                let x1 = (cmd.x + cmd.w) as i32;
                let y1 = (cmd.y + cmd.h) as i32;
                for py in y0..y1 {
                    for px in x0..x1 {
                        let on_edge = px < x0 + bw
                            || px >= x1 - bw
                            || py < y0 + bw
                            || py >= y1 - bw;
                        if on_edge {
                            put_pixel(buf, w, cur, px, py, rgba);
                        }
                    }
                }
            }
            5 => {
                // TEXT (5x7 bitmap glyph rendering from text_pool)
                let start = cmd.text_offset as usize;
                let end = start.saturating_add(cmd.text_len as usize);
                if end > rec.text_pool.len() {
                    continue;
                }
                let text = String::from_utf8_lossy(&rec.text_pool[start..end]);
                let scale = ((cmd.font_size / 8.0).round() as i32).max(1);
                let mut pen_x = cmd.x as i32;
                let base_y = cmd.y as i32;
                for ch in text.chars() {
                    let rows = glyph_5x7(ch);
                    for (ry, row_bits) in rows.iter().enumerate() {
                        for rx in 0..5 {
                            if (row_bits >> (4 - rx)) & 1 != 0 {
                                for sy in 0..scale {
                                    for sx in 0..scale {
                                        put_pixel(
                                            buf,
                                            w,
                                            cur,
                                            pen_x + (rx as i32) * scale + sx,
                                            base_y + (ry as i32) * scale + sy,
                                            rgba,
                                        );
                                    }
                                }
                            }
                        }
                    }
                    pen_x += 6 * scale;
                }
            }
            6 => {
                // IMAGE blit (nearest-neighbor into destination rect)
                if let Some(img) = images.get(&cmd.image_id) {
                    let dst_w = (cmd.w as i32).max(1);
                    let dst_h = (cmd.h as i32).max(1);
                    for dy in 0..dst_h {
                        let sy = ((dy as u64) * (img.height as u64) / (dst_h as u64)) as usize;
                        for dx in 0..dst_w {
                            let sx = ((dx as u64) * (img.width as u64) / (dst_w as u64)) as usize;
                            let sidx = (sy * (img.width as usize) + sx) * 4;
                            let px_rgba = [
                                img.rgba[sidx],
                                img.rgba[sidx + 1],
                                img.rgba[sidx + 2],
                                img.rgba[sidx + 3],
                            ];
                            put_pixel(buf, w, cur, (cmd.x as i32) + dx, (cmd.y as i32) + dy, px_rgba);
                        }
                    }
                }
            }
            _ => {}
        }
    }
    needed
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
        let written = rasterize_window(rec, &s.images, buf);
        written as i32
    })
}

#[no_mangle]
pub extern "C" fn emoon_gpui_window_set_visible(win: u64, visible: i32) -> i32 {
    guard_i32(|| {
        if let Ok(s) = state().lock() {
            if s.windows.contains_key(&win) {
                s.backend.set_visible(win, visible != 0);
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
pub extern "C" fn emoon_gpui_poll_event() -> i32 {
    guard_i32(|| {
        let event = match state().lock() {
            Ok(s) => s.backend.poll_event(),
            Err(_) => return -1,
        };
        match event {
            Some(event) => {
                if let Ok(mut slot) = LAST_EVENT.lock() {
                    *slot = Some(event);
                    1
                } else {
                    -1
                }
            }
            None => 0,
        }
    })
}

fn last_event<R: Default, F: FnOnce(window_backend::NativeEvent) -> R>(f: F) -> R {
    match LAST_EVENT.lock() {
        Ok(slot) => match *slot {
            Some(event) => f(event),
            None => R::default(),
        },
        Err(_) => R::default(),
    }
}

#[no_mangle]
pub extern "C" fn emoon_gpui_event_window() -> u64 {
    last_event(|e| e.window_id)
}
#[no_mangle]
pub extern "C" fn emoon_gpui_event_kind() -> i32 {
    last_event(|e| e.kind)
}
#[no_mangle]
pub extern "C" fn emoon_gpui_event_x() -> f64 {
    last_event(|e| e.x)
}
#[no_mangle]
pub extern "C" fn emoon_gpui_event_y() -> f64 {
    last_event(|e| e.y)
}
#[no_mangle]
pub extern "C" fn emoon_gpui_event_button() -> i32 {
    last_event(|e| e.button)
}

#[no_mangle]
pub extern "C" fn emoon_gpui_wakeup() -> i32 {
    guard_i32(|| {
        WAKEUP_COUNT.fetch_add(1, Ordering::SeqCst);
        if let Ok(s) = state().lock() {
            s.backend.on_wakeup();
        }
        0
    })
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

#[no_mangle]
pub extern "C" fn emoon_gpui_backend_name(out_buf: *mut u8, out_len: usize) -> i32 {
    guard_i32(|| {
        if out_buf.is_null() {
            return -2;
        }
        let name = if let Ok(s) = state().lock() {
            s.backend.backend_name()
        } else {
            return -1;
        };
        let bytes = name.as_bytes();
        if out_len < bytes.len() {
            return -4;
        }
        let dst = unsafe { slice::from_raw_parts_mut(out_buf, bytes.len()) };
        dst.copy_from_slice(bytes);
        bytes.len() as i32
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reports_active_backend_name() {
        assert_eq!(emoon_gpui_init(), 0);
        let mut buf = [0u8; 64];
        let n = emoon_gpui_backend_name(buf.as_mut_ptr(), buf.len());
        assert!(n > 0);
        let name = std::str::from_utf8(&buf[..n as usize]).unwrap();
        #[cfg(feature = "real-gpui")]
        assert_eq!(name, "zed-gpui");
        #[cfg(not(feature = "real-gpui"))]
        assert_eq!(name, "headless-rgba8");
    }

    #[test]
    fn renders_border_clip_bitmap_text_and_image_blit() {
        assert_eq!(emoon_gpui_init(), 0);
        let title = b"test";
        let win = emoon_gpui_window_create(title.as_ptr(), title.len(), 64.0, 32.0);
        assert!(win > 0);

        // Register a 2x2 solid red image
        let img_rgba: [u8; 16] = [
            255, 0, 0, 255, 255, 0, 0, 255,
            255, 0, 0, 255, 255, 0, 0, 255,
        ];
        let img_id = emoon_gpui_image_register(img_rgba.as_ptr(), img_rgba.len(), 2, 2);
        assert!(img_id > 0);

        let text = b"OK";
        let cmds = [
            // Border rect at (0,0,20,20) with 2px green border
            EmoonDrawCmd {
                op: 2, x: 0.0, y: 0.0, w: 20.0, h: 20.0, rgba: 0x00FF00FF,
                radius: 0.0, border_width: 2.0, text_offset: 0, text_len: 0, font_size: 0.0, image_id: 0,
            },
            // Text "OK" at (24, 4) in white
            EmoonDrawCmd {
                op: 5, x: 24.0, y: 4.0, w: 20.0, h: 10.0, rgba: 0xFFFFFFFF,
                radius: 0.0, border_width: 0.0, text_offset: 0, text_len: 2, font_size: 8.0, image_id: 0,
            },
            // Image blit at (50, 4, 4, 4)
            EmoonDrawCmd {
                op: 6, x: 50.0, y: 4.0, w: 4.0, h: 4.0, rgba: 0,
                radius: 0.0, border_width: 0.0, text_offset: 0, text_len: 0, font_size: 0.0, image_id: img_id,
            },
        ];
        assert_eq!(
            emoon_gpui_window_submit_display_list(win, cmds.as_ptr(), cmds.len(), text.as_ptr(), text.len()),
            0
        );

        let mut out = vec![0u8; 64 * 32 * 4];
        assert_eq!(emoon_gpui_window_capture_rgba(win, out.as_mut_ptr(), out.len()), out.len() as i32);

        // Border pixel (1,1) is green; interior (10,10) is transparent
        assert_eq!(&out[(1 * 64 + 1) * 4..(1 * 64 + 1) * 4 + 4], &[0, 255, 0, 255]);
        assert_eq!(&out[(10 * 64 + 10) * 4..(10 * 64 + 10) * 4 + 4], &[0, 0, 0, 0]);
        // Image blit pixel (51,5) is red
        assert_eq!(&out[(5 * 64 + 51) * 4..(5 * 64 + 51) * 4 + 4], &[255, 0, 0, 255]);
        // Text "OK" drew at least one white glyph pixel in [24..36, 4..11]
        let mut white_pixels = 0;
        for py in 4..11 {
            for px in 24..36 {
                let idx = (py * 64 + px) * 4;
                if out[idx] == 255 && out[idx + 1] == 255 && out[idx + 2] == 255 && out[idx + 3] == 255 {
                    white_pixels += 1;
                }
            }
        }
        assert!(white_pixels > 10, "expected bitmap text pixels, got {}", white_pixels);

        assert_eq!(emoon_gpui_window_destroy(win), 0);
        assert_eq!(emoon_gpui_shutdown(), 0);
    }
}
