// Safe mode for apps. Each launch on screen is counted before the app has drawn anything and
// uncounted once it has run for a while or was left normally. Two launches in a row that did
// neither mean the app keeps crashing or freezing: Reglass then stays out of it, until "Try paused apps
// again" is tapped in Settings, or a new version of Reglass is installed.
#import "RGShared.h"

#define kMaxCrashes 2

static NSString *File(void) {
    NSString *dir = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    return [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"com.stefanncm.reglass.%@.plist", NSBundle.mainBundle.bundleIdentifier]];
}

static int Count(void) {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:File()];
    if (![d[@"count"] isKindOfClass:NSNumber.class] || ![d[@"retry"] isKindOfClass:NSNumber.class] || ![@RG_VERSION isEqual:d[@"version"]]) return 0;
    return [d[@"retry"] intValue] == RG.retry ? [d[@"count"] intValue] : 0;
}

static void SetCount(int n) {
    if (n) {
        [NSFileManager.defaultManager createDirectoryAtPath:File().stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        [@{ @"count": @(n), @"retry": @(RG.retry), @"version": @RG_VERSION } writeToFile:File() atomically:YES];
    } else [NSFileManager.defaultManager removeItemAtPath:File() error:nil];
}

BOOL RGGuardAllows(void) { return Count() < kMaxCrashes; }

static BOOL sCounted, sDone, sMarked;   // sMarked: counted for this one turn of the run loop only
static int sBefore, sMarks;

static void Survived(void) { if (sCounted) { sCounted = NO; SetCount(0); } }

// Called before the first change on screen, so an app that freezes or crashes while it is still
// showing its launch picture counts too.
void RGGuardWorking(void) {
    if (RGInHome) {   // counted its own way, see below
        static BOOL once;
        if (!once) { once = YES; RGGuardHomePart(); }
        return;
    }
    if (sDone) return;
    if (UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) {
        // Launching in the background, where iOS may end an app at any time, or the first layout of
        // a normal launch: only getting stuck in this very step counts.
        if (!sMarked && sMarks < 6) { sMarked = YES; sMarks++; SetCount(sBefore + 1); }
        return;
    }
    sDone = sCounted = YES;
    SetCount(sBefore + 1);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (RGIsShareHelper() || RGIsScreenshots() || RGIsFaceID() ? 2 : 8) * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ Survived(); });
}

void RGGuardTurn(void) {
    if (!sMarked) return;
    sMarked = NO;
    if (!sDone) SetCount(sBefore);
}

void RGGuardStart(void) {
    sBefore = Count();
    sMarked = YES;   // loading counts too, until the app runs
    SetCount(sBefore + 1);
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil usingBlock:^(NSNotification *n) { Survived(); }];
}

BOOL RGGuardCounts(void) { return Count() == sBefore + 1; }   // the count could be written down

// SpringBoard: a crash there takes the whole Home Screen along. Its start is counted until it has been
// up for ten seconds, and so is each first use of a part Reglass changes (RGGuardHomePart, for example
// Control Center opening) until five seconds later. The count from before goes back only when such a
// part has worked, not at the start: a crash on every opening of Control Center adds up too.
// Two in a row: Reglass changes nothing in SpringBoard until "Try Paused Apps Again" and a respring, or
// a new version.
static int sHomeOpen;      // things being watched right now
static BOOL sPartWorked;

static void HomeBegin(void) { if (!sHomeOpen++) SetCount(sBefore + 1); }
static void HomeEnd(void) { if (!--sHomeOpen) { if (sPartWorked) sBefore = 0; SetCount(sBefore); } }

void RGGuardHomePart(void) {
    HomeBegin();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ sPartWorked = YES; HomeEnd(); });
}

// The Customise page of the Lock Screen: counted from when it opens until it has been up for five seconds or was
// closed. Not from the start of its process, which iOS may end at any time.
void RGPosterGuard(BOOL begin) {
    static int turn; int mine = ++turn;
    if (!begin) { SetCount(0); return; }
    SetCount(Count() + 1);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ if (mine == turn) SetCount(0); });
}

BOOL RGGuardHome(void) {
    sBefore = Count();
    if (sBefore >= kMaxCrashes) return NO;
    HomeBegin();
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        static dispatch_once_t once;
        dispatch_once(&once, ^{ dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ HomeEnd(); }); });
    }];
    return YES;
}
