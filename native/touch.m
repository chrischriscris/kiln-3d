// What goes with a thing that is touched: the line around it, its two knobs, and the card. What is on the card and what
// it does is decided in Blood. This only knows how a Mac shows such things.
#include "window.h"
// Blood's threads have no pool of their own, so whatever they call here brings one.

static NSView *over, *canvas, *low;

// Lies over the picture, and lets everything through to it.
@interface Marks : NSView
@end
@implementation Marks
- (BOOL)isFlipped { return YES; }
- (NSView *)hitTest:(NSPoint)_ { return nil; }
@end

// ---- The line and the knobs.

static Marks *marks;
static CALayer *line, *grips[2];
static CAShapeLayer *ring, *stem, *way, *ink, *bones[2];
static NSMutableArray<CALayer *> *stops, *dots;
// Where that way goes, keys first, and how many of those there are.
static NSMutableArray<NSValue *> *steps;
static NSUInteger step_keys;

static CAShapeLayer *stroke(CGFloat wide) {
    CAShapeLayer *l = [CAShapeLayer layer];
    l.strokeColor = NSColor.whiteColor.CGColor;
    l.fillColor = nil;
    l.lineWidth = wide;
    l.lineCap = kCALineCapRound;
    return l;
}
static void shade(CALayer *l) {
    l.shadowOpacity = 0.35;
    l.shadowRadius = 3;
    l.shadowOffset = NSMakeSize(0, 1);
}

CALayer *grip(NSString *sign) {
    CGFloat size = 24;
    CALayer *l = [CALayer layer], *in = [CALayer layer];
    l.bounds = NSMakeRect(0, 0, size, size);
    l.cornerRadius = size / 2;
    l.backgroundColor = NSColor.whiteColor.CGColor;
    shade(l);
    NSImageSymbolConfiguration *c = [[NSImageSymbolConfiguration configurationWithPointSize:11 weight:NSFontWeightBold] configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[[NSColor colorWithWhite:0.1 alpha:1]]]];
    NSImage *i = [symbol(sign, nil) imageWithSymbolConfiguration:c];
    in.contents = [i layerContentsForContentsScale:2];
    in.contentsScale = 2;
    in.bounds = NSMakeRect(0, 0, i.size.width, i.size.height);
    in.position = NSMakePoint(size / 2, size / 2);
    [l addSublayer:in];
    return l;
}

// White next to the thing and dark further out, so that it shows on anything. By distance, in twentieths of a point.
static const uint32_t *tones(void) {
    static uint32_t t[256];
    if (!t[1]) for (int i = 0; i < 255; i++) {
        double d = i / 20.0, white = fmin(fmax(2.7 - d, 0), 1), dark = 0.34 * exp(-fmax(d - 2, 0) / 3) * fmin((12.7 - d) / 3, 1);
        double a = white + dark * (1 - white);
        uint32_t w = lround(white * 255);
        t[i] = (uint32_t)lround(a * 255) << 24 | w << 16 | w << 8 | w;
    }
    return t;
}

static void quietly(void (^change)(void)) {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    change();
    [CATransaction commit];
}

// `far` has one byte for each of `w` by `h` spots. They go to that part of the picture, whose sides are 1.
void kiln_window_outline(const uint8_t *far, size_t n, uint32_t w, uint32_t h, float x, float y, float wide, float tall) {
    @autoreleasepool {
        CGImageRef i = NULL;
        if (n && n >= (size_t)w * h) {
            const uint32_t *t = tones();
            NSMutableData *d = [NSMutableData dataWithLength:(size_t)w * h * 4];
            uint32_t *out = d.mutableBytes;
            for (size_t k = 0; k < (size_t)w * h; k++) out[k] = t[far[k]];
            CGDataProviderRef p = CGDataProviderCreateWithCFData((__bridge CFDataRef)d);
            CGColorSpaceRef c = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
            i = CGImageCreate(w, h, 8, 32, (size_t)w * 4, c, kCGBitmapByteOrder32Little | (uint32_t)kCGImageAlphaPremultipliedFirst, p, NULL, true, kCGRenderingIntentDefault);
            CGColorSpaceRelease(c);
            CGDataProviderRelease(p);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            quietly(^{
                NSSize s = marks.bounds.size;
                line.hidden = !i;
                line.contents = (__bridge id)i;
                line.frame = NSMakeRect(x * s.width, y * s.height, wide * s.width, tall * s.height);
            });
            if (i) CGImageRelease(i);
        });
    }
}

// The turning knob, the sizing knob, where its stem starts, then the arc.
void kiln_window_knobs(const float *places, size_t n) {
    @autoreleasepool {
        NSData *d = [NSData dataWithBytes:places length:n * 4];
        dispatch_async(dispatch_get_main_queue(), ^{
            const float *p = d.bytes;
            NSSize s = marks.bounds.size;
            NSPoint (^at)(size_t) = ^(size_t i) { return NSMakePoint(p[i * 2] * s.width, p[i * 2 + 1] * s.height); };
            quietly(^{
                for (CALayer *l in @[grips[0], grips[1], ring, stem]) l.hidden = n < 10;
                if (n < 10) return;
                grips[0].position = at(0);
                grips[1].position = at(1);
                CGMutablePathRef a = CGPathCreateMutable(), b = CGPathCreateMutable();
                CGPathMoveToPoint(a, NULL, at(1).x, at(1).y);
                CGPathAddLineToPoint(a, NULL, at(2).x, at(2).y);
                for (size_t i = 3; i < n / 2; i++) (i == 3 ? CGPathMoveToPoint : CGPathAddLineToPoint)(b, NULL, at(i).x, at(i).y);
                stem.path = a;
                ring.path = b;
                CGPathRelease(a);
                CGPathRelease(b);
            });
        });
    }
}

// The way that a thing goes: how many keys it has, where they are, then the dots between them, one for each moment.
void kiln_window_way(const float *places, size_t n, int32_t picked) {
    @autoreleasepool {
        NSData *d = [NSData dataWithBytes:places length:n * 4];
        dispatch_async(dispatch_get_main_queue(), ^{
            const float *p = d.bytes;
            NSSize s = marks.bounds.size;
            NSUInteger keys = n ? (NSUInteger)p[0] : 0;
            NSPoint (^at)(size_t) = ^(size_t i) { return NSMakePoint(p[1 + i * 2] * s.width, p[2 + i * 2] * s.height); };
            [steps removeAllObjects];
            step_keys = keys;
            for (size_t i = 0; i < (n - (n > 0)) / 2; i++) [steps addObject:[NSValue valueWithPoint:at(i)]];
            quietly(^{
                way.hidden = !keys;
                CGMutablePathRef a = CGPathCreateMutable();
                for (size_t i = keys; i < (n - (n > 0)) / 2; i++) CGPathAddEllipseInRect(a, NULL, NSMakeRect(at(i).x - 2.25, at(i).y - 2.25, 4.5, 4.5));
                way.path = a;
                CGPathRelease(a);
                while (stops.count < keys) {
                    CALayer *l = [CALayer layer];
                    l.borderColor = NSColor.whiteColor.CGColor;
                    shade(l);
                    [marks.layer insertSublayer:l above:way];
                    [stops addObject:l];
                }
                for (NSUInteger i = 0; i < stops.count; i++) {
                    CALayer *l = stops[i];
                    l.hidden = i >= keys;
                    if (l.hidden) continue;
                    BOOL this = (int32_t)i == picked;
                    CGFloat size = this ? 18 : 14;
                    l.bounds = NSMakeRect(0, 0, size, size);
                    l.cornerRadius = size / 2;
                    l.borderWidth = this ? 3 : 0;
                    l.backgroundColor = (this ? NSColor.systemYellowColor : NSColor.whiteColor).CGColor;
                    l.position = at(i);
                }
            });
        });
    }
}

// Dots that hands can take hold of: where each is and how it looks, by threes. Lines go under them, by both ends. The
// looks are those in `inside.blood`: a point, the picked one, a handle, a joint, the end of a limb, the middle that a
// shape turns around, a picked joint, and a point behind the thing.
void kiln_window_dots(const float *spots, size_t n, const float *lines, size_t m) {
    @autoreleasepool {
        NSData *d = [NSData dataWithBytes:spots length:n * 4], *e = [NSData dataWithBytes:lines length:m * 4];
        dispatch_async(dispatch_get_main_queue(), ^{
            const float *p = d.bytes, *q = e.bytes;
            NSSize s = marks.bounds.size;
            static const CGFloat sizes[] = {9, 12, 8, 12, 17, 13, 17, 8};
            quietly(^{
                CGMutablePathRef a = CGPathCreateMutable();
                for (size_t i = 0; i + 3 < m; i += 4) {
                    CGPathMoveToPoint(a, NULL, q[i] * s.width, q[i + 1] * s.height);
                    CGPathAddLineToPoint(a, NULL, q[i + 2] * s.width, q[i + 3] * s.height);
                }
                // From a picked point to its handles.
                for (size_t i = 0; i + 2 < n; i += 3) if (p[i + 2] == 1) for (size_t k = 0; k + 2 < n; k += 3) if (p[k + 2] == 2) {
                    CGPathMoveToPoint(a, NULL, p[i] * s.width, p[i + 1] * s.height);
                    CGPathAddLineToPoint(a, NULL, p[k] * s.width, p[k + 1] * s.height);
                }
                for (int i = 0; i < 2; i++) bones[i].hidden = CGPathIsEmpty(a), bones[i].path = a;
                CGPathRelease(a);
                while (dots.count < n / 3) {
                    CALayer *l = [CALayer layer];
                    [marks.layer addSublayer:l];
                    l.shadowOpacity = 0.4;
                    l.shadowRadius = 1.5;
                    l.shadowOffset = NSMakeSize(0, 0.5);
                    [dots addObject:l];
                }
                for (NSUInteger i = 0; i < dots.count; i++) {
                    CALayer *l = dots[i];
                    l.hidden = i >= n / 3;
                    if (l.hidden) continue;
                    int look = (int)p[i * 3 + 2] % 8;
                    CGFloat size = sizes[look];
                    BOOL picked = look == 1 || look == 6, hollow = look == 5;
                    l.bounds = NSMakeRect(0, 0, size, size);
                    l.cornerRadius = size / 2;
                    l.borderWidth = hollow ? 2.5 : 2;
                    l.borderColor = (hollow || picked ? NSColor.whiteColor : look >= 3 && look < 7 ? [NSColor colorWithWhite:0.12 alpha:0.9] : NSColor.controlAccentColor).CGColor;
                    l.backgroundColor = (hollow ? NSColor.clearColor : picked ? NSColor.controlAccentColor : look == 2 ? NSColor.controlAccentColor : NSColor.whiteColor).CGColor;
                    l.opacity = look == 7 ? 0.45 : 1;
                    l.position = NSMakePoint(p[i * 3] * s.width, p[i * 3 + 1] * s.height);
                }
            });
        });
    }
}

// The line that a hand draws, until the picture has it. Colours come as light, and `wide` is in points.
void kiln_window_ink(const float *places, size_t n, float r, float g, float b, float wide, uint32_t how) {
    @autoreleasepool {
        NSData *d = [NSData dataWithBytes:places length:n * 4];
        dispatch_async(dispatch_get_main_queue(), ^{
            const float *p = d.bytes;
            NSSize s = marks.bounds.size;
            quietly(^{
                ink.hidden = n < 4;
                CGMutablePathRef a = CGPathCreateMutable();
                for (size_t i = 0; i + 1 < n; i += 2) (i ? CGPathAddLineToPoint : CGPathMoveToPoint)(a, NULL, p[i] * s.width, p[i + 1] * s.height);
                if (how & 1 && n > 3) CGPathCloseSubpath(a);
                double c[3] = {r, g, b};
                for (int i = 0; i < 3; i++) c[i] = c[i] <= 0.0031308 ? c[i] * 12.92 : 1.055 * pow(c[i], 1 / 2.4) - 0.055;
                NSColor *paint = [NSColor colorWithSRGBRed:c[0] green:c[1] blue:c[2] alpha:1];
                ink.path = a;
                ink.strokeColor = paint.CGColor;
                ink.fillColor = how & 2 ? [paint colorWithAlphaComponent:0.35].CGColor : NULL;
                ink.lineWidth = fmax(wide, 0.75);
                CGPathRelease(a);
            });
        });
    }
}

// ---- The card.

static const CGFloat WIDE = 308, ROOM = 18;
// Rows from here on have words in them.
enum { WORDS_ROW = 30, WORDS_END = 40 };
static BOOL has_words(NSInteger row) { return row >= WORDS_ROW && row < WORDS_END; }
static NSView *card;
static NSLayoutConstraint *card_x, *card_y;
static NSMutableDictionary<NSNumber *, NSImage *> *pictures;
static NSMutableDictionary<NSNumber *, NSView *> *controls;
static NSString *built;
static NSTextField *about, *remark;
// What of the thing is held as it is.
static NSButton *hold;
static NSArray<NSDictionary *> *holds;
NSView *card_view(void) { return card; }
BOOL card_out(void) { return !card.hidden && card.alphaValue > 0; }
static NSPopover *more;

// A material, as a small sphere of it.
@interface Ball : NSButton
@end
@implementation Ball
- (NSSize)intrinsicContentSize { return NSMakeSize(38, 38); }
- (void)drawRect:(NSRect)_ {
    NSRect b = self.bounds;
    if (self.state == NSControlStateValueOn) {
        NSBezierPath *r = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(b, 1.25, 1.25)];
        r.lineWidth = 2.5;
        [NSColor.labelColor setStroke];
        [r stroke];
    }
    NSRect in = NSInsetRect(b, 4, 4);
    NSImage *i = pictures[@(self.tag)];
    [NSGraphicsContext saveGraphicsState];
    [[NSBezierPath bezierPathWithOvalInRect:in] addClip];
    if (i) [i drawInRect:in fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:self.highlighted ? 0.75 : 1 respectFlipped:YES hints:nil];
    else [NSColor.quaternaryLabelColor setFill], NSRectFill(in);
    [NSGraphicsContext restoreGraphicsState];
}
- (NSRect)focusRingMaskBounds { return self.bounds; }
- (void)drawFocusRingMask { [[NSBezierPath bezierPathWithOvalInRect:self.bounds] fill]; }
@end

@interface Fingers : NSObject <NSPopoverDelegate, NSTextFieldDelegate>
@end
@implementation Fingers
- (void)pick:(Ball *)b {
    [more close];
    happened_to(BALL, (uint32_t)[b.identifier integerValue], 0, 0, 0, 0);
}
- (void)slid:(NSSlider *)s {
    // The last word comes with the finger that leaves, or with a key.
    BOOL going = NSApp.currentEvent.type == NSEventTypeLeftMouseDown || NSApp.currentEvent.type == NSEventTypeLeftMouseDragged;
    happened_to(SET, (uint32_t)s.tag, s.floatValue, 0, 0, !going);
}
- (void)coloured:(NSColorWell *)w {
    NSColor *c = [w.color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    double v[3] = {c.redComponent, c.greenComponent, c.blueComponent};
    for (int i = 0; i < 3; i++) v[i] = fmin(fmax(v[i], 0), 1), v[i] = v[i] <= 0.04045 ? v[i] / 12.92 : pow((v[i] + 0.055) / 1.055, 2.4);
    happened_to(SET, (uint32_t)w.tag, v[0], v[1], v[2], 0);
}
// Words show while they are typed, and stay once that is over.
- (void)controlTextDidChange:(NSNotification *)n {
    NSTextField *f = n.object;
    if (has_words(f.tag)) told((Deed){WORDS, (uint32_t)f.tag, 0, 0, 0, 0}, f.stringValue);
}
- (BOOL)control:(NSControl *)c textView:(NSTextView *)_ doCommandBySelector:(SEL)s {
    if (!has_words(c.tag) || (s != @selector(insertNewline:) && s != @selector(cancelOperation:))) return NO;
    [c.window makeFirstResponder:canvas];
    return YES;
}
- (void)pressed:(NSButton *)b { happened_to(SET, (uint32_t)b.tag, 0, 0, 0, 1); }
- (void)picked:(NSPopUpButton *)b { happened_to(SET, (uint32_t)b.tag, b.indexOfSelectedItem, 0, 0, 1); }
- (void)controlTextDidEndEditing:(NSNotification *)n {
    NSTextField *f = n.object;
    if (has_words(f.tag)) {
        told((Deed){WORDS, (uint32_t)f.tag, 0, 0, 0, 1}, f.stringValue);
        return;
    }
    NSString *t = [f.stringValue stringByReplacingOccurrencesOfString:@"," withString:@"."], *was = f.identifier;
    double v = 0;
    NSScanner *s = [NSScanner scannerWithString:t];
    if ([t isEqual:was]) return;
    // "30 cm" is as good as "0.3".
    BOOL number = [s scanDouble:&v];
    NSString *unit = [[t substringFromIndex:s.scanLocation] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].lowercaseString;
    NSNumber *times = f.tag >= 13 && f.tag < 16 ? @{@"": @1, @"°": @1}[unit] : @{@"": @1, @"m": @1, @"cm": @0.01, @"mm": @0.001, @"in": @0.0254, @"ft": @0.3048}[unit];
    v *= times.doubleValue;
    if (!number || !times || (f.tag >= 16 && v == 0)) {
        f.stringValue = was;
        NSBeep();
        return;
    }
    happened_to(SET, (uint32_t)f.tag, v, 0, 0, 1);
}
- (void)numbers:(id)_ { happened(NUMBERS, 0, 0, 0, 0); }
- (void)six:(id)_ { ask_six(); }
- (void)copyThing:(id)_ { happened(DUPLICATE, 0, 0, 0, 0); }
- (void)deleteThing:(id)_ { happened_to(DELETE, 1, 0, 0, 0, 0); }
- (void)go:(id)_ { happened_to(KEY, 7, 0, 0, 0, 1); }
// What one set by hand has a tick. It can be let go of there, and other things held.
- (void)holds:(NSButton *)b {
    NSMenu *m = [NSMenu new];
    if (@available(macOS 14.0, *)) [m addItem:[NSMenuItem sectionHeaderWithTitle:@"Set by You"]];
    for (NSDictionary *h in holds) {
        NSMenuItem *i = [m addItemWithTitle:h[@"name"] action:@selector(held:) keyEquivalent:@""];
        i.target = self;
        i.tag = [h[@"id"] integerValue];
        i.state = [h[@"on"] boolValue];
    }
    [m popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSMaxY(b.bounds) + 6) inView:b];
}
- (void)held:(NSMenuItem *)i { told((Deed){HOLD, (uint32_t)i.tag, !i.state, 0, 0, 0}, @""); }
- (void)more:(NSButton *)b {
    if (more.shown) { [more close]; return; }
    happened(MORE, 0, 0, 0, 0);
    [more showRelativeToRect:b.bounds ofView:b preferredEdge:NSRectEdgeMaxY];
}
@end
static Fingers *fingers;

static NSTextField *words(NSString *s, CGFloat size, NSFontWeight weight, NSColor *color) {
    NSTextField *t = [NSTextField labelWithString:s];
    t.font = [NSFont systemFontOfSize:size weight:weight];
    t.textColor = color;
    t.lineBreakMode = NSLineBreakByTruncatingTail;
    [t setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    return t;
}

static NSView *spread(NSArray<NSView *> *views) {
    NSStackView *s = row(views, 8, NSEdgeInsetsZero);
    s.distribution = NSStackViewDistributionEqualSpacing;
    [s.widthAnchor constraintEqualToConstant:WIDE - 2 * ROOM].active = YES;
    return s;
}

static Ball *ball_for(NSDictionary *b, NSUInteger which) {
    Ball *v = [Ball buttonWithTitle:@"" target:fingers action:@selector(pick:)];
    v.bordered = NO;
    v.tag = [b[@"id"] integerValue];
    v.identifier = [@(which) stringValue];
    v.toolTip = v.accessibilityLabel = b[@"name"];
    [v setButtonType:NSButtonTypePushOnPushOff];
    v.state = [b[@"on"] boolValue];
    return v;
}

// A sign with its name below it, as at the top of the window.
@interface Named : NSButton
@property (nonatomic) BOOL under;
@end
@implementation Named
- (NSSize)intrinsicContentSize { return NSMakeSize(ceil([self.title sizeWithAttributes:@{NSFontAttributeName: self.font}].width) + 8, 46); }
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *a in self.trackingAreas.copy) if (a.owner == self) [self removeTrackingArea:a];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect owner:self userInfo:nil]];
}
- (void)mouseEntered:(NSEvent *)_ { self.under = YES; self.needsDisplay = YES; }
- (void)mouseExited:(NSEvent *)_ { self.under = NO; self.needsDisplay = YES; }
- (void)drawRect:(NSRect)_ {
    NSRect b = self.bounds;
    BOOL on = self.state == NSControlStateValueOn;
    if (on || self.under || self.highlighted) {
        [[NSColor.labelColor colorWithAlphaComponent:on ? 0.16 : self.highlighted ? 0.2 : 0.09] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:b xRadius:10 yRadius:10] fill];
    }
    NSColor *ink = NSColor.labelColor;
    NSImage *i = [self.image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithHierarchicalColor:ink]];
    NSSize s = i.size, t = [self.title sizeWithAttributes:@{NSFontAttributeName: self.font}];
    [i drawInRect:NSMakeRect(NSMidX(b) - s.width / 2, 16 - s.height / 2, s.width, s.height) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
    [self.title drawAtPoint:NSMakePoint(NSMidX(b) - t.width / 2, 29) withAttributes:@{NSFontAttributeName: self.font, NSForegroundColorAttributeName: ink}];
}
@end
static NSButton *tool(NSString *sign, NSString *name, NSString *about, SEL what) {
    NSButton *b = [Named buttonWithTitle:name image:[symbol(sign, name) imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:15 weight:NSFontWeightMedium]] target:fingers action:what];
    b.bordered = NO;
    b.font = [NSFont systemFontOfSize:10.5];
    b.toolTip = about;
    b.accessibilityLabel = name;
    return b;
}

NSColor *color_of(NSString *hex) {
    unsigned v = 0;
    [[NSScanner scannerWithString:[hex substringFromIndex:1]] scanHexInt:&v];
    return [NSColor colorWithSRGBRed:(v >> 16) / 255.0 green:(v >> 8 & 255) / 255.0 blue:(v & 255) / 255.0 alpha:1];
}

static NSViewController *shelf(NSArray<NSDictionary *> *balls) {
    NSMutableArray *rows = [NSMutableArray new];
    for (NSUInteger i = 0; i < balls.count; i += 6) {
        NSMutableArray *r = [NSMutableArray new];
        for (NSUInteger k = i; k < MIN(i + 6, balls.count); k++) [r addObject:ball_for(balls[k], k)];
        [rows addObject:r];
    }
    NSGridView *all = [NSGridView gridViewWithViews:rows];
    all.rowSpacing = all.columnSpacing = 6;
    NSViewController *c = [NSViewController new];
    c.view = [NSView new];
    all.translatesAutoresizingMaskIntoConstraints = NO;
    [c.view addSubview:all];
    [NSLayoutConstraint activateConstraints:@[[all.leadingAnchor constraintEqualToAnchor:c.view.leadingAnchor constant:14], [c.view.trailingAnchor constraintEqualToAnchor:all.trailingAnchor constant:14], [all.topAnchor constraintEqualToAnchor:c.view.topAnchor constant:14], [c.view.bottomAnchor constraintEqualToAnchor:all.bottomAnchor constant:14]]];
    return c;
}

// Everything on the card. `controls` has what may get other values later, by number.
static NSView *contents(NSDictionary *d) {
    NSMutableArray<NSView *> *all = [NSMutableArray new];
    NSColor *soft = NSColor.secondaryLabelColor;
    BOOL open = [d[@"open"] boolValue];
    about = words(d[@"about"], 13, NSFontWeightRegular, soft);
    NSTextField *title = words(d[@"title"], 22, NSFontWeightBold, NSColor.labelColor);
    [title setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow + 1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    hold = nil;
    NSView *end = about;
    if ([d[@"holds"] count]) {
        hold = [NSButton buttonWithImage:symbol(@"hand.raised", nil) target:fingers action:@selector(holds:)];
        hold.bordered = NO;
        hold.accessibilityLabel = @"Set by You";
        hold.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightMedium];
        [hold setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
        end = row(@[about, hold], 7, NSEdgeInsetsZero);
        ((NSStackView *)end).alignment = NSLayoutAttributeCenterY;
    }
    NSStackView *head = (NSStackView *)spread(@[title, end]);
    head.alignment = NSLayoutAttributeFirstBaseline;
    [all addObject:head];

    NSArray<NSDictionary *> *balls = d[@"balls"];
    if (balls.count) {
        NSMutableArray *r = [NSMutableArray new];
        for (NSUInteger i = 0; i < MIN(balls.count, 5); i++) [r addObject:ball_for(balls[i], i)];
        if (balls.count > 5) {
            NSButton *b = [NSButton buttonWithImage:symbol(@"ellipsis.circle", @"More materials") target:fingers action:@selector(more:)];
            b.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:22 weight:NSFontWeightRegular];
            b.bordered = NO;
            b.toolTip = b.accessibilityLabel = @"More materials";
            [r addObject:b];
        }
        [all addObject:spread(r)];
        more.contentViewController = shelf(balls);
    }
    for (NSDictionary *o in d[@"rows"]) {
        NSNumber *k = o[@"id"];
        if ([o[@"kind"] isEqual:@"color"]) {
            NSColorWell *w = [NSColorWell new];
            if (@available(macOS 13.0, *)) w.colorWellStyle = NSColorWellStyleMinimal;
            w.tag = k.integerValue;
            w.target = fingers;
            w.action = @selector(coloured:);
            w.accessibilityLabel = o[@"name"];
            [w.widthAnchor constraintEqualToConstant:52].active = YES;
            [w.heightAnchor constraintEqualToConstant:26].active = YES;
            controls[k] = w;
            [all addObject:spread(@[words(o[@"name"], 13, NSFontWeightRegular, soft), w])];
            continue;
        }
        if ([o[@"kind"] isEqual:@"words"]) {
            NSTextField *f = [NSTextField textFieldWithString:@""];
            f.font = [NSFont systemFontOfSize:15];
            f.tag = k.integerValue;
            f.delegate = fingers;
            f.toolTip = f.accessibilityLabel = o[@"name"];
            f.lineBreakMode = NSLineBreakByWordWrapping;
            f.maximumNumberOfLines = 5;
            f.cell.scrollable = NO;
            f.cell.wraps = YES;
            f.preferredMaxLayoutWidth = WIDE - 2 * ROOM;
            [f.widthAnchor constraintEqualToConstant:WIDE - 2 * ROOM].active = YES;
            controls[k] = f;
            [all addObject:f];
            continue;
        }
        if ([o[@"kind"] isEqual:@"choice"]) {
            NSPopUpButton *b = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
            [b addItemsWithTitles:o[@"choices"]];
            b.tag = k.integerValue;
            b.target = fingers;
            b.action = @selector(picked:);
            b.accessibilityLabel = o[@"name"];
            [b.widthAnchor constraintEqualToConstant:150].active = YES;
            controls[k] = b;
            [all addObject:spread(@[words(o[@"name"], 13, NSFontWeightRegular, soft), b])];
            continue;
        }
        if ([o[@"kind"] isEqual:@"buttons"]) {
            NSMutableArray<NSView *> *r = [NSMutableArray new];
            for (NSDictionary *one in o[@"items"]) {
                NSButton *b = [NSButton buttonWithTitle:one[@"name"] target:fingers action:@selector(pressed:)];
                b.tag = [one[@"id"] integerValue];
                b.controlSize = NSControlSizeLarge;
                [r addObject:b];
            }
            NSStackView *s = row(r, 8, NSEdgeInsetsZero);
            s.distribution = NSStackViewDistributionFillEqually;
            [s.widthAnchor constraintEqualToConstant:WIDE - 2 * ROOM].active = YES;
            [all addObject:s];
            continue;
        }
        NSSlider *s = [NSSlider sliderWithValue:0 minValue:0 maxValue:1 target:fingers action:@selector(slid:)];
        s.continuous = YES;
        // The colours are in the picture.
        s.trackFillColor = NSColor.labelColor;
        s.tag = k.integerValue;
        s.accessibilityLabel = [NSString stringWithFormat:@"%@ to %@", o[@"less"], o[@"more"]];
        [s.widthAnchor constraintEqualToConstant:WIDE - 2 * ROOM].active = YES;
        controls[k] = s;
        NSTextField *says = words(@"", 13, NSFontWeightSemibold, NSColor.labelColor);
        says.hidden = !open;
        controls[@(-k.integerValue)] = says;
        NSStackView *one = row(@[spread(@[words(o[@"less"], 13, NSFontWeightRegular, soft), says, words(o[@"more"], 13, NSFontWeightRegular, soft)]), s], 5, NSEdgeInsetsZero);
        one.orientation = NSUserInterfaceLayoutOrientationVertical;
        [all addObject:one];
    }
    if (open) for (NSDictionary *o in d[@"numbers"]) {
        NSMutableArray *r = [NSMutableArray new];
        for (int i = 0; i < 3; i++) {
            NSTextField *f = [NSTextField textFieldWithString:@""];
            f.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
            f.alignment = NSTextAlignmentRight;
            f.tag = [o[@"id"] integerValue] + i;
            f.delegate = fingers;
            f.enabled = ![o[@"fixed"] boolValue];
            if (!f.enabled) f.toolTip = @"Changes over time";
            f.accessibilityLabel = o[@"names"][i];
            [f.widthAnchor constraintEqualToConstant:80].active = YES;
            controls[@(f.tag)] = f;
            NSStackView *one = row(@[words(o[@"names"][i], 11, NSFontWeightRegular, soft), f], 3, NSEdgeInsetsZero);
            one.orientation = NSUserInterfaceLayoutOrientationVertical;
            one.alignment = NSLayoutAttributeLeading;
            [r addObject:one];
        }
        [all addObject:spread(r)];
    }
    remark = [NSTextField wrappingLabelWithString:@""];
    remark.font = [NSFont systemFontOfSize:12];
    remark.textColor = soft;
    remark.selectable = NO;
    [remark.widthAnchor constraintEqualToConstant:WIDE - 2 * ROOM].active = YES;
    [all addObject:remark];

    BOOL moves = [d[@"moves"] boolValue];
    NSButton *digits = tool(@"number", @"Numbers", @"Exact place, turn and size", @selector(numbers:));
    NSButton *six = tool(@"square.grid.3x2", @"Variations", @"Six versions of it to choose from (⌥⌘6)", @selector(six:));
    NSButton *go = tool(@"point.topleft.down.to.point.bottomright.curvepath", moves ? @"Stop Moving" : @"Animate", moves ? @"Takes its movement away and leaves it where it is now" : @"Make it move from here to another place", @selector(go:));
    NSButton *copy = tool(@"plus.square.on.square", @"Copy", @"Another one beside it (⌘D)", @selector(copyThing:)), *trash = tool(@"trash", @"Delete", @"Delete (⌫)", @selector(deleteThing:));
    [digits setButtonType:NSButtonTypePushOnPushOff];
    digits.state = open;
    NSString *some = d[@"tools"];
    if (![some isEqual:@"none"]) {
        NSArray *these = some ? [some isEqual:@"shape"] ? @[go, copy, trash] : @[go] : [d[@"alone"] boolValue] ? @[digits, go, copy, trash] : @[digits, six, go, copy, trash];
        NSStackView *tools = row(these, 4, NSEdgeInsetsZero);
        if (these.count > 3) {
            tools.distribution = NSStackViewDistributionEqualSpacing;
            [tools.widthAnchor constraintEqualToConstant:WIDE - 2 * ROOM].active = YES;
        }
        [all addObject:tools];
    }

    NSStackView *s = row(all, 14, NSEdgeInsetsMake(ROOM - 2, ROOM, ROOM, ROOM));
    s.orientation = NSUserInterfaceLayoutOrientationVertical;
    s.alignment = NSLayoutAttributeLeading;
    [s setHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationVertical];
    return s;
}

// The values, into what is there.
static void fill(NSDictionary *d) {
    about.stringValue = d[@"about"];
    remark.stringValue = d[@"note"];
    remark.hidden = !remark.stringValue.length;
    holds = d[@"holds"];
    NSMutableArray *on = [NSMutableArray new];
    for (NSDictionary *h in holds) if ([h[@"on"] boolValue]) [on addObject:h[@"name"]];
    hold.image = symbol(on.count ? @"hand.raised.fill" : @"hand.raised", @"Set by You");
    hold.contentTintColor = on.count ? NSColor.labelColor : NSColor.tertiaryLabelColor;
    hold.toolTip = on.count ? [NSString stringWithFormat:@"Set by you: %@. The agent leaves that alone.", [on componentsJoinedByString:@", "]] : @"Nothing here is set by you";
    for (NSDictionary *o in d[@"rows"]) {
        NSView *v = controls[o[@"id"]];
        if ([v isKindOfClass:NSColorWell.class]) ((NSColorWell *)v).color = color_of(o[@"value"]);
        else if ([v isKindOfClass:NSPopUpButton.class]) [(NSPopUpButton *)v selectItemAtIndex:[o[@"value"] integerValue]];
        else if ([v isKindOfClass:NSTextField.class]) {
            // Not under the fingers of someone who types.
            if (!((NSTextField *)v).currentEditor) ((NSTextField *)v).stringValue = o[@"value"];
        }
        else {
            ((NSSlider *)v).doubleValue = [o[@"value"] doubleValue];
            ((NSTextField *)controls[@(-[o[@"id"] integerValue])]).stringValue = o[@"says"];
        }
    }
    for (NSDictionary *o in d[@"numbers"]) for (int i = 0; i < 3; i++) {
        NSTextField *f = (NSTextField *)controls[@([o[@"id"] integerValue] + i)];
        // What it was goes along, to tell whether someone changed it.
        f.stringValue = f.identifier = [NSString stringWithFormat:[o[@"unit"] isEqual:@"m"] ? @"%.6g m" : @"%.6g%@", [o[@"values"][i] doubleValue], o[@"unit"]];
    }
}

// Beside the thing, on the side with more room, and clear of everything else.
static void put_beside(NSRect r) {
    [card layoutSubtreeIfNeeded];
    NSSize s = over.bounds.size, c = card.fittingSize;
    CGFloat left = r.origin.x * s.width, right = NSMaxX(r) * s.width, edge = 16, first = fmax(edge, tools_room() + 8), gap = 34, most = s.width - talk_room() - c.width - edge;
    BOOL roomy = s.width - talk_room() - right >= left;
    CGFloat x = roomy ? fmax(fmin(right + gap, most), first) : fmax(fmin(left - gap - c.width, most), first);
    CGFloat floor = s.height - edge - (low.frame.size.height > 1 ? low.frame.size.height + 20 : 0);
    CGFloat y = fmax(fmin(NSMidY(r) * s.height - c.height / 2, floor - c.height), 14);
    // Something that moves has its way beside it, and that should stay in sight as well.
    if (steps.count) {
        CGFloat other = roomy ? fmax(fmin(left - gap - c.width, most), edge) : fmin(right + gap, most), tools = fmax(72, tools_room() + 8), least = 1e9, best = x;
        CGFloat all[] = {x, other, most, fmin(tools, most)};
        for (int i = 0; i < 4; i++) {
            NSRect here = NSInsetRect(NSMakeRect(all[i], y, c.width, c.height), -10, -10), both = NSIntersectionRect(here, NSMakeRect(left, r.origin.y * s.height, right - left, r.size.height * s.height));
            CGFloat bad = i * 0.5 + 30 * both.size.width * both.size.height / fmax((right - left) * r.size.height * s.height, 1);
            for (NSUInteger k = 0; k < steps.count; k++) if (NSPointInRect(steps[k].pointValue, here)) bad += k < step_keys ? 8 : 1;
            if (bad < least) least = bad, best = all[i];
        }
        x = best;
    }
    card_x.constant = round(x);
    card_y.constant = round(y);
}

void make_way(void) {
    CGFloat most = over.bounds.size.width - talk_room() - 16 - card.frame.size.width;
    if (!card.hidden && card_x.constant > most) card_x.animator.constant = fmax(most, 16);
    // And above what is at the bottom, which may have become taller.
    CGFloat floor = over.bounds.size.height - 36 - low.fittingSize.height - card.fittingSize.height;
    BOOL beside = NSMaxX(low.frame) < card_x.constant || NSMinX(low.frame) > card_x.constant + card.frame.size.width;
    if (!card.hidden && !beside && card_y.constant > floor) card_y.animator.constant = fmax(floor, 14);
}

// Everything on it comes as JSON. Nothing takes it away.
void kiln_window_card(const uint8_t *json, size_t n, float x, float y, float wide, float tall) {
    @autoreleasepool {
        NSDictionary *d = n ? [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:json length:n] options:0 error:NULL] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            set_touching(d != nil || x > 0.5);
            if (!d) {
                [more close];
                present(card, NO);
                return;
            }
            fold_question();
            put_controls_aside();
            // Another thing, or other rows, make another card. Otherwise only the values change, under the finger that is on them.
            NSMutableString *what = [NSMutableString stringWithFormat:@"%@ %@ %@", d[@"title"], d[@"open"], d[@"moves"]];
            for (NSDictionary *b in d[@"balls"]) [what appendFormat:@" %@%@", b[@"id"], b[@"on"]];
            for (NSDictionary *r in d[@"rows"]) [what appendFormat:@" %@%lu", r[@"name"] ?: r[@"less"], (unsigned long)[r[@"items"] count]];
            [what appendFormat:@" %@", d[@"tools"]];
            BOOL out = !card.hidden && card.alphaValue > 0;
            // Who types goes on typing, also when the card is another one.
            NSText *typist = [canvas.window.firstResponder isKindOfClass:NSText.class] ? (NSText *)canvas.window.firstResponder : nil;
            NSControl *held = [(id)typist.delegate isKindOfClass:NSTextField.class] ? (id)typist.delegate : nil;
            NSInteger row = held && has_words(held.tag) && [held isDescendantOf:card] && [built hasPrefix:[d[@"title"] stringByAppendingString:@" "]] ? held.tag : 0;
            NSRange caret = typist.selectedRange;
            NSString *half = held.stringValue;
            if (![what isEqual:built]) {
                built = what;
                [controls removeAllObjects];
                NSView *in = solid(contents(d));
                for (NSView *v in card.subviews.copy) if (!card.translatesAutoresizingMaskIntoConstraints && v.identifier) [v removeFromSuperview];
                if (@available(macOS 26.0, *)) ((NSGlassEffectView *)card).contentView = in;
                else {
                    in.identifier = @"in";
                    [card addSubview:in];
                    [NSLayoutConstraint activateConstraints:@[[in.leadingAnchor constraintEqualToAnchor:card.leadingAnchor], [in.trailingAnchor constraintEqualToAnchor:card.trailingAnchor], [in.topAnchor constraintEqualToAnchor:card.topAnchor], [in.bottomAnchor constraintEqualToAnchor:card.bottomAnchor]]];
                }
            } else row = 0;
            fill(d);
            NSSize s = over.bounds.size;
            NSRect thing = NSMakeRect(x * s.width, y * s.height, wide * s.width, tall * s.height), both = NSIntersectionRect(thing, NSMakeRect(card_x.constant, card_y.constant, card.frame.size.width, card.frame.size.height));
            if (!out || both.size.width * both.size.height > 0.25 * thing.size.width * thing.size.height) put_beside(NSMakeRect(x, y, wide, tall));
            else card_y.constant = fmax(fmin(card_y.constant, over.bounds.size.height - 16 - card.fittingSize.height), 14);
            present(card, YES);
            make_way();
            NSTextField *first = (NSTextField *)controls[@(row ?: WORDS_ROW)];
            if (first && (row || [d[@"write"] boolValue])) {
                if (row) first.stringValue = half;
                [first.window makeFirstResponder:first];
                if (row) first.currentEditor.selectedRange = caret;
            }
        });
    }
}

NSImage *image_of(const uint8_t *rgba, size_t n, uint32_t w, uint32_t h) {
    if (!n || n < (size_t)w * h * 4) return nil;
    NSBitmapImageRep *r = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:h bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:w * 4 bitsPerPixel:32];
    memcpy(r.bitmapData, rgba, (size_t)w * h * 4);
    r = [r bitmapImageRepByRetaggingWithColorSpace:NSColorSpace.sRGBColorSpace];
    NSImage *i = [[NSImage alloc] initWithSize:NSMakeSize(w / 2.0, h / 2.0)];
    [i addRepresentation:r];
    return i;
}

// What a ball looks like, as RGBA.
void kiln_window_ball(uint32_t which, const uint8_t *rgba, size_t n, uint32_t w, uint32_t h) {
    @autoreleasepool {
        NSImage *i = image_of(rgba, n, w, h);
        if (!i) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            pictures[@(which)] = i;
            for (NSView *top in @[card ?: NSNull.null, more.contentViewController.view ?: NSNull.null]) {
                if ((id)top == NSNull.null) continue;
                NSMutableArray<NSView *> *todo = [NSMutableArray arrayWithObject:top];
                while (todo.count) {
                    NSView *v = todo.lastObject;
                    [todo removeLastObject];
                    if ([v isKindOfClass:Ball.class] && v.tag == which) v.needsDisplay = YES;
                    [todo addObjectsFromArray:v.subviews];
                }
            }
        });
    }
}

BOOL typing(void) { return [canvas.window.firstResponder isKindOfClass:NSText.class]; }

void build_touch(NSView *on, NSView *picture, NSView *bottom) {
    over = on;
    canvas = picture;
    low = bottom;
    fingers = [Fingers new];
    pictures = [NSMutableDictionary new];
    controls = [NSMutableDictionary new];
    marks = [[Marks alloc] initWithFrame:picture.bounds];
    marks.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    marks.wantsLayer = YES;
    [on addSubview:marks positioned:NSWindowAbove relativeTo:picture];
    line = [CALayer layer];
    stops = [NSMutableArray new];
    dots = [NSMutableArray new];
    steps = [NSMutableArray new];
    way = [CAShapeLayer layer];
    way.fillColor = NSColor.whiteColor.CGColor;
    shade(way);
    ring = stroke(3);
    stem = stroke(3);
    shade(ring);
    shade(stem);
    grips[0] = grip(@"arrow.clockwise");
    grips[1] = grip(@"arrow.up.left.and.arrow.down.right");
    ink = stroke(3);
    ink.lineJoin = kCALineJoinRound;
    bones[0] = stroke(3.5);
    bones[0].strokeColor = [NSColor colorWithWhite:0 alpha:0.35].CGColor;
    bones[1] = stroke(1.5);
    for (CALayer *l in @[line, way, ring, stem, grips[0], grips[1], ink, bones[0], bones[1]]) {
        l.hidden = YES;
        [marks.layer addSublayer:l];
    }
    more = [NSPopover new];
    more.behavior = NSPopoverBehaviorTransient;
    card = glass([NSView new], 28);
    card.hidden = YES;
    card.alphaValue = 0;
    [on addSubview:card];
    card_x = [card.leadingAnchor constraintEqualToAnchor:on.leadingAnchor];
    card_y = [card.topAnchor constraintEqualToAnchor:on.topAnchor];
    [NSLayoutConstraint activateConstraints:@[card_x, card_y, [card.widthAnchor constraintEqualToConstant:WIDE]]];
}
