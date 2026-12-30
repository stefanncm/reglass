// The Home Screen's own pop-ups and pages, as measured on iOS 27.0.1: questions like "Remove App?", + and Done while
// editing, the page with the widgets, and pages of other tweaks that slide up (App Data).
// All of it is iOS's own; only what is drawn changes. Runs in SpringBoard.
#import "RGShared.h"
#import <objc/runtime.h>
#import <objc/message.h>

static NSString *sHooks = @"", *sFailed = @"-";
#define TRY(...) @try { __VA_ARGS__; } @catch (NSException *e) { sFailed = [NSString stringWithFormat:@"%@ %@", e.name, e.reason]; }

static id Of(id o, NSString *key) { @try { return [o valueForKey:key]; } @catch (NSException *e) { return nil; } }
static UIView *ViewIn(id o, NSString *key) { id v = Of(o, key); return [v isKindOfClass:UIView.class] ? v : nil; }
static BOOL On(void) { return RG.enabled && RG.sheets; }
static void Counted(void) { static BOOL once; if (!once) { once = YES; RGGuardHomePart(); } }
static void OutOfSight(UIView *v) {   // it still takes the touches
    if (v.layer.mask) return;
    CALayer *m = [CALayer layer]; m.name = @"RGHide"; v.layer.mask = m;
}

// MARK: questions

// iOS 17 puts "Delete App" first, iOS 27 "Remove from Home Screen". Only that pair: a red button followed by a plain one.
static void Order(void) {
    Class c = UIAlertController.class; SEL s = @selector(addAction:), clear = NSSelectorFromString(@"_removeAllActions");
    Method m = class_getInstanceMethod(c, s);
    if (!m || ![c instancesRespondToSelector:clear]) return;
    void (*before)(id, SEL, id) = (void *)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(UIAlertController *me, UIAlertAction *a) {
        before(me, s, a);
        TRY({
            NSArray<UIAlertAction *> *all = me.actions;
            if (!RG.enabled || !RG.alerts || me.preferredStyle != UIAlertControllerStyleAlert || me.preferredAction || me.isViewLoaded || all.count != 2) return;
            if (all[0].style != UIAlertActionStyleDestructive || all[1].style != UIAlertActionStyleDefault) return;
            ((void (*)(id, SEL))objc_msgSend)(me, clear);
            before(me, s, all[1]); before(me, s, all[0]);
        });
    }));
    sHooks = [sHooks stringByAppendingString:@"order "];
}

// MARK: + and Done

// Round, as wished (the plates of iOS are flat capsules): a sign on glass, or on a colour for the one that finishes.
// Used by the Customise page of the wallpaper as well, so that all of them have the same size.
static char kPill;
void RGRoundSign(UIView *b, NSString *sign, UIColor *fill) {
    if (![b isKindOfClass:UIButton.class] || b.bounds.size.width < 30 || b.bounds.size.height < 18) return;
    UIView *box = objc_getAssociatedObject(b, &kPill);
    if (!box) {
        box = [UIView new];
        box.userInteractionEnabled = NO; box.isAccessibilityElement = NO; box.accessibilityElementsHidden = YES;
        box.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        UIImageView *i = [UIImageView new];
        i.contentMode = UIViewContentModeCenter; i.tintColor = UIColor.whiteColor;
        [box addSubview:[[RGGlassView alloc] initWithStyle:RGStyleGlass]]; [box addSubview:i];
        objc_setAssociatedObject(b, &kPill, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGRect r = CGRectZero;   // iOS's plate: the button is larger, for the finger
    for (NSString *k in @[ @"backgroundColorView", @"materialView", @"backgroundView" ]) {
        UIView *v = ViewIn(b, k);
        if (v.superview && v.bounds.size.height > 18 && (CGRectIsEmpty(r) || v.bounds.size.height < r.size.height - .5)) r = [v.superview convertRect:v.frame toView:b];
    }
    if (CGRectIsEmpty(r)) r = b.bounds;
    CGSize z = UIScreen.mainScreen.bounds.size;
    CGFloat d = MAX(z.width, z.height) / MAX(1, MIN(z.width, z.height)) > 1.9 ? 40 : 30;   // no room above them on a phone with a Home button
    r = CGRectMake(CGRectGetMidX(r) - d / 2, CGRectGetMidY(r) - d / 2, d, d);
    [UIView performWithoutAnimation:^{
        for (UIView *k in b.subviews) if (k != box) OutOfSight(k);
        if (b.clipsToBounds) b.clipsToBounds = NO;
        if (box.superview != b) [b addSubview:box]; else if (b.subviews.lastObject != box) [b bringSubviewToFront:box];
        RGGlassView *g = (RGGlassView *)box.subviews[0]; UIImageView *i = (UIImageView *)box.subviews[1];
        if (g.fill != fill && ![g.fill isEqual:fill]) g.fill = fill;
        if (![box.layer.name isEqualToString:sign]) {
            box.layer.name = sign;
            i.image = [UIImage systemImageNamed:sign withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:d * .42 weight:UIImageSymbolWeightMedium]];
        }
        if (!CGRectEqualToRect(box.frame, r)) { box.frame = r; g.frame = i.frame = box.bounds; }
    }];
}
UIColor *RGFinishBlue(void) { return [UIColor.systemBlueColor resolvedColorWithTraitCollection:[UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleDark]]; }

static void Pill(UIButton *b) {
    if (!On() || ![b isKindOfClass:UIButton.class]) return;
    BOOL plus = [NSStringFromClass(b.class) containsString:@"WidgetButton"];
    if (!objc_getAssociatedObject(b, &kPill)) Counted();
    if (plus) RGIconsMenu(b);
    RGRoundSign(b, plus ? @"paintbrush.fill" : @"checkmark", plus ? nil : RGFinishBlue());
}

// MARK: the page with the widgets

static char kShade, kField, kCross;

// Almost no colour of the Home Screen comes through any more.
static void Shade(UIViewController *c) {
    UIView *back = ViewIn(c, @"backgroundView") ?: ViewIn(c, @"externalBackgroundView");
    if (!back.superview || back.bounds.size.width < 200) return;
    UIView *s = objc_getAssociatedObject(back, &kShade);
    if (!s) {
        Counted();
        s = [UIView new]; s.userInteractionEnabled = NO;
        s.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) { return t.userInterfaceStyle == UIUserInterfaceStyleDark ? [UIColor colorWithWhite:.115 alpha:.9] : [UIColor colorWithWhite:.96 alpha:.85]; }];
        s.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        objc_setAssociatedObject(back, &kShade, s, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (s.superview != back) { s.frame = back.bounds; [back addSubview:s]; }
    if (@available(iOS 15.0, *)) { UISheetPresentationController *p = c.sheetPresentationController; if (p && p.preferredCornerRadius != 38) p.preferredCornerRadius = 38; }
}

// The search field: a capsule of glass that floats, without a bar behind it.
static void Field(UIViewController *c) {
    id search = Of(c, @"searchController") ?: Of(c, @"externalSearchController");
    UIView *bar = ViewIn(search, @"searchBarBackgroundView"), *fill = ViewIn(search, @"searchBarTextFieldBackgroundView");
    UISearchBar *b = (UISearchBar *)ViewIn(search, @"searchBar");
    UITextField *f = [b isKindOfClass:UISearchBar.class] ? b.searchTextField : nil;
    if (!f.superview || f.bounds.size.width < 150 || f.bounds.size.height < 28) return;
    RGGlassView *g = objc_getAssociatedObject(f, &kField);
    if (!g) {
        Counted();
        g = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
        objc_setAssociatedObject(f, &kField, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // As large as iOS's own field, which can be taller than the text in it.
    CGRect r = fill.superview && fill.bounds.size.height >= f.bounds.size.height - 1 && fill.bounds.size.height < 70 && fill.bounds.size.width > 150 ? [fill.superview convertRect:fill.frame toView:f] : f.bounds;
    [UIView performWithoutAnimation:^{
        if (bar) OutOfSight(bar);
        if (fill) OutOfSight(fill);
        if (g.superview != f) [f insertSubview:g atIndex:0]; else if (f.subviews.firstObject != g) [f sendSubviewToBack:g];
        if (!CGRectEqualToRect(g.frame, r)) g.frame = r;
    }];
}

static void Detail(UIViewController *c) {
    UIButton *x = (UIButton *)ViewIn(c, @"closeButton");
    if ([x isKindOfClass:UIButton.class] && x.superview && x.bounds.size.width > 14) {   // a cross without a circle
        UIImageView *i = objc_getAssociatedObject(x, &kCross);
        if (!i) {
            i = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"xmark" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightRegular]]];
            i.contentMode = UIViewContentModeCenter; i.tintColor = UIColor.labelColor; i.userInteractionEnabled = NO;
            objc_setAssociatedObject(x, &kCross, i, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        for (UIView *k in x.subviews) if (k != i) OutOfSight(k);
        if (i.superview != x) [x addSubview:i];
        CGPoint p = CGPointMake(CGRectGetMidX(x.bounds), CGRectGetMidY(x.bounds));
        i.bounds = CGRectMake(0, 0, 30, 30); i.center = p;
    }
}

static void Capsule(UIView *b) {   // "Add Widget"
    if (!On() || b.bounds.size.height < 20) return;
    CGFloat r = b.bounds.size.height / 2;
    for (UIView *k in @[ b, ViewIn(b, @"backgroundView") ?: b, ViewIn(b, @"highlightView") ?: b ]) if (fabs(k.layer.cornerRadius - r) > .1) k.layer.cornerRadius = r;
}

// MARK: start

void RGStartHomePops(void) {
    if (RG.alerts) { RGStartAlerts(); Order(); sHooks = [sHooks stringByAppendingString:@"alerts "]; }
    if (!RG.sheets) return;
    for (NSString *n in @[ @"SBHEditingDoneButton", @"SBHEditingWidgetButton" ]) if (RGAfter(n, @"layoutSubviews", ^(UIButton *b) { TRY(Pill(b)); })) sHooks = [sHooks stringByAppendingFormat:@"%@ ", n];
    if (RGAfter(@"SBHAddWidgetSheetViewController", @"viewDidLayoutSubviews", ^(UIViewController *c) { if (On()) { TRY(Shade(c)); TRY(Field(c)); } })) sHooks = [sHooks stringByAppendingString:@"widgets "];
    if (RGAfter(@"SBHAddWidgetDetailSheetViewController", @"viewDidLayoutSubviews", ^(UIViewController *c) { if (On()) { TRY(Shade(c)); TRY(Detail(c)); } })) sHooks = [sHooks stringByAppendingString:@"widget "];
    if (RGAfter(@"SBHAddWidgetButton", @"layoutSubviews", ^(UIView *b) { TRY(Capsule(b)); })) sHooks = [sHooks stringByAppendingString:@"add "];
    RGStartSheets();
}

NSString *RGHomePopsNote(void) { return [NSString stringWithFormat:@"pop-ups %@ error %@", sHooks, sFailed]; }
