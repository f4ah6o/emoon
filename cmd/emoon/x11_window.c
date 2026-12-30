// GPUI owns the X connection and does not publish native handles. Bind a
// freshly created top-level client to its logical ID without depending on
// its title, geometry, focus or stacking order. Use checked XCB requests on
// a separate connection; losing a window must not install an Xlib error
// handler or abort the application. A reparented/ambiguous client is never
// guessed. No-op binding failures are surfaced if moveTop is requested.
#include <stdint.h>

#if defined(__linux__)
#include <ctype.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <xcb/xcb.h>

static int has_non_empty_display(void) {
  const char *display = getenv("DISPLAY");
  if (!display) return 0;
  for (const unsigned char *p = (const unsigned char *)display; *p; p++) {
    if (!isspace(*p)) return 1;
  }
  return 0;
}

static xcb_atom_t window_atom(xcb_connection_t *c, const char *name) {
  xcb_intern_atom_reply_t *r = xcb_intern_atom_reply(
      c, xcb_intern_atom(c, 0, (uint16_t)strlen(name), name), NULL);
  xcb_atom_t atom = r ? r->atom : XCB_ATOM_NONE;
  free(r);
  return atom;
}

static int window_cardinal(xcb_connection_t *c, xcb_window_t w, xcb_atom_t atom,
                           uint32_t *out) {
  xcb_get_property_reply_t *r = xcb_get_property_reply(
      c, xcb_get_property(c, 0, w, atom, XCB_ATOM_CARDINAL, 0, 1), NULL);
  if (!r) return -1;
  int result = r->type == XCB_ATOM_NONE ? 0 : -1;
  if (r->type == XCB_ATOM_CARDINAL && r->format == 32 &&
      !r->bytes_after && xcb_get_property_value_length(r) == 4) {
    memcpy(out, xcb_get_property_value(r), 4);
    result = 1;
  }
  free(r);
  return result;
}

static int bind_or_raise(xcb_connection_t *c, int screen, uint32_t id, int raise) {
  xcb_screen_iterator_t screens = xcb_setup_roots_iterator(xcb_get_setup(c));
  while (screen-- > 0 && screens.rem) xcb_screen_next(&screens);
  if (!screens.rem) return -1;
  const xcb_atom_t pid = window_atom(c, "_NET_WM_PID");
  const xcb_atom_t key = window_atom(c, "_EMOON_BROWSER_WINDOW_ID");
  if (!pid || !key) return -1;
  xcb_query_tree_reply_t *tree = xcb_query_tree_reply(
      c, xcb_query_tree(c, screens.data->root), NULL);
  if (!tree) return -1;
  const xcb_window_t *children = xcb_query_tree_children(tree);
  const int count = xcb_query_tree_children_length(tree);
  xcb_window_t target = XCB_WINDOW_NONE;
  for (int i = 0; i < count; i++) {
    uint32_t owner = 0, bound = 0;
    if (window_cardinal(c, children[i], pid, &owner) != 1 || owner != (uint32_t)getpid()) continue;
    const int exists = window_cardinal(c, children[i], key, &bound);
    if (raise ? (exists != 1 || bound != id) : exists != 0) continue;
    if (target) { target = XCB_WINDOW_NONE; break; }
    target = children[i];
  }
  free(tree);
  if (!target) return -1;
  const uint32_t above = XCB_STACK_MODE_ABOVE;
  const xcb_void_cookie_t request = raise
      ? xcb_configure_window_checked(c, target, XCB_CONFIG_WINDOW_STACK_MODE, &above)
      : xcb_change_property_checked(c, XCB_PROP_MODE_REPLACE, target, key,
                                    XCB_ATOM_CARDINAL, 32, 1, &id);
  xcb_generic_error_t *error = xcb_request_check(c, request);
  const int result = error || xcb_connection_has_error(c) ? -1 : 0;
  free(error);
  return result;
}
#endif

int32_t emoon_x11_window_action(int32_t id, int32_t raise) {
#if defined(__linux__)
  if (id <= 0 || !has_non_empty_display()) return -1;
  int screen = 0;
  xcb_connection_t *c = xcb_connect(NULL, &screen);
  if (!c) return -1;
  const int result = xcb_connection_has_error(c) ? -1 :
      bind_or_raise(c, screen, (uint32_t)id, raise);
  xcb_disconnect(c);
  return result;
#else
  (void)id;
  (void)raise;
  return -1;
#endif
}
