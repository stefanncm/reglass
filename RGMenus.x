// Reglass, Phase 2: iOS 27's menus (the "..." buttons, holding something down).
//
// iOS's menu stays as it is: its rows, their height, scrolling, submenus and touches. Changed are the
// glass it stands on, where the symbols and the words are, and the lines between the rows. Every place
// is worked out from the menu itself, never from the last change, so nothing can add up.
#import "RGShared.h"
#import <objc/runtime.h>

static char kGlassKey, kLineKey, kHomeKey, kPlacesKey, kPhaseKey, kAwayKey;
static NSHashTable<UIView *> *gMenus, *gAway;

// Measured on iOS 27.0.1, in points: the middle of the symbols, the start of the words, the corners.
static const CGFloat kIcon = 39, kText = 64, kTightIcon = 29, kTightText = 50, kPlainText = 28.5, kCorner = 34, kMore = 5, kLineInset = 24;

static BOOL On(void) { return RG.enabled && (RGInHome ? RG.iconMenu : RG.appOn && RG.menus); }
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

typedef struct { __unsafe_unretained UIImageView *icon, *other, *state; __unsafe_unretained UIView *text; BOOL arrow; } RGRow;

// The arrow is moved by its place, not by a transform: iOS turns it with one while a submenu opens and
// closes, and the arrow flew across the menu (0.2.3). Remembered: where iOS had it, where we put it.
static CGFloat HomeX(UIView *v) {
    NSArray *h = objc_getAssociatedObject(v, &kHomeKey);
    return h && fabs([h[1] doubleValue] - v.center.x) < .6 ? [h[0] doubleValue] : v.center.x;
}

static void PlaceArrow(UIView *v, CGFloat x) {
    CGFloat home = HomeX(v);
    if (x < 0) x = home;
    if (fabs(v.transform.tx) > .25) { CGAffineTransform t = v.transform; t.tx = 0; v.transform = t; }
    if (fabs(v.center.x - x) < .25) return;
    v.center = CGPointMake(x, v.center.y);
    objc_setAssociatedObject(v, &kHomeKey, @[ @(home), @(x) ], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    for (NSString *k in v.layer.animationKeys) if ([k hasPrefix:@"position"]) [v.layer removeAnimationForKey:k];
}

// The parts of a full row; NO for anything built differently (small rows of symbols, an app's own).
static BOOL Parts(UIView *content, RGRow *r) {
    CGFloat w = content.bounds.size.width;
    r->icon = r->other = r->state = nil; r->text = nil; r->arrow = NO;
    for (UIView *k in content.subviews) {
        if (k.hidden) continue;
        if ([k isKindOfClass:UIImageView.class]) {
            if (!((UIImageView *)k).image) continue;
            // By where iOS put it, without our move.
            CGFloat x = HomeX(k);
            if (x > w * .7 && !r->icon) r->icon = (UIImageView *)k;
            else if (x > w * .7 && !r->other) r->other = (UIImageView *)k;   // a submenu's title fades from one to another
            else if (x < w * .3 && !r->state) { r->state = (UIImageView *)k; r->arrow = [SymbolName(((UIImageView *)k).image) hasPrefix:@"chevron"]; }
            else return NO;
        } else if ([k isKindOfClass:UIStackView.class] && !r->text) r->text = k;
        else if (Named(k, @"_UISlotView")) return NO;   // Paste: iOS draws that one outside the app, always its own way
    }
    return r->text != nil;
}

static UIView *Content(UIView *cell) {
    for (UIView *k in cell.subviews) if (Named(k, @"_UIContextMenuCellContentView")) return k;
    return nil;
}

static void MoveTo(UIView *v, CGFloat x) {   // its middle; sideways only
    CGAffineTransform t = v.transform;   // iOS turns the arrow of an open submenu: that stays
    CGFloat dx = x - v.center.x;
    if (fabs(t.tx - dx) > .25) { t.tx = dx; v.transform = t; }
}

static void PutBack(UIView *content) {
    BOOL moved = NO;
    for (UIView *k in content.subviews) if ([k isKindOfClass:UIImageView.class] && objc_getAssociatedObject(k, &kHomeKey)) PlaceArrow(k, -1);
    for (UIView *k in content.subviews) if (fabs(k.transform.tx) > .25 && ([k isKindOfClass:UIImageView.class] || [k isKindOfClass:UIStackView.class])) { CGAffineTransform t = k.transform; t.tx = 0; k.transform = t; moved = YES; }
    if (moved) [content setNeedsLayout];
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

// Where things go in one menu. ok is NO where iOS's own places stay.
typedef struct { BOOL ok; CGFloat icon, text, shift, width, check; } RGPlaces;

static UIView *TitleOf(UIView *collection) {   // the title of an open submenu
    for (UIView *c in collection.subviews) if (Named(c, @"_UIContextMenuSubmenuTitleView") && !c.hidden) return c;
    return nil;
}

static BOOL PlacesOf(UIView *list, RGPlaces *p) {
    NSValue *v = objc_getAssociatedObject(list, &kPlacesKey);
    if (v) [v getValue:p size:sizeof *p];
    return v != nil;
}

// The menu a submenu was opened from: the list just under it.
static UIView *Parent(UIView *list) {
    UIView *found = nil;
    for (UIView *k in list.superview.subviews) { if (k == list) return found; if (Named(k, @"_UIContextMenuListView")) found = k; }
    return nil;
}

static void PlaceRow(UIView *content, RGPlaces p) {
    RGRow r;
    if (!p.ok || !Parts(content, &r)) { PutBack(content); return; }
    if (r.icon) MoveTo(r.icon, p.icon + p.shift);
    if (r.other) MoveTo(r.other, p.icon + p.shift);
    if (r.arrow) PlaceArrow(r.state, p.width - 31); else if (r.state) MoveTo(r.state, p.check);
    MoveTo(r.text, p.text + p.shift + r.text.bounds.size.width / 2);
}

static void PlaceRows(UIView *list, UIView *collection) {
    CGFloat width = list.bounds.size.width;
    NSArray<UIView *> *rows = Rows(collection, width);
    UIView *title = TitleOf(collection), *parent = title ? Parent(list) : nil;
    BOOL icons = NO, checks = NO, ok = list.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionLeftToRight;
    RGPlaces above;
    if (parent && PlacesOf(parent, &above) && !above.ok) ok = NO;   // the same places as the menu it comes from
    CGFloat widest = 0;
    for (UIView *c in title && Content(title) ? [rows arrayByAddingObject:Content(title)] : rows) {
        RGRow r;
        if (!Parts(c, &r)) { ok = NO; break; }
        if (r.icon) icons = YES;
        if (r.state && !r.arrow) checks = YES;
        widest = MAX(widest, Words(r.text) + (r.arrow ? 26 : 0));
    }
    CGFloat icon = kIcon, text = icons ? kText : kPlainText, shift = checks ? (icons ? 16 : 14.5) : 0, check = icons ? 19 : 27.75;
    if (text + shift + widest > width - 14) { icon = kTightIcon; text = icons ? kTightText : 16; shift = checks ? 14 : 0; check = 19; }
    if (text + shift + widest > width - 8) ok = NO;   // very long words: iOS's own places
    RGPlaces p = { ok, icon, text, shift, width, check };
    objc_setAssociatedObject(list, &kPlacesKey, [NSValue valueWithBytes:&p objCType:@encode(RGPlaces)], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    for (UIView *c in rows) PlaceRow(c, p);
    // The small title over a group.
    for (UIView *c in collection.subviews) if (Named(c, @"_UIContextMenuHeaderView"))
        for (UIView *l in c.subviews) if ([l isKindOfClass:UILabel.class] && ((UILabel *)l).textAlignment != NSTextAlignmentCenter && l.center.x - l.bounds.size.width / 2 < 60) MoveTo(l, ok ? text + shift + l.bounds.size.width / 2 : l.center.x);
}

// ------------------------------------------------------------------ lines ---

// None between rows; between groups a thin one instead of a wide dark gap.
static void ThinLine(UIView *in, CGFloat y, CGFloat width) {
    UIView *l = objc_getAssociatedObject(in, &kLineKey);
    if (!l) {
        l = [UIView new];
        l.userInteractionEnabled = NO;
        l.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) { return [UIColor colorWithWhite:t.userInterfaceStyle == UIUserInterfaceStyleDark ? 1 : 0 alpha:.1]; }];
        objc_setAssociatedObject(in, &kLineKey, l, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (l.superview != in) [in addSubview:l];
    CGRect f = CGRectMake(kLineInset, y, width - 2 * kLineInset, 1);
    if (!CGRectEqualToRect(l.frame, f)) l.frame = f;
}

static BOOL Closing(UIView *collection, UIView *title);
static void Lines(UIView *collection, CGFloat width) {
    // The title of an open submenu and of a group stand on the menu's own glass, not on a grey box. In a
    // menu that scrolls the box stays: the rows go under it.
    BOOL scrolls = !Closing(collection, TitleOf(collection)) && [collection isKindOfClass:UIScrollView.class] && ((UIScrollView *)collection).contentSize.height > collection.superview.bounds.size.height + 2;
    for (UIView *k in collection.subviews) {
        BOOL title = Named(k, @"_UIContextMenuSubmenuTitleView"), group = Named(k, @"_UIContextMenuHeaderView");
        if (title || group) {
            for (UIView *b in k.subviews) {
                if ([b isKindOfClass:UIVisualEffectView.class] && b.bounds.size.height > 4) { if (b.hidden != !scrolls) b.hidden = !scrolls; }
                else if (Named(b, @"_UIContextMenuSeparatorView") && b.alpha > 0) b.alpha = 0;
            }
            if (title) ThinLine(k, k.bounds.size.height - 1, width);
            continue;
        }
        if (Named(k, @"_UIContextMenuReusableSeparatorView")) { if (k.alpha > 0) k.alpha = 0; continue; }
        if (!Named(k, @"UICollectionReusableView") || k.bounds.size.height < 3 || k.bounds.size.height > 14 || k.bounds.size.width < width - 1) continue;
        if (k.backgroundColor && CGColorGetAlpha(k.backgroundColor.CGColor) > 0) k.backgroundColor = UIColor.clearColor;
        ThinLine(k, k.bounds.size.height / 2 - .5, width);
    }
}

// ------------------------------------------------------- opening and closing ---

// iOS closes a submenu by shrinking it to its title, over the row it came from.
static BOOL Closing(UIView *collection, UIView *title) { return title && collection.superview.bounds.size.height <= title.bounds.size.height + 3; }

// The title of a submenu starts where the symbols start when it has none itself.
static RGPlaces ForTitle(RGPlaces p, UIView *content) {
    RGRow r;
    if (p.ok && p.text >= kPlainText && Parts(content, &r) && !r.icon) { p.text = kPlainText; p.shift = 0; }
    return p;
}

// iOS lays the title out again while it moves: straight back to where it belongs at that moment.
static void KeepTitle(UIView *list, UIView *content) {
    RGPlaces own, above;
    UIView *parent = Parent(list);
    BOOL from = parent && PlacesOf(parent, &above);
    if (PlacesOf(list, &own)) PlaceRow(content, from && [objc_getAssociatedObject(list, &kPhaseKey) intValue] != 1 ? above : ForTitle(own, content));
}

static void FadeRows(UIView *collection, CGFloat alpha) {
    for (UIView *c in collection.subviews) if (Named(c, @"_UIContextMenuCell") || Named(c, @"_UIContextMenuHeaderView")) c.alpha = alpha;
}

static NSString *Text(UIView *v) {
    if ([v isKindOfClass:UILabel.class]) return ((UILabel *)v).text;
    for (UIView *k in v.subviews) { NSString *t = Text(k); if (t.length) return t; }
    return nil;
}

// The row a submenu was opened from. Its title stands for that row while it is open.
static UIView *SourceRow(UIView *list) {
    UIView *collection = Find(list, UICollectionView.class, 3), *title = TitleOf(collection), *content = title ? Content(title) : nil, *parent = Parent(list);
    NSString *name = content ? Text(content) : nil;
    if (!name.length || !parent) return nil;
    UIView *found = nil;
    for (UIView *c in Rows(Find(parent, UICollectionView.class, 3), parent.bounds.size.width)) {
        if (![Text(c) isEqualToString:name]) continue;
        for (UIView *k in c.subviews) if ([k isKindOfClass:UIImageView.class] && [SymbolName(((UIImageView *)k).image) hasPrefix:@"chevron"]) return c;
        if (!found) found = c;
    }
    return found;
}

// That row is out of sight as long as the submenu is there: both were seen, a little apart (0.2.4).
// Worked out anew every time, so a row comes back however the submenu went.
static void OneTitle(void) {
    NSMutableArray<UIView *> *away = [NSMutableArray new];
    if (On()) for (UIView *m in gMenus.allObjects) {
        if (!m.window || m.hidden || m.alpha < .5 || ![objc_getAssociatedObject(m, &kGlassKey) superview]) continue;
        UIView *r = SourceRow(m);
        if (r) [away addObject:r];
    }
    if (!away.count && !gAway.count) return;
    if (!gAway) gAway = [NSHashTable weakObjectsHashTable];
    [UIView performWithoutAnimation:^{
        for (UIView *r in gAway.allObjects) if (![away containsObject:r]) {
            r.alpha = [objc_getAssociatedObject(r, &kAwayKey) doubleValue];
            objc_setAssociatedObject(r, &kAwayKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [gAway removeObject:r];
        }
        for (UIView *r in away) {
            if (![gAway containsObject:r]) { objc_setAssociatedObject(r, &kAwayKey, @(r.alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC); [gAway addObject:r]; }
            if (r.alpha > 0) r.alpha = 0;
        }
    }];
}

// The title starts and ends exactly where the row stands in the menu below, and glides to its place in
// the submenu in between; the glass comes and goes softly. phase: 1 open, 2 closing.
static void MoveTitle(UIView *list, UIView *collection, RGGlassView *g) {
    UIView *title = TitleOf(collection), *content = title ? Content(title) : nil, *parent = Parent(list);
    if (!content) return;
    RGPlaces own, above;
    if (!PlacesOf(list, &own)) return;
    BOOL from = parent && PlacesOf(parent, &above);
    int was = [objc_getAssociatedObject(list, &kPhaseKey) intValue], now = Closing(collection, title) ? 2 : 1;
    UIView *line = objc_getAssociatedObject(title, &kLineKey);
    if (!was) {
        if (from) [UIView performWithoutAnimation:^{ PlaceRow(content, above); g.strength = g.edgeStrength = 0; line.alpha = 0; }];
        if (now == 2) return;   // iOS first makes it as small as the row, then lets it grow
    }
    if (was != now) objc_setAssociatedObject(list, &kPhaseKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    RGPlaces p = now == 2 && from ? above : ForTitle(own, content);
    void (^place)(void) = ^{ PlaceRow(content, p); };
    if (was == now || !from) { [UIView performWithoutAnimation:place]; return; }
    UIViewAnimationOptions o = UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction;
    [UIView animateWithDuration:.32 delay:0 options:o | UIViewAnimationOptionCurveEaseOut animations:place completion:nil];
    if (now == 1) {
        if (was == 2) FadeRows(collection, 1);
        [UIView animateWithDuration:.09 delay:0 options:o animations:^{ g.strength = g.edgeStrength = 1; line.alpha = 1; } completion:nil];
        return;
    }
    // The edge and the other rows go first, so that there is only one of each when the menu below shows.
    [UIView animateWithDuration:.18 delay:0 options:o animations:^{ g.edgeStrength = 0; line.alpha = 0; FadeRows(collection, 0); } completion:nil];
    [UIView animateWithDuration:.2 delay:.18 options:o animations:^{ g.strength = 0; } completion:nil];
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
    BOOL submenu = TitleOf(collection) != nil;
    if (g && g.keepsEdge != submenu) { g.keepsEdge = submenu; [g setNeedsLayout]; }
    if (g.superview != list) {
        if (!g) {
            g = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
            g.corner = kCorner;
            g.keepsEdge = submenu;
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
        BOOL closing = Closing(collection, TitleOf(collection));
        if (closing && m) { clip.layer.mask = nil; m = nil; }   // the rows go as the menu shrinks, not all at once
        if (!m && !closing) { m = [CALayer layer]; m.name = @"RGMenu"; m.backgroundColor = UIColor.blackColor.CGColor; m.cornerRadius = kCorner; clip.layer.mask = m; }
        CGRect shape = CGRectInset(clip.bounds, 0, -kMore);
        if (m && !CGRectEqualToRect(m.frame, shape)) m.frame = shape;
        PlaceRows(list, collection);
        Lines(collection, list.bounds.size.width);
        [CATransaction commit];
    }];
    MoveTitle(list, collection, g);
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
    UIView *me = (UIView *)self;
    if (list && [gMenus containsObject:list]) Safe(^{ [UIView performWithoutAnimation:^{
        UIView *collection = Find(list, UICollectionView.class, 3), *title = TitleOf(collection);
        PlaceRows(list, collection);
        if (title && Content(title) == me) KeepTitle(list, me);
    }]; });
}
%end
%end

// ------------------------------------------- the row that was held down ---

// While its menu is open, iOS counts a row as "raised" (a trait), and its background colour turns itself
// from black to grey there, until the whole closing animation is over, half a second after the menu can
// be seen. Nobody paints it: the same colour just means grey on something raised. So the row gets a
// colour that can't change as long as the menu is there, and its own one back afterwards.
@interface UICollectionViewCell (RGMenuRow)
- (long long)_contextMenuGroupLocation;
- (void)_setContextMenuGroupLocation:(long long)location;
@end
@interface UITableViewCell (RGMenuRow)
- (BOOL)_isShowingCompactContextMenu;
- (void)_setShowingCompactContextMenu:(BOOL)menu;
@end

static char kEndingKey;
static void SetEnding(UIView *list, BOOL on) { objc_setAssociatedObject(list, &kEndingKey, on ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
static BOOL Ending(UIView *cell, Class c) {
    UIView *v = cell.superview;
    for (int i = 0; v && i < 5 && ![v isKindOfClass:c]; i++) v = v.superview;
    return v && objc_getAssociatedObject(v, &kEndingKey);
}

static __weak UIView *gRowList;
static NSIndexPath *gRowPath;
static BOOL gRowPlain, gRowOwn;
static int gRowTurn;   // counts the menus, so that nothing left from the last one touches the next
static UIColor *gRowColour, *gRowReal, *gRowCard;   // shown, its own, and for the picture of it next to the menu
static NSString *gRowNote;   // for the diagnostics

static UIView *RowAt(UIView *list, NSIndexPath *p) {
    if (!p) return nil;
    return [list isKindOfClass:UICollectionView.class] ? [(UICollectionView *)list cellForItemAtIndexPath:p] : [list isKindOfClass:UITableView.class] ? [(UITableView *)list cellForRowAtIndexPath:p] : nil;
}

static UIView *Painted(UIView *v, int depth) {
    if (v.backgroundColor && CGColorGetAlpha(v.backgroundColor.CGColor) > .01) return v;
    if (depth > 0) for (UIView *k in v.subviews) { UIView *f = Painted(k, depth - 1); if (f) return f; }
    return nil;
}

static UIView *Backing(UIView *cell) {   // the view iOS draws a row's background with
    for (UIView *k in cell.subviews) if (Named(k, @"_UISystemBackgroundView") && k.subviews.count) return k.subviews.firstObject;
    return cell.backgroundColor ? cell : nil;
}

static NSString *ColourName(UIColor *c, UIView *v) {
    CGFloat p[4] = { 0, 0, 0, 0 };
    if (c) [[c resolvedColorWithTraitCollection:v.traitCollection] getRed:p green:p + 1 blue:p + 2 alpha:p + 3];
    return p[3] < .01 ? @"none" : [NSString stringWithFormat:@"%.2f %.2f %.2f %.2f", p[0], p[1], p[2], p[3]];
}

// The background the other rows have, if it is the same for all of them.
static UIColor *Usual(UIView *list, UIView *cell) {
    NSMutableSet *names = [NSMutableSet new]; NSMutableDictionary *colours = [NSMutableDictionary new];
    for (UIView *c in ((UICollectionView *)list).visibleCells) {
        UIView *k = c == cell || c.class != cell.class ? nil : Backing(c);
        if (!k) continue;
        NSString *n = ColourName(k.backgroundColor, k);
        [names addObject:n]; colours[n] = k.backgroundColor ?: UIColor.clearColor;
    }
    return names.count == 1 ? colours[names.anyObject] : nil;
}

static NSString *RowState(UIView *cell) {
    long long at = [cell respondsToSelector:@selector(_contextMenuGroupLocation)] ? [(UICollectionViewCell *)cell _contextMenuGroupLocation] : -1;
    UIView *k = Backing(cell);
    return [NSString stringWithFormat:@"%@ lit %d chosen %d group %lld raised %d back %@ %@ painted %@", NSStringFromClass(cell.class), [(UICollectionViewCell *)cell isHighlighted], [(UICollectionViewCell *)cell isSelected], at, cell.traitCollection.userInterfaceLevel == UIUserInterfaceLevelElevated, NSStringFromClass(k.class), ColourName(k.backgroundColor, cell), ColourName(Painted(cell, 3).backgroundColor, cell)];
}

static void RowOver(void);
static void RowHeld(UIView *view, CGPoint (^where)(UIView *list)) {
    gRowTurn++;
    RowOver(); gRowPath = nil; gRowList = nil;
    if (!On()) return;
    UIView *list = view;
    for (int i = 0; list && i < 12 && ![list isKindOfClass:UICollectionView.class] && ![list isKindOfClass:UITableView.class]; i++) list = list.superview;
    if (!list) { gRowNote = [NSString stringWithFormat:@"no list around %@", NSStringFromClass(view.class)]; return; }
    CGPoint p = where(list);
    gRowPath = [list isKindOfClass:UITableView.class] ? [(UITableView *)list indexPathForRowAtPoint:p] : [(UICollectionView *)list indexPathForItemAtPoint:p];
    gRowList = list;
    gRowOwn = view == list || [view isKindOfClass:UICollectionViewCell.class] || [view isKindOfClass:UITableViewCell.class];
    UIView *cell = RowAt(list, gRowPath);
    gRowNote = [NSString stringWithFormat:@"menu on %@ in %@ at {%.0f %.0f}: %@", NSStringFromClass(view.class), NSStringFromClass(list.class), p.x, p.y, cell ? RowState(cell) : @"no row there"];
}

static UIColor *Raised(UIColor *c, UIView *v, UIUserInterfaceLevel level) {   // c as it looks at that level, for good
    return [c resolvedColorWithTraitCollection:[UITraitCollection traitCollectionWithTraitsFromCollections:@[ v.traitCollection, [UITraitCollection traitCollectionWithUserInterfaceLevel:level] ]]];
}

// Is this the colour we gave the row? iOS hands out copies, so by what it looks like: ours is the same
// at both levels, the row's own one isn't.
static BOOL IsRowColour(UIColor *c, UIView *v) {
    NSString *ours = ColourName(gRowColour, v);
    return [ColourName(c ? Raised(c, v, UIUserInterfaceLevelBase) : nil, v) isEqualToString:ours] && [ColourName(c ? Raised(c, v, UIUserInterfaceLevelElevated) : nil, v) isEqualToString:ours];
}

// The picture of the row next to the menu shows the row itself, on a background of its own.
static void Cards(UIView *v, int depth) {
    if (Named(v, @"_UIPlatterTransformView")) {
        if (![ColourName(v.backgroundColor, v) isEqualToString:ColourName(gRowCard, v)]) v.backgroundColor = gRowCard;
        return;
    }
    if (depth > 0) for (UIView *k in v.subviews) Cards(k, depth - 1);
}

static void KeepRow(void) {   // before every frame
    if (!gRowPlain || !gRowColour) return;
    UIView *cell = RowAt(gRowList, gRowPath), *k = cell ? Backing(cell) : nil;
    if (!k || [(UICollectionViewCell *)cell isHighlighted]) return;   // a finger on it lights it up as ever
    [UIView performWithoutAnimation:^{
        if (!IsRowColour(k.backgroundColor, k)) {
            if (k.backgroundColor) gRowReal = k.backgroundColor;   // iOS or the app gave it a new one
            k.backgroundColor = gRowColour;
        }
        if (gRowCard) for (UIView *m in gMenus.allObjects) if (m.window) {
            UIView *top = m;
            for (int i = 0; top && i < 5 && !Named(top, @"_UIContextMenuPlatterTransitionView"); i++) top = top.superview;
            for (UIView *p in top.subviews) if (Named(p, @"_UIMorphingPlatterView")) Cards(p, 4);
        }
    }];
}

static void RowOver(void) {
    UIView *list = gRowList, *cell = gRowPlain ? RowAt(list, gRowPath) : nil, *k = cell ? Backing(cell) : nil;
    BOOL ours = k && gRowColour && IsRowColour(k.backgroundColor, k);
    if (ours && gRowReal) [UIView performWithoutAnimation:^{ k.backgroundColor = gRowReal; }];
    if (gRowPlain && cell) gRowNote = [NSString stringWithFormat:@"%@\n  over: %@", gRowNote, RowState(cell)];
    if (list) SetEnding(list, NO);
    gRowPlain = NO; gRowColour = gRowReal = gRowCard = nil;
}

static void RowPlain(void) {   // while the menu opens
    UIView *list = gRowList, *cell = RowAt(list, gRowPath), *k = cell ? Backing(cell) : nil;
    // A row that is chosen, or a button in a row with a menu of its own, keeps its colour.
    if (!On() || !k || !gRowOwn || gRowPlain || [(UICollectionViewCell *)cell isSelected]) return;
    UIColor *usual = Usual(list, cell) ?: [(UICollectionViewCell *)cell isHighlighted] ? nil : k.backgroundColor;
    if (!usual) return;
    gRowPlain = YES;
    SetEnding(list, YES);
    gRowReal = usual;
    UIColor *flat = Raised(usual, cell, UIUserInterfaceLevelBase), *raised = Raised(usual, cell, UIUserInterfaceLevelElevated);
    // Where the list has the same colour the row can do without one, and the picture of it stays grey.
    UIView *under = list;
    for (int i = 0; under && i < 8 && [ColourName(under.backgroundColor, under) isEqualToString:@"none"]; i++) under = under.superview;
    UIColor *behind = under.backgroundColor ? Raised(under.backgroundColor, under, UIUserInterfaceLevelBase) : nil;
    BOOL same = k != cell && [ColourName(flat, cell) isEqualToString:ColourName(behind, cell)];
    gRowColour = same ? [UIColor colorWithWhite:0 alpha:0] : [UIColor colorWithCGColor:flat.CGColor];
    gRowCard = same ? raised : nil;
    [UIView animateWithDuration:.2 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
        UICollectionViewCell *c = (UICollectionViewCell *)cell;   // a table's rows have the same names
        if (c.highlighted) c.highlighted = NO;
        if ([c respondsToSelector:@selector(_contextMenuGroupLocation)] && [c respondsToSelector:@selector(_setContextMenuGroupLocation:)] && [c _contextMenuGroupLocation]) [c _setContextMenuGroupLocation:0];
        UITableViewCell *t = (UITableViewCell *)cell;
        if ([t respondsToSelector:@selector(_isShowingCompactContextMenu)] && [t respondsToSelector:@selector(_setShowingCompactContextMenu:)] && [t _isShowingCompactContextMenu]) [t _setShowingCompactContextMenu:NO];
        [cell layoutIfNeeded];
        k.backgroundColor = gRowColour;
    } completion:nil];
    gRowNote = [NSString stringWithFormat:@"%@\n  usual %@, raised %@, list %@, after: %@", gRowNote, ColourName(flat, cell), ColourName(raised, cell), behind ? ColourName(behind, cell) : @"-", RowState(cell)];
}

// Its own colour back once iOS doesn't count it as raised any more, and never while a newer menu is open:
// the same row opened again within a second got its grey back that way, every second time (0.2.8).
static void RowOverSoon(int turn, int tries) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((tries ? .3 : .8) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (turn != gRowTurn || !gRowPlain) return;
        UIView *cell = RowAt(gRowList, gRowPath);
        if (cell && cell.traitCollection.userInterfaceLevel == UIUserInterfaceLevelElevated && cell.window.traitCollection.userInterfaceLevel != UIUserInterfaceLevelElevated && tries < 12) RowOverSoon(turn, tries + 1);
        else Safe(^{ RowOver(); });
    });
}

static void RowLetGo(void) {   // a while after the menu, when iOS doesn't count the row as raised any more
    if (!gRowPlain) return;
    UIView *cell = RowAt(gRowList, gRowPath);
    if (cell) gRowNote = [NSString stringWithFormat:@"%@\n  closing: %@", gRowNote, RowState(cell)];
    RowOverSoon(gRowTurn, 0);
}

NSString *RGMenuRowNote(void) { return gRowNote; }

@interface UIContextMenuInteraction (RGMenuRow)
- (id)_delegate_contextMenuInteractionWillDisplayForConfiguration:(id)c;
- (id)_delegate_contextMenuInteractionWillEndForConfiguration:(id)c presentation:(id)p;
@end

%group HeldRows
%hook UIContextMenuInteraction
- (id)_delegate_contextMenuInteractionWillDisplayForConfiguration:(id)c {
    UIContextMenuInteraction *me = self;
    Safe(^{ RowHeld(me.view, ^CGPoint(UIView *list) { return [me locationInView:list]; }); });
    id a = %orig;
    Safe(^{ RowPlain(); });
    return a;
}
%end
%hook UIContextMenuInteraction
- (id)_delegate_contextMenuInteractionWillEndForConfiguration:(id)c presentation:(id)p {
    id a = %orig;
    Safe(^{ RowLetGo(); });
    return a;
}
%end
%end

%group CollectionRows
%hook UICollectionViewCell
- (void)_setContextMenuGroupLocation:(long long)l { %orig(l && Ending(self, UICollectionView.class) ? 0 : l); }
%end
%end

%group TableRows
%hook UITableViewCell
- (void)_setShowingCompactContextMenu:(BOOL)m { %orig(m && !Ending(self, UITableView.class)); }
%end
%end

// Before each frame while a menu is open: iOS puts rows and lines in without laying the menu out.
static void WatchMenus(void) {
    CFRunLoopObserverRef o = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting, true, 1000005, ^(CFRunLoopObserverRef ob, CFRunLoopActivity a) {
        if (gRowPlain) Safe(^{ KeepRow(); });
        if (!gMenus.count) return;
        for (UIView *m in gMenus.allObjects) if (m.window) Safe(^{ DressMenu(m); });
        Safe(^{ OneTitle(); });
    });
    CFRunLoopAddObserver(CFRunLoopGetMain(), o, kCFRunLoopCommonModes);
    CFRelease(o);
}

static BOOL Has(Class c, SEL s) { return c && class_getInstanceMethod(c, s); }

// Called while the app is loading: nothing here may ask UIKit anything.
void RGStartMenus(void) {
    if (!NSClassFromString(@"_UIContextMenuListView") || !NSClassFromString(@"_UIContextMenuCellContentView")) return;
    %init(Menus);
    if (RGInHome) { WatchMenus(); return; }   // no rows to hold down there
    // Each only where this iOS has all of it.
    Class held = NSClassFromString(@"UIContextMenuInteraction");
    if (Has(held, @selector(_delegate_contextMenuInteractionWillDisplayForConfiguration:)) && Has(held, @selector(_delegate_contextMenuInteractionWillEndForConfiguration:presentation:))) %init(HeldRows);
    if (Has(NSClassFromString(@"UICollectionViewCell"), @selector(_setContextMenuGroupLocation:))) %init(CollectionRows);
    if (Has(NSClassFromString(@"UITableViewCell"), @selector(_setShowingCompactContextMenu:))) %init(TableRows);
    WatchMenus();
}
