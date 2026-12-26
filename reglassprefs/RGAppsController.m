// Settings per app: use Reglass there or not, and whether its tab bar shrinks on scrolling.
#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>

#define kDomain  @"com.stefanncm.reglass.prefs"
#define kChanged @"com.stefanncm.reglass.changed"

@interface LSApplicationProxy : NSObject
@property (nonatomic, readonly) NSString *localizedName, *applicationIdentifier, *applicationType;
@property (nonatomic, readonly) NSArray *appTags;
@end
@interface LSApplicationWorkspace : NSObject
+ (instancetype)defaultWorkspace;
- (NSArray<LSApplicationProxy *> *)allInstalledApplications;
@end
@interface UIImage (RGPrivate)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bundleID format:(int)format scale:(CGFloat)scale;
@end

static PSSpecifier *Switch(id target, NSString *title, NSString *key, BOOL def) {
    PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:title target:target set:@selector(setPreferenceValue:specifier:) get:@selector(readPreferenceValue:) detail:nil cell:PSSwitchCell edit:nil];
    [s setProperty:key forKey:@"key"];
    [s setProperty:kDomain forKey:@"defaults"];
    [s setProperty:@(def) forKey:@"default"];
    [s setProperty:kChanged forKey:@"PostNotification"];
    return s;
}

static PSSpecifier *Group(NSString *title, NSString *footer) {
    PSSpecifier *g = [PSSpecifier groupSpecifierWithName:title];
    if (footer) [g setProperty:footer forKey:@"footerText"];
    return g;
}

@interface RGAppController : PSListController
@end
@implementation RGAppController
- (NSArray *)specifiers {
    if (_specifiers) return _specifiers;
    NSString *app = [self.specifier propertyForKey:@"rgApp"];
    self.title = self.specifier.name;
    return _specifiers = [@[
        Group(nil, @"Turn this off if the app looks wrong or misbehaves. Close and reopen the app after a change."),
        Switch(self, @"Use Reglass", [@"on." stringByAppendingString:app], YES),
        Group(nil, @"The tab bar becomes one round button while you scroll down, and comes back when you scroll up or tap it."),
        Switch(self, @"Shrink Tab Bar on Scroll", [@"shrink." stringByAppendingString:app], [app isEqualToString:@"com.apple.Music"]),
    ] mutableCopy];
}
@end

@interface RGAppsController : PSListController
@end
@implementation RGAppsController
- (NSArray *)specifiers {
    if (_specifiers) return _specifiers;
    NSMutableArray *user = [NSMutableArray new], *system = [NSMutableArray new];
    Class ws = NSClassFromString(@"LSApplicationWorkspace");
    for (LSApplicationProxy *a in [[ws defaultWorkspace] allInstalledApplications]) {
        NSString *name = a.localizedName, *app = a.applicationIdentifier;
        if (!name.length || !app.length || [a.appTags containsObject:@"hidden"] || [app isEqualToString:@"com.apple.springboard"]) continue;
        PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:name target:self set:nil get:nil detail:RGAppController.class cell:PSLinkCell edit:nil];
        [s setProperty:app forKey:@"rgApp"];
        if ([UIImage respondsToSelector:@selector(_applicationIconImageForBundleIdentifier:format:scale:)]) {
            UIImage *icon = [UIImage _applicationIconImageForBundleIdentifier:app format:0 scale:UIScreen.mainScreen.scale];
            if (icon) [s setProperty:icon forKey:@"iconImage"];
        }
        [[a.applicationType isEqualToString:@"User"] ? user : system addObject:s];
    }
    NSSortDescriptor *byName = [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES selector:@selector(localizedCaseInsensitiveCompare:)];
    [user sortUsingDescriptors:@[byName]]; [system sortUsingDescriptors:@[byName]];
    NSMutableArray *all = [NSMutableArray new];
    if (user.count) { [all addObject:Group(@"Your Apps", nil)]; [all addObjectsFromArray:user]; }
    if (system.count) { [all addObject:Group(@"Apple and System Apps", nil)]; [all addObjectsFromArray:system]; }
    return _specifiers = all;
}
@end
