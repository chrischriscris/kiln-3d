// The conversation with the agent, beside the picture. What either of them says is worked out in Blood.
#include "window.h"

static NSView *over, *canvas, *panel;
static NSPopUpButton *who, *think;
static NSDictionary *thoughts;
static NSTextField *doing, *about;
static NSView *about_pill, *doing_row;
static NSButton *ask, *circle, *compare;
static NSImageView *about_sign;
static BOOL circled;
static NSProgressIndicator *wheel;
static NSString *name = @"Agent";
static BOOL busy, open_;
static const CGFloat WIDE = 320;

BOOL talk_open(void) { return open_; }
BOOL talk_busy(void) { return busy; }
NSString *talk_name(void) { return name; }
CGFloat talk_room(void) { return open_ ? WIDE + 10 : 0; }

// ---- The panel.

@interface Speaker : NSObject
@end
@implementation Speaker
- (void)send:(id)_ {
    if (message_ready()) send_message();
    else if (busy) happened(STOP, 0, 0, 0, 0);
}
- (void)choose:(NSPopUpButton *)p { happened_to(WHO, (uint32_t)p.indexOfSelectedItem, 0, 0, 0, 0); }
- (void)think:(NSMenuItem *)i { [self pick:i for:MODEL]; }
- (void)effort:(NSMenuItem *)i { [self pick:i for:EFFORT]; }
// Shows it at once. A picture in the making can take a moment before anybody hears of it.
- (void)pick:(NSMenuItem *)i for:(uint32_t)kind {
    NSString *model = nil, *effort = nil;
    for (NSDictionary *x in thoughts[@"models"]) if ([x[@"on"] boolValue]) model = x[@"name"];
    for (NSDictionary *x in thoughts[@"efforts"]) if ([x[@"on"] boolValue]) effort = x[@"name"];
    if (kind == MODEL) model = i.title;
    else effort = i.title;
    [think itemAtIndex:0].title = effort ? [NSString stringWithFormat:@"%@, %@", model, effort] : model;
    [think synchronizeTitleAndSelectedItem];
    said(kind, i.representedObject, 0, 0, 0);
}
- (void)circle:(id)_ { happened(CIRCLE, 0, 0, 0, 0); }
- (void)compare:(id)_ { toggle_compare(); }
- (void)fresh:(id)_ { happened(FRESH, 0, 0, 0, 0); }
- (void)refresh {
    BOOL stop = busy && !message_ready();
    ask.image = symbol(stop ? @"stop.fill" : @"arrow.up", stop ? @"Stop" : @"Send");
    ask.toolTip = ask.accessibilityLabel = stop ? @"Stop" : @"Send";
    ask.enabled = stop || message_ready();
}
@end
static Speaker *speaker;

static void header(NSMenu *m, NSString *s) {
    if (@available(macOS 14.0, *)) [m addItem:[NSMenuItem sectionHeaderWithTitle:s]];
    else [m addItemWithTitle:s action:nil keyEquivalent:@""].enabled = NO;
}

// Which model it thinks with, and how hard: {"title", "models": [{"id", "name", "about", "older", "on"}], "efforts": [...]}
static void show_think(NSDictionary *d) {
    if ([d isEqual:thoughts]) return;
    thoughts = d;
    think.hidden = ![d[@"title"] length];
    NSMenu *m = [NSMenu new], *old = [NSMenu new];
    // Or the button itself would look as if one can't use it.
    m.autoenablesItems = NO;
    // What the button itself says.
    [m addItemWithTitle:d[@"title"] action:nil keyEquivalent:@""];
    header(m, @"Model");
    for (NSDictionary *x in d[@"models"]) {
        BOOL aside = [x[@"older"] boolValue] && ![x[@"on"] boolValue];
        NSMenuItem *i = [aside ? old : m addItemWithTitle:x[@"name"] action:@selector(think:) keyEquivalent:@""];
        i.target = speaker;
        i.representedObject = x[@"id"];
        i.state = [x[@"on"] boolValue];
        if (@available(macOS 14.4, *)) i.subtitle = x[@"about"];
    }
    if (old.numberOfItems) [m addItemWithTitle:@"Older Models" action:nil keyEquivalent:@""].submenu = old;
    if ([d[@"efforts"] count]) header(m, @"Thinking Effort");
    for (NSDictionary *x in d[@"efforts"]) {
        NSMenuItem *i = [m addItemWithTitle:x[@"name"] action:@selector(effort:) keyEquivalent:@""];
        i.target = speaker;
        i.representedObject = x[@"id"];
        i.state = [x[@"on"] boolValue];
    }
    think.menu = m;
    think.toolTip = @"Model and thinking effort";
}

// {"who": which of the "agents", "busy", "doing", "about": what is touched, "live": {"who", "text"}, "think": see above,
// "rows": [{"who", "text", "more", "pictures"}]}
void kiln_window_talk(const uint8_t *json, size_t n) {
    @autoreleasepool {
        NSDictionary *d = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:json length:n] options:0 error:NULL];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!panel) return;
            if (who.numberOfItems != (NSInteger)[d[@"agents"] count]) {
                [who removeAllItems];
                [who addItemsWithTitles:d[@"agents"]];
            }
            [who selectItemAtIndex:[d[@"who"] integerValue]];
            name = who.titleOfSelectedItem;
            show_think(d[@"think"]);
            busy = [d[@"busy"] boolValue];
            who.enabled = !busy;
            message_to(name);
            doing.stringValue = d[@"doing"];
            doing_row.hidden = !busy;
            if (busy) [wheel startAnimation:nil];
            else [wheel stopAnimation:nil];
            about.stringValue = d[@"about"];
            about_pill.hidden = ![d[@"about"] length];
            // What to say about it comes next.
            if ([d[@"circled"] boolValue] && !circled && talk_open()) start_message();
            circled = [d[@"circled"] boolValue];
            about_sign.image = symbol(circled ? @"lasso" : @"scope", nil);
            light_circle(writing() && !circled && circle.state);
            compare.hidden = ![d[@"compare"] boolValue];
            [speaker refresh];
            chat_shows(d[@"rows"], d[@"live"][@"who"], d[@"live"][@"text"]);
        });
    }
}

// More of what it is thinking or saying.
void kiln_window_live(const uint8_t *who, size_t n, const uint8_t *text, size_t m) {
    @autoreleasepool {
        NSString *w = text_of(who, n), *t = text_of(text, m);
        dispatch_async(dispatch_get_main_queue(), ^{ if (panel) chat_live(w, t); });
    }
}

void light_circle(BOOL yes) {
    circle.state = yes;
    circle.contentTintColor = yes || circled ? NSColor.controlAccentColor : NSColor.secondaryLabelColor;
    circle.toolTip = circled ? @"Take the circle away" : @"Circle something in the picture";
}

void toggle_talk(void) {
    open_ = !open_;
    present(panel, open_);
    if (open_ && details_open()) toggle_details();
    make_room();
    if (open_) {
        [panel layoutSubtreeIfNeeded];
        chat_to_the_end();
        start_message();
    } else [canvas.window makeFirstResponder:canvas];
}

static NSButton *plain(NSString *sign, NSString *says, SEL what) {
    NSButton *b = [NSButton buttonWithImage:symbol(sign, says) target:speaker action:what];
    b.bordered = NO;
    b.contentTintColor = NSColor.secondaryLabelColor;
    b.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:14 weight:NSFontWeightMedium];
    b.toolTip = b.accessibilityLabel = says;
    return b;
}

void build_talk(NSView *on, NSView *picture) {
    over = on;
    canvas = picture;
    speaker = [Speaker new];

    who = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    who.bordered = NO;
    who.font = [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold];
    who.target = speaker;
    who.action = @selector(choose:);
    who.accessibilityLabel = @"Who to ask";
    think = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
    think.bordered = NO;
    think.font = [NSFont systemFontOfSize:12];
    think.accessibilityLabel = @"Model and Thinking Effort";
    think.hidden = YES;
    [think.cell setLineBreakMode:NSLineBreakByTruncatingTail];
    [think setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSView *gap = [NSView new];
    [gap setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView *head = row(@[who, think, gap, plain(@"square.and.pencil", @"New conversation", @selector(fresh:))], 6, NSEdgeInsetsMake(0, 8, 0, 14));
    [head.heightAnchor constraintEqualToConstant:44].active = YES;

    NSScrollView *scroll = build_chat(picture, WIDE);

    wheel = [NSProgressIndicator new];
    wheel.style = NSProgressIndicatorStyleSpinning;
    wheel.controlSize = NSControlSizeSmall;
    wheel.displayedWhenStopped = NO;
    doing = [NSTextField labelWithString:@""];
    doing.font = [NSFont systemFontOfSize:12];
    doing.textColor = NSColor.secondaryLabelColor;
    doing_row = row(@[wheel, doing], 7, NSEdgeInsetsMake(0, 16, 0, 16));
    doing_row.hidden = YES;

    about = [NSTextField labelWithString:@""];
    about.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    about.accessibilityLabel = @"What it is about";
    NSImageView *sign = about_sign = [NSImageView imageViewWithImage:symbol(@"scope", nil)];
    sign.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:10 weight:NSFontWeightSemibold];
    about_pill = row(@[sign, about], 5, NSEdgeInsetsMake(0, 2, 0, 2));

    NSView *field = build_message(picture, ^{ [speaker refresh]; }), *chips = build_chips();
    ask = [NSButton buttonWithImage:symbol(@"arrow.up", @"Send") target:speaker action:@selector(send:)];
    ask.bezelStyle = NSBezelStyleCircular;
    ask.bezelColor = NSColor.controlAccentColor;
    [ask.widthAnchor constraintEqualToConstant:28].active = YES;
    circle = plain(@"lasso", @"Circle something in the picture", @selector(circle:));
    [circle setButtonType:NSButtonTypeMomentaryChange];
    circle.accessibilityLabel = @"Circle Something";
    NSStackView *entry = row(@[circle, field, ask], 6, NSEdgeInsetsZero);
    entry.alignment = NSLayoutAttributeBottom;
    [circle.bottomAnchor constraintEqualToAnchor:entry.bottomAnchor constant:-5].active = YES;
    [field.bottomAnchor constraintEqualToAnchor:entry.bottomAnchor constant:-4].active = YES;
    NSStackView *box = row(@[about_pill, chips, entry], 6, NSEdgeInsetsMake(7, 12, 6, 6));
    box.orientation = NSUserInterfaceLayoutOrientationVertical;
    box.alignment = NSLayoutAttributeLeading;
    [entry.widthAnchor constraintEqualToAnchor:box.widthAnchor constant:-18].active = YES;
    NSBox *edge = [NSBox new];
    edge.boxType = NSBoxCustom;
    edge.cornerRadius = 18;
    edge.borderWidth = 0;
    edge.fillColor = [NSColor.labelColor colorWithAlphaComponent:0.09];
    edge.contentViewMargins = NSZeroSize;
    edge.contentView = box;
    edge.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[[box.leadingAnchor constraintEqualToAnchor:edge.leadingAnchor], [box.trailingAnchor constraintEqualToAnchor:edge.trailingAnchor], [box.topAnchor constraintEqualToAnchor:edge.topAnchor], [box.bottomAnchor constraintEqualToAnchor:edge.bottomAnchor]]];

    compare = [NSButton buttonWithTitle:@"Before and After" image:symbol(@"square.split.2x1", nil) target:speaker action:@selector(compare:)];
    compare.accessibilityLabel = @"Before and After";
    compare.imagePosition = NSImageLeading;
    compare.hidden = YES;
    if (@available(macOS 26.0, *)) compare.borderShape = NSControlBorderShapeCapsule;
    NSStackView *all = row(@[head, scroll, doing_row, compare, edge], 8, NSEdgeInsetsMake(2, 0, 10, 0));
    all.orientation = NSUserInterfaceLayoutOrientationVertical;
    all.alignment = NSLayoutAttributeLeading;
    [NSLayoutConstraint activateConstraints:@[
        [head.widthAnchor constraintEqualToConstant:WIDE], [scroll.widthAnchor constraintEqualToConstant:WIDE], [edge.widthAnchor constraintEqualToConstant:WIDE - 20],
        [edge.leadingAnchor constraintEqualToAnchor:all.leadingAnchor constant:10], [compare.leadingAnchor constraintEqualToAnchor:all.leadingAnchor constant:14]]];
    panel = glass(solid(catching(all)), 24);
    panel.hidden = YES;
    panel.alphaValue = 0;
    [on addSubview:panel];
    [NSLayoutConstraint activateConstraints:@[
        [panel.trailingAnchor constraintEqualToAnchor:on.trailingAnchor constant:-10], [panel.widthAnchor constraintEqualToConstant:WIDE],
        [panel.topAnchor constraintEqualToAnchor:on.topAnchor constant:10], [panel.bottomAnchor constraintEqualToAnchor:on.bottomAnchor constant:-10]]];
}
