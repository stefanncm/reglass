// Safari's page-settings popover (the aA menu): flip each row to iOS 27 layout (icon left, text right),
// thin the section separators, and add a glass border to the popover when Solid Borders is on.
// The classes (_SFSettingsAlertButton etc.) exist only in Safari, so the group is init'd conditionally.
#import "RGShared.h"
#import <objc/runtime.h>

@interface _SFSettingsAlertButton : UIView
@end

@interface _SFSettingsAlertContentController : UIViewController
@end

@interface _SFSettingsAlertController : UIViewController
@end

// Measured on iOS 27 — same placement as context menus (RGMenus.x).
static const CGFloat kIconCX = 39;   // icon centre X
static const CGFloat kTextX  = 64;   // text left edge

static char kBorderKey, kRoundedKey;

static BOOL On(void) { return RG.enabled && RG.appOn && RG.menus; }

// Recursively find separator-like views (thin, wide, with background) and make them hairlines.
// The popover's internal hierarchy varies across iOS 17 versions; this catches separators
// wherever they are instead of depending on UIStackView.
static void ThinSeps(UIView *v, CGFloat minW, CGFloat hair, int depth) {
    static Class btnCls, stepCls;
    if (!btnCls) { btnCls = NSClassFromString(@"_SFSettingsAlertButton"); stepCls = NSClassFromString(@"_SFSettingsAlertStepper"); }
    for (UIView *sub in v.subviews) {
        if (btnCls && [sub isKindOfClass:btnCls]) continue;
        if (stepCls && [sub isKindOfClass:stepCls]) continue;
        CGFloat h = sub.bounds.size.height, w = sub.bounds.size.width;
        // Thick separator: height 1.5–16 pt, wide enough, has visible background colour
        if (h > 1.5 && h < 16 && w > minW && sub.backgroundColor &&
            CGColorGetAlpha([sub.backgroundColor resolvedColorWithTraitCollection:sub.traitCollection].CGColor) > 0.01) {
            CGRect f = sub.frame;
            f.size.height = hair;
            sub.frame = f;
            BOOL dark = sub.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
            sub.backgroundColor = [UIColor colorWithWhite:dark ? 1 : 0 alpha:dark ? 0.10 : 0.08];
        }
        if (depth > 0 && ![sub isKindOfClass:[UIScrollView class]]) ThinSeps(sub, minW, hair, depth - 1);
    }
}

// Walk up from a view to find the popover's clipping container (the view that clips with a
// corner radius). Returns nil when it can't be found.
static UIView *PopoverClip(UIView *from) {
    for (UIView *v = from; v; v = v.superview) {
        // _UIPopoverView's clipping child
        if ([NSStringFromClass(v.class) containsString:@"Popover"]) {
            for (UIView *sub in v.subviews)
                if (sub.clipsToBounds && sub.layer.cornerRadius > 0) return sub;
            return v;   // the popover itself
        }
        // Any clipping container above our content that has a corner radius
        if (v != from && v.clipsToBounds && v.layer.cornerRadius > 5 && v.layer.cornerRadius < 30)
            return v;
    }
    return nil;
}

// ------------------------------------------------------------------ rows ---

%group SafariMenu

%hook _SFSettingsAlertButton
- (void)layoutSubviews {
    %orig;
    if (!On()) return;
    @try {
        CGFloat W = self.bounds.size.width;
        UIImageView *icon = nil;
        NSMutableArray<UILabel *> *labels = [NSMutableArray new];
        UIView *badge = nil;

        for (UIView *sub in self.subviews) {
            if ([sub isKindOfClass:[UIImageView class]])
                icon = (UIImageView *)sub;
            else if ([sub isKindOfClass:[UILabel class]])
                [labels addObject:(UILabel *)sub];
            else if ([NSStringFromClass(sub.class) containsString:@"Badge"])
                badge = sub;
        }
        if (!icon || labels.count == 0) return;

        // Icon → left
        CGFloat iw = icon.bounds.size.width, ih = icon.bounds.size.height;
        icon.frame = CGRectMake(kIconCX - iw / 2, icon.frame.origin.y, iw, ih);

        // Labels → right of icon
        CGFloat maxW = W - kTextX - 16;
        for (UILabel *l in labels)
            l.frame = CGRectMake(kTextX, l.frame.origin.y, maxW, l.frame.size.height);

        // Badge (extension count) → after title text
        if (badge && labels.count > 0) {
            UILabel *title = labels[0];
            CGFloat tw = [title sizeThatFits:CGSizeMake(maxW, 999)].width;
            badge.frame = CGRectMake(kTextX + tw + 4, badge.frame.origin.y,
                                     badge.bounds.size.width, badge.bounds.size.height);
        }
    } @catch (NSException *e) {}
}
%end

// ----------------------------------------------------------- separators ---

// Thin the thick section separators and round the popover corners.
%hook _SFSettingsAlertContentController
- (void)viewDidLayoutSubviews {
    %orig;
    if (!On()) return;
    @try {
        CGFloat hair = 1.0 / UIScreen.mainScreen.scale;
        CGFloat minW = self.view.bounds.size.width * 0.4;
        ThinSeps(self.view, minW, hair, 15);
    } @catch (NSException *e) {}
}
%end

// ------------------------------------------------------- popover rounding + border ---

%hook _SFSettingsAlertController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (!On()) return;
    @try {
        // Round the popover's clipping container to iOS 27's radius (16 pt continuous).
        UIView *clip = PopoverClip(self.view);
        if (clip && !objc_getAssociatedObject(clip, &kRoundedKey)) {
            clip.layer.cornerRadius = 16;
            clip.layer.cornerCurve = kCACornerCurveContinuous;
            clip.clipsToBounds = YES;
            objc_setAssociatedObject(clip, &kRoundedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }

        // Solid border when the theme is on.
        if (!RG.borderTheme) return;
        UIView *target = clip ?: self.view;
        CAShapeLayer *border = objc_getAssociatedObject(target, &kBorderKey);
        if (!border) {
            border = [CAShapeLayer layer];
            border.fillColor = nil;
            border.lineWidth = 1.5 / UIScreen.mainScreen.scale;
            [target.layer addSublayer:border];
            objc_setAssociatedObject(target, &kBorderKey, border, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        BOOL dark = RGIsDark(target);
        border.strokeColor = [UIColor colorWithWhite:dark ? 1 : 0 alpha:.25].CGColor;
        // Follow the mask path if there is one, otherwise use a rounded rect.
        CAShapeLayer *mask = [target.layer.mask isKindOfClass:[CAShapeLayer class]] ? (CAShapeLayer *)target.layer.mask : nil;
        if (mask && mask.path) {
            border.path = mask.path;
        } else {
            border.path = [UIBezierPath bezierPathWithRoundedRect:target.bounds cornerRadius:target.layer.cornerRadius].CGPath;
        }
        border.frame = target.bounds;
    } @catch (NSException *e) {}
}
%end

%end // group SafariMenu

void RGStartSafariMenu(void) {
    if (NSClassFromString(@"_SFSettingsAlertButton")) %init(SafariMenu);
}
