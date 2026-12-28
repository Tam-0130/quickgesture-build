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
                                                      detail:[QGCornerListController class]
                                                        cell:PSLinkCell
                                                        edit:Nil];
    [dbg setProperty:@"debugZoneToggle" forKey:@"gestureKey"];
    [dbg setProperty:[self debugZoneSubtitle] forKey:@"subtitle"];
    [dbg setProperty:@"点击本行或右侧开关切换：开启后以红色半透明高亮显示左右角落触发区域，并以黄线标出各分段阈值百分比；调整区域滑杆时实时更新。仅用于调试，不影响触摸。" forKey:@"footerText"];
    [s addObject:dbg];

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

- (NSString *)debugZoneSubtitle {
    BOOL on = [QGPrefsConfig.shared.config[@"debugZone"] boolValue];
    return on ? @"当前：开启（点击关闭）" : @"当前：关闭（点击开启）";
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
    PSSpecifier *spec = QGSpecifierAtIndexPath(self.specifiers, indexPath);
    if (![[spec propertyForKey:@"gestureKey"] isEqualToString:@"debugZoneToggle"]) return;
    cell.accessoryType = UITableViewCellAccessoryNone;
    UISwitch *sw = [cell.accessoryView isKindOfClass:[UISwitch class]] ? (UISwitch *)cell.accessoryView : nil;
    if (!sw) {
        sw = [UISwitch new];
        sw.userInteractionEnabled = NO; // visual indicator only — row tap toggles
        cell.accessoryView = sw;
    }
    sw.on = [QGPrefsConfig.shared.config[@"debugZone"] boolValue];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    PSSpecifier *spec = QGSpecifierAtIndexPath(self.specifiers, indexPath);
    NSString *key = [spec propertyForKey:@"gestureKey"];
    if (!key) {
        [super tableView:tableView didSelectRowAtIndexPath:indexPath];
        return;
    }
    QGPROBE("root didSelect %s", key.UTF8String);
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    if ([key isEqualToString:@"debugZoneToggle"]) {
        BOOL on = [QGPrefsConfig.shared.config[@"debugZone"] boolValue];
        QGPrefsConfig.shared.config[@"debugZone"] = @(!on);
        [QGPrefsConfig.shared save]; // darwin notify -> tweak refreshes overlay
        [spec setProperty:[self debugZoneSubtitle] forKey:@"subtitle"];
        QGPROBE("debugZone toggle -> %d", (int)!on);
        // immediate visual feedback even if reloadRows reuses the cell
        UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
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
