// What Kiln does in the background for this window: a small card for every film and picture, with its last frame. What
// they say is worked out in Blood.
#include "window.h"

static NSView *over;
static NSStackView *pile;
static NSLayoutConstraint *left;
@interface Held : NSObject
@property (nonatomic) NSView *view;
@property (nonatomic, copy) NSString *state;
@property (nonatomic) NSTextField *line;
@property (nonatomic) NSView *bar, *frame;
@end
@implementation Held
@end
static NSMutableDictionary<NSString *, Held *> *cards;
static NSMutableDictionary<NSString *, NSImage *> *frames;
static NSString *at_work;
static const CGFloat WIDE = 292;

NSString *who_works(void) { return at_work; }

// Its last frame, or a sign until there is one. A press opens the file once it is done.
@interface Frame : NSButton
@property (nonatomic) NSImage *photo;
@end
@implementation Frame
- (NSSize)intrinsicContentSize { return NSMakeSize(76, 48); }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)_ {
    NSRect b = self.bounds;
    [[NSBezierPath bezierPathWithRoundedRect:b xRadius:9 yRadius:9] addClip];
    [[NSColor.labelColor colorWithAlphaComponent:0.09] setFill];
    NSRectFillUsingOperation(b, NSCompositingOperationSourceOver);
    NSImage *i = self.photo ?: self.image;
    NSSize s = i.size;
    CGFloat k = self.photo ? fmax(b.size.width / s.width, b.size.height / s.height) : 1;
    NSRect r = NSMakeRect(NSMidX(b) - s.width * k / 2, NSMidY(b) - s.height * k / 2, s.width * k, s.height * k);
    [i drawInRect:r fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:self.photo ? 1 : 0.6 respectFlipped:YES hints:@{NSImageHintInterpolation: @(NSImageInterpolationHigh)}];
    if (self.highlighted) [[NSColor colorWithWhite:0 alpha:0.2] setFill], NSRectFillUsingOperation(b, NSCompositingOperationSourceOver);
}
@end

@interface Bar : NSView
@property (nonatomic) CGFloat done;
@property (nonatomic) BOOL still;
@end
@implementation Bar
- (NSSize)intrinsicContentSize { return NSMakeSize(NSViewNoIntrinsicMetric, 3); }
- (void)setDone:(CGFloat)d { _done = d; self.needsDisplay = YES; }
- (void)setStill:(BOOL)s { _still = s; self.needsDisplay = YES; }
- (BOOL)isAccessibilityElement { return YES; }
- (NSAccessibilityRole)accessibilityRole { return NSAccessibilityProgressIndicatorRole; }
- (NSString *)accessibilityLabel { return @"How far it is"; }
- (id)accessibilityValue { return @(_done); }
- (void)drawRect:(NSRect)_ {
    NSRect b = self.bounds;
    [[NSColor.labelColor colorWithAlphaComponent:0.16] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:b xRadius:1.5 yRadius:1.5] fill];
    if (_done <= 0) return;
    b.size.width = fmax(3, b.size.width * _done);
    [_still ? NSColor.secondaryLabelColor : NSColor.controlAccentColor setFill];
    [[NSBezierPath bezierPathWithRoundedRect:b xRadius:1.5 yRadius:1.5] fill];
}
@end

@interface Porter : NSObject
@end
@implementation Porter
- (void)stop:(NSButton *)b { said_of(JOB, 0, b.identifier); }
- (void)go:(NSButton *)b { said_of(JOB, 1, b.identifier); }
- (void)forget:(NSButton *)b { said_of(JOB, 2, b.identifier); }
- (void)open:(NSButton *)b { [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:b.identifier]]; }
- (void)find:(NSButton *)b { [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:b.identifier]]]; }
// The tools are 320 points tall, in the middle of the left side. The list of every detail takes their place.
- (void)place:(NSNotification *)_ { left.constant = details_open() ? 10 + details_left() : 10 + 72 * MAX(cards.count, 1u) > over.bounds.size.height / 2 - 160 ? tools_room() + 10 : 10; }
@end
static Porter *porter;
void place_jobs(void) { [porter place:nil]; }

static NSButton *small(NSString *sign, NSString *says, SEL what, NSString *of) {
    NSButton *b = [NSButton buttonWithImage:symbol(sign, says) target:porter action:what];
    b.bordered = NO;
    b.identifier = of;
    b.contentTintColor = NSColor.secondaryLabelColor;
    b.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightSemibold];
    b.toolTip = b.accessibilityLabel = says;
    [b.widthAnchor constraintEqualToConstant:22].active = YES;
    [b.heightAnchor constraintEqualToConstant:22].active = YES;
    return b;
}

static NSView *inside(NSDictionary *d, Held *h) {
    NSString *state = d[@"state"], *k = d[@"id"], *out = d[@"out"];
    BOOL active = [@[@"working", @"waiting"] containsObject:state], done = [state isEqual:@"done"];
    Frame *f = [Frame buttonWithTitle:@"" target:porter action:done ? @selector(open:) : NULL];
    f.bordered = NO;
    f.identifier = out;
    f.enabled = done;
    f.image = symbol([d[@"kind"] isEqual:@"film"] ? @"film" : [d[@"kind"] isEqual:@"sprites"] ? @"square.grid.3x3" : @"photo", nil);
    f.photo = frames[k];
    f.toolTip = f.accessibilityLabel = done ? [@"Open " stringByAppendingString:d[@"name"]] : [@"Last frame of " stringByAppendingString:d[@"name"]];
    NSTextField *name = [NSTextField labelWithString:d[@"name"]], *line = [NSTextField wrappingLabelWithString:d[@"line"]];
    name.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
    name.lineBreakMode = NSLineBreakByTruncatingMiddle;
    line.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
    line.textColor = NSColor.secondaryLabelColor;
    line.selectable = NO;
    line.maximumNumberOfLines = 3;
    for (NSTextField *t in @[name, line]) [t setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSMutableArray *words = [@[name, line] mutableCopy];
    if (active) [words addObject:[Bar new]];
    h.state = state;
    h.frame = f;
    h.line = line;
    h.bar = active ? words.lastObject : nil;
    NSStackView *middle = row(words, active ? 4 : 2, NSEdgeInsetsZero);
    middle.orientation = NSUserInterfaceLayoutOrientationVertical;
    middle.alignment = NSLayoutAttributeLeading;
    for (NSView *v in words) [v.widthAnchor constraintEqualToAnchor:middle.widthAnchor].active = YES;
    NSArray *what = active ? @[small(@"stop.fill", @"Stop", @selector(stop:), k)]
        : done ? @[small(@"magnifyingglass", @"Show in Finder", @selector(find:), out), small(@"xmark", @"Dismiss", @selector(forget:), k)]
        : @[small(@"arrow.clockwise", @"Go on", @selector(go:), k), small(@"xmark", @"Dismiss", @selector(forget:), k)];
    CGFloat buttons = 22 * what.count;
    line.preferredMaxLayoutWidth = WIDE - 8 - 76 - 11 - 6 - buttons - 8;
    [middle.widthAnchor constraintEqualToConstant:line.preferredMaxLayoutWidth].active = YES;
    NSStackView *all = row([@[f, middle] arrayByAddingObjectsFromArray:what], 0, NSEdgeInsetsMake(8, 8, 8, 8));
    // A long reason makes the card taller.
    [NSLayoutConstraint activateConstraints:@[
        [f.widthAnchor constraintEqualToConstant:76], [f.heightAnchor constraintEqualToConstant:48], [all.heightAnchor constraintGreaterThanOrEqualToConstant:64],
        [all.heightAnchor constraintGreaterThanOrEqualToAnchor:middle.heightAnchor constant:18]]];
    for (NSView *v in words) [v setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationVertical];
    [all setCustomSpacing:11 afterView:f];
    [all setCustomSpacing:6 afterView:middle];
    return all;
}

// {"working": who is, or nothing, "jobs": [{"id", "kind", "name", "line", "state", "done": from 0 to 1, "held", "out"}]}
void kiln_window_jobs(const uint8_t *json, size_t n) {
    @autoreleasepool {
        NSDictionary *d = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:json length:n] options:0 error:NULL];
        dispatch_async(dispatch_get_main_queue(), ^{
            at_work = [d[@"working"] length] ? d[@"working"] : nil;
            if (!pile) return;
            NSMutableSet *here = [NSMutableSet new];
            NSUInteger at = 0;
            for (NSDictionary *j in d[@"jobs"]) {
                NSString *k = j[@"id"];
                [here addObject:k];
                Held *h = cards[k] ?: [Held new];
                NSView *old = h.view;
                // A card stays the same one while only its numbers change, so that a press on it isn't lost.
                BOOL new = !old || ![h.state isEqual:j[@"state"]];
                if (new) h.view = glass(solid(inside(j, h)), 17);
                Bar *b = (Bar *)h.bar;
                h.line.stringValue = h.line.toolTip = j[@"line"];
                b.done = [j[@"done"] doubleValue];
                b.still = [j[@"held"] boolValue];
                at++;
                if (!new) continue;
                NSView *g = h.view;
                g.accessibilityLabel = j[@"name"];
                [g.widthAnchor constraintEqualToConstant:WIDE].active = YES;
                [old removeFromSuperview];
                [pile insertArrangedSubview:g atIndex:MIN(at - 1, pile.arrangedSubviews.count)];
                cards[k] = h;
                if (old) continue;
                g.alphaValue = 0;
                [NSAnimationContext runAnimationGroup:^(NSAnimationContext *c) {
                    c.duration = 0.2;
                    g.animator.alphaValue = 1;
                }];
            }
            for (NSString *k in cards.allKeys) if (![here containsObject:k]) {
                [cards[k].view removeFromSuperview];
                [cards removeObjectForKey:k];
                [frames removeObjectForKey:k];
            }
            [porter place:nil];
        });
    }
}

// The last frame of one of them, as a .png.
void kiln_window_frame(const uint8_t *job, size_t n, const uint8_t *png, size_t len) {
    @autoreleasepool {
        NSString *k = text_of(job, n);
        NSImage *i = [[NSImage alloc] initWithData:[NSData dataWithBytes:png length:len]];
        if (i) dispatch_async(dispatch_get_main_queue(), ^{
            frames[k] = i;
            Frame *f = (Frame *)cards[k].frame;
            f.photo = i;
            f.needsDisplay = YES;
        });
    }
}

static NSMenu *places;
static NSButton *film_button;

@interface Places : NSObject
@end
@implementation Places
- (void)choose:(NSMenuItem *)m { said_of(COMPUTER, 0, m.representedObject); }
- (void)remove:(NSMenuItem *)m { said_of(COMPUTER, 2, m.representedObject); }
- (void)add:(id)_ {
    NSAlert *a = [NSAlert new];
    a.messageText = @"Add Computer";
    a.informativeText = @"Kiln logs in there over SSH, with a key of yours. Everything else it brings along.";
    NSMutableArray *fields = [NSMutableArray new];
    for (NSArray *f in @[@[@"Address", @"Address, such as me@192.168.0.7"], @[@"Name", @"Name"]]) {
        NSTextField *t = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 32 - 32 * fields.count, 260, 24)];
        t.placeholderString = f[1];
        t.accessibilityLabel = f[0];
        [fields addObject:t];
    }
    NSView *both = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 260, 56)];
    both.subviews = fields;
    [fields[0] setNextKeyView:fields[1]];
    a.accessoryView = both;
    a.window.initialFirstResponder = fields[0];
    [a addButtonWithTitle:@"Add"];
    [a addButtonWithTitle:@"Cancel"];
    [a beginSheetModalForWindow:over.window completionHandler:^(NSModalResponse r) {
        if (r == NSAlertFirstButtonReturn) said_of(COMPUTER, 1, [NSString stringWithFormat:@"%@\n%@", [fields[0] stringValue], [fields[1] stringValue]]);
    }];
}
@end
static Places *keeper;

static void fill_places(NSArray *names, NSString *chosen) {
    [places removeAllItems];
    NSMenuItem *(^put)(NSString *, SEL, NSString *) = ^(NSString *title, SEL what, NSString *who) {
        NSMenuItem *m = [places addItemWithTitle:title action:what keyEquivalent:@""];
        m.target = keeper;
        m.representedObject = who;
        return m;
    };
    put(@"This Mac", @selector(choose:), @"").state = chosen.length ? NSControlStateValueOff : NSControlStateValueOn;
    for (NSString *n in names) put(n, @selector(choose:), n).state = [n isEqual:chosen] ? NSControlStateValueOn : NSControlStateValueOff;
    BOOL all = [chosen isEqual:@"all"];
    NSString *together = names.count > 1 ? @"All of Them" : [@"This Mac and " stringByAppendingString:names.firstObject ?: @""];
    if (names.count) put(together, @selector(choose:), @"all").state = all ? NSControlStateValueOn : NSControlStateValueOff;
    [places addItem:NSMenuItem.separatorItem];
    put(@"Add Computer…", @selector(add:), @"");
    if (chosen.length && !all) put([NSString stringWithFormat:@"Remove “%@”", chosen], @selector(remove:), chosen);
    film_button.toolTip = film_button.accessibilityLabel = chosen.length ? [@"Make Film on " stringByAppendingString:all ? together : chosen] : @"Make Film";
}

// {"chosen": a name, or nothing for this Mac, "computers": [names]}
void kiln_window_computers(const uint8_t *json, size_t n) {
    @autoreleasepool {
        NSDictionary *d = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:json length:n] options:0 error:NULL];
        dispatch_async(dispatch_get_main_queue(), ^{ if (places) fill_places(d[@"computers"], d[@"chosen"]); });
    }
}

// The menu of computers, which the button that makes films also has.
NSMenu *build_places(NSButton *film) {
    keeper = [Places new];
    places = [[NSMenu alloc] initWithTitle:@"Make On"];
    film_button = film;
    film.menu = places;
    fill_places(@[], @"");
    return places;
}

// Starts the background Kiln that keeps its things in `memory`, unless there is one. It doesn't belong to this process.
void kiln_window_rouse(const uint8_t *program, size_t n, const uint8_t *memory, size_t m) {
    @autoreleasepool {
        NSTask *t = [NSTask new];
        t.executableURL = [NSURL fileURLWithPath:text_of(program, n)];
        t.arguments = @[@"serve", text_of(memory, m), @"start"];
        NSMutableDictionary *env = NSProcessInfo.processInfo.environment.mutableCopy;
        for (NSString *k in env.allKeys) if ([k hasPrefix:@"DYLD_"]) [env removeObjectForKey:k];
        t.environment = env;
        t.standardInput = t.standardOutput = t.standardError = NSFileHandle.fileHandleWithNullDevice;
        [t launchAndReturnError:NULL];
    }
}

void build_jobs(NSView *on) {
    over = on;
    porter = [Porter new];
    cards = [NSMutableDictionary new];
    frames = [NSMutableDictionary new];
    pile = row(@[], 8, NSEdgeInsetsZero);
    pile.orientation = NSUserInterfaceLayoutOrientationVertical;
    pile.alignment = NSLayoutAttributeLeading;
    [on addSubview:pile];
    // Below the name of the scene, and beside the tools where the window is too low for both.
    left = [pile.leadingAnchor constraintEqualToAnchor:on.leadingAnchor constant:10];
    [NSLayoutConstraint activateConstraints:@[left, [pile.topAnchor constraintEqualToAnchor:on.topAnchor constant:10]]];
    on.postsFrameChangedNotifications = YES;
    [NSNotificationCenter.defaultCenter addObserver:porter selector:@selector(place:) name:NSViewFrameDidChangeNotification object:on];
    [porter place:nil];
}
