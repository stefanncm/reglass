// A video in Photos. Measured on iOS 27.0.1 (SE): a bar of glass over the small pictures with play, a thin line for where it is, and the
// sound at the right end, if Photos starts videos by itself. With a finger on the line the bar grows, the times are written
// over it, and all else goes away. iOS 17 has play and sound in the row below and scrubs in the small pictures: its two
// buttons leave the row (RGPhoto.x) and are pressed from here, the time is asked from and told to its own player.
#import "RGShared.h"
#import <CoreMedia/CMTime.h>
#import <objc/message.h>
#import <objc/runtime.h>

#define TRY(...) @try { __VA_ARGS__; } @catch (NSException *e) { sWrong = [NSString stringWithFormat:@"%@ %@", e.name, e.reason]; }
static NSString *sWrong; static int sShown, sDrags, sSeeks;
static const CGFloat kEdge = 28, kLow = 48, kTall = 71, kOver = 20.5, kThin = 7, kThick = 15, kLineUp = 23.5;   // the line and the times are counted from the lower end
static char kSlider;

@interface PUBrowsingVideoPlayer : NSObject
- (CMTime)currentTime;
- (CMTime)duration;
- (void)performChanges:(void (^)(void))b;
- (void)setPlayingDisabled:(BOOL)y forReason:(id)r;
- (void)seekToTime:(CMTime)t toleranceBefore:(CMTime)a toleranceAfter:(CMTime)b completionHandler:(id)done;
@end
static id Of(id o, NSString *key) { @try { return [o valueForKey:key]; } @catch (NSException *e) { return nil; } }
static double Seconds(CMTime t) { return (t.flags & kCMTimeFlags_Valid) && !(t.flags & (kCMTimeFlags_PositiveInfinity | kCMTimeFlags_NegativeInfinity | kCMTimeFlags_Indefinite)) && t.timescale > 0 ? (double)t.value / t.timescale : -1; }
static CMTime At(double s) { CMTime t = { (int64_t)llround(s * 600), 600, kCMTimeFlags_Valid, 0 }; return t; }

@interface RGVideoSlider : UIView
@property (nonatomic, weak) UIViewController *page;
- (void)look;
- (void)leave;
@end
@interface RGVideoTick : NSObject   // so that the slider isn't kept by its clock
@property (nonatomic, weak) RGVideoSlider *slider;
@end
@implementation RGVideoTick
- (void)tick:(CADisplayLink *)l { RGVideoSlider *s = self.slider; if (!s) { [l invalidate]; return; } TRY([s look]); }
@end

@implementation RGVideoSlider {
    RGGlassView *_glass; UIButton *_play, *_sound; UIView *_line, *_done; UILabel *_from, *_left; CADisplayLink *_clock;
    BOOL _held, _seeking, _more; double _at, _long, _start; int _turn; CGFloat _x; PUBrowsingVideoPlayer *_stopped;
}
- (UIButton *)button:(SEL)does {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem]; b.tintColor = UIColor.whiteColor; [b addTarget:self action:does forControlEvents:UIControlEventTouchUpInside]; [self addSubview:b]; return b;
}
- (UILabel *)time:(NSTextAlignment)a {
    UILabel *l = [UILabel new]; l.font = [UIFont monospacedDigitSystemFontOfSize:13.5 weight:UIFontWeightSemibold]; l.textColor = UIColor.whiteColor; l.textAlignment = a; l.alpha = 0; [self addSubview:l]; return l;
}
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        _glass = [[RGGlassView alloc] initWithStyle:RGStyleGlass]; _glass.userInteractionEnabled = NO; [self addSubview:_glass];
        _line = [UIView new]; _line.backgroundColor = [UIColor colorWithWhite:1 alpha:.35]; _line.clipsToBounds = YES; _line.userInteractionEnabled = NO; [self addSubview:_line];
        _done = [UIView new]; _done.backgroundColor = [UIColor colorWithWhite:1 alpha:.95]; [_line addSubview:_done];
        _play = [self button:@selector(play)]; _sound = [self button:@selector(sound)]; _from = [self time:NSTextAlignmentLeft]; _left = [self time:NSTextAlignmentRight];
        RGVideoTick *t = [RGVideoTick new]; t.slider = self; _clock = [CADisplayLink displayLinkWithTarget:t selector:@selector(tick:)]; _clock.preferredFramesPerSecond = 30; _clock.paused = YES;
        [_clock addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        self.alpha = 0;
    }
    return self;
}
- (void)dealloc { [_clock invalidate]; }
- (void)didMoveToWindow { [super didMoveToWindow]; _clock.paused = !self.window; if (!self.window && _held) [self letGo]; }

- (PUBrowsingVideoPlayer *)player { return Of(Of(self.page, @"_currentAssetViewModel"), @"videoPlayer"); }
- (void)press:(UIBarButtonItem *)i { TRY(if (i.enabled && i.action) [UIApplication.sharedApplication sendAction:i.action to:i.target from:i forEvent:nil]); }
- (void)play { [self press:RGPhotoPlayItem(self.page)]; }
- (void)sound { [self press:RGPhotoSoundItem(self.page)]; }

static void Picture(UIButton *b, UIBarButtonItem *i, CGFloat size) {   // whatever iOS shows on its own button
    NSString *n = RGSymbolName(i.image); if (!n || [b.accessibilityIdentifier isEqualToString:n]) return;
    b.accessibilityIdentifier = n; b.accessibilityLabel = i.accessibilityLabel ?: i.title;
    [UIView performWithoutAnimation:^{ [b setImage:[UIImage systemImageNamed:n withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:size weight:UIImageSymbolWeightRegular]] forState:UIControlStateNormal]; [b layoutIfNeeded]; }];
}
static BOOL Starts(id asset) {   // Settings - Photos - Auto-Play Motion. Without it iOS 27 has no button for the sound; one that is off can always be put on.
    static __weak id was; static BOOL y; static CFTimeInterval at; CFTimeInterval now = CACurrentMediaTime(); if (asset == was && now - at < 1) return y;
    Class c = NSClassFromString(@"PUOneUpSettings"); SEL one = NSSelectorFromString(@"sharedInstance"), ask = NSSelectorFromString(@"allowAutoplayVideoForAsset:"); was = asset; at = now; y = YES;
    if (asset && [c respondsToSelector:one] && [c instancesRespondToSelector:ask]) y = ((BOOL (*)(id, SEL, id))objc_msgSend)(((id (*)(id, SEL))objc_msgSend)(c, one), ask, asset);
    return y;
}
static NSString *Clock(double s, BOOL fine) {
    s = MAX(s, 0); int h = (int)(s / 3600), m = (int)(s / 60) % 60, all = (int)s % 60;
    NSMutableString *t = h ? [NSMutableString stringWithFormat:@"%d:%02d:%02d", h, m, all] : [NSMutableString stringWithFormat:@"%02d:%02d", m, all];
    if (fine) [t appendFormat:@"%@%02d", [NSLocale.currentLocale objectForKey:NSLocaleDecimalSeparator] ?: @".", (int)((s - floor(s)) * 100)];
    return t;
}
- (void)look {   // thirty times a second while it is there
    UIBarButtonItem *play = RGPhotoPlayItem(self.page), *sound = RGPhotoSoundItem(self.page);
    if (!play) return;   // on its way out
    Picture(_play, play, 20); if (sound) Picture(_sound, sound, 18);
    if (_play.enabled != play.enabled) _play.enabled = play.enabled;
    BOOL quiet = !sound || (![RGSymbolName(sound.image) containsString:@"slash"] && !Starts(Of(Of(self.page, @"_currentAssetViewModel"), @"asset"))); if (_sound.hidden != quiet) { _sound.hidden = quiet; [self setNeedsLayout]; }
    PUBrowsingVideoPlayer *p = self.player; double all = p ? Seconds(p.duration) : -1; if (all <= 0) all = [Of(Of(self.page, @"_currentAssetViewModel"), @"asset") respondsToSelector:NSSelectorFromString(@"duration")] ? [Of(Of(Of(self.page, @"_currentAssetViewModel"), @"asset"), @"duration") doubleValue] : 0;
    _long = MAX(all, 0);
    if (!_held && !_seeking) { double t = p ? Seconds(p.currentTime) : 0; _at = MIN(MAX(t, 0), _long); }
    [self fill];
}
- (void)fill {
    CGRect b = _line.bounds; CGFloat w = _long > 0 ? b.size.width * _at / _long : 0; CGRect f = CGRectMake(0, 0, w, b.size.height);
    if (fabs(_done.frame.size.width - w) > .2 || _done.frame.size.height != b.size.height) _done.frame = f;
    if (_held) { _from.text = Clock(_at, YES); _left.text = Clock(_long - _at, NO); }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds; CGFloat w = b.size.width, y = b.size.height - (_held ? kLineUp : kLow / 2), h = _held ? kThick : kThin, from = _held ? 20.5 : 48.5, to = w - (_held ? 20.5 : _sound.hidden ? 24.5 : 48.5);
    _glass.frame = b; _line.frame = CGRectMake(from, y - h / 2, MAX(to - from, 0), h); _line.layer.cornerRadius = h / 2;
    CGFloat mid = b.size.height - kLow / 2; _play.frame = CGRectMake(24.5 - 24, mid - 24, 46, 48); _sound.frame = CGRectMake(w - 24.5 - 22, mid - 24, 46, 48);
    _from.frame = CGRectMake(from, b.size.height - 46.5 - 9, 120, 18); _left.frame = CGRectMake(to - 120, b.size.height - 46.5 - 9, 120, 18);
    [self fill];
}
- (void)place {   // in the lower bar, which it goes and comes with
    UIView *bar = self.superview; CGFloat h = _held ? kTall : kLow; CGFloat edge = bar.bounds.size.width > 500 ? RGSideMargin(bar) + 8 : kEdge; CGRect f = CGRectMake(edge, -kOver - h, bar.bounds.size.width - 2 * edge, h);
    if (!CGRectEqualToRect(self.frame, f)) self.frame = f;
}

// ---- the finger ----
- (void)others:(BOOL)y {   // all else on the screen
    for (UIView *v in self.superview.subviews) if (v != self) v.alpha = y;
    self.page.navigationController.navigationBar.alpha = y;
}
- (void)hold:(BOOL)y {
    _held = y; [self fill];
    [UIView animateWithDuration:.28 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
        [self place]; [self setNeedsLayout]; [self layoutIfNeeded];
        self->_play.alpha = self->_sound.alpha = !y; self->_from.alpha = self->_left.alpha = y; [self others:!y];
    } completion:nil];
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)e {
    PUBrowsingVideoPlayer *p = self.player; if (_held || !p || _long <= 0) return;
    _x = [touches.anyObject locationInView:self.superview].x; _start = _at; sDrags++;
    TRY([p performChanges:^{ [p setPlayingDisabled:YES forReason:@"RGVideoSlider"]; }]); _stopped = p;
    [self hold:YES];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)e {
    if (!_held) return;
    CGFloat x = [touches.anyObject locationInView:self.superview].x, w = MAX(_line.bounds.size.width, 1);
    double t = MIN(MAX(_start + (x - _x) / w * _long, 0), _long);
    if (t <= 0 || t >= _long) { _x = x; _start = t; }   // turning round at an end answers at once
    if (fabs(t - _at) < .004) return;
    _at = t; [self fill]; [self seek];
}
- (void)seek {   // one after the other, always to where the finger is by then
    if (_seeking) { _more = YES; return; }
    PUBrowsingVideoPlayer *p = _stopped ?: self.player; if (!p) return;
    _seeking = YES; _more = NO; sSeeks++; __weak RGVideoSlider *me = self; double to = _at; int turn = ++_turn;
    void (^done)(void) = ^{ dispatch_async(dispatch_get_main_queue(), ^{ [me sought:turn]; }); };
    @try { [p seekToTime:At(to) toleranceBefore:At(_held ? .05 : 0) toleranceAfter:At(_held ? .05 : 0) completionHandler:done]; } @catch (NSException *x) { _seeking = NO; sWrong = x.reason; return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [me sought:turn]; });   // should iOS never answer
}
- (void)sought:(int)turn { if (!_seeking || turn != _turn) return; _seeking = NO; if (_more) [self seek]; }
- (void)letGo {
    if (!_held) return;
    [self seek]; [self hold:NO];
    PUBrowsingVideoPlayer *p = _stopped; _stopped = nil; TRY([p performChanges:^{ [p setPlayingDisabled:NO forReason:@"RGVideoSlider"]; }]);
}
- (void)touchesEnded:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self letGo]; }
- (void)touchesCancelled:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self letGo]; }

- (void)leave { [self letGo]; }
@end

BOOL RGSliderFits(UIViewController *c) {   // on a phone, upright or turned; else iOS's own row
    CGSize z = (c.viewIfLoaded.window ?: c.navigationController.viewIfLoaded.window).bounds.size;
    return RG.enabled && RG.appOn && RG.toolbars && MIN(z.width, z.height) > 300 && MIN(z.width, z.height) < 500 && [c.navigationController.toolbar isKindOfClass:NSClassFromString(@"PUExtendedToolbar")];
}
void RGSliderUpdate(UIViewController *c) {
    UIView *bar = c.navigationController.toolbar; if (![bar isKindOfClass:NSClassFromString(@"PUExtendedToolbar")]) return;
    RGVideoSlider *s = objc_getAssociatedObject(bar, &kSlider); BOOL want = c.navigationController.topViewController == c && RGSliderFits(c) && RGPhotoPlayItem(c);
    if (!want && (!s || (s.alpha < .01 && !s.superview))) return;
    if (want && !s) { s = [[RGVideoSlider alloc] initWithFrame:CGRectZero]; objc_setAssociatedObject(bar, &kSlider, s, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    if (want) {
        s.page = c;
        if (s.superview != bar) { [bar addSubview:s]; sShown++; }
        [UIView performWithoutAnimation:^{ [s place]; TRY([s look]); [s layoutIfNeeded]; }];
        if (s.alpha < 1) [UIView animateWithDuration:.25 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{ s.alpha = 1; } completion:nil];
    } else {
        [s leave];
        [UIView animateWithDuration:.2 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{ s.alpha = 0; } completion:^(BOOL f) { if (s.alpha < .01) [s removeFromSuperview]; }];
    }
}
static RGVideoSlider *On(UIView *bar) { RGVideoSlider *s = objc_getAssociatedObject(bar, &kSlider); return s.superview == bar && s.alpha > .01 ? s : nil; }

%group Slider
%hook PUExtendedToolbar
- (void)layoutSubviews { %orig; TRY([On((UIView *)self) place]); }
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {   // it stands above the bar
    UIView *me = (UIView *)self; RGVideoSlider *s = On(me);
    if (s && !me.hidden && me.alpha > .02) { CGPoint q = [s convertPoint:p fromView:me]; if (CGRectContainsPoint(CGRectInset(s.bounds, -4, -5), q)) return [s hitTest:CGPointMake(MIN(MAX(q.x, 0), s.bounds.size.width - 1), MIN(MAX(q.y, 0), s.bounds.size.height - 1)) withEvent:e] ?: s; }
    return %orig;
}
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)e {
    RGVideoSlider *s = On((UIView *)self); return (s && CGRectContainsPoint(CGRectInset(s.frame, -4, -5), p)) || %orig;
}
%end
%hook PUOneUpViewController
- (void)viewDidLayoutSubviews { %orig; TRY(RGPhotoAgain((UIViewController *)self)); TRY(RGSliderUpdate((UIViewController *)self)); }
- (void)viewDidAppear:(BOOL)y { %orig; TRY(RGPhotoAgain((UIViewController *)self)); TRY(RGSliderUpdate((UIViewController *)self)); }
- (void)viewWillDisappear:(BOOL)y {
    %orig; TRY({ UIView *bar = ((UIViewController *)self).navigationController.toolbar; RGVideoSlider *s = On(bar); if (s.page == (UIViewController *)self) { [s leave]; [UIView animateWithDuration:.2 animations:^{ s.alpha = 0; } completion:^(BOOL f) { if (s.alpha < .01) [s removeFromSuperview]; }]; } });
}
%end
%end
// The small pictures: a video no longer unrolls among them, and its time isn't written there.
%group Strip
%hook PUScrubberView
- (double)_lengthForDuration:(double)d { double l = %orig; UIView *bar = ((UIView *)self).superview.superview; return On(bar) ? MIN(l, bar.bounds.size.width > 500 ? 30 : 33) : l; }
- (BOOL)layout:(id)l shouldShowTimeIndicatorForExpandedItemAtIndexPath:(id)p { return On(((UIView *)self).superview.superview) ? NO : %orig; }
- (float)layout:(id)l aspectRatioForItemAtIndexPath:(id)p { float a = %orig; return On(((UIView *)self).superview.superview) ? MIN(a, .786f) : a; }   // as wide while it stands still
%end
%end

// "HDR", "LIVE" and so on at the top of a photo: a pill of glass behind them. (iOS 17 draws them bare, or on a small grey box.)
@interface PXUIAssetBadgeView : UIView
- (id)delegate;
@end
static int sPills;
static void Pill(PXUIAssetBadgeView *v) {
    static char key[2]; UIViewController *tile = [(id)v respondsToSelector:@selector(delegate)] ? [v delegate] : nil; BOOL ours = RG.enabled && RG.appOn && RG.toolbars && [tile isKindOfClass:NSClassFromString(@"PUBadgeTileViewController")];
    for (int n = 0; n < 2; n++) {
        RGGlassView *g = objc_getAssociatedObject(v, &key[n]); id group = ours ? Of(v, n ? @"_topLeftSecondaryGroup" : @"_topLeftPrimaryGroup") : nil; CGRect u = CGRectNull;
        for (NSString *k in @[ @"imageView", @"label", @"chevronImageView" ]) {
            UIView *p = Of(group, k); if (![p isKindOfClass:UIView.class] || p.hidden || p.alpha < .01 || p.bounds.size.width < 2 || ![p isDescendantOfView:v]) continue;
            if ([p isKindOfClass:UILabel.class]) { if (!((UILabel *)p).text.length) continue; if (![((UILabel *)p).textColor isEqual:UIColor.labelColor]) ((UILabel *)p).textColor = UIColor.labelColor; }
            else if (![p.tintColor isEqual:UIColor.labelColor]) p.tintColor = UIColor.labelColor;
            if (p.alpha < 1) p.alpha = 1;
            if (p.layer.compositingFilter) p.layer.compositingFilter = nil;
            u = CGRectUnion(u, [p convertRect:p.bounds toView:v]);
        }
        if (CGRectIsNull(u)) { g.hidden = YES; continue; }
        UIView *back = Of(group, @"backgroundView"); if ([back isKindOfClass:UIView.class] && !back.hidden) back.hidden = YES;
        if (!g) { g = [[RGGlassView alloc] initWithStyle:RGStyleGlass]; g.userInteractionEnabled = NO; objc_setAssociatedObject(v, &key[n], g, OBJC_ASSOCIATION_RETAIN_NONATOMIC); sPills++; }
        if (g.superview != v || v.subviews.firstObject != g) [v insertSubview:g atIndex:0];
        CGRect f = CGRectMake(u.origin.x - 11, CGRectGetMidY(u) - 14, u.size.width + 22, 28); g.hidden = NO; if (!CGRectEqualToRect(g.frame, f)) { g.frame = f; [g layoutIfNeeded]; }
    }
}
%group Badges
%hook PXUIAssetBadgeView
- (void)layoutSubviews { %orig; TRY([UIView performWithoutAnimation:^{ Pill(self); }]); }
- (void)_updateIfNeeded { %orig; TRY([UIView performWithoutAnimation:^{ Pill(self); }]); }   // iOS gives it its grey again
%end
%end
// The title has its two lines with the phone turned too: iOS leaves the time out there when it knows the place.
%group Title
%hook PUPhotoBrowserTitleViewController
- (void)setUsingCompactTitleView:(BOOL)y { CGSize z = UIScreen.mainScreen.bounds.size; %orig(y && !(RG.enabled && RG.appOn && RG.toolbars && RG.navBars && MIN(z.width, z.height) < 500)); }
%end
%end

NSString *RGPhotoSliderNote(void) { return [NSString stringWithFormat:@"video slider: shown %d drags %d seeks %d pills %d wrong %@", sShown, sDrags, sSeeks, sPills, sWrong ?: @"-"]; }
void RGStartPhotoSlider(void) {
    Class b = NSClassFromString(@"PUExtendedToolbar"), p = NSClassFromString(@"PUBrowsingVideoPlayer"), s = NSClassFromString(@"PUScrubberView");
    if (!b || ![p instancesRespondToSelector:@selector(seekToTime:toleranceBefore:toleranceAfter:completionHandler:)] || ![p instancesRespondToSelector:@selector(setPlayingDisabled:forReason:)] || ![p instancesRespondToSelector:@selector(performChanges:)] || ![p instancesRespondToSelector:@selector(duration)]) return;
    RGPhotoSliderOn = YES; %init(Slider);
    if ([NSClassFromString(@"PXUIAssetBadgeView") instancesRespondToSelector:@selector(delegate)] && NSClassFromString(@"PUBadgeTileViewController")) %init(Badges);
    if ([NSClassFromString(@"PUPhotoBrowserTitleViewController") instancesRespondToSelector:@selector(setUsingCompactTitleView:)]) %init(Title);
    if ([s instancesRespondToSelector:@selector(_lengthForDuration:)] && [s instancesRespondToSelector:@selector(layout:shouldShowTimeIndicatorForExpandedItemAtIndexPath:)] && [s instancesRespondToSelector:@selector(layout:aspectRatioForItemAtIndexPath:)]) %init(Strip);
}
