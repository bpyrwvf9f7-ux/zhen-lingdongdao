include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = ZhenPrefs

ZhenPrefs_FILES = ZLRootListController.m ZLAppPickerController.m ZLMenuKit.m \
	ZLParamController.m ZLArchiveController.m ZLToolsController.m ZLSelectController.m
ZhenPrefs_INSTALL_PATH = /Library/PreferenceBundles
ZhenPrefs_FRAMEWORKS = UIKit Foundation
# 注意：不要写 ZhenPrefs_PRIVATE_FRAMEWORKS = Preferences。
# iPhoneOS.sdk 里没有 Preferences.framework 的 tbd，硬链接会报
#   ld: framework 'Preferences' not found
# PSListController / PSSpecifier 这些符号运行时由 Preferences 进程提供，
# 用 dynamic_lookup 即可。
ZhenPrefs_LDFLAGS = -undefined dynamic_lookup
ZhenPrefs_CFLAGS = -fobjc-arc -Wno-objc-method-access -Wno-deprecated-declarations

include $(THEOS_MAKE_PATH)/bundle.mk
