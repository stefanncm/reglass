// The Home Screen's own process (SpringBoard): safe mode, and a description of what is on screen.
// Only when RGHomeAllows() is anything hooked here (RGHomeGlass.x).
#import "RGShared.h"
#import <notify.h>

static BOOL sAllowed;
BOOL RGHomeAllows(void) { return sAllowed; }

// ------------------------------------------------------------- description ---

static NSArray<UIWindow *> *AllWindows(void) {
    SEL s = NSSelectorFromString(@"allWindowsIncludingInternalWindows:onlyVisibleWindows:");
    if (![UIWindow respondsToSelector:s]) return @[];
    return ((NSArray *(*)(id, SEL, BOOL, BOOL))[UIWindow methodForSelector:s])(UIWindow.class, s, YES, YES);
}

static int Views(UIView *v) { int n = 1; for (UIView *k in v.subviews) n += Views(k); return n; }

// Class names, sizes and materials only: never a text or a picture from the screen.
static NSString *Text(void) {
    NSMutableString *s = [NSMutableString stringWithFormat:@"Reglass %s Home Screen, iOS %@, screen %@ @%.0fx, dark %d, allowed %d\nglass %.2f notes %.2f highlights %.2f\n%@\n", RG_VERSION, UIDevice.currentDevice.systemVersion,
        NSStringFromCGSize(UIScreen.mainScreen.bounds.size), UIScreen.mainScreen.scale, UIScreen.mainScreen.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark, sAllowed, RG.glass, RG.noteGlass, RG.highlights, RGHomeGlassNote()];
    for (UIWindow *w in AllWindows()) {
        NSString *k = NSStringFromClass(w.class), *all = [k stringByAppendingString:NSStringFromClass(w.rootViewController.class) ?: @""];
        [s appendFormat:@"\n-- window %@ level %.0f root %@ views %d alpha %.2f\n", k, w.windowLevel, w.rootViewController.class, Views(w), w.alpha];
        BOOL wanted = NO;
        for (NSString *n in @[ @"ControlCenter", @"CCUI", @"CoverSheet", @"Banner", @"Notif", @"BN" ]) if ([all containsString:n]) wanted = YES;
        if (!wanted || w.hidden || w.alpha < .01) continue;
        NSString *d = RGDescribeView(w);
        [s appendString:d.length > 60000 ? [d substringToIndex:60000] : d];
    }
    return s;
}

// The button in Settings: eight seconds to open what is to be described, then two taps to feel.
static void Later(void) {
    static int turn; int mine = ++turn;
    UINotificationFeedbackGenerator *tap = [UINotificationFeedbackGenerator new];
    [tap prepare];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (mine != turn) return;
        @try { UIPasteboard.generalPasteboard.string = Text(); [tap notificationOccurred:UINotificationFeedbackTypeSuccess]; }
        @catch (NSException *e) { [tap notificationOccurred:UINotificationFeedbackTypeError]; }
    });
}

// ------------------------------------------------------------------- start ---

void RGStartHome(void) {
    sAllowed = RG.enabled && RGGuardHome();
    int token;
    notify_register_dispatch(kRGHome, &token, dispatch_get_main_queue(), ^(int t) { Later(); });
    // The settings as they are now, also for what is described.
    notify_register_dispatch(kRGUpdated, &token, dispatch_get_main_queue(), ^(int t) { RGLoadSettings(); if (sAllowed) RGRefreshHomeGlass(); });
    if (sAllowed) RGStartHomeGlass();
}
