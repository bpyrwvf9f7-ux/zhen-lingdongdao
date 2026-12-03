//
//  ZLRootListController.m
//  真灵动岛 - 主菜单（参考 Nice 灵动岛的菜单结构重做）
//

#import "ZLMenuKit.h"
#import <notify.h>
#import <spawn.h>
#import <unistd.h>
#import <crt_externs.h>

extern char ***_NSGetEnviron(void);

@interface ZLRootListController : ZLMenuController
@end

@implementation ZLRootListController

- (instancetype)init
{
    if ((self = [super init])) {
        self.title = @"真灵动岛";
        self.showsHeaderCard = YES;
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem = nil;
}

- (void)buildMenu
{
    NSInteger count = [(NSArray *)(ZLPrefRead(@"enabledApps") ?: @[]) count];

    // 通知上岛
    ZLMenuRow *master = [ZLMenuRow switchRow:@"通知上岛" subtitle:nil key:@"enabled"];
    master.value = @YES;

    ZLMenuRow *apps = [ZLMenuRow navRow:@"应用选择"
                               subtitle:@"勾选哪些 App 的通知可以上岛"
                                 detail:NSClassFromString(@"ZLAppPickerController")];
    apps.value = count > 0 ? [NSString stringWithFormat:@"%ld 个", (long)count] : @"未选择";
    [self addSection:@"通知上岛"
              footer:@"使用系统原生灵动岛展示通知信息。关闭后所有通知都走系统横幅。"
                rows:@[master, apps]];

    // 灵动岛样式
    ZLMenuRow *style = [ZLMenuRow styleRow];
    ZLMenuRow *params = [ZLMenuRow navRow:@"自定义参数"
                                 subtitle:[self paramsSummary]
                                   detail:NSClassFromString(@"ZLParamController")];

    ZLMenuRow *oneKey = [ZLMenuRow buttonRow:@"一键设置" handler:^(ZLMenuRow *row) {
        [self confirmOneKey];
    }];

    ZLMenuRow *archive = [ZLMenuRow navRow:@"存档管理"
                                  subtitle:@"保存或加载自己喜欢的样式"
                                    detail:NSClassFromString(@"ZLArchiveController")];

    [self addSection:@"灵动岛样式"
              footer:@"经典：头像 + 应用名 + 两行内容；迷你：只保留头像的小胶囊。"
                rows:@[style, params, oneKey, archive]];

    // 测试
    ZLMenuRow *test = [ZLMenuRow buttonRow:@"测试通知" handler:^(ZLMenuRow *row) {
        [self fireTestNotification];
    }];
    [self addSection:@"测试"
              footer:@"发送一条本地测试通知，用来检查样式和显示效果，不发到任何服务器。"
                rows:@[test]];

    // 实用功能
    ZLMenuRow *tools = [ZLMenuRow navRow:@"实用功能"
                                subtitle:@"堆叠、翻页、停留时长、震动与横幅"
                                  detail:NSClassFromString(@"ZLToolsController")];
    [self addSection:@"功能"
              footer:nil
                rows:@[tools]];

    // 关于
    NSString *ver = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"1.0";
    ZLMenuRow *verRow = [ZLMenuRow infoRow:@"版本" value:ver];

    ZLMenuRow *reset = [ZLMenuRow dangerRow:@"恢复本页默认设置" handler:^(ZLMenuRow *row) {
        [self confirmReset];
    }];

    ZLMenuRow *respring = [ZLMenuRow dangerRow:@"安全注销" handler:^(ZLMenuRow *row) {
        [self confirmRespring];
    }];

    [self addSection:@"关于"
              footer:@"真灵动岛 © 2026 zhen · 仅用于 iOS 16 越狱设备"
                rows:@[verRow, reset, respring]];
}

- (NSString *)paramsSummary
{
    double head = ZLPrefNumber(@"headsize", ZL_DEF_HEADSIZE);
    double tf = ZLPrefNumber(@"titlefont", ZL_DEF_TITLEFONT);
    double mf = ZLPrefNumber(@"msgfont", ZL_DEF_MSGFONT);
    return [NSString stringWithFormat:@"头像 %.0f · 标题 %.0f · 正文 %.1f", head, tf, mf];
}

#pragma mark 动作

- (void)confirmOneKey
{
    NSString *styleName = ZLMenuStyleIndex() == 1 ? @"迷你" : @"经典";
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"一键设置"
                                                               message:[NSString stringWithFormat:@"是否使用「%@」样式的默认参数？", styleName]
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) wSelf = self;
    [ac addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        __strong typeof(wSelf) sSelf = wSelf;
        [sSelf applyDefaults];
        [sSelf reloadMenu];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)applyDefaults
{
    NSDictionary *defs = @{
        @"headsize":     @(ZL_DEF_HEADSIZE),
        @"hzspace":      @(ZL_DEF_HZSPACE),
        @"verticalspace":@(ZL_DEF_VSPACE),
        @"titlefont":    @(ZL_DEF_TITLEFONT),
        @"msgfont":      @(ZL_DEF_MSGFONT),
        @"titlelines":   @(ZL_DEF_TITLELINES),
        @"msglines":     @(ZL_DEF_MSGLINES),
    };
    for (NSString *k in defs) ZLPrefWrite(k, defs[k]);
    ZLPrefNotify();
}

- (void)confirmReset
{
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"恢复默认设置"
                                                               message:@"将把本插件所有设置恢复为默认值，是否继续？"
                                                        preferredStyle:UIAlertControllerStyleActionSheet];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) wSelf = self;
    [ac addAction:[UIAlertAction actionWithTitle:@"恢复默认" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        __strong typeof(wSelf) sSelf = wSelf;
        NSArray *keys = @[@"notifystyle", @"headsize", @"hzspace", @"verticalspace",
                          @"titlefont", @"msgfont", @"titlelines", @"msglines",
                          @"stackEnabled", @"pageMode", @"stackMax", @"showCounter",
                          @"stayDuration", @"backgroundVibrate", @"keepBanner",
                          @"disableLandscape", @"hideAfterScroll", @"hideInApps",
                          @"customIsland", @"enabled", @"enabledApps", @"styleStandard",
                          @"styleCompact", @"styleMini", @"archives"];
        for (NSString *k in keys) ZLPrefRemove(k);
        ZLPrefNotify();
        [sSelf reloadMenu];
    }]];
    ac.popoverPresentationController.sourceView = self.view;
    ac.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds),
                                                             CGRectGetMidY(self.view.bounds), 1, 1);
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)confirmRespring
{
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"安全注销"
                                                               message:@"注销后设置才会完全生效，是否立即注销？"
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"注销" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [self respring];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)respring
{
    const char *paths[] = { "/var/jb/usr/bin/killall", "/usr/bin/killall" };
    for (int i = 0; i < 2; i++) {
        if (access(paths[i], X_OK) != 0) continue;
        pid_t pid = 0;
        char *argv[] = { (char *)paths[i], (char *)"-9", (char *)"SpringBoard", NULL };
        int rc = posix_spawn(&pid, paths[i], NULL, NULL, argv, (char **)_NSGetEnviron());
        if (rc == 0) return;
    }
    // 兜底：通过 SpringBoard 的注销通知
    notify_post("com.apple.springboard.respring");
}

- (void)fireTestNotification
{
    CFPreferencesSetAppValue(CFSTR("testApp"), CFSTR("微信"), CFSTR("com.zhenlingdongdao.prefs"));
    CFPreferencesSetAppValue(CFSTR("testTitle"), CFSTR("真灵动岛"), CFSTR("com.zhenlingdongdao.prefs"));
    CFPreferencesSetAppValue(CFSTR("testBody"), CFSTR("这是一条测试通知，样式预览正常。"), CFSTR("com.zhenlingdongdao.prefs"));
    NSString *tok = [NSString stringWithFormat:@"%.0f", [NSDate date].timeIntervalSince1970 * 1000.0];
    CFPreferencesSetAppValue(CFSTR("testToken"), (__bridge CFStringRef)tok, CFSTR("com.zhenlingdongdao.prefs"));
    CFPreferencesAppSynchronize(CFSTR("com.zhenlingdongdao.prefs"));
    notify_post("com.zhenlingdongdao.reload");

    UIAlertController *ok = [UIAlertController alertControllerWithTitle:@"已发送"
                                                               message:@"测试通知已发出，请回到桌面查看灵动岛。"
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [ok addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ok animated:YES completion:nil];
}

@end
