#import "QGCompat.h"

// v0.3.41: picker for built-in system actions. Multi-select switches write
// {type:system, value:...} straight into the owning gesture's action array,
// exactly like QGAppListController does for apps.

@interface QGSystemActionListController () <UISearchBarDelegate>
@end

@implementation QGSystemActionListController {
    NSArray<NSDictionary *> *_catalog;
    NSArray<NSDictionary *> *_visible;
    UISearchBar *_searchBar;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"系统动作";
    _catalog = QGSystemActionCatalog();
    _visible = _catalog;
    _searchBar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)];
    _searchBar.delegate = self;
    _searchBar.placeholder = @"搜索动作";
    _searchBar.autocorrectionType = UITextAutocorrectionTypeNo;
    self.tableView.tableHeaderView = _searchBar;
    self.tableView.rowHeight = 56;
}

- (BOOL)isSelected:(NSString *)value {
    if (!value.length) return NO;
    for (NSDictionary *a in self.actionsArray) {
        if ([a isKindOfClass:[NSDictionary class]] && [a[@"type"] isEqualToString:@"system"] && [a[@"value"] isEqualToString:value]) return YES;
    }
    return NO;
}

- (void)switchChanged:(UISwitch *)sw {
    NSInteger row = sw.tag;
    if (row < 0 || row >= (NSInteger)_visible.count || !self.actionsArray) return;
    NSString *value = _visible[row][@"value"];
    if (sw.on) {
        if (![self isSelected:value]) {
            [self.actionsArray addObject:[NSMutableDictionary dictionaryWithDictionary:
                @{@"type": @"system", @"value": value, @"title": @"", @"icon": @""}]];
            [QGPrefsConfig.shared save];
        }
    } else {
        for (NSInteger i = (NSInteger)self.actionsArray.count - 1; i >= 0; i--) {
            NSDictionary *a = self.actionsArray[i];
            if ([a isKindOfClass:[NSDictionary class]] && [a[@"type"] isEqualToString:@"system"] && [a[@"value"] isEqualToString:value])
                [self.actionsArray removeObjectAtIndex:(NSUInteger)i];
        }
        [QGPrefsConfig.shared save];
    }
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    NSString *q = [searchText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (!q.length) {
        _visible = _catalog;
    } else {
        NSMutableArray *v = [NSMutableArray array];
        for (NSDictionary *d in _catalog) {
            if ([d[@"name"] localizedCaseInsensitiveContainsString:q] ||
                [d[@"detail"] localizedCaseInsensitiveContainsString:q] ||
                [d[@"value"] localizedCaseInsensitiveContainsString:q]) [v addObject:d];
        }
        _visible = v;
    }
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return _visible.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuse = @"QGSystemActionCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuse];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:reuse];
    NSDictionary *d = _visible[indexPath.row];
    cell.imageView.image = [UIImage systemImageNamed:d[@"symbol"] ?: @"gearshape"];
    cell.imageView.tintColor = [UIColor systemBlueColor];
    cell.textLabel.text = d[@"name"];
    cell.detailTextLabel.text = d[@"detail"];
    cell.detailTextLabel.numberOfLines = 2;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;

    UISwitch *sw = [cell.accessoryView isKindOfClass:[UISwitch class]] ? (UISwitch *)cell.accessoryView : nil;
    if (!sw) {
        sw = [UISwitch new];
        [sw addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
    }
    sw.tag = indexPath.row;
    sw.on = [self isSelected:d[@"value"]];
    return cell;
}

@end
