TARGET := iphone:clang:latest:12.0
ARCHS = arm64

include $(THEOS)/makefiles/common.mk

TOOL_NAME = sonfbctl

sonfbctl_FILES = main.m
sonfbctl_CFLAGS = -fobjc-arc
sonfbctl_CODESIGN_FLAGS = -Sentitlements.plist
sonfbctl_INSTALL_PATH = /usr/local/bin
sonfbctl_INSTALL_FLAGS = -o root -g wheel -m 4755
sonfbctl_FRAMEWORKS = Security

include $(THEOS_MAKE_PATH)/tool.mk

after-install::
	install.exec "chown root:wheel /Library/MobileSubstrate/DynamicLibraries/SonFBTweak.dylib /Library/MobileSubstrate/DynamicLibraries/SonFBTweak.plist || true"
	install.exec "chmod 644 /Library/MobileSubstrate/DynamicLibraries/SonFBTweak.plist || true"
