// Reglass, Phase 2: the menu for selected text (Cut, Copy, Paste...), as in iOS 27: one glass capsule with short
// lines between the words, and an arrow that opens everything as a normal menu instead of turning pages.
//
// iOS's bar stays: its words, their places, their touches, and its protected Paste. The big menu hands what is
// chosen back to the bar, which then does exactly what it does when the word itself is tapped; only Paste goes in
// as iOS's own command, because iOS wants to see the finger on its own button. If the big menu doesn't open, the
// arrow turns pages again, as iOS 17 does it.
#import "RGShared.h"
#import <objc/runtime.h>
#import <objc/message.h>

static const CGFloat kBarH = 44, kPadX = 5, kLineH = 18, kCircleGap = 4;   // iOS 27.0.1
static NSString * const kDeleteID = @"com.stefanncm.reglass.delete";

static char kGlassKey, kLineKey, kCircleKey, kAwayKey;
static NSHashTable<UIView *> *gBars;
static int gShown, gChosen;     // for the diagnostics
static BOOL gGaveUp;            // the big menu didn't open in this app
static __weak UIView *gLast;

static BOOL On(void) { return RG.enabled && RG.appOn && RG.textMenu; }
static BOOL Named(UIView *v, NSString *n) { return [NSStringFromClass(v.class) isEqualToString:n]; }
static void Safe(void (^work)(void)) { RGGuardWorking(); @try { work(); } @catch (NSException *e) { NSLog(@"[Reglass] %@", e); } }
static id Get(id o, NSString *key) {
    @try { return [o respondsToSelector:NSSelectorFromString(key)] ? [o valueForKey:key] : nil; } @catch (NSException *e) { return nil; }
}
static void Set(id o, NSString *key, NSInteger v) {   // from iOS 16 on
    @try { if ([o respondsToSelector:NSSelectorFromString(key)]) [o setValue:@(v) forKey:key]; } @catch (NSException *e) {}
}
static UIView *ViewOf(id o, NSString *key) { id v = Get(o, key); return [v isKindOfClass:UIView.class] ? v : nil; }

// ------------------------------------------------------------ the capsule ---

static UIColor *Shade(CGFloat dark, CGFloat light) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) { return t.userInterfaceStyle == UIUserInterfaceStyleDark ? [UIColor colorWithWhite:1 alpha:dark] : [UIColor colorWithWhite:0 alpha:light]; }];
}

static UIView *Extra(UIView *in, const void *key, UIColor *colour) {   // a view of ours in one of iOS's; takes no touches
    UIView *v = objc_getAssociatedObject(in, key);
    if (!v) {
        v = [UIView new];
        v.userInteractionEnabled = NO;
        v.backgroundColor = colour;
        objc_setAssociatedObject(in, key, v, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return v;
}

static void Put(UIView *v, CGRect f) { if (!CGRectEqualToRect(v.frame, f)) v.frame = f; }

// GlassKit 27 draws a line around the whole invisible box the bar is in.
static void NoOtherEdge(CALayer *l, int depth) {
    for (CALayer *k in l.sublayers) {
        if ([k.name hasPrefix:@"GK27"]) { if (k.opacity > 0) k.opacity = 0; }
        else if (depth > 0) NoOtherEdge(k, depth - 1);
    }
}

// The words without the little pointer over or under them.
static CGRect Body(UIView *list, UIView *button) {
    CGFloat h = list.bounds.size.height;
    UIEdgeInsets i = UIEdgeInsetsZero;
    id v = Get(button, @"arrowEdgeInsets");
    if ([v isKindOfClass:NSValue.class] && !strncmp([v objCType], @encode(UIEdgeInsets), 13)) [v getValue:&i size:sizeof i];
    if (i.top < 0 || i.bottom < 0 || i.top + i.bottom > h / 2) i = UIEdgeInsetsZero;
    return CGRectMake(0, i.top, 0, h - i.top - i.bottom);
}

static void Arrow(UIView *button, CGFloat middle, CGFloat d) {
    for (UIView *k in button.subviews) if ((Named(k, @"_UISystemBackgroundView") || [k isKindOfClass:UIVisualEffectView.class]) && !k.hidden) k.hidden = YES;
    UIView *c = Extra(button, &kCircleKey, Shade(.105, .06));
    if (c.superview != button) [button insertSubview:c atIndex:0];
    Put(c, CGRectMake(button.bounds.size.width / 2 - d / 2, middle - d / 2, d, d));
    if (c.layer.cornerRadius != d / 2) c.layer.cornerRadius = d / 2;
}

static void Dress(UIView *list) {
    if (!On() || !list.window) return;
    UIView *back = ViewOf(list, @"backgroundView"), *box = ViewOf(list, @"menuContainerView"), *rows = ViewOf(list, @"collectionView");
    UIView *left = ViewOf(list, @"leftButton"), *right = ViewOf(list, @"rightButton");
    // Only the bar: with very large text iOS shows a list instead, and that one stays its own.
    if (![back isKindOfClass:UIVisualEffectView.class] || !box || !rows || !left || !right || box.superview != left.superview || ![box isDescendantOfView:back]) return;
    if (box.bounds.size.width < 20 || list.bounds.size.height < 30 || list.bounds.size.height > 80) return;
    CGRect body = Body(list, right), at = [box.superview convertRect:box.frame toView:list];
    CGFloat h = MAX(kBarH, body.size.height), middle = CGRectGetMidY(body), d = h - 2 * kCircleGap;
    // An arrow makes room for its circle; it comes and goes with the arrow while pages turn.
    CGFloat a = left.hidden ? 0 : left.alpha, b = right.hidden ? 0 : right.alpha;
    CGFloat round = left.bounds.size.width / 2 + d / 2 + kCircleGap;
    CGFloat x0 = CGRectGetMinX(at) - kPadX - (round - kPadX) * a, x1 = CGRectGetMaxX(at) + kPadX + (round - kPadX) * b;
    CGRect f = CGRectMake(x0, middle - h / 2, x1 - x0, h);
    BOOL away = objc_getAssociatedObject(list, &kAwayKey) != nil;

    RGGlassView *g = objc_getAssociatedObject(list, &kGlassKey);
    if (!g) {
        g = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
        objc_setAssociatedObject(list, &kGlassKey, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (g.superview != list) [UIView performWithoutAnimation:^{ g.frame = f; [list insertSubview:g atIndex:0]; [g layoutIfNeeded]; }];
    else if (!CGRectEqualToRect(g.frame, f)) { g.frame = f; [g layoutIfNeeded]; }
    if (away) return;

    NSTimeInterval t = UIView.inheritedAnimationDuration;
    CALayer *m = [back.layer.mask.name isEqualToString:@"RGBar"] ? back.layer.mask : nil;
    CGRect shape = [list convertRect:f toView:back];
    [CATransaction begin];
    if (t > 0 && m) [CATransaction setAnimationDuration:t]; else [CATransaction setDisableActions:YES];
    if (!m) { m = [CALayer layer]; m.name = @"RGBar"; m.backgroundColor = UIColor.blackColor.CGColor; m.frame = shape; m.cornerRadius = h / 2; back.layer.mask = m; }
    else if (!CGRectEqualToRect(m.frame, shape)) { m.frame = shape; m.cornerRadius = h / 2; }
    [CATransaction commit];

    [UIView performWithoutAnimation:^{
        for (UIView *k in back.subviews) if (![k isKindOfClass:NSClassFromString(@"_UIVisualEffectContentView")] && !k.hidden) k.hidden = YES;
        UIView *shadow = ViewOf(list, @"shadowView");
        if (shadow && !shadow.hidden) shadow.hidden = YES;
        NoOtherEdge(list.layer, 5);
        for (UIView *k in @[ left, right ]) Arrow(k, [list convertPoint:CGPointMake(0, middle) toView:k].y, d);
        // iOS 27 turns no pages: everything is behind the arrow.
        if ([rows isKindOfClass:UIScrollView.class] && ((UIScrollView *)rows).scrollEnabled != gGaveUp) ((UIScrollView *)rows).scrollEnabled = gGaveUp;
        CGFloat px = 2 / UIScreen.mainScreen.scale;
        for (UIView *k in rows.subviews) {
            if (!Named(k, @"_UIEditMenuListSeparatorView")) continue;
            UIView *line = Extra(k, &kLineKey, Shade(.15, .13));
            for (UIView *o in k.subviews) if (o != line && !o.hidden) o.hidden = YES;
            if (line.superview != k) [k addSubview:line];
            CGPoint p = [list convertPoint:CGPointMake(0, middle) toView:k];
            Put(line, CGRectMake(0, p.y - kLineH / 2, px, kLineH));
            CGFloat x = [k convertPoint:CGPointZero toView:box].x;
            BOOL end = x < 2 || x > box.bounds.size.width - 2;   // none next to an arrow
            if (line.hidden != end) line.hidden = end;
        }
    }];
}

// Out of sight while the big menu is open.
static void Away(UIView *list, BOOL away) {
    if (!list || away == (objc_getAssociatedObject(list, &kAwayKey) != nil)) return;
    objc_setAssociatedObject(list, &kAwayKey, away ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    RGGlassView *g = objc_getAssociatedObject(list, &kGlassKey);
    UIView *back = ViewOf(list, @"backgroundView");
    [UIView animateWithDuration:.15 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{ back.alpha = away ? 0 : 1; g.strength = g.edgeStrength = away ? 0 : 1; } completion:nil];
}

// ----------------------------------------------------------------- Delete ---

static __weak UIResponder *gFirst;
@interface UIResponder (RGFirst)
- (void)rg_noteFirst:(id)sender;
@end
@implementation UIResponder (RGFirst)
- (void)rg_noteFirst:(id)sender { gFirst = self; }
@end
static UIResponder *First(void) {   // where the text is
    gFirst = nil;
    [UIApplication.sharedApplication sendAction:@selector(rg_noteFirst:) to:nil from:nil forEvent:nil];
    return gFirst;
}

static SEL ActionOf(UIMenuElement *e) { return [e isKindOfClass:UICommand.class] ? ((UICommand *)e).action : NULL; }
static BOOL Inline(UIMenuElement *e) { return [e isKindOfClass:UIMenu.class] && ((UIMenu *)e).options & UIMenuOptionsDisplayInline; }

static BOOL Has(UIMenu *m, SEL a, int depth) {
    for (UIMenuElement *e in m.children) if (ActionOf(e) == a || (depth > 0 && [e isKindOfClass:UIMenu.class] && Has((UIMenu *)e, a, depth - 1))) return YES;
    return NO;
}

// What the delete key does with selected text, so Undo works the same.
static UIAction *DeleteAction(void) {
    NSString *t = [[NSBundle bundleForClass:UIApplication.class] localizedStringForKey:@"Delete" value:@"Delete" table:@"Localizable"];
    UIAction *a = [UIAction actionWithTitle:t image:[UIImage systemImageNamed:@"trash"] identifier:kDeleteID handler:^(UIAction *x) {
        UIResponder *r = First();
        if ([r conformsToProtocol:@protocol(UIKeyInput)] && [r canPerformAction:@selector(cut:) withSender:nil]) [(id<UIKeyInput>)r deleteBackward];
    }];
    a.attributes = UIMenuElementAttributesDestructive;
    return a;
}

static UIMenu *Insert(UIMenu *m, int depth) {   // after the last of Cut, Copy, Paste
    NSMutableArray *k = [m.children mutableCopy];
    NSInteger at = -1;
    for (NSUInteger i = 0; i < k.count; i++) { SEL a = ActionOf(k[i]); if (a && (a == @selector(cut:) || a == @selector(copy:) || a == @selector(paste:))) at = i; }
    if (at >= 0 && Has(m, @selector(cut:), 0)) { [k insertObject:DeleteAction() atIndex:at + 1]; return [m menuByReplacingChildren:k]; }
    if (depth > 0) for (NSUInteger i = 0; i < k.count; i++) {
        if (!Inline(k[i])) continue;
        UIMenu *n = Insert(k[i], depth - 1);
        if (n != k[i]) { k[i] = n; return [m menuByReplacingChildren:k]; }
    }
    return m;
}

// Cut is only there when the text can be changed and some of it is selected: then Delete makes sense too.
static UIMenu *WithDelete(UIMenu *m) {
    if (!On() || ![m isKindOfClass:UIMenu.class]) return m;
    __block UIMenu *n = m;
    Safe(^{ if (Has(m, @selector(cut:), 3) && !Has(m, @selector(delete:), 3)) n = Insert(m, 3); });
    return n;
}

// ----------------------------------------------------------- the big menu ---

@interface RGArrowSpot : UIButton   // where the big menu comes from; can't be touched itself
@property (nonatomic, weak) UIResponder *home;
@property (nonatomic, copy) void (^shown)(void);
@property (nonatomic, copy) void (^ended)(void);
@end
@implementation RGArrowSpot
// iOS looks for what can paste starting here: the text, not the window the bar is in.
- (UIResponder *)nextResponder { return self.home ?: [super nextResponder]; }
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e { return nil; }
- (void)contextMenuInteraction:(UIContextMenuInteraction *)i willDisplayMenuForConfiguration:(UIContextMenuConfiguration *)c animator:(id<UIContextMenuInteractionAnimating>)a {
    [super contextMenuInteraction:i willDisplayMenuForConfiguration:c animator:a];
    if (self.shown) self.shown();
}
- (void)contextMenuInteraction:(UIContextMenuInteraction *)i willEndForConfiguration:(UIContextMenuConfiguration *)c animator:(id<UIContextMenuInteractionAnimating>)a {
    [super contextMenuInteraction:i willEndForConfiguration:c animator:a];
    void (^e)(void) = self.ended;
    self.ended = nil;
    if (e) { if (a) [a addCompletion:e]; else e(); }
}
@end

static RGArrowSpot *gSpot;   // while the big menu is open

@protocol RGBarOwner   // iOS's own object that shows the bar
- (void)editMenuListView:(id)list didSelectMenuElement:(id)element;
@end

static void Choose(UIView *list, id owner, UIMenuElement *e) {
    gChosen++;
    id shownList = Get(owner, @"currentListView");
    if (list.window && shownList == list && [owner respondsToSelector:@selector(editMenuListView:didSelectMenuElement:)]) {
        [(id<RGBarOwner>)owner editMenuListView:list didSelectMenuElement:e];
    } else if (ActionOf(e)) [UIApplication.sharedApplication sendAction:ActionOf(e) to:nil from:e forEvent:nil];   // the bar is gone already
    else if ([e respondsToSelector:NSSelectorFromString(@"performWithSender:target:")])
        ((void (*)(id, SEL, id, id))objc_msgSend)(e, NSSelectorFromString(@"performWithSender:target:"), nil, nil);
}

@protocol RGLeaf
@property (nonatomic) UIMenuElementAttributes attributes;
@property (nonatomic) UIMenuElementState state;
@end
static UIMenuElement *Copy(UIMenuElement *e, void (^choose)(UIMenuElement *));
static NSArray *Copies(NSArray<UIMenuElement *> *all, void (^choose)(UIMenuElement *)) {
    NSMutableArray *a = [NSMutableArray new];
    for (UIMenuElement *e in all) { UIMenuElement *c = Copy(e, choose); if (c) [a addObject:c]; }
    return a;
}
static UIMenuElement *Copy(UIMenuElement *e, void (^choose)(UIMenuElement *)) {
    if ([e isKindOfClass:UIMenu.class]) {
        UIMenu *m = (UIMenu *)e;
        return [UIMenu menuWithTitle:m.title ?: @"" image:m.image identifier:nil options:m.options children:Copies(m.children, choose)];
    }
    if (ActionOf(e) == @selector(paste:)) return e;
    if ([e isKindOfClass:UIDeferredMenuElement.class]) {   // filled in later
        NSArray *there = Get(e, @"fulfilledElements");
        if ([there isKindOfClass:NSArray.class] && there.count) return [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:Copies(there, choose)];
        void (^fill)(void (^)(NSArray *)) = Get(e, @"elementProvider");
        if (!fill) return e;
        return [UIDeferredMenuElement elementWithProvider:^(void (^done)(NSArray<UIMenuElement *> *)) { fill(^(NSArray *all) { done(Copies(all, choose)); }); }];
    }
    if (![e isKindOfClass:UIAction.class] && ![e isKindOfClass:UICommand.class]) return e;
    id<RGLeaf> leaf = (id<RGLeaf>)e;
    UIAction *a = [UIAction actionWithTitle:e.title ?: @"" image:e.image identifier:nil handler:^(UIAction *x) { choose(e); }];
    a.attributes = leaf.attributes;
    a.state = leaf.state;
    return a;
}

// Cut, Copy and Paste in the top row, Delete, then everything else in the groups iOS has it in.
static void Sort(UIMenu *m, NSMutableArray *row, NSMutableArray *del, NSMutableArray<NSMutableArray *> *groups, void (^choose)(UIMenuElement *), int depth) {
    BOOL fresh = YES;
    for (UIMenuElement *e in m.children) {
        SEL s = ActionOf(e);
        if (Inline(e) && depth > 0) { Sort((UIMenu *)e, row, del, groups, choose, depth - 1); fresh = YES; continue; }
        UIMenuElement *c = Copy(e, choose);
        if (!c) continue;
        if (s && (s == @selector(cut:) || s == @selector(copy:) || s == @selector(paste:))) { [row addObject:c]; continue; }
        if ((s && s == @selector(delete:)) || ([e isKindOfClass:UIAction.class] && [((UIAction *)e).identifier isEqualToString:kDeleteID])) { [del addObject:c]; continue; }
        if (fresh) [groups addObject:[NSMutableArray new]];
        fresh = NO;
        [groups.lastObject addObject:c];
    }
}

static UIMenu *Group(NSArray *children) { return [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:children]; }

static UIMenu *BigMenu(UIMenu *from, void (^choose)(UIMenuElement *)) {
    NSMutableArray *row = [NSMutableArray new], *del = [NSMutableArray new], *all = [NSMutableArray new];
    NSMutableArray<NSMutableArray *> *groups = [NSMutableArray new];
    Sort(from, row, del, groups, choose, 4);
    UIMenu *top = row.count ? Group(row) : nil;
    if (row.count > 1) Set(top, @"preferredElementSize", 1);   // medium: side by side, the word under the symbol
    if (top) [all addObject:top];
    [all addObjectsFromArray:del];
    for (NSArray *g in groups) if (g.count) [all addObject:Group(g)];
    return all.count ? [UIMenu menuWithTitle:@"" children:all] : nil;
}

static void Finish(UIView *list, id owner, UITextRange *before, int chosen) {
    [gSpot removeFromSuperview];
    gSpot = nil;
    UIGestureRecognizer *tap = Get(list.superview, @"dismissalGestureRecognizer");
    if ([tap isKindOfClass:UIGestureRecognizer.class]) tap.enabled = YES;
    if (!list.window) return;
    if (gChosen != chosen) {   // iOS takes the bar away now, or fills it anew
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC * 7 / 10), dispatch_get_main_queue(), ^{ Away(list, NO); });
        return;
    }
    UIResponder *r = First();
    UITextRange *now = [r conformsToProtocol:@protocol(UITextInput)] ? ((id<UITextInput>)r).selectedTextRange : nil;
    id bar = Get(owner, @"delegate");
    if (before && ![before isEqual:now] && [bar respondsToSelector:NSSelectorFromString(@"dismissMenu")]) ((void (*)(id, SEL))objc_msgSend)(bar, NSSelectorFromString(@"dismissMenu"));   // pasted
    else Away(list, NO);
}

static BOOL OpenBig(UIView *list) {
    if (gSpot && !gSpot.window) gSpot = nil;   // the bar went away with it
    if (!On() || gGaveUp || gSpot || !list.window || !objc_getAssociatedObject(list, &kGlassKey)) return NO;
    id owner = Get(list, @"delegate");
    UIMenu *from = Get(list, @"displayedMenu");
    UIView *home = list.superview;
    if (!owner || ![from isKindOfClass:UIMenu.class] || !home) return NO;
    __weak UIView *weakList = list;
    __weak id weakOwner = owner;
    UIMenu *big = BigMenu(from, ^(UIMenuElement *e) { Choose(weakList, weakOwner, e); });
    SEL open = NSSelectorFromString(@"_presentMenuAtLocation:");
    if (!big) return NO;

    UIResponder *text = First();
    UITextRange *range = [text conformsToProtocol:@protocol(UITextInput)] ? ((id<UITextInput>)text).selectedTextRange : nil;
    RGGlassView *g = objc_getAssociatedObject(list, &kGlassKey);
    CGRect f = [list convertRect:g.frame toView:home];
    RGArrowSpot *spot = [RGArrowSpot buttonWithType:UIButtonTypeCustom];
    spot.frame = CGRectMake(CGRectGetMaxX(f) - f.size.height, f.origin.y, f.size.height, f.size.height);
    spot.isAccessibilityElement = NO;
    spot.menu = big;
    spot.showsMenuAsPrimaryAction = YES;
    Set(spot, @"preferredMenuElementOrder", 2);   // fixed: Cut, Copy and Paste always on top
    [home insertSubview:spot belowSubview:list];
    spot.home = text;
    UIContextMenuInteraction *i = spot.contextMenuInteraction;
    Method m = class_getInstanceMethod(i.class, open);
    char point[32] = "";
    if (m && method_getNumberOfArguments(m) == 3) method_getArgumentType(m, 2, point, sizeof point);
    if (strncmp(point, "{CGPoint=", 9)) { [spot removeFromSuperview]; gGaveUp = YES; return NO; }

    __block BOOL seen = NO;
    int chosen = gChosen;
    UIGestureRecognizer *tap = Get(home, @"dismissalGestureRecognizer");
    spot.shown = ^{ seen = YES; gShown++; Away(weakList, YES); if ([tap isKindOfClass:UIGestureRecognizer.class]) tap.enabled = NO; };
    spot.ended = ^{ Safe(^{ Finish(weakList, weakOwner, range, chosen); }); };
    gSpot = spot;
    ((void (*)(id, SEL, CGPoint))objc_msgSend)(i, open, CGPointMake(spot.bounds.size.width / 2, spot.bounds.size.height / 2));
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC * 6 / 10), dispatch_get_main_queue(), ^{
        if (seen || gSpot != spot) return;
        // It didn't come: from now on the arrow turns pages here, starting with this tap.
        gGaveUp = YES;
        [spot removeFromSuperview];
        gSpot = nil;
        UIView *l = weakList;
        SEL next = NSSelectorFromString(@"_didTapRightDirectionalButton:");
        if (l.window) { [l setNeedsLayout]; ((void (*)(id, SEL, id))objc_msgSend)(l, next, Get(l, @"rightButton")); }
    });
    return YES;
}

// ------------------------------------------------------------------ hooks ---

%group Bar
%hook _UIEditMenuListView
- (void)layoutSubviews {
    %orig;
    UIView *me = (UIView *)self;
    if (!gBars) gBars = [NSHashTable weakObjectsHashTable];
    [gBars addObject:me];
    gLast = me;
    Safe(^{ Dress(me); });
}
- (void)_didTapRightDirectionalButton:(id)button {
    UIView *me = (UIView *)self;
    __block BOOL opened = NO;
    Safe(^{ opened = OpenBig(me); });
    if (!opened) %orig;
}
%end
%end

%group BarMenu
%hook _UIEditMenuListView
- (id)initWithDelegate:(id)delegate menu:(UIMenu *)menu titleView:(id)title preferredElementDisplayMode:(unsigned long long)mode { return %orig(delegate, WithDelete(menu), title, mode); }
- (void)reloadWithMenu:(UIMenu *)menu titleView:(id)title animated:(BOOL)animated {
    %orig(WithDelete(menu), title, animated);
    Away((UIView *)self, NO);
}
%end
%end

static void Tree(UIMenu *m, int depth, NSMutableString *out) {   // how it is built, no words
    for (UIMenuElement *e in m.children) {
        [out appendFormat:@"%*s%@", depth * 2, "", NSStringFromClass(e.class)];
        if (ActionOf(e)) [out appendFormat:@" %@", NSStringFromSelector(ActionOf(e))];
        if ([e isKindOfClass:UIMenu.class]) [out appendFormat:@" options %lu", (unsigned long)((UIMenu *)e).options];
        [out appendFormat:@"%@\n", e.image ? @" image" : @""];
        if (depth < 3 && [e isKindOfClass:UIMenu.class]) Tree((UIMenu *)e, depth + 1, out);
    }
}

NSString *RGTextMenuNote(void) {
    if (!gLast.window && !gShown && !gGaveUp) return nil;
    NSMutableString *s = [NSMutableString stringWithFormat:@"big menu: shown %d chosen %d gave up %d open %d bar there %d\n", gShown, gChosen, gGaveUp, gSpot != nil, gLast.window != nil];
    Safe(^{ UIMenu *m = Get(gLast, @"displayedMenu"); if ([m isKindOfClass:UIMenu.class]) Tree(m, 0, s); });
    return s;
}

static BOOL Args(Class c, NSString *sel, unsigned count) {
    SEL s = NSSelectorFromString(sel);
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    return m && m != class_getInstanceMethod(class_getSuperclass(c), s) && method_getNumberOfArguments(m) == count + 2;
}

// Called while the app is loading: nothing here may ask UIKit anything. iOS 16 and 17; iOS 15 has another bar.
void RGStartTextMenu(void) {
    Class c = NSClassFromString(@"_UIEditMenuListView");
    if (!Args(c, @"layoutSubviews", 0) || !Args(c, @"_didTapRightDirectionalButton:", 1)) return;
    %init(Bar);
    if (Args(c, @"initWithDelegate:menu:titleView:preferredElementDisplayMode:", 4) && Args(c, @"reloadWithMenu:titleView:animated:", 3)) %init(BarMenu);
    CFRunLoopObserverRef o = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting, true, 1000009, ^(CFRunLoopObserverRef ob, CFRunLoopActivity a) {
        if (gBars.count) for (UIView *b in gBars.allObjects) if (b.window) Safe(^{ Dress(b); });
    });
    CFRunLoopAddObserver(CFRunLoopGetMain(), o, kCFRunLoopCommonModes);
    CFRelease(o);
}
