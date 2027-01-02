TARGET := iphone:clang:16.5:15.0
# A12 and newer need the new arm64e ABI, which only Xcode on macOS makes. Packages to install come
# from the GitHub workflow; a Linux build is only a compile check.
ARCHS = arm64 arm64e
INSTALL_TARGET_PROCESSES = SpringBoard
THEOS_PACKAGE_SCHEME ?= rootless

include $(THEOS)/makefiles/common.mk

RG_VERSION := $(shell sed -n 's/^Version: //p' control)

TWEAK_NAME = Reglass
Reglass_FILES = Tweak.x RGPrefs.m RGGuard.m RGHome.m RGRecord.m RGTaps.m RGHomeGlass.x RGConnectivityPopup.x RGGlass.m RGControls.x RGMenus.x RGTextMenu.x RGKeyboard.x RGAlerts.x RGText.x RGChoices.x RGShare.x RGSearch.x RGLockClock.x RGPoster.x RGHomePops.x RGPower.x RGEdit.x RGBlocks.x RGConnectivityPopup.x RGPlaces.c RGGlyph.c RGDisplay.x RGPhoto.x RGPhotoEdit.x RGShot.x RGPhotoTall.x RGPhotoSlider.x RGPhotoShare.x RGPhotoMenu.x RGBlue.x RGIcons.m RGIconSize.m RGStretch.c RGDigits.c RGIconArt.c
Reglass_CFLAGS = -fobjc-arc -O2 -DRG_VERSION='"$(RG_VERSION)"'
Reglass_FRAMEWORKS = UIKit QuartzCore CoreGraphics

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += reglassprefs reglassrestart reglassvpn
include $(THEOS_MAKE_PATH)/aggregate.mk

# This one runs as root, whoever starts it (it only listens to SpringBoard).
before-package::
	$(ECHO_NOTHING)find "$(THEOS_STAGING_DIR)" -name reglass-restart -type f -exec chmod 4755 {} +$(ECHO_END)
