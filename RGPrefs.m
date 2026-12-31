// Settings. Apps are sandboxed and can't read another app's settings, so SpringBoard
// (which can) publishes them as Darwin notification states, which every app may read.
#import "RGShared.h"
#import <notify.h>

RGSettings RG;

#define VALID (1ULL << 63)

static BOOL B(NSDictionary *p, NSString *k, BOOL d) { id v = p[k]; return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : d; }
static int Pct(NSDictionary *p, NSString *k, int d) {
    id v = p[k]; int i = [v respondsToSelector:@selector(floatValue)] ? (int)lroundf([v floatValue]) : d;
    return MIN(MAX(i, 0), 100);
}

static NSDictionary *ReadDomain(void) {
    CFStringRef dom = (__bridge CFStringRef)kRGDomain;
    CFPreferencesSynchronize(dom, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFArrayRef keys = CFPreferencesCopyKeyList(dom, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    if (!keys) return @{};
    NSDictionary *d = CFBridgingRelease(CFPreferencesCopyMultiple(keys, dom, kCFPreferencesCurrentUser, kCFPreferencesAnyHost));
    CFRelease(keys);
    return d ?: @{};
}

static BOOL ReadSystemDark(void) {
    CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    NSString *style = CFBridgingRelease(CFPreferencesCopyValue(CFSTR("AppleInterfaceStyle"), kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost));
    if (style) return [style isEqualToString:@"Dark"];
    return UIScreen.mainScreen.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
}

static uint64_t PackGlobal(NSDictionary *p) {
    uint64_t s = VALID;
    if (B(p, @"enabled", YES))     s |= 1 << 0;
    if (B(p, @"tabBars", YES))     s |= 1 << 1;
    if (B(p, @"navBars", YES))     s |= 1 << 2;
    if (B(p, @"toolbars", YES))    s |= 1 << 3;
    if (B(p, @"searchBars", YES))  s |= 1 << 4;
    if ([CFBridgingRelease(CFPreferencesCopyValue(CFSTR("recorder"), CFSTR("com.stefanncm.flightbox.prefs"), kCFPreferencesCurrentUser, kCFPreferencesAnyHost)) isEqual:@YES]) s |= 1 << 5;
    if (B(p, @"lists", YES))       s |= 1 << 6;
    if (B(p, @"controls", YES))    s |= 1 << 7;
    s |= (uint64_t)Pct(p, @"glass", 50) << 8;
    if (B(p, @"showTaps", NO))    s |= 1 << 15;
    s |= (uint64_t)Pct(p, @"highlights", 70) << 16;
    if (B(p, @"menus", YES))       s |= 1ULL << 40;
    if (B(p, @"alerts", YES))      s |= 1ULL << 41;
    if (B(p, @"share", YES))       s |= 1ULL << 43;
    if (B(p, @"sheets", YES))      s |= 1ULL << 44;
    if (B(p, @"textMenu", YES))    s |= 1ULL << 45;
    if (B(p, @"hideWebBar", NO))   s |= 1ULL << 47;
    if (B(p, @"keyboard", YES))    s |= 1ULL << 46;
    if (B(p, @"whiteText", NO))    s |= 1ULL << 42;
    if (B(p, @"controlCenter", YES)) s |= 1ULL << 48;
    if (B(p, @"notifications", YES)) s |= 1ULL << 49;
    if (B(p, @"dock", YES))     s |= 1ULL << 57;
    if (B(p, @"folders", YES))  s |= 1ULL << 58;
    if (B(p, @"iconMenu", YES)) s |= 1ULL << 59;
    if (B(p, @"library", YES))  s |= 1ULL << 60;
    if (B(p, @"widgets", YES))  s |= 1ULL << 61;
    if (B(p, @"lockScreen", YES)) s |= 1ULL << 62;
    s |= (uint64_t)Pct(p, @"noteGlass", 100) << 50;
    if (B(p, @"borderTheme", NO)) s |= 1ULL << 23;
    id r = p[@"retry"];
    s |= (uint64_t)([r respondsToSelector:@selector(intValue)] ? [r intValue] & 0x1FF : 0) << 24;
    s |= (uint64_t)Pct(p, @"borderWidth", 0) << 33;
    return s;
}

static uint64_t PackApp(NSDictionary *p, NSString *bundleID) {
    uint64_t s = VALID;
    if (B(p, [@"on." stringByAppendingString:bundleID], YES)) s |= 1;
    if (B(p, [@"shrink." stringByAppendingString:bundleID], NO)) s |= 2;
    if (B(p, [@"expand." stringByAppendingString:bundleID], NO)) s |= 128;
    if (B(p, @"lockClock", YES)) s |= 8;
    if (B(p, @"lightBlue", YES)) s |= 16;
    id tap = p[@"tabTap"];
    s |= (uint64_t)([tap respondsToSelector:@selector(intValue)] ? MIN(MAX([tap intValue], 0), 3) : B(p, @"tabTick", YES) ? 1 : 0) << 5;
    s |= (uint64_t)Pct(p, @"clockGlass", 70) << 8;
    s |= (uint64_t)Pct(p, @"clockTall", 0) << 15;
    s |= (uint64_t)Pct(p, @"clockWide", Pct(p, @"clockTall", 0) > 2 ? 70 : 0) << 22;
    s |= (uint64_t)Pct(p, @"clockBold", 50) << 29;
    if (B(p, @"clockSolid", NO)) s |= 1ULL << 36;
    id tint = p[@"clockTint"];
    s |= (uint64_t)([tint respondsToSelector:@selector(intValue)] ? [tint intValue] & 0x7F : 126) << 37 | (uint64_t)Pct(p, @"clockAlpha", 100) << 44;
    if (B(p, @"clearWidgets", YES)) s |= 4;
    if (B(p, @"searchDown", NO))  s |= 1ULL << 52;
    return s;
}

static NSString *AppStateName(NSString *bundleID) { return [@"com.stefanncm.reglass.app." stringByAppendingString:bundleID]; }
static void SetState(NSString *name, uint64_t state) {
    static NSMutableDictionary *tokens;
    if (!tokens) tokens = [NSMutableDictionary new];
    NSNumber *t = tokens[name];
    if (!t) {
        int token;
        if (notify_register_check(name.UTF8String, &token) != NOTIFY_STATUS_OK) return;
        tokens[name] = t = @(token);
    }
    notify_set_state(t.intValue, state);
}

int RGAodColour = -1;
static void Publish(void) {
    static NSMutableSet *apps;
    if (!apps) apps = [NSMutableSet new];
    NSDictionary *p = ReadDomain();
    id aod = p[@"aodColour"];
    RGAodColour = !B(p, @"aodOwn", NO) ? -1 : [aod respondsToSelector:@selector(intValue)] ? [aod intValue] & 0xFFFFFF : 0xFFFFFF;
    [apps addObject:@"com.apple.springboard"];
    [apps addObject:@"com.apple.Preferences"];
    for (NSString *k in p) {
        if ([k hasPrefix:@"on."]) [apps addObject:[k substringFromIndex:3]];
        else if ([k hasPrefix:@"shrink."]) [apps addObject:[k substringFromIndex:7]];
        else if ([k hasPrefix:@"expand."]) [apps addObject:[k substringFromIndex:7]];
    }
    for (NSString *a in apps) SetState(AppStateName(a), PackApp(p, a));
    SetState(@kRGState, PackGlobal(p));
    id lc = p[@"borderColorLight"], dc = p[@"borderColorDark"];
    int light = [lc respondsToSelector:@selector(intValue)] ? [lc intValue] & 0xFFFFFF : 0x000000;
    int dark  = [dc respondsToSelector:@selector(intValue)] ? [dc intValue] & 0xFFFFFF : 0xFFFFFF;
    uint64_t sysDark = ReadSystemDark() ? (1ULL << 48) : 0;
    SetState(@kRGBorder, VALID | sysDark | ((uint64_t)light << 24) | (uint64_t)(dark & 0xFFFFFF));
    RGKeyboardRelay((int)(PackGlobal(p) >> 24 & 0xFFFF));
    notify_post(kRGUpdated);
}

uint64_t RGGetState(const char *name) {
    int token; uint64_t s = 0;
    if (notify_register_check(name, &token) != NOTIFY_STATUS_OK) return 0;
    notify_get_state(token, &s);
    notify_cancel(token);
    return s;
}
void RGSetState(const char *name, uint64_t state) { SetState(@(name), state); }

static uint64_t Part(float v) { return (uint64_t)MIN(MAX(lroundf(v * 100), 0), 100); }
void RGSendClock(BOOL save, CGFloat lower) {
    uint64_t s = VALID | Part(RG.clockGlass) | Part(RG.clockTall) << 7 | Part(RG.clockWide) << 14 | Part(RG.clockBold) << 21 | (uint64_t)RG.clockSolid << 28 | (uint64_t)save << 29 | (uint64_t)MIN(MAX(lround(lower), 0), 1000) << 32

        | (RG.clockTint < -1.5 ? 126ULL : RG.clockTint < 0 ? 127ULL : Part(RG.clockTint)) << 42 | Part(RG.clockAlpha) << 49;
    RGSetState(kRGClock, s);
    notify_post(kRGClock);
}
CGFloat RGSentLower(uint64_t s) { return s & VALID ? s >> 32 & 0x3FF : 0; }

static void Keep(uint64_t s) {
    if (!(s & VALID) || !(s >> 29 & 1)) return;
    NSDictionary *d = @{ @"clockGlass": @(MIN((int)(s & 0x7F), 100)), @"clockTall": @(MIN((int)(s >> 7 & 0x7F), 100)), @"clockWide": @(MIN((int)(s >> 14 & 0x7F), 100)), @"clockBold": @(MIN((int)(s >> 21 & 0x7F), 100)), @"clockSolid": @((BOOL)(s >> 28 & 1)), @"clockTint": @((int)(s >> 42 & 0x7F)), @"clockAlpha": @(MIN((int)(s >> 49 & 0x7F), 100)) };
    CFStringRef dom = (__bridge CFStringRef)kRGDomain;
    for (NSString *k in d) CFPreferencesSetValue((__bridge CFStringRef)k, (__bridge CFNumberRef)d[k], dom, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesSynchronize(dom, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    Publish();
}

static uint64_t GetState(NSString *name);
static NSString *AskName(NSString *app);
static void Asked(void) {
    uint64_t now = (uint64_t)NSDate.date.timeIntervalSince1970; NSDictionary *p = ReadDomain(); CFStringRef dom = (__bridge CFStringRef)kRGDomain; BOOL any = NO;
    for (NSString *k in p) if ([k hasPrefix:@"shrink."]) {
        NSString *app = [k substringFromIndex:7]; uint64_t s = GetState(AskName(app)), at = s >> 8 & 0xFFFFFFFF;
        if (!(s & VALID) || now - at + 2 > 12) continue;
        CFPreferencesSetValue((__bridge CFStringRef)k, s & 1 ? kCFBooleanTrue : kCFBooleanFalse, dom, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
        CFPreferencesSetValue((__bridge CFStringRef)[@"expand." stringByAppendingString:app], s & 2 ? kCFBooleanTrue : kCFBooleanFalse, dom, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
        any = YES;
    }
    if (!any) return;
    CFPreferencesSynchronize(dom, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    Publish();
}

void RGStartRelay(void) {
    Publish();
    int token;
    notify_register_dispatch(kRGAsk, &token, dispatch_get_main_queue(), ^(int t) { Asked(); });
    notify_register_dispatch(kRGClock, &token, dispatch_get_main_queue(), ^(int t) { uint64_t s = 0; notify_get_state(t, &s); Keep(s); });
    static int seen; notify_register_check(kRGSeen, &seen);
    notify_register_dispatch(kRGChanged, &token, dispatch_get_main_queue(), ^(int t) { Publish(); });
    notify_register_dispatch("com.apple.uikit.UserInterfaceStyleModeChangedNotification", &token, dispatch_get_main_queue(), ^(int t) { Publish(); });
    notify_register_dispatch("AppleInterfaceStyleChangedNotification", &token, dispatch_get_main_queue(), ^(int t) { Publish(); });
    notify_register_dispatch("com.stefanncm.flightbox.changed", &token, dispatch_get_main_queue(), ^(int t) { CFPreferencesSynchronize(CFSTR("com.stefanncm.flightbox.prefs"), kCFPreferencesCurrentUser, kCFPreferencesAnyHost); Publish(); });
}

static uint64_t GetState(NSString *name) {
    int token; uint64_t s = 0;
    if (notify_register_check(name.UTF8String, &token) != NOTIFY_STATUS_OK) return 0;
    notify_get_state(token, &s);
    notify_cancel(token);
    return s;
}

BOOL RGIsFilePicker(void) {
    NSString *at = NSBundle.mainBundle.bundlePath;
    return [at containsString:@"/DocumentManagerUICore.framework/PlugIns/com.apple.DocumentManager"] || [at containsString:@"/DocumentManagerUICore.framework/PlugIns/SaveToFiles"];
}

static NSString *Us(void) {
    return RGIsFilePicker() ? @"com.apple.DocumentsApp" : RGIsPhotoPicker() ? @"com.apple.mobileslideshow" : RGIsPoster() || [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.PosterBoard"] ? @"com.apple.springboard" : NSBundle.mainBundle.bundleIdentifier ?: @"";
}

static NSString *AskName(NSString *app) { return [@kRGAsk "." stringByAppendingString:app]; }
void RGAskSwitches(BOOL shrink, BOOL expand) {
    RG.shrink = shrink; RG.expand = expand;
    SetState(AskName(Us()), VALID | (uint64_t)shrink | (uint64_t)expand << 1 | ((uint64_t)NSDate.date.timeIntervalSince1970 & 0xFFFFFFFF) << 8);
    notify_post(kRGAsk);
}

void RGLoadSettings(void) {
    NSString *app = Us();
    uint64_t g = GetState(@kRGState), a = GetState(AppStateName(app));
    if (!(g & VALID)) g = PackGlobal(@{});
    if (!(a & VALID)) a = PackApp(@{}, app);
    RG.enabled     = g >> 0 & 1;
    RG.tabBars     = g >> 1 & 1;
    RG.navBars     = g >> 2 & 1;
    RG.toolbars    = g >> 3 & 1;
    RG.searchBars  = g >> 4 & 1;
    RG.diagnostics = g >> 5 & 1;
    RG.showTaps    = g >> 15 & 1;
    RG.lists       = g >> 6 & 1;
    RG.controls    = g >> 7 & 1;
    RG.menus       = g >> 40 & 1;
    RG.alerts      = g >> 41 & 1;
    RG.share       = g >> 43 & 1;
    RG.sheets      = g >> 44 & 1;
    RG.textMenu    = g >> 45 & 1;
    RG.hideWebBar  = g >> 47 & 1;
    RG.keyboard    = g >> 46 & 1;
    RG.whiteText   = g >> 42 & 1;
    RG.controlCenter = g >> 48 & 1;
    RG.notifications = g >> 49 & 1;
    RG.glass       = (g >> 8 & 0x7F) / 100.f;
    RG.dock     = g >> 57 & 1;
    RG.folders  = g >> 58 & 1;
    RG.iconMenu = g >> 59 & 1;
    RG.library  = g >> 60 & 1;
    RG.widgets  = g >> 61 & 1;
    RG.lockScreen = g >> 62 & 1;
    RG.noteGlass   = (g >> 50 & 0x7F) / 100.f;
    RG.highlights  = (g >> 16 & 0x7F) / 100.f;
    RG.borderWidth = (g >> 33 & 0x7F) / 100.f;
    RG.retry       = (int)(g >> 24 & 0x1FF);
    RG.appOn       = a & 1;
    RG.shrink      = a >> 1 & 1;
    RG.expand      = a >> 7 & 1;
    RG.clearWidgets = a >> 2 & 1;
    RG.lockClock    = a >> 3 & 1;
    RG.lightBlue    = a >> 4 & 1;
    RG.borderTheme = g >> 23 & 1;
    RG.tabTap       = (int)(a >> 5 & 3);
    RG.clockGlass   = (a >> 8 & 0x7F) / 100.f;
    RG.clockTall    = (a >> 15 & 0x7F) / 100.f;
    RG.clockWide    = (a >> 22 & 0x7F) / 100.f;
    RG.clockBold    = (a >> 29 & 0x7F) / 100.f;
    RG.clockSolid   = a >> 36 & 1;
    int tint = a >> 37 & 0x7F;
    RG.clockTint    = tint == 127 ? -1 : tint > 100 ? -2 : tint / 100.f;
    RG.clockAlpha   = (a >> 44 & 0x7F) / 100.f;
    uint64_t bc = GetState(@kRGBorder);
    if (bc & VALID) {
        RG.borderColorLight = (int)((bc >> 24) & 0xFFFFFF);
        RG.borderColorDark  = (int)(bc & 0xFFFFFF);
        RG.systemDark       = (bc >> 48) & 1;
    } else {
        RG.borderColorLight = 0x000000;
        RG.borderColorDark  = 0xFFFFFF;
        RG.systemDark       = NO;
    }
}
    notify_register_dispatch("com.stefanncm.flightbox.changed", &token, dispatch_get_main_queue(), ^(int t) { CFPreferencesSynchronize(CFSTR("com.stefanncm.flightbox.prefs"), kCFPreferencesCurrentUser, kCFPreferencesAnyHost); Publish(); });
}

static uint64_t GetState(NSString *name) {
    int token; uint64_t s = 0;
    if (notify_register_check(name.UTF8String, &token) != NOTIFY_STATUS_OK) return 0;
    notify_get_state(token, &s);
    notify_cancel(token);
    return s;
}

BOOL RGIsFilePicker(void) {
    NSString *at = NSBundle.mainBundle.bundlePath;
    return [at containsString:@"/DocumentManagerUICore.framework/PlugIns/com.apple.DocumentManager"] || [at containsString:@"/DocumentManagerUICore.framework/PlugIns/SaveToFiles"];
}

static NSString *Us(void) {
    return RGIsFilePicker() ? @"com.apple.DocumentsApp" : RGIsPhotoPicker() ? @"com.apple.mobileslideshow" : RGIsPoster() || [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.PosterBoard"] ? @"com.apple.springboard" : NSBundle.mainBundle.bundleIdentifier ?: @"";
}

static NSString *AskName(NSString *app) { return [@kRGAsk "." stringByAppendingString:app]; }
void RGAskSwitches(BOOL shrink, BOOL expand) {
    RG.shrink = shrink; RG.expand = expand;
    SetState(AskName(Us()), VALID | (uint64_t)shrink | (uint64_t)expand << 1 | ((uint64_t)NSDate.date.timeIntervalSince1970 & 0xFFFFFFFF) << 8);
    notify_post(kRGAsk);
}

void RGLoadSettings(void) {
    NSString *app = Us();
    uint64_t g = GetState(@kRGState), a = GetState(AppStateName(app));
    if (!(g & VALID)) g = PackGlobal(@{});
    if (!(a & VALID)) a = PackApp(@{}, app);
    RG.enabled     = g >> 0 & 1;
    RG.tabBars     = g >> 1 & 1;
    RG.navBars     = g >> 2 & 1;
    RG.toolbars    = g >> 3 & 1;
    RG.searchBars  = g >> 4 & 1;
    RG.diagnostics = g >> 5 & 1;
    RG.showTaps    = g >> 15 & 1;
    RG.lists       = g >> 6 & 1;
    RG.controls    = g >> 7 & 1;
    RG.menus       = g >> 40 & 1;
    RG.alerts      = g >> 41 & 1;
    RG.share       = g >> 43 & 1;
    RG.sheets      = g >> 44 & 1;
    RG.textMenu    = g >> 45 & 1;
    RG.hideWebBar  = g >> 47 & 1;
    RG.keyboard    = g >> 46 & 1;
    RG.whiteText   = g >> 42 & 1;
    RG.controlCenter = g >> 48 & 1;
    RG.notifications = g >> 49 & 1;
    RG.glass       = (g >> 8 & 0x7F) / 100.f;
    RG.dock     = g >> 57 & 1;
    RG.folders  = g >> 58 & 1;
    RG.iconMenu = g >> 59 & 1;
    RG.library  = g >> 60 & 1;
    RG.widgets  = g >> 61 & 1;
    RG.lockScreen = g >> 62 & 1;
    RG.noteGlass   = (g >> 50 & 0x7F) / 100.f;
    RG.highlights  = (g >> 16 & 0x7F) / 100.f;
    RG.borderWidth = (g >> 33 & 0x7F) / 100.f;
    RG.retry       = (int)(g >> 24 & 0x1FF);
    RG.appOn       = a & 1;
    RG.shrink      = a >> 1 & 1;
    RG.expand      = a >> 7 & 1;
    RG.clearWidgets = a >> 2 & 1;
    RG.lockClock    = a >> 3 & 1;
    RG.lightBlue    = a >> 4 & 1;
    RG.borderTheme = g >> 23 & 1;
    RG.tabTap       = (int)(a >> 5 & 3);
    RG.clockGlass   = (a >> 8 & 0x7F) / 100.f;
    RG.clockTall    = (a >> 15 & 0x7F) / 100.f;
    RG.clockWide    = (a >> 22 & 0x7F) / 100.f;
    RG.clockBold    = (a >> 29 & 0x7F) / 100.f;
    RG.clockSolid   = a >> 36 & 1;
    int tint = a >> 37 & 0x7F;
    RG.clockTint    = tint == 127 ? -1 : tint > 100 ? -2 : tint / 100.f;
    RG.clockAlpha   = (a >> 44 & 0x7F) / 100.f;
    uint64_t bc = GetState(@kRGBorder);
    if (bc & VALID) {
        RG.borderColorLight = (int)((bc >> 24) & 0xFFFFFF);
        RG.borderColorDark  = (int)(bc & 0xFFFFFF);
        RG.systemDark       = (bc >> 48) & 1;
    } else {
        RG.borderColorLight = 0x000000;
        RG.borderColorDark  = 0xFFFFFF;
        RG.systemDark       = NO;
    }
}
