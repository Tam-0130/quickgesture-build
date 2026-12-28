#import "QGCompat.h"

// Bottom corner gestures: segmented swipe-up rules.
// Row taps are routed here instead of relying on PSSpecifier's "detail" property
// (see QGRootListController.m for the crash this avoids).

@implementation QGCornerListController

@synthesize gestureKey = _gestureKey;

- (NSString *)gestureKey {
    if (_gestureKey == nil) _gestureKey = @"cornerLeft";
    return _gestureKey;
}

- (NSMutableArray *)segmentsArray {
    return [QGPrefsConfig.shared segmentsArrayForKey:self.gestureKey create:YES];
}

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
    [en setProperty:[NSString stringWithFormat:@"%@.enabled", self.gestureKey ?: @"cornerLeft"] forKey:@"key"];
    [en setProperty:[QGSwitchInfoCell class] forKey:@"cellClass"];
    [s addObject:en];

    PSSpecifier *g = [PSSpecifier groupSpecifierWithName:@"上滑分段触发"];
    [g setProperty:@YES forKey:@"qgGroup"];
    [g setProperty:@"每个分段定义一个触发距离（占屏幕高度的百分比）。上滑松手后，使用已越过的最近分段。分段绑定多个动作时呼出面板。" forKey:@"footerText"];
    [s addObject:g];

    NSMutableArray *segs = [self segmentsArray];
    for (NSUInteger i = 0; i < segs.count; i++) {
        NSMutableDictionary *seg = segs[i];
        NSNumber *percent = [seg[@"percent"] isKindOfClass:[NSNumber class]] ? seg[@"percent"] : @0;
        PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:[NSString stringWithFormat:@"分段 %lu", (unsigned long)i + 1]
                                                           target:self
                                                              set:NULL
                                                              get:NULL
                                                           detail:[QGSegmentEditController class]
                                                             cell:PSLinkCell
                                                             edit:Nil];
        [spec setProperty:@(i) forKey:@"index"];
        [spec setProperty:[NSString stringWithFormat:@"上滑 ≥ %.0f%% 屏幕", percent.doubleValue] forKey:@"subtitle"];
        [s addObject:spec];
    }

    PSSpecifier *add = [PSSpecifier preferenceSpecifierNamed:@"＋ 添加分段"
                                                       target:self
                                                          set:NULL
                                                          get:NULL
                                                       detail:nil
                                                         cell:PSButtonCell
                                                         edit:0];
    [add setTarget:self];
    [add setButtonAction:@selector(addSegment:)];
    [s addObject:add];
    return s;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    PSSpecifier *spec = QGSpecifierAtIndexPath(self.specifiers, indexPath);
    NSNumber *index = [spec propertyForKey:@"index"];
    if (!index) {
        [super tableView:tableView didSelectRowAtIndexPath:indexPath];
        return;
    }
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    NSMutableArray *segs = [self segmentsArray];
    NSInteger i = index.integerValue;
    if (i < 0 || i >= (NSInteger)segs.count) return;

    QGSegmentEditController *editor = [QGSegmentEditController new];
    editor.segmentDict = segs[i];
    editor.segmentsArray = segs;
    editor.segIndex = i;
    editor.title = [spec name];
    [self.navigationController pushViewController:editor animated:YES];
}

- (void)addSegment:(PSSpecifier *)spec {
    NSMutableDictionary *seg = [NSMutableDictionary dictionaryWithDictionary:
        @{@"percent": @50,
          @"actions": [NSMutableArray array]}];
    NSMutableArray *segs = [self segmentsArray];
    [segs addObject:seg];
    [QGPrefsConfig.shared save];

    QGSegmentEditController *editor = [QGSegmentEditController new];
    editor.segmentDict = seg;
    editor.segmentsArray = segs;
    editor.segIndex = segs.count - 1;
    editor.title = @"新分段";
    [self.navigationController pushViewController:editor animated:YES];
}

@end
