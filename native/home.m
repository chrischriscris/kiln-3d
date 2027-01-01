// What the app has around the picture: the things one can put in, and the scenes one can go to. As everywhere in the
// window, this only shows them and says what was picked.
#include "window.h"
#include "pieces.h"
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static NSView *over, *canvas, *tools, *shelf, *wall;
static NSStackView *few, *low;
static void fit_cast(void);

// ---- Putting things in.

// A small picture of it, and its name. A press puts the thing where there is room. A drag takes it along into the picture.
@interface Tool : NSButton
@property (nonatomic) BOOL drags, lit, under;
@end
static Tool *pencil;
@implementation Tool
- (NSSize)intrinsicContentSize { return NSMakeSize(62, 64); }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *a in self.trackingAreas.copy) if (a.owner == self) [self removeTrackingArea:a];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect owner:self userInfo:nil]];
}
- (void)mouseEntered:(NSEvent *)_ { self.under = YES; self.needsDisplay = YES; }
- (void)mouseExited:(NSEvent *)_ { self.under = NO; self.needsDisplay = YES; }
- (void)drawRect:(NSRect)_ {
    NSRect b = self.bounds;
    if (self.lit || self.under || self.highlighted) {
        [[NSColor.labelColor colorWithAlphaComponent:self.lit ? 0.22 : self.highlighted ? 0.18 : 0.09] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:b xRadius:12 yRadius:12] fill];
    }
    NSDictionary *how = @{NSFontAttributeName: [NSFont systemFontOfSize:11 weight:self.lit ? NSFontWeightSemibold : NSFontWeightRegular], NSForegroundColorAttributeName: self.lit || self.under ? NSColor.labelColor : [NSColor.labelColor colorWithAlphaComponent:0.75]};
    NSSize t = [self.title sizeWithAttributes:how];
    // It comes a little closer under the pointer.
    CGFloat side = self.under && !self.highlighted ? 47 : 43;
    [self.image drawInRect:NSMakeRect(NSMidX(b) - side / 2, 25 - side / 2, side, side) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:@{NSImageHintInterpolation: @(NSImageInterpolationHigh)}];
    [self.title drawAtPoint:NSMakePoint(NSMidX(b) - t.width / 2, NSMaxY(b) - t.height - 4) withAttributes:how];
}
- (NSRect)focusRingMaskBounds { return self.bounds; }
- (void)drawFocusRingMask { [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:12 yRadius:12] fill]; }
- (void)mouseDown:(NSEvent *)first {
    if (!self.drags) return [super mouseDown:first];
    NSPoint from = first.locationInWindow, last = from;
    BOOL out = NO;
    [self highlight:YES];
    for (;;) {
        NSEvent *e = [self.window nextEventMatchingMask:NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp];
        NSPoint w = e.locationInWindow, p = [canvas convertPoint:w fromView:nil];
        NSSize s = canvas.bounds.size;
        BOOL inside = NSPointInRect(p, canvas.bounds) && !NSPointInRect([tools.superview convertPoint:w fromView:nil], tools.frame);
        if (e.type == NSEventTypeLeftMouseUp) {
            [self highlight:NO];
            if (out) happened(RELEASE, p.x / s.width, p.y / s.height, 0, 0);
            else if (hypot(w.x - from.x, w.y - from.y) < 5) [self sendAction:self.action to:self.target];
            return;
        }
        if (!out && inside && hypot(w.x - from.x, w.y - from.y) >= 5) {
            out = YES;
            [self highlight:NO];
            happened_to(PUT, (uint32_t)self.tag, p.x / s.width, p.y / s.height, 0, 1);
        } else if (out) happened_to(DRAG, !!(e.modifierFlags & NSEventModifierFlagShift), p.x / s.width, p.y / s.height, (w.x - last.x) / s.height, (last.y - w.y) / s.height);
        last = w;
    }
}
@end

// ---- A scene, as its picture.

@interface Tile : NSButton
@property (nonatomic) NSImage *photo;
@property (nonatomic, copy) NSString *path;
@property (nonatomic) NSImageView *sign;
@property (nonatomic) BOOL here, under, film;
@end
@implementation Tile
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)isFlipped { return YES; }
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *a in self.trackingAreas.copy) [self removeTrackingArea:a];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect owner:self userInfo:nil]];
}
- (void)mouseEntered:(NSEvent *)_ { self.under = YES; self.needsDisplay = YES; }
- (void)mouseExited:(NSEvent *)_ { self.under = NO; self.needsDisplay = YES; }
- (void)drawRect:(NSRect)_ {
    NSRect b = self.bounds;
    CGFloat round = b.size.height > 100 ? 18 : 13;
    [NSGraphicsContext saveGraphicsState];
    [[NSBezierPath bezierPathWithRoundedRect:b xRadius:round yRadius:round] addClip];
    if (self.photo) {
        NSSize s = self.photo.size;
        CGFloat k = fmin(s.width / b.size.width, s.height / b.size.height);
        NSRect from = NSMakeRect((s.width - b.size.width * k) / 2, (s.height - b.size.height * k) / 2, b.size.width * k, b.size.height * k);
        [self.photo drawInRect:b fromRect:from operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:@{NSImageHintInterpolation: @(NSImageInterpolationHigh)}];
    } else {
        [[NSColor.labelColor colorWithAlphaComponent:0.09] setFill];
        NSRectFill(b);
    }
    if (self.highlighted || self.under) [[NSColor colorWithWhite:self.highlighted ? 0 : 1 alpha:0.16] setFill], NSRectFillUsingOperation(b, NSCompositingOperationSourceOver);
    [NSGraphicsContext restoreGraphicsState];
    if (self.film && self.path) {
        NSRect r = NSMakeRect(NSMaxX(b) - 29, NSMaxY(b) - 26, 22, 19);
        [[NSColor colorWithWhite:0 alpha:0.5] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:r xRadius:6 yRadius:6] fill];
        NSImage *i = [symbol(@"film", nil) imageWithSymbolConfiguration:[[NSImageSymbolConfiguration configurationWithPointSize:11 weight:NSFontWeightSemibold] configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[NSColor.whiteColor]]]];
        [i drawInRect:NSMakeRect(NSMidX(r) - i.size.width / 2, NSMidY(r) - i.size.height / 2, i.size.width, i.size.height) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
    }
    if (self.here) {
        NSBezierPath *r = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(b, 1.5, 1.5) xRadius:round - 1.5 yRadius:round - 1.5];
        r.lineWidth = 3;
        [NSColor.controlAccentColor setStroke];
        [r stroke];
    }
}
- (NSRect)focusRingMaskBounds { return self.bounds; }
- (void)drawFocusRingMask { [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:13 yRadius:13] fill]; }
@end

// ---- All of them.

@interface Flow : NSView
@end
@implementation Flow
- (BOOL)isFlipped { return YES; }
// Tiles and headings in reading order. A heading, and what has a name below it, say so by their tag.
- (void)arrange {
    CGFloat wide = self.enclosingScrollView.contentSize.width, gap = 22, edge = 34;
    int n = MAX(2, (int)((wide - 2 * edge + gap) / (232 + gap)));
    CGFloat w = floor((wide - 2 * edge + gap) / n - gap), h = round(w * 0.625), x = edge, y = 0;
    int k = 0;
    for (NSView *v in self.subviews) {
        if ([v isKindOfClass:Tile.class]) {
            if (k == n) k = 0, y += h + 44;
            v.frame = NSMakeRect(edge + k++ * (w + gap), y, w, h);
            x = NSMinX(v.frame);
        } else if (v.tag == 1) v.frame = NSMakeRect(x + 2, y + h + 7, w - 4, 18);
        else {
            if (k) k = 0, y += h + 44;
            v.frame = NSMakeRect(edge, y + 6, wide - 2 * edge, 26);
            y += 46;
        }
    }
    self.frame = NSMakeRect(0, 0, wide, y + (k ? h + 44 : 0) + 30);
}
- (void)resizeWithOldSuperviewSize:(NSSize)_ { [self arrange]; }
@end

@interface Wall : NSVisualEffectView
@end
@implementation Wall
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)scrollWheel:(NSEvent *)_ {}
- (void)mouseDown:(NSEvent *)_ { leave_wall(); }
- (void)keyDown:(NSEvent *)e {
    if ([e.charactersIgnoringModifiers isEqual:@"\e"]) leave_wall();
    else [super keyDown:e];
}
@end

void leave_wall(void) {
    if (!wall) return;
    NSView *old = wall;
    wall = nil;
    present(old, NO);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 3), dispatch_get_main_queue(), ^{ [old removeFromSuperview]; });
    [canvas.window makeFirstResponder:canvas];
}

@interface Clerk : NSObject
@end
@implementation Clerk
- (void)put:(NSButton *)b { happened_to(PUT, (uint32_t)b.tag, 0.5, 0.55, 0, 0); }
- (void)pick:(Tile *)t {
    leave_wall();
    if (t.path) said(OPEN, t.path, 0.5, 0.55, 0);
    else happened_to(NEW, t.film ? 2 : 0, 0, 0, 0, 0);
}
- (void)cast:(Tile *)t { said_of(SHOT, ADD_SHOT, t.path); }
- (void)title:(id)_ { happened_to(TITLING, ADD_TITLE, 0, 0, 0, 1); }
- (void)black:(id)_ { said_of(SHOT, ADD_SHOT, @""); }
- (void)shot:(id)_ { choose_shot(); }
- (void)all:(id)_ { happened(SCENES, 0, 0, 0, 0); }
- (void)find:(NSMenuItem *)m { [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:m.representedObject]]]; }
- (void)model:(id)_ { choose_file(YES); }
- (void)pencil:(id)_ { happened(PENCIL, 0, 0, 0, 0); }
- (void)sounds:(NSButton *)b { [build_sounds_menu() popUpMenuPositioningItem:nil atLocation:NSMakePoint(NSMaxX(b.bounds) + 6, 0) inView:b]; }
@end
static Clerk *clerk;

void choose_file(BOOL model) {
    NSOpenPanel *p = [NSOpenPanel openPanel];
    NSMutableArray *kinds = [NSMutableArray new];
    for (NSString *e in model ? @[@"glb", @"obj", @"svg", @"png", @"jpg"] : @[@"json", @"glb", @"obj", @"svg", @"png", @"jpg"]) if ([UTType typeWithFilenameExtension:e]) [kinds addObject:[UTType typeWithFilenameExtension:e]];
    p.allowedContentTypes = kinds;
    p.message = model ? @"Choose a model or a picture to put in" : @"Choose a scene, or a model or picture to put in";
    [p beginSheetModalForWindow:canvas.window completionHandler:^(NSModalResponse r) { if (r == NSModalResponseOK) leave_wall(), said(OPEN, p.URL.path, 0.5, 0.55, 0); }];
}

void choose_sound(void) {
    NSOpenPanel *p = [NSOpenPanel openPanel];
    p.allowedContentTypes = @[UTTypeAudio, UTTypeMPEG4Movie, UTTypeQuickTimeMovie];
    p.message = @"Choose a recording or music to put in";
    [p beginSheetModalForWindow:canvas.window completionHandler:^(NSModalResponse r) { if (r == NSModalResponseOK) leave_wall(), said(OPEN, p.URL.path, 0.5, 0.55, 0); }];
}

// A scene to put in the film.
void choose_shot(void) {
    NSOpenPanel *p = [NSOpenPanel openPanel];
    p.allowedContentTypes = @[UTTypeJSON];
    p.message = @"Choose a scene to put in the film";
    [p beginSheetModalForWindow:canvas.window completionHandler:^(NSModalResponse r) { if (r == NSModalResponseOK) said_of(SHOT, ADD_SHOT, p.URL.path); }];
}

static NSTextField *line(NSString *s, CGFloat size, NSFontWeight w) {
    NSTextField *t = [NSTextField labelWithString:s];
    t.font = [NSFont systemFontOfSize:size weight:w];
    t.lineBreakMode = NSLineBreakByTruncatingTail;
    return t;
}

static Tile *tile_of(NSDictionary *d) {
    Tile *t = [Tile buttonWithTitle:@"" target:clerk action:@selector(pick:)];
    t.bordered = NO;
    t.path = d[@"path"];
    t.here = [d[@"here"] boolValue];
    t.film = [d[@"film"] boolValue];
    t.toolTip = t.accessibilityLabel = d[@"name"];
    // Until there is a picture.
    t.sign = [NSImageView imageViewWithImage:symbol(t.path ? t.film ? @"film" : @"cube.transparent" : t.film ? @"film" : @"plus", nil)];
    t.sign.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:24 weight:NSFontWeightMedium];
    t.sign.contentTintColor = NSColor.secondaryLabelColor;
    t.sign.translatesAutoresizingMaskIntoConstraints = NO;
    [t addSubview:t.sign];
    [NSLayoutConstraint activateConstraints:@[[t.sign.centerXAnchor constraintEqualToAnchor:t.centerXAnchor], [t.sign.centerYAnchor constraintEqualToAnchor:t.centerYAnchor]]];
    if (!t.path) return t;
    if (![d[@"example"] boolValue]) {
        t.menu = [NSMenu new];
        NSMenuItem *m = [t.menu addItemWithTitle:@"Show in Finder" action:@selector(find:) keyEquivalent:@""];
        m.target = clerk;
        m.representedObject = t.path;
    }
    NSString *file = d[@"picture"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSImage *i = [[NSImage alloc] initWithData:[NSData dataWithContentsOfFile:file]];
        if (i) dispatch_async(dispatch_get_main_queue(), ^{
            t.photo = i;
            t.sign.hidden = YES;
            t.needsDisplay = YES;
        });
    });
    return t;
}

static void build_wall(NSArray<NSDictionary *> *all) {
    if (wall) [wall removeFromSuperview];
    Wall *w = [[Wall alloc] initWithFrame:over.bounds];
    w.material = NSVisualEffectMaterialFullScreenUI;
    w.blendingMode = NSVisualEffectBlendingModeWithinWindow;
    w.state = NSVisualEffectStateActive;
    w.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    w.accessibilityLabel = @"Your scenes";
    NSScrollView *s = [[NSScrollView alloc] initWithFrame:w.bounds];
    s.autoresizingMask = w.autoresizingMask;
    s.drawsBackground = NO;
    s.hasVerticalScroller = YES;
    s.automaticallyAdjustsContentInsets = NO;
    s.contentInsets = NSEdgeInsetsMake(26, 0, 0, 0);
    Flow *f = [[Flow alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(w.bounds), 10)];
    for (int examples = 0; examples < 2; examples++) {
        NSArray *some = [all filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *d, id _) { return [d[@"example"] boolValue] == examples; }]];
        if (examples && !some.count) break;
        if (examples) [f addSubview:line(@"Examples", 17, NSFontWeightSemibold)];
        for (NSDictionary *d in examples ? some : [@[@{@"name": @"New scene"}, @{@"name": @"New film", @"film": @YES}] arrayByAddingObjectsFromArray:some]) {
            [f addSubview:tile_of(d)];
            NSTextField *n = line(d[@"name"], 13, NSFontWeightMedium);
            n.tag = 1;
            [f addSubview:n];
        }
    }
    s.documentView = f;
    [w addSubview:s];
    [f arrange];
    [f scrollPoint:NSMakePoint(0, -26)];
    w.alphaValue = 0;
    w.hidden = YES;
    [over addSubview:w];
    wall = w;
    present(w, YES);
    [w.window makeFirstResponder:w];
}

CGFloat tools_room(void) { return tools && !tools.hidden ? NSMaxX(tools.frame) : 0; }

void hide_tools(BOOL yes) { if (tools) present(tools, !yes); }
void light_pencil(BOOL yes) {
    pencil.lit = yes;
    pencil.needsDisplay = YES;
}
void hide_shelf(void) { if (shelf) present(shelf, NO); }

// As many scenes as there is room for beside the tools.
void fit_shelf(void) {
    fit_cast();
    CGFloat room = over.bounds.size.width - talk_room() - details_right() - details_left() - 2 * tools_room() - 16 - 104;
    NSArray<NSView *> *all = few.arrangedSubviews;
    for (NSUInteger i = 0; i + 1 < all.count; i++) all[i].hidden = (i + 1) * 121 > room;
}

// The scenes that can go in a film, below one another.
@interface Column : NSView
@end
@implementation Column
- (BOOL)isFlipped { return YES; }
@end
static NSView *pieces_card, *film_card;
static NSScrollView *cast_list;
static NSLayoutConstraint *cast_tall;
enum { CAST_WIDE = 126, CAST_TALL = 79, CAST_STEP = 104 };
static NSUInteger casts;
// A part of the next one shows that there are more.
static void fit_cast(void) { cast_tall.constant = fmin(casts * CAST_STEP, fmax(1, fmin(3, floor((over.bounds.size.height - 260) / CAST_STEP))) * CAST_STEP + 26); }
static void build_cast(NSArray<NSDictionary *> *all) {
    Column *c = [[Column alloc] initWithFrame:NSMakeRect(0, 0, CAST_WIDE, all.count * CAST_STEP)];
    for (NSUInteger i = 0; i < all.count; i++) {
        Tile *t = tile_of(all[i]);
        t.action = @selector(cast:);
        t.menu = nil;
        t.toolTip = [NSString stringWithFormat:@"Add %@ after this shot", all[i][@"name"]];
        t.frame = NSMakeRect(0, i * CAST_STEP, CAST_WIDE, CAST_TALL);
        NSTextField *n = line(all[i][@"name"], 11, NSFontWeightRegular);
        n.frame = NSMakeRect(2, i * CAST_STEP + CAST_TALL + 3, CAST_WIDE - 4, 15);
        [c addSubview:t], [c addSubview:n];
    }
    cast_list.documentView = c;
    cast_list.hidden = !all.count;
    [c scrollPoint:NSZeroPoint];
    casts = all.count;
    fit_cast();
}

// {"cast": whether it is about what can go in the film that is open, "wall": whether to show all of them, "scenes": [{"path", "name", "picture", "example", "here"}]}
void kiln_window_scenes(const uint8_t *json, size_t n) {
    @autoreleasepool {
        NSDictionary *d = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:json length:n] options:0 error:NULL];
        dispatch_async(dispatch_get_main_queue(), ^{
            NSArray<NSDictionary *> *all = d[@"scenes"];
            if ([d[@"cast"] boolValue]) return build_cast(all);
            if ([d[@"wall"] boolValue]) return build_wall(all);
            for (NSView *v in few.arrangedSubviews.copy) [v removeFromSuperview];
            for (NSUInteger i = 0; i < MIN(all.count, 5); i++) {
                Tile *t = tile_of(all[i]);
                [t.widthAnchor constraintEqualToConstant:112].active = YES;
                [t.heightAnchor constraintEqualToConstant:70].active = YES;
                NSTextField *n = line(all[i][@"name"], 11, NSFontWeightMedium);
                NSStackView *both = row(@[t, n], 4, NSEdgeInsetsZero);
                both.orientation = NSUserInterfaceLayoutOrientationVertical;
                [n.widthAnchor constraintLessThanOrEqualToConstant:112].active = YES;
                [few addArrangedSubview:both];
            }
            NSButton *b = [NSButton buttonWithTitle:@"All Scenes" target:clerk action:@selector(all:)];
            b.bordered = NO;
            b.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
            b.contentTintColor = NSColor.labelColor;
            b.accessibilityLabel = @"All scenes";
            [b.widthAnchor constraintEqualToConstant:84].active = YES;
            [b.heightAnchor constraintEqualToConstant:70].active = YES;
            [few addArrangedSubview:b];
            fit_shelf();
            present(shelf, all.count > 0);
        });
    }
}

// Saves what is shown, small. Waits until that is done, so that it also works right before the end.
void kiln_window_keep(const uint8_t *path, size_t n) {
    if (!canvas) return;
    @autoreleasepool {
        NSString *p = text_of(path, n);
        __block CGImageRef i = NULL;
        dispatch_sync(dispatch_get_main_queue(), ^{ i = copy_picture(); });
        if (!i) return;
        CGFloat k = fmin(720.0 / CGImageGetWidth(i), 1);
        size_t w = CGImageGetWidth(i) * k, h = CGImageGetHeight(i) * k;
        CGColorSpaceRef c = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef x = CGBitmapContextCreate(NULL, w, h, 8, 0, c, (uint32_t)kCGImageAlphaNoneSkipLast);
        CGContextSetInterpolationQuality(x, kCGInterpolationHigh);
        CGContextDrawImage(x, CGRectMake(0, 0, w, h), i);
        CGImageRef small = CGBitmapContextCreateImage(x);
        CGImageDestinationRef d = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:p], (__bridge CFStringRef)UTTypeJPEG.identifier, 1, NULL);
        if (d) {
            CGImageDestinationAddImage(d, small, (__bridge CFDictionaryRef)@{(id)kCGImageDestinationLossyCompressionQuality: @0.85});
            CGImageDestinationFinalize(d);
            CFRelease(d);
        }
        CGImageRelease(small);
        CGContextRelease(x);
        CGColorSpaceRelease(c);
        CGImageRelease(i);
    }
}

// Puts in what a film takes, or what a scene does.
void fit_tools(void) {
    pieces_card.hidden = film_open();
    film_card.hidden = !film_open();
}

static NSButton *tool_line(NSString *name, NSString *sign, NSString *about, SEL act) {
    NSButton *b = [NSButton buttonWithTitle:name target:clerk action:act];
    b.bordered = NO;
    b.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    b.contentTintColor = NSColor.labelColor;
    b.image = [symbol(sign, nil) imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightMedium]];
    b.imagePosition = NSImageLeading;
    b.imageHugsTitle = YES;
    b.toolTip = about;
    b.accessibilityLabel = name;
    [b.widthAnchor constraintEqualToConstant:126].active = [b.heightAnchor constraintEqualToConstant:28].active = YES;
    return b;
}
static NSStackView *tool_card(NSArray<NSView *> *all) {
    NSStackView *s = row(all, 2, NSEdgeInsetsMake(6, 7, 5, 7));
    s.orientation = NSUserInterfaceLayoutOrientationVertical;
    s.alignment = NSLayoutAttributeLeading;
    return s;
}

void build_home(NSView *on, NSView *picture, NSStackView *bottom) {
    over = on;
    canvas = picture;
    low = bottom;
    clerk = [Clerk new];
    // In the order that `THINGS` in `home.blood` has them, and the pencil last.
    const struct { __unsafe_unretained NSString *name; const uint8_t *png; size_t n; } things[] = {
        {@"Box", PIECE_BOX, sizeof PIECE_BOX}, {@"Ball", PIECE_BALL, sizeof PIECE_BALL}, {@"Cylinder", PIECE_CYLINDER, sizeof PIECE_CYLINDER}, {@"Cone", PIECE_CONE, sizeof PIECE_CONE},
        {@"Ring", PIECE_RING, sizeof PIECE_RING}, {@"Light", PIECE_LIGHT, sizeof PIECE_LIGHT}, {@"Text", PIECE_TEXT, sizeof PIECE_TEXT}, {@"Draw", PIECE_DRAW, sizeof PIECE_DRAW}};
    NSTextField *head = line(@"Add", 12, NSFontWeightSemibold);
    NSMutableArray<NSView *> *all = [NSMutableArray arrayWithObject:row(@[head], 0, NSEdgeInsetsMake(5, 6, 2, 0))], *pair = nil;
    for (int i = 0; i < 8; i++) {
        BOOL draw = i == 7;
        NSString *name = things[i].name;
        Tool *b = [Tool buttonWithImage:[[NSImage alloc] initWithData:[NSData dataWithBytesNoCopy:(void *)things[i].png length:things[i].n freeWhenDone:NO]] target:clerk action:draw ? @selector(pencil:) : @selector(put:)];
        b.title = b.accessibilityLabel = name;
        b.bordered = NO;
        b.tag = i;
        b.drags = !draw;
        b.toolTip = draw ? @"Draw shapes by hand (P)" : [NSString stringWithFormat:@"Click to add, or drag it to its place (⌃⌘%d)", i + 1];
        if (draw) pencil = b;
        if (i % 2) [all addObject:row(@[pair[0], b], 2, NSEdgeInsetsZero)];
        else pair = [NSMutableArray arrayWithObject:b];
    }
    [all addObject:tool_line(@"Sound", @"speaker.wave.2", @"Something to hear in the film, at the moment that shows", @selector(sounds:))];
    [all addObject:tool_line(@"From File…", @"folder", @"A 3D model (.glb, .obj), a drawing (.svg), a picture or a sound", @selector(model:))];
    pieces_card = tool_card(all);
    cast_list = [NSScrollView new];
    cast_list.drawsBackground = NO;
    cast_list.hasVerticalScroller = YES;
    cast_list.scrollerStyle = NSScrollerStyleOverlay;
    [cast_list.widthAnchor constraintEqualToConstant:CAST_WIDE].active = YES;
    cast_tall = [cast_list.heightAnchor constraintEqualToConstant:CAST_STEP];
    cast_tall.active = YES;
    film_card = tool_card(@[row(@[line(@"Add Shot", 12, NSFontWeightSemibold)], 0, NSEdgeInsetsMake(5, 6, 8, 0)), cast_list,
        tool_line(@"Title", @"textformat", @"Words over the film, at the moment that shows (⌥⌘T)", @selector(title:)),
        tool_line(@"Black", @"rectangle.fill", @"A black shot, for a pause or an ending", @selector(black:)),
        tool_line(@"Sound", @"speaker.wave.2", @"Something to hear all through the film, such as music", @selector(sounds:)),
        tool_line(@"From File…", @"folder", @"A scene from another folder", @selector(shot:))]);
    film_card.hidden = YES;
    NSStackView *s = row(@[pieces_card, film_card], 0, NSEdgeInsetsZero);
    s.orientation = NSUserInterfaceLayoutOrientationVertical;
    tools = glass(solid(s), 22);
    [on addSubview:tools];
    few = row(@[], 9, NSEdgeInsetsZero);
    shelf = glass(solid(padded(few, 10, 9)), 22);
    shelf.hidden = YES;
    shelf.alphaValue = 0;
    [bottom addArrangedSubview:shelf];
    [NSLayoutConstraint activateConstraints:@[[tools.leadingAnchor constraintEqualToAnchor:on.leadingAnchor constant:10], [tools.centerYAnchor constraintEqualToAnchor:on.centerYAnchor]]];
}
