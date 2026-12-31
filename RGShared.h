// ReGlass: shared settings, glass material and safety code.
#import <UIKit/UIKit.h>

#define kRGDomain  @"com.stefanncm.reglass.prefs"
#define kRGChanged "com.stefanncm.reglass.changed"   // settings page -> SpringBoard
#define kRGUpdated "com.stefanncm.reglass.updated"   // SpringBoard -> apps, once the new values are readable
#define kRGState   "com.stefanncm.reglass.state"
#define kRGBorder  "com.stefanncm.reglass.border"
#define kRGAsk     "com.stefanncm.reglass.ask"       // app -> SpringBoard: a switch was changed in the menu of the small bar

typedef struct {
    int   tabTap;
    BOOL  clockSolid, enabled, tabBars, navBars, toolbars, searchBars, lists, controls, menus, alerts, share, sheets, textMenu, keyboard, hideWebBar, borderTheme, whiteText, lightBlue, controlCenter, notifications, dock, folders, iconMenu, library, widgets, lockScreen, clearWidgets, lockClock, diagnostics, showTaps, systemDark;
    float clockTint, clockAlpha;
    float glass;
    float noteGlass, clockGlass, clockTall, clockWide, clockBold;
    float highlights;
    float borderWidth;
    int   borderColorLight, borderColorDark;
    int   retry;
    BOOL  appOn, shrink, expand;
} RGSettings;
extern RGSettings RG;

extern int RGAodColour;
void RGStartRelay(void);
void RGLoadSettings(void);
void RGAskSwitches(BOOL shrink, BOOL expand);
BOOL RGIsFilePicker(void);
BOOL RGIsPhotoPicker(void);
BOOL RGIsSpotlight(void);
void RGStartSpotlight(void);
void RGStartSearchDown(void);
void RGStartPicker(void);
extern BOOL RGOwnKeys;

BOOL RGGuardAllows(void);
BOOL RGGuardHome(void);
void RGGuardHomePart(void);
void RGGuardStart(void);
BOOL RGGuardCounts(void);
void RGGuardTurn(void);
void RGGuardWorking(void);

CGFloat RGModified(CALayer *l, int *count);
extern BOOL RGRecording;
void RGRec(NSString *line);
void RGReport(NSString *(^note)(void));
NSString *RGAppText(void);
void RGStartTaps(void);

void RGStartHome(void);
void RGStartLockClock(void);
void RGStartPower(void);
NSString *RGPowerNote(void);
UIViewController *RGModules(void);
void RGStartBlue(void);
void RGStartPhotoInfo(void);
void RGStartPhoto(void);
void RGStartPhotoLater(void);
void RGStartPhotoEditor(void);
void RGStartDisplay(void);
BOOL RGForCalls(NSString *identifier);
void RGRebuildModules(void);
void RGStartEditor(void);
BOOL RGTileHidden(NSString *identifier);
int  RGTileOnly(NSString *identifier);
NSArray *RGWithCopies(NSArray *all, NSArray *shown);
BOOL RGEditing(void);
CGFloat RGTileSeen(BOOL right, CGFloat otherwise);
void RGStartEdit(UIViewController *over);
void RGStopEdit(void);
void RGWatchHold(UIViewController *over);
NSString *RGEditNote(void);

void RGStartBlocks(void);
NSArray<NSArray<NSNumber *> *> *RGBlockSizes(NSString *identifier);
CGFloat RGBlockRadius(UIView *tile);
CGFloat RGBlockStep(void);

int  RGPageRows(void);
BOOL RGPageTakes(UIGestureRecognizer *g, BOOL scroll);
BOOL RGPageOn(UIGestureRecognizer *g);
void RGPageSeen(CGFloat alpha); void RGPageReset(void); void RGPageLaid(UIViewController *over); void RGPageOpened(BOOL one);
NSString *RGPageNote(void);
CGFloat RGBlockSide(void);
NSString *RGBlocksNote(void);
void RGRefreshLockClock(void);
NSString *RGLockClockNote(void);
BOOL RGIsPoster(void);
void RGStartPoster(void);
void RGStartPosterHost(void);
void RGStartPosterClock(void);
void RGStartHostClock(void);
void RGShowPosterClock(void);
BOOL RGPosterClockBox(UIView *v, CGRect *box, CGFloat *one);
BOOL RGOwnDigits(void);
extern void (^RGClockMorphStarted)(void);
BOOL RGClockMorphs(void);
void RGClockSlid(double t);
BOOL RGClockResizes(void);
BOOL RGAfter(NSString *c, NSString *m, void (^after)(id));
#define kRGClock  "com.stefanncm.reglass.clock"
#define kRGSeen   "com.stefanncm.reglass.poster.seen"
#define kRGRow    "com.stefanncm.reglass.poster.row"
#define kRGRowMoves "com.stefanncm.reglass.poster.moves"
uint64_t RGGetState(const char *name);
void RGSetState(const char *name, uint64_t state);
void RGSendClock(BOOL save, CGFloat lower);
CGFloat RGSentLower(uint64_t state);
void RGPosterGuard(BOOL begin);
void RGStartHomePops(void);
NSString *RGHomePopsNote(void);

void RGStartIcons(void);
void RGRefreshIcons(void);
void RGRoundSign(UIView *b, NSString *sign, UIColor *fill);
UIColor *RGFinishBlue(void);
void RGIconsMenu(UIButton *plus);
UIColor *RGIconFolderColour(void);
void RGIconWidgetTone(UIView *widget, NSString *app);
BOOL RGIconWidgetGlass(void);
void RGRecolourClear(void);
UIColor *RGIconWidgetColour(void);
NSString *RGIconsNote(void);

BOOL RGStartIconSize(void);
void RGIconsLarge(BOOL on, BOOL moving);
void RGIconSizeBadge(UIView *badge);
NSString *RGIconSizeNote(void);
NSString *RGIconSizeNow(void);
void RGStartHomePages(void);
BOOL RGHomeAllows(void);
extern BOOL RGInHome;

void RGStartHomeGlass(void);
void RGRefreshHomeGlass(void);
NSString *RGHomeGlassNote(void);

void RGStartControls(void);
NSString *RGDescribeSlider(UISlider *s);
void RGRefreshControls(UIView *v);

void RGStartChoices(void);
void RGRefreshChoices(UIView *v);
void RGChoicesSmall(BOOL small);
void RGTabsGrow(void);
@interface RGCircle : UIControl
@end
NSString *RGChoiceNote(UISegmentedControl *s);

void RGStartMenus(void);
NSString *RGMenuRowNote(void);

void RGStartAlerts(void);
NSString *RGAlertNote(UIView *alert);

void RGStartShare(void);
void RGStartSheets(void);
void RGRefreshSheets(UIView *v);
NSString *RGHelperOf(UIViewController *c, int depth);
NSString *RGSheetNote(UIView *drop);
BOOL RGIsShareHelper(void);
extern BOOL RGPhotoSliderOn;
UIBarButtonItem *RGPhotoPlayItem(UIViewController *page);
UIBarButtonItem *RGPhotoSoundItem(UIViewController *page);
void RGPhotoAgain(UIViewController *page);
NSString *RGSymbolName(UIImage *i);
void RGPhotoBarLook(UINavigationBar *bar);
CGFloat RGSideMargin(UIView *v);
void RGStartPhotoSlider(void);
void RGStartPhotoShare(void);
void RGStartPhotoMenu(void);
NSString *RGPhotoMenuNote(void);
NSString *RGPhotoEditNote(void);
NSString *RGPhotoShareNote(void);
BOOL RGSliderFits(UIViewController *page);
void RGSliderUpdate(UIViewController *page);
NSString *RGPhotoSliderNote(void);
void RGStartPhotoTall(void);
NSString *RGPhotoTallNote(void);
void RGStartShot(void);
void RGShotRefresh(void);
NSString *RGShotNote(void);
BOOL RGIsFaceID(void);
BOOL RGIsScreenshots(void);
void RGStartShareHelper(void);
NSString *RGDescribeView(UIView *v);

void RGStartTextMenu(void);
NSString *RGTextMenuNote(void);

BOOL RGIsKeyboardHelper(void);
void RGStartKeyboard(void);
void RGStartKeyboardHelper(void);
void RGStartWebBar(void);
void RGStartSafari(void);
void RGKeyboardRelay(int retry);
NSString *RGKeyboardNote(void);

void RGStartText(void);

static inline CGFloat RGBorderWidth(void) {
    CGFloat base = 1.5 / UIScreen.mainScreen.scale;
    return base * (1.0 + RG.borderWidth * 4.0);
}

static inline UIColor *RGBorderColor(BOOL dark) {
    int c = dark ? RG.borderColorDark : RG.borderColorLight;
    return [UIColor colorWithRed:(c >> 16 & 255) / 255.f green:(c >> 8 & 255) / 255.f blue:(c & 255) / 255.f alpha:1];
}

static inline BOOL RGSystemDark(void) {
    return RG.systemDark;
}

BOOL RGIsDark(UIView *v);
UIView *RGBlurView(float radius);
NSArray *RGOneColour(float white);
typedef NS_ENUM(int, RGStyle) { RGStyleGlass, RGStyleStrip };
@interface RGGlassView : UIView
- (instancetype)initWithStyle:(RGStyle)style;
@property (nonatomic) BOOL edgeless;
@property (nonatomic) CGFloat corner;
@property (nonatomic) CGFloat strength;
@property (nonatomic) CGFloat edgeStrength;
@property (nonatomic) BOOL keepsEdge;
@property (nonatomic) BOOL solid;
@property (nonatomic, strong) UIColor *fill;
- (void)refresh;
@end
