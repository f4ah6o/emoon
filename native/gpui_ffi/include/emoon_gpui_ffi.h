#ifndef EMOON_GPUI_FFI_H
#define EMOON_GPUI_FFI_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef uint64_t EmoonWindowHandle;

typedef enum EmoonDrawOp {
  EMOON_DRAW_FILL_RECT = 1,
  EMOON_DRAW_BORDER_RECT = 2,
  EMOON_DRAW_PUSH_CLIP = 3,
  EMOON_DRAW_POP_CLIP = 4,
  EMOON_DRAW_TEXT = 5,
  EMOON_DRAW_IMAGE = 6
} EmoonDrawOp;

/**
 * 48-byte packed C ABI draw command emitted by Crater -> DisplayList.
 * Text commands reference UTF-8 slices inside the accompanying text_pool buffer.
 */
typedef struct EmoonDrawCmd {
  int32_t op;
  float x;
  float y;
  float w;
  float h;
  uint32_t rgba;
  float radius;
  float border_width;
  uint32_t text_offset;
  uint32_t text_len;
  float font_size;
  uint32_t image_id;
} EmoonDrawCmd;

typedef struct EmoonImeState {
  int32_t composing;
  float cursor_x;
  float cursor_y;
  float cursor_h;
} EmoonImeState;

int32_t emoon_gpui_init(void);
int32_t emoon_gpui_init_native(int32_t native);
int32_t emoon_gpui_shutdown(void);

EmoonWindowHandle emoon_gpui_window_create(
    const uint8_t* title_ptr,
    size_t title_len,
    double width,
    double height);
int32_t emoon_gpui_window_destroy(EmoonWindowHandle win);
int32_t emoon_gpui_window_set_title(
    EmoonWindowHandle win,
    const uint8_t* title_ptr,
    size_t title_len);
int32_t emoon_gpui_window_submit_display_list(
    EmoonWindowHandle win,
    const EmoonDrawCmd* cmds,
    size_t count,
    const uint8_t* text_pool_ptr,
    size_t text_pool_len);
int32_t emoon_gpui_window_set_ime_state(
    EmoonWindowHandle win,
    const EmoonImeState* state);
int32_t emoon_gpui_window_set_visible(EmoonWindowHandle win, int32_t visible);

/** Poll one native input event; returns 1 when an event is available. */
int32_t emoon_gpui_poll_event(void);
uint64_t emoon_gpui_event_window(void);
int32_t emoon_gpui_event_kind(void);
double emoon_gpui_event_x(void);
double emoon_gpui_event_y(void);
int32_t emoon_gpui_event_button(void);

/**
 * Rasterize the window's latest submitted DisplayList into a caller-provided
 * RGBA8 buffer (size >= width * height * 4) for headless vlmkit visual diffing.
 * Returns number of bytes written on success, or negative error code.
 */
int32_t emoon_gpui_window_capture_rgba(
    EmoonWindowHandle win,
    uint8_t* out_rgba,
    size_t out_len);

/** Register an RGBA8 image buffer and return a non-zero image_id for EMOON_DRAW_IMAGE. */
uint32_t emoon_gpui_image_register(
    const uint8_t* rgba_ptr,
    size_t rgba_len,
    uint32_t width,
    uint32_t height);

/** Thread-safe wakeup from Node/libuv thread to GPUI OS main thread. */
int32_t emoon_gpui_wakeup(void);
uint64_t emoon_gpui_wakeup_count(void);

/** Clipboard & nativeTheme queries. */
int32_t emoon_gpui_clipboard_write(const uint8_t* ptr, size_t len);
int32_t emoon_gpui_native_theme_is_dark(void);

/** Write active backend name ("headless-rgba8" or "zed-gpui") into out_buf. Returns bytes written or negative error. */
int32_t emoon_gpui_backend_name(uint8_t* out_buf, size_t out_len);

#ifdef __cplusplus
}
#endif

#endif /* EMOON_GPUI_FFI_H */
