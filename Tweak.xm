//
//  Tweak.xm
//  真灵动岛 / ZhenLingDongDao
//
//  注入：SpringBoard
//  1) 拿到系统灵动岛容器 SBSystemApertureViewController，把内容挂进同一个窗口层级
//  2) 拦截选中 App 的通知横幅，转而走"上岛"
//

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <notify.h>
#import <objc/runtime.h>

#import "ZLIslandManager.h"
#import "ZLPrefs.h"

static void ZLRegisterReload(void)
{
    static int token = -1;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        notify_register_dispatch(ZL_RELOAD_NOTIFY, &token, dispatch_get_main_queue(), ^(int t) {
            [[ZLIslandManager shared] reloadPrefs];
        });
    });
}

#pragma mark - 系统灵动岛容器

%group gAperture

%hook SBSystemApertureViewController

- (void)viewDidLoad
{
    %orig;
    [[ZLIslandManager shared] attachToSystemAperture:self];
}

- (void)viewDidAppear:(BOOL)animated
{
    %orig;
    [[ZLIslandManager shared] attachToSystemAperture:self];
}

- (BOOL)isExpanded
{
    BOOL r = %orig;
    [[ZLIslandManager shared] systemApertureExpanded:r];
    return r;
}

%end

%end

#pragma mark - 通知横幅拦截

%group gBanner

%hook SBNotificationBannerDestination

- (void)presentNotificationRequest:(id)request
{
    ZLPrefs *prefs = [ZLPrefs shared];
    if (prefs.enabled && [[ZLIslandManager shared] handleNotificationRequest:request]) {
        // 已被接管，吞掉系统横幅
        return;
    }
    %orig;
}

%end

%end

#pragma mark - 入口

%ctor
{
    @autoreleasepool {
        [[ZLPrefs shared] reload];
        ZLRegisterReload();

        if (objc_getClass("SBSystemApertureViewController")) {
            %init(gAperture);
        }
        if (objc_getClass("SBNotificationBannerDestination")) {
            %init(gBanner);
        }
    }
}
