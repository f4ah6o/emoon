use crate::{EmoonDrawCmd, EmoonImeState};

#[cfg(all(target_os = "macos", target_arch = "aarch64", not(feature = "real-gpui")))]
#[path = "appkit.rs"]
mod appkit;

/// Backend abstraction separating the headless RGBA8 rasterizer (used in CI &
/// automated `vlmkit` visual regression tests) from a real native OS window
/// presentation backend.
pub trait WindowBackend: Send + Sync {
    // AppKit must be torn down on its owning process main thread.
    fn can_shutdown(&self) -> bool {
        true
    }

    fn backend_name(&self) -> &'static str;
    fn on_window_created(&self, window_id: u64, title: &str, width: f64, height: f64);
    fn on_window_destroyed(&self, window_id: u64);
    fn on_title_changed(&self, window_id: u64, title: &str);
    fn on_display_list_submitted(&self, window_id: u64, cmds: &[EmoonDrawCmd], text_pool: &[u8]);
    fn on_ime_updated(&self, window_id: u64, ime: EmoonImeState);
    fn on_wakeup(&self);
    /// Present the already-rasterized RGBA8 frame to an OS window when supported.
    fn present_rgba(&self, _window_id: u64, _rgba: &[u8], _width: usize, _height: usize) {}
    fn set_visible(&self, _window_id: u64, _visible: bool) {}
    fn poll_event(&self) -> Option<NativeEvent> {
        None
    }
}

/// One native input/lifecycle event returned to the runtime owner thread.
#[repr(C)]
#[derive(Clone, Copy, Debug, Default)]
pub struct NativeEvent {
    pub window_id: u64,
    pub kind: i32,
    pub x: f64,
    pub y: f64,
    pub button: i32,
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

#[cfg(target_os = "linux")]
mod x11 {
    use super::{NativeEvent, WindowBackend};
    use crate::{EmoonDrawCmd, EmoonImeState};
    use std::collections::HashMap;
    use std::ffi::{c_char, c_int, c_uint, c_ulong, c_void, CString};
    use std::ptr;
    use std::sync::atomic::{AtomicU32, Ordering};
    use std::sync::Mutex;

    type Display = c_void;
    type Window = c_ulong;
    type Visual = c_void;
    type XImage = c_void;
    type KeyCode = u8;

    #[allow(dead_code)]
    #[repr(C)]
    struct XKeyEvent {
        type_: c_int,
        serial: c_ulong,
        send_event: c_int,
        display: *mut Display,
        window: Window,
        root: Window,
        subwindow: Window,
        time: c_ulong,
        x: c_int,
        y: c_int,
        x_root: c_int,
        y_root: c_int,
        state: c_uint,
        keycode: c_uint,
        same_screen: c_int,
    }

    #[allow(dead_code)]
    #[repr(C)]
    struct XMappingEvent {
        type_: c_int,
        serial: c_ulong,
        send_event: c_int,
        display: *mut Display,
        window: Window,
        request: c_int,
        first_keycode: c_int,
        count: c_int,
    }

    #[repr(C)]
    struct XModifierKeymap {
        max_keypermod: c_int,
        modifiermap: *mut KeyCode,
    }

    #[link(name = "X11")]
    extern "C" {
        fn XOpenDisplay(name: *const c_char) -> *mut Display;
        fn XCloseDisplay(display: *mut Display) -> c_int;
        fn XDefaultScreen(display: *mut Display) -> c_int;
        fn XRootWindow(display: *mut Display, screen: c_int) -> Window;
        fn XDefaultVisual(display: *mut Display, screen: c_int) -> *mut Visual;
        fn XDefaultDepth(display: *mut Display, screen: c_int) -> c_int;
        fn XDefaultGC(display: *mut Display, screen: c_int) -> *mut c_void;
        fn XCreateSimpleWindow(
            display: *mut Display,
            parent: Window,
            x: c_int,
            y: c_int,
            width: c_uint,
            height: c_uint,
            border_width: c_uint,
            border: c_ulong,
            background: c_ulong,
        ) -> Window;
        fn XDestroyWindow(display: *mut Display, window: Window) -> c_int;
        fn XStoreName(display: *mut Display, window: Window, name: *const c_char) -> c_int;
        fn XChangeProperty(
            display: *mut Display,
            window: Window,
            property: c_ulong,
            property_type: c_ulong,
            format: c_int,
            mode: c_int,
            data: *const u8,
            nelements: c_int,
        ) -> c_int;
        fn XSelectInput(display: *mut Display, window: Window, event_mask: c_ulong) -> c_int;
        fn XMapWindow(display: *mut Display, window: Window) -> c_int;
        fn XUnmapWindow(display: *mut Display, window: Window) -> c_int;
        fn XRaiseWindow(display: *mut Display, window: Window) -> c_int;
        fn XFlush(display: *mut Display) -> c_int;
        fn XPending(display: *mut Display) -> c_int;
        fn XNextEvent(display: *mut Display, event: *mut XEvent) -> c_int;
        fn XLookupString(
            event: *mut XKeyEvent,
            buffer: *mut std::ffi::c_char,
            len: c_int,
            keysym: *mut c_ulong,
            compose: *mut std::ffi::c_void,
        ) -> c_int;
        fn XKeysymToKeycode(display: *mut Display, keysym: c_ulong) -> KeyCode;
        fn XRefreshKeyboardMapping(event: *mut XMappingEvent) -> c_int;
        fn XGetModifierMapping(display: *mut Display) -> *mut XModifierKeymap;
        fn XFreeModifiermap(map: *mut XModifierKeymap) -> c_int;
        fn XCreateImage(
            display: *mut Display,
            visual: *mut Visual,
            depth: c_uint,
            format: c_int,
            offset: c_int,
            data: *mut c_char,
            width: c_uint,
            height: c_uint,
            bitmap_pad: c_int,
            bytes_per_line: c_int,
        ) -> *mut XImage;
        fn XPutImage(
            display: *mut Display,
            window: Window,
            gc: *mut c_void,
            image: *mut XImage,
            src_x: c_int,
            src_y: c_int,
            dest_x: c_int,
            dest_y: c_int,
            width: c_uint,
            height: c_uint,
        ) -> c_int;
        fn XDestroyImage(image: *mut XImage) -> c_int;
        fn XInternAtom(display: *mut Display, name: *const c_char, only_if_exists: c_int) -> c_ulong;
        fn XSetWMProtocols(display: *mut Display, window: Window, protocols: *mut c_ulong, count: c_int) -> c_int;
    }
    extern "C" {
        fn malloc(size: usize) -> *mut c_void;
        #[link_name = "free"]
        fn libc_free(ptr: *mut c_void);
        fn getpid() -> c_int;
    }

    // XEvent is a 24-long union on 64-bit Xlib platforms.
    #[repr(C)]
    struct XEvent {
        data: [u64; 24],
    }

    const KEY_PRESS: i32 = 2;
    const BUTTON_PRESS: i32 = 4;
    const BUTTON_RELEASE: i32 = 5;
    const EXPOSE: i32 = 12;
    const CONFIGURE_NOTIFY: i32 = 22;
    const CLIENT_MESSAGE: i32 = 33;
    const MAPPING_NOTIFY: i32 = 34;
    const KEY_PRESS_MASK: c_ulong = 1 << 0;
    const BUTTON_PRESS_MASK: c_ulong = 1 << 2;
    const BUTTON_RELEASE_MASK: c_ulong = 1 << 3;
    const EXPOSURE_MASK: c_ulong = 1 << 15;
    const STRUCTURE_NOTIFY_MASK: c_ulong = 1 << 17;
    const ZPIXMAP: c_int = 2;

    const XK_Q_UPPERCASE: c_ulong = 0x0051;
    const XK_Q_LOWERCASE: c_ulong = 0x0071;
    const XK_NUM_LOCK: c_ulong = 0xff7f;
    const SHIFT_MASK: c_uint = 1 << 0;
    const LOCK_MASK: c_uint = 1 << 1;
    const CONTROL_MASK: c_uint = 1 << 2;
    const MOD1_MASK: c_uint = 1 << 3;
    const MOD2_MASK: c_uint = 1 << 4;
    const MOD3_MASK: c_uint = 1 << 5;
    const MOD4_MASK: c_uint = 1 << 6;
    const MOD5_MASK: c_uint = 1 << 7;
    const KEYBOARD_MODIFIER_MASK: c_uint = SHIFT_MASK
        | LOCK_MASK
        | CONTROL_MASK
        | MOD1_MASK
        | MOD2_MASK
        | MOD3_MASK
        | MOD4_MASK
        | MOD5_MASK;
    const REMAPPABLE_MODIFIER_MASK: c_uint =
        MOD1_MASK | MOD2_MASK | MOD3_MASK | MOD4_MASK | MOD5_MASK;
    const MENU_QUIT_EVENT_KIND: i32 = 7;

    fn is_ctrl_menu_quit(keysym: c_ulong, state: c_uint, numlock_mask: c_uint) -> bool {
        if keysym != XK_Q_LOWERCASE && keysym != XK_Q_UPPERCASE {
            return false;
        }
        let numlock_mask = numlock_mask & REMAPPABLE_MODIFIER_MASK;
        let permitted = CONTROL_MASK | LOCK_MASK | numlock_mask;
        let modifiers = state & KEYBOARD_MODIFIER_MASK;
        modifiers & CONTROL_MASK != 0 && modifiers & !permitted == 0
    }

    unsafe fn detect_numlock_mask(display: *mut Display) -> c_uint {
        if display.is_null() {
            return 0;
        }
        let keycode = XKeysymToKeycode(display, XK_NUM_LOCK);
        if keycode == 0 {
            return 0;
        }
        let mapping = XGetModifierMapping(display);
        if mapping.is_null() {
            return 0;
        }
        let mut mask: c_uint = 0;
        let per_modifier = (*mapping).max_keypermod;
        let modifiermap = (*mapping).modifiermap;
        if per_modifier > 0 && !modifiermap.is_null() {
            let count = per_modifier as usize;
            for modifier_index in 3usize..8 {
                for slot in 0..count {
                    let index = modifier_index * count + slot;
                    if *modifiermap.add(index) == keycode {
                        mask |= 1u32 << (modifier_index as u32);
                        break;
                    }
                }
            }
        }
        XFreeModifiermap(mapping);
        mask
    }

    struct X11Window {
        id: Window,
        width: usize,
        height: usize,
        mapped: bool,
        last_frame: Vec<u8>,
    }

    unsafe fn put_frame(
        display: *mut Display,
        screen: c_int,
        window: Window,
        rgba: &[u8],
        width: usize,
        height: usize,
    ) {
        let bytes = width.saturating_mul(height).saturating_mul(4);
        if rgba.len() < bytes || width == 0 || height == 0 {
            return;
        }
        let data = malloc(bytes);
        if data.is_null() {
            return;
        }
        let dst = std::slice::from_raw_parts_mut(data as *mut u8, bytes);
        for (dst_pixel, pixel) in dst
            .chunks_exact_mut(4)
            .zip(rgba[..bytes].chunks_exact(4))
        {
            dst_pixel[0] = pixel[2];
            dst_pixel[1] = pixel[1];
            dst_pixel[2] = pixel[0];
            dst_pixel[3] = 0;
        }
        let visual = XDefaultVisual(display, screen);
        let depth = XDefaultDepth(display, screen);
        let image = XCreateImage(
            display,
            visual,
            depth as c_uint,
            ZPIXMAP,
            0,
            data as *mut c_char,
            width as c_uint,
            height as c_uint,
            32,
            (width * 4) as c_int,
        );
        if image.is_null() {
            libc_free(data);
            return;
        }
        let gc = XDefaultGC(display, screen);
        XPutImage(
            display,
            window,
            gc,
            image,
            0,
            0,
            0,
            0,
            width as c_uint,
            height as c_uint,
        );
        XFlush(display);
        XDestroyImage(image);
    }

    pub struct X11Backend {
        display: *mut Display,
        windows: Mutex<HashMap<u64, X11Window>>,
        wm_protocols: c_ulong,
        wm_delete: c_ulong,
        screen: c_int,
        numlock_mask: AtomicU32,
    }

    unsafe impl Send for X11Backend {}
    unsafe impl Sync for X11Backend {}

    impl X11Backend {
        pub fn new() -> Option<X11Backend> {
            let display = unsafe { XOpenDisplay(ptr::null()) };
            if display.is_null() {
                return None;
            }
            let screen = unsafe { XDefaultScreen(display) };
            let wm_protocols = unsafe { XInternAtom(display, b"WM_PROTOCOLS\0".as_ptr() as *const c_char, 0) };
            let wm_delete = unsafe { XInternAtom(display, b"WM_DELETE_WINDOW\0".as_ptr() as *const c_char, 0) };
            let numlock_mask = unsafe { detect_numlock_mask(display) };
            Some(X11Backend {
                display,
                windows: Mutex::new(HashMap::new()),
                wm_protocols,
                wm_delete,
                screen,
                numlock_mask: AtomicU32::new(numlock_mask),
            })
        }
    }

    impl Drop for X11Backend {
        fn drop(&mut self) {
            if !self.display.is_null() {
                if let Ok(mut windows) = self.windows.lock() {
                    for (_, window) in windows.drain() {
                        unsafe { XDestroyWindow(self.display, window.id) };
                    }
                }
                unsafe { XCloseDisplay(self.display) };
            }
        }
    }

    impl WindowBackend for X11Backend {
        fn backend_name(&self) -> &'static str {
            "x11-software"
        }

        fn on_window_created(&self, window_id: u64, title: &str, width: f64, height: f64) {
            if self.display.is_null() {
                return;
            }
            let width = width.max(1.0) as u32;
            let height = height.max(1.0) as u32;
            let root = unsafe { XRootWindow(self.display, self.screen) };
            let window = unsafe {
                XCreateSimpleWindow(
                    self.display,
                    root,
                    0,
                    0,
                    width,
                    height,
                    0,
                    0,
                    0x00ffffff,
                )
            };
            if window == 0 {
                return;
            }
            unsafe {
                XSelectInput(
                    self.display,
                    window,
                    KEY_PRESS_MASK
                        | BUTTON_PRESS_MASK
                        | BUTTON_RELEASE_MASK
                        | EXPOSURE_MASK
                        | STRUCTURE_NOTIFY_MASK,
                );
                if let Ok(name) = CString::new(title) {
                    XStoreName(self.display, window, name.as_ptr());
                }
                let net_wm_pid = XInternAtom(self.display, b"_NET_WM_PID\0".as_ptr() as *const c_char, 0);
                if net_wm_pid != 0 {
                    let pid = getpid() as c_ulong;
                    // XA_CARDINAL (6), 32-bit format, PropModeReplace (0).
                    XChangeProperty(
                        self.display,
                        window,
                        net_wm_pid,
                        6,
                        32,
                        0,
                        &pid as *const c_ulong as *const u8,
                        1,
                    );
                }
                if self.wm_delete != 0 {
                    let mut atom = self.wm_delete;
                    XSetWMProtocols(self.display, window, &mut atom, 1);
                }
                XFlush(self.display);
            }
            if let Ok(mut windows) = self.windows.lock() {
                windows.insert(
                    window_id,
                    X11Window {
                        id: window,
                        width: width as usize,
                        height: height as usize,
                        mapped: false,
                        last_frame: Vec::new(),
                    },
                );
            }
        }

        fn on_window_destroyed(&self, window_id: u64) {
            if self.display.is_null() {
                return;
            }
            if let Ok(mut windows) = self.windows.lock() {
                if let Some(window) = windows.remove(&window_id) {
                    unsafe {
                        XDestroyWindow(self.display, window.id);
                        XFlush(self.display);
                    }
                }
            }
        }

        fn on_title_changed(&self, window_id: u64, title: &str) {
            if self.display.is_null() {
                return;
            }
            if let Ok(windows) = self.windows.lock() {
                if let Some(window) = windows.get(&window_id) {
                    if let Ok(name) = CString::new(title) {
                        unsafe {
                            XStoreName(self.display, window.id, name.as_ptr());
                            XFlush(self.display);
                        }
                    }
                }
            }
        }

        fn on_display_list_submitted(&self, _window_id: u64, _cmds: &[EmoonDrawCmd], _text_pool: &[u8]) {}

        fn on_ime_updated(&self, _window_id: u64, _ime: EmoonImeState) {}

        fn on_wakeup(&self) {}

        fn set_visible(&self, window_id: u64, visible: bool) {
            if self.display.is_null() {
                return;
            }
            if let Ok(mut windows) = self.windows.lock() {
                if let Some(window) = windows.get_mut(&window_id) {
                    if window.mapped == visible {
                        return;
                    }
                    let id = window.id;
                    let frame = if visible { window.last_frame.clone() } else { Vec::new() };
                    let frame_width = window.width;
                    let frame_height = window.height;
                    unsafe {
                        if visible {
                            XMapWindow(self.display, id);
                            XRaiseWindow(self.display, id);
                        } else {
                            XUnmapWindow(self.display, id);
                        }
                        XFlush(self.display);
                    }
                    window.mapped = visible;
                    drop(windows);
                    if visible && !frame.is_empty() {
                        unsafe { put_frame(self.display, self.screen, id, &frame, frame_width, frame_height) };
                    }
                }
            }
        }

        fn present_rgba(&self, window_id: u64, rgba: &[u8], width: usize, height: usize) {
            if self.display.is_null() || width == 0 || height == 0 {
                return;
            }
            let bytes = width.saturating_mul(height).saturating_mul(4);
            let (window_id_x11, frame) = match self.windows.lock() {
                Ok(mut windows) => match windows.get_mut(&window_id) {
                    Some(window) => {
                        window.last_frame = rgba[..bytes.min(rgba.len())].to_vec();
                        (window.id, window.last_frame.clone())
                    }
                    None => return,
                },
                Err(_) => return,
            };
            unsafe { put_frame(self.display, self.screen, window_id_x11, &frame, width, height) };
        }

        fn poll_event(&self) -> Option<NativeEvent> {
            if self.display.is_null() {
                return None;
            }
            loop {
                let has_event = unsafe { XPending(self.display) };
                if has_event <= 0 {
                    return None;
                }
                let mut event = XEvent { data: [0; 24] };
                unsafe { XNextEvent(self.display, &mut event) };
                let kind = event.data[0] as i32;
                let window = event.data[4];
                let (x, y, button, event_kind) = match kind {
                    BUTTON_PRESS => (
                        (event.data[8] & 0xffff_ffff) as f64,
                        (event.data[8] >> 32) as f64,
                        ((event.data[10] >> 32) as u32) as i32,
                        1,
                    ),
                    BUTTON_RELEASE => (
                        (event.data[8] & 0xffff_ffff) as f64,
                        (event.data[8] >> 32) as f64,
                        ((event.data[10] >> 32) as u32) as i32,
                        2,
                    ),
                    KEY_PRESS => {
                        // Translate using the active X keyboard map, not hardware keycodes.
                        let key_event = &mut event as *mut XEvent as *mut XKeyEvent;
                        let mut sym = 0;
                        unsafe {
                            XLookupString(
                                key_event,
                                std::ptr::null_mut(),
                                0,
                                &mut sym,
                                std::ptr::null_mut(),
                            );
                        }
                        let state = unsafe { (*key_event).state };
                        if is_ctrl_menu_quit(
                            sym,
                            state,
                            self.numlock_mask.load(Ordering::Relaxed),
                        ) {
                            (0.0, 0.0, 0, MENU_QUIT_EVENT_KIND)
                        } else {
                            (0.0, 0.0, sym as i32, 3)
                        }
                    }
                    CLIENT_MESSAGE => {
                        // XClientMessageEvent on LP64: message_type, format, data.l[0].
                        if self.wm_delete != 0 && self.wm_protocols != 0
                            && event.data[5] == self.wm_protocols
                            && event.data[6] as i32 == 32
                            && event.data[7] == self.wm_delete
                        {
                            (0.0, 0.0, 0, 4)
                        } else {
                            continue;
                        }
                    }
                    MAPPING_NOTIFY => {
                        let mapping_event = &mut event as *mut XEvent as *mut XMappingEvent;
                        let mask = unsafe {
                            XRefreshKeyboardMapping(mapping_event);
                            detect_numlock_mask(self.display)
                        };
                        self.numlock_mask.store(mask, Ordering::Relaxed);
                        continue;
                    }
                    EXPOSE => {
                        let repaint = match self.windows.lock() {
                            Ok(windows) => windows
                                .values()
                                .find(|entry| entry.id == event.data[4])
                                .map(|entry| {
                                    (entry.id, entry.width, entry.height, entry.last_frame.clone())
                                }),
                            Err(_) => None,
                        };
                        if let Some((id, w, h, frame)) = repaint {
                            if !frame.is_empty() {
                                unsafe { put_frame(self.display, self.screen, id, &frame, w, h) };
                            }
                        }
                        continue;
                    }
                    CONFIGURE_NOTIFY => (0.0, 0.0, 0, 6),
                    _ => continue,
                };
                let window_id = match self.windows.lock() {
                    Ok(windows) => windows
                        .iter()
                        .find_map(|(id, entry)| if entry.id == window { Some(*id) } else { None }),
                    Err(_) => None,
                };
                if let Some(window_id) = window_id {
                    return Some(NativeEvent {
                        window_id,
                        kind: event_kind,
                        x,
                        y,
                        button,
                    });
                }
            }
        }
    }

    #[cfg(test)]
    mod tests {
        use super::*;

        #[test]
        fn ctrl_q_requires_control_without_extra_modifiers() {
            assert!(is_ctrl_menu_quit(XK_Q_LOWERCASE, CONTROL_MASK, MOD2_MASK));
            assert!(is_ctrl_menu_quit(XK_Q_UPPERCASE, CONTROL_MASK, MOD2_MASK));
            assert!(is_ctrl_menu_quit(
                XK_Q_UPPERCASE,
                CONTROL_MASK | LOCK_MASK,
                MOD2_MASK,
            ));
            assert!(is_ctrl_menu_quit(
                XK_Q_LOWERCASE,
                CONTROL_MASK | MOD2_MASK,
                MOD2_MASK,
            ));
            assert!(is_ctrl_menu_quit(
                XK_Q_LOWERCASE,
                CONTROL_MASK | MOD5_MASK,
                MOD5_MASK,
            ));

            assert!(!is_ctrl_menu_quit(XK_Q_LOWERCASE, 0, MOD2_MASK));
            assert!(!is_ctrl_menu_quit(
                XK_Q_LOWERCASE,
                CONTROL_MASK | SHIFT_MASK,
                MOD2_MASK,
            ));
            assert!(!is_ctrl_menu_quit(
                XK_Q_LOWERCASE,
                CONTROL_MASK | MOD1_MASK,
                MOD2_MASK,
            ));
            assert!(!is_ctrl_menu_quit(
                XK_Q_LOWERCASE,
                CONTROL_MASK | MOD4_MASK,
                MOD2_MASK,
            ));
            assert!(!is_ctrl_menu_quit(
                XK_Q_UPPERCASE,
                CONTROL_MASK | LOCK_MASK | SHIFT_MASK,
                MOD2_MASK,
            ));
            assert!(!is_ctrl_menu_quit(0x0063, CONTROL_MASK, MOD2_MASK));
        }
    }

}

pub fn default_backend(native: bool) -> Box<dyn WindowBackend> {
    #[cfg(all(target_os = "macos", target_arch = "aarch64", not(feature = "real-gpui")))]
    if native {
        if let Some(backend) = appkit::AppKitBackend::new() {
            return Box::new(backend);
        }
    }
    #[cfg(all(target_os = "linux", not(feature = "real-gpui")))]
    {
        if native {
            if let Some(backend) = x11::X11Backend::new() {
                return Box::new(backend);
            }
        }
        return Box::new(HeadlessRasterBackend);
    }
    #[cfg(feature = "real-gpui")]
    {
        let _ = native;
        Box::new(RealGpuiBackend)
    }
    #[cfg(not(any(all(target_os = "linux", not(feature = "real-gpui")), feature = "real-gpui")))]
    {
        let _ = native;
        Box::new(HeadlessRasterBackend)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn default_backend_without_native_window() {
        let backend = default_backend(false);
        #[cfg(feature = "real-gpui")]
        assert_eq!(backend.backend_name(), "zed-gpui");
        #[cfg(not(feature = "real-gpui"))]
        assert_eq!(backend.backend_name(), "headless-rgba8");
        backend.on_window_created(1, "emoon", 1280.0, 800.0);
        backend.on_title_changed(1, "emoon-updated");
        backend.on_ime_updated(1, EmoonImeState::default());
        backend.on_wakeup();
        backend.on_window_destroyed(1);
    }
}
