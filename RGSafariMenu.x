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

static char kBorderKey;

static BOOL On(void) { return RG.enabled && RG.appOn && RG.menus; }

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

// Also flip the stepper row's inner buttons — the small-A / 100% / large-A strip.
// The stepper contains three _SFSettingsAlertButton children; each has an icon or a label.
// We leave the stepper layout alone since iOS 27 replaced it with a "Page Zoom" row,
// and we can't change the button's action — just its look.

// ----------------------------------------------------------- separators ---

// The thick section separators (8 pt, dark) → hairlines matching the thin row dividers.
// The stack view is inside a scroll view, not a direct child of self.view.
%hook _SFSettingsAlertContentController
- (void)viewDidLayoutSubviews {
    %orig;
    if (!On()) return;
    @try {
        // Find stack: self.view → UIScrollView → UIStackView
        UIStackView *stack = nil;
        for (UIView *sv in self.view.subviews) {
            if ([sv isKindOfClass:[UIStackView class]]) { stack = (UIStackView *)sv; break; }
            for (UIView *inner in sv.subviews)
                if ([inner isKindOfClass:[UIStackView class]]) { stack = (UIStackView *)inner; break; }
            if (stack) break;
        }
        if (!stack) return;

        CGFloat hair = 1.0 / UIScreen.mainScreen.scale;
        Class btnClass = NSClassFromString(@"_SFSettingsAlertButton");
        Class stepClass = NSClassFromString(@"_SFSettingsAlertStepper");
        for (UIView *sub in stack.subviews) {
            // Skip actual buttons and stepper
            if (btnClass && [sub isKindOfClass:btnClass]) continue;
            if (stepClass && [sub isKindOfClass:stepClass]) continue;
            // Thick separator: height between 2–12pt
            if (sub.bounds.size.height > 2 && sub.bounds.size.height < 16) {
                CGRect f = sub.frame;
                f.size.height = hair;
                sub.frame = f;
                sub.backgroundColor = [UIColor colorWithWhite:1 alpha:0.10];
            }
        }
        // Also remove extra spacing from the stack
        if (stack.spacing > 1) stack.spacing = 0;
    } @catch (NSException *e) {}
}
%end

// ------------------------------------------------------- popover border ---

// When Solid Borders is on, draw a thin border around the popover's clipping view.
%hook _SFSettingsAlertController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (!On() || !RG.borderTheme) return;
    @try {
        // Walk up to _UIPopoverView → its first UIView child (the clipping mask view).
        UIView *v = self.view;
        for (int i = 0; v && i < 10; i++, v = v.superview) {
            if ([NSStringFromClass(v.class) isEqualToString:@"_UIPopoverView"]) break;
        }
        if (!v || ![NSStringFromClass(v.class) isEqualToString:@"_UIPopoverView"]) return;

        // The clipping child: UIView with a CAShapeLayer mask at index 0 or 1
        UIView *clip = nil;
        for (UIView *sub in v.subviews) {
            if ([sub isKindOfClass:[UIView class]] && sub.clipsToBounds && sub.layer.mask) {
                clip = sub; break;
            }
        }
        if (!clip) return;

        // Add or update a border layer following the mask shape.
        CAShapeLayer *border = objc_getAssociatedObject(clip, &kBorderKey);
        if (!border) {
            border = [CAShapeLayer layer];
            border.fillColor = nil;
            border.lineWidth = 1.5 / UIScreen.mainScreen.scale;
            [clip.layer addSublayer:border];
            objc_setAssociatedObject(clip, &kBorderKey, border, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        BOOL dark = RGIsDark(clip);
        border.strokeColor = [UIColor colorWithWhite:dark ? 1 : 0 alpha:.25].CGColor;
        // Copy the mask path
        CAShapeLayer *mask = (CAShapeLayer *)clip.layer.mask;
        if ([mask isKindOfClass:[CAShapeLayer class]] && mask.path)
            border.path = mask.path;
        border.frame = clip.bounds;
    } @catch (NSException *e) {}
}
%end

%end // group SafariMenu

void RGStartSafariMenu(void) {
    if (NSClassFromString(@"_SFSettingsAlertButton")) %init(SafariMenu);
}
