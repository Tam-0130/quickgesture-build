#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>

// ===== UDP probe (compiled in debug builds, runtime-gated) =====
// v0.3.39: QG_DEBUG keeps every probe call compiled in; the "debugProbe"
// config switch (one atomic int in QGPrefsConfig.m) decides whether they
// actually send. Off by default -> zero UDP traffic in normal use.

#ifdef QG_DEBUG
extern BOOL QGPrefsProbeOn(void);
extern void QGPrefsProbeSetOn(BOOL on);
#else
#define QGPrefsProbeSetOn(on) do {} while (0)
#endif

#ifdef QG_DEBUG
#include <arpa/inet.h>
#include <netinet/in.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

static inline void QGUdpSend(const char *msg) {
    int fd = socket(AF_INET, SOCK_DGRAM, 0);
    if (fd < 0) return;
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(8899);
    addr.sin_addr.s_addr = inet_addr("10.8.8.5");
    char buf[416];
    struct timeval tv;
    gettimeofday(&tv, NULL);
    snprintf(buf, sizeof(buf), "[%ld.%03d] %s", (long)tv.tv_sec, (int)(tv.tv_usec / 1000), msg);
    sendto(fd, buf, strlen(buf), 0, (struct sockaddr *)&addr, sizeof(addr));
    close(fd);
}

#define QGPROBE(fmt, ...) do { \
    if (QGPrefsProbeOn()) { \
        char _qg_buf[384]; \
        snprintf(_qg_buf, sizeof(_qg_buf), "qg-prefs: " fmt "\n", ##__VA_ARGS__); \
        QGUdpSend(_qg_buf); \
    } \
} while (0)
#else
#define QGPROBE(fmt, ...) do {} while (0)
#endif

// ===== Preferences framework classes (declared manually, resolved at runtime) =====

// Real PSCellType values (verified against iOS 16/17 Preferences / theos headers)
enum {
    PSGroupCell = 0,
    PSLinkCell = 1,
    PSLinkListCell = 2,
    PSListItemCell = 3,
    PSTitleValueCell = 4,
    PSSliderCell = 5,
    PSSwitchCell = 6,
    PSStaticTextCell = 7,
    PSEditTextCell = 8,
    PSSegmentCell = 9,
    PSGiantIconCell = 10,
    PSGiantCell = 11,
    PSSecureEditTextCell = 12,
    PSButtonCell = 13,
    PSEditTextViewCell = 14,
    PSSpinnerCell = 15,
    PSSegmentedCell = PSSegmentCell, // legacy alias
};

@interface PSSpecifier : NSObject {
@public
    SEL action;
}
+ (instancetype)preferenceSpecifierNamed:(NSString *)name target:(id)target set:(SEL)set get:(SEL)get detail:(Class)detail cell:(NSInteger)cellType edit:(Class)editingType;
+ (instancetype)groupSpecifierWithName:(NSString *)name;
@property (nonatomic, retain) id target;
@property (nonatomic, retain) NSString *name;
@property (nonatomic) Class detailControllerClass;
@property (nonatomic) SEL buttonAction;
- (void)setProperty:(id)property forKey:(NSString *)key;
- (id)propertyForKey:(NSString *)key;
@end

@interface PSListController : UIViewController {
@protected
    NSMutableArray *_specifiers; // real internal ivar — populate directly (ysxj pattern)
}
@property (nonatomic, retain) UITableView *table;
// NOTE: iOS 17's real PSListController is NOT a UITableViewController and has
// NO -tableView method (0.1.1: referencing self.tableView here crashed
// Preferences with "unrecognized selector"). Use QGControllerTableView() below.
// NOTE: real PSListController has NO parentSpecifier — do not reference it.
- (void)reloadSpecifiers;
- (NSArray *)specifiers;
- (void)setSpecifiers:(NSArray *)specifiers;
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath;
- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath;
@end

// ===== cells (v0.3.13: ScreenCore-style custom cells) =====
// PL instantiates cellClass with -initWithStyle:reuseIdentifier:specifier:.
// NOTE: the custom cells are PSTableCell subclasses with SELF-MANAGED controls
// (not PSSliderCell/PSSwitchCell subclasses) — those class names collide with
// the PSCellType enum constants above (compiler ambiguity).

@interface PSTableCell : UITableViewCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier specifier:(PSSpecifier *)specifier;
@end

// v0.3.40: read the specifier actually bound to a cell. Replaying the
// specifier array by section/row (QGSpecifierAtIndexPath) breaks whenever
// Preferences inserts or reorders a section, which made the last debug row
// resolve to nil and fall through to the detail-class push.
static inline PSSpecifier *QGCellSpecifier(UITableViewCell *cell) {
    if (!cell) return nil;
    @try {
        id sp = [cell valueForKey:@"specifier"];
        if ([sp isKindOfClass:[PSSpecifier class]]) return sp;
    } @catch (__unused NSException *e) {}
    return nil;
}

// slider row: title + live-value slider + long-press manual entry
@interface QGSliderCell : PSTableCell
@end

// switch row: tapping the label area pops the specifier's infoMessage
@interface QGSwitchInfoCell : PSTableCell
@end

// nearest presented view controller up the responder chain (for alerts)
static inline UIViewController *QGNearestViewController(UIView *v) {
    UIResponder *r = v;
    while (r) {
        if ([r isKindOfClass:[UIViewController class]]) return (UIViewController *)r;
        r = r.nextResponder;
    }
    return nil;
}

// ===== MobileCoreServices / CoreServices (resolved at runtime) =====

@interface LSApplicationProxy : NSObject
@property (nonatomic, readonly, copy) NSString *applicationIdentifier;
@property (nonatomic, readonly, copy) NSString *localizedName;
@property (nonatomic, readonly, strong) UIImage *icon;
@end

@interface LSApplicationWorkspace : NSObject
+ (instancetype)defaultWorkspace;
- (NSArray *)allInstalledApplications;
@end

// ===== shared navigation helper (bypass PL controllerForSpecifier:) =====
// PSListController starts a new section at every PSGroupCell, so the index path
// can be mapped back to a specifier by replaying our own specifier list.
// Group specifiers created by this bundle carry the marker "qgGroup".

static inline PSSpecifier *QGSpecifierAtIndexPath(NSArray *specifiers, NSIndexPath *indexPath) {
    NSInteger section = -1;
    NSInteger row = 0;
    for (PSSpecifier *spec in specifiers) {
        if ([[spec propertyForKey:@"qgGroup"] boolValue]) {
            section++;
            row = 0;
            continue;
        }
        if (section == indexPath.section && row == indexPath.row) return spec;
        row++;
    }
    return nil;
}

// Safe table access for PSListController subclasses (not UITableViewController).
// Tries the KVC ivar first, then searches the view hierarchy.
static inline UITableView *QGControllerTableView(UIViewController *vc) {
    if ([vc isKindOfClass:[UITableViewController class]]) return [(UITableViewController *)vc tableView];
    UITableView *tv = nil;
    @try {
        id t = [vc valueForKey:@"_tableView"];
        if ([t isKindOfClass:[UITableView class]]) tv = t;
    } @catch (NSException *e) { tv = nil; }
    if (tv) return tv;
    NSMutableArray *stack = [NSMutableArray array];
    if (vc.viewLoaded) [stack addObject:vc.view];
    while (stack.count) {
        UIView *v = stack.firstObject;
        [stack removeObjectAtIndex:0];
        if ([v isKindOfClass:[UITableView class]]) return (UITableView *)v;
        [stack addObjectsFromArray:v.subviews];
    }
    return nil;
}

@interface QGGestureListController : PSListController
@property (nonatomic, copy) NSString *gestureKey;
@end

@interface QGCornerListController : PSListController
@property (nonatomic, copy) NSString *gestureKey;
@end

// v0.3.40: harmless detail class for row-selection toggle rows. PSLinkCell
// needs a non-nil detail to stay selectable, but using a real settings
// controller meant a missed gestureKey pushed the corner gesture editor.
@interface QGToggleDetailController : PSListController
@end

@interface QGSegmentEditController : PSListController
@property (nonatomic, strong) NSMutableDictionary *segmentDict;
@property (nonatomic, strong) NSMutableArray *segmentsArray;
@property (nonatomic, assign) NSInteger segIndex;
@end

@interface QGActionEditorController : PSListController
@property (nonatomic, strong) NSMutableDictionary *editingDict;
@property (nonatomic, strong) NSMutableArray *actionsArray;
@property (nonatomic, assign) NSInteger editIndex;
@end

@interface QGAppListController : UITableViewController
@property (nonatomic, strong) NSMutableDictionary *targetDict;
@property (nonatomic, strong) NSMutableArray *actionsArray; // owning gesture's actions — enables multi-select switches
@end

@interface QGIconGestureListController : UITableViewController
@end

// v0.3.41: built-in system actions. The tweak side has an equivalent
// catalog (Tweak.x) — keep values/order in sync when adding new entries.
@interface QGSystemActionListController : UITableViewController
@property (nonatomic, strong) NSMutableArray *actionsArray;
@end

static inline NSArray<NSDictionary *> *QGSystemActionCatalog(void) {
    return @[
        @{@"value": @"vpn",             @"name": @"开关 VPN",       @"detail": @"开关当前 VPN 配置的连接（自动选中正在使用/已启用的配置）", @"symbol": @"network"},
        @{@"value": @"orientation",    @"name": @"切换方向锁定",   @"detail": @"开/关竖排方向锁定（控制中心同款）",       @"symbol": @"lock.rotation"},
        @{@"value": @"screenshot",     @"name": @"截屏",           @"detail": @"调用系统截屏并保存到照片",               @"symbol": @"camera.viewfinder"},
        @{@"value": @"screenshotCopy", @"name": @"截屏并复制",     @"detail": @"截取当前屏幕并放入剪贴板",             @"symbol": @"doc.on.clipboard"},
        @{@"value": @"lockScreen",     @"name": @"锁屏",           @"detail": @"立即锁定屏幕",                       @"symbol": @"lock.fill"},
        @{@"value": @"controlCenter",   @"name": @"打开控制中心",   @"detail": @"下拉呼出控制中心",                   @"symbol": @"slider.horizontal.3"},
        @{@"value": @"notificationCenter", @"name": @"打开通知中心", @"detail": @"呼出通知中心",                     @"symbol": @"bell.badge.fill"},
        @{@"value": @"appSwitcher",     @"name": @"打开多任务",     @"detail": @"呼出 App 切换器",                   @"symbol": @"square.stack.3d.up"},
        @{@"value": @"flashlight",      @"name": @"开关手电筒",     @"detail": @"切换后置手电筒",                     @"symbol": @"flashlight.on.fill"},
        @{@"value": @"mute",           @"name": @"切换铃声/静音",   @"detail": @"翻转系统响铃与静音状态（静音键同款）",   @"symbol": @"bell.slash.fill"},
        @{@"value": @"screenRecord",   @"name": @"开关录屏",       @"detail": @"开始/停止系统屏幕录制",                 @"symbol": @"record.circle"},
    ];
}
static inline NSDictionary *QGSystemActionInfo(NSString *value) {
    for (NSDictionary *d in QGSystemActionCatalog())
        if ([d[@"value"] isEqualToString:value]) return d;
    return nil;
}
static inline NSString *QGSystemActionName(NSString *value) {
    return QGSystemActionInfo(value)[@"name"];
}

@interface QGPrefsConfig : NSObject
@property (nonatomic, strong) NSMutableDictionary *config;
+ (instancetype)shared;
- (void)load;
- (void)save;
- (void)cacheAllAppIcons;
- (void)cacheIconsForConfiguredApps;
+ (UIImage *)iconSvcForBundleID:(NSString *)bid;
- (NSMutableDictionary *)gestureDictForKey:(NSString *)key create:(BOOL)create;
- (NSMutableArray *)actionsArrayForKey:(NSString *)key create:(BOOL)create;
- (NSMutableArray *)segmentsArrayForKey:(NSString *)key create:(BOOL)create;
- (NSString *)summaryForKey:(NSString *)key;
@end

static inline NSString *QGActionLabel(NSDictionary *a) {
    NSString *t = a[@"title"];
    if (t.length) return t;
    NSString *v = a[@"value"];
    NSString *ty = a[@"type"];
    if ([ty isEqualToString:@"system"]) return QGSystemActionName(v) ?: @"系统动作（未设置）";
    if (v.length) return v;
    if ([ty isEqualToString:@"camera"]) return @"隐私相机（未设置）";
    if ([ty isEqualToString:@"shortcut"]) return @"快捷指令（未设置）";
    if ([ty isEqualToString:@"url"]) return @"URL Scheme（未设置）";
    return @"App（未选择）";
}
