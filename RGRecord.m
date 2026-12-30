// The recorder: for up to thirty seconds everything that moves, comes, goes or fades is written down, with the fingers and
// what Reglass itself does. It runs in SpringBoard (Home and Lock Screen, banners, Control Center, folders, the
// frames of widgets) and in the app that is open (bars, buttons, menus, sheets); SpringBoard puts both together.
// Places, sizes, colours, glass and class names. Of texts only what is written on buttons, tabs, menus and badges, never
// what is in a field, a message or a notification, and nothing of keyboards or the passcode.
#import "RGShared.h"
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>

#define kRecordState "com.stefanncm.reglass.record"   // 1 while it runs
#define kFile @"reglass-record.txt"
#define kMost 400000

BOOL RGRecording;
static NSMutableString *sText; static CFTimeInterval sBegan; static int sLines;

void RGRec(NSString *line) {
    if (!RGRecording || !NSThread.isMainThread || sText.length > kMost) return;
    [sText appendFormat:@"%.0f %@\n", (CACurrentMediaTime() - sBegan) * 1000, line]; sLines++;
}

// ------------------------------------------------------------ what moves ---

@interface RGSeen : NSObject { @public int number, scan; CGRect frame; CGPoint origin; float alpha, round, push, shift; BOOL hidden, closed, live, named; NSString *kind, *text; uint32_t back, line, ink; float edge, shade, weight; const void *picture; NSString *way; }
@property (nonatomic, weak) RGSeen *parent;
@end
@implementation RGSeen
@end

static NSMapTable<UIView *, RGSeen *> *sKnown; static NSMutableSet<RGSeen *> *sLive;
static int sNumber, sScan, sLeft;

static BOOL Secret(NSString *k) {
    for (NSString *n in @[ @"Keyboard", @"UIKB", @"Passcode", @"NumberPad", @"Prediction", @"Candidate", @"Autocorrect", @"RGPillWindow" ]) if ([k containsString:n]) return YES;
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

// How it looks.
static uint32_t Pack(CGColorRef c) {   // as rrggbbaa, 0: none
    if (!c) return 0;
    size_t n = CGColorGetNumberOfComponents(c); const CGFloat *k = CGColorGetComponents(c); if (!k || n < 2) return 1;
    CGFloat q[4] = { k[0], n >= 4 ? k[1] : k[0], n >= 4 ? k[2] : k[0], k[n - 1] }; uint32_t v = 0;
    for (int i = 0; i < 4; i++) v = v << 8 | (uint32_t)lround(MIN(MAX(q[i], 0), 1) * 255);
    return q[3] < .004 ? 0 : v;
}
static BOOL Far(uint32_t a, uint32_t b) { for (int i = 0; i < 32; i += 8) if (abs((int)(a >> i & 255) - (int)(b >> i & 255)) > 5) return YES; return NO; }
static NSString *Hex(uint32_t c) { return c ? [NSString stringWithFormat:@"#%08x", c] : @"none"; }
static BOOL IsButton(UIView *v, NSString *k) {
    if ([v isKindOfClass:UITextField.class] || [v isKindOfClass:UITextView.class]) return NO;
    if ([v isKindOfClass:UIControl.class]) return YES;
    for (NSString *n in @[ @"Button", @"TabBar", @"Segment", @"ContextMenu", @"EditMenu", @"AlertControllerAction", @"Badge", @"RGWord" ]) if ([k containsString:n]) return YES;
    return NO;
}
static NSString *Symbol(UIImage *i) { if (i.isSymbolImage) @try { return [i.imageAsset valueForKey:@"assetName"]; } @catch (NSException *e) {} return nil; }
static NSString *Written(UIView *v) {
    NSString *t = [v isKindOfClass:UILabel.class] ? ((UILabel *)v).text : nil;
    if (!t.length) return nil;
    t = [t stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    return t.length > 40 ? [[t substringToIndex:40] stringByAppendingString:@"..."] : t;
}
static void Looks(UIView *v, CALayer *l, CALayer *p, RGSeen *s, BOOL is, BOOL button, NSMutableString *c) {
    uint32_t back = Pack(p.backgroundColor), line = p.borderWidth > 0 ? Pack(p.borderColor) : 0, ink = 0;
    if ([v isKindOfClass:UILabel.class]) ink = Pack(((UILabel *)v).textColor.CGColor);
    else if ([v isKindOfClass:UIImageView.class] && ((UIImageView *)v).image.renderingMode != UIImageRenderingModeAlwaysOriginal) ink = Pack(v.tintColor.CGColor);
    float edge = p.borderWidth, shade = p.shadowOpacity, weight = 0;
    static Class glass; if (!glass) glass = NSClassFromString(@"MTMaterialView");
    if (glass && [v isKindOfClass:glass]) @try { weight = [[v valueForKey:@"weighting"] floatValue]; } @catch (NSException *e) {}
    id in = l.contents; const void *picture = in && CFGetTypeID((__bridge CFTypeRef)in) == CGImageGetTypeID() ? (__bridge const void *)in : NULL;
    NSMutableString *way = nil;   // what is laid over it
    if (l.compositingFilter || l.filters.count || l.mask) {
        way = [NSMutableString new];
        if (l.compositingFilter) [way appendFormat:@" %@", l.compositingFilter];
        for (id o in l.filters) { [way appendFormat:@" %@", [o respondsToSelector:@selector(name)] ? [o name] : @"?"]; @try { NSNumber *r = [o valueForKey:@"inputRadius"]; if ([r isKindOfClass:NSNumber.class]) [way appendFormat:@" %.1f", r.floatValue]; } @catch (NSException *e) {} }
        if (l.filters.count) @try { id m = [l.filters[0] valueForKey:@"inputColorMatrix"]; if ([m isKindOfClass:NSValue.class]) [way appendFormat:@" matrix %lx", (unsigned long)[m hash] & 0xFFFF]; } @catch (NSException *e) {}
        if (l.mask) [way appendString:@" masked"];
    }
    if ([v isKindOfClass:UIVisualEffectView.class] && ((UIVisualEffectView *)v).effect) { if (!way) way = [NSMutableString new]; [way appendFormat:@" %@", NSStringFromClass(((UIVisualEffectView *)v).effect.class)]; }
    NSString *text = button ? Written(v) : nil;
    if (!is) {
        if (Far(back, s->back)) [c appendFormat:@" back %@", Hex(back)]; else back = s->back;
        if (Far(ink, s->ink)) [c appendFormat:@" colour %@", Hex(ink)]; else ink = s->ink;
        if (Far(line, s->line)) [c appendFormat:@" border %@", Hex(line)]; else line = s->line;
        if (fabsf(edge - s->edge) > .2) [c appendFormat:@" border width %.1f", edge]; else edge = s->edge;
        if (fabsf(shade - s->shade) > .03) [c appendFormat:@" shadow %.2f", shade]; else shade = s->shade;
        if (fabsf(weight - s->weight) > .03) [c appendFormat:@" glass %.2f", weight]; else weight = s->weight;
        if (way != s->way && ![way isEqualToString:s->way]) [c appendFormat:@" effects%@", way ?: @" none"];
        if (picture != s->picture) [c appendFormat:@" picture %@", !picture ? @"gone" : ([v isKindOfClass:UIImageView.class] ? Symbol(((UIImageView *)v).image) : nil) ?: @"new"];
        if (text != s->text && ![text isEqualToString:s->text]) [c appendFormat:@" \"%@\"", text ?: @""];
    } else {
        if (back) [c appendFormat:@" back %@", Hex(back)];
        if (ink) [c appendFormat:@" colour %@", Hex(ink)];
        if (weight) [c appendFormat:@" glass %.2f", weight];
        if (way) [c appendFormat:@" effects%@", way];
        if ([v isKindOfClass:UIImageView.class] && Symbol(((UIImageView *)v).image)) [c appendFormat:@" symbol %@", Symbol(((UIImageView *)v).image)];
        if (text) [c appendFormat:@" \"%@\"", text];
    }
    s->back = back; s->ink = ink; s->line = line; s->edge = edge; s->shade = shade; s->weight = weight; s->way = way; s->picture = picture; s->text = text;
}

static void Look(UIView *v, RGSeen *parent, BOOL first, BOOL fresh, BOOL button, int deep, NSMutableArray *out) {
    if (deep > 45 || sLeft-- <= 0) return;
    CALayer *l = v.layer, *p = l.animationKeys.count ? l.presentationLayer ?: l : l;
    int mods = 0; if (p != l) RGModified(l, &mods);   // those are written down on their own, and already in the presentation layer
    CGRect f = (mods ? l : p).frame; CGPoint o = p.bounds.origin; float a = p.opacity, r = p.cornerRadius, push = p.sublayerTransform.m42; BOOL h = p.hidden;
    RGSeen *s = [sKnown objectForKey:v]; BOOL is = NO;
    if (!s) {
        NSString *k = NSStringFromClass(v.class);
        if (Secret(k)) return;
        s = [RGSeen new]; s->number = ++sNumber; s->kind = k; s->live = YES; is = YES;
        [sKnown setObject:s forKey:v]; [sLive addObject:s];
    } else if (!s->live) { s->live = is = YES; [sLive addObject:s]; }
    s.parent = parent;
    button = IsButton(v, s->kind) || (button && ![v isKindOfClass:UITextField.class] && ![v isKindOfClass:UITextView.class]);
    NSMutableString *looks = [NSMutableString new]; Looks(v, l, p, s, is, button, looks);
    if (is) {
        // All that is new, but of what comes in one piece only the first and what is written on it. At the start the buttons.
        if ((!first && !fresh) || (s->text && !h)) [out addObject:[NSString stringWithFormat:@"%@%@ at %@ %@ %@x%@%@%@", first ? @"" : @"+", Name(s), N(f.origin.x), N(f.origin.y), N(f.size.width), N(f.size.height), h || a < .01 ? @" unseen" : @"", looks]];
        fresh = YES;
    } else {
        NSMutableString *c = [NSMutableString new];
        if (fabs(f.origin.x - s->frame.origin.x) >= .5) [c appendFormat:@" x%@", N(f.origin.x)]; else f.origin.x = s->frame.origin.x;
        if (fabs(f.origin.y - s->frame.origin.y) >= .5) [c appendFormat:@" y%@", N(f.origin.y)]; else f.origin.y = s->frame.origin.y;
        if (fabs(f.size.width - s->frame.size.width) >= .5) [c appendFormat:@" w%@", N(f.size.width)]; else f.size.width = s->frame.size.width;
        if (fabs(f.size.height - s->frame.size.height) >= .5) [c appendFormat:@" h%@", N(f.size.height)]; else f.size.height = s->frame.size.height;
        if (hypot(o.x - s->origin.x, o.y - s->origin.y) >= .5) [c appendFormat:@" scrolled %@,%@", N(o.x), N(o.y)]; else o = s->origin;
        if (fabsf(push - s->push) >= .5) [c appendFormat:@" pushed %@", N(push)]; else push = s->push;
        int many = 0; float shift = RGModified(l, &many);
        if (fabsf(shift - s->shift) >= .5) { [c appendFormat:@" shown lower by %@", N(shift)]; s->shift = shift; }
        if (fabsf(a - s->alpha) >= .03 || (a < .01) != (s->alpha < .01)) [c appendFormat:@" a%.2f", a]; else a = s->alpha;
        if (fabsf(r - s->round) >= .5) [c appendFormat:@" r%@", N(r)]; else r = s->round;
        if (h != s->hidden) [c appendString:h ? @" hidden" : @" shown"];
        [c appendString:looks];
        if (c.length) [out addObject:[Name(s) stringByAppendingString:c]];
    }
    s->frame = f; s->origin = o; s->alpha = a; s->round = r; s->push = push; s->hidden = h; s->scan = sScan;
    s->closed = h || a < .01;
    if (s->closed) return;
    for (UIView *k in v.subviews) Look(k, s, first, fresh, button, deep + 1, out);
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
        for (UIWindow *w in Windows()) Look(w, nil, first, NO, NO, 0, out);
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

static NSString *(^sNote)(void);   // how things are built here, put before what moved
static int sToken; static uint64_t State(void) { uint64_t s = 0; notify_get_state(sToken, &s); return s; }
// The page of a screenshot is a process of its own that gave nothing at first: how far it came is told in single bits, which
// need no file, and its part is also laid on the clipboard, which the report takes a moment later anyway.
void RGShot(int bit) { if (RGIsScreenshots()) @try { uint64_t s = RGGetState(kRGShot); if (!(s >> bit & 1)) RGSetState(kRGShot, s | 1ULL << bit); } @catch (NSException *e) {} }
static BOOL sAsked;
static void Hand(void) {
    NSString *s = End(); BOOL shot = RGIsScreenshots();
    if (shot) { if (!sAsked) return; sAsked = NO; s = s ?: @"-- recorded by com.apple.ScreenshotServicesService: only the page, nothing of what moved\n"; RGShot(7); }
    if (!s || (!sLines && ![NSBundle.mainBundle.bundlePath hasSuffix:@".app"])) return;   // a helper that waits, unseen
    @try { s = [NSString stringWithFormat:@"%@\n%@", sNote ? sNote() : @"", s]; } @catch (NSException *e) { s = [NSString stringWithFormat:@"%@ %@\n%@", e.name, e.reason, s]; }
    if (shot) {
        s = [NSString stringWithFormat:@"%@\nits folder %@\n", s, NSTemporaryDirectory()];
        @try { UIPasteboard.generalPasteboard.string = [kFile stringByAppendingFormat:@"\n%@", s]; RGShot(8); } @catch (NSException *e) {}
    }
    if ([s writeToFile:[NSTemporaryDirectory() stringByAppendingPathComponent:kFile] atomically:YES encoding:NSUTF8StringEncoding error:nil]) RGShot(9);
    // Sileo and others of the jailbreak have no folder of their own, and theirs may be anywhere.
    if ([NSBundle.mainBundle.bundlePath hasSuffix:@".app"] && ![NSTemporaryDirectory() containsString:@"/Containers/Data/"])
        [s writeToFile:[@"/var/tmp" stringByAppendingPathComponent:kFile] atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
static void Ask(void) {
    if (State() != 1) { Hand(); return; }
    if (RGRecording) return;
    if (RGIsScreenshots()) {   // it is shown inside SpringBoard: its windows may come later than it does, and it may never count as active
        static BOOL later; sAsked = YES; RGShot(3);
        if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive) RGShot(4);
        if (!Windows().count) {
            if (!later) { later = YES; dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), dispatch_get_main_queue(), ^{ later = NO; if (State() == 1) @try { Ask(); } @catch (NSException *e) {} }); }
            return;
        }
        RGShot(5);
    } else if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive || !Windows().count) return;
    Begin(); RGShot(6);
    static int turn; int mine = ++turn;   // one that was stopped sooner doesn't end the next
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 33 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ if (mine == turn) Hand(); });   // never longer, whatever happened to SpringBoard
}
void RGStartAppRecorder(NSString *(^note)(void)) {   // also for iOS's helpers: share sheet, search, the Customise page, the keyboard's own process
    if (sNote) return;
    sNote = [note copy];
    notify_register_dispatch(kRecordState, &sToken, dispatch_get_main_queue(), ^(int t) { @try { Ask(); } @catch (NSException *e) {} });
    if (RGIsScreenshots()) dispatch_async(dispatch_get_main_queue(), ^{ if (State() == 1) @try { Ask(); } @catch (NSException *e) {} });   // started by a screenshot while it runs
    // Opened while it runs, or left.
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { if (State() == 1 && !RGRecording) @try { Ask(); } @catch (NSException *e) {} }];
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { @try { Hand(); } @catch (NSException *e) {} }];
}

// What the parts of the page can be told to do, by name: nobody has written that down for iOS 17.
NSString *RGClassNames(NSString *prefix) {
    unsigned int n = 0; Class *all = objc_copyClassList(&n); NSMutableString *s = [NSMutableString new];
    NSMutableArray<NSString *> *names = [NSMutableArray new];
    for (unsigned int i = 0; i < n; i++) { NSString *k = @(class_getName(all[i])); if ([k hasPrefix:prefix]) [names addObject:k]; }
    free(all);
    for (NSString *k in [names sortedArrayUsingSelector:@selector(compare:)]) {
        Class c = NSClassFromString(k); if (!c) continue;
        BOOL page = NO; for (Class x = c; x; x = class_getSuperclass(x)) if (x == UIResponder.class || x == UIGestureRecognizer.class || x == UIBarItem.class) page = YES;
        [s appendFormat:@"\n%@ : %@", k, NSStringFromClass(class_getSuperclass(c))];
        if (!page || s.length > 160000) continue;
        unsigned int m = 0; Ivar *vars = class_copyIvarList(c, &m);
        for (unsigned int i = 0; i < m; i++) [s appendFormat:@" %s", ivar_getName(vars[i]) ?: "?"];
        free(vars); [s appendString:@"\n "];
        for (int side = 0; side < 2; side++) {
            Method *ways = class_copyMethodList(side ? object_getClass(c) : c, &m);
            for (unsigned int i = 0; i < m; i++) { char back[24]; method_getReturnType(ways[i], back, sizeof back); back[23] = 0; [s appendFormat:@" %s%@(%s)", side ? "+" : "", NSStringFromSelector(method_getName(ways[i])), back]; }
            free(ways);
        }
    }
    return s;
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
void RGRecordBegin(void) {
    RGSetState(kRGShot, RGGetState(kRGShot) & 7);
    sApps = [NSMutableOrderedSet new]; sSince = [NSDate dateWithTimeIntervalSinceNow:-1]; Begin(); RGRecordFront(); Tell(1); }
void RGRecordStop(void) { RGRecordFront(); Tell(0); }   // the apps need a moment to write
NSString *RGRecordEnd(void) {
    NSMutableString *all = [NSMutableString stringWithString:End() ?: @""];
    // Each left its part in its own folder.
    NSFileManager *m = NSFileManager.defaultManager; NSMutableArray<NSString *> *at = [@[ @"/var/mobile/tmp", @"/var/tmp", @"/tmp", NSTemporaryDirectory() ] mutableCopy];   // those of iOS without one
    for (NSString *k in @[ @"Application", @"PluginKitPlugin", @"InternalDaemon" ]) {
        NSString *d = [@"/var/mobile/Containers/Data/" stringByAppendingString:k];
        for (NSString *n in [m contentsOfDirectoryAtPath:d error:nil]) [at addObject:[NSString stringWithFormat:@"%@/%@/tmp", d, n]];
    }
    NSMutableString *found = [NSMutableString new];
    for (NSString *d in at) @try {
        NSString *f = [d stringByAppendingPathComponent:kFile]; NSDate *made = [m attributesOfItemAtPath:f error:nil].fileModificationDate;
        if (!made) continue;
        NSString *s = [made compare:sSince] == NSOrderedAscending ? nil : [NSString stringWithContentsOfFile:f encoding:NSUTF8StringEncoding error:nil];
        [m removeItemAtPath:f error:nil];
        if (s && ![found containsString:s]) [found appendFormat:@"\n==== in an app\n%@", s];
    } @catch (NSException *e) {}
    uint64_t shot = RGGetState(kRGShot);
    if (shot) {
        NSString *s = shot >> 8 & 1 ? UIPasteboard.generalPasteboard.string : nil;
        if ([s hasPrefix:kFile] && ![found containsString:@"recorded by com.apple.ScreenshotServicesService"]) [found appendFormat:@"\n==== in an app\n%@", s];
        [all appendFormat:@"\nscreenshot page:"]; int i = 0;
        for (NSString *n in @[ @"loaded", @"allowed", @"not paused", @"asked", @"active", @"windows", @"began", @"ended", @"clipboard", @"file" ]) [all appendFormat:@" %@ %d", n, (int)(shot >> i++ & 1)];
        [all appendString:@"\n"];
    } else [all appendString:@"\nscreenshot page: no sign of Reglass there\n"];
    for (NSString *b in sApps) if (![found containsString:[@"recorded by " stringByAppendingString:b]]) [all appendFormat:@"\n==== %@: nothing from it (Reglass is off there, or it was closed)\n", b];
    [all appendString:found];
    return all;
}
