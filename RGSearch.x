// iOS's search (Spotlight) and Apple's photo picker: two programs of iOS of their own that Reglass goes into,
// each with the crash counter of an app. The picker is dressed like any app; search has a field of its own kind.
#import "RGShared.h"
#import <notify.h>
#import <sys/utsname.h>
#import <objc/runtime.h>

#define TRY(x) @try { x; } @catch (NSException *e) {}

BOOL RGOwnKeys;   // this process draws its keyboard itself

static BOOL IPad(void) { struct utsname d; return uname(&d) == 0 && !strncmp(d.machine, "iPad", 4); }   // asks UIKit nothing: this runs while loading

BOOL RGIsSpotlight(void) { return [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.Spotlight"] && !IPad(); }
BOOL RGIsPhotoPicker(void) {
    NSString *me = NSBundle.mainBundle.bundleIdentifier.lowercaseString ?: @"";
    if (![NSBundle.mainBundle.bundlePath hasSuffix:@".appex"] || ![me hasPrefix:@"com.apple."] || IPad()) return NO;
    me = [[me stringByReplacingOccurrencesOfString:@"-" withString:@""] stringByReplacingOccurrencesOfString:@"." withString:@""];
    return [me containsString:@"photopicker"] || [me containsString:@"photospicker"];
}

// ------------------------------------------------------------- search field ---

static const char kGlass, kOff;

static BOOL Near(CGFloat a, CGFloat b) { return fabs(a - b) < 7; }
static void Off(UIView *v, BOOL y) {   // out of sight, whatever iOS does with its alpha
    if (y && !v.layer.mask) { v.layer.mask = [CALayer layer]; objc_setAssociatedObject(v, &kOff, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    else if (!y && objc_getAssociatedObject(v, &kOff)) { v.layer.mask = nil; objc_setAssociatedObject(v, &kOff, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
}

// iOS's own grey behind the field: in the field, or next to it with the same size.
static void Greys(UIView *box, UITextField *f, UIView *glass, BOOL off) {
    for (UIView *k in box.subviews) {
        if (k == glass || k == f || [k isKindOfClass:UILabel.class] || [k isKindOfClass:UIImageView.class] || [k isKindOfClass:UIControl.class]) continue;
        CGSize a = k.bounds.size, b = f.bounds.size;
        if (!Near(a.width, b.width) || !Near(a.height, b.height)) continue;
        NSString *n = NSStringFromClass(k.class);
        BOOL named = [k isKindOfClass:UIVisualEffectView.class] || [n containsString:@"Blur"] || [n containsString:@"Material"] || [n containsString:@"Backdrop"] || [n containsString:@"Background"];
        if (named || (k.subviews.count == 0 && k.backgroundColor && CGColorGetAlpha(k.backgroundColor.CGColor) > .01) || (!off && objc_getAssociatedObject(k, &kOff))) Off(k, off);
    }
}

static void Field(UITextField *f) {
    RGGlassView *g = objc_getAssociatedObject(f, &kGlass);
    CGSize z = f.bounds.size;
    BOOL on = RG.enabled && RG.appOn && RG.searchBars && f.window && z.width > 120 && z.height >= 30 && z.height < 80;
    if (!on) {
        if (!g || !f.window) return;
        g.hidden = YES;
        Greys(f, f, g, NO); if (f.superview) Greys(f.superview, f, g, NO);
        return;
    }
    if (!g) {
        RGGuardWorking();
        g = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
        objc_setAssociatedObject(f, &kGlass, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [UIView performWithoutAnimation:^{
        g.hidden = NO;
        if (g.superview != f) [f insertSubview:g atIndex:0];
        else if (f.subviews.firstObject != g) [f sendSubviewToBack:g];
        if (!CGRectEqualToRect(g.frame, f.bounds)) g.frame = f.bounds;
        if (f.clipsToBounds && fabs(f.layer.cornerRadius - z.height / 2) > .5) f.layer.cornerRadius = z.height / 2;
        Greys(f, f, g, YES); if (f.superview) Greys(f.superview, f, g, YES);
    }];
}

%group Search
%hook UISearchTextField
- (void)layoutSubviews { %orig; TRY(Field(self)); }
- (void)didMoveToWindow { %orig; TRY(Field(self)); }
%end
%end

// What iOS adds to the typed letters ("x.ro - Open") stands on a grey box. Without it, as wished: the text stays.
@interface SPUICompletionStringView : UIView
- (UIView *)labelsStackView;
@end
static BOOL Bare(void) { return RG.enabled && RG.appOn && RG.searchBars; }
static void NoBox(UIView *v) { if (v.backgroundColor && CGColorGetAlpha(v.backgroundColor.CGColor) > 0) v.backgroundColor = UIColor.clearColor; }
%group Completion
%hook SPUICompletionStringView
- (void)setSelectionHighlightColor:(UIColor *)c { %orig(Bare() && c ? UIColor.clearColor : c); }
- (void)setBackgroundColor:(UIColor *)c { %orig(Bare() && c ? UIColor.clearColor : c); }
- (void)layoutSubviews {
    %orig;
    TRY(if (Bare()) { NoBox(self); UIView *k = [self respondsToSelector:@selector(labelsStackView)] ? [self labelsStackView] : nil; if ([k isKindOfClass:UIView.class]) { NoBox(k); for (UIView *l in k.subviews) NoBox(l); } });
}
%end
%end
static void StartCompletion(void) {
    static BOOL done; Class c = NSClassFromString(@"SPUICompletionStringView");
    if (done || ![c instancesRespondToSelector:@selector(setSelectionHighlightColor:)]) return;
    done = YES; %init(Completion);
}

// ------------------------------------------------------------- diagnostics ---

static NSArray<UIWindow *> *Windows(void) {
    SEL s = NSSelectorFromString(@"allWindowsIncludingInternalWindows:onlyVisibleWindows:");
    if (![UIWindow respondsToSelector:s]) return @[];
    return ((NSArray *(*)(id, SEL, BOOL, BOOL))[UIWindow methodForSelector:s])(UIWindow.class, s, YES, YES);
}
static NSString *Report(void) {
    NSMutableString *s = [NSMutableString stringWithFormat:@"Reglass %s in %@, iOS %@\n", RG_VERSION, NSBundle.mainBundle.bundleIdentifier, UIDevice.currentDevice.systemVersion];
    for (UIWindow *w in Windows()) [s appendFormat:@"\n-- window %@ level %.0f\n%@", NSStringFromClass(w.class), w.windowLevel, RGDescribeView(w)];
    if (RG.keyboard && RGKeyboardNote()) [s appendFormat:@"\n-- keyboard\n%@", RGKeyboardNote()];
    return s;
}

void RGStartPicker(void) { RGReport(^{ return Report(); }); }

void RGStartSpotlight(void) {
    if (RG.searchBars) %init(Search);
    if (RG.searchBars) {
        StartCompletion();
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *n) { StartCompletion(); }];
    }
    int t;
    notify_register_dispatch(kRGUpdated, &t, dispatch_get_main_queue(), ^(int x) {
        RGLoadSettings();
        NSMutableArray<UIView *> *all = [Windows() mutableCopy];
        while (all.count) {
            UIView *v = all.lastObject; [all removeLastObject];
            if ([v isKindOfClass:RGGlassView.class]) { [(RGGlassView *)v refresh]; continue; }
            if ([v isKindOfClass:UISearchTextField.class]) [v setNeedsLayout];
            [all addObjectsFromArray:v.subviews];
        }
    });
    RGReport(^{ return Report(); });
}
