TARGET := iphone:clang:16.5:16.5

include $(THEOS)/makefiles/common.mk

SUBPROJECTS += QuickGesture QuickGesturePrefs
include $(THEOS_MAKE_PATH)/aggregate.mk
