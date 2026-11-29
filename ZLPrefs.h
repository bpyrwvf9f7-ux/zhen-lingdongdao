//
//  ZLPrefs.h
//  真灵动岛 / ZhenLingDongDao
//

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

#define ZL_DOMAIN           CFSTR("com.zhenlingdongdao.prefs")
#define ZL_RELOAD_NOTIFY    "com.zhenlingdongdao.reload"

typedef NS_ENUM(NSInteger, ZLStyle) {
    ZLStyleStandard = 0,   // 图标 + 时间 + APP 名 + 标题 + 双行内容（不滚动）
    ZLStyleCompact  = 1,   // 图标 + 时间 + APP 名 + 标题 + 单行内容（滚动）
    ZLStyleMini     = 2,   // 图标 + 时间 + APP 名 + 标题 + 内容（同行滚动）
};

typedef NS_ENUM(NSInteger, ZLTapAction) {
    ZLTapActionDefault = 0,  // 默认事件（打开 App）
    ZLTapActionExpand  = 1,  // 展开 / 收起
    ZLTapActionNone    = 2,  // 无操作
};

typedef NS_ENUM(NSInteger, ZLPullAction) {
    ZLPullActionQuickReply = 0,  // 快捷回复（展开后进入回复输入）
    ZLPullActionExpand     = 1,  // 展开
    ZLPullActionNone       = 2,  // 无操作
};

@interface ZLPrefs : NSObject

@property (nonatomic, assign) BOOL      enabled;
@property (nonatomic, strong) NSArray  *enabledApps;      // NSArray<NSString *> bundle id
@property (nonatomic, assign) ZLStyle   style;
@property (nonatomic, assign) ZLTapAction  tapAction;
@property (nonatomic, assign) ZLPullAction pullAction;
@property (nonatomic, assign) BOOL      disableLandscape;
@property (nonatomic, assign) BOOL      hideAfterScroll;
@property (nonatomic, assign) CGFloat   scrollSpeed;      // 1 - 15
@property (nonatomic, assign) CGFloat   stayDuration;     // 1 - 15 秒
@property (nonatomic, assign) BOOL      backgroundVibrate;
@property (nonatomic, assign) BOOL      keepBanner;       // 是否同时保留系统横幅

+ (instancetype)shared;
- (void)reload;

- (BOOL)shouldInterceptBundle:(NSString *)bundleID;

@end
