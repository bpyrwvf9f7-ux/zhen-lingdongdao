//
//  ZLMenuKit.h
//  真灵动岛 - 菜单基础组件
//

#import <UIKit/UIKit.h>

#define ZL_DOMAIN_STR @"com.zhenlingdongdao.prefs"

// 参数默认值（与 1.9.112 的硬编码布局保持一致，改参数前不影响观感）
#define ZL_DEF_STYLE          0
#define ZL_DEF_HEADSIZE      26.0
#define ZL_DEF_HZSPACE       66.0
#define ZL_DEF_VSPACE        84.0
#define ZL_DEF_TITLEFONT     15.0
#define ZL_DEF_MSGFONT       12.5
#define ZL_DEF_TITLELINES     1
#define ZL_DEF_MSGLINES       3

#ifdef __cplusplus
extern "C" {
#endif
id   ZLPrefRead(NSString *key);
void ZLPrefWrite(NSString *key, id value);
BOOL ZLPrefBool(NSString *key, BOOL fallback);
double ZLPrefNumber(NSString *key, double fallback);
NSInteger ZLPrefInt(NSString *key, NSInteger fallback);
void ZLPrefNotify(void);
void ZLPrefRemove(NSString *key);
NSInteger ZLMenuStyleIndex(void);   // 0 经典 1 迷你
#ifdef __cplusplus
}
#endif

@interface ZLMenuRow : NSObject

@property (nonatomic, copy)   NSString *type;       // switch / nav / button / slider / style / info / danger
@property (nonatomic, copy)   NSString *title;
@property (nonatomic, copy)   NSString *subtitle;
@property (nonatomic, copy)   NSString *key;
@property (nonatomic, strong) id          value;
@property (nonatomic, assign) Class         detailClass;
@property (nonatomic, assign) double      minValue;
@property (nonatomic, assign) double      maxValue;
@property (nonatomic, assign) double      step;
@property (nonatomic, copy)   NSString *(^valueText)(double v);
@property (nonatomic, copy)   void (^handler)(ZLMenuRow *row);
@property (nonatomic, copy)   void (^onToggle)(BOOL on);

+ (instancetype)switchRow:(NSString *)title subtitle:(NSString *)sub key:(NSString *)key;
+ (instancetype)navRow:(NSString *)title subtitle:(NSString *)sub detail:(Class)cls;
+ (instancetype)buttonRow:(NSString *)title handler:(void (^)(ZLMenuRow *))handler;
+ (instancetype)dangerRow:(NSString *)title handler:(void (^)(ZLMenuRow *))handler;
+ (instancetype)sliderRow:(NSString *)title key:(NSString *)key min:(double)mn max:(double)mx step:(double)st;
+ (instancetype)styleRow;
+ (instancetype)infoRow:(NSString *)title value:(NSString *)value;

@end

@interface ZLMenuController : UITableViewController

@property (nonatomic, strong) NSMutableArray *sections;   // @[@{@"header":..,@"footer":..,@"rows":@[]}]
@property (nonatomic, assign) BOOL showsHeaderCard;

- (void)addSection:(NSString *)header footer:(NSString *)footer rows:(NSArray *)rows;
- (void)reloadMenu;
- (void)pushControllerNamed:(NSString *)className;
- (UIColor *)cardColor;

@end

// 供子页复用：一行标题 + 说明的开关
@interface ZLToggleRow : NSObject
@end
