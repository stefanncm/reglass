// Control Center and notifications, in SpringBoard. iOS's own materials stay: they fade, shrink and take
// touches as before. Each gets one pane inside it that brings its colour to what iOS 27 shows (measured on
// an iPhone SE 3: tiles 100 + .62 x background, which is itself dimmed to about half, cards about half as bright as on iOS 17) and a light edge.
// The rounding of the modules comes from GlassKit 27.
#import "RGShared.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>

@interface MTMaterialView : UIView
@property (nonatomic) double weighting;
@end
@interface CCUIRoundButton : UIControl
@end
@interface SBDockView : UIView
@end
@interface SBFloatyFolderView : UIView
@end
@interface CCUIButtonModuleView : UIControl
@end
@interface CCUIContentModuleContentContainerView : UIView
@end
@interface _CCUIBaseSliderContentView : UIView
@end
@interface CCUIBaseSliderView : UIControl
@end
@interface CCUISteppedSliderView : CCUIBaseSliderView
@end
@interface CCUIContinuousSliderView : CCUIBaseSliderView
@end

#define TRY(x) @try { x; } @catch (NSException *e) {}
// Notifications are the same glass as the Dock, whatever Liquid Glass says: the Dock's own material lies under
// the card and iOS's goes (0.2.56 kept it, and it covered nearly all of Liquid Glass). Their own slider only
// takes away from that: at its right end nothing, at its left a quarter of the black and half the material stay.
static double Glass(void) { return .30 + .70 * RG.glass; }
static double NoteThin(void) { return Glass() * (.5 + .5 * RG.noteGlass); }
static float NoteShade(void) { return .25f + .75f * RG.noteGlass; }

static BOOL CCOn(void)    { return RG.enabled && RG.controlCenter; }
static BOOL NotesOn(void) { return RG.enabled && RG.notifications; }

static BOOL Owns(NSString *cls, NSString *sel, unsigned args) {
    Class c = NSClassFromString(cls); SEL s = NSSelectorFromString(sel);
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    return m && m != class_getInstanceMethod(class_getSuperclass(c), s) && method_getNumberOfArguments(m) == args + 2;
}

// --------------------------------------------------------------- the pane ---

typedef NS_ENUM(int, RGPart) { RGPartNone, RGPartModule, RGPartNote, RGPartBack, RGPartDock, RGPartPill, RGPartIcon, RGPartFolder, RGPartSearch, RGPartPod, RGPartWidget, RGPartName, RGPartPlate, RGPartButton, RGPartStack, RGPartCount };

// Its shape is being animated.
static BOOL Moving(CALayer *l) {
    for (int i = 0; l && i < 6; i++, l = l.superlayer)
        for (NSString *k in l.animationKeys)
            if ([k hasPrefix:@"bounds"] || [k hasPrefix:@"cornerRadius"]) return YES;
    return NO;
}

static void Untouchable(CALayer *l) {
    SEL s = NSSelectorFromString(@"setAllowsHitTesting:");
    if ([l respondsToSelector:s]) ((void (*)(id, SEL, BOOL))objc_msgSend)(l, s, NO);
}

@interface RGPane : UIView
@property (nonatomic) RGPart part;
@property (nonatomic) BOOL low;      // of a card behind another one: without the edge
@property (nonatomic, weak) UIView *owner;   // the material it belongs to; it may sit in the Dock's material under that
- (void)round:(CGFloat)r;
- (void)colour;
@end

// The Lock Screen may use dark cards in light mode: what iOS chose for the material counts.
static BOOL DarkMaterial(UIView *m) {
    SEL s = NSSelectorFromString(@"recipeName");
    NSString *n = [m respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(m, s) : nil;
    return ([n isKindOfClass:NSString.class] && [n containsString:@"Dark"]) || RGIsDark(m);
}
static BOOL DarkUnder(UIView *pane) { return pane.superview ? DarkMaterial(pane.superview) : RGIsDark(pane); }

// The edge: a gradient seen through the border of its mask, which has exactly the rounding iOS gives the
// material. All of it views, not bare layers: when iOS animates a module opening, they go along.
@interface RGRim : UIView
@end
@implementation RGRim
+ (Class)layerClass { return CAGradientLayer.class; }
- (void)setFrame:(CGRect)f { [super setFrame:f]; self.maskView.frame = self.bounds; }
- (void)setBounds:(CGRect)b { [super setBounds:b]; self.maskView.frame = self.bounds; }
@end

static Class sTile;
static CGFloat RadiusOf(UIView *v);

static UIView *ModuleBorderHost(UIView *owner) {
    if (!owner) return nil;
    if ([owner.accessibilityIdentifier isEqualToString:@"reglass.tile"]) return owner;
    UIView *parent = owner.superview;
    if (parent && fabs(owner.bounds.size.width - parent.bounds.size.width) < 2 &&
        fabs(owner.bounds.size.height - parent.bounds.size.height) < 2) return parent;
    return owner;
}

static UIView *ModuleBorderView(UIView *owner, BOOL create) {
    static char key;
    UIView *host = ModuleBorderHost(owner);
    if (!host) return nil;
    UIView *border = objc_getAssociatedObject(host, &key);
    if (!border && create) {
        border = [UIView new];
        border.backgroundColor = UIColor.clearColor;
        border.userInteractionEnabled = NO;
        border.accessibilityElementsHidden = YES;
        border.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        border.layer.cornerCurve = kCACornerCurveContinuous;
        objc_setAssociatedObject(host, &key, border, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return border;
}

static void UpdateModuleBorder(UIView *owner, CGFloat radius, BOOL enabled, CGFloat alpha) {
    UIView *border = ModuleBorderView(owner, enabled);
    if (!border) return;
    border.hidden = !enabled;
    if (!enabled) return;
    UIView *host = ModuleBorderHost(owner);
    CGFloat actualRadius = RadiusOf(host);
    if (actualRadius > 0) radius = actualRadius;
    radius = MIN(radius, MIN(host.bounds.size.width, host.bounds.size.height) / 2);
    if (border.superview != host) [host addSubview:border];
    else [host bringSubviewToFront:border];
    border.frame = host.bounds;
    border.alpha = alpha;
    border.layer.cornerRadius = radius;
    border.layer.borderWidth = RGBorderWidth();
    border.layer.borderColor = RGBorderColor(RGSystemDark()).CGColor;
}

@implementation RGPane { RGRim *_rim; UIView *_soft, *_line; CGFloat _r; }

- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        UIViewAutoresizing both = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _soft = [[UIView alloc] initWithFrame:self.bounds]; _line = [[UIView alloc] initWithFrame:self.bounds];
        _soft.layer.borderColor = [UIColor colorWithWhite:0 alpha:.16].CGColor; _soft.layer.borderWidth = 2;
        _line.layer.borderColor = UIColor.blackColor.CGColor; _line.layer.borderWidth = .8;
        [_soft addSubview:_line];
        _rim = [[RGRim alloc] initWithFrame:self.bounds];
        _rim.maskView = _soft;
        // darken slider removed (0.3.63)
        [self addSubview:_rim];
        for (UIView *v in @[ self, _rim, _soft, _line ]) {
            v.userInteractionEnabled = NO;
            v.accessibilityElementsHidden = YES;
            v.autoresizingMask = both;
            v.layer.cornerCurve = kCACornerCurveContinuous;
            Untouchable(v.layer);
        }
    }
    return self;
}

- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e { return nil; }
- (void)didMoveToWindow { [super didMoveToWindow]; if (self.window) [self colour]; }

// White over the grey of a module, black over a dark notification and behind the modules.
- (void)colour {
    float g = RG.glass, white, alpha;
    // The theme: notifications take the flat button background (white 0.11), the border stands in for the highlight.
    if (RG.borderTheme && (_part == RGPartNote || _part == RGPartStack || _part == RGPartSearch)) { BOOL dark = DarkUnder(self); self.backgroundColor = [UIColor colorWithWhite:dark ? .11f : .94f alpha:1]; [self setNeedsLayout]; return; }
    if (_part == RGPartModule) { white = 1; alpha = .46f + .12f * g; }
    // Reduce Transparency: iOS already draws Control Center's background solid, the same platter as the widgets
    // and the App Library. A 45% black over it only muddies it, so the tint is dropped and iOS's own shows.
    else if (_part == RGPartBack && UIAccessibilityIsReduceTransparencyEnabled()) { self.backgroundColor = UIColor.clearColor; [self setNeedsLayout]; return; }
    else if (_part == RGPartBack) { white = 0; alpha = .45f; }
    else if (_part == RGPartStack) {   // iOS's own material, see Stacked(). It doesn't know about the slider: as dark as the glass is there (0.3.12, slider at .45: 70 next to 47)
        white = 0; alpha = DarkUnder(self) ? MIN(MAX(.07f + .65f * (g - .1f), 0), .65f) * NoteShade() : 0;
    }
    else if (_part == RGPartWidget) { white = 1; alpha = 0; }   // a widget keeps its own look: only the edge
    else {   // measured on the SE and the 15 Pro: Dock .5, folder .35. A closed folder is like the
        // Dock; next to black, as on the SE among dark icons, was too dark among coloured ones (0.2.53)
        BOOL dark = DarkUnder(self);
        white = !dark;
        alpha = _part == RGPartIcon ? (dark ? .36f : .08f) + .25f * g : _part == RGPartFolder ? (dark ? .40f : .08f) + .25f * g : (dark ? .42f : .10f) + .25f * g;
        if (_part == RGPartNote) alpha *= NoteShade();
    }
    self.backgroundColor = (_part == RGPartIcon ? RGIconFolderColour() : _part == RGPartPlate ? RGIconWidgetColour() : nil) ?: [UIColor colorWithWhite:white alpha:alpha];
    [self setNeedsLayout];
}

- (void)traitCollectionDidChange:(UITraitCollection *)old {
    [super traitCollectionDidChange:old];
    if (old.userInterfaceStyle != self.traitCollection.userInterfaceStyle) [self colour];
}

- (void)round:(CGFloat)r {
    if (fabs(r - _r) < .1) return;
    _r = r;
    self.layer.cornerRadius = _soft.layer.cornerRadius = _line.layer.cornerRadius = r;   // follows iOS's animation when set inside one
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    // darken slider removed (0.3.63)
    _rim.hidden = _low || _part == RGPartBack || _part == RGPartPlate || _r < 6 || b.size.height < 20;
    if (_rim.hidden) return;
    CGFloat r = MIN(_r, MIN(b.size.width, b.size.height) / 2), q = r / b.size.height;
    if (_part == RGPartModule) { [self moduleEdge:r]; return; }
    if (RG.borderTheme) { [self themeEdge:r]; return; }   // the iOS 27 theme: one solid border all around, notifications and the rest
    // Bright at the top and bottom, almost nothing along the sides.
    float s = (float)MIN(RG.highlights / .7f, 1.2f) * (_part == RGPartNote || _part == RGPartStack ? .32f + .18f * (1 - RG.noteGlass) : _part == RGPartIcon ? .28f : _part >= RGPartDock ? .32f : 1);
    id (^w)(float) = ^id(float a) { return (__bridge id)[UIColor colorWithWhite:1 alpha:MIN(a * s, 1)].CGColor; };
    CAGradientLayer *g = (CAGradientLayer *)_rim.layer;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    g.colors = @[ w(.98), w(.55), w(.28), w(.16), w(.16), w(.26), w(.5), w(.85) ];
    g.locations = @[ @0, @(q * .14), @(q * .5), @(q), @(1 - q), @(1 - q * .5), @(1 - q * .14), @1 ];
    [CATransaction commit];
}

// The controls of Control Center, measured on a 16 Pro Max with iOS 27: the same thin line all around, half a point, and nothing under it.
// (Until 0.3.33 a line of a point, strong only at the top and bottom, with a soft light under it.)
- (void)moduleEdge:(CGFloat)r {
    id c = RG.borderTheme ? (__bridge id)RGBorderColor(RGSystemDark()).CGColor : (__bridge id)[UIColor colorWithWhite:1 alpha:MIN(.82f * (float)MIN(RG.highlights / .7f, 1.2f), 1)].CGColor;
    UpdateModuleBorder(self.owner, r, RG.borderTheme, self.alpha);
    CGFloat bw = RG.borderTheme ? 0 : .5;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    _soft.layer.borderWidth = 0; _line.layer.borderWidth = bw;
    CAGradientLayer *g = (CAGradientLayer *)_rim.layer; g.colors = @[ c, c ]; g.locations = @[ @0, @1 ];
    [CATransaction commit];
}

// The theme: the same solid border on notifications and the rest, in place of the bright top-and-bottom edge.
- (void)themeEdge:(CGFloat)r {
    id c = (__bridge id)RGBorderColor(RGSystemDark()).CGColor;
    CGFloat bw = RGBorderWidth();
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    _soft.layer.borderWidth = 0; _line.layer.borderWidth = bw;
    CAGradientLayer *g = (CAGradientLayer *)_rim.layer; g.colors = @[ c, c ]; g.locations = @[ @0, @1 ];
    [CATransaction commit];
}
@end

// How much of iOS's own material stays, and the blur under a thinned one. On iOS 27 the Dock is hardly
// blurred at all; an open folder keeps its material and only gets darker.
static UIView *DockMaterial(void) {
    Class c = NSClassFromString(@"MTMaterialView"); SEL make = NSSelectorFromString(@"materialViewWithRecipe:"), name = NSSelectorFromString(@"recipeName");
    if (![c respondsToSelector:make] || ![c instancesRespondToSelector:@selector(weighting)]) return nil;
    UIView *v = ((id (*)(Class, SEL, long long))objc_msgSend)(c, make, 19);
    NSString *n = [v respondsToSelector:name] ? ((id (*)(id, SEL))objc_msgSend)(v, name) : nil;
    return [n isKindOfClass:NSString.class] && ![n containsString:@"dock"] ? nil : v;   // another number in another iOS
}
static BOOL HasDock(void) {
    static int has = -1;
    if (has < 0) has = DockMaterial() != nil;
    return has && !UIAccessibilityIsReduceTransparencyEnabled();
}
// Notifications, and widgets whose background is iOS's: the Dock's material takes the place of theirs.
static BOOL OnDock(RGPart p) { return p == RGPartNote || p == RGPartPlate || p == RGPartButton; }
static double DockThin(RGPart p) { return p == RGPartNote ? NoteThin() : Glass(); }
static double ThinOf(RGPart p) { return OnDock(p) ? (HasDock() ? 0 : DockThin(p)) : p == RGPartDock || p == RGPartPill || p == RGPartIcon || p == RGPartSearch ? Glass() : 1; }
// None under a closed folder: iOS fades its background on its own while the folder opens. The clearer a
// notification, the more blur, or its text gets lost.
static float BlurOf(RGPart p) { return p == RGPartNote ? 3 + roundf(5 * (1 - RG.noteGlass)) : p == RGPartIcon ? 0 : 3; }

static NSHashTable *sPanes;
static char kPane, kPart, kClip, kWeight, kBlur, kDock, kOurs;
static BOOL sMine;   // Reglass itself sets the strength of a material

// What lies under a material fades with it.
static void Below(UIView *m, CGFloat a) {
    for (int i = 0; i < 2; i++) { UIView *b = objc_getAssociatedObject(m, i ? &kDock : &kBlur); if (b && fabs(b.alpha - a) > .01) b.alpha = a; }
}

static RGPane *PaneOf(UIView *m) { return objc_getAssociatedObject(m, &kPane); }

// ------------------------------------------------------- which material is it ---

static UIView *TileOf(UIView *v) {
    if (!sTile) return nil;
    for (UIView *s = v.superview; s; s = s.superview) if ([s isKindOfClass:sTile]) return s;
    return nil;
}

static BOOL Same(CGSize a, CGSize b) { return fabs(a.width - b.width) < 2 && fabs(a.height - b.height) < 2; }

static BOOL Flag(id o, NSString *getter) { SEL s = NSSelectorFromString(getter); return [o respondsToSelector:s] && ((BOOL (*)(id, SEL))objc_msgSend)(o, s); }
static long long Recipe(id m) { SEL s = NSSelectorFromString(@"recipe"); return [m respondsToSelector:s] ? ((long long (*)(id, SEL))objc_msgSend)(m, s) : -1; }

// Behind a widget that has no background of its own (batteries, contacts).
static char kZoom;   // the copy of a widget that grows into its app and back
static BOOL InStack(UIView *m) {
    UIView *s = m.superview;
    for (UIView *u = s; u; u = u.superview) if (objc_getAssociatedObject(u, &kZoom)) return YES;
    for (int i = 0; s && i < 2; i++, s = s.superview) if ([NSStringFromClass(s.nextResponder.class) isEqualToString:@"SBHWidgetStackViewController"]) return YES;
    return NO;
}

static RGPart PartOf(UIView *m) {
    NSNumber *known = objc_getAssociatedObject(m, &kPart);
    if (known) return (RGPart)known.intValue;
    if (objc_getAssociatedObject(m, &kOurs)) return RGPartNone;   // the Dock's material under a notification
    RGPart p = RGPartNone;
    long long recipe = Recipe(m);
    if (!Flag(m, @"isCaptureOnly")) {
        NSString *up = NSStringFromClass(m.superview.class);
        SEL s = NSSelectorFromString(@"recipeName");
        NSString *name = [m respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(m, s) : nil;
        if (recipe == 4 && TileOf(m)) p = RGPartModule;
        else if ([name isKindOfClass:NSString.class] && [name isEqualToString:@"modulesBackground"]) p = RGPartBack;
        else if ([up isEqualToString:@"NCToggleControl"]) p = RGPartNote;
        else if ([up isEqualToString:@"SBDockView"]) p = RGPartDock;
        else if (recipe == 19 && ([up isEqualToString:@"_UIPageControlContentView"] || [up isEqualToString:@"SBHSearchPillView"])) p = RGPartPill;
        else if ([up isEqualToString:@"SBHSearchTextField"]) p = RGPartSearch;
        else if ([up isEqualToString:@"SBFolderIconImageView"]) p = RGPartIcon;
        else if ([up isEqualToString:@"SBFolderBackgroundView"]) p = RGPartFolder;
        else if (InStack(m)) p = RGPartPlate;
        else if ([up hasPrefix:@"NC"] && [up hasSuffix:@"SummaryPlatterView"]) p = RGPartStack;   // "While in Do Not Disturb"
        else if ([up containsString:@"PLPlatterView"]) {
            for (UIView *s = m.superview.superview; s && p == RGPartNone; s = s.superview)
                if ([NSStringFromClass(s.class) containsString:@"NCNotificationShortLookView"]) p = RGPartNote;
        }
    }
    objc_setAssociatedObject(m, &kPart, @(p), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return p;
}

// Cards lying on each other. Through a card of glass the ones behind it are seen, and where they overlap it gets black (up
// to 0.3.9 there was a black strip under "While in Do Not Disturb"). iOS's own material shows only the wallpaper, whatever
// lies between, and has the same shade. So the cards behind stay as iOS has them, and the first one gets only the edge.
static UIView *DimmerIn(UIView *v, int depth) {   // iOS lays it over a card for as long as that is behind another
    static Class c; if (!c) c = NSClassFromString(@"NCNotificationListStackDimmingOverlayView");
    if (!c) return nil;
    for (UIView *k in v.subviews) if ([k isKindOfClass:c]) return k;
    if (depth > 0) for (UIView *k in v.subviews) { UIView *f = DimmerIn(k, depth - 1); if (f) return f; }
    return nil;
}
static BOOL Dimmed(UIView *d) { return d && !d.hidden && d.alpha > .02; }
static BOOL IsCard(UIView *v) { NSString *n = NSStringFromClass(v.class); return [n hasPrefix:@"NCNotificationList"] && [n hasSuffix:@"Cell"]; }
// Each app has a list of its own in the list of the Lock Screen, and at its lower end they lie on each other too.
static UIView *HomeOf(UIView *card) {
    UIView *l = card.superview, *u = l.superview;
    return l && u && [NSStringFromClass(l.class) isEqualToString:@"NCNotificationListView"] && u.class == l.class ? u : l;
}
static int Stacked(UIView *m) {   // 1: behind another one, 2: the first of several
    if (Dimmed(DimmerIn(m.superview, 0))) return 1;
    UIView *card = m.superview; for (int i = 0; card && !IsCard(card); i++, card = card.superview) if (i > 9) return 0;
    UIView *home = HomeOf(card);
    for (UIView *l in home == card.superview ? @[ home ] : home.subviews) if (!l.hidden)
        for (UIView *k in l.subviews) if (k != card && !k.hidden && k.alpha > .05 && IsCard(k) && Dimmed(DimmerIn(k, 6))) return 2;
    return 0;
}

// While such a stack opens or closes, the strength of the materials must not be changed inside iOS's animation, and no glass
// put under them: in 0.3.10 everything in the list was a black square for a second, the crosses too. So a card that gets
// free stays on iOS's own material, with the edge, until the list stands; what has to change changes at once.
static char kStack, kBusy;   // of a material: how it lay the last time; of a list: until when it moves
static int sOpened, sHeld;
static UIView *CardOf(UIView *m) { UIView *c = m.superview; for (int i = 0; c && !IsCard(c); i++, c = c.superview) if (i > 9) return nil; return c; }
static BOOL Busy(UIView *list) { return CACurrentMediaTime() < [objc_getAssociatedObject(list, &kBusy) doubleValue]; }
static void DressAll(UIView *v, int depth);
static void Opens(UIView *list) {
    if (!Busy(list)) { sOpened++; if (RGRecording) RGRec(@"stack opens, iOS's material stays"); }
    objc_setAssociatedObject(list, &kBusy, @(CACurrentMediaTime() + 1.3), OBJC_ASSOCIATION_RETAIN_NONATOMIC);   // measured: black for 1.05 s
    __weak UIView *l = list;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *v = l; if (!v || Busy(v)) return;   // moved again meanwhile
        if (RGRecording) RGRec(@"stack stands, glass");
        [UIView performWithoutAnimation:^{ TRY(DressAll(v, 10)); }];
    });
}
static int Lies(UIView *m) {   // as Stacked(), but 2 for as long as the list moves
    int k = Stacked(m); UIView *list = HomeOf(CardOf(m));
    if (!list) return k;
    int was = [objc_getAssociatedObject(m, &kStack) intValue];
    if (was != k) objc_setAssociatedObject(m, &kStack, @(k), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!k && was) Opens(list);
    if (!k && Busy(list)) { sHeld++; k = 2; }
    return k;
}

static CGFloat RadiusOf(UIView *v) {
    CGFloat r = v.layer.cornerRadius;
    UIView *s = v.superview;   // often a parent of the same size does the rounding
    for (int i = 0; r <= 0 && s && i < 3 && Same(s.bounds.size, v.bounds.size); i++, s = s.superview) r = s.layer.cornerRadius;
    return r;
}

// The word "Show less" is grey until iOS restyles it; its colour sits in the title's attributes, so
// the plain textColor alone does nothing. Only rewritten when it isn't white yet, so there is no loop.
static void WhiteLabel(UILabel *l) {
    if (![l isKindOfClass:UILabel.class]) return;
    if (![l.textColor isEqual:UIColor.whiteColor]) l.textColor = UIColor.whiteColor;
    NSAttributedString *a = l.attributedText;
    if (a.length) {
        UIColor *c = [a attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL];
        if (c && ![c isEqual:UIColor.whiteColor]) {
            NSMutableAttributedString *m = [a mutableCopy];
            [m addAttribute:NSForegroundColorAttributeName value:UIColor.whiteColor range:NSMakeRange(0, m.length)];
            l.attributedText = m;
        }
    }
}

// The cross next to "Notification Center" and the arrow and word of "Show less": white, not grey.
static void WhiteCross(UIView *control) {
    for (UIView *v in control.subviews) {
        if ([v isKindOfClass:UIImageView.class]) {
            if (v.layer.filters.count) v.layer.filters = nil;
            if (![v.tintColor isEqual:UIColor.whiteColor]) v.tintColor = UIColor.whiteColor;
            UIImage *i = ((UIImageView *)v).image;   // the arrow of "Show less" comes as a black picture: without iOS's filter it stayed black (0.3.47)
            if (i && i.renderingMode != UIImageRenderingModeAlwaysTemplate) ((UIImageView *)v).image = [i imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        } else if ([v isKindOfClass:UILabel.class]) WhiteLabel((UILabel *)v);
    }
    SEL t = NSSelectorFromString(@"_titleLabel");
    if ([control respondsToSelector:t]) WhiteLabel(((UILabel *(*)(id, SEL))objc_msgSend)(control, t));
}

// `thin`: 1 is what iOS wanted.
static void Weigh(UIView *m, double thin) {
    if (![m respondsToSelector:@selector(weighting)]) return;
    MTMaterialView *v = (MTMaterialView *)m;
    NSNumber *own = objc_getAssociatedObject(m, &kWeight);
    if (!own) { if (thin >= 1) return; own = @(v.weighting); objc_setAssociatedObject(m, &kWeight, own, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    double want = own.doubleValue * thin;
    if (fabs(v.weighting - want) < .002) return;
    sMine = YES; v.weighting = want; sMine = NO;
}

// With Reduce Motion off iOS also zooms what is behind some materials, and draws one with a pane in it (or a
// thinned one) without its round corners: cards and tiles as rectangles (0.2.47). So a dressed material is
// told what iOS tells all of them with Reduce Motion on. That is about its background only; nothing else
// moves less.
static void Still(UIView *m, BOOL on) {
    SEL get = NSSelectorFromString(@"isReduceMotionEnabled"), set = NSSelectorFromString(@"setReduceMotionEnabled:");
    if (![m.layer respondsToSelector:set] || ![m.layer respondsToSelector:get]) return;
    BOOL want = on || UIAccessibilityIsReduceMotionEnabled();
    if (((BOOL (*)(id, SEL))objc_msgSend)(m.layer, get) != want) ((void (*)(id, SEL, BOOL))objc_msgSend)(m.layer, set, want);
}

// A thinned material shows what is behind it as sharp as it is, and the text on the card gets lost in it
// (0.2.50 over a photo). So there is a blur under it.
static void Blur(UIView *m, RGPart p, CGFloat radius) {   // RGPartNone: away with it
    UIView *b = objc_getAssociatedObject(m, &kBlur);
    if (p == RGPartNone || BlurOf(p) <= 0 || (OnDock(p) ? DockThin(p) : ThinOf(p)) > .97 || !m.superview || UIAccessibilityIsReduceTransparencyEnabled()) { if (b) { [b removeFromSuperview]; objc_setAssociatedObject(m, &kBlur, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); } return; }
    if (b && b.tag != (int)BlurOf(p)) { [b removeFromSuperview]; b = nil; }
    if (!b) {
        b = RGBlurView(BlurOf(p));
        if (!b) return;
        b.tag = (int)BlurOf(p);
        b.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        Untouchable(b.layer);
        objc_setAssociatedObject(m, &kBlur, b, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (b.superview != m.superview) [UIView performWithoutAnimation:^{ b.frame = m.frame; UIView *d = objc_getAssociatedObject(m, &kDock); [m.superview insertSubview:b belowSubview:d.superview == m.superview ? d : m]; }];
    if (!CGRectEqualToRect(b.frame, m.frame)) b.frame = m.frame;
    if (fabs(b.layer.cornerRadius - radius) > .1) b.layer.cornerRadius = radius;
    NSNumber *own = objc_getAssociatedObject(m, &kWeight);
    CGFloat a = (own ? own.doubleValue : 1) * m.alpha;
    if (fabs(b.alpha - a) > .01) b.alpha = a;
}

static void Round(UIView *v, CGFloat r);
static CGFloat TileRadius(UIView *tile);
static BOOL Differs(UIView *v, CGFloat r);

// The Dock's material under a notification.
static void Dock(UIView *m, RGPart p, CGFloat radius, BOOL dark) {
    UIView *d = objc_getAssociatedObject(m, &kDock);
    if (!OnDock(p) || !HasDock() || !m.superview) { if (d) { [d removeFromSuperview]; objc_setAssociatedObject(m, &kDock, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); } return; }
    if (!d) {
        d = DockMaterial();
        if (!d) return;
        objc_setAssociatedObject(d, &kOurs, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        d.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        d.userInteractionEnabled = NO;
        d.accessibilityElementsHidden = YES;
        Untouchable(d.layer);
        objc_setAssociatedObject(m, &kDock, d, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSNumber *own = objc_getAssociatedObject(m, &kWeight);
    CGFloat a = (own ? own.doubleValue : 1) * m.alpha;
    if (d.superview != m.superview) [UIView performWithoutAnimation:^{ d.frame = m.frame; d.alpha = a; [m.superview insertSubview:d belowSubview:m]; Round(d, radius); [d layoutIfNeeded]; }];   // laid out now: inside an animation it would grow from nothing
    UIUserInterfaceStyle style = dark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
    if (d.overrideUserInterfaceStyle != style) d.overrideUserInterfaceStyle = style;
    if (!CGRectEqualToRect(d.frame, m.frame)) d.frame = m.frame;
    if (Differs(d, radius)) Round(d, radius);
    if (fabs(d.alpha - a) > .01) d.alpha = a;
    if (d.hidden != m.hidden) d.hidden = m.hidden;
    if (fabs(((MTMaterialView *)d).weighting - DockThin(p)) > .002) { sMine = YES; ((MTMaterialView *)d).weighting = DockThin(p); sMine = NO; }
    Still(d, YES);
}

// All cards of a list on one picture. A material that looks for itself at what is behind it sees the card behind it too, and two
// panes of glass get black; that is why cards lying on each other had to go back to iOS's material, and their background
// changed when a stack opened. iOS's own cards don't have that: they share one picture (a group), which a material without a
// look of its own takes at the bottom of the list, where only the wallpaper and the clock are. So the glass joins that group:
// it is the Dock's at all times, lying on another card, moving or alone.
static NSHashTable<UIView *> *sTakers;   // iOS's materials that take such a picture
static int sOne, sAlone;                 // for the report
static id Of(id o, NSString *key);
static UIView *TakerOf(UIView *m) {
    NSString *g = Of(m.layer, @"groupName"); if (![g isKindOfClass:NSString.class] || !g.length || !m.window) return nil;
    for (UIView *t in sTakers) if (t.window == m.window && !t.hidden && Flag(t, @"isCaptureOnly") && [Of(t.layer, @"groupName") isEqual:g]) return t;
    return nil;
}
// The Dock's material joins iOS's group, which is a quarter as sharp as the screen, like that material. The blur under it is much
// finer, so it gets a picture of its own, as sharp as what the Dock's blur sees: both must look the same.
static NSString *OwnTaker(UIView *t) {
    static char kOwn; static int count; UIView *v = objc_getAssociatedObject(t, &kOwn);
    if (!v) {
        v = RGBlurView(1); if (!v || ![v.layer respondsToSelector:NSSelectorFromString(@"setCaptureOnly:")]) return nil;
        v.layer.filters = nil; v.layer.masksToBounds = NO; Untouchable(v.layer);
        v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        @try { [v.layer setValue:[NSString stringWithFormat:@"reglass.cards.%d", ++count] forKey:@"groupName"]; [v.layer setValue:@YES forKey:@"captureOnly"]; } @catch (NSException *e) { return nil; }
        objc_setAssociatedObject(t, &kOwn, v, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!t.superview) return nil;
    if (v.superview != t.superview || !CGRectEqualToRect(v.frame, t.frame)) [UIView performWithoutAnimation:^{ v.frame = t.frame; if (v.superview != t.superview) [t.superview insertSubview:v aboveSubview:t]; }];
    return Of(v.layer, @"groupName");
}
static void Join(UIView *m, UIView *taker) {   // without one: each looks for itself again
    for (int i = 0; i < 2; i++) {
        UIView *v = objc_getAssociatedObject(m, i ? &kDock : &kBlur); if (!v) continue;
        NSString *want = !taker ? nil : i ? Of(m.layer, @"groupName") : OwnTaker(taker), *has = Of(v.layer, @"groupName");
        if (want == has || [want isEqual:has]) continue;
        [UIView performWithoutAnimation:^{ @try {
            if (i && taker) for (NSString *k in @[ @"groupNamespace", @"usesGlobalGroupNamespace" ]) [v.layer setValue:Of(m.layer, k) forKey:k];
            SEL set = NSSelectorFromString(@"setGroupName:");
            if (i && [v respondsToSelector:set]) ((void (*)(id, SEL, id))objc_msgSend)(v, set, want);
            if (![Of(v.layer, @"groupName") isEqual:want]) [v.layer setValue:want forKey:@"groupName"];
        } @catch (NSException *e) {} }];
    }
}

static BOOL InSearch(UIView *m) { return RG.enabled && RG.library && [NSStringFromClass(m.superview.class) isEqualToString:@"SBHSearchTextField"]; }
static void Capsule(UIView *m) { CGFloat r = m.bounds.size.height / 2; if (Differs(m, r)) Round(m, r); }

static void WidgetAround(UIView *v);

static void DressNow(UIView *m) {
    RGPane *pane = PaneOf(m);
    RGPart p = m.window ? PartOf(m) : RGPartNone;
    BOOL turns = NO, low = NO;   // from glass to iOS's material or back
    UIView *taker = p == RGPartNote && HasDock() ? TakerOf(m) : nil;
    if (taker) {
        low = Stacked(m) == 1;
        turns = CardOf(m) && (!pane || pane.hidden || pane.part != p);
    } else if (p == RGPartNote) {
        int k = Lies(m); if (k) p = RGPartStack;
        low = k == 1;
        turns = CardOf(m) && (pane && !pane.hidden ? pane.part : RGPartNone) != p;
        if (k == 1 && NotesOn()) Still(m, YES);   // so that nothing changes when it gets free
    }
    if (p == RGPartPlate) { WidgetAround(m); return; }   // the glass belongs to the widget's place, not to iOS's material there
    CGSize z = m.bounds.size;
    BOOL on = p == RGPartModule ? CCOn() && z.width >= 30 && z.height >= 30 && (Same(z, m.superview.bounds.size) || [m.accessibilityIdentifier isEqualToString:@"reglass.tile"]) :   // or one of the tiles of the opened Wi-Fi block
              p == RGPartNote || p == RGPartStack ? NotesOn() && z.width >= 20 && z.height >= 20 :
              p == RGPartBack   ? CCOn() :
              p == RGPartDock || p == RGPartPill   ? RG.enabled && RG.dock && z.width >= 20 && z.height >= 20 :
              p == RGPartIcon || p == RGPartFolder ? RG.enabled && RG.folders && z.width >= 20 && z.height >= 20 :
              p == RGPartSearch ? RG.enabled && RG.library && z.width >= 60 && z.height >= 20 : NO;
    if (m.window) { if (turns) [UIView performWithoutAnimation:^{ Weigh(m, on ? ThinOf(p) : 1); }]; else Weigh(m, on ? ThinOf(p) : 1); }
    if (!on) {
        if (p == RGPartModule) UpdateModuleBorder(m, 0, NO, 0);
        if (pane && m.window) { pane.hidden = YES; if (![objc_getAssociatedObject(m, &kStack) intValue] || !NotesOn()) Still(m, NO); Blur(m, RGPartNone, 0); Dock(m, RGPartNone, 0, NO); }
        return;
    }
    if (!pane) {
        static BOOL counted[RGPartCount];
        if (!counted[p]) { counted[p] = YES; RGGuardHomePart(); }
        pane = [[RGPane alloc] initWithFrame:m.bounds];
        objc_setAssociatedObject(m, &kPane, pane, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [sPanes addObject:pane];
        pane.part = p; pane.owner = m;
        [UIView performWithoutAnimation:^{
            [m insertSubview:pane atIndex:0];
            NSNumber *own = objc_getAssociatedObject(m, &kWeight);
            pane.alpha = own ? own.doubleValue : [m respondsToSelector:@selector(weighting)] ? ((MTMaterialView *)m).weighting : 1;
            [pane colour];
        }];
    }
    if (pane.part != p) { pane.part = p; [UIView performWithoutAnimation:^{ [pane colour]; }]; }
    if (pane.low != low) { pane.low = low; [pane setNeedsLayout]; }
    if (pane.hidden) pane.hidden = NO;
    Still(m, YES);
    if (!CGRectEqualToRect(pane.frame, m.bounds)) pane.frame = m.bounds;
    if (p == RGPartSearch) Capsule(m);
    CGFloat r = MIN(RadiusOf(m), MIN(z.width, z.height) / 2);
    if (p == RGPartModule) {   // the music block's own material keeps iOS's corners; the control is cut rounder, and its line was cut off with it (0.3.23)
        UIView *t = TileOf(m); CGFloat own = t ? TileRadius(t) : -1;
        if (own > 0) r = own;
    }
    [pane round:r];
    if (p == RGPartModule) UpdateModuleBorder(m, r, RG.borderTheme, pane.alpha);
    Dock(m, p, r, DarkMaterial(m));
    Blur(m, p, r);
    if (p == RGPartNote) { Join(m, taker); if (CardOf(m) && turns) { if (taker) sOne++; else sAlone++; } }
    // A material turned down to nothing doesn't show what is in it either (0.2.57): the pane goes where the glass is.
    UIView *home = objc_getAssociatedObject(m, &kDock) ?: m;
    if (pane.superview != home) [UIView performWithoutAnimation:^{
        NSNumber *own = objc_getAssociatedObject(m, &kWeight);
        [home insertSubview:pane atIndex:0];
        pane.frame = home.bounds;
        pane.alpha = home == m && own ? own.doubleValue : 1;
        [pane colour];
    }];
    if ((p == RGPartNote || p == RGPartStack) && DarkUnder(pane) && [NSStringFromClass(m.superview.class) isEqualToString:@"NCToggleControl"]) WhiteCross(m.superview);
}

// A card that is new in the list gets all of its glass at once, not in the animation iOS may be running (0.3.10: black squares).
static void Dress(UIView *m) {
    if (!PaneOf(m) && m.window && PartOf(m) == RGPartNote) [UIView performWithoutAnimation:^{ DressNow(m); }]; else DressNow(m);
}

// A card comes to lie behind another one, or is free again: all of that list anew.
static void DressAll(UIView *v, int depth) {
    static Class mt; if (!mt) mt = NSClassFromString(@"MTMaterialView");
    for (UIView *k in v.subviews) {
        if ([k isKindOfClass:mt]) { if (!objc_getAssociatedObject(k, &kOurs)) Dress(k); }
        else if (depth > 0) DressAll(k, depth - 1);
    }
}
static void Takes(UIView *t) {   // new, or in another place: the cards that were there before it join now, not when they move
    static char kIn; if (!sTakers) sTakers = [NSHashTable weakObjectsHashTable];
    [sTakers addObject:t];
    if (!t.window || objc_getAssociatedObject(t, &kIn) == t.window) return;
    objc_setAssociatedObject(t, &kIn, t.window, OBJC_ASSOCIATION_ASSIGN);
    __weak UIView *w = t; dispatch_async(dispatch_get_main_queue(), ^{ UIView *top = w.superview.superview; if (top.window) [UIView performWithoutAnimation:^{ TRY(DressAll(top, 18)); }]; });
}
static void HookStacks(void) {
    Class c = NSClassFromString(@"NCNotificationListStackDimmingOverlayView"); SEL s = @selector(setAlpha:);
    Method m = c ? class_getInstanceMethod(c, s) : NULL; if (!m) return;
    BOOL own = m != class_getInstanceMethod(class_getSuperclass(c), s);
    void (*was)(id, SEL, CGFloat) = (void *)(own ? method_getImplementation(m) : class_getMethodImplementation(class_getSuperclass(c), s));
    IMP now = imp_implementationWithBlock(^(UIView *me, CGFloat a) {
        BOOL before = Dimmed(me); was(me, s, a);
        if (Dimmed(me) == before || !me.window) return;
        UIView *card = me.superview; for (int i = 0; card && !IsCard(card) && i < 10; i++) card = card.superview;
        if (IsCard(card)) TRY(DressAll(HomeOf(card), 10));
    });
    if (own) method_setImplementation(m, now); else class_addMethod(c, s, now, method_getTypeEncoding(m));
}

// --------------------------------------------------- round modules (GlassKit 27) ---

static void Round(UIView *v, CGFloat r) {
    SEL s = NSSelectorFromString(@"_setContinuousCornerRadius:");
    if ([v respondsToSelector:s]) ((void (*)(id, SEL, CGFloat))objc_msgSend)(v, s, r);
    if (fabs(v.layer.cornerRadius - r) > .5) v.layer.cornerRadius = r;
    v.layer.cornerCurve = kCACornerCurveContinuous;
}

static BOOL Differs(UIView *v, CGFloat r) {
    if (fabs(v.layer.cornerRadius - r) > .5) return YES;
    SEL s = NSSelectorFromString(@"_continuousCornerRadius");
    if (![v respondsToSelector:s]) return NO;
    CGFloat c = ((CGFloat (*)(id, SEL))objc_msgSend)(v, s);
    return c > 0 && fabs(c - r) > .5;
}

static BOOL IsSlider(UIView *v) { NSString *n = NSStringFromClass(v.class); return [n hasSuffix:@"SliderView"] && ![n hasPrefix:@"_"]; }
static BOOL HasSlider(UIView *v, int depth) {
    for (UIView *s in v.subviews) if (IsSlider(s) || (depth > 0 && HasSlider(s, depth - 1))) return YES;
    return NO;
}

// All layers of the module's full size; in big ones only those that are rounded already.
static void RoundInside(UIView *v, CGSize full, CGFloat r, int depth) {
    BOOL small = MIN(full.width, full.height) <= 80;
    for (UIView *s in v.subviews) {
        if ([s isKindOfClass:RGPane.class] || IsSlider(s)) continue;   // sliders: Elastic()
        if (Same(s.bounds.size, full) && (small || s.layer.cornerRadius > 0) && Differs(s, r)) Round(s, r);
        if (depth > 0) RoundInside(s, full, r, depth - 1);
    }
}

// The view that cuts a slider's fill off at its level must stay square.
static void SquareFill(UIView *root, CGFloat height, int depth) {
    static Class mt; if (!mt) mt = NSClassFromString(@"MTMaterialView");
    for (UIView *v in root.subviews) {
        if (v.clipsToBounds && v.layer.cornerRadius > 0 && v.bounds.size.height < height - 1)
            for (UIView *c in v.subviews)
                if ([c isKindOfClass:mt] && c.frame.origin.y < -.5 && c.bounds.size.height > v.bounds.size.height + 1) { v.layer.cornerRadius = 0; break; }
        if (depth > 0) SquareFill(v, height, depth - 1);
    }
}

// The layers of a slider, each by its own size: pulled past its end a slider gets longer and narrower. A
// radius of more than half the width makes iOS draw the layer apart, and the flashlight's steps, which
// colour what is behind them, were gone (0.2.44).
static void Elastic(UIView *v, CGSize whole, int depth) {
    for (UIView *s in v.subviews) {
        if ([s isKindOfClass:RGPane.class]) continue;
        CGSize z = s.bounds.size;
        if (z.width > .8 * whole.width && z.height > .8 * whole.height) {
            CGFloat r = MIN(z.width, z.height) / 2, now = s.layer.cornerRadius;
            if (s.clipsToBounds && ![s isKindOfClass:NSClassFromString(@"MTMaterialView")] && now > 0) {
                // Exactly half was sometimes a hair too much once iOS had rounded the size (0.2.45).
                CGFloat px = 1 / UIScreen.mainScreen.scale;
                r = floor(r / px) * px - px;
                if (fabs(now - r) > .01) { Round(s, r); if (fabs(s.layer.cornerRadius - r) > .01) s.layer.cornerRadius = r; }
            } else if (now > 0 && (fabs(now - r) > .05 || Differs(s, r))) Round(s, r);   // also a little larger again when it lets go
        }
        if (depth > 0) Elastic(s, whole, depth - 1);
    }
}

static id IvarOf(id o, const char *name) { Ivar i = class_getInstanceVariable([o class], name); return i ? object_getIvar(o, i) : nil; }

// The flashlight's steps: plain white instead of white that is worked out from what is behind it, which iOS
// gives up on whenever it has to draw the slider apart. The lowest one stays grey: it means "off".
static void Steps(UIView *slider) {
    NSArray *steps = IvarOf(slider, "_stepBackgroundViews");
    if (![steps isKindOfClass:NSArray.class] || steps.count < 2) return;
    UIView *low = nil;
    for (UIView *v in steps) if (![v isKindOfClass:UIView.class]) return; else if (!low || v.frame.origin.y > low.frame.origin.y) low = v;
    SEL q = NSSelectorFromString(@"firstStepIsOff"), d = NSSelectorFromString(@"firstStepIsDisabled");
    BOOL off = Flag(slider, NSStringFromSelector(q)) || Flag(slider, NSStringFromSelector(d));
    BOOL knows = [slider respondsToSelector:q] || [slider respondsToSelector:d];
    for (UIView *v in steps) {
        if (v == low && !knows) continue;   // unsure what it means: as iOS draws it
        if (v.layer.filters.count) v.layer.filters = nil;
        if (v.layer.compositingFilter) v.layer.compositingFilter = nil;
        UIColor *c = [UIColor colorWithWhite:1 alpha:v == low && off ? .24 : 1];
        if (![v.backgroundColor isEqual:c]) v.backgroundColor = c;
    }
}

static void RoundSliders(UIView *v, int depth) {
    for (UIView *s in v.subviews) {
        if (!IsSlider(s)) { if (depth > 0) RoundSliders(s, depth - 1); continue; }
        CGFloat r = MIN(s.bounds.size.width, s.bounds.size.height) / 2;
        if (r <= 0) continue;
        if (Differs(s, r)) Round(s, r);
        Elastic(s, s.bounds.size, 8);
        Steps(s);
        for (UIView *a = s.superview; a && a != v.superview && Same(a.bounds.size, s.bounds.size); a = a.superview) {
            if (a.layer.cornerRadius > 0 && Differs(a, r)) Round(a, r);
            RoundInside(a, a.bounds.size, r, 3);
            if (a == v) break;
        }
        SquareFill(s, s.bounds.size.height, 8);
    }
}

// Buttons: circles. Sliders, also opened ones: capsules. The two big tiles: 30 of 159, as on iOS 27 (25 of 135).
// Other opened modules (menus, music) keep iOS's own corners: their rows run to the edges.
static CGFloat TileRadius(UIView *tile) {
    CGFloat w = tile.bounds.size.width, h = tile.bounds.size.height, mn = MIN(w, h), mx = MAX(w, h);
    if (mn <= 0) return -1;
    if (mn > 80) { CGFloat own = RGBlockRadius(tile); if (own > 0) return own; }
    if (mx / mn >= 1.8 && HasSlider(tile, 5)) return mn / 2;
    if (mx > 170) return -1;
    if (mn > 80 && mn < 130) return 40 - (mn - 80) / 50 * (40 - 130 * .187);   // while one is being made larger
    return mn <= 80 ? mn / 2 : mn * .187;
}

static CGFloat SliderRadius(UIView *v) {   // for a slider or a layer in one, else -1
    if (!CCOn()) return -1;
    int i = 0;
    for (UIView *s = v; s && i < 8 && ![s isKindOfClass:sTile]; s = s.superview, i++)
        if (IsSlider(s)) {
            CGFloat r = MIN(s.bounds.size.width, s.bounds.size.height) / 2, own = MIN(v.bounds.size.width, v.bounds.size.height) / 2;
            if (r <= 0 || !TileOf(s)) return -1;
            return own > .8 * r ? MIN(r, own) : r;
        }
    return -1;
}

// "Not Playing": white, not pale.
static void WhiteText(UIView *v, int depth) {
    if (v.layer.filters.count) v.layer.filters = nil;
    if (v.layer.compositingFilter) v.layer.compositingFilter = nil;
    if (v.alpha > 0 && v.alpha < 1) v.alpha = 1;
    if ([v isKindOfClass:UILabel.class]) { UILabel *l = (UILabel *)v; if (![l.textColor isEqual:UIColor.whiteColor]) l.textColor = UIColor.whiteColor; }
    if (depth > 0) for (UIView *s in v.subviews) WhiteText(s, depth - 1);
}
static void Placeholder(UIView *labels) {
    SEL s = NSSelectorFromString(@"placeholderMarqueeView");
    UIView *v = CCOn() && [labels respondsToSelector:s] && TileOf(labels) ? ((id (*)(id, SEL))objc_msgSend)(labels, s) : nil;
    if ([v isKindOfClass:UIView.class]) WhiteText(v, 5);
}
static void HookMusicText(void);

// Music without a cover: a square that is hardly lighter than the glass.
static void Cover(UIView *v, int depth) {
    for (UIView *s in v.subviews) {
        if ([NSStringFromClass(s.class) isEqualToString:@"MRUArtworkView"]) {
            UIView *back = s.subviews.firstObject;
            if (back.class == UIView.class && back.backgroundColor && back.alpha > .9) back.alpha = .15;
        } else if ([NSStringFromClass(s.class) isEqualToString:@"MRUNowPlayingLabelView"]) {
            HookMusicText();
            Placeholder(s);
        } else if (depth > 0) Cover(s, depth - 1);
    }
}

static void RoundTile(UIView *tile) {
    static BOOL busy;
    if (busy || !tile.window) return;
    if (!CCOn()) { UpdateModuleBorder(tile, 0, NO, 0); return; }
    busy = YES;
    @try {
        CGSize full = tile.bounds.size;
        if (Moving(tile.layer)) {   // look again when it has settled
            __weak UIView *weak = tile;
            static char kLater;
            if (!objc_getAssociatedObject(tile, &kLater)) {
                objc_setAssociatedObject(tile, &kLater, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
                    UIView *t = weak; if (!t) return;
                    objc_setAssociatedObject(t, &kLater, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    RoundTile(t);
                });
            }
        }
        CGFloat r = TileRadius(tile);
        if (r > 0) {
            if (Differs(tile, r)) Round(tile, r);
            // Small tiles cut their contents too: some buttons keep putting their own corners back.
            BOOL small = MAX(full.width, full.height) <= 170;
            // Not the sliders: pulled past its end one gets longer than its place, and the old outline cut it off, with hard corners (0.3.39). It has its own round ends.
            if (MAX(full.width, full.height) >= 1.8 * MIN(full.width, full.height) && HasSlider(tile, 5)) { small = NO; if (tile.layer.masksToBounds) tile.layer.masksToBounds = NO; objc_setAssociatedObject(tile, &kClip, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
            if (small && !tile.layer.masksToBounds) { tile.layer.masksToBounds = YES; objc_setAssociatedObject(tile, &kClip, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
            else if (!small && objc_getAssociatedObject(tile, &kClip)) { tile.layer.masksToBounds = NO; objc_setAssociatedObject(tile, &kClip, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
            RoundInside(tile, full, r, 10);
        } else if (objc_getAssociatedObject(tile, &kClip)) { tile.layer.masksToBounds = NO; objc_setAssociatedObject(tile, &kClip, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        RoundSliders(tile, 6);
        SquareFill(tile, full.height, 10);
        if (full.width > 100) Cover(tile, 8);
    } @catch (NSException *e) {}
    busy = NO;
}

// --------------------------------------------- Mic Mode and Video Effects ---

// iOS shows these two while an app uses the microphone or the camera. After a WhatsApp call it can forget to take them away again
// (also on phones without a jailbreak). So they are left out of what Control Center is built from while nothing uses either.
static BOOL sUsed = YES, sBuilt = YES;   // the microphone or the camera is in use; and what Control Center was built with
static __weak UIViewController *sModules;
static NSMutableSet<NSString *> *sCallTiles; static NSString *sTileNames = @"-";
static id Got(id o, NSString *getter) { SEL s = NSSelectorFromString(getter); return [o respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(o, s) : nil; }
static BOOL ForCalls(id instance) {
    id m = Got(instance, @"metadata"); NSString *n = Got(m, @"moduleIdentifier"); NSURL *u = Got(m, @"moduleBundleURL");
    if (![n isKindOfClass:NSString.class]) return NO;
    NSString *all = [[NSString stringWithFormat:@"%@ %@", n, [u isKindOfClass:NSURL.class] ? u.lastPathComponent : @""] lowercaseString];
    for (NSString *w in @[ @"conference", @"micmode", @"microphonemode", @"videoeffect" ]) if ([all containsString:w]) { [sCallTiles addObject:n]; return YES; }
    return NO;
}
static NSArray *WithoutCalls(NSArray *all) {
    if (![all isKindOfClass:NSArray.class]) return all;
    NSMutableArray *k = [NSMutableArray new], *names = [NSMutableArray new];
    for (id i in all) { BOOL c = ForCalls(i); [names addObject:[NSString stringWithFormat:@"%@%@", Got(Got(i, @"metadata"), @"moduleIdentifier"), c ? @"*" : @""]]; if ((!c || sUsed || !CCOn()) && !(CCOn() && RGTileHidden(Got(Got(i, @"metadata"), @"moduleIdentifier")))) [k addObject:i]; }
    sTileNames = [names componentsJoinedByString:@" "];
    if ([sTileNames containsString:@"*"]) sBuilt = sUsed;
    return k.count == all.count ? all : k;
}
static void LookAtUse(void) {   // main thread only
    Class c = NSClassFromString(@"SBControlCenterController");
    id p = Got(Got(c, @"sharedInstanceIfExists"), @"sensorActivityDataProvider"); SEL a = NSSelectorFromString(@"activeCameraAndMicrophoneActivityAttributions");
    id set = Got(p, NSStringFromSelector(a));
    sUsed = ![p respondsToSelector:a] || [set count] > 0;   // not to be known: as iOS has it
    UIViewController *v = sModules; SEL anew = NSSelectorFromString(@"moduleInstancesChangedForModuleInstanceManager:");
    if (sUsed == sBuilt || !v.isViewLoaded || !sCallTiles.count || ![v respondsToSelector:anew]) return;
    sBuilt = sUsed;
    id manager = Got(NSClassFromString(@"CCUIModuleInstanceManager"), @"sharedInstance");
    if (manager) ((void (*)(id, SEL, id))objc_msgSend)(v, anew, manager);
}
UIViewController *RGModules(void) { return sModules; }
BOOL RGForCalls(NSString *n) { return n && [sCallTiles containsObject:n]; }
void RGRebuildModules(void) {   // Control Center asks again which controls there are
    UIViewController *v = sModules; SEL anew = NSSelectorFromString(@"moduleInstancesChangedForModuleInstanceManager:"); id manager = Got(NSClassFromString(@"CCUIModuleInstanceManager"), @"sharedInstance");
    if (v.isViewLoaded && manager && [v respondsToSelector:anew]) ((void (*)(id, SEL, id))objc_msgSend)(v, anew, manager);
}
static NSString *CallNote(void) { return [NSString stringWithFormat:@"microphone or camera used %d, built with %d, tiles %@", sUsed, sBuilt, sTileNames]; }

%group CallTiles
%hook CCUIModuleInstanceManager
- (NSArray *)moduleInstances { NSArray *all = %orig; @try { @synchronized (NSNull.null) { NSArray *k = WithoutCalls(all); return CCOn() ? RGWithCopies(all, k) : k; } } @catch (NSException *e) { return all; } }
%end
%hook CCUIModuleCollectionViewController
- (void)viewWillAppear:(BOOL)a { sModules = (UIViewController *)self; TRY(LookAtUse()); %orig; }
%end
%hook SBControlCenterController
- (void)activityDidChangeForSensorActivityDataProvider:(id)p { %orig; TRY(LookAtUse()); }
%end
%end

// ----------------------------------------------------------- Wi-Fi & co. ---

static void Recolour(UIView *button) {
    if (!CCOn()) return;
    SEL s = NSSelectorFromString(@"selectedStateBackgroundView");
    UIView *v = [button respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(button, s) : nil;
    CGFloat r, g, b, a;
    if (![v isKindOfClass:UIView.class] || ![[v.backgroundColor resolvedColorWithTraitCollection:v.traitCollection] getRed:&r green:&g blue:&b alpha:&a] || a < .9) return;
    // Measured on the SE at rest; until 0.3.22 they were those of its editing mode, where everything is paler.
    // Also the darker ones iOS takes with Increase Contrast: blue 0 64 221, orange 201 52 0.
    if (b > .8 && r < .3 && g > .2 && g < .7) v.backgroundColor = [UIColor colorWithRed:56 / 255. green:119 / 255. blue:245 / 255. alpha:1];
    else if ((r > .95 && b < .4 && g > .5 && g < .8) || (r > .7 && r < .95 && b < .05 && g > .15 && g < .4)) v.backgroundColor = [UIColor colorWithRed:232 / 255. green:93 / 255. blue:12 / 255. alpha:1];
}

// ----------------------------------------------------------------- hooks ---

%group Materials
%hook MTMaterialView
- (void)layoutSubviews {
    %orig;
    if (Flag(self, @"isCaptureOnly")) { Takes(self); return; }
    TRY(Dress(self));
}
- (void)didMoveToWindow {
    %orig;
    objc_setAssociatedObject(self, &kPart, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);   // it may have a new place
    objc_setAssociatedObject(self, &kStack, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!self.superview) for (int i = 0; i < 2; i++) [(UIView *)objc_getAssociatedObject(self, i ? &kDock : &kBlur) removeFromSuperview];   // nothing stays behind
    [self setNeedsLayout];
}
// iOS fades materials with this: the pane goes along, in the same animation.
- (void)setWeighting:(double)w {
    if (sMine) { %orig; return; }
    RGPane *p = PaneOf(self);
    double thin = p && !p.hidden ? ThinOf(p.part) : 1;   // hidden: that part is switched off
    if (p || objc_getAssociatedObject(self, &kWeight)) objc_setAssociatedObject(self, &kWeight, @(w), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig(w * thin);
    if (p && p.superview == self) {
        p.alpha = w;
        if (p.part == RGPartModule) {
            UIView *border = ModuleBorderView(self, NO);
            if (border) border.alpha = w;
        }
    }
    Below(self, w * self.alpha);
}
- (void)_setContinuousCornerRadius:(double)r {
    CGFloat c = SliderRadius(self);
    if (c > 0) r = c;
    else if (InSearch(self) && self.bounds.size.height > 20) r = self.bounds.size.height / 2;
    %orig(r);
    RGPane *p = PaneOf(self);
    if (p && r > 0) {
        CGFloat q = MIN(r, MIN(self.bounds.size.width, self.bounds.size.height) / 2);
        if (p.part == RGPartModule) { UIView *t = TileOf(self); if (t && !Same(t.bounds.size, self.bounds.size)) { CGFloat tr = TileRadius(t); if (tr > 0) q = MIN(q, tr); } }
        [p round:q];
        UIView *d = objc_getAssociatedObject(self, &kDock);
        if (d && Differs(d, q)) Round(d, q);
    }
}
%end
%end

%group MotionSwitch
%hook MTMaterialView
- (void)_reduceMotionStatusDidChange { %orig; RGPane *p = PaneOf(self); if (p && !p.hidden) TRY(Still(self, YES)); }
%end
%end

%group Tile
%hook CCUIContentModuleContentContainerView
- (void)layoutSubviews { %orig; RoundTile(self); }
%end
%end

%group TileCorner
%hook CCUIContentModuleContentContainerView
// Set when a module opens or closes, inside the animation: it then goes straight to the right shape.
- (void)_setContinuousCornerRadius:(double)r { CGFloat c = CCOn() ? TileRadius(self) : -1; %orig(c > 0 ? c : r); }
%end
%end

%group SliderLayout
%hook _CCUIBaseSliderContentView
- (void)layoutSubviews { %orig; UIView *t = TileOf(self); if (t) RoundTile(t); }
%end
%end

%group SliderCorner
%hook _CCUIBaseSliderContentView
- (void)_setContinuousCornerRadius:(double)r { CGFloat c = SliderRadius(self); %orig(c > 0 ? c : r); }
%end
%end

%group SliderSelf
%hook CCUIBaseSliderView
- (void)layoutSubviews { %orig; if (CCOn() && TileOf(self)) TRY(Elastic(self, self.bounds.size, 8)); }
%end
%end

%group SliderSteps
%hook CCUISteppedSliderView
- (void)layoutElasticContentViews { %orig; if (CCOn() && TileOf(self)) TRY({ Elastic(self, self.bounds.size, 8); Steps(self); }); }
%end
%end

// Opening a module, iOS hands its own corners straight to the slider.
%group StepsCorner
%hook CCUISteppedSliderView
- (void)_setContinuousCornerRadius:(double)r { CGFloat c = SliderRadius(self); %orig(c > 0 ? c : r); }
%end
%end
%group StepsCornerNew
%hook CCUISteppedSliderView
- (void)setContinuousSliderCornerRadius:(double)r { CGFloat c = SliderRadius(self); %orig(c > 0 ? c : r); }
%end
%end
%group FillCorner
%hook CCUIContinuousSliderView
- (void)_setContinuousCornerRadius:(double)r { CGFloat c = SliderRadius(self); %orig(c > 0 ? c : r); }
%end
%end
%group FillCornerNew
%hook CCUIContinuousSliderView
- (void)setContinuousSliderCornerRadius:(double)r { CGFloat c = SliderRadius(self); %orig(c > 0 ? c : r); }
%end
%end

// The bar at the side that the volume buttons bring: its ends all round, as wished.
%group HudCorner
%hook SBElasticSliderView
- (void)setCornerRadiusMinorAxisFraction:(double)f { %orig(RG.enabled ? .5 : f); }
- (void)setContinuousSliderCornerRadius:(double)r { CGSize z = ((UIView *)self).bounds.size; %orig(RG.enabled && r > 0 ? MAX(r, MIN(z.width, z.height) / 2) : r); }
%end
%end

%group Button
%hook CCUIButtonModuleView
- (void)layoutSubviews { %orig; UIView *t = TileOf(self); if (t) RoundTile(t); }
- (void)setSelected:(BOOL)on { %orig; UIView *t = TileOf(self); if (t) RoundTile(t); }
%end
%end

%group Connect
%hook CCUIRoundButton
- (void)layoutSubviews { %orig; TRY(Recolour(self)); }
%end
%end
%group ConnectState
%hook CCUIRoundButton
- (void)_updateForStateChange { %orig; TRY(Recolour(self)); }
%end
%end

// The Dock's background is faded on its own (search, App Library): the blur under it goes along.
%group DockAlpha
%hook SBDockView
- (void)setBackgroundAlpha:(double)a {
    %orig;
    for (UIView *m in self.subviews) if (objc_getAssociatedObject(m, &kBlur)) Below(m, m.alpha);
}
%end
%end

// The name of an open folder: bold, over the left edge of its icons and nearer to it (iOS 27: 34 points,
// 25 in from the card, its line 36 above it).
static NSString *sFolder = @"-", *sFolderHooks = @"";   // for the description

static CGRect Flat(UIView *v) {   // its frame without a transform
    CGRect b = v.bounds; CGPoint a = v.layer.anchorPoint;
    return CGRectMake(v.center.x - b.size.width * a.x, v.center.y - b.size.height * a.y, b.size.width, b.size.height);
}

static char kNamePlace;
static BOOL sPlacing;

// By its middle and size, not its frame: a transform on it stays iOS's.
static void PlaceName(UITextField *f, CGRect want) {
    CGRect b = CGRectMake(f.bounds.origin.x, f.bounds.origin.y, want.size.width, want.size.height);
    CGPoint a = f.layer.anchorPoint, m = CGPointMake(want.origin.x + want.size.width * a.x, want.origin.y + want.size.height * a.y);
    sPlacing = YES;
    if (!CGRectEqualToRect(f.bounds, b)) f.bounds = b;
    if (fabs(f.center.x - m.x) > .01 || fabs(f.center.y - m.y) > .01) f.center = m;
    sPlacing = NO;
}

static void FolderName(UIView *folder) {
    // Found by what is there: the names inside the class are not the same in every iOS 17 (0.2.53).
    UITextField *f = nil; UIView *card = nil;
    for (UIView *k in folder.subviews) {
        if ([k isKindOfClass:UITextField.class]) f = (UITextField *)k;
        for (UIView *j in k.subviews) if ([NSStringFromClass(j.class) containsString:@"FolderBackgroundClipView"]) card = j;
        if ([NSStringFromClass(k.class) containsString:@"FolderBackgroundClipView"]) card = k;
    }
    sFolder = !f ? @"no name" : !card ? @"no card" : @"found";
    if (!f || !card) return;   // the card may be elsewhere while the folder opens: the place from before counts
    CGRect c = Flat(card);     // shrunk by a transform meanwhile: only its own layout counts
    int up = 0;
    for (UIView *v = card.superview; v != f.superview; v = v.superview) {
        if (!v || ++up > 4) return;   // built differently: iOS's own place
        CGRect o = Flat(v), b = v.bounds;
        c = CGRectOffset(c, o.origin.x - b.origin.x, o.origin.y - b.origin.y);
    }
    sFolder = [NSString stringWithFormat:@"card %@ name %@ moved %@", NSStringFromCGRect(c), NSStringFromCGRect(Flat(f)), NSStringFromCGAffineTransform(f.transform)];
    if (c.size.width < 150 || c.origin.y < 100) { objc_setAssociatedObject(f, &kNamePlace, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); return; }   // sideways, or no room over it
    if (f.textAlignment != NSTextAlignmentLeft) f.textAlignment = NSTextAlignmentLeft;
    UIFont *bold = [UIFont systemFontOfSize:34 weight:UIFontWeightBold];
    if (![f.font isEqual:bold]) f.font = bold;
    NSValue *known = objc_getAssociatedObject(f, &kNamePlace);
    CGFloat h = known ? known.CGRectValue.size.height : f.bounds.size.height;
    CGFloat in = [f textRectForBounds:CGRectMake(0, 0, c.size.width, h)].origin.x;
    CGRect want = CGRectMake(c.origin.x + 25 - in, c.origin.y - 48 - h / 2, c.size.width - 25 + in, h);
    if (h < 20) return;   // not laid out yet
    objc_setAssociatedObject(f, &kNamePlace, [NSValue valueWithCGRect:want], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    PlaceName(f, want);
}

// iOS puts the name back to its own place outside of the folder's layout, when a folder starts to open and
// to close: it jumped by 50 points (0.2.54). So its own setters end at the right place too. The class has
// none itself, they are added to it alone.
static void KeepName(void) {
    Class c = NSClassFromString(@"SBFolderTitleTextField"), up = c ? class_getSuperclass(c) : Nil;
    if (!up || ![c isSubclassOfClass:UITextField.class]) return;
    void (^after)(UITextField *) = ^(UITextField *f) {
        NSValue *v = objc_getAssociatedObject(f, &kNamePlace);
        if (v && !sPlacing && RG.enabled && RG.folders) TRY(PlaceName(f, v.CGRectValue));
    };
    SEL frame = @selector(setFrame:), center = @selector(setCenter:);
    void (*supFrame)(id, SEL, CGRect) = (void *)class_getMethodImplementation(up, frame);
    void (*supCenter)(id, SEL, CGPoint) = (void *)class_getMethodImplementation(up, center);
    if (class_addMethod(c, frame, imp_implementationWithBlock(^(UITextField *f, CGRect r) { supFrame(f, frame, r); after(f); }), method_getTypeEncoding(class_getInstanceMethod(up, frame)))) sFolderHooks = [sFolderHooks stringByAppendingString:@"f"];
    if (class_addMethod(c, center, imp_implementationWithBlock(^(UITextField *f, CGPoint p) { supCenter(f, center, p); after(f); }), method_getTypeEncoding(class_getInstanceMethod(up, center)))) sFolderHooks = [sFolderHooks stringByAppendingString:@"c"];
}

static void Named(UIView *v) {
    if (RG.enabled && RG.folders && [NSStringFromClass(v.class) isEqualToString:@"SBFloatyFolderView"]) TRY(FolderName(v));
}

// Whichever of these this iOS has. Each one works out the same place, so it doesn't matter if several run.
%group FolderA
%hook SBFloatyFolderView
- (void)_layoutSubviews { %orig; Named(self); }
%end
%end
%group FolderB
%hook SBFloatyFolderView
- (void)layoutSubviews { %orig; Named(self); }
%end
%end
%group FolderC
%hook SBFolderView
- (void)_layoutSubviews { %orig; Named((UIView *)self); }
%end
%end
%group FolderD
%hook SBFolderView
- (void)layoutSubviews { %orig; Named((UIView *)self); }
%end
%end

// Runs `after` when a method without arguments has run, in this class alone, whether it has the method
// itself or only gets it from the class above.
static BOOL After(NSString *name, NSString *method, void (^after)(id)) {
    Class c = NSClassFromString(name); SEL s = NSSelectorFromString(method);
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    if (!m || method_getNumberOfArguments(m) != 2) return NO;
    BOOL own = m != class_getInstanceMethod(class_getSuperclass(c), s);
    void (*before)(id, SEL) = (void *)(own ? method_getImplementation(m) : class_getMethodImplementation(class_getSuperclass(c), s));
    IMP now = imp_implementationWithBlock(^(id me) { before(me, s); @try { after(me); } @catch (NSException *e) {} });
    if (own) { method_setImplementation(m, now); return YES; }
    return class_addMethod(c, s, now, method_getTypeEncoding(m));
}

static RGPane *PaneOn(UIView *owner, RGPart p) {   // one that isn't part of a material
    RGPane *pane = PaneOf(owner);
    if (pane) return pane;
    static BOOL counted[RGPartCount];
    if (!counted[p]) { counted[p] = YES; RGGuardHomePart(); }
    pane = [[RGPane alloc] initWithFrame:owner.bounds];
    objc_setAssociatedObject(owner, &kPane, pane, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [sPanes addObject:pane];
    pane.part = p;
    return pane;
}

// While the name of a folder is changed iOS lays a dark box behind it; on iOS 27 that is a glass capsule,
// 62 high and 7.5 wider than the folder on both sides. iOS's box keeps fading in and out by itself, only
// out of sight, and tells when the capsule is due.
static void NameGlass(UITextField *f) {
    UIView *box = nil;
    for (UIView *k in f.subviews) if ([NSStringFromClass(k.class) containsString:@"RoundedRectBackgroundView"]) box = k;
    NSValue *place = objc_getAssociatedObject(f, &kNamePlace);
    RGPane *pane = PaneOf(f);
    BOOL on = RG.enabled && RG.folders && box && place && f.window;
    if (!on && !pane) return;
    BOOL due = on && !box.hidden && box.alpha > .01;
    if (!pane) { if (!due) return; pane = PaneOn(f, RGPartName); pane.alpha = 0; }
    if (on && !box.layer.mask) { CALayer *m = [CALayer layer]; m.name = @"RGHide"; box.layer.mask = m; }
    else if (!on && [box.layer.mask.name isEqualToString:@"RGHide"]) box.layer.mask = nil;
    if (on) {
        CGSize z = place.CGRectValue.size;
        CGFloat in = [f textRectForBounds:CGRectMake(0, 0, z.width, z.height)].origin.x;
        // FolderName puts the field at the folder's left + 25 - in, and its right end at the folder's.
        CGRect at = CGRectMake(in - 32.5, (z.height - 62) / 2, z.width - in + 40, 62);
        [UIView performWithoutAnimation:^{
            if (pane.superview != f) { [f insertSubview:pane atIndex:0]; [pane colour]; }
            if (!CGRectEqualToRect(pane.frame, at)) pane.frame = at;
            [pane round:31];
        }];
    }
    if (fabs(pane.alpha - due) > .01) [UIView animateWithDuration:.25 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{ pane.alpha = due; } completion:nil];
}

static void HookFolders(void) {
    NSString *floaty = @"SBFloatyFolderView", *base = @"SBFolderView", *a = @"_layoutSubviews", *b = @"layoutSubviews";
    if (Owns(floaty, a, 0)) { %init(FolderA); sFolderHooks = [sFolderHooks stringByAppendingString:@"A"]; }
    if (Owns(floaty, b, 0)) { %init(FolderB); sFolderHooks = [sFolderHooks stringByAppendingString:@"B"]; }
    if (Owns(base, a, 0))   { %init(FolderC); sFolderHooks = [sFolderHooks stringByAppendingString:@"C"]; }
    if (Owns(base, b, 0))   { %init(FolderD); sFolderHooks = [sFolderHooks stringByAppendingString:@"D"]; }
    KeepName();
    NSString *name = @"SBFolderTitleTextField", *edit = @"setShowsEditUI:animated:";
    if (After(name, @"layoutSubviews", ^(UITextField *f) { NameGlass(f); })) sFolderHooks = [sFolderHooks stringByAppendingString:@"n"];
    Class c = NSClassFromString(name); SEL s = NSSelectorFromString(edit);
    Method m = Owns(name, edit, 2) ? class_getInstanceMethod(c, s) : NULL;
    if (!m) return;
    void (*before)(id, SEL, BOOL, BOOL) = (void *)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(UITextField *f, BOOL y, BOOL animated) { before(f, s, y, animated); TRY(NameGlass(f)); }));
    sFolderHooks = [sFolderHooks stringByAppendingString:@"e"];
}

// ------------------------------------------------ App Library and widgets ---

// A box of the App Library. iOS fills it with a grey that is mixed with the page behind; the page is
// blurred already, so the Dock's black over it is all the glass needs. It stands right above iOS's fill.
static void Pod(UIView *fill) {
    if (!fill.window || !fill.superview || fill.bounds.size.width < 60) return;
    BOOL on = RG.enabled && RG.library;
    RGPane *pane = on ? PaneOn(fill, RGPartPod) : PaneOf(fill);
    if (!pane) return;
    pane.hidden = !on;
    if (fill.alpha != !on) fill.alpha = !on;
    if (!on) return;
    [UIView performWithoutAnimation:^{
        if (pane.superview != fill.superview) { [fill.superview insertSubview:pane aboveSubview:fill]; [pane colour]; }
        if (!CGRectEqualToRect(pane.frame, fill.frame)) pane.frame = fill.frame;
        [pane round:RadiusOf(fill)];
    }];
}

// Widgets of apps draw a background of their own. iOS 17 can ask them to leave it out, as in StandBy; "2" does
// so without telling them, and they keep the layout they have on the Home Screen (0 is iOS's choice there). One
// that doesn't allow it stays as it is. Photos keep theirs: there the background is the picture.
static char kBare, kAnchor;
static BOOL sPolicy;
static unsigned long long Policy(id host) { return ((unsigned long long (*)(id, SEL))objc_msgSend)(host, NSSelectorFromString(@"backgroundViewPolicy")); }
static void SetPolicy(id host, unsigned long long n) {
    if (sPolicy) return;
    sPolicy = YES;
    @try { ((void (*)(id, SEL, unsigned long long))objc_msgSend)(host, NSSelectorFromString(@"setBackgroundViewPolicy:"), n); } @finally { sPolicy = NO; }
}
// Weather paints its sky itself as long as it believes it has a background, and so do Clock and a few others in
// a stack (0.2.62): they are told. Then
// iOS also takes the margins away, and its text is cut off at the edges (0.2.60): it gets a copy of its
// measures in which the margins without a background are those with one. Without that it keeps its sky.
static char kMeasured;
static BOOL Margins(id host) {
    NSNumber *done = objc_getAssociatedObject(host, &kMeasured);
    if (done) return done.boolValue;
    BOOL ok = NO;
    @try {
        Ivar mine = class_getInstanceVariable([host class], "_widgetMetrics") ?: class_getInstanceVariable([host class], "_metrics");
        SEL change = NSSelectorFromString(@"modifySceneSettings:");
        id old = mine ? object_getIvar(host, mine) : nil;
        if (!old) return NO;   // not yet
        NSData *d = [NSKeyedArchiver archivedDataWithRootObject:old requiringSecureCoding:YES error:nil];
        id copy = d ? [NSKeyedUnarchiver unarchivedObjectOfClass:[old class] fromData:d error:nil] : nil;
        id edges = [copy valueForKey:@"margins"];
        Ivar with = class_getInstanceVariable([edges class], "_contentMargins"), without = class_getInstanceVariable([edges class], "_backgroundRemovedContentMargins"), safe = class_getInstanceVariable([edges class], "_safeAreaInsets");
        BOOL (^four)(Ivar) = ^BOOL(Ivar v) { NSUInteger n = 0; if (!v) return NO; NSGetSizeAndAlignment(ivar_getTypeEncoding(v), &n, NULL); return n == 4 * sizeof(double); };
        if (copy && copy != old && edges != [old valueForKey:@"margins"] && four(with) && four(without) && [host respondsToSelector:change]) {
            char *base = (char *)(__bridge void *)edges;
            double m[4]; memcpy(m, base + ivar_getOffset(with), sizeof m);
            if (m[0] + m[1] + m[2] + m[3] < 4 && four(safe)) memcpy(m, base + ivar_getOffset(safe), sizeof m);
            if (m[0] + m[1] + m[2] + m[3] < 4) m[0] = m[1] = m[2] = m[3] = 16;
            memcpy(base + ivar_getOffset(without), m, sizeof m);
            object_setIvar(host, mine, copy);
            static NSMutableSet *kept; if (!kept) kept = [NSMutableSet new];
            [kept addObject:copy];   // object_setIvar doesn't say who holds it
            ((void (*)(id, SEL, id))objc_msgSend)(host, change, ^(id settings) {
                SEL set = NSSelectorFromString(@"setMetrics:");
                if ([settings respondsToSelector:set]) ((void (*)(id, SEL, id))objc_msgSend)(settings, set, copy);
            });
            ok = YES;
        }
    } @catch (NSException *e) { ok = NO; }
    objc_setAssociatedObject(host, &kMeasured, @(ok), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return ok;
}
static unsigned long long Without(id host) {
    @try {
        NSString *app = [[host valueForKey:@"widget"] valueForKey:@"extensionBundleIdentifier"];
        if ([app isKindOfClass:NSString.class]) for (NSString *a in @[ @"com.apple.weather", @"com.apple.mobiletimer", @"com.apple.Music", @"com.google." ]) if ([app hasPrefix:a] && Margins(host)) return 1;
    } @catch (NSException *e) {}
    return 2;
}
static BOOL CanBare(id host) {
    @try {
        id d = [host valueForKey:@"_descriptor"], w = [host valueForKey:@"widget"];
        NSString *app = [w valueForKey:@"extensionBundleIdentifier"];
        return [[d valueForKey:@"backgroundRemovable"] boolValue] && ![[d valueForKey:@"transparent"] boolValue] && !([app isKindOfClass:NSString.class] && [app containsString:@"mobileslideshow"]);
    } @catch (NSException *e) { return NO; }
}
static void Bare(UIView *v, BOOL on, int depth) {
    UIResponder *h = v.nextResponder;
    if ([h isKindOfClass:NSClassFromString(@"CHUISWidgetHostViewController")]) {
        if (![h respondsToSelector:NSSelectorFromString(@"setBackgroundViewPolicy:")] || ![h respondsToSelector:NSSelectorFromString(@"backgroundViewPolicy")]) return;
        BOOL ours = objc_getAssociatedObject(h, &kBare) != nil;
        if (on && !ours && Policy(h) == 0 && CanBare(h)) {
            objc_setAssociatedObject(h, &kBare, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            dispatch_async(dispatch_get_main_queue(), ^{ if (objc_getAssociatedObject(h, &kBare)) TRY(SetPolicy(h, Without(h))); });
        } else if (!on && ours) {
            objc_setAssociatedObject(h, &kBare, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            TRY(if (Policy(h) != 0) SetPolicy(h, 0));
        }
        return;
    }
    if (depth > 0) for (UIView *k in v.subviews) if (![k isKindOfClass:RGPane.class]) Bare(k, on, depth - 1);
}
// The icon style, on every widget in there.
static void InStyle(UIView *v, int depth) {
    UIResponder *h = v.nextResponder;
    if ([h isKindOfClass:NSClassFromString(@"CHUISWidgetHostViewController")]) {
        NSString *app = nil;
        @try { app = [[h valueForKey:@"widget"] valueForKey:@"extensionBundleIdentifier"]; } @catch (NSException *e) {}
        RGIconWidgetTone(v, app);
        return;
    }
    if (depth > 0) for (UIView *k in v.subviews) if (![k isKindOfClass:RGPane.class]) InStyle(k, depth - 1);
}
// The Dock's glass behind a widget. It belongs to the widget's place, whatever is in it right now: iOS moves a
// widget to another place and back while it is dragged, edited or its app closes, without laying the place out
// again (0.2.60 lost the glass there). An empty view marks where it is.
static void Sheet(UIView *box, CGFloat r, BOOL on) {
    UIView *a = objc_getAssociatedObject(box, &kAnchor);
    if (!on) {
        if (!a) return;
        Blur(a, RGPartNone, 0); Dock(a, RGPartNone, 0, NO);
        [a removeFromSuperview];
        objc_setAssociatedObject(box, &kAnchor, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (!HasDock()) return;
    if (!a) {
        a = [[UIView alloc] initWithFrame:box.bounds];
        a.userInteractionEnabled = NO;
        a.accessibilityElementsHidden = YES;
        a.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        objc_setAssociatedObject(box, &kAnchor, a, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [UIView performWithoutAnimation:^{ [box insertSubview:a atIndex:0]; }];
    }
    if (!CGRectEqualToRect(a.frame, box.bounds)) a.frame = box.bounds;
    RGPane *pane = PaneOn(a, RGPartPlate);
    pane.owner = a; pane.hidden = NO; pane.alpha = 1;
    if (!objc_getAssociatedObject(a, &kDock)) [UIView performWithoutAnimation:^{ Dock(a, RGPartPlate, r, RGIsDark(a)); Blur(a, RGPartPlate, r); }];
    Dock(a, RGPartPlate, r, RGIsDark(a));
    Blur(a, RGPartPlate, r);
    UIView *home = objc_getAssociatedObject(a, &kDock);
    if (!home) return;
    if (pane.superview != home) [UIView performWithoutAnimation:^{ [home insertSubview:pane atIndex:0]; pane.frame = home.bounds; [pane round:r]; [pane colour]; [pane layoutIfNeeded]; }];
    if (!CGRectEqualToRect(pane.frame, home.bounds)) pane.frame = home.bounds;
    [pane round:r];
}

// A widget: its own process draws it and gets the taps, so nothing in front of it but a light edge that no
// finger can meet (GlassKit 27 stopped widgets from working by doing more).
static BOOL Theirs(UIView *k) { return [k respondsToSelector:@selector(weighting)] && !objc_getAssociatedObject(k, &kOurs) && !Flag(k, @"isCaptureOnly"); }
static void Mask(UIView *k, BOOL y) {   // iOS's own material: out of sight, whatever iOS does with its alpha
    if (y && !k.layer.mask) { CALayer *m = [CALayer layer]; m.name = @"RGHide"; k.layer.mask = m; }
    else if (!y && [k.layer.mask.name isEqualToString:@"RGHide"]) k.layer.mask = nil;
}
// As on iOS 27: in Default and Dark a widget has its own background, in Clear and Tinted the glass (0.2.89 had the
// glass in all four, so that Dark and Clear looked the same).
static BOOL GlassBehind(void) { return RG.clearWidgets && RGIconWidgetGlass(); }
static void Fill(UIView *box, CGFloat r, BOOL on) {
    BOOL material = NO;
    for (UIView *k in box.subviews) if (Theirs(k)) material = YES;
    on = on && HasDock() && (GlassBehind() || material);
    Sheet(box, r, on);
    for (UIView *k in box.subviews) if (Theirs(k)) Mask(k, on);
}

static void Widget(UIViewController *c) {
    static BOOL busy;
    UIView *v = c.viewIfLoaded;
    if (busy || !v.window || v.bounds.size.width < 60) return;
    BOOL on = RG.enabled && RG.widgets;
    RGPane *pane = on ? PaneOn(v, RGPartWidget) : PaneOf(v);
    if (!pane) return;
    busy = YES;
    @try {
        pane.hidden = !on;
        if (pane.superview != v) { [UIView performWithoutAnimation:^{ pane.frame = v.bounds; [v addSubview:pane]; [pane colour]; }]; }
        else if (v.subviews.lastObject != pane) [v bringSubviewToFront:pane];
        if (!CGRectEqualToRect(pane.frame, v.bounds)) pane.frame = v.bounds;
        CGFloat r = RadiusOf(v);
        for (UIView *k = v.subviews.firstObject; r <= 0 && k && Same(k.bounds.size, v.bounds.size); k = k.subviews.firstObject) r = k.layer.cornerRadius;
        [pane round:r];
        // The part with the widgets: the one they scroll in. While it is edited a stack has something of its
        // own under that (0.2.62 took it for the widgets, and the glass was gone).
        UIView *box = nil;
        for (UIView *k in v.subviews) if (!box && k != pane) for (UIView *j in k.subviews) if ([j isKindOfClass:UIScrollView.class]) { box = k; break; }
        if (!box) for (UIView *k in v.subviews) if (!box && k != pane && !Theirs(k) && Same(k.bounds.size, v.bounds.size)) box = k;
        if (box) {
            Bare(box, on && GlassBehind() && HasDock(), 8);
            InStyle(box, 8);
            Fill(box, r, on);
            BOOL glass = objc_getAssociatedObject(box, &kAnchor) != nil;
            for (UIView *k in v.subviews) if (k != box && Theirs(k)) Mask(k, glass);
        }
    } @finally { busy = NO; }
}

// For the description: where iOS shows widgets outside of their places.
static NSMutableOrderedSet<NSString *> *sElsewhere;
static void Elsewhere(UIView *v) {
    if (!sElsewhere) sElsewhere = [NSMutableOrderedSet new];
    if (sElsewhere.count >= 8) return;
    NSMutableString *s = [NSMutableString stringWithFormat:@"%.0fx%.0f", v.bounds.size.width, v.bounds.size.height];
    int n = 0;
    for (UIResponder *r = v; r && n < 18; r = r.nextResponder, n++) [s appendFormat:@" < %@", NSStringFromClass(r.class)];
    [sElsewhere addObject:s];
}

// Something inside a widget's place has changed.
static void WidgetAround(UIView *v) {
    Class stack = NSClassFromString(@"SBHWidgetStackViewController");
    int n = 0;
    for (UIResponder *r = v; r && n < 14; r = r.nextResponder, n++) {
        if ([r isKindOfClass:stack]) { Widget((UIViewController *)r); return; }
        if ([r isKindOfClass:UIView.class] && objc_getAssociatedObject(r, &kZoom)) {
            RGPane *edge = PaneOf((UIView *)r);
            Fill((UIView *)r, edge ? edge.layer.cornerRadius : 21.6, YES);
            if (Theirs(v)) Mask(v, YES);
            return;
        }
    }
    Elsewhere(v);
}

// While an app opens from its widget or closes into it, iOS shows a copy of the widget: the same glass and
// edge for that, or they'd vanish and pop back in (0.2.59).
static int sZooms;
static void Zoomed(UIViewController *c, UIView *copy) {
    UIView *v = c.viewIfLoaded;
    if (!v || ![copy isKindOfClass:UIView.class] || copy == v || !RG.enabled || !RG.widgets) return;
    sZooms++;
    objc_setAssociatedObject(copy, &kZoom, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);   // its own material, if it has one, is dressed like the widget's
    CGFloat r = RadiusOf(v);
    for (UIView *k = v.subviews.firstObject; r <= 0 && k && Same(k.bounds.size, v.bounds.size); k = k.subviews.firstObject) r = k.layer.cornerRadius;
    [UIView performWithoutAnimation:^{
        RGPane *edge = PaneOn(copy, RGPartWidget);
        edge.hidden = NO;
        if (edge.superview != copy) [copy addSubview:edge]; else [copy bringSubviewToFront:edge];
        edge.frame = copy.bounds;
        [edge round:r];
        [edge colour];
        Fill(copy, r, YES);
    }];
}

// The way back from an app into its widget, and there: iOS takes the widget's content and its background apart
// and puts both, with a picture of the app, into a view of its own.
static int sCrossed;
static id Of(id o, NSString *key) { @try { return [o valueForKey:key]; } @catch (NSException *e) { return nil; } }
static void Crossed(UIView *v) {
    if (!v.window || !RG.enabled || !RG.widgets) return;
    id source = Of(v, @"iconImageSource"); UIView *image = Of(v, @"iconImageView"), *back = Of(v, @"backgroundView");
    if (![source isKindOfClass:NSClassFromString(@"SBHWidgetStackViewController")]) return;
    UIView *box = [image isKindOfClass:UIView.class] && image.superview ? image.superview : nil;
    if (!box || ![box isDescendantOfView:v]) return;
    if ([back isKindOfClass:UIView.class] && back != image && back != box && ![image isDescendantOfView:back]) { if (HasDock() && !objc_getAssociatedObject(back, &kOurs)) Mask(back, YES); } else back = nil;
    if (!HasDock() || !(GlassBehind() || back)) return;
    CGFloat r = [Of(source, @"continuousCornerRadius") doubleValue]; if (r < 6) r = 21.6;
    [UIView performWithoutAnimation:^{
        BOOL fresh = !objc_getAssociatedObject(box, &kAnchor);
        Sheet(box, r, YES);
        RGPane *edge = PaneOn(box, RGPartWidget);
        edge.hidden = NO;
        if (edge.superview != box) { [box insertSubview:edge belowSubview:image]; [edge colour]; }
        if (!CGRectEqualToRect(edge.frame, box.bounds)) edge.frame = box.bounds;
        [edge round:r];
        if (fresh) sCrossed++;
    }];
}

// The pill under the icons goes from dots to "Search" with a fade. On some ways iOS first shows the end of it
// for two frames, then the start. A jump without an animation waits for a moment: if the fade comes, it was that.
static char kLate;
static NSMutableArray<NSString *> *sPill;
static BOOL OfHome(UIView *v) {
    for (int i = 0; v && i < 6; i++, v = v.superview) if ([NSStringFromClass(v.class) isEqualToString:@"SBFolderScrollAccessoryView"]) return YES;
    return NO;
}
static void NoJump(NSString *name) {
    Class c = NSClassFromString(name); SEL s = @selector(setAlpha:);
    Method m = c && [c isSubclassOfClass:UIView.class] ? class_getInstanceMethod(c, s) : NULL;
    if (!m) return;
    BOOL own = m != class_getInstanceMethod(class_getSuperclass(c), s);
    void (*before)(id, SEL, CGFloat) = (void *)(own ? method_getImplementation(m) : class_getMethodImplementation(class_getSuperclass(c), s));
    IMP now = imp_implementationWithBlock(^(UIView *v, CGFloat a) {
        BOOL moving = UIView.inheritedAnimationDuration > 0, ours = v.window && RG.enabled && RG.dock && OfHome(v);
        if (ours) {
            if (!sPill) sPill = [NSMutableArray new];
            if (sPill.count > 40) [sPill removeObjectAtIndex:0];
            [sPill addObject:[NSString stringWithFormat:@"%.3f %@ %.2f>%.2f%@", fmod(CACurrentMediaTime(), 100), [name hasPrefix:@"SB"] ? @"word" : @"dots", v.alpha, a, moving ? @" fade" : @""]];
        }
        NSNumber *late = objc_getAssociatedObject(v, &kLate);
        if (ours && !moving && fabs(a - v.alpha) > .6) {
            int n = late.intValue + 1;
            objc_setAssociatedObject(v, &kLate, @(n), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            __weak UIView *w = v;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 80 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                UIView *u = w;
                if (!u || [objc_getAssociatedObject(u, &kLate) intValue] != n) return;   // something else came
                objc_setAssociatedObject(u, &kLate, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [UIView animateWithDuration:.15 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{ before(u, s, a); } completion:nil];
            });
            return;
        }
        if (late) objc_setAssociatedObject(v, &kLate, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        before(v, s, a);
    });
    if (own) method_setImplementation(m, now); else class_addMethod(c, s, now, method_getTypeEncoding(m));
}

// The search field of the App Library: white words and a white glass, not grey ones mixed with the page.
static void WhiteSearch(UITextField *f) {
    if (!RG.enabled || !RG.library || !f.window || !RGIsDark(f)) return;
    for (UIView *v in f.subviews) {
        BOOL label = [v isKindOfClass:UILabel.class], image = [v isKindOfClass:UIImageView.class];
        if (!label && !image) continue;
        if (v.layer.compositingFilter) v.layer.compositingFilter = nil;
        if (v.layer.filters.count) v.layer.filters = nil;
        if (label && ![((UILabel *)v).textColor isEqual:UIColor.whiteColor]) ((UILabel *)v).textColor = UIColor.whiteColor;
        if (image) {   // a picture that comes in grey takes no tint
            UIImage *i = ((UIImageView *)v).image;
            if (i && i.renderingMode != UIImageRenderingModeAlwaysTemplate) ((UIImageView *)v).image = [i imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
            if (![v.tintColor isEqual:UIColor.whiteColor]) v.tintColor = UIColor.whiteColor;
        }
    }
}

// ------------------------------------------------ flashlight and camera ---

// The two buttons of the Lock Screen: the Dock's glass where iOS has a round grey one. While the flashlight
// is on, iOS's bright button stays, or it wouldn't tell that it is on.
static void Button(UIView *button) {
    if (!button.window || button.subviews.count == 0) return;
    UIVisualEffectView *back = nil;
    for (UIView *box in button.subviews) {
        if ([box isKindOfClass:UIVisualEffectView.class]) back = (UIVisualEffectView *)box;
        for (UIView *k in box.subviews) if (!back && [k isKindOfClass:UIVisualEffectView.class]) back = (UIVisualEffectView *)k;
    }
    CGSize z = back.bounds.size;
    if (!back || z.width < 30 || fabs(z.width - z.height) > 2) return;
    BOOL lit = [button isKindOfClass:UIControl.class] && ((UIControl *)button).selected;
    BOOL on = RG.enabled && RG.lockScreen && HasDock() && !lit;
    RGPane *pane = on ? PaneOn(back, RGPartButton) : PaneOf(back);
    if (!pane) return;
    if (!on) {
        pane.hidden = YES;
        Blur(back, RGPartNone, 0); Dock(back, RGPartNone, 0, NO);
        if ([back.layer.mask.name isEqualToString:@"RGHide"]) back.layer.mask = nil;
        return;
    }
    pane.owner = back; pane.hidden = NO;
    CGFloat r = z.height / 2;
    Dock(back, RGPartButton, r, YES);   // its symbol is white in light mode too
    Blur(back, RGPartButton, r);
    UIView *home = objc_getAssociatedObject(back, &kDock);
    if (!home) { pane.hidden = YES; Blur(back, RGPartNone, 0); return; }
    if (pane.superview != home) [UIView performWithoutAnimation:^{ [home insertSubview:pane atIndex:0]; pane.alpha = 1; [pane colour]; }];
    if (!CGRectEqualToRect(pane.frame, home.bounds)) pane.frame = home.bounds;
    [pane round:r];
    if (!back.layer.mask) { CALayer *m = [CALayer layer]; m.name = @"RGHide"; back.layer.mask = m; }
}

static NSString *sButtons = @"";
static void HookButtons(void) {
    NSString *name = @"CSQuickActionsButton";
    if (!NSClassFromString(name)) dlopen("/System/Library/PrivateFrameworks/CoverSheet.framework/CoverSheet", RTLD_LAZY);
    Class c = NSClassFromString(name), up = c ? class_getSuperclass(c) : Nil;
    if (!c) return;
    if (After(name, @"layoutSubviews", ^(UIView *v) { Button(v); })) sButtons = [sButtons stringByAppendingString:@"l"];
    if (After(name, @"didMoveToWindow", ^(UIView *v) { Button(v); })) sButtons = [sButtons stringByAppendingString:@"w"];
    SEL s = @selector(setSelected:);
    Method m = class_getInstanceMethod(c, s);
    if (!m) return;
    BOOL own = m != class_getInstanceMethod(up, s);
    void (*before)(id, SEL, BOOL) = (void *)(own ? method_getImplementation(m) : class_getMethodImplementation(up, s));
    IMP now = imp_implementationWithBlock(^(UIView *v, BOOL y) { before(v, s, y); TRY(Button(v)); });
    if (own) method_setImplementation(m, now); else class_addMethod(c, s, now, method_getTypeEncoding(m));
    sButtons = [sButtons stringByAppendingString:@"s"];
}

static NSString *sLibrary = @"";
static void HookLibrary(void) {
    NSString *pod = @"SBHLibraryCategoryPodBackgroundView", *stack = @"SBHWidgetStackViewController", *s = @"";
    if (RG.library) {
        if (After(pod, @"layoutSubviews", ^(UIView *v) { Pod(v); })) s = [s stringByAppendingString:@"p"];
        if (After(pod, @"didMoveToWindow", ^(UIView *v) { Pod(v); })) s = [s stringByAppendingString:@"w"];
        if (After(@"SBHSearchTextField", @"layoutSubviews", ^(UITextField *f) { WhiteSearch(f); })) s = [s stringByAppendingString:@"s"];
    }
    if (RG.widgets && After(stack, @"viewDidLayoutSubviews", ^(UIViewController *c) { Widget(c); })) s = [s stringByAppendingString:@"v"];
    if (RG.widgets) {
        for (NSString *m in @[ @"didMoveToWindow", @"layoutSubviews" ]) if (After(@"SBHWidgetContainerView", m, ^(UIView *v) { if (v.window) WidgetAround(v); })) s = [s stringByAppendingString:@"c"];
        if (After(@"CHUISWidgetHostViewControllerView", @"didMoveToWindow", ^(UIView *v) { if (v.window) WidgetAround(v); })) s = [s stringByAppendingString:@"h"];
        if (After(@"CHUISWidgetHostViewController", @"_updateBackgroundMaterialAndColor", ^(UIViewController *c) { if (c.viewIfLoaded.window) WidgetAround(c.view); })) s = [s stringByAppendingString:@"b"];
    }
    if (RG.widgets) for (NSString *m in @[ @"didMoveToWindow", @"layoutSubviews" ]) if (After(@"SBIconImageCrossfadeView", m, ^(UIView *v) { Crossed(v); })) s = [s stringByAppendingString:@"x"];
    if (RG.widgets && Owns(stack, @"snapshotView", 0)) {
        SEL snap = NSSelectorFromString(@"snapshotView");
        Method m = class_getInstanceMethod(NSClassFromString(stack), snap);
        id (*before)(id, SEL) = (void *)method_getImplementation(m);
        method_setImplementation(m, imp_implementationWithBlock(^id(UIViewController *me) { id copy = before(me, snap); TRY(Zoomed(me, copy)); return copy; }));
        s = [s stringByAppendingString:@"z"];
    }
    NSString *host = @"CHUISWidgetHostViewController";
    SEL scheme = NSSelectorFromString(@"setRenderScheme:");
    if (RG.widgets && Owns(host, @"setRenderScheme:", 1) && class_getInstanceMethod(NSClassFromString(host), NSSelectorFromString(@"setBackgroundViewPolicy:"))) {
        // iOS sets this again when it likes: a widget without a background keeps none.
        Method m = class_getInstanceMethod(NSClassFromString(host), scheme);
        void (*before)(id, SEL, id) = (void *)method_getImplementation(m);
        method_setImplementation(m, imp_implementationWithBlock(^(id me, id x) { before(me, scheme, x); if (!sPolicy && objc_getAssociatedObject(me, &kBare)) TRY(if (Policy(me) == 0) SetPolicy(me, Without(me))); }));
        s = [s stringByAppendingString:@"r"];
    }
    sLibrary = s;
}

%group MusicText
%hook MRUNowPlayingLabelView
- (void)updateVisualStyling { %orig; TRY(Placeholder((UIView *)self)); }
%end
%end

// Its framework comes with the module, after the start.
static void HookMusicText(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ if (Owns(@"MRUNowPlayingLabelView", @"updateVisualStyling", 0)) %init(MusicText); });
}

void RGStartHomeGlass(void) {
    if (!RG.controlCenter && !RG.notifications && !RG.dock && !RG.folders && !RG.library && !RG.widgets && !RG.lockScreen) return;   // a respring brings them in
    sPanes = [NSHashTable weakObjectsHashTable];
    if (RG.controlCenter && !NSClassFromString(@"CCUIContentModuleContentContainerView"))
        dlopen("/System/Library/PrivateFrameworks/ControlCenterUI.framework/ControlCenterUI", RTLD_LAZY);
    sTile = NSClassFromString(@"CCUIContentModuleContentContainerView");
    NSString *m = @"MTMaterialView", *slider = @"_CCUIBaseSliderContentView", *corner = @"_setContinuousCornerRadius:";
    if (!Owns(m, @"layoutSubviews", 0) || !Owns(m, @"didMoveToWindow", 0) || !Owns(m, @"setWeighting:", 1) || !Owns(m, corner, 1)) return;
    %init(Materials);
    if (Owns(m, @"_reduceMotionStatusDidChange", 0)) %init(MotionSwitch);
    if (RG.notifications) HookStacks();
    if (RG.dock && Owns(@"SBDockView", @"setBackgroundAlpha:", 1)) %init(DockAlpha);
    if (RG.folders) HookFolders();
    if (RG.dock) { NoJump(@"SBHSearchPillView"); NoJump(@"_UIPageControlIndicatorContentView"); }
    if (RG.library || RG.widgets) HookLibrary();
    if (RG.lockScreen) HookButtons();
    if (!RG.controlCenter || !sTile) return;
    sCallTiles = [NSMutableSet new];
    NSString *many = @"CCUIModuleCollectionViewController";
    if (Owns(@"CCUIModuleInstanceManager", @"moduleInstances", 0) && Owns(many, @"viewWillAppear:", 1) && Owns(@"SBControlCenterController", @"activityDidChangeForSensorActivityDataProvider:", 1)) %init(CallTiles);
    if (Owns(@"CCUIContentModuleContentContainerView", @"layoutSubviews", 0)) %init(Tile);
    if (class_getInstanceMethod(sTile, NSSelectorFromString(corner))) %init(TileCorner);
    if (Owns(slider, @"layoutSubviews", 0)) %init(SliderLayout);
    if (class_getInstanceMethod(NSClassFromString(slider), NSSelectorFromString(corner))) %init(SliderCorner);
    NSString *steps = @"CCUISteppedSliderView", *fill = @"CCUIContinuousSliderView", *anew = @"setContinuousSliderCornerRadius:";
    if (Owns(@"CCUIBaseSliderView", @"layoutSubviews", 0)) %init(SliderSelf);
    if (Owns(steps, @"layoutElasticContentViews", 0)) %init(SliderSteps);
    if (Owns(steps, corner, 1)) %init(StepsCorner);
    if (Owns(steps, anew, 1)) %init(StepsCornerNew);
    if (Owns(fill, corner, 1)) %init(FillCorner);
    if (Owns(fill, anew, 1)) %init(FillCornerNew);
    if (Owns(@"SBElasticSliderView", @"setCornerRadiusMinorAxisFraction:", 1) && Owns(@"SBElasticSliderView", anew, 1)) %init(HudCorner);
    if (Owns(@"CCUIButtonModuleView", @"layoutSubviews", 0) && Owns(@"CCUIButtonModuleView", @"setSelected:", 1)) %init(Button);
    if (Owns(@"CCUIRoundButton", @"layoutSubviews", 0)) %init(Connect);
    if (Owns(@"CCUIRoundButton", @"_updateForStateChange", 0)) %init(ConnectState);
}

void RGRecolourClear(void) { for (RGPane *p in sPanes.allObjects) if ((p.part == RGPartPlate || p.part == RGPartIcon) && p.window) TRY([p colour]); }   // while a finger is on the slider

void RGRefreshHomeGlass(void) {
    for (RGPane *p in sPanes.allObjects) TRY({
        [p colour];
        if (p.part == RGPartWidget) {
            UIViewController *c = (id)p.superview.nextResponder;
            if ([c isKindOfClass:UIViewController.class]) { if (c.viewIfLoaded.window) Widget(c); else [c.viewIfLoaded setNeedsLayout]; }   // on another page: when it comes back
        }
        else if (p.part == RGPartPlate && ![p.owner respondsToSelector:@selector(weighting)]) {   // behind a widget without a background
            UIView *a = p.owner;
            if (a.superview) { Dock(a, RGPartPlate, a.superview.layer.cornerRadius ?: 21.6, RGIsDark(a)); Blur(a, RGPartPlate, a.superview.layer.cornerRadius ?: 21.6); }
        }
        else if (p.part == RGPartName) { if ([p.superview isKindOfClass:UITextField.class]) NameGlass((UITextField *)p.superview); }
        else if (p.part == RGPartButton) { for (UIView *b = p.owner; b; b = b.superview) if ([NSStringFromClass(b.class) isEqualToString:@"CSQuickActionsButton"]) { Button(b); break; } }
        else if (p.part == RGPartPod) { for (UIView *v in p.superview.subviews) if (PaneOf(v) == p) { Pod(v); break; } }
        else if (p.owner) Dress(p.owner);
    });
}

NSString *RGHomeGlassNote(void) {
    int n[RGPartCount] = {0};
    for (RGPane *p in sPanes.allObjects) if (p.window) n[p.part]++;
    NSString *more = [NSString stringWithFormat:@"\npill %@\nwidgets elsewhere:\n%@", [sPill componentsJoinedByString:@", "] ?: @"-", [sElsewhere.array componentsJoinedByString:@"\n"] ?: @"-"];
    return [[NSString stringWithFormat:@"control center %d panes %d, notifications %d panes %d stacks %d held %d one picture %d alone %d takers %d, dock %d panes %d+%d, folders %d panes %d+%d hooks %@ %@, menu %d, library %d panes %d+%d widgets %d panes %d+%d copies %d %d hooks %@, lock screen %d panes %d hooks %@", RG.controlCenter, n[RGPartModule], RG.notifications, n[RGPartNote], sOpened, sHeld, sOne, sAlone, (int)sTakers.allObjects.count,
        RG.dock, n[RGPartDock], n[RGPartPill], RG.folders, n[RGPartIcon], n[RGPartFolder], sFolderHooks, sFolder, RG.iconMenu, RG.library, n[RGPartSearch], n[RGPartPod], RG.widgets, n[RGPartWidget], n[RGPartPlate], sZooms, sCrossed, sLibrary, RG.lockScreen, n[RGPartButton], sButtons] stringByAppendingFormat:@"%@\n%@\n%@\n%@\n%@\n%@", more, CallNote(), RGPowerNote(), RGEditNote(), RGBlocksNote(), RGPageNote()];
}
