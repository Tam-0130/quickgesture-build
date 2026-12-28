#import "QGCompat.h"

// Installed-app picker (plain table view, pushed from action editor).

@interface QGAppListController () <UISearchBarDelegate>
@end

@implementation QGAppListController {
    NSMutableArray *_apps;    // {name, bid, icon}
    NSMutableArray *_visible;
    UISearchBar *_searchBar;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"选择 App";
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
        // iOS 17: LSApplicationRecord claims to respond to -icon but throws
        // NSInvalidArgumentException on call. Catch it and fall back to a
        // SF Symbol (icon is non-essential in the picker)
        UIImage *icon = [QGPrefsConfig iconSvcForBundleID:bid];
        if (!icon && [p respondsToSelector:@selector(icon)]) {
            @try {
                id r = [p performSelector:@selector(icon)];
                if ([r isKindOfClass:[UIImage class]]) icon = (UIImage *)r;
            } @catch (__unused NSException *e) { icon = nil; }
        }
        if (!icon) icon = [UIImage systemImageNamed:@"square.grid.2x2"];
        [_apps addObject:[NSMutableDictionary dictionaryWithDictionary:@{@"name": name, @"bid": bid, @"icon": icon}]];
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

- (BOOL)appIsSelected:(NSString *)bid {
    if (!self.actionsArray || !bid.length) return NO;
    for (NSDictionary *a in self.actionsArray) {
        if ([a isKindOfClass:[NSDictionary class]] && [a[@"type"] isEqualToString:@"app"] && [a[@"value"] isEqualToString:bid]) return YES;
    }
    return NO;
}

- (void)appSwitchChanged:(UISwitch *)sw {
    NSInteger row = sw.tag;
    if (row < 0 || row >= (NSInteger)_visible.count) return;
    NSDictionary *a = _visible[row];
    NSString *bid = a[@"bid"];
    NSMutableArray *acts = self.actionsArray;
    if (!acts || !bid.length) return;
    if (sw.on) {
        if (![self appIsSelected:bid]) {
            [acts addObject:[NSMutableDictionary dictionaryWithDictionary:@{@"type": @"app", @"value": bid, @"title": a[@"name"] ?: @"", @"icon": @""}]];
            [QGPrefsConfig.shared save];
        }
    } else {
        for (NSInteger i = (NSInteger)acts.count - 1; i >= 0; i--) {
            NSDictionary *x = acts[i];
            if ([x isKindOfClass:[NSDictionary class]] && [x[@"type"] isEqualToString:@"app"] && [x[@"value"] isEqualToString:bid]) {
                [acts removeObjectAtIndex:(NSUInteger)i];
            }
        }
        [QGPrefsConfig.shared save];
    }
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuse = @"QGAppCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuse];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:reuse];
    NSDictionary *a = _visible[indexPath.row];
    cell.imageView.image = a[@"icon"];
    cell.textLabel.text = a[@"name"];
    cell.detailTextLabel.text = a[@"bid"];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:11];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor] ?: [UIColor grayColor];
    // multi-select switch — ON means this app is already an action of the owning gesture
    if (self.actionsArray) {
        UISwitch *sw = (UISwitch *)cell.accessoryView;
        if (![sw isKindOfClass:[UISwitch class]]) {
            sw = [[UISwitch alloc] init];
            [sw addTarget:self action:@selector(appSwitchChanged:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = sw;
        }
        sw.tag = indexPath.row;
        sw.on = [self appIsSelected:a[@"bid"]];
    } else {
        cell.accessoryView = nil;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *a = _visible[indexPath.row];
    if (self.targetDict) {
        self.targetDict[@"type"] = @"app";
        self.targetDict[@"value"] = a[@"bid"];
        self.targetDict[@"title"] = a[@"name"];
        [QGPrefsConfig.shared save];
    }
    [self.navigationController popViewControllerAnimated:YES];
}

@end
