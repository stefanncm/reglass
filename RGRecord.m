// The recorder: for twelve seconds everything that moves, comes, goes or fades is written down, with the fingers and
// what Reglass itself does. It runs in SpringBoard (Home and Lock Screen, banners, Control Center, folders, the
// frames of widgets) and in the app that is open (bars, buttons, menus, sheets); SpringBoard puts both together.
// Class names, places and sizes only: never a text, and nothing of keyboards or the passcode.
#import "RGShared.h"
#import <notify.h>
#import <objc/message.h>

#define kRecordState "com.stefanncm.reglass.record"   // 1 while it runs
#define kFile @"reglass-record.txt"
#define kMost 250000

BOOL RGRecording;
static NSMutableString *sText; static CFTimeInterval sBegan; static int sLines;

void RGRec(NSString *line) {
    if (!RGRecording || !NSThread.isMainThread || sText.length > kMost) return;
    [sText appendFormat:@"%.0f %@\n", (CACurrentMediaTime() - sBegan) * 1000, line]; sLines++;
}

// ------------------------------------------------------------ what moves ---

@interface RGSeen : NSObject { @public int number, scan; CGRect frame; CGPoint origin; float alpha, round, push; BOOL hidden, closed, live, named; NSString *kind; }
@property (nonatomic, weak) RGSeen *parent;
@end
@implementation RGSeen
@end

static NSMapTable<UIView *, RGSeen *> *sKnown; static NSMutableSet<RGSeen *> *sLive;
static int sNumber, sScan, sLeft;

static BOOL Secret(NSString *k) {
    for (NSString *n in @[ @"Keyboard", @"UIKB", @"Passcode", @"NumberPad", @"TextEffects", @"RGPillWindow" ]) if ([k containsString:n]) return YES;
    return NO;
}
static NSString *N(CGFloat x) { return [NSString stringWithFormat:fabs(x - round(x)) < .05 ? @"%.0f" : @"%.1f", x]; }
static NSString *Name(RGSeen *s) {   // the first time with its class and what it is in
    if (s->named) return [NSString stringWithFormat:@"%d", s->number];
    s->named = YES;
    NSMutableString *n = [NSMutableString stringWithFormat:@"%d=%@", s->number, s->kind]; int i = 0;
    for (RGSeen *p = s.parent; p && i < 3; p = p.parent, i++) { [n appendFormat:@"<%@", p->named ? [NSString stringWithFormat:@"%d", p->number] : p->kind]; if (p->named) break; }
    return n;
}

static void Look(UIView *v, RGSeen *parent, BOOL first, BOOL fresh, int deep, NSMutableArray *out) {
    if (deep > 45 || sLeft-- <= 0) return;
    CALayer *l = v.layer, *p = l.animationKeys.count ? l.presentationLayer ?: l : l;
    CGRect f = p.frame; CGPoint o = p.bounds.origin; float a = p.opacity, r = p.cornerRadius, push = p.sublayerTransform.m42; BOOL h = p.hidden;
    RGSeen *s = [sKnown objectForKey:v]; BOOL is = NO;
    if (!s) {
        NSString *k = NSStringFromClass(v.class);
        if (Secret(k)) return;
        s = [RGSeen new]; s->number = ++sNumber; s->kind = k; s->live = YES; is = YES;
        [sKnown setObject:s forKey:v]; [sLive addObject:s];
    } else if (!s->live) { s->live = is = YES; [sLive addObject:s]; }
    s.parent = parent;
    if (is) {
        if (!first && !fresh) [out addObject:[NSString stringWithFormat:@"+%@ at %@ %@ %@x%@%@", Name(s), N(f.origin.x), N(f.origin.y), N(f.size.width), N(f.size.height), h || a < .01 ? @" unseen" : @""]];
        fresh = YES;
    } else {
        NSMutableString *c = [NSMutableString new];
        if (fabs(f.origin.x - s->frame.origin.x) >= .5) [c appendFormat:@" x%@", N(f.origin.x)]; else f.origin.x = s->frame.origin.x;
        if (fabs(f.origin.y - s->frame.origin.y) >= .5) [c appendFormat:@" y%@", N(f.origin.y)]; else f.origin.y = s->frame.origin.y;
        if (fabs(f.size.width - s->frame.size.width) >= .5) [c appendFormat:@" w%@", N(f.size.width)]; else f.size.width = s->frame.size.width;
        if (fabs(f.size.height - s->frame.size.height) >= .5) [c appendFormat:@" h%@", N(f.size.height)]; else f.size.height = s->frame.size.height;
        if (hypot(o.x - s->origin.x, o.y - s->origin.y) >= .5) [c appendFormat:@" scrolled %@,%@", N(o.x), N(o.y)]; else o = s->origin;
        if (fabsf(push - s->push) >= .5) [c appendFormat:@" pushed %@", N(push)]; else push = s->push;
        if (fabsf(a - s->alpha) >= .03 || (a < .01) != (s->alpha < .01)) [c appendFormat:@" a%.2f", a]; else a = s->alpha;
        if (fabsf(r - s->round) >= .5) [c appendFormat:@" r%@", N(r)]; else r = s->round;
        if (h != s->hidden) [c appendString:h ? @" hidden" : @" shown"];
        if (c.length) [out addObject:[Name(s) stringByAppendingString:c]];
    }
    s->frame = f; s->origin = o; s->alpha = a; s->round = r; s->push = push; s->hidden = h; s->scan = sScan;
    s->closed = h || a < .01;
    if (s->closed) return;
    for (UIView *k in v.subviews) Look(k, s, first, fresh, deep + 1, out);
}

static NSArray<UIWindow *> *Windows(void) {
    SEL s = NSSelectorFromString(@"allWindowsIncludingInternalWindows:onlyVisibleWindows:");
    return [UIWindow respondsToSelector:s] ? ((NSArray *(*)(id, SEL, BOOL, BOOL))objc_msgSend)(UIWindow.class, s, YES, YES) : @[];
}

@interface RGRecordTick : NSObject
@end
static CADisplayLink *sLink;
@implementation RGRecordTick
+ (void)tick:(CADisplayLink *)link {
    static int wait; if (sScan && wait-- > 0) return;
    CFTimeInterval t = CACurrentMediaTime(); BOOL first = !sScan++; sLeft = 4000;
    @autoreleasepool { @try {
        NSMutableArray *out = [NSMutableArray new];
        for (UIWindow *w in Windows()) Look(w, nil, first, NO, 0, out);
        // What was there and isn't, unless what it was in is gone or out of sight itself.
        if (sLeft > 0) for (RGSeen *s in sLive.allObjects) if (s->scan != sScan) {
            RGSeen *p = s.parent;
            if (p && p->scan == sScan && p->closed) continue;
            s->live = NO; [sLive removeObject:s];
            if (!p || p->scan == sScan) [out addObject:[@"-" stringByAppendingString:Name(s)]];
        }
        if (out.count) RGRec([out componentsJoinedByString:@"; "]);
        if (RGInHome) { static NSString *was; NSString *s = RGIconSizeNow(); if (s && ![s isEqualToString:was]) { was = s; RGRec(s); } }
    } @catch (NSException *e) {} }
    // It must not make things stutter that don't: at most a quarter of the time goes into looking.
    wait = (int)((CACurrentMediaTime() - t) * 1000 / 4);
}
@end

static void Begin(void) {
    if (RGRecording) return;
    sText = [NSMutableString new]; sLines = 0; sBegan = CACurrentMediaTime(); sKnown = [NSMapTable weakToStrongObjectsMapTable]; sLive = [NSMutableSet new]; sNumber = sScan = 0;
    RGRecording = YES;
    RGStartTaps();
    sLink = [CADisplayLink displayLinkWithTarget:RGRecordTick.class selector:@selector(tick:)];
    [sLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
static NSString *End(void) {
    if (!RGRecording) return nil;
    [sLink invalidate]; sLink = nil; RGRecording = NO;
    NSString *s = [NSString stringWithFormat:@"-- recorded by %@ from %.3f, %d lines, %d looks%@\n%@", NSBundle.mainBundle.bundleIdentifier, sBegan, sLines, sScan, sText.length > kMost ? @", full" : @"", sText];
    sText = nil; sKnown = nil; sLive = nil;
    return s;
}

// ---------------------------------------------------------------- the app ---

static int sToken; static uint64_t State(void) { uint64_t s = 0; notify_get_state(sToken, &s); return s; }
static void Hand(void) {
    NSString *s = End(); if (!s) return;
    @try { s = [NSString stringWithFormat:@"%@\n%@", RGAppText(), s]; } @catch (NSException *e) {}
    [s writeToFile:[NSTemporaryDirectory() stringByAppendingPathComponent:kFile] atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
static void Ask(void) {
    if (State() != 1) { Hand(); return; }
    if (RGRecording || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    Begin();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 14 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ Hand(); });   // never longer, whatever happened to SpringBoard
}
void RGStartAppRecorder(void) {
    if (![NSBundle.mainBundle.bundlePath hasSuffix:@".app"]) return;
    notify_register_dispatch(kRecordState, &sToken, dispatch_get_main_queue(), ^(int t) { @try { Ask(); } @catch (NSException *e) {} });
    // Opened while it runs, or left.
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { if (State() == 1 && !RGRecording) @try { Ask(); } @catch (NSException *e) {} }];
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { @try { Hand(); } @catch (NSException *e) {} }];
}

// ------------------------------------------------------------ SpringBoard ---

static NSMutableOrderedSet<NSString *> *sApps; static NSDate *sSince;
static void Tell(uint64_t on) {
    static int token; static BOOL have; if (!have) have = notify_register_check(kRecordState, &token) == NOTIFY_STATUS_OK;
    if (have) { notify_set_state(token, on); notify_post(kRecordState); }
}
void RGRecordFront(void) {   // which app is open now
    @try {
        SEL s = NSSelectorFromString(@"_accessibilityFrontMostApplication"); id app = UIApplication.sharedApplication;
        id a = [app respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(app, s) : nil; NSString *b = [a valueForKey:@"bundleIdentifier"];
        if ([b isKindOfClass:NSString.class] && ![sApps containsObject:b]) { [sApps addObject:b]; RGRec([@"open: " stringByAppendingString:b]); }
    } @catch (NSException *e) {}
}
void RGRecordBegin(void) { sApps = [NSMutableOrderedSet new]; sSince = [NSDate dateWithTimeIntervalSinceNow:-1]; Begin(); RGRecordFront(); Tell(1); }
void RGRecordStop(void) { RGRecordFront(); Tell(0); }   // the apps need a moment to write
NSString *RGRecordEnd(void) {
    NSMutableString *all = [NSMutableString stringWithString:End() ?: @""];
    Class c = NSClassFromString(@"LSApplicationProxy"); SEL of = NSSelectorFromString(@"applicationProxyForIdentifier:");
    for (NSString *b in sApps) @try {
        id p = [c respondsToSelector:of] ? ((id (*)(id, SEL, id))objc_msgSend)(c, of, b) : nil; NSURL *home = [p valueForKey:@"dataContainerURL"];
        NSMutableArray *at = [NSMutableArray new];
        if ([home isKindOfClass:NSURL.class]) [at addObject:[home.path stringByAppendingPathComponent:@"tmp"]];
        [at addObjectsFromArray:@[ @"/var/mobile/tmp", @"/var/tmp", @"/tmp", NSTemporaryDirectory() ]];   // apps of iOS without a container
        BOOL found = NO;
        for (NSString *d in at) {
            NSString *f = [d stringByAppendingPathComponent:kFile]; NSDate *made = [NSFileManager.defaultManager attributesOfItemAtPath:f error:nil].fileModificationDate;
            if (!made || [made compare:sSince] == NSOrderedAscending) continue;
            NSString *s = [NSString stringWithContentsOfFile:f encoding:NSUTF8StringEncoding error:nil];
            if (!s) continue;
            [all appendFormat:@"\n==== in the app %@\n%@", b, s]; found = YES; [NSFileManager.defaultManager removeItemAtPath:f error:nil]; break;
        }
        if (!found) [all appendFormat:@"\n==== in the app %@: nothing (Reglass is off there, or it was closed)\n", b];
    } @catch (NSException *e) {}
    return all;
}
