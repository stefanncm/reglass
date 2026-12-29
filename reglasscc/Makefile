TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = ReglassRecorder
ReglassRecorder_FILES = RGRecorderModule.m
ReglassRecorder_FRAMEWORKS = UIKit
ReglassRecorder_PRIVATE_FRAMEWORKS = ControlCenterUIKit
ReglassRecorder_INSTALL_PATH = /Library/ControlCenter/Bundles
ReglassRecorder_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/bundle.mk
