// iOS's own blue, lighter: in the dark 92, 184, 255 as on the SE with iOS 27.0.1, in all apps. An app's own colours stay, light mode
// stays. Behind white words (a filled button) the old one stays too, white can't be read on the light one.
#import "RGShared.h"
#import <objc/runtime.h>

static CGColorRef sLight, sOld;
static BOOL Near(const CGFloat *c, CGFloat r, CGFloat g, CGFloat b) { return fabs(c[0] - r / 255) < .008 && fabs(c[1] - g / 255) < .008 && fabs(c[2] - b / 255) < .008; }
static const CGFloat *Parts(CGColorRef c) {
    if (!c || CGColorGetNumberOfComponents(c) != 4) return NULL;
    return CGColorGetPattern(c) ? NULL : CGColorGetComponents(c);
}
static BOOL OldBlue(CGColorRef c) { const CGFloat *k = Parts(c); return k && k[2] > .99 && (Near(k, 10, 132, 255) || Near(k, 64, 156, 255)); }   // the second: with Increase Contrast
static BOOL NewBlue(CGColorRef c) { const CGFloat *k = Parts(c); return k && k[2] > .99 && Near(k, 92, 184, 255); }
static UIColor *Lit(UIColor *c) {
    CGColorRef k = c.CGColor; if (!OldBlue(k)) return c;
    CGFloat a = CGColorGetAlpha(k); static UIColor *full; if (!full) full = [UIColor colorWithCGColor:sLight];
    return a > .999 ? full : [full colorWithAlphaComponent:a];
}

%group BlueKit
%hook UIDynamicSystemColor
- (UIColor *)_resolvedColorWithTraitCollection:(UITraitCollection *)t { UIColor *c = %orig; return c ? Lit(c) : c; }
%end
%hook UIDynamicCatalogSystemColor
- (UIColor *)_resolvedColorWithTraitCollection:(UITraitCollection *)t { UIColor *c = %orig; return c ? Lit(c) : c; }
%end
%hook CALayer
- (void)setBackgroundColor:(CGColorRef)c {
    if (c && NewBlue(c) && ![self.delegate isKindOfClass:RGGlassView.class] && ![((UIView *)self.delegate) isKindOfClass:NSClassFromString(@"RGBackdropView")]) {
        CGColorRef o = CGColorCreateCopyWithAlpha(sOld, CGColorGetAlpha(c)); %orig(o); CGColorRelease(o); return;
    }
    %orig;
}
%end
%end
// SwiftUI asks the same catalogue, without UIColor. For a wide screen the colours are in another colour space there, so they are
// compared after a conversion, once for each.
static BOOL WideBlue(id design, CGColorRef c) {
    static char kIs; NSNumber *is = objc_getAssociatedObject(design, &kIs); if (is) return is.boolValue;
    BOOL y = NO; CGColorSpaceRef s = CGColorSpaceCreateWithName(kCGColorSpaceExtendedSRGB); CGColorRef k = CGColorCreateCopyByMatchingToColorSpace(s, kCGRenderingIntentRelativeColorimetric, c, NULL); const CGFloat *v = Parts(k);
    if (v && v[3] > .999 && v[2] > .95) y = (v[0] < .12 && fabs(v[1] - 132 / 255.) < .02) || (fabs(v[0] - 64 / 255.) < .06 && fabs(v[1] - 156 / 255.) < .02);   // light mode's has .478 for green and stays
    CGColorRelease(k); CGColorSpaceRelease(s); objc_setAssociatedObject(design, &kIs, @(y), OBJC_ASSOCIATION_RETAIN_NONATOMIC); return y;
}
%group BlueCatalogue
%hook CUIDesignColor
- (CGColorRef)cgColor { CGColorRef c = %orig; return c && WideBlue(self, c) ? sLight : c; }
%end
%end

void RGStartBlue(void) {
    CGColorSpaceRef s = CGColorSpaceCreateWithName(kCGColorSpaceSRGB); CGFloat a[] = { 92 / 255., 184 / 255., 1, 1 }, b[] = { 10 / 255., 132 / 255., 1, 1 };
    sLight = CGColorCreate(s, a); sOld = CGColorCreate(s, b); CGColorSpaceRelease(s);
    SEL r = NSSelectorFromString(@"_resolvedColorWithTraitCollection:");
    if (![NSClassFromString(@"UIDynamicSystemColor") instancesRespondToSelector:r] || ![NSClassFromString(@"UIDynamicCatalogSystemColor") instancesRespondToSelector:r]) return;
    %init(BlueKit);
    Method m = class_getInstanceMethod(NSClassFromString(@"CUIDesignColor"), NSSelectorFromString(@"cgColor"));
    if (m && strstr(method_getTypeEncoding(m), "^{CGColor=}") == method_getTypeEncoding(m)) %init(BlueCatalogue);
}
