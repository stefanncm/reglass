TARGET := iphone:clang:16.5:15.0
ARCHS = arm64

include $(THEOS)/makefiles/common.mk

TOOL_NAME = reglass-restart
reglass-restart_FILES = main.c
reglass-restart_CODESIGN_FLAGS = -Sentitlements.plist
reglass-restart_INSTALL_PATH = /usr/libexec

include $(THEOS_MAKE_PATH)/tool.mk
