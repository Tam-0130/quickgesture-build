#import "QGCompat.h"

// Editor for a single action.
// v0.3.29 (user request): editing an existing action shows ONLY name/icon
// customization (+ order + delete) — type switching and target selection
// belong to the typed add entries on the list page. The one exception is a
// camera action being created (value empty): its sub-action must be picked
// here, since the list page cannot express it.

@interface QGActionEditorController ()
- (void)moveUp:(PSSpecifier *)spec;
- (void)moveDown:(PSSpecifier *)spec;
- (void)deleteAction:(PSSpecifier *)spec;
@end

@implementation QGActionEditorController

@synthesize editingDict = _editingDict;
@synthesize actionsArray = _actionsArray;
@synthesize editIndex = _editIndex;

- (NSArray *)specifiers {
    NSArray *cached = [super specifiers];
    if (cached == nil || cached.count == 0) [self setSpecifiers:[self makeSpecifiers]];
    return [super specifiers];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self setSpecifiers:nil];
    [self reloadSpecifiers];
}

// v0.3.25: an action pushed in via "添加动作" but abandoned without a target
// (value empty on back-out) is removed — no more "（未选择）" residue rows.
// Only pops count: pushing deeper (pickApp etc.) also fires viewWillDisappear.
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (!self.isMovingFromParentViewController) return;
    if ([self.editingDict[@"value"] length]) return;
    if (self.editIndex >= 0 && self.editIndex < (NSInteger)self.actionsArray.count
        && self.actionsArray[self.editIndex] == (id)self.editingDict) {
        [self.actionsArray removeObjectAtIndex:self.editIndex];
        [QGPrefsConfig.shared save];
    }
}

- (NSArray *)makeSpecifiers {
    NSMutableArray *s = [NSMutableArray array];
    NSString *type = self.editingDict[@"type"] ?: @"app";
    BOOL needsTarget = [type isEqualToString:@"camera"] && ![self.editingDict[@"value"] length];

    if (needsTarget) {
        PSSpecifier *camGroup = [PSSpecifier groupSpecifierWithName:@"相机动作"];
        [camGroup setProperty:@"选择该动作执行的相机功能。" forKey:@"footerText"];
        [s addObject:camGroup];
        NSDictionary *camOpts = @{@"photo": @"拍照", @"video": @"录像 开/关", @"audio": @"录音 开/关",
                                  @"switch": @"切换前后镜头", @"toggle": @"开/关相机"};
        for (NSString *cid in @[@"photo", @"video", @"audio", @"switch", @"toggle"]) {
            BOOL camSelected = [self.editingDict[@"value"] isEqualToString:cid];
            PSSpecifier *b = [PSSpecifier preferenceSpecifierNamed:[NSString stringWithFormat:@"%@%@", camSelected ? @"✓ " : @"　", camOpts[cid]]
                                                            target:self
                                                               set:NULL
                                                               get:NULL
                                                            detail:nil
                                                              cell:PSButtonCell
                                                              edit:0];
            [b setTarget:self];
            [b setButtonAction:NSSelectorFromString([NSString stringWithFormat:@"setCam%@:", cid.capitalizedString])];
            [s addObject:b];
        }
    }

    PSSpecifier *dispGroup = [PSSpecifier groupSpecifierWithName:@"显示自定义"];
    [dispGroup setProperty:@"留空则使用 App 默认名称/图标。图标填 SF Symbol 名称（如 camera、bolt.fill、doc.text），仅在面板中生效。" forKey:@"footerText"];
    [s addObject:dispGroup];
    PSSpecifier *title = [PSSpecifier preferenceSpecifierNamed:@"显示名称"
                                                        target:self
                                                           set:@selector(setTitleValue:forSpecifier:)
                                                           get:@selector(titleValueForSpecifier:)
                                                        detail:nil
                                                          cell:PSEditTextCell
                                                          edit:Nil];
    [s addObject:title];
    PSSpecifier *icon = [PSSpecifier preferenceSpecifierNamed:@"图标（SF Symbol）"
                                                       target:self
                                                          set:@selector(setIconValue:forSpecifier:)
                                                          get:@selector(iconValueForSpecifier:)
                                                       detail:nil
                                                         cell:PSEditTextCell
                                                         edit:Nil];
    [icon setProperty:@"camera" forKey:@"placeholder"];
    [s addObject:icon];

    PSSpecifier *orderGroup = [PSSpecifier groupSpecifierWithName:@"排序"];
    [orderGroup setProperty:@"调整动作在面板中的显示顺序。" forKey:@"footerText"];
    [s addObject:orderGroup];

    if (self.editIndex > 0) {
        PSSpecifier *up = [PSSpecifier preferenceSpecifierNamed:@"上移"
                                                          target:self
                                                             set:NULL
                                                             get:NULL
                                                          detail:nil
                                                            cell:PSButtonCell
                                                            edit:0];
        [up setTarget:self];
        [up setButtonAction:@selector(moveUp:)];
        [s addObject:up];
    }
    if (self.editIndex >= 0 && self.editIndex < (NSInteger)self.actionsArray.count - 1) {
        PSSpecifier *down = [PSSpecifier preferenceSpecifierNamed:@"下移"
                                                            target:self
                                                               set:NULL
                                                               get:NULL
                                                            detail:nil
                                                              cell:PSButtonCell
                                                              edit:0];
        [down setTarget:self];
        [down setButtonAction:@selector(moveDown:)];
        [s addObject:down];
    }

    PSSpecifier *delGroup = [PSSpecifier groupSpecifierWithName:@""];
    [s addObject:delGroup];

    PSSpecifier *del = [PSSpecifier preferenceSpecifierNamed:@"删除该动作"
                                                       target:self
                                                          set:NULL
                                                          get:NULL
                                                       detail:nil
                                                         cell:PSButtonCell
                                                         edit:0];
    [del setTarget:self];
    [del setButtonAction:@selector(deleteAction:)];
    [s addObject:del];
    return s;
}

#pragma mark - camera sub-action (only while creating a camera action)

- (void)setCamValue:(NSString *)v {
    NSMutableDictionary *d = self.editingDict;
    d[@"value"] = v;
    d[@"title"] = @""; // fall back to the built-in camera label
    [QGPrefsConfig.shared save];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self setSpecifiers:nil];
        [self reloadSpecifiers];
    });
}
- (void)setCamPhoto:(PSSpecifier *)spec { [self setCamValue:@"photo"]; }
- (void)setCamVideo:(PSSpecifier *)spec { [self setCamValue:@"video"]; }
- (void)setCamAudio:(PSSpecifier *)spec { [self setCamValue:@"audio"]; }
- (void)setCamSwitch:(PSSpecifier *)spec { [self setCamValue:@"switch"]; }
- (void)setCamToggle:(PSSpecifier *)spec { [self setCamValue:@"toggle"]; }

#pragma mark - name / icon

- (id)titleValueForSpecifier:(PSSpecifier *)spec {
    return self.editingDict[@"title"] ?: @"";
}

- (void)setTitleValue:(id)value forSpecifier:(PSSpecifier *)spec {
    self.editingDict[@"title"] = value;
    [QGPrefsConfig.shared save];
}

- (id)iconValueForSpecifier:(PSSpecifier *)spec {
    return self.editingDict[@"icon"] ?: @"";
}

- (void)setIconValue:(id)value forSpecifier:(PSSpecifier *)spec {
    NSString *v = [(NSString *)value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    self.editingDict[@"icon"] = v;
    [QGPrefsConfig.shared save];
}

#pragma mark - buttons

- (void)moveUp:(PSSpecifier *)spec {
    NSInteger i = self.editIndex;
    if (i <= 0) return;
    id o = [self.actionsArray objectAtIndex:i];
    [self.actionsArray removeObjectAtIndex:i];
    [self.actionsArray insertObject:o atIndex:i - 1];
    self.editIndex = i - 1;
    [QGPrefsConfig.shared save];
    [self setSpecifiers:nil];
    [self reloadSpecifiers];
}

- (void)moveDown:(PSSpecifier *)spec {
    NSInteger i = self.editIndex;
    if (i >= (NSInteger)self.actionsArray.count - 1) return;
    id o = [self.actionsArray objectAtIndex:i];
    [self.actionsArray removeObjectAtIndex:i];
    [self.actionsArray insertObject:o atIndex:i + 1];
    self.editIndex = i + 1;
    [QGPrefsConfig.shared save];
    [self setSpecifiers:nil];
    [self reloadSpecifiers];
}

- (void)deleteAction:(PSSpecifier *)spec {
    if (self.editIndex >= 0 && self.editIndex < (NSInteger)self.actionsArray.count) {
        [self.actionsArray removeObjectAtIndex:self.editIndex];
        [QGPrefsConfig.shared save];
    }
    [self.navigationController popViewControllerAnimated:YES];
}

@end
