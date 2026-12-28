#import "QGCompat.h"

// One corner segment: trigger distance + bound actions.
// v0.3.27 (user request #6): typed add entries + left-swipe delete, matching
// QGGestureListController.
// Row taps are routed here instead of relying on PSSpecifier's "detail"
// property (see QGRootListController.m for the crash this avoids).

@implementation QGSegmentEditController

@synthesize segmentDict = _segmentDict;
@synthesize segmentsArray = _segmentsArray;
@synthesize segIndex = _segIndex;

- (NSMutableArray *)actionsArray {
    NSMutableArray *acts = self.segmentDict[@"actions"];
    if (![acts isKindOfClass:[NSMutableArray class]]) {
        acts = [NSMutableArray array];
        self.segmentDict[@"actions"] = acts;
    }
    return acts;
}

- (NSArray *)specifiers {
    NSArray *cached = [super specifiers];
    if (cached == nil || cached.count == 0) [self setSpecifiers:[self makeSpecifiers]];
    return [super specifiers];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    // v0.3.25: purge abandoned placeholders in this segment's actions
    NSMutableArray *acts = self.segmentDict[@"actions"];
    if ([acts isKindOfClass:[NSMutableArray class]]) {
        BOOL dirty = NO;
        for (NSUInteger i = acts.count; i-- > 0;) {
            NSDictionary *a = acts[i];
            if (![a isKindOfClass:[NSDictionary class]] || ![a[@"value"] length]) { [acts removeObjectAtIndex:i]; dirty = YES; }
        }
        if (dirty) [QGPrefsConfig.shared save];
    }
    [self setSpecifiers:nil];
    [self reloadSpecifiers];
}

- (NSArray *)makeSpecifiers {
    NSMutableArray *s = [NSMutableArray array];

    PSSpecifier *distGroup = [PSSpecifier groupSpecifierWithName:@"触发距离"];
    [distGroup setProperty:@YES forKey:@"qgGroup"];
    [distGroup setProperty:@"手指上滑超过此距离（占屏幕高度的百分比）后松手即触发本分段。" forKey:@"footerText"];
    [s addObject:distGroup];

    PSSpecifier *dist = [PSSpecifier preferenceSpecifierNamed:@"上滑距离（%）"
                                                        target:self
                                                           set:@selector(setPercent:forSpecifier:)
                                                           get:@selector(percentForSpecifier:)
                                                        detail:nil
                                                          cell:PSEditTextCell
                                                          edit:Nil];
    [dist setProperty:@"例如 30" forKey:@"placeholder"];
    [dist setProperty:@"请输入 5-95 之间的数字" forKey:@"invalidMessage"];
    [s addObject:dist];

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
                                                          edit:Nil];
        [b setProperty:@YES forKey:mk];
        [b setTarget:self];
        // selector string MUST include the trailing colon — "qgAddApp" (no ":")
        // creates a zero-arg selector and the button fires nothing
        [b setButtonAction:NSSelectorFromString([mk stringByAppendingString:@":"])];
        [s addObject:b];
    }

    // configured actions — tap to edit, left-swipe to delete
    PSSpecifier *actGroup = [PSSpecifier groupSpecifierWithName:@"本分段绑定的动作"];
    [actGroup setProperty:@YES forKey:@"qgGroup"];
    [actGroup setProperty:@"点进动作可修改名称与图标，左滑动作删除。" forKey:@"footerText"];
    [s addObject:actGroup];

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
                                                             edit:Nil];
        [sort setProperty:@YES forKey:@"qgSort"]; // identifiable while editing
        [sort setTarget:self];
        [sort setButtonAction:@selector(toggleReorder:)];
        [s addObject:sort];
    }

    PSSpecifier *delGroup = [PSSpecifier groupSpecifierWithName:@""];
    [delGroup setProperty:@YES forKey:@"qgGroup"];
    [s addObject:delGroup];

    PSSpecifier *del = [PSSpecifier preferenceSpecifierNamed:@"删除该分段"
                                                       target:self
                                                          set:NULL
                                                          get:NULL
                                                       detail:nil
                                                         cell:PSButtonCell
                                                         edit:Nil];
    [del setTarget:self];
    [del setButtonAction:@selector(deleteSegment:)];
    [s addObject:del];
    return s;
}

#pragma mark - get/set

- (id)percentForSpecifier:(PSSpecifier *)spec {
    NSNumber *p = [self.segmentDict[@"percent"] isKindOfClass:[NSNumber class]] ? self.segmentDict[@"percent"] : @0;
    return [p stringValue];
}

- (void)setPercent:(id)value forSpecifier:(PSSpecifier *)spec {
    double v = [value doubleValue];
    if (v < 5) v = 5;
    if (v > 95) v = 95;
    self.segmentDict[@"percent"] = @(v);
    [QGPrefsConfig.shared save];
}

#pragma mark - typed add entries

- (void)qgAddApp:(PSSpecifier *)spec {
    QGAppListController *vc = [[QGAppListController alloc] initWithStyle:UITableViewStylePlain];
    vc.actionsArray = [self actionsArray];
    [self.navigationController pushViewController:vc animated:YES];
}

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

#pragma mark - selection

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

#pragma mark - drag reorder

- (void)toggleReorder:(PSSpecifier *)spec {
    UITableView *tv = QGControllerTableView(self);
    if (!tv) return;
    // v0.3.25: keep the "✓ 完成排序" row tappable while editing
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

- (void)deleteSegment:(PSSpecifier *)spec {
    if (self.segIndex >= 0 && self.segIndex < (NSInteger)self.segmentsArray.count) {
        [self.segmentsArray removeObjectAtIndex:self.segIndex];
        [QGPrefsConfig.shared save];
    }
    [self.navigationController popViewControllerAnimated:YES];
}

@end
