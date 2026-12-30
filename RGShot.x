// The page of a screenshot. Measured on iOS 27.0.1 (SE): no bar, one row of glass with a round X (away with it, without asking), undo and
// redo once there is something to undo, the pen and Share, and a white tick with the list of what to do with it. The frame around
// the picture is thin: round corners as long as all of it is there, square ones as soon as it is cropped or zoomed.
// iOS 17 has all of these buttons: hers stay where they are, out of sight, and are pressed from here.
#import "RGShared.h"
#import <objc/message.h>
#import <objc/runtime.h>

#define TRY(...) @try { __VA_ARGS__; } @catch (NSException *e) { sWrong = [NSString stringWithFormat:@"%@ %@", e.name, e.reason]; }
static NSString *sWrong;
static const CGFloat kRound = 44, kSide = 16, kApart = 12, kPair = 103, kBetween = 55;

static id Of(id o, NSString *key) { @try { return [o valueForKey:key]; } @catch (NSException *e) { return nil; } }
static void Hide(UIView *v, BOOL y) {   // out of sight; what is under a finger there doesn't change
    BOOL is = [v.layer.mask.name isEqualToString:@"RGHide"]; if (is == y || (y && v.layer.mask)) return;
    if (y) { CALayer *m = [CALayer layer]; m.name = @"RGHide"; v.layer.mask = m; } else v.layer.mask = nil;
}
static BOOL On(void) { return RG.enabled && RG.appOn && RG.toolbars; }

// ---------------------------------------------------------------- the row ---

@interface RGShotButton : UIButton
@end
@implementation RGShotButton
- (void)setHighlighted:(BOOL)y { [super setHighlighted:y]; self.imageView.alpha = y ? .4 : 1; }
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)e { return CGRectContainsPoint(CGRectInset(self.bounds, -3, -6), p); }
@end

@interface RGShotRow : UIView
@property (nonatomic, weak) UIView *page;   // SSSScreenshotsView
@end
static char kRow, kDrawn;
static NSHashTable<UIView *> *sPages;
static BOOL sThrow; static CFTimeInterval sThrown; static int sGone;

@implementation RGShotRow { RGGlassView *_glass[4]; RGShotButton *_x, *_undo, *_redo, *_pen, *_share, *_tick; UIView *_under; UIMenu *_menu; BOOL _back, _there, _drawing; }

static UIImage *Symbol(NSString *n, CGFloat size) { return [[UIImage systemImageNamed:n withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:size weight:UIImageSymbolWeightMedium]] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]; }
- (RGShotButton *)button:(NSString *)symbol size:(CGFloat)size name:(NSString *)name does:(SEL)what {
    RGShotButton *b = [RGShotButton buttonWithType:UIButtonTypeCustom];
    for (NSString *k in @[ @"adjustsImageWhenHighlighted", @"adjustsImageWhenDisabled" ]) @try { [b setValue:@NO forKey:k]; } @catch (NSException *e) {}   // we do that ourselves
    b.tintColor = UIColor.labelColor;
    [b setImage:Symbol(symbol, size) forState:UIControlStateNormal]; b.accessibilityLabel = name;
    if (what) [b addTarget:self action:what forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:b]; return b;
}
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        for (int i = 0; i < 4; i++) { _glass[i] = [[RGGlassView alloc] initWithStyle:RGStyleGlass]; _glass[i].userInteractionEnabled = NO; [self addSubview:_glass[i]]; }
        _glass[3].fill = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
            if (RG.borderTheme) return [UIColor colorWithRed:.0 green:.48 blue:1 alpha:1];   // blue when themed, like iOS 27's Done button
            return [UIColor colorWithWhite:t.userInterfaceStyle == UIUserInterfaceStyleDark ? .86 : .1 alpha:1];   // dark: measured, light: not seen yet
        }];
        _x = [self button:@"xmark" size:19 name:@"Delete" does:@selector(away)];
        _undo = [self button:@"arrow.uturn.backward" size:18 name:@"Undo" does:@selector(undo)];
        _redo = [self button:@"arrow.uturn.forward" size:18 name:@"Redo" does:@selector(redo)];
        _under = [UIView new]; _under.backgroundColor = UIColor.labelColor; _under.layer.cornerRadius = 11.5; _under.userInteractionEnabled = NO; _under.hidden = YES; [self addSubview:_under];
        _pen = [self button:@"pencil.tip.crop.circle" size:20 name:@"Markup" does:@selector(pen)];
        _share = [self button:@"square.and.arrow.up" size:19 name:@"Share" does:@selector(share)];
        _tick = [self button:@"checkmark" size:19 name:@"Done" does:NULL]; _tick.tintColor = UIColor.systemBackgroundColor;
        if ([_tick respondsToSelector:@selector(setShowsMenuAsPrimaryAction:)]) _tick.showsMenuAsPrimaryAction = YES;
        _undo.alpha = _redo.alpha = _glass[1].alpha = 0;
    }
    return self;
}
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e { UIView *v = [super hitTest:p withEvent:e]; return v == self ? nil : v; }

- (UIViewController *)owner { UIResponder *r = self.page.nextResponder; return [r isKindOfClass:UIViewController.class] ? (UIViewController *)r : nil; }
- (void)press:(NSString *)key {   // iOS's own button
    TRY({
        UIBarButtonItem *i = Of(self.owner, key);
        if (i.enabled && i.action) [UIApplication.sharedApplication sendAction:i.action to:i.target from:i forEvent:nil];
    });
}
- (void)undo { [self press:@"_undoItem"]; }
- (void)redo { [self press:@"_redoItem"]; }
- (void)pen { [self press:@"_annotationEnabledButton"]; }
- (void)share { [self press:@"_shareItem"]; }
// iOS's own "Delete Screenshot", its question answered at once: it goes to Recently Deleted like any other.
- (void)away {
    if (sThrow && CACurrentMediaTime() - sThrown < 1.5) return;
    sThrow = YES; sThrown = CACurrentMediaTime();
    [self press:@"_deleteItem"];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, y = self.bounds.size.height / 2, t = y - kRound / 2, in = (kPair - kBetween) / 2, pair = w - kSide - kRound - kApart - kPair, left = kSide + kRound + kApart;
    CGRect f[4] = { { { kSide, t }, { kRound, kRound } }, { { left, t }, { kPair, kRound } }, { { pair, t }, { kPair, kRound } }, { { w - kSide - kRound, t }, { kRound, kRound } } };
    for (int i = 0; i < 4; i++) if (!CGRectEqualToRect(_glass[i].frame, f[i])) _glass[i].frame = f[i];
    CGRect (^at)(CGFloat) = ^CGRect(CGFloat x) { return CGRectMake(x - kRound / 2, t, kRound, kRound); };
    _x.frame = at(kSide + kRound / 2); _tick.frame = at(w - kSide - kRound / 2);
    _undo.frame = at(left + in); _redo.frame = at(left + in + kBetween); _pen.frame = at(pair + in); _share.frame = at(pair + in + kBetween);
    _under.bounds = CGRectMake(0, 0, 23, 23); _under.center = _pen.center;
}

- (void)look {
    UIViewController *c = self.owner; UIBarButtonItem *undo = Of(c, @"_undoItem"), *redo = Of(c, @"_redoItem"), *done = Of(c, @"_doneItem"), *share = Of(c, @"_shareItem");
    BOOL drawing = [Of(c, @"_annotationModeEnabled") boolValue], back = undo.enabled || redo.enabled;
    if (_drawing != drawing || !_there) {   // on: a white disc with the pen dark in it
        _drawing = drawing; _under.hidden = !drawing; UIImage *full = drawing ? Symbol(@"pencil.tip.crop.circle.fill", 20) : nil;
        [_pen setImage:full ?: Symbol(@"pencil.tip.crop.circle", 20) forState:UIControlStateNormal];
        if (full) _under.hidden = YES;
        _pen.tintColor = drawing && !full ? UIColor.systemBackgroundColor : UIColor.labelColor;
        _pen.accessibilityTraits = UIAccessibilityTraitButton | (drawing ? UIAccessibilityTraitSelected : 0);
    }
    if (back != _back) {
        _back = back;
        [UIView animateWithDuration:_there ? .25 : 0 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{ self->_undo.alpha = self->_redo.alpha = self->_glass[1].alpha = back; } completion:nil];
    }
    #define SET(b, y) { BOOL v = (y); if (b.enabled != v) { b.enabled = v; b.tintColor = v ? UIColor.labelColor : [UIColor.labelColor colorWithAlphaComponent:.3]; } }
    SET(_undo, undo.enabled); SET(_redo, redo.enabled); SET(_share, !share || share.enabled);
    UIMenu *m = done.menu; SEL build = NSSelectorFromString(@"_buildDoneMenu");
    if (!m && !_menu && [c respondsToSelector:build]) m = ((id (*)(id, SEL))objc_msgSend)(c, build);
    if (m && m != _menu) { _menu = m; _tick.menu = m; }
    _tick.tintColor = RG.borderTheme ? UIColor.whiteColor : UIColor.systemBackgroundColor;
    _there = YES;
}
@end

// Only while iOS shows the usual buttons: a page of Safari being cut has others.
static BOOL Usual(UIView *page) {
    UIView *bar = Of(page, @"topBar"); CGSize z = page.window.bounds.size;
    if (!On() || !bar || !bar.superview || z.width < 300 || z.width > 500 || z.height < z.width || bar.bounds.size.height < 40) return NO;
    id c = page.nextResponder, gone = Of(c, @"_deleteItem"), done = Of(c, @"_doneItem"); UINavigationItem *n = [bar isKindOfClass:UINavigationBar.class] ? ((UINavigationBar *)bar).topItem : nil;
    return gone && done && [n.rightBarButtonItems containsObject:gone] && [n.leftBarButtonItems containsObject:done];
}
static void Row(UIView *page) {
    UIView *bar = Of(page, @"topBar"); RGShotRow *row = objc_getAssociatedObject(page, &kRow); BOOL usual = Usual(page);
    if (!usual) {
        if (row && !row.hidden) { row.hidden = YES; for (UIView *k in bar.subviews) { Hide(k, NO); if (![NSStringFromClass(k.class) containsString:@"Background"]) k.userInteractionEnabled = YES; k.accessibilityElementsHidden = NO; } }
        return;
    }
    if (!row) {
        RGGuardWorking();
        row = [[RGShotRow alloc] initWithFrame:bar.frame]; row.page = page; row.alpha = 0;
        objc_setAssociatedObject(page, &kRow, row, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (row.superview != bar.superview || [bar.superview.subviews indexOfObjectIdenticalTo:row] < [bar.superview.subviews indexOfObjectIdenticalTo:bar]) [bar.superview insertSubview:row aboveSubview:bar];
    for (UIView *k in bar.subviews) { Hide(k, YES); if (k.userInteractionEnabled) k.userInteractionEnabled = NO; if (!k.accessibilityElementsHidden) k.accessibilityElementsHidden = YES; }
    if (row.hidden) row.hidden = NO;
    CGRect f = CGRectMake(bar.center.x - bar.bounds.size.width / 2, bar.center.y - bar.bounds.size.height / 2, bar.bounds.size.width, bar.bounds.size.height);
    if (!CGRectEqualToRect(row.frame, f)) [UIView performWithoutAnimation:^{ row.frame = f; [row layoutIfNeeded]; }];
    CGFloat a = bar.hidden ? 0 : bar.alpha;
    if (fabs(row.alpha - a) > .01) [UIView animateWithDuration:.25 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{ row.alpha = a; } completion:nil];
    [row look];
}

// -------------------------------------------------------------- the frame ---

// Lines of two points. The whole picture has round corners itself, and the lines go around it two points off; a cropped one is square, and
// they touch it. Both change together.
static const CGFloat kLine = 2, kArm = 33, kMiddle = 34, kRadius = 27.3, kPicture = 23.3, kBox = 41, kOut = 8;
static char kClip;
@interface RGShotFrame : NSObject { @public UIView *corner[4], *ring[4], *side[4]; CGFloat round, from, to; CFTimeInterval began; CADisplayLink *link; BOOL set; }
@property (nonatomic, weak) UIView *overlay;
@end
static UIColor *Ink(UIView *overlay) { UIView *l = [Of(overlay, @"_lineViews") firstObject]; UIColor *c = l.backgroundColor; return [c isKindOfClass:UIColor.class] ? c : UIColor.whiteColor; }   // as iOS's own

static CGFloat Eased(CGFloat x) {   // the curve measured: iOS's default one (.25 .1 .25 1), over .4 s
    if (x <= 0) return 0; if (x >= 1) return 1;
    CGFloat lo = 0, hi = 1, t = x;
    for (int i = 0; i < 24; i++) { t = (lo + hi) / 2; CGFloat u = 1 - t, v = 3 * u * u * t * .25 + 3 * u * t * t * .25 + t * t * t; if (v < x) lo = t; else hi = t; }
    CGFloat u = 1 - t; return 3 * u * u * t * .1 + 3 * u * t * t + t * t * t;
}

@implementation RGShotFrame
- (void)dealloc { [link invalidate]; }
static CGFloat Off(CGFloat p) { return 1 + 2 * p; }   // the middle of the line, out from the picture
- (void)make:(UIView *)box {
    UIColor *ink = Ink(self.overlay);
    for (int i = 0; i < 4; i++) {
        UIView *c = corner[i] = [UIView new], *s = side[i] = [UIView new];
        UIView *g = ring[i] = [UIView new];   // a large frame of which only this corner is seen: it has the rounding of iOS
        g.layer.borderColor = [ink resolvedColorWithTraitCollection:box.traitCollection].CGColor; g.layer.borderWidth = kLine; g.layer.cornerCurve = kCACornerCurveContinuous; [c addSubview:g]; c.clipsToBounds = YES;
        c.bounds = CGRectMake(0, 0, kBox, kBox); c.transform = CGAffineTransformMakeScale(i & 1 ? -1 : 1, i & 2 ? -1 : 1);   // all four are the upper left one, mirrored
        s.backgroundColor = ink;
        for (UIView *v in @[ c, s ]) { v.userInteractionEnabled = NO; v.accessibilityElementsHidden = YES; [box addSubview:v]; }
    }
}
- (void)draw {   // in a box whose point (8, 8) is the corner of the picture
    CGFloat o = kOut - Off(round) - kLine / 2;
    [UIView performWithoutAnimation:^{ for (int i = 0; i < 4; i++) { self->ring[i].frame = CGRectMake(o, o, 200, 200); self->ring[i].layer.cornerRadius = kRadius * self->round; } }];
    [self clip];
}
- (void)clip {   // the picture; not while it is a small one in the corner of the screen, there iOS does it
    UIView *v = self.overlay, *in = Of(v.superview, @"_scrollViewContainerView"); if (!in) return;
    BOOL ours = [objc_getAssociatedObject(in, &kClip) boolValue], want = corner[0].alpha > .01 && round > .001;
    if (!want && !ours) return;
    CGFloat r = want ? kPicture * round : 0;
    if (want && !ours && in.layer.cornerRadius > .1) return;
    if (ours != want) objc_setAssociatedObject(in, &kClip, @(want), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (fabs(in.layer.cornerRadius - r) < .01) return;
    [CATransaction begin]; [CATransaction setDisableActions:YES]; in.layer.cornerCurve = kCACornerCurveContinuous; in.layer.cornerRadius = r; [CATransaction commit];
}
- (void)place:(CGSize)z {   // within iOS's animation, if there is one
    CGFloat h = kBox / 2 - kOut, o = Off(round);
    for (int i = 0; i < 4; i++) {
        CGPoint c = CGPointMake(i & 1 ? z.width - h : h, i & 2 ? z.height - h : h);
        if (!CGPointEqualToPoint(corner[i].center, c)) corner[i].center = c;
        BOOL across = i < 2; CGFloat m = MIN(kMiddle, MAX((across ? z.width : z.height) - 2 * kArm - 8, 0));   // a small piece: no room between the corners
        CGRect f = i == 0 ? CGRectMake((z.width - m) / 2, -o - kLine / 2, m, kLine) : i == 1 ? CGRectMake((z.width - m) / 2, z.height + o - kLine / 2, m, kLine)
                 : i == 2 ? CGRectMake(-o - kLine / 2, (z.height - m) / 2, kLine, m) : CGRectMake(z.width + o - kLine / 2, (z.height - m) / 2, kLine, m);
        if (!CGRectEqualToRect(side[i].frame, f)) side[i].frame = f;
    }
}
- (void)step {
    CGFloat x = (CACurrentMediaTime() - began) / .4;
    round = from + (to - from) * Eased(x);
    if (x >= 1 || !self.overlay.window) { round = to; [link invalidate]; link = nil; }
    [self draw]; UIView *v = self.overlay; if (v) [UIView performWithoutAnimation:^{ [self place:v.bounds.size]; }];
}
- (void)whole:(BOOL)y {
    if (set && to == y) return;
    to = y;
    if (!set) { set = YES; round = y; [self draw]; return; }
    from = round; began = CACurrentMediaTime();
    if (!link) { link = [CADisplayLink displayLinkWithTarget:self selector:@selector(step)]; [link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes]; }
}
- (void)show:(BOOL)y corners:(CGFloat)a sides:(CGFloat)b {
    for (int i = 0; i < 4; i++) { if (fabs(corner[i].alpha - a * y) > .004) corner[i].alpha = a * y; if (fabs(side[i].alpha - b * y) > .004) side[i].alpha = b * y; }
    [self clip];
}
@end

static BOOL Whole(UIView *overlay) {   // all of the picture inside the frame, also while two fingers are at it
    UIView *root = overlay.superview, *pic = Of(root, @"viewToCrop"); if (!pic || !pic.window) return YES;
    CGSize a = [pic convertRect:pic.bounds toView:overlay].size, b = overlay.bounds.size;
    return a.width < b.width + 1.5 && a.height < b.height + 1.5;
}
static NSArray *Theirs(UIView *overlay) { return [[(Of(overlay, @"_cornerViews") ?: @[]) arrayByAddingObjectsFromArray:Of(overlay, @"_grabberViews") ?: @[]] arrayByAddingObjectsFromArray:Of(overlay, @"_lineViews") ?: @[]]; }
static void Frame(UIView *v) {
    RGShotFrame *f = objc_getAssociatedObject(v, &kDrawn); UIView *box = Of(v, @"_containerView");
    if (!box || v.bounds.size.width < 10) return;
    if (!On()) { if (f) { [f show:NO corners:0 sides:0]; for (UIView *k in Theirs(v)) Hide(k, NO); } return; }
    if (!f) {
        RGGuardWorking();
        f = [RGShotFrame new]; f.overlay = v; objc_setAssociatedObject(v, &kDrawn, f, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [UIView performWithoutAnimation:^{ [f make:box]; [f whole:Whole(v)]; [f place:v.bounds.size]; }];
    }
    for (UIView *k in Theirs(v)) Hide(k, YES);
    [f place:v.bounds.size];
    [f show:YES corners:[Of(v, @"cornerGrabberAlpha") doubleValue] sides:[Of(v, @"lineGrabberAlpha") doubleValue]];
}

// ------------------------------------------------------------------ start ---

static void Find(UIView *v, Class c, int deep, NSMutableArray *out) { if ([v isKindOfClass:c]) { [out addObject:v]; return; } if (deep > 0) for (UIView *k in v.subviews) Find(k, c, deep - 1, out); }
static void Look(UIView *page) {
    static BOOL busy; if (busy || !page.window) return; busy = YES;
    TRY(Row(page));
    TRY({
        static Class c; if (!c) c = NSClassFromString(@"SSSCropOverlayView"); NSMutableArray *all = [NSMutableArray new]; if (c) Find(page, c, 7, all);
        for (UIView *v in all) { RGShotFrame *f = objc_getAssociatedObject(v, &kDrawn); if (f) [f whole:Whole(v)]; }
    });
    busy = NO;
}
static void Watch(UIView *page) {
    static CFRunLoopObserverRef o; if (!sPages) sPages = [NSHashTable weakObjectsHashTable];
    [sPages addObject:page]; if (o) return;
    // Before each frame while the page is there: iOS changes its buttons in many places.
    o = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting | kCFRunLoopExit, true, 1000009, ^(CFRunLoopObserverRef x, CFRunLoopActivity a) { for (UIView *p in sPages.allObjects) if (p.window) Look(p); });
    CFRunLoopAddObserver(CFRunLoopGetMain(), o, kCFRunLoopCommonModes);
}

%group Page
%hook SSSScreenshotsView
- (void)didMoveToWindow { %orig; UIView *me = (UIView *)self; if (me.window) { Watch(me); Look(me); } }
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {   // iOS picks from its own views only
    RGShotRow *row = objc_getAssociatedObject(self, &kRow);
    if (row && !row.hidden && row.alpha > .5 && row.window) { UIView *v = [row hitTest:[row convertPoint:p fromView:(UIView *)self] withEvent:e]; if (v) return v; }
    return %orig;
}
%end
%end
%group Throw
%hook UIViewController
- (void)presentViewController:(UIViewController *)c animated:(BOOL)y completion:(void (^)(void))done {
    if (sThrow && [c isKindOfClass:UIAlertController.class]) {
        BOOL now = CACurrentMediaTime() - sThrown < 1.5; sThrow = NO;
        if (now) @try {
            for (UIAlertAction *a in ((UIAlertController *)c).actions) if (a.style == UIAlertActionStyleDestructive) {
                void (^does)(UIAlertAction *) = [a valueForKey:@"handler"]; if (!does) break;
                sGone++; if (done) done();
                dispatch_async(dispatch_get_main_queue(), ^{ TRY(does(a)); });
                return;
            }
        } @catch (NSException *e) { sWrong = [NSString stringWithFormat:@"delete: %@ %@", e.name, e.reason]; }
    }
    %orig;
}
%end
%end
%group Frames
%hook SSSCropOverlayView
- (void)layoutSubviews { %orig; TRY(Frame((UIView *)self)); }
- (void)setCornerGrabberAlpha:(double)a { %orig; TRY(Frame((UIView *)self)); }
- (void)setLineGrabberAlpha:(double)a { %orig; TRY(Frame((UIView *)self)); }
%end
%end

NSString *RGShotNote(void) { return [NSString stringWithFormat:@"rows %d thrown away %d wrong %@", (int)sPages.allObjects.count, sGone, sWrong ?: @"-"]; }
void RGShotRefresh(void) {
    for (UIView *p in sPages.allObjects) { NSMutableArray *all = [NSMutableArray new]; Class c = NSClassFromString(@"SSSCropOverlayView"); if (c) Find(p, c, 7, all); for (UIView *v in all) TRY(Frame(v)); Look(p); }
}
void RGStartShot(void) {
    Class page = NSClassFromString(@"SSSScreenshotsView"), c = NSClassFromString(@"SSSScreenshotsViewController"), over = NSClassFromString(@"SSSCropOverlayView");
    if (page && c && [page instancesRespondToSelector:NSSelectorFromString(@"topBar")] && class_getInstanceVariable(c, "_deleteItem") && class_getInstanceVariable(c, "_doneItem") && [c instancesRespondToSelector:NSSelectorFromString(@"_deletePushed")]) { %init(Page); %init(Throw); }
    if (over && class_getInstanceVariable(over, "_containerView") && class_getInstanceVariable(over, "_cornerViews") && [over instancesRespondToSelector:NSSelectorFromString(@"setCornerGrabberAlpha:")] && [over instancesRespondToSelector:NSSelectorFromString(@"setLineGrabberAlpha:")]) %init(Frames);
}
