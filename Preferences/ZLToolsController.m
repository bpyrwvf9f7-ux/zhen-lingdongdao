//
//  ZLToolsController.m
//  真灵动岛 - 实用功能
//

#import "ZLMenuKit.h"

@interface ZLToolsController : ZLMenuController
@end

@implementation ZLToolsController

- (instancetype)init
{
    if ((self = [super init])) {
        self.title = @"实用功能";
    }
    return self;
}

- (void)buildMenu
{
    ZLMenuRow *stack = [ZLMenuRow switchRow:@"通知堆叠" subtitle:@"多条通知同时到达时合并成一个岛" key:@"stackEnabled"];
    stack.value = @YES;
    ZLMenuRow *counter = [ZLMenuRow switchRow:@"显示 1/N 计数" subtitle:nil key:@"showCounter"];
    counter.value = @YES;

    ZLMenuRow *autoPage = [ZLMenuRow switchRow:@"自动轮播" subtitle:@"关闭后改为左右滑动手动翻页" key:@"pageMode"];
    autoPage.value = @(ZLPrefInt(@"pageMode", 0) == 0);
    autoPage.onToggle = ^(BOOL on) {
        ZLPrefWrite(@"pageMode", @(on ? 0 : 1));
    };

    ZLMenuRow *stay = [ZLMenuRow sliderRow:@"停留时长" key:@"stayDuration" min:1 max:15 step:1];
    stay.value = @6;
    stay.valueText = ^NSString *(double v) { return [NSString stringWithFormat:@"%.0f 秒", v]; };

    ZLMenuRow *max = [ZLMenuRow sliderRow:@"堆叠上限" key:@"stackMax" min:1 max:10 step:1];
    max.value = @5;
    max.valueText = ^NSString *(double v) { return [NSString stringWithFormat:@"%.0f 条", v]; };

    [self addSection:@"堆叠与翻页" footer:@"堆叠上限最多 10 条；自动轮播会按停留时长逐条切换。"
                rows:@[stack, counter, autoPage, stay, max]];

    ZLMenuRow *vib = [ZLMenuRow switchRow:@"后台震动" subtitle:@"App 在后台时上岛并震动提醒" key:@"backgroundVibrate"];
    vib.value = @NO;
    ZLMenuRow *banner = [ZLMenuRow switchRow:@"保留系统横幅" subtitle:@"上岛的同时仍然显示系统横幅" key:@"keepBanner"];
    banner.value = @NO;
    [self addSection:@"提醒" footer:nil rows:@[vib, banner]];

    ZLMenuRow *land = [ZLMenuRow switchRow:@"横屏禁用" subtitle:nil key:@"disableLandscape"];
    land.value = @YES;
    ZLMenuRow *hideScroll = [ZLMenuRow switchRow:@"滚动结束隐藏" subtitle:nil key:@"hideAfterScroll"];
    hideScroll.value = @YES;
    ZLMenuRow *hideApp = [ZLMenuRow switchRow:@"任意 App 前台时不弹" subtitle:@"只在桌面和锁屏上岛" key:@"hideInApps"];
    hideApp.value = @YES;
    ZLMenuRow *custom = [ZLMenuRow switchRow:@"使用自绘灵动岛" subtitle:@"关闭后完全交回系统原生通知岛" key:@"customIsland"];
    custom.value = @YES;
    [self addSection:@"显示" footer:nil rows:@[land, hideScroll, hideApp, custom]];

    ZLMenuRow *fix = [ZLMenuRow buttonRow:@"应用并刷新" handler:^(ZLMenuRow *row) {
        ZLPrefNotify();
    }];
    [self addSection:nil footer:@"参数改动会即时写入，注销后完全生效。" rows:@[fix]];
}

- (void)reloadMenu
{
    [super reloadMenu];
}

@end
