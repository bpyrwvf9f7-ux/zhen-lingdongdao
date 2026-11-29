//
//  ZLPrefHeaders.h
//  Preferences 私有头的最简声明（避免依赖 theos 的私有头，保证 GitHub Actions 可编）
//

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, PSCellType) {
    PSGroupCell          = 0,
    PSLinkCell           = 1,
    PSLinkListCell       = 2,
    PSListItemCell       = 3,
    PSTitleValueCell     = 4,
    PSSliderCell         = 5,
    PSSwitchCell         = 6,
    PSStaticTextCell     = 7,
    PSEditTextCell       = 8,
    PSSegmentCell        = 9,
    PSGiantIconCell      = 10,
    PSGiantCell          = 11,
    PSSecureEditTextCell = 12,
    PSButtonCell         = 13,
    PSEditTextViewCell   = 14,
};

@interface PSSpecifier : NSObject
+ (instancetype)preferenceSpecifierNamed:(NSString *)name
                                  target:(id)target
                                     set:(SEL)set
                                     get:(SEL)get
                                  detail:(Class)detail
                                    cell:(PSCellType)cell
                                    edit:(Class)edit;
+ (instancetype)groupSpecifierWithName:(NSString *)name;
- (void)setProperty:(id)value forKey:(NSString *)key;
- (id)propertyForKey:(NSString *)key;
- (void)setTarget:(id)target;
- (void)setButtonAction:(SEL)action;
- (NSString *)identifier;
- (id)name;
@end

@interface PSListController : UIViewController
- (NSArray *)specifiers;
- (void)setSpecifiers:(NSArray *)specifiers;
- (id)specifierForID:(NSString *)identifier;
- (void)reloadSpecifiers;
- (void)reloadSpecifier:(PSSpecifier *)specifier;
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier;
- (id)readPreferenceValue:(PSSpecifier *)specifier;
@end
