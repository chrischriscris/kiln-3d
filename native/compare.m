// Before and after: a line across the picture that hands can drag, with the picture of before at the left of it, and what
// is different, to put back one by one. What that means is decided in Blood.
#include "window.h"

static NSView *over, *canvas, *bar;
static NSPopUpButton *moments;
static NSButton *count;
static NSPopover *list;
static NSArray<NSDictionary *> *changes;

// As `held` has them.
enum { BESIDE_IT, ANOTHER_TIME, PUT_BACK, ALL_BACK, TOUCH_IT };

@interface Divider : NSView
@property (nonatomic) CGFloat part;
@property (nonatomic) CALayer *old, *cut, *line, *knob;
@property (nonatomic) NSView *before, *after;
@end
@implementation Divider
- (BOOL)isFlipped { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent *)_ { return YES; }
// Only the line itself is in the way of what is behind it.
- (NSView *)hitTest:(NSPoint)p { return !self.hidden && fabs([self convertPoint:p fromView:self.superview].x - self.part * self.bounds.size.width) < 14 ? self : nil; }
- (void)resetCursorRects { [self addCursorRect:NSMakeRect(self.part * self.bounds.size.width - 14, 0, 28, self.bounds.size.height) cursor:NSCursor.resizeLeftRightCursor]; }
- (void)scrollWheel:(NSEvent *)e { [canvas scrollWheel:e]; }
- (void)magnifyWithEvent:(NSEvent *)e { [canvas magnifyWithEvent:e]; }
- (void)mouseDown:(NSEvent *)_ { [self.window makeFirstResponder:canvas]; }
- (void)mouseDragged:(NSEvent *)e {
    self.part = fmin(fmax([self convertPoint:e.locationInWindow fromView:nil].x / self.bounds.size.width, 0.02), 0.98);
    [self arrange];
}
- (void)mouseUp:(NSEvent *)_ { [self.window invalidateCursorRectsForView:self]; }
- (BOOL)isAccessibilityElement { return YES; }
- (NSAccessibilityRole)accessibilityRole { return NSAccessibilitySplitterRole; }
- (NSString *)accessibilityLabel { return @"Before and now"; }
- (id)accessibilityValue { return @(self.part); }
- (void)setFrameSize:(NSSize)s {
    [super setFrameSize:s];
    [self arrange];
}
- (void)arrange {
    NSSize s = self.bounds.size;
    CGFloat x = round(self.part * s.width);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.old.frame = self.bounds;
    self.cut.frame = NSMakeRect(0, 0, x, s.height);
    self.line.frame = NSMakeRect(x - 1, 0, 2, s.height);
    self.knob.position = NSMakePoint(x, round(s.height * 0.5));
    [CATransaction commit];
    NSSize a = self.before.fittingSize, b = self.after.fittingSize;
    self.before.frame = NSMakeRect(x - a.width - 12, 16, a.width, a.height);
    self.after.frame = NSMakeRect(x + 12, 16, b.width, b.height);
    self.before.alphaValue = x - a.width > 24;
    self.after.alphaValue = x + b.width < s.width - 24;
}
@end
static Divider *divider;

BOOL comparing(void) { return divider && !divider.hidden; }

static NSView *tag_of(NSString *s) {
    NSTextField *t = [NSTextField labelWithString:s];
    t.font = [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold];
    NSView *v = glass(row(@[t], 0, NSEdgeInsetsMake(5, 11, 5, 11)), 13);
    v.translatesAutoresizingMaskIntoConstraints = YES;
    return v;
}

@interface Judge : NSObject
@end
@implementation Judge
- (void)chose:(NSPopUpButton *)p { happened_to(COMPARE, ANOTHER_TIME, p.indexOfSelectedItem, 0, 0, 0); }
- (void)done:(id)_ { [list close]; happened_to(COMPARE, BESIDE_IT, 0, 0, 0, 0); }
- (void)back:(NSButton *)b { happened_to(COMPARE, PUT_BACK, b.tag, 0, 0, 0); }
- (void)allBack:(id)_ { [list close]; happened_to(COMPARE, ALL_BACK, 0, 0, 0, 0); }
- (void)touch:(NSButton *)b { happened_to(COMPARE, TOUCH_IT, b.tag, 0, 0, 0); }
- (void)list:(NSButton *)b {
    if (list.shown) { [list close]; return; }
    [list showRelativeToRect:b.bounds ofView:b preferredEdge:NSRectEdgeMaxY];
}
@end
static Judge *judge;

@interface Turned : NSStackView
@end
@implementation Turned
- (BOOL)isFlipped { return YES; }
@end

// One row for each thing that is different.
static NSView *rows_of(void) {
    CGFloat wide = 320;
    Turned *all = [Turned new];
    all.orientation = NSUserInterfaceLayoutOrientationVertical;
    all.alignment = NSLayoutAttributeLeading;
    all.spacing = 8;
    all.translatesAutoresizingMaskIntoConstraints = NO;
    int k = 0;
    for (NSDictionary *c in changes) {
        NSButton *name = [NSButton buttonWithTitle:c[@"name"] target:judge action:@selector(touch:)];
        name.bordered = NO;
        name.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
        name.contentTintColor = NSColor.labelColor;
        name.lineBreakMode = NSLineBreakByTruncatingTail;
        // Nothing to touch there. It isn't grey, which would look as if the change were gone.
        if (![c[@"thing"] boolValue]) name.action = NULL;
        NSTextField *about = [NSTextField labelWithString:c[@"about"]];
        about.font = [NSFont systemFontOfSize:12];
        about.textColor = NSColor.secondaryLabelColor;
        about.lineBreakMode = NSLineBreakByTruncatingTail;
        about.toolTip = c[@"about"];
        [about setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        NSButton *back = [NSButton buttonWithTitle:@"Put Back" target:judge action:@selector(back:)];
        back.accessibilityLabel = [@"Put Back " stringByAppendingString:c[@"name"]];
        name.tag = back.tag = k++;
        NSStackView *words = row(@[name, row(@[about], 0, NSEdgeInsetsMake(0, 2, 0, 0))], 1, NSEdgeInsetsZero);
        words.orientation = NSUserInterfaceLayoutOrientationVertical;
        words.alignment = NSLayoutAttributeLeading;
        NSView *gap = [NSView new];
        [gap setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
        [back setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
        NSStackView *one = row(@[words, gap, back], 8, NSEdgeInsetsZero);
        [one.widthAnchor constraintEqualToConstant:wide - 28].active = YES;
        [all addArrangedSubview:one];
    }
    NSScrollView *s = [NSScrollView new];
    s.drawsBackground = NO;
    s.hasVerticalScroller = YES;
    s.scrollerStyle = NSScrollerStyleOverlay;
    s.documentView = all;
    s.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[[all.leadingAnchor constraintEqualToAnchor:s.contentView.leadingAnchor], [all.topAnchor constraintEqualToAnchor:s.contentView.topAnchor], [s.widthAnchor constraintEqualToConstant:wide - 28], [s.heightAnchor constraintEqualToConstant:fmin(all.fittingSize.height, 340)]]];
    NSButton *every = [NSButton buttonWithTitle:@"Put All Back" target:judge action:@selector(allBack:)];
    every.accessibilityLabel = @"Put All Back";
    NSStackView *both = row(changes.count > 1 ? @[s, every] : @[s], 12, NSEdgeInsetsZero);
    both.orientation = NSUserInterfaceLayoutOrientationVertical;
    both.alignment = NSLayoutAttributeTrailing;
    return padded(both, 14, 14);
}

// {"moments": [names], "which": of them, "changes": [{"name", "about", "thing": whether it is there to be touched}]}
void kiln_window_compare(const uint8_t *json, size_t n) {
    @autoreleasepool {
        NSDictionary *d = n ? [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:json length:n] options:0 error:NULL] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!over) return;
            if (!d) {
                [list close];
                present(divider, NO);
                present(bar, NO);
                divider.old.contents = nil;
                return;
            }
            [moments removeAllItems];
            for (NSString *s in d[@"moments"]) [moments.menu addItemWithTitle:s action:nil keyEquivalent:@""];
            [moments selectItemAtIndex:[d[@"which"] integerValue]];
            changes = d[@"changes"];
            count.title = changes.count == 1 ? @"1 Change" : changes.count ? [NSString stringWithFormat:@"%lu Changes", (unsigned long)changes.count] : @"No Changes";
            count.accessibilityLabel = @"Changes";
            count.enabled = changes.count > 0;
            if (!changes.count) [list close];
            NSViewController *c = [NSViewController new];
            c.view = rows_of();
            list.contentViewController = c;
            // The line starts in the middle of what one can see.
            if (divider.hidden) {
                fold_question();
                divider.part = (over.bounds.size.width - talk_room() - details_right() + details_left()) / 2 / over.bounds.size.width;
            }
            present(divider, YES);
            present(bar, YES);
            [divider arrange];
        });
    }
}

// The picture of before, as in `kiln_window_show`.
int32_t kiln_window_before(const uint8_t *rgba, size_t len, uint32_t w, uint32_t h, uint32_t fade) {
    @autoreleasepool {
        if (len < (size_t)w * h * 4) return -1;
        CGDataProviderRef p = CGDataProviderCreateWithCFData((__bridge CFDataRef)[NSData dataWithBytes:rgba length:(size_t)w * h * 4]);
        CGColorSpaceRef c = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGImageRef i = CGImageCreate(w, h, 8, 32, (size_t)w * 4, c, (uint32_t)kCGImageAlphaNoneSkipLast, p, NULL, true, kCGRenderingIntentDefault);
        CGColorSpaceRelease(c);
        CGDataProviderRelease(p);
        if (!i) return -1;
        dispatch_async(dispatch_get_main_queue(), ^{
            CALayer *l = divider.old;
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            if (fade & 1 && l.contents) {
                CATransition *t = [CATransition animation];
                t.duration = 0.18;
                [l addAnimation:t forKey:@"fade"];
            } else [l removeAnimationForKey:@"fade"];
            l.magnificationFilter = fade & 2 ? kCAFilterNearest : kCAFilterLinear;
            l.contents = (__bridge id)i;
            [CATransaction commit];
            CGImageRelease(i);
        });
        return 0;
    }
}

void toggle_compare(void) { happened_to(COMPARE, BESIDE_IT, 0, 0, 0, 0); }

void build_compare(NSView *on, NSView *picture, NSStackView *low) {
    over = on;
    canvas = picture;
    judge = [Judge new];
    divider = [[Divider alloc] initWithFrame:picture.bounds];
    divider.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    divider.wantsLayer = YES;
    divider.part = 0.5;
    divider.old = [CALayer layer];
    divider.old.contentsGravity = kCAGravityResizeAspectFill;
    divider.old.masksToBounds = YES;
    divider.cut = [CALayer layer];
    divider.cut.backgroundColor = NSColor.blackColor.CGColor;
    divider.old.mask = divider.cut;
    divider.line = [CALayer layer];
    divider.line.backgroundColor = NSColor.whiteColor.CGColor;
    divider.line.shadowOpacity = 0.4;
    divider.line.shadowRadius = 3;
    divider.line.shadowOffset = NSZeroSize;
    divider.knob = grip(@"arrow.left.and.right");
    for (CALayer *l in @[divider.old, divider.line, divider.knob]) [divider.layer addSublayer:l];
    divider.before = tag_of(@"Before");
    divider.after = tag_of(@"Now");
    [divider addSubview:divider.before];
    [divider addSubview:divider.after];
    divider.hidden = YES;
    divider.alphaValue = 0;
    // Under everything that lies over the picture.
    [on addSubview:divider positioned:NSWindowAbove relativeTo:picture];

    moments = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    moments.target = judge;
    moments.action = @selector(chose:);
    moments.accessibilityLabel = @"Compare with";
    [moments.widthAnchor constraintLessThanOrEqualToConstant:260].active = YES;
    count = [NSButton buttonWithTitle:@"" target:judge action:@selector(list:)];
    NSButton *done = [NSButton buttonWithTitle:@"Done" target:judge action:@selector(done:)];
    done.accessibilityLabel = @"Done Comparing";
    for (NSControl *c in @[moments, count, done]) c.controlSize = NSControlSizeLarge;
    if (@available(macOS 26.0, *)) for (NSButton *b in @[moments, count, done]) b.borderShape = NSControlBorderShapeCapsule;
    bar = glass(solid(row(@[moments, count, done], 8, NSEdgeInsetsMake(8, 10, 8, 10))), 24);
    [bar.heightAnchor constraintEqualToConstant:48].active = YES;
    bar.hidden = YES;
    bar.alphaValue = 0;
    [low insertArrangedSubview:bar atIndex:1];
    list = [NSPopover new];
    list.behavior = NSPopoverBehaviorTransient;
}
