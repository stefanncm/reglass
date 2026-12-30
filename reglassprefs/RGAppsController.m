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
        Group(nil, @"The tab bar, or a row of buttons at the bottom, becomes one round button when you scroll. It comes back when you tap it or scroll to the top. Tapped while the page still moves, it stays open until you scroll again after the page has stopped. Hold the round button to change both switches of this page in the app itself."),
        Switch(self, @"Shrink Tab Bar on Scroll", [@"shrink." stringByAppendingString:app], NO),
        Group(nil, @"The bar also comes back by itself as soon as the page stands still. For apps like Photos, where the newest is at the bottom. Works together with the switch above."),
        Switch(self, @"Expand When Scrolling Stops", [@"expand." stringByAppendingString:app], NO),
    ] mutableCopy];
}
@end

// The glass of Reglass itself, which runs in Settings; without it a blur.
@interface UIView (RGGlass)
- (instancetype)initWithStyle:(int)style;
@end
static UIView *Glass(void) {
    Class c = NSClassFromString(@"RGGlassView");
    UIView *g = nil;
    if ([c isSubclassOfClass:UIView.class] && [c instancesRespondToSelector:@selector(initWithStyle:)]) g = [(UIView *)[c alloc] initWithStyle:0];
    if (!g) { g = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial]]; g.clipsToBounds = YES; }
    g.userInteractionEnabled = NO;
    return g;
}

#define kBar 46.0
#define kSide 16.0

@interface RGAppsController : PSListController <UITextFieldDelegate>
@end
@implementation RGAppsController {
    NSArray<PSSpecifier *> *_user, *_system;
    UIView *_bar, *_fieldGlass, *_closeGlass;
    UITextField *_field;
    UIButton *_close;
    BOOL _searching;
    CGFloat _keyboard;   // how much of the page it covers
}

- (void)collect {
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
    _user = user; _system = system;
}

- (NSArray *)matching:(NSArray<PSSpecifier *> *)all {
    NSString *t = [_searching ? _field.text ?: @"" : @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (!t.length) return all;
    NSMutableArray *out = [NSMutableArray new];
    for (PSSpecifier *s in all) if ([s.name rangeOfString:t options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch].location != NSNotFound) [out addObject:s];
    return out;
}

- (NSArray *)specifiers {
    if (_specifiers) return _specifiers;
    if (!_user) [self collect];
    NSArray *user = [self matching:_user], *system = [self matching:_system];
    NSMutableArray *all = [NSMutableArray new];
    if (user.count) { [all addObject:Group(@"Your Apps", nil)]; [all addObjectsFromArray:user]; }
    if (system.count) { [all addObject:Group(@"Apple and System Apps", nil)]; [all addObjectsFromArray:system]; }
    if (!all.count) [all addObject:Group(nil, @"No apps found.")];
    return _specifiers = all;
}

// ---------------------------------------------------------------- search ---

- (void)viewDidLoad {
    [super viewDidLoad];
    NSNotificationCenter *c = NSNotificationCenter.defaultCenter;
    [c addObserver:self selector:@selector(keyboardMoves:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [c addObserver:self selector:@selector(keyboardMoves:) name:UIKeyboardWillHideNotification object:nil];
    [self showButton];
}
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; [_bar removeFromSuperview]; }

- (void)showButton {
    UIBarButtonItem *b = nil;
    if (!_searching) {
        b = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"magnifyingglass"] style:UIBarButtonItemStylePlain target:self action:@selector(openSearch)];
        b.accessibilityLabel = @"Search";
    }
    self.navigationItem.rightBarButtonItem = b;
}

- (void)buildBar {
    if (_bar) return;
    _bar = [UIView new];
    _fieldGlass = Glass(); _closeGlass = Glass();
    _field = [UITextField new];
    _field.placeholder = @"Search";
    _field.font = [UIFont systemFontOfSize:17];
    _field.autocorrectionType = UITextAutocorrectionTypeNo; _field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _field.spellCheckingType = UITextSpellCheckingTypeNo;
    _field.returnKeyType = UIReturnKeySearch;
    _field.clearButtonMode = UITextFieldViewModeNever;
    _field.delegate = self;
    [_field addTarget:self action:@selector(typed) forControlEvents:UIControlEventEditingChanged];
    UIImageSymbolConfiguration *size = [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightMedium];
    UIImageView *glass = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"magnifyingglass" withConfiguration:size]];
    glass.tintColor = UIColor.labelColor; glass.contentMode = UIViewContentModeCenter; glass.frame = CGRectMake(0, 0, 46, kBar);
    UIView *left = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 46, kBar)]; [left addSubview:glass];
    _field.leftView = left; _field.leftViewMode = UITextFieldViewModeAlways;
    _close = [UIButton buttonWithType:UIButtonTypeSystem];
    [_close setImage:[UIImage systemImageNamed:@"xmark" withConfiguration:size] forState:UIControlStateNormal];
    _close.tintColor = UIColor.labelColor; _close.accessibilityLabel = @"Close search";
    [_close addTarget:self action:@selector(closeSearch) forControlEvents:UIControlEventTouchUpInside];
    for (UIView *v in @[ _fieldGlass, _closeGlass, _field, _close ]) [_bar addSubview:v];
}

- (void)placeBar {
    UIView *page = _bar.superview;
    if (!page) return;
    CGSize z = page.bounds.size;
    CGFloat left = MAX(kSide, page.safeAreaInsets.left), right = MAX(kSide, page.safeAreaInsets.right), below = MAX(_keyboard, page.safeAreaInsets.bottom) + 10;
    _bar.frame = CGRectMake(left, z.height - below - kBar, z.width - left - right, kBar);
    CGFloat w = _bar.bounds.size.width, field = w - kBar - 8;
    _field.frame = _fieldGlass.frame = CGRectMake(0, 0, field, kBar);
    _close.frame = _closeGlass.frame = CGRectMake(w - kBar, 0, kBar, kBar);
    if ([_fieldGlass isKindOfClass:UIVisualEffectView.class]) _fieldGlass.layer.cornerRadius = _closeGlass.layer.cornerRadius = kBar / 2;
}

- (void)showBar:(BOOL)show {
    UIView *page = self.navigationController.view ?: self.view;
    UIView *bar = _bar;
    if (show) {
        if (bar.superview != page) { bar.alpha = 0; [page addSubview:bar]; }
        [UIView performWithoutAnimation:^{ [self placeBar]; [bar layoutIfNeeded]; }];
        [UIView animateWithDuration:.2 animations:^{ bar.alpha = 1; }];
    } else [UIView animateWithDuration:.2 animations:^{ bar.alpha = 0; } completion:^(BOOL f) { if (bar.alpha < .01) [bar removeFromSuperview]; }];
    UIEdgeInsets i = self.additionalSafeAreaInsets; i.bottom = show ? kBar + 20 : 0; self.additionalSafeAreaInsets = i;   // the last apps can be scrolled above it
}

- (void)openSearch {
    if (_searching) return;
    _searching = YES;
    [self buildBar];
    [self showButton];
    [self showBar:YES];
    [_field becomeFirstResponder];
}
- (void)closeSearch {
    if (!_searching) return;
    BOOL typed = _field.text.length > 0;
    [_field resignFirstResponder];
    _searching = NO; _field.text = nil;
    [self showBar:NO];
    [self showButton];
    if (typed) [self reloadSpecifiers];
}
- (void)typed {
    [self reloadSpecifiers];
    UITableView *t = self.table;
    [t setContentOffset:CGPointMake(t.contentOffset.x, -t.adjustedContentInset.top) animated:NO];
}
- (BOOL)textFieldShouldReturn:(UITextField *)f { [f resignFirstResponder]; return NO; }

- (void)keyboardMoves:(NSNotification *)n {
    UIView *page = _bar.superview;
    CGRect k = [n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    if ([n.name isEqualToString:UIKeyboardWillHideNotification] || CGRectIsEmpty(k)) _keyboard = 0;
    else if (page.window) _keyboard = MAX(0, page.bounds.size.height - CGRectGetMinY([page convertRect:[page.window convertRect:k fromCoordinateSpace:page.window.screen.coordinateSpace] fromView:nil]));
    if (!page) return;
    NSTimeInterval d = [n.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    NSUInteger curve = [n.userInfo[UIKeyboardAnimationCurveUserInfoKey] unsignedIntegerValue];
    [UIView animateWithDuration:d delay:0 options:curve << 16 | UIViewAnimationOptionBeginFromCurrentState animations:^{ [self placeBar]; } completion:nil];
}

// The bar stands above the page, so it steps aside while one app's own page is open.
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self showButton]; if (_searching) [self showBar:YES]; }
- (void)viewWillDisappear:(BOOL)animated { [super viewWillDisappear:animated]; if (_searching) { [_field resignFirstResponder]; [self showBar:NO]; } }
- (void)viewDidLayoutSubviews { [super viewDidLayoutSubviews]; if (_searching && !self.view.window.isHidden) [self placeBar]; }
@end
