#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <sqlite3.h>
#import <string.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <stdint.h>

// v0.3.45: Darwin notification state is the only way to read the hardware
// ringer-switch state without holding the SBRingerControl instance.
#if __has_include(<notify.h>)
#import <notify.h>
#else
#ifdef __cplusplus
extern "C" {
#endif
extern int notify_register_check(const char *name, int *out_token);
extern int notify_get_state(int token, uint64_t *state);
extern int notify_cancel(int token);
#ifdef __cplusplus
}
#endif
#endif

#pragma clang diagnostic ignored "-Wdeprecated-declarations"

// ============ runtime class declarations (no private headers available) ============

@interface SBIconDockView : UIView
@end
@interface SBDockView : UIView
@end
@interface SCGestureOverlayWindow : UIWindow
@end
@interface KayokoOverlayWindow : UIWindow
@end
@interface SBFluidSwitcherGestureRecognizer : UIGestureRecognizer
@end
@interface SBGrabberGestureRecognizer : UIGestureRecognizer
@end
@interface SBMainSwitcherWindow : UIWindow
@end
@interface SBIconView : UIView
@property (nonatomic, readonly, strong) id icon;      // SBIcon (iOS 17)
@property (nonatomic, readonly, strong) id iconController;
- (BOOL)qg_iconEditing;
- (BOOL)qg_iconConfigured;
- (void)qg_iconPan:(UIPanGestureRecognizer *)gr;
- (void)qg_fireIconSwipe;
@end

@interface SBMainWindow : UIWindow
@end

@interface FBSOpenApplicationService : NSObject
+ (id)sharedInstance;
- (void)openApplication:(NSString *)identifier options:(NSDictionary *)options withTimeout:(double)timeout completion:(void (^)(NSError *_Nullable))completion;
@end

@interface LSApplicationProxy : NSObject
@property (nonatomic, readonly, copy) NSString *applicationIdentifier;
@property (nonatomic, readonly, copy) NSString *localizedName;
@property (nonatomic, readonly, strong) UIImage *icon;
@end

@interface LSApplicationWorkspace : NSObject
+ (instancetype)defaultWorkspace;
- (NSArray *)allInstalledApplications;
@end

@interface SBApplicationController : NSObject
+ (instancetype)sharedInstance;
- (id)applicationWithBundleIdentifier:(NSString *)bid;
@end

@interface SBApplication : NSObject
@property (nonatomic, readonly, copy) NSString *displayName;
@end

@interface SBIconModel : NSObject
+ (instancetype)sharedInstance;
- (id)applicationIconForBundleIdentifier:(NSString *)bid;
- (id)iconForDisplayIdentifier:(NSString *)did;
@end

@interface SBIconController : NSObject
+ (instancetype)sharedInstance;
@property (nonatomic, readonly, strong) SBIconModel *model;
@end

// declare loose so guards can probe
@interface SBIconThing : NSObject
- (UIImage *)generateIconImage:(NSUInteger)format;
@property (nonatomic, readonly, strong) UIImage *iconImage;
@end

static const char *QGTag = "qg_gestures_attached";

// v0.3.39: probes are compiled in (QG_DEBUG=1 in CI) but SILENT by default.
// A single atomic flag, flipped from config.json's "debugProbe", gates every
// QGProbe/QGLog call — no runtime cost and no UDP/NSLog noise in normal use,
// while the full 150+ probe instrumentation stays available on demand.
#ifdef QG_DEBUG
static int g_qgProbeOn = 0;
static inline BOOL QGProbeEnabled(void) { return __atomic_load_n(&g_qgProbeOn, __ATOMIC_RELAXED) != 0; }
static inline void QGProbeSetEnabled(BOOL on) { __atomic_store_n(&g_qgProbeOn, on ? 1 : 0, __ATOMIC_RELAXED); }
#else
#define QGProbeEnabled() 0
#define QGProbeSetEnabled(on) do {} while (0)
#endif

#define QGLog(fmt, ...) do { if (QGProbeEnabled()) NSLog(@"[QuickGesture] " fmt, ##__VA_ARGS__); } while (0)

#ifdef QG_DEBUG
#include <arpa/inet.h>
#include <netinet/in.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>
static inline void QGUdpLog(const char *msg) {
    int fd = socket(AF_INET, SOCK_DGRAM, 0);
    if (fd < 0) return;
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(8899);
    addr.sin_addr.s_addr = inet_addr("10.8.8.5");
    char buf[576];
    struct timeval tv;
    gettimeofday(&tv, NULL);
    snprintf(buf, sizeof(buf), "[%ld.%03d] %s", (long)tv.tv_sec, (int)(tv.tv_usec / 1000), msg);
    sendto(fd, buf, strlen(buf), 0, (struct sockaddr *)&addr, sizeof(addr));
    close(fd);
}
#define QGProbe(fmt, ...) do { \
    if (QGProbeEnabled()) { \
        char _qg_buf[512]; \
        snprintf(_qg_buf, sizeof(_qg_buf), "qg-%s(%d): " fmt "\n", getprogname() ?: "proc", getpid(), ##__VA_ARGS__); \
        QGUdpLog(_qg_buf); \
    } \
} while (0)
#else
#define QGProbe(fmt, ...) do {} while (0)
#endif

#pragma mark - System action catalog (v0.3.41, mirrors QGCompat.h)

// value -> @[display name, SF Symbol] (the prefs-side catalog uses dictionaries)
static NSArray *QGSystemActionTuple(NSString *value) {
    static NSDictionary *map;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        map = @{
            @"vpn":             @[@"开关 VPN",     @"network"],
            @"orientation":    @[@"切换方向锁定", @"lock.rotation"],
            @"screenshot":     @[@"截屏",         @"camera.viewfinder"],
            @"screenshotCopy": @[@"截屏并复制",   @"doc.on.clipboard"],
            @"lockScreen":     @[@"锁屏",         @"lock.fill"],
            @"controlCenter":  @[@"打开控制中心", @"slider.horizontal.3"],
            @"notificationCenter": @[@"打开通知中心", @"bell.badge.fill"],
            @"flashlight":     @[@"开关手电筒",   @"flashlight.on.fill"],
            @"mute":           @[@"切换铃声/静音", @"bell.slash.fill"],
            @"screenRecord":   @[@"开关录屏",     @"record.circle"],
        };
    });
    return map[value];
}
static NSString *QGSystemActionName(NSString *value) {
    NSArray *a = QGSystemActionTuple(value);
    return a.count ? a[0] : nil;
}
static NSString *QGSystemActionSymbol(NSString *value) {
    NSArray *a = QGSystemActionTuple(value);
    return a.count > 1 ? a[1] : nil;
}

#pragma mark - Action model

@interface QGAction : NSObject
@property (nonatomic, copy) NSString *type;   // app / shortcut / url / camera / system
@property (nonatomic, copy) NSString *value;
@property (nonatomic, copy) NSString *title;  // custom display name (optional)
@property (nonatomic, copy) NSString *icon;   // custom SF Symbol name (optional)
+ (instancetype)fromDict:(NSDictionary *)d;
- (NSDictionary *)toDict;
- (NSString *)displayName;
@end

@implementation QGAction
+ (instancetype)fromDict:(NSDictionary *)d {
    if (!d) return nil;
    QGAction *a = [QGAction new];
    a.type = d[@"type"] ?: @"app";
    a.value = d[@"value"];
    // v0.3.44: "打开多任务" removed — silently drop it from old configs so
    // no dead button remains in the panel (all callers nil-check fromDict).
    if ([a.type isEqualToString:@"system"] && [a.value isEqualToString:@"appSwitcher"]) return nil;
    a.title = d[@"title"];
    a.icon = d[@"icon"];
    return a;
}
- (NSDictionary *)toDict {
    return @{@"type": self.type ?: @"", @"value": self.value ?: @"", @"title": self.title ?: @"", @"icon": self.icon ?: @""};
}
- (NSString *)displayName {
    if (self.title.length) return self.title;
    if ([self.type isEqualToString:@"system"]) return QGSystemActionName(self.value) ?: @"系统动作";
    if ([self.type isEqualToString:@"camera"]) {
        return (@{@"photo": @"拍照", @"video": @"录像", @"audio": @"录音",
                  @"switch": @"切换镜头", @"toggle": @"开关相机"}[self.value]) ?: @"隐私相机";
    }
    if ([self.type isEqualToString:@"app"]) {
        Class c = objc_getClass("SBApplicationController");
        if (c && [c respondsToSelector:@selector(sharedInstance)]) {
            id app = [[(id)c sharedInstance] applicationWithBundleIdentifier:self.value];
            if (app && [app respondsToSelector:@selector(displayName)]) return [(SBApplication *)app displayName] ?: self.value;
        }
    }
    return self.value ?: @"?";
}
@end

#pragma mark - Config

@interface QGConfig : NSObject
@property (nonatomic, strong) NSDictionary *root; // raw config dict
+ (instancetype)shared;
- (void)reload;
- (void)parseConfigJson:(NSString *)json;
- (void)ensureFresh;
- (NSArray<QGAction *> *)actionsForKey:(NSString *)key;       // dockUp/dockLeft/dockRight
- (BOOL)gestureEnabledForKey:(NSString *)key;                  // v0.3.30 per-gesture switch (root[key].enabled)
- (BOOL)masterEnabled;
- (NSArray<NSDictionary *> *)segmentsForCorner:(NSString *)key; // cornerLeft/cornerRight -> [{percent, actions}]
@end

static NSString * const kPrefsBundleID = @"com.quickgesture.tweak";
static NSString * const kDarwinName = @"com.quickgesture.tweak/prefschanged";

// v0.3.39: signature of every "app" action in the config (both plain action
// arrays and corner segments). Only a CHANGE here warrants another icon prewarm;
// the old reload() scheduled a 5s prewarm on every single save/slider drag.
static NSString *QGConfigAppSignature(NSDictionary *root) {
    NSMutableSet *bids = [NSMutableSet set];
    void (^collect)(id) = ^(id arr) {
        if (![arr isKindOfClass:[NSArray class]]) return;
        for (id a in (NSArray *)arr) {
            if (![a isKindOfClass:[NSDictionary class]]) continue;
            if (![a[@"type"] isEqualToString:@"app"]) continue;
            NSString *bid = a[@"value"];
            if ([bid isKindOfClass:[NSString class]] && bid.length) [bids addObject:bid];
        }
    };
    for (NSString *k in root) {
        id d = root[k];
        if (![d isKindOfClass:[NSDictionary class]]) continue;
        collect(d[@"actions"]);
        id segs = d[@"segments"];
        if ([segs isKindOfClass:[NSArray class]]) {
            for (id s in (NSArray *)segs) {
                if ([s isKindOfClass:[NSDictionary class]]) collect(s[@"actions"]);
            }
        }
    }
    NSArray *sorted = [[bids allObjects] sortedArrayUsingSelector:@selector(compare:)];
    return [sorted componentsJoinedByString:@"|"] ?: @"";
}

@implementation QGConfig {
    NSString *_lastRawJson;
}
+ (instancetype)shared {
    static QGConfig *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [QGConfig new]; [s reload]; });
    return s;
}
static id g_wsTemplateSettings;
// springboard's main SBWindowScene — feeds SBActivationSettings setWindowScene:
static id QGMainSpringboardScene(void) {
    Class swc = objc_getClass("SBWindowScene");
    if (!swc) return nil;
    @try {
        id ui = [UIApplication sharedApplication];
        if (!ui || ![ui respondsToSelector:@selector(connectedScenes)]) return nil;
        for (id scene in [(UIApplication *)ui connectedScenes]) {
            if ([scene isKindOfClass:swc]) return scene;
        }
    } @catch (NSException *e) {
        QGProbe("scene probe exception: %s", e.name.UTF8String);
    }
    return nil;
}
static void QGPrewarmIcons(NSDictionary *root); // defined after QGExecutor
static void QGScanLaunchAPIs(void); // defined after QGExecutor

static void QGZoneDebugRefresh(void); // defined near %ctor (v0.3.35)
static void QGConfigReloaded(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    QGProbe("darwin prefschanged received");
    dispatch_async(dispatch_get_main_queue(), ^{
        [[QGConfig shared] reload];
        QGZoneDebugRefresh();
        // v0.3.38: second pass after the atomic config.json write settles, so
        // a notification racing ahead of the file can never leave the overlay
        // hidden or drawn with stale zone parameters.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [[QGConfig shared] reload];
            QGZoneDebugRefresh();
        });
    });
}

- (instancetype)init {
    self = [super init];
    if (self) {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), (__bridge void *)self,
            QGConfigReloaded, (__bridge CFStringRef)kDarwinName, NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    }
    return self;
}
- (void)reload {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kPrefsBundleID);
    // v0.3.2: CFPreferences went permanently nil in SpringBoard after boot —
    // prefer the direct plist read everywhere
    NSString *json = [self readConfigFromFile];
    if (!json.length) {
        json = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("config"), (__bridge CFStringRef)kPrefsBundleID));
    }
    [self parseConfigJson:json];
    QGLog(@"config reloaded: %@", self.root);
    // v0.1.4: prewarm the in-memory icon cache for every configured app so the
    // panel opens with all icons already in place (no visible pop-in)
    // v0.1.6: delay 5s — off-main UIImage reads during early boot crashed
    // SpringBoard (+[UIScreen mainScreen] threw inside imageWithContentsOfFile)
    // v0.3.39: only when the set of configured app actions actually changed.
    // Every save (including a slider drag) used to schedule another 5s prewarm.
    static NSString *lastSig = nil;
    static double lastPrewarmAt = -999.0;
    NSString *sig = QGConfigAppSignature(self.root);
    double now = CACurrentMediaTime();
    if (![sig isEqualToString:lastSig ?: @""] || now - lastPrewarmAt > 60.0) {
        lastSig = [sig copy];
        lastPrewarmAt = now;
        NSDictionary *snapshot = self.root;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
            QGPrewarmIcons(snapshot);
        });
    }
}
- (void)parseConfigJson:(NSString *)json {
    _lastRawJson = json ?: @"";
    NSDictionary *dict = nil;
    if (json.length) {
        NSData *data = [(NSString *)json dataUsingEncoding:NSUTF8StringEncoding];
        id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if ([obj isKindOfClass:[NSDictionary class]]) dict = obj;
    }
    // v0.3.39: keep the runtime probe switch in sync with the freshly parsed
    // config (reload runs on the darwin notification, so a toggle is instant).
    QGProbeSetEnabled([dict[@"debugProbe"] boolValue]);
    if (dict) self.root = dict;
    if (!self.root) self.root = @{};
}
// v0.3.0: probes showed "plist changed, reparsing" firing on EVERY dispatch —
// [nil isEqualToString:] returns NO, so a nil CFPreferences read (cfprefsd
// hiccup on the gesture thread) permanently poisoned the compare AND skipped
// the parse (root froze at boot value until respring — the user's "config
// needs a respring" bug).
// v0.3.2: v0.3.1 probes proved the nil read is PERMANENT (every dispatch) —
// cfprefsd no longer serves our domain inside SpringBoard after the ctor read
// (jbroot domain mismatch suspected). Bypass cfprefsd entirely: read the
// preference PLIST file directly — the prefs process flushes it in save().
- (NSString *)readConfigFromFile {
    // v0.3.3: the prefs process writes a plain JSON copy on every save (see
    // QGPrefsConfig save) — prefer it over CFPreferences, which reads nil
    NSData *d = [NSData dataWithContentsOfFile:@"/var/mobile/Library/QuickGesture/config.json"];
    if (d.length) {
        id root = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
        if ([root isKindOfClass:[NSDictionary class]]) {
            NSData *re = [NSJSONSerialization dataWithJSONObject:root options:0 error:nil];
            if (re) return [[NSString alloc] initWithData:re encoding:NSUTF8StringEncoding];
        }
    }
    // fall back to the preference plists (ctor-time CFPreferences may still work)
    static NSString *cachedPath = nil;
    NSArray *bases = cachedPath ? @[cachedPath] : @[@"/var/mobile/Library/Preferences/com.quickgesture.tweak.plist",
                                                    @"/rootfs/private/var/mobile/Library/Preferences/com.quickgesture.tweak.plist",
                                                    @"/var/jb/var/mobile/Library/Preferences/com.quickgesture.tweak.plist"];
    for (NSString *p in bases) {
        NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:p];
        NSString *json = [dict objectForKey:@"config"];
        if (json.length) { cachedPath = p; return json; }
    }
    return nil;
}
- (void)ensureFresh {
    // v0.3.39: accessed from every config getter (masterEnabled,
    // gestureEnabledForKey:, actionsForKey:, segmentsForCorner:) — up to 5 calls
    // per touch. Each one used to read config.json, parse it, RESERIALIZE it,
    // then parse again in parseConfigJson. Throttle to 4Hz; `reload` on the
    // darwin notification remains the immediate, authoritative refresh path.
    static double lastCheck = -999.0;
    double now = CACurrentMediaTime();
    if (now - lastCheck < 0.25) return;
    lastCheck = now;

    NSString *json = [self readConfigFromFile];
    if (!json.length) {
        static double lastNilProbe = -999.0;
        if (now - lastNilProbe > 5.0) {
            lastNilProbe = now;
            QGProbe("config ensureFresh: no plist/config read, keep current root");
        }
        return;
    }
    BOOL changed = ![json isEqualToString:_lastRawJson ?: @""];
    if (!changed) return; // v0.3.39: no reparse when the bytes are identical
    QGProbe("config ensureFresh: changed len=%lu, reparsing", (unsigned long)json.length);
    [self parseConfigJson:json];
    // v0.3.38: whenever the config actually changed AND the overlay should be
    // on, redraw it. This keeps the red zones / yellow threshold lines in sync
    // with slider edits even if a darwin notification was missed, and self-heals
    // the overlay after a notification that raced ahead of config.json.
    static int lastZoneDebugOn = -1;
    int on = [self.root[@"debugZone"] boolValue] ? 1 : 0;
    if (on != lastZoneDebugOn || on) {
        lastZoneDebugOn = on;
        dispatch_async(dispatch_get_main_queue(), ^{ QGZoneDebugRefresh(); });
    }
}
- (NSArray<QGAction *> *)actionsForKey:(NSString *)key {
    [self ensureFresh];
    id v = self.root[key];
    if (![v isKindOfClass:[NSDictionary class]]) return @[];
    id arr = v[@"actions"];
    if (![arr isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *d in arr) { QGAction *a = [QGAction fromDict:d]; if (a) [out addObject:a]; }
    return out;
}
// v0.3.13: master switch (prefs "启用"), default ON when unset
- (BOOL)masterEnabled {
    [self ensureFresh];
    id v = self.root[@"enabled"];
    return ![v isKindOfClass:[NSNumber class]] || [(NSNumber *)v boolValue];
}
// v0.3.30: per-gesture switch — root[key].enabled, default ON when unset
- (BOOL)gestureEnabledForKey:(NSString *)key {
    [self ensureFresh];
    id v = self.root[key];
    if (![v isKindOfClass:[NSDictionary class]]) return YES;
    id en = v[@"enabled"];
    return ![en isKindOfClass:[NSNumber class]] || [(NSNumber *)en boolValue];
}
- (NSArray<NSDictionary *> *)segmentsForCorner:(NSString *)key {
    [self ensureFresh];
    id v = self.root[key];
    if (![v isKindOfClass:[NSDictionary class]]) return @[];
    id segs = v[@"segments"];
    if (![segs isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *s in segs) {
        if (![s isKindOfClass:[NSDictionary class]]) continue;
        if (![s[@"percent"] isKindOfClass:[NSNumber class]]) continue;
        [out addObject:s];
    }
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [b[@"percent"] compare:a[@"percent"]]; // desc
    }];
    return out;
}
@end

#pragma mark - Executor

// one-shot: dump URL-opening related methods to find a working openURL path
static void QGDumpURLOpeners(void) {
    if (!QGProbeEnabled()) return; // v0.3.39: diagnostics obey the probe switch
    static BOOL done = NO;
    if (done) return;
    done = YES;
    for (NSString *cn in @[@"LSApplicationWorkspace", @"SBMainWorkspace", @"UIApplication", @"LAFoundation?", @"SBUIController"]) {
        Class c = NSClassFromString(cn);
        if (!c) { QGProbe("urlDump %s NO", cn.UTF8String); continue; }
        unsigned int n = 0;
        Method *ms = class_copyMethodList(c, &n);
        unsigned int shown = 0;
        for (unsigned int i = 0; i < n && shown < 20; i++) {
            const char *nm = sel_getName(method_getName(ms[i]));
            if (strcasestr(nm, "penURL") || strcasestr(nm, "penurl") ||
                (strcasestr(nm, "pen") && strcasestr(nm, "RL"))) {
                QGProbe("urlDump[%s]: %s", cn.UTF8String, nm);
                shown++;
            }
        }
        free(ms);
    }
}

// v0.3.32: removed QGDumpHomeClasses — legacy one-shot diagnostic that walked
// 10 system gesture classes on the main thread during the first corner touch.

@interface QGExecutor : NSObject
+ (void)executeAction:(QGAction *)action;
+ (void)runSystemAction:(NSString *)value;
+ (void)qg_sysScreenshot;
+ (void)qg_sysCopyScreenshot;
+ (UIImage *)qg_sysRenderScreen;
+ (void)qg_sysToggleVPN;
+ (void)qg_sysVPNFallback;
+ (void)qg_sysVPNApply:(id)mgr connect:(BOOL)connect;
+ (void)qg_sysVPNSetEnabled:(id)mgr on:(BOOL)on then:(void (^)(BOOL ok))then;
+ (void)qg_sysToggleOrientationLock;
+ (void)qg_sysToggleMute;
+ (void)qg_sysToggleScreenRecording;
+ (void)qg_sysLockScreen;
+ (void)qg_sysControlCenter;
+ (void)qg_sysNotificationCenter;
+ (void)qg_sysFlashlight;
+ (void)openURL:(NSString *)urlString;
+ (void)launchApp:(NSString *)bundleID;
+ (void)launchAppViaFBS:(NSString *)bundleID;
+ (UIImage *)iconForAction:(QGAction *)action;
+ (UIImage *)memIconForKey:(NSString *)key;
+ (void)storeIcon:(UIImage *)img forKey:(NSString *)key;
@end

#pragma mark - System action helpers (v0.3.41)

// Resolved purely at runtime: no private headers, no hard framework link.
static id QGSysInstance(const char *name) {
    Class c = objc_getClass(name);
    if (!c) return nil;
    // v0.3.44: several SpringBoard controllers do not use sharedInstance
    // (SBUserAgent / SBBacklightController use their own named singletons).
    NSArray *sels = @[@"sharedInstance", @"sharedManager", @"sharedBacklightController",
                      @"sharedUserAgent", @"sharedController", @"defaultController"];
    @try {
        for (NSString *n in sels) {
            SEL s = NSSelectorFromString(n);
            if ([c respondsToSelector:s]) return ((id (*)(id, SEL))objc_msgSend)(c, s);
        }
    } @catch (__unused NSException *e) {}
    return nil;
}
static SEL QGSysFirstSel(id obj, NSArray<NSString *> *names) {
    for (NSString *n in names) {
        SEL s = NSSelectorFromString(n);
        if (s && [obj respondsToSelector:s]) return s;
    }
    return NULL;
}
// Only called when the probe switch is on. Include the type encoding so a
// device-specific private API can be called with the correct signature.
static void QGSysDump(id obj, const char *label) {
    if (!obj || !QGProbeEnabled()) return;
    QGProbe("sys %s class=%s", label, object_getClassName(obj));
    unsigned int n = 0;
    Method *ms = class_copyMethodList(object_getClass(obj), &n);
    int shown = 0;
    for (unsigned int i = 0; i < n && shown < 60; i++) {
        const char *nm = sel_getName(method_getName(ms[i]));
        if (!nm) continue;
        if (!(strcasestr(nm, "lock") || strcasestr(nm, "rient") || strcasestr(nm, "creen") ||
              strcasestr(nm, "ecord") || strcasestr(nm, "unnel") || strcasestr(nm, "resent") ||
              strcasestr(nm, "witcher") || strcasestr(nm, "nter") || strcasestr(nm, "lash") ||
              strcasestr(nm, "ute") || strcasestr(nm, "nabled") || strcasestr(nm, "ome") ||
              strcasestr(nm, "eferen") || strcasestr(nm, "hared") || strcasestr(nm, "urrent"))) continue;
        QGProbe("sys %s method: %s enc=%s", label, nm, method_getTypeEncoding(ms[i]) ?: "?");
        shown++;
    }
    free(ms);
}
// Enumerate loaded classes whose name contains a keyword (probe-gated, called
// once per diagnostic action) so device-specific private classes are visible.
static void QGSysDumpClasses(const char *needle) {
    if (!QGProbeEnabled() || !needle) return;
    unsigned int n = objc_getClassList(NULL, 0);
    if (!n || n > 100000) return;
    Class *cs = (Class *)malloc(sizeof(Class) * n);
    if (!cs) return;
    n = (unsigned int)objc_getClassList(cs, (int)n);
    int shown = 0;
    for (unsigned int i = 0; i < n && shown < 40; i++) {
        const char *nm = class_getName(cs[i]);
        if (nm && strcasestr(nm, needle)) {
            QGProbe("sys class: %s", nm);
            shown++;
        }
    }
    free(cs);
}
// Read an integer-ish value through KVC (NEVPNConnection.status, isEnabled, ...)
static long long QGSysInt(id obj, NSString *key, long long fallback) {
    if (!obj || !key) return fallback;
    @try {
        id v = [obj valueForKey:key];
        if ([v respondsToSelector:@selector(longLongValue)]) return [v longLongValue];
    } @catch (__unused NSException *e) {}
    return fallback;
}
// Read a BOOL through one of several getter names, adapting to the return type.
static BOOL QGSysGetBool(id obj, NSArray<NSString *> *names, BOOL *outVal) {
    for (NSString *n in names) {
        SEL s = NSSelectorFromString(n);
        if (!obj || ![obj respondsToSelector:s]) continue;
        const char *ret = [obj methodSignatureForSelector:s].methodReturnType;
        if (!ret) continue;
        while (*ret && strchr("rnNoORV", *ret)) ret++;
        @try {
            if (*ret == '@') {
                id v = ((id (*)(id, SEL))objc_msgSend)(obj, s);
                *outVal = [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : (v != nil);
            } else if (*ret == 'B' || *ret == 'c' || *ret == 'C' || *ret == 'i' || *ret == 'q' || *ret == 'l' || *ret == 's') {
                *outVal = ((BOOL (*)(id, SEL))objc_msgSend)(obj, s) != 0;
            } else continue;
            QGProbe("sys get %s -> %d (ret %s)", n.UTF8String, (int)*outVal, ret);
            return YES;
        } @catch (__unused NSException *e) { QGProbe("sys get %s threw", n.UTF8String); }
    }
    return NO;
}
// Fire the first available selector, adapting to 0/1/2 arguments by signature.
// arg1 is passed as a 64-bit integer (covers BOOL/NSInteger/enum params).
static BOOL QGSysFire(id obj, NSArray<NSString *> *cands, long long arg1) {
    if (!obj) return NO;
    for (NSString *n in cands) {
        SEL s = NSSelectorFromString(n);
        if (![obj respondsToSelector:s]) continue;
        NSMethodSignature *sig = [obj methodSignatureForSelector:s];
        NSUInteger argc = sig.numberOfArguments;
        if (argc < 2 || argc > 4) continue;
        @try {
            if (argc == 2) ((void (*)(id, SEL))objc_msgSend)(obj, s);
            else if (argc == 3) ((void (*)(id, SEL, long long))objc_msgSend)(obj, s, arg1);
            else ((void (*)(id, SEL, long long, id))objc_msgSend)(obj, s, arg1, nil);
            QGProbe("sys fired %s argc=%lu", n.UTF8String, (unsigned long)argc);
            return YES;
        } @catch (NSException *e) {
            QGProbe("sys %s threw %s", n.UTF8String, e.name.UTF8String ?: "?");
        }
    }
    return NO;
}
// Start the CURRENT VPN configuration's tunnel. Never hard-codes an IMP: the
// selector + argument count come from the runtime signature.
static BOOL QGSysStartTunnel(id conn) {
    if (!conn) return NO;
    NSArray *names = @[@"startVPNTunnelWithOptions:andReturnError:",
                       @"startVPNTunnelAndReturnError:", @"startVPNTunnel",
                       @"startTunnelWithOptions:andReturnError:", @"startTunnel"];
    for (NSString *n in names) {
        SEL s = NSSelectorFromString(n);
        if (![conn respondsToSelector:s]) continue;
        NSUInteger argc = [conn methodSignatureForSelector:s].numberOfArguments;
        @try {
            if (argc == 4) ((BOOL (*)(id, SEL, id, NSError **))objc_msgSend)(conn, s, @{}, NULL);
            else if (argc == 3) ((BOOL (*)(id, SEL, NSError **))objc_msgSend)(conn, s, NULL);
            else if (argc == 2) ((BOOL (*)(id, SEL))objc_msgSend)(conn, s);
            else continue;
            QGProbe("sys vpn start fired %s argc=%lu", n.UTF8String, (unsigned long)argc);
            return YES;
        } @catch (__unused NSException *e) { QGProbe("sys vpn start %s threw", n.UTF8String); }
    }
    return NO;
}

// ReplayKit fallback with a handler so the actual error reaches the UDP log;
// system-wide recording lives in SpringBoard private classes on iOS 17, so
// those are tried first.
static BOOL QGSysReplayKitToggle(id rec, BOOL start) {
    if (!rec) return NO;
    SEL s = start ? sel_registerName("startRecordingWithHandler:") : sel_registerName("stopRecordingWithHandler:");
    if (![rec respondsToSelector:s]) return NO;
    @try {
        // Strong locals -> ARC copies the blocks to the heap before the async
        // completion handlers fire (objc_msgSend's parameter is typed `id`).
        if (start) {
            void (^handler)(NSError *) = ^(NSError *err) {
                QGProbe("sys record replaykit start err=%s", err ? [err.localizedDescription UTF8String] : "nil");
            };
            ((void (*)(id, SEL, id))objc_msgSend)(rec, s, handler);
        } else {
            void (^handler)(id, NSError *) = ^(id preview, NSError *err) {
                QGProbe("sys record replaykit stop err=%s preview=%s",
                        err ? [err.localizedDescription UTF8String] : "nil",
                        preview ? object_getClassName(preview) : "nil");
            };
            ((void (*)(id, SEL, id))objc_msgSend)(rec, s, handler);
        }
        QGProbe("sys record replaykit %s fired", start ? "start" : "stop");
        return YES;
    } @catch (NSException *e) {
        QGProbe("sys record replaykit threw %s", e.name.UTF8String ?: "?");
    }
    return NO;
}

// v0.3.43: signature-driven invoker. QGSysFire assumed every private API took
// 0/1/2 integer arguments, so iOS 17 selectors such as
// -lockUIFromSource:withOptions:completion: were silently skipped. NSInvocation
// adapts arguments to the real encoding, letting one candidate list cover many
// device-specific signatures. Returns nil if unavailable/threw, otherwise the
// return value (NSNumber for scalars, object for id) or @YES for void.
static id QGSysInvoke(id obj, NSString *name, NSArray *args) {
    if (!obj || !name.length) return nil;
    SEL s = NSSelectorFromString(name);
    if (![obj respondsToSelector:s]) return nil;
    NSMethodSignature *sig = nil;
    @try { sig = [obj methodSignatureForSelector:s]; } @catch (__unused NSException *e) { return nil; }
    if (!sig) return nil;
    NSUInteger argc = sig.numberOfArguments;
    if (argc < 2 || argc > 8) return nil;
    NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
    if (!inv) return nil;
    inv.selector = s;
    for (NSUInteger i = 2; i < argc; i++) {
        const char *t = [sig getArgumentTypeAtIndex:i];
        while (t && *t && strchr("rnNoORV", *t)) t++;
        if (!t || !*t) return nil;
        id a = (i - 2 < args.count) ? args[i - 2] : nil;
        if ([a isKindOfClass:[NSNull class]]) a = nil;
        @try {
            if (*t == '@' || *t == '#') {
                // @? is a block: never let an NSNumber/nil-mismatched argument
                // be passed as a handler (SpringBoard would call garbage).
                Class blkCls = NSClassFromString(@"NSBlock");
                if (*t == '@' && t[1] == '?' && a && blkCls && ![a isKindOfClass:blkCls]) a = nil;
                id __unsafe_unretained v = a;
                [inv setArgument:&v atIndex:i];
            } else if (*t == '*' || *t == '^' || *t == ':') {
                void *p = NULL;
                [inv setArgument:&p atIndex:i];
            } else if (*t == 'f') {
                float v = [a respondsToSelector:@selector(floatValue)] ? [a floatValue] : 0.f;
                [inv setArgument:&v atIndex:i];
            } else if (*t == 'd') {
                double v = [a respondsToSelector:@selector(doubleValue)] ? [a doubleValue] : 0.0;
                [inv setArgument:&v atIndex:i];
            } else {
                long long ll = [a respondsToSelector:@selector(longLongValue)] ? [a longLongValue] : 0;
                switch (*t) {
                    case 'B': { BOOL v = (BOOL)ll; [inv setArgument:&v atIndex:i]; break; }
                    case 'c': case 'C': { char v = (char)ll; [inv setArgument:&v atIndex:i]; break; }
                    case 's': case 'S': { short v = (short)ll; [inv setArgument:&v atIndex:i]; break; }
                    case 'i': case 'I': { int v = (int)ll; [inv setArgument:&v atIndex:i]; break; }
                    case 'l': case 'L': { long v = (long)ll; [inv setArgument:&v atIndex:i]; break; }
                    case 'q': case 'Q': default: { long long v = ll; [inv setArgument:&v atIndex:i]; break; }
                }
            }
        } @catch (NSException *e) {
            QGProbe("sys invoke arg %lu of %s threw", (unsigned long)i, name.UTF8String);
            return nil;
        }
    }
    @try {
        [inv retainArguments];
        [inv invokeWithTarget:obj];
    } @catch (NSException *e) {
        QGProbe("sys invoke %s threw %s", name.UTF8String, e.name.UTF8String ?: "?");
        return nil;
    }
    const char *r = sig.methodReturnType;
    while (r && *r && strchr("rnNoORV", *r)) r++;
    if (!r || *r == 'v') return @YES;
    if (*r == '@' || *r == '#') {
        id __unsafe_unretained v = nil;
        [inv getReturnValue:&v];
        return v ?: @YES;
    }
    if (*r == 'f') { float f = 0; [inv getReturnValue:&f]; return @(f); }
    if (*r == 'd') { double d = 0; [inv getReturnValue:&d]; return @(d); }
    long long sv = 0;
    [inv getReturnValue:&sv];
    return @(sv);
}
// Fire the first selector that actually exists; report which one for the log.
static NSString *QGSysTry(id obj, NSArray<NSString *> *names, NSArray *args, const char *label) {
    for (NSString *n in names) {
        id r = QGSysInvoke(obj, n, args);
        if (!r) continue;
        QGProbe("sys %s fired %s ret=%s", label, n.UTF8String,
                [[r description] UTF8String] ?: "?");
        return n;
    }
    return nil;
}
// Full method list for a class, used only when every candidate failed so the
// next UDP log contains the exact iOS 17 selector names.
static void QGSysDumpAll(id obj, const char *label, int limit) {
    if (!obj || !QGProbeEnabled()) return;
    unsigned int n = 0;
    Method *ms = class_copyMethodList(object_getClass(obj), &n);
    for (unsigned int i = 0; i < n && (int)i < limit; i++) {
        const char *nm = sel_getName(method_getName(ms[i]));
        if (nm) QGProbe("sys %s ALL method: %s enc=%s", label, nm,
                       method_getTypeEncoding(ms[i]) ?: "?");
    }
    free(ms);
}

#pragma mark - Ringer switch / power-button helpers (v0.3.45)

// Ding (iOS 13-16.5) proved SBRingerControl has NO +sharedInstance on iOS 16+:
// SpringBoard owns the one instance created by -initWithBannerManager:soundController:.
// %hook below caches it; SBVolumeControl's ringerControl ivar is the backup.
static id g_qgRingerControl = nil;
static void QGSetRingerControl(id c) {
    if (c) { g_qgRingerControl = c; QGProbe("sys mute cached SBRingerControl"); }
}
static id QGRingerControl(void) {
    if (g_qgRingerControl) return g_qgRingerControl;
    id vol = QGSysInstance("SBVolumeControl");
    if (!vol) {
        Class c = objc_getClass("SBVolumeControl");
        if (c && [c respondsToSelector:NSSelectorFromString(@"sharedVolumeControl")])
            vol = ((id (*)(id, SEL))objc_msgSend)(c, NSSelectorFromString(@"sharedVolumeControl"));
    }
    @try {
        id r = [vol valueForKey:@"ringerControl"];
        if (r) { g_qgRingerControl = r; QGProbe("sys mute found via SBVolumeControl"); }
    } @catch (__unused NSException *e) {}
    return g_qgRingerControl;
}
// Read the actual silent-switch state: instance getter first, then the Darwin
// notification state (1 = silent, 0 = ring on the iOS 17 builds we probed).
static BOOL QGRingerMuted(BOOL *outVal) {
    id rc = QGRingerControl();
    if (QGSysGetBool(rc, @[@"isRingerMuted", @"_accessibilityIsRingerMuted", @"ringerMuted"], outVal))
        return YES;
    int token = 0;
    uint64_t state = 0;
    if (notify_register_check("com.apple.springboard.ringerstate", &token) == 0 &&
        notify_get_state(token, &state) == 0) {
        notify_cancel(token);
        *outVal = (state != 0);
        QGProbe("sys mute darwin state=%llu -> muted=%d", state, (int)*outVal);
        return YES;
    }
    if (token) notify_cancel(token);
    return NO;
}
// Print only the methods whose selector contains a keyword, with encodings.
static void QGSysDumpMatching(id obj, const char *label, const char *needle, int limit) {
    if (!obj || !QGProbeEnabled() || !needle) return;
    unsigned int n = 0;
    Method *ms = class_copyMethodList(object_getClass(obj), &n);
    int shown = 0;
    for (unsigned int i = 0; i < n && shown < limit; i++) {
        const char *nm = sel_getName(method_getName(ms[i]));
        if (!nm || !strcasestr(nm, needle)) continue;
        QGProbe("sys %s match[%s]: %s enc=%s", label, needle, nm,
                method_getTypeEncoding(ms[i]) ?: "?");
        shown++;
    }
    free(ms);
    QGProbe("sys %s match[%s] count=%d", label, needle, shown);
}
// YES = display is on; NO = we simply cannot read the state.
static BOOL QGSysScreenOn(BOOL *outVal) {
    NSArray *getters = @[@"isScreenOn", @"screenIsOn", @"isDisplayOn"];
    id ua = QGSysInstance("SBUserAgent");
    if (QGSysGetBool(ua, getters, outVal)) return YES;
    id bc = QGSysInstance("SBBacklightController");
    if (QGSysGetBool(bc, getters, outVal)) return YES;
    return NO;
}

#pragma mark - VPN respring restore (v0.3.44)
// SpringBoard is killed without a reliable "about to respring" hook, so we
// cannot snapshot state at shutdown. Instead we persist the config that
// QuickGesture last CONNECTED (and clear it on an explicit disconnect), then
// at boot reconnect it if it is still enabled but no longer active.
static NSString *const kQGVPNStatePath = @"/var/mobile/Library/QuickGesture/vpn_state.txt";
static void QGVPNRemember(BOOL on, NSString *name) {
    @try {
        if (!on) {
            [[NSFileManager defaultManager] removeItemAtPath:kQGVPNStatePath error:nil];
            QGProbe("sys vpn restore marker cleared");
            return;
        }
        NSString *s = [NSString stringWithFormat:@"%@\n%lld\n", name ?: @"",
                       (long long)[[NSDate date] timeIntervalSince1970]];
        [[NSFileManager defaultManager] createDirectoryAtPath:[kQGVPNStatePath stringByDeletingLastPathComponent]
                              withIntermediateDirectories:YES attributes:nil error:nil];
        [s writeToFile:kQGVPNStatePath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        QGProbe("sys vpn restore marker set cfg=%s", [name UTF8String] ?: "?");
    } @catch (__unused NSException *e) {}
}
static void QGVPNRestoreIfNeeded(void) {
    NSString *s = [NSString stringWithContentsOfFile:kQGVPNStatePath
                                            encoding:NSUTF8StringEncoding error:nil];
    NSArray *lines = [s componentsSeparatedByString:@"\n"];
    NSString *name = lines.count ? lines[0] : nil;
    long long ts = lines.count > 1 ? [lines[1] longLongValue] : 0;
    long long now = (long long)[[NSDate date] timeIntervalSince1970];
    if (!name.length || ts <= 0 || now - ts > 900) {
        QGProbe("sys vpn restore skip marker=%s age=%lld", [name UTF8String] ?: "nil", now - ts);
        return;
    }
    dlopen("/System/Library/Frameworks/NetworkExtension.framework/NetworkExtension", RTLD_LAZY);
    Class tunnelCls = objc_getClass("NETunnelProviderManager");
    Class vpnCls = objc_getClass("NEVPNManager");
    SEL loadAll = sel_registerName("loadAllFromPreferencesWithCompletionHandler:");
    Class loadCls = (tunnelCls && [tunnelCls respondsToSelector:loadAll]) ? tunnelCls
                  : ((vpnCls && [vpnCls respondsToSelector:loadAll]) ? vpnCls : Nil);
    if (!loadCls) { QGProbe("sys vpn restore: loadAll unavailable"); return; }
    void (^restore)(NSArray *, NSError *) = ^(NSArray *list, NSError *err) {
        QGProbe("sys vpn restore loadAll count=%lu err=%s", (unsigned long)list.count,
                err ? [err.localizedDescription UTF8String] : "nil");
        for (id m in list) {
            NSString *n = nil;
            @try { n = [m valueForKey:@"localizedDescription"]; } @catch (__unused NSException *e) {}
            if (![n isEqualToString:name]) continue;
            BOOL en = NO;
            QGSysGetBool(m, @[@"isEnabled", @"enabled"], &en);
            id conn = nil;
            @try { conn = [m valueForKey:@"connection"]; } @catch (__unused NSException *e) {}
            long long st = QGSysInt(conn, @"status", 0);
            QGProbe("sys vpn restore target=%s enabled=%d status=%lld", [n UTF8String] ?: "?", (int)en, st);
            if (!en) { QGProbe("sys vpn restore skipped: config disabled in Settings"); QGVPNRemember(NO, nil); return; }
            if (st == 2 || st == 3 || st == 4) { QGProbe("sys vpn restore already active"); return; }
            if (QGSysStartTunnel(conn)) { QGProbe("sys vpn restore started tunnel"); return; }
            QGProbe("sys vpn restore: no start API, re-saving enabled config");
            QGSysInvoke(m, @"saveToPreferencesWithCompletionHandler:", @[[NSNull null]]);
            return;
        }
        QGProbe("sys vpn restore config not found");
    };
    @try {
        ((void (*)(id, SEL, id))objc_msgSend)((id)loadCls, loadAll, restore);
    } @catch (NSException *e) {
        QGProbe("sys vpn restore loadAll threw %s", e.name.UTF8String ?: "?");
    }
}

// prewarm the in-memory icon cache for every configured app (called from
// QGConfig reload, runs off-main) so the panel opens with icons in place
static void QGPrewarmIcons(NSDictionary *root) {
    NSMutableSet *bids = [NSMutableSet set];
    QGProbe("prewarm start");
    for (NSString *k in root) {
        id d = root[k];
        if (![d isKindOfClass:[NSDictionary class]]) continue;
        id arr = d[@"actions"];
        if (![arr isKindOfClass:[NSArray class]]) continue;
        for (id a in arr) {
            if (![a isKindOfClass:[NSDictionary class]]) continue;
            if (![a[@"type"] isEqualToString:@"app"]) continue;
            NSString *bid = a[@"value"];
            if ([bid isKindOfClass:[NSString class]] && bid.length) [bids addObject:bid];
        }
        // v0.1.7: corner gestures store actions inside segments[] — warm those too
        id segs = d[@"segments"];
        if (![segs isKindOfClass:[NSArray class]]) continue;
        for (id s in segs) {
            if (![s isKindOfClass:[NSDictionary class]]) continue;
            id sarr = s[@"actions"];
            if (![sarr isKindOfClass:[NSArray class]]) continue;
            for (id a in sarr) {
                if (![a isKindOfClass:[NSDictionary class]]) continue;
                if (![a[@"type"] isEqualToString:@"app"]) continue;
                NSString *bid = a[@"value"];
                if ([bid isKindOfClass:[NSString class]] && bid.length) [bids addObject:bid];
            }
        }
    }
    for (NSString *bid in bids) {
        if ([QGExecutor memIconForKey:bid]) continue;
        @try {
            QGAction *act = [QGAction fromDict:@{@"type": @"app", @"value": bid}];
            UIImage *img = [QGExecutor iconForAction:act];
            if (img) [QGExecutor storeIcon:img forKey:bid];
        } @catch (NSException *e) {
            QGProbe("prewarm exception %s: %s", bid.UTF8String, e.name.UTF8String);
        }
    }
    QGProbe("icon prewarm done for %lu bids", (unsigned long)bids.count);
}

// v0.2.0 runtime scan: find which class actually owns
// activateApplication:fromIcon:... (SBMainWorkspace instance does NOT respond)
static void QGScanLaunchAPIs(void) {
    // v0.3.39: two full objc_copyClassList scans at +4s/+30s used to run on
    // every boot even with probes off. Only do the work when logging is on.
    if (!QGProbeEnabled()) return;
    @try {
        SEL target = sel_registerName("activateApplication:fromIcon:location:activationSettings:actions:");
        unsigned int num = 0;
        Class *classes = objc_copyClassList(&num);
        int found = 0;
        for (unsigned int i = 0; i < num && found < 6; i++) {
            if (class_getInstanceMethod(classes[i], target)) {
                Method m = class_getInstanceMethod(classes[i], target);
                QGProbe("scan owner: %s enc=%s", class_getName(classes[i]), method_getTypeEncoding(m) ?: "?");
                found++;
            }
        }
        free(classes);
        // dump SBMainWorkspace selectors containing "ctivate" for reference
        Class ws = objc_getClass("SBMainWorkspace");
        if (ws) {
            unsigned int n = 0;
            Method *ms = class_copyMethodList(ws, &n);
            for (unsigned int i = 0; i < n && i < 500; i++) {
                const char *nm = sel_getName(method_getName(ms[i]));
                if (strstr(nm, "ctivate")) QGProbe("sbmw method: %s | %s", nm, method_getTypeEncoding(ms[i]) ?: "?");
            }
            free(ms);
        }
    } @catch (NSException *e) {
        QGProbe("scan exception: %s", e.name.UTF8String);
    }
}

static void QGHaptic(void); // defined below (corner dispatch section)

// v0.1.3 launch throttle — see launchApp:
static int g_fbsInFlight = 0;
static double g_lastFbsFireTime = -999.0;
// v0.3.39: stable lock object. The old code used @synchronized(QGLaunchLock())
// / @synchronized(g_pendingLaunchBid), i.e. locking on the variable being
// protected (nil initially → no lock at all, and the identity changed on
// every assignment). Keep every read/write of g_activeLaunch under this lock.
#define QGLaunchLock() ([QGExecutor class])

// v0.2.5 ScreenCore alignment: the sc-launch probe hook captures the location
// string and SBActivationSettings object ScreenCore actually passes; our Tier 0
// reuses them (probe logs show passing nils makes the call a silent no-op)
static id g_scTemplateSettings = nil;
// v0.3.7: verify a settings object actually carries a windowScene. There is
// NO windowScene getter on SBActivationSettings (v0.3.6 probes: every strategy
// was wrongly rejected) — check the description text instead; the observed
// good shape always prints "windowScene = <SBWindowScene ...>".
static BOOL QGSettingsHasScene(id s) {
    if (!s) return NO;
    @try {
        return [[s description] containsString:@"windowScene"];
    } @catch (NSException *e) {
        return NO;
    }
}
// v0.3.11: find the SBActivationSetting enum value for windowScene and PERSIST
// it — after one ScreenCore launch (ever) the value is on disk, so every future
// boot constructs settings fresh at the first gesture without needing an SC
// template (removes the once-per-boot FBS fallback)
static NSInteger g_wsSceneSettingIdx = -2; // -2 = not loaded from disk yet
static NSString * const kWsIdxPath = @"/var/mobile/Library/QuickGesture/activation_idx.txt";
static NSInteger QGLoadPersistedIdx(void) {
    if (g_wsSceneSettingIdx != -2) return g_wsSceneSettingIdx;
    g_wsSceneSettingIdx = -1;
    NSString *s = [NSString stringWithContentsOfFile:kWsIdxPath encoding:NSUTF8StringEncoding error:nil];
    if (s.length) {
        NSInteger v = s.integerValue;
        if (v > 0) g_wsSceneSettingIdx = v;
    }
    return g_wsSceneSettingIdx;
}
static NSInteger QGFindWindowSceneSettingIdx(void) {
    NSInteger cur = QGLoadPersistedIdx();
    if (cur >= 0) return cur;
    Class actCls = objc_getClass("SBActivationSettings");
    if (!actCls) return -1;
    id probe = g_scTemplateSettings ?: [[actCls alloc] init];
    if (!probe) return -1;
    SEL keyDesc = NSSelectorFromString(@"keyDescriptionForSetting:");
    SEL getObj = NSSelectorFromString(@"objectForActivationSetting:");
    Class swc = objc_getClass("SBWindowScene");
    if (![probe respondsToSelector:keyDesc] && ![probe respondsToSelector:getObj]) return -1;
    for (NSInteger n = 0; n < 128; n++) {
        @try {
            if ([probe respondsToSelector:keyDesc]) {
                id k = ((id (*)(id, SEL, long))objc_msgSend)(probe, keyDesc, n);
                if ([k isKindOfClass:[NSString class]] && [(NSString *)k isEqualToString:@"windowScene"]) {
                    g_wsSceneSettingIdx = n;
                    QGProbe("tier0 idx=%ld (seq key), persisted", (long)n);
                    [[NSString stringWithFormat:@"%ld", (long)n] writeToFile:kWsIdxPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
                    return n;
                }
            }
            if ([probe respondsToSelector:getObj]) {
                id v = ((id (*)(id, SEL, long))objc_msgSend)(probe, getObj, n);
                if (v && swc && [v isKindOfClass:swc]) {
                    g_wsSceneSettingIdx = n;
                    QGProbe("tier0 idx=%ld (seq obj), persisted", (long)n);
                    [[NSString stringWithFormat:@"%ld", (long)n] writeToFile:kWsIdxPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
                    return n;
                }
            }
        } @catch (NSException *e) { }
    }
    for (NSInteger b = 0; b < 62; b++) {
        long bv = 1L << b;
        @try {
            if ([probe respondsToSelector:keyDesc]) {
                id k = ((id (*)(id, SEL, long))objc_msgSend)(probe, keyDesc, bv);
                if ([k isKindOfClass:[NSString class]] && [(NSString *)k isEqualToString:@"windowScene"]) {
                    g_wsSceneSettingIdx = bv;
                    QGProbe("tier0 idx=1<<%ld (bit key), persisted", (long)b);
                    [[NSString stringWithFormat:@"%ld", (long)bv] writeToFile:kWsIdxPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
                    return bv;
                }
            }
        } @catch (NSException *e) { }
    }
    QGProbe("tier0 idx not found (seq 0..127 + bits 1<<0..62)");
    return -1;
}

// v0.1.4 in-memory icon cache — disk/iconsvc lookups happen once per app per
// respring; panel opens afterwards are synchronous memory hits (no pop-in)
static NSMutableDictionary<NSString *, UIImage *> *g_iconMemCache = nil;

@implementation QGExecutor
+ (UIImage *)memIconForKey:(NSString *)key {
    if (!key.length) return nil;
    @synchronized(g_iconMemCache) { return g_iconMemCache[key]; }
}
+ (void)storeIcon:(UIImage *)img forKey:(NSString *)key {
    if (!img || !key.length) return;
    @synchronized(g_iconMemCache) {
        if (!g_iconMemCache) g_iconMemCache = [NSMutableDictionary new];
        g_iconMemCache[key] = img;
    }
}
+ (void)executeAction:(QGAction *)action {
    if (!action) return;
    if ([action.type isEqualToString:@"app"] && !action.value.length) {
        QGProbe("exec skipped: app action has no bundleID configured");
        QGLog(@"exec skipped: empty bundleID");
        return;
    }
    QGProbe("exec type=%s value=%s", action.type.UTF8String ?: "?", action.value.UTF8String ?: "?");
    QGLog(@"execute: %@ value=%@", action.type, action.value);
    if ([action.type isEqualToString:@"app"]) {
        [self launchApp:action.value];
    } else if ([action.type isEqualToString:@"camera"]) {
        [self runYsxj:action.value];
    } else if ([action.type isEqualToString:@"system"]) {
        [self runSystemAction:action.value];
    } else {
        [self openURL:action.value];
    }
}
#pragma mark - System action execution (v0.3.41)

+ (void)runSystemAction:(NSString *)value {
    if (!value.length) return;
    QGProbe("sys action %s", value.UTF8String ?: "?");
    QGHaptic();
    if ([value isEqualToString:@"screenshot"]) [self qg_sysScreenshot];
    else if ([value isEqualToString:@"screenshotCopy"]) [self qg_sysCopyScreenshot];
    else if ([value isEqualToString:@"vpn"]) [self qg_sysToggleVPN];
    else if ([value isEqualToString:@"orientation"]) [self qg_sysToggleOrientationLock];
    else if ([value isEqualToString:@"lockScreen"]) [self qg_sysLockScreen];
    else if ([value isEqualToString:@"controlCenter"]) [self qg_sysControlCenter];
    else if ([value isEqualToString:@"notificationCenter"]) [self qg_sysNotificationCenter];
    else if ([value isEqualToString:@"flashlight"]) [self qg_sysFlashlight];
    else if ([value isEqualToString:@"mute"]) [self qg_sysToggleMute];
    else if ([value isEqualToString:@"screenRecord"]) [self qg_sysToggleScreenRecording];
    else QGProbe("sys unknown action %s", value.UTF8String ?: "?");
}

// Pure-UIKit screen render (clipboard screenshot + screenshot fallback).
// Gesture dispatch already runs on the main thread; rendering off-main is
// unsafe, so bail instead of dispatching into a possible deadlock.
+ (UIImage *)qg_sysRenderScreen {
    if (![NSThread isMainThread]) return nil;
    @try {
        UIScreen *s = [UIScreen mainScreen];
        UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
        fmt.scale = MIN(s.scale, 2.0);
        UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:s.bounds.size format:fmt];
        return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            (void)ctx;
            for (UIWindow *w in [UIApplication sharedApplication].windows) {
                if (w.hidden || w.alpha < 0.01) continue;
                [w drawViewHierarchyInRect:w.frame afterScreenUpdates:NO];
            }
        }];
    } @catch (__unused NSException *e) {
        QGProbe("sys render threw");
        return nil;
    }
}

+ (void)qg_sysScreenshot {
    UIApplication *app = [UIApplication sharedApplication];
    @try {
        // theapplewiki: SpringBoard itself owns -takeScreenshotAndEdit: since
        // iOS 11; -takeScreenshot is the hardware-button path.
        SEL s = QGSysFirstSel(app, @[@"takeScreenshotAndEdit:", @"takeScreenshot"]);
        if (s) {
            NSMethodSignature *sig = [app methodSignatureForSelector:s];
            if (sig.numberOfArguments == 3) ((void (*)(id, SEL, BOOL))objc_msgSend)(app, s, NO);
            else ((void (*)(id, SEL))objc_msgSend)(app, s);
            QGProbe("sys screenshot via SpringBoard %s", sel_getName(s));
            return;
        }
        id m = QGSysInstance("SBScreenshotManager");
        QGSysDump(m, "SBScreenshotManager");
        if (QGSysFire(m, @[@"saveScreenshots", @"takeScreenshot"], 0)) return;
    } @catch (__unused NSException *e) {
        QGProbe("sys screenshot threw");
    }
    UIImage *img = [self qg_sysRenderScreen];
    if (img) {
        UIImageWriteToSavedPhotosAlbum(img, nil, nil, NULL);
        QGProbe("sys screenshot fallback: saved rendered image");
    } else {
        QGProbe("sys screenshot ALL PATHS FAILED");
    }
}

+ (void)qg_sysCopyScreenshot {
    UIImage *img = [self qg_sysRenderScreen];
    if (!img) { QGProbe("sys copy: render failed"); return; }
    @try {
        [[UIPasteboard generalPasteboard] setImage:img];
        QGProbe("sys copy screenshot %.0fx%.0f", img.size.width, img.size.height);
        QGHaptic();
    } @catch (__unused NSException *e) {
        QGProbe("sys copy: pasteboard threw");
    }
}

+ (void)qg_sysVPNFallback {
    QGProbe("sys vpn fallback: opening VPN settings");
    [self openURL:@"App-Prefs:root=VPN"];
}
// Set the config's enabled flag (what the Settings VPN switch does) and save.
+ (void)qg_sysVPNSetEnabled:(id)mgr on:(BOOL)on then:(void (^)(BOOL ok))then {
    SEL save = sel_registerName("saveToPreferencesWithCompletionHandler:");
    if (![mgr respondsToSelector:@selector(setEnabled:)] || ![mgr respondsToSelector:save]) {
        QGProbe("sys vpn setEnabled/save unavailable");
        if (then) then(NO);
        return;
    }
    @try {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(mgr, @selector(setEnabled:), on);
        void (^saved)(NSError *) = ^(NSError *err) {
            QGProbe("sys vpn save enabled=%d err=%s", (int)on,
                    err ? [err.localizedDescription UTF8String] : "nil");
            if (then) then(err == nil);
        };
        ((void (*)(id, SEL, id))objc_msgSend)(mgr, save, saved);
    } @catch (NSException *e) {
        QGProbe("sys vpn save threw %s", e.name.UTF8String ?: "?");
        if (then) then(NO);
    }
}

// Start/stop ONLY the chosen configuration's tunnel. `enabled` is flipped as
// a last resort — it must never silently switch to a different configuration.
+ (void)qg_sysVPNApply:(id)mgr connect:(BOOL)connect {
    id conn = nil;
    @try { conn = [mgr valueForKey:@"connection"]; } @catch (__unused NSException *e) {}
    QGSysDump(conn, "NEVPNConnection");
    BOOL enabled = NO;
    QGSysGetBool(mgr, @[@"isEnabled", @"enabled"], &enabled);
    QGProbe("sys vpn apply %s cfg=%s enabled=%d conn=%s", connect ? "connect" : "disconnect",
            object_getClassName(mgr), (int)enabled, conn ? object_getClassName(conn) : "nil");

    // To connect, the configuration must be the enabled one; to disconnect we
    // deliberately leave it enabled so iOS still remembers the current config.
    if (connect && !enabled) {
        [self qg_sysVPNSetEnabled:mgr on:YES then:^(BOOL ok) {
            if (!ok) { dispatch_async(dispatch_get_main_queue(), ^{ [self qg_sysVPNFallback]; }); return; }
            id c2 = nil;
            @try { c2 = [mgr valueForKey:@"connection"]; } @catch (__unused NSException *e) {}
            if (QGSysStartTunnel(c2)) return;
            QGProbe("sys vpn enabled but tunnel start unavailable (system may auto-connect)");
        }];
        return;
    }
    BOOL fired = connect ? QGSysStartTunnel(conn)
                         : QGSysFire(conn, @[@"stopVPNTunnel", @"stopTunnel"], 0);
    if (fired) return;
    if (!connect && enabled) {
        // No connection stop API: use the Settings-style switch as fallback.
        [self qg_sysVPNSetEnabled:mgr on:NO then:^(BOOL ok) {
            if (!ok) dispatch_async(dispatch_get_main_queue(), ^{ [self qg_sysVPNFallback]; });
        }];
        return;
    }
    QGProbe("sys vpn ALL PATHS FAILED");
    [self qg_sysVPNFallback];
}

// v0.3.42: "switch the CURRENT configuration", not a fixed personal VPN.
// NETunnelProviderManager enumerates saved configs; NEVPNManager.sharedManager
// is appended as the personal VPN. Pick the active (or enabled) one and only
// toggle its tunnel — no hardcoded NEVPNManager.sharedManager.enabled flip.
+ (void)qg_sysToggleVPN {
    dlopen("/System/Library/Frameworks/NetworkExtension.framework/NetworkExtension", RTLD_LAZY);
    Class tunnelCls = objc_getClass("NETunnelProviderManager");
    Class vpnCls = objc_getClass("NEVPNManager");
    id shared = nil;
    @try {
        if (vpnCls && [vpnCls respondsToSelector:@selector(sharedManager)])
            shared = ((id (*)(id, SEL))objc_msgSend)(vpnCls, @selector(sharedManager));
    } @catch (__unused NSException *e) {}
    QGProbe("sys vpn enumerate tunnel=%d personal=%s", (int)(tunnelCls != Nil),
            shared ? object_getClassName(shared) : "nil");
    if (tunnelCls) QGSysDump((id)tunnelCls, "NETunnelProviderManager-class");
    if (vpnCls) QGSysDump((id)vpnCls, "NEVPNManager-class");
    QGSysDumpClasses("VPN");

    void (^pick)(NSArray *, NSError *) = ^(NSArray *managers, NSError *loadErr) {
        QGProbe("sys vpn loadAll count=%lu err=%s", (unsigned long)managers.count,
                loadErr ? [loadErr.localizedDescription UTF8String] : "nil");
        NSMutableArray *list = [NSMutableArray array];
        for (id m in managers) if (m && ![list containsObject:m]) [list addObject:m];
        if (shared && ![list containsObject:shared]) [list addObject:shared];
        id active = nil, enabledCfg = nil;
        for (id m in list) {
            BOOL en = NO;
            QGSysGetBool(m, @[@"isEnabled", @"enabled"], &en);
            id conn = nil;
            @try { conn = [m valueForKey:@"connection"]; } @catch (__unused NSException *e) {}
            long long st = QGSysInt(conn, @"status", 0);
            NSString *name = nil;
            @try { name = [m valueForKey:@"localizedDescription"]; } @catch (__unused NSException *e) {}
            QGProbe("sys vpn cfg=%s enabled=%d status=%lld conn=%s",
                    [[name description] UTF8String] ?: "?", (int)en, st,
                    conn ? object_getClassName(conn) : "nil");
            // NEVPNStatus: 0 Invalid, 1 Disconnected, 2 Connecting,
            // 3 Connected, 4 Reasserting, 5 Disconnecting
            if ((st == 2 || st == 3 || st == 4) && !active) active = m;
            if (en && !enabledCfg) enabledCfg = m;
        }
        id target = active ?: (enabledCfg ?: (shared ?: list.firstObject));
        if (!target) { QGProbe("sys vpn no configuration found"); [self qg_sysVPNFallback]; return; }
        QGProbe("sys vpn current picked=%s active=%d enabled=%d -> %s",
                object_getClassName(target), (int)(active != nil), (int)(enabledCfg != nil),
                active ? "disconnect" : "connect");
        BOOL connecting = (active == nil);
        NSString *cfgName = nil;
        @try { cfgName = [target valueForKey:@"localizedDescription"]; } @catch (__unused NSException *e) {}
        // v0.3.44: remember the config we just connected for post-respring
        // restore; an explicit disconnect clears the marker.
        QGVPNRemember(connecting, cfgName ?: [NSString stringWithUTF8String:object_getClassName(target)]);
        [self qg_sysVPNApply:target connect:connecting];
    };
    SEL loadAll = sel_registerName("loadAllFromPreferencesWithCompletionHandler:");
    Class loadCls = (tunnelCls && [tunnelCls respondsToSelector:loadAll]) ? tunnelCls
                  : ((vpnCls && [vpnCls respondsToSelector:loadAll]) ? vpnCls : Nil);
    if (loadCls) {
        @try {
            ((void (*)(id, SEL, id))objc_msgSend)((id)loadCls, loadAll, pick);
        } @catch (NSException *e) {
            QGProbe("sys vpn loadAll threw %s", e.name.UTF8String ?: "?");
            pick(nil, nil);
        }
    } else {
        QGProbe("sys vpn loadAll unavailable");
        pick(nil, nil);
    }
}

+ (void)qg_sysToggleOrientationLock {
    id m = QGSysInstance("SBOrientationLockManager");
    QGSysDump(m, "SBOrientationLockManager");
    if (!m) { QGProbe("sys orientation: manager missing, scanning classes"); QGSysDumpClasses("OrientationLock"); return; }
    // v0.3.43: the UDP dump proved -lockOverrideEnabled is only an *override*
    // reason flag; flipping it made the getter change but NOT the real lock.
    // The control-center switch drives -isUserLocked / -lock / -unlock on iOS 17.
    NSArray *getters = @[@"isUserLocked", @"isEffectivelyLocked", @"lockOverrideEnabled"];
    BOOL on = NO, haveGet = QGSysGetBool(m, getters, &on);
    QGProbe("sys orientation current=%d getter=%d", (int)on, (int)haveGet);

    NSArray *noArg = on ? @[@"unlock", @"toggleOrientationLock"]
                        : @[@"lock", @"toggleOrientationLock"];
    for (NSString *n in noArg) {
        if (!QGSysInvoke(m, n, @[])) continue;
        BOOL after = on;
        BOOL haveAfter = QGSysGetBool(m, getters, &after);
        QGProbe("sys orientation %s -> %d have=%d", n.UTF8String, (int)after, (int)haveAfter);
        if (!haveGet || !haveAfter || after != on) return;
    }
    // -lock: takes the orientation to lock to (q encoding).
    id o = QGSysInvoke(m, @"userLockOrientation", @[]);
    long long orient = [o respondsToSelector:@selector(longLongValue)] ? [o longLongValue] : 1;
    if (!orient) orient = 1;
    if (!on && QGSysTry(m, @[@"lock:"], @[@(orient)], "orientation")) {
        BOOL after = on;
        QGSysGetBool(m, getters, &after);
        QGProbe("sys orientation lock: verify -> %d", (int)after);
        if (after != on || !haveGet) return;
    }
    // Legacy override-reason path, kept last and only accepted if the real
    // getter flips (v0.3.42 accepted a mere "fired" here -> no visible effect).
    for (NSString *reason in @[@"QuickGesture", @"ControlCenter"]) {
        NSArray *args = @[@(!on), reason, @(orient)];
        if (!QGSysTry(m, @[@"enableLockOverrideForReason:forceOrientation:",
                           @"enableLockOverrideForReason:suggestOrientation:",
                           @"setLockOverrideEnabled:forReason:"], args, "orientation")) continue;
        BOOL after = on;
        QGSysGetBool(m, getters, &after);
        if (after != on || !haveGet) return;
    }
    QGProbe("sys orientation ALL PATHS FAILED");
    QGSysDumpAll(m, "SBOrientationLockManager", 40);
    QGSysDumpClasses("OrientationLock");
}

+ (void)qg_sysLockScreen {
    // v0.3.45: "like pressing the power button once" = lock UI AND dim the
    // display. -lockUIFromSource:withOptions: only locks the UI (the screen
    // stays on), so it is now the LAST resort instead of the first call.
    id app = [UIApplication sharedApplication];
    BOOL on = YES;
    BOOL have = QGSysScreenOn(&on);
    QGProbe("sys lockScreen begin screenOn=%d have=%d", (int)on, (int)have);

    // Path A: SpringBoard's own sleep-button simulation (Sentinel uses it).
    NSString *primary = QGSysTry(app, @[@"_simulateLockButtonPress",
                                        @"_simulateSleepButtonPress",
                                        @"simulateLockButtonPress"], @[], "lockScreen power");
    // Path B: SBUserAgent -lockAndDimDevice = lock + dim in one call.
    if (!primary) {
        id ua = QGSysInstance("SBUserAgent");
        QGSysDump(ua, "SBUserAgent");
        primary = QGSysTry(ua, @[@"lockAndDimDevice", @"lockDeviceAndDim"],
                           @[], "lockScreen useragent");
    }
    // Path C: the hardware-button interaction that actually performs sleep.
    if (!primary) {
        id bi = QGSysInstance("SBSleepWakeHardwareButtonInteraction");
        QGSysDump(bi, "SBSleepWakeHardwareButtonInteraction");
        primary = QGSysTry(bi, @[@"_performSleep"], @[], "lockScreen interaction");
    }
    QGProbe("sys lockScreen primary=%s", primary ? primary.UTF8String : "none");

    // Probe-gated selector inventory so a miss is diagnosable in one round.
    QGSysDumpMatching(app, "SpringBoard", "lock", 30);
    QGSysDumpMatching(app, "SpringBoard", "sleep", 30);
    QGSysDumpMatching(app, "SpringBoard", "dim", 30);
    id bc = QGSysInstance("SBBacklightController");
    QGSysDump(bc, "SBBacklightController");

    // Verify on the next runloop turn; only escalate if the display is still on.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        BOOL after = YES;
        BOOL h = QGSysScreenOn(&after);
        QGProbe("sys lockScreen verify screenOn=%d -> %d have=%d", (int)on, (int)after, (int)h);
        if (h && !after) { QGProbe("sys lockScreen display off OK"); return; }
        id b = QGSysInstance("SBBacklightController");
        if (b) {
            QGSysDumpAll(b, "SBBacklightController", 80);
            NSString *f = QGSysTry(b, @[@"setBacklightFactor:source:",
                                        @"_setBacklightFactor:source:"],
                                   @[@0, @15], "lockScreen dimfallback");
            if (!f) {
                void (^done)(void) = ^{ QGProbe("sys lockScreen backlight anim done"); };
                f = QGSysTry(b, @[@"_animateBacklightToFactor:duration:source:silently:completion:"],
                             @[@0, @0.15, @15, @1, done], "lockScreen dimanim");
            }
            if (!f) f = QGSysTry(b, @[@"setScreenAsleep:", @"turnOffScreen", @"sleep"],
                                 @[@1], "lockScreen dimfallback");
            QGProbe("sys lockScreen dimfallback=%s", f ? f.UTF8String : "none");
        }
        id ua2 = QGSysInstance("SBUserAgent");
        if (ua2) QGSysTry(ua2, @[@"lockAndDimDevice", @"dimScreen:"], @[@1], "lockScreen dimfallback2");
        // Absolute last resort: UI lock only (known to leave the display on).
        id m = QGSysInstance("SBLockScreenManager");
        if (m) QGSysTry(m, @[@"lockUIFromSource:withOptions:"],
                        @[@1, [NSNull null]], "lockScreen uilocklast");
        QGSysDumpClasses("Backlight");
    });
}
+ (void)qg_sysControlCenter {
    id m = QGSysInstance("SBControlCenterController");
    QGSysDump(m, "SBControlCenterController");
    if (QGSysFire(m, @[@"presentAnimated:", @"presentControlCenter", @"showControlCenter", @"setPresented:animated:"], 1)) return;
    QGProbe("sys controlCenter ALL PATHS FAILED");
}
+ (void)qg_sysNotificationCenter {
    // v0.3.43: SBNotificationCenterController is gone on iOS 17 — the
    // notification center is the cover sheet. Probe several owners/selectors
    // and dump the exact class list if none work, so one more log closes it.
    NSArray *classNames = @[@"SBCoverSheetPresentationManager", @"SBCoverSheetController",
                            @"SBCoverSheetViewController", @"SBNotificationCenterController",
                            @"SBMainWorkspace"];
    NSArray *names = @[@"presentCoverSheetAnimated:withCompletion:",
                       @"setCoverSheetPresented:animated:withCompletion:",
                       @"presentCoverSheetAnimated:", @"presentCoverSheet", @"showCoverSheet",
                       @"presentNotificationCenter", @"showNotificationCenter",
                       @"showNotificationCenterAnimated:", @"setPresented:animated:",
                       @"presentAnimated:"];
    NSArray *args = @[@1, @1, [NSNull null], [NSNull null]];
    for (NSString *cn in classNames) {
        id m = QGSysInstance(cn.UTF8String);
        if (!m) continue;
        QGSysDump(m, cn.UTF8String);
        if (QGSysTry(m, names, args, "notificationCenter")) return;
    }
    QGProbe("sys notificationCenter ALL PATHS FAILED");
    QGSysDumpClasses("CoverSheet");
    QGSysDumpClasses("Notification");
    id p = QGSysInstance("SBCoverSheetPresentationManager");
    if (p) QGSysDumpAll(p, "SBCoverSheetPresentationManager", 80);
}
+ (void)qg_sysFlashlight {
    dlopen("/System/Library/Frameworks/AVFoundation.framework/AVFoundation", RTLD_LAZY);
    Class c = objc_getClass("AVCaptureDevice");
    if (!c) { QGProbe("sys flashlight: AVCaptureDevice missing"); return; }
    @try {
        id dev = ((id (*)(id, SEL, id))objc_msgSend)(c, sel_registerName("defaultDeviceWithMediaType:"), @"vide");
        if (!dev || !((BOOL (*)(id, SEL))objc_msgSend)(dev, sel_registerName("hasTorch"))) {
            QGProbe("sys flashlight: no torch device");
            return;
        }
        ((BOOL (*)(id, SEL, NSError **))objc_msgSend)(dev, sel_registerName("lockForConfiguration:"), NULL);
        NSInteger mode = ((NSInteger (*)(id, SEL))objc_msgSend)(dev, sel_registerName("torchMode"));
        ((void (*)(id, SEL, NSInteger))objc_msgSend)(dev, sel_registerName("setTorchMode:"), mode == 1 ? 0 : 1);
        ((void (*)(id, SEL))objc_msgSend)(dev, sel_registerName("unlockForConfiguration"));
        QGProbe("sys flashlight mode %ld -> %ld", (long)mode, mode == 1 ? 0L : 1L);
    } @catch (__unused NSException *e) {
        QGProbe("sys flashlight threw");
    }
}

// v0.3.42: flip the system ringer/silent state via Celestial's
// AVSystemController "RingerMute" attribute (the same path the mute switch
// uses). Read the current attribute first so the action is a real toggle.
+ (void)qg_sysToggleMute {
    // v0.3.45: the "silent switch" is a hardware state owned by SpringBoard,
    // NOT a ringtone volume. Celestial's RingerMute attribute is gone on iOS 17
    // ("unsupported attribute") and setVolumeTo:forCategory: only changes a
    // volume slider, which is exactly what the user did NOT want. All volume
    // code was removed; we now flip the real ringer state and verify it.
    id rc = QGRingerControl();
    id app = [UIApplication sharedApplication];
    QGProbe("sys mute begin control=%s app=%s", rc ? object_getClassName(rc) : "nil",
            app ? object_getClassName(app) : "nil");
    if (rc) QGSysDump(rc, "SBRingerControl");
    BOOL before = NO;
    BOOL have = QGRingerMuted(&before);
    BOOL want = have ? !before : YES; // YES = silent
    QGProbe("sys mute state muted=%d have=%d -> want=%d", (int)before, (int)have, (int)want);

    // Path A: SBRingerControl instance (Ding/SingleMute prove these selectors).
    if (rc) {
        NSString *f = QGSysTry(rc, @[@"setRingerMuted:", @"setMuted:",
                                     @"setRingerSwitchEnabled:", @"setSilentMode:"],
                               @[@(want), @1, [NSNull null]], "mute control");
        if (f) {
            BOOL after = before;
            BOOL okget = QGSysGetBool(rc, @[@"isRingerMuted", @"_accessibilityIsRingerMuted",
                                            @"ringerMuted"], &after);
            QGProbe("sys mute control verify %d -> %d have=%d", (int)before, (int)after, (int)okget);
            if (okget && after == want) { QGProbe("sys mute success via control -> %d", (int)want); return; }
            BOOL after2 = before;
            if (QGRingerMuted(&after2) && after2 == want) {
                QGProbe("sys mute success via control (darwin) -> %d", (int)want);
                return;
            }
        }
    }
    // Path B: SpringBoard's ringer-state handler, called by Sentinel to mute.
    // arg1 == 0 means silent, 1 means ring; withVisuals shows the silent pill,
    // updatePreferenceRegister keeps the preference register in sync.
    int state = want ? 0 : 1;
    NSString *f2 = QGSysTry(app, @[@"_updateRingerState:withVisuals:updatePreferenceRegister:"],
                            @[@(state), @1, @1], "mute ringerstate");
    if (f2) {
        BOOL after = before;
        BOOL okget = QGRingerMuted(&after);
        QGProbe("sys mute ringerstate verify %d -> %d have=%d", (int)before, (int)after, (int)okget);
        if (!okget || after == want) {
            QGProbe("sys mute success via ringerstate -> %d", (int)want);
            return;
        }
    }
    // Path C: older SpringBoard-side ringer owners (iOS <= 15).
    for (NSString *cn in @[@"SBMediaController", @"SBVolumeController",
                            @"SBRingerHUDController", @"SBRingerController"]) {
        id m = QGSysInstance(cn.UTF8String) ?: (id)objc_getClass(cn.UTF8String);
        if (!m) continue;
        QGSysDump(m, cn.UTF8String);
        if (QGSysTry(m, @[@"setRingerMuted:", @"toggleRingerMute", @"toggleMute",
                          @"toggleRingerSwitch"],
                     @[@(want), @1, [NSNull null]], "mute fallback")) {
            QGProbe("sys mute fallback fired on %s (unverified)", cn.UTF8String);
            return;
        }
    }
    QGProbe("sys mute ALL PATHS FAILED");
    // Exact selector inventory for the next round, probe-gated.
    QGSysDumpMatching(app, "SpringBoard", "ringer", 40);
    QGSysDumpMatching(app, "SpringBoard", "mute", 40);
    QGSysDumpMatching(app, "SpringBoard", "silent", 40);
    QGSysDumpAll(rc, "SBRingerControl", 80);
    QGSysDumpClasses("Ringer");
}

+ (void)qg_sysToggleScreenRecording {
    QGSysDumpClasses("ScreenRecord");
    NSArray *classNames = @[@"SBScreenRecordingController", @"SBScreenRecorder",
                            @"SBScreenRecordingManager", @"SBScreenRecordingSession",
                            @"CCUIScreenRecordingModule", @"SBReplayKitController"];
    BOOL recording = NO, haveState = NO;
    for (NSString *cn in classNames) {
        Class c = objc_getClass(cn.UTF8String);
        if (!c) continue;
        QGProbe("sys record class %s found", cn.UTF8String);
        id m = QGSysInstance(cn.UTF8String);
        if (!m) continue;
        QGSysDump(m, cn.UTF8String);
        BOOL st = NO;
        if (QGSysGetBool(m, @[@"isRecording", @"recording", @"isScreenRecording"], &st)) {
            recording = st; haveState = YES;
        }
        if (QGSysFire(m, @[@"toggleScreenRecording", @"toggleRecording", @"toggleScreenCapture",
                           @"startScreenRecording", @"stopScreenRecording", @"toggle"], 0)) return;
        if (haveState && QGSysFire(m, @[@"setRecording:", @"setScreenRecordingEnabled:"], !recording)) return;
    }
    dlopen("/System/Library/Frameworks/ReplayKit.framework/ReplayKit", RTLD_LAZY);
    Class rp = objc_getClass("RPScreenRecorder");
    id rec = nil;
    @try {
        if (rp) {
            SEL sh = QGSysFirstSel((id)rp, @[@"sharedRecorder", @"shared"]);
            if (sh) rec = ((id (*)(id, SEL))objc_msgSend)((id)rp, sh);
        }
    } @catch (__unused NSException *e) {}
    QGSysDump(rec, "RPScreenRecorder");
    BOOL isRec = NO;
    BOOL have = QGSysGetBool(rec, @[@"isRecording", @"recording"], &isRec);
    static BOOL qgRecording = NO;
    // v0.3.44: -systemRecording returns 1 inside SpringBoard even when no
    // recording is running, so v0.3.43 ALWAYS took the stop branch and never
    // called a start API. Track our own toggle state; async handlers correct
    // it if iOS refuses the call.
    BOOL start = !qgRecording;
    QGProbe("sys record replaykit=%s isRecording=%d have=%d local=%d -> %s",
            rec ? object_getClassName(rec) : "nil", (int)isRec, (int)have,
            (int)qgRecording, start ? "start" : "stop");
    // ARC copies these to the heap when stored in strong locals, so the async
    // ReplayKit handlers stay alive after this method returns.
    void (^startHandler)(NSError *) = ^(NSError *err) {
        qgRecording = (err == nil);
        QGProbe("sys record system start err=%s local=%d",
                err ? [err.localizedDescription UTF8String] : "nil", (int)qgRecording);
    };
    void (^stopHandler)(id, NSError *) = ^(id url, NSError *err) {
        qgRecording = NO;
        QGProbe("sys record system stop err=%s url=%s local=0",
                err ? [err.localizedDescription UTF8String] : "nil",
                url ? [[url description] UTF8String] : "nil");
    };
    if (start) {
        if (QGSysTry(rec, @[@"startSystemRecordingWithMicrophoneEnabled:handler:"],
                     @[@0, startHandler], "record")) { qgRecording = YES; return; }
        if (QGSysTry(rec, @[@"startSystemRecordingWithHandler:", @"startRecordingWithHandler:"],
                     @[startHandler], "record")) { qgRecording = YES; return; }
        if (QGSysTry(rec, @[@"setSystemRecording:", @"startSystemRecording"],
                     @[@1], "record")) { qgRecording = YES; return; }
    } else {
        if (QGSysTry(rec, @[@"stopSystemRecordingWithURLHandler:", @"stopSystemRecording:"],
                     @[stopHandler], "record")) { qgRecording = NO; return; }
        if (QGSysTry(rec, @[@"setSystemRecording:", @"stopSystemRecording"],
                     @[@0], "record")) { qgRecording = NO; return; }
    }
    if (QGSysReplayKitToggle(rec, start)) { qgRecording = start; return; }
    QGProbe("sys record ALL PATHS FAILED");
    QGSysDumpAll(rec, "RPScreenRecorder", 70);
}

// In-process direct call into ysxj (both tweaks live in SpringBoard; the
// ysxj:// URL path dies at LaunchServices before ever reaching the hook —
// see 隐私相机手势触发方案调研.md). Selectors verified against
// AxsYinCameraRecorder.h; class+selector guards make a missing/renamed ysxj
// a haptic-only no-op, never a crash.
+ (void)runYsxj:(NSString *)value {
    static NSDictionary *map;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        map = @{@"photo": @"axs_yincamera_capturePhoto",
                @"video": @"axs_yincamera_toggleVideo",
                @"audio": @"axs_yincamera_toggleAudio",
                @"switch": @"axs_yincamera_switchCamera",
                @"toggle": @"axs_yincamera_toggleCamera"};
    });
    SEL sel = NSSelectorFromString(map[value] ?: @"axs_yincamera_toggleVideo");
    Class rc = objc_getClass("AxsYinCameraRecorder");
    if (!rc) {
        QGProbe("ysxj skipped: AxsYinCameraRecorder not in process (not installed)");
        QGHaptic();
        return;
    }
    id rec = ((id (*)(id, SEL))objc_msgSend)(rc, @selector(axs_yincamera_sharedRecorder));
    if (!rec || ![rec respondsToSelector:sel]) {
        QGProbe("ysxj skipped: recorder=%p sel=%s unavailable", rec, sel_getName(sel));
        QGHaptic();
        return;
    }
    ((void (*)(id, SEL))objc_msgSend)(rec, sel);
    QGProbe("ysxj fired: %s", value.UTF8String ?: "?");
}
+ (void)launchApp:(NSString *)bundleID {
    if (!bundleID.length) return;
    QGProbe("launchApp enter %s inflight=%d", bundleID.UTF8String, g_fbsInFlight);
    // v0.2.7: the v0.1.3 throttle (1.5s busy window + queue-latest + 1.7s
    // re-fire timer) is REMOVED — probes showed FrontBoard serializes
    // activations just fine (the 6-10s "delays" were completion-callback
    // bookkeeping, not real launch latency), and ScreenCore fires requests
    // straight through with zero throttling and stays smooth. Our queue
    // version added REAL 1.5-1.7s delays under rapid switching.
    // v0.3.5 Tier 0: ScreenCore replica. Probes proved SC launches by calling
    // [SBUIController activateApplication:...] DIRECTLY in-process (no
    // SBMainWorkspace handler, no FBS XPC) with
    //   app=SBApplication icon=SBApplicationIcon location=@"SBIconLocationRoot"
    //   settings=SBActivationSettings{windowScene=springboard scene} actions=nil
    // v0.2.5's silent no-op was settings/icon being nil. Verify at 1.0s and
    // fall back to FBS when nothing else is already launching.
    @try {
        Class ui1 = objc_getClass("SBUIController");
        SEL sel5 = sel_registerName("activateApplication:fromIcon:location:activationSettings:actions:");
        if (ui1 && [ui1 respondsToSelector:@selector(sharedInstance)]) {
            id c1 = ((id (*)(id, SEL))objc_msgSend)(ui1, @selector(sharedInstance));
            Class appCtl1 = objc_getClass("SBApplicationController");
            id app1 = nil;
            if (appCtl1 && [appCtl1 respondsToSelector:@selector(sharedInstance)]) {
                id ctl1 = ((id (*)(id, SEL))objc_msgSend)(appCtl1, @selector(sharedInstance));
                if ([ctl1 respondsToSelector:@selector(applicationWithBundleIdentifier:)])
                    app1 = ((id (*)(id, SEL, NSString *))objc_msgSend)(ctl1, @selector(applicationWithBundleIdentifier:), bundleID);
            }
            id icon1 = nil;
            Class iconCtl1 = objc_getClass("SBIconController");
            if (iconCtl1 && [iconCtl1 respondsToSelector:@selector(sharedInstance)]) {
                id ic1 = ((id (*)(id, SEL))objc_msgSend)(iconCtl1, @selector(sharedInstance));
                if ([ic1 respondsToSelector:@selector(model)]) {
                    id model1 = [(SBIconController *)ic1 model];
                    if ([model1 respondsToSelector:@selector(applicationIconForBundleIdentifier:)])
                        icon1 = ((id (*)(id, SEL, NSString *))objc_msgSend)(model1, @selector(applicationIconForBundleIdentifier:), bundleID);
                    if (!icon1 && [model1 respondsToSelector:@selector(iconForDisplayIdentifier:)])
                        icon1 = ((id (*)(id, SEL, NSString *))objc_msgSend)(model1, @selector(iconForDisplayIdentifier:), bundleID);
                }
            }
            // v0.3.8: settings MUST carry windowScene (empty settings never
            // launch). Real API per setm dump: setObject:forActivationSetting:
            // keyed by the ActivationSetting enum; copyActivationSettings for
            // cloning (NSCopying is NOT implemented).
            id set1 = nil;
            BOOL setOk = NO;
            SEL setScene = NSSelectorFromString(@"setWindowScene:");
            SEL setObjForSetting = NSSelectorFromString(@"setObject:forActivationSetting:");
            id scene = QGMainSpringboardScene();
            QGProbe("tier0 scene=%s", scene ? object_getClassName(scene) : "nil");
            Class actCls = objc_getClass("SBActivationSettings");
            // S0a: clone SC's proven template FIRST (v0.3.8 Filza case proved a
            // clone carries windowScene and reaches the full launch chain)
            if (actCls) {
                id t = g_scTemplateSettings;
                if (t && QGSettingsHasScene(t)) {
                    SEL cas = NSSelectorFromString(@"copyActivationSettings");
                    if ([t respondsToSelector:cas]) {
                        id s = ((id (*)(id, SEL))objc_msgSend)(t, cas);
                        if (QGSettingsHasScene(s)) { set1 = s; setOk = YES; QGProbe("tier0 settings cloned from SC template"); }
                    }
                }
            }
            if (scene && actCls && !setOk) {
                // S0b: fresh construction with the discovered enum value
                NSInteger idx = QGFindWindowSceneSettingIdx();
                if (idx >= 0) {
                    id s = [[actCls alloc] init];
                    if (s && [s respondsToSelector:setObjForSetting]) {
                        ((void (*)(id, SEL, id, long))objc_msgSend)(s, setObjForSetting, scene, idx);
                        if (QGSettingsHasScene(s)) { set1 = s; setOk = YES; QGProbe("tier0 settings built idx=%ld", (long)idx); }
                    }
                }
            }
            // S1..S3: selector / KVC / BSMutableSettings attempts
            for (int strat = 0; strat < 3 && !setOk && scene; strat++) {
                id s = nil;
                if (strat < 2 && actCls) {
                    s = [[actCls alloc] init];
                    if (strat == 0 && s && [s respondsToSelector:setScene])
                        ((void (*)(id, SEL, id))objc_msgSend)(s, setScene, scene);
                    if (strat == 1) {
                        @try { [(id)s setValue:scene forKey:@"windowScene"]; } @catch (NSException *e) {}
                    }
                } else if (strat == 2) {
                    Class bs = objc_getClass("BSMutableSettings");
                    if (bs) {
                        s = [[bs alloc] init];
                        @try { [(id)s setValue:scene forKey:@"windowScene"]; } @catch (NSException *e) {}
                    }
                }
                if (QGSettingsHasScene(s)) { set1 = s; setOk = YES; }
            }
            // S4: clone the FBS-request template (copyActivationSettings;
            // NSCopying copyWithZone: is NOT implemented)
            if (!setOk) {
                id t = g_wsTemplateSettings;
                if (t && QGSettingsHasScene(t)) {
                    SEL cas = NSSelectorFromString(@"copyActivationSettings");
                    if ([t respondsToSelector:cas]) {
                        id s = ((id (*)(id, SEL))objc_msgSend)(t, cas);
                        if (QGSettingsHasScene(s)) { set1 = s; setOk = YES; QGProbe("tier0 settings cloned from ws template"); }
                    }
                }
            }
            if (!setOk) {
                // empty settings never launch — don't waste the 1s wait, go FBS now
                QGProbe("tier0 settings unusable (scene=%s tmpl=%s), FBS", scene ? "ok" : "nil",
                        (g_scTemplateSettings || g_wsTemplateSettings) ? "ok" : "nil");
                [self launchAppViaFBS:bundleID];
                return;
            }
            if (c1 && app1 && [c1 respondsToSelector:sel5]) {
                QGProbe("launch tier0 SC-replica %s app=%s icon=%s set=%s", bundleID.UTF8String,
                        app1 ? object_getClassName(app1) : "nil",
                        icon1 ? object_getClassName(icon1) : "nil",
                        set1 ? object_getClassName(set1) : "nil");
                ((void (*)(id, SEL, id, id, id, id, id))objc_msgSend)(c1, sel5, app1, icon1, @"SBIconLocationRoot", set1, nil);
                // v0.3.9: NO FBS fallback — probes proved foregroundApplication
                // is always nil in this build, so the old 1s check always fell
                // back and double-launched (v0.3.8 Filza: tier0 launched AND
                // FBS re-fired). Trust the call; ScreenCore has zero fallback.
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    Class ws = objc_getClass("SBMainWorkspace");
                    id wsi = ws && [ws respondsToSelector:@selector(sharedInstance)] ? ((id (*)(id, SEL))objc_msgSend)(ws, @selector(sharedInstance)) : nil;
                    NSString *fg = nil;
                    if (wsi && [wsi respondsToSelector:@selector(foregroundApplication)]) {
                        id fa = ((id (*)(id, SEL))objc_msgSend)(wsi, @selector(foregroundApplication));
                        if (fa && [fa respondsToSelector:@selector(bundleIdentifier)])
                            fg = [fa performSelector:@selector(bundleIdentifier)];
                    }
                    QGProbe("tier0 post 1s %s fg=%s (diagnostic)", bundleID.UTF8String, fg.UTF8String ?: "nil");
                });
                return;
            }
            QGProbe("tier0 unavailable: c=%s app=%s sel=%d", c1 ? "ok" : "nil", app1 ? "ok" : "nil",
                    (int)(c1 && [c1 respondsToSelector:sel5]));
        }
    } @catch (NSException *e) {
        QGProbe("tier0 exception: %s reason=%s", e.name.UTF8String, e.reason.UTF8String ?: "");
    }
    [self launchAppViaFBS:bundleID];
}
+ (void)launchAppViaFBS:(NSString *)bundleID {
    // tracker double-fires each swipe (two trackers, 33ms apart) and rapid
    // re-triggers pile up — FrontBoard serializes activations (~1s each),
    // so N requests = N seconds of "nothing happens, then apps burst open".
    // Dropping a repeat request for the SAME app within 1.2s costs nothing
    // legitimate (different apps, panel taps for other apps, normal pace all
    // pass through untouched). Main-thread only, no lock needed.
    static NSString *g_lastFbsBundle = nil;
    static double g_lastFbsTime = -999.0;
    double nowT = CACurrentMediaTime();
    if (g_lastFbsBundle && [g_lastFbsBundle isEqualToString:bundleID] && (nowT - g_lastFbsTime) < 1.2) {
        QGProbe("fbs debounce drop: %s within %.0fms of previous", bundleID.UTF8String, (nowT - g_lastFbsTime) * 1000.0);
        return;
    }
    g_lastFbsBundle = bundleID;
    g_lastFbsTime = nowT;
    // Tier 1: FBSSystemService — the async XPC path Actra (working gesture
    // plugin on THIS device) uses. Returns immediately, no ~10s block like
    // LSApplicationWorkspace openApplicationWithBundleID:.
    // Previous note blamed FBS for EXC_BREAKPOINT here, but Actra calls the
    // same selectors daily on this device — retry with Actra's signatures.
    Class fbssc = objc_getClass("FBSSystemService");
    if (fbssc) {
        id svc = [fbssc respondsToSelector:@selector(sharedService)] ? ((id (*)(id, SEL))objc_msgSend)(fbssc, @selector(sharedService)) : nil;
        if (svc) {
            SEL sel5 = @selector(openApplication:withOptions:originator:requestID:completion:);
            SEL sel3 = @selector(openApplication:options:withResult:);
            if ([svc respondsToSelector:sel3]) {
                QGProbe("launch via FBSSystemService openApplication:options:withResult: %s", bundleID.UTF8String);
                @try {
                    double tFbs0 = CACurrentMediaTime();
                    g_lastFbsFireTime = tFbs0;
                    g_fbsInFlight++;
                    // v0.3.39: removed the g_pendingLaunchBid queue — it was
                    // dead code (never assigned anywhere) guarded by a nil lock.
                    // The 800ms retry in launchApp: already covers queued launches.
                    ((void (*)(id, SEL, id, id, id))objc_msgSend)(svc, sel3, bundleID, @{}, ^(NSError *err, BOOL ok) {
                        g_fbsInFlight--;
                        QGProbe("fbs3 result ok=%d err=%s dt=%.0fms inflight=%d", (int)ok, err ? [err.localizedDescription UTF8String] : "nil", (CACurrentMediaTime() - tFbs0) * 1000.0, g_fbsInFlight);
                    });
                    return;
                } @catch (NSException *e) {
                    g_fbsInFlight = 0;
                    QGProbe("fbs3 exception: %s", e.name.UTF8String);
                }
            }
            if ([svc respondsToSelector:sel5]) {
                QGProbe("launch via FBSSystemService 5-arg: %s", bundleID.UTF8String);
                @try {
                    ((void (*)(id, SEL, id, id, id, id, id))objc_msgSend)(svc, sel5, bundleID, @{}, @"QuickGesture", [NSUUID UUID].UUIDString, ^(NSError *err) {
                        QGProbe("fbs5 completion err=%s", err ? [err.localizedDescription UTF8String] : "nil");
                    });
                    return;
                } @catch (NSException *e) {
                    QGProbe("fbs5 exception: %s", e.name.UTF8String);
                }
            }
            QGProbe("fbs svc present but no known selector: %s", bundleID.UTF8String);
        }
    }
    // NOTE: FBS openApplication (public AND _openApplication) traps EXC_BREAKPOINT on
    // this roothide device — FBS is permanently disabled here.
    // Tier 2: SBMainWorkspace / SBApplication / SBUIController with SBApplication object
    Class appCtl = objc_getClass("SBApplicationController");
    id app = nil;
    if (appCtl && [appCtl respondsToSelector:@selector(sharedInstance)]) {
        id ctl = ((id (*)(id, SEL))objc_msgSend)(appCtl, @selector(sharedInstance));
        if ([ctl respondsToSelector:@selector(applicationWithBundleIdentifier:)])
            app = ((id (*)(id, SEL, NSString *))objc_msgSend)(ctl, @selector(applicationWithBundleIdentifier:), bundleID);
    }
    Class ws = objc_getClass("SBMainWorkspace");
    QGProbe("tier2: app=%s ws=%s", app ? "YES" : "NO", ws ? "YES" : "NO");
    if (app && ws) {
        id wsi = [ws respondsToSelector:@selector(sharedInstance)] ? ((id (*)(id, SEL))objc_msgSend)(ws, @selector(sharedInstance)) : nil;
        SEL sel = @selector(openApplication:options:withTimeout:completion:);
        if (wsi && [wsi respondsToSelector:sel]) {
            QGProbe("launch via SBMainWorkspace: %s", bundleID.UTF8String);
            @try {
                ((void (*)(id, SEL, id, id, double, id))objc_msgSend)(wsi, sel, app, @{}, 1.0, ^(NSError *err) {
                    QGProbe("sbws result: %s", err ? [err.localizedDescription UTF8String] : "ok");
                });
                return;
            } @catch (NSException *e) {
                QGProbe("sbws exception: %s", e.name.UTF8String);
            }
        }
        if (wsi && [wsi respondsToSelector:@selector(activateApplication:)]) {
            QGProbe("launch via activateApplication: %s", bundleID.UTF8String);
            @try {
                ((void (*)(id, SEL, id))objc_msgSend)(wsi, @selector(activateApplication:), app);
                return;
            } @catch (NSException *e) {
                QGProbe("activate exception: %s", e.name.UTF8String);
            }
        }
        // SBUIController legacy launch fallback
        Class uiCtl = objc_getClass("SBUIController");
        if (uiCtl && [uiCtl respondsToSelector:@selector(sharedInstance)]) {
            id uci = ((id (*)(id, SEL))objc_msgSend)(uiCtl, @selector(sharedInstance));
            if (uci && [uci respondsToSelector:@selector(activateApplicationFromSwitcher:)]) {
                QGProbe("launch via SBUIController: %s", bundleID.UTF8String);
                @try {
                    ((void (*)(id, SEL, id))objc_msgSend)(uci, @selector(activateApplicationFromSwitcher:), app);
                    return;
                } @catch (NSException *e) {
                    QGProbe("sbui exception: %s", e.name.UTF8String);
                }
            }
        }
        // SBApplication direct launch fallbacks
        if ([app respondsToSelector:@selector(launch)]) {
            QGProbe("launch via SBApplication launch: %s", bundleID.UTF8String);
            @try {
                ((void (*)(id, SEL))objc_msgSend)(app, @selector(launch));
                return;
            } @catch (NSException *e) {
                QGProbe("sbapp launch exception: %s", e.name.UTF8String);
            }
        }
        if ([app respondsToSelector:@selector(launchSynchronously)]) {
            QGProbe("launch via SBApplication launchSynchronously: %s", bundleID.UTF8String);
            @try {
                ((void (*)(id, SEL))objc_msgSend)(app, @selector(launchSynchronously));
                return;
            } @catch (NSException *e) {
                QGProbe("sbapp launchSync exception: %s", e.name.UTF8String);
            }
        }
    }
    // LS openApplicationWithBundleID BLOCKS until the activation finishes (or
    // times out ~10s), and FrontBoard serializes activations globally — a stuck
    // activation queues every later launch behind it for 10-30s ("delayed
    // sudden switches"). Two rules:
    //  - same bundleID already in flight -> drop (double-fire guard)
    //  - DIFFERENT bundleID in flight -> retry once after 800ms, so a rapid
    //    sequence of gestures still reaches its target (v0.0.53: previously
    //    every later launch was silently skipped)
    static NSString *g_activeLaunch = nil;
    @synchronized(QGLaunchLock()) {
        if (g_activeLaunch) {
            if ([g_activeLaunch isEqualToString:bundleID]) {
                QGProbe("launch skipped dup: %s already in flight", bundleID.UTF8String);
                return;
            }
            QGProbe("launch queued: %s behind %s, retry 800ms", bundleID.UTF8String, g_activeLaunch.UTF8String);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [QGExecutor launchApp:bundleID];
            });
            return;
        }
        g_activeLaunch = bundleID;
    }
    // Tier 3: LSApplicationWorkspace — its XPC wait blocks the MAIN thread ~10s
    // (that is the "screen frozen" delay). Call it on a background queue instead.
    Class ls = objc_getClass("LSApplicationWorkspace");
    if (ls) {
        QGProbe("launch via LSApplicationWorkspace bg: %s", bundleID.UTF8String);
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            @try {
                double t0 = CACurrentMediaTime() * 1000.0;
                id lsi = [(id)ls defaultWorkspace];
                double t1 = CACurrentMediaTime() * 1000.0;
                if ([lsi respondsToSelector:@selector(openApplicationWithBundleID:)]) {
                    BOOL ok = ((BOOL (*)(id, SEL, NSString *))objc_msgSend)(lsi, @selector(openApplicationWithBundleID:), bundleID);
                    double t2 = CACurrentMediaTime() * 1000.0;
                    QGProbe("ls result=%d get=%.0fms call=%.0fms", ok, t1 - t0, t2 - t1);
                }
            } @catch (NSException *e) {
                QGProbe("ls exception: %s", e.name.UTF8String);
            } @finally {
                @synchronized(QGLaunchLock()) { g_activeLaunch = nil; }
            }
        });
        return;
    }
    @synchronized(QGLaunchLock()) { g_activeLaunch = nil; }
    QGProbe("launch ALL TIERS FAILED: %s", bundleID.UTF8String);
    QGLog(@"launch failed: %@", bundleID);
}
+ (void)openURL:(NSString *)urlString {
    if (!urlString.length) return;
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) { QGLog(@"bad url: %@", urlString); return; }
    QGProbe("openURL: %s", urlString.UTF8String);
    __block BOOL done = NO;
    __block BOOL fell = NO;
    UIApplication *app = [UIApplication sharedApplication];
    void (^fallbacks)(void) = ^{
        if (fell) return;
        fell = YES;
        QGProbe("openURL primary failed, trying fallbacks");
        Class wsClass = objc_getClass("LSApplicationWorkspace");
        id ws = wsClass && [wsClass respondsToSelector:@selector(defaultWorkspace)] ? ((id (*)(id, SEL))objc_msgSend)(wsClass, @selector(defaultWorkspace)) : nil;
        if (ws && [ws respondsToSelector:@selector(openURL:)]) {
            BOOL ok = ((BOOL (*)(id, SEL, NSURL *))objc_msgSend)(ws, @selector(openURL:), url);
            QGProbe("fallback LSWorkspace openURL: %d", (int)ok);
            if (ok) return;
        }
        // Spotlight-framework opener
        if (ws && [ws respondsToSelector:@selector(_sf_openURL:withOptions:completionHandler:)]) {
            @try {
                ((void (*)(id, SEL, NSURL *, id, id))objc_msgSend)(ws, @selector(_sf_openURL:withOptions:completionHandler:), url, @{}, ^(BOOL ok) {
                    QGProbe("fallback _sf_openURL done: %d", (int)ok);
                });
                QGProbe("fallback _sf_openURL fired (async)");
                return;
            } @catch (NSException *e) {
                QGProbe("_sf_openURL exception: %s", e.name.UTF8String);
            }
        }
        // generic LS URL workhorse
        if (ws && [ws respondsToSelector:@selector(commonClientOpenURL:options:configuration:synchronous:completionHandler:)]) {
            @try {
                ((void (*)(id, SEL, NSURL *, id, id, BOOL, id))objc_msgSend)(ws, @selector(commonClientOpenURL:options:configuration:synchronous:completionHandler:), url, @{}, nil, NO, ^(id ok) {
                    QGProbe("fallback commonClientOpenURL done");
                });
                QGProbe("fallback commonClientOpenURL fired (async)");
                return;
            } @catch (NSException *e) {
                QGProbe("commonClientOpenURL exception: %s", e.name.UTF8String);
            }
        }
        if ([url.scheme.lowercaseString isEqualToString:@"prefs"]) {
            [self launchApp:@"com.apple.Preferences"];
            QGProbe("fallback prefs: launched Settings app");
            return;
        }
        QGDumpURLOpeners();
        QGProbe("openURL ALL PATHS FAILED");
    };
    if ([app respondsToSelector:@selector(openURL:options:completionHandler:)]) {
        [app openURL:url options:@{} completionHandler:^(BOOL ok) {
            done = YES;
            QGProbe("openURL done ok=%d", (int)ok);
            if (!ok) fallbacks();
        }];
    } else if ([app respondsToSelector:@selector(openURL:)]) {
        [app performSelector:@selector(openURL:) withObject:url];
        done = YES;
    } else {
        fallbacks();
        return;
    }
    // completion can take seconds or never arrive — don't wait forever
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!done) { QGProbe("openURL no callback after 3s"); fallbacks(); }
    });
}
+ (NSString *)jbAppPathForBundleID:(NSString *)bid {
    // v0.0.81: roothide jb apps live in <jbroot>/Applications as <Name>.app;
    // map CFBundleIdentifier -> app dir by reading Info.plists (pure IO,
    // no LS/SB APIs). /var/jb is HIDDEN from SpringBoard by roothide —
    // derive the real jbroot from this tweak's own loaded bundle path.
    static NSMutableDictionary *map = nil;
    if (!map) {
        map = [NSMutableDictionary dictionary];
        NSString *dy = [[NSBundle bundleForClass:[QGExecutor class]] bundlePath] ?: @"";
        NSString *d1 = dy.stringByDeletingLastPathComponent;      // .../TweakInject
        NSString *d2 = d1.stringByDeletingLastPathComponent;      // .../lib
        NSString *d3 = d2.stringByDeletingLastPathComponent;      // .../usr
        NSString *jbRoot = [d3.lastPathComponent isEqualToString:@"usr"] ? d3.stringByDeletingLastPathComponent : nil;
        if (!jbRoot.length) jbRoot = @"/var/jb";
        QGProbe("jb root derived: %s", jbRoot.UTF8String);
        NSFileManager *fm = [NSFileManager defaultManager];
        for (NSString *root in (NSArray *)@[[jbRoot stringByAppendingPathComponent:@"Applications"], @"/var/jb/Applications", [jbRoot stringByAppendingPathComponent:@"rootfs/Applications"]]) {
            NSError *err = nil;
            NSArray *entries = [fm contentsOfDirectoryAtPath:root error:&err];
            if (!entries) {
                QGProbe("jb scan %s failed: %s", root.UTF8String, err.localizedDescription.UTF8String ?: "?");
                continue;
            }
            for (NSString *e in entries) {
                if (![e hasSuffix:@".app"]) continue;
                NSString *pl = [root stringByAppendingPathComponent:[e stringByAppendingPathComponent:@"Info.plist"]];
                NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:pl];
                NSString *b = info[@"CFBundleIdentifier"];
                if ([b isKindOfClass:[NSString class]] && b.length && !map[b]) {
                    map[b] = [root stringByAppendingPathComponent:e];
                }
            }
        }
        QGProbe("jb app map: %lu entries", (unsigned long)map.count);
    }
    return map[bid];
}

// v0.0.84: the private UIImage icon-services API that working tweaks
// (e.g. NoBgAlbumAccess) use under roothide — argument types are unknown,
// so invoke via NSInvocation built from the runtime signature and try a
// small (format × scale) matrix. Type-correct by construction, no crash risk
// from ABI guesses.
+ (UIImage *)iconFromIconServices:(NSString *)bid {
    SEL sel = sel_registerName("_applicationIconImageForBundleIdentifier:format:scale:");
    Method m = class_getClassMethod([UIImage class], sel);
    if (!m) { QGProbe("iconsvc: selector missing"); return nil; }
    NSMethodSignature *sig = [NSMethodSignature signatureWithObjCTypes:method_getTypeEncoding(m)];
    if (sig.numberOfArguments < 4) { QGProbe("iconsvc: sig args=%lu", (unsigned long)sig.numberOfArguments); return nil; }
    // prefer the sharpest result: format may be the size variant — try a wide
    // range; scale descends first
    for (int fmt = 0; fmt <= 8; fmt++) {
        for (int sc = 3; sc >= 1; sc--) {
            @try {
                NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
                [inv setTarget:[UIImage class]];
                [inv setSelector:sel];
                [inv setArgument:&bid atIndex:2];
                for (NSUInteger i = 3; i < sig.numberOfArguments && i < 5; i++) {
                    const char *t = [sig getArgumentTypeAtIndex:i];
                    char buf[32]; memset(buf, 0, sizeof(buf));
                    switch (t[0]) {
                        case 'd': { double v = (i == 4) ? (double)sc : (double)fmt; memcpy(buf, &v, sizeof(double)); break; }
                        case 'f': { float v = (i == 4) ? (float)sc : (float)fmt; memcpy(buf, &v, sizeof(float)); break; }
                        default: { long long v = (i == 4) ? (long long)sc : (long long)fmt; memcpy(buf, &v, sizeof(long long)); break; }
                    }
                    [inv setArgument:buf atIndex:i];
                }
                [inv invoke];
                __unsafe_unretained id out = nil;
                [inv getReturnValue:&out];
                if ([out isKindOfClass:[UIImage class]]) {
                    QGProbe("iconsvc: fmt=%d scale=%d OK size=%.0fx%.0f", fmt, sc, [(UIImage *)out size].width, [(UIImage *)out size].height);
                    return out;
                }
            } @catch (__unused NSException *e) {}
        }
    }
    QGProbe("iconsvc: no combo yielded an image");
    return nil;
}

+ (UIImage *)iconForAction:(QGAction *)action {
    if (action.icon.length) {
        UIImage *custom = [UIImage systemImageNamed:action.icon];
        if (custom) return custom;
        QGProbe("custom icon not found, falling back: %s", action.icon.UTF8String);
    }
    if ([action.type isEqualToString:@"camera"]) return [UIImage systemImageNamed:@"camera"];
    if ([action.type isEqualToString:@"system"])
        return [UIImage systemImageNamed:(QGSystemActionSymbol(action.value) ?: @"gearshape")];
    if ([action.type isEqualToString:@"app"] && action.value.length) {
        // v0.1.4 memory cache first — panel opens after the first are instant
        UIImage *mem = [QGExecutor memIconForKey:action.value];
        if (mem) return mem;
        // v0.0.80 primary source: the icon cache written by the prefs bundle
        // (Preferences CAN read app icons; SpringBoard's SB/LS routes return
        // nil for jb apps on this device)
        NSString *cachePath = [NSString stringWithFormat:@"/var/mobile/Library/QuickGesture/iconcache2/%@.png", action.value];
        UIImage *cached = [UIImage imageWithContentsOfFile:cachePath];
        if (cached) {
            [QGExecutor storeIcon:cached forKey:action.value];
            return cached;
        }
        // icon services API — works under roothide where every other route dies
        UIImage *svcImg = [QGExecutor iconFromIconServices:action.value];
        if (svcImg) {
            [QGExecutor storeIcon:svcImg forKey:action.value];
            NSData *png = UIImagePNGRepresentation(svcImg);
            if (png) {
                [[NSFileManager defaultManager] createDirectoryAtPath:cachePath.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
                [png writeToFile:cachePath atomically:YES];
            }
            return svcImg;
        }
        // jb apps: read the icon straight from /var/jb/Applications (pure IO)
        NSString *jbPath = [QGExecutor jbAppPathForBundleID:action.value];
        if (jbPath.length) {
            id jinfo = [NSDictionary dictionaryWithContentsOfFile:[jbPath stringByAppendingPathComponent:@"Info.plist"]];
            id ji1 = jinfo[@"CFBundleIcons"];
            id jprim = [ji1 isKindOfClass:[NSDictionary class]] ? ji1[@"CFBundlePrimaryIcon"] : nil;
            id jfiles = [jprim isKindOfClass:[NSDictionary class]] ? jprim[@"CFBundleIconFiles"] : nil;
            NSMutableArray *jbases = [NSMutableArray array];
            if ([jfiles isKindOfClass:[NSArray class]])
                for (NSString *n in jfiles) if ([n isKindOfClass:[NSString class]]) [jbases addObject:n];
            [jbases addObject:@"AppIcon60x60"];
            for (NSString *base in jbases) {
                for (NSString *s in (NSArray *)@[@"@3x", @"@2x", @""]) {
                    NSString *p = [jbPath stringByAppendingPathComponent:[base stringByAppendingString:[s stringByAppendingString:@".png"]]];
                    UIImage *img = [UIImage imageWithContentsOfFile:p];
                    if (img) {
                        NSData *png = UIImagePNGRepresentation(img);
                        if (png) {
                            [[NSFileManager defaultManager] createDirectoryAtPath:cachePath.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
                            [png writeToFile:cachePath atomically:YES];
                        }
                        QGProbe("app icon from jb disk: %s", p.lastPathComponent.UTF8String);
                        return img;
                    }
                }
            }
            QGProbe("jb disk scan miss: %s", jbPath.UTF8String);
        }
        SBIconModel *model = [QGExecutor appIconModel];
        id icon = nil;
        if (model && [model respondsToSelector:@selector(applicationIconForBundleIdentifier:)])
            icon = [model applicationIconForBundleIdentifier:action.value];
        if (!icon && model && [model respondsToSelector:@selector(iconForDisplayIdentifier:)])
            icon = [model iconForDisplayIdentifier:action.value];
        UIImage *img = [QGExecutor imageFromIcon:icon];
        if (img) return img;
        // v0.0.74 fallback chain: SBIconModel can be nil (or miss the icon)
        // inside the panel's overlay window context — try LSApplicationProxy
        QGProbe("app icon via SBIconModel failed, model=%s trying LS proxy", model ? "YES" : "nil");
        // SBApplicationController route — SpringBoard's own app registry,
        // works where LSApplicationProxy is restricted
        Class acc = objc_getClass("SBApplicationController");
        if (acc && [acc respondsToSelector:@selector(sharedInstance)]) {
            id shared = [(id)acc sharedInstance];
            id sbapp = nil;
            if ([shared respondsToSelector:@selector(applicationWithBundleIdentifier:)])
                sbapp = [shared performSelector:@selector(applicationWithBundleIdentifier:) withObject:action.value];
            if (!sbapp && [shared respondsToSelector:@selector(applicationWithDisplayIdentifier:)])
                sbapp = [shared performSelector:@selector(applicationWithDisplayIdentifier:) withObject:action.value];
            QGProbe("icon chain: sbapp=%s", sbapp ? "YES" : "nil");
            if (sbapp && [sbapp respondsToSelector:@selector(icon)]) {
                UIImage *img2 = [QGExecutor imageFromIcon:[sbapp performSelector:@selector(icon)]];
                if (img2) return img2;
            }
        }
        // LSApplicationProxy route (class method — the workspace route can
        // return nil) + disk fallback with per-stage probes
        Class lspx = objc_getClass("LSApplicationProxy");
        id proxy = nil;
        if (lspx && [(id)lspx respondsToSelector:@selector(applicationForBundleIdentifier:)])
            proxy = [lspx performSelector:@selector(applicationForBundleIdentifier:) withObject:action.value];
        QGProbe("icon chain: proxy=%s", proxy ? "YES" : "nil");
        if (proxy && [proxy respondsToSelector:@selector(icon)]) {
            @try {
                UIImage *lsImg = [QGExecutor imageFromIcon:[proxy performSelector:@selector(icon)]];
                if (lsImg) return lsImg;
            } @catch (NSException *e) {
                QGProbe("ls proxy icon threw: %s", e.name.UTF8String);
            }
        }
        NSURL *appURL = proxy && [proxy respondsToSelector:@selector(applicationURL)] ? [proxy performSelector:@selector(applicationURL)] : nil;
        NSString *appPath = nil;
        if ([appURL isKindOfClass:[NSURL class]]) appPath = [(NSURL *)appURL path];
        else if ([appURL isKindOfClass:[NSString class]]) appPath = (NSString *)appURL;
        id info = proxy && [proxy respondsToSelector:@selector(infoDictionary)] ? [proxy performSelector:@selector(infoDictionary)] : nil;
        NSMutableArray *bases = [NSMutableArray array];
        if (info) {
            id i1 = info[@"CFBundleIcons"];
            id prim = [i1 isKindOfClass:[NSDictionary class]] ? i1[@"CFBundlePrimaryIcon"] : nil;
            id files = [prim isKindOfClass:[NSDictionary class]] ? prim[@"CFBundleIconFiles"] : nil;
            if ([files isKindOfClass:[NSArray class]])
                for (NSString *n in files) if ([n isKindOfClass:[NSString class]]) [bases addObject:n];
            if (!bases.count) [bases addObject:@"AppIcon60x60"];
        }
        QGProbe("icon disk: path=%s info=%s bases=%lu", appPath.UTF8String ?: "(nil)", info ? "YES" : "nil", (unsigned long)bases.count);
        if (appPath.length && bases.count) {
            for (NSString *base in bases) {
                for (NSString *s in (NSArray *)@[@"@3x", @"@2x", @""]) {
                    NSString *p = [appPath stringByAppendingPathComponent:[base stringByAppendingString:[s stringByAppendingString:@".png"]]];
                    UIImage *img = [UIImage imageWithContentsOfFile:p];
                    if (img) {
                        QGProbe("app icon from disk: %s", p.lastPathComponent.UTF8String);
                        return img;
                    }
                }
            }
            QGProbe("disk icon scan failed: %s", appPath.UTF8String);
        }
        QGProbe("app icon ALL paths failed: %s", action.value.UTF8String);
    }
    NSString *sym = [action.type isEqualToString:@"shortcut"] ? @"square.stack.3d.up" : @"arrow.up.forward.app";
    return [UIImage systemImageNamed:sym];
}
+ (SBIconModel *)appIconModel {
    Class mc = objc_getClass("SBIconModel");
    if (mc && [mc respondsToSelector:@selector(sharedInstance)]) return [(id)mc sharedInstance];
    Class cc = objc_getClass("SBIconController");
    if (cc && [cc respondsToSelector:@selector(sharedInstance)]) {
        id ctrl = [(id)cc sharedInstance];
        if (ctrl && [ctrl respondsToSelector:@selector(model)]) return (SBIconModel *)[ctrl model];
    }
    return nil;
}
+ (UIImage *)imageFromIcon:(id)icon {
    if (!icon) return nil;
    // v0.0.75: iOS 17 diagnosis showed generateIconImage:0 returns nil and
    // SBIconImage may not be a UIImage subclass. Probe formats + selectors;
    // if everything fails, dump the icon's image-related methods once for
    // ground truth.
    if ([icon respondsToSelector:@selector(generateIconImage:)]) {
        for (NSInteger f = 0; f <= 3; f++) {
            @try {
                id r = ((id (*)(id, SEL, long))objc_msgSend)(icon, @selector(generateIconImage:), (long)f);
                if ([r isKindOfClass:[UIImage class]]) {
                    QGProbe("genIcon fmt=%ld ok", (long)f);
                    return (UIImage *)r;
                }
            } @catch (__unused NSException *e) {}
        }
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    const char *imgSels[] = {"iconImage", "legacyIconImage", "thumbnailImage", "_iconImage", "image", "smallIconImage"};
    for (int i = 0; i < 6; i++) {
        SEL s = sel_registerName(imgSels[i]);
        if ([icon respondsToSelector:s]) {
            id r = [icon performSelector:s];
            if ([r isKindOfClass:[UIImage class]]) {
                QGProbe("icon img via %s", imgSels[i]);
                return (UIImage *)r;
            }
        }
    }
#pragma clang diagnostic pop
    static double lastDump = -999.0;
    double nowD = CACurrentMediaTime();
    if (nowD - lastDump > 60.0) {
        lastDump = nowD;
        Class c = [icon class];
        unsigned int count = 0;
        Method *ms = class_copyMethodList(c, &count);
        for (unsigned int i = 0; i < count && i < 400; i++) {
            const char *n = sel_getName(method_getName(ms[i]));
            if (strcasestr(n, "mage") || strcasestr(n, "con")) QGProbe("icon %s has %s", class_getName(c), n);
        }
        if (ms) free(ms);
    }
    return nil;
}
@end

#pragma mark - Panel

// panel presents in its own overlay window (QGPanelManager.overlayWindow)

@interface QGPanelButton : UIControl
- (instancetype)initWithAction:(QGAction *)action iconSize:(CGFloat)iconSize;
@end

@interface QGPanelView : UIView <UIGestureRecognizerDelegate, UIScrollViewDelegate>
- (instancetype)initWithActions:(NSArray<QGAction *> *)actions;
@end

@interface QGPanelManager : NSObject
+ (instancetype)shared;
- (void)showWithActions:(NSArray<QGAction *> *)actions;
- (void)dismissAnimated:(BOOL)animated;
- (BOOL)panelVisible;
@end

@implementation QGPanelButton {
    QGAction *_action;
    UIImageView *_img;
    UILabel *_lbl;
}
- (instancetype)initWithAction:(QGAction *)action iconSize:(CGFloat)iconSize {
    CGFloat itemW = iconSize + 20, itemH = iconSize + 28;
    self = [super initWithFrame:CGRectMake(0, 0, itemW, itemH)];
    if (self) {
        _action = action;
        _img = [[UIImageView alloc] initWithFrame:CGRectMake(10, 5, iconSize, iconSize)];
        _img.layer.cornerRadius = iconSize * 0.22;
        _img.layer.masksToBounds = YES;
        _img.contentMode = UIViewContentModeScaleAspectFit;
        _img.tintColor = [UIColor whiteColor];
        // sync memory-cache hit → icons appear with the panel, never pop in
        // v0.3.25: custom SF Symbol icon takes priority — the app-icon memory
        // cache must not bypass it (user report: 图标自定义失效)
        UIImage *memImg = nil;
        if (action.icon.length) memImg = [UIImage systemImageNamed:action.icon];
        else if ([action.type isEqualToString:@"system"]) memImg = [UIImage systemImageNamed:(QGSystemActionSymbol(action.value) ?: @"gearshape")];
        else if (action.value.length) memImg = [QGExecutor memIconForKey:action.value];
        if (memImg) {
            _img.image = memImg;
        } else {
            // v0.1.9 diagnostics: was the prewarm cache empty at panel time?
            static double lastMissLog = -999.0;
            double nowM = CACurrentMediaTime();
            if (nowM - lastMissLog > 0.5) {
                lastMissLog = nowM;
                QGProbe("icon memmiss %s", action.value.UTF8String ?: "?");
            }
            _img.image = [UIImage systemImageNamed:@"square.grid.2x2"];
            QGAction *captured = action;
            UIImageView *imgRef = _img;
            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                UIImage *icon = [QGExecutor iconForAction:captured];
                if (icon) [QGExecutor storeIcon:icon forKey:captured.value];
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (icon) imgRef.image = icon;
                });
            });
        }
        [self addSubview:_img];

        _lbl = [[UILabel alloc] initWithFrame:CGRectMake(0, iconSize + 7, itemW, 16)];
        _lbl.text = [action displayName];
        _lbl.font = [UIFont systemFontOfSize:11];
        _lbl.textColor = [UIColor whiteColor];
        _lbl.textAlignment = NSTextAlignmentCenter;
        _lbl.lineBreakMode = NSLineBreakByTruncatingTail;
        [self addSubview:_lbl];

        [self addTarget:self action:@selector(tapped) forControlEvents:UIControlEventTouchUpInside];
    }
    return self;
}
- (void)tapped {
    QGProbe("panel button tapped: %s value=%s", _action.type.UTF8String ?: "?", _action.value.UTF8String ?: "?");
    // v0.3.0: dismiss WITHOUT animation — the launch must not fire while the
    // panel window (or its fade-out) is still on screen, otherwise the FBS
    // transition runs without the native zoom origin (black start).
    // v0.3.12: tier0 is now the direct SC-replica call and dismissAnimated:NO
    // hides the window synchronously — the old 0.3s wait was a leftover
    // safety margin; one runloop turn is enough (dock/corner fire instantly)
    [[QGPanelManager shared] dismissAnimated:NO];
    dispatch_async(dispatch_get_main_queue(), ^{
        [QGExecutor executeAction:_action];
    });
}
@end

@implementation QGPanelView {
    NSArray<QGAction *> *_actions;
    UIVisualEffectView *_blur; // v0.0.88: invisible (alpha 0.02) full-screen catcher
    UIView *_card;
    UIVisualEffectView *_cardBlur; // v0.0.93: frosted-glass card underlay
    UIScrollView *_pager;
    UIPageControl *_dots;
    NSInteger _perPage;
    NSInteger _pageCount;
    BOOL _outsideTouch;
}
// v0.0.72: bottom-sheet panel for one-handed use — floating card anchored to
// the screen bottom, paged horizontally when actions exceed rows×cols.
// Config keys in the root dict: panelRows (1-6, default 2),
// panelHeight (pt, 0/auto = fits the row grid).
- (instancetype)initWithActions:(NSArray<QGAction *> *)actions {
    self = [super initWithFrame:[UIScreen mainScreen].bounds];
    if (self) {
        _actions = actions;
        // v0.0.88: keep the UIVisualEffectView — the ONLY view class that
        // empirically captured outside taps over apps (v0.0.86 probe: hitTest
        // -> UIVisualEffectView -> dismissed; the plain-UIView catcher of
        // 0.0.87 never got hit in-app) — but make it invisible: alpha 0.02
        // sits just above the hitTest skip threshold (alpha <= 0.01), so it
        // is imperceptible yet still touchable.
        _blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
        _blur.frame = self.bounds;
        _blur.alpha = 0.02;
        _blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:_blur];
        // v0.0.76: outside-dismiss via the plain responder chain. UIControl
        // target-action (0.0.75) and UITapGestureRecognizer (≤0.0.74) both
        // never fired for taps outside the card, while buttons inside the
        // card worked — so drop all of that machinery: touches that begin
        // outside the card and end without entering it dismiss the panel.
        (void)0;

        NSDictionary *root = [QGConfig shared].root;
        NSInteger rowsCfg = [root[@"panelRows"] integerValue];
        if (rowsCfg < 1 || rowsCfg > 6) rowsCfg = 2;
        CGFloat heightCfg = [root[@"panelHeight"] doubleValue];
        CGFloat iconCfg = [root[@"panelIconSize"] doubleValue];
        if (iconCfg < 25 || iconCfg > 96) iconCfg = 64;

        CGFloat scrW = [UIScreen mainScreen].bounds.size.width;
        CGFloat scrH = [UIScreen mainScreen].bounds.size.height;
        CGFloat itemW = iconCfg + 20, itemH = iconCfg + 28, gapX = 16, gapY = 12, pad = 18;
        CGFloat cardW = scrW - 24;
        NSInteger cols = (NSInteger)((cardW - 2 * pad + gapX) / (itemW + gapX));
        if (cols < 1) cols = 1;
        _perPage = rowsCfg * cols;
        NSInteger count = actions.count;
        _pageCount = (count + _perPage - 1) / _perPage;
        if (_pageCount < 1) _pageCount = 1;
        // the configured row count caps per-page capacity; when actions fill
        // fewer rows (single-page case) the panel shrinks to fit them
        NSInteger effRows = count < _perPage ? (count + cols - 1) / cols : rowsCfg;
        if (effRows < 1) effRows = 1;
        CGFloat dotsH = _pageCount > 1 ? 24 : 0;
        CGFloat contentH = effRows * itemH + (effRows - 1) * gapY;
        CGFloat cardH = heightCfg > 100 ? heightCfg : contentH + 2 * pad + dotsH;
        if (cardH < contentH + pad + dotsH) cardH = contentH + pad + dotsH;
        CGFloat bottomSafe = 28; // home-indicator zone

        _card = [[UIView alloc] initWithFrame:CGRectMake(12, scrH - cardH - bottomSafe, cardW, cardH)];
        // v0.0.93: frosted-glass card (the old full-screen blur style) — an
        // unclipped container casts the white glow shadow, a corner-clipped
        // dark blur underlay is the visible surface
        _card.backgroundColor = nil;
        _card.layer.cornerRadius = 26;
        // v0.0.91: inverted-color rim — a white glow reads better around the
        // dark card than a black shadow (invisible on dark app backgrounds)
        _card.layer.shadowColor = [UIColor whiteColor].CGColor;
        _card.layer.shadowOpacity = 0.55;
        _card.layer.shadowRadius = 16;
        _card.layer.shadowOffset = CGSizeMake(0, -2);
        _card.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
        _cardBlur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
        _cardBlur.frame = _card.bounds;
        _cardBlur.layer.cornerRadius = 26;
        _cardBlur.layer.masksToBounds = YES;
        _cardBlur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [_card addSubview:_cardBlur];
        [self addSubview:_card];

        CGFloat pagerH = cardH - 2 * pad - dotsH;
        CGFloat gridW = cols * itemW + (cols - 1) * gapX;
        CGFloat originX = (cardW - gridW) / 2;
        if (originX < pad) originX = pad;
        _pager = [[UIScrollView alloc] initWithFrame:CGRectMake(0, pad, cardW, pagerH)];
        _pager.pagingEnabled = _pageCount > 1;
        _pager.scrollEnabled = _pageCount > 1;
        _pager.showsHorizontalScrollIndicator = NO;
        _pager.delegate = self;
        _pager.contentSize = CGSizeMake(_pageCount * cardW, pagerH);
        [_cardBlur.contentView addSubview:_pager];

        for (NSInteger p = 0; p < _pageCount; p++) {
            UIView *page = [[UIView alloc] initWithFrame:CGRectMake(p * cardW, 0, cardW, pagerH)];
            NSInteger start = p * _perPage;
            NSInteger end = MIN(start + _perPage, count);
            for (NSInteger i = start; i < end; i++) {
                QGPanelButton *b = [[QGPanelButton alloc] initWithAction:actions[i] iconSize:iconCfg];
                NSInteger idx = i - start;
                NSInteger r = idx / cols, c = idx % cols;
                b.frame = CGRectMake(originX + c * (itemW + gapX), r * (itemH + gapY), itemW, itemH);
                // v0.2.2: NO staggered fade-in — the 0.03s-per-button delay read
                // as "icons loading one by one" (probes proved all icons were
                // mem-cached; it was purely this animation)
                b.alpha = 1;
                [page addSubview:b];
            }
            [_pager addSubview:page];
        }

        if (_pageCount > 1) {
            _dots = [[UIPageControl alloc] initWithFrame:CGRectMake(0, cardH - pad - dotsH + 2, cardW, dotsH - 4)];
            _dots.numberOfPages = _pageCount;
            _dots.currentPage = 0;
            _dots.pageIndicatorTintColor = [UIColor colorWithWhite:1 alpha:0.3];
            _dots.currentPageIndicatorTintColor = [UIColor whiteColor];
            [_dots addTarget:self action:@selector(pageChanged:) forControlEvents:UIControlEventValueChanged];
            [_cardBlur.contentView addSubview:_dots];
        }
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    }
    return self;
}
- (void)pageChanged:(UIPageControl *)pc {
    [_pager setContentOffset:CGPointMake(pc.currentPage * _pager.frame.size.width, 0) animated:YES];
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)sv {
    _dots.currentPage = (NSInteger)(sv.contentOffset.x / MAX(sv.frame.size.width, 1));
}
- (void)bgTapped:(id)sender {
    QGProbe("panel bg tapped, dismissing");
    [[QGPanelManager shared] dismissAnimated:YES];
}
// plain responder-chain dismissal (see init comment)
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)event {
    UIView *v = [super hitTest:p withEvent:event];
    static double lastHit = -999.0;
    double nowH = CACurrentMediaTime();
    if (nowH - lastHit > 1.0) {
        lastHit = nowH;
        QGProbe("panel hitTest p=%.0f,%.0f self=%.0fx%.0f -> %s", p.x, p.y, self.frame.size.width, self.frame.size.height, v ? class_getName(v.class) : "nil");
    }
    return v;
}
- (void)touchesBegan:(NSSet *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    UITouch *t = touches.anyObject;
    CGPoint p = [t locationInView:self];
    _outsideTouch = ![_card pointInside:[_card convertPoint:p fromView:self] withEvent:nil];
    if (_outsideTouch) QGProbe("panel outside touch began");
}
- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event {
    [super touchesEnded:touches withEvent:event];
    if (_outsideTouch) {
        QGProbe("panel outside touch ended -> dismiss");
        _outsideTouch = NO;
        [[QGPanelManager shared] dismissAnimated:YES];
    }
}
- (void)touchesCancelled:(NSSet *)touches withEvent:(UIEvent *)event {
    [super touchesCancelled:touches withEvent:event];
    _outsideTouch = NO;
}
// p in window (screen) coords — YES when p misses the card
- (BOOL)outsideCardScreenPoint:(CGPoint)p {
    if (!_card) return YES;
    CGRect cardF = [_card convertRect:_card.bounds toView:nil];
    return !CGRectContainsPoint(cardF, p);
}
@end

@implementation QGPanelManager {
    QGPanelView *_panel;
    UIWindow *_overlayWindow;
}
- (BOOL)panelVisible {
    return _panel != nil;
}
- (UIView *)panelView {
    return _panel;
}
+ (instancetype)shared {
    static QGPanelManager *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [QGPanelManager new]; });
    return s;
}
- (UIWindow *)overlayWindow {
    if (!_overlayWindow) {
        // iOS 17: a UIWindow only renders when attached to a UIWindowScene —
        // SpringBoard has one; fall back to plain init if not
        UIWindowScene *scene = nil;
        for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
            if ([sc isKindOfClass:[UIWindowScene class]]) { scene = (UIWindowScene *)sc; break; }
        }
        if (scene) {
            _overlayWindow = [[UIWindow alloc] initWithWindowScene:scene];
            QGProbe("panel own window with scene");
        } else {
            _overlayWindow = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
            QGProbe("panel own window NO scene");
        }
        _overlayWindow.frame = [UIScreen mainScreen].bounds;
        _overlayWindow.windowLevel = CGFLOAT_MAX; // sit above third-party DOUBLE_MAX overlays (Kayoko) — ours is created later so it wins hit-test at equal level
        _overlayWindow.backgroundColor = [UIColor clearColor];
        _overlayWindow.userInteractionEnabled = YES;
    }
    _overlayWindow.hidden = NO;
    return _overlayWindow;
}
- (void)showWithActions:(NSArray<QGAction *> *)actions {
    dispatch_async(dispatch_get_main_queue(), ^{
        // v0.2.0 self-heal: boot-time prewarm may not have run (VPN-less early
        // probes showed nothing) — fill any missing mem icons on every show
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
            int miss = 0;
            for (QGAction *a in actions) {
                if (![a.type isEqualToString:@"app"] || !a.value.length) continue;
                if ([QGExecutor memIconForKey:a.value]) continue;
                miss++;
                @try {
                    UIImage *img = [QGExecutor iconForAction:a];
                    if (img) [QGExecutor storeIcon:img forKey:a.value];
                } @catch (NSException *e) {}
            }
            QGProbe("panel selfheal miss=%d", miss);
        });
        UIWindow *own = [self overlayWindow];
        QGProbe("panel using own window scene=%d", (int)(own.windowScene != nil));
        // window dump is diagnostic noise — once per 60s at most
        static double lastWinDump = -999.0;
        double nowWin = CACurrentMediaTime();
        if (nowWin - lastWinDump > 60.0) {
            lastWinDump = nowWin;
            for (UIWindow *w in [UIApplication sharedApplication].windows)
                QGProbe("win lvl=%.0f h=%d %s f=%.0f,%.0f %.0fx%.0f", w.windowLevel, (int)w.hidden, class_getName(w.class), w.frame.origin.x, w.frame.origin.y, w.frame.size.width, w.frame.size.height);
        }
        // v0.0.59: replace the panel WITHOUT hiding the window. The old
        // dismissAnimated:NO path set _overlayWindow.hidden=YES right before
        // the new panel was added — once two fires landed within one pass
        // (double fire), every later show re-hid the window and the panel
        // went permanently invisible (gesture only vibrated).
        QGPanelView *old = _panel;
        _panel = nil;
        [old removeFromSuperview];
        QGPanelView *panel = [[QGPanelView alloc] initWithActions:actions];
        // v0.2.4: fly in from the bottom — start below the screen edge, spring
        // up into place with a fade (replaces the flat 0.2s crossfade that felt
        // stiff). transform must reset even on early completion to avoid
        // leaving the panel offset for the next show.
        panel.alpha = 0;
        CGPoint finalCenter = panel.center;
        panel.center = CGPointMake(finalCenter.x, own.bounds.size.height + panel.bounds.size.height);
        _panel = panel;
        [own addSubview:panel];
        [UIView animateWithDuration:0.32
                              delay:0
             usingSpringWithDamping:0.78
              initialSpringVelocity:1.2
                            options:UIViewAnimationOptionCurveEaseOut
                         animations:^{
            panel.alpha = 1;
            panel.center = finalCenter;
        } completion:^(BOOL finished) {
            panel.center = finalCenter;
            QGProbe("panel shown alpha=%.1f winHidden=%d", panel.alpha, (int)own.hidden);
        }];
        // haptic
        UIImpactFeedbackGenerator *gen = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
        [gen impactOccurred];
    });
}
- (void)dismissForOutsideTapAtPoint:(CGPoint)p {
    QGPanelView *panel = _panel;
    if (!panel) return;
    if (![panel outsideCardScreenPoint:p]) return;
    QGProbe("sendEvent outside tap (%.0f,%.0f) -> dismiss", p.x, p.y);
    [self dismissAnimated:YES];
}
- (void)dismissAnimated:(BOOL)animated {
    QGPanelView *panel = _panel;
    _panel = nil;
    if (!panel) return;
    void (^remove)(void) = ^{
        [panel removeFromSuperview];
        // the overlay window covers the screen at level 1000000 — if it stays
        // visible it swallows every touch after the panel closes (screen freeze)
        // v0.0.59: only hide when no new panel took over — a late animated
        // dismiss completion must not kill a freshly shown panel
        if (_panel == nil) _overlayWindow.hidden = YES;
    };
    if (animated) {
        [UIView animateWithDuration:0.18 animations:^{ panel.alpha = 0; } completion:^(BOOL f) { remove(); }];
    } else remove();
}
@end

// v0.0.91: lock state — cache every isUILocked answer SpringBoard produces
// (the direct sharedInstance/isUILocked call never suppressed anything: no
// "suppressed: ui locked" probe ever fired while locked; if sharedInstance is
// nil here we fall back to the cached answer)
static BOOL QGLastIsUILocked = NO;
%hook SBLockScreenManager
- (BOOL)isUILocked {
    BOOL r = %orig;
    QGLastIsUILocked = r;
    return r;
}
%end
static BOOL QGUIsLocked(void) {
    id lockMgr = [%c(SBLockScreenManager) sharedInstance];
    if (lockMgr && [lockMgr respondsToSelector:@selector(isUILocked)]) {
        BOOL r = ((BOOL (*)(id, SEL))objc_msgSend)(lockMgr, @selector(isUILocked));
        QGLastIsUILocked = r;
        return r;
    }
    return QGLastIsUILocked;
}
// v0.0.94: a panel left open must not surface on the lock screen after wake —
// dismiss it the moment the device locks (lockstate fires on lock AND unlock;
// dismissing on both is harmless since no panel survives the lock)
static void QGLockStateCallback(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([[QGPanelManager shared] panelVisible]) {
            QGProbe("lockstate -> dismiss panel");
            [[QGPanelManager shared] dismissAnimated:NO];
        }
    });
}
__attribute__((constructor)) static void QGRegisterLockStateObserver(void) {
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                    NULL, QGLockStateCallback,
                                    CFSTR("com.apple.springboard.lockstate"),
                                    NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
}
// v0.0.91: NC / app-switcher / control-center surfaces deliver their touches
// to their own window (SBMainSwitcherWindow lvl=5 etc. — probe-proven) —
// corner tracking must not even START there
static BOOL QGOverlayTouchWindow(UIWindow *w) {
    NSString *cn = NSStringFromClass(w.class);
    return [cn containsString:@"Switcher"] || [cn containsString:@"ControlCenter"] || [cn containsString:@"CCUI"];
}
// v0.0.92: control center is hosted in SBControlCenterWindow (lvl 1080) —
// hidden everywhere except while CC is open (probe-dumped), so window
// visibility is a safe CC state test
static BOOL QGControlCenterVisible(void) {
    for (UIWindow *w in [UIApplication sharedApplication].windows) {
        if (w.hidden) continue;
        NSString *cn = NSStringFromClass(w.class);
        if ([cn containsString:@"ControlCenter"] || [cn containsString:@"CCUI"]) return YES;
    }
    return NO;
}
// v0.0.92 diagnostics: multitask and in-app foreground BOTH keep
// SBMainSwitcherWindow unhidden (probe-dumped) — multitask gating dropped
// (user: 先不做了)

#pragma mark - Corner zone (v0.3.35)

static void QGCornerZoneParams(CGSize size, CGFloat *outH, CGFloat *outPct) {
    NSDictionary *root = [QGConfig shared].root;
    CGFloat h = [root[@"cornerZoneHeight"] doubleValue];
    if (h < 20 || h > 300) h = 50;
    CGFloat pct = [root[@"cornerZoneSide"] doubleValue];
    if (pct < 5 || pct > 50) pct = 25;
    if (outH) *outH = h;
    if (outPct) *outPct = pct;
}

static NSString *QGCornerKeyInRect(CGPoint p, CGSize size) {
    if (size.width < 100) return nil;
    CGFloat h = 0, pct = 0;
    QGCornerZoneParams(size, &h, &pct);
    if (p.y <= size.height - h) return nil;
    if (p.x < size.width * pct / 100.0) return @"cornerLeft";
    if (p.x > size.width * (100.0 - pct) / 100.0) return @"cornerRight";
    return nil;
}

// v0.3.39: corner gestures store their actions INSIDE segments[]; the old
// actionsForKey: check always returned 0 here, so the persistent zone veto
// never fired and the system home/switcher gesture kept stealing corner swipes.
// Read root directly (no extra ensureFresh calls in this hot touch path).
static BOOL QGCornerHasActions(NSString *key) {
    id v = [QGConfig shared].root[key];
    if (![v isKindOfClass:[NSDictionary class]]) return NO;
    id en = v[@"enabled"];
    if ([en isKindOfClass:[NSNumber class]] && ![(NSNumber *)en boolValue]) return NO;
    id segs = v[@"segments"];
    if (![segs isKindOfClass:[NSArray class]]) return NO;
    for (id s in segs) {
        if (![s isKindOfClass:[NSDictionary class]]) continue;
        id arr = s[@"actions"];
        if ([arr isKindOfClass:[NSArray class]] && [(NSArray *)arr count] > 0) return YES;
    }
    return NO;
}

// v0.3.35: block the system home/switcher gesture for ANY touch starting in a
// configured corner zone, even if our own tracking later aborts it (arc swipe).
static BOOL QGSystemGestureBlockedInZone(CGPoint location) {
    if (![QGConfig shared].masterEnabled) return NO;
    if (QGUIsLocked() || QGControlCenterVisible()) return NO;
    NSString *key = QGCornerKeyInRect(location, [UIScreen mainScreen].bounds.size);
    if (!key) return NO;
    return QGCornerHasActions(key);
}

// v0.3.35: human thumbs arc — left hand arcs left, right hand arcs right.
// Give the natural direction a much wider horizontal tolerance.
// v0.3.39: ONE shared limit for both the abort path and the fire path. The old
// abort used allowed*1.25 while fire used allowed, leaving a 25% dead band
// where the swipe was neither aborted nor fired (system gesture stayed vetoed
// the whole way — felt like a dead swipe). Non-natural drift tightened slightly
// so a clearly diagonal drag is handed back to the system instead.
static CGFloat QGCornerAllowedDX(NSString *key, CGFloat startX, CGFloat curX, CGFloat maxUp) {
    BOOL natural = ([key isEqualToString:@"cornerLeft"] && curX < startX) ||
                   ([key isEqualToString:@"cornerRight"] && curX > startX);
    return maxUp * (natural ? 1.6 : 0.85) + (natural ? 50.0 : 26.0);
}

#pragma mark - Dispatch

static void QGHaptic(void) {
    UIImpactFeedbackGenerator *gen = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [gen impactOccurred];
}

// v0.3.39: "recent corner activity" window, written ONLY when a tracked corner
// touch ends (QGTrackCornerTouches). QGDispatchActions used to write it for
// dock/icon/panel gestures too — a dock swipe then suppressed the switcher and
// vetoed the system gesture manager for 0.35s, swallowing corner triggers
// right afterwards and making the desktop feel stuck.
static double QGLastCornerActionTime = -999.0;
static BOOL QGCornerTouchActive(void); // defined below (touch tracking)
// v0.3.36: the system switcher reveal lands 3-15ms AFTER our corner fire
// (probes: "win setHidden SBMainSwitcherWindow h=0 active=0 recent=0" then
// h=1 ~10ms later — the visible home-screen bounce). Cover that trailing
// animation with a short recent window, without touching the launch hooks
// that caused the ScreenCore conflict.
static BOOL QGCornerRecentlyActive(void) {
    return (CACurrentMediaTime() - QGLastCornerActionTime) < 0.35;
}
// v0.3.34: veto from the moment a corner touch is tracked, and release as soon
// as it ends or aborts. Delaying veto until >10pt (v0.3.32/33) let the system
// home/switcher gesture begin first, cancelling our touch (~30-50ms in) and
// bringing up the app switcher / backgrounding before the second touch could
// fire. SC conflict was proven to come from the launch probe hooks removed in
// v0.3.33, NOT from this veto — so no time window tail is needed either.
static BOOL QGCornerVetoActive(void) {
    return QGCornerTouchActive();
}

static void QGDispatchActions(NSArray<QGAction *> *actions) {
    if (!actions.count) return;
    // v0.0.91: lock screen must never trigger gestures
    BOOL uiLocked = QGUIsLocked();
    static double lastLockProbe = -999.0;
    double nowLk = CACurrentMediaTime();
    if (nowLk - lastLockProbe > 2.0) {
        lastLockProbe = nowLk;
        QGProbe("lockcheck direct=%d cached=%d", (int)uiLocked, (int)QGLastIsUILocked);
    }
    if (uiLocked) {
        QGProbe("dispatch suppressed: ui locked");
        return;
    }
    if (QGControlCenterVisible()) {
        QGProbe("dispatch suppressed: control center visible");
        return;
    }
    // v0.3.39: do NOT write QGLastCornerActionTime here (corner-only state).
    // v0.0.77: the panel is a SpringBoard-process window — while an app is
    // foreground, iOS routes touches to the app process, so the panel can't
    // be tapped there. Any gesture while the panel is open dismisses it.
    if ([[QGPanelManager shared] panelVisible]) {
        QGProbe("panel open -> dismiss on new gesture");
        [[QGPanelManager shared] dismissAnimated:NO];
    }
    QGProbe("dispatch actions=%lu first=%s/%s", (unsigned long)actions.count,
            [((QGAction *)actions.firstObject).type UTF8String] ?: "?",
            [((QGAction *)actions.firstObject).value UTF8String] ?: "?");
    QGHaptic();
    if (actions.count == 1) {
        [QGExecutor executeAction:actions.firstObject];
    } else {
        [[QGPanelManager shared] showWithActions:actions];
    }
}

static void QGDispatchGestureKey(NSString *key) {
    // v0.3.30: per-gesture switch (dockUp/dockLeft/dockRight/icon:<bid>)
    if (![QGConfig.shared gestureEnabledForKey:key]) {
        QGProbe("dispatch gesture %s disabled, skip", key.UTF8String ?: "?");
        return;
    }
    NSArray *acts = [QGConfig.shared actionsForKey:key];
    QGProbe("dispatch gesture %s actions=%lu", key.UTF8String ?: "?", (unsigned long)acts.count);
    QGDispatchActions(acts);
}

static void QGDispatchCorner(NSString *key, CGFloat percent) {
    // v0.3.30: per-gesture switch (cornerLeft/cornerRight)
    if (![QGConfig.shared gestureEnabledForKey:key]) {
        QGProbe("corner dispatch %s disabled, skip", key.UTF8String ?: "?");
        return;
    }
    NSArray *segs = [QGConfig.shared segmentsForCorner:key];
    NSMutableString *thr = [NSMutableString string];
    for (NSDictionary *seg in segs) {
        NSNumber *p = seg[@"percent"];
        if (![p isKindOfClass:[NSNumber class]]) continue;
        [thr appendFormat:@"%.0f%% ", p.doubleValue];
    }
    QGProbe("corner dispatch %s percent=%.1f segs=%lu thresholds=[%s]", key.UTF8String ?: "?", percent, (unsigned long)segs.count, thr.UTF8String);
    for (NSDictionary *seg in segs) {
        if (percent >= [seg[@"percent"] doubleValue]) {
            id arr = seg[@"actions"];
            if ([arr isKindOfClass:[NSArray class]]) {
                NSMutableArray<QGAction *> *acts = [NSMutableArray array];
                for (NSDictionary *d in arr) { QGAction *a = [QGAction fromDict:d]; if (a) [acts addObject:a]; }
                QGDispatchActions(acts);
            }
            return;
        }
    }
}

// v0.3.39: removed QGCornerGesture — an unused UIGestureRecognizer subclass
// (never instantiated since corner tracking moved to UIWindow sendEvent:).
// It carried a second, conflicting set of zone/arc thresholds (25% sides,
// bottom 72%, dx < maxUp*0.8) that no longer matched the live sendEvent path.

#pragma mark - Attachment helpers

static void QGAttachDockGestures(UIView *dockView) {
    if (objc_getAssociatedObject(dockView, QGTag)) return;
    objc_setAssociatedObject(dockView, QGTag, @YES, OBJC_ASSOCIATION_RETAIN);
    QGProbe("attach dock on %s frame=%.0f,%.0f,%.0f,%.0f", class_getName(dockView.class),
            dockView.frame.origin.x, dockView.frame.origin.y, dockView.frame.size.width, dockView.frame.size.height);
    QGLog(@"attach dock gestures on %@", dockView);
    for (NSNumber *dirNum in @[@(UISwipeGestureRecognizerDirectionUp), @(UISwipeGestureRecognizerDirectionLeft), @(UISwipeGestureRecognizerDirectionRight)]) {
        UISwipeGestureRecognizer *sw = [[UISwipeGestureRecognizer alloc] initWithTarget:dockView action:@selector(qg_dockSwipe:)];
        sw.direction = (UISwipeGestureRecognizerDirection)dirNum.integerValue;
        sw.numberOfTouchesRequired = 1;
        [dockView addGestureRecognizer:sw];
    }
}

// Corner gestures via sendEvent tracking — immune to recognizer competition
// (system home-bar / ScreenCore gestures otherwise steal the touch after ~2pt)
static NSMutableDictionary *QGCornerTouches; // NSString(touch ptr) -> @{key, x, y, max}

static NSString *QGTouchKey(UITouch *t) {
    return [NSString stringWithFormat:@"%p", t];
}

static BOOL QGCornerTouchActive(void) {
    return QGCornerTouches.count > 0;
}

// v0.0.63: the "swipe up from home bar -> app goes background" gesture runs
// through SBFluidSwitcherGestureManager's homeGestureBottomEdgeRecognizer.
// Grabber-tongue suppression only covers the switcher path — short fast corner
// swipes still hit the home path. Disable that recognizer while a corner touch
// is tracked, restore shortly after.
static UIGestureRecognizer *g_homeEdgeRec = nil;
static void QGSetHomeEdgeRecognizerEnabled(BOOL enabled, const char *why) {
    UIGestureRecognizer *r = g_homeEdgeRec;
    if (![r isKindOfClass:[UIGestureRecognizer class]] || r.enabled == enabled) return;
    r.enabled = enabled;
    QGProbe("edge rec %s -> enabled=%d %s", why, (int)enabled, class_getName([r class]));
}
static void QGReenableHomeEdgeRecognizer(void) {
    // v0.3.36: one physical swipe is tracked twice (both SpringBoard windows
    // see it). The first touch's cancellation used to re-enable the home-edge
    // recognizer 0.15s later, while the second touch was still swiping —
    // letting the system home gesture begin mid-swipe (desktop bounce).
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (QGCornerTouches.count > 0 || QGCornerRecentlyActive()) {
            QGReenableHomeEdgeRecognizer();
            return;
        }
        QGSetHomeEdgeRecognizerEnabled(YES, "corner done");
    });
}

static void QGTrackCornerTouches(UIEvent *event) {
    if (!QGCornerTouches) QGCornerTouches = [NSMutableDictionary new];
    for (UITouch *t in [event allTouches]) {
        NSString *tk = QGTouchKey(t);
        UIWindow *w = t.window;
        CGFloat W = w.bounds.size.width, H = w.bounds.size.height;
        if (W < 100) continue;
        CGPoint p = [t locationInView:w];
        // v0.3.35: shared zone helper (same geometry used by the system-gesture
        // block and the debug overlay), plus natural arc tolerance
        NSString *key = QGCornerKeyInRect(p, CGSizeMake(W, H));
        if (t.phase == UITouchPhaseBegan) {
            // v0.0.91: touches on NC / app-switcher / control-center surfaces
            // arrive in their own window — never track corners there, and
            // never on the lock screen (user: 不要触发, not just defer)
            if (QGOverlayTouchWindow(w) || QGUIsLocked() || QGControlCenterVisible()) continue;
            // v0.3.39: track ONLY corners that actually have configured
            // segment actions — same predicate as the persistent zone veto.
            // Otherwise a plain tap in an unused corner would disarm the
            // home-edge recognizer and suppress the switcher for 0.35s.
            if (key && [QGConfig shared].masterEnabled && QGCornerHasActions(key)) {
                QGCornerTouches[tk] = @{@"key": key, @"x": @(p.x), @"y": @(p.y), @"max": @0.0};
                QGProbe("corner began %s start=%.0f,%.0f win=%s", key.UTF8String, p.x, p.y, class_getName(w.class));
                // v0.3.34: disarm the home-edge recognizer immediately so the
                // system home gesture cannot cancel our touch before we fire
                QGSetHomeEdgeRecognizerEnabled(NO, "corner began");
            }
        } else if (t.phase == UITouchPhaseMoved) {
            NSDictionary *st = QGCornerTouches[tk];
            if (!st) continue;
            NSString *k = st[@"key"];
            CGFloat startX = [st[@"x"] doubleValue];
            CGFloat up = [st[@"y"] doubleValue] - p.y;
            CGFloat maxUp = MAX([st[@"max"] doubleValue], up);
            CGFloat dx = p.x - startX;
            CGFloat allowed = QGCornerAllowedDX(k, startX, p.x, maxUp);
            // v0.3.39: only abort on an unmistakable horizontal drag or a
            // downward pull. Same `allowed` as the fire check — no dead band.
            // Natural left/right arcs are tolerated so they are never handed
            // back to the system home gesture mid-swipe.
            if ((maxUp > 10 && fabs(dx) > allowed) || up < -30) {
                QGProbe("corner abort %s max=%.0f dx=%.0f limit=%.0f", k.UTF8String, maxUp, dx, allowed);
                [QGCornerTouches removeObjectForKey:tk];
                QGReenableHomeEdgeRecognizer();
                continue;
            }
            QGCornerTouches[tk] = @{@"key": k, @"x": st[@"x"], @"y": st[@"y"], @"max": @(maxUp)};
            if (((NSInteger)maxUp) % 60 < 3) QGProbe("corner move %s up=%.0f dx=%.0f", k.UTF8String, maxUp, dx);
        } else if (t.phase == UITouchPhaseEnded || t.phase == UITouchPhaseCancelled) {
            NSDictionary *st = QGCornerTouches[tk];
            [QGCornerTouches removeObjectForKey:tk];
            // v0.3.36: mark the end of a tracked corner swipe so the trailing
            // system switcher reveal (3-15ms later) stays suppressed.
            if (st) QGLastCornerActionTime = CACurrentMediaTime();
            QGReenableHomeEdgeRecognizer();
            if (!st) continue;
            NSString *k = st[@"key"];
            CGFloat startX = [st[@"x"] doubleValue];
            CGFloat maxUp = [st[@"max"] doubleValue];
            CGFloat dx = p.x - startX;
            CGFloat allowed = QGCornerAllowedDX(k, startX, p.x, maxUp);
            BOOL actionable = maxUp >= 40 && fabs(dx) <= allowed;
            if (actionable) {
                CGFloat percent = maxUp / H * 100.0;
                QGProbe("corner fire %s max=%.0f dx=%.0f limit=%.0f percent=%.1f phase=%d", k.UTF8String, maxUp, dx, allowed, percent, (int)t.phase);
                dispatch_async(dispatch_get_main_queue(), ^{ QGDispatchCorner(k, percent); });
            } else {
                QGProbe("corner fail %s max=%.0f dx=%.0f limit=%.0f phase=%d", k.UTF8String, maxUp, dx, allowed, (int)t.phase);
            }
        }
    }
}

#pragma mark - Dock swipe handler category

@implementation UIView (QuickGesture)
- (void)qg_dockSwipe:(UISwipeGestureRecognizer *)gr {
    NSString *key = nil;
    switch (gr.direction) {
        case UISwipeGestureRecognizerDirectionUp: key = @"dockUp"; break;
        case UISwipeGestureRecognizerDirectionLeft: key = @"dockLeft"; break;
        case UISwipeGestureRecognizerDirectionRight: key = @"dockRight"; break;
        default: break;
    }
    if (key && ![QGConfig shared].masterEnabled) return; // v0.3.13 master switch
    if (key) {
        QGProbe("dock swipe fired: %s", key.UTF8String);
        QGDispatchGestureKey(key);
    }
}
@end

#pragma mark - Hooks

// iOS 16/17: dock is SBDockView (SBIconDockView is pre-16). Hook both for safety.
%hook SBDockView
- (void)layoutSubviews {
    %orig;
    QGAttachDockGestures((UIView *)self);
}
%end

%hook SBIconDockView
- (void)layoutSubviews {
    %orig;
    QGAttachDockGestures((UIView *)self);
}
%end

// corner tracking on every SpringBoard window (SBWindow, SCGestureOverlayWindow, ...)
%hook UIWindow
- (void)sendEvent:(UIEvent *)event {
    // track BEFORE %orig so the suppression state is ready when system
    // gesture recognizers receive the same touch during %orig
    if (event.allTouches.count) {
        QGTrackCornerTouches(event);
        // v0.0.83: routing truth — which window does each touch belong to?
        static double lastWinProbe = -999.0;
        double nowW = CACurrentMediaTime();
        if (nowW - lastWinProbe > 2.0) {
            lastWinProbe = nowW;
            UITouch *t = event.allTouches.anyObject;
            if (t && t.window)
                QGProbe("sendEvent touch win=%s lvl=%.0f phase=%ld", class_getName(t.window.class), t.window.windowLevel, (long)t.phase);
        }
    }
    %orig;
    // v0.0.88: in-app outside-tap dismissal. Over a foreground app the touch
    // is routed to the app's _UISystemGestureWindow and never hit-tests into
    // our overlay (plain-view catcher empirically fails there), but sendEvent
    // still sees it. t.view is valid post-delivery: skip touches that landed
    // on the panel itself (the responder chain closes those on touch end, so
    // taps-through to home-screen icons below are unaffected).
    if (event.allTouches.count) {
        QGPanelManager *pm = [QGPanelManager shared];
        if (pm.panelVisible) {
            for (UITouch *t in event.allTouches) {
                if (t.phase != UITouchPhaseBegan) continue;
                UIView *pv = pm.panelView;
                if (t.view && pv && [t.view isDescendantOfView:pv]) continue;
                [pm dismissForOutsideTapAtPoint:[t locationInView:t.window]];
                break;
            }
        }
    }
    // v0.3.31: removed QGDumpGRAncestorsPost — a per-touch ancestor-chain +
    // recognizer-list walk that ran on EVERY sendEvent, including through the
    // respring/boot animation window. Pure diagnostics, no longer needed.
}
%end

// v0.0.77: icon pan delegate — begins ONLY for a clear vertical up-swipe on
// an icon WITH a configured gesture.
//
// v0.3.31 (critical): ALL three delegate gates + the touch-level capture now
// require the icon to actually have configured actions. Without this the pan
// began on EVERY icon (direction check only), locked out same-chain gestures
// exclusively, and the touch capture force-failed every recognizer on the
// chain — which killed ScreenCore's gestures and its debug toggle entirely
// (confirmed by the Lite build, which has no corner hooks at all).
// Unconfigured icons are now fully transparent to the system.
@interface QGIconPanDelegate : NSObject <UIGestureRecognizerDelegate>
@end
@implementation QGIconPanDelegate
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gr {
    if (![QGConfig shared].masterEnabled) return NO; // v0.3.13 master switch
    UIView *v = gr.view;
    // jiggle mode: never begin — the icon drag gesture must stay free
    if ([v respondsToSelector:@selector(qg_iconEditing)] && [(id)v qg_iconEditing]) return NO;
    // v0.3.31: no configured actions on this icon → never begin, never compete
    if (![v respondsToSelector:@selector(qg_iconConfigured)] || ![(id)v qg_iconConfigured]) return NO;
    CGPoint t = [(UIPanGestureRecognizer *)gr translationInView:v];
    // v0.3.27: humans cannot swipe perfectly vertical — accept up to ~45°
    return t.y < -6 && fabs(t.x) < fabs(t.y);
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gr shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    // v0.3.31: exclusivity ONLY on icons with configured actions
    UIView *v = gr.view;
    if (![v respondsToSelector:@selector(qg_iconConfigured)] || ![(id)v qg_iconConfigured]) return YES;
    return NO; // v0.0.95: block page swipe / icon drag once begun
}
// v0.3.26: the priority flip — system pan/swipe gestures must wait for ours
// to fail. (Delegate form of requireGestureRecognizerToFail, applied per-touch.)
// v0.3.31: only on icons with configured actions — otherwise this stalls every
// third-party pan (ScreenCore) behind our pan's failure evaluation.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gr shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)other {
    UIView *v = gr.view;
    if (![v respondsToSelector:@selector(qg_iconConfigured)] || ![(id)v qg_iconConfigured]) return NO;
    const char *n = class_getName(other.class);
    if (strstr(n, "Swipe") || strstr(n, "Pan")) return YES;
    return NO;
}
@end
static QGIconPanDelegate *qgIconPanDelegate;

// v0.3.39: per-icon-view touch state — declared OUTSIDE the Logos %hook block.
@interface QGIconTouchState : NSObject
@property (nonatomic) CGPoint start;
@property (nonatomic, assign) UITouch *touch;
@property (nonatomic) BOOL armed;
@property (nonatomic) BOOL configured;
@property (nonatomic) double beganAt;
@end
@implementation QGIconTouchState
@end
static const char *kQGIconTouchStateKey = "qg_icon_touch_state";
static QGIconTouchState *QGIconStateForView(UIView *v) {
    QGIconTouchState *st = objc_getAssociatedObject(v, kQGIconTouchStateKey);
    if (!st) {
        st = [QGIconTouchState new];
        objc_setAssociatedObject(v, kQGIconTouchStateKey, st, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return st;
}
static void QGIconStateClear(QGIconTouchState *st) {
    st.armed = NO;
    st.configured = NO;
    st.touch = nil;
}

// v0.0.73: home-screen icon swipe-up gestures, per-app configured under the
// config key "icon:<bundleIdentifier>" (edited in Prefs → 主屏图标手势).
// v0.0.95: cancelsTouchesInView=YES — the vertical up-swipe on an icon is
// ours: the home page swipe and icon drag get their touches cancelled once
// the pan begins. Horizontal page swipes never begin our pan (delegate gate),
// so normal paging is untouched.
%hook SBIconView
- (void)layoutSubviews {
    %orig;
    if (self.tag == 0x515147) return;
    // dock icons: walk the superview chain for a Dock container (SBDockView)
    // — more reliable than class ancestry on iOS 17
    for (UIView *v = self; v; v = v.superview) {
        if (strstr(class_getName(v.class), "Dock")) return;
    }
    self.tag = 0x515147;
    if (!qgIconPanDelegate) qgIconPanDelegate = [QGIconPanDelegate new];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(qg_iconPan:)];
    pan.cancelsTouchesInView = YES; // v0.0.95: block page swipe / icon drag for our swipes
    pan.delegate = qgIconPanDelegate;
    [self addGestureRecognizer:pan];
}
%new
- (BOOL)qg_iconEditing {
    id ic = [self respondsToSelector:@selector(iconController)] ? [(id)self iconController] : nil;
    if (ic && [ic respondsToSelector:@selector(isEditing)]) return [(id)ic isEditing];
    Class sc = objc_getClass("SBIconController");
    id shared = sc && [sc respondsToSelector:@selector(sharedInstance)] ? [(id)sc sharedInstance] : nil;
    if (shared && [shared respondsToSelector:@selector(isEditing)]) return [(id)shared isEditing];
    return NO;
}
%new
// v0.3.31: does THIS icon have a live gesture? (enabled + non-empty actions)
// Cached on the view per touch session — touchesMoved evaluates it at ~60Hz,
// and the bid resolve + config lookup must not run on every move event.
- (BOOL)qg_iconConfigured {
    for (UIView *v = self; v; v = v.superview) {
        if (strstr(class_getName(v.class), "Dock")) return NO; // dock icons: own gestures
    }
    if ([self qg_iconEditing]) return NO;
    id icon = [self respondsToSelector:@selector(icon)] ? [(id)self icon] : nil;
    NSString *bid = nil;
    if (icon) {
        if ([icon respondsToSelector:@selector(applicationIdentifier)]) bid = [icon performSelector:@selector(applicationIdentifier)];
        if (!bid.length && [icon respondsToSelector:@selector(applicationBundleID)]) bid = [icon performSelector:@selector(applicationBundleID)];
        if (!bid.length) {
            id app = [icon respondsToSelector:@selector(application)] ? [icon performSelector:@selector(application)] : nil;
            if (app && [app respondsToSelector:@selector(applicationIdentifier)]) bid = [app performSelector:@selector(applicationIdentifier)];
        }
    }
    if (!bid.length) return NO;
    NSString *gKey = [NSString stringWithFormat:@"icon:%@", bid];
    if (![[QGConfig shared] gestureEnabledForKey:gKey]) return NO;
    return [[QGConfig shared] actionsForKey:gKey].count > 0;
}
%new
// v0.3.27: shared fire path — dock check, bundleID resolve, execute
- (void)qg_fireIconSwipe {
    // dock icons are covered by the dock gestures — runtime check (the view
    // may not be inside the dock yet at install time)
    for (UIView *v = self; v; v = v.superview) {
        if (strstr(class_getName(v.class), "Dock")) return;
    }
    if ([self qg_iconEditing]) return; // jiggle-mode drags must not fire actions
    id icon = [self respondsToSelector:@selector(icon)] ? [(id)self icon] : nil;
    NSString *bid = nil;
    if (icon) {
        if ([icon respondsToSelector:@selector(applicationIdentifier)]) bid = [icon performSelector:@selector(applicationIdentifier)];
        if (!bid.length && [icon respondsToSelector:@selector(applicationBundleID)]) bid = [icon performSelector:@selector(applicationBundleID)];
        if (!bid.length) {
            id app = [icon respondsToSelector:@selector(application)] ? [icon performSelector:@selector(application)] : nil;
            if (app && [app respondsToSelector:@selector(applicationIdentifier)]) bid = [app performSelector:@selector(applicationIdentifier)];
        }
    }
    if (!bid.length) return; // folder/widget icons etc.
    NSString *gKey = [NSString stringWithFormat:@"icon:%@", bid];
    // v0.3.30: per-gesture switch (icon:<bid>)
    if (![[QGConfig shared] gestureEnabledForKey:gKey]) {
        QGProbe("icon gesture %s disabled, skip", gKey.UTF8String);
        return;
    }
    NSArray<QGAction *> *actions = [[QGConfig shared] actionsForKey:gKey];
    if (!actions.count) return;
    QGProbe("icon gesture fired: %s actions=%lu", bid.UTF8String, (unsigned long)actions.count);
    QGHaptic();
    if (actions.count == 1) {
        [QGExecutor executeAction:actions.firstObject];
    } else {
        [[QGPanelManager shared] showWithActions:actions];
    }
}
%new
- (void)qg_iconPan:(UIPanGestureRecognizer *)gr {
    if (gr.state != UIGestureRecognizerStateEnded) return;
    CGPoint t = [gr translationInView:self];
    // v0.3.27: fire threshold matches the begin gate, ~45° tolerance
    if (t.y > -10 || fabs(t.x) > fabs(t.y) * 1.2) return; // must be a clear up-swipe
    [self qg_fireIconSwipe];
}

// v0.3.27 touch-level capture — the last resort against the page pan: gesture
// competition is decided by begin-order, which a human swipe with horizontal
// drift keeps losing. Capture the touch ON the icon view instead: as soon as
// the finger shows clear upward intent (dy>10pt, dx < dy*1.2 ≈ 40°), force-
// FAIL every competing recognizer on the icon and its host chain and track
// the swipe to the touch's end ourselves. Our own pan path stays as the
// primary route (it cancels touches on begin → touch tracking stops → no
// double fire; when the touch path arms first, the pan is force-failed).
// v0.3.39: PER-ICON-VIEW touch state (QGIconTouchState declared above the
// %hook). The old file-level globals were shared by every SBIconView, so a
// second finger or a neighbour icon's touch overwrote the first icon's start
// point / armed flag — wrong action fired, or a plain tap got swallowed.
// NOTE: plain hooks (NOT %new) — SBIconView inherits UIView's touch methods,
// hooking them keeps %orig alive so the normal tap-to-open chain is intact
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    QGIconTouchState *st = QGIconStateForView(self);
    // stale guard: a lost ended/cancelled event must not wedge this icon forever
    if (!st.touch || CACurrentMediaTime() - st.beganAt > 5.0) {
        UITouch *t = touches.anyObject;
        st.touch = t;
        st.beganAt = CACurrentMediaTime();
        st.start = [t locationInView:self];
        st.armed = NO;
        // v0.3.31: evaluate ONCE per touch — icons without configured actions
        // are fully transparent (no force-failing of SC/system recognizers)
        st.configured = [self qg_iconConfigured];
    }
    %orig;
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    %orig;
    QGIconTouchState *st = QGIconStateForView(self);
    UITouch *t = st.touch;
    if (!t || ![touches containsObject:t] || !st.configured) return;
    CGPoint p = [t locationInView:self];
    CGFloat dy = st.start.y - p.y;
    CGFloat dx = fabs(p.x - st.start.x);
    if (!st.armed && dy > 10 && dx < dy * 1.2) {
        st.armed = YES;
        QGProbe("icon touch armed dy=%.0f dx=%.0f", dy, dx);
    }
    if (st.armed) {
        for (UIView *v = self; v; v = v.superview) {
            for (UIGestureRecognizer *g in v.gestureRecognizers) {
                if (g.state == UIGestureRecognizerStatePossible) g.state = UIGestureRecognizerStateFailed;
            }
        }
    }
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    %orig;
    QGIconTouchState *st = QGIconStateForView(self);
    UITouch *t = st.touch;
    BOOL fire = st.armed && st.configured && t && [touches containsObject:t];
    CGPoint start = st.start;
    QGIconStateClear(st);
    if (!fire) return;
    CGPoint p = [t locationInView:self];
    CGFloat dy = start.y - p.y;
    CGFloat dx = fabs(p.x - start.x);
    if (dy > 10 && dx < dy * 1.2) [self qg_fireIconSwipe];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    %orig;
    // our pan began (cancelsTouchesInView) or another recognizer won — stop tracking
    QGIconStateClear(QGIconStateForView(self));
}
%end

// suppress the app switcher while a corner swipe is in progress — otherwise a
// long corner swipe opens both our action and the switcher
%hook SBFluidSwitcherGestureRecognizer
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (QGCornerTouchActive()) {
        QGProbe("suppress switcher (began)");
        self.state = UIGestureRecognizerStateFailed;
        return;
    }
    %orig;
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (QGCornerTouchActive()) {
        self.state = UIGestureRecognizerStateFailed;
        return;
    }
    %orig;
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (QGCornerTouchActive()) {
        self.state = UIGestureRecognizerStateFailed;
        return;
    }
    %orig;
}
%end

// the switcher opens by revealing SBMainSwitcherWindow — block the reveal while
// a corner touch is in progress (reveal happens mid-swipe, before our fire) AND
// during the short trailing window after the swipe ends (v0.3.36: probes showed
// a 3-15ms reveal/dismiss flash right after corner fire = desktop bounce)
%hook SBMainSwitcherWindow
- (void)setHidden:(BOOL)hidden {
    if (!hidden && (QGCornerVetoActive() || QGCornerRecentlyActive())) {
        QGProbe("suppress switcher window reveal cur_hidden=%d active=%d recent=%d", (int)self.hidden, (int)QGCornerTouchActive(), (int)QGCornerRecentlyActive());
        return;
    }
    %orig;
}
%end

// the switcher is driven by SBFluidSwitcherViewController's gesture manager —
// drop its gesture events entirely while a corner touch is active or recent.
// IMPORTANT: begin/update/end must be dropped symmetrically — dropping begin
// but allowing end throws NSInternalInconsistencyException (safe mode)
%hook SBFluidSwitcherViewController
- (void)handleFluidSwitcherGestureManager:(id)manager didBeginGesture:(id)gesture {
    if (QGCornerVetoActive() || QGCornerRecentlyActive()) {
        QGProbe("suppress fluid switcher gesture begin");
        return;
    }
    %orig;
}
- (void)handleFluidSwitcherGestureManager:(id)manager didUpdateGesture:(id)gesture {
    if (QGCornerVetoActive() || QGCornerRecentlyActive()) {
        QGProbe("suppress fluid switcher gesture update");
        return;
    }
    %orig;
}
- (void)handleFluidSwitcherGestureManager:(id)manager didEndGesture:(id)gesture {
    if (QGCornerVetoActive() || QGCornerRecentlyActive()) {
        QGProbe("suppress fluid switcher gesture end");
        return;
    }
    %orig;
}
%end

// cut the switcher chain at its source — SBGrabberTongue's pull gesture feeds
// SBFluidSwitcherGestureManager; suppressing here avoids inconsistent state
%hook SBGrabberTongue
- (void)_handlePullGesture:(id)gesture {
    // v0.3.36: pull events keep arriving every 16ms after our touch ends;
    // let the recent window swallow those too so they can't trigger the reveal
    if (QGCornerVetoActive() || QGCornerRecentlyActive()) {
        QGProbe("suppress grabber tongue pull");
        return;
    }
    %orig;
}
- (void)_pullGestureEnded:(id)gesture {
    if (QGCornerVetoActive() || QGCornerRecentlyActive()) {
        QGProbe("suppress grabber tongue end");
        return;
    }
    %orig;
}
%end

%hook SBFluidSwitcherGestureManager
// capture the edge recognizers so corner tracking can disable them
// v0.0.65: VALIDATE isKindOfClass:UIGestureRecognizer — configureIndirect...
// returned an SBMainDisplaySystemGestureManager, and setting .enabled on it
// crashed SpringBoard into safe mode
// v0.0.66: REMOVED the _setUpGestureRecognizers fallback — actively calling
// configureIndirect... outside init trips an SBSystemGestureManager assertion
// ("addGestureRecognizer:withType:") and crashes. Passive capture only.
- (id)homeGestureBottomEdgeRecognizer {
    id r = %orig;
    if (r && [r isKindOfClass:[UIGestureRecognizer class]] && r != g_homeEdgeRec) {
        g_homeEdgeRec = r;
        QGProbe("captured homeGestureBottomEdgeRecognizer: %s", class_getName([r class]));
    }
    return r;
}
- (void)grabberTongueEndedPulling:(id)tongue withDistance:(double)distance andVelocity:(double)velocity andGesture:(id)gesture {
    if (QGCornerVetoActive() || QGCornerRecentlyActive()) {
        QGProbe("suppress tongue ended pulling d=%.0f v=%.0f", distance, velocity);
        return;
    }
    %orig;
}
// v0.0.67: the "swipe up from home bar -> go home" gesture's delegate is this
// manager (it implements the delegate callbacks). Veto edge/home pan
// recognizers while a corner touch is tracked — stops the app from dropping
// to the home screen BEFORE the gesture starts. Standard UIKit signature,
// %orig guaranteed (shouldBeginImpl=1 in the dump).
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gr {
    if ((QGCornerVetoActive() || QGCornerRecentlyActive()) && [gr isKindOfClass:[UIPanGestureRecognizer class]]) {
        const char *cn = class_getName([gr class]);
        if (strcasestr(cn, "ome") || strcasestr(cn, "dge") || strcasestr(cn, "an")) {
            QGProbe("veto shouldBegin %s", cn);
            return NO;
        }
    }
    return %orig;
}
%end

// v0.0.68: the real veto point — the system gesture manager decides per-touch
// whether the home-bar system gestures (go home / switcher) may receive it.
// Signatures verified from runtime dump: B@0:8{CGPoint=dd} (+B for UCB variant).
// While a corner touch is tracked (or just was), the system gesture gets
// NOTHING — the touch belongs to QuickGesture.
%hook SBMainDisplaySystemGestureManager
- (BOOL)shouldSystemGestureReceiveTouchWithLocation:(CGPoint)location {
    BOOL zone = QGSystemGestureBlockedInZone(location);
    if (zone || QGCornerVetoActive()) {
        QGProbe("veto sys gesture touch (%.0f,%.0f) zone=%d", location.x, location.y, (int)zone);
        return NO;
    }
    return %orig;
}
- (BOOL)shouldSystemGestureReceiveTouchWithLocation:(CGPoint)location ignoringUCB:(BOOL)ucb {
    BOOL zone = QGSystemGestureBlockedInZone(location);
    if (zone || QGCornerVetoActive()) {
        QGProbe("veto sys gesture touch ucb (%.0f,%.0f) zone=%d", location.x, location.y, (int)zone);
        return NO;
    }
    return %orig;
}
%end

// evidence: find the real switcher reveal path — log window mutations on
// Switcher-named windows, plus any window revealed while a corner touch is active
%hook UIWindow
- (void)setHidden:(BOOL)hidden {
    NSString *cn = NSStringFromClass(self.class);
    BOOL isSwitcher = [cn containsString:@"Switcher"];
    if (isSwitcher || (!hidden && QGCornerVetoActive())) {
        QGProbe("win setHidden %s h=%d active=%d recent=%d", cn.UTF8String, (int)hidden, (int)QGCornerTouchActive(), (int)QGCornerRecentlyActive());
    }
    %orig;
}
- (void)setAlpha:(CGFloat)alpha {
    NSString *cn = NSStringFromClass(self.class);
    if ([cn containsString:@"Switcher"]) {
        QGProbe("win setAlpha %s a=%.2f active=%d recent=%d", cn.UTF8String, alpha, (int)QGCornerTouchActive(), (int)QGCornerRecentlyActive());
    }
    %orig;
}
- (void)setFrame:(CGRect)frame {
    NSString *cn = NSStringFromClass(self.class);
    if ([cn containsString:@"Switcher"]) {
        QGProbe("win setFrame %s y=%.0f h=%.0f active=%d recent=%d", cn.UTF8String, frame.origin.y, frame.size.height, (int)QGCornerTouchActive(), (int)QGCornerRecentlyActive());
    }
    %orig;
}
%end

// iOS 17 home-bar gesture candidate — same suppression policy
%hook SBGrabberGestureRecognizer
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (QGCornerTouchActive()) {
        QGProbe("suppress grabber (began)");
        self.state = UIGestureRecognizerStateFailed;
        return;
    }
    %orig;
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (QGCornerTouchActive()) {
        self.state = UIGestureRecognizerStateFailed;
        return;
    }
    %orig;
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (QGCornerTouchActive()) {
        self.state = UIGestureRecognizerStateFailed;
        return;
    }
    %orig;
}
%end

// v0.3.32: REMOVED the SCGestureOverlayWindow / KayokoOverlayWindow hitTest
// hooks. Forcing hitTest to return nil in the bottom corners stole touches
// from ScreenCore's overlay (its gesture chain and debug layer), which broke
// all SC gestures after toggling SC debug mode. Our own corner tracking runs
// in UIWindow sendEvent: before %orig and does not depend on hitTest, so it
// keeps working without hijacking SC's window.

// v0.3.33: REMOVED the FBSSystemService / SBUIController / SBMainWorkspace
// log-only probe hooks. Even though they always called %orig, replacing the
// IMP of methods ScreenCore also hooks (notably SBUIController
// activateApplication:fromIcon:location:activationSettings:actions:, which SC
// calls when toggling its debug mode) trips SC's hook integrity check and
// disables all SC gestures on debug toggle. Our Tier 0 launch uses the
// persisted windowScene setting idx and the FBS fallback, so no SC template
// hook is needed.

// v0.3.4: probe the three in-process launch handlers SBMainWorkspace exposes.
// ScreenCore launches by calling one of these DIRECTLY inside the SpringBoard
// process (its 0x57314 helper hooks all three statically), while our FBS Tier 1
// pays an XPC hop + FrontBoard queue first. Log-only — %orig always runs — so
// we can see the full native chain (icon taps, FBS launches, ScreenCore
// launches) and which handler + args the fast path uses.
#pragma mark - Zone debug overlay (v0.3.35)

// Visualises the configured corner zones + segment thresholds, like ScreenCore's
// gesture debug overlay. Never receives touches (hitTest -> nil).
@interface QGZoneDebugWindow : UIWindow
@end
@implementation QGZoneDebugWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event { return nil; }
@end

static QGZoneDebugWindow *g_zoneDebugWin = nil;

static void QGZoneDebugRefresh(void) {
    BOOL on = [[QGConfig shared].root[@"debugZone"] boolValue];
    QGProbe("zone debug refresh on=%d", (int)on);
    if (!on) {
        if (g_zoneDebugWin) { g_zoneDebugWin.hidden = YES; g_zoneDebugWin = nil; }
        QGProbe("zone debug off");
        return;
    }
    UIApplication *app = [UIApplication sharedApplication];
    if (!app) return;
    CGSize scr = [UIScreen mainScreen].bounds.size;
    if (scr.width < 100) return;
    QGZoneDebugWindow *win = g_zoneDebugWin;
    if (!win) {
        // v0.3.36: iOS 17 renders a UIWindow ONLY when it is attached to a
        // UIWindowScene (same as QGPanelManager's overlayWindow). initWithFrame:
        // left windowScene nil, so the v0.3.35 overlay never appeared.
        UIWindowScene *scene = nil;
        for (UIScene *sc in [app connectedScenes]) {
            if ([sc isKindOfClass:[UIWindowScene class]]) { scene = (UIWindowScene *)sc; break; }
        }
        if (scene) win = [[QGZoneDebugWindow alloc] initWithWindowScene:scene];
        else win = [[QGZoneDebugWindow alloc] initWithFrame:CGRectMake(0, 0, scr.width, scr.height)];
        QGProbe("zone debug window created scene=%d", (int)(win.windowScene != nil));
        win.windowLevel = UIWindowLevelStatusBar + 1000;
        win.userInteractionEnabled = NO;
        win.backgroundColor = [UIColor clearColor];
        g_zoneDebugWin = win;
    }
    win.frame = CGRectMake(0, 0, scr.width, scr.height);
    win.hidden = NO;
    for (UIView *v in [win.subviews copy]) [v removeFromSuperview];
    UIView *canvas = [[UIView alloc] initWithFrame:win.bounds];
    canvas.backgroundColor = [UIColor clearColor];
    canvas.userInteractionEnabled = NO;
    [win addSubview:canvas];

    CGFloat h = 0, pct = 0;
    QGCornerZoneParams(scr, &h, &pct);
    CGFloat wZone = scr.width * pct / 100.0;
    for (NSString *key in @[@"cornerLeft", @"cornerRight"]) {
        BOOL left = [key isEqualToString:@"cornerLeft"];
        CGRect r = CGRectMake(left ? 0 : scr.width - wZone, scr.height - h, wZone, h);
        UIView *box = [[UIView alloc] initWithFrame:r];
        box.backgroundColor = [[UIColor redColor] colorWithAlphaComponent:0.20];
        box.layer.borderColor = [UIColor redColor].CGColor;
        box.layer.borderWidth = 2;
        [canvas addSubview:box];

        UILabel *tag = [[UILabel alloc] initWithFrame:CGRectMake(r.origin.x + 6, r.origin.y + 4, r.size.width - 12, 18)];
        tag.text = [NSString stringWithFormat:@"%@  H=%.0fpt W=%.0f%%", left ? @"L" : @"R", h, pct];
        tag.textColor = [UIColor whiteColor];
        tag.font = [UIFont boldSystemFontOfSize:11];
        tag.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.5];
        [canvas addSubview:tag];

        for (NSDictionary *seg in [[QGConfig shared] segmentsForCorner:key]) {
            CGFloat p = [seg[@"percent"] doubleValue];
            if (p <= 0 || p > 100) continue;
            CGFloat y = scr.height - scr.height * p / 100.0;
            UIView *line = [[UIView alloc] initWithFrame:CGRectMake(r.origin.x, y, r.size.width, 1.5)];
            line.backgroundColor = [UIColor yellowColor];
            [canvas addSubview:line];
            UILabel *lab = [[UILabel alloc] initWithFrame:CGRectMake(r.origin.x + 4, y - 16, r.size.width - 8, 15)];
            lab.text = [NSString stringWithFormat:@"%.0f%%", p];
            lab.textColor = [UIColor yellowColor];
            lab.font = [UIFont systemFontOfSize:10];
            [canvas addSubview:lab];
        }
    }
    UILabel *banner = [[UILabel alloc] initWithFrame:CGRectMake(8, 44, scr.width - 16, 22)];
    banner.text = [NSString stringWithFormat:@"QuickGesture 区域调试  H=%.0fpt W=%.0f%%", h, pct];
    banner.textColor = [UIColor whiteColor];
    banner.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.65];
    banner.font = [UIFont boldSystemFontOfSize:11];
    banner.textAlignment = NSTextAlignmentCenter;
    [canvas addSubview:banner];
    QGProbe("zone debug shown h=%.0f pct=%.0f scene=%d lvl=%.0f hidden=%d",
            h, pct, (int)(win.windowScene != nil), win.windowLevel, (int)win.hidden);
}

// v0.3.45: cache the single SBRingerControl instance SpringBoard creates at
// boot. It has no +sharedInstance on iOS 16+, and this hook only touches its
// own initializer (no global IMP replacement, so no ScreenCore-style clash).
%group QGRingerGroup
%hook SBRingerControl
- (id)initWithBannerManager:(id)arg1 soundController:(id)arg2 { // iOS 16+
    id r = %orig;
    QGSetRingerControl(r);
    return r;
}
- (id)initWithHUDController:(id)arg1 soundController:(id)arg2 { // iOS 15-
    id r = %orig;
    QGSetRingerControl(r);
    return r;
}
%end
%end

%ctor {
    %init;
    if (objc_getClass("SBRingerControl")) %init(QGRingerGroup);
    [QGConfig shared]; // warm up + register darwin observer
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ QGZoneDebugRefresh(); });
    // v0.2.0: run the runtime scan twice — early probes are lost while the
    // phone reconnects VPN right after respring (0.1.9: scan+prewarm all lost)
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ QGScanLaunchAPIs(); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(30 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ QGScanLaunchAPIs(); });
    // v0.3.44: after a respring, re-connect the VPN config QuickGesture last
    // opened (only if still enabled and not already active).
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ QGVPNRestoreIfNeeded(); });
    // v0.2.1: boot-time icon prewarm must run LATE — off-main UIImage calls
    // throw during early boot (+5s failed silently, +31s proven safe). This
    // kills the remaining first-panel-open stagger (self-heal is the backstop).
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(45 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ QGPrewarmIcons([QGConfig shared].root); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(120 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ QGPrewarmIcons([QGConfig shared].root); });
    QGProbe("ctor: loaded, SBDockView=%s SBIconDockView=%s SBWindow=%s fluidSwitcher=%s grabber=%s msWin=%s msVC=%s fsVC=%s",
            NSClassFromString(@"SBDockView") ? "YES" : "NO",
            NSClassFromString(@"SBIconDockView") ? "YES" : "NO",
            NSClassFromString(@"SBWindow") ? "YES" : "NO",
            NSClassFromString(@"SBFluidSwitcherGestureRecognizer") ? "YES" : "NO",
            NSClassFromString(@"SBGrabberGestureRecognizer") ? "YES" : "NO",
            NSClassFromString(@"SBMainSwitcherWindow") ? "YES" : "NO",
            NSClassFromString(@"SBMainSwitcherViewController") ? "YES" : "NO",
            NSClassFromString(@"SBFluidSwitcherViewController") ? "YES" : "NO");
    // dump real window/view class names after SpringBoard settles
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!QGProbeEnabled()) return; // v0.3.39: boot diagnostics only with the switch on
        for (UIWindow *w in [UIApplication sharedApplication].windows) {
            QGProbe("win: %s %.0fx%.0f", class_getName(w.class), w.bounds.size.width, w.bounds.size.height);
            for (UIView *v in w.subviews)
                QGProbe("  L1: %s", class_getName(v.class));
        }
        QGProbe("scan: SBIconDockView=%s SBDockView=%s SBStackView=%s",
                NSClassFromString(@"SBIconDockView") ? "YES" : "NO",
                NSClassFromString(@"SBDockView") ? "YES" : "NO",
                NSClassFromString(@"SBStackView") ? "YES" : "NO");
        // dump SBMainWorkspace launch-related instance methods once
        Class ws = objc_getClass("SBMainWorkspace");
        id wsi = ws && class_getClassMethod(ws, @selector(sharedInstance)) ? ((id (*)(id, SEL))objc_msgSend)(ws, @selector(sharedInstance)) : nil;
        if (wsi) {
            unsigned int n = 0;
            Method *ms = class_copyMethodList([wsi class], &n);
            for (unsigned int i = 0; i < n && i < 40; i++) {
                const char *nm = sel_getName(method_getName(ms[i]));
                if (strstr(nm, "pen") || strstr(nm, "ctivat") || strstr(nm, "aunch"))
                    QGProbe("sbws method: %s", nm);
            }
            free(ms);
        } else {
            QGProbe("sbws dump: no sharedInstance");
        }
    });
    QGLog(@"loaded");
}
