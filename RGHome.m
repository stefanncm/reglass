// The Home Screen's own process (SpringBoard): safe mode, and a description of what is on screen.
// Only when RGHomeAllows() is anything hooked here (RGHomeGlass.x).
#import "RGShared.h"
#import <notify.h>
#import <objc/message.h>
#import <dlfcn.h>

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

// The recorder, switched on in Settings: a small circle that floats over everything. A touch starts iOS's own screen
// recording and writes down what moves; a second touch, or thirty seconds, ends both, and what is on the screen is added,
// all of it to paste. It can be pushed aside, and a long press opens these settings.
#define kRecord 30
static const CGFloat kCircle = 48;   // 8 mm at 460 pixels to the inch
@interface RGPillWindow : UIWindow   // only as large as the circle: nothing beside it loses its touches
@end
@implementation RGPillWindow
- (BOOL)_shouldCreateContextAsSecure { return YES; }   // or the Lock Screen would hide it
- (BOOL)canBecomeKeyWindow { return NO; }
@end

@interface RGRecorder : NSObject
@end
@implementation RGRecorder { RGPillWindow *_window; UIView *_pill, *_dot; UILabel *_text; UINotificationFeedbackGenerator *_done; UIImpactFeedbackGenerator *_go; int _turn; CGPoint _from; BOOL _saving, _video; NSString *_film; CFTimeInterval _began; }

// A number while it runs, else a dot; the words are for VoiceOver.
- (void)say:(NSString *)t number:(int)n dot:(UIColor *)c {
    _text.text = n > 0 ? [NSString stringWithFormat:@"%d", n] : @""; _dot.hidden = n > 0; _dot.backgroundColor = c; _pill.accessibilityLabel = t;
    _pill.layer.borderColor = (RGRecording ? UIColor.systemRedColor : [UIColor colorWithWhite:1 alpha:.3]).CGColor; _pill.layer.borderWidth = RGRecording ? 1.5 : .7;
}
- (void)rest { [self say:@"Record" number:0 dot:UIColor.systemRedColor]; }

// iOS's own screen recording, the one of Control Center, which runs in SpringBoard too. It goes to Photos. One that was
// started there, or a screen that is mirrored, is left alone.
static id Films(void) {
    Class c = NSClassFromString(@"RPScreenRecorder"); SEL s = NSSelectorFromString(@"sharedRecorder");
    if (!c) { dlopen("/System/Library/Frameworks/ReplayKit.framework/ReplayKit", RTLD_LAZY); c = NSClassFromString(@"RPScreenRecorder"); }
    return [c respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(c, s) : nil;
}
- (void)film {
    _video = NO; _film = @"not asked"; _began = CACurrentMediaTime();
    if (UIScreen.mainScreen.isCaptured) { _film = @"left alone, the screen was recorded or mirrored already"; return; }
    @try {
        id r = Films(); SEL s = NSSelectorFromString(@"startSystemRecordingWithMicrophoneEnabled:handler:"), end = NSSelectorFromString(@"stopSystemRecording:");
        if (![r respondsToSelector:s] || ![r respondsToSelector:end]) { _film = @"this iOS has no such command"; return; }
        int mine = _turn; _video = YES; _film = @"asked, no answer";
        void (^done)(NSError *) = ^(NSError *e) { dispatch_async(dispatch_get_main_queue(), ^{
            if (mine != self->_turn) { if (!e) [self cut]; return; }   // stopped before it had begun
            self->_film = e ? [NSString stringWithFormat:@"failed: %@ %ld %@", e.domain, (long)e.code, e.localizedDescription] : [NSString stringWithFormat:@"began at %.0f", (CACurrentMediaTime() - self->_began) * 1000];
            if (e) self->_video = NO;
            RGRec([@"video " stringByAppendingString:self->_film]);
        }); };
        ((void (*)(id, SEL, BOOL, id))objc_msgSend)(r, s, NO, done);
    } @catch (NSException *e) { _video = NO; _film = [NSString stringWithFormat:@"%@ %@", e.name, e.reason]; }
}
- (void)cut {
    @try { ((void (*)(id, SEL, id))objc_msgSend)(Films(), NSSelectorFromString(@"stopSystemRecording:"), ^(NSError *e) {}); } @catch (NSException *e) {}
}
- (void)unfilm { if (!_video) return; _video = NO; [self cut]; }

- (void)show:(BOOL)on {
    if (!on) {
        _turn++; _saving = NO; [self unfilm]; if (RGRecording) { RGRecordStop(); RGRecordEnd(); }
        UIWindow *w = _window; _window = nil;
        [UIView animateWithDuration:.25 animations:^{ w.alpha = 0; } completion:^(BOOL f) { w.hidden = YES; }];
        return;
    }
    if (_window) return;
    UIWindowScene *scene = nil; CGFloat top = 0;
    for (UIWindow *w in AllWindows()) { top = MAX(top, w.safeAreaInsets.top); if (w.windowScene && [NSStringFromClass(w.class) isEqualToString:@"SBHomeScreenWindow"]) scene = w.windowScene; }
    if (!scene) for (UIScene *s in UIApplication.sharedApplication.connectedScenes) if ([s isKindOfClass:UIWindowScene.class] && ((UIWindowScene *)s).screen == UIScreen.mainScreen) { scene = (UIWindowScene *)s; break; }
    if (!scene) return;
    _window = [[RGPillWindow alloc] initWithWindowScene:scene];
    CGSize z = UIScreen.mainScreen.bounds.size;
    _window.frame = CGRectMake((z.width - kCircle) / 2, MAX(top, 20) + 4, kCircle, kCircle); _window.windowLevel = 1100; _window.backgroundColor = UIColor.clearColor;
    _pill = [[UIView alloc] initWithFrame:_window.bounds]; _pill.backgroundColor = [UIColor colorWithWhite:0 alpha:.82]; _pill.layer.cornerRadius = kCircle / 2;
    _dot = [[UIView alloc] initWithFrame:CGRectMake(kCircle / 2 - 7, kCircle / 2 - 7, 14, 14)]; _dot.layer.cornerRadius = 7;
    _text = [[UILabel alloc] initWithFrame:_pill.bounds]; _text.textAlignment = NSTextAlignmentCenter; _text.textColor = UIColor.whiteColor; _text.font = [UIFont monospacedDigitSystemFontOfSize:18 weight:UIFontWeightSemibold];
    [_pill addSubview:_dot]; [_pill addSubview:_text]; [_window addSubview:_pill];
    _pill.isAccessibilityElement = YES; _pill.accessibilityTraits = UIAccessibilityTraitButton;
    UILongPressGestureRecognizer *press = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(pressed:)];
    [_pill addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped)]];
    [_pill addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(moved:)]]; [_pill addGestureRecognizer:press];
    _go = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleHeavy]; _done = [UINotificationFeedbackGenerator new];
    [self rest];
    _window.hidden = NO;
}

- (void)moved:(UIPanGestureRecognizer *)g {   // the finger stays at the same spot of the circle
    CGPoint p = [g locationInView:nil], c = _window.center; CGSize z = UIScreen.mainScreen.bounds.size;
    if (g.state == UIGestureRecognizerStateBegan) { _from = p; return; }
    if (g.state != UIGestureRecognizerStateChanged) return;
    _window.center = CGPointMake(MIN(MAX(c.x + p.x - _from.x, 30), z.width - 30), MIN(MAX(c.y + p.y - _from.y, 45), z.height - 45));
}

- (void)pressed:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    NSURL *u = [NSURL URLWithString:@"prefs:root=Reglass"];
    Class c = NSClassFromString(@"LSApplicationWorkspace"); SEL one = NSSelectorFromString(@"defaultWorkspace"), open = NSSelectorFromString(@"openSensitiveURL:withOptions:");
    id w = [c respondsToSelector:one] ? ((id (*)(id, SEL))objc_msgSend)(c, one) : nil;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{   // asked from the main thread it could wait for itself
        @try { if ([w respondsToSelector:open]) ((BOOL (*)(id, SEL, id, id))objc_msgSend)(w, open, u, nil); } @catch (NSException *e) {}
    });
}

- (void)tapped { if (_saving) return; if (RGRecording) [self finish]; else [self start]; }
- (void)start {
    int mine = ++_turn;
    RGRecordBegin();
    [self film];
    [_go impactOccurred]; [_done prepare];
    for (int i = 0; i <= kRecord; i++) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, i * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (mine != self->_turn || !RGRecording) return;
        RGRecordFront();
        if (i == kRecord) [self finish]; else [self say:[NSString stringWithFormat:@"Stop, %d", kRecord - i] number:kRecord - i dot:UIColor.systemRedColor];
    });
}
- (void)finish {
    int mine = ++_turn;
    [self unfilm]; _saving = YES; NSString *film = _film;
    RGRecordStop();
    [self say:@"Saving" number:0 dot:UIColor.systemYellowColor];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (RGGetState(kRGShot) >> 3 ? 25 : 8) * NSEC_PER_SEC / 10), dispatch_get_main_queue(), ^{
        if (mine != self->_turn) return;
        self->_saving = NO; BOOL good = NO;
        @try { NSString *moved = RGRecordEnd(); UIPasteboard.generalPasteboard.string = [NSString stringWithFormat:@"%@\nvideo %@\n%@\n", Text(), film, moved]; good = YES; } @catch (NSException *e) {}
        [self->_done notificationOccurred:good ? UINotificationFeedbackTypeSuccess : UINotificationFeedbackTypeError];
        [self say:good ? @"Copied" : @"Failed" number:0 dot:good ? UIColor.systemGreenColor : UIColor.systemOrangeColor];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ if (mine == self->_turn) [self rest]; });
    });
}
@end

static void Recorder(void) {
    static RGRecorder *one; if (!one) { one = [RGRecorder new]; RGRecordStop(); }   // it may have been on when SpringBoard was closed
    CFPreferencesSynchronize((__bridge CFStringRef)kRGDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    id v = CFBridgingRelease(CFPreferencesCopyValue(CFSTR("recorder"), (__bridge CFStringRef)kRGDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost));
    @try { [one show:[v respondsToSelector:@selector(boolValue)] && [v boolValue]]; } @catch (NSException *e) {}
}

// ------------------------------------------------------------------- start ---

void RGStartHome(void) {
    RGInHome = YES;
    sAllowed = RG.enabled && RGGuardHome();
    int token;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ Recorder(); });   // the screen has to be there first
    // The settings as they are now, also for what is described.
    notify_register_dispatch(kRGUpdated, &token, dispatch_get_main_queue(), ^(int t) { RGLoadSettings(); Recorder(); if (sAllowed) { RGStartTaps(); RGRefreshHomeGlass(); RGRefreshLockClock(); RGRefreshIcons(); } });
    if (sAllowed) RGStartTaps();
    if (sAllowed) RGStartHomeGlass();
    if (sAllowed) RGStartPower();
    if (sAllowed) RGStartBlocks();
    if (sAllowed) RGStartEditor();
    if (sAllowed) RGStartLockClock();
    if (sAllowed) RGStartIcons();
    if (sAllowed) RGStartHomePops();
    if (sAllowed && RG.iconMenu) RGStartMenus();
    if (sAllowed && RG.searchBars) RGStartHomePages();
    if (sAllowed && RG.keyboard) RGStartKeyboard();   // App Library search: SpringBoard draws that keyboard itself
}
