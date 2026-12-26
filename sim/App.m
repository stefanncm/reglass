// A small app with every kind of bar, to try Reglass in the iPhone simulator.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
static NSString *Page(void) { return NSProcessInfo.processInfo.environment[@"RGPAGE"] ?: @"root"; }

@interface List : UITableViewController @end
@implementation List
- (void)viewDidLoad {
    [super viewDidLoad];
    [self.tableView registerClass:UITableViewCell.class forCellReuseIdentifier:@"c"];
    UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(open)];
    UIBarButtonItem *more = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis"] style:UIBarButtonItemStylePlain target:self action:@selector(open)];
    self.navigationItem.rightBarButtonItems = @[ add, more ];
    if ([Page() isEqual:@"filter"]) {   // like Music: a round filter button the app made itself, and a circled symbol
        UIButton *f = [UIButton buttonWithType:UIButtonTypeSystem]; [f setImage:[UIImage systemImageNamed:@"line.3.horizontal.decrease.circle.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:25]] forState:UIControlStateNormal];
        self.navigationItem.rightBarButtonItems = @[ [[UIBarButtonItem alloc] initWithCustomView:f] ];
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis.circle"] menu:nil];
    } else if ([Page() isEqual:@"late"]) {   // like Settings > Wi-Fi, where Edit arrives after the page
        self.navigationItem.rightBarButtonItems = nil;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            [self.navigationItem setRightBarButtonItems:@[ [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(open)] ] animated:YES]; });
    }
    if (self.navigationController.viewControllers.firstObject == self) {
        if (![Page() isEqual:@"filter"]) self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Edit" style:UIBarButtonItemStylePlain target:self action:@selector(open)];
        self.navigationItem.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
        self.navigationItem.hidesSearchBarWhenScrolling = NO;
    } else self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    UIBarButtonItem *gap = [UIBarButtonItem flexibleSpaceItem];
    self.toolbarItems = @[ [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"square.and.arrow.up"] style:UIBarButtonItemStylePlain target:self action:@selector(open)], gap,
        [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"folder"] style:UIBarButtonItemStylePlain target:self action:@selector(open)],
        [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"trash"] style:UIBarButtonItemStylePlain target:self action:@selector(open)], gap,
        [[UIBarButtonItem alloc] initWithTitle:@"Done" style:UIBarButtonItemStyleDone target:self action:@selector(open)] ];
}
- (void)open { List *l = [[List alloc] initWithStyle:UITableViewStylePlain]; l.title = @"Songs"; [self.navigationController pushViewController:l animated:YES]; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return 60; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"c" forIndexPath:p];
    c.textLabel.text = [NSString stringWithFormat:@"Row %ld, some text to see through glass", (long)p.row];
    c.imageView.image = [UIImage systemImageNamed:@"music.note.list"];
    c.imageView.tintColor = @[UIColor.systemOrangeColor, UIColor.systemPinkColor, UIColor.systemBlueColor][p.row % 3];
    return c;
}
@end

// An app's own kind of tab bar, with a layout of its own after iOS's.
@interface OwnTabBar : UITabBar @end
@implementation OwnTabBar
- (void)layoutSubviews { [super layoutSubviews]; for (UIView *v in self.subviews) if ([v isKindOfClass:UIControl.class]) v.frame = CGRectOffset(v.frame, 0, 2); }
@end
static BOOL dragging;
@interface Fake : UITableView @end
@implementation UIScrollView (Fake)
- (BOOL)rg_dragging { return dragging || [self rg_dragging]; }
@end

@interface YTPivotBarView : UIView @end
@implementation YTPivotBarView @end
@interface YTPivotBarItemView : UIView @end
@implementation YTPivotBarItemView @end

@interface Delegate : UIResponder <UIApplicationDelegate> @property (nonatomic) UIWindow *window; @end
@implementation Delegate
- (BOOL)application:(UIApplication *)a didFinishLaunchingWithOptions:(NSDictionary *)o {
    NSMutableArray *tabs = [NSMutableArray new];
    NSArray *names = @[ @"World Clock", @"Alarms", @"Stopwatch", @"Timers" ], *icons = @[ @"globe", @"alarm.fill", @"stopwatch.fill", @"timer" ];
    for (int i = 0; i < 4; i++) {
        List *l = [[List alloc] initWithStyle:UITableViewStylePlain]; l.title = names[i];
        UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:l];
        n.navigationBar.prefersLargeTitles = YES;
        n.tabBarItem = [[UITabBarItem alloc] initWithTitle:names[i] image:[UIImage systemImageNamed:icons[i]] tag:i];
        if (i == 0) n.tabBarItem.badgeValue = @"11";
        [tabs addObject:n];
    }
    UITabBarController *t = [UITabBarController new]; t.viewControllers = tabs;
    if ([Page() isEqual:@"own"]) {
        t = [UITabBarController new]; [t setValue:[OwnTabBar new] forKey:@"tabBar"]; t.viewControllers = tabs;
        t.tabBar.unselectedItemTintColor = UIColor.secondaryLabelColor;
        UITabBarAppearance *ap = [UITabBarAppearance new];
        ap.stackedLayoutAppearance.normal.iconColor = UIColor.grayColor;
        ap.stackedLayoutAppearance.normal.titleTextAttributes = @{ NSForegroundColorAttributeName: UIColor.grayColor };
        t.tabBar.standardAppearance = ap;
    }
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.tintColor = UIColor.systemOrangeColor;
    BOOL bar = [Page() isEqual:@"toolbar"];
    if (bar) { UINavigationController *n = tabs[0]; t.viewControllers = @[]; n.toolbarHidden = NO; self.window.rootViewController = n; } else self.window.rootViewController = t;
    if ([Page() isEqual:@"weather"]) {   // like Weather: a toolbar that belongs to no navigation controller, with page dots in it
        UIViewController *c = [UIViewController new]; c.view.backgroundColor = UIColor.systemTealColor;
        UIToolbar *b = [UIToolbar new]; b.translatesAutoresizingMaskIntoConstraints = NO; [c.view addSubview:b];
        [NSLayoutConstraint activateConstraints:@[ [b.leadingAnchor constraintEqualToAnchor:c.view.leadingAnchor], [b.trailingAnchor constraintEqualToAnchor:c.view.trailingAnchor], [b.bottomAnchor constraintEqualToAnchor:c.view.safeAreaLayoutGuide.bottomAnchor] ]];
        UIPageControl *d = [[UIPageControl alloc] initWithFrame:CGRectMake(0, 0, 120, 28)]; d.numberOfPages = 4; [d setIndicatorImage:[UIImage systemImageNamed:@"location.fill"] forPage:0];
        UIBarButtonItem *(^i)(NSString *) = ^(NSString *n) { return [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:n] style:UIBarButtonItemStylePlain target:nil action:nil]; };
        b.items = @[ i(@"map"), UIBarButtonItem.flexibleSpaceItem, [[UIBarButtonItem alloc] initWithCustomView:d], UIBarButtonItem.flexibleSpaceItem, i(@"list.bullet") ];
        self.window.rootViewController = c;
    }
    if ([Page() isEqual:@"browser"]) self.window.rootViewController = [[NSClassFromString(@"UIDocumentBrowserViewController") alloc] initForOpeningContentTypes:nil];   // like Pages
    if ([Page() isEqual:@"findmy"]) {   // like Find My: a tab bar without a tab bar controller
        UIViewController *c = [UIViewController new]; c.view.backgroundColor = UIColor.systemBrownColor;
        UITabBar *b = [UITabBar new]; b.translatesAutoresizingMaskIntoConstraints = NO; [c.view addSubview:b];
        [NSLayoutConstraint activateConstraints:@[ [b.leadingAnchor constraintEqualToAnchor:c.view.leadingAnchor], [b.trailingAnchor constraintEqualToAnchor:c.view.trailingAnchor], [b.bottomAnchor constraintEqualToAnchor:c.view.bottomAnchor], [b.heightAnchor constraintEqualToConstant:83] ]];
        NSMutableArray *a = [NSMutableArray new]; for (NSString *n in @[ @"person.2.fill", @"laptopcomputer.and.iphone", @"circle.grid.2x2.fill", @"person.circle.fill" ]) [a addObject:[[UITabBarItem alloc] initWithTitle:@"Item" image:[UIImage systemImageNamed:n] tag:0]];
        b.items = a; b.selectedItem = a[2]; self.window.rootViewController = c;
    }
    if ([Page() hasPrefix:@"youtube"]) {   // like YouTube: a tab bar of its own
        UIViewController *c = [UIViewController new]; c.view = [[List alloc] initWithStyle:UITableViewStylePlain].view; CGSize z = UIScreen.mainScreen.bounds.size;
        UIViewController *root = [UIViewController new]; List *l = [[List alloc] initWithStyle:UITableViewStylePlain]; [root addChildViewController:l]; l.view.frame = CGRectMake(0, 0, z.width, z.height); [root.view addSubview:l.view];
        BOOL music = [Page() isEqual:@"youtubemusic"]; NSArray *n = music ? @[ @"house.fill", @"magnifyingglass", @"bookmark", @"tray.and.arrow.down" ] : @[ @"house.fill", @"play.rectangle", @"plus.circle", @"person.crop.circle", @"music.note" ];
        UIView *b = [[NSClassFromString(@"YTPivotBarView") alloc] initWithFrame:CGRectMake(0, z.height - 82, z.width, 82)]; b.backgroundColor = UIColor.systemGray6Color;
        UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, 0, z.width, .5)]; line.backgroundColor = UIColor.separatorColor; [b addSubview:line];
        for (int i = 0; i < n.count; i++) {
            CGFloat w = z.width / n.count; UIView *v = [[NSClassFromString(@"YTPivotBarItemView") alloc] initWithFrame:CGRectMake(w * i, 0, w, 48)];
            UIButton *k = [UIButton buttonWithType:UIButtonTypeCustom]; k.frame = v.bounds; k.selected = i == 0; k.tintColor = UIColor.labelColor; [k setImage:[UIImage systemImageNamed:n[i]] forState:UIControlStateNormal];
            if (music) { k.frame = CGRectMake(0, 0, w, 32); UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(0, 32, w, 12)]; t.text = @"Library"; t.font = [UIFont systemFontOfSize:10]; t.textAlignment = NSTextAlignmentCenter; [v addSubview:t]; }
            [v addSubview:k]; [b addSubview:v];
        }
        [root.view addSubview:b]; self.window.rootViewController = root;
    }
    [self.window makeKeyAndVisible];
    UINavigationController *n = tabs[0]; List *l = n.viewControllers[0];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if ([Page() isEqual:@"detail"]) { [l open]; dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [((List *)n.topViewController).tableView setContentOffset:CGPointMake(0, 330) animated:YES]; }); }
        if ([Page() isEqual:@"scroll"]) [l.tableView setContentOffset:CGPointMake(0, 330) animated:YES];
        if ([Page() hasPrefix:@"shrink"]) {   // scroll with the finger down, then (shrinkback) up again
            method_exchangeImplementations(class_getInstanceMethod(UIScrollView.class, @selector(isDragging)), class_getInstanceMethod(UIScrollView.class, @selector(rg_dragging)));
            dragging = YES;
            for (int i = 1; i <= 30; i++) [l.tableView setContentOffset:CGPointMake(0, i * 12)];
            if ([Page() isEqual:@"shrinkback"]) for (int i = 30; i > 20; i--) [l.tableView setContentOffset:CGPointMake(0, i * 12)];
            dragging = NO;
        }
        if ([Page() isEqual:@"tab3"]) t.selectedIndex = 2;
    });
    // Alive? Only a main thread that isn't stuck can write this.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ NSLog(@"RGALIVE"); });
    return YES;
}
@end
int main(int c, char **v) { @autoreleasepool { return UIApplicationMain(c, v, nil, @"Delegate"); } }
