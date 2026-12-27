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
- (double)symbolImageControlKeyFontSize;
- (CGPoint)symbolImageControlKeyOffset;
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
- (void)setUsesSymbolImage:(BOOL)y;
- (void)setFontSizeForSymbolImage:(double)s;
- (void)setTextOffset:(CGPoint)p;
- (void)setDisplayString:(NSString *)s;
- (void)setDisplayStringImage:(NSString *)s;
- (void)setHashString:(NSString *)s;
- (NSString *)hashString;
- (UIView *)inputBackdropFullView;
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
static BOOL Arrow(id key) { return Named(key, @"return-key") && PlainReturn(); }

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
    if (Arrow(key)) {
        id s = [t symbolStyle];
        [s setUsesSymbolImage:YES];
        if ([factory respondsToSelector:@selector(symbolImageControlKeyFontSize)]) [s setFontSizeForSymbolImage:[factory symbolImageControlKeyFontSize]];
        if ([factory respondsToSelector:@selector(symbolImageControlKeyOffset)]) [s setTextOffset:[factory symbolImageControlKeyOffset]];
    }
    if ([t hashString]) [t setHashString:Marked([t hashString])];
    Note(factory, key, t, before);
}

%group Traits
%hook UIKBRenderFactory
- (id)traitsForKey:(id)key onKeyplane:(id)plane { id t = %orig; TRY(Change(self, key, t)); return t; }
- (id)controlKeyBackgroundColorName { @try { if (Ours(self)) return [(id)self defaultKeyBackgroundColorName]; } @catch (NSException *e) { Failed(e); } return %orig; }
%end
%end

%group Contents
%hook UIKBRenderFactory
- (id)displayContentsForKey:(id)key {
    id c = %orig;
    TRY(if (c && Ours(self)) {
        if (Named(key, @"space-key") && !Named(key, @"backspace")) [c setDisplayString:@" "];
        else if (Arrow(key)) [c setDisplayStringImage:@"return"];
    });
    return c;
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

static const char kRound;
static void Corners(UIView *back) {
    UIView *f = [back inputBackdropFullView];
    if (!f) return;
    BOOL want = On() && f.bounds.size.height > 120 && f.bounds.size.width > f.bounds.size.height;
    if (!want && !objc_getAssociatedObject(f, &kRound)) return;
    objc_setAssociatedObject(f, &kRound, want ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if ((f.layer.cornerRadius == 27) == want) return;
    f.layer.cornerRadius = want ? 27 : 0;
    f.layer.cornerCurve = kCACornerCurveContinuous;
    f.layer.maskedCorners = want ? kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner : 15;
    f.clipsToBounds = want;
}
%group Back
%hook UIKBInputBackdropView
- (void)layoutInputBackdropToFullWithRect:(CGRect)r { %orig; TRY(Corners((UIView *)self)); }
%end
%end
%group Light
%hook _UIKBLightEffectsBackground
- (void)layoutInputBackdropToFullWithRect:(CGRect)r { %orig; TRY(Corners((UIView *)self)); }
- (void)layoutSubviews { %orig; TRY(Corners((UIView *)self)); }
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
    // Without names of their own for the pictures, none of the keys may change.
    BOOL names = YES;
    for (NSString *c in @[ @"UIKBKeyView", @"UIKBKeyplaneView" ]) names = names && Owns(c, @"cacheKeysForRenderFlags:", 1) && Owns(c, @"cacheKey", 0);
    BOOL traits = Owns(@"UIKBRenderFactory", @"traitsForKey:onKeyplane:", 2) && Owns(@"UIKBRenderFactory", @"controlKeyBackgroundColorName", 0);
    if (names && traits) {
        %init(Pictures); %init(Traits); sHooks = @"keys ";
        if (Owns(@"UIKBRenderFactory", @"displayContentsForKey:", 1)) { %init(Contents); sHooks = [sHooks stringByAppendingString:@"words "]; }
        if (Owns(@"UIKBRenderFactoryiPhone", @"shiftedControlKeyTraits", 0) && Owns(@"UIKBRenderFactoryiPhone", @"shiftLockControlKeyTraits", 0)) { %init(Shift); sHooks = [sHooks stringByAppendingString:@"shift "]; }
    } else sHooks = [NSString stringWithFormat:@"no keys (%d %d) ", names, traits];
    if (Owns(@"UIKBInputBackdropView", @"layoutInputBackdropToFullWithRect:", 1)) { %init(Back); sHooks = [sHooks stringByAppendingString:@"back "]; }
    if (Owns(@"_UIKBLightEffectsBackground", @"layoutInputBackdropToFullWithRect:", 1) && Owns(@"_UIKBLightEffectsBackground", @"layoutSubviews", 0)) { %init(Light); sHooks = [sHooks stringByAppendingString:@"light "]; }
}

BOOL RGIsKeyboardHelper(void) {   // not on iPads, like the rest
    struct utsname device;
    return [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.InputUI"] && (uname(&device) != 0 || strncmp(device.machine, "iPad", 4) != 0);
}

void RGStartKeyboard(void) {
    sPaused = Counter(NO, 0) >= 2;
    Hook();
    [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardDidShowNotification object:nil queue:nil usingBlock:^(NSNotification *n) { sShown = YES; }];
    [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardDidHideNotification object:nil queue:nil usingBlock:^(NSNotification *n) { sShown = NO; }];
}

// ------------------------------------------------------------- diagnostics ---

static NSArray<UIWindow *> *AllWindows(void) {
    SEL s = NSSelectorFromString(@"allWindowsIncludingInternalWindows:onlyVisibleWindows:");
    if (![UIWindow respondsToSelector:s]) return @[];
    return ((NSArray *(*)(id, SEL, BOOL, BOOL))[UIWindow methodForSelector:s])(UIWindow.class, s, YES, YES);
}

// What draws the keyboard and how: names of keys and colours, never what was typed.
static NSString *Text(void) {
    NSMutableString *s = [NSMutableString stringWithFormat:@"Reglass %s keyboard, in %@, hooks %@paused %d count %d error %@\n", RG_VERSION, NSBundle.mainBundle.bundleIdentifier, sHooks, sPaused, (int)Counter(NO, 0), sError];
    @synchronized (sSeen) { for (NSString *k in [sSeen.allKeys sortedArrayUsingSelector:@selector(compare:)]) [s appendFormat:@"%@: %@\n", k, sSeen[k]]; }
    for (UIWindow *w in AllWindows()) {
        NSString *k = NSStringFromClass(w.class);
        if (RGIsKeyboardHelper() || [k containsString:@"Keyboard"] || [k containsString:@"TextEffects"]) [s appendFormat:@"\n-- window %@\n%@", k, RGDescribeView(w)];
    }
    return s;
}

NSString *RGKeyboardNote(void) { return sShown ? Text() : nil; }

// The first picture with the keyboard open copies the helper's text, the next one the app's, and so on.
void RGAskKeyboard(void) {
    static int shots;
    if (sShown && shots++ % 2 == 0) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{ notify_post(kAskKeys); });
}

void RGStartKeyboardHelper(void) {
    RGStartKeyboard();
    int a, b;
    notify_register_dispatch(kRGUpdated, &a, dispatch_get_main_queue(), ^(int t) { RGLoadSettings(); if (Counter(NO, 0) == 0 && !sError) sPaused = NO; Hook(); });
    notify_register_dispatch(kAskKeys, &b, dispatch_get_main_queue(), ^(int t) { if (RG.diagnostics) TRY(UIPasteboard.generalPasteboard.string = Text()); });
}
