// A window on a Mac: shows pictures, and says what the person did with their hands. What that means is decided in
// Blood. AppKit wants the main thread, which sits in `kiln_window_run`. Every other call comes from the thread that
// makes the pictures, and none of them waits for the main one except `kiln_window_shot`.
#import <Accelerate/Accelerate.h>
#import <IOSurface/IOSurfaceObjC.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <dlfcn.h>
#include <stdatomic.h>
#include "window.h"

static int32_t fail(uint8_t *err, size_t cap, NSString *what) {
    const char *s = what.UTF8String;
    size_t n = strlen(s) < cap ? strlen(s) : cap;
    memcpy(err, s, n);
    if (n < cap) memset(err + n, 0, cap - n);
    return -1;
}

NSString *text_of(const uint8_t *s, size_t n) { return [[NSString alloc] initWithBytes:s length:n encoding:NSUTF8StringEncoding] ?: @""; }

// ---- What happened, waiting to be asked for.

static NSCondition *bell;
static const int MOST = 1024;
static Deed waiting[MOST];
static int waits;
// The words that some of them come with, by when they came, and those of the last one that was asked for.
static NSMutableArray<NSString *> *spoken;
static NSData *heard;

// Movements of one kind add up, so a slow picture never leaves a queue of old ones behind.
void happened_to(uint32_t kind, uint32_t held, float x, float y, float dx, float dy) {
    [bell lock];
    Deed *last = waits ? &waiting[waits - 1] : NULL, now = {kind, held, x, y, dx, dy};
    BOOL same = last && last->kind == kind && last->held == held;
    if (same && (kind == SIZE || kind == SEEK || kind == SEEN || ((kind == SET || (kind == SUN && held >= 2) || (kind == KEY && held == 2) || (kind == SHOT && (held == TRIM_SHOT || held == FADE_SHOT)) || (kind == TITLING && (held == MOVE_TITLE || held == TITLE_SIZE))) && last->dy == 0) || (kind == KEY && held == 3))) *last = now;
    else if (same && last->x == x && last->y == y && kind >= TURN && kind <= NEARER) last->dx += dx, last->dy += dy;
    // Every bit of a line that someone draws counts.
    else if (same && kind == DRAG && !writing()) last->x = x, last->y = y, last->dx += dx, last->dy += dy;
    else if (waits < MOST) waiting[waits++] = now;
    else if (kind == CLOSED || kind == RELEASE) *last = now;
    [bell signal];
    [bell unlock];
}
void happened(uint32_t kind, float x, float y, float dx, float dy) { happened_to(kind, 0, x, y, dx, dy); }

void said(uint32_t kind, NSString *words, float x, float y, float dy) { told((Deed){kind, 0, x, y, 0, dy}, words); }
void said_of(uint32_t kind, uint32_t held, NSString *words) { told((Deed){kind, held, 0, 0, 0, 0}, words); }
static NSString *first_line(NSString *s) { return [s componentsSeparatedByString:@"\n"][0]; }
void told(Deed d, NSString *words) {
    [bell lock];
    Deed *last = waits ? &waiting[waits - 1] : NULL;
    // What is still on its way takes the place of what it was a moment ago.
    if (last && last->kind == d.kind && last->held == d.held && last->dy == 0 && (d.kind == WORDS || (d.kind == TITLING && d.held == TITLE_WORDS) || (d.kind == FIELD && [first_line(spoken.lastObject) isEqual:first_line(words)]))) {
        *last = d;
        spoken[spoken.count - 1] = words;
    } else if (waits < MOST) {
        waiting[waits++] = d;
        [spoken addObject:words];
    }
    [bell signal];
    [bell unlock];
}
// All that are said rather than happen have to be here, or their words go to whatever is said next.
static BOOL speaks(uint32_t kind, uint32_t held) { return (kind == SOUND && held == 4) || (kind == SHOT && held == ADD_SHOT) || (kind == TITLING && (held == TITLE_WORDS || held == TITLE_PLACE)) || kind == OPEN || kind == RENAME || kind == SAY || kind == JOB || kind == COMPUTER || kind == SUBJECT || kind == FIELD || kind == WORDS || kind == HOLD || kind == ASK || kind == MODEL || kind == EFFORT; }

int32_t kiln_window_words(uint8_t *out, size_t n) {
    memcpy(out, heard.bytes, MIN(n, heard.length));
    return (int32_t)heard.length;
}

// Waits for `ms` at most. Gives 1 if there was something.
int32_t kiln_window_next(Deed *out, size_t n, uint32_t ms) {
    @autoreleasepool {
        [bell lock];
        if (!waits && ms) {
            NSDate *until = [NSDate dateWithTimeIntervalSinceNow:ms / 1000.0];
            while (!waits && [bell waitUntilDate:until]) {}
        }
        int32_t any = waits > 0 && n > 0;
        if (any) {
            out[0] = waiting[0];
            memmove(waiting, waiting + 1, --waits * sizeof(Deed));
            heard = nil;
            if (speaks(out[0].kind, out[0].held) && spoken.count) {
                heard = [spoken[0] dataUsingEncoding:NSUTF8StringEncoding];
                [spoken removeObjectAtIndex:0];
            }
        }
        [bell unlock];
        return any;
    }
}

// ---- The picture.

@interface Canvas : NSView
@end

@implementation Canvas {
    NSPoint from;
    BOOL dragged;
    // The keys that are down and fly.
    uint32_t held;
}
// Models, pictures, fonts and scenes can be dropped on it, once it belongs to the app.
static NSString *file_on(NSPasteboard *p) {
    NSURL *u = [NSURL URLFromPasteboard:p];
    return u.isFileURL && [@[@"glb", @"obj", @"json", @"svg", @"png", @"jpg", @"jpeg", @"ttf", @"otf", @"wav", @"mp3", @"m4a", @"aac", @"flac", @"aif", @"aiff", @"caf", @"ogg", @"opus", @"mp4", @"mov"] containsObject:u.pathExtension.lowercaseString] ? u.path : nil;
}
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)d { return file_on(d.draggingPasteboard) ? NSDragOperationCopy : NSDragOperationNone; }
- (BOOL)performDragOperation:(id<NSDraggingInfo>)d {
    NSPoint p = [self convertPoint:d.draggingLocation fromView:nil];
    NSString *f = file_on(d.draggingPasteboard);
    if (f) said(OPEN, f, p.x / self.bounds.size.width, p.y / self.bounds.size.height, 1);
    return f != nil;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)isAccessibilityElement { return YES; }
- (NSAccessibilityRole)accessibilityRole { return NSAccessibilityImageRole; }
- (NSString *)accessibilityLabel { return [NSString stringWithFormat:@"Picture of %@", self.window.title]; }

- (void)tellSize {
    NSSize s = [self convertSizeToBacking:self.bounds.size];
    happened(SIZE, s.width, fabs(s.height), self.window.backingScaleFactor, 0);
}
- (void)setFrameSize:(NSSize)s {
    [super setFrameSize:s];
    if (self.window) [self tellSize];
}
- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    if (self.window) [self tellSize];
}

// Places go from 0 to 1. Ways are in picture heights both, so that turning feels the same in all directions.
- (void)moved:(uint32_t)kind at:(NSPoint)p by:(NSSize)d {
    NSSize s = self.bounds.size;
    happened(kind, p.x / s.width, p.y / s.height, d.width / s.height, d.height / s.height);
}
- (NSPoint)spot:(NSEvent *)e { return [self convertPoint:e.locationInWindow fromView:nil]; }

- (void)resetCursorRects { if (writing()) [self addCursorRect:self.bounds cursor:NSCursor.crosshairCursor]; }

- (void)scrollWheel:(NSEvent *)e {
    // The picture stops where the fingers leave it, and doesn't glide on.
    if (e.momentumPhase != NSEventPhaseNone) return;
    hand_is(!e.hasPreciseScrollingDeltas);
    NSPoint p = [self spot:e];
    NSSize d = NSMakeSize(e.scrollingDeltaX, e.scrollingDeltaY);
    BOOL near = e.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl);
    if (!e.hasPreciseScrollingDeltas) [self moved:NEARER at:p by:NSMakeSize(0.08 * d.height * self.bounds.size.height, 0)];
    else if (near) [self moved:NEARER at:p by:NSMakeSize(d.height * 3, 0)];
    else [self moved:!held && e.modifierFlags & NSEventModifierFlagShift ? SLIDE : TURN at:p by:d];
}
- (void)magnifyWithEvent:(NSEvent *)e {
    hand_is(NO);
    NSPoint p = [self spot:e];
    happened(NEARER, p.x / self.bounds.size.width, p.y / self.bounds.size.height, log1p(fmax(e.magnification, -0.9)), 0);
}
- (void)smartMagnifyWithEvent:(NSEvent *)e { [self moved:GO_TO at:[self spot:e] by:NSZeroSize]; }

- (void)mouseDown:(NSEvent *)e {
    from = [self spot:e];
    dragged = NO;
    // Whoever was typing a number is done with it now.
    [self.window makeFirstResponder:self];
    fold_question();
    if (e.type == NSEventTypeLeftMouseDown) [self moved:PRESS at:from by:NSZeroSize];
}
- (void)rightMouseDown:(NSEvent *)e { [self mouseDown:e]; }
- (void)otherMouseDown:(NSEvent *)e { [self mouseDown:e]; }
- (void)mouseDragged:(NSEvent *)e {
    NSPoint p = [self spot:e];
    // A finger is never quite still when it taps.
    if (!dragged && hypot(p.x - from.x, p.y - from.y) < 3) return;
    dragged = YES;
    NSSize s = self.bounds.size;
    happened_to(DRAG, !!(e.modifierFlags & NSEventModifierFlagShift), p.x / s.width, p.y / s.height, (p.x - from.x) / s.height, (p.y - from.y) / s.height);
    from = p;
}
- (void)slide:(NSEvent *)e { [self moved:SLIDE at:from by:NSMakeSize(e.deltaX, e.deltaY)]; }
- (void)rightMouseDragged:(NSEvent *)e { [self slide:e]; }
- (void)otherMouseDragged:(NSEvent *)e { [self slide:e]; }
- (void)mouseUp:(NSEvent *)e { [self moved:dragged ? RELEASE : e.modifierFlags & NSEventModifierFlagOption ? SPOT : e.clickCount == 2 ? GO_TO : TAP at:[self spot:e] by:NSZeroSize]; }

- (void)fly:(uint32_t)now {
    // Going faster is nothing by itself.
    if (!(now & ~KEY_FAST)) now = 0;
    if (now == held) return;
    held = now;
    happened_to(FLY, held, 0, 0, 0, 0);
    light_keys(held);
}
- (BOOL)resignFirstResponder {
    [self fly:0];
    return [super resignFirstResponder];
}
- (void)keyUp:(NSEvent *)e {
    uint32_t bit = key_bit(e.keyCode);
    if (bit) [self fly:held & ~bit];
    else [super keyUp:e];
}
- (void)flagsChanged:(NSEvent *)e {
    // Nobody says when a key goes up while ⌘ is down.
    if (e.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption)) [self fly:0];
    else if (held) [self fly:e.modifierFlags & NSEventModifierFlagShift ? held | KEY_FAST : held & ~KEY_FAST];
    [super flagsChanged:e];
}

- (void)keyDown:(NSEvent *)e {
    uint32_t bit = e.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption) || writing() ? 0 : key_bit(e.keyCode);
    // Arrows look around while one flies, and go around things otherwise.
    if (bit & KEYS_MOVING || (bit && held)) {
        if (!e.isARepeat) [self fly:held | bit | (e.modifierFlags & NSEventModifierFlagShift ? KEY_FAST : 0)];
        return;
    }
    NSString *k = e.charactersIgnoringModifiers;
    unichar c = k.length ? [k characterAtIndex:0] : 0;
    BOOL slide = e.modifierFlags & NSEventModifierFlagShift;
    float x = c == NSLeftArrowFunctionKey ? -1 : c == NSRightArrowFunctionKey ? 1 : 0, y = c == NSUpArrowFunctionKey ? -1 : c == NSDownArrowFunctionKey ? 1 : 0;
    // The arrows move the camera, where fingers move what it sees.
    if (x || y) happened(slide ? SLIDE : TURN, 0.5, 0.5, -x * 0.05, -y * 0.05);
    else if (c == '+' || c == '=') happened(NEARER, 0.5, 0.5, 0.1, 0);
    else if (c == '-') happened(NEARER, 0.5, 0.5, -0.1, 0);
    else if (c == 27 && fold_question()) return;
    else if (c == 27 && controls_open() && !card_out() && !writing()) show_controls(NO);
    else if (c == 27 && comparing() && !card_out() && !writing()) toggle_compare();
    else if (c == 27) happened(BACK, 0, 0, 0, 0);
    else if (c == ' ' && !e.isARepeat) happened(PLAY, 0, 0, 0, 0);
    else if (c == 'f' && !e.isARepeat && !(e.modifierFlags & NSEventModifierFlagCommand)) happened_to(GO_TO, 1, 0.5, 0.5, 0, 0);
    else if (c == 'p' && !e.isARepeat && !(e.modifierFlags & NSEventModifierFlagCommand)) happened(PENCIL, 0, 0, 0, 0);
    else if ((c == '\r' || c == 3) && writing()) happened_to(PENCIL, 1, 0, 0, 0, 0);
    else [super keyDown:e];
}
@end

static atomic_bool pencil;
BOOL writing(void) { return pencil; }

static NSWindow *window;
static Canvas *canvas;
// `mirror` is a piece of it that goes on above it, under the bar.
static CALayer *mirror;
static CALayer *picture;
static NSMutableArray<IOSurface *> *surfaces;   // for the thread that makes pictures
static IOSurface *shown;                        // for the main thread

static IOSurface *blank(uint32_t w, uint32_t h) {
    for (NSUInteger i = surfaces.count; i-- > 0;) {
        IOSurface *s = surfaces[i];
        if (s.width != w || s.height != h) [surfaces removeObjectAtIndex:i];
    }
    for (IOSurface *s in surfaces) if (!s.inUse && s != shown) return s;
    IOSurface *s = [[IOSurface alloc] initWithProperties:@{IOSurfacePropertyKeyWidth: @(w), IOSurfacePropertyKeyHeight: @(h), IOSurfacePropertyKeyBytesPerElement: @4, IOSurfacePropertyKeyPixelFormat: @((uint32_t)'BGRA')}];
    if (!s) return nil;
    CGColorSpaceRef c = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CFPropertyListRef p = CGColorSpaceCopyPropertyList(c);
    IOSurfaceSetValue((__bridge IOSurfaceRef)s, kIOSurfaceColorSpace, p);
    CFRelease(p);
    CGColorSpaceRelease(c);
    // Past a few, the screen is that far behind that one more wouldn't help.
    if (surfaces.count < 4) [surfaces addObject:s];
    return s;
}

// `rgba` is width * height * 4 bytes, top row first. With `fade` it takes the place of the last one gently.
int32_t kiln_window_show(const uint8_t *rgba, size_t len, uint32_t w, uint32_t h, uint32_t fade) {
    @autoreleasepool {
        IOSurface *s = blank(w, h);
        if (!s || len < (size_t)w * h * 4) return -1;
        [s lockWithOptions:0 seed:NULL];
        vImage_Buffer a = {(void *)rgba, h, w, (size_t)w * 4}, b = {s.baseAddress, h, w, s.bytesPerRow};
        vImagePermuteChannels_ARGB8888(&a, &b, (const uint8_t[]){2, 1, 0, 3}, kvImageNoFlags);
        [s unlockWithOptions:0 seed:NULL];
        dispatch_async(dispatch_get_main_queue(), ^{
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            if (fade & 1 && shown) {
                CATransition *t = [CATransition animation];
                t.duration = 0.18;
                [picture addAnimation:t forKey:@"fade"];
            } else [picture removeAnimationForKey:@"fade"];
            // Pixel art keeps its edges.
            picture.magnificationFilter = fade & 2 ? kCAFilterNearest : kCAFilterLinear;
            picture.contents = mirror.contents = s;
            shown = s;
            [CATransaction commit];
        });
        return 0;
    }
}

// ---- What floats on top of it.

static NSView *card, *player, *toast;
static NSTextField *card_title, *card_text, *moment, *toast_text;
static NSLayoutConstraint *card_width;
static NSButton *play;
// Makes films, in the app.
static NSButton *film;
static NSStackView *player_row;
static BOOL away;

// Glass lets a click through where there is nothing on it, and the picture behind would take that for a hand.
@interface Solid : NSView
@end
@implementation Solid
- (NSView *)hitTest:(NSPoint)p { return [super hitTest:p] ?: NSPointInRect(p, self.frame) ? self : nil; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)mouseDown:(NSEvent *)_ {}
- (void)mouseDragged:(NSEvent *)_ {}
- (void)mouseUp:(NSEvent *)_ {}
- (void)rightMouseDown:(NSEvent *)_ {}
- (void)scrollWheel:(NSEvent *)_ {}
@end
NSView *padded(NSView *inside, CGFloat sides, CGFloat ends) {
    NSView *v = [NSView new];
    inside.translatesAutoresizingMaskIntoConstraints = NO;
    [v addSubview:inside];
    [NSLayoutConstraint activateConstraints:@[[inside.leadingAnchor constraintEqualToAnchor:v.leadingAnchor constant:sides], [v.trailingAnchor constraintEqualToAnchor:inside.trailingAnchor constant:sides], [inside.topAnchor constraintEqualToAnchor:v.topAnchor constant:ends], [v.bottomAnchor constraintEqualToAnchor:inside.bottomAnchor constant:ends]]];
    return v;
}
NSView *solid(NSView *inside) {
    Solid *v = [Solid new];
    [v addSubview:inside];
    v.translatesAutoresizingMaskIntoConstraints = inside.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [inside.leadingAnchor constraintEqualToAnchor:v.leadingAnchor], [inside.trailingAnchor constraintEqualToAnchor:v.trailingAnchor],
        [inside.topAnchor constraintEqualToAnchor:v.topAnchor], [inside.bottomAnchor constraintEqualToAnchor:v.bottomAnchor]]];
    return v;
}

NSView *glass(NSView *inside, CGFloat radius) {
    NSView *g;
    if (@available(macOS 26.0, *)) {
        NSGlassEffectView *v = [NSGlassEffectView new];
        v.cornerRadius = radius;
        // Clear glass alone leaves words hard to read over a busy picture.
        v.tintColor = [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *a) {
            BOOL dark = [[a bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqual:NSAppearanceNameDarkAqua];
            return [NSColor colorWithWhite:dark ? 0.12 : 0.97 alpha:0.4];
        }];
        v.contentView = inside;
        g = v;
    } else {
        NSVisualEffectView *v = [NSVisualEffectView new];
        v.material = NSVisualEffectMaterialHUDWindow;
        v.blendingMode = NSVisualEffectBlendingModeWithinWindow;
        v.state = NSVisualEffectStateActive;
        v.wantsLayer = YES;
        v.layer.cornerRadius = radius;
        v.layer.masksToBounds = YES;
        [v addSubview:inside];
        inside.translatesAutoresizingMaskIntoConstraints = NO;
        [NSLayoutConstraint activateConstraints:@[
            [inside.leadingAnchor constraintEqualToAnchor:v.leadingAnchor], [inside.trailingAnchor constraintEqualToAnchor:v.trailingAnchor],
            [inside.topAnchor constraintEqualToAnchor:v.topAnchor], [inside.bottomAnchor constraintEqualToAnchor:v.bottomAnchor]]];
        g = v;
    }
    g.translatesAutoresizingMaskIntoConstraints = NO;
    return g;
}

NSStackView *row(NSArray<NSView *> *views, CGFloat gap, NSEdgeInsets room) {
    NSStackView *s = [NSStackView stackViewWithViews:views];
    s.spacing = gap;
    s.edgeInsets = room;
    s.translatesAutoresizingMaskIntoConstraints = NO;
    return s;
}

NSImage *symbol(NSString *name, NSString *says) { return [NSImage imageWithSystemSymbolName:name accessibilityDescription:says]; }

static void mark_bar(void);
void present(NSView *v, BOOL yes) {
    if (v.hidden != yes && (v.alphaValue == 1) == yes) return;
    if (yes) v.hidden = NO;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *c) {
        c.duration = 0.2;
        v.animator.alphaValue = yes ? 1 : 0;
    } completionHandler:^{
        if (v.alphaValue == 0) v.hidden = YES;
        mark_bar();
    }];
    // The button that opens it shows whether it is open.
    dispatch_async(dispatch_get_main_queue(), ^{ mark_bar(); });
}

CGImageRef copy_picture(void) {
    if (!shown) return NULL;
    CIImage *c = [CIImage imageWithIOSurface:(__bridge IOSurfaceRef)shown];
    return [[CIContext context] createCGImage:c fromRect:c.extent];
}

NSImage *part_of_picture(NSRect part, CGFloat side) {
    if (!shown) return nil;
    double w = shown.width, h = shown.height, size = fmin(fmax(fmax(part.size.width * w, part.size.height * h) * 1.12, 24), fmin(w, h));
    double x = fmin(fmax(NSMidX(part) * w - size / 2, 0), w - size), y = fmin(fmax(NSMidY(part) * h - size / 2, 0), h - size);
    size_t n = side * 2;
    NSBitmapImageRep *r = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:n pixelsHigh:n bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:n * 4 bitsPerPixel:32];
    [shown lockWithOptions:kIOSurfaceLockReadOnly seed:NULL];
    vImage_Buffer a = {(uint8_t *)shown.baseAddress + (size_t)y * shown.bytesPerRow + (size_t)x * 4, size, size, shown.bytesPerRow}, b = {r.bitmapData, n, n, n * 4};
    vImageScale_ARGB8888(&a, &b, NULL, kvImageHighQualityResampling);
    [shown unlockWithOptions:kIOSurfaceLockReadOnly seed:NULL];
    vImagePermuteChannels_ARGB8888(&b, &b, (const uint8_t[]){2, 1, 0, 3}, kvImageNoFlags);
    NSImage *i = [[NSImage alloc] initWithSize:NSMakeSize(side, side)];
    [i addRepresentation:[r bitmapImageRepByRetaggingWithColorSpace:NSColorSpace.sRGBColorSpace]];
    return i;
}

static NSImage *picture_now(void) {
    CGImageRef i = copy_picture();
    if (!i) return nil;
    NSImage *out = [[NSImage alloc] initWithCGImage:i size:NSZeroSize];
    CGImageRelease(i);
    return out;
}

static NSData *png_of(CGImageRef i) { return [[[NSBitmapImageRep alloc] initWithCGImage:i] representationUsingType:NSBitmapImageFileTypePNG properties:@{}]; }

static NSString *const EXPORT_ITEM = @"export", *const UNDO_ITEM = @"undo", *const REDO_ITEM = @"redo", *const SCENES_ITEM = @"scenes", *const TALK_ITEM = @"talk", *const DETAILS_ITEM = @"details", *const SUN_ITEM = @"sun", *const LOOK_ITEM = @"look", *const VIEW_ITEM = @"view";
// How the scene is shown, as `VIEW` in `window.blood` counts, and whether anything is remembered. Tests have no bundle.
static void add_views(NSMenu *m);
static void place_mirror(void);
static NSMenuItem *entry(NSMenu *m, NSString *title, SEL what, NSString *key, NSEventModifierFlags with);
static NSInteger view_now;
static NSString *const view_names[] = {@"Rendered", @"Rendered When Still", @"Plain", @"As a Fast Film"}, *const view_signs[] = {@"circle.lefthalf.filled", @"circle.dotted", @"circle", @"film"};
static NSPopUpButton *view_button;
static NSMutableDictionary<NSString *, NSButton *> *bar_buttons;
// What leaves Kiln, all in one place. `sender` is the system's own way to send the picture to someone.
static NSMenu *export_menu;
static NSSharingServicePicker *sender;
// Whether this is the window of the app, rather than of one scene.
static BOOL app, sieved;
static NSStackView *low;
static NSLayoutConstraint *low_middle, *low_wide, *help_right, *film_left;
// All of the window below the bar, the bar's own ground, and the ways back and to help.
static NSView *stage, *back, *help, *to_film;
// What undo and redo would do, or nothing.
static NSString *undoes = @"", *redoes = @"";
static BOOL touching;
void set_touching(BOOL yes) { touching = yes; }

@interface Hands : NSObject <NSApplicationDelegate, NSWindowDelegate, NSToolbarDelegate, NSMenuItemValidation, NSMenuDelegate>
@end

@implementation Hands
- (void)newScene:(id)_ { leave_wall(); happened(NEW, 0, 0, 0, 0); }
- (void)newDrawing:(id)_ { leave_wall(); happened_to(NEW, 1, 0, 0, 0, 0); }
- (void)openScene:(id)_ { choose_file(NO); }
- (void)putModel:(id)_ { if (film_open()) choose_shot(); else choose_file(YES); }
- (void)takePencil:(id)_ { leave_wall(); happened(PENCIL, 0, 0, 0, 0); }
- (void)putThing:(NSMenuItem *)m { happened_to(PUT, (uint32_t)m.tag, 0.5, 0.55, 0, 0); }
- (void)toggleTalk:(id)_ { leave_wall(); toggle_talk(); }
- (void)toggleDetails:(id)_ { leave_wall(); toggle_details(); }
- (void)compare:(id)_ { leave_wall(); toggle_compare(); }
- (void)circle:(id)_ {
    leave_wall();
    if (!talk_open()) toggle_talk();
    happened(CIRCLE, 0, 0, 0, 0);
}
- (void)findSetting:(id)_ { leave_wall(); find_setting(); }
- (void)showSix:(id)_ { ask_six(); }
- (void)showLooks:(id)_ { ask_looks(); }
- (void)showView:(NSInteger)which {
    view_now = which;
    view_button.itemArray[0].image = symbol(view_signs[which], view_names[which]);
    happened_to(VIEW, (uint32_t)which, 0, 0, 0, 0);
}
- (void)chooseView:(NSMenuItem *)m {
    leave_wall();
    [self showView:m.tag];
    if (NSBundle.mainBundle.bundleIdentifier) [NSUserDefaults.standardUserDefaults setInteger:m.tag forKey:@"view"];
}
- (void)windowDidResize:(NSNotification *)_ {
    // Names go where they don't fit, and are still in the tooltips.
    for (NSString *k in bar_buttons) if (![@[UNDO_ITEM, REDO_ITEM] containsObject:k]) bar_buttons[k].imagePosition = window.frame.size.width < 960 ? NSImageOnly : NSImageLeading;
    place_mirror();
    fit_details();
    fit_keys();
    fit_controls();
    fit_shelf();
    place_questions();
}
- (void)windowDidResignKey:(NSNotification *)_ { [canvas fly:0]; }
- (void)showControls:(id)_ { leave_wall(); show_controls(!controls_open()); }
- (void)allScenes:(id)_ { happened(SCENES, 0, 0, 0, 0); }
- (void)renameScene:(id)_ {
    NSAlert *a = [NSAlert new];
    a.messageText = @"Rename Scene";
    NSTextField *f = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 260, 24)];
    f.stringValue = window.title;
    f.accessibilityLabel = @"Name";
    a.accessoryView = f;
    a.window.initialFirstResponder = f;
    [a addButtonWithTitle:@"Rename"];
    [a addButtonWithTitle:@"Cancel"];
    [a beginSheetModalForWindow:window completionHandler:^(NSModalResponse r) { if (r == NSAlertFirstButtonReturn && f.stringValue.length) said(RENAME, f.stringValue, 0, 0, 0); }];
}
- (void)application:(NSApplication *)_ openURLs:(NSArray<NSURL *> *)all {
    if (!app) return;
    leave_wall();
    for (NSURL *u in all) if (u.isFileURL) said(OPEN, u.path, 0.5, 0.55, 0);
}
- (void)focusThing:(id)_ { leave_wall(); happened_to(GO_TO, 1, 0.5, 0.5, 0, 0); }
- (void)setCamera:(id)_ { happened(SET_CAMERA, 0, 0, 0, 0); }
- (void)goHome:(id)_ { happened(HOME, 0, 0, 0, 0); }
// While one writes, the last words are what one takes back.
- (NSUndoManager *)words {
    NSText *t = (NSText *)window.firstResponder;
    return typing() && t.editable ? t.undoManager : nil;
}
- (void)undoStep:(id)_ {
    NSUndoManager *u = self.words;
    if (u.canUndo) [u undo];
    else happened(UNDO, 0, 0, 0, 0);
}
- (void)redoStep:(id)_ {
    NSUndoManager *u = self.words;
    if (u.canRedo) [u redo];
    else happened(REDO, 0, 0, 0, 0);
}
// Texts do this by themselves. It gets here when nobody has one in hand, and then it is about the picture.
- (void)copy:(id)_ { [self copyPicture:nil]; }
- (void)paste:(id)_ {
    NSPasteboard *p = NSPasteboard.generalPasteboard;
    NSString *f = file_on(p) ?: pasted_picture(p);
    if (!f) return;
    leave_wall();
    said(OPEN, f, 0.5, 0.55, 0);
}
- (void)menuNeedsUpdate:(NSMenu *)m {
    if (m != export_menu) {
        [m itemWithTag:1].title = typing() ? @"Copy" : @"Copy Picture";
        return;
    }
    // Who it can be sent to depends on what it is, so that comes in when one looks.
    if (sender) [m removeItem:sender.standardShareMenuItem];
    NSImage *i = picture_now();
    sender = i ? [[NSSharingServicePicker alloc] initWithItems:@[i]] : nil;
    if (sender) [m addItem:sender.standardShareMenuItem];
}
- (void)duplicateThing:(id)_ { happened(DUPLICATE, 0, 0, 0, 0); }
- (void)deleteThing:(id)_ { happened(DELETE, 0, 0, 0, 0); }
- (void)play:(id)_ { happened(PLAY, 0, 0, 0, 0); }
- (void)showSun:(id)_ { leave_wall(); toggle_sun(); }
- (void)copyCamera:(id)_ { happened(COPY_CAMERA, 0, 0, 0, 0); }
- (void)copyPicture:(id)_ {
    NSImage *i = picture_now();
    if (!i) return;
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard writeObjects:@[i]];
}
// Everybody presses this. It has nothing to do, and says so.
- (void)save:(id)_ { note(@"Saved. Kiln saves every change as you make it."); }
- (void)savePicture:(id)_ {
    NSImage *i = picture_now();
    if (!i) return;
    NSSavePanel *p = [NSSavePanel savePanel];
    p.allowedContentTypes = @[UTTypePNG];
    p.nameFieldStringValue = [window.title.stringByDeletingPathExtension stringByAppendingPathExtension:@"png"];
    [p beginSheetModalForWindow:window completionHandler:^(NSModalResponse r) {
        NSError *e = nil;
        if (r == NSModalResponseOK && ![png_of([i CGImageForProposedRect:NULL context:nil hints:nil]) writeToURL:p.URL options:NSDataWritingAtomic error:&e]) [window presentError:e];
    }];
}
- (BOOL)validateMenuItem:(NSMenuItem *)m {
    SEL a = m.action;
    if (a == @selector(play:)) {
        m.title = play.tag ? @"Pause" : @"Play";
        return !player.hidden && !typing();
    }
    if (a == @selector(undoStep:) && self.words.canUndo) {
        m.title = @"Undo Typing";
        return YES;
    }
    if (a == @selector(redoStep:) && self.words.canRedo) {
        m.title = @"Redo Typing";
        return YES;
    }
    if (a == @selector(swapDenoiser:)) {
        m.title = sieved ? @"Remove Intel’s Denoiser" : @"Get Intel’s Denoiser";
        m.toolTip = sieved ? nil : @"Smooths pictures better. About 50 MB, from github.com";
        return app;
    }
    if (a == @selector(copy:)) return shown != nil;
    if (a == @selector(paste:)) return app && (file_on(NSPasteboard.generalPasteboard) || has_pictures(NSPasteboard.generalPasteboard));
    if (a == @selector(undoStep:)) m.title = undoes.length ? [@"Undo " stringByAppendingString:undoes] : @"Undo";
    if (a == @selector(redoStep:)) m.title = redoes.length ? [@"Redo " stringByAppendingString:redoes] : @"Redo";
    if (a == @selector(splitShot:) || a == @selector(addTitle:) || a == @selector(fadeIn:) || a == @selector(fadeOut:)) return film_open() && !typing();
    if (a == @selector(duplicateThing:)) return touching || shot_picked() || title_picked();
    if (film_open() && (a == @selector(showSun:) || a == @selector(showLooks:) || a == @selector(compare:) || a == @selector(takePencil:) || a == @selector(putThing:) || a == @selector(circle:))) return NO;
    if (a == @selector(showSix:)) return touching;
    if (a == @selector(focusThing:)) return touching && !typing();
    if (a == @selector(toggleDetails:)) m.state = details_open();
    if (a == @selector(showSun:)) m.state = sun_open();
    if (a == @selector(chooseView:)) m.state = m.tag == view_now;
    if (a == @selector(compare:)) m.state = comparing();
    if (a == @selector(showControls:)) m.state = controls_open();
    if (a == @selector(takePencil:)) {
        m.state = writing();
        return !typing();
    }
    if (a == @selector(deleteThing:)) return (touching || key_picked() || sound_picked() || shot_picked() || title_picked()) && !typing();
    return [self can:a];
}
- (BOOL)can:(SEL)a { return a == @selector(goHome:) || a == @selector(setCamera:) ? away : a == @selector(undoStep:) ? undoes.length > 0 : a == @selector(redoStep:) ? redoes.length > 0 : YES; }

// What each button is called, its sign, what it is for, and what it does. Undo and Redo everybody knows by their signs.
static NSArray *about_item(NSString *k) {
    static NSDictionary *all;
    if (!all) all = @{
        SCENES_ITEM: @[@"Scenes", @"square.grid.2x2", @"New scene, your scenes and the examples (⇧⌘O)", @"allScenes:"],
        UNDO_ITEM: @[@"Undo", @"arrow.uturn.backward", @"Undo (⌘Z)", @"undoStep:"],
        REDO_ITEM: @[@"Redo", @"arrow.uturn.forward", @"Redo (⇧⌘Z)", @"redoStep:"],
        VIEW_ITEM: @[@"View", @"", @"Real light, or plain and quick (⌘1 to ⌘4)", @""],
        SUN_ITEM: @[@"Sun", @"sun.max", @"Time of day, and where the light comes from (⌥⌘L)", @"showSun:"],
        LOOK_ITEM: @[@"Style", @"paintbrush", @"Real, cartoon, comic, ink or pixels (⌥⌘K)", @"showLooks:"],
        EXPORT_ITEM: @[@"Export", @"square.and.arrow.up", @"Save or share a picture, a film or a sprite sheet", @""],
        DETAILS_ITEM: @[@"Details", @"slider.horizontal.3", @"Everything in the scene, and every setting of it (⌘I)", @"toggleDetails:"],
        TALK_ITEM: @[@"Agent", @"bubble.right", @"Ask the agent to build or change something (⌘L)", @"toggleTalk:"]};
    return all[k];
}
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)_ { return @[NSToolbarFlexibleSpaceItemIdentifier, UNDO_ITEM, REDO_ITEM, NSToolbarSpaceItemIdentifier, VIEW_ITEM, SUN_ITEM, LOOK_ITEM, NSToolbarSpaceItemIdentifier, EXPORT_ITEM, NSToolbarSpaceItemIdentifier, DETAILS_ITEM]; }
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)t { return [[self toolbarDefaultItemIdentifiers:t] arrayByAddingObjectsFromArray:@[SCENES_ITEM, TALK_ITEM]]; }
- (NSToolbarItem *)toolbar:(NSToolbar *)t itemForItemIdentifier:(NSToolbarItemIdentifier)k willBeInsertedIntoToolbar:(BOOL)_ {
    NSArray *a = about_item(k);
    BOOL view = [k isEqual:VIEW_ITEM], out = [k isEqual:EXPORT_ITEM], bare = [@[UNDO_ITEM, REDO_ITEM] containsObject:k];
    NSToolbarItem *i = [[NSToolbarItem alloc] initWithItemIdentifier:k];
    NSImage *sign = view ? symbol(view_signs[view_now], a[0]) : symbol(a[1], a[0]);
    NSButton *b;
    if (view || out) {
        NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
        [p addItemWithTitle:a[0]];
        p.itemArray[0].image = sign;
        if (view) {
            view_button = p;
            add_views(p.menu);
        } else {
            export_menu = p.menu;
            export_menu.delegate = self;
            entry(export_menu, @"Save Picture…", @selector(savePicture:), @"", 0);
            entry(export_menu, @"Copy Picture", @selector(copyPicture:), @"", 0);
            [export_menu addItem:NSMenuItem.separatorItem];
        }
        b = p;
    } else {
        b = [NSButton buttonWithTitle:bare ? @"" : a[0] image:sign target:self action:NSSelectorFromString(a[3])];
        if ([@[SUN_ITEM, DETAILS_ITEM, TALK_ITEM] containsObject:k]) [b setButtonType:NSButtonTypePushOnPushOff];
    }
    b.bezelStyle = NSBezelStyleToolbar;
    b.bezelColor = [NSColor colorWithWhite:0.45 alpha:1];
    b.controlSize = NSControlSizeLarge;
    b.imagePosition = bare ? NSImageOnly : NSImageLeading;
    b.toolTip = a[2];
    b.accessibilityLabel = i.label = a[0];
    bar_buttons[k] = b;
    i.view = b;
    i.toolTip = a[2];
    // In a narrow window, what the keys do anyway goes first.
    if (bare) i.visibilityPriority = NSToolbarItemVisibilityPriorityLow;
    if ([@[DETAILS_ITEM, TALK_ITEM, SCENES_ITEM] containsObject:k]) i.visibilityPriority = NSToolbarItemVisibilityPriorityHigh;
    // Scenes is a way out of this one, and stands before its name.
    if ([k isEqual:SCENES_ITEM]) i.navigational = YES;
    return i;
}
- (BOOL)windowShouldClose:(NSWindow *)_ {
    if (talk_busy() || who_works()) {
        NSAlert *a = [NSAlert new];
        a.messageText = [who_works() ?: talk_name() stringByAppendingString:@" is still working"];
        a.informativeText = @"It can go on without the window. When you open Kiln again, you see how far it is.";
        [a addButtonWithTitle:@"Keep Working"];
        [a addButtonWithTitle:@"Stop"];
        [a addButtonWithTitle:@"Cancel"];
        [a beginSheetModalForWindow:window completionHandler:^(NSModalResponse r) { if (r != NSAlertThirdButtonReturn) [self leave:r == NSAlertSecondButtonReturn]; }];
        return NO;
    }
    [self leave:NO];
    return NO;
}
- (void)newFilm:(id)_ { leave_wall(); happened_to(NEW, 2, 0, 0, 0, 0); }
- (void)splitShot:(id)_ { happened_to(SHOT, SPLIT_SHOT, 0, 0, 0, 1); }
- (void)addTitle:(id)_ { happened_to(TITLING, ADD_TITLE, 0, 0, 0, 1); }
- (void)fadeIn:(id)_ { fade_in(); }
- (void)fadeOut:(id)_ { happened_to(SHOT, FADE_OUT, 0, 0, 0, 1); }
- (void)backToFilm:(id)_ { happened_to(SHOT, TO_FILM, 0, 0, 0, 1); }
- (void)makeFilm:(id)_ { happened_to(MAKE, 0, 0, 0, 0, 0); }
- (void)makeQuickFilm:(id)_ { happened_to(MAKE, 1, 0, 0, 0, 0); }
- (void)makeLargePicture:(id)_ { happened_to(MAKE, 2, 0, 0, 0, 0); }
- (void)swapDenoiser:(id)_ { happened(DENOISER, 0, 0, 0, 0); }
- (void)makeSprites:(id)_ { happened_to(MAKE, 3, 0, 0, 0, 0); }
- (void)leave:(BOOL)stop {
    happened(CLOSED, stop, 0, 0, 0);
    [window orderOut:nil];
}
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)_ {
    [self windowShouldClose:window];
    return NSTerminateCancel;
}
- (void)windowDidChangeOcclusionState:(NSNotification *)_ { happened(SEEN, !!(window.occlusionState & NSWindowOcclusionStateVisible), 0, 0, 0); }
@end

static Hands *hands;

static NSStackView *right_side;
static NSButton *button_in(NSView *v) {
    if ([v isKindOfClass:NSButton.class]) return (NSButton *)v;
    for (NSView *x in v.subviews) { NSButton *b = button_in(x); if (b) return b; }
    return nil;
}
void film_changed(void) {
    NSString *s = film_before();
    if (s) button_in(to_film).title = s;
    present(to_film, s != nil);
    // The time and the sound stay beside the frames and the lane, below the names.
    right_side.edgeInsets = NSEdgeInsetsMake(film_open() ? 23 + titles_tall() : 0, 0, 0, 0);
    mark_bar();
    if (app) fit_tools();
}

static NSMenuItem *entry(NSMenu *m, NSString *title, SEL what, NSString *key, NSEventModifierFlags with) {
    NSMenuItem *i = [m addItemWithTitle:title action:what keyEquivalent:key];
    i.keyEquivalentModifierMask = with;
    if ([hands respondsToSelector:what]) i.target = hands;
    return i;
}

// What can be done right now, and what is open.
static void mark_bar(void) {
    NSButton *undo = bar_buttons[UNDO_ITEM], *redo = bar_buttons[REDO_ITEM];
    undo.enabled = undoes.length > 0;
    redo.enabled = redoes.length > 0;
    undo.toolTip = undoes.length ? [NSString stringWithFormat:@"Undo %@ (⌘Z)", undoes] : @"Undo (⌘Z)";
    redo.toolTip = redoes.length ? [NSString stringWithFormat:@"Redo %@ (⇧⌘Z)", redoes] : @"Redo (⇧⌘Z)";
    bar_buttons[SUN_ITEM].state = sun_open();
    // These are about a scene.
    bar_buttons[SUN_ITEM].enabled = bar_buttons[LOOK_ITEM].enabled = !film_open();
    bar_buttons[DETAILS_ITEM].state = details_open();
    bar_buttons[TALK_ITEM].state = app && talk_open();
}

// The ways to show the scene.
static void add_views(NSMenu *m) {
    for (NSInteger i = 0; i < 4; i++) {
        NSMenuItem *x = entry(m, view_names[i], @selector(chooseView:), [NSString stringWithFormat:@"%ld", (long)i + 1], NSEventModifierFlagCommand);
        x.tag = i;
        x.image = symbol(view_signs[i], view_names[i]);
    }
}

static NSMenu *menu(NSMenu *bar, NSString *title) {
    NSMenu *m = [[NSMenu alloc] initWithTitle:title];
    [bar addItemWithTitle:title action:nil keyEquivalent:@""].submenu = m;
    return m;
}

static void build_menus(void) {
    NSEventModifierFlags cmd = NSEventModifierFlagCommand, shift = NSEventModifierFlagShift, none = 0;
    NSMenu *bar = [NSMenu new], *m = menu(bar, @"Kiln");
    entry(m, @"Get Intel’s Denoiser", @selector(swapDenoiser:), @"", none);
    [m addItem:NSMenuItem.separatorItem];
    entry(m, @"Hide Kiln", @selector(hide:), @"h", cmd);
    entry(m, @"Hide Others", @selector(hideOtherApplications:), @"h", cmd | NSEventModifierFlagOption);
    [m addItem:NSMenuItem.separatorItem];
    entry(m, @"Quit Kiln", @selector(terminate:), @"q", cmd);
    m = menu(bar, @"File");
    entry(m, @"Save", @selector(save:), @"s", cmd);
    entry(m, @"Save Picture…", @selector(savePicture:), @"s", cmd | shift);
    entry(m, @"Close", @selector(performClose:), @"w", cmd);
    m = menu(bar, @"Edit");
    entry(m, @"Undo", @selector(undoStep:), @"z", cmd);
    entry(m, @"Redo", @selector(redoStep:), @"z", cmd | shift);
    [m addItem:NSMenuItem.separatorItem];
    entry(m, @"Duplicate", @selector(duplicateThing:), @"d", cmd);
    entry(m, @"Split Shot", @selector(splitShot:), @"b", cmd);
    entry(m, @"Fade In", @selector(fadeIn:), @"t", cmd);
    entry(m, @"Fade Out at the End", @selector(fadeOut:), @"", none);
    entry(m, @"Add Title", @selector(addTitle:), @"t", cmd | NSEventModifierFlagOption);
    entry(m, @"Variations", @selector(showSix:), @"6", cmd | NSEventModifierFlagOption);
    entry(m, @"Delete", @selector(deleteThing:), @"\b", none);
    [m addItem:NSMenuItem.separatorItem];
    // Whoever has the keys does these.
    entry(m, @"Cut", @selector(cut:), @"x", cmd);
    entry(m, @"Copy", @selector(copy:), @"c", cmd).tag = 1;
    entry(m, @"Paste", @selector(paste:), @"v", cmd);
    entry(m, @"Select All", @selector(selectAll:), @"a", cmd);
    for (NSMenuItem *i in m.itemArray) if (i.action == @selector(copy:) || i.action == @selector(paste:)) i.target = nil;
    m.delegate = hands;
    [m addItem:NSMenuItem.separatorItem];
    entry(m, @"Copy Camera", @selector(copyCamera:), @"c", cmd | shift);
    [m addItem:NSMenuItem.separatorItem];
    entry(m, @"Find Setting", @selector(findSetting:), @"f", cmd);
    m = menu(bar, @"View");
    add_views(m);
    [m addItem:NSMenuItem.separatorItem];
    entry(m, @"Details", @selector(toggleDetails:), @"i", cmd);
    entry(m, @"Sun", @selector(showSun:), @"l", cmd | NSEventModifierFlagOption);
    entry(m, @"Style", @selector(showLooks:), @"k", cmd | NSEventModifierFlagOption);
    entry(m, @"Before and After", @selector(compare:), @"b", cmd | NSEventModifierFlagOption);
    [m addItem:NSMenuItem.separatorItem];
    entry(m, @"Focus on Selection", @selector(focusThing:), @"f", none);
    entry(m, @"Reset View", @selector(goHome:), @"0", cmd);
    entry(m, @"Use This View as Camera", @selector(setCamera:), @"0", cmd | shift);
    entry(m, @"Play", @selector(play:), @" ", none);
    [m addItem:NSMenuItem.separatorItem];
    entry(m, @"Enter Full Screen", @selector(toggleFullScreen:), @"f", cmd | NSEventModifierFlagControl);
    m = menu(bar, @"Window");
    entry(m, @"Minimise", @selector(performMiniaturize:), @"m", cmd);
    entry(m, @"Zoom", @selector(performZoom:), @"", none);
    NSApp.windowsMenu = m;
    m = menu(bar, @"Help");
    entry(m, @"Controls", @selector(showControls:), @"?", cmd);
    NSApp.helpMenu = m;
    NSApp.mainMenu = bar;
}

// The bar lies on the picture, blurred: a mirrored piece of it goes on above the real one. So nothing of the picture is
// hidden, and the bar has its colours.
static void place_mirror(void) {
    [CATransaction begin];
    CATransaction.disableActions = YES;
    NSSize s = canvas.bounds.size;
    mirror.bounds = CGRectMake(0, 0, s.width, s.height);
    mirror.position = CGPointMake(s.width / 2, s.height / 2);
    mirror.contentsScale = window.backingScaleFactor;
    [CATransaction commit];
}
static void build_stage(NSView *on) {
    stage = [NSView new];
    NSView *ground = [NSView new];
    ground.wantsLayer = YES;
    ground.layer.masksToBounds = YES;
    mirror = [CALayer layer];
    mirror.contentsGravity = kCAGravityResizeAspectFill;
    mirror.masksToBounds = YES;
    mirror.transform = CATransform3DMakeScale(1, -1, 1);
    [ground.layer addSublayer:mirror];
    NSView *haze = glass([NSView new], 0);
    for (NSView *v in @[ground, haze, stage]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [on addSubview:v];
        [v.leadingAnchor constraintEqualToAnchor:on.leadingAnchor].active = [v.trailingAnchor constraintEqualToAnchor:on.trailingAnchor].active = YES;
    }
    NSLayoutYAxisAnchor *edge = ((NSLayoutGuide *)window.contentLayoutGuide).topAnchor;
    [NSLayoutConstraint activateConstraints:@[
        [stage.topAnchor constraintEqualToAnchor:edge], [stage.bottomAnchor constraintEqualToAnchor:on.bottomAnchor],
        [ground.topAnchor constraintEqualToAnchor:on.topAnchor], [ground.bottomAnchor constraintEqualToAnchor:edge],
        [haze.topAnchor constraintEqualToAnchor:on.topAnchor], [haze.bottomAnchor constraintEqualToAnchor:edge]]];
    [on layoutSubtreeIfNeeded];
}

static NSView *floating_button(NSString *sign, NSString *name, NSString *about, SEL what) {
    NSButton *b = [NSButton buttonWithTitle:name image:symbol(sign, name) target:hands action:what];
    b.bordered = NO;
    b.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    b.contentTintColor = NSColor.labelColor;
    b.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:14 weight:NSFontWeightMedium];
    b.imagePosition = name.length ? NSImageLeading : NSImageOnly;
    b.toolTip = about;
    b.accessibilityLabel = name.length ? name : @"Controls";
    [b.heightAnchor constraintEqualToConstant:36].active = YES;
    [b.widthAnchor constraintGreaterThanOrEqualToConstant:36].active = YES;
    return glass(solid(padded(b, name.length ? 14 : 0, 0)), 18);
}

static void build_glass(NSView *over) {
    NSImageView *sign = [NSImageView imageViewWithImage:symbol(@"exclamationmark.triangle.fill", @"Mistake")];
    sign.contentTintColor = NSColor.systemOrangeColor;
    sign.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:20 weight:NSFontWeightMedium];
    card_title = [NSTextField labelWithString:@""];
    card_title.font = [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold];
    card_text = [NSTextField wrappingLabelWithString:@""];
    card_text.font = [NSFont systemFontOfSize:13];
    card_text.maximumNumberOfLines = 8;
    card_text.selectable = YES;
    card_width = [card_text.widthAnchor constraintEqualToConstant:0];
    card_width.active = YES;
    NSStackView *words = row(@[card_title, card_text], 4, NSEdgeInsetsZero);
    words.orientation = NSUserInterfaceLayoutOrientationVertical;
    words.alignment = NSLayoutAttributeLeading;
    NSStackView *said = row(@[sign, words], 14, NSEdgeInsetsMake(16, 18, 16, 22));
    said.alignment = NSLayoutAttributeTop;
    [said setHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationVertical];
    [words setHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationVertical];
    card = glass(solid(said), 24);
    card.hidden = YES;
    card.alphaValue = 0;

    play = [NSButton buttonWithImage:symbol(@"play.fill", @"Play") target:hands action:@selector(play:)];
    play.bordered = NO;
    play.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:17 weight:NSFontWeightMedium];
    [play.widthAnchor constraintEqualToConstant:24].active = YES;
    moment = [NSTextField labelWithString:@"0.0 s"];
    moment.font = [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightMedium];
    moment.alignment = NSTextAlignmentRight;
    [moment.widthAnchor constraintEqualToConstant:48].active = YES;
    NSStackView *right = row(@[moment, build_speaker()], 17, NSEdgeInsetsZero);
    right_side = right;
    right.orientation = NSUserInterfaceLayoutOrientationVertical;
    right.alignment = NSLayoutAttributeTrailing;
    NSView *titles = build_titles(), *names = build_shots(), *frames = build_strip();
    NSStackView *middle = row(@[titles, names, frames], 1, NSEdgeInsetsZero);
    middle.orientation = NSUserInterfaceLayoutOrientationVertical;
    [names.widthAnchor constraintEqualToAnchor:frames.widthAnchor].active = [titles.widthAnchor constraintEqualToAnchor:frames.widthAnchor].active = YES;
    player_row = row(@[play, middle, right], 12, NSEdgeInsetsZero);
    NSStackView *both = row(@[player_row, build_shot(), build_title(), build_keys(), build_sounds()], 9, NSEdgeInsetsZero);
    both.orientation = NSUserInterfaceLayoutOrientationVertical;
    both.alignment = NSLayoutAttributeLeading;
    [both setHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationVertical];
    player = glass(solid(padded(both, 18, 8)), 26);
    player.hidden = YES;
    player.alphaValue = 0;

    toast_text = [NSTextField labelWithString:@""];
    toast_text.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    toast_text.lineBreakMode = NSLineBreakByTruncatingTail;
    // A long one is cut short, and doesn't make the window wider.
    [toast_text setContentCompressionResistancePriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationHorizontal];
    toast = glass(row(@[toast_text], 0, NSEdgeInsetsMake(0, 18, 0, 18)), 19);
    [toast.heightAnchor constraintEqualToConstant:38].active = YES;
    toast.hidden = YES;
    toast.alphaValue = 0;

    low = row(@[toast, card, player], 12, NSEdgeInsetsZero);
    low.orientation = NSUserInterfaceLayoutOrientationVertical;
    [over addSubview:low];
    build_touch(over, canvas, low);
    build_sun(over, canvas, low);
    build_compare(over, canvas, low);
    build_controls(low);
    // Only there while one looks from elsewhere.
    back = floating_button(@"camera.viewfinder", @"Reset View", @"Look through the scene’s camera again (⌘0)", @selector(goHome:));
    back.hidden = YES;
    back.alphaValue = 0;
    to_film = floating_button(@"chevron.left", @"Film", @"Back to the film that this scene is in", @selector(backToFilm:));
    to_film.hidden = YES;
    to_film.alphaValue = 0;
    [over addSubview:to_film];
    film_left = [to_film.leadingAnchor constraintEqualToAnchor:over.leadingAnchor constant:14];
    help = floating_button(@"questionmark", @"", @"How to move around (⌘?)", @selector(showControls:));
    [over addSubview:back];
    [over addSubview:help];
    help_right = [help.trailingAnchor constraintEqualToAnchor:over.trailingAnchor constant:-14];
    [NSLayoutConstraint activateConstraints:@[
        [back.topAnchor constraintEqualToAnchor:over.topAnchor constant:12], [back.centerXAnchor constraintEqualToAnchor:low.centerXAnchor],
        film_left, [to_film.topAnchor constraintEqualToAnchor:over.topAnchor constant:12],
        help_right, [help.bottomAnchor constraintEqualToAnchor:over.bottomAnchor constant:-14]]];
    low_middle = [low.centerXAnchor constraintEqualToAnchor:over.centerXAnchor];
    low_wide = [low.widthAnchor constraintLessThanOrEqualToAnchor:over.widthAnchor constant:-32];
    [NSLayoutConstraint activateConstraints:@[
        low_middle, low_wide,
        [low.bottomAnchor constraintEqualToAnchor:over.bottomAnchor constant:-24],
        [toast.widthAnchor constraintLessThanOrEqualToAnchor:over.widthAnchor constant:-48],
        [card.widthAnchor constraintLessThanOrEqualToAnchor:over.widthAnchor constant:-48]]];
}

void make_room(void) {
    CGFloat right = talk_room() + details_right(), left = details_left();
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *c) {
        c.duration = 0.2;
        help_right.animator.constant = -(right + 14);
        film_left.animator.constant = left + 14;
        low_middle.animator.constant = (left - right) / 2;
        low_wide.animator.constant = -(left + right + 32);
    }];
    place_jobs();
    place_questions();
    fit_keys();
    fit_controls();
    fit_shelf();
    make_way();
}

// `w` and `h` give the shape of the picture. `quiet` windows don't come to the front and have no place in the Dock.
int32_t kiln_window_open(const uint8_t *name, size_t name_len, uint32_t w, uint32_t h, uint32_t quiet, uint8_t *err, size_t cap) {
    @autoreleasepool {
        bell = [NSCondition new];
        surfaces = [NSMutableArray new];
        spoken = [NSMutableArray new];
        // The system waits two seconds before it says what a button is for. That is long for someone who looks for one.
        [NSUserDefaults.standardUserDefaults registerDefaults:@{@"NSInitialToolTipDelay": @250}];
        [NSApplication sharedApplication];
        if (!NSScreen.mainScreen) return fail(err, cap, @"there is no screen to open a window on; `kiln render` needs none");
        NSApp.activationPolicy = quiet ? NSApplicationActivationPolicyAccessory : NSApplicationActivationPolicyRegular;
        hands = [Hands new];
        NSApp.delegate = hands;
        NSSize room = NSScreen.mainScreen.visibleFrame.size;
        double scale = fmin(fmin(1200.0 / w, room.width * 0.85 / w), fmin(860.0 / h, room.height * 0.85 / h));
        NSRect r = NSMakeRect(0, 0, fmax(round(w * scale), 640), fmax(round(h * scale), 460));
        window = [[NSWindow alloc] initWithContentRect:r styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        window.title = text_of(name, name_len);
        window.backgroundColor = NSColor.blackColor;
        window.contentMinSize = NSMakeSize(760, 540);
        window.collectionBehavior = NSWindowCollectionBehaviorFullScreenPrimary;
        window.tabbingMode = NSWindowTabbingModeDisallowed;
        window.delegate = hands;
        bar_buttons = [NSMutableDictionary new];
        NSToolbar *bar = [[NSToolbar alloc] initWithIdentifier:@"kiln"];
        bar.delegate = hands;
        bar.displayMode = NSToolbarDisplayModeIconOnly;
        bar.allowsUserCustomization = NO;
        window.toolbar = bar;
        window.toolbarStyle = NSWindowToolbarStyleUnified;
        window.titlebarAppearsTransparent = YES;
        // The toolbar makes a window taller.
        [window setContentSize:r.size];
        [window center];

        build_stage(window.contentView);
        canvas = [[Canvas alloc] initWithFrame:stage.bounds];
        canvas.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        canvas.wantsLayer = YES;
        picture = canvas.layer;
        picture.contentsGravity = kCAGravityResizeAspectFill;
        picture.masksToBounds = YES;
        [stage addSubview:canvas];
        build_menus();
        [window.contentView layoutSubtreeIfNeeded];
        build_glass(stage);
        build_details(stage, canvas);
        build_six(stage, canvas);
        [canvas tellSize];
        place_mirror();
        [window makeFirstResponder:canvas];
        if (quiet) [window orderFrontRegardless];
        else {
            [window makeKeyAndOrderFront:nil];
            [NSApp activate];
        }
        return 0;
    }
}

// Comes back after `kiln_window_close`.
void kiln_window_run(void) { @autoreleasepool { [NSApp run]; } }

void kiln_window_close(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [window orderOut:nil];
        [NSApp stop:nil];
        // It looks whether to stop only after the next event.
        [NSApp postEvent:[NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil subtype:0 data1:0 data2:0] atStart:YES];
    });
}

// How far the picture is, from 0 to 1.
void kiln_window_progress(float done) {
    dispatch_async(dispatch_get_main_queue(), ^{
        window.subtitle = done < 1 ? [NSString stringWithFormat:@"Rendering %.0f%%", floor(done * 100)] : @"Finished";
    });
}

// Whether someone looks from elsewhere than the scene's camera.
void kiln_window_away(uint32_t yes) { 
    dispatch_async(dispatch_get_main_queue(), ^{
        away = yes;
        present(back, yes);
    });
}

// The moment shown. Without a `duration` there is nothing to play.
void kiln_window_clock(double time, double duration, uint32_t playing) {
    dispatch_async(dispatch_get_main_queue(), ^{
        present(player, duration > 0);
        strip_shows(time, duration);
        moment.stringValue = [NSString stringWithFormat:@"%.1f s", time];
        if (play.tag != playing) {
            play.tag = playing;
            play.image = playing ? symbol(@"pause.fill", @"Pause") : symbol(@"play.fill", @"Play");
        }
    });
}

// Shows a card with what is wrong, or takes it away if there is no `title`.
void kiln_window_say(const uint8_t *title, size_t title_len, const uint8_t *words, size_t words_len) {
    @autoreleasepool {
        NSString *t = text_of(title, title_len), *w = text_of(words, words_len);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (t.length) {
                card_title.stringValue = t;
                card_text.stringValue = w;
                // As wide as its longest line, within reason.
                card_width.constant = fmin(fmax(ceil([w sizeWithAttributes:@{NSFontAttributeName: card_text.font}].width) + 6, 180), 460);
                NSAccessibilityPostNotificationWithUserInfo(window, NSAccessibilityAnnouncementRequestedNotification, @{NSAccessibilityAnnouncementKey: [NSString stringWithFormat:@"%@. %@", t, w]});
            }
            present(card, t.length > 0);
        });
    }
}

static void announce(NSString *s) { NSAccessibilityPostNotificationWithUserInfo(window, NSAccessibilityAnnouncementRequestedNotification, @{NSAccessibilityAnnouncementKey: s}); }

void note(NSString *t) {
    static int turn;
    int mine = ++turn;
    toast_text.stringValue = toast_text.toolTip = t;
    present(toast, YES);
    announce(t);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ if (mine == turn) present(toast, NO); });
}
void kiln_window_note(const uint8_t *s, size_t n) {
    @autoreleasepool {
        NSString *t = text_of(s, n);
        dispatch_async(dispatch_get_main_queue(), ^{ note(t); });
    }
}

void kiln_window_denoiser(uint32_t here) {
    dispatch_async(dispatch_get_main_queue(), ^{ sieved = here; });
}

// What can be undone and done again, by name.
void kiln_window_steps(const uint8_t *undo, size_t a, const uint8_t *redo, size_t b) {
    @autoreleasepool {
        NSString *u = text_of(undo, a), *r = text_of(redo, b);
        dispatch_async(dispatch_get_main_queue(), ^{
            undoes = u;
            if (u.length) hide_shelf();
            redoes = r;
            mark_bar();
        });
    }
}

// Turns the window of one scene into that of the app, before it runs.
void kiln_window_furnish(void) {
    @autoreleasepool {
        app = YES;
        NSInteger last = NSBundle.mainBundle.bundleIdentifier ? [NSUserDefaults.standardUserDefaults integerForKey:@"view"] : 0;
        if (last > 0 && last < 4) [hands showView:last];
        build_home(stage, canvas, low);
        build_jobs(stage);
        build_talk(stage, canvas);
        build_questions(stage, canvas);
        film = [NSButton buttonWithImage:symbol(@"film", @"Make Film") target:hands action:@selector(makeFilm:)];
        film.bordered = NO;
        film.symbolConfiguration = play.symbolConfiguration;
        film.toolTip = film.accessibilityLabel = @"Make Film";
        [player_row addArrangedSubview:film];
        [canvas registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
        [window.toolbar insertItemWithItemIdentifier:SCENES_ITEM atIndex:0];
        [window.toolbar insertItemWithItemIdentifier:TALK_ITEM atIndex:window.toolbar.items.count];
        // Where one left it, and as large.
        if (NSBundle.mainBundle.bundleIdentifier) [window setFrameAutosaveName:@"main"];
        NSEventModifierFlags cmd = NSEventModifierFlagCommand, shift = NSEventModifierFlagShift;
        NSMenu *file = [NSApp.mainMenu itemWithTitle:@"File"].submenu, *put = [[NSMenu alloc] initWithTitle:@"Add"];
        NSArray *rows = @[@[@"New", @"newScene:", @"n", @(cmd)], @[@"New Drawing", @"newDrawing:", @"n", @(cmd | shift)], @[@"New Film", @"newFilm:", @"n", @(cmd | NSEventModifierFlagOption)], @[@"Open…", @"openScene:", @"o", @(cmd)], @[@"Scenes", @"allScenes:", @"o", @(cmd | shift)], @[@"Rename…", @"renameScene:", @"", @0]];
        for (NSUInteger i = 0; i < rows.count; i++) {
            NSMenuItem *m = [file insertItemWithTitle:rows[i][0] action:NSSelectorFromString(rows[i][1]) keyEquivalent:rows[i][2] atIndex:i];
            m.keyEquivalentModifierMask = [rows[i][3] unsignedIntegerValue];
            m.target = hands;
        }
        [file insertItem:NSMenuItem.separatorItem atIndex:rows.count];
        [file insertItem:NSMenuItem.separatorItem atIndex:rows.count + 2];
        NSArray *make = @[@[@"Make Film", @"makeFilm:", @(cmd)], @[@"Make Quick Film", @"makeQuickFilm:", @(cmd | NSEventModifierFlagOption)], @[@"Make Large Picture", @"makeLargePicture:", @(cmd | shift)], @[@"Make Sprite Sheet", @"makeSprites:", @(cmd | NSEventModifierFlagControl)]];
        for (NSUInteger i = 0; i < make.count; i++) {
            NSMenuItem *m = [file insertItemWithTitle:make[i][0] action:NSSelectorFromString(make[i][1]) keyEquivalent:@"r" atIndex:rows.count + 3 + i];
            m.keyEquivalentModifierMask = [make[i][2] unsignedIntegerValue];
            m.target = hands;
            entry(export_menu, make[i][0], NSSelectorFromString(make[i][1]), @"", 0);
        }
        [export_menu addItem:NSMenuItem.separatorItem];
        [file insertItemWithTitle:@"Make On" action:nil keyEquivalent:@"" atIndex:rows.count + 3 + make.count].submenu = build_places(film);
        [file insertItem:NSMenuItem.separatorItem atIndex:rows.count + 4 + make.count];
        NSMenuItem *talk = [[NSApp.mainMenu itemWithTitle:@"View"].submenu insertItemWithTitle:@"Agent" action:@selector(toggleTalk:) keyEquivalent:@"l" atIndex:0];
        talk.target = hands;
        NSMenuItem *circle = [[NSApp.mainMenu itemWithTitle:@"View"].submenu insertItemWithTitle:@"Circle Something" action:@selector(circle:) keyEquivalent:@"l" atIndex:1];
        circle.keyEquivalentModifierMask = cmd | shift;
        circle.target = hands;
        NSArray *things = @[@"Box", @"Ball", @"Cylinder", @"Cone", @"Ring", @"Light", @"Text"];
        for (NSUInteger i = 0; i < things.count; i++) entry(put, things[i], @selector(putThing:), [@(i + 1) stringValue], cmd | NSEventModifierFlagControl).tag = i;
        [put addItem:NSMenuItem.separatorItem];
        entry(put, @"Pencil", @selector(takePencil:), @"p", 0);
        NSMenuItem *heard = entry(put, @"Sound", nil, @"", 0);
        heard.submenu = build_sounds_menu();
        entry(put, @"From a File…", @selector(putModel:), @"", 0);
        [NSApp.mainMenu insertItemWithTitle:@"Add" action:nil keyEquivalent:@"" atIndex:3].submenu = put;
    }
}

// Whether the pencil is in hand.
void kiln_window_pencil(uint32_t yes) {
    pencil = yes;
    dispatch_async(dispatch_get_main_queue(), ^{
        // A line is as smooth as there are places of it.
        NSEvent.mouseCoalescingEnabled = !yes;
        [window invalidateCursorRectsForView:canvas];
        light_pencil(yes == 1);
        light_circle(yes == 2);
        if (yes) hide_shelf();
    });
}

void kiln_window_retitle(const uint8_t *s, size_t n) {
    @autoreleasepool {
        NSString *t = text_of(s, n);
        dispatch_async(dispatch_get_main_queue(), ^{
            window.title = t;
            hide_shelf();
        });
    }
}

// The button and the menu show it, and nobody is told, as whoever calls this knows.
void kiln_window_view(uint32_t which) {
    dispatch_async(dispatch_get_main_queue(), ^{
        view_now = which;
        if (view_button) view_button.itemArray[0].image = symbol(view_signs[which], view_names[which]);
    });
}

void kiln_window_copy(const uint8_t *s, size_t n) {
    if (!window) return;
    @autoreleasepool {
        NSString *t = text_of(s, n);
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSPasteboard.generalPasteboard clearContents];
            [NSPasteboard.generalPasteboard setString:t forType:NSPasteboardTypeString];
        });
    }
}

// Saves what the window looks like, glass and all. A program may take pictures of its own windows without asking.
int32_t kiln_window_shot(const uint8_t *path, size_t path_len, uint8_t *err, size_t cap) {
    __block int32_t r = 0;
    NSString *p = text_of(path, path_len);
    dispatch_sync(dispatch_get_main_queue(), ^{
        // Newer SDKs hide this one in favour of one that asks for permission.
        CGImageRef (*grab)(CGRect, uint32_t, uint32_t, uint32_t) = dlsym(RTLD_DEFAULT, "CGWindowListCreateImage");
        CGImageRef i = grab ? grab(CGRectNull, kCGWindowListOptionIncludingWindow, (uint32_t)window.windowNumber, kCGWindowImageBoundsIgnoreFraming) : NULL;
        NSError *e = nil;
        if (!i) r = fail(err, cap, @"this system doesn't let the window take its own picture");
        else if (![png_of(i) writeToFile:p options:NSDataWritingAtomic error:&e]) r = fail(err, cap, e.localizedDescription);
        if (i) CGImageRelease(i);
    });
    return r;
}
