// "Reglass Recorder": a button for Control Center that shows and hides the floating circle, the same switch as Floating
// Recorder in Settings. iOS 15-17 load buttons of others only with CCSupport (opa334); without it this just isn't there.
#import <UIKit/UIKit.h>
#import <notify.h>

@interface CCUIToggleModule : NSObject   // iOS's own, ControlCenterUIKit
- (void)refreshState;
@end
@interface RGRecorderModule : CCUIToggleModule
@end

#define kDomain CFSTR("com.stefanncm.reglass.prefs")
static const char *kSet = "com.stefanncm.reglass.changed", *kDone = "com.stefanncm.reglass.updated";   // as RGShared.h

@implementation RGRecorderModule { int _token; }

- (instancetype)init {
    if ((self = [super init])) {
        __weak RGRecorderModule *me = self;
        notify_register_dispatch(kDone, &_token, dispatch_get_main_queue(), ^(int t) { [me refreshState]; });   // switched in Settings
    }
    return self;
}
- (void)dealloc { notify_cancel(_token); }

- (UIImage *)glyph { return [UIImage systemImageNamed:@"record.circle" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:27 weight:UIImageSymbolWeightRegular]]; }
- (UIImage *)iconGlyph { return [self glyph]; }
- (UIImage *)selectedIconGlyph { return [self glyph]; }
- (UIColor *)selectedColor { return UIColor.systemRedColor; }

- (BOOL)isSelected {
    CFPreferencesSynchronize(kDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    id v = CFBridgingRelease(CFPreferencesCopyValue(CFSTR("recorder"), kDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost));
    return [v respondsToSelector:@selector(boolValue)] && [v boolValue];
}
- (void)setSelected:(BOOL)on {
    CFPreferencesSetValue(CFSTR("recorder"), on ? kCFBooleanTrue : kCFBooleanFalse, kDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesSynchronize(kDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    notify_post(kSet);
    [self refreshState];
}

@end
