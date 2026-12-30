// Reglass, Phase 1: iOS 27's floating tab bars, glass bar buttons, toolbars, search fields and
// the strip under the title, in every app.
//
// Rules this file keeps: glass views never take touches; every bar can go back to iOS's own look
// at any time (settings, landscape); bars an app draws itself are left alone.
#import "RGShared.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <notify.h>
#import <sys/utsname.h>

static char kStateKey, kGlassKey, kStripKey, kFieldKey, kTintKey, kAllKey, kPlainKey, kPillKey, kTitleKey, kLowKey, kCrossKey, kInkKey, kWantKey, kPaintKey, kDullKey, kLooseKey, kHeadKey;

// What went wrong, for the diagnostics.
static NSMutableOrderedSet<NSString *> *gErrors;
static void Failed(NSException *e) {
    NSLog(@"[Reglass] %@", e);
    if (!gErrors) gErrors = [NSMutableOrderedSet new];
    if (gErrors.count < 12) [gErrors addObject:[NSString stringWithFormat:@"%@: %@", e.name, e.reason.length > 300 ? [e.reason substringToIndex:300] : e.reason]];
}
#define TRY(code) @try { code; } @catch (NSException *e) { Failed(e); }

// The brake. iOS lays a view out again whenever something in it changes, so a change made here on
// every pass would go round forever and freeze the app before it shows. Each view may be worked on
// a limited number of times before the app gets to breathe (one turn of its run loop); after that
// Reglass leaves the view alone for good.
static NSUInteger gTurn = 1;
static NSMutableArray<NSString *> *gBraked;   // for the diagnostics
static char kBrakeKey;

@interface RGBrake : NSObject { @public NSUInteger turn, count; BOOL off, busy; }
@end
@implementation RGBrake
@end

static void StartTurnCounter(void) {
    CFRunLoopObserverRef o = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopAfterWaiting | kCFRunLoopEntry, true, 0, ^(CFRunLoopObserverRef ob, CFRunLoopActivity a) { gTurn++; RGGuardTurn(); });
    CFRunLoopAddObserver(CFRunLoopGetMain(), o, kCFRunLoopCommonModes);
    CFRelease(o);
}

static void Work(UIView *v, void (^work)(void)) {
    RGBrake *b = objc_getAssociatedObject(v, &kBrakeKey);
    if (!b) objc_setAssociatedObject(v, &kBrakeKey, b = [RGBrake new], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (b->off || b->busy) return;
    if (b->turn != gTurn) { b->turn = gTurn; b->count = 0; }
    if (++b->count > 40) {
        b->off = YES;
        if (!gBraked) gBraked = [NSMutableArray new];
        [gBraked addObject:NSStringFromClass(v.class)];
        NSLog(@"[Reglass] stopped working on %@: it kept laying itself out", v.class);
        return;
    }
    RGGuardWorking();
    b->busy = YES;
    @try { work(); } @catch (NSException *e) { Failed(e); }
    b->busy = NO;
}

// Only real changes: setting the same value again can already make iOS lay out again.
static BOOL Same(CGFloat a, CGFloat b) { return fabs(a - b) < .25; }
static void Move(UIView *v, CGFloat x, CGFloat y) {
    CGAffineTransform t = v.transform;
    if (!Same(t.tx, x) || !Same(t.ty, y)) v.transform = CGAffineTransformMakeTranslation(x, y);
}
static void Place(UIView *v, CGRect f) {
    CGRect o = v.frame;
    if (!Same(o.origin.x, f.origin.x) || !Same(o.origin.y, f.origin.y) || !Same(o.size.width, f.size.width) || !Same(o.size.height, f.size.height)) v.frame = f;
}
static void Hide(UIView *v, BOOL hide) { if (v.hidden != hide) v.hidden = hide; }

// Takes a move away before iOS or the app places the view again. Placing a moved view by its frame
// builds the move into its position, and the next move would come on top of it.
static void Unmove(UIView *v) { if (v && !CGAffineTransformIsIdentity(v.transform)) [UIView performWithoutAnimation:^{ v.transform = CGAffineTransformIdentity; }]; }

static BOOL IsClass(id o, NSString *name) { Class c = NSClassFromString(name); return c && [o isKindOfClass:c]; }

static BOOL SameColour(UIColor *a, UIColor *b, UITraitCollection *t) {
    CGFloat p[4], q[4];
    if (!a || !b || ![[a resolvedColorWithTraitCollection:t] getRed:p green:p + 1 blue:p + 2 alpha:p + 3]
        || ![[b resolvedColorWithTraitCollection:t] getRed:q green:q + 1 blue:q + 2 alpha:q + 3]) return NO;
    for (int i = 0; i < 3; i++) if (fabs(p[i] - q[i]) > .02) return NO;
    return YES;
}

static BOOL Grey(UIColor *c, UITraitCollection *t) {
    CGFloat h, sat = 1, b, a = 0, w;
    c = [c resolvedColorWithTraitCollection:t];
    if (![c getHue:&h saturation:&sat brightness:&b alpha:&a]) return [c getWhite:&w alpha:&a];
    return sat < .2;
}

// iOS's own blue, in the dark: 92, 184, 255 on the SE with iOS 27.0.1. An app's own colour stays, and so does the blue in light mode.
static UIColor *SEBlue(void) { static UIColor *c; if (!c) c = [UIColor colorWithRed:92 / 255. green:184 / 255. blue:1 alpha:1]; return c; }
static BOOL PlainBlue(UIColor *c, UITraitCollection *t) {
    if (!c || t.userInterfaceStyle != UIUserInterfaceStyleDark) return NO;
    static NSArray<UIColor *> *all;   // in the dark, in light mode, and in the dark with more contrast
    if (!all) all = @[ [UIColor colorWithRed:10 / 255. green:132 / 255. blue:1 alpha:1], [UIColor colorWithRed:0 green:122 / 255. blue:1 alpha:1], [UIColor colorWithRed:64 / 255. green:156 / 255. blue:1 alpha:1], SEBlue() ];
    for (UIColor *k in all) if (SameColour(c, k, t)) return YES;
    return NO;
}
static UIColor *Lighter(UIColor *c, UITraitCollection *t) {
    if (!PlainBlue(c, t)) return c;
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *n) { return n.userInterfaceStyle == UIUserInterfaceStyleDark ? SEBlue() : [c resolvedColorWithTraitCollection:n]; }];
}

// An app's accent colour that is as dark (or as light) as what is behind it. The file picker takes the colour of the app that opened
// it: nearly black, also in the dark, and its buttons were empty glass. Any other grey says that a button can't be used.
static BOOL Unseen(UIColor *c, UIColor *app, UITraitCollection *t) {
    CGFloat w = 0, r, g, b, a = 0; UIColor *k = [c resolvedColorWithTraitCollection:t];
    if ([k getRed:&r green:&g blue:&b alpha:&a]) w = .3 * r + .59 * g + .11 * b; else if (![k getWhite:&w alpha:&a]) return NO;
    if (a < .9 || !SameColour(c, app, t)) return NO;
    return t.userInterfaceStyle == UIUserInterfaceStyleDark ? w < .3 : w > .85;
}

// The app's own accent colour or iOS's blue, which iOS 27 doesn't use on bars. Any other colour
// (a red Delete in a blue app) was picked for that one button and stays.
static BOOL Accent(UIColor *c, UIColor *app, UITraitCollection *t) {
    if (!c) return NO;
    if (Grey(c, t)) return Unseen(c, app, t);
    if (SameColour(c, app, t)) return YES;
    CGFloat h, s, b, a, H = 0, S, B, A;
    if (![[c resolvedColorWithTraitCollection:t] getHue:&h saturation:&s brightness:&b alpha:&a] || a < .05) return NO;
    [[app resolvedColorWithTraitCollection:t] getHue:&H saturation:&S brightness:&B alpha:&A];
    CGFloat d = fabs(h - H);
    return MIN(d, 1 - d) < .06 || (h > .54 && h < .66);
}

static UIView *Ancestor(UIView *v, Class c, int depth) {
    for (UIView *s = v.superview; s && depth-- > 0; s = s.superview) if ([s isKindOfClass:c]) return s;
    return nil;
}

// A bar with a colour or picture of the app's own (say, a green title bar) keeps its look.
static BOOL HasOwnColour(UIBarAppearance *a, UIColor *barTint, UIView *bar) {
    if (a.backgroundImage) return YES;
    UIColor *c = a.backgroundColor ?: barTint;
    if (!c) return NO;
    CGFloat h, s = 0, b = 0, al = 1;
    if (![[c resolvedColorWithTraitCollection:bar.traitCollection] getHue:&h saturation:&s brightness:&b alpha:&al]) return NO;
    return al > .3 && ((s > .25 && b > .2) || (RGIsDark(bar) ? b > .5 : b < .5));   // colourful, or light in dark mode, or dark in light mode
}

// The preview of a file (Files, Mail, Messages and others): its bars are solid, over a page that goes on
// under them. iOS 27 has only the buttons there.
static BOOL InPreview(UIView *bar) {
    static Class bg; if (!bg) bg = UINavigationController.class;
    UIResponder *n = bar;
    for (int i = 0; n && i < 14; i++, n = n.nextResponder) {
        if ([NSStringFromClass(n.class) hasPrefix:@"QL"]) return YES;
        if ([n isKindOfClass:bg] && [NSStringFromClass([((UINavigationController *)n).topViewController class]) hasPrefix:@"QL"]) return YES;
    }
    return NO;
}

// One photo in Photos. On iOS 27.0.1 (SE and 16 Pro Max) nothing but glass stands over it: the date has a piece of its own, and at
// the bottom what is between the first and the last button shares one.
// While the editor opens the bar still belongs to the photo, it only fades. Its buttons and the date jumped to where iOS has them (0.3.54).
static BOOL PhotoPage(UIViewController *c) {
    static Class e; if (!e) e = NSClassFromString(@"PUPhotoEditViewController");
    return IsClass(c, @"PUOneUpViewController") || (e && [c isKindOfClass:e]);
}
static BOOL InPhoto(UIView *bar) {
    if ([bar isKindOfClass:UIToolbar.class]) return IsClass(bar.superview, @"PUExtendedToolbar");
    static Class bg; if (!bg) bg = UINavigationController.class;
    UIResponder *n = bar;
    for (int i = 0; n && i < 14; i++, n = n.nextResponder) if ([n isKindOfClass:bg]) return PhotoPage(((UINavigationController *)n).topViewController);
    return [((UINavigationBar *)bar).delegate isKindOfClass:bg] && PhotoPage(((UINavigationController *)((UINavigationBar *)bar).delegate).topViewController);
}

// The page of Photos where the pictures to be shared are chosen. Only seen with the phone turned.
static BOOL HasChild(UIViewController *v, Class c, int depth) {
    if ([v isKindOfClass:c]) return YES;
    if (depth > 0) for (UIViewController *k in v.childViewControllers) if (HasChild(k, c, depth - 1)) return YES;
    return NO;
}
static BOOL Chooses(UIView *bar) {
    static Class c; if (!c) c = NSClassFromString(@"PUCarouselSharingViewController");
    if (!c || ![bar isKindOfClass:UINavigationBar.class] || bar.window.bounds.size.width < bar.window.bounds.size.height) return NO;
    UINavigationController *n = (UINavigationController *)((UINavigationBar *)bar).delegate; if (![n isKindOfClass:UINavigationController.class]) return NO;
    return HasChild(n.topViewController, c, 4);   // it is a part of the share sheet's own page there
}

static void HideBackground(UIView *bar, BOOL hide) {
    for (UIView *s in bar.subviews)
        if (IsClass(s, @"_UIBarBackground") && s.hidden != hide) s.hidden = hide;
}

// A photo in Photos has one toolbar inside another (PUExtendedToolbar, which holds the small pictures too). The inner one has the
// buttons, the strip is the outer one's.
// iOS shows it again by itself, for one when the "i" is pressed (seen on 17.3.1); so it is remembered on the strip that it stays away.
static char kAwayKey;
static void HideStrip(UIView *outer, BOOL hide) {
    for (UIView *k in outer.subviews) if (IsClass(k, @"_UIBarBackground")) { objc_setAssociatedObject(k, &kAwayKey, hide ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); if (k.hidden != hide) k.hidden = hide; }
}
static void HideOuter(UIView *bar, BOOL hide) { if ([bar.superview isKindOfClass:UIToolbar.class]) HideStrip(bar.superview, hide); }

// ----------------------------------------------------------------- tab bar ---

// Measured on iOS 27.0.1, in points.
static const CGFloat kTabHeight = 62, kTabMargin = 21, kTabInset = 4, kTabBubble = 94, kTabLabelPad = 49.5;
static const CGFloat kMiniSize = 48, kMiniMargin = 28, kButtonHeight = 48;

@class RGTabSlide;
@interface RGTabState : NSObject
@property (nonatomic, strong) RGTabSlide *slide;
@property (nonatomic, strong) RGGlassView *glass;
@property (nonatomic, strong) UIView *bubble;      // behind the selected tab
@property (nonatomic, strong) UIControl *expand;   // takes the tap that brings a shrunk bar back
@property (nonatomic, strong) UIColor *oldTint;
@property (nonatomic, copy) NSArray<UIView *> *own;   // tabs the app drew over iOS's (Reddit)
@property (nonatomic) BOOL mini, on, setTint;
@property (nonatomic) NSInteger selected;
@end
@implementation RGTabState
@end

static RGTabState *TabState(UITabBar *b, BOOL create) {
    RGTabState *s = objc_getAssociatedObject(b, &kStateKey);
    if (!s && create) {
        s = [RGTabState new]; s.selected = -1;
        objc_setAssociatedObject(b, &kStateKey, s, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return s;
}

static BOOL OwnedBar(UITabBar *b) { return [(id)b.delegate isKindOfClass:UITabBarController.class]; }

// A bar an app put on the screen itself (Find My's tabs, Weather's toolbar) counts when it runs
// along the bottom of the screen; not above a keyboard or in a panel.
static BOOL AtBottom(UIView *b) {
    UIWindow *w = b.window;
    NSString *k = NSStringFromClass(w.class);
    if (!w || [k containsString:@"Keyboard"] || [k containsString:@"TextEffects"]) return NO;
    CGRect r = [b convertRect:b.bounds toView:w];
    CGFloat gap = w.bounds.size.height - CGRectGetMaxY(r);
    return r.size.width > w.bounds.size.width - 1 && gap > -1 && gap < w.safeAreaInsets.bottom + 1;
}

static BOOL ShouldFloat(UITabBar *b) {
    if (!RG.enabled || !RG.appOn || !RG.tabBars) return NO;
    if (!OwnedBar(b) && !AtBottom(b)) return NO;
    if (b.traitCollection.verticalSizeClass == UIUserInterfaceSizeClassCompact) return NO;   // landscape
    if (b.traitCollection.horizontalSizeClass == UIUserInterfaceSizeClassRegular) return NO;
    return !HasOwnColour(b.standardAppearance, b.barTintColor, b);
}

static CGRect TabRect(UITabBar *b, RGTabState *s, NSInteger n) {
    CGSize z = b.bounds.size;
    if (s.mini) return CGRectMake(kMiniMargin, z.height - kMiniMargin - kMiniSize, kMiniSize, kMiniSize);
    CGFloat w = MIN(z.width - 2 * kTabMargin, 2 * kTabInset + kTabBubble + 86 * MAX(n - 1, 0));
    return CGRectMake((z.width - w) / 2, z.height - kTabMargin - kTabHeight, w, kTabHeight);
}

static UILabel *FindLabel(UIView *v) {
    if ([v isKindOfClass:UILabel.class]) return (UILabel *)v;
    for (UIView *s in v.subviews) { UILabel *l = FindLabel(s); if (l) return l; }
    return nil;
}

// iOS 27.0.1 shrinks and grows it in .15 s without a bounce (measured frame by frame).
static void Shrink(void (^layout)(void)) {
    static const CGFloat fast = 2 * M_PI / .15;
    UISpringTimingParameters *t = [[UISpringTimingParameters alloc] initWithMass:1 stiffness:fast * fast damping:2 * fast initialVelocity:CGVectorMake(0, 0)];
    UIViewPropertyAnimator *a = [[UIViewPropertyAnimator alloc] initWithDuration:0 timingParameters:t];
    [a addAnimations:layout];
    [a startAnimation];
}

static void SetMini(UITabBar *b, BOOL mini) {
    RGTabState *s = TabState(b, NO);
    if (!s.on || s.mini == mini) return;
    s.mini = mini;
    [b setNeedsLayout];
    Shrink(^{ [b layoutIfNeeded]; RGChoicesSmall(mini); });
}

// iOS 27 shows the other tabs in black or white, not grey.
static UIBarAppearance *WhiteAppearance(UITabBarAppearance *a, UITraitCollection *t) {
    UITabBarAppearance *n = nil;
    for (NSString *k in @[ @"stackedLayoutAppearance", @"inlineLayoutAppearance", @"compactInlineLayoutAppearance" ]) {
        UITabBarItemStateAppearance *st = ((UITabBarItemAppearance *)[a valueForKey:k]).normal;
        UIColor *icon = st.iconColor, *title = st.titleTextAttributes[NSForegroundColorAttributeName];
        BOOL i = icon && Grey(icon, t) && !SameColour(icon, UIColor.labelColor, t), l = title && Grey(title, t) && !SameColour(title, UIColor.labelColor, t);
        if (!i && !l) continue;
        if (!n) n = [a copy];
        UITabBarItemStateAppearance *m = ((UITabBarItemAppearance *)[n valueForKey:k]).normal;
        if (i) m.iconColor = UIColor.labelColor;
        if (l) { NSMutableDictionary *d = [m.titleTextAttributes mutableCopy]; d[NSForegroundColorAttributeName] = UIColor.labelColor; m.titleTextAttributes = d; }
    }
    return n;
}

static void WhiteTabs(UITabBar *b, RGTabState *s) {
    UITraitCollection *t = b.traitCollection;
    UIColor *u = b.unselectedItemTintColor;
    if (!u || (Grey(u, t) && !SameColour(u, UIColor.labelColor, t))) {
        if (!s.setTint) { s.oldTint = u; s.setTint = YES; }
        b.unselectedItemTintColor = UIColor.labelColor;
    }
    UITabBarAppearance *a = (id)WhiteAppearance(b.standardAppearance, t), *e = b.scrollEdgeAppearance ? (id)WhiteAppearance(b.scrollEdgeAppearance, t) : nil;
    if (a) b.standardAppearance = a;
    if (e) b.scrollEdgeAppearance = e;
    for (UITabBarItem *i in b.items) {
        a = i.standardAppearance ? (id)WhiteAppearance(i.standardAppearance, t) : nil;
        e = i.scrollEdgeAppearance ? (id)WhiteAppearance(i.scrollEdgeAppearance, t) : nil;
        if (a) i.standardAppearance = a;
        if (e) i.scrollEdgeAppearance = e;
    }
}

static CGRect Glyphs(UIView *v, UIView *root, BOOL *text);

// Some apps leave iOS's tabs empty and draw their own over them: n views next to each other.
static NSArray<UIView *> *OwnTabs(UIView *v, UITabBar *b, NSInteger n, int depth) {
    NSMutableArray<UIView *> *kids = [NSMutableArray new];
    for (UIView *k in v.subviews) {
        if (k.hidden || k.alpha < .01 || [k isKindOfClass:RGGlassView.class] || IsClass(k, @"UITabBarButton") || IsClass(k, @"_UIBarBackground")) continue;
        BOOL text = NO;
        CGFloat w = k.bounds.size.width, h = k.bounds.size.height;
        if (w >= 20 && w < b.bounds.size.width / n * 1.3 && h >= 20 && h < 100 && !CGRectIsNull(Glyphs(k, k, &text))) [kids addObject:k];
    }
    if ((NSInteger)kids.count == n && n > 1) {
        [kids sortUsingComparator:^NSComparisonResult(UIView *x, UIView *y) { return [@(x.center.x) compare:@(y.center.x)]; }];
        CGFloat apart = kids[1].center.x - kids[0].center.x;   // side by side, evenly: a symbol and its label aren't tabs
        BOOL even = apart > 40;
        for (NSInteger i = 2; i < n; i++) if (fabs(kids[i].center.x - kids[i - 1].center.x - apart) > 12) even = NO;
        if (even) return kids;
    }
    if (depth > 0) for (UIView *k in v.subviews) {
        if (k.hidden || [k isKindOfClass:RGGlassView.class] || IsClass(k, @"UITabBarButton") || IsClass(k, @"_UIBarBackground")) continue;
        NSArray *a = OwnTabs(k, b, n, depth - 1);
        if (a) return a;
    }
    return nil;
}

// Photos and Music keep their tabs grey whatever the bar says, so the tabs themselves are asked too.
// A tab that was just picked gets the colour iOS wanted for its symbol in the meantime.
static char kAskedKey;
static BOOL gOurs;   // this colour is ours, not iOS's wish
static void AsAsked(UIView *v) {
    if (IsClass(v, @"UITabBarSwappableImageView")) { id c = objc_getAssociatedObject(v, &kAskedKey); if (c) v.tintColor = c == NSNull.null ? nil : c; }
    for (UIView *k in v.subviews) AsAsked(k);
}

// The colour of the selected tab: none of the others wears it. One that was selected can keep it (Photos).
static BOOL BarColour(UIView *v, UIColor *c) {
    UIView *b = v;
    for (int i = 0; b && i < 8 && ![b isKindOfClass:UITabBar.class]; i++) b = b.superview;
    return [b isKindOfClass:UITabBar.class] && (SameColour(c, b.tintColor, v.traitCollection) || (PlainBlue(b.tintColor, v.traitCollection) && SameColour(c, SEBlue(), v.traitCollection)));
}

// The selected tab in the SE's blue, or back in iOS's own.
static void BlueTab(UIView *v, UITraitCollection *t, BOOL on) {
    if (IsClass(v, @"UITabBarButtonLabel")) {
        UILabel *l = (UILabel *)v;
        if (on ? PlainBlue(l.textColor, t) : SameColour(l.textColor, SEBlue(), t)) l.textColor = on ? Lighter(l.textColor, t) : UIColor.systemBlueColor;
    } else if (IsClass(v, @"UITabBarSwappableImageView")) {
        if (on && PlainBlue(v.tintColor, t)) { gOurs = YES; v.tintColor = Lighter(v.tintColor, t); gOurs = NO; }
        else if (!on && SameColour(v.tintColor, SEBlue(), t)) { id c = objc_getAssociatedObject(v, &kAskedKey); gOurs = YES; v.tintColor = !c || c == NSNull.null ? nil : c; gOurs = NO; }
    }
    for (UIView *k in v.subviews) BlueTab(k, t, on);
}

static void WhiteTab(UIView *v, UITraitCollection *t, BOOL any) {
    if ([v isKindOfClass:UILabel.class]) {
        UILabel *l = (UILabel *)v;
        if ((any || IsClass(l, @"UITabBarButtonLabel")) && l.textColor && (Grey(l.textColor, t) || BarColour(l, l.textColor)) && !SameColour(l.textColor, UIColor.labelColor, t)) l.textColor = UIColor.labelColor;
    } else if (IsClass(v, @"UITabBarSwappableImageView")) {
        if ((Grey(v.tintColor, t) || BarColour(v, v.tintColor)) && !SameColour(v.tintColor, UIColor.labelColor, t)) { gOurs = YES; v.tintColor = UIColor.labelColor; gOurs = NO; }
    }
    // Over a page that shines through, iOS draws the tabs inside a "vibrant" effect, which is grey
    // whatever colour they have (Photos' Library).
    if ([v isKindOfClass:UIVisualEffectView.class] && ((UIVisualEffectView *)v).effect) ((UIVisualEffectView *)v).effect = nil;
    for (UIView *k in v.subviews) WhiteTab(k, t, any);
}

// ------------------------------------------- a finger that slides along the tabs ---

// iOS 27, measured on the SE: hold the bar and slide, the bubble stays under the finger and is as wide as the tab it is at. What is in it
// looks picked, cut off right at its edge. The bar gets lighter. The page changes only when the finger lets go; nothing is picked before.
// A short tap stays iOS's.
@interface RGTabSlide : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIView *bar;
@property (nonatomic, weak) RGGlassView *glass;
@property (nonatomic, weak) UIView *bubble;
@property (nonatomic, copy) NSArray<UIView *> *tabs;
@property (nonatomic, copy) NSArray<NSValue *> *places;   // where the bubble stands at each of them
@property (nonatomic) NSInteger selected;
@property (nonatomic) BOOL looks;   // iOS's own tabs: these can be shown as picked
@property (nonatomic, readonly) BOOL runs;
- (void)stop; - (void)drop;
@end
@interface RGPart : NSObject
@property (nonatomic, strong) UIView *real, *twin;
@property (nonatomic, strong) CAShapeLayer *hole;
@end
@implementation RGPart
@end

static UIImageView *Symbol(UIView *v) {
    if (IsClass(v, @"UITabBarSwappableImageView")) return (UIImageView *)v;
    for (UIView *k in v.subviews) { UIImageView *i = Symbol(k); if (i) return i; }
    return nil;
}
static void Picked(UIImageView *i, BOOL on) { SEL s = NSSelectorFromString(@"showAlternateImage:"); if ([i respondsToSelector:s]) ((void (*)(id, SEL, BOOL))objc_msgSend)(i, s, on); }
// What takes the tap in a tab: the tab itself, or a button in it (YouTube).
static UIControl *Taps(UIView *v, int depth) {
    if ([v isKindOfClass:UIControl.class] && ((UIControl *)v).allControlEvents & UIControlEventTouchUpInside) return (UIControl *)v;
    if (depth > 0) for (UIView *k in v.subviews) { UIControl *c = Taps(k, depth - 1); if (c) return c; }
    return nil;
}

@implementation RGTabSlide { CADisplayLink *_link; CGFloat _x, _to, _from; CFTimeInterval _last; NSInteger _at; BOOL _moved; UIView *_lit, *_window, *_shine; NSMutableArray<RGPart *> *_parts; UIImpactFeedbackGenerator *_tick; UILongPressGestureRecognizer *_hold; UIPanGestureRecognizer *_pan; }

- (void)setBar:(UIView *)bar {
    _bar = bar; if (_hold || !bar) return;
    _hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(held:)];
    _hold.minimumPressDuration = .17; _hold.allowableMovement = 10000; _hold.delegate = self;   // however far it has gone by then
    [bar addGestureRecognizer:_hold];
    // A fast slide is over before that time (0.3.40: 13 fast ones, 4 ticks where 26 belong, 3 did nothing): moving sideways begins at once.
    _pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(held:)];
    _pan.maximumNumberOfTouches = 1; _pan.delegate = self;
    [bar addGestureRecognizer:_pan];
}
- (void)ready {   // the motor needs a moment to wake up: from the first touch on
    if (!RG.tabTap) { _tick = nil; return; }
    _tick = [[UIImpactFeedbackGenerator alloc] initWithStyle:RG.tabTap == 1 ? UIImpactFeedbackStyleLight : RG.tabTap == 2 ? UIImpactFeedbackStyleMedium : UIImpactFeedbackStyleHeavy];
    [_tick prepare];
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)t { if (g == _hold && !self.runs) [self ready]; return YES; }
- (void)at:(NSInteger)k { if (k != _at) { _at = k; [_tick impactOccurred]; [_tick prepare]; } }
- (void)giveUp { for (UIGestureRecognizer *g in @[ _hold, _pan ]) { g.enabled = NO; g.enabled = YES; } }
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    UIView *b = self.bar; NSUInteger n = self.tabs.count;
    if (g == _pan) { CGPoint v = [_pan velocityInView:b]; if (self.runs || fabs(v.x) <= fabs(v.y)) return NO; }
    if (!b.window || n < 2 || self.places.count != n || self.bubble.alpha < .5 || self.selected < 0 || self.selected >= (NSInteger)n) return NO;
    if (!CGRectContainsPoint(CGRectInset(self.glass.frame, -6, -6), [g locationInView:b])) return NO;
    for (UIView *v in self.tabs) if (!v.window || !Taps(v, 3)) return NO;
    return YES;
}
// The apps' own long presses on a tab still work: when one begins, this one ends without picking anything.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)o { return g != _pan && ![o isKindOfClass:UIPanGestureRecognizer.class]; }
- (BOOL)theirs {
    NSMutableArray<UIView *> *all = [self.tabs mutableCopy]; for (UIView *v in self.tabs) { UIControl *c = Taps(v, 3); if (c && c != v) [all addObject:c]; } if (self.bar) [all addObject:self.bar];
    for (UIView *v in all) for (UIGestureRecognizer *g in v.gestureRecognizers) if (g != _hold && [g isKindOfClass:UILongPressGestureRecognizer.class] && (g.state == UIGestureRecognizerStateBegan || g.state == UIGestureRecognizerStateChanged)) return YES;
    return NO;
}
- (BOOL)runs { return _link != nil; }
- (CGFloat)middle:(NSInteger)i { return CGRectGetMidX(self.places[i].CGRectValue); }
- (NSInteger)nearest:(CGFloat)x { NSInteger k = 0; for (NSInteger i = 1; i < (NSInteger)self.places.count; i++) if (fabs([self middle:i] - x) < fabs([self middle:k] - x)) k = i; return k; }
- (CGRect)frameAt:(CGFloat)x {   // between two tabs its width is between theirs
    NSInteger n = self.places.count, i = 0; CGRect a = self.places[0].CGRectValue, z = self.places[n - 1].CGRectValue;
    x = MIN(MAX(x, CGRectGetMidX(a)), CGRectGetMidX(z));
    while (i < n - 2 && x > [self middle:i + 1]) i++;
    CGRect p = self.places[i].CGRectValue, q = self.places[i + 1].CGRectValue; CGFloat way = MAX(CGRectGetMidX(q) - CGRectGetMidX(p), 1), t = (x - CGRectGetMidX(p)) / way, w = p.size.width + (q.size.width - p.size.width) * t;
    return CGRectMake(x - w / 2, p.origin.y, w, p.size.height);
}

- (void)held:(UIGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateBegan) { TRY([self begin:[g locationInView:self.bar].x]) if (g == _pan) _moved = YES; }
    else if (!self.runs) return;
    else if (g.state == UIGestureRecognizerStateChanged) {
        _to = [g locationInView:self.bar].x; if (fabs(_to - _from) > 10) _moved = YES;
        [self at:[self nearest:_to]];
    } else if (g.state == UIGestureRecognizerStateEnded) TRY({ _to = [g locationInView:self.bar].x; [self at:[self nearest:_to]]; [self end:YES]; })
    else TRY([self end:NO])
}
- (void)begin:(CGFloat)x {
    if (self.runs) return;
    UIView *b = self.bar; _from = _to = x; _moved = NO; if (!_tick) [self ready];
    _at = self.selected; [self at:[self nearest:x]];   // it goes there from the tab that is picked: that is felt too
    _x = [self middle:self.selected];
    CALayer *now = self.bubble.layer.presentationLayer; if (now) _x = CGRectGetMidX(now.frame);
    _shine = [[UIView alloc] initWithFrame:self.glass.frame]; _shine.userInteractionEnabled = NO; _shine.layer.cornerRadius = _shine.bounds.size.height / 2; _shine.layer.cornerCurve = kCACornerCurveContinuous;
    _shine.backgroundColor = [UIColor colorWithWhite:1 alpha:b.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark ? .095 : .3]; _shine.alpha = 0;
    [b insertSubview:_shine aboveSubview:self.glass];
    [self.bubble.layer removeAllAnimations];
    if (self.looks) [self dress];
    [UIView animateWithDuration:.2 delay:0 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{ self->_shine.alpha = 1; self.bubble.alpha = .82; } completion:nil];
    _last = 0; _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(step:)]; _link.preferredFrameRateRange = CAFrameRateRangeMake(60, 120, 120);
    [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    [self put];
}
// A second set of symbols and names over the real ones, all as if picked, seen only inside the bubble; the real ones are cut out there.
- (void)dress {
    UIView *b = self.bar, *old = self.tabs[self.selected]; UITraitCollection *t = b.traitCollection;
    UIColor *is = FindLabel(old).textColor; if (!is) is = Symbol(old).tintColor ?: b.tintColor; is = [is resolvedColorWithTraitCollection:t];
    _parts = [NSMutableArray new]; _lit = [[UIView alloc] initWithFrame:b.bounds]; _lit.userInteractionEnabled = NO; _lit.accessibilityElementsHidden = YES;
    _window = [UIView new]; _window.backgroundColor = UIColor.blackColor; _window.layer.cornerCurve = self.bubble.layer.cornerCurve;
    SEL alt = NSSelectorFromString(@"_selectedImage");
    for (UIView *v in self.tabs) {
        UIImageView *i = Symbol(v); UILabel *l = FindLabel(v);
        if (i.image) {
            UIImage *m = [i respondsToSelector:alt] ? ((id (*)(id, SEL))objc_msgSend)(i, alt) : nil; if (![m isKindOfClass:UIImage.class]) m = i.image;
            UIImageView *c = [[UIImageView alloc] initWithImage:m]; c.contentMode = i.contentMode; c.preferredSymbolConfiguration = i.preferredSymbolConfiguration; c.tintColor = is; [self add:c for:i];
        }
        if (l.text.length && l.alpha > .01) {
            UILabel *c = [UILabel new]; c.attributedText = l.attributedText; c.font = l.font; c.textAlignment = l.textAlignment; c.numberOfLines = l.numberOfLines; c.lineBreakMode = l.lineBreakMode; c.adjustsFontSizeToFitWidth = l.adjustsFontSizeToFitWidth; c.minimumScaleFactor = l.minimumScaleFactor; c.textColor = is; [self add:c for:l];
        }
    }
    _lit.maskView = _window; [b addSubview:_lit];
    // The tab that is picked looks like the others now, where the bubble isn't.
    Picked(Symbol(old), NO); objc_setAssociatedObject(old, &kDullKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC); 
    UILabel *l = FindLabel(old); if (l) l.textColor = UIColor.labelColor;
    UIImageView *i = Symbol(old); if (i) { gOurs = YES; i.tintColor = UIColor.labelColor; gOurs = NO; }
}
- (void)add:(UIView *)c for:(UIView *)real {
    c.frame = [real convertRect:real.bounds toView:self.bar]; [_lit addSubview:c];
    RGPart *p = [RGPart new]; p.real = real; p.twin = c; p.hole = [CAShapeLayer layer]; p.hole.fillRule = kCAFillRuleEvenOdd; real.layer.mask = p.hole; [_parts addObject:p];
}
- (void)step:(CADisplayLink *)k {
    if (!self.bar.window) { [self end:NO]; return; }
    CFTimeInterval d = _last ? MIN(k.timestamp - _last, .05) : 1 / 120.; _last = k.timestamp;
    if (!_moved && [self theirs]) { [self giveUp]; [self end:NO]; return; }
    _x += (_to - _x) * (1 - exp(-d / .045)); TRY([self put]);
}
- (void)put {
    CGRect f = [self frameAt:_x]; CGFloat r = f.size.height / 2;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    [UIView performWithoutAnimation:^{ self.bubble.frame = f; self->_window.frame = f; self->_window.layer.cornerRadius = r; }];
    for (RGPart *p in _parts) {
        CGRect b = p.real.bounds, h = [p.real convertRect:f fromView:self.bar]; CGMutablePathRef c = CGPathCreateMutable();
        CGPathAddRect(c, NULL, CGRectInset(b, -20, -20));
        CGRect in = CGRectIntersection(h, CGRectInset(b, -20 - r, -20 - r));
        if (!CGRectIsEmpty(in)) CGPathAddPath(c, NULL, [UIBezierPath bezierPathWithRoundedRect:h cornerRadius:r].CGPath);
        p.hole.frame = b; p.hole.bounds = b; p.hole.path = c; CGPathRelease(c);
        CGRect at = [p.real convertRect:b toView:self.bar]; if (!CGRectEqualToRect(p.twin.frame, at)) p.twin.frame = at;
    }
    [CATransaction commit];
}
- (void)end:(BOOL)pick {
    if (!self.runs) return;
    [_link invalidate]; _link = nil;
    NSInteger to = pick ? _at : self.selected; if (to < 0 || to >= (NSInteger)self.tabs.count) to = self.selected;
    for (RGPart *p in _parts) if (p.real.layer.mask == p.hole) p.real.layer.mask = nil;
    _parts = nil; [_lit removeFromSuperview]; _lit = nil; _window = nil;   // the tick stays: let go of now, the last one could be lost
    if (self.looks && self.selected >= 0 && self.selected < (NSInteger)self.tabs.count) {   // as it was; iOS changes it itself if another one is picked now
        UIView *old = self.tabs[self.selected]; objc_setAssociatedObject(old, &kDullKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); Picked(Symbol(old), YES); AsAsked(old);
        UILabel *l = FindLabel(old); SEL again = NSSelectorFromString(@"_updateToMatchCurrentState"); if ([old respondsToSelector:again]) ((void (*)(id, SEL))objc_msgSend)(old, again); else l.textColor = self.bar.tintColor;
        BlueTab(old, self.bar.traitCollection, YES);
    }
    UIView *shine = _shine; _shine = nil;
    [UIView animateWithDuration:.25 delay:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{ shine.alpha = 0; } completion:^(BOOL done) { [shine removeFromSuperview]; }];
    if (pick && (to != self.selected || !_moved)) {   // held without sliding: the same as a tap
        UIControl *c = Taps(self.tabs[to], 3);
        if (c.allControlEvents & UIControlEventTouchDown) [c sendActionsForControlEvents:UIControlEventTouchDown];
        [c sendActionsForControlEvents:UIControlEventTouchUpInside];
    }
    // To the tab that is picked now; an app may have said no, and then it goes back.
    CGRect now = self.bubble.frame;
    [self.bar setNeedsLayout]; [self.bar layoutIfNeeded];
    NSInteger is = self.selected; if (is < 0 || is >= (NSInteger)self.places.count) return;
    CGRect f = self.places[is].CGRectValue; UIView *bubble = self.bubble;
    [UIView performWithoutAnimation:^{ [bubble.layer removeAllAnimations]; bubble.frame = now; bubble.alpha = .82; }];   // the layout has put it there at once
    [UIView animateWithDuration:.42 delay:0 usingSpringWithDamping:.78 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{ bubble.frame = f; bubble.alpha = 1; } completion:nil];
}
- (void)drop { for (UIGestureRecognizer *g in _hold ? @[ _hold, _pan ] : @[]) [g.view removeGestureRecognizer:g]; _hold = nil; _pan = nil; }
- (void)stop { if (self.runs) { [self giveUp]; TRY([self end:NO]); } self.tabs = nil; self.places = nil; }
@end

static void Slides(RGTabSlide *l, UIView *bar, RGGlassView *glass, UIView *bubble, NSArray<UIView *> *tabs, NSArray<NSValue *> *places, NSInteger selected, BOOL looks) {
    if (l.runs) { if (l.tabs.count != tabs.count) { [l stop]; } else { l.selected = selected; l.places = places; return; } }
    l.glass = glass; l.bubble = bubble; l.tabs = tabs; l.places = places; l.selected = selected; l.looks = looks; l.bar = bar;
}

static char kCellKey;
static void ResetTabBar(UITabBar *b, RGTabState *s) {
    if (!s.on) return;
    [s.slide stop];
    if (s.mini) RGChoicesSmall(NO);
    s.on = s.mini = NO; s.selected = -1;
    [s.glass removeFromSuperview]; [s.bubble removeFromSuperview]; [s.expand removeFromSuperview];
    HideBackground(b, NO);
    if (s.setTint) { b.unselectedItemTintColor = s.oldTint; s.oldTint = nil; s.setTint = NO; }
    for (UIView *v in s.own) Unmove(v);
    s.own = nil;
    for (UIView *v in b.subviews) if (IsClass(v, @"UITabBarButton")) {
        v.alpha = 1; v.transform = CGAffineTransformIdentity; FindLabel(v).alpha = 1;
        BlueTab(v, b.traitCollection, NO);
        objc_setAssociatedObject(v, &kWantKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(v, &kCellKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(v, &kDullKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [b setNeedsLayout];   // iOS's own places again
}

// The tabs from left to right. As the app lists them: while the bar is small they all stand on one spot, and from where they are
// they came back in another order (Sileo, 0.3.16). Should iOS not say which button belongs to which tab: from where they are, or
// as they were when that could still be told.
static void Order(UITabBar *b, NSMutableArray<UIView *> *buttons) {
    static char kRank;
    NSMapTable<UIView *, NSNumber *> *rank = [NSMapTable weakToStrongObjectsMapTable];
    BOOL back = b.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    NSInteger i = 0;
    for (UITabBarItem *t in b.items) {
        id v = nil; @try { v = [t respondsToSelector:NSSelectorFromString(@"view")] ? [t valueForKey:@"view"] : nil; } @catch (NSException *e) {}
        if ([v isKindOfClass:UIView.class] && [buttons containsObject:v]) [rank setObject:@(back ? -i : i) forKey:v];
        i++;
    }
    if (rank.count != buttons.count) {
        [buttons sortUsingComparator:^NSComparisonResult(UIView *x, UIView *y) { return [@(x.center.x) compare:@(y.center.x)]; }];
        BOOL apart = YES;
        for (NSUInteger k = 1; k < buttons.count; k++) if (buttons[k].center.x - buttons[k - 1].center.x < 12) apart = NO;
        NSMapTable *was = objc_getAssociatedObject(b, &kRank);
        BOOL all = was != nil; for (UIView *v in buttons) if (![was objectForKey:v]) all = NO;
        if (apart || !all) {
            if (!apart) return;
            [rank removeAllObjects];
            for (NSUInteger k = 0; k < buttons.count; k++) [rank setObject:@(k) forKey:buttons[k]];
        } else rank = was;
    }
    objc_setAssociatedObject(b, &kRank, rank, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [buttons sortUsingComparator:^NSComparisonResult(UIView *x, UIView *y) { return [[rank objectForKey:x] compare:[rank objectForKey:y]]; }];
}

// Runs after iOS has laid the bar out.
static void LayoutTabBar(UITabBar *b) {
    RGTabState *s = TabState(b, NO);
    if (!ShouldFloat(b)) { if (s) ResetTabBar(b, s); return; }
    NSMutableArray<UIView *> *buttons = [NSMutableArray new];
    BOOL extra = NO;   // say, a big round button in the middle: such a bar is left alone
    for (UIView *v in b.subviews) {
        if (IsClass(v, @"UITabBarButton")) { if (!v.hidden) [buttons addObject:v]; }
        else if ([v isKindOfClass:UIControl.class] && v != s.expand && !v.hidden && v.alpha > .01 && v.bounds.size.width > 20) extra = YES;
    }
    NSInteger n = buttons.count;
    if (n < 1 || extra || b.bounds.size.width < 200 || b.bounds.size.height < kTabHeight + kTabMargin - 1) { if (s) ResetTabBar(b, s); return; }
    Order(b, buttons);

    // Has the app drawn its own tabs over iOS's?
    BOOL empty = YES;
    for (UIView *v in buttons) { BOOL t = NO; if (!CGRectIsNull(Glyphs(v, v, &t))) empty = NO; }
    NSArray<UIView *> *own = s.slide.runs ? s.own : OwnTabs(b, b, n, 3);
    if (empty && !own) { if (s) ResetTabBar(b, s); return; }   // nothing here that could be moved onto glass

    s = TabState(b, YES);
    s.own = own;
    if (own) s.mini = NO;
    if (!s.glass) {
        s.glass = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
        s.bubble = [UIView new];
        s.bubble.userInteractionEnabled = NO;
        s.bubble.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
            return [UIColor colorWithWhite:0 alpha:t.userInterfaceStyle == UIUserInterfaceStyleDark ? .75 : .058];
        }];
        s.expand = [RGCircle new];
        s.expand.accessibilityLabel = @"Show tab bar";
        __weak UITabBar *weakBar = b;
        [s.expand addAction:[UIAction actionWithHandler:^(UIAction *a) { UITabBar *bar = weakBar; if (bar) SetMini(bar, NO); }]
           forControlEvents:UIControlEventTouchUpInside];
    }
    BOOL first = !s.on;
    s.on = YES;
    if (s.glass.superview != b) [b insertSubview:s.glass atIndex:0];
    if (s.bubble.superview != b) [b insertSubview:s.bubble aboveSubview:s.glass];
    if (s.expand.superview != b) [b addSubview:s.expand];
    HideBackground(b, YES);
    WhiteTabs(b, s);

    // The selected tab, counted from the left.
    NSInteger sel = -1;
    if (b.selectedItem && (NSInteger)b.items.count == n) {
        NSUInteger i = [b.items indexOfObjectIdenticalTo:b.selectedItem];
        if (i != NSNotFound) sel = b.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft ? n - 1 - (NSInteger)i : (NSInteger)i;
    }

    CGRect r = TabRect(b, s, n);
    // Centres: the first and last bubble sit against the ends; between them the tabs are spread
    // evenly, or, if a label is long, with equal gaps between the labels.
    CGFloat full = s.mini ? 0 : r.size.width, bubble = MIN(kTabBubble, (full - 2 * kTabInset + 17 * (n - 1)) / n);
    CGFloat label[n], width[n], centre[n], labels = 0; BOOL longLabel = NO;
    for (NSInteger i = 0; i < n; i++) {
        label[i] = FindLabel(buttons[i]).intrinsicContentSize.width;
        width[i] = MAX(bubble, MIN(label[i] + (n < 5 ? kTabLabelPad : 20), full / 2));
        if (width[i] > bubble + .5) longLabel = YES;
        labels += (i == 0 || i == n - 1) ? label[i] / 2 : label[i];
    }
    if (!s.mini) {
        centre[0] = CGRectGetMinX(r) + kTabInset + width[0] / 2;
        centre[n - 1] = n > 1 ? CGRectGetMaxX(r) - kTabInset - width[n - 1] / 2 : CGRectGetMidX(r);
        CGFloat span = centre[n - 1] - centre[0], gap = n > 1 ? (span - labels) / (n - 1) : 0;
        for (NSInteger i = 1; i < n - 1; i++)
            centre[i] = longLabel ? centre[i - 1] + label[i - 1] / 2 + gap + label[i] / 2 : centre[0] + span * i / (n - 1);
    }

    void (^place)(void) = ^{ Place(s.glass, r); };
    if (first) [UIView performWithoutAnimation:^{ place(); [s.glass layoutIfNeeded]; }]; else { place(); [s.glass layoutIfNeeded]; }

    BOOL moved = NO;
    for (NSInteger i = 0; i < n; i++) {
        UIView *v = buttons[i];
        CGRect f;
        if (s.mini) {
            // Only the selected tab's symbol stays, in the middle of the circle.
            CGFloat w = MAX(kMiniSize, label[i] + 8);
            f = CGRectMake(CGRectGetMidX(r) - w / 2, CGRectGetMinY(r) + 6, w, kButtonHeight);
        } else {
            CGFloat left = i ? (centre[i] - centre[i - 1]) / 2 : width[i] / 2, right = i < n - 1 ? (centre[i + 1] - centre[i]) / 2 : width[i] / 2;
            CGFloat half = MIN(left, right);
            f = CGRectMake(centre[i] - half, CGRectGetMinY(r) + kTabInset, 2 * half, kButtonHeight);
        }
        NSValue *before = objc_getAssociatedObject(v, &kWantKey);
        if (!before || fabs(before.CGRectValue.origin.x - f.origin.x) > .5 || fabs(before.CGRectValue.size.width - f.size.width) > .5) moved = YES;
        objc_setAssociatedObject(v, &kWantKey, [NSValue valueWithCGRect:f], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        // Where it takes touches: halfway to its neighbours, the outer ones to the end of the glass and a little beyond.
        if (s.mini) objc_setAssociatedObject(v, &kCellKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        else {
            CGFloat a = i ? (centre[i - 1] + centre[i]) / 2 : CGRectGetMinX(r) - 6, e = i < n - 1 ? (centre[i] + centre[i + 1]) / 2 : CGRectGetMaxX(r) + 6;
            objc_setAssociatedObject(v, &kCellKey, [NSValue valueWithCGRect:CGRectMake(a, CGRectGetMinY(r) - 6, e - a, r.size.height + 12)], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        Place(v, f);
        if (s.own) {
            UIView *k = s.own[i]; BOOL t = NO;
            CGRect g = Glyphs(k, k, &t);
            CGPoint at = [k.superview convertPoint:CGPointMake(k.center.x - k.bounds.size.width / 2 + CGRectGetMidX(g), k.center.y - k.bounds.size.height / 2 + CGRectGetMidY(g)) toView:b];
            CGFloat dy = CGRectGetMidY(r) - at.y, right = centre[i] - at.x;
            [UIView performWithoutAnimation:^{ Move(k, right, fabs(dy) < 24 ? dy : 0); }];
            if (sel >= 0 && i != sel) WhiteTab(k, b.traitCollection, YES);
        }
        CGFloat al = !s.mini || i == MAX(sel, 0) ? 1 : 0, ll = s.mini ? 0 : 1;
        if (!Same(v.alpha * 100, al * 100)) v.alpha = al;
        UILabel *l = FindLabel(v);
        if (!Same(l.alpha * 100, ll * 100)) l.alpha = ll;
        BOOL dull = (sel >= 0 && i != sel) || (s.slide.runs && s.slide.looks);   // while a finger slides, only what is in the bubble looks picked
        BOOL wasDull = objc_getAssociatedObject(v, &kDullKey) != nil;
        objc_setAssociatedObject(v, &kDullKey, dull ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (dull) WhiteTab(v, b.traitCollection, NO);
        else if (wasDull) AsAsked(v);
        if (!dull) BlueTab(v, b.traitCollection, YES);
    }

    // The bubble glides to the tab that was picked.
    BOOL held = s.slide.runs;
    if (sel < 0 || s.mini) [s.slide stop];
    else {
        if (!s.slide) s.slide = [RGTabSlide new];
        NSMutableArray *places = [NSMutableArray new];
        for (NSInteger i = 0; i < n; i++) [places addObject:[NSValue valueWithCGRect:CGRectMake(centre[i] - width[i] / 2, CGRectGetMinY(r) + kTabInset, width[i], kTabHeight - 2 * kTabInset)]];
        Slides(s.slide, b, s.glass, s.bubble, buttons, places, sel, !s.own);
        if (held) s.selected = sel;   // it is under the finger
    }
    held = s.slide.runs;
    if (!held) s.bubble.alpha = sel >= 0 && !s.mini ? 1 : 0;
    if (sel >= 0 && !s.mini && !held) {
        CGRect to = CGRectMake(centre[sel] - width[sel] / 2, CGRectGetMinY(r) + kTabInset, width[sel], kTabHeight - 2 * kTabInset);
        BOOL moved = s.selected >= 0 && s.selected != sel && b.window;
        s.selected = sel;
        s.bubble.layer.cornerRadius = to.size.height / 2;
        if (moved) [UIView animateWithDuration:.42 delay:0 usingSpringWithDamping:.78 initialSpringVelocity:0
                                       options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                                    animations:^{ s.bubble.frame = to; } completion:nil];
        else if (first) [UIView performWithoutAnimation:^{ s.bubble.frame = to; }];
        else if (!s.bubble.layer.animationKeys.count) s.bubble.frame = to;
    }
    Place(s.expand, r);
    Hide(s.expand, !s.mini);
    // iOS works out where each tab takes touches from where they stood when its layout began. For a bar that has just grown back that
    // was one single spot: the first and the last tab got everything, those between them nothing, until a tab was picked (0.3.26).
    // So once more, now that they are in their places; the second time nothing moves.
    if (moved) { __weak UITabBar *me = b; dispatch_async(dispatch_get_main_queue(), ^{ [me setNeedsLayout]; }); }
}

static UIColor *NotGrey(UIView *v, UIColor *c) {
    UIView *b = v.superview;
    for (int i = 0; b && i < 4 && !IsClass(b, @"UITabBarButton"); i++) b = b.superview;
    // No colour of its own means the bar's: iOS does that to every symbol while a submenu opens, and the
    // tabs that aren't selected turned blue.
    if (!b || !objc_getAssociatedObject(b, &kDullKey) || (c && !Grey(c, v.traitCollection) && !(IsClass(v, @"UITabBarSwappableImageView") && BarColour(v, c)))) return c;
    return UIColor.labelColor;
}
// The same for the picked tab, when iOS colours it once more after the layout. Its symbol often has no colour of its own: the bar's.
static UIColor *TabColour(UIView *v, UIColor *c) {
    UIColor *k = NotGrey(v, c); UIView *b = v.superview;
    if (k != c) return k;
    for (int i = 0; b && i < 8 && ![b isKindOfClass:UITabBar.class]; i++) b = b.superview;
    if (![b isKindOfClass:UITabBar.class] || !TabState((UITabBar *)b, NO).on) return c;
    UIColor *is = c ?: IsClass(v, @"UITabBarSwappableImageView") ? b.tintColor : nil;
    return PlainBlue(is, v.traitCollection) ? Lighter(is, v.traitCollection) : c;
}

%group TabBars
%hook UITabBar
// Not layoutSubviews: apps with their own kind of tab bar do their layout there, after iOS's.
- (void)layoutSublayersOfLayer:(CALayer *)layer {
    if (layer == self.layer) for (UIView *v in TabState(self, NO).own) Unmove(v);
    %orig;
    if (layer == self.layer) Work(self, ^{ LayoutTabBar(self); });
}
- (CGSize)sizeThatFits:(CGSize)size {
    CGSize z = %orig;
    if (OwnedBar(self) && ShouldFloat(self)) z.height = MAX(z.height, kTabHeight + kTabMargin);
    return z;
}
// Content runs under a floating bar, so the bar has to count as see-through.
- (BOOL)isTranslucent { return ShouldFloat(self) ? YES : %orig; }
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)e {
    RGTabState *s = TabState(self, NO);
    if (!s.on) return %orig;
    return CGRectContainsPoint(CGRectInset(s.glass.frame, -6, -6), p);   // beside the glass, touches reach the app
}
- (void)setSelectedItem:(UITabBarItem *)item {
    BOOL other = item != self.selectedItem;   // some apps pick the same tab again on every layout
    %orig;
    if (other && TabState(self, NO).on) { SetMini(self, NO); [self setNeedsLayout]; }
}
- (void)traitCollectionDidChange:(UITraitCollection *)old { %orig; [self setNeedsLayout]; }
%end
// iOS colours the tabs again after the bar was laid out; a grey for a tab that isn't picked turns
// into white (or black) right there.
%hook UITabBarButtonLabel
- (void)setTextColor:(UIColor *)c { %orig(TabColour((UIView *)self, c)); }
%end
%hook UITabBarSwappableImageView
- (void)setTintColor:(UIColor *)c { if (!gOurs) objc_setAssociatedObject(self, &kAskedKey, c ?: (id)NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC); %orig(gOurs ? c : TabColour((UIView *)self, c)); }
%end
%hook UIVisualEffectView
- (void)setEffect:(UIVisualEffect *)e { %orig(e && IsClass(self.superview, @"UITabBarButton") && objc_getAssociatedObject(self.superview, &kDullKey) ? nil : e); }
%end
// Apps that place the tabs once more, later, would pull them off the glass.
%hook UITabBarButton
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)e {
    UIView *me = (UIView *)self, *bar = me.superview; NSValue *cell = objc_getAssociatedObject(me, &kCellKey);
    if (!cell || ![bar isKindOfClass:UITabBar.class] || !TabState((UITabBar *)bar, NO).on) return %orig;
    CGPoint at = [me convertPoint:p toView:bar]; CGRect c = cell.CGRectValue;
    return at.x >= c.origin.x && at.x < CGRectGetMaxX(c) && at.y >= c.origin.y && at.y < CGRectGetMaxY(c);
}
- (void)layoutSubviews {   // iOS builds a tab anew when the page behind it changes
    %orig;
    UIView *me = (UIView *)self;
    if (objc_getAssociatedObject(me, &kDullKey)) Work(me, ^{ WhiteTab(me, me.traitCollection, NO); });
}
- (void)didAddSubview:(UIView *)v {
    %orig;
    UIView *me = (UIView *)self;
    if (objc_getAssociatedObject(me, &kDullKey)) TRY(WhiteTab(v, me.traitCollection, NO));
}
- (void)setFrame:(CGRect)f {
    UIView *me = (UIView *)self, *bar = me.superview;
    NSValue *want = objc_getAssociatedObject(me, &kWantKey);
    %orig(want && [bar isKindOfClass:UITabBar.class] && TabState((UITabBar *)bar, NO).on ? want.CGRectValue : f);
}
%end
%end

// ------------------------------------------------- YouTube and YouTube Music ---

// Their tab bar isn't iOS's. Its buttons are moved onto the same piece of glass.
@interface RGPivotState : NSObject
@property (nonatomic, strong) RGTabSlide *slide;
@property (nonatomic, strong) RGGlassView *glass;
@property (nonatomic, strong) UIView *bubble;
@property (nonatomic, strong) NSMapTable<UIView *, id> *colours;   // backgrounds taken away, to give back
@property (nonatomic, strong) NSHashTable<UIView *> *hidden;
@property (nonatomic) int tries;
@end
@implementation RGPivotState
@end

static void PivotItems(UIView *v, int depth, NSMutableArray<UIView *> *out) {
    for (UIView *s in v.subviews) {
        if (IsClass(s, @"YTPivotBarItemView")) { if (!s.hidden && s.alpha > .01 && s.bounds.size.width > 10) [out addObject:s]; }
        else if (depth > 0) PivotItems(s, depth - 1, out);
    }
}

static BOOL Selected(UIView *v, int depth) {
    if ([v isKindOfClass:UIControl.class] && ((UIControl *)v).selected) return YES;
    if (depth > 0) for (UIView *s in v.subviews) if (Selected(s, depth - 1)) return YES;
    return NO;
}

static CGRect Glyphs(UIView *v, UIView *root, BOOL *text);

// Where something is really drawn in a tab. The views around the symbol are bigger than the symbol
// (and other tweaks move it), so this looks at the picture itself.
static CGRect Drawn(UIView *v) {
    CGSize z = v.bounds.size;
    if (z.width < 8 || z.height < 8 || z.width > 220 || z.height > 120) return CGRectNull;
    const int pad = 12; int w = (int)z.width + 2 * pad, h = (int)z.height + 2 * pad;
    uint8_t *px = calloc((size_t)w * h, 1);
    if (!px) return CGRectNull;
    CGContextRef c = CGBitmapContextCreate(px, w, h, 8, w, NULL, (CGBitmapInfo)kCGImageAlphaOnly);
    if (!c) { free(px); return CGRectNull; }
    CGContextTranslateCTM(c, pad, h - pad); CGContextScaleCTM(c, 1, -1);   // as on screen: y goes down
    [v.layer renderInContext:c];
    CGContextRelease(c);
    int x0 = w, x1 = -1, y0 = h, y1 = -1;
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) if (px[y * w + x] > 110) { x0 = MIN(x0, x); x1 = MAX(x1, x); y0 = MIN(y0, y); y1 = MAX(y1, y); }
    free(px);
    if (x1 < x0 || y1 < y0 || y1 - y0 > z.height + pad || (x1 - x0 > z.width - 2 && y1 - y0 > z.height - 2)) return CGRectNull;
    return CGRectMake(x0 - pad, y0 - pad, x1 - x0 + 1, y1 - y0 + 1);
}

static void ClearPivot(UIView *v, RGPivotState *s) {
    if (v.backgroundColor && CGColorGetAlpha(v.backgroundColor.CGColor) > .01) { [s.colours setObject:v.backgroundColor forKey:v]; v.backgroundColor = UIColor.clearColor; }
}

// The apps' own touch effect is a big grey circle that grows out of the tab, made for a bar as wide
// as the screen. In this bar anything drawn that is bigger than a tab's symbol and label goes, and
// so does a line across the whole bar. Hidden, not removed: the apps go on using it.
static BOOL Draws(CALayer *l, CGSize *size) {
    *size = l.bounds.size;
    if ([l isKindOfClass:CAShapeLayer.class]) {
        CAShapeLayer *s = (CAShapeLayer *)l;
        if (s.path) { CGSize z = CGPathGetBoundingBox(s.path).size; if (z.width > size->width) *size = z; }
        if (s.path && ((s.fillColor && CGColorGetAlpha(s.fillColor) > .005) || (s.strokeColor && CGColorGetAlpha(s.strokeColor) > .005))) return YES;
    }
    if ([l isKindOfClass:CAGradientLayer.class]) return YES;
    return (l.backgroundColor && CGColorGetAlpha(l.backgroundColor) > .005) || l.contents || (l.borderWidth > 0 && l.borderColor && CGColorGetAlpha(l.borderColor) > .005);
}

static void HideEffects(CALayer *l, CGFloat barWidth, int depth) {
    if (l.hidden) return;
    id v = l.delegate;
    if ([v isKindOfClass:RGGlassView.class] || [v isKindOfClass:UIImageView.class] || [v isKindOfClass:UILabel.class]) return;
    CGSize z;
    if (depth > 0 && Draws(l, &z)) {
        BOOL circle = z.width > 56 && z.height > 56, line = z.height <= 1.5 && z.width > barWidth * .9;
        BOOL text = NO;
        if ((circle || line) && !([v isKindOfClass:UIView.class] && !CGRectIsNull(Glyphs(v, v, &text)))) { l.hidden = YES; return; }
    }
    if (depth < 9) for (CALayer *k in [l.sublayers copy]) HideEffects(k, barWidth, depth + 1);
}

static __weak UIView *gPivot;
static CFTimeInterval gPivotUntil;   // after a touch: looked at before every frame, so the circle never shows

static void CleanPivot(UIView *b) {
    RGPivotState *s = objc_getAssociatedObject(b, &kStateKey);
    if (!s) return;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    for (CALayer *k in [b.layer.sublayers copy]) if (k != s.bubble.layer && k != s.glass.layer) HideEffects(k, b.bounds.size.width, 1);
    [CATransaction commit];
}

static void WatchPivot(void) {
    CFRunLoopObserverRef o = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting | kCFRunLoopExit, true, 1000000, ^(CFRunLoopObserverRef ob, CFRunLoopActivity a) {   // just before Core Animation draws (2000000)
        UIView *b = gPivot;
        if (b.window && CACurrentMediaTime() < gPivotUntil) TRY(CleanPivot(b));
    });
    CFRunLoopAddObserver(CFRunLoopGetMain(), o, kCFRunLoopCommonModes);
    CFRelease(o);
}

static void LayoutPivot(UIView *b) {
    RGPivotState *s = objc_getAssociatedObject(b, &kStateKey);
    NSMutableArray<UIView *> *items = [NSMutableArray new];
    PivotItems(b, 3, items);
    NSInteger n = items.count;
    CGSize z = b.bounds.size;
    BOOL on = RG.enabled && RG.appOn && RG.tabBars && n > 1 && n < 7 && z.height > 76 && z.height < 110 && AtBottom(b)
        && b.traitCollection.verticalSizeClass != UIUserInterfaceSizeClassCompact && b.traitCollection.horizontalSizeClass != UIUserInterfaceSizeClassRegular;
    if (!on) {
        if (!s) return;
        for (UIView *v in s.colours) v.backgroundColor = [s.colours objectForKey:v];
        for (UIView *v in s.hidden) v.hidden = NO;
        for (UIView *v in items) Move(v, 0, 0);
        [s.slide stop]; [s.slide drop]; [s.glass removeFromSuperview]; [s.bubble removeFromSuperview];
        objc_setAssociatedObject(b, &kStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (!s) {
        s = [RGPivotState new];
        s.glass = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
        s.bubble = [UIView new]; s.bubble.userInteractionEnabled = NO;
        s.bubble.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
            return [UIColor colorWithWhite:0 alpha:t.userInterfaceStyle == UIUserInterfaceStyleDark ? .75 : .058];
        }];
        // On a slow first start the symbols are drawn after this: measured again a few times.
        __weak UIView *weakBar = b;
        for (NSNumber *t in @[ @.15, @.4, @.8, @1.5, @3, @6 ]) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [weakBar setNeedsLayout]; });
        s.colours = [NSMapTable weakToStrongObjectsMapTable];
        s.hidden = [NSHashTable weakObjectsHashTable];
        objc_setAssociatedObject(b, &kStateKey, s, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (s.glass.superview != b) [b insertSubview:s.glass atIndex:0];
    if (s.bubble.superview != b) [b insertSubview:s.bubble aboveSubview:s.glass];
    ClearPivot(b, s);
    for (UIView *v in b.subviews) {   // the bar's own background and the line above it
        if (v == s.glass || v == s.bubble || v.hidden || [items containsObject:v]) continue;
        BOOL holds = NO; for (UIView *i in items) if ([i isDescendantOfView:v]) holds = YES;
        if (holds) ClearPivot(v, s);
        else if (v.bounds.size.width > z.width * .9) { [s.hidden addObject:v]; v.hidden = YES; }
    }
    CleanPivot(b);
    // The line above the bar can also belong to its neighbour, the small player.
    CGFloat edge = [b convertPoint:CGPointZero toView:b.superview].y;
    for (UIView *k in b.superview.subviews) {
        if (k == b || k.hidden) continue;
        for (UIView *l in [@[ k ] arrayByAddingObjectsFromArray:k.subviews]) {
            CGRect q = [l convertRect:l.bounds toView:b.superview];
            if (q.size.height > 0 && q.size.height <= 1.5 && q.size.width > z.width * .9 && fabs(CGRectGetMidY(q) - edge) < 3) l.hidden = YES;
        }
    }
    [items sortUsingComparator:^NSComparisonResult(UIView *x, UIView *y) { return [@(x.center.x) compare:@(y.center.x)]; }];
    CGFloat w = MIN(z.width - 2 * kTabMargin, 2 * kTabInset + kTabBubble + 86 * (n - 1)), slot = (w - 2 * kTabInset) / n;
    CGRect r = CGRectMake((z.width - w) / 2, MAX(z.height - kTabMargin - kTabHeight, 0), w, kTabHeight);
    Place(s.glass, r);
    NSInteger sel = -1, picked = 0;
    // A tab that can't be measured yet goes by the others.
    NSNumber *usual = nil;
    for (UIView *v in items) { NSNumber *k = objc_getAssociatedObject(v, &kLowKey); if (k.doubleValue > usual.doubleValue || !usual) usual = k ?: usual; }
    BOOL unknown = NO;
    for (NSInteger i = 0; i < n; i++) {
        UIView *v = items[i], *host = v.superview;
        // The symbol and label views say where they are. In YouTube the symbol sits a few points
        // lower than its view; the drawn picture tells by how much. While a tab is changing the
        // picture can be anything, so only a small difference counts, and it is remembered.
        BOOL text = NO;
        CGRect g = Glyphs(v, v, &text);
        if (!CGRectIsNull(g)) {
            CGRect d = Drawn(v);
            CGFloat low = CGRectIsNull(d) ? -99 : CGRectGetMidY(d) - CGRectGetMidY(g);
            if (low > -2 && low < 12) objc_setAssociatedObject(v, &kLowKey, @(low > 3 ? low : 0), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            NSNumber *known = objc_getAssociatedObject(v, &kLowKey);
            if (!known) unknown = YES;
            g.origin.y += [known ?: usual doubleValue];
        }
        CGPoint c = [host convertPoint:v.center toView:b];
        CGFloat x = CGRectGetMinX(r) + kTabInset + slot * (i + .5), y = CGRectIsNull(g) ? c.y : c.y + CGRectGetMidY(g) - v.bounds.size.height / 2;
        CGFloat dx = x - c.x, dy = CGRectGetMidY(r) - y;
        [UIView performWithoutAnimation:^{ Move(v, fabs(dx) < z.width / 2 ? dx : 0, fabs(dy) < 24 ? dy : 0); }];
        if (Selected(v, 2)) { sel = i; picked++; }
    }
    if (unknown && s.tries < 20) {   // still not drawn: soon again
        s.tries++;
        __weak UIView *weakBar = b;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [weakBar setNeedsLayout]; });
    }
    if (picked != 1) [s.slide stop];
    CGFloat bw = MIN(kTabBubble, slot + 12);
    CGRect (^at)(NSInteger) = ^(NSInteger i) { return CGRectMake(MIN(MAX(CGRectGetMinX(r) + kTabInset + slot * (i + .5) - bw / 2, CGRectGetMinX(r) + kTabInset), CGRectGetMaxX(r) - kTabInset - bw), CGRectGetMinY(r) + kTabInset, bw, kTabHeight - 2 * kTabInset); };
    if (picked == 1) {
        if (!s.slide) s.slide = [RGTabSlide new];
        NSMutableArray *places = [NSMutableArray new]; for (NSInteger i = 0; i < n; i++) [places addObject:[NSValue valueWithCGRect:at(i)]];
        Slides(s.slide, b, s.glass, s.bubble, items, places, sel, NO);
    }
    if (!s.slide.runs) s.bubble.alpha = picked == 1 ? 1 : 0;
    if (picked == 1 && !s.slide.runs) {
        CGRect to = at(sel);
        if (s.bubble.bounds.size.width > 1 && b.window && !Same(to.origin.x, s.bubble.frame.origin.x))
            [UIView animateWithDuration:.42 delay:0 usingSpringWithDamping:.78 initialSpringVelocity:0
                                options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                             animations:^{ s.bubble.frame = to; } completion:nil];
        else Place(s.bubble, to);
        s.bubble.layer.cornerRadius = kTabHeight / 2 - kTabInset;
    }
}

%group Pivot
%hook YTPivotBarItemView
- (void)setFrame:(CGRect)r {
    UIView *me = (UIView *)self;
    BOOL moved = !CGAffineTransformIsIdentity(me.transform);
    if (moved) Unmove(me);
    %orig;
    if (moved) [Ancestor(me, NSClassFromString(@"YTPivotBarView"), 5) setNeedsLayout];   // moves it again before it shows
}
%end
%hook YTPivotBarView
- (void)layoutSubviews {
    if (objc_getAssociatedObject(self, &kStateKey)) {
        NSMutableArray<UIView *> *items = [NSMutableArray new];
        PivotItems((UIView *)self, 3, items);
        for (UIView *v in items) Unmove(v);
    }
    %orig;
    Work((UIView *)self, ^{ LayoutPivot((UIView *)self); }); }
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
    UIView *v = %orig;
    if (v && objc_getAssociatedObject(self, &kStateKey)) { gPivot = (UIView *)self; gPivotUntil = CACurrentMediaTime() + 6; }
    return v;
}
%end
// Picking a tab only changes its button; the bar itself isn't laid out again.
%hook UIButton
- (void)setSelected:(BOOL)on {
    BOOL change = on != self.selected;
    %orig;
    if (!change) return;
    UIView *bar = Ancestor(self, NSClassFromString(@"YTPivotBarView"), 5);
    if (bar) dispatch_async(dispatch_get_main_queue(), ^{ [bar setNeedsLayout]; });
}
%end
%end

// -------------------------------------------------------------- bar buttons ---

static const CGFloat kGlassButton = 40, kBarMargin = 16, kTextPad = 14, kIconPad = 11.5, kTogether = 54, kRowHeight = 50, kToolCircle = 44;   // iOS 27 has 44, 16, 13, 58, 56: a little smaller was wished for

// How far from its side the first button of a title bar stands. With the phone turned iOS keeps clear of the Dynamic Island, so the
// buttons are far in: taken for a page that was sliding in, they had no glass at all (0.3.54). As over a photo: 3 points into that room.
static CGFloat Margin(UIView *bar, BOOL left) {
    UIEdgeInsets i = bar.safeAreaInsets; CGFloat in = left ? i.left : i.right;
    UIWindow *w = bar.window; if (in < 1 && w && w.bounds.size.width > w.bounds.size.height && fabs(bar.bounds.size.width - w.bounds.size.width) < 1) in = left ? w.safeAreaInsets.left : w.safeAreaInsets.right;
    return [bar isKindOfClass:UINavigationBar.class] && in > 20 && in < 80 ? MAX(kBarMargin, in - 3) : kBarMargin;
}

static BOOL NavOn(UINavigationBar *b) {
    // Photos draws the share sheet itself, and that one stays iOS's own (see RGShare.x).
    if (IsClass(b, @"_UIActivityContentNavigationBar") && !Chooses(b)) return NO;
    return b && RG.enabled && RG.appOn && RG.navBars && !HasOwnColour(b.standardAppearance, b.barTintColor, b);
}

static BOOL HasTextInput(UIView *v) {
    if ([v isKindOfClass:UITextView.class] || [v isKindOfClass:UITextField.class]) return YES;
    for (UIView *s in v.subviews) if (HasTextInput(s)) return YES;
    return NO;
}

static BOOL ToolbarOn(UIToolbar *b) {
    if (!b || !RG.enabled || !RG.appOn || !RG.toolbars) return NO;
    // A navigation controller's own toolbar, or one along the bottom of the screen that nobody
    // types in; not Safari's.
    UIView *place = [b.superview isKindOfClass:UIToolbar.class] ? b.superview : b;   // Photos moves the outer bar first, and the inner one was "not at the bottom" for that moment
    if (![b.superview.nextResponder isKindOfClass:UINavigationController.class] && (!AtBottom(place) || HasTextInput(b))) return NO;
    if ([NSStringFromClass(b.class) hasPrefix:@"_SF"] || b.traitCollection.verticalSizeClass == UIUserInterfaceSizeClassCompact) return NO;
    return !HasOwnColour(b.standardAppearance, b.barTintColor, b);
}

static UIView *ButtonBar(UIView *v, int depth) { return Ancestor(v, UINavigationBar.class, depth) ?: Ancestor(v, UIToolbar.class, depth); }
static BOOL BarOn(UIView *bar) { return [bar isKindOfClass:UINavigationBar.class] ? NavOn((UINavigationBar *)bar) : ToolbarOn((UIToolbar *)bar); }

// An app's own view in a bar that already looks like something: a photo, a coloured circle.
static BOOL HasOwnLook(UIView *v) {
    if ([v isKindOfClass:UIPageControl.class]) return NO;   // Weather's dots stand on glass too
    if (v.hidden || v.alpha < .01 || [v isKindOfClass:RGGlassView.class]) return NO;
    if ([v isKindOfClass:UIVisualEffectView.class] || [v isKindOfClass:UITextField.class] || [v isKindOfClass:UISwitch.class] || [v isKindOfClass:UISegmentedControl.class]) return YES;
    if (v.backgroundColor && CGColorGetAlpha(v.backgroundColor.CGColor) > .04 && v.bounds.size.width > 2) return YES;
    if (v.layer.cornerRadius > 6 && v.clipsToBounds) return YES;
    if ([v isKindOfClass:UIImageView.class]) {
        UIImage *i = ((UIImageView *)v).image;
        if (i && !i.isSymbolImage && i.renderingMode != UIImageRenderingModeAlwaysTemplate && v.bounds.size.width > 24 && v.bounds.size.height > 24) return YES;
    }
    for (UIView *s in v.subviews) if (HasOwnLook(s)) return YES;
    return NO;
}

// Apps' own pictures often have empty space on one side. This finds the part that can be seen, as
// fractions of the picture; remembered with the picture.
static CGRect Ink(UIImage *img) {
    const CGRect whole = CGRectMake(0, 0, 1, 1);
    if (!img || img.isSymbolImage || img.size.width < 6 || img.size.height < 6 || img.size.width > 90 || img.size.height > 90) return whole;
    NSValue *known = objc_getAssociatedObject(img, &kInkKey);
    if (known) return known.CGRectValue;
    CGRect r = whole;
    int w = (int)ceil(img.size.width * 2), h = (int)ceil(img.size.height * 2);
    uint8_t *px = calloc((size_t)w * h, 1);
    CGContextRef c = px ? CGBitmapContextCreate(px, w, h, 8, w, NULL, (CGBitmapInfo)kCGImageAlphaOnly) : NULL;
    if (c) {
        CGContextTranslateCTM(c, 0, h); CGContextScaleCTM(c, 1, -1);
        UIGraphicsPushContext(c); [img drawInRect:CGRectMake(0, 0, w, h)]; UIGraphicsPopContext();
        int x0 = w, x1 = -1, y0 = h, y1 = -1;
        for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) if (px[y * w + x] > 60) { x0 = MIN(x0, x); x1 = MAX(x1, x); y0 = MIN(y0, y); y1 = MAX(y1, y); }
        // Only when it is clearly off the middle: even space all around is fine as it is.
        if (x1 >= x0 && y1 >= y0 && (abs(x0 + x1 + 1 - w) > 6 || abs(y0 + y1 + 1 - h) > 6))
            r = CGRectMake((CGFloat)x0 / w, (CGFloat)y0 / h, (CGFloat)(x1 - x0 + 1) / w, (CGFloat)(y1 - y0 + 1) / h);
        CGContextRelease(c);
    }
    free(px);
    objc_setAssociatedObject(img, &kInkKey, [NSValue valueWithCGRect:r], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return r;
}

static CGRect InkIn(UIImageView *v) {
    CGRect b = v.bounds, k = Ink(v.image), f = b;
    CGSize z = v.image.size;
    BOOL whole = k.size.width == 1 && k.size.height == 1;
    if (v.image.isSymbolImage || z.width < 1 || z.height < 1) return b;
    UIViewContentMode m = v.contentMode;
    if (m == UIViewContentModeScaleAspectFit) {
        CGFloat q = MIN(b.size.width / z.width, b.size.height / z.height);
        f = CGRectMake(CGRectGetMidX(b) - z.width * q / 2, CGRectGetMidY(b) - z.height * q / 2, z.width * q, z.height * q);
    } else if (m >= UIViewContentModeCenter) {   // the picture in its own size, somewhere in the view
        BOOL left = m == UIViewContentModeLeft || m == UIViewContentModeTopLeft || m == UIViewContentModeBottomLeft, right = m == UIViewContentModeRight || m == UIViewContentModeTopRight || m == UIViewContentModeBottomRight;
        BOOL top = m == UIViewContentModeTop || m == UIViewContentModeTopLeft || m == UIViewContentModeTopRight, bottom = m == UIViewContentModeBottom || m == UIViewContentModeBottomLeft || m == UIViewContentModeBottomRight;
        f = CGRectMake(left ? 0 : right ? b.size.width - z.width : (b.size.width - z.width) / 2, top ? 0 : bottom ? b.size.height - z.height : (b.size.height - z.height) / 2, z.width, z.height);
        f = CGRectOffset(f, b.origin.x, b.origin.y);
        if (whole && m == UIViewContentModeCenter) return b;
    } else if (whole || m != UIViewContentModeScaleToFill) return b;
    return CGRectMake(f.origin.x + k.origin.x * f.size.width, f.origin.y + k.origin.y * f.size.height, k.size.width * f.size.width, k.size.height * f.size.height);
}

static char kArrowKey;
static BOOL Blank(NSString *t) { return ![t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length; }

// Some of iOS's bar buttons stand on a grey picture of their own (a contact's back arrow and Edit, the
// round X): the glass takes its place. The contact's back arrow is part of that picture, so it gets a new one.
static BOOL Named(UIView *v, BOOL *text, BOOL *cross) {   // what the button itself shows
    BOOL any = NO;
    for (UIView *s in v.subviews) {
        if (s.hidden || [s isKindOfClass:RGGlassView.class]) continue;
        if ([s isKindOfClass:UILabel.class]) { if (!Blank(((UILabel *)s).text)) any = *text = YES; }
        else if ([s isKindOfClass:UIImageView.class]) { UIImage *i = ((UIImageView *)s).image; if (i) { any = YES; if (i.isSymbolImage && [i.description containsString:@"xmark"]) *cross = YES; } }
        else if (Named(s, text, cross)) any = YES;
    }
    return any;
}

// "Done", in iOS's own word and bold: a white check mark on the app's colour on iOS 27.
static BOOL IsDone(UIView *v) {
    static NSString *word; static dispatch_once_t once;
    dispatch_once(&once, ^{ word = [[NSBundle bundleForClass:UIView.class] localizedStringForKey:@"Done" value:@"Done" table:nil] ?: @"Done"; });
    UILabel *l = FindLabel(v);
    if (!l || !([l.text isEqualToString:word] || [l.text isEqualToString:@"Done"])) return NO;
    static int share = -1; if (share < 0) share = [NSBundle.mainBundle.bundleIdentifier.lowercaseString isEqualToString:@"com.apple.sharinguiservice"];
    if (share) return YES;   // Edit Actions: not bold on iOS 17, the check mark on the SE all the same
    NSDictionary *t = [l.font.fontDescriptor objectForKey:UIFontDescriptorTraitsAttribute];
    return [t[UIFontWeightTrait] doubleValue] > .2 || (l.font.fontDescriptor.symbolicTraits & UIFontDescriptorTraitBold);
}
static BOOL ShowsCheck(UIView *v) {
    UIImageView *i = objc_getAssociatedObject(v, &kArrowKey);
    return i && !i.hidden && i.superview == v && [i.accessibilityIdentifier isEqualToString:@"checkmark"];
}
static BOOL Usable(UIView *v) {
    if ([v isKindOfClass:UIControl.class] && !((UIControl *)v).enabled) return NO;
    for (UIView *s in v.subviews) if ([s isKindOfClass:UIControl.class] && !((UIControl *)s).enabled) return NO;
    return YES;
}

static void Platter(UIView *v, BOOL on, BOOL back) {
    if (!IsClass(v, @"_UIButtonBarButton")) return;
    static BOOL apple; static dispatch_once_t once;
    dispatch_once(&once, ^{ apple = [NSBundle.mainBundle.bundleIdentifier hasPrefix:@"com.apple."]; });
    UIImageView *grey = nil, *arrow = objc_getAssociatedObject(v, &kArrowKey);
    BOOL any = NO, text = NO, cross = NO;
    for (UIView *s in v.subviews) {
        if (s == arrow || [s isKindOfClass:RGGlassView.class]) continue;
        if ([s isKindOfClass:UIImageView.class]) {
            UIImage *i = ((UIImageView *)s).image;
            if (i && !i.isSymbolImage && s.bounds.size.height > 24 && s.bounds.size.height < 45) grey = (UIImageView *)s;
        } else if (Named(s, &text, &cross)) any = YES;
    }
    BOOL ours = [grey.layer.mask.name isEqualToString:@"RGHide"], want = on && grey && (apple || cross) && (any || back);
    if (want && !ours && !grey.layer.mask) { CALayer *m = [CALayer layer]; m.name = @"RGHide"; grey.layer.mask = m; }
    else if (!want && ours) grey.layer.mask = nil;
    BOOL done = on && !back && text && IsDone(v);
    NSString *mine = done ? @"checkmark" : want && !any ? @"chevron.backward" : want && cross && !text ? @"xmark" : nil;
    // What iOS shows in its place: the word, or its small cross.
    UIView *inside = nil;
    for (UIView *s in v.subviews) {
        if (s == arrow || [s isKindOfClass:RGGlassView.class] || [s isKindOfClass:UIImageView.class]) continue;
        BOOL off = [s.layer.mask.name isEqualToString:@"RGHide"], away = mine && any;
        if (away && !inside && s.bounds.size.width > 1) inside = s;
        if (away && !off && !s.layer.mask) { CALayer *m = [CALayer layer]; m.name = @"RGHide"; s.layer.mask = m; }
        else if (!away && off) s.layer.mask = nil;
    }
    if (!mine) { if (arrow && !arrow.hidden) arrow.hidden = YES; return; }
    if (!arrow) {
        arrow = [UIImageView new];
        arrow.userInteractionEnabled = NO;
        arrow.isAccessibilityElement = NO;
        objc_setAssociatedObject(v, &kArrowKey, arrow, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (![arrow.accessibilityIdentifier isEqualToString:mine]) {
        arrow.accessibilityIdentifier = mine;
        UIImageSymbolConfiguration *k = [UIImageSymbolConfiguration configurationWithTextStyle:UIFontTextStyleBody scale:UIImageSymbolScaleLarge];
        arrow.image = [UIImage systemImageNamed:mine withConfiguration:[k configurationByApplyingConfiguration:[UIImageSymbolConfiguration configurationWithWeight:UIImageSymbolWeightMedium]]];
        [arrow sizeToFit];
    }
    UIColor *paint = !done || !Usable(v) || Grey(ButtonBar(v, 9).tintColor, v.traitCollection) ? UIColor.labelColor : UIColor.whiteColor;   // on blue in dark mode the SE has it black: white, as wished
    if (![arrow.tintColor isEqual:paint]) arrow.tintColor = paint;
    CGFloat there = done && !Usable(v) ? .35 : 1;
    if (fabs(arrow.alpha - there) > .01) arrow.alpha = there;
    if (arrow.superview != v) [v addSubview:arrow];
    if (arrow.hidden) arrow.hidden = NO;
    CGPoint at = done ? (inside ? inside.center : CGPointMake(CGRectGetMidX(v.bounds), CGRectGetMidY(v.bounds))) : grey.center;
    if (!CGPointEqualToPoint(arrow.center, at)) arrow.center = at;
}

// Where a button's symbols and text are, in the button.
static BOOL gFaded;   // looks at symbols that are still invisible too
static CGRect Glyphs(UIView *v, UIView *root, BOOL *text) {
    CGRect r = CGRectNull;
    for (UIView *s in v.subviews) {
        if (s.hidden || (s.alpha < .01 && !gFaded) || [s isKindOfClass:RGGlassView.class] || [NSStringFromClass(s.class) containsString:@"MaskView"] || [s.layer.mask.name isEqualToString:@"RGHide"]) continue;
        BOOL label = !gFaded && [s isKindOfClass:UILabel.class] && !Blank(((UILabel *)s).text);
        BOOL image = [s isKindOfClass:UIImageView.class] && ((UIImageView *)s).image;
        if ((label || image) && s.bounds.size.width > 1) {
            r = CGRectUnion(r, [s convertRect:image ? InkIn((UIImageView *)s) : s.bounds toView:root]);
            if (label) *text = YES;
        } else r = CGRectUnion(r, Glyphs(s, root, text));
    }
    return r;
}

// Small grey or blurred pills, like Select in a Photos album: their background gives way to the
// glass. Anything colourful, or with a picture in it, stays as it is.
static NSArray *BackEffects(UIVisualEffectView *e) {
    SEL get = NSSelectorFromString(@"backgroundEffects");
    id l = [e respondsToSelector:get] ? ((id (*)(id, SEL))[e methodForSelector:get])(e, get) : nil;
    return [l isKindOfClass:NSArray.class] ? l : nil;
}
static BOOL Blurs(UIVisualEffectView *e) { return e.effect || BackEffects(e).count; }
static void StopBlur(UIVisualEffectView *e) {
    if (!Blurs(e)) return;
    [e setNeedsLayout];   // GlassKit 27 takes its bright edge off a view without a blur when that is laid out
    if (e.effect) e.effect = nil;
    SEL set = NSSelectorFromString(@"setBackgroundEffects:");
    if (BackEffects(e).count && [e respondsToSelector:set]) ((void (*)(id, SEL, id))[e methodForSelector:set])(e, set, @[]);
}

static BOOL PillLook(UIView *v, NSMutableArray<UIView *> *out) {
    if (v.hidden || v.alpha < .01 || [v isKindOfClass:RGGlassView.class]) return YES;
    if ([v isKindOfClass:UITextField.class] || [v isKindOfClass:UISwitch.class] || [v isKindOfClass:UISegmentedControl.class]) return NO;
    if ([v isKindOfClass:UIImageView.class]) {
        UIImage *i = ((UIImageView *)v).image;
        if (i && !i.isSymbolImage && i.renderingMode != UIImageRenderingModeAlwaysTemplate && v.bounds.size.width > 24 && v.bounds.size.height > 24) return NO;
    }
    BOOL filled = v.backgroundColor && CGColorGetAlpha(v.backgroundColor.CGColor) > .04 && v.bounds.size.width > 2;
    if (filled && !Grey(v.backgroundColor, v.traitCollection)) return NO;
    if (filled || ([v isKindOfClass:UIVisualEffectView.class] && Blurs((UIVisualEffectView *)v))) [out addObject:v];
    for (UIView *s in v.subviews) if (!PillLook(s, out)) return NO;
    return YES;
}

// Photos blurs its pills again whenever the picture behind them changes. Once a pill stands on
// glass, a blur that is set on it or put into it is refused (see BarButtons below).
static BOOL gPills;
static BOOL InPill(UIView *v) {
    if (!gPills) return NO;
    int depth = 6;
    for (UIView *s = v; s && depth-- > 0; s = s.superview) if (objc_getAssociatedObject(s, &kPillKey)) return YES;
    return NO;
}

static BOOL gPhotos;
static BOOL TakePill(UIView *v) {
    BOOL taken = objc_getAssociatedObject(v, &kPillKey) != nil;
    if (!taken && (v.bounds.size.height > 46 || v.bounds.size.width > 160)) return NO;
    NSMutableArray<UIView *> *look = [NSMutableArray new];
    if (!PillLook(v, look)) return NO;
    // Nothing to take away counts too: Photos' Cancel stands in the same rounded box as Select, only an
    // empty one.
    if (!look.count && (taken || !gPhotos)) return taken;
    gPills = YES;
    objc_setAssociatedObject(v, &kPillKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    for (UIView *k in look) {
        if ([k isKindOfClass:UIVisualEffectView.class]) StopBlur((UIVisualEffectView *)k);
        if (k.backgroundColor) k.backgroundColor = UIColor.clearColor;
        k.layer.borderWidth = 0;
    }
    return YES;
}

static BOOL HasControl(UIView *v, int depth) {
    if ([v isKindOfClass:UIControl.class]) return YES;
    if (depth > 0) for (UIView *s in v.subviews) if (HasControl(s, depth - 1)) return YES;
    return NO;
}

// SwiftUI paints its buttons: there is no picture or label to ask, only what is drawn.
static BOOL Painted(UIView *v, int depth) {
    NSString *k = NSStringFromClass(v.class);
    if ([k containsString:@"SwiftUI"] || [k containsString:@"HostingView"]) return YES;
    if (depth > 0) for (UIView *s in v.subviews) if (Painted(s, depth - 1)) return YES;
    return NO;
}

// A small grey or white picture on nothing: a symbol an app drew itself, or a button that can't be used just now (the
// first one in Filza). Not a photo and not a coloured mark.
static CGRect ButtonGlyphs(UIView *v, BOOL *text);
static BOOL PlainPicture(UIView *v) {
    if (v.hidden || v.alpha < .01 || [v isKindOfClass:RGGlassView.class]) return YES;
    if ([v isKindOfClass:UIVisualEffectView.class] || [v isKindOfClass:UITextField.class] || [v isKindOfClass:UISwitch.class] || [v isKindOfClass:UISegmentedControl.class]) return NO;
    if ((v.backgroundColor && CGColorGetAlpha(v.backgroundColor.CGColor) > .04) || (v.layer.cornerRadius > 6 && v.clipsToBounds)) return NO;
    for (UIView *k in v.subviews) if (!PlainPicture(k)) return NO;
    return YES;
}

typedef struct { CGRect rect; BOOL ring; CGFloat clear; } RGPaint;

// What a small painted button shows: where, in which colour, and whether it is a symbol in a circle.
static RGPaint LookAt(UIView *v, UIColor *__strong *keep) {
    RGPaint out = { CGRectNull, NO, 0 };
    CGSize z = v.bounds.size;
    if (z.width < 8 || z.height < 8 || z.width > 64 || z.height > 64) return out;
    const int k = 2; int w = (int)ceil(z.width) * k, h = (int)ceil(z.height) * k;
    uint8_t *px = calloc((size_t)w * h, 4);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = px ? CGBitmapContextCreate(px, w, h, 8, w * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast) : NULL;
    CGColorSpaceRelease(cs);
    if (c) {
        CGContextTranslateCTM(c, 0, h); CGContextScaleCTM(c, k, -k);
        CALayer *mask = v.layer.mask; if (mask) v.layer.mask = nil;
        [v.layer renderInContext:c];
        if (mask) v.layer.mask = mask;
        CGContextRelease(c);
        int x0 = w, x1 = -1, y0 = h, y1 = -1; double r = 0, g = 0, b = 0, a = 0;
        for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
            uint8_t *q = px + 4 * ((size_t)y * w + x);
            if (q[3] < 100) continue;
            x0 = MIN(x0, x); x1 = MAX(x1, x); y0 = MIN(y0, y); y1 = MAX(y1, y);
            r += q[0]; g += q[1]; b += q[2]; a += q[3];
        }
        if (x1 > x0 && y1 > y0 && a > 0) {
            out.rect = CGRectMake((CGFloat)x0 / k, (CGFloat)y0 / k, (CGFloat)(x1 - x0 + 1) / k, (CGFloat)(y1 - y0 + 1) / k);
            *keep = [UIColor colorWithRed:MIN(r / a, 1) green:MIN(g / a, 1) blue:MIN(b / a, 1) alpha:1];
            CGSize d = out.rect.size;
            if (fabs(d.width - d.height) < 2.5 && d.width > 17 && d.width < 36) {
                int edge = 0, in = 0; double cx = (x0 + x1) / 2., cy = (y0 + y1) / 2., R = (x1 - x0 + 1) / 2.;
                for (int i = 0; i < 24; i++) {
                    double t = i * M_PI / 12;
                    int ex = (int)lround(cx + cos(t) * (R - 2)), ey = (int)lround(cy + sin(t) * (R - 2)), ix = (int)lround(cx + cos(t) * R * .7), iy = (int)lround(cy + sin(t) * R * .7);
                    if (px[4 * ((size_t)MIN(MAX(ey, 0), h - 1) * w + MIN(MAX(ex, 0), w - 1)) + 3] > 90) edge++;
                    if (px[4 * ((size_t)MIN(MAX(iy, 0), h - 1) * w + MIN(MAX(ix, 0), w - 1)) + 3] > 90) in++;
                }
                // Inwards from the edge: where the circle's own line is over.
                for (double q = R - 1; q > R * .45; q -= .5) {
                    int hit = 0;
                    for (int i = 0; i < 48; i++) {
                        double t = i * M_PI / 24; int qx = (int)lround(cx + cos(t) * q), qy = (int)lround(cy + sin(t) * q);
                        if (px[4 * ((size_t)MIN(MAX(qy, 0), h - 1) * w + MIN(MAX(qx, 0), w - 1)) + 3] > 6) hit++;
                    }
                    if (hit < 17) { out.clear = (q - .5) / k; break; }
                }
                out.ring = edge > 21 && in < 16;   // a circle around a symbol, not a filled one or a photo
            }
        }
    }
    free(px);
    return out;
}

static BOOL GreyMark(UIView *v) {
    CGSize z = v.bounds.size;
    if (z.width > 64 || z.height > 64 || !PlainPicture(v)) return NO;
    UIColor *keep = nil; CGRect q = LookAt(v, &keep).rect;
    return CGRectIsNull(q) ? v.alpha < .6 : q.size.width < 34 && q.size.height < 34 && Grey(keep, v.traitCollection);   // too faint to be measured
}

// White or black instead of the app's colour, and without the circle: the glass is the circle now.
// Both are done to the finished picture, so the button can still change by itself.
static void Repaint(UIView *v, UIView *bar, BOOL on) {
    BOOL was = objc_getAssociatedObject(v, &kPaintKey) != nil;
    if (!on) {
        if (was) { v.layer.filters = nil; v.layer.mask = nil; objc_setAssociatedObject(v, &kPaintKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        return;
    }
    UIColor *keep = nil;
    RGPaint p = LookAt(v, &keep);
    if (CGRectIsNull(p.rect)) return;
    BOOL paint = Accent(keep, bar.tintColor, bar.traitCollection);
    if (paint) v.layer.filters = RGOneColour(RGIsDark(bar) ? 1 : 0); else if (was) v.layer.filters = nil;
    if (p.ring) {
        CAShapeLayer *m = [v.layer.mask isKindOfClass:CAShapeLayer.class] ? (CAShapeLayer *)v.layer.mask : [CAShapeLayer layer];
        CGFloat r = p.clear > 0 ? p.clear : p.rect.size.width / 2 - 2.4;
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        m.frame = v.bounds;
        m.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(CGRectGetMidX(p.rect) - r, CGRectGetMidY(p.rect) - r, 2 * r, 2 * r)].CGPath;
        if (v.layer.mask != m) v.layer.mask = m;
        [CATransaction commit];
    } else if (was && v.layer.mask) v.layer.mask = nil;
    objc_setAssociatedObject(v, &kPaintKey, paint || p.ring ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// The symbols and text of a bar button; a small button that draws itself some other way counts as
// one symbol in its middle.
static CGRect ButtonGlyphs(UIView *v, BOOL *text) {
    CGRect q = Glyphs(v, v, text);
    CGSize z = v.bounds.size;
    if (CGRectIsNull(q) && z.width > 14 && z.width <= 60 && z.height > 14 && z.height <= 60 && !IsClass(v, @"_UIButtonBarButton") && Painted(v, 4)) {
        UIColor *keep = nil;
        q = LookAt(v, &keep).rect;
    }
    if (CGRectIsNull(q) && z.width > 14 && z.width <= 50 && z.height > 14 && z.height <= 50 && !IsClass(v, @"_UIButtonBarButton") && HasControl(v, 3))
        q = CGRectMake(z.width / 2 - 11, z.height / 2 - 11, 22, 22);
    return q;
}

static NSMutableArray<RGGlassView *> *GlassPool(UIView *v) {
    NSMutableArray *a = objc_getAssociatedObject(v, &kGlassKey);
    if (!a) objc_setAssociatedObject(v, &kGlassKey, a = [NSMutableArray new], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return a;
}

static void SetTint(UIView *v, BOOL on) {
    BOOL was = objc_getAssociatedObject(v, &kTintKey) != nil;
    if (on == was) return;
    v.tintColor = on ? UIColor.labelColor : nil;   // a colour set on one button (a red Delete) still wins
    objc_setAssociatedObject(v, &kTintKey, on ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// The glass is the circle now: "..." instead of "... in a circle".
static UIImage *PlainSymbol(UIImage *img) {
    if (!img.isSymbolImage) return img;
    NSString *name = nil;
    @try { name = [img.imageAsset valueForKey:@"assetName"]; } @catch (NSException *e) {}
    if (![name isKindOfClass:NSString.class]) return img;
    NSString *plain = name;
    if ([plain hasSuffix:@".fill"]) plain = [plain substringToIndex:plain.length - 5];
    if (![plain hasSuffix:@".circle"]) return img;
    plain = [plain substringToIndex:plain.length - 7];
    if (![@[ @"ellipsis", @"line.3.horizontal.decrease", @"plus", @"xmark", @"checkmark", @"arrow.up.arrow.down" ] containsObject:plain]) return img;
    UIImage *p = [UIImage systemImageNamed:plain withConfiguration:img.symbolConfiguration];
    if (!p) return img;
    p = [p imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    p.accessibilityLabel = img.accessibilityLabel; p.accessibilityIdentifier = img.accessibilityIdentifier;
    return p;
}

// iOS gives every bar button the app's colour by itself; iOS 27 shows them black or white. A button
// with a colour of its own (a red Delete) keeps it.
static void TintButton(UIView *v, UIView *bar, BOOL on) {
    if ([v isKindOfClass:RGGlassView.class]) return;
    UIColor *app = bar.tintColor, *mine = UIColor.labelColor;
    BOOL was = objc_getAssociatedObject(v, &kTintKey) != nil, text = [v isKindOfClass:UILabel.class];
    UIColor *now = text ? ((UILabel *)v).textColor : v.tintColor;
    if (on ? Accent(now, app, bar.traitCollection) : was) {
        // Going back: never the colour the bar shows now. Behind a page that slides up iOS greys everything, and
        // that grey stayed on Photos' buttons after the share sheet was closed (0.3.15).
        id old = objc_getAssociatedObject(v, &kTintKey);
        if (text) ((UILabel *)v).textColor = on ? mine : [old isKindOfClass:UIColor.class] ? old : app;
        else v.tintColor = on ? mine : nil;
        objc_setAssociatedObject(v, &kTintKey, on ? (text ? now : @YES) : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (on && [v isKindOfClass:UIImageView.class]) {
        // Some apps put the picture back on every layout; after a few times they win.
        int times = [objc_getAssociatedObject(v, &kPlainKey) intValue];
        UIImage *img = ((UIImageView *)v).image, *plain = times < 4 ? PlainSymbol(img) : img;
        if (plain != img) {
            objc_setAssociatedObject(v, &kPlainKey, @(times + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            ((UIImageView *)v).image = plain;
        }
    }
    for (UIView *s in v.subviews) TintButton(s, bar, on);
}

// The bar ends where the home indicator's area starts; half of that area brings a row to the middle.
static CGFloat RowDrop(UIView *bar) {
    CGFloat below = bar.window.safeAreaInsets.bottom;
    return below > 20 ? below / 2 - 1 : 0;
}

// Puts glass behind the bar buttons in `host` and moves them so the glass keeps iOS 27's margins.
// Neighbouring buttons share one piece.
// Returns NO if something in there couldn't get glass.
// A row of symbols along the bottom shrinks to one round button with three dots, like the tab bar.
static char kRowKey, kMiniKey, kGoneKey, kDotsKey;
static BOOL Gone(UIView *v) { return objc_getAssociatedObject(v, &kGoneKey) != nil; }   // invisible because of us
static void Away(UIView *v, BOOL away) {
    NSNumber *was = objc_getAssociatedObject(v, &kGoneKey);
    if (away) {
        if (!was || v.alpha > .01) objc_setAssociatedObject(v, &kGoneKey, @(v.alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (v.alpha > 0) v.alpha = 0;
    } else if (was) {
        objc_setAssociatedObject(v, &kGoneKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (v.alpha < .01) v.alpha = was.doubleValue > .01 ? was.doubleValue : 1;
    }
}
static void SetRow(UIView *bar, BOOL mini);
static void Dots(UIView *host, UIView *bar, CGRect at, BOOL mini) {
    UIControl *c = objc_getAssociatedObject(host, &kDotsKey);
    if (!c && !mini) return;
    if (!c) {
        c = [[RGCircle alloc] initWithFrame:CGRectMake(0, 0, at.size.width, at.size.height)];   // its size first: the dots grow along with it
        c.accessibilityLabel = @"Show toolbar";
        UIImageView *i = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightMedium]]];
        i.tintColor = UIColor.labelColor; i.contentMode = UIViewContentModeCenter; i.frame = CGRectMake(0, 0, at.size.width, at.size.height);
        i.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [c addSubview:i];
        __weak UIView *weakBar = bar;
        [c addAction:[UIAction actionWithHandler:^(UIAction *a) { UIView *b = weakBar; if (b) SetRow(b, NO); }] forControlEvents:UIControlEventTouchUpInside];
        objc_setAssociatedObject(host, &kDotsKey, c, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [UIView performWithoutAnimation:^{ c.alpha = 0; c.frame = at; }];
    }
    if (c.superview != host) [host addSubview:c];
    if (mini) Place(c, at);
    c.userInteractionEnabled = mini;
    if (!Same(c.alpha * 100, mini ? 100 : 0)) c.alpha = mini ? 1 : 0;
}

// A symbol in a row that isn't there yet (the first one in Filza) is taken to stand in the middle of its button, and the
// row is laid out again a little later.
static char kLaterKey;
static void Later(UIView *host) {
    int times = [objc_getAssociatedObject(host, &kLaterKey) intValue];
    if (times < 0 || times > 5) return;   // negative: already waiting
    objc_setAssociatedObject(host, &kLaterKey, @(-times - 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *h = host;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((.15 + .25 * times) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *v = h; if (!v) return;
        objc_setAssociatedObject(v, &kLaterKey, @(times + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [v setNeedsLayout];
    });
}
static CGRect RowGlyphs(UIView *v, UIView *host, BOOL row, BOOL *text) {
    CGRect q = ButtonGlyphs(v, text);
    CGSize z = v.bounds.size;
    if (!row || !CGRectIsNull(q) || z.width < 14 || z.width > 120) return q;
    Later(host);
    return CGRectMake(z.width / 2 - 11, z.height / 2 - 11, 22, 22);
}

static BOOL GlassButtons(UIView *host, NSArray<UIView *> *views, UIView *bar, BOOL on, CGFloat lift) {
    NSMutableArray<RGGlassView *> *pool = objc_getAssociatedObject(host, &kGlassKey);
    if (!on && !pool) return NO;
    NSUInteger used = 0; BOOL all = YES;
    if (on) {
        pool = GlassPool(host);
        NSMutableArray<NSMutableArray *> *runs = [NSMutableArray new];
        NSMutableArray *run = nil;
        CGFloat last = 0;
        BOOL lastText = NO, words = NO;
        UIView *firstShown = nil, *lastShown = nil;
        for (UIView *v in views) {
            BOOL button = IsClass(v, @"_UIButtonBarButton"), text = NO;
            if (v.hidden || (v.alpha < .01 && !Gone(v)) || (button && v.bounds.size.width < 4)) continue;
            // Buttons an app made itself count too, unless they have a look of their own.
            if (!button && Gone(v)) button = YES;
            else if (!button && v.subviews.count) {
                CGRect q = ButtonGlyphs(v, &text);
                button = !CGRectIsNull(q) && q.size.width < bar.bounds.size.width * .6 && (!HasOwnLook(v) || TakePill(v) || ([bar isKindOfClass:UIToolbar.class] && GreyMark(v)));
                if (button && text) words = YES;
                if (!button) all = NO;
            } else if (button) { Glyphs(v, v, &text); if (text) words = YES; else text = ShowsCheck(v); }   // a check mark stands alone, like a word
            CGFloat left = v.center.x - v.bounds.size.width / 2;
            if (button || v.subviews.count) { if (!firstShown) firstShown = v; lastShown = v; }
            if (!button) { if (v.subviews.count || v.bounds.size.width > 24) run = nil; else if (CGRectGetMaxX(v.frame) > last) last = MAX(last, MIN(CGRectGetMaxX(v.frame), last + 24)); continue; }   // a wide gap ends the group
            // Words stand on their own piece of glass, next to the symbols'.
            if (!run || left - last > 24 || text || lastText) [runs addObject:run = [NSMutableArray new]];
            [run addObject:v];
            lastText = text;
            last = left + v.bounds.size.width;
        }
        // Four or more symbols spread evenly over the whole bar: a circle each, as on iOS 27, if there is room for that. When
        // the page goes down they become one small button (see "shrink on scrolling").
        BOOL spread = NO;
        BOOL tool = [bar isKindOfClass:UIToolbar.class];
        if (tool && all && !words && runs.count > 3 && runs.count < 8) {
            NSMutableArray *one = [NSMutableArray new]; BOOL even = YES;
            for (NSArray *g in runs) { if (g.count != 1) even = NO; [one addObjectsFromArray:g]; }
            CGFloat a = ((UIView *)one.firstObject).center.x, b = ((UIView *)one.lastObject).center.x, step = (b - a) / (one.count - 1);
            for (NSUInteger i = 1; even && i < one.count; i++) if (fabs(((UIView *)one[i]).center.x - ((UIView *)one[i - 1]).center.x - step) > step * .3) even = NO;
            if (even && b - a > bar.bounds.size.width * .5) {
                spread = (bar.bounds.size.width - 2 * kBarMargin - kToolCircle) / (one.count - 1) >= kToolCircle + 8 && !objc_getAssociatedObject(bar, &kMiniKey);
                if (!spread) runs = [NSMutableArray arrayWithObject:one];
                else if (InPhoto(bar)) runs = [NSMutableArray arrayWithObjects:runs.firstObject, [one subarrayWithRange:NSMakeRange(1, one.count - 2)].mutableCopy, runs.lastObject, nil];
            }
        }
        // Under a photo it is always the circle, what is between, the circle, however close to each other iOS puts them. A video opened
        // from the camera has seven, they counted as one row, and that was wider than the screen allows (0.3.43).
        if (tool && all && !words && !spread && runs.count < 8 && InPhoto(bar)) {
            NSMutableArray *one = [NSMutableArray new]; for (NSArray *g in runs) [one addObjectsFromArray:g];
            NSUInteger n = one.count; CGFloat wide = bar.bounds.size.width;
            if (n > 3 && n < 8 && (wide > 370 || n < 7) && ((UIView *)one.lastObject).center.x - ((UIView *)one.firstObject).center.x > wide * .5) {
                spread = YES;
                runs = [NSMutableArray arrayWithObjects:@[ one.firstObject ].mutableCopy, [one subarrayWithRange:NSMakeRange(1, n - 2)].mutableCopy, @[ one.lastObject ].mutableCopy, nil];
            }
        }
        // Symbols with a word under each (Filza, while files are picked) are one bar too, like tabs: a piece of glass for
        // each doesn't fit next to each other.
        BOOL tabs = tool && all && words && runs.count > 2 && runs.count < 7;
        if (tabs) {
            NSMutableArray *one = [NSMutableArray new];
            for (NSArray *g in runs) {
                [one addObjectsFromArray:g];
                BOOL t = NO; CGRect q = g.count == 1 ? ButtonGlyphs(g[0], &t) : CGRectNull;
                if (!t || CGRectIsNull(q) || q.size.height < 30 || q.size.height > 60 || q.size.width > 90) tabs = NO;
            }
            if (tabs) runs = [NSMutableArray arrayWithObject:one];
        }
        BOOL alone = tool && runs.count == 1 && runs[0].count > 3 && !words;
        objc_setAssociatedObject(bar, &kRowKey, alone || spread ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!alone && !spread) objc_setAssociatedObject(bar, &kMiniKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        BOOL mini = alone && objc_getAssociatedObject(bar, &kMiniKey) != nil;
        CGFloat barWidth = bar.bounds.size.width, h = [bar isKindOfClass:UIToolbar.class] ? kGlassButton : MIN(kGlassButton, MAX(32, MIN(bar.bounds.size.height, host.bounds.size.height > 20 ? host.bounds.size.height : kGlassButton)));
        BOOL title = [bar isKindOfClass:UINavigationBar.class], leading = [host convertPoint:CGPointMake(CGRectGetMidX(host.bounds), 0) toView:bar].x < barWidth / 2;
        CGFloat edge = NAN;   // where the previous piece ended, coming from the side of the bar
        for (NSArray<UIView *> *group in title && !leading ? (NSArray *)runs.reverseObjectEnumerator.allObjects : runs) {
            CGRect u = CGRectNull; BOOL text = NO; CGFloat mid = 0;
            for (UIView *v in group) {
                CGRect q = RowGlyphs(v, host, (spread || (tool && group.count > 3)), &text);
                if (CGRectIsNull(q)) continue;   // not laid out yet: the button's own layout brings us back
                u = CGRectUnion(u, CGRectOffset(q, v.center.x - v.bounds.size.width / 2, v.center.y - v.bounds.size.height / 2));
                mid = v.center.y;
            }
            if (CGRectIsNull(u) || CGRectIsInfinite(u) || u.size.width < 2) { all = NO; continue; }
            // A row of symbols spread over the whole toolbar (Safari, a photo) would need glass wider
            // than the screen: the symbols move together and share a shorter piece.
            NSUInteger count = group.count;
            CGFloat closer[count]; memset(closer, 0, sizeof closer);
            // Such a row is a bar of its own: a bit taller than single buttons, and in the middle between
            // what stands above it (Safari's address, the row of small photos) and the end of the screen.
            BOOL row = !title && !text && count > 3;
            // Two lines of text ("Show Selected", the photo picker) need a taller piece, around their middle.
            BOOL lines = !title && text && u.size.height > h - 10 && u.size.height < 60;
            if (lines) mid = CGRectGetMidY(u);
            CGFloat tall = lines ? u.size.height + 14 : row ? kRowHeight : spread ? kToolCircle : h, drop = (row || spread) && lift < 1 ? RowDrop(bar) : 0;
            CGFloat slot = 0;
            if (tabs) {
                CGFloat widest = 0, middle = [bar convertPoint:CGPointMake(barWidth / 2, 0) toView:host].x;
                for (UIView *v in group) { BOOL t = NO; widest = MAX(widest, ButtonGlyphs(v, &t).size.width); }
                slot = MIN(MAX(widest + 14, 66), (barWidth - 2 * kBarMargin - 12) / count);
                for (NSUInteger i = 0; i < count; i++) {
                    UIView *v = group[i]; BOOL t = NO;
                    closer[i] = middle + slot * (i - (count - 1) / 2.) - (v.center.x - v.bounds.size.width / 2 + CGRectGetMidX(ButtonGlyphs(v, &t)));
                }
                u = CGRectMake(middle - slot * count / 2, u.origin.y, slot * count, u.size.height);
            }
            if (!title && !text && (count > 2 || (spread && count == 2))) {
                CGFloat at[count], half[count], widest = 0; BOOL known = YES;
                for (NSUInteger i = 0; i < count; i++) {
                    UIView *v = group[i]; BOOL t = NO;
                    CGRect q = RowGlyphs(v, host, (spread || (tool && group.count > 3)), &t);
                    if (CGRectIsNull(q)) { known = NO; break; }
                    at[i] = v.center.x - v.bounds.size.width / 2 + CGRectGetMidX(q); half[i] = q.size.width / 2; widest = MAX(widest, q.size.width);
                }
                CGFloat apart = known ? (at[count - 1] - at[0]) / (count - 1) : 0;
                CGFloat want = MIN(MAX(widest + 14, kTogether), (barWidth - 2 * kBarMargin - MAX(kRowHeight, widest + 2 * (kIconPad + 6))) / (count - 1));
                if (spread && runs.count == 3 && InPhoto(bar)) want = MIN(want, (barWidth - 2 * (kMiniMargin + kToolCircle + 8) - 2 * kIconPad - widest) / (count - 1));   // a video has seven: room for the circles on both sides
                if (apart > want + 1) {
                    CGFloat middle = runs.count == 1 ? [bar convertPoint:CGPointMake(barWidth / 2, 0) toView:host].x : (at[0] + at[count - 1]) / 2;
                    for (NSUInteger i = 0; i < count; i++) closer[i] = middle + want * (i - (count - 1) / 2.) - at[i];
                    CGFloat a = at[0] + closer[0] - half[0], b = at[count - 1] + closer[count - 1] + half[count - 1];
                    u = CGRectMake(a, u.origin.y, b - a, u.size.height);
                }
            }
            // One symbol is a circle; words and groups are capsules.
            CGFloat w = !text && group.count == 1 && u.size.width <= 34 ? (spread ? kToolCircle : h) : MAX(tall, u.size.width + 2 * (text ? kTextPad : row ? kIconPad + 6 : kIconPad));
            if (tabs) w = u.size.width + 12;
            CGRect r = CGRectMake(CGRectGetMidX(u) - w / 2, mid - tall / 2, w, tall);
            CGRect inBar = [host convertRect:r toView:bar];
            CGFloat dx = 0;
            // The outermost piece on each side of a title bar always sits at the margin.
            CGFloat ml = Margin(bar, YES), mr = Margin(bar, NO), right = barWidth - mr - CGRectGetMaxX(inBar);
            if (title && leading && group == runs.firstObject && group.firstObject == firstShown) dx = ml - CGRectGetMinX(inBar);
            else if (title && !leading && group == runs.lastObject && group.lastObject == lastShown) dx = right;
            else if (CGRectGetMinX(inBar) < ml) dx = ml - CGRectGetMinX(inBar);
            else if (CGRectGetMaxX(inBar) > barWidth - mr) dx = barWidth - mr - CGRectGetMaxX(inBar);
            if (!title && text && !isnan(edge) && CGRectGetMinX(inBar) + dx < edge + 10) dx = MIN(edge + 10, barWidth - kBarMargin - inBar.size.width) - CGRectGetMinX(inBar);   // words next to each other in a toolbar
            if (title && !isnan(edge)) {   // 10 points between two pieces
                if (leading && CGRectGetMinX(inBar) + dx < edge + 10) dx = edge + 10 - CGRectGetMinX(inBar);
                if (!leading && CGRectGetMaxX(inBar) + dx > edge - 10) dx = edge - 10 - CGRectGetMaxX(inBar);
            }
            if (spread) {   // at equal distances, the outer ones as far from the sides as a small tab bar
                CGFloat side = MIN(kMiniMargin, MAX(kBarMargin, (barWidth - runs.count * (kToolCircle + 8)) / 2)) + kToolCircle / 2;
                dx = side + (barWidth - 2 * side) * [runs indexOfObjectIdenticalTo:(id)group] / (runs.count - 1) - CGRectGetMidX(inBar);
            }
            if (fabs(dx) > (isnan(edge) || !title ? (title && (ml > kBarMargin || mr > kBarMargin) ? 64 : 40) : 80)) { all = NO; continue; }   // mid-transition
            if (title) edge = leading ? CGRectGetMaxX(inBar) + dx : CGRectGetMinX(inBar) + dx;
            else edge = CGRectGetMaxX(inBar) + dx;
            if (tool) {
                CGFloat x = [bar convertPoint:CGPointMake(kMiniMargin + kMiniSize / 2, 0) toView:host].x;
                if (mini) {
                    r = CGRectMake(x - kMiniSize / 2, CGRectGetMidY(r) - kMiniSize / 2, kMiniSize, kMiniSize); dx = 0;   // where the small tab bar stands
                    for (NSUInteger i = 0; i < count; i++) {
                        UIView *v = group[i]; BOOL t = NO; CGRect q = RowGlyphs(v, host, (spread || (tool && group.count > 3)), &t);
                        closer[i] = x - (v.center.x - v.bounds.size.width / 2 + (CGRectIsNull(q) ? v.bounds.size.width / 2 : CGRectGetMidX(q)));
                    }
                }
                for (UIView *v in group) Away(v, mini);
                Dots(host, bar, CGRectOffset(r, dx, drop - lift), mini);
            }
            for (NSUInteger i = 0; i < count; i++) {
                UIView *v = group[i]; BOOL t = NO;
                CGRect q = RowGlyphs(v, host, (spread || (tool && group.count > 3)), &t);
                CGFloat dy = t || CGRectIsNull(q) ? 0 : CGRectGetMidY(v.bounds) - CGRectGetMidY(q);
                if (spread && !t && !CGRectIsNull(q) && fabs(dy) < 14) { if (q.size.height > 29) dy -= 1; }   // a row of circles: each symbol in the middle, the tall ones (share, the bin) a point higher, as on the SE
                else if (fabs(dy) < 2.5 || fabs(dy) > 14) dy = 0;
                Move(v, dx + closer[i], dy - lift + drop);
            }
            RGGlassView *g = used < pool.count ? pool[used] : nil;
            BOOL fresh = !g;
            if (fresh) { g = [[RGGlassView alloc] initWithStyle:RGStyleGlass]; [pool addObject:g]; }
            if (g.superview != host) [host insertSubview:g atIndex:0];
            Hide(g, NO);
            UIView *only = group.count == 1 && ShowsCheck(group[0]) && Usable(group[0]) && !Grey(bar.tintColor, bar.traitCollection) ? group[0] : nil;
            g.fill = only ? [Lighter(bar.tintColor, bar.traitCollection) resolvedColorWithTraitCollection:bar.traitCollection] : nil;
            CGRect to = CGRectOffset(r, dx, drop - lift);
            if (fresh) [UIView performWithoutAnimation:^{ g.frame = to; [g layoutIfNeeded]; }]; else Place(g, to);
            used++;
        }
    } else { for (UIView *v in views) { Away(v, NO); Move(v, 0, 0); } Dots(host, bar, CGRectZero, NO); }
    for (NSUInteger i = used; i < pool.count; i++) Hide(pool[i], YES);
    return on && all && used;
}

static CGFloat ToolbarLift(UIToolbar *t) { return t.window && t.window.safeAreaInsets.bottom < 1 ? 12 : 0; }

// Titles are moved by moving what is inside them, not the title view: iOS places that itself while
// pages change, and would undo or animate the move.
static CGFloat TitleShift(UIView *v) { return v.layer.sublayerTransform.m41 + v.transform.tx; }

static void SetTitleShift(UIView *v, CGFloat dx) {
    if (Same(TitleShift(v), dx)) return;
    [UIView performWithoutAnimation:^{
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        if ([v isKindOfClass:UILabel.class]) Move(v, dx, 0);
        else v.layer.sublayerTransform = CATransform3DMakeTranslation(dx, v.layer.sublayerTransform.m42, 0);
        [CATransaction commit];
    }];
    objc_setAssociatedObject(v, &kTitleKey, fabs(dx) > .1 ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static UIView *DateTitle(UIView *v, int depth) {
    if (IsClass(v, @"PXNavigationTitleView")) return v;
    if (depth > 0) for (UIView *k in v.subviews) { UIView *t = DateTitle(k, depth - 1); if (t) return t; }
    return nil;
}
static BOOL Sideways(UIView *bar);
// The glass behind a photo's date. It sits in the title, so it comes and goes with it. 161 points wide on the SE, about as wide on
// the 16 Pro Max; less here, as iOS 17 has "Edit" beside it.
static void DateGlass(UIView *t, UIView *content, UINavigationBar *bar, BOOL on, CGFloat end, CGFloat limit) {
    static char key; RGGlassView *g = objc_getAssociatedObject(t, &key);
    if (!on || (!g && !InPhoto(bar))) { if (g) Hide(g, YES); return; }
    CGFloat from = CGFLOAT_MAX, to = 0, up = CGFLOAT_MAX, low = 0;   // the words
    for (UILabel *l in t.subviews) if ([l isKindOfClass:UILabel.class] && !l.hidden && !Blank(l.text)) { up = MIN(up, CGRectGetMinY(l.frame)); low = MAX(low, CGRectGetMaxY(l.frame)); CGFloat w = MIN([l sizeThatFits:CGSizeMake(400, 60)].width, l.bounds.size.width), m = l.center.x; from = MIN(from, m - w / 2); to = MAX(to, m + w / 2); }
    if (to - from < 4) { if (g) Hide(g, YES); return; }
    CGFloat mid = (from + to) / 2, x = [t convertPoint:CGPointMake(mid, 0) toView:content].x;
    CGFloat room = 2 * MIN(x - end, limit - x), w = MAX(MIN(160, room), to - from + 24), h = MIN(Sideways(bar) ? 44 : 42, MAX(content.bounds.size.height, 32));
    if (!g) {
        g = [[RGGlassView alloc] initWithStyle:RGStyleGlass]; g.userInteractionEnabled = NO;
        objc_setAssociatedObject(t, &key, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (g.superview != t) [t insertSubview:g atIndex:0];
    Hide(g, NO);
    [UIView performWithoutAnimation:^{ Place(g, CGRectMake(mid - w / 2, (t.bounds.size.height > 24 ? t.bounds.size.height / 2 : (up + low) / 2 + 1) - h / 2, w, h)); [g layoutIfNeeded]; }];
}

static char kTwoKey;
static BOOL Sideways(UIView *bar);
static void TitleDown(UIView *v, UIView *date, BOOL side) {   // the date goes down with the buttons, and has its two lines
    CATransform3D t = v.layer.sublayerTransform; CGFloat y = side ? 21 : 0;
    if (!Same(t.m42, y)) { t.m42 = y; [CATransaction begin]; [CATransaction setDisableActions:YES]; v.layer.sublayerTransform = t; [CATransaction commit]; }
    if (!date || (objc_getAssociatedObject(date, &kTwoKey) != nil) == side) return;
    objc_setAssociatedObject(date, &kTwoKey, side ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    SEL set = @selector(setVerticalSizeClass:), all = @selector(performChanges:); if (![date respondsToSelector:set] || ![date respondsToSelector:all]) return;
    __weak UIView *weak = date;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *d = weak; if (!d) return; NSInteger c = d.traitCollection.verticalSizeClass;
        TRY(((void (*)(id, SEL, id))objc_msgSend)(d, all, ^{ ((void (*)(id, SEL, NSInteger))objc_msgSend)(d, set, c); }));
    });
}
static void ShiftTitle(UIView *content, UINavigationBar *bar) {
    if (!content || !IsClass(content, @"_UINavigationBarContentView")) return;
    BOOL on = NavOn(bar) && content.effectiveUserInterfaceLayoutDirection != UIUserInterfaceLayoutDirectionRightToLeft;
    CGFloat width = content.bounds.size.width, end = 0, fading = 0, limit = width - kBarMargin;
    for (UIView *v in content.subviews) {
        if (v.hidden) continue;
        BOOL shown = v.alpha > .01;
        for (RGGlassView *g in objc_getAssociatedObject(v, &kGlassKey)) {
            if (g.hidden || !g.superview) continue;
            CGRect r = [g convertRect:g.bounds toView:content];
            if (CGRectGetMidX(r) > width * .4) { if (shown) limit = MIN(limit, CGRectGetMinX(r) - 8); }
            else if (shown) end = MAX(end, CGRectGetMaxX(r)); else fading = MAX(fading, CGRectGetMaxX(r));
        }
    }
    for (UIView *v in content.subviews) {
        BOOL text = NO, moved = objc_getAssociatedObject(v, &kTitleKey) != nil;
        if (IsClass(v, @"_UIButtonBarStackView") || IsClass(v, @"_UIButtonBarButton") || [v isKindOfClass:RGGlassView.class] || v.hidden) continue;
        if (on && moved && (v.alpha < .01 || !end) && (end || fading)) continue;   // on its way out: stays where it is
        if (moved) SetTitleShift(v, 0);   // measured where iOS put it; put back before anything is drawn
        CGRect g = Glyphs(v, v, &text);
        // Under a large title the small one is there already, only invisible, and iOS shows it on scrolling without laying
        // the bar out again: it ran into the buttons.
        if (CGRectIsNull(g) && IsClass(v, @"_UINavigationBarTitleControl")) {
            UILabel *l = FindLabel(v);
            if (l && !l.hidden && !Blank(l.text) && l.bounds.size.width > 1) { g = [l convertRect:l.bounds toView:v]; text = YES; }
        }
        CGFloat dx = 0;
        if (on && text && v.alpha > .99 && !CGRectIsNull(g) && (end > 0 || limit < width - kBarMargin)) {
            // Too long for the room between the buttons: made as narrow as that, the text gets its dots.
            CGFloat from = MAX(end > 0 ? end + 8 : 0, kBarMargin), left = v.center.x - v.bounds.size.width / 2 + CGRectGetMinX(g), right = left + g.size.width;
            if (right > limit + .5 && limit - from > 60 && ([v isKindOfClass:UILabel.class] || IsClass(v, @"_UINavigationBarTitleControl"))) {
                if (g.size.width > limit - from) {
                    CGRect f = v.frame; f.origin.x = from; f.size.width = limit - from;
                    [UIView performWithoutAnimation:^{ Place(v, f); [v layoutIfNeeded]; }];
                    if (moved) SetTitleShift(v, 0);
                    continue;
                }
                dx = limit - right;   // it fits, further left
            }
        }
        if (on && !dx && end > 0 && text && !CGRectIsNull(g)) {
            CGFloat left = v.center.x - v.bounds.size.width / 2 + CGRectGetMinX(g), need = end + 10 - left;
            if (need > 0 && need < 60 && left > 0) dx = MAX(0, MIN(need, limit - left - g.size.width));
        }
        if (dx || moved) SetTitleShift(v, dx);
        if (gPhotos && IsClass(v, @"_UINavigationBarTitleControl")) { UIView *t = DateTitle(v, 3); TitleDown(v, t, on && Sideways(bar)); if (t) DateGlass(t, content, bar, on, end > 0 ? end + 8 : kBarMargin, limit); }
    }
}

// Coming back from the editor iOS gives the date its size after the bar was laid out: its glass stood 21 points too high until everything
// was still. Whenever the date places its lines, the glass goes with them.
static UIView *ContentIn(UIView *v, int depth);
%group PhotoDate
%hook PXNavigationTitleView
- (void)layoutSubviews {
    %orig; static BOOL busy; if (busy) return; busy = YES;
    TRY({
        UIView *me = (UIView *)self; UINavigationBar *bar = (UINavigationBar *)Ancestor(me, UINavigationBar.class, 6);
        UIView *content = bar && InPhoto(bar) ? ContentIn(bar, 3) : nil; if (content) ShiftTitle(content, bar);
    });
    busy = NO;
}
%end
%end

// While pages change, iOS fades out a picture of the old buttons, cut at the edges the buttons had
// before they stood on glass, and without the glass (a picture can't look through). This makes the
// picture as big as the glass and puts real glass behind it.
static BOOL gSnapping;
static UIView *Picture(UIView *v, BOOL after) {
    if (gSnapping || !v.window) return nil;
    NSMutableArray<RGGlassView *> *glass = [NSMutableArray new];
    for (RGGlassView *g in objc_getAssociatedObject(v, &kGlassKey)) if (!g.hidden && [g isDescendantOfView:v]) [glass addObject:g];
    if (!glass.count) return nil;
    CGRect all = v.bounds;
    for (RGGlassView *g in glass) all = CGRectUnion(all, CGRectInset([g convertRect:g.bounds toView:v], -1, -1));
    gSnapping = YES;
    UIView *shot = [v resizableSnapshotViewFromRect:all afterScreenUpdates:after withCapInsets:UIEdgeInsetsZero];
    gSnapping = NO;
    if (!shot) return nil;
    UIView *box = [[UIView alloc] initWithFrame:v.bounds];
    box.userInteractionEnabled = NO;
    for (RGGlassView *g in glass) {
        RGGlassView *copy = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
        copy.edgeless = YES;   // the picture has the edge
        copy.frame = [g convertRect:g.bounds toView:v];
        [box addSubview:copy];
    }
    shot.frame = all;
    [box addSubview:shot];
    return box;
}

// Photos keeps a button invisible until it may be used (Select in Recently Deleted, before Face ID) and
// shows it without laying the bar out again: such bars are looked at again (see WatchLoose).
static NSHashTable<UIView *> *gStacks;
static char kLateKey;

// YES if this counts as something to do now: 12 times right away, then twice a second for a while. What
// doesn't take the glass by then is left alone until it was fine once.
static BOOL StillLate(id v, BOOL late) {
    NSArray *was = objc_getAssociatedObject(v, &kLateKey);   // how often, and when last
    if (!late) { if (was) objc_setAssociatedObject(v, &kLateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); return NO; }
    int times = [was[0] intValue];
    CFTimeInterval now = CACurrentMediaTime();
    if (times >= 30 || (times >= 12 && now - [was[1] doubleValue] < .5)) return NO;
    objc_setAssociatedObject(v, &kLateKey, @[ @(times + 1), @(now) ], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return YES;
}

// Buttons that still have their old look (a blur, or a grey fill as in Recently Deleted), shown buttons
// without glass, or glass whose button is gone.
static BOOL StackIsLate(UIStackView *stack) {
    NSArray<RGGlassView *> *pool = objc_getAssociatedObject(stack, &kGlassKey);
    NSMutableSet *used = [NSMutableSet new];
    UIView *bar = ButtonBar(stack, 6);
    BOOL late = NO;
    for (UIView *v in stack.arrangedSubviews) {
        BOOL text = NO;
        if (v.hidden || v.alpha < .01 || !v.subviews.count) continue;
        CGRect q = Glyphs(v, v, &text);
        if (CGRectIsNull(q)) continue;
        CGFloat x = [v convertPoint:CGPointMake(CGRectGetMidX(q), 0) toView:stack].x;
        BOOL found = NO;
        for (RGGlassView *g in pool) if (!g.hidden && g.superview == stack && x > CGRectGetMinX(g.frame) && x < CGRectGetMaxX(g.frame)) { found = YES; [used addObject:g]; }
        NSMutableArray *old = [NSMutableArray new];
        BOOL look = !IsClass(v, @"_UIButtonBarButton") && PillLook(v, old) && old.count;
        UILabel *l = found ? FindLabel(v) : nil;   // back in the app's colour after it was pressed
        if (StillLate(v, look || !found || (l && bar && Accent(l.textColor, bar.tintColor, bar.traitCollection)))) late = YES;
    }
    BOOL empty = NO;
    for (RGGlassView *g in pool) if (!g.hidden && g.superview == stack && ![used containsObject:g]) empty = YES;
    if (StillLate(stack, empty)) late = YES;
    return late;
}

static void LateButtons(void) {
    for (UIView *u in gStacks.allObjects) {
        if (!u.window || u.hidden || u.alpha < .01) continue;
        [u layoutIfNeeded];   // what is still waiting would otherwise be done after this look, and drawn
        if (StackIsLate((UIStackView *)u)) [u setNeedsLayout];
    }
}

// The word in a button gets its place in the layout of the control inside it, which comes after the button's own: the
// glass was measured before that and stood beside "Recover" in Files. So that layout is done first, and when something
// has changed all the same, the bar is looked at once more a moment later.
static void Settle(UIView *v, int depth) {
    for (UIView *k in v.subviews) {
        if ([k isKindOfClass:RGGlassView.class]) continue;
        if ([k isKindOfClass:UIControl.class] || depth == 2) [k layoutIfNeeded];
        if (depth > 0) Settle(k, depth - 1);
    }
}
static char kSeenKey, kAgainKey;
static void LookAgain(UIStackView *stack) {
    NSMutableString *now = [NSMutableString new];
    for (UIView *v in stack.arrangedSubviews) {
        if (v.hidden) continue;
        BOOL text = NO; CGRect q = ButtonGlyphs(v, &text);
        [now appendFormat:@"%.0f %.0f %.0f %.0f|", v.center.x, v.bounds.size.width, CGRectIsNull(q) ? -1 : CGRectGetMidX(q), CGRectIsNull(q) ? -1 : q.size.width];
    }
    if ([now isEqualToString:objc_getAssociatedObject(stack, &kSeenKey)]) return;
    objc_setAssociatedObject(stack, &kSeenKey, now, OBJC_ASSOCIATION_COPY_NONATOMIC);
    if (objc_getAssociatedObject(stack, &kAgainKey)) return;
    objc_setAssociatedObject(stack, &kAgainKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIStackView *weak = stack;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIStackView *st = weak; if (!st) return;
        objc_setAssociatedObject(st, &kAgainKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [st setNeedsLayout];
    });
}

static BOOL Sideways(UIView *bar);
static void SideButtons(UIView *host, NSArray<UIView *> *views, UIView *bar);
static void LayoutStack(UIStackView *stack) {
    UIView *bar = ButtonBar(stack, 6);
    if (!bar) return;
    if ([bar isKindOfClass:UIToolbar.class] && ToolbarOn((UIToolbar *)bar)) {
        [UIView performWithoutAnimation:^{ for (UIView *v in stack.arrangedSubviews) Settle(v, 2); }];
        LookAgain(stack);
    }
    if (gPhotos) { if (!gStacks) gStacks = [NSHashTable weakObjectsHashTable]; [gStacks addObject:stack]; }
    BOOL nav = [bar isKindOfClass:UINavigationBar.class];
    BOOL on = nav ? NavOn((UINavigationBar *)bar) : ToolbarOn((UIToolbar *)bar);
    if (nav) {
        BOOL leading = [stack convertPoint:CGPointMake(CGRectGetMidX(stack.bounds), 0) toView:bar].x < bar.bounds.size.width / 2;
        if (stack.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft) leading = !leading;
        for (UIView *v in stack.arrangedSubviews) Platter(v, on, leading && v == stack.arrangedSubviews.firstObject);
    }
    BOOL all = NO; if (nav && on && Sideways(bar)) SideButtons(stack, stack.arrangedSubviews, bar);
    else all = GlassButtons(stack, stack.arrangedSubviews, bar, on, nav ? 0 : ToolbarLift((UIToolbar *)bar));
    for (UIView *v in stack.arrangedSubviews) {
        if (IsClass(v, @"_UIButtonBarButton") || (v.subviews.count && (!HasOwnLook(v) || objc_getAssociatedObject(v, &kPillKey)))) TintButton(v, bar, on);
        BOOL text = NO;
        CGSize z = v.bounds.size;
        if (!IsClass(v, @"_UIButtonBarButton") && z.width > 14 && z.width <= 60 && z.height <= 60 && Painted(v, 4) && CGRectIsNull(Glyphs(v, v, &text))) Repaint(v, bar, on);
    }
    if (nav) ShiftTitle(stack.superview, (UINavigationBar *)bar);
    if (!nav) {
        // The bar itself only goes away once every button on it has glass to stand on.
        objc_setAssociatedObject(bar, &kAllKey, all ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        HideBackground(bar, on && (all || InPreview(bar)));
        HideOuter(bar, on && all);
    }
}

// While pages change, iOS cuts the button along its arrow, so that the old title can go under it. There
// is no title next to the arrow here, and the cut went through the glass.
@interface RGBackButton : UIView
@property (nonatomic) BOOL backButtonMaskEnabled;
@end

// One photo with the phone turned. iOS 27 (SE): back alone, share and the heart together, the date, and Edit, "i", the bin and the dots together,
// 44 high and 20 from the sides; symbols 54 apart. iOS 17 has them at the very top and far apart. (The buttons that don't belong there
// have left the lists before, see RGPhoto.x.)
static const CGFloat kSideHigh = 44, kSideDown = 21, kSideStep = 54;
CGFloat RGSideMargin(UIView *v) { UIEdgeInsets s = v.window.safeAreaInsets; return MAX(20, MAX(s.left, s.right) - 3); }
static BOOL Sideways(UIView *bar) {
    CGSize z = bar.window.bounds.size;
    return z.width > z.height && z.height < 500 && RG.toolbars && [bar isKindOfClass:UINavigationBar.class] && (InPhoto(bar) || Chooses(bar)) && NavOn((UINavigationBar *)bar) && bar.effectiveUserInterfaceLayoutDirection != UIUserInterfaceLayoutDirectionRightToLeft;
}
static void SideButtons(UIView *host, NSArray<UIView *> *views, UIView *bar) {
    NSMutableArray<RGGlassView *> *pool = GlassPool(host); NSMutableArray<UIView *> *all = [NSMutableArray new];
    for (UIView *v in views) if (!v.hidden && (v.alpha > .01 || Gone(v)) && v.bounds.size.width > 4 && (IsClass(v, @"_UIButtonBarButton") || v.subviews.count)) [all addObject:v];
    [all sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) { return a.center.x < b.center.x ? NSOrderedAscending : NSOrderedDescending; }];
    NSUInteger n = all.count; if (!n || n > 8) { for (RGGlassView *g in pool) Hide(g, YES); return; }
    CGRect q[n]; CGFloat slot[n], sum = 0; BOOL word = NO;
    for (NSUInteger i = 0; i < n; i++) {
        BOOL t = NO; q[i] = RowGlyphs(all[i], host, YES, &t); if (CGRectIsNull(q[i])) q[i] = all[i].bounds;
        slot[i] = t ? q[i].size.width + 28 : kSideStep; sum += slot[i]; if (t) word = YES;
    }
    CGFloat w = n == 1 ? (word ? sum : kSideHigh) : sum - 6, wide = bar.bounds.size.width, m = RGSideMargin(bar);
    BOOL first = [host convertPoint:all[0].center toView:bar].x < wide / 2;
    CGFloat x = [bar convertPoint:CGPointMake(first ? (InPhoto(bar) ? m + kSideHigh + 12 : m) : wide - m - w, 0) toView:host].x, at = n == 1 ? x + (w - slot[0]) / 2 : x - 3, mid = all[0].center.y;
    for (NSUInteger i = 0; i < n; i++) {
        UIView *v = all[i]; CGFloat dy = CGRectGetMidY(v.bounds) - CGRectGetMidY(q[i]); if (fabs(dy) > 14) dy = 0; if (q[i].size.height > 29) dy -= 1;
        Move(v, at + slot[i] / 2 - (v.center.x - v.bounds.size.width / 2 + CGRectGetMidX(q[i])), dy + mid - v.center.y + kSideDown);
        at += slot[i];
    }
    RGGlassView *g = pool.firstObject; BOOL fresh = !g || g.hidden; if (!g) { g = [[RGGlassView alloc] initWithStyle:RGStyleGlass]; [pool addObject:g]; }
    if (g.superview != host) [host insertSubview:g atIndex:0];
    Hide(g, NO); g.fill = nil; CGRect to = CGRectMake(x, mid - kSideHigh / 2 + kSideDown, w, kSideHigh);
    if (fresh) [UIView performWithoutAnimation:^{ g.frame = to; [g layoutIfNeeded]; }]; else Place(g, to);
    for (NSUInteger i = 1; i < pool.count; i++) Hide(pool[i], YES);
}

// The buttons stand lower than the bar is high. iOS cuts the bar at its end now and then, and half of them was gone (0.3.50, after sharing).
static char kCutKey; static int sUncut; static NSString *sCutBy;
static BOOL gUncutting;
static void Uncut(UIView *from, UINavigationBar *bar, BOOL side) {
    if (gUncutting) return; gUncutting = YES;
    for (UIView *v = from; v; v = v.superview) {
        if (side && v.clipsToBounds) { objc_setAssociatedObject(v, &kCutKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC); v.clipsToBounds = NO; sUncut++; sCutBy = NSStringFromClass(v.class); }
        else if (!side && objc_getAssociatedObject(v, &kCutKey)) { objc_setAssociatedObject(v, &kCutKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); v.clipsToBounds = YES; }
        if (side && v.layer.mask && ![v.layer.mask.name isEqualToString:@"RGHide"]) sCutBy = [NSString stringWithFormat:@"%@ by a mask %@", NSStringFromClass(v.class), NSStringFromClass(v.layer.mask.class)];
        if (v == bar) break;
    }
    gUncutting = NO;
}
static UIView *ContentIn(UIView *v, int depth) {
    for (UIView *k in v.subviews) { if (IsClass(k, @"_UINavigationBarContentView")) return k; UIView *c = depth > 0 ? ContentIn(k, depth - 1) : nil; if (c) return c; }
    return nil;
}
void RGPhotoBarLook(UINavigationBar *bar) { UIView *c = gPhotos && bar.window ? ContentIn(bar, 3) : nil; if (c) Uncut(c, bar, NavOn(bar) && Sideways(bar)); }
NSString *RGPhotoBarNote(void) { return [NSString stringWithFormat:@"bar sideways: uncut %d last %@", sUncut, sCutBy ?: @"-"]; }

// The back button isn't in a stack: it sits in the bar's content view. Its glass goes inside the
// button, so both move together when a page slides in.
static void LayoutBackButton(UIView *content) {
    UINavigationBar *bar = (UINavigationBar *)Ancestor(content, UINavigationBar.class, 4);
    if (!bar) return;
    BOOL on = NavOn(bar), side = on && Sideways(bar); CGFloat edge = side ? RGSideMargin(bar) : Margin(bar, bar.effectiveUserInterfaceLayoutDirection != UIUserInterfaceLayoutDirectionRightToLeft), down = side ? kSideDown : 0;
    for (UIView *v in content.subviews) {
        // One that is still invisible counts too: iOS lays the bar out before a page slides in and not
        // again until it is there, and the arrow stood beside its circle all the time (0.2.6).
        if (!IsClass(v, @"_UIButtonBarButton") || v.hidden) continue;
        NSMutableArray<RGGlassView *> *pool = objc_getAssociatedObject(v, &kGlassKey);
        Platter(v, on, YES);
        TintButton(v, bar, on);
        if (!on) { if (pool) { Move(v, 0, 0); Hide(pool.firstObject, YES); } continue; }
        pool = GlassPool(v);
        BOOL text = NO;
        CGRect u = Glyphs(v, v, &text);
        if (CGRectIsNull(u)) { gFaded = YES; u = Glyphs(v, v, &text); gFaded = NO; }
        if (CGRectIsNull(u) || u.size.width < 2) continue;
        if ([v respondsToSelector:@selector(backButtonMaskEnabled)] && [v respondsToSelector:@selector(setBackButtonMaskEnabled:)] && [(RGBackButton *)v backButtonMaskEnabled]) [(RGBackButton *)v setBackButtonMaskEnabled:NO];
        CGFloat h = side ? kSideHigh : MIN(kGlassButton, MAX(32, content.bounds.size.height)), w = text ? u.size.width + 2 * kIconPad : h;
        CGFloat dy = text ? 0 : CGRectGetMidY(v.bounds) - CGRectGetMidY(u);
        if (fabs(dy) < 2.5 || fabs(dy) > 14) dy = 0;
        CGRect r = CGRectMake(CGRectGetMidX(u) - w / 2, CGRectGetMidY(v.bounds) - h / 2 - dy, w, h);   // moves with the button
        CGFloat x = v.center.x - v.bounds.size.width / 2;
        BOOL rtl = v.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
        CGFloat dx = rtl ? content.bounds.size.width - edge - (x + CGRectGetMaxX(r)) : edge - (x + CGRectGetMinX(r));
        if (fabs(dx) > 40) dx = 0;
        dy += down;
        RGGlassView *g = pool.firstObject;
        BOOL fresh = !g;
        if (fresh || v.alpha < .01) [UIView performWithoutAnimation:^{ Move(v, dx, dy); }]; else Move(v, dx, dy);
        if (fresh) [pool addObject:g = [[RGGlassView alloc] initWithStyle:RGStyleGlass]];
        if (g.superview != v) [v insertSubview:g atIndex:0];
        g.layer.zPosition = -1;   // iOS adds the arrow below what is already there
        Hide(g, NO);
        if (fresh) [UIView performWithoutAnimation:^{ g.frame = r; [g layoutIfNeeded]; }]; else Place(g, r);
    }
    ShiftTitle(content, bar);
    if (gPhotos) Uncut(content, bar, side);
}

// ------------------------------------------------- YouTube's own page headers ---

static void LayoutHeader(void);

// Some pages of YouTube (Upload video) have no title bar, only a small symbol and a title drawn at
// the top. Much of YouTube is drawn in layers without views, so this looks at layers: a small lone
// symbol in the top left corner with a line of text right next to it.
typedef struct { __unsafe_unretained CALayer *cross, *title; CGRect crossAt, titleAt; int seen; } RGHeader;

static BOOL Shows(CALayer *l, CGRect *box) {   // a leaf that shows something; box: in its own coordinates
    id v = l.delegate;
    if ([v isKindOfClass:UILabel.class]) {
        UILabel *k = (UILabel *)v; if (!k.text.length) return NO;
        CGRect t = [k textRectForBounds:k.bounds limitedToNumberOfLines:1]; t.size.width = MIN(t.size.width, k.intrinsicContentSize.width); *box = t; return YES;
    }
    if ([v isKindOfClass:UIImageView.class]) { if (!((UIImageView *)v).image) return NO; *box = InkIn((UIImageView *)v); return YES; }
    if (l.contents && !l.sublayers.count) { *box = l.bounds; return YES; }
    return NO;
}

static void FindHeader(CALayer *l, CALayer *top, RGHeader *h, int depth) {
    if (depth > 45 || l.hidden || l.opacity < .05 || ++h->seen > 2500) return;
    id v = l.delegate;
    if ([v isKindOfClass:UINavigationBar.class] || [v isKindOfClass:UIToolbar.class] || [v isKindOfClass:UITabBar.class] || [v isKindOfClass:UIScrollView.class] || [v isKindOfClass:RGGlassView.class] || [v isKindOfClass:UIVisualEffectView.class] || IsClass(v, @"YTPivotBarView")) return;
    CGRect box;
    if (Shows(l, &box)) {
        CGRect r = [l convertRect:box toLayer:top];
        CGFloat y = CGRectGetMidY(r), x = CGRectGetMidX(r);
        if (y > 50 && y < 130) {
            BOOL label = [v isKindOfClass:UILabel.class];
            if (!h->cross && !label && r.size.width >= 7 && r.size.width <= 34 && r.size.height >= 7 && r.size.height <= 34 && x > 16 && x < 62) { h->cross = l; h->crossAt = r; }
            else if (!h->title && r.origin.x > 40 && r.origin.x < 96 && r.size.width > 40 && r.size.height >= 14 && r.size.height <= 44) { h->title = l; h->titleAt = r; }
        }
        return;
    }
    for (CALayer *k in [l.sublayers copy]) FindHeader(k, top, h, depth + 1);
}

// The page's glass, its symbol and its title. YouTube places the last two again whenever it likes, so
// they are measured against the glass before every frame and brought back if they moved.
static __weak CALayer *gCross, *gTitle;
static RGGlassView *gHeadGlass;
static CFTimeInterval gHeadLooked;
static int gHeadMoves;   // for the diagnostics

static BOOL Inside(CALayer *l, CALayer *top) { for (; l; l = l.superlayer) if (l == top) return YES; return NO; }

// The part of a small layer where something is really drawn, in its own coordinates. Remembered
// while the layer shows the same thing.
static BOOL LayerInk(CALayer *l, CGRect *box) {
    CGRect b = l.bounds;
    if (!Shows(l, box) || b.size.width < 4 || b.size.height < 4 || b.size.width > 420 || b.size.height > 80) return NO;
    NSString *now = [NSString stringWithFormat:@"%p %@ %.1f %.1f", l.contents, [l.delegate isKindOfClass:UILabel.class] ? ((UILabel *)l.delegate).text : [l.delegate isKindOfClass:UIImageView.class] ? [NSString stringWithFormat:@"%p", ((UIImageView *)l.delegate).image] : @"", b.size.width, b.size.height];
    NSArray *known = objc_getAssociatedObject(l, &kInkKey);
    if (known && [known[0] isEqual:now]) { *box = [known[1] CGRectValue]; return YES; }
    const int k = 2; int w = (int)ceil(b.size.width) * k, h = (int)ceil(b.size.height) * k;
    uint8_t *px = calloc((size_t)w * h, 1);
    CGContextRef c = px ? CGBitmapContextCreate(px, w, h, 8, w, NULL, (CGBitmapInfo)kCGImageAlphaOnly) : NULL;
    if (c) {
        CGContextTranslateCTM(c, 0, h); CGContextScaleCTM(c, k, -k); CGContextTranslateCTM(c, -b.origin.x, -b.origin.y);
        [l renderInContext:c];
        CGContextRelease(c);
        int x0 = w, x1 = -1, y0 = h, y1 = -1;
        for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) if (px[y * w + x] > 90) { x0 = MIN(x0, x); x1 = MAX(x1, x); y0 = MIN(y0, y); y1 = MAX(y1, y); }
        if (x1 > x0 && y1 > y0 && !(x0 == 0 && y0 == 0 && x1 == w - 1 && y1 == h - 1)) {
            *box = CGRectMake(b.origin.x + (CGFloat)x0 / k, b.origin.y + (CGFloat)y0 / k, (CGFloat)(x1 - x0 + 1) / k, (CGFloat)(y1 - y0 + 1) / k);
            objc_setAssociatedObject(l, &kInkKey, @[ now, [NSValue valueWithCGRect:*box] ], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    free(px);
    return YES;
}

// By its position, not by a transform: when YouTube sets the frame again, nothing of it is left over.
static void Bring(CALayer *l, CGFloat dx, CGFloat dy) {
    if (fabs(dx) >= 60 || fabs(dy) >= 20 || (fabs(dx) <= .3 && fabs(dy) <= .3)) return;
    gHeadMoves++;
    CGPoint p = l.position;
    l.position = CGPointMake(p.x + dx, p.y + dy);
}

static void HoldHeader(void) {
    RGGlassView *g = gHeadGlass;
    if (!g) return;
    // Up to the window, not as far as it goes: iOS keeps layers of its own above a window's.
    CALayer *top = g.layer; while (top && ![top.delegate isKindOfClass:UIWindow.class]) top = top.superlayer;
    if (!top) { gHeadGlass = nil; return; }   // the page is gone
    CALayer *x = gCross, *t = gTitle;
    if (!x || !Inside(x, top) || !t || !Inside(t, top)) {   // drawn anew: look for them again
        if (CACurrentMediaTime() - gHeadLooked > .2) {
            gHeadLooked = CACurrentMediaTime();
            dispatch_async(dispatch_get_main_queue(), ^{ TRY(LayoutHeader()); });
        }
    }
    CGRect box, at = [g.layer convertRect:g.layer.bounds toLayer:top];
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    if (x && Inside(x, top) && LayerInk(x, &box)) {
        CGRect r = [x convertRect:box toLayer:top];
        Bring(x, CGRectGetMidX(at) - CGRectGetMidX(r), CGRectGetMidY(at) - CGRectGetMidY(r));
    }
    if (t && Inside(t, top) && LayerInk(t, &box)) Bring(t, CGRectGetMaxX(at) + 10 - CGRectGetMinX([t convertRect:box toLayer:top]), 0);
    [CATransaction commit];
}

static void WatchHeader(void) {
    CFRunLoopObserverRef o = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting | kCFRunLoopExit, true, 1000001, ^(CFRunLoopObserverRef ob, CFRunLoopActivity a) {
        if (gHeadGlass) TRY(HoldHeader());
    });
    CFRunLoopAddObserver(CFRunLoopGetMain(), o, kCFRunLoopCommonModes);
    CFRelease(o);
}

static void LayoutHeader(void) {
    if (!RG.enabled || !RG.appOn || !RG.navBars) return;
    UIWindow *w = nil;
    for (UIScene *c in UIApplication.sharedApplication.connectedScenes) if ([c isKindOfClass:UIWindowScene.class]) for (UIWindow *k in ((UIWindowScene *)c).windows) if (k.isKeyWindow) w = k;
    UIViewController *c = w.rootViewController;
    while (c.presentedViewController && !c.presentedViewController.isBeingDismissed) c = c.presentedViewController;
    if (!c.viewIfLoaded.window || w.bounds.size.width > w.bounds.size.height) return;
    RGHeader h = {0};
    FindHeader(c.view.layer, w.layer, &h, 0);
    if (!h.cross || !h.title || fabs(CGRectGetMidY(h.crossAt) - CGRectGetMidY(h.titleAt)) > 9 || CGRectGetMinX(h.titleAt) < CGRectGetMaxX(h.crossAt) + 4) return;
    CALayer *home = h.cross.superlayer;
    if (!home) return;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    RGGlassView *g = gHeadGlass;   // one page at a time
    if (g && Inside(g.layer, w.layer) && Inside(g.layer, c.view.layer)) {
        if (g.layer.superlayer != home) { g.frame = [home convertRect:g.layer.bounds fromLayer:g.layer]; [home insertSublayer:g.layer below:h.cross]; }
    } else g = objc_getAssociatedObject(home, &kHeadKey);   // back on a page that had it already
    if (g && !g.layer.superlayer) [home insertSublayer:g.layer below:h.cross];
    if (!g) {
        g = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
        g.overrideUserInterfaceStyle = RGIsDark(w) ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
        CGRect at = CGRectMake(kBarMargin, CGRectGetMidY(h.crossAt) - kGlassButton / 2, kGlassButton, kGlassButton);
        g.frame = [home convertRect:at fromLayer:w.layer];
        [g refresh]; [g setNeedsLayout]; [g layoutIfNeeded];
        [home insertSublayer:g.layer below:h.cross];
        objc_setAssociatedObject(home, &kHeadKey, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // Room for the glass, and for the title a little further right.
    for (CALayer *k = home; k && k != w.layer && k.bounds.size.height < 60; k = k.superlayer) k.masksToBounds = NO;
    for (CALayer *k = h.title.superlayer; k && k != w.layer && k.bounds.size.height < 60; k = k.superlayer) k.masksToBounds = NO;
    gCross = h.cross; gTitle = h.title; gHeadGlass = g;
    HoldHeader();
    [CATransaction commit];
}

%group Headers
%hook UIViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    // Drawn a little later, in the background: looked for a few times.
    static NSUInteger round; NSUInteger mine = ++round;
    for (NSNumber *t in @[ @.02, @.15, @.4, @1, @2.5 ]) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (mine == round) TRY(LayoutHeader()); });
}
%end
%end

// ------------------------------------------------ Select and "..." in Photos ---

// In the Library these two float over the pictures, in no bar at all. They get the size and the
// places they have in an album. What is inside them moves, not they themselves: Photos places them.
static NSHashTable<UIView *> *gLoose;
static int gLooseBusy;

static CGRect LooseGlass(UIView *v) {   // where its glass is seen, in the pill
    RGGlassView *g = [objc_getAssociatedObject(v, &kGlassKey) firstObject];
    return g && !g.hidden ? CGRectOffset(g.frame, v.layer.sublayerTransform.m41, 0) : CGRectNull;
}

static CGRect LooseGlyphs(UIView *v, BOOL *text) {
    CGRect q = Glyphs(v, v, text);
    if (CGRectIsNull(q)) { q = Drawn(v); *text = !CGRectIsNull(q) && q.size.width > 32; }
    return q;
}

static CGPoint LooseAt(UIView *v) { return [v convertPoint:CGPointMake(CGRectGetMidX(v.bounds), CGRectGetMidY(v.bounds)) toView:nil]; }

// iOS allows nothing directly inside an effect view, only in its content.
static UIView *Host(UIView *v) { return [v isKindOfClass:UIVisualEffectView.class] ? ((UIVisualEffectView *)v).contentView : v; }

static void LayoutLoose(UIWindow *w) {
    // Of all small blurred pills only those in the top right corner, on one line with a word
    // (Select, Cancel): the "..." on the cards of the Months and Days pages stay as they are.
    NSMutableArray<UIView *> *near = [NSMutableArray new], *all = [NSMutableArray new];
    CGFloat line = -1;
    for (UIView *v in gLoose) {
        if (v.window != w || v.hidden || v.alpha < .01) continue;
        CGPoint c = LooseAt(v);
        if (c.x < w.bounds.size.width / 2 || c.x > w.bounds.size.width || c.y < 30 || c.y > 150) continue;
        [near addObject:v];
        BOOL text = NO;
        if (!CGRectIsNull(LooseGlyphs(v, &text)) && text) line = c.y;
    }
    if (line < 0) return;
    for (UIView *v in near) if (fabs(LooseAt(v).y - line) < 5) [all addObject:v];
    [all sortUsingComparator:^NSComparisonResult(UIView *x, UIView *y) { return [@(LooseAt(y).x) compare:@(LooseAt(x).x)]; }];
    CGFloat edge = w.bounds.size.width - kBarMargin;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    for (UIView *v in all) {
        if (!TakePill(v)) continue;
        if (!objc_getAssociatedObject(v, &kLooseKey)) {
            objc_setAssociatedObject(v, &kLooseKey, @1, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            // The views around it may end where the small pill ended; touches on the glass must get through them.
            int up = 0;
            for (UIView *k = v.superview; k && k != w && up < 8 && (k.bounds.size.height < 120 || k.bounds.size.width < w.bounds.size.width - 1); k = k.superview, up++)
                if (!objc_getAssociatedObject(k, &kLooseKey)) objc_setAssociatedObject(k, &kLooseKey, @2, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        v.layer.sublayerTransform = CATransform3DIdentity;
        BOOL text = NO;
        CGRect g = LooseGlyphs(v, &text);
        if (CGRectIsNull(g)) continue;
        CGFloat wide = text ? g.size.width + 2 * kTextPad : kGlassButton, x = edge - wide / 2;
        CGFloat dx = x - [v convertPoint:CGPointMake(CGRectGetMidX(g), 0) toView:nil].x;
        if (fabs(dx) > 70) continue;
        NSMutableArray<RGGlassView *> *pool = GlassPool(v);
        if (!pool.count) [pool addObject:[[RGGlassView alloc] initWithStyle:RGStyleGlass]];
        RGGlassView *glass = pool[0];
        glass.layer.zPosition = -1;
        if (glass.superview != Host(v)) [Host(v) insertSubview:glass atIndex:0];
        for (UIView *k = v; k && k != w && k.bounds.size.height < 60; k = k.superview) if (k.clipsToBounds) k.clipsToBounds = NO;
        CGRect to = CGRectMake(CGRectGetMidX(g) - wide / 2, CGRectGetMidY(v.bounds) - kGlassButton / 2, wide, kGlassButton);
        [UIView performWithoutAnimation:^{ Place(glass, to); [glass layoutIfNeeded]; }];
        v.layer.sublayerTransform = CATransform3DMakeTranslation(dx, 0, 0);
        edge = x - wide / 2 - 10;
    }
    [CATransaction commit];
}

static void LoosePill(UIVisualEffectView *e) {
    UIWindow *w = e.window;
    CGSize z = e.bounds.size;
    if (!w || gLooseBusy || !RG.enabled || !RG.appOn || !RG.navBars || z.height < 22 || z.height > 40 || z.width < 22 || z.width > 150) return;
    UIView *v = e;   // the whole pill: as far up as it stays the same size
    while (v.superview && fabs(v.superview.bounds.size.height - z.height) < 4 && fabs(v.superview.bounds.size.width - z.width) < 4) v = v.superview;
    if (![gLoose containsObject:v]) {
        if (!Blurs(e) || Ancestor(v, UINavigationBar.class, 14) || Ancestor(v, UIToolbar.class, 14) || Ancestor(v, UITabBar.class, 14) || Ancestor(v, UICollectionViewCell.class, 14)) return;
        if (!gLoose) gLoose = [NSHashTable weakObjectsHashTable];
        [gLoose addObject:v];
    }
    gLooseBusy++;
    Work(v, ^{ LayoutLoose(w); });
    gLooseBusy--;
}

// Photos also moves and swaps these without laying them out again: looked at now and then, only
// while something happens on screen.
static void WatchLoose(void) {
    CFRunLoopObserverRef o = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting, true, 1000002, ^(CFRunLoopObserverRef ob, CFRunLoopActivity a) {
        static CFTimeInterval last;
        CFTimeInterval now = CACurrentMediaTime();
        if (gLooseBusy) return;
        // Before every frame, so nothing is seen in its old look first; less often while scrolling.
        BOOL often = ![NSRunLoop.mainRunLoop.currentMode isEqualToString:UITrackingRunLoopMode];
        if (often || now - last >= .2) TRY(LateButtons());
        if (now - last < .2) return;
        last = now;
        if (!gLoose.count) return;
        UIWindow *w = nil;
        for (UIView *v in gLoose) if (v.window) { w = v.window; break; }
        if (!w) return;
        gLooseBusy++;
        TRY(LayoutLoose(w));
        gLooseBusy--;
    });
    CFRunLoopAddObserver(CFRunLoopGetMain(), o, kCFRunLoopCommonModes);
    CFRelease(o);
}

// --------------------------------------------- the bar Weather draws itself ---

// On iOS 16 and 17 it is no bar to iOS, only parts next to each other in one big view: a blur over
// the whole width, a thin line, the map, the page dots and the list. iOS 27 has no bar there: three
// pieces of glass float over the page (measured: 48 high, 28 from the edges), and the page goes on
// under them.
static BOOL gWeather;
static __weak UIView *gSkyHost;                 // the big view
static __weak UIView *gSkyBar;
static RGGlassView *gSkyGlass[3];               // map, dots, list
static CGPoint gSkyFrom[3]; static CGRect gSkyAt[3];   // where Weather put a symbol, where its glass is (window)
static CFTimeInterval gSkyLooked;
static char kNudgeKey;

static BOOL IsSkyBar(UIView *v, CGSize z) {
    static Class backdrop; if (!backdrop) backdrop = NSClassFromString(@"CABackdropLayer");
    CGRect f = v.frame;
    return backdrop && [v.layer isKindOfClass:backdrop] && fabs(f.size.width - z.width) < 1 && f.size.height > 40 && f.size.height < 110 && fabs(CGRectGetMaxY(f) - z.height) < 1.5;
}

static UIView *FindSky(UIView *v, CGSize z, int depth) {
    if (v.hidden || fabs(v.bounds.size.width - z.width) > 1 || fabs(v.bounds.size.height - z.height) > 1) return nil;
    for (UIView *k in v.subviews) if (IsSkyBar(k, z)) return v;
    if (depth > 0) for (UIView *k in v.subviews) { UIView *f = FindSky(k, z, depth - 1); if (f) return f; }
    return nil;
}

static UIView *Inner(UIView *v, NSString *name, int depth) {
    if (IsClass(v, name)) return v;
    if (depth > 0) for (UIView *k in v.subviews) { UIView *f = Inner(k, name, depth - 1); if (f) return f; }
    return nil;
}

// The pages end where the bar started; now they go on to the end of the screen. While a page scrolls,
// SwiftUI cuts it off again for every frame, after us (0.1.16 to 0.2.5): these layers stay open.
static char kOpenKey;
static BOOL gSkyOn;
static void Unclip(UIView *v, UIView *host, CGFloat end, int depth) {
    CGRect f = [v convertRect:v.bounds toView:host];
    if (fabs(CGRectGetMaxY(f) - end) > 1.5) return;
    if (v.clipsToBounds) { objc_setAssociatedObject(v.layer, &kOpenKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC); v.clipsToBounds = NO; }
    if (depth > 0) for (UIView *k in v.subviews) Unclip(k, host, end, depth - 1);
}

// Moves a part so that its middle is where it should be, and returns where Weather had it.
static CGPoint Nudge(UIView *v, CGPoint now, CGPoint want) {
    NSArray *old = objc_getAssociatedObject(v, &kNudgeKey);   // where we left it, and how far that was
    CGPoint p = v.layer.position, by = CGPointZero;
    if (old && fabs([old[0] CGPointValue].x - p.x) < .1 && fabs([old[0] CGPointValue].y - p.y) < .1) by = [old[1] CGPointValue];
    CGFloat dx = want.x - now.x, dy = want.y - now.y;
    CGPoint from = CGPointMake(now.x - by.x, now.y - by.y);
    if (fabs(dx) > 40 || fabs(dy) > 40 || (fabs(dx) < .3 && fabs(dy) < .3)) return from;
    p.x += dx; p.y += dy; by.x += dx; by.y += dy;
    v.layer.position = p;
    objc_setAssociatedObject(v, &kNudgeKey, @[ [NSValue valueWithCGPoint:p], [NSValue valueWithCGPoint:by] ], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return from;
}

static void SkyOff(void) {
    gSkyOn = NO;
    for (int i = 0; i < 3; i++) { gSkyAt[i] = CGRectNull; if (gSkyGlass[i].layer.superlayer) [gSkyGlass[i].layer removeFromSuperlayer]; }
}

static void LayoutSky(void) {
    UIView *host = gSkyHost, *bar = gSkyBar;
    if (!host.window || bar.superview != host || !IsSkyBar(bar, host.bounds.size)) {
        host = bar = nil;
        if (CACurrentMediaTime() - gSkyLooked > .1) {
            gSkyLooked = CACurrentMediaTime();
            for (UIScene *c in UIApplication.sharedApplication.connectedScenes) if ([c isKindOfClass:UIWindowScene.class]) for (UIWindow *w in ((UIWindowScene *)c).windows)
                if (!host && !w.hidden && w.rootViewController.viewIfLoaded) host = FindSky(w.rootViewController.view, w.bounds.size, 8);
            for (UIView *k in host.subviews) if (IsSkyBar(k, host.bounds.size)) bar = k;
        }
        gSkyHost = host; gSkyBar = bar;
    }
    CGSize z = host.bounds.size;
    CGRect b = bar.frame;
    UIView *part[3] = { nil, nil, nil }, *line = nil;
    BOOL after = NO;
    if (bar && z.width < z.height) for (UIView *k in host.subviews) {
        if (k == bar) { after = YES; continue; }
        CGRect f = k.frame;
        CGPoint c = CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f));
        if (!after) continue;
        if (f.size.height < 1.1 && f.size.width > z.width - 1 && fabs(f.origin.y - b.origin.y) < 1.5) line = k;
        else if (c.y > b.origin.y - 34 && c.y < CGRectGetMaxY(b)) {
            if (f.size.width > 10 && f.size.width < 46 && f.size.height > 10 && f.size.height < 46) {
                if (c.x < z.width * .25) part[0] = k; else if (c.x > z.width * .75) part[2] = k;
            } else if (Inner(k, @"UIPageControl", 2)) part[1] = k;
        }
    }
    if (!part[0] || !part[2]) { if (bar.hidden) bar.hidden = NO; SkyOff(); return; }

    gSkyOn = YES;
    // The page first: everything in front of which the bar stood.
    for (UIView *k in host.subviews) { if (k == bar) break; Unclip(k, host, b.origin.y, 7); }
    if (!bar.hidden) bar.hidden = YES;
    if (line && !line.hidden) line.hidden = YES;

    const CGFloat size = kMiniSize;
    CGFloat y = b.size.height > 64 ? CGRectGetMaxY(b) - kMiniMargin - size / 2 : CGRectGetMidY(b);
    CGRect at[3] = { CGRectMake(kMiniMargin, y - size / 2, size, size), CGRectNull, CGRectMake(z.width - kMiniMargin - size, y - size / 2, size, size) };
    UIView *dots = part[1] ? Inner(part[1], @"_UIPageControlIndicatorContentView", 4) : nil;
    CGRect d = dots ? [dots convertRect:dots.bounds toView:host] : CGRectNull;
    if (dots && d.size.width > 1) {
        CGFloat w = MIN(MAX(d.size.width + 37, 51), z.width - 2 * (kMiniMargin + size + 10));
        at[1] = CGRectMake((z.width - w) / 2, y - size / 2, w, size);
    }
    for (int i = 0; i < 3; i++) {
        if (!part[i] || CGRectIsNull(at[i])) { gSkyAt[i] = CGRectNull; if (gSkyGlass[i].layer.superlayer) [gSkyGlass[i].layer removeFromSuperlayer]; continue; }
        CGRect f = i == 1 ? d : part[i].frame;
        CGPoint from = Nudge(part[i], CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f)), CGPointMake(CGRectGetMidX(at[i]), y));
        gSkyFrom[i] = [host convertPoint:from toView:nil];
        gSkyAt[i] = [host convertRect:at[i] toView:nil];
        if (!gSkyGlass[i]) {
            gSkyGlass[i] = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
            gSkyGlass[i].overrideUserInterfaceStyle = UIUserInterfaceStyleDark;   // white symbols, day and night
        }
        RGGlassView *g = gSkyGlass[i];
        // Only its layer: SwiftUI counts the views in there.
        if (g.layer.superlayer != host.layer) { g.frame = at[i]; [g refresh]; [g layoutIfNeeded]; [host.layer insertSublayer:g.layer above:bar.layer]; }
        // The order in there isn't kept: SwiftUI puts its parts back in by number, and a layer it doesn't
        // know about ends up on top of them (0.1.12 to 0.1.15 hid the symbols that way).
        if (g.layer.zPosition != .5) g.layer.zPosition = .5;
        if (part[i].layer.zPosition != 1) part[i].layer.zPosition = 1;
        Place(g, at[i]);
        [g layoutIfNeeded];
        CGFloat alpha = bar.alpha * part[i].alpha;
        if (!Same(g.alpha, alpha)) g.alpha = alpha;
    }
}

static void WatchSky(void) {
    for (int i = 0; i < 3; i++) gSkyAt[i] = CGRectNull;
    CFRunLoopObserverRef o = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting | kCFRunLoopExit, true, 1000003, ^(CFRunLoopObserverRef ob, CFRunLoopActivity a) {
        if (!RG.enabled || !RG.appOn || !RG.toolbars || UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) return;
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        TRY(LayoutSky());
        [CATransaction commit];
    });
    CFRunLoopAddObserver(CFRunLoopGetMain(), o, kCFRunLoopCommonModes);
    CFRelease(o);
}

// The two buttons still take touches where Weather put them. A touch that starts on their glass
// counts as one on the symbol's old place.
static BOOL SkyTouch(UIWindow *w, CGPoint p, CGPoint *by) {
    UIView *host = gSkyHost;
    if (!w || host.window != w || w.rootViewController.presentedViewController) return NO;
    for (int i = 0; i < 3; i += 2) if (!CGRectIsNull(gSkyAt[i]) && gSkyGlass[i].alpha > .5 && CGRectContainsPoint(CGRectInset(gSkyAt[i], -4, -4), p)) {
        *by = CGPointMake(gSkyFrom[i].x - p.x, gSkyFrom[i].y - p.y);
        return YES;
    }
    return NO;
}

static CGPoint gTouchBy;
static __weak UITouch *gTouched; static CFTimeInterval gTouchedAt;

%group Sky
%hook CALayer
- (void)setMasksToBounds:(BOOL)m { %orig(m && !(gSkyOn && objc_getAssociatedObject(self, &kOpenKey))); }
%end
%hook UIWindow
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
    CGPoint by;
    return SkyTouch(self, p, &by) ? %orig(CGPointMake(p.x + by.x, p.y + by.y), e) : %orig;
}
- (void)sendEvent:(UIEvent *)e {
    if (e.type == UIEventTypeTouches) for (UITouch *t in e.allTouches) if (t.phase == UITouchPhaseBegan) {
        if (t == gTouched && t.timestamp == gTouchedAt) continue;
        if (t == gTouched) gTouched = nil;
        CGPoint by;
        if (SkyTouch(t.window, [t locationInView:nil], &by)) { gTouchBy = by; gTouched = t; gTouchedAt = t.timestamp; }
    }
    %orig;
}
%end
%hook UITouch
- (CGPoint)locationInView:(UIView *)v { CGPoint p = %orig; if (gTouched == self) { p.x += gTouchBy.x; p.y += gTouchBy.y; } return p; }
- (CGPoint)preciseLocationInView:(UIView *)v { CGPoint p = %orig; if (gTouched == self) { p.x += gTouchBy.x; p.y += gTouchBy.y; } return p; }
- (CGPoint)previousLocationInView:(UIView *)v { CGPoint p = %orig; if (gTouched == self) { p.x += gTouchBy.x; p.y += gTouchBy.y; } return p; }
%end
%end

// ------------------------------------------------- buttons on a map ---

// Find My and Maps: the squares over the right edge of the map. On iOS 27 a pair is one standing
// capsule without a line in it, a single one is a circle, and their symbols are white (or black).
static BOOL gMap;
static char kMapKey;
static NSHashTable<UIVisualEffectView *> *gMapBlurs;

static void MapInk(UIView *v) {
    if ([v isKindOfClass:RGGlassView.class]) return;
    UITraitCollection *t = v.traitCollection;
    CGSize z = v.bounds.size;
    if (MIN(z.width, z.height) <= 1.5 && MAX(z.width, z.height) > 20) { if (v.alpha > 0) v.alpha = 0; return; }   // the line between two
    if ([v isKindOfClass:UILabel.class]) { UILabel *l = (UILabel *)v; if (!Grey(l.textColor, t)) l.textColor = UIColor.labelColor; }
    else if (!Grey(v.tintColor, t)) v.tintColor = UIColor.labelColor;
    if ([v isKindOfClass:UIButton.class]) { UIButton *b = (UIButton *)v; UIColor *c = [b titleColorForState:UIControlStateNormal]; if (c && b.currentTitle.length && !Grey(c, t)) [b setTitleColor:UIColor.labelColor forState:UIControlStateNormal]; }
    for (UIView *k in v.subviews) MapInk(k);
}

static void MapPill(UIVisualEffectView *e) {
    UIWindow *w = e.window;
    CGSize z = e.bounds.size;
    if (!w || !RG.enabled || !RG.appOn || !RG.navBars || z.width < 36 || z.width > 54 || z.height < 36 || z.height > 110) return;
    CGPoint c = [e convertPoint:CGPointMake(z.width / 2, z.height / 2) toView:nil];
    if (c.x < w.bounds.size.width * .75 || c.x > w.bounds.size.width) return;
    if (Ancestor(e, UINavigationBar.class, 14) || Ancestor(e, UIToolbar.class, 14) || Ancestor(e, UITabBar.class, 14) || Ancestor(e, UIScrollView.class, 14)) return;
    UIView *v = e, *old = [(NSHashTable *)objc_getAssociatedObject(e, &kMapKey) anyObject];   // all the buttons that stand together
    // Only as far as it stays the same size, and never into the column the buttons stand in: that is as
    // small as one button while the page is being built, and the glass ended up in there (0.1.13).
    while (v.superview && ![v.superview isKindOfClass:UIStackView.class] && fabs(v.superview.bounds.size.width - z.width) < 3 && fabs(v.superview.bounds.size.height - z.height) < 3) v = v.superview;
    // 3D shows up later, in the same column: by then its blur was already refused as part of the pair's
    // glass, so being in there counts as well.
    if (!old && !Blurs(e) && !InPill(e)) return;
    if (!gMapBlurs) gMapBlurs = [NSHashTable weakObjectsHashTable];
    [gMapBlurs addObject:e];
    if (old && old != v) for (RGGlassView *g in GlassPool(old)) g.hidden = YES;
    NSMutableArray<UIView *> *look = [NSMutableArray new];
    if (!PillLook(v, look)) return;
    gPills = YES;
    objc_setAssociatedObject(v, &kPillKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (old != v) {   // remembered without holding on to it
        NSHashTable *box = [NSHashTable weakObjectsHashTable]; [box addObject:v];
        objc_setAssociatedObject(e, &kMapKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    // The glass first: whatever goes wrong here, a button never stands there without a background.
    NSMutableArray<RGGlassView *> *pool = GlassPool(v);
    if (!pool.count) [pool addObject:[[RGGlassView alloc] initWithStyle:RGStyleGlass]];
    RGGlassView *g = pool[0];
    UIView *home = Host(v);
    g.hidden = NO;
    g.layer.zPosition = -1;
    if (g.layer.superlayer != home.layer) {
        TRY([home insertSubview:g atIndex:0]);
        if (g.layer.superlayer != home.layer) {   // Maps' cards don't take a view they don't know, only its layer
            if (g.superview) [g removeFromSuperview];
            g.overrideUserInterfaceStyle = RGIsDark(v) ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
            [home.layer insertSublayer:g.layer atIndex:0];
        }
    }
    [UIView performWithoutAnimation:^{ Place(g, v.bounds); [g layoutIfNeeded]; }];
    if (g.layer.superlayer == home.layer) {
        for (UIView *k in look) {
            if ([k isKindOfClass:UIVisualEffectView.class]) StopBlur((UIVisualEffectView *)k);
            if (k.backgroundColor) k.backgroundColor = UIColor.clearColor;
            k.layer.borderWidth = 0;
        }
        for (UIView *k = e; k; k = k.superview) {
            CGFloat r = MIN(k.bounds.size.width, k.bounds.size.height) / 2;
            if (k.layer.cornerRadius > 0 && !Same(k.layer.cornerRadius, r)) k.layer.cornerRadius = r;
            k.layer.shadowOpacity = 0;
            if (k == v) break;
        }
        TRY(MapInk(v));
    }
    [CATransaction commit];
}

// The app shows, hides and moves these without laying the blur out again: looked at now and then, only
// while something happens on screen.
static void WatchMap(void) {
    CFRunLoopObserverRef o = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting, true, 1000002, ^(CFRunLoopObserverRef ob, CFRunLoopActivity a) {
        static CFTimeInterval last;
        CFTimeInterval now = CACurrentMediaTime();
        if (!gMapBlurs.count || now - last < .2) return;
        last = now;
        for (UIVisualEffectView *e in gMapBlurs.allObjects) {
            UIView *v = [(NSHashTable *)objc_getAssociatedObject(e, &kMapKey) anyObject];
            RGGlassView *g = v ? GlassPool(v).firstObject : nil;
            if (!e.window || e.bounds.size.height < 36) continue;
            if (!g || g.hidden || g.layer.superlayer != Host(v).layer || !Same(g.bounds.size.height, e.bounds.size.height) || !Same(g.bounds.size.width, e.bounds.size.width) || Blurs(e)) Work(e, ^{ MapPill(e); });
        }
    });
    CFRunLoopAddObserver(CFRunLoopGetMain(), o, kCFRunLoopCommonModes);
    CFRelease(o);
}

static UIView *AControl(UIView *v, int depth) {
    if ([v isKindOfClass:UIControl.class] && v.userInteractionEnabled && !v.hidden) return v;
    if (depth > 0) for (UIView *k in v.subviews) { UIView *c = AControl(k, depth - 1); if (c) return c; }
    return nil;
}

%group BackEffectsGroup
%hook UIVisualEffectView
- (void)setBackgroundEffects:(NSArray *)e { %orig(e.count && InPill(self) ? @[] : e); }
%end
%end

// The button gets its label and its fill back while the bar is being laid out, after the bar's own turn.
// Without this the old look was seen for one frame, a second after deleting.
static void ButtonWasBuilt(UIView *v) {
    UIView *stack = v;
    for (int i = 0; stack && i < 9 && !IsClass(stack, @"_UIButtonBarStackView"); i++) stack = stack.superview;
    if (!stack.window || !IsClass(stack, @"_UIButtonBarStackView") || ![gStacks containsObject:stack]) return;
    if (StackIsLate((UIStackView *)stack)) Work(stack, ^{ LayoutStack((UIStackView *)stack); });
}

// The title bar is the same one as on the page before, with a strip there and none over a photo.
static void LookAtBar(UIViewController *photo) {
    static __weak UINavigationBar *last;
    UINavigationBar *b = photo.navigationController.navigationBar ?: last; if (!b) return;
    last = b;
    for (UIView *k in b.subviews) if (IsClass(k, @"_UIBarBackground") || IsClass(k, @"_UINavigationBarContentView")) [k setNeedsLayout];
}

%group PhotosViewer
%hook PUOneUpViewController
- (void)viewWillAppear:(BOOL)a { %orig; TRY(LookAtBar((UIViewController *)self)); }
- (void)viewDidAppear:(BOOL)a { %orig; TRY(LookAtBar((UIViewController *)self)); }
- (void)viewWillDisappear:(BOOL)a { %orig; TRY(LookAtBar((UIViewController *)self)); }
- (void)viewDidDisappear:(BOOL)a { %orig; TRY(LookAtBar((UIViewController *)self)); }
%end
%end

%group BarCut
%hook _UINavigationBarContentView
- (void)setClipsToBounds:(BOOL)y { %orig; if (y && !gUncutting) TRY({ UINavigationBar *b = (UINavigationBar *)Ancestor((UIView *)self, UINavigationBar.class, 4); if (b) RGPhotoBarLook(b); }); }
%end
%hook UINavigationBar
- (void)setClipsToBounds:(BOOL)y { %orig; if (y && !gUncutting) TRY(RGPhotoBarLook(self)); }
- (void)didAddSubview:(UIView *)v { %orig; TRY(if (!gUncutting && ![v isKindOfClass:RGGlassView.class]) { __weak UINavigationBar *b = self; dispatch_async(dispatch_get_main_queue(), ^{ if (b) TRY(RGPhotoBarLook(b)); }); }); }
%end
%end

%group DateLines
%hook PXNavigationTitleView
- (void)setVerticalSizeClass:(NSInteger)c { %orig(c == UIUserInterfaceSizeClassCompact && objc_getAssociatedObject(self, &kTwoKey) ? UIUserInterfaceSizeClassRegular : c); }
%end
%end

%group PhotosButtons
%hook PXCuratedLibraryOverlayButton
- (void)layoutSubviews { %orig; TRY(ButtonWasBuilt((UIView *)self)); }
%end
%hook _UISystemBackgroundView
- (void)layoutSubviews { %orig; TRY(ButtonWasBuilt((UIView *)self)); }
%end
%end

%group PhotosPills
%hook UIView
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
    if (!gLoose.count) return %orig;
    int kind = [objc_getAssociatedObject(self, &kLooseKey) intValue];
    if (!kind) return %orig;
    if (kind == 2) {
        if (!self.hidden && self.alpha > .01 && self.userInteractionEnabled) for (UIView *v in gLoose) {
            if (v.hidden || v.alpha < .01 || ![v isDescendantOfView:self]) continue;
            CGPoint q = [self convertPoint:p toView:v];
            if (CGRectContainsPoint(LooseGlass(v), q)) { UIView *hit = [v hitTest:q withEvent:e]; if (hit) return hit; }
        }
        return %orig;
    }
    CGRect r = LooseGlass(self);
    if (CGRectIsNull(r) || self.hidden || self.alpha < .01 || !self.userInteractionEnabled) return %orig;
    if (!CGRectContainsPoint(r, p)) return nil;
    CGPoint mid = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
    UIView *hit = %orig(mid, e);
    return [hit isKindOfClass:UIControl.class] ? hit : AControl(self, 5) ?: hit;
}
%end
%end

// ------------------------------------------------------- shrink on scrolling ---

// Small once the page is scrolled, up or down, and it stays that until the page is back at its top. Or until it is tapped, another
// tab is picked or the page is left. Tapped while the page still moves, it stays large until the page has come to rest, however
// often it is pushed on; only the next scrolling makes it small again. (Up to 0.3.19 only the way down did, as on iOS 27.0.1, and it
// did at once: a tap on the way down opened the bar for a twentieth of a second.)
// The circle, held: this app's two switches. While a finger is on it or the menu is open, the bar stays small.
static NSHashTable<RGCircle *> *sCircles;
@implementation RGCircle { BOOL _open; }
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        if (!sCircles) sCircles = [NSHashTable weakObjectsHashTable];
        [sCircles addObject:self];
        self.contextMenuInteractionEnabled = YES;   // with this alone a tap is still a tap
    }
    return self;
}
- (BOOL)busy { return self.window && (_open || self.tracking); }
- (UIContextMenuConfiguration *)contextMenuInteraction:(UIContextMenuInteraction *)i configurationForMenuAtLocation:(CGPoint)p {
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *more) {
        BOOL shrink = RG.shrink, expand = RG.expand;
        UIAction *a = [UIAction actionWithTitle:@"Shrink Tab Bar on Scroll" image:nil identifier:nil handler:^(UIAction *x) { RGAskSwitches(!shrink, expand); if (shrink) RGTabsGrow(); }];
        UIAction *b = [UIAction actionWithTitle:@"Expand When Scrolling Stops" image:nil identifier:nil handler:^(UIAction *x) { RGAskSwitches(shrink, !expand); }];
        a.state = shrink ? UIMenuElementStateOn : UIMenuElementStateOff; b.state = expand ? UIMenuElementStateOn : UIMenuElementStateOff;
        return [UIMenu menuWithTitle:@"" children:@[ a, b ]];
    }];
}
// Nothing of its own behind the symbol: the glass under it stays where it is.
- (UITargetedPreview *)bare {
    if (!self.window) return nil;
    UIPreviewParameters *p = [UIPreviewParameters new];
    p.backgroundColor = UIColor.clearColor; p.visiblePath = [UIBezierPath bezierPathWithOvalInRect:self.bounds]; p.shadowPath = [UIBezierPath bezierPath];
    return [[UITargetedPreview alloc] initWithView:self parameters:p];
}
- (UITargetedPreview *)contextMenuInteraction:(UIContextMenuInteraction *)i previewForHighlightingMenuWithConfiguration:(UIContextMenuConfiguration *)c { return [self bare]; }
- (UITargetedPreview *)contextMenuInteraction:(UIContextMenuInteraction *)i previewForDismissingMenuWithConfiguration:(UIContextMenuConfiguration *)c { return [self bare]; }
- (void)contextMenuInteraction:(UIContextMenuInteraction *)i willDisplayMenuForConfiguration:(UIContextMenuConfiguration *)c animator:(id<UIContextMenuInteractionAnimating>)a { [super contextMenuInteraction:i willDisplayMenuForConfiguration:c animator:a]; _open = YES; }
- (void)contextMenuInteraction:(UIContextMenuInteraction *)i willEndForConfiguration:(UIContextMenuConfiguration *)c animator:(id<UIContextMenuInteractionAnimating>)a { [super contextMenuInteraction:i willEndForConfiguration:c animator:a]; _open = NO; }
@end
static BOOL CircleHeld(void) { for (RGCircle *c in sCircles) if ([c busy]) return YES; return NO; }

static __weak UIScrollView *sMoving; static __weak UIView *sSmall;   // a tab bar or a toolbar
static CFTimeInterval sMovedAt; static CGFloat sFrom;   // where this scrolling began
static BOOL sKept;   // tapped while the page moves

static UITabBarController *TabController(UIViewController *c) {
    if ([c isKindOfClass:UITabBarController.class]) return (UITabBarController *)c;
    for (UIViewController *k in c.childViewControllers) { UITabBarController *t = TabController(k); if (t) return t; }
    return nil;
}

static UIView *RowIn(UIView *v, int depth) {   // a toolbar whose symbols stand in one row
    if (v.hidden || v.alpha < .01) return nil;
    if ([v isKindOfClass:UIToolbar.class]) return objc_getAssociatedObject(v, &kRowKey) && ToolbarOn((UIToolbar *)v) && AtBottom(v) ? v : nil;
    if ([v isKindOfClass:UIScrollView.class]) return nil;
    if (depth > 0) for (UIView *k in v.subviews.reverseObjectEnumerator) { UIView *t = RowIn(k, depth - 1); if (t) return t; }
    return nil;
}
static UIView *StackIn(UIView *v, int depth) {
    if (IsClass(v, @"_UIButtonBarStackView")) return v;
    if (depth > 0) for (UIView *k in v.subviews) { UIView *t = StackIn(k, depth - 1); if (t) return t; }
    return nil;
}
static void SetRow(UIView *bar, BOOL mini) {
    if ((objc_getAssociatedObject(bar, &kMiniKey) != nil) == mini) return;
    objc_setAssociatedObject(bar, &kMiniKey, mini ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIView *stack = StackIn(bar, 5);
    if (!stack) return;
    [stack setNeedsLayout];
    Shrink(^{ [stack layoutIfNeeded]; });
}
static void SetSmall(UIView *bar, BOOL small) {
    if ([bar isKindOfClass:UITabBar.class]) SetMini((UITabBar *)bar, small); else SetRow(bar, small);
}

static BOOL IsSmall(UIView *bar) {
    return [bar isKindOfClass:UITabBar.class] ? TabState((UITabBar *)bar, NO).mini : objc_getAssociatedObject(bar, &kMiniKey) != nil;
}
static void Grow(void) { UIView *b = sSmall; sSmall = nil; if (b) TRY(SetSmall(b, NO)); }

void RGTabsGrow(void) { UIView *b = sSmall; if (b && IsSmall(b)) TRY(SetSmall(b, NO)) else Shrink(^{ RGChoicesSmall(NO); }); }   // sSmall stays: that is how a tap is told

static CGFloat TopOf(UIScrollView *v) { return -v.adjustedContentInset.top; }
static CGFloat EndOf(UIScrollView *v) { return v.contentSize.height + v.adjustedContentInset.bottom - v.bounds.size.height; }

// Not every way back tells: another page is opened, or a tap on the status bar brings this one to its top.
static void WhileSmall(void) {
    static BOOL waiting;
    if (waiting) return;
    waiting = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((RG.expand ? .1 : .25) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        waiting = NO;
        UIScrollView *v = sMoving; UIView *b = sSmall;
        if (!b) return;
        if (IsSmall(b) && CircleHeld()) { WhileSmall(); return; }
        if (!IsSmall(b)) { sSmall = nil; sKept = YES; if (v) sFrom = v.contentOffset.y; return; }   // tapped
        // Standing still, and no finger on it that might go on.
        if (RG.expand && v && !v.tracking && !v.dragging && !v.decelerating && CACurrentMediaTime() - sMovedAt > .3) { Grow(); return; }
        if (!v.window || v.contentOffset.y <= TopOf(v) + 4 || EndOf(v) - TopOf(v) < 80) Grow(); else WhileSmall();
    });
}

static void Scrolled(UIScrollView *v) {
    if (!RG.shrink || !v.window || !(v.dragging || v.decelerating)) return;
    CGFloat y = v.contentOffset.y, top = TopOf(v), end = EndOf(v);
    if (v.bounds.size.height < 300 || end - top < 80) return;   // small or sideways lists
    CFTimeInterval now = CACurrentMediaTime();
    if (v != sMoving && sMoving.window && now - sMovedAt < .1) return;   // one inside the other: the first counts
    static CGFloat was;
    if (v == sMoving && fabs(y - was) < .01) return;   // it is held, or set to where it is
    BOOL rested = v != sMoving || now - sMovedAt > .35; CGFloat start = v != sMoving ? y : was;
    sMoving = v; sMovedAt = now; was = y;
    if (sSmall && !IsSmall(sSmall)) { sSmall = nil; sKept = YES; sFrom = y; }   // tapped
    if (rested) { sKept = NO; sFrom = start; }   // a new scrolling
    if (y <= top + 4) { sFrom = top; if (sSmall) Grow(); return; }
    if (sKept || sSmall || y > end - 4 || fabs(y - sFrom) < 24) return;   // pulling at the end isn't scrolling
    if (y < sFrom && y - top < 200) return;   // nearly at the top, where it is large anyway
    UIResponder *r = v;
    while (r && ![r isKindOfClass:UITabBarController.class]) r = r.nextResponder;
    UITabBarController *t = (UITabBarController *)r ?: TabController(v.window.rootViewController);
    UIView *bar = t.tabBar.window && !t.tabBar.hidden && AtBottom(t.tabBar) ? t.tabBar : nil;
    if (!bar) bar = RowIn(v.window, 14);
    if (!bar) return;
    SetSmall(bar, YES);
    if (!IsSmall(bar)) { sFrom = y; return; }
    sSmall = bar;
    WhileSmall();
}

%group Shrink
%hook UIScrollView
- (void)setContentOffset:(CGPoint)p { %orig; TRY(Scrolled(self)); }
%end
%end

%group BarButtons
%hook UIBarButtonItem
- (UIImage *)image { UIImage *i = %orig; return i ? PlainSymbol(i) : i; }
- (void)setImage:(UIImage *)i { %orig(i ? PlainSymbol(i) : i); }
%end
// A button lays its symbol out after the bar has been laid out; the glass is measured then.
%hook _UIButtonBarButton
// The app's colour often arrives after the layout. (Asking for a new layout here instead would
// go round forever if something sets the colour on every layout.)
- (UIView *)snapshotViewAfterScreenUpdates:(BOOL)after { return Picture((UIView *)self, after) ?: %orig; }
- (void)tintColorDidChange {
    %orig;
    UIView *me = (UIView *)self, *bar = ButtonBar(me, 8);
    if (bar) Work(me, ^{ TintButton(me, bar, BarOn(bar)); });
}
- (void)layoutSubviews {
    %orig;
    UIView *me = (UIView *)self, *host = me.superview;
    if ([host isKindOfClass:UIStackView.class]) Work(me, ^{ LayoutStack((UIStackView *)host); });
    else if (host) Work(me, ^{ LayoutBackButton(host); });
}
%end
%hook _UIModernBarButton
- (void)layoutSubviews {
    %orig;
    UIView *me = (UIView *)self, *bar = ButtonBar(me, 9);
    if (!bar || !Ancestor(me, NSClassFromString(@"_UIButtonBarButton"), 3)) return;
    Work(me, ^{ TintButton(me, bar, BarOn(bar)); });
}
%end
%hook UIVisualEffectView
- (void)setEffect:(UIVisualEffect *)e { %orig(e && InPill(self) ? nil : e); }
- (void)didMoveToWindow { %orig; if (gPhotos) TRY(LoosePill(self)); if (gMap) Work(self, ^{ MapPill(self); }); if (gPills && Blurs(self) && InPill(self)) StopBlur(self); }
- (void)layoutSubviews { %orig; if (gPhotos) TRY(LoosePill(self)); if (gMap) Work(self, ^{ MapPill(self); }); if (gPills && Blurs(self) && InPill(self)) StopBlur(self); }
%end
%hook _UITAMICAdaptorView
- (void)layoutSubviews {
    %orig;
    UIView *me = (UIView *)self, *host = me.superview;
    if (IsClass(host, @"_UIButtonBarStackView")) Work(me, ^{ LayoutStack((UIStackView *)host); });
}
%end
%hook _UIButtonBarStackView
- (void)layoutSubviews { %orig; Work((UIView *)self, ^{ LayoutStack((UIStackView *)self); }); }
// The page above has gone and the colours are back: the buttons that were laid out while they were grey get theirs now.
- (void)tintColorDidChange {
    %orig;
    UIView *me = (UIView *)self;
    if (me.window && me.tintAdjustmentMode == UIViewTintAdjustmentModeNormal) dispatch_async(dispatch_get_main_queue(), ^{ [me setNeedsLayout]; });
}
- (UIView *)snapshotViewAfterScreenUpdates:(BOOL)after { return Picture((UIView *)self, after) ?: %orig; }
%end
%end

// --------------------------------------------------------- navigation bars ---

// iOS 17 gives the blur of its bars as a list, and answers nil when asked for the effect: there the strip never came (0.3.1).
static BOOL Effects(UIVisualEffectView *e) {
    SEL s = NSSelectorFromString(@"backgroundEffects");
    NSArray *a = [e respondsToSelector:s] ? ((id (*)(id, SEL))[e methodForSelector:s])(e, s) : nil;
    return [a isKindOfClass:NSArray.class] && a.count > 0;
}

// The strip that appears under the title when the page is scrolled. It replaces the blur inside
// iOS's own effect views, so iOS keeps deciding when it shows.
static void LayoutStrip(UIView *background) {
    UINavigationBar *bar = [background.superview isKindOfClass:UINavigationBar.class] ? (UINavigationBar *)background.superview : nil;
    if (!bar) return;
    BOOL on = NavOn(bar);
    static char solid;
    BOOL clear = on && (InPreview(bar) || InPhoto(bar) || Chooses(bar));
    if (clear || objc_getAssociatedObject(background, &solid)) {   // no colour, no line
        objc_setAssociatedObject(background, &solid, clear ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        float a = clear ? 0 : 1;
        if (background.layer.opacity != a) background.layer.opacity = a;
    }
    for (UIVisualEffectView *e in background.subviews) {
        if (![e isKindOfClass:UIVisualEffectView.class]) continue;
        RGGlassView *strip = objc_getAssociatedObject(e, &kStripKey);
        BOOL here = on && (e.effect || Effects(e));
        if (!here && !strip) continue;
        if (here && !strip) {
            strip = [[RGGlassView alloc] initWithStyle:RGStyleStrip];
            objc_setAssociatedObject(e, &kStripKey, strip, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            e.layer.allowsGroupOpacity = NO;
        }
        Hide(strip, !here);
        for (UIView *s in e.subviews) if (s != e.contentView) Hide(s, here);
        if (here) {
            if (strip.superview != e.contentView) [e.contentView insertSubview:strip atIndex:0];
            Place(strip, e.contentView.bounds);
        }
    }
}

// A conversation in Messages has its own back and video buttons.
static void LayoutChatBar(UIView *c) {
    UINavigationBar *bar = (UINavigationBar *)Ancestor(c, UINavigationBar.class, 6);
    BOOL on = bar && NavOn(bar);
    if (!on && !objc_getAssociatedObject(c, &kGlassKey)) return;
    NSMutableArray<RGGlassView *> *pool = GlassPool(c);
    while (pool.count < 2) [pool addObject:[[RGGlassView alloc] initWithStyle:RGStyleGlass]];
    for (int i = 0; i < 2; i++) {
        SEL get = NSSelectorFromString(i ? @"rightItemView" : @"leftItemView");
        UIView *v = [c respondsToSelector:get] ? ((UIView *(*)(id, SEL))[c methodForSelector:get])(c, get) : nil;
        RGGlassView *g = pool[i];
        BOOL text = NO;
        CGRect u = [v isKindOfClass:UIView.class] && v.window && !v.hidden && v.alpha > .01 && [v isDescendantOfView:c] ? Glyphs(v, v, &text) : CGRectNull;
        BOOL here = on && !CGRectIsNull(u) && u.size.width > 2 && u.size.width < 150;
        Hide(g, !here);
        if ([v isKindOfClass:UIView.class]) TintButton(v, bar ?: c, here);
        if (!here) { if ([v isKindOfClass:UIView.class]) Move(v, 0, 0); continue; }
        if (g.superview != c) [c insertSubview:g atIndex:0];
        CGFloat was = v.transform.tx;
        CGRect q = [v convertRect:u toView:c];
        q.origin.x -= was;   // where it is without us
        CGFloat w = text || u.size.width > 34 ? u.size.width + 2 * kIconPad : kGlassButton;
        CGFloat x = i ? c.bounds.size.width - kBarMargin - w : kBarMargin, dx = x + w / 2 - CGRectGetMidX(q);
        if (fabs(dx) > 40) { dx = 0; x = CGRectGetMidX(q) - w / 2; }
        [UIView performWithoutAnimation:^{ Move(v, dx, 0); }];
        Place(g, CGRectMake(x, CGRectGetMidY(q) - kGlassButton / 2, w, kGlassButton));
    }
}

%group ChatBar
%hook CKNavigationBarCanvasView
- (void)layoutSubviews {
    if (objc_getAssociatedObject(self, &kGlassKey)) for (NSString *k in @[ @"leftItemView", @"rightItemView" ]) {
        SEL get = NSSelectorFromString(k);
        UIView *me = (UIView *)self, *v = [me respondsToSelector:get] ? ((UIView *(*)(id, SEL))[me methodForSelector:get])(me, get) : nil;
        if ([v isKindOfClass:UIView.class]) Unmove(v);
    }
    %orig;
    Work((UIView *)self, ^{ LayoutChatBar((UIView *)self); }); }
%end
%end

// ------------------------------------------------------------------ touches ---

// The glass is bigger than the button iOS made, and iOS only takes touches on the button. A touch
// anywhere on a piece of glass goes to the button on it that is closest.
static UIView *GlassTarget(UIView *v, UIView *bar, CGPoint p, int depth) {
    if (v.hidden || v.alpha < .01 || !v.userInteractionEnabled || [v isKindOfClass:RGGlassView.class] || [v isKindOfClass:UISearchBar.class]) return nil;
    NSArray *pool = objc_getAssociatedObject(v, &kGlassKey);
    if ([pool isKindOfClass:NSArray.class]) for (RGGlassView *g in pool) {
        if (g.hidden || !g.window) continue;
        CGRect r = [g convertRect:g.bounds toView:bar];
        if (!CGRectContainsPoint(r, p)) continue;
        if (IsClass(v, @"_UIButtonBarButton")) return v;
        UIView *best = nil; CGFloat far = CGFLOAT_MAX;
        for (UIView *k in [v isKindOfClass:UIStackView.class] ? ((UIStackView *)v).arrangedSubviews : v.subviews) {
            if (k.hidden || k.alpha < .01 || !k.userInteractionEnabled || k.bounds.size.width < 3 || [k isKindOfClass:RGGlassView.class] || !HasControl(k, 3)) continue;
            BOOL text = NO;
            CGRect q = Glyphs(k, k, &text);   // the symbol isn't always in the middle of its button
            CGFloat x = CGRectGetMidX([k convertRect:CGRectIsNull(q) ? k.bounds : q toView:bar]);
            if (x < CGRectGetMinX(r) - 12 || x > CGRectGetMaxX(r) + 12) continue;
            if (fabs(x - p.x) < far) { far = fabs(x - p.x); best = k; }
        }
        if (best) return best;
    }
    if (depth > 0) for (UIView *k in v.subviews.reverseObjectEnumerator) { UIView *t = GlassTarget(k, bar, p, depth - 1); if (t) return t; }
    return nil;
}

static UIView *GlassTouch(UIView *bar, CGPoint p, UIEvent *e, UIView *found) {
    if (bar.hidden || bar.alpha < .01 || !bar.userInteractionEnabled) return found;
    UIView *b = nil;
    for (UIView *k in bar.subviews.reverseObjectEnumerator) if ((b = GlassTarget(k, bar, p, 4))) break;
    if (!b || (found && [found isDescendantOfView:b])) return found;
    CGPoint q = [bar convertPoint:p toView:b];
    CGRect r = CGRectInset(b.bounds, 1, 1);
    q.x = MIN(MAX(q.x, CGRectGetMinX(r)), CGRectGetMaxX(r)); q.y = MIN(MAX(q.y, CGRectGetMinY(r)), CGRectGetMaxY(r));
    UIView *hit = [b hitTest:q withEvent:e];
    if (!hit) hit = [b hitTest:CGPointMake(CGRectGetMidX(b.bounds), CGRectGetMidY(b.bounds)) withEvent:e];
    return hit ?: ([b isKindOfClass:UIControl.class] ? b : found);
}

%group Touches
%hook UINavigationBar
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
    UIView *v = %orig;
    @try { return GlassTouch(self, p, e, v); } @catch (NSException *x) { return v; }
}
%end
%hook UIToolbar
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
    UIView *v = %orig;
    @try { return GlassTouch(self, p, e, v); } @catch (NSException *x) { return v; }
}
%end
// A finger that is still on the glass counts as still on the button.
%hook _UIButtonBarButton
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)e {
    if (%orig) return YES;
    UIView *me = (UIView *)self, *bar = ButtonBar(me, 8);
    if (!bar || ![me isKindOfClass:UIControl.class] || !((UIControl *)me).tracking) return NO;
    return GlassTarget(me.superview, bar, [me convertPoint:p toView:bar], 1) == me;
}
%end
%end

%group BackMask
%hook _UIButtonBarButton
- (void)setBackButtonMaskEnabled:(BOOL)m {
    UINavigationBar *bar = m ? (UINavigationBar *)Ancestor((UIView *)self, UINavigationBar.class, 5) : nil;
    %orig(m && !(bar && NavOn(bar)));
}
%end
%end

%group NavBars
%hook _UINavigationBarContentView
- (void)layoutSubviews {
    for (UIView *v in ((UIView *)self).subviews) if ([v isKindOfClass:UILabel.class] && objc_getAssociatedObject(v, &kTitleKey)) SetTitleShift(v, 0);
    %orig;
    UIView *me = (UIView *)self;
    // The back button, title and the three-dots sit a touch too close to a search bar under them; lift the
    // whole row 4 points. The search bar is iOS's own, a sibling of this view, so it stays where it is.
    UINavigationBar *navBar = (UINavigationBar *)Ancestor(me, UINavigationBar.class, 4);
    CGFloat up = navBar && NavOn(navBar) ? 4 : 0;
    CGAffineTransform t = CGAffineTransformMakeTranslation(0, -up);
    if (!CGAffineTransformEqualToTransform(me.transform, t)) me.transform = t;
    Work(me, ^{ LayoutBackButton(me); });
}
%end
%hook _UIBarBackground
- (void)setHidden:(BOOL)h { %orig(h || objc_getAssociatedObject(self, &kAwayKey)); }
- (void)layoutSubviews { %orig; Work((UIView *)self, ^{ LayoutStrip((UIView *)self); }); }
%end
// iOS 27 shows only the arrow on back buttons.
%hook UINavigationItem
- (instancetype)initWithTitle:(NSString *)title {
    UINavigationItem *i = %orig;
    i.backButtonDisplayMode = UINavigationItemBackButtonDisplayModeMinimal;
    return i;
}
%end
%end

// --------------------------------------------------------------- toolbars ---

%group Toolbars
%hook UIToolbar
- (void)layoutSubviews {
    %orig;
    Work(self, ^{
        BOOL on = ToolbarOn(self);
        if (!on && !objc_getAssociatedObject(self, &kStateKey)) return;
        objc_setAssociatedObject(self, &kStateKey, on ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        for (UIView *k in self.subviews) if ([k isKindOfClass:UIToolbar.class]) { HideStrip(self, ToolbarOn((UIToolbar *)k) && objc_getAssociatedObject(k, &kAllKey)); return; }   // it has no buttons of its own
        HideBackground(self, on && (objc_getAssociatedObject(self, &kAllKey) || InPreview(self)));
    });
}
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)e {
    if (%orig) return YES;
    if (!objc_getAssociatedObject(self, &kStateKey)) return NO;
    CGRect b = self.bounds; CGFloat lift = ToolbarLift(self);   // the glass reaches a little beyond the bar
    return CGRectContainsPoint(CGRectMake(0, -lift - (kRowHeight - kGlassButton) / 2, b.size.width, b.size.height + lift + kRowHeight - kGlassButton + RowDrop(self)), p);
}
%end
%end

// ----------------------------------------------------------- search fields ---

// iOS 27 ends a search with a round glass button with a cross, not the word Cancel. The button stays
// the app's own; its word is covered and the glass sits inside it, so it fades and moves along.
// Returns how much further the field's background may reach.
static CGFloat LayoutCancel(UISearchBar *bar, UITextField *f, BOOL on) {
    UIButton *b = nil;
    @try { b = [bar valueForKey:@"cancelButton"]; } @catch (NSException *e) {}
    if (![b isKindOfClass:UIButton.class]) return 0;
    RGGlassView *g = objc_getAssociatedObject(b, &kGlassKey);
    UIImageView *cross = objc_getAssociatedObject(b, &kCrossKey);
    CGFloat ext = 0;
    CGRect to = CGRectZero, field = [f convertRect:f.bounds toView:bar];
    if (on) on = b.superview && !b.hidden && b.bounds.size.width > 20 && b.currentTitle.length && !b.currentImage
        && bar.effectiveUserInterfaceLayoutDirection != UIUserInterfaceLayoutDirectionRightToLeft;
    if (on) {
        CGFloat edge = MAX(CGRectGetMinX(field), 8), x = bar.bounds.size.width - edge - kGlassButton;
        CGRect mine = [b convertRect:b.bounds toView:bar];
        CGFloat gap = x - CGRectGetMaxX(field);
        on = gap > 4 && gap < 90 && CGRectIntersectsRect(CGRectInset(mine, -12, 0), CGRectMake(x, CGRectGetMidY(field) - kGlassButton / 2, kGlassButton, kGlassButton));
        to = [b convertRect:CGRectMake(x, CGRectGetMidY(field) - kGlassButton / 2, kGlassButton, kGlassButton) fromView:bar];
        ext = on && gap > 10 && gap < 50 ? gap - 10 : 0;
    }
    if (!on) {
        if (g && !g.hidden) { Hide(g, YES); Hide(cross, YES); b.titleLabel.layer.mask = nil; }
        return 0;
    }
    if (!g) {
        g = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
        g.layer.zPosition = -1;
        cross = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"xmark" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightMedium]]];
        cross.tintColor = UIColor.labelColor;
        cross.contentMode = UIViewContentModeCenter;
        cross.userInteractionEnabled = NO;
        objc_setAssociatedObject(b, &kGlassKey, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(b, &kCrossKey, cross, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (g.superview != b) [b insertSubview:g atIndex:0];
    if (cross.superview != b) [b addSubview:cross];
    Hide(g, NO); Hide(cross, NO);
    if (!b.titleLabel.layer.mask) b.titleLabel.layer.mask = [CALayer layer];   // an empty mask: nothing shows, VoiceOver still reads it
    [UIView performWithoutAnimation:^{ Place(g, to); Place(cross, to); [g layoutIfNeeded]; }];
    return ext;
}

static const CGFloat kFieldPad = 6;   // the lens and the words stand this much further in
static BOOL gFieldAsks;
static BOOL FieldOn(UITextField *f) { return RG.enabled && RG.appOn && RG.searchBars && f.bounds.size.height >= 28 && objc_getAssociatedObject(f, &kFieldKey) && Ancestor(f, UISearchBar.class, 6); }

// The grey word in the field is a little heavier on iOS 27.
static void Heavier(UITextField *f) {
    UILabel *l = nil;
    @try { l = [f valueForKey:@"_placeholderLabel"]; } @catch (NSException *e) {}
    if (![l isKindOfClass:UILabel.class] || !l.text.length || !l.font) return;
    UIFont *want = [UIFont systemFontOfSize:l.font.pointSize weight:UIFontWeightMedium];
    if (![l.font.fontName hasPrefix:@".SFUI-Regular"] || [l.font isEqual:want]) return;
    l.font = want;
    CGFloat need = ceil([l sizeThatFits:CGSizeMake(CGFLOAT_MAX, l.bounds.size.height)].width);
    CGRect r = l.frame;
    if (need > r.size.width && r.origin.x + need < f.bounds.size.width - 30) { r.size.width = need; l.frame = r; }
}

static void LayoutSearchField(UITextField *f) {
    UIView *bar = Ancestor(f, UISearchBar.class, 6);
    UIView *mine = objc_getAssociatedObject(f, &kFieldKey), *theirs = nil;
    for (UIView *s in f.subviews) if (IsClass(s, @"_UISearchBarSearchFieldBackgroundView")) theirs = s;
    BOOL on = bar && theirs && RG.enabled && RG.appOn && RG.searchBars && f.bounds.size.height >= 28;
    if (!on && bar) LayoutCancel((UISearchBar *)bar, f, NO);
    if (!on) { if (mine && (!mine.hidden || objc_getAssociatedObject(f, &kGlassKey))) { RGGlassView *g = objc_getAssociatedObject(f, &kGlassKey); if (g) Hide(g, YES); Hide(mine, YES); Hide(theirs, NO); SetTint(f.leftView, NO); Move(IsClass(f.superview, @"_UISearchBarSearchContainerView") ? f.superview : f, 0, 0); } return; }
    if (!mine) {
        mine = [UIView new];
        mine.userInteractionEnabled = NO;
        mine.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
            return [UIColor colorWithRed:118 / 255. green:118 / 255. blue:128 / 255. alpha:t.userInterfaceStyle == UIUserInterfaceStyleDark ? .32 : .2];
        }];
        objc_setAssociatedObject(f, &kFieldKey, mine, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (mine.superview != f) [f insertSubview:mine atIndex:0];
    // With a row of choices under the field (TrollFools), the bar is taller than the field's own row.
    BOOL inRow = IsClass(f.superview, @"_UISearchBarSearchContainerView");
    CGFloat tall = inRow && f.superview.bounds.size.height > f.bounds.size.height ? MIN(f.superview.bounds.size.height, bar.bounds.size.height) : bar.bounds.size.height;
    BOOL more = bar.bounds.size.height > tall + 20;
    CGFloat room = MAX(0, (tall - f.bounds.size.height) / 2 - 2), grow = f.clipsToBounds ? 0 : MIN(MAX((44 - f.bounds.size.height) / 2, 0), room);
    // Moved together with a Cancel button next to it.
    UIView *row = IsClass(f.superview, @"_UISearchBarSearchContainerView") ? f.superview : f;
    CGFloat at = [f.superview convertPoint:f.center toView:bar].y + (row == f ? f.transform.ty : 0);
    CGFloat top = inRow ? [f.superview.superview convertPoint:CGPointMake(0, f.superview.center.y - f.superview.bounds.size.height / 2) toView:bar].y : 0;
    CGFloat placed = at - row.transform.ty;   // where iOS put the field
    if (tall > 70 && placed > 14 && placed < 26) { tall = 52; top = 0; more = YES; }   // the choices share the field's row
    // Under a large title iOS 27 leaves 10 points below the field and next to nothing above it. Less and less of that
    // while the row gets lower on scrolling.
    BOOL titled = !more && inRow && tall <= 64 && Ancestor(bar, UINavigationBar.class, 8);
    CGFloat up = titled ? 6.3 * MIN(MAX((tall - 44) / 11, 0), 1) : 0;
    CGFloat shift = row.transform.ty + top + tall / 2 + (more ? 0 : 2) - up - at;
    Move(row, 0, shift > (up > 0 ? -8 : 0) && shift <= 24 ? shift : 0);
    Hide(mine, NO);
    if (!Same(mine.alpha * 100, theirs.alpha * 100)) mine.alpha = theirs.alpha;
    CGFloat ext = LayoutCancel((UISearchBar *)bar, f, YES);
    CGRect wide = CGRectInset(f.bounds, 0, -grow); wide.size.width += ext;
    Place(mine, wide);
    mine.layer.cornerRadius = mine.bounds.size.height / 2;
    Hide(theirs, YES);
    // While searching, with the round cross next to it, the field is glass on iOS 27, not grey.
    UIView *cancel = nil;
    @try { cancel = [bar valueForKey:@"cancelButton"]; } @catch (NSException *e) {}
    RGGlassView *ring = cancel ? objc_getAssociatedObject(cancel, &kGlassKey) : nil, *glass = objc_getAssociatedObject(f, &kGlassKey);
    BOOL open = ring && !ring.hidden && cancel.alpha > .01;
    if (open && !glass) { glass = [[RGGlassView alloc] initWithStyle:RGStyleGlass]; objc_setAssociatedObject(f, &kGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    if (open) {
        [UIView performWithoutAnimation:^{
            if (glass.superview != f) [f insertSubview:glass atIndex:0];
            Hide(glass, NO); Hide(mine, YES);
            Place(glass, wide); [glass layoutIfNeeded];
        }];
    } else if (glass) Hide(glass, YES);
    if (f.leftView && !objc_getAssociatedObject(f.leftView, &kTintKey)) SetTint(f.leftView, YES);
    Heavier(f);
}

%group SearchFields
%hook UISearchTextField
- (void)layoutSubviews {
    BOOL had = objc_getAssociatedObject(self, &kFieldKey) != nil;
    %orig;
    Work(self, ^{ LayoutSearchField(self); });
    if (!had && objc_getAssociatedObject(self, &kFieldKey)) [self setNeedsLayout];   // now with the room inside
}
// iOS works out the place of the words from the lens: that one is moved only when it is asked for by itself.
- (CGRect)leftViewRectForBounds:(CGRect)b {
    CGRect r = %orig;
    if (!gFieldAsks && r.size.width > 0 && FieldOn(self)) r.origin.x += self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft ? -kFieldPad : kFieldPad;
    return r;
}
- (CGRect)textRectForBounds:(CGRect)b {
    BOOL was = gFieldAsks; gFieldAsks = YES;
    CGRect r = %orig;
    gFieldAsks = was;
    if (!was && r.size.width > 60 && FieldOn(self)) {
        if (self.effectiveUserInterfaceLayoutDirection != UIUserInterfaceLayoutDirectionRightToLeft) r.origin.x += kFieldPad;
        r.size.width -= kFieldPad;
    }
    return r;
}
%end
// Files gives the bar its final height after the field was laid out.
%hook UISearchBar
- (void)layoutSubviews {
    // iOS places the row by its frame; with our shift still on it, that would cancel the shift.
    UITextField *f = self.searchTextField;
    UIView *row = f.superview;
    if (objc_getAssociatedObject(f, &kFieldKey) && IsClass(row, @"_UISearchBarSearchContainerView")) Move(row, 0, 0);
    %orig;
    if (f.window) Work(f, ^{ LayoutSearchField(f); });
}
- (void)setFrame:(CGRect)r {
    BOOL grew = !Same(r.size.height, self.frame.size.height);
    %orig;
    if (grew) [self setNeedsLayout];
}
%end
%end

// The same whenever the row is placed outside a layout pass, as when a page comes back.
%group SearchRow
%hook _UISearchBarSearchContainerView
- (void)setFrame:(CGRect)r {
    UIView *me = (UIView *)self;
    BOOL moved = !CGAffineTransformIsIdentity(me.transform);
    if (moved) Move(me, 0, 0);
    %orig;
    if (moved) for (UIView *f in me.subviews) if ([f isKindOfClass:UITextField.class]) [f setNeedsLayout];
}
%end
%end

// ------------------------------------------------------------ rounder lists ---

// The cards in Settings and other lists: 26 points on iOS 27, 10 before.
static BOOL RoundLists(void) { return RG.enabled && RG.appOn && RG.lists; }

// 22 is as round as a card with a single row of 44 can be; RoundCell gives taller ones their 26.
static double Rounder(double r) { return RoundLists() && r > 8 && r < 22 ? 22 : r; }

static void RoundCell(UITableViewCell *c) {
    CALayer *l = c.layer;
    CGFloat r = l.cornerRadius, h = c.bounds.size.height;
    if (!RoundLists() || !l.masksToBounds || h < 30 || c.bounds.size.width < 200 || !(Same(r, 10) || (r >= 15 && r <= 26))) return;
    UITableView *t = (UITableView *)Ancestor(c, UITableView.class, 4);
    if (!t || t.style == UITableViewStylePlain) return;
    CACornerMask top = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner, bottom = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    CGFloat want = MIN(26, (l.maskedCorners & top) && (l.maskedCorners & bottom) ? h / 2 : h);
    if (!Same(r, want)) l.cornerRadius = want;
}

@interface UITableConstants_IOS : NSObject
- (double)defaultRowHeightForTableView:(id)t;
@end

%group Lists
%hook UITableConstants_IOS
- (double)defaultCellCornerRadiusForTableViewStyle:(long long)style isSidebarStyle:(BOOL)sidebar isHeaderFooter:(BOOL)header traitCollection:(id)t {
    double r = %orig;
    return sidebar || style == 0 ? r : Rounder(r);
}
%end
%end

// Rows are 8 points higher on iOS 27: only where the app leaves the height to iOS.
static double Higher(double h) { return RoundLists() && h > 30 && h < 90 ? h + 8 : h; }

%group RowHeights
%hook UITableConstants_IOS
- (double)defaultRowHeightForTableView:(id)t { return Higher(%orig); }
- (double)minimumContentViewHeightForFont:(id)f traitCollection:(id)t { return Higher(%orig); }
%end
%end
%group RowHeights2
%hook UITableConstants_IOS
- (double)defaultRowHeightForTableView:(id)t cellStyle:(long long)s {
    static BOOL inside;   // it may ask the one above, which has them already
    if (inside) return %orig;
    inside = YES;
    double h = %orig, plain = [(UITableConstants_IOS *)self defaultRowHeightForTableView:t];
    inside = NO;
    return fabs(h - plain) < .1 ? h : Higher(h);
}
%end
%end

// On cards the line between two rows ends as far from the right as the text is from the left.
static const CGFloat kLineEnd = 16;
%group Lines
%hook UITableViewCell
- (CGRect)_separatorFrame {
    CGRect r = %orig;
    if (!RoundLists() || r.size.width < 120) return r;
    UITableView *t = (UITableView *)Ancestor(self, UITableView.class, 4);
    if (t.style != UITableViewStyleInsetGrouped) return r;
    if (self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft) { if (r.origin.x < 1) { r.origin.x += kLineEnd; r.size.width -= kLineEnd; } }
    else if (CGRectGetMaxX(r) > self.bounds.size.width - 1) r.size.width -= kLineEnd;
    return r;
}
%end
%end
%group ListLines   // the newer kind of list, also SwiftUI's
%hook _UICollectionViewListSeparatorView
- (void)applyLayoutAttributes:(UICollectionViewLayoutAttributes *)a {
    %orig;
    UIView *me = (UIView *)self;
    CGRect f = a.frame; CGFloat wide = UIScreen.mainScreen.bounds.size.width, right = wide - CGRectGetMaxX(f), left = f.origin.x;
    BOOL turned = me.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    CGFloat end = turned ? left : right;
    BOOL cut = RoundLists() && f.size.width > 120 && end > 10 && end < 24 && (turned ? right : left) > 24;   // at the edge of a card; not one that is cut already, nor across a plain page
    if (!cut) { if ([me.layer.mask.name isEqualToString:@"RGLine"]) me.layer.mask = nil; return; }
    CALayer *m = [me.layer.mask.name isEqualToString:@"RGLine"] ? me.layer.mask : nil;
    if (!m) { if (me.layer.mask) return; m = [CALayer layer]; m.name = @"RGLine"; m.backgroundColor = UIColor.blackColor.CGColor; me.layer.mask = m; }
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    m.frame = CGRectMake(turned ? kLineEnd : 0, -2, f.size.width - kLineEnd, f.size.height + 4);
    [CATransaction commit];
}
%end
%end

// Edit, and the search field going up and back: slower and softer on iOS 27.
static BOOL gEdits;
%group EditSpeed
%hook UITableView
- (void)setEditing:(BOOL)e animated:(BOOL)a { BOOL was = gEdits; gEdits = a; %orig; gEdits = was; }
%end
%hook UITableConstants_IOS
- (double)defaultEditAndUpdateAnimationDuration { double d = %orig; return gEdits && RoundLists() && d > .2 && d < .45 ? .5 : d; }
%end
%end
%group SearchSpeed
%hook _UISearchControllerAnimator
- (double)transitionDuration:(id)c { double d = %orig; return RG.enabled && RG.appOn && RG.searchBars && d > .15 && d < .5 ? .5 : d; }
%end
%end

%group ListCells
%hook UITableViewCell
- (double)_roundedGroupCornerRadius { return Rounder(%orig); }
%end
%end

%group ListLayout
%hook _UICollectionViewListLayoutSection
- (double)_effectiveCornerRadius { return Rounder(%orig); }
%end
%end

%group ListLast   // whatever set it, before it shows
%hook UITableViewCell
- (void)layoutSubviews { %orig; TRY(RoundCell(self)); }
- (void)didMoveToWindow { %orig; TRY(RoundCell(self)); }
%end
%end

// ------------------------------------------------------------- diagnostics ---

// For a report of Flightbox (RGRecord.m): how the bars of the app are built. Class
// names, sizes and positions only: never any text from the screen.
static void Describe(UIView *v, int depth, NSMutableString *out) {
    if (depth > 24 || out.length > 60000) return;
    CGRect f = v.frame;
    [out appendFormat:@"%*s%@ {%.1f %.1f %.1f %.1f} a%.2f%@%@ r%.1f%@\n", depth * 2, "", NSStringFromClass(v.class), f.origin.x, f.origin.y, f.size.width, f.size.height,
        v.alpha, v.hidden ? @" hidden" : @"", v.clipsToBounds ? @" clips" : @"", v.layer.cornerRadius,
        CGAffineTransformIsIdentity(v.transform) ? @"" : [NSString stringWithFormat:@" moved %.1f,%.1f", v.transform.tx, v.transform.ty]];
    NSMutableString *more = [NSMutableString new];
    CGFloat c[4];
    if ([v.backgroundColor getRed:c green:c + 1 blue:c + 2 alpha:c + 3] && c[3] > 0) [more appendFormat:@" bg %.2f,%.2f,%.2f,%.2f", c[0], c[1], c[2], c[3]];
    if ([v isKindOfClass:UIImageView.class]) {
        UIImage *i = ((UIImageView *)v).image; NSString *name = @"";
        if (i.isSymbolImage) @try { name = [i.imageAsset valueForKey:@"assetName"]; } @catch (NSException *e) {}
        [more appendFormat:@" image %@", name];
    }
    if ([v isKindOfClass:UIVisualEffectView.class]) [more appendFormat:@" effect %@ back %d content %d", NSStringFromClass([((UIVisualEffectView *)v).effect class]), (int)BackEffects((UIVisualEffectView *)v).count, [([v respondsToSelector:NSSelectorFromString(@"contentEffects")] ? [v valueForKey:@"contentEffects"] : nil) count] > 0];
    if (IsClass(v, @"MTMaterialView")) @try { [more appendFormat:@" material %@ %@ weight %@%@", [v valueForKey:@"recipeName"], [v valueForKey:@"recipe"], [v valueForKey:@"weighting"], [[v valueForKey:@"captureOnly"] boolValue] ? @" capture" : @""]; } @catch (NSException *e) {}
    if (IsClass(v, @"MTMaterialView")) @try { [more appendFormat:@" still %@ zoom %@ scale %@", [v.layer valueForKey:@"reduceMotionEnabled"], [v valueForKey:@"zoomEnabled"], [v.layer valueForKey:@"backdropScale"]]; } @catch (NSException *e) {}
    if (v.layer.mask) [more appendFormat:@" mask %@", NSStringFromClass(v.layer.mask.class)];
    if (v.layer.compositingFilter) [more appendFormat:@" filter %@", v.layer.compositingFilter];
    if ([v isKindOfClass:UITabBar.class]) [more appendFormat:@" owner %@", [(id)((UITabBar *)v).delegate class]];
    if ([v.nextResponder isKindOfClass:UIViewController.class]) [more appendFormat:@" of %@", v.nextResponder.class];
    if (more.length) [out insertString:more atIndex:out.length - 1];
    for (UIView *s in v.subviews) Describe(s, depth + 1, out);
}

NSString *RGDescribeView(UIView *v) { NSMutableString *o = [NSMutableString new]; Describe(v, 0, o); return o; }

static void CollectBars(UIView *v, NSMutableString *out) {
    if ([v isKindOfClass:UITabBar.class] || [v isKindOfClass:UINavigationBar.class] || [v isKindOfClass:UIToolbar.class] || [v isKindOfClass:UISearchBar.class]) {
        [out appendFormat:@"\n-- in %@\n", NSStringFromClass(v.superview.class)];
        Describe(v, 0, out);
        return;
    }
    // Bars an app draws itself: wide and low, along the top or bottom of the screen.
    CGSize z = v.window.bounds.size;
    CGRect r = [v convertRect:v.bounds toView:nil];
    if (!v.hidden && v.subviews.count && r.size.width > z.width * .85 && r.size.height > 20 && r.size.height < 180 && (CGRectGetMaxY(r) < 190 || CGRectGetMinY(r) > z.height - 190) && r.origin.x < z.width && CGRectGetMaxX(r) > 0) {
        [out appendFormat:@"\n-- own bar in %@\n", NSStringFromClass(v.superview.class)];
        Describe(v, 0, out);
        return;
    }
    for (UIView *s in v.subviews) CollectBars(s, out);
}

// Small blurred views near the top, wherever they are, with the views around them.
static void CollectPills(UIView *v, NSMutableString *out, int *left) {
    if (v.hidden || *left < 1) return;
    CGRect r = [v convertRect:v.bounds toView:nil];
    if ([v isKindOfClass:UIVisualEffectView.class] && r.size.height > 18 && r.size.height < 115 && r.size.width < 200 && r.origin.y > 0 && CGRectGetMaxY(r) < 260) {
        (*left)--;
        for (RGGlassView *g in objc_getAssociatedObject([(NSHashTable *)objc_getAssociatedObject(v, &kMapKey) anyObject], &kGlassKey))
            [out appendFormat:@"\n-- glass {%.0f %.0f %.0f %.0f}%@ in %@ / %@", g.frame.origin.x, g.frame.origin.y, g.frame.size.width, g.frame.size.height, g.hidden ? @" hidden" : @"", NSStringFromClass(g.superview.class), NSStringFromClass([g.layer.superlayer.delegate class])];
        [out appendFormat:@"\n-- pill at {%.0f %.0f %.0f %.0f} blur %d/%d taken %d in", r.origin.x, r.origin.y, r.size.width, r.size.height, ((UIVisualEffectView *)v).effect != nil, (int)BackEffects((UIVisualEffectView *)v).count, InPill(v)];
        UIView *k = v.superview, *root = v;
        for (int i = 0; k && i < 12; i++, k = k.superview) { [out appendFormat:@" %@{%.0f %.0f}", NSStringFromClass(k.class), k.bounds.size.width, k.bounds.size.height]; if (i < 2 && k.bounds.size.height < 60) root = k; }
        [out appendString:@"\n"];
        Describe(root, 0, out);
        return;
    }
    for (UIView *s in v.subviews) CollectPills(s, out, left);
}

// Everything drawn along the bottom of the screen, for bars that aren't bars to iOS (Weather's).
// No text and no pictures, only what the parts are and where.
static void CollectBottom(CALayer *l, CALayer *top, int depth, NSMutableString *out, int *left) {
    if (*left < 1 || depth > 60) return;
    CGSize z = top.bounds.size;
    CGRect r = [l convertRect:l.bounds toLayer:top];
    BOOL here = CGRectGetMaxY(r) > z.height - 86 && r.origin.y < z.height && CGRectGetMaxX(r) > 0 && r.origin.x < z.width;
    if (here && r.size.width > .1 && r.size.height > .1) {
        (*left)--;
        id v = l.delegate;
        [out appendFormat:@"%d %@%@%@ {%.1f %.1f %.1f %.1f} o%.2f%@%@%@", depth, NSStringFromClass(l.class), v ? @"/" : @"", v ? NSStringFromClass([v class]) : @"", r.origin.x, r.origin.y, r.size.width, r.size.height, l.opacity,
            l.hidden ? @" hidden" : @"", l.masksToBounds ? @" clips" : @"", l.contents ? @" drawn" : @""];
        if (l.mask) { CGRect m = [l convertRect:l.mask.frame toLayer:top]; [out appendFormat:@" mask %@ {%.0f %.0f %.0f %.0f}", NSStringFromClass(l.mask.class), m.origin.x, m.origin.y, m.size.width, m.size.height]; }
        if (l.backgroundColor && CGColorGetAlpha(l.backgroundColor) > 0) [out appendFormat:@" bg %@", [UIColor colorWithCGColor:l.backgroundColor]];
        if (l.compositingFilter) [out appendFormat:@" mix %@", l.compositingFilter];
        for (id f in l.filters) [out appendFormat:@" f:%@", f];
        if ([v isKindOfClass:UIView.class] && [((UIView *)v).nextResponder isKindOfClass:UIViewController.class]) [out appendFormat:@" of %@", [((UIView *)v).nextResponder class]];
        [out appendString:@"\n"];
    }
    if (l.hidden || (l.masksToBounds && !here)) return;
    for (CALayer *k in [l.sublayers copy]) CollectBottom(k, top, depth + 1, out, left);
}

// The first few switches and sliders on screen.
static void CollectControls(UIView *v, NSMutableString *out, int *left) {
    if (v.hidden || *left < 1) return;
    if ([v isKindOfClass:UISwitch.class] || [v isKindOfClass:UISlider.class]) {
        (*left)--;
        CGRect r = [v convertRect:v.bounds toView:nil];
        [out appendFormat:@"\n-- control at {%.0f %.0f}%@\n", r.origin.x, r.origin.y, [v isKindOfClass:UISwitch.class] ? (((UISwitch *)v).isOn ? @" on" : @" off") : @""];
        if ([v isKindOfClass:UISlider.class]) TRY([out appendString:RGDescribeSlider((UISlider *)v)]);
        Describe(v, 0, out);
        return;
    }
    for (UIView *s in v.subviews) CollectControls(s, out, left);
}

// Open menus and pop-ups, and rows of choices: how they are built, no text.
static void CollectPanels(UIView *v, NSMutableString *out, int *left) {
    if (v.hidden || *left < 1) return;
    NSString *k = NSStringFromClass(v.class);
    BOOL menu = [k hasPrefix:@"_UIContextMenu"] && [k hasSuffix:@"ListView"], edit = [k isEqualToString:@"_UIEditMenuListView"];
    BOOL alert = [k hasPrefix:@"_UIAlertController"] && [k hasSuffix:@"View"];
    if (menu || edit || alert || [v isKindOfClass:UISegmentedControl.class]) {
        (*left)--;
        CGRect r = [v convertRect:v.bounds toView:nil];
        [out appendFormat:@"\n-- panel at {%.1f %.1f} in", r.origin.x, r.origin.y];
        UIView *u = v.superview;
        for (int i = 0; u && i < 9; i++, u = u.superview) [out appendFormat:@" %@{%.0f %.0f}%@%@", NSStringFromClass(u.class), u.bounds.size.width, u.bounds.size.height, u.clipsToBounds ? @"c" : @"", u.layer.mask ? @"m" : @""];
        [out appendString:@"\n"];
        if (alert) [out appendFormat:@"%@\n", RGAlertNote(v)];
        if ([v isKindOfClass:UISegmentedControl.class]) [out appendFormat:@"%@\n", RGChoiceNote((UISegmentedControl *)v)];
        Describe(v, 0, out);
        return;
    }
    for (UIView *s in v.subviews) CollectPanels(s, out, left);
}

static void CollectSheets(UIView *v, NSMutableString *out, int depth) {
    if (v.hidden || depth > 14) return;
    if (IsClass(v, @"UIDropShadowView")) {
        NSString *all = RGDescribeView(v);
        [out appendFormat:@"\n-- %@%@\n", RGSheetNote(v), all.length > 6000 ? [all substringToIndex:6000] : all];
        return;
    }
    for (UIView *s in v.subviews) CollectSheets(s, out, depth + 1);
}

// The page under a photo ("i"). It is made with SwiftUI, whose boxes and lines are layers without a view.
static void Layers(CALayer *l, int depth, NSMutableString *out) {
    if (depth > 26 || out.length > 40000 || l.hidden) return;
    NSString *(^colour)(CGColorRef) = ^(CGColorRef c) { size_t n = c ? CGColorGetNumberOfComponents(c) : 0; const CGFloat *k = c ? CGColorGetComponents(c) : NULL; return !n || !k || CGColorGetAlpha(c) < .001 ? @"-" : n < 4 ? [NSString stringWithFormat:@"%.3f/%.3f", k[0], k[n - 1]] : [NSString stringWithFormat:@"%.3f,%.3f,%.3f/%.3f", k[0], k[1], k[2], k[3]]; };
    CGRect f = l.frame; UIView *v = [l.delegate isKindOfClass:UIView.class] ? (UIView *)l.delegate : nil; NSString *n = NSStringFromClass(v ? v.class : l.class);
    if (n.length > 70) n = [n substringFromIndex:n.length - 70];
    [out appendFormat:@"%*s%@%@ {%.1f %.1f %.1f %.1f} a%.2f r%.1f bg %@%@", depth, "", v ? @"" : @"~", n, f.origin.x, f.origin.y, f.size.width, f.size.height, l.opacity, l.cornerRadius, colour(l.backgroundColor), l.masksToBounds ? @" clips" : @""];
    if ([l isKindOfClass:CAShapeLayer.class]) { CGRect b = CGPathGetBoundingBox(((CAShapeLayer *)l).path); [out appendFormat:@" fill %@ path %.1f %.1f %.1f %.1f", colour(((CAShapeLayer *)l).fillColor), b.origin.x, b.origin.y, b.size.width, b.size.height]; }
    if (l.mask) [out appendFormat:@" mask %@ r%.1f", NSStringFromClass(l.mask.class), l.mask.cornerRadius];
    if (l.contents) [out appendString:@" drawn"];
    if (v.nextResponder && [v.nextResponder isKindOfClass:UIViewController.class]) [out appendFormat:@" of %@", NSStringFromClass(v.nextResponder.class)];
    [out appendString:@"\n"];
    for (CALayer *k in l.sublayers) Layers(k, depth + 1, out);
}
static BOOL CollectInfo(UIView *v, NSMutableString *out, int depth) {
    if (v.hidden || v.alpha < .01 || depth > 24) return NO;
    if ([v.nextResponder isKindOfClass:UIViewController.class] && [NSStringFromClass(v.nextResponder.class) containsString:@"PhotosDetailsViewController"]) {
        CGRect r = [v convertRect:v.bounds toView:nil], w = v.window.bounds;
        if (CGRectGetMidX(r) < 0 || CGRectGetMidX(r) > w.size.width) return NO;   // that of the photo beside
        NSMutableString *all = [NSMutableString new]; Layers(v.layer, 0, all); [out appendFormat:@"\n-- info page at %.0f %.0f\n%@", r.origin.x, r.origin.y, all]; return YES;
    }
    for (UIView *k in v.subviews) if (CollectInfo(k, out, depth + 1)) return YES;
    return NO;
}

static NSArray<UIWindow *> *Windows(void) {
    NSMutableArray *a = [NSMutableArray new];
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class]) [a addObjectsFromArray:((UIWindowScene *)s).windows];
    return a;
}

NSString *RGAppText(void) {
    NSMutableString *out = [NSMutableString stringWithFormat:@"Reglass %s, iOS %@, %@, screen %@ @%.0fx, dark %d\nglass %.2f highlights %.2f shrink %d\n",
        RG_VERSION, UIDevice.currentDevice.systemVersion, NSBundle.mainBundle.bundleIdentifier, NSStringFromCGSize(UIScreen.mainScreen.bounds.size), UIScreen.mainScreen.scale,
        UIScreen.mainScreen.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark, RG.glass, RG.highlights, RG.shrink];
    for (NSString *e in gErrors) [out appendFormat:@"ERROR %@\n", e];
    if (gBraked.count) [out appendFormat:@"BRAKED: %@\n", [gBraked componentsJoinedByString:@", "]];
    if (gPhotos) for (UIWindow *w in Windows()) if (!w.hidden && CollectInfo(w, out, 0)) break;
    for (UIWindow *w in Windows()) if (!w.hidden) CollectBars(w, out);
    if (gHeadGlass || [NSBundle.mainBundle.bundleIdentifier hasPrefix:@"com.google"]) {
        CALayer *t = gHeadGlass.layer; int up = 0; while (t && ![t.delegate isKindOfClass:UIWindow.class]) t = t.superlayer;
        for (CALayer *q = t.superlayer; q; q = q.superlayer) up++;
        CGRect at = t ? [gHeadGlass.layer convertRect:gHeadGlass.layer.bounds toLayer:t] : CGRectZero;
        [out appendFormat:@"\n-- header: glass %d {%.1f %.1f %.1f %.1f} above window %d moves %d\n", gHeadGlass != nil, at.origin.x, at.origin.y, at.size.width, at.size.height, up, gHeadMoves];
        for (CALayer *l in @[ gCross ?: (id)NSNull.null, gTitle ?: (id)NSNull.null ]) {
            if (![l isKindOfClass:CALayer.class]) { [out appendString:@"gone\n"]; continue; }
            CGRect k = CGRectZero; BOOL ok = LayerInk(l, &k);
            [out appendFormat:@"shown %d drawn {%.1f %.1f %.1f %.1f}", ok, k.origin.x, k.origin.y, k.size.width, k.size.height];
            int i = 0; for (CALayer *q = l; q && i < 9; q = q.superlayer, i++) [out appendFormat:@" < %@/%@ {%.1f %.1f %.1f %.1f}%@", NSStringFromClass(q.class), NSStringFromClass([q.delegate class]), q.frame.origin.x, q.frame.origin.y, q.frame.size.width, q.frame.size.height, q.masksToBounds ? @"c" : @""];
            [out appendString:@"\n"];
        }
    }
    if ([out rangeOfString:@"-- in UI"].location == NSNotFound || [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.weather"]) {
        int lines = 260;
        if (gWeather) for (int i = 0; i < 3; i++) [out appendFormat:@"\nglass %d at %@ symbol was at %@", i, NSStringFromCGRect(gSkyAt[i]), NSStringFromCGPoint(gSkyFrom[i])];
        for (UIWindow *w in Windows()) if (!w.hidden) { [out appendFormat:@"\n-- bottom of %@\n", NSStringFromClass(w.class)]; CollectBottom(w.layer, w.layer, 0, out, &lines); }
    }
    for (UIWindow *w in Windows()) if (!w.hidden) TRY(CollectSheets(w, out, 0));
    int panels = 3;
    for (UIWindow *w in Windows()) if (!w.hidden) CollectPanels(w, out, &panels);
    int some = 4;
    for (UIWindow *w in Windows()) if (!w.hidden) CollectControls(w, out, &some);
    int left = 8;
    for (UIWindow *w in Windows()) if (!w.hidden) CollectPills(w, out, &left);
    if (RGPhotoTallNote()) [out appendFormat:@"\n%@\n%@\n%@\n%@\n%@\n%@\n", RGPhotoTallNote(), RGPhotoSliderNote(), RGPhotoBarNote(), RGPhotoShareNote(), RGPhotoMenuNote(), RGPhotoEditNote()];
    if (RGMenuRowNote()) [out appendFormat:@"\n-- held row\n%@\n", RGMenuRowNote()];
    if (RGTextMenuNote()) [out appendFormat:@"\n-- text menu\n%@", RGTextMenuNote()];
    for (UIWindow *w in Windows()) for (UIViewController *c = w.rootViewController; c; c = c.presentedViewController) if (RGHelperOf(c, 4)) [out appendFormat:@"\n-- drawn by %@\n", RGHelperOf(c, 4)];
    if (RGKeyboardNote()) [out appendFormat:@"\n-- keyboard\n%@", RGKeyboardNote()];
    return out;
}


// ------------------------------------------------------------------- start ---

static void Refresh(UIView *v) {
    if ([v isKindOfClass:RGGlassView.class]) { [(RGGlassView *)v refresh]; return; }
    if ([v isKindOfClass:UITabBar.class] || [v isKindOfClass:UINavigationBar.class] || [v isKindOfClass:UIToolbar.class] || [v isKindOfClass:UISearchTextField.class] ||
        IsClass(v, @"_UIButtonBarStackView") || IsClass(v, @"_UINavigationBarContentView") || IsClass(v, @"_UIBarBackground")) [v setNeedsLayout];
    RGRefreshControls(v);
    RGRefreshChoices(v);
    RGRefreshSheets(v);
    for (UIView *s in v.subviews) Refresh(s);
}

static void StartSearchFields(void) {
    %init(SearchFields);
    if (NSClassFromString(@"_UISearchBarSearchContainerView")) %init(SearchRow);
}

// Pages the Home Screen shows itself, as the lists in a widget's settings: their search field and Cancel.
void RGStartHomePages(void) { StartTurnCounter(); StartSearchFields(); }

// The apps that can remove Reglass: only where a crash is sure to be remembered, so that it stays out the third time.
static BOOL CanRemoveUs(void) {
    return [@[ @"org.coolstar.SileoStore", @"xyz.willy.Zebra", @"me.apptapp.installer", @"com.tigisoftware.Filza" ] containsObject:NSBundle.mainBundle.bundleIdentifier ?: @""];
}

// On a package's page Sileo moves the page to its top (or below the header) by itself as soon as the finger is gone. When the page
// still slides, iOS goes on with that underneath, and after .3 seconds the page jumped to where iOS had it: 12 to 88 points, measured
// on a recording; without any tweaks too. So Sileo only does it when the page stands still.
static void CalmSileo(void) {
    SEL s = @selector(scrollViewDidEndDragging:willDecelerate:);
    for (NSString *n in @[ @"Sileo.PackageViewController", @"Sileo.NativePackageViewController" ]) {
        Class c = NSClassFromString(n); Method m = c ? class_getInstanceMethod(c, s) : NULL;
        if (!m || m == class_getInstanceMethod(class_getSuperclass(c), s)) continue;
        void (*was)(id, SEL, UIScrollView *, BOOL) = (void (*)(id, SEL, UIScrollView *, BOOL))method_getImplementation(m);
        method_setImplementation(m, imp_implementationWithBlock(^(id me, UIScrollView *v, BOOL slides) { if (!slides) was(me, s, v, slides); }));
    }
}

static BOOL WantedHere(void) {
    NSBundle *b = NSBundle.mainBundle;
    NSString *app = b.bundleIdentifier;
    if (RGIsPhotoPicker()) return YES;  // Apple's photo picker, inside other apps
    if (RGIsFilePicker()) return YES;   // the list of documents Pages, Numbers... show is a small app of its own
    if (![b.bundlePath hasSuffix:@".app"] || !app) return NO;   // no daemons, no extensions
    // Some background services are packaged as apps, like the one that delivers messages
    // (imagent.app). They live in the system's library; apps with an icon don't.
    if ([b.bundlePath containsString:@"/System/Library/"]) return NO;
    // The jailbreak itself must work whatever Reglass does: from there all tweaks can be turned off.
    if ([app hasPrefix:@"com.opa334.Dopamine"]) return NO;
    // iOS's helper apps (screenshots, sharing, calls...) that never show an icon.
    if ([app hasPrefix:@"com.apple."] && [app rangeOfString:@"service" options:NSCaseInsensitiveSearch].location != NSNotFound) return NO;
    id tags = b.infoDictionary[@"SBAppTags"];
    if ([tags isKindOfClass:NSArray.class] && [tags containsObject:@"hidden"]) return NO;
    // Not on iPads. Nothing here or in %ctor may ask UIKit anything: this runs while the app is
    // still being loaded. UIKit fetches its answer on another thread, that thread waits for the
    // loading to finish, and the app freezes on its launch picture (0.1.0 did that).
    struct utsname device;
    return uname(&device) != 0 || strncmp(device.machine, "iPad", 4) != 0;
}

static BOOL Has(NSString *cls, NSString *sel) { return class_getInstanceMethod(NSClassFromString(cls), NSSelectorFromString(sel)) != NULL; }

static BOOL Returns(NSString *cls, NSString *sel, const char *type) {
    Method m = class_getInstanceMethod(NSClassFromString(cls), NSSelectorFromString(sel));
    return m && strncmp(method_getTypeEncoding(m), type, strlen(type)) == 0;
}

static void StartBars(void) {
    if ((RG.navBars || RG.toolbars) && NSClassFromString(@"_UIButtonBarStackView")) %init(BarButtons);
    if ((RG.navBars || RG.toolbars) && NSClassFromString(@"_UIButtonBarButton")) %init(Touches);
    if (RG.navBars && NSClassFromString(@"_UINavigationBarContentView") && NSClassFromString(@"_UIBarBackground")) %init(NavBars);
    if (RG.navBars && Has(@"_UIButtonBarButton", @"setBackButtonMaskEnabled:")) %init(BackMask);
}
static void StartRows(void) {
    if (Has(@"UITableConstants_IOS", @"defaultCellCornerRadiusForTableViewStyle:isSidebarStyle:isHeaderFooter:traitCollection:")) %init(Lists);
    if (Has(@"UITableViewCell", @"_roundedGroupCornerRadius")) %init(ListCells);
    %init(ListLast);
    if (Has(@"UITableConstants_IOS", @"defaultRowHeightForTableView:") && Has(@"UITableConstants_IOS", @"minimumContentViewHeightForFont:traitCollection:")) {
        %init(RowHeights);
        if (Has(@"UITableConstants_IOS", @"defaultRowHeightForTableView:cellStyle:")) %init(RowHeights2);
    }
}
// The share sheet's helper has pages of its own too: Edit Actions, Options. (The share sheet's own bar is left out in BarOn's checks,
// its rows have their corners from RGShare.x.)
static void StartHelperPages(void) {
    if (![NSBundle.mainBundle.bundleIdentifier.lowercaseString isEqualToString:@"com.apple.sharinguiservice"]) return;
    StartBars();
    if (RG.controls) RGStartControls();
    if (RG.lists) StartRows();
}

%ctor {
    @autoreleasepool {
        NSOperatingSystemVersion v = NSProcessInfo.processInfo.operatingSystemVersion;
        if (v.majorVersion < 15 || v.majorVersion > 17) return;
        if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) { RGStartRelay(); RGLoadSettings(); RGStartHome(); return; }
        if (RGIsShareHelper()) {
            RGLoadSettings();
            if (!RG.enabled || !RG.appOn || !(RG.share || RG.sheets) || !RGGuardAllows()) return;
            RGGuardStart();
            StartTurnCounter();
            RGStartShareHelper();
            StartHelperPages();
            return;
        }
        if (RGIsKeyboardHelper()) { RGLoadSettings(); RGStartKeyboardHelper(); return; }
        // "Face Not Recognized": only the pop-up's looks, nothing else in there.
        if (RGIsFaceID()) {
            RGLoadSettings();
            if (!RG.enabled || !RG.appOn || !RG.alerts || !RGGuardAllows()) return;
            RGGuardStart();
            StartTurnCounter();
            RGStartAlerts();
            int fresh; notify_register_dispatch(kRGUpdated, &fresh, dispatch_get_main_queue(), ^(int t) { RGLoadSettings(); });
            return;
        }
        // A screenshot being edited: only the lists of choices ("Delete Screenshot"), pop-ups and menus.
        if (RGIsScreenshots()) {
            RGLoadSettings();
            if (!RG.enabled || !RG.appOn || !(RG.alerts || RG.menus || RG.toolbars)) return;
            if (!RGGuardAllows()) return;
            RGGuardStart();
            StartTurnCounter();
            if (RG.alerts) RGStartAlerts();
            if (RG.menus) RGStartMenus();
            if (RG.toolbars) RGStartShot();
            RGReport(^{ return [NSString stringWithFormat:@"Reglass %s, page of a screenshot: %@", RG_VERSION, RGShotNote()]; });
            // iOS keeps it in memory over a respring, with the old Reglass in it: while nobody sees it, it ends and is started anew when needed.
            int fresh;
            notify_register_dispatch(kRGUpdated, &fresh, dispatch_get_main_queue(), ^(int t) { if (UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) exit(0); RGLoadSettings(); RGShotRefresh(); });
            return;
        }
        if (RGIsSpotlight()) {
            RGLoadSettings();
            if (!RG.enabled || !RG.appOn || !RGGuardAllows()) return;
            RGGuardStart();
            StartTurnCounter();
            RGOwnKeys = YES;
            if (RG.keyboard) RGStartKeyboard();
            RGStartSpotlight();
            return;
        }
        if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.PosterBoard"]) { RGStartPosterHost(); return; }
        if (RGIsPoster()) { RGLoadSettings(); RGStartPoster(); return; }
        if (!WantedHere()) return;
        RGLoadSettings();
        if (!RG.enabled || !RG.appOn || !RGGuardAllows()) return;
        RGGuardStart();
        if (CanRemoveUs() && !RGGuardCounts()) return;
        StartTurnCounter();

        RGStartTaps();
        if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"org.coolstar.SileoStore"]) TRY(CalmSileo());
        RGStartDisplay();
        if (RG.lightBlue) RGStartBlue();
        if (RG.tabBars) %init(TabBars);
        if ((RG.tabBars || RG.toolbars) && RG.shrink) %init(Shrink);
        if (RG.tabBars && NSClassFromString(@"YTPivotBarView")) { %init(Pivot); WatchPivot(); }
        StartBars();
        if (RG.navBars && [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.MobileSMS"] && NSClassFromString(@"CKNavigationBarCanvasView")) %init(ChatBar);
        if (RG.toolbars) %init(Toolbars);
        gWeather = RG.toolbars && [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.weather"];
        if (gWeather) { %init(Sky); WatchSky(); }
        gMap = RG.navBars && [@[ @"com.apple.findmy", @"com.apple.Maps" ] containsObject:NSBundle.mainBundle.bundleIdentifier];
        if (gMap) WatchMap();
        gPhotos = RG.navBars && [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.mobileslideshow"];
        if (gPhotos) { %init(PhotosPills); WatchLoose(); }
        if (gPhotos && NSClassFromString(@"PUOneUpViewController")) %init(PhotosViewer);
        if (gPhotos && NSClassFromString(@"_UINavigationBarContentView")) %init(BarCut);
        if (gPhotos && Has(@"PXNavigationTitleView", @"setVerticalSizeClass:")) %init(DateLines);
        if (gPhotos && RG.toolbars) { RGStartPhoto(); if (NSClassFromString(@"PXNavigationTitleView")) %init(PhotoDate); RGStartPhotoEditor(); RGStartPhotoShare(); RGStartPhotoMenu(); }
        if (RG.navBars && RG.toolbars && [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.camera"]) RGStartPhotoLater();
        if (gPhotos && RG.lists) RGStartPhotoInfo();
        if (gPhotos && NSClassFromString(@"PXCuratedLibraryOverlayButton") && NSClassFromString(@"_UISystemBackgroundView")) %init(PhotosButtons);
        if (RG.navBars && Has(@"UIVisualEffectView", @"setBackgroundEffects:")) %init(BackEffectsGroup);
        if (RG.navBars && [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.google.ios.youtube"]) { %init(Headers); WatchHeader(); }
        if (RG.controls) { RGStartControls(); RGStartChoices(); }
        if (RG.menus) RGStartMenus();
        if (RG.textMenu) RGStartTextMenu();
        if (RG.keyboard) RGStartKeyboard();
        if (RG.hideWebBar) RGStartWebBar();
        if (RG.toolbars && [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.mobilesafari"]) RGStartSafari();
        if (RG.alerts) RGStartAlerts();
        if (RG.share || RG.sheets) RGStartShare();
        if (RG.whiteText) RGStartText();
        RGStartSearchDown();   // Settings' search bar at the bottom; does nothing where that bar's class is absent
        if (RG.searchBars) { StartSearchFields(); if (Returns(@"_UISearchControllerAnimator", @"transitionDuration:", "d")) %init(SearchSpeed); }
        if (RG.lists) {
            StartRows();
            if (Has(@"_UICollectionViewListLayoutSection", @"_effectiveCornerRadius")) %init(ListLayout);
            if (Returns(@"UITableViewCell", @"_separatorFrame", "{CGRect")) %init(Lines);
            if (Has(@"_UICollectionViewListSeparatorView", @"applyLayoutAttributes:")) %init(ListLines);
            if (Has(@"UITableConstants_IOS", @"defaultEditAndUpdateAnimationDuration")) %init(EditSpeed);
        }

        if (RGIsPhotoPicker()) RGStartPicker();
        RGReport(^{ return RGAppText(); });   // unless the photo picker has its own
        int token;
        notify_register_dispatch(kRGUpdated, &token, dispatch_get_main_queue(), ^(int t) {
            RGLoadSettings();
            RGStartTaps();
            for (UIWindow *w in Windows()) Refresh(w);
        });
    }
}
