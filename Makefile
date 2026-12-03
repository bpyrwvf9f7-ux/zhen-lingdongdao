# 真灵动岛 / ZhenLingDongDao
# 默认按 rootless（Dopamine）打包；rootful 用 make package THEOS_PACKAGE_SCHEME=
export THEOS_PACKAGE_SCHEME = rootless

TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e

INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = ZhenLingDongDao

ZhenLingDongDao_FILES = Tweak.xm ZLIslandManager.m ZLPrefs.m ZLApertureElement.m
ZhenLingDongDao_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-objc-method-access
ZhenLingDongDao_FRAMEWORKS = UIKit Foundation QuartzCore AudioToolbox

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += Preferences
include $(THEOS_MAKE_PATH)/aggregate.mk

after-install::
	install.exec "killall -9 SpringBoard"
