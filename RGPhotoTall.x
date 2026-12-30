// A screenshot or a screen recording in Photos. Measured on iOS 27.0.1 (SE): as long as the buttons are there it stands between them, 18 points from them and
// from the small pictures, with round corners; a tap takes the buttons away and lets it fill the screen. What a camera took
// keeps the whole screen, also with the same shape. iOS 17 lays each picture out in a rectangle that is asked for by
// name: it is told another one, and zooming, swiping and the way from and to the grid follow by themselves.
#import "RGShared.h"
#import <objc/message.h>
#import <objc/runtime.h>

#define TRY(...) @try { __VA_ARGS__; } @catch (NSException *e) { sWrong = [NSString stringWithFormat:@"%@ %@", e.name, e.reason]; }
static NSString *sWrong; static int sTurns, sFits;
static const CGFloat kAway = 18, kRound = 24;
static char kFit, kOurs;

@interface PUOneUpTilingLayout : NSObject
- (id)delegate;
- (CGRect)_pageRectForItemAtIndexPath:(id)p;
- (BOOL)_isShowingInfoPanelForItemAtIndexPath:(id)p;
- (void)invalidateLayoutWithContext:(id)c;
@end
@interface PUTileLayoutInfo : NSObject
- (CGSize)size;
- (void)_setCornerRadius:(double)r;
- (CGPoint)center;
- (void)_setCenter:(CGPoint)c;
- (void)_setCornerCurve:(NSString *)c;
- (void)_setCornerMask:(unsigned long long)m;
@end
@interface PUOneUpViewController : UIViewController
- (id)_assetReferenceAtIndexPath:(id)p layout:(id)l;
- (double)layout:(id)l aspectRatioForItemAtIndexPath:(id)p;
- (id)_tilingView;
@end

static Class sPage;
static id Of(id o, NSString *key) { @try { return [o valueForKey:key]; } @catch (NSException *e) { return nil; } }
static BOOL Yes(id o, NSString *sel) { SEL s = NSSelectorFromString(sel); return [o respondsToSelector:s] && ((BOOL (*)(id, SEL))objc_msgSend)(o, s); }

static BOOL Buttons(UIViewController *c) { return Yes(Of(Of(c, @"browsingSession"), @"viewModel"), @"isChromeVisible"); }
static BOOL Fits(UIViewController *c) {   // between the buttons; stays as it is while the picture is zoomed
    NSNumber *n = objc_getAssociatedObject(c, &kFit);
    if (!n) { n = @(Buttons(c)); objc_setAssociatedObject(c, &kFit, n, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    return n.boolValue;
}
static BOOL Zoomed(UIViewController *c) {
    if (Yes(Of(c, @"_currentAssetViewModel"), @"isUserTransformingTile")) return YES;
    UIView *v = Of(Of(c, @"_userTransformTileViewControllerForCurrentAsset"), @"userTransformView");
    return [v respondsToSelector:NSSelectorFromString(@"isZoomedOut")] && !Yes(v, @"isZoomedOut");
}
static BOOL OfScreen(id asset) {   // a screenshot or a recording of the screen; never what a camera took, whatever its shape
    if (Yes(asset, @"px_isScreenshot") || Yes(asset, @"px_isScreenRecording")) return YES;
    NSInteger kind = [Of(asset, @"mediaType") integerValue]; unsigned long long sub = [Of(asset, @"mediaSubtypes") unsignedLongLongValue];
    return (kind == 1 && sub & 1ULL << 2) || (kind == 2 && sub & 1ULL << 19);
}

// The place of one picture in its page, or nothing if it keeps iOS's.
static CGRect Place(PUOneUpTilingLayout *l, id path, CGRect page) {
    PUOneUpViewController *c = [l delegate];
    if (!RG.enabled || !RG.appOn || !path || ![(id)c isKindOfClass:sPage]) return CGRectNull;
    UIWindow *w0 = c.viewIfLoaded.window ?: c.navigationController.viewIfLoaded.window;   // while it opens from the grid it isn't in one yet
    if (!w0) return CGRectNull;
    CGSize z = page.size; BOOL side = z.width > z.height; if (MIN(z.width, z.height) < 300 || MIN(z.width, z.height) > 500 || MAX(z.width, z.height) < MIN(z.width, z.height) * 1.5 || fabs(z.height - w0.bounds.size.height) > 1) return CGRectNull;   // a phone, and the whole screen
    if (!Fits(c) || [l _isShowingInfoPanelForItemAtIndexPath:path] || !OfScreen(Of([c _assetReferenceAtIndexPath:path layout:l], @"asset"))) return CGRectNull;
    double shape = [c layout:l aspectRatioForItemAtIndexPath:path]; if (!(shape > .1 && shape < 1)) return CGRectNull;
    UIEdgeInsets safe = w0.safeAreaInsets; UINavigationBar *bar = c.navigationController.navigationBar;
    CGFloat top = side ? 21 + 44 + 2 : bar.window && bar.frame.origin.y > 10 && bar.frame.size.height < 60 ? CGRectGetMaxY(bar.frame) : safe.top + 44;   // the glass ends two points above the end of the bar
    top += kAway - 2; CGFloat end = z.height - safe.bottom - (side ? 31 : 92) - kAway, h = end - top;                // 92: from the small pictures to the end of the row
    if (h < 200 || (!side && z.width / shape <= h)) return CGRectNull;   // it doesn't reach the buttons anyway
    CGFloat w = h * shape; sFits++;
    return CGRectMake(page.origin.x + (z.width - w) / 2, page.origin.y + top, w, h);
}

static void Turn(UIViewController *c) {   // the buttons came or went
    BOOL want = Buttons(c); if (Fits(c) == want || Zoomed(c)) return;
    objc_setAssociatedObject(c, &kFit, @(want), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    PUOneUpTilingLayout *l = Of([(PUOneUpViewController *)c _tilingView], @"layout"); Class k = NSClassFromString(@"PUOneUpTilingLayoutInvalidationContext");
    if (![l isKindOfClass:NSClassFromString(@"PUOneUpTilingLayout")] || !k) return;
    id how = [k new]; SEL all = NSSelectorFromString(@"invalidateAllTiles"); if (![how respondsToSelector:all]) return;
    ((void (*)(id, SEL))objc_msgSend)(how, all); objc_setAssociatedObject(how, &kOurs, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    sTurns++; [l invalidateLayoutWithContext:how];
}

%group Tall
%hook PUOneUpTilingLayout
- (CGRect)_untransformedRectForItemAtIndexPath:(id)p pageRect:(CGRect)page {
    CGRect was = %orig; TRY({ CGRect r = Place(self, p, page); if (!CGRectIsNull(r)) return r; }); return was;
}
- (CGRect)_untransformedRectForItemAtIndexPath:(id)p {
    CGRect was = %orig; TRY({ CGRect r = Place(self, p, [self _pageRectForItemAtIndexPath:p]); if (!CGRectIsNull(r)) return r; }); return was;
}
- (id)_createLayoutInfoForTileWithIndexPath:(id)p kind:(NSString *)kind {
    PUTileLayoutInfo *i = %orig;
    // With the phone turned the buttons stand lower than iOS's: "HDR" was half behind them (0.3.49).
    TRY(if ([kind isKindOfClass:NSString.class] && [kind containsString:@"Badge"] && [i respondsToSelector:@selector(_setCenter:)] && [i respondsToSelector:@selector(center)] && RGSliderFits((UIViewController *)[self delegate])) {
        CGRect page = [self _pageRectForItemAtIndexPath:p]; CGPoint m = i.center; CGFloat y = m.y - page.origin.y - i.size.height / 2;
        if (page.size.width > page.size.height && y > 20 && y < 70) [i _setCenter:CGPointMake(m.x, m.y + 21)];
    });
    TRY({
        if ([kind isKindOfClass:NSString.class] && [kind containsString:@"Content"] && ![kind containsString:@"Transform"] && [i respondsToSelector:@selector(size)] && [i respondsToSelector:@selector(_setCornerRadius:)]) {
            CGRect r = Place(self, p, [self _pageRectForItemAtIndexPath:p]);
            if (!CGRectIsNull(r) && fabs(i.size.width - r.size.width) < 1 && fabs(i.size.height - r.size.height) < 1 && !Zoomed([self delegate])) {
                [i _setCornerRadius:kRound]; [i _setCornerCurve:kCACornerCurveContinuous]; [i _setCornerMask:15];
            }
        }
    });
    return i;
}
%end
%hook PUOneUpViewController
- (void)viewModel:(id)m didChange:(id)what { %orig; TRY(Turn((UIViewController *)self)); }
- (BOOL)layout:(id)l disableInitialZoomToFillForItemAtIndexPath:(id)p {   // or iOS would make it a little larger again
    TRY(if (!CGRectIsNull(Place(l, p, [(PUOneUpTilingLayout *)l _pageRectForItemAtIndexPath:p]))) return YES);
    return %orig;
}
- (id)tilingView:(id)v tileTransitionCoordinatorForLayoutInvalidationContext:(id)how {
    id c = %orig;
    if (!c && objc_getAssociatedObject(how, &kOurs)) TRY({ Class k = NSClassFromString(@"PUTileTransitionCoordinator"); SEL s = NSSelectorFromString(@"defaultTileTransitionCoordinatorForUpdates"); if ([k respondsToSelector:s]) c = ((id (*)(id, SEL))objc_msgSend)(k, s); });
    return c;
}
%end
%end

NSString *RGPhotoTallNote(void) { return sPage ? [NSString stringWithFormat:@"screenshots between the buttons: turned %d placed %d wrong %@", sTurns, sFits, sWrong ?: @"-"] : nil; }
void RGStartPhotoTall(void) {
    if (sPage) return;
    Class l = NSClassFromString(@"PUOneUpTilingLayout"), c = NSClassFromString(@"PUOneUpViewController");
    for (NSString *s in @[ @"_untransformedRectForItemAtIndexPath:pageRect:", @"_untransformedRectForItemAtIndexPath:", @"_createLayoutInfoForTileWithIndexPath:kind:", @"_pageRectForItemAtIndexPath:", @"_isShowingInfoPanelForItemAtIndexPath:", @"delegate" ]) if (![l instancesRespondToSelector:NSSelectorFromString(s)]) return;
    for (NSString *s in @[ @"viewModel:didChange:", @"layout:disableInitialZoomToFillForItemAtIndexPath:", @"tilingView:tileTransitionCoordinatorForLayoutInvalidationContext:", @"_assetReferenceAtIndexPath:layout:", @"layout:aspectRatioForItemAtIndexPath:", @"_tilingView", @"browsingSession" ]) if (![c instancesRespondToSelector:NSSelectorFromString(s)]) return;
    sPage = c; %init(Tall);
}
