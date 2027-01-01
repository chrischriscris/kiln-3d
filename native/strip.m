// The film as a strip of small frames, the keys on it, and the curve between two of them. What a key is and what becomes
// of it is decided in Blood.
#include "window.h"

enum { OTHER_TRACK, PICK_KEY, KEY_TIME, KEY_CURVE, CURVE_DONE, KEY_PACE, ADD_KEY, SET_GOING, TYPED_TIME };
enum { GRASP_SOUND, PULL_SOUND, DROP_SOUND, SOUND_VOLUME, ADD_SOUND, MUTE_SOUND, PICK_SOUND };
// The sound goes in a lane of its own below the frames, if there is any.
static const CGFloat EDGE = 7, LOW = 44, TALL = 112, LANE = 32;
static NSDictionary *course, *lanes, *shots;
// While a hand has an edge of a shot, the strip keeps showing this long a time, from this far before the start.
static double held_scale, held_shift;
// The small frames of each shot, by its name. So they go along with it when it is moved.
static NSMutableDictionary<NSString *, NSMutableArray *> *clips;
static NSData *shapes;
static NSView *keys_row, *sound_row, *shot_row, *shots_view, *title_row, *titles_view;
static NSLayoutConstraint *titles_high;
static const CGFloat FADE_DOT = 8;

// ---- The strip itself.

@interface Strip : NSControl
@property (nonatomic) double time, duration;
@property (nonatomic) NSMutableArray *stills;
@property (nonatomic) NSLayoutConstraint *tall, *wide;
- (void)drawSigns;
- (NSRect)film;
- (CGFloat)place:(double)t;
- (double)even:(double)t;
- (void)again;
- (void)renewed:(double)length;
@end
static Strip *strip;

@interface Frames : NSView
@end
@interface Signs : NSView
@end

BOOL key_picked(void) { return course && [course[@"picked"] intValue] >= 0; }
BOOL sound_picked(void) { return lanes && [lanes[@"picked"] intValue] >= 0; }
BOOL film_open(void) { return [shots[@"shots"] count] > 0; }
BOOL shot_picked(void) { return film_open() && [shots[@"picked"] intValue] >= 0; }
BOOL title_picked(void) { return film_open() && shots[@"title"]; }
NSString *film_before(void) { return shots[@"back"]; }
static CGFloat lane(void) { return lanes ? LANE : 0; }
static NSArray<NSNumber *> *curve_now(void) { NSArray *c = course[@"curve"]; return c.count == 4 ? c : nil; }

@implementation Frames
- (BOOL)isFlipped { return YES; }
- (BOOL)allowsVibrancy { return NO; }
- (NSView *)hitTest:(NSPoint)_ { return nil; }
// How loud it is, up and down from the middle: so many columns from `from` on.
static void waves(NSRect r, const uint8_t *v, NSUInteger n, NSColor *c) {
    NSBezierPath *p = [NSBezierPath bezierPath];
    CGFloat y = NSMidY(r), high = r.size.height / 2 - 1.5;
    [p moveToPoint:NSMakePoint(NSMinX(r), y)];
    for (NSUInteger i = 0; i < n; i++) [p lineToPoint:NSMakePoint(NSMinX(r) + (i + 0.5) / n * r.size.width, y - v[i] / 255.0 * high)];
    [p lineToPoint:NSMakePoint(NSMaxX(r), y)];
    for (NSUInteger i = n; i-- > 0;) [p lineToPoint:NSMakePoint(NSMinX(r) + (i + 0.5) / n * r.size.width, y + v[i] / 255.0 * high)];
    [p closePath];
    [c setFill];
    [p fill];
}
// Fills a part of the strip with one of them.
static void lay(NSImage *p, NSRect r) {
    NSSize s = p.size;
    CGFloat k = fmin(s.width / r.size.width, s.height / r.size.height);
    [p drawInRect:r fromRect:NSMakeRect((s.width - r.size.width * k) / 2, (s.height - r.size.height * k) / 2, r.size.width * k, r.size.height * k) operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:@{NSImageHintInterpolation: @(NSImageInterpolationHigh)}];
}
// Each shot by itself, as wide as it is long.
- (void)drawShots:(CGFloat)tall {
    for (NSDictionary *d in shots[@"shots"]) {
        double at = [d[@"at"] doubleValue];
        CGFloat a = [strip place:at] - EDGE, b = [strip place:at + [d[@"long"] doubleValue]] - EDGE;
        NSRect r = NSMakeRect(a + 1, 0, fmax(b - a - 2, 1), tall);
        [NSGraphicsContext saveGraphicsState];
        [[NSBezierPath bezierPathWithRoundedRect:r xRadius:fmin(7, r.size.width / 2) yRadius:7] addClip];
        [[NSColor colorWithWhite:[d[@"black"] boolValue] ? 0 : 0.5 alpha:[d[@"black"] boolValue] ? 1 : 0.28] setFill];
        NSRectFillUsingOperation(r, NSCompositingOperationSourceOver);
        NSArray *all = clips[d[@"name"]];
        // While one trims, there may be room for more of them, or fewer.
        NSUInteger n = all.count ? fmax(1, [d[@"cells"] intValue]) : 0;
        for (NSUInteger i = 0; i < n; i++) {
            id p = all[MIN(all.count - 1, i * all.count / n)];
            CGFloat from = floor(r.size.width * i / n), to = floor(r.size.width * (i + 1) / n);
            if (p != NSNull.null && to > from) lay(p, NSMakeRect(NSMinX(r) + from, 0, to - from, tall));
        }
        // What it fades in over shows less and less.
        double fade = [d[@"fade"] doubleValue];
        if (fade > 0) {
            CGFloat end = [strip place:at + fade] - EDGE;
            NSBezierPath *w = [NSBezierPath bezierPath], *line = [NSBezierPath bezierPath];
            [w moveToPoint:NSMakePoint(a, 0)], [w lineToPoint:NSMakePoint(end, 0)], [w lineToPoint:NSMakePoint(a, tall)], [w closePath];
            [[NSColor colorWithWhite:0 alpha:0.6] setFill];
            [w fill];
            [line moveToPoint:NSMakePoint(a, tall)], [line lineToPoint:NSMakePoint(end, 0)];
            line.lineWidth = 1.5;
            [[NSColor colorWithWhite:1 alpha:0.9] setStroke];
            [line stroke];
        }
        [NSGraphicsContext restoreGraphicsState];
    }
}
- (void)drawLane {
    NSRect r = NSMakeRect(0, self.bounds.size.height - LANE + 4, self.bounds.size.width, LANE - 4);
    [NSGraphicsContext saveGraphicsState];
    [[NSBezierPath bezierPathWithRoundedRect:r xRadius:7 yRadius:7] addClip];
    [[NSColor colorWithWhite:0.14 alpha:0.62] setFill];
    NSRectFillUsingOperation(r, NSCompositingOperationSourceOver);
    BOOL one = sound_picked(), quiet = [lanes[@"quiet"] boolValue];
    NSUInteger n = shapes.length / (one ? 2 : 1);
    const uint8_t *v = shapes.bytes;
    if (n) waves(r, v, n, [NSColor colorWithWhite:1 alpha:quiet ? 0.25 : one ? 0.34 : 0.85]);
    if (n && one) waves(r, v + n, n, [NSColor.systemYellowColor colorWithAlphaComponent:quiet ? 0.4 : 0.95]);
    [NSGraphicsContext restoreGraphicsState];
}
- (void)drawRect:(NSRect)_ {
    if (lanes) [self drawLane];
    NSRect b = self.bounds;
    b.size.height -= lane();
    if (film_open() && !curve_now()) return [self drawShots:b.size.height];
    [NSGraphicsContext saveGraphicsState];
    [[NSBezierPath bezierPathWithRoundedRect:b xRadius:9 yRadius:9] addClip];
    [[NSColor colorWithWhite:0.5 alpha:0.28] setFill];
    NSRectFillUsingOperation(b, NSCompositingOperationSourceOver);
    NSUInteger n = strip.stills.count;
    for (NSUInteger i = 0; i < n; i++) {
        NSImage *p = strip.stills[i];
        if ((id)p == NSNull.null) continue;
        CGFloat from = floor(b.size.width * i / n), to = floor(b.size.width * (i + 1) / n);
        lay(p, NSMakeRect(from, 0, to - from, b.size.height));
    }
    if (curve_now()) [[NSColor colorWithWhite:0 alpha:0.55] setFill], NSRectFillUsingOperation(b, NSCompositingOperationSourceOver);
    [NSGraphicsContext restoreGraphicsState];
}
@end

@implementation Signs
- (BOOL)isFlipped { return YES; }
- (BOOL)allowsVibrancy { return NO; }
- (NSView *)hitTest:(NSPoint)_ { return nil; }
- (void)drawRect:(NSRect)_ { [strip drawSigns]; }
@end

@implementation Strip {
    Frames *frames;
    Signs *signs;
    int held;          // what the hand has: nothing, the moment, a key, or one of the two handles
    BOOL moved;
    double at, long_, from;  // which key or shot, and how long the film was when it was taken
    double was;        // how long the shot faded then
    float c[4];
}
enum { NOBODY, MOMENT, HEARD, MARK, FIRST, SECOND, FADE };

- (instancetype)init {
    self = [super initWithFrame:NSMakeRect(0, 0, 460, LOW)];
    self.stills = [NSMutableArray new];
    frames = [[Frames alloc] initWithFrame:NSInsetRect(self.bounds, EDGE, 3)];
    signs = [[Signs alloc] initWithFrame:self.bounds];
    frames.autoresizingMask = signs.autoresizingMask = NSViewNotSizable;
    [self addSubview:frames];
    [self addSubview:signs];
    self.accessibilityLabel = @"Moment";
    return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)allowsVibrancy { return NO; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent *)_ { return YES; }
// Left to themselves, they lose their way once the strip was narrower than its edges.
- (void)setFrameSize:(NSSize)s {
    [super setFrameSize:s];
    frames.frame = NSInsetRect(self.bounds, EDGE, 3);
    signs.frame = self.bounds;
    [self again];
}
- (void)again { frames.needsDisplay = signs.needsDisplay = shots_view.needsDisplay = titles_view.needsDisplay = YES; }
- (void)setTime:(double)t { _time = t; signs.needsDisplay = YES; }
- (void)setDuration:(double)d { if (d != _duration) _duration = d, [self again]; }

- (double)full { return held_scale > 0 ? held_scale : held >= MARK ? long_ : fmax(self.duration, 1e-6); }
- (CGFloat)place:(double)t { return EDGE + fmin(fmax((t + held_shift) / self.full, 0), 1) * (self.bounds.size.width - 2 * EDGE); }
- (double)timeAt:(CGFloat)x { return fmin(fmax((x - EDGE) / (self.bounds.size.width - 2 * EDGE), 0), 1) * self.full; }
// Without the sound under it.
- (NSRect)film { NSRect b = self.bounds; b.size.height -= lane(); return b; }
- (CGFloat)row { return self.film.size.height - 13; }

// Where a shot is taken by its upper corner to have it fade in: the picked one, and those that do.
- (BOOL)fades:(int)i { return !curve_now() && (i == [shots[@"picked"] intValue] || [shots[@"shots"][i][@"fade"] doubleValue] > 0); }
- (NSPoint)corner:(int)i {
    NSDictionary *d = shots[@"shots"][i];
    double at = [d[@"at"] doubleValue], fade = [d[@"fade"] doubleValue];
    return NSMakePoint(fmin(fmax([self place:at + fade], [self place:at] + FADE_DOT), [self place:at + [d[@"long"] doubleValue]] - 1), FADE_DOT);
}
- (void)resetCursorRects {
    [self removeAllToolTips];
    for (int i = 0; i < (int)[shots[@"shots"] count]; i++) if ([self fades:i]) {
        NSPoint p = [self corner:i];
        NSRect r = NSMakeRect(p.x - 7, p.y - 7, 14, 14);
        [self addCursorRect:r cursor:NSCursor.resizeLeftRightCursor];
        [self addToolTipRect:r owner:@"Drag to have this shot fade in" userData:NULL];
    }
}

// The part of the strip that the curve goes through: from the key before to the one that is picked.
- (NSRect)box {
    CGFloat a = [self place:[course[@"from"] doubleValue]], b = [self place:[course[@"marks"][[course[@"picked"] intValue]] doubleValue]];
    return NSMakeRect(a, 26, b - a, self.row - 26);
}
- (NSPoint)handle:(int)i of:(NSArray<NSNumber *> *)v {
    NSRect r = self.box;
    return NSMakePoint(NSMinX(r) + v[i * 2].doubleValue * r.size.width, fmin(fmax(NSMaxY(r) - v[i * 2 + 1].doubleValue * r.size.height, 8), self.film.size.height - 6));
}

static void dot(NSPoint p, CGFloat r, NSColor *c, BOOL edge) {
    NSBezierPath *b = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(p.x - r, p.y - r, 2 * r, 2 * r)];
    [NSGraphicsContext saveGraphicsState];
    NSShadow *s = [NSShadow new];
    s.shadowBlurRadius = 3;
    s.shadowColor = [NSColor colorWithWhite:0 alpha:0.6];
    [s set];
    [c setFill];
    [b fill];
    [NSGraphicsContext restoreGraphicsState];
    if (edge) b.lineWidth = 2, [NSColor.whiteColor setStroke], [b stroke];
}

- (void)drawSigns {
    NSArray *v = curve_now();
    if (v) {
        NSRect r = self.box;
        NSPoint a = NSMakePoint(NSMinX(r), NSMaxY(r)), b = NSMakePoint(NSMaxX(r), NSMinY(r)), p = [self handle:0 of:v], q = [self handle:1 of:v];
        NSBezierPath *arms = [NSBezierPath bezierPath], *line = [NSBezierPath bezierPath];
        [arms moveToPoint:a], [arms lineToPoint:p], [arms moveToPoint:b], [arms lineToPoint:q];
        arms.lineWidth = 1.5;
        [[NSColor.systemYellowColor colorWithAlphaComponent:0.75] setStroke];
        [arms stroke];
        double w[4];
        for (int i = 0; i < 4; i++) w[i] = [v[i] doubleValue];
        [line moveToPoint:a];
        [line curveToPoint:b controlPoint1:NSMakePoint(a.x + w[0] * r.size.width, a.y - w[1] * r.size.height) controlPoint2:NSMakePoint(a.x + w[2] * r.size.width, a.y - w[3] * r.size.height)];
        line.lineWidth = 2.5;
        [NSColor.whiteColor setStroke];
        [line stroke];
        dot(p, 6, NSColor.systemYellowColor, NO);
        dot(q, 6, NSColor.systemYellowColor, NO);
    }
    for (int i = 0; i < (int)[shots[@"shots"] count]; i++) if ([self fades:i]) dot([self corner:i], 4.5, NSColor.whiteColor, NO);
    CGFloat x = [self place:self.time], h = self.bounds.size.height;
    for (NSNumber *t in lanes[@"starts"]) dot(NSMakePoint([self place:t.doubleValue], h - (LANE - 4) / 2), 4, NSColor.systemYellowColor, YES);
    [NSGraphicsContext saveGraphicsState];
    NSShadow *s = [NSShadow new];
    s.shadowBlurRadius = 3;
    s.shadowColor = [NSColor colorWithWhite:0 alpha:0.6];
    [s set];
    [NSColor.whiteColor setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(x - 2, 0, 4, h) xRadius:2 yRadius:2] fill];
    [NSGraphicsContext restoreGraphicsState];
    int picked = course ? [course[@"picked"] intValue] : -1;
    NSArray<NSNumber *> *marks = course[@"marks"];
    for (int i = 0; i < (int)marks.count; i++) dot(NSMakePoint([self place:marks[i].doubleValue], self.row), i == picked ? 6 : 4.5, i == picked ? NSColor.systemYellowColor : NSColor.whiteColor, i == picked);
}

// Steps of a round number of moments, each at least a few points wide.
- (double)even:(double)t {
    double least = 4 * self.full / fmax(self.bounds.size.width, 1), step = 0.01;
    for (int i = 0; step < least && i < 18; i++) step *= i % 3 == 1 ? 2.5 : 2;
    return round(t / step) * step;
}

- (void)mouseDown:(NSEvent *)e {
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    [self.window makeFirstResponder:nil];
    NSArray *v = curve_now();
    NSArray<NSNumber *> *marks = course[@"marks"];
    from = p.x;
    held = MOMENT;
    moved = NO;
    if (lanes && p.y > self.film.size.height + 1) {
        held = HEARD;
        long_ = fmax(self.duration, 1e-6);
        happened_to(SOUND, GRASP_SOUND, [self timeAt:p.x], 0, 0, 0);
        return;
    }
    if (v) {
        double best = 13;
        for (int i = 0; i < 2; i++) {
            NSPoint h = [self handle:i of:v];
            if (hypot(h.x - p.x, h.y - p.y) < best) best = hypot(h.x - p.x, h.y - p.y), held = FIRST + i;
        }
        for (int i = 0; i < 4; i++) c[i] = [v[i] floatValue];
    }
    double near = 9;
    if (held == MOMENT && p.y > self.row - 12) for (int i = 0; i < (int)marks.count; i++) {
        double d = fabs([self place:marks[i].doubleValue] - p.x);
        if (d < near) near = d, held = MARK, at = i;
    }
    if (held == MOMENT) for (int i = 0; i < (int)[shots[@"shots"] count]; i++) if ([self fades:i]) {
        NSPoint q = [self corner:i];
        double d = hypot(q.x - p.x, q.y - p.y);
        if (d < near) near = d, held = FADE, at = i, was = [shots[@"shots"][i][@"fade"] doubleValue];
    }
    long_ = fmax(self.duration, 1e-6);
    if (held == FADE) return;
    if (held == MARK) happened_to(KEY, PICK_KEY, at, 0, 0, 1);
    else if (held == MOMENT) [self scrub:p];
}
- (void)scrub:(NSPoint)p {
    self.time = [self timeAt:p.x];
    happened(SEEK, self.time, 0, 0, 0);
}
- (void)mouseDragged:(NSEvent *)e {
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    // A tap that shakes a little moves nothing.
    if (held == HEARD && !moved && fabs(p.x - from) < 3) return;
    moved = YES;
    if (held == HEARD) happened_to(SOUND, PULL_SOUND, [self timeAt:p.x], 0, 0, 0);
    else if (held == MOMENT) [self scrub:p];
    else if (held == MARK) happened_to(KEY, KEY_TIME, at, [self even:[self timeAt:p.x]], 0, 0);
    else if (held == FADE) {
        held_scale = long_;
        happened_to(SHOT, FADE_SHOT, at, [self fadeAt:p.x], 0, 0);
    } else if (held >= FIRST && curve_now()) {
        NSRect r = self.box;
        int i = held == FIRST ? 0 : 2;
        c[i] = fmin(fmax((p.x - NSMinX(r)) / fmax(r.size.width, 1), 0), 1);
        c[i + 1] = fmin(fmax((NSMaxY(r) - p.y) / fmax(r.size.height, 1), -0.5), 1.6);
        happened_to(KEY, KEY_CURVE, c[0], c[1], c[2], c[3]);
    }
}
- (void)mouseUp:(NSEvent *)e {
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    if (held == HEARD) happened_to(SOUND, DROP_SOUND, [self timeAt:p.x], 0, 0, moved);
    if (moved && held == MARK) happened_to(KEY, KEY_TIME, at, [self even:[self timeAt:p.x]], 0, 1);
    if (held == FADE) {
        held_scale = held_shift = 0;
        happened_to(SHOT, FADE_SHOT, at, moved ? [self fadeAt:p.x] : was, 0, 1);
    } else if (moved && held >= FIRST) happened_to(KEY, CURVE_DONE, 0, 0, 0, 1);
    held = NOBODY;
    [self again];
}
- (double)fadeAt:(CGFloat)x { return fmax([self even:was + (x - from) / (self.bounds.size.width - 2 * EDGE) * long_], 0); }
// The film gets shorter while a shot that ends with its scene has to do for a fade as well. The rest of it stays put.
- (void)renewed:(double)length { if (held == FADE && moved) held_shift = long_ - length; [self.window invalidateCursorRectsForView:self]; }
- (BOOL)scrubbing { return held == MOMENT; }

- (BOOL)isAccessibilityElement { return YES; }
- (NSAccessibilityRole)accessibilityRole { return NSAccessibilitySliderRole; }
- (id)accessibilityValue { return [NSString stringWithFormat:@"%.1f seconds", self.time]; }
- (BOOL)accessibilityPerformIncrement { happened(SEEK, fmin(self.time + self.duration / 20, self.duration), 0, 0, 0); return YES; }
- (BOOL)accessibilityPerformDecrement { happened(SEEK, fmax(self.time - self.duration / 20, 0), 0, 0, 0); return YES; }
@end

NSView *build_strip(void) {
    strip = [Strip new];
    strip.translatesAutoresizingMaskIntoConstraints = NO;
    strip.wide = [strip.widthAnchor constraintEqualToConstant:460];
    strip.wide.priority = NSLayoutPriorityDefaultHigh;
    strip.tall = [strip.heightAnchor constraintEqualToConstant:LOW];
    [NSLayoutConstraint activateConstraints:@[strip.wide, strip.tall, [strip.widthAnchor constraintGreaterThanOrEqualToConstant:80]]];
    return strip;
}

void strip_shows(double time, double duration) {
    strip.duration = duration;
    if (!strip.scrubbing) strip.time = time;
}

NSImage *shot_photo(NSString *name, CGFloat side) {
    NSArray *all = clips[name];
    id p = all.count ? all[all.count / 2] : nil;
    if (!p || p == NSNull.null) return nil;
    return [NSImage imageWithSize:NSMakeSize(side, side) flipped:YES drawingHandler:^BOOL(NSRect r) { lay(p, r); return YES; }];
}
// Which shot small frame `which` belongs to follows from how many each of them has.
static void keep_clip(NSImage *i, NSUInteger which, NSUInteger many) {
    NSUInteger all = 0, first = 0;
    for (NSDictionary *d in shots[@"shots"]) all += [d[@"cells"] unsignedIntegerValue];
    if (!i || all != many) return;
    if (!clips) clips = [NSMutableDictionary new];
    for (NSDictionary *d in shots[@"shots"]) {
        NSUInteger n = [d[@"cells"] unsignedIntegerValue];
        if (which < first + n) {
            NSMutableArray *old = clips[d[@"name"]], *a = old;
            if (a.count != n) {
                a = [NSMutableArray new];
                for (NSUInteger k = 0; k < n; k++) [a addObject:old.count ? old[k * old.count / n] : NSNull.null];
                clips[d[@"name"]] = a;
            }
            a[which - first] = i;
            if (which - first == n / 2) renew_things();
            return [strip again];
        }
        first += n;
    }
}
void kiln_window_still(uint32_t which, uint32_t many, const uint8_t *rgba, size_t n, uint32_t w, uint32_t h) {
    @autoreleasepool {
        NSImage *i = image_of(rgba, n, w, h);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!many) [strip.stills removeAllObjects], [clips removeAllObjects], [strip again];
            if (film_open()) return keep_clip(i, which, many);
            if (!i || which >= many) return;
            if (strip.stills.count != many) {
                [strip.stills removeAllObjects];
                for (uint32_t k = 0; k < many; k++) [strip.stills addObject:NSNull.null];
            }
            strip.stills[which] = i;
            [strip again];
        });
    }
}

// ---- The shots of a film.

// A name for each, as wide as it is long. One can be taken elsewhere, and its edges make it longer or shorter.
@interface Shots : NSView
@end
@implementation Shots {
    int which, to;     // the one in hand, and before which it would go
    int part;          // what the hand has of it: nothing, all of it, its start, or its end
    BOOL moved;
    double by, whole;  // how far its edge went, in seconds, and how long the film was
    CGFloat from, now;
}
enum { NOTHING, ALL_OF_IT, START, END };
- (BOOL)isFlipped { return YES; }
- (BOOL)allowsVibrancy { return NO; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent *)_ { return YES; }
- (NSArray<NSDictionary *> *)all { return shots[@"shots"]; }
- (double)length { return [self.all.lastObject[@"at"] doubleValue] + [self.all.lastObject[@"long"] doubleValue]; }
- (NSRect)spot:(int)i {
    double at = [self.all[i][@"at"] doubleValue];
    CGFloat a = [strip place:at], b = [strip place:at + [self.all[i][@"long"] doubleValue]];
    return NSMakeRect(a + 1, 1, fmax(b - a - 2, 1), self.bounds.size.height - 2);
}
- (void)draw:(int)i at:(NSRect)r {
    BOOL picked = i == [shots[@"picked"] intValue];
    NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:r xRadius:fmin(6, r.size.width / 2) yRadius:6];
    [[NSColor colorWithWhite:0.14 alpha:part == ALL_OF_IT && moved && i == which ? 1 : 0.62] setFill];
    [p fill];
    NSMutableParagraphStyle *cut = [NSMutableParagraphStyle new];
    cut.lineBreakMode = NSLineBreakByTruncatingTail;
    if (r.size.width > 34) [self.all[i][@"name"] drawInRect:NSMakeRect(NSMinX(r) + 9, NSMinY(r) + 3, r.size.width - 16, 15) withAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:11 weight:NSFontWeightMedium], NSForegroundColorAttributeName: NSColor.whiteColor, NSParagraphStyleAttributeName: cut}];
    if (!picked) return;
    [NSGraphicsContext saveGraphicsState];
    [p addClip];
    p.lineWidth = 4;
    [NSColor.systemYellowColor setStroke];
    [p stroke];
    [NSGraphicsContext restoreGraphicsState];
}
- (void)drawRect:(NSRect)_ {
    int n = (int)self.all.count;
    BOOL going = part == ALL_OF_IT && moved && which < n;
    for (int i = 0; i < n; i++) if (!going || i != which) [self draw:i at:[self spot:i]];
    if (!going) return;
    if (to != which && to != which + 1) {
        CGFloat x = to < n ? NSMinX([self spot:to]) - 1 : NSMaxX([self spot:n - 1]) + 1;
        [NSColor.whiteColor setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(x - 1.5, 0, 3, self.bounds.size.height) xRadius:1.5 yRadius:1.5] fill];
    }
    [self draw:which at:NSOffsetRect([self spot:which], now - from, 0)];
}
// What is under the pointer: the part in `what`, and whose it is.
- (int)find:(NSPoint)p part:(int *)what {
    for (int i = 0; i < (int)self.all.count; i++) {
        NSRect r = [self spot:i];
        if (p.x < NSMinX(r) - 1 || p.x > NSMaxX(r) + 1) continue;
        CGFloat edge = fmin(7, r.size.width / 4);
        *what = p.x > NSMaxX(r) - edge ? END : p.x < NSMinX(r) + edge ? START : ALL_OF_IT;
        return i;
    }
    *what = NOTHING;
    return 0;
}
- (void)resetCursorRects {
    for (int i = 0; i < (int)self.all.count; i++) {
        NSRect r = [self spot:i];
        CGFloat edge = fmin(7, r.size.width / 4);
        [self addCursorRect:NSMakeRect(NSMinX(r), 0, edge, self.bounds.size.height) cursor:NSCursor.resizeLeftRightCursor];
        [self addCursorRect:NSMakeRect(NSMaxX(r) - edge, 0, edge, self.bounds.size.height) cursor:NSCursor.resizeLeftRightCursor];
    }
}
- (void)mouseDown:(NSEvent *)e {
    [self.window makeFirstResponder:nil];
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    which = to = [self find:p part:&part];
    from = now = p.x;
    by = 0;
    moved = NO;
    whole = fmax(self.length, 1e-6);
    if (part && e.clickCount == 2) {
        part = NOTHING;
        happened_to(SHOT, OPEN_SHOT, which, 0, 0, 1);
    } else if (part) happened_to(SHOT, PICK_SHOT, which, 0, 0, 1);
}
- (void)mouseDragged:(NSEvent *)e {
    now = [self convertPoint:e.locationInWindow fromView:nil].x;
    if (!part || (!moved && fabs(now - from) < 3)) return;
    moved = YES;
    if (part == ALL_OF_IT) {
        to = 0;
        for (int i = 0; i < (int)self.all.count; i++) if (NSMidX([self spot:i]) < now) to = i + 1;
        self.needsDisplay = YES;
        return;
    }
    // What is under the hand stays there, though the film gets longer or shorter.
    held_scale = whole;
    by = [strip even:(now - from) / (self.bounds.size.width - 2 * EDGE) * whole];
    happened_to(SHOT, TRIM_SHOT, which, by, part == END, 0);
}
- (void)mouseUp:(NSEvent *)_ {
    if (moved && part == ALL_OF_IT) happened_to(SHOT, PLACE_SHOT, which, to, 0, 1);
    if (moved && part > ALL_OF_IT) happened_to(SHOT, TRIM_SHOT, which, by, part == END, 1);
    part = NOTHING;
    held_scale = held_shift = 0;
    [strip again];
}
// The film is another one now.
- (void)renew {
    held_shift = part == START && moved ? whole - self.length : 0;
    [strip renewed:self.length];
    [self.window invalidateCursorRectsForView:self];
}
- (NSString *)accessibilityLabel { return @"Shots"; }
@end

static NSTextField *shot_length, *shot_fade;
@interface Trimming : NSObject <NSTextFieldDelegate>
@end
@implementation Trimming
- (void)split:(id)_ { happened_to(SHOT, SPLIT_SHOT, 0, 0, 0, 1); }
- (void)open:(id)_ { happened_to(SHOT, OPEN_SHOT, [shots[@"picked"] intValue], 0, 0, 1); }
- (void)mute:(id)_ { happened_to(SHOT, SHOT_SOUND, 0, 0, 0, 1); }
- (void)more:(id)_ { if (!details_open()) toggle_details(); }
- (void)end:(id)_ { happened_to(SHOT, FADE_OUT, 0, 0, 0, 1); }
- (void)forget:(id)_ { happened(DELETE, 0, 0, 0, 0); }
- (void)controlTextDidEndEditing:(NSNotification *)n {
    NSTextField *f = n.object;
    if ([f.stringValue isEqual:f.identifier]) return;
    double v = [f.stringValue stringByReplacingOccurrencesOfString:@"," withString:@"."].doubleValue;
    if (f == shot_fade) happened_to(SHOT, FADE_SHOT, -1, v, 0, 1);
    else if (v > 0) happened_to(SHOT, SHOT_LENGTH, 0, v, 0, 1);
    else f.stringValue = f.identifier, NSBeep();
}
- (BOOL)control:(NSControl *)f textView:(NSTextView *)_ doCommandBySelector:(SEL)s {
    if (s == @selector(cancelOperation:)) f.stringValue = f.identifier;
    else if (s != @selector(insertNewline:)) return NO;
    [f.window makeFirstResponder:nil];
    return YES;
}
@end
static Trimming *trimming;
static NSButton *shot_sound, *shot_open, *shot_end;

NSView *build_shots(void) {
    shots_view = [Shots new];
    shots_view.hidden = YES;
    [shots_view.heightAnchor constraintEqualToConstant:22].active = YES;
    return shots_view;
}
static NSButton *word(NSString *name, NSString *about, SEL act) {
    NSButton *b = [NSButton buttonWithTitle:name target:trimming action:act];
    b.toolTip = about;
    return b;
}
static NSTextField *seconds(NSString *about) {
    NSTextField *f = [NSTextField textFieldWithString:@""];
    f.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
    f.alignment = NSTextAlignmentRight;
    f.delegate = trimming;
    f.toolTip = f.accessibilityLabel = about;
    [f.widthAnchor constraintEqualToConstant:54].active = YES;
    return f;
}
void fade_in(void) {
    int i = fmax([shots[@"picked"] intValue], -1);
    if (i < 0) for (NSDictionary *d in shots[@"shots"]) if ([d[@"at"] doubleValue] <= strip.time + 1e-6) i++;
    if (i < 0) return;
    happened_to(SHOT, FADE_SHOT, i, [shots[@"shots"][i][@"fade"] doubleValue] > 0 ? 0 : 1, 0, 1);
}
NSView *build_shot(void) {
    trimming = [Trimming new];
    NSTextField *name = [NSTextField labelWithString:@"Length"], *fade = [NSTextField labelWithString:@"Fade in"];
    shot_length = seconds(@"How long this shot is");
    shot_fade = seconds(@"How long it takes to appear over the shot before it (⌘T)");
    shot_end = word(@"Fade Out", @"Have the film go black at its end", @selector(end:));
    shot_sound = [NSButton buttonWithImage:symbol(@"speaker.wave.2.fill", @"Mute Shot") target:trimming action:@selector(mute:)];
    shot_open = word(@"Open Scene", @"Change what is in this shot (double-click it)", @selector(open:));
    NSButton *gone = [NSButton buttonWithImage:symbol(@"trash", @"Delete Shot") target:trimming action:@selector(forget:)];
    gone.toolTip = gone.accessibilityLabel = @"Delete Shot";
    NSStackView *r = row(@[name, shot_length, fade, shot_fade, shot_end, word(@"Split", @"Make two shots of it, at the moment that shows (⌘B)", @selector(split:)), shot_open, word(@"Details", @"Everything about this shot", @selector(more:)), shot_sound, gone], 8, NSEdgeInsetsZero);
    r.hidden = YES;
    shot_row = r;
    return r;
}

// ---- The titles over them.

static const CGFloat TITLE_HIGH = 20;
CGFloat titles_tall(void) {
    int n = 0;
    for (NSDictionary *d in shots[@"titles"]) n = fmax(n, [d[@"row"] intValue] + 1);
    return n ? n * (TITLE_HIGH + 2) : 0;
}

// Each is as wide as it is there for, and shows its words. One can be taken elsewhere, also by its edges.
@interface Titles : NSView
@end
static NSTextField *title_words;
@implementation Titles {
    int which, part;
    BOOL moved;
    double by, at, end;  // how far the hand went, in seconds, and when the title began and ended before that
    CGFloat from;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)allowsVibrancy { return NO; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent *)_ { return YES; }
- (NSArray<NSDictionary *> *)all { return shots[@"titles"]; }
- (NSRect)spot:(int)i {
    double t = [self.all[i][@"at"] doubleValue];
    CGFloat a = [strip place:t], b = [strip place:t + [self.all[i][@"long"] doubleValue]];
    return NSMakeRect(a + 1, self.bounds.size.height - ([self.all[i][@"row"] intValue] + 1) * (TITLE_HIGH + 2) + 1, fmax(b - a - 2, 3), TITLE_HIGH);
}
- (void)drawRect:(NSRect)_ {
    NSMutableParagraphStyle *cut = [NSMutableParagraphStyle new];
    cut.lineBreakMode = NSLineBreakByTruncatingTail;
    for (int i = 0; i < (int)self.all.count; i++) {
        NSRect r = [self spot:i];
        NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:r xRadius:fmin(6, r.size.width / 2) yRadius:6];
        [[NSColor colorWithWhite:0.94 alpha:0.95] setFill];
        [p fill];
        [[NSColor colorWithWhite:0 alpha:0.16] setStroke];
        [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, 0.25, 0.25) xRadius:fmin(6, r.size.width / 2) yRadius:6] stroke];
        if (r.size.width > 26) [self.all[i][@"words"] drawInRect:NSMakeRect(NSMinX(r) + 8, NSMinY(r) + 2.5, r.size.width - 14, 15) withAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:11 weight:NSFontWeightSemibold], NSForegroundColorAttributeName: [NSColor colorWithWhite:0.1 alpha:1], NSParagraphStyleAttributeName: cut}];
        if (!shots[@"title"] || i != [shots[@"title"][@"which"] intValue]) continue;
        [NSGraphicsContext saveGraphicsState];
        [p addClip];
        p.lineWidth = 5;
        [NSColor.systemYellowColor setStroke];
        [p stroke];
        [NSGraphicsContext restoreGraphicsState];
    }
}
- (int)find:(NSPoint)p part:(int *)what {
    for (int i = (int)self.all.count - 1; i >= 0; i--) {
        NSRect r = [self spot:i];
        if (!NSPointInRect(p, NSInsetRect(r, -1, -1))) continue;
        CGFloat edge = fmin(7, r.size.width / 4);
        *what = p.x > NSMaxX(r) - edge ? END : p.x < NSMinX(r) + edge ? START : ALL_OF_IT;
        return i;
    }
    *what = NOTHING;
    return -1;
}
- (void)resetCursorRects {
    for (int i = 0; i < (int)self.all.count; i++) {
        NSRect r = [self spot:i];
        CGFloat edge = fmin(7, r.size.width / 4);
        [self addCursorRect:NSMakeRect(NSMinX(r), NSMinY(r), edge, r.size.height) cursor:NSCursor.resizeLeftRightCursor];
        [self addCursorRect:NSMakeRect(NSMaxX(r) - edge, NSMinY(r), edge, r.size.height) cursor:NSCursor.resizeLeftRightCursor];
    }
}
- (void)mouseDown:(NSEvent *)e {
    [self.window makeFirstResponder:nil];
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    which = [self find:p part:&part];
    from = p.x;
    by = 0;
    moved = NO;
    if (!part) return;
    at = [self.all[which][@"at"] doubleValue];
    end = at + [self.all[which][@"long"] doubleValue];
    happened_to(TITLING, PICK_TITLE, which, 0, 0, 1);
    // Twice is about its words.
    if (e.clickCount == 2) [self.window makeFirstResponder:title_words];
}
- (void)mouseDragged:(NSEvent *)e {
    CGFloat now = [self convertPoint:e.locationInWindow fromView:nil].x;
    if (!part || (!moved && fabs(now - from) < 3)) return;
    moved = YES;
    double d = [strip even:(now - from) / (self.bounds.size.width - 2 * EDGE) * strip.duration], best = 6 / (self.bounds.size.width - 2 * EDGE) * strip.duration;
    by = d;
    // Its edges stop where a shot begins, and at the moment that shows.
    NSMutableArray<NSNumber *> *stops = [NSMutableArray arrayWithObject:@(strip.time)];
    for (NSDictionary *x in shots[@"shots"]) [stops addObject:x[@"at"]];
    for (NSNumber *s in stops) for (int side = START; side <= END; side++) {
        if (part != ALL_OF_IT && part != side) continue;
        double off = s.doubleValue - (side == START ? at : end) - d;
        if (fabs(off) < best) best = fabs(off), by = d + off;
    }
    happened_to(TITLING, MOVE_TITLE, which, by, part - ALL_OF_IT, 0);
}
- (void)mouseUp:(NSEvent *)_ {
    if (moved) happened_to(TITLING, MOVE_TITLE, which, by, part - ALL_OF_IT, 1);
    part = NOTHING;
    moved = NO;
}
- (NSString *)accessibilityLabel { return @"Titles"; }
@end

@interface Titling : NSObject <NSTextFieldDelegate>
@end
@implementation Titling
- (void)size:(NSSlider *)s { happened_to(TITLING, TITLE_SIZE, exp2(s.doubleValue), 0, 0, NSApp.currentEvent.type != NSEventTypeLeftMouseDragged && NSApp.currentEvent.type != NSEventTypeLeftMouseDown); }
- (void)place:(NSPopUpButton *)b { said_of(TITLING, TITLE_PLACE, b.selectedItem.representedObject); }
- (void)more:(id)_ { if (!details_open()) toggle_details(); }
- (void)forget:(id)_ { happened(DELETE, 0, 0, 0, 0); }
- (void)controlTextDidChange:(NSNotification *)n { told((Deed){TITLING, TITLE_WORDS, 0, 0, 0, 0}, [n.object stringValue]); }
- (void)controlTextDidEndEditing:(NSNotification *)n { told((Deed){TITLING, TITLE_WORDS, 0, 0, 0, 1}, [n.object stringValue]); }
- (BOOL)control:(NSControl *)f textView:(NSTextView *)t doCommandBySelector:(SEL)s {
    if (s == @selector(cancelOperation:)) f.stringValue = f.identifier;
    else if (s != @selector(insertNewline:)) return NO;
    [f.window makeFirstResponder:nil];
    return YES;
}
@end
static Titling *titling;
static NSSlider *title_size;
static NSPopUpButton *title_place;
static NSTextField *title_about, *size_name;

NSView *build_titles(void) {
    titles_view = [Titles new];
    titles_view.hidden = YES;
    titles_high = [titles_view.heightAnchor constraintEqualToConstant:0];
    titles_high.active = YES;
    return titles_view;
}
// A small picture with a dot where the words go.
static NSImage *spot_image(int i) {
    NSImage *m = [NSImage imageWithSize:NSMakeSize(18, 13) flipped:YES drawingHandler:^BOOL(NSRect r) {
        NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, 0.75, 0.75) xRadius:2.5 yRadius:2.5];
        p.lineWidth = 1.2;
        [[NSColor colorWithWhite:0 alpha:0.55] setStroke];
        [p stroke];
        [NSColor.blackColor setFill];
        if (i >= 0) [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(3 + i % 3 * 3.5, 3 + i / 3 * 2.5, 5, 2) xRadius:1 yRadius:1] fill];
        return YES;
    }];
    m.template = YES;
    return m;
}
NSView *build_title(void) {
    titling = [Titling new];
    title_words = [NSTextField textFieldWithString:@""];
    title_words.font = [NSFont systemFontOfSize:12];
    title_words.placeholderString = @"Words";
    title_words.delegate = titling;
    title_words.cell.scrollable = YES;
    title_words.toolTip = title_words.accessibilityLabel = @"The words of this title (⌥Return for a new line)";
    NSLayoutConstraint *wide = [title_words.widthAnchor constraintEqualToConstant:210];
    wide.priority = NSLayoutPriorityDefaultHigh;
    wide.active = [title_words.widthAnchor constraintGreaterThanOrEqualToConstant:90].active = YES;
    title_about = [NSTextField labelWithString:@""];
    size_name = [NSTextField labelWithString:@"Size"];
    title_size = [NSSlider sliderWithValue:-3.5 minValue:log2(0.025) maxValue:log2(0.4) target:titling action:@selector(size:)];
    title_size.controlSize = NSControlSizeSmall;
    title_size.trackFillColor = NSColor.labelColor;
    title_size.toolTip = title_size.accessibilityLabel = @"How large the letters are";
    [title_size.widthAnchor constraintEqualToConstant:90].active = YES;
    title_place = [NSPopUpButton new];
    title_place.target = titling;
    title_place.action = @selector(place:);
    title_place.toolTip = title_place.accessibilityLabel = @"Where it is in the picture. Drag it there for any other place";
    NSString *const all[] = {@"Top Left", @"Top", @"Top Right", @"Left", @"Middle", @"Right", @"Bottom Left", @"Bottom", @"Bottom Right"};
    for (int i = 0; i < 9; i++) {
        NSMenuItem *m = [title_place.menu addItemWithTitle:all[i] action:nil keyEquivalent:@""];
        m.image = spot_image(i);
        m.representedObject = all[i].lowercaseString;
    }
    NSMenuItem *own = [title_place.menu addItemWithTitle:@"Own Place" action:nil keyEquivalent:@""];
    own.image = spot_image(-1);
    own.representedObject = @"";
    own.hidden = YES;
    NSButton *more = [NSButton buttonWithTitle:@"Details" target:titling action:@selector(more:)];
    more.toolTip = @"Everything about this title: font, colour, and how its letters arrive";
    NSButton *gone = [NSButton buttonWithImage:symbol(@"trash", @"Delete Title") target:titling action:@selector(forget:)];
    gone.toolTip = gone.accessibilityLabel = @"Delete Title";
    NSStackView *r = row(@[title_words, title_about, size_name, title_size, title_place, more, gone], 8, NSEdgeInsetsZero);
    r.hidden = YES;
    title_row = r;
    return r;
}
// Shows what goes with the title in hand. Gives whether there is one.
static BOOL show_title(NSDictionary *d) {
    [titles_view.window invalidateCursorRectsForView:titles_view];
    NSDictionary *t = d[@"title"];
    if (!t) return NO;
    BOOL scene = [t[@"scene"] boolValue];
    title_words.hidden = size_name.hidden = title_size.hidden = title_place.hidden = scene;
    title_about.hidden = !scene;
    if (scene) title_about.stringValue = [NSString stringWithFormat:@"%@, a scene over the film", d[@"titles"][[t[@"which"] intValue]][@"words"]];
    if (!title_words.currentEditor) title_words.stringValue = title_words.identifier = t[@"words"];
    if (!title_size.highlighted) title_size.doubleValue = log2([t[@"size"] doubleValue]);
    NSInteger i = [title_place indexOfItemWithRepresentedObject:t[@"place"]];
    [title_place itemAtIndex:9].hidden = i != 9;
    [title_place selectItemAtIndex:i < 0 ? 4 : i];
    // A new one is there to be written.
    static BOOL fresh;
    if ([t[@"fresh"] boolValue] && !fresh) dispatch_async(dispatch_get_main_queue(), ^{ [title_words.window makeFirstResponder:title_words]; });
    fresh = [t[@"fresh"] boolValue];
    return YES;
}

// {"shots": [{"name", "at", "long": in seconds, "cells": how many small frames it has, "fade", "black"}], "picked": its number or -1,
// "length", "heard", "silent", "last", "titles": [{"words", "at", "long", "row", "scene"}], "title": {"which", "words", "size",
// "place", "scene", "fresh": whether it still wants its words}}, or {"back": the name of the film that this scene was opened from}, or nothing.
void kiln_window_shots(const uint8_t *json, size_t n) {
    @autoreleasepool {
        NSDictionary *d = n ? [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:json length:n] options:0 error:NULL] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL was = film_open();
            NSString *before = film_before();
            shots = d;
            BOOL film = film_open(), one = shot_picked(), quiet = [d[@"silent"] boolValue];
            if (one) {
                shot_length.identifier = d[@"length"];
                if (!shot_length.currentEditor) shot_length.stringValue = d[@"length"];
                shot_fade.identifier = [NSString stringWithFormat:@"%g s", [d[@"shots"][[d[@"picked"] intValue]][@"fade"] doubleValue]];
                if (!shot_fade.currentEditor) shot_fade.stringValue = shot_fade.identifier;
                shot_end.hidden = ![d[@"last"] boolValue];
                shot_sound.hidden = ![d[@"heard"] boolValue];
                shot_sound.image = symbol(quiet ? @"speaker.slash.fill" : @"speaker.wave.2.fill", quiet ? @"Unmute Shot" : @"Mute Shot");
                shot_sound.toolTip = shot_sound.accessibilityLabel = quiet ? @"Unmute Shot" : @"Mute Shot";
                shot_open.enabled = ![d[@"shots"][[d[@"picked"] intValue]][@"black"] boolValue];
            }
            if (film != was) fit_keys();
            BOOL titled = show_title(d), higher = titles_high.constant != titles_tall();
            if (film != was || higher || before != film_before()) film_changed();
            [(Shots *)shots_view renew];
            if (shots_view.hidden == film || shot_row.hidden == one || title_row.hidden == titled || higher) [NSAnimationContext runAnimationGroup:^(NSAnimationContext *a) {
                a.duration = 0.18;
                a.allowsImplicitAnimation = YES;
                shots_view.hidden = !film;
                shot_row.hidden = !one;
                title_row.hidden = !titled;
                titles_view.hidden = !titles_tall();
                titles_high.constant = titles_tall();
                [strip.window.contentView layoutSubtreeIfNeeded];
            }];
            make_way();
            [strip again];
        });
    }
}

// ---- What goes with the sounds.

@interface Listening : NSObject <NSTextFieldDelegate, NSMenuDelegate>
@end
@implementation Listening
- (void)pick:(NSPopUpButton *)b { happened_to(SOUND, PICK_SOUND, b.indexOfSelectedItem, 0, 0, 1); }
- (void)mute:(id)_ { happened_to(SOUND, MUTE_SOUND, 0, 0, 0, 1); }
- (void)add:(NSMenuItem *)m { said_of(SOUND, ADD_SOUND, m.representedObject); }
- (void)file:(id)_ { choose_sound(); }
- (void)volume:(NSSlider *)s {
    loud.stringValue = decibels(s.doubleValue);
    if (NSApp.currentEvent.type != NSEventTypeLeftMouseDragged && NSApp.currentEvent.type != NSEventTypeLeftMouseDown) happened_to(SOUND, SOUND_VOLUME, s.doubleValue, 0, 0, 1);
}
- (void)forget:(id)_ { happened(DELETE, 0, 0, 0, 0); }
- (void)more:(id)_ { if (!details_open()) toggle_details(); }
static NSTextField *loud;
static NSString *decibels(double v) { return [NSString stringWithFormat:@"%@%.0f dB", v > 0.5 ? @"+" : v < -0.5 ? @"−" : @"", fabs(v)]; }
@end
static Listening *listening;
static NSPopUpButton *which_sound;
static NSSlider *volume;
static NSButton *speaker;

// A menu with the sounds that Kiln makes, and a file.
NSMenu *build_sounds_menu(void) {
    if (!listening) listening = [Listening new];
    NSMenu *m = [NSMenu new];
    NSString *const all[][3] = {{@"Falling Things", @"hits", @"figure.fall"}, {}, {@"Knock", @"hit", @"hammer"}, {@"Click", @"click", @"cursorarrow.click"}, {@"Pop", @"pop", @"bubble"}, {@"Beep", @"beep", @"waveform"}, {@"Chime", @"chime", @"bell"}, {@"Whoosh", @"whoosh", @"wind"},
        {@"Riser", @"riser", @"arrow.up.right"}, {}, {@"Wind", @"wind", @"leaf"}, {@"Rain", @"rain", @"cloud.rain"}, {@"Rumble", @"rumble", @"water.waves"}, {}};
    for (size_t i = 0; i < sizeof all / sizeof *all; i++) {
        if (!all[i][0]) { [m addItem:NSMenuItem.separatorItem]; continue; }
        NSMenuItem *x = [m addItemWithTitle:all[i][0] action:@selector(add:) keyEquivalent:@""];
        x.target = listening;
        x.representedObject = all[i][1];
        x.image = symbol(all[i][2], nil);
    }
    NSMenuItem *f = [m addItemWithTitle:@"From File…" action:@selector(file:) keyEquivalent:@""];
    f.target = listening;
    f.image = symbol(@"folder", nil);
    return m;
}

// Turns the sound off and on again, beside the lane that it belongs to.
NSView *build_speaker(void) {
    if (!listening) listening = [Listening new];
    speaker = [NSButton buttonWithImage:symbol(@"speaker.wave.2.fill", @"Sound") target:listening action:@selector(mute:)];
    speaker.bordered = NO;
    speaker.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightMedium];
    speaker.hidden = YES;
    return speaker;
}

NSView *build_sounds(void) {
    if (!listening) listening = [Listening new];
    which_sound = [NSPopUpButton new];
    which_sound.target = listening;
    which_sound.action = @selector(pick:);
    which_sound.toolTip = which_sound.accessibilityLabel = @"Which sound";
    [which_sound.widthAnchor constraintLessThanOrEqualToConstant:170].active = YES;
    volume = [NSSlider sliderWithValue:0 minValue:-40 maxValue:12 target:listening action:@selector(volume:)];
    // The colours are in the picture.
    volume.trackFillColor = NSColor.labelColor;
    volume.toolTip = volume.accessibilityLabel = @"Volume";
    [volume.widthAnchor constraintEqualToConstant:130].active = YES;
    [volume sendActionOn:NSEventMaskLeftMouseDown | NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp];
    loud = [NSTextField labelWithString:@""];
    loud.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
    loud.alignment = NSTextAlignmentRight;
    [loud.widthAnchor constraintEqualToConstant:52].active = YES;
    NSButton *more = [NSButton buttonWithTitle:@"Details" target:listening action:@selector(more:)], *gone = [NSButton buttonWithImage:symbol(@"trash", @"Delete Sound") target:listening action:@selector(forget:)];
    more.toolTip = @"Everything about this sound";
    gone.toolTip = gone.accessibilityLabel = @"Delete Sound";
    NSStackView *r = row(@[which_sound, volume, loud, more, gone], 8, NSEdgeInsetsZero);
    r.hidden = YES;
    sound_row = r;
    return r;
}

// {"names", "picked": its number or -1, "name", "about", "starts": in seconds, "volume": in decibels, "keyed": whether that
// changes over time, "quiet"}, or nothing if there is no sound.
void kiln_window_lanes(const uint8_t *json, size_t n, const uint8_t *heights, size_t many) {
    @autoreleasepool {
        NSDictionary *d = n ? [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:json length:n] options:0 error:NULL] : nil;
        NSData *s = [NSData dataWithBytes:heights length:many];
        dispatch_async(dispatch_get_main_queue(), ^{
            lanes = d;
            shapes = s;
            BOOL one = sound_picked(), quiet = [d[@"quiet"] boolValue];
            if (one) {
                if (![which_sound.itemTitles isEqual:d[@"names"]]) {
                    [which_sound removeAllItems];
                    for (NSString *x in d[@"names"]) [which_sound.menu addItemWithTitle:x action:nil keyEquivalent:@""];
                }
                [which_sound selectItemAtIndex:[d[@"picked"] integerValue]];
                volume.doubleValue = [d[@"volume"] doubleValue];
                loud.stringValue = decibels([d[@"volume"] doubleValue]);
                volume.hidden = loud.hidden = [d[@"keyed"] boolValue];
            }
            speaker.image = symbol(quiet ? @"speaker.slash.fill" : @"speaker.wave.2.fill", quiet ? @"Turn Sound On" : @"Turn Sound Off");
            speaker.toolTip = speaker.accessibilityLabel = quiet ? @"Turn Sound On" : @"Turn Sound Off";
            CGFloat tall = (curve_now() ? TALL : LOW) + lane();
            if (sound_row.hidden == one || speaker.hidden != !d || strip.tall.constant != tall) [NSAnimationContext runAnimationGroup:^(NSAnimationContext *a) {
                a.duration = 0.18;
                a.allowsImplicitAnimation = YES;
                sound_row.hidden = !one;
                speaker.hidden = !d;
                strip.tall.constant = tall;
                [strip.window.contentView layoutSubtreeIfNeeded];
            }];
            make_way();
            [strip again];
        });
    }
}

// ---- What goes with the keys.

@interface Timing : NSObject <NSTextFieldDelegate>
@end
@implementation Timing
- (void)track:(NSPopUpButton *)b { happened_to(KEY, OTHER_TRACK, b.indexOfSelectedItem, 0, 0, 1); }
- (void)add:(id)_ { happened_to(KEY, ADD_KEY, 0, 0, 0, 1); }
- (void)pace:(NSSegmentedControl *)s { happened_to(KEY, KEY_PACE, s.selectedSegment, 0, 0, 1); }
- (void)forget:(id)_ { happened(DELETE, 0, 0, 0, 0); }
- (void)controlTextDidEndEditing:(NSNotification *)n {
    NSTextField *f = n.object;
    if ([f.stringValue isEqual:f.identifier]) return;
    NSString *t = f.stringValue;
    // A curve has commas between its numbers. In a single number one is a point.
    if (!f.tag) t = [t stringByReplacingOccurrencesOfString:@"," withString:@"."];
    NSCharacterSet *other = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789.-"] invertedSet];
    NSMutableArray<NSNumber *> *v = [NSMutableArray new];
    for (NSString *p in [t componentsSeparatedByCharactersInSet:other]) if (p.length) [v addObject:@(p.doubleValue)];
    if (v.count != (f.tag ? 4 : 1)) {
        f.stringValue = f.identifier;
        NSBeep();
    } else if (f.tag) {
        happened_to(KEY, KEY_CURVE, v[0].floatValue, v[1].floatValue, v[2].floatValue, v[3].floatValue);
        happened_to(KEY, CURVE_DONE, 0, 0, 0, 1);
    } else happened_to(KEY, TYPED_TIME, 0, v[0].floatValue, 0, 1);
}
- (BOOL)control:(NSControl *)f textView:(NSTextView *)_ doCommandBySelector:(SEL)s {
    if (s == @selector(cancelOperation:)) f.stringValue = f.identifier;
    else if (s != @selector(insertNewline:)) return NO;
    [f.window makeFirstResponder:nil];
    return YES;
}
@end
static Timing *timing;
static NSPopUpButton *what;
static NSSegmentedControl *pace;
static NSTextField *when, *numbers;
static NSButton *trash;

static NSImage *small_curve(NSArray<NSNumber *> *c, NSString *says) {
    NSImage *i = [NSImage imageWithSize:NSMakeSize(17, 17) flipped:NO drawingHandler:^BOOL(NSRect _) {
        NSBezierPath *p = [NSBezierPath bezierPath];
        NSPoint a = NSMakePoint(2, 3), b = NSMakePoint(15, 13);
        [p moveToPoint:a];
        if (c.count == 4) [p curveToPoint:b controlPoint1:NSMakePoint(2 + 13 * c[0].doubleValue, 3 + 10 * c[1].doubleValue) controlPoint2:NSMakePoint(2 + 13 * c[2].doubleValue, 3 + 10 * c[3].doubleValue)];
        else [p lineToPoint:NSMakePoint(b.x, a.y)], [p lineToPoint:b];
        p.lineWidth = 1.8;
        p.lineCapStyle = NSLineCapStyleRound;
        p.lineJoinStyle = NSLineJoinStyleRound;
        [NSColor.blackColor setStroke];
        [p stroke];
        return YES;
    }];
    i.template = YES;
    i.accessibilityDescription = says;
    return i;
}

static NSTextField *field(CGFloat wide, NSString *says) {
    NSTextField *f = [NSTextField textFieldWithString:@""];
    f.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
    f.alignment = NSTextAlignmentRight;
    f.delegate = timing;
    f.toolTip = f.accessibilityLabel = says;
    [f.widthAnchor constraintEqualToConstant:wide].active = YES;
    return f;
}
static NSButton *small(NSString *sign, NSString *says, SEL act) {
    NSButton *b = [NSButton buttonWithImage:symbol(sign, says) target:timing action:act];
    b.toolTip = b.accessibilityLabel = says;
    return b;
}

NSView *build_keys(void) {
    timing = [Timing new];
    what = [NSPopUpButton new];
    what.target = timing;
    what.action = @selector(track:);
    what.toolTip = what.accessibilityLabel = @"What changes over time";
    pace = [NSSegmentedControl new];
    pace.trackingMode = NSSegmentSwitchTrackingSelectOne;
    pace.target = timing;
    pace.action = @selector(pace:);
    pace.accessibilityLabel = @"How it gets there";
    when = field(62, @"When");
    numbers = field(186, @"Curve");
    numbers.tag = 1;
    trash = small(@"trash", @"Delete Key", @selector(forget:));
    NSStackView *r = row(@[what, small(@"plus", @"Add Key", @selector(add:)), pace, numbers, when, trash], 8, NSEdgeInsetsZero);
    r.hidden = YES;
    keys_row = r;
    return r;
}

static void say(NSTextField *f, NSString *s) {
    f.identifier = s;
    if (!f.currentEditor) f.stringValue = s;
}

void fit_keys(void) {
    CGFloat room = strip.window.contentView.bounds.size.width - talk_room() - details_left() - details_right() - 32 - 36;
    BOOL picked = key_picked(), blends = picked && [course[@"blends"] boolValue], digits = blends && [course[@"digits"] boolValue] && room > 755;
    pace.hidden = !blends || room < 460;
    numbers.hidden = !digits;
    when.hidden = trash.hidden = !picked || room < 560;
    strip.wide.constant = digits || (film_open() && room > 755) ? 618 : 460;
}

void kiln_window_course(const uint8_t *json, size_t n) {
    @autoreleasepool {
        NSDictionary *d = n ? [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:json length:n] options:0 error:NULL] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            course = d;
            BOOL picked = key_picked();
            if (d) {
                if (![what.itemTitles isEqual:d[@"names"]]) {
                    [what removeAllItems];
                    // Two may have the same name.
                    for (NSString *s in d[@"names"]) [what.menu addItemWithTitle:s action:nil keyEquivalent:@""];
                }
                [what selectItemAtIndex:[d[@"which"] integerValue]];
                NSArray<NSDictionary *> *all = d[@"paces"];
                if (pace.segmentCount != (NSInteger)all.count) {
                    pace.segmentCount = all.count;
                    for (NSUInteger i = 0; i < all.count; i++) {
                        [pace setImage:small_curve(all[i][@"curve"], all[i][@"name"]) forSegment:i];
                        [pace setToolTip:all[i][@"name"] forSegment:i];
                        [pace setWidth:28 forSegment:i];
                    }
                }
                NSInteger p = picked ? [d[@"pace"] ?: @-1 integerValue] : -1;
                pace.selectedSegment = p;
                NSArray<NSNumber *> *c = d[@"curve"];
                say(when, d[@"time"] ?: @"");
                say(numbers, c.count == 4 ? [NSString stringWithFormat:@"%.3g, %.3g, %.3g, %.3g", c[0].doubleValue, c[1].doubleValue, c[2].doubleValue, c[3].doubleValue] : @"");
            }
            fit_keys();
            CGFloat tall = (curve_now() ? TALL : LOW) + lane();
            if (keys_row.hidden != !d || strip.tall.constant != tall) [NSAnimationContext runAnimationGroup:^(NSAnimationContext *a) {
                a.duration = 0.18;
                a.allowsImplicitAnimation = YES;
                keys_row.hidden = !d;
                strip.tall.constant = tall;
                [strip.window.contentView layoutSubtreeIfNeeded];
            }];
            make_way();
            [strip again];
        });
    }
}
