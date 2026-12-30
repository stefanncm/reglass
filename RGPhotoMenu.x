// The three dots over a photo or a video. Read from a recording of iOS 27.0.1 (SE): Copy, Duplicate and Hide side by side at the top, then
// the slideshow, then "Add to", "Adjust Info" and "Edits", of which the last two open. iOS 17 has the same actions in one long list
// (and Copy, but not for a video): they stay iOS's own and only stand in another order. What isn't known here keeps a place of its own.
#import "RGShared.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>

static NSString *sWrong, *sSeen; static int sBuilt; static BOOL sCopy;
// iOS asks for the menu again and again while it is open; a fresh set of UIMenu objects each time makes it
// rebuild and shut an open submenu. So the same reordered menu is handed back while nothing has changed.
static NSArray *sLastOut; static NSString *sLastKey; static __weak id sLastBars;

static id Get(id o, NSString *getter) { SEL s = NSSelectorFromString(getter); return [o respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(o, s) : nil; }
static NSString *NameOf(UIMenuElement *e) {
    NSString *t = e.title; if (![t isKindOfClass:NSString.class]) return @"";
    for (NSString *d in @[ @"\u2026", @"..." ]) if ([t hasSuffix:d]) t = [t substringToIndex:t.length - d.length];
    return t;
}
static void Flat(NSArray *from, NSMutableArray<UIMenuElement *> *to, int depth) {   // sections of a menu are menus too
    for (UIMenuElement *e in from) {
        if (![e isKindOfClass:UIMenuElement.class]) continue;
        if (depth > 0 && [e isKindOfClass:UIMenu.class] && (((UIMenu *)e).options & UIMenuOptionsDisplayInline)) Flat(((UIMenu *)e).children, to, depth - 1);
        else [to addObject:e];
    }
}
static UIMenuElement *Take(NSMutableArray<UIMenuElement *> *all, NSArray<NSString *> *names) {
    for (UIMenuElement *e in all) if ([names containsObject:NameOf(e)]) { [all removeObject:e]; return e; }
    return nil;
}
static UIMenuElement *CopyOf(id bars) {   // iOS has it for videos as well, it just isn't in the list
    NSString *const *type = (NSString *const *)dlsym(RTLD_DEFAULT, "PXAssetActionTypeCopy"); id m = Get(bars, @"_px_actionManager");
    SEL can = NSSelectorFromString(@"canPerformActionType:"), make = NSSelectorFromString(@"menuElementForActionType:image:willStartActionHandler:didEndActionHandler:");
    if (!type || ![*type isKindOfClass:NSString.class] || ![m respondsToSelector:can] || ![m respondsToSelector:make] || !((BOOL (*)(id, SEL, id))objc_msgSend)(m, can, *type)) return nil;
    id e = ((id (*)(id, SEL, id, id, id, id))objc_msgSend)(m, make, *type, [UIImage systemImageNamed:@"doc.on.doc.fill"], ^{}, ^{});
    return [e isKindOfClass:UIMenuElement.class] && NameOf(e).length ? e : nil;
}
static UIMenu *Section(NSArray *a) { return [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:a]; }
static UIMenu *Opens(NSString *title, NSString *sign, NSArray *a) { return [UIMenu menuWithTitle:title image:[UIImage systemImageNamed:sign] identifier:nil options:0 children:a]; }

static NSArray *Order(id bars, NSArray *from) {
    NSMutableArray<UIMenuElement *> *all = [NSMutableArray new]; Flat(from, all, 4);
    sSeen = [[all valueForKey:@"title"] componentsJoinedByString:@", "];
    UIMenuElement *copy = Take(all, @[ @"Copy" ]), *twice = Take(all, @[ @"Duplicate" ]), *hide = Take(all, @[ @"Hide", @"Unhide" ]);
    UIMenuElement *show = Take(all, @[ @"Slideshow", @"Start Slideshow" ]), *album = Take(all, @[ @"Add to Album" ]), *shared = Take(all, @[ @"Add to Shared Album" ]);
    UIMenuElement *date = Take(all, @[ @"Adjust Date & Time" ]), *place = Take(all, @[ @"Adjust Location" ]);
    UIMenuElement *back = Take(all, @[ @"Revert to Original", @"Revert" ]), *take = Take(all, @[ @"Copy Edits" ]), *give = Take(all, @[ @"Paste Edits" ]);
    if (!twice && !hide) return from;   // another language, or another menu
    sCopy = NO; if (!copy) { copy = CopyOf(bars); sCopy = copy != nil; }
    NSMutableArray *out = [NSMutableArray new], *top = [NSMutableArray new], *mid = [NSMutableArray new], *info = [NSMutableArray new], *edits = [NSMutableArray new];
    for (id e in @[ copy ?: NSNull.null, twice ?: NSNull.null, hide ?: NSNull.null ]) if (e != NSNull.null) [top addObject:e];
    UIMenu *row = Section(top); if (top.count > 1 && [row respondsToSelector:NSSelectorFromString(@"setPreferredElementSize:")]) [row setValue:@1 forKey:@"preferredElementSize"];   // side by side, the word under the symbol
    [out addObject:row];
    if (show) { if ([show isKindOfClass:UIAction.class] && [NameOf(show) isEqualToString:@"Slideshow"]) ((UIAction *)show).title = @"Start Slideshow"; [out addObject:Section(@[ show ])]; }
    if (album) [mid addObject:album];
    if (shared) [mid addObject:shared];
    if (date) [info addObject:date];
    if (place) [info addObject:place];
    if (info.count) [mid addObject:Opens(@"Adjust Info", @"info.circle", info)];
    if (take) [edits addObject:take];
    if (give) [edits addObject:give];
    if (back) [edits addObject:back];
    if (edits.count) [mid addObject:Opens(@"Edits", @"slider.horizontal.3", edits)];
    if (mid.count) [out addObject:Section(mid)];
    if (all.count) [out addObject:Section(all)];
    sBuilt++; return out;
}

%group Dots
%hook PUOneUpBarsController
- (id)_actionsMenuElements {
    id a = %orig; if (!RG.enabled || !RG.appOn || !RG.menus || ![a isKindOfClass:NSArray.class]) return a;
    @try {
        NSMutableArray<UIMenuElement *> *flat = [NSMutableArray new]; Flat(a, flat, 4);
        NSString *key = [[flat valueForKey:@"title"] componentsJoinedByString:@"|"];
        if (sLastOut && self == sLastBars && [key isEqualToString:sLastKey]) return sLastOut;   // unchanged: the same menu, so no rebuild and no closed submenu
        NSArray *out = Order(self, a);
        sLastOut = out; sLastKey = key; sLastBars = self;
        return out;
    } @catch (NSException *e) { sWrong = [NSString stringWithFormat:@"%@ %@", e.name, e.reason]; return a; }
}
%end
%end

NSString *RGPhotoMenuNote(void) { return [NSString stringWithFormat:@"three dots: built %d copy added %d of %@ wrong %@", sBuilt, sCopy, sSeen ?: @"-", sWrong ?: @"-"]; }
void RGStartPhotoMenu(void) {
    if (![NSClassFromString(@"PUOneUpBarsController") instancesRespondToSelector:NSSelectorFromString(@"_actionsMenuElements")]) return;
    %init(Dots);
}
