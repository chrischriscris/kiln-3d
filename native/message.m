// What one writes to the agent, and the pictures that go along with it.
#include "window.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static NSView *canvas;
static NSScrollView *around;
static NSLayoutConstraint *tall;
static NSStackView *chips;
static NSMutableArray<NSString *> *files;
static NSString *last_said;
static void (^changed)(void);
static NSString *hint = @"";
static const NSUInteger MOST_PICTURES = 5;
static const CGFloat MOST_TALL = 136;

// ---- Pictures from elsewhere.

// As a file of its own, not larger than an agent can see.
static NSString *as_file(CGImageRef c, BOOL whole) {
    size_t w = CGImageGetWidth(c), h = CGImageGetHeight(c);
    double k = whole ? 1 : fmin(1568.0 / MAX(w, h), 1);
    // In a folder of its own, because the scene names it after the file.
    NSString *folder = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString], *to = [folder stringByAppendingPathComponent:whole ? @"Picture.png" : @"Picture.jpg"];
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
    size_t a = MAX(round(w * k), 1), b = MAX(round(h * k), 1);
    CGColorSpaceRef s = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef x = CGBitmapContextCreate(NULL, a, b, 8, 0, s, whole ? kCGImageAlphaPremultipliedLast : kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(s);
    if (!x) return nil;
    if (!whole) {
        CGContextSetGrayFillColor(x, 1, 1);
        CGContextFillRect(x, CGRectMake(0, 0, a, b));
    }
    CGContextSetInterpolationQuality(x, kCGInterpolationHigh);
    CGContextDrawImage(x, CGRectMake(0, 0, a, b), c);
    CGImageRef out = CGBitmapContextCreateImage(x);
    CGContextRelease(x);
    CGImageDestinationRef d = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:to], (__bridge CFStringRef)(whole ? UTTypePNG : UTTypeJPEG).identifier, 1, NULL);
    BOOL ok = NO;
    if (d) {
        CGImageDestinationAddImage(d, out, (__bridge CFDictionaryRef)@{(id)kCGImageDestinationLossyCompressionQuality: @0.88});
        ok = CGImageDestinationFinalize(d);
        CFRelease(d);
    }
    CGImageRelease(out);
    return ok ? to : nil;
}

static CGImageRef picture_at(id from) {
    CGImageSourceRef s = [from isKindOfClass:NSURL.class] ? CGImageSourceCreateWithURL((__bridge CFURLRef)from, NULL) : CGImageSourceCreateWithData((__bridge CFDataRef)from, NULL);
    if (!s) return NULL;
    // Photos of a phone lie on their side until one asks how they were meant.
    CGImageRef c = CGImageSourceCreateThumbnailAtIndex(s, 0, (__bridge CFDictionaryRef)@{(id)kCGImageSourceCreateThumbnailFromImageAlways: @YES, (id)kCGImageSourceCreateThumbnailWithTransform: @YES, (id)kCGImageSourceThumbnailMaxPixelSize: @8192});
    CFRelease(s);
    return c;
}

static NSArray<NSURL *> *picture_urls(NSPasteboard *p) { return [p readObjectsForClasses:@[NSURL.class] options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES, NSPasteboardURLReadingContentsConformToTypesKey: @[UTTypeImage.identifier]}] ?: @[]; }
// Whether there is a picture itself. Tables and the like come as one too, but their words are what one wants.
static NSData *picture_data(NSPasteboard *p) {
    NSString *words = [p stringForType:NSPasteboardTypeString];
    if (words.length && ![words hasPrefix:@"http"]) return nil;
    return [p dataForType:NSPasteboardTypePNG] ?: [p dataForType:NSPasteboardTypeTIFF];
}
BOOL has_pictures(NSPasteboard *p) { return picture_urls(p).count || picture_data(p); }

NSString *pasted_picture(NSPasteboard *p) {
    NSData *d = picture_data(p);
    CGImageRef c = d ? picture_at(d) : NULL;
    if (!c) return nil;
    NSString *f = as_file(c, YES);
    CGImageRelease(c);
    return f;
}

static void show_chips(void);
static BOOL take_pictures(NSPasteboard *p) {
    NSArray *all = picture_urls(p);
    if (!all.count) {
        NSData *d = picture_data(p);
        if (!d) return NO;
        all = @[d];
    }
    for (id x in all) {
        if (files.count >= MOST_PICTURES) {
            note([NSString stringWithFormat:@"%lu pictures go along with a message", (unsigned long)MOST_PICTURES]);
            break;
        }
        CGImageRef c = picture_at(x);
        NSString *f = c ? as_file(c, NO) : nil;
        if (c) CGImageRelease(c);
        if (f) [files addObject:f];
        else note(@"The picture can't be read");
    }
    show_chips();
    return YES;
}

// ---- The box.

@interface Box : NSTextView <NSTextViewDelegate>
@property NSUndoManager *steps;
@end
static Box *box;

@implementation Box
- (NSUndoManager *)undoManagerForTextView:(NSTextView *)_ { return self.steps; }
- (NSArray<NSPasteboardType> *)readablePasteboardTypes { return [@[NSPasteboardTypeFileURL, NSPasteboardTypePNG, NSPasteboardTypeTIFF] arrayByAddingObjectsFromArray:super.readablePasteboardTypes]; }
- (BOOL)readSelectionFromPasteboard:(NSPasteboard *)p type:(NSPasteboardType)t {
    if (take_pictures(p)) return YES;
    // Files without a picture, and web pages: just the words.
    return [super readSelectionFromPasteboard:p type:[p availableTypeFromArray:@[NSPasteboardTypeString]] ?: t];
}
- (void)drawRect:(NSRect)r {
    [super drawRect:r];
    if (!self.string.length) [hint drawAtPoint:self.textContainerOrigin withAttributes:@{NSFontAttributeName: self.font, NSForegroundColorAttributeName: NSColor.placeholderTextColor}];
}
- (void)setFrameSize:(NSSize)s {
    CGFloat was = self.frame.size.width;
    [super setFrameSize:s];
    if (was != s.width) [self fit];
}
- (void)fit {
    [self.layoutManager ensureLayoutForTextContainer:self.textContainer];
    tall.constant = fmin(fmax(ceil([self.layoutManager usedRectForTextContainer:self.textContainer].size.height), 16), MOST_TALL);
}
- (void)textDidChange:(NSNotification *)_ {
    [self fit];
    self.needsDisplay = YES;
    if (changed) changed();
}
- (BOOL)textView:(NSTextView *)_ doCommandBySelector:(SEL)s {
    NSEventModifierFlags f = NSApp.currentEvent.type == NSEventTypeKeyDown ? NSApp.currentEvent.modifierFlags : 0;
    if (s == @selector(cancelOperation:)) [self.window makeFirstResponder:canvas];
    else if (s == @selector(insertNewline:) && !(f & (NSEventModifierFlagShift | NSEventModifierFlagOption))) send_message();
    else if (s == @selector(insertNewline:)) [self insertNewlineIgnoringFieldEditor:nil];
    // The way back to what one said last, to say it again a bit differently.
    else if (s == @selector(moveUp:) && !self.string.length && last_said) {
        [self insertText:last_said replacementRange:NSMakeRange(0, 0)];
    } else return NO;
    return YES;
}
@end

@interface Chip : NSView
@property NSString *file;
@end
@implementation Chip
- (void)take:(id)_ {
    [NSFileManager.defaultManager removeItemAtPath:self.file error:NULL];
    [files removeObject:self.file];
    show_chips();
}
@end

static void show_chips(void) {
    for (NSView *v in chips.arrangedSubviews.copy) [v removeFromSuperview];
    for (NSString *f in files) {
        Chip *v = [Chip new];
        v.file = f;
        NSImageView *i = [NSImageView new];
        // Fills the square, whatever its shape is.
        i.wantsLayer = YES;
        i.layer = [CALayer layer];
        i.layer.contents = [[NSImage alloc] initWithContentsOfFile:f];
        i.layer.contentsGravity = kCAGravityResizeAspectFill;
        i.layer.cornerRadius = 9;
        i.layer.masksToBounds = YES;
        i.accessibilityLabel = @"Picture";
        NSButton *b = [NSButton buttonWithImage:symbol(@"xmark.circle.fill", @"Leave This Picture Out") target:v action:@selector(take:)];
        b.bordered = NO;
        b.symbolConfiguration = [[NSImageSymbolConfiguration configurationWithPointSize:14 weight:NSFontWeightRegular] configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[NSColor.whiteColor, [NSColor colorWithWhite:0 alpha:0.65]]]];
        b.toolTip = b.accessibilityLabel = @"Leave This Picture Out";
        for (NSView *x in @[i, b]) {
            x.translatesAutoresizingMaskIntoConstraints = NO;
            [v addSubview:x];
        }
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [NSLayoutConstraint activateConstraints:@[
            [v.widthAnchor constraintEqualToConstant:48], [v.heightAnchor constraintEqualToConstant:48],
            [i.leadingAnchor constraintEqualToAnchor:v.leadingAnchor], [i.trailingAnchor constraintEqualToAnchor:v.trailingAnchor], [i.topAnchor constraintEqualToAnchor:v.topAnchor], [i.bottomAnchor constraintEqualToAnchor:v.bottomAnchor],
            [b.trailingAnchor constraintEqualToAnchor:v.trailingAnchor constant:-2], [b.topAnchor constraintEqualToAnchor:v.topAnchor constant:2]]];
        [chips addArrangedSubview:v];
    }
    chips.hidden = !files.count;
    if (changed) changed();
}

BOOL message_ready(void) { return files.count || [box.string stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length; }
void start_message(void) {
    if (canvas.window.firstResponder != box) [canvas.window makeFirstResponder:box];
}
void message_to(NSString *name) {
    hint = [@"Message " stringByAppendingString:name];
    box.needsDisplay = YES;
}

void send_message(void) {
    if (!message_ready()) return;
    NSString *t = [box.string stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    // The files come first, one on each line.
    told((Deed){SAY, (uint32_t)files.count, 0, 0, 0, 0}, [[files arrayByAddingObject:t] componentsJoinedByString:@"\n"]);
    if (t.length) last_said = t;
    [files removeAllObjects];
    box.string = @"";
    [box.steps removeAllActions];
    [box textDidChange:nil];
    show_chips();
}

NSView *build_message(NSView *picture, void (^when_changed)(void)) {
    canvas = picture;
    changed = when_changed;
    files = [NSMutableArray new];
    box = [[Box alloc] initWithFrame:NSMakeRect(0, 0, 200, 16)];
    box.steps = [NSUndoManager new];
    box.delegate = box;
    box.richText = NO;
    box.importsGraphics = NO;
    box.allowsUndo = YES;
    box.font = [NSFont systemFontOfSize:13];
    box.textColor = NSColor.labelColor;
    box.drawsBackground = NO;
    box.textContainerInset = NSZeroSize;
    box.textContainer.lineFragmentPadding = 0;
    box.textContainer.widthTracksTextView = YES;
    box.verticallyResizable = YES;
    box.horizontallyResizable = NO;
    box.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
    box.autoresizingMask = NSViewWidthSizable;
    box.automaticQuoteSubstitutionEnabled = box.automaticDashSubstitutionEnabled = NO;
    box.accessibilityLabel = @"Message";
    // Pictures can be dropped on it, but the rest of the panel takes them as well.
    around = [NSScrollView new];
    around.drawsBackground = NO;
    around.hasVerticalScroller = YES;
    around.scrollerStyle = NSScrollerStyleOverlay;
    around.automaticallyAdjustsContentInsets = NO;
    around.documentView = box;
    [around setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [around setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    tall = [around.heightAnchor constraintEqualToConstant:16];
    tall.active = YES;
    return around;
}

NSView *build_chips(void) {
    chips = row(@[], 6, NSEdgeInsetsMake(3, 2, 2, 0));
    chips.hidden = YES;
    return chips;
}

// ---- The whole panel takes pictures.

@interface Catch : NSView
@end
@implementation Catch
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)d { return has_pictures(d.draggingPasteboard) ? NSDragOperationCopy : NSDragOperationNone; }
- (BOOL)performDragOperation:(id<NSDraggingInfo>)d {
    BOOL ok = take_pictures(d.draggingPasteboard);
    if (ok) start_message();
    return ok;
}
@end
NSView *catching(NSView *inside) {
    Catch *v = [Catch new];
    [v registerForDraggedTypes:@[NSPasteboardTypeFileURL, NSPasteboardTypePNG, NSPasteboardTypeTIFF]];
    v.translatesAutoresizingMaskIntoConstraints = inside.translatesAutoresizingMaskIntoConstraints = NO;
    [v addSubview:inside];
    [NSLayoutConstraint activateConstraints:@[[inside.leadingAnchor constraintEqualToAnchor:v.leadingAnchor], [inside.trailingAnchor constraintEqualToAnchor:v.trailingAnchor], [inside.topAnchor constraintEqualToAnchor:v.topAnchor], [inside.bottomAnchor constraintEqualToAnchor:v.bottomAnchor]]];
    return v;
}
