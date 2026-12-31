// A row with a colour at its end; tapped, it opens iOS's own colour picker. The colour is kept as one number, 0xRRGGBB.
#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <Preferences/PSTableCell.h>
#import <UIKit/UIKit.h>

@interface RGColourCell : PSTableCell <UIColorPickerViewControllerDelegate>
@end
@implementation RGColourCell { UIColorWell *_well; UIButton *_whole; BOOL _picked; }

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)name specifier:(PSSpecifier *)s {
    if ((self = [super initWithStyle:style reuseIdentifier:name specifier:s])) {
        _well = [[UIColorWell alloc] initWithFrame:CGRectMake(0, 0, 30, 30)];
        _well.supportsAlpha = NO; _well.userInteractionEnabled = NO;
        self.accessoryView = _well;
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        _whole = [UIButton buttonWithType:UIButtonTypeCustom];   // the whole row opens it
        _whole.accessibilityLabel = s.name;
        [_whole addTarget:self action:@selector(open) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_whole];
        [self show];
    }
    return self;
}
- (PSListController *)list { id t = self.specifier.target; return [t isKindOfClass:PSListController.class] ? t : nil; }
- (void)show {
    id v = [[self list] readPreferenceValue:self.specifier];
    int c = [v respondsToSelector:@selector(intValue)] ? [v intValue] : 0xFFFFFF;
    _well.selectedColor = [UIColor colorWithRed:(c >> 16 & 255) / 255. green:(c >> 8 & 255) / 255. blue:(c & 255) / 255. alpha:1];
}
- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)s { [super refreshCellContentsWithSpecifier:s]; [self show]; self.detailTextLabel.text = nil; }   // iOS would write the number there
- (void)layoutSubviews {
    [super layoutSubviews];
    self.detailTextLabel.hidden = YES;
    _whole.frame = self.bounds; [self bringSubviewToFront:_whole];
}

- (void)open {
    _picked = NO;
    UIColorPickerViewController *p = [UIColorPickerViewController new];
    p.title = self.specifier.name ?: @"Colour"; p.supportsAlpha = NO; p.selectedColor = _well.selectedColor ?: UIColor.whiteColor; p.delegate = self;
    [[self list] presentViewController:p animated:YES completion:nil];
}
- (void)take:(UIColor *)colour {
    CGFloat r = 1, g = 1, b = 1, a = 1;
    if (![colour getRed:&r green:&g blue:&b alpha:&a]) return;
    int (^part)(CGFloat) = ^(CGFloat v) { return (int)lround(MIN(MAX(v, 0), 1) * 255); };   // colours of the wide kind go beyond
    PSListController *l = [self list];
    [l setPreferenceValue:@(part(r) << 16 | part(g) << 8 | part(b)) specifier:self.specifier];
    [self show];
    PSSpecifier *own = [l specifierForID:@"aodOwn"];   // who picks a colour wants to see it
    if (own && ![[l readPreferenceValue:own] boolValue]) { [l setPreferenceValue:@YES specifier:own]; [l reloadSpecifier:own]; }
}
- (void)colorPickerViewController:(UIColorPickerViewController *)p didSelectColor:(UIColor *)c continuously:(BOOL)more { _picked = YES; if (!more) [self take:c]; else _well.selectedColor = c; }
- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)p { if (_picked) [self take:p.selectedColor]; }
@end
