// ReGlass, Phase 2: iOS 27's pop-ups (questions, "Delete?" sheets).
//
// iOS lays a pop-up out itself, from numbers a "visual style" gives it: those numbers are iOS 27's here,
// so long texts, text fields and touches stay iOS's. On top of that the panel is glass, and each button
// gets a capsule behind it, placed by where iOS put the button. If iOS doesn't follow a number, the
// capsules still fit. iPads keep their own look.
#import "RGShared.h"
#import <objc/runtime.h>

static char kGlassKey, kFillKey, kTriesKey;
static NSHashTable<UIView *> *gAlerts;

// Measured on iOS 27.0.1, in points.
static const CGFloat kWide = 320, kCorner = 34, kPad = 16, kGap = 8, kButton = 48, kText = 30;
static const CGFloat kRow = kButton + kGap, kBelow = kPad - kGap / 2;   // a button with half the gap above and below

static BOOL Phone(void) { CGSize z = UIScreen.mainScreen.bounds.size; return MIN(z.width, z.height) < 500; }
static BOOL On(void) { return RG.enabled && RG.appOn && RG.alerts && Phone(); }
static BOOL Named(UIView *v, NSString *n) { return [NSStringFromClass(v.class) isEqualToString:n]; }
static void Safe(void (^work)(void)) { RGGuardWorking(); @try { work(); } @catch (NSException *e) { NSLog(@"[ReGlass] %@", e); } }

@interface RGActionRow : UIView   // UIInterfaceActionRepresentationView
- (UIView *)backgroundHighlightView;
- (BOOL)isHighlighted;
- (BOOL)isPressed;
@end
@interface UILabel (RGFollows)
- (BOOL)_textColorFollowsTintColor;
- (void)_setTextColorFollowsTintColor:(BOOL)f;
@end
@interface RGActionView : UIView   // _UIAlertControllerActionView
- (UIAlertAction *)action;
@end

static id Value(id o, NSString *key) { @try { return [o valueForKey:key]; } @catch (NSException *e) { return nil; } }

static void Collect(UIView *v, Class c, NSString *name, int depth, NSMutableArray<UIView *> *out) {
    for (UIView *k in v.subviews) {
        if (c ? [k isKindOfClass:c] : Named(k, name)) [out addObject:k];
        else if (depth > 0) Collect(k, c, name, depth - 1, out);
    }
}

// GlassKit 27 draws an edge of its own around every blur with round corners (see RGMenus.x).
static void NoOtherEdge(CALayer *l, int depth) {
    for (CALayer *k in l.sublayers) {
        if ([k.name hasPrefix:@"GK27"]) { if (k.opacity > 0) k.opacity = 0; }
        else if (depth > 0) NoOtherEdge(k, depth - 1);
    }
}

// ---------------------------------------------------------------- buttons ---

static UIColor *Fill(BOOL pressed) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        BOOL dark = t.userInterfaceStyle == UIUserInterfaceStyleDark;
        return [UIColor colorWithWhite:dark ? 1 : 0 alpha:dark ? (pressed ? .26 : .13) : (pressed ? .2 : .12)];
    }];
}

// The colour an app gave a button itself. Asked straight: the method also gives iOS's own colour.
static UIColor *Own(UIAlertAction *a) {
    Ivar i = a ? class_getInstanceVariable(object_getClass(a), "_titleTextColor") : NULL;
    id c = i ? object_getIvar(a, i) : nil;
    return [c isKindOfClass:UIColor.class] ? c : nil;
}

static BOOL Alike(UIColor *a, UIColor *b, UITraitCollection *t) {
    CGFloat p[4], q[4];
    if (!a || !b || ![[a resolvedColorWithTraitCollection:t] getRed:p green:p + 1 blue:p + 2 alpha:p + 3] || ![[b resolvedColorWithTraitCollection:t] getRed:q green:q + 1 blue:q + 2 alpha:q + 3]) return NO;
    for (int i = 0; i < 4; i++) if (fabs(p[i] - q[i]) > .02) return NO;
    return YES;
}

// iOS's blue, an app's accent colour, or nothing said: iOS 27 shows those in black or white.
static BOOL Plain(UIColor *c, UIView *v) {
    CGFloat h, s, b, a;
    if (!c || Alike(c, v.tintColor, v.traitCollection)) return YES;
    return [[c resolvedColorWithTraitCollection:v.traitCollection] getHue:&h saturation:&s brightness:&b alpha:&a] && s > .3 && h > .53 && h < .68;
}

static BOOL Pressed(RGActionRow *r) {
    return ([r respondsToSelector:@selector(isHighlighted)] && [r isHighlighted]) || ([r respondsToSelector:@selector(isPressed)] && [r isPressed]);
}

static void Press(UIView *row) {
    UIView *f = objc_getAssociatedObject(row, &kFillKey);
    if (!f) return;
    BOOL down = Pressed((RGActionRow *)row);
    if (f.tag == down) return;
    f.tag = down;
    [UIView animateWithDuration:down ? .08 : .3 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{ f.backgroundColor = Fill(down); } completion:nil];
}

static void DressRow(UIView *row, UIView *group) {
    CGSize z = row.bounds.size;
    if (z.width < 40 || z.height < 24) return;
    CGRect r = [row convertRect:row.bounds toView:group];
    CGFloat width = group.bounds.size.width;
    // Full rows, or two side by side: the outer sides keep away from the panel's edge, the inner ones share the gap.
    CGFloat left = CGRectGetMinX(r) < 8 ? kPad - MAX(0, CGRectGetMinX(r)) : kGap / 2, right = CGRectGetMaxX(r) > width - 8 ? kPad - MAX(0, width - CGRectGetMaxX(r)) : kGap / 2;
    CGFloat up = z.height >= kButton + 4 && z.height < kRow + 6 ? (z.height - kButton) / 2 : z.height < kButton + 4 ? 2 : kGap / 2;
    CGRect at = CGRectMake(left, up, z.width - left - right, z.height - 2 * up);
    if (at.size.width < 30) return;
    UIView *f = objc_getAssociatedObject(row, &kFillKey);
    if (!f) {
        f = [UIView new];
        f.userInteractionEnabled = NO;
        f.isAccessibilityElement = NO;
        f.backgroundColor = Fill(NO);
        f.layer.cornerCurve = kCACornerCurveContinuous;
        objc_setAssociatedObject(row, &kFillKey, f, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (f.superview != row) [row insertSubview:f atIndex:0]; else if (row.subviews.firstObject != f) [row sendSubviewToBack:f];
    if (!CGRectEqualToRect(f.frame, at)) f.frame = at;
    CGFloat round = MIN(at.size.height / 2, kButton / 2);
    if (f.layer.cornerRadius != round) f.layer.cornerRadius = round;
    // iOS's own way of showing a finger, and the plate under Cancel: square, over the whole row.
    if ([row respondsToSelector:@selector(backgroundHighlightView)]) {
        UIView *b = [(RGActionRow *)row backgroundHighlightView];
        if (b && b != row) { if (!b.hidden) b.hidden = YES; if (!b.layer.mask) b.layer.mask = [CALayer layer]; }
    }
    NSMutableArray *views = [NSMutableArray new];
    Collect(row, nil, @"_UIAlertControllerActionView", 3, views);
    UIView *v = views.firstObject;
    if (!v) return;
    UILabel *l = Value(v, @"_label");
    if (![l isKindOfClass:UILabel.class]) return;
    // The words themselves are moved: iOS places the view around them by its frame, and that takes a
    // move of that view back again (0.2.10).
    CGFloat dx = (left - right) / 2, scale = 1;
    CGFloat words = MIN(l.bounds.size.width, ceil(l.intrinsicContentSize.width)), room = at.size.width - 24;
    if (words > room && room > 20) scale = MAX(.6, room / words);
    CGAffineTransform t = CGAffineTransformMake(scale, 0, 0, scale, dx, 0);
    if (fabs(l.transform.a - t.a) > .005 || fabs(l.transform.tx - t.tx) > .25) l.transform = t;
    UIAlertAction *a = [v respondsToSelector:@selector(action)] ? [(RGActionView *)v action] : nil;
    // A button that can't be used yet: iOS's grey is close to white here, so the words and the capsule
    // step back further.
    CGFloat there = a && !a.enabled ? .5 : 1;
    if (fabs(l.alpha - there) > .01) l.alpha = there;
    if (fabs(f.alpha - there) > .01) f.alpha = there;
    // Greyed out buttons, iOS's red ones, and those an app gave a colour of its own, keep it.
    if ((a && !a.enabled) || a.style == UIAlertActionStyleDestructive || !Plain(Own(a), v)) return;
    UIColor *c = UIColor.labelColor;
    // Such a label shows the accent colour, whatever colour it is given (0.2.10 to 0.2.12).
    if ([l respondsToSelector:@selector(_textColorFollowsTintColor)] && [l respondsToSelector:@selector(_setTextColorFollowsTintColor:)] && [l _textColorFollowsTintColor]) [l _setTextColorFollowsTintColor:NO];
    if (!Alike(l.textColor, c, l.traitCollection)) l.textColor = c;
    if (!Alike(l.tintColor, c, l.traitCollection)) l.tintColor = c;
}

// ------------------------------------------------------------ text fields ---

static UIColor *FieldFill(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        BOOL dark = t.userInterfaceStyle == UIUserInterfaceStyleDark;
        return [UIColor colorWithWhite:dark ? 1 : 0 alpha:dark ? .13 : .1];
    }];
}

// A round one without a border. Its size is iOS's and stays so: "textFieldContentInset" is the room
// around all fields, not inside one, and with more of it iOS hides the field altogether (0.2.13).
static void DressField(UIView *field) {
    NSMutableArray<UIView *> *borders = [NSMutableArray new];
    Collect(field, nil, @"_UIInterfaceActionVibrantBorderView", 3, borders);
    for (UIView *b in borders) {
        if (b.alpha > 0) b.alpha = 0;
        for (UIView *k in b.superview.subviews) {
            if (k == b || k.layer.cornerRadius <= 0) continue;
            CGFloat round = MIN(k.bounds.size.height / 2, 24);
            if (round > 8 && k.layer.cornerRadius != round) { k.layer.cornerCurve = kCACornerCurveContinuous; k.layer.cornerRadius = round; }
            if (!Alike(k.backgroundColor, FieldFill(), k.traitCollection)) k.backgroundColor = FieldFill();
            // The words a little further from the round end; there is as much room on the other side.
            for (UIView *t in k.subviews) if ([t isKindOfClass:UITextField.class] && fabs(t.transform.tx - 5) > .25 && t.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionLeftToRight) t.transform = CGAffineTransformMakeTranslation(5, 0);
        }
    }
}

// ----------------------------------------------------------------- panel ---

// ---------------------------------------------------- a list of choices as a bubble ---
//
// iOS 27 shows it next to what was tapped, with a small point towards it, without Cancel and without darkening the
// page; a tap beside it cancels. Apps tell iOS 17 nothing about the place on an iPhone, so it is where the finger was
// a moment ago. When that isn't known, there is no Cancel to stand in for, or no room, it stays the card at the bottom.
static __weak UIView *gFrom; static CGPoint gPoint; static CFTimeInterval gWhen;   // the last tap
static __weak UIAlertController *gLast;
static char kBubbleKey, kPointKey, kBarKey;
static const CGFloat kArrow = 13, kArrowWide = 30, kNarrow = 240, kOutside = 8;

// A window's own `window` is nil: asking it for that made every list a card until 0.3.30.
static UIWindow *Home(UIView *v) { return [v isKindOfClass:UIWindow.class] ? (UIWindow *)v : v.window; }

// The glass around a button of the bar at the bottom, on the screen; null: something else was tapped.
static void Around(UIView *v, CGPoint p, int depth, CGRect *best) {
    for (UIView *k in v.subviews) {
        if (k.hidden || k.alpha < .02) continue;
        if ([k isKindOfClass:RGGlassView.class]) {
            CGRect r = [k.window convertRect:[k convertRect:k.bounds toView:nil] toWindow:nil];
            if (r.size.height > 36 && r.size.height < 64 && r.size.width < 300 && CGRectContainsPoint(CGRectInset(r, -6, -6), p) && (CGRectIsNull(*best) || r.size.width < best->size.width)) *best = r;
        } else if (depth) Around(k, p, depth - 1, best);
    }
}
static CGRect InBar(void) {
    UIView *v = gFrom, *bar = nil; CGRect best = CGRectNull;
    for (UIView *u = v; u; u = u.superview) if ([u isKindOfClass:UIToolbar.class]) { bar = u; break; }
    if (!bar.window || gPoint.y < UIScreen.mainScreen.bounds.size.height * .7) return best;
    CGPoint p = gPoint; UIView *b = nil;
    for (UIView *u = v; u && u != bar; u = u.superview) if ([u isKindOfClass:UIControl.class]) { b = u; break; }
    if (b) { CGRect r = [b.window convertRect:[b convertRect:b.bounds toView:nil] toWindow:nil]; if (r.size.width < 120) p = CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r)); }
    Around(bar.superview ?: bar, p, 5, &best);
    return CGRectIsNull(best) ? CGRectMake(p.x - 24, p.y - 24, 48, 48) : best;
}
static BOOL OverBar(UIAlertController *c) { return c && objc_getAssociatedObject(c, &kBarKey) != nil; }

static CGRect Source(UIView *in) {   // what was tapped, in `in`; null: gone
    UIView *v = gFrom; UIWindow *home = Home(in);
    if (!v.window || !home || v.window.screen != home.screen) return CGRectNull;
    UIView *hit = nil;
    int i = 0;
    for (UIView *u = v; u && i < 9; u = u.superview, i++)
        if ([u isKindOfClass:UIControl.class] || [u isKindOfClass:UITableViewCell.class] || [u isKindOfClass:UICollectionViewCell.class]) { hit = u; break; }
    CGPoint p = [in convertPoint:[home convertPoint:gPoint fromWindow:nil] fromView:nil];
    CGRect at = CGRectMake(p.x - 20, p.y - 20, 40, 40);
    if (hit) {
        CGRect r = [in convertRect:[home convertRect:[hit convertRect:hit.bounds toView:nil] fromWindow:hit.window] fromView:nil];
        if (r.size.width > 4 && r.size.height > 4 && r.size.height < 160 && CGRectContainsPoint(CGRectInset(r, -20, -20), p)) at = r;
    }
    return at;
}

static UIWindow *FromWindow(void) { return gFrom.window; }

// Asked first while iOS puts the list together, a moment after the tap. The answer then stays.
static BOOL Bubble(UIAlertController *c) {
    if (!c || c.preferredStyle != UIAlertControllerStyleActionSheet) return NO;
    NSNumber *was = objc_getAssociatedObject(c, &kBubbleKey);
    if (was) return was.boolValue;
    if (!On() || RGInHome || !c.actions.count) return NO;
    BOOL cancel = NO; int rows = 0;
    for (UIAlertAction *a in c.actions) if (a.style == UIAlertActionStyleCancel) cancel = YES; else rows++;
    if (!c.presentingViewController && !(cancel && rows)) return NO;   // the app may still be adding choices: that is not the answer yet
    UIWindow *w = FromWindow();
    BOOL yes = cancel && rows && w && CACurrentMediaTime() - gWhen < 1.5 && w.bounds.size.height > w.bounds.size.width && !UIAccessibilityIsVoiceOverRunning() && !Value(c, @"contentViewController");
    if (yes) {
        CGRect s = Source(w); UIEdgeInsets safe = w.safeAreaInsets;
        CGFloat need = rows * kRow * 1.1 + (c.title.length || c.message.length ? 90 : 0) + kArrow + kBelow + kOutside;
        CGRect bar = InBar();
        if (!CGRectIsNull(bar)) {   // it covers the button there
            for (NSString *t in @[ c.title ?: @"", c.message ?: @"" ]) if (t.length) need += [t boundingRectWithSize:CGSizeMake(kNarrow - 2 * kText, 2000) options:NSStringDrawingUsesLineFragmentOrigin attributes:@{ NSFontAttributeName: [UIFont preferredFontForTextStyle:UIFontTextStyleBody] } context:nil].size.height;
            yes = CGRectGetMaxY(bar) - safe.top > need;
            if (yes) objc_setAssociatedObject(c, &kBarKey, [NSValue valueWithCGRect:bar], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } else yes = !CGRectIsNull(s) && MAX(CGRectGetMinY(s) - safe.top, w.bounds.size.height - safe.bottom - CGRectGetMaxY(s)) > need;
    }
    objc_setAssociatedObject(c, &kBubbleKey, @(yes), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (RGRecording) RGRec([NSString stringWithFormat:@"choices %@: rows %d cancel %d tapped %@ %.2f s ago at %@ shown %d", yes ? OverBar(c) ? @"over the bar" : @"bubble" : @"card", rows, cancel, gFrom ? NSStringFromClass(gFrom.class) : @"-", CACurrentMediaTime() - gWhen, w ? NSStringFromCGRect(Source(w)) : @"no window", c.presentingViewController != nil]);
    return yes;
}

// As wide as iOS 27's, or as the longest choice needs.
static CGFloat Narrow(UIAlertController *c) {
    CGFloat w = kNarrow;
    UIFont *f = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleBody] scaledFontForFont:[UIFont systemFontOfSize:17 weight:UIFontWeightSemibold]];
    for (UIAlertAction *a in c.actions) if (a.style != UIAlertActionStyleCancel && a.title) w = MAX(w, [a.title sizeWithAttributes:@{ NSFontAttributeName: f }].width + 2 * kPad + 40);
    CGSize z = UIScreen.mainScreen.bounds.size;
    return ceil(MIN(w, MIN(kWide, MIN(z.width, z.height) - 32)));
}

static UIAlertController *ControllerOf(UIView *alert) {
    for (UIResponder *r = alert.nextResponder; r; r = r.nextResponder) if ([r isKindOfClass:UIAlertController.class]) return (UIAlertController *)r;
    return nil;
}

// From where iOS has the card to next to what was tapped. The whole view goes there, so touches do too.
static void Aim(UIView *alert, RGGlassView *glass, UIView *panel) {
    UIAlertController *c = ControllerOf(alert);
    UIView *room = alert.superview, *tip = objc_getAssociatedObject(alert, &kPointKey);
    if (!room || !c || !Bubble(c)) { if (tip) tip.hidden = YES; return; }
    static char kAt;
    NSValue *button = objc_getAssociatedObject(c, &kBarKey);
    if (button) {   // measured on iOS 27.0.1: its bottom is the button's, 10 points from the side of the screen, no point
        CGRect b = [room convertRect:[room.window convertRect:button.CGRectValue fromWindow:nil] fromView:nil], g = [glass.superview convertRect:glass.frame toView:alert];
        CGSize z = alert.bounds.size; CGFloat wide = room.bounds.size.width;
        CGFloat x = MIN(MAX(CGRectGetMidX(b) - g.size.width / 2, 10), wide - 10 - g.size.width), y = CGRectGetMaxY(b) - g.size.height;
        CGAffineTransform t = CGAffineTransformMakeTranslation(x - g.origin.x - (alert.center.x - z.width / 2), y - g.origin.y - (alert.center.y - z.height / 2));
        if (fabs(t.tx - alert.transform.tx) > .2 || fabs(t.ty - alert.transform.ty) > .2) alert.transform = t;
        if (tip) tip.hidden = YES;
        return;
    }
    NSValue *kept = objc_getAssociatedObject(alert, &kAt);   // what was tapped may go away meanwhile
    CGRect s = kept ? kept.CGRectValue : Source(room);
    if (CGRectIsNull(s)) return;
    if (!kept) objc_setAssociatedObject(alert, &kAt, [NSValue valueWithCGRect:s], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CGSize z = alert.bounds.size, all = room.bounds.size; UIEdgeInsets safe = room.window.safeAreaInsets;
    CGRect g = [glass.superview convertRect:glass.frame toView:alert];
    CGFloat x0 = alert.center.x - z.width / 2, y0 = alert.center.y - z.height / 2, h = g.size.height;
    CGFloat low = MAX(safe.top, 20) + 4, high = all.height - MAX(safe.bottom, 8) - 4;
    BOOL above = CGRectGetMinY(s) - kArrow - h >= low, below = CGRectGetMaxY(s) + kArrow + h <= high;
    CGFloat y = above ? CGRectGetMinY(s) - kArrow - h : below ? CGRectGetMaxY(s) + kArrow : MIN(MAX(CGRectGetMidY(s) - h / 2, low), high - h);
    CGFloat mid = CGRectGetMidX(s), x = MIN(MAX(mid - g.size.width / 2, kOutside), all.width - kOutside - g.size.width);
    CGAffineTransform t = CGAffineTransformMakeTranslation(x - g.origin.x - x0, y - g.origin.y - y0);
    if (fabs(t.tx - alert.transform.tx) > .2 || fabs(t.ty - alert.transform.ty) > .2) alert.transform = t;
    BOOL point = above || below;
    if (!tip) {
        tip = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
        ((RGGlassView *)tip).solid = YES; ((RGGlassView *)tip).edgeless = YES;
        objc_setAssociatedObject(alert, &kPointKey, tip, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (tip.superview != panel) [panel insertSubview:tip aboveSubview:glass];
    if (tip.hidden != !point) tip.hidden = !point;
    CGFloat ax = MIN(MAX(mid - x, kCorner + kArrowWide / 2), g.size.width - kCorner - kArrowWide / 2);
    CGRect f = CGRectMake(glass.frame.origin.x + ax - kArrowWide / 2, above ? CGRectGetMaxY(glass.frame) : glass.frame.origin.y - kArrow, kArrowWide, kArrow);
    if (!CGRectEqualToRect(tip.frame, f)) {
        tip.frame = f; [tip layoutIfNeeded];
        UIBezierPath *p = [UIBezierPath new];   // points down: out of the edge in a curve, a round tip
        [p moveToPoint:CGPointMake(0, 0)];
        [p addCurveToPoint:CGPointMake(8, 5) controlPoint1:CGPointMake(3.5, 0) controlPoint2:CGPointMake(5.5, 2.2)];
        [p addLineToPoint:CGPointMake(kArrowWide / 2 - 2, kArrow - 1)];
        [p addQuadCurveToPoint:CGPointMake(kArrowWide / 2 + 2, kArrow - 1) controlPoint:CGPointMake(kArrowWide / 2, kArrow + 1)];
        [p addLineToPoint:CGPointMake(kArrowWide - 8, 5)];
        [p addCurveToPoint:CGPointMake(kArrowWide, 0) controlPoint1:CGPointMake(kArrowWide - 5.5, 2.2) controlPoint2:CGPointMake(kArrowWide - 3.5, 0)];
        [p closePath];
        if (!above) { [p applyTransform:CGAffineTransformMakeScale(1, -1)]; [p applyTransform:CGAffineTransformMakeTranslation(0, kArrow)]; }
        CAShapeLayer *m = [CAShapeLayer layer]; m.path = p.CGPath; tip.layer.mask = m;
    }
}

// Grows out of what was tapped, and goes back into it.
static void Grow(UIView *alert, BOOL opens, void (^done)(BOOL)) {
    CALayer *l = alert.layer;
    NSValue *v = nil;
    UIView *tip = objc_getAssociatedObject(alert, &kPointKey);
    CGPoint p = CGPointZero;   // the tip, from the middle of the view
    if (tip && !tip.hidden) { CGRect f = [tip.superview convertRect:tip.frame toView:alert]; p = CGPointMake(CGRectGetMidX(f) - alert.bounds.size.width / 2, (f.origin.y > 20 ? CGRectGetMaxY(f) : f.origin.y) - alert.bounds.size.height / 2); }
    CATransform3D full = l.transform, small = CATransform3DTranslate(full, p.x, p.y, 0);
    CGFloat s = opens ? .3 : .6;
    small = CATransform3DTranslate(CATransform3DScale(small, s, s, 1), -p.x, -p.y, 0);
    v = [NSValue valueWithCATransform3D:small];
    CGFloat time = opens ? .35 : .2;
    BOOL bar = OverBar(ControllerOf(alert));   // that one only fades, in a fifth of a second
    if (!bar && !UIAccessibilityIsReduceMotionEnabled()) {
        CABasicAnimation *a;
        if (opens) { CASpringAnimation *k = [CASpringAnimation animationWithKeyPath:@"transform"]; k.mass = 1; k.stiffness = 420; k.damping = 34; k.duration = k.settlingDuration; k.fromValue = v; a = k; }
        else { a = [CABasicAnimation animationWithKeyPath:@"transform"]; a.toValue = v; a.duration = time; a.fillMode = kCAFillModeForwards; a.removedOnCompletion = NO; a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn]; }
        [l addAnimation:a forKey:@"RGBubble"];
    }
    CABasicAnimation *o = [CABasicAnimation animationWithKeyPath:@"opacity"];
    o.fromValue = @(opens ? 0 : 1); o.toValue = @(opens ? 1 : 0); o.duration = opens && !bar ? .15 : .2;
    if (!opens) { o.fillMode = kCAFillModeForwards; o.removedOnCompletion = NO; }
    [l addAnimation:o forKey:@"RGBubbleFade"];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(time * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (done) done(YES); });
}

static void DressAlert(UIView *alert) {
    if (!On() || !alert.window) return;
    NSMutableArray<UIView *> *groups = [NSMutableArray new];
    Collect(alert, nil, @"_UIAlertControllerInterfaceActionGroupView", 3, groups);
    UIView *panel = groups.firstObject.superview;
    NSMutableArray<UIView *> *backs = [NSMutableArray new];
    CGRect all = CGRectNull;
    for (UIView *g in groups) {
        if (g.superview != panel) return;   // built differently: iOS's own look
        UIView *back = nil;
        for (UIView *k in g.subviews) if ([NSStringFromClass(k.class) containsString:@"KnockoutBackdrop"]) back = k;
        if (!back) return;
        [backs addObject:back];
        if (!g.hidden && g.bounds.size.height > 1) all = CGRectUnion(all, g.frame);
    }
    if (!panel || CGRectIsNull(all) || all.size.width < 120 || all.size.height < 30) return;
    [UIView performWithoutAnimation:^{
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        for (UIView *b in backs) if (!b.hidden) b.hidden = YES;
        RGGlassView *glass = objc_getAssociatedObject(alert, &kGlassKey);
        if (!glass) {
            glass = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
            glass.corner = kCorner;
            glass.solid = YES;
            objc_setAssociatedObject(alert, &kGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (glass.superview != panel) [panel insertSubview:glass atIndex:0]; else if (panel.subviews.firstObject != glass) [panel sendSubviewToBack:glass];
        NSMutableArray<UIView *> *rows = [NSMutableArray new];
        Class row = NSClassFromString(@"UIInterfaceActionRepresentationView");
        for (UIView *g in groups) {
            NSUInteger from = rows.count;
            Collect(g, row, nil, 8, rows);
            for (NSUInteger i = from; i < rows.count; i++) DressRow(rows[i], g);
            NSMutableArray<UIView *> *lines = [NSMutableArray new];
            Collect(g, nil, @"_UIInterfaceActionVibrantSeparatorView", 8, lines);
            // iOS shows them again whenever a finger lets go, for one frame: an empty mask stays.
            for (UIView *l in lines) { if (l.alpha > 0) l.alpha = 0; if (!l.layer.mask) l.layer.mask = [CALayer layer]; }
            NSMutableArray<UIView *> *fields = [NSMutableArray new];
            Collect(g, nil, @"_UIAlertControllerTextFieldView", 10, fields);
            for (UIView *t in fields) DressField(t);
        }
        CGRect f = all;
        if (rows.count) {
            f.size.height += kBelow;   // the space under the last button
            CGFloat top = CGFLOAT_MAX;   // and over the first one, where no text is above it (4 points instead of 16 up to 0.3.12)
            for (UIView *v in rows) if (!v.hidden && v.bounds.size.height > 1) top = MIN(top, [v convertRect:v.bounds toView:panel].origin.y);
            if (top < CGRectGetMinY(all) + 3) { f.origin.y -= kBelow; f.size.height += kBelow; }
        }
        if (!CGRectEqualToRect(glass.frame, f)) { glass.frame = f; [glass layoutIfNeeded]; }
        Aim(alert, glass, panel);
        BOOL middle = Bubble(ControllerOf(alert)), bar = OverBar(ControllerOf(alert));   // the words over the choices: in the middle and black there
        for (NSString *k in @[ @"_titleLabel", @"_messageLabel", @"_detailMessageLabel" ]) {
            UILabel *l = Value(alert, k);
            if (![l isKindOfClass:UILabel.class] || !l.superview) continue;
            if (middle) { NSTextAlignment how = bar ? NSTextAlignmentNatural : NSTextAlignmentCenter; if (l.textAlignment != how) l.textAlignment = how; if (![l.textColor isEqual:UIColor.labelColor]) l.textColor = UIColor.labelColor; }
            else if (l.textAlignment == NSTextAlignmentCenter) l.textAlignment = NSTextAlignmentNatural;
            // iOS works out how high the text is for a narrower pop-up, and leaves room for one line more.
            CGFloat w = l.bounds.size.width;
            int tries = [objc_getAssociatedObject(l, &kTriesKey) intValue];
            if (w > 100 && fabs(l.preferredMaxLayoutWidth - w) > 1 && tries < 4) {
                objc_setAssociatedObject(l, &kTriesKey, @(tries + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                l.preferredMaxLayoutWidth = w;
                [l invalidateIntrinsicContentSize];
            }
        }
        NoOtherEdge(alert.layer, 7);
        [CATransaction commit];
    }];
}

NSString *RGAlertNote(UIView *alert) {   // for the diagnostics: no text, only sizes
    NSMutableString *o = [NSMutableString stringWithString:@"  texts:"];
    for (NSString *k in @[ @"_titleLabel", @"_messageLabel" ]) {
        UILabel *l = Value(alert, k);
        if (![l isKindOfClass:UILabel.class] || !l.superview) continue;
        CGRect r = [l convertRect:l.bounds toView:alert];
        [o appendFormat:@" %@ {%.1f %.1f %.1f %.1f} font %.1f line %.1f for width %.1f needs %.1f;", k, r.origin.x, r.origin.y, r.size.width, r.size.height, l.font.pointSize, l.font.lineHeight, l.preferredMaxLayoutWidth, [l sizeThatFits:CGSizeMake(l.bounds.size.width, 9999)].height];
    }
    NSMutableArray<UIView *> *views = [NSMutableArray new];
    Collect(alert, nil, @"_UIAlertControllerActionView", 14, views);
    for (UIView *v in views) {
        UILabel *l = Value(v, @"_label");
        if (![l isKindOfClass:UILabel.class]) { [o appendFormat:@"\n  button without a label"]; continue; }
        UIAlertAction *a = [v respondsToSelector:@selector(action)] ? [(RGActionView *)v action] : nil;
        NSString *(^name)(UIColor *) = ^NSString *(UIColor *c) {
            CGFloat q[4];
            return c && [[c resolvedColorWithTraitCollection:v.traitCollection] getRed:q green:q + 1 blue:q + 2 alpha:q + 3] ? [NSString stringWithFormat:@"%.2f,%.2f,%.2f,%.2f", q[0], q[1], q[2], q[3]] : @"-";
        };
        [o appendFormat:@"\n  button %@ style %d on %d own %@ text %@ tint %@ follows %d filter %@", NSStringFromClass(a.class), (int)a.style, a.enabled, name(Own(a)), name(l.textColor), name(l.tintColor), [l respondsToSelector:@selector(_textColorFollowsTintColor)] && [l _textColorFollowsTintColor], l.layer.compositingFilter];
    }
    return o;
}

static void Watch(void) {   // before each frame while a pop-up is there: iOS colours the buttons anew when touched
    CFRunLoopObserverRef o = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting, true, 1000006, ^(CFRunLoopObserverRef ob, CFRunLoopActivity a) {
        if (!gAlerts.count) return;
        for (UIView *v in gAlerts.allObjects) if (v.window) Safe(^{ DressAlert(v); });
    });
    CFRunLoopAddObserver(CFRunLoopGetMain(), o, kCFRunLoopCommonModes);
    CFRelease(o);
}

%group Panel
%hook _UIAlertControllerPhoneTVMacView
- (void)layoutSubviews {
    %orig;
    UIView *me = (UIView *)self;
    if (!gAlerts) gAlerts = [NSHashTable weakObjectsHashTable];
    [gAlerts addObject:me];
    Safe(^{ DressAlert(me); });
}
%end
%hook _UIInterfaceActionCustomViewRepresentationView
- (void)setHighlighted:(BOOL)h {
    %orig;
    UIView *me = (UIView *)self;
    Safe(^{ Press(me); });
}
%end
%end

// --------------------------------------------------------------- numbers ---

static CGFloat Wide(void) { CGSize z = UIScreen.mainScreen.bounds.size; return MIN(kWide, MIN(z.width, z.height) - 32); }
static UIFont *Scaled(CGFloat size, UIFontWeight w, UIFontTextStyle s) { return [[UIFontMetrics metricsForTextStyle:s] scaledFontForFont:[UIFont systemFontOfSize:size weight:w]]; }
static UIFont *Button(void) { return Scaled(17, UIFontWeightSemibold, UIFontTextStyleBody); }

%group AlertNumbers
%hook UIAlertControllerVisualStyleAlert
- (double)maximumWidth { return On() ? Wide() : %orig; }
- (double)marginAboveTitleLabelFirstBaseline { return On() ? 37.5 : %orig; }
- (double)marginAboveMessageLabelFirstBaseline { return On() ? 26.5 : %orig; }
- (double)marginBelowLastLabelLastBaseline { return On() ? 23.5 - kGap / 2 : %orig; }
- (id)messageLabelFont { return On() ? Scaled(15, UIFontWeightRegular, UIFontTextStyleSubheadline) : %orig; }
- (id)messageLabelColor { return On() ? UIColor.secondaryLabelColor : %orig; }
%end
%end

static BOOL Without(id style, NSString *what) {
    id has = Value(Value(style, @"descriptor"), what);
    return [has respondsToSelector:@selector(boolValue)] && ![has boolValue];
}

// A sheet with only one text: it reads like a message, not like a title.
static BOOL OnlyTitle(id style) { return Without(style, @"hasMessage"); }

%group SheetNumbers
%hook UIAlertControllerVisualStyleActionSheet
- (UIEdgeInsets)contentInsetsForContainerView:(UIView *)v {
    UIEdgeInsets i = %orig;
    if (!On()) return i;
    CGFloat w = v.bounds.size.width;
    CGFloat wide = Bubble(gLast) ? Narrow(gLast) : Wide();
    if (w > wide && w < 500) i.left = i.right = MAX(i.left, (w - wide) / 2);
    i.bottom += kBelow;   // the panel goes on under the last button
    return i;
}
- (double)_spacingBetweenDismissButtonAndContent { return On() ? 0 : %orig; }
- (double)marginAboveTitleLabelFirstBaseline { return On() ? 37.5 : %orig; }
- (double)marginAboveMessageLabelFirstBaseline { return On() ? 26.5 : %orig; }
- (double)marginBelowLastLabelLastBaseline { return On() ? 23.5 - kGap / 2 : %orig; }
- (id)titleLabelFont { return !On() ? %orig : OnlyTitle(self) && Bubble(gLast) && OverBar(gLast) ? Scaled(17, UIFontWeightRegular, UIFontTextStyleBody) : OnlyTitle(self) ? Scaled(15, UIFontWeightRegular, UIFontTextStyleSubheadline) : Scaled(17, UIFontWeightSemibold, UIFontTextStyleHeadline); }
- (id)messageLabelFont { return !On() ? %orig : Bubble(gLast) && OverBar(gLast) ? Scaled(17, UIFontWeightRegular, UIFontTextStyleBody) : Scaled(15, UIFontWeightRegular, UIFontTextStyleSubheadline); }
- (id)titleLabelColor { return !On() ? %orig : OnlyTitle(self) ? UIColor.secondaryLabelColor : UIColor.labelColor; }
- (id)messageLabelColor { return On() ? UIColor.secondaryLabelColor : %orig; }
- (id)vibrancyEffectForTitleAndMessageLabel { return On() ? nil : %orig; }
%end
%end

%group Bubbles
%hook UIApplication
- (void)sendEvent:(UIEvent *)e {
    if (e.type == UIEventTypeTouches) for (UITouch *t in e.allTouches) if (t.phase == UITouchPhaseEnded && t.view) { gFrom = t.view; gPoint = [t.window convertPoint:[t locationInView:nil] toWindow:nil]; gWhen = CACurrentMediaTime(); }
    %orig;
}
%end
%hook UIAlertController
+ (instancetype)alertControllerWithTitle:(NSString *)t message:(NSString *)m preferredStyle:(UIAlertControllerStyle)s {
    UIAlertController *c = %orig;
    if (s == UIAlertControllerStyleActionSheet) gLast = c;
    return c;
}
- (void)viewWillAppear:(BOOL)a { if (self.preferredStyle == UIAlertControllerStyleActionSheet) gLast = self; %orig; }
- (void)viewDidDisappear:(BOOL)a { %orig; objc_setAssociatedObject(self, &kBubbleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); objc_setAssociatedObject(self, &kBarKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }   // the app may show it again, from elsewhere
%end
%hook UIAlertControllerVisualStyleActionSheet
- (BOOL)hideCancelAction:(id)a inAlertController:(UIAlertController *)c {
    BOOL hide = %orig;
    @try { if (!hide && [c isKindOfClass:UIAlertController.class] && Bubble(c)) return YES; } @catch (NSException *e) {}
    return hide;
}
- (void)animateAlertControllerView:(UIView *)v ofAlertController:(UIAlertController *)c forPresentation:(BOOL)opens inContainerView:(UIView *)in descendantOfContainerView:(UIView *)down duration:(double)d completionBlock:(void (^)(BOOL))done {
    BOOL ours = NO;
    @try {
        ours = [c isKindOfClass:UIAlertController.class] && Bubble(c) && Named(v, @"_UIAlertControllerPhoneTVMacView") && v.window;
        if (ours) { if (opens) { [in layoutIfNeeded]; DressAlert(v); } ours = OverBar(c) || objc_getAssociatedObject(v, &kPointKey) != nil; }
    } @catch (NSException *e) { ours = NO; }
    if (ours) Grow(v, opens, done); else %orig;
}
%end
%end
%group BubbleDim
%hook UIAlertControllerVisualStyle
- (id)dimmingViewForAlertController:(UIAlertController *)c {
    UIView *v = %orig;
    @try { if ([v isKindOfClass:UIView.class] && [c isKindOfClass:UIAlertController.class] && Bubble(c)) v.backgroundColor = UIColor.clearColor; } @catch (NSException *e) {}
    return v;
}
%end
%end

static BOOL Ours(id style) {   // not the TV's, the car's, or an app's own
    static Class alert, sheet;
    if (!alert) { alert = NSClassFromString(@"UIAlertControllerVisualStyleAlert"); sheet = NSClassFromString(@"UIAlertControllerVisualStyleActionSheet"); }
    return On() && ([style isMemberOfClass:alert] || [style isMemberOfClass:sheet]);
}

%group Insets
%hook UIAlertControllerVisualStyle
- (double)_labelHorizontalInsets { return Ours(self) ? kText : %orig; }
%end
%end

// iOS makes the margins bigger by how much bigger the text is than its own small one: 26.5 became 38
// (0.2.10). So the finished numbers are given instead, growing only with the text size in Settings.
static CGFloat Grown(CGFloat v) { return [[UIFontMetrics metricsForTextStyle:UIFontTextStyleBody] scaledValueForValue:v]; }

%group Margins
%hook UIAlertControllerVisualStyle
- (double)_scaledMarginAboveTitleLabelFirstBaselineInAlertControllerView:(id)v titleText:(id)t { return Ours(self) ? Grown(37.5) : %orig; }
- (double)_scaledMarginAboveMessageLabelFirstBaseline { return Ours(self) ? Grown(Without(self, @"hasTitle") ? 37.5 : 26.5) : %orig; }
- (double)_scaledMarginBelowTitleLabelLastBaseline { return Ours(self) ? Grown(23.5 - kGap / 2) : %orig; }
- (double)_scaledMarginBelowMessageLabelLastBaseline { return Ours(self) ? Grown(23.5 - kGap / 2) : %orig; }
- (double)_scaledMarginBelowLastLabelLastBaseline { return Ours(self) ? Grown(23.5 - kGap / 2) : %orig; }
%end
%end

// The colour of a button's words, where iOS decides it. A finger on it and greyed out: as iOS says.
%group Colours
%hook UIInterfaceActionConcreteVisualStyle_iOS
- (id)actionTitleLabelColorForViewState:(id)state {
    UIColor *c = %orig;
    static Class alert, sheet;
    if (!alert) { alert = NSClassFromString(@"UIInterfaceActionConcreteVisualStyle_iOSAlert"); sheet = NSClassFromString(@"UIInterfaceActionConcreteVisualStyle_iOSSheet"); }
    if (!On() || !([(NSObject *)self isMemberOfClass:alert] || [(NSObject *)self isMemberOfClass:sheet])) return c;
    UIColor *tint = Value(state, @"tintColor");
    return c && [tint isKindOfClass:UIColor.class] && Alike(c, tint, UITraitCollection.currentTraitCollection) ? UIColor.labelColor : c;
}
%end
%end

// What iOS puts behind a button when a finger comes down, and under Cancel, is square. It was seen for one
// frame before it was hidden (0.2.10 to 0.2.14): an empty mask from the start, so nothing of it ever shows.
static UIView *Unseen(UIView *v) {
    if (On() && [v isKindOfClass:UIView.class] && !v.layer.mask) v.layer.mask = [CALayer layer];
    return v;
}

%group AlertButtons
%hook UIInterfaceActionConcreteVisualStyle_iOSAlert
- (id)newActionBackgroundViewForViewState:(id)state { return Unseen(%orig); }
- (CGSize)minimumActionContentSize { CGSize z = %orig; if (On()) z.height = MAX(z.height, kRow); return z; }
- (id)_regularActionFont { return On() ? Button() : %orig; }
- (id)_preferredActionFont { return On() ? Button() : %orig; }
%end
%end

%group SheetButtons
%hook UIInterfaceActionConcreteVisualStyle_iOSSheet
- (id)newActionBackgroundViewForViewState:(id)state { return Unseen(%orig); }
- (id)_regularActionFont { return !On() ? %orig : OverBar(gLast) ? Scaled(17, UIFontWeightMedium, UIFontTextStyleBody) : Button(); }
- (id)_preferredActionFont { return !On() ? %orig : OverBar(gLast) ? Scaled(17, UIFontWeightMedium, UIFontTextStyleBody) : Button(); }
%end
%end

// Only what a class has itself: hooking something it inherits would change the other styles too.
static BOOL Owns(NSString *name, NSArray<NSString *> *wanted) {
    Class c = NSClassFromString(name);
    if (!c) return NO;
    unsigned n = 0; Method *m = class_copyMethodList(c, &n);
    NSMutableSet *has = [NSMutableSet new];
    for (unsigned i = 0; i < n; i++) [has addObject:NSStringFromSelector(method_getName(m[i]))];
    free(m);
    for (NSString *w in wanted) if (![has containsObject:w]) return NO;
    return YES;
}

// Called while the app is loading: nothing here may ask UIKit anything.
void RGStartAlerts(void) {
    if (!Owns(@"_UIAlertControllerPhoneTVMacView", @[]) || !Owns(@"_UIInterfaceActionCustomViewRepresentationView", @[ @"setHighlighted:" ])) return;
    %init(Panel);
    Watch();
    NSArray *margins = @[ @"marginAboveTitleLabelFirstBaseline", @"marginAboveMessageLabelFirstBaseline", @"marginBelowLastLabelLastBaseline", @"messageLabelFont", @"messageLabelColor" ];
    if (Owns(@"UIAlertControllerVisualStyleAlert", [margins arrayByAddingObject:@"maximumWidth"])) %init(AlertNumbers);
    if (Owns(@"UIAlertControllerVisualStyleActionSheet", [margins arrayByAddingObjectsFromArray:@[ @"contentInsetsForContainerView:", @"_spacingBetweenDismissButtonAndContent", @"titleLabelFont", @"titleLabelColor", @"vibrancyEffectForTitleAndMessageLabel" ]])) %init(SheetNumbers);
    if (Owns(@"UIAlertControllerVisualStyle", @[ @"_labelHorizontalInsets" ])) %init(Insets);
    if (Owns(@"UIAlertControllerVisualStyle", @[ @"_scaledMarginAboveTitleLabelFirstBaselineInAlertControllerView:titleText:", @"_scaledMarginAboveMessageLabelFirstBaseline", @"_scaledMarginBelowTitleLabelLastBaseline", @"_scaledMarginBelowMessageLabelLastBaseline", @"_scaledMarginBelowLastLabelLastBaseline" ])) %init(Margins);
    if (Owns(@"UIInterfaceActionConcreteVisualStyle_iOS", @[ @"actionTitleLabelColorForViewState:" ])) %init(Colours);
    if (Owns(@"UIInterfaceActionConcreteVisualStyle_iOSAlert", @[ @"minimumActionContentSize", @"_regularActionFont", @"_preferredActionFont", @"newActionBackgroundViewForViewState:" ])) %init(AlertButtons);
    if (Owns(@"UIInterfaceActionConcreteVisualStyle_iOSSheet", @[ @"_regularActionFont", @"_preferredActionFont", @"newActionBackgroundViewForViewState:" ])) %init(SheetButtons);
    if (Owns(@"UIAlertControllerVisualStyleActionSheet", @[ @"contentInsetsForContainerView:", @"hideCancelAction:inAlertController:", @"animateAlertControllerView:ofAlertController:forPresentation:inContainerView:descendantOfContainerView:duration:completionBlock:" ])
        && Owns(@"UIAlertControllerVisualStyle", @[ @"dimmingViewForAlertController:" ])) { %init(Bubbles); %init(BubbleDim); }
}
