// Loads tweaks the way a jailbreak does: with dlopen, while the app itself is still being loaded.
#import <UIKit/UIKit.h>
#import <dlfcn.h>
Class keepUIKit(void) { return UIView.class; }
__attribute__((constructor)) static void load(void) {
    char *list = getenv("RGLIBS"); if (!list) return;
    list = strdup(list);
    for (char *p = strtok(list, ":"); p; p = strtok(NULL, ":")) if (!dlopen(p, RTLD_NOW)) NSLog(@"RGLOADER %s", dlerror());
}
