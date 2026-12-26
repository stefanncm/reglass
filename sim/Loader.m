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
__attribute__((constructor)) static void load(void) {
    char *list = getenv("RGLIBS"); if (!list) return;
    watch("UIDevice", "userInterfaceIdiom");
    watch("_UIApplicationConfigurationLoader", "applicationInitializationContext");
    list = strdup(list);
    loading = YES;
    for (char *p = strtok(list, ":"); p; p = strtok(NULL, ":")) if (!dlopen(p, RTLD_NOW)) NSLog(@"RGCHECK %s", dlerror());
    loading = NO;
    NSLog(@"RGCHECK loaded %s", strrchr(getenv("RGLIBS"), '/'));
}
