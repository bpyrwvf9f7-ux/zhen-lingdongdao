//
//  ZLIslandManager.h
//  真灵动岛 / ZhenLingDongDao
//

#import <UIKit/UIKit.h>

// 同时写 NSLog 和 /var/mobile/Library/Preferences/zhen.log
// （SpringBoard 以 root 运行，可写；用 Filza 打开即可看到日志）
// Tweak.xm 会被编译成 ObjC++，必须 extern "C" 才不会 name mangling。
#ifdef __cplusplus
extern "C" {
#endif
void ZLFileLog(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
#ifdef __cplusplus
}
#endif

@interface ZLIslandManager : NSObject

+ (instancetype)shared;

// 挂到系统灵动岛容器（SBSystemApertureViewController 的窗口）
- (void)attachToSystemAperture:(id)apertureVC;

// 处理一条通知；返回 YES 表示已被接管（原横幅可吞掉）
- (BOOL)handleNotificationRequest:(id)request;

// 系统岛展开时让位
- (void)systemApertureExpanded:(BOOL)expanded;

- (void)reloadPrefs;

// 手动触发一次（调试用，不依赖通知拦截是否命中）
- (void)testShow;

// 原生灵动岛：拿到 SBSystemApertureController 后回传
- (void)setApertureController:(id)controller;

@end
