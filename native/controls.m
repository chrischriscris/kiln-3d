// How one gets around: which keys fly, the card that shows them, and what fingers or a mouse do. It comes by itself with
// a scene that is opened until someone closed it once, and from then on when they ask for it.
#include "window.h"

static NSView *controls, *flying, *around, *things;
static NSStackView *both;
static BOOL flat, mouse;
static uint32_t down;

// The keys by where they are, not by what is written on them, so they lie together on every keyboard.
static const struct { unsigned short code; uint32_t bit; } keys[] = {{13, KEY_FORWARDS}, {0, KEY_LEFT}, {1, KEY_BACK}, {2, KEY_RIGHT}, {12, KEY_DOWN}, {14, KEY_UP}, {123, KEY_LOOK_LEFT}, {124, KEY_LOOK_RIGHT}, {126, KEY_LOOK_UP}, {125, KEY_LOOK_DOWN}};
uint32_t key_bit(unsigned short code) {
    for (size_t i = 0; i < sizeof keys / sizeof *keys; i++) if (keys[i].code == code) return keys[i].bit;
    return 0;
}
// What is written on one of them here.
static NSString *letter(uint32_t bit) {
    for (size_t i = 0; i < 6; i++) if (keys[i].bit == bit) {
        CGEventRef e = CGEventCreateKeyboardEvent(NULL, keys[i].code, true);
        CGEventSetFlags(e, 0);
        NSString *s = [NSEvent eventWithCGEvent:e].charactersIgnoringModifiers.uppercaseString;
        CFRelease(e);
        return s.length ? s : @"?";
    }
    return @"";
}

// A key as it looks on a keyboard. It lights up while it is down.
@interface Cap : NSView
@property (nonatomic) NSString *text;
@property (nonatomic) uint32_t bit;
@end
@implementation Cap
- (NSSize)intrinsicContentSize { return NSMakeSize(fmax(ceil([self.text sizeWithAttributes:@{NSFontAttributeName: self.font}].width) + 14, 26), 26); }
- (NSFont *)font { return [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold]; }
- (void)drawRect:(NSRect)_ {
    BOOL lit = self.bit & down;
    NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 0.5, 0.5) xRadius:6.5 yRadius:6.5];
    [lit ? NSColor.controlAccentColor : NSColor.quaternaryLabelColor setFill];
    [p fill];
    NSDictionary *how = @{NSFontAttributeName: self.font, NSForegroundColorAttributeName: lit ? NSColor.whiteColor : NSColor.labelColor};
    NSSize s = [self.text sizeWithAttributes:how];
    [self.text drawAtPoint:NSMakePoint((self.bounds.size.width - s.width) / 2, (self.bounds.size.height - s.height) / 2) withAttributes:how];
}
@end
static Cap *cap(NSString *text, uint32_t bit) {
    Cap *c = [Cap new];
    c.text = text;
    c.bit = bit;
    return c;
}

static NSTextField *said_as(NSString *s, NSFontWeight weight, NSColor *c) {
    NSTextField *t = [NSTextField labelWithString:s];
    t.font = [NSFont systemFontOfSize:13 weight:weight];
    t.textColor = c;
    return t;
}
static NSView *with(NSString *s) { return said_as(s, NSFontWeightMedium, NSColor.labelColor); }

// {what hands do, what that does}, one below the other, under a name.
static NSView *column(NSString *name, NSArray<NSArray *> *rows) {
    NSGridView *g = [NSGridView gridViewWithViews:@[]];
    g.translatesAutoresizingMaskIntoConstraints = NO;
    for (NSArray *r in rows) {
        NSView *hands = [r[0] isKindOfClass:NSArray.class] ? row(r[0], 4, NSEdgeInsetsZero) : with(r[0]);
        [g addRowWithViews:@[hands, said_as(r[1], NSFontWeightRegular, NSColor.labelColor)]].height = 26;
    }
    g.rowSpacing = 6;
    g.columnSpacing = 16;
    for (NSInteger i = 0; i < g.numberOfRows; i++) [g rowAtIndex:i].yPlacement = NSGridCellPlacementCenter;
    NSStackView *s = row(@[said_as(name, NSFontWeightSemibold, NSColor.labelColor), g], 10, NSEdgeInsetsZero);
    s.orientation = NSUserInterfaceLayoutOrientationVertical;
    s.alignment = NSLayoutAttributeLeading;
    return s;
}

static void fill(void) {
    if (!controls) return;
    for (NSView *v in both.arrangedSubviews.copy) [v removeFromSuperview];
    NSString *fingers = mouse ? @"Drag" : @"Two fingers";
    NSMutableArray *fly = [NSMutableArray arrayWithArray:@[
        @[@[cap(letter(KEY_FORWARDS), KEY_FORWARDS), cap(letter(KEY_LEFT), KEY_LEFT), cap(letter(KEY_BACK), KEY_BACK), cap(letter(KEY_RIGHT), KEY_RIGHT)], @"Move"],
        @[@[cap(letter(KEY_UP), KEY_UP), cap(letter(KEY_DOWN), KEY_DOWN)], flat ? @"Nearer, further" : @"Up, down"],
        @[@[cap(@"⇧ shift", KEY_FAST)], @"Faster"]]];
    if (!flat) [fly addObject:@[fingers, @"Look around"]];
    flying = column(@"Flying", fly);
    around = column(flat ? @"Without keys" : @"Around things", @[@[fingers, flat ? @"Move" : @"Go around"], @[mouse ? @"Wheel" : @"Pinch", @"Nearer, further"], @[mouse ? @"Double-click" : @"Two-finger double-tap", @"Go to a thing"], @[mouse ? @"Right button" : @"⇧ and two fingers", flat ? @"Go around" : @"Sideways"], @[@[cap(@"F", 0)], @"Go to what is selected"]]);
    things = column(@"With a thing", @[@[@"Click", @"Select it"], @[@"Drag it", @"Move it"], @[@"⇧ and drag it", @"Lift it"], @[@"Click it again", @"Its parts"], @[@"⌥ and click", @"Copy the spot"], @[@[cap(@"esc", 0)], @"Let go"]]);
    [both addArrangedSubview:flying];
    for (NSView *v in @[around, things]) {
        NSBox *rule = [NSBox new];
        rule.boxType = NSBoxSeparator;
        [both addArrangedSubview:rule];
        [both addArrangedSubview:v];
        [rule.widthAnchor constraintEqualToConstant:1].active = YES;
    }
    CGFloat tall = fmax(fmax(flying.fittingSize.height, around.fittingSize.height), things.fittingSize.height);
    for (NSView *v in both.arrangedSubviews) [v.heightAnchor constraintEqualToConstant:tall].active = YES;
    fit_controls();
}

// Where there is no room for all, flying is what one can't guess, and what to do with a thing shows by trying.
void fit_controls(void) {
    if (!controls || both.arrangedSubviews.count < 5) return;
    CGFloat room = controls.superview.superview.bounds.size.width - talk_room() - details_right() - details_left() - 32 - (details_open() ? 0 : 2 * tools_room());
    CGFloat two = flying.fittingSize.width + around.fittingSize.width + 150;
    both.arrangedSubviews[1].hidden = around.hidden = two >= room;
    both.arrangedSubviews[3].hidden = things.hidden = two + things.fittingSize.width + 46 >= room;
}

BOOL controls_open(void) { return controls && !controls.hidden && controls.alphaValue > 0; }
// Tests have no bundle, and nothing to remember it with.
static NSUserDefaults *memory(void) { return NSBundle.mainBundle.bundleIdentifier ? NSUserDefaults.standardUserDefaults : nil; }
void show_controls(BOOL yes) {
    if (yes) fill();
    // Whoever closes it knows it.
    else [memory() setBool:YES forKey:@"controls"];
    present(controls, yes);
}
void put_controls_aside(void) { if (controls_open()) present(controls, NO); }

void light_keys(uint32_t now) {
    if (now == down) return;
    down = now;
    if (!controls_open()) return;
    NSMutableArray<NSView *> *todo = [NSMutableArray arrayWithObject:both];
    while (todo.count) {
        NSView *v = todo.lastObject;
        [todo removeLastObject];
        if ([v isKindOfClass:Cap.class]) v.needsDisplay = YES;
        [todo addObjectsFromArray:v.subviews];
    }
}

void hand_is(BOOL a_mouse) {
    if (a_mouse == mouse) return;
    mouse = a_mouse;
    if (controls_open()) fill();
}

@interface Shutter : NSObject
@end
@implementation Shutter
- (void)shut:(id)_ { show_controls(NO); }
@end
static Shutter *shutter;

void build_controls(NSStackView *low) {
    shutter = [Shutter new];
    both = row(@[], 22, NSEdgeInsetsZero);
    both.alignment = NSLayoutAttributeTop;
    NSButton *shut = [NSButton buttonWithImage:symbol(@"xmark", @"Close") target:shutter action:@selector(shut:)];
    shut.bordered = NO;
    shut.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightSemibold];
    shut.contentTintColor = NSColor.secondaryLabelColor;
    shut.accessibilityLabel = @"Close Controls";
    shut.toolTip = @"Close (Esc). Help has it again, or ⌘?";
    [shut.widthAnchor constraintEqualToConstant:20].active = YES;
    [shut.heightAnchor constraintEqualToConstant:20].active = YES;
    NSStackView *all = row(@[both, shut], 14, NSEdgeInsetsZero);
    all.alignment = NSLayoutAttributeTop;
    controls = glass(solid(padded(all, 20, 16)), 24);
    controls.accessibilityLabel = @"Controls";
    controls.hidden = YES;
    controls.alphaValue = 0;
    [low insertArrangedSubview:controls atIndex:low.arrangedSubviews.count - 1];
}

void kiln_window_ways(uint32_t is_flat, uint32_t opened) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!controls) return;
        BOOL other = flat != !!is_flat;
        flat = is_flat;
        NSUserDefaults *d = memory();
        if (opened && d && ![d boolForKey:@"controls"]) show_controls(YES);
        else if (other && controls_open()) fill();
    });
}
