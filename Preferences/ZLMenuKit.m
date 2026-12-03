//
//  ZLMenuKit.m
//  真灵动岛 - 菜单基础组件实现
//

#import "ZLMenuKit.h"
#import <notify.h>
#import <objc/runtime.h>

#pragma mark - 偏好读写

id ZLPrefRead(NSString *key)
{
    if (!key.length) return nil;
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                    (__bridge CFStringRef)ZL_DOMAIN_STR);
    return v ? (__bridge_transfer id)v : nil;
}

void ZLPrefWrite(NSString *key, id value)
{
    if (!key.length) return;
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             (__bridge CFPropertyListRef)value,
                             (__bridge CFStringRef)ZL_DOMAIN_STR);
    CFPreferencesAppSynchronize((__bridge CFStringRef)ZL_DOMAIN_STR);
    notify_post("com.zhenlingdongdao.reload");
}

void ZLPrefRemove(NSString *key)
{
    if (!key.length) return;
    CFPreferencesSetAppValue((__bridge CFStringRef)key, NULL,
                             (__bridge CFStringRef)ZL_DOMAIN_STR);
    CFPreferencesAppSynchronize((__bridge CFStringRef)ZL_DOMAIN_STR);
    notify_post("com.zhenlingdongdao.reload");
}

BOOL ZLPrefBool(NSString *key, BOOL fallback)
{
    id v = ZLPrefRead(key);
    return v ? [v boolValue] : fallback;
}

double ZLPrefNumber(NSString *key, double fallback)
{
    id v = ZLPrefRead(key);
    if (!v) return fallback;
    double d = [v doubleValue];
    return d;
}

NSInteger ZLPrefInt(NSString *key, NSInteger fallback)
{
    id v = ZLPrefRead(key);
    return v ? [v integerValue] : fallback;
}

void ZLPrefNotify(void)
{
    notify_post("com.zhenlingdongdao.reload");
}

NSInteger ZLMenuStyleIndex(void)
{
    id v = ZLPrefRead(@"notifystyle");
    if (v) return [v integerValue] == 1 ? 1 : 0;
    if (ZLPrefBool(@"styleMini", NO)) return 1;
    return 0;
}

#pragma mark - 行模型

@implementation ZLMenuRow

+ (instancetype)switchRow:(NSString *)title subtitle:(NSString *)sub key:(NSString *)key
{
    ZLMenuRow *r = [ZLMenuRow new];
    r.type = @"switch";
    r.title = title;
    r.subtitle = sub;
    r.key = key;
    return r;
}

+ (instancetype)navRow:(NSString *)title subtitle:(NSString *)sub detail:(Class)cls
{
    ZLMenuRow *r = [ZLMenuRow new];
    r.type = @"nav";
    r.title = title;
    r.subtitle = sub;
    r.detailClass = cls;
    return r;
}

+ (instancetype)buttonRow:(NSString *)title handler:(void (^)(ZLMenuRow *))handler
{
    ZLMenuRow *r = [ZLMenuRow new];
    r.type = @"button";
    r.title = title;
    r.handler = handler;
    return r;
}

+ (instancetype)dangerRow:(NSString *)title handler:(void (^)(ZLMenuRow *))handler
{
    ZLMenuRow *r = [ZLMenuRow new];
    r.type = @"danger";
    r.title = title;
    r.handler = handler;
    return r;
}

+ (instancetype)sliderRow:(NSString *)title key:(NSString *)key min:(double)mn max:(double)mx step:(double)st
{
    ZLMenuRow *r = [ZLMenuRow new];
    r.type = @"slider";
    r.title = title;
    r.key = key;
    r.minValue = mn;
    r.maxValue = mx;
    r.step = st;
    return r;
}

+ (instancetype)styleRow
{
    ZLMenuRow *r = [ZLMenuRow new];
    r.type = @"style";
    r.title = @"灵动岛样式";
    return r;
}

+ (instancetype)infoRow:(NSString *)title value:(NSString *)value
{
    ZLMenuRow *r = [ZLMenuRow new];
    r.type = @"info";
    r.title = title;
    r.value = value;
    return r;
}

@end

@implementation ZLToggleRow
@end

#pragma mark - 样式预览

@interface ZLStylePreview : UIControl
@property (nonatomic, assign) NSInteger styleIndex;   // 0 经典 1 迷你
@property (nonatomic, copy)   NSString *caption;
@property (nonatomic, assign) BOOL selectedStyle;
@end

@implementation ZLStylePreview

- (instancetype)initWithFrame:(CGRect)frame
{
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor clearColor];
        self.layer.cornerRadius = 14.0;
        self.layer.borderWidth = 1.0;
        self.layer.borderColor = [UIColor colorWithWhite:0.5 alpha:0.25].CGColor;
    }
    return self;
}

- (void)setSelectedStyle:(BOOL)selectedStyle
{
    _selectedStyle = selectedStyle;
    self.layer.borderWidth = selectedStyle ? 2.0 : 1.0;
    self.layer.borderColor = selectedStyle
        ? [UIColor colorWithRed:0.0 green:0.478 blue:1.0 alpha:1.0].CGColor
        : [UIColor colorWithWhite:0.5 alpha:0.25].CGColor;
}

- (void)drawRect:(CGRect)rect
{
    CGFloat w = CGRectGetWidth(rect);
    BOOL mini = (self.styleIndex == 1);

    // 手机屏幕底的深色圆角
    CGRect screen = CGRectMake(14, 12, w - 28, 56);
    UIBezierPath *sp = [UIBezierPath bezierPathWithRoundedRect:screen cornerRadius:12];
    [[UIColor colorWithWhite:0.11 alpha:1.0] setFill];
    [sp fill];

    // 灵动岛胶囊
    CGFloat pillW = mini ? 46 : 84;
    CGFloat pillH = mini ? 22 : 30;
    CGRect pill = CGRectMake(CGRectGetMidX(screen) - pillW / 2.0,
                             screen.origin.y + (mini ? 17 : 12),
                             pillW, pillH);
    UIBezierPath *pp = [UIBezierPath bezierPathWithRoundedRect:pill cornerRadius:pillH / 2.0];
    [[UIColor blackColor] setFill];
    [pp fill];

    if (!mini) {
        // 左侧头像
        CGRect head = CGRectMake(pill.origin.x + 6, pill.origin.y + 6, pillH - 12, pillH - 12);
        [[UIColor colorWithRed:0.20 green:0.78 blue:0.45 alpha:1.0] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:head] fill];
        // 两行文字
        [[UIColor colorWithWhite:1.0 alpha:0.9] setFill];
        UIBezierPath *l1 = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(head.origin.x + head.size.width + 6,
                                                                            pill.origin.y + 8,
                                                                            pillW - 52, 5) cornerRadius:2.5];
        [l1 fill];
        [[UIColor colorWithWhite:1.0 alpha:0.45] setFill];
        UIBezierPath *l2 = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(head.origin.x + head.size.width + 6,
                                                                            pill.origin.y + 17,
                                                                            pillW - 62, 4) cornerRadius:2.0];
        [l2 fill];
    } else {
        CGRect dot = CGRectMake(pill.origin.x + 6, pill.origin.y + 5, 12, 12);
        [[UIColor colorWithRed:0.20 green:0.78 blue:0.45 alpha:1.0] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:dot] fill];
        [[UIColor colorWithWhite:1.0 alpha:0.5] setFill];
        UIBezierPath *l = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(dot.origin.x + 17, pill.origin.y + 9, 16, 4) cornerRadius:2];
        [l fill];
    }

    // 说明文字
    NSDictionary *attrs = @{ NSFontAttributeName: [UIFont systemFontOfSize:13 weight:UIFontWeightMedium],
                             NSForegroundColorAttributeName: self.selectedStyle
                                ? [UIColor colorWithRed:0.0 green:0.478 blue:1.0 alpha:1.0]
                                : [UIColor labelColor] };
    CGSize ts = [self.caption sizeWithAttributes:attrs];
    [self.caption drawInRect:CGRectMake((w - ts.width) / 2.0, CGRectGetMaxY(screen) + 6, ts.width, ts.height)
              withAttributes:attrs];
}

- (void)setStyleIndex:(NSInteger)styleIndex
{
    _styleIndex = styleIndex;
    [self setNeedsDisplay];
}

- (void)setCaption:(NSString *)caption
{
    _caption = [caption copy];
    [self setNeedsDisplay];
}

@end

#pragma mark - 单元格

@class ZLMenuController;

@interface ZLMenuCell : UITableViewCell
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *subtitleLabel;
@property (nonatomic, strong) UILabel *valueLabel;
@property (nonatomic, strong) UISwitch *toggle;
@property (nonatomic, strong) UISlider *slider;
@property (nonatomic, strong) ZLStylePreview *classicView;
@property (nonatomic, strong) ZLStylePreview *miniView;
@property (nonatomic, weak)   ZLMenuController *owner;
@property (nonatomic, strong) ZLMenuRow *row;
- (void)configureWithRow:(ZLMenuRow *)row;
@end

@interface ZLMenuController () <UITableViewDataSource, UITableViewDelegate>
@end

@implementation ZLMenuCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier
{
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];

        _titleLabel = [[UILabel alloc] init];
        _titleLabel.font = [UIFont systemFontOfSize:17.0];
        _titleLabel.textColor = [UIColor labelColor];
        _titleLabel.adjustsFontSizeToFitWidth = YES;
        _titleLabel.minimumScaleFactor = 0.75;

        _subtitleLabel = [[UILabel alloc] init];
        _subtitleLabel.font = [UIFont systemFontOfSize:12.0];
        _subtitleLabel.textColor = [UIColor secondaryLabelColor];
        _subtitleLabel.numberOfLines = 2;

        _valueLabel = [[UILabel alloc] init];
        _valueLabel.font = [UIFont systemFontOfSize:14.0];
        _valueLabel.textColor = [UIColor secondaryLabelColor];
        _valueLabel.textAlignment = NSTextAlignmentRight;

        _toggle = [[UISwitch alloc] init];
        _toggle.transform = CGAffineTransformMakeScale(0.86, 0.86);

        _slider = [[UISlider alloc] init];
        _slider.continuous = YES;

        [self.contentView addSubview:_titleLabel];
        [self.contentView addSubview:_subtitleLabel];
        [self.contentView addSubview:_valueLabel];
        [self.contentView addSubview:_toggle];
        [self.contentView addSubview:_slider];
    }
    return self;
}

- (void)configureWithRow:(ZLMenuRow *)row
{
    self.row = row;
    BOOL isSwitch = [row.type isEqualToString:@"switch"];
    BOOL isSlider = [row.type isEqualToString:@"slider"];
    BOOL isStyle  = [row.type isEqualToString:@"style"];

    self.titleLabel.hidden = isStyle;
    self.subtitleLabel.hidden = isStyle || !row.subtitle.length;
    self.toggle.hidden = !isSwitch;
    self.slider.hidden = !isSlider;
    self.valueLabel.hidden = isSwitch || isStyle;
    self.classicView.hidden = !isStyle;
    self.miniView.hidden = !isStyle;

    self.titleLabel.text = row.title;
    self.subtitleLabel.text = row.subtitle;
    self.valueLabel.text = nil;

    // 基础样式复位（cell 复用时会带着上一行的颜色/对齐）
    self.titleLabel.textColor = [UIColor labelColor];
    self.titleLabel.textAlignment = NSTextAlignmentLeft;
    self.titleLabel.font = [UIFont systemFontOfSize:17.0];

    self.accessoryType = UITableViewCellAccessoryNone;
    if ([row.type isEqualToString:@"nav"]) self.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    if ([row.type isEqualToString:@"info"]) self.accessoryType = UITableViewCellAccessoryNone;
    if ([row.type isEqualToString:@"button"] || [row.type isEqualToString:@"danger"]) {
        self.accessoryType = UITableViewCellAccessoryNone;
        self.selectionStyle = UITableViewCellSelectionStyleDefault;
    } else {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
    }

    if (isSwitch) {
        BOOL def = row.value ? [row.value boolValue] : NO;
        id cur = ZLPrefRead(row.key);
        self.toggle.on = cur ? [cur boolValue] : def;
        [self.toggle removeTarget:self action:@selector(zlToggleChanged:) forControlEvents:UIControlEventValueChanged];
        [self.toggle addTarget:self action:@selector(zlToggleChanged:) forControlEvents:UIControlEventValueChanged];
    } else if (isSlider) {
        double fallback = row.value ? [row.value doubleValue] : row.minValue;
        double v = ZLPrefNumber(row.key, fallback);
        self.slider.minimumValue = row.minValue;
        self.slider.maximumValue = row.maxValue;
        self.slider.value = v;
        [self.slider removeTarget:self action:@selector(zlSliderChanged:) forControlEvents:UIControlEventValueChanged];
        [self.slider addTarget:self action:@selector(zlSliderChanged:) forControlEvents:UIControlEventValueChanged];
        [self.slider addTarget:self action:@selector(zlSliderEnded:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside];
        self.valueLabel.text = [self zlSliderText:v];
    } else if ([row.type isEqualToString:@"button"]) {
        self.titleLabel.textColor = [UIColor colorWithRed:0.0 green:0.478 blue:1.0 alpha:1.0];
        self.titleLabel.textAlignment = NSTextAlignmentCenter;
        self.titleLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightRegular];
    } else if ([row.type isEqualToString:@"danger"]) {
        self.titleLabel.textColor = [UIColor systemRedColor];
        self.titleLabel.textAlignment = NSTextAlignmentCenter;
        self.titleLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightRegular];
    } else {
        if ([row.type isEqualToString:@"info"]) {
            self.valueLabel.text = row.value;
        } else if ([row.type isEqualToString:@"nav"]) {
            self.valueLabel.text = row.value && [row.value isKindOfClass:[NSString class]] ? row.value : nil;
        }
    }

    if (isStyle) {
        [self zlSetupStyleViews];
        self.classicView.selectedStyle = (ZLMenuStyleIndex() == 0);
        self.miniView.selectedStyle = (ZLMenuStyleIndex() == 1);
    }
}

- (NSString *)zlSliderText:(double)v
{
    if (self.row.valueText) return self.row.valueText(v);
    if (self.row.step >= 1.0) return [NSString stringWithFormat:@"%.0f", v];
    return [NSString stringWithFormat:@"%.1f", v];
}

- (void)zlToggleChanged:(UISwitch *)sw
{
    if (self.row.onToggle) {
        self.row.onToggle(sw.on);
    } else if (self.row.key.length) {
        ZLPrefWrite(self.row.key, @(sw.on));
    }
    [self.owner reloadMenu];
}

- (void)zlSliderChanged:(UISlider *)sl
{
    if (!self.row.key.length) return;
    double step = self.row.step > 0 ? self.row.step : 0.1;
    double v = round(sl.value / step) * step;
    sl.value = v;
    self.valueLabel.text = [self zlSliderText:v];
    ZLPrefWrite(self.row.key, @(v));
}

- (void)zlSliderEnded:(UISlider *)sl
{
    if (self.row.key.length) ZLPrefWrite(self.row.key, @(sl.value));
}

- (void)zlSetupStyleViews
{
    if (self.classicView) return;
    self.classicView = [[ZLStylePreview alloc] initWithFrame:CGRectZero];
    self.classicView.styleIndex = 0;
    self.classicView.caption = @"经典";
    self.miniView = [[ZLStylePreview alloc] initWithFrame:CGRectZero];
    self.miniView.styleIndex = 1;
    self.miniView.caption = @"迷你";
    [self.contentView addSubview:self.classicView];
    [self.contentView addSubview:self.miniView];
    [self.classicView addTarget:self action:@selector(zlPickStyle0) forControlEvents:UIControlEventTouchUpInside];
    [self.miniView addTarget:self action:@selector(zlPickStyle1) forControlEvents:UIControlEventTouchUpInside];
}

- (void)zlPickStyle0 { [self zlPickStyle:0]; }
- (void)zlPickStyle1 { [self zlPickStyle:1]; }

- (void)zlPickStyle:(NSInteger)idx
{
    ZLPrefWrite(@"notifystyle", @(idx));
    // 同步旧的三个开关，避免老逻辑误判
    ZLPrefWrite(@"styleStandard", @(idx == 0));
    ZLPrefWrite(@"styleCompact", @NO);
    ZLPrefWrite(@"styleMini", @(idx == 1));
    self.classicView.selectedStyle = (idx == 0);
    self.miniView.selectedStyle = (idx == 1);
    [self.owner reloadMenu];
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.contentView.bounds);
    CGFloat pad = 16.0;
    BOOL isStyle = [self.row.type isEqualToString:@"style"];
    BOOL isSlider = [self.row.type isEqualToString:@"slider"];
    BOOL centered = [self.row.type isEqualToString:@"button"] || [self.row.type isEqualToString:@"danger"];

    if (isStyle) {
        CGFloat top = 10.0;
        CGFloat gap = 12.0;
        CGFloat cw = (w - pad * 2 - gap) / 2.0;
        self.classicView.frame = CGRectMake(pad, top, cw, 92);
        self.miniView.frame = CGRectMake(pad + cw + gap, top, cw, 92);
        return;
    }

    if (centered) {
        self.titleLabel.frame = CGRectMake(pad, 0, w - pad * 2, CGRectGetHeight(self.contentView.bounds));
        return;
    }

    if (isSlider) {
        CGFloat lw = w - pad * 2 - 60;
        self.titleLabel.frame = CGRectMake(pad, 8, lw, 24);
        self.valueLabel.frame = CGRectMake(w - pad - 56, 8, 56, 24);
        self.slider.frame = CGRectMake(pad, 36, w - pad * 2, 30);
        return;
    }

    BOOL hasSub = !self.subtitleLabel.hidden;
    CGFloat rightW = 0;
    if (!self.toggle.hidden) rightW = 58;
    else if (self.valueLabel.text.length) rightW = 96;
    else if (self.accessoryType == UITableViewCellAccessoryDisclosureIndicator) rightW = 8;

    CGFloat h = CGRectGetHeight(self.contentView.bounds);
    self.titleLabel.frame = CGRectMake(pad, hasSub ? 8 : 0, w - pad * 2 - rightW, hasSub ? 24 : h);
    if (hasSub) self.subtitleLabel.frame = CGRectMake(pad, 30, w - pad * 2 - rightW, 16);
    self.toggle.center = CGPointMake(w - pad - CGRectGetWidth(self.toggle.bounds) / 2.0, h / 2.0);
    self.valueLabel.frame = CGRectMake(w - pad - rightW, 0, rightW, h);
}

@end

#pragma mark - 菜单控制器

@implementation ZLMenuController

- (instancetype)init
{
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        _sections = [NSMutableArray array];
    }
    return self;
}

- (UIColor *)cardColor { return [UIColor secondarySystemGroupedBackgroundColor]; }

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.tableView.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 16, 0, 16);
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [self.tableView registerClass:[ZLMenuCell class] forCellReuseIdentifier:@"zlcell"];
    [self buildMenu];
    if (self.showsHeaderCard) {
        self.tableView.tableHeaderView = [self zlHeaderCard];
    }
}

- (UIView *)zlHeaderCard
{
    UIView *wrap = [[UIView alloc] initWithFrame:CGRectMake(0, 0, CGRectGetWidth(self.view.bounds), 124)];
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(16, 12, CGRectGetWidth(wrap.bounds) - 32, 100)];
    card.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    card.layer.cornerRadius = 16.0;
    card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [wrap addSubview:card];

    // 小灵动岛示意
    UIView *pill = [[UIView alloc] initWithFrame:CGRectMake(18, 20, 92, 30)];
    pill.backgroundColor = [UIColor blackColor];
    pill.layer.cornerRadius = 15.0;
    [card addSubview:pill];
    UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(8, 8, 14, 14)];
    dot.backgroundColor = [UIColor colorWithRed:0.20 green:0.78 blue:0.45 alpha:1.0];
    dot.layer.cornerRadius = 7.0;
    [pill addSubview:dot];
    UIView *l1 = [[UIView alloc] initWithFrame:CGRectMake(28, 9, 54, 5)];
    l1.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.9];
    l1.layer.cornerRadius = 2.5;
    [pill addSubview:l1];
    UIView *l2 = [[UIView alloc] initWithFrame:CGRectMake(28, 18, 42, 4)];
    l2.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.45];
    l2.layer.cornerRadius = 2.0;
    [pill addSubview:l2];

    UILabel *name = [[UILabel alloc] initWithFrame:CGRectMake(124, 18, 180, 26)];
    name.text = @"真灵动岛";
    name.font = [UIFont systemFontOfSize:20 weight:UIFontWeightBold];
    [card addSubview:name];

    UILabel *ver = [[UILabel alloc] initWithFrame:CGRectMake(124, 46, 220, 18)];
    NSString *v = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    ver.text = [NSString stringWithFormat:@"版本 %@ · 原生灵动岛通知", v ?: @"1.0"];
    ver.font = [UIFont systemFontOfSize:12];
    ver.textColor = [UIColor secondaryLabelColor];
    [card addSubview:ver];

    UILabel *state = [[UILabel alloc] initWithFrame:CGRectMake(18, 64, 200, 20)];
    BOOL on = ZLPrefBool(@"enabled", YES);
    state.text = on ? @"● 已开启" : @"○ 已关闭";
    state.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    state.textColor = on ? [UIColor systemGreenColor] : [UIColor secondaryLabelColor];
    [card addSubview:state];

    return wrap;
}

- (void)buildMenu { }

- (void)reloadMenu
{
    [self.sections removeAllObjects];
    [self buildMenu];
    if (self.showsHeaderCard) self.tableView.tableHeaderView = [self zlHeaderCard];
    [self.tableView reloadData];
}

- (void)addSection:(NSString *)header footer:(NSString *)footer rows:(NSArray *)rows
{
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    if (header.length) d[@"header"] = header;
    if (footer.length) d[@"footer"] = footer;
    d[@"rows"] = rows ?: @[];
    [self.sections addObject:d];
}

- (void)pushControllerNamed:(NSString *)className
{
    Class cls = NSClassFromString(className);
    if (!cls) return;
    UIViewController *vc = [[cls alloc] init];
    if (!vc) return;
    [self.navigationController pushViewController:vc animated:YES];
}

#pragma mark 数据源

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return (NSInteger)self.sections.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    NSArray *rows = self.sections[section][@"rows"];
    return (NSInteger)rows.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    return self.sections[section][@"header"];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    return self.sections[section][@"footer"];
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath
{
    ZLMenuRow *row = self.sections[indexPath.section][@"rows"][indexPath.row];
    if ([row.type isEqualToString:@"style"]) return 112.0;
    if ([row.type isEqualToString:@"slider"]) return 76.0;
    if ([row.type isEqualToString:@"button"] || [row.type isEqualToString:@"danger"]) return 46.0;
    if (row.subtitle.length) return 56.0;
    return 48.0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    ZLMenuRow *row = self.sections[indexPath.section][@"rows"][indexPath.row];
    ZLMenuCell *cell = [tableView dequeueReusableCellWithIdentifier:@"zlcell" forIndexPath:indexPath];
    cell.owner = self;
    [cell configureWithRow:row];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    ZLMenuRow *row = self.sections[indexPath.section][@"rows"][indexPath.row];

    if (row.handler) {
        row.handler(row);
        [self reloadMenu];
        return;
    }
    if ([row.type isEqualToString:@"nav"]) {
        Class cls = row.detailClass;
        if (!cls && [row.value isKindOfClass:[NSString class]]) cls = NSClassFromString(row.value);
        if ([cls isSubclassOfClass:[UIViewController class]]) {
            [self.navigationController pushViewController:[[cls alloc] init] animated:YES];
        }
        return;
    }
}

@end
