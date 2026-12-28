// The Home Screen's own process (SpringBoard): safe mode, and a description of what is on screen.
// Only when RGHomeAllows() is anything hooked here (RGHomeGlass.x).
#import "RGShared.h"
#import <notify.h>

BOOL RGInHome;
static BOOL sAllowed;
BOOL RGHomeAllows(void) { return sAllowed; }

// ------------------------------------------------------------- description ---

static NSArray<UIWindow *> *AllWindows(void) {
    SEL s = NSSelectorFromString(@"allWindowsIncludingInternalWindows:onlyVisibleWindows:");
    if (![UIWindow respondsToSelector:s]) return @[];
    return ((NSArray *(*)(id, SEL, BOOL, BOOL))[UIWindow methodForSelector:s])(UIWindow.class, s, YES, YES);
}

static int Views(UIView *v) { int n = 1; for (UIView *k in v.subviews) n += Views(k); return n; }

// How iOS asks each widget to draw itself, and whether it could leave its background out. Settings only,
// not which app it is from or what it shows.
static id Ask(id o, NSString *key) { @try { return [o valueForKey:key]; } @catch (NSException *e) { return @"?"; } }
static void Hosts(UIView *v, NSMutableSet *seen, NSMutableString *out) {
    UIResponder *r = v.nextResponder;
    if ([r isKindOfClass:NSClassFromString(@"CHUISWidgetHostViewController")] && ![seen containsObject:r]) {
        [seen addObject:r];
        id d = Ask(r, @"_descriptor");
        [out appendFormat:@"%.0fx%.0f window %d policy %@ scheme %@ colours %@ mode %@ material %@/%@ | removable %@ transparent %@ style %@ vibrant %@\n", v.bounds.size.width, v.bounds.size.height, v.window != nil,
            Ask(r, @"backgroundViewPolicy"), Ask(r, @"renderScheme"), Ask(r, @"colorScheme"), Ask(r, @"presentationMode"), Ask(r, @"usesSystemBackgroundMaterial"), Ask(r, @"drawSystemBackgroundMaterialIfNecessary"),
            Ask(d, @"backgroundRemovable"), Ask(d, @"transparent"), Ask(d, @"preferredBackgroundStyle"), Ask(d, @"supportsVibrantContent")];
        [out appendFormat:@"   measures %@\n", Ask(r, @"metrics")];
    }
    for (UIView *k in v.subviews) Hosts(k, seen, out);
}
static NSString *Widgets(NSArray<UIWindow *> *windows) {
    NSMutableString *s = [NSMutableString stringWithString:@"\n-- widgets\n"];
    NSMutableSet *seen = [NSMutableSet new];
    for (UIWindow *w in windows) @try { Hosts(w, seen, s); } @catch (NSException *e) {}
    Class c = NSClassFromString(@"CHSWidgetRenderScheme"), h = NSClassFromString(@"CHUISWidgetHostViewController");
    SEL make = NSSelectorFromString(@"initWithRenderingMode:backgroundViewPolicy:");
    if ([c instancesRespondToSelector:make]) for (unsigned long long p = 0; p < 4; p++) @try {
        [s appendFormat:@"scheme %llu: %@\n", p, ((id (*)(id, SEL, unsigned long long, unsigned long long))[c instanceMethodForSelector:make])([c alloc], make, 1, p)];
    } @catch (NSException *e) {}
    for (NSString *n in @[ @"setRenderScheme:", @"setBackgroundViewPolicy:", @"setUsesOpaqueContent:", @"_updateBackgroundMaterialAndColor", @"_updatePersistedSnapshotContentIfNecessary", @"_setBackgroundViewMode:" ]) [s appendFormat:@"%@ %d ", n, [h instancesRespondToSelector:NSSelectorFromString(n)]];
    return [s stringByAppendingString:@"\n"];
}

// Class names, sizes and materials only: never a text or a picture from the screen.
static NSString *Text(void) {
    NSMutableString *s = [NSMutableString stringWithFormat:@"Reglass %s Home Screen, iOS %@, screen %@ @%.0fx, dark %d, allowed %d\nglass %.2f notes %.2f highlights %.2f\n%@\n", RG_VERSION, UIDevice.currentDevice.systemVersion,
        NSStringFromCGSize(UIScreen.mainScreen.bounds.size), UIScreen.mainScreen.scale, UIScreen.mainScreen.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark, sAllowed, RG.glass, RG.noteGlass, RG.highlights, RGHomeGlassNote()];
    NSArray *windows = AllWindows();
    NSArray *over = @[ @"ControlCenter", @"CCUI", @"CoverSheet", @"Banner", @"Notif", @"BN" ], *home = @[ @"HomeScreen", @"Library", @"Folder", @"ContextMenu", @"Switcher", @"Transient", @"Alert", @"Modal" ];
    BOOL (^has)(UIWindow *, NSArray *) = ^BOOL(UIWindow *w, NSArray *names) {
        NSString *all = [NSStringFromClass(w.class) stringByAppendingString:NSStringFromClass(w.rootViewController.class) ?: @""];
        for (NSString *n in names) if ([all containsString:n]) return YES;
        return NO;
    };
    BOOL (^shown)(UIWindow *) = ^BOOL(UIWindow *w) { return !w.hidden && w.alpha >= .01; };
    // The Home Screen itself only when nothing lies over it.
    BOOL covered = NO;
    for (UIWindow *w in windows) if (shown(w) && has(w, over)) covered = YES;
    for (UIWindow *w in windows) {
        [s appendFormat:@"\n-- window %@ level %.0f root %@ views %d alpha %.2f\n", NSStringFromClass(w.class), w.windowLevel, w.rootViewController.class, Views(w), w.alpha];
        if (!shown(w) || !has(w, covered ? over : home)) continue;
        NSString *d = RGDescribeView(w);
        [s appendString:d.length > 90000 ? [d substringToIndex:90000] : d];
    }
    [s appendFormat:@"\n%@\n", RGLockClockNote()];
    [s appendFormat:@"%@\n", RGHomePopsNote()];
    [s appendFormat:@"%@\n%@\n", RGIconsNote(), RGIconSizeNote()];
    [s appendFormat:@"customise page seen %llx clock %llx\n", RGGetState(kRGSeen), RGGetState(kRGClock)];
    [s appendString:Widgets(windows)];
    if (RG.keyboard && RGKeyboardNote()) [s appendFormat:@"\n-- keyboard\n%@", RGKeyboardNote()];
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
    RGInHome = YES;
    sAllowed = RG.enabled && RGGuardHome();
    int token;
    notify_register_dispatch(kRGHome, &token, dispatch_get_main_queue(), ^(int t) { Later(); });
    // The settings as they are now, also for what is described.
    notify_register_dispatch(kRGUpdated, &token, dispatch_get_main_queue(), ^(int t) { RGLoadSettings(); if (sAllowed) { RGStartTaps(); RGRefreshHomeGlass(); RGRefreshLockClock(); RGRefreshIcons(); } });
    if (sAllowed) RGStartTaps();
    if (sAllowed) RGStartHomeGlass();
    if (sAllowed) RGStartLockClock();
    if (sAllowed) RGStartIcons();
    if (sAllowed) RGStartHomePops();
    if (sAllowed && RG.iconMenu) RGStartMenus();
    if (sAllowed && RG.searchBars) RGStartHomePages();
    if (sAllowed && RG.keyboard) RGStartKeyboard();   // App Library search: SpringBoard draws that keyboard itself
}
