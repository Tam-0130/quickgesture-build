#import "QGCompat.h"

// Root settings page. Class name MUST equal the bundle name (QuickGesturePrefs)
// so PreferenceLoader resolves the controller.
//
// NOTE: link rows deliberately do NOT set the PSSpecifier "detail" property.
// On this Preferences version -[PSListController controllerForSpecifier:] treats
// that value as a Class object, so a class-name string gets messaged as if it were
// a controller and Preferences aborts with
// "-[... setExtendedLayoutIncludesOpaqueBars:]: unrecognized selector".
// We push the child controllers ourselves in -tableView:didSelectRowAtIndexPath:.

@interface QuickGesturePrefs : PSListController
@end

// v0.3.40: fallback detail controller for toggle rows — never a real editor.
@implementation QGToggleDetailController
- (NSArray *)specifiers { return _specifiers ?: (_specifiers = [NSMutableArray array]); }
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self.navigationController popViewControllerAnimated:YES];
}
@end

@implementation QuickGesturePrefs

- (NSArray *)specifiers {
    // v0.0.80: ysxj pattern — populate PSListController's real internal
    // `_specifiers` ivar directly (declared in QGCompat.h). The previous
    // _qgSpecifiers + setSpecifiers: dance left the internal store out of
    // sync, which blanked the table on resume.
    if (!_specifiers) {
        _specifiers = [(NSArray *)[self makeSpecifiers] mutableCopy];
    }
    return _specifiers;
}

- (NSArray *)makeSpecifiers {
    QGPROBE("makeSpecifiers begin");
    NSMutableArray *s = [NSMutableArray array];
    PSSpecifier *g = [PSSpecifier groupSpecifierWithName:@"QuickGesture 手势配置"];
    [g setProperty:@YES forKey:@"qgGroup"];
    [g setProperty:@"Dock 上的三方向滑动与主屏两角的上滑手势（支持分段触发）。绑定多个动作时手势将呼出面板。" forKey:@"footerText"];
    [s addObject:g];

    // v0.3.13: master switch (ScreenCore parity). Tapping the label area pops
    // the feature description (QGSwitchInfoCell — reads/writes config itself).
    PSSpecifier *en = [PSSpecifier preferenceSpecifierNamed:@"启用手势"
                                                    target:self
                                                       set:NULL
                                                       get:NULL
                                                    detail:nil
                                                      cell:PSSwitchCell
                                                      edit:Nil];
    [en setProperty:@"enabled" forKey:@"key"];
    [en setProperty:@"总开关" forKey:@"infoTitle"];
    [en setProperty:@"关闭后 Dock 三方向滑动、屏幕两角上滑、图标上滑手势全部停用，面板不再弹出。设置界面不受影响。" forKey:@"infoMessage"];
    [en setProperty:[QGSwitchInfoCell class] forKey:@"cellClass"];
    [s addObject:en];

    PSSpecifier *dockGroup = [PSSpecifier groupSpecifierWithName:@"Dock 手势"];
    [dockGroup setProperty:@YES forKey:@"qgGroup"];
    [s addObject:dockGroup];
    [s addObject:[self linkSpec:@"Dock 上滑手势" key:@"dockUp"]];
    [s addObject:[self linkSpec:@"Dock 左滑手势" key:@"dockLeft"]];
    [s addObject:[self linkSpec:@"Dock 右滑手势" key:@"dockRight"]];

    PSSpecifier *homeGroup = [PSSpecifier groupSpecifierWithName:@"主屏幕手势"];
    [homeGroup setProperty:@YES forKey:@"qgGroup"];
    [homeGroup setProperty:@"角落触发区域可调：高度为距屏幕底部的距离（pt），宽度为左右角各占屏幕宽度的百分比。拖动滑杆即时生效，长按滑杆可直接输入数值。" forKey:@"footerText"];
    [s addObject:homeGroup];
    [s addObject:[self linkSpec:@"左下角上滑手势（分段）" key:@"cornerLeft"]];
    [s addObject:[self linkSpec:@"右下角上滑手势（分段）" key:@"cornerRight"]];
    [s addObject:[self sliderSpec:@"角落触发高度（pt）" key:@"cornerZoneHeight" min:20 max:300 def:50 segmented:NO]];
    [s addObject:[self sliderSpec:@"角落触发宽度（每侧 %）" key:@"cornerZoneSide" min:5 max:50 def:25 segmented:NO]];

    // v0.3.37: toggle by ROW SELECTION instead of a UISwitch inside a custom
    // cell — PreferenceLoader poisons custom-cell hit-testing on this device,
    // leaving the v0.3.35/36 switch visible but untappable. UITableView row
    // selection always reaches didSelectRowAtIndexPath:.
    PSSpecifier *dbg = [PSSpecifier preferenceSpecifierNamed:@"显示角落区域（调试）"
                                                      target:self
                                                         set:NULL
                                                         get:NULL
                                                        detail:[QGToggleDetailController class]
                                                          cell:PSLinkCell
                                                          edit:Nil];
    [dbg setProperty:@"debugZoneToggle" forKey:@"gestureKey"];
    [dbg setProperty:[self toggleSubtitleFor:@"debugZone"] forKey:@"subtitle"];
    [dbg setProperty:@"点击本行或右侧开关切换：开启后以红色半透明高亮显示左右角落触发区域，并以黄线标出各分段阈值百分比；调整区域滑杆时实时更新。仅用于调试，不影响触摸。" forKey:@"footerText"];
    [s addObject:dbg];

    // v0.3.40: keep both debug toggle rows next to each other in their own
    // group (not in the last section) and use the same neutral detail class.
    // v0.3.39 put this row alone in the trailing section with a corner editor
    // as its detail class; the section/row replay resolved nil here, so no
    // switch was drawn and tapping fell through into the corner gesture page.
    PSSpecifier *advGroup = [PSSpecifier groupSpecifierWithName:@"调试"];
    [advGroup setProperty:@YES forKey:@"qgGroup"];
    [advGroup setProperty:@"探针日志默认关闭。开启后插件会向 10.8.8.5:8899 发送 UDP 调试日志（需本机运行 UDP 接收端）；仅排障时开启。" forKey:@"footerText"];
    [s addObject:advGroup];
    PSSpecifier *probe = [PSSpecifier preferenceSpecifierNamed:@"UDP 探针日志（调试）"
                                                        target:self
                                                           set:NULL
                                                           get:NULL
                                                        detail:[QGToggleDetailController class]
                                                          cell:PSLinkCell
                                                          edit:Nil];
    [probe setProperty:@"debugProbeToggle" forKey:@"gestureKey"];
    [probe setProperty:[self toggleSubtitleFor:@"debugProbe"] forKey:@"subtitle"];
    [s addObject:probe];

    PSSpecifier *iconGGroup = [PSSpecifier groupSpecifierWithName:@"主屏图标手势"];
    [iconGGroup setProperty:@YES forKey:@"qgGroup"];
    [iconGGroup setProperty:@"在主屏幕上对 App 图标上滑触发该 App 的动作，每个 App 独立配置。" forKey:@"footerText"];
    [s addObject:iconGGroup];
    PSSpecifier *iconG = [PSSpecifier preferenceSpecifierNamed:@"按 App 配置图标上滑"
                                                        target:self
                                                           set:NULL
                                                           get:NULL
                                                        detail:[QGIconGestureListController class]
                                                          cell:PSLinkCell
                                                          edit:Nil];
    [iconG setProperty:@"iconGesture" forKey:@"gestureKey"];
    [iconG setProperty:@"逐 App 配置" forKey:@"subtitle"];
    [s addObject:iconG];

    PSSpecifier *panelGroup = [PSSpecifier groupSpecifierWithName:@"面板设置"];
    [panelGroup setProperty:@"底部弹出面板的样式。开启自动高度时面板按行数自适应，固定高度仅在关闭自动时使用。长按滑杆可直接输入数值。" forKey:@"footerText"];
    [s addObject:panelGroup];
    [s addObject:[self sliderSpec:@"面板行数" key:@"panelRows" min:1 max:6 def:2 segmented:YES]];
    [s addObject:[self sliderSpec:@"面板图标大小" key:@"panelIconSize" min:25 max:96 def:64 segmented:NO]];
    PSSpecifier *autoH = [PSSpecifier preferenceSpecifierNamed:@"自动高度（按行数自适应）"
                                                       target:self
                                                          set:@selector(setPanelAutoHeightValue:forSpecifier:)
                                                          get:@selector(panelAutoHeightValueForSpecifier:)
                                                       detail:nil
                                                         cell:PSSwitchCell
                                                         edit:Nil];
    [s addObject:autoH];
    [s addObject:[self sliderSpec:@"面板固定高度（pt）" key:@"panelHeight" min:120 max:600 def:240 segmented:NO]];

    QGPROBE("makeSpecifiers done, count=%lu", (unsigned long)s.count);
    return s;
}

#pragma mark - numeric settings (sliders, v0.3.13)
// QGSliderCell manages its own UISlider and writes QGPrefsConfig directly
// (clamping + save handled in the cell), so no get/set selectors are needed.

- (PSSpecifier *)sliderSpec:(NSString *)title key:(NSString *)key min:(CGFloat)mn max:(CGFloat)mx def:(CGFloat)dv segmented:(BOOL)seg {
    PSSpecifier *sp = [PSSpecifier preferenceSpecifierNamed:title
                                                     target:self
                                                        set:NULL
                                                        get:NULL
                                                     detail:nil
                                                       cell:PSSliderCell
                                                       edit:Nil];
    [sp setProperty:key forKey:@"key"];
    [sp setProperty:@(mn) forKey:@"min"];
    [sp setProperty:@(mx) forKey:@"max"];
    [sp setProperty:@(dv) forKey:@"default"];
    [sp setProperty:[QGSliderCell class] forKey:@"cellClass"];
    return sp;
}

- (NSNumber *)panelAutoHeightValueForSpecifier:(PSSpecifier *)spec {
    NSNumber *v = QGPrefsConfig.shared.config[@"panelHeight"];
    return @(![v isKindOfClass:[NSNumber class]] || v.doubleValue <= 0);
}
- (void)setPanelAutoHeightValue:(NSNumber *)value forSpecifier:(PSSpecifier *)spec {
    if (value.boolValue) {
        QGPrefsConfig.shared.config[@"panelHeight"] = @0;
    } else {
        NSNumber *v = QGPrefsConfig.shared.config[@"panelHeight"];
        CGFloat cur = [v isKindOfClass:[NSNumber class]] ? v.doubleValue : 0;
        if (cur <= 0) cur = 240;
        QGPrefsConfig.shared.config[@"panelHeight"] = @(cur);
    }
    [QGPrefsConfig.shared save];
}

// v0.3.39: both debug rows use row-selection toggles with a read-only UISwitch
// for looks — custom-cell hit-testing is poisoned by PreferenceLoader here.
- (NSString *)toggleKeyForGestureKey:(NSString *)gestureKey {
    if ([gestureKey isEqualToString:@"debugZoneToggle"]) return @"debugZone";
    if ([gestureKey isEqualToString:@"debugProbeToggle"]) return @"debugProbe";
    return nil;
}
- (NSString *)toggleSubtitleFor:(NSString *)key {
    BOOL on = [QGPrefsConfig.shared.config[key] boolValue];
    return on ? @"当前：开启（点击关闭）" : @"当前：关闭（点击开启）";
}

// v0.3.40: never rely on section/row replay alone for toggle rows. Prefer the
// specifier Preferences bound to the cell, then fall back to the replay, then
// to the visible title. A linear lookup by gestureKey finds the real specifier
// for subtitle updates regardless of where the row ended up on screen.
- (PSSpecifier *)qg_specifierForIndexPath:(NSIndexPath *)indexPath tableView:(UITableView *)tableView {
    PSSpecifier *sp = QGCellSpecifier([tableView cellForRowAtIndexPath:indexPath]);
    if (sp) return sp;
    return QGSpecifierAtIndexPath(self.specifiers, indexPath);
}
- (PSSpecifier *)qg_specifierForGestureKey:(NSString *)key {
    if (!key.length) return nil;
    for (PSSpecifier *sp in self.specifiers)
        if ([[sp propertyForKey:@"gestureKey"] isEqualToString:key]) return sp;
    return nil;
}
- (NSString *)qg_gestureKeyForCell:(UITableViewCell *)cell {
    NSString *title = cell.textLabel.text ?: @"";
    if ([title rangeOfString:@"UDP 探针日志"].location != NSNotFound) return @"debugProbeToggle";
    if ([title rangeOfString:@"显示角落区域"].location != NSNotFound) return @"debugZoneToggle";
    return nil;
}

- (PSSpecifier *)linkSpec:(NSString *)title key:(NSString *)key {
    Class detail = [key hasPrefix:@"corner"] ? [QGCornerListController class] : [QGGestureListController class];
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:title
                                                       target:self
                                                          set:NULL
                                                          get:NULL
                                                       detail:detail
                                                         cell:PSLinkCell
                                                         edit:Nil];
    // link cells need a detail controller to be selectable/highlighted
    [spec setProperty:key forKey:@"gestureKey"];
    [spec setProperty:[QGPrefsConfig.shared summaryForKey:key] forKey:@"subtitle"];
    return spec;
}

// v0.3.38: PSLinkCell draws a ">" disclosure indicator because the row needs
// a detail class to stay selectable. Replace it with a real switch LOOK while
// keeping row-selection as the reliable toggle path (custom-cell hit-testing
// is poisoned by PreferenceLoader on this device). The UISwitch is read-only:
// taps anywhere on the row — including the switch — go to didSelectRowAtIndexPath.
- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    @try { [super tableView:tableView willDisplayCell:cell forRowAtIndexPath:indexPath]; } @catch (NSException *e) {}
    PSSpecifier *spec = [self qg_specifierForIndexPath:indexPath tableView:tableView];
    NSString *key = [self toggleKeyForGestureKey:[spec propertyForKey:@"gestureKey"]];
    if (!key) key = [self toggleKeyForGestureKey:[self qg_gestureKeyForCell:cell]];
    if (!key) {
        // cell reuse: never leave a read-only switch on a normal link row
        if ([cell.accessoryView isKindOfClass:[UISwitch class]]) cell.accessoryView = nil;
        return;
    }
    cell.accessoryType = UITableViewCellAccessoryNone;
    UISwitch *sw = [cell.accessoryView isKindOfClass:[UISwitch class]] ? (UISwitch *)cell.accessoryView : nil;
    if (!sw) {
        sw = [UISwitch new];
        sw.userInteractionEnabled = NO; // visual indicator only — row tap toggles
        cell.accessoryView = sw;
    }
    sw.on = [QGPrefsConfig.shared.config[key] boolValue];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
    PSSpecifier *spec = [self qg_specifierForIndexPath:indexPath tableView:tableView];
    NSString *key = [spec propertyForKey:@"gestureKey"];
    if (!key.length) key = [self qg_gestureKeyForCell:cell];
    if (!key.length) {
        [super tableView:tableView didSelectRowAtIndexPath:indexPath];
        return;
    }
    QGPROBE("root didSelect %s", key.UTF8String);
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    NSString *toggleKey = [self toggleKeyForGestureKey:key];
    if (toggleKey) {
        BOOL on = [QGPrefsConfig.shared.config[toggleKey] boolValue];
        QGPrefsConfig.shared.config[toggleKey] = @(!on);
        [QGPrefsConfig.shared save]; // darwin notify -> tweak refreshes overlay / probe flag
        PSSpecifier *toggleSpec = [self qg_specifierForGestureKey:key] ?: spec;
        [toggleSpec setProperty:[self toggleSubtitleFor:toggleKey] forKey:@"subtitle"];
        QGPROBE("%s toggle -> %d", toggleKey.UTF8String, (int)!on);
        // immediate visual feedback even if reloadRows reuses the cell
        if ([cell.accessoryView isKindOfClass:[UISwitch class]]) ((UISwitch *)cell.accessoryView).on = !on;
        [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
        return;
    }

    PSListController *next = nil;
    if ([key hasPrefix:@"corner"]) {
        QGCornerListController *c = [QGCornerListController new];
        c.gestureKey = key;
        next = c;
    } else if ([key isEqualToString:@"iconGesture"]) {
        [self.navigationController pushViewController:[QGIconGestureListController new] animated:YES];
        return;
    } else {
        QGGestureListController *c = [QGGestureListController new];
        c.gestureKey = key;
        next = c;
    }
    next.title = [spec name];
    [self.navigationController pushViewController:next animated:YES];
}

@end
