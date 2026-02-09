TARGET := iphone:clang:latest:12.0
ARCHS = arm64
THEOS_PACKAGE_INSTALL_PREFIX = /var/jb

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = SonFBTweak

SonFBTweak_FILES = Tweak.xm
SonFBTweak_CFLAGS = -fobjc-arc
SonFBTweak_PLIST_FILES = SonFBTweak.plist
SonFBTweak_FRAMEWORKS = Security

include $(THEOS_MAKE_PATH)/tweak.mk
