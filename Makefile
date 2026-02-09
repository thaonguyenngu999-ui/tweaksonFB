TARGET := iphone:clang:latest:12.0
ARCHS = arm64
INSTALL_TARGET_PROCESSES = SonFB

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = SonFB

SonFB_FILES = main.m XXAppDelegate.m XXRootViewController.m XXSonInfoViewController.m
SonFB_FRAMEWORKS = UIKit CoreGraphics
SonFB_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/application.mk
SUBPROJECTS += sonfbctl SonFBTweak
include $(THEOS_MAKE_PATH)/aggregate.mk
