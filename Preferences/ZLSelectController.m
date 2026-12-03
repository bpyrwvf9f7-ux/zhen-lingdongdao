//
//  ZLSelectController.m
//  真灵动岛 - 通用单选页
//

#import "ZLSelectController.h"
#import <Preferences/PSSpecifier.h>
#import <notify.h>

@implementation ZLSelectController

- (void)setSpecifier:(PSSpecifier *)specifier
{
    [super setSpecifier:specifier];
    @try {
        id v = [specifier propertyForKey:@"values"];
        id t = [specifier propertyForKey:@"titles"];
        id k = [specifier propertyForKey:@"key"];
        id d = [specifier propertyForKey:@"defaults"];
        if ([v isKindOfClass:[NSArray class]]) self.values = v;
        if ([t isKindOfClass:[NSArray class]]) self.titles = t;
        if ([k isKindOfClass:[NSString class]]) self.prefsKey = k;
        if ([d isKindOfClass:[NSString class]]) self.prefsDomain = d;
    } @catch (NSException *e) {
        NSLog(@"[zhen] select setSpecifier exception: %@", e.reason);
    }
}

- (NSString *)currentValue
{
    if (!self.prefsKey.length || !self.prefsDomain.length) return nil;
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)self.prefsKey,
                                                    (__bridge CFStringRef)self.prefsDomain);
    id obj = v ? (__bridge_transfer id)v : nil;
    if ([obj isKindOfClass:[NSString class]]) return obj;
    if ([obj isKindOfClass:[NSNumber class]]) return [obj stringValue];
    return nil;
}

- (void)saveValue:(NSString *)value
{
    if (!self.prefsKey.length || !self.prefsDomain.length) return;
    CFPreferencesSetAppValue((__bridge CFStringRef)self.prefsKey,
                             (__bridge CFStringRef)value,
                             (__bridge CFStringRef)self.prefsDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)self.prefsDomain);
    notify_post("com.zhenlingdongdao.reload");
}

- (NSArray *)specifiers
{
    if (_specifiers) return _specifiers;

    NSMutableArray *specs = [NSMutableArray array];
    NSString *cur = [self currentValue];

    NSArray *values = self.values ?: @[];
    NSArray *titles = self.titles ?: @[];

    for (NSUInteger i = 0; i < values.count; i++) {
        NSString *v = [values[i] description];
        NSString *t = (i < titles.count) ? [titles[i] description] : v;
        BOOL selected = [v isEqualToString:cur];

        PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:t
                                                        target:self
                                                           set:nil
                                                           get:nil
                                                        detail:nil
                                                          cell:PSListItemCell
                                                          edit:nil];
        [s setProperty:v forKey:@"zlValue"];
        [s setProperty:@(selected) forKey:@"zlSelected"];
        [specs addObject:s];
    }

    _specifiers = specs;
    return _specifiers;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [super tableView:tableView cellForRowAtIndexPath:indexPath];
    @try {
        NSInteger idx = [self indexForIndexPath:indexPath];
        if (idx >= 0 && idx < (NSInteger)[_specifiers count]) {
            PSSpecifier *s = _specifiers[idx];
            BOOL selected = [[s propertyForKey:@"zlSelected"] boolValue];
            cell.accessoryType = selected ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
        }
    } @catch (NSException *e) {}
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    @try {
        [tableView deselectRowAtIndexPath:indexPath animated:YES];
        NSInteger idx = [self indexForIndexPath:indexPath];
        if (idx < 0 || idx >= (NSInteger)[_specifiers count]) return;
        PSSpecifier *s = _specifiers[idx];
        NSString *v = [s propertyForKey:@"zlValue"];
        if (![v isKindOfClass:[NSString class]]) return;

        [self saveValue:v];

        // 刷新勾选状态
        for (PSSpecifier *sp in _specifiers) {
            BOOL isCur = [[sp propertyForKey:@"zlValue"] isEqualToString:v];
            [sp setProperty:@(isCur) forKey:@"zlSelected"];
        }
        [self reloadSpecifiers];

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [self.navigationController popViewControllerAnimated:YES];
        });
    } @catch (NSException *e) {
        NSLog(@"[zhen] select didSelect exception: %@", e.reason);
    }
}

@end
