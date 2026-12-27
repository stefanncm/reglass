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
static BOOL sLow;                       // the widgets are down by the buttons
static double sNow = 1;                 // the height right now: lower than chosen while notifications need the room
static BOOL sMoving;
static CGFloat sCoarse = 2;             // the drawings while the clock moves
static CGFloat sDraw;                   // scale of the drawings, 0: the screen's
static __weak UIViewController *sList;  // CSCombinedListViewController
static void Follow(void);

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

// As on iOS 27: up to 2.75 times the height, and a little wider with it.
static double Taller(void) { return 1 + 1.75 * RG.clockTall; }

// MARK: the outline of the tall digits

typedef struct { double *x, *y; int n, room; int *start; int c, croom; BOOL bad; } Points;
static void Put(Points *p, double x, double y) {
    if (p->bad) return;
    if (p->n == p->room) {
        int r = p->room ? p->room * 2 : 512;
        double *a = realloc(p->x, r * sizeof *a); if (a) p->x = a;
        double *b = realloc(p->y, r * sizeof *b); if (b) p->y = b;
        if (!a || !b) { p->bad = YES; return; }
        p->room = r;
    }
    p->x[p->n] = x; p->y[p->n++] = y;
}
static void Begin(Points *p) {
    if (p->c && p->start[p->c - 1] == p->n) return;
    if (p->c + 2 > p->croom) { int r = p->croom + 16; int *a = realloc(p->start, r * sizeof *a); if (!a) { p->bad = YES; return; } p->start = a; p->croom = r; }
    p->start[p->c++] = p->n;
}
static void Walk(void *info, const CGPathElement *e) {
    Points *p = info; const CGPoint *q = e->points;
    if (p->bad) return;
    if (e->type == kCGPathElementMoveToPoint) { Begin(p); Put(p, q[0].x, q[0].y); return; }
    if (e->type == kCGPathElementCloseSubpath || !p->n) return;
    double x = p->x[p->n - 1], y = p->y[p->n - 1];
    const int k = 32;
    for (int i = 1; i <= k; i++) {
        double t = (double)i / k, u = 1 - t;
        if (e->type == kCGPathElementAddLineToPoint) Put(p, x + (q[0].x - x) * t, y + (q[0].y - y) * t);
        else if (e->type == kCGPathElementAddQuadCurveToPoint) Put(p, u * u * x + 2 * u * t * q[0].x + t * t * q[1].x, u * u * y + 2 * u * t * q[0].y + t * t * q[1].y);
        else Put(p, u * u * u * x + 3 * u * u * t * q[0].x + 3 * u * t * t * q[1].x + t * t * t * q[2].x, u * u * u * y + 3 * u * u * t * q[0].y + 3 * u * t * t * q[1].y + t * t * t * q[2].y);
    }
}
static BOOL Points_(CTFontRef font, CGGlyph g, Points *p) {
    memset(p, 0, sizeof *p);
    CGPathRef path = CTFontCreatePathForGlyph(font, g, NULL);
    if (!path) return NO;
    // Pieces that lie over each other, as variable fonts have them, become one outline. iOS 16 and later.
    static CGPathRef (*join)(CGPathRef, bool); static dispatch_once_t once;
    dispatch_once(&once, ^{ join = (CGPathRef (*)(CGPathRef, bool))dlsym(RTLD_DEFAULT, "CGPathCreateCopyByNormalizing"); });
    CGPathRef one = join ? join(path, false) : NULL;
    CGPathApply(one ?: path, p, Walk);
    if (one) CGPathRelease(one);
    CGPathRelease(path);
    if (!p->bad && p->c) p->start[p->c] = p->n;   // Begin keeps room for it
    return !p->bad && p->c && p->n;
}
static void Free(Points *p) { free(p->x); free(p->y); free(p->start); }

// The digits of the label, s times as tall and at most `most` wide. `size` gets their size; the path starts at its top left, y down.
static CGPathRef TallPath(UILabel *l, double s, CGFloat most, CGSize *size) CF_RETURNS_RETAINED {
    NSMutableAttributedString *t = [l.attributedText mutableCopy];
    if (!t.length || !l.font) return NULL;
    [t enumerateAttribute:NSFontAttributeName inRange:NSMakeRange(0, t.length) options:0 usingBlock:^(id f, NSRange r, BOOL *stop) { if (!f) [t addAttribute:NSFontAttributeName value:l.font range:r]; }];
    CTFontRef base = (__bridge CTFontRef)([t attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL] ?: l.font);
    UniChar one = '1'; CGGlyph g1 = 0; Points p;
    if (!CTFontGetGlyphsForCharacters(base, &one, &g1, 1) || !Points_(base, g1, &p)) return NULL;
    double tall = 0; for (int i = 0; i < p.n; i++) tall = MAX(tall, p.y[i]);
    RGOutline o = { p.c, p.start, p.x, p.y };
    double stem = RGInkAt(&o, tall * .4);
    Free(&p);
    if (tall < 20 || stem <= 0) return NULL;
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)t);
    if (!line) return NULL;
    double wide = CTLineGetTypographicBounds(line, NULL, NULL, NULL), fit = MIN(1, l.bounds.size.width / MAX(wide, 1));   // iOS shrinks a time that is too long
    if (fit > .97) fit = 1;
    double k = MIN(1 + .15 * (s - 1), most / MAX(wide * fit, 1)); if (k < 1) k = 1;
    k *= fit; s *= fit;
    CGMutablePathRef out = CGPathCreateMutable(); BOOL ok = YES;
    for (id each in (__bridge NSArray *)CTLineGetGlyphRuns(line)) {
        CTRunRef run = (__bridge CTRunRef)each;
        CTFontRef font = CFDictionaryGetValue(CTRunGetAttributes(run), kCTFontAttributeName) ?: base;
        CFIndex n = CTRunGetGlyphCount(run);
        for (CFIndex i = 0; i < n && ok; i++) {
            CGGlyph g; CGPoint at;
            CTRunGetGlyphs(run, CFRangeMake(i, 1), &g); CTRunGetPositions(run, CFRangeMake(i, 1), &at);
            CGRect box = CTFontGetBoundingRectsForGlyphs(font, kCTFontOrientationDefault, &g, NULL, 1);
            if (box.size.width < .5) continue;   // a space
            if (!Points_(font, g, &p)) { Free(&p); ok = NO; break; }
            RGOutline q = { p.c, p.start, p.x, p.y };
            RGStretch(&q, tall, stem, s / k);
            for (int c = 0; c < p.c; c++) for (int j = p.start[c]; j < p.start[c + 1]; j++) {
                double x = (at.x + p.x[j]) * k, y = tall * s - (p.y[j] + at.y) * k;
                if (!isfinite(x) || !isfinite(y)) { ok = NO; x = y = 0; }
                if (j == p.start[c]) CGPathMoveToPoint(out, NULL, x, y); else CGPathAddLineToPoint(out, NULL, x, y);
                if (j == p.start[c + 1] - 1) CGPathCloseSubpath(out);
            }
            Free(&p);
        }
    }
    CFRelease(line);
    if (!ok || CGPathIsEmpty(out)) { CGPathRelease(out); return NULL; }
    *size = CGSizeMake(wide * k, tall * s);
    return out;
}

@interface RGClock : UIView
@property (nonatomic) CGRect ink;   // tall digits: the box in the label's own coordinates; else null
@property (nonatomic, weak) UIView *time;
@property (nonatomic, copy) NSString *drawn;
@property (nonatomic) BOOL dim;
@end

static void Clock(UIView *time);

@implementation RGClock { UIView *_blur; CALayer *_shape; CAShapeLayer *_cut, *_body; UIImageView *_fill, *_edge; }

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
    f.opaque = NO; if (sDraw > 0) f.scale = sDraw; f.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:z format:f] imageWithActions:^(UIGraphicsImageRendererContext *x) { b(x.CGContext, (CGRect){ CGPointZero, z }); }];
}

// Whole points: a half filled last row of pixels would stay as a line.
- (CGRect)room:(UILabel *)l {
    CGRect r = CGRectInset(CGRectIsNull(self.ink) ? l.bounds : self.ink, -kRoom, -kRoom);
    r.size = CGSizeMake(ceil(r.size.width), ceil(r.size.height));
    return r;
}

- (void)showLabel:(UILabel *)l colour:(UIColor *)colour dim:(BOOL)dim {
    CGFloat most = MIN(UIScreen.mainScreen.bounds.size.width, UIScreen.mainScreen.bounds.size.height) - 34;
    float s = RG.clockGlass;
    NSString *is = [NSString stringWithFormat:@"%@|%@|%@|%.2f|%.2f|%d|%.3f|%d", l.text, l.font, NSStringFromCGSize(l.bounds.size), s, RG.highlights, RG.clockTall > .02, sNow, sMoving];
    if (![is isEqualToString:self.drawn]) {
        self.drawn = is;
        CGPathRef path = NULL; CGSize tall = CGSizeZero;
        self.ink = CGRectNull;
        if (RG.clockTall > .02) path = TallPath(l, sNow, most, &tall);
        if (path) {   // the tops of the digits stay where they were
            CGFloat base = (l.bounds.size.height - l.font.lineHeight) / 2 + l.font.ascender;
            self.ink = CGRectMake((l.bounds.size.width - tall.width) / 2, base - tall.height / sNow, tall.width, tall.height);
        }
        CGSize z = [self room:l].size;
        CFTimeInterval began = CACurrentMediaTime();
        sDraw = path && sMoving ? sCoarse : 0;   // while it moves the edge is drawn coarser; the digits themselves stay sharp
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
            if (path) { CGContextSetFillColorWithColor(c, UIColor.whiteColor.CGColor); CGContextAddPath(c, path); CGContextFillPath(c); }
            else [mine drawTextInRect:mine.bounds];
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
        if (path) {
            CGAffineTransform in = CGAffineTransformMakeTranslation(kRoom, kRoom);
            CGPathRef moved = CGPathCreateCopyByTransformingPath(path, &in);
            _cut.path = _body.path = moved;
            _cut.contentsScale = _body.contentsScale = UIScreen.mainScreen.scale;
            CGPathRelease(moved); CGPathRelease(path);
            _fill.image = nil;
        } else {
            _shape.contents = (id)shape.CGImage; _shape.contentsScale = shape.scale;
            _fill.image = [shape imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        }
        _body.hidden = !path;
        CALayer *mask = path ? _cut : _shape;
        if (_blur && _blur.layer.mask != mask) _blur.layer.mask = mask;
        if (sDraw > 1 && CACurrentMediaTime() - began > .009) sCoarse = 1;   // too slow for this phone
        sDraw = 0;
        _edge.image = edge;
        [CATransaction commit];
    }
    if (![_fill.tintColor isEqual:colour]) _fill.tintColor = colour;
    if (!_body.hidden) { [CATransaction begin]; [CATransaction setDisableActions:YES]; _body.fillColor = colour.CGColor; [CATransaction commit]; }
    CGFloat a = (_blur && !UIAccessibilityIsReduceTransparencyEnabled() ? .10 : .30) + (_blur ? .88 : .68) * s;
    a = dim ? .55 : MIN(a, 1);
    void (^show)(void) = ^{ self->_fill.alpha = a; self->_blur.alpha = dim ? 0 : 1; self->_edge.alpha = dim ? 0 : 1; };
    if (dim != self.dim && !self.hidden) {   // together with the light of the screen
        self.dim = dim;
        [UIView setAnimationsEnabled:YES];
        [UIView animateWithDuration:.35 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionOverrideInheritedDuration animations:show completion:nil];
        [UIView setAnimationsEnabled:NO];   // as performWithoutAnimation: around this had it
    } else if (fabs(_fill.alpha - a) > .005) show();
    CGRect b = { CGPointZero, [self room:l].size };
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    for (UIView *v in self.subviews) if (!CGRectEqualToRect(v.frame, b)) v.frame = b;
    for (CALayer *k in @[ _shape ?: _cut, _cut, _body ]) if (!CGRectEqualToRect(k.frame, b)) k.frame = b;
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
            if (screen) sBottom = 0;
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
            CGRect r = [l convertRect:[g room:l] toView:screen];
            if (!CGRectEqualToRect(g.frame, r)) g.frame = r;
            if (fabs(g.alpha - part.alpha) > .01) g.alpha = part.alpha;
            g.hidden = part.hidden;
            Off(l, YES);
            sBottom = CGRectIsNull(g.ink) ? 0 : CGRectGetMaxY(r) - kRoom; sTop = CGRectGetMinY(r) + kRoom;
        }];
        sLast = [NSString stringWithFormat:@"%@ %.1f in %@, colour %@ effect %@, dim %d light %lld/%lld", l.font.fontName, l.font.pointSize, NSStringFromCGRect(g.frame), colour, Of(Of(vibrant, @"configuration"), @"effectType"), dim, Backlight(screen.traitCollection), sAwake];
    });
}

// MARK: widgets

// A tall clock takes their place, so they go down to just above the buttons, as on iOS 27. iOS's own layout puts
// them back whenever it runs; this comes after it.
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
        UIView *row = Row(screen), *around = Around(row), *sheet = Sheet(screen);
        CGSize z = sheet.bounds.size;
        BOOL was = sLow;
        BOOL low = RG.enabled && RG.lockClock && sBottom > 0 && RG.clockTall > .1 && sheet && z.height > z.width
            && [row isKindOfClass:UIView.class] && [around isKindOfClass:UIView.class] && !row.hidden && [row isDescendantOfView:around] && row.superview;
        BOOL any = NO;   // the row is there without widgets too
        if (low) for (UIView *a in row.subviews) if (a.subviews.count) any = YES;
        low = low && any;
        if (low) {   // held against the sheet: the clock may scroll away, they don't
            CGFloat h = row.bounds.size.height, y = z.height - 118 - h;
            CGFloat there = [sheet convertPoint:CGPointMake(0, y) toView:around].y;
            [UIView performWithoutAnimation:^{
                CGRect a = around.bounds, f = around.frame;
                if (a.size.height < there + h) { f.size.height = there + h + 40; around.frame = f; [around layoutIfNeeded]; }
                CGRect g = row.frame; CGFloat to = [sheet convertPoint:CGPointMake(0, y) toView:row.superview].y;
                if (fabs(g.origin.y - to) > .3) { g.origin.y = to; row.frame = g; }
            }];
        }
        sLow = low;
        if (!low && was && [row isKindOfClass:UIView.class]) row.alpha = 1;
        SEL lay = NSSelectorFromString(@"layoutListView");
        if (low != was && [sList respondsToSelector:lay]) dispatch_async(dispatch_get_main_queue(), ^{ TRY({ ((void (*)(id, SEL))objc_msgSend)(sList, lay); }) });
    });
}

// MARK: the clock makes room for notifications

// The highest of all that is to be seen in the list, and whether something lies over the widgets. As it is on the
// screen at this moment, animations included.
static void Look(CALayer *l, CALayer *sheet, float alpha, int deep, CGRect widgets, CGFloat *top, CGFloat *over) {
    CALayer *p = l.presentationLayer ?: l;
    alpha *= p.opacity;
    if (p.hidden || alpha < .1 || deep > 14) return;
    id v = l.delegate;
    if ([v isKindOfClass:UIView.class]) {
        NSString *is = NSStringFromClass([v class]);
        if (([is hasPrefix:@"NCNotificationList"] && [is hasSuffix:@"Cell"]) || [is isEqualToString:@"NCNotificationListSectionHeaderView"] || [is hasPrefix:@"CSAdjunctItem"]) {
            CGRect r = [p convertRect:p.bounds toLayer:sheet.presentationLayer ?: sheet];
            if (r.size.height < 4 || CGRectGetMaxY(r) < 0 || r.origin.y > sheet.bounds.size.height) return;
            *top = MIN(*top, r.origin.y);
            CGRect both = CGRectIntersection(r, widgets);
            if (!CGRectIsNull(both) && both.size.width > 4) *over = MAX(*over, both.size.height);
            return;
        }
    }
    for (CALayer *k in l.sublayers.copy) Look(k, sheet, alpha, deep + 1, widgets, top, over);
}

@interface RGClockTick : NSObject
@end
static CADisplayLink *sLink; static CFTimeInterval sUntil;

static void Step(void) {
    TRY({
        UIView *time = nil; for (UIView *t in sTimes.allObjects) if (t.window && Sheet(t)) time = t;
        UIView *screen = time; while (screen && ![NSStringFromClass(screen.class) isEqualToString:@"CSProminentDisplayView"]) screen = screen.superview;
        UIView *sheet = Sheet(time), *row = Row(screen);
        if (!screen || !sheet) { sUntil = 0; return; }
        CGFloat top = 1e6, over = 0;
        CGRect w = sLow && [row isKindOfClass:UIView.class] ? CGRectInset([row convertRect:row.bounds toView:sheet], 0, 2) : CGRectNull;
        UIView *list = sList.viewIfLoaded;
        if (list.window) Look(list.layer, sheet.layer, 1, 0, w, &top, &over);
        double want = Taller();
        RGClock *g = objc_getAssociatedObject(time, &kClock);
        if (g && !g.hidden && !CGRectIsNull(g.ink) && top < 1e5) {
            CGFloat from = sTop, one = g.ink.size.height / sNow;
            // Measured from where the clock rests, not from where it has scrolled to: it comes back low and then grows.
            if (one > 10) want = MIN(MAX((top - 14 - from) / one, 1), want);
        }
        if (fabs(want - sNow) > .004) {   // a jump is walked, a finger is followed
            double d = want - sNow;
            sNow = fabs(d) > .25 ? sNow + d * .3 : want;
            sMoving = YES; sUntil = MAX(sUntil, CACurrentMediaTime() + .2);
            Clock(time);
        }
        Widgets(screen);
        if (sLow) { CGFloat a = MIN(MAX(1 - over / 20, 0), 1); if (fabs(row.alpha - a) > .01) row.alpha = a; }   // never two things over each other
    });
}
@implementation RGClockTick
+ (void)tick:(CADisplayLink *)l {
    Step();
    if (CACurrentMediaTime() < sUntil) return;
    [l invalidate]; sLink = nil;
    if (sMoving) { sMoving = NO; for (UIView *t in sTimes.allObjects) Clock(t); }   // at rest: the fine drawing
}
@end

static void Follow(void) {
    if (!RG.lockClock || !RG.enabled || (RG.clockTall <= .02 && sNow <= 1)) return;
    sUntil = CACurrentMediaTime() + .8;
    if (sLink) return;
    sLink = [CADisplayLink displayLinkWithTarget:RGClockTick.class selector:@selector(tick:)];
    [sLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

// Room for them under the notifications.
static NSString *sInsets = @"-";
static BOOL Insets(void) {
    Class c = NSClassFromString(@"CSCombinedListViewController"); SEL s = NSSelectorFromString(@"_listViewDefaultContentInsets");
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    if (!m || method_getNumberOfArguments(m) != 2 || strncmp(method_getTypeEncoding(m), "{UIEdgeInsets=dddd}", 19)) return NO;
    UIEdgeInsets (*before)(id, SEL) = (void *)method_getImplementation(m);
    IMP now = imp_implementationWithBlock(^UIEdgeInsets(id me) {
        UIEdgeInsets i = before(me, s);
        sInsets = [NSString stringWithFormat:@"%.0f %.0f", i.top, i.bottom];
        if (sLow) { i.bottom += 86; if (i.top > 260) i.top -= 80; }   // their old place is free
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
    for (NSString *m in @[ @"scrollViewDidScroll:", @"notificationStructuredListViewControllerDidUpdateVisibleContentExtent:" ]) if (AfterSet(list, m, ^(id c) { sList = c; Follow(); })) sHooks = [sHooks stringByAppendingFormat:@" %@", m];
    if (Insets()) sHooks = [sHooks stringByAppendingString:@" insets"];
    // A new minute, font or colour doesn't always bring a layout with it.
    for (NSString *m in @[ @"setDate:", @"setOverrideString:", @"setPrimaryFont:", @"setPrimaryTextColor:" ])
        if (AfterSet(time, m, ^(UIView *t) { Clock(t); })) sHooks = [sHooks stringByAppendingFormat:@" %@", m];
    void (^label)(id) = ^(UIView *l) { UIView *t = l.superview; if (t && [sTimes containsObject:t]) Clock(t); };
    for (NSString *m in @[ @"setText:", @"setAttributedText:", @"setFont:" ])
        if (AfterSet(@"_UIAnimatingLabel", m, label)) sHooks = [sHooks stringByAppendingFormat:@" %@", m];
}

NSString *RGLockClockNote(void) { return [NSString stringWithFormat:@"clock %d %.2f tall %.2f to %.0f now %.2f widgets down %d insets %@ list %d hooks %@ times %d %@ error %@", RG.lockClock, RG.clockGlass, RG.clockTall, sBottom, sNow, sLow, sInsets, sList != nil, sHooks, (int)sTimes.count, sLast, sFailed]; }
