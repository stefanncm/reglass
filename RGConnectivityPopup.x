// RGConnectivityPopup.x
// Apply Reglass' existing glass material to the native expanded connectivity
// panels. Do not replace Apple's controllers, menu items, or actions.
#import "RGShared.h"
#import <objc/runtime.h>

static const void *kRGConnectivityGlass = &kRGConnectivityGlass;

static id RGPopupGet(id object, NSString *key) {
    @try { return [object valueForKey:key]; }
    @catch (__unused NSException *exception) { return nil; }
}

// Use the exact Control Center module material used by RGBlocks for its
// expanded connectivity tiles. This keeps the popup and expanded module in
// the same visual family instead of forcing an opaque black "solid" panel.
static UIView *RGPopupMaterial(void) {
    Class controlMaterial = NSClassFromString(@"CCUIControlCenterMaterialView");
    Class material = NSClassFromString(@"MTMaterialView");
    UIView *view = nil;
    for (Class cls in @[ material ?: UIView.class, controlMaterial ?: UIView.class ]) {
        if (!view) {
            id candidate = RGPopupGet(cls, @"controlCenterModuleBackgroundMaterial");
            if ([candidate isKindOfClass:UIView.class]) view = candidate;
        }
    }
    if (!view && controlMaterial) {
        id candidate = RGPopupGet(controlMaterial, @"_moduleBackgroundMaterialView");
        if ([candidate isKindOfClass:UIView.class]) view = candidate;
    }
    if (![view isKindOfClass:UIView.class]) {
        view = [UIView new];
        view.backgroundColor = [UIColor colorWithWhite:.5 alpha:.3];
    }
    view.userInteractionEnabled = NO;
    view.clipsToBounds = YES;
    return view;
}

static void RGStyleNativeConnectivityPanel(UIViewController *controller) {
    if (!controller || !controller.isViewLoaded || !RGInHome ||
        !RG.enabled || !RG.controlCenter) return;

    UIView *root = controller.view;
    if (!root || CGRectIsEmpty(root.bounds)) return;

    UIView *material = objc_getAssociatedObject(controller, kRGConnectivityGlass);
    if (!material) {
        material = RGPopupMaterial();
        material.translatesAutoresizingMaskIntoConstraints = YES;
        material.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        objc_setAssociatedObject(controller, kRGConnectivityGlass, material,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    root.backgroundColor = UIColor.clearColor;
    root.layer.backgroundColor = UIColor.clearColor.CGColor;
    if (material.superview != root) {
        [material removeFromSuperview];
        [root insertSubview:material atIndex:0];
    }
    material.frame = root.bounds;
    [root sendSubviewToBack:material];

    // Match the continuous corner and border treatment of the expanded
    // connectivity block. Leave every native row, label, checkmark and action
    // in place; only neutral opaque container fills are made transparent.
    root.clipsToBounds = YES;
    root.layer.cornerRadius = 26.0;
    root.layer.cornerCurve = kCACornerCurveContinuous;
    if (RG.borderTheme) {
        root.layer.borderWidth = RGBorderWidth();
        root.layer.borderColor = RGBorderColor(RGSystemDark()).CGColor;
    } else {
        root.layer.borderWidth = 0;
    }

    NSMutableArray<UIView *> *todo = [NSMutableArray arrayWithArray:root.subviews];
    while (todo.count) {
        UIView *view = todo.lastObject;
        [todo removeLastObject];
        if (view == material) continue;
        UIColor *colour = view.backgroundColor;
        if (colour && colour != UIColor.clearColor) {
            CGFloat r = 0, g = 0, b = 0, alpha = 0;
            UIColor *resolved = [colour resolvedColorWithTraitCollection:view.traitCollection];
            if ([resolved getRed:&r green:&g blue:&b alpha:&alpha] && alpha > .85) {
                CGFloat hi = MAX(r, MAX(g, b)), lo = MIN(r, MIN(g, b));
                if (hi - lo < .10) view.backgroundColor = UIColor.clearColor;
            }
        }
        [todo addObjectsFromArray:view.subviews];
    }
}

%group RGNativeConnectivityPanels

%hook CCUIConnectivityWiFiViewController
- (void)viewDidLoad { %orig; RGStyleNativeConnectivityPanel((UIViewController *)self); }
- (void)viewDidLayoutSubviews { %orig; RGStyleNativeConnectivityPanel((UIViewController *)self); }
- (void)viewDidAppear:(BOOL)animated { %orig; RGStyleNativeConnectivityPanel((UIViewController *)self); }
%end

%hook CCUIConnectivityBluetoothViewController
- (void)viewDidLoad { %orig; RGStyleNativeConnectivityPanel((UIViewController *)self); }
- (void)viewDidLayoutSubviews { %orig; RGStyleNativeConnectivityPanel((UIViewController *)self); }
- (void)viewDidAppear:(BOOL)animated { %orig; RGStyleNativeConnectivityPanel((UIViewController *)self); }
%end

%hook CCUIMenuModuleViewController
- (void)viewDidLoad { %orig; RGStyleNativeConnectivityPanel((UIViewController *)self); }
- (void)viewDidLayoutSubviews { %orig; RGStyleNativeConnectivityPanel((UIViewController *)self); }
- (void)viewDidAppear:(BOOL)animated { %orig; RGStyleNativeConnectivityPanel((UIViewController *)self); }
%end

%end

void RGStartConnectivityPopup(void) {
    if (!RGInHome || !RG.enabled || !RG.controlCenter) return;
    RGGuardHomePart();

    NSString *bundlePath = @"/System/Library/ControlCenter/Bundles/ConnectivityModule.bundle";
    NSBundle *bundle = [NSBundle bundleWithPath:bundlePath];
    if (bundle && !bundle.isLoaded) [bundle load];

    if (objc_getClass("CCUIConnectivityWiFiViewController") ||
        objc_getClass("CCUIConnectivityBluetoothViewController") ||
        objc_getClass("CCUIMenuModuleViewController")) {
        %init(RGNativeConnectivityPanels);
    }
}
