// iOS 27's large icons without names: apps and folders on the pages and in the Dock grow from 60 to 72 points, the
// names go. Measured on iOS 27.0.1. iOS has a scale of its own for icons and a question of its own about the name;
// both are answered here, so opening, moving and shaking stay iOS's work and no respring is needed.
#import "RGShared.h"
#import <objc/runtime.h>
#import <objc/message.h>

#define kGrow 1.2

static BOOL sLarge, sPlain, sFading;   // sPlain: for one moment as if they were small, to measure. sFading: the names are on their way out
static NSHashTable *sViews;
static NSCountedSet *sPlaces;
static NSString *sHooks = @"", *sFailed = @"-";
static int sFixed; static CGRect sGot;
#define TRY(...) @try { __VA_ARGS__; } @catch (NSException *e) { sFailed = [NSString stringWithFormat:@"%@ %@", e.name, e.reason]; }

static SEL sScale, sRescale, sShow, sLabel;
static id Ask(id o, NSString *name) { SEL s = NSSelectorFromString(name); return [o respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(o, s) : nil; }

// The pages, the Dock and open folders; not the App Library or the page of widgets.
static BOOL Here(UIView *v) {
    NSString *l = Ask(v, @"location");
    if (![l isKindOfClass:NSString.class]) return NO;
    if ([l containsString:@"Library"] || [l containsString:@"Floating"] || [l containsString:@"Today"]) return NO;
    return [l containsString:@"Root"] || [l containsString:@"Dock"] || [l containsString:@"Folder"];
}

// iOS uses the same views for apps and widgets in turn. What a view is now is known from its icon at once; the picture in
// it can still be the one from before (0.3.4: a widget grew by a fifth like an app, and went back a third of a second later).
static BOOL Widget(UIView *v) {
    id icon = Ask(v, @"icon"); SEL s = NSSelectorFromString(@"isWidgetIcon");
    return [icon respondsToSelector:s] && ((BOOL (*)(id, SEL))objc_msgSend)(icon, s);
}

// What stands for the icon: its picture, or the widget.
static UIView *Inner(UIView *v) {
    UIViewController *c = Ask(v, @"customIconImageViewController");
    UIView *i = c ? ([c isKindOfClass:UIViewController.class] ? c.viewIfLoaded : nil) : Ask(v, @"_iconImageView");
    if (![i isKindOfClass:UIView.class] || i.bounds.size.width <= 20) return nil;
    return Widget(v) == (i.bounds.size.width > 100) ? i : nil;   // not the right one yet
}
// A widget only grows as far as the icons beside it stick out: 4 points on each side.
static CGFloat Growth(UIView *v) {
    CGSize z = Inner(v).bounds.size; CGFloat w = MAX(z.width, z.height);
    return w > 100 ? 1 + 8 / w : Widget(v) ? 1.05 : kGrow;
}
static __weak UIView *sFlat;   // the widget that turns round to its settings, see HookFlip()
static BOOL Grows(UIView *v) { return sLarge && !sPlain && v != sFlat && Here(v); }

static char kState, kName, kPlain, kHome, kOff, kNow, kTries, kShift;   // kPlain, kHome: how wide it was and where; kOff: how far iOS thinks the picture is from there; kNow: how it was left; kShift: how far it was put from its old place

static void Name(UIView *v, BOOL away) {
    for (NSString *n in @[ @"labelView", @"labelAccessoryView" ]) {
        UIView *l = Ask(v, n);
        if (![l isKindOfClass:UIView.class]) continue;
        BOOL ours = objc_getAssociatedObject(l, &kName) != nil;
        if (away && !l.hidden) { l.hidden = YES; objc_setAssociatedObject(l, &kName, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        else if (!away && ours) { l.hidden = NO; objc_setAssociatedObject(l, &kName, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    }
}
static void NameNow(UIView *v) {
    BOOL away = sLarge && Here(v);
    if (!away) Name(v, NO);
    if ([v respondsToSelector:sLabel]) ((void (*)(id, SEL))objc_msgSend)(v, sLabel);
    if (away) Name(v, YES);
}

static CGRect Picture(UIView *v) {   // where the icon itself is, in its view
    UIView *i = Inner(v);
    return i && [i isDescendantOfView:v] ? [i convertRect:i.bounds toView:v] : CGRectNull;
}
static CGPoint Middle(CGRect r) { return CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r)); }

static void Turn(CALayer *l, CATransform3D old, BOOL moving) {   // from there to where it is now
    if (!moving || CATransform3DEqualToTransform(old, l.sublayerTransform)) return;
    CASpringAnimation *a = [CASpringAnimation animationWithKeyPath:@"sublayerTransform"];
    a.damping = 24; a.stiffness = 260; a.duration = a.settlingDuration;
    a.fromValue = [NSValue valueWithCATransform3D:old]; a.toValue = [NSValue valueWithCATransform3D:l.sublayerTransform];
    [l addAnimation:a forKey:@"reglass.size"];
}

// The red badge keeps its size, on the corner of the larger icon.
static UIView *BadgeIn(UIView *v, int depth) {
    static Class c; if (!c) c = NSClassFromString(@"SBIconBadgeView");
    for (UIView *s in v.subviews) { if (c && [s isKindOfClass:c]) return s; UIView *b = depth > 0 ? BadgeIn(s, depth - 1) : nil; if (b) return b; }
    return nil;
}
static void Badge(UIView *b, UIView *v, BOOL moving) {
    if (!b) return;
    BOOL small = [objc_getAssociatedObject(v, &kState) boolValue];
    CGFloat s = small ? 1 / Growth(v) : 1;
    CATransform3D old = b.layer.sublayerTransform, now = CATransform3DMakeScale(s, s, 1);
    if (CATransform3DEqualToTransform(old, now)) return;
    [CATransaction begin]; [CATransaction setDisableActions:YES]; b.layer.sublayerTransform = now; [CATransaction commit];
    Turn(b.layer, old, moving);
}
void RGIconSizeBadge(UIView *b) {
    if (!sViews) return;
    static Class c; if (!c) c = NSClassFromString(@"SBIconView");
    for (UIView *s = b.superview; s; s = s.superview) if (c && [s isKindOfClass:c]) { Badge(b, s, NO); return; }
}

static CGPoint Told(UIView *v) {   // iOS's own answer, {0, 0}: none
    SEL s = NSSelectorFromString(@"iconImageCenter"); Method m = class_getInstanceMethod(v.class, s);
    char *t = m ? method_copyReturnType(m) : NULL; BOOL point = t && !strncmp(t, "{CGPoint=", 9); free(t);
    return point ? ((CGPoint (*)(id, SEL))objc_msgSend)(v, s) : CGPointZero;
}
static BOOL Grown(id v) { return [v isKindOfClass:UIView.class] && [objc_getAssociatedObject(v, &kState) boolValue]; }
static BOOL sFitting;
static void Look(void);
static CGPoint Offset(UIView *v);
static int sFollows;   // icons whose told place went along with the picture
static void Fit(UIView *v, BOOL moving) {
    BOOL on = Grows(v); NSNumber *was = objc_getAssociatedObject(v, &kState);
    if (was ? was.boolValue == on : !on) return;
    void (^again)(void) = ^{ BOOL f = sFitting; sFitting = YES; @try { ((void (*)(id, SEL))objc_msgSend)(v, sRescale); [v layoutIfNeeded]; } @finally { sFitting = f; } };
    if (CGRectIsNull(Picture(v))) { Look(); return; }   // not ready yet
    static BOOL counted; if (!counted) { counted = YES; RGGuardHomePart(); }
    objc_setAssociatedObject(v, &kState, @(on), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CATransform3D old = v.layer.sublayerTransform;
    v.layer.sublayerTransform = CATransform3DIdentity;
    CGRect before = CGRectNull;
    if (on) { sPlain = YES; @try { again(); before = Picture(v); } @finally { sPlain = NO; } }   // iOS may have asked already
    again();
    if (on && !CGRectIsNull(before)) {   // is it as large as it should be, and still in its place? What is missing is added here
        CGPoint home = Middle(before), mid = Middle(v.bounds); CGFloat want = before.size.width * Growth(v);
        CGRect now = Picture(v); sGot = now;
        objc_setAssociatedObject(v, &kPlain, @(before.size.width), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(v, &kHome, [NSValue valueWithCGPoint:home], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!CGRectIsNull(now)) objc_setAssociatedObject(v, &kOff, [NSValue valueWithCGPoint:CGPointMake(Middle(now).x - home.x, Middle(now).y - home.y)], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(v, &kShift, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!CGRectIsNull(now) && now.size.width > 20) {
            // The picture goes where iOS takes it to be, 1.4 points above the old place on the pages: an app that lands and a
            // folder that closes end there, whichever way iOS moves them (up to 0.2.96 each was corrected by itself, and apps
            // still dropped at the end).
            CGFloat s = want / now.size.width; CGPoint a = Middle(now);
            CGPoint off = Offset(v), first = home, says = Told(v);
            home.x += off.x; home.y += off.y;
            if (fabs(s - 1) > .01 || hypot(a.x - home.x, a.y - home.y) > .5) {
                sFixed++;
                v.layer.sublayerTransform = CATransform3DConcat(CATransform3DMakeScale(s, s, 1), CATransform3DMakeTranslation(home.x - mid.x - s * (a.x - mid.x), home.y - mid.y - s * (a.y - mid.y), 0));
            }
            CGPoint then = Told(v);
            if (hypot(then.x - says.x, then.y - says.y) > .2) {   // it is told from the picture itself: then it can't be caught up with
                sFollows++; home = first;
                v.layer.sublayerTransform = CATransform3DConcat(CATransform3DMakeScale(s, s, 1), CATransform3DMakeTranslation(home.x - mid.x - s * (a.x - mid.x), home.y - mid.y - s * (a.y - mid.y), 0));
            } else objc_setAssociatedObject(v, &kShift, [NSValue valueWithCGPoint:off], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    CGRect left = Picture(v);
    objc_setAssociatedObject(v, &kNow, on && !CGRectIsNull(left) ? [NSValue valueWithCGRect:left] : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    Turn(v.layer, old, moving);
    Badge(BadgeIn(v, 3), v, moving);
    Look();
}

// Some icons stayed small, or became it again, until the page was turned (0.2.80): iOS sets the scale back without a
// word, or the icon was not laid out yet when it was measured. So a moment later all of them are looked at once more.
static int sAgain; static NSString *sWhy = @"-";
static CFTimeInterval sZoomAt; static __weak UIView *sZoomed;   // a folder opens or closes: hands off
static NSString *Wrong(UIView *v) {
    CGRect now = Picture(v);
    if (CGRectIsNull(now)) return nil;
    if (![objc_getAssociatedObject(v, &kState) boolValue]) return @"small";
    NSValue *left = objc_getAssociatedObject(v, &kNow);
    if (!left) return @"unknown";
    CGRect l = left.CGRectValue;
    if (fabs(l.size.width - now.size.width) > 1 || hypot(CGRectGetMidX(l) - CGRectGetMidX(now), CGRectGetMidY(l) - CGRectGetMidY(now)) > 1) return @"changed";
    return nil;
}
// How far from its place iOS takes the picture to be. The views themselves can be right and only what iOS tells the
// animations wrong (0.2.84: folders ended 6 points too low); then it is what iOS says, or what growing round the
// middle of the whole icon with its name would give.
static CGPoint sSays; static int sFrom;
static CGPoint Offset(UIView *v) {
    if (objc_getAssociatedObject(v, &kShift)) return CGPointZero;   // it is there already
    CGPoint off = [objc_getAssociatedObject(v, &kOff) CGPointValue], home = [objc_getAssociatedObject(v, &kHome) CGPointValue];
    sFrom = 1;
    if (hypot(off.x, off.y) > .3) return off;
    CGPoint c = Told(v);
    if (c.x > 0 && c.y > 0) {
        sSays = c;
        CGPoint d = CGPointMake(c.x - home.x, c.y - home.y);
        sFrom = 2;
        if (hypot(d.x, d.y) > .3 && hypot(d.x, d.y) < 4) return d;
    }
    CGFloat y = (Growth(v) - 1) * (home.y - CGRectGetMidY(v.bounds));
    sFrom = 3;
    return fabs(y) > .3 && fabs(y) < 4 ? CGPointMake(0, y) : off;
}
static NSString *Place(UIView *v) { return [NSString stringWithFormat:@"%@ %.0f", Ask(v, @"location"), Inner(v).bounds.size.width]; }
static void LookNow(void) {
    if (!sLarge || sFading) return;
    if (CACurrentMediaTime() - sZoomAt < 3) { Look(); return; }
    NSMutableDictionary<NSString *, NSCountedSet *> *sizes = [NSMutableDictionary new];   // icons in the same place were all as large
    NSMutableArray<UIView *> *all = [NSMutableArray new];
    for (UIView *v in sViews.allObjects) if (v.window && Here(v) && v != sZoomed && v != sFlat) {
        [all addObject:v];
        NSNumber *p = objc_getAssociatedObject(v, &kPlain); if (!p) continue;
        NSString *k = Place(v); if (!sizes[k]) sizes[k] = [NSCountedSet new];
        [sizes[k] addObject:@(round(p.doubleValue))];
    }
    for (UIView *v in all) TRY({
        NSString *why = Wrong(v);
        if (!why) {
            NSCountedSet *z = sizes[Place(v)]; NSNumber *mine = @(round([objc_getAssociatedObject(v, &kPlain) doubleValue]));
            for (NSNumber *o in z) if (fabs(o.doubleValue - mine.doubleValue) > 1.5 && [z countForObject:o] > [z countForObject:mine]) why = @"measured";
        }
        if (!why) { objc_setAssociatedObject(v, &kTries, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); continue; }
        int tries = [objc_getAssociatedObject(v, &kTries) intValue];
        if (tries >= 4) continue;
        objc_setAssociatedObject(v, &kTries, @(tries + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (RGRecording) RGRec([NSString stringWithFormat:@"icon late: %@", why]);
        sAgain++; sWhy = [NSString stringWithFormat:@"%@ %@", why, NSStringFromCGRect(Picture(v))];
        objc_setAssociatedObject(v, &kState, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [UIView performWithoutAnimation:^{ Fit(v, NO); }];
        Name(v, YES);
    });
}
static void Look(void) {
    static BOOL waiting;
    if (waiting || !sLarge) return;
    waiting = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ waiting = NO; TRY(LookNow()); });
}

// iOS uses the views of icons again for another page and puts them back to small, while they counted as large here: they
// came in small and grew a third of a second later (0.2.98). So this is seen before they are drawn.
static int sQuick;
static void Shrunk(UIView *v) {
    if (!sLarge || sFitting || !Grown(v) || !Here(v) || v == sZoomed || CACurrentMediaTime() - sZoomAt < 3) return;
    CGRect now = Picture(v); CGFloat plain = [objc_getAssociatedObject(v, &kPlain) doubleValue];
    if (CGRectIsNull(now) || plain < 20) return;
    CGFloat want = plain * Growth(v);
    if (now.size.width > want - 2 && now.size.width < want * 1.06) return;   // shaking makes them a little wider
    static char kQuick; NSArray *q = objc_getAssociatedObject(v, &kQuick);   // when, how often
    CFTimeInterval t = CACurrentMediaTime(); BOOL same = q && t - [q[0] doubleValue] < 1; int n = same ? [q[1] intValue] : 0;
    if (n >= 4) return;   // iOS insists: the look a moment later has to do
    objc_setAssociatedObject(v, &kQuick, @[ same ? q[0] : @(t), @(n + 1) ], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(v, &kState, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); sQuick++;
    if (RGRecording) RGRec([NSString stringWithFormat:@"icon was %.0f instead of %.0f, put right", now.size.width, plain * Growth(v)]);
    Fit(v, NO);
}
static int sReused;
static void Forget(UIView *v) {   // about to be another icon
    if (sFlat == v) sFlat = nil;
    if (!objc_getAssociatedObject(v, &kState)) return;
    sReused++; if (RGRecording) RGRec(@"icon reused");
    for (int i = 0; i < 6; i++) objc_setAssociatedObject(v, (char *[]){ &kState, &kNow, &kShift, &kOff, &kHome, &kTries }[i], nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [v.layer removeAnimationForKey:@"reglass.size"];
    [CATransaction begin]; [CATransaction setDisableActions:YES]; v.layer.sublayerTransform = CATransform3DIdentity; [CATransaction commit];
}

static void Seen(UIView *v) {
    if (!v.window) return;
    [sViews addObject:v];
    if (!sLarge && !objc_getAssociatedObject(v, &kState)) return;
    static char inside;   // rescaling lays the view out again
    if (objc_getAssociatedObject(v, &inside)) return;
    objc_setAssociatedObject(v, &inside, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    TRY([UIView performWithoutAnimation:^{ Fit(v, NO); Shrunk(v); }]);
    if (!sFading) TRY(Name(v, sLarge && Here(v)));
    if (sLarge && !sFitting && v != sFlat && Here(v) && Wrong(v)) Look();
    objc_setAssociatedObject(v, &inside, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static BOOL OnScreen(UIView *v) { UIWindow *w = v.window; return w && CGRectIntersectsRect([v convertRect:v.bounds toView:nil], w.bounds); }

void RGIconsLarge(BOOL on, BOOL moving) {
    if (!sViews || on == sLarge) return;
    sLarge = on;
    NSMutableArray<UIView *> *near = [NSMutableArray new], *names = [NSMutableArray new];
    for (UIView *v in sViews.allObjects) TRY({
        if (!Here(v)) continue;
        if (moving && OnScreen(v)) [near addObject:v];
        else { [UIView performWithoutAnimation:^{ Fit(v, NO); NameNow(v); }]; }
    });
    if (!near.count) return;
    sFading = on; static int turn; int mine = ++turn;
    if (!on) for (UIView *v in near) TRY(NameNow(v));
    for (UIView *v in near) for (NSString *n in @[ @"labelView", @"labelAccessoryView" ]) { UIView *l = Ask(v, n); if ([l isKindOfClass:UIView.class] && !l.hidden) [names addObject:l]; }
    if (!on) for (UIView *l in names) l.alpha = 0;
    [UIView animateWithDuration:.2 delay:on ? 0 : .12 options:UIViewAnimationOptionCurveEaseOut animations:^{ for (UIView *l in names) l.alpha = on ? 0 : 1; } completion:^(BOOL f) {
        if (mine == turn) sFading = NO;
        if (on) for (UIView *v in near) if (sLarge) TRY(NameNow(v));
        for (UIView *l in names) l.alpha = 1;   // hidden by now, or shown again meanwhile
    }];
    [UIView animateWithDuration:.5 delay:0 usingSpringWithDamping:.75 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
        for (UIView *v in near) TRY(Fit(v, YES));
    } completion:nil];
}

static IMP Swap(Class c, SEL s, char back, id block, void **before) {   // only a method without arguments that answers with `back`
    Method m = class_getInstanceMethod(c, s);
    if (!m || method_getNumberOfArguments(m) != 2) return NULL;
    char *t = method_copyReturnType(m); BOOL fits = t && (t[0] == back || (back == 'B' && t[0] == 'c')); free(t);
    if (!fits) return NULL;
    *before = (void *)method_getImplementation(m);
    IMP now = imp_implementationWithBlock(block);
    if (!class_addMethod(c, s, now, method_getTypeEncoding(m))) method_setImplementation(m, now);
    return now;
}

// Opening a folder, iOS zooms its icon up to the size of the open folder, and takes the icon for a small one: a large
// one went 1.2 times too far and jumped back at the end (0.2.79). Making only the zoom shorter left it off its place, the
// more the farther the icon was from the middle (0.2.80), for iOS takes the way there from the size too. So iOS is told
// of an open folder that much smaller, round the same middle, before it works out either.
static int sZooms, sLate; static CGPoint sZoom, sZoomOff; static CGRect sZoomFull, sZoomTold;
static char kWay;
static UIView *Zoomed(id animator) {   // the large icon it opens from
    UIView *v = Ask(animator, @"targetIconView");
    if (Grown(v)) return v;
    id icon = Ask(animator, @"targetIcon");
    if (icon) for (UIView *o in sViews.allObjects) if (o.window && Grown(o) && Ask(o, @"icon") == icon) return o;
    return nil;
}
static BOOL Gives(Method m, const char *back) { char *t = m ? method_copyReturnType(m) : NULL; BOOL b = t && !strncmp(t, back, strlen(back)); free(t); return b; }
static void HookZoom(void) {
    Class c = NSClassFromString(@"SBFolderIconZoomAnimator");
    if (!c) return;
    SEL end = NSSelectorFromString(@"_zoomedFrame"), at = NSSelectorFromString(@"_targetIconScaleForZoomFraction:");
    Method e = class_getInstanceMethod(c, end), m = class_getInstanceMethod(c, at); Ivar way = class_getInstanceVariable(c, "_zoomScaleDimension");
    const char *kept = way ? ivar_getTypeEncoding(way) : NULL;
    char *arg = m && method_getNumberOfArguments(m) == 3 ? method_copyArgumentType(m, 2) : NULL; BOOL number = arg && arg[0] == 'd'; free(arg);
    if (!Gives(e, "{CGRect=") || method_getNumberOfArguments(e) != 2 || !Gives(m, "{CGPoint=") || !number || !kept || strncmp(kept, "{CGPoint=", 9)) return;
    ptrdiff_t place = ivar_getOffset(way);

    CGRect (*frame)(id, SEL) = (void *)method_getImplementation(e);
    IMP told = imp_implementationWithBlock(^CGRect(id me) {
        CGRect r = frame(me, end);
        @try {
            UIView *v = sLarge ? Zoomed(me) : nil; CGFloat plain = [objc_getAssociatedObject(v, &kPlain) doubleValue];
            if (!v || plain < 20 || r.size.width < 100 || r.size.height < 100) return r;
            CGFloat g = Growth(v), w = r.size.width / g, h = r.size.height / g, s = w / plain;
            CGPoint off = Offset(v), mid = Middle(r);
            sZoomFull = r; sZoomOff = off;
            return sZoomTold = CGRectMake(mid.x + off.x * s - w / 2, mid.y + off.y * s - h / 2, w, h);
        } @catch (NSException *x) { return r; }
    });
    if (!class_addMethod(c, end, told, method_getTypeEncoding(e))) method_setImplementation(e, told);

    // Should iOS not have taken the size from there, the zoom at least ends at the right size.
    CGPoint (*scale)(id, SEL, double) = (void *)method_getImplementation(m);
    IMP now = imp_implementationWithBlock(^CGPoint(id me, double f) {
        CGPoint p = scale(me, at, f);
        @try {
            NSValue *w = objc_getAssociatedObject(me, &kWay);
            UIView *v = w ? Zoomed(me) : nil; CGFloat g = v ? Growth(v) : 1;
            if (g > 1.001 && fabs(scale(me, at, 1).x / w.CGPointValue.x - 1) < .02) {   // iOS works it out anew instead of taking what was kept
                CGFloat d = 1 + (g - 1) * MIN(MAX(f, 0), 1);
                p.x /= d; p.y /= d;
            }
        } @catch (NSException *x) {}
        return p;
    });
    if (!class_addMethod(c, at, now, method_getTypeEncoding(m))) method_setImplementation(m, now);
    if (!RGAfter(@"SBFolderIconZoomAnimator", @"_prepareAnimation", ^(id me) {
        TRY({
            sZoomAt = CACurrentMediaTime(); sZoomed = Zoomed(me);
            objc_setAssociatedObject(me, &kWay, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            UIView *v = sLarge ? Zoomed(me) : nil; CGFloat plain = [objc_getAssociatedObject(v, &kPlain) doubleValue];
            if (v && plain > 20) {
                CGPoint *p = (CGPoint *)((char *)(__bridge void *)me + place); CGFloat g = Growth(v);
                sZooms++; sZoom = *p;
                if (g > 1.1 && p->x > 1.5 && p->y > 1.5 && p->x > .9 * frame(me, end).size.width / plain) {
                    objc_setAssociatedObject(me, &kWay, [NSValue valueWithCGPoint:*p], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    p->x /= g; p->y /= g; sLate++;
                }
            }
        });
    })) return;
    RGAfter(@"SBFolderIconZoomAnimator", @"_cleanupAnimation", ^(id me) { sZoomAt = 0; sZoomed = nil; Look(); });
    sHooks = [sHooks stringByAppendingString:@"folder "];
}

// The icons in the folder fly to the small ones on it, each by itself. iOS takes their places from the zoom, which has to
// be the whole one here (0.2.85: all of them too close together, in the corner), and their size from icons that aren't large.
static int sInner; static CGPoint sInnerZoom, sInnerSize;
static BOOL Takes(Method m, unsigned i, const char *type) { char *t = method_copyArgumentType(m, i); BOOL b = t && !strncmp(t, type, strlen(type)); free(t); return b; }
static void HookInner(void) {
    Class c = NSClassFromString(@"_SBInnerFolderIconZoomAnimator");
    SEL make = NSSelectorFromString(@"initWithFolderController:iconView:iconZoomScaleDimension:"), aim = NSSelectorFromString(@"_calculateZoomedOffset:scale:forIcon:withView:");
    Method m = c ? class_getInstanceMethod(c, make) : NULL, a = c ? class_getInstanceMethod(c, aim) : NULL;
    if (!m || !a || method_getNumberOfArguments(m) != 5 || method_getNumberOfArguments(a) != 6) return;
    if (!Gives(m, "@") || !Takes(m, 2, "@") || !Takes(m, 3, "@") || !Takes(m, 4, "{CGPoint=") || !Gives(a, "v") || !Takes(a, 2, "^{CGPoint=") || !Takes(a, 3, "^{CGPoint=") || !Takes(a, 4, "@") || !Takes(a, 5, "@")) return;
    id (*init)(id, SEL, id, id, CGPoint) = (void *)method_getImplementation(m);
    IMP now = imp_implementationWithBlock(^id(id me, id folder, UIView *v, CGPoint zoom) {
        @try {
            if (sLarge && Grown(v)) {
                CGFloat g = Growth(v), plain = [objc_getAssociatedObject(v, &kPlain) doubleValue], full = sZoomFull.size.width;
                // Only if it is the shorter one that was made for the folder itself.
                if (plain > 20 && full > 100 && fabs(zoom.x * g * plain / full - 1) < .12) { zoom.x *= g; zoom.y *= g; sInner++; }
                sInnerZoom = zoom;
            }
        } @catch (NSException *e) {}
        return init(me, make, folder, v, zoom);
    });
    if (!class_addMethod(c, make, now, method_getTypeEncoding(m))) method_setImplementation(m, now);
    void (*calculate)(id, SEL, CGPoint *, CGPoint *, id, id) = (void *)method_getImplementation(a);
    IMP then = imp_implementationWithBlock(^(id me, CGPoint *offset, CGPoint *size, id icon, UIView *v) {
        calculate(me, aim, offset, size, icon, v);
        @try {
            if (!sLarge || !size || !Grown(v)) return;
            CGFloat g = Growth(v);
            size->x /= g; size->y /= g; sInnerSize = *size;
        } @catch (NSException *e) {}
    });
    if (!class_addMethod(c, aim, then, method_getTypeEncoding(a))) method_setImplementation(a, then);
    sHooks = [sHooks stringByAppendingString:@"inner "];
}

// "Edit Widget": iOS turns a copy of the widget round and lets it grow to the size of the settings on its back. The copy is
// an icon too and a little larger than iOS thinks, so the settings came out as much too large (354 points instead of 337),
// fell back when they stood, and jumped again at the first moment of closing (0.3.9). So the copy loses what it is larger
// on the way there, and gets it back on the way home.
static int sFlips;
static void Flip(UIView *v, BOOL there, int tries) {
    if (!sLarge || ![v isKindOfClass:UIView.class] || !Here(v)) return;
    if (!v.window || CGRectIsNull(Picture(v))) {   // not ready yet
        if (tries < 3) dispatch_async(dispatch_get_main_queue(), ^{ TRY(Flip(v, there, tries + 1)); });
        else if (!there) sFlat = nil;
        return;
    }
    if (there) { if (!Grown(v)) [UIView performWithoutAnimation:^{ Fit(v, NO); }]; sFlat = v; }   // it starts as large as the one it stands for
    else {
        if (Grown(v)) { sFlat = v; [UIView performWithoutAnimation:^{ Fit(v, NO); }]; }   // a new copy
        sFlat = nil;
    }
    if (Grown(v) == Grows(v)) return;
    sFlips++; if (RGRecording) RGRec(there ? @"widget turns to its settings" : @"widget turns back");
    UISpringTimingParameters *spring = [[UISpringTimingParameters alloc] initWithMass:1 stiffness:125 damping:22.4 initialVelocity:CGVectorMake(0, 0)];   // as measured on the turn itself
    UIViewPropertyAnimator *a = [[UIViewPropertyAnimator alloc] initWithDuration:0 timingParameters:spring];
    [a addAnimations:^{ TRY(Fit(v, YES)); }];
    [a startAnimation];
}
static BOOL HookTurn(NSString *name, BOOL there) {
    Class c = NSClassFromString(@"SBHWidgetConfigurationInteraction"); SEL s = NSSelectorFromString(name);
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    if (!Gives(m, "v") || method_getNumberOfArguments(m) != 3 || !Takes(m, 2, "@") || ![c instancesRespondToSelector:NSSelectorFromString(@"sourceView")]) return NO;
    void (*was)(id, SEL, id) = (void *)method_getImplementation(m);
    IMP now = imp_implementationWithBlock(^(id me, id x) { was(me, s, x); TRY(Flip(Ask(me, @"sourceView"), there, 0)); });
    if (!class_addMethod(c, s, now, method_getTypeEncoding(m))) method_setImplementation(m, now);
    return YES;
}
static void HookFlip(void) {
    if (HookTurn(@"transitionWillProgressToEndState:", YES) && HookTurn(@"transitionWillReturnToBeginningState:", NO)) sHooks = [sHooks stringByAppendingString:@"flip "];
    for (NSString *m in @[ @"popConfiguration", @"endConfigurationImmediately" ]) RGAfter(@"SBHWidgetConfigurationInteraction", m, ^(id me) { sFlat = nil; Look(); });   // gone without turning back
}

// An app flies back to where iOS takes the icon to be, which was 1.4 points above its place: it landed there and dropped.
static int sLands; static CGRect sLand;
static int sAsked;
static CGRect Landing(CGRect r, UIViewController *me, UIView *v) {
    if (r.size.width < 20 || !Grown(v)) return r;
    sAsked++;
    NSValue *h = objc_getAssociatedObject(v, &kHome); CGFloat plain = [objc_getAssociatedObject(v, &kPlain) doubleValue];
    if (!h || plain < 20) return r;
    CGPoint home = h.CGPointValue, off = Offset(v); CGFloat k = r.size.width / (plain * Growth(v));
    if (hypot(off.x, off.y) < .3 || k < .4 || k > 1.6) return r;
    if ([me isKindOfClass:UIViewController.class] && me.viewIfLoaded.window && v.window) {
        // In the window's points: the two live in different windows. Next to the true place already: nothing to do. The Home
        // Screen can be smaller for the moment, and then neither is near.
        CGPoint is = [v convertPoint:home toView:nil], took = [v convertPoint:CGPointMake(home.x + off.x, home.y + off.y) toView:nil], at = Middle([me.view convertRect:r toView:nil]);
        CGFloat good = hypot(at.x - is.x, at.y - is.y);
        if (good < .4 && good < hypot(at.x - took.x, at.y - took.y)) return r;
    }
    sLands++; return sLand = CGRectOffset(r, -off.x * k, -off.y * k);
}
static void HookLanding(void) {
    static int sDeep; sDeep = 0;
    Class c = NSClassFromString(@"SBFluidSwitcherViewController");
    if (!c) return;
    SEL ofView = NSSelectorFromString(@"_iconImageFrameForIconView:"), ofApp = NSSelectorFromString(@"homeScreenIconFrameForAppLayout:"), view = NSSelectorFromString(@"iconViewForAppLayout:");
    for (NSString *n in @[ NSStringFromSelector(ofView), NSStringFromSelector(ofApp) ]) {
        SEL s = NSSelectorFromString(n); Method m = class_getInstanceMethod(c, s);
        if (!Gives(m, "{CGRect=") || method_getNumberOfArguments(m) != 3) continue;
        char *a = method_copyArgumentType(m, 2); BOOL object = a && a[0] == '@'; free(a);
        if (!object || (s == ofApp && ![c instancesRespondToSelector:view])) continue;
        BOOL app = s == ofApp;
        CGRect (*was)(id, SEL, id) = (void *)method_getImplementation(m);
        IMP now = imp_implementationWithBlock(^CGRect(id me, id x) {
            // one asks the other: corrected once, at the end
            sDeep++; CGRect r; @try { r = was(me, s, x); } @finally { sDeep--; }
            if (!sLarge || sDeep) return r;
            @try { return Landing(r, me, app ? ((id (*)(id, SEL, id))objc_msgSend)(me, view, x) : x); } @catch (NSException *e) { return r; }
        });
        if (!class_addMethod(c, s, now, method_getTypeEncoding(m))) method_setImplementation(m, now);
        sHooks = [sHooks stringByAppendingString:app ? @"landing " : @"frame "];
    }
}

BOOL RGStartIconSize(void) {
    Class c = NSClassFromString(@"SBIconView");
    sScale = NSSelectorFromString(@"effectiveIconContentScale"); sRescale = NSSelectorFromString(@"_updateIconContentScale");
    sShow = NSSelectorFromString(@"_shouldShowLabel"); sLabel = NSSelectorFromString(@"_updateLabel");
    if (!c || ![c instancesRespondToSelector:sRescale] || ![c instancesRespondToSelector:NSSelectorFromString(@"_iconImageView")]) return NO;
    static double (*scale)(id, SEL); static BOOL (*show)(id, SEL), (*dot)(id, SEL);
    if (!Swap(c, sScale, 'd', ^double(UIView *me) { double d = scale(me, sScale); @try { if (sLarge && Grows(me)) d *= Growth(me); } @catch (NSException *e) {} return d; }, (void **)&scale)) return NO;
    sHooks = [sHooks stringByAppendingString:@"scale "];
    if (Swap(c, sShow, 'B', ^BOOL(UIView *me) { BOOL b = show(me, sShow); @try { if (b && sLarge && !sFading && Here(me)) b = NO; } @catch (NSException *e) {} return b; }, (void **)&show)) sHooks = [sHooks stringByAppendingString:@"name "];
    SEL d = NSSelectorFromString(@"shouldShowLabelAccessoryView");
    if (Swap(c, d, 'B', ^BOOL(UIView *me) { BOOL b = dot(me, d); @try { if (b && sLarge && !sFading && Here(me)) b = NO; } @catch (NSException *e) {} return b; }, (void **)&dot)) sHooks = [sHooks stringByAppendingString:@"dot "];
    sViews = [NSHashTable weakObjectsHashTable];
    HookZoom();
    HookFlip();
    HookInner();
    HookLanding();
    if (RGAfter(@"SBIconView", @"_updateIconContentScale", ^(UIView *v) { if (sLarge && !sFitting && v.window) { TRY(Seen(v)); Look(); } })) sHooks = [sHooks stringByAppendingString:@"rescale "];
    if (RGAfter(@"SBIconView", @"prepareForReuse", ^(UIView *v) { TRY(Forget(v)); })) sHooks = [sHooks stringByAppendingString:@"reuse "];
    for (NSString *n in @[ @"setLocation:", @"_insertIconImageView:", @"setIcon:", @"setCustomIconImageViewController:" ]) {   // the place is what decides, and without a picture there is nothing to enlarge
        SEL s = NSSelectorFromString(n); Method m = class_getInstanceMethod(c, s);
        if (!Gives(m, "v") || method_getNumberOfArguments(m) != 3 || !Takes(m, 2, "@")) continue;
        void (*was)(id, SEL, id) = (void *)method_getImplementation(m);
        IMP now = imp_implementationWithBlock(^(UIView *me, id x) { was(me, s, x); if (sLarge && !sFitting && me.window) TRY(Seen(me)); });
        if (!class_addMethod(c, s, now, method_getTypeEncoding(m))) method_setImplementation(m, now);
        sHooks = [sHooks stringByAppendingFormat:@"%@ ", n];
    }
    for (NSString *m in @[ @"didMoveToWindow", @"layoutSubviews" ]) if (RGAfter(@"SBIconView", m, ^(UIView *v) { TRY(Seen(v)); })) sHooks = [sHooks stringByAppendingFormat:@"%@ ", m];
    return YES;
}

NSString *RGIconSizeNow(void) {
    if (!sLarge) return nil;
    int n = 0; NSMutableArray *bad = [NSMutableArray new];
    for (UIView *v in sViews.allObjects) {
        if (!v.window || !Here(v) || !OnScreen(v)) continue;
        n++;
        CGRect p = Picture(v); CGFloat plain = [objc_getAssociatedObject(v, &kPlain) doubleValue];
        if (!CGRectIsNull(p) && Grown(v) && plain > 20 && p.size.width > plain * Growth(v) - 2) continue;
        [bad addObject:[NSString stringWithFormat:@"%.0f/%.0f %d %@", CGRectIsNull(p) ? 0 : p.size.width, plain, Grown(v), [Ask(v, @"location") stringByReplacingOccurrencesOfString:@"SBIconLocation" withString:@""]]];
    }
    return [NSString stringWithFormat:@"icons %d not large %d %@", n, (int)bad.count, [[bad subarrayWithRange:NSMakeRange(0, MIN(bad.count, 6))] componentsJoinedByString:@", "]];
}

NSString *RGIconSizeNote(void) {
    sPlaces = [NSCountedSet new]; int large = 0, names = 0;
    for (UIView *v in sViews.allObjects) if (v.window) {
        [sPlaces addObject:Ask(v, @"location") ?: @"nowhere"];
        if ([objc_getAssociatedObject(v, &kState) boolValue]) large++;
        UIView *l = Ask(v, @"labelView"); if (l && !l.hidden && Here(v)) names++;
    }
    NSMutableString *s = [NSMutableString stringWithFormat:@"icon size large %d hooks %@ enlarged %d names left %d corrected %d last %@ folder zooms %d (late %d) %@ from %@ told %@ off %@ (%d, says %@) inner %d %@ %@ landings %d of %d %@ flips %d follows %d reused %d quick %d again %d %@ error %@", sLarge, sHooks, large, names, sFixed, NSStringFromCGRect(sGot), sZooms, sLate, NSStringFromCGPoint(sZoom), NSStringFromCGRect(sZoomFull), NSStringFromCGRect(sZoomTold), NSStringFromCGPoint(sZoomOff), sFrom, NSStringFromCGPoint(sSays), sInner, NSStringFromCGPoint(sInnerZoom), NSStringFromCGPoint(sInnerSize), sLands, sAsked, NSStringFromCGRect(sLand), sFlips, sFollows, sReused, sQuick, sAgain, sWhy, sFailed];
    for (NSString *k in sPlaces) [s appendFormat:@"\n   %d in %@", (int)[sPlaces countForObject:k], k];
    return s;
}
