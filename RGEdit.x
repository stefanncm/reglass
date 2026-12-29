// Editing Control Center in place, as on iOS 27: + or a long press on an empty spot begins it. Controls are moved with the finger,
// taken away with the minus and brought back with "Add a Control". iOS 17 knows nothing of it: it packs the controls in the order they
// have in Settings. Here each one gets a place of its own on the same grid; nothing else of Control Center is changed. Until the first
// edit everything is where iOS puts it.
#import "RGShared.h"
#import "RGPlaces.h"
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>

#define TRY(...) @try { __VA_ARGS__; } @catch (NSException *e) { sFailed = [NSString stringWithFormat:@"%@ %@", e.name, e.reason]; }
#define kPlaces @"ccPlaces"   // identifier -> [column, row]
#define kHidden @"ccHidden"   // the ones that iOS has no switch for (sound, brightness ...)
static NSString *sFailed;

typedef struct { unsigned long long x, y; } RGPoint2;
typedef struct { unsigned long long width, height; } RGSize2;
typedef struct { RGPoint2 origin; RGSize2 size; } RGRect2;

static id Ask(id o, NSString *getter) { SEL s = NSSelectorFromString(getter); return [o respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(o, s) : nil; }
static id Of(id o, NSString *ivar) { Ivar v = o ? class_getInstanceVariable(object_getClass(o), ivar.UTF8String) : NULL; return v ? object_getIvar(o, v) : nil; }

// ----------------------------------------------------------- what is kept ---

static NSMutableDictionary<NSString *, NSArray *> *sPlaces; static NSMutableOrderedSet<NSString *> *sHidden;
static id Stored(NSString *k) { return CFBridgingRelease(CFPreferencesCopyValue((__bridge CFStringRef)k, (__bridge CFStringRef)kRGDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)); }
static void Load(void) {
    CFPreferencesSynchronize((__bridge CFStringRef)kRGDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    sPlaces = [NSMutableDictionary new]; sHidden = [NSMutableOrderedSet new];
    NSDictionary *p = Stored(kPlaces); NSArray *h = Stored(kHidden);
    if ([p isKindOfClass:NSDictionary.class]) for (NSString *k in p) { NSArray *a = p[k]; if ([k isKindOfClass:NSString.class] && [a isKindOfClass:NSArray.class] && a.count == 2) sPlaces[k] = a; }
    if ([h isKindOfClass:NSArray.class]) for (NSString *k in h) if ([k isKindOfClass:NSString.class]) [sHidden addObject:k];
}
static void Store(void) {
    CFPreferencesSetValue((__bridge CFStringRef)kPlaces, (__bridge CFPropertyListRef)(sPlaces.count ? sPlaces.copy : nil), (__bridge CFStringRef)kRGDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesSetValue((__bridge CFStringRef)kHidden, (__bridge CFPropertyListRef)(sHidden.count ? sHidden.array : nil), (__bridge CFStringRef)kRGDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesSynchronize((__bridge CFStringRef)kRGDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
}
BOOL RGTileHidden(NSString *n) { return n && [sHidden containsObject:n]; }

// --------------------------------------------------------------- the grid ---

static const int kColumns = 4;
static char kOrder, kMap;
static BOOL sRaw;   // iOS's own answer is wanted
static NSString *sDragged; static RGRect2 sDraggedAt;   // stays where it was taken from until it is let go

static BOOL Upright(id provider) { id c = RGModules(); return c && provider && Of(c, @"_portraitPositionProvider") == provider; }
static RGRect2 Raw(id provider, NSString *n) {
    BOOL was = sRaw; sRaw = YES;
    RGRect2 r = ((RGRect2 (*)(id, SEL, id))objc_msgSend)(provider, @selector(layoutRectForIdentifier:), n);
    sRaw = was; return r;
}
// All of them with their places. nil: never edited, iOS decides.
static NSDictionary<NSString *, NSValue *> *Map(id provider) {
    if (!sPlaces.count || !Upright(provider)) return nil;
    NSDictionary *m = objc_getAssociatedObject(provider, &kMap); if (m) return m;
    NSArray *ids = objc_getAssociatedObject(provider, &kOrder); int n = (int)ids.count; if (!n || n > 200) return nil;
    RGCell c[200];
    for (int i = 0; i < n; i++) {
        RGRect2 r = Raw(provider, ids[i]); NSArray *p = sPlaces[ids[i]];
        if (r.size.width < 1 || r.size.width > kColumns || r.size.height < 1 || r.size.height > 20) return nil;   // not the grid we know
        c[i] = (RGCell){ p ? [p[0] intValue] : -1, p ? [p[1] intValue] : -1, (int)r.size.width, (int)r.size.height };
    }
    RGPlaceRest(c, n, kColumns);
    NSMutableDictionary *all = [NSMutableDictionary new];
    for (int i = 0; i < n; i++) { RGRect2 r = { { (unsigned long long)MAX(c[i].x, 0), (unsigned long long)MAX(c[i].y, 0) }, { (unsigned long long)c[i].w, (unsigned long long)c[i].h } }; all[ids[i]] = [NSValue valueWithBytes:&r objCType:@encode(RGRect2)]; }
    objc_setAssociatedObject(provider, &kMap, all, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return all;
}
static id Provider(void) { return Of(RGModules(), @"_portraitPositionProvider"); }
static void Forget(void) { id p = Provider(); if (p) objc_setAssociatedObject(p, &kMap, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
static UIScrollView *Grid(void) { UIView *v = Ask(RGModules(), @"moduleCollectionView"); return [v isKindOfClass:UIScrollView.class] ? (UIScrollView *)v : nil; }
static CGRect FrameOf(RGRect2 r) { return ((CGRect (*)(id, SEL, RGRect2))objc_msgSend)(Grid(), @selector(frameForLayoutRect:), r); }
static NSArray<UIView *> *Tiles(void) {
    NSMutableArray *a = [NSMutableArray new];
    for (UIView *v in Ask(Grid(), @"subviewsToLayout") ?: Grid().subviews) if ([Ask(v, @"moduleIdentifier") isKindOfClass:NSString.class] && !v.hidden) [a addObject:v];
    return a;
}
static NSString *Name(UIView *tile) { return Ask(tile, @"moduleIdentifier"); }

CGFloat RGTileSeen(BOOL right, CGFloat otherwise) {
    UIView *best = nil; CGPoint at = CGPointZero;
    for (UIView *t in Tiles()) {
        CGPoint c = CGPointMake(right ? -CGRectGetMaxX(t.frame) : t.frame.origin.x, t.frame.origin.y);
        if (!best || c.y < at.y - 1 || (c.y < at.y + 1 && c.x < at.x)) { best = t; at = c; }
    }
    UIView *in = best.subviews.firstObject; if (!in) return otherwise;   // iOS fades and shrinks this one, the tile itself only slides
    CALayer *a = best.layer.presentationLayer ?: best.layer, *b = in.layer.presentationLayer ?: in.layer;
    return MIN(MAX(a.opacity * b.opacity, 0), 1);
}

// ------------------------------------------------- which ones there could be ---

static NSString *Plain(NSString *n) {   // the ones without a name of their own
    NSDictionary *d = @{ @"connectivity" : @"Connectivity", @"mediaremote" : @"Now Playing", @"nowplaying" : @"Now Playing", @"orientation" : @"Orientation Lock", @"audio" : @"Volume", @"volume" : @"Volume", @"display" : @"Brightness", @"brightness" : @"Brightness", @"mirroring" : @"Screen Mirroring", @"airplay" : @"Screen Mirroring", @"donotdisturb" : @"Focus", @"focus" : @"Focus", @"home" : @"Home" };
    NSString *l = n.lowercaseString; for (NSString *k in d) if ([l containsString:k]) return d[k];
    NSString *last = [n componentsSeparatedByString:@"."].lastObject; if (!last.length) return n;
    return [[last substringToIndex:1].uppercaseString stringByAppendingString:[last substringFromIndex:1]];
}
static NSString *Symbol(NSString *n) {
    NSArray *d = @[ @[ @"flashlight", @"flashlight.off.fill" ], @[ @"connectivity", @"antenna.radiowaves.left.and.right" ], @[ @"mediaremote", @"play.fill" ], @[ @"nowplaying", @"play.fill" ], @[ @"orientation", @"lock.rotation" ], @[ @"audio", @"speaker.wave.2.fill" ], @[ @"volume", @"speaker.wave.2.fill" ], @[ @"display", @"sun.max.fill" ], @[ @"brightness", @"sun.max.fill" ], @[ @"mirroring", @"rectangle.on.rectangle" ], @[ @"airplay", @"rectangle.on.rectangle" ], @[ @"donotdisturb", @"moon.fill" ], @[ @"focus", @"moon.fill" ], @[ @"home", @"house.fill" ] ];
    NSString *l = n.lowercaseString; for (NSArray *k in d) if ([l containsString:k[0]]) return k[1];
    return @"square.grid.2x2.fill";
}
@interface RGControl : NSObject
@property (nonatomic, copy) NSString *ident, *name;
@property (nonatomic, strong) UIImage *icon;   // with its own colours, or
@property (nonatomic, copy) NSString *symbol;
@end
@implementation RGControl
@end
static id Settings(void) { return Ask(NSClassFromString(@"CCSModuleSettingsProvider"), @"sharedProvider"); }
static NSArray<RGControl *> *Others(void) {
    NSMutableOrderedSet *all = [NSMutableOrderedSet new];
    [all addObjectsFromArray:sHidden.array];
    NSArray *off = Ask(Settings(), @"userDisabledModuleIdentifiers"), *on = Ask(Settings(), @"orderedUserEnabledModuleIdentifiers");
    if ([off isKindOfClass:NSArray.class]) [all addObjectsFromArray:off];
    id store = Of(Ask(NSClassFromString(@"CCUIModuleInstanceManager"), @"sharedInstance"), @"_repository"); SEL meta = NSSelectorFromString(@"moduleMetadataForModuleIdentifier:");
    NSSet *can = Ask(store, @"loadableModuleIdentifiers");
    NSMutableArray *out = [NSMutableArray new];
    for (NSString *n in all) {
        if (![n isKindOfClass:NSString.class] || (![sHidden containsObject:n] && [on containsObject:n]) || ([can isKindOfClass:NSSet.class] && ![can containsObject:n])) continue;
        RGControl *c = [RGControl new]; c.ident = n;
        id m = [store respondsToSelector:meta] ? ((id (*)(id, SEL, id))objc_msgSend)(store, meta, n) : nil; NSURL *u = Ask(m, @"moduleBundleURL");
        NSBundle *b = [u isKindOfClass:NSURL.class] ? [NSBundle bundleWithURL:u] : nil;
        NSString *t = [b objectForInfoDictionaryKey:@"CFBundleDisplayName"];
        c.name = [t isKindOfClass:NSString.class] && t.length ? t : Plain(n);
        c.icon = b ? [UIImage imageNamed:@"SettingsIcon" inBundle:b compatibleWithTraitCollection:nil] : nil; for (NSString *k in @[ @"Icon", @"icon", @"AppIcon", @"ModuleIcon" ]) if (b && !c.icon) c.icon = [UIImage imageNamed:k inBundle:b compatibleWithTraitCollection:nil];
        c.symbol = Symbol(n);
        [out addObject:c];
    }
    [out sortUsingComparator:^NSComparisonResult(RGControl *a, RGControl *b) { return [a.name localizedCaseInsensitiveCompare:b.name]; }];
    return out;
}

// --------------------------------------------------------------- the page ---

@interface RGAddWindow : UIWindow
@end
@implementation RGAddWindow
- (BOOL)_shouldCreateContextAsSecure { return YES; }
@end
@interface RGAddPage : UIViewController <UITextFieldDelegate>
@property (nonatomic, copy) void (^chosen)(RGControl *c);
@end
static RGAddWindow *sAdd; static __weak UIWindow *sKeyBefore;
static void CloseAdd(void) {
    RGAddWindow *w = sAdd; if (!w) return; sAdd = nil; w.userInteractionEnabled = NO; [w endEditing:YES];
    [sKeyBefore makeKeyWindow];
    UIView *v = w.rootViewController.view;
    [UIView animateWithDuration:.32 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{ v.transform = CGAffineTransformMakeTranslation(0, v.bounds.size.height); } completion:^(BOOL f) { w.hidden = YES; w.rootViewController = nil; }];
}
@implementation RGAddPage { NSArray<RGControl *> *_all; UIScrollView *_list; UITextField *_find; UILabel *_none; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskPortrait; }
- (BOOL)_canShowWhileLocked { return YES; }
- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }
- (void)viewDidLoad {
    [super viewDidLoad]; _all = Others();
    UIView *v = self.view; CGRect b = v.bounds; CGFloat top = 54; v.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    UIVisualEffectView *back = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterialDark]];
    back.frame = CGRectMake(0, top, b.size.width, b.size.height - top + 60); back.layer.cornerRadius = 38; back.layer.cornerCurve = kCACornerCurveContinuous; back.clipsToBounds = YES; [v addSubview:back];
    UIView *grab = [[UIView alloc] initWithFrame:CGRectMake(b.size.width / 2 - 18, top + 7, 36, 5)]; grab.backgroundColor = [UIColor colorWithWhite:1 alpha:.35]; grab.layer.cornerRadius = 2.5; [v addSubview:grab];
    _list = [[UIScrollView alloc] initWithFrame:CGRectMake(0, top + 78, b.size.width, b.size.height - top - 78)]; _list.alwaysBounceVertical = YES; _list.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag; _list.contentInset = UIEdgeInsetsMake(0, 0, 40, 0); _list.showsVerticalScrollIndicator = NO; [v addSubview:_list];
    UIView *field = [[UIView alloc] initWithFrame:CGRectMake(16, top + 22, b.size.width - 32 - 52, 44)]; field.backgroundColor = [UIColor colorWithWhite:1 alpha:.12]; field.layer.cornerRadius = 22; [v addSubview:field];
    UIImageView *glass = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"magnifyingglass"]]; glass.tintColor = [UIColor colorWithWhite:1 alpha:.6]; glass.contentMode = UIViewContentModeCenter; glass.frame = CGRectMake(10, 0, 26, 44); [field addSubview:glass];
    _find = [[UITextField alloc] initWithFrame:CGRectMake(42, 0, field.bounds.size.width - 52, 44)]; _find.textColor = UIColor.whiteColor; _find.tintColor = UIColor.whiteColor; _find.font = [UIFont systemFontOfSize:17]; _find.returnKeyType = UIReturnKeyDone; _find.autocorrectionType = UITextAutocorrectionTypeNo; _find.keyboardAppearance = UIKeyboardAppearanceDark; _find.clearButtonMode = UITextFieldViewModeWhileEditing; _find.delegate = self;
    _find.attributedPlaceholder = [[NSAttributedString alloc] initWithString:@"Search Controls" attributes:@{ NSForegroundColorAttributeName : [UIColor colorWithWhite:1 alpha:.5] }];
    [_find addTarget:self action:@selector(show) forControlEvents:UIControlEventEditingChanged]; [field addSubview:_find];
    UIButton *x = [UIButton buttonWithType:UIButtonTypeSystem]; x.frame = CGRectMake(b.size.width - 16 - 44, top + 22, 44, 44); x.layer.cornerRadius = 22; x.backgroundColor = [UIColor colorWithWhite:1 alpha:.12]; x.tintColor = UIColor.whiteColor; x.accessibilityLabel = @"Close";
    [x setImage:[UIImage systemImageNamed:@"xmark" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal]; [x addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside]; [v addSubview:x];
    _none = [[UILabel alloc] initWithFrame:CGRectMake(30, top + 150, b.size.width - 60, 60)]; _none.numberOfLines = 2; _none.textAlignment = NSTextAlignmentCenter; _none.textColor = [UIColor colorWithWhite:1 alpha:.6]; _none.font = [UIFont systemFontOfSize:16]; [v addSubview:_none];
    UISwipeGestureRecognizer *s = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(close)]; s.direction = UISwipeGestureRecognizerDirectionDown; [v addGestureRecognizer:s];
    [self show];
}
- (BOOL)textFieldShouldReturn:(UITextField *)f { [f resignFirstResponder]; return YES; }
- (void)close { CloseAdd(); }
- (void)show {
    for (UIView *v in _list.subviews.copy) if ([v isKindOfClass:UIControl.class]) [v removeFromSuperview];
    NSString *q = [_find.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]; int i = 0;
    CGFloat w = _list.bounds.size.width, step = (w - 24) / 4, tall = 112;
    for (NSUInteger k = 0; k < _all.count; k++) {
        RGControl *c = _all[k]; if (q.length && [c.name rangeOfString:q options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch].location == NSNotFound) continue;
        UIControl *b = [[UIControl alloc] initWithFrame:CGRectMake(12 + step * (i % 4), 8 + tall * (i / 4), step, tall)]; b.tag = k; i++;
        UIView *disc = [[UIView alloc] initWithFrame:CGRectMake(step / 2 - 32, 4, 64, 64)]; disc.backgroundColor = [UIColor colorWithWhite:1 alpha:.2]; disc.layer.cornerRadius = 32; disc.userInteractionEnabled = NO; [b addSubview:disc];
        UIImageView *im = [[UIImageView alloc] initWithFrame:CGRectMake(15, 15, 34, 34)]; im.contentMode = UIViewContentModeScaleAspectFit; im.tintColor = UIColor.whiteColor;
        im.image = c.icon ?: [UIImage systemImageNamed:c.symbol withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:24 weight:UIImageSymbolWeightMedium]]; if (!c.icon) im.contentMode = UIViewContentModeCenter; else { im.layer.cornerRadius = 8; im.layer.cornerCurve = kCACornerCurveContinuous; im.clipsToBounds = YES; } [disc addSubview:im];
        UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(2, 72, step - 4, 32)]; l.numberOfLines = 2; l.textAlignment = NSTextAlignmentCenter; l.font = [UIFont systemFontOfSize:12]; l.textColor = [UIColor colorWithWhite:1 alpha:.75]; l.text = c.name; CGSize z = [l sizeThatFits:CGSizeMake(step - 4, 32)]; l.frame = CGRectMake(2, 72, step - 4, MIN(z.height, 32)); [b addSubview:l];
        b.isAccessibilityElement = YES; b.accessibilityLabel = c.name; b.accessibilityTraits = UIAccessibilityTraitButton;
        [b addTarget:self action:@selector(take:) forControlEvents:UIControlEventTouchUpInside]; [_list addSubview:b];
    }
    _list.contentSize = CGSizeMake(w, 16 + tall * ((i + 3) / 4));
    _none.hidden = i > 0; _none.text = _all.count ? @"No control with that name" : @"All controls are in Control Center already";
}
- (void)take:(UIControl *)b { if ((NSUInteger)b.tag < _all.count && _chosen) { _chosen(_all[b.tag]); _chosen = nil; } CloseAdd(); }
@end

// ------------------------------------------------------------ the editing ---

@interface RGEditView : UIView
- (void)place;
@end
static RGEditView *sEdit; static __weak UIViewController *sOver; static UIView *sSlots; static CFTimeInterval sEnded; static BOOL sClips;
static const CGFloat kLift = 46;   // the grid goes up where the status bar was
static void EndEdit(BOOL calm);
// iOS puts the grid back at its place whenever it lays Control Center out. (With a transform, as in 0.3.21, only the outlines went up.)
static BOOL sLifted; static CGFloat sTop;
static CGRect Lifted(UIView *g, CGRect f) { if (sLifted && g == Grid()) f.origin.y = sTop - kLift; return f; }
static void Lift(BOOL up) { UIScrollView *g = Grid(); CGRect f = g.frame; sLifted = up; f.origin.y = up ? sTop - kLift : sTop; g.frame = f; }

static void Settle(BOOL calm) {   // everything to its place, with what is drawn around it
    UIScrollView *g = Grid(); [g setNeedsLayout];
    void (^go)(void) = ^{ [g layoutIfNeeded]; [sEdit place]; };
    if (calm) [UIView animateWithDuration:.38 delay:0 usingSpringWithDamping:.84 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:go completion:nil];
    else [UIView performWithoutAnimation:go];
}
// Where all are now becomes theirs for good.
static void Keep(void) {
    id p = Provider(); NSArray *ids = objc_getAssociatedObject(p, &kOrder); NSDictionary *m = Map(p); NSMutableDictionary *n = [NSMutableDictionary new];
    for (NSString *i in ids) { if (RGForCalls(i)) continue; RGRect2 r; if (m[i]) [m[i] getValue:&r size:sizeof r]; else r = Raw(p, i); n[i] = @[ @(r.origin.x), @(r.origin.y) ]; }
    if (n.count) sPlaces = n;
}

@interface RGFrame : UIView   // around one control: a faint rim, and the minus
@property (nonatomic, copy) NSString *ident;
@property (nonatomic, strong) UIButton *minus;
@end
@implementation RGFrame
- (instancetype)initWithFrame:(CGRect)f {
    if (!(self = [super initWithFrame:f])) return nil;
    self.layer.borderColor = [UIColor colorWithWhite:1 alpha:.32].CGColor; self.layer.borderWidth = 3; self.layer.cornerCurve = kCACornerCurveContinuous;
    _minus = [UIButton buttonWithType:UIButtonTypeCustom]; _minus.backgroundColor = [UIColor colorWithWhite:.72 alpha:1]; _minus.layer.cornerRadius = 13; _minus.tintColor = UIColor.whiteColor; _minus.accessibilityLabel = @"Remove";
    _minus.layer.shadowOpacity = .25; _minus.layer.shadowRadius = 2; _minus.layer.shadowOffset = CGSizeZero;
    [_minus setImage:[UIImage systemImageNamed:@"minus" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:14 weight:UIImageSymbolWeightBold]] forState:UIControlStateNormal];
    _minus.bounds = CGRectMake(0, 0, 26, 26); [self addSubview:_minus];
    return self;
}
- (void)layoutSubviews { [super layoutSubviews]; CGSize z = self.bounds.size; CGFloat m = MIN(z.width, z.height); self.layer.cornerRadius = m > 100 ? m * .187 + 2 : m / 2; _minus.center = CGPointMake(m > 100 ? 9 : 10, m > 100 ? 9 : 10); }
@end

@implementation RGEditView {
    NSMutableDictionary<NSString *, RGFrame *> *_frames; UIButton *_add; UIImpactFeedbackGenerator *_soft, *_firm; UISelectionFeedbackGenerator *_tick;
    UIView *_tile; NSString *_name; CGPoint _from; NSArray *_ids; RGCell _base[200], _now[200]; int _n, _k, _x, _y, _turn;
}
- (instancetype)initWithFrame:(CGRect)f {
    if (!(self = [super initWithFrame:f])) return nil;
    _frames = [NSMutableDictionary new];
    _soft = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight]; _firm = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium]; _tick = [UISelectionFeedbackGenerator new];
    _add = [UIButton buttonWithType:UIButtonTypeSystem]; _add.tintColor = UIColor.whiteColor; _add.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    [_add setImage:[UIImage systemImageNamed:@"plus.circle.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal]; [_add setTitle:@"  Add a Control" forState:UIControlStateNormal];
    _add.frame = CGRectMake(f.size.width / 2 - 100, f.size.height - 66, 200, 44); [_add addTarget:self action:@selector(more) forControlEvents:UIControlEventTouchUpInside]; [self addSubview:_add];
    [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped:)]];
    UIPanGestureRecognizer *p = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(drag:)]; p.maximumNumberOfTouches = 1; [self addGestureRecognizer:p];
    return self;
}
- (void)place {
    NSMutableSet *gone = [NSMutableSet setWithArray:_frames.allKeys];
    for (UIView *t in Tiles()) {
        NSString *n = Name(t); if (RGForCalls(n)) continue; [gone removeObject:n];
        CGRect r = CGRectInset([self convertRect:t.frame fromView:t.superview], -3, -3);
        RGFrame *f = _frames[n]; if (f && _tile == t) continue;   // goes with the finger
        if (!f) {
            f = [[RGFrame alloc] initWithFrame:r]; f.ident = n; _frames[n] = f; [f.minus addTarget:self action:@selector(remove:) forControlEvents:UIControlEventTouchUpInside];
            [UIView performWithoutAnimation:^{ [self insertSubview:f belowSubview:self->_add]; f.frame = r; [f layoutIfNeeded]; f.alpha = 0; }];
            [UIView animateWithDuration:.25 animations:^{ f.alpha = 1; }]; continue;
        }
        f.frame = r; [f layoutIfNeeded];
    }
    for (NSString *n in gone) { UIView *f = _frames[n]; [_frames removeObjectForKey:n]; [UIView animateWithDuration:.2 animations:^{ f.alpha = 0; } completion:^(BOOL y) { [f removeFromSuperview]; }]; }
}
- (UIView *)tileAt:(CGPoint)p { for (UIView *t in Tiles()) if (CGRectContainsPoint([self convertRect:t.frame fromView:t.superview], p)) return t; return nil; }
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
    for (RGFrame *f in _frames.allValues) if (hypot(p.x - (f.frame.origin.x + f.minus.center.x), p.y - (f.frame.origin.y + f.minus.center.y)) < 19) return f.minus;
    UIView *v = [super hitTest:p withEvent:e]; return v == _add ? v : v ? self : nil;
}
- (void)tapped:(UITapGestureRecognizer *)g { if (![self tileAt:[g locationInView:self]]) EndEdit(YES); }

- (int)rows {   // as many as fit above "Add a Control"
    RGRect2 a = { { 0, 0 }, { 1, 1 } }, b = { { 0, 1 }, { 1, 1 } }; CGFloat y = [self convertPoint:FrameOf(a).origin fromView:Grid()].y, step = FrameOf(b).origin.y - FrameOf(a).origin.y;
    return step > 10 ? MAX((int)((_add.frame.origin.y + 6 - y + 14) / step), 1) : 1;
}
- (void)drag:(UIPanGestureRecognizer *)g {
    CGPoint at = [g locationInView:self], by = [g translationInView:self];
    if (g.state == UIGestureRecognizerStateBegan) {
        CGPoint start = CGPointMake(at.x - by.x, at.y - by.y); UIView *t = [self tileAt:start]; NSString *n = t ? Name(t) : nil;
        if (!t || RGForCalls(n)) { g.enabled = NO; g.enabled = YES; return; }
        Keep(); Forget();
        id p = Provider(); NSDictionary *m = Map(p); _ids = objc_getAssociatedObject(p, &kOrder); _n = (int)_ids.count; _k = -1; if (!m || _n > 200) { g.enabled = NO; g.enabled = YES; return; }
        for (int i = 0; i < _n; i++) { RGRect2 r; [m[_ids[i]] getValue:&r size:sizeof r]; _base[i] = (RGCell){ (int)r.origin.x, (int)r.origin.y, (int)r.size.width, (int)r.size.height }; if ([_ids[i] isEqualToString:n]) { _k = i; sDraggedAt = r; } }
        if (_k < 0) { g.enabled = NO; g.enabled = YES; return; }
        memcpy(_now, _base, sizeof _now); _x = _base[_k].x; _y = _base[_k].y;
        _tile = t; _name = n; sDragged = n; [t.superview bringSubviewToFront:t]; [self bringSubviewToFront:_frames[n]]; _from = _frames[n].center;
        [_firm impactOccurred]; [_tick prepare]; RGFrame *f = _frames[n];
        [UIView animateWithDuration:.2 animations:^{ f.minus.alpha = 0; f.alpha = .0; }];
    }
    if (!_tile) return;
    if (g.state == UIGestureRecognizerStateBegan || g.state == UIGestureRecognizerStateChanged) {
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        CATransform3D m = CATransform3DMakeTranslation(by.x, by.y, 0); _tile.layer.sublayerTransform = CATransform3DScale(m, 1.06, 1.06, 1);
        [CATransaction commit];
        // The cell under its upper left corner, and only once the finger has stayed a moment: else everything runs about.
        RGRect2 a = { { 0, 0 }, { 1, 1 } }, b = { { 1, 1 }, { 1, 1 } }; CGRect o = FrameOf(a), s = FrameOf(b); CGFloat dx = s.origin.x - o.origin.x, dy = s.origin.y - o.origin.y; if (dx < 10 || dy < 10) return;
        int x = _base[_k].x + (int)lround(by.x / dx), y = _base[_k].y + (int)lround(by.y / dy), rows = MAX([self rows], RGPlaceRows(_base, _n));
        x = MIN(MAX(x, 0), kColumns - _base[_k].w); y = MIN(MAX(y, 0), rows - _base[_k].h);
        if (x == _x && y == _y) return;
        _x = x; _y = y; int mine = ++_turn; __weak RGEditView *me = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ RGEditView *v = me; if (v && v->_turn == mine && v->_tile) [v makeRoom:rows]; });
        return;
    }
    // let go
    int rows = MAX([self rows], RGPlaceRows(_base, _n)); _turn++; [self makeRoom:rows];
    UIView *t = _tile; NSString *n = _name; RGFrame *f = _frames[n]; _tile = nil; _name = nil; sDragged = nil;
    [self write]; [_soft impactOccurred];
    // Its cell is its new one from now on; what is shown of it comes there from under the finger.
    CATransform3D m = t.layer.sublayerTransform; Settle(YES);
    CASpringAnimation *a = [CASpringAnimation animationWithKeyPath:@"sublayerTransform"]; a.mass = 1; a.stiffness = 270; a.damping = 27.6; a.duration = a.settlingDuration;   // as Settle()
    a.fromValue = [NSValue valueWithCATransform3D:m]; a.toValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
    [CATransaction begin]; [CATransaction setDisableActions:YES]; t.layer.sublayerTransform = CATransform3DIdentity; [t.layer addAnimation:a forKey:@"RGDrop"]; [CATransaction commit];
    [UIView animateWithDuration:.25 delay:.2 options:0 animations:^{ f.alpha = 1; f.minus.alpha = 1; } completion:nil];
}
- (void)makeRoom:(int)rows {
    RGCell c[200]; memcpy(c, _base, sizeof c);
    if (!RGPlaceMove(c, _n, _k, _x, _y, kColumns, rows)) return;   // no room: all stay as they are
    if (!memcmp(c, _now, _n * sizeof *c)) return;
    memcpy(_now, c, sizeof _now); [self write]; [_tick selectionChanged]; [_tick prepare];
    Settle(YES);
}
- (void)write { for (int i = 0; i < _n; i++) if (!RGForCalls(_ids[i])) sPlaces[_ids[i]] = @[ @(_now[i].x), @(_now[i].y) ]; Forget(); }

- (void)remove:(UIButton *)b {
    RGFrame *f = (RGFrame *)b.superview; NSString *n = f.ident; if (!n || _tile) return;
    [_soft impactOccurred]; Keep(); [sPlaces removeObjectForKey:n]; Forget();
    UIView *t = nil; for (UIView *v in Tiles()) if ([Name(v) isEqualToString:n]) t = v;
    self.userInteractionEnabled = NO;
    [UIView animateWithDuration:.2 animations:^{ t.alpha = 0; f.alpha = 0; } completion:^(BOOL y) {
        TRY({
            id s = Settings(); NSArray *on = Ask(s, @"orderedUserEnabledModuleIdentifiers"); SEL set = NSSelectorFromString(@"setAndSaveOrderedUserEnabledModuleIdentifiers:");
            if ([on containsObject:n] && [s respondsToSelector:set]) { NSMutableArray *l = on.mutableCopy; [l removeObject:n]; ((void (*)(id, SEL, id))objc_msgSend)(s, set, l); }   // Settings knows it too
            else { [sHidden addObject:n]; RGRebuildModules(); }
            Store();
        });
        t.alpha = 1; self.userInteractionEnabled = YES; [self later];
    }];
}
- (void)more {
    if (sAdd || !self.window.windowScene) return;
    RGAddWindow *w = [[RGAddWindow alloc] initWithWindowScene:self.window.windowScene]; w.frame = UIScreen.mainScreen.bounds; w.windowLevel = MAX(self.window.windowLevel + 5, 1095); w.backgroundColor = UIColor.clearColor;
    RGAddPage *p = [RGAddPage new]; __weak RGEditView *me = self; p.chosen = ^(RGControl *c) { [me take:c]; };
    for (UIWindow *k in self.window.windowScene.windows) if (k.isKeyWindow) sKeyBefore = k;
    sAdd = w; w.rootViewController = p; [w makeKeyAndVisible];
    UIView *v = p.view; v.transform = CGAffineTransformMakeTranslation(0, v.bounds.size.height);
    [UIView animateWithDuration:.45 delay:0 usingSpringWithDamping:.9 initialSpringVelocity:0 options:0 animations:^{ v.transform = CGAffineTransformIdentity; } completion:nil];
}
- (void)take:(RGControl *)c {
    [_soft impactOccurred]; Keep(); [sPlaces removeObjectForKey:c.ident]; Forget();   // the first free place
    TRY({
        if ([sHidden containsObject:c.ident]) { [sHidden removeObject:c.ident]; RGRebuildModules(); }
        else {
            id s = Settings(); NSArray *on = Ask(s, @"orderedUserEnabledModuleIdentifiers"); SEL set = NSSelectorFromString(@"setAndSaveOrderedUserEnabledModuleIdentifiers:");
            if ([s respondsToSelector:set]) ((void (*)(id, SEL, id))objc_msgSend)(s, set, [on ?: @[] arrayByAddingObject:c.ident]);
        }
        Store();
    });
    [self later];
}
// iOS takes a moment to load or unload one.
- (void)later {
    __weak RGEditView *me = self;
    for (NSNumber *d in @[ @.05, @.35, @1, @2 ]) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(d.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ RGEditView *v = me; if (v && v == sEdit && !v->_tile) TRY({ Forget(); Settle(YES); }); });
}
@end

static void Around(CGFloat a) {   // what isn't there while editing
    UIView *h = Ask(sOver, @"overlayHeaderView"); if ([h isKindOfClass:UIView.class]) h.alpha = a;
}
BOOL RGEditing(void) { return sEdit || CACurrentMediaTime() - sEnded < .5; }   // the tap that ends it must not close Control Center too
void RGStartEdit(UIViewController *over) {
    if (sEdit || !over.viewIfLoaded.window || !Grid() || !Provider()) return;
    id lock = Ask(NSClassFromString(@"SBLockScreenManager"), @"sharedInstance"); SEL is = NSSelectorFromString(@"isUILocked");
    if ([lock respondsToSelector:is] && ((BOOL (*)(id, SEL))objc_msgSend)(lock, is)) { [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeWarning]; return; }   // only who can unlock it
    if ([Ask(RGModules(), @"moduleCollectionView") bounds].size.height < 50) return;
    RGGuardHomePart();
    TRY({
        sOver = over; UIScrollView *g = Grid(); UIView *v = over.view;
        RGEditView *e = [[RGEditView alloc] initWithFrame:v.bounds]; sEdit = e; [v addSubview:e];
        // the free cells
        [sSlots removeFromSuperview]; sSlots = [[UIView alloc] initWithFrame:g.frame]; sSlots.bounds = (CGRect){ g.bounds.origin, g.frame.size }; sSlots.userInteractionEnabled = NO; sSlots.alpha = 0; sClips = g.clipsToBounds; g.clipsToBounds = NO; [g.superview insertSubview:sSlots belowSubview:g];
        sTop = g.frame.origin.y; __block int rows = 1; [UIView performWithoutAnimation:^{ Lift(YES); rows = MIN(MAX([e rows], 1), 14); Lift(NO); }];
        for (int i = 0; i < rows * kColumns; i++) {
            RGRect2 c = { { (unsigned long long)(i % kColumns), (unsigned long long)(i / kColumns) }, { 1, 1 } }; UIView *o = [[UIView alloc] initWithFrame:FrameOf(c)];
            o.backgroundColor = [UIColor colorWithWhite:1 alpha:.055]; o.layer.cornerRadius = o.bounds.size.width / 2; [sSlots addSubview:o];
        }
        [e place]; for (UIView *k in e.subviews) k.alpha = 0;
        [[UIImpactFeedbackGenerator new] impactOccurred];
        [UIView animateWithDuration:.38 delay:0 usingSpringWithDamping:.86 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
            Around(0); Lift(YES); sSlots.transform = CGAffineTransformMakeTranslation(0, -kLift); sSlots.alpha = 1;
            [e place]; for (UIView *k in e.subviews) k.alpha = 1;
        } completion:nil];
    });
}
static void EndEdit(BOOL calm) {
    RGEditView *e = sEdit; if (!e) return; if (sPlaces.count) Keep(); sEdit = nil; sDragged = nil; sEnded = CACurrentMediaTime(); UIView *slots = sSlots; sSlots = nil; UIScrollView *g = Grid();
    CloseAdd(); Store(); e.userInteractionEnabled = NO; sLifted = NO;
    for (UIView *t in Tiles()) { t.layer.sublayerTransform = CATransform3DIdentity; if (t.alpha < 1) t.alpha = 1; }
    void (^go)(void) = ^{ Around(1); if (g) { Lift(NO); [e place]; } slots.transform = CGAffineTransformIdentity; slots.alpha = 0; e.alpha = 0; };
    void (^end)(BOOL) = ^(BOOL f) { if (!sEdit) g.clipsToBounds = sClips; [e removeFromSuperview]; [slots removeFromSuperview]; };
    if (calm) [UIView animateWithDuration:.34 delay:0 usingSpringWithDamping:.9 initialSpringVelocity:0 options:0 animations:go completion:end]; else { [UIView performWithoutAnimation:go]; end(YES); }
}
void RGStopEdit(void) { TRY(EndEdit(YES)); }

// A long press beside the controls. RGPower.x puts it on Control Center.
@interface RGHold : NSObject <UIGestureRecognizerDelegate>
@end
@implementation RGHold
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)t {
    if (sEdit || !RG.enabled || !RG.controlCenter) return NO;
    UIScrollView *grid = Grid(); if (!grid.window) return NO;
    for (UIView *k in Tiles()) if (CGRectContainsPoint(CGRectInset(k.bounds, -8, -8), [t locationInView:k])) return NO;
    for (UIView *v = t.view; v; v = v.superview) if ([v isKindOfClass:UIControl.class]) return NO;
    return [t locationInView:nil].y > 90;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)o { return YES; }
- (void)held:(UILongPressGestureRecognizer *)g { if (g.state != UIGestureRecognizerStateBegan) return; UIResponder *r = g.view.nextResponder; if ([r isKindOfClass:UIViewController.class]) RGStartEdit((UIViewController *)r); }
@end
void RGWatchHold(UIViewController *over) {
    static char kHold; static RGHold *hold; UIView *v = over.viewIfLoaded; if (!v || !sPlaces || objc_getAssociatedObject(v, &kHold)) return;
    if (!hold) hold = [RGHold new];
    UILongPressGestureRecognizer *l = [[UILongPressGestureRecognizer alloc] initWithTarget:hold action:@selector(held:)]; l.minimumPressDuration = .5; l.delegate = hold; [v addGestureRecognizer:l];
    objc_setAssociatedObject(v, &kHold, l, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

%group Edit
%hook CCUIModuleCollectionView
- (void)setFrame:(CGRect)f { %orig(Lifted((UIView *)self, f)); }
%end
%hook CCUIControlCenterPositionProvider
- (void)regenerateRectsWithOrderedIdentifiers:(NSArray *)ids orderedSizes:(NSArray *)sizes {
    objc_setAssociatedObject(self, &kOrder, [ids isKindOfClass:NSArray.class] ? ids.copy : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(self, &kMap, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig;
}
- (RGRect2)layoutRectForIdentifier:(NSString *)n {
    if (sRaw || !RG.enabled || !RG.controlCenter) return %orig;
    if (sDragged && [n isEqual:sDragged] && Upright(self)) return sDraggedAt;
    NSValue *v = nil; @try { v = Map(self)[n]; } @catch (NSException *e) {}
    if (!v) return %orig;
    RGRect2 r; [v getValue:&r size:sizeof r]; return r;
}
- (RGSize2)layoutSize {
    RGSize2 z = %orig; if (sRaw || !RG.enabled || !RG.controlCenter) return z;
    @try { NSDictionary *m = Map(self); if (m.count) { unsigned long long h = 0; for (NSString *k in m) { RGRect2 r; [m[k] getValue:&r size:sizeof r]; h = MAX(h, r.origin.y + r.size.height); } z.height = h; } } @catch (NSException *e) {}
    return z;
}
%end
%end

NSString *RGEditNote(void) { return [NSString stringWithFormat:@"control places %@, hidden %@, first rect %@, error %@", sPlaces ? [[sPlaces description] stringByReplacingOccurrencesOfString:@"\n" withString:@""] : @"-", [sHidden.array componentsJoinedByString:@" "], Grid() ? NSStringFromCGRect(FrameOf((RGRect2){ { 0, 0 }, { 1, 1 } })) : @"-", sFailed ?: @"-"]; }

void RGStartEditor(void) {
    if (!RG.controlCenter) return;
    NSDictionary *need = @{ @"CCUIControlCenterPositionProvider" : @[ @"regenerateRectsWithOrderedIdentifiers:orderedSizes:", @"layoutRectForIdentifier:", @"layoutSize" ], @"CCUILayoutView" : @[ @"frameForLayoutRect:", @"subviewsToLayout" ], @"CCUIContentModuleContainerView" : @[ @"moduleIdentifier" ], @"CCUIModuleCollectionView" : @[ @"setFrame:" ] };
    for (NSString *n in need) for (NSString *s in need[n]) if (!class_getInstanceMethod(NSClassFromString(n), NSSelectorFromString(s))) return;
    Method m = class_getInstanceMethod(NSClassFromString(@"CCUIControlCenterPositionProvider"), @selector(layoutRectForIdentifier:)); char *t = method_copyReturnType(m); NSUInteger size = 0; NSGetSizeAndAlignment(t, &size, NULL); free(t);
    if (size != sizeof(RGRect2)) return;   // another iOS, another grid
    Load(); %init(Edit);
    static int token; notify_register_dispatch("com.stefanncm.reglass.ccreset", &token, dispatch_get_main_queue(), ^(int x) { TRY({ EndEdit(NO); Load(); Forget(); RGRebuildModules(); [Grid() setNeedsLayout]; }); });
}
