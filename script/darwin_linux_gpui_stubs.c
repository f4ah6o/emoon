/* Darwin-only link stubs for Linux-specific gpui.mbt C backends.
 * On macOS, emoon dispatches to f4ah6o/gpui/platform/macos and
 * f4ah6o/gpui/platform/macos_text at runtime; these Linux symbols are never
 * invoked, but remain in the MoonBit link graph so Linux and macOS share the
 * same package tree without modifying gpui.mbt.
 */
#include <stdint.h>

#define UNUSED(x) ((void)(x))

#if defined(GPUI_DARWIN_STUB_X11)
/* diagnostics.ErrorCode::Unsupported ordinal + 1 = 9 -> negative status -9 */
#define X11_UNSUPPORTED (-9)

int32_t gpui_x11_start(int32_t abi) { UNUSED(abi); return X11_UNSUPPORTED; }
int32_t gpui_x11_stop(int32_t host) { UNUSED(host); return X11_UNSUPPORTED; }
int32_t gpui_x11_wake(int32_t host) { UNUSED(host); return X11_UNSUPPORTED; }
int32_t gpui_x11_exit(int32_t host) { UNUSED(host); return X11_UNSUPPORTED; }
int32_t gpui_x11_state(int32_t host) { UNUSED(host); return X11_UNSUPPORTED; }
int32_t gpui_x11_create(int32_t host, int32_t width, int32_t height,
                        const uint8_t *title, int32_t length) {
  UNUSED(host); UNUSED(width); UNUSED(height); UNUSED(title); UNUSED(length);
  return X11_UNSUPPORTED;
}
int32_t gpui_x11_create_v2(int32_t host, int32_t width, int32_t height,
                           const uint8_t *title, int32_t length, int32_t visible) {
  UNUSED(host); UNUSED(width); UNUSED(height); UNUSED(title); UNUSED(length); UNUSED(visible);
  return X11_UNSUPPORTED;
}
int32_t gpui_x11_close(int32_t host, int32_t window) {
  UNUSED(host); UNUSED(window); return X11_UNSUPPORTED;
}
int32_t gpui_x11_destroy(int32_t host, int32_t window) {
  UNUSED(host); UNUSED(window); return X11_UNSUPPORTED;
}
int32_t gpui_x11_title(int32_t host, int32_t window, const uint8_t *title, int32_t length) {
  UNUSED(host); UNUSED(window); UNUSED(title); UNUSED(length); return X11_UNSUPPORTED;
}
int32_t gpui_x11_set_visible(int32_t host, int32_t window, int32_t visible) {
  UNUSED(host); UNUSED(window); UNUSED(visible); return X11_UNSUPPORTED;
}
int32_t gpui_x11_size(int32_t host, int32_t window, int32_t width, int32_t height) {
  UNUSED(host); UNUSED(window); UNUSED(width); UNUSED(height); return X11_UNSUPPORTED;
}
int32_t gpui_x11_metrics(int32_t host, int32_t window, double *metrics) {
  UNUSED(host); UNUSED(window); UNUSED(metrics); return X11_UNSUPPORTED;
}
int32_t gpui_x11_dispatch(int32_t host, int32_t timeout_ms) {
  UNUSED(host); UNUSED(timeout_ms); return X11_UNSUPPORTED;
}
int32_t gpui_x11_next(int32_t host, double *event) {
  UNUSED(host); UNUSED(event); return X11_UNSUPPORTED;
}
int32_t gpui_x11_next_v2(int32_t abi, int32_t host, double *event,
                         int32_t event_capacity, uint8_t *text, int32_t text_capacity) {
  UNUSED(abi); UNUSED(host); UNUSED(event); UNUSED(event_capacity); UNUSED(text); UNUSED(text_capacity);
  return X11_UNSUPPORTED;
}
int32_t gpui_x11_direct_keyboard_text_mode(int32_t host, int32_t window, int32_t enabled) {
  UNUSED(host); UNUSED(window); UNUSED(enabled); return X11_UNSUPPORTED;
}
int32_t gpui_x11_direct_keyboard_text_epoch(int32_t host, int32_t window) {
  UNUSED(host); UNUSED(window); return X11_UNSUPPORTED;
}
int32_t gpui_x11_direct_keyboard_text_active(int32_t host) {
  UNUSED(host); return X11_UNSUPPORTED;
}
int32_t gpui_x11_present(int32_t host, int32_t window, const double *data, int32_t length) {
  UNUSED(host); UNUSED(window); UNUSED(data); UNUSED(length); return X11_UNSUPPORTED;
}
int32_t gpui_x11_present_v2(int32_t abi, int32_t host, int32_t window,
                            const double *data, int32_t length,
                            const uint8_t *text, int32_t text_length) {
  UNUSED(abi); UNUSED(host); UNUSED(window); UNUSED(data); UNUSED(length); UNUSED(text); UNUSED(text_length);
  return X11_UNSUPPORTED;
}
int32_t gpui_x11_present_v3(int32_t abi, int32_t host, int32_t window,
                            const double *data, int32_t length,
                            const uint8_t *text, int32_t text_length) {
  UNUSED(abi); UNUSED(host); UNUSED(window); UNUSED(data); UNUSED(length); UNUSED(text); UNUSED(text_length);
  return X11_UNSUPPORTED;
}
int32_t gpui_x11_present_v4(int32_t abi, int32_t host, int32_t window,
                            const double *data, int32_t length,
                            const uint8_t *text, int32_t text_length) {
  UNUSED(abi); UNUSED(host); UNUSED(window); UNUSED(data); UNUSED(length); UNUSED(text); UNUSED(text_length);
  return X11_UNSUPPORTED;
}
int32_t gpui_x11_present_v5(int32_t abi, int32_t host, int32_t window,
                            const double *data, int32_t length,
                            const uint8_t *text, int32_t text_length) {
  UNUSED(abi); UNUSED(host); UNUSED(window); UNUSED(data); UNUSED(length); UNUSED(text); UNUSED(text_length);
  return X11_UNSUPPORTED;
}
int32_t gpui_x11_present_v6(int32_t abi, int32_t host, int32_t window,
                            const double *data, int32_t length,
                            const uint8_t *text, int32_t text_length) {
  UNUSED(abi); UNUSED(host); UNUSED(window); UNUSED(data); UNUSED(length); UNUSED(text); UNUSED(text_length);
  return X11_UNSUPPORTED;
}
int32_t gpui_x11_present_capture_v6(int32_t abi, int32_t host, int32_t window,
                                    const double *data, int32_t length,
                                    const uint8_t *text, int32_t text_length) {
  UNUSED(abi); UNUSED(host); UNUSED(window); UNUSED(data); UNUSED(length); UNUSED(text); UNUSED(text_length);
  return X11_UNSUPPORTED;
}
int32_t gpui_x11_upload_image_v1(int32_t host, int32_t resource_id_lo,
                                 int32_t resource_id_hi, int32_t frame_index,
                                 int32_t width, int32_t height,
                                 const uint8_t *rgba, int32_t length) {
  UNUSED(host); UNUSED(resource_id_lo); UNUSED(resource_id_hi); UNUSED(frame_index);
  UNUSED(width); UNUSED(height); UNUSED(rgba); UNUSED(length);
  return X11_UNSUPPORTED;
}
int32_t gpui_x11_release_image_v1(int32_t host, int32_t resource_id_lo, int32_t resource_id_hi) {
  UNUSED(host); UNUSED(resource_id_lo); UNUSED(resource_id_hi); return X11_UNSUPPORTED;
}
int32_t gpui_x11_capture_frame_metrics_v1(int32_t host, int32_t window, double *output) {
  UNUSED(host); UNUSED(window); UNUSED(output); return X11_UNSUPPORTED;
}
int32_t gpui_x11_capture_frame_copy_v1(int32_t host, int32_t window, uint8_t *output, int32_t capacity) {
  UNUSED(host); UNUSED(window); UNUSED(output); UNUSED(capacity); return X11_UNSUPPORTED;
}
int32_t gpui_x11_test_frame_metrics_v1(int32_t host, int32_t window, double *output) {
  UNUSED(host); UNUSED(window); UNUSED(output); return X11_UNSUPPORTED;
}
int32_t gpui_x11_test_frame_copy_v1(int32_t host, int32_t window, uint8_t *output, int32_t capacity) {
  UNUSED(host); UNUSED(window); UNUSED(output); UNUSED(capacity); return X11_UNSUPPORTED;
}
int32_t gpui_x11_recover(int32_t host, int32_t window) {
  UNUSED(host); UNUSED(window); return X11_UNSUPPORTED;
}
int32_t gpui_x11_capability(int32_t host, int32_t capability) {
  UNUSED(host); UNUSED(capability); return X11_UNSUPPORTED;
}
int32_t gpui_x11_read_clipboard(int32_t host) { UNUSED(host); return X11_UNSUPPORTED; }
int32_t gpui_x11_clipboard_length(int32_t host) { UNUSED(host); return X11_UNSUPPORTED; }
int32_t gpui_x11_clipboard_copy(int32_t host, uint8_t *bytes, int32_t capacity) {
  UNUSED(host); UNUSED(bytes); UNUSED(capacity); return X11_UNSUPPORTED;
}
int32_t gpui_x11_write_clipboard(int32_t host, const uint8_t *bytes, int32_t length) {
  UNUSED(host); UNUSED(bytes); UNUSED(length); return X11_UNSUPPORTED;
}
int32_t gpui_x11_set_cursor(int32_t host, int32_t cursor) {
  UNUSED(host); UNUSED(cursor); return X11_UNSUPPORTED;
}
#endif

#if defined(GPUI_DARWIN_STUB_HEADLESS_EGL)
#define HEADLESS_UNSUPPORTED (-9)

int32_t gpui_headless_egl_start(int32_t abi) { UNUSED(abi); return HEADLESS_UNSUPPORTED; }
int32_t gpui_headless_egl_stop(int32_t host) { UNUSED(host); return HEADLESS_UNSUPPORTED; }
int32_t gpui_headless_egl_wake(int32_t host) { UNUSED(host); return HEADLESS_UNSUPPORTED; }
int32_t gpui_headless_egl_exit(int32_t host) { UNUSED(host); return HEADLESS_UNSUPPORTED; }
int32_t gpui_headless_egl_state(int32_t host) { UNUSED(host); return HEADLESS_UNSUPPORTED; }
int32_t gpui_headless_egl_create(int32_t host, int32_t width, int32_t height,
                                 const uint8_t *title, int32_t length) {
  UNUSED(host); UNUSED(width); UNUSED(height); UNUSED(title); UNUSED(length);
  return HEADLESS_UNSUPPORTED;
}
int32_t gpui_headless_egl_create_v2(int32_t host, int32_t width, int32_t height,
                                    const uint8_t *title, int32_t length, int32_t visible) {
  UNUSED(host); UNUSED(width); UNUSED(height); UNUSED(title); UNUSED(length); UNUSED(visible);
  return HEADLESS_UNSUPPORTED;
}
int32_t gpui_headless_egl_close(int32_t host, int32_t window) {
  UNUSED(host); UNUSED(window); return HEADLESS_UNSUPPORTED;
}
int32_t gpui_headless_egl_destroy(int32_t host, int32_t window) {
  UNUSED(host); UNUSED(window); return HEADLESS_UNSUPPORTED;
}
int32_t gpui_headless_egl_title(int32_t host, int32_t window, const uint8_t *title, int32_t length) {
  UNUSED(host); UNUSED(window); UNUSED(title); UNUSED(length); return HEADLESS_UNSUPPORTED;
}
int32_t gpui_headless_egl_set_visible(int32_t host, int32_t window, int32_t visible) {
  UNUSED(host); UNUSED(window); UNUSED(visible); return HEADLESS_UNSUPPORTED;
}
int32_t gpui_headless_egl_size(int32_t host, int32_t window, int32_t width, int32_t height) {
  UNUSED(host); UNUSED(window); UNUSED(width); UNUSED(height); return HEADLESS_UNSUPPORTED;
}
int32_t gpui_headless_egl_metrics(int32_t host, int32_t window, double *metrics) {
  UNUSED(host); UNUSED(window); UNUSED(metrics); return HEADLESS_UNSUPPORTED;
}
int32_t gpui_headless_egl_dispatch(int32_t host, int32_t timeout_ms) {
  UNUSED(host); UNUSED(timeout_ms); return HEADLESS_UNSUPPORTED;
}
int32_t gpui_headless_egl_next(int32_t host, double *event) {
  UNUSED(host); UNUSED(event); return HEADLESS_UNSUPPORTED;
}
int32_t gpui_headless_egl_present(int32_t host, int32_t window, const double *data, int32_t length) {
  UNUSED(host); UNUSED(window); UNUSED(data); UNUSED(length); return HEADLESS_UNSUPPORTED;
}
int32_t gpui_headless_egl_present_v2(int32_t abi, int32_t host, int32_t window,
                                     const double *data, int32_t length,
                                     const uint8_t *text, int32_t text_length) {
  UNUSED(abi); UNUSED(host); UNUSED(window); UNUSED(data); UNUSED(length); UNUSED(text); UNUSED(text_length);
  return HEADLESS_UNSUPPORTED;
}
int32_t gpui_headless_egl_present_v3(int32_t abi, int32_t host, int32_t window,
                                     const double *data, int32_t length,
                                     const uint8_t *text, int32_t text_length) {
  UNUSED(abi); UNUSED(host); UNUSED(window); UNUSED(data); UNUSED(length); UNUSED(text); UNUSED(text_length);
  return HEADLESS_UNSUPPORTED;
}
int32_t gpui_headless_egl_present_v4(int32_t abi, int32_t host, int32_t window,
                                     const double *data, int32_t length,
                                     const uint8_t *text, int32_t text_length) {
  UNUSED(abi); UNUSED(host); UNUSED(window); UNUSED(data); UNUSED(length); UNUSED(text); UNUSED(text_length);
  return HEADLESS_UNSUPPORTED;
}
int32_t gpui_headless_egl_present_v5(int32_t abi, int32_t host, int32_t window,
                                     const double *data, int32_t length,
                                     const uint8_t *text, int32_t text_length) {
  UNUSED(abi); UNUSED(host); UNUSED(window); UNUSED(data); UNUSED(length); UNUSED(text); UNUSED(text_length);
  return HEADLESS_UNSUPPORTED;
}
int32_t gpui_headless_egl_present_v6(int32_t abi, int32_t host, int32_t window,
                                     const double *data, int32_t length,
                                     const uint8_t *text, int32_t text_length) {
  UNUSED(abi); UNUSED(host); UNUSED(window); UNUSED(data); UNUSED(length); UNUSED(text); UNUSED(text_length);
  return HEADLESS_UNSUPPORTED;
}
int32_t gpui_headless_egl_present_capture_v6(int32_t abi, int32_t host, int32_t window,
                                             const double *data, int32_t length,
                                             const uint8_t *text, int32_t text_length) {
  UNUSED(abi); UNUSED(host); UNUSED(window); UNUSED(data); UNUSED(length); UNUSED(text); UNUSED(text_length);
  return HEADLESS_UNSUPPORTED;
}
int32_t gpui_headless_egl_upload_image_v1(int32_t host, int32_t resource_id_lo,
                                          int32_t resource_id_hi, int32_t frame_index,
                                          int32_t width, int32_t height,
                                          const uint8_t *rgba, int32_t length) {
  UNUSED(host); UNUSED(resource_id_lo); UNUSED(resource_id_hi); UNUSED(frame_index);
  UNUSED(width); UNUSED(height); UNUSED(rgba); UNUSED(length);
  return HEADLESS_UNSUPPORTED;
}
int32_t gpui_headless_egl_release_image_v1(int32_t host, int32_t resource_id_lo, int32_t resource_id_hi) {
  UNUSED(host); UNUSED(resource_id_lo); UNUSED(resource_id_hi); return HEADLESS_UNSUPPORTED;
}
int32_t gpui_headless_egl_capture_frame_metrics_v1(int32_t host, int32_t window, double *output) {
  UNUSED(host); UNUSED(window); UNUSED(output); return HEADLESS_UNSUPPORTED;
}
int32_t gpui_headless_egl_capture_frame_copy_v1(int32_t host, int32_t window, uint8_t *output, int32_t capacity) {
  UNUSED(host); UNUSED(window); UNUSED(output); UNUSED(capacity); return HEADLESS_UNSUPPORTED;
}
int32_t gpui_headless_egl_test_frame_metrics_v1(int32_t host, int32_t window, double *output) {
  UNUSED(host); UNUSED(window); UNUSED(output); return HEADLESS_UNSUPPORTED;
}
int32_t gpui_headless_egl_test_frame_copy_v1(int32_t host, int32_t window, uint8_t *output, int32_t capacity) {
  UNUSED(host); UNUSED(window); UNUSED(output); UNUSED(capacity); return HEADLESS_UNSUPPORTED;
}
int32_t gpui_headless_egl_recover(int32_t host, int32_t window) {
  UNUSED(host); UNUSED(window); return HEADLESS_UNSUPPORTED;
}
int32_t gpui_headless_egl_capability(int32_t host, int32_t capability) {
  UNUSED(host); UNUSED(capability); return HEADLESS_UNSUPPORTED;
}
#endif

#if defined(GPUI_DARWIN_STUB_LINUX_TEXT)
#define LINUX_TEXT_UNSUPPORTED 10

int32_t gpui_linux_text_require_raster_v1(int32_t abi) {
  UNUSED(abi); return LINUX_TEXT_UNSUPPORTED;
}
int32_t gpui_linux_text_measure_v1(
    int32_t abi, const uint8_t *text, int32_t text_length,
    const uint8_t *family, int32_t family_length, double font_size_px,
    double *output, int32_t output_capacity) {
  UNUSED(abi); UNUSED(text); UNUSED(text_length); UNUSED(family);
  UNUSED(family_length); UNUSED(font_size_px); UNUSED(output); UNUSED(output_capacity);
  return LINUX_TEXT_UNSUPPORTED;
}
int32_t gpui_linux_text_measure_run_v1(
    int32_t abi, const uint8_t *text, int32_t text_length,
    const uint8_t *family, int32_t family_length, double font_size_px,
    int32_t font_weight, double wrap_width_px,
    double *output, int32_t output_capacity) {
  UNUSED(abi); UNUSED(text); UNUSED(text_length); UNUSED(family);
  UNUSED(family_length); UNUSED(font_size_px); UNUSED(font_weight);
  UNUSED(wrap_width_px); UNUSED(output); UNUSED(output_capacity);
  return LINUX_TEXT_UNSUPPORTED;
}
int32_t gpui_linux_text_hit_test_v1(
    int32_t abi, const uint8_t *text, int32_t text_length,
    const uint8_t *family, int32_t family_length, double font_size_px,
    double x_px, double y_px, double *output, int32_t output_capacity) {
  UNUSED(abi); UNUSED(text); UNUSED(text_length); UNUSED(family);
  UNUSED(family_length); UNUSED(font_size_px); UNUSED(x_px); UNUSED(y_px);
  UNUSED(output); UNUSED(output_capacity);
  return LINUX_TEXT_UNSUPPORTED;
}
int32_t gpui_linux_text_admit_scene_text_run_v1(
    int32_t abi, const uint8_t *text, int32_t text_length,
    double font_size_px, double bounds_width, double bounds_height) {
  UNUSED(abi); UNUSED(text); UNUSED(text_length);
  UNUSED(font_size_px); UNUSED(bounds_width); UNUSED(bounds_height);
  return LINUX_TEXT_UNSUPPORTED;
}
int32_t gpui_linux_text_admit_scene_text_run_v2(
    int32_t abi, const uint8_t *text, int32_t text_length,
    double font_size_px, double origin_x, double origin_y,
    double clip_x, double clip_y, double clip_width, double clip_height) {
  UNUSED(abi); UNUSED(text); UNUSED(text_length); UNUSED(font_size_px);
  UNUSED(origin_x); UNUSED(origin_y); UNUSED(clip_x); UNUSED(clip_y);
  UNUSED(clip_width); UNUSED(clip_height);
  return LINUX_TEXT_UNSUPPORTED;
}
int32_t gpui_linux_text_test_shape_v1(
    int32_t abi, const uint8_t *text, int32_t text_length,
    const uint8_t *family, int32_t family_length, double font_size_px,
    double *output, int32_t output_capacity) {
  UNUSED(abi); UNUSED(text); UNUSED(text_length); UNUSED(family);
  UNUSED(family_length); UNUSED(font_size_px); UNUSED(output); UNUSED(output_capacity);
  return LINUX_TEXT_UNSUPPORTED;
}
int32_t gpui_linux_text_test_lifecycle_v1(int32_t cycles, int32_t *output, int32_t output_capacity) {
  UNUSED(cycles); UNUSED(output); UNUSED(output_capacity);
  return LINUX_TEXT_UNSUPPORTED;
}
#endif
