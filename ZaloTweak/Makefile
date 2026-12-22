TARGET := iphone:clang:latest:15.1
ARCHS := arm64
THEOS_PACKAGE_SCHEME ?= rootless
include $(THEOS)/makefiles/common.mk

TWEAK_NAME = ZaloPV
ZaloPV_FILES = src/PVLog.m src/PVAudioTap.c src/PVRecorder.m src/PVAutoReply.m src/PVCallUI.m src/PVBook.m src/PVBookUI.m src/PVAntiRecall.m src/PVMedia.m src/Tweak.xm src/PVRebind.c
ZaloPV_FILES += src/PVAlbum.m src/PVClip.m src/PVPreview.m src/PVListen.m src/PVShare.m src/PVRemux.c src/PVBizPlus.m src/PVFont.m src/PVExtras.m src/PVGlass.m src/PVStyle.m src/PVSurfaces.m src/PVInk.m src/PVMenu.m src/PVUtility.m src/PVVoice.m src/PVComposer.m src/PVHidden.m src/PVTranslate.m src/PVAccounts.m src/PVCallGuard.m src/PVKeep.m src/PVCrash.m
ZaloPV_CFLAGS = -fobjc-arc -Wno-unused-function -Wno-deprecated-declarations
ifneq ($(wildcard $(CURDIR)/../build/iphoneos/lib/libavformat.a),)
ZaloPV_CFLAGS += -DPV_LOCAL_TS -I$(CURDIR)/../build/iphoneos/include
ZaloPV_LDFLAGS += -L$(CURDIR)/../build/iphoneos/lib -lavformat -lavcodec -lavutil
endif
ZaloPV_LIBRARIES = z
ZaloPV_FRAMEWORKS = QuartzCore LocalAuthentication NaturalLanguage UIKit AVFoundation AVKit AudioToolbox CallKit UserNotifications UniformTypeIdentifiers Photos PhotosUI CoreText BackgroundTasks ImageIO CoreMedia Network MetricKit

include $(THEOS_MAKE_PATH)/tweak.mk
