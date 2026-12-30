// What Reglass adds to a report of Flightbox (stefanncm/flightbox), the recorder that was a part of Reglass up to 0.3.46.
// Only names in the process's own notification centre: without Flightbox nothing here is ever called.
#import "RGShared.h"

BOOL RGRecording;

void RGRec(NSString *line) {
    if (RGRecording && NSThread.isMainThread) [NSNotificationCenter.defaultCenter postNotificationName:@"com.stefanncm.flightbox.line" object:line];
}

void RGReport(NSString *(^note)(void)) {
    static BOOL done; if (done) return;
    done = YES;
    NSNotificationCenter *c = NSNotificationCenter.defaultCenter;
    [c addObserverForName:@"com.stefanncm.flightbox.began" object:nil queue:nil usingBlock:^(NSNotification *n) { RGRecording = YES; }];
    [c addObserverForName:@"com.stefanncm.flightbox.ended" object:nil queue:nil usingBlock:^(NSNotification *n) { RGRecording = NO; }];
    [c addObserverForName:@"com.stefanncm.flightbox.notes" object:nil queue:nil usingBlock:^(NSNotification *n) {
        if ([n.object isKindOfClass:NSMutableString.class]) @try { [n.object appendFormat:@"\n%@\n", note()]; } @catch (NSException *e) { [n.object appendFormat:@"\nReglass: %@ %@\n", e.name, e.reason]; }
    }];
    if (RGInHome) [c addObserverForName:@"com.stefanncm.flightbox.look" object:nil queue:nil usingBlock:^(NSNotification *n) {
        static NSString *was; NSString *s = nil; @try { s = RGIconSizeNow(); } @catch (NSException *e) {}
        if (s && ![s isEqualToString:was]) { was = s; RGRec(s); }
    }];
}
