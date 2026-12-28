#import "QGCompat.h"

// Home-screen icon gesture configuration: one row per installed app.
// Tapping a row pushes the generic QGGestureListController with the
// "icon:<bundleIdentifier>" config key — the same action editor used by
// dock/corner gestures, so single action executes directly and multiple
// actions open the panel.
//
// v0.3.41: apps WITH configured actions are pinned to the top in their own
// "已配置手势" section; the rest stay alphabetically sorted below. Search
// preserves the same grouping.

@interface QGIconGestureListController () <UISearchBarDelegate>
@end

@implementation QGIconGestureListController {
    NSMutableArray *_apps;            // {name, bid, icon, summary, configured}
    NSMutableArray *_shownConfigured;
    NSMutableArray *_shownOthers;
    UISearchBar *_searchBar;
}

- (NSString *)qg_actionsKeyForBid:(NSString *)bid {
    return [NSString stringWithFormat:@"icon:%@", bid];
}

- (void)qg_refreshSummaries {
    for (NSMutableDictionary *a in _apps) {
        NSMutableArray *acts = [QGPrefsConfig.shared actionsArrayForKey:[self qg_actionsKeyForBid:a[@"bid"]] create:NO];
        a[@"configured"] = @(acts.count > 0);
        a[@"summary"] = acts.count ? [NSString stringWithFormat:@"%lu 个动作", (unsigned long)acts.count] : @"未配置";
    }
}

- (void)qg_sortApps {
    [_apps sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        BOOL ca = [a[@"configured"] boolValue], cb = [b[@"configured"] boolValue];
        if (ca != cb) return ca ? NSOrderedAscending : NSOrderedDescending;
        return [(NSString *)a[@"name"] localizedCaseInsensitiveCompare:(NSString *)b[@"name"]];
    }];
}

// Rebuild the two visible sections from the current search text.
- (void)qg_rebuildVisible {
    NSString *q = [_searchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] ?: @"";
    NSMutableArray *cfg = [NSMutableArray array];
    NSMutableArray *others = [NSMutableArray array];
    for (NSMutableDictionary *a in _apps) {
        NSString *n = a[@"name"] ?: @"";
        NSString *b = a[@"bid"] ?: @"";
        if (q.length && ![n localizedCaseInsensitiveContainsString:q] && ![b localizedCaseInsensitiveContainsString:q]) continue;
        if ([a[@"configured"] boolValue]) [cfg addObject:a]; else [others addObject:a];
    }
    _shownConfigured = cfg;
    _shownOthers = others;
}

- (NSArray *)qg_arrayForSection:(NSInteger)section {
    if (_shownConfigured.count == 0) return _shownOthers;
    return section == 0 ? _shownConfigured : _shownOthers;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"主屏图标手势";
    [QGPrefsConfig.shared cacheAllAppIcons]; // warm the shared icon cache

    _apps = [NSMutableArray array];
    id ws = [LSApplicationWorkspace defaultWorkspace];
    NSArray *all = [ws respondsToSelector:@selector(allInstalledApplications)] ? [ws allInstalledApplications] : @[];
    for (id p in all) {
        if (![p isKindOfClass:[NSObject class]]) continue;
        NSString *bid = [p respondsToSelector:@selector(applicationIdentifier)] ? [(LSApplicationProxy *)p applicationIdentifier] : nil;
        if (!bid.length) continue;
        NSString *name = [p respondsToSelector:@selector(localizedName)] ? [(LSApplicationProxy *)p localizedName] : nil;
        if (!name.length && [p respondsToSelector:@selector(displayName)]) name = [(id)p displayName];
        if (!name.length) name = bid;
        // icon services API first (works under roothide), then LS fallback
        UIImage *icon = [QGPrefsConfig iconSvcForBundleID:bid];
        if (!icon) {
            @try {
                id r = [p performSelector:@selector(icon)];
                if ([r isKindOfClass:[UIImage class]]) icon = (UIImage *)r;
            } @catch (__unused NSException *e) { icon = nil; }
        }
        if (!icon) icon = [UIImage systemImageNamed:@"square.grid.2x2"];
        NSMutableArray *acts = [QGPrefsConfig.shared actionsArrayForKey:[self qg_actionsKeyForBid:bid] create:NO];
        [_apps addObject:[NSMutableDictionary dictionaryWithDictionary:@{
            @"name": name, @"bid": bid, @"icon": icon,
            @"configured": @(acts.count > 0),
            @"summary": acts.count ? [NSString stringWithFormat:@"%lu 个动作", (unsigned long)acts.count] : @"未配置"
        }]];
    }
    [self qg_sortApps];

    _searchBar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)];
    _searchBar.delegate = self;
    _searchBar.placeholder = @"搜索应用";
    _searchBar.autocorrectionType = UITextAutocorrectionTypeNo;
    self.tableView.tableHeaderView = _searchBar;
    [self qg_rebuildVisible];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // refresh summaries after returning from the editor, then re-pin
    [self qg_refreshSummaries];
    [self qg_sortApps];
    [self qg_rebuildVisible];
    [self.tableView reloadData];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    [self qg_rebuildVisible];
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return _shownConfigured.count ? 2 : 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (_shownConfigured.count == 0) return _shownOthers.count ? @"全部应用" : nil;
    return section == 0 ? @"已配置手势" : @"全部应用";
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return [self qg_arrayForSection:section].count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuse = @"QGIconGestureCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuse];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:reuse];
    NSDictionary *a = [self qg_arrayForSection:indexPath.section][indexPath.row];
    cell.imageView.image = a[@"icon"];
    cell.textLabel.text = a[@"name"];
    cell.detailTextLabel.text = a[@"summary"];
    cell.detailTextLabel.textColor = [a[@"configured"] boolValue] ? [UIColor systemBlueColor] : [UIColor secondaryLabelColor];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *a = [self qg_arrayForSection:indexPath.section][indexPath.row];
    QGGestureListController *c = [QGGestureListController new];
    c.gestureKey = [self qg_actionsKeyForBid:a[@"bid"]];
    c.title = a[@"name"];
    [self.navigationController pushViewController:c animated:YES];
}

@end
