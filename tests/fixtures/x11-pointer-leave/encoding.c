#define _POSIX_C_SOURCE 200809L
#include "../../../script/x11_pointer_leave.h"
#include <assert.h>
#include <string.h>
#include <stdio.h>

static XEvent crossing(void) {
  XEvent e = {0};
  e.xcrossing.type = LeaveNotify;
  e.xcrossing.serial = 42;
  e.xcrossing.window = 123;
  e.xcrossing.root = 456;
  e.xcrossing.subwindow = 789;
  e.xcrossing.time = 1001;
  e.xcrossing.x = 50;
  e.xcrossing.y = -2;
  e.xcrossing.x_root = 80;
  e.xcrossing.y_root = 100;
  e.xcrossing.state = ShiftMask;
  e.xcrossing.mode = NotifyNormal;
  e.xcrossing.detail = NotifyNonlinear;
  e.xcrossing.same_screen = True;
  return e;
}

static void unchanged(XEvent e) {
  XEvent old = e;
  emoon_x11_adapt_leave(&e);
  assert(memcmp(&old, &e, sizeof(e)) == 0);
}
int main(void) {
  XEvent e = crossing();
  emoon_x11_adapt_leave(&e);
  assert(e.type == MotionNotify && e.xmotion.window == 123 &&
    e.xmotion.root == 456 && e.xmotion.subwindow == 789 &&
    e.xmotion.serial == 42 && e.xmotion.time == 1001 &&
    e.xmotion.x == EMOON_X11_LEAVE_BASE + 50 && e.xmotion.y == -2 &&
    e.xmotion.x_root == 80 && e.xmotion.y_root == 100 &&
    e.xmotion.state == ShiftMask && e.xmotion.same_screen);
  unchanged(e); // marker is never adapted twice
  e = crossing(); e.xcrossing.detail = NotifyInferior; unchanged(e);
  e = crossing(); e.xcrossing.mode = NotifyGrab; unchanged(e);
  e = crossing(); e.xcrossing.mode = NotifyUngrab; unchanged(e);
  e = crossing(); e.xcrossing.send_event = True; unchanged(e);
  e = crossing(); e.xcrossing.x = 32768; unchanged(e);
  e = crossing(); e.xcrossing.y = -32769; unchanged(e);
  e = crossing(); e.type = EnterNotify; unchanged(e);
  e = crossing(); e.type = SelectionNotify; unchanged(e);
  e = crossing(); e.xcrossing.detail = NotifyVirtual; e.xcrossing.x = -32768;
  emoon_x11_adapt_leave(&e); assert(e.xmotion.x == EMOON_X11_LEAVE_BASE - 32768);
  puts("native crossing carrier encoding and 9 unchanged cases PASS");
  return 0;
}
