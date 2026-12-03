//
//  ZLPrefs.h
//  真灵动岛 / ZhenLingDongDao
//

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

#define ZL_DOMAIN           CFSTR("com.zhenlingdongdao.prefs")
#define ZL_RELOAD_NOTIFY    "com.zhenlingdongdao.reload"

// 多条通知同时上岛时的翻页方式
typedef NS_ENUM(NSInteger, ZLPageMode) {
    ZLPageModeAuto   = 0,  // 自动轮播：每条停留 stayDuration 秒后切下一条
    ZLPageModeManual = 1,  // 手动翻页：左右滑动切换，不自动切
};

@interface ZLPrefs : NSObject

@property (nonatomic, assign) BOOL      enabled;
@property (nonatomic, strong) NSArray  *enabledApps;      // NSArray<NSString *> bundle id
@property (nonatomic, assign) BOOL      disableLandscape;
@property (nonatomic, assign) BOOL      hideAfterScroll;
@property (nonatomic, assign) CGFloat   stayDuration;     // 1 - 15 秒
@property (nonatomic, assign) BOOL      backgroundVibrate;
@property (nonatomic, assign) BOOL      keepBanner;       // 是否同时保留系统横幅
@property (nonatomic, assign) BOOL      hideInApps;       // 1.9.95 任意 App 在前台时不弹岛
@property (nonatomic, assign) BOOL      customIsland;     // 1.9.102 YES=自绘三段式 NO=交回系统原生通知岛

// 通知堆叠与翻页
@property (nonatomic, assign) BOOL       stackEnabled;    // 通知堆叠总开关
@property (nonatomic, assign) ZLPageMode pageMode;        // 自动轮播 / 手动滑动
@property (nonatomic, assign) NSInteger  stackMax;        // 堆叠上限 1 - 10
@property (nonatomic, assign) BOOL       showCounter;     // 是否显示 1/N 计数


+ (instancetype)shared;
- (void)reload;

- (BOOL)shouldInterceptBundle:(NSString *)bundleID;

@end
