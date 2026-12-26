// Loads tweaks the way a jailbreak does: with dlopen, while the app itself is still being loaded.
// Reports when a tweak asks UIKit the question that froze apps on a real iPhone: there, UIKit's
// answer comes from another thread, which waits for the loading to finish.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <dlfcn.h>
static BOOL loading;
static void watch(const char *cls, const char *sel) {
    Class c = objc_getClass(cls); Method m = c ? class_getInstanceMethod(c, sel_registerName(sel)) : NULL;
    if (!m) { NSLog(@"RGCHECK no %s %s here", cls, sel); return; }
    IMP old = method_getImplementation(m); const char *name = strdup(sel);
    BOOL small = method_getTypeEncoding(m)[0] == 'q';
    method_setImplementation(m, imp_implementationWithBlock(^uint64_t(id me) {
        if (loading) NSLog(@"RGCHECK WOULD FREEZE: asked %s while loading", name);
        return small ? (uint64_t)((long (*)(id, SEL))old)(me, sel_registerName(name)) : (uint64_t)((void *(*)(id, SEL))old)(me, sel_registerName(name));
    }));
}
// Acts like another tweak (or iOS) that gives buttons a colour on every single layout.
static void torture(void) {
    Class c = objc_getClass("_UIButtonBarButton"); SEL sel = @selector(layoutSubviews);
    void (*old)(id, SEL) = (void *)class_getMethodImplementation(c, sel);
    class_replaceMethod(c, sel, imp_implementationWithBlock(^(UIView *me) { old(me, sel); me.tintColor = [UIColor colorWithRed:.2 green:.6 blue:1 alpha:1]; }), "v@:");
}
__attribute__((constructor)) static void load(void) {
    if (getenv("RGTORTURE")) torture();
    char *list = getenv("RGLIBS"); if (!list) return;
    watch("UIDevice", "userInterfaceIdiom");
    watch("_UIApplicationConfigurationLoader", "applicationInitializationContext");
    list = strdup(list);
    loading = YES;
    for (char *p = strtok(list, ":"); p; p = strtok(NULL, ":")) if (!dlopen(p, RTLD_NOW)) NSLog(@"RGCHECK %s", dlerror());
    loading = NO;
    NSLog(@"RGCHECK loaded %s", strrchr(getenv("RGLIBS"), '/'));
}
// Writes down how the bars are built, 7 s after the start and whenever "rg.dump" is posted.
#import <notify.h>
static NSString *col(UIColor *c) { CGFloat r,g,b,a; c = [c resolvedColorWithTraitCollection:UIScreen.mainScreen.traitCollection]; if (![c getRed:&r green:&g blue:&b alpha:&a]) return @"-"; return [NSString stringWithFormat:@"%.2f,%.2f,%.2f,%.2f", r, g, b, a]; }
static void tree(UIView *v, int d, NSMutableString *o) {
    CGRect f = v.frame;
    [o appendFormat:@"%*s%@ {%.1f %.1f %.1f %.1f}%@%@ a%.2f r%.0f bg%@ tint%@", d, "", v.class, f.origin.x, f.origin.y, f.size.width, f.size.height, v.hidden ? @" HIDDEN" : @"", v.clipsToBounds ? @" clips" : @"", v.alpha, v.layer.cornerRadius, v.backgroundColor ? col(v.backgroundColor) : @"-", col(v.tintColor)];
    if (!CGAffineTransformIsIdentity(v.transform)) [o appendFormat:@" moved%.1f,%.1f", v.transform.tx, v.transform.ty];
    if (v.layer.compositingFilter) [o appendFormat:@" comp=%@", v.layer.compositingFilter];
    if (v.layer.contents && ![v isKindOfClass:UIImageView.class]) [o appendString:@" CONTENTS"];
    if ([v isKindOfClass:UILabel.class]) [o appendFormat:@" text%@ '%@'", col(((UILabel *)v).textColor), [((UILabel *)v).text substringToIndex:MIN(((UILabel *)v).text.length, 14)]];
    if ([v isKindOfClass:UIImageView.class]) { UIImage *i = ((UIImageView *)v).image; [o appendFormat:@" img sym%d mode%ld %@ cfg=%@", i.isSymbolImage, (long)i.renderingMode, [i.imageAsset valueForKey:@"assetName"], i.symbolConfiguration]; }
    if ([v isKindOfClass:UIVisualEffectView.class]) [o appendFormat:@" effect=%@", ((UIVisualEffectView *)v).effect];
    if ([v isKindOfClass:UITabBar.class]) { UITabBar *b = (id)v; [o appendFormat:@" delegate %@ unsel %@ std.icon %@ edge.icon %@ item.std %@", [(id)b.delegate class], b.unselectedItemTintColor ? col(b.unselectedItemTintColor) : @"nil", col(b.standardAppearance.stackedLayoutAppearance.normal.iconColor), col(b.scrollEdgeAppearance.stackedLayoutAppearance.normal.iconColor), b.items.firstObject.standardAppearance]; }
    if ([v isKindOfClass:UITableView.class]) { SEL q = NSSelectorFromString(@"_sectionCornerRadius"); [o appendFormat:@" style%ld radius %@", (long)((UITableView *)v).style, [v respondsToSelector:q] ? [v valueForKey:@"_sectionCornerRadius"] : @"?"]; }
    [o appendFormat:@" vc=%@\n", [v.nextResponder isKindOfClass:UIViewController.class] ? [v.nextResponder class] : @""];
    if (d < 40 && o.length < 400000) for (UIView *s in v.subviews) tree(s, d + 1, o);
}
static void dump(NSString *file) {
    NSMutableString *o = [NSMutableString new];
    for (UIWindowScene *sc in UIApplication.sharedApplication.connectedScenes) for (UIWindow *w in sc.windows) { [o appendFormat:@"WINDOW root %@\n", w.rootViewController.class]; tree(w, 0, o); }
    [o writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
static void probe(NSString *file) {
    NSMutableString *o = [NSMutableString new]; unsigned n; Class *all = objc_copyClassList(&n);
    for (unsigned i = 0; i < n; i++) { const char *img = class_getImageName(all[i]); if (!img || !strstr(img, "UIKit")) continue;
        for (int k = 0; k < 2; k++) { unsigned m; Method *ms = class_copyMethodList(k ? object_getClass(all[i]) : all[i], &m);
            for (unsigned j = 0; j < m; j++) { const char *s = sel_getName(method_getName(ms[j])); if (strcasestr(s, "cornerRadi") || strcasestr(s, "insetGrouped") || strcasestr(s, "sectionCorner")) [o appendFormat:@"%c[%s %s] %s\n", k ? '+' : '-', class_getName(all[i]), s, method_getTypeEncoding(ms[j])]; } free(ms); } }
    [o writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
__attribute__((constructor)) static void later(void) {
    char *file = getenv("RGDUMP"); if (!file) return;
    file = strdup(file); static int count;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        for (UIWindowScene *sc in UIApplication.sharedApplication.connectedScenes) for (UIWindow *w in sc.windows)
            if (w.rootViewController.presentedViewController && !getenv("RGKEEP")) [w.rootViewController dismissViewControllerAnimated:NO completion:nil];
        if (getenv("RGPROBE")) probe(@(getenv("RGPROBE")));
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 7 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ dump([NSString stringWithFormat:@"%s.txt", file]); });
    int t; notify_register_dispatch("rg.dump", &t, dispatch_get_main_queue(), ^(int x) { dump([NSString stringWithFormat:@"%s.%d.txt", file, ++count]); });
}
