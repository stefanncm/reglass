// One photo in Photos: iOS 27 has Edit at the bottom, as a symbol beside the "i". iOS 17 has the word at the top right. Photos keeps
// both rows as lists; the button goes from one to the other, and the new one presses the old one.
#import "RGShared.h"
#import <objc/message.h>
#import <objc/runtime.h>

#define TRY(...) @try { __VA_ARGS__; } @catch (NSException *e) {}
@interface PUToolbarViewModel : NSObject
- (void)setToolbarItems:(NSArray *)a;
- (void)performChanges:(void (^)(void))b;
- (id)_viewController;
@end

@interface RGPhotoBar : NSObject
@property (nonatomic, weak) UIViewController *page;
@property (nonatomic, weak) PUToolbarViewModel *model;
@property (nonatomic, copy) NSArray<UIBarButtonItem *> *right, *tool;   // as Photos wants them
@property (nonatomic, copy) NSArray<UIBarButtonItem *> *from, *made;    // the last list that was made, and from which one
@property (nonatomic, strong) UIBarButtonItem *mine, *space, *edit;
@property (nonatomic) BOOL rightMoved, toolMoved, waiting;
@end
@implementation RGPhotoBar
- (void)pressed {
    UIBarButtonItem *e = _edit; if (!e || !e.enabled) return;
    if (e.action) { [UIApplication.sharedApplication sendAction:e.action to:e.target from:e forEvent:nil]; return; }
    UIAction *a = e.primaryAction; SEL go = NSSelectorFromString(@"performWithSender:target:");
    if (a && [a respondsToSelector:go]) ((void (*)(id, SEL, id, id))objc_msgSend)(a, go, e, nil);
}
@end

static char kBar; static BOOL sOurs;
static RGPhotoBar *BarOf(UIViewController *page) {
    if (![page isKindOfClass:NSClassFromString(@"PUOneUpViewController")]) return nil;
    RGPhotoBar *b = objc_getAssociatedObject(page, &kBar);
    if (!b) { b = [RGPhotoBar new]; b.page = page; objc_setAssociatedObject(page, &kBar, b, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    return b;
}
static NSInteger Kind(UIBarButtonItem *i) {   // iOS's own number of it, -1: none
    SEL is = NSSelectorFromString(@"isSystemItem"), n = NSSelectorFromString(@"systemItem");
    if (![i respondsToSelector:is] || ![i respondsToSelector:n] || !((BOOL (*)(id, SEL))objc_msgSend)(i, is)) return -1;
    return ((NSInteger (*)(id, SEL))objc_msgSend)(i, n);
}
static BOOL Space(UIBarButtonItem *i) { NSInteger k = Kind(i); return k == UIBarButtonSystemItemFlexibleSpace || k == UIBarButtonSystemItemFixedSpace; }
static UIBarButtonItem *EditIn(NSArray<UIBarButtonItem *> *a) {
    static NSString *word; if (!word) word = [[NSBundle bundleForClass:UIView.class] localizedStringForKey:@"Edit" value:@"Edit" table:nil] ?: @"Edit";
    for (UIBarButtonItem *i in a) if (Kind(i) == UIBarButtonSystemItemEdit || [i.title isEqualToString:word] || [i.title isEqualToString:@"Edit"]) return i;
    return nil;
}
static BOOL Moves(RGPhotoBar *b) {   // upright, and with the usual row at the bottom
    if (!b.edit || b.page.traitCollection.verticalSizeClass == UIUserInterfaceSizeClassCompact) return NO;
    int n = 0; for (UIBarButtonItem *i in b.tool) if (!Space(i)) n++;
    return n >= 3 && n <= 4;
}
static NSArray *Right(RGPhotoBar *b) {
    if (!(b.rightMoved = Moves(b))) return b.right;
    NSMutableArray *a = b.right.mutableCopy; [a removeObjectIdenticalTo:b.edit]; return a;
}
static NSArray *Tool(RGPhotoBar *b) {
    if (!(b.toolMoved = Moves(b))) return b.tool;
    if (!b.mine) {
        b.mine = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"slider.horizontal.3"] style:UIBarButtonItemStylePlain target:b action:@selector(pressed)];
        b.space = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
    }
    b.mine.enabled = b.edit.enabled; b.mine.accessibilityLabel = b.edit.accessibilityLabel ?: b.edit.title ?: @"Edit";
    if (b.made && [b.from isEqualToArray:b.tool]) return b.made;
    NSMutableArray *a = b.tool.mutableCopy; NSInteger last = a.count - 1;
    while (last > 0 && Space(a[last])) last--;   // the bin: the new one goes before it
    [a insertObject:b.space atIndex:last]; [a insertObject:b.mine atIndex:last];
    b.from = b.tool; b.made = a; return a;
}
// One list decides about the other: what was set too early is set once more.
static void Match(RGPhotoBar *b) {
    if (b.waiting) return;
    BOOL m = Moves(b); if ((!b.right || b.rightMoved == m) && (!b.tool || b.toolMoved == m)) return;
    b.waiting = YES; __weak RGPhotoBar *weak = b;
    dispatch_async(dispatch_get_main_queue(), ^{
        RGPhotoBar *me = weak; if (!me) return; me.waiting = NO; BOOL now = Moves(me); PUToolbarViewModel *t = me.model;
        TRY(if (me.right && me.rightMoved != now) { sOurs = YES; [me.page.navigationItem setRightBarButtonItems:Right(me) animated:NO]; })
        sOurs = NO;
        TRY(if (me.tool && me.toolMoved != now && t) { NSArray *a = Tool(me); [t performChanges:^{ sOurs = YES; [t setToolbarItems:a]; sOurs = NO; }]; })
        sOurs = NO;
    });
}

%group PhotoEdit
%hook PUOneUpViewController
- (UINavigationItem *)navigationItem {
    UINavigationItem *i = %orig;
    if (i && !objc_getAssociatedObject(i, &kBar)) { RGPhotoBar *b = BarOf((UIViewController *)self); if (b) objc_setAssociatedObject(i, &kBar, b, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    return i;
}
%end
%hook UINavigationItem
- (void)setRightBarButtonItems:(NSArray *)a animated:(BOOL)y {
    RGPhotoBar *b = sOurs ? nil : objc_getAssociatedObject(self, &kBar); if (!b) { %orig; return; }
    NSArray *to = a; @try { b.right = a; b.edit = EditIn(a); to = Right(b); Match(b); } @catch (NSException *e) { to = a; }
    sOurs = YES; @try { %orig(to, y); } @finally { sOurs = NO; }
}
- (void)setRightBarButtonItems:(NSArray *)a {
    RGPhotoBar *b = sOurs ? nil : objc_getAssociatedObject(self, &kBar); if (!b) { %orig; return; }
    NSArray *to = a; @try { b.right = a; b.edit = EditIn(a); to = Right(b); Match(b); } @catch (NSException *e) { to = a; }
    sOurs = YES; @try { %orig(to); } @finally { sOurs = NO; }
}
%end
%hook PUToolbarViewModel
- (void)setToolbarItems:(NSArray *)a {
    if (sOurs) { %orig; return; }
    NSArray *to = a; @try { RGPhotoBar *b = BarOf([self _viewController]); if (b) { b.model = self; b.tool = a; to = Tool(b); Match(b); } } @catch (NSException *e) { to = a; }
    %orig(to);
}
%end
%end

// Photos asks whether the row is still the one it wants. It would say no each time, as Edit is missing.
%group PhotoEditAsk
%hook UINavigationItem
- (BOOL)pu_shouldUpdateRightBarButtonItems:(NSArray *)a {
    RGPhotoBar *b = objc_getAssociatedObject(self, &kBar);
    return b.rightMoved && a && [b.right isEqualToArray:a] ? NO : %orig;
}
%end
%end

void RGStartPhoto(void) {
    Class m = NSClassFromString(@"PUToolbarViewModel");
    if (!NSClassFromString(@"PUOneUpViewController") || ![m instancesRespondToSelector:@selector(setToolbarItems:)] || ![m instancesRespondToSelector:@selector(performChanges:)] || ![m instancesRespondToSelector:@selector(_viewController)]) return;
    %init(PhotoEdit);
    if ([UINavigationItem instancesRespondToSelector:NSSelectorFromString(@"pu_shouldUpdateRightBarButtonItems:")]) %init(PhotoEditAsk);
}
