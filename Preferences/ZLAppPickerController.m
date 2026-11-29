//
//  ZLAppPickerController.m
//  真灵动岛 - 应用选择
//

#import <UIKit/UIKit.h>
#import <notify.h>
#import <objc/runtime.h>
#import <objc/message.h>

#import "ZLPrefHeaders.h"

#define ZL_DOMAIN_STR @"com.zhenlingdongdao.prefs"

static id ZLSend(id obj, SEL sel)
{
    if (!obj || ![obj respondsToSelector:sel]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(obj, sel);
}

static UIImage *ZLIconForBundle(NSString *bundleID)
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
    return nil;
}

@interface ZLAppPickerController : PSListController
@end

@implementation ZLAppPickerController
{
    NSArray *_zlSpecs;
}

- (NSArray *)installedApps
{
    Class wsCls = objc_getClass("LSApplicationWorkspace");
    if (!wsCls) return @[];
    id ws = ZLSend((id)wsCls, @selector(defaultWorkspace));
    NSArray *proxies = ZLSend(ws, @selector(allInstalledApplications));
    if (![proxies isKindOfClass:[NSArray class]]) return @[];

    NSMutableArray *out = [NSMutableArray array];
    for (id proxy in proxies) {
        NSString *bid = ZLSend(proxy, @selector(bundleIdentifier));
        if (!bid.length) bid = [proxy valueForKey:@"bundleIdentifier"];
        if (![bid isKindOfClass:[NSString class]] || bid.length == 0) continue;
        if ([bid hasPrefix:@"com.apple."]) continue;

        NSString *name = nil;
        id ln = [proxy valueForKey:@"localizedName"];
        if ([ln isKindOfClass:[NSString class]]) name = ln;
        if (!name.length) name = bid;

        [out addObject:@{@"id": bid, @"name": name}];
    }
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
    }];
    return out;
}

- (NSArray *)currentEnabled
{
    CFPropertyListRef v = CFPreferencesCopyAppValue(CFSTR("enabledApps"), CFSTR("com.zhenlingdongdao.prefs"));
    NSArray *arr = v ? (__bridge_transfer NSArray *)v : nil;
    return [arr isKindOfClass:[NSArray class]] ? arr : @[];
}

- (void)saveEnabled:(NSArray *)arr
{
    CFPreferencesSetAppValue(CFSTR("enabledApps"), (__bridge CFArrayRef)arr, CFSTR("com.zhenlingdongdao.prefs"));
    CFPreferencesAppSynchronize(CFSTR("com.zhenlingdongdao.prefs"));
    notify_post("com.zhenlingdongdao.reload");
}

- (NSArray *)specifiers
{
    if (_zlSpecs) return _zlSpecs;

    NSMutableArray *specs = [NSMutableArray array];

    PSSpecifier *g = [PSSpecifier groupSpecifierWithName:@"选择要在灵动岛弹出的应用"];
    [g setProperty:@"勾选后，该应用的通知会直接上岛；未勾选走系统横幅。" forKey:@"footerText"];
    [specs addObject:g];

    for (NSDictionary *app in [self installedApps]) {
        NSString *bid = app[@"id"];
        PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:app[@"name"]
                                                        target:self
                                                           set:@selector(setAppValue:specifier:)
                                                           get:@selector(readAppValue:)
                                                        detail:nil
                                                          cell:PSSwitchCell
                                                          edit:nil];
        [s setProperty:bid forKey:@"bundleID"];
        UIImage *icon = ZLIconForBundle(bid);
        if (icon) [s setProperty:icon forKey:@"iconImage"];
        [specs addObject:s];
    }

    _zlSpecs = specs;
    return _zlSpecs;
}

- (id)readAppValue:(PSSpecifier *)specifier
{
    NSString *bid = [specifier propertyForKey:@"bundleID"];
    return @([[self currentEnabled] containsObject:bid]);
}

- (void)setAppValue:(id)value specifier:(PSSpecifier *)specifier
{
    NSString *bid = [specifier propertyForKey:@"bundleID"];
    if (!bid.length) return;

    NSMutableArray *arr = [[self currentEnabled] mutableCopy];
    BOOL on = [value boolValue];
    if (on && ![arr containsObject:bid]) [arr addObject:bid];
    if (!on) [arr removeObject:bid];

    [self saveEnabled:arr];
}

@end
