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

#import <QuartzCore/QuartzCore.h>
#import <AudioToolbox/AudioToolbox.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <math.h>

static const CGFloat kTopOffset   = 11.0;
static const CGFloat kCompactW    = 126.0;
static const CGFloat kCompactH    = 37.0;
static const CGFloat kExpandW     = 371.0;
static const CGFloat kStdH        = 160.0;
static const CGFloat kCompactExpH = 96.0;
static const CGFloat kMiniExpH    = 64.0;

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
{
    Class imgCls = objc_getClass("UIImage");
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

static void ZLOpenApp(NSString *bundleID)
{
    Class wsCls = objc_getClass("LSApplicationWorkspace");
    if (!wsCls) return;
    id ws = ((id (*)(id, SEL))objc_msgSend)(wsCls, @selector(defaultWorkspace));
    SEL sel = NSSelectorFromString(@"openApplicationWithBundleID:");
    if (ws && [ws respondsToSelector:sel]) {
        ((void (*)(id, SEL, id))objc_msgSend)(ws, sel, bundleID);
    }
}

static NSString *ZLNowTimeString(void)
{
    static NSDateFormatter *fmt;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fmt = [[NSDateFormatter alloc] init];
        fmt.dateFormat = @"HH:mm";
    });
    return [fmt stringFromDate:[NSDate date]];
}

#pragma mark - ZLIslandView

@class ZLIslandView;

typedef void (^ZLIslandViewTapBlock)(void);
typedef void (^ZLIslandViewPullBlock)(void);

@interface ZLIslandView : UIView
{
    CGFloat _offset;
    CGFloat _contentWidth;
    CGFloat _viewWidth;
    CFTimeInterval _lastTick;
    CADisplayLink *_link;
    BOOL _paused;
}

@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel     *appLabel;
@property (nonatomic, strong) UILabel     *timeLabel;
@property (nonatomic, strong) UILabel     *titleLabel;
@property (nonatomic, strong) UILabel     *bodyLabel;

@property (nonatomic, assign) ZLStyle   style;
@property (nonatomic, assign) BOOL      expanded;
@property (nonatomic, copy)   ZLIslandViewTapBlock  onTap;
@property (nonatomic, copy)   ZLIslandViewPullBlock onPull;

- (void)applyContentWithIcon:(UIImage *)icon
                         app:(NSString *)app
                       title:(NSString *)title
                        body:(NSString *)body;

- (void)setExpanded:(BOOL)expanded animated:(BOOL)animated;

@end

@implementation ZLIslandView

- (instancetype)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (!self) return nil;

    self.backgroundColor = [UIColor blackColor];
    self.layer.masksToBounds = YES;
    self.userInteractionEnabled = YES;

    _iconView = [[UIImageView alloc] init];
    _iconView.contentMode = UIViewContentModeScaleAspectFit;
    _iconView.layer.cornerRadius = 8.0;
    _iconView.layer.masksToBounds = YES;
    [self addSubview:_iconView];

    _appLabel = [[UILabel alloc] init];
    _appLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
    _appLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.55];
    [self addSubview:_appLabel];

    _timeLabel = [[UILabel alloc] init];
    _timeLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightRegular];
    _timeLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.45];
    _timeLabel.textAlignment = NSTextAlignmentRight;
    [self addSubview:_timeLabel];

    _titleLabel = [[UILabel alloc] init];
    _titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    _titleLabel.textColor = [UIColor whiteColor];
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self addSubview:_titleLabel];

    _bodyLabel = [[UILabel alloc] init];
    _bodyLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightRegular];
    _bodyLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.85];
    _bodyLabel.numberOfLines = 2;
    _bodyLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self addSubview:_bodyLabel];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap)];
    [self addGestureRecognizer:tap];

    UISwipeGestureRecognizer *pull = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(handlePull)];
    pull.direction = UISwipeGestureRecognizerDirectionDown;
    [self addGestureRecognizer:pull];

    return self;
}

- (void)handleTap
{
    if (self.onTap) self.onTap();
}

- (void)handlePull
{
    if (self.onPull) self.onPull();
}

#pragma mark 内容

- (void)applyContentWithIcon:(UIImage *)icon
                         app:(NSString *)app
                       title:(NSString *)title
                        body:(NSString *)body
{
    self.iconView.image = icon;
    self.appLabel.text = app ?: @"";
    self.titleLabel.text = title.length ? title : (app ?: @"通知");
    self.bodyLabel.text = body ?: @"";
    self.timeLabel.text = ZLNowTimeString();

    [self startMarqueeIfNeeded];
}

#pragma mark 尺寸与布局

- (void)setExpanded:(BOOL)expanded animated:(BOOL)animated
{
    _expanded = expanded;
    [self relayoutAnimated:animated];
}

- (CGFloat)targetHeight
{
    if (!_expanded) return kCompactH;
    switch (self.style) {
        case ZLStyleStandard: return kStdH;
        case ZLStyleCompact:  return kCompactExpH;
        case ZLStyleMini:     return kMiniExpH;
        default:              return kStdH;
    }
}

- (void)relayoutAnimated:(BOOL)animated
{
    CGRect screen = [UIScreen mainScreen].bounds;
    CGFloat w = _expanded ? kExpandW : kCompactW;
    CGFloat h = [self targetHeight];
    if (w > CGRectGetWidth(screen) - 20.0) w = CGRectGetWidth(screen) - 20.0;
    CGFloat x = (CGRectGetWidth(screen) - w) / 2.0;
    CGRect target = CGRectMake(x, kTopOffset, w, h);
    CGFloat radius = _expanded ? (self.style == ZLStyleMini ? 26.0 : 40.0) : (kCompactH / 2.0);

    void (^apply)(void) = ^{
        self.frame = target;
        self.layer.cornerRadius = radius;
        [self layoutContents];
    };

    if (!animated) {
        apply();
        return;
    }
    [UIView animateWithDuration:0.32
                          delay:0
         usingSpringWithDamping:0.82
          initialSpringVelocity:0.5
                        options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                     animations:apply
                     completion:nil];
}

- (void)layoutContents
{
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    _viewWidth = w;

    if (!_expanded) {
        CGFloat pad = 10.0;
        CGFloat side = h - 14.0;
        self.iconView.frame = CGRectMake(pad, 7.0, side, side);
        self.appLabel.text = @"";
        self.timeLabel.text = @"";
        self.titleLabel.frame = CGRectMake(pad + side + 6.0, 0, w - side - pad * 2 - 6.0, h);
        self.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
        self.bodyLabel.frame = CGRectZero;
        return;
    }

    CGFloat pad = 16.0;
    switch (self.style) {
        case ZLStyleStandard: {
            self.iconView.frame = CGRectMake(pad, 16.0, 40.0, 40.0);
            CGFloat textX = CGRectGetMaxX(self.iconView.frame) + 12.0;
            CGFloat textW = w - textX - pad;
            self.appLabel.frame = CGRectMake(textX, 15.0, textW - 46.0, 14.0);
            self.timeLabel.frame = CGRectMake(w - pad - 44.0, 15.0, 44.0, 14.0);
            self.titleLabel.frame = CGRectMake(textX, 30.0, textW, 20.0);
            self.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
            self.bodyLabel.frame = CGRectMake(pad, 56.0, w - pad * 2, 44.0);
            self.bodyLabel.numberOfLines = 2;
            break;
        }
        case ZLStyleCompact: {
            self.iconView.frame = CGRectMake(pad, 14.0, 32.0, 32.0);
            CGFloat textX = CGRectGetMaxX(self.iconView.frame) + 10.0;
            CGFloat textW = w - textX - pad;
            self.appLabel.frame = CGRectMake(textX, 12.0, textW - 46.0, 13.0);
            self.timeLabel.frame = CGRectMake(w - pad - 44.0, 12.0, 44.0, 13.0);
            self.titleLabel.frame = CGRectMake(textX, 26.0, textW, 18.0);
            self.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
            self.bodyLabel.frame = CGRectMake(textX, 46.0, textW, 16.0);
            self.bodyLabel.numberOfLines = 1;
            break;
        }
        case ZLStyleMini:
        default: {
            self.iconView.frame = CGRectMake(pad, 14.0, 24.0, 24.0);
            CGFloat textX = CGRectGetMaxX(self.iconView.frame) + 8.0;
            CGFloat textW = w - textX - pad;
            self.appLabel.frame = CGRectMake(textX, 0, 100.0, h);
            self.appLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
            self.timeLabel.frame = CGRectMake(w - pad - 40.0, 0, 40.0, h);
            self.titleLabel.frame = CGRectMake(textX + 78.0, 0, textW - 78.0 - 44.0, h);
            self.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
            self.bodyLabel.frame = CGRectMake(textX + 78.0 + MAX(60.0, textW * 0.28), 0, textW - 44.0, h);
            self.bodyLabel.center = CGPointMake(self.bodyLabel.center.x, h / 2.0);
            self.bodyLabel.numberOfLines = 1;
            break;
        }
    }
    [self recomputeMarquee];
}

#pragma mark 滚动

- (void)startMarqueeIfNeeded
{
    if (!_link) {
        _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
        [_link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
        _lastTick = 0;
    }
    [self recomputeMarquee];
}

- (void)recomputeMarquee
{
    if (!_bodyLabel.text.length || !_expanded || self.style == ZLStyleStandard) {
        _contentWidth = 0;
        _offset = 0;
        _bodyLabel.transform = CGAffineTransformIdentity;
        return;
    }
    CGSize sz = [_bodyLabel.text sizeWithAttributes:@{NSFontAttributeName: _bodyLabel.font}];
    _contentWidth = sz.width;
    _offset = 0;
    _bodyLabel.transform = CGAffineTransformIdentity;
}

- (void)tick:(CADisplayLink *)link
{
    if (!_expanded || self.style == ZLStyleStandard || _contentWidth <= 0) return;

    CGFloat boxW = CGRectGetWidth(self.bodyLabel.bounds);
    if (boxW <= 0 || _contentWidth <= boxW) return;

    if (_lastTick == 0) {
        _lastTick = link.timestamp;
        return;
    }
    CFTimeInterval dt = link.timestamp - _lastTick;
    _lastTick = link.timestamp;

    CGFloat speed = MAX(1.0, [ZLPrefs shared].scrollSpeed) * 5.0;   // pt/s
    _offset += speed * dt;
    CGFloat overflow = _contentWidth - boxW + 12.0;
    if (_offset > overflow + 30.0) {
        _offset = -20.0;                                          // 回位 + 停顿
    }
    CGFloat shift = -MAX(0.0, _offset);
    _bodyLabel.transform = CGAffineTransformMakeTranslation(shift, 0);
}

@end

#pragma mark - ZLIslandManager

@interface ZLIslandManager ()
{
    UIWindow    *_hostWindow;
    ZLIslandView *_island;
    NSTimer     *_hideTimer;
    NSString    *_currentBundle;
    BOOL        _systemExpanded;
}
@end

@implementation ZLIslandManager

+ (instancetype)shared
{
    static ZLIslandManager *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [[ZLIslandManager alloc] init]; });
    return inst;
}

- (void)attachToSystemAperture:(id)apertureVC
{
    if (!apertureVC) return;
    UIViewController *vc = (UIViewController *)apertureVC;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *win = vc.view.window;
        if (!win) win = [UIApplication sharedApplication].windows.firstObject;
        if (!win) return;
        self->_hostWindow = win;

        if (!self->_island) {
            ZLIslandView *v = [[ZLIslandView alloc] initWithFrame:CGRectMake(0, kTopOffset, kCompactW, kCompactH)];
            v.hidden = YES;
            v.alpha = 0.0;
            __weak typeof(self) weakSelf = self;
            v.onTap = ^{ [weakSelf handleTap]; };
            v.onPull = ^{ [weakSelf handlePull]; };
            [win addSubview:v];
            self->_island = v;
        } else if (self->_island.superview != win) {
            [self->_island removeFromSuperview];
            [win addSubview:self->_island];
        }
        self->_island.layer.zPosition = 10000.0;
    });
}

- (void)reloadPrefs
{
    [[ZLPrefs shared] reload];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (![ZLPrefs shared].enabled) {
            [self hideAnimated:YES];
        }
        self->_island.style = [ZLPrefs shared].style;
        [self->_island relayoutAnimated:NO];
    });
}

- (void)systemApertureExpanded:(BOOL)expanded
{
    _systemExpanded = expanded;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (expanded && self->_island.hidden == NO) {
            self->_island.alpha = 0.0;
        } else if (!expanded && self->_island.hidden == NO) {
            self->_island.alpha = 1.0;
        }
    });
}

#pragma mark 通知

- (BOOL)handleNotificationRequest:(id)request
{
    if (!request) return NO;

    ZLPrefs *prefs = [ZLPrefs shared];
    if (!prefs.enabled) return NO;

    NSString *bundleID = nil;
    if ([request respondsToSelector:NSSelectorFromString(@"sectionIdentifier")]) {
        id v = [request valueForKey:@"sectionIdentifier"];
        if ([v isKindOfClass:[NSString class]]) bundleID = v;
    }
    if (!bundleID.length) return NO;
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

    NSString *app = ZLAppName(bundleID);
    UIImage *icon = ZLAppIcon(bundleID);

    [self presentWithBundle:bundleID app:app icon:icon title:title body:message];

    return !prefs.keepBanner;   // 返回 YES 表示接管，吞掉系统横幅
}

- (void)presentWithBundle:(NSString *)bundleID
                      app:(NSString *)app
                     icon:(UIImage *)icon
                    title:(NSString *)title
                     body:(NSString *)body
{
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self->_island) return;
        if (self->_island.superview == nil) {
            if (self->_hostWindow) [self->_hostWindow addSubview:self->_island];
            else return;
        }
        self->_currentBundle = bundleID;
        self->_island.style = [ZLPrefs shared].style;
        [self->_island applyContentWithIcon:icon app:app title:title body:body];
        self->_island.hidden = NO;
        self->_island.alpha = 1.0;
        [self->_island setExpanded:YES animated:YES];

        if ([ZLPrefs shared].backgroundVibrate) {
            AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
        }

        [self->_hideTimer invalidate];
        CGFloat stay = MAX(1.0, [ZLPrefs shared].stayDuration);
        self->_hideTimer = [NSTimer scheduledTimerWithTimeInterval:stay
                                                            target:self
                                                          selector:@selector(autoHide:)
                                                          userInfo:nil
                                                           repeats:NO];
        [[NSRunLoop mainRunLoop] addTimer:self->_hideTimer forMode:NSRunLoopCommonModes];
    });
}

- (void)autoHide:(NSTimer *)timer
{
    if ([ZLPrefs shared].hideAfterScroll) {
        [self hideAnimated:YES];
    }
}

- (void)hideAnimated:(BOOL)animated
{
    [_hideTimer invalidate];
    _hideTimer = nil;
    if (!_island) return;
    void (^done)(void) = ^{
        self->_island.hidden = YES;
        self->_island.alpha = 0.0;
        [self->_island setExpanded:NO animated:NO];
    };
    if (!animated) { done(); return; }
    [UIView animateWithDuration:0.25 animations:^{ self->_island.alpha = 0.0; } completion:^(BOOL f) { done(); }];
}

#pragma mark 手势

- (void)handleTap
{
    ZLPrefs *p = [ZLPrefs shared];
    switch (p.tapAction) {
        case ZLTapActionDefault:
            if (_currentBundle.length) ZLOpenApp(_currentBundle);
            [self hideAnimated:YES];
            break;
        case ZLTapActionExpand:
            [_island setExpanded:!_island.expanded animated:YES];
            break;
        case ZLTapActionNone:
        default:
            break;
    }
}

- (void)handlePull
{
    ZLPrefs *p = [ZLPrefs shared];
    switch (p.pullAction) {
        case ZLPullActionQuickReply:
        case ZLPullActionExpand:
            [_island setExpanded:YES animated:YES];
            [_island startMarqueeIfNeeded];
            break;
        case ZLPullActionNone:
        default:
            break;
    }
}

@end
