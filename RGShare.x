// Reglass, Phase 2: iOS 27's share sheet, step 1.
//
// iOS 17 builds it in two places. The app that shares owns the sheet: here it becomes a card that
// doesn't touch the edges of the screen until it is pulled up. What is in it is drawn by a small helper
// app of iOS (on older versions by the app itself): there the buttons and lists change.
// Every part is looked up by name and left alone when it isn't there.
#import "RGShared.h"
#import <objc/runtime.h>
#import <objc/message.h>

static BOOL On(void) { return RG.enabled && RG.appOn && RG.share; }
static void Safe(void (^work)(void)) { RGGuardWorking(); @try { work(); } @catch (NSException *e) { NSLog(@"[Reglass] %@", e); } }
static id Value(id o, NSString *key) { @try { return [o respondsToSelector:NSSelectorFromString(key)] ? [o valueForKey:key] : nil; } @catch (NSException *e) { return nil; } }
static UIView *ViewOf(id o, NSString *key) { id v = Value(o, key); return [v isKindOfClass:UIView.class] ? v : nil; }
static id Inside(id o, const char *ivar, Class c) {
    Ivar i = o ? class_getInstanceVariable(object_getClass(o), ivar) : NULL;
    id v = i ? object_getIvar(o, i) : nil;
    return [v isKindOfClass:c] ? v : nil;
}
static BOOL Owns(Class c, NSString *sel) {
    SEL s = NSSelectorFromString(sel);
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    return m && m != class_getInstanceMethod(class_getSuperclass(c), s);
}

// ---------------------------------------------------------------- the card ---

static const CGFloat kGap = 9, kLowest = .64, kHighest = .82;   // from the edges; how much of the screen the sheet covers when it is a card, and when it isn't any more
static char kShareKey, kEdgeKey, kClipKey, kOldKey;
static NSHashTable<UIView *> *gCards;

static UIViewController *Sharer(UIView *drop) {
    static Class c; if (!c) c = NSClassFromString(@"UIActivityViewController");
    if (!c) return nil;
    id d = Value(drop, @"_delegate");
    if ([d isKindOfClass:UIPresentationController.class]) {
        UIViewController *p = [(UIPresentationController *)d presentedViewController];
        return [p isKindOfClass:c] ? p : nil;
    }
    for (UIView *v = ViewOf(drop, @"contentView"); v; v = v.subviews.firstObject) if ([v.nextResponder isKindOfClass:c]) return (UIViewController *)v.nextResponder;
    return nil;
}

static CGFloat Round(UIView *drop) {   // follows the corner of the screen
    CGFloat r = 0;
    UIScreen *s = drop.window.screen ?: UIScreen.mainScreen;
    @try { r = [[s valueForKey:@"_displayCornerRadius"] doubleValue]; } @catch (NSException *e) {}
    return MAX(36, r - kGap);
}

// Options and Edit Actions may open over the sheet and stand out of it: then nothing is cut off.
static BOOL StandsOut(UIView *drop, UIViewController *sharer) {
    id scene = Value(sharer, @"_remoteSheet");
    SEL s = NSSelectorFromString(@"_viewClipsToBounds");
    if (![scene respondsToSelector:s]) return NO;
    BOOL cuts = ((BOOL (*)(id, SEL))objc_msgSend)(scene, s);
    NSNumber *first = objc_getAssociatedObject(drop, &kClipKey);
    if (!first) objc_setAssociatedObject(drop, &kClipKey, first = @(cuts), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return first.boolValue && !cuts;
}

static void LayCard(UIView *drop, UIView *content, UIViewController *sharer) {
    CGSize all = drop.superview.bounds.size;
    CGRect b = drop.bounds;
    CALayer *l = content.layer;
    RGGlassView *edge = objc_getAssociatedObject(drop, &kEdgeKey);
    if (all.width > 500 || all.height < all.width || b.size.width < all.width - 1 || b.size.height < 120 || StandsOut(drop, sharer)) {   // iPhone, upright
        if (!edge || edge.hidden) return;
        edge.hidden = YES;
        NSArray *old = objc_getAssociatedObject(drop, &kOldKey);
        l.cornerRadius = [old[0] doubleValue]; l.maskedCorners = [old[1] unsignedIntegerValue]; content.clipsToBounds = [old[2] boolValue];
        content.frame = content.superview == drop ? b : [content.superview convertRect:b fromView:drop];
        return;
    }
    if (!objc_getAssociatedObject(drop, &kOldKey)) objc_setAssociatedObject(drop, &kOldKey, @[ @(l.cornerRadius), @(l.maskedCorners), @(content.clipsToBounds) ], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CGFloat out = 1 - MIN(MAX((b.size.height / all.height - kLowest) / (kHighest - kLowest), 0), 1);
    CGFloat scale = drop.traitCollection.displayScale ?: 3, gap = round(kGap * out * scale) / scale, r = 38 + (Round(drop) - 38) * out;
    CGRect want = CGRectMake(b.origin.x + gap, b.origin.y, b.size.width - 2 * gap, b.size.height - gap);
    CGRect f = content.superview == drop ? want : [content.superview convertRect:want fromView:drop];
    if (!CGRectEqualToRect(content.frame, f)) content.frame = f;
    if (!content.clipsToBounds) content.clipsToBounds = YES;
    if (l.maskedCorners != 15) l.maskedCorners = 15;
    if (fabs(l.cornerRadius - r) > .1) l.cornerRadius = r;
    if (![l.cornerCurve isEqual:kCACornerCurveContinuous]) l.cornerCurve = kCACornerCurveContinuous;
    if (!edge) {   // only the line of light around it: the blur in the sheet is iOS's own
        edge = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
        edge.keepsEdge = YES;
        edge.strength = 0;
        edge.layer.shadowOpacity = 0;
        objc_setAssociatedObject(drop, &kEdgeKey, edge, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    edge.hidden = NO;
    if (edge.superview != drop) [UIView performWithoutAnimation:^{ edge.frame = want; [drop addSubview:edge]; }];
    if (drop.subviews.lastObject != edge) [drop bringSubviewToFront:edge];
    if (edge.corner != r) edge.corner = r;
    if (!CGRectEqualToRect(edge.frame, want)) edge.frame = want;
}

static void DressCard(UIView *drop) {
    static BOOL busy;
    if (busy || !On() || !drop.superview) return;
    NSNumber *known = objc_getAssociatedObject(drop, &kShareKey);
    if (known && !known.boolValue) return;
    UIView *content = ViewOf(drop, @"contentView");
    if (!content || !content.superview) return;
    UIViewController *sharer = Sharer(drop);   // gone again while the sheet closes
    if (!known) {
        if (!sharer && !drop.window) return;
        objc_setAssociatedObject(drop, &kShareKey, @(sharer != nil), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!sharer) return;
        if (!gCards) gCards = [NSHashTable weakObjectsHashTable];
        [gCards addObject:drop];
    }
    busy = YES;
    @try { LayCard(drop, content, sharer); } @finally { busy = NO; }
}

%group Card
%hook UIDropShadowView
- (void)layoutSubviews { %orig; Safe(^{ DressCard((UIView *)self); }); }
%end
%end

%group CardCorners
%hook UIDropShadowView
- (void)updateCornerClippingViews { %orig; if ([gCards containsObject:(UIView *)self]) Safe(^{ DressCard((UIView *)self); }); }
%end
%end

// ------------------------------------------------------------ what is in it ---

static char kGlassKey, kCrossKey;
static NSHashTable<UIViewController *> *gInside;

static void HideOld(UIView *v) {   // not seen, but it still gets the touches
    if (v.layer.mask) return;
    CALayer *m = [CALayer layer]; m.name = @"RGHide"; v.layer.mask = m;
}

static RGGlassView *Glass(UIView *home, CGRect f) {
    RGGlassView *g = objc_getAssociatedObject(home, &kGlassKey);
    if (!g) {
        g = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
        objc_setAssociatedObject(home, &kGlassKey, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (g.superview != home) [home insertSubview:g atIndex:0];
    else if (home.subviews.firstObject != g) [home sendSubviewToBack:g];
    if (!CGRectEqualToRect(g.frame, f)) g.frame = f;
    return g;
}

static void Move(UIView *v, CGFloat x, CGFloat y) {
    CGAffineTransform t = CGAffineTransformMakeTranslation(x, y);
    if (!CGAffineTransformEqualToTransform(v.transform, t)) v.transform = t;
}

static void DressClose(UIBarButtonItem *item) {
    UIView *v = [item isKindOfClass:UIBarButtonItem.class] ? Value(item, @"view") : nil;
    if (![v isKindOfClass:UIView.class] || !v.window || v.bounds.size.width < 20 || v.bounds.size.width > 70) return;
    CGPoint c = CGPointMake(CGRectGetMidX(v.bounds), CGRectGetMidY(v.bounds));
    RGGlassView *g = Glass(v, CGRectMake(c.x - 22, c.y - 22, 44, 44));
    UIImageView *cross = objc_getAssociatedObject(v, &kCrossKey);
    if (!cross) {
        cross = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"xmark" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightMedium]]];
        cross.tintColor = UIColor.labelColor;
        cross.userInteractionEnabled = NO;
        cross.isAccessibilityElement = NO;
        objc_setAssociatedObject(v, &kCrossKey, cross, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (cross.superview != v) [v addSubview:cross];
    if (!CGPointEqualToPoint(cross.center, c)) cross.center = c;
    for (UIView *k in v.subviews) if (k != g && k != cross) HideOld(k);
    if (v.clipsToBounds) v.clipsToBounds = NO;
    BOOL right = [v convertPoint:c toView:nil].x > v.window.bounds.size.width / 2;
    Move(v, right ? -8 : 8, 6);   // away from the round corner
}

static void DressOptions(UIButton *b) {
    CGSize z = b.bounds.size;
    if (!b.window || b.hidden || z.height < 24 || z.height > 60 || z.width < 40) return;
    RGGlassView *g = Glass(b, b.bounds);
    for (UIView *k in b.subviews) if (k != g && [NSStringFromClass(k.class) isEqualToString:@"_UISystemBackgroundView"]) HideOld(k);
    if (b.layer.borderWidth > 0) b.layer.borderWidth = 0;
    if (b.layer.cornerRadius > 0 && fabs(b.layer.cornerRadius - z.height / 2) > .5) b.layer.cornerRadius = z.height / 2;
    if (b.backgroundColor && CGColorGetAlpha(b.backgroundColor.CGColor) > 0) b.backgroundColor = UIColor.clearColor;
    for (CALayer *l in b.layer.sublayers) if ([l isKindOfClass:CAShapeLayer.class] && !l.delegate && l.opacity > 0) l.opacity = 0;
}

static void DressHeader(UIView *v, int depth) {
    static Class bar, picture;
    if (!bar) { bar = NSClassFromString(@"LPCaptionBarButtonView"); picture = NSClassFromString(@"LPImageView"); }
    for (UIView *k in v.subviews) {
        if (bar && [k isKindOfClass:bar]) {
            for (NSString *n in @[ @"_button", @"_collapsedButton" ]) { UIButton *b = Inside(k, n.UTF8String, UIButton.class); if (b) DressOptions(b); }
        } else if (picture && [k isKindOfClass:picture] && fabs(k.bounds.size.width - k.bounds.size.height) < 1 && k.bounds.size.width > 44 && k.bounds.size.width < 80) {
            if (k.layer.cornerRadius != 14) { k.layer.cornerRadius = 14; k.layer.cornerCurve = kCACornerCurveContinuous; k.clipsToBounds = YES; }
        } else if (depth > 0) DressHeader(k, depth - 1);
    }
}

// The symbol goes in front of the name. Both keep the size and the height iOS gave them.
static void DressRow(UIView *cell) {
    UIView *name = ViewOf(cell, @"titleStackView"), *symbol = ViewOf(cell, @"imageStackView");
    if (!name.superview || !symbol.superview || cell.bounds.size.width < 200) return;
    if (cell.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft) return;
    CGPoint s = [symbol.superview convertPoint:symbol.center toView:cell], n = [name.superview convertPoint:name.center toView:cell];
    CGFloat left = n.x - name.bounds.size.width / 2;
    if (symbol.bounds.size.width < 4 || name.bounds.size.width < 4 || s.x < cell.bounds.size.width / 2 || left > 40 || [name isDescendantOfView:symbol] || [symbol isDescendantOfView:name]) return;
    Move(symbol, 33 - s.x, 0);
    Move(name, 58 - left, 0);
}

static void DressEdit(UIView *foot) {
    UIButton *b = Value(foot, @"editButton");
    if (![b isKindOfClass:UIButton.class] || !b.superview || b.hidden) return;
    UILabel *l = b.titleLabel;
    if (l.bounds.size.width < 10) return;
    UIColor *white = UIColor.labelColor;
    if (![b.tintColor isEqual:white]) b.tintColor = white;
    if (![[b titleColorForState:UIControlStateNormal] isEqual:white]) [b setTitleColor:white forState:UIControlStateNormal];
    UIButtonConfiguration *k = b.configuration;
    if (k && ![k.baseForegroundColor isEqual:white]) { k.baseForegroundColor = white; b.configuration = k; }
    CGRect t = [l.superview convertRect:l.frame toView:b];
    if (b.clipsToBounds) b.clipsToBounds = NO;
    Glass(b, CGRectMake(t.origin.x - 17, CGRectGetMidY(t) - 22, t.size.width + 34, 44));
    CGPoint middle = [b.superview convertPoint:b.center toView:foot];
    Move(b, foot.bounds.size.width / 2 - (middle.x - b.bounds.size.width / 2 + CGRectGetMidX(t)), 0);
}

static void DressInside(UIViewController *c) {
    if (!On() || !c.viewIfLoaded.window) return;
    static Class row, foot;
    if (!row) { row = NSClassFromString(@"UIActivityActionGroupCell"); foot = NSClassFromString(@"_UIActivityContentFooterView"); }
    [UIView performWithoutAnimation:^{
        UICollectionView *list = (UICollectionView *)ViewOf(c, @"activityCollectionView");
        [list layoutIfNeeded];
        for (UIView *k in list.subviews) {
            if (row && [k isKindOfClass:row]) DressRow(k);
            else if (foot && [k isKindOfClass:foot]) DressEdit(k);
        }
        if (RGIsShareHelper() || !RG.navBars) DressClose(Value(c, @"closeButton"));   // in an app the bar's own code does it
        UIView *link = ViewOf(c, @"headerLinkView");
        if (link.window) {
            DressHeader(link, 8);
            Move(link, link.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft ? -6 : 6, 4);
        }
    }];
}

@interface UICollectionLayoutListConfiguration (RGCorner)
- (void)_setCornerRadius:(double)r;
@end

%group Contents
%hook UIActivityContentViewController
- (void)viewDidLayoutSubviews {
    %orig;
    if (!gInside) gInside = [NSHashTable weakObjectsHashTable];
    [gInside addObject:(UIViewController *)self];
    Safe(^{ DressInside((UIViewController *)self); });
}
- (void)collectionView:(UICollectionView *)v willDisplayCell:(UICollectionViewCell *)cell forItemAtIndexPath:(NSIndexPath *)path {
    %orig;
    if (On() && [cell isKindOfClass:NSClassFromString(@"UIActivityActionGroupCell")]) Safe(^{ [UIView performWithoutAnimation:^{ [cell layoutIfNeeded]; DressRow(cell); }]; });
}
%end
%end

%group Rows
%hook SHSheetContentLayoutSpec
- (id)actionsLayoutSectionConfigurationWithEnvironment:(id)e {
    id k = %orig;
    if (On() && [k isKindOfClass:UICollectionLayoutListConfiguration.class]) Safe(^{
        UICollectionLayoutListConfiguration *l = k;
        l.showsSeparators = NO;
        if ([l respondsToSelector:@selector(_setCornerRadius:)]) [l _setCornerRadius:26];
    });
    return k;
}
%end
%end

%group Scene
%hook SHSheetScene
- (void)_setViewClipsToBounds:(BOOL)c { %orig; for (UIView *d in gCards.allObjects) [d setNeedsLayout]; }
%end
%end

// The parts of the share sheet are often loaded only when it opens.
static void StartInside(void) {
    static BOOL done;
    Class c = NSClassFromString(@"UIActivityContentViewController");
    if (done || !c) return;
    done = YES;
    if (Owns(c, @"viewDidLayoutSubviews") && Owns(c, @"collectionView:willDisplayCell:forItemAtIndexPath:")) %init(Contents);
    if (Owns(NSClassFromString(@"SHSheetContentLayoutSpec"), @"actionsLayoutSectionConfigurationWithEnvironment:")) %init(Rows);
    if (Owns(NSClassFromString(@"SHSheetScene"), @"_setViewClipsToBounds:")) %init(Scene);
    CFRunLoopObserverRef o = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting, true, 1000008, ^(CFRunLoopObserverRef ob, CFRunLoopActivity a) {
        for (UIViewController *v in gInside.allObjects) if (v.viewIfLoaded.window) Safe(^{ DressInside(v); });
    });
    CFRunLoopAddObserver(CFRunLoopGetMain(), o, kCFRunLoopCommonModes);
    CFRelease(o);
}

%group Opening
%hook UIActivityViewController
- (void)viewDidLoad { StartInside(); %orig; }
%end
%end

static void StartOpening(void) {
    static BOOL done;
    Class c = NSClassFromString(@"UIActivityViewController");
    if (done || !Owns(c, @"viewDidLoad")) return;
    done = YES;
    %init(Opening);
}

// ------------------------------------------------------------------- start ---

// Called while the app is loading: nothing here may ask UIKit anything.
void RGStartShare(void) {
    Class d = NSClassFromString(@"UIDropShadowView");
    if (Owns(d, @"layoutSubviews") && class_getInstanceMethod(d, NSSelectorFromString(@"contentView"))) {
        %init(Card);
        if (Owns(d, @"updateCornerClippingViews")) %init(CardCorners);
    }
    StartInside();
    StartOpening();
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *n) { StartOpening(); }];
}

// The helper app of iOS that draws the share sheet's contents. Nothing else of Reglass runs in it.
BOOL RGIsShareHelper(void) {
    NSString *k = NSBundle.mainBundle.bundleIdentifier.lowercaseString ?: @"";
    return [k hasPrefix:@"com.apple."] && [k containsString:@"shar"] && [k containsString:@"service"] && ![k containsString:@"sharingviewservice"] && ![k containsString:@"screen"];
}

void RGStartShareHelper(void) {
    StartInside();
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *n) { StartInside(); }];
    // With Troubleshooting on: added behind what the app itself has copied.
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationUserDidTakeScreenshotNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        if (!RG.diagnostics) return;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            NSMutableString *s = [NSMutableString stringWithFormat:@"\n== share sheet, in %@\n", NSBundle.mainBundle.bundleIdentifier];
            for (UIViewController *v in gInside.allObjects) if (v.viewIfLoaded.window) [s appendString:RGDescribeView(v.navigationController.viewIfLoaded ?: v.view)];
            [UIPasteboard.generalPasteboard addItems:@[ @{ @"public.utf8-plain-text": s } ]];
        });
    }];
}

// For the diagnostics.
NSString *RGShareNote(void) {
    NSMutableString *o = [NSMutableString new];
    for (UIView *d in gCards.allObjects) if (d.window) {
        UIViewController *s = Sharer(d);
        id remote = Value(s, @"_remoteSheet"), scene = Value(remote, @"scene");
        NSString *about = [scene description] ?: @"none";
        [o appendFormat:@"\n-- share sheet %@ in %@, remote %@ %@ first cut %@ inside here %d\n", s.class, NSStringFromCGRect(d.superview.bounds), [remote class], about.length > 400 ? [about substringToIndex:400] : about,
            objc_getAssociatedObject(d, &kClipKey), (int)gInside.count];
        [o appendString:RGDescribeView(d)];
    }
    return o;
}
