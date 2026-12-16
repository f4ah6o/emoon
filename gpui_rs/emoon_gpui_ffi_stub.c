#include <moonbit.h>
#include <stdint.h>
#include "emoon_gpui_ffi.h"

int32_t emoon_mbt_gpui_init(void) {
  return emoon_gpui_init();
}

int32_t emoon_mbt_gpui_init_native(int32_t native) {
  return emoon_gpui_init_native(native);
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
    int32_t count,
    moonbit_bytes_t text_pool,
    int32_t text_pool_len) {
  return emoon_gpui_window_submit_display_list(
      win,
      (const EmoonDrawCmd*)cmds_buf,
      (size_t)count,
      (const uint8_t*)text_pool,
      (size_t)text_pool_len);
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

int32_t emoon_mbt_gpui_window_capture_rgba(
    uint64_t win,
    moonbit_bytes_t out_rgba,
    int32_t out_len) {
  return emoon_gpui_window_capture_rgba(win, (uint8_t*)out_rgba, (size_t)out_len);
}

uint32_t emoon_mbt_gpui_image_register(
    moonbit_bytes_t rgba,
    int32_t rgba_len,
    uint32_t width,
    uint32_t height) {
  return emoon_gpui_image_register((const uint8_t*)rgba, (size_t)rgba_len, width, height);
}

int32_t emoon_mbt_gpui_backend_name(moonbit_bytes_t out_buf, int32_t out_len) {
  return emoon_gpui_backend_name((uint8_t*)out_buf, (size_t)out_len);
}

int32_t emoon_mbt_gpui_window_set_visible(uint64_t win, int32_t visible) {
  return emoon_gpui_window_set_visible(win, visible);
}

int32_t emoon_mbt_gpui_poll_event(void) {
  return emoon_gpui_poll_event();
}

uint64_t emoon_mbt_gpui_event_window(void) {
  return emoon_gpui_event_window();
}

int32_t emoon_mbt_gpui_event_kind(void) {
  return emoon_gpui_event_kind();
}

double emoon_mbt_gpui_event_x(void) {
  return emoon_gpui_event_x();
}

double emoon_mbt_gpui_event_y(void) {
  return emoon_gpui_event_y();
}

int32_t emoon_mbt_gpui_event_button(void) {
  return emoon_gpui_event_button();
}
