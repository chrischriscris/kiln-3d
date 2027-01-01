// The sundial over the picture, the time of day, and what goes with the light. Where the sun is and what that means is
// decided in Blood.
#include "window.h"

enum { SHOW_SUN, SUN_AT, SUN_HAZE, SUN_SOFT, PUT_SKY };

@interface Clear : NSView
@end
@implementation Clear
- (BOOL)isFlipped { return YES; }
- (NSView *)hitTest:(NSPoint)_ { return nil; }
@end

static Clear *sky;
static CAShapeLayer *ground, *day, *ray;
static CALayer *sun, *middle;
static NSStackView *words, *controls, *none;
static NSTextField *clock_, *name, *missing;
static NSView *panel;
static NSSegmentedControl *lights;
static NSSlider *haze, *soft;
static NSStackView *haze_row;
static NSButton *offer;
static BOOL open_;

BOOL sun_open(void) { return open_; }
void toggle_sun(void) { happened_to(SUN, SHOW_SUN, 0, 0, 0, 1); }

@interface Rays : NSObject
@end
@implementation Rays
- (void)light:(NSSegmentedControl *)s { happened_to(SUN, SUN_AT, s.selectedSegment, 0, 0, 1); }
- (void)slid:(NSSlider *)s {
    BOOL going = NSApp.currentEvent.type == NSEventTypeLeftMouseDown || NSApp.currentEvent.type == NSEventTypeLeftMouseDragged;
    happened_to(SUN, (uint32_t)s.tag, s.floatValue, 0, 0, !going);
}
- (void)put:(id)_ { happened_to(SUN, PUT_SKY, 0, 0, 0, 1); }
@end
static Rays *rays;

static CAShapeLayer *stroke(CGFloat wide, CGFloat much, NSArray *dashes) {
    CAShapeLayer *l = [CAShapeLayer layer];
    l.strokeColor = [NSColor colorWithWhite:1 alpha:much].CGColor;
    l.fillColor = nil;
    l.lineWidth = wide;
    l.lineCap = kCALineCapRound;
    l.lineJoin = kCALineJoinRound;
    l.lineDashPattern = dashes;
    l.shadowOpacity = 0.45;
    l.shadowRadius = 2;
    l.shadowOffset = NSZeroSize;
    return l;
}
static NSTextField *over_picture(CGFloat size, NSFontWeight weight) {
    NSTextField *t = [NSTextField labelWithString:@""];
    t.font = [NSFont monospacedDigitSystemFontOfSize:size weight:weight];
    t.textColor = NSColor.whiteColor;
    NSShadow *s = [NSShadow new];
    s.shadowBlurRadius = 10;
    s.shadowOffset = NSMakeSize(0, -1);
    s.shadowColor = [NSColor colorWithWhite:0 alpha:0.6];
    t.wantsLayer = YES;
    t.shadow = s;
    return t;
}
static NSTextField *label(NSString *s) {
    NSTextField *t = [NSTextField labelWithString:s];
    t.font = [NSFont systemFontOfSize:13];
    t.textColor = NSColor.secondaryLabelColor;
    return t;
}
static NSStackView *slide(NSString *less, NSString *more, int what, NSSlider *__strong *out) {
    NSSlider *s = [NSSlider sliderWithValue:0 minValue:0 maxValue:1 target:rays action:@selector(slid:)];
    s.trackFillColor = NSColor.labelColor;
    s.tag = what;
    s.continuous = YES;
    s.accessibilityLabel = [NSString stringWithFormat:@"%@ to %@", less, more];
    [s.widthAnchor constraintEqualToConstant:96].active = YES;
    *out = s;
    return row(@[label(less), s, label(more)], 8, NSEdgeInsetsZero);
}

void build_sun(NSView *over, NSView *picture, NSStackView *low) {
    rays = [Rays new];
    sky = [[Clear alloc] initWithFrame:picture.bounds];
    sky.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    sky.wantsLayer = YES;
    sky.hidden = YES;
    [over addSubview:sky positioned:NSWindowAbove relativeTo:picture];
    ground = stroke(1.5, 0.6, nil);
    ray = stroke(1.5, 0.75, nil);
    day = stroke(4.5, 1, @[@0, @10]);
    middle = [CALayer layer];
    middle.bounds = NSMakeRect(0, 0, 7, 7);
    middle.cornerRadius = 3.5;
    middle.backgroundColor = NSColor.whiteColor.CGColor;
    sun = [CALayer layer];
    sun.bounds = NSMakeRect(0, 0, 34, 34);
    sun.cornerRadius = 17;
    sun.borderWidth = 3;
    sun.borderColor = NSColor.whiteColor.CGColor;
    sun.shadowOffset = NSZeroSize;
    sun.shadowRadius = 16;
    sun.shadowOpacity = 1;
    for (CALayer *l in @[ground, ray, middle, day, sun]) [sky.layer addSublayer:l];

    clock_ = over_picture(44, NSFontWeightSemibold);
    name = over_picture(17, NSFontWeightMedium);
    words = row(@[clock_, name], -2, NSEdgeInsetsZero);
    words.orientation = NSUserInterfaceLayoutOrientationVertical;
    lights = [NSSegmentedControl segmentedControlWithLabels:@[@"", @"", @"", @""] trackingMode:NSSegmentSwitchTrackingSelectOne target:rays action:@selector(light:)];
    lights.controlSize = NSControlSizeLarge;
    lights.accessibilityLabel = @"Light";
    haze_row = slide(@"Clear", @"Hazy", SUN_HAZE, &haze);
    NSStackView *both = row(@[haze_row, slide(@"Hard shadows", @"Soft", SUN_SOFT, &soft)], 22, NSEdgeInsetsZero);
    controls = row(@[lights, both], 12, NSEdgeInsetsZero);
    controls.orientation = NSUserInterfaceLayoutOrientationVertical;
    missing = label(@"");
    offer = [NSButton buttonWithTitle:@"" target:rays action:@selector(put:)];
    offer.controlSize = NSControlSizeLarge;
    none = row(@[missing, offer], 14, NSEdgeInsetsZero);
    NSStackView *either = row(@[controls, none], 0, NSEdgeInsetsZero);
    [either setHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationVertical];
    panel = glass(solid(padded(either, 18, 14)), 24);
    for (NSView *v in @[words, panel]) v.hidden = YES, v.alphaValue = 0;
    NSUInteger at = low.arrangedSubviews.count - 1;
    [low insertArrangedSubview:words atIndex:at];
    [low insertArrangedSubview:panel atIndex:at + 1];
}

static NSString *said_time(int minutes) {
    static NSDateFormatter *f;
    if (!f) f = [NSDateFormatter new], f.timeStyle = NSDateFormatterShortStyle, f.dateStyle = NSDateFormatterNoStyle, f.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    return [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:minutes * 60]];
}

void kiln_window_sun(const uint8_t *json, size_t n, const float *places, size_t count) {
    @autoreleasepool {
        NSDictionary *d = n ? [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:json length:n] options:0 error:NULL] : nil;
        NSData *data = [NSData dataWithBytes:places length:count * 4];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (d) {
                BOOL here = d[@"minutes"] != nil;
                open_ = d.count > 0;
                present(words, here);
                present(panel, open_);
                if (open_) controls.hidden = !here, none.hidden = here;
                if (here) {
                    clock_.stringValue = said_time([d[@"minutes"] intValue]);
                    name.stringValue = d[@"name"];
                    NSArray *names = d[@"names"];
                    lights.selectedSegment = -1;
                    for (NSUInteger i = 0; i < names.count; i++) {
                        [lights setLabel:names[i] forSegment:i];
                        if ([names[i] isEqual:d[@"name"]]) lights.selectedSegment = i;
                    }
                    haze_row.hidden = d[@"haze"] == NSNull.null;
                    if (!(NSEvent.pressedMouseButtons & 1)) {
                        if (!haze_row.hidden) haze.doubleValue = [d[@"haze"] doubleValue];
                        soft.doubleValue = [d[@"soft"] doubleValue];
                    }
                    CGFloat up = [d[@"up"] doubleValue];
                    NSColor *c = [[NSColor colorWithSRGBRed:1 green:0.55 blue:0.16 alpha:1] blendedColorWithFraction:fmin(fmax(up / 40, 0), 1) ofColor:[NSColor colorWithSRGBRed:1 green:0.83 blue:0.36 alpha:1]];
                    if (up < 0) c = [c blendedColorWithFraction:fmin(-up / 12, 0.8) ofColor:[NSColor colorWithSRGBRed:0.3 green:0.34 blue:0.55 alpha:1]];
                    [CATransaction begin];
                    [CATransaction setDisableActions:YES];
                    sun.backgroundColor = c.CGColor;
                    sun.shadowColor = c.CGColor;
                    [CATransaction commit];
                } else if (open_) {
                    missing.stringValue = d[@"none"];
                    offer.title = d[@"offer"];
                }
            }
            const float *p = data.bytes;
            size_t all = data.length / 8;
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            sky.hidden = all < 5;
            if (all >= 5) {
                NSSize s = sky.bounds.size;
                NSPoint (^at)(size_t) = ^(size_t i) { return NSMakePoint(p[i * 2] * s.width, p[i * 2 + 1] * s.height); };
                CGMutablePathRef a = CGPathCreateMutable(), b = CGPathCreateMutable(), c = CGPathCreateMutable();
                for (size_t i = 2; i < all; i++) {
                    CGMutablePathRef q = i < 75 ? a : b;
                    (i == 2 || i == 75 ? CGPathMoveToPoint : CGPathAddLineToPoint)(q, NULL, at(i).x, at(i).y);
                }
                CGPathMoveToPoint(c, NULL, at(1).x, at(1).y);
                CGPathAddLineToPoint(c, NULL, at(0).x, at(0).y);
                ground.path = a, day.path = b, ray.path = c;
                CGPathRelease(a), CGPathRelease(b), CGPathRelease(c);
                sun.position = at(0);
                middle.position = at(1);
            }
            [CATransaction commit];
        });
    }
}
