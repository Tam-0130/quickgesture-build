#import "QGCompat.h"

// Home-screen icon gesture configuration: one row per installed app.
// Tapping a row pushes the generic QGGestureListController with the
// "icon:<bundleIdentifier>" config key — the same action editor used by
// dock/corner gestures, so single action executes directly and multiple
// actions open the panel.

@interface QGIconGestureListController () <UISearchBarDelegate>
@end

@implementation QGIconGestureListController {
    NSMutableArray *_apps;    // {name, bid, icon, summary}
    NSMutableArray *_visible;
    UISearchBar *_searchBar;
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
        NSMutableArray *acts = [QGPrefsConfig.shared actionsArrayForKey:[NSString stringWithFormat:@"icon:%@", bid] create:NO];
        NSString *summary = acts.count ? [NSString stringWithFormat:@"%lu 个动作", (unsigned long)acts.count] : @"未配置";
        [_apps addObject:[NSMutableDictionary dictionaryWithDictionary:@{@"name": name, @"bid": bid, @"icon": icon, @"summary": summary}]];
    }
    [_apps sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [(NSString *)a[@"name"] localizedCaseInsensitiveCompare:(NSString *)b[@"name"]];
    }];
    _visible = _apps;

    _searchBar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)];
    _searchBar.delegate = self;
    _searchBar.placeholder = @"搜索";
    _searchBar.autocorrectionType = UITextAutocorrectionTypeNo;
    self.tableView.tableHeaderView = _searchBar;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // refresh summaries after returning from the editor
    for (NSMutableDictionary *a in _apps) {
        NSMutableArray *acts = [QGPrefsConfig.shared actionsArrayForKey:[NSString stringWithFormat:@"icon:%@", a[@"bid"]] create:NO];
        a[@"summary"] = acts.count ? [NSString stringWithFormat:@"%lu 个动作", (unsigned long)acts.count] : @"未配置";
    }
    [self.tableView reloadData];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    NSString *q = [searchText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (q.length == 0) {
        _visible = _apps;
    } else {
        NSMutableArray *v = [NSMutableArray array];
        for (NSDictionary *a in _apps) {
            NSString *n = a[@"name"];
            NSString *b = a[@"bid"];
            if ([n localizedCaseInsensitiveContainsString:q] || [b localizedCaseInsensitiveContainsString:q]) [v addObject:a];
        }
        _visible = v;
    }
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return _visible.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuse = @"QGIconGestureCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuse];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:reuse];
    NSDictionary *a = _visible[indexPath.row];
    cell.imageView.image = a[@"icon"];
    cell.textLabel.text = a[@"name"];
    cell.detailTextLabel.text = a[@"summary"];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *a = _visible[indexPath.row];
    QGGestureListController *c = [QGGestureListController new];
    c.gestureKey = [NSString stringWithFormat:@"icon:%@", a[@"bid"]];
    c.title = a[@"name"];
    [self.navigationController pushViewController:c animated:YES];
}

@end
