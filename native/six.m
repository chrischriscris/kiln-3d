// Six versions of a thing over the blurred picture, to choose one by looking. What they are and what becomes of them is
// decided in Blood.
#include "window.h"

static NSView *over, *canvas, *bar;
static NSButton *use, *near, *others;

enum { SHOW, OTHERS, NEAR, USE, LEAVE, LOOKS };
static void want(int what) { happened_to(SIX, what, 0, 0, 0, 0); }

@interface Shot : NSButton
@property (nonatomic) NSImage *photo;
@property (nonatomic) BOOL chosen, under;
@end
@implementation Shot
// Or the picture would blend with the blur behind it.
- (BOOL)allowsVibrancy { return NO; }
- (BOOL)isFlipped { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *a in self.trackingAreas.copy) [self removeTrackingArea:a];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect owner:self userInfo:nil]];
}
- (void)mouseEntered:(NSEvent *)_ { self.under = YES; self.needsDisplay = YES; }
- (void)mouseExited:(NSEvent *)_ { self.under = NO; self.needsDisplay = YES; }
- (void)drawRect:(NSRect)_ {
    NSRect b = NSInsetRect(self.bounds, 4, 4);
    CGFloat round = 20;
    [NSGraphicsContext saveGraphicsState];
    [[NSBezierPath bezierPathWithRoundedRect:b xRadius:round yRadius:round] addClip];
    [[NSColor.labelColor colorWithAlphaComponent:0.09] setFill];
    NSRectFillUsingOperation(b, NSCompositingOperationSourceOver);
    if (self.photo) {
        NSSize s = self.photo.size;
        CGFloat k = fmin(s.width / b.size.width, s.height / b.size.height);
        NSRect from = NSMakeRect((s.width - b.size.width * k) / 2, (s.height - b.size.height * k) / 2, b.size.width * k, b.size.height * k);
        [self.photo drawInRect:b fromRect:from operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:@{NSImageHintInterpolation: @(NSImageInterpolationHigh)}];
    }
    if ((self.under || self.highlighted) && !self.chosen) [[NSColor colorWithWhite:1 alpha:0.1] setFill], NSRectFillUsingOperation(b, NSCompositingOperationSourceOver);
    [NSGraphicsContext restoreGraphicsState];
    if (self.title.length) {
        NSDictionary *how = @{NSFontAttributeName: [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold], NSForegroundColorAttributeName: NSColor.labelColor};
        NSSize s = [self.title sizeWithAttributes:how];
        NSRect p = NSMakeRect(NSMinX(b) + 12, NSMaxY(b) - 12 - 28, fmin(ceil(s.width) + 24, b.size.width - 24), 28);
        [[NSColor.windowBackgroundColor colorWithAlphaComponent:0.86] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:p xRadius:14 yRadius:14] fill];
        [self.title drawInRect:NSMakeRect(p.origin.x + 12, p.origin.y + (28 - s.height) / 2, p.size.width - 22, s.height) withAttributes:how];
    }
    if (self.chosen) {
        NSBezierPath *r = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 2, 2) xRadius:round + 2 yRadius:round + 2];
        r.lineWidth = 4;
        [NSColor.whiteColor setStroke];
        [r stroke];
    }
}
- (void)mouseDown:(NSEvent *)e {
    [super mouseDown:e];
    if (e.clickCount == 2) [use performClick:nil];
}
- (NSRect)focusRingMaskBounds { return NSZeroRect; }
@end

// Two rows of three where the window is wide, else three of two.
static NSArray<NSValue *> *places(NSSize s) {
    int n = s.width > s.height * 1.05 ? 3 : 2;
    CGFloat edge = 30, top = 14, low = 84, gap = 10;
    CGFloat w = floor((s.width - 2 * edge - (n - 1) * gap) / n), h = floor((s.height - top - low - (6 / n - 1) * gap) / (6 / n));
    NSMutableArray *out = [NSMutableArray new];
    for (int i = 0; i < 6; i++) [out addObject:[NSValue valueWithRect:NSMakeRect(edge + i % n * (w + gap), top + i / n * (h + gap), w, h)]];
    return out;
}

@interface Choices : NSVisualEffectView
@property (nonatomic) NSArray<Shot *> *shots;
@property (nonatomic) int which;
@end
static Choices *wall;

@implementation Choices
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)resizeSubviewsWithOldSize:(NSSize)o {
    [super resizeSubviewsWithOldSize:o];
    [self arrange];
}
- (void)arrange {
    NSArray *p = places(self.bounds.size);
    for (int i = 0; i < (int)self.shots.count; i++) self.shots[i].frame = [p[i] rectValue];
}
- (void)choose:(int)i {
    self.which = i;
    for (int k = 0; k < (int)self.shots.count; k++) {
        self.shots[k].chosen = k == i;
        self.shots[k].accessibilityValue = k == i ? @"chosen" : @"";
        self.shots[k].needsDisplay = YES;
    }
    use.enabled = near.enabled = i >= 0;
    use.bezelColor = i >= 0 ? NSColor.controlAccentColor : nil;
}
- (void)pick:(Shot *)s { [self choose:(int)s.tag]; [self.window makeFirstResponder:self]; }
- (void)use:(id)_ { if (self.which >= 0) happened_to(SIX, USE, self.which, 0, 0, 0); }
- (void)near:(id)_ { if (self.which >= 0) happened_to(SIX, NEAR, self.which, 0, 0, 0); }
- (void)others:(id)_ { want(OTHERS); }
- (void)leave:(id)_ { want(LEAVE); }
- (void)scrollWheel:(NSEvent *)_ {}
- (void)mouseDown:(NSEvent *)_ { want(LEAVE); }
- (void)keyDown:(NSEvent *)e {
    NSString *k = e.charactersIgnoringModifiers;
    unichar c = k.length ? [k characterAtIndex:0] : 0;
    int n = NSMinY(self.shots[2].frame) == NSMinY(self.shots[0].frame) ? 3 : 2, i = self.which;
    int by = c == NSLeftArrowFunctionKey ? -1 : c == NSRightArrowFunctionKey ? 1 : c == NSUpArrowFunctionKey ? -n : c == NSDownArrowFunctionKey ? n : 0;
    if (by) [self choose:i < 0 ? 0 : i + by >= 0 && i + by < 6 ? i + by : i];
    else if (c >= '1' && c <= '6') [self choose:c - '1'];
    else if (c == 27) want(LEAVE);
    else if (c == '\r' || c == 3) [use performClick:nil];
    else [super keyDown:e];
}
@end

static NSButton *button(NSString *says, SEL what) {
    NSButton *b = [NSButton buttonWithTitle:says target:wall action:what];
    b.controlSize = NSControlSizeLarge;
    if (@available(macOS 26.0, *)) b.borderShape = NSControlBorderShapeCapsule;
    return b;
}

static void build(void) {
    wall = [[Choices alloc] initWithFrame:over.bounds];
    wall.material = NSVisualEffectMaterialFullScreenUI;
    wall.blendingMode = NSVisualEffectBlendingModeWithinWindow;
    wall.state = NSVisualEffectStateActive;
    wall.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    wall.hidden = YES;
    wall.alphaValue = 0;
    NSMutableArray *all = [NSMutableArray new];
    for (int i = 0; i < 6; i++) {
        Shot *s = [Shot buttonWithTitle:@"" target:wall action:@selector(pick:)];
        s.bordered = NO;
        s.tag = i;
        [wall addSubview:s];
        [all addObject:s];
    }
    wall.shots = all;
    others = button(@"Six Others", @selector(others:));
    near = button(@"More Like This One", @selector(near:));
    use = button(@"Use It", @selector(use:));
    use.keyEquivalent = @"\r";
    bar = glass(solid(row(@[button(@"Cancel", @selector(leave:)), others, near, use], 8, NSEdgeInsetsMake(8, 12, 8, 12))), 24);
    [wall addSubview:bar];
    [NSLayoutConstraint activateConstraints:@[[bar.centerXAnchor constraintEqualToAnchor:wall.centerXAnchor], [bar.heightAnchor constraintEqualToConstant:48], [bar.bottomAnchor constraintEqualToAnchor:wall.bottomAnchor constant:-16]]];
    [over addSubview:wall];
    [wall arrange];
}

static void ask(int what) {
    NSSize s = [canvas convertSizeToBacking:[places(over.bounds.size)[0] rectValue].size];
    happened_to(SIX, what, fabs(s.width), fabs(s.height), 0, 0);
}
void ask_six(void) { ask(SHOW); }
void ask_looks(void) { ask(LOOKS); }

// {"name": of all of them, "names": [of the six], "near": whether the first is what the others are close to}
void kiln_window_six(const uint8_t *json, size_t n) {
    @autoreleasepool {
        NSDictionary *d = n ? [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:json length:n] options:0 error:NULL] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!over) return;
            if (!d) {
                if (!wall) return;
                NSView *old = wall;
                wall = nil;
                present(old, NO);
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 3), dispatch_get_main_queue(), ^{ [old removeFromSuperview]; });
                [canvas.window makeFirstResponder:canvas];
                return;
            }
            BOOL new = !wall;
            if (new) build();
            wall.accessibilityLabel = d[@"name"];
            NSArray *names = d[@"names"];
            BOOL close = [d[@"near"] boolValue];
            for (int i = 0; i < 6; i++) {
                Shot *s = wall.shots[i];
                s.title = i < (int)names.count ? names[i] : @"";
                s.hidden = i >= (int)names.count;
                s.accessibilityLabel = s.title;
                s.photo = nil;
            }
            [wall choose:close ? 0 : -1];
            if (!new) return;
            present(wall, YES);
            [canvas.window makeFirstResponder:wall];
        });
    }
}

void kiln_window_tile(uint32_t which, const uint8_t *rgba, size_t n, uint32_t w, uint32_t h) {
    @autoreleasepool {
        NSImage *i = image_of(rgba, n, w, h);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!i || which >= wall.shots.count) return;
            wall.shots[which].photo = i;
            wall.shots[which].needsDisplay = YES;
        });
    }
}

void build_six(NSView *on, NSView *picture) {
    over = on;
    canvas = picture;
}
