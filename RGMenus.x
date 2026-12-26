// Reglass, Phase 2: iOS 27's menus (the "..." buttons, holding something down).
//
// iOS's menu stays as it is: its rows, their height, scrolling, submenus and touches. Changed are the
// glass it stands on, where the symbols and the words are, and the lines between the rows. Every place
// is worked out from the menu itself, never from the last change, so nothing can add up.
#import "RGShared.h"
#import <objc/runtime.h>

static char kGlassKey, kLineKey;
static NSHashTable<UIView *> *gMenus;

// Measured on iOS 27.0.1, in points: the middle of the symbols, the start of the words, the corners.
static const CGFloat kIcon = 39, kText = 64, kTightIcon = 29, kTightText = 50, kPlainText = 24, kCorner = 34, kMore = 5, kLineInset = 24;

static BOOL On(void) { return RG.enabled && RG.appOn && RG.menus; }
static BOOL Named(UIView *v, NSString *n) { return [NSStringFromClass(v.class) isEqualToString:n]; }
static void Safe(void (^work)(void)) { RGGuardWorking(); @try { work(); } @catch (NSException *e) { NSLog(@"[Reglass] %@", e); } }

static UIView *Find(UIView *v, Class c, int depth) {
    for (UIView *s in v.subviews) {
        if ([s isKindOfClass:c]) return s;
        UIView *f = depth > 0 ? Find(s, c, depth - 1) : nil;
        if (f) return f;
    }
    return nil;
}

static UIView *ListOf(UIView *v) {
    for (int i = 0; v && i < 8; i++, v = v.superview) if (Named(v, @"_UIContextMenuListView")) return v;
    return nil;
}

static NSString *SymbolName(UIImage *i) {
    if (!i.isSymbolImage) return nil;
    NSString *n = nil;
    @try { n = [i.imageAsset valueForKey:@"assetName"]; } @catch (NSException *e) {}
    return [n isKindOfClass:NSString.class] ? n : nil;
}

// ------------------------------------------------------------------- rows ---

typedef struct { __unsafe_unretained UIImageView *icon, *state; __unsafe_unretained UIView *text; BOOL arrow; } RGRow;

// The parts of a full row; NO for anything built differently (small rows of symbols, an app's own).
static BOOL Parts(UIView *content, RGRow *r) {
    CGFloat w = content.bounds.size.width;
    r->icon = r->state = nil; r->text = nil; r->arrow = NO;
    for (UIView *k in content.subviews) {
        if (k.hidden) continue;
        if ([k isKindOfClass:UIImageView.class]) {
            if (!((UIImageView *)k).image) continue;
            // By where iOS put it, without our move.
            if (k.center.x > w * .7 && !r->icon) r->icon = (UIImageView *)k;
            else if (k.center.x < w * .3 && !r->state) { r->state = (UIImageView *)k; r->arrow = [SymbolName(((UIImageView *)k).image) hasPrefix:@"chevron"]; }
            else return NO;
        } else if ([k isKindOfClass:UIStackView.class] && !r->text) r->text = k;
    }
    return r->text != nil;
}

static UIView *Content(UIView *cell) {
    for (UIView *k in cell.subviews) if (Named(k, @"_UIContextMenuCellContentView")) return k;
    return nil;
}

static void MoveTo(UIView *v, CGFloat x) {   // its middle; sideways only
    CGFloat dx = x - v.center.x;
    if (fabs(v.transform.tx - dx) > .25 || v.transform.ty != 0) v.transform = CGAffineTransformMakeTranslation(dx, 0);
}

static void PutBack(UIView *content) {
    for (UIView *k in content.subviews) if (!CGAffineTransformIsIdentity(k.transform) && ([k isKindOfClass:UIImageView.class] || [k isKindOfClass:UIStackView.class])) k.transform = CGAffineTransformIdentity;
}

static NSArray<UIView *> *Rows(UIView *collection, CGFloat width) {
    NSMutableArray *a = [NSMutableArray new];
    for (UIView *c in collection.subviews) {
        if (!Named(c, @"_UIContextMenuCell") || c.hidden || fabs(c.bounds.size.width - width) > 1) continue;
        UIView *k = Content(c);
        if (k && k.bounds.size.width > width - 2) [a addObject:k];
    }
    return a;
}

// How wide the words really are: without a symbol next to them their box fills the whole row.
static CGFloat Words(UIView *v) {
    CGFloat w = 0;
    for (UIView *k in v.subviews) {
        if (k.hidden) continue;
        if ([k isKindOfClass:UILabel.class]) { if (((UILabel *)k).text.length) w = MAX(w, MIN(k.bounds.size.width, ceil(((UILabel *)k).intrinsicContentSize.width))); }
        else w = MAX(w, Words(k));
    }
    return w;
}

static void PlaceRows(UIView *list, UIView *collection) {
    CGFloat width = list.bounds.size.width;
    NSArray<UIView *> *rows = Rows(collection, width);
    BOOL icons = NO, checks = NO, ok = list.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionLeftToRight;
    CGFloat widest = 0;
    for (UIView *c in rows) {
        RGRow r;
        if (!Parts(c, &r)) { ok = NO; break; }
        if (r.icon) icons = YES;
        if (r.state && !r.arrow) checks = YES;
        widest = MAX(widest, Words(r.text) + (r.arrow ? 26 : 0));
    }
    CGFloat icon = kIcon, text = icons ? kText : kPlainText, shift = checks ? 16 : 0;
    if (text + shift + widest > width - 14) { icon = kTightIcon; text = icons ? kTightText : 16; shift = checks ? 14 : 0; }
    if (text + shift + widest > width - 8) ok = NO;   // very long words: iOS's own places
    for (UIView *c in rows) {
        RGRow r;
        if (!ok || !Parts(c, &r)) { PutBack(c); continue; }
        if (r.icon) MoveTo(r.icon, icon + shift);
        if (r.state) MoveTo(r.state, r.arrow ? width - 28 : 19);
        MoveTo(r.text, text + shift + r.text.bounds.size.width / 2);
    }
}

// ------------------------------------------------------------------ lines ---

// None between rows; between groups a thin one instead of a wide dark gap.
static void Lines(UIView *collection, CGFloat width) {
    for (UIView *k in collection.subviews) {
        if (Named(k, @"_UIContextMenuReusableSeparatorView")) { if (k.alpha > 0) k.alpha = 0; continue; }
        if (!Named(k, @"UICollectionReusableView") || k.bounds.size.height < 3 || k.bounds.size.height > 14 || k.bounds.size.width < width - 1) continue;
        if (k.backgroundColor && CGColorGetAlpha(k.backgroundColor.CGColor) > 0) k.backgroundColor = UIColor.clearColor;
        UIView *l = objc_getAssociatedObject(k, &kLineKey);
        if (!l) {
            l = [UIView new];
            l.userInteractionEnabled = NO;
            l.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) { return [UIColor colorWithWhite:t.userInterfaceStyle == UIUserInterfaceStyleDark ? 1 : 0 alpha:.1]; }];
            objc_setAssociatedObject(k, &kLineKey, l, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (l.superview != k) [k addSubview:l];
        CGRect f = CGRectMake(kLineInset, k.bounds.size.height / 2 - .5, width - 2 * kLineInset, 1);
        if (!CGRectEqualToRect(l.frame, f)) l.frame = f;
    }
}

// ------------------------------------------------------------------- menu ---

// GlassKit 27 draws its own bright edge on menus, on the list and along the shape the rows are cut to.
static void NoOtherEdge(CALayer *l, int depth) {
    for (CALayer *k in l.sublayers) {
        if ([k.name hasPrefix:@"GK27"]) { if (k.opacity > 0) k.opacity = 0; }
        else if (depth > 0) NoOtherEdge(k, depth - 1);
    }
}

static void DressMenu(UIView *list) {
    if (!On() || !list.window || list.bounds.size.width < 120 || list.bounds.size.height < 30) return;
    UIView *collection = Find(list, UICollectionView.class, 3), *clip = collection.superview;
    if (!collection || clip.superview != list) return;   // built differently: iOS's own look
    UIVisualEffectView *blur = nil;
    for (UIView *k in clip.subviews) if ([k isKindOfClass:UIVisualEffectView.class] && k.bounds.size.width > clip.bounds.size.width - 2) blur = (UIVisualEffectView *)k;
    if (!blur) return;
    RGGlassView *g = objc_getAssociatedObject(list, &kGlassKey);
    CGRect f = CGRectInset(clip.frame, 0, -kMore);
    if (g.superview != list) {
        if (!g) {
            g = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
            g.corner = kCorner;
            objc_setAssociatedObject(list, &kGlassKey, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [UIView performWithoutAnimation:^{ g.frame = f; [list insertSubview:g belowSubview:clip]; [g layoutIfNeeded]; }];
    } else if (!CGRectEqualToRect(g.frame, f)) { g.frame = f; [g layoutIfNeeded]; }   // grows along when iOS animates the menu
    [UIView performWithoutAnimation:^{
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        if (!blur.hidden) blur.hidden = YES;
        for (UIView *k in list.subviews) if (Named(k, @"_UICutoutShadowView") && !k.hidden) k.hidden = YES;   // cut out for the old corners
        NoOtherEdge(list.layer, 5);
        // What a finger lights up stays inside the corners.
        // Not an outline: GlassKit 27 draws its edge along any outline a blur is cut to.
        CALayer *m = [clip.layer.mask.name isEqualToString:@"RGMenu"] ? clip.layer.mask : nil;
        if (!m) { m = [CALayer layer]; m.name = @"RGMenu"; m.backgroundColor = UIColor.blackColor.CGColor; m.cornerRadius = kCorner; clip.layer.mask = m; }
        CGRect shape = CGRectInset(clip.bounds, 0, -kMore);
        if (!CGRectEqualToRect(m.frame, shape)) m.frame = shape;
        PlaceRows(list, collection);
        Lines(collection, list.bounds.size.width);
        [CATransaction commit];
    }];
}

%group Menus
%hook _UIContextMenuListView
- (void)layoutSubviews {
    %orig;
    UIView *me = (UIView *)self;
    if (!gMenus) gMenus = [NSHashTable weakObjectsHashTable];
    [gMenus addObject:me];
    Safe(^{ DressMenu(me); });
}
%end
%hook _UIContextMenuCellContentView
- (void)layoutSubviews {   // a row that comes in while scrolling, or gets a check mark
    %orig;
    UIView *list = ListOf((UIView *)self);
    if (list && [gMenus containsObject:list]) Safe(^{ [UIView performWithoutAnimation:^{ PlaceRows(list, Find(list, UICollectionView.class, 3)); }]; });
}
%end
%end

// Before each frame while a menu is open: iOS puts rows and lines in without laying the menu out.
static void WatchMenus(void) {
    CFRunLoopObserverRef o = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting, true, 1000005, ^(CFRunLoopObserverRef ob, CFRunLoopActivity a) {
        if (!gMenus.count) return;
        for (UIView *m in gMenus.allObjects) if (m.window) Safe(^{ DressMenu(m); });
    });
    CFRunLoopAddObserver(CFRunLoopGetMain(), o, kCFRunLoopCommonModes);
    CFRelease(o);
}

// Called while the app is loading: nothing here may ask UIKit anything.
void RGStartMenus(void) {
    if (!NSClassFromString(@"_UIContextMenuListView") || !NSClassFromString(@"_UIContextMenuCellContentView")) return;
    %init(Menus);
    WatchMenus();
}
