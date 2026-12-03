//
//  ZLApertureElement.m
//  真灵动岛 - 原生 SystemAperture element（独立实现）
//

#import "ZLApertureElement.h"
#import "ZLPrefs.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>

extern void ZLFileLog(NSString *fmt, ...);
extern UIImage *ZLIconForBundle(NSString *bundleID);

#define ZLLog(fmt, ...) ZLFileLog(@"[aperture] " fmt, ##__VA_ARGS__)

// 1.9.99：判断当前前台 App（不再调用 SBFrontmostApplicationDisplayIdentifier，
// 1.9.98 里它返回的不是对象指针，objc_retain 直接崩在 0x100000003）
static NSString *ZLFrontmostAppBundleID(void) __attribute__((unused));
static NSString *ZLFrontmostAppBundleID(void) {
    // 1.9.100：先问 SpringBoard 自己的 SBApplicationController，再退回 LSApplicationWorkspace
    @try {
        Class c = NSClassFromString(@"SBApplicationController");
        if (c) {
            id ctrl = [c performSelector:@selector(sharedInstance)];
            if ([ctrl respondsToSelector:@selector(frontmostApplication)]) {
                id app = [ctrl performSelector:@selector(frontmostApplication)];
                if ([app respondsToSelector:@selector(bundleIdentifier)]) {
                    id bid = [app performSelector:@selector(bundleIdentifier)];
                    if ([bid isKindOfClass:[NSString class]] && [bid length]) return bid;
                }
                if ([app respondsToSelector:@selector(displayIdentifier)]) {
                    id bid = [app performSelector:@selector(displayIdentifier)];
                    if ([bid isKindOfClass:[NSString class]] && [bid length]) return bid;
                }
            }
        }
    } @catch (NSException *e) {
        ZLLog(@"[suppress] SBApplicationController 异常 %@", e.reason);
    }

    static id sWorkspace = nil;
    @try {
        Class wsCls = NSClassFromString(@"LSApplicationWorkspace");
        if (!wsCls) return nil;
        if (!sWorkspace) sWorkspace = [wsCls performSelector:@selector(defaultWorkspace)];
        if (!sWorkspace) return nil;
        id app = [sWorkspace performSelector:@selector(frontmostApplication)];
        if (!app) return nil;
        id bid = [app performSelector:@selector(bundleIdentifier)];
        if ([bid isKindOfClass:[NSString class]] && [bid length]) return bid;
    } @catch (NSException *e) {
        ZLLog(@"[suppress] frontmost 查询异常 %@", e.reason);
    }
    return nil;
}

static BOOL ZLQueryBool(id obj, NSString *selName, BOOL *ok) {
    *ok = NO;
    if (!obj) return NO;
    SEL sel = NSSelectorFromString(selName);
    if (![obj respondsToSelector:sel]) return NO;
    *ok = YES;
    @try {
        BOOL (*fn)(id, SEL) = (BOOL (*)(id, SEL))[obj methodForSelector:sel];
        if (!fn) { *ok = NO; return NO; }
        return fn(obj, sel);
    } @catch (NSException *e) {
        *ok = NO;
        return NO;
    }
}

static BOOL ZLFrontmostIsApp(void) {
    Class hc = NSClassFromString(@"SBHomeScreenController");
    Class lc = NSClassFromString(@"SBLockScreenManager");
    id home = hc ? [hc performSelector:@selector(sharedInstance)] : nil;
    id lock = lc ? [lc performSelector:@selector(sharedInstance)] : nil;
    BOOL hOK = NO, lOK = NO;
    BOOL homeVisible = ZLQueryBool(home, @"isHomeScreenVisible", &hOK);
    BOOL lockVisible = ZLQueryBool(lock, @"isLockScreenVisible", &lOK);
    ZLLog(@"[suppress] home=%@(%d) lock=%@(%d) homeVis=%d lockVis=%d",
          home ? NSStringFromClass([home class]) : @"(nil)", (int)hOK,
          lock ? NSStringFromClass([lock class]) : @"(nil)", (int)lOK,
          (int)homeVisible, (int)lockVisible);
    if (hOK && lOK) return (!homeVisible && !lockVisible);
    return NO;
}

#pragma mark - 内容视图

static CFAbsoluteTime gZLLastOutsetsTime = 0;

// 1.9.63：窗口样式 0=标准(两行) 1=紧凑(一行) 2=迷你(只有图标)
// 2.0.0：菜单改为 notifystyle（0 经典 / 1 迷你），旧开关继续兼容
static NSInteger ZLStyleFlag(void)
{
    static NSString *const dom = @"com.zhenlingdongdao.prefs";
    CFPropertyListRef nv = CFPreferencesCopyAppValue(CFSTR("notifystyle"), (__bridge CFStringRef)dom);
    if (nv) {
        NSInteger style = [(__bridge id)nv integerValue] == 1 ? 2 : 0;
        CFRelease(nv);
        return style;
    }
    for (NSString *k in @[@"styleMini", @"styleCompact"]) {
        CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)k, (__bridge CFStringRef)dom);
        BOOL on = NO;
        if (v) {
            if (CFGetTypeID(v) == CFBooleanGetTypeID()) on = CFBooleanGetValue((CFBooleanRef)v);
            else if ([(__bridge id)v respondsToSelector:@selector(boolValue)]) on = [(__bridge id)v boolValue];
            CFRelease(v);
        }
        if (on) return [k isEqualToString:@"styleMini"] ? 2 : 1;
    }
    return 0;
}

// 2.0.0：菜单里的自定义参数（默认值与旧版硬编码完全一致）
static CGFloat ZLParamFloat(NSString *key, CGFloat fb)
{
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                    CFSTR("com.zhenlingdongdao.prefs"));
    if (!v) return fb;
    CGFloat f = [(__bridge id)v doubleValue];
    CFRelease(v);
    return f;
}

static NSInteger ZLParamInt(NSString *key, NSInteger fb)
{
    return (NSInteger)llround(ZLParamFloat(key, (CGFloat)fb));
}

static BOOL gZLBypass = NO;
static BOOL gZLSwapping = NO;
void ZLSetBypass(void) { gZLBypass = YES; }

static UIImage *gZLLastIcon = nil;
void ZLSetLastIcon(UIImage *img) { if (img) gZLLastIcon = img; }

// 1.9.58：锁屏回调
static void ZLOnScreenLocked(CFNotificationCenterRef c, void *obs, CFStringRef name, const void *obj, CFDictionaryRef info)
{
    dispatch_async(dispatch_get_main_queue(), ^{
        Class cls = NSClassFromString(@"ZLApertureElement");
        id shared = nil;
        SEL sh = NSSelectorFromString(@"shared");
        if ([cls respondsToSelector:sh]) {
            IMP imp = [cls methodForSelector:sh];
            if (imp) shared = ((id(*)(id,SEL))imp)(cls, sh);
        }
        SEL dis = NSSelectorFromString(@"zlDismiss");
        if (shared && [shared respondsToSelector:dis]) {
            IMP imp2 = [shared methodForSelector:dis];
            if (imp2) ((void(*)(id,SEL))imp2)(shared, dis);
            ZLLog(@"[lock] 锁屏，已收起灵动岛");
        }
    });
}
static CFAbsoluteTime gZLLastContentTime = 0;
static CGFloat gZLTextNeedW = 0;   // minimal 行里文字真实需要多宽
static CGFloat gZLIconNeedW = 18;  // minimal 行里图标占多宽（无图标为 0）

@interface ZLApertureIconView : UIView
@property (nonatomic, strong) UIImageView *iconView;
@end

@implementation ZLApertureIconView

- (instancetype)initWithFrame:(CGRect)frame
{
    if ((self = [super initWithFrame:frame])) {
        // 没有图标时也要看得见：给个实底 + 圆角，否则系统岛里是「空胶囊」
        self.backgroundColor = [UIColor colorWithRed:0.20 green:0.78 blue:0.45 alpha:1.0];
        self.layer.cornerRadius = 21.0;
        self.layer.masksToBounds = YES;

        _iconView = [[UIImageView alloc] initWithFrame:self.bounds];
        _iconView.contentMode = UIViewContentModeScaleAspectFill;
        _iconView.layer.cornerRadius = 21.0;
        _iconView.layer.masksToBounds = YES;
        [self addSubview:_iconView];
    }
    return self;
}

- (CGSize)intrinsicContentSize { return CGSizeMake(42.0, 42.0); }
- (CGSize)sizeThatFits:(CGSize)size { return CGSizeMake(42.0, 42.0); }

- (void)layoutSubviews
{
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    CGFloat side = MIN(MIN(w, h), 42.0);
    if (side < 1.0) side = 42.0;
    // 1.9.111：微信 LOGO 做成正圆并居中（参考图效果），不再用 6pt 圆角方块
    self.layer.cornerRadius = side / 2.0;
    self.iconView.layer.cornerRadius = side / 2.0;
    self.iconView.frame = CGRectMake((w - side) / 2.0, (h - side) / 2.0, side, side);
}

- (void)setIcon:(UIImage *)icon
{
    self.iconView.image = icon;
    self.iconView.hidden = (icon == nil);
    // 有真图标就用图标，没图标才露绿底（兜底，便于确认渲染）
    self.backgroundColor = icon ? [UIColor clearColor]
                                : [UIColor colorWithRed:0.20 green:0.78 blue:0.45 alpha:1.0];
    self.iconView.frame = self.bounds;
}

@end

#pragma mark - leading 容器（图标 + 标题）

@interface ZLApertureLeadingView : UIView
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *titleLabel;
- (void)applyIcon:(UIImage *)icon title:(NSString *)title;
@property (nonatomic, assign) CGFloat textW;
@end

@implementation ZLApertureLeadingView

- (instancetype)initWithFrame:(CGRect)frame
{
    if ((self = [super initWithFrame:frame])) {
        _iconView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _iconView.contentMode = UIViewContentModeScaleAspectFit;
        _iconView.layer.cornerRadius = 6.0;
        _iconView.layer.masksToBounds = YES;
        [self addSubview:_iconView];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        _titleLabel.textColor = [UIColor whiteColor];
        _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _titleLabel.clipsToBounds = NO;
        [self addSubview:_titleLabel];

        self.clipsToBounds = NO;   // 允许文字溢出到系统槽位之外
    }
    return self;
}

- (void)applyIcon:(UIImage *)icon title:(NSString *)title
{
    _iconView.image = icon;
    _iconView.hidden = (icon == nil);
    // 没图标时给个实底，避免整块空白（便于确认渲染）
    _iconView.backgroundColor = icon ? [UIColor clearColor]
                                     : [UIColor colorWithRed:0.20 green:0.78 blue:0.45 alpha:1.0];
    _titleLabel.text = title ?: @"";
    NSDictionary *a = @{ NSFontAttributeName: _titleLabel.font };
    self.textW = ceil([(_titleLabel.text ?: @"") sizeWithAttributes:a].width) + 6.0;
    [self invalidateIntrinsicContentSize];
    [self setNeedsLayout];
}

- (CGSize)intrinsicContentSize
{
    CGFloat head = ZLParamFloat(@"headsize", 26.0);
    if (head < 12.0) head = 12.0;
    if (head > 60.0) head = 60.0;
    CGFloat w = head + 6.0 + self.textW;
    CGFloat sw = 430.0;
    CGSize ss = [UIScreen mainScreen].bounds.size;
    if (ss.width > 1.0 && ss.height > 1.0) sw = MIN(ss.width, ss.height);
    if (w > sw - 70.0) w = sw - 70.0;
    if (w < head) w = head;
    return CGSizeMake(w, head);
}

- (CGSize)sizeThatFits:(CGSize)size
{
    CGSize want = self.intrinsicContentSize;
    if (size.width > 1.0 && size.width < want.width) want.width = size.width;
    return want;
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    CGFloat h = CGRectGetHeight(self.bounds);
    CGFloat head = ZLParamFloat(@"headsize", 26.0);
    if (head < 12.0) head = 12.0;
    if (head > 60.0) head = 60.0;
    CGFloat side = MIN(head, h);
    _iconView.frame = CGRectMake(0, (h - side) / 2.0, side, side);
    // 系统给 leadingView 的槽位可能只有 26pt，标题用固定宽度 + 允许溢出，
    // 否则会被压成 0 宽（这才是标题一直看不见的原因）
    CGFloat tw = self.textW > 1.0 ? self.textW : (CGRectGetWidth(self.bounds) - side - 6.0);
    _titleLabel.frame = CGRectMake(side + 6.0, 0, tw, h);
}

@end

#pragma mark - text 视图

@interface ZLApertureTextView : UIView
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *bodyLabel;
@end

@implementation ZLApertureTextView

- (instancetype)initWithFrame:(CGRect)frame
{
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor colorWithWhite:0.15 alpha:1.0];
        self.layer.cornerRadius = 8.0;

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
        _titleLabel.textColor = [UIColor whiteColor];
        [self addSubview:_titleLabel];

        _bodyLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _bodyLabel.font = [UIFont systemFontOfSize:11];
        _bodyLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.75];
        [self addSubview:_bodyLabel];
    }
    return self;
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    // ZL_SECONDARY_TALL：标题不显示时，正文独占整块（展开态胶囊下半部分）
    if (self.titleLabel.hidden) {
        self.bodyLabel.frame = CGRectMake(2.0, 0.0, w - 4.0, h);
        return;
    }
    self.titleLabel.frame = CGRectMake(6, 2, w - 12, h * 0.52);
    self.bodyLabel.frame = CGRectMake(6, h * 0.50, w - 12, h * 0.46);
}

@end

#pragma mark - element

@interface ZLApertureElementProvider : NSObject
@property (nonatomic, copy)   NSString *elementIdentifier;
@property (nonatomic, copy)   NSString *clientIdentifier;
@property (nonatomic, copy)   NSString *elementDescription;
@property (nonatomic, assign) NSInteger layoutMode;
@property (nonatomic, assign) NSInteger preferredLayoutMode;
@property (nonatomic, strong) UIView *leadingView;
@property (nonatomic, strong) UIView *trailingView;
@property (nonatomic, strong) UIView *minimalView;
@property (nonatomic, strong) UIView *primaryView;
@property (nonatomic, strong) UIView *secondaryView;
@property (nonatomic, strong) UIView *compactView;     // 紧凑态的一行视图
@property (nonatomic, strong) UIView *alternateView;   // 展开态的大面板
@property (nonatomic, strong) UIView *actionView;
@property (nonatomic, weak)   id elementHost;
@property (nonatomic, weak)   id layoutHost;
@property (nonatomic, assign) BOOL alerting;        // SBSystemApertureContextAccepting
@property (nonatomic, assign) BOOL affiliatedWithSessionMonitor;
@property (nonatomic, assign) BOOL elementProviderPrefersSuppression;
@property (nonatomic, assign) CGFloat trailingWidth;
@end


#pragma mark - trailing 容器（必须能报出自己的宽度）

@interface ZLTrailingView : UIView
@property (nonatomic, assign) CGSize contentSize;
@property (nonatomic, assign) BOOL cardMode;
@property (nonatomic, strong) UILabel *cardTitleLbl;
@property (nonatomic, strong) UILabel *cardBodyLbl;
- (void)zlSetupCardLabels;
@end

@implementation ZLTrailingView

// 1.9.44：卡片态两行文字（由本视图自己排，避免系统改容器导致位置漂移）
- (void)zlSetupCardLabels
{
    if (self.cardTitleLbl) return;
    UIFont *f1 = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];
    UIFont *f2 = [UIFont systemFontOfSize:15.0 weight:UIFontWeightRegular];
    UILabel *a = [[UILabel alloc] initWithFrame:CGRectZero];
    a.font = f1; a.textColor = [UIColor whiteColor]; a.numberOfLines = 1;
    a.textAlignment = NSTextAlignmentLeft;
    UILabel *b = [[UILabel alloc] initWithFrame:CGRectZero];
    b.font = f2; b.textColor = [UIColor colorWithWhite:1.0 alpha:0.96]; b.numberOfLines = 1;
    b.textAlignment = NSTextAlignmentLeft;
    [self addSubview:a];
    [self addSubview:b];
    self.cardTitleLbl = a;
    self.cardBodyLbl = b;
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    if (!self.cardMode || !self.cardTitleLbl) return;
    // 自己相对窗口的位置：系统可能把本视图放在任意容器里，只有窗口坐标是准的
    CGRect win = [self convertRect:self.bounds toView:nil];
    CGFloat w = [UIScreen mainScreen].bounds.size.width;
    CGFloat x0 = win.origin.x;
    if (x0 < -w || x0 > w) x0 = 0.0;
    CGFloat left = 8.0 - x0;                 // 映射到胶囊左内边
    self.cardTitleLbl.frame = CGRectMake(left + 26.0, 2.0, w - 60.0, 24.0);
    self.cardBodyLbl.frame  = CGRectMake(left, 27.0, w - 24.0, 26.0);

    // 1.9.46 诊断：把两行标签真实窗口位置打出来（同一位置只打一次）
    static CGFloat sLastX = -9999.0;
    if (fabs(self.cardTitleLbl.frame.origin.x - sLastX) > 0.5) {
        sLastX = self.cardTitleLbl.frame.origin.x;
        CGRect t1 = [self.cardTitleLbl convertRect:self.cardTitleLbl.bounds toView:nil];
        CGRect t2 = [self.cardBodyLbl convertRect:self.cardBodyLbl.bounds toView:nil];
        ZLLog(@"[row] 自身窗=%@ 标题窗=%@ txt=%@ hid=%d alpha=%.2f 正文窗=%@ txt=%@ hid=%d",
              NSStringFromCGRect(win), NSStringFromCGRect(t1), self.cardTitleLbl.text,
              (int)self.cardTitleLbl.hidden, self.cardTitleLbl.alpha,
              NSStringFromCGRect(t2), self.cardBodyLbl.text, (int)self.cardBodyLbl.hidden);
    }
}

- (CGSize)intrinsicContentSize { return self.contentSize; }
- (CGSize)sizeThatFits:(CGSize)size
{
    // 系统会先拿 0 宽来试，若按它给的宽度缩小就会一直是 0 宽（trailing 永远不显示）。
    // 这里始终报自己的真实宽度，向上取整避免被压掉 1pt 后截字。
    CGSize want = self.contentSize;
    if (want.width < 1.0 || want.height < 1.0) return CGSizeMake(1.0, 22.0);
    return CGSizeMake(ceil(want.width), want.height);
}
@end

@class ZLApertureElement;
void ZLRefreshCardLayout(void);

@implementation ZLApertureElementProvider

// 1.9.50：系统 _removeElementViewController: 内部会向传入对象要 elementViewProvider
- (id)elementViewProvider { return self; }

// 1.9.63：SAUIElementViewControlling 协议的两个必需方法，系统点岛时调这里
- (void)handleTap:(id)sender
{
    Class c = NSClassFromString(@"ZLApertureElement");
    id shared = nil;
    SEL sh = NSSelectorFromString(@"shared");
    if ([c respondsToSelector:sh]) {
        IMP imp = [c methodForSelector:sh];
        if (imp) shared = ((id(*)(id,SEL))imp)(c, sh);
    }
    SEL t = NSSelectorFromString(@"zlHandleTap:");
    if (shared && [shared respondsToSelector:t]) {
        IMP imp2 = [shared methodForSelector:t];
        if (imp2) ((void(*)(id,SEL,id))imp2)(shared, t, nil);
    }
}

- (void)handleLongPress:(id)sender {}

@synthesize alerting = _alerting;
@synthesize affiliatedWithSessionMonitor = _affiliatedWithSessionMonitor;
@synthesize elementProviderPrefersSuppression = _elementProviderPrefersSuppression;

- (instancetype)init
{
    if ((self = [super init])) {
        _elementIdentifier = @"com.zhenlingdongdao.aperture.element";
        _clientIdentifier  = @"com.zhenlingdongdao.tweak";
        _elementDescription = @"通知";
        _layoutMode = 1;
        _preferredLayoutMode = 2;
    }
    return self;
}

// ---- SAElement ----
- (id)viewProvider { return self; }
- (id)element { return self; }

// ---- SAUIElementViewProviding / SBUISystemApertureElement ----
- (BOOL)hasActivityBehavior { return YES; }
- (BOOL)hasAlertBehavior { return YES; }

// ---- SBSystemApertureContextAccepting ----
// 系统靠这几个判断"该不该展开显示内容"，之前完全没实现，所以岛一直停在紧凑态
static id gZLAlertAssertion = nil;
static id gZLHoldAssertion = nil;

- (id)requestAlertingAssertion
{
    _alerting = YES;
    // 契约要求：返回宿主发给我们的"真正的" assertion 对象，系统靠它把我们提升成大胶囊。
    // 以前直接 return self 冒充，系统拿到的不是 assertion，于是只给传感器宽度(125.33)。
    id host = self.elementHost;
    NSArray *sels = @[@"alertWithReason:", @"alertingActivityAssertion", @"alertAssertion",
                      @"requestAlertingAssertion"];
    for (NSString *name in sels) {
        SEL sel = NSSelectorFromString(name);
        if (!host || ![host respondsToSelector:sel]) continue;
        @try {
            id a = nil;
            NSMethodSignature *sig = [host methodSignatureForSelector:sel];
            if (sig && sig.numberOfArguments == 3) {
                a = ((id (*)(id, SEL, id))objc_msgSend)(host, sel, @"ZhenLingDongDao");
            } else {
                a = ((id (*)(id, SEL))objc_msgSend)(host, sel);
            }
            if (a) {
                gZLAlertAssertion = a;   // 强引用，丢了 assertion 系统就会收回展开态
                ZLLog(@"[alert] host %@ -> %@ 已持有", name, NSStringFromClass([a class]));
                return a;
            }
            ZLLog(@"[alert] host %@ 返回 nil", name);
        } @catch (NSException *e) {
            ZLLog(@"[alert] host %@ 异常 %@", name, e.reason);
        }
    }
    ZLLog(@"[alert] 宿主没有可用的 alert assertion，退回 self");
    return self;
}

- (void)setAlerting:(BOOL)alerting
{
    _alerting = alerting;
    ZLLog(@"setAlerting %d", alerting);
}

- (BOOL)isAlerting { return _alerting; }
- (void)setAffiliatedWithSessionMonitor:(BOOL)v { _affiliatedWithSessionMonitor = v; }
- (BOOL)isAffiliatedWithSessionMonitor { return _affiliatedWithSessionMonitor; }
- (BOOL)elementProviderPrefersSuppression { return _elementProviderPrefersSuppression; }
- (void)setElementProviderPrefersSuppression:(BOOL)v { _elementProviderPrefersSuppression = v; }
- (UIColor *)keyColor { return [UIColor blackColor]; }
- (NSURL *)launchURL { return nil; }
- (id)launchAction { return nil; }
- (NSString *)associatedAppBundleIdentifier { return _clientIdentifier; }
- (BOOL)preventsAutomaticDismissal { return NO; }
- (BOOL)isMinimalPresentationPossible { return YES; }   // 允许系统用 minimal 槽位展示（我们的文字就在这里）
- (BOOL)isRequestingMenuPresentation { return NO; }

// ---- SAUILayoutSpecifying ----
- (NSInteger)minimumSupportedLayoutMode { return 1; }
// 1.9.39：把支持上限抬到 4，看系统会不会进到"带下方内容"的展开布局
// （1.9.38 实测：上限=2 时系统只问 trailing 的 sizeThatFits，从不问 secondary，容器变高但内容仍只有一行）
- (NSInteger)maximumSupportedLayoutMode { return 4; }

- (void)setLayoutMode:(NSInteger)mode reason:(NSInteger)reason
{
    _layoutMode = mode;
    ZLLog(@"setLayoutMode %ld reason %ld", (long)mode, (long)reason);
    ZLLog(@"[mode] 1.9.39 收到布局模式 %ld，secondary=%@", (long)mode,
          self.secondaryView ? @"已注册" : @"nil");
    if (_alternateView) {
        self.trailingView = (mode >= 2) ? _alternateView : (_compactView ?: _trailingView);
        ZLLog(@"[aperture] 切换视图为 %@", (mode >= 2) ? @"展开面板" : @"紧凑一行");
        ZLRefreshCardLayout();   // 1.9.40：按新布局模式重排两行卡片
    }
}

static CGFloat __attribute__((unused)) ZLContentWidth(CGFloat trailingW)
{
    // 胶囊宽 = 传感器 + 左侧图标槽 + 间距 + 右侧文字 + 右留白（内容驱动，不再铺满整屏）
    CGFloat sw = 430.0;
    CGSize ss = [UIScreen mainScreen].bounds.size;
    if (ss.width > 1.0 && ss.height > 1.0) sw = MIN(ss.width, ss.height);
    CGFloat tw = MAX(0.0, trailingW);
    // 传感器居中：左侧放图标(26)，右侧放文字(tw)，两侧必须取较大值才对称不裁字
    CGFloat side = MAX(26.0, tw + 10.0);
    CGFloat need = 125.33 + 2.0 * side + 4.0;
    if (need < 206.0) need = 206.0;
    if (need > sw - 23.0) need = sw - 23.0;
    return need;
}

- (NSDirectionalEdgeInsets)preferredEdgeOutsetsForLayoutMode:(NSInteger)mode
                                             suggestedOutsets:(NSDirectionalEdgeInsets)suggested
                                               maximumOutsets:(NSDirectionalEdgeInsets)maximum
{
    gZLLastOutsetsTime = CFAbsoluteTimeGetCurrent();
    // 系统给的宽度 = 传感器宽 + 左右 outsets；maximum 是这次允许的上限。
    NSDirectionalEdgeInsets o = suggested;

    CGFloat screenW = 430.0;
    CGSize ss = [UIScreen mainScreen].bounds.size;
    if (ss.width > 1.0 && ss.height > 1.0) screenW = MIN(ss.width, ss.height);

    CGFloat sensorW = 125.33;                                  // 传感器胶囊本体宽
    // 最小 206：系统紧凑态容器默认只有 167.3，容不下「微信 + 正文」，会造成文字被压窄
    // 优先级：真实文字宽 > trailing 内容宽；两者都别超出屏幕
    // 传感器占中间，图标在左、文字在右，所以宽度必须把传感器 + 两侧内容都算进去
    CGFloat need    = screenW - 22.66;                          // 1.9.92：固定宽度，不再随文字长短变宽变窄
    if (need > screenW - 23.0) need = screenW - 23.0;          // 别超出整条带
    CGFloat extra   = (need - sensorW) / 2.0;                  // 左右各外扩多少
    if (extra < 0.0) extra = 0.0;

    // 跟着系统给的符号约定走（日志里 maximum 是负数）
    CGFloat capL = fabs(maximum.leading) > 1.0 ? fabs(maximum.leading) : 141.0;
    CGFloat capT = fabs(maximum.trailing) > 1.0 ? fabs(maximum.trailing) : 141.0;

    CGFloat signL = (maximum.leading < 0) ? -1.0 : 1.0;
    // 1.9.71：实测 positive trailing 会把右边缘往里“缩”，胶囊宽度反而变回 125；
    // 两侧都必须用负值（=向外扩）才会真正左右对称撑开。
    CGFloat signT = signL;
    // 1.9.61：系统有时只给 leading 的 maximum，trailing 传 0（此时按 0 算符号会变成 +1），
    // 结果只有左边撑开、右边不动，看着像「从左侧弹出来」。这里跟 leading 保持一致，保证左右对称。
    if (fabs(maximum.trailing) <= 1.0) {
        capT = capL;
    }
    if (extra > capL) extra = capL;
    if (extra > capT) extra = capT;

    o.top   = (suggested.top < 0.0) ? suggested.top : 0.0;     // 顶部不动，别把胶囊顶下去
    // 1.9.91：只有展开态才向两侧撑开。收起时归零，让胶囊缩回屏幕正中的原生位置，
    // 否则收起动画会跑到屏幕左侧、卡在左边不回来。
    if (mode >= 2) {
        o.leading  = signL * extra;
        o.trailing = signT * extra;
    } else {
        o.leading  = 0.0;
        o.trailing = 0.0;
    }

    // ZL_SECONDARY_TALL：展开态额外要一段向下空间，系统才会把容器长高
    CGFloat bottomNeed = 0.0;
    if (mode >= 2 && self.secondaryView && ZLStyleFlag() == 0) bottomNeed = 47.33;
    if (bottomNeed > 0.0) {
        CGFloat capB = fabs(maximum.bottom) > 1.0 ? fabs(maximum.bottom) : 141.0;
        if (bottomNeed > capB) bottomNeed = capB;
        CGFloat signB = (maximum.bottom < 0.0) ? -1.0 : 1.0;
        o.bottom = signB * bottomNeed;
    } else {
        o.bottom = 0.0;
    }

    ZLLog(@"edgeOutsets mode=%ld 需要=%.1f 传感器=%.1f 外扩=%.1f lead=%.1f trail=%.1f bottom=%.1f max={%.1f,%.1f,%.1f,%.1f}",
          (long)mode, need, sensorW, extra, o.leading, o.trailing, o.bottom,
          maximum.top, maximum.leading, maximum.bottom, maximum.trailing);
    return o;
}

- (CGSize)sizeThatFitsSize:(CGSize)size forProvidedView:(UIView *)v inLayoutMode:(NSInteger)mode
{
    // 这个方法是对「每个子视图」单独问尺寸的：
    // leading 只报图标槽，trailing 只报文字实际宽度，最小态只报小胶囊。
    // 以前一律返回整个胶囊宽度，系统就照这个宽度去摆 trailing，于是文字被拉到传感器上、还叠成一团。
    CGFloat sw = 430.0;
    CGSize ss = [UIScreen mainScreen].bounds.size;
    if (ss.width > 1.0 && ss.height > 1.0) sw = MIN(ss.width, ss.height);

    if (v == self.trailingView || [v isKindOfClass:[ZLTrailingView class]]) {
        if (mode >= 2) {
            NSInteger st = ZLStyleFlag();
            if (st == 2) {
                ZLLog(@"sizeThatFits trailing 迷你 -> {26,26} (mode=%ld)", (long)mode);
                return CGSizeMake(26.0, 26.0);
            }
            if (st == 1) {
                CGFloat cw1 = sw - 22.66;
                ZLLog(@"sizeThatFits trailing 紧凑 -> {%.1f,22.0} (mode=%ld)", cw1, (long)mode);
                return CGSizeMake(cw1, 22.0);
            }
            // 1.9.40：展开态整块卡片，宽度吃满胶囊，高度 60（上行 App 名 / 下行正文）
            CGFloat cw = sw - 22.66;
            CGFloat vs = ZLParamFloat(@"verticalspace", 84.0);
            ZLLog(@"sizeThatFits trailing CARD -> {%.1f,%.1f} (mode=%ld)", cw, vs, (long)mode);
            return CGSizeMake(cw, vs);
        }
        CGFloat tw = self.trailingWidth;
        if (tw < 1.0) tw = 120.0;
        if (tw > sw - 190.0) tw = sw - 190.0;
        ZLLog(@"sizeThatFits trailing -> {%.1f,22.0} (mode=%ld in=%.1f)", tw, (long)mode, size.width);
        return CGSizeMake(tw, 22.0);
    }
    if (v == self.leadingView || [v isKindOfClass:[ZLApertureIconView class]]) {
        CGFloat head = ZLParamFloat(@"headsize", 26.0);
        if (mode >= 2) return CGSizeMake(head, (ZLStyleFlag() == 0) ? ZLParamFloat(@"verticalspace", 84.0) : head);
        return CGSizeMake(head, 22.0);
    }
    if (v == self.minimalView) {
        // 1.9.91：收起态只报传感器本体宽度，别再把整块卡片宽度带过去，
        // 否则收起来的胶囊会挂在屏幕左边。
        return CGSizeMake(40.0, 22.0);
    }
    if (v == self.secondaryView || [v isKindOfClass:[ZLApertureTextView class]]) {
        CGFloat bw = sw - 46.0;
        ZLLog(@"sizeThatFits secondary -> {%.1f,44.0} (mode=%ld)", bw, (long)mode);
        return CGSizeMake(bw, 44.0);
    }
    ZLLog(@"sizeThatFits other %@ -> {26,22}", NSStringFromClass([v class]));
    return CGSizeMake(26.0, 22.0);
}

- (BOOL)isProvidedViewConcentric:(UIView *)v inLayoutMode:(NSInteger)mode
{
    // 1.9.38：正文块不吃"同心居中"，让系统把它排在主行下面
    if (v == self.secondaryView) return NO;
    return YES;
}

- (void)layoutHostContainerViewWillLayoutSubviews:(UIView *)v {}

static CGFloat ZLNeedWidth(CGFloat trailingWidth)
{
    CGFloat sw = 430.0;
    CGSize ss = [UIScreen mainScreen].bounds.size;
    if (ss.width > 1.0 && ss.height > 1.0) sw = MIN(ss.width, ss.height);
    CGFloat w = MAX(167.0, trailingWidth + 26.0);
    if (w > sw - 23.0) w = sw - 23.0;
    return w;
}

- (void)layoutHostContainerViewDidLayoutSubviews:(UIView *)v
{
    // 1.9.105：系统每帧都会回调这里。之前每次回调都重排 + 写日志，形成
    // 「布局→写日志→再布局」的死循环，这是卡顿的主因。只在宿主尺寸真正变化时处理。
    UIWindow *win = v.window;
    if (!win) return;
    static CGSize sLastHostSize = {0, 0};
    CGSize hs = v.bounds.size;
    BOOL changed = fabs(hs.width - sLastHostSize.width) > 0.5 ||
                   fabs(hs.height - sLastHostSize.height) > 0.5;
    if (!changed) return;
    sLastHostSize = hs;
    CGRect vr = [v convertRect:v.bounds toView:win];
    ZLLog(@"layoutHost %@ frame=%@ 窗口=%@ 需要=%.1f 左=%.1f 右=%.1f",
          NSStringFromClass([v class]), NSStringFromCGRect(v.frame), NSStringFromCGRect(vr),
          ZLNeedWidth(self.trailingWidth), vr.origin.x,
          win.bounds.size.width - CGRectGetMaxX(vr));
    ZLRefreshCardLayout();
}

// ---- 抑制 / 事件 ----
- (BOOL)shouldSuppressElementWhileOnCoversheet { return NO; }
- (BOOL)shouldSuppressElementWhileOtherElementsPresent { return NO; }
- (BOOL)shouldSuppressElementWhilePresentingAppWithBundleId:(id)b {
    // 1.9.95：有任何 App 在前台（正在用手机）时不弹灵动岛，回到桌面/锁屏才弹
    BOOL hide = [ZLPrefs shared].hideInApps;
    NSString *bid = [b isKindOfClass:[NSString class]] ? (NSString *)b : nil;
    if ([bid isEqualToString:@"com.apple.springboard"]) hide = NO; // 桌面/锁屏不抑制
    ZLLog(@"[suppress] presentingApp=%@ hideInApps=%d -> %d", bid, (int)[ZLPrefs shared].hideInApps, (int)hide);
    return hide;
}
- (BOOL)acceptsFullScreenTransitionFromSceneWithIdentifier:(id)a ofBundleId:(id)b { return NO; }
- (BOOL)_canShowWhileLocked { return YES; }
// 系统签名：B24@0:8q16 —— 返回 BOOL，参数是 long long 事件码
- (BOOL)handleElementViewEvent:(long long)event
{
    static long long sLastEvent = -1;
    if (event != sLastEvent) {
        sLastEvent = event;
        ZLLog(@"viewEvent %lld", event);
    }
    // 返回 NO = 交回系统处理，点按展开/收起由 SpringBoard 自己完成。
    // 之前返回 void（垃圾 BOOL，多为 YES），系统以为事件被接管，所以点什么都没反应。
    return NO;
}
- (void)elementRequestsNegativeResponse:(id)r {}
- (void)elementRequestsSignificantUpdateTransition:(id)r {}

// 只承认实际实现的方法，其余一律 NO（避免系统调进未实现的选择器）
- (BOOL)respondsToSelector:(SEL)aSelector
{
    static NSArray *wl;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        wl = @[@"viewProvider", @"element", @"elementIdentifier", @"clientIdentifier",
               @"elementDescription", @"elementHost", @"setElementHost:",
               @"layoutHost", @"setLayoutHost:", @"leadingView", @"setLeadingView:",
               @"trailingView", @"setTrailingView:", @"minimalView", @"setMinimalView:",
               @"primaryView", @"setPrimaryView:", @"secondaryView", @"setSecondaryView:",
               @"actionView", @"setActionView:",
               @"layoutMode", @"setLayoutMode:", @"preferredLayoutMode", @"setPreferredLayoutMode:",
               @"setLayoutMode:reason:",
               @"minimumSupportedLayoutMode", @"maximumSupportedLayoutMode",
               @"preferredEdgeOutsetsForLayoutMode:suggestedOutsets:maximumOutsets:",
               @"sizeThatFitsSize:forProvidedView:inLayoutMode:",
               @"layoutHostContainerViewWillLayoutSubviews:",
               @"layoutHostContainerViewDidLayoutSubviews:",
               @"hasActivityBehavior", @"hasAlertBehavior", @"keyColor",
               @"launchURL", @"launchAction", @"associatedAppBundleIdentifier",
               @"preventsAutomaticDismissal", @"isMinimalPresentationPossible",
               @"isRequestingMenuPresentation",
               @"requestAlertingAssertion", @"setAlerting:", @"isAlerting",
               @"setAffiliatedWithSessionMonitor:", @"isAffiliatedWithSessionMonitor",
               @"elementProviderPrefersSuppression", @"setElementProviderPrefersSuppression:",
               @"shouldSuppressElementWhileOnCoversheet",
               @"shouldSuppressElementWhileOtherElementsPresent",
               @"shouldSuppressElementWhilePresentingAppWithBundleId:",
               @"acceptsFullScreenTransitionFromSceneWithIdentifier:ofBundleId:",
               @"_canShowWhileLocked", @"handleElementViewEvent:",
               @"elementRequestsNegativeResponse:", @"elementRequestsSignificantUpdateTransition:"];
    });
    NSString *n = NSStringFromSelector(aSelector);
    for (NSString *w in wl) if ([w isEqualToString:n]) return YES;
    return [super respondsToSelector:aSelector];
}

@end

#pragma mark - 管理器

#pragma mark 铺满系统容器的承载视图（自己负责摆正子视图）

@interface ZLFittingView : UIView
@property (nonatomic, copy) void (^onLayout)(void);
@end

@implementation ZLFittingView
- (void)layoutSubviews
{
    [super layoutSubviews];
    if (self.onLayout) self.onLayout();
}
@end


@interface ZLApertureElement ()
@property (nonatomic, strong) ZLApertureElementProvider *element;
@property (nonatomic, strong) id manager;
@property (nonatomic, strong) id assertion;      // SAUIElementAssertion，必须强引用
@property (nonatomic, assign) BOOL installed;
@property (nonatomic, assign) BOOL registered;   // 1.9.45：当前是否还挂在系统岛上

@property (nonatomic, strong) ZLApertureIconView *leading;          // 给 minimal 用
@property (nonatomic, strong) ZLApertureLeadingView *leadingFull;    // 给 leadingView 用（图标 + 标题）
@property (nonatomic, strong) ZLFittingView *minimal;
@property (nonatomic, assign) CGFloat minimalTextW;
@property (nonatomic, strong) UIView *panel;
@property (nonatomic, strong) UIImageView *panelIcon;
@property (nonatomic, strong) UILabel *panelTitle;
@property (nonatomic, strong) UILabel *panelBody;
@property (nonatomic, strong) ZLApertureTextView *secondary;
@property (nonatomic, strong) UIView *trailing;
@property (nonatomic, strong) UILabel *trailingTitle;
@property (nonatomic, strong) UILabel *textLabel;
@property (nonatomic, strong) UIImageView *trailingIcon;
@property (nonatomic, strong) UIImageView *minimalIcon;
@property (nonatomic, strong) UILabel *minimalLabel;
@property (nonatomic, strong) UIImageView *minimalTextImg;
@property (nonatomic, strong) UILabel *leadingText;
@property (nonatomic, strong) UILabel *cardTitle;   // 1.9.40 卡片第一行（App 名）
@property (nonatomic, strong) UILabel *cardBody;    // 1.9.40 卡片第二行（正文）
@property (nonatomic, assign) CGFloat cardWidth;
@property (nonatomic, copy) NSString *cardBodyText;
@property (nonatomic, copy) NSString *cardAppText;
@property (nonatomic, copy) NSString *cardAppName;   // 1.9.82 右侧小字 App 名
@property (nonatomic, strong) UILabel *cardRight;    // 1.9.82 右侧 App 名标签
@property (nonatomic, strong) UILabel *secCard;      // 1.9.89 secondary 里的三段式文字
@property (nonatomic, strong) UIView *glowRing;      // 1.9.111 灵动岛外圈光圈
- (void)zlRepopWithIcon:(UIImage *)icon app:(NSString *)app title:(NSString *)title body:(NSString *)body wait:(NSInteger)left;
@end


#pragma mark 只读状态转储（不碰系统视图层级）

static void ZLADumpViewTree(UIView *v, NSInteger depth, NSInteger maxDepth)
{
    if (!v || depth > maxDepth) return;
    NSMutableString *pad = [NSMutableString string];
    for (NSInteger i = 0; i < depth; i++) [pad appendString:@"  "];
    ZLFileLog(@"[aperture] %@%@ frame=%@ hidden=%d alpha=%.2f",
              pad, NSStringFromClass([v class]), NSStringFromCGRect(v.frame),
              (int)v.hidden, v.alpha);
    for (UIView *c in v.subviews) ZLADumpViewTree(c, depth + 1, maxDepth);
}

static UIView *ZLAFindContainer(UIView *v, NSInteger depth)
{
    if (!v || depth > 10) return nil;
    if ([NSStringFromClass([v class]) rangeOfString:@"ApertureContainer"].location != NSNotFound) return v;
    for (UIView *c in v.subviews) {
        UIView *r = ZLAFindContainer(c, depth + 1);
        if (r) return r;
    }
    return nil;
}

static void ZLADump(id mgr, UIViewController *vc, NSString *tag)
{
    @try {
        ZLFileLog(@"[aperture] ===== dump %@ =====", tag);
        for (id t in @[mgr ?: [NSNull null], vc ?: [NSNull null]]) {
            if (t == [NSNull null]) continue;
            SEL s1 = NSSelectorFromString(@"registeredElements");
            if ([t respondsToSelector:s1]) {
                NSArray *a = ((id (*)(id, SEL))objc_msgSend)(t, s1);
                NSMutableString *ss = [NSMutableString string];
                for (id e in a) [ss appendFormat:@" %@", NSStringFromClass([e class])];
                ZLFileLog(@"[aperture] %@.registeredElements=%lu [%@]",
                          NSStringFromClass([t class]), (unsigned long)a.count, ss);
            }
            SEL s2 = NSSelectorFromString(@"orderedElementViewControllers");
            if ([t respondsToSelector:s2]) {
                NSArray *a = ((id (*)(id, SEL))objc_msgSend)(t, s2);
                NSMutableString *ss = [NSMutableString string];
                for (id x in a) {
                    UIView *vv = [x respondsToSelector:@selector(view)] ? [x view] : nil;
                    [ss appendFormat:@" %@(super=%@ frame=%@)", NSStringFromClass([x class]),
                                      vv.superview ? NSStringFromClass([vv.superview class]) : @"nil",
                                      NSStringFromCGRect(vv ? vv.frame : CGRectZero)];
                }
                ZLFileLog(@"[aperture] %@.orderedElementVCs=%lu [%@]",
                          NSStringFromClass([t class]), (unsigned long)a.count, ss);
            }
        }
        UIView *container = ZLAFindContainer(vc.view, 0);
        ZLFileLog(@"[aperture] container=%@ frame=%@ hidden=%d alpha=%.2f subviews=%lu",
                  container ? NSStringFromClass([container class]) : @"nil",
                  NSStringFromCGRect(container ? container.frame : CGRectZero),
                  container ? (int)container.hidden : -1,
                  container ? container.alpha : -1.0,
                  (unsigned long)(container ? container.subviews.count : 0));
        ZLADumpViewTree(vc.view, 0, 4);
        ZLFileLog(@"[aperture] ===== dump end =====");
    } @catch (NSException *e) {
        ZLFileLog(@"[aperture] dump threw %@", e.reason);
    }
}

@implementation ZLApertureElement

+ (instancetype)shared
{
    static ZLApertureElement *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[ZLApertureElement alloc] init]; });
    return s;
}

#pragma mark 管理器获取（安全）

- (id)zlManagerFrom:(UIViewController *)vc
{
    if (!vc) return nil;

    // 1) KVC
    @try {
        id m = [vc valueForKey:@"systemApertureManager"];
        if (m) { ZLLog(@"manager via KVC: %@", NSStringFromClass([m class])); return m; }
    } @catch (NSException *e) { }

    // 2) ivar —— 必须先检查类型编码，否则非对象 ivar 会野指针崩溃（1.5.5 的死因）
    for (NSString *name in @[@"_systemApertureManager", @"systemApertureManager"]) {
        Ivar iv = class_getInstanceVariable([vc class], name.UTF8String);
        if (!iv) continue;
        const char *type = ivar_getTypeEncoding(iv);
        if (!type || type[0] != '@') { ZLLog(@"ivar %@ 不是对象类型，跳过", name); continue; }
        @try {
            id m = object_getIvar(vc, iv);
            if (m) { ZLLog(@"manager via ivar %@: %@", name, NSStringFromClass([m class])); return m; }
        } @catch (NSException *e) {
            ZLLog(@"ivar %@ 读取异常 %@", name, e.reason);
        }
    }
    return nil;
}

#pragma mark 点按跳转（秒开）

static NSString *gZLTapBundle = nil;

void ZLSetTapBundle(NSString *b)
{
    gZLTapBundle = [b copy];
}

// 点一下岛：先收起，再从 SpringBoard 内部直接 openApplication（比 LS 少一次往返，体感"点完就上"）
- (void)handleTap:(id)sender { [self zlHandleTap:nil]; }
- (void)handleLongPress:(id)sender {}

- (void)zlHandleTap:(UITapGestureRecognizer *)g
{
    NSString *bid = gZLTapBundle.length ? gZLTapBundle : nil;
    ZLFileLog(@"[tap] 点按 -> %@", bid ?: @"(nil)");
    [self zlDismiss];
    if (!bid.length) return;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        @try {
            BOOL opened = NO;
            Class svcCls = objc_getClass("FBSSystemService");
            if (svcCls) {
                id svc = ((id (*)(id, SEL))objc_msgSend)(svcCls, NSSelectorFromString(@"sharedService"));
                SEL op = NSSelectorFromString(@"openApplication:options:withResult:");
                if (svc && [svc respondsToSelector:op]) {
                    id opts = [@{ @"SBLaunchOptionUserInitiated": @YES } mutableCopy];
                    ((void (*)(id, SEL, id, id, id))objc_msgSend)(svc, op, bid, opts,
                        ^(BOOL ok, NSError *err) {
                            ZLFileLog(@"[tap] FBSSystemService open %@ ok=%d err=%@", bid, ok, err);
                        });
                    opened = YES;
                }
            }
            if (!opened) {
                Class wsCls = objc_getClass("LSApplicationWorkspace");
                id ws = wsCls ? ((id (*)(id, SEL))objc_msgSend)(wsCls, NSSelectorFromString(@"defaultWorkspace")) : nil;
                SEL op2 = NSSelectorFromString(@"openApplicationWithBundleID:");
                if (ws && [ws respondsToSelector:op2]) {
                    BOOL r = ((BOOL (*)(id, SEL, id))objc_msgSend)(ws, op2, bid);
                    ZLFileLog(@"[tap] LS 打开 %@ -> %d", bid, r);
                } else {
                    ZLFileLog(@"[tap] 没有可用的打开通道");
                }
            }
        } @catch (NSException *e) {
            ZLFileLog(@"[tap] 异常 %@", e.reason);
        }
    });
}

#pragma mark 安装

- (BOOL)installWithApertureController:(UIViewController *)vc
{
    if (_installed) { ZLADump(_manager, vc, @"already installed"); return YES; }

    @try {
        id mgr = [self zlManagerFrom:vc];
        SEL reg = NSSelectorFromString(@"registerElement:");
        id registrar = mgr;
        if (!registrar || ![registrar respondsToSelector:reg]) {
            if (vc && [vc respondsToSelector:reg]) registrar = vc;
        }
        if (!registrar) { ZLLog(@"no registrar, abort"); return NO; }
        ZLLog(@"registrar=%@ mgr=%@", NSStringFromClass([registrar class]), mgr ? @"yes" : @"no");

        _leading   = [[ZLApertureIconView alloc] initWithFrame:CGRectMake(0, 0, 42, 42)];
        _leading.clipsToBounds = NO;
        _leadingText = [[UILabel alloc] initWithFrame:CGRectMake(32, 0, 170, 26)];
        _leadingText.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        _leadingText.textColor = [UIColor whiteColor];
        _leadingText.numberOfLines = 1;
        _leadingText.lineBreakMode = NSLineBreakByClipping;
        _leadingText.clipsToBounds = NO;
        [_leading addSubview:_leadingText];
        _minimal = [[ZLFittingView alloc] initWithFrame:CGRectMake(0, 0, 170, 22)];
        _minimalIcon = [[UIImageView alloc] initWithFrame:CGRectMake(0, 2, 18, 18)];
        _minimalIcon.contentMode = UIViewContentModeScaleAspectFit;
        _minimalIcon.layer.cornerRadius = 4.0;
        _minimalIcon.layer.masksToBounds = YES;
        [_minimal addSubview:_minimalIcon];
        _minimalLabel = [[UILabel alloc] initWithFrame:CGRectMake(23, 0, 140, 22)];
        _minimalLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightMedium];
        _minimalLabel.textColor = [UIColor whiteColor];
        _minimalLabel.adjustsFontSizeToFitWidth = YES;
        _minimalLabel.minimumScaleFactor = 0.7;
        _minimalLabel.numberOfLines = 1;
        _minimalLabel.clipsToBounds = NO;
        _minimal.clipsToBounds = YES;
    __weak typeof(self) zlWeakSelfM = self;
    _minimal.onLayout = ^{
        __strong typeof(zlWeakSelfM) zlSelfM = zlWeakSelfM;
        [zlSelfM zlLayoutMinimal];
    };
        _minimalLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _minimalLabel.numberOfLines = 1;
        [_minimal addSubview:_minimalLabel];
        // 文字用图片渲染：系统胶囊对 UILabel 的绘制不可靠（实测层级在、就是不画），
        // 换成 UIImageView 后和图标一样稳定显示，且能精确控制字形位置。
        _minimalTextImg = [[UIImageView alloc] initWithFrame:CGRectMake(23, 0, 140, 22)];
        _minimalTextImg.contentMode = UIViewContentModeScaleToFill;
        [_minimal addSubview:_minimalTextImg];
        _minimalLabel.hidden = YES;
        _secondary = [[ZLApertureTextView alloc] initWithFrame:CGRectMake(0, 0, 300, 56)];
        _trailing  = [[ZLTrailingView alloc] initWithFrame:CGRectMake(0, 0, 200, 22)];
        {
            UITapGestureRecognizer *zlTap = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                                                    action:@selector(zlHandleTap:)];
            zlTap.cancelsTouchesInView = NO;
            _trailing.userInteractionEnabled = YES;
            [_trailing addGestureRecognizer:zlTap];
            NSMutableArray *ztaps = [NSMutableArray array];
            if (_minimal) [ztaps addObject:_minimal];
            if (_leading) [ztaps addObject:_leading];
            if (_panel) [ztaps addObject:_panel];
            if (_secondary) [ztaps addObject:_secondary];
            for (UIView *zv in ztaps) {
                zv.userInteractionEnabled = YES;
                UITapGestureRecognizer *g2 = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                                                    action:@selector(zlHandleTap:)];
                g2.cancelsTouchesInView = NO;
                [zv addGestureRecognizer:g2];
            }
        }
        _trailingIcon = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 22, 22)];
        _trailingIcon.contentMode = UIViewContentModeScaleAspectFit;
        _trailingIcon.layer.cornerRadius = 5.0;
        _trailingIcon.layer.masksToBounds = YES;
        _trailingIcon.hidden = YES;
        [_trailing addSubview:_trailingIcon];

        _textLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 200, 22)];
        _textLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
        _textLabel.textColor = [UIColor colorWithWhite:1.0 alpha:1.0];
        _textLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _textLabel.numberOfLines = 1;
        [_trailing addSubview:_textLabel];

        // 1.9.40：展开态两行卡片
        _cardTitle = [[UILabel alloc] initWithFrame:CGRectMake(34, 0, 300, 26)];
        _cardTitle.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];
        _cardTitle.textAlignment = NSTextAlignmentLeft;
        _cardTitle.textColor = [UIColor whiteColor];
        _cardTitle.numberOfLines = 1;
        _cardTitle.hidden = YES;
        [_trailing addSubview:_cardTitle];

        _cardBody = [[UILabel alloc] initWithFrame:CGRectMake(0, 28, 300, 30)];
        _cardBody.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightRegular];
        _cardBody.textAlignment = NSTextAlignmentLeft;
        _cardBody.textColor = [UIColor colorWithWhite:1.0 alpha:0.96];
        _cardBody.numberOfLines = 1;
        _cardBody.lineBreakMode = NSLineBreakByTruncatingTail;
        _cardBody.hidden = YES;
        [_trailing addSubview:_cardBody];

        // 展开态大面板：图标 + 标题 + 正文，形状仍由系统画
        _panel = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 300, 78)];
        _panelIcon = [[UIImageView alloc] initWithFrame:CGRectMake(0, 2, 30, 30)];
        _panelIcon.contentMode = UIViewContentModeScaleAspectFit;
        _panelIcon.layer.cornerRadius = 7.0;
        _panelIcon.layer.masksToBounds = YES;
        [_panel addSubview:_panelIcon];
        _panelTitle = [[UILabel alloc] initWithFrame:CGRectMake(40, 2, 260, 30)];
        _panelTitle.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];
        _panelTitle.textColor = [UIColor whiteColor];
        _panelTitle.numberOfLines = 1;
        [_panel addSubview:_panelTitle];
        _panelBody = [[UILabel alloc] initWithFrame:CGRectMake(0, 40, 300, 38)];
        _panelBody.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightRegular];
        _panelBody.textColor = [UIColor colorWithWhite:1.0 alpha:0.92];
        _panelBody.numberOfLines = 2;
        [_panel addSubview:_panelBody];

        ZLApertureElementProvider *el = [[ZLApertureElementProvider alloc] init];
        el.leadingView   = _leading;
        el.minimalView   = _minimal;
        el.trailingView  = _trailing;
        el.compactView   = nil;
    _trailing.hidden = NO;   // 1.9.32: 之前被隐藏，单行文字永远不显示
        // 只提供 leading(图标) + trailing(文字) + minimal，其余不注册，
        // 否则 300x78 的大面板会被系统摆在 y=-20 上，文字就散在胶囊外面
        el.alternateView = _trailing;   // 1.9.33: 展开态也用这一行文字，别再注册 300x78 大面板
        // ZL_SECONDARY_TALL：1.9.37 —— 注册 secondaryView，系统才有"向下长高"的依据
        _secondary.frame = CGRectMake(0, 0, 300, 44);
        _secondary.backgroundColor = [UIColor clearColor];
        _secondary.layer.cornerRadius = 0.0;
        _secondary.titleLabel.hidden = YES;
        _secondary.bodyLabel.numberOfLines = 2;
        _secondary.bodyLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _secondary.bodyLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightRegular];
        _secondary.bodyLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.95];
        el.secondaryView = _secondary;
        el.primaryView   = nil;
        el.actionView    = nil;

        ZLADump(mgr, vc, @"before register");
        ((void (*)(id, SEL, id))objc_msgSend)(registrar, reg, el);
        ZLLog(@"★ registerElement done on %@", NSStringFromClass([registrar class]));
        _registered = YES;
        _element = el;
        _manager = mgr ?: vc;
        _installed = YES;

        // ---- 调试触发器：改 /var/mobile/Library/Preferences/zhen.trigger 就让系统岛出一页 ----
        // 1.9.58：锁屏时立刻收起，锁屏界面不残留空岛
        static BOOL sLockObs = NO;
        if (!sLockObs) {
            sLockObs = YES;
            CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
                (CFNotificationCallback)ZLOnScreenLocked, CFSTR("com.apple.springboard.lockcomplete"), NULL,
                CFNotificationSuspensionBehaviorDeliverImmediately);
        }

        static BOOL sTriggerStarted = NO;
        if (!sTriggerStarted) {
            sTriggerStarted = YES;
            __weak typeof(self) wSelfT = self;
            [NSTimer scheduledTimerWithTimeInterval:1.5 repeats:YES block:^(NSTimer *t) {
                __strong typeof(wSelfT) sSelfT = wSelfT;
                if (!sSelfT) return;
                [sSelfT zlCheckTrigger];
                [sSelfT zlCheckPrefsTest];
            }];
        }


        ZLADump(mgr, vc, @"after register");

        // 系统会不会自己给 element 建 VC？只查不建。
        SEL q = NSSelectorFromString(@"_elementViewControllerForElement:");
        for (id t in @[mgr ?: [NSNull null], vc ?: [NSNull null]]) {
            if (t == [NSNull null] || ![t respondsToSelector:q]) continue;
            @try {
                id evc = ((id (*)(id, SEL, id))objc_msgSend)(t, q, el);
                UIView *vv = [evc respondsToSelector:@selector(view)] ? [evc view] : nil;
                ZLFileLog(@"[aperture] evc(%@)=%@ view=%@ super=%@ frame=%@",
                          NSStringFromClass([t class]),
                          evc ? NSStringFromClass([evc class]) : @"nil",
                          vv ? NSStringFromClass([vv class]) : @"nil",
                          vv.superview ? NSStringFromClass([vv.superview class]) : @"nil",
                          NSStringFromCGRect(vv ? vv.frame : CGRectZero));
            } @catch (NSException *e) { ZLLog(@"evc query threw %@", e.reason); }
        }

        // 1.5 秒后再看一次：系统有时间处理注册，会自己建 VC 并挂进容器
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self2 = weakSelf;
            if (self2) ZLADump(self2.manager, vc, @"+1.5s");
        });

        // assertion 放最后：它会真的把 element 变成"活客户端"，前面所有状态已经落盘
        for (NSString *name in @[@"elementAssertionForElement:",
                                 @"_assertionForElementCreatingIfNecessary:"]) {
            SEL asel = NSSelectorFromString(name);
            if (![registrar respondsToSelector:asel]) continue;
            @try {
                id a = ((id (*)(id, SEL, id))objc_msgSend)(registrar, asel, el);
                if (a) {
                    _assertion = a;
                    ZLLog(@"★ assertion %@ -> %@", name, NSStringFromClass([a class]));
                    unsigned int mc = 0;
                    Method *ml = class_copyMethodList([a class], &mc);
                    NSMutableString *ms = [NSMutableString string];
                    for (unsigned int i = 0; i < mc && i < 60; i++) {
                        [ms appendString:NSStringFromSelector(method_getName(ml[i]))];
                        [ms appendString:@" "];
                    }
                    if (ml) free(ml);
                    ZLLog(@"assertion methods(%u): %@", mc, ms);
                    for (NSString *sel in @[@"activate", @"setActive:", @"bump", @"resolve", @"invalidate"]) {
                        SEL s2 = NSSelectorFromString(sel);
                        if (![a respondsToSelector:s2]) continue;
                        @try {
                            if ([sel hasSuffix:@":"]) ((void (*)(id, SEL, BOOL))objc_msgSend)(a, s2, YES);
                            else ((void (*)(id, SEL))objc_msgSend)(a, s2);
                            ZLLog(@"assertion %@ 调用成功", sel);
                        } @catch (NSException *e) { ZLLog(@"assertion %@ 异常 %@", sel, e.reason); }
                    }
                    break;
                }
                ZLLog(@"%@ -> nil", name);
            } @catch (NSException *e) { ZLLog(@"%@ threw %@", name, e.reason); }
        }
        return YES;
    } @catch (NSException *e) {
        ZLLog(@"install threw %@", e.reason);
        return NO;
    }
}

#pragma mark 更新内容

static BOOL ZLSavePNG(UIImage *img, NSString *path)
{
    if (!img) return NO;
    NSData *png = UIImagePNGRepresentation(img);
    if (!png) return NO;
    BOOL ok = [png writeToFile:path atomically:YES];
    ZLLog(@"[screen] \u5199\u5165 %@ %lu \u5b57\u8282 ok=%d", path, (unsigned long)png.length, (int)ok);
    return ok;
}

static void ZLShotFullScreen(void)
{
    CGImageRef cg = NULL;
    void *h = dlopen("/System/Library/Frameworks/UIKit.framework/UIKit", RTLD_LAZY);
    if (h) {
        CGImageRef (*fn)(void) = (CGImageRef (*)(void))dlsym(h, "UICreateScreenImage");
        if (fn) {
            @try { cg = fn(); } @catch (NSException *e) { ZLLog(@"[screen] UICreateScreenImage \u5f02\u5e38 %@", e.reason); }
        } else {
            ZLLog(@"[screen] \u627e\u4e0d\u5230 UICreateScreenImage");
        }
    }
    if (cg) {
        ZLSavePNG([UIImage imageWithCGImage:cg], @"/var/mobile/zhen-screen.png");
        CGImageRelease(cg);
    } else {
        ZLLog(@"[screen] \u5168\u5c4f\u63a5\u53e3\u4e0d\u53ef\u7528\uff0c\u6539\u7528\u7a97\u53e3\u5408\u6210");
    }

    UIGraphicsBeginImageContextWithOptions([UIScreen mainScreen].bounds.size, NO, 0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
        if (![sc isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            if (w.hidden || w.alpha < 0.01) continue;
            @try { [w.layer renderInContext:ctx]; } @catch (NSException *e) {}
        }
    }
    UIImage *comp = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (comp) ZLSavePNG(comp, @"/var/mobile/zhen-screen-win.png");
}

// 1.9.58-test：设置页「消息测试」——读偏好里的 testToken，变了就弹一条假通知
- (void)zlCheckPrefsTest
{
    static NSString *sLastTok = nil;
    NSString *dom = @"com.zhenlingdongdao.prefs";
    NSDictionary *d = (__bridge_transfer NSDictionary *)CFPreferencesCopyMultiple(NULL,
                        (__bridge CFStringRef)dom, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    if (!d) return;
    NSString *tok = d[@"testToken"];
    if (![tok isKindOfClass:[NSString class]] || !tok.length) return;
    if ([tok isEqualToString:sLastTok]) return;
    sLastTok = [tok copy];

    NSString *app  = [d[@"testApp"] isKindOfClass:[NSString class]] ? d[@"testApp"] : @"微信";
    NSString *ttl  = [d[@"testTitle"] isKindOfClass:[NSString class]] ? d[@"testTitle"] : @"";
    NSString *body = [d[@"testBody"] isKindOfClass:[NSString class]] ? d[@"testBody"] : @"你收到了一条微信消息";
    if (!app.length)  app = @"微信";
    if (!body.length) body = @"你收到了一条微信消息";

    ZLLog(@"[test] 设置页测试 app=%@ title=%@ body=%@", app, ttl, body);
    [self updateWithIcon:gZLLastIcon app:app title:ttl.length ? ttl : nil body:body];
}

- (void)zlCheckTrigger
{
    static NSString *sLastStamp = nil;
    NSString *path = @"/var/mobile/Library/Preferences/zhen.trigger";
    NSDictionary *attr = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil];
    if (!attr) return;
    NSString *stamp = [NSString stringWithFormat:@"%llu", (unsigned long long)[attr fileSize]];
    stamp = [stamp stringByAppendingFormat:@"-%@", attr[NSFileModificationDate]];
    if ([stamp isEqualToString:sLastStamp]) return;
    sLastStamp = [stamp copy];

    NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    NSMutableArray *lines = [[text componentsSeparatedByString:@"\n"] mutableCopy];
    while (lines.count && [[lines lastObject] length] == 0) [lines removeLastObject];
    NSString *app = lines.count > 0 ? lines[0] : @"微信";
    NSString *title = lines.count > 1 ? lines[1] : @"";
    NSString *body = lines.count > 2 ? lines[2] : @"测试：你收到了一条微信消息";
    if (!app.length) app = @"微信";
    // 1.9.111：测试触发也把微信的通知 bundle 还原成显示名
    if ([app isEqualToString:@"com.tencent.wx"]) app = @"微信";

    UIImage *icon = nil;
    if (lines.count > 3 && [lines[3] length] > 1) {
        icon = [UIImage imageWithContentsOfFile:lines[3]];
    }
    if (!icon) icon = ZLIconForBundle(app);

    ZLLog(@"[trigger] 收到文件触发 app=%@ title=%@ body=%@ icon=%@", app, title, body, icon ? @"有" : @"无");
    if ([body isEqualToString:@"__shot__"] || [app isEqualToString:@"__shot__"]) {
        __weak typeof(self) wS = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(wS) sS = wS;
            if (!sS) return;
            NSUInteger tl = sS->_leadingText.text.length;
            UIView *lv = sS->_leading;
            ZLLog(@"[shot] 手动抓图 textLen=%lu alpha=%.2f hidden=%d", (unsigned long)tl, (double)lv.alpha, (int)lv.hidden);
            UIWindow *w = sS->_minimal.window ?: [UIApplication sharedApplication].keyWindow;
            if (!w) return;
            // 1.9.110：只渲染顶部 110pt，整窗渲染太慢会拖到卡片自动收起之后
            CGRect snapRect = CGRectMake(0, 0, w.bounds.size.width, MIN(110.0, w.bounds.size.height));
            UIGraphicsBeginImageContextWithOptions(snapRect.size, NO, 1.0);
            [w drawViewHierarchyInRect:snapRect afterScreenUpdates:YES];
            UIImage *shot = UIGraphicsGetImageFromCurrentImageContext();
            UIGraphicsEndImageContext();
            if (shot) {
                NSData *png = UIImagePNGRepresentation(shot);
                [png writeToFile:@"/var/mobile/zhen-shot.png" atomically:YES];
                ZLLog(@"[shot] 手动抓图已保存 %lu 字节", (unsigned long)png.length);
            }
        });
        return;
    }

    if ([body isEqualToString:@"__screen__"] || [app isEqualToString:@"__screen__"]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            ZLShotFullScreen();
        });
        return;
    }

    [self updateWithIcon:icon app:app title:title.length ? title : nil body:body];
    [self zlLayoutMinimal];
    __weak typeof(self) wSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(wSelf) sSelf = wSelf;
        if (!sSelf) return;
        UIView *mv = sSelf->_minimal;
        UIView *host = mv.superview;
        ZLLog(@"[dump] host=%@ minimal=%@ icon=%@ label=%@ font=%.1f textW=%.1f",
              NSStringFromCGRect(host.bounds), NSStringFromCGRect(mv.frame),
              NSStringFromCGRect(sSelf->_minimalIcon.frame), NSStringFromCGRect(sSelf->_minimalLabel.frame),
              sSelf->_minimalLabel.font.pointSize,
              [sSelf->_minimalLabel.text sizeWithAttributes:@{NSFontAttributeName: sSelf->_minimalLabel.font}].width);
        {
            // 整个灵动岛窗口的层级：能看到系统为每个 element 建了哪些容器、谁有尺寸
            UIWindow *aw = mv.window;
            if (aw) {
                NSMutableString *acc = [NSMutableString string];
                void (^walk)(UIView *, NSInteger);
                __block void (^walkRef)(UIView *, NSInteger);
                walk = ^(UIView *v, NSInteger d) {
                    if (d > 3) return;
                    [acc appendFormat:@"\n%*s%@ %@ a=%.2f h=%d", (int)(d * 2), "", NSStringFromClass([v class]),
                     NSStringFromCGRect([v convertRect:v.bounds toView:aw]), v.alpha, (int)v.hidden];
                    for (UIView *c in v.subviews) walkRef(c, d + 1);
                };
                walkRef = walk;
                for (UIView *v in aw.subviews) walk(v, 0);
                ZLLog(@"[window]%@", acc);
            }
        }
        ZLLog(@"[dump] labelInWindow=%@ pillInWindow=%@ sameWindow=%d",
              NSStringFromCGRect([sSelf->_minimalLabel convertRect:sSelf->_minimalLabel.bounds toView:mv.window]),
              NSStringFromCGRect([mv convertRect:mv.bounds toView:mv.window]),
              (int)(sSelf->_minimalLabel.window == mv.window));
        // 从 minimal 一路往上打到 window，看黑底胶囊到底盖在哪一层、我们的视图在哪一层
        UIView *p = mv;
        NSInteger lvl = 0;
        while (p && lvl < 8) {
            UIWindow *w0 = (UIWindow *)([p isKindOfClass:[UIWindow class]] ? p : nil);
            NSMutableString *sib = [NSMutableString string];
            UIView *par = p.superview;
            if (par) {
                for (UIView *q in par.subviews) {
                    [sib appendFormat:@"%@%@ z=%ld | ", NSStringFromClass([q class]),
                     (q == p ? @"*" : @""), (long)[par.subviews indexOfObject:q]];
                    if (sib.length > 400) break;
                }
            }
            ZLLog(@"[tree] lv%ld %@ frame=%@ alpha=%.2f hidden=%d winFrame=%@ siblings=[%@]",
                  (long)lvl, NSStringFromClass([p class]), NSStringFromCGRect(p.frame),
                  p.alpha, (int)p.hidden,
                  w0 ? @"window" : NSStringFromCGRect([p convertRect:p.bounds toView:mv.window]), sib);
            p = par;
            lvl++;
        }
        if (mv.superview) {
            NSMutableString *sibT = [NSMutableString string];
            UIView *sp = mv.superview.superview;
            if (sp) {
                for (UIView *q in sp.subviews) {
                    [sibT appendFormat:@"%@ a=%.2f h=%d %@ | ", NSStringFromClass([q class]), q.alpha, (int)q.hidden, NSStringFromCGRect(q.frame)];
                }
            }
            ZLLog(@"[tree] providedContainers=[%@]", sibT);
        }
        ZLLog(@"[tree] leading=%@ leadingFull=%@", 
              sSelf->_leading.window ? NSStringFromCGRect([sSelf->_leading convertRect:sSelf->_leading.bounds toView:mv.window]) : @"noWindow",
              sSelf->_leadingFull.window ? NSStringFromCGRect([sSelf->_leadingFull convertRect:sSelf->_leadingFull.bounds toView:mv.window]) : @"noWindow");

        NSMutableString *subs = [NSMutableString string];
        for (UIView *v in mv.subviews) {
            [subs appendFormat:@"%@%@ %@ | ", NSStringFromClass([v class]), v.hidden ? @"(hidden)" : @"", NSStringFromCGRect(v.frame)];
        }
        ZLLog(@"[dump] minimal.subviews=%lu [%@] labelSuper=%@ labelText=%@",
              (unsigned long)mv.subviews.count, subs, NSStringFromClass([sSelf->_minimalLabel.superview class]),
              sSelf->_minimalLabel.text);
        ZLADumpViewTree(mv, 0, 4);

        // 调试截图：把岛所在窗口（含系统胶囊）渲染成 PNG，供 PC 取回肉眼验收
        UIWindow *w = mv.window;
        if (w) {
            UIGraphicsBeginImageContextWithOptions(w.bounds.size, NO, 1.0);
            [w drawViewHierarchyInRect:w.bounds afterScreenUpdates:YES];
            UIImage *shot = UIGraphicsGetImageFromCurrentImageContext();
            UIGraphicsEndImageContext();
            if (shot) {
                NSData *png = UIImagePNGRepresentation(shot);
                [png writeToFile:@"/var/mobile/zhen-shot.png" atomically:YES];
                ZLLog(@"[shot] 已保存 %lu 字节", (unsigned long)png.length);
            }
            UIGraphicsBeginImageContextWithOptions(w.bounds.size, NO, 1.0);
            [w.layer renderInContext:UIGraphicsGetCurrentContext()];
            UIImage *shot2 = UIGraphicsGetImageFromCurrentImageContext();
            UIGraphicsEndImageContext();
            if (shot2) {
                [UIImagePNGRepresentation(shot2) writeToFile:@"/var/mobile/zhen-shot-model.png" atomically:YES];
                ZLLog(@"[shot] 模型层已保存");
            }
        }
    });
}

// 1.9.111：参考图里灵动岛外面有一圈白色光圈。系统岛本身不提供这个效果，
// 这里在岛的外接矩形上叠一个只画边框+外发光的透明 view，不挡点击。
- (void)zlUpdateGlowRing
{
    if (!_trailing || _trailing.hidden || !_trailing.window) {
        _glowRing.hidden = YES;
        return;
    }
    UIWindow *win = _trailing.window;
    CGRect tr = [_trailing convertRect:_trailing.bounds toView:win];
    CGFloat sw = [UIScreen mainScreen].bounds.size.width;
    // 参考图的光圈是贴着岛内沿的一圈灰白描边（约 4pt），不是外面的大光晕
    CGRect r = CGRectMake((sw - 407.34) / 2.0 + 1.5, tr.origin.y + 1.5, 407.34 - 3.0, 84.0 - 3.0);
    if (r.origin.y < 0.0 || r.origin.y > 40.0) r.origin.y = 12.83;

    if (!_glowRing) {
        _glowRing = [[UIView alloc] initWithFrame:r];
        _glowRing.userInteractionEnabled = NO;
        _glowRing.backgroundColor = [UIColor clearColor];
        _glowRing.layer.borderWidth = 4.0;
        _glowRing.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.24].CGColor;
        _glowRing.layer.shadowColor = [UIColor colorWithWhite:1.0 alpha:1.0].CGColor;
        _glowRing.layer.shadowOpacity = 0.18;
        _glowRing.layer.shadowRadius = 4.0;
        _glowRing.layer.shadowOffset = CGSizeZero;
    }
    if (_glowRing.superview != win) [win addSubview:_glowRing];
    _glowRing.hidden = NO;
    _glowRing.frame = r;
    _glowRing.layer.cornerRadius = CGRectGetHeight(r) / 2.0;
    _glowRing.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:_glowRing.bounds
                                                           cornerRadius:_glowRing.layer.cornerRadius].CGPath;
    [win bringSubviewToFront:_glowRing];
}

// 1.9.107：删除 1.9.104 的 zlFixCardX。实测系统把 trailing 摆在「传感器右侧」，
// 真机窗口 x=113.3（胶囊左边 11.3 + 传感器 102），而 convertRect 只返回 11.3，
// 修正后反而把文字推到屏幕 x=168。现在直接用 slotX 算 lx=-47.33，文字正好落在 x=66。
- (void)zlApplyRowLayout
{
    if (!_trailing) return;
    NSInteger zstyle = ZLStyleFlag();
    BOOL card = (_element && _element.layoutMode >= 2 && zstyle == 0);
    CGFloat sw = [UIScreen mainScreen].bounds.size.width;
    CGFloat cw = self.cardWidth > 1.0 ? self.cardWidth : (sw - 46.0);
    if (card) {
        // 1.9.62：两行文字改用「本来就一定能显示」的 _textLabel 承载。
        // 系统给 trailing 的容器在展开态就是整条胶囊，直接铺满它，不再反推窗口坐标。
        if ([_trailing isKindOfClass:[ZLTrailingView class]])
            ((ZLTrailingView *)_trailing).cardMode = NO;
        _trailing.clipsToBounds = YES;

        NSString *up = self.cardAppText.length ? self.cardAppText : (_cardTitle.text ?: @"");
        NSString *dn = self.cardBodyText.length ? self.cardBodyText : (_cardBody.text ?: @"");

        // 1.9.90：回到 trailing 承载三段式。标签铺满整个 trailing，左边距改用段落缩进做，
        // 这样即使系统再排一次子视图，文字也钉在左边、不会跑回中间。
        // 2.0.0：菜单参数（默认值 = 旧版硬编码）
        CGFloat vspace = ZLParamFloat(@"verticalspace", 84.0);
        if (vspace < 50.0) vspace = 50.0;
        if (vspace > 140.0) vspace = 140.0;
        CGFloat hz = ZLParamFloat(@"hzspace", 66.0);
        if (hz < 12.0) hz = 12.0;
        if (hz > 120.0) hz = 120.0;
        CGFloat tfont = ZLParamFloat(@"titlefont", 15.0);
        CGFloat mfont = ZLParamFloat(@"msgfont", 12.5);
        NSInteger tlines = ZLParamInt(@"titlelines", 1);
        NSInteger mlines = ZLParamInt(@"msglines", 3);
        if (tlines < 1) tlines = 1;
        if (mlines < 1) mlines = 1;

        CGRect tb2 = CGRectMake(0, 0, MAX(cw, 124.0), vspace);
        _trailing.frame = tb2;
        if ([_trailing isKindOfClass:[ZLTrailingView class]])
            ((ZLTrailingView *)_trailing).contentSize = tb2.size;
        _trailing.hidden = NO;
        _trailing.clipsToBounds = NO;
        // 1.9.109：实测系统把 trailing 摆在「胶囊左边 + 传感器 125.3 + 约 8.7」= 145.3，
        // 不是 1.9.101 假设的 102。按 134 反推，文字才能落在屏幕 x=66。
        CGFloat islandLeft = (sw - 407.34) / 2.0;
        CGFloat slotX = islandLeft + 134.0;
        CGFloat lx93 = hz - slotX;
        if (lx93 > hz) lx93 = hz;
        if (lx93 < -400.0) lx93 = -400.0;
        [_trailing setNeedsLayout];

        _textLabel.hidden = YES;
        _textLabel.attributedText = nil;
        _textLabel.text = nil;
        _cardTitle.hidden = YES;
        _cardTitle.text = nil;
        _cardRight.hidden = YES;

        CGFloat lbw = MAX(sw - hz - 13.0 - 12.0, 200.0);
        CGFloat bw101 = MIN(lbw, sw - hz - 28.0);
        UIFont *metaFont = [UIFont systemFontOfSize:11.0 weight:UIFontWeightRegular];
        CGFloat appW = self.cardAppName.length
            ? ceil([self.cardAppName sizeWithAttributes:@{ NSFontAttributeName: metaFont }].width)
            : 0.0;
        // 1.9.108：右上角 App 名必须留在标签宽度内，否则整行超宽会被 UILabel 截掉，
        // 只剩圆角边上一点点残字。预留 10pt 右边距。
        CGFloat tabX = MAX(bw101 - appW - 10.0, 120.0);
        CGFloat indent = 0.0;
        NSMutableParagraphStyle *psMeta = [[NSMutableParagraphStyle alloc] init];
        psMeta.minimumLineHeight = 14.0;
        psMeta.maximumLineHeight = 14.0;
        psMeta.lineBreakMode = NSLineBreakByTruncatingTail;
        psMeta.alignment = NSTextAlignmentLeft;
        psMeta.firstLineHeadIndent = indent;
        psMeta.headIndent = indent;
        psMeta.tailIndent = 0.0;
        psMeta.tabStops = @[[[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentRight
                                                            location:tabX
                                                             options:@{}]];
        NSMutableParagraphStyle *psTitle = [[NSMutableParagraphStyle alloc] init];
        psTitle.minimumLineHeight = tfont + 3.0;
        psTitle.maximumLineHeight = tfont + 3.0;
        psTitle.lineBreakMode = NSLineBreakByTruncatingTail;
        psTitle.alignment = NSTextAlignmentLeft;
        psTitle.firstLineHeadIndent = indent;
        psTitle.headIndent = indent;
        psTitle.tailIndent = 0.0;
        NSMutableParagraphStyle *psBody = [[NSMutableParagraphStyle alloc] init];
        psBody.minimumLineHeight = mfont + 2.5;
        psBody.maximumLineHeight = mfont + 2.5;
        psBody.lineBreakMode = NSLineBreakByTruncatingTail;
        psBody.alignment = NSTextAlignmentLeft;
        psBody.firstLineHeadIndent = indent;
        psBody.headIndent = indent;
        psBody.tailIndent = 0.0;

        NSString *meta = self.cardAppName.length
            ? [NSString stringWithFormat:@"现在\t%@", self.cardAppName]
            : @"现在";
        NSMutableAttributedString *cas = [[NSMutableAttributedString alloc] init];
        [cas appendAttributedString:[[NSAttributedString alloc]
            initWithString:[meta stringByAppendingString:@"\n"]
                attributes:@{ NSFontAttributeName: metaFont,
                              NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0 alpha:0.55],
                              NSParagraphStyleAttributeName: psMeta }]];
        if (up.length) {
            [cas appendAttributedString:[[NSAttributedString alloc]
                initWithString:[up stringByAppendingString:@"\n"]
                    attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:tfont weight:UIFontWeightSemibold],
                                  NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0 alpha:0.95],
                                  NSParagraphStyleAttributeName: psTitle }]];
        }
        if (dn.length) {
            [cas appendAttributedString:[[NSAttributedString alloc]
                initWithString:dn
                    attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:mfont weight:UIFontWeightRegular],
                                  NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0 alpha:0.72],
                                  NSParagraphStyleAttributeName: psBody }]];
        }

        _secondary.hidden = YES;
        if (_secCard) _secCard.hidden = YES;
        _cardBody.hidden = NO;
        _cardBody.numberOfLines = (NSInteger)(1 + tlines + mlines);
        _cardBody.lineBreakMode = NSLineBreakByTruncatingTail;
        _cardBody.textAlignment = NSTextAlignmentLeft;
        _cardBody.attributedText = cas;
        // 1.9.103：UILabel 在固定高度里垂直居中会显得偏下；按内容真实高度算 frame，
        // 整块文字在 84pt 高的胶囊里垂直居中。
        CGRect br101 = [cas boundingRectWithSize:CGSizeMake(bw101, 200.0)
                                         options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
                                         context:nil];
        CGFloat bh101 = ceil(CGRectGetHeight(br101)) + 2.0;
        CGFloat by101 = MAX(4.0, (vspace - bh101) / 2.0);
        _cardBody.frame = CGRectMake(lx93, by101, bw101, bh101);
        ZLLog(@"[cardwin] trailing=%@ bodyFrame=%@ meta=%@ 上行=%@ 下行=%@",
              NSStringFromCGRect(tb2), NSStringFromCGRect(_cardBody.frame), meta, up, dn);
        [self zlUpdateGlowRing];
        __weak typeof(self) wGlow = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(wGlow) sGlow = wGlow;
            [sGlow zlUpdateGlowRing];
        });
    } else {
        _glowRing.hidden = YES;
        _cardTitle.hidden = YES;
        _cardBody.hidden = YES;
        _cardRight.hidden = YES;
        _secCard.hidden = YES;
        // 迷你样式：连一行正文也不显示，只留左侧图标
        _textLabel.hidden = (zstyle == 2);
        if ([_trailing isKindOfClass:[ZLTrailingView class]])
            ((ZLTrailingView *)_trailing).cardMode = NO;
        _trailing.clipsToBounds = YES;
    }
}

// 1.9.43：两行富文本（上行 16pt 半粗，下行 15pt 常规，行距 6）
- (void)zlSetCardText:(NSString *)row1 body:(NSString *)row2
{
    if (!_cardBody) return;
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.lineSpacing = 6.0;
    ps.lineBreakMode = NSLineBreakByTruncatingTail;
    NSMutableAttributedString *as = [[NSMutableAttributedString alloc] init];
    if (row1.length) {
        [as appendAttributedString:[[NSAttributedString alloc]
            initWithString:[row1 stringByAppendingString:@"\n"]
                attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold],
                              NSForegroundColorAttributeName: [UIColor whiteColor],
                              NSParagraphStyleAttributeName: ps }]];
    }
    if (row2.length) {
        [as appendAttributedString:[[NSAttributedString alloc]
            initWithString:row2
                attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:15.0 weight:UIFontWeightRegular],
                              NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0 alpha:0.96],
                              NSParagraphStyleAttributeName: ps }]];
    }
    _cardBody.attributedText = as;
    _cardBody.numberOfLines = 2;
    _cardBody.textAlignment = NSTextAlignmentLeft;
    ZLLog(@"[card3] 富文本上行=%@ 下行=%@ len=%lu", row1, row2, (unsigned long)as.length);
}

- (void)dismissNow
{
    [self zlDismiss];
}

- (void)zlDismiss
{
    ZLLog(@"[aperture] 自动收起");
    _glowRing.hidden = YES;
    // 1.9.47：卡片两行也必须清掉，否则收成小胶囊后字会溢在外面
    if ([_trailing isKindOfClass:[ZLTrailingView class]]) {
        ZLTrailingView *tv = (ZLTrailingView *)_trailing;
        tv.cardMode = NO;
        tv.cardTitleLbl.text = nil;
        tv.cardBodyLbl.text = nil;
        tv.cardTitleLbl.hidden = YES;
        tv.cardBodyLbl.hidden = YES;
        [tv setNeedsLayout];
    }
    _cardTitle.text = nil;
    _cardBody.text = nil;
    _cardBody.attributedText = nil;
    _cardBodyText = nil;
    _textLabel.text = nil;
    _textLabel.hidden = YES;
    _leadingText.text = @"";
    _minimalLabel.text = @"";
    _minimalTextImg.image = nil;
    _minimalIcon.image = nil;
    [_leading setIcon:nil];
    [_element setAlerting:NO];
    for (id as in @[gZLAlertAssertion ?: [NSNull null], gZLHoldAssertion ?: [NSNull null]]) {
        if (as == [NSNull null]) continue;
        SEL inv = NSSelectorFromString(@"invalidate");
        if ([as respondsToSelector:inv]) { @try { ((void (*)(id, SEL))objc_msgSend)(as, inv); } @catch (__unused NSException *e) {} }
    }
    gZLAlertAssertion = nil;
    gZLHoldAssertion = nil;
    id host = _element.elementHost;
    // 1.9.36：不再发 negative response —— 发了以后系统会把该 element 标记为"已被拒绝"，
    // 第二次通知就不再展开（这正是"只有第一次能上岛"的原因）
    SEL upd = NSSelectorFromString(@"setElementNeedsUpdate");
    if (host && [host respondsToSelector:upd]) {
        ((void (*)(id, SEL))objc_msgSend)(host, upd);
    }

    // 1.9.49：用系统真实 API SAUISystemApertureManager._removeElementViewController: 摘掉我们的 element
    if (_manager) {
        @try {
            SEL selReg = NSSelectorFromString(@"registeredElements");
            SEL selRm  = NSSelectorFromString(@"_removeElementViewController:");
            NSArray *list = nil;
            if ([_manager respondsToSelector:selReg]) {
                list = ((id(*)(id,SEL))objc_msgSend)(_manager, selReg);
            }
            ZLLog(@"[rm] registeredElements=%lu rmSel=%d", (unsigned long)list.count,
                  (int)[_manager respondsToSelector:selRm]);
            id target = nil;
            // 优先：在 manager 的 ivar 里找容器 VC，其 elementViewProvider 就是我们
            unsigned int ivc = 0;
            Ivar *ivs = class_copyIvarList([_manager class], &ivc);
            for (unsigned int i = 0; i < ivc && !target; i++) {
                const char *nm = ivar_getName(ivs[i]);
                const char *tp = ivar_getTypeEncoding(ivs[i]);
                if (!tp || tp[0] != '@') continue;
                id v = nil;
                @try { v = object_getIvar(_manager, ivs[i]); } @catch (__unused NSException *e) {}
                if (!v) continue;
                NSArray *arr = [v isKindOfClass:[NSArray class]] ? v : ([v isKindOfClass:[NSDictionary class]] ? [v allValues] : nil);
                if (!arr) continue;
                for (id o in arr) {
                    id pv = nil;
                    @try { pv = [o valueForKey:@"elementViewProvider"]; } @catch (__unused NSException *e) {}
                    if (pv == _element) {
                        target = o;
                        ZLLog(@"[rm] 找到容器 ivar=%s cls=%@", nm, NSStringFromClass([o class]));
                        break;
                    }
                }
            }
            free(ivs);
            if (!target) target = _element;   // 兜底：直接传我们自己（已实现 elementViewProvider）
            SEL selRm2 = NSSelectorFromString(@"_removeElementViewController:");
            if ([_manager respondsToSelector:selRm2]) {
                @try {
                    ((void(*)(id,SEL,id))objc_msgSend)(_manager, selRm2, target);
                    _registered = NO;
                    ZLLog(@"[rm] 已摘除 %@，岛交还系统", NSStringFromClass([target class]));
                } @catch (NSException *e) {
                    ZLLog(@"[rm] 摘除异常2 %@", e.reason);
                }
            }
        } @catch (NSException *e) {
            ZLLog(@"[rm] 摘除异常 %@", e.reason);
        }
    }

    // 1.9.45：收起后把我们这个 element 从系统岛摘掉，岛交还系统自己（居中、无残留胶囊），
    // 否则会留下一个空的小胶囊，甚至和电量提示并排挤在一边。
    if (_element && _manager) {
        SEL unreg = NSSelectorFromString(@"unregisterElement:");
        id lhTry = [_element layoutHost];
        {
        static BOOL probeOnce = NO;
        if (!probeOnce && _manager) {
            probeOnce = YES;
            unsigned int cnt = 0;
            Method *ms = class_copyMethodList([_manager class], &cnt);
            NSMutableString *acc = [NSMutableString string];
            for (unsigned int i = 0; i < cnt; i++) {
                NSString *nm = NSStringFromSelector(method_getName(ms[i]));
                if (([nm rangeOfString:@"lement"].location != NSNotFound) &&
                    ([nm rangeOfString:@"dd"].location != NSNotFound || [nm rangeOfString:@"emov"].location != NSNotFound ||
                     [nm rangeOfString:@"nreg"].location != NSNotFound || [nm rangeOfString:@"egist"].location != NSNotFound)) {
                    [acc appendFormat:@" %@", nm];
                }
            }
            free(ms);
            ZLLog(@"[probe2] manager=%@ elementAPIs:%@", NSStringFromClass([_manager class]), acc);
        }
    }
    ZLLog(@"[dismiss] unreg 支持情况 manager=%d layoutHost=%d registered=%d",
              (int)[_manager respondsToSelector:unreg],
              (int)(lhTry && [lhTry respondsToSelector:unreg]),
              (int)_registered);
        if ([_manager respondsToSelector:unreg]) {
            @try {
                ((void (*)(id, SEL, id))objc_msgSend)(_manager, unreg, _element);
                _registered = NO;
                ZLLog(@"[dismiss] element 已从系统岛注销，岛交还系统");
            } @catch (NSException *e) {
                ZLLog(@"[dismiss] 注销异常 %@", e.reason);
            }
        }
    }
    SEL vis = NSSelectorFromString(@"setShouldBeVisible:");
    if (_element && [_element respondsToSelector:vis]) {
        @try { ((void (*)(id, SEL, BOOL))objc_msgSend)(_element, vis, NO); } @catch (__unused NSException *e) {}
    }

    // 1.9.52：把宽度模型和所有内容视图彻底归零/隐藏，否则胶囊会按旧文字宽度撑开、并残留一个 384 宽的展开视图
    gZLTextNeedW = 0;
    gZLIconNeedW = 0;
    _trailing.hidden = YES;
    _textLabel.hidden = YES;
    if ([_trailing isKindOfClass:[ZLTrailingView class]]) {
        ZLTrailingView *tv2 = (ZLTrailingView *)_trailing;
        tv2.hidden = YES;
        tv2.cardMode = NO;
        tv2.cardTitleLbl.text = nil;
        tv2.cardBodyLbl.text = nil;
        [tv2 setNeedsLayout];
    }
    _leading.hidden = YES;
    _minimalLabel.text = @"";
    _minimalTextImg.image = nil;
    _minimalIcon.hidden = YES;
    [_minimal setNeedsLayout];

    // 1.9.40：主动把偏好布局模式降回 1，让系统把大胶囊收回去（否则一直在展开态赖着）
    if (_element) {
        _element.preferredLayoutMode = 0;
        id lh0 = [_element layoutHost];
        SEL iv0 = NSSelectorFromString(@"preferredLayoutModeDidInvalidateForLayoutSpecifier:");
        SEL iv1 = NSSelectorFromString(@"preferredEdgeOutsetsDidInvalidateForLayoutSpecifier:");
        if (lh0 && [lh0 respondsToSelector:iv0]) { @try { ((void (*)(id, SEL, id))objc_msgSend)(lh0, iv0, _element); } @catch (__unused NSException *e) {} }
        if (lh0 && [lh0 respondsToSelector:iv1]) { @try { ((void (*)(id, SEL, id))objc_msgSend)(lh0, iv1, _element); } @catch (__unused NSException *e) {} }
        ZLLog(@"[dismiss] 已请求回落紧凑态");
    }

    // 1.9.48：清完内容后强制宿主重排，否则胶囊宽度会停在旧值（残留一个空的大胶囊）
    {
        SEL host = NSSelectorFromString(@"systemApertureManagerRequestsHostNeedsLayout");
        NSMutableArray *cands = [NSMutableArray array];
        if (_manager) [cands addObject:_manager];
        if (_element.elementHost) [cands addObject:_element.elementHost];
        id lhx = [_element layoutHost];
        if (lhx) [cands addObject:lhx];
        BOOL done = NO;
        for (id c in cands) {
            if ([c respondsToSelector:host]) {
                @try { ((void(*)(id,SEL))objc_msgSend)(c, host); done = YES; }
                @catch (__unused NSException *e) {}
            }
        }
        // 逐级往上找能重排的宿主
        if (!done) {
            id v = [_element isKindOfClass:[NSObject class]] ? lhx : nil;
            for (int i = 0; i < 6 && v && !done; i++) {
                if ([v respondsToSelector:host]) {
                    @try { ((void(*)(id,SEL))objc_msgSend)(v, host); done = YES; }
                    @catch (__unused NSException *e) {}
                }
                v = [v isKindOfClass:[UIView class]] ? [(UIView *)v superview] : [v valueForKey:@"view"];
            }
        }
        if (!done) {
            NSMutableArray *q = [NSMutableArray array];
            for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
                if (![sc isKindOfClass:[UIWindowScene class]]) continue;
                for (UIWindow *w in ((UIWindowScene *)sc).windows) {
                    if (w.rootViewController) [q addObject:w.rootViewController];
                }
            }
            for (NSUInteger i = 0; i < q.count && i < 60; i++) {
                UIViewController *c = q[i];
                if ([NSStringFromClass([c class]) rangeOfString:@"SystemApertureViewController"].location != NSNotFound) {
                    if ([c respondsToSelector:host]) {
                        @try { ((void(*)(id,SEL))objc_msgSend)(c, host); done = YES; ZLLog(@"[dismiss] 用 %@ 重排", NSStringFromClass([c class])); }
                        @catch (__unused NSException *e) {}
                    }
                    if (done) break;
                }
                for (UIViewController *ch in c.childViewControllers) [q addObject:ch];
                if (c.presentedViewController) [q addObject:c.presentedViewController];
            }
        }
        ZLLog(@"[dismiss] 强制宿主重排 done=%d manager=%@", (int)done, NSStringFromClass([_manager class]));
    }

    // 收起 1.5 秒后再拍一张，确认岛是真的消失了
    __weak typeof(self) wSelf3 = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(wSelf3) s3 = wSelf3;
        UIWindow *w = s3->_leading.window ?: s3->_minimal.window;
        if (!w) return;
        UIGraphicsBeginImageContextWithOptions(w.bounds.size, NO, 1.0);
        [w drawViewHierarchyInRect:w.bounds afterScreenUpdates:YES];
        UIImage *shot = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        if (shot) {
            [UIImagePNGRepresentation(shot) writeToFile:@"/var/mobile/zhen-shot-after.png" atomically:YES];
            ZLLog(@"[shot] 收起后截图已保存");
        }
    });
}

- (void)zlScheduleDismiss
{
    static NSTimer *sDismissTimer = nil;
    [sDismissTimer invalidate];
    double stay = 4.0;
    NSNumber *n = [[NSUserDefaults standardUserDefaults] objectForKey:@"stayDuration"];
    if ([n isKindOfClass:[NSNumber class]]) {
        double v = n.doubleValue;
        if (v > 300.0) v /= 1000.0;
        if (v >= 1.0 && v <= 15.0) stay = v;
    }
    __weak typeof(self) wSelf = self;
    sDismissTimer = [NSTimer scheduledTimerWithTimeInterval:stay repeats:NO block:^(NSTimer *t) {
        __strong typeof(wSelf) sSelf = wSelf;
        [sSelf zlDismiss];
    }];
    ZLLog(@"[aperture] %.1f 秒后自动收起", stay);
}

- (void)zlKeepLayoutFor:(NSTimeInterval)seconds
{
    static NSTimer *sTimer = nil;
    [sTimer invalidate];
    __weak typeof(self) wSelf = self;
    __block NSInteger left = (NSInteger)(seconds / 0.08);
    sTimer = [NSTimer scheduledTimerWithTimeInterval:0.08 repeats:YES block:^(NSTimer *t) {
        __strong typeof(wSelf) sSelf = wSelf;
        if (!sSelf || left-- <= 0) {
            [t invalidate];
            return;
        }
        [sSelf zlLayoutMinimal];
    }];
}

- (void)zlLayoutLeadingText
{
    if (!_leading || !_leadingText) return;
    UIView *pill = _leading;
    NSInteger guard = 0;
    while (pill && CGRectGetWidth(pill.bounds) < 200.0 && guard++ < 8) pill = pill.superview;
    if (!pill) return;
    CGFloat W = CGRectGetWidth(pill.bounds);
    if (W < 60.0) return;

    // leading 在胶囊坐标系里的 x
    CGFloat leadX = -[_leading convertPoint:CGPointZero fromView:pill].x;
    CGFloat sensorRight = (W + 125.33) / 2.0;      // 传感器右缘
    CGFloat textX = sensorRight + 6.0;             // 文字起点（胶囊坐标）
    CGFloat avail = MAX(24.0, W - textX - 12.0);   // 右侧真正能放字的宽度

    CGFloat need = _leadingText.frame.size.width;  // 13pt 下的自然宽度
    CGFloat size = 13.0;
    CGFloat tw = need;
    if (need > avail && need > 0.0) {
        size = MAX(9.5, 13.0 * (avail / need));
        tw = MIN(need, avail);
    }
    _leadingText.font = [UIFont systemFontOfSize:size weight:UIFontWeightSemibold];
    CGRect want = CGRectMake(textX - leadX, 0, tw, 26);
    if (!CGRectEqualToRect(_leadingText.frame, want)) {
        _leadingText.frame = want;
        ZLLog(@"[leading] 文字 x=%.1f 宽=%.1f 字号=%.1f 可用=%.1f 胶囊宽=%.1f", want.origin.x, tw, size, avail, W);
    }
}

- (void)zlLayoutMinimal
{
    ZLFittingView *mv = _minimal;
    if (!mv) return;

    // 关键：内容条固定 22pt 高，并整体垂直居中放进系统给的容器。
    // 1.9.2 把视图撑成容器满高（36.67）后，系统再做一次自身布局，文字被顶到胶囊下沿外面被切掉。
    CGFloat rowH = 22.0;
    UIView *host = mv.superview;
    CGFloat hostW = host ? host.bounds.size.width : mv.bounds.size.width;
    CGFloat hostH = host ? host.bounds.size.height : rowH;
    if (hostW < 20.0) hostW = 195.0;
    if (hostH < rowH) hostH = rowH;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [CATransaction setAnimationDuration:0];

    // 系统在紧凑态会把 minimal 的父层 alpha 设成 0（只给图标留位），
    // 我们这里强行拉回 1，配合"持续重排"保证文字一直可见。
    if (host && host.alpha < 0.99) {
        host.alpha = 1.0;
        ZLLog(@"[aperture] 父层 alpha %.2f -> 1.0 (%@)", host.alpha, NSStringFromClass([host class]));
    }
    if (mv.alpha < 0.99) mv.alpha = 1.0;

    CGFloat y = (hostH - rowH) / 2.0;
    CGRect want = CGRectMake(0, y, hostW, rowH);
    if (!CGRectEqualToRect(mv.frame, want)) mv.frame = want;

    CGFloat w = hostW;
    CGFloat iconW = 18.0;
    CGFloat gap = 5.0;
    CGFloat textW = (self.minimalTextW > 1.0) ? self.minimalTextW : 120.0;
    CGFloat rowW = iconW + gap + textW;
    if (rowW > w - 8.0) rowW = w - 8.0;

    CGFloat x = (w - rowW) / 2.0;
    if (x < 2.0) x = 2.0;

    _minimal.hidden = YES;
    _minimal.alpha = 0.0;
    _minimalLabel.hidden = YES;
    _minimalLabel.text = @"";
    _minimalTextImg.hidden = YES;
    _minimalTextImg.image = nil;
    _minimalIcon.hidden = YES;

    BOOL hasIcon = (_minimalIcon.image != nil);
    iconW = hasIcon ? 18.0 : 0.0;
    CGFloat needText = (self.minimalTextW > 1.0) ? self.minimalTextW : 120.0;
    CGFloat limit = w - 12.0 - iconW - gap;      // 容器内可用文字宽（左右各留 6pt）
    if (limit < 20.0) limit = 20.0;
    CGFloat labelW = MIN(needText, limit);
    // 容器实在不够宽时缩小字号，保证一句完整显示，不出现省略号
    CGFloat scale = (needText > 1.0) ? MIN(1.0, labelW / needText) : 1.0;
    CGFloat baseSize = 11.0;
    _minimalLabel.font = [UIFont systemFontOfSize:baseSize * MAX(0.7, scale) weight:UIFontWeightMedium];
    _minimalLabel.minimumScaleFactor = 0.7;
    _minimalLabel.adjustsFontSizeToFitWidth = YES;
    _minimalLabel.lineBreakMode = NSLineBreakByClipping;

    rowW = iconW + gap + labelW;
    x = (w - rowW) / 2.0;
    if (x < 2.0) x = 2.0;

    _minimalIcon.frame = CGRectMake(x, (rowH - iconW) / 2.0, iconW, iconW);
    _minimalLabel.frame = CGRectMake(x + iconW + gap, 0, labelW, rowH);
    _minimalTextImg.frame = _minimalLabel.frame;
    if (_minimalLabel.text.length) {
        CGFloat fontSize = _minimalLabel.font.pointSize;
        if (!_minimalTextImg.image) {
            UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
            fmt.scale = [UIScreen mainScreen].scale;
            UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(MAX(1.0, labelW), rowH) format:fmt];
            _minimalTextImg.image = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
                NSMutableParagraphStyle *ps = [NSMutableParagraphStyle defaultParagraphStyle].mutableCopy;
                ps.lineBreakMode = NSLineBreakByClipping;
                ps.alignment = NSTextAlignmentLeft;
                NSDictionary *a = @{ NSFontAttributeName: [UIFont systemFontOfSize:fontSize weight:UIFontWeightMedium],
                                     NSForegroundColorAttributeName: [UIColor whiteColor],
                                     NSParagraphStyleAttributeName: ps };
                [self.minimalLabel.text drawInRect:CGRectMake(0, (rowH - fontSize * 1.32) / 2.0, labelW, fontSize * 1.32)
                                    withAttributes:a];
            }];
        }
    }

    [CATransaction commit];

    [self zlLayoutLeadingText];

    ZLLog(@"[aperture] minimal 布局 容器={%.1f,%.1f} 行=%.1f,%.1fx%.1f x=%.1f 文字宽=%.1f 需要宽=%.1f 图标=%d 字号=%.1f",
          hostW, hostH, y, w, rowH, x, labelW, gZLTextNeedW, (int)hasIcon, _minimalLabel.font.pointSize);
}

- (void)zlRepopWithIcon:(UIImage *)icon app:(NSString *)app title:(NSString *)title body:(NSString *)body wait:(NSInteger)left
{
    BOOL stillOpen = (_element && _element.layoutMode >= 2);
    if (stillOpen && left > 0) {
        __weak typeof(self) wRepop = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            __strong typeof(wRepop) sRepop = wRepop;
            if (sRepop) [sRepop zlRepopWithIcon:icon app:app title:title body:body wait:left - 1];
        });
        return;
    }
    ZLLog(@"[swap] 胶囊已收回（layoutMode=%ld），现在重新弹出新通知",
          (long)(_element ? _element.layoutMode : -1));
    gZLSwapping = NO;
    ZLSetBypass();
    [self updateWithIcon:icon app:app title:title body:body];
}

- (void)updateWithIcon:(UIImage *)icon
                   app:(NSString *)app
                 title:(NSString *)title
                  body:(NSString *)body
{
    if (!_installed) return;
    // 1.9.102：原生模式下不再自绘任何内容，通知由系统原生灵动岛负责
    if (![ZLPrefs shared].customIsland) {
        ZLLog(@"[native] customIsland=NO，跳过我方元素 app=%@", app);
        return;
    }

    // 1.9.98：任何 App 在前台时不弹岛（系统不调用 delegate，这里自己判前台）
    // 1.9.101：改用主屏/锁屏可见性反推，避免依赖拿不到的 frontmostApplication。
    if ([ZLPrefs shared].hideInApps && ZLFrontmostIsApp()) {
        ZLLog(@"[suppress] 前台有 App，跳过弹岛 app=%@ title=%@", app, title);
        return;
    }

    ZLSetLastIcon(icon);

    // 1.9.86：来第二条时，先把上一条整条收回胶囊，等它真的收完了，再作为一条新通知重新弹出
    {
        BOOL visible = (_element && _element.layoutMode >= 2) || !_trailing.hidden ||
                       (_textLabel.text.length && !_textLabel.hidden) || self.cardBodyText.length ||
                       (_secCard && !_secCard.hidden && _secCard.text.length);
        if (visible && !gZLSwapping) {
            gZLSwapping = YES;
            ZLLog(@"[swap] 上一条整条收回胶囊，收完再弹新的");
            _textLabel.text = nil;
            _textLabel.hidden = YES;
            _cardTitle.text = nil;
            _cardBody.text = nil;
            self.cardAppText = nil;
            self.cardBodyText = nil;
            if ([_trailing isKindOfClass:[ZLTrailingView class]]) {
                ZLTrailingView *tvS = (ZLTrailingView *)_trailing;
                tvS.cardMode = NO;
                tvS.cardTitleLbl.text = nil;
                tvS.cardBodyLbl.text = nil;
                [tvS setNeedsLayout];
            }
            _trailing.hidden = YES;
            _glowRing.hidden = YES;
            _secCard.hidden = YES;
            _secCard.text = nil;
            _secondary.hidden = YES;
            if (_element) {
                _element.preferredLayoutMode = 1;
                id lhS = [_element layoutHost];
                SEL ia = NSSelectorFromString(@"preferredLayoutModeDidInvalidateForLayoutSpecifier:");
                SEL ib = NSSelectorFromString(@"preferredEdgeOutsetsDidInvalidateForLayoutSpecifier:");
                if (lhS && [lhS respondsToSelector:ia]) {
                    IMP i1 = [lhS methodForSelector:ia];
                    if (i1) ((void(*)(id,SEL,id))i1)(lhS, ia, _element);
                }
                if (lhS && [lhS respondsToSelector:ib]) {
                    IMP i2 = [lhS methodForSelector:ib];
                    if (i2) ((void(*)(id,SEL,id))i2)(lhS, ib, _element);
                }
            }
            __weak typeof(self) wSw = self;
            // 0.3 秒后确认：还停在展开态就再等 0.2 秒，收完立刻重弹，尽量不拖节奏
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                __strong typeof(wSw) sSw = wSw;
                if (sSw) [sSw zlRepopWithIcon:icon app:app title:title body:body wait:1];
            });
            return;
        }
    }

    // 去重：同一条通知会被 _willPost/_didPost/postNotificationRequest 各喂一次，
    // 只合并「0.6 秒内完全相同的同一条」，超过这个窗口一律重新写一遍，
    // 否则重装/respring 后内容一样就直接跳过，界面永远停在旧布局上。
    static NSString *sLastKey = nil;
    static CFAbsoluteTime sLastTime = 0;
    NSString *key = [NSString stringWithFormat:@"%@|%@|%@|%.0fx%.0f",
                     title ?: @"", body ?: @"", app ?: @"", icon.size.width, icon.size.height];
    CFAbsoluteTime nowT = CFAbsoluteTimeGetCurrent();
    if (gZLBypass) {
        gZLBypass = NO;
        sLastKey = nil;
        ZLLog(@"[swap] 绕过去重，重新写入新内容");
    }
    if ([key isEqualToString:sLastKey] && (nowT - sLastTime) < 0.6) {
        ZLLog(@"update 去重跳过（0.6s 内同一条）");
        return;
    }
    sLastKey = [key copy];
    sLastTime = nowT;

    // 1.9.45：上次收起时注销过，这次来了新通知要重新挂回去
    // 1.9.51：一次性把 manager / aperture VC 上所有和 element 相关的方法打出来，找真正的注销入口
    static BOOL sProbed3 = NO;
    if (!sProbed3 && _manager) {
        sProbed3 = YES;
        unsigned int c1 = 0;
        Method *m1 = class_copyMethodList([_manager class], &c1);
        NSMutableString *a1 = [NSMutableString string];
        for (unsigned int i = 0; i < c1; i++) {
            NSString *nm = NSStringFromSelector(method_getName(m1[i]));
            if ([nm rangeOfString:@"lement"].location != NSNotFound) [a1 appendFormat:@" %@", nm];
        }
        free(m1);
        ZLLog(@"[probe3] %@ ALL: %@", NSStringFromClass([_manager class]), a1);
        ZLLog(@"[probe3] ivars of manager:");
        unsigned int ivc = 0;
        Ivar *ivs = class_copyIvarList([_manager class], &ivc);
        for (unsigned int i = 0; i < ivc; i++) {
            ZLLog(@"[probe3]   ivar %s : %s", ivar_getName(ivs[i]), ivar_getTypeEncoding(ivs[i]));
        }
        free(ivs);
    }

    if (!_registered && _element && _manager) {
        SEL reg2 = NSSelectorFromString(@"registerElement:");
        if ([_manager respondsToSelector:reg2]) {
            @try {
                ((void (*)(id, SEL, id))objc_msgSend)(_manager, reg2, _element);
                _registered = YES;
                ZLLog(@"[re-register] element 重新挂回系统岛");
            } @catch (NSException *e) {
                ZLLog(@"[re-register] 异常 %@", e.reason);
            }
        }
    }
    SEL vis2 = NSSelectorFromString(@"setShouldBeVisible:");
    if (_element && [_element respondsToSelector:vis2]) {
        @try { ((void (*)(id, SEL, BOOL))objc_msgSend)(_element, vis2, YES); } @catch (__unused NSException *e) {}
    }

    @try {
        ZLLog(@"update icon=%@ app=%@ title=%@ body=%@",
              icon ? [NSString stringWithFormat:@"%.0fx%.0f", icon.size.width, icon.size.height] : @"nil",
              app, title, body);

        // 1.9.53：收起时把这些视图藏了，新通知来了必须重新显示
        _leading.hidden = NO;
        _trailing.hidden = NO;
        _minimalIcon.hidden = NO;
        _textLabel.hidden = NO;
        _minimal.hidden = NO;
        _minimal.alpha = 1.0;
        _leading.alpha = 1.0;
        [_leading setIcon:icon];
        [_leadingFull applyIcon:icon title:(title.length ? title : (app ?: @""))];
        _panelIcon.image = icon;
        _panelTitle.text = title.length ? title : (app ?: @"");
        _panelBody.text = body ?: @"";
        _trailingTitle.text = title.length ? title : (app ?: @"");
        _minimalIcon.image = icon;
        // 文字在下面 line 组好后统一写入 minimal

        NSString *shownTitle = title.length ? title : (app.length ? app : @"");
        if (!shownTitle.length && body.length) {
            shownTitle = body.length > 12 ? [body substringToIndex:12] : body;
        }
        _secondary.titleLabel.text = shownTitle;
        _secondary.bodyLabel.text = body ?: @"";
        [_secondary setNeedsLayout];
        [_secondary layoutIfNeeded];

        // 胶囊里显示："微信  你收到了一条微信消息"
        NSMutableString *line = [NSMutableString string];
        if (!icon && app.length) [line appendString:app];
        if (title.length && ![title isEqualToString:app]) {
            if (line.length) [line appendString:@"  "];
            [line appendString:title];
        }
        if (body.length) {
            if (line.length) [line appendString:@"  "];
            [line appendString:body];
        }
        if (!line.length && app.length) [line appendString:app];
        _textLabel.text = line;
        _textLabel.textColor = [UIColor whiteColor];
        _textLabel.backgroundColor = [UIColor clearColor];
        _textLabel.alpha = 1.0;

        // 右侧真正能放字的宽度：屏宽 - 两侧留白 - 传感器 = 左右各一半，再减去圆角
        UIFont *tFont = [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium];
        CGFloat maxTextW = ([UIScreen mainScreen].bounds.size.width - 23.0 - 125.33) / 2.0 - 26.0;
        if (maxTextW < 60.0) maxTextW = 60.0;
        NSString *shownLine = line;
        while (shownLine.length > 1 &&
               ceil([shownLine sizeWithAttributes:@{NSFontAttributeName:tFont}].width) > maxTextW) {
            shownLine = [[shownLine substringToIndex:shownLine.length - 2] stringByAppendingString:@"\u2026"];
        }
        _textLabel.font = tFont;
        _textLabel.text = shownLine;
        CGFloat textW = ceil([shownLine sizeWithAttributes:@{NSFontAttributeName:tFont}].width) + 2.0;
        ZLLog(@"\u622a\u65ad\u540e\u6587\u5b57=%@ \u5bbd=%.1f \u4e0a\u9650=%.1f", shownLine, textW, maxTextW);

        _trailingIcon.image = nil;
        _trailingIcon.hidden = YES;   // 图标已在传感器左侧，右侧只放文字
        CGFloat iconW = 12.0;   // 1.9.34: 右侧文字左侧留白，避开传感器黑边
        CGFloat gap = 0.0;
        CGFloat total = iconW + gap + textW;

        // 系统紧凑态实际走的是 minimal，这里也要带上完整一行
        _minimalLabel.text = @"";
        _minimalTextImg.image = nil;
        _leadingText.text = @"";   // 单行文字统一走 trailing，leading 只留图标
        _leadingText.hidden = YES;
        {
            _leadingText.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
            CGFloat tw = ceil([line sizeWithAttributes:@{NSFontAttributeName: _leadingText.font}].width) + 12.0;
            CGFloat sw = [UIScreen mainScreen].bounds.size.width;
            if (tw > sw - 100.0) tw = sw - 100.0;
            _leadingText.frame = CGRectMake(32, 0, tw, 26);
            ZLLog(@"[leading] 文字宽=%.1f 容器=%@", tw, NSStringFromCGRect(_leading.frame));
        }
        NSDictionary *mAttrs = @{ NSFontAttributeName: _minimalLabel.font };
            // 偏窄的结果就是"文字被截断一截"。
        CGFloat mw = ceil([line sizeWithAttributes:mAttrs].width) + 8.0;
        mw = MAX(40.0, mw);
        gZLTextNeedW = _leadingText.frame.size.width;
        self.minimalTextW = gZLTextNeedW;
        gZLIconNeedW = (icon != nil) ? 18.0 : 0.0;
        // minimal 铺满整个胶囊宽度（和 preferredEdgeOutsets 算出来的一致），
        // 图标+文字作为一组居中，这样胶囊里的内容才是正的。
        self.minimalTextW = mw;
        [self zlLayoutMinimal];
        // 系统容器会从传感器宽动画撑到最终宽度，撑开后再摆两次
        __weak typeof(self) zlWeakSelf2 = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            __strong typeof(zlWeakSelf2) zlS2 = zlWeakSelf2;
            [zlS2 zlLayoutMinimal];
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.55 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            __strong typeof(zlWeakSelf2) zlS2 = zlWeakSelf2;
            [zlS2 zlLayoutMinimal];
        });
        // 1.9.82：第一行优先用通知标题（微信里的发送者），没有才退回 App 名
        NSString *row1 = title.length ? title : (app.length ? app : @"");
        NSString *row2 = body.length ? body : (title.length ? title : @"");
        _cardTitle.text = row1;
        self.cardBodyText = row2;
        self.cardAppText = row1;
        self.cardAppName = app ?: @"";
        [self zlSetCardText:row1 body:row2];
        self.cardWidth = [UIScreen mainScreen].bounds.size.width - 22.66;
        if (_element) _element.preferredLayoutMode = 2;
        [self zlApplyRowLayout];
        ZLLog(@"[card] 文字已写 上行=%@ 下行=%@", _cardTitle.text, _cardBody.text);

        [self zlKeepLayoutFor:2.0];
    [self zlScheduleDismiss];
        ZLLog(@"minimal 期望宽=%.1f 文字宽=%.1f", MAX(167.0, 23.0 + mw + 26.0), mw);

        if (_element && _element.layoutMode >= 2) {
            [self zlApplyRowLayout];
        } else {
            _trailing.frame = CGRectMake(0, 0, total, 22.0);
            _trailingIcon.frame = CGRectMake(0, 0, iconW, 22.0);
            _textLabel.frame = CGRectMake(iconW + gap, 0, textW, 22.0);
        }
        ZLLog(@"测量 textW=%.1f total=%.1f icon=%d text=%@",
              textW, total, icon != nil, line);
        ZLLog(@"minimalLabel text=%@ hidden=%d alpha=%.2f frame=%@ color=%@",
              _minimalLabel.text, _minimalLabel.hidden, _minimalLabel.alpha,
              NSStringFromCGRect(_minimalLabel.frame), _minimalLabel.textColor);
        ZLLog(@"minimal hidden=%d alpha=%.2f bg=%@",
              _minimal.hidden, _minimal.alpha, _minimal.backgroundColor);
        _element.trailingWidth = _trailing.frame.size.width;
        if ([_trailing isKindOfClass:[ZLTrailingView class]]) {
            ((ZLTrailingView *)_trailing).contentSize = CGSizeMake(MAX(1.0, total), 22.0);
            [_trailing invalidateIntrinsicContentSize];
            ZLLog(@"[trailing] contentSize=%@", NSStringFromCGSize(((ZLTrailingView *)_trailing).contentSize));
        }

        // 进入 alerting 状态：主展示才会居中盖住刘海，否则会被摆到左边
        if (_element && !_element.alerting) {
            [_element setAlerting:YES];
            ZLLog(@"已置 alerting=YES");
        }

        // 顺手向宿主（elementHost）直接要一次真正的 alerting assertion
        if (_element && _element.elementHost) {
            id eh = _element.elementHost;
            SEL s4 = NSSelectorFromString(@"requestAlertingAssertion");
            if ([eh respondsToSelector:s4]) {
                @try {
                    id r4 = ((id (*)(id, SEL))objc_msgSend)(eh, s4);
                    if (r4) {
                        gZLHoldAssertion = r4;
                        ZLLog(@"[promote] host requestAlertingAssertion -> %@", NSStringFromClass([r4 class]));
                    } else {
                        ZLLog(@"[promote] host requestAlertingAssertion -> nil");
                    }
                } @catch (NSException *e) {
                    ZLLog(@"[promote] host requestAlertingAssertion 异常 %@", e.reason);
                }
            }
        }

        // 一次性尝试：请求系统把我们提升为“主展示”。用锁文件保证只试一次，崩了下次开机不会再试。
        static BOOL zlTriedPromote = NO;
        if (!zlTriedPromote) {
            zlTriedPromote = YES;
            NSString *zlLock = @"/var/mobile/Library/Preferences/zhen-promote.lock";
            if (![[NSFileManager defaultManager] fileExistsAtPath:zlLock]) {
                [[NSFileManager defaultManager] createFileAtPath:zlLock contents:[NSData data] attributes:nil];
                ZLLog(@"[promote] 首次尝试提升，锁文件已写");
                for (NSString *psel in @[@"invalidatePromotedElements", @"_reevaluatePromotedElements"]) {
                    SEL s3 = NSSelectorFromString(psel);
                    if (![_manager respondsToSelector:s3]) { ZLLog(@"[promote] %@ 不支持", psel); continue; }
                    @try {
                        ((void (*)(id, SEL))objc_msgSend)(_manager, s3);
                        ZLLog(@"[promote] %@ 调用成功", psel);
                    } @catch (NSException *e) {
                        ZLLog(@"[promote] %@ 异常 %@", psel, e.reason);
                    }
                }
            } else {
                ZLLog(@"[promote] 之前已试过，跳过");
            }
        }

        // 让系统重新量一次尺寸（不重建 VC、只发更新请求）
        id host = _element.elementHost;
        if (host && [host respondsToSelector:NSSelectorFromString(@"setElementNeedsUpdate")]) {
            ((void (*)(id, SEL))objc_msgSend)(host, NSSelectorFromString(@"setElementNeedsUpdate"));
            ZLLog(@"已请求系统刷新 element");
        }
        // 让宿主重新问一次 layoutMode 偏好 / edgeOutsets，否则第二次通知不会展开
        id lh = [_element layoutHost];
        SEL inv2 = NSSelectorFromString(@"preferredLayoutModeDidInvalidateForLayoutSpecifier:");
        if (lh && [lh respondsToSelector:inv2]) {
            @try {
                ((void (*)(id, SEL, id))objc_msgSend)(lh, inv2, _element);
                ZLLog(@"[rearm] layoutHost 已失效布局偏好");
            } @catch (NSException *e) { ZLLog(@"[rearm] 异常 %@", e.reason); }
        }
        SEL inv3 = NSSelectorFromString(@"preferredEdgeOutsetsDidInvalidateForLayoutSpecifier:");
        if (lh && [lh respondsToSelector:inv3]) {
            @try { ((void (*)(id, SEL, id))objc_msgSend)(lh, inv3, _element); } @catch (NSException *e) {}
        }

        // ---- 主动催一次布局：容器宽度由系统的 edgeOutsets 决定，只有重新问过才会变宽 ----
        gZLLastContentTime = CFAbsoluteTimeGetCurrent();
        UIView *hostView = nil;
        if ([host isKindOfClass:[UIViewController class]]) hostView = [(UIViewController *)host view];
        else if ([host isKindOfClass:[UIView class]]) hostView = (UIView *)host;
        if (hostView) {
            [hostView setNeedsLayout];
            [hostView layoutIfNeeded];
            [hostView.superview setNeedsLayout];
            [hostView.superview layoutIfNeeded];
            ZLLog(@"[aperture] 已催宿主重排 %@", NSStringFromClass([hostView class]));
        }

        // 0.35s 后系统若还没重新量宽度，就做一次 alerting 脉冲逼它重算
        __weak typeof(self) zlW3 = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            __strong typeof(zlW3) zlS3 = zlW3;
            if (!zlS3 || !zlS3.element) return;
            if ((gZLLastOutsetsTime > gZLLastContentTime)) {
                ZLLog(@"[aperture] 系统已重新量宽，无需脉冲");
                return;
            }
            UIView *hostSup = zlS3->_minimal.superview;
            CGFloat curW = hostSup ? hostSup.bounds.size.width : 0.0;
            if (curW >= 200.0) {
                ZLLog(@"[aperture] 容器已够宽(%.1f)，不脉冲", curW);
                return;
            }
            ZLLog(@"[aperture] 容器只有 %.1f，做 alerting 脉冲", curW);
            [zlS3.element setAlerting:NO];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                __strong typeof(zlW3) zlS4 = zlW3;
                if (!zlS4 || !zlS4.element) return;
                [zlS4.element setAlerting:YES];
                id h2 = zlS4.element.elementHost;
                if (h2 && [h2 respondsToSelector:NSSelectorFromString(@"setElementNeedsUpdate")]) {
                    ((void (*)(id, SEL))objc_msgSend)(h2, NSSelectorFromString(@"setElementNeedsUpdate"));
                }
                [zlS4 zlLayoutMinimal];
                ZLLog(@"[aperture] 脉冲结束，已重新 alerting");
            });
        });

        ZLLog(@"内容已写入系统岛：%@ / %@", shownTitle, body ?: @"");
        UIView *sv = _minimal.superview;
        UIWindow *win = _minimal.window;
        if (win) {
            CGRect wr = [_minimal convertRect:_minimal.bounds toView:win];
            CGRect cr = [sv convertRect:sv.bounds toView:win];
            ZLLog(@"窗口坐标 minimal=%@ 容器=%@ 屏宽=%.1f 左=%.1f 右=%.1f mode=%ld",
                  NSStringFromCGRect(wr), NSStringFromCGRect(cr),
                  win.bounds.size.width,
                  wr.origin.x,
                  win.bounds.size.width - CGRectGetMaxX(wr),
                  (long)_element.layoutMode);
        }
        ZLLog(@"minimal frame=%@ super=%@ super2=%@",
              NSStringFromCGRect(_minimal.frame),
              sv ? NSStringFromCGRect(sv.frame) : @"nil",
              sv.superview ? NSStringFromCGRect(sv.superview.frame) : @"nil");

        ZLLog(@"frame leading=%@ bounds=%@ super=%@",
              NSStringFromCGRect(_leadingFull.frame),
              NSStringFromCGRect(_leadingFull.bounds),
              _leadingFull.superview ? NSStringFromCGRect(_leadingFull.superview.bounds) : @"nil");
        ZLLog(@"frame trailing=%@ super=%@",
              NSStringFromCGRect(_trailing.bounds),
              _trailing.superview ? NSStringFromCGRect(_trailing.superview.bounds) : @"nil");
    } @catch (NSException *e) {
        ZLLog(@"update 异常 %@", e.reason);
    }
}

- (BOOL)isInstalled { return _installed; }

@end

void ZLRefreshCardLayout(void)
{
    // 1.9.105：限频，避免每次宿主布局都重新排卡片
    static CFAbsoluteTime sLast = 0;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - sLast < 0.15) return;
    sLast = now;
    dispatch_async(dispatch_get_main_queue(), ^{
        [[ZLApertureElement shared] zlApplyRowLayout];
    });
}

