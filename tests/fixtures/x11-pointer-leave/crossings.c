#define _POSIX_C_SOURCE 200809L
#include <X11/Xlib.h>
#include <assert.h>
#include <stdio.h>
#include <string.h>
#ifndef EMOON_TEST_RAW_XLIB
#include "../../../script/x11_pointer_leave.h"
#else
#define EMOON_X11_LEAVE_BASE (-16777216)
#endif

struct observed {
  int leaves_a, leaves_b, raw_inferior, raw_grab, raw_synthetic, enter_b;
  int last_leave_x, last_leave_y;
  int first_leave_a, first_enter_b;
};

static struct observed collect(Display *d, Window a, Window b) {
  struct observed seen = {0};
  int serial = 0;
  XSync(d, False);
  while (XPending(d)) {
    XEvent e;
    XNextEvent(d, &e);
    serial++;
    if (e.type == MotionNotify && e.xmotion.x >= EMOON_X11_LEAVE_BASE - 32768 &&
        e.xmotion.x <= EMOON_X11_LEAVE_BASE + 32767) {
      if (e.xmotion.window == a) {
        ++seen.leaves_a;
        if (!seen.first_leave_a) seen.first_leave_a = serial;
      }
      if (e.xmotion.window == b) ++seen.leaves_b;
      seen.last_leave_x = e.xmotion.x - EMOON_X11_LEAVE_BASE;
      seen.last_leave_y = e.xmotion.y;
      printf("marker window=%s x=%d y=%d state=%u\n", e.xmotion.window == a ? "A" : "B", seen.last_leave_x, seen.last_leave_y, e.xmotion.state);
    } else if (e.type == LeaveNotify) {
      printf("raw-leave window=%s mode=%d detail=%d x=%d y=%d synthetic=%d\n", e.xcrossing.window == a ? "A" : "B", e.xcrossing.mode, e.xcrossing.detail, e.xcrossing.x, e.xcrossing.y, e.xcrossing.send_event);
      if (e.xcrossing.detail == NotifyInferior) ++seen.raw_inferior;
      if (e.xcrossing.mode == NotifyGrab || e.xcrossing.mode == NotifyUngrab) ++seen.raw_grab;
      if (e.xcrossing.send_event) ++seen.raw_synthetic;
    } else if (e.type == EnterNotify && e.xcrossing.window == b) {
      ++seen.enter_b;
      if (!seen.first_enter_b) seen.first_enter_b = serial;
    }
  }
  return seen;
}
static void move(Display *d, Window root, int x, int y) {
  XWarpPointer(d, None, root, 0, 0, 0, 0, x, y);
}
static Window make_window(Display *d, Window root, int x, int y, int w, int h) {
  Window win = XCreateSimpleWindow(d, root, x, y, w, h, 0, 0, 0xffffff);
  XSelectInput(d, win, EnterWindowMask | LeaveWindowMask | PointerMotionMask);
  XMapWindow(d, win);
  return win;
}
int main(void) {
  Display *d = XOpenDisplay(NULL);
  if (!d) { fputs("XOpenDisplay failed\n", stderr); return 2; }
  Window root = DefaultRootWindow(d);
  move(d, root, 800, 600);
  Window a = make_window(d, root, 100, 100, 240, 200);
  Window b = make_window(d, root, 400, 100, 200, 180);
  (void)collect(d,a,b);
  move(d,root,120,120); (void)collect(d,a,b);
  move(d,root,800,600);
  struct observed desktop=collect(d,a,b);
  if (desktop.leaves_a != 1 || desktop.last_leave_x != 700 || desktop.last_leave_y != 500) {
    fprintf(stderr,"A->desktop expected one marker at (700,500), got %d (%d,%d)\n",desktop.leaves_a,desktop.last_leave_x,desktop.last_leave_y);
    return 1;
  }
  move(d,root,120,120); (void)collect(d,a,b);
  move(d,root,420,120);
  struct observed across=collect(d,a,b);
  assert(across.leaves_a==1 && across.enter_b && across.first_leave_a < across.first_enter_b);
  move(d,root,120,120); (void)collect(d,a,b);
  Window child=make_window(d,a,50,50,60,60); (void)collect(d,a,b);
  move(d,root,165,165);
  struct observed inferior=collect(d,a,b);
  assert(inferior.leaves_a==0 && inferior.raw_inferior>0);
  XDestroyWindow(d,child); (void)collect(d,a,b);
  move(d,root,120,120); (void)collect(d,a,b);
  XEvent synthetic={0};
  synthetic.xcrossing.type=LeaveNotify; synthetic.xcrossing.display=d; synthetic.xcrossing.window=a;
  synthetic.xcrossing.root=root; synthetic.xcrossing.mode=NotifyNormal;
  synthetic.xcrossing.detail=NotifyNonlinear; synthetic.xcrossing.x=20; synthetic.xcrossing.y=20;
  XSendEvent(d,a,False,LeaveWindowMask,&synthetic);
  struct observed spoof=collect(d,a,b);
  assert(spoof.leaves_a==0 && spoof.raw_synthetic==1);
  assert(XGrabPointer(d,a,True,EnterWindowMask|LeaveWindowMask|PointerMotionMask,GrabModeAsync,GrabModeAsync,None,None,CurrentTime)==GrabSuccess);
  struct observed grabbed=collect(d,a,b); assert(grabbed.leaves_a==0);
  XUngrabPointer(d,CurrentTime);
  struct observed ungrabbed=collect(d,a,b); assert(ungrabbed.leaves_a==0);
  /* Occlusion by B can generate a genuine leave while the local position
     is still within A. The explicit carrier must not be inferred by bounds. */
  move(d,root,160,160); (void)collect(d,a,b);
  XMoveWindow(d,b,140,140); XRaiseWindow(d,b);
  struct observed occlusion=collect(d,a,b);
  assert(occlusion.leaves_a==1 && occlusion.last_leave_x==60 && occlusion.last_leave_y==60);
  XCloseDisplay(d);
  puts("PASS X11 desktop crossing, A->B order, inferior, synthetic, grab/ungrab and inside-bounds occlusion");
  return 0;
}
