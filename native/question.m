// What the agent asks, at the spot in the picture that it is about: a mark for each question, and one card for the one
// that is open. What the answers do is decided in Blood.
#include "window.h"

static NSView *over, *canvas, *card;
static NSArray<NSDictionary *> *all;
static NSMutableDictionary<NSNumber *, NSButton *> *spots;
static NSData *places;
static NSNumber *open_;
static NSString *who = @"Agent";
static NSLayoutConstraint *card_x, *card_y;
static NSTextField *own;
static const CGFloat WIDE = 288, ROOM = 16, SIZE_OF_SPOT = 32;

// As `held` has them.
enum { PEEK, UNPEEK, PICK, OWN_WORDS, YOU_DECIDE, UNFOLDED };
static void tell(int what, float which, NSString *words) { told((Deed){ASK, what, which, 0, 0, 0}, [NSString stringWithFormat:@"%@\n%@", open_, words]); }

static void arrange(void);
static void show_card(NSNumber *which);

// An answer. As long as the pointer is on it, the picture shows what it would do.
@interface Reply : NSButton
@property (nonatomic) BOOL shows;
@end
@implementation Reply
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *a in self.trackingAreas.copy) if (a.owner == self) [self removeTrackingArea:a];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect owner:self userInfo:nil]];
}
- (void)mouseEntered:(NSEvent *)_ { if (self.shows && open_) tell(PEEK, self.tag, @""); }
- (void)mouseExited:(NSEvent *)_ { if (self.shows && open_) tell(UNPEEK, 0, @""); }
// So does the keyboard.
- (BOOL)becomeFirstResponder {
    if (self.shows && open_) tell(PEEK, self.tag, @"");
    return [super becomeFirstResponder];
}
- (BOOL)resignFirstResponder {
    if (self.shows && open_) tell(UNPEEK, 0, @"");
    return [super resignFirstResponder];
}
@end

@interface Asker : NSObject <NSTextFieldDelegate>
@end
@implementation Asker
- (void)spot:(NSButton *)b { show_card([open_ isEqual:@(b.tag)] ? nil : @(b.tag)); }
- (void)pick:(NSButton *)b { tell(PICK, b.tag, @""); }
- (void)decide:(id)_ { tell(YOU_DECIDE, 0, @""); }
- (void)send:(id)_ {
    NSString *t = [own.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (t.length) tell(OWN_WORDS, 0, t);
}
- (BOOL)control:(NSControl *)_ textView:(NSTextView *)v doCommandBySelector:(SEL)s {
    if (s == @selector(cancelOperation:)) fold_question();
    else if (s == @selector(insertNewline:)) [self send:nil];
    else return NO;
    return YES;
}
@end
static Asker *asker;

BOOL fold_question(void) {
    if (!open_) return NO;
    show_card(nil);
    return YES;
}

static NSDictionary *question(NSNumber *id_) {
    for (NSDictionary *q in all) if ([q[@"id"] isEqual:id_]) return q;
    return nil;
}

static NSView *contents(NSDictionary *q) {
    NSMutableArray<NSView *> *rows = [NSMutableArray new];
    CGFloat in = WIDE - 2 * ROOM;
    NSTextField *from = [NSTextField labelWithString:[q[@"about"] length] ? [NSString stringWithFormat:@"%@, about %@", who, q[@"about"]] : who];
    from.font = [NSFont systemFontOfSize:12];
    from.textColor = NSColor.secondaryLabelColor;
    from.lineBreakMode = NSLineBreakByTruncatingTail;
    [from.widthAnchor constraintLessThanOrEqualToConstant:in].active = YES;
    [rows addObject:from];
    NSTextField *text = [NSTextField wrappingLabelWithString:q[@"text"]];
    text.font = [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold];
    text.selectable = NO;
    text.preferredMaxLayoutWidth = in;
    [text.widthAnchor constraintEqualToConstant:in].active = YES;
    [rows addObject:text];
    int k = 0;
    for (NSDictionary *a in q[@"answers"]) {
        Reply *b = [Reply buttonWithTitle:a[@"name"] target:asker action:@selector(pick:)];
        b.tag = k++;
        b.shows = [a[@"shows"] boolValue];
        b.controlSize = NSControlSizeLarge;
        b.lineBreakMode = NSLineBreakByTruncatingTail;
        b.accessibilityLabel = b.toolTip = a[@"name"];
        if (@available(macOS 26.0, *)) b.borderShape = NSControlBorderShapeCapsule;
        [b.widthAnchor constraintEqualToConstant:in].active = YES;
        [rows addObject:b];
    }
    own = [NSTextField textFieldWithString:@""];
    own.placeholderString = k ? @"Something else" : @"Answer";
    own.font = [NSFont systemFontOfSize:13];
    own.delegate = asker;
    own.accessibilityLabel = @"Answer";
    [own setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSButton *decide = [NSButton buttonWithTitle:@"You Decide" target:asker action:@selector(decide:)];
    decide.accessibilityLabel = @"You Decide";
    decide.controlSize = own.controlSize = NSControlSizeLarge;
    if (@available(macOS 26.0, *)) decide.borderShape = NSControlBorderShapeCapsule;
    decide.toolTip = [@"Leave it to " stringByAppendingString:who];
    NSStackView *last = row(@[own, decide], 8, NSEdgeInsetsZero);
    [last.widthAnchor constraintEqualToConstant:in].active = YES;
    [rows addObject:last];
    NSStackView *s = row(rows, 8, NSEdgeInsetsMake(ROOM - 2, ROOM, ROOM, ROOM));
    s.orientation = NSUserInterfaceLayoutOrientationVertical;
    s.alignment = NSLayoutAttributeLeading;
    [s setCustomSpacing:3 afterView:from];
    [s setCustomSpacing:12 afterView:text];
    [s setHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationVertical];
    return s;
}

static void show_card(NSNumber *which) {
    if (open_ && !which && question(open_)) tell(UNPEEK, 0, @"");
    NSDictionary *q = which ? question(which) : nil;
    open_ = q ? which : nil;
    if (card) {
        NSView *old = card;
        card = nil;
        if ([canvas.window.firstResponder isKindOfClass:NSView.class] && [(NSView *)canvas.window.firstResponder isDescendantOf:old]) [canvas.window makeFirstResponder:canvas];
        present(old, NO);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 3), dispatch_get_main_queue(), ^{ [old removeFromSuperview]; });
    }
    if (q) {
        tell(UNFOLDED, 0, @"");
        card = glass(solid(contents(q)), 24);
        card.hidden = YES;
        card.alphaValue = 0;
        [over addSubview:card];
        card_x = [card.leadingAnchor constraintEqualToAnchor:over.leadingAnchor];
        card_y = [card.topAnchor constraintEqualToAnchor:over.topAnchor];
        [NSLayoutConstraint activateConstraints:@[card_x, card_y, [card.widthAnchor constraintEqualToConstant:WIDE]]];
        [card layoutSubtreeIfNeeded];
        present(card, YES);
    }
    arrange();
}

// Puts the marks where they belong, or at the edge if that is out of sight, and the card beside its own.
static void arrange(void) {
    const float *p = places.bytes;
    NSSize s = over.bounds.size;
    CGFloat edge = 14, left = fmax(edge, tools_room() + details_left() + 8), right = s.width - talk_room() - details_right() - edge;
    for (NSUInteger i = 0; i < all.count; i++) {
        NSButton *b = spots[all[i][@"id"]];
        BOOL known = places.length >= (i + 1) * 8;
        b.hidden = !known;
        if (!known) continue;
        CGFloat x = fmin(fmax(p[i * 2] * s.width - SIZE_OF_SPOT / 2, left), right - SIZE_OF_SPOT), y = fmin(fmax(p[i * 2 + 1] * s.height - SIZE_OF_SPOT - 8, 14), s.height - edge - SIZE_OF_SPOT);
        // Two about the same thing stand side by side.
        for (NSUInteger k = 0; k < i; k++) {
            NSRect o = spots[all[k][@"id"]].frame;
            if (fabs(o.origin.x - x) < SIZE_OF_SPOT && fabs(s.height - NSMaxY(o) - y) < SIZE_OF_SPOT) x = NSMaxX(o) + 4;
        }
        b.frame = NSMakeRect(round(x), round(s.height - y - SIZE_OF_SPOT), SIZE_OF_SPOT, SIZE_OF_SPOT);
        if (![open_ isEqual:all[i][@"id"]] || !card) continue;
        CGFloat tall = card.fittingSize.height, beside = x + SIZE_OF_SPOT + 12;
        if (beside + WIDE > right) beside = x - 12 - WIDE;
        card_x.constant = round(fmin(fmax(beside, left), right - WIDE));
        card_y.constant = round(fmin(fmax(y - 14, 14), s.height - edge - tall));
    }
}
void place_questions(void) { if (over) arrange(); }

// Whether they are in the middle of writing something. An empty box is where the last thing was sent from.
static BOOL mid_word(void) { return typing() && ((NSText *)canvas.window.firstResponder).editable && ((NSText *)canvas.window.firstResponder).string.length; }

// {"who": the agent, "new": the one that was asked just now, "questions": [{"id", "text", "about", "answers": [{"name", "shows"}]}]}
void kiln_window_asks(const uint8_t *json, size_t n) {
    @autoreleasepool {
        NSDictionary *d = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:json length:n] options:0 error:NULL];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!over || !d) return;
            NSDictionary *was = open_ ? question(open_) : nil;
            all = d[@"questions"];
            who = d[@"who"];
            places = nil;
            [spots.allValues makeObjectsPerformSelector:@selector(removeFromSuperview)];
            [spots removeAllObjects];
            for (NSDictionary *q in all) {
                NSButton *b = [NSButton buttonWithImage:symbol(@"questionmark", q[@"text"]) target:asker action:@selector(spot:)];
                b.tag = [q[@"id"] integerValue];
                b.bordered = NO;
                b.wantsLayer = YES;
                b.layer.cornerRadius = SIZE_OF_SPOT / 2;
                b.layer.backgroundColor = NSColor.controlAccentColor.CGColor;
                b.layer.borderColor = NSColor.whiteColor.CGColor;
                b.layer.borderWidth = 2;
                b.contentTintColor = NSColor.whiteColor;
                b.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:15 weight:NSFontWeightBold];
                b.toolTip = b.accessibilityLabel = q[@"text"];
                b.shadow = [NSShadow new];
                b.layer.shadowOpacity = 0.35;
                b.layer.shadowRadius = 4;
                b.layer.shadowOffset = NSMakeSize(0, -1);
                b.hidden = YES;
                [over addSubview:b positioned:NSWindowBelow relativeTo:card_view()];
                spots[q[@"id"]] = b;
            }
            // The open one is gone, or a new one came while nobody is in the middle of something.
            if (open_ && ![was isEqual:question(open_)]) show_card(nil);
            if ([d[@"new"] integerValue] && !open_ && !card_out() && !mid_word() && !NSEvent.pressedMouseButtons) show_card(d[@"new"]);
            else arrange();
        });
    }
}

// Two numbers for each of them.
void kiln_window_ask_spots(const float *p, size_t n) {
    @autoreleasepool {
        NSData *d = [NSData dataWithBytes:p length:n * 4];
        dispatch_async(dispatch_get_main_queue(), ^{
            places = d;
            if (over) arrange();
        });
    }
}

void build_questions(NSView *on, NSView *picture) {
    over = on;
    canvas = picture;
    asker = [Asker new];
    spots = [NSMutableDictionary new];
}
