// The Liquid Glass slider in Settings > Display & Brightness, right under Light and Dark (iOS 27 has it in Appearance).
// The same setting as the one in Reglass's own page.
#import "RGShared.h"
#import <objc/message.h>
#import <objc/runtime.h>

@interface PSSpecifier : NSObject
+ (instancetype)groupSpecifierWithID:(NSString *)i name:(NSString *)n;
+ (instancetype)preferenceSpecifierNamed:(NSString *)n target:(id)t set:(SEL)s get:(SEL)g detail:(Class)d cell:(long long)c edit:(Class)e;
@property (nonatomic) long long cellType;
@property (nonatomic, retain) NSString *identifier;
- (id)propertyForKey:(NSString *)k;
- (void)setProperty:(id)v forKey:(NSString *)k;
@end
@interface PSListController : UIViewController
- (NSArray *)specifiers;
- (PSSpecifier *)specifierForID:(NSString *)i;
- (void)insertContiguousSpecifiers:(NSArray *)a atIndex:(long long)i animated:(BOOL)y;
@end

#define kGroup @"RGLiquidGlassGroup"
#define kSlider @"RGLiquidGlass"

// That page, by its Light and Dark pictures: they are the first thing on it.
static BOOL IsDisplay(NSArray *all) {
    for (NSUInteger i = 0; i < MIN(all.count, 8); i++) {
        PSSpecifier *s = all[i]; id c = [s propertyForKey:@"cellClass"];
        NSString *n = [c isKindOfClass:NSString.class] ? c : c && object_isClass(c) ? NSStringFromClass(c) : nil;
        if ([n containsString:@"DeviceAppearance"]) return YES;
    }
    return NO;
}
static void AddSlider(PSListController *p) {
    NSArray *all = [p specifiers]; if (!all.count || [p specifierForID:kSlider] || !(IsDisplay(all) || [NSStringFromClass(p.class) isEqualToString:@"DBSSettingsController"])) return;
    long long at = -1;   // before the second group
    for (NSUInteger i = 1; i < all.count; i++) if (((PSSpecifier *)all[i]).cellType == 0) { at = i; break; }
    if (at < 0) return;
    Class c = NSClassFromString(@"PSSpecifier");
    PSSpecifier *g = [c groupSpecifierWithID:kGroup name:@"Liquid Glass"]; [g setProperty:@"Left is clear, right is tinted." forKey:@"footerText"];
    PSSpecifier *s = [c preferenceSpecifierNamed:nil target:p set:@selector(setPreferenceValue:specifier:) get:@selector(readPreferenceValue:) detail:Nil cell:5 edit:Nil];
    s.identifier = kSlider;
    NSDictionary *d = @{ @"key" : @"glass", @"defaults" : kRGDomain, @"PostNotification" : @"com.stefanncm.reglass.changed", @"default" : @50, @"min" : @0, @"max" : @100, @"isContinuous" : @YES };
    for (NSString *k in d) [s setProperty:d[k] forKey:k];
    [p insertContiguousSpecifiers:@[ g, s ] atIndex:at animated:NO];
}

%group Display
%hook PSListController
- (void)viewWillAppear:(BOOL)a { @try { AddSlider(self); } @catch (NSException *e) {} %orig; }
- (void)reloadSpecifiers { %orig; @try { AddSlider(self); } @catch (NSException *e) {} }
%end
%end

void RGStartDisplay(void) {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.Preferences"]) return;
    Class l = NSClassFromString(@"PSListController"), s = NSClassFromString(@"PSSpecifier");
    for (NSString *n in @[ @"specifiers", @"specifierForID:", @"insertContiguousSpecifiers:atIndex:animated:", @"setPreferenceValue:specifier:", @"readPreferenceValue:", @"reloadSpecifiers" ]) if (![l instancesRespondToSelector:NSSelectorFromString(n)]) return;
    if (![s respondsToSelector:@selector(groupSpecifierWithID:name:)] || ![s respondsToSelector:@selector(preferenceSpecifierNamed:target:set:get:detail:cell:edit:)]) return;
    %init(Display);
}
