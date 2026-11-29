//
//  ZLIslandManager.h
//  真灵动岛 / ZhenLingDongDao
//

#import <UIKit/UIKit.h>

@interface ZLIslandManager : NSObject

+ (instancetype)shared;

// 挂到系统灵动岛容器（SBSystemApertureViewController 的窗口）
- (void)attachToSystemAperture:(id)apertureVC;

// 处理一条通知；返回 YES 表示已被接管（原横幅可吞掉）
- (BOOL)handleNotificationRequest:(id)request;

// 系统岛展开时让位
- (void)systemApertureExpanded:(BOOL)expanded;

- (void)reloadPrefs;

@end
