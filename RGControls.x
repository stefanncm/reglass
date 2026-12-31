// Reglass, Phase 2: iOS 27's switches and sliders.
//
// iOS's own controls stay where they are and do all the work: touches, dragging, VoiceOver, telling
// the app. Only what they look like is replaced, so if anything is unknown here the worst case is
// iOS's own look.
#import "RGShared.h"
#import <objc/runtime.h>

static char kFaceKey, kOursKey, kTintKey;
static NSHashTable<UISwitch *> *gSwitches;

static BOOL ControlsOn(void) { return RG.enabled && RG.appOn && RG.controls; }

// ------------------------------------------------------------------ switch ---

// Measured on iOS 27.0.1, in points.
static const CGFloat kSwitchW = 63, kSwitchH = 28, kKnobW = 37, kKnobH = 24, kInset = 2;

static UIColor *Dynamic(UIColor *(^pick)(BOOL dark, BOOL contrast)) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        return pick(t.userInterfaceStyle == UIUserInterfaceStyleDark, t.accessibilityContrast == UIAccessibilityContrastHigh);
    }];
}

static UIColor *Rgb(int r, int g, int b) { return [UIColor colorWithRed:r / 255. green:g / 255. blue:b / 255. alpha:1]; }

static UIColor *OnColour(void) {
    static UIColor *c;
    if (!c) c = Dynamic(^UIColor *(BOOL dark, BOOL contrast) { return contrast ? (dark ? Rgb(74, 217, 104) : Rgb(0, 137, 50)) : UIColor.systemGreenColor; });
    return c;
}

static UIColor *OffColour(void) {
    static UIColor *c;
    if (!c) c = Dynamic(^UIColor *(BOOL dark, BOOL contrast) {
        if (contrast) return dark ? Rgb(145, 145, 151) : Rgb(119, 118, 123);
        return [UIColor colorWithRed:120 / 255. green:120 / 255. blue:128 / 255. alpha:dark ? .36 : .2];
    });
    return c;
}

@interface RGSwitchFace : UIView
@property (nonatomic) BOOL on, drawn;
@end
@implementation RGSwitchFace { UIView *_knob; }

- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        self.userInteractionEnabled = NO;
        self.isAccessibilityElement = NO;
        self.accessibilityElementsHidden = YES;
        self.layer.cornerRadius = kSwitchH / 2;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        _knob = [UIView new];
        _knob.userInteractionEnabled = NO;
        _knob.layer.cornerRadius = kKnobH / 2;
        _knob.layer.cornerCurve = kCACornerCurveContinuous;
        _knob.layer.shadowOpacity = .12; _knob.layer.shadowRadius = 3; _knob.layer.shadowOffset = CGSizeMake(0, 1);
        _knob.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, kKnobW, kKnobH) cornerRadius:kKnobH / 2].CGPath;
        [self addSubview:_knob];
    }
    return self;
}

- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e { return nil; }

- (void)show:(UISwitch *)s animated:(BOOL)animated {
    BOOL on = s.isOn, moves = _drawn && on != _on;
    BOOL mirrored = s.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    UIColor *track = on ? (objc_getAssociatedObject(s, &kTintKey) ?: s.onTintColor ?: OnColour()) : OffColour(), *knob = s.thumbTintColor ?: UIColor.whiteColor;
    CGRect to = CGRectMake(on != mirrored ? kSwitchW - kInset - kKnobW : kInset, kInset, kKnobW, kKnobH);
    CGFloat alpha = s.enabled ? 1 : .5;
    _on = on; _drawn = YES;
    void (^change)(void) = ^{
        if (![self.backgroundColor isEqual:track]) self.backgroundColor = track;
        if (!CGRectEqualToRect(self->_knob.frame, to)) self->_knob.frame = to;
        if (fabs(self.alpha - alpha) > .01) self.alpha = alpha;
    };
    if (![_knob.backgroundColor isEqual:knob]) _knob.backgroundColor = knob;
    if (moves && animated && self.window)
        [UIView animateWithDuration:.4 delay:0 usingSpringWithDamping:.78 initialSpringVelocity:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:change completion:nil];
    else if (moves || !UIView.inheritedAnimationDuration) [UIView performWithoutAnimation:change];
    else change();
}
@end

// Wider than iOS 17's: the extra width goes away from the edge of the screen the switch is next to.
static CGRect FaceRect(UISwitch *s) {
    CGRect b = s.bounds;
    BOOL right = !s.window || [s convertPoint:CGPointMake(CGRectGetMidX(b), 0) toView:nil].x > s.window.bounds.size.width / 2;
    return CGRectMake(right ? CGRectGetMaxX(b) - kSwitchW : CGRectGetMinX(b), CGRectGetMidY(b) - kSwitchH / 2, kSwitchW, kSwitchH);
}

static RGSwitchFace *Face(UISwitch *s) { return objc_getAssociatedObject(s, &kFaceKey); }

static void ShowSwitch(UISwitch *s, BOOL animated) {
    RGSwitchFace *f = Face(s);
    CGSize z = s.bounds.size;
    // With "On/Off Labels" iOS writes I and O on its switches: those stay iOS's own.
    BOOL want = ControlsOn() && s.window && !UIAccessibilityIsOnOffSwitchLabelsEnabled() && fabs(z.width - 51) < 4 && fabs(z.height - 31) < 4;
    BOOL native = NO;
    for (UIView *v in s.subviews) if (v != f) native = YES;
    if (!want || !native) {
        if (!f) return;
        for (UIView *v in s.subviews) if (v != f && [v.layer.mask.name isEqualToString:@"RGHide"]) v.layer.mask = nil;
        [f removeFromSuperview];
        objc_setAssociatedObject(s, &kFaceKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (!f) {
        f = [[RGSwitchFace alloc] initWithFrame:FaceRect(s)];
        objc_setAssociatedObject(s, &kFaceKey, f, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!gSwitches) gSwitches = [NSHashTable weakObjectsHashTable];
        [gSwitches addObject:s];
    }
    // iOS's own picture is covered by an empty mask: it isn't seen, but still gets the touches.
    for (UIView *v in s.subviews) if (v != f && !v.layer.mask) { CALayer *m = [CALayer layer]; m.name = @"RGHide"; v.layer.mask = m; }
    if (f.superview != s) [UIView performWithoutAnimation:^{ [s addSubview:f]; }];
    CGRect r = FaceRect(s);
    if (!CGRectEqualToRect(f.frame, r)) [UIView performWithoutAnimation:^{ f.frame = r; }];
    [f show:s animated:animated];
}

static void Safe(void (^work)(void)) { RGGuardWorking(); @try { work(); } @catch (NSException *e) { NSLog(@"[Reglass] %@", e); } }

%group Switches
%hook UISwitch
- (void)layoutSubviews { %orig; Safe(^{ ShowSwitch(self, NO); }); }
- (void)didMoveToWindow { %orig; Safe(^{ ShowSwitch(self, NO); }); }
- (void)setOn:(BOOL)on animated:(BOOL)animated { %orig; if (Face(self)) Safe(^{ ShowSwitch(self, animated); }); }
- (void)setEnabled:(BOOL)e { %orig; if (Face(self)) Safe(^{ ShowSwitch(self, NO); }); }
// The switch only gives back the colour as it was at the time: in dark mode it stayed the one of light mode.
- (void)setOnTintColor:(UIColor *)c { %orig; objc_setAssociatedObject(self, &kTintKey, c, OBJC_ASSOCIATION_RETAIN_NONATOMIC); if (Face(self)) Safe(^{ ShowSwitch(self, NO); }); }
- (void)setThumbTintColor:(UIColor *)c { %orig; if (Face(self)) Safe(^{ ShowSwitch(self, NO); }); }
// The part that stands out takes touches too, as if they were on the switch itself.
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)e { return %orig || (Face(self).superview == self && CGRectContainsPoint(Face(self).frame, p)); }
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
    CGRect b = self.bounds;
    if (Face(self).superview == self && !CGRectContainsPoint(b, p) && CGRectContainsPoint(Face(self).frame, p))
        p = CGPointMake(MIN(MAX(p.x, CGRectGetMinX(b) + 2), CGRectGetMaxX(b) - 2), MIN(MAX(p.y, CGRectGetMinY(b) + 2), CGRectGetMaxY(b) - 2));
    return %orig(p, e);
}
%end
%end

// A long name ends where iOS 17's narrower switch began: it ends a little earlier now. Only names the
// row placed itself, and only if they come too close.
%group SwitchRows
%hook UITableViewCell
- (void)layoutSubviews {
    %orig;
    UISwitch *s = (UISwitch *)self.accessoryView;
    if (![s isKindOfClass:UISwitch.class] || Face(s).superview != s) return;
    Safe(^{
        CGRect f = [s convertRect:Face(s).frame toView:self];
        if (CGRectGetMidX(f) < self.bounds.size.width / 2) return;
        for (UILabel *l in @[ self.textLabel ?: (id)NSNull.null, self.detailTextLabel ?: (id)NSNull.null ]) {
            if (![l isKindOfClass:UILabel.class] || !l.superview || !l.text.length || !l.translatesAutoresizingMaskIntoConstraints || !CGAffineTransformIsIdentity(l.transform)) continue;
            CGRect k = [l.superview convertRect:l.frame toView:self];
            CGFloat over = CGRectGetMaxX(k) - (f.origin.x - 10);
            if (over < .5 || over > 40 || l.frame.size.width - over < 40) continue;
            CGRect n = l.frame; n.size.width -= over; l.frame = n;
        }
    });
}
%end
%end

// ------------------------------------------------------------------ slider ---

static const CGFloat kTrack = 6;

static UIImage *KnobImage(UIColor *colour) {
    static NSCache *cache; if (!cache) cache = [NSCache new];
    UIColor *c = colour ?: UIColor.whiteColor;
    UIImage *i = [cache objectForKey:c];
    if (!i) {
        i = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(kKnobW, kKnobH)] imageWithActions:^(UIGraphicsImageRendererContext *x) {
            [c setFill];
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, kKnobW, kKnobH) cornerRadius:kKnobH / 2] fill];
        }];
        i = [i imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
        objc_setAssociatedObject(i, &kOursKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [cache setObject:i forKey:c];
    }
    return i;
}

static BOOL Ours(UIImage *i) { return i && objc_getAssociatedObject(i, &kOursKey) != nil; }

// What a slider nobody touched answers: nothing on some versions of iOS, its own pictures on others.
static BOOL AsMade(UIImage *i, UIImage *(^ask)(UISlider *)) {
    if (!i) return YES;
    static UISlider *plain; if (!plain) plain = [UISlider new];
    UIImage *d = ask(plain);
    return d && (d == i || [d isEqual:i] || CGSizeEqualToSize(d.size, i.size));
}

// Only sliders that look like iOS's own, not with pictures of the app's making (players, volume, colour
// pickers). Settings has a kind of its own that looks the same: it counts.
static char kNoKey;
static NSHashTable<UISlider *> *gSliders;
static BOOL Plain(UISlider *s) {
    if (objc_getAssociatedObject(s, &kNoKey)) return NO;
    NSString *k = NSStringFromClass(object_getClass(s));
    if ([k hasPrefix:@"MP"] || [k hasPrefix:@"AV"] || [k containsString:@"Volume"] || [k containsString:@"Color"]) return NO;
    UIImage *t = [s thumbImageForState:UIControlStateNormal];
    BOOL knob = Ours(t) || AsMade(t, ^(UISlider *x) { return [x thumbImageForState:UIControlStateNormal]; });
    // Settings' slider sets pictures for its line, but only once it is shown: they look like iOS's own.
    if ([k isEqualToString:@"PSSegmentableSlider"]) return knob;
    return knob
        && AsMade([s minimumTrackImageForState:UIControlStateNormal], ^(UISlider *x) { return [x minimumTrackImageForState:UIControlStateNormal]; })
        && AsMade([s maximumTrackImageForState:UIControlStateNormal], ^(UISlider *x) { return [x maximumTrackImageForState:UIControlStateNormal]; });
}

static BOOL Dressed(UISlider *s) { return Ours([s thumbImageForState:UIControlStateNormal]); }

// iOS asks for a picture of its own while a finger is on the knob.
static void SetKnob(UISlider *s, UIImage *i) {
    const UIControlState all[] = { UIControlStateNormal, UIControlStateHighlighted, UIControlStateSelected, UIControlStateDisabled, UIControlStateSelected | UIControlStateHighlighted };
    for (int k = 0; k < 5; k++) if (i ? [s thumbImageForState:all[k]] != i : Ours([s thumbImageForState:all[k]])) [s setThumbImage:i forState:all[k]];
}

static void ShowSlider(UISlider *s) {
    if (!s.window) return;
    if (!ControlsOn() || !Plain(s)) { if (Dressed(s)) { SetKnob(s, nil); [s setNeedsLayout]; } return; }
    UIImage *want = KnobImage(s.thumbTintColor);
    if ([s thumbImageForState:UIControlStateNormal] == want) return;
    SetKnob(s, want);
    if (!gSliders) gSliders = [NSHashTable weakObjectsHashTable];
    [gSliders addObject:s];
    if (Dressed(s)) [s setNeedsLayout];
    else objc_setAssociatedObject(s, &kNoKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);   // it didn't take it: never ask again
}

// iOS 17: the knob is a UISliderImageView, the line two pictures inside clipping views.
static void FinishSlider(UISlider *s, UIView *v, int depth) {
    CGSize z = v.bounds.size;
    BOOL knob = [NSStringFromClass(v.class) isEqualToString:@"UISliderImageView"];
    if ([v isKindOfClass:UIImageView.class] && (knob || Ours(((UIImageView *)v).image))) {
        // While a finger is on it iOS gives the knob another size, and shows its own round one, a picture
        // inside, over it. So: drawn in its own size whatever the box, and nothing else in there.
        if (v.contentMode != UIViewContentModeCenter) v.contentMode = UIViewContentModeCenter;
        if (v.clipsToBounds) v.clipsToBounds = NO;
        if (Ours(((UIImageView *)v).image)) for (UIView *k in v.subviews) if (k.alpha > 0) k.alpha = 0;
        CALayer *l = v.layer;
        CGRect k = CGRectMake((z.width - kKnobW) / 2, (z.height - kKnobH) / 2, kKnobW, kKnobH);
        if (l.shadowOpacity != .14f || !l.shadowPath || !CGRectEqualToRect(CGPathGetBoundingBox(l.shadowPath), k)) {
            l.shadowOpacity = .14; l.shadowRadius = 4; l.shadowOffset = CGSizeMake(0, 2);
            l.shadowPath = [UIBezierPath bezierPathWithRoundedRect:k cornerRadius:kKnobH / 2].CGPath;
        }
        return;
    }
    if (fabs(z.height - kTrack) < .6 && z.width > 10 && (v.layer.cornerRadius > .5 || [v isKindOfClass:UIImageView.class])) {
        if (fabs(v.layer.cornerRadius - kTrack / 2) > .1) v.layer.cornerRadius = kTrack / 2;
        if (!v.clipsToBounds) v.clipsToBounds = YES;
    }
    if (depth > 0) for (UIView *k in v.subviews) FinishSlider(s, k, depth - 1);
}

static CGRect ThickLine(UISlider *s, CGRect r) {
    if (!Dressed(s) || r.size.height > 5) return r;
    return CGRectMake(r.origin.x, CGRectGetMidY(r) - kTrack / 2, r.size.width, kTrack);
}

%group Sliders
%hook UISlider
- (void)didMoveToWindow { %orig; Safe(^{ ShowSlider(self); }); }
// Light to dark or back: iOS makes its own round knob and thin line again.
- (void)traitCollectionDidChange:(UITraitCollection *)old {
    %orig;
    if (!old || old.userInterfaceStyle == self.traitCollection.userInterfaceStyle || !self.window || ![gSliders containsObject:self]) return;
    __weak UISlider *me = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        UISlider *s = me; if (!s.window) return;
        Safe(^{ objc_setAssociatedObject(s, &kNoKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); if (Plain(s) || Dressed(s)) SetKnob(s, nil); ShowSlider(s); [s setNeedsLayout]; });
    });
}
- (void)layoutSubviews {
    %orig;
    if (!Dressed(self) && self.window) Safe(^{ ShowSlider(self); });
    if (Dressed(self)) Safe(^{ FinishSlider(self, self, 4); });
}
- (CGRect)trackRectForBounds:(CGRect)b { return ThickLine(self, %orig); }
%end
%end

// Settings' own kind (brightness, and the sliders on Reglass's page).
%group SettingsSliders
%hook PSSegmentableSlider
- (CGRect)trackRectForBounds:(CGRect)b { return ThickLine((UISlider *)self, %orig); }
%end
%end

// ----------------------------------------------------------------- buttons ---

// iOS 27 makes the ends of iOS's own kinds of buttons fully round. Only where the app left the corners to iOS.
static UIButtonConfiguration *Capsule(UIButtonConfiguration *c) {
    if (!c || !ControlsOn() || c.cornerStyle != UIButtonConfigurationCornerStyleDynamic) return c;
    static CGFloat usual; static dispatch_once_t once;
    dispatch_once(&once, ^{ usual = [UIButtonConfiguration grayButtonConfiguration].background.cornerRadius; });
    if (fabs(c.background.cornerRadius - usual) > .1 || c.background.customView || c.background.image) return c;
    if (c.subtitle.length || c.attributedSubtitle.length || (c.image && (c.imagePlacement == NSDirectionalRectEdgeTop || c.imagePlacement == NSDirectionalRectEdgeBottom))) return c;   // more of a tile
    UIButtonConfiguration *n = [c copy];
    n.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    return n;
}

// Grey buttons have black or white words and symbols on iOS 27, no longer blue ones. What is grey only iOS knows: the
// finished colour behind the button is compared with that of its own grey kind. Colours an app chose stay.
static UIButtonConfiguration *Grey(UIButtonConfiguration *c, BOOL danger) {
    if (!c || danger || !ControlsOn() || !NSThread.isMainThread || c.baseForegroundColor || c.baseBackgroundColor || c.background.customView || c.background.image) return c;
    static UIButton *probe; static CGFloat grey[4]; static BOOL known;
    BOOL (^fill)(UIButtonConfiguration *, CGFloat *) = ^BOOL(UIButtonConfiguration *k, CGFloat *q) {
        UIColor *b = [k updatedConfigurationForButton:probe].background.backgroundColor;
        return b && [[b resolvedColorWithTraitCollection:probe.traitCollection] getRed:q green:q + 1 blue:q + 2 alpha:q + 3];
    };
    if (!probe) { probe = [UIButton new]; probe.overrideUserInterfaceStyle = UIUserInterfaceStyleLight; probe.tintColor = UIColor.magentaColor; known = fill([UIButtonConfiguration grayButtonConfiguration], grey); }
    CGFloat q[4];
    if (!known || !fill(c, q)) return c;
    for (int i = 0; i < 4; i++) if (fabs(q[i] - grey[i]) > .02) return c;
    UIButtonConfiguration *n = [c copy];
    n.baseForegroundColor = UIColor.labelColor;
    return n;
}

%group Buttons
%hook UIButton
- (void)setConfiguration:(UIButtonConfiguration *)c {
    UIButtonConfiguration *n = c;
    @try { n = Grey(Capsule(c), self.role == UIButtonRoleDestructive); } @catch (NSException *e) { n = c; }
    %orig(n);
}
+ (instancetype)buttonWithConfiguration:(UIButtonConfiguration *)c primaryAction:(UIAction *)a {
    UIButtonConfiguration *n = c;
    @try { n = Grey(Capsule(c), (a.attributes & UIMenuElementAttributesDestructive) != 0); } @catch (NSException *e) { n = c; }
    return %orig(n, a);
}
%end
%end

// A finger changes the switch deep inside iOS, without any of the calls above: looked at whenever
// something happened, just before the screen is drawn.
static void WatchSwitches(void) {
    CFRunLoopObserverRef o = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting, true, 1000004, ^(CFRunLoopObserverRef ob, CFRunLoopActivity a) {
        for (UISlider *s in gSliders.allObjects) if (s.window && s.isHighlighted + s.isTracking > 0 && Dressed(s)) Safe(^{ FinishSlider(s, s, 4); });
        if (!gSwitches.count) return;
        for (UISwitch *s in gSwitches.allObjects) {
            RGSwitchFace *f = Face(s);
            if (f && s.window && f.on != s.isOn) Safe(^{ ShowSwitch(s, YES); });
        }
    });
    CFRunLoopAddObserver(CFRunLoopGetMain(), o, kCFRunLoopCommonModes);
    CFRelease(o);
}

// ---------------------------------------------------------- keypad ---

// Phone app keypad: 12 circular buttons (PHHandsetDialerNumberPadButton) each containing a UIView
// circle at {12,9} 78×78 r39 with white bg at alpha 0.20 in dark mode.
// The circle's view alpha is 0.20, so layer.borderWidth on it is invisible.
// Fix: add a separate UIView on top of the button with its own full alpha for the border.

@interface PHBottomBarButton : UIView
@end

static char kKeyBorderKey;

static UIView *KeypadCircle(UIView *v) {
    for (UIView *sub in v.subviews)
        if (sub.layer.cornerRadius > 10 && sub.bounds.size.width > 50) return sub;
    return nil;
}

static void KeypadLayout(UIView *self) {
    UIView *circle = KeypadCircle(self);
    if (!circle) return;
    UIView *ring = objc_getAssociatedObject(self, &kKeyBorderKey);
    if (!RG.enabled || !RG.appOn || !RG.borderTheme) {
        if (ring) ring.hidden = YES;
        return;
    }
    if (!ring) {
        ring = [[UIView alloc] init];
        ring.userInteractionEnabled = NO;
        ring.backgroundColor = [UIColor clearColor];
        [self addSubview:ring];
        objc_setAssociatedObject(self, &kKeyBorderKey, ring, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    ring.hidden = NO;
    ring.frame = circle.frame;
    ring.layer.cornerRadius = circle.layer.cornerRadius;
    BOOL dark = RGIsDark(self);
    CGFloat bw = RGBorderWidth();
    CGColorRef bc = [UIColor colorWithWhite:dark ? 1 : 0 alpha:1].CGColor;
    if (ring.layer.borderWidth != bw) ring.layer.borderWidth = bw;
    if (!CGColorEqualToColor(ring.layer.borderColor, bc)) ring.layer.borderColor = bc;
}

%group Keypad
%hook PHHandsetDialerNumberPadButton
- (void)layoutSubviews {
    %orig;
    @try { KeypadLayout((UIView *)self); } @catch (NSException *e) {}
}
- (void)didMoveToWindow {
    %orig;
    @try { KeypadLayout((UIView *)self); } @catch (NSException *e) {}
}
- (void)traitCollectionDidChange:(UITraitCollection *)prev {
    %orig;
    @try { KeypadLayout((UIView *)self); } @catch (NSException *e) {}
}
%end

// Green call button (PHBottomBarButton) — same border, but it already has alpha 1.0
// so we can set layer.borderWidth directly (r39, green bg).
%hook PHBottomBarButton
- (void)layoutSubviews {
    %orig;
    @try {
        // Save original bg color so we can restore when theme off
        static char kOrigBG;
        if (!objc_getAssociatedObject(self, &kOrigBG) && self.backgroundColor)
            objc_setAssociatedObject(self, &kOrigBG, self.backgroundColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!RG.enabled || !RG.appOn || !RG.borderTheme) {
            if (self.layer.borderWidth > 0) self.layer.borderWidth = 0;
            UIColor *orig = objc_getAssociatedObject(self, &kOrigBG);
            if (orig) self.backgroundColor = orig;
            return;
        }
        if (self.layer.cornerRadius < 10) return;
        BOOL dark = RGIsDark((UIView *)self);
        CGFloat bw = RGBorderWidth();
        CGColorRef bc = [UIColor colorWithWhite:dark ? 1 : 0 alpha:1].CGColor;
        if (self.layer.borderWidth != bw) self.layer.borderWidth = bw;
        if (!CGColorEqualToColor(self.layer.borderColor, bc)) self.layer.borderColor = bc;
        // Keypad blue call button: rgb(92,185,255)
        UIColor *keyBlue = [UIColor colorWithRed:92/255.0 green:185/255.0 blue:255/255.0 alpha:1];
        self.backgroundColor = keyBlue;
    } @catch (NSException *e) {}
}
%end
%end

// Called while the app is loading: nothing here may ask UIKit anything.
void RGStartControls(void) {
    %init(Switches);
    %init(SwitchRows);
    %init(Sliders);
    %init(Buttons);
    if (NSClassFromString(@"PSSegmentableSlider")) %init(SettingsSliders);

    // Phone keypad borders (Logos hook — the class exists only in the Phone app)
    if (NSClassFromString(@"PHHandsetDialerNumberPadButton")) %init(Keypad);

    WatchSwitches();
}

// For the diagnostics.
NSString *RGDescribeSlider(UISlider *s) {
    CGRect b = s.bounds, t = [s trackRectForBounds:b], k = [s thumbRectForBounds:b trackRect:t value:s.value];
    UIImage *i = [s thumbImageForState:UIControlStateNormal];
    BOOL (^own)(SEL) = ^BOOL(SEL m) { return class_getMethodImplementation(object_getClass(s), m) != class_getMethodImplementation(UISlider.class, m); };
    return [NSString stringWithFormat:@"on %d plain %d dressed %d refused %d pressed picture %d knob picture %@ track pictures %d/%d track {%.1f %.1f %.1f %.1f} knob {%.1f %.1f %.1f %.1f} own track %d own knob %d\n",
        ControlsOn(), Plain(s), Dressed(s), objc_getAssociatedObject(s, &kNoKey) != nil, Ours([s thumbImageForState:UIControlStateHighlighted]), i ? NSStringFromCGSize(i.size) : @"none",
        [s minimumTrackImageForState:UIControlStateNormal] != nil, [s maximumTrackImageForState:UIControlStateNormal] != nil,
        t.origin.x, t.origin.y, t.size.width, t.size.height, k.origin.x, k.origin.y, k.size.width, k.size.height, own(@selector(trackRectForBounds:)), own(@selector(thumbRectForBounds:trackRect:value:))];
}

void RGRefreshControls(UIView *v) {
    if ([v isKindOfClass:UISwitch.class]) ShowSwitch((UISwitch *)v, NO);
    else if ([v isKindOfClass:UISlider.class]) ShowSlider((UISlider *)v);
}
