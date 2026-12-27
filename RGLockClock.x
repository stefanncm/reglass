// The clock of the Lock Screen in glass, as on iOS 27: the wallpaper seen softly through the digits, a white
// (or the chosen colour) over it as strong as the slider says, and a light edge. iOS's own digits stay where
// they are, only out of sight; text, font and place are read from them. Nothing here takes a touch.
#import "RGShared.h"
#import <dlfcn.h>
#import <objc/runtime.h>
#import <objc/message.h>

#define TRY(...) @try { __VA_ARGS__; } @catch (NSException *e) { sFailed = [NSString stringWithFormat:@"%@ %@", e.name, e.reason]; }

static NSString *sFailed, *sHooks = @"", *sLast = @"-";
static NSHashTable<UIView *> *sTimes;   // CSProminentTimeView
static long long sAwake = LLONG_MIN;    // the backlight as it is while the phone is used
static char kClock;

static id Of(id o, NSString *key) { @try { return [o valueForKey:key]; } @catch (NSException *e) { return nil; } }

static long long Backlight(UITraitCollection *t) {
    SEL s = NSSelectorFromString(@"_backlightLuminance");
    return [t respondsToSelector:s] ? ((long long (*)(id, SEL))objc_msgSend)(t, s) : LLONG_MIN;
}
// The always-on display: the same digits, but dim and without the glass.
// The brightest state seen so far is the phone in use; unspecified (-1) never counts as dim.
static BOOL Dim(UIView *v) {
    long long now = Backlight(v.traitCollection);
    if (now > sAwake) sAwake = now;
    return now >= 0 && now < sAwake;
}

@interface RGClock : UIView
@property (nonatomic, weak) UIView *time;
@property (nonatomic, copy) NSString *drawn;
@property (nonatomic) BOOL dim;
@end

static void Clock(UIView *time);

@implementation RGClock { UIView *_blur; CALayer *_shape; UIImageView *_fill, *_edge; }

- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        self.userInteractionEnabled = NO;
        self.accessibilityElementsHidden = YES;
        _blur = RGBlurView(5);
        if (_blur) { _shape = [CALayer layer]; _blur.layer.mask = _shape; [self addSubview:_blur]; }
        _fill = [UIImageView new]; _edge = [UIImageView new];
        [self addSubview:_fill]; [self addSubview:_edge];
    }
    return self;
}
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e { return nil; }
- (void)traitCollectionDidChange:(UITraitCollection *)old {
    [super traitCollectionDidChange:old];
    if (Backlight(old) != Backlight(self.traitCollection) && self.time) Clock(self.time);
}

#define kRoom 14   // around the label, for the edge

static UIImage *Draw(CGSize z, void (^b)(CGContextRef c, CGRect r)) {
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat];
    f.opaque = NO; f.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:z format:f] imageWithActions:^(UIGraphicsImageRendererContext *x) { b(x.CGContext, (CGRect){ CGPointZero, z }); }];
}

- (void)showLabel:(UILabel *)l colour:(UIColor *)colour dim:(BOOL)dim {
    CGSize z = CGSizeMake(l.bounds.size.width + 2 * kRoom, l.bounds.size.height + 2 * kRoom);
    float s = RG.clockGlass;
    NSString *is = [NSString stringWithFormat:@"%@|%@|%.1f|%.1f|%.2f|%.2f", l.text, l.font, z.width, z.height, s, RG.highlights];
    if (![is isEqualToString:self.drawn]) {
        self.drawn = is;
        // iOS's own label draws, so spacing and figures are the same.
        UILabel *mine = [[UILabel alloc] initWithFrame:(CGRect){ CGPointZero, l.bounds.size }];
        mine.font = l.font;
        mine.textAlignment = l.textAlignment;
        mine.numberOfLines = l.numberOfLines;
        mine.lineBreakMode = l.lineBreakMode;
        mine.adjustsFontSizeToFitWidth = l.adjustsFontSizeToFitWidth;
        mine.minimumScaleFactor = l.minimumScaleFactor;
        mine.baselineAdjustment = l.baselineAdjustment;
        if (l.attributedText.length) {
            NSMutableAttributedString *t = [l.attributedText mutableCopy];
            NSRange all = NSMakeRange(0, t.length);
            [t addAttribute:NSForegroundColorAttributeName value:UIColor.whiteColor range:all];
            [t removeAttribute:NSShadowAttributeName range:all];
            mine.attributedText = t;
        } else { mine.text = l.text; mine.textColor = UIColor.whiteColor; }
        UIImage *shape = Draw(z, ^(CGContextRef c, CGRect r) { CGContextTranslateCTM(c, kRoom, kRoom); [mine drawTextInRect:mine.bounds]; });
        UIImage *around = Draw(z, ^(CGContextRef c, CGRect r) { CGContextSetFillColorWithColor(c, UIColor.whiteColor.CGColor); CGContextFillRect(c, r); [shape drawInRect:r blendMode:kCGBlendModeDestinationOut alpha:1]; });
        // What falls from the surroundings into the digits: a shade from above, light from below, a thin line.
        UIImage *(^inner)(CGSize, CGFloat, UIColor *, int) = ^(CGSize off, CGFloat blur, UIColor *with, int times) {
            return Draw(z, ^(CGContextRef c, CGRect r) {
                CGContextSetShadowWithColor(c, off, blur, with.CGColor);
                for (int i = 0; i < times; i++) [around drawInRect:r];
                CGContextSetShadowWithColor(c, CGSizeZero, 0, NULL);
                [shape drawInRect:r blendMode:kCGBlendModeDestinationIn alpha:1];
            });
        };
        CGFloat line = MIN(RG.highlights / .7f, 1.2f), soft = 1 - .45 * s;
        UIImage *shade = inner(CGSizeMake(1.5, 3.5), 9, [UIColor colorWithWhite:0 alpha:.34 * soft], 1);
        UIImage *light = inner(CGSizeMake(-1, -2.5), 6, [UIColor colorWithWhite:1 alpha:.55], 1);
        UIImage *rim = inner(CGSizeZero, 1.4, UIColor.whiteColor, 2);
        UIImage *edge = Draw(z, ^(CGContextRef c, CGRect r) {
            CGContextSetShadowWithColor(c, CGSizeZero, 1.2, [UIColor colorWithWhite:0 alpha:.4].CGColor);   // a hair of dark outside
            [shape drawInRect:r];
            CGContextSetShadowWithColor(c, CGSizeZero, 0, NULL);
            [shape drawInRect:r blendMode:kCGBlendModeDestinationOut alpha:1];
            [shade drawInRect:r]; [light drawInRect:r blendMode:kCGBlendModeNormal alpha:.8 * line]; [rim drawInRect:r blendMode:kCGBlendModeNormal alpha:.75 * line];
        });
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        _shape.contents = (id)shape.CGImage; _shape.contentsScale = shape.scale;
        _fill.image = [shape imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        _edge.image = edge;
        [CATransaction commit];
    }
    if (![_fill.tintColor isEqual:colour]) _fill.tintColor = colour;
    CGFloat a = (_blur && !UIAccessibilityIsReduceTransparencyEnabled() ? .10 : .30) + (_blur ? .88 : .68) * s;
    a = dim ? .55 : MIN(a, 1);
    void (^show)(void) = ^{ self->_fill.alpha = a; self->_blur.alpha = dim ? 0 : 1; self->_edge.alpha = dim ? 0 : 1; };
    if (dim != self.dim && !self.hidden) {   // together with the light of the screen
        self.dim = dim;
        [UIView setAnimationsEnabled:YES];
        [UIView animateWithDuration:.35 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionOverrideInheritedDuration animations:show completion:nil];
        [UIView setAnimationsEnabled:NO];   // as performWithoutAnimation: around this had it
    } else if (fabs(_fill.alpha - a) > .005) show();
    CGRect b = { CGPointZero, z };
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    for (UIView *v in self.subviews) if (!CGRectEqualToRect(v.frame, b)) v.frame = b;
    if (!CGRectEqualToRect(_shape.frame, b)) _shape.frame = b;
    [CATransaction commit];
}
@end

static void Off(UIView *v, BOOL y) {   // out of sight, whatever iOS does with its alpha
    if (y && !v.layer.mask) { CALayer *m = [CALayer layer]; m.name = @"RGHide"; v.layer.mask = m; }
    else if (!y && [v.layer.mask.name isEqualToString:@"RGHide"]) v.layer.mask = nil;
}

static void Clock(UIView *time) {
    TRY({
        UILabel *l = Of(time, @"textLabel");
        if (![l isKindOfClass:UILabel.class]) { l = nil; for (UIView *k in time.subviews) if ([k isKindOfClass:UILabel.class]) l = (UILabel *)k; }
        RGClock *g = objc_getAssociatedObject(time, &kClock);
        UIView *screen = time.superview, *part = time;   // part: what of the display view the time is in
        while (screen && ![NSStringFromClass(screen.class) isEqualToString:@"CSProminentDisplayView"]) { part = screen; screen = screen.superview; }
        BOOL on = RG.enabled && RG.lockClock && l && screen && time.window && l.text.length && l.bounds.size.width > 40 && l.bounds.size.height > 30 && l.bounds.size.height < 600;
        if (!on) {
            if (l) Off(l, NO);
            if (g) g.hidden = YES;
            return;
        }
        BOOL dim = Dim(screen);
        if (!g) {
            RGGuardHomePart();
            g = [[RGClock alloc] initWithFrame:CGRectZero];
            g.time = time;
            objc_setAssociatedObject(time, &kClock, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        UIView *vibrant = part; UIColor *colour = Of(Of(vibrant, @"configuration"), @"color");
        if (![colour isKindOfClass:UIColor.class]) colour = UIColor.whiteColor;
        CGFloat w = 0; CGFloat alpha = 1;
        if (![colour getWhite:&w alpha:&alpha] && ![colour getRed:&w green:&w blue:&w alpha:&alpha]) colour = UIColor.whiteColor;
        if (alpha < .99) colour = [colour colorWithAlphaComponent:1];
        [UIView performWithoutAnimation:^{
            if (g.superview != screen) [screen insertSubview:g aboveSubview:part];
            [g showLabel:l colour:colour dim:dim];
            CGRect r = CGRectInset([l convertRect:l.bounds toView:screen], -kRoom, -kRoom);
            if (!CGRectEqualToRect(g.frame, r)) g.frame = r;
            if (fabs(g.alpha - part.alpha) > .01) g.alpha = part.alpha;
            g.hidden = part.hidden;
            Off(l, YES);
        }];
        sLast = [NSString stringWithFormat:@"%@ %.1f in %@, colour %@ effect %@, dim %d light %lld/%lld", l.font.fontName, l.font.pointSize, NSStringFromCGRect(g.frame), colour, Of(Of(vibrant, @"configuration"), @"effectType"), dim, Backlight(screen.traitCollection), sAwake];
    });
}

static BOOL After(NSString *name, NSString *method, void (^after)(id)) {   // see RGHomeGlass.x
    Class c = NSClassFromString(name); SEL s = NSSelectorFromString(method);
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    if (!m || method_getNumberOfArguments(m) != 2) return NO;
    BOOL own = m != class_getInstanceMethod(class_getSuperclass(c), s);
    void (*before)(id, SEL) = (void *)(own ? method_getImplementation(m) : class_getMethodImplementation(class_getSuperclass(c), s));
    IMP now = imp_implementationWithBlock(^(id me) { before(me, s); @try { after(me); } @catch (NSException *e) {} });
    if (own) { method_setImplementation(m, now); return YES; }
    return class_addMethod(c, s, now, method_getTypeEncoding(m));
}

// The same for a setter with one object.
static BOOL AfterSet(NSString *name, NSString *method, void (^after)(id)) {
    Class c = NSClassFromString(name); SEL s = NSSelectorFromString(method);
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    if (!m || method_getNumberOfArguments(m) != 3) return NO;
    BOOL own = m != class_getInstanceMethod(class_getSuperclass(c), s);
    void (*before)(id, SEL, id) = (void *)(own ? method_getImplementation(m) : class_getMethodImplementation(class_getSuperclass(c), s));
    IMP now = imp_implementationWithBlock(^(id me, id x) { before(me, s, x); @try { after(me); } @catch (NSException *e) {} });
    if (own) { method_setImplementation(m, now); return YES; }
    return class_addMethod(c, s, now, method_getTypeEncoding(m));
}

void RGRefreshLockClock(void) { for (UIView *t in sTimes.allObjects) Clock(t); }

void RGStartLockClock(void) {
    if (!RG.lockClock) return;   // a respring brings it in
    if (!NSClassFromString(@"CSProminentTimeView")) dlopen("/System/Library/PrivateFrameworks/CoverSheetKit.framework/CoverSheetKit", RTLD_LAZY);
    sTimes = [NSHashTable weakObjectsHashTable];
    NSString *time = @"CSProminentTimeView";
    for (NSString *m in @[ @"layoutSubviews", @"didMoveToWindow", @"_updateTimeString" ])
        if (After(time, m, ^(UIView *t) { [sTimes addObject:t]; Clock(t); })) sHooks = [sHooks stringByAppendingFormat:@"%@ ", m];
    if (After(@"CSProminentDisplayView", @"layoutSubviews", ^(UIView *d) { for (UIView *t in sTimes.allObjects) if ([t isDescendantOfView:d]) Clock(t); })) sHooks = [sHooks stringByAppendingString:@"display"];
    // A new minute, font or colour doesn't always bring a layout with it.
    for (NSString *m in @[ @"setDate:", @"setOverrideString:", @"setPrimaryFont:", @"setPrimaryTextColor:" ])
        if (AfterSet(time, m, ^(UIView *t) { Clock(t); })) sHooks = [sHooks stringByAppendingFormat:@" %@", m];
    void (^label)(id) = ^(UIView *l) { UIView *t = l.superview; if (t && [sTimes containsObject:t]) Clock(t); };
    for (NSString *m in @[ @"setText:", @"setAttributedText:", @"setFont:" ])
        if (AfterSet(@"_UIAnimatingLabel", m, label)) sHooks = [sHooks stringByAppendingFormat:@" %@", m];
}

NSString *RGLockClockNote(void) { return [NSString stringWithFormat:@"clock %d %.2f hooks %@ times %d %@ error %@", RG.lockClock, RG.clockGlass, sHooks, (int)sTimes.count, sLast, sFailed]; }
