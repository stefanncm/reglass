// Reglass, Phase 2: bars with choices.
//
// iOS 27 has two kinds. Inside a page (Weather's conditions) it is iOS 17's own bar, only as round as
// it can be. Floating over the page (Years, Months, All in Photos) it is glass, with a dark pill.
// iOS draws both with numbers it asks its own classes for: only those are answered differently, so
// touches, dragging, VoiceOver and telling the app stay iOS's.
#import "RGShared.h"
#import <objc/runtime.h>

static BOOL On(void) { return RG.enabled && RG.appOn && RG.controls; }
static void Safe(void (^work)(void)) { RGGuardWorking(); @try { work(); } @catch (NSException *e) { NSLog(@"[Reglass] %@", e); } }

@interface UISegmentedControl (RGNumbers)
+ (double)_defaultHeightForTraitCollection:(UITraitCollection *)t size:(int)size;
@end

// ------------------------------------------------------------ inside a page ---

static double HalfHeight(Class c, UITraitCollection *t, int size, double old) {
    if (![c respondsToSelector:@selector(_defaultHeightForTraitCollection:size:)]) return old;
    double h = [c _defaultHeightForTraitCollection:t size:size];
    return h > 18 && h < 70 ? h / 2 : old;
}

%group Pages
%hook UISegmentedControl
+ (double)_cornerRadiusForTraitCollection:(UITraitCollection *)t size:(int)size {
    double old = %orig;
    return On() && old > 0 ? MAX(HalfHeight(self, t, size, old), old) : old;
}
+ (double)_sectionIndicatorInsetForTraitCollection:(UITraitCollection *)t size:(int)size {
    double old = %orig;
    return On() && old > .5 && old < 3.5 ? 3.5 : old;
}
- (void)layoutSubviews {
    %orig;
    // An app's bar may be lower than iOS's: never rounder than a half circle.
    CGFloat half = self.bounds.size.height / 2;
    if (On() && half > 5 && self.layer.cornerRadius > half + .1) self.layer.cornerRadius = half;
}
%end
%end

// ------------------------------------------------------- floating in Photos ---

static const CGFloat kBarH = 48, kBarMargin = 21;   // high; from the edge of the screen, like the tab bar
static char kGlassKey, kEffectKey, kDoneKey;
static NSHashTable<UIView *> *gBars;

static id Part(id o, const char *name, Class c) {
    Ivar i = o ? class_getInstanceVariable(object_getClass(o), name) : NULL;
    id v = i ? object_getIvar(o, i) : nil;
    return [v isKindOfClass:c] ? v : nil;
}

static UIColor *Pill(void) {
    static UIColor *c;
    if (!c) c = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        return [UIColor colorWithWhite:0 alpha:t.userInterfaceStyle == UIUserInterfaceStyleDark ? .75 : .058];
    }];
    return c;
}

static BOOL Floating(UIView *s) {
    static Class c; if (!c) c = NSClassFromString(@"_PXCuratedLibraryZoomLevelSegmentedControl");
    return c && [s isKindOfClass:c];
}

static NSDictionary *Plain(NSDictionary *a, UIControlState s) {
    NSMutableDictionary *d = a ? [a mutableCopy] : [NSMutableDictionary new];
    d[NSForegroundColorAttributeName] = s & UIControlStateDisabled ? UIColor.tertiaryLabelColor : UIColor.labelColor;
    return d;
}

// GlassKit 27 draws an edge of its own around every blur with round corners (see RGMenus.x).
static void NoOtherEdge(CALayer *l, int depth) {
    for (CALayer *k in l.sublayers) {
        if ([k.name hasPrefix:@"GK27"]) { if (k.opacity > 0) k.opacity = 0; }
        else if (depth > 0) NoOtherEdge(k, depth - 1);
    }
}

// The old background: nothing of it is seen, whatever Photos sets again.
static void NoBlur(UIView *bar, UIVisualEffectView *blur) {
    if (blur.effect) {
        objc_setAssociatedObject(bar, &kEffectKey, blur.effect, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        blur.effect = nil;
    }
    if (blur.backgroundColor && ![blur.backgroundColor isEqual:UIColor.clearColor]) blur.backgroundColor = UIColor.clearColor;
    if (blur.layer.borderWidth > 0) blur.layer.borderWidth = 0;
    NoOtherEdge(bar.layer, 3);
}

static void DressBar(UIView *bar) {
    UIVisualEffectView *blur = Part(bar, "_backgroundEffectView", UIVisualEffectView.class);
    UISegmentedControl *seg = Part(bar, "_segmentedControl", UISegmentedControl.class);
    RGGlassView *g = objc_getAssociatedObject(bar, &kGlassKey);
    CGRect b = bar.bounds;
    if (!On() || !blur || !seg || ![blur isDescendantOfView:bar] || ![seg isDescendantOfView:bar] || b.size.width < 100 || b.size.height < 30 || b.size.height > 80) {
        if (!g) return;
        [g removeFromSuperview];
        objc_setAssociatedObject(bar, &kGlassKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        id old = objc_getAssociatedObject(bar, &kEffectKey);
        if (old && !blur.effect) blur.effect = old;
        return;
    }
    [UIView performWithoutAnimation:^{
        RGGlassView *glass = g;
        if (!glass) {
            glass = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
            objc_setAssociatedObject(bar, &kGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (glass.superview != bar) [bar insertSubview:glass atIndex:0];
        else if (bar.subviews.firstObject != glass) [bar sendSubviewToBack:glass];
        // As wide as the tab bar below it, unless Photos gave the choices widths of their own.
        CGRect r = b;
        BOOL fixed = NO;
        for (NSUInteger i = 0; i < seg.numberOfSegments; i++) if ([seg widthForSegmentAtIndex:i] > 0) fixed = YES;
        CGFloat room = bar.window ? bar.window.bounds.size.width - 2 * kBarMargin : 0;
        BOOL placed = seg.translatesAutoresizingMaskIntoConstraints;
        if (placed && !fixed && room > 200 && b.size.width > room && b.size.width < room + 30) r = CGRectInset(b, (b.size.width - room) / 2, 0);
        if (!CGRectEqualToRect(glass.frame, r)) glass.frame = r;
        CGRect f = seg.superview == bar ? r : [seg.superview convertRect:r fromView:bar];
        if (placed && !CGRectEqualToRect(seg.frame, f)) seg.frame = f;
        NoBlur(bar, blur);
    }];
}

// What Photos chose before Reglass was asked is handed in once more: the two methods at the end put
// iOS 27's colours in.
static void FirstTime(UIView *bar) {
    if (!gBars) gBars = [NSHashTable weakObjectsHashTable];
    UISegmentedControl *seg = Part(bar, "_segmentedControl", UISegmentedControl.class);
    if (!On() || !Floating(seg) || objc_getAssociatedObject(seg, &kDoneKey)) return;
    objc_setAssociatedObject(seg, &kDoneKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);   // once: never round and round
    [gBars addObject:bar];
    seg.selectedSegmentTintColor = Pill();
    for (NSNumber *s in @[ @(UIControlStateNormal), @(UIControlStateSelected) ])
        [seg setTitleTextAttributes:[seg titleTextAttributesForState:s.unsignedIntegerValue] forState:s.unsignedIntegerValue];
}

%group Photos
%hook PXCuratedLibraryZoomLevelControl
- (CGSize)sizeThatFits:(CGSize)fits {
    CGSize z = %orig;
    if (On() && z.height > 30 && z.height < kBarH) z.height = kBarH;
    CGFloat room = UIScreen.mainScreen.bounds.size.width - 2 * kBarMargin;
    if (On() && z.width > room && z.width < room + 30) z.width = room;
    return z;
}
- (void)layoutSubviews { %orig; Safe(^{ FirstTime((UIView *)self); DressBar((UIView *)self); }); }
%end

%hook _PXCuratedLibraryZoomLevelSegmentedControl
+ (double)_cornerRadiusForTraitCollection:(UITraitCollection *)t size:(int)size { double old = %orig; return On() && old > 0 && old < kBarH / 2 ? kBarH / 2 : old; }
%end

%hook UISegmentedControl
- (void)setTitleTextAttributes:(NSDictionary *)a forState:(UIControlState)s { if (On() && Floating(self)) %orig(Plain(a, s), s); else %orig; }
- (void)setSelectedSegmentTintColor:(UIColor *)c { if (On() && Floating(self)) %orig(Pill()); else %orig; }
%end
%end

static void WatchBars(void) {
    CFRunLoopObserverRef o = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting, true, 1000007, ^(CFRunLoopObserverRef ob, CFRunLoopActivity a) {
        if (!gBars.count || !On()) return;
        for (UIView *bar in gBars.allObjects) {
            UIVisualEffectView *blur = Part(bar, "_backgroundEffectView", UIVisualEffectView.class);
            if (bar.window && blur && objc_getAssociatedObject(bar, &kGlassKey)) Safe(^{ [UIView performWithoutAnimation:^{ NoBlur(bar, blur); }]; });
        }
    });
    CFRunLoopAddObserver(CFRunLoopGetMain(), o, kCFRunLoopCommonModes);
    CFRelease(o);
}

// Another version of iOS may ask in another way: then these stay iOS's own.
static BOOL Asks(Class c, NSString *sel) {
    Method m = c ? class_getClassMethod(c, NSSelectorFromString(sel)) : NULL;
    if (!m || method_getNumberOfArguments(m) != 4) return NO;
    char back[8] = "", size[8] = "";
    method_getReturnType(m, back, sizeof back);
    method_getArgumentType(m, 3, size, sizeof size);
    return back[0] == 'd' && size[0] == 'i';
}

// Written by this class itself, not taken over from the one above it.
static BOOL Owns(Class c, NSString *sel) {
    SEL s = NSSelectorFromString(sel);
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    return m && m != class_getInstanceMethod(class_getSuperclass(c), s);
}

// Called while the app is loading: nothing here may ask UIKit anything.
void RGStartChoices(void) {
    NSString *radius = @"_cornerRadiusForTraitCollection:size:", *inset = @"_sectionIndicatorInsetForTraitCollection:size:";
    // (Not UISegmentedControl.class: that wakes UIKit up.)
    Class any = NSClassFromString(@"UISegmentedControl"), bar = NSClassFromString(@"PXCuratedLibraryZoomLevelControl"), seg = NSClassFromString(@"_PXCuratedLibraryZoomLevelSegmentedControl");
    if (Asks(any, radius) && Asks(any, inset) && Owns(any, @"layoutSubviews")) %init(Pages);
    if (class_getInstanceVariable(bar, "_segmentedControl") && class_getInstanceVariable(bar, "_backgroundEffectView") && Owns(bar, @"sizeThatFits:") && Owns(bar, @"layoutSubviews")
        && Asks(seg, radius) && Owns(object_getClass(seg), radius) && Owns(any, @"setTitleTextAttributes:forState:") && Owns(any, @"setSelectedSegmentTintColor:")) { %init(Photos); WatchBars(); }
}

void RGRefreshChoices(UIView *v) {
    if ([gBars containsObject:v]) [v setNeedsLayout];
}
