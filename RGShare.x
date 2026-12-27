// Reglass, Phase 2: the share sheet stays iOS's own. Only its upper corners and its lists get rounder,
// and a line of light follows the edge.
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

static char kShareKey, kTryKey, kEdgeKey;
static NSHashTable<UIView *> *gSheets;

static BOOL Holds(UIView *v, Class c, int depth) {
    if ([v.nextResponder isKindOfClass:c]) return YES;
    if (depth > 0) for (UIView *k in v.subviews) if (Holds(k, c, depth - 1)) return YES;
    return NO;
}

// GlassKit 27 draws a line of its own while the sheet is low and takes it away when it is pulled up. Not
// looked for in the lists: what is in there isn't the sheet's edge.
static void NoOtherEdge(CALayer *l, int depth) {
    for (CALayer *k in l.sublayers) {
        if ([k.name hasPrefix:@"GK27"]) { if (k.opacity > 0) k.opacity = 0; }
        else if (depth > 0 && ![k.delegate isKindOfClass:UIScrollView.class]) NoOtherEdge(k, depth - 1);
    }
}

// The same line at every height, and it takes no touches. Its lower end is below the screen.
static void Edge(UIView *drop, UIView *content) {
    RGGlassView *e = objc_getAssociatedObject(drop, &kEdgeKey);
    CGRect f = [content.superview convertRect:content.frame toView:drop];
    f.size.height += 80;
    if (!e) {
        e = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
        e.keepsEdge = YES;
        e.corner = kTop;
        e.strength = 0;   // only the edge: the blur is iOS's own
        objc_setAssociatedObject(drop, &kEdgeKey, e, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [UIView performWithoutAnimation:^{ e.frame = f; [drop addSubview:e]; [e layoutIfNeeded]; }];
    }
    e.layer.shadowOpacity = 0;
    if (drop.subviews.lastObject != e) [drop bringSubviewToFront:e];
    if (!CGRectEqualToRect(e.frame, f)) e.frame = f;
    NoOtherEdge(drop.layer, 8);
}

// A window for another app is in there.
static BOOL Hosts(UIView *v, int depth) {
    static Class a, b;
    if (!a) { a = NSClassFromString(@"_UISceneLayerHostContainerView"); b = NSClassFromString(@"_UIRemoteView"); }
    if ((a && [v isKindOfClass:a]) || (b && [v isKindOfClass:b])) return YES;
    if (depth > 0) for (UIView *k in v.subviews) if (Hosts(k, depth - 1)) return YES;
    return NO;
}

static void StartInside(void);

static void RoundTop(UIView *drop) {
    static BOOL busy;
    if (busy || !On() || !drop.superview) return;
    NSNumber *known = objc_getAssociatedObject(drop, &kShareKey);
    if (known && !known.boolValue) return;
    UIView *content = ViewOf(drop, @"contentView");
    if (!content.superview) return;
    if (!known) {
        Class c = NSClassFromString(@"UIActivityContentViewController");
        if (!c) return;
        StartInside();   // not there yet when the app started
        BOOL share = Holds(content, c, 8) && !Hosts(content, 10);   // drawn right here, in this sheet
        int tries = [objc_getAssociatedObject(drop, &kTryKey) intValue];
        if (!share && tries < 20) { objc_setAssociatedObject(drop, &kTryKey, @(tries + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC); return; }   // not in there yet?
        objc_setAssociatedObject(drop, &kShareKey, @(share), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!share) return;
        if (!gSheets) gSheets = [NSHashTable weakObjectsHashTable];
        [gSheets addObject:drop];
    }
    CGSize all = drop.superview.bounds.size, z = content.bounds.size;
    if (all.width > 500 || z.width < all.width - 1 || z.height < 120) return;   // iPhones; a sheet as wide as the screen
    busy = YES;
    @try {
        CALayer *l = content.layer;
        if (!content.clipsToBounds) content.clipsToBounds = YES;
        CACornerMask top = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
        if (l.maskedCorners != top) l.maskedCorners = top;
        if (fabs(l.cornerRadius - kTop) > .1) l.cornerRadius = kTop;
        if (![l.cornerCurve isEqual:kCACornerCurveCircular]) l.cornerCurve = kCACornerCurveCircular;   // the curve of the line
        Edge(drop, content);
    } @finally { busy = NO; }
}

%group Sheet
%hook UIDropShadowView
- (void)layoutSubviews { %orig; Safe(^{ RoundTop((UIView *)self); }); }
%end
%end

%group SheetCorners
%hook UIDropShadowView
- (void)updateCornerClippingViews { %orig; if ([objc_getAssociatedObject(self, &kShareKey) boolValue]) Safe(^{ RoundTop((UIView *)self); }); }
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
- (double)_effectiveCornerRadius { double r = %orig; return On() && r > 4 && r < kRows ? kRows : r; }
%end
%end

// The parts of the share sheet are often loaded only when it opens.
static void StartInside(void) {
    static BOOL done;
    Class c = NSClassFromString(@"UIActivityContentViewController");
    if (done || !c) return;
    done = YES;
    if (Owns(c, @"viewDidLayoutSubviews") && Owns(c, @"collectionView:willDisplayCell:forItemAtIndexPath:")) %init(Contents);
    if (RGIsShareHelper() && Owns(NSClassFromString(@"_UICollectionViewListLayoutSection"), @"_effectiveCornerRadius")) %init(Sections);   // apps have it from Tweak.x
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
        if (!gSheets.count || !On()) return;
        for (UIView *d in gSheets.allObjects) if (d.window && objc_getAssociatedObject(d, &kEdgeKey)) Safe(^{ NoOtherEdge(d.layer, 8); });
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

// The helper app of iOS that draws the share sheet. Nothing else of Reglass runs in it.
BOOL RGIsShareHelper(void) { return [NSBundle.mainBundle.bundleIdentifier.lowercaseString isEqualToString:@"com.apple.sharinguiservice"]; }

#define kDescribe "com.stefanncm.reglass.describe"

void RGStartShareHelper(void) {
    StartSheet();
    StartInside();
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *n) { StartInside(); }];
    // With Troubleshooting on: the app that shares asks for this after a screenshot. It takes the place of what the app copied.
    int token;
    notify_register_dispatch(kDescribe, &token, dispatch_get_main_queue(), ^(int t) {
        RGLoadSettings();
        if (!RG.diagnostics) return;
        NSMutableString *s = [NSMutableString stringWithFormat:@"Reglass %s share sheet, in %@, sheets %d\n", RG_VERSION, NSBundle.mainBundle.bundleIdentifier, (int)gSheets.count];
        for (UIScene *c in UIApplication.sharedApplication.connectedScenes) if ([c isKindOfClass:UIWindowScene.class])
            for (UIWindow *w in ((UIWindowScene *)c).windows) if (!w.hidden) [s appendString:RGDescribeView(w)];
        UIPasteboard.generalPasteboard.string = s;
    });
}

// For the diagnostics: asks the helper for its part, if the share sheet is open.
void RGAskShareHelper(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{ notify_post(kDescribe); });
}
