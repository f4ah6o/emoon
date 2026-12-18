// Print on-screen CoreGraphics window metadata for a target PID. Used only as
// test evidence that the emoon AppKit window reached WindowServer.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
  @autoreleasepool {
    if (argc != 2) {
      fprintf(stderr, "usage: macos_window_probe <pid>\n");
      return 2;
    }
    pid_t target = (pid_t)strtol(argv[1], NULL, 10);
    if (target <= 0) {
      fprintf(stderr, "invalid pid\n");
      return 2;
    }
    CFArrayRef windows = CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
        kCGNullWindowID);
    if (windows == NULL) {
      fprintf(stderr, "CGWindowListCopyWindowInfo returned NULL\n");
      return 1;
    }
    NSArray *array = (__bridge NSArray *)windows;
    for (NSDictionary *window in array) {
      NSNumber *ownerPid = [window objectForKey:(id)kCGWindowOwnerPID];
      if (ownerPid == nil || ownerPid.intValue != target) continue;
      NSNumber *layer = [window objectForKey:(id)kCGWindowLayer];
      NSNumber *onScreen = [window objectForKey:(id)kCGWindowIsOnscreen];
      NSDictionary *bounds = [window objectForKey:(id)kCGWindowBounds];
      double width = bounds == nil ? 0 : [[bounds objectForKey:@"Width"] doubleValue];
      double height = bounds == nil ? 0 : [[bounds objectForKey:@"Height"] doubleValue];
      NSString *owner = [window objectForKey:(id)kCGWindowOwnerName] ?: @"";
      NSString *name = [window objectForKey:(id)kCGWindowName] ?: @"";
      printf("pid=%d layer=%d onscreen=%d width=%.1f height=%.1f owner=%s name=%s\n",
             target, layer == nil ? -1 : layer.intValue,
             onScreen == nil ? 0 : onScreen.intValue,
             width, height, owner.UTF8String, name.UTF8String);
    }
    CFRelease(windows);
  }
  return 0;
}
