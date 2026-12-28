// "Show Taps": a circle under each finger, for screen recordings. Off unless switched on.
// Only drawn, never in the way of a touch. Not on keyboards and not on the passcode: a recording must not give those away.
#import "RGShared.h"
#import <objc/runtime.h>
#import <objc/message.h>

static NSMapTable<UITouch *, CALayer *> *sDots;
static NSHashTable<CALayer *> *sAll;

static BOOL Private(UITouch *t) {
    NSString *w = NSStringFromClass(t.window.class);
    for (NSString *n in @[ @"Keyboard", @"TextEffects", @"SystemGesture" ]) if ([w containsString:n]) return YES;
    int i = 0;
    for (UIResponder *r = t.view; r && i < 40; r = r.nextResponder, i++) {
        NSString *c = NSStringFromClass(r.class);
        if ([c containsString:@"Passcode"] || [c containsString:@"Keyboard"] || [c containsString:@"NumberPad"] || [c containsString:@"UIKB"]) return YES;
        if ([r isKindOfClass:UITextField.class] && ((UITextField *)r).secureTextEntry) return YES;
    }
    return NO;
}

static void Drop(CALayer *l) {
    [CATransaction begin];
    [CATransaction setAnimationDuration:.3];
    [CATransaction setCompletionBlock:^{ [l removeFromSuperlayer]; }];
    l.opacity = 0;
    [CATransaction commit];
}

// iOS can take a finger away without telling the window (0.2.92: a circle stayed in the corner for good). So as long as
// there are circles, they are looked at now and then.
static void Sweep(void) {
    static BOOL waiting;
    if (waiting || !sDots.count) return;
    waiting = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        waiting = NO;
        @try {
            NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
            NSMutableArray *gone = [NSMutableArray new];
            for (UITouch *t in sDots.keyEnumerator.allObjects)
                if (t.phase == UITouchPhaseEnded || t.phase == UITouchPhaseCancelled || !t.window || now - t.timestamp > 3) [gone addObject:t];
            for (UITouch *t in gone) { CALayer *l = [sDots objectForKey:t]; [sDots removeObjectForKey:t]; if (l) Drop(l); }
            // Also those whose finger no longer exists at all.
            for (CALayer *l in sAll.allObjects) if (l.superlayer && l.opacity > 0 && ![sDots.objectEnumerator.allObjects containsObject:l]) Drop(l);
        } @catch (NSException *x) {}
        Sweep();
    });
}

static void Show(UIEvent *e) {
    for (UITouch *t in e.allTouches) {
        CALayer *l = [sDots objectForKey:t];
        BOOL over = t.phase == UITouchPhaseEnded || t.phase == UITouchPhaseCancelled;
        if (over || !RG.showTaps || !t.window) { if (l) { [sDots removeObjectForKey:t]; Drop(l); } continue; }
        if (!l) {
            if (t.phase != UITouchPhaseBegan || Private(t)) continue;
            l = [CALayer layer];
            l.bounds = CGRectMake(0, 0, 46, 46); l.cornerRadius = 23;
            l.backgroundColor = [UIColor colorWithWhite:1 alpha:.38].CGColor;
            l.borderColor = [UIColor colorWithWhite:1 alpha:.95].CGColor; l.borderWidth = 2;
            l.shadowColor = UIColor.blackColor.CGColor; l.shadowOpacity = .55; l.shadowRadius = 4; l.shadowOffset = CGSizeZero;
            l.shadowPath = [UIBezierPath bezierPathWithOvalInRect:l.bounds].CGPath;
            l.zPosition = 1e5;
            [sDots setObject:l forKey:t]; [sAll addObject:l];
        }
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        if (l.superlayer != t.window.layer) [t.window.layer addSublayer:l];
        l.position = [t locationInView:t.window];
        [CATransaction commit];
    }
    Sweep();
}

// While the details are recorded: where the fingers are, but not on keyboards or the passcode.
static void Write(UIEvent *e) {
    static CFTimeInterval last; CFTimeInterval now = CACurrentMediaTime(); BOOL moved = NO;
    for (UITouch *t in e.allTouches) {
        NSString *what = t.phase == UITouchPhaseBegan ? @"down" : t.phase == UITouchPhaseMoved ? @"at" : t.phase == UITouchPhaseEnded ? @"up" : t.phase == UITouchPhaseCancelled ? @"taken by iOS" : nil;
        if (!what || !t.window || Private(t) || [NSStringFromClass(t.window.class) isEqualToString:@"RGPillWindow"]) continue;
        if (t.phase == UITouchPhaseMoved) { if (now - last < .03) continue; moved = YES; }
        CGPoint p = [t locationInView:t.window];
        RGRec([NSString stringWithFormat:@"finger %@ %.0f %.0f%@", what, p.x, p.y, t.phase == UITouchPhaseBegan ? [@" " stringByAppendingString:NSStringFromClass(t.window.class)] : @""]);
    }
    if (moved) last = now;
}

void RGStartTaps(void) {
    static BOOL done;
    if (done || !(RG.showTaps || RGRecording)) return;
    done = YES;
    sDots = [NSMapTable weakToStrongObjectsMapTable]; sAll = [NSHashTable weakObjectsHashTable];
    SEL s = @selector(sendEvent:);
    Method m = class_getInstanceMethod(UIWindow.class, s);
    if (!m) return;
    void (*before)(id, SEL, UIEvent *) = (void *)method_getImplementation(m);
    IMP now = imp_implementationWithBlock(^(UIWindow *w, UIEvent *e) {
        if (RGRecording) @try { if (e.type == UIEventTypeTouches) Write(e); } @catch (NSException *x) {}
        if (RG.showTaps || sDots.count) @try { if (e.type == UIEventTypeTouches) Show(e); } @catch (NSException *x) {}
        before(w, s, e);
    });
    if (!class_addMethod(UIWindow.class, s, now, method_getTypeEncoding(m))) method_setImplementation(m, now);
}
