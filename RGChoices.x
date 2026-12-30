// Reglass, Phase 2: bars with choices.
//
// iOS 27 has two kinds. Inside a page (Weather's conditions) it is iOS 17's own bar, only as round as
// it can be. Floating over the page (Years, Months, All in Photos) it is glass, with a dark pill.
// iOS draws both with numbers it asks its own classes for: only those are answered differently, so
// touches, dragging, VoiceOver and telling the app stay iOS's.
#import "RGShared.h"
#import <objc/runtime.h>
#import <objc/message.h>

static BOOL On(void) { return RG.enabled && RG.appOn && RG.controls; }
static void Safe(void (^work)(void)) { RGGuardWorking(); @try { work(); } @catch (NSException *e) { NSLog(@"[Reglass] %@", e); } }

@interface UISegmentedControl (RGNumbers)
+ (double)_defaultHeightForTraitCollection:(UITraitCollection *)t size:(int)size;
- (void)_setSelectedSegmentVibrancyEffect:(UIVisualEffect *)e;
@end

// ------------------------------------------------------------ inside a page ---

static const CGFloat kPageH = 44;   // as high as iOS 27's search field; an app that sets the height itself keeps it
static CGFloat gRoom, gSeen[4];     // the height of the bar iOS is drawing for right now; what it said, for the diagnostics

// iOS's own kind (also SwiftUI's), not those Apple's apps made for themselves.
static BOOL Usual(Class c) {
    NSString *k = NSStringFromClass(c);
    for (NSString *p in @[ @"_", @"PX", @"PU", @"AVT", @"CN", @"SK", @"SU", @"CAF" ]) if ([k hasPrefix:p] && ![k containsString:@"SystemSegmentedControl"]) return NO;
    return YES;
}

static double Round(Class c, UITraitCollection *t, int size, double old) {
    double h = [c respondsToSelector:@selector(_defaultHeightForTraitCollection:size:)] ? [c _defaultHeightForTraitCollection:t size:size] : 0;
    if (h < 18 || h > 70) return old;
    if (h > 30 && h < kPageH && Usual(c)) h = kPageH;
    if (gRoom > 16 && gRoom < h) h = gRoom;
    return h / 2;
}

static CGSize Taller(UISegmentedControl *s, CGSize z) {
    if (On() && z.height > 30 && z.height < kPageH && Usual(object_getClass(s))) z.height = kPageH;
    return z;
}

// No lines between the choices. iOS fades each line, a picture one point wide inside the picture of a choice: what
// holds it is hidden, which iOS never touches. Lines an app made itself stay.
static void NoLines(UISegmentedControl *s) {
    BOOL on = On() && ![s dividerImageForLeftSegmentState:UIControlStateNormal rightSegmentState:UIControlStateNormal barMetrics:UIBarMetricsDefault];
    for (UIView *k in s.subviews) {
        if (![k isMemberOfClass:UIImageView.class]) continue;
        for (UIView *l in k.subviews) if ([l isMemberOfClass:UIImageView.class] && l.bounds.size.width > 0 && l.bounds.size.width < 1.6 && l.hidden != on) l.hidden = on;
    }
}

// The grey of the bar. iOS puts it together from a picture for each choice and one for each line. In Settings some of
// those stayed away and the lines left gaps (0.3.39). iOS 27 has one even bar: iOS's pieces are empty, one view behind
// them is the grey. Decided once per app, as iOS keeps its pictures.
@interface RGBarGrey : UIView
@end
@implementation RGBarGrey
@end

static BOOL gCanGrey;   // iOS asks for its pieces the way we know
static BOOL Greys(void) { static int g = -1; if (g < 0 && gCanGrey) g = On(); return g == 1; }
static BOOL Floating(UIView *s);

static UIImage *Empty(UIImage *i) {
    if (![i isKindOfClass:UIImage.class] || i.size.width <= 0 || i.size.height <= 0) return i;
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat];
    f.scale = i.scale; f.opaque = NO;
    UIImage *e = [[[UIGraphicsImageRenderer alloc] initWithSize:i.size format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {}];
    return [[e resizableImageWithCapInsets:i.capInsets resizingMode:i.resizingMode] imageWithAlignmentRectInsets:i.alignmentRectInsets];
}

static void Grey(UISegmentedControl *s) {
    RGBarGrey *g = nil;
    for (UIView *k in s.subviews) if ([k isKindOfClass:RGBarGrey.class]) { g = (RGBarGrey *)k; break; }
    SEL clear = NSSelectorFromString(@"transparentBackground");
    BOOL want = Greys() && Usual(object_getClass(s)) && !Floating(s) && s.numberOfSegments > 0
        && ![s backgroundImageForState:UIControlStateNormal barMetrics:UIBarMetricsDefault]
        && !([s respondsToSelector:clear] && ((BOOL (*)(id, SEL))objc_msgSend)(s, clear));
    if (!want) { [g removeFromSuperview]; return; }
    if (!g) {
        g = [RGBarGrey new];
        g.userInteractionEnabled = NO;
        g.backgroundColor = UIColor.tertiarySystemFillColor;
        g.layer.cornerCurve = kCACornerCurveContinuous;
    }
    if (g.superview != s || s.subviews.firstObject != g) [s insertSubview:g atIndex:0];
    CGRect b = s.bounds;
    if (!CGRectEqualToRect(g.frame, b)) g.frame = b;
    CGFloat r = MIN(b.size.width, b.size.height) / 2;
    if (fabs(g.layer.cornerRadius - r) > .1) g.layer.cornerRadius = r;
}

// Every choice the finger reaches is felt, also one that is tapped. A tapped one comes up as iOS 17 and 27.0.1 have it.
static id Held(id o, const char *name, Class c) {
    Ivar i = o ? class_getInstanceVariable(object_getClass(o), name) : NULL;
    id v = i ? object_getIvar(o, i) : nil;
    return [v isKindOfClass:c] ? v : nil;
}
static UIImpactFeedbackGenerator *Tick(void) {
    static UIImpactFeedbackGenerator *t; static int as;   // kept: let go of at once, a tick could be lost
    if (!RG.tabTap) return nil;
    if (!t || as != RG.tabTap) {
        as = RG.tabTap;
        t = [[UIImpactFeedbackGenerator alloc] initWithStyle:as == 1 ? UIImpactFeedbackStyleLight : as == 2 ? UIImpactFeedbackStyleMedium : UIImpactFeedbackStyleHeavy];
    }
    [t prepare];
    return t;
}

static UIImpactFeedbackGenerator *gTick;   // for the finger that is on a bar now
static NSInteger gAt; static BOOL gFelt;
static NSInteger Under(UISegmentedControl *s, NSSet<UITouch *> *t) {
    CGPoint p = [t.anyObject locationInView:s]; NSInteger i = 0;
    if (p.y < -40 || p.y > s.bounds.size.height + 40) return -1;
    for (UIView *v in Held(s, "_segments", NSArray.class)) {
        if (![v isKindOfClass:UIView.class]) return -1;
        CGRect f = [v convertRect:v.bounds toView:s];
        if (p.x >= CGRectGetMinX(f) && p.x < CGRectGetMaxX(f)) return [s isEnabledForSegmentAtIndex:i] ? i : -1;
        i++;
    }
    return -1;
}

// Held or slid, the pill goes along with the finger, as the one of the tab bar does. That is ours: iOS 27.0.1 only lets it
// come up at the new place. A copy of iOS's own pill is moved and the real one hidden; the choice is made when the finger lets go.
@interface RGPillSlide : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UISegmentedControl *bar;
@end
@implementation RGPillSlide { UILongPressGestureRecognizer *_hold; UIPanGestureRecognizer *_pan; CADisplayLink *_link; UIImageView *_pill; NSArray<UIView *> *_parts; NSHashTable<UIView *> *_hid; void (^_finish)(void); UIEdgeInsets _in; CGFloat _x, _to; NSInteger _at; CFTimeInterval _last; UIImpactFeedbackGenerator *_tick; }
- (instancetype)initWithBar:(UISegmentedControl *)b {
    if ((self = [super init])) {
        _bar = b; _hid = [NSHashTable weakObjectsHashTable];
        // As on the tab bar: held, or at once when moved sideways. A quick tap stays iOS's, and the page still scrolls.
        _hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(panned:)];
        _hold.minimumPressDuration = .17; _hold.allowableMovement = 10000; _hold.delegate = self;
        _pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(panned:)];
        _pan.maximumNumberOfTouches = 1; _pan.delegate = self;
        [b addGestureRecognizer:_hold]; [b addGestureRecognizer:_pan];
    }
    return self;
}
- (NSArray<UIView *> *)segments {
    NSArray *a = Held(self.bar, "_segments", NSArray.class);
    if (a.count != self.bar.numberOfSegments) return nil;
    for (id v in a) if (![v isKindOfClass:UIView.class] || [v bounds].size.width < 8) return nil;
    return a;
}
- (NSArray<UIImageView *> *)pills {
    NSMutableArray *all = [NSMutableArray new];
    UIImageView *p = Held(self.bar, "_selectionImageView", UIImageView.class); if (p) [all addObject:p];
    for (UIView *s in Held(self.bar, "_segments", NSArray.class)) { p = Held(s, "_selectionImageView", UIImageView.class); if (p && ![all containsObject:p]) [all addObject:p]; }
    return all;
}
- (UIImageView *)real { for (UIImageView *p in [self pills]) if (p.image && p.superview && !p.hidden && p.bounds.size.width > 8 && [p isDescendantOfView:self.bar]) return p; return nil; }
- (CGRect)place:(NSInteger)i { UIView *s = _parts[i]; return UIEdgeInsetsInsetRect([s convertRect:s.bounds toView:self.bar], _in); }
- (NSInteger)nearest:(CGFloat)x {
    NSInteger best = self.bar.selectedSegmentIndex; CGFloat far = CGFLOAT_MAX;
    for (NSInteger i = 0; i < (NSInteger)_parts.count; i++) {
        CGFloat d = fabs(CGRectGetMidX([self place:i]) - x);
        if (d < far && [self.bar isEnabledForSegmentAtIndex:i]) { far = d; best = i; }
    }
    return best;
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    UISegmentedControl *b = self.bar; NSInteger i = b.selectedSegmentIndex, n = b.numberOfSegments;
    if (g == _pan) { CGPoint v = [_pan velocityInView:b]; if (fabs(v.x) <= fabs(v.y)) return NO; }
    void (^last)(void) = _finish; if (_pill && !_link && last) last();   // the last one is still settling
    return On() && !_link && !_pill && b.window && b.enabled && !b.momentary && n > 1 && i >= 0 && i < n && [self segments] && [self real];
}
- (void)panned:(UIGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateBegan) Safe(^{ [self begin:[g locationInView:self.bar].x]; });
    else if (!_link) return;
    else if (g.state == UIGestureRecognizerStateChanged) Safe(^{
        [self to:[g locationInView:self.bar].x];
    });
    else { BOOL pick = g.state == UIGestureRecognizerStateEnded; Safe(^{ if (pick) [self to:[g locationInView:self.bar].x]; [self end:pick]; }); }
}
- (void)hide { for (UIImageView *p in [self pills]) if (!p.hidden) { p.hidden = YES; [_hid addObject:p]; } }
- (void)to:(CGFloat)x {
    _to = x; NSInteger k = [self nearest:x];
    if (k != _at) { _at = k; [_tick impactOccurred]; [_tick prepare]; }
}
- (void)begin:(CGFloat)x {
    UISegmentedControl *b = self.bar; UIImageView *real = [self real]; NSArray *parts = [self segments];
    NSInteger i = b.selectedSegmentIndex;
    if (!real || !parts || i < 0 || i >= (NSInteger)parts.count) return;
    _parts = parts;
    CGSize z = real.bounds.size; CGPoint c = [real.superview convertPoint:real.center toView:b];   // not its frame: iOS makes it smaller under the finger
    CGRect f = CGRectMake(c.x - z.width / 2, c.y - z.height / 2, z.width, z.height), s = [parts[i] convertRect:[parts[i] bounds] toView:b];
    _in = UIEdgeInsetsMake(f.origin.y - s.origin.y, f.origin.x - s.origin.x, CGRectGetMaxY(s) - CGRectGetMaxY(f), CGRectGetMaxX(s) - CGRectGetMaxX(f));
    _pill = [[UIImageView alloc] initWithImage:real.image]; _pill.tintColor = real.tintColor; _pill.contentMode = real.contentMode; _pill.userInteractionEnabled = NO; _pill.frame = f;
    if (real.superview == b) [b insertSubview:_pill aboveSubview:real]; else [b insertSubview:_pill atIndex:MIN((NSUInteger)1, b.subviews.count)];
    [self hide];
    _x = c.x; _tick = gTick ?: Tick(); _last = 0;   // the one that is awake since the touch, if iOS hasn't taken the touch back yet
    _at = gFelt ? gAt : i; [self to:x];   // what was felt already isn't felt twice
    _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(step:)]; _link.preferredFrameRateRange = CAFrameRateRangeMake(60, 120, 120);
    [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
- (void)step:(CADisplayLink *)k {
    if (!self.bar.window || [self segments].count != _parts.count) { Safe(^{ [self end:NO]; }); return; }
    CFTimeInterval d = _last ? MIN(k.timestamp - _last, .05) : 1 / 120.; _last = k.timestamp;
    _x += (_to - _x) * (1 - exp(-d / .045));
    Safe(^{ [self put]; });
}
- (void)put {
    NSInteger n = _parts.count, l = 0, r = 0;   // the outermost ones, whichever way the language runs
    for (NSInteger i = 1; i < n; i++) { CGFloat m = CGRectGetMidX([self place:i]); if (m < CGRectGetMidX([self place:l])) l = i; if (m > CGRectGetMidX([self place:r])) r = i; }
    CGFloat x = MIN(MAX(_x, CGRectGetMidX([self place:l])), CGRectGetMidX([self place:r])); _x = x;
    NSInteger p = l, q = r;   // the choices on both sides of it: its width is between theirs
    for (NSInteger i = 0; i < n; i++) { CGFloat m = CGRectGetMidX([self place:i]); if (m <= x && m > CGRectGetMidX([self place:p])) p = i; if (m >= x && m < CGRectGetMidX([self place:q])) q = i; }
    CGRect a = [self place:p], z = [self place:q]; CGFloat way = CGRectGetMidX(z) - CGRectGetMidX(a), t = way > .5 ? (x - CGRectGetMidX(a)) / way : 0, w = a.size.width + (z.size.width - a.size.width) * t;
    [UIView performWithoutAnimation:^{ self->_pill.frame = CGRectMake(x - w / 2, a.origin.y, w, a.size.height); }];
}
- (void)end:(BOOL)pick {
    if (!_link) return;
    [_link invalidate]; _link = nil;
    UISegmentedControl *b = self.bar; UIImageView *mine = _pill; NSInteger to = _at;
    if (pick && b && to != b.selectedSegmentIndex && to >= 0 && to < (NSInteger)b.numberOfSegments) {
        [UIView performWithoutAnimation:^{ b.selectedSegmentIndex = to; }];
        [self hide];
        UIAction *a = [b actionForSegmentAtIndex:to]; if (a) [b sendAction:a];
        [b sendActionsForControlEvents:UIControlEventValueChanged];
    }
    NSInteger is = b.selectedSegmentIndex; NSArray *now = [self segments];
    __weak RGPillSlide *me = self;
    void (^finish)(void) = ^{
        RGPillSlide *o = me;
        [mine removeFromSuperview];
        if (!o || o->_pill != mine) return;   // done already
        for (UIView *v in o->_hid.allObjects) v.hidden = NO;
        [o->_hid removeAllObjects]; o->_pill = nil; o->_parts = nil; o->_finish = nil;
    };
    if (!b.window || !now || is < 0 || is >= (NSInteger)now.count) { finish(); return; }
    _finish = finish; _parts = now; CGRect f = [self place:is];
    [UIView animateWithDuration:.35 delay:0 usingSpringWithDamping:.82 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{ mine.frame = f; } completion:^(BOOL y) { finish(); }];
}
@end

static void Slide(UISegmentedControl *s) {
    static char kSlide;
    if (!On() || s.numberOfSegments < 2 || s.momentary || !Usual(object_getClass(s)) || Floating(s) || objc_getAssociatedObject(s, &kSlide)) return;
    objc_setAssociatedObject(s, &kSlide, [[RGPillSlide alloc] initWithBar:s], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

%group Held
%hook UISegmentedControl
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g { return [g.delegate isKindOfClass:RGPillSlide.class] ? YES : %orig; }
%end
%end

%group Tapped
%hook UISegmentedControl
- (void)touchesBegan:(NSSet *)t withEvent:(UIEvent *)e {
    %orig;
    Safe(^{ gTick = On() && !self.momentary && Usual(object_getClass(self)) ? Tick() : nil; gAt = Under(self, t); gFelt = NO; });
}
- (void)touchesMoved:(NSSet *)t withEvent:(UIEvent *)e {
    %orig;
    if (gTick) Safe(^{ NSInteger k = Under(self, t); if (k >= 0 && k != gAt) { gAt = k; gFelt = YES; [gTick impactOccurred]; [gTick prepare]; } });
}
- (void)touchesEnded:(NSSet *)t withEvent:(UIEvent *)e {
    NSInteger was = self.selectedSegmentIndex; UIImpactFeedbackGenerator *tick = gTick; gTick = nil;
    %orig;
    if (tick && !gFelt && self.selectedSegmentIndex != was) [tick impactOccurred];
}
- (void)touchesCancelled:(NSSet *)t withEvent:(UIEvent *)e { gTick = nil; %orig; }
%end
%end

%group Greyed
%hook UISegmentedControl
+ (id)_modernDividerImageBackground:(BOOL)b traitCollection:(id)t tintColor:(id)c size:(int)size { id i = %orig; return Greys() && Usual(self) ? Empty(i) : i; }
%end
%end

%group Pages
%hook UISegmentedControl
+ (double)_cornerRadiusForTraitCollection:(UITraitCollection *)t size:(int)size {
    double old = %orig;
    return On() && old > 0 ? MAX(Round(self, t, size, old), old) : old;
}
+ (double)_sectionIndicatorInsetForTraitCollection:(UITraitCollection *)t size:(int)size {
    double old = %orig;
    static BOOL weather, asked;   // the pill is nearly as high as the bar on iOS 27; Weather's own is lower
    if (!asked) { asked = YES; weather = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.weather"]; }
    return On() && old > .5 && old < 4 ? (weather ? 4 : 2) : old;
}
// One picture is made for every size of bar: never rounder than this one is high.
+ (id)_modernBackgroundSelected:(BOOL)selected shadow:(long long)shadow maximumSize:(CGSize)most highlighted:(BOOL)h traitCollection:(UITraitCollection *)t tintColor:(UIColor *)c size:(int)size {
    CGFloat before = gRoom;
    gRoom = most.height;
    gSeen[selected ? 0 : 1] = most.height;
    id image = %orig;
    gRoom = before;
    return !selected && Greys() && Usual(self) ? Empty(image) : image;
}
- (CGSize)sizeThatFits:(CGSize)f { return Taller(self, %orig); }
- (CGSize)_intrinsicSizeWithinSize:(CGSize)f { return Taller(self, %orig); }
- (void)layoutSubviews {
    %orig;
    // An app's bar may be lower than iOS's: never rounder than a half circle.
    CGFloat half = self.bounds.size.height / 2;
    if (On() && half > 5 && self.layer.cornerRadius > half + .1) self.layer.cornerRadius = half;
    Safe(^{ if (!Greys()) NoLines(self); Grey(self); Slide(self); });
}
%end
%end

%group PillShadow
%hook UISegment
- (BOOL)_effectiveDisableShadow { return On() ? YES : %orig; }
%end
%end

// A stepper (- | +) takes its roundness from those bars, but is lower: its ends came to a point (0.3.1).
%group Steppers
%hook UIStepperHorizontalVisualElement
- (void)layoutSubviews {
    %orig;
    UIView *me = (UIView *)self;
    CGFloat half = me.bounds.size.height / 2;
    if (On() && half > 5 && me.layer.cornerRadius > half + .1) me.layer.cornerRadius = half;
}
%end
%end

// ------------------------------------------------------- floating in Photos ---

static const CGFloat kSmallMargin = 28;   // of the small tab bar
static const CGFloat kBarH = 48, kBarMargin = 21;   // high; from the edge of the screen, like the tab bar
static char kGlassKey, kEffectKey, kDoneKey, kLessKey;
static NSHashTable<UIView *> *gBars;

static id Part(id o, const char *name, Class c) {
    Ivar i = o ? class_getInstanceVariable(object_getClass(o), name) : NULL;
    id v = i ? object_getIvar(o, i) : nil;
    return [v isKindOfClass:c] ? v : nil;
}

static UIColor *Pill(void) {
    static UIColor *c;
    if (!c) c = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        return [UIColor colorWithWhite:0 alpha:t.userInterfaceStyle == UIUserInterfaceStyleDark ? .75 : .058];
    }];
    return c;
}

static BOOL Floating(UIView *s) {
    static Class c; if (!c) c = NSClassFromString(@"_PXCuratedLibraryZoomLevelSegmentedControl");
    return c && [s isKindOfClass:c];
}

static NSDictionary *Plain(NSDictionary *a, UIControlState s) {
    NSMutableDictionary *d = a ? [a mutableCopy] : [NSMutableDictionary new];
    d[NSForegroundColorAttributeName] = s & UIControlStateDisabled ? UIColor.tertiaryLabelColor : UIColor.labelColor;
    return d;
}

// GlassKit 27 draws an edge of its own around every blur with round corners (see RGMenus.x).
static void NoOtherEdge(CALayer *l, int depth) {
    for (CALayer *k in l.sublayers) {
        if ([k.name hasPrefix:@"GK27"]) { if (k.opacity > 0) k.opacity = 0; }
        else if (depth > 0) NoOtherEdge(k, depth - 1);
    }
}

static CGFloat Room(void) { return UIScreen.mainScreen.bounds.size.width - 2 * kBarMargin; }

// Photos mixes the pill with what is behind it, which makes it grey whatever its colour is.
static void NoMix(UIView *v, int depth) {
    for (UIView *k in v.subviews) {
        if ([k isKindOfClass:UIVisualEffectView.class] && ((UIVisualEffectView *)k).effect) ((UIVisualEffectView *)k).effect = nil;
        // A picture without a colour of its own takes the one of its view.
        if ([k isKindOfClass:UIImageView.class] && ((UIImageView *)k).image.renderingMode == UIImageRenderingModeAlwaysTemplate && k.bounds.size.height > 30 && ![k.tintColor isEqual:Pill()]) k.tintColor = Pill();
        if (depth > 0) NoMix(k, depth - 1);
    }
}

// The old background: nothing of it is seen, whatever Photos sets again.
static void NoBlur(UIView *bar, UIVisualEffectView *blur) {
    if (blur.effect) {
        objc_setAssociatedObject(bar, &kEffectKey, blur.effect, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        blur.effect = nil;
    }
    if (blur.backgroundColor && ![blur.backgroundColor isEqual:UIColor.clearColor]) blur.backgroundColor = UIColor.clearColor;
    if (blur.layer.borderWidth > 0) blur.layer.borderWidth = 0;
    NoOtherEdge(bar.layer, 3);
    UISegmentedControl *seg = Part(bar, "_segmentedControl", UISegmentedControl.class);
    if (Floating(seg)) NoMix(seg, 4);
}

// While the tab bar is small this one is too: a circle over that one, with a symbol for the choice that is picked. It goes and comes
// together with the tab bar, in the same movement, and a tap on either brings both back.
static char kSmallKey;
static BOOL gSmall, gMoves;   // gMoves: this is the movement itself
@interface RGSmallBar : UIControl
@property (nonatomic, strong) UIImageView *symbol;
@end
@implementation RGSmallBar
- (void)layoutSubviews { [super layoutSubviews]; self.symbol.center = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds)); }
@end

static NSString *SymbolOf(UISegmentedControl *seg) {   // years, months, days, all: smaller and smaller pictures
    NSInteger n = seg.numberOfSegments, i = seg.selectedSegmentIndex;
    NSArray *all = @[ @"rectangle.grid.1x2.fill", @"square.grid.2x2.fill", @"square.grid.3x2.fill", @"square.grid.3x3.fill" ];
    return all[i < 0 || i >= n - 1 ? 3 : MIN(i, 2)];
}

static void Small(UIView *bar, UISegmentedControl *seg, CGRect full, CGRect to) {
    RGSmallBar *k = objc_getAssociatedObject(bar, &kSmallKey);
    if (!gSmall && !k) return;
    if (!k) {
        k = [RGSmallBar new];
        k.accessibilityLabel = @"Show choices";
        k.symbol = [UIImageView new];
        k.symbol.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:22 weight:UIImageSymbolWeightMedium];
        k.symbol.userInteractionEnabled = NO;
        [k addSubview:k.symbol];
        [k addAction:[UIAction actionWithHandler:^(UIAction *a) { RGTabsGrow(); }] forControlEvents:UIControlEventTouchUpInside];
        objc_setAssociatedObject(bar, &kSmallKey, k, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [UIView performWithoutAnimation:^{ k.alpha = 0; k.frame = CGRectMake(full.origin.x, full.origin.y, to.size.width, to.size.height); }];
    }
    NSString *name = SymbolOf(seg);
    [UIView performWithoutAnimation:^{
        if (k.superview != bar || bar.subviews.lastObject != k) [bar addSubview:k];
        if (![k.accessibilityValue isEqualToString:name]) { k.accessibilityValue = name; k.symbol.image = [UIImage systemImageNamed:name]; [k.symbol sizeToFit]; [k setNeedsLayout]; [k layoutIfNeeded]; }
        // The choices are only seen where the glass is, also on the way.
        if (gMoves && !seg.maskView) {
            UIView *m = [UIView new]; m.backgroundColor = UIColor.blackColor; m.layer.cornerRadius = kBarH / 2; m.layer.cornerCurve = kCACornerCurveContinuous;
            m.frame = [seg convertRect:gSmall ? full : to fromView:bar]; seg.maskView = m;
        }
    }];
    CGRect at = gSmall ? to : CGRectMake(full.origin.x, full.origin.y, to.size.width, to.size.height);
    if (!CGRectEqualToRect(k.frame, at)) k.frame = at;
    CGFloat a = gSmall ? 1 : 0;
    if (fabs(k.alpha - a) > .005) k.alpha = a;
    if (fabs(seg.alpha - (1 - a)) > .005) seg.alpha = 1 - a;
    CGRect m = [seg convertRect:gSmall ? to : full fromView:bar];
    if (seg.maskView && !CGRectEqualToRect(seg.maskView.frame, m)) seg.maskView.frame = m;
    if (seg.accessibilityElementsHidden != gSmall) seg.accessibilityElementsHidden = gSmall;
    k.isAccessibilityElement = gSmall;
}
static void NotSmall(UIView *bar, UISegmentedControl *seg) {
    UIView *k = objc_getAssociatedObject(bar, &kSmallKey);
    if (!k) return;
    [k removeFromSuperview];
    objc_setAssociatedObject(bar, &kSmallKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    seg.maskView = nil; seg.alpha = 1; seg.accessibilityElementsHidden = NO;
}

static BOOL gNarrow;   // for a moment the bar says it is no larger than its circle
static void DressBar(UIView *bar) {
    if (gNarrow) return;
    UIVisualEffectView *blur = Part(bar, "_backgroundEffectView", UIVisualEffectView.class);
    UISegmentedControl *seg = Part(bar, "_segmentedControl", UISegmentedControl.class);
    RGGlassView *g = objc_getAssociatedObject(bar, &kGlassKey);
    CGRect b = bar.bounds;
    if (!On() || !blur || !seg || ![blur isDescendantOfView:bar] || ![seg isDescendantOfView:bar] || b.size.width < 100 || b.size.height < 30 || b.size.height > 80) {
        if (!g) return;
        NotSmall(bar, seg);
        [g removeFromSuperview];
        objc_setAssociatedObject(bar, &kGlassKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        id old = objc_getAssociatedObject(bar, &kEffectKey);
        if (old && !blur.effect) blur.effect = old;
        return;
    }
    void (^dress)(void) = ^{
        RGGlassView *glass = g;
        if (!glass) {
            glass = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
            objc_setAssociatedObject(bar, &kGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (glass.superview != bar) [bar insertSubview:glass atIndex:0];
        else if (bar.subviews.firstObject != glass) [bar sendSubviewToBack:glass];
        // As wide as the tab bar below it, once the choices are (see setWidth: below).
        CGRect r = b;
        CGFloat room = Room(), sum = 0;
        for (NSUInteger i = 0; i < seg.numberOfSegments; i++) sum += [seg widthForSegmentAtIndex:i];
        BOOL placed = seg.translatesAutoresizingMaskIntoConstraints, wide = b.size.width > room + .5 && b.size.width < room + 30;
        if (wide && (sum < 1 || [objc_getAssociatedObject(seg, &kLessKey) boolValue])) r = CGRectInset(b, (b.size.width - room) / 2, 0);
        // If Photos keeps its own height, the bar grows upwards, away from the tab bar.
        if (r.size.height < kBarH - .5) { r.origin.y -= kBarH - r.size.height; r.size.height = kBarH; }
        // Small: over the small tab bar, as far from it as the large one is from the large one.
        CGRect to = CGRectMake(r.origin.x + kSmallMargin - kBarMargin, r.origin.y + kSmallMargin - kBarMargin, kBarH, kBarH), shown = gSmall ? to : r;
        if (!CGRectEqualToRect(glass.frame, shown)) { glass.frame = shown; [glass layoutIfNeeded]; }
        CGRect f = seg.superview == bar ? r : [seg.superview convertRect:r fromView:bar];
        if (placed) { if (!CGRectEqualToRect(seg.frame, f)) seg.frame = f; }
        else {   // iOS places it: only moved, by as much as the glass is narrower
            CGAffineTransform t = CGAffineTransformMakeTranslation(r.origin.x - b.origin.x, 0);
            if (!CGAffineTransformEqualToTransform(seg.transform, t)) seg.transform = t;
        }
        Small(bar, seg, r, to);
        NoBlur(bar, blur);
    };
    if (gMoves) dress(); else [UIView performWithoutAnimation:dress];
}

// What Photos chose before Reglass was asked is handed in once more: the two methods at the end put
// iOS 27's colours in.
static void FirstTime(UIView *bar) {
    UISegmentedControl *seg = Part(bar, "_segmentedControl", UISegmentedControl.class);
    if (!On() || !Floating(seg) || objc_getAssociatedObject(seg, &kDoneKey)) return;
    objc_setAssociatedObject(seg, &kDoneKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);   // once: never round and round
    if ([seg respondsToSelector:@selector(_setSelectedSegmentVibrancyEffect:)]) [seg _setSelectedSegmentVibrancyEffect:nil];
    seg.selectedSegmentTintColor = Pill();
    for (NSNumber *s in @[ @(UIControlStateNormal), @(UIControlStateSelected) ])
        [seg setTitleTextAttributes:[seg titleTextAttributesForState:s.unsignedIntegerValue] forState:s.unsignedIntegerValue];
}

static CGRect Above(UIView *seg) {   // the bar these choices are in
    for (UIView *v = seg.superview; v; v = v.superview) if ([gBars containsObject:v]) return v.bounds;
    return CGRectZero;
}

// With the tab bar, inside its movement.
void RGChoicesSmall(BOOL small) {
    if (gSmall == small) return;
    gSmall = small;
    if (!gBars.count) return;
    gMoves = YES;
    for (UIView *bar in gBars.allObjects) if (bar.window) Safe(^{ DressBar(bar); });
    gMoves = NO;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!gSmall) for (UIView *bar in gBars.allObjects) ((UIView *)Part(bar, "_segmentedControl", UISegmentedControl.class)).maskView = nil;
    });
}

// Photos looks itself whether a tap is on the bar, and by its size: next to the circle no photo opened (0.3.43). While it looks,
// the bar is only as large as the circle. What is in it stays where it is.
static void Narrow(void (^look)(void)) {
    UIView *bar = nil; RGGlassView *g = nil;
    if (gSmall && !gNarrow) for (UIView *b in gBars.allObjects) {
        RGGlassView *k = objc_getAssociatedObject(b, &kGlassKey);
        if (b.window && b.superview && !b.hidden && k.superview == b && k.bounds.size.width < 100) { bar = b; g = k; break; }
    }
    if (!bar) { look(); return; }
    CGRect was = bar.bounds, now = g.frame; CGPoint at = bar.center, to = [bar.superview convertPoint:CGPointMake(CGRectGetMidX(now), CGRectGetMidY(now)) fromView:bar];
    gNarrow = YES;
    [UIView performWithoutAnimation:^{ bar.bounds = now; bar.center = to; }];
    @try { look(); }
    @finally {
        if (CGRectEqualToRect(bar.bounds, now)) [UIView performWithoutAnimation:^{ bar.bounds = was; bar.center = at; }];
        gNarrow = NO;
        [bar setNeedsLayout];
    }
}

%group PhotosTaps
%hook PXCuratedLibraryUIViewController
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g { __block BOOL y = NO; Narrow(^{ y = %orig; }); return y; }
- (void)_handleTap:(id)g { Narrow(^{ %orig; }); }
- (void)_handlePress:(id)g { Narrow(^{ %orig; }); }
%end
%end

static void Known(UIView *bar) {   // before Photos works out the widths
    if (!gBars) gBars = [NSHashTable weakObjectsHashTable];
    if (![gBars containsObject:bar]) [gBars addObject:bar];
}

%group Photos
%hook PXCuratedLibraryZoomLevelControl
- (CGSize)sizeThatFits:(CGSize)fits {
    CGSize z = %orig;
    if (On() && z.height > 30 && z.height < kBarH) z.height = kBarH;
    CGFloat room = Room();
    if (On() && z.width > room && z.width < room + 30) z.width = room;
    return z;
}
- (void)layoutSubviews { Safe(^{ Known((UIView *)self); }); %orig; Safe(^{ FirstTime((UIView *)self); DressBar((UIView *)self); }); }
%end

%hook _PXCuratedLibraryZoomLevelSegmentedControl
+ (double)_cornerRadiusForTraitCollection:(UITraitCollection *)t size:(int)size { double old = %orig; return On() && old > 0 && old < kBarH / 2 ? kBarH / 2 : old; }
%end

%hook UISegmentedControl
- (void)setTitleTextAttributes:(NSDictionary *)a forState:(UIControlState)s { if (On() && Floating(self)) %orig(Plain(a, s), s); else %orig; }
- (void)setSelectedSegmentTintColor:(UIColor *)c { if (On() && Floating(self)) %orig(Pill()); else %orig; }
// Photos works out widths for its own, wider bar (the choices overlap a little, so their sum says nothing).
- (void)setWidth:(CGFloat)w forSegmentAtIndex:(NSUInteger)i {
    NSUInteger n = self.numberOfSegments;
    if (!Floating(self)) { %orig; return; }
    CGFloat over = On() && w > 30 && n > 1 ? Above(self).size.width - Room() : 0;
    BOOL less = over > .5 && over < 30;
    objc_setAssociatedObject(self, &kLessKey, @(less), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig(less ? w - over / n : w, i);
}
%end
%end

%group PhotosMix
%hook UISegmentedControl
- (void)_setSelectedSegmentVibrancyEffect:(UIVisualEffect *)e { %orig(On() && Floating(self) ? nil : e); }
%end
%end

static void WatchBars(void) {
    CFRunLoopObserverRef o = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting, true, 1000007, ^(CFRunLoopObserverRef ob, CFRunLoopActivity a) {
        if (!gBars.count || !On()) return;
        for (UIView *bar in gBars.allObjects) {
            UIVisualEffectView *blur = Part(bar, "_backgroundEffectView", UIVisualEffectView.class);
            if (bar.window && blur && objc_getAssociatedObject(bar, &kGlassKey)) Safe(^{ [UIView performWithoutAnimation:^{ NoBlur(bar, blur); }]; });
        }
    });
    CFRunLoopAddObserver(CFRunLoopGetMain(), o, kCFRunLoopCommonModes);
    CFRelease(o);
}

// Another version of iOS may ask in another way: then these stay iOS's own.
static BOOL Asks(Class c, NSString *sel) {
    Method m = c ? class_getClassMethod(c, NSSelectorFromString(sel)) : NULL;
    if (!m || method_getNumberOfArguments(m) != 4) return NO;
    char back[8] = "", size[8] = "";
    method_getReturnType(m, back, sizeof back);
    method_getArgumentType(m, 3, size, sizeof size);
    return back[0] == 'd' && size[0] == 'i';
}

// Written by this class itself, not taken over from the one above it.
static BOOL Owns(Class c, NSString *sel) {
    SEL s = NSSelectorFromString(sel);
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    return m && m != class_getInstanceMethod(class_getSuperclass(c), s);
}

static BOOL Takes(Class c, NSString *sel, unsigned at, const char *type) {
    Method m = c ? class_getInstanceMethod(c, NSSelectorFromString(sel)) : NULL;
    char a[32] = "";
    if (!m || method_getNumberOfArguments(m) <= at) return NO;
    method_getArgumentType(m, at, a, sizeof a);
    return !strcmp(a, type);
}

// Where the bar stands out of the view Photos made for it, it takes touches too.
static void WiderTouches(Class bar) {
    SEL s = NSSelectorFromString(@"pointInside:withEvent:");
    Method m = class_getInstanceMethod(bar, s);
    if (!m || Owns(bar, @"pointInside:withEvent:")) return;
    class_addMethod(bar, s, imp_implementationWithBlock(^BOOL(UIView *me, CGPoint p, UIEvent *e) {
        RGGlassView *g = objc_getAssociatedObject(me, &kGlassKey);
        if (gSmall && g.superview == me) return CGRectContainsPoint(g.frame, p);   // beside the circle the photos are touched
        return CGRectContainsPoint(me.bounds, p) || (g.superview == me && CGRectContainsPoint(g.frame, p));
    }), method_getTypeEncoding(m));
}

// Called while the app is loading: nothing here may ask UIKit anything.
void RGStartChoices(void) {
    NSString *radius = @"_cornerRadiusForTraitCollection:size:", *inset = @"_sectionIndicatorInsetForTraitCollection:size:";
    // (Not UISegmentedControl.class: that wakes UIKit up.)
    Class any = NSClassFromString(@"UISegmentedControl"), bar = NSClassFromString(@"PXCuratedLibraryZoomLevelControl"), seg = NSClassFromString(@"_PXCuratedLibraryZoomLevelSegmentedControl");
    NSString *picture = @"_modernBackgroundSelected:shadow:maximumSize:highlighted:traitCollection:tintColor:size:";
    Class kinds = any ? object_getClass(any) : Nil;
    if (Asks(any, radius) && Asks(any, inset) && Owns(any, @"layoutSubviews") && Owns(any, @"sizeThatFits:") && Owns(any, @"_intrinsicSizeWithinSize:") && Takes(any, @"_intrinsicSizeWithinSize:", 2, "{CGSize=dd}")
        && Takes(kinds, picture, 3, "q") && Takes(kinds, picture, 4, "{CGSize=dd}") && Takes(kinds, picture, 8, "i")) {
        NSString *line = @"_modernDividerImageBackground:traitCollection:tintColor:size:";
        if (Takes(kinds, line, 2, "B") && Takes(kinds, line, 5, "i")) { gCanGrey = YES; %init(Greyed); }
        %init(Pages);
        if (Owns(any, @"touchesBegan:withEvent:") && Owns(any, @"touchesMoved:withEvent:") && Owns(any, @"touchesEnded:withEvent:") && Owns(any, @"touchesCancelled:withEvent:")) %init(Tapped);
        if (Owns(any, @"gestureRecognizerShouldBegin:")) %init(Held);
    }
    if (class_getInstanceMethod(NSClassFromString(@"UIStepperHorizontalVisualElement"), @selector(layoutSubviews))) %init(Steppers);
    if (class_getInstanceMethod(NSClassFromString(@"UISegment"), NSSelectorFromString(@"_effectiveDisableShadow"))) %init(PillShadow);
    if (class_getInstanceVariable(bar, "_segmentedControl") && class_getInstanceVariable(bar, "_backgroundEffectView") && Owns(bar, @"sizeThatFits:") && Owns(bar, @"layoutSubviews")
        && Asks(seg, radius) && Owns(object_getClass(seg), radius) && Owns(any, @"setTitleTextAttributes:forState:") && Owns(any, @"setSelectedSegmentTintColor:") && Owns(any, @"setWidth:forSegmentAtIndex:")) { %init(Photos); if (Owns(any, @"_setSelectedSegmentVibrancyEffect:")) %init(PhotosMix); WiderTouches(bar); WatchBars();
        Class page = NSClassFromString(@"PXCuratedLibraryUIViewController");
        if (Owns(page, @"gestureRecognizerShouldBegin:") && Owns(page, @"_handleTap:") && Owns(page, @"_handlePress:")) %init(PhotosTaps);
    }
}

void RGRefreshChoices(UIView *v) {
    if ([gBars containsObject:v]) [v setNeedsLayout];
}

// For the diagnostics.
NSString *RGChoiceNote(UISegmentedControl *s) {
    Class c = object_getClass(s);
    NSMutableString *o = [NSMutableString stringWithFormat:@"choices: on %d usual %d floating %d high %.1f fits %.1f round %.1f drawn for %.1f/%.1f", On(), Usual(c), Floating(s),
        s.bounds.size.height, [s sizeThatFits:CGSizeZero].height, s.layer.cornerRadius, gSeen[0], gSeen[1]];
    for (NSUInteger i = 0; i < s.numberOfSegments; i++) [o appendFormat:@" w%.1f", [s widthForSegmentAtIndex:i]];
    for (UIView *v in s.subviews) if ([v isKindOfClass:UIImageView.class] && ((UIImageView *)v).image) {
        UIImage *i = ((UIImageView *)v).image;
        [o appendFormat:@" [%@ %.0fx%.1f picture %.1fx%.1f caps %.1f %.1f]", NSStringFromClass(v.class), v.bounds.size.width, v.bounds.size.height, i.size.width, i.size.height, i.capInsets.top, i.capInsets.left];
    }
    if (Floating(s)) [o appendFormat:@" narrower %d placed %d at %.1f in %.1f", [objc_getAssociatedObject(s, &kLessKey) boolValue], s.translatesAutoresizingMaskIntoConstraints, s.frame.origin.x, Above(s).size.width];
    if (Floating(s) && gSmall) for (UIView *bar in gBars.allObjects) if (bar.window) {   // what is touched in the middle of where the bar was
        [o appendFormat:@" small, beside it:"];
        int n = 0; for (UIView *v = [bar.window hitTest:[bar convertPoint:CGPointMake(CGRectGetMidX(bar.bounds), CGRectGetMidY(bar.bounds)) toView:nil] withEvent:nil]; v && n < 5; v = v.superview, n++) [o appendFormat:@" < %@", NSStringFromClass(v.class)];
    }
    return o;
}
