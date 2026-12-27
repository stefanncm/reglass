// Reglass, Phase 2: pages that slide up, and the share sheet, which is one of them. They stay iOS's own; only
// their upper corners get rounder, with a line of light along the edge, and so do the share sheet's lists.
//
// iOS 17 mostly draws all of it, the sheet too, in a small helper app of its own (com.apple.sharinguiservice);
// Photos, and older versions, draw it in the app that shares. Where the helper does it, the app only has a
// window for it, as large as the screen: nothing may ever be put over that, or it gets no touches (0.2.20 did
// that). So a sheet only counts when the share sheet's contents are right there in it.
#import "RGShared.h"
#import <objc/runtime.h>
#import <notify.h>

static const CGFloat kTop = 38, kRows = 26;   // as measured on iOS 27.0.1

static BOOL On(void) { return RG.enabled && RG.appOn && RG.share; }
static BOOL AnySheet(void) { return RG.enabled && RG.appOn && RG.sheets; }
static void Safe(void (^work)(void)) { RGGuardWorking(); @try { work(); } @catch (NSException *e) { NSLog(@"[Reglass] %@", e); } }
static UIView *ViewOf(id o, NSString *key) {
    @try { id v = [o respondsToSelector:NSSelectorFromString(key)] ? [o valueForKey:key] : nil; return [v isKindOfClass:UIView.class] ? v : nil; }
    @catch (NSException *e) { return nil; }
}
static BOOL Owns(Class c, NSString *sel) {
    SEL s = NSSelectorFromString(sel);
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    return m && m != class_getInstanceMethod(class_getSuperclass(c), s);
}

// ------------------------------------------------------- the upper corners ---

static char kShareKey, kTryKey, kEdgeKey, kOldKey;
static NSHashTable<UIView *> *gSheets;
static const CGFloat kEdgeH = 60;   // the line is only along the top

static BOOL Holds(UIView *v, Class c, int depth) {
    if ([v.nextResponder isKindOfClass:c]) return YES;
    if (depth > 0) for (UIView *k in v.subviews) if (Holds(k, c, depth - 1)) return YES;
    return NO;
}

// A window for another app is in there.
static BOOL Hosts(UIView *v, int depth) {
    static Class a, b;
    if (!a) { a = NSClassFromString(@"_UISceneLayerHostContainerView"); b = NSClassFromString(@"_UIRemoteView"); }
    if ((a && [v isKindOfClass:a]) || (b && [v isKindOfClass:b])) return YES;
    if (depth > 0 && ![v isKindOfClass:UIScrollView.class]) for (UIView *k in v.subviews) if (Hosts(k, depth - 1)) return YES;
    return NO;
}

// GlassKit 27 draws a line of its own around a blurred sheet while it is low and takes it away when it is
// pulled up. Only that one: as wide as the sheet and at its top.
static void NoOtherEdge(CALayer *l, CALayer *sheet, int depth) {
    for (CALayer *k in l.sublayers) {
        if ([k.name hasPrefix:@"GK27"]) {
            CGRect f = [k convertRect:k.bounds toLayer:sheet];
            if (k.opacity > 0 && f.size.width > sheet.bounds.size.width - 3 && fabs(f.origin.y) < 4) k.opacity = 0;
        } else if (depth > 0 && ![k.delegate isKindOfClass:UIScrollView.class]) NoOtherEdge(k, sheet, depth - 1);
    }
}

// Takes no touches, and isn't there at all while another app draws in the sheet: for iOS the window of
// the app in front gets the finger, whatever the view in it says.
static void Edge(UIView *drop, CGRect f) {
    UIView *box = objc_getAssociatedObject(drop, &kEdgeKey);
    BOOL hosts = Hosts(drop, 12);
    if (hosts) { [box removeFromSuperview]; return; }
    f.size.height = kEdgeH;
    if (!box) {
        box = [[UIView alloc] initWithFrame:f];
        box.userInteractionEnabled = NO;
        box.clipsToBounds = YES;
        box.isAccessibilityElement = NO;
        if ([box.layer respondsToSelector:NSSelectorFromString(@"setAllowsHitTesting:")]) [box.layer setValue:@NO forKey:@"allowsHitTesting"];
        RGGlassView *e = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
        e.keepsEdge = YES;
        e.corner = kTop;
        e.strength = 0;   // only the edge: the page has its own background
        [box addSubview:e];
        objc_setAssociatedObject(drop, &kEdgeKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    RGGlassView *e = box.subviews.firstObject;
    CGRect g = CGRectMake(0, 0, f.size.width, kEdgeH + 140);
    [UIView performWithoutAnimation:^{
        if (box.superview != drop) [drop addSubview:box];
        else if (drop.subviews.lastObject != box) [drop bringSubviewToFront:box];
        if (!CGRectEqualToRect(box.frame, f)) box.frame = f;
        if (!CGRectEqualToRect(e.frame, g)) { e.frame = g; [e layoutIfNeeded]; }
        if (box.hidden) box.hidden = NO;
        e.layer.shadowOpacity = 0;
    }];
    NoOtherEdge(drop.layer, drop.layer, 8);
}

static void StartInside(void);

static BOOL IsShare(UIView *drop, UIView *content) {
    NSNumber *known = objc_getAssociatedObject(drop, &kShareKey);
    if (known) return known.boolValue;
    Class c = NSClassFromString(@"UIActivityContentViewController");
    if (!c) return NO;
    StartInside();   // not there yet when the app started
    BOOL share = Holds(content, c, 8) && !Hosts(content, 10);   // drawn right here, in this sheet
    int tries = [objc_getAssociatedObject(drop, &kTryKey) intValue];
    if (!share && tries < 20) objc_setAssociatedObject(drop, &kTryKey, @(tries + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);   // not in there yet?
    else objc_setAssociatedObject(drop, &kShareKey, @(share), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return share;
}

static void RoundTop(UIView *drop) {
    static BOOL busy;
    UIView *home = drop.superview, *content = busy || !home ? nil : ViewOf(drop, @"contentView");
    if (!content.superview) return;
    // The first page of an app, and one over the whole screen, are in such a view too.
    CGSize all = home.bounds.size, z = drop.bounds.size;
    CGFloat top = drop.center.y - z.height / 2, own = drop.layer.cornerRadius;
    BOOL sheet = all.width <= 500 && all.height > all.width && z.width >= all.width - 1 && z.height >= 120 && top > 8 && own < 11.5;   // iPhone, upright; the app chose no roundness of its own
    sheet = sheet && (AnySheet() || On()) && (IsShare(drop, content) ? On() : AnySheet());
    // Cut where the sheet itself cuts, not the app's page: that one may be shown somewhere else later.
    UIView *cut = content.superview != drop && CGSizeEqualToSize(content.superview.bounds.size, content.bounds.size) ? content.superview : content;
    NSArray *old = objc_getAssociatedObject(drop, &kOldKey);
    CALayer *l = cut.layer;
    busy = YES;
    @try {
        if (!sheet) {
            if (!old) return;
            CALayer *was = ((UIView *)old[0]).layer;
            was.cornerRadius = [old[1] doubleValue]; was.maskedCorners = [old[2] unsignedIntegerValue]; was.masksToBounds = [old[3] boolValue]; was.cornerCurve = old[4];
            objc_setAssociatedObject(drop, &kOldKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            ((UIView *)objc_getAssociatedObject(drop, &kEdgeKey)).hidden = YES;
            [gSheets removeObject:drop];
            return;
        }
        if (!old) objc_setAssociatedObject(drop, &kOldKey, @[ cut, @(l.cornerRadius), @(l.maskedCorners), @(l.masksToBounds), l.cornerCurve ?: kCACornerCurveCircular ], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!gSheets) gSheets = [NSHashTable weakObjectsHashTable];
        [gSheets addObject:drop];
        if (!l.masksToBounds) l.masksToBounds = YES;
        CACornerMask upper = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
        if (l.maskedCorners != upper) l.maskedCorners = upper;
        if (fabs(l.cornerRadius - kTop) > .1) l.cornerRadius = kTop;
        if (![l.cornerCurve isEqual:kCACornerCurveCircular]) l.cornerCurve = kCACornerCurveCircular;   // the curve of the line
        Edge(drop, [cut.superview convertRect:cut.frame toView:drop]);
    } @finally { busy = NO; }
}

%group Sheet
%hook UIDropShadowView
- (void)layoutSubviews { %orig; Safe(^{ RoundTop((UIView *)self); }); }
%end
%end

%group SheetCorners
%hook UIDropShadowView
- (void)updateCornerClippingViews { %orig; if ([gSheets containsObject:(UIView *)self]) Safe(^{ RoundTop((UIView *)self); }); }
%end
%end

// --------------------------------------------------------------- the lists ---

// Whatever part of a row is as wide as the row and already a little round. Which corners stays iOS's choice:
// only those at the ends of a list.
static void RoundRow(UIView *v, CGFloat width, int depth) {
    CALayer *l = v.layer;
    if (l.cornerRadius > 4 && l.cornerRadius < kRows - .1 && v.bounds.size.width > width - 2 && v.bounds.size.height > 40) {
        l.cornerRadius = kRows;
        if (![l.cornerCurve isEqual:kCACornerCurveContinuous]) l.cornerCurve = kCACornerCurveContinuous;
    }
    if (depth > 0) for (UIView *k in v.subviews) RoundRow(k, width, depth - 1);
}

static void Row(UIView *cell) {
    static Class c; if (!c) c = NSClassFromString(@"UIActivityActionGroupCell");
    if (c && On() && [cell isKindOfClass:c] && cell.bounds.size.width > 200) RoundRow(cell, cell.bounds.size.width, 4);
}

%group Contents
%hook UIActivityContentViewController
- (void)viewDidLayoutSubviews {
    %orig;
    Safe(^{ for (UIView *k in ViewOf(self, @"activityCollectionView").subviews) Row(k); });
}
- (void)collectionView:(UICollectionView *)v willDisplayCell:(UICollectionViewCell *)cell forItemAtIndexPath:(NSIndexPath *)path {
    %orig;
    Safe(^{ Row(cell); });
}
%end
%end

%group Sections
%hook _UICollectionViewListLayoutSection
- (double)_effectiveCornerRadius { double r = %orig; return (On() || AnySheet()) && r > 4 && r < kRows ? kRows : r; }
%end
%end

static void StartSections(void) {   // in the helpers only: apps have it from Tweak.x
    static BOOL done;
    if (done || !RGIsShareHelper() || !Owns(NSClassFromString(@"_UICollectionViewListLayoutSection"), @"_effectiveCornerRadius")) return;
    done = YES;
    %init(Sections);
}

// The parts of the share sheet are often loaded only when it opens.
static void StartInside(void) {
    static BOOL done;
    Class c = NSClassFromString(@"UIActivityContentViewController");
    if (done || !c) return;
    done = YES;
    if (Owns(c, @"viewDidLayoutSubviews") && Owns(c, @"collectionView:willDisplayCell:forItemAtIndexPath:")) %init(Contents);
    StartSections();
}

%group Opening
%hook UIActivityViewController
- (void)viewDidLoad { StartInside(); %orig; }
%end
%end

static void StartOpening(void) {
    static BOOL done;
    if (done || !Owns(NSClassFromString(@"UIActivityViewController"), @"viewDidLoad")) return;
    done = YES;
    %init(Opening);
}

// ------------------------------------------------------------------- start ---

static void StartSheet(void) {
    Class d = NSClassFromString(@"UIDropShadowView");
    if (!Owns(d, @"layoutSubviews") || !class_getInstanceMethod(d, NSSelectorFromString(@"contentView"))) return;
    %init(Sheet);
    CFRunLoopObserverRef o = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting, true, 1000008, ^(CFRunLoopObserverRef ob, CFRunLoopActivity a) {
        if (!gSheets.count) return;
        for (UIView *d in gSheets.allObjects) if (d.window && ((UIView *)objc_getAssociatedObject(d, &kEdgeKey)).superview == d) Safe(^{
            if (Hosts(d, 12)) [(UIView *)objc_getAssociatedObject(d, &kEdgeKey) removeFromSuperview];   // another app has just come in
            else NoOtherEdge(d.layer, d.layer, 8);
        });
    });
    CFRunLoopAddObserver(CFRunLoopGetMain(), o, kCFRunLoopCommonModes);
    CFRelease(o);
    if (Owns(d, @"updateCornerClippingViews")) %init(SheetCorners);
}

// Called while the app is loading: nothing here may ask UIKit anything.
void RGStartShare(void) {
    StartSheet();
    StartInside();
    StartOpening();
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *n) { StartOpening(); }];
}

// The helper apps of iOS that draw the share sheet, Look Up and Translate. Nothing else of Reglass runs in them.
BOOL RGIsShareHelper(void) {
    NSString *me = NSBundle.mainBundle.bundleIdentifier.lowercaseString;
    return [@[ @"com.apple.sharinguiservice", @"com.apple.datadetectors.ddactionsservice", @"com.apple.translationuiservices.translationuiservice" ] containsObject:me ?: @""];
}

#define kDescribe "com.stefanncm.reglass.describe"

void RGStartShareHelper(void) {
    StartSheet();
    StartSections();
    StartInside();
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *n) { StartInside(); }];
    // With Troubleshooting on: the app that shares asks for this after a screenshot. It takes the place of what the app copied.
    int token;
    notify_register_dispatch(kDescribe, &token, dispatch_get_main_queue(), ^(int t) {
        RGLoadSettings();
        if (!RG.diagnostics) return;
        BOOL open = NO;   // several helpers may be waiting: only the one that shows something answers
        for (UIScene *c in UIApplication.sharedApplication.connectedScenes) if (c.activationState == UISceneActivationStateForegroundActive || c.activationState == UISceneActivationStateForegroundInactive) open = YES;
        for (UIView *d in gSheets.allObjects) if (d.window) open = YES;
        if (!open) return;
        NSMutableString *s = [NSMutableString stringWithFormat:@"Reglass %s helper, in %@, sheets %d\n", RG_VERSION, NSBundle.mainBundle.bundleIdentifier, (int)gSheets.count];
        for (UIScene *c in UIApplication.sharedApplication.connectedScenes) if ([c isKindOfClass:UIWindowScene.class])
            for (UIWindow *w in ((UIWindowScene *)c).windows) if (!w.hidden) [s appendString:RGDescribeView(w)];
        // The windows of Look Up aren't among those: the page itself, too.
        for (UIView *d in gSheets.allObjects) if (d.window) [s appendFormat:@"\n%@%@%@", NSStringFromClass(d.window.class), RGSheetNote(d), RGDescribeView(d)];
        if (gSheets.count == 0) for (UIWindow *w in [UIApplication.sharedApplication valueForKey:@"windows"]) if (!w.hidden) [s appendFormat:@"\nno page of ours\n%@", RGDescribeView(w)];
        UIPasteboard.generalPasteboard.string = s;
    });
}

// For the diagnostics: asks the helper for its part, if the share sheet is open.
void RGAskShareHelper(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{ notify_post(kDescribe); });
}

void RGRefreshSheets(UIView *v) {
    static Class c; if (!c) c = NSClassFromString(@"UIDropShadowView");
    if (c && [v isKindOfClass:c]) [v setNeedsLayout];
}

// For the diagnostics: a page that slides up, and why its corners are as they are.
NSString *RGSheetNote(UIView *d) {
    UIView *content = ViewOf(d, @"contentView"), *cut = content.superview == d ? content : content.superview;
    CGSize all = d.superview.bounds.size, z = d.bounds.size;
    NSMutableString *s = [NSMutableString stringWithFormat:@"sheet {%.1f %.1f %.1f %.1f} in {%.0f %.0f} radius %.1f, ours %d, other app %d, share %@, content %@ in %@ radius %.1f clips %d corners %lu\n",
        d.center.x - z.width / 2, d.center.y - z.height / 2, z.width, z.height, all.width, all.height, d.layer.cornerRadius, [gSheets containsObject:d], Hosts(d, 12), objc_getAssociatedObject(d, &kShareKey),
        NSStringFromClass(content.class), NSStringFromClass(content.superview.class), cut.layer.cornerRadius, cut.layer.masksToBounds, (unsigned long)cut.layer.maskedCorners];
    for (UIResponder *r = content; r; r = r.nextResponder) if ([r isKindOfClass:UIViewController.class]) [s appendFormat:@"page %@\n", NSStringFromClass(r.class)];
    for (UIView *u = d.superview; u; u = u.superview) [s appendFormat:@" < %@ radius %.1f", NSStringFromClass(u.class), u.layer.cornerRadius];
    [s appendString:@"\n"];
    return s;
}

// Which helper draws the page that is open, if one does.
NSString *RGHelperOf(UIViewController *c, int depth) {
    @try {
        if ([c respondsToSelector:NSSelectorFromString(@"serviceBundleIdentifier")]) { id n = [c valueForKey:@"serviceBundleIdentifier"]; if ([n isKindOfClass:NSString.class]) return n; }
    } @catch (NSException *e) {}
    if (depth > 0) for (UIViewController *k in c.childViewControllers) { NSString *n = RGHelperOf(k, depth - 1); if (n) return n; }
    return nil;
}
