// The power button of Control Center, as on iOS 27: a tap only makes it bounce, holding it opens the power screen. Ours has four
// sliders: power off, reboot, userspace reboot and respring.
#import "RGShared.h"
#import <dlfcn.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <spawn.h>
#import <sys/wait.h>

#define TRY(...) @try { __VA_ARGS__; } @catch (NSException *e) {}

static BOOL On(void) { return RG.enabled && RG.controlCenter; }
static id Ask(id o, NSString *getter) { SEL s = NSSelectorFromString(getter); return [o respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(o, s) : nil; }

// ------------------------------------------------------------ what they do ---

typedef NS_ENUM(int, RGEnd) { RGEndOff, RGEndReboot, RGEndUserspace, RGEndRespring };

static id System(void) { return Ask(NSClassFromString(@"FBSystemService"), @"sharedInstance"); }
static BOOL Tell(SEL s, BOOL yes) { id f = System(); if (![f respondsToSelector:s]) return NO; ((void (*)(id, SEL, BOOL))objc_msgSend)(f, s, yes); return YES; }

// Beside our own library, in whatever folder the jailbreak lives.
static NSString *Helper(void) {
    Dl_info me; if (!dladdr((void *)Helper, &me) || !me.dli_fname) return nil;
    for (NSString *start in @[ @(me.dli_fname), [@(me.dli_fname) stringByResolvingSymlinksInPath] ])
        for (NSString *d = start.stringByDeletingLastPathComponent; d.length > 1; d = d.stringByDeletingLastPathComponent) {
            NSString *p = [d stringByAppendingPathComponent:@"usr/libexec/reglass-restart"];
            if (access(p.fileSystemRepresentation, X_OK) == 0) return p;
        }
    return nil;
}
static void Userspace(void (^failed)(int)) {
    NSString *p = Helper(); if (!p) { failed(-1); return; }
    extern char **environ; pid_t pid = 0; const char *path = p.fileSystemRepresentation; char *args[] = { (char *)path, NULL };
    int e = posix_spawn(&pid, path, NULL, NULL, args, environ);
    if (e) { failed(1000 + e); return; }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        int s = 0; pid_t r; while ((r = waitpid(pid, &s, 0)) < 0 && errno == EINTR) {}
        int code = r == pid && WIFEXITED(s) ? WEXITSTATUS(s) : r == pid ? 200 + WTERMSIG(s) : 0;
        if (code) dispatch_async(dispatch_get_main_queue(), ^{ failed(code); });
    });
}

// -------------------------------------------------------------- one slider ---

@interface RGSlide : UIView
@property (nonatomic, copy) void (^done)(void);
@end
@implementation RGSlide { UIView *_knob; UILabel *_text; UIImpactFeedbackGenerator *_tick; CGFloat _from; BOOL _over; }
static const CGFloat kEdge = 5;
- (instancetype)initWithText:(NSString *)t symbol:(NSString *)n colour:(UIColor *)c {
    if (!(self = [super initWithFrame:CGRectMake(0, 0, 325, 72)])) return nil;
    CGFloat h = 72, k = h - 2 * kEdge;
    self.layer.cornerRadius = h / 2; self.layer.borderWidth = RG.borderTheme ? RGBorderWidth() : 1 / UIScreen.mainScreen.scale; self.layer.borderColor = (RG.borderTheme ? RGBorderColor(RGSystemDark()) : [UIColor colorWithWhite:1 alpha:.3]).CGColor;
    self.backgroundColor = [UIColor colorWithWhite:1 alpha:.2];
    _text = [[UILabel alloc] initWithFrame:CGRectMake(h, 0, 325 - h - 14, h)];
    _text.text = t; _text.textAlignment = NSTextAlignmentCenter; _text.font = [UIFont systemFontOfSize:20]; _text.textColor = [UIColor colorWithWhite:1 alpha:.88]; _text.adjustsFontSizeToFitWidth = YES; _text.minimumScaleFactor = .7;
    [self addSubview:_text];
    _knob = [[UIView alloc] initWithFrame:CGRectMake(kEdge, kEdge, k, k)]; _knob.backgroundColor = RGSystemDark() ? UIColor.blackColor : UIColor.whiteColor; _knob.layer.cornerRadius = k / 2;
    UIImageView *i = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:n withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:27 weight:UIImageSymbolWeightMedium]]];
    i.tintColor = c; i.contentMode = UIViewContentModeCenter; i.frame = _knob.bounds; [_knob addSubview:i];
    [self addSubview:_knob];
    [self addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pan:)]];
    _tick = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleHeavy];
    self.isAccessibilityElement = YES; self.accessibilityLabel = t;
    return self;
}
- (void)traitCollectionDidChange:(UITraitCollection *)old {
    [super traitCollectionDidChange:old];
    if (RG.borderTheme && old.userInterfaceStyle != self.traitCollection.userInterfaceStyle)
        self.layer.borderColor = RGBorderColor(RGSystemDark()).CGColor;
}
- (CGFloat)way { return self.bounds.size.width - 2 * kEdge - _knob.bounds.size.width; }
- (void)put:(CGFloat)x {
    CGRect f = _knob.frame; f.origin.x = kEdge + x; _knob.frame = f;
    _text.alpha = MAX(1 - 2.2 * x / self.way, 0);
}
// Only from the knob, and it counts once the knob is at the far end: a careless stroke does nothing.
- (void)pan:(UIPanGestureRecognizer *)g {
    if (_over) return;
    if (g.state == UIGestureRecognizerStateBegan) {
        CGPoint start = [g locationInView:self], moved = [g translationInView:self]; start.x -= moved.x;
        if (start.x > CGRectGetMaxX(_knob.frame) + 12) { g.enabled = NO; g.enabled = YES; return; }
        _from = _knob.frame.origin.x - kEdge; [_tick prepare];
    }
    CGFloat x = MIN(MAX(_from + [g translationInView:self].x, 0), self.way);
    if (g.state == UIGestureRecognizerStateBegan || g.state == UIGestureRecognizerStateChanged) {
        [self put:x];
        if (x >= self.way - 1) { _over = YES; [_tick impactOccurred]; if (_done) _done(); }
    } else [UIView animateWithDuration:.35 delay:0 usingSpringWithDamping:.8 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{ [self put:0]; } completion:nil];
}
- (void)back { _over = NO; [UIView animateWithDuration:.35 animations:^{ [self put:0]; }]; }
@end

// ------------------------------------------------------------- the screen ---

@interface RGPowerWindow : UIWindow
@end
@implementation RGPowerWindow
- (BOOL)_shouldCreateContextAsSecure { return YES; }   // or the Lock Screen would hide it
- (BOOL)canBecomeKeyWindow { return NO; }
@end
@interface RGPowerPage : UIViewController
@end
static RGPowerWindow *sWindow;
@implementation RGPowerPage { UIView *_black, *_all; UILabel *_word; NSArray<RGSlide *> *_slides; int _turn; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskPortrait; }
- (BOOL)_canShowWhileLocked { return YES; }
- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }
- (void)viewDidLoad {
    [super viewDidLoad];
    CGRect b = self.view.bounds; self.view.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark]];
    blur.frame = b; blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; [self.view addSubview:blur];
    UIView *dim = [[UIView alloc] initWithFrame:b]; dim.backgroundColor = [UIColor colorWithWhite:0 alpha:.3]; dim.autoresizingMask = blur.autoresizingMask; [self.view addSubview:dim];
    _all = [[UIView alloc] initWithFrame:b]; _all.autoresizingMask = blur.autoresizingMask; [self.view addSubview:_all];
    UITapGestureRecognizer *away = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(away:)]; [_all addGestureRecognizer:away];
    NSArray *rows = @[ @[ @"slide to power off", @"power", [UIColor colorWithRed:.88 green:.14 blue:.16 alpha:1] ],
                       @[ @"slide to reboot", @"arrow.clockwise", [UIColor colorWithRed:.93 green:.52 blue:.10 alpha:1] ],
                       @[ @"slide to userspace reboot", @"square.3.layers.3d", [UIColor colorWithRed:.45 green:.35 blue:.90 alpha:1] ],
                       @[ @"slide to respring", @"rays", [UIColor colorWithRed:.20 green:.45 blue:.95 alpha:1] ] ];
    CGFloat step = b.size.height > 740 ? 96 : 86, y = b.size.height > 740 ? b.size.height * .2 : 70; NSMutableArray *all = [NSMutableArray new];
    __weak RGPowerPage *me = self;
    for (int i = 0; i < 4; i++) {
        NSString *n = rows[i][1]; if (![UIImage systemImageNamed:n]) n = @"square.stack.3d.up";   // iOS 15
        RGSlide *s = [[RGSlide alloc] initWithText:rows[i][0] symbol:n colour:rows[i][2]];
        CGFloat scale = MIN(1, (b.size.width - 32) / 325);
        s.center = CGPointMake(b.size.width / 2, y + 36 + i * step); s.transform = CGAffineTransformMakeScale(scale, scale);
        s.done = ^{ [me end:(RGEnd)i]; };
        [_all addSubview:s]; [all addObject:s];
    }
    _slides = all;
    CGFloat low = b.size.height - (b.size.height > 740 ? 120 : 90);
    UIButton *x = [UIButton buttonWithType:UIButtonTypeSystem]; x.frame = CGRectMake(b.size.width / 2 - 30, low - 30, 60, 60); x.layer.cornerRadius = 30; x.backgroundColor = [UIColor colorWithWhite:1 alpha:.22]; x.tintColor = UIColor.whiteColor;
    [x setImage:[UIImage systemImageNamed:@"xmark" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:21 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal]; x.accessibilityLabel = @"Cancel";
    [x addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside]; [_all addSubview:x];
    _word = [[UILabel alloc] initWithFrame:CGRectMake(20, low + 34, b.size.width - 40, 24)]; _word.text = @"Cancel"; _word.textAlignment = NSTextAlignmentCenter; _word.font = [UIFont systemFontOfSize:15]; _word.textColor = [UIColor colorWithWhite:1 alpha:.9]; _word.adjustsFontSizeToFitWidth = YES; [_all addSubview:_word];
    _black = [[UIView alloc] initWithFrame:b]; _black.backgroundColor = UIColor.blackColor; _black.alpha = 0; _black.autoresizingMask = blur.autoresizingMask; _black.userInteractionEnabled = NO; [self.view addSubview:_black];
    [self wait];
}
- (void)wait {   // left alone it closes, as iOS's own does
    int mine = ++_turn; __weak RGPowerPage *me = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ RGPowerPage *p = me; if (p && p->_turn == mine) [p close]; });
}
- (void)away:(UITapGestureRecognizer *)g { if ([_all hitTest:[g locationInView:_all] withEvent:nil] == _all) [self close]; }
- (void)close {
    _turn++; RGPowerWindow *w = sWindow; if (!w) return; sWindow = nil; w.userInteractionEnabled = NO;
    [UIView animateWithDuration:.25 animations:^{ w.alpha = 0; } completion:^(BOOL f) { w.hidden = YES; w.rootViewController = nil; }];
}
- (void)failed:(int)code what:(NSString *)what {
    _all.userInteractionEnabled = YES; for (RGSlide *s in _slides) [s back];
    _word.text = [NSString stringWithFormat:@"%@ didn't start (%d)", what, code];
    [UIView animateWithDuration:.25 animations:^{ self->_black.alpha = 0; }]; [self wait];
}
- (void)end:(RGEnd)how {
    _turn++; _all.userInteractionEnabled = NO;
    NSString *what = @[ @"Power off", @"Reboot", @"Userspace reboot", @"Respring" ][how];
    [UIView animateWithDuration:.4 animations:^{ self->_black.alpha = 1; } completion:^(BOOL f) {
        @try {
            if (how == RGEndUserspace) { Userspace(^(int code) { [self failed:code what:what]; }); return; }
            BOOL ok = how == RGEndRespring ? Tell(NSSelectorFromString(@"exitAndRelaunch:"), YES) : Tell(NSSelectorFromString(@"shutdownAndReboot:"), how == RGEndReboot);
            if (!ok) [self failed:-2 what:what];
        } @catch (NSException *e) { [self failed:-3 what:what]; }
    }];
}
@end

static void OpenPower(UIView *from) {
    if (sWindow || !from.window.windowScene) return;
    RGPowerWindow *w = [[RGPowerWindow alloc] initWithWindowScene:from.window.windowScene];
    w.frame = UIScreen.mainScreen.bounds; w.windowLevel = MAX(from.window.windowLevel + 5, 1095); w.backgroundColor = UIColor.clearColor; w.alpha = 0;
    sWindow = w; w.rootViewController = [RGPowerPage new]; w.hidden = NO;
    [UIView animateWithDuration:.3 animations:^{ w.alpha = 1; } completion:^(BOOL f) {
        id c = Ask(NSClassFromString(@"SBControlCenterController"), @"sharedInstanceIfExists"); SEL s = NSSelectorFromString(@"dismissAnimated:");   // out of the way, unseen
        if ([c respondsToSelector:s]) TRY(((void (*)(id, SEL, BOOL))objc_msgSend)(c, s, NO));
    }];
}

// ------------------------------------------------------------- the button ---

@interface RGPowerButton : UIControl
@property (nonatomic) BOOL plus;   // the other corner: a tap starts the editing
@end
@implementation RGPowerButton { UIView *_disc; UIImageView *_sign; UIImpactFeedbackGenerator *_tap, *_hold; }
- (instancetype)initWithFrame:(CGRect)f {
    if (!(self = [super initWithFrame:f])) return nil;
    _disc = [UIView new]; _disc.userInteractionEnabled = NO; _disc.backgroundColor = [UIColor colorWithWhite:1 alpha:.2]; [self addSubview:_disc];
    _sign = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"power" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightSemibold]]];
    _sign.tintColor = UIColor.whiteColor; _sign.contentMode = UIViewContentModeCenter; [_disc addSubview:_sign];
    _tap = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight]; _hold = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [self addTarget:self action:@selector(down) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [self addTarget:self action:@selector(up) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
    UILongPressGestureRecognizer *l = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(held:)]; l.minimumPressDuration = .6; [self addGestureRecognizer:l];
    self.isAccessibilityElement = YES; self.accessibilityLabel = @"Power"; self.accessibilityHint = @"Hold for the power screen"; self.accessibilityTraits = UIAccessibilityTraitButton;
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat d = 34; _disc.bounds = CGRectMake(0, 0, d, d); _disc.center = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds)); _disc.layer.cornerRadius = d / 2; _sign.frame = _disc.bounds;
}
- (void)size:(CGFloat)k { [UIView animateWithDuration:.4 delay:0 usingSpringWithDamping:.5 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{ self->_disc.transform = CGAffineTransformMakeScale(k, k); } completion:nil]; }
- (void)down { [_tap prepare]; [_tap impactOccurred]; [self size:1.4]; }
- (void)up { [self size:1]; }
- (void)setPlus:(BOOL)y {
    _plus = y; if (!y) return;
    _sign.image = [UIImage systemImageNamed:@"plus" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightSemibold]]; self.accessibilityLabel = @"Edit Controls"; self.accessibilityHint = nil;
    [self addTarget:self action:@selector(edit) forControlEvents:UIControlEventTouchUpInside];
}
- (void)edit { for (UIResponder *r = self; r; r = r.nextResponder) if ([NSStringFromClass(r.class) hasPrefix:@"CCUIModularControlCenter"]) { TRY(RGStartEdit((UIViewController *)r)); return; } }
- (void)held:(UILongPressGestureRecognizer *)g { if (g.state != UIGestureRecognizerStateBegan) return; if (_plus) { [self size:1]; [self edit]; return; } [_hold impactOccurred]; [self size:1]; TRY(OpenPower(self)); }
@end

static char kButton, kPlus;
static __weak UIView *sHead;
static double sOpen = 1;   // how far Control Center is open, once that is known: 0 to 1
static CGFloat Seen(void) { double t = MIN(MAX((sOpen - .15) / .6, 0), 1); return t * t * (3 - 2 * t); }
// It sits in the head of Control Center. As on iOS 27 it stays where it is while everything else slides, and only fades.
// (0.3.20 did what the status bar there does, but on a phone with an island that never fades.)
static void Corner(UIView *head, char *key, BOOL plus) {
    RGPowerButton *b = objc_getAssociatedObject(head, key);
    if (!On()) { b.hidden = YES; return; }
    if (!b) { b = [RGPowerButton new]; if (plus) b.plus = YES; b.alpha = RGTileSeen(!plus, Seen()); objc_setAssociatedObject(head, key, b, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    if (b.superview != head) { [head addSubview:b]; sHead = head; }
    CGSize z = head.bounds.size; CGFloat top = head.window.safeAreaInsets.top;
    CGFloat y = top > 55 ? 30 : top > 30 ? 26 : 21.5, side = RGBlockSide(), x = top > 30 ? (side > 0 ? side + 17 : 47) : 24;   // in line with the edge of the controls, as on iOS 27
    if (!CGRectEqualToRect(b.bounds, CGRectMake(0, 0, 52, 52))) b.bounds = CGRectMake(0, 0, 52, 52);
    CGPoint c = CGPointMake(plus ? x : z.width - x, y); if (!CGPointEqualToPoint(b.center, c)) b.center = c;
    b.hidden = z.width > z.height && z.height > 200;
}
static void Along(UIView *head) { Corner(head, &kButton, NO); Corner(head, &kPlus, YES); }
// Each of the two comes and goes with the control below it. iOS doesn't tie that to the finger: past a certain point a control fades by
// itself, and coming back it does so at another point. 0.3.21 went by the finger and was .4 s late going, 1.3 s early coming.
@interface RGFollow : NSObject
+ (void)go;
@end
@implementation RGFollow
static CADisplayLink *sLink; static CFTimeInterval sMoved;
+ (void)go {
    sMoved = CACurrentMediaTime(); [self step:nil]; if (sLink) return;
    sLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(step:)];
    if (@available(iOS 15, *)) sLink.preferredFrameRateRange = CAFrameRateRangeMake(60, 120, 120);
    [sLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
+ (void)step:(CADisplayLink *)l {
    UIView *h = sHead; BOOL moved = NO;
    for (int i = 0; h && i < 2; i++) {
        UIView *b = objc_getAssociatedObject(h, i ? &kPlus : &kButton); if (!b) continue;
        CGFloat a = Seen(); @try { a = RGTileSeen(i == 0, a); } @catch (NSException *e) {}
        if (!i) RGPageSeen(a);
        if (fabs(b.alpha - a) < .002) continue;
        moved = YES; [UIView performWithoutAnimation:^{ b.alpha = a; }];
    }
    if (moved) sMoved = CACurrentMediaTime();
    else if (!h || CACurrentMediaTime() - sMoved > 1) { [sLink invalidate]; sLink = nil; }
}
@end
static void Opened(id state) {
    SEL p = NSSelectorFromString(@"clampedPresentationProgress");
    if (![state respondsToSelector:p]) return;
    sOpen = ((double (*)(id, SEL))objc_msgSend)(state, p);
    if (sOpen < .9) RGStopEdit();   // Control Center is going away
    if (sOpen < .02) RGPageReset();   // and begins with the first page again
    if (sHead) [RGFollow go];
}
static BOOL OnButton(UIGestureRecognizer *g) {   // or everything is being edited: a tap or a stroke doesn't close it then
    if (RGEditing()) return YES;
    if ([g isKindOfClass:UIGestureRecognizer.class] && (RGPageOn(g) || RGPageTakes(g, NO))) return YES;
    if (!sHead || ![g isKindOfClass:UIGestureRecognizer.class]) return NO;
    for (int i = 0; i < 2; i++) { UIView *b = objc_getAssociatedObject(sHead, i ? &kPlus : &kButton); if (b && !b.hidden && b.alpha > .1 && b.window && [b pointInside:[g locationInView:b] withEvent:nil]) return YES; }
    return NO;
}
NSString *RGPowerNote(void) {
    UIView *h = sHead, *b = h ? objc_getAssociatedObject(h, &kButton) : nil;
    return [NSString stringWithFormat:@"power button %@ in %@ alpha %.2f open %.2f, helper %@", b ? NSStringFromCGRect([b convertRect:b.bounds toView:nil]) : @"-", h ? NSStringFromCGRect([h convertRect:h.bounds toView:nil]) : @"-", b.alpha, sOpen, Helper().lastPathComponent ?: @"missing"];
}

%group Power
%hook CCUIHeaderPocketView
- (void)layoutSubviews { %orig; TRY(Along((UIView *)self)); }
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
    for (int i = 0; i < 2; i++) {
        RGPowerButton *b = objc_getAssociatedObject(self, i ? &kPlus : &kButton);
        if (b && b.superview == (UIView *)self && !b.hidden && b.alpha > .5 && [b pointInside:[b convertPoint:p fromView:(UIView *)self] withEvent:e]) return b;
    }
    return %orig;
}
%end
%hook CCUIModularControlCenterOverlayViewController
- (void)_updatePresentationForTransitionState:(id)s withCompletionHander:(id)h { %orig; TRY(Opened(s)); TRY(RGWatchHold((UIViewController *)self)); }
- (BOOL)_dismissalTapGestureRecognizerShouldBegin:(id)g { if (OnButton(g)) return NO; return %orig; }
- (BOOL)_dismissalPanGestureRecognizerShouldBegin:(id)g { if (OnButton(g)) return NO; return %orig; }
- (BOOL)_dismissalFlickGestureRecognizerShouldBegin:(id)g { if (OnButton(g)) return NO; return %orig; }
%end
%end

void RGStartPower(void) {
    if (!RG.controlCenter) return;
    if (!NSClassFromString(@"CCUIHeaderPocketView")) dlopen("/System/Library/PrivateFrameworks/ControlCenterUI.framework/ControlCenterUI", RTLD_LAZY);
    NSDictionary *need = @{ @"CCUIHeaderPocketView" : @[ @"layoutSubviews", @"hitTest:withEvent:" ], @"CCUIModularControlCenterOverlayViewController" : @[ @"_updatePresentationForTransitionState:withCompletionHander:", @"_dismissalTapGestureRecognizerShouldBegin:", @"_dismissalPanGestureRecognizerShouldBegin:", @"_dismissalFlickGestureRecognizerShouldBegin:" ] };
    for (NSString *n in need) for (NSString *s in need[n]) if (!class_getInstanceMethod(NSClassFromString(n), NSSelectorFromString(s))) return;
    %init(Power);
}
