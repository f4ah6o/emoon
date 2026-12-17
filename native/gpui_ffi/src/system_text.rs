//! Optional Linux shaping for both Latin and mixed-script text.
//! Use an RGB coverage mask for LCD text over opaque backgrounds.
use super::{put_pixel, EmoonDrawCmd};
use std::ffi::{c_char, c_void};
use std::sync::OnceLock;

type Ptr = *mut c_void;
#[link(name = "dl")]
extern "C" {
    fn dlopen(file: *const c_char, mode: i32) -> Ptr;
    fn dlsym(handle: Ptr, name: *const c_char) -> Ptr;
}

// Resolve the complete ABI once. Retain the library for the process lifetime;
// Pango registers GObject types that cannot safely be unloaded.
macro_rules! bindings {
    ($($name:ident : $ty:ty),+ $(,)?) => {
        struct Api {
            $($name: $ty),+,
            round_positions: Option<unsafe extern "C" fn(Ptr, i32)>,
        }
        unsafe fn load() -> Option<Api> {
            let lib = dlopen(c"libpangocairo-1.0.so.0".as_ptr(), 2);
            if lib.is_null() { return None; }
            $(let sym = dlsym(lib, concat!(stringify!($name), "\0").as_ptr().cast());
            if sym.is_null() { return None; }
            let $name = std::mem::transmute::<Ptr, $ty>(sym);)+
            // Pango before 1.44 still supports basic shaping.
            let sym = dlsym(lib, c"pango_context_set_round_glyph_positions".as_ptr());
            let round_positions = std::mem::transmute::<Ptr, Option<unsafe extern "C" fn(Ptr, i32)>>(sym);
            Some(Api { $($name),+, round_positions })
        }
    };
}

bindings! {
    cairo_font_options_create: unsafe extern "C" fn()->Ptr,
    cairo_font_options_destroy: unsafe extern "C" fn(Ptr),
    cairo_font_options_set_antialias: unsafe extern "C" fn(Ptr,i32),
    cairo_font_options_set_hint_metrics: unsafe extern "C" fn(Ptr,i32),
    pango_layout_get_baseline: unsafe extern "C" fn(Ptr)->i32,
    pango_layout_get_size: unsafe extern "C" fn(Ptr,*mut i32,*mut i32),
    cairo_font_options_set_subpixel_order: unsafe extern "C" fn(Ptr,i32),
    cairo_set_font_options: unsafe extern "C" fn(Ptr,Ptr),
    cairo_set_source_rgb: unsafe extern "C" fn(Ptr,f64,f64,f64),
    pango_layout_get_context: unsafe extern "C" fn(Ptr)->Ptr,
    cairo_image_surface_create: unsafe extern "C" fn(i32,i32,i32)->Ptr,
    cairo_surface_destroy: unsafe extern "C" fn(Ptr),
    cairo_create: unsafe extern "C" fn(Ptr)->Ptr,
    cairo_destroy: unsafe extern "C" fn(Ptr),
    cairo_move_to: unsafe extern "C" fn(Ptr,f64,f64),
    cairo_surface_flush: unsafe extern "C" fn(Ptr),
    cairo_image_surface_get_data: unsafe extern "C" fn(Ptr)->*const u8,
    cairo_image_surface_get_stride: unsafe extern "C" fn(Ptr)->i32,
    pango_cairo_create_layout: unsafe extern "C" fn(Ptr)->Ptr,
    pango_cairo_show_layout: unsafe extern "C" fn(Ptr,Ptr),
    pango_layout_set_text: unsafe extern "C" fn(Ptr,*const c_char,i32),
    pango_layout_get_pixel_size: unsafe extern "C" fn(Ptr,*mut i32,*mut i32),
    pango_layout_get_line_count: unsafe extern "C" fn(Ptr)->i32,
    pango_layout_set_spacing: unsafe extern "C" fn(Ptr,i32),
    pango_layout_set_width: unsafe extern "C" fn(Ptr,i32),
    pango_layout_set_wrap: unsafe extern "C" fn(Ptr,i32),
    pango_font_description_set_weight: unsafe extern "C" fn(Ptr,i32),
    pango_font_description_set_family: unsafe extern "C" fn(Ptr,*const c_char),
    pango_font_description_from_string: unsafe extern "C" fn(*const c_char)->Ptr,
    pango_font_description_set_absolute_size: unsafe extern "C" fn(Ptr,f64),
    pango_layout_set_font_description: unsafe extern "C" fn(Ptr,Ptr),
    pango_font_description_free: unsafe extern "C" fn(Ptr),
    g_object_unref: unsafe extern "C" fn(Ptr),
}

static API: OnceLock<Option<Api>> = OnceLock::new();

pub(super) fn draw(
    buf: &mut [u8],
    w: usize,
    clip: (i32, i32, i32, i32),
    cmd: &EmoonDrawCmd,
    color: [u8; 4],
    text: &str,
    family: &str,
) -> bool {
    let Some(a) = API.get_or_init(|| unsafe { load() }) else {
        return false;
    };
    let size = cmd.font_size as f64;
    if !(1.0..=512.0).contains(&size) || text.len() > 65536 {
        return false;
    }
    let x = cmd.x.round() as i32;
    let y = cmd.y.round() as i32;
    let width = clip
        .2
        .saturating_sub(x)
        .min((size * (text.len() + 1) as f64).ceil() as i32)
        .min(16384);
    let line = if (1.0..=2048.0).contains(&cmd.radius) {
        cmd.radius as f64
    } else {
        size * 1.2
    };
    let height = clip
        .3
        .saturating_sub(y)
        .min((cmd.h as f64 + size).max(line + size).ceil() as i32)
        .min(4096);
    if width <= 0 || height <= 0 {
        return true;
    }
    if width as i64 * height as i64 > 16_777_216 {
        return false;
    }
    // Cairo owns the mask until surface_destroy; no drawing after flush.
    unsafe {
        let surface = (a.cairo_image_surface_create)(1, width, height); // CAIRO_FORMAT_RGB24
        let cr = (a.cairo_create)(surface);
        (a.cairo_set_source_rgb)(cr, 1.0, 1.0, 1.0);
        let options = (a.cairo_font_options_create)();
        (a.cairo_font_options_set_antialias)(options, 3); // SUBPIXEL
        (a.cairo_font_options_set_subpixel_order)(options, 1); // RGB
        (a.cairo_font_options_set_hint_metrics)(options, 1); // OFF: retain fractional font metrics
        (a.cairo_set_font_options)(cr, options);
        (a.cairo_font_options_destroy)(options);
        let layout = shape(a, cr, text, family, size, cmd.border_width);
        draw_layout(a, layout, line, cmd, cr);
        (a.g_object_unref)(layout);
        (a.cairo_destroy)(cr);
        (a.cairo_surface_flush)(surface);
        let ok = composite(a, surface, width, height, x, y, color, buf, w, clip);
        (a.cairo_surface_destroy)(surface);
        ok
    }
}

unsafe fn shape(a: &Api, cr: Ptr, text: &str, family: &str, size: f64, weight: f32) -> Ptr {
    let layout = (a.pango_cairo_create_layout)(cr);
    if let Some(set_round) = a.round_positions {
        set_round((a.pango_layout_get_context)(layout), 0);
    }
    let font = (a.pango_font_description_from_string)(c"sans-serif".as_ptr());
    let families = family
        .split(',')
        .map(|name| match name.trim().trim_matches(['\'', '"']) {
            "system-ui" | "ui-sans-serif" => "sans-serif",
            "ui-monospace" => "monospace",
            name => name,
        })
        .filter(|s| !s.is_empty())
        .collect::<Vec<_>>()
        .join(",");
    if !families.is_empty() {
        if let Ok(names) = std::ffi::CString::new(families) {
            (a.pango_font_description_set_family)(font, names.as_ptr());
        }
    }
    if (1.0..=1000.0).contains(&weight) {
        (a.pango_font_description_set_weight)(font, weight.round() as i32);
    }
    (a.pango_font_description_set_absolute_size)(font, size * 1024.0);
    (a.pango_layout_set_font_description)(layout, font);
    (a.pango_font_description_free)(font);
    (a.pango_layout_set_text)(layout, text.as_ptr().cast(), text.len() as i32);
    layout
}

pub(super) fn measure(text: &str, family: &str, size: f64, weight: f64, width: f64) -> i32 {
    let Some(a) = API.get_or_init(|| unsafe { load() }) else {
        return -1;
    };
    if !(1.0..=512.0).contains(&size) {
        return -1;
    }
    unsafe {
        let surface = (a.cairo_image_surface_create)(2, 1, 1);
        let cr = (a.cairo_create)(surface);
        let options = (a.cairo_font_options_create)();
        (a.cairo_font_options_set_hint_metrics)(options, 1);
        (a.cairo_set_font_options)(cr, options);
        (a.cairo_font_options_destroy)(options);
        let layout = shape(a, cr, text, family, size, weight as f32);
        // -2: font box height. -1: unwrapped advance. Zero: min-content.
        // Positive: line count at the supplied inline size.
        if width >= 0.0 {
            (a.pango_layout_set_width)(layout, (width.min(1_000_000.0) * 1024.0).round() as i32);
            (a.pango_layout_set_wrap)(layout, if width == 0.0 { 0 } else { 2 });
        }
        let mut advance = 0;
        (a.pango_layout_get_pixel_size)(layout, &mut advance, std::ptr::null_mut());
        let result = if width > 0.0 {
            (a.pango_layout_get_line_count)(layout)
        } else if width == -2.0 {
            let (ascent, descent) = font_metrics(a, layout);
            (ascent.round() + descent.round()) as i32
        } else {
            advance
        };
        (a.g_object_unref)(layout);
        (a.cairo_destroy)(cr);
        (a.cairo_surface_destroy)(surface);
        result
    }
}

unsafe fn font_metrics(a: &Api, layout: Ptr) -> (f64, f64) {
    let lines = (a.pango_layout_get_line_count)(layout).max(1);
    let mut height = 0;
    (a.pango_layout_get_size)(layout, std::ptr::null_mut(), &mut height);
    let line_box = height as f64 / (1024.0 * lines as f64);
    let ascent = (a.pango_layout_get_baseline)(layout) as f64 / 1024.0;
    (ascent, line_box - ascent)
}

unsafe fn draw_layout(a: &Api, layout: Ptr, line: f64, cmd: &EmoonDrawCmd, cr: Ptr) {
    // Only wrap when Crater has reserved multiple lines. Never turn a
    // small advance discrepancy into an extra line in a toolbar label.
    let mut advance = 0;
    (a.pango_layout_get_pixel_size)(layout, &mut advance, std::ptr::null_mut());
    let (ascent, descent) = font_metrics(a, layout);
    let line_box = ascent + descent;
    // Integer font metrics, with an odd leading pixel below the baseline.
    let leading = line - ascent.round() - descent.round();
    let baseline = ascent.round() + (leading * 0.5).floor();
    if (1.0..=16384.0).contains(&cmd.w) && cmd.h as f64 >= line * 1.8 && advance as f32 > cmd.w {
        (a.pango_layout_set_width)(layout, (cmd.w * 1024.0).round() as i32);
        (a.pango_layout_set_wrap)(layout, 2); // PANGO_WRAP_WORD_CHAR
    }
    (a.pango_layout_set_spacing)(layout, ((line - line_box) * 1024.0).round() as i32);
    (a.cairo_move_to)(cr, 0.0, baseline - ascent);
    (a.pango_cairo_show_layout)(cr, layout);
}

unsafe fn composite(
    a: &Api,
    surface: Ptr,
    width: i32,
    height: i32,
    x: i32,
    y: i32,
    color: [u8; 4],
    buf: &mut [u8],
    w: usize,
    clip: (i32, i32, i32, i32),
) -> bool {
    let data = (a.cairo_image_surface_get_data)(surface);
    let stride = (a.cairo_image_surface_get_stride)(surface);
    let ok = !data.is_null() && stride >= width * 4;
    if ok {
        let mask = std::slice::from_raw_parts(data, stride as usize * height as usize);
        for (dy, row) in mask.chunks_exact(stride as usize).enumerate() {
            for (dx, sample) in row[..width as usize * 4].chunks_exact(4).enumerate() {
                let rgb = u32::from_ne_bytes(sample.try_into().unwrap());
                let coverage = ((rgb >> 8) & 255) as u8;
                let (px, py) = (x + dx as i32, y + dy as i32);
                if px < 0 || py < 0 || px < clip.0 || py < clip.1 || px >= clip.2 || py >= clip.3 {
                    continue;
                }
                let i = (py as usize * w + px as usize) * 4;
                if buf.get(i + 3) == Some(&255) {
                    for c in 0..3 {
                        let mask = (rgb >> (16 - c * 8)) & 255;
                        let alpha = (mask * color[3] as u32 + 127) / 255;
                        buf[i + c] =
                            ((color[c] as u32 * alpha + buf[i + c] as u32 * (255 - alpha) + 127)
                                / 255) as u8;
                    }
                    continue;
                }
                // Transparent destinations require a single alpha value.
                if coverage == 0 {
                    continue;
                }
                let mut pixel = color;
                pixel[3] = ((color[3] as u16 * coverage as u16 + 127) / 255) as u8;
                put_pixel(buf, w, clip, x + dx as i32, y + dy as i32, pixel);
            }
        }
    }
    ok
}
