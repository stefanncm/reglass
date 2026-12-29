TARGET := iphone:clang:16.5:15.0
ARCHS = arm64

include $(THEOS)/makefiles/common.mk

TOOL_NAME = reglass-vpn
reglass-vpn_FILES = main.m
reglass-vpn_CFLAGS = -fobjc-arc
reglass-vpn_FRAMEWORKS = Foundation
reglass-vpn_CODESIGN_FLAGS = -Sentitlements.plist
reglass-vpn_INSTALL_PATH = /usr/libexec

include $(THEOS_MAKE_PATH)/tool.mk
