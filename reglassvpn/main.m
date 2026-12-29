// VPN for Control Center: status, start or stop, of the VPN that is chosen in Settings. SpringBoard may not ask for that itself.
// It writes a number: 100 none is set up, 101 off, 102 connecting, 103 on, 104 connecting again, 105 disconnecting.
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <limits.h>
#import <objc/message.h>
#import <unistd.h>

extern int proc_pidpath(int pid, void *buffer, uint32_t size);
typedef struct ne_session *RGSession;

static id Ask(id o, NSString *getter) { SEL s = NSSelectorFromString(getter); return [o respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(o, s) : nil; }

static int Do(int count, char **args) {
    @autoreleasepool {
        char who[4 * PATH_MAX] = {0}; const char *end = "/SpringBoard.app/SpringBoard"; int n = proc_pidpath(getppid(), who, sizeof who - 1);
        if (n < (int)strlen(end) || strcmp(who + strlen(who) - strlen(end), end)) return 4;
        NSString *what = count > 1 ? @(args[1]) : @"status";
        if (!dlopen("/System/Library/Frameworks/NetworkExtension.framework/NetworkExtension", RTLD_LAZY)) return 5;
        id manager = Ask(NSClassFromString(@"NEConfigurationManager"), @"sharedManager"); SEL load = NSSelectorFromString(@"loadConfigurationsWithCompletionQueue:handler:");
        if (![manager respondsToSelector:load]) return 6;
        dispatch_queue_t q = dispatch_queue_create("reglass.vpn", DISPATCH_QUEUE_SERIAL); dispatch_semaphore_t done = dispatch_semaphore_create(0);
        __block NSUUID *mine = nil; __block BOOL failed = NO;
        ((void (*)(id, SEL, id, id))objc_msgSend)(manager, load, q, ^(NSArray *all, NSError *error) {
            NSUUID *first = nil; failed = error != nil && !all.count;
            for (id c in all) {
                id v = Ask(c, @"VPN"); NSUUID *u = Ask(c, @"identifier"); if (!v || ![u isKindOfClass:NSUUID.class]) continue;
                if (!first) first = u;
                SEL is = NSSelectorFromString(@"isEnabled"); if (!mine && [v respondsToSelector:is] && ((BOOL (*)(id, SEL))objc_msgSend)(v, is)) mine = u;
            }
            if (!mine) mine = first;
            dispatch_semaphore_signal(done);
        });
        if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC))) return 7;
        if (failed) return 8;
        if (!mine) return 100;
        RGSession (*create)(const uuid_t, int) = dlsym(RTLD_DEFAULT, "ne_session_create"); void (*ask)(RGSession, dispatch_queue_t, void (^)(int)) = dlsym(RTLD_DEFAULT, "ne_session_get_status");
        void (*start)(RGSession) = dlsym(RTLD_DEFAULT, "ne_session_start"), (*stop)(RGSession) = dlsym(RTLD_DEFAULT, "ne_session_stop");
        if (!create || !ask || !start || !stop) return 9;
        uuid_t u; [mine getUUIDBytes:u]; RGSession s = create(u, 1); if (!s) return 10;   // 1: a VPN for the whole phone
        if ([what isEqualToString:@"start"]) start(s); else if ([what isEqualToString:@"stop"]) stop(s);
        __block int state = -1;
        ask(s, q, ^(int now) { state = now; dispatch_semaphore_signal(done); });   // also makes sure that what was asked before has gone out
        if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC))) return 11;
        return state < 0 || state > 5 ? 12 : state == 0 ? 101 : 100 + state;
    }
}
int main(int count, char **args) { int n = Do(count, args); printf("%d\n", n); fflush(stdout); return n; }
