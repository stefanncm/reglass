// Reglass, Phase 2: pages that slide up, and the share sheet, which is one of them. They stay iOS's own; only
// their upper corners get rounder, with a line of light along the edge, and so do the share sheet's lists.
//
// iOS 17 mostly draws all of it, the sheet too, in a small helper app of its own (com.apple.sharinguiservice);
// Photos, and older versions, draw it in the app that shares. Where the helper does it, the app only has a
// window for it, as large as the screen: nothing may ever be put over that, or it gets no touches (0.2.20 did
// that). So a sheet only counts when the share sheet's contents are right there in it.
#import "RGShared.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <notify.h>

static const CGFloat kTop = 38, kRows = 26;   // as measured on iOS 27.0.1

static BOOL On(void) { return RG.enabled && RG.appOn && RG.share; }
static BOOL AnySheet(void) { return RG.enabled && RG.appOn && RG.sheets; }
static void Safe(void (^work)(void)) { RGGuardWorking(); @try { work(); } @catch (NSException *e) { NSLog(@"[Reglass] %@", e); } }
static UIView *ViewOf(id o, NSString *key) {
    @try { id v = [o respondsToSelector:NSSelectorFromString(key)] ? [o valueForKey:key] : nil; return [v isKindOfClass:UIView.class] ? v : nil; }
    @catch (NSException *e) { return nil; }
}
static BOOL Owns(Class c, NSString *sel) {
    SEL s = NSSelectorFromString(sel);
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    return m && m != class_getInstanceMethod(class_getSuperclass(c), s);
}

// ------------------------------------------------------- the upper corners ---

static char kShareKey, kTryKey, kEdgeKey, kLowKey, kOldKey;
static NSHashTable<UIView *> *gSheets;
static const CGFloat kEdgeH = 60;   // the line is only along the top

static BOOL Same(CGSize a, CGSize b) { return fabs(a.width - b.width) < 1 && fabs(a.height - b.height) < 1; }

static BOOL Holds(UIView *v, Class c, int depth) {
    if ([v.nextResponder isKindOfClass:c]) return YES;
    if (depth > 0) for (UIView *k in v.subviews) if (Holds(k, c, depth - 1)) return YES;
    return NO;
}

// A window for another app is in there.
static BOOL Hosts(UIView *v, int depth) {
    static Class a, b;
    if (!a) { a = NSClassFromString(@"_UISceneLayerHostContainerView"); b = NSClassFromString(@"_UIRemoteView"); }
    if ((a && [v isKindOfClass:a]) || (b && [v isKindOfClass:b])) return YES;
    if (depth > 0 && ![v isKindOfClass:UIScrollView.class]) for (UIView *k in v.subviews) if (Hosts(k, depth - 1)) return YES;
    return NO;
}

// While a finger moves the page or its list, what hardly ever changes is only looked at ten times a second: the phone
// has 8 thousandths of a second for each picture then. Right after that everything is looked at again.
static BOOL Dragging(void) { return [NSRunLoop.mainRunLoop.currentMode isEqualToString:UITrackingRunLoopMode]; }
static BOOL Hosted(UIView *drop) {
    static char kWas;
    NSArray *was = objc_getAssociatedObject(drop, &kWas);
    CFTimeInterval now = CACurrentMediaTime();
    if (was && Dragging() && now - [was[0] doubleValue] < .1) return [was[1] boolValue];
    BOOL h = Hosts(drop, 12);
    objc_setAssociatedObject(drop, &kWas, @[ @(now), @(h) ], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return h;
}

// GlassKit 27 draws a line of its own around a blurred sheet while it is low and takes it away when it is
// pulled up. Only that one: as wide as the sheet and at its top.
static void NoOtherEdge(CALayer *l, CALayer *sheet, int depth) {
    for (CALayer *k in l.sublayers) {
        if ([k.name hasPrefix:@"GK27"]) {
            CGRect f = [k convertRect:k.bounds toLayer:sheet];
            if (k.opacity > 0 && f.size.width > sheet.bounds.size.width * .94 && fabs(f.origin.y) < 4) k.opacity = 0;
        } else if (depth > 0 && ![k.delegate isKindOfClass:UIScrollView.class]) NoOtherEdge(k, sheet, depth - 1);
    }
}

// Takes no touches, and isn't there at all while another app draws in the sheet: for iOS the window of
// the app in front gets the finger, whatever the view in it says.
static void Edge(UIView *drop, CGRect f, CGFloat round) {
    UIView *box = objc_getAssociatedObject(drop, &kEdgeKey);
    BOOL hosts = Hosted(drop);
    if (hosts) { [box removeFromSuperview]; return; }
    f.size.height = kEdgeH;
    if (!box) {
        box = [[UIView alloc] initWithFrame:f];
        box.userInteractionEnabled = NO;
        box.clipsToBounds = YES;
        box.isAccessibilityElement = NO;
        if ([box.layer respondsToSelector:NSSelectorFromString(@"setAllowsHitTesting:")]) [box.layer setValue:@NO forKey:@"allowsHitTesting"];
        RGGlassView *e = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
        e.keepsEdge = YES;
        e.corner = kTop;
        e.strength = 0;   // only the edge: the page has its own background
        [box addSubview:e];
        objc_setAssociatedObject(drop, &kEdgeKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    RGGlassView *e = box.subviews.firstObject;
    CGRect g = CGRectMake(0, 0, f.size.width, kEdgeH + 140);
    [UIView performWithoutAnimation:^{
        if (box.superview != drop) [drop addSubview:box];
        else if (drop.subviews.lastObject != box) [drop bringSubviewToFront:box];
        if (!CGRectEqualToRect(box.frame, f)) box.frame = f;
        if (fabs(e.corner - round) > .1) e.corner = round;
        if (!CGRectEqualToRect(e.frame, g)) { e.frame = g; [e layoutIfNeeded]; }
        if (box.hidden) box.hidden = NO;
        e.layer.shadowOpacity = 0;
    }];
    NoOtherEdge(drop.layer, drop.layer, 8);
}

// The same line along the lower end, for the share sheet while it floats.
static void LowEdge(UIView *drop, CGRect f, CGFloat round, BOOL on) {
    UIView *box = objc_getAssociatedObject(drop, &kLowKey);
    if (!on || Hosted(drop)) { if (box.superview) [box removeFromSuperview]; return; }
    if (!box) {
        box = [UIView new];
        box.userInteractionEnabled = NO; box.clipsToBounds = YES; box.isAccessibilityElement = NO;
        if ([box.layer respondsToSelector:NSSelectorFromString(@"setAllowsHitTesting:")]) [box.layer setValue:@NO forKey:@"allowsHitTesting"];
        RGGlassView *e = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
        e.keepsEdge = YES; e.strength = 0; e.corner = round;
        [box addSubview:e];
        objc_setAssociatedObject(drop, &kLowKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    RGGlassView *e = box.subviews.firstObject;
    CGRect b = CGRectMake(f.origin.x, CGRectGetMaxY(f) - kEdgeH, f.size.width, kEdgeH), g = CGRectMake(0, -140, f.size.width, kEdgeH + 140);
    if (box.superview != drop) [UIView performWithoutAnimation:^{   // it starts where the end of the sheet is seen now
        CALayer *seen = drop.layer.presentationLayer; CGFloat more = seen ? seen.bounds.size.height - drop.bounds.size.height : 0;
        box.frame = CGRectOffset(b, 0, more);
        [drop addSubview:box];
    }];
    if (!CGRectEqualToRect(box.frame, b)) box.frame = b;   // inside iOS's animation, if there is one
    [UIView performWithoutAnimation:^{
        if (fabs(e.corner - round) > .1) e.corner = round;
        if (!CGRectEqualToRect(e.frame, g)) { e.frame = g; [e layoutIfNeeded]; }
        e.layer.shadowOpacity = 0;
    }];
}

static void StartInside(void);
static void StartRounds(void);

static BOOL IsShare(UIView *drop, UIView *content) {
    NSNumber *known = objc_getAssociatedObject(drop, &kShareKey);
    if (known) return known.boolValue;
    Class c = NSClassFromString(@"UIActivityContentViewController");
    if (!c) return NO;
    StartInside();   // not there yet when the app started
    BOOL share = Holds(content, c, 8) && !Hosts(content, 10);   // drawn right here, in this sheet
    int tries = [objc_getAssociatedObject(drop, &kTryKey) intValue];
    if (!share && tries < 20) objc_setAssociatedObject(drop, &kTryKey, @(tries + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);   // not in there yet?
    else objc_setAssociatedObject(drop, &kShareKey, @(share), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return share;
}

// A sheet that isn't pulled up all the way floats on iOS 27.0.1: 8 points from the sides and from the end of the screen, the
// whole page a little smaller for that, on glass. Over the last 40 points of its way up it becomes an ordinary page.
static const CGFloat kAir = 8;
static char kBackKey, kClearedKey;

static BOOL Shares(UIView *drop) { return [objc_getAssociatedObject(drop, &kShareKey) boolValue]; }

static CGFloat Floats(UIView *drop, CGSize all) {   // 0 - 1
    BOOL share = Shares(drop);
    if (!(share ? On() : AnySheet()) || RGInHome || (RGIsShareHelper() && !share) || Hosted(drop)) return 0;
    CGFloat full = all.height - MAX(drop.window.safeAreaInsets.top, 20) - 10;
    if (share) full = MIN(full, all.height * .915);   // the helper's window need not know about the status bar; measured: 783 of 852
    return drop.window ? MIN(MAX((full - drop.bounds.size.height - 4) / 40, 0), 1) : 0;
}

static void Lift(UIView *drop, CGFloat f) {
    CGSize z = drop.bounds.size;
    CGFloat s = 1 - 2 * kAir * f / MAX(z.width, 1);
    CATransform3D t = f > 0 ? CATransform3DMakeScale(s, s, 1) : CATransform3DIdentity;
    if (f > 0) t.m42 = (1 - s) * z.height / 2 - kAir * f;   // 8 points above where it ended
    CALayer *l = drop.layer;
    if (CATransform3DEqualToTransform(l.sublayerTransform, t)) return;
    CATransform3D from = (l.presentationLayer ?: l).sublayerTransform;
    BOOL seen = objc_getAssociatedObject(drop, &kBackKey) || objc_getAssociatedObject(drop, &kLowKey);
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    l.sublayerTransform = t;
    [l removeAnimationForKey:@"RGLift"];
    if (seen && UIView.inheritedAnimationDuration > .05) {   // iOS lets it slide to another height
        CASpringAnimation *a = [CASpringAnimation animationWithKeyPath:@"sublayerTransform"];
        a.mass = 1; a.stiffness = 1000 / 3.; a.damping = 2 * sqrt(1000 / 3.); a.duration = a.settlingDuration;   // iOS's own for a sheet, as measured on 17.3.1 and 27.0.1: with a slower one the sides still moved when the sheet stood
        if ([a respondsToSelector:@selector(setPreferredFrameRateRange:)]) a.preferredFrameRateRange = CAFrameRateRangeMake(80, 120, 120);
        a.fromValue = [NSValue valueWithCATransform3D:from]; a.toValue = [NSValue valueWithCATransform3D:t];
        [l addAnimation:a forKey:@"RGLift"];
    }
    [CATransaction commit];
}

// The grey or white page behind a list, if it is iOS's own: clear while the sheet floats, so that the glass shows.
static BOOL Backs(UIView *v) {   // nothing there, or iOS's own colour
    UIColor *c = v.backgroundColor;
    if (!c || CGColorGetAlpha([c resolvedColorWithTraitCollection:v.traitCollection].CGColor) < .01) return YES;
    if (v.layer.contents) return NO;
    c = [c resolvedColorWithTraitCollection:v.traitCollection];
    for (UIColor *k in @[ UIColor.systemGroupedBackgroundColor, UIColor.systemBackgroundColor, UIColor.secondarySystemBackgroundColor ])
        if ([[k resolvedColorWithTraitCollection:v.traitCollection] isEqual:c]) return YES;
    return NO;
}
static void Lists(UIView *v, CGSize page, int depth, NSMutableArray<UIView *> *out) {
    for (UIView *k in v.subviews) {
        if (k.hidden || k.alpha < .01) continue;
        if ([k isKindOfClass:UITableView.class] || [k isKindOfClass:UICollectionView.class]) {
            UIView *own = [k isKindOfClass:UITableView.class] ? ((UITableView *)k).backgroundView : ((UICollectionView *)k).backgroundView;
            if (!own && k.bounds.size.width > page.width - 2 && k.bounds.size.height > page.height * .7) [out addObject:k];
        } else if (depth > 0 && ![k isKindOfClass:UIScrollView.class]) Lists(k, page, depth - 1, out);
    }
}
static BOOL ClearBacks(UIView *drop, UIView *content, BOOL on) {   // YES: the glass can be seen
    NSMapTable<UIView *, UIColor *> *was = objc_getAssociatedObject(drop, &kClearedKey);
    if (!on) {
        for (UIView *v in was) if (!v.backgroundColor || CGColorGetAlpha(v.backgroundColor.CGColor) < .01) v.backgroundColor = [was objectForKey:v];
        objc_setAssociatedObject(drop, &kClearedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return NO;
    }
    if (!was) { was = [NSMapTable weakToStrongObjectsMapTable]; objc_setAssociatedObject(drop, &kClearedKey, was, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    NSMutableArray<UIView *> *lists = [NSMutableArray new];
    Lists(content, content.bounds.size, 9, lists);
    BOOL any = NO;
    for (UIView *k in lists) {
        BOOL ours = YES;
        for (UIView *u = k; u && u != drop; u = u.superview) if (!Backs(u)) { ours = NO; break; }
        if (!ours) continue;
        any = YES;
        for (UIView *u = k; u && u != drop; u = u.superview)
            if (u.backgroundColor && CGColorGetAlpha(u.backgroundColor.CGColor) > .01) { [was setObject:u.backgroundColor forKey:u]; u.backgroundColor = UIColor.clearColor; }
    }
    return any;
}

// The rows of such a list are iOS's solid grey (white) boxes. On the glass they let it through, as much as the round buttons in the low
// share sheet of the SE do: 58 on 34.
static char kRowsKey;
static BOOL IsRowColour(UIColor *c, UITraitCollection *t) {
    if (!c) return NO;
    CGFloat r, g, b, a, r2, g2, b2, a2; if (![[c resolvedColorWithTraitCollection:t] getRed:&r green:&g blue:&b alpha:&a] || a < .99) return NO;
    for (UIColor *k in @[ UIColor.secondarySystemGroupedBackgroundColor, UIColor.tertiarySystemBackgroundColor ])
        if ([[k resolvedColorWithTraitCollection:t] getRed:&r2 green:&g2 blue:&b2 alpha:&a2] && fabs(r - r2) + fabs(g - g2) + fabs(b - b2) < .012) return YES;
    return NO;
}
static void ClearRow(UIView *v, UIView *cell, NSMapTable *was, int depth) {
    if (IsRowColour(v.backgroundColor, v.traitCollection) && v.bounds.size.width > cell.bounds.size.width - 2 && v.bounds.size.height > cell.bounds.size.height - 4) {
        [was setObject:v.backgroundColor forKey:v];
        v.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) { return t.userInterfaceStyle == UIUserInterfaceStyleDark ? [UIColor colorWithWhite:1 alpha:.11] : [UIColor colorWithWhite:1 alpha:.6]; }];
    }
    if (depth > 0) for (UIView *k in v.subviews) ClearRow(k, cell, was, depth - 1);
}
static void GlassRows(UIView *drop) {
    UIView *g = objc_getAssociatedObject(drop, &kBackKey); NSMapTable<UIView *, UIColor *> *was = objc_getAssociatedObject(drop, &kRowsKey);
    if (!g && !was) return;
    if (!g.superview || g.hidden || !AnySheet()) {   // it is an ordinary page now
        if (!was) return;
        [UIView performWithoutAnimation:^{ for (UIView *v in was) if (v.backgroundColor && CGColorGetAlpha([v.backgroundColor resolvedColorWithTraitCollection:v.traitCollection].CGColor) < .7) v.backgroundColor = [was objectForKey:v]; }];
        objc_setAssociatedObject(drop, &kRowsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); return;
    }
    if (!was) { was = [NSMapTable weakToStrongObjectsMapTable]; objc_setAssociatedObject(drop, &kRowsKey, was, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    UIView *content = ViewOf(drop, @"contentView"); NSMutableArray<UIView *> *lists = [NSMutableArray new]; Lists(content, content.bounds.size, 9, lists);
    [UIView performWithoutAnimation:^{
        for (UIView *l in lists) for (UIView *cell in [l isKindOfClass:UITableView.class] ? (NSArray *)((UITableView *)l).visibleCells : (NSArray *)((UICollectionView *)l).visibleCells) ClearRow(cell, cell, was, 2);
    }];
}

static void Backing(UIView *drop, UIView *content, CGRect f, CGFloat round, BOOL on) {
    RGGlassView *g = objc_getAssociatedObject(drop, &kBackKey);
    if (!g && !on) return;
    if (!g) {
        g = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
        g.solid = YES; g.edgeless = YES;   // the line along the top is there already
        objc_setAssociatedObject(drop, &kBackKey, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [UIView performWithoutAnimation:^{
        BOOL seen = ClearBacks(drop, content, on);
        if (g.superview != drop) [drop insertSubview:g atIndex:0]; else if (drop.subviews.firstObject != g) [drop sendSubviewToBack:g];
        if (g.hidden != !seen) g.hidden = !seen;
        if (fabs(g.corner - round) > .1) g.corner = round;
        if (!CGRectEqualToRect(g.frame, f)) { g.frame = f; [g layoutIfNeeded]; }
    }];
}

// Where a part of the sheet is in it, without the sheet's own scale.
static CGRect Within(UIView *v, UIView *drop) {
    CGRect f = v.frame;
    for (UIView *u = v.superview; u && u != drop; u = u.superview) f = CGRectOffset(f, u.frame.origin.x - u.bounds.origin.x, u.frame.origin.y - u.bounds.origin.y);
    return f;
}

static void NoCloseButton(UINavigationBar *bar, int depth, UIView *in);
static UINavigationBar *BarIn(UIView *v, int depth);
static void RoundTop(UIView *drop) {
    static BOOL busy;
    UIView *home = drop.superview, *content = busy || !home ? nil : ViewOf(drop, @"contentView");
    if (!content.superview) return;
    // The first page of an app, and one over the whole screen, are in such a view too.
    CGSize all = home.bounds.size, z = drop.bounds.size;
    CGFloat top = drop.center.y - z.height / 2, own = drop.layer.cornerRadius;
    BOOL sheet = all.width <= 500 && all.height > all.width && z.width >= all.width - 1 && z.height >= 120 && top > 8 && own < 11.5;   // iPhone, upright; the app chose no roundness of its own
    sheet = sheet && (AnySheet() || On()) && (IsShare(drop, content) ? On() : AnySheet());
    // With the phone turned, only Photos' share sheet: it stands in the middle, narrower than the screen.
    BOOL side = !sheet && all.width > all.height && all.height > 300 && all.height < 500 && z.width < all.width - 60 && z.width > 300 && z.height > 200 && own < 11.5 && [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.mobileslideshow"] && On() && IsShare(drop, content);
    sheet = sheet || side;
    // Cut where the sheet itself cuts, not the app's page: that one may be shown somewhere else later.
    UIView *cut = content.superview != drop && CGSizeEqualToSize(content.superview.bounds.size, content.bounds.size) ? content.superview : content;
    NSArray *old = objc_getAssociatedObject(drop, &kOldKey);
    CALayer *l = cut.layer;
    busy = YES;
    @try {
        if (!sheet) {
            if (!old) return;
            CALayer *was = ((UIView *)old[0]).layer;
            was.cornerRadius = [old[1] doubleValue]; was.maskedCorners = [old[2] unsignedIntegerValue]; was.masksToBounds = [old[3] boolValue]; was.cornerCurve = old[4];
            objc_setAssociatedObject(drop, &kOldKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            ((UIView *)objc_getAssociatedObject(drop, &kEdgeKey)).hidden = YES;
            Lift(drop, 0); Backing(drop, content, CGRectZero, kTop, NO); LowEdge(drop, CGRectZero, kTop, NO);
            [gSheets removeObject:drop];
            if (all.width > all.height && Shares(drop)) { UINavigationBar *bar = BarIn(drop, 8); if (bar) NoCloseButton(bar, 1, bar); }   // turned: Photos' page with the pictures
            return;
        }
        if (!old) objc_setAssociatedObject(drop, &kOldKey, @[ cut, @(l.cornerRadius), @(l.maskedCorners), @(l.masksToBounds), l.cornerCurve ?: kCACornerCurveCircular ], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!gSheets) gSheets = [NSHashTable weakObjectsHashTable];
        [gSheets addObject:drop];
        if (!l.masksToBounds) l.masksToBounds = YES;
        CGFloat air = side ? 0 : Floats(drop, all), round = kTop + rint((drop.window.safeAreaInsets.bottom > 0 ? 8 : 0) * air);   // the lower corners follow those of the screen
        CACornerMask upper = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
        if (air > 0) upper |= kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
        if (l.maskedCorners != upper) l.maskedCorners = upper;
        if (fabs(l.cornerRadius - round) > .1) l.cornerRadius = round;
        if (![l.cornerCurve isEqual:kCACornerCurveCircular]) l.cornerCurve = kCACornerCurveCircular;   // the curve of the line
        // Solid border around the whole sheet when the theme is on (0.3.64)
        if (RG.borderTheme) {
            CGFloat bw = 1.5 / UIScreen.mainScreen.scale;
            BOOL dark = drop.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
            l.borderWidth = bw;
            l.borderColor = [UIColor colorWithWhite:dark ? 1 : 0 alpha:.6].CGColor;
        } else if (l.borderWidth > 0) {
            l.borderWidth = 0;
        }
        CGRect at = Within(cut, drop);
        Lift(drop, air);
        Backing(drop, content, at, round, air > 0 && !Shares(drop));   // the share sheet has iOS's own blur behind everything
        LowEdge(drop, at, round, air > 0 && Shares(drop));
        Edge(drop, at, round);
    } @finally { busy = NO; }
}

// The page behind a sheet is darker on iOS 27: .20 instead of .12, in dark mode .48 instead of .29. Only those two.
// Behind the share sheet nothing is darker while it is low. iOS mixes black with grey on the way up: the greyer, the higher.
static BOOL ShareOpen(void) {
    if (!On() || RGInHome) return NO;
    for (UIScene *c in UIApplication.sharedApplication.connectedScenes) if ([c isKindOfClass:UIWindowScene.class])
        for (UIWindow *w in ((UIWindowScene *)c).windows) {
            if (w.bounds.size.width > 500 || w.bounds.size.width > w.bounds.size.height) continue;
            UIViewController *v = w.rootViewController;
            for (int i = 0; v && i < 12; i++, v = v.presentedViewController) if ([v isKindOfClass:UIActivityViewController.class]) return YES;
        }
    return NO;
}
static UIColor *Lighter(UIColor *c) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        UIColor *k = [c resolvedColorWithTraitCollection:t]; CGFloat r, g, b, a;
        return [k getRed:&r green:&g blue:&b alpha:&a] ? [UIColor colorWithRed:r green:g blue:b alpha:a * MIN(MAX((r + g) / 2 / .2, 0), 1)] : k;
    }];
}
static UIColor *Darker(UIColor *c) {
    if (c && ShareOpen()) return Lighter(c);
    if (!c || !AnySheet()) return c;
    UIColor *(^one)(UIColor *) = ^UIColor *(UIColor *k) {
        CGFloat w, a;
        if (![k getWhite:&w alpha:&a] || w > .01) return k;
        return fabs(a - .12) < .006 ? [UIColor colorWithWhite:0 alpha:.2] : fabs(a - .29) < .01 ? [UIColor colorWithWhite:0 alpha:.48] : k;
    };
    UITraitCollection *light = [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleLight], *dark = [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleDark];
    UIColor *l = [c resolvedColorWithTraitCollection:light], *d = [c resolvedColorWithTraitCollection:dark], *nl = one(l), *nd = one(d);
    if (nl == l && nd == d) return c;
    if ([l isEqual:d]) return nl;
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) { return one([c resolvedColorWithTraitCollection:t]); }];
}
%group Dim
%hook UIDimmingView
- (void)setBackgroundColor:(UIColor *)c {
    UIColor *n = c;
    @try { n = Darker(c); } @catch (NSException *e) { n = c; }
    %orig(n);
}
%end
%end

%group Sheet
%hook UIDropShadowView
- (void)layoutSubviews { %orig; Safe(^{ RoundTop((UIView *)self); }); }
- (void)didMoveToWindow {   // closed: the app may show the same page somewhere else, with its own background
    %orig;
    UIView *me = (UIView *)self;
    if (!me.window && objc_getAssociatedObject(me, &kClearedKey)) Safe(^{
        ClearBacks(me, nil, NO);
        NSMapTable<UIView *, UIColor *> *rows = objc_getAssociatedObject(me, &kRowsKey); for (UIView *v in rows) v.backgroundColor = [rows objectForKey:v];
        objc_setAssociatedObject(me, &kRowsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    });
}
%end
%end

%group SheetCorners
%hook UIDropShadowView
- (void)updateCornerClippingViews { %orig; if ([gSheets containsObject:(UIView *)self]) Safe(^{ RoundTop((UIView *)self); }); }
%end
%end

// --------------------------------------------------------------- the lists ---

// Whatever part of a row is as wide as the row and already a little round. Which corners stays iOS's choice:
// only those at the ends of a list.
static void RoundRow(UIView *v, CGFloat width, int depth) {
    CALayer *l = v.layer;
    if (l.cornerRadius > 4 && l.cornerRadius < kRows - .1 && v.bounds.size.width > width - 2 && v.bounds.size.height > 40) {
        l.cornerRadius = kRows;
        if (![l.cornerCurve isEqual:kCACornerCurveContinuous]) l.cornerCurve = kCACornerCurveContinuous;
        // The theme: a solid border like the buttons in the rest of the app (0.3.63)
        if (RG.borderTheme) {
            CGFloat bw = 1.5 / UIScreen.mainScreen.scale;
            BOOL dark = v.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
            l.borderWidth = bw;
            l.borderColor = [UIColor colorWithWhite:dark ? 1 : 0 alpha:.6].CGColor;
        } else if (l.borderWidth > 0) {
            l.borderWidth = 0;
        }
    }
    if (depth > 0) for (UIView *k in v.subviews) RoundRow(k, width, depth - 1);
}

// The picture in front of the name, as on iOS 27: 32 points from the edge of the card, the name at 58. Only moved: iOS goes
// on laying them out where it wants. The card is a little lighter there (73 instead of 63 in dark mode).
static char kLightKey;
static void Shift(UIView *v, CGFloat x) {
    if (!v || v.bounds.size.width < 1) return;
    CGAffineTransform t = CGAffineTransformMakeTranslation(x, 0);
    if (fabs(v.transform.tx - x) > .25) [UIView performWithoutAnimation:^{ v.transform = t; }];
}
static void IconFirst(UIView *cell) {
    if (cell.effectiveUserInterfaceLayoutDirection != UIUserInterfaceLayoutDirectionLeftToRight) return;
    UIView *icon = ViewOf(cell, @"imageStackView"), *name = ViewOf(cell, @"titleStackView"), *body = icon.superview;
    if (!body || name.superview != body || icon.center.x < cell.bounds.size.width / 2) return;   // not laid out yet, or not as we know it
    for (UIView *v in @[ icon, ViewOf(cell, @"activitySlotView") ?: icon ]) if (v.superview == body) Shift(v, 32 - v.center.x);
    for (UIView *v in @[ name, ViewOf(cell, @"titleSlotView") ?: name ]) if (v.superview == body) Shift(v, 58 - (v.center.x - v.bounds.size.width / 2));
    UIView *light = objc_getAssociatedObject(cell, &kLightKey);
    if (!light) {   // in light mode the cards are darker than the sheet on iOS 27: 233 on 242, not white
        light = [UIView new]; light.userInteractionEnabled = NO; light.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) { return t.userInterfaceStyle == UIUserInterfaceStyleDark ? [UIColor colorWithWhite:1 alpha:.052] : [UIColor colorWithWhite:233 / 255. alpha:1]; }];
        objc_setAssociatedObject(cell, &kLightKey, light, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [UIView performWithoutAnimation:^{
        UIView *low = [body.subviews indexOfObject:name] < [body.subviews indexOfObject:icon] ? name : icon;
        if (light.superview != body) [body insertSubview:light belowSubview:low];
        if (!CGRectEqualToRect(light.frame, body.bounds)) light.frame = body.bounds;
    }];
}

static void Row(UIView *cell) {
    static Class c; if (!c) c = NSClassFromString(@"UIActivityActionGroupCell");
    if (c && On() && [cell isKindOfClass:c] && cell.bounds.size.width > 200) { RoundRow(cell, cell.bounds.size.width, 4); IconFirst(cell); }
}

// Behind the low sheet nothing is darker, behind the high one the page is, and through iOS's blur the sheet took that over: it changed
// its colour on the way up (0.3.12). On the SE it is 34 37 42 low and 33 33 35 high. So: nearly that colour on top of the blur, always.
static char kEvenKey;
// Photos with the phone turned: the page with the pictures to choose from is one of these too, and black.
static BOOL HoldsPictures(UIViewController *v, Class c, int depth) {
    if ([v isKindOfClass:c]) return YES;
    if (depth > 0) for (UIViewController *k in v.childViewControllers) if (HoldsPictures(k, c, depth - 1)) return YES;
    return NO;
}
static BOOL Black(UIViewController *c) {
    CGSize z = c.viewIfLoaded.window.bounds.size; Class p = NSClassFromString(@"PUCarouselSharingViewController");
    return p && z.width > z.height && z.height < 500 && RG.navBars && RG.toolbars && HoldsPictures(c.navigationController.topViewController ?: c, p, 4);
}
static void EvenColour(UIViewController *c) {
    UIVisualEffectView *back = (UIVisualEffectView *)ViewOf(c, @"backgroundView"); if (![back isKindOfClass:UIVisualEffectView.class]) return;
    UIView *k = objc_getAssociatedObject(back, &kEvenKey); BOOL on = On();
    if (!k) {
        if (!on) return;
        k = [UIView new]; k.userInteractionEnabled = NO;
        k.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
            return t.userInterfaceStyle == UIUserInterfaceStyleDark ? [UIColor colorWithRed:33 / 255. green:33 / 255. blue:35 / 255. alpha:.88] : [UIColor colorWithRed:242 / 255. green:242 / 255. blue:240 / 255. alpha:.88];
        }];
        objc_setAssociatedObject(back, &kEvenKey, k, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIView *in = back.contentView;
    if (k.superview != in) { k.frame = in.bounds; k.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; [in insertSubview:k atIndex:0]; }   // grows along inside iOS's own animation
    if (k.hidden == on) k.hidden = !on;
    static char was; UIColor *grey = objc_getAssociatedObject(k, &was); if (!grey) { grey = k.backgroundColor; objc_setAssociatedObject(k, &was, grey, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    UIColor *want = Black(c) && k.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark ? UIColor.blackColor : grey; if (k.backgroundColor != want) k.backgroundColor = want;
}

// iOS may lay the sheet out only once before it slides in, when the list isn't in it yet, and the next time when it stands still (Photos
// with the phone turned): it got its look .6 s late. So the page itself says that it is there, and before the next picture is drawn its sheet gets it.
static __weak UIViewController *sNewPage; static int sNewTries, sCaught;
static void NewPage(UIViewController *c) {
    static char kSeen; UIView *v = c.viewIfLoaded; if (!v || !On() || sNewPage == c) return;
    CGSize z = UIScreen.mainScreen.bounds.size; NSNumber *way = @(z.width > z.height); if ([objc_getAssociatedObject(c, &kSeen) isEqual:way]) return;
    objc_setAssociatedObject(c, &kSeen, way, OBJC_ASSOCIATION_RETAIN_NONATOMIC); sNewPage = c; sNewTries = 0;
}
static void CatchPage(void) {
    UIViewController *c = sNewPage; if (!c) return;
    if (sNewTries++ > 60) { sNewPage = nil; return; }
    static Class d; if (!d) d = NSClassFromString(@"UIDropShadowView");
    UIView *drop = c.viewIfLoaded.window ? c.view.superview : nil; while (drop && ![drop isKindOfClass:d]) drop = drop.superview;
    if (!drop) return;
    if ([gSheets containsObject:drop]) { sNewPage = nil; return; }
    if (![objc_getAssociatedObject(drop, &kShareKey) boolValue]) { UIView *in = ViewOf(drop, @"contentView"); if (in && [c.view isDescendantOfView:in] && !Hosts(in, 10)) objc_setAssociatedObject(drop, &kShareKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    [UIView performWithoutAnimation:^{ RoundTop(drop); }];
    if ([gSheets containsObject:drop]) {
        // iOS lets its own small corners change during the way up, which would cover ours until the end.
        UIView *in = ViewOf(drop, @"contentView");
        for (UIView *v in @[ in ?: drop, in.superview ?: drop ]) for (NSString *k in v.layer.animationKeys.copy) if ([k hasPrefix:@"cornerRadius"]) [v.layer removeAnimationForKey:k];
        sCaught++; sNewPage = nil; if (RGRecording) RGRec(@"share sheet: has its look before it slides in"); }
}

%group Contents
%hook UIActivityContentViewController
- (void)viewDidLayoutSubviews {
    %orig;
    Safe(^{ NewPage((UIViewController *)self); });
    Safe(^{ EvenColour((UIViewController *)self); });
    Safe(^{ for (UIView *k in ViewOf(self, @"activityCollectionView").subviews) Row(k); });
}
- (void)collectionView:(UICollectionView *)v willDisplayCell:(UICollectionViewCell *)cell forItemAtIndexPath:(NSIndexPath *)path {
    %orig;
    Safe(^{ Row(cell); });
}
%end
%end

%group Gaps
%hook SHSheetContentLayoutProvider
- (id)_layoutForActionsSectionWithContext:(id)context {   // 20 points between the cards instead of 10
    id s = %orig;
    @try {
        if (On() && [s isKindOfClass:NSCollectionLayoutSection.class]) {
            NSDirectionalEdgeInsets i = ((NSCollectionLayoutSection *)s).contentInsets;
            if (i.top + i.bottom < 15) { i.bottom += 10; ((NSCollectionLayoutSection *)s).contentInsets = i; }
        }
    } @catch (NSException *e) {}
    return s;
}
%end
%end

%group Sections
%hook _UICollectionViewListLayoutSection
- (double)_effectiveCornerRadius { double r = %orig; return (On() || AnySheet()) && r > 4 && r < kRows ? kRows : r; }
%end
%end

static void StartSections(void) {   // in the helpers only: apps have it from Tweak.x
    static BOOL done;
    if (done || !RGIsShareHelper() || !Owns(NSClassFromString(@"_UICollectionViewListLayoutSection"), @"_effectiveCornerRadius")) return;
    done = YES;
    %init(Sections);
}

// The parts of the share sheet are often loaded only when it opens.
static void StartInside(void) {
    static BOOL done;
    Class c = NSClassFromString(@"UIActivityContentViewController");
    if (done || !c) return;
    done = YES;
    if (Owns(c, @"viewDidLayoutSubviews") && Owns(c, @"collectionView:willDisplayCell:forItemAtIndexPath:")) %init(Contents);
    if (Owns(NSClassFromString(@"SHSheetContentLayoutProvider"), @"_layoutForActionsSectionWithContext:")) %init(Gaps);
    StartRounds();
    StartSections();
}

%group Opening
%hook UIActivityViewController
- (void)viewDidLoad { StartInside(); %orig; }
%end
%end

static void StartOpening(void) {
    static BOOL done;
    if (done || !Owns(NSClassFromString(@"UIActivityViewController"), @"viewDidLoad")) return;
    done = YES;
    %init(Opening);
}

// ------------------------------------------------- Look Up and Translate ---

// Their round close button: 44 points of glass at iOS 27's place. iOS's button stays and moves along; only its two
// pictures are out of sight. Around it, where the new circle is larger, a view of ours presses it.
@interface RGCloseRing : UIControl
@property (nonatomic, weak) UIControl *button;
@property (nonatomic, weak) UIView *stack;   // out of sight, and moved, for as long as our circle is there
@end
@implementation RGCloseRing
// The picture's own button inside iOS's bar button does nothing by itself; the one around it has the action.
- (void)press {
    UIControl *does = self.button;
    for (UIView *u = self.button; u && u != self.stack.superview; u = u.superview) if ([u isKindOfClass:UIControl.class] && ((UIControl *)u).allTargets.count) does = (UIControl *)u;
    [does sendActionsForControlEvents:UIControlEventTouchUpInside];
}
- (BOOL)isAccessibilityElement { return NO; }
@end

static char kCloseKey;
static BOOL IsCross(UIImageView *v) {
    if (![v isKindOfClass:UIImageView.class] || !v.image.isSymbolImage) return NO;
    @try { id n = [v.image.imageAsset valueForKey:@"assetName"]; return [n isKindOfClass:NSString.class] && [n isEqualToString:@"xmark"]; } @catch (NSException *e) { return NO; }
}
static UIImageView *CrossIn(UIView *v, int depth) {
    for (UIView *k in v.subviews) {
        if ([k.layer.name isEqualToString:@"RGClose"]) continue;   // ours: found first, it kept the new pictures of iOS from being hidden (0.2.34)
        if (IsCross((UIImageView *)k)) return (UIImageView *)k;
        UIImageView *f = depth > 0 ? CrossIn(k, depth - 1) : nil;
        if (f) return f;
    }
    return nil;
}
static UINavigationBar *BarIn(UIView *v, int depth) {
    for (UIView *k in v.subviews) {
        if ([k isKindOfClass:UINavigationBar.class] && !k.hidden) return (UINavigationBar *)k;
        UINavigationBar *f = depth > 0 && ![k isKindOfClass:UIScrollView.class] ? BarIn(k, depth - 1) : nil;
        if (f) return f;
    }
    return nil;
}

// By an empty mask: iOS puts the opacity of a bar's button back to 1 on its own (Look Up, 0.2.33).
static void OutOfSight(UIView *v) {
    if ([v.layer.mask.name isEqualToString:@"RGHide"]) return;
    CALayer *m = [CALayer layer];
    m.name = @"RGHide";
    v.layer.mask = m;
}

// Photos turned while its share sheet is open: the same bar gets "X" and "Next" for the page with the pictures, and what stood
// there upright has to go (until 0.3.52 our circle stayed over the title, and "Next" out of sight).
static void NoCloseButton(UINavigationBar *bar, int depth, UIView *in) {
    UIView *box = objc_getAssociatedObject(in, &kCloseKey);
    if (box) {
        UIView *stack = ((RGCloseRing *)box.subviews.lastObject).stack;
        [UIView performWithoutAnimation:^{
            [box removeFromSuperview];
            if ([stack.layer.mask.name isEqualToString:@"RGHide"]) stack.layer.mask = nil;
            if (stack && !CGAffineTransformIsIdentity(stack.transform)) stack.transform = CGAffineTransformIdentity;
        }];
        objc_setAssociatedObject(in, &kCloseKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [stack setNeedsLayout]; [in setNeedsLayout]; [bar setNeedsLayout];
        return;
    }
    if (depth > 0) for (UIView *k in in.subviews) NoCloseButton(bar, depth - 1, k);
}

static void CloseButton(UIView *drop, CGFloat lower) {
    UINavigationBar *bar = BarIn(drop, 8);
    if (!bar || bar.effectiveUserInterfaceLayoutDirection != UIUserInterfaceLayoutDirectionLeftToRight) return;
    UIImageView *cross = CrossIn(bar, 9), *plate = nil;
    UIControl *button = nil;
    UIView *stack = cross, *content = nil;
    for (UIView *u = cross; u && u != bar; u = u.superview) {
        if (!button && [u isKindOfClass:UIControl.class]) button = (UIControl *)u;
        if (!plate) for (UIView *k in u.superview.subviews)
            if (k != cross && [k isKindOfClass:UIImageView.class] && ((UIImageView *)k).image && fabs(k.bounds.size.width - k.bounds.size.height) < 1 && k.bounds.size.width > 26 && k.bounds.size.width < 36) plate = (UIImageView *)k;
        if ([NSStringFromClass(u.class) isEqualToString:@"_UIButtonBarStackView"]) { stack = u; content = u.superview; break; }
    }
    if (!cross || !plate || !button || !content) return;
    UIView *box = objc_getAssociatedObject(content, &kCloseKey);
    if (!box) {
        box = [UIView new];
        box.layer.name = @"RGClose";
        RGGlassView *g = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
        g.frame = CGRectMake(0, 0, 44, 44);
        UIImageView *x = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"xmark" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:18.5 weight:UIImageSymbolWeightRegular]]];
        x.tintColor = UIColor.labelColor;
        x.contentMode = UIViewContentModeCenter;
        x.frame = g.frame;
        x.userInteractionEnabled = NO;
        RGCloseRing *ring = [[RGCloseRing alloc] initWithFrame:g.frame];
        [ring addTarget:ring action:@selector(press) forControlEvents:UIControlEventTouchUpInside];
        [box addSubview:g]; [box addSubview:x]; [box addSubview:ring];
        objc_setAssociatedObject(content, &kCloseKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    ((RGCloseRing *)box.subviews.lastObject).button = button; ((RGCloseRing *)box.subviews.lastObject).stack = stack;
    CGFloat x = content.bounds.size.width - 16 - 22;
    CGPoint p = [plate.superview convertPoint:plate.center toView:content];
    CGAffineTransform t = stack.transform;
    CGFloat want = x - (p.x - t.tx);
    CGRect f = CGRectMake(x - 22, p.y - 22 + lower, 44, 44);
    [UIView performWithoutAnimation:^{
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        if (fabs(t.tx - want) > .25 && fabs(want) < 30) { CGAffineTransform n = t; n.tx = want; stack.transform = n; }
        // Always under iOS's button: after the phone was turned it lay on top of it and took its touches (0.3.52).
        NSArray *all = content.subviews; UIView *over = stack; while (over.superview && over.superview != content) over = over.superview;
        if (box.superview != content || [all indexOfObject:box] > [all indexOfObject:over]) [content insertSubview:box belowSubview:over];
        if (!CGRectEqualToRect(box.frame, f)) box.frame = f;
        // All of iOS's button at once, whatever pictures it puts into it. It still takes the touches.
        OutOfSight(stack);
        [CATransaction commit];
    }];
}

// Translate's lists are plain boxes, drawn by SwiftUI, which puts its own corners back now and then.
static void Boxes(UIView *v, CGFloat width, int depth) {
    for (UIView *k in v.subviews) {
        CALayer *l = k.layer;
        CGFloat h = k.bounds.size.height, r = MIN(kRows, h / 2);
        if (l.masksToBounds && l.cornerRadius > 9 && l.cornerRadius < 11 && k.bounds.size.width > width - 50 && h >= 40) {
            l.cornerRadius = r;
            if (![l.cornerCurve isEqual:kCACornerCurveContinuous]) l.cornerCurve = kCACornerCurveContinuous;
        }
        if (depth > 0 && [NSStringFromClass(v.class) rangeOfString:@"PlatformGroupContainer"].location == NSNotFound) Boxes(k, width, depth - 1);
    }
}

// Glass under a button that keeps its own text: Options and Edit Actions.
static char kPillKey, kListKey;
static UIView *FindKind(UIView *v, Class c, int depth) {
    if (!c) return nil;
    for (UIView *k in v.subviews) {
        if ([k isKindOfClass:c]) return k;
        UIView *f = depth > 0 ? FindKind(k, c, depth - 1) : nil;
        if (f) return f;
    }
    return nil;
}
static void Pill(UIView *button, UIView *home, CGRect f) {   // f in home, which holds the button
    RGGlassView *g = objc_getAssociatedObject(button, &kPillKey);
    if (!g) {
        g = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
        objc_setAssociatedObject(button, &kPillKey, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [UIView performWithoutAnimation:^{
        UIView *under = button; while (under.superview && under.superview != home) under = under.superview;
        if (g.superview != home) [home insertSubview:g belowSubview:under];
        if (!CGRectEqualToRect(g.frame, f)) { g.corner = f.size.height / 2; g.frame = f; [g layoutIfNeeded]; }
    }];
}
static NSString *NoDots(NSString *t) {
    for (NSString *d in @[ @"\u2026", @"..." ]) if ([t hasSuffix:d]) return [t substringToIndex:t.length - d.length];
    return t;
}
// Low, it opens all the way as soon as a finger starts to scroll its list up, instead of only following the finger. So that
// iOS doesn't pull it too, its own way of doing that is off for as long as it is low. By its top it is still pulled freely.
static UISheetPresentationController *SheetOf(UIView *list) {
    UIViewController *v = nil;
    for (UIResponder *r = list; r && !v; r = r.nextResponder) if ([r isKindOfClass:UIViewController.class]) v = (UIViewController *)r;
    while (v.parentViewController) v = v.parentViewController;
    if (!v.presentingViewController) return nil;
    UIPresentationController *p = v.presentationController;
    return [p isKindOfClass:UISheetPresentationController.class] ? (UISheetPresentationController *)p : nil;
}
static int sOpened;
@interface RGSheetOpener : NSObject
@end
@implementation RGSheetOpener
+ (void)scrolls:(UIPanGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan || !On()) return;
    UIView *list = g.view, *drop = nil;
    for (UIView *u = list; u && !drop; u = u.superview) if ([gSheets containsObject:u]) drop = u;
    CGPoint v = [g velocityInView:list], t = [g translationInView:list];
    BOOL up = v.y < 0 || (v.y == 0 && t.y < 0);
    if (!drop.superview || !up || fabs(v.x) > fabs(v.y) || drop.bounds.size.height > drop.superview.bounds.size.height * .88) return;
    Safe(^{
        UISheetPresentationController *s = SheetOf(list);
        if (!s) return;
        NSString *to = UISheetPresentationControllerDetentIdentifierLarge;
        // The last one is the highest; ones of iOS's own may have another name. (iOS 15 has only its own two.)
        NSString *(^name)(id) = ^NSString *(id d) { return [d respondsToSelector:NSSelectorFromString(@"identifier")] ? [d valueForKey:@"identifier"] : nil; };
        BOOL large = NO; for (id d in s.detents) if ([name(d) isEqualToString:to]) large = YES;
        if (!large && name(s.detents.lastObject)) to = name(s.detents.lastObject);
        sOpened++; if (RGRecording) RGRec([NSString stringWithFormat:@"share sheet opens all the way, of %d heights to %@", (int)s.detents.count, to]);
        [s animateChanges:^{ s.selectedDetentIdentifier = to; }];
    });
}
@end
static void OpensAtOnce(UIView *drop, UICollectionView *list) {
    static char kDone;
    UISheetPresentationController *s = SheetOf(list);
    if (!s || s.detents.count < 2) return;
    if (!objc_getAssociatedObject(list, &kDone)) {
        objc_setAssociatedObject(list, &kDone, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [list.panGestureRecognizer addTarget:RGSheetOpener.class action:@selector(scrolls:)];
    }
    BOOL low = drop.bounds.size.height < drop.superview.bounds.size.height * .88;
    if (s.prefersScrollingExpandsWhenScrolledToEdge == low) s.prefersScrollingExpandsWhenScrolledToEdge = !low;
}
// ---------------------------------------------------------- the round buttons ---

// As on iOS 27 the first three actions are round buttons under the apps, with "View More" beside them, and are missing in the list below.
// iOS 17 lists all of them. It keeps its list; the three are only left out of what it is built from, and the first card starts lower,
// which leaves room for ours. They start an action the way iOS's own rows do. If one of them has no name or no picture, or
// anything is not as we know it, everything stays iOS's.
static const CGFloat kRoundH = 132, kDisc = 62;
static BOOL sNoRounds; static NSString *sFirstCard; static char kThree, kFrom, kMade, kFirst, kRowKey;
static id Get(id o, NSString *getter) { SEL s = NSSelectorFromString(getter); return [o respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(o, s) : nil; }
static id Get1(id o, NSString *getter, id a) { SEL s = NSSelectorFromString(getter); return [o respondsToSelector:s] ? ((id (*)(id, SEL, id))objc_msgSend)(o, s, a) : nil; }

// Photos' own sheet has one height only: there the fourth is an action too, and no "View More".
static NSUInteger Wanted(void) { static NSUInteger n; if (!n) n = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.mobileslideshow"] ? 4 : 3; return n; }

@interface RGAction : NSObject
@property (nonatomic, strong) id ident; @property (nonatomic, copy) NSString *name; @property (nonatomic, strong) UIImage *picture;
@end
@implementation RGAction
@end

static RGAction *ActionFor(id source, id ident) {
    id proxy = Get1(source, @"actionProxyForIdentifier:", ident), act = Get(proxy, @"activity") ?: Get1(source, @"activityForIdentifier:", ident);
    NSString *t = Get(proxy, @"activityTitle"); if (![t isKindOfClass:NSString.class] || !t.length) t = Get(act, @"activityTitle");
    NSString *sign = Get(act, @"_systemImageName"); UIImage *im = nil;
    UIImageSymbolConfiguration *c = [UIImageSymbolConfiguration configurationWithPointSize:23 weight:UIImageSymbolWeightRegular];
    if ([sign isKindOfClass:NSString.class] && sign.length) {
        im = [UIImage systemImageNamed:sign withConfiguration:c]; SEL own = NSSelectorFromString(@"_systemImageNamed:");
        if (!im && [UIImage respondsToSelector:own]) im = [((id (*)(id, SEL, id))objc_msgSend)(UIImage.class, own, sign) imageWithConfiguration:c];
    }
    if (!im) { id k = Get(act, @"_actionImage"); if ([k isKindOfClass:UIImage.class]) im = k; }
    if (!proxy || ![t isKindOfClass:NSString.class] || !t.length || !im) return nil;
    RGAction *a = [RGAction new]; a.ident = ident; a.name = t; a.picture = im; return a;
}
static BOOL YesTo(id o, NSString *getter) { SEL s = NSSelectorFromString(getter); return [o respondsToSelector:s] && ((BOOL (*)(id, SEL))objc_msgSend)(o, s); }

// Turned, only Photos' sheet gets the round buttons; without them the three (four) were just missing there (up to 0.3.50).
static BOOL Lying(void) { CGSize z = UIScreen.mainScreen.bounds.size; return z.width > z.height && Wanted() == 3; }
static id WithoutThree(id source, NSDiffableDataSourceSnapshot *s) {
    if (Lying()) { objc_setAssociatedObject(source, &kThree, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); objc_setAssociatedObject(source, &kFrom, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); sFirstCard = nil; return s; }
    if (!On() || sNoRounds || ![s isKindOfClass:NSDiffableDataSourceSnapshot.class]) { objc_setAssociatedObject(source, &kThree, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); return s; }
    if (objc_getAssociatedObject(source, &kFrom) == s) return objc_getAssociatedObject(source, &kMade) ?: s;
    objc_setAssociatedObject(source, &kFrom, s, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(source, &kMade, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); objc_setAssociatedObject(source, &kThree, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); sFirstCard = nil;
    id state = Get(source, @"state"); NSArray *hero = Get(state, @"heroActionIdentifiers"), *info = Get(state, @"informationalActionIdentifiers");
    if (!state || hero.count || UIContentSizeCategoryIsAccessibilityCategory(UIApplication.sharedApplication.preferredContentSizeCategory) || UIApplication.sharedApplication.userInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft) return s;
    NSMutableArray<RGAction *> *three = [NSMutableArray new]; NSMutableArray *cards = [NSMutableArray new]; int all = 0;
    for (id section in s.sectionIdentifiers) {
        BOOL card = NO;
        for (id i in [s itemIdentifiersInSectionWithIdentifier:section]) {
            id proxy = [info containsObject:i] ? nil : Get1(source, @"actionProxyForIdentifier:", i); if (!proxy || YesTo(proxy, @"isUserDefaultsActivity")) continue;
            all++; card = YES;
            if (three.count < Wanted() && !YesTo(proxy, @"isDisabled")) { RGAction *a = ActionFor(source, i); if (a) [three addObject:a]; }
        }
        if (card) [cards addObject:section];
    }
    if (three.count < Wanted() || all < (int)Wanted() + 2) return s;
    NSDiffableDataSourceSnapshot *n = [s copy]; [n deleteItemsWithIdentifiers:[three valueForKey:@"ident"]];
    id first = nil;
    for (id section in cards) { if ([n numberOfItemsInSection:section] == 0) [n deleteSectionsWithIdentifiers:@[ section ]]; else if (!first) first = section; }
    if (!first) return s;
    objc_setAssociatedObject(source, &kThree, three, OBJC_ASSOCIATION_RETAIN_NONATOMIC); objc_setAssociatedObject(source, &kFirst, first, OBJC_ASSOCIATION_RETAIN_NONATOMIC); objc_setAssociatedObject(source, &kMade, n, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    sFirstCard = first; return n;
}

@interface RGRoundButton : UIControl
@property (nonatomic, strong) UIImageView *sign; @property (nonatomic, strong) UILabel *name; @property (nonatomic, strong) UIView *disc;
@end
@implementation RGRoundButton
- (instancetype)initWithFrame:(CGRect)f {
    if (!(self = [super initWithFrame:f])) return nil;
    _disc = [[UIView alloc] initWithFrame:CGRectMake((f.size.width - kDisc) / 2, 0, kDisc, kDisc)]; _disc.layer.cornerRadius = kDisc / 2; _disc.userInteractionEnabled = NO;
    _disc.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) { return t.userInterfaceStyle == UIUserInterfaceStyleDark ? [UIColor colorWithWhite:1 alpha:.11] : [UIColor colorWithWhite:0 alpha:.10]; }];
    _sign = [[UIImageView alloc] initWithFrame:CGRectMake(14, 14, kDisc - 28, kDisc - 28)]; _sign.tintColor = UIColor.labelColor; [_disc addSubview:_sign]; [self addSubview:_disc];
    _name = [UILabel new]; _name.font = [UIFont systemFontOfSize:MIN([UIFont preferredFontForTextStyle:UIFontTextStyleCaption1].pointSize, 13)]; _name.textColor = UIColor.labelColor; _name.textAlignment = NSTextAlignmentCenter; _name.numberOfLines = 2; [self addSubview:_name];
    self.isAccessibilityElement = YES; self.accessibilityTraits = UIAccessibilityTraitButton;
    return self;
}
- (void)name:(NSString *)t picture:(UIImage *)i {
    if ([_name.text isEqualToString:t] && _sign.image == i) return;
    _name.text = t; self.accessibilityLabel = t; _sign.image = i.isSymbolImage ? i : i.renderingMode == UIImageRenderingModeAlwaysOriginal ? i : [i imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    _sign.contentMode = i.isSymbolImage && MAX(i.size.width, i.size.height) < 34 ? UIViewContentModeCenter : UIViewContentModeScaleAspectFit;
    CGFloat w = self.bounds.size.width - 4; CGSize z = [_name sizeThatFits:CGSizeMake(w, 100)]; _name.frame = CGRectMake(2, kDisc + 6, w, MIN(ceil(z.height), ceil(_name.font.lineHeight * 2)));
}
- (void)setHighlighted:(BOOL)on { [super setHighlighted:on]; [UIView animateWithDuration:on ? .08 : .25 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{ self.disc.alpha = on ? .5 : 1; } completion:nil]; }
@end

@interface RGRounds : UIView
@property (nonatomic, weak) UIViewController *page; @property (nonatomic, weak) UICollectionView *list; @property (nonatomic, strong) NSArray<RGAction *> *three; @property (nonatomic, strong) UIView *line; @property (nonatomic) CGSize seen; @property (nonatomic) BOOL high;
@end
static void Higher(UIView *list, BOOL up);
@implementation RGRounds
- (void)fill {
    for (UIView *v in self.subviews.copy) [v removeFromSuperview];
    CGFloat w = self.bounds.size.width, step = w > 500 ? 88 : 90.35 * w / 393, first = w > 500 ? 51 : 47 * w / 393;   // under the apps, as measured on 17.3.1
    _line = [[UIView alloc] initWithFrame:CGRectMake(16, 0, w - 32, 1 / UIScreen.mainScreen.scale)]; _line.backgroundColor = UIColor.separatorColor; [self addSubview:_line];
    for (int i = 0; i < 4; i++) {
        RGRoundButton *b = [[RGRoundButton alloc] initWithFrame:CGRectMake(rint(first + step * i - step / 2), 12, rint(step), kRoundH - 12)]; b.tag = i; [self addSubview:b];
        BOOL one = i < (int)_three.count; if (one) [b name:_three[i].name picture:_three[i].picture];
        [b addTarget:self action:one ? @selector(start:) : @selector(more:) forControlEvents:UIControlEventTouchUpInside];
    }
    [self show:_high];
}
- (void)show:(BOOL)high {
    _high = high; RGRoundButton *b = (RGRoundButton *)self.subviews.lastObject; if (![b isKindOfClass:RGRoundButton.class] || _three.count > 3) return;
    static UIImage *up, *down; if (!up) { UIImageSymbolConfiguration *c = [UIImageSymbolConfiguration configurationWithPointSize:23 weight:UIImageSymbolWeightRegular]; up = [UIImage systemImageNamed:@"chevron.up" withConfiguration:c]; down = [UIImage systemImageNamed:@"chevron.down" withConfiguration:c]; }
    [b name:high ? @"View Less" : @"View More" picture:high ? up : down];
}
- (void)start:(RGRoundButton *)b {
    Safe(^{
        id source = Get(self.page, @"dataSource"), proxy = Get1(source, @"actionProxyForIdentifier:", self.three[b.tag].ident), boss = Get(self.page, @"presenter"); SEL go = NSSelectorFromString(@"performActionActivityProxy:");
        if (proxy && [boss respondsToSelector:go]) ((void (*)(id, SEL, id))objc_msgSend)(boss, go, proxy);
    });
}
- (void)more:(RGRoundButton *)b { Safe(^{ Higher(self.list, !self.high); }); }
@end

static BOOL TwoHeights(UIView *list) { return SheetOf(list).detents.count > 1; }
static void Higher(UIView *list, BOOL up) {
    UISheetPresentationController *s = SheetOf(list); UICollectionView *l = (UICollectionView *)list;
    CGPoint top = CGPointMake(0, -l.adjustedContentInset.top); UIView *row = objc_getAssociatedObject(list, &kRowKey);
    if (!TwoHeights(list)) { [l setContentOffset:up ? CGPointMake(0, MIN(CGRectGetMaxY(row.frame) - 16 - l.adjustedContentInset.top, MAX(l.contentSize.height + l.adjustedContentInset.bottom - l.bounds.size.height, top.y))) : top animated:YES]; return; }
    NSString *(^name)(id) = ^NSString *(id d) { return [d respondsToSelector:NSSelectorFromString(@"identifier")] ? [d valueForKey:@"identifier"] : nil; };
    NSString *to = up ? name(s.detents.lastObject) ?: UISheetPresentationControllerDetentIdentifierLarge : name(s.detents.firstObject) ?: UISheetPresentationControllerDetentIdentifierMedium;
    [s animateChanges:^{ s.selectedDetentIdentifier = to; if (!up) l.contentOffset = top; }];
}

// iOS 17's low sheet ends in the middle of them. On iOS 27 it is as high as needed to show their names too.
static void MakeRoom(UIView *drop, UICollectionView *list, RGRounds *v) {
    static char kHigh; UISheetPresentationController *s = SheetOf(list);
    SEL custom = NSSelectorFromString(@"customDetentWithIdentifier:resolver:"); if (![UISheetPresentationControllerDetent respondsToSelector:custom]) return;
    {
        if (s.detents.count < 2 || drop.bounds.size.height > drop.superview.bounds.size.height * .88) return;
        CGFloat names = 0; for (RGRoundButton *b in v.subviews) if ([b isKindOfClass:RGRoundButton.class]) names = MAX(names, b.name.bounds.size.height);
        CGFloat safe = drop.window.safeAreaInsets.bottom, end = Within(list, drop).origin.y + list.adjustedContentInset.top + v.frame.origin.y + 12 + kDisc + 6 + names + 24, want = end - safe;
        NSNumber *was = objc_getAssociatedObject(s, &kHigh); if (was && fabs(was.doubleValue - want) < 4) return;
        if (!was && end < drop.bounds.size.height + 4) return;   // there is room
        if (want < 200 || end > drop.superview.bounds.size.height * .85) return;
        objc_setAssociatedObject(s, &kHigh, @(want), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        NSMutableArray *all = s.detents.mutableCopy; NSString *name = Get(all[0], @"identifier") ?: UISheetPresentationControllerDetentIdentifierMedium;
        CGFloat (^height)(id) = ^CGFloat(id c) { return want; };
        id low = ((id (*)(id, SEL, id, id))objc_msgSend)(UISheetPresentationControllerDetent.class, custom, name, height); if (!low) return; all[0] = low;
        if (RGRecording) RGRec([NSString stringWithFormat:@"share sheet: low height %.0f instead of %.0f", end, drop.bounds.size.height]);
        [s animateChanges:^{ s.detents = all; }];
    }
}

static void Rounds(UIView *drop, UICollectionView *list) {
    RGRounds *v = objc_getAssociatedObject(list, &kRowKey); UIViewController *page = nil; static Class c; if (!c) c = NSClassFromString(@"UIActivityContentViewController");
    for (UIResponder *r = list; r && !page; r = r.nextResponder) if ([r isKindOfClass:c]) page = (UIViewController *)r;
    id source = Get(page, @"dataSource"); NSArray *three = sNoRounds ? nil : objc_getAssociatedObject(source, &kThree);
    if (!three) { if (v.superview) [v removeFromSuperview]; return; }
    CGFloat w = list.bounds.size.width; if (w < 200) return;
    BOOL high = TwoHeights(list) ? drop.superview && drop.bounds.size.height > drop.superview.bounds.size.height * .88 : list.contentOffset.y > -list.adjustedContentInset.top + 60;
    if (v && v.superview == list && v.three == three && v.bounds.size.width == w && CGSizeEqualToSize(v.seen, list.contentSize)) { if (v.high != high) [v show:high]; return; }
    id first = objc_getAssociatedObject(source, &kFirst); UICollectionViewDiffableDataSource *d = Get(page, @"diffableDataSource"); NSInteger at = first ? [d.snapshot indexOfSectionIdentifier:first] : NSNotFound;
    if (at == NSNotFound || at >= list.numberOfSections || [list numberOfItemsInSection:at] < 1) return;   // not applied yet
    UICollectionViewLayoutAttributes *card = [list.collectionViewLayout layoutAttributesForItemAtIndexPath:[NSIndexPath indexPathForItem:0 inSection:at]]; if (!card || card.frame.origin.y < kRoundH) return;
    [UIView performWithoutAnimation:^{
        RGRounds *k = v; if (!k) { k = [RGRounds new]; objc_setAssociatedObject(list, &kRowKey, k, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        CGRect f = CGRectMake(0, rint(card.frame.origin.y - kRoundH - 6), w, kRoundH); BOOL anew = k.three != three || k.bounds.size.width != w;
        k.page = page; k.list = list; k.three = three; k.seen = list.contentSize; k.high = high; k.frame = f; if (anew) [k fill]; else [k show:high];
        if (k.superview != list) [list addSubview:k];
    }];
    MakeRoom(drop, list, objc_getAssociatedObject(list, &kRowKey));
}

%group RoundButtons
%hook SHSheetContentDataSource
- (id)diffableSnapshot { id s = %orig; @try { return WithoutThree(self, s); } @catch (NSException *e) { sNoRounds = YES; return s; } }
%end
%hook UIActivityContentViewController
// iOS may want to refresh a row that isn't in its list any more. Then it gets its whole list back, for as long as this helper runs.
- (void)dataSourceManager:(id)m didPublishDataSourceWithChangeDetails:(id)d { @try { %orig; } @catch (NSException *e) { if (sNoRounds) @throw; sNoRounds = YES; %orig; } }
- (void)reloadActivity:(id)a { @try { %orig; } @catch (NSException *e) { if (sNoRounds) @throw; } }
%end
%hook SHSheetContentLayoutProvider
- (id)_layoutForActionsSectionWithContext:(id)context {
    id s = %orig;
    @try {
        if (On() && !sNoRounds && sFirstCard && [Get(context, @"sectionIdentifier") isEqual:sFirstCard] && [s isKindOfClass:NSCollectionLayoutSection.class]) { NSDirectionalEdgeInsets i = ((NSCollectionLayoutSection *)s).contentInsets; i.top += kRoundH; ((NSCollectionLayoutSection *)s).contentInsets = i; }
    } @catch (NSException *e) {}
    return s;
}
%end
%end
static void StartRounds(void) {
    if (![UISheetPresentationControllerDetent respondsToSelector:NSSelectorFromString(@"customDetentWithIdentifier:resolver:")]) return;   // iOS 15: no room for them
    Class s = NSClassFromString(@"SHSheetContentDataSource"), c = NSClassFromString(@"UIActivityContentViewController"), l = NSClassFromString(@"SHSheetContentLayoutProvider");
    if (!Owns(s, @"diffableSnapshot") || !Owns(s, @"actionProxyForIdentifier:") || !Owns(c, @"dataSourceManager:didPublishDataSourceWithChangeDetails:") || !Owns(c, @"reloadActivity:") || !Owns(l, @"_layoutForActionsSectionWithContext:")
        || !class_getInstanceMethod(NSClassFromString(@"SHSheetPresenter"), NSSelectorFromString(@"performActionActivityProxy:"))) return;
    %init(RoundButtons);
}

static void SharePage(UIView *drop) {
    NSHashTable *found = objc_getAssociatedObject(drop, &kListKey);
    UICollectionView *list = found.anyObject;
    if (![list isDescendantOfView:drop]) {
        list = (UICollectionView *)FindKind(ViewOf(drop, @"contentView"), NSClassFromString(@"_UIActivityContentCollectionView") ?: UICollectionView.class, 9);
        if (!list) return;
        found = [NSHashTable weakObjectsHashTable]; [found addObject:list];
        objc_setAssociatedObject(drop, &kListKey, found, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    BOOL side = drop.window.bounds.size.width > drop.window.bounds.size.height;   // the phone is turned: one height only
    if (!side) OpensAtOnce(drop, list);
    Rounds(drop, list);
    static Class line, foot, plain; if (!line) { line = NSClassFromString(@"_UICollectionViewListSeparatorView"); foot = NSClassFromString(@"_UIActivityContentFooterView"); plain = UICollectionReusableView.class; }
    BOOL ltr = list.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionLeftToRight;
    for (UIView *k in list.subviews) {
        if (k.hidden || [k isKindOfClass:RGRounds.class]) continue;
        if (line && [k isKindOfClass:line]) {   // no lines between the rows; in light mode there are some, from the name to the end of the card's round part
            BOOL dark = k.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark; UIColor *c = dark || !ltr ? UIColor.clearColor : [UIColor colorWithWhite:0 alpha:.10];
            if (![k.backgroundColor isEqual:c]) k.backgroundColor = c;
            if (dark || !ltr) continue;
            CGRect f = CGRectMake(MAX(74 - k.frame.origin.x, 0), 0, 0, MAX(k.bounds.size.height, 1)); f.size.width = MAX(list.bounds.size.width - 32 - k.frame.origin.x - f.origin.x, 0);
            if (![k.layer.mask.name isEqualToString:@"RGInset"]) { CALayer *m = [CALayer layer]; m.name = @"RGInset"; m.backgroundColor = UIColor.blackColor.CGColor; k.layer.mask = m; }
            if (!CGRectEqualToRect(k.layer.mask.frame, f)) { [CATransaction begin]; [CATransaction setDisableActions:YES]; k.layer.mask.frame = f; [CATransaction commit]; }
        }
        else if (k.class == plain && k.bounds.size.height < 1 && k.bounds.size.width > list.bounds.size.width - 2) {   // the one between people and apps keeps off the edge
            CGRect f = CGRectMake(16, 0, k.bounds.size.width - 32, k.bounds.size.height);
            if (![k.layer.mask.name isEqualToString:@"RGInset"]) { CALayer *m = [CALayer layer]; m.name = @"RGInset"; m.backgroundColor = UIColor.blackColor.CGColor; k.layer.mask = m; }
            if (!CGRectEqualToRect(k.layer.mask.frame, f)) { [CATransaction begin]; [CATransaction setDisableActions:YES]; k.layer.mask.frame = f; [CATransaction commit]; }
        } else if (foot && [k isKindOfClass:foot] && ltr) {
            UIButton *b = (UIButton *)ViewOf(k, @"editButton");
            if (![b isKindOfClass:UIButton.class] || b.bounds.size.width < 100) continue;
            if (b.contentHorizontalAlignment != UIControlContentHorizontalAlignmentCenter) b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
            if (![b.tintColor isEqual:UIColor.labelColor]) b.tintColor = UIColor.labelColor;
            if (b.configuration) {
                UIButtonConfiguration *c = b.configuration; NSString *t = c.title;
                if (t && ![NoDots(t) isEqualToString:t]) { c.title = NoDots(t); b.configuration = c; }
            } else {
                NSString *t = [b titleForState:UIControlStateNormal];
                if (t && ![NoDots(t) isEqualToString:t]) [b setTitle:NoDots(t) forState:UIControlStateNormal];
                if (![[b titleColorForState:UIControlStateNormal] isEqual:UIColor.labelColor]) [b setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
            }
            CGFloat w = b.titleLabel.bounds.size.width + 34, h = 42;
            if (w > 60 && w < k.bounds.size.width) Pill(b, k, CGRectMake(rint(b.center.x - w / 2), rint(b.center.y - h / 2), w, h));
        } else Row(k);
    }
    static CFTimeInterval last;
    if (Dragging() && CACurrentMediaTime() - last < .1) return;
    last = CACurrentMediaTime();
    // The top: Options, and the picture of what is shared.
    UINavigationBar *bar = BarIn(drop, 8);
    UIView *head = FindKind(bar, NSClassFromString(@"LPCaptionBarView"), 8), *options = FindKind(head, NSClassFromString(@"LPCaptionBarButtonView"), 6);
    UIButton *b = (UIButton *)FindKind(options, UIButton.class, 2);
    CGSize z = b.bounds.size;
    if (b && !b.hidden && z.width > 50 && z.height > 24 && z.height < 60) {
        for (UIView *k in b.subviews) if (![k isKindOfClass:UILabel.class] && (![k isKindOfClass:UIImageView.class] || Same(k.bounds.size, z)) && !FindKind(k, UILabel.class, 3)) OutOfSight(k);   // the box iOS draws
        if (b.layer.borderWidth > 0) b.layer.borderWidth = 0;
        if (b.backgroundColor && CGColorGetAlpha(b.backgroundColor.CGColor) > 0) b.backgroundColor = nil;
        Pill(b, b.superview, b.frame);
    }
    if (side) {   // the line under the top keeps off the edge as well
        UIView *k = FindKind(bar, NSClassFromString(@"_UIBarBackgroundShadowView"), 4); CGRect f = CGRectMake(20, 0, MAX(k.bounds.size.width - 40, 0), MAX(k.bounds.size.height, 1));
        if (k && ![k.layer.mask.name isEqualToString:@"RGInset"]) { CALayer *m = [CALayer layer]; m.name = @"RGInset"; m.backgroundColor = UIColor.blackColor.CGColor; k.layer.mask = m; }
        if (k && !CGRectEqualToRect(k.layer.mask.frame, f)) { [CATransaction begin]; [CATransaction setDisableActions:YES]; k.layer.mask.frame = f; [CATransaction commit]; }
    }
    UIView *pic = FindKind(head, NSClassFromString(@"LPImageView"), 6);
    CGSize q = pic.bounds.size;
    if (pic && q.width > 44 && q.width < 90 && fabs(q.width - q.height) < 2) {
        CGFloat r = rint(q.width * .215);
        for (UIView *v in @[ pic, pic.subviews.firstObject ?: pic ]) if (Same(v.bounds.size, q) && fabs(v.layer.cornerRadius - r) > .5) { v.layer.cornerRadius = r; v.layer.cornerCurve = kCACornerCurveContinuous; v.layer.masksToBounds = YES; }
    }
}

static void HelperPage(UIView *drop) {
    if (Shares(drop) && On()) {
        SharePage(drop);
        CloseButton(drop, drop.window.bounds.size.width > drop.window.bounds.size.height ? 8 : 4);   // Photos draws the sheet itself: until 0.3.23 it kept iOS's small grey cross
        return;
    }
    static int kind;   // 1: neither, 2: Look Up, 3: Translate
    if (!kind) { NSString *me = NSBundle.mainBundle.bundleIdentifier.lowercaseString; kind = [me hasSuffix:@"ddactionsservice"] ? 2 : [me hasSuffix:@"translationuiservice"] ? 3 : 1; }
    if (kind == 1 || !AnySheet()) return;
    CloseButton(drop, 0);
    if (kind == 3) [UIView performWithoutAnimation:^{ [CATransaction begin]; [CATransaction setDisableActions:YES]; Boxes(ViewOf(drop, @"contentView"), drop.bounds.size.width, 11); [CATransaction commit]; }];
}

// ------------------------------------------------------------------- start ---

static void StartSheet(void) {
    Class d = NSClassFromString(@"UIDropShadowView");
    if (!Owns(d, @"layoutSubviews") || !class_getInstanceMethod(d, NSSelectorFromString(@"contentView"))) return;
    %init(Sheet);
    if (NSClassFromString(@"UIDimmingView")) %init(Dim);
    CFRunLoopObserverRef o = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting, true, 1000008, ^(CFRunLoopObserverRef ob, CFRunLoopActivity a) {
        if (sNewPage) Safe(^{ CatchPage(); });
        if (!gSheets.count) return;
        for (UIView *d in gSheets.allObjects) if (d.window) Safe(^{ HelperPage(d); if (!Shares(d)) GlassRows(d); });
        for (UIView *d in gSheets.allObjects) if (d.window && ((UIView *)objc_getAssociatedObject(d, &kEdgeKey)).superview == d) Safe(^{
            static CFTimeInterval last;
            if (Dragging() && CACurrentMediaTime() - last < .1) return;
            last = CACurrentMediaTime();
            if (Hosted(d)) [(UIView *)objc_getAssociatedObject(d, &kEdgeKey) removeFromSuperview];   // another app has just come in
            else NoOtherEdge(d.layer, d.layer, 8);
        });
    });
    CFRunLoopAddObserver(CFRunLoopGetMain(), o, kCFRunLoopCommonModes);
    CFRelease(o);
    if (Owns(d, @"updateCornerClippingViews")) %init(SheetCorners);
}

// ------------------------------------------------- Done → X button ---

// iOS 27 replaced the blue "Done" text in the AirDrop sheet with an X close button.
// The AirDrop UI runs in com.apple.Sharing.AirDrop: a separate process where Reglass loads too.
// When the share toggle is on, every _UIModernBarButton whose label says "Done" (style .done)
// inside a UINavigationBar gets its label hidden and an SF Symbol xmark placed over it.
static char kDoneXKey;

static UILabel *DoneLabel(UIView *v, int depth) {
    for (UIView *sub in v.subviews) {
        if ([sub isKindOfClass:[UILabel class]]) return (UILabel *)sub;
        if (depth > 0) { UILabel *f = DoneLabel(sub, depth - 1); if (f) return f; }
    }
    return nil;
}

static void DoneToX(UIView *button) {
    if (!On()) return;
    @try {
        UILabel *label = DoneLabel(button, 3);
        if (!label) return;
        NSString *text = label.text;
        // Match "Done" and common localisations
        if (![text isEqualToString:@"Done"] && ![text isEqualToString:@"OK"] &&
            ![text isEqualToString:@"Terminé"] && ![text isEqualToString:@"Fertig"] &&
            ![text isEqualToString:@"Fine"] && ![text isEqualToString:@"Hecho"] &&
            ![text isEqualToString:@"完了"] && ![text isEqualToString:@"完成"]) return;
        // Must be inside a UINavigationBar
        BOOL inBar = NO;
        for (UIView *v = button.superview; v && !inBar; v = v.superview)
            if ([v isKindOfClass:[UINavigationBar class]]) inBar = YES;
        if (!inBar) return;
        // Hide the label
        label.hidden = YES;
        // Add or update our X image
        UIImageView *x = objc_getAssociatedObject(button, &kDoneXKey);
        if (!x) {
            UIImageSymbolConfiguration *c = [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightMedium];
            UIImage *img = [UIImage systemImageNamed:@"xmark" withConfiguration:c];
            x = [[UIImageView alloc] initWithImage:img];
            x.tintColor = [UIColor whiteColor];
            x.contentMode = UIViewContentModeCenter;
            [button addSubview:x];
            objc_setAssociatedObject(button, &kDoneXKey, x, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        x.frame = button.bounds;
    } @catch (NSException *e) {}
}

%group DoneX
%hook _UIModernBarButton
- (void)layoutSubviews {
    %orig;
    DoneToX((UIView *)self);
}
%end
%end

// In share helper processes the AirDrop picker's Done button may be a _UIButtonBarButton
// instead of _UIModernBarButton. This separate group is init'd only in share helpers so
// that regular apps' Done buttons are not affected.
%group DoneXHelper
%hook _UIButtonBarButton
- (void)layoutSubviews {
    %orig;
    DoneToX((UIView *)self);
}
%end
%end

static void StartDoneX(void) {
    static BOOL done;
    if (done) return;
    done = YES;
    if (NSClassFromString(@"_UIModernBarButton")) %init(DoneX);
    if (RGIsShareHelper() && NSClassFromString(@"_UIButtonBarButton")) %init(DoneXHelper);
}

// Called while the app is loading: nothing here may ask UIKit anything.
void RGStartShare(void) {
    StartSheet();
    StartInside();
    StartOpening();
    StartDoneX();
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *n) { StartOpening(); }];
}

void RGStartSheets(void) { StartSheet(); }

// The helper apps of iOS that draw the share sheet, Look Up and Translate. Nothing else of Reglass runs in them.
BOOL RGIsShareHelper(void) {
    NSString *me = NSBundle.mainBundle.bundleIdentifier.lowercaseString;
    return [@[ @"com.apple.sharinguiservice", @"com.apple.datadetectors.ddactionsservice", @"com.apple.translationuiservices.translationuiservice" ] containsObject:me ?: @""];
}

BOOL RGIsFaceID(void) { return [NSBundle.mainBundle.bundleIdentifier.lowercaseString isEqualToString:@"com.apple.coreauthui"]; }
BOOL RGIsScreenshots(void) { return [NSBundle.mainBundle.bundleIdentifier.lowercaseString isEqualToString:@"com.apple.screenshotservicesservice"]; }

void RGStartShareHelper(void) {
    StartSheet();
    StartSections();
    StartInside();
    StartDoneX();
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *n) { StartInside(); }];
    // iOS keeps its helpers in memory over a respring, with the old Reglass in them. SpringBoard posts this when it
    // starts and when a switch changes: a helper that shows nothing then ends, and iOS starts it anew when needed.
    int fresh;
    notify_register_dispatch(kRGUpdated, &fresh, dispatch_get_main_queue(), ^(int t) {
        for (UIView *d in gSheets.allObjects) if (d.window) return;
        exit(0);
    });
    RGReport(^{
        NSMutableString *s = [NSMutableString stringWithFormat:@"Reglass %s helper, in %@, sheets %d\n", RG_VERSION, NSBundle.mainBundle.bundleIdentifier, (int)gSheets.count];
        for (UIScene *c in UIApplication.sharedApplication.connectedScenes) if ([c isKindOfClass:UIWindowScene.class])
            for (UIWindow *w in ((UIWindowScene *)c).windows) if (!w.hidden) [s appendString:RGDescribeView(w)];
        // The windows of Look Up aren't among those: the page itself, too.
        for (UIView *d in gSheets.allObjects) if (d.window) [s appendFormat:@"\n%@%@%@", [NSString stringWithFormat:@"%@ ", NSStringFromClass(d.window.class)], RGSheetNote(d), RGDescribeView(d)];
        if (gSheets.count == 0) for (UIWindow *w in [UIApplication.sharedApplication valueForKey:@"windows"]) if (!w.hidden) [s appendFormat:@"\nno page of ours\n%@", RGDescribeView(w)];
        return (NSString *)s;
    });
}

void RGRefreshSheets(UIView *v) {
    static Class c; if (!c) c = NSClassFromString(@"UIDropShadowView");
    if (c && [v isKindOfClass:c]) [v setNeedsLayout];
}

// For the diagnostics: a page that slides up, and why its corners are as they are.
NSString *RGSheetNote(UIView *d) {
    UIView *content = ViewOf(d, @"contentView"), *cut = content.superview == d ? content : content.superview;
    CGSize all = d.superview.bounds.size, z = d.bounds.size;
    NSMutableString *s = [NSMutableString stringWithFormat:@"sheet {%.1f %.1f %.1f %.1f} in {%.0f %.0f} radius %.1f, ours %d, other app %d, share %@, content %@ in %@ radius %.1f clips %d corners %lu\n",
        d.center.x - z.width / 2, d.center.y - z.height / 2, z.width, z.height, all.width, all.height, d.layer.cornerRadius, [gSheets containsObject:d], Hosts(d, 12), objc_getAssociatedObject(d, &kShareKey),
        NSStringFromClass(content.class), NSStringFromClass(content.superview.class), cut.layer.cornerRadius, cut.layer.masksToBounds, (unsigned long)cut.layer.maskedCorners];
    for (UIResponder *r = content; r; r = r.nextResponder) if ([r isKindOfClass:UIViewController.class]) [s appendFormat:@"page %@\n", NSStringFromClass(r.class)];
    for (UIView *u = d.superview; u; u = u.superview) [s appendFormat:@" < %@ radius %.1f", NSStringFromClass(u.class), u.layer.cornerRadius];
    if (Shares(d)) {
        UINavigationBar *bar = BarIn(d, 8);
        UIView *head = FindKind(bar, NSClassFromString(@"LPCaptionBarView"), 8), *pic = FindKind(head, NSClassFromString(@"LPImageView"), 6);
        [s appendFormat:@"\nround buttons off %d first card %@", sNoRounds, sFirstCard];
        [s appendFormat:@"\nshare: caught %d opened %d sheet %@ floats %.2f safe %.0f scale %.3f header %d options %d picture {%.0f %.0f}\n%@", sCaught, sOpened, NSStringFromClass(SheetOf(((NSHashTable *)objc_getAssociatedObject(d, &kListKey)).anyObject).class), Floats(d, all), d.window.safeAreaInsets.top, d.layer.sublayerTransform.m11, head != nil,
            FindKind(head, NSClassFromString(@"LPCaptionBarButtonView"), 6) != nil, pic.bounds.size.width, pic.bounds.size.height, bar ? RGDescribeView(bar) : @"no bar"];   // first: the lists after it are long
    }
    [s appendString:@"\n"];
    return s;
}

// Which helper draws the page that is open, if one does.
NSString *RGHelperOf(UIViewController *c, int depth) {
    @try {
        if ([c respondsToSelector:NSSelectorFromString(@"serviceBundleIdentifier")]) { id n = [c valueForKey:@"serviceBundleIdentifier"]; if ([n isKindOfClass:NSString.class]) return n; }
    } @catch (NSException *e) {}
    if (depth > 0) for (UIViewController *k in c.childViewControllers) { NSString *n = RGHelperOf(k, depth - 1); if (n) return n; }
    return nil;
}
