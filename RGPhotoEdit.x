// The editor of Photos. Measured on iOS 27.0.1 (SE): one row at the top with a round X and a round tick, the buttons between them in
// capsules of glass, no name of the page; Adjust, Filters and Crop in one bar of glass at the bottom. iOS 17 has all these buttons too:
// With the phone turned the same row stands lower, as over a photo, with the page's name in it, and the four pages are in an upright bar on
// the right. iOS 17 has all of it there too, at the very edge of the screen. (Measured on the SE's recording.)
// They stay iOS's own and are only shown elsewhere (by a transform, so iOS's layout doesn't notice), the glass is drawn behind them.
#import "RGShared.h"
#import <objc/message.h>
#import <objc/runtime.h>

static NSString *sSide, *sWrong; static int sFront;
#define TRY(...) @try { __VA_ARGS__; } @catch (NSException *e) { sWrong = [NSString stringWithFormat:@"%@ %@", e.name, e.reason]; }
static const CGFloat kRound = 44, kSide = 16, kApart = 12, kEach = 50, kToolBar = 62, kToolEach = 46.8, kToolEnd = 37, kSideY = 43, kSideStep = 50, kSideFirst = 32, kSideEnd = 65;

static NSHashTable<UIView *> *sBars;
static char kRow, kMoved;
static Class cTop, cBottom, cButton, cNotch, cExtra;

static id Of(id o, NSString *key) { @try { return [o valueForKey:key]; } @catch (NSException *e) { return nil; } }
static BOOL Use(UIView *bar) {
    CGSize z = bar.window.bounds.size;
    return RG.enabled && RG.appOn && RG.toolbars && z.width > 300 && z.width < 500 && z.height > z.width && fabs(bar.bounds.size.width - z.width) < 1;
}

static BOOL Lies(UIView *bar) {   // the phone is turned
    CGSize z = bar.window.bounds.size; return RG.enabled && RG.appOn && RG.toolbars && z.height > 300 && z.height < 500 && z.width > z.height + 100;
}
static BOOL LiesTop(UIView *bar) { return Lies(bar) && fabs(bar.bounds.size.width - bar.window.bounds.size.width) < 1 && bar.bounds.size.height < 70; }

// iOS shows these symbols in a grey that lets six tenths through. This makes them full, and the switched off ones as faint as iOS 27's.
typedef struct { float m[20]; } RGFull;
static NSArray *Full(void) {
    static NSArray *f; if (f) return f;
    Class c = NSClassFromString(@"CAFilter"); SEL make = NSSelectorFromString(@"filterWithType:"), wrap = NSSelectorFromString(@"valueWithCAColorMatrix:");
    if (![c respondsToSelector:make] || ![NSValue respondsToSelector:wrap]) return nil;
    id x = ((id (*)(Class, SEL, NSString *))objc_msgSend)(c, make, @"colorMatrix"); if (!x) return nil;
    const float k = 1.67; RGFull m = {{ k, 0, 0, 0, 0,  0, k, 0, 0, 0,  0, 0, k, 0, 0,  0, 0, 0, k, 0 }};
    [x setValue:((NSValue *(*)(Class, SEL, RGFull))objc_msgSend)(NSValue.class, wrap, m) forKey:@"inputColorMatrix"];
    return f = @[ x ];
}
static NSArray *Faint(void) { static NSArray *f; if (!f) f = RGOneColour(.37); return f; }   // switched off: as the grey tick
static void Hide(UIView *v, BOOL y) {   // out of sight; it still answers to a finger
    BOOL is = [v.layer.mask.name isEqualToString:@"RGHide"]; if (is == y) return;
    if (y) { CALayer *m = [CALayer layer]; m.name = @"RGHide"; v.layer.mask = m; } else v.layer.mask = nil;
}
static void Move(UIView *v, CGFloat x, CGFloat y) {   // its middle there, in its superview
    CGAffineTransform t = CGAffineTransformMakeTranslation(x - v.center.x, y - v.center.y);
    if (fabs(t.tx - v.transform.tx) > .1 || fabs(t.ty - v.transform.ty) > .1) v.transform = t;
    if (!objc_getAssociatedObject(v, &kMoved)) objc_setAssociatedObject(v, &kMoved, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static void Back(UIView *v) { if (objc_getAssociatedObject(v, &kMoved)) { v.transform = CGAffineTransformIdentity; objc_setAssociatedObject(v, &kMoved, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); } }

@interface RGEditRow : NSObject
@property (nonatomic, strong) NSArray<RGGlassView *> *glass;   // top: X, left, right, tick. bottom: one
@property (nonatomic, strong) UIImageView *cross, *tick;

@end
@implementation RGEditRow
@end
static RGEditRow *RowOf(UIView *bar, int n) {
    RGEditRow *r = objc_getAssociatedObject(bar, &kRow); if (r) return r;
    r = [RGEditRow new]; NSMutableArray *a = [NSMutableArray new];
    for (int i = 0; i < n; i++) { RGGlassView *g = [[RGGlassView alloc] initWithStyle:RGStyleGlass]; g.userInteractionEnabled = NO; g.hidden = YES; [a addObject:g]; }
    r.glass = a; objc_setAssociatedObject(bar, &kRow, r, OBJC_ASSOCIATION_RETAIN_NONATOMIC); return r;
}
// What comes later than the page itself fades in with it instead of being there at once.
static char kFaded;
static void FadeIn(UIView *bar, NSArray<UIView *> *new) {
    if (objc_getAssociatedObject(bar, &kFaded)) return; objc_setAssociatedObject(bar, &kFaded, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    for (UIView *v in new) { CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"opacity"]; a.fromValue = @0; a.toValue = @(v.layer.opacity); a.duration = .22; [v.layer addAnimation:a forKey:@"RGFade"]; }
}
static void Put(RGGlassView *g, UIView *bar, UIView *under, CGRect f, CGFloat alpha) {
    if (g.superview != bar || [bar.subviews indexOfObjectIdenticalTo:g] > [bar.subviews indexOfObjectIdenticalTo:under]) [bar insertSubview:g belowSubview:under];
    if (!CGRectEqualToRect(g.frame, f)) { g.frame = f; [g layoutIfNeeded]; }
    if (g.hidden) g.hidden = NO;
    if (fabs(g.alpha - alpha) > .01) g.alpha = alpha;
}
static UIImageView *Symbol(UIView *bar) { UIImageView *v = [UIImageView new]; v.contentMode = UIViewContentModeCenter; v.userInteractionEnabled = NO; [bar addSubview:v]; return v; }
static void Show(UIImageView *v, NSString *name, UIColor *c, CGPoint at, CGFloat alpha) {
    if (![v.accessibilityIdentifier isEqualToString:name]) {
        v.accessibilityIdentifier = name; v.image = [UIImage systemImageNamed:name withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightMedium]];
        v.bounds = CGRectMake(0, 0, kRound, kRound);
    }
    if (![v.tintColor isEqual:c]) v.tintColor = c;
    if (!CGPointEqualToPoint(v.center, at)) v.center = at;
    if (v.superview.subviews.lastObject != v && !(v.superview.subviews.count > 1 && v.superview.subviews[v.superview.subviews.count - 2] == v)) [v.superview bringSubviewToFront:v];
    v.hidden = NO; if (fabs(v.alpha - alpha) > .01) v.alpha = alpha;
}

static void NotchesIn(UIView *v, int depth, NSMutableArray *to) { for (UIView *k in v.subviews) { if ([k isKindOfClass:cNotch]) [to addObject:k]; else if (depth > 0) NotchesIn(k, depth - 1, to); } }
static NSArray<UIView *> *Notches(UIView *bar) {   // Cancel and Done, from the left; nil: not in this bar. Upright they are in the bar itself, turned in the box with the buttons
    NSMutableArray *a = [NSMutableArray new]; NotchesIn(bar, 2, a);
    if (a.count != 2) return nil;
    return [a sortedArrayUsingComparator:^NSComparisonResult(UIView *x, UIView *y) { return [@([x.superview convertPoint:x.center toView:bar].x) compare:@([y.superview convertPoint:y.center toView:bar].x)]; }];
}
static void Clear(UIView *bar) {   // iOS's own look again
    RGEditRow *r = objc_getAssociatedObject(bar, &kRow); if (!r) return;
    for (UIView *g in r.glass) g.hidden = YES;
    r.cross.hidden = r.tick.hidden = YES;
    for (UIView *n in Notches(bar)) { Hide(n, NO); Back(n); }
    UIView *in = Of(bar, @"mainToolbarContainer"); NSMutableArray *all = [in.subviews mutableCopy]; for (UIView *k in in.subviews) [all addObjectsFromArray:k.subviews];
    for (UIView *k in all) {
        Hide(k, NO); Back(k);
        if (cExtra && [k isKindOfClass:cExtra] && k.layer.filters) { k.layer.filters = nil; k.layer.backgroundColor = nil; k.layer.cornerRadius = 0; }
        if ([k isKindOfClass:cButton]) { UIImageView *i = ((UIButton *)k).imageView; if (i.layer.filters && (i.layer.filters == Full() || i.layer.filters == Faint())) i.layer.filters = nil; UIView *t = Of(k, @"selectionIndicator"); if (t) Back(t); }
    }
}

// Its share of a capsule. The one for the depth in Portrait grows with the number it shows.
static CGFloat Share(UIView *b) { return [b isKindOfClass:cButton] ? kEach : MAX(kEach, b.bounds.size.width + 6); }
static CGFloat Wide(NSArray<UIView *> *a) { CGFloat w = 0; for (UIView *b in a) w += Share(b); return w ? w + kRound - kEach : 0; }
static void Capsule(NSArray<UIControl *> *buttons, RGGlassView *g, UIView *bar, UIView *in, CGFloat x, CGFloat w, CGFloat y) {
    if (!buttons.count) { g.hidden = YES; return; }
    Put(g, bar, in, CGRectMake(x, y - kRound / 2, w, kRound), 1);
    CGFloat all = Wide(buttons), k = all > 0 ? w / all : 1, at = x - (kEach - kRound) / 2 * k;
    for (UIControl *b in buttons) {
        CGFloat one = Share(b) * k; CGPoint p = [bar convertPoint:CGPointMake(at + one / 2, y) toView:in]; at += one; Move(b, p.x, p.y);
        if (![b isKindOfClass:cButton]) continue;
        UIImageView *s = ((UIButton *)b).imageView; NSArray *f = b.enabled ? Full() : Faint(); if (s && s.layer.filters != f) s.layer.filters = f;
    }
}

static void Top(UIView *bar) {
    NSArray<UIView *> *ends = Notches(bar); UIView *in = Of(bar, @"mainToolbarContainer");
    BOOL side = LiesTop(bar);
    if ((!side && !Use(bar)) || !ends || !in || in.superview != bar) { Clear(bar); return; }
    [bar layoutIfNeeded]; [in layoutIfNeeded];
    CGFloat w = bar.bounds.size.width, y = side ? kSideY : CGRectGetMidY(in.frame), end = side ? RGSideMargin(bar) : kSide; if (y < kRound / 2) { Clear(bar); return; }
    if (side) {   // the row is lower than iOS's strip: nothing may cut it, and it has to be over the page to get the touches
        if (bar.clipsToBounds) bar.clipsToBounds = NO;
        if (in.clipsToBounds) in.clipsToBounds = NO;
        static Class page; if (!page) page = NSClassFromString(@"PUPhotoEditToolControllerView");
        NSArray *near = bar.superview.subviews; NSUInteger at = [near indexOfObjectIdenticalTo:bar]; BOOL under = NO;
        for (NSUInteger i = at + 1; i < near.count; i++) if (page && [near[i] isKindOfClass:page]) under = YES;
        if (under) { [bar.superview bringSubviewToFront:bar]; sFront++; }
    }
    RGEditRow *r = RowOf(bar, 4); if (!r.cross) { r.cross = Symbol(bar); r.tick = Symbol(bar); }
    NSMutableArray<UIControl *> *left = [NSMutableArray new], *right = [NSMutableArray new];
    for (UIView *k in in.subviews) {
        if (k.hidden || k.alpha < .02 || k.bounds.size.width < 4 || [k isKindOfClass:cNotch]) continue;
        if ([k isKindOfClass:UILabel.class]) {   // the name of the page: only with the phone turned
            Hide(k, !side); if (side) Move(k, k.center.x, [bar convertPoint:CGPointMake(0, y) toView:in].y); else Back(k);
        }
        else if (cExtra && [k isKindOfClass:cExtra]) {   // Auto in Crop, Portrait: on the picture, as there. Dark behind it, or a bright one swallows it
            Move(k, k.center.x, [bar convertPoint:CGPointMake(0, y + kRound / 2 + 26) toView:in].y);
            if (k.layer.filters != Full()) { k.layer.filters = Full(); k.layer.backgroundColor = [UIColor colorWithWhite:0 alpha:.36].CGColor; k.layer.cornerRadius = 5; }
        } else if ([k isKindOfClass:UIControl.class]) [k.center.x < in.bounds.size.width / 2 ? left : right addObject:(UIControl *)k];
    }
    NSComparator order = ^NSComparisonResult(UIView *a, UIView *b) { return [@(a.center.x) compare:@(b.center.x)]; };
    [left sortUsingComparator:order]; [right sortUsingComparator:order];
    if (side) for (UIControl *k in right.copy) { id n = [k isKindOfClass:cButton] ? Of(k, @"unselectedGlyphName") : nil; if ([n isKindOfClass:NSString.class] && [n hasPrefix:@"ellipsis"]) { [right removeObject:k]; [right addObject:k]; break; } }   // the dots come last
    CGFloat from = end + kRound + kApart, to = w - from, lw = Wide(left), rw = Wide(right), room = to - from - (lw && rw ? 8 : 0);
    if (lw + rw > room) { CGFloat k = room / (lw + rw); lw = floor(lw * k); rw = floor(rw * k); }
    Capsule(left, r.glass[1], bar, in, from, lw, y); Capsule(right, r.glass[2], bar, in, to - rw, rw, y);
    // The two at the ends. Theirs is drawn new: iOS paints the words into a picture.
    UIButton *x = (UIButton *)ends[0], *done = (UIButton *)ends[1]; CGPoint a = CGPointMake(end + kRound / 2, y), b = CGPointMake(w - end - kRound / 2, y);
    for (UIButton *n in ends) { Hide(n, YES); CGPoint p = [bar convertPoint:n == x ? a : b toView:n.superview]; Move(n, p.x, p.y); }
    CGFloat xa = x.hidden ? 0 : x.alpha, da = done.hidden ? 0 : done.alpha;
    Put(r.glass[0], bar, in, CGRectMake(a.x - kRound / 2, y - kRound / 2, kRound, kRound), xa); Put(r.glass[3], bar, in, CGRectMake(b.x - kRound / 2, y - kRound / 2, kRound, kRound), da);
    CGFloat q[4] = { 1, .84, .04, 1 }; UIColor *c = done.backgroundColor; if ([c isKindOfClass:UIColor.class]) [[c resolvedColorWithTraitCollection:done.traitCollection] getRed:q green:q + 1 blue:q + 2 alpha:q + 3];
    BOOL revert = q[0] > .6 && q[1] < .5;   // red: back to the original
    UIColor *fill = !done.enabled ? nil : revert ? [UIColor colorWithRed:q[0] green:q[1] blue:q[2] alpha:1] : [UIColor colorWithRed:1 green:.8 blue:0 alpha:1];
    if (r.glass[3].fill != fill && ![r.glass[3].fill isEqual:fill]) r.glass[3].fill = fill;
    Show(r.cross, @"xmark", UIColor.labelColor, a, xa * (x.highlighted ? .4 : x.enabled ? 1 : .35));
    Show(r.tick, revert ? @"arrow.counterclockwise" : @"checkmark", !done.enabled ? UIColor.tertiaryLabelColor : revert ? UIColor.whiteColor : UIColor.blackColor, b, da * (done.highlighted ? .4 : 1));
    if (side && right.count) FadeIn(bar, @[ in, r.glass[1], r.glass[2] ]);
    if (side) sSide = [NSString stringWithFormat:@"%d+%d buttons, ends in %@, bar %@", (int)left.count, (int)right.count, NSStringFromClass(x.superview.class), NSStringFromCGRect(bar.frame)];
}

// Turned: one upright bar of glass around the pages, a little closer together, its top under the row.
static void Side(UIView *bar) {
    UIView *in = Of(bar, @"mainToolbarContainer"), *box = nil; NSMutableArray<UIButton *> *tools = [NSMutableArray new];
    for (UIView *k in in.subviews) {
        [tools removeAllObjects]; for (UIView *b in k.subviews) if ([b isKindOfClass:cButton] && !b.hidden && b.bounds.size.width > 4) [tools addObject:(UIButton *)b];
        if (tools.count > 1) { box = k; break; }
    }
    if (!box || in.superview != bar || tools.count > 5 || bar.bounds.size.width > 220 || bar.bounds.size.height < 300 || Notches(bar)) { Clear(bar); return; }
    [bar layoutIfNeeded]; [box layoutIfNeeded];
    [tools sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) { return [@(a.center.y) compare:@(b.center.y)]; }];
    if (fabs(tools.firstObject.center.x - tools.lastObject.center.x) > 12) { Clear(bar); return; }
    UIWindow *w = bar.window; BOOL right = [bar convertPoint:CGPointMake(bar.bounds.size.width / 2, 0) toView:w].x > w.bounds.size.width / 2;
    CGFloat edge = RGSideMargin(bar) + 10, x = right ? w.bounds.size.width - edge - kToolBar : edge;
    CGPoint o = [w convertPoint:CGPointMake(x, kSideY + kRound / 2 + kApart) toView:bar]; CGFloat high = (tools.count - 1) * kSideStep + kSideEnd;
    RGEditRow *r = RowOf(bar, 1); Put(r.glass[0], bar, in, CGRectMake(o.x, o.y, kToolBar, high), box.hidden ? 0 : box.alpha);
    if (!box.hidden) FadeIn(bar, @[ box, r.glass[0] ]);
    for (NSUInteger i = 0; i < tools.count; i++) {
        CGPoint p = [bar convertPoint:CGPointMake(o.x + kToolBar / 2, o.y + kSideFirst + i * kSideStep) toView:box]; Move(tools[i], p.x, p.y);
        UIView *t = Of(tools[i], @"selectionIndicator"); if (t.bounds.size.width > 2) Move(t, tools[i].bounds.size.width / 2 + (t.center.x < tools[i].bounds.size.width / 2 ? -1 : 1) * (kToolBar / 2 - 11), t.center.y);   // the little triangle, inside
    }
}

static void Bottom(UIView *bar) {
    if (Lies(bar)) { Side(bar); return; }
    UIView *in = Of(bar, @"mainToolbarContainer"), *box = nil; NSMutableArray<UIButton *> *tools = [NSMutableArray new];
    for (UIView *k in in.subviews) {
        [tools removeAllObjects]; for (UIView *b in k.subviews) if ([b isKindOfClass:cButton] && !b.hidden && b.bounds.size.width > 4) [tools addObject:(UIButton *)b];
        if (tools.count > 1) { box = k; break; }
    }
    // Room for the bar only where the screen has no button under it.
    if (!Use(bar) || !box || tools.count < 2 || tools.count > 5 || bar.bounds.size.height < kToolBar + 10 || Notches(bar)) { Clear(bar); return; }
    [bar layoutIfNeeded]; [box layoutIfNeeded];
    [tools sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) { return [@(a.center.x) compare:@(b.center.x)]; }];
    CGFloat w = (tools.count - 1) * kToolEach + 2 * kToolEnd, mid = [box convertPoint:CGPointMake((tools.firstObject.center.x + tools.lastObject.center.x) / 2, 0) toView:bar].x;
    CGFloat alpha = box.hidden ? 0 : box.alpha; RGEditRow *r = RowOf(bar, 1); Put(r.glass[0], bar, in, CGRectMake(mid - w / 2, 1, w, kToolBar), alpha);
    for (NSUInteger i = 0; i < tools.count; i++) {
        CGPoint p = [bar convertPoint:CGPointMake(mid - w / 2 + kToolEnd + i * kToolEach, 32) toView:box]; Move(tools[i], p.x, p.y);
        UIView *t = Of(tools[i], @"selectionIndicator"); if (t.bounds.size.height > 2) Move(t, t.center.x, 1 + 6 - 32 + tools[i].bounds.size.height / 2);   // the little triangle, inside
    }
}

static void Look(UIView *bar) {
    static BOOL busy; if (busy || !bar.window) return; busy = YES;
    [UIView performWithoutAnimation:^{
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        TRY(if ([bar isKindOfClass:cTop]) Top(bar); else Bottom(bar));
        [CATransaction commit];
    }];
    busy = NO;
}
static void Watch(UIView *bar) {
    static CFRunLoopObserverRef o; if (!sBars) sBars = [NSHashTable weakObjectsHashTable];
    [sBars addObject:bar]; if (o) return;
    // Before each frame while the editor is there: iOS changes, moves and colours the buttons with every page.
    o = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting | kCFRunLoopExit, true, 1000009, ^(CFRunLoopObserverRef x, CFRunLoopActivity a) {
        if (sBars.count) for (UIView *b in sBars.allObjects) if (b.window) Look(b);
    });
    CFRunLoopAddObserver(CFRunLoopGetMain(), o, kCFRunLoopCommonModes);
}

// Undo, redo and the three dots stand in circles on iOS 17. In a capsule of glass they don't.
static NSString *Bare(NSString *n) {
    if (!RG.enabled || !RG.appOn || ![n isKindOfClass:NSString.class]) return n;
    return [@{ @"arrow.uturn.backward.circle": @"arrow.uturn.backward", @"arrow.uturn.forward.circle": @"arrow.uturn.forward", @"ellipsis.circle": @"ellipsis" } objectForKey:n] ?: n;
}

%group Editor
%hook PUPhotoEditToolbar
- (void)didMoveToWindow { %orig; if (((UIView *)self).window) { Watch((UIView *)self); Look((UIView *)self); } }
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {   // Auto on the picture is outside of the bar
    TRY({
        UIView *me = (UIView *)self, *in = [me isKindOfClass:cTop] ? Of(me, @"mainToolbarContainer") : nil;
        if (cExtra) for (UIView *k in in.subviews) if ([k isKindOfClass:cExtra] && objc_getAssociatedObject(k, &kMoved) && !k.hidden && k.alpha > .02 && k.userInteractionEnabled && CGRectContainsPoint(CGRectInset(k.bounds, -6, -8), [k convertPoint:p fromView:me])) return k;
        if (in && LiesTop(me) && e.type != UIEventTypeHover && fabs(p.y - kSideY) < kRound / 2 + 4) {   // the row is lower than the bar itself
            NSMutableArray<UIView *> *all = [in.subviews mutableCopy]; [all addObjectsFromArray:Notches(me) ?: @[]];
            for (UIView *k in all) {
                if (![k isKindOfClass:UIControl.class] || !objc_getAssociatedObject(k, &kMoved) || k.hidden || k.alpha < .02 || !k.userInteractionEnabled) continue;
                CGPoint q = [k convertPoint:p fromView:me]; CGFloat half = [k isKindOfClass:cNotch] ? kRound / 2 + 5 : Share(k) / 2;
                if (fabs(q.x - k.bounds.size.width / 2) <= half && fabs(q.y - k.bounds.size.height / 2) <= kRound / 2 + 5) return ((UIControl *)k).enabled ? k : me;
            }
        }
    });
    return %orig;
}
%end
%hook PUPhotoEditTitledNotchButton
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)e {   // as wide as the circle, not as the word was
    UIView *me = (UIView *)self; if (!objc_getAssociatedObject(me, &kMoved)) return %orig;
    return fabs(p.x - me.bounds.size.width / 2) < kRound / 2 + 6 && fabs(p.y - me.bounds.size.height / 2) < kRound / 2 + 6;
}
%end
%end
// Closed with the phone turned: the photo's page covers the editor at once. A picture of the two bars stays for a moment and fades.
%group EditorCloses
%hook PUPhotoEditViewController
- (void)viewWillDisappear:(BOOL)animated {
    TRY({
        UIViewController *me = (UIViewController *)self; UIWindow *w = me.viewIfLoaded.window;
        if (animated && w && (me.isMovingFromParentViewController || me.isBeingDismissed)) for (UIView *b in sBars.allObjects) {
            if (b.window != w || !Lies(b) || ![b isDescendantOfView:me.view]) continue;
            CGRect f = [b isKindOfClass:cTop] ? CGRectMake(0, 0, w.bounds.size.width, kSideY + kRound / 2 + 2) : CGRectZero;
            if (CGRectIsEmpty(f)) { RGEditRow *r = objc_getAssociatedObject(b, &kRow); RGGlassView *g = r.glass.firstObject; if (!g || g.hidden) continue; f = CGRectInset([g convertRect:g.bounds toView:w], -1, -1); }
            UIView *p = [me.view resizableSnapshotViewFromRect:[w convertRect:f toView:me.view] afterScreenUpdates:NO withCapInsets:UIEdgeInsetsZero]; if (!p) continue;
            p.frame = f; p.userInteractionEnabled = NO; [w addSubview:p];
            [UIView animateWithDuration:.2 delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction animations:^{ p.alpha = 0; } completion:^(BOOL done) { [p removeFromSuperview]; }];
        }
    });
    %orig;
}
%end
%end
// A new page's name and buttons came in while the frame was being made, after the look before it: the name stood there for a frame (0.3.49).
%group EditorPages
%hook PUPhotoEditButtonCenteredToolbar
- (void)setCenterView:(UIView *)c leadingViews:(NSArray *)l trailingViews:(NSArray *)t {
    TRY(if ([c isKindOfClass:UILabel.class] && Use((UIView *)self)) Hide(c, YES));
    %orig;
    Look((UIView *)self);
}
%end
%end
%group EditorNames
%hook PUPhotoEditToolbarButton
+ (id)buttonWithImageNamed:(NSString *)n selectedImageNamed:(NSString *)s accessibilityLabel:(id)l spec:(id)x { return %orig(Bare(n), Bare(s), l, x); }
- (void)setSelectedGlyphName:(NSString *)n { %orig(Bare(n)); }
- (void)setUnselectedGlyphName:(NSString *)n { %orig(Bare(n)); }
%end
%end

void RGStartPhotoEditor(void) {
    cTop = NSClassFromString(@"PUPhotoEditButtonCenteredToolbar"); cBottom = NSClassFromString(@"PUPhotoEditToolbar"); cButton = NSClassFromString(@"PUPhotoEditToolbarButton");
    cNotch = NSClassFromString(@"PUPhotoEditTitledNotchButton"); cExtra = NSClassFromString(@"PUPhotoEditToolActivationButton");
    if (!cTop || !cBottom || !cButton || !cNotch || ![cBottom instancesRespondToSelector:NSSelectorFromString(@"mainToolbarContainer")] || ![cTop isSubclassOfClass:cBottom] || ![cButton isSubclassOfClass:UIButton.class]) return;
    %init(Editor);
    if ([NSClassFromString(@"PUPhotoEditViewController") isSubclassOfClass:UIViewController.class]) %init(EditorCloses);
    if ([cTop instancesRespondToSelector:@selector(setCenterView:leadingViews:trailingViews:)]) %init(EditorPages);
    if ([cButton respondsToSelector:@selector(buttonWithImageNamed:selectedImageNamed:accessibilityLabel:spec:)] && [cButton instancesRespondToSelector:@selector(setSelectedGlyphName:)] && [cButton instancesRespondToSelector:@selector(setUnselectedGlyphName:)]) %init(EditorNames);
}

NSString *RGPhotoEditNote(void) { return [NSString stringWithFormat:@"editor sideways: %@ to the front %d wrong %@", sSide ?: @"-", sFront, sWrong ?: @"-"]; }
