//
//  ZLRootListController.m
//  真灵动岛 - 设置面板
//

#import <UIKit/UIKit.h>
#import <notify.h>

#import "ZLPrefHeaders.h"

#define ZL_DOMAIN_STR @"com.zhenlingdongdao.prefs"

@interface ZLRootListController : PSListController
@end

@implementation ZLRootListController
{
    NSArray *_zlSpecs;
}

- (NSArray *)specifiers
{
    if (_zlSpecs) return _zlSpecs;

    NSMutableArray *specs = [NSMutableArray array];

    // ---- 灵动通知设置 ----
    PSSpecifier *g1 = [PSSpecifier groupSpecifierWithName:@"灵动通知设置"];
    [g1 setProperty:@"开启后，被选中的应用通知会直接以灵动岛形式弹出。" forKey:@"footerText"];
    [specs addObject:g1];

    PSSpecifier *enabled = [PSSpecifier preferenceSpecifierNamed:@"开启灵动通知"
                                                          target:self
                                                             set:@selector(setPreferenceValue:specifier:)
                                                             get:@selector(readPreferenceValue:)
                                                          detail:nil
                                                            cell:PSSwitchCell
                                                            edit:nil];
    [enabled setProperty:ZL_DOMAIN_STR forKey:@"defaults"];
    [enabled setProperty:@"enabled" forKey:@"key"];
    [enabled setProperty:@YES forKey:@"default"];
    [specs addObject:enabled];

    // ---- 样式 ----
    PSSpecifier *g2 = [PSSpecifier groupSpecifierWithName:@"灵动岛通知窗口样式选择"];
    [g2 setProperty:@"三种样式：\n1. 图标 + 时间 + APP 名称 + 标题 + 双行内容（不滚动显示）\n2. 图标 + 时间 + APP 名称 + 标题 + 单行内容（滚动显示）\n3. 图标 + 时间 + APP 名称 + 标题 + 内容（同行滚动显示）"
             forKey:@"footerText"];
    [specs addObject:g2];

    PSSpecifier *style = [PSSpecifier preferenceSpecifierNamed:@"通知窗口样式"
                                                        target:self
                                                           set:@selector(setPreferenceValue:specifier:)
                                                           get:@selector(readPreferenceValue:)
                                                        detail:NSClassFromString(@"PSListItemsController")
                                                          cell:PSLinkListCell
                                                          edit:nil];
    [style setProperty:ZL_DOMAIN_STR forKey:@"defaults"];
    [style setProperty:@"style" forKey:@"key"];
    [style setProperty:@0 forKey:@"default"];
    [style setProperty:@[@0, @1, @2] forKey:@"values"];
    [style setProperty:@[@"标准（双行不滚动）", @"紧凑（单行滚动）", @"迷你（同行滚动）"] forKey:@"titles"];
    [specs addObject:style];

    // ---- 手势 ----
    PSSpecifier *g3 = [PSSpecifier groupSpecifierWithName:@"灵动岛通知点击 / 下拉手势操作设置"];
    [g3 setProperty:@"提示：下拉手势在横屏时禁用，以防止跳转。" forKey:@"footerText"];
    [specs addObject:g3];

    PSSpecifier *tap = [PSSpecifier preferenceSpecifierNamed:@"点击事件操作"
                                                      target:self
                                                         set:@selector(setPreferenceValue:specifier:)
                                                         get:@selector(readPreferenceValue:)
                                                      detail:NSClassFromString(@"PSListItemsController")
                                                        cell:PSLinkListCell
                                                        edit:nil];
    [tap setProperty:ZL_DOMAIN_STR forKey:@"defaults"];
    [tap setProperty:@"tapAction" forKey:@"key"];
    [tap setProperty:@0 forKey:@"default"];
    [tap setProperty:@[@0, @1, @2] forKey:@"values"];
    [tap setProperty:@[@"默认事件（打开 App）", @"展开 / 收起", @"无操作"] forKey:@"titles"];
    [specs addObject:tap];

    PSSpecifier *pull = [PSSpecifier preferenceSpecifierNamed:@"下拉手势操作"
                                                       target:self
                                                          set:@selector(setPreferenceValue:specifier:)
                                                          get:@selector(readPreferenceValue:)
                                                       detail:NSClassFromString(@"PSListItemsController")
                                                         cell:PSLinkListCell
                                                         edit:nil];
    [pull setProperty:ZL_DOMAIN_STR forKey:@"defaults"];
    [pull setProperty:@"pullAction" forKey:@"key"];
    [pull setProperty:@0 forKey:@"default"];
    [pull setProperty:@[@0, @1, @2] forKey:@"values"];
    [pull setProperty:@[@"快捷回复", @"展开", @"无操作"] forKey:@"titles"];
    [specs addObject:pull];

    // ---- 其他 ----
    PSSpecifier *g4 = [PSSpecifier groupSpecifierWithName:@"灵动岛通知其他设置"];
    [g4 setProperty:@"如果想要更好的支持，下拉等操作建议开启横屏禁用灵动岛。" forKey:@"footerText"];
    [specs addObject:g4];

    NSArray *switches = @[
        @[@"横屏禁灵动岛", @"disableLandscape", @YES],
        @[@"滚动结束隐藏", @"hideAfterScroll",  @YES],
        @[@"退后台震动",   @"backgroundVibrate", @NO],
        @[@"保留系统横幅", @"keepBanner",        @NO],
    ];
    for (NSArray *row in switches) {
        PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:row[0]
                                                        target:self
                                                           set:@selector(setPreferenceValue:specifier:)
                                                           get:@selector(readPreferenceValue:)
                                                        detail:nil
                                                          cell:PSSwitchCell
                                                          edit:nil];
        [s setProperty:ZL_DOMAIN_STR forKey:@"defaults"];
        [s setProperty:row[1] forKey:@"key"];
        [s setProperty:row[2] forKey:@"default"];
        [specs addObject:s];
    }

    PSSpecifier *speed = [PSSpecifier preferenceSpecifierNamed:@"内容滚动速度"
                                                        target:self
                                                           set:@selector(setPreferenceValue:specifier:)
                                                           get:@selector(readPreferenceValue:)
                                                        detail:nil
                                                          cell:PSSliderCell
                                                          edit:nil];
    [speed setProperty:ZL_DOMAIN_STR forKey:@"defaults"];
    [speed setProperty:@"scrollSpeed" forKey:@"key"];
    [speed setProperty:@8.0 forKey:@"default"];
    [speed setProperty:@1.0 forKey:@"min"];
    [speed setProperty:@15.0 forKey:@"max"];
    [speed setProperty:@YES forKey:@"showValue"];
    [specs addObject:speed];

    PSSpecifier *stay = [PSSpecifier preferenceSpecifierNamed:@"通知停留时长"
                                                       target:self
                                                          set:@selector(setPreferenceValue:specifier:)
                                                          get:@selector(readPreferenceValue:)
                                                       detail:nil
                                                         cell:PSSliderCell
                                                         edit:nil];
    [stay setProperty:ZL_DOMAIN_STR forKey:@"defaults"];
    [stay setProperty:@"stayDuration" forKey:@"key"];
    [stay setProperty:@6.0 forKey:@"default"];
    [stay setProperty:@1.0 forKey:@"min"];
    [stay setProperty:@15.0 forKey:@"max"];
    [stay setProperty:@YES forKey:@"showValue"];
    [specs addObject:stay];

    // ---- 应用选择 ----
    PSSpecifier *g5 = [PSSpecifier groupSpecifierWithName:@"拦截哪些应用"];
    [g5 setProperty:@"只有勾选的应用，通知才会以上岛形式弹出。" forKey:@"footerText"];
    [specs addObject:g5];

    PSSpecifier *apps = [PSSpecifier preferenceSpecifierNamed:@"选择应用程序"
                                                       target:self
                                                          set:nil
                                                          get:nil
                                                       detail:NSClassFromString(@"ZLAppPickerController")
                                                         cell:PSLinkCell
                                                         edit:nil];
    [specs addObject:apps];

    _zlSpecs = specs;
    return _zlSpecs;
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier
{
    [super setPreferenceValue:value specifier:specifier];
    notify_post("com.zhenlingdongdao.reload");
}

@end
