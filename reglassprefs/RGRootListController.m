#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>
#import <notify.h>

#define kDomain @"com.stefanncm.reglass.prefs"

@interface RGRootListController : PSListController
@end

// A link on the front page carries a "plist" property naming its page; the same controller loads it.
@interface PSListController (RGSpec)
- (PSSpecifier *)specifier;
@end

static UISlider *FindSlider(UIView *v) {
    if ([v isKindOfClass:UISlider.class]) return (UISlider *)v;
    for (UIView *s in v.subviews) { UISlider *f = FindSlider(s); if (f) return f; }
    return nil;
}

@implementation RGRootListController

- (void)viewDidLoad {
    [super viewDidLoad];
    // Match iOS 27: blue sliders, green switches.
    self.view.tintColor = UIColor.systemBlueColor;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([PSListController instancesRespondToSelector:@selector(tableView:willDisplayCell:forRowAtIndexPath:)])
        [super tableView:tableView willDisplayCell:cell forRowAtIndexPath:indexPath];
    // Force green on every switch, overriding whatever the system picked.
    UISwitch *s = [cell.accessoryView isKindOfClass:UISwitch.class] ? (UISwitch *)cell.accessoryView : nil;
    if (s) s.onTintColor = UIColor.systemGreenColor;
}

- (NSArray *)specifiers {
    if (!_specifiers) {
        PSSpecifier *spec = [self respondsToSelector:@selector(specifier)] ? [self specifier] : nil;
        NSString *name = [spec propertyForKey:@"plist"] ?: @"Root";
        _specifiers = [self loadSpecifiersFromPlistName:name target:self];
    }
    return _specifiers;
}

// Apps that crashed or froze twice in a row are paused; a new number here lets them try again.
- (void)retryPaused {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kDomain];
    [d setInteger:([d integerForKey:@"retry"] + 1) & 0xFFFF forKey:@"retry"];
    [d synchronize];
    notify_post("com.stefanncm.reglass.changed");
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Done" message:@"Close and reopen the app to try it again. For the Home Screen, respring." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)resetControls {
    CFPreferencesSetValue(CFSTR("ccPlaces"), NULL, (__bridge CFStringRef)kDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesSetValue(CFSTR("ccSizes"), NULL, (__bridge CFStringRef)kDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesSetValue(CFSTR("ccExtra"), NULL, (__bridge CFStringRef)kDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesSetValue(CFSTR("ccHidden"), NULL, (__bridge CFStringRef)kDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesSynchronize((__bridge CFStringRef)kDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    notify_post("com.stefanncm.reglass.ccreset");
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Done" message:@"All controls are back where iOS puts them." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

// ------------------------------- a live value at the right end of slider titles (from GlassKit 27) ---

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [super tableView:tableView cellForRowAtIndexPath:indexPath];
    UISlider *slider = FindSlider(cell.contentView);
    if (slider) {
        slider.continuous = YES;
        UIControlEvents ev = UIControlEventValueChanged | UIControlEventTouchDragInside | UIControlEventTouchDragOutside | UIControlEventTouchUpInside | UIControlEventTouchUpOutside;
        [slider removeTarget:self action:@selector(sliderMoved:) forControlEvents:ev];
        [slider addTarget:self action:@selector(sliderMoved:) forControlEvents:ev];
    }
    return cell;
}

- (UISlider *)sliderInSection:(NSInteger)section {
    if (section >= [self.table numberOfSections] || [self.table numberOfRowsInSection:section] == 0) return nil;
    UITableViewCell *cell = [self.table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:section]];
    return cell ? FindSlider(cell.contentView) : nil;
}

- (void)updateHeader:(NSInteger)section slider:(UISlider *)slider {
    UITableViewHeaderFooterView *header = [self.table headerViewForSection:section];
    if (![header isKindOfClass:UITableViewHeaderFooterView.class]) return;
    UILabel *label = (UILabel *)[header.contentView viewWithTag:4927], *title = header.textLabel;
    if (!slider) { [label removeFromSuperview]; return; }
    if (!label) {
        label = [UILabel new];
        label.tag = 4927;
        label.textAlignment = NSTextAlignmentRight;
        [header.contentView addSubview:label];
        label.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin;
    }
    float range = slider.maximumValue - slider.minimumValue;
    label.font = title.font ?: [UIFont systemFontOfSize:13];
    label.textColor = title.textColor ?: UIColor.secondaryLabelColor;
    label.text = [NSString stringWithFormat:@"%d%%", range > 0 ? (int)lroundf((slider.value - slider.minimumValue) / range * 100) : 0];
    // Placed by hand, on the line of the title: with constraints in it iOS may measure the title too low, right under the text above.
    CGRect box = header.contentView.bounds, at = title ? [title convertRect:title.bounds toView:header.contentView] : CGRectZero;
    CGFloat w = 70, h = ceil(label.font.lineHeight), end = CGRectGetMaxX(box) - header.contentView.layoutMargins.right;
    label.frame = CGRectMake(end - w, at.size.height > 0 ? CGRectGetMidY(at) - h / 2 : CGRectGetMaxY(box) - h - 6, w, h);
}

- (void)tableView:(UITableView *)tableView willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
    // [super respondsToSelector:] would ask about this class and always say yes.
    if ([PSListController instancesRespondToSelector:@selector(tableView:willDisplayHeaderView:forSection:)])
        [super tableView:tableView willDisplayHeaderView:view forSection:section];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        RGRootListController *me = weakSelf;
        if (me.table && section < [me.table numberOfSections]) [me updateHeader:section slider:[me sliderInSection:section]];
    });
}

- (void)sliderMoved:(UISlider *)slider {
    UIView *v = slider;
    while (v && ![v isKindOfClass:UITableViewCell.class]) v = v.superview;
    NSIndexPath *ip = v ? [self.table indexPathForCell:(UITableViewCell *)v] : nil;
    if (ip) [self updateHeader:ip.section slider:slider];
}

@end
