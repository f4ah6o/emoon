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
  EMOON_DRAW_TEXT = 5
} EmoonDrawOp;

typedef struct EmoonDrawCmd {
  int32_t op;
  float x;
  float y;
  float w;
  float h;
  uint32_t rgba;
  float radius;
  float border_width;
} EmoonDrawCmd;

typedef struct EmoonImeState {
  int32_t composing;
  float cursor_x;
  float cursor_y;
  float cursor_h;
} EmoonImeState;

int32_t emoon_gpui_init(void);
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
    size_t count);
int32_t emoon_gpui_window_set_ime_state(
    EmoonWindowHandle win,
    const EmoonImeState* state);

/** Thread-safe wakeup from Node/libuv thread to GPUI OS main thread. */
int32_t emoon_gpui_wakeup(void);
uint64_t emoon_gpui_wakeup_count(void);

/** Clipboard & nativeTheme queries. */
int32_t emoon_gpui_clipboard_write(const uint8_t* ptr, size_t len);
int32_t emoon_gpui_native_theme_is_dark(void);

#ifdef __cplusplus
}
#endif

#endif /* EMOON_GPUI_FFI_H */
