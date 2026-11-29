include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = ZhenPrefs

ZhenPrefs_FILES = ZLRootListController.m ZLAppPickerController.m
ZhenPrefs_INSTALL_PATH = /Library/PreferenceBundles
ZhenPrefs_FRAMEWORKS = UIKit Foundation
ZhenPrefs_PRIVATE_FRAMEWORKS = Preferences
ZhenPrefs_CFLAGS = -fobjc-arc -Wno-objc-method-access -Wno-deprecated-declarations

include $(THEOS_MAKE_PATH)/bundle.mk
