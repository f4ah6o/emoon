#import <AppKit/AppKit.h>
#include "emoon_gpui_ffi.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

// A disposable process creates and destroys only its own window. All input
// goes directly to that window's view, not to the macOS global event queue.
int main(void) {
    @autoreleasepool {
        assert(emoon_gpui_init_native(1) == 0);
        uint8_t backend[32] = {0};
        assert(emoon_gpui_backend_name(backend, sizeof backend) > 0);
        assert(strcmp((char *)backend, "appkit-rgba8") == 0);
        const char *name = "emoon AppKit smoke";
        uint64_t id = emoon_gpui_window_create((const uint8_t *)name, strlen(name), 96, 64);
        assert(id != 0);
        NSWindow *window = nil;
        for (NSWindow *candidate in NSApp.windows) {
            if ([candidate.title isEqualToString:@"emoon AppKit smoke"]) window = candidate;
        }
        assert(window != nil);
        assert(emoon_gpui_window_set_visible(id, 1) == 0 && window.isVisible);
        EmoonDrawCmd cmd = {.op=EMOON_DRAW_FILL_RECT, .w=96, .h=64, .rgba=0xf42018ff};
        assert(emoon_gpui_window_submit_display_list(id, &cmd, 1, NULL, 0) == 0);
        NSView *view = window.contentView;
        NSBitmapImageRep *snapshot = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
        [view cacheDisplayInRect:view.bounds toBitmapImageRep:snapshot];
        NSColor *pixel = [[snapshot colorAtX:48 y:32] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        assert(pixel.redComponent > .70 && pixel.greenComponent < .35 && pixel.blueComponent < .35);
        NSPoint click = [view convertPoint:NSMakePoint(8, 12) toView:nil];
        NSEvent *event = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:click modifierFlags:0
                  timestamp:0 windowNumber:window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
        [view mouseDown:event];
        assert(emoon_gpui_poll_event() == 1 && emoon_gpui_event_kind() == 1 && emoon_gpui_event_window() == id);
        assert(emoon_gpui_event_x() == 8 && emoon_gpui_event_y() == 12);
        assert(![window.delegate windowShouldClose:window]);
        assert(emoon_gpui_poll_event() == 1 && emoon_gpui_event_kind() == 4);
        assert(emoon_gpui_window_set_visible(id, 0) == 0 && !window.isVisible);
        assert(emoon_gpui_window_destroy(id) == 0);
        assert(emoon_gpui_shutdown() == 0);
        puts("AppKit SMOKE PASS: real window, RGBA, local pointer, close, hide and teardown");
        return 0;
    }
}
