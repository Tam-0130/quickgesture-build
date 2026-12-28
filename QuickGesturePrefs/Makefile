include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = QuickGesturePrefs
QuickGesturePrefs_INSTALL_PATH = /Library/PreferenceBundles
QuickGesturePrefs_FILES = QGPrefsConfig.m QGPrefCells.m QGRootListController.m QGGestureListController.m QGCornerListController.m QGSegmentEditController.m QGActionEditorController.m QGAppListController.m QGIconGestureListController.m QGSystemActionListController.m
QuickGesturePrefs_CFLAGS = -fobjc-arc
ifeq ($(QG_DEBUG),1)
QuickGesturePrefs_CFLAGS += -DQG_DEBUG=1
endif
QuickGesturePrefs_FRAMEWORKS = UIKit MobileCoreServices
QuickGesturePrefs_PRIVATE_FRAMEWORKS = Preferences

include $(THEOS_MAKE_PATH)/bundle.mk
