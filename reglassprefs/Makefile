TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = ReglassPrefs
ReglassPrefs_FILES = RGRootListController.m RGAppsController.m RGColourCell.m
ReglassPrefs_FRAMEWORKS = UIKit
ReglassPrefs_PRIVATE_FRAMEWORKS = Preferences
ReglassPrefs_INSTALL_PATH = /Library/PreferenceBundles
ReglassPrefs_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/bundle.mk
