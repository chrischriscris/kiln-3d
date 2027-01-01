// Every detail: what is in the scene on the left, and all that can be set about one of it on the right. The rows come from
// Blood with their names, values and choices. This only knows which control each kind of them gets.
#include "window.h"

static NSView *over, *canvas, *left, *right;
static NSTableView *things, *rows;
static NSSearchField *search;
static BOOL open_;
static const CGFloat SIDE = 216, WIDE = 340, THREE = 184, ONE = 124, EDGE = 14;
// What Blood said last, and what of it is in the table: a chapter, or one of its settings.
static NSArray<NSDictionary *> *listed, *chapters, *shown;
static NSString *subject = @"";
static NSMutableDictionary<NSString *, NSNumber *> *unfolded;
static NSMutableDictionary<NSString *, NSImage *> *sights;
static BOOL quiet;

BOOL details_open(void) { return open_; }
CGFloat details_left(void) { return open_ && !left.hidden ? SIDE + 10 : 0; }
CGFloat details_right(void) { return open_ ? WIDE + 10 : 0; }

enum { TYPED, NUDGED, LEFT_OUT, AS_COMMAND, OVER_TIME };
// Settings that hands have set, by key.
static NSArray<NSString *> *held_keys;
static void set(NSString *key, int how, NSString *words, double steps, BOOL stays) { told((Deed){FIELD, how, steps, 0, 0, stays}, [NSString stringWithFormat:@"%@\n%@", key, words]); }

static NSTextField *label(CGFloat size, NSFontWeight weight, NSColor *color) {
    NSTextField *t = [NSTextField labelWithString:@""];
    t.font = [NSFont systemFontOfSize:size weight:weight];
    t.textColor = color;
    t.lineBreakMode = NSLineBreakByTruncatingTail;
    [t setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    t.translatesAutoresizingMaskIntoConstraints = NO;
    return t;
}

// ---- One setting.

// Where a value can be typed in. A press anywhere on it is as good as one on the text.
@interface Pit : NSView
@property (nonatomic) NSTextField *field;
@end
@implementation Pit
- (instancetype)initWithDelegate:(id<NSTextFieldDelegate>)d {
    self = [super initWithFrame:NSZeroRect];
    self.wantsLayer = YES;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    NSTextField *f = self.field = [NSTextField textFieldWithString:@""];
    f.bordered = f.drawsBackground = NO;
    f.focusRingType = NSFocusRingTypeNone;
    f.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
    f.alignment = NSTextAlignmentRight;
    f.usesSingleLineMode = YES;
    f.lineBreakMode = NSLineBreakByTruncatingTail;
    f.delegate = d;
    f.translatesAutoresizingMaskIntoConstraints = NO;
    [f setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self addSubview:f];
    [NSLayoutConstraint activateConstraints:@[[f.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:3], [f.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-4], [f.centerYAnchor constraintEqualToAnchor:self.centerYAnchor], [self.heightAnchor constraintEqualToConstant:24]]];
    return self;
}
- (BOOL)wantsUpdateLayer { return YES; }
- (void)updateLayer {
    BOOL on = self.field.currentEditor != nil;
    self.layer.cornerRadius = 7;
    self.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:on ? 0.14 : 0.075].CGColor;
    self.layer.borderWidth = on ? 1.5 : 0;
    self.layer.borderColor = NSColor.controlAccentColor.CGColor;
}
- (void)mouseDown:(NSEvent *)_ { if (self.field.enabled) [self.window makeFirstResponder:self.field]; }
@end

@class Line;
// The name of a setting. If that is a number, dragging the name changes it.
@interface Name : NSTextField
@property (nonatomic, weak) Line *line;
@end

@interface Line : NSTableCellView <NSTextFieldDelegate>
@property (nonatomic) NSDictionary *d;
@property (nonatomic) Name *name;
@property (nonatomic) NSButton *more;
@property (nonatomic) NSArray<Pit *> *pits;
@property (nonatomic) NSPopUpButton *choice;
@property (nonatomic) NSSwitch *flip;
@property (nonatomic) NSColorWell *well;
@property (nonatomic) BOOL under;
- (void)fill:(NSDictionary *)d;
@end

@implementation Name
- (BOOL)slides {
    NSDictionary *d = self.line.d;
    if ([d[@"moves"] boolValue]) return NO;
    // What can be one number or several slides while it is one.
    NSScanner *s = [NSScanner scannerWithString:d[@"value"]];
    return [d[@"kind"] isEqual:@"number"] || ([d[@"kind"] isEqual:@"any"] && [s scanDouble:NULL] && s.atEnd);
}
- (void)resetCursorRects { if (self.slides) [self addCursorRect:self.bounds cursor:NSCursor.resizeLeftRightCursor]; }
- (void)mouseDown:(NSEvent *)e {
    [self.window makeFirstResponder:canvas];
    if (!self.slides) return;
    // Until the hand lets go, here: the rows may be other ones by then, when a material gets a copy.
    NSString *key = self.line.d[@"key"];
    NSWindow *w = self.window;
    CGFloat from = e.locationInWindow.x;
    BOOL going = NO;
    do {
        e = [w nextEventMatchingMask:NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp];
        CGFloat by = e.locationInWindow.x - from;
        going |= fabs(by) >= 3;
        if (going) set(key, NUDGED, @"", by, e.type == NSEventTypeLeftMouseUp);
    } while (e.type != NSEventTypeLeftMouseUp);
}
@end

@implementation Line
- (instancetype)initWithKind:(NSString *)kind {
    self = [super initWithFrame:NSZeroRect];
    self.identifier = kind;
    self.name = [Name labelWithString:@""];
    self.name.line = self;
    self.name.font = [NSFont systemFontOfSize:12];
    self.name.lineBreakMode = NSLineBreakByTruncatingTail;
    self.name.translatesAutoresizingMaskIntoConstraints = NO;
    [self.name setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    self.more = [NSButton buttonWithImage:symbol(@"ellipsis", @"More") target:self action:@selector(options:)];
    self.more.bordered = NO;
    self.more.contentTintColor = NSColor.secondaryLabelColor;
    self.more.alphaValue = 0;
    self.more.translatesAutoresizingMaskIntoConstraints = NO;
    NSView *v;
    if ([kind isEqual:@"three"] || [kind isEqual:@"two"]) {
        NSMutableArray *all = [NSMutableArray new];
        for (int i = 0; i < ([kind isEqual:@"three"] ? 3 : 2); i++) [all addObject:[[Pit alloc] initWithDelegate:self]];
        self.pits = all;
        NSStackView *s = row(all, 4, NSEdgeInsetsZero);
        s.distribution = NSStackViewDistributionFillEqually;
        v = s;
    } else if ([kind isEqual:@"choice"]) {
        self.choice = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
        self.choice.controlSize = NSControlSizeSmall;
        self.choice.font = [NSFont systemFontOfSize:12];
        self.choice.target = self;
        self.choice.action = @selector(chose:);
        v = self.choice;
    } else if ([kind isEqual:@"switch"] || [kind isEqual:@"part"]) {
        self.flip = [NSSwitch new];
        self.flip.controlSize = NSControlSizeMini;
        self.flip.target = self;
        self.flip.action = @selector(flipped:);
        v = self.flip;
    } else if ([kind isEqual:@"color"]) {
        self.well = [NSColorWell new];
        if (@available(macOS 13.0, *)) self.well.colorWellStyle = NSColorWellStyleMinimal;
        self.well.target = self;
        self.well.action = @selector(coloured:);
        [self.well.widthAnchor constraintEqualToConstant:46].active = YES;
        [self.well.heightAnchor constraintEqualToConstant:22].active = YES;
        v = self.well;
    } else {
        self.pits = @[[[Pit alloc] initWithDelegate:self]];
        v = self.pits[0];
    }
    CGFloat wide = self.flip || self.well ? 46 : self.pits.count > 1 || [kind isEqual:@"text"] ? THREE : ONE;
    v.translatesAutoresizingMaskIntoConstraints = NO;
    for (NSView *x in @[self.name, self.more, v]) [self addSubview:x];
    [NSLayoutConstraint activateConstraints:@[
        [self.name.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:EDGE], [self.name.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [self.name.trailingAnchor constraintLessThanOrEqualToAnchor:self.more.leadingAnchor constant:-2],
        [self.more.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-EDGE - wide - 3], [self.more.centerYAnchor constraintEqualToAnchor:self.centerYAnchor], [self.more.widthAnchor constraintEqualToConstant:18],
        [v.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-EDGE], [v.centerYAnchor constraintEqualToAnchor:self.centerYAnchor]]];
    if (self.pits || self.choice) [v.widthAnchor constraintEqualToConstant:wide].active = YES;
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect owner:self userInfo:nil]];
    return self;
}
- (void)mouseEntered:(NSEvent *)_ { self.more.alphaValue = 1; }
- (void)mouseExited:(NSEvent *)_ { self.more.alphaValue = 0; }

- (void)fill:(NSDictionary *)d {
    // Not under someone's fingers.
    for (Pit *p in self.pits) if (p.field.currentEditor && [d[@"key"] isEqual:self.d[@"key"]]) return;
    BOOL fixed = [d[@"moves"] boolValue], isset = [d[@"set"] boolValue];
    self.d = d;
    // It has to stay right when the Mac goes from light to dark.
    static NSColor *pale;
    if (!pale) pale = [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *a) {
        __block NSColor *c;
        [a performAsCurrentDrawingAppearance:^{ c = [[NSColor.labelColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace] colorWithAlphaComponent:0.52]; }];
        return c;
    }];
    NSColor *ink = isset ? NSColor.labelColor : pale;
    self.name.stringValue = d[@"name"];
    self.name.textColor = ink;
    // Next to three numbers there is no room for what they are in.
    if (self.pits.count > 1 && [d[@"unit"] length] && ![d[@"unit"] isEqual:@"°"]) {
        NSMutableAttributedString *t = [[NSMutableAttributedString alloc] initWithString:[d[@"name"] stringByAppendingFormat:@" %@", d[@"unit"]] attributes:@{NSFontAttributeName: self.name.font, NSForegroundColorAttributeName: ink}];
        [t addAttribute:NSForegroundColorAttributeName value:NSColor.secondaryLabelColor range:NSMakeRange([d[@"name"] length], [d[@"unit"] length] + 1)];
        self.name.attributedStringValue = t;
    }
    if ([held_keys containsObject:d[@"key"]]) {
        NSMutableAttributedString *t = [self.name.attributedStringValue mutableCopy];
        NSTextAttachment *a = [NSTextAttachment new];
        a.image = [symbol(@"hand.raised.fill", @"Set by you") imageWithSymbolConfiguration:[[NSImageSymbolConfiguration configurationWithPointSize:9 weight:NSFontWeightMedium] configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithHierarchicalColor:NSColor.secondaryLabelColor]]];
        [t appendAttributedString:[[NSAttributedString alloc] initWithString:@" "]];
        [t appendAttributedString:[NSAttributedString attributedStringWithAttachment:a]];
        self.name.attributedStringValue = t;
    }
    NSString *help = [d[@"help"] length] ? d[@"help"] : nil;
    self.name.toolTip = fixed ? @"Changes over time. Its keys are under Movement." : help ? [NSString stringWithFormat:@"%@\n%@", d[@"name"], help] : d[@"name"];
    self.more.accessibilityLabel = [@"More about " stringByAppendingString:d[@"name"]];
    NSString *value = d[@"value"], *unit = d[@"unit"];
    if (self.pits) {
        NSArray<NSString *> *all = self.pits.count > 1 && value.length ? [value componentsSeparatedByString:@"\t"] : @[value];
        NSArray *sides = @[@"x", @"y", @"z"];
        BOOL number = self.pits.count > 1 || [d[@"kind"] isEqual:@"number"];
        for (NSUInteger i = 0; i < self.pits.count; i++) {
            NSTextField *f = self.pits[i].field;
            NSString *one = i < all.count ? all[i] : @"";
            if (number && one.length && [unit isEqual:@"°"]) one = [one stringByAppendingString:unit];
            else if (self.pits.count == 1 && number && one.length && [unit length]) one = [NSString stringWithFormat:@"%@ %@", one, unit];
            // What it was goes along, to tell whether someone changed it.
            f.stringValue = f.identifier = one;
            f.placeholderString = self.pits.count > 1 ? sides[i] : @"Not set";
            f.textColor = ink;
            f.enabled = !fixed;
            f.toolTip = one;
            f.accessibilityLabel = self.pits.count > 1 ? [NSString stringWithFormat:@"%@ %@", d[@"name"], sides[i]] : d[@"name"];
            self.pits[i].needsDisplay = YES;
        }
    }
    if (self.choice) {
        if (![self.choice.itemTitles isEqual:d[@"labels"]]) {
            [self.choice removeAllItems];
            // A menu made of items keeps two of the same name apart.
            for (NSString *l in d[@"labels"]) [self.choice.menu addItemWithTitle:l action:nil keyEquivalent:@""];
        }
        [self.choice selectItemAtIndex:[d[@"choices"] indexOfObject:value]];
        self.choice.enabled = !fixed;
        self.choice.accessibilityLabel = d[@"name"];
    }
    if (self.flip) {
        self.flip.state = [value isEqual:@"true"];
        self.flip.enabled = !fixed;
        self.flip.accessibilityLabel = d[@"name"];
    }
    if (self.well) {
        if (value.length == 7) self.well.color = color_of(value);
        self.well.enabled = !fixed;
        self.well.alphaValue = value.length ? 1 : 0.4;
        self.well.accessibilityLabel = d[@"name"];
    }
    [self.window invalidateCursorRectsForView:self.name];
}

- (void)chose:(NSPopUpButton *)p { set(self.d[@"key"], TYPED, self.d[@"choices"][p.indexOfSelectedItem], 0, YES); }
- (void)flipped:(NSSwitch *)s { set(self.d[@"key"], TYPED, s.state ? @"true" : @"false", 0, YES); }
- (void)coloured:(NSColorWell *)w {
    NSColor *c = [w.color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    int (^byte)(CGFloat) = ^(CGFloat v) { return (int)lround(fmin(fmax(v, 0), 1) * 255); };
    set(self.d[@"key"], TYPED, [NSString stringWithFormat:@"#%02x%02x%02x", byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent)], 0, NO);
}
- (void)controlTextDidBeginEditing:(NSNotification *)n { ((NSView *)n.object).superview.needsDisplay = YES; }
- (void)controlTextDidEndEditing:(NSNotification *)n {
    NSTextField *changed = n.object;
    changed.superview.needsDisplay = YES;
    if ([changed.stringValue isEqual:changed.identifier]) return;
    changed.identifier = changed.stringValue;
    NSMutableArray *all = [NSMutableArray new];
    for (Pit *p in self.pits) [all addObject:p.field.stringValue];
    set(self.d[@"key"], TYPED, [all componentsJoinedByString:@"\t"], 0, YES);
}
- (BOOL)control:(NSControl *)c textView:(NSTextView *)_ doCommandBySelector:(SEL)s {
    if (s == @selector(cancelOperation:)) c.stringValue = c.identifier;
    else if (s != @selector(insertNewline:)) return NO;
    [canvas.window makeFirstResponder:canvas];
    return YES;
}

- (NSMenu *)menuForEvent:(NSEvent *)_ { return self.options; }
- (NSMenu *)options {
    NSMenu *m = [NSMenu new];
    [m addItemWithTitle:@"Copy as Command" action:@selector(copyCommand:) keyEquivalent:@""].target = self;
    NSMenuItem *r = [m addItemWithTitle:@"Reset" action:@selector(reset:) keyEquivalent:@""];
    r.target = self;
    r.toolTip = @"As if the scene said nothing about it";
    NSMenuItem *t = [m addItemWithTitle:@"Change Over Time" action:@selector(overTime:) keyEquivalent:@""];
    t.target = self;
    NSMenuItem *h = [m addItemWithTitle:@"Set by You" action:@selector(hold:) keyEquivalent:@""];
    h.target = self;
    h.toolTip = @"The agent leaves it as it is";
    h.state = [held_keys containsObject:self.d[@"key"]];
    m.autoenablesItems = NO;
    t.enabled = ![self.d[@"moves"] boolValue] && ![self.d[@"key"] hasPrefix:@"[\"animate\""];
    r.enabled = [self.d[@"set"] boolValue] && ![self.d[@"needed"] boolValue];
    return m;
}
- (void)options:(NSButton *)b { [self.options popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSMaxY(b.bounds) + 4) inView:b]; }
- (void)hold:(NSMenuItem *)i { told((Deed){HOLD, 0, !i.state, 0, 0, 0}, self.d[@"key"]); }
- (void)copyCommand:(id)_ { set(self.d[@"key"], AS_COMMAND, @"", 0, YES); }
- (void)overTime:(id)_ { set(self.d[@"key"], OVER_TIME, @"", 0, YES); }
- (void)reset:(id)_ { set(self.d[@"key"], LEFT_OUT, @"", 0, YES); }
@end

// ---- The two tables.

@interface Heading : NSTableCellView
@property (nonatomic) NSButton *fold;
@property (nonatomic) NSTextField *about;
@end
@implementation Heading
@end

@interface Thing : NSTableCellView
@property (nonatomic) NSTextField *name, *about;
@property (nonatomic) NSImageView *photo;
@property (nonatomic, copy) NSString *key;
@end
@implementation Thing
@end

// The system's own selection is a loud blue when its table has the keyboard.
@interface Calm : NSTableRowView
@end
@implementation Calm
- (void)drawSelectionInRect:(NSRect)_ {
    [[NSColor.labelColor colorWithAlphaComponent:0.12] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 6, 1) xRadius:12 yRadius:12] fill];
}
- (BOOL)isEmphasized { return NO; }
@end

// A table keeps presses on its text to itself, and gives a field the keyboard only at the second one.
@interface Rows : NSTableView
@end
@implementation Rows
- (BOOL)validateProposedFirstResponder:(NSResponder *)r forEvent:(NSEvent *)e { return YES; }
@end

static void refill(BOOL top);

@interface Keeper : NSObject <NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate>
@end
@implementation Keeper
- (NSInteger)numberOfRowsInTableView:(NSTableView *)t { return t == things ? listed.count : shown.count; }
- (CGFloat)tableView:(NSTableView *)t heightOfRow:(NSInteger)i { return t == things ? 54 : shown[i][@"rows"] ? 38 : 30; }
- (BOOL)tableView:(NSTableView *)t shouldSelectRow:(NSInteger)_ { return t == things; }
- (NSTableRowView *)tableView:(NSTableView *)t rowViewForRow:(NSInteger)_ { return t == things ? [Calm new] : nil; }
// With the keyboard in the list, the first letters of a name find it.
- (NSString *)tableView:(NSTableView *)t typeSelectStringForTableColumn:(NSTableColumn *)_ row:(NSInteger)i { return t == things ? listed[i][@"name"] : nil; }
// Twice on one, and one goes there.
- (void)visit:(id)_ { if (things.clickedRow >= 0) happened_to(GO_TO, 1, 0.5, 0.5, 0, 0); }
- (void)tableViewSelectionDidChange:(NSNotification *)n {
    if (n.object == things && !quiet && things.selectedRow >= 0) said(SUBJECT, listed[things.selectedRow][@"key"], 0, 0, 0);
}
- (NSView *)tableView:(NSTableView *)t viewForTableColumn:(NSTableColumn *)_ row:(NSInteger)i {
    if (t == things) {
        Thing *v = [t makeViewWithIdentifier:@"thing" owner:self] ?: [self newThing];
        [self put:listed[i] in:v];
        return v;
    }
    NSDictionary *d = shown[i];
    if (d[@"rows"]) {
        Heading *v = [t makeViewWithIdentifier:@"heading" owner:self] ?: [self newHeading];
        [self head:d in:v];
        return v;
    }
    Line *v = [t makeViewWithIdentifier:d[@"kind"] owner:self] ?: [[Line alloc] initWithKind:d[@"kind"]];
    [v fill:d];
    return v;
}
- (Thing *)newThing {
    Thing *v = [Thing new];
    v.identifier = @"thing";
    v.name = label(13, NSFontWeightSemibold, NSColor.labelColor);
    v.about = label(11, NSFontWeightRegular, NSColor.secondaryLabelColor);
    v.photo = [NSImageView new];
    v.photo.wantsLayer = YES;
    v.photo.layer.cornerRadius = 10;
    v.photo.layer.masksToBounds = YES;
    v.photo.imageScaling = NSImageScaleNone;
    v.photo.contentTintColor = NSColor.secondaryLabelColor;
    v.photo.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:16 weight:NSFontWeightMedium];
    NSStackView *words = row(@[v.name, v.about], 1, NSEdgeInsetsZero);
    words.orientation = NSUserInterfaceLayoutOrientationVertical;
    words.alignment = NSLayoutAttributeLeading;
    v.photo.translatesAutoresizingMaskIntoConstraints = NO;
    [v addSubview:v.photo];
    [v addSubview:words];
    [NSLayoutConstraint activateConstraints:@[
        [v.photo.leadingAnchor constraintEqualToAnchor:v.leadingAnchor constant:13], [v.photo.centerYAnchor constraintEqualToAnchor:v.centerYAnchor], [v.photo.widthAnchor constraintEqualToConstant:40], [v.photo.heightAnchor constraintEqualToConstant:40],
        [words.leadingAnchor constraintEqualToAnchor:v.photo.trailingAnchor constant:10], [words.trailingAnchor constraintLessThanOrEqualToAnchor:v.trailingAnchor constant:-12], [words.centerYAnchor constraintEqualToAnchor:v.centerYAnchor]]];
    return v;
}
- (void)put:(NSDictionary *)d in:(Thing *)v {
    v.key = d[@"key"];
    v.name.stringValue = d[@"name"];
    v.about.stringValue = d[@"about"];
    v.toolTip = d[@"name"];
    NSDictionary *signs = @{@"thing": @"cube", @"sun": @"sun.max", @"light": @"lightbulb", @"sound": @"speaker.wave.2", @"camera": @"camera", @"sky": @"cloud.sun", @"picture": @"photo", @"look": @"paintbrush", @"shot": @"film", @"title": @"textformat"};
    NSImage *i = [d[@"sign"] isEqual:@"shot"] ? shot_photo(d[@"name"], 40) : sights[d[@"key"]];
    v.photo.image = i ?: symbol(signs[d[@"sign"]] ?: @"cube", nil);
    v.photo.layer.backgroundColor = i ? nil : [NSColor.labelColor colorWithAlphaComponent:0.075].CGColor;
}
- (Heading *)newHeading {
    Heading *v = [Heading new];
    v.identifier = @"heading";
    v.fold = [NSButton buttonWithTitle:@"" image:symbol(@"chevron.down", nil) target:self action:@selector(fold:)];
    v.fold.bordered = NO;
    v.fold.imagePosition = NSImageTrailing;
    v.fold.imageHugsTitle = YES;
    v.fold.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:9 weight:NSFontWeightSemibold];
    v.fold.contentTintColor = NSColor.secondaryLabelColor;
    v.fold.translatesAutoresizingMaskIntoConstraints = NO;
    [v.fold setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow + 1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    v.about = label(11, NSFontWeightRegular, NSColor.secondaryLabelColor);
    [v addSubview:v.fold];
    [v addSubview:v.about];
    [NSLayoutConstraint activateConstraints:@[
        [v.fold.leadingAnchor constraintEqualToAnchor:v.leadingAnchor constant:EDGE - 2], [v.fold.bottomAnchor constraintEqualToAnchor:v.bottomAnchor constant:-5],
        [v.about.trailingAnchor constraintEqualToAnchor:v.trailingAnchor constant:-EDGE], [v.about.firstBaselineAnchor constraintEqualToAnchor:v.fold.firstBaselineAnchor], [v.about.leadingAnchor constraintGreaterThanOrEqualToAnchor:v.fold.trailingAnchor constant:10]]];
    return v;
}
- (void)head:(NSDictionary *)d in:(Heading *)v {
    v.fold.attributedTitle = [[NSAttributedString alloc] initWithString:[d[@"name"] stringByAppendingString:@" "] attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:13 weight:NSFontWeightBold], NSForegroundColorAttributeName: NSColor.labelColor}];
    v.fold.image = symbol([d[@"unfolded"] boolValue] ? @"chevron.down" : @"chevron.right", nil);
    v.fold.identifier = d[@"name"];
    v.fold.accessibilityLabel = d[@"name"];
    v.fold.accessibilityValue = [d[@"unfolded"] boolValue] ? @"open" : @"closed";
    v.about.stringValue = v.about.toolTip = d[@"about"];
}
- (void)fold:(NSButton *)b {
    for (NSDictionary *d in shown) if (d[@"rows"] && [d[@"name"] isEqual:b.identifier]) unfolded[b.identifier] = @(![d[@"unfolded"] boolValue]);
    refill(NO);
}
- (void)controlTextDidChange:(NSNotification *)_ { refill(YES); }
- (BOOL)control:(NSControl *)c textView:(NSTextView *)_ doCommandBySelector:(SEL)s {
    if (s != @selector(cancelOperation:)) return NO;
    if (c.stringValue.length) {
        c.stringValue = @"";
        refill(YES);
    } else [canvas.window makeFirstResponder:canvas];
    return YES;
}
@end
static Keeper *keeper;

// The rows for what is open, or for what someone looks for.
static NSArray<NSDictionary *> *wanted(void) {
    NSMutableArray *out = [NSMutableArray new];
    NSArray<NSString *> *words = [search.stringValue.lowercaseString componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    words = [words filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]];
    for (NSDictionary *c in chapters) {
        if (!words.count && [c[@"elsewhere"] boolValue]) continue;
        NSArray *some = c[@"rows"];
        BOOL out_ = [unfolded[c[@"name"]] ?: c[@"open"] boolValue];
        if (words.count) {
            NSString *about = [[c[@"name"] stringByAppendingFormat:@" %@ ", c[@"about"]] lowercaseString];
            some = [some filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *d, id _) {
                for (NSString *w in words) if (![d[@"find"] containsString:w] && ![about containsString:w]) return NO;
                return YES;
            }]];
            out_ = YES;
        }
        if (!some.count) continue;
        NSMutableDictionary *head = [c mutableCopy];
        head[@"unfolded"] = @(out_);
        [out addObject:head];
        if (out_) [out addObjectsFromArray:some];
    }
    if (words.count && !out.count) [out addObject:@{@"rows": @[], @"name": [NSString stringWithFormat:@"No setting called “%@”", search.stringValue], @"about": @"", @"unfolded": @YES}];
    return out;
}

static void refill(BOOL top) {
    NSArray *now = wanted(), *was = shown;
    BOOL same = now.count == was.count;
    for (NSUInteger i = 0; same && i < now.count; i++) same = [now[i][@"key"] ?: now[i][@"name"] isEqual:was[i][@"key"] ?: was[i][@"name"]] && [now[i][@"kind"] ?: @"" isEqual:was[i][@"kind"] ?: @""];
    shown = now;
    if (!same) {
        NSPoint at = rows.enclosingScrollView.contentView.bounds.origin;
        [rows reloadData];
        [rows scrollPoint:top ? NSMakePoint(0, -4) : at];
        return;
    }
    // The same rows with other values stay as they are, and so does whatever has the keyboard.
    [rows enumerateAvailableRowViewsUsingBlock:^(NSTableRowView *r, NSInteger i) {
        NSView *v = [r viewAtColumn:0];
        if (i < 0 || i >= (NSInteger)now.count || [now[i] isEqual:was[i]]) return;
        if ([v isKindOfClass:Line.class]) [(Line *)v fill:now[i]];
        else if ([v isKindOfClass:Heading.class]) [keeper head:now[i] in:(Heading *)v];
    }];
    if (top) [rows scrollPoint:NSMakePoint(0, -4)];
}

// {"title", "key": of what it is about, "things": [{"key", "name", "about", "sign", "on"}], "chapters": [{"name", "about",
// "open", "elsewhere", "rows": [{"key", "name", "kind", "value", "unit", "help", "set", "needed", "moves", "find"}]}]}
void kiln_window_details(const uint8_t *json, size_t n) {
    @autoreleasepool {
        NSDictionary *d = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:json length:n] options:0 error:NULL];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!right || !d) return;
            BOOL other = ![subject isEqual:d[@"key"]];
            NSArray *was = listed;
            subject = d[@"key"];
            held_keys = d[@"held"];
            chapters = d[@"chapters"];
            listed = d[@"things"];
            quiet = YES;
            if (![listed isEqual:was]) {
                [things reloadData];
                for (NSUInteger i = 0; i < listed.count; i++) if ([listed[i][@"on"] boolValue]) {
                    [things selectRowIndexes:[NSIndexSet indexSetWithIndex:i] byExtendingSelection:NO];
                    if (other) [things scrollRowToVisible:i];
                }
            }
            quiet = NO;
            refill(other);
        });
    }
}

void renew_things(void) {
    if (!open_) return;
    [things enumerateAvailableRowViewsUsingBlock:^(NSTableRowView *r, NSInteger i) {
        if (i >= 0 && i < (NSInteger)listed.count) [keeper put:listed[i] in:(Thing *)[r viewAtColumn:0]];
    }];
}

// Where each thing is in the picture, in the order of the list.
void kiln_window_sights(const float *places, size_t n) {
    @autoreleasepool {
        NSData *d = [NSData dataWithBytes:places length:n * 4];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!open_) return;
            const float *p = d.bytes;
            [sights removeAllObjects];
            for (size_t i = 0; i < n / 4 && i < listed.count; i++) if (p[i * 4 + 2] > 0) {
                NSImage *one = part_of_picture(NSMakeRect(p[i * 4], p[i * 4 + 1], p[i * 4 + 2], p[i * 4 + 3]), 40);
                if (one) sights[listed[i][@"key"]] = one;
            }
            renew_things();
        });
    }
}

// ---- Opening it.

// Where there is little room, the picture needs it more than the list does.
void fit_details(void) {
    if (!right) return;
    present(left, open_ && over.bounds.size.width >= 760);
    make_room();
}

void toggle_details(void) {
    open_ = !open_;
    if (open_ && talk_open()) toggle_talk();
    present(right, open_);
    hide_tools(open_);
    if (open_) hide_shelf();
    fit_details();
    happened(DETAILS, open_, 0, 0, 0);
    [canvas.window makeFirstResponder:canvas];
}

void find_setting(void) {
    if (!open_) toggle_details();
    [canvas.window makeFirstResponder:search];
}

static NSScrollView *table(NSTableView *t, CGFloat wide) {
    NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier:@"all"];
    c.width = wide;
    [t addTableColumn:c];
    t.headerView = nil;
    t.style = NSTableViewStylePlain;
    t.backgroundColor = NSColor.clearColor;
    t.intercellSpacing = NSZeroSize;
    t.dataSource = keeper;
    t.delegate = keeper;
    t.focusRingType = NSFocusRingTypeNone;
    t.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
    NSScrollView *s = [NSScrollView new];
    s.documentView = t;
    s.drawsBackground = NO;
    s.hasVerticalScroller = YES;
    s.scrollerStyle = NSScrollerStyleOverlay;
    s.automaticallyAdjustsContentInsets = NO;
    s.translatesAutoresizingMaskIntoConstraints = NO;
    [s.widthAnchor constraintEqualToConstant:wide].active = YES;
    return s;
}

void build_details(NSView *on, NSView *picture) {
    over = on;
    canvas = picture;
    keeper = [Keeper new];
    unfolded = [NSMutableDictionary new];
    sights = [NSMutableDictionary new];
    things = [NSTableView new];
    things.accessibilityLabel = @"In the scene";
    things.target = keeper;
    things.doubleAction = @selector(visit:);
    rows = [Rows new];
    rows.accessibilityLabel = @"Settings";
    rows.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;

    NSScrollView *list = table(things, SIDE), *all = table(rows, WIDE);
    list.contentInsets = NSEdgeInsetsMake(8, 0, 8, 0);
    all.contentInsets = NSEdgeInsetsMake(0, 0, 12, 0);
    search = [NSSearchField new];
    search.placeholderString = @"Find any setting";
    search.accessibilityLabel = @"Find any setting";
    search.controlSize = NSControlSizeLarge;
    search.delegate = keeper;
    search.translatesAutoresizingMaskIntoConstraints = NO;
    NSView *in = [NSView new];
    in.translatesAutoresizingMaskIntoConstraints = NO;
    [in addSubview:search];
    [in addSubview:all];
    [NSLayoutConstraint activateConstraints:@[
        [search.topAnchor constraintEqualToAnchor:in.topAnchor constant:12], [search.leadingAnchor constraintEqualToAnchor:in.leadingAnchor constant:12], [search.trailingAnchor constraintEqualToAnchor:in.trailingAnchor constant:-12],
        [all.topAnchor constraintEqualToAnchor:search.bottomAnchor constant:4], [all.leadingAnchor constraintEqualToAnchor:in.leadingAnchor], [all.trailingAnchor constraintEqualToAnchor:in.trailingAnchor], [all.bottomAnchor constraintEqualToAnchor:in.bottomAnchor]]];
    left = glass(solid(list), 24);
    right = glass(solid(in), 24);
    for (NSView *v in @[left, right]) {
        v.hidden = YES;
        v.alphaValue = 0;
        [on addSubview:v];
        [NSLayoutConstraint activateConstraints:@[[v.topAnchor constraintEqualToAnchor:on.topAnchor constant:10], [v.bottomAnchor constraintEqualToAnchor:on.bottomAnchor constant:-10]]];
    }
    [NSLayoutConstraint activateConstraints:@[[left.leadingAnchor constraintEqualToAnchor:on.leadingAnchor constant:10], [right.trailingAnchor constraintEqualToAnchor:on.trailingAnchor constant:-10]]];
}
