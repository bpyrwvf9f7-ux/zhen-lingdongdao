//
//  ZLIslandManager.m
//  真灵动岛 / ZhenLingDongDao
//
//  说明：
//  iOS 的"原生灵动岛"在 App 侧是 ActivityKit（只有 App 自己能为自己的 live activity 请求上岛）。
//  越狱侧能做的、也是社区通用做法，是拿到 SpringBoard 的 SBSystemApertureViewController，
//  把内容挂进系统岛所在的窗口层级，位置/尺寸/圆角/动画与系统岛一致。
//  这里就是这套实现。
//

#import "ZLIslandManager.h"
#import "ZLPrefs.h"
#import "ZLApertureElement.h"

extern void ZLSetTapBundle(NSString *b);

#import <QuartzCore/QuartzCore.h>
#import <AudioToolbox/AudioToolbox.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <math.h>
#import <dlfcn.h>

__attribute__((unused)) static NSArray *ZLAllWindows(void)
{
    NSMutableArray *wins = [NSMutableArray array];
    for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
        if (![s isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)s;
        for (UIWindow *w in ws.windows) {
            if (![wins containsObject:w]) [wins addObject:w];
        }
    }
    for (UIWindow *w in [UIApplication sharedApplication].windows) {
        if (![wins containsObject:w]) [wins addObject:w];
    }
    return wins;
}

__attribute__((unused)) static const CGFloat kCompactW    = 126.0;
__attribute__((unused)) static const CGFloat kCompactH    = 37.0;
__attribute__((unused)) static const CGFloat kExpandW     = 371.0;
__attribute__((unused)) static const CGFloat kStdH        = 160.0;
__attribute__((unused)) static const CGFloat kCompactExpH = 96.0;
__attribute__((unused)) static const CGFloat kMiniExpH    = 64.0;

// 原生 element 注册成功后置 YES：此后只推系统岛，不再画我们自己的岛
static BOOL gZKNativeTakeOver = NO;
static BOOL ZLNativeTakeOver(void);

#pragma mark - 日志

// 写到 /var/mobile/Library/Preferences/zhen.log
// 1.9.105：改成单条串行队列异步写、文件句柄常开，避免每一行都在 SpringBoard
// 主线程 open/seek/write/close（之前是卡顿的最大来源）。
void ZLFileLog(NSString *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);

    static dispatch_queue_t logQ;
    static NSFileHandle *logFH;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        logQ = dispatch_queue_create("com.zhenlingdongdao.filelog", DISPATCH_QUEUE_SERIAL);
        NSString *path = @"/var/mobile/Library/Preferences/zhen.log";
        NSFileManager *fm = [NSFileManager defaultManager];
        NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
        if ([attrs fileSize] > 4 * 1024 * 1024) {
            [fm removeItemAtPath:path error:nil];
        }
        if (![fm fileExistsAtPath:path]) {
            [fm createFileAtPath:path contents:nil attributes:nil];
        }
        logFH = [NSFileHandle fileHandleForWritingAtPath:path];
        @try { [logFH seekToEndOfFile]; } @catch (NSException *e) {}
    });

    if (!logQ || !logFH) return;
    NSDate *now = [NSDate date];
    dispatch_async(logQ, ^{
        static NSDateFormatter *df;
        if (!df) {
            df = [[NSDateFormatter alloc] init];
            df.dateFormat = @"HH:mm:ss";
        }
        NSString *line = [NSString stringWithFormat:@"%@  %@\n", [df stringFromDate:now], msg];
        NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
        @try { [logFH writeData:data]; } @catch (NSException *e) {}
    });
}

__attribute__((unused)) static BOOL ZLNativeTakeOver(void) { return gZKNativeTakeOver; }

#pragma mark - 应用信息

static NSString *ZLAppName(NSString *bundleID)
{
    Class proxyCls = objc_getClass("LSApplicationProxy");
    if (proxyCls && [proxyCls respondsToSelector:@selector(applicationProxyForIdentifier:)]) {
        id proxy = ((id (*)(id, SEL, id))objc_msgSend)(proxyCls, @selector(applicationProxyForIdentifier:), bundleID);
        if (proxy) {
            id name = [proxy valueForKey:@"localizedName"];
            if ([name isKindOfClass:[NSString class]] && [name length]) return name;
        }
    }
    return bundleID;
}

static UIImage *ZLAppIcon(NSString *bundleID)
{    Class imgCls = objc_getClass("UIImage");
    SEL sel3 = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:");
    SEL sel2 = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:");

    if (imgCls && [imgCls respondsToSelector:sel3]) {
        UIImage *img = ((id (*)(id, SEL, id, int))objc_msgSend)(imgCls, sel3, bundleID, 2);
        if ([img isKindOfClass:[UIImage class]]) return img;
    }
    if (imgCls && [imgCls respondsToSelector:sel2]) {
        UIImage *img = ((id (*)(id, SEL, id))objc_msgSend)(imgCls, sel2, bundleID);
        if ([img isKindOfClass:[UIImage class]]) return img;
    }
    if ([UIImage respondsToSelector:@selector(systemImageNamed:)]) {
        return [UIImage systemImageNamed:@"app.fill"];
    }
    return nil;
}

// 1.9.112：给触发器/其他模块用的图标入口，微信通知 bundle 也能拿到真图标
UIImage *ZLIconForBundle(NSString *bundleID)
{
    if ([bundleID isEqualToString:@"com.tencent.wx"] || [bundleID isEqualToString:@"微信"]) {
        bundleID = @"com.tencent.xin";
    }
    return ZLAppIcon(bundleID);
}

// 秒开 App。
// SpringBoard 自己点图标走的是 FBSSystemService -openApplication:options:withResult:，
// 比 LSApplicationWorkspace -openApplicationWithBundleID: 少一次 LaunchServices 往返，
// 体感差别很明显（前者基本"点完就上"，后者要愣一下）。
// 两条路都是跨进程 XPC，必须离开主线程；这里放在一条 user-interactive 的串行队列上，
// 点下去立即返回，不会占住 SpringBoard 的主线程。
__attribute__((unused)) 
#pragma mark - 多条的条数累加

// 微信这类通知的正文常是「你收到了一条微信消息」，多条堆叠时应该变成
// 「你收到了2条微信消息」。这里把正文里的条数（中文数字或阿拉伯数字）统一
// 改写成当前同一 App 在岛内堆叠的条数。
static NSRegularExpression *ZLCountRegex(void)
{
    static NSRegularExpression *rx;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        rx = [NSRegularExpression regularExpressionWithPattern:@"(你收到了?)([0-9]+|[一二三四五六七八九十两]+)(条)"
                                                       options:0
                                                         error:NULL];
    });
    return rx;
}
// 统计岛内同一个 App 目前堆叠了多少条
#pragma mark - 快捷回复（NCNotificationRequest action）

// 找出这条通知里"文本输入型"的回复 action：
// 先看 category.actions / request.actions 的 behavior（1 = UNNotificationActionBehaviorTextInput），
// 再看 identifier 里带 reply 的，最后退回 actionWithIdentifier:@"reply"。
// 执行回复 action：NCNotificationDispatcher 有多个版本的 performAction，逐个试；都不行就回退打开 App
#pragma mark - ZLIslandManager

@interface ZLIslandManager ()
{
    NSTimer     *_advanceTimer;
    NSMutableArray<NSDictionary *> *_queue;   // 通知堆叠队列（旧 → 新）
    NSInteger    _pageIndex;
    NSInteger    _loopsLeft;                  // 自动轮播剩余切换次数
    NSString    *_currentBundle;
    BOOL        _systemExpanded;
}

- (void)enqueueItem:(NSDictionary *)item;
- (void)showPage:(NSInteger)index animated:(BOOL)animated;
- (void)hideAnimated:(BOOL)animated;
- (void)zlProbeAperture:(UIViewController *)vc;
- (void)zlPushToNativeElement:(NSDictionary *)item;
- (void)zlProbeFallback;
@end

#pragma mark 状态栏挤压（原生灵动岛展开时，左侧时间 / 右侧信号电量被推向两侧并淡出）
// 所有窗口里的状态栏视图（前台桌面 / 应用 / 锁屏各有一份）
// 状态栏里的图标条目（时间 / 电池 / 信号 / Wi-Fi）。
// 优先按 ItemView 命名取，取不到再按具体图标名兜底。
#pragma mark - 原生 element（把内容交给系统岛）

// 结论（从设备日志里拿到的真实接口）：
//   SBSystemApertureProvidedContentElement
//     -initWithIdentifier:contentProvider:
//     -leadingView / -trailingView / -minimalView
//     -layoutMode / -setLayoutMode:reason: / -preferredLayoutMode
//     -sizeThatFitsSize:forProvidedView:inLayoutMode:
//   cleaner 的做法不是自己写 element，而是直接实例化系统这个类，
//   把我们的 contentProvider 塞进去，再把 element 交给
//   [SAUISystemApertureManager registerElement:]。
//   之后的容器尺寸、圆角、展开动画、状态栏挤压全部由系统完成。
static NSDictionary *ZLProtocolTypes(void)
{
    static NSMutableDictionary *map;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        map = [NSMutableDictionary dictionary];
        NSArray *templates = @[@"SBSystemApertureProvidedContentElement",
                               @"SBRecordingIndicatorSystemApertureElement",
                               @"SBSystemApertureStatusBarPillElement",
                               @"SBSystemApertureSceneElement"];
        for (NSString *tn in templates) {
            Class c = NSClassFromString(tn);
            if (!c) continue;
            // 类自身 + 它遵守的协议，全部记下来当方法签名表
            unsigned int n = 0;
            Method *ms = class_copyMethodList(c, &n);
            for (unsigned int i = 0; i < n; i++) {
                const char *sel = sel_getName(method_getName(ms[i]));
                const char *ty = method_getTypeEncoding(ms[i]);
                if (sel && ty) map[@(sel)] = @(ty);
            }
            if (ms) free(ms);

            Protocol * __unsafe_unretained *ps = class_copyProtocolList(c, &n);
            for (unsigned int i = 0; i < n; i++) {
                for (int req = 1; req >= 0; req--) {
                    unsigned int mc = 0;
                    struct objc_method_description *md = protocol_copyMethodDescriptionList(ps[i], req, YES, &mc);
                    for (unsigned int j = 0; md && j < mc; j++) {
                        if (!md[j].name || !md[j].types) continue;
                        map[NSStringFromSelector(md[j].name)] = @(md[j].types);
                    }
                    if (md) free(md);
                }
            }
            if (ps) free(ps);
        }
        ZLFileLog(@"[native] protocol types learned=%lu", (unsigned long)map.count);
    });
    return map;
}

// 兜底基类：系统问到我们没实现的方法时返回零值并记日志，而不是崩掉 SpringBoard
@interface ZLForwardBase : NSObject
@end

@implementation ZLForwardBase

- (BOOL)respondsToSelector:(SEL)aSelector
{
    if ([super respondsToSelector:aSelector]) return YES;
    return ZLProtocolTypes()[NSStringFromSelector(aSelector)] != nil;
}

- (NSMethodSignature *)methodSignatureForSelector:(SEL)aSelector
{
    NSMethodSignature *sig = [super methodSignatureForSelector:aSelector];
    if (sig) return sig;
    NSString *types = ZLProtocolTypes()[NSStringFromSelector(aSelector)];
    if (!types) {
        ZLFileLog(@"[native] unknown selector %@", NSStringFromSelector(aSelector));
        types = @"@@:";
    }
    return [NSMethodSignature signatureWithObjCTypes:types.UTF8String];
}

- (void)forwardInvocation:(NSInvocation *)inv
{
    ZLFileLog(@"[native] %@ asked %@ ret=%s", NSStringFromClass([self class]),
              NSStringFromSelector(inv.selector), inv.methodSignature.methodReturnType);
    NSUInteger len = inv.methodSignature.methodReturnLength;
    if (len > 0) {
        void *buf = calloc(1, len);
        [inv setReturnValue:buf];
        free(buf);
    }
}

@end

// 我们提供给系统内容的对象：只描述"长什么样、多大"，排版交给系统
@interface ZLContentProvider : ZLForwardBase
@property (nonatomic, copy) NSString *clientIdentifier;
@property (nonatomic, copy) NSString *elementIdentifier;
@property (nonatomic, copy) NSString *elementDescription;
@property (nonatomic, assign) NSInteger layoutMode;
@property (nonatomic, assign) NSInteger preferredLayoutMode;
@property (nonatomic, assign) NSInteger minimumSupportedLayoutMode;
@property (nonatomic, assign) NSInteger maximumSupportedLayoutMode;
@property (nonatomic, strong) UIView *leadingView;
@property (nonatomic, strong) UIView *trailingView;
@property (nonatomic, strong) UIView *minimalView;
@property (nonatomic, strong) UIImageView *pcIcon;
@property (nonatomic, strong) UILabel *pcLabel;
@property (nonatomic, assign) CGFloat pcTextW;
@property (nonatomic, weak) id elementHost;
@property (nonatomic, weak) id layoutHost;
@end

@implementation ZLContentProvider

- (instancetype)init
{
    if ((self = [super init])) {
        _clientIdentifier = @"com.zhenlingdongdao.tweak";
        _elementIdentifier = @"com.zhenlingdongdao.provided";
        _elementDescription = @"通知";
        _layoutMode = 1;
        _preferredLayoutMode = 1;
        _minimumSupportedLayoutMode = 1;
        _maximumSupportedLayoutMode = 2;

        // leading：应用图标
        _pcIcon = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 26, 26)];
        _pcIcon.contentMode = UIViewContentModeScaleAspectFit;
        _pcIcon.layer.cornerRadius = 6.0;
        _pcIcon.layer.masksToBounds = YES;
        _leadingView = _pcIcon;

        // trailing：一行文字（UILabel 的 intrinsicContentSize 由系统直接采用）
        _pcLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 120, 26)];
        _pcLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium];
        _pcLabel.textColor = [UIColor whiteColor];
        _pcLabel.numberOfLines = 1;
        _pcLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _trailingView = _pcLabel;

        // minimal：同一张图标缩小版
        UIImageView *mini = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 22, 22)];
        mini.contentMode = UIViewContentModeScaleAspectFit;
        mini.layer.cornerRadius = 5.0;
        mini.layer.masksToBounds = YES;
        _minimalView = mini;
    }
    return self;
}

- (id)viewProvider { return self; }

// 推通知时调用：把应用图标贴到 leading / minimal 上
- (void)setContentWithIcon:(UIImage *)icon
{
    if (![icon isKindOfClass:[UIImage class]]) return;
    _pcIcon.image = icon;
    ((UIImageView *)_minimalView).image = icon;
}

// 真正把一条通知写进去：图标 + "微信  正文"
- (void)setContentWithIcon:(UIImage *)icon app:(NSString *)app body:(NSString *)body
{
    if ([icon isKindOfClass:[UIImage class]]) {
        _pcIcon.image = icon;
        ((UIImageView *)_minimalView).image = icon;
    }
    NSMutableString *line = [NSMutableString string];
    if (app.length) [line appendString:app];
    if (body.length) {
        if (line.length) [line appendString:@"  "];
        [line appendString:body];
    }
    _pcLabel.text = line;
    CGFloat w = ceil([line sizeWithAttributes:@{NSFontAttributeName: _pcLabel.font}].width) + 8.0;
    if (w < 40.0) w = 40.0;
    if (w > 300.0) w = 300.0;
    _pcTextW = w;
    _pcLabel.frame = CGRectMake(0, 0, w, 26);
    [_pcLabel invalidateIntrinsicContentSize];
    ZLFileLog(@"[native] contentProvider 写入 app=%@ body=%@ 文字宽=%.1f", app, body, w);
}


- (BOOL)shouldSuppressElementWhileOnCoversheet { return NO; }
- (BOOL)shouldSuppressElementWhileOtherElementsPresent { return NO; }
- (BOOL)shouldSuppressElementWhilePresentingAppWithBundleId:(id)b { return NO; }
- (BOOL)_canShowWhileLocked { return YES; }

- (CGSize)sizeThatFitsSize:(CGSize)size forProvidedView:(UIView *)v inLayoutMode:(NSInteger)mode
{
    CGFloat need = 26.0 + 6.0 + MAX(40.0, _pcTextW) + 24.0;
    CGFloat sw = 430.0;
    CGSize ss = [UIScreen mainScreen].bounds.size;
    if (ss.width > 1.0 && ss.height > 1.0) sw = MIN(ss.width, ss.height);
    if (need > sw - 23.0) need = sw - 23.0;
    if (need < 167.0) need = 167.0;
    return CGSizeMake(need, 36.67);
}

- (NSDirectionalEdgeInsets)preferredEdgeOutsetsForLayoutMode:(NSInteger)mode
                                             suggestedOutsets:(NSDirectionalEdgeInsets)suggested
                                               maximumOutsets:(NSDirectionalEdgeInsets)maximum
{
    CGFloat sensorW = 125.33;
    CGFloat need = 26.0 + 6.0 + MAX(40.0, _pcTextW) + 24.0;
    CGFloat sw = 430.0;
    CGSize ss = [UIScreen mainScreen].bounds.size;
    if (ss.width > 1.0 && ss.height > 1.0) sw = MIN(ss.width, ss.height);
    if (need > sw - 23.0) need = sw - 23.0;
    if (need < 167.0) need = 167.0;
    CGFloat extra = (need - sensorW) / 2.0;
    if (extra < 0.0) extra = 0.0;
    CGFloat capL = fabs(maximum.leading) > 1.0 ? fabs(maximum.leading) : 141.0;
    CGFloat capT = fabs(maximum.trailing) > 1.0 ? fabs(maximum.trailing) : 141.0;
    if (extra > capL) extra = capL;
    if (extra > capT) extra = capT;
    NSDirectionalEdgeInsets o = suggested;
    o.top = suggested.top < 0.0 ? suggested.top : 0.0;
    o.leading = (maximum.leading < 0) ? -extra : extra;
    o.trailing = (maximum.trailing < 0) ? -extra : extra;
    return o;
}

- (void)handleElementViewEvent:(id)event
{
    ZLFileLog(@"[native] viewEvent %@", event);
}

- (void)contentProviderWillTransitionToSize:(CGSize)size
                            inContainerView:(UIView *)container
                      transitionCoordinator:(id)coordinator
{
    ZLFileLog(@"[native] transition to %@", NSStringFromCGSize(size));
}

- (void)layoutHostContainerViewDidLayoutSubviews:(UIView *)v {}

@end


// 原生注入开关：默认关闭。1.3.5 那次注入把 SpringBoard 带进了安全模式，
// 在把 provider 接口彻底摸清、并做过内存内自检之前，绝不在通知链路上自动注册。
static id gZLProvidedElement = nil;
static ZLContentProvider *gZLPCEProvider = nil;   // 内容型 element 的 provider（要一直持有）

// 学 niceios：element 的活跃身份靠 SAUIElementAssertion，必须强引用住，
// 否则它被释放后 element 立刻失去 active 状态，系统就不会渲染（这就是我们一直不出图的原因）。
static id gZLElementAssertion = nil;

static BOOL ZLNativeEnabled(void)
{
    // 只用系统原生岛。
    return YES;
}


#pragma mark 真正实现系统协议的 element 对象

// 契约来自设备日志里的协议方法表：
//   SAElement              required: -viewProvider
//   SAUIElementViewProviding required: -leadingView -trailingView -minimalView
//   SAUILayoutSpecifying   required: -layoutMode -preferredLayoutMode
//                                    -setLayoutMode:reason:
//                                    -minimumSupportedLayoutMode -maximumSupportedLayoutMode
//   SAAlertBehavior        required: -hasAlertBehavior
// 1.3.5 崩在 -initWithIdentifier:contentProvider: 内部（系统对参数发 elementIdentifier），
// 所以这里完全不碰那个初始化器，自己造对象、自己实现这些方法。
// 用系统自己的 SBSystemApertureStatusBarPillElement 当 element 本体。
// 系统对自家类知道怎么建 VC、怎么量尺寸、怎么动画，我们只负责往里塞视图，
// 崩溃面比自造类小一个量级。自造类只在系统类缺失时兜底。
@class ZLNativeElement;
static id ZLMakeNativeElement(void)
{
    static id elem = nil;
    if (elem) return elem;

    Class pill = NSClassFromString(@"SBSystemApertureStatusBarPillElement");
    SEL initSel = NSSelectorFromString(@"initWithStatusBarStyleOverrides:");
    if (pill && [pill instancesRespondToSelector:initSel]) {
        @try {
            id obj = ((id (*)(id, SEL, unsigned long long))objc_msgSend)(
                ((id (*)(id, SEL))objc_msgSend)(pill, @selector(alloc)),
                initSel, (unsigned long long)0);
            if (obj) {
                elem = obj;
                ZLFileLog(@"[native] element = system pill");
                return elem;
            }
        } @catch (NSException *e) {
            ZLFileLog(@"[native] pill init threw %@", e.reason);
        }
    }
    Class fallback = NSClassFromString(@"ZLNativeElement");
    elem = fallback ? ((id (*)(id, SEL))objc_msgSend)(((id (*)(id, SEL))objc_msgSend)(fallback, @selector(alloc)), @selector(init)) : nil;
    ZLFileLog(@"[native] element = ZLNativeElement (fallback)");
    return elem;
}

static void ZLSetElementView(id elem, NSString *ivarName, UIView *v)
{
    if (!elem || !v) return;
    Ivar iv = class_getInstanceVariable(object_getClass(elem), ivarName.UTF8String);
    if (!iv) iv = class_getInstanceVariable([elem class], ivarName.UTF8String);
    if (iv) { object_setIvar(elem, iv, v); return; }
    // 没有同名 ivar 就走 KVC，失败就算了，绝不能把 SpringBoard 带走
    @try { [elem setValue:v forKey:[ivarName stringByTrimmingCharactersInSet:
                                [NSCharacterSet characterSetWithCharactersInString:@"_"]]]; }
    @catch (NSException *e) { ZLFileLog(@"[native] set %@ threw %@", ivarName, e.reason); }
}

@interface ZLNativeElement : NSObject
@property (nonatomic, copy) NSString *elementIdentifier;
@property (nonatomic, copy) NSString *clientIdentifier;
@property (nonatomic, strong) UIView *leadingView;
@property (nonatomic, strong) UIView *trailingView;
@property (nonatomic, strong) UIView *minimalView;
@property (nonatomic, assign) NSInteger layoutMode;
@property (nonatomic, assign) NSInteger preferredLayoutMode;
@property (nonatomic, weak) id elementHost;
@end

@implementation ZLNativeElement

- (instancetype)init
{
    if ((self = [super init])) {
        _elementIdentifier = @"com.zhenlingdongdao.notification";
        _clientIdentifier  = @"com.zhenlingdongdao.tweak";
        _layoutMode = 1;
        _preferredLayoutMode = 1;
    }
    return self;
}

// ---- SAElement ----
- (id)viewProvider { return self; }

// 系统会直接问这几个（日志里 -element 就是被调了但我们没实现，
// 走 forwardInvocation 返回 nil，系统就判定 element 无效）
- (id)element { return self; }
- (UIView *)detachedMinimalView { return _minimalView; }
- (UIColor *)activeTintColor { return [UIColor whiteColor]; }
- (BOOL)isSuppressed { return NO; }
- (void)setSuppressed:(BOOL)s { }
- (BOOL)requiresSuppressionFromSystemAperture { return NO; }
- (BOOL)acceptsFullScreenTransitionFromSceneWithIdentifier:(id)a ofBundleId:(id)b { return NO; }
- (BOOL)shouldSuppressElementWhilePresentingSceneWithIdentifier:(id)a { return NO; }
- (unsigned long long)representedStatusBarStyleOverrides { return 0; }

// ---- SBUISystemApertureElement 里系统会直接问的几个 ----
// 缺 -hasActivityBehavior 会 unrecognized selector（SAActivityBehavior 的 required）
- (BOOL)hasActivityBehavior { return YES; }
- (id)activityHost { return self; }
- (void)setActivityHost:(id)host { }
- (BOOL)isActivityElement { return YES; }
- (BOOL)shouldBeVisible { return YES; }
- (UIColor *)keyColor { return [UIColor blackColor]; }
- (NSURL *)launchURL { return nil; }
- (id)launchAction { return nil; }
- (NSString *)associatedAppBundleIdentifier { return _clientIdentifier; }
- (BOOL)preventsAutomaticDismissal { return NO; }
- (BOOL)isMinimalPresentationPossible { return YES; }
- (BOOL)isRequestingMenuPresentation { return NO; }
- (id)scene
{
    for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
        if ([s isKindOfClass:[UIWindowScene class]]) return s;
    }
    return nil;
}
- (NSString *)elementDescription { return @"通知"; }

// ---- SAUIElementViewProviding ----
// leading / trailing / minimal 用上面的属性直接合成 getter

// ---- SAUILayoutSpecifying ----
- (NSInteger)minimumSupportedLayoutMode { return 1; }
- (NSInteger)maximumSupportedLayoutMode { return 1; }
- (void)setLayoutMode:(NSInteger)mode reason:(NSInteger)reason
{
    _layoutMode = mode;
    ZLFileLog(@"[native] setLayoutMode %ld reason %ld", (long)mode, (long)reason);
}

- (NSDirectionalEdgeInsets)preferredEdgeOutsetsForLayoutMode:(NSInteger)mode
                                             suggestedOutsets:(NSDirectionalEdgeInsets)suggested
                                               maximumOutsets:(NSDirectionalEdgeInsets)maximum
{
    return suggested;
}

- (CGSize)sizeThatFitsSize:(CGSize)size forProvidedView:(UIView *)v inLayoutMode:(NSInteger)mode
{
    return size;
}

- (void)layoutHostContainerViewWillLayoutSubviews:(UIView *)v {}
- (void)layoutHostContainerViewDidLayoutSubviews:(UIView *)v {}

// ---- SAAlertBehavior ----
- (BOOL)hasAlertBehavior { return NO; }

// ---- 抑制策略：一律不抑制，别让系统因为我们把岛藏起来 ----
- (BOOL)shouldSuppressElementWhileOnCoversheet { return NO; }
- (BOOL)shouldSuppressElementWhileOtherElementsPresent { return NO; }
- (BOOL)shouldSuppressElementWhilePresentingAppWithBundleId:(id)b { return NO; }
- (BOOL)_canShowWhileLocked { return YES; }
- (void)elementRequestsNegativeResponse:(id)r {}
- (void)elementRequestsSignificantUpdateTransition:(id)r {}

// 只有白名单里的方法才承认"我实现了"，其余一律 NO，避免系统按错误假设调进来
- (BOOL)respondsToSelector:(SEL)aSelector
{
    static NSArray *whitelist;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        whitelist = @[@"viewProvider", @"elementDescription", @"elementHost", @"setElementHost:",
                      @"activityHost", @"setActivityHost:", @"isActivityElement", @"shouldBeVisible",
                      @"element", @"detachedMinimalView", @"activeTintColor",
                      @"isSuppressed", @"setSuppressed:", @"requiresSuppressionFromSystemAperture",
                      @"acceptsFullScreenTransitionFromSceneWithIdentifier:ofBundleId:",
                      @"shouldSuppressElementWhilePresentingSceneWithIdentifier:",
                      @"representedStatusBarStyleOverrides",
                      @"hasActivityBehavior", @"hasAlertBehavior", @"keyColor", @"launchURL",
                      @"launchAction", @"associatedAppBundleIdentifier", @"preventsAutomaticDismissal",
                      @"isMinimalPresentationPossible", @"isRequestingMenuPresentation", @"scene",
                      @"leadingView", @"trailingView", @"minimalView",
                      @"layoutMode", @"preferredLayoutMode", @"setLayoutMode:reason:",
                      @"minimumSupportedLayoutMode", @"maximumSupportedLayoutMode",
                      @"preferredEdgeOutsetsForLayoutMode:suggestedOutsets:maximumOutsets:",
                      @"sizeThatFitsSize:forProvidedView:inLayoutMode:",
                      @"layoutHostContainerViewWillLayoutSubviews:",
                      @"layoutHostContainerViewDidLayoutSubviews:",
                      @"hasAlertBehavior", @"shouldSuppressElementWhileOnCoversheet",
                      @"shouldSuppressElementWhileOtherElementsPresent",
                      @"shouldSuppressElementWhilePresentingAppWithBundleId:",
                      @"_canShowWhileLocked", @"elementRequestsNegativeResponse:",
                      @"elementRequestsSignificantUpdateTransition:",
                      @"elementIdentifier", @"clientIdentifier"];
    });
    if ([whitelist containsObject:NSStringFromSelector(aSelector)]) return YES;
    return [super respondsToSelector:aSelector];
}

// 真被调了未知方法也兜住并记日志，别让它把 SpringBoard 带走
- (NSMethodSignature *)methodSignatureForSelector:(SEL)aSelector
{
    NSMethodSignature *sig = [super methodSignatureForSelector:aSelector];
    if (sig) return sig;
    NSString *types = ZLProtocolTypes()[NSStringFromSelector(aSelector)];
    return [NSMethodSignature signatureWithObjCTypes:(types ?: @"@@:").UTF8String];
}

- (void)forwardInvocation:(NSInvocation *)inv
{
    ZLFileLog(@"[native] element unexpected %@ — 需要补实现", NSStringFromSelector(inv.selector));
    NSUInteger len = inv.methodSignature.methodReturnLength;
    if (len > 0) {
        void *buf = calloc(1, len);
        [inv setReturnValue:buf];
        free(buf);
    }
}

@end

static id sElement = nil;

static ZLContentProvider *sProvider = nil;
static id sNativeElement = nil;

static UIViewController *ZLFindExactApertureVC(UIViewController *vc, NSInteger depth)
{
    if (!vc || depth > 8) return nil;
    if ([NSStringFromClass([vc class]) isEqualToString:@"SBSystemApertureViewController"]) return vc;
    for (UIViewController *c in vc.childViewControllers) {
        UIViewController *r = ZLFindExactApertureVC(c, depth + 1);
        if (r) return r;
    }
    if (vc.presentedViewController) return ZLFindExactApertureVC(vc.presentedViewController, depth + 1);
    return nil;
}

static UIViewController *ZLApertureVC(void)
{
    static __weak UIViewController *cached = nil;
    if (cached) return cached;
    for (UIWindow *w in ZLAllWindows()) {
        UIViewController *v = ZLFindExactApertureVC(w.rootViewController, 0);
        if (v) { cached = v; return v; }
    }
    return nil;
}

static id ZLApertureManager(UIViewController *vc)
{
    id m = nil;
    @try { m = [vc valueForKey:@"systemApertureManager"]; } @catch (NSException *e) {}
    if (m) return m;
    Ivar iv = class_getInstanceVariable([vc class], "_systemApertureManager");
    if (iv) m = object_getIvar(vc, iv);
    return m;
}



#pragma mark - NSString 兼容层

// 设备日志实证：
//   [native] init threw: -[__NSCFConstantString elementIdentifier]: unrecognized selector
// 说明 SBSystemApertureProvidedContentElement 的 init 会把第一个参数当 provider 用。
// 给它补上这几个方法，构造就能继续走下去（返回值都安全）。
@interface NSString (ZLElementCompat)
- (NSString *)elementIdentifier;
- (NSString *)clientIdentifier;
- (id)contentViewController;
- (id)contentView;
- (id)viewProvider;
@end

@implementation NSString (ZLElementCompat)
- (NSString *)elementIdentifier { return self; }
- (NSString *)clientIdentifier { return @"com.zhenlingdongdao.tweak"; }
- (id)contentViewController { return nil; }
- (id)contentView { return nil; }
- (id)viewProvider { return nil; }
@end


@implementation ZLIslandManager
#pragma mark 系统状态栏 pill element（最后一种原生路径）

// 日志证实：SBSystemApertureStatusBarPillElement 是系统自己的岛元素
//   -initWithStatusBarStyleOverrides:
//   -viewProvider -leadingView -trailingView -minimalView -keyColor -hasActivityBehavior
// 它身份完整，直接造一个、替换视图再注册。
- (BOOL)zlRegisterPillElement:(id)registrar
{
    Class cls = NSClassFromString(@"SBSystemApertureStatusBarPillElement");
    if (!cls) {
        ZLFileLog(@"[native] pill 类不存在");
        return NO;
    }

    id pill = nil;
    @try {
        SEL initSel = NSSelectorFromString(@"initWithStatusBarStyleOverrides:");
        if ([cls instancesRespondToSelector:initSel]) {
            pill = ((id (*)(id, SEL, unsigned long long))objc_msgSend)([cls alloc], initSel, 0ULL);
        } else {
            pill = [[cls alloc] init];
        }
        ZLFileLog(@"[native] pill 构造 -> %@", pill);
    } @catch (NSException *e) {
        ZLFileLog(@"[native] pill 构造 threw %@", e.reason);
        return NO;
    }
    if (!pill) return NO;

    // 用 ivar 直接替换三个视图（pill 的属性是只读的，KVC 会失败）
    @try {
        UIView *leading = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 26, 26)];
        leading.backgroundColor = [UIColor colorWithRed:0.2 green:0.8 blue:0.4 alpha:1.0];
        leading.layer.cornerRadius = 6.0;
        leading.layer.masksToBounds = YES;

        UIView *trailing = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 22, 22)];
        UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(7, 7, 8, 8)];
        dot.backgroundColor = [UIColor whiteColor];
        dot.layer.cornerRadius = 4.0;
        [trailing addSubview:dot];

        UIView *minimal = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 26, 20)];
        minimal.backgroundColor = [UIColor colorWithRed:0.2 green:0.8 blue:0.4 alpha:1.0];
        minimal.layer.cornerRadius = 6.0;
        minimal.layer.masksToBounds = YES;

        struct { const char *name; id value; } slots[] = {
            {"_leadingView",  leading},
            {"_trailingView", trailing},
            {"_minimalView",  minimal},
        };
        for (int i = 0; i < 3; i++) {
            Ivar iv = class_getInstanceVariable(cls, slots[i].name);
            if (iv) {
                object_setIvar(pill, iv, slots[i].value);
                ZLFileLog(@"[native] pill %s 已替换", slots[i].name);
            } else {
                ZLFileLog(@"[native] pill 没有 ivar %s", slots[i].name);
            }
        }
    } @catch (NSException *e) {
        ZLFileLog(@"[native] pill 视图替换 threw %@", e.reason);
    }

    @try {
        SEL reg = NSSelectorFromString(@"registerElement:");
        ((void (*)(id, SEL, id))objc_msgSend)(registrar, reg, pill);
        ZLFileLog(@"[native] pill element 已注册 ✓");
        return YES;
    } @catch (NSException *e) {
        ZLFileLog(@"[native] pill 注册 threw %@", e.reason);
    }
    return NO;
}


#pragma mark 内容型原生 element（SBSystemApertureProvidedContentElement）

- (BOOL)zlRegisterProvidedContentElement:(id)registrar
{
    Class cls = NSClassFromString(@"SBSystemApertureProvidedContentElement");
    if (!cls) {
        ZLFileLog(@"[native] SBSystemApertureProvidedContentElement 不存在");
        return NO;
    }
    ZLFileLog(@"[native] 找到 provided element 类，开始构造");

    id el = nil;
    ZLContentProvider *provider = nil;

    @try {
        provider = [[ZLContentProvider alloc] init];
        // 用当前那条通知的图标；没有就保持默认
        UIImage *ico = nil;
        if (ico) [provider setContentWithIcon:ico];
        SEL initSel = NSSelectorFromString(@"initWithIdentifier:contentProvider:");
        if ([cls instancesRespondToSelector:initSel]) {
            el = ((id (*)(id, SEL, id, id))objc_msgSend)([cls alloc], initSel,
                                                         @"com.zhenlingdongdao.provided", provider);
            ZLFileLog(@"[native] initWithIdentifier:contentProvider: -> %@", el);
        } else {
            ZLFileLog(@"[native] 该类没有 initWithIdentifier:contentProvider:");
        }
    } @catch (NSException *e) {
        ZLFileLog(@"[native] init threw: %@", e.reason);
    }

    if (!el) {
        ZLFileLog(@"[native] provided element 构造失败");
        return NO;
    }

    // uniqueElementIdentifier 为 null 时系统不会把它当有效元素跟踪
    @try {
        NSString *uniq = [NSString stringWithFormat:@"%@.%@",
                          @"com.zhenlingdongdao.provided",
                          [[NSUUID UUID] UUIDString]];
        SEL setU = NSSelectorFromString(@"setUniqueElementIdentifier:");
        if ([el respondsToSelector:setU]) {
            ((void (*)(id, SEL, id))objc_msgSend)(el, setU, uniq);
            ZLFileLog(@"[native] uniqueElementIdentifier = %@", uniq);
        } else {
            [el setValue:uniq forKey:@"uniqueElementIdentifier"];
            ZLFileLog(@"[native] uniqueElementIdentifier(KVC) = %@", uniq);
        }
    } @catch (NSException *e) {
        ZLFileLog(@"[native] uniqueElementIdentifier 设置失败: %@", e.reason);
    }

    @try {
        SEL reg = NSSelectorFromString(@"registerElement:");
        if (![registrar respondsToSelector:reg]) {
            ZLFileLog(@"[native] registrar 不支持 registerElement:");
            return NO;
        }
        ((void (*)(id, SEL, id))objc_msgSend)(registrar, reg, el);
        gZLProvidedElement = el;
        gZLPCEProvider = provider;
        ZLFileLog(@"[native] provided element 已注册 ✓");

        // ★ 关键：把 assertion 强引用住（clientStorage）
        for (NSString *an in @[@"elementAssertionForElement:",
                               @"_assertionForElementCreatingIfNecessary:"]) {
            SEL as = NSSelectorFromString(an);
            if (![registrar respondsToSelector:as]) continue;
            @try {
                id a = ((id (*)(id, SEL, id))objc_msgSend)(registrar, as, el);
                if (a) {
                    gZLElementAssertion = a;
                    ZLFileLog(@"[native] ★ assertion 已持有: %@ (%@)", an, a);
                } else {
                    ZLFileLog(@"[native] %@ 返回 nil", an);
                }
            } @catch (NSException *e) {
                ZLFileLog(@"[native] %@ threw %@", an, e.reason);
            }
        }
        return YES;
    } @catch (NSException *e) {
        ZLFileLog(@"[native] provided 注册 threw: %@", e.reason);
    }
    return NO;
}



#pragma mark 原生岛激活

// assertion + promotion 每次都要触发：element 在 respring 后首次 attach 就注册好了，
// 之后都走 "already registered" 分支，系统从未被要求发 assertion，它进不了可见列表。
- (void)zlKickNativePromotion:(id)registrar element:(id)element
{
    if (!registrar || !element) return;
    ZLFileLog(@"[native] kick skipped (registrar=%@ element=%@)",
              NSStringFromClass([registrar class]), NSStringFromClass([element class]));
}



+ (instancetype)shared
{
    static ZLIslandManager *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        inst = [[ZLIslandManager alloc] init];
        // 万一 attach 钩子没触发，12 秒后自己去找 aperture 控制器探一遍
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(12 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [inst zlProbeFallback];
        });
    });
    return inst;
}

static UIViewController *ZLFindApertureVC(UIViewController *vc, NSInteger depth)
{
    if (!vc || depth > 6) return nil;
    // 只认真正的岛控制器；SBCoverSheetSystemApertureTransitionOverlayViewController
    // 这类名字里也带 SystemAperture 的过渡壳子必须排除，否则探针和注入都会找错对象
    if ([NSStringFromClass([vc class]) isEqualToString:@"SBSystemApertureViewController"]) return vc;
    for (UIViewController *c in vc.childViewControllers) {
        UIViewController *r = ZLFindApertureVC(c, depth + 1);
        if (r) return r;
    }
    if (vc.presentedViewController) return ZLFindApertureVC(vc.presentedViewController, depth + 1);
    return nil;
}

- (void)zlProbeFallback
{
    for (UIWindow *w in ZLAllWindows()) {
        UIViewController *vc = ZLFindApertureVC(w.rootViewController, 0);
        if (vc) {
            ZLFileLog(@"[probe] fallback found %@ in %@", NSStringFromClass([vc class]),
                      NSStringFromClass([w class]));
            [self zlProbeAperture:vc];
            return;
        }
    }
    ZLFileLog(@"[probe] fallback: no aperture vc found in %lu windows",
              (unsigned long)ZLAllWindows().count);
}

#pragma mark 原生 aperture 探测（为了把通知接进系统灵动岛本体，而不是自己画）

static void ZLProbeMethods(Class cls, NSString *filter, NSString *tag)
{
    if (!cls) { ZLFileLog(@"[probe] %@ = nil", tag); return; }
    unsigned int n = 0;
    Method *list = class_copyMethodList(cls, &n);
    NSMutableString *s = [NSMutableString string];
    for (unsigned int i = 0; i < n; i++) {
        NSString *sel = NSStringFromSelector(method_getName(list[i]));
        if (filter.length &&
            [sel rangeOfString:filter options:NSCaseInsensitiveSearch].location == NSNotFound) continue;
        [s appendFormat:@" -%@", sel];
    }
    if (list) free(list);
    ZLFileLog(@"[probe] %@ <%@>%@", tag, NSStringFromClass(cls), s);
}

static void ZLProbeIvars(Class cls, NSString *tag)
{
    if (!cls) return;
    unsigned int n = 0;
    Ivar *list = class_copyIvarList(cls, &n);
    NSMutableString *s = [NSMutableString string];
    for (unsigned int i = 0; i < n; i++) {
        [s appendFormat:@" %s(%s)", ivar_getName(list[i]), ivar_getTypeEncoding(list[i])];
    }
    if (list) free(list);
    ZLFileLog(@"[probe] %@ ivars <%@>%@", tag, NSStringFromClass(cls), s);
}

static void ZLProbeMethodsWithTypes(Class cls, NSString *tag)
{
    if (!cls) return;
    unsigned int n = 0;
    Method *list = class_copyMethodList(cls, &n);
    for (unsigned int i = 0; i < n; i++) {
        ZLFileLog(@"[probe] %@ -%s :: %s", tag,
                  sel_getName(method_getName(list[i])),
                  method_getTypeEncoding(list[i]));
    }
    if (list) free(list);
}

// 打印一个类遵守的协议，以及协议里的方法（element 的接口就写在协议里）
static void ZLProbeProtocols(Class cls, NSString *tag)
{
    if (!cls) return;
    unsigned int n = 0;
    Protocol * __unsafe_unretained *list = class_copyProtocolList(cls, &n);
    NSMutableString *names = [NSMutableString string];
    for (unsigned int i = 0; i < n; i++) {
        Protocol *p = list[i];
        const char *pn = protocol_getName(p);
        [names appendFormat:@" %s", pn];

        for (int req = 1; req >= 0; req--) {
            unsigned int mc = 0;
            struct objc_method_description *md = protocol_copyMethodDescriptionList(p, req ? YES : NO, YES, &mc);
            if (md && mc) {
                NSMutableString *ms = [NSMutableString string];
                for (unsigned int j = 0; j < mc; j++) {
                    [ms appendFormat:@" -%s", sel_getName(md[j].name)];
                }
                ZLFileLog(@"[probe] protocol %s %@:%@", pn, req ? @"required" : @"optional", ms);
            }
            if (md) free(md);
        }
    }
    if (list) free(list);
    ZLFileLog(@"[probe] %@ protocols:%@", tag, names);
}

static void ZLProbeHierarchy(UIView *v, NSInteger depth, NSInteger maxDepth)
{
    if (!v || depth > maxDepth) return;
    NSString *pad = [@"" stringByPaddingToLength:(NSUInteger)(depth * 2) withString:@" " startingAtIndex:0];
    ZLFileLog(@"[probe] %@%@ %@", pad, NSStringFromClass([v class]), NSStringFromCGRect(v.frame));
    for (UIView *s in v.subviews) ZLProbeHierarchy(s, depth + 1, maxDepth);
}

#pragma mark 状态栏挤压

// 记录被我们改过的视图，收起时原样还回去（系统可能中途重建视图，
// 所以用弱引用表，视图没了就自然失效）
// 原生效果：灵动岛展开时，左侧时间、右侧信号 / 电量被往外推并淡出，
// 收起时再滑回原位。所有状态栏（桌面 / 应用 / 锁屏）都处理一遍。
// 在窗口里递归找 _UIStatusBar 本体（时间 / 信号 / 电量都挂在它下面）
// 把灵动岛真正的宿主摸清楚：aperture 控制器有哪些 element 接口、
// 窗口/场景类名、视图层级。落进 zhen.log，下一步按真实接口做原生注入。
// 全类扫描：系统的 element 实现只有在该类型活动真正在岛上时才会被 dyld 载入，
// 所以要在"屏幕录制 / 计时器正在岛上报时"扫一遍类表，才能抓到真身。
static void ZLProbeClassScan(void)
{
    int total = objc_getClassList(NULL, 0);
    if (total <= 0) return;
    Class *classes = (Class *)malloc(sizeof(Class) * (size_t)total);
    if (!classes) return;
    total = objc_getClassList(classes, total);

    NSMutableArray *hits = [NSMutableArray array];
    for (int i = 0; i < total; i++) {
        const char *n = class_getName(classes[i]);
        if (!n) continue;
        if (!(strstr(n, "SAUI") || strstr(n, "Aperture"))) continue;
        if (!strstr(n, "Element")) continue;
        [hits addObject:NSStringFromClass(classes[i])];
    }
    free(classes);

    ZLFileLog(@"[probe] classScan hits=%lu", (unsigned long)hits.count);
    for (NSString *name in [hits sortedArrayUsingSelector:@selector(compare:)]) {
        Class c = NSClassFromString(name);
        if (!c) continue;
        unsigned int mc = 0;
        Method *ms = class_copyMethodList(c, &mc);
        if (ms) free(ms);
        ZLFileLog(@"[probe] scan %@ methods=%u", name, mc);
        ZLProbeProtocols(c, [@"scan." stringByAppendingString:name]);
    }
}

- (void)zlProbeAperture:(UIViewController *)vc
{
    // 允许重复探针（活动在岛上时再扫一次类表），但 2 秒内不重复刷屏
    static NSTimeInterval lastT = 0;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (!vc || now - lastT < 2.0) return;
    lastT = now;

    UIView *av = vc.view;
    UIWindow *win = av.window;
    ZLFileLog(@"[probe] ===== aperture probe start =====");
    ZLFileLog(@"[probe] vc=%@ view=%@ win=%@ level=%.0f scene=%@",
              NSStringFromClass([vc class]), NSStringFromClass([av class]),
              NSStringFromClass([win class]), win.windowLevel,
              NSStringFromClass([[win windowScene] class]));

    ZLProbeMethods([vc class], @"element", @"vc.element");
    ZLProbeMethods([vc class], @"layout", @"vc.layout");
    ZLProbeMethods([vc class], @"expand", @"vc.expand");
    ZLProbeIvars([vc class], @"vc");

    ZLProbeHierarchy(av, 0, 5);
    if (ZLNativeEnabled()) ZLProbeClassScan();

    // 模板 element 的方法签名 + 它们遵守的协议，是我们要照抄的契约
    for (NSString *tn in @[@"SBSystemApertureProvidedContentElement",
                           @"SBRecordingIndicatorSystemApertureElement",
                           @"SBSystemApertureSceneElement"]) {
        Class tc = NSClassFromString(tn);
        if (!tc) continue;
        ZLProbeMethodsWithTypes(tc, tn);
        ZLProbeProtocols(tc, [@"sig." stringByAppendingString:tn]);
    }

    // 我们自己的 element 到底被系统问了什么
    ZLFileLog(@"[native] protocol types learned=%lu", (unsigned long)ZLProtocolTypes().count);

    NSArray *keys = @[@"systemApertureController", @"_systemApertureController", @"delegate"];
    for (NSString *k in keys) {
        @try {
            id v = [vc valueForKey:k];
            if (v) ZLFileLog(@"[probe] vc.%@ = %@", k, NSStringFromClass([v class]));
        } @catch (NSException *e) {}
    }

    NSArray *clsNames = @[@"SAUISystemApertureManager", @"SBSystemApertureElementAuthority",
                          @"SBSystemApertureStatusBarPillElementProvider",
                          @"SBSystemApertureContainerView",
                          @"SBSystemApertureLegacyStatusBarPillElementProvider",
                          @"SAUISystemApertureElementViewController"];
    for (NSString *n in clsNames) {
        Class c = NSClassFromString(n);
        ZLFileLog(@"[probe] class %@ exists=%@", n, c ? @"YES" : @"NO");
        if (!c) continue;
        ZLProbeMethods(c, @"element", n);
        ZLProbeMethods(c, @"register", n);
        ZLProbeIvars(c, n);
        ZLProbeProtocols(c, n);
    }

    // 管理器实例：element 注册表就在它里面
    @try {
        id mgr = [vc valueForKey:@"systemApertureManager"];
        if (mgr) {
            ZLFileLog(@"[probe] manager=%@", NSStringFromClass([mgr class]));
            ZLProbeMethods([mgr class], @"element", @"manager.element");
            ZLProbeIvars([mgr class], @"manager");
        }
    } @catch (NSException *e) {
        ZLFileLog(@"[probe] manager KVC failed: %@", e);
    }

    // 关键：注册表里活着的 element 才是真模板，直接把它们和它们的 VC 全摊开
    @try {
        id mgr = [vc valueForKey:@"systemApertureManager"];
        if (mgr) {
            NSArray *els = nil;
            SEL selEls = NSSelectorFromString(@"registeredElements");
            if ([mgr respondsToSelector:selEls]) {
                els = ((id (*)(id, SEL))objc_msgSend)(mgr, selEls);
            }
            ZLFileLog(@"[probe] registeredElements count=%lu", (unsigned long)els.count);

            SEL selVC = NSSelectorFromString(@"elementViewControllerForElement:");
            NSInteger idx = 0;
            for (id e in els) {
                Class ec = [e class];
                NSString *tag = [NSString stringWithFormat:@"el%ld", (long)idx];
                ZLFileLog(@"[probe] ---- element[%ld] class=%@", (long)idx, NSStringFromClass(ec));
                ZLProbeMethods(ec, @"", tag);
                ZLProbeIvars(ec, tag);
                ZLProbeProtocols(ec, tag);

                // element 自己带不带视图 / 怎么给
                for (NSString *s in @[@"elementIdentifier", @"preferredLayoutMode", @"keyColor",
                                      @"leadingView", @"trailingView", @"minimalView",
                                      @"expandedPlatterView", @"expandedPlatterViewController",
                                      @"elementViewController", @"viewController"]) {
                    BOOL r = [e respondsToSelector:NSSelectorFromString(s)];
                    if (r) ZLFileLog(@"[probe] %@ responds %@ = YES", tag, s);
                }

                // 系统给这个 element 造出来的 VC —— 我们要实现的就是它这一套
                if ([mgr respondsToSelector:selVC]) {
                    UIViewController *evc = ((id (*)(id, SEL, id))objc_msgSend)(mgr, selVC, e);
                    if (evc) {
                        NSString *vt = [tag stringByAppendingString:@".vc"];
                        ZLFileLog(@"[probe] %@ class=%@ view=%@", vt,
                                  NSStringFromClass([evc class]), NSStringFromClass([evc.view class]));
                        ZLProbeMethods([evc class], @"", vt);
                        ZLProbeProtocols([evc class], vt);
                        ZLProbeHierarchy(evc.view, 0, 2);
                    }
                }
                idx++;
            }

            // 已经有内容的容器，它挂的是哪个 element VC
            NSArray *cvs = [vc valueForKey:@"orderedContainerViews"];
            for (id cv in cvs) {
                @try {
                    UIViewController *evc = [cv valueForKey:@"elementViewController"];
                    ZLFileLog(@"[probe] container %@ elementVC=%@", NSStringFromClass([cv class]),
                              NSStringFromClass([evc class]));
                } @catch (NSException *e2) {}
            }
        }
    } @catch (NSException *e) {
        ZLFileLog(@"[probe] elements dump failed: %@", e);
    }

    // 系统自己的"状态栏胶囊 element"，就是最贴近我们要的东西
    {
        Class c = NSClassFromString(@"SBSystemApertureStatusBarPillElement");
        ZLFileLog(@"[probe] class SBSystemApertureStatusBarPillElement exists=%@", c ? @"YES" : @"NO");
        if (c) {
            ZLProbeMethods(c, @"", @"pill");
            ZLProbeIvars(c, @"pill");
            ZLProbeProtocols(c, @"pill");
        }
    }

    // registerElement: 的参数签名——决定我们要造一个什么样的 element 对象
    for (Class c in @[[vc class], NSClassFromString(@"SBSystemApertureController")]) {
        if (!c) continue;
        Method m = class_getInstanceMethod(c, NSSelectorFromString(@"registerElement:"));
        if (m) {
            ZLFileLog(@"[probe] registerElement: in %@ encoding=%s",
                      NSStringFromClass(c), method_getTypeEncoding(m));
        }
    }

    ZLFileLog(@"[probe] ===== aperture probe end =====");
}

// 把一条通知交给系统岛的 element 通道：我们只提供内容视图，
// 由 SBSystemApertureViewController 自己排版、自己做展开动画和状态栏挤压。

// 极简自检：只创建我们自己的 element 对象并检查方法覆盖，
// 不碰 SBSystemApertureViewController / manager / 系统类，任何一步崩都能从日志定位。
- (void)zlNativeSelfTest
{
    @try {
        ZLFileLog(@"[native] step1 enter");
        static NSArray *required = nil;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            required = @[@"viewProvider",
                         @"leadingView", @"trailingView", @"minimalView",
                         @"layoutMode", @"preferredLayoutMode", @"setLayoutMode:reason:",
                         @"minimumSupportedLayoutMode", @"maximumSupportedLayoutMode",
                         @"hasAlertBehavior"];
        });
        ZLFileLog(@"[native] step2 required=%lu", (unsigned long)required.count);

        if (!sElement) sElement = [[ZLNativeElement alloc] init];
        ZLFileLog(@"[native] step3 element created %@", NSStringFromClass([sElement class]));

        NSMutableArray *missing = [NSMutableArray array];
        for (NSString *sel in required) {
            if (![sElement respondsToSelector:NSSelectorFromString(sel)]) [missing addObject:sel];
        }
        ZLFileLog(@"[native] step4 missing=%lu [%@]",
                  (unsigned long)missing.count, [missing componentsJoinedByString:@","]);

        ZLFileLog(@"[native] selfTest ready=%@", missing.count == 0 ? @"YES" : @"NO");
    } @catch (NSException *e) {
        ZLFileLog(@"[native] selfTest threw: %@", e);
    }
}

static UIView *ZLFindContainerView(UIView *v, NSInteger depth)
{
    if (!v || depth > 8) return nil;
    if ([NSStringFromClass([v class]) isEqualToString:@"SBSystemApertureContainerView"]) return v;
    for (UIView *s in v.subviews) {
        UIView *r = ZLFindContainerView(s, depth + 1);
        if (r) return r;
    }
    return nil;
}

- (void)zlAttachNativeElementVC:(id)mgr host:(UIViewController *)host
{
    @try {
        // 只读：不建 VC、不碰视图层级，上一版手动挂容器就是把 SpringBoard 送进安全模式的元凶
        SEL sel = NSSelectorFromString(@"_elementViewControllerForElement:");
        UIViewController *evc = nil;
        if ([mgr respondsToSelector:sel]) {
            evc = ((id (*)(id, SEL, id))objc_msgSend)(mgr, sel, sElement);
        }
        ZLFileLog(@"[native] elementVC(readonly)=%@ view=%@ super=%@ frame=%@",
                  evc ? NSStringFromClass([evc class]) : @"nil",
                  evc.view ? NSStringFromClass([evc.view class]) : @"nil",
                  evc.view.superview ? NSStringFromClass([evc.view.superview class]) : @"nil",
                  NSStringFromCGRect(evc ? evc.view.frame : CGRectZero));

        NSUInteger ordered = 0;
        SEL os = NSSelectorFromString(@"orderedElementViewControllers");
        if ([mgr respondsToSelector:os]) {
            NSArray *arr = ((id (*)(id, SEL))objc_msgSend)(mgr, os);
            ordered = arr.count;
            NSMutableString *cls = [NSMutableString string];
            for (id o in arr) [cls appendFormat:@" %@", NSStringFromClass([o class])];
            ZLFileLog(@"[native] orderedElementVCs=%lu [%@]", (unsigned long)ordered, cls);
        }

        UIView *container = ZLFindContainerView(host.view, 0);
        ZLFileLog(@"[native] container=%@ frame=%@ hidden=%d alpha=%.2f subviews=%lu",
                  container ? NSStringFromClass([container class]) : @"nil",
                  NSStringFromCGRect(container ? container.frame : CGRectZero),
                  container ? (int)container.hidden : -1,
                  container ? container.alpha : -1.0,
                  (unsigned long)(container ? container.subviews.count : 0));
    } @catch (NSException *e) {
        ZLFileLog(@"[native] attachVC threw: %@", e);
    }
}

- (void)zlPushToNativeElement:(NSDictionary *)item
{
    if (!item) return;
    if (!ZLNativeEnabled()) { ZLFileLog(@"[native] disabled, skip"); return; }

    // 1.6.1 起原生只走独立模块 ZLApertureElement，旧的 ZLNativeElement 路径全部停用：
    // 两套 element 同时注册会让系统状态错乱（_reevaluatePromotedElements 抛 nil 异常后崩溃）。
    ZLFileLog(@"[native] 旧路径已停用，原生由 ZLApertureElement 负责");
    return;

    // 通知回调可能不在主线程，而下面全是在造 UIView/UIImageView，
    // 跨线程碰 UIKit 会直接把 SpringBoard 干进安全模式（1.3.7 就是这么崩的）。
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self zlPushToNativeElement:item];
        });
        return;
    }

    UIViewController *vc = ZLApertureVC();
    if (!vc) { ZLFileLog(@"[native] no aperture vc"); return; }
    id mgr = ZLApertureManager(vc);
    if (!mgr) {
        // KVC 拿不到时，直接读 VC 的 ivar（niceios 就是这么做的）
        Ivar iv = class_getInstanceVariable([vc class], "_systemApertureManager");
        if (!iv) iv = class_getInstanceVariable([vc class], "systemApertureManager");
        if (iv) mgr = object_getIvar(vc, iv);
        ZLFileLog(@"[native] manager via ivar = %@", mgr);
    }
    // 设备日志已确认：SBSystemApertureViewController 自身就实现了 -registerElement:，
    // manager 只是它内部的对象，拿不到时直接用 VC 注册即可。
    id registrar = mgr ?: vc;
    if (!registrar) { ZLFileLog(@"[native] no registrar (neither manager nor vc)"); return; }
    ZLFileLog(@"[native] registrar=%@ (mgr=%@)", NSStringFromClass([registrar class]), mgr ? @"yes" : @"no");

    UIImage *icon = item[@"icon"];
    if (![icon isKindOfClass:[UIImage class]]) icon = nil;

    CGFloat s = 40.0;   // 放大一点，便于确认系统是否真的渲染了 element
    UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, s, s)];
    iv.contentMode = UIViewContentModeScaleAspectFit;
    iv.image = icon;
    iv.layer.cornerRadius = 5.0;
    iv.layer.masksToBounds = YES;
    UIView *leading = [[UIView alloc] initWithFrame:CGRectMake(0, 0, s, s)];
    [leading addSubview:iv];

    UIView *trailing = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 20, 20)];
    UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(6, 6, 8, 8)];
    dot.backgroundColor = [UIColor colorWithRed:0.18 green:0.86 blue:0.52 alpha:1.0];
    dot.layer.cornerRadius = 4.0;
    [trailing addSubview:dot];

    UIView *minimal = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 44, 20)];
    UIImageView *mi = [[UIImageView alloc] initWithFrame:CGRectMake(0, 2, 16, 16)];
    mi.image = icon;
    mi.layer.cornerRadius = 4.0;
    mi.layer.masksToBounds = YES;
    [minimal addSubview:mi];

    if (!sElement) sElement = ZLMakeNativeElement();
    ZLSetElementView(sElement, @"_leadingView", leading);
    ZLSetElementView(sElement, @"_trailingView", trailing);
    ZLSetElementView(sElement, @"_minimalView", minimal);
    @try {
        if ([sElement respondsToSelector:NSSelectorFromString(@"setElementIdentifier:")])
            ((void (*)(id, SEL, id))objc_msgSend)(sElement, NSSelectorFromString(@"setElementIdentifier:"),
                                                  @"com.zhenlingdongdao.notification");
        if ([sElement respondsToSelector:NSSelectorFromString(@"setClientIdentifier:")])
            ((void (*)(id, SEL, id))objc_msgSend)(sElement, NSSelectorFromString(@"setClientIdentifier:"),
                                                  @"com.zhenlingdongdao.tweak");
    } @catch (NSException *e) { ZLFileLog(@"[native] set ids threw %@", e.reason); }

    // 已经注册过就只更新内容视图，绝不再注册第二次
    static BOOL sRegistered = NO;
    if (sRegistered) {
        ZLFileLog(@"[native] already registered, contents updated");
        return;
    }

    SEL reg = NSSelectorFromString(@"registerElement:");
    if (![registrar respondsToSelector:reg]) { ZLFileLog(@"[native] registrar lacks registerElement:"); return; }
    @try {
        ((void (*)(id, SEL, id))objc_msgSend)(registrar, reg, sElement);
        NSUInteger n = 0;
        NSString *names = @"";
        SEL ge = NSSelectorFromString(@"registeredElements");
        if ([registrar respondsToSelector:ge]) {
            NSArray *arr = ((id (*)(id, SEL))objc_msgSend)(registrar, ge);
            n = arr.count;
            NSMutableArray *cn = [NSMutableArray array];
            for (id e in arr) [cn addObject:NSStringFromClass([e class])];
            names = [cn componentsJoinedByString:@","];
        }
        if (n > 0) sRegistered = YES;
        ZLFileLog(@"[native] registerElement ok registered=%lu [%@]", (unsigned long)n, names);
        gZKNativeTakeOver = YES;
        ZLFileLog(@"[native] 系统岛接管，改由 element 供内容");

        [self zlAttachNativeElementVC:mgr host:vc];
    } @catch (NSException *e) {
        ZLFileLog(@"[native] registerElement threw: %@", e);
    }
}

- (void)attachToSystemAperture:(id)apertureVC
{    if (!apertureVC) return;
    UIViewController *vc = (UIViewController *)apertureVC;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *win = vc.view.window;
        if (!win) win = [UIApplication sharedApplication].windows.firstObject;
        if (!win) { ZLFileLog(@"[zhen] attach: no window"); return; }
        ZLFileLog(@"[zhen] attach: window=%@ level=%.0f", win, win.windowLevel);

        // 原生 element（独立模块）：开关打开时尝试注册到系统岛
        if (ZLNativeEnabled()) {
            [[ZLApertureElement shared] installWithApertureController:vc];
        }

        // 内容型原生 element（SBSystemApertureProvidedContentElement）：
        // 这是 App 通知上岛的正规通道——系统自己排版，我们只提供 图标/文字/尺寸。
        // 用锁文件保证"崩过一次就再也不试"，避免 SpringBoard 反复重启。
        static BOOL sPCEStarted = NO;
        if (ZLNativeEnabled() && !sPCEStarted) {
            sPCEStarted = YES;
            NSString *pceLock = @"/var/mobile/Library/Preferences/zhen-pce.lock";
            if (![[NSFileManager defaultManager] fileExistsAtPath:pceLock]) {
                [[NSFileManager defaultManager] createFileAtPath:pceLock contents:[NSData data] attributes:nil];
                ZLFileLog(@"[native] 尝试注册内容型 element（首次，锁文件已写）");
                id mgr2 = ZLApertureManager(vc);
                id reg2 = mgr2 ?: (id)vc;
                if (reg2) {
                    @try {
                        // PCE 已停用（会在胶囊里重复渲染一份图标+灰字）
                    } @catch (NSException *e) {
                        ZLFileLog(@"[native] 内容型注册 threw %@", e.reason);
                    }
                }
            } else {
                ZLFileLog(@"[native] 内容型 element 之前已尝试过，跳过");
            }
        }
        // 探测只跑一次（之前每次 attach 都跑，日志被 [probe] 刷爆，也拖慢 respring）
        static BOOL sProbed = NO;
        if (!sProbed && ZLNativeEnabled()) {
            sProbed = YES;
            [self zlProbeAperture:vc];
        }

        ZLFileLog(@"[zhen] 仅使用系统原生灵动岛");
    });
}

- (void)reloadPrefs
{
    [[ZLPrefs shared] reload];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (![ZLPrefs shared].enabled) {
            [self hideAnimated:YES];
        }
    });
}


- (void)systemApertureExpanded:(BOOL)expanded
{
    _systemExpanded = expanded;
}


#pragma mark 通知

- (BOOL)handleNotificationRequest:(id)request
{
    if (![NSThread isMainThread]) {
        __block BOOL taken = NO;
        dispatch_sync(dispatch_get_main_queue(), ^{
            taken = [self handleNotificationRequest:request];
        });
        return taken;
    }
    if (!request) return NO;

    ZLPrefs *prefs = [ZLPrefs shared];
    if (!prefs.enabled) return NO;

    NSString *bundleID = nil;
    if ([request respondsToSelector:NSSelectorFromString(@"sectionIdentifier")]) {
        id v = [request valueForKey:@"sectionIdentifier"];
        if ([v isKindOfClass:[NSString class]]) bundleID = v;
    }
    ZLFileLog(@"[zhen] request bundle=%@ enabled=%d inList=%d", bundleID, prefs.enabled,
          [prefs.enabledApps containsObject:(bundleID ?: @"")]);
    if (!bundleID.length) return NO;
    // 1.9.102：默认不接管，直接让系统用原生灵动岛/横幅渲染这条通知
    if (!prefs.customIsland) {
        ZLFileLog(@"[zhen] native passthrough bundle=%@", bundleID);
        return NO;
    }
    if (![prefs shouldInterceptBundle:bundleID]) return NO;

    id content = [request valueForKey:@"content"];
    NSString *title = nil, *message = nil;
    if ([content respondsToSelector:NSSelectorFromString(@"title")]) {
        id v = [content valueForKey:@"title"];
        if ([v isKindOfClass:[NSString class]]) title = v;
    }
    if ([content respondsToSelector:NSSelectorFromString(@"message")]) {
        id v = [content valueForKey:@"message"];
        if ([v isKindOfClass:[NSString class]]) message = v;
    }
    if (!message.length) {
        id v = [content valueForKey:@"subtitle"];
        if ([v isKindOfClass:[NSString class]]) message = v;
    }

    // 1.9.111：微信通知的 sectionIdentifier 是 com.tencent.wx，但 App 本体和图标
    // 都挂在 com.tencent.xin 下。直接拿 com.tencent.wx 查会得到绿色占位图。
    NSString *realBID = [bundleID isEqualToString:@"com.tencent.wx"] ? @"com.tencent.xin" : bundleID;
    NSString *app = ZLAppName(realBID);
    UIImage *icon = ZLAppIcon(realBID);

    ZLFileLog(@"[zhen] present bundle=%@ app=%@ stack=%d title=%@ body=%@", bundleID, app,
          prefs.stackEnabled, title, [message length] > 30 ? [message substringToIndex:30] : message);

    NSMutableDictionary *item = [NSMutableDictionary dictionary];
    if (realBID) item[@"bundle"] = realBID;
    if (app)      item[@"app"]    = app;
    if (title)    item[@"title"]  = title;
    if (message)  item[@"body"]   = message;
    if (message)  item[@"rawBody"] = message;   // 原文，展示时按堆叠条数改写
    if (icon)     item[@"icon"]   = icon;
    item[@"request"] = request;   // 快捷回复要用原始 NCNotificationRequest 执行 action

    [self enqueueItem:item];

    return !prefs.keepBanner;   // 返回 YES 表示接管，吞掉系统横幅
}

#pragma mark 堆叠队列

// 入队一条通知；同 App + 同标题视为同一条（更新正文并移到队尾）
- (void)enqueueItem:(NSDictionary *)item
{
    if (!item) return;
    // 队列只在主线程读写，避免通知回调线程与定时器/手势并发改数组
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self enqueueItem:item]; });
        return;
    }
    ZLPrefs *p = [ZLPrefs shared];
    if (!_queue) _queue = [NSMutableArray array];

    // 1.9.106：不再做条数累加，微信通知直接显示系统给的原始正文。
    // 同一条通知会被 willPost/didPost/post 各喂一次，1.5 秒内同 App 同标题同正文只显示一次。
    NSString *arrBid = [item[@"bundle"] isKindOfClass:[NSString class]] ? item[@"bundle"] : @"";
    NSString *arrApp = [item[@"app"] isKindOfClass:[NSString class]] ? item[@"app"] : @"";
    if ([arrBid hasPrefix:@"com.tencent.xin"] || [arrApp isEqualToString:@"微信"]) {
        static NSString *sLastWxSig = nil;
        static CFAbsoluteTime sLastWxTime = 0;
        NSString *sig = [NSString stringWithFormat:@"%@|%@|%@", arrBid,
                         item[@"title"] ?: @"", item[@"body"] ?: @""];
        CFAbsoluteTime nowWx = CFAbsoluteTimeGetCurrent();
        BOOL dupWx = [sig isEqualToString:sLastWxSig] && (nowWx - sLastWxTime < 1.5);
        sLastWxSig = [sig copy];
        sLastWxTime = nowWx;
        if (dupWx) {
            ZLFileLog(@"[count] 重复回调，忽略同一微信通知");
            return;
        }
    }

    if (!p.stackEnabled) {
        [_queue removeAllObjects];
        [_queue addObject:item];
        _pageIndex = 0;
    } else {
        NSInteger same = -1;
        for (NSInteger i = 0; i < (NSInteger)_queue.count; i++) {
            NSDictionary *it = _queue[(NSUInteger)i];
            BOOL sameBundle = (it[@"bundle"] == item[@"bundle"]) ||
                              [it[@"bundle"] isEqualToString:item[@"bundle"]];
            BOOL sameTitle = (it[@"title"] == item[@"title"]) ||
                             [it[@"title"] isEqualToString:item[@"title"]];
            BOOL bothNilTitle = (it[@"title"] == nil && item[@"title"] == nil);
            if (sameBundle && (sameTitle || bothNilTitle)) { same = i; break; }
        }
        if (same >= 0) [_queue removeObjectAtIndex:(NSUInteger)same];
        [_queue addObject:item];
        while ((NSInteger)_queue.count > p.stackMax) {
            [_queue removeObjectAtIndex:0];
        }
        _pageIndex = (NSInteger)_queue.count - 1;   // 新到的一条先显示
    }

    _loopsLeft = (NSInteger)_queue.count;
    ZLFileLog(@"[zhen] queue=%ld page=%ld", (long)_queue.count, (long)(_pageIndex + 1));

    // 把这条通知交给系统岛（原生 element 通道）
    if (ZLNativeEnabled()) [self zlPushToNativeElement:item];

    [self showPage:_pageIndex animated:YES];
}

- (void)showPage:(NSInteger)index animated:(BOOL)animated
{
    if (![[ZLApertureElement shared] isInstalled]) {
        ZLFileLog(@"[zhen] 原生 element 未就绪，跳过显示");
        return;
    }
    if (_queue.count == 0) return;
    if (index < 0) index = 0;
    if (index > (NSInteger)_queue.count - 1) index = (NSInteger)_queue.count - 1;

    NSDictionary *it = _queue[(NSUInteger)index];
    UIImage *ico = it[@"icon"];
    if (![ico isKindOfClass:[UIImage class]]) ico = nil;

    _pageIndex = index;
    _currentBundle = it[@"bundle"];
    ZLSetTapBundle(it[@"bundle"]);

    // 1.9.106：不再把正文改写成「您有 N 个微信通知」，原样显示通知内容
    NSString *shownBody = it[@"body"] ?: it[@"rawBody"];

    [[ZLApertureElement shared] updateWithIcon:ico
                                           app:it[@"app"]
                                         title:it[@"title"]
                                          body:shownBody];
    ZLFileLog(@"[native] 内容已交给系统岛（queue=%lu）", (unsigned long)_queue.count);
}




// 停留时间到：自动轮播模式下切下一条；走完一轮或手动模式则按 hideAfterScroll 收起


- (void)hideAnimated:(BOOL)animated
{
    [_queue removeAllObjects];
    _pageIndex = 0;
    _loopsLeft = 0;
    [[ZLApertureElement shared] dismissNow];
    ZLFileLog(@"[zhen] 队列已清空，通知系统岛收起");
}


// 状态栏挤压维持：系统刷新状态栏时把图标补回原样的情况，这里再压回去


// 立刻收掉岛：不做淡出动画，点下去就有反馈，也不会和启动动画抢主线程












// 上滑灵动岛：默认收起（走原生式收缩动画），也可在设置里改成展开 / 无操作


#pragma mark 调试

#pragma mark 原生灵动岛

static id gZLReceivedApertureController = nil;

id ZLReceivedApertureController(void) { return gZLReceivedApertureController; }

- (void)setApertureController:(id)controller
{
    gZLReceivedApertureController = controller;
    ZLFileLog(@"[native] manager 已收到 controller: %@", controller);
    // 有 controller 才能谈 registerElement:，这里先只记录，注册逻辑由实验开关控制
}

- (void)testShow
{
    [self zlNativeSelfTest];
    // 内容型 element 只在用户主动点测试时尝试，出问题也只影响这一次
    // 1.6.1：旧实现（ProvidedContentElement / pill / kick）全部停用，只保留 ZLApertureElement
    if (NO) {
        @try {
            UIViewController *avc = ZLApertureVC();
            id reg = ZLApertureManager(avc) ?: avc;
            if (reg) {
                // PCE 已停用
                [self zlRegisterPillElement:reg];
            }
        } @catch (NSException *e) {
            ZLFileLog(@"[native] provided test threw %@", e.reason);
        }
    }

    ZLFileLog(@"[zhen] testShow called");

    UIImage *icon = ZLAppIcon(@"com.apple.Preferences");
    NSMutableDictionary *item = [NSMutableDictionary dictionary];
    item[@"bundle"] = @"com.apple.Preferences";
    item[@"app"]    = @"真灵动岛";
    item[@"title"]  = @"测试通知";
    item[@"body"]   = @"看到这条说明上岛链路正常";
    if (icon) item[@"icon"] = icon;
    [self enqueueItem:item];
}

@end
