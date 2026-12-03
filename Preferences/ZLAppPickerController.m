//
//  ZLAppPickerController.m
//  真灵动岛 - 应用选择（原生控件版，和主菜单同一套视觉）
//

#import "ZLMenuKit.h"
#import <objc/runtime.h>
#import <objc/message.h>

static id ZLSend(id obj, SEL sel)
{
    if (!obj || ![obj respondsToSelector:sel]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(obj, sel);
}

static UIImage *ZLIconForBundle(NSString *bundleID)
{
    Class imgCls = objc_getClass("UIImage");
    SEL sel3 = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:");
    SEL sel2 = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:");
    if (imgCls && [imgCls respondsToSelector:sel3]) {
        UIImage *img = ((id (*)(id, SEL, id, int))objc_msgSend)(imgCls, sel3, bundleID, 2);
        if ([img isKindOfClass:[UIImage class]]) return img;
    }
    if (imgCls && [imgCls respondsToSelector:sel2]) {
        UIImage *img = ((id (*)(id, SEL, id))objc_msgSend)(imgCls, sel2, bundleID);
        if ([img isKindOfClass:[UIImage class]]) return img;
    }
    return nil;
}

@interface ZLAppPickerController : UITableViewController <UISearchResultsUpdating>
@property (nonatomic, strong) NSArray *apps;          // @[@{id,name,icon}]
@property (nonatomic, strong) NSArray *filtered;
@property (nonatomic, strong) NSMutableSet *selected;
@property (nonatomic, strong) UISearchController *search;
@end

@implementation ZLAppPickerController

- (instancetype)init
{
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        _selected = [NSMutableSet set];
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"应用选择";
    self.tableView.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self.tableView.rowHeight = 54.0;

    id cur = ZLPrefRead(@"enabledApps");
    if ([cur isKindOfClass:[NSArray class]]) {
        for (NSString *b in cur) {
            if ([b isKindOfClass:[NSString class]]) [self.selected addObject:b];
        }
    }

    self.search = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.search.searchResultsUpdater = self;
    self.search.obscuresBackgroundDuringPresentation = NO;
    self.navigationItem.searchController = self.search;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;

    [self loadApps];

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"全选"
                                                                              style:UIBarButtonItemStylePlain
                                                                             target:self
                                                                             action:@selector(toggleAll)];
}

- (void)loadApps
{
    NSMutableArray *out = [NSMutableArray array];
    Class wsCls = objc_getClass("LSApplicationWorkspace");
    if (wsCls) {
        id ws = ZLSend((id)wsCls, @selector(defaultWorkspace));
        NSArray *proxies = ZLSend(ws, @selector(allInstalledApplications));
        if ([proxies isKindOfClass:[NSArray class]]) {
            for (id proxy in proxies) {
                NSString *bid = ZLSend(proxy, @selector(bundleIdentifier));
                if (!bid.length) bid = [proxy valueForKey:@"bundleIdentifier"];
                if (![bid isKindOfClass:[NSString class]] || bid.length == 0) continue;
                if ([bid hasPrefix:@"com.apple."]) continue;

                NSString *name = nil;
                id ln = [proxy valueForKey:@"localizedName"];
                if ([ln isKindOfClass:[NSString class]]) name = ln;
                if (!name.length) name = bid;

                UIImage *icon = ZLIconForBundle(bid);
                [out addObject:@{@"id": bid, @"name": name, @"icon": icon ?: [NSNull null]}];
            }
        }
    }
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
    }];
    self.apps = out;
    self.filtered = out;
    [self.tableView reloadData];
}

- (void)toggleAll
{
    if (self.selected.count == self.apps.count) {
        [self.selected removeAllObjects];
    } else {
        for (NSDictionary *app in self.apps) [self.selected addObject:app[@"id"]];
    }
    [self save];
    [self.tableView reloadData];
}

- (void)save
{
    ZLPrefWrite(@"enabledApps", [self.selected allObjects] ?: @[]);
    ZLPrefNotify();
}

#pragma mark - 数据源

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return (NSInteger)self.filtered.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    return [NSString stringWithFormat:@"已选择 %lu 个应用", (unsigned long)self.selected.count];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    return @"勾选后，该应用的通知会直接上岛；未勾选的应用走系统横幅。";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    static NSString *cid = @"zlappcell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];
        cell.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
        cell.textLabel.font = [UIFont systemFontOfSize:16.0];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:11.0];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    }
    NSDictionary *app = self.filtered[indexPath.row];
    cell.textLabel.text = app[@"name"];
    cell.detailTextLabel.text = app[@"id"];
    id icon = app[@"icon"];
    cell.imageView.image = [icon isKindOfClass:[UIImage class]] ? icon : nil;

    BOOL on = [self.selected containsObject:app[@"id"]];
    UISwitch *sw = (UISwitch *)cell.accessoryView;
    if (![sw isKindOfClass:[UISwitch class]]) {
        sw = [[UISwitch alloc] init];
        sw.transform = CGAffineTransformMakeScale(0.82, 0.82);
        [sw addTarget:self action:@selector(appSwitchChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
    }
    sw.on = on;
    sw.tag = indexPath.row;
    return cell;
}

- (void)appSwitchChanged:(UISwitch *)sw
{
    NSInteger idx = sw.tag;
    if (idx < 0 || idx >= (NSInteger)self.filtered.count) return;
    NSDictionary *app = self.filtered[idx];
    if (sw.on) [self.selected addObject:app[@"id"]];
    else [self.selected removeObject:app[@"id"]];
    [self save];
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:0]
                  withRowAnimation:UITableViewRowAnimationNone];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController
{
    NSString *q = searchController.searchBar.text;
    if (!q.length) {
        self.filtered = self.apps;
    } else {
        NSPredicate *p = [NSPredicate predicateWithFormat:@"name CONTAINS[c] %@ OR id CONTAINS[c] %@", q, q];
        self.filtered = [self.apps filteredArrayUsingPredicate:p];
    }
    [self.tableView reloadData];
}

@end
