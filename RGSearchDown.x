// The search bar at the bottom, as on iOS 27. Settings holds it in a PSKeyboardNavigationSearchBar that
// sits inside the navigation bar at the top; we pin that bar to the bottom of the screen instead, and
// lift it above the keyboard while it is open so it stays usable. A switch (searchDown) turns it on; off,
// nothing here runs and iOS keeps it at the top.
#import "RGShared.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <notify.h>

@interface PSKeyboardNavigationSearchBar : UISearchBar
@end

#define TRY(...) @try { __VA_ARGS__; } @catch (NSException *e) {}

static BOOL Down(void) { return RG.enabled && RG.appOn && RG.searchDown; }
static __weak UIView *sBar;            // the search bar we moved, if any
static CGFloat sKbTop = CGFLOAT_MAX;   // the keyboard's top in window points; CGFLOAT_MAX when it is away

// Where the bar should stand, in its own superview's coordinates (the nav bar, whose top never moves).
static CGFloat TargetY(UIView *bar) {
    UIWindow *w = bar.window; UIView *nav = bar.superview;
    if (!w || !nav) return NAN;
    CGFloat h = bar.bounds.size.height > 1 ? bar.bounds.size.height : 55;
    CGFloat navTop = [nav convertPoint:CGPointZero toView:w].y;
    CGFloat floor = w.bounds.size.height - w.safeAreaInsets.bottom;   // above the home indicator
    CGFloat limit = MIN(floor, sKbTop);                              // or above the keyboard
    return (limit - h - 8) - navTop;
}

%group SearchDown
%hook PSKeyboardNavigationSearchBar
// iOS lays the bar out at the top; we send it down each time its frame or centre is set.
- (void)setFrame:(CGRect)f {
    if (Down()) { sBar = self; CGFloat y = TargetY((UIView *)self); if (!isnan(y)) f.origin.y = y; }
    %orig(f);
}
- (void)setCenter:(CGPoint)c {
    if (Down()) { sBar = self; CGFloat y = TargetY((UIView *)self); if (!isnan(y)) c.y = y + self.bounds.size.height / 2; }
    %orig(c);
}
%end
%end

// Put the bar where it belongs now (after the keyboard moved, or the switch changed), riding iOS's own
// keyboard animation when there is one.
static void Reposition(double dur, UIViewAnimationCurve curve) {
    UIView *bar = sBar; if (!bar || !bar.window) return;
    if (!Down()) { [bar.superview setNeedsLayout]; return; }   // back to the top: iOS lays it out again
    CGFloat y = TargetY(bar); if (isnan(y)) return;
    CGRect f = bar.frame; if (fabs(f.origin.y - y) < 0.5) return;
    f.origin.y = y;
    void (^set)(void) = ^{ bar.frame = f; };
    if (dur > 0) [UIView animateWithDuration:dur delay:0 options:(UIViewAnimationOptions)(curve << 16) animations:set completion:nil];
    else [UIView performWithoutAnimation:set];
}

void RGStartSearchDown(void) {
    if (!NSClassFromString(@"PSKeyboardNavigationSearchBar")) return;
    %init(SearchDown);
    NSNotificationCenter *c = NSNotificationCenter.defaultCenter;
    [c addObserverForName:UIKeyboardWillChangeFrameNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        TRY({
            UIView *bar = sBar; UIWindow *w = bar.window;
            if (w) {
                CGRect end = [n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
                CGRect inWin = [w convertRect:end fromView:nil];
                BOOL shown = end.size.height > 1 && CGRectGetMinY(inWin) < w.bounds.size.height - 1;
                sKbTop = shown ? CGRectGetMinY(inWin) : CGFLOAT_MAX;
            }
            Reposition([n.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue], (UIViewAnimationCurve)[n.userInfo[UIKeyboardAnimationCurveUserInfoKey] integerValue]);
        });
    }];
    [c addObserverForName:UIKeyboardWillHideNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        TRY({ sKbTop = CGFLOAT_MAX; Reposition([n.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue], (UIViewAnimationCurve)[n.userInfo[UIKeyboardAnimationCurveUserInfoKey] integerValue]); });
    }];
    int t; notify_register_dispatch(kRGUpdated, &t, dispatch_get_main_queue(), ^(int x) { TRY(Reposition(0, 0)); });
}
