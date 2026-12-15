#include <moonbit.h>
#include <stdint.h>
#include "emoon_gpui_ffi.h"

int32_t emoon_mbt_gpui_init(void) {
  return emoon_gpui_init();
}

int32_t emoon_mbt_gpui_shutdown(void) {
  return emoon_gpui_shutdown();
}

uint64_t emoon_mbt_gpui_window_create(
    moonbit_bytes_t title,
    int32_t title_len,
    double width,
    double height) {
  return emoon_gpui_window_create((const uint8_t*)title, (size_t)title_len, width, height);
}

int32_t emoon_mbt_gpui_window_destroy(uint64_t win) {
  return emoon_gpui_window_destroy(win);
}

int32_t emoon_mbt_gpui_window_set_title(
    uint64_t win,
    moonbit_bytes_t title,
    int32_t title_len) {
  return emoon_gpui_window_set_title(win, (const uint8_t*)title, (size_t)title_len);
}

int32_t emoon_mbt_gpui_wakeup(void) {
  return emoon_gpui_wakeup();
}

uint64_t emoon_mbt_gpui_wakeup_count(void) {
  return emoon_gpui_wakeup_count();
}

int32_t emoon_mbt_gpui_clipboard_write(moonbit_bytes_t data, int32_t len) {
  return emoon_gpui_clipboard_write((const uint8_t*)data, (size_t)len);
}

int32_t emoon_mbt_gpui_native_theme_is_dark(void) {
  return emoon_gpui_native_theme_is_dark();
}

int32_t emoon_mbt_gpui_window_submit_display_list(
    uint64_t win,
    moonbit_bytes_t cmds_buf,
    int32_t count) {
  return emoon_gpui_window_submit_display_list(
      win, (const EmoonDrawCmd*)cmds_buf, (size_t)count);
}

int32_t emoon_mbt_gpui_window_set_ime_state(
    uint64_t win,
    int32_t composing,
    double cursor_x,
    double cursor_y,
    double cursor_h) {
  EmoonImeState st = {
      composing, (float)cursor_x, (float)cursor_y, (float)cursor_h};
  return emoon_gpui_window_set_ime_state(win, &st);
}
