// RGConnectivityPopup.x: iOS 27-style glass popup with real actions for ConnectivityModule.
#import "RGShared.h"
#import <objc/message.h>
#import <objc/runtime.h>

typedef NS_ENUM(NSInteger, RGPopupActionKind) {
    RGPopupActionOpenPrefs,
    RGPopupActionToggleOrAction,
    RGPopupActionDismiss
};

@interface RGPopupActionItem : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic) RGPopupActionKind kind;
@property (nonatomic, copy) NSString *prefsURL;
@end

@implementation RGPopupActionItem
@end

@interface RGConnectivityPopupViewController : UIViewController
@property (nonatomic, copy) NSString *moduleTitle;
@property (nonatomic, copy) NSArray<RGPopupActionItem *> *actions;
@property (nonatomic, weak) id moduleController;
@property (nonatomic, strong) RGGlassView *glassView;
@end

@implementation RGConnectivityPopupViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.18];

    BOOL dark = RGSystemDark();

    RGGlassView *glass = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
    glass.translatesAutoresizingMaskIntoConstraints = NO;
    glass.corner = 28.0;
    glass.solid = YES;
    glass.strength = 1.0;
    glass.keepsEdge = YES;
    if (RG.borderTheme) {
        glass.layer.borderWidth = RGBorderWidth();
        glass.layer.borderColor = RGBorderColor(dark).CGColor;
        glass.layer.cornerRadius = 28.0;
        glass.layer.cornerCurve = kCACornerCurveContinuous;
    }
    [self.view addSubview:glass];
    self.glassView = glass;

    UIView *content = [UIView new];
    content.translatesAutoresizingMaskIntoConstraints = NO;
    content.backgroundColor = [UIColor clearColor];
    [self.view addSubview:content];

    UILabel *titleLabel = [UILabel new];
    titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    titleLabel.text = self.moduleTitle ?: @"Connectivity";
    titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    titleLabel.textColor = dark ? [UIColor whiteColor] : [UIColor labelColor];
    [content addSubview:titleLabel];

    UIStackView *stack = [UIStackView new];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 8.0;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:stack];

    UIColor *fgColor = dark ? [UIColor whiteColor] : [UIColor labelColor];
    UIColor *rowBg = [[UIColor whiteColor] colorWithAlphaComponent:(dark ? 0.10 : 0.35)];

    for (NSInteger i = 0; i < (NSInteger)self.actions.count; i++) {
        RGPopupActionItem *item = self.actions[i];
        UIButtonConfiguration *cfg = [UIButtonConfiguration plainButtonConfiguration];
        cfg.title = item.title;
        cfg.baseForegroundColor = fgColor;
        cfg.background.backgroundColor = rowBg;
        cfg.background.cornerRadius = 14.0;
        cfg.contentInsets = NSDirectionalEdgeInsetsMake(12, 14, 12, 14);
        cfg.titleLineBreakMode = NSLineBreakByTruncatingTail;

        UIButton *btn = [UIButton buttonWithConfiguration:cfg primaryAction:nil];
        btn.tag = i;
        btn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
        [btn addTarget:self action:@selector(rg_actionTapped:) forControlEvents:UIControlEventTouchUpInside];
        [stack addArrangedSubview:btn];
    }

    [NSLayoutConstraint activateConstraints:@[
        [content.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:24],
        [content.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-24],
        [content.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],

        [glass.topAnchor constraintEqualToAnchor:content.topAnchor],
        [glass.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
        [glass.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [glass.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],

        [titleLabel.topAnchor constraintEqualToAnchor:content.topAnchor constant:18],
        [titleLabel.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:18],
        [titleLabel.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-18],

        [stack.topAnchor constraintEqualToAnchor:titleLabel.bottomAnchor constant:14],
        [stack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-16],
        [stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-18],
    ]];

    UITapGestureRecognizer *dismissTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(rg_bgTapped:)];
    dismissTap.cancelsTouchesInView = NO;
    [self.view addGestureRecognizer:dismissTap];
}

- (void)rg_bgTapped:(UITapGestureRecognizer *)gr {
    CGPoint pt = [gr locationInView:self.view];
    if (!CGRectContainsPoint(self.glassView.frame, pt)) {
        [self dismissViewControllerAnimated:YES completion:nil];
    }
}

- (void)rg_openURLString:(NSString *)urlStr {
    NSURL *url = [NSURL URLWithString:urlStr];
    if (!url) return;
    id app = [UIApplication sharedApplication];
    SEL openSel = NSSelectorFromString(@"openSensitiveURL:withCompletionHandler:");
    if ([app respondsToSelector:openSel]) {
        void (*fn)(id, SEL, NSURL *, id) = (void (*)(id, SEL, NSURL *, id))objc_msgSend;
        fn(app, openSel, url, nil);
        return;
    }
    if ([app canOpenURL:url]) {
        [app openURL:url options:@{} completionHandler:nil];
    }
}

- (void)rg_triggerModuleAction:(id)target {
    if (!target) return;
    @try {
        for (NSString *name in @[ @"buttonTapped:", @"_buttonTapped:", @"toggleState", @"_toggleState" ]) {
            SEL sel = NSSelectorFromString(name);
            if ([target respondsToSelector:sel]) {
                NSMethodSignature *sig = [target methodSignatureForSelector:sel];
                if (sig.numberOfArguments == 2) {
                    ((void (*)(id, SEL))objc_msgSend)(target, sel);
                } else if (sig.numberOfArguments == 3) {
                    ((void (*)(id, SEL, id))objc_msgSend)(target, sel, nil);
                }
                return;
            }
        }
    } @catch (NSException *e) {}
}

- (void)rg_actionTapped:(UIButton *)sender {
    if (sender.tag < 0 || sender.tag >= (NSInteger)self.actions.count) return;
    RGPopupActionItem *item = self.actions[sender.tag];
    id target = self.moduleController;

    [self dismissViewControllerAnimated:YES completion:^{
        if (item.kind == RGPopupActionOpenPrefs && item.prefsURL.length > 0) {
            [self rg_openURLString:item.prefsURL];
        } else if (item.kind == RGPopupActionToggleOrAction) {
            [self rg_triggerModuleAction:target];
        }
    }];
}

@end

static RGPopupActionItem *rg_item(NSString *title, RGPopupActionKind kind, NSString *prefsURL) {
    RGPopupActionItem *item = [RGPopupActionItem new];
    item.title = title;
    item.kind = kind;
    item.prefsURL = prefsURL;
    return item;
}

static NSArray<RGPopupActionItem *> *rg_actionsForClass(NSString *clsName) {
    if ([clsName containsString:@"Wifi"] || [clsName containsString:@"WiFi"]) {
        return @[
            rg_item(@"Toggle / Disconnect Wi-Fi", RGPopupActionToggleOrAction, nil),
            rg_item(@"Open Wi-Fi Settings", RGPopupActionOpenPrefs, @"App-Prefs:root=WIFI"),
            rg_item(@"Close", RGPopupActionDismiss, nil)
        ];
    }
    if ([clsName containsString:@"Bluetooth"]) {
        return @[
            rg_item(@"Toggle / Disconnect Bluetooth", RGPopupActionToggleOrAction, nil),
            rg_item(@"Open Bluetooth Settings", RGPopupActionOpenPrefs, @"App-Prefs:root=Bluetooth"),
            rg_item(@"Close", RGPopupActionDismiss, nil)
        ];
    }
    if ([clsName containsString:@"AirDrop"]) {
        return @[
            rg_item(@"Cycle AirDrop Mode", RGPopupActionToggleOrAction, nil),
            rg_item(@"Open General / AirDrop", RGPopupActionOpenPrefs, @"App-Prefs:root=General"),
            rg_item(@"Close", RGPopupActionDismiss, nil)
        ];
    }
    if ([clsName containsString:@"Hotspot"]) {
        return @[
            rg_item(@"Toggle Personal Hotspot", RGPopupActionToggleOrAction, nil),
            rg_item(@"Open Personal Hotspot Settings", RGPopupActionOpenPrefs, @"App-Prefs:root=INTERNET_TETHERING"),
            rg_item(@"Close", RGPopupActionDismiss, nil)
        ];
    }
    return @[
        rg_item(@"Toggle Module", RGPopupActionToggleOrAction, nil),
        rg_item(@"Close", RGPopupActionDismiss, nil)
    ];
}

static NSString *rg_titleForClass(NSString *clsName) {
    if ([clsName containsString:@"Wifi"] || [clsName containsString:@"WiFi"]) return @"Wi-Fi";
    if ([clsName containsString:@"Bluetooth"]) return @"Bluetooth";
    if ([clsName containsString:@"AirDrop"])   return @"AirDrop";
    if ([clsName containsString:@"Hotspot"])   return @"Personal Hotspot";
    return @"Connectivity";
}

static UIViewController *rg_topPresenter(UIViewController *fallback) {
    UIViewController *root = fallback;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        for (UIWindow *w in ws.windows) {
            if (w.isKeyWindow && w.rootViewController) {
                root = w.rootViewController;
                break;
            }
        }
    }
    while (root.presentedViewController) {
        root = root.presentedViewController;
    }
    return root;
}

static void rg_attachPopupTapToView(UIView *rootView, id target, NSInteger depth) {
    if (!rootView || depth > 5) return;

    BOOL alreadyHas = NO;
    for (UIGestureRecognizer *gr in rootView.gestureRecognizers) {
        if ([gr.name isEqualToString:@"rg.cc.popup.tap"]) {
            alreadyHas = YES;
            break;
        }
    }

    if (!alreadyHas) {
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:target action:@selector(rg_handlePopupTap:)];
        tap.name = @"rg.cc.popup.tap";
        tap.cancelsTouchesInView = YES;
        tap.delaysTouchesBegan = YES;
        tap.delegate = (id<UIGestureRecognizerDelegate>)target;
        [rootView addGestureRecognizer:tap];
    }

    for (UIView *sub in rootView.subviews) {
        rg_attachPopupTapToView(sub, target, depth + 1);
    }
}

static void rg_installTapForController(id vc) {
    if (!RGInHome || !RG.enabled || !RG.controlCenter || !vc) return;
    UIView *targetView = [vc respondsToSelector:@selector(view)] ? [vc view] : nil;
    if (!targetView) return;
    rg_attachPopupTapToView(targetView, vc, 0);
}

static BOOL rg_shouldReceiveLowerHalfTouch(id vc, UIGestureRecognizer *gestureRecognizer, UITouch *touch) {
    if (![gestureRecognizer.name isEqualToString:@"rg.cc.popup.tap"]) return YES;
    if (!RGInHome || !RG.enabled || !RG.controlCenter) return NO;

    UIView *rootView = [vc respondsToSelector:@selector(view)] ? [vc view] : gestureRecognizer.view;
    if (!rootView) return NO;

    CGPoint loc = [touch locationInView:rootView];
    CGFloat h = CGRectGetHeight(rootView.bounds);
    CGFloat w = CGRectGetWidth(rootView.bounds);
    if (h < 44.0 || w < 44.0) return NO;

    return loc.y >= h * 0.50;
}

static void rg_presentPopupForController(id vc, UIGestureRecognizer *sender) {
    if (sender.state != UIGestureRecognizerStateEnded) return;
    if (!RG.enabled || !RG.controlCenter || !vc) return;

    UIView *rootView = [vc respondsToSelector:@selector(view)] ? [vc view] : sender.view;
    if (!rootView) return;

    CGPoint loc = [sender locationInView:rootView];
    if (loc.y < CGRectGetHeight(rootView.bounds) * 0.50) return;

    RGGuardWorking();

    NSString *clsName = NSStringFromClass([vc class]);
    RGConnectivityPopupViewController *popup = [RGConnectivityPopupViewController new];
    popup.moduleTitle = rg_titleForClass(clsName);
    popup.actions = rg_actionsForClass(clsName);
    popup.moduleController = vc;
    popup.modalPresentationStyle = UIModalPresentationOverFullScreen;
    popup.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;

    UIViewController *presenter = rg_topPresenter((UIViewController *)vc);
    [presenter presentViewController:popup animated:YES completion:nil];
}

%group RGConnectivityPopup

%hook CCUIConnectivityButtonViewController

- (void)viewDidLoad {
    %orig;
    rg_installTapForController((id)self);
}

- (void)viewDidLayoutSubviews {
    %orig;
    rg_installTapForController((id)self);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    rg_installTapForController((id)self);
}

%new
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    return rg_shouldReceiveLowerHalfTouch((id)self, gestureRecognizer, touch);
}

%new
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return NO;
}

%new
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRequireFailureOfGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return NO;
}

%new
- (void)rg_handlePopupTap:(UITapGestureRecognizer *)sender {
    rg_presentPopupForController((id)self, sender);
}

%end

%end

%group RGConnectivitySubcontrollers

%hook CCUIConnectivityWiFiViewController

- (void)viewDidLoad { %orig; rg_installTapForController((id)self); }
- (void)viewDidLayoutSubviews { %orig; rg_installTapForController((id)self); }
- (void)viewDidAppear:(BOOL)animated { %orig; rg_installTapForController((id)self); }

%new
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    return rg_shouldReceiveLowerHalfTouch((id)self, gestureRecognizer, touch);
}

%new
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return NO;
}

%new
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRequireFailureOfGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return NO;
}

%new
- (void)rg_handlePopupTap:(UITapGestureRecognizer *)sender {
    rg_presentPopupForController((id)self, sender);
}

%end

%hook CCUIConnectivityBluetoothViewController

- (void)viewDidLoad { %orig; rg_installTapForController((id)self); }
- (void)viewDidLayoutSubviews { %orig; rg_installTapForController((id)self); }
- (void)viewDidAppear:(BOOL)animated { %orig; rg_installTapForController((id)self); }

%new
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    return rg_shouldReceiveLowerHalfTouch((id)self, gestureRecognizer, touch);
}

%new
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return NO;
}

%new
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRequireFailureOfGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return NO;
}

%new
- (void)rg_handlePopupTap:(UITapGestureRecognizer *)sender {
    rg_presentPopupForController((id)self, sender);
}

%end

%end

// AirDrop uses CCUIMenuModuleViewController rather than the Wi-Fi/Bluetooth
// connectivity subcontrollers. Keep the native menu items and actions intact,
// but put the same RegGlass material behind the menu so it visually belongs to
// the Control Center design.
static char kRGAirDropMenuGlass;

static void rg_styleAirDropMenu(UIViewController *controller) {
    if (!controller || !controller.isViewLoaded || !RGInHome || !RG.enabled || !RG.controlCenter) return;

    UIView *view = controller.view;
    RGGlassView *glass = objc_getAssociatedObject(controller, &kRGAirDropMenuGlass);
    if (!glass) {
        glass = [[RGGlassView alloc] initWithStyle:RGStyleGlass];
        glass.translatesAutoresizingMaskIntoConstraints = YES;
        glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        glass.corner = 26.0;
        glass.solid = YES;
        glass.strength = 1.0;
        glass.keepsEdge = YES;
        if (RG.borderTheme) {
            BOOL dark = RGSystemDark();
            glass.layer.borderWidth = RGBorderWidth();
            glass.layer.borderColor = RGBorderColor(dark).CGColor;
            glass.layer.cornerRadius = 26.0;
            glass.layer.cornerCurve = kCACornerCurveContinuous;
        }
        objc_setAssociatedObject(controller, &kRGAirDropMenuGlass, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if (glass.superview != view) {
        [glass removeFromSuperview];
        [view insertSubview:glass atIndex:0];
    }
    glass.frame = view.bounds;
    view.backgroundColor = UIColor.clearColor;
    view.layer.cornerRadius = 26.0;
    view.layer.cornerCurve = kCACornerCurveContinuous;
    view.clipsToBounds = YES;
}

%group RGAirDropMenuGlass
%hook CCUIMenuModuleViewController
- (void)viewDidLoad {
    %orig;
    rg_styleAirDropMenu((UIViewController *)self);
}
- (void)viewDidLayoutSubviews {
    %orig;
    rg_styleAirDropMenu((UIViewController *)self);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    rg_styleAirDropMenu((UIViewController *)self);
}
%end
%end

void RGStartConnectivityPopup(void) {
    if (!RGInHome || !RG.controlCenter) return;
    RGGuardHomePart();

    NSString *bundlePath = @"/System/Library/ControlCenter/Bundles/ConnectivityModule.bundle";
    NSBundle *ccBundle = [NSBundle bundleWithPath:bundlePath];
    if (ccBundle && ![ccBundle isLoaded]) {
        [ccBundle load];
    }
    if (objc_getClass("CCUIConnectivityButtonViewController") != Nil) {
        %init(RGConnectivityPopup);
    }
    if (objc_getClass("CCUIConnectivityWiFiViewController") != Nil &&
        objc_getClass("CCUIConnectivityBluetoothViewController") != Nil) {
        %init(RGConnectivitySubcontrollers);
    }
    if (objc_getClass("CCUIMenuModuleViewController") != Nil) {
        %init(RGAirDropMenuGlass);
    }
}
#if defined(__cplusplus)
extern "C" {
#endif

void RGPresentConnectivityPopupForIndex(int linkIndex, id moduleController, UIViewController *presenter) {
    // Present your custom popup for RGWifi (1), RGDrop (2), RGBlue (4), RGSpot (5)
}

#if defined(__cplusplus)
}
#endif
