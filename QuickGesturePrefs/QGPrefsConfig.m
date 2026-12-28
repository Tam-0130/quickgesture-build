#import "QGCompat.h"

static NSString * const kPrefsBundleID = @"com.quickgesture.tweak";
static NSString * const kDarwinName = @"com.quickgesture.tweak/prefschanged";
static NSString * const kConfigKey = @"config";

// v0.3.39: runtime probe switch shared by every QGPROBE call site in this bundle
#ifdef QG_DEBUG
static int g_qgPrefsProbeOn = 0;
BOOL QGPrefsProbeOn(void) { return __atomic_load_n(&g_qgPrefsProbeOn, __ATOMIC_RELAXED) != 0; }
void QGPrefsProbeSetOn(BOOL on) { __atomic_store_n(&g_qgPrefsProbeOn, on ? 1 : 0, __ATOMIC_RELAXED); }
#endif

@implementation QGPrefsConfig

+ (instancetype)shared {
    static QGPrefsConfig *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [QGPrefsConfig new]; [s load]; });
    return s;
}

- (instancetype)init {
    self = [super init];
    if (self) [self load];
    return self;
}

- (void)load {
    QGPROBE("config load begin");
    CFPreferencesAppSynchronize((__bridge CFStringRef)kPrefsBundleID);
    NSString *json = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)kConfigKey, (__bridge CFStringRef)kPrefsBundleID));
    NSMutableDictionary *cfg = [NSMutableDictionary dictionary];
    if (json.length) {
        NSData *data = [(NSString *)json dataUsingEncoding:NSUTF8StringEncoding];
        id obj = [NSJSONSerialization JSONObjectWithData:data
                                                 options:NSJSONReadingMutableContainers | NSJSONReadingMutableLeaves
                                                   error:nil];
        if ([obj isKindOfClass:[NSMutableDictionary class]]) cfg = obj;
    }
    self.config = cfg;
    QGPrefsProbeSetOn([cfg[@"debugProbe"] boolValue]);
    QGPROBE("config load done, count=%lu", (unsigned long)self.config.count);
    // warm the icon cache for configured apps on every prefs visit
    [self cacheIconsForConfiguredApps];
}

- (void)save {
    NSData *data = [NSJSONSerialization dataWithJSONObject:self.config options:0 error:nil];
    if (!data) return;
    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    QGPrefsProbeSetOn([self.config[@"debugProbe"] boolValue]);
    CFPreferencesSetAppValue((__bridge CFStringRef)kConfigKey, (__bridge CFStringRef)json, (__bridge CFStringRef)kPrefsBundleID);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kPrefsBundleID);
    // v0.3.3: CFPreferences reads go permanently nil inside SpringBoard on this
    // device (probes: every gesture-thread read nil) — write a plain JSON copy
    // to a fixed path that the tweak reads directly (same dir as iconcache2,
    // which already works from this process)
    // v0.3.38: the file MUST land BEFORE the darwin notification. Posting first
    // made SpringBoard reload the stale JSON, so the zone overlay was hidden (or
    // drawn with old params) on every slider/save until the row was tapped again.
    [[NSFileManager defaultManager] createDirectoryAtPath:@"/var/mobile/Library/QuickGesture" withIntermediateDirectories:YES attributes:nil error:nil];
    [data writeToFile:@"/var/mobile/Library/QuickGesture/config.json" atomically:YES];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), (__bridge CFStringRef)kDarwinName, NULL, NULL, YES);
    // keep the icon cache warm for every app referenced by the config
    [self cacheIconsForConfiguredApps];
}

#pragma mark - icon cache (shared with the SpringBoard tweak)

+ (NSString *)iconCacheDir {
    // must match the SpringBoard tweak's cache dir (iconcache2 since v0.0.86)
    return @"/var/mobile/Library/QuickGesture/iconcache2";
}

// enumerate once, cache every requested bundleID in one pass
+ (UIImage *)iconSvcForBundleID:(NSString *)bid {
    // the private UIImage icon-services API (works under roothide; same
    // route the tweak panel uses) — NSInvocation from the runtime signature
    SEL sel = sel_registerName("_applicationIconImageForBundleIdentifier:format:scale:");
    Method m = class_getClassMethod([UIImage class], sel);
    if (!m) return nil;
    NSMethodSignature *sig = [NSMethodSignature signatureWithObjCTypes:method_getTypeEncoding(m)];
    if (sig.numberOfArguments < 4) return nil;
    for (int sc = 3; sc >= 1; sc--) {
        for (int fmt = 0; fmt < 3; fmt++) {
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
                if ([out isKindOfClass:[UIImage class]]) return out;
            } @catch (__unused NSException *e) {}
        }
    }
    return nil;
}

+ (void)cacheIconsForBundleIDs:(NSArray<NSString *> *)bids {
    if (!bids.count) { QGPROBE("iconcache: nothing to cache"); return; }
    NSString *dir = [self iconCacheDir];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:dir]) {
        NSError *mkErr = nil;
        [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:&mkErr];
        QGPROBE("iconcache mkdir: %s", mkErr.localizedDescription.UTF8String ?: "ok");
    }
    NSMutableSet *want = [NSMutableSet setWithArray:bids];
    NSUInteger written = 0;
    for (LSApplicationProxy *p in [LSApplicationWorkspace.defaultWorkspace allInstalledApplications]) {
        if (![p isKindOfClass:[LSApplicationProxy class]]) continue;
        NSString *bid = p.applicationIdentifier;
        if (!bid.length || ![want containsObject:bid]) continue;
        [want removeObject:bid];
        NSString *path = [dir stringByAppendingPathComponent:[bid stringByAppendingString:@".png"]];
        if ([fm fileExistsAtPath:path]) { written++; continue; }
        UIImage *icon = [self iconSvcForBundleID:bid];
        if (!icon) {
            @try {
                id r = [p performSelector:@selector(icon)];
                if ([r isKindOfClass:[UIImage class]]) icon = (UIImage *)r;
            } @catch (__unused NSException *e) { icon = nil; }
        }
        if (!icon) continue;
        NSData *png = UIImagePNGRepresentation(icon);
        if (png) {
            NSError *wErr = nil;
            if ([png writeToFile:path options:NSDataWritingAtomic error:&wErr]) written++;
            else QGPROBE("iconcache write %s failed: %s", bid.UTF8String, wErr.localizedDescription.UTF8String ?: "?");
        }
        if (!want.count) break;
    }
    QGPROBE("iconcache done: written=%lu missing=%lu", (unsigned long)written, (unsigned long)want.count);
}

- (void)cacheIconsForConfiguredApps {
    NSMutableSet *bids = [NSMutableSet set];
    for (NSString *key in self.config) {
        id d = self.config[key];
        if (![d isKindOfClass:[NSDictionary class]]) continue;
        id arr = d[@"actions"];
        if (![arr isKindOfClass:[NSArray class]]) continue;
        for (id a in arr) {
            if (![a isKindOfClass:[NSDictionary class]]) continue;
            if (![a[@"type"] isEqualToString:@"app"]) continue;
            NSString *v = a[@"value"];
            if (v.length) [bids addObject:v];
        }
    }
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        [QGPrefsConfig cacheIconsForBundleIDs:bids.allObjects];
    });
}

- (void)cacheAllAppIcons {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSMutableArray *bids = [NSMutableArray array];
        for (LSApplicationProxy *p in [LSApplicationWorkspace.defaultWorkspace allInstalledApplications]) {
            if ([p isKindOfClass:[LSApplicationProxy class]] && p.applicationIdentifier.length)
                [bids addObject:p.applicationIdentifier];
        }
        [QGPrefsConfig cacheIconsForBundleIDs:bids];
    });
}

- (NSMutableDictionary *)gestureDictForKey:(NSString *)key create:(BOOL)create {
    NSMutableDictionary *d = self.config[key];
    if (![d isKindOfClass:[NSMutableDictionary class]]) {
        if (!create) return nil;
        d = [NSMutableDictionary dictionary];
        self.config[key] = d;
    }
    return d;
}

- (NSMutableArray *)actionsArrayForKey:(NSString *)key create:(BOOL)create {
    NSMutableDictionary *d = [self gestureDictForKey:key create:create];
    if (!d) return nil;
    NSMutableArray *arr = d[@"actions"];
    if (![arr isKindOfClass:[NSMutableArray class]]) {
        if (!create) return nil;
        arr = [NSMutableArray array];
        d[@"actions"] = arr;
    }
    return arr;
}

- (NSMutableArray *)segmentsArrayForKey:(NSString *)key create:(BOOL)create {
    NSMutableDictionary *d = [self gestureDictForKey:key create:create];
    if (!d) return nil;
    NSMutableArray *arr = d[@"segments"];
    if (![arr isKindOfClass:[NSMutableArray class]]) {
        if (!create) return nil;
        arr = [NSMutableArray array];
        d[@"segments"] = arr;
    }
    return arr;
}

- (NSString *)summaryForKey:(NSString *)key {
    if ([key hasPrefix:@"corner"]) {
        NSMutableArray *segs = [self segmentsArrayForKey:key create:NO];
        if (segs.count == 0) return @"未配置";
        return [NSString stringWithFormat:@"%lu 个分段", (unsigned long)segs.count];
    }
    NSMutableArray *acts = [self actionsArrayForKey:key create:NO];
    if (acts.count == 0) return @"未配置";
    NSMutableArray *labels = [NSMutableArray array];
    for (NSDictionary *a in acts) [labels addObject:QGActionLabel(a)];
    if (labels.count == 1) return labels.firstObject;
    return [NSString stringWithFormat:@"%lu 个动作（面板）", (unsigned long)labels.count];
}

@end
