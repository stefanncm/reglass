// One photo in Photos: iOS 27 has Edit at the bottom, as a symbol beside the "i". iOS 17 has the word at the top right. Photos keeps
// both rows as lists; the button goes from one to the other, and the new one presses the old one.
#import "RGShared.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <mach-o/dyld.h>
#import <stdatomic.h>

#define TRY(...) @try { __VA_ARGS__; } @catch (NSException *e) {}
@interface PUToolbarViewModel : NSObject
- (void)setToolbarItems:(NSArray *)a;
- (void)performChanges:(void (^)(void))b;
- (id)_viewController;
@end

@interface RGPhotoBar : NSObject
@property (nonatomic, weak) UIViewController *page;
@property (nonatomic, weak) PUToolbarViewModel *model;
@property (nonatomic, copy) NSArray<UIBarButtonItem *> *right, *tool, *raw, *left;   // as Photos wants them; raw: with the two of a video
@property (nonatomic, copy) NSArray<UIBarButtonItem *> *from, *made;    // the last list that was made, and from which one
@property (nonatomic, strong) UIBarButtonItem *mine, *space, *edit, *bottom;   // bottom: Edit as a word that iOS itself has put into the lower row
@property (nonatomic, strong) UIBarButtonItem *play, *sound, *sidePlay, *sideSound, *sideEdit;   // of a video: they are in the slider; side...: with the phone turned, where all buttons are at the top
@property (nonatomic) BOOL rightMoved, toolMoved, sideMoved, leftMoved, waiting, fitted;
@end
@implementation RGPhotoBar
- (void)pressed {
    UIBarButtonItem *e = _bottom ?: _edit; if (!e || !e.enabled) return;
    if (e.action) { [UIApplication.sharedApplication sendAction:e.action to:e.target from:e forEvent:nil]; return; }
    UIAction *a = e.primaryAction; SEL go = NSSelectorFromString(@"performWithSender:target:");
    if (a && [a respondsToSelector:go]) ((void (*)(id, SEL, id, id))objc_msgSend)(a, go, e, nil);
}
@end

BOOL RGPhotoSliderOn;
static char kBar, kReal; static BOOL sOurs;
static RGPhotoBar *BarOf(UIViewController *page) {
    if (![page isKindOfClass:NSClassFromString(@"PUOneUpViewController")]) return nil;
    RGPhotoBar *b = objc_getAssociatedObject(page, &kBar);
    if (!b) { b = [RGPhotoBar new]; b.page = page; objc_setAssociatedObject(page, &kBar, b, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    return b;
}
static NSInteger Kind(UIBarButtonItem *i) {   // iOS's own number of it, -1: none
    SEL is = NSSelectorFromString(@"isSystemItem"), n = NSSelectorFromString(@"systemItem");
    if (![i respondsToSelector:is] || ![i respondsToSelector:n] || !((BOOL (*)(id, SEL))objc_msgSend)(i, is)) return -1;
    return ((NSInteger (*)(id, SEL))objc_msgSend)(i, n);
}
static BOOL Space(UIBarButtonItem *i) { NSInteger k = Kind(i); return k == UIBarButtonSystemItemFlexibleSpace || k == UIBarButtonSystemItemFixedSpace; }
static UIBarButtonItem *EditIn(NSArray<UIBarButtonItem *> *a) {
    static NSString *word; if (!word) word = [[NSBundle bundleForClass:UIView.class] localizedStringForKey:@"Edit" value:@"Edit" table:nil] ?: @"Edit";
    for (UIBarButtonItem *i in a) if (Kind(i) == UIBarButtonSystemItemEdit || [i.title isEqualToString:word] || [i.title isEqualToString:@"Edit"]) return i;
    return nil;
}
static BOOL Side(RGPhotoBar *b) {   // the phone turned: Edit, "i", the bin and the dots are in one row at the top
    if (!b.edit || !RGPhotoSliderOn) return NO; int n = 0; for (UIBarButtonItem *i in b.right) if (!Space(i)) n++; return n >= 3;
}
static BOOL Moves(RGPhotoBar *b) {   // upright, and with the usual row at the bottom
    if (!b.edit || Side(b)) return NO;
    // Turned back while a video was paused, the page still said it was lying, and Edit stayed at the top as a word (0.3.49): the window knows better.
    CGSize z = (b.page.viewIfLoaded.window ?: b.page.navigationController.viewIfLoaded.window).bounds.size;
    if (z.width > 0 ? z.width > z.height : b.page.traitCollection.verticalSizeClass == UIUserInterfaceSizeClassCompact) return NO;
    int n = 0; for (UIBarButtonItem *i in b.tool) if (!Space(i)) n++;
    return n >= 3 && n <= 4;
}
static NSArray *Right(RGPhotoBar *b) {
    b.sideMoved = NO;
    if (!(b.rightMoved = Moves(b))) {
        if (!Side(b) || !RGSliderFits(b.page)) return b.right;
        if (!b.sideEdit) b.sideEdit = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"slider.horizontal.3"] style:UIBarButtonItemStylePlain target:b action:@selector(pressed)];
        NSHashTable *w = [NSHashTable weakObjectsHashTable]; [w addObject:b]; objc_setAssociatedObject(b.edit, &kReal, w, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        b.sideEdit.enabled = b.edit.enabled; b.sideEdit.accessibilityLabel = b.edit.accessibilityLabel ?: b.edit.title ?: @"Edit";
        NSMutableArray *a = b.right.mutableCopy; a[[a indexOfObjectIdenticalTo:b.edit]] = b.sideEdit; b.sideMoved = YES; return a;
    }
    NSMutableArray *a = b.right.mutableCopy; [a removeObjectIdenticalTo:b.edit]; return a;
}
static NSArray *Tool(RGPhotoBar *b) {
    b.toolMoved = Moves(b); b.bottom = EditIn(b.tool);
    if (!b.toolMoved && !b.bottom) return b.tool;
    if (!b.mine) {
        b.mine = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"slider.horizontal.3"] style:UIBarButtonItemStylePlain target:b action:@selector(pressed)];
        b.space = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
    }
    UIBarButtonItem *real = b.bottom ?: b.edit; NSHashTable *w = [NSHashTable weakObjectsHashTable]; [w addObject:b]; objc_setAssociatedObject(real, &kReal, w, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    b.mine.enabled = real.enabled; b.mine.accessibilityLabel = real.accessibilityLabel ?: real.title ?: @"Edit";
    if (b.made && [b.from isEqualToArray:b.tool]) return b.made;
    if (b.bottom) {   // opened from the camera: "All Photos" is at the top, and the word stood on the bin (0.3.42). The symbol takes its place.
        NSMutableArray *a = b.tool.mutableCopy; a[[a indexOfObjectIdenticalTo:b.bottom]] = b.mine;
        b.from = b.tool; b.made = a; return a;
    }
    NSMutableArray *a = b.tool.mutableCopy; NSInteger last = a.count - 1;
    while (last > 0 && Space(a[last])) last--;   // the bin: the new one goes before it
    [a insertObject:b.space atIndex:last]; [a insertObject:b.mine atIndex:last];
    b.from = b.tool; b.made = a; return a;
}
NSString *RGSymbolName(UIImage *i) { if (!i.isSymbolImage) return nil; @try { id n = [i.imageAsset valueForKey:@"assetName"]; return [n isKindOfClass:NSString.class] ? n : nil; } @catch (NSException *e) { return nil; } }
static BOOL Turned(UIViewController *c) { CGSize z = (c.viewIfLoaded.window ?: c.navigationController.viewIfLoaded.window).bounds.size; return z.width > z.height; }
UIBarButtonItem *RGPhotoPlayItem(UIViewController *page) { RGPhotoBar *b = BarOf(page); return Turned(page) ? b.sidePlay : b.play; }
UIBarButtonItem *RGPhotoSoundItem(UIViewController *page) { RGPhotoBar *b = BarOf(page); return Turned(page) ? b.sideSound : b.sound; }
static NSArray *Plain(RGPhotoBar *b, NSArray<UIBarButtonItem *> *a, UIBarButtonItem *__strong *play, UIBarButtonItem *__strong *sound) {   // a row without the two of a video
    *play = *sound = nil; if (!RGPhotoSliderOn || !RGSliderFits(b.page)) return a;
    for (UIBarButtonItem *i in a) { NSString *n = RGSymbolName(i.image); if ([n isEqualToString:@"play.fill"] || [n isEqualToString:@"pause.fill"]) *play = i; else if ([n hasPrefix:@"speaker."]) *sound = i; }
    if (!*play) { *sound = nil; return a; }
    NSMutableArray<UIBarButtonItem *> *left = [NSMutableArray new];
    for (UIBarButtonItem *i in a) { if (i == *play || i == *sound || (Space(i) && left.count && Space(left.lastObject))) continue; [left addObject:i]; }
    return left;
}
static void Match(RGPhotoBar *b);
void RGPhotoAgain(UIViewController *page) {
    RGPhotoBar *b = BarOf(page); Match(b); RGPhotoBarLook(page.navigationController.navigationBar); PUToolbarViewModel *t = b.model; BOOL fits = RGSliderFits(page); if (!((b.raw && t) || b.left) || b.fitted == fits) return;
    b.fitted = fits; __weak UIViewController *weak = page;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *c = weak; if (!c) return;
        if (b.model && b.raw) TRY([b.model performChanges:^{ [b.model setToolbarItems:b.raw]; }]);
        if (b.left) TRY([c.navigationItem setLeftBarButtonItems:b.left animated:NO]);
        if (b.right) TRY([c.navigationItem setRightBarButtonItems:b.right animated:NO]);
    });
}
static void Later(RGPhotoBar *b) { __weak UIViewController *page = b.page; dispatch_async(dispatch_get_main_queue(), ^{ if (page && RGPhotoSliderOn) TRY(Match(BarOf(page)); RGPhotoBarLook(page.navigationController.navigationBar); RGSliderUpdate(page)); }); }
static NSArray *Left(RGPhotoBar *b, NSArray *a) { UIBarButtonItem *p, *s; b.left = a; NSArray *to = Plain(b, a, &p, &s); b.sidePlay = p; b.sideSound = s; b.leftMoved = to != a; Later(b); return to; }
// One list decides about the other: what was set too early is set once more.
static void Match(RGPhotoBar *b) {
    if (!b || b.waiting) return;
    BOOL m = Moves(b); if ((!b.right || b.rightMoved == m) && (!b.tool || b.toolMoved == m)) return;
    b.waiting = YES; __weak RGPhotoBar *weak = b;
    dispatch_async(dispatch_get_main_queue(), ^{
        RGPhotoBar *me = weak; if (!me) return; me.waiting = NO; BOOL now = Moves(me); PUToolbarViewModel *t = me.model;
        TRY(if (me.right && me.rightMoved != now) { sOurs = YES; [me.page.navigationItem setRightBarButtonItems:Right(me) animated:NO]; })
        sOurs = NO;
        TRY(if (me.tool && me.toolMoved != now && t) { NSArray *a = Tool(me); [t performChanges:^{ sOurs = YES; [t setToolbarItems:a]; sOurs = NO; }]; })
        sOurs = NO;
    });
}

%group PhotoEdit
%hook UIBarButtonItem
- (void)setEnabled:(BOOL)y { %orig; RGPhotoBar *b = [(NSHashTable *)objc_getAssociatedObject(self, &kReal) anyObject]; if (b && (b.bottom ?: b.edit) == self) b.mine.enabled = b.sideEdit.enabled = y; }   // a photo just taken can only be edited a moment later
%end
%hook PUOneUpViewController
- (UINavigationItem *)navigationItem {
    UINavigationItem *i = %orig;
    if (i && !objc_getAssociatedObject(i, &kBar)) { RGPhotoBar *b = BarOf((UIViewController *)self); if (b) objc_setAssociatedObject(i, &kBar, b, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    return i;
}
%end
%hook UINavigationItem
- (void)setRightBarButtonItems:(NSArray *)a animated:(BOOL)y {
    RGPhotoBar *b = sOurs ? nil : objc_getAssociatedObject(self, &kBar); if (!b) { %orig; return; }
    NSArray *to = a; @try { b.right = a; b.edit = EditIn(a); to = Right(b); Match(b); } @catch (NSException *e) { to = a; }
    sOurs = YES; @try { %orig(to, y); } @finally { sOurs = NO; }
}
- (void)setRightBarButtonItems:(NSArray *)a {
    RGPhotoBar *b = sOurs ? nil : objc_getAssociatedObject(self, &kBar); if (!b) { %orig; return; }
    NSArray *to = a; @try { b.right = a; b.edit = EditIn(a); to = Right(b); Match(b); } @catch (NSException *e) { to = a; }
    sOurs = YES; @try { %orig(to); } @finally { sOurs = NO; }
}
%end
%hook UINavigationItem
- (void)setLeftBarButtonItems:(NSArray *)a animated:(BOOL)y {
    RGPhotoBar *b = sOurs ? nil : objc_getAssociatedObject(self, &kBar); if (!b) { %orig; return; }
    NSArray *to = a; @try { to = Left(b, a); } @catch (NSException *e) { to = a; }
    sOurs = YES; @try { %orig(to, y); } @finally { sOurs = NO; }
}
- (void)setLeftBarButtonItems:(NSArray *)a {
    RGPhotoBar *b = sOurs ? nil : objc_getAssociatedObject(self, &kBar); if (!b) { %orig; return; }
    NSArray *to = a; @try { to = Left(b, a); } @catch (NSException *e) { to = a; }
    sOurs = YES; @try { %orig(to); } @finally { sOurs = NO; }
}
%end
%hook PUToolbarViewModel
- (void)setToolbarItems:(NSArray *)a {
    if (sOurs) { %orig; return; }
    NSArray *to = a; @try { RGPhotoBar *b = BarOf([self _viewController]); if (b) { b.model = self; b.raw = a; b.fitted = RGPhotoSliderOn && RGSliderFits(b.page); UIBarButtonItem *p, *s; b.tool = Plain(b, a, &p, &s); b.play = p; b.sound = s; to = Tool(b); Match(b); Later(b); } } @catch (NSException *e) { to = a; }
    %orig(to);
}
%end
%end

// Photos asks whether the row is still the one it wants. It would say no each time, as Edit is missing.
%group PhotoEditAsk
%hook UINavigationItem
- (BOOL)pu_shouldUpdateRightBarButtonItems:(NSArray *)a {
    RGPhotoBar *b = objc_getAssociatedObject(self, &kBar);
    return (b.rightMoved || b.sideMoved) && a && [b.right isEqualToArray:a] ? NO : %orig;
}
%end
%end
%group PhotoLeftAsk
%hook UINavigationItem
- (BOOL)pu_shouldUpdateLeftBarButtonItems:(NSArray *)a {
    RGPhotoBar *b = objc_getAssociatedObject(self, &kBar);
    return b.leftMoved && a && [b.left isEqualToArray:a] ? NO : %orig;
}
%end
%end

void RGStartPhoto(void) {
    static BOOL done; if (done) return;
    Class m = NSClassFromString(@"PUToolbarViewModel");
    if (!NSClassFromString(@"PUOneUpViewController") || ![m instancesRespondToSelector:@selector(setToolbarItems:)] || ![m instancesRespondToSelector:@selector(performChanges:)] || ![m instancesRespondToSelector:@selector(_viewController)]) return;
    done = YES;
    %init(PhotoEdit);
    RGStartPhotoTall();
    RGStartPhotoSlider();
    if ([UINavigationItem instancesRespondToSelector:NSSelectorFromString(@"pu_shouldUpdateRightBarButtonItems:")]) %init(PhotoEditAsk);
    if ([UINavigationItem instancesRespondToSelector:NSSelectorFromString(@"pu_shouldUpdateLeftBarButtonItems:")]) %init(PhotoLeftAsk);
}

// The camera shows a photo with the same page, but may load it only when the small picture is tapped.
static void Loaded(const struct mach_header *h, intptr_t slide) {
    static _Atomic BOOL asked;
    if (atomic_exchange(&asked, YES)) return;
    dispatch_async(dispatch_get_main_queue(), ^{ asked = NO; TRY(RGStartPhoto()) });
}
void RGStartPhotoLater(void) { RGStartPhoto(); _dyld_register_func_for_add_image(Loaded); }

// ----------------------------------------------------------- the info page ---

// Under a photo ("i"). Measured on iOS 27.0.1 (SE): a caption in a box of its own; date, file and camera together in one with lines
// from side to side; the place in the next. iOS 17 has the same things without boxes. The texts stay iOS's own: they get room and
// move in, the boxes are drawn behind them.
static const CGFloat kEdgeIn = 16, kBoxRound = 26, kCaptionBox = 48, kDatePart = 71, kGapDown = 16;
static UIColor *Two(CGFloat dr, CGFloat dg, CGFloat db, CGFloat lr, CGFloat lg, CGFloat lb) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) { return t.userInterfaceStyle == UIUserInterfaceStyleDark ? [UIColor colorWithRed:dr / 255 green:dg / 255 blue:db / 255 alpha:1] : [UIColor colorWithRed:lr / 255 green:lg / 255 blue:lb / 255 alpha:1]; }];
}
static UIColor *BoxColour(void) { static UIColor *c; if (!c) c = Two(36, 36, 38, 232, 231, 237); return c; }
static UIColor *LineColour(void) { static UIColor *c; if (!c) c = Two(60, 60, 63, 208, 207, 213); return c; }
static UIColor *TagColour(void) { static UIColor *c; if (!c) c = Two(62, 62, 67, 206, 205, 211); return c; }
static UIColor *PageColour(void) { static UIColor *c; if (!c) c = Two(0, 0, 0, 255, 255, 255); return c; }
static BOOL Upright(CGFloat width) { return RG.enabled && RG.appOn && width > 200 && width < 500; }

@interface RGInfoBox : UIView   // a box with its lines and tags
@end
@implementation RGInfoBox { NSMutableArray<UIView *> *_parts; }
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) { self.userInteractionEnabled = NO; self.backgroundColor = BoxColour(); self.layer.cornerCurve = kCACornerCurveContinuous; self.clipsToBounds = YES; _parts = [NSMutableArray new]; }
    return self;
}
- (void)place:(CGRect)f lines:(NSArray<NSNumber *> *)ys tags:(NSArray<NSValue *> *)tags {
    [UIView performWithoutAnimation:^{
        if (!CGRectEqualToRect(self.frame, f)) self.frame = f;
        CGFloat r = MIN(kBoxRound, f.size.height / 2); if (self.layer.cornerRadius != r) self.layer.cornerRadius = r;
        NSUInteger n = ys.count + tags.count;
        while (self->_parts.count < n) { UIView *v = [UIView new]; [self addSubview:v]; [self->_parts addObject:v]; }
        for (NSUInteger i = 0; i < self->_parts.count; i++) {
            UIView *v = self->_parts[i]; v.hidden = i >= n; if (i >= n) continue;
            BOOL line = i < ys.count; CGRect at = line ? CGRectMake(0, ys[i].doubleValue, f.size.width, 1) : tags[i - ys.count].CGRectValue;
            if (!CGRectEqualToRect(v.frame, at)) v.frame = at;
            v.backgroundColor = line ? LineColour() : TagColour(); v.layer.cornerRadius = line ? 0 : at.size.height / 2;
        }
    }];
}
@end

static UIView *HostIn(UIView *tile, NSString *what) {
    UIView *h = tile.subviews.firstObject;
    return h && [NSStringFromClass(h.class) containsString:what] ? h : nil;
}
static void Unseen(UIView *v) {   // gone from sight, but still iOS's to move about
    if ([v.layer.mask.name isEqualToString:@"RGHide"]) return;
    CALayer *m = [CALayer layer]; m.name = @"RGHide"; v.layer.mask = m;
}
static void SetFrame(UIView *v, CGRect f) { if (fabs(v.frame.origin.x - f.origin.x) > .2 || fabs(v.frame.origin.y - f.origin.y) > .2 || fabs(v.frame.size.width - f.size.width) > .2 || fabs(v.frame.size.height - f.size.height) > .2) [UIView performWithoutAnimation:^{ v.frame = f; }]; }

static char kIsInfo, kInfoBox;
static void WatchHosts(UIView *time, UIView *exif);
static void ArrangePlace(UIView *tile) {   // the map, or "Add a location"
    UIView *in = tile.subviews.firstObject.subviews.firstObject; if (!in.clipsToBounds || in.subviews.count < 2 || in.bounds.size.height < 20) return;
    UIVisualEffectView *foot = nil; for (UIView *k in in.subviews) if ([k isKindOfClass:UIVisualEffectView.class]) foot = (UIVisualEffectView *)k;
    if (!foot) return;
    CGFloat r = MIN(kBoxRound, in.bounds.size.height / 2); if (in.layer.cornerRadius != r) { in.layer.cornerRadius = r; in.layer.cornerCurve = kCACornerCurveContinuous; }
    if (![foot.backgroundColor isEqual:BoxColour()]) foot.backgroundColor = BoxColour();
    // Under a map: the place and "Adjust" stand 9 from the sides, too close to the rounder corners.
    CGFloat w = in.bounds.size.width; UIView *name = nil;
    for (UIView *b in foot.contentView.subviews) {
        if (b.hidden || b.bounds.size.width < 10 || b.bounds.size.width > w * .8) continue; CGRect f = b.frame;
        if ([b isKindOfClass:UIButton.class] && fabs(f.origin.x - 9) < 1) { f.origin.x = kEdgeIn; SetFrame(b, f); name = b; }
        else if ([b isKindOfClass:UIButton.class] && fabs(CGRectGetMaxX(f) - (w - 9)) < 1) { f.origin.x -= kEdgeIn - 9; SetFrame(b, f); }
    }
    if (name) for (UIView *b in foot.contentView.subviews) if ([b isKindOfClass:UIImageView.class] && !b.hidden) { CGRect f = b.frame; f.origin.x = CGRectGetMaxX(name.frame) + 2; SetFrame(b, f); }
    for (UIButton *b in foot.contentView.subviews) {
        if (![b isKindOfClass:UIButton.class] || b.hidden || b.bounds.size.width < in.bounds.size.width - 2) continue;   // only the one over the whole width
        if (b.backgroundColor && CGColorGetAlpha(b.backgroundColor.CGColor) > 0) b.backgroundColor = UIColor.clearColor;
        if (b.contentHorizontalAlignment != UIControlContentHorizontalAlignmentLeading) b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        UIEdgeInsets e = UIEdgeInsetsMake(0, kEdgeIn, 0, kEdgeIn); if (!UIEdgeInsetsEqualToEdgeInsets(b.contentEdgeInsets, e)) b.contentEdgeInsets = e;
#pragma clang diagnostic pop
    }
}
static void Arrange(UIScrollView *list) {
    static BOOL busy; if (busy || !Upright(list.bounds.size.width)) return;
    busy = YES;
    @try {
        CGFloat w = list.bounds.size.width; UIView *time = nil, *exif = nil, *th = nil, *eh = nil;
        for (UIView *t in list.subviews) {
            if (t.class != UIView.class || t.hidden || t.bounds.size.height < 10 || t.subviews.count != 1) continue;
            UIView *h = HostIn(t, @"PhotosDetailsTimeWidgetView"); if (h) { time = t; th = h; continue; }
            if ((h = HostIn(t, @"PhotosDetailsEXIFWidgetView"))) { exif = t; eh = h; continue; }
            if (t.subviews.firstObject.class == UIView.class) ArrangePlace(t);
        }
        UIView *page = nil;
        for (UIView *t in list.subviews) if (t.class == UIView.class && !t.subviews.count && t.bounds.size.height > 1000 && t.backgroundColor) { page = t; if (![t.backgroundColor isEqual:PageColour()]) t.backgroundColor = PageColour(); }   // the grey page
        NSMutableArray<RGInfoBox *> *boxes = objc_getAssociatedObject(list, &kInfoBox);
        if (!boxes) { boxes = [NSMutableArray new]; for (int i = 0; i < 2; i++) { RGInfoBox *b = [RGInfoBox new]; b.hidden = YES; [boxes addObject:b]; } objc_setAssociatedObject(list, &kInfoBox, boxes, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        // Photos puts its parts in below what is there already, also later on: in 0.3.29 the boxes lay over the texts. So each time:
        // the page, the boxes, and only then the date and the camera, wherever they are.
        for (RGInfoBox *b in boxes) if (b.superview != list) [list insertSubview:b atIndex:0];
        NSArray *order = list.subviews; UIView *low = time ?: exif; if (time && exif && [order indexOfObjectIdenticalTo:exif] < [order indexOfObjectIdenticalTo:time]) low = exif;
        if (low) for (RGInfoBox *b in boxes) {
            if ([list.subviews indexOfObjectIdenticalTo:b] > [list.subviews indexOfObjectIdenticalTo:low]) [list insertSubview:b belowSubview:low];
            CGFloat z = MIN(low.layer.zPosition, exif ? exif.layer.zPosition : low.layer.zPosition); if (b.layer.zPosition != z) b.layer.zPosition = z;
        }
        if (page) {
            NSUInteger first = MIN([list.subviews indexOfObjectIdenticalTo:boxes[0]], [list.subviews indexOfObjectIdenticalTo:boxes[1]]);
            if ([list.subviews indexOfObjectIdenticalTo:page] > first) [list insertSubview:page atIndex:0];
        }
        if (th) SetFrame(th, CGRectMake(kEdgeIn, 15, w - 2 * kEdgeIn, MAX(time.bounds.size.height - 6, 10)));
        if (eh) SetFrame(eh, CGRectMake(10, 0, w - 20, MAX(exif.bounds.size.height - 4, 10)));   // its texts stand 22 from the side
        NSMutableArray *lines = [NSMutableArray new], *tags = [NSMutableArray new];
        BOOL joined = time && exif && exif.frame.origin.y > time.frame.origin.y && exif.frame.origin.y - CGRectGetMaxY(time.frame) < kGapDown + 2;
        CGFloat top = joined ? exif.frame.origin.y - time.frame.origin.y : 0; if (joined) [lines addObject:@(top)];
        if (eh) for (UIView *k in eh.subviews) {
            CGRect f = k.frame; NSString *n = NSStringFromClass(k.class); BOOL was = [k.layer.mask.name isEqualToString:@"RGHide"]; NSUInteger before = lines.count + tags.count; BOOL box = NO;
            if ([n containsString:@"ShapeHitTestingView"]) {
                if (f.size.width > w * .7 && f.size.height > 20) { Unseen(k); box = YES; }   // its box, and the darker top of it
                else if (f.size.height > 14 && f.size.height < 34 && f.size.width > 20 && k.layer.cornerRadius > 0) { Unseen(k); [tags addObject:[NSValue valueWithCGRect:CGRectMake(eh.frame.origin.x + f.origin.x - kEdgeIn - 4, top + f.origin.y - 1, f.size.width + 8, f.size.height + 2)]]; }
            } else if ([n containsString:@"GraphicsView"] && f.size.width > w * .7 && f.size.height < 2) { Unseen(k); [lines addObject:@(top + f.origin.y)]; }
            if (was && !box && lines.count + tags.count == before) k.layer.mask = nil;   // SwiftUI uses it for something else now
        }
        RGInfoBox *a = boxes[0], *b = boxes[1]; UIView *first = time ?: exif;
        a.hidden = !first; b.hidden = joined || !time || !exif;
        if (first) {
            CGFloat h = joined ? CGRectGetMaxY(exif.frame) - time.frame.origin.y : time ? time.bounds.size.height + 16 : exif.bounds.size.height;
            [a place:CGRectMake(kEdgeIn, first.frame.origin.y, w - 2 * kEdgeIn, h) lines:joined || !time ? lines : @[] tags:joined || !time ? tags : @[]]; a.alpha = first.alpha;
        }
        if (!b.hidden) { [b place:CGRectMake(kEdgeIn, exif.frame.origin.y, w - 2 * kEdgeIn, exif.bounds.size.height) lines:lines tags:tags]; b.alpha = exif.alpha; }
        WatchHosts(th, eh);
    } @catch (NSException *e) {}
    busy = NO;
}
static BOOL IsInfo(UIView *list) {
    NSNumber *is = objc_getAssociatedObject(list, &kIsInfo); if (is) return is.boolValue;
    if (!list.superview) return NO;
    BOOL y = [list.superview.nextResponder isKindOfClass:NSClassFromString(@"PUPhotosDetailsViewController")];
    objc_setAssociatedObject(list, &kIsInfo, @(y), OBJC_ASSOCIATION_RETAIN_NONATOMIC); return y;
}
static void HostLaid(UIView *h) { UIView *l = h.superview.superview; if ([l isKindOfClass:UIScrollView.class] && IsInfo(l)) Arrange((UIScrollView *)l); }

%group InfoTime
%hook RGTimeHost
- (void)layoutSubviews { %orig; TRY(HostLaid((UIView *)self)); }
%end
%end
%group InfoExif
%hook RGExifHost
- (void)layoutSubviews { %orig; TRY(HostLaid((UIView *)self)); }
%end
%end
static void WatchHosts(UIView *time, UIView *exif) {   // their classes are made when the first one is shown
    static BOOL t, e;
    if (time && !t) { t = YES; %init(InfoTime, RGTimeHost = object_getClass(time)); }
    if (exif && !e) { e = YES; %init(InfoExif, RGExifHost = object_getClass(exif)); }
}

@interface PXPhotosDetailsCaptionHashtagsWidget : NSObject
- (UIView *)textViewContainer;
- (UIView *)separatorView;
@end
%group Info
%hook _PXUIScrollView
- (void)layoutSubviews { %orig; TRY(if (IsInfo((UIView *)self)) Arrange((UIScrollView *)self)); }
%end
%hook PXPhotosDetailsCaptionHashtagsWidget
- (double)preferredContentHeightForWidth:(double)w { if (!Upright(w)) return %orig; double h = %orig(w - 30); return h > 1 ? h + kGapDown + kCaptionBox - 55 : h; }
- (CGRect)_textEntryViewFrameForSize:(CGSize)z {
    CGRect f = %orig; if (!Upright(z.width) || z.height < kGapDown + 20) return f;
    f = CGRectMake(31, kGapDown + 4.5, z.width - 62, z.height - kGapDown - 9);
    TRY({
        static char box; UIView *v = self.textViewContainer; RGInfoBox *b = objc_getAssociatedObject(v, &box);
        if (v && !b) { b = [RGInfoBox new]; objc_setAssociatedObject(v, &box, b, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        if (v) { if (b.superview != v) [v insertSubview:b atIndex:0]; [b place:CGRectMake(kEdgeIn, kGapDown, z.width - 2 * kEdgeIn, z.height - kGapDown) lines:@[] tags:@[]]; }
        UIView *line = self.separatorView; if (line) line.alpha = 0;
    });
    return f;
}
- (void)setSeparatorView:(UIView *)v { %orig; if (Upright(v.superview.bounds.size.width) || !v.superview) v.alpha = 0; }
%end
%hook PXUIMapWidget
- (double)preferredContentHeightForWidth:(double)w { double h = %orig; return Upright(w) && h > 20 && h < 52 ? 52 : h; }
%end
%end
%group InfoSwift
%hook RGDetailsWidget
- (double)preferredContentHeightForWidth:(double)w {
    NSString *n = NSStringFromClass(object_getClass(self)); BOOL time = [n containsString:@"PhotosDetailsTimeWidget"], exif = [n containsString:@"PhotosDetailsEXIFWidget"];
    if (!Upright(w) || !(time || exif)) return %orig;
    double h = %orig(time ? w - 2 * kEdgeIn : w - 20); return h > 10 ? h + (time ? kDatePart - kGapDown - 49 : 4) : h;
}
%end
%end

void RGStartPhotoInfo(void) {
    Class s = NSClassFromString(@"_PXUIScrollView"), c = NSClassFromString(@"PXPhotosDetailsCaptionHashtagsWidget"), m = NSClassFromString(@"PXUIMapWidget"), d = NSClassFromString(@"PhotosUICore.PhotosDetailsWidget"); SEL high = @selector(preferredContentHeightForWidth:);
    if (!s || !NSClassFromString(@"PUPhotosDetailsViewController") || ![d instancesRespondToSelector:high] || ![c instancesRespondToSelector:high] || ![m instancesRespondToSelector:high]
        || ![c instancesRespondToSelector:@selector(_textEntryViewFrameForSize:)] || ![c instancesRespondToSelector:@selector(textViewContainer)] || ![c instancesRespondToSelector:@selector(separatorView)] || ![c instancesRespondToSelector:@selector(setSeparatorView:)]) return;   // another iOS builds it in another way
    %init(Info); %init(InfoSwift, RGDetailsWidget = d);
}
