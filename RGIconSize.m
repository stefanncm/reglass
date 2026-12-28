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

// What stands for the icon: its picture, or the widget.
static UIView *Inner(UIView *v) {
    UIViewController *c = Ask(v, @"customIconImageViewController");
    UIView *i = c ? ([c isKindOfClass:UIViewController.class] ? c.viewIfLoaded : nil) : Ask(v, @"_iconImageView");
    return [i isKindOfClass:UIView.class] && i.bounds.size.width > 20 ? i : nil;
}
// A widget only grows as far as the icons beside it stick out: 4 points on each side.
static CGFloat Growth(UIView *v) {
    CGSize z = Inner(v).bounds.size; CGFloat w = MAX(z.width, z.height);
    return w > 100 ? 1 + 8 / w : kGrow;
}
static BOOL Grows(UIView *v) { return sLarge && !sPlain && Here(v); }

static char kState, kName, kPlain, kOff;   // kPlain: how wide it was; kOff: how far iOS thinks the picture is from where it is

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

static void Fit(UIView *v, BOOL moving) {
    BOOL on = Grows(v); NSNumber *was = objc_getAssociatedObject(v, &kState);
    if (was ? was.boolValue == on : !on) return;
    void (^again)(void) = ^{ ((void (*)(id, SEL))objc_msgSend)(v, sRescale); [v layoutIfNeeded]; };
    if (CGRectIsNull(Picture(v))) return;   // not ready yet: the next layout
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
        if (!CGRectIsNull(now)) objc_setAssociatedObject(v, &kOff, [NSValue valueWithCGPoint:CGPointMake(Middle(now).x - home.x, Middle(now).y - home.y)], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!CGRectIsNull(now) && now.size.width > 20) {
            CGFloat s = want / now.size.width; CGPoint a = Middle(now);
            if (fabs(s - 1) > .01 || hypot(a.x - home.x, a.y - home.y) > .5) {
                sFixed++;
                v.layer.sublayerTransform = CATransform3DConcat(CATransform3DMakeScale(s, s, 1), CATransform3DMakeTranslation(home.x - mid.x - s * (a.x - mid.x), home.y - mid.y - s * (a.y - mid.y), 0));
            }
        }
    }
    Turn(v.layer, old, moving);
    Badge(BadgeIn(v, 3), v, moving);
}

static void Seen(UIView *v) {
    if (!v.window) return;
    [sViews addObject:v];
    if (!sLarge && !objc_getAssociatedObject(v, &kState)) return;
    static char inside;   // rescaling lays the view out again
    if (objc_getAssociatedObject(v, &inside)) return;
    objc_setAssociatedObject(v, &inside, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    TRY([UIView performWithoutAnimation:^{ Fit(v, NO); }]);
    if (!sFading) TRY(Name(v, sLarge && Here(v)));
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
static BOOL Grown(id v) { return [v isKindOfClass:UIView.class] && [objc_getAssociatedObject(v, &kState) boolValue]; }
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
            CGPoint off = [objc_getAssociatedObject(v, &kOff) CGPointValue], mid = Middle(r);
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
    sHooks = [sHooks stringByAppendingString:@"folder "];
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
    for (NSString *m in @[ @"didMoveToWindow", @"layoutSubviews" ]) if (RGAfter(@"SBIconView", m, ^(UIView *v) { TRY(Seen(v)); })) sHooks = [sHooks stringByAppendingFormat:@"%@ ", m];
    return YES;
}

NSString *RGIconSizeNote(void) {
    sPlaces = [NSCountedSet new]; int large = 0, names = 0;
    for (UIView *v in sViews.allObjects) if (v.window) {
        [sPlaces addObject:Ask(v, @"location") ?: @"nowhere"];
        if ([objc_getAssociatedObject(v, &kState) boolValue]) large++;
        UIView *l = Ask(v, @"labelView"); if (l && !l.hidden && Here(v)) names++;
    }
    NSMutableString *s = [NSMutableString stringWithFormat:@"icon size large %d hooks %@ enlarged %d names left %d corrected %d last %@ folder zooms %d (late %d) %@ from %@ told %@ off %@ error %@", sLarge, sHooks, large, names, sFixed, NSStringFromCGRect(sGot), sZooms, sLate, NSStringFromCGPoint(sZoom), NSStringFromCGRect(sZoomFull), NSStringFromCGRect(sZoomTold), NSStringFromCGPoint(sZoomOff), sFailed];
    for (NSString *k in sPlaces) [s appendFormat:@"\n   %d in %@", (int)[sPlaces countForObject:k], k];
    return s;
}
