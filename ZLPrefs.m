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
    self.style             = (ZLStyle)ZLInt(@"style", ZLStyleMini);
    self.tapAction         = (ZLTapAction)ZLInt(@"tapAction", ZLTapActionDefault);
    self.pullAction        = (ZLPullAction)ZLInt(@"pullAction", ZLPullActionQuickReply);
    self.disableLandscape  = ZLBool(@"disableLandscape", YES);
    self.hideAfterScroll   = ZLBool(@"hideAfterScroll", YES);
    self.scrollSpeed       = ZLFloat(@"scrollSpeed", 8.0);
    self.stayDuration      = ZLFloat(@"stayDuration", 6.0);
    self.backgroundVibrate = ZLBool(@"backgroundVibrate", NO);
    self.keepBanner        = ZLBool(@"keepBanner", NO);
}

- (BOOL)shouldInterceptBundle:(NSString *)bundleID
{
    if (!self.enabled) return NO;
    if (bundleID.length == 0) return NO;
    if ([bundleID hasPrefix:@"com.apple.springboard"]) return NO;
    return [self.enabledApps containsObject:bundleID];
}

@end
