//
//  ZLArchiveController.m
//  真灵动岛 - 存档管理
//

#import "ZLMenuKit.h"

@interface ZLArchiveController : ZLMenuController
@end

@implementation ZLArchiveController

- (instancetype)init
{
    if ((self = [super init])) {
        self.title = @"存档管理";
    }
    return self;
}

- (NSMutableDictionary *)archives
{
    id v = ZLPrefRead(@"archives");
    return [v isKindOfClass:[NSDictionary class]] ? [v mutableCopy] : [NSMutableDictionary dictionary];
}

- (void)saveArchives:(NSDictionary *)dict
{
    ZLPrefWrite(@"archives", dict);
}

- (NSArray *)paramKeys
{
    return @[@"notifystyle", @"headsize", @"hzspace", @"verticalspace",
             @"titlefont", @"msgfont", @"titlelines", @"msglines"];
}

- (void)buildMenu
{
    NSDictionary *all = [self archives];
    NSArray *names = [[all allKeys] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];

    NSMutableArray *rows = [NSMutableArray array];
    for (NSString *name in names) {
        NSDictionary *conf = all[name];
        ZLMenuRow *r = [ZLMenuRow navRow:name
                                subtitle:[self summaryFor:conf]
                                  detail:nil];
        r.handler = ^(ZLMenuRow *row) {
            [self confirmLoad:name];
        };
        [rows addObject:r];
    }

    NSString *footer = names.count
        ? @"点按存档即可读取；向左滑动可删除。"
        : @"还没有存档，点下面的按钮把当前样式保存下来。";
    [self addSection:@"存档" footer:footer rows:rows];

    ZLMenuRow *save = [ZLMenuRow buttonRow:@"保存当前参数为存档" handler:^(ZLMenuRow *row) {
        [self promptSave];
    }];
    [self addSection:nil footer:nil rows:@[save]];
}

- (NSString *)summaryFor:(NSDictionary *)conf
{
    double head = [conf[@"headsize"] doubleValue] ?: ZL_DEF_HEADSIZE;
    double tf = [conf[@"titlefont"] doubleValue] ?: ZL_DEF_TITLEFONT;
    NSInteger style = [conf[@"notifystyle"] integerValue];
    return [NSString stringWithFormat:@"%@ · 头像 %.0f · 标题 %.0f", style == 1 ? @"迷你" : @"经典", head, tf];
}

- (void)promptSave
{
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"保存存档"
                                                               message:@"给这套参数取一个名字"
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"例如：经典·大字";
        tf.text = [NSString stringWithFormat:@"%@ 样式", ZLMenuStyleIndex() == 1 ? @"迷你" : @"经典"];
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) wSelf = self;
    [ac addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        __strong typeof(wSelf) sSelf = wSelf;
        NSString *name = [ac.textFields.firstObject.text stringByTrimmingCharactersInSet:
                          [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!name.length) name = @"未命名存档";
        NSMutableDictionary *all = [sSelf archives];
        NSMutableDictionary *conf = [NSMutableDictionary dictionary];
        for (NSString *k in [sSelf paramKeys]) {
            id v = ZLPrefRead(k);
            if (v) conf[k] = v;
        }
        if (!conf.count) {
            conf[@"headsize"] = @(ZLPrefNumber(@"headsize", ZL_DEF_HEADSIZE));
        }
        all[name] = conf;
        [sSelf saveArchives:all];
        [sSelf reloadMenu];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)loadArchiveNamed:(NSString *)name
{
    NSDictionary *all = [self archives];
    NSDictionary *conf = all[name];
    if (![conf isKindOfClass:[NSDictionary class]]) return;
    for (NSString *k in [self paramKeys]) {
        if (conf[k]) ZLPrefWrite(k, conf[k]);
    }
    ZLPrefNotify();
}

- (void)confirmLoad:(NSString *)name
{
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"读取存档"
                                                               message:[NSString stringWithFormat:@"把「%@」的参数应用到当前样式？", name]
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) wSelf = self;
    [ac addAction:[UIAlertAction actionWithTitle:@"应用" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        __strong typeof(wSelf) sSelf = wSelf;
        [sSelf loadArchiveNamed:name];
        [sSelf reloadMenu];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath
{
    NSArray *rows = self.sections[indexPath.section][@"rows"];
    if (indexPath.row >= (NSInteger)rows.count) return nil;
    ZLMenuRow *row = rows[indexPath.row];
    if (![row.type isEqualToString:@"nav"]) return nil;

    __weak typeof(self) wSelf = self;
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
                                                                      title:@"删除"
                                                                    handler:^(UIContextualAction *action, UIView *src, void (^done)(BOOL)) {
        __strong typeof(wSelf) sSelf = wSelf;
        NSMutableDictionary *all = [sSelf archives];
        [all removeObjectForKey:row.title];
        [sSelf saveArchives:all];
        [sSelf reloadMenu];
        done(YES);
    }];
    return [UISwipeActionsConfiguration configurationWithActions:@[del]];
}

@end
