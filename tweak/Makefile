TARGET := iphone:clang:latest:16.0
ARCHS := arm64
FINALPACKAGE := 1

XZ_VERSION := $(or $(shell cat ../version.txt 2>/dev/null),0.0.0)
PACKAGE_VERSION := $(XZ_VERSION)

include $(THEOS)/makefiles/common.mk

TWEAK_NAME := ximztok

ximztok_FILES := $(shell find Sources -name '*.m' -o -name '*.x' | sort)
ximztok_CFLAGS := -fobjc-arc -ISources -DXZ_VERSION=\"$(XZ_VERSION)\" -Werror
ximztok_FRAMEWORKS := UIKit QuartzCore CoreText UniformTypeIdentifiers LocalAuthentication Photos
ximztok_LOGOS_DEFAULT_GENERATOR := internal

include $(THEOS_MAKE_PATH)/tweak.mk
