TARGET := iphone:clang:latest:15.1
ARCHS := arm64
THEOS_PACKAGE_SCHEME ?= rootless
include $(THEOS)/makefiles/common.mk

TWEAK_NAME = ZaloPV
ZaloPV_FILES = src/PVLog.m src/PVAudioTap.c src/PVRecorder.m src/PVAutoReply.m src/PVReply.m src/PVCallUI.m src/PVBook.m src/PVBookUI.m src/PVAntiRecall.m src/PVMedia.m src/Tweak.xm src/PVRebind.c
ZaloPV_FILES += src/PVAlbum.m src/PVClip.m src/PVPreview.m src/PVListen.m src/PVShare.m src/PVRemux.c src/PVBizPlus.m src/PVFont.m src/PVExtras.m src/PVGlass.m src/PVStyle.m src/PVSurfaces.m src/PVInk.m src/PVMenu.m src/PVUtility.m src/PVVoice.m src/PVOriginal.m src/PVComposer.m src/PVHidden.m src/PVTranslate.m src/PVAccounts.m src/PVCallGuard.m src/PVOwnCall.m src/PVCallVideo.m src/PVKeep.m src/PVCrash.m src/PVBox.m src/PVDrive.m src/PVOAds.m src/PVAI.m src/PVLock.m src/PVTools.m src/PVSeal.c src/PVLunar.c src/PVWallVideo.m src/PVArt.m src/PVFaces.m src/PVSeason.m src/PVPetals.m src/PVAppIcon.m src/PVLeft.m src/PVRemote.m src/PVHelp.m src/PVReset.m src/PVComments.m
ZaloPV_CFLAGS = -fobjc-arc '-DPV_ART="$(CURDIR)/art/faces.pack"' '-DPV_REMOTE="$(CURDIR)/../remote/noi-dung.json"' -Wno-unused-function -Wno-deprecated-declarations
ifneq ($(wildcard $(CURDIR)/../build/iphoneos/lib/libavformat.a),)
ZaloPV_CFLAGS += -DPV_LOCAL_TS -I$(CURDIR)/../build/iphoneos/include
ZaloPV_LDFLAGS += -L$(CURDIR)/../build/iphoneos/lib -lavformat -lavcodec -lavutil
endif
ZaloPV_LIBRARIES = z
ZaloPV_FRAMEWORKS = QuartzCore LocalAuthentication NaturalLanguage UIKit AVFoundation AVKit AudioToolbox CallKit UserNotifications UniformTypeIdentifiers Photos PhotosUI CoreText BackgroundTasks ImageIO CoreMedia Network MetricKit CoreVideo WebKit VideoToolbox Security SafariServices

include $(THEOS_MAKE_PATH)/tweak.mk
