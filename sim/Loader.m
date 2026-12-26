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
// Closes welcome screens, then writes down how the bars are built.
static void bars(UIView *v, NSMutableString *o) {
    if ([v isKindOfClass:UITabBar.class] || [v isKindOfClass:UINavigationBar.class] || [v isKindOfClass:UIToolbar.class] || [v isKindOfClass:UISearchBar.class])
        { [o appendFormat:@"-- in %@\n%@\n", v.superview.class, [v valueForKey:@"recursiveDescription"]]; return; }
    for (UIView *s in v.subviews) bars(s, o);
}
__attribute__((constructor)) static void later(void) {
    char *file = getenv("RGDUMP"); if (!file) return;
    file = strdup(file);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        for (UIWindowScene *sc in UIApplication.sharedApplication.connectedScenes) for (UIWindow *w in sc.windows)
            if (w.rootViewController.presentedViewController) [w.rootViewController dismissViewControllerAnimated:NO completion:nil];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 7 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        NSMutableString *o = [NSMutableString new];
        for (UIWindowScene *sc in UIApplication.sharedApplication.connectedScenes) for (UIWindow *w in sc.windows) {
            [o appendFormat:@"WINDOW %@ hidden %d root %@ alpha %.1f\n%@\n", w.class, w.hidden, w.rootViewController.class, w.alpha, [w.rootViewController valueForKey:@"_printHierarchy"]];
            bars(w, o);
        }
        [o writeToFile:@(file) atomically:YES encoding:NSUTF8StringEncoding error:nil];
    });
}
