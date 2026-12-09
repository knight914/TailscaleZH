TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e

TWEAK_NAME = TailscaleZH
TailscaleZH_FILES = Tweak.xm
TailscaleZH_CFLAGS = -fobjc-arc -ITableData

include $(THEOS)/makefiles/common.mk
include $(THEOS_MAKE_PATH)/tweak.mk

after-install::
	install.exec "killall -9 Tailscale 2>/dev/null || true"