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
- (void)hideKeyCap:(BOOL)y;
- (UIView *)contentsKeyView;
- (id)key;
- (NSString *)displayString;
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
        if (RGOwnKeys) { RGGuardWorking(); return; }   // counted as an app
        if (RGInHome) { RGGuardHomePart(); return; }   // the counter here would be gone together with SpringBoard
        Counter(YES, Counter(NO, 0) + 1);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ Counter(YES, 0); });
    });
}

// --------------------------------------------------------------------- keys ---

// The layouts of an iPhone keyboard; not the passcode's, CarPlay's or the emoji page.
static BOOL Ours(id factory) {
    if (!On() || !factory) return NO;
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

static BOOL Is2(UIView *v, NSString *c) { Class k = NSClassFromString(c); return k && [v isKindOfClass:k]; }
static BOOL Named(id key, NSString *what) {
    id n = [key respondsToSelector:@selector(name)] ? [key name] : nil;
    return [n isKindOfClass:NSString.class] && [[n lowercaseString] containsString:what];
}

// What iOS 27 draws there: an arrow for "return" and one for "go", a tick for "done". "search", "send" and the others stay words.
static BOOL sLeaving;
static NSString *ReturnArrow(void) {
    static NSString *last;
    if (sLeaving) return last;   // on its way out the keyboard no longer knows its field
    Class c = NSClassFromString(@"UIKeyboardImpl");
    id i = [c respondsToSelector:NSSelectorFromString(@"activeInstance")] ? [c valueForKey:@"activeInstance"] : nil;
    int t = Int(i, @"returnKeyType");
    return last = t == UIReturnKeyDefault ? @"return" : t == UIReturnKeyGo ? @"arrow.right" : t == UIReturnKeyDone ? @"checkmark" :
        t == UIReturnKeySearch && (RGInHome || RGOwnKeys) ? @"magnifyingglass" : nil;   // App Library: until something is typed, then it is "go"
}

static NSString *Mark(void) { return [NSString stringWithFormat:@"-RG%s", RG_VERSION]; }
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
    if (Named(key, @"shift-key") && [factory respondsToSelector:@selector(controlKeyTraits)]) {
        id c = [[[factory controlKeyTraits] symbolStyle] valueForKey:@"textColor"];
        if (c) [[t symbolStyle] setValue:c forKey:@"textColor"];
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

// iOS also keeps pictures of the words alone, found by a text about their shape and colour.
%group Hash
%hook UIKBRenderFactory
- (id)traitsHashStringForKey:(id)key withGeometry:(id)g withSymbolStyle:(id)s controlOpacities:(BOOL)o blurBlending:(BOOL)b { id h = %orig; return Ours(self) ? Marked(h) : h; }
%end
%end

// The words on the space bar and the return key, and the black arrow of a shift key that is on. iOS can hide what is written on a key: it does so
// while the space bar is held to move the cursor. That is used here, and the arrow is a layer on top.
static NSHashTable *sPlanes;
static const char kCap, kArrow;   // on a key's view: ours is hidden; the arrow
static BOOL sOurs;
static int sBlank, sArrows, sShifts;

// wide: how wide iOS draws that symbol itself; 0: as big as the symbol is.
static CALayer *ArrowLayer(UIView *v, NSString *symbol, CGFloat wide, BOOL dark) {
    NSString *name = [symbol stringByAppendingString:dark ? @" d" : @" l"];
    CALayer *l = objc_getAssociatedObject(v, &kArrow);
    if (l && [l.name isEqualToString:name]) return l;
    [l removeFromSuperlayer];
    UIImage *i = [[UIImage systemImageNamed:symbol withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightRegular]] imageWithTintColor:dark ? UIColor.whiteColor : UIColor.blackColor renderingMode:UIImageRenderingModeAlwaysOriginal];
    if (!i || i.size.width < 1) return nil;
    CGSize z = wide > 0 ? CGSizeMake(wide, i.size.height * wide / i.size.width) : i.size;
    UIGraphicsImageRenderer *p = [[UIGraphicsImageRenderer alloc] initWithSize:z];
    UIImage *flat = [p imageWithActions:^(UIGraphicsImageRendererContext *c) { [i drawInRect:(CGRect){ CGPointZero, z }]; }];
    l = [CALayer layer];
    l.name = name;
    l.contents = (id)flat.CGImage; l.contentsScale = flat.scale;
    l.bounds = (CGRect){ CGPointZero, z };
    l.zPosition = 5;
    objc_setAssociatedObject(v, &kArrow, l, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return l;
}

// The shift key among letters, on or locked. Among numbers the same key says "#+=" or "123".
static BOOL Yes(id o, NSString *sel) {
    SEL s = NSSelectorFromString(sel);
    return [o respondsToSelector:s] && ((BOOL (*)(id, SEL))[o methodForSelector:s])(o, s);
}
static NSString *ShiftOn(id key, id plane) {
    if (!Named(key, @"shift-key")) return nil;
    NSString *w = [key respondsToSelector:@selector(displayString)] ? [key displayString] : nil;
    if ([w isKindOfClass:NSString.class] && [w rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"#+=0123456789"]].location != NSNotFound) return nil;
    id i = [NSClassFromString(@"UIKeyboardImpl") valueForKey:@"activeInstance"];
    // The capital letters are a page of their own: shift is on when they show. After the cursor was moved
    // iOS already counts shift as on while the small letters are still there, and the state of the key
    // doesn't tell after a tap; it only counts where the page doesn't say what it is.
    BOOL letters = Yes(plane, @"isLetters") || Yes(plane, @"isAlphabeticPlane") || Named(plane, @"letters");
    BOOL on = letters ? Yes(plane, @"isShiftKeyplane") || Named(plane, @"capital") : Int(key, @"state") == 64;
    return !on ? nil : letters && Yes(i, @"isShiftLocked") ? @"capslock.fill" : @"shift.fill";   // never on the pages of numbers
}


static void Cap(UIView *v, BOOL hide) { sOurs = YES; @try { [(id)v hideKeyCap:hide]; } @finally { sOurs = NO; } }

// Every key with a view of its own. A pressed key gets a second one, in a layer above the keyboard;
// that of shift stays there while it is on.
static void KeyViews(UIView *v, NSMutableArray<UIView *> *out, int depth) {
    if (v.hidden) return;
    if ([v respondsToSelector:@selector(hideKeyCap:)] && [v respondsToSelector:@selector(key)]) {
        UIView *in = [v respondsToSelector:@selector(contentsKeyView)] ? [(id)v contentsKeyView] : nil;
        if (!in || in == v || ![in isDescendantOfView:v]) { [out addObject:v]; return; }   // else it is only a box around the real one
    }
    if (depth > 0) for (UIView *k in v.subviews) KeyViews(k, out, depth - 1);
}

// One key: the word or the black arrow hidden, ours on top. Called when iOS has just drawn it, so no
// frame shows iOS's own, and again before every frame while it is on screen.
static NSHashTable *sKeys;
// The page of keys a view belongs to. The second view of a tapped shift lies above the pages and
// still names the one it was tapped on: there the page on screen counts.
static id PageOf(UIView *v) {
    for (UIView *u = v.superview; u; u = u.superview) if (Is2(u, @"UIKBKeyplaneView")) return [(id)u valueForKey:@"keyplane"];
    for (UIView *p in sPlanes.allObjects) if (p.window && !p.hidden && p.alpha > .01) return [(id)p valueForKey:@"keyplane"];
    return [(id)v valueForKey:@"keyplane"];
}
static void Dress(UIView *v, NSString *arrow, BOOL cursor) {
    id key = [(id)v key];
    BOOL space = Named(key, @"space-key") && !Named(key, @"backspace"), back = Named(key, @"return-key"), up = Named(key, @"shift-key");
    NSNumber *had = objc_getAssociatedObject(v, &kCap);
    if (!space && !back && !up && !had) return;
    BOOL ours = Ours([(id)v valueForKey:@"factory"]), dark = ![[[(id)v valueForKey:@"renderConfig"] valueForKey:@"lightKeyboard"] boolValue];
    BOOL ret = ours && arrow && back;
    NSString *shift = ours && dark && up ? ShiftOn(key, PageOf(v)) : nil;
    space = space && ours;
    CALayer *a = nil;
    if (shift) a = ArrowLayer(v, shift, 21, YES);
    else if (ret) a = ArrowLayer(v, arrow, 0, dark || (![arrow isEqualToString:@"return"] && Int(key, @"state") != 1));   // white on blue
    if (space || a) {
        [sKeys addObject:v];
        if (!had) objc_setAssociatedObject(v, &kCap, @1, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        Cap(v, YES);
        if (space) sBlank++; else if (ret) sArrows++; else sShifts++;
    } else if (had) {   // the view went to another key, or the word is wanted again
        objc_setAssociatedObject(v, &kCap, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        Cap(v, NO);
    }
    if (!a) { [(CALayer *)objc_getAssociatedObject(v, &kArrow) removeFromSuperlayer]; return; }
    CGPoint m = CGPointMake(CGRectGetMidX(v.bounds), CGRectGetMidY(v.bounds) - 1);   // the key ends a little above its view
    if (a.superlayer != v.layer) [v.layer addSublayer:a];
    if (!CGPointEqualToPoint(a.position, m)) a.position = m;
    float o = cursor || [had intValue] == 2 ? 0 : Int(key, @"state") == 1 ? ([arrow isEqualToString:@"magnifyingglass"] ? .25 : .4) : 1;
    if (a.opacity == o) return;
    if (cursor || a.opacity == 0) { CABasicAnimation *f = [CABasicAnimation animationWithKeyPath:@"opacity"]; f.fromValue = @(a.opacity); f.toValue = @(o); f.duration = .2; [a addAnimation:f forKey:@"fade"]; }
    a.opacity = o;
}
// The space bar is held to move the cursor: everything written on the keys fades away.
static BOOL Cursor(void) { return Yes([NSClassFromString(@"UIKeyboardImpl") valueForKey:@"activeInstance"], @"isTrackpadMode"); }

static void DressNow(NSArray<UIView *> *views) {
    if (!On() || !NSThread.isMainThread) return;
    NSString *arrow = ReturnArrow(); BOOL cursor = Cursor();
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    @try { for (UIView *v in views) Dress(v, arrow, cursor); } @finally { [CATransaction commit]; }
}

static void Caps(void) {
    sBlank = sArrows = sShifts = 0;
    NSMutableOrderedSet<UIView *> *views = [NSMutableOrderedSet new];
    for (UIView *plane in sPlanes.allObjects) {
        if (!plane.window || plane.hidden) continue;
        NSMutableArray<UIView *> *a = [NSMutableArray new];
        KeyViews(plane, a, 2);
        for (UIView *k in plane.superview.subviews) if (k != plane && ![sPlanes containsObject:k]) KeyViews(k, a, 4);
        [views addObjectsFromArray:a];
    }
    for (UIView *v in sKeys.allObjects) if (v.window && !v.hidden) [views addObject:v];   // pressed keys may sit elsewhere
    DressNow(views.array);
}

// A pressed key is drawn in one piece, with nothing to hide: there the word is left out while iOS draws it.
static NSMutableSet *sWords;
static int sLeft;
static void Learn(id key, id contents) {
    if (!(Named(key, @"space-key") && !Named(key, @"backspace")) && !(Named(key, @"return-key") && !sLeaving && ReturnArrow())) return;   // leaving: the answer would be about the field before
    for (id o in @[ key, contents ?: key ]) {
        NSString *w = [o respondsToSelector:@selector(displayString)] ? [o displayString] : nil;
        if ([w isKindOfClass:NSString.class] && w.length > 1) @synchronized (sWords) { [sWords addObject:w.lowercaseString]; }
    }
}
%group Words
%hook UIKBRenderFactory
- (id)displayContentsForKey:(id)key { id c = %orig; TRY(if (Ours(self)) Learn(key, c)); return c; }
%end
%hook UIKBRenderer
- (BOOL)_drawKeyString:(NSString *)w inRect:(CGRect)r withStyle:(id)style {
    BOOL skip = NO;
    if (On() && [w isKindOfClass:NSString.class]) @synchronized (sWords) { skip = [sWords containsObject:w.lowercaseString]; }
    if (skip) { sLeft++; return YES; }
    return %orig;
}
%end
%end

%group CapsGroup
%hook UIKBKeyplaneView
- (void)layoutSubviews { %orig; [sPlanes addObject:(UIView *)self]; }
%end
%hook UIKBKeyView
- (void)displayLayer:(CALayer *)l { %orig; if (!sOurs) TRY(DressNow(@[ (UIView *)self ])); }
- (void)hideKeyCap:(BOOL)hide {
    if (sOurs || !objc_getAssociatedObject(self, &kCap)) { %orig; return; }
    // iOS hides or shows everything written on the keys: ours stay hidden, the arrow goes along.
    objc_setAssociatedObject(self, &kCap, hide ? @2 : @1, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig(YES);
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
static __weak UIView *sSpot;
static int sStrips;
static CGFloat sRoom;
static const char kGlass;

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

// Safari draws its address bar, with a grey behind it, in its own window.
static __weak UIView *sGrey;
static UIView *GreyIn(UIView *v, CGFloat h, int depth) {
    if (Is2(v, @"SFCapsuleCollectionView")) {
        for (UIView *k in v.subviews) if (Is2(k, @"UIKBVisualEffectView") && Seen(k) && fabs(k.bounds.size.height - h) < 12) return k;
        return nil;
    }
    if (depth > 0) for (UIView *k in v.subviews) { UIView *g = GreyIn(k, h, depth - 1); if (g) return g; }
    return nil;
}
// Only the background behind the keys grows upward, into the room the app left free; its lower edge
// and the keys stay where they are. By a transform, which iOS's own layout doesn't undo.
#define kStrip 17   // see Strip below
// In Safari 6 more, so its address field keeps 8 points from the keyboard. Moving the field itself
// makes Safari lay out everything around it again, frame after frame (0.2.40).
static CGFloat Room(void) {
    static CGFloat h; if (!h) h = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.mobilesafari"] ? kStrip + 6 : kStrip;
    return h;
}
static const char kGrown;
static void Grow(UIView *v, CGFloat by) {
    CGFloat h = v.bounds.size.height;
    if (by <= 0 || h < 1) {
        if (objc_getAssociatedObject(v, &kGrown)) { v.transform = CGAffineTransformIdentity; objc_setAssociatedObject(v, &kGrown, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        return;
    }
    CGAffineTransform t = CGAffineTransformMake(1, 0, 0, (h + by) / h, 0, -by / 2);
    if (!CGAffineTransformEqualToTransform(v.transform, t)) v.transform = t;
    objc_setAssociatedObject(v, &kGrown, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static void Hide(UIView *v, BOOL y) {   // out of sight, whatever iOS does with its alpha
    if (y && !v.layer.mask) { CALayer *m = [CALayer layer]; m.name = @"RGHide"; v.layer.mask = m; }
    else if (!y && [v.layer.mask.name isEqualToString:@"RGHide"]) v.layer.mask = nil;
}

// Its address field: a glass capsule floating 8 above the keyboard, without the grey.
static NSHashTable *sFields;
static const char kField;
static BOOL sAlways;   // every address pill is glass, with or without a keyboard
static void Field(UIView *f, BOOL on) {
    RGGlassView *g = objc_getAssociatedObject(f, &kField);
    if (!on) {
        if (!g || sAlways) return;
        [g removeFromSuperview];
        objc_setAssociatedObject(f, &kField, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        for (UIView *k in f.subviews) Hide(k, NO);
        return;
    }
    if (!g) { g = [[RGGlassView alloc] initWithStyle:RGStyleGlass]; objc_setAssociatedObject(f, &kField, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    [sFields addObject:f];
    UIView *back = [f respondsToSelector:NSSelectorFromString(@"backgroundView")] ? [(id)f valueForKey:@"backgroundView"] : nil;
    CGRect b = back && back.superview == f && back.bounds.size.height > 1 ? (CGRect){ { back.center.x - back.bounds.size.width / 2, back.center.y - back.bounds.size.height / 2 }, back.bounds.size } : f.bounds;
    // While a page is scrolled the pill shrinks to a line of small text without a background.
    CGFloat small = [f respondsToSelector:NSSelectorFromString(@"minimizationPercent")] ? MIN(MAX([[(id)f valueForKey:@"minimizationPercent"] doubleValue], 0), 1) : 0;
    CGFloat h = b.size.height > 40 ? 48 : b.size.height;
    CGRect at = CGRectMake(b.origin.x, CGRectGetMidY(b) - h / 2, b.size.width, h);
    if (g.superview != f) [f insertSubview:g atIndex:0];
    if (!CGRectEqualToRect(g.frame, at)) g.frame = at;
    if (fabs(g.alpha - (1 - small)) > .01) g.alpha = 1 - small;
    for (UIView *k in f.subviews) if ([k isKindOfClass:UIVisualEffectView.class]) Hide(k, YES);
    // The blue line of a loading page follows the round ends.
    UIView *in = [f respondsToSelector:NSSelectorFromString(@"contentContainer")] ? [(id)f valueForKey:@"contentContainer"] : nil;
    CGFloat r = in.bounds.size.height / 2;
    if (in.clipsToBounds && r > 8 && fabs(in.layer.cornerRadius - r) > .5) in.layer.cornerRadius = r;
}

%group SafariPill
%hook SFCapsuleView
- (void)layoutSubviews {
    %orig;
    UIView *f = (UIView *)self;
    if (!RG.enabled || !RG.toolbars || f.bounds.size.width < 150) return;
    @try { Field(f, YES); } @catch (NSException *e) { sError = [NSString stringWithFormat:@"pill %@", e.reason]; }
}
%end
%end


static void Safari(UIView *spot) {
    static int again; static BOOL stop, had;
    // Once found it stays, whatever its height does; only without a keyboard everything goes back.
    if (!spot || !sGrey.window || sGrey.hidden) {
        // Should it come and go while the keyboard is there, Safari keeps its own look from then on.
        if (spot && had && ++again > 6) stop = YES;
        had = NO;
        if (!spot) again = 0;
        UIView *old = sGrey;   // it comes back when everything has faded out, or it would show in between
        if (old) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (spot ? 0 : NSEC_PER_SEC * 6 / 10)), dispatch_get_main_queue(), ^{ if (old != sGrey) Hide(old, NO); });
        for (UIView *f in sFields.allObjects) Field(f, NO);
        if (!sAlways) [sFields removeAllObjects];
        sGrey = nil;
        if (!spot || stop) return;
        CGFloat h = spot.bounds.size.height;
        for (UIWindow *w in spot.window.windowScene.windows) if (!w.hidden && ![sWindows containsObject:w] && (sGrey = GreyIn(w, h, 10))) break;
    }
    if (!sGrey) return;
    had = YES;
    if (!sFields) sFields = [NSHashTable weakObjectsHashTable];
    BOOL any = NO;
    for (UIView *f in sGrey.superview.subviews) if (Is2(f, @"SFCapsuleView") && Seen(f) && f.bounds.size.height > 38 && f.bounds.size.height < 54) { Field(f, YES); any = YES; }
    Hide(sGrey, any);
}

static void NoBack(UIView *v, int depth) {
    if ([v isKindOfClass:UIToolbar.class]) { for (UIView *k in v.subviews) if (Is2(k, @"_UIBarBackground") && !k.hidden) k.hidden = YES; return; }
    if (depth > 0) for (UIView *k in v.subviews) NoBack(k, depth - 1);
}

// GlassKit 27 draws an edge of its own around every blur with round corners (see RGMenus.x).
static void NoOtherEdge(CALayer *l, int depth) {
    for (CALayer *k in l.sublayers) {
        if ([k.name hasPrefix:@"GK27"]) { if (k.opacity > 0) k.opacity = 0; }
        else if (depth > 0) NoOtherEdge(k, depth - 1);
    }
}

// The Home Screen draws its own keyboard and leaves 8 points above the first keys when there are no
// suggestions, whatever it is told about their place: the background simply reaches higher there.
static CGFloat TopOf(UIView *v) { return [v.superview convertPoint:CGPointMake(v.center.x, v.center.y - v.bounds.size.height * v.layer.anchorPoint.y) toView:nil].y; }   // without our transform
static BOOL NoRoom(UIView *back, NSArray<UIView *> *all, CGFloat keys) {
    CGSize z = UIScreen.mainScreen.bounds.size;
    if (z.height < z.width || back.bounds.size.width < z.width - 1) return NO;
    CGFloat top = TopOf(back);
    for (UIView *v in all) if (v != back && TopOf(v) < top - 1) return NO;   // something with a background of its own lies above it
    for (UIView *p in sPlanes.allObjects) if (p.window == back.window && p.window && !p.hidden) return [p convertPoint:CGPointZero toView:nil].y - top < 12;
    return keys > 150 && back.bounds.size.height - keys < 12;
}

static void Corners(void) {
    if (!On() || !sWindows.count || RGOwnKeys) return;   // Spotlight's keyboard has no background of its own
    NSMutableArray<UIView *> *all = [NSMutableArray new], *bars = [NSMutableArray new];
    UIView *spot = nil;
    CGFloat room = 0, real = 0, keys = 0;   // what the app keeps free for the keyboard; the keys and the suggestions
    for (UIWindow *w in sWindows.allObjects) {
        if (w.hidden) continue;
        for (UIView *box in w.subviews) for (UIView *host in box.subviews) {
            if (!Is2(host, @"UIInputSetHostView") || !Seen(host)) continue;
            Backs(host, all, 3);
            for (UIView *v in host.subviews) {   // the bar of the app
                if (Is2(v, @"_UIRemoteKeyboardPlaceholderView") && v.bounds.size.height > 150) room = v.bounds.size.height;
                if (Is2(v, @"_UIKBCompatInputView")) { real += v.bounds.size.height; keys = v.bounds.size.height; }
                if (Is2(v, @"TUISystemInputAssistantView") && Seen(v)) Words(v, 8);
                CGSize z = v.bounds.size;
                if (!Seen(v) || z.height < 30 || z.height > 120 || z.width < host.bounds.size.width - 1 || [NSStringFromClass(v.class) containsString:@"Keyboard"] || [NSStringFromClass(v.class) hasPrefix:@"TUI"] || [all containsObject:v]) continue;
                if (Is2(v, @"ICNoteEditorInputAccessoryView")) { NotesBar(v); continue; }
                // Safari only leaves room here and draws its address bar in its own window.
                if ([NSStringFromClass(v.class) containsString:@"Spacer"]) { sSpot = spot = v; continue; }
                UIToolbar *b = BarOf(v, 3);
                if (Is2(v, @"UIInputView") || (b && b.bounds.size.width > z.width - 1)) { [all addObject:v]; [bars addObject:v]; }
            }
        }
    }
    for (UIView *v in all) NoOtherEdge(v.layer, 4);
    // A bar with iOS's keyboard background behind it (the one on web pages) needs none of its own, and
    // isn't round itself then: GlassKit 27 draws a bright edge around a round bar.
    for (UIView *v in bars) for (UIView *k in [all copy]) {
        if (!Is2(k, @"UIKBInputBackdropView") || !CGRectEqualToRect(CGRectIntegral([k convertRect:k.bounds toView:nil]), CGRectIntegral([v convertRect:v.bounds toView:nil]))) continue;
        NoBack(v, 3); [all removeObject:v];
        break;
    }
    CGFloat grown = 0;
    if (room > 0 && real > 150) {
        for (UIView *v in all) if (Is2(v, @"UIKBInputBackdropView") && v.bounds.size.height < 120 && Is2(v.window, @"UIRemoteKeyboardWindow")) real += v.bounds.size.height;
        grown = room - real;
        sRoom = grown;
        grown = fabs(grown - Room()) > 1.5 ? 0 : kStrip;
    }
    for (UIView *v in all) if (Is2(v, @"UIKBInputBackdropView") && v.bounds.size.height > 120) {
        if (RGInHome && NoRoom(v, all, keys)) grown = kStrip;
        Grow(v, grown);
    }
    CGFloat top = CGFLOAT_MAX;
    for (UIView *v in all) top = MIN(top, [v convertRect:v.bounds toView:nil].origin.y);
    if (spot || sGrey) Safari(spot);
    sTop = @"";
    for (UIView *v in all) {
        CGRect r = [v convertRect:v.bounds toView:nil];
        // Straight under the keys' own corners a small curve, so it stays clear of the first key.
        CGFloat want = r.origin.y > top + 1 || r.size.width < r.size.height * .8 ? 0 : r.size.height > 120 && grown < 1 && !(RGInHome && keys > 150 && r.size.height - keys > 12) ? 18 : 27;   // the Home Screen draws its own keyboard, with the room above the keys already in it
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

// Without word suggestions iOS's keyboard starts 8 points above the first keys, too little for the big
// curve; on iOS 27 it is 25. The place for the suggestions, then empty, stays 17 high: iOS counts it
// as part of the keyboard, and apps make room for it.
static BOOL RealKeyboard(id set) {
    UIView *in = [set valueForKey:@"inputView"];
    NSString *k = NSStringFromClass(in.class);
    return in && ![k containsString:@"Placeholder"] && ([k hasPrefix:@"UIKeyboard"] || [k isEqualToString:@"_UIKBCompatInputView"]);   // number pads have no suggestions at all, but the same place for them
}
%group Strip
%hook UIInputViewSetPlacement
- (double)inputAssistantViewHeightForInputViewSet:(id)set {
    double h = %orig;
    @try {
        CGSize z = UIScreen.mainScreen.bounds.size;
        if (On() && h >= 0 && h < 1 && z.height > z.width && [NSStringFromClass(((NSObject *)self).class) hasPrefix:@"UIInputViewSetPlacementOnScreen"] && RealKeyboard(set)) { sStrips++; return Room(); }
    } @catch (NSException *e) { Failed(e); }
    return h;
}
%end
%end
// Number pads never have suggestions, and iOS doesn't ask for that place then: there the size apps are
// told is made higher. On iOS 27 it is 24 to the first keys, 17 more than here, as with letters.
static int sPads; static CGRect sPad;
%group Pads
%hook UIInputViewSetPlacement
- (CGRect)remoteIntrinsicContentSizeForInputViewInSet:(id)set includingIAV:(BOOL)y {
    CGRect r = %orig;
    @try {
        CGSize z = UIScreen.mainScreen.bounds.size;
        if (!On() || z.height < z.width || r.size.height < 120 || r.size.height > 420 || r.size.width < z.width - 1 || ![NSStringFromClass(((NSObject *)self).class) hasPrefix:@"UIInputViewSetPlacementOnScreen"] || !RealKeyboard(set)) return r;
        UIView *words = [set valueForKey:@"inputAssistantView"];
        if (words && ![NSStringFromClass(words.class) containsString:@"Placeholder"]) return r;
        sPads++; sPad = r;
        r.size.height += Room();
    } @catch (NSException *e) { Failed(e); }
    return r;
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
    sPlanes = [NSHashTable weakObjectsHashTable]; sKeys = [NSHashTable weakObjectsHashTable];
    sWindows = [NSHashTable weakObjectsHashTable]; sRounded = [NSHashTable weakObjectsHashTable];
    // Without names of their own for the pictures, none of the keys may change.
    BOOL names = YES;
    for (NSString *c in @[ @"UIKBKeyView", @"UIKBKeyplaneView" ]) names = names && Owns(c, @"cacheKeysForRenderFlags:", 1) && Owns(c, @"cacheKey", 0);
    BOOL traits = Owns(@"UIKBRenderFactory", @"traitsForKey:onKeyplane:", 2) && Owns(@"UIKBRenderFactory", @"controlKeyBackgroundColorName", 0);
    if (names && traits) {
        %init(Pictures); %init(Traits); sHooks = @"keys ";
        if (Owns(@"UIKBRenderFactory", @"traitsHashStringForKey:withGeometry:withSymbolStyle:controlOpacities:blurBlending:", 5)) { %init(Hash); sHooks = [sHooks stringByAppendingString:@"hash "]; }
        if (Owns(@"UIKBKeyplaneView", @"layoutSubviews", 0) && Owns(@"UIKBKeyView", @"hideKeyCap:", 1) && Owns(@"UIKBKeyView", @"displayLayer:", 1)) {
            %init(CapsGroup); sHooks = [sHooks stringByAppendingString:@"caps "];
            sWords = [NSMutableSet new];
            if (Owns(@"UIKBRenderFactory", @"displayContentsForKey:", 1) && Owns(@"UIKBRenderer", @"_drawKeyString:inRect:withStyle:", 3)) { %init(Words); sHooks = [sHooks stringByAppendingString:@"words "]; }
        }
        if (Owns(@"UIKBRenderFactoryiPhone", @"shiftedControlKeyTraits", 0) && Owns(@"UIKBRenderFactoryiPhone", @"shiftLockControlKeyTraits", 0)) { %init(Shift); sHooks = [sHooks stringByAppendingString:@"shift "]; }
    } else sHooks = [NSString stringWithFormat:@"no keys (%d %d) ", names, traits];
    if (Owns(@"UIKBInputBackdropView", @"layoutInputBackdropToFullWithRect:", 1)) { %init(Back); sHooks = [sHooks stringByAppendingString:@"back "]; }
    if (Owns(@"UIInputSetHostView", @"hitTest:withEvent:", 2) && [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.mobilenotes"]) %init(Reach);
    if (Owns(@"UIInputViewSetPlacement", @"inputAssistantViewHeightForInputViewSet:", 1)) { %init(Strip); sHooks = [sHooks stringByAppendingString:@"strip "]; }
    Method size = class_getInstanceMethod(NSClassFromString(@"UIInputViewSetPlacement"), NSSelectorFromString(@"remoteIntrinsicContentSizeForInputViewInSet:includingIAV:"));
    if (size && Owns(@"UIInputViewSetPlacement", @"remoteIntrinsicContentSizeForInputViewInSet:includingIAV:", 2) && !strncmp(method_getTypeEncoding(size), "{CGRect=", 8)) { %init(Pads); sHooks = [sHooks stringByAppendingString:@"pads "]; }
}

static NSArray<UIWindow *> *AllWindows(void) {
    SEL s = NSSelectorFromString(@"allWindowsIncludingInternalWindows:onlyVisibleWindows:");
    if (![UIWindow respondsToSelector:s]) return @[];
    return ((NSArray *(*)(id, SEL, BOOL, BOOL))[UIWindow methodForSelector:s])(UIWindow.class, s, YES, YES);
}

static void Look(void) {
    for (UIWindow *w in AllWindows()) { NSString *k = NSStringFromClass(w.class); if ([k containsString:@"RemoteKeyboard"] || (!RGInHome && [k containsString:@"TextEffects"])) [sWindows addObject:w]; }
}

BOOL RGIsKeyboardHelper(void) {   // not on iPads, like the rest
    struct utsname device;
    return [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.InputUI"] && (uname(&device) != 0 || strncmp(device.machine, "iPad", 4) != 0);
}

void RGStartKeyboard(void) {
    sPaused = Counter(NO, 0) >= 2;
    Hook();
    [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardWillShowNotification object:nil queue:nil usingBlock:^(NSNotification *n) { sLeaving = NO; TRY(Look()); }];
    [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardWillHideNotification object:nil queue:nil usingBlock:^(NSNotification *n) { sLeaving = YES; }];
    [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardDidShowNotification object:nil queue:nil usingBlock:^(NSNotification *n) { sShown = YES; TRY(Look()); }];
    [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardDidHideNotification object:nil queue:nil usingBlock:^(NSNotification *n) { sShown = NO; }];
    // Just before a frame goes to the screen; nothing to do while there is no keyboard.
    CFRunLoopObserverRef o = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting, true, 1000010, ^(CFRunLoopObserverRef x, CFRunLoopActivity a) { if (sPlanes.count && On()) TRY(Caps()); if (sWindows.count) TRY(Corners()); });
    CFRunLoopAddObserver(CFRunLoopGetMain(), o, kCFRunLoopCommonModes);
    CFRelease(o);
}

static void HookPill(void) {
    if (sAlways || !Owns(@"SFCapsuleView", @"layoutSubviews", 0)) return;
    sAlways = YES;
    %init(SafariPill);
}
void RGStartSafari(void) {
    HookPill();
    if (sAlways) return;
    for (NSNotificationName n in @[ UIApplicationDidFinishLaunchingNotification, UIApplicationDidBecomeActiveNotification ])
        [NSNotificationCenter.defaultCenter addObserverForName:n object:nil queue:nil usingBlock:^(NSNotification *x) { HookPill(); }];
}

// ----------------------------------------------------- the bar on web pages ---

// The bar with the two arrows and Done above the keyboard, for text fields on web pages. A page's
// view hands it to iOS; with the switch on it hands over none, and iOS makes no room for it. A bar
// an app made itself stays, and so does this one while it offers AutoFill.
static __weak UIView *sPage;
static const char kFills;
static void Fills(id bar, BOOL y) {
    objc_setAssociatedObject(bar, &kFills, y ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (y && sPage.isFirstResponder) [sPage reloadInputViews];
}
%group WebBar
%hook WKContentView
- (UIView *)inputAccessoryView {
    UIView *bar = %orig;
    if (!bar || !RG.enabled || !RG.hideWebBar || !([NSStringFromClass(bar.class) isEqualToString:@"UIWebFormAccessory"] || [NSStringFromClass(bar.class) isEqualToString:@"WKFormAccessoryView"])) return bar;
    sPage = (UIView *)self;
    return objc_getAssociatedObject(bar, &kFills) ? bar : nil;
}
%end
%end
%group WebFill
%hook UIWebFormAccessory
- (void)showAutoFillButton { %orig; if (RG.hideWebBar) Fills(self, YES); }
- (void)showAutoFillButtonWithTitle:(id)t { %orig; if (RG.hideWebBar) Fills(self, YES); }
- (void)hideAutoFillButton { %orig; Fills(self, NO); }
%end
%end

static void HookWebBar(void) {   // the part of iOS for web pages may be loaded late
    static BOOL done;
    if (done || !Owns(@"WKContentView", @"inputAccessoryView", 0)) return;
    done = YES;
    %init(WebBar);
    if (Owns(@"UIWebFormAccessory", @"showAutoFillButton", 0) && Owns(@"UIWebFormAccessory", @"showAutoFillButtonWithTitle:", 1) && Owns(@"UIWebFormAccessory", @"hideAutoFillButton", 0)) %init(WebFill);
}

void RGStartWebBar(void) {
    HookWebBar();
    for (NSNotificationName n in @[ UIApplicationDidBecomeActiveNotification, UIWindowDidBecomeVisibleNotification, UIKeyboardWillShowNotification ])
        [NSNotificationCenter.defaultCenter addObserverForName:n object:nil queue:nil usingBlock:^(NSNotification *x) { HookWebBar(); }];
}

// ------------------------------------------------------------- diagnostics ---

// What the app shows in the place it keeps free above the keyboard: sizes and class names.
static void BandIn(UIView *v, CGRect at, int depth, NSMutableString *out, int *left) {
    if (v.hidden || v.alpha < .01 || depth > 40 || *left < 1) return;
    CGRect f = [v convertRect:v.bounds toView:nil];
    if (f.origin.y > at.origin.y - 14 && f.origin.y < CGRectGetMaxY(at) && f.size.height > 0) {
        (*left)--;
        [out appendFormat:@"%d %@ {%.1f %.1f %.1f %.1f} a%.2f r%.1f%@ in %@", depth, v.class, f.origin.x, f.origin.y, f.size.width, f.size.height, v.alpha, v.layer.cornerRadius, v.clipsToBounds ? @" clips" : @"", v.superview.class];
        if (v.backgroundColor) { CGFloat w = 0, a = 0; [v.backgroundColor getWhite:&w alpha:&a]; [out appendFormat:@" bg %.2f,%.2f", w, a]; }
        if ([v isKindOfClass:UIVisualEffectView.class]) [out appendFormat:@" effect %@", [((UIVisualEffectView *)v).effect class]];
        [out appendString:@"\n"];
    }
    for (UIView *k in v.subviews) BandIn(k, at, depth + 1, out, left);
}
static void Band(UIView *spot, NSMutableString *out, int *left) {
    CGRect at = [spot convertRect:spot.bounds toView:nil];
    for (UIWindow *w in AllWindows()) if (![sWindows containsObject:w]) BandIn(w, at, 0, out, left);
}

static NSArray *ViewsAround(UIView *plane) { NSMutableArray *a = [NSMutableArray new]; KeyViews(plane.superview ?: plane, a, 5); return a; }

// What draws the keyboard and how: names of keys and colours, never what was typed.
static NSString *Text(void) {
    NSMutableString *s = [NSMutableString stringWithFormat:@"Reglass %s keyboard, in %@, hooks %@paused %d count %d error %@\n", RG_VERSION, NSBundle.mainBundle.bundleIdentifier, sHooks, sPaused, (int)Counter(NO, 0), sError];
    [s appendFormat:@"left out %d blank %d arrows %d shift %d planes %d return type %d\ntop: %@ strips %d pads %d %@ room %.1f grey %@\n", sLeft, sBlank, sArrows, sShifts, (int)sPlanes.count, Int([NSClassFromString(@"UIKeyboardImpl") valueForKey:@"activeInstance"], @"returnKeyType"), sTop, sStrips, sPads, NSStringFromCGRect(sPad), sRoom, sGrey ? NSStringFromCGRect(sGrey.frame) : @"-"];
    for (UIView *p in sPlanes.allObjects) if (p.window) for (UIView *v in ViewsAround(p)) if ((objc_getAssociatedObject(v, &kCap) || Named([(id)v key], @"shift-key"))) {
        id page = [(id)p valueForKey:@"keyplane"];
        [s appendFormat:@"%@ in %@ %@ state %d cap %@ page %@ %d%d%d", v.class, v.superview.class, [[(id)v key] name], Int([(id)v key], @"state"), objc_getAssociatedObject(v, &kCap), [page name], Yes(page, @"isLetters"), Yes(page, @"isAlphabeticPlane"), Yes(page, @"isShiftKeyplane")];
        for (CALayer *l in v.layer.sublayers) [s appendFormat:@" [%@ {%.0f %.0f %.0f %.0f} o%.2f%@%@]", l.class, l.frame.origin.x, l.frame.origin.y, l.frame.size.width, l.frame.size.height, l.opacity, l.hidden ? @" hidden" : @"", l.contents ? @" drawn" : @""];
        [s appendString:@"\n"];
    }
    if (sSpot.window) { [s appendString:@"\n-- behind the empty place above the keys\n"]; int left = 60; Band(sSpot, s, &left); }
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
