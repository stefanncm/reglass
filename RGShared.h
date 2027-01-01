// ReGlass: shared settings, glass material and safety code.
#import <UIKit/UIKit.h>

#define kRGDomain @"com.stefanncm.reglass.prefs"
#define kRGChanged "com.stefanncm.reglass.changed" // settings page -> SpringBoard
#define kRGUpdated "com.stefanncm.reglass.updated" // SpringBoard -> apps, once the new values are readable
#define kRGState "com.stefanncm.reglass.state"
#define kRGBorder "com.stefanncm.reglass.border"
#define kRGAsk "com.stefanncm.reglass.ask" // app -> SpringBoard: a switch was changed in the menu of the small bar

typedef struct {
 int tabTap; // how strong a tab is felt under the sliding finger
 BOOL clockSolid, enabled, tabBars, navBars, toolbars, searchBars, lists, controls, menus, alerts, share, sheets, textMenu, keyboard, hideWebBar, borderTheme, whiteText, lightBlue, controlCenter, notifications, dock, folders, iconMenu, library, widgets, lockScreen, clearWidgets, lockClock, diagnostics, showTaps;
 float clockTint, clockAlpha; // the slider under iOS's colours (0 light - 1 full, -1: this colour has none), and what iOS's colour looked like then
 float glass; // 0 = More Clear, 0.5 = Default, 1 = More Tinted
 float noteGlass, clockGlass, clockTall, clockWide, clockBold; // notifications: 1 = as `glass` says, 0 = much clearer than that
 float highlights; // 0 - 1; 0.7 is what iOS 27 shows
 float borderWidth; // 0 - 1; 0.4 = default (1pt on 3x); global bits 33-39
 int borderColorLight, borderColorDark; // 0xRRGGBB; from prefs plist, not state word
 // darken removed (0.3.63); bits 53-59 of per-app word are now unused
 int retry; // goes up when "Try paused apps again" is tapped (9 bits, bits 24-32)
 BOOL appOn, shrink, expand; // expand: large again as soon as the page stands still
} RGSettings;
extern RGSettings RG;

// RGPrefs.m
extern int RGAodColour; // SpringBoard: of the clock in Always-On, 0xRRGGBB; -1: that of the Lock Screen
void RGStartRelay(void); // in SpringBoard: hands the settings to every app
void RGLoadSettings(void); // in apps
void RGAskSwitches(BOOL shrink, BOOL expand); // in apps: SpringBoard writes them down
BOOL RGIsFilePicker(void);
BOOL RGIsPhotoPicker(void); // RGSearch.x
BOOL RGIsSpotlight(void);
void RGStartSpotlight(void);
void RGStartSearchDown(void); // RGSearchDown.x: the search bar at the bottom, iOS 27 style
void RGStartPicker(void);
extern BOOL RGOwnKeys; // Spotlight: this process draws its keyboard itself

// RGGuard.m
BOOL RGGuardAllows(void); // NO when this app crashed several times in a row with ReGlass
BOOL RGGuardHome(void); // the same for SpringBoard, counted from its start
void RGGuardHomePart(void); // SpringBoard: before the first change to a part of it
void RGGuardStart(void); // while the app is loading
BOOL RGGuardCounts(void); // it was written down, so a crash will be remembered
void RGGuardTurn(void); // every turn of the run loop: the app isn't stuck
void RGGuardWorking(void); // called just before ReGlass changes something on screen

CGFloat RGModified(CALayer *l, int *count); // RGLockClock.x: how far iOS shows a layer from its place without an animation
extern BOOL RGRecording; // RGRecord.m: Flightbox is recording, if it is there
void RGRec(NSString *line);
void RGReport(NSString *(^note)(void)); // how things stand here, for a report of Flightbox
NSString *RGAppText(void); // Tweak.x: how the bars of the app are built
void RGStartTaps(void); // RGTaps.m: circles under the fingers, if switched on

// RGHome.m
void RGStartHome(void); // in SpringBoard
void RGStartLockClock(void); // in SpringBoard, RGLockClock.x
void RGStartPower(void); // in SpringBoard, RGPower.x
NSString *RGPowerNote(void);
// Control Center: which controls there are (RGHomeGlass.x), and editing them (RGEdit.x)
UIViewController *RGModules(void);
void RGStartBlue(void); // iOS's blue, lighter
void RGStartPhotoInfo(void); // the page under a photo
void RGStartPhoto(void); // Edit at the bottom of a photo
void RGStartPhotoLater(void); // the same in the camera
void RGStartPhotoEditor(void); // RGPhotoEdit.x
void RGStartDisplay(void); // the slider in Settings > Display & Brightness
BOOL RGForCalls(NSString *identifier);
void RGRebuildModules(void);
void RGStartEditor(void);
BOOL RGTileHidden(NSString *identifier);
int RGTileOnly(NSString *identifier); // a single one of the connectivity buttons: which (0 airplane mode, Wi-Fi, AirDrop, cellular data, Bluetooth, hotspot, 6 VPN); -1: anything else
NSArray *RGWithCopies(NSArray *all, NSArray *shown); // a second music player and so on; all: what iOS has, shown: what is left of it
BOOL RGEditing(void);
CGFloat RGTileSeen(BOOL right, CGFloat otherwise); // how much of the control in that upper corner can be seen right now
void RGStartEdit(UIViewController *over);
void RGStopEdit(void);
void RGWatchHold(UIViewController *over);
NSString *RGEditNote(void);
// RGBlocks.x: how large Control Center is, and its two blocks (Wi-Fi & co., music)
void RGStartBlocks(void);
NSArray<NSArray<NSNumber *> *> *RGBlockSizes(NSString *identifier); // [columns, rows] each, from small to large; nil: not one of them
CGFloat RGBlockRadius(UIView *tile);
CGFloat RGBlockStep(void); // from one control to the next; 0: not known
// RGEdit.x: the pages of Control Center
int RGPageRows(void); // rows on one page, 0: no pages
BOOL RGPageTakes(UIGestureRecognizer *g, BOOL scroll); // this stroke turns the page
BOOL RGPageOn(UIGestureRecognizer *g); // it is on one of the symbols at the side
void RGPageSeen(CGFloat alpha); void RGPageReset(void); void RGPageLaid(UIViewController *over); void RGPageOpened(BOOL one);
NSString *RGPageNote(void);
CGFloat RGBlockSide(void); // how much is free beside the controls; 0: as iOS 17 has it
NSString *RGBlocksNote(void);
void RGRefreshLockClock(void);
NSString *RGLockClockNote(void);

// The Customise page of the Lock Screen: RGPoster.x, with the clock from RGLockClock.x
BOOL RGIsPoster(void);
void RGStartPoster(void);
void RGStartPosterHost(void); // in PosterBoard, which shows that page
void RGStartPosterClock(void);
void RGStartHostClock(void); // in PosterBoard: the small pictures of the wallpapers
void RGShowPosterClock(void);
BOOL RGPosterClockBox(UIView *v, CGRect *box, CGFloat *one);
BOOL RGOwnDigits(void);
extern void (^RGClockMorphStarted)(void);
BOOL RGClockMorphs(void); // it is on its way to another font
void RGClockSlid(double t); // where the slider under the colours stands
BOOL RGClockResizes(void); // the first font only
BOOL RGAfter(NSString *c, NSString *m, void (^after)(id));
#define kRGClock "com.stefanncm.reglass.clock" // Customise page -> SpringBoard and PosterBoard: the clock as it is being changed
#define kRGSeen "com.stefanncm.reglass.poster.seen" // what of ReGlass was reached there
#define kRGRow "com.stefanncm.reglass.poster.row" // Customise page -> PosterBoard: how far down the row of widgets goes
#define kRGRowMoves "com.stefanncm.reglass.poster.moves" // PosterBoard can do that
uint64_t RGGetState(const char *name);
void RGSetState(const char *name, uint64_t state);
void RGSendClock(BOOL save, CGFloat lower); // lower: how far the widgets went down
CGFloat RGSentLower(uint64_t state);
void RGPosterGuard(BOOL begin); // RGGuard.m
void RGStartHomePops(void); // in SpringBoard, RGHomePops.x
NSString *RGHomePopsNote(void);
// RGIcons.m: icon styles and the Customise sheet, in SpringBoard
void RGStartIcons(void);
void RGRefreshIcons(void); // after a settings change
void RGRoundSign(UIView *b, NSString *sign, UIColor *fill); // in place of what iOS shows in it; no fill: glass
UIColor *RGFinishBlue(void);
void RGIconsMenu(UIButton *plus); // + opens a menu
UIColor *RGIconFolderColour(void); // behind a closed folder's icons; nil: as usual
void RGIconWidgetTone(UIView *widget, NSString *app); // Clear and Tinted
BOOL RGIconWidgetGlass(void); // Clear and Tinted: glass instead of a widget's own background
void RGRecolourClear(void);
UIColor *RGIconWidgetColour(void); // behind a widget; nil: as usual
NSString *RGIconsNote(void);
// RGIconSize.m: large icons without names, in SpringBoard
BOOL RGStartIconSize(void); // NO: not possible on this iOS
void RGIconsLarge(BOOL on, BOOL moving);
void RGIconSizeBadge(UIView *badge); // keeps its size on a large icon
NSString *RGIconSizeNote(void);
NSString *RGIconSizeNow(void); // which icons on the screen are not large this moment
void RGStartHomePages(void); // in SpringBoard, in Tweak.x
BOOL RGHomeAllows(void);
extern BOOL RGInHome; // this process is SpringBoard

// RGHomeGlass.x
void RGStartHomeGlass(void);
void RGStartConnectivityPopup(void);
void RGRefreshHomeGlass(void); // after a settings change
NSString *RGHomeGlassNote(void);

// RGControls.x
void RGStartControls(void);
NSString *RGDescribeSlider(UISlider *s);
void RGRefreshControls(UIView *v); // after a settings change

// RGChoices.x
void RGStartChoices(void);
void RGRefreshChoices(UIView *v);
void RGChoicesSmall(BOOL small); // Years, Months ... in Photos: small together with the tab bar
void RGTabsGrow(void); // Tweak.x: tapped, both come back
// Tweak.x: takes the touches of a small bar. Held, it shows a menu with the two switches this app has for it.
@interface RGCircle : UIControl
@end
NSString *RGChoiceNote(UISegmentedControl *s); // for the diagnostics

// RGMenus.x
void RGStartMenus(void); // in SpringBoard: the menu of an app icon
NSString *RGMenuRowNote(void); // for the diagnostics

// RGAlerts.x
void RGStartAlerts(void);
NSString *RGAlertNote(UIView *alert); // for the diagnostics

// RGShare.x
void RGStartShare(void);
void RGStartSheets(void); // only the pages that slide up
void RGRefreshSheets(UIView *v);
NSString *RGHelperOf(UIViewController *c, int depth);
NSString *RGSheetNote(UIView *drop); // for the diagnostics
BOOL RGIsShareHelper(void);
extern BOOL RGPhotoSliderOn; // RGPhoto.x: videos have a slider, play and sound leave the row
UIBarButtonItem *RGPhotoPlayItem(UIViewController *page); // iOS's own, nil: no video
UIBarButtonItem *RGPhotoSoundItem(UIViewController *page);
void RGPhotoAgain(UIViewController *page); // the page has another size now
NSString *RGSymbolName(UIImage *i);
void RGPhotoBarLook(UINavigationBar *bar); // Tweak.x: nothing may cut the lower buttons of a turned phone
CGFloat RGSideMargin(UIView *v); // Tweak.x: from the side of a turned phone to the first button
void RGStartPhotoSlider(void);
void RGStartPhotoShare(void); // RGPhotoShare.x
void RGStartPhotoMenu(void); // the three dots over a photo, RGPhotoMenu.x
NSString *RGPhotoMenuNote(void);
NSString *RGPhotoEditNote(void);
NSString *RGPhotoShareNote(void); // RGPhotoSlider.x
BOOL RGSliderFits(UIViewController *page);
void RGSliderUpdate(UIViewController *page);
NSString *RGPhotoSliderNote(void);
void RGStartPhotoTall(void); // RGPhotoTall.x: screenshots between the buttons
NSString *RGPhotoTallNote(void);
void RGStartShot(void); // RGShot.x: that page
void RGShotRefresh(void);
NSString *RGShotNote(void);
BOOL RGIsFaceID(void); // the helper app with the pop-ups of Face ID and Touch ID
BOOL RGIsScreenshots(void); // the helper app that shows a screenshot to be edited
void RGStartShareHelper(void);
NSString *RGDescribeView(UIView *v); // in Tweak.x

// RGTextMenu.x
void RGStartTextMenu(void);
NSString *RGTextMenuNote(void); // for the diagnostics

// RGKeyboard.x
BOOL RGIsKeyboardHelper(void);
void RGStartKeyboard(void);
void RGStartKeyboardHelper(void);
void RGStartWebBar(void);
void RGStartSafari(void);
void RGKeyboardRelay(int retry); // in SpringBoard
NSString *RGKeyboardNote(void); // for the diagnostics

// RGText.x
void RGStartText(void);

// Border thickness from slider: 1x at left (0.5pt), 5x at right (2.5pt)
static inline CGFloat RGBorderWidth(void) {
 CGFloat base = 1.5 / UIScreen.mainScreen.scale; // 0.5pt on 3x — the original thin border
 return base * (1.0 + RG.borderWidth * 4.0); // slider 0%=1x, 100%=5x
}

// Border color for Solid Borders mode: user-chosen color per light/dark.
// Always use RGSystemDark() for the argument so the colour follows the system-wide
// light/dark setting, not a view that overrides its interface style (CC, Clock, power-off).
static inline UIColor *RGBorderColor(BOOL dark) {
 int c = dark ? RG.borderColorDark : RG.borderColorLight;
 return [UIColor colorWithRed:(c >> 16 & 255) / 255.f green:(c >> 8 & 255) / 255.f blue:(c & 255) / 255.f alpha:1];
}

// System-wide dark mode: reads the actual system preference, not any view or screen trait.
// Apps like Clock, CC and power-off override their window to dark, which can also affect
// UIScreen.mainScreen.traitCollection. Reading the preference directly is immune to that.
static inline BOOL RGSystemDark(void) {
 NSString *style = (__bridge_transfer NSString *)CFPreferencesCopyAppValue(CFSTR("AppleInterfaceStyle"), CFSTR("globalPreferences"));
 if (style) return [style isEqualToString:@"Dark"];
 // iOS may not expose AppleInterfaceStyle to the process; use UIKit's current system appearance then.
 return UIScreen.mainScreen.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
}

// RGGlass.m
BOOL RGIsDark(UIView *v);
UIView *RGBlurView(float radius); // nil if this iOS has no such layer
NSArray *RGOneColour(float white); // layer filters: everything in one grey, only the shape stays
typedef NS_ENUM(int, RGStyle) { RGStyleGlass, RGStyleStrip };
@interface RGGlassView : UIView
- (instancetype)initWithStyle:(RGStyle)style;
@property (nonatomic) BOOL edgeless;
@property (nonatomic) CGFloat corner; // 0: a capsule
@property (nonatomic) CGFloat strength; // 0 - 1, to fade it in and out
@property (nonatomic) CGFloat edgeStrength;
@property (nonatomic) BOOL keepsEdge; // the same edge at every height
@property (nonatomic) BOOL solid; // a panel with text of its own: what is behind must not get in the way
@property (nonatomic, strong) UIColor *fill; // a colour instead of glass: the button that finishes something
- (void)refresh; // after a settings change
@end
// ReGlass: shared settings, glass material and safety code.
#import <UIKit/UIKit.h>

#define kRGDomain @"com.stefanncm.reglass.prefs"
#define kRGChanged "com.stefanncm.reglass.changed" // settings page -> SpringBoard
#define kRGUpdated "com.stefanncm.reglass.updated" // SpringBoard -> apps, once the new values are readable
#define kRGState "com.stefanncm.reglass.state"
#define kRGBorder "com.stefanncm.reglass.border"
#define kRGAsk "com.stefanncm.reglass.ask" // app -> SpringBoard: a switch was changed in the menu of the small bar

typedef struct {
 int tabTap; // how strong a tab is felt under the sliding finger
 BOOL clockSolid, enabled, tabBars, navBars, toolbars, searchBars, lists, controls, menus, alerts, share, sheets, textMenu, keyboard, hideWebBar, borderTheme, whiteText, lightBlue, controlCenter, notifications, dock, folders, iconMenu, library, widgets, lockScreen, clearWidgets, lockClock, diagnostics, showTaps;
 float clockTint, clockAlpha; // the slider under iOS's colours (0 light - 1 full, -1: this colour has none), and what iOS's colour looked like then
 float glass; // 0 = More Clear, 0.5 = Default, 1 = More Tinted
 float noteGlass, clockGlass, clockTall, clockWide, clockBold; // notifications: 1 = as `glass` says, 0 = much clearer than that
 float highlights; // 0 - 1; 0.7 is what iOS 27 shows
 float borderWidth; // 0 - 1; 0.4 = default (1pt on 3x); global bits 33-39
 int borderColorLight, borderColorDark; // 0xRRGGBB; from prefs plist, not state word
 // darken removed (0.3.63); bits 53-59 of per-app word are now unused
 int retry; // goes up when "Try paused apps again" is tapped (9 bits, bits 24-32)
 BOOL appOn, shrink, expand; // expand: large again as soon as the page stands still
} RGSettings;
extern RGSettings RG;

// RGPrefs.m
extern int RGAodColour; // SpringBoard: of the clock in Always-On, 0xRRGGBB; -1: that of the Lock Screen
void RGStartRelay(void); // in SpringBoard: hands the settings to every app
void RGLoadSettings(void); // in apps
void RGAskSwitches(BOOL shrink, BOOL expand); // in apps: SpringBoard writes them down
BOOL RGIsFilePicker(void);
BOOL RGIsPhotoPicker(void); // RGSearch.x
BOOL RGIsSpotlight(void);
void RGStartSpotlight(void);
void RGStartSearchDown(void); // RGSearchDown.x: the search bar at the bottom, iOS 27 style
void RGStartPicker(void);
extern BOOL RGOwnKeys; // Spotlight: this process draws its keyboard itself

// RGGuard.m
BOOL RGGuardAllows(void); // NO when this app crashed several times in a row with ReGlass
BOOL RGGuardHome(void); // the same for SpringBoard, counted from its start
void RGGuardHomePart(void); // SpringBoard: before the first change to a part of it
void RGGuardStart(void); // while the app is loading
BOOL RGGuardCounts(void); // it was written down, so a crash will be remembered
void RGGuardTurn(void); // every turn of the run loop: the app isn't stuck
void RGGuardWorking(void); // called just before ReGlass changes something on screen

CGFloat RGModified(CALayer *l, int *count); // RGLockClock.x: how far iOS shows a layer from its place without an animation
extern BOOL RGRecording; // RGRecord.m: Flightbox is recording, if it is there
void RGRec(NSString *line);
void RGReport(NSString *(^note)(void)); // how things stand here, for a report of Flightbox
NSString *RGAppText(void); // Tweak.x: how the bars of the app are built
void RGStartTaps(void); // RGTaps.m: circles under the fingers, if switched on

// RGHome.m
void RGStartHome(void); // in SpringBoard
void RGStartLockClock(void); // in SpringBoard, RGLockClock.x
void RGStartPower(void); // in SpringBoard, RGPower.x
NSString *RGPowerNote(void);
// Control Center: which controls there are (RGHomeGlass.x), and editing them (RGEdit.x)
UIViewController *RGModules(void);
void RGStartBlue(void); // iOS's blue, lighter
void RGStartPhotoInfo(void); // the page under a photo
void RGStartPhoto(void); // Edit at the bottom of a photo
void RGStartPhotoLater(void); // the same in the camera
void RGStartPhotoEditor(void); // RGPhotoEdit.x
void RGStartDisplay(void); // the slider in Settings > Display & Brightness
BOOL RGForCalls(NSString *identifier);
void RGRebuildModules(void);
void RGStartEditor(void);
BOOL RGTileHidden(NSString *identifier);
int RGTileOnly(NSString *identifier); // a single one of the connectivity buttons: which (0 airplane mode, Wi-Fi, AirDrop, cellular data, Bluetooth, hotspot, 6 VPN); -1: anything else
NSArray *RGWithCopies(NSArray *all, NSArray *shown); // a second music player and so on; all: what iOS has, shown: what is left of it
BOOL RGEditing(void);
CGFloat RGTileSeen(BOOL right, CGFloat otherwise); // how much of the control in that upper corner can be seen right now
void RGStartEdit(UIViewController *over);
void RGStopEdit(void);
void RGWatchHold(UIViewController *over);
NSString *RGEditNote(void);
// RGBlocks.x: how large Control Center is, and its two blocks (Wi-Fi & co., music)
void RGStartBlocks(void);
NSArray<NSArray<NSNumber *> *> *RGBlockSizes(NSString *identifier); // [columns, rows] each, from small to large; nil: not one of them
CGFloat RGBlockRadius(UIView *tile);
CGFloat RGBlockStep(void); // from one control to the next; 0: not known
// RGEdit.x: the pages of Control Center
int RGPageRows(void); // rows on one page, 0: no pages
BOOL RGPageTakes(UIGestureRecognizer *g, BOOL scroll); // this stroke turns the page
BOOL RGPageOn(UIGestureRecognizer *g); // it is on one of the symbols at the side
void RGPageSeen(CGFloat alpha); void RGPageReset(void); void RGPageLaid(UIViewController *over); void RGPageOpened(BOOL one);
NSString *RGPageNote(void);
CGFloat RGBlockSide(void); // how much is free beside the controls; 0: as iOS 17 has it
NSString *RGBlocksNote(void);
void RGRefreshLockClock(void);
NSString *RGLockClockNote(void);

// The Customise page of the Lock Screen: RGPoster.x, with the clock from RGLockClock.x
BOOL RGIsPoster(void);
void RGStartPoster(void);
void RGStartPosterHost(void); // in PosterBoard, which shows that page
void RGStartPosterClock(void);
void RGStartHostClock(void); // in PosterBoard: the small pictures of the wallpapers
void RGShowPosterClock(void);
BOOL RGPosterClockBox(UIView *v, CGRect *box, CGFloat *one);
BOOL RGOwnDigits(void);
extern void (^RGClockMorphStarted)(void);
BOOL RGClockMorphs(void); // it is on its way to another font
void RGClockSlid(double t); // where the slider under the colours stands
BOOL RGClockResizes(void); // the first font only
BOOL RGAfter(NSString *c, NSString *m, void (^after)(id));
#define kRGClock "com.stefanncm.reglass.clock" // Customise page -> SpringBoard and PosterBoard: the clock as it is being changed
#define kRGSeen "com.stefanncm.reglass.poster.seen" // what of ReGlass was reached there
#define kRGRow "com.stefanncm.reglass.poster.row" // Customise page -> PosterBoard: how far down the row of widgets goes
#define kRGRowMoves "com.stefanncm.reglass.poster.moves" // PosterBoard can do that
uint64_t RGGetState(const char *name);
void RGSetState(const char *name, uint64_t state);
void RGSendClock(BOOL save, CGFloat lower); // lower: how far the widgets went down
CGFloat RGSentLower(uint64_t state);
void RGPosterGuard(BOOL begin); // RGGuard.m
void RGStartHomePops(void); // in SpringBoard, RGHomePops.x
NSString *RGHomePopsNote(void);
// RGIcons.m: icon styles and the Customise sheet, in SpringBoard
void RGStartIcons(void);
void RGRefreshIcons(void); // after a settings change
void RGRoundSign(UIView *b, NSString *sign, UIColor *fill); // in place of what iOS shows in it; no fill: glass
UIColor *RGFinishBlue(void);
void RGIconsMenu(UIButton *plus); // + opens a menu
UIColor *RGIconFolderColour(void); // behind a closed folder's icons; nil: as usual
void RGIconWidgetTone(UIView *widget, NSString *app); // Clear and Tinted
BOOL RGIconWidgetGlass(void); // Clear and Tinted: glass instead of a widget's own background
void RGRecolourClear(void);
UIColor *RGIconWidgetColour(void); // behind a widget; nil: as usual
NSString *RGIconsNote(void);
// RGIconSize.m: large icons without names, in SpringBoard
BOOL RGStartIconSize(void); // NO: not possible on this iOS
void RGIconsLarge(BOOL on, BOOL moving);
void RGIconSizeBadge(UIView *badge); // keeps its size on a large icon
NSString *RGIconSizeNote(void);
NSString *RGIconSizeNow(void); // which icons on the screen are not large this moment
void RGStartHomePages(void); // in SpringBoard, in Tweak.x
BOOL RGHomeAllows(void);
extern BOOL RGInHome; // this process is SpringBoard

// RGHomeGlass.x
void RGStartHomeGlass(void);
void RGRefreshHomeGlass(void); // after a settings change
NSString *RGHomeGlassNote(void);

// RGControls.x
void RGStartControls(void);
NSString *RGDescribeSlider(UISlider *s);
void RGRefreshControls(UIView *v); // after a settings change

// RGChoices.x
void RGStartChoices(void);
void RGRefreshChoices(UIView *v);
void RGChoicesSmall(BOOL small); // Years, Months ... in Photos: small together with the tab bar
void RGTabsGrow(void); // Tweak.x: tapped, both come back
// Tweak.x: takes the touches of a small bar. Held, it shows a menu with the two switches this app has for it.
@interface RGCircle : UIControl
@end
NSString *RGChoiceNote(UISegmentedControl *s); // for the diagnostics

// RGMenus.x
void RGStartMenus(void); // in SpringBoard: the menu of an app icon
NSString *RGMenuRowNote(void); // for the diagnostics

// RGAlerts.x
void RGStartAlerts(void);
NSString *RGAlertNote(UIView *alert); // for the diagnostics

// RGShare.x
void RGStartShare(void);
void RGStartSheets(void); // only the pages that slide up
void RGRefreshSheets(UIView *v);
NSString *RGHelperOf(UIViewController *c, int depth);
NSString *RGSheetNote(UIView *drop); // for the diagnostics
BOOL RGIsShareHelper(void);
extern BOOL RGPhotoSliderOn; // RGPhoto.x: videos have a slider, play and sound leave the row
UIBarButtonItem *RGPhotoPlayItem(UIViewController *page); // iOS's own, nil: no video
UIBarButtonItem *RGPhotoSoundItem(UIViewController *page);
void RGPhotoAgain(UIViewController *page); // the page has another size now
NSString *RGSymbolName(UIImage *i);
void RGPhotoBarLook(UINavigationBar *bar); // Tweak.x: nothing may cut the lower buttons of a turned phone
CGFloat RGSideMargin(UIView *v); // Tweak.x: from the side of a turned phone to the first button
void RGStartPhotoSlider(void);
void RGStartPhotoShare(void); // RGPhotoShare.x
void RGStartPhotoMenu(void); // the three dots over a photo, RGPhotoMenu.x
NSString *RGPhotoMenuNote(void);
NSString *RGPhotoEditNote(void);
NSString *RGPhotoShareNote(void); // RGPhotoSlider.x
BOOL RGSliderFits(UIViewController *page);
void RGSliderUpdate(UIViewController *page);
NSString *RGPhotoSliderNote(void);
void RGStartPhotoTall(void); // RGPhotoTall.x: screenshots between the buttons
NSString *RGPhotoTallNote(void);
void RGStartShot(void); // RGShot.x: that page
void RGShotRefresh(void);
NSString *RGShotNote(void);
BOOL RGIsFaceID(void); // the helper app with the pop-ups of Face ID and Touch ID
BOOL RGIsScreenshots(void); // the helper app that shows a screenshot to be edited
void RGStartShareHelper(void);
NSString *RGDescribeView(UIView *v); // in Tweak.x

// RGTextMenu.x
void RGStartTextMenu(void);
NSString *RGTextMenuNote(void); // for the diagnostics

// RGKeyboard.x
BOOL RGIsKeyboardHelper(void);
void RGStartKeyboard(void);
void RGStartKeyboardHelper(void);
void RGStartWebBar(void);
void RGStartSafari(void);
void RGKeyboardRelay(int retry); // in SpringBoard
NSString *RGKeyboardNote(void); // for the diagnostics

// RGText.x
void RGStartText(void);

// Border thickness from slider: 1x at left (0.5pt), 5x at right (2.5pt)
static inline CGFloat RGBorderWidth(void) {
 CGFloat base = 1.5 / UIScreen.mainScreen.scale; // 0.5pt on 3x — the original thin border
 return base * (1.0 + RG.borderWidth * 4.0); // slider 0%=1x, 100%=5x
}

// Border color for Solid Borders mode: user-chosen color per light/dark.
// Always use RGSystemDark() for the argument so the colour follows the system-wide
// light/dark setting, not a view that overrides its interface style (CC, Clock, power-off).
static inline UIColor *RGBorderColor(BOOL dark) {
 int c = dark ? RG.borderColorDark : RG.borderColorLight;
 return [UIColor colorWithRed:(c >> 16 & 255) / 255.f green:(c >> 8 & 255) / 255.f blue:(c & 255) / 255.f alpha:1];
}

// System-wide dark mode: reads the actual system preference, not any view or screen trait.
// Apps like Clock, CC and power-off override their window to dark, which can also affect
// UIScreen.mainScreen.traitCollection. Reading the preference directly is immune to that.
static inline BOOL RGSystemDark(void) {
 NSString *style = (__bridge_transfer NSString *)CFPreferencesCopyAppValue(CFSTR("AppleInterfaceStyle"), CFSTR("globalPreferences"));
 if (style) return [style isEqualToString:@"Dark"];
 // iOS may not expose AppleInterfaceStyle to the process; use UIKit's current system appearance then.
 return UIScreen.mainScreen.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
}

// RGGlass.m
BOOL RGIsDark(UIView *v);
UIView *RGBlurView(float radius); // nil if this iOS has no such layer
NSArray *RGOneColour(float white); // layer filters: everything in one grey, only the shape stays
typedef NS_ENUM(int, RGStyle) { RGStyleGlass, RGStyleStrip };
@interface RGGlassView : UIView
- (instancetype)initWithStyle:(RGStyle)style;
@property (nonatomic) BOOL edgeless;
@property (nonatomic) CGFloat corner; // 0: a capsule
@property (nonatomic) CGFloat strength; // 0 - 1, to fade it in and out
@property (nonatomic) CGFloat edgeStrength;
@property (nonatomic) BOOL keepsEdge; // the same edge at every height
@property (nonatomic) BOOL solid; // a panel with text of its own: what is behind must not get in the way
@property (nonatomic, strong) UIColor *fill; // a colour instead of glass: the button that finishes something
- (void)refresh; // after a settings change
@end