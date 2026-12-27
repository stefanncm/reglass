// The keyboard, looks only: rounder keys in one colour without the dark line under them, a grey
// shift key, an arrow on the return key, no word on the space bar, round upper corners.
// iOS draws every key from a list of "traits" (shape, colours, effects). Those are changed before
// it draws; no view is added, and nothing here sees touches or text.
// Since iOS 17 a helper of iOS (InputUI) draws the keyboard for all apps; before, each app did.
#import "RGShared.h"
#import <notify.h>
#import <sys/utsname.h>
#import <objc/runtime.h>

#define kKeys   "com.stefanncm.reglass.keyboard"   // crash counter; SpringBoard keeps it alive
#define kAskKeys "com.stefanncm.reglass.describekeys"
#define TRY(...) @try { __VA_ARGS__; } @catch (NSException *e) { Failed(e); }

@interface NSObject (RGKeys)
- (BOOL)_popupStyleForKey:(id)k;
- (BOOL)_popupMenuStyleForKey:(id)k;
- (id)controlKeyTraits;
- (id)defaultKeyBackgroundColorName;
- (id)controlKeyForegroundColorName;
- (NSString *)displayString;
- (BOOL)colorDetectMode;
- (CGContextRef)context;
- (double)textOpacity;
- (id)geometry;
- (id)symbolStyle;
- (NSArray *)renderEffects;
- (void)removeAllRenderEffects;
- (double)roundRectRadius;
- (void)setRoundRectRadius:(double)r;
- (double)layeredBackgroundRoundRectRadius;
- (void)setLayeredBackgroundRoundRectRadius:(double)r;
- (double)layeredForegroundRoundRectRadius;
- (void)setLayeredForegroundRoundRectRadius:(double)r;
- (void)setHashString:(NSString *)s;
- (NSString *)hashString;
@end

static int Int(id o, NSString *sel) {   // -1: it has no such answer
    SEL s = NSSelectorFromString(sel);
    return [o respondsToSelector:s] ? ((int (*)(id, SEL))[o methodForSelector:s])(o, s) : -1;
}

static BOOL sHooked, sPaused, sShown;
static NSString *sError, *sHooks = @"";
static NSMutableDictionary *sSeen;   // for the diagnostics

static BOOL On(void) { return RG.enabled && RG.keyboard && !sPaused; }
static void Failed(NSException *e) { sError = [NSString stringWithFormat:@"%@ %@", e.name, e.reason]; sPaused = YES; }   // iOS's own keyboard from here on

// ---------------------------------------------------------------- safe mode ---

// The first key drawn counts, two seconds later it is uncounted. Two times in a row without the
// second: the keyboard stays iOS's own, in every app, until "Try Paused Apps Again" or a respring.
static uint64_t Counter(BOOL write, uint64_t n) {
    int token; uint64_t s = 0;
    if (notify_register_check(kKeys, &token) != NOTIFY_STATUS_OK) return 0;
    if (write) notify_set_state(token, n); else notify_get_state(token, &s);
    notify_cancel(token);
    return s;
}

void RGKeyboardRelay(int retry) {   // in SpringBoard; the counter lives as long as this token
    static int token, last = -1;
    if (last == -1 && notify_register_check(kKeys, &token) != NOTIFY_STATUS_OK) return;
    if (retry != last) { last = retry; notify_set_state(token, 0); }
}

static void Working(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Counter(YES, Counter(NO, 0) + 1);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ Counter(YES, 0); });
    });
}

// --------------------------------------------------------------------- keys ---

// The layouts of an iPhone keyboard; not the passcode's, CarPlay's or the emoji page.
static BOOL Ours(id factory) {
    if (!On()) return NO;
    static Class phone, ten, pad; static NSMutableDictionary *known; static dispatch_once_t once;
    dispatch_once(&once, ^{ phone = NSClassFromString(@"UIKBRenderFactoryiPhone"); ten = NSClassFromString(@"UIKBRenderFactory10Key"); pad = NSClassFromString(@"UIKBRenderFactoryNumberPad"); known = [NSMutableDictionary new]; });
    NSString *k = NSStringFromClass([factory class]);
    @synchronized (known) {
        NSNumber *y = known[k];
        if (!y) {
            BOOL ok = [factory isKindOfClass:phone] || [factory isKindOfClass:ten] || [factory isKindOfClass:pad];
            for (NSString *no in @[ @"iPad", @"Car", @"Monolith", @"Passcode", @"Emoji", @"HWR", @"Candidates" ]) if ([k containsString:no]) ok = NO;
            known[k] = y = @(ok);
        }
        return y.boolValue;
    }
}

static BOOL Named(id key, NSString *what) {
    id n = [key respondsToSelector:@selector(name)] ? [key name] : nil;
    return [n isKindOfClass:NSString.class] && [[n lowercaseString] containsString:what];
}

// Only where the key says "return": "search", "send", "go" stay words.
static BOOL PlainReturn(void) {
    Class c = NSClassFromString(@"UIKeyboardImpl");
    id i = [c respondsToSelector:NSSelectorFromString(@"activeInstance")] ? [c valueForKey:@"activeInstance"] : nil;
    return Int(i, @"returnKeyType") == 0;
}

static NSString *Mark(void) { return [NSString stringWithFormat:@"-RG%s%@", RG_VERSION, PlainReturn() ? @"a" : @""]; }
static id Marked(id s) {
    if (!On() || ![s isKindOfClass:NSString.class] || ![s length] || [s containsString:@"-RG"]) return s;
    return [s stringByAppendingString:Mark()];
}

static void Note(id factory, id key, id t, NSString *before) {
    if (!RG.diagnostics) return;
    NSMutableString *s = [NSMutableString stringWithFormat:@"kind %d/%d %@ -> r%.1f effects", Int(key, @"interactionType"), Int(key, @"displayType"), before, [[t geometry] roundRectRadius]];
    for (NSObject *e in [t renderEffects]) [s appendFormat:@" %@", e.class];
    for (NSString *k in @[ @"backgroundGradient", @"layeredBackgroundGradient", @"layeredForegroundGradient" ]) { id g = [t valueForKey:k]; if (g) [s appendFormat:@" %@ %@", [k substringToIndex:k.length - 8], [g valueForKey:@"flatColorName"]]; }
    [s appendFormat:@" text %@ blend %@ flags %@", [[t symbolStyle] valueForKey:@"textColor"], [t valueForKey:@"blendForm"], [[t valueForKey:@"renderFlags"] componentsJoinedByString:@","]];
    @synchronized (sSeen) { if (sSeen.count < 70) sSeen[[NSString stringWithFormat:@"%@ %@ s%d", [factory class], [key respondsToSelector:@selector(name)] ? [key name] : @"?", Int(key, @"state")]] = s; }
}

static void Change(id factory, id key, id t) {
    if (!t || !key || !Ours(factory)) return;
    // The balloon over a letter and the lists of accents keep their shape.
    if ([factory respondsToSelector:@selector(_popupStyleForKey:)] && [factory _popupStyleForKey:key]) return;
    if ([factory respondsToSelector:@selector(_popupMenuStyleForKey:)] && [factory _popupMenuStyleForKey:key]) return;
    Working();
    id g = [t geometry];
    double r = [g roundRectRadius];
    NSString *before = [NSString stringWithFormat:@"r%.1f/%.1f/%.1f effects %d", r, [g layeredBackgroundRoundRectRadius], [g layeredForegroundRoundRectRadius], (int)[t renderEffects].count];
    if (r > 0 && r < 8.5) [g setRoundRectRadius:8.5];
    r = [g layeredBackgroundRoundRectRadius]; if (r > 0 && r < 8.5) [g setLayeredBackgroundRoundRectRadius:8.5];
    r = [g layeredForegroundRoundRectRadius]; if (r > 0 && r < 8.5) [g setLayeredForegroundRoundRectRadius:8.5];
    [t removeAllRenderEffects];
    // Shift that is on: iOS makes its arrow black, for the white key it draws then.
    if (Named(key, @"shift-key") && [factory respondsToSelector:@selector(controlKeyForegroundColorName)]) [[t symbolStyle] setValue:[factory controlKeyForegroundColorName] forKey:@"textColor"];
    if ([t hashString]) [t setHashString:Marked([t hashString])];
    Note(factory, key, t, before);
}

%group Traits
%hook UIKBRenderFactory
- (id)traitsForKey:(id)key onKeyplane:(id)plane { id t = %orig; TRY(Change(self, key, t)); return t; }
- (id)controlKeyBackgroundColorName { @try { if (Ours(self)) return [(id)self defaultKeyBackgroundColorName]; } @catch (NSException *e) { Failed(e); } return %orig; }
%end
%end

// What iOS writes on the space bar and the return key, in the language of the keyboard. It changes
// the word again after it made the list of what to draw, so it is caught while being drawn.
static NSMutableSet *sSpace, *sReturn;
static int sSpaceDrawn, sReturnDrawn;
static void Learn(id key, id contents) {
    NSMutableSet *set = Named(key, @"space-key") && !Named(key, @"backspace") ? sSpace : Named(key, @"return-key") && PlainReturn() ? sReturn : nil;
    if (!set) return;
    for (id o in @[ key, contents ?: key ]) {
        NSString *w = [o respondsToSelector:@selector(displayString)] ? [o displayString] : nil;
        if ([w isKindOfClass:NSString.class] && w.length > 1) @synchronized (sSpace) { [set addObject:[w lowercaseString]]; }
    }
}
static BOOL Is(NSMutableSet *set, NSString *w) { @synchronized (sSpace) { return [w isKindOfClass:NSString.class] && [set containsObject:w.lowercaseString]; } }

static BOOL DrawArrow(id renderer, CGRect r, id style) {
    CGContextRef c = [renderer context];
    UIImage *i = [UIImage systemImageNamed:@"return" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightRegular]];
    if (!c || !i || CGRectIsEmpty(r) || CGRectIsInfinite(r)) return NO;
    double o = [style textOpacity];
    BOOL black = [[[style valueForKey:@"textColor"] description] containsString:@"Black"];
    i = [i imageWithTintColor:[UIColor colorWithWhite:black ? 0 : 1 alpha:o > 0 && o < 1 ? o : 1] renderingMode:UIImageRenderingModeAlwaysOriginal];
    CGRect at = CGRectMake(CGRectGetMidX(r) - i.size.width / 2, CGRectGetMidY(r) - i.size.height / 2, i.size.width, i.size.height);
    CGContextSaveGState(c);
    if (CGContextGetCTM(c).d > 0) { CGContextTranslateCTM(c, 0, 2 * CGRectGetMidY(r)); CGContextScaleCTM(c, 1, -1); }
    UIGraphicsPushContext(c);
    [i drawInRect:at];
    UIGraphicsPopContext();
    CGContextRestoreGState(c);
    return YES;
}

%group Contents
%hook UIKBRenderFactory
- (id)displayContentsForKey:(id)key { id c = %orig; TRY(if (Ours(self)) Learn(key, c)); return c; }
%end
%hook UIKBRenderer
- (BOOL)_drawKeyString:(NSString *)w inRect:(CGRect)r withStyle:(id)style {
    @try {
        if (On() && !([(id)self respondsToSelector:@selector(colorDetectMode)] && [(id)self colorDetectMode])) {
            if (Is(sSpace, w)) { sSpaceDrawn++; return YES; }
            if (Is(sReturn, w) && PlainReturn() && DrawArrow(self, r, style)) { sReturnDrawn++; return YES; }
        }
    } @catch (NSException *e) { Failed(e); }
    return %orig;
}
%end
%end

%group Shift   // on or locked: the arrow is filled, the key stays as the others
%hook UIKBRenderFactoryiPhone
- (id)shiftedControlKeyTraits { return Ours(self) ? [(id)self controlKeyTraits] : %orig; }
- (id)shiftLockControlKeyTraits { return Ours(self) ? [(id)self controlKeyTraits] : %orig; }
%end
%end

// iOS keeps pictures of its keys, also over a restart. Ours get names of their own: iOS's aren't
// shown in their place, and none of ours stay behind when Reglass is off or gone.
static id MarkedAll(id keys) {
    if (![keys isKindOfClass:NSArray.class]) return Marked(keys);
    NSMutableArray *a = [NSMutableArray new];
    for (id k in keys) [a addObject:Marked(k)];
    return a;
}
%group Pictures
%hook UIKBKeyView
- (id)cacheKeysForRenderFlags:(id)f { return MarkedAll(%orig); }
- (id)cacheKey { return Marked(%orig); }
%end
%hook UIKBKeyplaneView
- (id)cacheKeysForRenderFlags:(id)f { return MarkedAll(%orig); }
- (id)cacheKey { return Marked(%orig); }
%end
%end

// ------------------------------------------------------------------- corners ---

// iOS 27 rounds the top of everything together: the keys, the suggestions, a bar above them. Here
// each of those has its own background, and the bar is in another window. Only what is topmost is
// rounded. Not iOS's blurred view itself but the plain one around it: GlassKit 27 draws an
// edge around blurred views that are round.
static NSHashTable *sWindows, *sRounded;
static NSString *sTop;
static __weak UIToolbar *sNotes;
static const char kGlass;

static BOOL Is2(UIView *v, NSString *c) { Class k = NSClassFromString(c); return k && [v isKindOfClass:k]; }
static BOOL Seen(UIView *v) { return !v.hidden && v.alpha > .01 && v.bounds.size.height > 1; }

static void Round(UIView *v, CGFloat r) {
    if (r > 0 ? v.layer.cornerRadius == r && v.clipsToBounds : ![sRounded containsObject:v]) return;
    if (r > 0) [sRounded addObject:v]; else [sRounded removeObject:v];
    v.layer.cornerRadius = r;
    v.layer.cornerCurve = kCACornerCurveContinuous;
    v.layer.maskedCorners = r > 0 ? kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner : 15;
    v.clipsToBounds = r > 0;
}

static UIToolbar *BarOf(UIView *v, int depth) {
    if ([v isKindOfClass:UIToolbar.class]) return Seen(v) ? (UIToolbar *)v : nil;
    if (depth > 0) for (UIView *k in v.subviews) { UIToolbar *b = BarOf(k, depth - 1); if (b) return b; }
    return nil;
}

static void Backs(UIView *v, NSMutableArray *out, int depth) {
    if (!Seen(v)) return;
    if (Is2(v, @"UIKBInputBackdropView")) { [out addObject:v]; return; }
    if (depth > 0) for (UIView *k in v.subviews) Backs(k, out, depth - 1);
}

// The tools above the keyboard in Notes: a glass capsule of its own, as on iOS 27. The buttons are
// iOS's; they only sit a little higher, so there is room under the glass.
static void NotesBar(UIView *v) {
    UIToolbar *b = BarOf(v, 3);
    UIView *box = b.superview;
    if (!b || !box || box == v.superview) return;
    RGGlassView *g = objc_getAssociatedObject(b, &kGlass);
    if (!g) { g = [[RGGlassView alloc] initWithStyle:RGStyleGlass]; objc_setAssociatedObject(b, &kGlass, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    CGSize z = b.bounds.size;
    CGRect f = CGRectMake(10, (z.height - 48) / 2, z.width - 20, 48);
    if (g.superview != b) [b insertSubview:g atIndex:0];
    if (!CGRectEqualToRect(g.frame, f)) g.frame = f;
    for (UIView *k in b.subviews) if (Is2(k, @"_UIBarBackground") && !k.hidden) k.hidden = YES;
    if (b.backgroundColor && CGColorGetAlpha(b.backgroundColor.CGColor) > 0) b.backgroundColor = UIColor.clearColor;
    if (b.clipsToBounds) b.clipsToBounds = NO;
    for (UIView *u = box; u; u = u.superview) { if (u.clipsToBounds) u.clipsToBounds = NO; if (u == v) break; }
    UIView *moved = box == v ? b : box;
    if (CGAffineTransformIsIdentity(moved.transform)) moved.transform = CGAffineTransformMakeTranslation(0, -12);   // 10 between the glass and the keyboard
    sNotes = b;
}

// The suggested words are grey there.
static void Words(UIView *v, int depth) {
    if (Is2(v, @"TUIPredictionViewCell")) { for (UIView *k in v.subviews) if ([k isKindOfClass:UIScrollView.class] && fabs(k.alpha - .68) > .01 && k.alpha > .99) k.alpha = .68; return; }
    if (depth > 0) for (UIView *k in v.subviews) Words(k, depth - 1);
}

static void Corners(void) {
    if (!On() || !sWindows.count) return;
    NSMutableArray<UIView *> *all = [NSMutableArray new];
    for (UIWindow *w in sWindows.allObjects) {
        if (w.hidden) continue;
        for (UIView *box in w.subviews) for (UIView *host in box.subviews) {
            if (!Is2(host, @"UIInputSetHostView") || !Seen(host)) continue;
            Backs(host, all, 3);
            for (UIView *v in host.subviews) {   // the bar of the app
                if (Is2(v, @"TUISystemInputAssistantView") && Seen(v)) Words(v, 8);
                CGSize z = v.bounds.size;
                if (!Seen(v) || z.height < 30 || z.height > 120 || z.width < host.bounds.size.width - 1 || [NSStringFromClass(v.class) containsString:@"Keyboard"] || [NSStringFromClass(v.class) hasPrefix:@"TUI"] || [all containsObject:v]) continue;
                if (Is2(v, @"ICNoteEditorInputAccessoryView")) { NotesBar(v); continue; }
                UIToolbar *b = BarOf(v, 3);
                if (Is2(v, @"UIInputView") || (b && b.bounds.size.width > z.width - 1)) [all addObject:v];
            }
        }
    }
    CGFloat top = CGFLOAT_MAX;
    for (UIView *v in all) top = MIN(top, [v convertRect:v.bounds toView:nil].origin.y);
    sTop = @"";
    for (UIView *v in all) {
        CGRect r = [v convertRect:v.bounds toView:nil];
        // Straight under the keys' own corners a small curve, so it stays clear of the first key.
        CGFloat want = r.origin.y > top + 1 || r.size.width < r.size.height * .8 ? 0 : r.size.height > 120 ? 18 : 27;
        Round(v, want);
        if (RG.diagnostics) sTop = [sTop stringByAppendingFormat:@"%@ y%.0f h%.0f -> %.0f; ", v.class, r.origin.y, r.size.height, want];
    }
    for (UIView *v in sRounded.allObjects) if (![all containsObject:v]) Round(v, 0);
}

// The raised bar of Notes reaches out of its place, where iOS wouldn't look for a button. Only
// what iOS found nothing for is looked up again; everything else stays its answer.
%group Reach
%hook UIInputSetHostView
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
    UIView *hit = %orig;
    UIToolbar *b = sNotes;
    if (hit || p.y >= 0 || !b || !On() || !Seen(b) || ![b isDescendantOfView:(UIView *)self]) return hit;
    UIView *box = b.superview;   // with the button at the right, which isn't in the bar
    CGPoint q = [box convertPoint:p fromView:(UIView *)self];
    return CGRectContainsPoint(box.bounds, q) ? [box hitTest:q withEvent:e] : nil;
}
%end
%end

%group Back
%hook UIKBInputBackdropView
- (void)layoutInputBackdropToFullWithRect:(CGRect)r { %orig; TRY(if (((UIView *)self).window) [sWindows addObject:((UIView *)self).window]); }
%end
%end

// ------------------------------------------------------------------- start ---

static BOOL Owns(NSString *cls, NSString *sel, unsigned args) {
    Class c = NSClassFromString(cls); SEL s = NSSelectorFromString(sel);
    unsigned n = 0; BOOL ok = NO;
    Method *m = class_copyMethodList(c, &n);
    for (unsigned i = 0; i < n; i++) if (method_getName(m[i]) == s && method_getNumberOfArguments(m[i]) == args + 2) ok = YES;
    free(m);
    return ok;
}

static void Hook(void) {
    if (sHooked || !On()) return;
    sHooked = YES;
    sSeen = [NSMutableDictionary new];
    sSpace = [NSMutableSet new]; sReturn = [NSMutableSet new];
    sWindows = [NSHashTable weakObjectsHashTable]; sRounded = [NSHashTable weakObjectsHashTable];
    // Without names of their own for the pictures, none of the keys may change.
    BOOL names = YES;
    for (NSString *c in @[ @"UIKBKeyView", @"UIKBKeyplaneView" ]) names = names && Owns(c, @"cacheKeysForRenderFlags:", 1) && Owns(c, @"cacheKey", 0);
    BOOL traits = Owns(@"UIKBRenderFactory", @"traitsForKey:onKeyplane:", 2) && Owns(@"UIKBRenderFactory", @"controlKeyBackgroundColorName", 0);
    if (names && traits) {
        %init(Pictures); %init(Traits); sHooks = @"keys ";
        if (Owns(@"UIKBRenderFactory", @"displayContentsForKey:", 1) && Owns(@"UIKBRenderer", @"_drawKeyString:inRect:withStyle:", 3)) { %init(Contents); sHooks = [sHooks stringByAppendingString:@"words "]; }
        if (Owns(@"UIKBRenderFactoryiPhone", @"shiftedControlKeyTraits", 0) && Owns(@"UIKBRenderFactoryiPhone", @"shiftLockControlKeyTraits", 0)) { %init(Shift); sHooks = [sHooks stringByAppendingString:@"shift "]; }
    } else sHooks = [NSString stringWithFormat:@"no keys (%d %d) ", names, traits];
    if (Owns(@"UIKBInputBackdropView", @"layoutInputBackdropToFullWithRect:", 1)) { %init(Back); sHooks = [sHooks stringByAppendingString:@"back "]; }
    if (Owns(@"UIInputSetHostView", @"hitTest:withEvent:", 2) && [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.mobilenotes"]) %init(Reach);
}

static NSArray<UIWindow *> *AllWindows(void) {
    SEL s = NSSelectorFromString(@"allWindowsIncludingInternalWindows:onlyVisibleWindows:");
    if (![UIWindow respondsToSelector:s]) return @[];
    return ((NSArray *(*)(id, SEL, BOOL, BOOL))[UIWindow methodForSelector:s])(UIWindow.class, s, YES, YES);
}

static void Look(void) {
    for (UIWindow *w in AllWindows()) { NSString *k = NSStringFromClass(w.class); if ([k containsString:@"RemoteKeyboard"] || [k containsString:@"TextEffects"]) [sWindows addObject:w]; }
}

BOOL RGIsKeyboardHelper(void) {   // not on iPads, like the rest
    struct utsname device;
    return [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.InputUI"] && (uname(&device) != 0 || strncmp(device.machine, "iPad", 4) != 0);
}

void RGStartKeyboard(void) {
    sPaused = Counter(NO, 0) >= 2;
    Hook();
    [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardWillShowNotification object:nil queue:nil usingBlock:^(NSNotification *n) { TRY(Look()); }];
    [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardDidShowNotification object:nil queue:nil usingBlock:^(NSNotification *n) { sShown = YES; TRY(Look()); }];
    [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardDidHideNotification object:nil queue:nil usingBlock:^(NSNotification *n) { sShown = NO; }];
    // Just before a frame goes to the screen; nothing to do while there is no keyboard.
    CFRunLoopObserverRef o = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting, true, 1000010, ^(CFRunLoopObserverRef x, CFRunLoopActivity a) { if (sWindows.count) TRY(Corners()); });
    CFRunLoopAddObserver(CFRunLoopGetMain(), o, kCFRunLoopCommonModes);
    CFRelease(o);
}

// ------------------------------------------------------------- diagnostics ---

// What draws the keyboard and how: names of keys and colours, never what was typed.
static NSString *Text(void) {
    NSMutableString *s = [NSMutableString stringWithFormat:@"Reglass %s keyboard, in %@, hooks %@paused %d count %d error %@\n", RG_VERSION, NSBundle.mainBundle.bundleIdentifier, sHooks, sPaused, (int)Counter(NO, 0), sError];
    @synchronized (sSpace) { [s appendFormat:@"words known %d %d drawn %d %d\ntop: %@\n", (int)sSpace.count, (int)sReturn.count, sSpaceDrawn, sReturnDrawn, sTop]; }
    @synchronized (sSeen) { for (NSString *k in [sSeen.allKeys sortedArrayUsingSelector:@selector(compare:)]) [s appendFormat:@"%@: %@\n", k, sSeen[k]]; }
    for (UIWindow *w in AllWindows()) {
        NSString *k = NSStringFromClass(w.class);
        if (RGIsKeyboardHelper() || [k containsString:@"Keyboard"] || [k containsString:@"TextEffects"]) [s appendFormat:@"\n-- window %@\n%@", k, RGDescribeView(w)];
    }
    return s;
}

NSString *RGKeyboardNote(void) { return sShown ? Text() : nil; }

// Only when this app doesn't draw its keyboard itself.
void RGAskKeyboard(void) {
    if (sShown && !sSeen.count) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{ notify_post(kAskKeys); });
}

void RGStartKeyboardHelper(void) {
    RGStartKeyboard();
    int a, b;
    notify_register_dispatch(kRGUpdated, &a, dispatch_get_main_queue(), ^(int t) { RGLoadSettings(); if (Counter(NO, 0) == 0 && !sError) sPaused = NO; Hook(); });
    notify_register_dispatch(kAskKeys, &b, dispatch_get_main_queue(), ^(int t) { if (RG.diagnostics) TRY(UIPasteboard.generalPasteboard.string = Text()); });
}
