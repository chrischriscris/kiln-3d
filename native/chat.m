// The conversation with the agent as one text, so that all of it can be selected and copied. What the lines say is worked
// out in Blood.
#include "window.h"

static NSAttributedStringKey const BUBBLE = @"KilnBubble", BOX = @"KilnBox", BAR = @"KilnBar", OPENS = @"KilnPress";
static const CGFloat SIDE = 16, SIGN = 20;
// A thought longer than this is cut, until one asks for the rest.
static const NSUInteger MOST_THOUGHT = 420, SOME_THOUGHT = 300;

static NSScrollView *scroll;
static NSView *canvas;
static CGFloat across;
static NSArray<NSDictionary *> *shown_rows;
// Where each of them starts in the text, and which are open.
static NSMutableArray<NSNumber *> *starts;
static NSMutableIndexSet *opened;
static NSString *live_who, *live_text;

// ---- Signs and pictures between the words.

@interface Sign : NSTextAttachmentCell
@property NSString *name;
@property NSColor *color;
@property CGFloat points, raised;
@end
@implementation Sign
- (NSImage *)sign {
    NSImageSymbolConfiguration *c = [NSImageSymbolConfiguration configurationWithPointSize:self.points weight:NSFontWeightSemibold];
    NSArray *colors = [self.name isEqual:@"questionmark.circle.fill"] ? @[NSColor.whiteColor, self.color] : @[self.color];
    return [symbol(self.name, nil) imageWithSymbolConfiguration:[c configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:colors]]];
}
- (NSSize)cellSize { return self.sign.size; }
- (NSPoint)cellBaselineOffset { return NSMakePoint(0, self.raised); }
- (void)drawWithFrame:(NSRect)r inView:(NSView *)_ { [self.sign drawInRect:r fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil]; }
@end

@interface Thumb : NSTextAttachmentCell
@property NSImage *picture;
@property NSSize size;
@end
@implementation Thumb
- (NSSize)cellSize { return self.size; }
- (NSPoint)cellBaselineOffset { return NSZeroPoint; }
- (void)drawWithFrame:(NSRect)r inView:(NSView *)_ {
    [NSGraphicsContext saveGraphicsState];
    [[NSBezierPath bezierPathWithRoundedRect:r xRadius:9 yRadius:9] addClip];
    [self.picture drawInRect:r fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:@{NSImageHintInterpolation: @(NSImageInterpolationHigh)}];
    [NSGraphicsContext restoreGraphicsState];
}
@end

static NSAttributedString *held_by(NSTextAttachmentCell *c) {
    NSTextAttachment *a = [NSTextAttachment new];
    a.attachmentCell = c;
    return [NSAttributedString attributedStringWithAttachment:a];
}
static NSAttributedString *sign_of(NSString *name, NSColor *color, CGFloat points, CGFloat raised) {
    Sign *s = [Sign new];
    s.name = name, s.color = color, s.points = points, s.raised = raised;
    return held_by(s);
}

// Small ones for the text. The files can be large, and are the same ones again and again.
static NSImage *small_picture(NSString *path) {
    static NSCache<NSString *, NSImage *> *all;
    if (!all) all = [NSCache new];
    NSImage *i = [all objectForKey:path];
    if (i) return i;
    CGImageSourceRef from = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL);
    if (!from) return nil;
    CGImageRef c = CGImageSourceCreateThumbnailAtIndex(from, 0, (__bridge CFDictionaryRef)@{(id)kCGImageSourceCreateThumbnailFromImageAlways: @YES, (id)kCGImageSourceThumbnailMaxPixelSize: @640, (id)kCGImageSourceCreateThumbnailWithTransform: @YES});
    CFRelease(from);
    if (!c) return nil;
    i = [[NSImage alloc] initWithCGImage:c size:NSZeroSize];
    CGImageRelease(c);
    [all setObject:i forKey:path];
    return i;
}

// ---- What is behind the words.

@interface Papers : NSLayoutManager
@end
@implementation Papers
// Around the lines of a piece of text, without the space between paragraphs.
- (NSRect)around:(NSRange)chars {
    __block NSRect all = NSZeroRect;
    NSRange glyphs = [self glyphRangeForCharacterRange:chars actualCharacterRange:NULL];
    NSTextStorage *t = self.textStorage;
    [self enumerateLineFragmentsForGlyphRange:glyphs usingBlock:^(NSRect line, NSRect used, NSTextContainer *_, NSRange g, BOOL *__) {
        NSFont *f = [t attribute:NSFontAttributeName atIndex:[self characterIndexForGlyphAtIndex:g.location] effectiveRange:NULL] ?: [NSFont systemFontOfSize:13];
        CGFloat base = line.origin.y + [self locationForGlyphAtIndex:g.location].y;
        NSRect r = NSMakeRect(used.origin.x, base - f.ascender, used.size.width, f.ascender - f.descender);
        all = NSIsEmptyRect(all) ? r : NSUnionRect(all, r);
    }];
    return all;
}
- (void)drawBackgroundForGlyphRange:(NSRange)g atPoint:(NSPoint)at {
    NSTextStorage *t = self.textStorage;
    NSRange seen = [self characterRangeForGlyphRange:g actualGlyphRange:NULL];
    for (NSAttributedStringKey k in @[BUBBLE, BOX, BAR]) for (NSUInteger i = seen.location; i < NSMaxRange(seen);) {
        NSRange r;
        id is = [t attribute:k atIndex:i longestEffectiveRange:&r inRange:NSMakeRange(0, t.length)];
        i = NSMaxRange(r);
        if (!is) continue;
        NSRect a = NSOffsetRect([self around:r], at.x, at.y);
        CGFloat pad = self.textContainers.firstObject.lineFragmentPadding;
        if (k == BUBBLE) {
            [[NSColor.labelColor colorWithAlphaComponent:0.13] set];
            [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(NSInsetRect(a, pad, 0), -11, -7) xRadius:14 yRadius:14] fill];
        } else if (k == BOX) {
            [[NSColor.labelColor colorWithAlphaComponent:0.07] set];
            [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(at.x + SIDE, a.origin.y - 8, across - 2 * SIDE, a.size.height + 16) xRadius:9 yRadius:9] fill];
        } else {
            [[NSColor.labelColor colorWithAlphaComponent:0.18] set];
            [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(at.x + SIDE, a.origin.y, 2, a.size.height) xRadius:1 yRadius:1] fill];
        }
    }
    [super drawBackgroundForGlyphRange:g atPoint:at];
}
@end

@interface Chat : NSTextView
@end
static Chat *chat;

// ---- Each line of it.

static NSMutableParagraphStyle *lines_from(CGFloat first, CGFloat others, CGFloat before) {
    NSMutableParagraphStyle *p = [NSMutableParagraphStyle new];
    p.firstLineHeadIndent = first;
    p.headIndent = others;
    p.paragraphSpacingBefore = before;
    p.lineSpacing = 1;
    p.tabStops = @[[[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentLeft location:others options:@{}]];
    p.defaultTabInterval = 20;
    return p;
}

// Agents write **bold** and `code` even when asked not to.
static NSMutableAttributedString *styled(NSString *s, NSFont *font, NSColor *color) {
    NSAttributedStringMarkdownParsingOptions *o = [NSAttributedStringMarkdownParsingOptions new];
    o.interpretedSyntax = NSAttributedStringMarkdownInterpretedSyntaxInlineOnlyPreservingWhitespace;
    NSAttributedString *read = [[NSAttributedString alloc] initWithMarkdownString:s options:o baseURL:nil error:NULL] ?: [[NSAttributedString alloc] initWithString:s];
    NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:read.string attributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: color}];
    [read enumerateAttribute:NSInlinePresentationIntentAttributeName inRange:NSMakeRange(0, read.length) options:0 usingBlock:^(NSNumber *v, NSRange r, BOOL *_) {
        NSInlinePresentationIntent k = v.unsignedIntegerValue;
        if (k & NSInlinePresentationIntentCode) [a addAttribute:NSFontAttributeName value:[NSFont monospacedSystemFontOfSize:font.pointSize - 1 weight:NSFontWeightRegular] range:r];
        else if (k & NSInlinePresentationIntentStronglyEmphasized) [a addAttribute:NSFontAttributeName value:[NSFont systemFontOfSize:font.pointSize weight:NSFontWeightSemibold] range:r];
    }];
    [read enumerateAttribute:NSLinkAttributeName inRange:NSMakeRange(0, read.length) options:0 usingBlock:^(id v, NSRange r, BOOL *_) {
        if (v) [a addAttributes:@{NSLinkAttributeName: v, NSForegroundColorAttributeName: NSColor.linkColor} range:r];
    }];
    return a;
}

// Paragraphs, with bullets, numbers, headings and code as far as they come up in a few sentences.
static NSMutableAttributedString *paragraphs(NSString *s, NSFont *font, NSColor *color, CGFloat left, CGFloat before) {
    NSMutableAttributedString *out = [NSMutableAttributedString new];
    BOOL code = NO, blank = NO, first = YES;
    for (NSString *whole in [s componentsSeparatedByString:@"\n"]) {
        NSString *l = [whole stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if ([l hasPrefix:@"```"]) { code = !code; continue; }
        if (!l.length) { blank = YES; continue; }
        CGFloat space = first ? before : blank ? 7 : 2, hang = 0;
        NSMutableAttributedString *a;
        if (code) a = [[NSMutableAttributedString alloc] initWithString:whole attributes:@{NSFontAttributeName: [NSFont monospacedSystemFontOfSize:font.pointSize - 2 weight:NSFontWeightRegular], NSForegroundColorAttributeName: color}];
        else {
            NSRange number = [l rangeOfString:@"^[0-9]{1,2}[.)] " options:NSRegularExpressionSearch], hashes = [l rangeOfString:@"^#{1,4} " options:NSRegularExpressionSearch];
            BOOL dot = [l hasPrefix:@"- "] || [l hasPrefix:@"* "] || [l hasPrefix:@"• "];
            if (dot) l = [@"•\t" stringByAppendingString:[l substringFromIndex:2]], hang = 12;
            else if (number.length) l = [NSString stringWithFormat:@"%@\t%@", [l substringToIndex:number.length - 1], [l substringFromIndex:number.length]], hang = 20;
            else if (hashes.length) l = [l substringFromIndex:hashes.length];
            a = styled(l, hashes.length ? [NSFont systemFontOfSize:font.pointSize weight:NSFontWeightSemibold] : font, color);
        }
        [a.mutableString appendString:@"\n"];
        [a addAttribute:NSParagraphStyleAttributeName value:lines_from(left, left + hang, space) range:NSMakeRange(0, a.length)];
        [out appendAttributedString:a];
        blank = first = NO;
    }
    return out;
}

static void add_pictures(NSMutableAttributedString *out, NSArray<NSString *> *paths, CGFloat left, NSTextAlignment side, CGFloat before, NSSize most) {
    NSMutableAttributedString *line = [NSMutableAttributedString new];
    for (NSString *p in paths) {
        NSImage *i = small_picture(p);
        if (!i) continue;
        CGFloat k = fmin(fmin(most.width / i.size.width, most.height / i.size.height), 1);
        Thumb *s = [Thumb new];
        s.picture = i;
        s.size = NSMakeSize(round(i.size.width * k), round(i.size.height * k));
        if (line.length) [line appendAttributedString:[[NSAttributedString alloc] initWithString:@" "]];
        NSMutableAttributedString *a = [held_by(s) mutableCopy];
        [a addAttributes:@{OPENS: [@"pic:" stringByAppendingString:p], NSCursorAttributeName: NSCursor.pointingHandCursor} range:NSMakeRange(0, a.length)];
        [line appendAttributedString:a];
    }
    if (!line.length) return;
    [line.mutableString appendString:@"\n"];
    NSMutableParagraphStyle *p = lines_from(left, left, before);
    p.alignment = side;
    [line addAttribute:NSParagraphStyleAttributeName value:p range:NSMakeRange(0, line.length)];
    [out appendAttributedString:line];
}

static BOOL is_step(NSString *kind) { return [@[@"did", @"step", @"failed", @"stop"] containsObject:kind]; }

static NSAttributedString *text_of_row(NSDictionary *r, NSUInteger n, NSDictionary *last, BOOL live) {
    NSString *kind = r[@"who"], *text = r[@"text"], *more = r[@"more"], *before = last[@"who"];
    NSArray *pictures = r[@"pictures"];
    BOOL open = [opened containsIndex:n], first = !before;
    NSMutableAttributedString *out = [NSMutableAttributedString new];
    CGFloat inside = across - 2 * SIDE;

    if ([kind isEqual:@"you"]) {
        // One's own words stand on the right, in a bubble that is as wide as they are.
        add_pictures(out, pictures, 0, NSTextAlignmentRight, first ? 4 : 20, NSMakeSize(150, 110));
        if (!text.length) return out;
        NSDictionary *look = @{NSFontAttributeName: [NSFont systemFontOfSize:13], NSForegroundColorAttributeName: NSColor.labelColor, BUBBLE: @(n)};
        NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:text attributes:look];
        CGFloat w = ceil([a boundingRectWithSize:NSMakeSize(inside - 46, 1e6) options:NSStringDrawingUsesLineFragmentOrigin].size.width) + 1;
        NSMutableParagraphStyle *p = lines_from(inside - 11 - w, inside - 11 - w, out.length ? 14 : first ? 8 : 24);
        p.tailIndent = -10;
        NSMutableParagraphStyle *rest = p.mutableCopy;
        rest.paragraphSpacingBefore = 0;
        [a.mutableString appendString:@"\n"];
        [a addAttribute:NSParagraphStyleAttributeName value:rest range:NSMakeRange(0, a.length)];
        [a addAttribute:NSParagraphStyleAttributeName value:p range:[a.string paragraphRangeForRange:NSMakeRange(0, 0)]];
        // The line break at the end belongs to it as well, so that nothing of the next one gets in.
        [out appendAttributedString:a];
        return out;
    }
    CGFloat space = first ? 2 : [before isEqual:@"you"] ? 18 : is_step(kind) && is_step(before) ? 5 : 10;
    // The box of the one before reaches a bit further down than its words.
    if ([last[@"more"] length] && ![last[@"pictures"] count] && [opened containsIndex:n - 1]) space += 9;
    if ([kind isEqual:@"mate"]) return paragraphs(text, [NSFont systemFontOfSize:13], NSColor.labelColor, 0, space);
    if ([kind isEqual:@"thought"]) {
        BOOL cut = !live && text.length > MOST_THOUGHT;
        if (cut && !open) {
            NSUInteger at = [text rangeOfString:@" " options:NSBackwardsSearch range:NSMakeRange(0, SOME_THOUGHT)].location;
            text = [[text substringToIndex:at == NSNotFound ? [text rangeOfComposedCharacterSequenceAtIndex:SOME_THOUGHT].location : at] stringByAppendingString:@" …"];
        }
        NSMutableAttributedString *a = paragraphs(text, [NSFont systemFontOfSize:12], NSColor.secondaryLabelColor, 11, space);
        if (cut) {
            NSMutableAttributedString *b = [[NSMutableAttributedString alloc] initWithString:open ? @"Less\n" : @"More\n" attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:12 weight:NSFontWeightMedium], NSForegroundColorAttributeName: NSColor.labelColor, NSParagraphStyleAttributeName: lines_from(11, 11, 3)}];
            [b addAttributes:@{OPENS: [NSString stringWithFormat:@"row:%lu", (unsigned long)n], NSCursorAttributeName: NSCursor.pointingHandCursor} range:NSMakeRange(0, b.length - 1)];
            [a appendAttributedString:b];
        }
        [a addAttribute:BAR value:@(n) range:NSMakeRange(0, a.length)];
        return a;
    }

    // Something that happened: a sign, a few words, and behind them what exactly.
    BOOL wrong = [kind isEqual:@"wrong"], asks = [kind isEqual:@"ask"], failed = [kind isEqual:@"failed"], loud = wrong || asks;
    NSString *sign = asks ? @"questionmark.circle.fill" : wrong ? @"exclamationmark.triangle.fill" : failed ? @"xmark" : [kind isEqual:@"stop"] ? @"stop.fill" : [kind isEqual:@"did"] ? @"checkmark" : pictures.count ? @"eye" : @"magnifyingglass";
    NSColor *tint = asks ? NSColor.controlAccentColor : wrong || failed ? NSColor.systemOrangeColor : NSColor.secondaryLabelColor;
    NSMutableAttributedString *a = [sign_of(sign, tint, loud ? 12 : 10, loud ? -2 : 0) mutableCopy];
    [a appendAttributedString:[[NSAttributedString alloc] initWithString:@"\t"]];
    [a appendAttributedString:styled(text, [NSFont systemFontOfSize:loud ? 13 : 12], loud ? NSColor.labelColor : NSColor.secondaryLabelColor)];
    if (more.length) {
        [a appendAttributedString:[[NSAttributedString alloc] initWithString:@"\u00a0\u00a0"]];
        [a appendAttributedString:sign_of(open ? @"chevron.down" : @"chevron.right", NSColor.secondaryLabelColor, 8, 1)];
        [a addAttributes:@{OPENS: [NSString stringWithFormat:@"row:%lu", (unsigned long)n], NSCursorAttributeName: NSCursor.pointingHandCursor} range:NSMakeRange(0, a.length)];
    }
    [a.mutableString appendString:@"\n"];
    [a addAttribute:NSParagraphStyleAttributeName value:lines_from(0, SIGN, space) range:NSMakeRange(0, a.length)];
    [out appendAttributedString:a];
    if (more.length && open) {
        NSFont *plain = [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular];
        NSMutableAttributedString *b = [[NSMutableAttributedString alloc] initWithString:[more stringByAppendingString:@"\n"] attributes:@{NSFontAttributeName: plain, NSForegroundColorAttributeName: NSColor.labelColor}];
        // Where something is stands back behind what it is now.
        [b.string enumerateSubstringsInRange:NSMakeRange(0, b.length) options:NSStringEnumerationByParagraphs usingBlock:^(NSString *l, NSRange at, NSRange all, BOOL *_) {
            NSRange colon = [l rangeOfString:@"^[^\"{}\\[\\]]*?:( |$)" options:NSRegularExpressionSearch];
            if (colon.length) [b addAttribute:NSForegroundColorAttributeName value:NSColor.secondaryLabelColor range:NSMakeRange(at.location, colon.length)];
            NSMutableParagraphStyle *p = lines_from(10, 18 + 7 * [l rangeOfString:@"^ *" options:NSRegularExpressionSearch].length, at.location ? 3 : 13);
            p.tailIndent = -10;
            p.lineBreakMode = NSLineBreakByWordWrapping;
            [b addAttribute:NSParagraphStyleAttributeName value:p range:all];
        }];
        [b addAttribute:BOX value:@(n) range:NSMakeRange(0, b.length)];
        [out appendAttributedString:b];
    }
    add_pictures(out, pictures, SIGN, NSTextAlignmentLeft, more.length && open ? 15 : 6, NSMakeSize(inside - SIGN, 150));
    return out;
}

// ---- The text as a whole.

static BOOL at_the_end(void) { return NSMaxY(scroll.contentView.bounds) >= NSHeight(chat.frame) - 30; }
void chat_to_the_end(void) {
    [chat.layoutManager ensureLayoutForTextContainer:chat.textContainer];
    [chat sizeToFit];
    [chat scrollPoint:NSMakePoint(0, fmax(0, NSHeight(chat.frame) - NSHeight(scroll.contentView.bounds)))];
}

// Writes everything from row `k` on anew. What is before it stays as it is, and so does what is selected there.
static void write_from(NSUInteger k) {
    NSTextStorage *t = chat.textStorage;
    NSUInteger at = k < starts.count ? starts[k].unsignedIntegerValue : t.length;
    if (k < starts.count) [starts removeObjectsInRange:NSMakeRange(k, starts.count - k)];
    NSMutableAttributedString *new = [NSMutableAttributedString new];
    // What it is just now saying stands behind the rows, as if it was one.
    NSArray *all = live_text.length ? [shown_rows arrayByAddingObject:@{@"who": live_who, @"text": live_text}] : shown_rows;
    for (NSUInteger i = k; i < all.count; i++) {
        [starts addObject:@(at + new.length)];
        [new appendAttributedString:text_of_row(all[i], i, i ? all[i - 1] : nil, i >= shown_rows.count)];
    }
    NSRange picked = chat.selectedRange;
    [t beginEditing];
    [t replaceCharactersInRange:NSMakeRange(at, t.length - at) withAttributedString:new];
    [t endEditing];
    if (NSMaxRange(picked) <= at && picked.length) chat.selectedRange = picked;
}

void chat_shows(NSArray<NSDictionary *> *rows, NSString *who, NSString *text) {
    NSUInteger k = 0, was = shown_rows.count;
    while (k < rows.count && k < was && [rows[k] isEqual:shown_rows[k]]) k++;
    if (k == was && k == rows.count && text.length == live_text.length) return;
    BOOL end = at_the_end();
    if (k < was) [opened removeIndexesInRange:NSMakeRange(k, was - k)];
    BOOL mine = k < rows.count && [[rows subarrayWithRange:NSMakeRange(k, rows.count - k)] indexOfObjectPassingTest:^(NSDictionary *r, NSUInteger _, BOOL *__) { return [r[@"who"] isEqual:@"you"]; }] != NSNotFound;
    shown_rows = rows, live_who = who, live_text = text;
    write_from(k);
    // Who reads further up isn't taken away from there, unless they said something themselves.
    if (end || mine || k < was) chat_to_the_end();
}

void chat_live(NSString *who, NSString *text) {
    if ([who isEqual:live_who] && [text isEqual:live_text]) return;
    BOOL end = at_the_end();
    live_who = who, live_text = text;
    write_from(shown_rows.count);
    if (end) chat_to_the_end();
}

static void pressed(NSString *what, NSRect around) {
    if ([what hasPrefix:@"row:"]) {
        NSUInteger n = [what substringFromIndex:4].integerValue;
        if ([opened containsIndex:n]) [opened removeIndex:n];
        else [opened addIndex:n];
        BOOL end = at_the_end();
        write_from(n);
        // What was opened last is there to be seen.
        if (end && n + 1 >= shown_rows.count) chat_to_the_end();
        return;
    }
    static NSPopover *large;
    NSImage *i = [[NSImage alloc] initWithContentsOfFile:[what substringFromIndex:4]];
    if (!i) return;
    NSSize s = NSMakeSize(i.representations.firstObject.pixelsWide, i.representations.firstObject.pixelsHigh);
    CGFloat k = fmin(fmin(640 / s.width, 480 / s.height), 1);
    i.size = NSMakeSize(round(s.width * k), round(s.height * k));
    NSImageView *v = [NSImageView imageViewWithImage:i];
    v.frame = NSMakeRect(0, 0, i.size.width, i.size.height);
    [large close];
    large = [NSPopover new];
    large.behavior = NSPopoverBehaviorTransient;
    large.contentViewController = [NSViewController new];
    large.contentViewController.view = v;
    large.contentSize = i.size;
    [large showRelativeToRect:around ofView:chat preferredEdge:NSRectEdgeMinX];
}

@implementation Chat
// A click on something that opens. One can also start to select there, and then nothing opens.
- (void)mouseDown:(NSEvent *)e {
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    NSPoint q = NSMakePoint(p.x - self.textContainerOrigin.x, p.y - self.textContainerOrigin.y);
    NSString *what = nil;
    NSRect r = NSZeroRect;
    if (self.textStorage.length && e.clickCount == 1 && !(e.modifierFlags & NSEventModifierFlagShift)) {
        NSUInteger g = [self.layoutManager glyphIndexForPoint:q inTextContainer:self.textContainer], c = [self.layoutManager characterIndexForGlyphAtIndex:g];
        NSRange all;
        what = [self.textStorage attribute:OPENS atIndex:c longestEffectiveRange:&all inRange:NSMakeRange(0, self.textStorage.length)];
        if (what) {
            r = [self.layoutManager boundingRectForGlyphRange:[self.layoutManager glyphRangeForCharacterRange:all actualCharacterRange:NULL] inTextContainer:self.textContainer];
            if (!NSPointInRect(q, NSInsetRect(r, -4, -3))) what = nil;
        }
    }
    [super mouseDown:e];
    if (!what) return;
    if (self.selectedRange.length > 1) return;
    self.selectedRange = NSMakeRange(self.selectedRange.location, 0);
    pressed(what, NSOffsetRect(r, self.textContainerOrigin.x, self.textContainerOrigin.y));
}
// Writing begins wherever one is in the panel.
- (void)keyDown:(NSEvent *)e {
    unichar c = e.characters.length ? [e.characters characterAtIndex:0] : 0;
    if (c == 27) [self.window makeFirstResponder:canvas];
    else if (c >= 32 && c != 127 && !(c >= 0xF700 && c <= 0xF8FF) && !(e.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl))) {
        start_message();
        [self.window.firstResponder keyDown:e];
    } else [super keyDown:e];
}
- (void)cancelOperation:(id)_ { [self.window makeFirstResponder:canvas]; }
// Only the words.
- (NSArray<NSPasteboardType> *)writablePasteboardTypes { return @[NSPasteboardTypeString]; }
- (BOOL)writeSelectionToPasteboard:(NSPasteboard *)p type:(NSPasteboardType)t {
    if (![t isEqual:NSPasteboardTypeString]) return NO;
    NSMutableArray *parts = [NSMutableArray new];
    for (NSValue *v in self.selectedRanges) [parts addObject:[self.string substringWithRange:v.rangeValue]];
    NSString *s = [parts componentsJoinedByString:@"\n"];
    for (NSString *x in @[@"\u00a0\u00a0\ufffc", @"\ufffc\t", @"\ufffc"]) s = [s stringByReplacingOccurrencesOfString:x withString:@""];
    s = [[s stringByReplacingOccurrencesOfString:@"•\t" withString:@"- "] stringByReplacingOccurrencesOfString:@"\t" withString:@" "];
    return [p setString:[s stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet] forType:t];
}
@end

NSScrollView *build_chat(NSView *picture, CGFloat width) {
    canvas = picture;
    across = width;
    starts = [NSMutableArray new];
    opened = [NSMutableIndexSet new];
    shown_rows = @[];
    NSTextStorage *t = [NSTextStorage new];
    Papers *m = [Papers new];
    [t addLayoutManager:m];
    NSTextContainer *c = [[NSTextContainer alloc] initWithSize:NSMakeSize(across, CGFLOAT_MAX)];
    c.lineFragmentPadding = SIDE;
    c.widthTracksTextView = YES;
    [m addTextContainer:c];
    chat = [[Chat alloc] initWithFrame:NSMakeRect(0, 0, across, 10) textContainer:c];
    chat.editable = NO;
    chat.selectable = YES;
    chat.drawsBackground = NO;
    chat.textContainerInset = NSMakeSize(0, 2);
    // A small empty line on top: what is drawn behind the first one would be cut off otherwise.
    [t setAttributedString:[[NSAttributedString alloc] initWithString:@"\n" attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:8]}]];
    chat.verticallyResizable = YES;
    chat.horizontallyResizable = NO;
    chat.maxSize = NSMakeSize(across, CGFLOAT_MAX);
    chat.autoresizingMask = NSViewWidthSizable;
    chat.accessibilityLabel = @"Conversation";
    [chat unregisterDraggedTypes];
    scroll = [NSScrollView new];
    scroll.drawsBackground = NO;
    scroll.hasVerticalScroller = YES;
    scroll.scrollerStyle = NSScrollerStyleOverlay;
    scroll.automaticallyAdjustsContentInsets = NO;
    scroll.documentView = chat;
    [scroll setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
    return scroll;
}
