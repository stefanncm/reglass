// iOS 27's icon styles on the Home Screen: Default, Dark, Clear, Tinted, and its Customise sheet, which + opens
// while editing. Measured on iOS 27.0.1. Runs in SpringBoard only.
// iOS keeps its own pictures: what an icon shows is swapped for a copy (RGIconArt.c), so Default brings everything
// back at once. Nothing here lies over an icon or takes its touches.
#import "RGShared.h"
#import "RGIconArt.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <notify.h>
#import <dlfcn.h>

static NSString *sHooks = @"", *sFailed = @"-";
#define TRY(...) @try { __VA_ARGS__; } @catch (NSException *e) { sFailed = [NSString stringWithFormat:@"%@ %@", e.name, e.reason]; }
static id Of(id o, NSString *key) { @try { return [o valueForKey:key]; } @catch (NSException *e) { return nil; } }
static void Counted(void) { static BOOL once; if (!once) { once = YES; RGGuardHomePart(); } }

static void After(double t, void (^b)(void)) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ TRY(b()); }); }

// MARK: what is chosen

// style, and in it: dark: 0 always, 1 auto; clear and tint: 0 light, 1 dark, 2 auto, clear also 3: `deep`, from 0 (light) to 1 (dark)
typedef NS_ENUM(int, RGChoice) { RGChoiceDefault, RGChoiceDark, RGChoiceClear, RGChoiceTinted };
static struct { int style, dark, clear, tint, source, colour; float hue, strength, deep; BOOL dim, large; } sSet;   // dark: 0 always, 1 auto. tint: 0 light, 1 dark, 2 auto. source: 0 wallpaper, 1 the sliders

// What that means right now. Folder pictures are made in the background: they only read these.
static _Atomic int sLook, sRGB;   // in Clear the first part of sRGB is how dark it is
static uint64_t Key(void) { int l = sLook; return (uint64_t)l | (l >= RGIconClear ? (uint64_t)(sRGB & 0xFFFFFF) << 8 : 0); }

static BOOL SystemDark(void) { return UIScreen.mainScreen.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark; }
static float Deep(void) { return sSet.clear == 3 ? sSet.deep : sSet.clear == 2 ? SystemDark() : sSet.clear; }
static int DeepRGB(float d) { return (int)lroundf(d * 51) * 5 << 16; }   // in 51 steps, each is a set of pictures
static void Work_out(void) {
    int s = RG.enabled ? sSet.style : 0;
    sRGB = s == RGChoiceClear ? DeepRGB(Deep()) : sSet.colour;
    sLook = s == RGChoiceDark ? (sSet.dark && !SystemDark() ? RGIconPlain : RGIconDark) : s == RGChoiceClear ? RGIconClear :
            s == RGChoiceTinted ? (sSet.tint == 1 || (sSet.tint == 2 && SystemDark()) ? RGIconTintDark : RGIconTintLight) : RGIconPlain;
}

static int Int(NSString *k, int d, int max) {
    id v = CFBridgingRelease(CFPreferencesCopyValue((__bridge CFStringRef)k, (__bridge CFStringRef)kRGDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost));
    return [v respondsToSelector:@selector(intValue)] ? MIN(MAX([v intValue], 0), max) : d;
}
static void Load(void) {
    CFPreferencesSynchronize((__bridge CFStringRef)kRGDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    sSet.style = Int(@"iconStyle", 0, 3); sSet.dark = Int(@"iconDark", 0, 1); sSet.tint = Int(@"iconTint", 0, 2); sSet.clear = Int(@"iconClear", 0, 3); sSet.deep = Int(@"iconDeep", 500, 1000) / 1000.f;
    sSet.source = Int(@"iconSource", 1, 1); sSet.colour = Int(@"iconColour", 0x60E7D8, 0xFFFFFF);
    sSet.hue = Int(@"iconHue", 500, 1000) / 1000.f; sSet.strength = Int(@"iconStrength", 1000, 1000) / 1000.f;
    sSet.dim = Int(@"iconDim", sSet.style != 0, 1); sSet.large = Int(@"iconLarge", 0, 1);
}
static void Save(void) {
    NSDictionary *d = @{ @"iconStyle": @(sSet.style), @"iconDark": @(sSet.dark), @"iconTint": @(sSet.tint), @"iconClear": @(sSet.clear), @"iconDeep": @((int)lroundf(sSet.deep * 1000)), @"iconSource": @(sSet.source), @"iconColour": @(sSet.colour),
                         @"iconHue": @((int)lroundf(sSet.hue * 1000)), @"iconStrength": @((int)lroundf(sSet.strength * 1000)), @"iconDim": @((int)sSet.dim), @"iconLarge": sSet.large ? @YES : @NO };
    for (NSString *k in d) CFPreferencesSetValue((__bridge CFStringRef)k, (__bridge CFNumberRef)d[k], (__bridge CFStringRef)kRGDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesSynchronize((__bridge CFStringRef)kRGDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
}

static UIColor *Colour(int rgb) { return [UIColor colorWithRed:(rgb >> 16 & 255) / 255. green:(rgb >> 8 & 255) / 255. blue:(rgb & 255) / 255. alpha:1]; }
static void Parts(int rgb, float *c) { for (int k = 0; k < 3; k++) c[k] = (rgb >> (16 - 8 * k) & 255) / 255.f; }

// MARK: the pictures

static char kCopy, kOurs;
static _Atomic int sMade, sNoPlate, sCells;

// A copy in the chosen style, kept with the picture it was made from. The same picture if there is nothing to do.
static CGImageRef Styled(CGImageRef src) CF_RETURNS_NOT_RETAINED;
static CGImageRef Styled(CGImageRef src) {
    int look = sLook;
    if (!src || look == RGIconPlain || CFGetTypeID(src) != CGImageGetTypeID() || objc_getAssociatedObject((__bridge id)src, &kOurs)) return src;
    uint64_t key = Key();
    NSArray *had = objc_getAssociatedObject((__bridge id)src, &kCopy);
    if (had && [had[0] unsignedLongLongValue] == key) return (__bridge CGImageRef)had[1];
    size_t n = CGImageGetWidth(src);
    if (n != CGImageGetHeight(src) || n < 24 || n > 1100) return src;
    unsigned char *px = calloc(n * n, 4);
    if (!px) return src;
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(px, n, n, 8, n * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGImageRef out = NULL;
    if (c) {
        CGContextDrawImage(c, CGRectMake(0, 0, n, n), src);
        CGContextFlush(c);
        float t[3]; Parts((int)(key >> 8), t);
        int r = RGIconArt(px, (int)n, look, t);
        if (r) out = CGBitmapContextCreateImage(c);
        if (r == 1) sNoPlate++;
        CGContextRelease(c);
    }
    CGColorSpaceRelease(cs); free(px);
    if (!out) return src;
    sMade++;
    objc_setAssociatedObject((__bridge id)out, &kOurs, @(key), OBJC_ASSOCIATION_RETAIN);
    objc_setAssociatedObject((__bridge id)src, &kCopy, @[ @(key), (__bridge id)out ], OBJC_ASSOCIATION_RETAIN);
    return (CGImageRef)CFAutorelease(out);   // the picture it was made from holds it. Whoever shows it retains it too
}
static UIImage *StyledImage(UIImage *i) {
    if (![i isKindOfClass:UIImage.class]) return i;
    CGImageRef a = i.CGImage, b = Styled(a);
    return !b || a == b ? i : [UIImage imageWithCGImage:b scale:i.scale orientation:i.imageOrientation];
}

// MARK: icons

static NSHashTable *sIcons, *sBadges, *sFolders;
static __weak UIWindow *sWindow;
static id (*sContents)(id, SEL);   // iOS's own answer
static IMP sSwapped;               // ours
static void Shade(void);

static BOOL Folder(UIView *v) { static Class c; if (!c) c = NSClassFromString(@"SBFolderIconImageView"); return c && [v isKindOfClass:c]; }
static BOOL Clock(UIView *v) { return [NSStringFromClass(v.class) containsString:@"Clock"]; }

// All colours through three sums and a constant: for what isn't one picture (the clock with its hands, the badge).
typedef struct { float m[20]; } RGMatrix;
static id Filter(RGMatrix m) {
    Class F = NSClassFromString(@"CAFilter");
    SEL make = NSSelectorFromString(@"filterWithType:"), wrap = NSSelectorFromString(@"valueWithCAColorMatrix:");
    if (![F respondsToSelector:make] || ![NSValue respondsToSelector:wrap]) return nil;
    id f = ((id (*)(Class, SEL, NSString *))objc_msgSend)(F, make, @"colorMatrix");
    [f setValue:((NSValue *(*)(Class, SEL, RGMatrix))objc_msgSend)(NSValue.class, wrap, m) forKey:@"inputColorMatrix"];
    return f;
}
static char kFilter;
static void Tone(UIView *v, BOOL badge) {
    int look = sLook;
    uint64_t want = look < RGIconClear ? 0 : Key();
    NSArray *had = objc_getAssociatedObject(v, &kFilter);
    NSArray *now = v.layer.filters;
    if (!want) {
        if (had && now.count == 1 && now[0] == had[1]) v.layer.filters = nil;
        if (had) objc_setAssociatedObject(v, &kFilter, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (had && [had[0] unsignedLongLongValue] == want && now.count) return;
    if (now.count && !(had && now[0] == had[1])) return;   // iOS is using it (an icon being pressed)
    float t[3], from[3], to[3]; Parts((int)(want >> 8), t);
    for (int k = 0; k < 3; k++) {
        if (look == RGIconClear) { from[k] = badge ? 1 : .07f - .04f * t[0]; to[k] = badge ? .25f : .92f; }
        else if (look == RGIconTintLight) { from[k] = badge ? t[k] * .35f + .65f : RGTintPlate(t, k); to[k] = badge ? t[k] * .22f : t[k] * .47f + .53f; }
        else { from[k] = badge ? t[k] : t[k] * .15f; to[k] = badge ? .08f : t[k]; }
    }
    RGMatrix m = {{0}};
    for (int k = 0; k < 3; k++) {
        float *row = m.m + 5 * k, d = to[k] - from[k];
        if (badge) { row[1] = d / .77f; row[4] = from[k] - d * .23f / .77f; }   // iOS's red has .23 of green, the number is white
        else { row[0] = .299f * d; row[1] = .587f * d; row[2] = .114f * d; row[4] = from[k]; }
    }
    m.m[18] = 1;
    id f = Filter(m);
    if (!f) return;
    v.layer.filters = @[ f ];
    objc_setAssociatedObject(v, &kFilter, @[ @(want), f ], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// A widget. Its own process draws it, so all there is to change is the colour of the finished picture: white and
// greys in Clear, on the glass that is behind it already; white on the colour in Tinted, or the colour on nearly
// black. In Dark and Default widgets keep their look, and in all styles those with people's pictures keep theirs.
static int sToned;
void RGIconWidgetTone(UIView *v, NSString *app) {
    int look = sLook;
    NSString *a = [app isKindOfClass:NSString.class] ? app.lowercaseString : @"";
    for (NSString *n in @[ @"people", @"contact", @"whatsapp", @"mobileslideshow" ]) if ([a containsString:n]) look = RGIconPlain;
    BOOL notes = [a containsString:@"notes"];   // its yellow band would be as light as the word on it
    uint64_t want = look < RGIconClear ? 0 : Key();
    NSArray *had = objc_getAssociatedObject(v, &kFilter), *now = v.layer.filters;
    if (!want) {
        if (had && now.count == 1 && now[0] == had[1]) v.layer.filters = nil;
        if (had) objc_setAssociatedObject(v, &kFilter, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (had && [had[0] unsignedLongLongValue] == want && now.count) return;
    if (now.count && !(had && now[0] == had[1])) return;   // it has some of its own
    float t[3], w[3] = { .3f, .45f, .25f }; Parts((int)(want >> 8), t);
    if (notes) { w[0] = 0; w[1] = .3f; w[2] = .7f; }
    RGMatrix m = {{0}};
    for (int k = 0; k < 3; k++) {
        float base = look == RGIconTintLight ? RGTintPlate(t, k) : 0, top = look == RGIconTintDark ? t[k] : 1;
        for (int j = 0; j < 3; j++) m.m[5 * k + j] = w[j] * 1.25f * (top - base);   // a colour as light as a grey, white stays white
        m.m[5 * k + 4] = base;
    }
    if (look == RGIconTintDark) for (int i = 0; i < 15; i++) m.m[i] /= 1.25f;   // or the colour would turn pale past white
    m.m[18] = 1;
    id f = Filter(m);
    if (!f) return;
    v.layer.filters = @[ f ]; sToned++;
    objc_setAssociatedObject(v, &kFilter, @[ @(want), f ], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

BOOL RGIconWidgetGlass(void) { return sLook >= RGIconClear; }

// Behind a widget, over the glass.
UIColor *RGIconWidgetColour(void) {
    int look = sLook;
    if (look < RGIconClear) return nil;
    float t[3]; Parts(sRGB, t);
    if (look == RGIconClear) return [UIColor colorWithWhite:.07 - .05 * t[0] alpha:.67 + .2 * t[0]];   // measured: * .33 + 12, the dark one * .13 + 4.5
    float p[3];
    for (int k = 0; k < 3; k++) p[k] = look == RGIconTintLight ? RGTintPlate(t, k) : t[k] * .13f;
    return [UIColor colorWithRed:p[0] green:p[1] blue:p[2] alpha:.96];
}

// What is on the layer already, put there by whatever way iOS takes.
static void Apply(UIView *v) {
    if (Folder(v)) return;
    if (Clock(v)) { Tone(v, NO); return; }
    id now = v.layer.contents;
    SEL s = NSSelectorFromString(@"contentsImage");
    if (!now || !sContents || class_getMethodImplementation(v.class, s) != sSwapped) return;   // a kind of icon that draws itself in a way of its own
    BOOL picture = CFGetTypeID((__bridge CFTypeRef)now) == CGImageGetTypeID();
    NSNumber *ours = picture ? objc_getAssociatedObject(now, &kOurs) : nil;
    if (ours ? ours.unsignedLongLongValue == Key() : sLook == RGIconPlain) return;
    UIImage *own = sContents(v, s);
    CGImageRef want = [own isKindOfClass:UIImage.class] ? Styled(own.CGImage) : NULL;
    if (!want || (__bridge id)want == now) return;
    Counted();
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    v.layer.contents = (__bridge id)want;
    [CATransaction commit];
}

static void Seen(UIView *v) {
    if (!v.window) return;
    [Folder(v) ? sFolders : sIcons addObject:v];
    if (!sWindow && [NSStringFromClass(v.window.class) containsString:@"HomeScreen"]) { sWindow = v.window; Shade(); }
    Apply(v);
}

static BOOL OnScreen(UIView *v) { UIWindow *w = v.window; return w && CGRectIntersectsRect([v convertRect:v.bounds toView:nil], w.bounds); }

// The pictures of closed folders. iOS 17 keeps them, and once more every small icon in them, and has no way to
// throw all away: the small ones are emptied here, then iOS draws each folder anew and tells its views.
static int sFoldersDrawn;
static id Kept(id o, const char *name) { Ivar i = o ? class_getInstanceVariable([o class], name) : NULL; const char *t = i ? ivar_getTypeEncoding(i) : NULL; return t && t[0] == '@' ? object_getIvar(o, i) : nil; }
static void Rebuild(NSHashTable *caches) {
    SEL again = NSSelectorFromString(@"rebuildImagesForFolderIcon:"), wait = NSSelectorFromString(@"setMiniGridImageLoadingAsynchronous:"), tell = NSSelectorFromString(@"informObserversOfUpdateForAllFolderIcons");
    NSHashTable *stores = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality], *icons = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    for (id c in caches.allObjects) [stores addObject:[c respondsToSelector:NSSelectorFromString(@"sharedCache")] ? Of(c, @"sharedCache") ?: c : c];
    for (UIView *v in sFolders.allObjects) { id i = Of(v, @"icon"); if (i) [icons addObject:i]; }
    sFoldersDrawn = 0;
    for (id c in stores.allObjects) {
        NSMapTable *small = Kept(c, "_cachedMiniGridImages"), *large = Kept(c, "_cachedFolderImages");
        if ([small isKindOfClass:NSMapTable.class]) [small removeAllObjects];
        NSHashTable *mine = [icons copy];
        if ([large isKindOfClass:NSMapTable.class]) for (id k in large.keyEnumerator.allObjects) if ([k respondsToSelector:NSSelectorFromString(@"folder")]) [mine addObject:k];
        if (![c respondsToSelector:again]) continue;
        // At once, or grey squares would show until the small icons have been loaded.
        BOOL late = [c respondsToSelector:wait] && [Of(c, @"miniGridImageLoadingAsynchronous") boolValue];
        if (late) ((void (*)(id, SEL, BOOL))objc_msgSend)(c, wait, NO);
        @try { for (id k in mine.allObjects) { ((void (*)(id, SEL, id))objc_msgSend)(c, again, k); sFoldersDrawn++; } }
        @finally { if (late) ((void (*)(id, SEL, BOOL))objc_msgSend)(c, wait, YES); }
    }
    for (id c in caches.allObjects) if ([c respondsToSelector:tell]) ((void (*)(id, SEL))objc_msgSend)(c, tell);
}

// `all`: also the other pages and the small pictures in folders. While a slider moves, only what can be seen.
static void Refresh(BOOL all) {
    TRY({
        Work_out(); Shade();
        for (UIView *v in sIcons.allObjects) if (all || OnScreen(v)) Apply(v);
        for (UIView *v in sBadges.allObjects) if (all || OnScreen(v)) Tone(v, YES);
        if (!all) { if (sLook == RGIconClear) RGRecolourClear(); return; }
        static uint64_t made; if (made == Key()) return;   // the folders have them already
        made = Key();
        NSHashTable *caches = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
        for (UIView *v in sFolders.allObjects) {
            SEL s = NSSelectorFromString(@"_folderIconImageCache");
            id c = [v respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(v, s) : Of(Of(v, @"iconView"), @"folderIconImageCache");
            if (c) [caches addObject:c];
        }
        Rebuild(caches);
        RGRefreshHomeGlass();
    });
}
// The rest follows when nothing has changed for a moment.
static void Changed(void) {
    static int turn; int mine = ++turn;
    static CFTimeInterval last; CFTimeInterval now = CACurrentMediaTime();
    if (now - last > .08) { last = now; Refresh(NO); }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), dispatch_get_main_queue(), ^{ if (mine == turn) { Refresh(YES); Save(); } });
}

UIColor *RGIconFolderColour(void) {   // behind the small icons of a closed folder
    int look = sLook; if (look < RGIconClear) return nil;
    float t[3], k = look == RGIconTintLight ? .62f : .30f; Parts(sRGB, t);
    if (look == RGIconClear) {   // measured: light grey (202 on 149), the dark one like the icons (22)
        float a = .52f + .35f * t[0], lit = .52f - .503f * t[0];
        return [UIColor colorWithWhite:lit / a alpha:a];
    }
    return [UIColor colorWithRed:t[0] * k green:t[1] * k blue:t[2] * k alpha:.85];
}

// MARK: the wallpaper, a little darker (measured: 9 %)

@interface RGIconShade : UIView
@end
@implementation RGIconShade
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e { return nil; }
- (void)traitCollectionDidChange:(UITraitCollection *)old {   // Auto
    [super traitCollectionDidChange:old];
    if (old && old.userInterfaceStyle != self.traitCollection.userInterfaceStyle) dispatch_async(dispatch_get_main_queue(), ^{ Refresh(YES); });
}
@end
static void Shade(void) {
    static RGIconShade *s;
    UIWindow *w = sWindow; if (!w) return;
    if (!s) {
        s = [[RGIconShade alloc] initWithFrame:w.bounds];
        s.userInteractionEnabled = NO; s.accessibilityElementsHidden = YES; s.backgroundColor = UIColor.blackColor; s.alpha = 0;
        s.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    }
    if (s.superview != w) { s.frame = w.bounds; [w insertSubview:s atIndex:0]; }
    CGFloat a = RG.enabled && sSet.dim ? .09 : 0;
    if (fabs(s.alpha - a) > .001) [UIView animateWithDuration:.3 animations:^{ s.alpha = a; }];
}

// MARK: Customise

// The rainbow, read off the SE from left to right.
static const int kRainbow[17] = { 0xFF0E0E, 0xFC4A1E, 0xF5C83D, 0xDDED46, 0xA5E849, 0x70E34D, 0x5FE573, 0x61E5AD, 0x5EE4DE, 0x3BB9EB, 0x1C93EC, 0x1A75ED, 0x5669EC, 0x9F5FEB, 0xC34FC0, 0xD53C7D, 0xE23052 };
static int Between(int a, int b, float t) { int o = 0; for (int s = 16; s >= 0; s -= 8) o |= (int)lroundf((a >> s & 255) * (1 - t) + (b >> s & 255) * t) << s; return o; }
static int Rainbow(float t) { t = MIN(MAX(t, 0), 1) * 16; int i = MIN((int)t, 15); return Between(kRainbow[i], kRainbow[i + 1], t - i); }

@interface RGIconBar : UIControl
@property (nonatomic) float value;
- (void)colours:(NSArray *)c knob:(UIColor *)k;
@end
@implementation RGIconBar { CAGradientLayer *_g; UIView *_knob, *_in; }
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        _g = [CAGradientLayer layer]; _g.startPoint = CGPointMake(0, .5); _g.endPoint = CGPointMake(1, .5); _g.cornerRadius = f.size.height / 2; _g.frame = self.bounds;
        [self.layer addSublayer:_g];
        _knob = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 32, 32)]; _in = [[UIView alloc] initWithFrame:CGRectMake(2.4, 2.4, 27.2, 27.2)];
        _knob.backgroundColor = UIColor.whiteColor; _knob.layer.cornerRadius = 16; _in.layer.cornerRadius = 13.6; _knob.userInteractionEnabled = NO;
        [_knob addSubview:_in]; [self addSubview:_knob];
        self.isAccessibilityElement = YES;
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    [CATransaction begin]; [CATransaction setDisableActions:YES]; _g.frame = self.bounds; [CATransaction commit];
    _knob.center = CGPointMake(16 + _value * (self.bounds.size.width - 32), self.bounds.size.height / 2);
}
- (void)setValue:(float)v { _value = MIN(MAX(v, 0), 1); [self setNeedsLayout]; }
- (void)colours:(NSArray *)c knob:(UIColor *)k { [CATransaction begin]; [CATransaction setDisableActions:YES]; _g.colors = c; [CATransaction commit]; _in.backgroundColor = k; }
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)e { return CGRectContainsPoint(CGRectInset(self.bounds, -10, -8), p); }
- (void)to:(UITouch *)t { self.value = ([t locationInView:self].x - 16) / (self.bounds.size.width - 32); [self sendActionsForControlEvents:UIControlEventValueChanged]; }
- (BOOL)beginTrackingWithTouch:(UITouch *)t withEvent:(UIEvent *)e { [self to:t]; return YES; }
- (BOOL)continueTrackingWithTouch:(UITouch *)t withEvent:(UIEvent *)e { [self to:t]; return YES; }
@end

// The magnifier of the eyedropper: only the wallpaper is there to pick from, as on iOS 27.
@interface RGIconLoupe : UIView
@property (nonatomic, copy) void (^picked)(int rgb);   // -1: nothing
- (void)done:(int)rgb;
- (instancetype)initWithFrame:(CGRect)f picture:(CGImageRef)cg;
@end
@implementation RGIconLoupe { UIView *_glass; NSMutableArray<UIView *> *_cells; unsigned char *_px; size_t _w, _h; int _now; }
- (instancetype)initWithFrame:(CGRect)f picture:(CGImageRef)cg {
    if ((self = [super initWithFrame:f])) {
        _w = CGImageGetWidth(cg); _h = CGImageGetHeight(cg); _px = calloc(_w * _h, 4); _now = -1;
        CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef c = _px ? CGBitmapContextCreate(_px, _w, _h, 8, _w * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast) : NULL;
        if (c) { CGContextDrawImage(c, CGRectMake(0, 0, _w, _h), cg); CGContextRelease(c); }
        CGColorSpaceRelease(cs);
        _glass = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 124, 124)]; _glass.userInteractionEnabled = NO;
        _glass.layer.cornerRadius = 62; _glass.clipsToBounds = YES; _glass.backgroundColor = [UIColor colorWithWhite:1 alpha:1];
        _cells = [NSMutableArray new];
        const CGFloat one = 13.8, line = 1 / UIScreen.mainScreen.scale;
        for (int i = 0; i < 81; i++) {
            UIView *v = [[UIView alloc] initWithFrame:CGRectMake(62 + (i % 9 - 4.5) * one + line, 62 + (i / 9 - 4.5) * one + line, one - line, one - line)];
            [_glass addSubview:v]; [_cells addObject:v];
        }
        UIView *ring = [[UIView alloc] initWithFrame:_glass.bounds], *mid = [[UIView alloc] initWithFrame:CGRectMake(53.5, 53.5, 17, 17)];
        ring.layer.cornerRadius = 62; ring.layer.borderWidth = 5; mid.layer.borderWidth = 3.5; mid.layer.cornerRadius = 2;
        for (UIView *v in @[ ring, mid ]) { v.layer.borderColor = UIColor.whiteColor.CGColor; [_glass addSubview:v]; }
        [self addSubview:_glass];
        [self look:CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f))];
    }
    return self;
}
- (void)dealloc { free(_px); }
- (int)at:(CGPoint)p {   // average of a square of 3 points
    if (!_px || !_w || !_h) return -1;
    CGFloat s = _w / self.bounds.size.width; long x = lround(p.x * s), y = lround(p.y * s), n = 0; long sum[3] = {0};
    for (long j = y - 2; j <= y + 2; j++) for (long i = x - 2; i <= x + 2; i++) if (i >= 0 && j >= 0 && i < (long)_w && j < (long)_h) { n++; for (int k = 0; k < 3; k++) sum[k] += _px[4 * (j * (long)_w + i) + k]; }
    return n ? (int)(sum[0] / n) << 16 | (int)(sum[1] / n) << 8 | (int)(sum[2] / n) : -1;
}
- (void)look:(CGPoint)p {
    p.x = MIN(MAX(p.x, 0), self.bounds.size.width - 1); p.y = MIN(MAX(p.y, 0), self.bounds.size.height - 1);
    _glass.center = p; _now = [self at:p];
    for (int i = 0; i < 81; i++) { int c = [self at:CGPointMake(p.x + (i % 9 - 4) * 2, p.y + (i / 9 - 4) * 2)]; _cells[i].backgroundColor = c < 0 ? UIColor.blackColor : Colour(c); }
}
- (void)touchesBegan:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self look:[t.anyObject locationInView:self]]; }
- (void)touchesMoved:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self look:[t.anyObject locationInView:self]]; }
- (void)done:(int)c { void (^b)(int) = _picked; _picked = nil; if (b) b(c); }
- (void)touchesEnded:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self look:[t.anyObject locationInView:self]]; [self done:_now]; }
- (void)touchesCancelled:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self done:-1]; }
@end

static UIImage *Symbol(NSArray<NSString *> *names, CGFloat size, UIImageSymbolWeight weight) {   // the first one this iOS has
    UIImageSymbolConfiguration *c = [UIImageSymbolConfiguration configurationWithPointSize:size weight:weight];
    for (NSString *n in names) { UIImage *i = [UIImage systemImageNamed:n withConfiguration:c]; if (i) return i; }
    return nil;
}

// The small icon above each name: a cloud and a sun of our own.
static UIImage *Sample(int look, int rgb) {
    const int n = 171; unsigned char *px = calloc(n * n, 4);
    if (!px) return nil;
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(px, n, n, 8, n * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    UIImage *out = nil;
    if (c) {
        CGContextSaveGState(c);
        CGPathRef shape = CGPathCreateCopy([UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, n, n) cornerRadius:n * .235].CGPath);
        CGContextAddPath(c, shape); CGContextClip(c); CGPathRelease(shape);
        CGGradientRef g = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)@[ (id)Colour(0x419BFF).CGColor, (id)Colour(0x1969E1).CGColor ], NULL);
        CGContextDrawLinearGradient(c, g, CGPointMake(0, n), CGPointZero, 0); CGGradientRelease(g);
        CGContextTranslateCTM(c, 0, n); CGContextScaleCTM(c, n / 60., -n / 60.);
        void (^ball)(CGFloat, CGFloat, CGFloat) = ^(CGFloat x, CGFloat y, CGFloat r) { CGContextFillEllipseInRect(c, CGRectMake(x - r, y - r, 2 * r, 2 * r)); };
        CGContextSetFillColorWithColor(c, Colour(0xFFBE14).CGColor); ball(40, 23, 11.5);
        CGContextSetFillColorWithColor(c, Colour(0xEBF3FF).CGColor); ball(20, 37, 9); ball(30, 31, 11.5); ball(41, 38, 8); CGContextFillRect(c, CGRectMake(20, 36, 21, 10));
        CGContextRestoreGState(c); CGContextFlush(c);
        float t[3]; Parts(rgb, t);
        if (look != RGIconPlain) RGIconArt(px, n, look, t);
        CGImageRef i = CGBitmapContextCreateImage(c);
        if (i) { out = [UIImage imageWithCGImage:i scale:3 orientation:UIImageOrientationUp]; CGImageRelease(i); }
        CGContextRelease(c);
    }
    CGColorSpaceRelease(cs); free(px);
    return out;
}

static __weak RGIconLoupe *sLoupe;
static BOOL sCanGrow;
@interface RGIconSheet : UIView
@end
@implementation RGIconSheet { UIView *_panel, *_body, *_mark, *_choice; UIButton *_sun, *_size; NSMutableArray<UIButton *> *_names, *_rows; NSMutableArray<UIImageView *> *_samples; RGIconBar *_hue, *_strength, *_deep; UIButton *_wall, *_pipette; NSArray<UIView *> *_tint; int _wallColour; }

static __weak RGIconSheet *sSheet;

static CGFloat Height(void) { return sSet.style == RGChoiceDefault ? 204 : sSet.style == RGChoiceTinted ? 454 : sSet.style == RGChoiceClear ? 320 : 267; }

- (UIButton *)word:(NSString *)t tag:(int)tag size:(CGFloat)size do:(SEL)s {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setTitle:t forState:UIControlStateNormal]; b.tag = tag; b.titleLabel.font = [UIFont systemFontOfSize:size weight:UIFontWeightMedium];
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    [b addTarget:self action:s forControlEvents:UIControlEventTouchUpInside]; [_body addSubview:b];
    return b;
}

- (instancetype)initWithFrame:(CGRect)f {
    if (!(self = [super initWithFrame:f])) return nil;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark; self.accessibilityViewIsModal = YES;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _wallColour = -1;
    UIViewAutoresizing both = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _panel = [UIView new]; [self addSubview:_panel];
    CGFloat W = MIN(f.size.width - 16, 420), mid = W / 2;
    _panel.frame = CGRectMake((f.size.width - W) / 2, f.size.height, W, Height());
    UIView *blur = RGBlurView(13), *fill = [[UIView alloc] initWithFrame:_panel.bounds];
    if (UIAccessibilityIsReduceTransparencyEnabled()) blur = nil;
    fill.backgroundColor = [UIColor colorWithWhite:.168 alpha:blur ? .7 : 1]; fill.layer.borderColor = [UIColor colorWithWhite:1 alpha:.16].CGColor; fill.layer.borderWidth = .7;
    _body = [[UIView alloc] initWithFrame:_panel.bounds]; _body.clipsToBounds = YES;
    if (blur) { blur.frame = _panel.bounds; [_panel addSubview:blur]; }
    [_panel addSubview:fill]; [_panel addSubview:_body];
    for (UIView *v in _panel.subviews) { v.autoresizingMask = both; v.layer.cornerRadius = 46; v.layer.cornerCurve = kCACornerCurveContinuous; }

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(70, 22, W - 140, 28)];
    title.text = @"Customise"; title.textAlignment = NSTextAlignmentCenter; title.textColor = UIColor.whiteColor; title.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    [_body addSubview:title];
    _sun = [UIButton buttonWithType:UIButtonTypeCustom]; _sun.frame = CGRectMake(15, 14, 44, 44); _sun.tintColor = [UIColor colorWithWhite:1 alpha:.75]; _sun.accessibilityLabel = @"Dim Wallpaper";
    [_sun addTarget:self action:@selector(sun) forControlEvents:UIControlEventTouchUpInside]; [_body addSubview:_sun];

    if (sCanGrow) {   // two squares, the chosen size is filled
        _size = [UIButton buttonWithType:UIButtonTypeCustom]; _size.frame = CGRectMake(W - 62, 14, 52, 44); _size.accessibilityLabel = @"Large Icons";
        for (int i = 0; i < 2; i++) {
            UIView *q = [[UIView alloc] initWithFrame:i ? CGRectMake(23, 12.7, 17.5, 17.5) : CGRectMake(11, 20.3, 10, 10)];
            q.layer.cornerRadius = i ? 4.6 : 2.8; q.layer.cornerCurve = kCACornerCurveContinuous; q.layer.borderColor = [UIColor colorWithWhite:1 alpha:.75].CGColor; q.userInteractionEnabled = NO; [_size addSubview:q];
        }
        [_size addTarget:self action:@selector(size) forControlEvents:UIControlEventTouchUpInside]; [_body addSubview:_size];
    }

    _mark = [UIView new]; _mark.backgroundColor = [UIColor colorWithWhite:1 alpha:.12]; _mark.layer.cornerRadius = 14; [_body addSubview:_mark];
    _choice = [UIView new]; _choice.backgroundColor = [UIColor colorWithWhite:1 alpha:.14]; _choice.layer.cornerRadius = 19; [_body addSubview:_choice];
    _names = [NSMutableArray new]; _samples = [NSMutableArray new]; _rows = [NSMutableArray new];
    NSArray *names = @[ @"Default", @"Dark", @"Clear", @"Tinted" ];
    CGFloat step = (W - 111) / 3;
    for (int i = 0; i < 4; i++) {
        CGFloat x = 55.5 + step * i;
        UIImageView *s = [[UIImageView alloc] initWithFrame:CGRectMake(x - 28.5, 89.5, 57, 57)]; [_body addSubview:s]; [_samples addObject:s];
        UIButton *b = [self word:names[i] tag:i size:14 do:@selector(style:)];
        b.frame = CGRectMake(x - step / 2, 85, step, 96.5); b.contentVerticalAlignment = UIControlContentVerticalAlignmentBottom;
        [_names addObject:b];
        s.image = Sample((int[]){ RGIconPlain, RGIconDark, RGIconClear, RGIconTintLight }[i], i == RGChoiceClear ? DeepRGB(Deep()) : sSet.colour);
    }
    for (int i = 0; i < 3; i++) [_rows addObject:[self word:@"" tag:i size:15 do:@selector(row:)]];

    _hue = [[RGIconBar alloc] initWithFrame:CGRectMake(27, 218, W - 54, 32)]; _strength = [[RGIconBar alloc] initWithFrame:CGRectMake(27, 272, W - 54, 32)];
    _hue.accessibilityLabel = @"Colour"; _strength.accessibilityLabel = @"Strength";
    for (RGIconBar *b in @[ _hue, _strength ]) { [b addTarget:self action:@selector(slid) forControlEvents:UIControlEventValueChanged]; [_body addSubview:b]; }
    _deep = [[RGIconBar alloc] initWithFrame:CGRectMake(27, 206, W - 54, 32)]; _deep.accessibilityLabel = @"Darkness";
    _deep.layer.cornerRadius = 16; _deep.layer.borderWidth = .7; _deep.layer.borderColor = [UIColor colorWithWhite:1 alpha:.2].CGColor;
    [_deep addTarget:self action:@selector(deepened) forControlEvents:UIControlEventValueChanged]; [_body addSubview:_deep];
    _wall = [UIButton buttonWithType:UIButtonTypeCustom]; _pipette = [UIButton buttonWithType:UIButtonTypeCustom];
    [_wall setImage:Symbol(@[ @"camera.macro", @"photo" ], 18, UIImageSymbolWeightRegular) forState:UIControlStateNormal]; [_pipette setImage:Symbol(@[ @"eyedropper" ], 17, UIImageSymbolWeightRegular) forState:UIControlStateNormal];
    _wall.accessibilityLabel = @"Colour of the Wallpaper"; _pipette.accessibilityLabel = @"Pick a Colour";
    [_wall addTarget:self action:@selector(wall) forControlEvents:UIControlEventTouchUpInside]; [_pipette addTarget:self action:@selector(pick) forControlEvents:UIControlEventTouchUpInside];
    int k = 0;
    for (UIButton *b in @[ _wall, _pipette ]) { b.frame = CGRectMake(mid + (k++ ? 39 : -39) - 23.5, 324.5, 47, 47); b.tintColor = UIColor.whiteColor; b.layer.cornerRadius = 23.5; b.layer.borderColor = UIColor.whiteColor.CGColor; [_body addSubview:b]; }
    _tint = @[ _hue, _strength, _wall, _pipette ];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pulled:)];
    [title addGestureRecognizer:pan]; title.userInteractionEnabled = YES;
    [self show];
    return self;
}

- (void)place { CGRect r = _panel.frame; r.size.height = Height(); r.origin.y = self.bounds.size.height - 8 - r.size.height; _panel.frame = r; }

- (void)show {
    int s = sSet.style; CGFloat W = _panel.bounds.size.width;
    UIImage *sun = sSet.dim ? Symbol(@[ @"sun.righthalf.filled", @"sun.max.fill" ], 20, UIImageSymbolWeightRegular) : Symbol(@[ @"sun.max" ], 20, UIImageSymbolWeightRegular);
    [_sun setImage:sun forState:UIControlStateNormal];
    for (int i = 0; i < (_size ? 2 : 0); i++) {
        BOOL full = i == (int)sSet.large; UIView *q = _size.subviews[i];
        q.backgroundColor = full ? [UIColor colorWithWhite:1 alpha:.75] : nil; q.layer.borderWidth = full ? 0 : 1.6;
    }
    _size.accessibilityTraits = UIAccessibilityTraitButton | (sSet.large ? UIAccessibilityTraitSelected : 0);
    for (int i = 0; i < 4; i++) {
        [_names[i] setTitleColor:[UIColor colorWithWhite:1 alpha:i == s ? 1 : .62] forState:UIControlStateNormal];
        _names[i].titleLabel.font = [UIFont systemFontOfSize:14 weight:i == s ? UIFontWeightSemibold : UIFontWeightMedium];
        _names[i].accessibilityTraits = UIAccessibilityTraitButton | (i == s ? UIAccessibilityTraitSelected : 0);
    }
    CGFloat x = CGRectGetMidX(_names[s].frame); _mark.frame = CGRectMake(x - 31.5, 159, 63, 28);

    NSArray *words = s == RGChoiceDark ? @[ @"Always", @"Auto" ] : s == RGChoiceTinted || s == RGChoiceClear ? @[ @"Light", @"Dark", @"Auto" ] : @[];
    int on = s == RGChoiceDark ? sSet.dark : s == RGChoiceClear ? sSet.clear : sSet.tint; CGFloat y = s == RGChoiceTinted ? 414 : s == RGChoiceClear ? 283 : 239, half = words.count == 2 ? 61 : 34, apart = words.count == 2 ? 126 : 72;
    for (int i = 0; i < 3; i++) {
        BOOL there = i < (int)words.count; UIButton *b = _rows[i]; b.alpha = there; b.userInteractionEnabled = there;
        if (!there) continue;
        [b setTitle:words[i] forState:UIControlStateNormal]; [b setTitleColor:[UIColor colorWithWhite:1 alpha:i == on ? 1 : .55] forState:UIControlStateNormal];
        b.frame = CGRectMake(W / 2 + (i - (words.count - 1) / 2.) * apart - half, y - 19, 2 * half, 38);
    }
    BOOL one = on < (int)words.count;   // not with a darkness of one's own
    _choice.alpha = one; if (one) _choice.frame = _rows[on].frame;
    for (UIView *v in _tint) { v.alpha = s == RGChoiceTinted; v.userInteractionEnabled = s == RGChoiceTinted; }
    _deep.alpha = s == RGChoiceClear; _deep.userInteractionEnabled = s == RGChoiceClear;
    [self colours]; [_deep layoutIfNeeded];
}

- (void)colours {
    int full = sSet.source ? Rainbow(sSet.hue) : sSet.colour;
    static NSArray *rainbow;
    if (!rainbow) { NSMutableArray *a = [NSMutableArray new]; for (int i = 0; i < 17; i++) [a addObject:(id)Colour(kRainbow[i]).CGColor]; rainbow = a; }
    _hue.value = sSet.hue; _strength.value = sSet.strength;
    [_hue colours:rainbow knob:Colour(sSet.source ? full : sSet.colour)];
    [_strength colours:@[ (id)UIColor.whiteColor.CGColor, (id)Colour(full).CGColor ] knob:Colour(sSet.colour)];
    UIColor *grey = [UIColor colorWithWhite:.55 alpha:1];
    _wall.backgroundColor = sSet.source ? grey : Colour(sSet.colour); _pipette.backgroundColor = sSet.source ? Colour(sSet.colour) : grey;
    _wall.layer.borderWidth = sSet.source ? 0 : 4; _pipette.layer.borderWidth = sSet.source ? 4 : 0;
    float deep = Deep(); _deep.value = deep;
    [_deep colours:@[ (id)[UIColor colorWithWhite:.62 alpha:1].CGColor, (id)[UIColor colorWithWhite:.05 alpha:1].CGColor ] knob:[UIColor colorWithWhite:.62 - .57 * deep alpha:1]];
    if (sSet.style == RGChoiceClear) _samples[2].image = Sample(RGIconClear, DeepRGB(Deep()));
    if (sSet.style == RGChoiceTinted) _samples[3].image = Sample(sSet.tint == 1 || (sSet.tint == 2 && SystemDark()) ? RGIconTintDark : RGIconTintLight, sSet.colour);
}

- (void)change { Refresh(NO); After(.05, ^{ Refresh(YES); Save(); }); [UIView animateWithDuration:.4 delay:0 usingSpringWithDamping:.88 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{ [self show]; [self place]; [self->_panel layoutIfNeeded]; } completion:nil]; }
- (void)style:(UIButton *)b { if (sSet.style == b.tag) return; sSet.style = (int)b.tag; sSet.dim = b.tag != RGChoiceDefault; [self change]; }   // as on the SE: Default without, the others with
- (void)row:(UIButton *)b { if (sSet.style == RGChoiceDark) sSet.dark = (int)b.tag; else if (sSet.style == RGChoiceClear) sSet.clear = (int)b.tag; else sSet.tint = (int)b.tag; [self change]; }
- (void)sun { sSet.dim = !sSet.dim; [self show]; Shade(); Save(); }
- (void)size { sSet.large = !sSet.large; [self show]; RGIconsLarge(sSet.large, YES); Save(); }
- (void)deepened {   // the ends are Light and Dark themselves
    float d = _deep.value; int was = sSet.clear;
    sSet.clear = d < .02f ? 0 : d > .98f ? 1 : 3; sSet.deep = d;
    if (sSet.clear != was) [self show]; else [self colours];
    Changed();
}
- (void)slid { sSet.source = 1; sSet.hue = _hue.value; sSet.strength = _strength.value; sSet.colour = Between(0xFFFFFF, Rainbow(sSet.hue), sSet.strength); [self colours]; Changed(); }

// Where a picked colour stands on the two sliders.
- (void)take:(int)c source:(int)source {
    float t[3]; Parts(c, t); CGFloat best = 9; float at = sSet.hue, big = MAX(MAX(t[0], t[1]), t[2]), low = MIN(MIN(t[0], t[1]), t[2]);
    if (big - low > .04) for (int i = 0; i <= 200; i++) {
        float r[3]; Parts(Rainbow(i / 200.f), r); float rb = MAX(MAX(r[0], r[1]), r[2]), rl = MIN(MIN(r[0], r[1]), r[2]); CGFloat d = 0;
        for (int k = 0; k < 3; k++) d += fabsf((t[k] - low) / (big - low) - (r[k] - rl) / (rb - rl));
        if (d < best) { best = d; at = i / 200.f; }
    }
    sSet.hue = at; sSet.strength = 1; sSet.source = source; sSet.colour = c;
    [self change];
}

// The Home Screen without its icons, for the picture. They stay away until `back` is called.
- (void)picture:(void (^)(CGImageRef, void (^back)(void)))use {
    UIWindow *w = self.window; NSMutableArray *hid = [NSMutableArray new];
    static UIImage *(*screen)(void); if (!screen) screen = (void *)dlsym(RTLD_DEFAULT, "_UICreateScreenUIImage");
    if (!w || !screen) return;
    for (UIView *v in w.subviews) if (v.alpha > 0 && !v.hidden) { [hid addObject:@[ v, @(v.alpha) ]]; v.alpha = 0; }
    void (^back)(void) = ^{ [UIView animateWithDuration:.25 animations:^{ for (NSArray *a in hid) ((UIView *)a[0]).alpha = [a[1] doubleValue]; }]; };
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 7), dispatch_get_main_queue(), ^{
        UIImage *i = nil;
        @try { i = CFBridgingRelease((__bridge CFTypeRef)screen()); } @catch (NSException *e) {}
        if (!i.CGImage) { back(); return; }
        @try { use(i.CGImage, back); } @catch (NSException *e) { back(); }
    });
}

- (void)wall {
    if (_wallColour >= 0) { [self take:_wallColour source:0]; return; }
    Class c = NSClassFromString(@"SBWallpaperController"); SEL one = NSSelectorFromString(@"sharedInstance"), avg = NSSelectorFromString(@"averageColorForVariant:");
    id o = [c respondsToSelector:one] ? ((id (*)(id, SEL))objc_msgSend)(c, one) : nil;
    UIColor *u = [o respondsToSelector:avg] ? ((id (*)(id, SEL, long long))objc_msgSend)(o, avg, 1) : nil;   // 1: the Home Screen's
    CGFloat r, g, b, a;
    if ([u isKindOfClass:UIColor.class] && [u getRed:&r green:&g blue:&b alpha:&a]) { [self wallIs:(float[]){ r, g, b }]; return; }
    __weak RGIconSheet *weak = self;
    [self picture:^(CGImageRef cg, void (^back)(void)) {
        back();
        unsigned char px[4] = {0};
        CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB); CGContextRef x = CGBitmapContextCreate(px, 1, 1, 8, 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
        if (x) { CGContextSetInterpolationQuality(x, kCGInterpolationHigh); CGContextDrawImage(x, CGRectMake(0, 0, 1, 1), cg); CGContextRelease(x); }
        CGColorSpaceRelease(cs);
        [weak wallIs:(float[]){ px[0] / 255.f, px[1] / 255.f, px[2] / 255.f }];
    }];
}
- (void)wallIs:(const float *)c {   // as bright as the sliders' colours; a grey one stays grey
    float big = MAX(MAX(MAX(c[0], c[1]), c[2]), .01f), low = MIN(MIN(c[0], c[1]), c[2]), up = (big - low) / big < .12f ? .545f / big : .92f / big; int v = 0;
    for (int k = 0; k < 3; k++) v = v << 8 | (int)lroundf(MIN(MAX(c[k] * up, 0), 1) * 255);
    _wallColour = v; [self take:v source:0];
}

- (void)pick {
    __weak RGIconSheet *weak = self; UIWindow *w = self.window;
    if (!w || sLoupe) return;
    [self picture:^(CGImageRef cg, void (^back)(void)) {
        RGIconLoupe *l = [[RGIconLoupe alloc] initWithFrame:w.bounds picture:cg];
        __weak RGIconLoupe *wl = sLoupe = l;
        l.picked = ^(int c) { [wl removeFromSuperview]; back(); if (c >= 0) [weak take:c source:1]; };
        [w addSubview:l];
    }];
}

- (void)pulled:(UIPanGestureRecognizer *)g {
    CGFloat y = MAX([g translationInView:self].y, 0);
    if (g.state == UIGestureRecognizerStateChanged) _panel.transform = CGAffineTransformMakeTranslation(0, y);
    else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
        if (y > 70 || [g velocityInView:self].y > 600) [self leave];
        else [UIView animateWithDuration:.3 animations:^{ self->_panel.transform = CGAffineTransformIdentity; }];
    }
}
- (void)touchesEnded:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { if (![_panel pointInside:[t.anyObject locationInView:_panel] withEvent:nil]) [self leave]; }
- (BOOL)accessibilityPerformEscape { [self leave]; return YES; }
- (void)come { [UIView animateWithDuration:.5 delay:0 usingSpringWithDamping:.86 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{ [self place]; } completion:nil]; }
- (void)leave {
    self.userInteractionEnabled = NO;
    [UIView animateWithDuration:.28 delay:0 options:UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionBeginFromCurrentState animations:^{ self->_panel.transform = CGAffineTransformMakeTranslation(0, self->_panel.bounds.size.height + 30); } completion:^(BOOL f) { [self removeFromSuperview]; }];
}
@end

static void Customise(UIWindow *w) {
    if (!w || sSheet.superview) return;
    Counted();
    RGIconSheet *s = [[RGIconSheet alloc] initWithFrame:w.bounds];
    sSheet = s;
    [w addSubview:s]; [s layoutIfNeeded]; [s come];
}

// MARK: + opens the menu

static char kMenu;
static void Press(UIButton *b) {
    UIControlEvents e = [objc_getAssociatedObject(b, &kMenu) unsignedIntegerValue] ?: UIControlEventTouchUpInside;
    [b sendActionsForControlEvents:e];
}
static UIControlEvents Listens(UIButton *b) {   // what iOS itself waits for on this button
    __block BOOL up = NO, primary = NO;
    [b enumerateEventHandlers:^(UIAction *a, id t, SEL s, UIControlEvents e, BOOL *stop) { if (e & UIControlEventTouchUpInside) up = YES; if (e & UIControlEventPrimaryActionTriggered) primary = YES; }];
    return up ? UIControlEventTouchUpInside : primary ? UIControlEventPrimaryActionTriggered : 0;
}
static UIButton *Find(UIView *v, NSString *name) {
    if ([NSStringFromClass(v.class) isEqualToString:name]) return (UIButton *)v;
    for (UIView *k in v.subviews) { UIButton *b = Find(k, name); if (b) return b; }
    return nil;
}
static void StopEditing(UIWindow *w) {
    UIButton *d = Find(w, @"SBHEditingDoneButton");
    if (![d isKindOfClass:UIButton.class]) return;
    UIControlEvents e = Listens(d); if (e) [d sendActionsForControlEvents:e];
}
static UIResponder *Pages(UIButton *b, SEL s) { for (UIResponder *r = b; r; r = r.nextResponder) if ([r respondsToSelector:s]) return r; return nil; }

void RGIconsMenu(UIButton *b) {
    if (@available(iOS 14.0, *)) {
        if (!RG.enabled || !b.window || objc_getAssociatedObject(b, &kMenu)) return;
        UIControlEvents e = Listens(b);
        if (!e) return;   // it works in a way that can't be started from here: + stays what it is
        objc_setAssociatedObject(b, &kMenu, @(e), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak UIButton *weak = b;
        SEL pages = NSSelectorFromString(@"enterPageManagementUIWithCompletionHandler:");
        UIImage *(^sym)(NSArray *) = ^UIImage *(NSArray *n) { return Symbol(n, 17, UIImageSymbolWeightRegular); };
        NSMutableArray *rows = [NSMutableArray new];
        [rows addObject:[UIAction actionWithTitle:@"Add Widget" image:sym(@[ @"widget.small.badge.plus", @"plus.square.on.square" ]) identifier:nil handler:^(UIAction *a) { After(.25, ^{ if (weak) Press(weak); }); }]];
        [rows addObject:[UIAction actionWithTitle:@"Customise" image:sym(@[ @"apps.iphone" ]) identifier:nil handler:^(UIAction *a) {
            UIWindow *w = weak.window;
            After(.15, ^{ StopEditing(w); }); After(.45, ^{ Customise(w); });
        }]];
        if (Pages(b, pages)) [rows addObject:[UIAction actionWithTitle:@"Edit Pages" image:sym(@[ @"rectangle.portrait.on.rectangle.portrait", @"square.on.square" ]) identifier:nil handler:^(UIAction *a) {
            After(.25, ^{ UIResponder *r = weak ? Pages(weak, pages) : nil; if (r) ((void (*)(id, SEL, id))objc_msgSend)(r, pages, ^{}); });
        }]];
        b.menu = [UIMenu menuWithTitle:@"" children:rows];
        b.showsMenuAsPrimaryAction = YES;
        sHooks = [sHooks stringByAppendingFormat:@"menu%d ", (int)rows.count];
    }
}

// MARK: start

static BOOL Contents(void) {
    Class c = NSClassFromString(@"SBIconImageView"); SEL s = NSSelectorFromString(@"contentsImage");
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    if (!m || method_getNumberOfArguments(m) != 2) return NO;
    char *back = method_copyReturnType(m); BOOL object = back && back[0] == '@'; free(back);
    if (!object) return NO;
    sContents = (void *)method_getImplementation(m);
    IMP now = imp_implementationWithBlock(^id(UIView *me) {   // also what flies when an app opens and what is lifted
        id i = sContents(me, s);
        @try { if (sLook != RGIconPlain && !Folder(me) && !Clock(me)) return StyledImage(i); } @catch (NSException *e) {}
        return i;
    });
    sSwapped = now;
    if (!class_addMethod(c, s, now, method_getTypeEncoding(m))) method_setImplementation(m, now);
    return YES;
}

static BOOL Updates(void) {
    Class c = NSClassFromString(@"SBIconImageView"); SEL s = NSSelectorFromString(@"updateImageAnimated:");
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    if (!m || method_getNumberOfArguments(m) != 3) return NO;
    void (*before)(id, SEL, BOOL) = (void *)method_getImplementation(m);
    IMP now = imp_implementationWithBlock(^(UIView *me, BOOL animated) { before(me, s, animated); TRY(Seen(me)); });
    if (!class_addMethod(c, s, now, method_getTypeEncoding(m))) method_setImplementation(m, now);
    return YES;
}

// The small icons in a folder: made from the styled picture instead of iOS's.
static BOOL Cells(void) {
    Class c = object_getClass(NSClassFromString(@"SBFolderIconImageCache")); SEL s = NSSelectorFromString(@"gridCellImageOfSize:forIconImage:");
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    if (!m || method_getNumberOfArguments(m) != 4) return NO;
    char *size = method_copyArgumentType(m, 2), *image = method_copyArgumentType(m, 3);
    BOOL fits = size && image && !strncmp(size, "{CGSize=", 8) && image[0] == '@';
    free(size); free(image);
    if (!fits) return NO;
    id (*before)(id, SEL, CGSize, id) = (void *)method_getImplementation(m);
    IMP now = imp_implementationWithBlock(^id(id me, CGSize z, id i) { sCells++; @try { i = StyledImage(i); } @catch (NSException *e) {} return before(me, s, z, i); });
    if (!class_addMethod(c, s, now, method_getTypeEncoding(m))) method_setImplementation(m, now);
    return YES;
}

void RGRefreshIcons(void) {
    if (!sIcons) return;
    int was = sSet.style; Load();
    if (sSet.style != was) { sSet.dim = sSet.style != RGChoiceDefault; Save(); }   // chosen in Settings
    Refresh(YES); [sSheet show];
    RGIconsLarge(RG.enabled && sSet.large, YES);
}

void RGStartIcons(void) {
    sIcons = [NSHashTable weakObjectsHashTable]; sBadges = [NSHashTable weakObjectsHashTable]; sFolders = [NSHashTable weakObjectsHashTable];
    Load();
    sRGB = sSet.style == RGChoiceClear ? DeepRGB(sSet.clear == 2 ? 0 : Deep()) : sSet.colour;
    dispatch_async(dispatch_get_main_queue(), ^{ Refresh(YES); });   // what "Auto" means can only be asked once UIKit runs
    sLook = sSet.style == RGChoiceClear ? RGIconClear : sSet.style == RGChoiceDark && !sSet.dark ? RGIconDark : sSet.style == RGChoiceTinted && sSet.tint < 2 ? (sSet.tint ? RGIconTintDark : RGIconTintLight) : RGIconPlain;
    if (!Contents()) { sIcons = nil; sLook = RGIconPlain; return; }
    sHooks = [sHooks stringByAppendingString:@"contents "];
    if (Updates()) sHooks = [sHooks stringByAppendingString:@"update "];
    if (Cells()) sHooks = [sHooks stringByAppendingString:@"cells "];
    for (NSString *m in @[ @"didMoveToWindow", @"layoutSubviews" ]) if (RGAfter(@"SBIconImageView", m, ^(UIView *v) { TRY(Seen(v)); })) sHooks = [sHooks stringByAppendingFormat:@"%@ ", m];
    if (RGAfter(@"SBIconBadgeView", @"layoutSubviews", ^(UIView *v) { TRY({ [sBadges addObject:v]; Tone(v, YES); RGIconSizeBadge(v); }); })) sHooks = [sHooks stringByAppendingString:@"badge "];
    sCanGrow = RGStartIconSize();
    RGIconsLarge(RG.enabled && sSet.large, NO);
    int token; notify_register_dispatch("com.apple.springboard.lockcomplete", &token, dispatch_get_main_queue(), ^(int t) { [sLoupe done:-1]; [sSheet removeFromSuperview]; });
}

NSString *RGIconsNote(void) {   // class names and numbers only
    NSCountedSet *n = [NSCountedSet new]; int window = 0;
    for (UIView *v in sIcons.allObjects) if (v.window) {
        window++; id c = v.layer.contents;
        [n addObject:[NSString stringWithFormat:@"%@ %@ %@", NSStringFromClass(v.class), !c ? @"nothing" : CFGetTypeID((__bridge CFTypeRef)c) != CGImageGetTypeID() ? NSStringFromClass([c class]) : objc_getAssociatedObject(c, &kOurs) ? @"styled" : @"own", NSStringFromCGSize(v.bounds.size)]];
    }
    NSMutableString *s = [NSMutableString stringWithFormat:@"icons style %d look %d dark %d clear %d %.2f tint %d dim %d hooks %@ widgets %d made %d without plate %d cells %d icons %d folders %d drawn %d badges %d error %@", sSet.style, sLook, sSet.dark, sSet.clear, sSet.deep, sSet.tint, sSet.dim, sHooks, sToned, sMade, sNoPlate, sCells, window, (int)sFolders.count, sFoldersDrawn, (int)sBadges.count, sFailed];
    for (NSString *k in n) [s appendFormat:@"\n   %d x %@", (int)[n countForObject:k], k];
    return s;
}
