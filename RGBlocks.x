// Control Center as large as on iOS 27, and its two blocks: Wi-Fi & co. in three sizes, music in four.
//
// iOS's own buttons, sliders and labels stay and do all the work. Only where they are, and what glass is behind them, is decided here.
// All measures: iPhone 16 Pro Max and SE on iOS 27, as parts of one control's width.
#import "RGShared.h"
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <spawn.h>
#import <sys/wait.h>
#import <dlfcn.h>

static NSString *sFailed;
#define TRY(...) @try { __VA_ARGS__; } @catch (NSException *e) { sFailed = [NSString stringWithFormat:@"%@ %@", e.name, e.reason]; }

static id Ask(id o, NSString *getter) { SEL s = NSSelectorFromString(getter); return [o respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(o, s) : nil; }
static BOOL Yes(id o, NSString *getter) { SEL s = NSSelectorFromString(getter); return [o respondsToSelector:s] && ((BOOL (*)(id, SEL))objc_msgSend)(o, s); }
static void SetYes(id o, NSString *setter, BOOL y) { SEL s = NSSelectorFromString(setter); if ([o respondsToSelector:s]) ((void (*)(id, SEL, BOOL))objc_msgSend)(o, s, y); }
static BOOL On(void) { return RG.enabled && RG.controlCenter; }

// Puts `code` around a method, also where only a superclass (or nobody) has it. was: what was there, or NULL.
static BOOL Around(Class c, NSString *name, const char *types, id (^make)(IMP was)) {
    SEL s = NSSelectorFromString(name); if (!c) return NO;
    Method m = class_getInstanceMethod(c, s); BOOL own = m && m != class_getInstanceMethod(class_getSuperclass(c), s);
    IMP was = m ? class_getMethodImplementation(c, s) : NULL, now = imp_implementationWithBlock(make(was));
    if (own) { method_setImplementation(m, now); return YES; }
    return class_addMethod(c, s, now, m ? method_getTypeEncoding(m) : types);
}

// ------------------------------------------------------------------- size ---

// 46 points are free on both sides on every iPhone with iOS 27. iOS 17 leaves 30.
static CGFloat sEdge, sGap;   // one control and the space between two
static CGFloat Wide(void) { CGSize z = UIScreen.mainScreen.bounds.size; return MIN(z.width, z.height) - 92; }
static CGFloat Number(id o, NSString *getter) { SEL s = NSSelectorFromString(getter); return [o respondsToSelector:s] ? ((double (*)(id, SEL))objc_msgSend)(o, s) : 0; }
static void Give(id o, NSString *setter, double v) { SEL s = NSSelectorFromString(setter); if ([o respondsToSelector:s]) ((void (*)(id, SEL, double))objc_msgSend)(o, s, v); }
static id Smaller(id options) {   // can be asked twice for the same: it doesn't get smaller again
    CGFloat e = Number(options, @"itemEdgeSize"), g = Number(options, @"itemSpacing"), all = 4 * e + 3 * g, want = Wide(), px = UIScreen.mainScreen.scale;
    if (e < 40 || g < 4) return options;
    if (all < want + 1.5 || want / all < .8) { sEdge = e; sGap = g; return options; }
    id o = [options mutableCopy]; if (![o respondsToSelector:NSSelectorFromString(@"setItemEdgeSize:")]) { sEdge = e; sGap = g; return options; }
    CGFloat e2 = round(e * want / all * px) / px, g2 = (want - 4 * e2) / 3;
    Give(o, @"setItemEdgeSize:", e2); Give(o, @"setItemSpacing:", g2);
    if (fabs(Number(o, @"itemEdgeSize") - e2) > .01) { sEdge = e; sGap = g; return options; }
    sEdge = e2; sGap = g2; return o;
}
static CGFloat Step(void) { return sEdge + sGap; }
CGFloat RGBlockSide(void) { return sEdge > 0 && fabs(4 * sEdge + 3 * sGap - Wide()) < 1.5 ? 46 : 0; }
CGFloat RGBlockStep(void) { return RGBlockSide() > 0 ? Step() : 0; }
static CGFloat Cells(int n) { return n * sEdge + (n - 1) * sGap; }

static const CGFloat kBeside = 46;
static BOOL Upright(void) { CGSize z = UIScreen.mainScreen.bounds.size; return z.width < z.height; }
static UIEdgeInsets Sides(UIEdgeInsets i, CGFloat to, BOOL set) { if (On() && sEdge && RGBlockSide() > 0 && Upright() && fabs(i.left - i.right) < 1 && (!set || (i.left > 8 && i.left < 80))) { i.left = set ? to : i.left + to; i.right = set ? to : i.right + to; } return i; }
static __weak UIView *sGrid;
static void Margins(UIView *grid) {   // also when iOS sets them where it can't be seen
    SEL has = NSSelectorFromString(@"edgeInsets"), set = NSSelectorFromString(@"setEdgeInsets:"); if (![grid respondsToSelector:has] || ![grid respondsToSelector:set]) return;
    sGrid = grid; UIEdgeInsets i = ((UIEdgeInsets (*)(id, SEL))objc_msgSend)(grid, has), n = Sides(i, kBeside, YES); if (fabs(i.left - n.left) > .1) ((void (*)(id, SEL, UIEdgeInsets))objc_msgSend)(grid, set, n);
}

%group Size
%hook CCUIModuleCollectionView
- (void)didMoveToWindow { %orig; TRY(Margins((UIView *)self)); }
%end
%hook CCUIModuleCollectionViewController
- (id)_currentLayoutOptions { id o = %orig; if (On()) TRY(o = Smaller(o)); return o; }
%end
%hook CCUILayoutView
- (id)initWithFrame:(CGRect)f layoutOptions:(id)o { if (On()) TRY(o = Smaller(o)); id me = %orig(f, o); TRY(Margins(me)); return me; }
// The area is as wide as the controls and these margins together. With iOS's 30 it became smaller with them and stood at the left (0.3.33).
- (void)setEdgeInsets:(UIEdgeInsets)i { %orig(Sides(i, kBeside, YES)); }
%end
%end

// --------------------------------------------------------------- which one ---

static BOOL IsLinks(NSString *n) { return [n hasSuffix:@"ConnectivityModule"]; }
static BOOL IsMusic(NSString *n) { return [n hasSuffix:@"controlcenter.nowplaying"]; }
NSArray<NSArray<NSNumber *> *> *RGBlockSizes(NSString *n) {
    if (!sEdge || RGTileOnly(n) >= 0) return nil;   // a single button has the sizes of the ordinary ones
    if (IsLinks(n)) return @[ @[ @2, @2 ], @[ @4, @4 ], @[ @4, @7 ] ];
    if (IsMusic(n)) return @[ @[ @2, @2 ], @[ @4, @2 ], @[ @4, @4 ], @[ @4, @6 ] ];
    return nil;
}
static UIViewController *Container(UIView *v) {
    for (UIResponder *r = v; r; r = r.nextResponder) if ([NSStringFromClass(r.class) isEqualToString:@"CCUIContentModuleContainerViewController"]) return (UIViewController *)r;
    return nil;
}
// The corners of a tile that is one of the two blocks. -1: not one of them, or iOS's own shape.
CGFloat RGBlockRadius(UIView *tile) {
    if (!sEdge) return -1;
    UIViewController *c = Container(tile); NSString *n = Ask(c, @"moduleIdentifier");
    if (IsLinks(n)) return sEdge * .415;
    return IsMusic(n) && !Yes(c, @"isExpanded") ? sEdge * .415 : -1;
}

// ------------------------------------------------------------------- VPN ---

// SpringBoard may not start one. A small tool of ours may: it uses the one that is chosen in Settings.
typedef NS_ENUM(int, RGVPN) { RGVPNNone = 0, RGVPNOff = 1, RGVPNConnecting = 2, RGVPNOn = 3, RGVPNAgain = 4, RGVPNEnding = 5 };
static int sVPN = -1; static NSString *sVPNNote = @"-";
static void Changed(void);
static BOOL sNoNet;   // airplane mode without Wi-Fi: there is nothing a VPN could run over
static NSString *Tool(void) {
    Dl_info me; if (!dladdr((void *)Tool, &me) || !me.dli_fname) return nil;
    for (NSString *start in @[ @(me.dli_fname), [@(me.dli_fname) stringByResolvingSymlinksInPath] ])
        for (NSString *d = start.stringByDeletingLastPathComponent; d.length > 1; d = d.stringByDeletingLastPathComponent) {
            NSString *p = [d stringByAppendingPathComponent:@"usr/libexec/reglass-vpn"];
            if (access(p.fileSystemRepresentation, X_OK) == 0) return p;
        }
    return nil;
}
static void VPN(NSString *what, void (^then)(int state)) {   // what: status, start or stop. The tool says 100 + the state
    static dispatch_queue_t q; if (!q) q = dispatch_queue_create("com.stefanncm.reglass.vpn", DISPATCH_QUEUE_SERIAL);
    NSString *p = Tool(); if (!p) { sVPNNote = @"tool missing"; then(-1); return; }
    dispatch_async(q, ^{
        // It is read from what the tool writes: its exit code can be lost, iOS asks for those of all its children.
        extern char **environ; pid_t pid = 0; const char *path = p.fileSystemRepresentation; char *args[] = { (char *)path, (char *)what.UTF8String, NULL }; int ends[2], code = -1; char said[16] = {0};
        if (!pipe(ends)) {
            posix_spawn_file_actions_t f; posix_spawn_file_actions_init(&f); posix_spawn_file_actions_adddup2(&f, ends[1], 1); posix_spawn_file_actions_addclose(&f, ends[0]);
            int e = posix_spawn(&pid, path, &f, NULL, args, environ); posix_spawn_file_actions_destroy(&f); close(ends[1]); if (e) code = 1000 + e;
            else { size_t n = 0; ssize_t k; while (n < sizeof said - 1 && ((k = read(ends[0], said + n, sizeof said - 1 - n)) > 0 || (k < 0 && errno == EINTR))) if (k > 0) n += k; code = n ? atoi(said) : -2; int st; while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {} }
            close(ends[0]);
        }
        dispatch_async(dispatch_get_main_queue(), ^{ sVPNNote = [NSString stringWithFormat:@"%@ -> %d", what, code]; then(code >= 100 && code <= 105 ? code - 100 : -1); });
    });
}
static int sAsked;
static void LookAtVPN(int times, int turn) {
    VPN(@"status", ^(int state) {
        if (turn != sAsked) return;
        if (state >= 0 && state != sVPN) { sVPN = state; Changed(); }
        int more = state == RGVPNConnecting || state == RGVPNAgain || state == RGVPNEnding ? MAX(times, 1) : times;   // on its way: until it is there
        if (more > 0) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (turn == sAsked) LookAtVPN(more - 1, turn); });
    });
}
static void TapVPN(void) {
    BOOL off = sVPN == RGVPNOn || sVPN == RGVPNConnecting || sVPN == RGVPNAgain;
    if (sVPN <= RGVPNNone || sNoNet) { [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeWarning]; LookAtVPN(0, ++sAsked); return; }   // none is set up, or there is no connection
    int turn = ++sAsked; sVPN = off ? RGVPNEnding : RGVPNConnecting; Changed();
    VPN(off ? @"stop" : @"start", ^(int state) {
        if (turn != sAsked) return;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (turn == sAsked) LookAtVPN(24, turn); });
    });
}

// ----------------------------------------------------------- Wi-Fi & co. ---

typedef NS_ENUM(int, RGLink) { RGAir, RGWifi, RGDrop, RGCell, RGBlue, RGSpot, RGVpn, RGLinkCount };

@interface RGHit : UIControl
@property (nonatomic) CGPoint tapPoint;
@end
@implementation RGHit
- (void)setHighlighted:(BOOL)h { [super setHighlighted:h]; [UIView animateWithDuration:h ? .08 : .3 delay:0 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{ self.backgroundColor = [UIColor colorWithWhite:1 alpha:h ? .12 : 0]; } completion:nil]; }
- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event { self.tapPoint = [touch locationInView:self]; [super endTrackingWithTouch:touch withEvent:event]; }
@end

// ---- AirDrop: what is picked in its menu. On 17.3.1 the menu closes and nothing has changed (0.3.35). So it is looked at a moment later,
// with a connection of our own to the same setting, and set there if iOS has not done it.
static __weak NSArray *sDropMenu; static __weak UIViewController *sDropHost; static NSArray<NSString *> *sDropNames; static NSString *sLinkNote = @"-";
static id Drop(void) { static id one; if (!one) one = [NSClassFromString(@"SFAirDropDiscoveryController") new]; return one; }
static long long DropMode(void) { id d = Drop(); SEL s = NSSelectorFromString(@"discoverableMode"); return [d respondsToSelector:s] ? ((long long (*)(id, SEL))objc_msgSend)(d, s) : -1; }
static BOOL sDropPicked;
static id IvarObject(id object, const char *name) {
    Ivar ivar = object ? class_getInstanceVariable(object_getClass(object), name) : NULL;
    return ivar ? object_getIvar(object, ivar) : nil;
}
static void PickedDrop(NSUInteger k) {   // 0 receiving off, 1 contacts only, 2 everyone: the order of the menu
    long long before = DropMode(); if (before < 0) { sLinkNote = @"airdrop: no controller"; return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ TRY({
        long long after = DropMode(); BOOL ours = after != (long long)k; SEL s = NSSelectorFromString(@"setDiscoverableMode:");
        if (ours && [Drop() respondsToSelector:s]) ((void (*)(id, SEL, long long))objc_msgSend)(Drop(), s, (long long)k);
        sDropPicked = YES;
        for (NSNumber *t in @[ @.1, @.6, @1.5 ]) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ sLinkNote = [NSString stringWithFormat:@"airdrop: picked %d, was %lld, iOS made it %lld, now %lld", (int)k, before, after, DropMode()]; Changed(); });
    }); });
}

@interface RGLinks : NSObject
@property (nonatomic, weak) UIViewController *of;
@property (nonatomic) int only;   // shows just this button; -1: all of them
- (void)lay; - (void)write;
@end
static NSHashTable<RGLinks *> *sLinks;
static void Changed(void) { for (RGLinks *l in sLinks.allObjects) TRY([l write]); }

static UIView *Glass(void) {
    Class c = NSClassFromString(@"CCUIControlCenterMaterialView"), m = NSClassFromString(@"MTMaterialView"); UIView *v = nil;
    for (Class k in @[ m ?: UIView.class, c ?: UIView.class ]) if (!v) v = Ask(k, @"controlCenterModuleBackgroundMaterial");
    if (!v) v = Ask(c, @"_moduleBackgroundMaterialView");
    if (![v isKindOfClass:UIView.class]) { v = [UIView new]; v.backgroundColor = [UIColor colorWithWhite:.5 alpha:.3]; }
    v.accessibilityIdentifier = @"reglass.tile"; v.userInteractionEnabled = NO; v.clipsToBounds = YES; return v;
}
static void Corners(UIView *v, CGFloat r) {
    SEL s = NSSelectorFromString(@"_setContinuousCornerRadius:");
    if (fabs(v.layer.cornerRadius - r) < .1) return;
    if ([v respondsToSelector:s]) ((void (*)(id, SEL, double))objc_msgSend)(v, s, r); else { v.layer.cornerRadius = r; v.layer.cornerCurve = kCACornerCurveContinuous; }
}

@interface RGLinks ()
- (void)layOne:(CGSize)z in:(UIView *)box;
@end
@implementation RGLinks { UIView *_glass[RGLinkCount]; RGHit *_hit[RGLinkCount], *_corner; UILabel *_title[RGLinkCount], *_state[RGLinkCount]; UIView *_vpn; int _cell, _net; }

- (UIScrollView *)box { for (UIView *v in self.of.view.subviews) if ([v isKindOfClass:UIScrollView.class]) return (UIScrollView *)v; return nil; }
- (UIViewController *)controller:(int)i {
    static NSArray *names; if (!names) names = @[ @"Airplane", @"Wifi", @"AirDrop", @"Cellular", @"Bluetooth", @"Hotspot" ];
    if (i >= RGVpn) return nil;
    for (UIViewController *c in self.of.childViewControllers) if ([NSStringFromClass(c.class) rangeOfString:names[i] options:NSCaseInsensitiveSearch].length) return c;
    return nil;
}
- (UIView *)button:(int)i { return i == RGVpn ? _vpn : [self controller:i].viewIfLoaded; }
static UIControl *Round(UIView *button) { UIView *v = Ask(button, @"buttonView"); return [v isKindOfClass:UIControl.class] ? (UIControl *)v : nil; }

- (void)makeIn:(UIScrollView *)box {
    if (_glass[0]) return;
    for (int i = RGLinkCount - 1; i >= 0; i--) {
        _title[i] = [UILabel new]; _title[i].font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold]; _title[i].textColor = UIColor.whiteColor; _title[i].numberOfLines = 2;
        _state[i] = [UILabel new]; _state[i].font = [UIFont systemFontOfSize:13]; _state[i].textColor = [UIColor colorWithWhite:1 alpha:.62]; _state[i].adjustsFontSizeToFitWidth = YES; _state[i].minimumScaleFactor = .85;
        _hit[i] = [RGHit new]; _hit[i].tag = i; _hit[i].clipsToBounds = YES; _hit[i].isAccessibilityElement = NO; [_hit[i] addTarget:self action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside];
        _title[i].alpha = _state[i].alpha = 0;
        [box insertSubview:_state[i] atIndex:0]; [box insertSubview:_title[i] atIndex:0]; [box insertSubview:_hit[i] atIndex:0];
    }
    for (int i = RGLinkCount - 1; i >= 0; i--) { _glass[i] = Glass(); _glass[i].alpha = 0; [box insertSubview:_glass[i] atIndex:0]; }
    _corner = [RGHit new]; _corner.clipsToBounds = YES; _corner.accessibilityLabel = @"Cellular Data, Bluetooth, Personal Hotspot, VPN"; [_corner addTarget:self action:@selector(open) forControlEvents:UIControlEventTouchUpInside]; [box addSubview:_corner];
}
// The seventh button is one of iOS's kind too, dressed like the one for Wi-Fi.
- (void)makeVPN:(UIScrollView *)box {
    if (_vpn) return;
    UIView *like = [self button:RGWifi] ?: [self button:RGBlue]; Class c = NSClassFromString(@"CCUILabeledRoundButton"); SEL make = NSSelectorFromString(@"initWithGlyphImage:highlightColor:useLightStyle:");
    if (!like || ![c instancesRespondToSelector:make]) return;
    UIImage *i = nil; UIImageSymbolConfiguration *z = [UIImageSymbolConfiguration configurationWithPointSize:22 weight:UIImageSymbolWeightMedium];
    for (NSString *n in @[ @"network.connected.to.line.below", @"network" ]) if (!i) i = [UIImage systemImageNamed:n withConfiguration:z];
    UIColor *on = Ask(like, @"highlightColor") ?: UIColor.systemBlueColor;
    _vpn = ((id (*)(id, SEL, id, id, BOOL))objc_msgSend)([c alloc], make, i, on, Yes([self controller:RGWifi], @"useLightStyle"));
    SEL has = NSSelectorFromString(@"visualStylingProviderForCategory:"), set = NSSelectorFromString(@"setVisualStylingProvider:forCategory:");
    if ([like respondsToSelector:has] && [_vpn respondsToSelector:set]) for (NSNumber *k in Ask(_vpn, @"requiredVisualStyleCategories")) {
        id p = ((id (*)(id, SEL, long long))objc_msgSend)(like, has, k.longLongValue); if (p) ((void (*)(id, SEL, id, long long))objc_msgSend)(_vpn, set, p, k.longLongValue);
    }
    [Round(_vpn) addTarget:self action:@selector(vpn) forControlEvents:UIControlEventTouchUpInside]; Round(_vpn).accessibilityLabel = @"VPN";
    _vpn.bounds = CGRectMake(0, 0, 56, 56); [box insertSubview:_vpn belowSubview:_corner];
}
- (void)vpn { TRY(TapVPN()); }
- (void)open { UIViewController *c = Container(self.of.view); SEL s = NSSelectorFromString(@"expandModule"); if ([c respondsToSelector:s] && !Yes(c, @"isExpanded")) { [[UIImpactFeedbackGenerator new] impactOccurred]; ((void (*)(id, SEL))objc_msgSend)(c, s); } }
- (void)openSettings:(NSString *)root {
    NSURL *url = [NSURL URLWithString:[@"App-prefs:root=" stringByAppendingString:root]];
    if (!url) { sLinkNote = [NSString stringWithFormat:@"settings URL invalid: %@", root]; return; }
    UIApplication *app = UIApplication.sharedApplication;
    if (![app respondsToSelector:@selector(openURL:options:completionHandler:)]) { sLinkNote = @"Settings URL opener unavailable"; return; }
    [app openURL:url options:@{} completionHandler:^(BOOL success) {
        sLinkNote = [NSString stringWithFormat:@"settings %@ %@", root, success ? @"opened" : @"failed"];
    }];
}
- (BOOL)openSettingsForHit:(RGHit *)hit {
    UIViewController *container = Container(self.of.view);
    if (!Yes(container, @"isExpanded")) return NO;
    NSString *root = nil;
    switch ((int)hit.tag) {
        case RGWifi:
        case RGCell:
        case RGBlue: {
            CGPoint point = [hit convertPoint:hit.tapPoint toView:hit.superview];
            CGRect text = CGRectUnion(_title[hit.tag].frame, _state[hit.tag].frame);
            if (CGRectContainsPoint(CGRectInset(text, -8, -8), point))
                root = hit.tag == RGWifi ? @"WIFI" : hit.tag == RGCell ? @"MOBILE_DATA" : @"Bluetooth";
            break;
        }
        case RGSpot:
            if (hit.tapPoint.x >= CGRectGetWidth(hit.bounds) * .66) root = @"INTERNET_TETHERING";
            break;
        case RGVpn:
            if (hit.tapPoint.x >= CGRectGetWidth(hit.bounds) * .66) root = @"General&path=VPN";
            break;
    }
    if (!root) return NO;
    [self openSettings:root];
    return YES;
}
- (BOOL)openDetailsForHit:(RGHit *)hit {
    if (hit.tag != RGWifi && hit.tag != RGBlue) return NO;
    UIViewController *container = Container(self.of.view);
    if (!Yes(container, @"isExpanded") || hit.tapPoint.y < CGRectGetHeight(hit.bounds) * .5) return NO;
    UIViewController *controller = [self controller:(int)hit.tag];
    id manager = IvarObject(controller, "_clickPresentationInteractionManager");
    id interaction = IvarObject(manager, "_clickPresentationInteraction");
    SEL present = NSSelectorFromString(@"present");
    if (![interaction respondsToSelector:present]) {
        sLinkNote = [NSString stringWithFormat:@"%@ detail popup unavailable", hit.tag == RGWifi ? @"Wi-Fi" : @"Bluetooth"];
        return YES;
    }
    ((void (*)(id, SEL))objc_msgSend)(interaction, present);
    sLinkNote = [NSString stringWithFormat:@"%@ native detail popup requested", hit.tag == RGWifi ? @"Wi-Fi" : @"Bluetooth"];
    return YES;
}
// The hotspot can only be used with cellular data. iOS's button looks at that when the panel is opened, and stayed grey when the data was
// switched on in the open panel (0.3.35). So it is made to look again, the same way as when it is opened.
- (void)freshen {
    UIViewController *c = [self controller:RGSpot]; if (!c.viewIfLoaded.window) return;
    SEL stop = NSSelectorFromString(@"stopObservingStateChanges"), start = NSSelectorFromString(@"startObservingStateChanges");
    if ([c respondsToSelector:stop] && [c respondsToSelector:start]) TRY({ ((void (*)(id, SEL))objc_msgSend)(c, stop); ((void (*)(id, SEL))objc_msgSend)(c, start); });
    for (NSString *n in @[ @"_updateState", @"updateState" ]) if ([c respondsToSelector:NSSelectorFromString(n)]) { TRY(((void (*)(id, SEL))objc_msgSend)(c, NSSelectorFromString(n))); break; }
    sLinkNote = [NSString stringWithFormat:@"hotspot looked again: %d %d, enabled %d", [c respondsToSelector:start], [c respondsToSelector:NSSelectorFromString(@"_updateState")], Round([self button:RGSpot]).enabled];
}
- (void)dataChanged {
    __weak RGLinks *me = self;
    for (NSNumber *t in @[ @.5, @1.2, @2.5, @5 ]) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        RGLinks *l = me; if (Round([l button:RGCell]).selected && !Round([l button:RGSpot]).enabled) { [l freshen]; [l write]; }
    });
}
- (void)tapped:(UIControl *)hit {   // beside the round button: the same as on it
    if ([self openDetailsForHit:(RGHit *)hit]) return;
    if ([self openSettingsForHit:(RGHit *)hit]) return;
    if (hit.tag == RGVpn) { [self vpn]; return; }
    UIControl *b = Round([self button:(int)hit.tag]); if (!b.enabled && hit.tag == RGSpot) [self freshen];
    if (!b.enabled) return;
    UIControlEvents e = b.allControlEvents & (UIControlEventTouchUpInside | UIControlEventPrimaryActionTriggered);
    TRY([b sendActionsForControlEvents:e ?: UIControlEventTouchUpInside]);
}

// As on iOS 27: the bars of the signal on the one for cellular data, and a line through the hotspot while it is off. iOS 17's own sign stays
// where there is none of that name, and while cellular data is off.
static char kSign;
static double Signal(void) {   // 0 to 1, -1: not known
    id t = Ask(NSClassFromString(@"SBTelephonyManager"), @"sharedTelephonyManager"), i = Ask(t, @"_primarySubscriptionInfo"); SEL a = NSSelectorFromString(@"signalStrengthBars"), b = NSSelectorFromString(@"maxSignalStrengthBars");
    if (![i respondsToSelector:a] || ![i respondsToSelector:b]) return -1;
    double n = ((unsigned long long (*)(id, SEL))objc_msgSend)(i, a), most = ((unsigned long long (*)(id, SEL))objc_msgSend)(i, b); return most > 0 ? MIN(n / most, 1) : -1;
}
static UIImage *Crossed(NSString *name, UIImageSymbolConfiguration *z) {   // iOS 17 has no hotspot with a line through it
    UIImage *i = [[UIImage systemImageNamed:name withConfiguration:z] imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal]; if (!i) return nil;
    CGSize s = i.size; CGFloat a = 25; CGSize all = CGSizeMake(MAX(s.width, a) + 2, MAX(s.height, a) + 2);
    return [[[UIGraphicsImageRenderer alloc] initWithSize:all] imageWithActions:^(UIGraphicsImageRendererContext *x) {
        [i drawAtPoint:CGPointMake((all.width - s.width) / 2, (all.height - s.height) / 2)];
        CGContextRef c = x.CGContext; CGFloat l = (all.width - a) / 2 + 2, t = (all.height - a) / 2 + 2, d = a - 4; CGContextSetLineCap(c, kCGLineCapRound); [UIColor.whiteColor setStroke];
        CGContextSetBlendMode(c, kCGBlendModeClear); CGContextSetLineWidth(c, 6.5); CGContextMoveToPoint(c, l, t); CGContextAddLineToPoint(c, l + d, t + d); CGContextStrokePath(c);
        CGContextSetBlendMode(c, kCGBlendModeNormal); CGContextSetLineWidth(c, 2.4); CGContextMoveToPoint(c, l, t); CGContextAddLineToPoint(c, l + d, t + d); CGContextStrokePath(c);
    }];
}
- (void)sign:(UIControl *)b as:(NSString *)name value:(double)v {   // nil: iOS's own again
    UIImageView *mine = objc_getAssociatedObject(b, &kSign); if (!b || (!name && !mine)) return;
    UIImage *i = nil; UIImageSymbolConfiguration *z = [UIImageSymbolConfiguration configurationWithPointSize:22 weight:UIImageSymbolWeightSemibold];
    if (name) {
        SEL s = NSSelectorFromString(@"systemImageNamed:variableValue:withConfiguration:");
        i = v >= 0 && [UIImage respondsToSelector:s] ? ((id (*)(id, SEL, id, double, id))objc_msgSend)(UIImage.class, s, name, v, z) : [UIImage systemImageNamed:name withConfiguration:z];
        static UIImage *own; if (!i && [name hasSuffix:@".slash"]) i = own = own ?: Crossed(name.stringByDeletingPathExtension, z);
    }
    for (NSString *n in @[ @"glyphImageView", @"glyphPackageContainerView", @"glyphPackageView", @"selectedGlyphView" ]) { UIView *k = Ask(b, n); if ([k isKindOfClass:UIView.class] && k.hidden != (i != nil)) k.hidden = i != nil; }
    if (!i) { mine.hidden = YES; return; }
    if (!mine) { mine = [UIImageView new]; mine.contentMode = UIViewContentModeCenter; mine.tintColor = UIColor.whiteColor; mine.userInteractionEnabled = NO; mine.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; objc_setAssociatedObject(b, &kSign, mine, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    if (mine.superview != b) { mine.frame = b.bounds; [b addSubview:mine]; }
    mine.hidden = NO; mine.image = i;
}
- (void)write {
    double bars = Signal(); UIControl *cell = Round([self button:RGCell]), *spot = Round([self button:RGSpot]);
    [self sign:cell as:cell.selected && bars >= 0 ? @"cellularbars" : nil value:bars]; [self sign:spot as:spot.selected ? nil : @"personalhotspot.slash" value:-1];
    int data = cell ? 1 + cell.selected : 0; if (data != _cell) { BOOL now = _cell == 1 && data == 2; _cell = data; if (now) [self dataChanged]; }
    // The VPN's state was only asked for when the panel opened: with airplane mode switched on in it, it still said On (0.3.44).
    UIControl *air = Round([self button:RGAir]), *wifi = Round([self button:RGWifi]);
    // Turn the hotspot off when there is no internet to share (0.3.64).
    if (spot.selected && !cell.selected && !(wifi && wifi.selected)) {
        UIControlEvents e = spot.allControlEvents & (UIControlEventTouchUpInside | UIControlEventPrimaryActionTriggered);
        TRY([spot sendActionsForControlEvents:e ?: UIControlEventTouchUpInside]);
    }
    if (air && wifi) {
        sNoNet = air.selected && !wifi.selected;
        int net = 1 | air.selected << 1 | wifi.selected << 2 | cell.selected << 3, was = _net; _net = net;
        if (was && was != net) { int turn = ++sAsked; dispatch_async(dispatch_get_main_queue(), ^{ if (turn == sAsked) LookAtVPN(10, turn); }); }   // iOS takes a few seconds with it
    }
    static NSArray *plain; if (!plain) plain = @[ @"Airplane Mode", @"Wi-Fi", @"AirDrop", @"Cellular Data", @"Bluetooth", @"Personal Hotspot", @"VPN" ];
    for (int i = 0; i < RGLinkCount; i++) {
        UIViewController *c = [self controller:i]; UIControl *b = Round([self button:i]); NSString *t = c.title, *s = Ask(c, @"subtitle");
        if (i == RGVpn) {
            t = @"VPN"; NSArray *all = @[ @"Not Set Up", @"Off", @"Connecting…", @"On", @"Connecting…", @"Disconnecting…" ]; int now = sNoNet && sVPN > RGVPNOff ? RGVPNOff : sVPN; s = now < 0 ? @"—" : all[MIN(now, 5)];
            BOOL on = now == RGVPNOn || now == RGVPNEnding; if (b && b.selected != on) b.selected = on;
        }
        if (i == RGDrop && sDropPicked) {   // iOS's own button doesn't notice
            long long m = DropMode(); if (m >= 0 && m < (long long)sDropNames.count) { s = sDropNames[m]; if (b && b.selected != (m > 0)) b.selected = m > 0; }
        }
        if (![t isKindOfClass:NSString.class] || !t.length) t = plain[i];
        if (![s isKindOfClass:NSString.class] || !s.length) s = b.selected ? @"On" : @"Off";
        if (![_title[i].text isEqualToString:t] || ![_state[i].text isEqualToString:s]) { _title[i].text = t; _state[i].text = s; [self.of.viewIfLoaded setNeedsLayout]; }
        BOOL none = i == RGVpn && (sVPN == RGVPNNone || sNoNet);   // pale: there is none to switch on, or it can't be now
        if (i == RGVpn && b && fabs(b.alpha - (none ? .5 : 1)) > .01) b.alpha = none ? .5 : 1;
        CGFloat a = (b && !b.enabled) || none ? .45 : 1; if (_title[i].alpha > .01) _title[i].textColor = [UIColor colorWithWhite:1 alpha:a];
    }
}

// One button by itself: all of the control when it is small, else as in the panel.
- (void)layOne:(CGSize)z in:(UIView *)box {
    const CGFloat e = sEdge, wide = MIN(MAX((z.width - e * 1.2) / (e * .5), 0), 1); BOOL high = z.height > e * 1.45, small = z.width < e * 1.2 && z.height < e * 1.2; _corner.hidden = YES;
    for (int i = 0; i < RGLinkCount; i++) {
        UIView *k = [self button:i]; UIControl *r = Round(k); BOOL me = i == self.only;
        k.hidden = !me; _glass[i].alpha = me ? 1 : 0; _hit[i].hidden = !me; _title[i].alpha = _state[i].alpha = me ? wide : 0; if (!me) continue;
        if (Yes(k, @"labelsVisible")) { SetYes([self controller:i], @"setLabelsVisible:", NO); SetYes(k, @"setLabelsVisible:", NO); }
        CGFloat own = r.bounds.size.width > 20 ? r.bounds.size.width : 56, d = e - .407 * e * MIN(wide * 2, 1); if (small) d = MIN(z.width, z.height);
        k.transform = CGAffineTransformIdentity; k.bounds = CGRectMake(0, 0, own, own); k.center = small ? CGPointMake(z.width / 2, z.height / 2) : CGPointMake(e / 2, e / 2); k.transform = CGAffineTransformMakeScale(d / own, d / own); k.alpha = 1;
        CGRect g = { CGPointZero, z }; _glass[i].frame = g; Corners(_glass[i], high ? .415 * e : MIN(z.width, z.height) / 2);
        _hit[i].frame = g; _hit[i].layer.cornerRadius = _glass[i].layer.cornerRadius; _hit[i].layer.cornerCurve = kCACornerCurveContinuous;
        CGFloat left = high ? .28 * e : .92 * e, room = MAX(Cells(2) - left - 12, 40), line = 16, tall = MIN(ceil([_title[i] sizeThatFits:CGSizeMake(room, 200)].height), 35), top = high ? z.height - .25 * e - tall - line : (e - tall - line) / 2;
        _title[i].frame = CGRectMake(left, top, room, tall); _state[i].frame = CGRectMake(left, top + tall, room, line);
    }
}
- (void)lay {
    UIView *v = self.of.viewIfLoaded; UIScrollView *box = [self box]; CGSize z = v.bounds.size; if (!box || z.width < 40 || !sEdge) return;
    [self makeIn:box]; [self makeVPN:box]; [self write];
    if (!CGRectEqualToRect(box.frame, v.bounds)) box.frame = v.bounds;
    box.contentOffset = CGPointZero; box.scrollEnabled = NO; box.clipsToBounds = NO;
    const CGFloat e = sEdge, s = Step(), b = Cells(2), w = MAX(z.width, b); BOOL wide = z.width > b * 1.5, large = wide && z.height > 5.3 * s, list = wide && !large && z.height > 2.6 * s, small = !large && !list;
    UIViewController *tile = Container(v); self.only = Yes(tile, @"isExpanded") ? -1 : RGTileOnly(Ask(tile, @"moduleIdentifier"));
    if (self.only >= 0) { [self layOne:z in:box]; return; }
    for (int i = 0; i < RGLinkCount; i++) {
        CGRect g; CGPoint c; CGFloat d; BOOL high = NO;   // the glass, the middle of the round button and how large that is; high: its name is below it
        if (small) {
            static const CGFloat x[] = { .606, .606, 1.612, 1.392, 1.832, 1.392, 1.832 }, y[] = { .606, 1.612, .606, 1.392, 1.392, 1.832, 1.832 };
            g = (CGRect){ CGPointZero, z }; c = CGPointMake(x[i] * e, y[i] * e); d = i <= RGDrop ? .8 * e : .36 * e;
        } else {
            if (list) g = CGRectMake((i % 2) * (w - b), (i / 2) * s, b, e);
            else { static const int row[] = { 0, 1, 1, 3, 3, 5, 6 }; high = i >= RGWifi && i <= RGBlue; g = high ? CGRectMake(i % 2 ? 0 : w - b, row[i] * s, b, b) : CGRectMake(0, row[i] * s, w, e); }
            c = CGPointMake(g.origin.x + e / 2, g.origin.y + e / 2); d = .593 * e;
        }
        UIView *k = [self button:i]; UIControl *r = Round(k);
        if (k) {
            if (Yes(k, @"labelsVisible")) { SetYes([self controller:i], @"setLabelsVisible:", NO); SetYes(k, @"setLabelsVisible:", NO); }
            CGFloat own = r.bounds.size.width > 20 ? r.bounds.size.width : 56;
            k.transform = CGAffineTransformIdentity; k.bounds = CGRectMake(0, 0, own, own); k.center = c; k.transform = CGAffineTransformMakeScale(d / own, d / own); k.alpha = 1; k.hidden = NO;
        }
        _glass[i].frame = g; Corners(_glass[i], small ? .415 * e : MIN(e / 2, high ? .415 * e : e / 2)); _glass[i].alpha = small && i ? 0 : k || small ? 1 : 0;
        _hit[i].frame = g; _hit[i].layer.cornerRadius = _glass[i].layer.cornerRadius; _hit[i].layer.cornerCurve = kCACornerCurveContinuous; _hit[i].hidden = small || !k;
        CGFloat left = high ? .28 * e : .92 * e, room = g.size.width - left - (high ? 12 : 14), line = 16, tall = MIN(ceil([_title[i] sizeThatFits:CGSizeMake(MAX(room, 40), 200)].height), 35);
        CGFloat top = high ? g.size.height - .25 * e - tall - line : (e - tall - line) / 2;
        if (small) { left = c.x - 20; top = c.y - 10; room = 60; }
        _title[i].frame = CGRectMake(g.origin.x + left, g.origin.y + top, MAX(room, 40), tall); _state[i].frame = CGRectMake(g.origin.x + left, g.origin.y + top + tall, MAX(room, 40), line);
        _title[i].alpha = _state[i].alpha = small || !k ? 0 : 1;
    }
    _corner.frame = CGRectMake(1.13 * e, 1.13 * e, b - 1.13 * e, b - 1.13 * e); _corner.layer.cornerRadius = .4 * e; _corner.hidden = !small;
}
@end

static char kLinks;
static RGLinks *LinksOf(id controller) { return objc_getAssociatedObject(controller, &kLinks); }
static void Plain(UIViewController *v) {   // iOS sets frames: not of views that are drawn smaller
    for (UIViewController *c in v.childViewControllers) { UIView *k = c.viewIfLoaded; if (k && !CGAffineTransformIsIdentity(k.transform)) { CGPoint m = k.center; k.transform = CGAffineTransformIdentity; k.center = m; } }
}
static void Lay(UIViewController *v) {
    if (!sEdge || !v.isViewLoaded) return;
    RGLinks *l = LinksOf(v);
    if (!l) { l = [RGLinks new]; l.of = v; objc_setAssociatedObject(v, &kLinks, l, OBJC_ASSOCIATION_RETAIN_NONATOMIC); if (!sLinks) sLinks = [NSHashTable weakObjectsHashTable]; [sLinks addObject:l]; LookAtVPN(0, ++sAsked); }
    [l lay];
}

static NSString *sHooked = @"";
static void HookLinks(void) {   // iOS loads this part of Control Center late
    static BOOL done; Class c = NSClassFromString(@"CCUIConnectivityModuleViewController"); if (done || !c) return; done = YES;
    typedef void (*V)(id, SEL); typedef void (*VB)(id, SEL, BOOL); typedef double (*D)(id, SEL);
    BOOL ok = Around(c, @"providesOwnPlatter", "B@:", ^id(IMP was) { return ^BOOL(id me) { return YES; }; });   // the glass is ours, one for each button when it is large
    ok &= Around(c, @"viewWillLayoutSubviews", "v@:", ^id(IMP was) { return ^(UIViewController *me) { if (sEdge) TRY(Plain(me)); if (was) ((V)was)(me, @selector(viewWillLayoutSubviews)); }; });
    ok &= Around(c, @"viewDidLayoutSubviews", "v@:", ^id(IMP was) { return ^(UIViewController *me) { if (was) ((V)was)(me, @selector(viewDidLayoutSubviews)); TRY(Lay(me)); }; });
    ok &= Around(c, @"viewWillAppear:", "v@:B", ^id(IMP was) { return ^(UIViewController *me, BOOL a) { if (was) ((VB)was)(me, @selector(viewWillAppear:), a); if (sEdge) { LookAtVPN(0, ++sAsked); [me.viewIfLoaded setNeedsLayout]; } }; });
    for (NSString *n in @[ @"willTransitionToExpandedContentMode:", @"didTransitionToExpandedContentMode:" ]) {
        SEL s = NSSelectorFromString(n); if (![c instancesRespondToSelector:s]) continue;
        Around(c, n, "v@:B", ^id(IMP was) { return ^(UIViewController *me, BOOL y) { if (sEdge) TRY(Plain(me)); ((VB)was)(me, s, y); if (sEdge) { TRY(Lay(me)); if (y) LookAtVPN(0, ++sAsked); } }; });
    }
    // Opened: the same as the largest size.
    Around(c, @"preferredExpandedContentHeight", "d@:", ^id(IMP was) { return ^double(id me) { return sEdge > 0 ? Cells(7) : was ? ((D)was)(me, NSSelectorFromString(@"preferredExpandedContentHeight")) : 0; }; });
    Around(c, @"preferredExpandedContentWidth", "d@:", ^id(IMP was) { return ^double(id me) { return sEdge > 0 ? Cells(4) : was ? ((D)was)(me, NSSelectorFromString(@"preferredExpandedContentWidth")) : 0; }; });
    // iOS 27 has it a little above the middle: that is at .4525 of the screen's height.
    Class box = NSClassFromString(@"CCUIContentModuleContainerViewController"); SEL place = NSSelectorFromString(@"_contentFrameForExpandedState");
    if (class_getInstanceMethod(box, place)) Around(box, @"_contentFrameForExpandedState", "{CGRect={CGPoint=dd}{CGSize=dd}}@:", ^id(IMP was) { return ^CGRect(id me) {
        CGRect f = ((CGRect (*)(id, SEL))was)(me, place); CGFloat h = UIScreen.mainScreen.bounds.size.height;
        if (sEdge > 0 && Upright() && IsLinks(Ask(me, @"moduleIdentifier")) && fabs(CGRectGetMidY(f) - h / 2) < 3 && f.origin.y > 110) f.origin.y -= round(h * .0475);   // only where it counts from the top of the screen
        return f; }; });
    // The menu of AirDrop: it is called that in every language.
    Class menu = NSClassFromString(@"CCUIMenuModuleViewController"), item = NSClassFromString(@"CCUIMenuModuleItem"); SEL set = NSSelectorFromString(@"_setMenuItems:"), act = NSSelectorFromString(@"performAction");
    if (![menu instancesRespondToSelector:set]) set = NSSelectorFromString(@"setMenuItems:");
    if ([menu instancesRespondToSelector:set] && [item instancesRespondToSelector:act]) {
        static char kMenu;
        Around(menu, NSStringFromSelector(set), "v@:@", ^id(IMP was) { return ^(UIViewController *me, NSArray *all) {
            ((void (*)(id, SEL, id))was)(me, set, all);
            if (![all isKindOfClass:NSArray.class] || all.count != 3) return;   // it can get its title later: looked at when something is picked
            NSArray *kept = [all copy]; objc_setAssociatedObject(me, &kMenu, kept, OBJC_ASSOCIATION_RETAIN_NONATOMIC); sDropMenu = kept; sDropHost = me;
        }; });
        Around(item, @"performAction", "B@:", ^id(IMP was) { return ^BOOL(id me) {
            NSUInteger k = NSNotFound; NSArray *all = sDropMenu; UIViewController *host = sDropHost; BOOL drop = [host.title isEqual:@"AirDrop"] || [NSStringFromClass(host.class) containsString:@"AirDrop"];
            for (NSUInteger j = 0; drop && j < all.count; j++) if (all[j] == me || [Ask(all[j], @"identifier") isEqual:Ask(me, @"identifier")]) k = j;
            if (k != NSNotFound) { NSMutableArray *n = [NSMutableArray new]; for (id i in all) { NSString *t = Ask(i, @"title"); [n addObject:[t isKindOfClass:NSString.class] ? t : @""]; } sDropNames = n; }
            BOOL y = ((BOOL (*)(id, SEL))was)(me, act); if (k != NSNotFound) TRY(PickedDrop(k)); return y;
        }; });
    }
    // What the buttons say.
    Class k = NSClassFromString(@"CCUILabeledRoundButtonViewController");
    for (NSString *n in @[ @"setSubtitle:", @"setTitle:" ]) if ([k instancesRespondToSelector:NSSelectorFromString(n)]) Around(k, n, "v@:@", ^id(IMP was) { return ^(UIViewController *me, NSString *t) { ((void (*)(id, SEL, id))was)(me, NSSelectorFromString(n), t); RGLinks *l = LinksOf(me.parentViewController); if (l) dispatch_async(dispatch_get_main_queue(), ^{ TRY([l write]); }); }; });
    sHooked = [sHooked stringByAppendingFormat:@" links %d", ok];
}

// ----------------------------------------------------------------- music ---

// 0: iOS's own way (opened, or not in the block). Else 1: 2 x 2, 2: 4 x 2, 3: 4 x 4, 4: 4 x 6.
static int Kind(UIView *v) {
    if (!sEdge || !On()) return 0;
    UIViewController *c = Container(v); if (!c || !IsMusic(Ask(c, @"moduleIdentifier")) || Yes(c, @"isExpanded")) return 0;
    for (UIView *k = v; k; k = k.superview) if ([NSStringFromClass(k.class) hasSuffix:@"CollectionViewCell"]) return 0;
    CGSize z = v.bounds.size; CGFloat s = Step();
    return z.width < Cells(2) * 1.45 ? 1 : z.height < 2.9 * s ? 2 : z.height < 5 * s ? 3 : 4;
}
static char kKind, kPill;
static int Was(UIView *v) { return [objc_getAssociatedObject(v, &kKind) intValue]; }
static void Note(UIView *v, int k) { if (v && Was(v) != k) { objc_setAssociatedObject(v, &kKind, k ? @(k) : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); [v setNeedsLayout]; } }
static void Put(UIView *v, CGRect f) { if (!v) return; if (!CGAffineTransformIsIdentity(v.transform)) v.transform = CGAffineTransformIdentity; if (!CGRectEqualToRect(v.frame, f)) v.frame = f; }
static UIView *Part(UIView *v, NSString *name) { UIView *p = Ask(v, name); return [p isKindOfClass:UIView.class] ? p : nil; }

static void Show(UIView *v, int k) {   // which parts are to be seen
    Part(v, @"artworkView").alpha = 1; Part(v, @"headerView").alpha = 1; Part(v, @"transportControlsView").alpha = 1;
    Part(v, @"timeControlsView").alpha = k >= 2 ? 1 : 0; Part(v, @"volumeControlsView").alpha = k >= 3 ? 1 : 0;
    UIView *empty = Part(Part(v, @"artworkView"), @"placeholderBackground"); if (empty.alpha > .16) empty.alpha = .15;
    BOOL seen = Yes(v, @"isOnScreen");
    if (k >= 2) { UIView *t = Part(v, @"timeControlsView"); if (Yes(t, @"isOnScreen") != seen) SetYes(t, @"setOnScreen:", seen); }
    if (k >= 3) { UIView *t = Part(v, @"volumeControlsView"); if (Yes(t, @"isOnScreen") != seen) SetYes(t, @"setOnScreen:", seen); }
}
static void Arrange(UIView *v) {
    int k = Kind(v), was = Was(v); UIView *head = Part(v, @"headerView"), *moves = Part(v, @"transportControlsView"), *time = Part(v, @"timeControlsView"), *volume = Part(v, @"volumeControlsView"), *cover = Part(v, @"artworkView");
    if (!k) {   // opened: iOS's own again
        if (!was) return;
        Note(v, 0); for (UIView *p in @[ head ?: v, moves ?: v, time ?: v, volume ?: v ]) if (p != v) Note(p, 0);
        SEL s = NSSelectorFromString(@"updateVisibility"), t = NSSelectorFromString(@"updateTextAlignment"); for (UIView *p in @[ v, moves ?: v ]) if ([p respondsToSelector:s]) ((void (*)(id, SEL))objc_msgSend)(p, s);
        if ([v respondsToSelector:t]) ((void (*)(id, SEL))objc_msgSend)(v, t);
        return;
    }
    if (!head || !moves || !cover) return;
    if (was != k) objc_setAssociatedObject(v, &kKind, @(k), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    for (UIView *p in @[ head, moves, time ?: head, volume ?: head ]) Note(p, k);
    const CGFloat e = sEdge, w = v.bounds.size.width, h = v.bounds.size.height;
    SEL left = NSSelectorFromString(@"setTextAlignment:"); for (UIView *t in @[ head, Part(head, @"labelView") ?: head ]) if ([t respondsToSelector:left] && [[t valueForKey:@"textAlignment"] integerValue] != NSTextAlignmentLeft) ((void (*)(id, SEL, long long))objc_msgSend)(t, left, NSTextAlignmentLeft);
    CGFloat (^y)(CGFloat) = ^CGFloat(CGFloat part) { return h * part; };
    if (k == 1) {
        Put(cover, CGRectMake(.207 * e, .207 * e, .76 * e, .76 * e)); Put(head, CGRectMake(.24 * e, 1.307 * e - 19, w - .4 * e, 38)); Put(moves, CGRectMake(0, 1.845 * e - 22, w, 44));
    } else if (k == 2) {
        CGFloat d = h - .42 * e, x = .42 * e + d; Put(cover, CGRectMake(.21 * e, .21 * e, d, d));
        Put(head, CGRectMake(x, .55 * e - 19, w - x - .85 * e, 38)); Put(moves, CGRectMake(x - .1 * e, 1.23 * e - 22, w - x - .1 * e, 44)); Put(time, CGRectMake(x, 1.69 * e - 22, w - x - .22 * e, 44));
    } else if (k == 3) {
        CGFloat in = .39 * e, d = 1.21 * e; Put(cover, CGRectMake(in, y(.082), d, d));
        Put(head, CGRectMake(in + d + .2 * e, y(.082) + d / 2 - 21, w - 2 * in - d - .2 * e, 42)); Put(time, CGRectMake(in, y(.433) - 22, w - 2 * in, 44)); Put(moves, CGRectMake(in, y(.589) - 22, w - 2 * in, 44)); Put(volume, CGRectMake(in, y(.748) - 22, w - 2 * in, 44));
    } else {
        CGFloat in = .42 * e, d = w - 2 * in; Put(cover, CGRectMake(in, in, d, d));
        CGFloat below = in + d, rest = h - below; CGFloat (^at)(CGFloat) = ^CGFloat(CGFloat part) { return below + rest * part; };
        Put(head, CGRectMake(in, at(.16) - 21, d, 42)); Put(time, CGRectMake(in, at(.37) - 22, d, 44)); Put(moves, CGRectMake(in, at(.6) - 22, d, 44)); Put(volume, CGRectMake(in, at(.84) - 22, d, 44));
    }
    UIView *rows = Part(v, @"containerView"); if (rows) Put(rows, CGRectMake(0, h + 30, w, rows.frame.size.height));   // the list of speakers, only for the opened one
    Show(v, k);
}
static void Left(UIView *labels) {   // each of its lines is told by itself
    SEL s = NSSelectorFromString(@"setTextAlignment:"); for (NSString *n in @[ @"placeholderMarqueeView", @"titleMarqueeView", @"subtitleMarqueeView" ]) { UIView *l = Part(labels, n); if ([l respondsToSelector:s] && [[l valueForKey:@"textAlignment"] integerValue] != NSTextAlignmentLeft) ((void (*)(id, SEL, long long))objc_msgSend)(l, s, NSTextAlignmentLeft); }
}
static void Head(UIView *v) { int k = Was(v); if (!k) return; UIView *l = Part(v, @"labelView"); l.frame = v.bounds; Left(l); for (NSString *n in @[ @"transportButton", @"routingButton" ]) Part(v, n).alpha = 0; }
static void Straight(UIView *v) { if (Was(v)) for (NSString *n in @[ @"leftButton", @"centerButton", @"rightButton" ]) { UIView *p = Part(v, n); if (p && !CGAffineTransformIsIdentity(p.transform)) p.transform = CGAffineTransformIdentity; } }
// Back, play and forward; what else iOS has beside them stays away.
static void Buttons(UIView *v) {
    int k = Was(v); UIView *a = Part(v, @"leftButton"), *b = Part(v, @"centerButton"), *c = Part(v, @"rightButton"); if (!a || !b || !c) return;
    if (!k) return;
    static const CGFloat apart[] = { 0, .72, .72, .97, .77 }, large[] = { 0, .87, .87, 1.2, 1.12 }; CGPoint m = CGPointMake(v.bounds.size.width / 2, v.bounds.size.height / 2); int i = -1;
    for (UIView *p in @[ a, b, c ]) { p.transform = CGAffineTransformIdentity; p.center = CGPointMake(m.x + i++ * apart[k] * sEdge, m.y); p.transform = CGAffineTransformMakeScale(large[k], large[k]); }
    Part(v, @"leadingButton").alpha = 0; Part(v, @"routingButton").alpha = 0;
}
static void Times(UIView *v) {   // in the 4 x 2 and 4 x 4 the two times stand below the line, as on iOS 27
    int k = Was(v); if (k != 2 && k != 3) return;
    UIView *line = Part(v, @"slider"), *a = Part(v, @"elapsedTimeLabel"), *b = Part(v, @"remainingTimeLabel"); CGFloat w = v.bounds.size.width, m = v.bounds.size.height / 2; if (!line) return;
    CGRect f = line.frame; line.frame = CGRectMake(0, m - f.size.height / 2, w, f.size.height); CGFloat y = m + 6;
    if (a) a.frame = (CGRect){ { 0, y }, a.frame.size }; if (b) b.frame = (CGRect){ { w - b.frame.size.width, y }, b.frame.size };
}
@interface RGPill : UIControl
@property (nonatomic, weak) UIControl *route;
@end
@implementation RGPill
- (void)go { [self.route sendActionsForControlEvents:UIControlEventTouchUpInside | UIControlEventPrimaryActionTriggered]; }
@end
static void Route(UIView *v) {   // v: all of the block. The button for AirPlay: a circle, in the 4 x 4 with its name, in the 4 x 6 without a circle
    UIView *r = Part(v, @"routingButton"), *in = Part(v, @"contentView"); int k = in ? Kind(v) : 0; RGPill *p = objc_getAssociatedObject(v, &kPill); UIView *disc = Part(r, @"backgroundView");
    if (!r || !k) { p.hidden = YES; if (r && Was(r)) { Note(r, 0); disc.alpha = 1; } return; }
    Note(r, k); const CGFloat e = sEdge, w = v.bounds.size.width, h = v.bounds.size.height, d = r.frame.size.height, wide = r.frame.size.width;   // the circle is at its right end
    if (d < 10) return;
    CGPoint c = k <= 2 ? CGPointMake(w - .5 * e, .5 * e) : k == 3 ? CGPointMake(w / 2 - 29, h * .87) : CGPointMake(w - .62 * e, 0);
    if (k == 4) { CGFloat below = w - .42 * e; c.y = below + (h - below) * .6; }
    r.frame = CGRectMake(c.x + d / 2 - wide, c.y - d / 2, wide, d); disc.alpha = k <= 2 ? 1 : 0;
    if (k == 3) {
        if (!p) {
            p = [RGPill new]; p.backgroundColor = [UIColor colorWithWhite:1 alpha:.14]; p.layer.cornerCurve = kCACornerCurveContinuous; p.accessibilityLabel = @"AirPlay"; [p addTarget:p action:@selector(go) forControlEvents:UIControlEventTouchUpInside];
            UILabel *l = [UILabel new]; l.text = @"AirPlay"; l.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium]; l.textColor = UIColor.whiteColor; l.frame = CGRectMake(35, 0, 62, 32); [p addSubview:l]; objc_setAssociatedObject(v, &kPill, p, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        p.route = (UIControl *)r; if (p.superview != r.superview) [r.superview insertSubview:p belowSubview:r];
        p.frame = CGRectMake(w / 2 - 50, h * .87 - 16, 100, 32); p.layer.cornerRadius = 16; p.alpha = r.alpha;
    }
    p.hidden = k != 3;
}

%group Music
%hook MRUNowPlayingView
- (void)layoutSubviews { %orig; TRY(Arrange((UIView *)self)); }
- (void)updateVisibility { %orig; int k = Was((UIView *)self); if (k) TRY(Show((UIView *)self, k)); }
- (void)updateOnScreen { %orig; int k = Was((UIView *)self); if (k) TRY(Show((UIView *)self, k)); }
%end
%hook MRUNowPlayingTransportControlsView
- (void)layoutSubviews { UIView *v = (UIView *)self; TRY(Straight(v)); %orig; TRY(Buttons(v)); }
- (void)updateVisibility { %orig; if (Was((UIView *)self)) TRY({ Part((UIView *)self, @"leadingButton").alpha = 0; Part((UIView *)self, @"routingButton").alpha = 0; }); }
%end
%hook MRUNowPlayingHeaderView
- (void)layoutSubviews { %orig; TRY(Head((UIView *)self)); }
%end
%hook MRUNowPlayingLabelView
- (void)updatePlaceholderTextAlignment { %orig; UIView *v = (UIView *)self; if (Was(v.superview)) TRY(Left(v)); }
%end
%hook MRUNowPlayingTimeControlsView
- (void)layoutSubviews { %orig; TRY(Times((UIView *)self)); }
%end
%hook MRUControlCenterView
- (void)layoutSubviews { %orig; TRY(Route((UIView *)self)); }
%end
%end
static BOOL Has(NSString *c, NSArray *all) { Class k = NSClassFromString(c); for (NSString *s in all) if (!class_getInstanceMethod(k, NSSelectorFromString(s))) return NO; return k != nil; }
static void HookMusic(void) {
    static BOOL done; if (done || !NSClassFromString(@"MRUNowPlayingView")) return; done = YES;
    BOOL ok = Has(@"MRUNowPlayingView", @[ @"layoutSubviews", @"updateVisibility", @"updateOnScreen", @"headerView", @"artworkView", @"transportControlsView", @"timeControlsView", @"volumeControlsView" ]) && Has(@"MRUNowPlayingTransportControlsView", @[ @"layoutSubviews", @"updateVisibility", @"leftButton", @"centerButton", @"rightButton" ]) && Has(@"MRUNowPlayingHeaderView", @[ @"layoutSubviews", @"labelView" ]) && Has(@"MRUNowPlayingLabelView", @[ @"updatePlaceholderTextAlignment" ]) && Has(@"MRUNowPlayingTimeControlsView", @[ @"layoutSubviews", @"slider" ]) && Has(@"MRUControlCenterView", @[ @"layoutSubviews", @"routingButton", @"contentView" ]);
    if (ok) %init(Music);
    sHooked = [sHooked stringByAppendingFormat:@" music %d", ok];
}

// Opened or closed: everything in it is looked at again, in the same animation.
static void Again(UIView *v, int depth) {
    if ([NSStringFromClass(v.class) hasPrefix:@"MRU"]) [v setNeedsLayout];
    if (depth > 0) for (UIView *k in v.subviews) Again(k, depth - 1);
}

// ------------------------------------------------------------------ start ---

// The line above the controls stands in as far as they do.
%group Line
%hook CCUIStatusBar
- (void)setExpandedEdgeInsets:(UIEdgeInsets)i { %orig(Sides(i, kBeside - 30, NO)); }
%end
%end

%group Late
%hook CCUIContentModuleContainerViewController
- (id)initWithModuleIdentifier:(NSString *)n contentModule:(id)m presentationContext:(id)p { if (On()) TRY({ if (IsLinks(n)) HookLinks(); if (IsMusic(n)) HookMusic(); }); return %orig; }
- (void)transitionToExpandedMode:(BOOL)y { %orig; if (sEdge && IsMusic(Ask(self, @"moduleIdentifier"))) TRY(Again(((UIViewController *)self).viewIfLoaded, 12)); }
%end
%end

NSString *RGBlocksNote(void) { return [NSString stringWithFormat:@"blocks %.2f + %.2f of %.0f, hooks%@, vpn %d %@, %@, error %@", sEdge, sGap, Wide(), sHooked, sVPN, sVPNNote, sLinkNote, sFailed ?: @"-"]; }

void RGStartBlocks(void) {
    if (!RG.controlCenter || UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return;
    if (!Has(@"CCUIModuleCollectionViewController", @[ @"_currentLayoutOptions" ]) || !Has(@"CCUILayoutView", @[ @"initWithFrame:layoutOptions:", @"edgeInsets", @"setEdgeInsets:" ]) || !Has(@"CCUIMutableLayoutOptions", @[ @"setItemEdgeSize:", @"setItemSpacing:" ])) return;
    if (!Has(@"CCUIContentModuleContainerViewController", @[ @"initWithModuleIdentifier:contentModule:presentationContext:", @"moduleIdentifier", @"isExpanded", @"expandModule", @"transitionToExpandedMode:" ])) return;
    %init(Size); %init(Late);
    if (Has(@"CCUIStatusBar", @[ @"setExpandedEdgeInsets:" ])) %init(Line);
}
