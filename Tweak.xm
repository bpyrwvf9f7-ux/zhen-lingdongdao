//
//  Tweak.xm
//  真灵动岛 / ZhenLingDongDao
//
//  注入 SpringBoard：
//  1) 挂进系统灵动岛容器 SBSystemApertureViewController
//  2) 拦截选中 App 的通知
//
//  注意：iOS 16.1 的横幅呈现方法是
//      -[SBNotificationBannerDestination postNotificationRequest:]
//      -[SBNotificationBannerDestination modifyNotificationRequest:]
//  而不是 -presentNotificationRequest:（后者在 16.x 上不存在）。
//  这里按优先级逐个 hook，每个目标独立的 orig 指针，且只 hook 返回 void 的方法。
//

#import <substrate.h>
#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <notify.h>
#import <objc/runtime.h>
#import <unistd.h>

#import "ZLIslandManager.h"
#import "ZLPrefs.h"

#pragma mark - 公共处理

static BOOL ZLHandleRequest(id request)
{
    if (!request) return NO;
    BOOL taken = NO;
    @try {
        taken = [[ZLIslandManager shared] handleNotificationRequest:request];
    } @catch (NSException *e) {
        ZLFileLog(@"handle exception: %@", e.reason);
    }
    return taken;
}

static BOOL ZLIsVoidReturn(Method m)
{
    const char *t = method_getTypeEncoding(m);
    return t && t[0] == 'v';
}

#pragma mark - 系统灵动岛容器

static void (*ZLOrig_viewDidLoad)(id, SEL);
static void ZLHook_viewDidLoad(id self, SEL _cmd)
{
    if (ZLOrig_viewDidLoad) ZLOrig_viewDidLoad(self, _cmd);
    ZLFileLog(@"aperture viewDidLoad -> attach");
    [[ZLIslandManager shared] attachToSystemAperture:self];
}

static BOOL (*ZLOrig_isExpanded)(id, SEL);
static BOOL ZLHook_isExpanded(id self, SEL _cmd)
{
    BOOL r = ZLOrig_isExpanded ? ZLOrig_isExpanded(self, _cmd) : NO;
    [[ZLIslandManager shared] systemApertureExpanded:r];
    return r;
}

#pragma mark - 通知 hook 槽（1 参）

#define ZL_SLOT(n)                                                              \
    static void (*ZLOrig##n)(id, SEL, id);                                      \
    static void ZLHookSlot##n(id self, SEL _cmd, id request)                    \
    {                                                                           \
        if (ZLHandleRequest(request)) {                                         \
            ZLFileLog(@"taken by -%@", NSStringFromSelector(_cmd));             \
            return;                                                             \
        }                                                                       \
        if (ZLOrig##n) ZLOrig##n(self, _cmd, request);                          \
    }

ZL_SLOT(1)
ZL_SLOT(2)
ZL_SLOT(3)
ZL_SLOT(4)
ZL_SLOT(5)
ZL_SLOT(6)
ZL_SLOT(7)
ZL_SLOT(8)

#pragma mark - 通知 hook 槽（2 参）

static void (*ZLOrigP2A)(id, SEL, id, id);
static void ZLHookP2A(id self, SEL _cmd, id first, id second)
{
    if (ZLHandleRequest(second)) {
        ZLFileLog(@"taken by -%@ (2nd arg)", NSStringFromSelector(_cmd));
        return;
    }
    if (ZLOrigP2A) ZLOrigP2A(self, _cmd, first, second);
}

#pragma mark - 安装

static void ZLHook1Arg(Class cls, NSString *selName, int slot)
{
    if (!cls) return;
    SEL sel = NSSelectorFromString(selName);
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) { ZLFileLog(@"miss %s -%@", class_getName(cls), selName); return; }
    if (method_getNumberOfArguments(m) != 3) {
        ZLFileLog(@"skip %s -%@ (argc=%u)", class_getName(cls), selName,
                  method_getNumberOfArguments(m));
        return;
    }
    if (!ZLIsVoidReturn(m)) {
        ZLFileLog(@"skip %s -%@ (non-void return)", class_getName(cls), selName);
        return;
    }

    IMP hook = NULL;
    IMP *origp = NULL;
    switch (slot) {
        case 1: hook = (IMP)ZLHookSlot1; origp = (IMP *)&ZLOrig1; break;
        case 2: hook = (IMP)ZLHookSlot2; origp = (IMP *)&ZLOrig2; break;
        case 3: hook = (IMP)ZLHookSlot3; origp = (IMP *)&ZLOrig3; break;
        case 4: hook = (IMP)ZLHookSlot4; origp = (IMP *)&ZLOrig4; break;
        case 5: hook = (IMP)ZLHookSlot5; origp = (IMP *)&ZLOrig5; break;
        case 6: hook = (IMP)ZLHookSlot6; origp = (IMP *)&ZLOrig6; break;
        case 7: hook = (IMP)ZLHookSlot7; origp = (IMP *)&ZLOrig7; break;
        case 8: hook = (IMP)ZLHookSlot8; origp = (IMP *)&ZLOrig8; break;
        default: return;
    }
    MSHookMessageEx(cls, sel, hook, origp);
    ZLFileLog(@"HOOKED %s -%@", class_getName(cls), selName);
}

static void ZLInstallNotificationHooks(void)
{
    // 优先级从上到下：越靠前越接近"横幅要显示"这一步
    ZLHook1Arg(objc_getClass("SBNotificationBannerDestination"), @"postNotificationRequest:", 1);
    ZLHook1Arg(objc_getClass("SBNotificationBannerDestination"), @"modifyNotificationRequest:", 2);
    ZLHook1Arg(objc_getClass("NCNotificationDispatcher"), @"_willPostNotificationRequest:", 3);
    ZLHook1Arg(objc_getClass("NCNotificationDispatcher"), @"_didPostNotificationRequest:", 4);
    ZLHook1Arg(objc_getClass("NCNotificationAlertQueue"), @"postNotificationRequest:", 5);
    ZLHook1Arg(objc_getClass("NCNotificationAlertQueue"), @"modifyNotificationRequest:", 6);
    ZLHook1Arg(objc_getClass("SBNotificationBannerDestination"), @"_publishDidPresentBannerForNotificationRequest:", 7);
    ZLHook1Arg(objc_getClass("SBNotificationCarPlayDestination"), @"postNotificationRequest:", 8);

    // 2 参：-destination:willPresentNotificationRequest:
    Class disp = objc_getClass("NCNotificationDispatcher");
    if (disp) {
        SEL sel = NSSelectorFromString(@"destination:willPresentNotificationRequest:");
        Method m = class_getInstanceMethod(disp, sel);
        if (m && method_getNumberOfArguments(m) == 4 && ZLIsVoidReturn(m)) {
            MSHookMessageEx(disp, sel, (IMP)ZLHookP2A, (IMP *)&ZLOrigP2A);
            ZLFileLog(@"HOOKED NCNotificationDispatcher -destination:willPresentNotificationRequest:");
        }
    }
}

static void ZLInstallAperture(void)
{
    Class ap = objc_getClass("SBSystemApertureViewController");
    if (!ap) { ZLFileLog(@"SBSystemApertureViewController NOT FOUND"); return; }
    MSHookMessageEx(ap, @selector(viewDidLoad), (IMP)ZLHook_viewDidLoad, (IMP *)&ZLOrig_viewDidLoad);
    if (class_getInstanceMethod(ap, @selector(isExpanded))) {
        MSHookMessageEx(ap, @selector(isExpanded), (IMP)ZLHook_isExpanded, (IMP *)&ZLOrig_isExpanded);
    }
    ZLFileLog(@"hooked SBSystemApertureViewController");
}

#pragma mark - 入口

#pragma mark - 原生灵动岛：捕获 SBSystemApertureController

static id gApertureController = nil;

id ZLApertureController(void)
{
    if (gApertureController) return gApertureController;

    Class cls = objc_getClass("SBSystemApertureController");
    if (!cls) { ZLFileLog(@"[native] SBSystemApertureController 不存在"); return nil; }

    // 常见单例入口逐个试
    NSArray *singles = @[@"sharedInstance", @"sharedController", @"sharedSystemApertureController"];
    for (NSString *name in singles) {
        SEL sel = NSSelectorFromString(name);
        if (![cls respondsToSelector:sel]) continue;
        @try {
            id v = ((id (*)(id, SEL))objc_msgSend)((id)cls, sel);
            if (v) {
                gApertureController = v;
                ZLFileLog(@"[native] 通过 +%@ 拿到 controller: %@", name, v);
                break;
            }
        } @catch (NSException *e) {
            ZLFileLog(@"[native] +%@ 异常: %@", name, e.reason);
        }
    }
    return gApertureController;
}

// 实例创建时抓一次（SpringBoard 启动早期就会建）
static id (*ZLOrig_sacInit)(id, SEL);
static id ZLHook_sacInit(id self, SEL _cmd)
{
    id r = ZLOrig_sacInit ? ZLOrig_sacInit(self, _cmd) : self;
    if (r) {
        gApertureController = r;
        ZLFileLog(@"[native] 捕获到 SBSystemApertureController 实例: %@", r);
        [[ZLIslandManager shared] setApertureController:r];
    }
    return r;
}

// 1.9.67：系统把点岛交给 SAUIElementViewController 的 -handleTap:，再由它去展开；
// 直接接管这个入口，自己的 element 被点时拉起对应 App。
static void (*ZLOrig_handleTap)(id, SEL, id);
static void ZLHook_handleTap(id self, SEL _cmd, id sender)
{
    id prov = nil;
    @try { prov = [self valueForKey:@"_elementViewProvider"]; } @catch (NSException *e) {}
    Class pc = objc_getClass("ZLApertureElementProvider");
    if (pc && prov && [prov isKindOfClass:pc]) {
        Class ec = objc_getClass("ZLApertureElement");
        SEL sh = NSSelectorFromString(@"shared");
        id el = (ec && [ec respondsToSelector:sh]) ? ((id(*)(id,SEL))objc_msgSend)(ec, sh) : nil;
        SEL ht = NSSelectorFromString(@"zlHandleTap:");
        if (el && [el respondsToSelector:ht]) {
            ((void(*)(id,SEL,id))objc_msgSend)(el, ht, nil);
            return;
        }
    }
    if (ZLOrig_handleTap) ZLOrig_handleTap(self, _cmd, sender);
}

static void ZLInstallApertureControllerHook(void)
{
    Class cls = objc_getClass("SBSystemApertureController");
    if (!cls) return;
    MSHookMessageEx(cls, @selector(init), (IMP)ZLHook_sacInit, (IMP *)&ZLOrig_sacInit);
    Class vcls = objc_getClass("SAUIElementViewController");
    if (vcls) MSHookMessageEx(vcls, @selector(handleTap:), (IMP)ZLHook_handleTap, (IMP *)&ZLOrig_handleTap);
    ZLFileLog(@"[native] hooked SBSystemApertureController -init");
}

%ctor
{
    @autoreleasepool {
        ZLFileLog(@"==== loaded pid=%d ====", getpid());
        [[ZLPrefs shared] reload];
        // 1.9.102：原生模式（默认）完全不插手，通知由系统原生灵动岛自己呈现
        if ([ZLPrefs shared].customIsland) {
            ZLInstallAperture();
            ZLInstallNotificationHooks();
            ZLInstallApertureControllerHook();
            ZLApertureController();
        } else {
            ZLFileLog(@"[native] customIsland=NO，通知全部交回系统原生灵动岛");
        }

        static int testTok = -1;
        notify_register_dispatch("com.zhenlingdongdao.test", &testTok, dispatch_get_main_queue(), ^(int t) {
            ZLFileLog(@"test trigger");
            [[ZLIslandManager shared] testShow];
        });

        static int reloadTok = -1;
        notify_register_dispatch("com.zhenlingdongdao.reload", &reloadTok, dispatch_get_main_queue(), ^(int t) {
            ZLFileLog(@"reload prefs");
            [[ZLIslandManager shared] reloadPrefs];
        });
    }
}
