//
//  ZLApertureElement.h
//  真灵动岛 - 原生 SystemAperture element（独立实现）
//
//  实现参考 niceios ApertureInSB 的符号结构：
//    · 自定义 element（clientIdentifier / elementIdentifier / contentProvider）
//    · 六个内容视图：leading / trailing / primary / secondary / action / minimal
//    · 向 SAUISystemApertureManager 注册，并强引用返回的 SAUIElementAssertion
//
//  安全约定：
//    · 所有私有 API 调用都包 @try
//    · 访问 ivar 前先检查类型编码，避免野指针（1.5.5 就是崩在这）
//    · 任何一步失败立即写 nativeEnabled=NO 熔断，不再自动重试
//

#import <UIKit/UIKit.h>

@interface ZLApertureElement : NSObject

+ (instancetype)shared;

// 传入 SBSystemApertureViewController（由 tweak 在 viewDidLoad 时提供）
- (BOOL)installWithApertureController:(UIViewController *)vc;

// 内容更新
- (void)updateWithIcon:(UIImage *)icon
                   app:(NSString *)app
                 title:(NSString *)title
                  body:(NSString *)body;

// 立刻收起（清空文字/图标并取消 alerting，岛由系统自己缩回）
- (void)zlApplyRowLayout;
- (void)zlSetCardText:(NSString *)row1 body:(NSString *)row2;

- (void)dismissNow;
- (void)zlCheckPrefsTest;

// 是否已经注册成功
- (BOOL)isInstalled;

@end
