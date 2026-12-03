//
//  ZLParamController.m
//  真灵动岛 - 自定义参数
//

#import "ZLMenuKit.h"

@interface ZLParamController : ZLMenuController
@end

@implementation ZLParamController

- (instancetype)init
{
    if ((self = [super init])) {
        self.title = @"自定义参数";
    }
    return self;
}

- (ZLMenuRow *)slider:(NSString *)title key:(NSString *)key min:(double)mn max:(double)mx step:(double)st
{
    ZLMenuRow *r = [ZLMenuRow sliderRow:title key:key min:mn max:mx step:st];
    r.value = @(ZLPrefNumber(key, [self defaultForKey:key]));
    if ([key isEqualToString:@"titlelines"] || [key isEqualToString:@"msglines"]) {
        r.valueText = ^NSString *(double v) { return [NSString stringWithFormat:@"%.0f 行", v]; };
    } else if ([key isEqualToString:@"headsize"] || [key isEqualToString:@"hzspace"] || [key isEqualToString:@"verticalspace"]) {
        r.valueText = ^NSString *(double v) { return [NSString stringWithFormat:@"%.0f pt", v]; };
    } else {
        r.valueText = ^NSString *(double v) { return [NSString stringWithFormat:@"%.1f", v]; };
    }
    return r;
}

- (double)defaultForKey:(NSString *)key
{
    if ([key isEqualToString:@"headsize"]) return ZL_DEF_HEADSIZE;
    if ([key isEqualToString:@"hzspace"]) return ZL_DEF_HZSPACE;
    if ([key isEqualToString:@"verticalspace"]) return ZL_DEF_VSPACE;
    if ([key isEqualToString:@"titlefont"]) return ZL_DEF_TITLEFONT;
    if ([key isEqualToString:@"msgfont"]) return ZL_DEF_MSGFONT;
    if ([key isEqualToString:@"titlelines"]) return ZL_DEF_TITLELINES;
    if ([key isEqualToString:@"msglines"]) return ZL_DEF_MSGLINES;
    return 0;
}

- (void)buildMenu
{
    ZLMenuRow *head = [self slider:@"头像大小" key:@"headsize" min:18 max:40 step:1];
    ZLMenuRow *hz = [self slider:@"水平边距" key:@"hzspace" min:40 max:90 step:1];
    ZLMenuRow *vs = [self slider:@"垂直边距" key:@"verticalspace" min:64 max:110 step:1];
    [self addSection:@"尺寸"
              footer:@"水平边距：数字越小窗口越宽；垂直边距：数字越大窗口越高。"
                rows:@[head, hz, vs]];

    ZLMenuRow *tf = [self slider:@"标题字体" key:@"titlefont" min:11 max:22 step:0.5];
    ZLMenuRow *mf = [self slider:@"正文字体" key:@"msgfont" min:9 max:18 step:0.5];
    ZLMenuRow *tl = [self slider:@"标题行数" key:@"titlelines" min:1 max:3 step:1];
    ZLMenuRow *ml = [self slider:@"内容行数" key:@"msglines" min:1 max:5 step:1];
    [self addSection:@"文字"
              footer:@"设置标题与正文的字体大小、最多显示的行数。"
                rows:@[tf, mf, tl, ml]];

    ZLMenuRow *reset = [ZLMenuRow buttonRow:@"恢复本页默认设置" handler:^(ZLMenuRow *row) {
        NSDictionary *defs = @{
            @"headsize": @(ZL_DEF_HEADSIZE), @"hzspace": @(ZL_DEF_HZSPACE),
            @"verticalspace": @(ZL_DEF_VSPACE), @"titlefont": @(ZL_DEF_TITLEFONT),
            @"msgfont": @(ZL_DEF_MSGFONT), @"titlelines": @(ZL_DEF_TITLELINES),
            @"msglines": @(ZL_DEF_MSGLINES),
        };
        for (NSString *k in defs) ZLPrefWrite(k, defs[k]);
        ZLPrefNotify();
    }];
    [self addSection:nil footer:@"参数只作用于经典样式；迷你样式只显示头像。" rows:@[reset]];
}

@end
