#import <AppKit/AppKit.h>
#include <math.h>
#include <stdint.h>
#include <string.h>

typedef struct { uint64_t window_id; int32_t kind; double x, y; int32_t button; } EmoonEvent;
static EmoonEvent queue[256];
static size_t first, count;
static BOOL launched;
static NSMutableDictionary<NSNumber *, NSWindow *> *windows;

static void push(EmoonEvent event) {
    if (count == 256) return;
    queue[(first + count++) % 256] = event;
}

// This view runs only on the process main thread. Never call back into Rust
// from an AppKit callback: its backend lock is held by the polling caller.
@interface EmoonView : NSView <NSWindowDelegate>
@property uint64_t emoonId;
@property(strong) NSBitmapImageRep *bitmap;
@end

@implementation EmoonView
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { (void)event; return YES; }
- (void)drawRect:(NSRect)dirtyRect {
    if (self.bitmap) {
        [self.bitmap drawInRect:self.bounds fromRect:NSMakeRect(0, 0, self.bitmap.size.width, self.bitmap.size.height)
                    operation:NSCompositingOperationCopy fraction:1.0
              respectFlipped:YES hints:nil];
    } else {
        [[NSColor windowBackgroundColor] setFill];
        NSRectFill(dirtyRect);
    }
}
- (void)mouseDown:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    if (NSPointInRect(p, self.bounds)) push((EmoonEvent){self.emoonId, 1, p.x, p.y, 1});
}
- (void)keyDown:(NSEvent *)event {
    NSEventModifierFlags mods = event.modifierFlags;
    NSString *raw = event.characters;
    if ((mods & NSEventModifierFlagCommand) &&
        !(mods & (NSEventModifierFlagShift | NSEventModifierFlagControl | NSEventModifierFlagOption)) &&
        [[event.charactersIgnoringModifiers lowercaseString] isEqualToString:@"q"]) {
        push((EmoonEvent){self.emoonId, 7, 0, 0, 0});
        return;
    }
    if (raw.length != 1 || (mods & (NSEventModifierFlagCommand | NSEventModifierFlagControl))) return;
    int32_t key = [raw characterAtIndex:0];
    switch (key) {
        case 0x7f: key = 0xff08; break;
        case 0x09: key = 0xff09; break;
        case 0x03: case 0x0a: case 0x0d: key = 0xff0d; break;
        case 0x1b: key = 0xff1b; break;
        case NSHomeFunctionKey: key = 0xff50; break;
        case NSLeftArrowFunctionKey: key = 0xff51; break;
        case NSUpArrowFunctionKey: key = 0xff52; break;
        case NSRightArrowFunctionKey: key = 0xff53; break;
        case NSDownArrowFunctionKey: key = 0xff54; break;
        case NSEndFunctionKey: key = 0xff57; break;
        case NSDeleteFunctionKey: key = 0xffff; break;
        default: if (key < 32 || key > 126) return;
    }
    push((EmoonEvent){self.emoonId, 3, 0, 0, key});
}
- (BOOL)windowShouldClose:(NSWindow *)sender {
    (void)sender;
    push((EmoonEvent){self.emoonId, 4, 0, 0, 0});
    return NO; // Main owns the window and may cancel the close.
}
@end

static NSString *title_string(const uint8_t *bytes, size_t n) {
    return [[NSString alloc] initWithBytes:bytes length:n encoding:NSUTF8StringEncoding] ?: @"emoon";
}

int emoon_appkit_init(void) {
    if (![NSThread isMainThread]) return 0;
    @autoreleasepool {
        if (!windows) {
            [NSApplication sharedApplication];
            if (NSApp == nil) return 0;
            if (!launched) {
                [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
                [NSApp finishLaunching];
                launched = YES;
            }
            windows = [NSMutableDictionary dictionary];
        }
        return NSApp != nil;
    }
}

int emoon_appkit_is_main_thread(void) {
    return [NSThread isMainThread];
}

void emoon_appkit_shutdown(void) {
    if (![NSThread isMainThread]) return;
    @autoreleasepool {
        for (NSWindow *window in windows.allValues) {
            window.delegate = nil;
            [window orderOut:nil];
            [window close];
        }
        windows = nil;
        first = count = 0;
        memset(queue, 0, sizeof queue);
    }
}

void emoon_appkit_create(uint64_t id, const uint8_t *title, size_t n, double w, double h) {
    if (![NSThread isMainThread] || !windows || !isfinite(w) || !isfinite(h) || w < 1 || h < 1 || w > 8192 || h > 8192) return;
    @autoreleasepool {
        NSRect rect = NSMakeRect(0, 0, w, h);
        NSWindow *window = [[NSWindow alloc] initWithContentRect:rect
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
                  backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        EmoonView *view = [[EmoonView alloc] initWithFrame:rect];
        view.emoonId = id;
        window.contentView = view;
        window.delegate = view;
        window.title = title_string(title, n);
        [window makeFirstResponder:view];
        [window center];
        windows[@(id)] = window;
    }
}

void emoon_appkit_destroy(uint64_t id) {
    if (![NSThread isMainThread]) return;
    @autoreleasepool {
        NSWindow *window = windows[@(id)];
        window.delegate = nil;
        [window close];
        [windows removeObjectForKey:@(id)];
    }
}

void emoon_appkit_title(uint64_t id, const uint8_t *title, size_t n) {
    if (![NSThread isMainThread]) return;
    @autoreleasepool { windows[@(id)].title = title_string(title, n); }
}

void emoon_appkit_visible(uint64_t id, int visible) {
    if (![NSThread isMainThread]) return;
    @autoreleasepool {
        NSWindow *window = windows[@(id)];
        if (visible) [window makeKeyAndOrderFront:nil];
        else [window orderOut:nil];
    }
}

void emoon_appkit_present(uint64_t id, const uint8_t *rgba, size_t width, size_t height) {
    if (![NSThread isMainThread] || !width || !height || width > 8192 || height > 8192) return;
    @autoreleasepool {
        EmoonView *view = (EmoonView *)windows[@(id)].contentView;
        if (!view) return;
        if (view.bitmap.pixelsWide != (NSInteger)width || view.bitmap.pixelsHigh != (NSInteger)height) {
            NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                pixelsWide:(NSInteger)width pixelsHigh:(NSInteger)height bitsPerSample:8 samplesPerPixel:4
                hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
                bitmapFormat:NSBitmapFormatAlphaNonpremultiplied bytesPerRow:(NSInteger)(width * 4) bitsPerPixel:32];
            // The raster engine supplies sRGB bytes: attach the space without
            // transforming as though they had been authored in device RGB.
            view.bitmap = [bitmap bitmapImageRepByRetaggingWithColorSpace:NSColorSpace.sRGBColorSpace];
        }
        if (view.bitmap.bitmapData) {
            memcpy(view.bitmap.bitmapData, rgba, width * height * 4);
            view.needsDisplay = YES;
        }
    }
}

int emoon_appkit_poll(EmoonEvent *event) {
    if (![NSThread isMainThread] || !windows) return 0;
    @autoreleasepool {
        for (unsigned i = 0; !count && i < 16; ++i) {
            NSEvent *next = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:[NSDate distantPast]
                inMode:NSDefaultRunLoopMode dequeue:YES];
            if (!next) break;
            [NSApp sendEvent:next];
        }
        [NSApp updateWindows];
        while (count) {
            EmoonEvent next = queue[first];
            first = (first + 1) % 256;
            --count;
            if (!windows[@(next.window_id)]) continue;
            *event = next;
            return 1;
        }
        return 0;
    }
}
