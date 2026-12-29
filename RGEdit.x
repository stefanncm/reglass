// Editing Control Center in place, as on iOS 27: + or a long press on an empty spot begins it. Controls are moved with the finger,
// taken away with the minus and brought back with "Add a Control". iOS 17 knows nothing of it: it packs the controls in the order they
// have in Settings. Here each one gets a place of its own on the same grid; nothing else of Control Center is changed. Until the first
// edit everything is where iOS puts it.
#import "RGShared.h"
#import "RGPlaces.h"
#import "RGGlyph.h"
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>

#define TRY(...) @try { __VA_ARGS__; } @catch (NSException *e) { sFailed = [NSString stringWithFormat:@"%@ %@", e.name, e.reason]; }
#define kPlaces @"ccPlaces"   // identifier -> [column, row]
#define kSizes @"ccSizes"     // identifier -> [columns, rows], only of those that were made larger
#define kHidden @"ccHidden"   // the ones that iOS has no switch for (sound, brightness ...)
#define kCopies @"ccExtra"   // identifiers of the second, third ... one of the same control
static NSString *sFailed;

typedef struct { unsigned long long x, y; } RGPoint2;
typedef struct { unsigned long long width, height; } RGSize2;
typedef struct { RGPoint2 origin; RGSize2 size; } RGRect2;

static id Ask(id o, NSString *getter) { SEL s = NSSelectorFromString(getter); return [o respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(o, s) : nil; }
static id Of(id o, NSString *ivar) { Ivar v = o ? class_getInstanceVariable(object_getClass(o), ivar.UTF8String) : NULL; return v ? object_getIvar(o, v) : nil; }

// ----------------------------------------------------------- what is kept ---

static NSMutableDictionary<NSString *, NSArray *> *sPlaces, *sSizes; static NSMutableOrderedSet<NSString *> *sHidden, *sCopies;
static id Stored(NSString *k) { return CFBridgingRelease(CFPreferencesCopyValue((__bridge CFStringRef)k, (__bridge CFStringRef)kRGDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)); }
// iOS 17 has one of each. The others are named "reglass2." and so on, and then as the first one, so whoever looks at the end of the name knows what it is.
static NSString *BaseOf(NSString *n) {
    if (![n hasPrefix:@"reglass"] || n.length < 10 || [n characterAtIndex:8] != '.' || [n characterAtIndex:7] < '2' || [n characterAtIndex:7] > '9') return n;
    n = [n substringFromIndex:9]; return [n hasPrefix:@"only"] && n.length > 6 && [n characterAtIndex:5] == '.' ? [n substringFromIndex:6] : n;
}
// "reglass2.only1.": of the connectivity block only its button for Wi-Fi.
int RGTileOnly(NSString *n) {
    if (n.length < 16 || ![n hasPrefix:@"reglass"] || ![[n substringFromIndex:9] hasPrefix:@"only"] || [n characterAtIndex:14] != '.') return -1;
    int i = [n characterAtIndex:13] - '0'; return i >= 0 && i <= 6 ? i : -1;
}
static NSArray<NSString *> *OnlyNames(void) { return @[ @"Airplane Mode", @"Wi-Fi", @"AirDrop", @"Cellular Data", @"Bluetooth", @"Personal Hotspot", @"VPN" ]; }
static BOOL Several(NSString *n) { return [n hasSuffix:@"controlcenter.nowplaying"] || [n hasSuffix:@"ConnectivityModule"]; }   // those that come in several sizes
static NSString *NextOf(NSString *n) { for (int i = 2; i <= 9; i++) { NSString *k = [NSString stringWithFormat:@"reglass%d.%@", i, n]; if (![sCopies containsObject:k]) return k; } return nil; }
static void Load(void) {
    CFPreferencesSynchronize((__bridge CFStringRef)kRGDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    sPlaces = [NSMutableDictionary new]; sSizes = [NSMutableDictionary new]; sHidden = [NSMutableOrderedSet new]; sCopies = [NSMutableOrderedSet new];
    NSArray *more = Stored(kCopies); if ([more isKindOfClass:NSArray.class]) for (NSString *k in more) if ([k isKindOfClass:NSString.class] && ![BaseOf(k) isEqual:k]) [sCopies addObject:k];
    NSDictionary *p = Stored(kPlaces), *z = Stored(kSizes); NSArray *h = Stored(kHidden);
    if ([p isKindOfClass:NSDictionary.class]) for (NSString *k in p) { NSArray *a = p[k]; if ([k isKindOfClass:NSString.class] && [a isKindOfClass:NSArray.class] && a.count == 2) sPlaces[k] = a; }
    if ([z isKindOfClass:NSDictionary.class]) for (NSString *k in z) { NSArray *a = z[k]; if ([k isKindOfClass:NSString.class] && [a isKindOfClass:NSArray.class] && a.count == 2) sSizes[k] = a; }
    if ([h isKindOfClass:NSArray.class]) for (NSString *k in h) if ([k isKindOfClass:NSString.class]) [sHidden addObject:k];
}
static void Store(void) {
    CFPreferencesSetValue((__bridge CFStringRef)kPlaces, (__bridge CFPropertyListRef)(sPlaces.count ? sPlaces.copy : nil), (__bridge CFStringRef)kRGDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesSetValue((__bridge CFStringRef)kSizes, (__bridge CFPropertyListRef)(sSizes.count ? sSizes.copy : nil), (__bridge CFStringRef)kRGDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesSetValue((__bridge CFStringRef)kCopies, (__bridge CFPropertyListRef)(sCopies.count ? sCopies.array : nil), (__bridge CFStringRef)kRGDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesSetValue((__bridge CFStringRef)kHidden, (__bridge CFPropertyListRef)(sHidden.count ? sHidden.array : nil), (__bridge CFStringRef)kRGDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesSynchronize((__bridge CFStringRef)kRGDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
}
// The copies: iOS makes one more of the same module, under another name.
static NSMutableDictionary *sMade; static NSString *sMadeNote = @"-";
// The description of the module, under another name. How iOS makes one differs from version to version (17.3.1 wants to know one thing more
// than 17.0.3, and nothing could be added in 0.3.35): if neither way is there, the first one's is copied piece by piece.
static id Described(id m, NSString *copy) {
    Class c = object_getClass(m); SEL see = NSSelectorFromString(@"visibilityPreference"); unsigned long long v = [m respondsToSelector:see] ? ((unsigned long long (*)(id, SEL))objc_msgSend)(m, see) : 0; id made = nil;
    id f = Ask(m, @"supportedDeviceFamilies"), k = Ask(m, @"requiredDeviceCapabilities"), i = Ask(m, @"associatedBundleIdentifier"), w = Ask(m, @"associatedBundleMinimumVersion"), u = Ask(m, @"moduleBundleURL");
    SEL old = NSSelectorFromString(@"_initWithModuleIdentifier:supportedDeviceFamilies:requiredDeviceCapabilities:associatedBundleIdentifier:associatedBundleMinimumVersion:visibilityPreference:moduleBundleURL:"),
        new = NSSelectorFromString(@"_initWithModuleIdentifier:supportedDeviceFamilies:requiredDeviceCapabilities:requiredDeviceIncapabilities:associatedBundleIdentifier:associatedBundleMinimumVersion:visibilityPreference:moduleBundleURL:");
    if ([c instancesRespondToSelector:old]) made = ((id (*)(id, SEL, id, id, id, id, id, unsigned long long, id))objc_msgSend)([c alloc], old, copy, f, k, i, w, v, u);
    else if ([c instancesRespondToSelector:new]) made = ((id (*)(id, SEL, id, id, id, id, id, id, unsigned long long, id))objc_msgSend)([c alloc], new, copy, f, k, Ask(m, @"requiredDeviceIncapabilities"), i, w, v, u);
    if ([Ask(made, @"moduleIdentifier") isEqual:copy]) return made;
    made = [[c alloc] init]; Ivar name = class_getInstanceVariable(c, "_moduleIdentifier"); if (!made || !name) return nil;
    for (Class of = c; of && of != NSObject.class; of = class_getSuperclass(of)) {
        unsigned n = 0; Ivar *all = class_copyIvarList(of, &n);
        for (unsigned j = 0; j < n; j++) {
            const char *t = ivar_getTypeEncoding(all[j]); if (!t) continue;
            if (t[0] == '@') object_setIvarWithStrongDefault(made, all[j], object_getIvar(m, all[j]));
            else { NSUInteger size = 0; NSGetSizeAndAlignment(t, &size, NULL); ptrdiff_t at = ivar_getOffset(all[j]); memcpy((char *)(__bridge void *)made + at, (char *)(__bridge void *)m + at, size); }
        }
        free(all);
    }
    object_setIvarWithStrongDefault(made, name, copy);
    return [Ask(made, @"moduleIdentifier") isEqual:copy] ? made : nil;
}
static id Make(NSString *copy, id first) {   // first: the one that iOS has made
    id manager = Ask(NSClassFromString(@"CCUIModuleInstanceManager"), @"sharedInstance"), m = Ask(first, @"metadata"), module = Ask(first, @"module"); Class c = object_getClass(first); NSString *how = @"iOS";
    id mine = m ? Described(m, copy) : nil; if (!mine || !module) { sMadeNote = [NSString stringWithFormat:@"%@: no description (%@ %@)", copy, NSStringFromClass([m class]), NSStringFromClass([module class])]; return nil; }
    SEL make = NSSelectorFromString(@"_instantiateModuleWithMetadata:"); id i = nil;
    if ([manager respondsToSelector:make]) @try { i = ((id (*)(id, SEL, id))objc_msgSend)(manager, make, mine); } @catch (NSException *e) {}
    if (![i isKindOfClass:c] || ![Ask(Ask(i, @"metadata"), @"moduleIdentifier") isEqual:copy] || !Ask(i, @"module")) {   // then the way iOS does it
        how = @"ours"; i = nil;
        id another = [[object_getClass(module) alloc] init]; Class x = NSClassFromString(@"CCUIContentModuleContext"); SEL with = NSSelectorFromString(@"initWithModuleIdentifier:"), give = NSSelectorFromString(@"setContentModuleContext:"), to = NSSelectorFromString(@"setDelegate:");
        if (another && [x instancesRespondToSelector:with] && [another respondsToSelector:give]) {
            id context = ((id (*)(id, SEL, id))objc_msgSend)([x alloc], with, copy);
            if ([context respondsToSelector:to]) ((void (*)(id, SEL, id))objc_msgSend)(context, to, manager);
            ((void (*)(id, SEL, id))objc_msgSend)(another, give, context);
        }
        SEL init = NSSelectorFromString(@"initWithMetadata:module:prototypeModuleSize:"), size = NSSelectorFromString(@"prototypeModuleSize");
        if (another && [c instancesRespondToSelector:init] && [first respondsToSelector:size]) i = ((id (*)(id, SEL, id, id, RGSize2))objc_msgSend)([c alloc], init, mine, another, ((RGSize2 (*)(id, SEL))objc_msgSend)(first, size));
    }
    BOOL ok = [Ask(Ask(i, @"metadata"), @"moduleIdentifier") isEqual:copy] && Ask(i, @"module") && Ask(i, @"module") != module;
    sMadeNote = [NSString stringWithFormat:@"%@ by %@: %@ %@ ok %d", copy, how, NSStringFromClass([i class]), NSStringFromClass([Ask(i, @"module") class]), ok];
    return ok ? i : nil;
}
NSArray *RGWithCopies(NSArray *all, NSArray *shown) {
    static BOOL busy; if (!sCopies.count || busy || ![shown isKindOfClass:NSArray.class]) return shown;
    NSMutableDictionary *there = [NSMutableDictionary new]; for (id i in all) { NSString *n = Ask(Ask(i, @"metadata"), @"moduleIdentifier"); if (n) there[n] = i; }
    NSMutableArray *k = shown.mutableCopy; if (!sMade) sMade = [NSMutableDictionary new];
    for (NSString *n in sCopies) {
        if (!there[BaseOf(n)] || there[n]) continue;   // iOS hasn't loaded the first one: its code isn't there either
        if (!sMade[n] && NSThread.isMainThread) { busy = YES; @try { id i = Make(n, there[BaseOf(n)]); if (i) sMade[n] = i; } @catch (NSException *e) { sMadeNote = e.reason; } busy = NO; }
        if (sMade[n]) [k addObject:sMade[n]];
    }
    return k;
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
static int sShift;   // rows that Mic Mode and Video Effects take at the top; the places that are kept don't count them
// All of them with their places. nil: never edited, iOS decides.
static NSDictionary<NSString *, NSValue *> *Map(id provider) {
    int page = RGPageRows(); if ((!sPlaces.count && !page) || !Upright(provider)) return nil;
    static int with = -1; if (with != page) { objc_setAssociatedObject(provider, &kMap, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); with = page; }   // iOS can ask before the size of a control is known
    NSDictionary *m = objc_getAssociatedObject(provider, &kMap); if (m) return m;
    NSArray *ids = objc_getAssociatedObject(provider, &kOrder); int n = (int)ids.count; if (!n || n > 200) return nil;
    RGCell c[200]; bool top[200]; int up = 1 << 20, deep = 0;
    for (int i = 0; i < n; i++) {
        top[i] = RGForCalls(ids[i]);   // only there during a call: at the top, where iOS has them, and all others go down
        RGRect2 r = Raw(provider, ids[i]); NSArray *p = sPlaces[ids[i]], *z = sSizes[ids[i]];
        if (r.size.width < 1 || r.size.width > kColumns || r.size.height < 1 || r.size.height > 20) return nil;   // not the grid we know
        if (z && r.size.width == 1 && r.size.height == 1) { r.size.width = MIN(MAX([z[0] intValue], 1), 2); r.size.height = MIN(MAX([z[1] intValue], 1), 2); }
        for (NSArray<NSNumber *> *one in z ? RGBlockSizes(ids[i]) : nil) if ([one isEqualToArray:z]) { r.size.width = one[0].intValue; r.size.height = one[1].intValue; }
        if (!sPlaces.count) { if (!top[i]) up = MIN(up, (int)r.origin.y); deep = MAX(deep, (int)(r.origin.y + r.size.height)); c[i] = (RGCell){ (int)r.origin.x, (int)r.origin.y, (int)r.size.width, (int)r.size.height }; continue; }
        c[i] = (RGCell){ p ? [p[0] intValue] : -1, p ? [p[1] intValue] : -1, (int)r.size.width, (int)r.size.height };
    }
    if (!sPlaces.count) { if (up > n) up = 0; if (deep - up <= page) return nil; for (int i = 0; i < n; i++) if (!top[i]) c[i].y -= up; }   // never edited, and more than fits on a page: the rest goes to the next one
    RGPlacePages(page);
    sShift = RGPlaceTop(c, top, n, kColumns);
    NSMutableDictionary *all = [NSMutableDictionary new];
    for (int i = 0; i < n; i++) { RGRect2 r = { { (unsigned long long)MAX(c[i].x, 0), (unsigned long long)MAX(c[i].y, 0) }, { (unsigned long long)c[i].w, (unsigned long long)c[i].h } }; all[ids[i]] = [NSValue valueWithBytes:&r objCType:@encode(RGRect2)]; }
    objc_setAssociatedObject(provider, &kMap, all, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return all;
}
static id Provider(void) { return Of(RGModules(), @"_portraitPositionProvider"); }
static void Forget(void) { id p = Provider(); if (p) objc_setAssociatedObject(p, &kMap, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
static UIScrollView *Grid(void) { UIView *v = Ask(RGModules(), @"moduleCollectionView"); return [v isKindOfClass:UIScrollView.class] ? (UIScrollView *)v : nil; }
static CGRect FrameOf(RGRect2 r) { return ((CGRect (*)(id, SEL, RGRect2))objc_msgSend)(Grid(), @selector(frameForLayoutRect:), r); }

// -------------------------------------------------------------- the pages ---

// As on iOS 27: a page is as high as the screen and holds eight rows. To iOS it is one long grid; between two pages there is only more room.
// While Mic Mode and Video Effects are there, the first page has their rows on top of its own.
static BOOL sPaged; static int sNow, sExtra; static CGSize sWished; static __weak UIViewController *sHost;   // the page one is on; one more while editing; the size iOS wants
static void Moved(void);
static CGFloat High(void) { CGSize z = UIScreen.mainScreen.bounds.size; return MAX(z.width, z.height); }
int RGPageRows(void) {
    CGFloat s = RGBlockStep(); CGSize z = UIScreen.mainScreen.bounds.size;
    if (!sPaged || s < 20 || !RG.enabled || !RG.controlCenter || z.width > z.height) return 0;
    return z.height >= 800 ? 8 : MAX((int)((z.height - 150) / s), 4);
}
static int PageOf(unsigned long long y) { int r = RGPageRows(); return !r || (int)y < sShift ? 0 : ((int)y - sShift) / r; }
static int Used(void) { int k = 0; if (RGPageRows()) for (NSValue *v in Map(Provider()).allValues) { RGRect2 r; [v getValue:&r size:sizeof r]; k = MAX(k, PageOf(r.origin.y)); } return k + 1; }
static int Pages(void) { return RGPageRows() ? Used() + sExtra : 1; }
static UIScrollView *Outer(void) { for (UIView *v = Grid().superview; v; v = v.superview) if ([v isKindOfClass:UIScrollView.class]) return (UIScrollView *)v; return nil; }
static CGFloat Base(UIScrollView *o) { return -o.adjustedContentInset.top; }
static CGFloat Full(UIScrollView *o) { UIEdgeInsets i = o.adjustedContentInset; return Pages() * High() - i.top - i.bottom; }
static CGFloat Tall(void) { return FrameOf((RGRect2){ { 0, 0 }, { 1, 1 } }).origin.y + (Pages() - 1) * High() + (RGPageRows() + 1) * RGBlockStep(); }   // of the grid
static void Fit(void) {
    UIScrollView *g = Grid(), *o = Outer(); if (!g || !o) return;
    if (Pages() < 2) { if (o.decelerationRate == UIScrollViewDecelerationRateFast) { o.decelerationRate = UIScrollViewDecelerationRateNormal; if (sWished.height > 0) o.contentSize = sWished; } return; }
    CGFloat h = Tall(); UIView *in = g.superview;
    if (in != o && in.bounds.size.height < h - 1) { CGRect f = in.frame; f.size.height = h; in.frame = f; }
    if (g.frame.size.height < h - 1) { CGRect f = g.frame; f.size.height = h; g.frame = f; }
    o.decelerationRate = UIScrollViewDecelerationRateFast;
    if (fabs(o.contentSize.height - Full(o)) > .5) { CGSize z = sWished; o.contentSize = CGSizeMake(o.contentSize.width, Full(o)); sWished = z; }
}
static CGFloat Way(void) { UIScrollView *o = Outer(); return o ? (o.contentOffset.y - Base(o)) / High() : 0; }

// Goes to a page on its own. Drawn step by step, so that a control under the finger can stay there.
@interface RGPager : NSObject
@end
@implementation RGPager
static CADisplayLink *sTurn; static CGFloat sFrom, sTo; static CFTimeInterval sSince;
+ (void)stop { [sTurn invalidate]; sTurn = nil; }
+ (void)to:(int)page {
    UIScrollView *o = Outer(); if (!o || !RGPageRows()) return;
    sNow = MIN(MAX(page, 0), Pages() - 1); Fit(); sFrom = o.contentOffset.y; sTo = Base(o) + sNow * High(); sSince = 0;
    [o setContentOffset:o.contentOffset animated:NO];
    if (!sTurn) { sTurn = [CADisplayLink displayLinkWithTarget:self selector:@selector(step:)]; if (@available(iOS 15, *)) sTurn.preferredFrameRateRange = CAFrameRateRangeMake(60, 120, 120); [sTurn addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes]; }
}
+ (void)step:(CADisplayLink *)l {
    UIScrollView *o = Outer(); if (!o || o.tracking) { [self stop]; return; }
    if (!sSince) sSince = l.timestamp;
    CGFloat t = (l.timestamp - sSince) * 11, left = t > 9 ? 0 : (1 + t) * exp(-t);   // slows down without a bounce
    o.contentOffset = CGPointMake(o.contentOffset.x, sTo + (sFrom - sTo) * left); Moved();
    if (!left) [self stop];
}
@end

// The symbols at the side: the heart is the first page; a note, an antenna or a dot for what is on the others; a ring for the new one.
@interface RGPageSigns : UIView
@end
static RGPageSigns *sSigns; static BOOL sOneOpen;
@implementation RGPageSigns { NSMutableArray<UIButton *> *_all; NSArray<NSString *> *_kinds; }
static const CGFloat kApart = 56;
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e { UIView *v = [super hitTest:p withEvent:e]; return v == self ? nil : v; }
- (void)renew {
    int n = Pages(); NSMutableArray *k = [NSMutableArray new];
    if (n > 1) {
        for (int i = 0; i < n; i++) [k addObject:i ? (sExtra && i == n - 1 ? @"circle" : @"circle.fill") : @"heart.fill"];
        NSDictionary *m = Map(Provider());
        for (NSString *id in m) { RGRect2 r; [m[id] getValue:&r size:sizeof r]; int p = PageOf(r.origin.y); if (!p || p >= n) continue; if ([id hasSuffix:@"controlcenter.nowplaying"]) k[p] = @"music.note"; else if ([id hasSuffix:@"ConnectivityModule"] && RGTileOnly(id) < 0 && ![k[p] isEqual:@"music.note"]) k[p] = @"antenna.radiowaves.left.and.right"; }
    }
    CGSize z = self.superview.bounds.size; CGRect f = CGRectMake(z.width - 45, (z.height - kApart * n) / 2, 44, kApart * n); if (!CGRectEqualToRect(self.frame, f)) self.frame = f;
    if (![k isEqualToArray:_kinds]) {
        _kinds = k; for (UIView *b in _all) [b removeFromSuperview]; _all = [NSMutableArray new];
        for (int i = 0; i < (int)k.count; i++) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.frame = CGRectMake(0, i * kApart, 44, kApart); b.tintColor = UIColor.whiteColor; b.tag = i; BOOL dot = [k[i] hasPrefix:@"circle"];
            [b setImage:[UIImage systemImageNamed:k[i] withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:dot ? 8 : 15 weight:dot ? UIImageSymbolWeightBold : UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
            b.accessibilityLabel = [NSString stringWithFormat:@"Page %d", i + 1]; [b addTarget:self action:@selector(go:) forControlEvents:UIControlEventTouchUpInside]; [self addSubview:b]; [_all addObject:b];
        }
    }
    [self light];
}
- (void)light { CGFloat w = Way(); for (UIButton *b in _all) { CGFloat a = .38 + .62 * MAX(1 - fabs(w - b.tag), 0); if (fabs(b.alpha - a) > .005) b.alpha = a; } }
- (void)go:(UIButton *)b { [RGPager to:(int)b.tag]; }
@end
static CGFloat sSeen = 0;
static void Show(void) { CGFloat a = sOneOpen ? 0 : sSeen; if (fabs(sSigns.alpha - a) > .002) sSigns.alpha = a; }
static void Signs(void) {
    UIView *v = sHost.viewIfLoaded; if (!v) return;
    if (Pages() < 2) { sSigns.hidden = YES; return; }
    if (!sSigns) { sSigns = [RGPageSigns new]; sSigns.alpha = 0; }
    if (sSigns.superview != v) [v addSubview:sSigns];
    BOOL fresh = sSigns.hidden || sSigns.alpha < .01; sSigns.hidden = NO; [UIView performWithoutAnimation:^{ [sSigns renew]; }];
    // A page that comes while Control Center is open: until 0.3.38 its symbols were only seen the next time.
    if (fresh && !sOneOpen && sSeen > .01) { sSigns.alpha = 0; [UIView animateWithDuration:.25 delay:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{ Show(); } completion:nil]; } else Show();
}
void RGPageSeen(CGFloat a) { sSeen = a; Show(); }
void RGPageOpened(BOOL one) { sOneOpen = one; [UIView animateWithDuration:.25 animations:^{ Show(); }]; }   // a control has been opened
void RGPageLaid(UIViewController *over) { sHost = over; Fit(); Signs(); }
void RGPageReset(void) { sOneOpen = NO; [RGPager stop]; UIScrollView *o = Outer(); if (!o || !RGPageRows() || (!sNow && fabs(Way()) < .001)) return; sNow = 0; o.contentOffset = CGPointMake(o.contentOffset.x, Base(o)); [sSigns light]; }
BOOL RGPageOn(UIGestureRecognizer *g) { return sSigns.window && !sSigns.hidden && sSigns.alpha > .1 && [sSigns hitTest:[g locationInView:sSigns] withEvent:nil]; }
static BOOL OnSlider(UIGestureRecognizer *g) { UIView *w = g.view; for (UIView *v = [w hitTest:[g locationInView:w] withEvent:nil]; v && v != w; v = v.superview) if ([NSStringFromClass(v.class) containsString:@"Slider"]) return YES; return NO; }
BOOL RGPageTakes(UIGestureRecognizer *g, BOOL scroll) {
    if (Pages() < 2 || sOneOpen || ![g isKindOfClass:UIPanGestureRecognizer.class]) return NO;
    UIView *w = g.view.window; UIPanGestureRecognizer *p = (UIPanGestureRecognizer *)g; CGPoint v = [p velocityInView:w], at = [p locationInView:w], by = [p translationInView:w];
    if (at.y - by.y > w.bounds.size.height - 26 || fabs(v.y) < fabs(v.x) || OnSlider(g)) return NO;   // from the very bottom: closes, as always
    if (!sTurn && !Outer().tracking) sNow = MIN(MAX((int)lround(Way()), 0), Pages() - 1);
    return v.y < 0 ? sNow < Pages() - 1 : sNow > 0;
}
static void Lets(UIScrollView *o, CGFloat speed, CGPoint *to) {   // where the page comes to rest: never more than one further
    CGFloat w = Way(); int k = speed > .25 ? (int)floor(w) + 1 : speed < -.25 ? (int)ceil(w) - 1 : (int)lround(w);
    k = MIN(MAX(k, sNow - 1), sNow + 1); sNow = MIN(MAX(k, 0), Pages() - 1); to->y = Base(o) + sNow * High();
}
NSString *RGPageNote(void) { UIScrollView *o = Outer(), *g = Grid(); return [NSString stringWithFormat:@"pages %d of %d rows, on %d (%.2f), outer %@ content %@ wished %@ inset %.0f %.0f offset %.0f, grid %@ in %@", Pages(), RGPageRows(), sNow, Way(), NSStringFromCGRect(o.frame), NSStringFromCGSize(o.contentSize), NSStringFromCGSize(sWished), o.adjustedContentInset.top, o.adjustedContentInset.bottom, o.contentOffset.y, NSStringFromCGRect(g.frame), NSStringFromCGRect(g.superview.frame)]; }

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
@property (nonatomic, strong) UIImage *icon;   // its symbol in white, or
@property (nonatomic, copy) NSString *symbol;
@property (nonatomic) BOOL there;   // in Control Center already
@end
@implementation RGControl
@end
// As it looks in Control Center: white, without the coloured square.
static UIImage *WhiteSymbol(UIImage *icon) {
    enum { n = 120 }; CGImageRef from = icon.CGImage; if (!from) return nil;
    uint8_t *px = calloc(n * n, 4), *a = calloc(n * n, 1); int box[4]; UIImage *out = nil;
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB(); CGContextRef c = px && a ? CGBitmapContextCreate(px, n, n, 8, n * 4, rgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast) : NULL;
    if (c) {
        CGContextSetInterpolationQuality(c, kCGInterpolationHigh); CGContextDrawImage(c, CGRectMake(0, 0, n, n), from);
        if (RGGlyph(px, n, a, box)) {
            for (int i = 0; i < n * n; i++) memset(px + 4 * i, a[i], 4);
            CGImageRef all = CGBitmapContextCreateImage(c), cut = all ? CGImageCreateWithImageInRect(all, CGRectMake(box[0], box[1], box[2], box[3])) : NULL;
            if (cut) out = [[UIImage imageWithCGImage:cut scale:MAX(box[2], box[3]) / 30. orientation:UIImageOrientationUp] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];   // 30 points, the longer side
            CGImageRelease(all); CGImageRelease(cut);
        }
        CGContextRelease(c);
    }
    CGColorSpaceRelease(rgb); free(px); free(a);
    return out;
}
static id Settings(void) { return Ask(NSClassFromString(@"CCSModuleSettingsProvider"), @"sharedProvider"); }
static NSBundle *BundleOf(NSString *n) {
    n = BaseOf(n);
    id store = Of(Ask(NSClassFromString(@"CCUIModuleInstanceManager"), @"sharedInstance"), @"_repository"); SEL meta = NSSelectorFromString(@"moduleMetadataForModuleIdentifier:");
    id m = [store respondsToSelector:meta] ? ((id (*)(id, SEL, id))objc_msgSend)(store, meta, n) : nil; NSURL *u = Ask(m, @"moduleBundleURL");
    return [u isKindOfClass:NSURL.class] ? [NSBundle bundleWithURL:u] : nil;
}
static NSString *TitleOf(NSString *n) {
    int only = RGTileOnly(n); if (only >= 0) return OnlyNames()[only];
    n = BaseOf(n);
    static NSMutableDictionary *known; if (!known) known = [NSMutableDictionary new]; if (known[n]) return known[n];
    NSString *t = [BundleOf(n) objectForInfoDictionaryKey:@"CFBundleDisplayName"];
    return known[n] = [t isKindOfClass:NSString.class] && t.length ? t : Plain(n);
}
static BOOL sCopying;
static NSArray<RGControl *> *Others(void) {
    NSMutableOrderedSet *all = [NSMutableOrderedSet new];
    [all addObjectsFromArray:sHidden.array];
    NSArray *off = Ask(Settings(), @"userDisabledModuleIdentifiers"), *on = Ask(Settings(), @"orderedUserEnabledModuleIdentifiers");
    if ([off isKindOfClass:NSArray.class]) [all addObjectsFromArray:off];
    id store = Of(Ask(NSClassFromString(@"CCUIModuleInstanceManager"), @"sharedInstance"), @"_repository");
    NSSet *can = Ask(store, @"loadableModuleIdentifiers");
    // What Settings lists: everything that can be loaded. The "disabled" ones above are only those that were taken out by hand, so the
    // controls that nobody has touched yet were missing (until 0.3.26).
    NSMutableSet *seen = [NSMutableSet new], *fixed = [NSMutableSet new];
    for (UIView *t in Tiles()) [seen addObject:Name(t)];
    for (NSString *g in @[ @"orderedFixedModuleIdentifiers", @"orderedUserEnabledFixedModuleIdentifiers" ]) { NSArray *f = Ask(Settings(), g); if ([f isKindOfClass:NSArray.class]) [fixed addObjectsFromArray:f]; }
    if ([can isKindOfClass:NSSet.class]) for (NSString *n in can) if ([n isKindOfClass:NSString.class] && !RGForCalls(n) && (![fixed containsObject:n] || [seen containsObject:n])) [all addObject:n];
    for (NSString *n in seen) if (!RGForCalls(n)) [all addObject:n];
    NSMutableArray *out = [NSMutableArray new];
    for (NSString *n in all) {
        if (![n isKindOfClass:NSString.class] || ![BaseOf(n) isEqual:n] || ([can isKindOfClass:NSSet.class] && ![can containsObject:n])) continue;
        RGControl *c = [RGControl new]; c.ident = n; c.there = ![sHidden containsObject:n] && ([on containsObject:n] || [seen containsObject:n]);
        if (c.there && Several(n) && NextOf(n) && sCopying) { c.ident = NextOf(n); c.there = NO; }   // one more of it
        NSBundle *b = BundleOf(n); c.name = TitleOf(n);
        if (b && ![NSFileManager.defaultManager fileExistsAtPath:b.bundlePath]) continue;   // its tweak was removed a moment ago; iOS notices that only after a respring
        c.icon = b ? [UIImage imageNamed:@"SettingsIcon" inBundle:b compatibleWithTraitCollection:nil] : nil; for (NSString *k in @[ @"Icon", @"icon", @"AppIcon", @"ModuleIcon" ]) if (b && !c.icon) c.icon = [UIImage imageNamed:k inBundle:b compatibleWithTraitCollection:nil];
        c.icon = WhiteSymbol(c.icon); c.symbol = Symbol(n);
        [out addObject:c];
    }
    // Each of the connectivity buttons by itself.
    NSString *links = nil; for (NSString *n in all) if ([n isKindOfClass:NSString.class] && [BaseOf(n) isEqual:n] && [n hasSuffix:@"ConnectivityModule"]) links = n;
    NSArray *signs = @[ @[ @"airplane" ], @[ @"wifi" ], @[ @"airdrop", @"dot.radiowaves.left.and.right" ], @[ @"antenna.radiowaves.left.and.right" ], @[ @"bluetooth", @"wave.3.right" ], @[ @"personalhotspot" ], @[ @"network" ] ];
    if (links && sCopying && RGBlockStep() > 0) for (int i = 0; i < 7; i++) {
        RGControl *c = [RGControl new]; c.ident = NextOf([NSString stringWithFormat:@"only%d.%@", i, links]); if (!c.ident) continue; c.name = OnlyNames()[i]; c.symbol = [signs[i] lastObject];
        UIImageSymbolConfiguration *z = [UIImageSymbolConfiguration configurationWithPointSize:24 weight:UIImageSymbolWeightMedium]; SEL own = NSSelectorFromString(@"_systemImageNamed:withConfiguration:");
        for (NSString *s in signs[i]) if (!c.icon) c.icon = [UIImage systemImageNamed:s withConfiguration:z] ?: [UIImage respondsToSelector:own] ? ((id (*)(id, SEL, id, id))objc_msgSend)(UIImage.class, own, s, z) : nil;
        [out addObject:c];
    }
    [out sortUsingComparator:^NSComparisonResult(RGControl *a, RGControl *b) { if (a.there != b.there) return a.there ? NSOrderedDescending : NSOrderedAscending; return [a.name localizedCaseInsensitiveCompare:b.name]; }];
    return out;
}

// ---------------------------------------------------------- larger controls ---

// iOS 17 has only the round ones. As on iOS 27 a larger one keeps its symbol where it was, and gets its name and whether it is on:
// beside the symbol when it is two wide, at the bottom left when it is two high as well.
static NSString *sSizing; static CGSize sLive;   // the one whose corner is being pulled
static char kText;
static CGFloat Edge(void) { RGRect2 one = { { 0, 0 }, { 1, 1 } }; return Grid() ? FrameOf(one).size.width : 0; }

@interface RGText : UIView
@property (nonatomic, strong) UILabel *title, *state;
@end
@implementation RGText
- (instancetype)initWithFrame:(CGRect)f {
    if (!(self = [super initWithFrame:f])) return nil;
    self.userInteractionEnabled = NO; self.isAccessibilityElement = NO;
    _title = [UILabel new]; _title.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold]; _title.numberOfLines = 2; _title.lineBreakMode = NSLineBreakByTruncatingTail; [self addSubview:_title];
    _state = [UILabel new]; _state.font = [UIFont systemFontOfSize:14]; [self addSubview:_state];
    return self;
}
@end

static UIView *ContainerOf(UIView *v) { for (UIView *s = v.superview; s; s = s.superview) if ([NSStringFromClass(s.class) isEqualToString:@"CCUIContentModuleContainerView"]) return s; return nil; }
static BOOL Alike(CGSize a, CGSize b) { return fabs(a.width - b.width) < 2 && fabs(a.height - b.height) < 2; }

static void Write(UIControl *button) {
    RGText *x = objc_getAssociatedObject(button, &kText); CGSize z = button.bounds.size; CGFloat e = Edge(); UIView *tile = ContainerOf(button); NSString *n = tile ? Name(tile) : nil;
    BOOL large = e > 40 && n && (sSizes[n] || [sSizing isEqual:n]) && RG.enabled && RG.controlCenter && Alike(z, tile.bounds.size) && (z.width > e + 2 || z.height > e + 2) && z.width < e * 2.6;
    if (!large && !x) return;   // most of them, always
    UIView *back = Of(button, @"_highlightedBackgroundView");
    // Small again: the middle. Opened: wherever iOS has just put it.
    if (large || Alike(z, CGSizeMake(e, e))) for (UIView *v in button.subviews) if (v != back && v != x) v.center = CGPointMake(e / 2, e / 2);
    if (!large) { x.alpha = 0; return; }
    if (!x) { x = [RGText new]; x.alpha = 0; objc_setAssociatedObject(button, &kText, x, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    if (x.superview != button) [button addSubview:x];
    BOOL on = button.selected, toggle = NO;
    for (UIResponder *r = button; r && r != tile; r = r.nextResponder) if ([r isKindOfClass:NSClassFromString(@"CCUIToggleViewController")]) toggle = YES;
    x.title.text = TitleOf(n); x.state.text = on ? @"On" : toggle ? @"Off" : nil;
    x.title.textColor = on ? UIColor.blackColor : UIColor.whiteColor; x.state.textColor = [x.title.textColor colorWithAlphaComponent:.6];
    BOOL high = z.height > e * 1.45; CGFloat left = high ? 18.5 : e * .93, room = MAX(e * 2.2 - left - 14, 40), line = x.state.text ? 17 : 0;   // laid out for the full width; the control's edge cuts it off meanwhile
    CGFloat tall = MIN(ceil([x.title sizeThatFits:CGSizeMake(room, 200)].height), 37), top = high ? z.height - 16 - tall - line : (z.height - tall - line) / 2;
    x.frame = CGRectMake(0, 0, z.width, z.height); x.title.frame = CGRectMake(left, top, room, tall); x.state.frame = CGRectMake(left, top + tall, room, 17);
    x.alpha = MIN(MAX((MAX(z.width, z.height) - e * 1.25) / (e * .4), 0), 1);
}
static UIControl *ButtonIn(UIView *v, CGSize z, int depth) {   // only controls that are one button can be made larger
    static Class c; if (!c) c = NSClassFromString(@"CCUIButtonModuleView");
    for (UIView *k in v.subviews) if ([k isKindOfClass:c] && !k.hidden && k.alpha > .1 && Alike(k.bounds.size, z)) return (UIControl *)k;
    if (depth > 0) for (UIView *k in v.subviews) { UIControl *b = !k.hidden && k.alpha > .1 ? ButtonIn(k, z, depth - 1) : nil; if (b) return b; }
    return nil;
}
static BOOL CanSize(UIView *t) { if (RGBlockSizes(Name(t)) || RGTileOnly(Name(t)) >= 0) return YES; CGFloat e = Edge(); return (sSizes[Name(t)] || Alike(t.bounds.size, CGSizeMake(e, e))) && ButtonIn(t, t.bounds.size, 9); }
static void LayInside(NSString *n) {   // iOS asks again how large its content is
    if (!n) return;
    for (UIViewController *v in RGModules().childViewControllers) if (v.isViewLoaded && [Ask(v, @"moduleIdentifier") isEqual:n]) {
        [v.view setNeedsLayout]; [v.view layoutIfNeeded];
        UIView *tile = ContainerOf(v.view); UIControl *b = tile ? ButtonIn(tile, tile.bounds.size, 9) : nil; [b setNeedsLayout]; [b layoutIfNeeded];
    }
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
    for (UIView *v in _list.subviews.copy) if ([v isKindOfClass:UIControl.class] || v.tag == 7) [v removeFromSuperview];
    NSString *q = [_find.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]; int i = 0; CGFloat more = 0;   // the room for the title above those that are there already
    CGFloat w = _list.bounds.size.width, step = (w - 24) / 4, tall = 112;
    for (NSUInteger k = 0; k < _all.count; k++) {
        RGControl *c = _all[k]; if (q.length && [c.name rangeOfString:q options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch].location == NSNotFound) continue;
        if (c.there && !more) {
            i = (i + 3) / 4 * 4; more = 40;
            UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(24, 8 + tall * (i / 4) + 6, w - 48, 24)]; t.tag = 7; t.text = @"In Control Center already"; t.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold]; t.textColor = [UIColor colorWithWhite:1 alpha:.6]; [_list addSubview:t];
        }
        UIControl *b = [[UIControl alloc] initWithFrame:CGRectMake(12 + step * (i % 4), 8 + more + tall * (i / 4), step, tall)]; b.tag = 1000 + k; i++;
        if (c.there) { b.alpha = .45; b.enabled = NO; }
        UIView *disc = [[UIView alloc] initWithFrame:CGRectMake(step / 2 - 32, 4, 64, 64)]; disc.backgroundColor = [UIColor colorWithWhite:1 alpha:.2]; disc.layer.cornerRadius = 32; disc.userInteractionEnabled = NO; [b addSubview:disc];
        UIImageView *im = [[UIImageView alloc] initWithFrame:CGRectMake(15, 15, 34, 34)]; im.contentMode = UIViewContentModeCenter; im.tintColor = UIColor.whiteColor;
        im.image = c.icon ?: [UIImage systemImageNamed:c.symbol withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:24 weight:UIImageSymbolWeightMedium]]; [disc addSubview:im];
        UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(2, 72, step - 4, 32)]; l.numberOfLines = 2; l.textAlignment = NSTextAlignmentCenter; l.font = [UIFont systemFontOfSize:12]; l.textColor = [UIColor colorWithWhite:1 alpha:.75]; l.text = c.name; CGSize z = [l sizeThatFits:CGSizeMake(step - 4, 32)]; l.frame = CGRectMake(2, 72, step - 4, MIN(z.height, 32)); [b addSubview:l];
        b.isAccessibilityElement = YES; b.accessibilityLabel = c.name; b.accessibilityTraits = UIAccessibilityTraitButton | (c.there ? UIAccessibilityTraitNotEnabled : 0);
        [b addTarget:self action:@selector(take:) forControlEvents:UIControlEventTouchUpInside]; [_list addSubview:b];
    }
    _list.contentSize = CGSizeMake(w, 16 + more + tall * ((i + 3) / 4));
    _none.hidden = i > 0; _none.text = _all.count ? @"No control with that name" : @"No controls found";
}
- (void)take:(UIControl *)b { if (b.tag >= 1000 && (NSUInteger)b.tag - 1000 < _all.count && _chosen) { _chosen(_all[b.tag - 1000]); _chosen = nil; } CloseAdd(); }
@end

// ------------------------------------------------------------ the editing ---

@interface RGEditView : UIView
- (void)place;
- (void)slid;
@end
static RGEditView *sEdit; static __weak UIViewController *sOver; static UIView *sSlots; static CFTimeInterval sEnded; static BOOL sClips;
static const CGFloat kLift = 46;   // the grid goes up where the status bar was
static void EndEdit(BOOL calm); static NSString *sTouched;
static void Moved(void) { [sSigns light]; if (sEdit) TRY([UIView performWithoutAnimation:^{ [sEdit slid]; }]); }
// iOS puts the grid back at its place whenever it lays Control Center out. (With a transform, as in 0.3.21, only the outlines went up.)
static BOOL sLifted; static CGFloat sTop;
static CGRect Lifted(UIView *g, CGRect f) { if (sLifted && g == Grid()) f.origin.y = sTop - kLift; return f; }
static void Lift(BOOL up) { UIScrollView *g = Grid(); CGRect f = g.frame; sLifted = up; f.origin.y = up ? sTop - kLift : sTop; g.frame = f; }

// The free cells, on every page.
static int sDrawn;
static void Slots(void) {
    if (!sSlots || sDrawn == Pages()) return;
    for (UIView *v in sSlots.subviews.copy) [v removeFromSuperview]; sDrawn = Pages();
    [UIView performWithoutAnimation:^{ for (int i = 0, n = (sShift + RGPageRows() * sDrawn) * kColumns; i < n; i++) {
        RGRect2 c = { { (unsigned long long)(i % kColumns), (unsigned long long)(i / kColumns) }, { 1, 1 } }; UIView *o = [[UIView alloc] initWithFrame:FrameOf(c)];
        o.backgroundColor = [UIColor colorWithWhite:1 alpha:.055]; o.layer.cornerRadius = o.bounds.size.width / 2; [sSlots addSubview:o];
    } }];
}
static void Settle(BOOL calm) {   // everything to its place, with what is drawn around it
    UIScrollView *g = Grid(); [g setNeedsLayout]; if (RGPageRows()) { Fit(); Signs(); Slots(); }
    void (^go)(void) = ^{ [g layoutIfNeeded]; LayInside(sTouched); [sEdit place]; };
    if (calm) [UIView animateWithDuration:.38 delay:0 usingSpringWithDamping:.84 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:go completion:nil];
    else [UIView performWithoutAnimation:go];
}
// Where all are now becomes theirs for good.
static void Keep(void) {
    id p = Provider(); NSArray *ids = objc_getAssociatedObject(p, &kOrder); NSDictionary *m = Map(p); NSMutableDictionary *n = [NSMutableDictionary new];
    unsigned long long up = m ? sShift : ULLONG_MAX;   // before the first edit: as far as iOS has moved them down
    if (!m) { for (NSString *i in ids) if (!RGForCalls(i)) up = MIN(up, Raw(p, i).origin.y); if (up == ULLONG_MAX) up = 0; }
    for (NSString *i in ids) { if (RGForCalls(i)) continue; RGRect2 r; if (m[i]) [m[i] getValue:&r size:sizeof r]; else r = Raw(p, i); n[i] = @[ @(r.origin.x), @(r.origin.y >= up ? r.origin.y - up : 0) ]; }
    if (n.count) sPlaces = n;
}

@interface RGFrame : UIView   // over one control: the minus. (The rim that it had until 0.3.22 was not wanted.)
@property (nonatomic, copy) NSString *ident;
@property (nonatomic, strong) UIButton *minus;
@property (nonatomic, strong) UIView *grip; @property (nonatomic) BOOL sizes; @property (nonatomic, readonly) CGPoint corner;   // the handle at the lower right
@end
@implementation RGFrame
- (instancetype)initWithFrame:(CGRect)f {
    if (!(self = [super initWithFrame:f])) return nil;
    _minus = [UIButton buttonWithType:UIButtonTypeCustom]; _minus.backgroundColor = [UIColor colorWithWhite:.72 alpha:1]; _minus.layer.cornerRadius = 13; _minus.tintColor = UIColor.whiteColor; _minus.accessibilityLabel = @"Remove";
    _minus.layer.shadowOpacity = .25; _minus.layer.shadowRadius = 2; _minus.layer.shadowOffset = CGSizeZero;
    [_minus setImage:[UIImage systemImageNamed:@"minus" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:14 weight:UIImageSymbolWeightBold]] forState:UIControlStateNormal];
    _minus.bounds = CGRectMake(0, 0, 26, 26);
    _grip = [UIView new]; _grip.bounds = CGRectMake(0, 0, 60, 60); _grip.userInteractionEnabled = NO; _grip.hidden = YES;
    CAShapeLayer *s = [CAShapeLayer layer]; s.fillColor = nil; s.strokeColor = [UIColor colorWithWhite:.72 alpha:1].CGColor; s.lineWidth = 12.5; s.lineCap = kCALineCapRound; s.shadowOpacity = .25; s.shadowRadius = 1.5; s.shadowOffset = CGSizeZero; [_grip.layer addSublayer:s];
    [self addSubview:_grip]; [self addSubview:_minus];
    return self;
}
- (void)layoutSubviews { [super layoutSubviews]; CGSize z = self.bounds.size; CGFloat m = MIN(z.width, z.height); _minus.center = CGPointMake(m > 100 ? 9 : 10, m > 100 ? 9 : 10);
    CGFloat edge = MIN(z.width, z.height) - 6, r = edge > 100 ? 30 : MIN(edge / 2, 36), half = r < 33 ? .42 : .38;   // the lower right corner of the view is that of the control
    _grip.center = CGPointMake(z.width - 3 - 30, z.height - 3 - 30);
    [CATransaction begin]; [CATransaction setDisableActions:YES]; ((CAShapeLayer *)_grip.layer.sublayers.firstObject).path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(60 - r, 60 - r) radius:r - 1 startAngle:M_PI_4 - half endAngle:M_PI_4 + half clockwise:YES].CGPath; [CATransaction commit];
}
- (void)setSizes:(BOOL)y { _sizes = y; _grip.hidden = !y; }
- (CGPoint)corner { CGSize z = self.bounds.size; CGFloat m = MIN(z.width, z.height) - 6, r = m > 100 ? 30 : m / 2, in = r * (1 - M_SQRT1_2) - 3; return CGPointMake(CGRectGetMaxX(self.frame) - 3 - in, CGRectGetMaxY(self.frame) - 3 - in); }
@end

@implementation RGEditView {
    NSMutableDictionary<NSString *, RGFrame *> *_frames; UIButton *_add; UIImpactFeedbackGenerator *_soft, *_firm; UISelectionFeedbackGenerator *_tick;
    UIView *_tile; NSString *_name; CGPoint _from; NSArray *_ids; RGCell _base[200], _now[200]; int _n, _k, _x, _y, _turn, _w, _h, _shift, _zone, _wait; BOOL _size, _paging; CGPoint _by; CGFloat _start;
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
            [UIView performWithoutAnimation:^{ [self insertSubview:f belowSubview:self->_add]; f.frame = r; [f layoutIfNeeded]; f.alpha = 0; if (CanSize(t)) f.sizes = YES; }];
            [UIView animateWithDuration:.25 animations:^{ f.alpha = 1; }]; continue;
        }
        f.frame = r; [f layoutIfNeeded]; if (!f.sizes && CanSize(t)) f.sizes = YES;
    }
    for (NSString *n in gone) { UIView *f = _frames[n]; [_frames removeObjectForKey:n]; [UIView animateWithDuration:.2 animations:^{ f.alpha = 0; } completion:^(BOOL y) { [f removeFromSuperview]; }]; }
}
- (UIView *)gripAt:(CGPoint)p {
    for (UIView *t in Tiles()) { RGFrame *f = _frames[Name(t)]; if (f.sizes && hypot(p.x - f.corner.x, p.y - f.corner.y) < 21) return t; }
    return nil;
}
- (UIView *)tileAt:(CGPoint)p { for (UIView *t in Tiles()) if (CGRectContainsPoint([self convertRect:t.frame fromView:t.superview], p)) return t; return nil; }
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
    for (RGFrame *f in _frames.allValues) if (hypot(p.x - (f.frame.origin.x + f.minus.center.x), p.y - (f.frame.origin.y + f.minus.center.y)) < 19) return f.minus;
    UIView *v = [super hitTest:p withEvent:e]; return v == _add ? v : v ? self : nil;
}
- (void)tapped:(UITapGestureRecognizer *)g { if (![self tileAt:[g locationInView:self]]) EndEdit(YES); }

- (int)rows {   // as many as fit above "Add a Control"
    if (RGPageRows()) return sShift + RGPageRows() * Pages();
    RGRect2 a = { { 0, 0 }, { 1, 1 } }, b = { { 0, 1 }, { 1, 1 } }; CGFloat y = [self convertPoint:FrameOf(a).origin fromView:Grid()].y, step = FrameOf(b).origin.y - FrameOf(a).origin.y;
    return step > 10 ? MAX((int)((_add.frame.origin.y + 6 - y + 14) / step), 1) : 1;
}
- (void)drag:(UIPanGestureRecognizer *)g {
    CGPoint at = [g locationInView:self], by = [g translationInView:self];
    if (g.state == UIGestureRecognizerStateBegan) {
        CGPoint start = CGPointMake(at.x - by.x, at.y - by.y); UIView *t = [self gripAt:start]; _size = t != nil; if (!t) t = [self tileAt:start]; NSString *n = t ? Name(t) : nil;
        if (!t && Pages() > 1) { _paging = YES; [RGPager stop]; _start = Outer().contentOffset.y; return; }   // beside the controls: turns the page
        if (!t || RGForCalls(n)) { g.enabled = NO; g.enabled = YES; return; }
        _start = Outer().contentOffset.y; _zone = 0; _wait++;
        Keep(); Forget();
        id p = Provider(); NSDictionary *m = Map(p); _ids = objc_getAssociatedObject(p, &kOrder); _n = (int)_ids.count; _k = -1; if (!m || _n > 200) { g.enabled = NO; g.enabled = YES; return; }
        for (int i = 0; i < _n; i++) { RGRect2 r; [m[_ids[i]] getValue:&r size:sizeof r]; _base[i] = (RGCell){ (int)r.origin.x, (int)r.origin.y, (int)r.size.width, (int)r.size.height }; if ([_ids[i] isEqualToString:n]) { _k = i; sDraggedAt = r; } }
        _shift = sShift;
        if (_k < 0) { g.enabled = NO; g.enabled = YES; return; }
        memcpy(_now, _base, sizeof _now); _x = _base[_k].x; _y = _base[_k].y;
        _tile = t; _name = n; sDragged = n; [t.superview bringSubviewToFront:t]; [self bringSubviewToFront:_frames[n]]; _from = _frames[n].center;
        [_firm impactOccurred]; [_tick prepare]; RGFrame *f = _frames[n];
        _w = _base[_k].w; _h = _base[_k].h;
        if (_size) { sTouched = n; sLive = FrameOf(sDraggedAt).size; sSizing = n; NSArray *all = _frames.allValues; [UIView animateWithDuration:.2 animations:^{ for (RGFrame *o in all) if (o != f) o.alpha = 0; f.minus.alpha = 0; }]; }   // as on iOS 27 only its own handle stays
        else [UIView animateWithDuration:.2 animations:^{ f.minus.alpha = 0; f.alpha = .0; }];
    }
    if (_paging) { [self turn:g by:by.y]; return; }
    if (!_tile) return;
    if (_size) { [self pull:g by:by]; return; }
    if (g.state == UIGestureRecognizerStateBegan || g.state == UIGestureRecognizerStateChanged) {
        _by = by; [self carry]; [self edge:at.y];
        // The cell under its upper left corner, and only once the finger has stayed a moment: else everything runs about.
        RGRect2 a = { { 0, 0 }, { 1, 1 } }, b = { { 1, 1 }, { 1, 1 } }; CGRect o = FrameOf(a), s = FrameOf(b); CGFloat dx = s.origin.x - o.origin.x, dy = s.origin.y - o.origin.y; if (dx < 10 || dy < 10) return;
        int x = _base[_k].x + (int)lround(by.x / dx), y = [self rowAt:dy], rows = MAX([self rows], RGPlaceRows(_base, _n));
        x = MIN(MAX(x, 0), kColumns - _base[_k].w); if (!RGPageRows()) y = MAX(MIN(y, rows - _base[_k].h), _shift);
        if (x == _x && y == _y) return;
        _x = x; _y = y; int mine = ++_turn; __weak RGEditView *me = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ RGEditView *v = me; if (v && v->_turn == mine && v->_tile) [v makeRoom:rows]; });
        return;
    }
    // let go
    _wait++; _zone = 0;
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
- (void)carry {   // under the finger, also while the page turns
    if (!_tile || _size) return;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    CATransform3D m = CATransform3DMakeTranslation(_by.x, _by.y + Outer().contentOffset.y - _start, 0); _tile.layer.sublayerTransform = CATransform3DScale(m, 1.06, 1.06, 1);
    [CATransaction commit];
}
- (void)slid { [self carry]; [self place]; }
- (int)rowAt:(CGFloat)dy {   // the row the control in the finger is at, on the page that is shown
    int r = RGPageRows(), h = _base[_k].h; if (!r) return _base[_k].y + (int)lround(_by.y / dy);
    int first = sNow ? _shift + sNow * r : 0, most = (sNow ? r : r + _shift) - h; UIScrollView *o = Outer();
    CGFloat top = FrameOf(sDraggedAt).origin.y + _by.y + Base(o) + sNow * High() - _start, at = FrameOf((RGRect2){ { 0, (unsigned long long)first }, { 1, 1 } }).origin.y;
    return first + MIN(MAX((int)lround((top - at) / dy), sNow ? 0 : _shift), MAX(most, 0));
}
// Held at the upper or lower end for a moment: the page turns under it.
- (void)edge:(CGFloat)y {
    if (!RGPageRows()) return;
    int z = y < 78 ? -1 : y > _add.frame.origin.y - 8 ? 1 : 0; if (z == _zone) return;
    _zone = z; _wait++; if (z) [self await:.55];
}
- (void)await:(CGFloat)time {
    int mine = ++_wait; __weak RGEditView *me = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(time * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        RGEditView *v = me; if (!v || v != sEdit || v->_wait != mine || !v->_tile || !v->_zone) return;
        int to = sNow + v->_zone; if (to < 0 || to >= Pages()) return;
        [v->_firm impactOccurred]; [RGPager to:to];
        RGRect2 a = { { 0, 0 }, { 1, 1 } }, b = { { 0, 1 }, { 1, 1 } }; CGFloat dy = FrameOf(b).origin.y - FrameOf(a).origin.y; if (dy > 10) { v->_y = [v rowAt:dy]; [v makeRoom:MAX([v rows], RGPlaceRows(v->_base, v->_n))]; }
        [v await:1.1];
    });
}
- (void)turn:(UIPanGestureRecognizer *)g by:(CGFloat)y {
    UIScrollView *o = Outer(); CGFloat least = Base(o), most = least + (Pages() - 1) * High(), at = _start - y;
    if (at < least) at = least - (least - at) * .35; if (at > most) at = most + (at - most) * .35;
    if (g.state == UIGestureRecognizerStateBegan || g.state == UIGestureRecognizerStateChanged) { o.contentOffset = CGPointMake(o.contentOffset.x, at); Moved(); return; }
    _paging = NO; CGPoint to = o.contentOffset; Lets(o, -[g velocityInView:self].y / 1000, &to); [RGPager to:sNow];
}
// The corner goes with the finger, the others make room as soon as it is clear which size it will be: 1 x 1, 2 x 1 or 2 x 2.
- (void)pull:(UIGestureRecognizer *)g by:(CGPoint)by {
    int rows = MAX([self rows] + RGPageRows(), RGPlaceRows(_base, _n)); RGFrame *f = _frames[_name];
    if (g.state == UIGestureRecognizerStateBegan || g.state == UIGestureRecognizerStateChanged) {
        RGRect2 a = { { 0, 0 }, { 1, 1 } }, b = { { 1, 1 }, { 1, 1 } }; CGRect o = FrameOf(a), s = FrameOf(b), was = FrameOf(sDraggedAt); CGFloat dx = s.origin.x - o.origin.x, dy = s.origin.y - o.origin.y, e = o.size.width; if (dx < 10 || dy < 10) return;
        CGFloat (^soft)(CGFloat, CGFloat) = ^CGFloat(CGFloat v, CGFloat most) { return v < e ? e - (e - v) * .12 : v > most ? most + (v - most) * .12 : v; };
        CGFloat w = was.size.width + by.x, h = was.size.height + by.y; sLive = CGSizeMake(soft(w, e + dx), soft(h, e + dy));
        NSArray<NSArray<NSNumber *> *> *sizes = RGBlockSizes(_name); int cw = 0, ch = 0;
        if (sizes) {   // one of the two blocks: whichever of its sizes is the nearest
            CGFloat (^kept)(CGFloat, CGFloat, CGFloat) = ^CGFloat(CGFloat v, CGFloat least, CGFloat most) { return v < least ? least - (least - v) * .12 : v > most ? most + (v - most) * .12 : v; };
            NSArray<NSNumber *> *big = sizes.lastObject; sLive = CGSizeMake(kept(w, e + dx, e + (big[0].intValue - 1) * dx), kept(h, e + dy, e + (big[1].intValue - 1) * dy)); CGFloat near = 1e9;
            for (NSArray<NSNumber *> *z in sizes) { CGFloat d = hypot(e + (z[0].intValue - 1) * dx - w, e + (z[1].intValue - 1) * dy - h); if (d < near) { near = d; cw = z[0].intValue; ch = z[1].intValue; } }
        }
        UIView *t = _tile; [UIView performWithoutAnimation:^{ t.frame = (CGRect){ was.origin, sLive }; LayInside(sSizing); f.frame = CGRectInset([self convertRect:t.frame fromView:t.superview], -3, -3); [f layoutIfNeeded]; }];
        BOOL last = _base[_k].x + 2 > kColumns;   // there the finger has no room to the right
        int tall = h > e + dy * .5 ? 2 : 1, wide = tall == 2 || w > e + dx * (last ? .25 : .5) ? 2 : 1; if (cw) { wide = cw; tall = ch; }
        if (wide == _w && tall == _h) return;
        _w = wide; _h = tall; int mine = ++_turn; __weak RGEditView *me = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ RGEditView *v = me; if (v && v->_turn == mine && v->_tile) [v makeRoom:rows]; });
        return;
    }
    _turn++; [self makeRoom:rows]; [self write]; _tile = nil; _name = nil; _size = NO; sDragged = nil; sSizing = nil;
    [_soft impactOccurred]; Settle(YES); Store();
    NSArray *all = _frames.allValues; [UIView animateWithDuration:.25 delay:.15 options:UIViewAnimationOptionAllowUserInteraction animations:^{ for (RGFrame *o in all) { o.alpha = 1; o.minus.alpha = 1; } } completion:nil];
}
- (void)makeRoom:(int)rows {
    RGCell c[200]; memcpy(c, _base, sizeof c); c[_k].w = _w; c[_k].h = _h;
    RGCell a[200]; int m = 0, k = 0;   // without Mic Mode and Video Effects: nothing goes beside them, and they stay
    for (int i = 0; i < _n; i++) if (!RGForCalls(_ids[i])) { if (i == _k) k = m; a[m] = c[i]; a[m++].y -= _shift; }
    if (!RGPlaceMove(a, m, k, _x, _y - _shift, kColumns, rows - _shift) && !(!RGPageRows() && _size && RGBlockSizes(_name) && RGPlaceMove(a, m, k, _x, _y - _shift, kColumns, rows - _shift + 8))) return;   // no room: all stay as they are. A block may push others down out of sight: one scrolls to them
    m = 0; for (int i = 0; i < _n; i++) if (!RGForCalls(_ids[i])) { c[i] = a[m++]; c[i].y += _shift; }
    if (!memcmp(c, _now, _n * sizeof *c)) return;
    memcpy(_now, c, sizeof _now); [self write]; [_tick selectionChanged]; [_tick prepare];
    Settle(YES);
}
- (void)write {
    if (_size) { if (_now[_k].w * _now[_k].h > (RGBlockSizes(_ids[_k]) ? 4 : 1)) sSizes[_ids[_k]] = @[ @(_now[_k].w), @(_now[_k].h) ]; else [sSizes removeObjectForKey:_ids[_k]]; }
    for (int i = 0; i < _n; i++) if (!RGForCalls(_ids[i])) sPlaces[_ids[i]] = @[ @(_now[i].x), @(MAX(_now[i].y - _shift, 0)) ]; Forget(); }

- (void)remove:(UIButton *)b {
    RGFrame *f = (RGFrame *)b.superview; NSString *n = f.ident; if (!n || _tile) return;
    [_soft impactOccurred]; Keep(); [sPlaces removeObjectForKey:n]; [sSizes removeObjectForKey:n]; Forget();
    UIView *t = nil; for (UIView *v in Tiles()) if ([Name(v) isEqualToString:n]) t = v;
    self.userInteractionEnabled = NO;
    [UIView animateWithDuration:.2 animations:^{ t.alpha = 0; f.alpha = 0; } completion:^(BOOL y) {
        TRY({
            id s = Settings(); NSArray *on = Ask(s, @"orderedUserEnabledModuleIdentifiers"); SEL set = NSSelectorFromString(@"setAndSaveOrderedUserEnabledModuleIdentifiers:");
            if ([sCopies containsObject:n]) { [sCopies removeObject:n]; RGRebuildModules(); [sMade removeObjectForKey:n]; }
            else if ([on containsObject:n] && [s respondsToSelector:set]) { NSMutableArray *l = on.mutableCopy; [l removeObject:n]; ((void (*)(id, SEL, id))objc_msgSend)(s, set, l); }   // Settings knows it too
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
// The first free place on the page that is shown. None there: the first one anywhere.
- (void)here:(NSString *)ident {
    int r = RGPageRows(), w = Several(ident) && RGTileOnly(ident) < 0 ? 2 : 1; if (!r) return;
    BOOL full[64][4] = { { NO } }; int first = sNow * r; if (first + r > 64) return;
    NSDictionary *m = Map(Provider()); if (!m) return;
    for (NSString *n in m) {
        RGRect2 q; [m[n] getValue:&q size:sizeof q]; if (RGForCalls(n)) continue; int y0 = (int)q.origin.y - sShift;
        for (int y = y0; y < y0 + (int)q.size.height; y++) for (int x = (int)q.origin.x; x < (int)(q.origin.x + q.size.width); x++) if (y >= 0 && y < 64 && x >= 0 && x < 4) full[y][x] = YES;
    }
    for (int y = first; y + w <= first + r; y++) for (int x = 0; x + w <= 4; x++) {
        BOOL no = NO; for (int i = 0; i < w; i++) for (int j = 0; j < w; j++) if (full[y + i][x + j]) no = YES;
        if (!no) { sPlaces[ident] = @[ @(x), @(y) ]; Forget(); return; }
    }
}
- (void)take:(RGControl *)c {
    NSString *ident = c.ident; __weak RGEditView *me = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ NSValue *v = me && me == sEdit ? Map(Provider())[ident] : nil; RGRect2 r; if (!v || !RGPageRows()) return; [v getValue:&r size:sizeof r]; if (PageOf(r.origin.y) != sNow) [RGPager to:PageOf(r.origin.y)]; });   // to where it went
    [_soft impactOccurred]; Keep(); [sPlaces removeObjectForKey:c.ident]; [sSizes removeObjectForKey:c.ident]; Forget(); [self here:c.ident];
    TRY({
        if (![BaseOf(c.ident) isEqual:c.ident]) {
            [sCopies addObject:c.ident]; RGRebuildModules();
            if (!sMade[c.ident]) { [sCopies removeObject:c.ident]; [sPlaces removeObjectForKey:c.ident]; [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeError]; }   // the report tells why
        }
        else if ([sHidden containsObject:c.ident]) { [sHidden removeObject:c.ident]; RGRebuildModules(); }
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

static void Tidy(void) {   // pages with nothing on them go
    int r = RGPageRows(); if (!r || !sPlaces.count) return;
    NSArray *ids = objc_getAssociatedObject(Provider(), &kOrder); NSDictionary *m = Map(Provider()); RGCell c[200]; NSMutableArray *names = [NSMutableArray new]; int n = 0;
    for (NSString *i in ids) if (m[i] && !RGForCalls(i) && n < 200) { RGRect2 q; [m[i] getValue:&q size:sizeof q]; c[n++] = (RGCell){ (int)q.origin.x, (int)q.origin.y - sShift, (int)q.size.width, (int)q.size.height }; [names addObject:i]; }
    if (!n) return;
    int on = 0; for (int p = 0; p < sNow; p++) for (int i = 0; i < n; i++) if (c[i].y / r == p) { on++; break; }
    int all = RGPlaceTidy(c, n); for (int i = 0; i < n; i++) sPlaces[names[i]] = @[ @(c[i].x), @(MAX(c[i].y, 0)) ];
    sNow = MIN(on, all - 1); Forget();
}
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
        [RGPager stop]; if (RGPageRows()) { sExtra = 1; Fit(); UIScrollView *o = Outer(); o.contentOffset = CGPointMake(o.contentOffset.x, Base(o) + sNow * High()); }
        [sSlots removeFromSuperview]; sSlots = [[UIView alloc] initWithFrame:g.frame]; sSlots.bounds = (CGRect){ g.bounds.origin, g.frame.size }; sSlots.userInteractionEnabled = NO; sSlots.alpha = 0; sClips = g.clipsToBounds; g.clipsToBounds = NO; [g.superview insertSubview:sSlots belowSubview:g];
        sTop = g.frame.origin.y; __block int rows = 1; [UIView performWithoutAnimation:^{ Lift(YES); rows = MIN(MAX([e rows], 1), 14); Lift(NO); }];
        if (RGPageRows()) { sDrawn = 0; Slots(); Signs(); if (sSigns) [v bringSubviewToFront:sSigns]; }
        else for (int i = 0; i < rows * kColumns; i++) {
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
    RGEditView *e = sEdit; if (!e) return; if (sPlaces.count) Keep(); sEdit = nil; sDragged = nil; int was = sNow; sExtra = 0; Tidy(); if (RGPageRows()) [RGPager stop]; if (sSizing) { sSizing = nil; [Grid() setNeedsLayout]; LayInside(sTouched); } sTouched = nil; sEnded = CACurrentMediaTime(); UIView *slots = sSlots; sSlots = nil; UIScrollView *g = Grid();
    CloseAdd(); Store(); e.userInteractionEnabled = NO; sLifted = NO;
    for (UIView *t in Tiles()) { t.layer.sublayerTransform = CATransform3DIdentity; if (t.alpha < 1) t.alpha = 1; }
    void (^go)(void) = ^{ Around(1); if (g) { Lift(NO); if (RGPageRows()) { UIScrollView *o = Outer(); if (was != sNow) { [g setNeedsLayout]; [g layoutIfNeeded]; } o.contentOffset = CGPointMake(o.contentOffset.x, Base(o) + sNow * High()); } [e place]; } slots.transform = CGAffineTransformIdentity; slots.alpha = 0; e.alpha = 0; };
    void (^end)(BOOL) = ^(BOOL f) { if (!sEdit) { g.clipsToBounds = sClips; if (RGPageRows()) TRY({ [g setNeedsLayout]; Fit(); Signs(); }); } [e removeFromSuperview]; [slots removeFromSuperview]; };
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

static int sAsking; static BOOL sFitting;
static CGSize Taller(UIView *v, CGSize z) { if (!sAsking && v == Grid() && Pages() > 1) z.height = MAX(z.height, Tall()); return z; }
%group Paged
%hook CCUILayoutView
- (CGRect)frameForLayoutRect:(RGRect2)r {
    CGRect f = %orig; int rows = (UIView *)self == Grid() ? RGPageRows() : 0, p = rows ? PageOf(r.origin.y) : 0;
    if (p) f.origin.y += p * High() - (sShift + p * rows) * RGBlockStep();
    return f;
}
%end
%hook CCUIScrollView
- (void)setContentSize:(CGSize)z { if ((UIView *)self == Outer()) { sWished = z; if (Pages() > 1) z.height = Full((UIScrollView *)self); } %orig(z); }
%end
%hook CCUIModularControlCenterOverlayViewController
- (void)viewWillLayoutSubviews { %orig; TRY(RGPageLaid((UIViewController *)self)); }
- (void)scrollViewDidScroll:(UIScrollView *)s { %orig; if (s == Outer()) TRY([sSigns light]); }
- (BOOL)_scrollPanGestureRecognizerShouldBegin:(id)g { return RGPageTakes(g, YES) ? YES : %orig; }
- (void)moduleCollectionViewController:(id)c willOpenExpandedModule:(id)m { %orig; RGPageOpened(YES); }
- (void)moduleCollectionViewController:(id)c willCloseExpandedModule:(id)m { %orig; RGPageOpened(NO); }
%end
%end
// To iOS's settings a copy is the first one; in their order it comes last. Where it really is, is decided by Map().
%group Copies
%hook CCUIModuleSettingsManager
- (id)moduleSettingsForModuleIdentifier:(NSString *)n prototypeSize:(RGSize2)z {
    if (RGTileOnly(n) >= 0) {
        Class c = NSClassFromString(@"CCUIModuleSettings"); SEL s = NSSelectorFromString(@"initWithPortraitLayoutSize:landscapeLayoutSize:"); RGSize2 one = { 1, 1 };
        if ([c instancesRespondToSelector:s]) return ((id (*)(id, SEL, RGSize2, RGSize2))objc_msgSend)([c alloc], s, one, one);
    }
    return %orig(BaseOf(n), z);
}
- (id)sortModuleIdentifiers:(id)all forInterfaceOrientation:(long long)o {
    id sorted = %orig; if (!sCopies.count || ![sorted isKindOfClass:NSArray.class] || ![all conformsToProtocol:@protocol(NSFastEnumeration)]) return sorted;
    NSMutableArray *k = [sorted mutableCopy]; for (NSString *n in sCopies) { BOOL asked = NO; for (id i in all) if ([i isEqual:n]) asked = YES; if (asked && ![k containsObject:n]) [k addObject:n]; }
    return k;
}
%end
%end
static void AddLetGo(void) {   // before iOS makes Control Center: a scroll view asks only once what its delegate can do
    Class c = NSClassFromString(@"CCUIModularControlCenterOverlayViewController"); SEL s = @selector(scrollViewWillEndDragging:withVelocity:targetContentOffset:); Method m = class_getInstanceMethod(c, s);
    void (*was)(id, SEL, id, CGPoint, CGPoint *) = m ? (void *)method_getImplementation(m) : NULL;
    IMP now = imp_implementationWithBlock(^(id me, UIScrollView *o, CGPoint v, CGPoint *to) { if (was) was(me, s, o, v, to); if (o == Outer() && Pages() > 1) TRY(Lets(o, v.y, to)); });
    if (!class_addMethod(c, s, now, m ? method_getTypeEncoding(m) : "v@:@{CGPoint=dd}^{CGPoint=dd}")) method_setImplementation(m, now);
}

%group Edit
%hook CCUIModuleCollectionView
- (void)setFrame:(CGRect)f { %orig(Lifted((UIView *)self, f)); }
- (CGSize)sizeThatFits:(CGSize)s { sAsking++; CGSize z = %orig; sAsking--; return Taller((UIView *)self, z); }
- (CGSize)intrinsicContentSize { sAsking++; CGSize z = %orig; sAsking--; return Taller((UIView *)self, z); }
- (void)layoutSubviews {
    %orig; if ((UIView *)self == Grid() && !sFitting) { sFitting = YES; TRY({ Fit(); Signs(); }); sFitting = NO; }
    if (!sSizing || (UIView *)self != Grid()) return;
    for (UIView *t in Tiles()) if ([Name(t) isEqualToString:sSizing]) t.frame = (CGRect){ FrameOf(sDraggedAt).origin, sLive };   // the finger has it
}
%end
%hook CCUIModuleCollectionViewController
- (CGRect)compactModeFrameForContentModuleContainerViewController:(id)v { CGRect r = %orig; if (sSizing && [Ask(v, @"moduleIdentifier") isEqual:sSizing]) r.size = sLive; return r; }
%end
%hook CCUIButtonModuleView
- (void)layoutSubviews { %orig; TRY(Write((UIControl *)self)); }
- (void)setSelected:(BOOL)on { %orig; TRY(Write((UIControl *)self)); }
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

NSString *RGEditNote(void) { return [NSString stringWithFormat:@"control places %@, hidden %@, sizes %@, first rect %@, copies %@ last %@, error %@", sPlaces ? [[sPlaces description] stringByReplacingOccurrencesOfString:@"\n" withString:@""] : @"-", [sHidden.array componentsJoinedByString:@" "], sSizes ? [[sSizes description] stringByReplacingOccurrencesOfString:@"\n" withString:@""] : @"-", Grid() ? NSStringFromCGRect(FrameOf((RGRect2){ { 0, 0 }, { 1, 1 } })) : @"-", [sCopies.array componentsJoinedByString:@" "], sMadeNote, sFailed ?: @"-"]; }

void RGStartEditor(void) {
    if (!RG.controlCenter) return;
    NSDictionary *need = @{ @"CCUIControlCenterPositionProvider" : @[ @"regenerateRectsWithOrderedIdentifiers:orderedSizes:", @"layoutRectForIdentifier:", @"layoutSize" ], @"CCUILayoutView" : @[ @"frameForLayoutRect:", @"subviewsToLayout" ], @"CCUIContentModuleContainerView" : @[ @"moduleIdentifier" ], @"CCUIModuleCollectionView" : @[ @"setFrame:", @"layoutSubviews" ], @"CCUIModuleCollectionViewController" : @[ @"compactModeFrameForContentModuleContainerViewController:" ], @"CCUIButtonModuleView" : @[ @"layoutSubviews", @"setSelected:" ] };
    for (NSString *n in need) for (NSString *s in need[n]) if (!class_getInstanceMethod(NSClassFromString(n), NSSelectorFromString(s))) return;
    Method m = class_getInstanceMethod(NSClassFromString(@"CCUIControlCenterPositionProvider"), @selector(layoutRectForIdentifier:)); char *t = method_copyReturnType(m); NSUInteger size = 0; NSGetSizeAndAlignment(t, &size, NULL); free(t);
    if (size != sizeof(RGRect2)) return;   // another iOS, another grid
    Load(); %init(Edit);
    BOOL all = YES; NSDictionary *more = @{ @"CCUIScrollView" : @[ @"setContentSize:" ], @"CCUIModularControlCenterOverlayViewController" : @[ @"viewWillLayoutSubviews", @"scrollViewDidScroll:", @"_scrollPanGestureRecognizerShouldBegin:", @"moduleCollectionViewController:willOpenExpandedModule:", @"moduleCollectionViewController:willCloseExpandedModule:" ] };
    for (NSString *n in more) for (NSString *s in more[n]) if (!class_getInstanceMethod(NSClassFromString(n), NSSelectorFromString(s))) all = NO;
    Class set = NSClassFromString(@"CCUIModuleSettingsManager");
    if (class_getInstanceMethod(set, NSSelectorFromString(@"moduleSettingsForModuleIdentifier:prototypeSize:")) && class_getInstanceMethod(set, NSSelectorFromString(@"sortModuleIdentifiers:forInterfaceOrientation:"))) { %init(Copies); sCopying = YES; }
    if (all) { sPaged = YES; AddLetGo(); %init(Paged); }
    static int token; notify_register_dispatch("com.stefanncm.reglass.ccreset", &token, dispatch_get_main_queue(), ^(int x) { TRY({ EndEdit(NO); Load(); Forget(); RGRebuildModules(); [Grid() setNeedsLayout]; }); });
}
