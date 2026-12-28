#import "QGCompat.h"

// v0.3.13: ScreenCore-style custom cells, fully self-managed.
// - instantiated by PL via -initWithStyle:reuseIdentifier:specifier:
// - read/write QGPrefsConfig directly (the prefs process owns the config)
// - the specifier's min/max/key properties drive the slider; save on release

static CGFloat QGClamp(NSString *key, CGFloat n) {
    CGFloat mn = 0, mx = 0;
    if ([key isEqualToString:@"cornerZoneHeight"])      { mn = 20;  mx = 300; }
    else if ([key isEqualToString:@"cornerZoneSide"])    { mn = 5;   mx = 50;  }
    else if ([key isEqualToString:@"panelRows"])         { mn = 1;   mx = 6;   }
    else if ([key isEqualToString:@"panelIconSize"])     { mn = 25;  mx = 96;  }
    else if ([key isEqualToString:@"panelHeight"])       { mn = 120; mx = 600; }
    else return n;
    if (n < mn) n = mn;
    if (n > mx) n = mx;
    return n;
}

static CGFloat QGDefaultFor(NSString *key) {
    if ([key isEqualToString:@"cornerZoneHeight"])  return 50;
    if ([key isEqualToString:@"cornerZoneSide"])    return 25;
    if ([key isEqualToString:@"panelRows"])         return 2;
    if ([key isEqualToString:@"panelIconSize"])     return 64;
    if ([key isEqualToString:@"panelHeight"])       return 240;
    return 0;
}

// nearest presented view controller up the responder chain (for alerts)
static UIViewController *QGCellViewController(UIView *v) {
    UIResponder *r = v;
    while (r) {
        if ([r isKindOfClass:[UIViewController class]]) return (UIViewController *)r;
        r = r.nextResponder;
    }
    return nil;
}

#pragma mark - slider cell

@interface QGSliderCell () {
    PSSpecifier *_spec;
    UILabel *_title;
    UISlider *_slider;
    UILabel *_value;
}
- (void)qgSliderChanged;
- (void)qgSliderReleased;
- (void)qgPromptValue:(UILongPressGestureRecognizer *)lp;
- (void)qgRefreshValue;
- (void)qgHideForeign;
@end

@implementation QGSliderCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid specifier:(PSSpecifier *)spec {
    // unique id per specifier — PL's shared reuse pools cross-contaminate cell
    // types (a slider cell reused for a link row shows stale/blank content).
    // No reuse: every row builds fresh (settings tables are tiny).
    NSString *uniqueRid = [NSString stringWithFormat:@"qgslider_%@", [spec propertyForKey:@"key"] ?: @""];
    self = [super initWithStyle:style reuseIdentifier:uniqueRid specifier:spec];
    if (self) {
        _spec = spec;
        self.selectionStyle = UITableViewCellSelectionStyleNone;

        _title = [UILabel new];
        _title.font = [UIFont systemFontOfSize:16];
        _title.text = spec.name;
        [_title sizeToFit];
        [self.contentView addSubview:_title];

        _slider = [UISlider new];
        _slider.minimumValue = [[spec propertyForKey:@"min"] doubleValue];
        _slider.maximumValue = [[spec propertyForKey:@"max"] doubleValue];
        [_slider addTarget:self action:@selector(qgSliderChanged) forControlEvents:UIControlEventValueChanged];
        [_slider addTarget:self action:@selector(qgSliderReleased) forControlEvents:UIControlEventTouchUpOutside | UIControlEventTouchUpInside | UIControlEventTouchCancel];
        [_slider addTarget:self action:@selector(qgSliderDown) forControlEvents:UIControlEventTouchDown];
        [self.contentView addSubview:_slider];

        _value = [UILabel new];
        _value.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightRegular];
        _value.textColor = [UIColor secondaryLabelColor];
        _value.textAlignment = NSTextAlignmentRight;
        [self.contentView addSubview:_value];

        [self qgRefreshValue];
        self.accessibilityHint = @"长按可直接输入数值";

        UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(qgPromptValue:)];
        lp.minimumPressDuration = 0.6;
        lp.cancelsTouchesInView = NO; // never kill the slider's touch mid-drag
        [self addGestureRecognizer:lp]; // on the CELL, not the slider — keeps slider drags clean

        [self qgLayout]; // v0.3.22: layout NOW — layoutSubviews may never fire in PL
        QGPROBE("slider init key=%s cell=%dx%d content=%dx%d", ((NSString *)[_spec propertyForKey:@"key"] ?: @"?").UTF8String,
                (int)self.frame.size.width, (int)self.frame.size.height,
                (int)self.contentView.frame.size.width, (int)self.contentView.frame.size.height);
    }
    return self;
}

- (void)qgLayout {
    // v0.3.22 probe evidence: slider frame valid & visible, yet super hitTest
    // returns nil at the slider's own coords → PL marked the custom cell (or
    // its contentView) userInteractionEnabled=NO. Re-enable on every layout.
    self.userInteractionEnabled = YES;
    self.contentView.userInteractionEnabled = YES;
    CGRect b = self.contentView.bounds;
    CGFloat tw = _title.frame.size.width;
    CGFloat vw = 56;
    CGFloat slX = 16 + tw + 10;
    CGFloat slW = b.size.width - 16 - vw - 10 - slX;
    if (slW < 90) { slW = 90; slX = b.size.width - 16 - vw - 10 - slW; }
    _title.frame = CGRectMake(16, (b.size.height - _title.frame.size.height) / 2, tw, _title.frame.size.height);
    _value.frame = CGRectMake(b.size.width - 16 - vw, (b.size.height - 18) / 2, vw, 18);
    _slider.frame = CGRectMake(slX, (b.size.height - 30) / 2, slW, 30);
    [self qgHideForeign];
    [self.contentView bringSubviewToFront:_slider];
    _slider.userInteractionEnabled = YES;
}

- (void)qgHideForeign {
    // PL drops internal subviews (UITableViewLabel title, etc.) into the cell
    // — hide everything that isn't ours. Fires from three hooks because PL may
    // add/re-show its content at any point (init, configure, reuse, layout).
    for (UIView *v in self.contentView.subviews)
        if (v != _title && v != _slider && v != _value && v.hidden == NO) v.hidden = YES;
}

- (void)didAddSubview:(UIView *)subview {
    [super didAddSubview:subview];
    // never hide the contentView itself — it arrives via didAddSubview BEFORE
    // our own views exist (that hid entire rows in v0.3.16-18)
    if (subview == self.contentView) return;
    if (subview != _title && subview != _slider && subview != _value) subview.hidden = YES;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    dispatch_async(dispatch_get_main_queue(), ^{ [self qgHideForeign]; });
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self qgLayout];
    static BOOL laid = NO;
    if (!laid) {
        laid = YES;
        QGPROBE("slider layoutSubviews DID run: content=%.0fx%.0f slider=(%.0f,%.0f,%.0f,%.0f)",
                self.contentView.bounds.size.width, self.contentView.bounds.size.height,
                _slider.frame.origin.x, _slider.frame.origin.y, _slider.frame.size.width, _slider.frame.size.height);
    }
}

// hit-test probe: who actually receives touches on this row?
// v0.3.24: PL defeats every normal fix (super hitTest returns nil even at the
// slider's own coords, and it re-poisons interaction flags) — bypass it and
// resolve touches ourselves.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (![self pointInside:point withEvent:event]) return nil;
    CGPoint sp = [_slider convertPoint:point fromView:self];
    if (!_slider.hidden && _slider.userInteractionEnabled && [_slider pointInside:sp withEvent:event]) return _slider;
    return self;
}

- (void)qgRefreshValue {
    NSString *key = [_spec propertyForKey:@"key"];
    NSNumber *v = QGPrefsConfig.shared.config[key];
    CGFloat n = ([v isKindOfClass:[NSNumber class]] && v.doubleValue > 0) ? v.doubleValue : QGDefaultFor(key);
    _slider.value = n;
    _value.text = [NSString stringWithFormat:@"%.0f", n];
}

- (void)qgSliderDown {
    QGPROBE("slider TOUCH DOWN");
}

- (void)qgSliderChanged {
    NSString *key = [_spec propertyForKey:@"key"];
    CGFloat n = round(_slider.value);
    QGPrefsConfig.shared.config[key] = @(n);
    _value.text = [NSString stringWithFormat:@"%.0f", n];
}

- (void)qgSliderReleased {
    [QGPrefsConfig.shared save];
}

// topmost presented VC from the key window — fallback when the responder
// chain walk fails (PL wraps controllers in ways QGCellViewController misses)
static UIViewController *QGTopmostViewController(void) {
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if (!w.isKeyWindow) continue;
            UIViewController *vc = w.rootViewController;
            while (vc.presentedViewController) vc = vc.presentedViewController;
            return vc;
        }
    }
    return nil;
}

// long-press → clamped manual entry (SC sc_promptForSliderValue concept)
- (void)qgPromptValue:(UILongPressGestureRecognizer *)lp {
    if (lp.state != UIGestureRecognizerStateBegan) return;
    NSString *key = [_spec propertyForKey:@"key"];
    CGFloat mn = [[_spec propertyForKey:@"min"] doubleValue];
    CGFloat mx = [[_spec propertyForKey:@"max"] doubleValue];
    UIViewController *vc = QGCellViewController(self);
    QGPROBE("slider LP began key=%s vc=%s", key.UTF8String ?: "?", vc ? NSStringFromClass(vc.class).UTF8String : "nil");
    if (!vc) vc = QGTopmostViewController();
    if (!vc || !key.length) { QGPROBE("slider LP abort: no vc/key"); return; }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:_spec.name
        message:[NSString stringWithFormat:@"范围 %.0f - %.0f", mn, mx]
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.text = [_value.text copy];
        f.keyboardType = UIKeyboardTypeNumberPad;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:^(UIAlertAction *act) {
        CGFloat n = QGClamp(key, alert.textFields.firstObject.text.doubleValue);
        QGPrefsConfig.shared.config[key] = @(n);
        [QGPrefsConfig.shared save];
        [self qgRefreshValue];
    }]];
    @try {
        [vc presentViewController:alert animated:YES completion:nil];
        QGPROBE("slider LP alert presented");
    } @catch (NSException *e) {
        QGPROBE("slider LP present failed: %s", e.reason.UTF8String ?: "?");
    }
}

@end

#pragma mark - switch cell

// v0.3.30: nested config keys — "gestureKey.enabled" addresses
// config[gestureKey][enabled]; plain keys stay top-level
static id QGNestedConfigValue(NSDictionary *config, NSString *key) {
    NSArray *parts = [key componentsSeparatedByString:@"."];
    if (parts.count == 2) {
        NSDictionary *d = config[parts[0]];
        return [d isKindOfClass:[NSDictionary class]] ? d[parts[1]] : nil;
    }
    return config[key];
}

static void QGNestedConfigSetValue(NSMutableDictionary *config, NSString *key, id v) {
    NSArray *parts = [key componentsSeparatedByString:@"."];
    if (parts.count == 2) {
        NSMutableDictionary *d = config[parts[0]];
        if (![d isKindOfClass:[NSMutableDictionary class]]) {
            d = [NSMutableDictionary dictionary];
            config[parts[0]] = d;
        }
        d[parts[1]] = v;
        return;
    }
    config[key] = v;
}

@interface QGSwitchInfoCell () {
    PSSpecifier *_spec;
    UILabel *_title;
    UISwitch *_sw;
}
- (void)qgSwitchChanged;
- (void)qgLayout;
@end

@implementation QGSwitchInfoCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid specifier:(PSSpecifier *)spec {
    NSString *uniqueRid = [NSString stringWithFormat:@"qgswitch_%@", [spec propertyForKey:@"key"] ?: @""];
    self = [super initWithStyle:style reuseIdentifier:uniqueRid specifier:spec];
    if (self) {
        _spec = spec;
        self.selectionStyle = UITableViewCellSelectionStyleNone;

        _title = [UILabel new];
        _title.font = [UIFont systemFontOfSize:16];
        _title.text = spec.name;
        [self.contentView addSubview:_title];

        _sw = [UISwitch new];
        NSString *key = [spec propertyForKey:@"key"];
        NSNumber *v = QGNestedConfigValue(QGPrefsConfig.shared.config, key);
        id def = [spec propertyForKey:@"default"]; // v0.3.36: per-row default
        BOOL defOn = [def isKindOfClass:[NSNumber class]] ? [def boolValue] : YES;
        _sw.on = [v isKindOfClass:[NSNumber class]] ? v.boolValue : defOn;
        [_sw addTarget:self action:@selector(qgSwitchChanged) forControlEvents:UIControlEventValueChanged];
        [self.contentView addSubview:_sw];
        self.accessibilityHint = @"点按左侧文字查看说明";
        // v0.3.36: PreferenceLoader may never call layoutSubviews for custom
        // cells and re-poisons userInteractionEnabled afterwards. Lay out NOW
        // (same fix that made the slider cells usable in v0.3.22).
        [self qgLayout];
        QGPROBE("switch init key=%s on=%d sw=(%.0f,%.0f %.0fx%.0f) ui=%d",
                key.UTF8String ?: "?", (int)_sw.on, _sw.frame.origin.x, _sw.frame.origin.y,
                _sw.frame.size.width, _sw.frame.size.height, (int)self.userInteractionEnabled);
    }
    return self;
}

- (void)qgLayout {
    self.userInteractionEnabled = YES;
    self.contentView.userInteractionEnabled = YES;
    _sw.userInteractionEnabled = YES;
    [self qgHideForeign];
    CGRect b = self.contentView.bounds;
    CGSize ss = _sw.frame.size;
    _sw.frame = CGRectMake(b.size.width - 16 - ss.width, (b.size.height - ss.height) / 2, ss.width, ss.height);
    _title.frame = CGRectMake(16, (b.size.height - 20) / 2, b.size.width - 32 - ss.width - 8, 20);
    [self.contentView bringSubviewToFront:_sw];
}

- (void)didMoveToSuperview {
    [super didMoveToSuperview];
    // PL can re-apply its interaction flags after the cell is added
    dispatch_async(dispatch_get_main_queue(), ^{ [self qgLayout]; });
}

- (void)qgHideForeign {
    for (UIView *v in self.contentView.subviews)
        if (v != _title && v != _sw && v.hidden == NO) v.hidden = YES;
}

- (void)didAddSubview:(UIView *)subview {
    [super didAddSubview:subview];
    if (subview == self.contentView) return;
    if (subview != _title && subview != _sw) subview.hidden = YES;
}

// same PL-poisoning bypass as the slider cell
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (![self pointInside:point withEvent:event]) return nil;
    if (_sw.userInteractionEnabled == NO) _sw.userInteractionEnabled = YES;
    CGPoint sp = [_sw convertPoint:point fromView:self];
    if (!_sw.hidden && [_sw pointInside:sp withEvent:event]) return _sw;
    return self;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    dispatch_async(dispatch_get_main_queue(), ^{ [self qgLayout]; });
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self qgLayout];
}

- (void)qgSwitchChanged {
    NSString *key = [_spec propertyForKey:@"key"];
    QGPROBE("switch changed key=%s on=%d", key.UTF8String ?: "?", (int)_sw.on);
    if (key.length) {
        QGNestedConfigSetValue(QGPrefsConfig.shared.config, key, @(_sw.on));
        [QGPrefsConfig.shared save];
    }
}

// tapping the label area (left of the switch) pops the info message — the
// switch itself stays fully interactive (SC infoTitle/infoMessage concept)
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    NSString *msg = [_spec propertyForKey:@"infoMessage"];
    UITouch *t = touches.anyObject;
    CGPoint p = [t locationInView:self];
    // v0.3.36 fallback: if PL poisons hit-testing so the touch lands on the
    // cell instead of the UISwitch, toggle it ourselves on the right-hand side.
    if (t && p.x >= self.bounds.size.width * 0.55) {
        [_sw setOn:!_sw.on animated:YES];
        QGPROBE("switch fallback toggle key=%s", ((NSString *)[_spec propertyForKey:@"key"] ?: @"?").UTF8String);
        [self qgSwitchChanged];
        return;
    }
    if (msg.length && t && p.x < self.bounds.size.width * 0.55) {
        UIViewController *vc = QGCellViewController(self);
        if (vc) {
            NSString *title = [_spec propertyForKey:@"infoTitle"] ?: _spec.name;
            UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
            [a addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
            [vc presentViewController:a animated:YES completion:nil];
        }
        return;
    }
    [super touchesEnded:touches withEvent:event];
}

@end
