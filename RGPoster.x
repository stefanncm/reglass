// The Customise page of the Lock Screen (iOS's own), as on iOS 27: the glass clock, a handle at the corner of its
// frame for the height, a pinch on it for the width, and in "Font & Color" a slider for the glass and Glass / Solid.
//
// iOS draws that page in the process of the wallpaper (a "poster" extension); PosterBoard shows it and puts places
// to tap for the widgets over it. Neither may write settings: what is chosen goes to SpringBoard (RGSendClock).
// Touches: only gestures on the window, and only for the clock and its corner. Nothing is laid over iOS's views.
#import "RGShared.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <notify.h>

static NSString *sError = @"-", *sSheetNote = @"-";
#define TRY(...) @try { __VA_ARGS__; } @catch (NSException *e) { sError = [NSString stringWithFormat:@"%@ %@", e.name, e.reason]; }

static id Of(id o, NSString *key) { @try { return [o valueForKey:key]; } @catch (NSException *e) { return nil; } }
static UIView *ViewIn(id o, NSString *key) { id v = Of(o, key); return [v isKindOfClass:UIView.class] ? v : nil; }
static BOOL Yes(id o, NSString *key) { id v = Of(o, key); return [v isKindOfClass:NSNumber.class] && [v boolValue]; }
static void Seen(int bit) { uint64_t s = RGGetState(kRGSeen); if (!(s >> bit & 1)) RGSetState(kRGSeen, s | 1ULL << bit); }

BOOL RGIsPoster(void) {
    static int is = -1;
    if (is < 0) {
        NSBundle *b = NSBundle.mainBundle;
        is = 0;
        if ([b.bundlePath hasSuffix:@".appex"]) {
            NSDictionary *a = b.infoDictionary[@"NSExtension"], *c = b.infoDictionary[@"EXAppExtensionAttributes"];
            NSString *p = [a isKindOfClass:NSDictionary.class] ? a[@"NSExtensionPointIdentifier"] : nil, *q = [c isKindOfClass:NSDictionary.class] ? c[@"EXExtensionPointIdentifier"] : nil;
            NSString *all = [NSString stringWithFormat:@"%@ %@ %@", p, q, b.bundleIdentifier].lowercaseString;
            is = [all containsString:@"posterkit"] || ([all containsString:@"poster"] && [b.bundleIdentifier hasPrefix:@"com.apple."]);
        }
    }
    return is;
}

// MARK: small parts

static UIImage *Knob(void) {
    static UIImage *t; if (t) return t;
    CGSize z = CGSizeMake(46, 32);
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat]; f.opaque = NO;
    t = [[[UIGraphicsImageRenderer alloc] initWithSize:z format:f] imageWithActions:^(UIGraphicsImageRendererContext *x) {
        CGContextSetShadowWithColor(x.CGContext, CGSizeMake(0, 1), 4, [UIColor colorWithWhite:0 alpha:.25].CGColor);
        [UIColor.whiteColor setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(4, 4, 38, 24) cornerRadius:12] fill];
    }];
    return t = [t imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}
static void SetKnob(UISlider *s) {
    for (NSNumber *n in @[ @(UIControlStateNormal), @(UIControlStateHighlighted) ])
        if ([s thumbImageForState:n.unsignedIntegerValue] != Knob()) [s setThumbImage:Knob() forState:n.unsignedIntegerValue];
}
static void OutOfSight(UIView *v) {
    if (v.layer.mask) return;
    CALayer *m = [CALayer layer]; m.name = @"RGHide"; v.layer.mask = m;
}

// MARK: Cancel and Done

static char kPill;
static void Pill(UIView *b) {
    if (![b isKindOfClass:UIButton.class] || b.bounds.size.width < 30 || b.bounds.size.height < 18) return;
    NSString *title = [b.class respondsToSelector:NSSelectorFromString(@"editingTitledButtonTitle")] ? ((id (*)(id, SEL))objc_msgSend)(b.class, NSSelectorFromString(@"editingTitledButtonTitle")) : nil;
    if (![title isKindOfClass:NSString.class] || !title.length) return;
    UIView *box = objc_getAssociatedObject(b, &kPill);
    if (!box) {
        box = [UIView new];
        box.userInteractionEnabled = NO; box.isAccessibilityElement = NO; box.accessibilityElementsHidden = YES;
        box.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        RGGlassView *g = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
        UILabel *l = [UILabel new];
        l.textColor = UIColor.whiteColor; l.textAlignment = NSTextAlignmentCenter; l.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        l.adjustsFontSizeToFitWidth = YES; l.minimumScaleFactor = .6; l.baselineAdjustment = UIBaselineAdjustmentAlignCenters;
        [box addSubview:g]; [box addSubview:l];
        objc_setAssociatedObject(b, &kPill, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // iOS's plate is smaller than the button, which also takes touches around it.
    CGRect r = CGRectZero;
    for (NSString *k in @[ @"backgroundColorView", @"materialView", @"backgroundView" ]) {
        UIView *v = ViewIn(b, k);
        if (v.superview && v.bounds.size.height > 18 && (CGRectIsEmpty(r) || v.bounds.size.height < r.size.height - .5)) r = [v.superview convertRect:v.frame toView:b];
    }
    if (CGRectIsEmpty(r)) r = b.bounds;
    [UIView performWithoutAnimation:^{
        for (UIView *k in b.subviews) if (k != box) OutOfSight(k);
        if (box.superview != b) [b addSubview:box]; else if (b.subviews.lastObject != box) [b bringSubviewToFront:box];
        if (!CGRectEqualToRect(box.frame, r)) { box.frame = r; box.subviews[0].frame = box.bounds; box.subviews[1].frame = CGRectInset(box.bounds, 8, 0); }
        ((UILabel *)box.subviews[1]).text = title;
    }];
}

// MARK: the page

@interface RGPosterPage : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIViewController *root;
- (void)place;
- (void)open;
- (void)close;
- (void)changed;
@end
static __weak UIViewController *sSheet;   // Font & Color, while it is open
static void Tints(UIViewController *c);
static RGPosterPage *sPage;

@implementation RGPosterPage {
    UIPanGestureRecognizer *_pan; UIPinchGestureRecognizer *_pinch; UITapGestureRecognizer *_tap;
    UIView *_grip; CAShapeLayer *_body, *_light;
    NSTimer *_beat; double _from; CGFloat _one, _lower; CGRect _frame; BOOL _open;
    __weak UIButton *_done; CADisplayLink *_link; CGFloat _told, _row; BOOL _host;
}

- (void)open {
    UIView *v = self.root.viewIfLoaded; UIWindow *w = v.window;
    if (!w) return;
    if (!_open) {
        _open = YES; _row = -1;
        Seen(3);
        RGPosterGuard(YES);
        RGLoadSettings();   // whatever was tried before and not kept is gone
        RGClockSlid(-2);
        RGShowPosterClock();
        [_beat invalidate];
        __weak RGPosterPage *me = self;
        _beat = [NSTimer timerWithTimeInterval:.1 repeats:YES block:^(NSTimer *t) { if (!me) { [t invalidate]; return; } TRY({ UIViewController *c = sSheet; if (c.viewIfLoaded.window) Tints(c); RGShowPosterClock(); [me place]; }); }];
        [NSRunLoop.mainRunLoop addTimer:_beat forMode:NSRunLoopCommonModes];
    }
    if (!_pan) {
        _pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pulled:)]; _pan.maximumNumberOfTouches = 1;
        _pinch = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(pinched:)];
        _tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped:)];
        for (UIGestureRecognizer *g in @[ _pan, _pinch, _tap ]) g.delegate = self;
        _grip = [UIView new]; _grip.userInteractionEnabled = NO; _grip.alpha = 0;
        _body = [CAShapeLayer layer]; _light = [CAShapeLayer layer];
        _body.fillColor = UIColor.whiteColor.CGColor; _light.fillColor = nil; _light.strokeColor = [UIColor colorWithWhite:0 alpha:.12].CGColor; _light.lineWidth = .5;
        _body.shadowColor = UIColor.blackColor.CGColor; _body.shadowOpacity = .3; _body.shadowRadius = 4; _body.shadowOffset = CGSizeZero;   // to be seen on a white wallpaper too
        [_grip.layer addSublayer:_body]; [_grip.layer addSublayer:_light];
    }
    for (UIGestureRecognizer *g in @[ _pan, _pinch, _tap ]) if (g.view != w) [w addGestureRecognizer:g];
    if (_grip.superview != v) [v addSubview:_grip];
    [self place];
    RGSendClock(NO, _lower);   // PosterBoard moves the place to tap for the widgets
}

- (void)close {
    if (!_open) return;
    _open = NO;
    [_beat invalidate]; _beat = nil;
    RGPosterGuard(NO);
}

// Another font: the frame, its corner and the widgets go along with the clock.
- (void)tick:(CADisplayLink *)l {
    TRY([self place]);
    if (!RGClockMorphs() || !_open) { [_link invalidate]; _link = nil; }
}

- (BOOL)covered { return Yes(self.root, @"titleReticleActive") || Yes(self.root, @"presentingModalViewController") || Yes(self.root, @"controlsHidden") || Yes(self.root, @"topButtonsHidden"); }

// Down with the lower edge of the clock. iOS's own places aren't touched, only what is drawn is moved.
- (void)lower:(UIView *)v by:(CGFloat)y {
    if (v && fabs(v.layer.sublayerTransform.m42 - y) > .05) v.layer.sublayerTransform = CATransform3DMakeTranslation(0, y, 0);
}

- (void)row:(CGFloat)y {
    if (fabs(_row - y) < .2) return; _row = y;
    RGSetState(kRGRow, 1ULL << 63 | (uint64_t)MIN(MAX(lround(y * 10), 0), 10000)); notify_post(kRGRow);
}
- (void)place {
    UIView *v = self.root.viewIfLoaded;
    CGRect ink; CGFloat one;
    if (!v.window || v.bounds.size.height <= v.bounds.size.width || !RGPosterClockBox(v, &ink, &one)) { _grip.alpha = 0; return; }
    _one = MAX(one, 30);
    _lower = MAX(ink.size.height - one, 0);
    UIView *box = ViewIn(self.root, @"titleReticleView");
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    CGRect r = CGRectMake(17, CGRectGetMinY(ink) - 10, v.bounds.size.width - 34, ink.size.height + 19);
    if (box.superview) {
        CGRect f = [box.superview convertRect:box.frame toView:v];
        if (f.size.width > 200 && fabs(CGRectGetMinY(f) - CGRectGetMinY(ink)) < 60) {   // iOS's own frame: only its lower edge follows the digits
            r = CGRectMake(f.origin.x, f.origin.y, f.size.width, CGRectGetMaxY(ink) + 9 - f.origin.y);
            if (fabs(r.size.height - f.size.height) > .4) [UIView performWithoutAnimation:^{ CGRect n = box.frame; n.size.height = r.size.height; box.frame = n; [box layoutIfNeeded]; }];
        }
    }
    _frame = r;
    for (NSString *k in @[ @"complicationRowReticleView", @"complicationRowEmptyStateView" ]) [self lower:ViewIn(self.root, k) by:_lower];
    UIViewController *host = Of(self.root, @"complicationHostViewController");
    // One layer has both the row under the clock and the line above it (up to 0.3.31 that line came down too, into the clock).
    // PosterBoard, whose layer it is, takes only the row down; where it can't, all of it goes as before.
    if (!_host) _host = RGGetState(kRGRowMoves) != 0;
    if ([host isKindOfClass:UIViewController.class]) [self lower:host.viewIfLoaded by:_host ? 0 : _lower];
    if (_host) [self row:_lower];
    // The handle lies on the frame's corner.
    id round = Of(box, @"outlineBorderCornerRadius");
    CGFloat q = [round isKindOfClass:NSNumber.class] && [round doubleValue] > 8 && [round doubleValue] < 40 ? [round doubleValue] : 18;
    _grip.frame = CGRectMake(CGRectGetMaxX(r) - q, CGRectGetMaxY(r) - q, q, q);
    CGPathRef arc = CGPathCreateMutable();
    CGPathAddArc((CGMutablePathRef)arc, NULL, 0, 0, q - 1.3, .02, M_PI_2 - .02, false);
    CGPathRef fat = CGPathCreateCopyByStrokingPath(arc, NULL, 14, kCGLineCapRound, kCGLineJoinRound, 10);
    _body.path = _light.path = fat;
    CGPathRelease(fat); CGPathRelease(arc);
    [CATransaction commit];
    CGFloat a = [self covered] || !RGClockResizes() ? 0 : 1;
    if (fabs(_grip.alpha - a) > .01) [UIView animateWithDuration:.2 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{ self->_grip.alpha = a; } completion:nil];
    for (NSString *k in @[ @"cancelButton", @"acceptButton" ]) Pill(ViewIn(self.root, k));
    UIButton *done = (UIButton *)ViewIn(self.root, @"acceptButton");
    if ([done isKindOfClass:UIControl.class] && done != _done) { _done = done; [done addTarget:self action:@selector(keep) forControlEvents:UIControlEventTouchUpInside]; }
    if (RGClockMorphs()) {
        if (!_link) {
            _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
            if (@available(iOS 15.0, *)) _link.preferredFrameRateRange = CAFrameRateRangeMake(60, 120, 120);
            [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        }
    } else if (fabs(_lower - _told) > 1 && _pan.state != UIGestureRecognizerStateChanged) { _told = _lower; RGSendClock(NO, _lower); }   // the widgets lie elsewhere now
}

- (void)changed {   // tried, kept only with Done
    RGShowPosterClock(); [self place];
    RGSendClock(_done == nil, _lower);
}
- (void)keep { TRY({ [self place]; RGSendClock(YES, _lower); }); }

- (CGRect)corner { return CGRectMake(CGRectGetMaxX(_frame) - 42, CGRectGetMaxY(_frame) - 42, 66, 66); }

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)t {
    UIView *v = self.root.viewIfLoaded;
    if (!_open || !v.window || !RG.enabled || !RG.lockClock) return NO;
    CGPoint p = [t locationInView:v];
    if (g == _pinch) return RGClockResizes() && CGRectContainsPoint(CGRectInset(_frame, -8, -8), p) && !Yes(self.root, @"presentingModalViewController");
    if ([self covered] || _grip.alpha < .5) return NO;
    if (g == _pan) return CGRectContainsPoint([self corner], p);
    // Where the clock is now but wasn't for iOS.
    UIView *own = ViewIn(self.root, @"titleGestureView");
    CGFloat end = own.superview ? CGRectGetMaxY([own.superview convertRect:own.frame toView:v]) : CGRectGetMaxY(_frame);
    return CGRectContainsPoint(_frame, p) && p.y > end && !CGRectContainsPoint([self corner], p);
}
// iOS's own gestures wait for the corner, and a pinch on the clock isn't one on the wallpaper. Swiping to the next filter isn't held up.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)o {
    if (o == _pan || o == _pinch || o == _tap) return NO;
    return g == _pan || (g == _pinch && ([o isKindOfClass:UIPinchGestureRecognizer.class] || [o isKindOfClass:UIRotationGestureRecognizer.class]));
}

- (void)pulled:(UIPanGestureRecognizer *)p {
    TRY({
        if (p.state == UIGestureRecognizerStateBegan) {
            if (!RGOwnDigits()) RG.clockWide = .7;   // from iOS's own digits: the width of iOS 27 to begin with
            _from = 1 + 2.93 * RG.clockTall;
        }
        if (p.state == UIGestureRecognizerStateBegan || p.state == UIGestureRecognizerStateChanged) {
            RG.clockTall = MIN(MAX((_from + [p translationInView:p.view].y / _one - 1) / 2.93, 0), 1);
            RGShowPosterClock(); [self place];
        } else [self changed];
    });
}
- (void)pinched:(UIPinchGestureRecognizer *)p {
    TRY({
        if (p.state == UIGestureRecognizerStateBegan) {
            if (!RGOwnDigits()) RG.clockWide = .7;
            _from = RG.clockWide;
            UIScrollView *s = Of(self.root, @"scrollView");
            if ([s isKindOfClass:UIScrollView.class] && s.panGestureRecognizer.enabled) { s.panGestureRecognizer.enabled = NO; s.panGestureRecognizer.enabled = YES; }   // two fingers don't turn the page
        }
        if (p.state == UIGestureRecognizerStateBegan || p.state == UIGestureRecognizerStateChanged) {
            RG.clockWide = MIN(MAX(_from + .9 * log2(MAX(p.scale, .1)), .03), 1);
            RGShowPosterClock(); [self place];
        } else [self changed];
    });
}
- (void)tapped:(UITapGestureRecognizer *)t {
    TRY({
        SEL s = NSSelectorFromString(@"titleViewTapped:");
        if ([self.root respondsToSelector:s]) ((void (*)(id, SEL, id))objc_msgSend)(self.root, s, t);
    });
}

// For the recorder: what this page is made of.
- (NSString *)report {
    NSMutableString *s = [NSMutableString stringWithFormat:@"Reglass %s Customise page in %@, iOS %@\nframe %@ lower %.1f one %.1f done %@ active %d modal %d hidden %d %d error %@\nseen %llx host", RG_VERSION, NSBundle.mainBundle.bundleIdentifier, UIDevice.currentDevice.systemVersion, NSStringFromCGRect(_frame), _lower, _one, _done.class, Yes(self.root, @"titleReticleActive"), Yes(self.root, @"presentingModalViewController"), Yes(self.root, @"controlsHidden"), Yes(self.root, @"topButtonsHidden"), sError, RGGetState(kRGSeen)];
    for (int i = 0; i < 4; i++) { uint64_t h = RGGetState([NSString stringWithFormat:@"%s.%d", kRGSeen, i].UTF8String); [s appendFormat:@" {%d %d %d %d}", (int)(h & 0xFFFF), (int)(h >> 16 & 0xFFFF), (int)(h >> 32 & 0xFFFF), (int)(h >> 48 & 0xFFFF)]; }
    [s appendFormat:@"\n%@\n", RGLockClockNote()];
    for (NSString *k in @[ @"titleReticleView", @"titleGestureView", @"complicationRowReticleView", @"complicationRowEmptyStateView", @"inlineComplicationReticleView", @"cancelButton", @"acceptButton", @"timeContainerView", @"complicationsContainerView", @"reticleVibrancyView" ]) {
        UIView *v = ViewIn(self.root, k); [s appendFormat:@"%@ %@ %@ in %@\n", k, v.class, v ? NSStringFromCGRect([v convertRect:v.bounds toView:nil]) : @"-", v.superview.class];
    }
    UIViewController *host = Of(self.root, @"complicationHostViewController");
    [s appendFormat:@"widgets %@ %@\n\n-- page\n%@\n-- sheet\n%@", host.class, [host isKindOfClass:UIViewController.class] ? NSStringFromCGRect([host.viewIfLoaded convertRect:host.viewIfLoaded.bounds toView:nil]) : @"-", RGDescribeView(self.root.view.window), sSheetNote];
    return s;
}
@end

// MARK: the sheet "Font & Color"

// The two rows at its end: how strong the glass is, and Glass or Solid.
@interface RGGlassRows : UIView
@property (nonatomic, copy) void (^resized)(void);
@property (nonatomic, strong) NSLayoutConstraint *high;
@end
static CGFloat RowsHeight(void) { return RG.clockSolid ? 62 : 110; }

@implementation RGGlassRows { UISlider *_slider; CAGradientLayer *_track; UIView *_plate; UIButton *_a, *_b; }
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        _track = [CAGradientLayer layer];
        _track.colors = @[ (id)[UIColor colorWithWhite:1 alpha:.2].CGColor, (id)UIColor.whiteColor.CGColor ];
        _track.startPoint = CGPointMake(0, .5); _track.endPoint = CGPointMake(1, .5); _track.cornerRadius = 3;
        [self.layer addSublayer:_track];
        _slider = [UISlider new];
        UIImage *none = [UIImage new];
        [_slider setMinimumTrackImage:none forState:UIControlStateNormal]; [_slider setMaximumTrackImage:none forState:UIControlStateNormal];
        SetKnob(_slider);
        _slider.value = RG.clockGlass; _slider.accessibilityLabel = @"Glass";
        [_slider addTarget:self action:@selector(slid) forControlEvents:UIControlEventValueChanged];
        [_slider addTarget:self action:@selector(slidEnd) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
        [self addSubview:_slider];
        _plate = [UIView new]; _plate.backgroundColor = [UIColor colorWithWhite:1 alpha:.13]; _plate.layer.cornerRadius = 21; _plate.userInteractionEnabled = NO;
        [self addSubview:_plate];
        _a = [self button:@"Glass" solid:NO]; _b = [self button:@"Solid" solid:YES];
        [self show];
    }
    return self;
}
- (UIButton *)button:(NSString *)t solid:(BOOL)s {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setTitle:t forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    b.tag = s;
    [b addTarget:self action:@selector(chosen:) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:b];
    return b;
}
- (void)show {
    for (UIButton *b in @[ _a, _b ]) {
        BOOL on = b.tag == RG.clockSolid;
        [b setTitleColor:[UIColor colorWithWhite:1 alpha:on ? 1 : .5] forState:UIControlStateNormal];
        if (on) b.accessibilityTraits |= UIAccessibilityTraitSelected; else b.accessibilityTraits &= ~UIAccessibilityTraitSelected;
    }
    _slider.alpha = RG.clockSolid ? 0 : 1; _track.hidden = RG.clockSolid;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height, m = 36;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    _track.frame = CGRectMake(m, 21, MAX(w - 2 * m, 0), 6);
    [CATransaction commit];
    _slider.frame = CGRectMake(m - 4, 0, MAX(w - 2 * m + 8, 0), 48);
    _a.frame = CGRectMake(w / 2 - 121, h - 54, 118, 42); _b.frame = CGRectMake(w / 2 + 3, h - 54, 118, 42);
    _plate.frame = RG.clockSolid ? _b.frame : _a.frame;
}
- (void)slid { RG.clockGlass = _slider.value; RGShowPosterClock(); }
- (void)slidEnd { [sPage changed]; }
- (void)chosen:(UIButton *)b {
    if (b.tag == RG.clockSolid) return;
    RG.clockSolid = b.tag;
    self.high.constant = RowsHeight();
    [UIView animateWithDuration:.25 animations:^{ [self show]; self->_plate.frame = b.frame; }];
    [sPage changed];
    if (self.resized) self.resized();
}
@end

// The slider for the thickness, drawn anew over iOS's own, which stays and takes the touches: a wedge and a white knob.
@interface RGWedge : UIView
- (void)show:(UISlider *)s;
@end
@implementation RGWedge { CAShapeLayer *_wedge; UIImageView *_knob; }
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        self.userInteractionEnabled = NO; self.isAccessibilityElement = NO;
        _wedge = [CAShapeLayer layer]; _wedge.fillColor = [UIColor colorWithWhite:1 alpha:.24].CGColor;
        [self.layer addSublayer:_wedge];
        _knob = [[UIImageView alloc] initWithImage:Knob()];
        [self addSubview:_knob];
    }
    return self;
}
- (void)show:(UISlider *)s {
    CGRect b = s.bounds;
    if (b.size.width < 60) return;
    for (UIView *k in s.subviews) if (k != self) OutOfSight(k);
    CGFloat y = CGRectGetMidY(b), w = b.size.width, x = CGRectGetMidX([s thumbRectForBounds:b trackRect:[s trackRectForBounds:b] value:s.value]);
    [UIView performWithoutAnimation:^{
        if (self.superview != s) [s addSubview:self]; else if (s.subviews.lastObject != self) [s bringSubviewToFront:self];
        if (!CGRectEqualToRect(self.frame, b)) self.frame = b;
        self->_knob.center = CGPointMake(MIN(MAX(x, 19), w - 19), y);
    }];
    if (!_wedge.path || fabs(_wedge.bounds.size.width - w) > .5) {
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        _wedge.frame = (CGRect){ CGPointZero, b.size };
        CGMutablePathRef p = CGPathCreateMutable(); const CGFloat a = 2, z = 6.5;
        CGPathAddArc(p, NULL, a, y, a, M_PI_2, 3 * M_PI_2, false);
        CGPathAddArc(p, NULL, w - z, y, z, -M_PI_2, M_PI_2, false);
        CGPathCloseSubpath(p);
        _wedge.path = p; CGPathRelease(p);
        [CATransaction commit];
    }
}
@end

static const CGFloat kDown = 10, kIn = 9;   // iOS 27 leaves more room around the title and its two buttons
static const CGFloat kLess = 32;            // iOS leaves so much more under its colours than iOS 27
static char kRows, kGlass, kNoted, kWedge, kColours;

@interface RGWeight : NSObject
@end
@implementation RGWeight
// iOS's own slider sets the weight of its font, and our digits follow it: our own setting stays out of it.
+ (void)slid:(UISlider *)s { if (RG.clockBold != .5f) RG.clockBold = .5; TRY([(RGWedge *)objc_getAssociatedObject(s, &kWedge) show:s]); TRY(RGShowPosterClock()); }
+ (void)end:(UISlider *)s { TRY([sPage changed]); }
+ (void)colour:(UIControl *)s { TRY({ if (sSheet) Tints(sSheet); RGShowPosterClock(); }); }
@end

static BOOL ForLock(UIViewController *c) {   // not for StandBy and calls
    NSString *r = Of(c, @"role");
    return ![r isKindOfClass:NSString.class] || !([r rangeOfString:@"Call" options:NSCaseInsensitiveSearch].length || [r rangeOfString:@"Ambient" options:NSCaseInsensitiveSearch].length);
}
static BOOL SheetOn(void) { return RG.enabled && RG.lockClock; }

static void Grow(UIViewController *c) {   // tells iOS how tall the sheet wants to be now
    TRY({
        SEL want = NSSelectorFromString(@"desiredDetent");
        id d = Of(c, @"delegate");
        if (!d || ![c respondsToSelector:want]) return;
        double h = ((double (*)(id, SEL))objc_msgSend)(c, want);
        for (NSString *n in @[ @"fontAndColorPickerViewController:didUpdateDesiredDetent:", @"fontAndContentStylePickerViewController:didUpdateDesiredDetent:" ])
            if ([n hasPrefix:[NSStringFromClass(c.class) containsString:@"FontAndColor"] ? @"fontAndColor" : @"fontAndContent"] && [d respondsToSelector:NSSelectorFromString(n)])
                ((void (*)(id, SEL, id, double))objc_msgSend)(d, NSSelectorFromString(n), c, h);
    });
}

static void AddRows(UIViewController *c) {
    if (!SheetOn() || !ForLock(c) || objc_getAssociatedObject(c, &kRows)) return;
    UIStackView *stack = (UIStackView *)ViewIn(c, @"rootStackView");
    if (![stack isKindOfClass:UIStackView.class] || !stack.arrangedSubviews.count) return;
    RGGlassRows *r = [[RGGlassRows alloc] initWithFrame:CGRectMake(0, 0, 390, RowsHeight())];
    objc_setAssociatedObject(c, &kRows, r, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    r.high = [r.heightAnchor constraintEqualToConstant:RowsHeight()]; r.high.active = YES;
    // The gap that was there before, only smaller: 0.2.72 took it away altogether, and our rows lay over iOS's slider.
    [stack setCustomSpacing:stack.spacing > kLess + 4 ? stack.spacing - kLess : 17 afterView:stack.arrangedSubviews.lastObject];
    [stack addArrangedSubview:r];
    NSLayoutConstraint *w = [r.widthAnchor constraintEqualToAnchor:stack.widthAnchor]; w.priority = 900; w.active = YES;
    __weak UIViewController *me = c;
    r.resized = ^{ if (me) Grow(me); };
    dispatch_async(dispatch_get_main_queue(), ^{ if (me) Grow(me); });
}

// The slider under iOS's colours; it isn't there for white and for the first one.
static UIControl *ColourSlider(UIView *v, int depth) {
    for (UIView *k in v.subviews) {
        if (k.hidden) continue;
        NSString *n = NSStringFromClass(k.class);
        if ([k isKindOfClass:UIControl.class] && ([n isEqualToString:@"PREditingColorSlider"] || [n isEqualToString:@"PREditingVariationSlider"])) return (UIControl *)k;
        UIControl *f = depth > 0 ? ColourSlider(k, depth - 1) : nil;
        if (f) return f;
    }
    return nil;
}
static void Slider(UIViewController *c) {
    UIControl *s = ColourSlider(c.view, 9);
    double t = -1;
    if (s && s.alpha > .1 && s.bounds.size.width > 60 && s.bounds.size.height > 4) {
        UIView *k = ViewIn(s, @"thumbView") ?: ViewIn(s, @"thumbContainerView");
        CGFloat w = s.bounds.size.width, d = k.bounds.size.width;
        if (k.superview && d > 10 && d < 70) t = ([k.superview convertPoint:k.center toView:s].x - d / 2) / MAX(w - d, 1);
        else { id v = Of(s, @"value"); if ([v isKindOfClass:NSNumber.class]) t = [v doubleValue]; }
        t = MIN(MAX(t, 0), 1);
        if (!objc_getAssociatedObject(s, &kColours)) {
            objc_setAssociatedObject(s, &kColours, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [s addTarget:RGWeight.class action:@selector(colour:) forControlEvents:UIControlEventValueChanged];
        }
    }
    RGClockSlid(t);
}

// What iOS marks as chosen in blue is white.
static void White(CALayer *l, int depth) {
    CGColorRef white = UIColor.whiteColor.CGColor;
    if (l.borderWidth > 0) l.borderColor = white;
    if ([l isKindOfClass:CAShapeLayer.class]) {
        CAShapeLayer *k = (CAShapeLayer *)l;
        if (k.strokeColor && CGColorGetAlpha(k.strokeColor) > 0 && k.lineWidth > 0) k.strokeColor = white;
        else if (k.fillColor && CGColorGetAlpha(k.fillColor) > 0) k.fillColor = white;
    }
    if (depth > 0) for (CALayer *k in l.sublayers) White(k, depth - 1);
}
static void Chosen(UIView *v, int depth) {
    static Class item, cell;
    if (!item) { item = NSClassFromString(@"PRSelectableEditingItemView") ?: NSClassFromString(@"PREditingColorItemView"); cell = NSClassFromString(@"PREditingPickerCellView") ?: NSClassFromString(@"PREditingFontPickerCellView"); }
    if (cell && [v isKindOfClass:cell]) { if (v.layer.borderWidth > 0) v.layer.borderColor = [UIColor colorWithWhite:1 alpha:.32].CGColor; return; }
    if (item && [v isKindOfClass:item]) { UIView *k = ViewIn(v, @"selectionView"); if (k) White(k.layer, 2); return; }
    if (depth > 0) for (UIView *k in v.subviews) Chosen(k, depth - 1);
}
static BOOL Marks(NSString *name) {   // as soon as something else is chosen
    Class c = NSClassFromString(name); SEL s = NSSelectorFromString(@"setSelected:");
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    if (!m || m == class_getInstanceMethod(class_getSuperclass(c), s) || method_getNumberOfArguments(m) != 3) return NO;
    void (*before)(id, SEL, BOOL) = (void *)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(id me, BOOL on) { before(me, s, on); if (sSheet && RG.enabled) TRY(Chosen(me, 0)); }));
    return YES;
}

// The title and its buttons a little lower, the buttons further in: the glass is narrower and rounder than iOS's sheet.
static void Header(UIViewController *c) {
    UINavigationBar *bar = c.navigationController.navigationBar;
    if (!bar || bar.bounds.size.width > 500) return;
    UINavigationItem *item = c.navigationItem;
    if (item.standardAppearance.titlePositionAdjustment.vertical != kDown) {
        UINavigationBarAppearance *a = [UINavigationBarAppearance new];
        [a configureWithTransparentBackground];
        a.titlePositionAdjustment = UIOffsetMake(0, kDown);
        item.standardAppearance = item.scrollEdgeAppearance = item.compactAppearance = a;
    }
    NSMutableArray<UIView *> *all = [NSMutableArray arrayWithArray:bar.subviews];
    for (NSUInteger i = 0; i < all.count && i < 60; i++) {
        UIView *v = all[i];
        if (![NSStringFromClass(v.class) isEqualToString:@"_UIButtonBarStackView"]) { [all addObjectsFromArray:v.subviews]; continue; }
        CGPoint p = [v.superview convertPoint:v.center toView:bar];
        CGAffineTransform t = CGAffineTransformMakeTranslation(p.x < bar.bounds.size.width / 2 ? kIn : -kIn, kDown);
        if (!CGAffineTransformEqualToTransform(v.transform, t)) [UIView performWithoutAnimation:^{ v.transform = t; }];
    }
    UIView *stack = ViewIn(c, @"rootStackView");
    if (stack && fabs(stack.transform.ty - kDown) > .1) stack.transform = CGAffineTransformMakeTranslation(0, kDown);
}

static void Tints(UIViewController *c) {
    sSheet = c;
    UIColor *white = UIColor.whiteColor;
    if (![c.view.tintColor isEqual:white]) c.view.tintColor = white;
    UINavigationBar *bar = c.navigationController.navigationBar;
    if (bar && ![bar.tintColor isEqual:white]) bar.tintColor = white;
    Chosen(c.view, 9);
    Slider(c);
    Header(c);
    UISlider *s = (UISlider *)ViewIn(Of(c, @"fontPickerController"), @"fontWeightSlider");
    if (![s isKindOfClass:UISlider.class]) return;
    RGWedge *w = objc_getAssociatedObject(s, &kWedge);
    if (!w) {
        w = [RGWedge new];
        objc_setAssociatedObject(s, &kWedge, w, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [s addTarget:RGWeight.class action:@selector(slid:) forControlEvents:UIControlEventValueChanged];
        [s addTarget:RGWeight.class action:@selector(end:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    }
    [w show:s];
}

// A sheet of glass with a gap around it. iOS's sheet stays where it is; its own background goes, and what scrolls
// sideways ends where the glass does. No mask on anything that has the glass in it: it would see nothing through that.
static void Float(UIViewController *c) {
    UIView *drop = c.view, *top = c.navigationController.view ?: c.view;
    while (drop && ![NSStringFromClass(drop.class) isEqualToString:@"UIDropShadowView"]) drop = drop.superview;
    if (!drop || !drop.window || drop.window.bounds.size.width > 500) return;   // a popover, or not there yet
    CGSize z = drop.bounds.size; UIWindow *win = drop.window;
    for (UIView *u = c.view; u && u != drop.superview; u = u.superview) {
        if (u.backgroundColor && CGColorGetAlpha(u.backgroundColor.CGColor) > 0) u.backgroundColor = UIColor.clearColor;
        for (UIView *k in u.subviews) if ((([k isKindOfClass:UIVisualEffectView.class] && ((UIVisualEffectView *)k).contentView.subviews.count == 0) || [NSStringFromClass(k.class) isEqualToString:@"MTMaterialView"]) && k.bounds.size.width > z.width * .9 && k.bounds.size.height > z.height * .8) k.alpha = 0;
    }
    if (@available(iOS 15.0, *)) { UISheetPresentationController *p = c.navigationController.sheetPresentationController ?: c.sheetPresentationController; if (p && p.preferredCornerRadius != 46) p.preferredCornerRadius = 46; }
    RGGlassView *g = objc_getAssociatedObject(c, &kGlass);
    if (!g) {
        g = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
        g.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        g.corner = 46;
        UIView *shade = [UIView new]; shade.tag = 27; shade.userInteractionEnabled = NO; shade.backgroundColor = [UIColor colorWithWhite:1 alpha:.045]; shade.layer.cornerRadius = 46; shade.layer.cornerCurve = kCACornerCurveCircular;
        [g insertSubview:shade atIndex:1];
        objc_setAssociatedObject(c, &kGlass, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGFloat end = MIN(top.bounds.size.height, [top convertPoint:CGPointMake(0, win.bounds.size.height) fromView:win].y);
    if (end < 150) return;
    // While iOS makes the sheet taller or lower, its lower edge stays at the bottom of the screen: the sheet is put at
    // its end at once and only animated there, so ask where it is on the screen right now.
    UIViewController *way = c.navigationController ?: c;
    if (!way.isBeingPresented && !way.isBeingDismissed) {
        CGFloat y = 0; BOOL moves = NO;
        for (CALayer *l = top.layer; l && l != win.layer; l = l.superlayer) {
            CALayer *u = l.superlayer, *p = l.animationKeys.count ? l.presentationLayer ?: l : l, *q = u.animationKeys.count ? u.presentationLayer ?: u : u;
            if (p != l) moves = YES;
            y += p.frame.origin.y - (u == win.layer ? 0 : q.bounds.origin.y);
        }
        if (moves) end = MIN(MAX(win.bounds.size.height - y, 150), win.bounds.size.height);
    }
    CGRect f = CGRectMake(8, 0, top.bounds.size.width - 16, end - 8);
    [UIView performWithoutAnimation:^{
        if (g.superview != top) [top insertSubview:g atIndex:0]; else if (top.subviews.firstObject != g) [top sendSubviewToBack:g];
        if (!CGRectEqualToRect(g.frame, f)) { g.frame = f; [g viewWithTag:27].frame = g.bounds; [g layoutIfNeeded]; }
    }];
    for (NSString *k in @[ @"fontPickerController", @"colorPickerController", @"contentStylePickerController" ]) {
        UIViewController *part = Of(c, k);
        UIView *v = [part isKindOfClass:UIViewController.class] ? part.viewIfLoaded : nil;
        if (!v || v.bounds.size.width < 200) continue;
        CALayer *m = v.layer.mask;
        if (m && ![m.name isEqualToString:@"RGSides"]) continue;
        if (!m) { m = [CALayer layer]; m.name = @"RGSides"; m.backgroundColor = UIColor.blackColor.CGColor; v.layer.mask = m; }
        CGRect r = [v convertRect:CGRectMake(9, 0, top.bounds.size.width - 18, 1) fromView:top];
        r.origin.y = -40; r.size.height = v.bounds.size.height + 80;
        if (!CGRectEqualToRect(m.frame, r)) { [CATransaction begin]; [CATransaction setDisableActions:YES]; m.frame = r; [CATransaction commit]; }
    }
}

// Keeps the glass right while the sheet moves by itself.
@interface RGSheetTick : NSObject
@end
static CADisplayLink *sSheetLink;
@implementation RGSheetTick
+ (void)tick:(CADisplayLink *)l {
    UIViewController *c = sSheet;
    if (!c.viewIfLoaded.window) { [l invalidate]; sSheetLink = nil; return; }
    TRY(Float(c));
}
@end

static void Sheet(UIViewController *c) {
    if (!SheetOn() || !ForLock(c)) return;
    Seen(4);
    TRY(AddRows(c)); TRY(Tints(c)); TRY(Float(c));
    if (!sSheetLink && c.view.window) {
        sSheetLink = [CADisplayLink displayLinkWithTarget:RGSheetTick.class selector:@selector(tick:)];
        [sSheetLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
    if (RG.diagnostics && !objc_getAssociatedObject(c, &kNoted)) {   // what it is made of, for "Copy details"
        objc_setAssociatedObject(c, &kNoted, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak UIViewController *me = c;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1.5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            TRY({
                UIViewController *c = me; if (!c.viewIfLoaded.window) return;
                UIStackView *k = (UIStackView *)ViewIn(c, @"rootStackView");
                UISlider *w = (UISlider *)ViewIn(Of(c, @"fontPickerController"), @"fontWeightSlider");
                sSheetNote = [NSString stringWithFormat:@"%@ role %@ stack %@ spacing %.1f alignment %ld distribution %ld, weight tracks %@ %@ presented %@ error %@\n%@", c.class, Of(c, @"role"), NSStringFromCGRect(k.frame), k.spacing, (long)k.alignment, (long)k.distribution,
                    [w isKindOfClass:UISlider.class] ? [w minimumTrackImageForState:UIControlStateNormal] : nil, [w isKindOfClass:UISlider.class] ? [w maximumTrackImageForState:UIControlStateNormal] : nil, c.navigationController.presentationController.class ?: c.presentationController.class, sError, RGDescribeView(c.view.window)];
            });
        });
    }
}

// MARK: start

static BOOL Detent(NSString *name) {   // the sheet grows by our rows
    Class c = NSClassFromString(name); SEL s = NSSelectorFromString(@"desiredDetent");
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    if (!m || m == class_getInstanceMethod(class_getSuperclass(c), s) || method_getNumberOfArguments(m) != 2 || method_getTypeEncoding(m)[0] != 'd') return NO;
    double (*before)(id, SEL) = (void *)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^double(id me) { return before(me, s) + (objc_getAssociatedObject(me, &kRows) ? RowsHeight() + kDown - kLess : 0); }));
    return YES;
}

void RGStartPoster(void) {
    Seen(0);
    NSString *root = @"PREditorRootViewController";
    if (!RG.enabled || !RG.appOn || !RG.lockClock || !NSClassFromString(root) || !NSClassFromString(@"CSProminentTimeView")) return;
    if (!RGGuardAllows()) { Seen(5); return; }
    Seen(2);
    RGStartPosterClock();
    RGClockMorphStarted = ^{ TRY([sPage place]); };
    void (^page)(id) = ^(UIViewController *c) {
        if (!c.viewIfLoaded.window) return;
        if (sPage.root != c) { [sPage close]; sPage = [RGPosterPage new]; sPage.root = c; }
        TRY([sPage open]);
    };
    RGAfter(root, @"viewDidLayoutSubviews", page);
    for (NSString *m in @[ @"updateReticleViewFrames", @"_updateButtonLayout" ]) RGAfter(root, m, ^(id c) { if (sPage.root == c) TRY([sPage place]); });
    RGAfter(root, @"invalidate", ^(id c) { if (sPage.root == c) TRY([sPage close]); });
    for (NSString *n in @[ @"PREditingPickerCellView", @"PRSelectableEditingItemView" ]) Marks(n);
    for (NSString *n in @[ @"PREditingFontAndColorPickerViewController", @"PREditingFontAndContentStylePickerViewController" ]) {
        Detent(n);
        RGAfter(n, @"viewDidLayoutSubviews", ^(id c) { TRY(Sheet(c)); });
    }
    NSNotificationCenter *n = NSNotificationCenter.defaultCenter;
    for (NSString *k in @[ UISceneDidEnterBackgroundNotification, UISceneDidDisconnectNotification ]) [n addObserverForName:k object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *x) {   // its own scene only: the same process also draws the wallpaper
        UIWindow *w = sPage.root.viewIfLoaded.window;
        if (!w || w.windowScene == x.object) TRY([sPage close]);
    }];
    static int token;
    notify_register_dispatch(kRGUpdated, &token, dispatch_get_main_queue(), ^(int t) { if (!sPage.root.viewIfLoaded.window) RGLoadSettings(); });
    RGStartAppRecorder(^{ return sPage.root ? [sPage report] : @"no Customise page"; });
}

// MARK: PosterBoard

// The places to tap for the widgets lie over the page, where iOS has the widgets: down with them, or they would
// take the touches for the clock.
static NSHashTable *sHosts;
static void RowDown(UIViewController *all) {
    UIViewController *row = Of(all, @"graphicComplicationContainerViewController"); UIView *v = [row isKindOfClass:UIViewController.class] ? row.viewIfLoaded : nil; if (!v) return;
    uint64_t s = RGGetState(kRGRow); CGFloat y = s >> 63 && RG.enabled && RG.lockClock ? (s & 0xFFFF) / 10.0 : 0;
    if (fabs(v.transform.ty - y) > .05) v.transform = CGAffineTransformMakeTranslation(0, y);
}
static NSArray *Rows(id host) { id a = Of(host, @"complicationContainerViewControllers"); return [a isKindOfClass:NSHashTable.class] ? [(NSHashTable *)a allObjects] : [a isKindOfClass:NSArray.class] ? a : @[]; }
static void RowsDown(void) {
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    for (id c in sHosts.allObjects) for (UIViewController *a in Rows(c)) RowDown(a);
    [CATransaction commit];
}
// iOS places the row anew in here, and must find it where it left it.
static BOOL RowHook(void) {
    Class c = NSClassFromString(@"PRComplicationContainerViewController"); SEL s = @selector(viewDidLayoutSubviews); Method m = class_getInstanceMethod(c, s);
    if (!m || m == class_getInstanceMethod(class_getSuperclass(c), s) || ![c instancesRespondToSelector:NSSelectorFromString(@"graphicComplicationContainerViewController")]
        || ![NSClassFromString(@"PREditingSceneViewController") instancesRespondToSelector:NSSelectorFromString(@"complicationContainerViewControllers")]) return NO;
    static void (*was)(id, SEL); was = (void (*)(id, SEL))method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(UIViewController *me) {
        BOOL ours = NO; TRY(for (id h in sHosts.allObjects) if ([Rows(h) containsObject:me]) ours = YES);
        if (ours) TRY({ UIViewController *row = Of(me, @"graphicComplicationContainerViewController"); if ([row isKindOfClass:UIViewController.class] && row.viewIfLoaded) row.viewIfLoaded.transform = CGAffineTransformIdentity; });
        was(me, s);
        if (ours) TRY(RowDown(me));
    }));
    return YES;
}
static void HostPlaces(void) {
    CGFloat lower = RGSentLower(RGGetState(kRGClock));
    for (id c in sHosts.allObjects) {
        int i = 0;
        for (NSString *k in @[ @"complicationsAddGestureView", @"inlineComplicationGestureView", @"sidebarComplicationAddGestureView" ]) {
            UIView *v = ViewIn(c, k);
            if (i == 0 && v && fabs(v.transform.ty - lower) > .1) v.transform = CGAffineTransformMakeTranslation(0, lower);
            CGRect r = v ? [v convertRect:v.bounds toView:nil] : CGRectZero;
            uint64_t s = (uint64_t)(uint16_t)r.origin.x | (uint64_t)(uint16_t)r.origin.y << 16 | (uint64_t)(uint16_t)r.size.width << 32 | (uint64_t)(uint16_t)r.size.height << 48;
            RGSetState([NSString stringWithFormat:@"%s.%d", kRGSeen, i++].UTF8String, s);
        }
    }
}

void RGStartPosterHost(void) {
    Seen(1);
    RGLoadSettings();
    RGStartAppRecorder(^{ return @"wallpapers"; });
    if (RG.enabled && RG.appOn && RG.lockClock) {
        if (RGGuardAllows()) RGStartHostClock(); else Seen(7);
        static int fresh;
        notify_register_dispatch(kRGUpdated, &fresh, dispatch_get_main_queue(), ^(int t) { RGLoadSettings(); TRY(RGShowPosterClock()); });
        for (NSString *k in @[ UISceneWillDeactivateNotification, UISceneDidEnterBackgroundNotification ]) [NSNotificationCenter.defaultCenter addObserverForName:k object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { RGPosterGuard(NO); }];
    }
    NSString *scene = @"PREditingSceneViewController";
    if (!NSClassFromString(scene)) return;
    sHosts = [NSHashTable weakObjectsHashTable];
    if (RGAfter(scene, @"viewDidLayoutSubviews", ^(id c) { [sHosts addObject:c]; HostPlaces(); RowsDown(); })) {
        Seen(6);
        if (RowHook()) {
            static int down;
            notify_register_dispatch(kRGRow, &down, dispatch_get_main_queue(), ^(int t) { TRY(RowsDown()); });
            RGSetState(kRGRowMoves, 1);
        }
    }
    static int token;
    notify_register_dispatch(kRGClock, &token, dispatch_get_main_queue(), ^(int t) { TRY(HostPlaces()); });
}
