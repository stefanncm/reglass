// The clock of the Lock Screen in glass, as on iOS 27: the wallpaper seen softly through the digits, a white
// (or the chosen colour) over it as strong as the slider says, and a light edge. iOS's own digits stay where
// they are, only out of sight; text, font and place are read from them. Nothing here takes a touch.
#import "RGShared.h"
#import <dlfcn.h>
#import <CoreText/CoreText.h>
#import "RGStretch.h"
#import <objc/runtime.h>
#import <objc/message.h>

#define TRY(...) @try { __VA_ARGS__; } @catch (NSException *e) { sFailed = [NSString stringWithFormat:@"%@ %@", e.name, e.reason]; }

static NSString *sFailed, *sHooks = @"", *sLast = @"-";
static NSHashTable<UIView *> *sTimes;   // CSProminentTimeView
static long long sAwake = LLONG_MIN;    // the backlight as it is while the phone is used
static char kClock;
static CGFloat sBottom;                 // where the tall digits end on the screen, 0: as iOS has it
static CGFloat sTop;                    // and where they begin
static BOOL sLow;                       // there are widgets under it
static CGFloat sBelow;                  // what they take up below the clock
static double sWeight = -1;             // of the digits last drawn; -1: the font's own digits were used
static double sNow = 1;                 // the height right now: lower than chosen while notifications need the room
static __weak UIViewController *sList;  // CSCombinedListViewController
static void Follow(void);
static UIView *Holder(UIView *screen);
static void Beat(void);
static BOOL sPoster;                    // this is the Customise page (RGPoster.x), not the Lock Screen
static BOOL sHost;                      // these are the small pictures of the wallpapers, in PosterBoard
static int sBeats;                      // changes that only the slow look has seen

static id Of(id o, NSString *key) { @try { return [o valueForKey:key]; } @catch (NSException *e) { return nil; } }

static long long Backlight(UITraitCollection *t) {
    SEL s = NSSelectorFromString(@"_backlightLuminance");
    return [t respondsToSelector:s] ? ((long long (*)(id, SEL))objc_msgSend)(t, s) : LLONG_MIN;
}
// The always-on display: the same digits, in plain colour without the glass.
// The brightest state seen so far is the phone in use; unspecified (-1) never counts as dim.
static BOOL Dim(UIView *v) {
    long long now = Backlight(v.traitCollection);
    if (now > sAwake) sAwake = now;
    return now >= 0 && now < sAwake;
}

// As on iOS 27, measured there: up to 3.93 times the height.
static BOOL sFirst = YES;   // the clock shows the first font of iOS's list
static double Taller(void) { return sFirst ? 1 + 2.93 * RG.clockTall : 1; }

// Only the first font can be made taller and wider, as on iOS 27. The others keep iOS's own digits and size. Which one
// is the first iOS says itself; if this version doesn't, the names of the others tell.
static NSString *sFirstName = @"?";
static BOOL First(UIFont *f) {
    static NSMutableDictionary<NSString *, NSNumber *> *known; static NSMutableArray<NSString *> *families;   // of iOS's list, in its order
    if (!known) {
        known = [NSMutableDictionary new]; families = [NSMutableArray new];
        @try {
            Class list = NSClassFromString(@"PREditingFontPickerComponentViewController"), make = nil;
            SEL ask = NSSelectorFromString(@"defaultFontIdentifiersForRole:titleString:"), with = NSSelectorFromString(@"initWithTimeFontIdentifier:");
            NSString *__unsafe_unretained *role = (NSString *__unsafe_unretained *)dlsym(RTLD_DEFAULT, "PRPosterRoleLockScreen");
            NSArray *all = role && [list respondsToSelector:ask] ? ((id (*)(id, SEL, id, id))objc_msgSend)(list, ask, *role, @"12") : nil;
            for (NSString *k in @[ @"PRTimeFontConfiguration", @"PRPosterSystemTimeFontConfiguration" ]) if ([NSClassFromString(k) instancesRespondToSelector:with]) make = NSClassFromString(k);
            if (make && [all isKindOfClass:NSArray.class]) for (id name in all) {
                UIFont *one = Of(((id (*)(id, SEL, id))objc_msgSend)([make alloc], with, name), @"effectiveFont");
                [families addObject:[one isKindOfClass:UIFont.class] ? one.familyName ?: @"-" : @"-"];
            }
        } @catch (NSException *e) {}
        sFirstName = [families componentsJoinedByString:@", "];
    }
    NSString *n = [NSString stringWithFormat:@"%@ %@", f.familyName, f.fontName];
    NSNumber *is = known[n];
    if (!is) {
        BOOL yes = YES;   // when in doubt it is
        if (![f.familyName isEqualToString:families.firstObject ?: @""]) {
            if ([families containsObject:f.familyName ?: @""]) yes = NO;
            for (NSString *k in @[ @"Rounded", @"Stencil", @"NewYork", @"New York", @"Slab", @"Serif", @"Rail", @"Outline", @"ADT" ]) if ([n rangeOfString:k options:NSCaseInsensitiveSearch].length) yes = NO;
        }
        known[n] = is = @(yes);
    }
    return is.boolValue;
}

// MARK: the outline of the tall digits

// One digit, drawn big and traced: fonts build digits from pieces over each other, their own outlines can't be used.
@interface RGDigit : NSObject { @public RGOutline o; }
@end
@implementation RGDigit
- (void)dealloc { RGFree(&o); }
@end

// Two weights of one font can have the same name and hash: told apart by the size of two digits.
static NSString *Which(CTFontRef font) {
    UniChar c[2] = { '1', '0' }; CGGlyph g[2] = { 0, 0 }; CGRect r[2] = { CGRectZero, CGRectZero };
    if (CTFontGetGlyphsForCharacters(font, c, g, 2)) CTFontGetBoundingRectsForGlyphs(font, kCTFontOrientationDefault, g, r, 2);
    return [NSString stringWithFormat:@"%lx %.2f %.3f %.3f %.3f", (unsigned long)CFHash(font), CTFontGetSize(font), r[0].size.width, r[1].size.width, r[1].size.height];
}

static RGDigit *Digit(CTFontRef font, CGGlyph g) {
    static NSMutableDictionary<NSString *, RGDigit *> *all;
    if (!all || all.count > 60) all = [NSMutableDictionary new];
    NSString *key = [NSString stringWithFormat:@"%@ %d", Which(font), g];
    RGDigit *hit = all[key];
    if (hit) return hit;
    CGPathRef path = CTFontCreatePathForGlyph(font, g, NULL);
    if (!path) return nil;
    CGRect b = CGPathGetBoundingBox(path);
    double unit = 360 / MAX(CTFontGetCapHeight(font), 10); const int pad = 4;
    int w = (int)ceil(b.size.width * unit) + 2 * pad, h = (int)ceil(b.size.height * unit) + 2 * pad;
    if (!CGPathIsEmpty(path) && w > 10 && h > 10 && w < 1600 && h < 1600) {
        CGColorSpaceRef grey = CGColorSpaceCreateDeviceGray();
        CGContextRef c = CGBitmapContextCreate(NULL, w, h, 8, 0, grey, (CGBitmapInfo)kCGImageAlphaNone);
        CGColorSpaceRelease(grey);
        if (c) {
            CGContextSetGrayFillColor(c, 0, 1); CGContextFillRect(c, CGRectMake(0, 0, w, h));
            CGContextSetGrayFillColor(c, 1, 1);
            CGContextTranslateCTM(c, pad - b.origin.x * unit, pad - b.origin.y * unit); CGContextScaleCTM(c, unit, unit);
            CGContextAddPath(c, path); CGContextFillPath(c);
            CGContextFlush(c);
            // Pixel centres lie half a pixel in; the first row in memory is the top one.
            RGDigit *d = [RGDigit new];
            if (CGBitmapContextGetData(c) && RGTrace(CGBitmapContextGetData(c), w, h, (int)CGBitmapContextGetBytesPerRow(c), unit, pad - b.origin.x * unit - .5, h - pad + b.origin.y * unit - .5, &d->o)) all[key] = hit = d;
            CGContextRelease(c);
        }
    }
    CGPathRelease(path);
    return hit;
}

static double WidthOf(NSAttributedString *t) {
    CTLineRef l = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)t);
    double w = l ? CTLineGetTypographicBounds(l, NULL, NULL, NULL) : 0;
    if (l) CFRelease(l);
    return w;
}

static BOOL Own(void) { return sFirst && (RG.clockTall > .02 || RG.clockWide > .02 || fabs(RG.clockBold - .5) > .02); }   // digits of our own shape

// The digits of the label, s times as tall and at most `most` wide. `size` gets their size; the path starts at its top left, y down.
static CGPathRef TallPath(UILabel *l, double s, CGFloat most, CGSize *size) CF_RETURNS_RETAINED {
    NSMutableAttributedString *t = [l.attributedText mutableCopy];
    if (!t.length || !l.font) return NULL;
    [t enumerateAttribute:NSFontAttributeName inRange:NSMakeRange(0, t.length) options:0 usingBlock:^(id f, NSRange r, BOOL *stop) { if (!f) [t addAttribute:NSFontAttributeName value:l.font range:r]; }];
    CTFontRef base = (__bridge CTFontRef)([t attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL] ?: l.font);
    UniChar one = '1'; CGGlyph g1 = 0;
    RGDigit *first = CTFontGetGlyphsForCharacters(base, &one, &g1, 1) ? Digit(base, g1) : nil;
    if (!first) return NULL;
    double tall = 0; for (int i = 0; i < first->o.start[first->o.count]; i++) tall = MAX(tall, first->o.y[i]);
    double stem = RGInkAt(&first->o, tall * .4);
    if (tall < 20 || stem <= 0) return NULL;
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)t);
    if (!line) return NULL;
    double wide = CTLineGetTypographicBounds(line, NULL, NULL, NULL), fit = MIN(1, l.bounds.size.width / MAX(wide, 1));   // iOS shrinks a time that is too long
    if (fit > .97) fit = 1;
    // Like iOS 27: strokes get bolder with the height. The width follows its own slider, up to where 00:00 fills the
    // screen, so that it doesn't change from one minute to the next; it goes back together with the height.
    double bold = stem * (1 + .147 * (s - 1)), full = Taller() > 1.02 ? MIN(MAX((s - 1) / (Taller() - 1), 0), 1) : 1;
    double widest = MAX(WidthOf([[NSAttributedString alloc] initWithString:@"00:00" attributes:[t attributesAtIndex:0 effectiveRange:NULL]]), 1);
    // A width of k * w and strokes of `bold` take k * w + 4.6 * (bold - stem * k) with the gaps, while strokes still have to be thickened.
    double (^most1)(double) = ^(double w) { double a = most / w; return a >= bold / stem || w <= 5 * stem ? a : (most - 4.6 * bold) / (w - 4.6 * stem); };
    double k = 1 + RG.clockWide * full * MAX(most1(widest) - 1, 0);
    k = MAX(MIN(k, most1(MAX(wide * fit, 1))), .5);
    double v = MIN(s / k, 1);   // wider than tall: the height stays
    k *= fit; s *= fit; bold *= fit;
    double e = MAX((bold - stem * k) / 2, 0);   // by this much the outline moves out on each side
    double soft = .012 * tall * MIN((s / fit - 1) / .5, 1), add = 0;
    CGMutablePathRef out = CGPathCreateMutable(); BOOL ok = YES;
    double end = 0;
    for (id each in (__bridge NSArray *)CTLineGetGlyphRuns(line)) {
        CTRunRef run = (__bridge CTRunRef)each;
        CTFontRef font = CFDictionaryGetValue(CTRunGetAttributes(run), kCTFontAttributeName) ?: base;
        CFIndex n = CTRunGetGlyphCount(run);
        for (CFIndex i = 0; i < n && ok; i++) {
            CGGlyph g; CGPoint at;
            CTRunGetGlyphs(run, CFRangeMake(i, 1), &g); CTRunGetPositions(run, CFRangeMake(i, 1), &at);
            CGRect box = CTFontGetBoundingRectsForGlyphs(font, kCTFontOrientationDefault, &g, NULL, 1);
            if (box.size.width < .5) continue;   // a space
            RGDigit *d = Digit(font, g);
            if (!d) { ok = NO; break; }
            RGOutline q = d->o; int all = q.start[q.count];
            q.x = malloc(all * sizeof(double)); q.y = malloc(all * sizeof(double));
            if (!q.x || !q.y) { free(q.x); free(q.y); ok = NO; break; }
            memcpy(q.x, d->o.x, all * sizeof(double)); memcpy(q.y, d->o.y, all * sizeof(double));
            RGStretch(&q, tall, stem, (s - 2 * e / tall) / k);
            RGBolder(&q, e / k, MAX(soft, 0));
            for (int c = 0; c < q.count; c++) for (int j = q.start[c]; j < q.start[c + 1]; j++) {
                double x = e + add + (at.x + q.x[j]) * k, y = tall * s - e * v - (q.y[j] + at.y) * k * v;
                if (!isfinite(x) || !isfinite(y)) { ok = NO; x = y = 0; }
                if (j == q.start[c]) CGPathMoveToPoint(out, NULL, x, y); else CGPathAddLineToPoint(out, NULL, x, y);
                if (j == q.start[c + 1] - 1) CGPathCloseSubpath(out);
            }
            free(q.x); free(q.y);
            end = add; add += 1.8 * e;   // bolder digits stand a little further apart
        }
    }
    CFRelease(line);
    if (!ok || CGPathIsEmpty(out)) { CGPathRelease(out); return NULL; }
    *size = CGSizeMake(wide * k + 2 * e + end, tall * s);
    return out;
}

// The time in our own digits (RGDigits.c), as heavy as the font chosen in iOS. nil for anything but digits and a colon.
// `parts`: every character by itself too, at the same place.
static CGPathRef Drawn(UILabel *l, double s, CGFloat most, CGSize *size, NSMutableArray *parts) CF_RETURNS_RETAINED {
    NSString *t = [l.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    for (NSString *c in @[ @"\u2236", @"\uFE55", @"\uFF1A", @"\uA789" ]) t = [t stringByReplacingOccurrencesOfString:c withString:@":"];   // other characters that look like a colon
    if (t.length < 3 || t.length > 5) return NULL;
    for (NSUInteger i = 0; i < t.length; i++) { unichar c = [t characterAtIndex:i]; if ((c < '0' || c > '9') && c != ':') return NULL; }
    UIFont *font = [l.attributedText attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL] ?: l.font;
    UniChar one = '1'; CGGlyph g1 = 0;
    RGDigit *first = CTFontGetGlyphsForCharacters((__bridge CTFontRef)font, &one, &g1, 1) ? Digit((__bridge CTFontRef)font, g1) : nil;
    if (!first) return NULL;
    double tall = 0; for (int i = 0; i < first->o.start[first->o.count]; i++) tall = MAX(tall, first->o.y[i]);
    double stem = RGInkAt(&first->o, tall * .4);
    if (tall < 20 || stem <= 0) return NULL;
    double u = tall / 142, h = 142 * s; h += 2 * RGInset(h + 6);
    double weight = MIN(MAX(stem / u / 27 * pow(2.4, (RG.clockBold - .5) * 2), .3), 1.7);   // in the middle as heavy as the font
    sWeight = weight;
    // Width: at 70 % as measured on iOS 27, below it narrower, above it up to where 00:00 fills the screen. It goes back together with the height.
    double full = Taller() > 1.02 ? MIN(MAX((s - 1) / (Taller() - 1), 0), 1) : 1, dot, at, wide = 1;
    double colon = RGColon(h, &dot, &at); dot *= .5 + .5 * weight;
    RGOutline o;
    double zero = RGDraw(0, h, weight, 1, &o); RGFree(&o);
    double rest = 4 * (RGSpace(0, h, 0) + RGSpace(0, h, 1)) + colon, limit = (most / u - rest) / MAX(4 * zero, 1);
    if (RG.clockWide < .7) wide = 1 - .22 * (1 - RG.clockWide / .7) * full;
    else wide = 1 + (RG.clockWide - .7) / .3 * MAX(limit - 1, 0) * full;
    wide = MAX(MIN(wide, limit), .76 + MAX(weight - 1, 0) * .3);
    CGMutablePathRef out = CGPathCreateMutable(); double x = 0, up = RGInset(h); BOOL ok = YES;
    for (NSUInteger i = 0; i < t.length && ok; i++) {
        unichar c = [t characterAtIndex:i];
        CGMutablePathRef one = CGPathCreateMutable();
        [parts addObject:(__bridge_transfer id)one];
        if (c == ':') {
            for (int k = 0; k < 2; k++) { double y = k ? h - at : at; CGPathAddEllipseInRect(one, NULL, CGRectMake((x + colon / 2 - dot / 2) * u, (y - dot / 2 - up) * u, dot * u, dot * u)); }
            CGPathAddPath(out, NULL, one);
            x += colon; continue;
        }
        double w = RGDraw(c - '0', h, weight, wide, &o);
        if (w <= 0) { ok = NO; break; }
        RGBolder(&o, 0, 1.7);   // corners a little softer
        x += RGSpace(c - '0', h, 0);
        for (int q = 0; q < o.count; q++) for (int j = o.start[q]; j < o.start[q + 1]; j++) {
            double X = (x + o.x[j]) * u, Y = (o.y[j] - up) * u;
            if (!isfinite(X) || !isfinite(Y)) { ok = NO; X = Y = 0; }
            if (j == o.start[q]) CGPathMoveToPoint(one, NULL, X, Y); else CGPathAddLineToPoint(one, NULL, X, Y);
            if (j == o.start[q + 1] - 1) CGPathCloseSubpath(one);
        }
        CGPathAddPath(out, NULL, one);
        RGFree(&o);
        x += w + RGSpace(c - '0', h, 1);
    }
    if (!ok || CGPathIsEmpty(out)) { CGPathRelease(out); return NULL; }
    *size = CGSizeMake(x * u, tall * s);
    return out;
}

@interface RGClock : UIView
@property (nonatomic) CGRect ink;   // tall digits: the box in the label's own coordinates; else null
@property (nonatomic, weak) UIView *time;
@property (nonatomic, copy) NSString *drawn;
@property (nonatomic) BOOL dim;
@property (nonatomic) CGRect box;   // the digits in the superview, and how tall they are at iOS's own height
@property (nonatomic) CGFloat one;
@property (nonatomic) CFTimeInterval gone;   // when it was hidden
@end

static void Clock(UIView *time);
static NSString *sDark = @"-"; static int sFlips; static NSString *sFlip = @"-";   // new minutes that came smoothly, for the report

@implementation RGClock { UIView *_blur; CALayer *_shape; CAShapeLayer *_cut, *_body, *_inside, *_shade, *_glow, *_rim, *_line; CALayer *_light; UIImageView *_fill, *_edge;
    NSArray *_parts; NSString *_text, *_look; CGPathRef _whole; CGSize _size;   // the digits as they are
    NSArray *_old; NSString *_oldText, *_oldLook; CGSize _oldSize; CFTimeInterval _changed;   // as last seen, before iOS began to change it
    NSArray *_was; NSString *_wasText; CGRect _wasInk; RGClock *_in, *_out; CADisplayLink *_flip; CFTimeInterval _start;   // and one of them changing
    CAGradientLayer *_soft[2]; CGPathRef _coming;
    CADisplayLink *_dark; int _darkTicks; CFTimeInterval _darkFrom, _darkLast, _darkGap;
    NSString *_family; RGClock *_ghost; }   // another font is chosen: the digits as they were

- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        self.userInteractionEnabled = NO;
        self.accessibilityElementsHidden = YES;
        _ink = CGRectNull;
        _blur = RGBlurView(5);
        if (_blur) { _shape = [CALayer layer]; _blur.layer.mask = _shape; [self addSubview:_blur]; }
        _fill = [UIImageView new]; _edge = [UIImageView new];
        _cut = [CAShapeLayer layer]; _body = [CAShapeLayer layer];
        [self addSubview:_fill]; [self addSubview:_edge];
        [_fill.layer addSublayer:_body];
        // The edge of the tall digits in lines and shadows, so that it moves with them: shadows fall in from all around.
        _light = [CALayer layer]; _inside = [CAShapeLayer layer]; _shade = [CAShapeLayer layer]; _glow = [CAShapeLayer layer]; _rim = [CAShapeLayer layer]; _line = [CAShapeLayer layer];
        for (CAShapeLayer *k in @[ _shade, _glow ]) { k.fillRule = kCAFillRuleEvenOdd; k.fillColor = UIColor.blackColor.CGColor; [_light addSublayer:k]; }
        _shade.shadowColor = UIColor.blackColor.CGColor; _shade.shadowOffset = CGSizeMake(1.5, 3.5); _shade.shadowRadius = 4.5;
        _glow.shadowColor = UIColor.whiteColor.CGColor; _glow.shadowOffset = CGSizeMake(-1, -2.5); _glow.shadowRadius = 3;
        _rim.fillColor = _line.fillColor = nil; _rim.strokeColor = UIColor.whiteColor.CGColor; _rim.lineWidth = 2;
        _line.strokeColor = UIColor.blackColor.CGColor; _line.lineWidth = 1.6; _line.opacity = .16;
        _rim.lineJoin = _line.lineJoin = kCALineJoinRound;
        [_light addSublayer:_rim]; _light.mask = _inside;
        [_edge.layer addSublayer:_line]; [_edge.layer addSublayer:_light];
    }
    return self;
}
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e { return nil; }
- (void)traitCollectionDidChange:(UITraitCollection *)old {
    [super traitCollectionDidChange:old];
    if (Backlight(old) != Backlight(self.traitCollection) && self.time) { Clock(self.time); Follow(); }
}

#define kRoom 14   // around the label, for the edge

static UIImage *Draw(CGSize z, void (^b)(CGContextRef c, CGRect r)) {
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat];
    f.opaque = NO; f.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:z format:f] imageWithActions:^(UIGraphicsImageRendererContext *x) { b(x.CGContext, (CGRect){ CGPointZero, z }); }];
}

// Whole points: a half filled last row of pixels would stay as a line.
- (CGRect)room:(UILabel *)l {
    CGRect r = CGRectInset(CGRectIsNull(self.ink) ? l.bounds : self.ink, -kRoom, -kRoom);
    r.size = CGSizeMake(ceil(r.size.width), ceil(r.size.height));
    return r;
}

- (void)showPath:(CGPathRef)path size:(CGSize)z strength:(float)s {
    CGAffineTransform in = CGAffineTransformMakeTranslation(kRoom, kRoom);
    CGPathRef digits = CGPathCreateCopyByTransformingPath(path, &in);
    CGMutablePathRef around = CGPathCreateMutable();
    CGPathAddRect(around, NULL, CGRectMake(-30, -30, z.width + 60, z.height + 60));
    CGPathAddPath(around, NULL, digits);
    CGFloat line = MIN(RG.highlights / .7f, 1.2f), scale = UIScreen.mainScreen.scale;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    for (CAShapeLayer *k in @[ _cut, _body, _inside, _rim, _line ]) { k.path = digits; k.contentsScale = scale; }
    for (CAShapeLayer *k in @[ _shade, _glow ]) { k.path = around; k.contentsScale = scale; }
    _shade.shadowOpacity = .34 * (1 - .45 * s); _glow.shadowOpacity = .44 * line;
    if (RG.borderTheme) { CGFloat bw = RGBorderWidth(); _rim.lineWidth = bw; _rim.opacity = 1; _rim.strokeColor = RGBorderColor(RGIsDark(self)).CGColor; _line.lineWidth = bw; _line.opacity = 0; }
    else { _rim.lineWidth = 2; _rim.opacity = .62 * line; _line.lineWidth = 1.6; _line.opacity = .16; }
    _fill.image = nil; _edge.image = nil;
    _body.hidden = _line.hidden = _light.hidden = NO;
    if (_blur && _blur.layer.mask != _cut) _blur.layer.mask = _cut;
    [CATransaction commit];
    CGPathRelease(around); CGPathRelease(digits);
}

// MARK: a new minute, as on iOS 27 (measured there): the old digit goes from the bottom up in a few frames, the new
// one comes the same way with a soft edge, fast and then slower, and the others slide to their new places.

- (void)dealloc { CGPathRelease(_whole); CGPathRelease(_coming); }

// Only what is below (or above) a soft edge that moves up is seen. front: 0 at the feet of the digits, 1 at their tops.
- (void)wipe:(double)front coming:(BOOL)coming digits:(CGFloat)h {
    const double soft = .3; CGRect b = self.bounds;
    CGRect f = CGRectMake(0, -h, b.size.width, b.size.height + 2 * h);   // larger than the digits, so that the edge never leaves it
    if (!_soft[0]) for (int i = 0; i < 2; i++) {
        CAGradientLayer *g = _soft[i] = [CAGradientLayer layer];
        id clear = (id)UIColor.clearColor.CGColor, full = (id)UIColor.blackColor.CGColor;
        g.colors = coming ? @[ clear, full ] : @[ full, clear ];
        if (i == 0) _fill.layer.mask = g; else _edge.layer.mask = g;
    }
    double top = (h + kRoom + h * (1 - front)) / f.size.height, end = top + soft * h / f.size.height;
    NSArray *at = @[ @(MIN(MAX(top, 0), 1)), @(MIN(MAX(end, 0), 1)) ];
    for (int i = 0; i < 2; i++) { _soft[i].frame = f; _soft[i].locations = at; }
}

// What of a path made of lines lies below y.
static CGPathRef Below(CGPathRef path, CGFloat y) CF_RETURNS_RETAINED {
    CGMutablePathRef out = CGPathCreateMutable();
    __block CGPoint first = CGPointZero, last = CGPointZero; __block BOOL open = NO;
    void (^put)(CGFloat, CGFloat) = ^(CGFloat x, CGFloat v) { if (open) CGPathAddLineToPoint(out, NULL, x, v); else { CGPathMoveToPoint(out, NULL, x, v); open = YES; } };
    void (^line)(CGPoint) = ^(CGPoint p) {
        if ((last.y < y) != (p.y < y)) put(last.x + (p.x - last.x) * (y - last.y) / (p.y - last.y), y);
        if (p.y >= y) put(p.x, p.y);
        last = p;
    };
    CGPathApplyWithBlock(path, ^(const CGPathElement *e) {
        if (e->type == kCGPathElementMoveToPoint) { first = last = e->points[0]; open = NO; if (last.y >= y) put(last.x, last.y); }
        else if (e->type == kCGPathElementAddLineToPoint) line(e->points[0]);
        else if (e->type == kCGPathElementCloseSubpath) { line(first); if (open) CGPathCloseSubpath(out); open = NO; }
    });
    return out;
}

// The same glass as the clock it belongs to, for some of the characters. Without a blur of its own: that one can
// only be cut by a plain shape, not by a soft edge, and blurred the whole clock under it (0.2.72). The clock's blur
// reaches into the new digit instead, as far as it has come.
- (void)dress:(RGClock *)c path:(CGPathRef)p size:(CGSize)z {
    self.frame = c.bounds;
    [self showPath:p size:z strength:RG.clockGlass];
    _body.fillColor = c->_body.fillColor;
    _fill.alpha = c->_fill.alpha; _edge.alpha = c->_edge.alpha; _blur.alpha = c->_blur.alpha;
    _blur.hidden = YES;
    for (UIView *v in self.subviews) v.frame = self.bounds;
    for (CALayer *k in @[ _cut, _body, _inside, _shade, _glow, _rim, _line, _light ]) k.frame = self.bounds;
}

// Characters are matched from the right: 9:59 -> 10:00.
- (BOOL)same:(NSInteger)i old:(NSInteger *)j {
    *j = i - (NSInteger)_parts.count + (NSInteger)_was.count;
    return *j >= 0 && *j < (NSInteger)_was.count && [_text characterAtIndex:i] == [_wasText characterAtIndex:*j];
}

- (void)flipAt:(double)t {
    CGMutablePathRef p = CGPathCreateMutable(); NSInteger j;
    double left = exp(-t / .12);
    CGFloat dx = _wasInk.origin.x - self.ink.origin.x;
    for (NSInteger i = 0; i < (NSInteger)_parts.count; i++) if ([self same:i old:&j]) {
        CGPathRef a = (__bridge CGPathRef)_parts[i], b = (__bridge CGPathRef)_was[j];
        CGAffineTransform m = CGAffineTransformMakeTranslation((CGRectGetMidX(CGPathGetBoundingBox(b)) + dx - CGRectGetMidX(CGPathGetBoundingBox(a))) * left, 0);
        CGPathAddPath(p, &m, a);
    }
    [self showPath:p size:[self roomSize] strength:RG.clockGlass];
    double front = 1.3 * (1 - exp(-t / .16));
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    if (_blur && _coming) {
        CGMutablePathRef cut = CGPathCreateMutable();
        CGAffineTransform in = CGAffineTransformMakeTranslation(kRoom, kRoom);
        CGPathRef come = Below(_coming, _size.height * (1 - front + .15));   // the middle of the soft edge
        CGPathAddPath(cut, &in, p); CGPathAddPath(cut, &in, come);
        _cut.path = cut;
        CGPathRelease(come); CGPathRelease(cut);
    }
    CGPathRelease(p);
    [_in wipe:front coming:YES digits:_size.height];
    [_out wipe:1.3 * t / .075 coming:NO digits:_size.height];
    _out.hidden = t > .075;
    [CATransaction commit];
}
- (CGSize)roomSize { return CGSizeMake(ceil(self.ink.size.width + 2 * kRoom), ceil(self.ink.size.height + 2 * kRoom)); }

- (void)flipTick:(CADisplayLink *)k {
    double t = CACurrentMediaTime() - _start;
    if (t > .95 || !self.window || self.hidden) { [self endFlip]; return; }
    @try { [self flipAt:t]; } @catch (NSException *e) { [self endFlip]; }
}
- (void)endFlip {
    if (!_flip) return;
    [_flip invalidate]; _flip = nil;
    [_in removeFromSuperview]; [_out removeFromSuperview]; _in = _out = nil; _was = nil;
    if (_whole) [self showPath:_whole size:[self roomSize] strength:RG.clockGlass];
}

// Always-On: does the screen take new pictures there when a minute changes, and does iOS set the time ahead of it? A change
// that stands still half way would show a wrong time, so nothing moves there yet: this only counts, for the report.
- (void)watchDark {
    if (_dark) return;
    _darkTicks = 0; _darkFrom = _darkLast = CACurrentMediaTime(); _darkGap = 0;
    double second = fmod(NSDate.date.timeIntervalSince1970, 60);
    _dark = [CADisplayLink displayLinkWithTarget:self selector:@selector(darkTick:)];
    [_dark addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    __weak RGClock *me = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [me endDark:second]; });
}
- (void)darkTick:(CADisplayLink *)k { CFTimeInterval n = CACurrentMediaTime(); _darkGap = MAX(_darkGap, n - _darkLast); _darkLast = n; _darkTicks++; }
- (void)endDark:(double)second {
    [_dark invalidate]; _dark = nil;
    static NSMutableArray<NSString *> *all; if (!all) all = [NSMutableArray new];
    [all addObject:[NSString stringWithFormat:@"at second %.2f: %d pictures in %.2f s, longest wait %.3f, still dark %d", second, _darkTicks, CACurrentMediaTime() - _darkFrom, _darkGap, self.dim]];
    if (all.count > 8) [all removeObjectAtIndex:0];
    sDark = [all componentsJoinedByString:@" | "];
}

- (void)flipFrom:(NSArray *)was text:(NSString *)text ink:(CGRect)ink {
    _was = was; _wasText = text; _wasInk = ink;
    CGMutablePathRef in = CGPathCreateMutable(), out = CGPathCreateMutable(); NSInteger j;
    NSMutableIndexSet *stay = [NSMutableIndexSet new];
    for (NSInteger i = 0; i < (NSInteger)_parts.count; i++) if ([self same:i old:&j]) [stay addIndex:j]; else CGPathAddPath(in, NULL, (__bridge CGPathRef)_parts[i]);
    CGAffineTransform m = CGAffineTransformMakeTranslation(ink.origin.x - self.ink.origin.x, 0);
    for (NSInteger i = 0; i < (NSInteger)was.count; i++) if (![stay containsIndex:i]) CGPathAddPath(out, &m, (__bridge CGPathRef)was[i]);
    _in = [[RGClock alloc] initWithFrame:self.bounds]; _out = [[RGClock alloc] initWithFrame:self.bounds];
    [self addSubview:_out]; [self addSubview:_in];
    [_in dress:self path:in size:[self roomSize]]; [_out dress:self path:out size:[self roomSize]];
    CGPathRelease(_coming); _coming = CGPathRetain(in);
    CGPathRelease(in); CGPathRelease(out);
    _start = CACurrentMediaTime();
    _flip = [CADisplayLink displayLinkWithTarget:self selector:@selector(flipTick:)];
    if (@available(iOS 15.0, *)) _flip.preferredFrameRateRange = CAFrameRateRangeMake(60, 120, 120);
    [_flip addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    [self flipAt:0];
}

// MARK: another font on the Customise page

// The digits as they are now, to fade away over the new ones.
- (RGClock *)ghost {
    RGClock *g = [[RGClock alloc] initWithFrame:self.bounds];
    if (_whole) [g dress:self path:_whole size:_size];
    else {
        g->_blur.hidden = YES; g->_body.hidden = g->_line.hidden = g->_light.hidden = YES;
        g->_fill.image = _fill.image; g->_fill.tintColor = _fill.tintColor; g->_edge.image = _edge.image;
        g->_fill.alpha = _fill.alpha; g->_edge.alpha = _edge.alpha;
        g->_fill.frame = g->_edge.frame = g.bounds;
    }
    return g;
}

void (^RGClockMorphStarted)(void);
static CFTimeInterval sMorph; static CGRect sMorphBox; static CGFloat sMorphOne;   // since when, and from where
#define kMorph .34
static double Morphed(void) { double t = (CACurrentMediaTime() - sMorph) / kMorph; return t >= 1 || t < 0 ? 1 : t * t * (3 - 2 * t); }

// Both change from the old size to the new one, while one fades into the other.
- (void)morphFrom:(CGRect)from one:(CGFloat)one {
    RGClock *old = _ghost; _ghost = nil;
    CGRect to = self.box;
    if (!old || CGRectIsEmpty(from) || CGRectIsEmpty(to) || !self.superview) return;
    sMorph = CACurrentMediaTime(); sMorphBox = from; sMorphOne = one;
    CGPoint shift = CGPointMake(CGRectGetMidX(to) - CGRectGetMidX(from), CGRectGetMidY(to) - CGRectGetMidY(from));
    CGFloat w = to.size.width / from.size.width, h = to.size.height / from.size.height;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    [self.superview insertSubview:old aboveSubview:self];
    old.frame = old.box;
    // About the middle of the digits, which isn't always the middle of the view.
    CATransform3D (^about)(CGRect, CGRect, CGFloat, CGFloat, CGFloat, CGFloat) = ^(CGRect digits, CGRect view, CGFloat sx, CGFloat sy, CGFloat dx, CGFloat dy) {
        CGFloat x = CGRectGetMidX(digits) - CGRectGetMidX(view), y = CGRectGetMidY(digits) - CGRectGetMidY(view);
        CATransform3D m = CATransform3DMakeTranslation(x + dx, y + dy, 0);
        m = CATransform3DScale(m, sx, sy, 1);
        return CATransform3DTranslate(m, -x, -y, 0);
    };
    void (^go)(CALayer *, NSString *, id, id) = ^(CALayer *l, NSString *key, id a, id b) {
        CABasicAnimation *k = [CABasicAnimation animationWithKeyPath:key];
        k.fromValue = a; k.toValue = b; k.duration = kMorph; k.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [l addAnimation:k forKey:[@"RG" stringByAppendingString:key]];
    };
    _blur.hidden = YES;
    __weak RGClock *me = self; __weak UIView *blur = _blur;
    CFTimeInterval mine = sMorph;
    [CATransaction setCompletionBlock:^{ [old removeFromSuperview]; if (me && sMorph == mine) blur.hidden = NO; }];
    NSValue *still = [NSValue valueWithCATransform3D:CATransform3DIdentity];
    go(old.layer, @"transform", still, [NSValue valueWithCATransform3D:about(from, old.frame, w, h, shift.x, shift.y)]);
    go(self.layer, @"transform", [NSValue valueWithCATransform3D:about(to, self.frame, 1 / w, 1 / h, -shift.x, -shift.y)], still);
    go(old.layer, @"opacity", @1, @0); go(self.layer, @"opacity", @0, @1);
    old.layer.opacity = 0;
    [CATransaction commit];
    if (RGClockMorphStarted) dispatch_async(dispatch_get_main_queue(), RGClockMorphStarted);
}

- (void)showLabel:(UILabel *)l colour:(UIColor *)colour dim:(BOOL)dim {
    CGFloat most = MIN(UIScreen.mainScreen.bounds.size.width, UIScreen.mainScreen.bounds.size.height) - 30;
    float s = RG.clockGlass;
    NSString *is = [NSString stringWithFormat:@"%@|%@|%@|%@|%.2f|%.2f|%.2f|%.2f|%.3f|%.3f", l.text, l.font, Which((__bridge CTFontRef)l.font), NSStringFromCGSize(l.bounds.size), s, RG.highlights, RG.clockTall, RG.clockWide, RG.clockBold, sNow];
    BOOL flips = NO, goes = NO;   // a new minute begins to change; it is changing already
    if (![is isEqualToString:self.drawn]) {
        // iOS sets a new time in several steps (text, font, size, sometimes without any text between), all in one moment.
        // What was seen before the first of them is what the new time comes from (0.3.40 jumped in one frame; the likely cause is a step between, not proven).
        CFTimeInterval now = CACurrentMediaTime();
        if (now - _changed > .25) {
            BOOL seen = self.window && !self.dim && (!self.hidden || now - self.gone < .25);
            _old = seen ? _parts : nil; _oldText = _text; _oldSize = _size; _oldLook = _look;
        }
        _changed = now;
        NSString *family = l.font.familyName ?: @"-";
        if (sPoster && !sHost && _family && ![_family isEqualToString:family] && self.window && !self.hidden && !UIAccessibilityIsReduceMotionEnabled()) { _ghost = [self ghost]; _ghost.box = self.frame; }
        _family = family;
        NSString *before = _text, *beforeLook = _look;
        _parts = nil; _look = nil; CGPathRelease(_whole); _whole = NULL;
        self.drawn = is;
        CGPathRef path = NULL; CGSize tall = CGSizeZero;
        self.ink = CGRectNull;
        sWeight = -1;
        NSMutableArray *parts = [NSMutableArray new];
        if (Own() && (path = Drawn(l, sNow, most, &tall, parts))) {
            _parts = parts; _size = tall; _whole = CGPathRetain(path);
            _text = [l.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if (_text.length != parts.count) _parts = nil;
            // By what is drawn, not by the font's name: iOS can hand over the same font as another one.
            _look = [NSString stringWithFormat:@"%.2f %.1f %.3f %.2f %.2f %.2f %.2f", sWeight, tall.height, sNow, s, RG.clockWide, RG.clockBold, RG.highlights];
        } else if (Own()) path = TallPath(l, sNow, most, &tall);   // other scripts: the font's own digits, reshaped
        if (path) {   // the tops of the digits stay where they were
            CGFloat base = (l.bounds.size.height - l.font.lineHeight) / 2 + l.font.ascender;
            self.ink = CGRectMake((l.bounds.size.width - tall.width) / 2, base - tall.height / sNow, tall.width, tall.height);
        }
        if (_parts && !dim && !sPoster) {
            goes = _flip && [before isEqualToString:_text] && [beforeLook isEqualToString:_look];
            flips = !goes && _old.count && ![_oldText isEqualToString:_text] && [_oldLook isEqualToString:_look];
        }
        if (_old && ![_oldText isEqualToString:_text ?: @""]) sFlip = [NSString stringWithFormat:@"%d, last %d %d, look %@ was %@, parts %d %d", sFlips += flips, flips, goes, _look, _oldLook, (int)_parts.count, (int)_old.count];
        if (!goes) [self endFlip];
        if (dim && self.dim && _text && ![before isEqualToString:_text]) [self watchDark];
        CGSize z = [self room:l].size;
        if (path) { [self showPath:path size:z strength:s]; CGPathRelease(path); }
        else {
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
        UIImage *shape = Draw(z, ^(CGContextRef c, CGRect r) {
            CGContextTranslateCTM(c, kRoom, kRoom);
            [mine drawTextInRect:mine.bounds];
        });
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
        _body.hidden = _line.hidden = _light.hidden = YES;
        if (_blur && _blur.layer.mask != _shape) _blur.layer.mask = _shape;
        _edge.image = edge;
        [CATransaction commit];
        }
    }
    if (![_fill.tintColor isEqual:colour]) _fill.tintColor = colour;
    if (!_body.hidden) {
        if (dim != self.dim && !self.hidden && _body.fillColor && !CGColorEqualToColor(_body.fillColor, colour.CGColor)) {   // from one colour to the other together with the light, see below
            CABasicAnimation *k = [CABasicAnimation animationWithKeyPath:@"fillColor"];
            k.fromValue = (__bridge id)_body.fillColor; k.duration = .35; k.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
            [_body addAnimation:k forKey:@"RGColour"];
        }
        [CATransaction begin]; [CATransaction setDisableActions:YES]; _body.fillColor = colour.CGColor; [CATransaction commit];
    }
    CGFloat a = (_blur && !UIAccessibilityIsReduceTransparencyEnabled() ? .10 : .30) + (_blur ? .88 : .68) * s;
    a = dim || RG.clockSolid ? 1 : MIN(a, 1);   // Always-On: as bright as the date and the widgets, iOS dims them all
    CGFloat glass = dim || RG.clockSolid ? 0 : 1;   // solid: just the colour
    void (^show)(void) = ^{ self->_fill.alpha = a; self->_blur.alpha = glass; self->_edge.alpha = glass; };
    if (dim != self.dim && !self.hidden) {   // together with the light of the screen
        self.dim = dim;
        [UIView setAnimationsEnabled:YES];
        [UIView animateWithDuration:.35 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionOverrideInheritedDuration animations:show completion:nil];
        [UIView setAnimationsEnabled:NO];   // as performWithoutAnimation: around this had it
    } else if (fabs(_fill.alpha - a) > .005 || fabs(_edge.alpha - glass) > .5) show();
    CGRect b = { CGPointZero, [self room:l].size };
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    for (UIView *v in self.subviews) if (!CGRectEqualToRect(v.frame, b)) v.frame = b;
    for (CALayer *k in @[ _shape ?: _cut, _cut, _body, _inside, _shade, _glow, _rim, _line, _light ]) if (!CGRectEqualToRect(k.frame, b)) k.frame = b;
    [CATransaction commit];
    if (dim) [self endFlip];
    else if (flips || goes) {   // the digits stand in the middle, whatever their width
        if (!CGRectEqualToRect(self.bounds, b)) self.bounds = b;
        CGRect ink = CGRectMake(CGRectGetMidX(self.ink) - (goes ? _wasInk.size.width : _oldSize.width) / 2, self.ink.origin.y, goes ? _wasInk.size.width : _oldSize.width, self.ink.size.height);
        if (goes) { _wasInk = ink; [self flipAt:CACurrentMediaTime() - _start]; }
        else [self flipFrom:_old text:_oldText ink:ink];
    }
}
@end

// A rect in the display view's own coordinates, without the push that its layer may have at the moment.
static CGRect OnScreen(CGRect r, UIView *in, UIView *screen) {
    UIView *top = in; while (top.superview && top.superview != screen) top = top.superview;
    r = [in convertRect:r toView:top];
    return CGRectOffset(r, top.frame.origin.x - top.bounds.origin.x, top.frame.origin.y - top.bounds.origin.y);
}

static void Off(UIView *v, BOOL y) {   // out of sight, whatever iOS does with its alpha
    if (y && !v.layer.mask) { CALayer *m = [CALayer layer]; m.name = @"RGHide"; v.layer.mask = m; }
    else if (!y && [v.layer.mask.name isEqualToString:@"RGHide"]) v.layer.mask = nil;
}

// iOS's colours have a slider from light to full. It isn't in the colour itself, only its alpha tells: iOS's own
// text mixes with the wallpaper by it. The Customise page sees the slider and keeps where it stood for this alpha.
static CGFloat sAlpha = 1;   // of iOS's colour, as last seen
static BOOL sLive;           // the slider is on the screen right now
static double Maths(UIColor *plain, CGFloat alpha) {   // where the slider stands, by iOS's own ends of it; -2: they don't tell
    @try {
        id p = ((id (*)(id, SEL, id))objc_msgSend)([NSClassFromString(@"PRPosterColor") alloc], NSSelectorFromString(@"initWithColor:"), plain);
        Class c = NSClassFromString(@"PREditorColorPickerVibrantColor"); SEL make = NSSelectorFromString(@"initWithColor:initialVariation:");
        if (p && [c instancesRespondToSelector:make]) {
            id v = ((id (*)(id, SEL, id, double))objc_msgSend)([c alloc], make, p, 0.0);
            UIColor *l = Of(Of(v, @"leftSliderColor"), @"color"), *r = Of(Of(v, @"rightSliderColor"), @"color");
            CGFloat a = [l isKindOfClass:UIColor.class] ? CGColorGetAlpha(l.CGColor) : 1, b = [r isKindOfClass:UIColor.class] ? CGColorGetAlpha(r.CGColor) : 1;
            if (fabs(a - b) > .05) return MIN(MAX((alpha - a) / (b - a), 0), 1);
        }
    } @catch (NSException *e) {}
    return -2;
}
static double Slid(UIColor *plain, CGFloat alpha) {
    if (RG.clockTint > -1.5 && (sLive || fabs(alpha - RG.clockAlpha) < .012)) return RG.clockTint;
    double t = Maths(plain, alpha);   // another wallpaper
    return t > -1.5 ? t : alpha > .99 ? -1 : alpha;
}
// The colour that the slider's line shows at that place: a fifth of it at the left end, all of it at the right (measured).
static void OnLine(const CGFloat *from, double t, CGFloat *to) { CGFloat k = .2 + .8 * MIN(MAX(t, 0), 1); for (int i = 0; i < 3; i++) to[i] = 1 - (1 - from[i]) * k; }

// The date and the widgets. iOS 17 mixes their colour with the wallpaper, and that turns the slider round: bright and colourful at the
// pale end, dull at the full one. They get the colour of the line instead. iOS works with two matrices, one for what is behind the
// letters and one for the letters; with nothing but a colour in them, that colour comes out.
typedef struct { float m[20]; } RGMatrix;
static void Flat(id values, NSString *name, const CGFloat *c) {
    Ivar v = class_getInstanceVariable(object_getClass(values), name.UTF8String); if (!v) return;
    const char *type = ivar_getTypeEncoding(v); NSUInteger size = 0; if (!type || strncmp(type, "{CAColorMatrix=", 15)) return;
    NSGetSizeAndAlignment(type, &size, NULL); if (size != sizeof(RGMatrix)) return;
    RGMatrix *m = (RGMatrix *)((uint8_t *)(__bridge void *)values + ivar_getOffset(v)); memset(m, 0, sizeof *m);
    for (int i = 0; i < 3; i++) m->m[5 * i + 4] = c[i];
    m->m[18] = 1;
}
static void DateColour(id values, id configuration) {
    if (!RG.enabled || !RG.lockClock) return;
    UIColor *colour = Of(configuration, @"color"); CGFloat c[4], to[3]; if (![colour isKindOfClass:UIColor.class] || ![colour getRed:c green:c + 1 blue:c + 2 alpha:c + 3]) return;
    if (MAX(MAX(c[0], c[1]), c[2]) - MIN(MIN(c[0], c[1]), c[2]) < .04) return;   // white and grey have no slider
    UIColor *plain = [colour colorWithAlphaComponent:1]; double t = Maths(plain, c[3]); if (t < -1.5) t = Slid(plain, c[3]);
    if (t < 0) return;
    OnLine(c, t, to); Flat(values, @"_backdropColorMatrix", to); Flat(values, @"_vibrantColorMatrix", to);
}
static void DateColours(void) {
    Class k = NSClassFromString(@"BSUIVibrancyEffectValues"); SEL s = NSSelectorFromString(@"calculateValuesForConfiguration:"); Method m = class_getInstanceMethod(k, s);
    if (!m || m == class_getInstanceMethod(class_getSuperclass(k), s)) return;
    static void (*was)(id, SEL, id); was = (void (*)(id, SEL, id))method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(id me, id configuration) { was(me, s, configuration); TRY(DateColour(me, configuration)); }));
    sHooks = [sHooks stringByAppendingString:@" date"];
}
static UIColor *Shade(UIColor *plain, CGFloat alpha) {
    double t = Slid(plain, alpha); CGFloat r, g, b, a;
    if (t < 0 || ![plain getRed:&r green:&g blue:&b alpha:&a]) return plain;
    CGFloat c[3] = { r, g, b };
    // Glass: from white to the colour, like the circle iOS shows for it. Solid: as the date.
    if (RG.clockSolid) OnLine(c, t, c); else for (int i = 0; i < 3; i++) c[i] = 1 - t + c[i] * t;
    return [UIColor colorWithRed:c[0] green:c[1] blue:c[2] alpha:1];
}

// Only the wallpapers one has, not the ones to add: iOS keeps pictures of those.
static BOOL Pictured(UIView *v) {
    for (int i = 0; v && i < 40; i++, v = v.superview) if ([NSStringFromClass(v.class) containsString:@"LockScreenPosterCollectionViewCell"]) return YES;
    return NO;
}

// In Always-On there is no glass and no light on the edges, only the colour on black: a black clock was gone.
static UIColor *OnBlack(UIColor *c) {
    if (RGAodColour >= 0) return [UIColor colorWithRed:(RGAodColour >> 16 & 255) / 255. green:(RGAodColour >> 8 & 255) / 255. blue:(RGAodColour & 255) / 255. alpha:1];
    CGFloat r = 1, g = 1, b = 1, a = 1;
    if (![c getRed:&r green:&g blue:&b alpha:&a]) return c;
    return MAX(MAX(r, g), b) < .35 ? [UIColor colorWithWhite:.75 alpha:1] : c;
}

static void Clock(UIView *time) {
    TRY({
        UILabel *l = Of(time, @"textLabel");
        if (![l isKindOfClass:UILabel.class]) { l = nil; for (UIView *k in time.subviews) if ([k isKindOfClass:UILabel.class]) l = (UILabel *)k; }
        RGClock *g = objc_getAssociatedObject(time, &kClock);
        UIView *screen = time.superview, *part = time;   // part: what of the display view the time is in
        while (screen && ![NSStringFromClass(screen.class) isEqualToString:@"CSProminentDisplayView"]) { part = screen; screen = screen.superview; }
        BOOL on = RG.enabled && RG.lockClock && (!sHost || Pictured(time)) && l && screen && time.window && l.text.length && l.bounds.size.width > 40 && l.bounds.size.height > 30 && l.bounds.size.height < 600;
        if (!on) {
            if (l) Off(l, NO);
            if (screen) { sBottom = 0; screen.layer.sublayerTransform = CATransform3DIdentity; Holder(screen).layer.sublayerTransform = CATransform3DIdentity; }
            if (g) { if (!g.hidden) g.gone = CACurrentMediaTime(); g.hidden = YES; }
            return;
        }
        BOOL first = First(l.font);
        if (first != sFirst) { sFirst = first; sNow = Taller(); Follow(); }
        BOOL dim = Dim(screen);
        if (!g) {
            if (RGInHome) RGGuardHomePart(); else if (sHost) { static BOOL once; if (!once) { once = YES; RGPosterGuard(YES); } }
            g = [[RGClock alloc] initWithFrame:CGRectZero];
            g.time = time;
            objc_setAssociatedObject(time, &kClock, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        UIView *vibrant = part; UIColor *colour = Of(Of(vibrant, @"configuration"), @"color");
        if (![colour isKindOfClass:UIColor.class]) colour = UIColor.whiteColor;
        CGFloat w = 0; CGFloat alpha = 1;
        if (![colour getWhite:&w alpha:&alpha] && ![colour getRed:&w green:&w blue:&w alpha:&alpha]) colour = UIColor.whiteColor;
        sAlpha = alpha;
        if (alpha < .99) colour = [colour colorWithAlphaComponent:1];
        colour = Shade(colour, alpha);
        if (dim) colour = OnBlack(colour);
        [UIView performWithoutAnimation:^{
            if (g.superview != screen) [screen insertSubview:g aboveSubview:part];
            [g showLabel:l colour:colour dim:dim];
            CGRect r = OnScreen([g room:l], l, screen);
            if (!CGRectEqualToRect(g.frame, r)) g.frame = r;
            if (fabs(g.alpha - part.alpha) > .01) g.alpha = part.alpha;
            g.hidden = part.hidden;
            Off(l, YES);
            CGRect box = CGRectInset(r, kRoom, kRoom); CGFloat one = box.size.height / MAX(sNow, 1);
            if (CGRectIsNull(g.ink)) {   // iOS's own digits: their box has air above and below
                CGFloat w = l.attributedText.length ? MIN(WidthOf(l.attributedText), l.bounds.size.width) : l.bounds.size.width;
                one = l.font.capHeight;
                box = CGRectMake(CGRectGetMidX(box) - w / 2, box.origin.y + (l.bounds.size.height - l.font.lineHeight) / 2 + l.font.ascender - one, w, one);
            }
            CGRect from = g.box; CGFloat was = g.one;
            g.box = box; g.one = one;
            [g morphFrom:from one:was];
            sBottom = CGRectIsNull(g.ink) ? 0 : CGRectGetMaxY(r) - kRoom; sTop = CGRectGetMinY(r) + kRoom;
        }];
        sLast = [NSString stringWithFormat:@"%@ %.1f in %@, alpha %.3f slider %.2f at %.2f colour %@ effect %@, dim %d light %lld/%lld", l.font.fontName, l.font.pointSize, NSStringFromCGRect(g.frame), alpha, RG.clockTint, RG.clockAlpha, colour, Of(Of(vibrant, @"configuration"), @"effectType"), dim, Backlight(screen.traitCollection), sAwake];
    });
}

// MARK: widgets

// They stay under the clock and go with its lower edge. iOS's own places aren't touched: only what is drawn is moved.
static UIView *Sheet(UIView *v) { while (v && ![NSStringFromClass(v.class) isEqualToString:@"CSCoverSheetView"]) v = v.superview; return v; }

// The row with the widgets, and the view that colours it; found by name, or by what they are.
static UIView *Row(UIView *screen) {
    UIView *row = Of(screen, @"complicationRowView");
    if ([row isKindOfClass:UIView.class]) return row;
    for (UIView *t in sTimes.allObjects) if ([t isDescendantOfView:screen])
        for (UIView *k in t.superview.subviews) if ([NSStringFromClass(k.class) isEqualToString:@"CSProminentEmptyElementView"] && k.subviews.count && k.bounds.size.height > 50 && k.bounds.size.height < 110) return k;
    return nil;
}
static UIView *Around(UIView *row) { while (row && ![NSStringFromClass(row.class) isEqualToString:@"BSUIVibrancyEffectView"]) row = row.superview; return row; }

static void Widgets(UIView *screen) {
    TRY({
        UIView *row = Row(screen), *around = Around(row);
        if (!row) return;
        CGFloat one = (sBottom - sTop) / MAX(sNow, 1), more = 0;
        BOOL low = RG.enabled && RG.lockClock && sBottom > 0 && !row.hidden && (around || sHost) && row.superview && screen.bounds.size.height > screen.bounds.size.width;
        BOOL any = NO;   // the row is there without widgets too
        if (low) for (UIView *a in row.subviews) if (a.subviews.count) any = YES;
        sLow = low && any;
        sBelow = 0;
        if (sLow) {
            CGRect at = OnScreen(row.frame, row.superview, screen);
            if (at.origin.y > sTop + one * .6) { sBelow = MAX(CGRectGetMaxY(at) - (sTop + one), 0); more = one * (sNow - 1); }
            else sLow = NO;   // beside the clock, not under it
        }
        if (more > 0) {   // what colours them has to reach as far
            CGRect f = around.frame; CGFloat need = CGRectGetMaxY([row.superview convertRect:row.frame toView:around]) + one * (Taller() - 1) + 10;
            if (around.bounds.size.height < need - 1) [UIView performWithoutAnimation:^{ CGRect g = f; g.size.height = need; around.frame = g; [around layoutIfNeeded]; }];
        }
        if (fabs(row.layer.sublayerTransform.m42 - more) > .05) {
            [CATransaction begin]; [CATransaction setDisableActions:YES];
            row.layer.sublayerTransform = CATransform3DMakeTranslation(0, more, 0);
            [CATransaction commit];
        }
    });
}

// MARK: the clock makes room for notifications

// The highest of all that is to be seen in the list, in points of the sheet. Animated layers count as they are on the
// screen at this moment, all others as they were just set: so the clock isn't a frame behind the finger.
// zero: where the layer's own y = 0 lies.
// A layer with modifiers (below) counts as it was put: what they do is added by Shift(), and the presentation layer has it in
// it already. Counted twice, the clock was up to 350 points off for a second after a stack was mended (0.3.17).
static BOOL Modified(CALayer *l);
static CALayer *Seen(CALayer *k) { return k.animationKeys.count && !Modified(k) ? k.presentationLayer ?: k : k; }
// iOS 17 can move a layer on the screen without an animation of the layer: a "presentation modifier", whose value UIKit
// sets anew for each frame. The layer itself says it is at its end already. Here how far such ones have it from there.
//
// Three things move its upper edge: where its middle is, how tall it is (it grows around its middle) and its transform. A stack
// that opens or closes is moved by the first two: the clock was up to 100 points off (0.3.15). Notifications that come up from
// below by all three: 135 points and from 88 to 100 %, and the clock was up to 106 points off (0.3.16).
static char kMend;
@interface RGMend : NSObject { @public double off; CFTimeInterval began; }
@end
@implementation RGMend
@end
static double Glide(double off, double *v, double t);
static CFTimeInterval sFrame;   // when the frame that is being made will be shown
static CFTimeInterval Shown(void) { CFTimeInterval n = CACurrentMediaTime(); return fabs(sFrame - n) < .05 ? sFrame : n; }
static CGFloat Mended(CALayer *l) {   // what we add ourselves, see Mend()
    RGMend *m = objc_getAssociatedObject(l, &kMend); double v = 0, t = m ? Shown() - m->began : 9;
    return t < 1.2 ? Glide(m->off, &v, MAX(t, 0)) : 0;
}
CGFloat RGModified(CALayer *l, int *count) {
    static SEL all, on, key, value, adds; if (!all) { all = NSSelectorFromString(@"presentationModifiers"); on = NSSelectorFromString(@"isEnabled"); key = NSSelectorFromString(@"keyPath"); value = NSSelectorFromString(@"value"); adds = NSSelectorFromString(@"additive"); }
    if (![l respondsToSelector:all]) return 0;
    const CGFloat p0 = l.position.y, h0 = l.bounds.size.height, a = l.anchorPoint.y; const CATransform3D t0 = l.transform;
    CGFloat p = p0, h = h0, scale = t0.m22, move = t0.m42; int many = 0;
    @try {
        for (id m in ((id (*)(id, SEL))objc_msgSend)(l, all)) {
            if (![m respondsToSelector:key] || ![m respondsToSelector:value] || ([m respondsToSelector:on] && !((BOOL (*)(id, SEL))objc_msgSend)(m, on))) continue;
            NSString *k = ((id (*)(id, SEL))objc_msgSend)(m, key); id v = ((id (*)(id, SEL))objc_msgSend)(m, value);
            BOOL add = [m respondsToSelector:adds] && ((BOOL (*)(id, SEL))objc_msgSend)(m, adds), number = [v isKindOfClass:NSNumber.class];
            const char *t = [v isKindOfClass:NSValue.class] ? [v objCType] : "";
            #define SHOWN(what, is) what = add ? what + (is) : (is)
            if ([k isEqualToString:@"position"] && !strcmp(t, @encode(CGPoint))) SHOWN(p, [v CGPointValue].y);
            else if ([k isEqualToString:@"position.y"] && number) SHOWN(p, [v doubleValue]);
            else if ([k isEqualToString:@"bounds"] && !strcmp(t, @encode(CGRect))) SHOWN(h, [v CGRectValue].size.height);
            else if ([k isEqualToString:@"bounds.size"] && !strcmp(t, @encode(CGSize))) SHOWN(h, [v CGSizeValue].height);
            else if ([k isEqualToString:@"bounds.size.height"] && number) SHOWN(h, [v doubleValue]);
            else if ([k isEqualToString:@"transform.translation.y"] && number) SHOWN(move, [v doubleValue]);
            else if ([k isEqualToString:@"transform"] && !strcmp(t, @encode(CATransform3D))) {
                CATransform3D x = [v CATransform3DValue];
                if (add) { move += x.m42; scale *= x.m22; } else { move = x.m42; scale = x.m22; }
            } else {
                static NSMutableSet *told; if (!told) told = [NSMutableSet new];
                NSString *n = [NSString stringWithFormat:@"%@ %s", k, t];
                if (RGRecording && told.count < 20 && ![told containsObject:n]) { [told addObject:n]; RGRec([@"iOS also moves: " stringByAppendingString:n]); }
                continue;
            }
            many++;
        }
    } @catch (NSException *e) { return 0; }
    if (count) *count += many;
    return p - p0 + move - t0.m42 - a * (h * scale - h0 * t0.m22) + Mended(l);
}
static BOOL Modified(CALayer *l) { int many = 0; RGModified(l, &many); return many > 0; }
static BOOL sTouch;   // a finger moves the list
static CGFloat sEnd;   // the lower end of the lowest notification seen
static void Touched(id v) { if ([v isKindOfClass:UIScrollView.class] && ((UIScrollView *)v).tracking) sTouch = YES; }
// What is inside a notification can still be on its way while the notification itself is at its end already.
static CGFloat Lag(CALayer *l) {
    CGFloat y = 0;
    for (int i = 0; l && i < 4; i++) {
        CALayer *big = nil; for (CALayer *k in l.sublayers) if (!k.hidden && k.bounds.size.height > big.bounds.size.height) big = k;
        CALayer *p = big.animationKeys.count ? big.presentationLayer : nil;
        if (p) y += p.frame.origin.y - big.frame.origin.y;
        l = big;
    }
    return y;
}
static const CGFloat kCard = 16;
static __weak CALayer *sFirstLayer;
// A notification that is wiped away is put beside the screen at once, and 85 points further up; the view stays there for most of a
// second. It still counted: the clock went up under the status bar, and came back late (0.3.18).
static __weak CALayer *sWithin;   // the list
static BOOL Leaving(CALayer *k) {
    CALayer *all = sWithin, *l = k; CGFloat x = 0, wide = all.bounds.size.width; if (!all || wide < 1) return NO;
    for (int i = 0; l && l != all && i < 20; i++, l = l.superlayer) x += l.frame.origin.x - l.superlayer.bounds.origin.x;
    return l == all && (x + k.frame.size.width <= 1 || x >= wide - 1);
}
static NSString *sFirstOne = @"-";   // the notification at the top: what it is and what moves it, for the report
static void Look(CALayer *l, CGFloat zero, float alpha, int deep, CGFloat high, CGFloat *top) {
    for (CALayer *k in l.sublayers.copy) {
        CALayer *p = Seen(k);
        float a = alpha * p.opacity;
        if (p.hidden || a < .1) continue;
        CGRect f = p.frame; CGFloat y = zero + f.origin.y;
        id v = k.delegate;
        if ([v isKindOfClass:UIView.class]) {
            NSString *is = NSStringFromClass([v class]);
            if (([is hasPrefix:@"NCNotificationList"] && [is hasSuffix:@"Cell"]) || [is isEqualToString:@"NCNotificationListSectionHeaderView"] || [is hasPrefix:@"CSAdjunctItem"]) {
                if (Leaving(k)) continue;
                CGFloat lag = Lag(k); y += lag;
                CGFloat from = [is isEqualToString:@"NCNotificationListSectionHeaderView"] ? y : y - kCard;
                if (y < high) sEnd = MAX(sEnd, y + f.size.height);
                if (f.size.height >= 4 && y + f.size.height > 0 && y < high && from < *top) {
                    *top = from; sFirstLayer = k;
                    sFirstOne = [NSString stringWithFormat:@"%@ %.0f %.0f %d", [is hasPrefix:@"NCNotificationList"] ? [is substringFromIndex:18] : is, y - lag - p.frame.origin.y + k.frame.origin.y, lag, (int)k.animationKeys.count];
                }
                continue;
            }
        }
        Touched(v);
        if (deep < 14) Look(k, y - p.bounds.origin.y, a, deep + 1, high, top);
    }
}

// Another one is at the top now: the one above it was wiped away, or a new one has come. The list has not moved, so there is no
// movement to go along with: the clock goes there by itself, as calmly as the list would (0.3.18: within one frame).
static CGFloat Soft(CGFloat top, CGFloat at, CGFloat most, CFTimeInterval n);

@interface RGClockTick : NSObject
@end
static CADisplayLink *sLink; static CFTimeInterval sUntil;

// Where a layer is on the sheet right now, animations included.
static CGFloat HighOf(CALayer *l, CALayer *sheet) {
    CGFloat y = 0;
    for (int i = 0; l && l != sheet && i < 20; i++, l = l.superlayer) {
        CALayer *p = Seen(l), *q = Seen(l.superlayer);
        y += p.frame.origin.y - q.bounds.origin.y;
    }
    return y;
}

// How a movement ends on iOS 27, measured on a 16 Pro Max frame by frame: the clock doesn't stop dead with the title. It goes on getting
// shorter for a moment, slower and slower, until there are 7.7 points more between them. When the title comes down again it first
// takes back what was more, and from then on both go together as before.
static CGFloat sMore; static BOOL sEases;
static void Ease(CGFloat at, BOOL free, CFTimeInterval n) {
    static CGFloat was; static CFTimeInterval last; static double speed; const CGFloat most = 7.7;
    double dt = n - last; if (dt > 0 && dt < .003) { if (at > was) { sMore = MAX(sMore - (at - was), 0); was = at; } return; }   // looked at once more for the same frame
    last = n; CGFloat by = at - was; was = at;
    if (dt > .5 || dt <= 0) { speed = 0; if (free) sMore = most; sEases = NO; return; }   // seen for the first time in a while: it has been standing like that
    speed += (fabs(by) / dt - speed) * (1 - exp(-dt / .03));
    if (by > 0) sMore = MAX(sMore - by, 0);
    if (free) sMore += (most - sMore) * (1 - exp(-MIN(dt, .05) * MAX(1 - speed / 30, 0) / .25));
    if (most - sMore < .1) sMore = most;
    sEases = free && sMore < most;
}

// The clock that is to be seen and the height it should have now. NO: there is none.
static CGFloat sPush;   // how far the notifications push the clock up
static double sBare;    // the height wanted, also below the lowest
static __weak UIView *sPushed, *sSheet, *sShown;   // what is pushed, the sheet it is measured in, and the time itself
static CGFloat sPlace, sTopNow;   // where the clock is with that, 0: at its own place; and where the list begins
static BOOL sHeld;      // iOS has taken the clock and the date away, and they are kept
static CGFloat sLowest, sAt = 1e6;   // the lower end of the list; and where the clock takes the title to be
static BOOL sChase;                  // the list has jumped, the clock is on its way there
// How far the digits stay above the title (or the first notification) while they get shorter, and how much more it is once
// they are at their lowest. From then on the clock goes up and down together with the list.
// 0.3.6: closer, and the same everywhere (up to 0.3.5: 12, and 14.5 more at the lowest, as on iOS 27). The title's own view
// begins 23 points above its letters; a notification without a title is kept as far away as it should look.
static const CGFloat kGap = -4, kMore = 0;

// iOS 27.0.1, read off a recording frame by frame: the only thing that counts is where the title is. Not how many
// notifications there are, nor whether a finger is there, nor which way it goes. (0.2.97 to 0.3.2 tried to know better.)
// iOS 17 now and then puts its list somewhere else for a frame or two, and when a finger takes it, 150 points lower than it
// was, until the finger has caught up. The clock doesn't go along with a jump: it waits, then walks there.
static CFTimeInterval sAsked;
// Without a title there is nothing to keep away from: iOS takes it off within one frame when the list is pushed down. The
// clock then grows as calmly as iOS moves the list (up to 0.3.8 it was there after three frames, which looked like a jump).
static BOOL sGrows;
static void Grow(CGFloat full, CFTimeInterval n) {
    static CFTimeInterval last; static double v;
    const double w = 2 * M_PI / .5;
    if (sAt > 1e5 || sAt >= full || n - sAsked > .5) { sAt = full; sGrows = NO; sAsked = n; return; }
    if (!sGrows) { sGrows = YES; v = 0; last = n; sChase = NO; }
    double dt = MIN(MAX(n - last, 0), 1 / 20.), off = sAt - full, c = v + w * off, e = exp(-w * dt);
    last = sAsked = n;
    sAt = full + (off + c * dt) * e; v = (v - w * c * dt) * e;
    if (full - sAt < .4) { sAt = full; sGrows = NO; }
}
static void FollowTitle(CGFloat top, CGFloat most, CFTimeInterval n) {
    static CFTimeInterval since; static CGFloat lowest; static BOOL leapt;
    BOOL late = n - sAsked > .5; 
    CGFloat dt = MIN(MAX(n - sAsked, 0), 1 / 30.); sAsked = n;
    top = MAX(MIN(top, most), 0);   // further away it makes no difference
    if (sGrows) { sGrows = NO; if (fabs(top - sAt) > 3) { sChase = YES; since = 0; leapt = NO; } }   // it is back before the clock was done
    if (sAt > 1e5 || late) { sAt = top; sChase = leapt = NO; since = 0; return; }
    if (sAt > most) sAt = most;
    CGFloat off = top - sAt;
    if (!sChase && !since && fabs(off) <= MAX(110, 6000 * dt)) { sAt = top; leapt = NO; return; }   // the rule: exactly along with it
    if (!sChase) {
        if (!since) { since = n; leapt = sTouch && off > 0; lowest = top; }
        if (fabs(off) < 3) { sAt = top; since = 0; leapt = NO; return; }   // back again, or caught up with
        if (leapt && sTouch) {
            if (off < 0) { sAt = top; since = 0; leapt = NO; return; }     // the finger has gone past where the clock waits
            lowest = MIN(lowest, top);
            if (top < lowest + 10) return;       // on its way up under the finger
        } else if (leapt) { leapt = NO; since = n; return; }
        else if (n - since < (sTouch ? .025 : .05)) return;
        sChase = YES; since = 0; leapt = NO;
    }
    sAt += off * (1 - exp(-dt / .08));
    if (fabs(top - sAt) < 1.5) { sAt = top; sChase = NO; }
}
// iOS puts the list where it belongs at once, and what is seen goes there on a spring that none of the layers tells about.
// Not only when the finger lets go (0.3.6) but also under it: in a flick the title is up to 130 points behind. Measured on a
// recording and a report of the same moment, frame by frame: always the same spring. 0.3.8: fitted to ten swipes on two
// recordings (up to 0.3.7 without any bounce, and too slow at the end), and what moves it is read where it can be. Only two things are where they say: what is scrolled, and the list while it is pulled up from below.
static UIView *Scroller(UIView *v, int depth) {
    if ([NSStringFromClass(v.class) isEqualToString:@"NCNotificationListView"]) return v;
    for (UIView *k in depth > 0 ? v.subviews : @[]) { UIView *f = Scroller(k, depth - 1); if (f) return f; }
    return nil;
}
static double sSpeed;     // of the title on it
static CGFloat sSpring;   // how far it is from where iOS has put it, for the report
#define kGone 1e6
static double Glide(double off, double *v, double t) {   // how far it is from its place after `t`, and how fast
    const double w = 12.3, z = .9, a = z * w, b = w * sqrt(1 - z * z);
    double e = exp(-a * t), c = cos(b * t), s = sin(b * t), k = (*v + a * off) / b;
    double o = e * (off * c + k * s);
    *v = e * ((k * b - a * off) * c - (off * b + a * k) * s);
    return o;
}
static CGFloat Soft(CGFloat top, CGFloat at, CGFloat most, CFTimeInterval n) {
    static __weak CALayer *was; static BOOL any; static double off; static CFTimeInterval began, last;
    CALayer *now = sFirstLayer; BOOL late = n - last > .3; last = n;
    top = MIN(top, most);
    if (late || at > 1e5 || sGrows) off = 0;
    else if (any && now != was) {
        double leap = MIN(at, most) - top;
        off = !sTouch && at > 0 && top > 0 && fabs(leap) > 8 && fabs(leap) < 400 ? leap : 0;
        began = n + (off < 0 ? .05 : 0);   // what is wiped away needs a moment to be gone
    }
    was = now; any = now != nil;
    if (!off) return top;
    double v = 0, t = MAX(n - began, 0), y = Glide(off, &v, t);
    if (t > 1) { off = 0; return top; }
    return MIN(top + y, most);
}
// `bare`: nothing moves the list that could be read, though it could be before: then it is exactly where it is put, also when
// the finger has let go (0.3.17 made up a slide of 140 points there). Without older
// notifications the whole list follows the finger that way, and a spring of up to 78 points was made up for it (0.3.12: the
// notifications slid over the clock).
static CGFloat Settle(CGFloat top, CGFloat scrolled, BOOL touch, BOOL bare, CFTimeInterval n) {
    static CFTimeInterval last; static double x, v, goal; static BOOL live, pulled;
    double dt = n - last; last = n;
    sSpeed = 0;
    if (top > 1e5) { live = NO; sSpring = 0; return kGone; }
    double place = top + scrolled;
    if (dt > .5) live = NO;
    if (!live) {
        live = YES; pulled = touch; x = goal = place; v = 0; sSpring = 0;
        return top;
    }
    x = goal + Glide(x - goal, &v, dt);
    if (!touch) pulled = NO;
    goal = place;
    if (pulled || bare) { x = place; v = 0; }
    sSpeed = v;
    double u = v, seen = goal + Glide(x - goal, &u, .012);   // the frame is shown a little later than it is made
    sSpring = seen - place;
    return seen - scrolled;
}
// The same, read: what moves the title and all it is in. Seen to be there on 0.3.8, and right within a point. But UIKit
// often sets it anew just after this look, and what it sets is still shown in the same frame: see LastLook() and OnCommit().
static int sRead; static CGFloat sReadOff; static BOOL sByRead;
static CGFloat Shift(CALayer *sheet, int *count) {
    CGFloat y = 0; int i = 0;
    for (CALayer *l = sFirstLayer; l && l != sheet && i < 24; l = l.superlayer, i++) y += RGModified(l, count);
    return y;
}
static CGFloat Read(CGFloat place, CGFloat settled, CALayer *sheet, CFTimeInterval n) {
    sRead = 0; sReadOff = 0; sByRead = NO;
    if (place > 1e5 || settled > 1e5) return settled;
    sReadOff = Shift(sheet, &sRead);
    if (!sRead) return settled;
    sByRead = YES;
    // Taken as it is. Measured on 0.3.31, frame by frame, the first notification is on the screen exactly where this says (within .6
    // points in 95 of 100 of 305 frames), also when it moves in every second frame only. From 0.3.19 on a spring of our own went in between. Under a
    // finger iOS moves the list first and tells only then that it is still seen where it was; the spring took that for an error of
    // 13 points and made up for a part of it, 60 times a second: the clock shook. What was late in 0.3.18 is seen by OnCommit().
    return place + sReadOff;
}
// iOS also animates the view the clock is in, the other way than the list. Made up for a frame late, that put the digits up to
// 25 points too low after the finger was gone (0.3.6). While the clock goes by the list, that view is where it is put, at once.
static BOOL sOurs;
static CGFloat Set(CALayer *l, CALayer *sheet) {
    CGFloat y = 0;
    for (int i = 0; l && l != sheet && i < 20; i++, l = l.superlayer) y += l.frame.origin.y - l.superlayer.bounds.origin.y;
    return y;
}
static void Still(CALayer *l, CALayer *sheet) {
    for (int i = 0; l && l != sheet && i < 20; i++, l = l.superlayer)
        for (NSString *k in l.animationKeys.copy) {
            CAAnimation *a = [l animationForKey:k];
            NSString *p = [a isKindOfClass:CAPropertyAnimation.class] ? ((CAPropertyAnimation *)a).keyPath : k;
            if ([p hasPrefix:@"position"] || [p hasPrefix:@"transform"] || [p hasPrefix:@"bounds"]) [l removeAnimationForKey:k];
        }
}
// The status bar shows the time once iOS takes the clock to be scrolled away. It is kept (see below), so for a moment both could be
// seen. The small one is for when nothing of the large one is left.
static BOOL sTells; static __weak id sCover;
static void AskBar(void) {
    SEL s = NSSelectorFromString(@"_updateStatusBar"); id c = sCover;
    if (RGRecording) RGRec([NSString stringWithFormat:@"large clock %@", sTells ? @"to be seen" : @"away"]);
    if ([c respondsToSelector:s]) @try { ((void (*)(id, SEL))objc_msgSend)(c, s); } @catch (NSException *e) {}
}
static BOOL TimeInBar(void) {
    Class c = NSClassFromString(@"CSCoverSheetViewController"); SEL s = NSSelectorFromString(@"shouldShowLockStatusBarTime");
    Method m = c ? class_getInstanceMethod(c, s) : NULL; if (!m || m == class_getInstanceMethod(class_getSuperclass(c), s) || ![c instancesRespondToSelector:NSSelectorFromString(@"_updateStatusBar")]) return NO;
    BOOL (*was)(id, SEL) = (BOOL (*)(id, SEL))method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^BOOL(id me) {
        BOOL y = was(me, s); sCover = me;
        static int told = -1; int now = y * 2 + sTells; if (RGRecording && now != told) { told = now; RGRec([NSString stringWithFormat:@"time in the status bar: iOS says %d, large clock %d", y, sTells]); }
        return y && !(sTells && RG.enabled && RG.lockClock);
    }));
    return YES;
}
static BOOL Wanted(UIView **time, UIView **screen, double *want) {
    UIView *t = nil; for (UIView *k in sTimes.allObjects) if (k.window && Sheet(k)) t = k;
    UIView *d = t; while (d && ![NSStringFromClass(d.class) isEqualToString:@"CSProminentDisplayView"]) d = d.superview;
    UIView *sheet = Sheet(t);
    if (!d || !sheet || sheet.window.hidden || sheet.window.alpha < .01) { sTells = NO; return NO; }
    CGFloat y = [sheet convertPoint:CGPointZero toView:nil].y, high = sheet.bounds.size.height, top = 1e6;
    if (y <= 1 - high || y >= high - 1) { sTells = NO; return NO; }   // pushed away: the phone is in use
    UIView *list = sList.viewIfLoaded; sTouch = NO; sEnd = 0;
    // When the finger lets go, iOS puts the whole list at its end at once and only animates it there: what counts is
    // where it is on the screen (0.2.72 asked where it was put, and the clock jumped ahead of the notifications).
    if (list.window) {
        CALayer *l = list.layer; sWithin = l;
        Look(l, HighOf(l, sheet.layer) - Seen(l).bounds.origin.y, 1, 0, high, &top);
        sLowest = sEnd;
        static __weak UIView *scroller; if (!scroller || ![scroller isDescendantOfView:list]) scroller = Scroller(list, 4);
        CGFloat place = top;
        static BOOL readable; int count = 0; Shift(sheet.layer, &count); if (count) readable = YES;
        top = Settle(top, scroller ? Seen(scroller.layer).bounds.origin.y : 0, sTouch, readable && !count, CACurrentMediaTime());
        top = Read(place, top, sheet.layer, CACurrentMediaTime());
    } else sByRead = NO;
    double w = Taller(); sBare = w;
    RGClock *g = objc_getAssociatedObject(t, &kClock);
    if (g && !g.hidden && !CGRectIsNull(g.ink) && top < 1e5) {
        CGFloat one = g.ink.size.height / sNow;
        // Measured from where the clock rests, not from where it has scrolled to.
        if (one > 10) {
            double full = w;
            CGFloat most = sTop + full * one + sBelow + kGap + 30;
            FollowTitle(Soft(top, sAt, most, Shown()), most, CACurrentMediaTime());
            Ease(sAt, !sTouch && !sChase && sAt < most - 38, CACurrentMediaTime());   // only while it is shorter than it could be
            double room = (sAt - sMore - kGap - sBelow - sTop) / one;
            sBare = MIN(room, full); w = MAX(sBare, 1);
        }
    } else if (g && !g.hidden && !CGRectIsNull(g.ink)) {   // the list is gone: back to its full height
        sMore = 0; sEases = NO;
        CGFloat one = g.ink.size.height / sNow, most = sTop + w * one + sBelow + kGap + 30;
        if (one > 10) {
            Grow(most - 30, CACurrentMediaTime());
            sBare = MIN((sAt - kGap - sBelow - sTop) / one, w); w = MAX(sBare, 1);
        }
    }
    // iOS can put the clock back in its place while the list still slides down over it: then it's held above the list.
    // And when older notifications are pulled up it moves the clock off the screen and fades it, whether there is room
    // for it or not (0.2.94: 261 points up, with the list at 258). As on iOS 27 it stays until the list pushes it.
    sPush = 0; sTopNow = top;
    static CFTimeInterval touched; CFTimeInterval n = CACurrentMediaTime();
    if (sTouch) touched = n;
    BOOL ours = g && !g.hidden && sBottom > 0 && top < 1e5;
    sOurs = ours && fabs(y) < 1 && !Dim(d);
    CGFloat own = sOurs ? Set(d.layer, sheet.layer) : HighOf(d.layer, sheet.layer);   // where iOS has it
    // iOS also fades it as soon as a finger takes the list, before anything has moved.
    sHeld = ours && !Dim(d) && fabs(y) < 1 && (own < -.5 || n - touched < 1);
    sPlace = own;   // without a list iOS moves the whole clock itself
    if (ours) {
        CGFloat needs = sTop + (sBottom - sTop) / MAX(sNow, 1) + sBelow + kGap + kMore;
        sPlace = MAX(MIN(sAt - needs, 0), -needs - 20);
    }
    sPush = sPlace - own; sPushed = d; sSheet = sheet; sShown = t;
    // Is any of the digits below the status bar? See TimeInBar().
    CGFloat lower = sTop + (sBottom - sTop) / MAX(sNow, 1) + sPlace;
    BOOL told = g && !g.hidden && sBottom > 0 && !Dim(d) && lower > (sTells ? 62 : 74);
    if (told != sTells) { sTells = told; dispatch_async(dispatch_get_main_queue(), ^{ AskBar(); }); }
    *time = t; *screen = d; *want = w;
    return YES;
}

static CFTimeInterval sScroll;   // the last time the list was scrolled

// What carries the push: a view above everything in which iOS places the time. In the display view itself iOS took the push
// off again at its next layout, and the clock crept up and grew while it was to stand still (0.3.0).
static UIView *Holder(UIView *screen) {
    for (UIView *v = screen; v; v = v.superview) if ([NSStringFromClass(v.class) isEqualToString:@"SBFLockScreenDateView"]) return v.superview ?: screen;
    return screen;
}
// iOS puts the time back in its place at once when the finger lets go, and that comes after the look of that frame: for one
// frame the clock stood 250 points too low, under the notifications (0.3.1). So whenever iOS moves it, the push is made to
// fit before anything is drawn.
static void Fit(void) {
    UIView *d = sPushed, *sheet = sSheet;
    if (!d.window || !sheet || sPoster) return;
    CALayer *l = Holder(d).layer; CGFloat now = l.sublayerTransform.m42;
    if (sOurs) Still(d.layer, sheet.layer);
    else if (fabs(now) < .05 && !(sTouch && sTopNow < 1e5)) return;
    CGFloat push = sPlace - (sOurs ? Set(d.layer, sheet.layer) : HighOf(d.layer, sheet.layer));
    if (fabs(push - now) < .05) return;
    sPush = push;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    l.sublayerTransform = CATransform3DMakeTranslation(0, push, 0);
    [CATransaction commit];
}
static BOOL FitAfter(NSString *method) {   // methods with a rectangle, a point or a transform, none of which `AfterSet` can pass on
    Class c = NSClassFromString(@"SBFLockScreenDateView"); SEL s = NSSelectorFromString(method);
    Method m = c ? class_getInstanceMethod(c, s) : NULL; if (!m) return NO;
    BOOL own = m != class_getInstanceMethod(class_getSuperclass(c), s);
    IMP was = own ? method_getImplementation(m) : class_getMethodImplementation(class_getSuperclass(c), s), now = NULL;
    #define FITS(type) now = imp_implementationWithBlock(^(id me, type x) { ((void (*)(id, SEL, type))was)(me, s, x); @try { Fit(); } @catch (NSException *e) {} })
    if ([method isEqualToString:@"setFrame:"]) FITS(CGRect); else if ([method isEqualToString:@"setCenter:"]) FITS(CGPoint); else if ([method isEqualToString:@"setTransform:"]) FITS(CGAffineTransform);
    if (!now) return NO;
    if (own) { method_setImplementation(m, now); return YES; }
    return class_addMethod(c, s, now, method_getTypeEncoding(m));
}
static void Unfade(UIView *time, UIView *screen) {   // also the date and the widgets, which are iOS's own
    NSMutableArray<UIView *> *all = [NSMutableArray arrayWithArray:time.superview.subviews ?: @[]];
    for (UIView *v = time; v && v != screen; v = v.superview) [all addObject:v];
    for (UIView *v in all) if (v.layer.opacity < 1 || [v.layer animationForKey:@"opacity"]) { [v.layer removeAnimationForKey:@"opacity"]; v.layer.opacity = 1; }
}
static void Step(void);
// iOS 17 forgets something when a stack is pulled together while it is still on its way from the frame before: where the group is
// slides there, but how tall it is changes at once, and all notifications jump by half of that. Measured: 112 points in one
// frame, 217 with a tall one, in every second try. So the group is held where it was seen and let go on the same spring.
// Its layers stay where iOS puts them; what is in the group is shown further up or down, by its sublayerTransform.
static NSMapTable<UIView *, NSArray *> *sSeenAt;   // what is changed in this turn: where its upper edge was seen, and its height
static CGFloat EdgeOf(CALayer *l) { return l.position.y - l.anchorPoint.y * l.bounds.size.height * l.transform.m22 + l.transform.m42; }
static int sMends;
static void Mend(void) {
    NSMapTable *all = sSeenAt; sSeenAt = nil;
    for (UIView *v in all) {
        NSArray *was = [all objectForKey:v]; CALayer *l = v.layer; int many = 0;
        CGFloat now = EdgeOf(l) + RGModified(l, &many) - Mended(l), off = [was[0] doubleValue] - now;
        if ([was[1] doubleValue] < 4 || l.bounds.size.height < 4) continue;   // it was empty, or is now: nothing to hold (a new notification came from 30 points too high)
        if (!many || !v.window || fabs(l.bounds.size.height - [was[1] doubleValue]) < 20 || fabs(off) < 20 || fabs(off) > 600) continue;
        RGMend *m = [RGMend new]; m->off = off; m->began = CACurrentMediaTime();
        objc_setAssociatedObject(l, &kMend, m, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        CASpringAnimation *a = [CASpringAnimation animationWithKeyPath:@"sublayerTransform"];
        a.mass = 1; a.stiffness = 12.3 * 12.3; a.damping = 2 * .9 * 12.3; a.duration = 1.2;   // as in Glide()
        if ([a respondsToSelector:@selector(setPreferredFrameRateRange:)]) a.preferredFrameRateRange = CAFrameRateRangeMake(80, 120, 120);
        a.fromValue = [NSValue valueWithCATransform3D:CATransform3DMakeTranslation(0, off, 0)]; a.toValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
        [l addAnimation:a forKey:@"RGMend"];
        // Should iOS slide the height after all, only a moment later, ours goes away again.
        __weak UIView *w = v;
        dispatch_async(dispatch_get_main_queue(), ^{
            CALayer *k = w.layer; if (!k || objc_getAssociatedObject(k, &kMend) != m) return;
            CGFloat d = EdgeOf(k) + RGModified(k, NULL) - Mended(k) - now;
            if (fabs(d - off) > fabs(off) * .3) return;
            objc_setAssociatedObject(k, &kMend, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); [k removeAnimationForKey:@"RGMend"];
            sMends--; if (RGRecording) RGRec(@"iOS slides it itself, not mended");
        });
        sMends++; if (RGRecording) RGRec([NSString stringWithFormat:@"group mended, by %.0f: height %.0f was %.0f", off, l.bounds.size.height, [was[1] doubleValue]]);
    }
    if (all && sLink) Step();
}
static void Before(UIView *v) {   // it is about to be changed
    static Class c; if (!c) c = NSClassFromString(@"NCNotificationListView");
    if (!v.window || ![v.superview isKindOfClass:c] || [sSeenAt objectForKey:v]) return;
    CALayer *l = v.layer;
    if (!sSeenAt) {
        sSeenAt = [NSMapTable weakToStrongObjectsMapTable];
        static SEL s; if (!s) s = NSSelectorFromString(@"addCommitHandler:forPhase:");
        void (^then)(void) = ^{ TRY(Mend()); };
        if ([CATransaction respondsToSelector:s]) ((void (*)(id, SEL, id, int))objc_msgSend)(CATransaction.class, s, then, 1);   // after all layouts, before the frame goes out
        else dispatch_async(dispatch_get_main_queue(), then);
    }
    [sSeenAt setObject:@[ @(EdgeOf(l) + RGModified(l, NULL)), @(l.bounds.size.height) ] forKey:v];
}
static BOOL MendWith(NSString *method) {
    Class c = NSClassFromString(@"NCNotificationListView"); SEL s = NSSelectorFromString(method);
    Method m = c ? class_getInstanceMethod(c, s) : NULL; if (!m) return NO;
    BOOL own = m != class_getInstanceMethod(class_getSuperclass(c), s);
    IMP was = own ? method_getImplementation(m) : class_getMethodImplementation(class_getSuperclass(c), s), now = NULL;
    #define FIRST(type, other) now = imp_implementationWithBlock(^(UIView *me, type x) { @try { if (other) Before(me); } @catch (NSException *e) {} ((void (*)(id, SEL, type))was)(me, s, x); })
    if ([method isEqualToString:@"setFrame:"]) FIRST(CGRect, !CGRectEqualToRect(me.frame, x));
    else if ([method isEqualToString:@"setBounds:"]) FIRST(CGRect, fabs(me.bounds.size.height - x.size.height) > .5);   // not when it is only scrolled
    else if ([method isEqualToString:@"setCenter:"]) FIRST(CGPoint, !CGPointEqualToPoint(me.center, x));
    if (!now) return NO;
    if (own) { method_setImplementation(m, now); return YES; }
    return class_addMethod(c, s, now, method_getTypeEncoding(m));
}
static void LastLook(void) {   // whatever iOS did after our look at this frame
    if (sFirstLayer && sTopNow < 1e5) {   // UIKit may have moved the title on since
        int many = 0; CGFloat y = Shift(sSheet.layer, &many);
        if (many && (!sByRead || fabs(y - sReadOff) > .2)) Step();
    }
    Fit();
    UIView *t = sShown, *d = sPushed;
    if (!sHeld || !t.window || !d) return;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    Unfade(t, d);
    [CATransaction commit];
}
// The push from above, and the glass fades together with iOS's own digits.
static void Hold(UIView *time, UIView *screen) {
    RGClock *g = objc_getAssociatedObject(time, &kClock);
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    UIView *holder = Holder(screen);
    if (holder != screen && screen.layer.sublayerTransform.m42 != 0) screen.layer.sublayerTransform = CATransform3DIdentity;
    if (fabs(holder.layer.sublayerTransform.m42 - sPush) > .05) holder.layer.sublayerTransform = CATransform3DMakeTranslation(0, sPush, 0);
    UIView *part = time; while (part.superview && part.superview != screen) part = part.superview;
    if (sHeld) Unfade(time, screen);
    float a = 1;
    for (CALayer *l in part == time ? @[ part.layer ] : @[ part.layer, time.layer ]) a *= (l.animationKeys.count ? l.presentationLayer ?: l : l).opacity;
    if (g && fabs(g.alpha - a) > .005) [UIView performWithoutAnimation:^{ g.alpha = a; }];
    [CATransaction commit];
}

// The last movement, for the report: milliseconds, where the list begins, the height wanted and the one it has, the push.
static NSMutableArray<NSString *> *sTrack, *sKept;   // kept: the last one in which the list was let go
static void Track(double want) {
    static CFTimeInterval began, last; CFTimeInterval t = CACurrentMediaTime();
    static NSString *was;
    NSString *s = [NSString stringWithFormat:@"%.0f %.2f %.2f %.0f%@%@", sTopNow > 1e5 ? -1 : sTopNow, sBare, sNow, sPush, sTouch ? @" t" : @"", [NSString stringWithFormat:@" at %.0f%@ end %.0f spring %.0f%@", sAt > 1e5 ? -1 : sAt, sChase ? @" chase" : sGrows ? @" grows" : sMore > .05 ? [NSString stringWithFormat:@" more %.1f", sMore] : @"", sLowest, sSpring, sRead ? [NSString stringWithFormat:@" read %.0f of %d", sReadOff, sRead] : @""]];
    if ([s isEqualToString:was]) return;
    if (RGRecording) RGRec([NSString stringWithFormat:@"clock %@ (%@)", s, sFirstOne]);
    if (!sTrack || t - last > .7) { sTrack = [NSMutableArray new]; began = t; }
    was = s; last = t;
    if (sTrack.count < 110) [sTrack addObject:[NSString stringWithFormat:@"%.0f %@ (%@)", (t - began) * 1000, s, sFirstOne]];
}

static int sDraws, sFrames, sMissed; static double sDrawn, sSlowest;   // what the drawing costs, for the report
static void Step(void) {
    if (sSeenAt.count) { static CFTimeInterval since; CFTimeInterval n = CACurrentMediaTime(); if (n - since > .1) since = n; if (n - since < .05) return; }   // iOS is not done yet: Mend() asks again
    TRY({
        UIView *time = nil, *screen = nil; double want = 1;
        if (!Wanted(&time, &screen, &want)) { sUntil = 0; return; }
        Track(want);
        static CGFloat before; static BOOL touch;
        CFTimeInterval t = CACurrentMediaTime();
        if (touch && !sTouch) sKept = sTrack;
        touch = sTouch;
        if (sTouch || sChase || sGrows || sEases || fabs(sTopNow - before) > .05) sUntil = MAX(sUntil, t + .4);
        before = sTopNow;
        static CFTimeInterval drawn;   // drawn once for this frame: again only for what can be seen
        if (fabs(want - sNow) > (drawn == sFrame ? .004 : .0005)) { sNow = want; drawn = sFrame; CFTimeInterval b = CACurrentMediaTime(); Clock(time); b = CACurrentMediaTime() - b; sDraws++; sDrawn += b; sSlowest = MAX(sSlowest, b); }
        Widgets(screen);
        Hold(time, screen);
    });
}
// UIKit can move the list after our look and send the frame out at once, without the run loop coming to rest: LastLook() was not
// asked then, and the clock was one step behind (0.3.18, when the phone was busy). So it is asked when the frame goes out, too.
static void OnCommit(void) {
    static SEL s; if (!s) s = NSSelectorFromString(@"addCommitHandler:forPhase:");
    static BOOL waiting; if (waiting || ![CATransaction respondsToSelector:s]) return;
    waiting = YES;
    void (^then)(void) = ^{ waiting = NO; if (sLink) TRY(LastLook()); };
    ((void (*)(id, SEL, id, int))objc_msgSend)(CATransaction.class, s, then, 1);   // after all layouts
}
@implementation RGClockTick
+ (void)tick:(CADisplayLink *)l {
    sFrame = l.targetTimestamp;
    static CFTimeInterval at; if (l.timestamp - at < .3) { sFrames++; if (l.timestamp - at > 1.6 * l.duration) sMissed++; } at = l.timestamp;
    Step();
    OnCommit();
    if (CACurrentMediaTime() < sUntil) return;
    [l invalidate]; sLink = nil;
    Beat();
}
@end

// Not everything that moves notifications tells about it: a group opens, the list is swiped away. So while the Lock
// Screen is to be seen and lit, a slow look now and then; only when something is different the fast one starts.
static NSTimer *sHeart;
static void Beat(void) {
    if (sHeart || sLink) return;
    sHeart = [NSTimer timerWithTimeInterval:.12 repeats:YES block:^(NSTimer *t) {
        UIView *time = nil, *screen = nil; double want = sNow; BOOL there = NO;
        @try { there = RG.lockClock && RG.enabled && RG.clockTall > .02 && Wanted(&time, &screen, &want) && !Dim(screen); } @catch (NSException *e) {}
        if (!there) { [t invalidate]; sHeart = nil; }
        else if (sChase || sGrows || sEases || fabs(want - sNow) > .002 || fabs(sPush - Holder(screen).layer.sublayerTransform.m42) > .5 || (sHeld && time.superview.layer.opacity * time.layer.opacity < .99)) { sBeats++; Follow(); }   // the last: faded again at rest
    }];
    sHeart.tolerance = .04;
    [NSRunLoop.mainRunLoop addTimer:sHeart forMode:NSRunLoopCommonModes];
}

static void Follow(void) {
    if (sPoster) return;
    if (!RG.lockClock || !RG.enabled || (RG.clockTall <= .02 && sNow <= 1)) return;
    sUntil = CACurrentMediaTime() + .8;
    if (sLink) return;
    sLink = [CADisplayLink displayLinkWithTarget:RGClockTick.class selector:@selector(tick:)];
    if (@available(iOS 15.0, *)) sLink.preferredFrameRateRange = CAFrameRateRangeMake(60, 120, 120);
    [sLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

static NSString *sInsets = @"-";
static BOOL Insets(void) {
    Class c = NSClassFromString(@"CSCombinedListViewController"); SEL s = NSSelectorFromString(@"_listViewDefaultContentInsets");
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    if (!m || method_getNumberOfArguments(m) != 2 || strncmp(method_getTypeEncoding(m), "{UIEdgeInsets=dddd}", 19)) return NO;
    UIEdgeInsets (*before)(id, SEL) = (void *)method_getImplementation(m);
    IMP now = imp_implementationWithBlock(^UIEdgeInsets(id me) {
        UIEdgeInsets i = before(me, s);
        sInsets = [NSString stringWithFormat:@"%.0f %.0f", i.top, i.bottom];
        return i;
    });
    method_setImplementation(m, now);
    return YES;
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

void RGRefreshLockClock(void) {
    sNow = Taller(); Follow();
    for (UIView *t in sTimes.allObjects) {
        Clock(t);
        UIView *d = t; while (d && ![NSStringFromClass(d.class) isEqualToString:@"CSProminentDisplayView"]) d = d.superview;
        [d setNeedsLayout];   // the widgets go down or back
    }
}

// A new minute, font or colour doesn't always bring a layout with it.
static void Changes(void) {
    for (NSString *m in @[ @"setDate:", @"setOverrideString:", @"setPrimaryFont:", @"setPrimaryTextColor:" ])
        if (AfterSet(@"CSProminentTimeView", m, ^(UIView *t) { Clock(t); })) sHooks = [sHooks stringByAppendingFormat:@" %@", m];
    void (^label)(id) = ^(UIView *l) { UIView *t = l.superview; if (t && [sTimes containsObject:t]) Clock(t); };
    for (NSString *m in @[ @"setText:", @"setAttributedText:", @"setFont:" ])
        if (AfterSet(@"_UIAnimatingLabel", m, label)) sHooks = [sHooks stringByAppendingFormat:@" %@", m];
}

// The same clock on iOS's Customise page, always at its full height. See RGPoster.x.
void RGStartPosterClock(void) {
    sPoster = YES;
    sTimes = [NSHashTable weakObjectsHashTable];
    sNow = Taller();
    for (NSString *m in @[ @"layoutSubviews", @"didMoveToWindow", @"_updateTimeString" ])
        if (After(@"CSProminentTimeView", m, ^(UIView *t) { [sTimes addObject:t]; Clock(t); })) sHooks = [sHooks stringByAppendingFormat:@"%@ ", m];
    if (After(@"CSProminentDisplayView", @"layoutSubviews", ^(UIView *d) { for (UIView *t in sTimes.allObjects) if ([t isDescendantOfView:d]) Clock(t); })) sHooks = [sHooks stringByAppendingString:@"display"];
    Changes(); DateColours();
}
// The clock belonging to a view: iOS can have the widgets in a view of their own beside it.
static UIView *TimeFor(UIView *d) {
    for (UIView *v = d; v; v = v.superview) {
        for (UIView *t in sTimes.allObjects) if ([t isDescendantOfView:v]) return t;
        if ([NSStringFromClass(v.class) containsString:@"LockScreenPosterCollectionViewCell"]) break;
    }
    return nil;
}
static NSHashTable<UIView *> *sDisplays;
static void Picture(UIView *d) {
    UIView *t = Pictured(d) ? TimeFor(d) : nil;
    if (!t) return;
    Clock(t);
    Widgets(d);
    UIView *row = Row(d);   // for "Copy details"
    if (row) RGSetState([NSString stringWithFormat:@"%s.3", kRGSeen].UTF8String, (uint64_t)(sTimes.count & 0xFFFF) | (uint64_t)(Around(row) ? 1 : 0) << 16 | (uint64_t)sLow << 32 | (uint64_t)(uint16_t)row.layer.sublayerTransform.m42 << 48);
}
// The same clock on the small pictures of the wallpapers.
void RGStartHostClock(void) {
    if (!NSClassFromString(@"CSProminentTimeView")) dlopen("/System/Library/PrivateFrameworks/CoverSheetKit.framework/CoverSheetKit", RTLD_LAZY);
    if (!NSClassFromString(@"CSProminentTimeView")) return;
    sHost = YES;
    sDisplays = [NSHashTable weakObjectsHashTable];
    RGStartPosterClock();
    if (After(@"CSProminentDisplayView", @"layoutSubviews", ^(UIView *d) { [sDisplays addObject:d]; Picture(d); })) sHooks = [sHooks stringByAppendingString:@" pictures"];
}
void RGShowPosterClock(void) {
    sNow = Taller();
    for (UIView *t in sTimes.allObjects) if (t.window) Clock(t);
    if (sHost) for (UIView *d in sDisplays.allObjects) if (d.window) Picture(d);
}
// Where the digits are in `v`, and how tall they would be at iOS's own height. There is one clock for each page of filters: the one in the middle.
BOOL RGPosterClockBox(UIView *v, CGRect *box, CGFloat *one) {
    CGFloat middle = CGRectGetMidX(v.bounds), best = v.bounds.size.width / 2;
    BOOL found = NO;
    for (UIView *t in sTimes.allObjects) {
        RGClock *g = objc_getAssociatedObject(t, &kClock);
        if (!g || g.hidden || !g.superview || t.window != v.window) continue;
        double p = Morphed(); CGRect b = g.box, a = sMorphBox;   // on its way from another font
        if (p < 1) b = CGRectMake(a.origin.x + (b.origin.x - a.origin.x) * p, a.origin.y + (b.origin.y - a.origin.y) * p, a.size.width + (b.size.width - a.size.width) * p, a.size.height + (b.size.height - a.size.height) * p);
        CGRect r = [g.superview convertRect:b toView:v];
        CGFloat off = fabs(CGRectGetMidX(r) - middle);
        if (off >= best) continue;
        best = off; found = YES;
        *box = r; *one = p < 1 ? sMorphOne + (g.one - sMorphOne) * p : g.one;
    }
    return found;
}
BOOL RGClockMorphs(void) { return Morphed() < 1; }
BOOL RGOwnDigits(void) { return Own(); }
BOOL RGClockResizes(void) { return sFirst; }
void RGClockSlid(double t) { sLive = t > -1.5; if (!sLive) return; RG.clockTint = t; RG.clockAlpha = sAlpha; }
BOOL RGAfter(NSString *c, NSString *m, void (^after)(id)) { return After(c, m, after); }

void RGStartLockClock(void) {
    if (!RG.lockClock) return;   // a respring brings it in
    if (!NSClassFromString(@"CSProminentTimeView")) dlopen("/System/Library/PrivateFrameworks/CoverSheetKit.framework/CoverSheetKit", RTLD_LAZY);
    sTimes = [NSHashTable weakObjectsHashTable];
    NSString *time = @"CSProminentTimeView";
    for (NSString *m in @[ @"layoutSubviews", @"didMoveToWindow", @"_updateTimeString" ])
        if (After(time, m, ^(UIView *t) { [sTimes addObject:t]; Clock(t); })) sHooks = [sHooks stringByAppendingFormat:@"%@ ", m];
    if (After(@"CSProminentDisplayView", @"layoutSubviews", ^(UIView *d) { for (UIView *t in sTimes.allObjects) if ([t isDescendantOfView:d]) Clock(t); Widgets(d); Follow(); })) sHooks = [sHooks stringByAppendingString:@"display"];
    sNow = Taller();
    NSString *list = @"CSCombinedListViewController";
    for (NSString *m in @[ @"_layoutListView", @"viewDidLoad" ]) if (After(list, m, ^(id c) { sList = c; Follow(); })) sHooks = [sHooks stringByAppendingFormat:@" %@", m];
    for (NSString *m in @[ @"scrollViewDidScroll:", @"notificationStructuredListViewControllerDidUpdateVisibleContentExtent:" ]) if (AfterSet(list, m, ^(id c) { sList = c; if ([m hasPrefix:@"scroll"]) sScroll = CACurrentMediaTime(); Follow(); if (sLink) Step(); })) sHooks = [sHooks stringByAppendingFormat:@" %@", m];
    // Each layout of a list or of the whole sheet, and the Lock Screen coming back.
    if (TimeInBar()) sHooks = [sHooks stringByAppendingString:@" bar"];
    for (NSString *c in @[ @"NCNotificationListView", @"CSCoverSheetView" ]) if (After(c, @"layoutSubviews", ^(UIView *v) { Fit(); Follow(); })) sHooks = [sHooks stringByAppendingFormat:@" %@", c];
    for (NSString *m in @[ @"setFrame:", @"setCenter:", @"setTransform:" ]) if (FitAfter(m)) sHooks = [sHooks stringByAppendingFormat:@" fit %@", m];
    // And whatever else moved it: the last look before the frame goes out (Core Animation's own comes at 2000000).
    CFRunLoopObserverRef last = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting | kCFRunLoopExit, true, 1999000, ^(CFRunLoopObserverRef o, CFRunLoopActivity a) { if (sLink) @try { LastLook(); } @catch (NSException *e) {} });
    CFRunLoopAddObserver(CFRunLoopGetMain(), last, kCFRunLoopCommonModes); CFRelease(last);
    [NSNotificationCenter.defaultCenter addObserverForName:UIWindowDidBecomeVisibleNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { if ([NSStringFromClass([n.object class]) isEqualToString:@"SBCoverSheetWindow"]) Follow(); }];
    for (NSString *m in @[ @"setFrame:", @"setBounds:", @"setCenter:" ]) if (MendWith(m)) sHooks = [sHooks stringByAppendingFormat:@" mend %@", m];
    if (Insets()) sHooks = [sHooks stringByAppendingString:@" insets"];
    Changes(); DateColours();
}

static NSString *RGClockText(void) {   // its characters by number: digits only would say the time, that's all it is
    UILabel *l = Of(sTimes.allObjects.firstObject, @"textLabel"); NSMutableString *s = [NSMutableString new];
    if ([l isKindOfClass:UILabel.class]) for (NSUInteger i = 0; i < MIN(l.text.length, 12); i++) [s appendFormat:@"%x.", [l.text characterAtIndex:i]];
    return s;
}

NSString *RGLockClockNote(void) { return [NSString stringWithFormat:@"mends %d first font %@ %d clock %d %.2f wide %.2f bold %.2f tall %.2f to %.0f now %.2f weight %.2f text %@ widgets %d %.0f insets %@ list %d beats %d held %d push %.0f hooks %@ times %d %@ error %@ drawn %d of %d frames, %d late, %.1f ms each, slowest %.1f, more %.1f, minutes %@\n   always on %@\n   moved: %@", sMends, sFirstName, sFirst, RG.lockClock, RG.clockGlass, RG.clockWide, RG.clockBold, RG.clockTall, sBottom, sNow, sWeight, RGClockText(), sLow, sBelow, sInsets, sList != nil, sBeats, sHeld, sPush, sHooks, (int)sTimes.count, sLast, sFailed, sDraws, sFrames, sMissed, sDraws ? sDrawn / sDraws * 1000 : 0, sSlowest * 1000, sMore, sFlip, sDark, [sKept ?: sTrack componentsJoinedByString:@" | "] ?: @"-"]; }
