//
//  ZLSelectController.h
//  真灵动岛 - 通用单选页（替代系统的 PSListItemsController，避免版本差异崩溃）
//

#import <Preferences/PSListController.h>

@interface ZLSelectController : PSListController

@property (nonatomic, copy)   NSString *prefsDomain;
@property (nonatomic, copy)   NSString *prefsKey;
@property (nonatomic, strong) NSArray  *values;   // NSArray<NSString *>
@property (nonatomic, strong) NSArray  *titles;   // NSArray<NSString *>

@end
