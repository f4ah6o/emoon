#ifndef EMOON_X11_POINTER_LEAVE_H
#define EMOON_X11_POINTER_LEAVE_H
/* Force-included only for emoon's build of the GPUI X11 backend. Match
 * the backend's own feature-test macro before Xlib includes libc headers. */
#ifndef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif
#include <X11/Xlib.h>

/* The X11 protocol uses signed 16-bit window-relative coordinates. GPUI's
 * existing motion transport stores the Xlib int coordinate in a Double
 * without scaling. Reserve an impossible range for actual LeaveNotify,
 * preserving the original coordinate and window via the usual event queue.
 * Keep the base/range synchronized with electron_v2/electron_api.mbt. */
#define EMOON_X11_LEAVE_BASE (-16777216)

static inline void emoon_x11_adapt_leave(XEvent *event) {
  if (event->type != LeaveNotify) return;
  const XCrossingEvent crossing = event->xcrossing;
  if (crossing.send_event || crossing.mode != NotifyNormal ||
      crossing.detail == NotifyInferior ||
      crossing.x < -32768 || crossing.x > 32767 ||
      crossing.y < -32768 || crossing.y > 32767) return;

  /* GPUI's own handle_event will resolve the original XID to its active
   * logical window. No title/PID lookup, secondary X connection, or requeue. */
  XEvent motion = {0};
  motion.xmotion.type = MotionNotify;
  motion.xmotion.serial = crossing.serial;
  motion.xmotion.send_event = crossing.send_event;
  motion.xmotion.display = crossing.display;
  motion.xmotion.window = crossing.window;
  motion.xmotion.root = crossing.root;
  motion.xmotion.subwindow = crossing.subwindow;
  motion.xmotion.time = crossing.time;
  motion.xmotion.x = EMOON_X11_LEAVE_BASE + crossing.x;
  motion.xmotion.y = crossing.y;
  motion.xmotion.x_root = crossing.x_root;
  motion.xmotion.y_root = crossing.y_root;
  motion.xmotion.state = crossing.state;
  motion.xmotion.is_hint = NotifyNormal;
  motion.xmotion.same_screen = crossing.same_screen;
  *event = motion;
}

static inline int emoon_x11_next_event(Display *display, XEvent *event) {
  int result = XNextEvent(display, event);
  if (result == 0) emoon_x11_adapt_leave(event);
  return result;
}

/* Only references in the exact native backend compilation unit are rewritten.
 * The synchronous selection predicate still consumes only clipboard events. */
#define XNextEvent emoon_x11_next_event
#endif
