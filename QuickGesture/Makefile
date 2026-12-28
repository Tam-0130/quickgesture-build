INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = QuickGesture
QuickGesture_FILES = Tweak.x
QuickGesture_CFLAGS = -fobjc-arc
ifeq ($(QG_DEBUG),1)
QuickGesture_CFLAGS += -DQG_DEBUG=1
endif
QuickGesture_FRAMEWORKS = UIKit
QuickGesture_LDFLAGS = -lsqlite3

include $(THEOS_MAKE_PATH)/tweak.mk
