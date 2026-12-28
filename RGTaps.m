// "Show Taps": a circle under each finger, for screen recordings. Off unless switched on.
// Only drawn, never in the way of a touch. Not on keyboards and not on the passcode: a recording must not give those away.
#import "RGShared.h"
#import <objc/runtime.h>
#import <objc/message.h>

static NSMapTable<UITouch *, CALayer *> *sDots;

static BOOL Private(UITouch *t) {
    NSString *w = NSStringFromClass(t.window.class);
    for (NSString *n in @[ @"Keyboard", @"TextEffects", @"SystemGesture", @"Secure" ]) if ([w containsString:n]) return YES;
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
            [sDots setObject:l forKey:t];
        }
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        if (l.superlayer != t.window.layer) [t.window.layer addSublayer:l];
        l.position = [t locationInView:t.window];
        [CATransaction commit];
    }
}

void RGStartTaps(void) {
    static BOOL done;
    if (done || !RG.showTaps) return;
    done = YES;
    sDots = [NSMapTable weakToStrongObjectsMapTable];
    SEL s = @selector(sendEvent:);
    Method m = class_getInstanceMethod(UIWindow.class, s);
    if (!m) return;
    void (*before)(id, SEL, UIEvent *) = (void *)method_getImplementation(m);
    IMP now = imp_implementationWithBlock(^(UIWindow *w, UIEvent *e) {
        if (RG.showTaps || sDots.count) @try { if (e.type == UIEventTypeTouches) Show(e); } @catch (NSException *x) {}
        before(w, s, e);
    });
    if (!class_addMethod(UIWindow.class, s, now, method_getTypeEncoding(m))) method_setImplementation(m, now);
}
