#import "QGCompat.h"

// Gesture action list, rebuilt v0.3.27 (user request #6):
// - three typed add entries at the top: 添加 App / 添加 URL Scheme / 添加隐私相机
// - the configured actions below, left-swipe to delete, tap to edit (name/icon)
// Row taps are routed here instead of relying on PSSpecifier's "detail"
// property (see QGRootListController.m for the crash this avoids).

@implementation QGGestureListController

@synthesize gestureKey = _gestureKey;

- (NSString *)gestureKey {
    if (_gestureKey == nil) _gestureKey = @"dockUp";
    return _gestureKey;
}

- (NSMutableArray *)actionsArray {
    return [QGPrefsConfig.shared actionsArrayForKey:(self.gestureKey ?: @"dockUp") create:YES];
}

- (NSArray *)specifiers {
    NSArray *cached = [super specifiers];
    if (cached == nil || cached.count == 0) [self setSpecifiers:[self makeSpecifiers]];
    return [super specifiers];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    // v0.3.25: purge abandoned placeholders (added action never given a target)
    NSMutableArray *acts = [self actionsArray];
    BOOL dirty = NO;
    for (NSUInteger i = acts.count; i-- > 0;) {
        NSDictionary *a = acts[i];
        if (![a isKindOfClass:[NSDictionary class]] || ![a[@"value"] length]) { [acts removeObjectAtIndex:i]; dirty = YES; }
    }
    if (dirty) [QGPrefsConfig.shared save];
    [self setSpecifiers:nil];
    [self reloadSpecifiers];
}

- (NSArray *)makeSpecifiers {
    NSMutableArray *s = [NSMutableArray array];

    // v0.3.30: per-gesture enable switch (default ON when unset)
    PSSpecifier *swGroup = [PSSpecifier groupSpecifierWithName:@"手势开关"];
    [swGroup setProperty:@YES forKey:@"qgGroup"];
    [s addObject:swGroup];
    PSSpecifier *en = [PSSpecifier preferenceSpecifierNamed:@"启用此手势"
                                                    target:self
                                                       set:NULL
                                                       get:NULL
                                                    detail:nil
                                                      cell:PSSwitchCell
                                                      edit:Nil];
    [en setProperty:[NSString stringWithFormat:@"%@.enabled", self.gestureKey ?: @"dockUp"] forKey:@"key"];
    [en setProperty:[QGSwitchInfoCell class] forKey:@"cellClass"];
    [s addObject:en];

    // v0.3.27: typed add entries (user request #6)
    PSSpecifier *addGroup = [PSSpecifier groupSpecifierWithName:@"添加动作"];
    [addGroup setProperty:@YES forKey:@"qgGroup"];
    [s addObject:addGroup];
    NSDictionary *entries = @{@"qgAddApp": @"添加 App",
                              @"qgAddURL": @"添加 URL Scheme",
                              @"qgAddCam": @"添加隐私相机",
                              @"qgAddSys": @"添加系统动作（VPN / 方向锁 / 截屏等）"};
    for (NSString *mk in @[@"qgAddApp", @"qgAddURL", @"qgAddCam", @"qgAddSys"]) {
        PSSpecifier *b = [PSSpecifier preferenceSpecifierNamed:entries[mk]
                                                        target:self
                                                           set:NULL
                                                           get:NULL
                                                        detail:nil
                                                          cell:PSButtonCell
                                                          edit:0];
        [b setProperty:@YES forKey:mk]; // identifiable in didSelect
        [b setTarget:self];
        // selector string MUST include the trailing colon — "qgAddApp" (no ":")
        // creates a zero-arg selector and the button fires nothing
        [b setButtonAction:NSSelectorFromString([mk stringByAppendingString:@":"])];
        [s addObject:b];
    }

    // configured actions — tap to edit, left-swipe to delete
    PSSpecifier *g = [PSSpecifier groupSpecifierWithName:@"已选动作"];
    [g setProperty:@YES forKey:@"qgGroup"];
    [g setProperty:@"点进动作可修改名称与图标，左滑动作删除。绑定多个动作时手势呼出面板，只有一个时直接执行。" forKey:@"footerText"];
    [s addObject:g];

    NSMutableArray *acts = [self actionsArray];
    for (NSUInteger i = 0; i < acts.count; i++) {
        NSMutableDictionary *a = acts[i];
        PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:QGActionLabel(a)
                                                           target:self
                                                              set:NULL
                                                              get:NULL
                                                           detail:[QGActionEditorController class]
                                                             cell:PSLinkCell
                                                             edit:Nil];
        [spec setProperty:@(i) forKey:@"index"];
        [spec setProperty:QGActionLabel(a) forKey:@"subtitle"];
        [s addObject:spec];
    }

    if (acts.count > 1) {
        UITableView *tv = QGControllerTableView(self);
        PSSpecifier *sort = [PSSpecifier preferenceSpecifierNamed:(tv && tv.editing) ? @"✓ 完成排序" : @"↕ 编辑排序"
                                                           target:self
                                                              set:NULL
                                                              get:NULL
                                                           detail:nil
                                                             cell:PSButtonCell
                                                             edit:0];
        [sort setProperty:@YES forKey:@"qgSort"]; // identifiable while editing
        [sort setTarget:self];
        [sort setButtonAction:@selector(toggleReorder:)];
        [s addObject:sort];
    }
    return s;
}

#pragma mark - typed add entries

// App: push the multi-select picker — its switches add/remove app actions
// directly in the owning gesture's array
- (void)qgAddApp:(PSSpecifier *)spec {
    QGAppListController *vc = [[QGAppListController alloc] initWithStyle:UITableViewStylePlain];
    vc.actionsArray = [self actionsArray];
    [self.navigationController pushViewController:vc animated:YES];
}

// URL: inline prompt, no editor roundtrip
- (void)qgAddURL:(PSSpecifier *)spec {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"添加 URL Scheme"
                                                                   message:@"例如 weixin://scanqrcode"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.placeholder = @"scheme://...";
        f.autocorrectionType = UITextAutocorrectionTypeNo;
        f.autocapitalizationType = UITextAutocapitalizationTypeNone;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"添加" style:UIAlertActionStyleDefault handler:^(UIAlertAction *act) {
        NSString *v = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!v.length) return;
        [[self actionsArray] addObject:[NSMutableDictionary dictionaryWithDictionary:
            @{@"type": @"url", @"value": v, @"title": @"", @"icon": @""}]];
        [QGPrefsConfig.shared save];
        [self setSpecifiers:nil];
        [self reloadSpecifiers];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

// v0.3.41: built-in system actions use the multi-select picker
- (void)qgAddSys:(PSSpecifier *)spec {
    QGSystemActionListController *vc = [[QGSystemActionListController alloc] initWithStyle:UITableViewStylePlain];
    vc.actionsArray = [self actionsArray];
    [self.navigationController pushViewController:vc animated:YES];
}

// Camera: create the action and open the editor to pick the sub-action;
// abandoned (value-empty) ones are purged on return
- (void)qgAddCam:(PSSpecifier *)spec {
    NSMutableDictionary *a = [NSMutableDictionary dictionaryWithDictionary:@{@"type": @"camera", @"value": @"", @"title": @"", @"icon": @""}];
    NSMutableArray *acts = [self actionsArray];
    [acts addObject:a];

    QGActionEditorController *editor = [QGActionEditorController new];
    editor.editingDict = a;
    editor.actionsArray = acts;
    editor.editIndex = acts.count - 1;
    editor.title = @"隐私相机";
    [self.navigationController pushViewController:editor animated:YES];
}

// left-swipe delete for configured actions (user request #6)
- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    PSSpecifier *spec = QGSpecifierAtIndexPath(self.specifiers, indexPath);
    if (!spec || [spec propertyForKey:@"index"] == nil) return nil;
    __weak typeof(self) w = self;
    NSInteger i = [[spec propertyForKey:@"index"] integerValue];
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
                                                                      title:@"删除"
                                                                    handler:^(UIContextualAction *action, UIView *view, void (^completion)(BOOL)) {
        [w deleteActionAtIndex:i];
        completion(YES);
    }];
    del.backgroundColor = [UIColor systemRedColor];
    return [UISwipeActionsConfiguration configurationWithActions:@[del]];
}

- (void)deleteActionAtIndex:(NSInteger)i {
    NSMutableArray *acts = [self actionsArray];
    if (i < 0 || i >= (NSInteger)acts.count) return;
    [acts removeObjectAtIndex:(NSUInteger)i];
    [QGPrefsConfig.shared save];
    [self setSpecifiers:[self makeSpecifiers]];
    UITableView *tv = QGControllerTableView(self);
    [tv reloadData];
}

// drag-to-reorder: tap the sort button to enter table edit mode, grab the
// reorder grips and drop rows in place
- (void)toggleReorder:(PSSpecifier *)spec {
    UITableView *tv = QGControllerTableView(self);
    if (!tv) return;
    // v0.3.25: the "✓ 完成排序" row is itself inside the editing table —
    // without allowsSelectionDuringEditing the tap never reaches didSelectRow
    // and the button appears dead (sort still applied, just unclickable)
    if (!tv.editing) tv.allowsSelectionDuringEditing = YES;
    [tv setEditing:!tv.editing animated:YES];
    [self setSpecifiers:[self makeSpecifiers]];
    [tv reloadData];
}

- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath {
    PSSpecifier *spec = QGSpecifierAtIndexPath(self.specifiers, indexPath);
    return spec && [spec propertyForKey:@"index"] != nil;
}

- (void)tableView:(UITableView *)tableView moveRowAtIndexPath:(NSIndexPath *)fromIndexPath toIndexPath:(NSIndexPath *)toIndexPath {
    PSSpecifier *fromSpec = QGSpecifierAtIndexPath(self.specifiers, fromIndexPath);
    PSSpecifier *toSpec = QGSpecifierAtIndexPath(self.specifiers, toIndexPath);
    if (!fromSpec || !toSpec) return;
    NSMutableArray *acts = [self actionsArray];
    NSUInteger from = [[fromSpec propertyForKey:@"index"] integerValue];
    NSUInteger to = [[toSpec propertyForKey:@"index"] integerValue];
    if (from >= acts.count) return;
    if (to > acts.count - 1) to = acts.count - 1;
    id obj = acts[from];
    [acts removeObjectAtIndex:from];
    [acts insertObject:obj atIndex:to];
    [QGPrefsConfig.shared save];
    [self setSpecifiers:[self makeSpecifiers]];
    [tableView reloadData];
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath {
    return UITableViewCellEditingStyleNone; // reorder only — no delete circles
}

- (BOOL)tableView:(UITableView *)tableView shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)indexPath {
    return NO;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    PSSpecifier *spec = QGSpecifierAtIndexPath(self.specifiers, indexPath);
    // v0.3.25: while editing, only the sort row stays tappable
    if (tableView.editing) {
        if (spec && [spec propertyForKey:@"qgSort"]) [self toggleReorder:spec];
        return;
    }
    NSNumber *index = [spec propertyForKey:@"index"];
    if (!index) {
        [super tableView:tableView didSelectRowAtIndexPath:indexPath];
        return;
    }
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    NSMutableArray *acts = [self actionsArray];
    NSInteger i = index.integerValue;
    if (i < 0 || i >= (NSInteger)acts.count) return;

    QGActionEditorController *editor = [QGActionEditorController new];
    editor.editingDict = acts[i];
    editor.actionsArray = acts;
    editor.editIndex = i;
    editor.title = QGActionLabel(editor.editingDict);
    [self.navigationController pushViewController:editor animated:YES];
}

@end
