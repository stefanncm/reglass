// ReGlass, extra: "White Text Instead of Blue". Off unless switched on.
//
// Only how a text is shown changes, never the colour an app gave it or can read back. Kept blue: links,
// tabs, text that is only partly blue, and text on something bright, where white couldn't be read.
// Web pages and apps that draw their text themselves aren't reached.
#import "RGShared.h"
#import <objc/runtime.h>

static char kShownKey;
static BOOL gAsking;   // the label's own colour is wanted, not ours

static BOOL Blue(UIColor *c, UITraitCollection *t) {
    CGFloat h, s, b, a;
    return c && [[c resolvedColorWithTraitCollection:t] getHue:&h saturation:&s brightness:&b alpha:&a] && a > .05 && s > .3 && b > .3 && h > .53 && h < .68;
}

// Can it be read in white (black in light mode) where it stands?
static BOOL Readable(UIView *v) {
    static Class pivot; static BOOL asked;
    if (!asked) { asked = YES; pivot = NSClassFromString(@"YTPivotBarView"); }
    BOOL dark = v.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark, seen = NO;
    for (int i = 0; v && i < 14; i++, v = v.superview) {
        if ([v isKindOfClass:UITabBar.class] || (pivot && [v isKindOfClass:pivot])) return NO;
        CGFloat r, g, b, a;
        if (seen || !v.backgroundColor || ![[v.backgroundColor resolvedColorWithTraitCollection:v.traitCollection] getRed:&r green:&g blue:&b alpha:&a] || a < .5) continue;
        seen = YES;
        CGFloat light = .3 * r + .59 * g + .11 * b;
        if (dark ? light > .6 : light < .4) return NO;
    }
    return YES;
}

static BOOL Turns(UILabel *l) {
    if (!RG.enabled || !RG.appOn || !RG.whiteText) return NO;
    UITraitCollection *t = l.traitCollection;
    gAsking = YES;
    UIColor *c = nil; NSAttributedString *s = nil;
    @try { c = [l respondsToSelector:@selector(_textColorFollowsTintColor)] && ((BOOL (*)(id, SEL))[l methodForSelector:@selector(_textColorFollowsTintColor)])(l, @selector(_textColorFollowsTintColor)) ? l.tintColor : l.textColor; s = l.attributedText; }
    @finally { gAsking = NO; }
    __block BOOL all = s.length > 0, any = NO;
    [s enumerateAttributesInRange:NSMakeRange(0, s.length) options:0 usingBlock:^(NSDictionary *d, NSRange r, BOOL *stop) {
        if (d[NSLinkAttributeName]) { all = NO; any = YES; *stop = YES; return; }
        if (Blue(d[NSForegroundColorAttributeName] ?: c, t)) any = YES; else all = NO;
    }];
    return (any ? all : Blue(c, t)) && Readable(l);
}

static UIColor *Shown(UILabel *l) {
    objc_setAssociatedObject(l, &kShownKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return [UIColor.labelColor resolvedColorWithTraitCollection:l.traitCollection];
}

// Emoji and little pictures in a text have colours of their own.
static BOOL Pictures(NSString *s) {
    for (NSUInteger i = 0; i < s.length; i++) { unichar c = [s characterAtIndex:i]; if ((c >= 0xD800 && c <= 0xDFFF) || (c >= 0x2600 && c <= 0x27BF) || c == 0xFE0F || c == 0xFFFC) return YES; }
    return NO;
}

%group Text
%hook UILabel
- (id)currentTextColor {
    UIColor *c = %orig;
    if (gAsking || !NSThread.isMainThread || !Blue(c, self.traitCollection)) return c;
    return Turns(self) ? Shown(self) : c;
}
- (void)drawTextInRect:(CGRect)r {
    CGContextRef g = UIGraphicsGetCurrentContext();
    if (!g || !NSThread.isMainThread || !Turns(self) || Pictures(self.text)) { %orig; return; }
    // Whatever colour it was drawn with: the shapes of the letters stay, filled anew.
    CGContextSaveGState(g);
    CGContextBeginTransparencyLayer(g, NULL);
    %orig;
    CGContextSetBlendMode(g, kCGBlendModeSourceIn);
    CGContextSetFillColorWithColor(g, Shown(self).CGColor);
    CGContextFillRect(g, CGContextGetClipBoundingBox(g));
    CGContextEndTransparencyLayer(g);
    CGContextRestoreGState(g);
}
- (void)traitCollectionDidChange:(UITraitCollection *)old {
    %orig;
    if (objc_getAssociatedObject(self, &kShownKey) && old.userInterfaceStyle != self.traitCollection.userInterfaceStyle) [self setNeedsDisplay];
}
- (void)tintColorDidChange { %orig; if (objc_getAssociatedObject(self, &kShownKey)) [self setNeedsDisplay]; }
%end
%end

// A text in one colour is drawn without it; the layer adds the colour.
%group Multiply
%hook CALayer
- (void)setContentsMultiplyColor:(CGColorRef)c {
    UILabel *l = c && NSThread.isMainThread ? (UILabel *)self.delegate : nil;
    if ([l isKindOfClass:UILabel.class] && Blue([UIColor colorWithCGColor:c], l.traitCollection) && Turns(l)) { %orig(Shown(l).CGColor); return; }
    %orig;
}
%end
%end

// Called while the app is loading: nothing here may ask UIKit anything.
void RGStartText(void) {
    Class label = NSClassFromString(@"UILabel");
    if (!label || !class_getInstanceMethod(label, @selector(currentTextColor))) return;
    %init(Text);
    if (class_getInstanceMethod(NSClassFromString(@"CALayer"), @selector(setContentsMultiplyColor:))) %init(Multiply);
}
