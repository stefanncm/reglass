// A small app with every kind of bar, to try Reglass in the iPhone simulator.
#import <UIKit/UIKit.h>
static NSString *Page(void) { return NSProcessInfo.processInfo.environment[@"RGPAGE"] ?: @"root"; }

@interface List : UITableViewController @end
@implementation List
- (void)viewDidLoad {
    [super viewDidLoad];
    [self.tableView registerClass:UITableViewCell.class forCellReuseIdentifier:@"c"];
    UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(open)];
    UIBarButtonItem *more = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis"] style:UIBarButtonItemStylePlain target:self action:@selector(open)];
    self.navigationItem.rightBarButtonItems = @[ add, more ];
    if (self.navigationController.viewControllers.firstObject == self) {
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Edit" style:UIBarButtonItemStylePlain target:self action:@selector(open)];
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
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.tintColor = UIColor.systemOrangeColor;
    BOOL bar = [Page() isEqual:@"toolbar"];
    if (bar) { UINavigationController *n = tabs[0]; t.viewControllers = @[]; n.toolbarHidden = NO; self.window.rootViewController = n; } else self.window.rootViewController = t;
    [self.window makeKeyAndVisible];
    UINavigationController *n = tabs[0]; List *l = n.viewControllers[0];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if ([Page() isEqual:@"detail"]) { [l open]; dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [((List *)n.topViewController).tableView setContentOffset:CGPointMake(0, 330) animated:YES]; }); }
        if ([Page() isEqual:@"scroll"]) [l.tableView setContentOffset:CGPointMake(0, 330) animated:YES];
        if ([Page() isEqual:@"tab3"]) t.selectedIndex = 2;
        if ([Page() isEqual:@"shrink"]) { Class c = NSClassFromString(@"RGScrollWatcher"); if (c) { extern void RGTestMini(id) __attribute__((weak_import)); if (RGTestMini) RGTestMini(t.tabBar); } }
    });
    // Alive? Only a main thread that isn't stuck can write this.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ NSLog(@"RGALIVE"); });
    return YES;
}
@end
int main(int c, char **v) { @autoreleasepool { return UIApplicationMain(c, v, nil, @"Delegate"); } }
