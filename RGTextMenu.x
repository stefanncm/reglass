// ReGlass, Phase 2: the menu for selected text (Cut, Copy, Paste...), as in iOS 27: one glass capsule with short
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
static NSString *gError;        // for the diagnostics
static NSMutableString *gTried;

static BOOL On(void) { return RG.enabled && RG.appOn && RG.textMenu; }
static BOOL Named(UIView *v, NSString *n) { return [NSStringFromClass(v.class) isEqualToString:n]; }
static void Safe(void (^work)(void)) { RGGuardWorking(); @try { work(); } @catch (NSException *e) { gError = e.reason; NSLog(@"[ReGlass] %@", e); } }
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

// By what it does, or else by its symbol: an app may have put its own in.
static BOOL Is(UIMenuElement *e, SEL what) {
    if (ActionOf(e)) return ActionOf(e) == what;
    if ([e isKindOfClass:UIMenu.class] || !e.image.isSymbolImage) return NO;
    NSString *n = Get(Get(e.image, @"imageAsset"), @"assetName");
    if (![n isKindOfClass:NSString.class]) return NO;
    return (what == @selector(cut:) && [n isEqualToString:@"scissors"]) || (what == @selector(copy:) && [n isEqualToString:@"doc.on.doc"]) || (what == @selector(paste:) && [n isEqualToString:@"doc.on.clipboard"]);
}
static BOOL Basic(UIMenuElement *e) { return Is(e, @selector(cut:)) || Is(e, @selector(copy:)) || Is(e, @selector(paste:)); }
static BOOL IsDelete(UIMenuElement *e) { return Is(e, @selector(delete:)) || ([e isKindOfClass:UIAction.class] && [((UIAction *)e).identifier isEqualToString:kDeleteID]); }

static BOOL Has(UIMenu *m, BOOL (^that)(UIMenuElement *), int depth) {
    for (UIMenuElement *e in m.children) if (that(e) || (depth > 0 && [e isKindOfClass:UIMenu.class] && Has((UIMenu *)e, that, depth - 1))) return YES;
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
    for (NSUInteger i = 0; i < k.count; i++) if (Basic(k[i])) at = i;
    if (at >= 0 && Has(m, ^BOOL(UIMenuElement *e) { return Is(e, @selector(cut:)); }, 0)) { [k insertObject:DeleteAction() atIndex:at + 1]; return [m menuByReplacingChildren:k]; }
    if (depth > 0) for (NSUInteger i = 0; i < k.count; i++) {
        if (![k[i] isKindOfClass:UIMenu.class]) continue;
        UIMenu *n = Insert(k[i], depth - 1);
        if (n != k[i]) { k[i] = n; return [m menuByReplacingChildren:k]; }
    }
    return m;
}

// Where the text can be changed and some of it is selected. Put in where an app would add its own words, before
// iOS prepares the menu: put into a bar that was already prepared, iOS lost the bar's place and the app
// crashed (0.2.27).
static BOOL gNoDelete;
static NSString *gDelete = @"not asked";   // for the diagnostics
static UIMenu *WithDelete(UIMenu *m) {
    if (!On() || gNoDelete || ![m isKindOfClass:UIMenu.class]) return m;
    __block UIMenu *n = m;
    Safe(^{
        UIResponder *r = First();
        BOOL cut = [r canPerformAction:@selector(cut:) withSender:nil], own = [r canPerformAction:@selector(delete:) withSender:nil];
        BOOL there = Has(m, ^BOOL(UIMenuElement *e) { return Is(e, @selector(cut:)); }, 3);
        if (cut && !own && there && [r conformsToProtocol:@protocol(UIKeyInput)] && !Has(m, ^BOOL(UIMenuElement *e) { return !ActionOf(e) && IsDelete(e); }, 3)) n = Insert(m, 3);
        gDelete = [NSString stringWithFormat:@"%@ cut %d own %d in menu %d added %d", NSStringFromClass(r.class), cut, own, there, n != m];
    });
    return n;
}

// Counts an app's crashes while the bar comes up. After two in a row the text menu stays iOS's own there, until
// "Try paused apps again" is tapped or there is a new version.
static NSString *MarkFile(void) {
    return [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:[NSString stringWithFormat:@"com.stefanncm.reglass.text.%@.plist", NSBundle.mainBundle.bundleIdentifier]];
}
static int Marked(void) {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:MarkFile()];
    return [d[@"version"] isEqual:@RG_VERSION] && [d[@"retry"] isEqual:@(RG.retry)] && [d[@"count"] isKindOfClass:NSNumber.class] ? [d[@"count"] intValue] : 0;
}
static int gMarks, gCrashes;
static void Unmark(void) { gCrashes = 0; [NSFileManager.defaultManager removeItemAtPath:MarkFile() error:nil]; }
static void Mark(void) {
    int me = ++gMarks;
    [@{ @"count": @(gCrashes + 1), @"retry": @(RG.retry), @"version": @RG_VERSION } writeToFile:MarkFile() atomically:YES];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC * 3 / 2), dispatch_get_main_queue(), ^{ if (me == gMarks) Unmark(); });
}

// ----------------------------------------------------------- the big menu ---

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
        if (Inline(e) && depth > 0) { Sort((UIMenu *)e, row, del, groups, choose, depth - 1); fresh = YES; continue; }
        UIMenuElement *c = Copy(e, choose);
        if (!c) continue;
        if (Basic(e)) { [row addObject:c]; continue; }
        if (IsDelete(e)) { [del addObject:c]; continue; }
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
    if (!del.count && Has(from, ^BOOL(UIMenuElement *e) { return Is(e, @selector(cut:)); }, 3)) [del addObject:DeleteAction()];
    [all addObjectsFromArray:del];
    for (NSArray *g in groups) if (g.count) [all addObject:Group(g)];
    return all.count ? [UIMenu menuWithTitle:@"" children:all] : nil;
}

// The big menu comes from a button without a picture in the page the text is on: iOS shows menus for a page
// (a view controller). From the bar (0.2.26, 0.2.28) and straight from the app's window (0.2.29) none came.
@interface RGArrowSpot : UIButton
@property (nonatomic, copy) void (^shown)(void);
@property (nonatomic, copy) void (^ended)(void);
@property (nonatomic) int asked;
@end
@implementation RGArrowSpot
- (UIContextMenuConfiguration *)contextMenuInteraction:(UIContextMenuInteraction *)i configurationForMenuAtLocation:(CGPoint)p {
    self.asked++;
    return [super contextMenuInteraction:i configurationForMenuAtLocation:p];
}
- (void)contextMenuInteraction:(UIContextMenuInteraction *)i willDisplayMenuForConfiguration:(UIContextMenuConfiguration *)c animator:(id<UIContextMenuInteractionAnimating>)a {
    [super contextMenuInteraction:i willDisplayMenuForConfiguration:c animator:a];
    void (^s)(void) = self.shown;
    self.shown = nil;
    if (s) s();
}
- (void)contextMenuInteraction:(UIContextMenuInteraction *)i willEndForConfiguration:(UIContextMenuConfiguration *)c animator:(id<UIContextMenuInteractionAnimating>)a {
    [super contextMenuInteraction:i willEndForConfiguration:c animator:a];
    void (^e)(void) = self.ended;
    self.ended = nil;
    if (e) { if (a) [a addCompletion:e]; else e(); }
}
@end
static RGArrowSpot *gSpot;

static __weak UIView *gOpen;       // the bar whose big menu is open
static UITextRange *gBefore;
static int gChosenBefore;

static UITextRange *Selected(void) {
    UIResponder *r = First();
    return [r conformsToProtocol:@protocol(UITextInput)] ? ((id<UITextInput>)r).selectedTextRange : nil;
}

static void Tap(UIView *list, BOOL on) {   // iOS's "a tap elsewhere closes the bar"
    UIGestureRecognizer *tap = Get(list.superview, @"dismissalGestureRecognizer");
    if ([tap isKindOfClass:UIGestureRecognizer.class] && tap.enabled != on) tap.enabled = on;
}

static void Finish(UIView *list) {
    if (!list) return;
    id owner = Get(list, @"delegate");
    UITextRange *before = gBefore;
    gOpen = nil; gBefore = nil;
    [gSpot removeFromSuperview];
    gSpot = nil;
    Tap(list, YES);
    if (!list.window) return;
    if (gChosen != gChosenBefore) {   // iOS takes the bar away now, or fills it anew
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC * 7 / 10), dispatch_get_main_queue(), ^{ Away(list, NO); });
        return;
    }
    UITextRange *now = Selected();
    id bar = Get(owner, @"delegate");
    if (before && ![before isEqual:now] && [bar respondsToSelector:NSSelectorFromString(@"dismissMenu")]) ((void (*)(id, SEL))objc_msgSend)(bar, NSSelectorFromString(@"dismissMenu"));   // pasted
    else Away(list, NO);
}

static BOOL Present(UIContextMenuInteraction *i, CGPoint at) {
    SEL open = NSSelectorFromString(@"_presentMenuAtLocation:");
    Method m = i ? class_getInstanceMethod(i.class, open) : NULL;
    char point[32] = "";
    if (m && method_getNumberOfArguments(m) == 3) method_getArgumentType(m, 2, point, sizeof point);
    if (strncmp(point, "{CGPoint=", 9)) return NO;
    ((void (*)(id, SEL, CGPoint))objc_msgSend)(i, open, at);
    return YES;
}

static UIWindow *AppWindow(UIView *list) {
    UIWindowScene *scene = list.window.windowScene;
    UIWindow *best = nil;
    for (UIWindow *w in scene.windows) {
        if (w.hidden || !w.rootViewController || w.windowLevel != UIWindowLevelNormal || w == list.window || [NSStringFromClass(w.class) hasPrefix:@"UIText"] || [NSStringFromClass(w.class) hasPrefix:@"UIRemote"]) continue;
        if (w.isKeyWindow) return w;
        if (!best) best = w;
    }
    return best;
}

static UIView *PageOf(UIResponder *text, UIView *list) {   // the page the text is on, or else the one in front
    UIWindow *w = AppWindow(list);
    for (UIResponder *r = text; r; r = r.nextResponder)
        if ([r isKindOfClass:UIViewController.class] && ((UIViewController *)r).viewIfLoaded.window == w && w && ((UIViewController *)r).view.bounds.size.height > 200) return ((UIViewController *)r).view;
    UIViewController *c = w.rootViewController;
    while (c.presentedViewController && !c.presentedViewController.isBeingDismissed) c = c.presentedViewController;
    return c.viewIfLoaded.window ? c.view : nil;
}

// turn 0: from the text itself, so that iOS finds what can paste (from the page it left Paste out, 0.2.30).
// 1: from the page. 2: from the page with the bar gone, in case iOS shows no menu next to it.
static void Try(UIView *list, id owner, UIView *page, CGRect at, UIMenu *from, int turn) {
    BOOL second = turn == 2;
    UIResponder *text = First();
    UIView *home = turn == 0 && [text isKindOfClass:UIView.class] && text != page && ((UIView *)text).window == page.window ? (UIView *)text : page;
    if (turn == 0 && home == page) turn = 1;
    __weak UIView *weakList = list;
    UIMenu *big = BigMenu(from, ^(UIMenuElement *e) { UIView *l = weakList; Safe(^{ Choose(l, owner, e); }); });
    RGArrowSpot *spot = [RGArrowSpot buttonWithType:UIButtonTypeCustom];
    spot.frame = home == page ? at : [page convertRect:at toView:home];
    spot.isAccessibilityElement = NO;
    spot.menu = big;
    spot.showsMenuAsPrimaryAction = YES;
    Set(spot, @"preferredMenuElementOrder", 2);   // fixed: Cut, Copy and Paste always on top
    spot.shown = ^{ UIView *l = weakList; Safe(^{ gShown++; gOpen = l; Away(l, YES); }); };
    spot.ended = ^{ UIView *l = weakList; Safe(^{ if (l) Finish(l); else { [gSpot removeFromSuperview]; gSpot = nil; } }); };
    gSpot = spot;
    gChosenBefore = gChosen;
    gBefore = Selected();
    [home addSubview:spot];
    [spot layoutIfNeeded];
    if (!second) Tap(list, NO);
    id interaction = Get(owner, @"delegate"), configuration = Get(owner, @"activeConfiguration");
    if (second && [interaction respondsToSelector:NSSelectorFromString(@"dismissMenu")]) ((void (*)(id, SEL))objc_msgSend)(interaction, NSSelectorFromString(@"dismissMenu"));
    // Not in the middle of iOS's own work with this tap.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, second ? NSEC_PER_SEC * 35 / 100 : 0), dispatch_get_main_queue(), ^{
        __block BOOL went = NO;
        Safe(^{ went = Present(spot.contextMenuInteraction, CGPointMake(at.size.width / 2, at.size.height / 2)); });
        id click = Get(spot.contextMenuInteraction, @"presentationInteraction");
        [gTried appendFormat:@" / %d: page %@ went %d asked %d can %@ active %@", turn, NSStringFromClass(home.class), went, spot.asked, Get(click, @"_canPerformPresentation"), Get(click, @"_isActive")];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC * 4 / 10), dispatch_get_main_queue(), ^{
            BOOL there = !spot.shown || [Get(spot.contextMenuInteraction, @"_hasVisibleMenu") boolValue];
            [gTried appendFormat:@" there %d", there];
            if (there || gSpot != spot) return;
            spot.shown = spot.ended = nil;
            [spot removeFromSuperview];
            gSpot = nil; gBefore = nil;
            if (turn < 2) {
                UIView *l = weakList;
                if (!l.window) return;
                Tap(l, YES);
                Safe(^{ Try(l, owner, page, at, from, turn + 1); });
                return;
            }
            gGaveUp = YES;   // from now on the arrow turns pages here
            SEL again = NSSelectorFromString(@"presentEditMenuWithConfiguration:");
            if (configuration && [interaction respondsToSelector:again]) Safe(^{ ((void (*)(id, SEL, id))objc_msgSend)(interaction, again, configuration); });
        });
    });
}

static BOOL OpenBig(UIView *list) {
    if (gSpot && !gSpot.window) gSpot = nil;
    if (!On() || gGaveUp || !list.window || !objc_getAssociatedObject(list, &kGlassKey)) return NO;
    if (gSpot) return YES;   // it is coming
    UIMenu *from = Get(list, @"displayedMenu");
    UIView *page = PageOf(First(), list);
    if (![from isKindOfClass:UIMenu.class] || !from.children.count || !page) return NO;
    if (!gTried) gTried = [NSMutableString new];
    [gTried setString:@""];
    RGGlassView *g = objc_getAssociatedObject(list, &kGlassKey);
    CGRect f = [page convertRect:[page.window convertRect:[list convertRect:g.frame toView:nil] fromWindow:list.window] fromView:nil];
    Try(list, Get(list, @"delegate"), page, CGRectMake(CGRectGetMaxX(f) - f.size.height, f.origin.y, f.size.height, f.size.height), from, 0);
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
    __block BOOL coming = NO;
    Safe(^{ coming = OpenBig(me); });
    if (!coming) %orig;
}
%end
%end

%group BarMenu
%hook _UIEditMenuContentPresentation
- (void)displayMenu:(UIMenu *)menu configuration:(id)configuration {
    if (!On()) { %orig; return; }
    Mark();
    // Nothing of the last big menu may stay in the app's window.
    if (gSpot && ![Get(gSpot.contextMenuInteraction, @"_hasVisibleMenu") boolValue]) { [gSpot removeFromSuperview]; gSpot = nil; }
    UIMenu *more = WithDelete(menu);
    if (more == menu) { %orig; return; }
    @try { %orig(more, configuration); }
    @catch (NSException *e) {   // never again in this app, and the bar as iOS has it
        gNoDelete = YES;
        gError = e.reason;
        @try { %orig(menu, configuration); } @catch (NSException *again) { gError = again.reason; }   // no bar this once, but no crash
    }
}
%end
%end

%group BarAnew
%hook _UIEditMenuListView
- (void)reloadWithMenu:(UIMenu *)menu titleView:(id)title animated:(BOOL)animated {
    %orig;
    Away((UIView *)self, NO);
}
%end
%end

static void Tree(UIMenu *m, int depth, NSMutableString *out) {   // how it is built, no words
    for (UIMenuElement *e in m.children) {
        [out appendFormat:@"%*s%@", depth * 2, "", NSStringFromClass(e.class)];
        if (ActionOf(e)) [out appendFormat:@" %@", NSStringFromSelector(ActionOf(e))];
        NSString *n = e.image.isSymbolImage ? Get(Get(e.image, @"imageAsset"), @"assetName") : nil;
        if (n) [out appendFormat:@" %@", n];
        if ([e isKindOfClass:UIMenu.class]) [out appendFormat:@" options %lu", (unsigned long)((UIMenu *)e).options];
        [out appendFormat:@"%@\n", e.image ? @" image" : @""];
        if (depth < 3 && [e isKindOfClass:UIMenu.class]) Tree((UIMenu *)e, depth + 1, out);
    }
}

static NSString *gHooks = @"";
NSString *RGTextMenuNote(void) {
    if (!gLast.window && !gShown && !gGaveUp && !gError) return nil;
    NSMutableString *s = [NSMutableString stringWithFormat:@"big menu: shown %d chosen %d gave up %d open %d bar there %d hooks %@\n", gShown, gChosen, gGaveUp, gOpen != nil, gLast.window != nil, gHooks];
    [s appendFormat:@"delete: %@%@\n", gDelete, gNoDelete ? @", given up" : @""];
    if (gError) [s appendFormat:@"error %@\n", gError];
    if (gTried) [s appendFormat:@"arrow: %@\n", gTried];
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
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil usingBlock:^(NSNotification *n) { if (gMarks) { gMarks++; Unmark(); } }];
    gCrashes = Marked();
    if (gCrashes > 1) { gHooks = @"paused"; gError = @"crashed twice"; return; }
    if (!Args(c, @"layoutSubviews", 0) || !Args(c, @"_didTapRightDirectionalButton:", 1)) return;
    %init(Bar);
    if (Args(c, @"reloadWithMenu:titleView:animated:", 3)) { %init(BarAnew); gHooks = @"anew "; }
    if (Args(NSClassFromString(@"_UIEditMenuContentPresentation"), @"displayMenu:configuration:", 2)) { %init(BarMenu); gHooks = [gHooks stringByAppendingString:@"menu "]; }
    CFRunLoopObserverRef o = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting, true, 1000009, ^(CFRunLoopObserverRef ob, CFRunLoopActivity a) {
        if (gBars.count) for (UIView *b in gBars.allObjects) if (b.window) Safe(^{ Dress(b); });
    });
    CFRunLoopAddObserver(CFRunLoopGetMain(), o, kCFRunLoopCommonModes);
    CFRelease(o);
}
