//
//  ZLPrefs.m
//

#import "ZLPrefs.h"

static id ZLCopy(NSString *key)
{
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key, ZL_DOMAIN);
    return v ? (__bridge_transfer id)v : nil;
}

static BOOL ZLBool(NSString *key, BOOL fb)
{
    id v = ZLCopy(key);
    return v ? [v boolValue] : fb;
}

static CGFloat ZLFloat(NSString *key, CGFloat fb)
{
    id v = ZLCopy(key);
    if (!v) return fb;
    CGFloat f = [v doubleValue];
    return f > 0 ? f : fb;
}

static NSInteger ZLInt(NSString *key, NSInteger fb)
{
    id v = ZLCopy(key);
    return v ? [v integerValue] : fb;
}

// 位置/尺寸这类值允许为 0，不能像 ZLFloat 那样把 0 当成"没设置"
@implementation ZLPrefs

+ (instancetype)shared
{
    static ZLPrefs *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        inst = [[ZLPrefs alloc] init];
        [inst reload];
    });
    return inst;
}

- (void)reload
{
    self.enabled           = ZLBool(@"enabled", YES);
    self.enabledApps       = ZLCopy(@"enabledApps") ?: @[];
    self.disableLandscape  = ZLBool(@"disableLandscape", YES);
    self.hideAfterScroll   = ZLBool(@"hideAfterScroll", YES);
    self.stayDuration      = ZLFloat(@"stayDuration", 6.0);
    self.backgroundVibrate = ZLBool(@"backgroundVibrate", NO);
    self.keepBanner        = ZLBool(@"keepBanner", NO);
    self.hideInApps        = ZLBool(@"hideInApps", YES);
    // 1.9.103：默认走我们的三段式；置 NO 可完全交回系统原生通知岛
    self.customIsland      = ZLBool(@"customIsland", YES);

    // 通知堆叠与翻页
    self.stackEnabled      = ZLBool(@"stackEnabled", YES);
    self.pageMode          = (ZLPageMode)ZLInt(@"pageMode", ZLPageModeAuto);
    NSInteger stackMax     = ZLInt(@"stackMax", 5);
    if (stackMax < 1)  stackMax = 1;
    if (stackMax > 10) stackMax = 10;
    self.stackMax          = stackMax;
    self.showCounter       = ZLBool(@"showCounter", YES);

}

- (BOOL)shouldInterceptBundle:(NSString *)bundleID
{
    if (!self.enabled) return NO;
    if (bundleID.length == 0) return NO;
    if ([bundleID hasPrefix:@"com.apple.springboard"]) return NO;
    return [self.enabledApps containsObject:bundleID];
}

@end
