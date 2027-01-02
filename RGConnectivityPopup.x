// RGConnectivityPopup.x
// Apply ReGlass to Apple's native expanded Wi-Fi,
// Bluetooth and AirDrop popups while preserving native actions.

#import "RGShared.h"
#import <objc/runtime.h>

static char kRGNativePopupGlass;

// MARK: - AirDrop detection

static BOOL rg_isAirDropMenu(UIViewController *controller) {
    if (!controller) return NO;

    NSString *name = NSStringFromClass(controller.class);
    NSMutableArray<NSString *> *labels = [NSMutableArray new];

    if (controller.title.length)
        [labels addObject:controller.title];

    if (controller.navigationItem.title.length)
        [labels addObject:controller.navigationItem.title];

    if (controller.viewIfLoaded.accessibilityLabel.length)
        [labels addObject:controller.viewIfLoaded.accessibilityLabel];

    if (controller.parentViewController.title.length)
        [labels addObject:controller.parentViewController.title];

    for (NSString *label in labels) {
        if ([label localizedCaseInsensitiveContainsString:@"AirDrop"])
            return YES;
    }

    return [name localizedCaseInsensitiveContainsString:@"AirDrop"];
}

// MARK: - Popup card detection

static BOOL rg_isPopupCard(UIView *view) {
    if (!view || view.hidden || view.alpha < .01 || !view.window)
        return NO;

    CGRect f = [view convertRect:view.bounds toView:view.window];

    CGSize screen = UIScreen.mainScreen.bounds.size;
    CGFloat width = MIN(screen.width, screen.height);
    CGFloat height = MAX(screen.width, screen.height);

    CGFloat radius = view.layer.cornerRadius;

    return radius >= 10.0 &&
        f.size.width >= width * .55 &&
        f.size.width <= width * .98 &&
        f.size.height >= 130.0 &&
        f.size.height <= height * .78;
}

static UIView *rg_findPopupCard(UIView *root, NSInteger depth) {
    if (!root || depth > 8)
        return nil;

    UIView *best = rg_isPopupCard(root) ? root : nil;

    CGFloat bestArea = best
        ? best.bounds.size.width * best.bounds.size.height
        : 0;

    for (UIView *child in root.subviews) {
        if (rg_isPopupCard(child)) {
            CGFloat area = child.bounds.size.width * child.bounds.size.height;

            if (area > bestArea) {
                best = child;
                bestArea = area;
            }
        }

        UIView *nested = rg_findPopupCard(child, depth + 1);

        if (nested) {
            CGFloat area = nested.bounds.size.width * nested.bounds.size.height;

            if (area > bestArea) {
                best = nested;
                bestArea = area;
            }
        }
    }

    return best;
}

// MARK: - Runtime controller diagnostics

static void RGLogControllerChain(UIViewController *vc) {
    if (!vc)
        return;

    Class cls = object_getClass(vc);

    NSMutableString *chain = [NSMutableString stringWithFormat:
        @"[ReGlass] Controller: %@", NSStringFromClass(cls)];

    for (Class parent = class_getSuperclass(cls);
         parent;
         parent = class_getSuperclass(parent)) {

        [chain appendFormat:@" -> %@", NSStringFromClass(parent)];
    }

    NSLog(@"%@", chain);
}

// MARK: - Native popup glass styling

static void rg_styleNativePopup(UIViewController *controller) {
    if (!RGInHome ||
        !RG.enabled ||
        !RG.controlCenter ||
        !controller.isViewLoaded)
        return;

    UIView *card = rg_findPopupCard(controller.view, 0);

    if (!card)
        return;

    RGGlassView *glass =
        objc_getAssociatedObject(card, &kRGNativePopupGlass);

    if (!glass) {
        glass = [[RGGlassView alloc] initWithStyle:RGStyleGlass];

        glass.userInteractionEnabled = NO;
        glass.translatesAutoresizingMaskIntoConstraints = NO;
        glass.corner = card.layer.cornerRadius > 0
            ? card.layer.cornerRadius
            : 28.0;

        glass.keepsEdge = YES;
        glass.strength = 1.0;
        glass.solid = NO;
        glass.preservesGlassWithBorder = YES;

        [card insertSubview:glass atIndex:0];

        [NSLayoutConstraint activateConstraints:@[
            [glass.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
            [glass.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
            [glass.topAnchor constraintEqualToAnchor:card.topAnchor],
            [glass.bottomAnchor constraintEqualToAnchor:card.bottomAnchor]
        ]];

        objc_setAssociatedObject(
            card,
            &kRGNativePopupGlass,
            glass,
            OBJC_ASSOCIATION_RETAIN_NONATOMIC
        );
    }

    // Preserve native card geometry and native controls.

    card.backgroundColor = UIColor.clearColor;
    card.layer.borderWidth = 0;
    card.layer.borderColor = UIColor.clearColor.CGColor;
    card.clipsToBounds = YES;
    card.layer.masksToBounds = YES;

    glass.corner = card.layer.cornerRadius > 0
        ? card.layer.cornerRadius
        : 28.0;

    [glass refresh];

    if ([card isKindOfClass:UIVisualEffectView.class]) {
        ((UIVisualEffectView *)card).effect = nil;
        card.backgroundColor = UIColor.clearColor;
    }
}

// MARK: - Deferred styling

static void rg_scheduleNativePopupStyle(UIViewController *controller) {
    __weak UIViewController *weakController = controller;

    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *strongController = weakController;

        if (strongController)
            rg_styleNativePopup(strongController);
    });
}

// MARK: - Native connectivity popup hooks

%group RGNativeConnectivityPopup

%hook CCUIConnectivityWiFiViewController

- (void)viewDidLayoutSubviews {
    %orig;

    RGLogControllerChain((UIViewController *)self);
    rg_scheduleNativePopupStyle((UIViewController *)self);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;

    RGLogControllerChain((UIViewController *)self);
    rg_scheduleNativePopupStyle((UIViewController *)self);
}

%end


%hook CCUIConnectivityBluetoothViewController

- (void)viewDidLayoutSubviews {
    %orig;

    RGLogControllerChain((UIViewController *)self);
    rg_scheduleNativePopupStyle((UIViewController *)self);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;

    RGLogControllerChain((UIViewController *)self);
    rg_scheduleNativePopupStyle((UIViewController *)self);
}

%end


%hook CCUIMenuModuleViewController

- (void)viewDidLayoutSubviews {
    %orig;

    RGLogControllerChain((UIViewController *)self);

    if (rg_isAirDropMenu((UIViewController *)self)) {
        rg_scheduleNativePopupStyle((UIViewController *)self);
    }
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;

    RGLogControllerChain((UIViewController *)self);

    if (rg_isAirDropMenu((UIViewController *)self)) {
        rg_scheduleNativePopupStyle((UIViewController *)self);
    }
}

%end

%end

// MARK: - Startup

void RGStartConnectivityPopup(void) {
    if (!RGInHome || !RG.enabled || !RG.controlCenter)
        return;

    RGGuardHomePart();

    NSString *path =
        @"/System/Library/ControlCenter/Bundles/ConnectivityModule.bundle";

    NSBundle *bundle = [NSBundle bundleWithPath:path];

    if (bundle && !bundle.isLoaded)
        [bundle load];

    BOOL wifi =
        objc_getClass("CCUIConnectivityWiFiViewController") != Nil;

    BOOL bluetooth =
        objc_getClass("CCUIConnectivityBluetoothViewController") != Nil;

    BOOL menu =
        objc_getClass("CCUIMenuModuleViewController") != Nil;

    if (wifi || bluetooth || menu) {
        %init(RGNativeConnectivityPopup);
    }
}