// Sharing from Photos with the phone turned: the page to choose the pictures. Measured on iOS 27.0.1 (SE): black, a round X and "Next" on
// glass where the photo's own buttons stand (they are laid out in Tweak.x, see Sideways), the pictures 10 under them and nearly
// to the end of the screen, 8 apart, with corners of 18. Upright iOS has no such page on a phone.
#import "RGShared.h"
#import <objc/message.h>
#import <objc/runtime.h>

#define TRY(...) @try { __VA_ARGS__; } @catch (NSException *e) { sWrong = [NSString stringWithFormat:@"%@ %@", e.name, e.reason]; }
static NSString *sWrong; static int sShown; static CGRect sWas, sNow; static CGFloat sHigh;
static const CGFloat kFrom = 75, kLeft = 4, kApart = 8, kRound = 18;
static char kCross, kOld;

@interface PUCarouselSharingViewController : UIViewController
- (UICollectionView *)mainCollectionView;
@end
@interface PUPhotosSharingGridCell : UICollectionViewCell
- (UIView *)photoView;
@end

static BOOL Turned(void) { CGSize z = UIScreen.mainScreen.bounds.size; return RG.enabled && RG.appOn && RG.toolbars && RG.navBars && z.width > z.height && z.height > 300 && z.height < 500; }
static BOOL Lies(UIViewController *c) { CGSize z = c.viewIfLoaded.window.bounds.size; return Turned() && z.width > z.height; }

@interface RGCross : NSObject   // stands for "Cancel"
@property (nonatomic, strong) UIBarButtonItem *real;
@end
@implementation RGCross
- (void)press {
    UIBarButtonItem *i = _real; if (!i) return;
    if (i.action) { [UIApplication.sharedApplication sendAction:i.action to:i.target from:i forEvent:nil]; return; }
    UIAction *a = i.primaryAction; SEL go = NSSelectorFromString(@"performWithSender:target:");
    if (a && [a respondsToSelector:go]) ((void (*)(id, SEL, id, id))objc_msgSend)(a, go, i, nil);
}
@end

static void Dress(PUCarouselSharingViewController *me) {
    UINavigationController *nav = me.navigationController; if (!nav) return;
    UIViewController *page = me; while (page.parentViewController && page.parentViewController != nav) page = page.parentViewController;
    BOOL on = Lies(me); UINavigationItem *item = page.navigationItem; UIBarButtonItem *left = item.leftBarButtonItem;
    RGCross *mine = left ? objc_getAssociatedObject(left, &kCross) : nil;
    if (on && left && !mine && item.leftBarButtonItems.count == 1 && !left.image && !left.customView && (left.action || left.primaryAction)) {
        RGCross *x = [RGCross new]; x.real = left;
        UIBarButtonItem *b = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"xmark"] style:UIBarButtonItemStylePlain target:x action:@selector(press)];
        b.accessibilityLabel = left.title ?: [[NSBundle bundleForClass:UIView.class] localizedStringForKey:@"Cancel" value:@"Cancel" table:nil];
        objc_setAssociatedObject(b, &kCross, x, OBJC_ASSOCIATION_RETAIN_NONATOMIC); [item setLeftBarButtonItem:b animated:NO]; sShown++;
    } else if (!on && mine.real) [item setLeftBarButtonItem:mine.real animated:NO];
    BOOL dark = me.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    for (UIView *v in @[ nav.view, page.view, me.view, me.mainCollectionView ?: me.view ]) {
        UIColor *old = objc_getAssociatedObject(v, &kOld); BOOL black = on && dark;
        if (black && ![v.backgroundColor isEqual:UIColor.blackColor]) { if (!old) objc_setAssociatedObject(v, &kOld, v.backgroundColor ?: UIColor.clearColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC); v.backgroundColor = UIColor.blackColor; }
        else if (!black && old) { v.backgroundColor = old; objc_setAssociatedObject(v, &kOld, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    }
}

%group Choose
%hook PUCarouselSharingViewController
- (void)_getMainCollectionViewFrame:(CGRect *)f collectionViewLayoutInsets:(UIEdgeInsets *)i {
    CGRect was = CGRectZero; UIEdgeInsets in = UIEdgeInsetsZero; %orig(&was, &in); sHigh = 0;
    TRY(if (Lies(self)) {
        UIView *all = self.navigationController.view ?: self.view.window; CGFloat y = [self.view convertPoint:CGPointZero toView:all].y, high = all.bounds.size.height;
        CGFloat top = y + was.origin.y + in.top, end = y + CGRectGetMaxY(was) - in.bottom, d = kFrom - top, e = high - kLeft - end; sWas = CGRectMake(0, top, was.size.width, end - top);
        if (fabs(d) < 50 && fabs(e) < 60 && high - kLeft - kFrom > 200) { was.origin.y += d; was.size.height += e - d; sHigh = high - kLeft - kFrom; }
        sNow = CGRectMake(0, was.origin.y + y, was.size.width, was.size.height);
    });
    if (f) *f = was;
    if (i) *i = in;
}
- (CGSize)_sizeForItemAtIndexPath:(id)p { CGSize z = %orig; if (sHigh > 0 && z.height > sHigh + .4 && Turned()) { z.width = floor(z.width * sHigh / z.height); z.height = sHigh; } return z; }
- (void)viewWillAppear:(BOOL)a { %orig; TRY(Dress(self)); }
- (void)viewDidLayoutSubviews { %orig; TRY(Dress(self)); }
%end
%hook PUPhotosSharingViewControllerSpec
- (double)interItemSpacing { double d = %orig; return Turned() ? MIN(d, kApart) : d; }
- (double)interItemSpacingForWidth:(double)w { double d = %orig; return Turned() ? MIN(d, kApart) : d; }
%end
%hook PUPhotosSharingGridCell
- (void)layoutSubviews {
    %orig;
    TRY({
        UIView *v = self.photoView; CGSize z = v.bounds.size; static char mark; BOOL on = Turned() && z.height > 100, was = objc_getAssociatedObject(v, &mark) != nil; if (!v || (!on && !was)) return;
        NSMutableArray<UIView *> *all = [NSMutableArray arrayWithObject:v]; [all addObjectsFromArray:v.subviews];
        for (UIView *k in all) if (k == v || (k.layer.cornerRadius > 3 && fabs(k.bounds.size.width - z.width) < 2 && fabs(k.bounds.size.height - z.height) < 2)) { k.layer.cornerRadius = on ? kRound : 8; k.layer.cornerCurve = kCACornerCurveContinuous; k.layer.masksToBounds = YES; }
        objc_setAssociatedObject(v, &mark, on ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    });
}
%end
%end

NSString *RGPhotoShareNote(void) { return [NSString stringWithFormat:@"sharing sideways: crosses %d pictures %@ to %@ wrong %@", sShown, NSStringFromCGRect(sWas), NSStringFromCGRect(sNow), sWrong ?: @"-"]; }
void RGStartPhotoShare(void) {
    Class c = NSClassFromString(@"PUCarouselSharingViewController"), g = NSClassFromString(@"PUPhotosSharingGridCell"), s = NSClassFromString(@"PUPhotosSharingViewControllerSpec");
    for (NSString *n in @[ @"_getMainCollectionViewFrame:collectionViewLayoutInsets:", @"_sizeForItemAtIndexPath:", @"mainCollectionView" ]) if (![c instancesRespondToSelector:NSSelectorFromString(n)]) return;
    if (![g instancesRespondToSelector:@selector(photoView)] || ![s instancesRespondToSelector:@selector(interItemSpacing)] || ![s instancesRespondToSelector:@selector(interItemSpacingForWidth:)]) return;
    %init(Choose);
}
