// The glass itself. The numbers were measured on iOS 27.0.1 (iPhone SE 3), in dark and light mode: a blurred
// background comes out as  base + light * brightness + colour * (its colour without brightness),
// which a Core Animation backdrop with a blur and a colour matrix draws exactly.
#import "RGShared.h"
#import <objc/message.h>

typedef struct { float m[20]; } RGColorMatrix;   // CAColorMatrix: 4 rows of r g b a bias
typedef struct { float base, light, colour, blur; } RGMaterial;

static RGMaterial Mix(RGMaterial a, RGMaterial b, float t) {
    return (RGMaterial){ a.base + (b.base - a.base) * t, a.light + (b.light - a.light) * t,
                         a.colour + (b.colour - a.colour) * t, a.blur + (b.blur - a.blur) * t };
}

BOOL RGIsDark(UIView *v) {
    UIUserInterfaceStyle s = v.traitCollection.userInterfaceStyle;
    if (s == UIUserInterfaceStyleUnspecified) s = UIScreen.mainScreen.traitCollection.userInterfaceStyle;
    return s == UIUserInterfaceStyleDark;
}

// Pop-ups and low sheets. iOS 27.0.1 makes a large piece of glass much thicker than a small one; further left on the
// slider than the middle it doesn't get clearer here, or the text on it can't be read.
static RGMaterial Panel(BOOL dark) {
    RGMaterial normal = dark ? (RGMaterial){ 31.f / 255, .11f, .35f, 14 } : (RGMaterial){ 225.f / 255, .09f, .30f, 9 };
    RGMaterial tinted = dark ? (RGMaterial){ 34.f / 255, .02f, .10f, 14 } : (RGMaterial){ 246.f / 255, .02f, .08f, 12 };
    return Mix(normal, tinted, MAX(RG.glass * 2 - 1, 0));
}

static RGMaterial MaterialFor(RGStyle style, BOOL dark) {
    if (style == RGStyleStrip) return dark ? (RGMaterial){ 12.8f / 255, .263f, .332f, 4 } : (RGMaterial){ 199.f / 255, .2f, 1, 4 };
    if (!dark) {
        RGMaterial clear  = {  95.f / 255, .62f,  .90f, 1 };
        RGMaterial normal = { 205.f / 255, .182f, .35f, 1 };
        RGMaterial tinted = { 243.f / 255, .03f,  .10f, 8 };
        return RG.glass < .5f ? Mix(clear, normal, RG.glass * 2) : Mix(normal, tinted, RG.glass * 2 - 1);
    }
    // On the Home Screen the menu of an icon is the same glass as the Dock, which is iOS's own material with
    // black over it (RGHomeGlass.x): .5 of what is behind it, less of its colour, darker towards the right.
    if (RGInHome) return Mix((RGMaterial){ 5.f / 255, .53f, .55f, 3 }, (RGMaterial){ 5.f / 255, .25f, .28f, 12 }, RG.glass);
    // On black the clearest glass is 27 on the SE too, just as in the middle of the slider; here it was 9 and could hardly be seen (0.3.23).
    // Over something bright it stays as it was.
    RGMaterial clear  = { 27.f / 255, .48f,  .90f,  3 };
    RGMaterial normal = { 27.f / 255, .092f, .449f, 12 };
    RGMaterial tinted = { 32.f / 255, .02f,  .10f,  12 };
    return RG.glass < .5f ? Mix(clear, normal, RG.glass * 2) : Mix(normal, tinted, RG.glass * 2 - 1);
}

static NSArray *FiltersFor(RGMaterial k) {
    Class F = NSClassFromString(@"CAFilter");
    SEL make = NSSelectorFromString(@"filterWithType:"), wrap = NSSelectorFromString(@"valueWithCAColorMatrix:");
    if (![F respondsToSelector:make] || ![NSValue respondsToSelector:wrap]) return nil;
    id blur = ((id (*)(Class, SEL, NSString *))objc_msgSend)(F, make, @"gaussianBlur");
    id mat  = ((id (*)(Class, SEL, NSString *))objc_msgSend)(F, make, @"colorMatrix");
    if (!blur || !mat) return nil;
    [blur setValue:@(k.blur) forKey:@"inputRadius"];
    [blur setValue:@YES forKey:@"inputNormalizeEdges"];
    float l = k.light - k.colour, r = .2126f * l, g = .7152f * l, b = .0722f * l;
    RGColorMatrix m = {{ r + k.colour, g, b, 0, k.base,
                         r, g + k.colour, b, 0, k.base,
                         r, g, b + k.colour, 0, k.base,
                         0, 0, 0, 1, 0 }};
    [mat setValue:((NSValue *(*)(Class, SEL, RGColorMatrix))objc_msgSend)(NSValue.class, wrap, m) forKey:@"inputColorMatrix"];
    return @[ blur, mat ];
}

NSArray *RGOneColour(float white) {
    Class F = NSClassFromString(@"CAFilter");
    SEL make = NSSelectorFromString(@"filterWithType:"), wrap = NSSelectorFromString(@"valueWithCAColorMatrix:");
    if (![F respondsToSelector:make] || ![NSValue respondsToSelector:wrap]) return nil;
    id mat = ((id (*)(Class, SEL, NSString *))objc_msgSend)(F, make, @"colorMatrix");
    if (!mat) return nil;
    RGColorMatrix m = {{ 0, 0, 0, 0, white,  0, 0, 0, 0, white,  0, 0, 0, 0, white,  0, 0, 0, 1, 0 }};
    [mat setValue:((NSValue *(*)(Class, SEL, RGColorMatrix))objc_msgSend)(NSValue.class, wrap, m) forKey:@"inputColorMatrix"];
    return @[ mat ];
}

@interface RGBackdropView : UIView
@end
@implementation RGBackdropView
+ (Class)layerClass { return NSClassFromString(@"CABackdropLayer") ?: CALayer.class; }
@end

// Only the blur, no colour: under a notification whose own material is thinned.
UIView *RGBlurView(float radius) {
    Class F = NSClassFromString(@"CAFilter"), L = NSClassFromString(@"CABackdropLayer");
    SEL make = NSSelectorFromString(@"filterWithType:");
    if (!L || ![F respondsToSelector:make]) return nil;
    id blur = ((id (*)(Class, SEL, NSString *))objc_msgSend)(F, make, @"gaussianBlur");
    if (!blur) return nil;
    [blur setValue:@(radius) forKey:@"inputRadius"];
    [blur setValue:@YES forKey:@"inputNormalizeEdges"];
    RGBackdropView *v = [RGBackdropView new];
    v.userInteractionEnabled = NO;
    v.accessibilityElementsHidden = YES;
    v.layer.masksToBounds = YES;
    v.layer.cornerCurve = kCACornerCurveContinuous;
    v.layer.filters = @[ blur ];
    return v;
}

// The edge. Dark mode: light along the top and bottom, fading out towards the sides, where a
// thin dark line takes over. Light mode: a soft white glow inside and a thin grey outline. Drawn once per height; the middle column stretches.
#define kPad 1.0

static UIImage *EdgeImage(CGFloat height, BOOL dark) {
    static NSCache *cache; static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; cache.countLimit = 24; });
    CGFloat scale = UIScreen.mainScreen.scale;
    float strength = RG.highlights / .7f;
    // Light mode, on white: the outline is all that shows where the glass ends. Up to 70 % as measured (184 at the sides, 232 along
    // the top), from there to 100 % darker, wider, and nearly the same all around.
    float more = dark ? 0 : MIN(MAX((RG.highlights - .7f) / .3f, 0), 1);
    NSString *key = [NSString stringWithFormat:@"%.1f %.2f %d", height, strength, dark];
    UIImage *hit = [cache objectForKey:key];
    if (hit) return hit;

    // Brightness added at each half point below the edge.
    static const float kEdge[] = { 54, 31, 11, 8, 6, 5, 4, 3, 2, 2, 1, 1, 0, 0 };
    const int kEdgeCount = sizeof kEdge / sizeof *kEdge;
    int h = (int)lround((height + 2 * kPad) * scale), w = h + 3;
    if (h < 4 || h > 600) return nil;
    uint8_t *px = calloc((size_t)w * h, 4);
    if (!px) return nil;
    float pad = kPad * scale, r = h / 2.f - pad, unit = scale / 2.f;   // unit = half a point
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        float dx = MAX(fabsf(x + .5f - w / 2.f) - 1.5f, 0), dy = y + .5f - h / 2.f;
        float dist = hypotf(dx, dy), d = dist - r;                     // < 0 inside
        float ny = dist > .001f ? fabsf(dy) / dist : 1;
        float inside = MIN(MAX(.5f - d, 0), 1), white = 0, black = 0;
        if (inside > 0) {
            float at = MAX(-d / unit - .5f, 0); int i = (int)at;
            float v = i + 1 < kEdgeCount ? kEdge[i] + (kEdge[i + 1] - kEdge[i]) * (at - i) : 0;
            white = dark ? v / 228.f * (.6f * powf(ny, 6) + .4f * ny * ny) : MAX(1 + d / unit / 18, 0) * ny * .8f;
            white *= strength * inside;
        }
        black = MIN(MAX(1 + .5f * more - fabsf(d / unit - .5f), 0), 1) * (dark ? powf(1 - ny, .7f) * .7f : .25f + .2f * more - (.17f - .05f * more) * ny) * (1 - inside);
        white = MIN(white, 1);
        uint8_t *p = px + 4 * ((size_t)y * w + x);
        p[0] = p[1] = p[2] = (uint8_t)lroundf(white * 255);
        p[3] = (uint8_t)lroundf(MIN(white + black * (1 - white), 1) * 255);
    }
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(px, w, h, 8, w * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGImageRef cg = ctx ? CGBitmapContextCreateImage(ctx) : NULL;
    UIImage *img = cg ? [UIImage imageWithCGImage:cg scale:scale orientation:UIImageOrientationUp] : nil;
    CGImageRelease(cg); CGContextRelease(ctx); CGColorSpaceRelease(cs); free(px);
    if (img) [cache setObject:img forKey:key];
    return img;
}

@implementation RGGlassView { RGStyle _style; RGBackdropView *_backdrop; UIView *_edgeView; CALayer *_edge; }

- (instancetype)initWithStyle:(RGStyle)style {
    if ((self = [super initWithFrame:CGRectZero])) {
        _style = style;
        _strength = _edgeStrength = 1;
        self.userInteractionEnabled = NO;   // glass never takes touches
        self.isAccessibilityElement = NO;
        self.accessibilityElementsHidden = YES;
        _backdrop = [RGBackdropView new];
        _backdrop.userInteractionEnabled = NO;
        _backdrop.layer.masksToBounds = YES;
        [self addSubview:_backdrop];
        _edgeView = [UIView new];   // a view, so that it grows together with the glass when iOS animates it
        _edgeView.userInteractionEnabled = NO;
        [self addSubview:_edgeView];
        _edge = _edgeView.layer;
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refresh) name:UIAccessibilityReduceTransparencyStatusDidChangeNotification object:nil];
        self.layer.shadowRadius = 5;
        self.layer.shadowOffset = CGSizeMake(0, 3);
        [self refresh];
    }
    return self;
}

- (void)refresh {
    BOOL dark = RGIsDark(self);
    RGMaterial k = _solid ? Panel(dark) : MaterialFor(_style, dark);
    // The iOS 27 theme: a flat background like the keypad (white 0.11), no blur, so the solid border reads.
    BOOL theme = RG.borderTheme && !_preservesGlassWithBorder;
    BOOL backdrop = [_backdrop.layer isKindOfClass:NSClassFromString(@"CABackdropLayer")] && !UIAccessibilityIsReduceTransparencyEnabled();
    NSArray *f = backdrop && !_fill && !theme ? FiltersFor(k) : nil;
    _backdrop.layer.filters = f;
    // Without a backdrop (or with Reduce Transparency on, or the theme) the glass is a plain fill.
    UIColor *flat = [UIColor colorWithWhite:dark ? (theme ? .11 : (_style == RGStyleStrip ? .09 : .13)) : .98 alpha:1];
    // The theme flattens the shared glass; buttons that set their own grey fill (screenshot editor, keyboard keys)
    // must flatten too so they match the keypad. A coloured fill (e.g. the blue check marks) keeps its colour.
    BOOL fillGrey = NO;
    if (_fill && theme) { CGFloat h, s, br, a; if ([_fill getHue:&h saturation:&s brightness:&br alpha:&a]) fillGrey = s < .12; }
    _backdrop.backgroundColor = (_fill && !(theme && fillGrey)) ? _fill : (f ? nil : flat);
    self.layer.shadowOpacity = _style == RGStyleGlass && !dark ? .03 : 0;
    // In theme mode with a light glass, force the parent view to light interface style
    // so iOS flips text and SF Symbol tints to black (Weather, Photos, etc. have white content
    // that becomes invisible on the white glass).
    UIView *parent = self.superview;
    if (parent) {
        if (theme && !RGSystemDark())
            parent.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
        else if (theme && RGSystemDark())
            parent.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        else
            parent.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
    }
    [self setNeedsLayout];
}

- (void)traitCollectionDidChange:(UITraitCollection *)old {
    [super traitCollectionDidChange:old];
    if (old.userInterfaceStyle != self.traitCollection.userInterfaceStyle) [self refresh];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    BOOL dark = RGIsDark(self);
    _backdrop.frame = b;
    if (_style != RGStyleStrip) _edgeView.frame = CGRectInset(b, -kPad, -kPad);
    [CATransaction begin];
    if (!UIView.inheritedAnimationDuration) [CATransaction setDisableActions:YES];
    if (_style == RGStyleStrip) {
        CGFloat line = 1 / UIScreen.mainScreen.scale;
        _edgeView.frame = CGRectMake(0, b.size.height - line, b.size.width, line);
        _edge.backgroundColor = [UIColor colorWithWhite:dark ? 1 : 0 alpha:.1].CGColor;
    } else {
        CGFloat r = MIN(b.size.width, b.size.height) / 2;
        BOOL panel = _corner > 0 && _corner < r - 1;   // a menu: round corners, straight sides
        if (panel) r = _corner;
        _backdrop.layer.cornerRadius = r;
        BOOL tall = b.size.height > b.size.width + 1;   // the map buttons: a capsule standing up
        // A submenu keeps one picture of the edge while it shrinks to a row: the small one, put in at the
        // start, was pulled over the whole menu (0.2.4).
        CGFloat round = r;
        if (_keepsEdge && _corner > 0) { panel = YES; round = _corner; }
        if (RG.borderTheme) {
            // The theme: no soft highlight, a solid border on the glass itself, like the keypad buttons.
            CGFloat bw = RGBorderWidth();
            [CATransaction begin]; [CATransaction setDisableActions:YES];
            _edge.contents = nil;
            _backdrop.layer.borderWidth = bw;
            _backdrop.layer.borderColor = RGBorderColor(RGSystemDark()).CGColor;
            [CATransaction commit];
            self.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:b cornerRadius:r].CGPath;
        } else {
        if (_backdrop.layer.borderWidth) { [CATransaction begin]; [CATransaction setDisableActions:YES]; _backdrop.layer.borderWidth = 0; [CATransaction commit]; }
        UIImage *img = b.size.width > 1 ? EdgeImage(panel ? 2 * round : tall ? b.size.width : b.size.height, dark) : nil;
        // Only the middle of the picture may stretch. Never animated: on its way there the whole picture would
        // be pulled over the glass (the oval in the share sheet, 0.2.22).
        CGFloat pw = img.size.width * img.scale, ph = img.size.height * img.scale;
        CGRect middle = CGRectMake(0, 0, 1, 1);
        if (img) {
            BOOL across = panel || !tall, down = panel || tall;
            middle = CGRectMake(across ? (pw / 2 - .5) / pw : 0, down ? (ph / 2 - .5) / ph : 0, across ? 1 / pw : 1, down ? 1 / ph : 1);
        }
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _edge.contents = (__bridge id)img.CGImage;
        _edge.contentsScale = img ? img.scale : 1;
        if (!CGRectEqualToRect(_edge.contentsCenter, middle)) _edge.contentsCenter = middle;
        [CATransaction commit];
        self.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:b cornerRadius:r].CGPath;
        }
    }
    [CATransaction commit];
}

- (void)setCorner:(CGFloat)c { _corner = c; [self setNeedsLayout]; }
- (void)setSolid:(BOOL)s { if (_solid != s) { _solid = s; [self refresh]; } }
- (void)setFill:(UIColor *)c { if (_fill != c && ![_fill isEqual:c]) { _fill = c; [self refresh]; } }
- (void)setEdgeless:(BOOL)e { _edgeless = e; _edgeView.hidden = e; }
// Not the alpha of the whole: a blur can't look through a view that is half transparent itself.
- (void)setStrength:(CGFloat)s { _strength = s; _backdrop.alpha = s; }
- (void)setEdgeStrength:(CGFloat)s { _edgeStrength = s; _edgeView.alpha = s; }

- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e { return nil; }

@end
