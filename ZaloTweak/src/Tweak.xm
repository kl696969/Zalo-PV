// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
//
// This program is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later
// version. See the LICENSE file at the root of this repository.

%config(generator=internal);

// PV Call Recorder for Zalo: records a Zalo call from the moment it connects to
// hang-up, when the user has turned it on. Open the screen with a three-finger
// double tap anywhere in Zalo.

#import "PVComposer.h"
#import <UIKit/UIKit.h>
#import <CallKit/CallKit.h>
#import "PVCrash.h"
#import "PVBox.h"
#import "PVDrive.h"
#import <UserNotifications/UserNotifications.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "PVRecorder.h"
#import "PVCallGuard.h"
#import "PVOwnCall.h"
#import "PVLock.h"
#import "PVTools.h"
#import "PVWallVideo.h"
#import "PVCallUI.h"
#import "PVAutoReply.h"
#import "PVBook.h"
#import "PVBookUI.h"
#import "PVAntiRecall.h"
#import "PVBizPlus.h"
#import "PVFont.h"
#import "PVArt.h"
#import "PVLeft.h"
#import "PVExtras.h"
#import "PVInk.h"
#import "PVHidden.h"
#import "PVAI.h"
#import "PVTranslate.h"
#import "PVGlass.h"
#import "PVVoice.h"
#import "PVAccounts.h"
#import "PVUtility.h"
#import "PVMedia.h"
#import "PVOriginal.h"
#import "PVRemote.h"
#import "PVComments.h"
#import "PVHelp.h"
#import "PVLog.h"
#import "PVCallVideo.h"
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <AVFoundation/AVFoundation.h>
#import "PVStyle.h"
#import <AVFoundation/AVFoundation.h>

static NSString *PVNameFromUpdate(CXCallUpdate *u) {
    if (u.localizedCallerName.length) return u.localizedCallerName;
    if (u.remoteHandle.value.length) return u.remoteHandle.value;
    return nil;
}

// Set while Zalo is about to report a call from a hidden chat.
static CFTimeInterval gHiddenCallUntil;
static BOOL gHiddenCallPushed;
static NSString *gHiddenCaller;   // how Zalo writes this caller in the report, when that is known
// Nobody else's call may fall silent: the report has to name the hidden caller. Zalo writes
// either its own code for the person or a phone number.
static BOOL PVIsHiddenCaller(CXCallUpdate *update) {
    if (CACurrentMediaTime() >= gHiddenCallUntil) return NO;
    NSString *said = update.remoteHandle.value;
    if (!gHiddenCaller.length || !said.length || [said isEqualToString:gHiddenCaller]) return YES;
    return [said rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"+0123456789 "] invertedSet]].location == NSNotFound;
}
static BOOL PVHiddenCall(long long thread, BOOL group, BOOL pushed) {
    if (!PVXQuietHiddenCalls() || !PVXHiddenThread(thread, group)) return NO;
    gHiddenCallPushed = pushed;
    gHiddenCaller = nil;
    Class util = NSClassFromString(@"VoipUtil");
    SEL encode = NSSelectorFromString(@"encodeAndAddPrefixToUserId:");
    if (!group && [util respondsToSelector:encode]) {
        id code = ((id (*)(id, SEL, id))objc_msgSend)(util, encode, [NSString stringWithFormat:@"%lld", thread]);
        if ([code isKindOfClass:NSString.class]) gHiddenCaller = [code copy];
    }
    gHiddenCallUntil = CACurrentMediaTime() + 2;
    return YES;
}
%hook CallKitFlowManager
- (void)reportNewIncomingCallWithId:(long long)call callerId:(long long)caller receiverId:(long long)receiver aliasName:(id)name hasVideo:(BOOL)video isOACall:(BOOL)oa {
    if (!oa) PVHiddenCall(caller, NO, YES);
    %orig;
}
- (void)reportIncomingCallWithId:(long long)call callerId:(long long)caller displayName:(id)name hasVideo:(BOOL)video {
    PVHiddenCall(caller, NO, NO);
    %orig;
}
// Zalo's bubble for a call a Focus held back.
- (void)markFailByFocusModeWithCallId:(long long)call partnerId:(long long)partner {
    if (PVXQuietHiddenCalls() && PVXHiddenThread(partner, NO)) return;
    %orig;
}
%end
%hook GCCallKitFlowManager
- (void)reportNewIncomingGroupCallWithId:(long long)call inviterId:(long long)inviter groupId:(long long)group groupName:(id)name receiverId:(long long)receiver hasVideo:(BOOL)video {
    PVHiddenCall(group, YES, YES);
    %orig;
}
- (void)reportNewIncomingGroupCallWithId:(long long)call groupId:(long long)group partnerListID:(id)partners groupName:(id)name hasVideo:(BOOL)video {
    PVHiddenCall(group, YES, NO);
    %orig;
}
%end

// "Trò chuyện ẩn · Không báo tin nhắn": neither iOS's notice nor the strip Zalo shows
// at the top while it is open. The messages themselves arrive as before.
%hook PNSFlowManager
- (void)processChatLocalNotification:(NSArray *)chats withType:(unsigned long long)type isFromPushKit:(BOOL)push withInfo:(id)info decision:(id)decision {
    if (PVMedia.shared.blockAds && [chats isKindOfClass:NSArray.class] && chats.count) {
        NSMutableArray *wanted = [NSMutableArray array];
        for (id chat in chats) if (!PVXPromoChat(chat)) [wanted addObject:chat];
        if (wanted.count != chats.count) chats = wanted;
    }
    if (PVXQuietHidden() && [chats isKindOfClass:NSArray.class] && chats.count) {
        NSMutableArray *shown = [NSMutableArray array];
        for (id chat in chats) if (!PVXHiddenChat(chat)) [shown addObject:chat];
        if (shown.count != chats.count) chats = shown;
    }
    %orig(chats, type, push, info, decision);
}
%end
%hook BannerDeliverManager
- (void)addHiddenChatMessageBannerFromChat:(id)chat { if (!PVXQuietHidden()) %orig; }
%end

%hook CXProvider
- (instancetype)initWithConfiguration:(CXProviderConfiguration *)config {
    PVStyleDressProvider(config);
    CXProvider *provider = %orig;
    PVStyleKnowProvider(provider);
    return provider;
}
- (void)setConfiguration:(CXProviderConfiguration *)config {
    if (PVCallsLent()) return;                   // would register it again; the next one gets its own
    PVStyleDressProvider(config);
    %orig;
}
- (void)reportNewIncomingCallWithUUID:(NSUUID *)uuid update:(CXCallUpdate *)update completion:(void (^)(NSError *))completion {
    if (PVCallsTakeBack()) {                     // this one has withdrawn: its successor reports
        CXProvider *next = PVCallProvider();
        if (next && next != self) { [next reportNewIncomingCallWithUUID:uuid update:update completion:completion]; return; }
    }
    if (PVIsHiddenCaller(update)) {
        gHiddenCallUntil = 0;
        NSError *held = [NSError errorWithDomain:CXErrorDomainIncomingCall code:CXErrorCodeIncomingCallErrorFilteredByDoNotDisturb userInfo:nil];
        PVLog(@"hidden chat: call kept quiet pushed=%d", gHiddenCallPushed);
        if (!gHiddenCallPushed) {
            // It came over Zalo's own connection: iOS need not hear of it, so nothing at
            // all shows. Zalo is told what a Focus would tell it.
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(held); });
            return;
        }
        // iOS insists that a pushed call is reported, so report it without a name and end
        // it at once. Zalo is told what it hears when a Focus holds a call back, which it
        // already treats as a missed one.
        CXCallUpdate *plain = [CXCallUpdate new];
        plain.remoteHandle = [[CXHandle alloc] initWithType:CXHandleTypeGeneric value:@"Zalo"];
        plain.localizedCallerName = @"Zalo";
        __weak CXProvider *weak = self;
        void (^quiet)(NSError *) = ^(NSError *error) {
            if (!error) [weak reportCallWithUUID:uuid endedAtDate:nil reason:CXCallEndedReasonDeclinedElsewhere];
            if (completion) completion(error ?: held);
        };
        %orig(uuid, plain, quiet);
        // Ended in the same breath, before the call screen has been put up; once more
        // when iOS answers, should this one have come too early.
        [self reportCallWithUUID:uuid endedAtDate:nil reason:CXCallEndedReasonDeclinedElsewhere];
        return;
    }
    PVCallComing();
    [PVAutoReply.shared tellNetworkTheTruth:@"call coming"];
    PVCallStep(@"coming");
    [PVRecorder.shared noteCall:uuid name:PVNameFromUpdate(update)];
    void (^answer)(NSError *) = ^(NSError *error) {   // 0 taken, 2 listed already
        PVCallNote(@"incoming call told to the system", error.code);
        if (!error) PVOwnCallGivenAway();
        if (completion) completion(error);
    };
    %orig(uuid, update, answer);
}
- (void)reportCallWithUUID:(NSUUID *)uuid updated:(CXCallUpdate *)update {
    [PVRecorder.shared noteCall:uuid name:PVNameFromUpdate(update)];
    %orig;
}
%end

// Zalo pauses its chat connection when it goes to the background (it relies
// on push notifications instead). Auto-reply needs the connection, so keep it.
%hook ContextFlowManager
- (void)pauseSocket {
    if (PVAutoReply.shared.keepsSocket) { PVLog(@"autoreply: giữ kết nối chat khi chạy nền"); return; }
    %orig;
}
%end

// Going to the background, Zalo tells its network core and the server so (state 102),
// and messages are then left for Apple's push, which a re-signed Zalo never gets.
// pauseSocket above only runs when the phone is full. While Zalỏ keeps the app awake
// for auto-reply or banners, the connection goes on as in the foreground.
%hook SocketStreamManager
- (void)updateApplicationState {
    if (NSThread.isMainThread && UIApplication.sharedApplication.applicationState != UIApplicationStateActive &&
        PVAutoReply.shared.keepsSocket) {
        static CFTimeInterval said;
        if (CACurrentMediaTime() - said > 60) { said = CACurrentMediaTime(); PVLog(@"autoreply: connection kept in the background"); }
        return;
    }
    %orig;
}
%end

// Zalo switches the audio session off after its own sounds. In the background that ends
// the silent sound that keeps the app awake, and iOS freezes it a few seconds later.
%hook AVAudioSession
- (BOOL)setActive:(BOOL)active withOptions:(AVAudioSessionSetActiveOptions)options error:(NSError **)outError {
    if (!active && PVAutoReply.shared.holdsAudio) return YES;
    BOOL ok = %orig;
    PVCallNote(active ? @"session switched on" : @"session switched off", ok);
    return ok;
}
- (BOOL)setActive:(BOOL)active error:(NSError **)outError {
    if (!active && PVAutoReply.shared.holdsAudio) return YES;
    BOOL ok = %orig;
    PVCallNote(active ? @"session switched on" : @"session switched off", ok);
    return ok;
}
%end

// Gửi tệp từ máy: Zalo keeps only a bookmark to the file the picker returned
// and opens it again later to upload. In a re-signed Zalo that bookmark to a
// file outside the app often cannot be opened, so the file never sends. Copy
// the picked files into Zalo's own storage first and hand Zalo those copies.
static NSURL *PVImportDir(void) {
    NSURL *dir = [[NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject URLByAppendingPathComponent:@"PVImport" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}
static void PVPruneImports(void) {
    NSDate *cut = [NSDate dateWithTimeIntervalSinceNow:-3 * 86400];
    for (NSURL *u in [NSFileManager.defaultManager contentsOfDirectoryAtURL:PVImportDir() includingPropertiesForKeys:@[ NSURLContentModificationDateKey ] options:0 error:nil]) {
        NSDate *m = nil; [u getResourceValue:&m forKey:NSURLContentModificationDateKey error:nil];
        if (m && [m compare:cut] == NSOrderedAscending) [NSFileManager.defaultManager removeItemAtURL:u error:nil];
    }
}
static NSArray<NSURL *> *PVLocalCopies(NSArray<NSURL *> *urls) {
    NSMutableArray *out = [NSMutableArray array];
    NSString *home = NSHomeDirectory();
    for (NSURL *u in urls) {
        if (![u isKindOfClass:NSURL.class] || !u.isFileURL || [u.path hasPrefix:home] || [u.path hasPrefix:[@"/private" stringByAppendingString:home]]) { if (u) [out addObject:u]; continue; }
        NSURL *dir = [PVImportDir() URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
        [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
        NSURL *dst = [dir URLByAppendingPathComponent:u.lastPathComponent];
        BOOL scoped = [u startAccessingSecurityScopedResource];
        __block NSError *err = nil;
        NSError *cerr = nil;
        [[NSFileCoordinator new] coordinateReadingItemAtURL:u options:NSFileCoordinatorReadingWithoutChanges error:&cerr byAccessor:^(NSURL *src) {
            [NSFileManager.defaultManager copyItemAtURL:src toURL:dst error:&err];
        }];
        if (scoped) [u stopAccessingSecurityScopedResource];
        if (!err && !cerr && [NSFileManager.defaultManager fileExistsAtPath:dst.path]) { [out addObject:dst]; PVLog(@"file: copied %@ for sending", u.lastPathComponent); }
        else { [out addObject:u]; PVLog(@"file: copy failed %@: %@", u.lastPathComponent, (err ?: cerr).localizedDescription); }
    }
    return out;
}

// The real cause seen on device: with a re-signed Zalo, tapping "Mở" in the
// file picker does nothing, because "open in place" needs VNG's iCloud
// entitlements. Ask the picker for a copy instead (iOS hands Zalo a file in
// its own sandbox), which works with any signature.
%hook UIDocumentPickerViewController
- (instancetype)initWithDocumentTypes:(NSArray *)types inMode:(UIDocumentPickerMode)mode {
    if (mode == UIDocumentPickerModeOpen) { PVLog(@"file: picker open -> import"); mode = UIDocumentPickerModeImport; }
    return %orig(types, mode);
}
- (instancetype)initForOpeningContentTypes:(NSArray *)types {
    PVLog(@"file: picker opening -> copy");
    return [self initForOpeningContentTypes:types asCopy:YES];
}
- (instancetype)initForOpeningContentTypes:(NSArray *)types asCopy:(BOOL)copy {
    return %orig(types, YES);
}
%end

%hook ZaloTableViewController
- (void)didPickDocumentAtURLs:(NSArray *)urls {
    if (![urls isKindOfClass:NSArray.class] || !urls.count) { %orig; return; }
    // An original-photo batch is already local and confirmed for this
    // conversation. Dispatch it now rather than after a queue round trip.
    NSURL *first = urls.firstObject;
    if ([first isKindOfClass:NSURL.class] && first.isFileURL &&
        [first.URLByDeletingLastPathComponent.URLByDeletingLastPathComponent.lastPathComponent isEqual:@"PVImport"] &&
        [NSThread isMainThread] && PVChat.current == (UIViewController *)self) {
        %orig;
        return;
    }
    PVLog(@"file: picked %lu", (unsigned long)urls.count);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray *local = PVLocalCopies(urls);
        dispatch_async(dispatch_get_main_queue(), ^{ %orig(local); });
    });
}
%end

%hook MyCloudViewController
- (void)documentPicker:(id)picker didPickDocumentsAtURLs:(NSArray *)urls {
    if (![urls isKindOfClass:NSArray.class] || !urls.count) { %orig; return; }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray *local = PVLocalCopies(urls);
        dispatch_async(dispatch_get_main_queue(), ^{ %orig(picker, local); });
    });
}
%end

%hook AppDelegate
- (void)application:(UIApplication *)app didRegisterForRemoteNotificationsWithDeviceToken:(NSData *)token {
    [PVAutoReply notePushToken:YES error:nil];
    %orig;
}
- (void)application:(UIApplication *)app didFailToRegisterForRemoteNotificationsWithError:(NSError *)error {
    [PVAutoReply notePushToken:NO error:error];
    %orig;
}
%end

// Modeled on Facebook PV's FBPLocalNotify.xm: wrap whichever delegate Zalo sets
// so our local banners (pv.msg., pvbook., pv.test.) are never silenced, and
// observe native requests for diagnostics.
%hook UNUserNotificationCenter
- (void)setDelegate:(id<UNUserNotificationCenterDelegate>)delegate {
    [PVAutoReply wrapNotificationDelegate:delegate];
    %orig;
}
- (void)addNotificationRequest:(UNNotificationRequest *)request withCompletionHandler:(void (^)(NSError *error))completionHandler {
    [PVAutoReply noteNativeNotification:request];
    %orig(PVLockNotice(request), completionHandler);
}
%end

%hook InsertDataChatProcessor
- (void)preInsertChatWithIncomingChatData:(id)data chatEntity:(id)chat receiveMessage:(id)receive {
    [PVAntiRecall.shared noteIncoming:chat];
    %orig;
    [PVAutoReply.shared incomingChat:chat];
}
%end

// Chống thu hồi: catch the moment a message turns into a recall, while the
// original content is still known.
%hook ChatEntity
- (void)setMessage:(NSString *)text {
    if ([text isKindOfClass:NSString.class] && [PVAntiRecall isPlaceholder:text]) {
        NSString *now = nil;
        @try { now = [(NSObject *)self valueForKey:@"message"]; } @catch (NSException *x) {}
        if ([now isKindOfClass:NSString.class] && now.length && ![PVAntiRecall isPlaceholder:now])
            [PVAntiRecall.shared noteRecallOfEntity:self original:now];
    }
    %orig;
}
- (void)preprocessMessageUndo {
    [PVAntiRecall.shared noteRecallOfEntity:self original:nil];
    %orig;
}
- (void)set_recallTime:(long long)t {
    if (t > 0) [PVAntiRecall.shared noteRecallOfEntity:self original:nil];
    %orig;
}
- (void)set_originTextRecallMsg:(NSString *)text {
    if ([text isKindOfClass:NSString.class] && text.length) [PVAntiRecall.shared noteRecallOfEntity:self original:text];
    %orig;
}
%end

// Messages shown in a chat or the chat list are cached too, so a recall is
// caught whichever way Zalo applies it.
static NSString *const kPVParserEntity = @"pv.parserEntity";

// While Zalo builds a message bubble, remember which entity it is for, so the
// text parser can swap "Tin nhắn đã được thu hồi" for the original.
%hook TalkTableItem
- (id)initWithChatEntity:(id)entity allowsParseAll:(BOOL)all {
    [PVAntiRecall.shared noteSeen:entity];
    NSMutableDictionary *td = NSThread.currentThread.threadDictionary;
    id prev = td[kPVParserEntity];
    if (entity) td[kPVParserEntity] = entity;
    id r = %orig;
    if (prev) td[kPVParserEntity] = prev; else [td removeObjectForKey:kPVParserEntity];
    return r;
}
- (void)setChatEntity:(id)entity {
    [PVAntiRecall.shared noteSeen:entity];
    NSMutableDictionary *td = NSThread.currentThread.threadDictionary;
    id prev = td[kPVParserEntity];
    if (entity) td[kPVParserEntity] = entity;
    %orig;
    if (prev) td[kPVParserEntity] = prev; else [td removeObjectForKey:kPVParserEntity];
}
- (void)createParserForMessageItemWithText:(NSString *)text allowParseAll:(BOOL)all {
    if ([text isKindOfClass:NSString.class] && [PVAntiRecall isPlaceholder:text]) {
        id e = NSThread.currentThread.threadDictionary[kPVParserEntity];
        if (!e) { @try { e = [(NSObject *)self valueForKey:@"chatEntity"]; } @catch (NSException *x) {} }
        NSString *shown = [PVAntiRecall.shared displayTextForEntity:e placeholder:text];
        if (shown.length) { %orig(shown, all); return; }
    }
    %orig;
}
- (void)updateUndoWithParser:(id)parser {
    [PVAntiRecall.shared noteRecallOfEntity:[(NSObject *)self valueForKey:@"chatEntity"] original:nil];
    %orig;
}
%end

%hook ChatUIManager
+ (void)processUndoMessageWithOperationItem:(id)item completion:(id)completion {
    [PVAntiRecall.shared noteRecallOperation:item from:@"ui"];
    %orig;
}
%end

%hook ChatOperationProcessor
- (void)_processUndoMessageWithOperationItem:(id)item {
    [PVAntiRecall.shared noteRecallOperation:item from:@"op"];
    %orig;
}
%end

%hook InboxEntity
+ (void)_updatePreviewContentForInbox:(id)inbox withChat:(id)chat {
    [PVAntiRecall.shared noteSeen:chat];
    [PVAutoReply.shared incomingChat:chat];
    %orig;
}
%end

%hook UndoChatProcessor
+ (void)updateDBUndoWithChatEntity:(id)entity undoGlobalId:(long long)gid undoClientId:(long long)cid fromSrc:(long long)src completion:(id)completion {
    [PVAntiRecall.shared noteRecallOfGlobalId:gid byEntity:entity];
    %orig;
}
%end

// Chặn quảng cáo: ad views are hidden as soon as they appear.
// Ghost Mode: no "Đã xem" and no "Đang nhập" leave the phone while it is on.
%hook ChatSendSeenDataManager
- (void)sendSeenWithChatEntity:(id)chat { if (PVXGhost()) return; %orig; }
- (void)forceSendSeenServer { if (PVXGhost()) return; %orig; }
- (void)sendSeenServer { if (PVXGhost()) return; %orig; }
- (void)sendSeenLastMessageWithThreadIds:(id)ids withMessageType:(unsigned long long)type { if (PVXGhost()) return; %orig; }
- (void)_sendSeenMessageWithSeenData:(id)data messageType:(unsigned long long)type { if (PVXGhost()) return; %orig; }
%end
%hook ChatSocketCmdHelper
+ (unsigned long long)sendStatusTyping:(unsigned long long)status withCommand:(long long)cmd withSubCommand:(unsigned long long)sub withDestType:(long long)dest withGlobalMessageId:(long long)gid {
    if (PVXGhost()) return 0;
    return %orig;
}
%end
%hook FeatureManager
- (BOOL)isEnableTypingMessage { return PVXGhost() ? NO : %orig; }
%end

// Hỏi lại trước khi gọi.
@interface ZrtpVoipService : NSObject
@property (nonatomic, readonly) dispatch_queue_t voipServiceQueue;
@property (nonatomic, readonly) void *moduleQueueTag;
- (void)makeCallToUserId:(long long)uid withCallType:(long long)type fromSource:(long long)src withParams:(id)params;
- (void)makeCallGroupToGroupID:(long long)gid partners:(id)partners withCallType:(long long)type groupName:(id)name groupAvatar:(id)avatar useCallKit:(BOOL)ck fromSource:(long long)src withParams:(id)params;
- (void)reportNewIncommingCallToCallKitWithId:(long long)call partnerID:(long long)partner receiverId:(long long)receiver displayName:(id)name isVideoCall:(BOOL)video isOACall:(BOOL)oa;
- (void)reportIncommingCallGroupToCallKitWithId:(long long)call inviterId:(long long)inviter groupId:(long long)group groupName:(id)name receiverId:(long long)receiver isVideoCall:(BOOL)video;
@end
static BOOL gPVCallConfirmed;
%hook ZrtpVoipService
- (void)makeCallToUserId:(long long)uid withCallType:(long long)type fromSource:(long long)src withParams:(id)params {
    if (!PVXCallConfirm() || gPVCallConfirmed) { PVOwnCallPlacing(); %orig; return; }
    __weak ZrtpVoipService *me = self;
    PVXConfirmCall(NO, ^{ gPVCallConfirmed = YES; [me makeCallToUserId:uid withCallType:type fromSource:src withParams:params]; gPVCallConfirmed = NO; });
}
- (void)makeCallGroupToGroupID:(long long)gid partners:(id)partners withCallType:(long long)type groupName:(id)name groupAvatar:(id)avatar useCallKit:(BOOL)ck fromSource:(long long)src withParams:(id)params {
    if (!PVXCallConfirm() || gPVCallConfirmed) { PVOwnCallPlacing(); %orig; return; }
    __weak ZrtpVoipService *me = self;
    PVXConfirmCall(NO, ^{
        gPVCallConfirmed = YES;
        [me makeCallGroupToGroupID:gid partners:partners withCallType:type groupName:name groupAvatar:avatar useCallKit:ck fromSource:src withParams:params];
        gPVCallConfirmed = NO;
    });
}
%end

// Màu nhấn: Zalo's blue becomes the colour chosen in Zalỏ.
%hook UIColor
+ (UIColor *)colorWithRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a { return PVXAccentOn() ? PVXAccentFor(%orig) : %orig; }
// "id", never "UIColor *": only then does Logos hand the colour over as owned, as an init must.
// Without it the chosen colour was freed while Zalo still kept it, and the QR scanner, whose
// frame has a see-through blue made this way, closed the app on the first code it read.
- (id)initWithRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a { return PVXAccentOn() ? PVXAccentFor(%orig) : %orig; }
+ (UIColor *)colorNamed:(NSString *)name { return PVXAccentOn() ? PVXAccentFor(%orig) : %orig; }
+ (UIColor *)colorNamed:(NSString *)name inBundle:(NSBundle *)bundle compatibleWithTraitCollection:(UITraitCollection *)traits { return PVXAccentOn() ? PVXAccentFor(%orig) : %orig; }
%end

// Phông chữ: Zalo's system font in the family and size chosen in Zalỏ.
// For the log: which button was pressed and what it called. Names from the code only.
%hook UIControl
- (void)sendAction:(SEL)action to:(id)target forEvent:(UIEvent *)event {
    if (event.type == UIEventTypeTouches) PVXButtonPressed((UIControl *)self,action,target);
    %orig;
}
%end

%hook UIFont
+ (UIFont *)systemFontOfSize:(CGFloat)size { return PVFontSwap(%orig); }
+ (UIFont *)boldSystemFontOfSize:(CGFloat)size { return PVFontSwap(%orig); }
+ (UIFont *)italicSystemFontOfSize:(CGFloat)size { return PVFontSwap(%orig); }
+ (UIFont *)systemFontOfSize:(CGFloat)size weight:(UIFontWeight)weight { return PVFontSwap(%orig); }
+ (UIFont *)preferredFontForTextStyle:(UIFontTextStyle)style { return PVFontSwap(%orig); }
+ (UIFont *)preferredFontForTextStyle:(UIFontTextStyle)style compatibleWithTraitCollection:(UITraitCollection *)traits { return PVFontSwap(%orig); }
+ (UIFont *)fontWithName:(NSString *)name size:(CGFloat)size { return PVFontSwapNamed(name, %orig); }
%end

%hook UIView
- (void)didMoveToWindow {
    %orig;
    if (self.window && PVMedia.shared.blockAds && [PVMedia.shared isAdView:self]) { self.hidden = YES; self.alpha = 0; }
}
- (void)setHidden:(BOOL)hidden {
    if (!hidden && PVMedia.shared.blockAds && [PVMedia.shared isAdView:self]) hidden = YES;
    %orig(hidden);
}
%end

// Lưu Story / ảnh / video: turn on Zalo's own "Lưu" for other people's
// Stories and Nhật ký media.
%hook UXStoryMediaObject
- (BOOL)isAllowDownloadCurrentStory { return PVMedia.shared.allowSave ? YES : %orig; }
%end
%hook UXSocialMediaViewControllerContext
- (BOOL)isAllowSave { return PVMedia.shared.allowSave ? YES : %orig; }
%end

// Nút tải trên trình xem toàn màn hình (Story, Nhật ký, chat).
%hook ZAbstractMediaViewerController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (PVMedia.shared.allowSave) [PVMedia.shared attachDownloadButtonTo:(UIViewController *)self];
}
- (void)viewDidLayoutSubviews {
    %orig;
    if (PVMedia.shared.allowSave && ((UIViewController *)self).viewIfLoaded.window) [PVMedia.shared attachDownloadButtonTo:(UIViewController *)self];
}
%end

// Xem Story ẩn danh: the view is neither queued nor sent.
%hook StorySeenManager
- (BOOL)didSeenStory:(id)story ofUser:(id)user fromSrc:(long long)src {
    if (PVMedia.shared.anonStory) return NO;
    return %orig;
}
%end
%hook RetryRequestManager
- (void)sendRequestIncreaseStoryView:(id)story ofUser:(id)user fromSrc:(long long)src {
    if (PVMedia.shared.anonStory) { PVLog(@"story: view receipt not sent"); return; }
    %orig;
}
%end

// Nút mở Zalo PV: a card at the top of Zalo's Cài đặt, and a long press on
// the tab bar (like Facebook PV).
%hook ZDSTabs
- (void)layoutSubviews {
    %orig;
    PVXGlassStrip((UIView *)self);
}
%end
// Every tab is at least 72 points wide, so the sixth of My Documents fell off the screen
// although its words had room.
%hook ZDSTabsConfiguration
- (double)zds_itemMinWidthAccordingToLayoutMode {
    double least = %orig;
    return least > 71 && least < 73 && PVXManyTabs(self) ? 52 : least;
}
%end
// The line under the chosen tab lay on the edge of the glass, half outside it.
%hook _ZDSTabsIndicatorShapeLayer
- (void)setZds_pathGenerator:(UIBezierPath *(^)(CGSize))make {
    if (!make) { %orig; return; }
    %orig(^UIBezierPath *(CGSize size) {
        UIBezierPath *line = make(size);
        CGFloat lift = PVXLineLift();
        if (lift > 0) [line applyTransform:CGAffineTransformMakeTranslation(0,-lift)];
        return line;
    });
}
%end
%hook ZDSTabsIndicatorView
- (void)layoutSubviews { %orig; PVXTabPill((UIView *)self); }
%end
%hook ZATimelineBaseViewController
- (id)newActivityBadge { id badge = %orig; PVXNewPosts(badge); return badge; }
%end
%hook ZDSTabsItemView
- (void)layoutSubviews { %orig; PVXGlassTab((UIView *)self); }
- (void)setBackgroundColor:(UIColor *)color { %orig(PVXTabPaint((UIView *)self, color)); }
%end
%hook UIRefreshControl
- (void)layoutSubviews {
    %orig;
    PVXGlassPull((UIView *)self);
}
%end
%hook ZINSIOSRefreshControl
- (void)layoutSubviews {
    %orig;
    PVXGlassPull((UIView *)self);
}
%end
%hook UXRefreshTableHeaderView
- (void)layoutSubviews {
    %orig;
    PVXGlassPull((UIView *)self);
}
%end
%hook ZAFeedReactionInfoView
- (void)layoutSubviews {
    %orig;
    PVXGlassFeed((UIView *)self);
}
%end

%hook ZATimelineFeedFooterActionView
- (void)layoutSubviews {
    %orig;
    PVXGlassFeed((UIView *)self);
}
%end

%hook FeedFooterViewV2
- (void)layoutSubviews {
    %orig;
    PVXGlassFeed((UIView *)self);
}
%end

%hook ZDSBadge
- (void)layoutSubviews {
    %orig;
    PVXGlassBadge((UIView *)self);
}
%end

%hook _UIBarBadgeView
- (void)layoutSubviews {
    %orig;
    PVXGlassBadge((UIView *)self);
}
%end

%hook StickerPanelView
- (void)layoutSubviews {
    %orig;
    UIView *panel = (UIView *)self;
    PVXGlassPanel(panel);
    __weak UIView *weak = panel;   // pages and tabs arrive after the first layout
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.35*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        if (weak) PVXGlassPanel(weak);
    });
}
%end

%hook ZACStickerPanelView
- (void)layoutSubviews {
    %orig;
    UIView *panel = (UIView *)self;
    PVXGlassPanel(panel);
    __weak UIView *weak = panel;   // pages and tabs arrive after the first layout
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.35*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        if (weak) PVXGlassPanel(weak);
    });
}
%end

%hook UI30HoverStickerSuggestionView
- (void)layoutSubviews {
    %orig;
    PVTranslateAvoid((UIView *)self);
    UIView *panel = (UIView *)self;
    PVXGlassPanel(panel);
    __weak UIView *weak = panel;   // pages and tabs arrive after the first layout
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.35*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        if (weak) PVXGlassPanel(weak);
    });
}
%end

%hook EmojiKeyboardView
- (void)layoutSubviews {
    %orig;
    UIView *panel = (UIView *)self;
    PVXGlassPanel(panel);
    __weak UIView *weak = panel;   // pages and tabs arrive after the first layout
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.35*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        if (weak) PVXGlassPanel(weak);
    });
}
%end

%hook _TtC13ZAContextMenu31ZAContextMenuInteractionManager
- (UIImage *)snapshotImageFromView:(UIView *)view {
    PVXHeldRowSeen(YES);
    UIImage *shot = PVXHeldRow(%orig, view);
    PVXHeldRowSeen(NO);
    return shot;
}
- (BOOL)showWithTarget:(id)target actions:(id)actions fromCell:(id)cell hostScrollView:(id)list snapshotOrigin:(CGPoint)origin currentCellProvider:(id)provider {
    BOOL up = %orig;
    if (up) PVXHoldRow(self, cell);
    return up;
}
%end

%hook CustomizeSectionIndexView
- (void)setIndexes:(id)indexes isForce:(BOOL)force { PVXHoldIndex((UIView *)self); %orig; PVXGlassIndex((UIView *)self); }
%end

%hook ZDSSpacingView
- (void)applyConfiguration:(id)configuration { %orig; PVXMenuGap((UIView *)self); }
- (void)didMoveToWindow { %orig; PVXMenuGap((UIView *)self); }
%end

%hook ZDSPopoverBubbleView
- (void)layoutSubviews {
    %orig;
    UIView *menu = (UIView *)self;
    PVXGlassMenu(menu);
    __weak UIView *weak = menu;   // its items arrive after the first layout
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.15*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        if (weak) PVXGlassMenu(weak);
    });
}
%end

%hook HPGrowingTextView
- (void)layoutSubviews {
    %orig;
    PVComposerFieldResized((UIView *)self);
    PVXGlassField((UIView *)self);
}
%end

// "Dịch" among the things to do with a held message.
@interface ContextMenuView : UIView
- (NSArray *)contextMenuArray;
- (id)chatEntity;
- (void)hideWithCompletion:(void (^)(void))done animation:(BOOL)animated;
@end
static BOOL gMenuOpening;
%hook ChatSendHelper
+ (id)createTextChatEntitiesWithText:(id)text andMentionInfo:(id)mention threadId:(id)thread isSendToGroup:(BOOL)group {
    PVAISent(text, thread, group);
    return %orig;
}
%end
%hook ContextMenuHelper
+ (id)parseToContextViewModels:(id)actions chat:(id)chat { id items = %orig; return gMenuOpening ? PVAIMenu(PVVoiceMenu(PVTranslateMenu(items, chat), chat), chat) : items; }
%end
%hook BaseChatTVC
- (void)resetUIAfterSendMessage { %orig; PVTranslateSync(); }
%end

%hook ContextMenuView
- (id)initWithActions:(id)actions hasReaction:(BOOL)reaction chatEntity:(id)chat {
    gMenuOpening = YES;
    id menu = %orig;
    gMenuOpening = NO;
    return menu;
}
- (BOOL)updateActions:(id)actions {
    gMenuOpening = YES;
    BOOL changed = %orig;
    gMenuOpening = NO;
    return changed;
}
// Zalo works out single insertions from its own list of actions, which does not know ours.
// Given the same action twice it gives up on that and reloads the lot, which is always right.
- (void)_reloadMenuItemsWithViewModels:(id)items oldTypes:(id)old newTypes:(id)types animated:(BOOL)animated {
    if (PVTranslateInMenu(items) || PVTranslateInMenu([self contextMenuArray]) || PVVoiceInMenu(items) || PVVoiceInMenu([self contextMenuArray]) || PVAIInMenu(items) || PVAIInMenu([self contextMenuArray])) old = types = @[ @0, @0 ];
    %orig(items, old, types, animated);
}
- (void)contextMenuCollectionViewCell:(id)cell didTapItemType:(NSInteger)type {
    if (type != PVTranslateMenuType && type != PVVoiceMenuType && type != PVAIMenuType) { %orig; return; }
    id chat = [self chatEntity];
    if (type == PVAIMenuType) {
        [self hideWithCompletion:^{ dispatch_async(dispatch_get_main_queue(), ^{ PVAIWrite(chat); }); } animation:YES];
        return;
    }
    if (type == PVVoiceMenuType) {
        [self hideWithCompletion:^{ dispatch_async(dispatch_get_main_queue(), ^{ PVVoiceExport(chat); }); } animation:YES];
        return;
    }
    [self hideWithCompletion:^{ dispatch_async(dispatch_get_main_queue(), ^{ PVTranslateMessage(chat); }); } animation:YES];
}
- (void)layoutSubviews {
    %orig;
    UIView *dialog = (UIView *)self;
    PVXGlassDialog(dialog);
    __weak UIView *weak = dialog;   // the content is filled in as it appears
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.12*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        if (weak) PVXGlassDialog(weak);
    });
}
%end

%hook ZDSAbstractDialog
- (void)layoutSubviews {
    %orig;
    UIView *dialog = (UIView *)self;
    PVXGlassDialog(dialog);
    __weak UIView *weak = dialog;   // the content is filled in as it appears
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.12*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        if (weak) PVXGlassDialog(weak);
    });
}
%end

%hook CustomizeDialog
- (void)layoutSubviews {
    %orig;
    UIView *dialog = (UIView *)self;
    PVXGlassDialog(dialog);
    __weak UIView *weak = dialog;   // the content is filled in as it appears
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.12*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        if (weak) PVXGlassDialog(weak);
    });
}
%end

%hook ToastView
- (void)layoutSubviews {
    %orig;
    UIView *dialog = (UIView *)self;
    PVXGlassDialog(dialog);
    __weak UIView *weak = dialog;   // the content is filled in as it appears
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.12*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        if (weak) PVXGlassDialog(weak);
    });
}
%end

%hook ZDSSnackbar
- (void)layoutSubviews {
    %orig;
    UIView *dialog = (UIView *)self;
    PVXGlassDialog(dialog);
    __weak UIView *weak = dialog;   // the content is filled in as it appears
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.12*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        if (weak) PVXGlassDialog(weak);
    });
}
%end

%hook ZASocialLikeButton
- (void)layoutSubviews {
    %orig;
    PVXGlassLike((UIView *)self);
}
- (void)_handleTapGesture:(id)tap { PVSuperLiked((UIView *)self); %orig; }
%end
%hook ZAFeedReactionManager
- (void)reactionPanel:(id)panel didTapReactionID:(long long)number { PVSuperPost(self, number); %orig; }
%end
%hook ZINSIOSParagraphView
- (void)reloadView { %orig; PVXZinsPart((UIView *)self); }
%end
%hook ZINSIOSTextElementView
- (void)reloadView { %orig; PVXZinsPart((UIView *)self); }
%end
%hook UXStoryMediaPage
- (void)storyReactionBar:(id)bar didSelectReactionId:(id)number sourceView:(id)view { PVSuperStory((UIView *)bar, number); %orig; }
%end

%hook ZSFeedRecentLikesView
- (void)layoutSubviews {
    %orig;
    PVXGlassLikers((UIView *)self);
}
%end

%hook ZLFeedRecentLikesView
- (void)layoutSubviews {
    %orig;
    PVXGlassLikers((UIView *)self);
}
%end

%hook UIImageView
- (void)setImage:(UIImage *)image { %orig(PVInkIn((UIImageView *)self, image)); }
%end
// Zalo's signs, in the colour picked for the wallpaper from the moment they are loaded.
%hook UIImage
+ (UIImage *)imageNamed:(NSString *)name { return PVInkNamed(%orig, name); }
%end
%hook UXAssetImageLoader
+ (id)ux_imageNamed:(id)name { return PVInkNamed(%orig, name); }
%end
%hook ProfileNavigationBar
- (void)setBarAlpha:(double)alpha { %orig; PVXProfileBar((UIView *)self); }
- (void)layoutSubviews { %orig; PVXProfileBar((UIView *)self); }
%end

// Small grey words and drawn signs take a colour that suits the wallpaper.
%hook UILabel
- (void)setTextColor:(UIColor *)color { %orig(PVInkWord(color)); }
%end

%hook NIAttributedLabelHTMLProvider
- (void)setTextUIColor:(UIColor *)color { %orig([color isKindOfClass:UIColor.class] ? PVInkWord(color) : color); }
%end

%hook ZINSIOSTextLayer
- (void)drawInContext:(CGContextRef)c {
    UIColor *ink = PVInkOfLayer((CALayer *)self);
    if (!ink || !c) { %orig; return; }
    CGContextSaveGState(c);
    CGContextBeginTransparencyLayer(c, NULL);
    %orig;
    CGContextSetBlendMode(c, kCGBlendModeSourceIn);
    CGContextSetFillColorWithColor(c, ink.CGColor);
    CGContextFillRect(c, CGContextGetClipBoundingBox(c));
    CGContextEndTransparencyLayer(c);
    CGContextRestoreGState(c);
}
%end

// Around the message field: its bar, the board under it and the answered message.
%hook KBChatbarView
- (void)setFrame:(CGRect)frame { %orig; [PVBookUI floatButtonMakeRoom]; PVTranslateSync(); }
- (void)setCenter:(CGPoint)center { %orig; [PVBookUI floatButtonMakeRoom]; PVTranslateSync(); }
- (void)layoutSubviews {
    %orig;
    PVXBarLines((UIView *)self);
    [PVBookUI floatButtonMakeRoom];
    PVTranslateSync();
}
%end

%hook KBContentView
- (void)layoutSubviews {
    %orig;
    PVXGlassBoard((UIView *)self);
    PVXVoiceBoard((UIView *)self);
}
- (void)didAddSubview:(UIView *)view {
    %orig;
    [(UIView *)self setNeedsLayout];
}
- (BOOL)showViewWithMode:(int)mode {
    BOOL shown = %orig;
    UIView *board = (UIView *)self;
    PVXGlassBoard(board);
    __weak UIView *weak = board;   // its page slides in and fills up afterwards
    for (NSNumber *wait in @[ @0.05, @0.35 ])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (weak) { PVXGlassBoard(weak); PVXVoiceBoard(weak); } });
    return shown;
}
%end

%hook ZLQuoteMessageKeyboardView
- (void)layoutSubviews {
    %orig;
    PVComposerQuote((UIView *)self);
    PVXGlassQuote((UIView *)self);
    [PVBookUI floatButtonMakeRoom];
}
- (void)addBorder {
    %orig;
    PVXGlassQuote((UIView *)self);
}
- (void)didMoveToWindow {
    %orig;
    if (((UIView *)self).window) PVComposerQuote((UIView *)self);
    [PVBookUI floatButtonMakeRoom];
}
%end

%hook MSRightMenuMediaItemView
- (void)setNavigationViewVisibility:(BOOL)shown { %orig; PVXGlassMore((UIView *)self); }
- (void)layoutSubviews { %orig; PVXGlassMore((UIView *)self); }
%end

// Bottom sheets: Zalo's design kit, its older one, and the server-driven one.
%hook _ZDSSheetSurfaceView
- (void)layoutSubviews { %orig; PVXGlassSheet((UIView *)self); }
%end

%hook _TtC14ZInstantExtend32ZInstantBottomSheetContainerView
- (void)layoutSubviews { %orig; PVXGlassSheet((UIView *)self); }
%end

%hook HNPresentationController
- (void)containerViewDidLayoutSubviews {
    %orig;
    UIPresentationController *owner = (UIPresentationController *)self;
    if ([NSStringFromClass(owner.presentedViewController.class) containsString:@"PinBoard"]) return;   // its cards have their own
    Ivar ivar = class_getInstanceVariable(object_getClass(self), "_presentationRoundedCornerView");
    id card = ivar ? object_getIvar(self, ivar) : nil;
    if ([card isKindOfClass:UIView.class]) PVXGlassSheet(card);
}
%end

%hook ZDSChip
- (void)_zds_applyAppearance:(id)look {
    %orig;
    PVXGlassChip((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    PVXGlassChip((UIView *)self);
}
%end

// "Không lưu lịch sử tìm kiếm": the older search page keeps its list in SearchGlobal,
// the newer one in Zalo's key-value store. Emptying a list is still let through.
%hook ZAAbstractKV
- (void)setObject:(id)object forKey:(NSString *)key {
    if (PVXSearchHistoryKey(key) && object && !([object respondsToSelector:@selector(count)] && [object count] == 0)) return;
    %orig;
}
- (id)objectForKey:(NSString *)key { return PVXSearchHistoryKey(key) ? nil : %orig; }
- (BOOL)boolForKey:(NSString *)key defValue:(BOOL)value { return PVXSearchHistoryKey(key) ? NO : %orig; }
%end
%hook SearchGlobal
+ (BOOL)showRecentKeyword { return PVXNoSearchHistory() ? NO : %orig; }
+ (BOOL)showRecentContact { return PVXNoSearchHistory() ? NO : %orig; }
+ (void)addRecentKeyword:(id)word { if (!PVXNoSearchHistory()) %orig; }
+ (void)processSaveGroup:(id)who { if (!PVXNoSearchHistory()) %orig; }
+ (void)processSaveBuddy:(id)who { if (!PVXNoSearchHistory()) %orig; }
+ (void)processSaveVip:(id)who { if (!PVXNoSearchHistory()) %orig; }
+ (void)processSaveVipUnfollow:(id)who { if (!PVXNoSearchHistory()) %orig; }
+ (void)processSaveBuddyNotFriend:(id)who { if (!PVXNoSearchHistory()) %orig; }
%end
%hook SearchGlobalFlowManager
- (void)addTopHit:(id)hit withKeyword:(id)word displayName:(id)name withType:(long long)type WithHandler:(id)done failure:(id)failed { if (!PVXNoSearchHistory()) %orig; }
%end

// "Giấu hẳn khỏi tìm kiếm": every result passes through this one class on its way to the
// search page, found on the phone or by the server, by name, number or PIN.
%hook ZAGlobalSearchDataConverter
+ (id)getContactEntitiesWithRawData:(id)raw { return PVHiddenLeftOut(%orig); }
+ (id)getContactEntitiesWithRawData:(id)raw withListRangeSearch:(id)ranges { return PVHiddenLeftOut(%orig); }
+ (id)getContactEntitiesWithMatchedItems:(id)items { return PVHiddenLeftOut(%orig); }
+ (id)getContactEntitiesWithOnlineSearchData:(id)data { return PVHiddenLeftOut(%orig); }
+ (id)getMessageEntitiesWithRawData:(id)raw { return PVHiddenLeftOut(%orig); }
%end
%hook ZAGlobalSearchContactModule
- (id)getContactEntitiesWithUserIds:(id)ids { return PVHiddenLeftOut(%orig); }   // searched for lately
%end
// The older search, still used when choosing whom to send something to.
%hook SearchControl
- (id)createTableContentForHiddenChat:(id)chats isSearchGlobal:(BOOL)global { return PVHiddenGone() ? [NSMutableArray array] : %orig; }
%end

// The red magnifier says that a hidden chat has unread messages.
@interface InboxViewController : UIViewController
- (void)checkHighlightSearchIcon;
- (void)highlightSearchItem:(BOOL)red animation:(BOOL)moving;
@end
%hook InboxViewController
- (void)highlightSearchItem:(BOOL)red animation:(BOOL)moving {
    static char heardKey;
    if (!objc_getAssociatedObject(self, &heardKey)) {
        objc_setAssociatedObject(self, &heardKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak InboxViewController *weak = self;
        [NSNotificationCenter.defaultCenter addObserverForName:PVXLensNote object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            if (PVXCalmLens()) [weak highlightSearchItem:NO animation:NO]; else [weak checkHighlightSearchIcon];
        }];
    }
    if (red && PVXCalmLens()) { red = NO; moving = NO; }
    %orig(red, moving);
}
%end

// Small parts that were still solid.
%hook ZDSListItemSwipeableActionView
- (void)layoutSubviews { %orig; PVXGlassSwipe((UIView *)self); }
%end
%hook _ZSwipeableButtonContainer
- (void)layoutSubviews { %orig; PVXGlassSwipe((UIView *)self); }
%end
%hook FilterView
- (void)layoutSubviews { %orig; PVXGlassFilter((UIView *)self); }
%end
%hook _TtC14ZAGlobalSearch21ZAGlobalSearchTabView
- (void)layoutSubviews { %orig; PVXGlassSearchTabs((UIView *)self); }
%end
%hook MGSwipeButton
- (void)layoutSubviews { %orig; PVXGlassSwipe((UIView *)self); }
%end
%hook UXInboxStatusFirstLineView
- (void)layoutSubviews { %orig; PVXGlassSigns((UIView *)self); }
%end
%hook UXInboxSubtitleView
- (void)layoutSubviews { %orig; PVInkLabel((UIView *)self); }
%end
%hook _TtC15ZSOCEmojiStatus25EmojiStatusBubbleTailView
- (void)layoutSubviews { %orig; PVXGlassTail((UIView *)self); }
%end
%hook _TtC15ZSOCEmojiStatus27EmojiStatusBubbleTailViewV2
- (void)layoutSubviews { %orig; PVXGlassTail((UIView *)self); }
%end
%hook PostActionButton
- (void)layoutSubviews { %orig; PVXGlassPostAction((UIView *)self); }
- (void)setBackgroundColor:(UIColor *)color { %orig(PVXPostActionPaint((UIView *)self, color)); }
%end
%hook ChatBadgeView
- (void)layoutSubviews { %orig; PVXGlassNew((UIView *)self); }
%end
%hook FloatingActionView
- (void)layoutSubviews { %orig; PVXGlassFloat((UIView *)self); }
%end
%hook MentionPopupButton
- (void)layoutSubviews { %orig; PVXGlassPopup((UIButton *)self); }
%end
%hook ZDFloatingButton
- (void)layoutSubviews { %orig; PVXGlassLeft((UIView *)self); }
%end
%hook MediaPickerView
- (void)layoutSubviews {
    %orig;
    UIView *picker = (UIView *)self;
    PVXPickerCover(picker);
    __weak UIView *weak = picker;   // it is pulled up with an animation
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.35*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ if (weak) PVXPickerCover(weak); });
}
%end

%hook IncommingFriendRequestCell
- (void)layoutSubviews { %orig; PVXGlassAsk((UIView *)self, NO); }
- (void)updateBackGroundCellWithEntity:(id)entity { %orig; PVXGlassAsk((UIView *)self, YES); }
%end
%hook NewFriendRequestTableViewCell
- (void)layoutSubviews { %orig; PVXGlassAsk((UIView *)self, NO); }
- (void)updateBackGroundCellWithEntity:(id)entity { %orig; PVXGlassAsk((UIView *)self, YES); }
%end
%hook NewSuggestionFriendRequestCell
- (void)layoutSubviews { %orig; PVXGlassAsk((UIView *)self, NO); }
- (void)updateBackGroundCellWithEntity:(id)entity { %orig; PVXGlassAsk((UIView *)self, YES); }
%end
%hook MenuBar
- (void)layoutSubviews { %orig; PVXGlassShopMenu((UIView *)self); }
// It is laid out before it is on the screen, and its choices are put in later still.
- (void)didMoveToWindow { %orig; if (((UIView *)self).window) PVXShopMenuSoon((UIView *)self); }
- (void)layoutMenuItemsWithMenuEntityArray:(id)entities { %orig; PVXShopMenuSoon((UIView *)self); }
- (void)updateSwitchBtn:(BOOL)shown { %orig; PVXShopMenuSoon((UIView *)self); }
- (void)addSubMenuToMenu:(id)menu { %orig; PVXShopMenuSoon((UIView *)self); }
%end
%hook _TtC14ZAGlobalSearch28ZAGlobalSearchViewController
- (void)viewDidLoad { PVXSearchComing(); %orig; }
- (void)viewWillAppear:(BOOL)animated { PVXSearchComing(); %orig; }
%end
%hook ContactMenuBar
- (void)layoutSubviews { %orig; PVXGlassMenuBar((UIView *)self); }
%end
%hook _TtC9ProfileUI17ProfileAvatarView
- (void)layoutSubviews { %orig; PVXProfileFace((UIView *)self); }
%end
%hook _TtC12ProfileMusic19ProfileMusicBadgeV2
- (void)layoutSubviews { %orig; PVXGlassSong((UIView *)self); }
%end

// The pages that ask whom to send something to.
%hook BMFullShareSearchView
- (void)layoutSubviews { %orig; PVXGlassShareSearch((UIView *)self); }
%end
%hook BMAbstractContentContainer
- (void)layoutSubviews { %orig; PVXGlassShareBar((UIView *)self); }
%end
%hook NameCardSharingContentContainer
- (void)relayoutSubviews { %orig; PVXGlassShareBar((UIView *)self); }
%end
%hook FeedTypeView
- (void)layoutSubviews { %orig; PVXCoverBar((UIView *)self); }
%end
%hook UXMediaPickerGridViewCell
- (void)layoutSubviews { %orig; PVXGlassCamera((UIView *)self); }
%end

// The settings search: clear its pages before they are shown, not after.
%hook SmartSearchViewController
- (void)checkTextDidChange:(id)text { PVXCalmSearch(self); %orig; PVXCalmSearch(self); }
- (void)initBeforeSearch { PVXCalmSearch(self); %orig; }
- (void)haveResultInSearch:(BOOL)found { PVXCalmSearch(self); %orig; }
- (void)_showHideResultView:(BOOL)show { PVXCalmSearch(self); %orig; }
%end

%hook SettingUI40TableViewController
// Its header is cleared and painted again as its search opens and closes, like the one of the chats.
- (void)showSearchView:(id)sender { PVXSearchComing(); %orig; }
- (void)hideSearchView:(id)sender { PVXSearchComing(); %orig; }
- (void)smartSearchControllerViewWillAppear:(id)search {
    %orig;
    PVXSettingsSearch((UIViewController *)self, YES);
}
// Once more when it is up: rows made during the opening animation.
- (void)smartSearchControllerViewDidAppear:(id)search {
    %orig;
    PVXSettingsSearch((UIViewController *)self, YES);
}
- (void)smartSearchControllerViewWillDisappear:(id)search {
    %orig;
    PVXSettingsSearch((UIViewController *)self, NO);
}
- (void)smartSearchControllerViewDidDisappear:(id)search {
    %orig;
    PVXSettingsSearch((UIViewController *)self, NO);
    dispatch_async(dispatch_get_main_queue(), ^{ PVGlassPrune(); });
}
- (void)viewWillAppear:(BOOL)animated {
    PVXSearchComing();
    %orig;
    PVXSettingsSearch((UIViewController *)self, NO);
    [PVBookUI addSettingsCardTo:(UIViewController *)self];
}
%end

@interface PVTabPress : NSObject
@end
@implementation PVTabPress
+ (void)pressed:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    // "Cá nhân" is the last tab: held there, the accounts.
    UIView *bar = g.view;
    NSUInteger shown = 0;
    UIViewController *root = bar.window.rootViewController;
    if ([root isKindOfClass:UITabBarController.class])
        for (UITabBarItem *item in ((UITabBarController *)root).tabBar.items) if (item.title.length) shown++;
    CGFloat part = bar.bounds.size.width/(shown >= 3 && shown <= 6 ? shown : 5);
    if (bar.bounds.size.width > 200 && [g locationInView:bar].x > bar.bounds.size.width-part) {
        PVAccountsWarm();
        PVAccountsPresent(PVBizTop());
        return;
    }
    [PVCallUI openList];
}
@end

static char kPVPress;
static void PVAttachTabPress(UIView *v) {
    if (!v || objc_getAssociatedObject(v, &kPVPress)) return;
    UILongPressGestureRecognizer *g = [[UILongPressGestureRecognizer alloc] initWithTarget:PVTabPress.class action:@selector(pressed:)];
    g.minimumPressDuration = 0.6;
    g.cancelsTouchesInView = NO;
    [v addGestureRecognizer:g];
    objc_setAssociatedObject(v, &kPVPress, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

%hook UINavigationBar
- (void)layoutSubviews {
    %orig;
    PVXTidyNavBar(self);
}
%end

%hook UIScrollView
- (void)layoutSubviews {
    %orig;
    PVGlassScrollView(self);
    PVXWallList(self);
}
%end

%hook UITableView
- (void)layoutSubviews {
    %orig;
    PVXLetterBars(self);
}
- (void)didAddSubview:(UIView *)subview {
    %orig;
    PVXLetterBar(self, subview);
}
%end

%hook CALayer
- (void)setBackgroundColor:(CGColorRef)color {
    %orig(PVXFilterLayerColor(self, color));
}
%end

%hook UIView
- (void)setBackgroundColor:(UIColor *)color {
    %orig(PVXFilterViewBgColor(self, color));
}
%end

%hook UITableViewCell
- (void)didMoveToWindow {
    %orig;
    PVXRowArrived(self);
}
- (void)layoutSubviews {
    %orig;
    double cost = PVXCostBegin();
    PVXMakeCellTransparent(self);
    PVXRowGlass(self);
    PVXCostEnd(cost);
}
- (void)setBackgroundColor:(UIColor *)color {
    %orig(PVXShouldKeepCellClear(self, color) ? UIColor.clearColor : color);
}
- (void)setBackgroundView:(UIView *)view {
    %orig(view);
    if (view) PVXMakeCellTransparent(self);
}
%end

%hook UICollectionViewCell
- (void)layoutSubviews {
    %orig;
    PVXMakeCellTransparent(self);
}
%end

%hook UICollectionReusableView
- (void)layoutSubviews {
    %orig;
    PVXMakeCellTransparent(self);
}
%end

%hook UITableViewHeaderFooterView
- (void)layoutSubviews {
    %orig;
    PVXMakeCellTransparent(self);
}
- (void)setBackgroundColor:(UIColor *)color {
    %orig(PVXShouldKeepCellClear(self, color) ? UIColor.clearColor : color);
}
- (void)setBackgroundView:(UIView *)view {
    %orig(view);
    if (view) PVXMakeCellTransparent(self);
}
%end

// Khôi phục zCloud bằng Apple: before it looks for the key, Zalo asks CloudKit
// whether an Apple account is signed in (+[ICloudHelper _getAppleAccountStatus]).
// Only VNG's signature carries that right; in a re-signed build creating the
// container ends the app. Answer without CloudKit, the way Zalo itself does
// when its own "isCloudKitDisabled" switch is on.
@interface FBLPromise : NSObject
+ (instancetype)resolvedWith:(id)resolution;
@end
static id PVResolved(id value) {
    Class promise = NSClassFromString(@"FBLPromise");
    return [promise respondsToSelector:@selector(resolvedWith:)] ? [promise resolvedWith:value] : nil;
}
%hook ZCloudSetting
- (BOOL)isCloudKitDisabled { return PVUHasCloudKit() ? %orig : YES; }
%end
%hook ICloudHelper
+ (id)_getAppleAccountStatus {
    if (PVUHasCloudKit()) return %orig;
    PVLog(@"zcloud: account check without cloudkit");
    return PVResolved(@3);   // CKAccountStatusNoAccount
}
+ (id)getiCloudUserName {
    if (PVUHasCloudKit()) return %orig;
    return PVResolved([NSError errorWithDomain:@"sm.iCloud.helper.getUserName" code:-1 userInfo:nil]);
}
// The key kept by the App Store Zalo sits in VNG's own iCloud Keychain group,
// which no other signature can read. Say what does work instead of "sign in to iCloud".
+ (id)createAppleAccountUnavailableErrorWithMessage:(NSString *)message {
    if (PVUHasCloudKit()) return %orig;
    PVLog(@"zcloud: apple key unavailable");
    return %orig(@"Zalỏ không đọc được khoá Apple của Zalo gốc. Hãy nhập mã bảo vệ hoặc chọn Google Drive.");
}
%end
// Last net for any other way into CloudKit.
%hook CKContainer
+ (id)defaultContainer { return PVUHasCloudKit() ? %orig : nil; }
+ (id)containerWithIdentifier:(NSString *)identifier { return PVUHasCloudKit() ? %orig : nil; }
%end

// Small optional features (PVUtility).
%hook ChatSocketCmdHelper
+ (void)sendSingleChatDeliveredMessages:(id)messages isSeen:(BOOL)seen {
    if (PVUDropReceipt(&seen)) return;
    %orig(messages, seen);
}
+ (void)sendE2eeSingleChatDeliveredMessages:(id)messages isSeen:(BOOL)seen {
    if (PVUDropReceipt(&seen)) return;
    %orig(messages, seen);
}
+ (void)sendGroupChatDeliveredMessages:(id)messages isSeen:(BOOL)seen {
    if (PVUDropReceipt(&seen)) return;
    %orig(messages, seen);
}
+ (void)sendE2eeGroupChatDeliveredMessages:(id)messages isSeen:(BOOL)seen {
    if (PVUDropReceipt(&seen)) return;
    %orig(messages, seen);
}
%end

%hook UXInboxMessageCell
- (void)layoutSubviews {
    %orig;
    PVLockRow((UIView *)self);
    PVUMaskInboxCell((UIView *)self);
    PVXRowLight((UIView *)self);
}
- (void)configSubtitleView:(id)view item:(id)item { %orig; if (PVLockCount()) [(UIView *)self setNeedsLayout]; }
- (void)setSelected:(BOOL)on { %orig; PVXRowLight((UIView *)self); }
- (void)setHighlighted:(BOOL)on { %orig; PVXRowLight((UIView *)self); }
%end
%hook InboxListItem
- (void)setBackgroundColor:(UIColor *)color { %orig(PVXRowPaint((UIView *)self, color)); }
%end
%hook ReactionSummaryView
- (void)updateLayoutWithReactionStringArray:(id)list {
    %orig;
    UIView *chip = (UIView *)self;
    PVXGlassReactions(chip);
    __weak UIView *weak = chip;   // it is shown, and grows, a moment after it is drawn
    for (NSNumber *wait in @[ @0.0, @0.3, @0.9 ])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(wait.doubleValue*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            if (weak) PVXGlassReactions(weak);
        });
}
%end
// The one view Zalo shows a reaction in, whatever the place.
%hook _TtC19CommFeatureBusiness17ReactionImageView
- (void)updateViewWith:(id)icon { %orig; PVFacesDress((UIView *)self); }
- (void)resetImage { %orig; PVFacesDress((UIView *)self); }
- (void)layoutSubviews { %orig; PVFacesFit((UIView *)self); }
- (void)didMoveToWindow { %orig; if (((UIView *)self).window) PVFacesDress((UIView *)self); }
%end
// Both ways Zalo sends a reaction of one's own: from a chat, and from a photo over the whole screen.
%hook ChatDataManager
- (BOOL)processReactChats:(id)chats withReactionIcon:(id)icon trackingSource:(id)from sendSource:(unsigned long long)source {
    PVSuperGiven(icon);
    return %orig;
}
- (BOOL)processReactWithThreadID:(id)thread withGlobalID:(long long)global withClientID:(long long)client withMediaType:(int)media withMessageType:(int)type withReactionLog:(id)log withReactionIcon:(id)icon withMsgOwnerId:(id)owner {
    PVSuperGiven(icon);
    return %orig;
}
%end
%hook ESDataManager
- (id)getImageFromEmoticonEmojiString:(id)icon withSize:(CGSize)size shouldCache:(BOOL)cache { return PVFacesImage(icon, %orig); }
%end
// Groups that were left: what was deleted stays deleted.
%hook InboxTabViewController
- (void)_deleteHistoriesWithGrace:(id)histories withFolders:(id)folders { PVLeftAsked(histories); %orig; }
- (void)_onUndoDeletingSnackbar { PVLeftUndone(); %orig; }
%end
%hook LeaveGroupDataManager
- (void)deleteLeavedGroupWithThreadId:(id)thread { %orig; PVLeftDeleted(thread); }
- (void)addLeavedGroupWithGroupEntity:(id)group isBeingKicked:(BOOL)kicked leaveTime:(double)time {
    if (PVLeftStale(group, time)) return;
    %orig;
}
- (void)_checkCacheDeleteGroupAfterLoadDB { %orig; PVLeftSweep(); }
%end
// "Bạn đã được xóa khỏi nhóm …" came up again at every start for a kick long past: shown once.
%hook GroupFlowManager
- (void)updateUIChatWhenForceLeaveGroupWithId:(id)group isBlocked:(BOOL)blocked isSilent:(BOOL)silent {
    %orig(group, blocked, silent || PVLeftKickToldBefore(group));
}
%end
%hook EmoticonReactionView
- (void)layoutSubviews { %orig; PVXGlassFaces((UIView *)self); }
// Zalo lays the row out before it is on screen, and never again: look once it is there.
- (void)didMoveToWindow {
    %orig;
    if (!((UIView *)self).window) return;
    PVXGlassFaces((UIView *)self);
    __weak UIView *weak = (UIView *)self;
    dispatch_async(dispatch_get_main_queue(),^{ if (weak) PVXGlassFaces(weak); });
}
%end
%hook ChatSeenView
- (void)layoutSubviews { %orig; PVXGlassSeen((UIView *)self); }
- (void)showSeenAvatarViewIfNeeded {
    %orig;
    __weak UIView *weak = (UIView *)self;   // Zalo has just painted the chip again
    dispatch_async(dispatch_get_main_queue(),^{ if (weak) PVXGlassSeen(weak); });
}
%end

%hook UIApplication
- (void)setIdleTimerDisabled:(BOOL)disabled {
    %orig(disabled || PVUKeepAwake());
}
%end

%hook NSBundle
- (NSURL *)URLForResource:(NSString *)name withExtension:(NSString *)ext {
    if (self == NSBundle.mainBundle) {
        NSURL *sound = PVUMessageSound(name, ext);
        if (sound) return sound;
        NSURL *rep = PVStyleReplaceBundleResource(name, ext);
        if (rep) return rep;
    }
    return %orig;
}
- (NSString *)pathForResource:(NSString *)name ofType:(NSString *)ext {
    if (self == NSBundle.mainBundle) {
        NSURL *sound = PVUMessageSound(name, ext);
        if (sound) return sound.path;
        NSURL *rep = PVStyleReplaceBundleResource(name, ext);
        if (rep) return rep.path;
    }
    return %orig;
}
%end

static char kPVStyleReplacedKey;
%hook AVAudioPlayer
- (instancetype)initWithContentsOfURL:(NSURL *)url error:(NSError **)outError {
    NSURL *rep = PVStyleReplaceSoundURL(url);
    id obj = %orig(rep ?: url, outError);
    if (rep && obj) objc_setAssociatedObject(obj, &kPVStyleReplacedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return obj;
}
- (instancetype)initWithContentsOfURL:(NSURL *)url fileTypeHint:(NSString *)utiString error:(NSError **)outError {
    NSURL *rep = PVStyleReplaceSoundURL(url);
    id obj = %orig(rep ?: url, rep ? nil : utiString, outError);
    if (rep && obj) objc_setAssociatedObject(obj, &kPVStyleReplacedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return obj;
}
- (BOOL)play {
    if (objc_getAssociatedObject(self, &kPVStyleReplacedKey)) {
        self.volume = PVStyleTakeOver(self);
    }
    return %orig;
}
%end

%hook UITabBarItem
- (void)setTitle:(NSString *)title {
    if (PVXDropTabTitle(title)) return;
    %orig;
}
%end

%hook UITabBar
- (void)layoutSubviews {
    PVGlassTabBar(self);
    %orig;
}
- (void)didMoveToWindow {
    %orig;
    if (self.window) PVAttachTabPress(self);
}
%end

// Zalo's own player (ZMoviePlayerController) is handed a ZVideoItem.
%hook ZMoviePlayerController
- (void)setContentVideo:(id)item {
    %orig;
    [PVMedia.shared noteVideoItem:item];
    [PVMedia.shared notePlayer:self item:item];
}
%end

// Zalo's playback engines: FFmpeg-based ZFFMoviePlayer (Zalo Video, Nhật ký)
// and AVPlayer-based ZAVMediaPlayer.
%hook ZFFMoviePlayer
- (void)setContentURL:(id)url { %orig; [PVMedia.shared notePlayback:self]; }
- (void)prepareToPlay { %orig; [PVMedia.shared notePlayback:self]; }
- (void)play { %orig; [PVMedia.shared notePlayback:self]; }
%end
%hook ZAVMediaPlayer
- (void)setContentURL:(id)url { %orig; [PVMedia.shared notePlayback:self]; }
- (void)prepareToPlay { %orig; [PVMedia.shared notePlayback:self]; }
- (void)play { %orig; [PVMedia.shared notePlayback:self]; }
%end

// Zalo Video (kênh Video): nút tải trên từng video toàn màn hình.

// Zalo Video's own player (ZCHPlayerZAPlayerImpl) tells us when a video is
// ready / shows its first frame; that is when its URL can be read.
%hook _TtC8ZChannel21ZCHPlayerZAPlayerImpl
- (void)onPlayerPreparedToPlayWithNotification:(NSNotification *)n {
    %orig;
    [PVMedia.shared noteZChannelImpl:self object:n from:@"prepared"];
}
- (void)onPlayerDidRenderFirstFrameWithNotification:(NSNotification *)n {
    %orig;
    [PVMedia.shared noteZChannelImpl:self object:n from:@"first-frame"];
}
%end

%hook _TtCC8ZChannel21ZCHPlayerZAPlayerImpl19PrecacheV3Mechanism
- (void)onPreloadStart:(id)a url:(id)url {
    %orig;
    [PVMedia.shared noteZChannelPrecache:url];
}
%end

%hook _TtC8ZChannel13ZCHPlayerCell
- (void)layoutSubviews {
    %orig;
    [PVMedia.shared attachDownloadButtonToCell:(UIView *)self];
}
%end

// Nút Zalo PV ở tab Cá nhân (như dòng Facebook PV trong Menu) và giữ lâu thanh tab.
%hook ZSTabMeViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    [PVBookUI addQuickButtonTo:(UIViewController *)self];
}
- (void)viewDidLayoutSubviews {
    %orig;
    [PVBookUI addQuickButtonTo:(UIViewController *)self];
}
%end

%hook ZAPinBoardViewController
- (void)viewDidLayoutSubviews {
    %orig;
    UIViewController *board = (UIViewController *)self;
    @try { PVXGlassPinned(board); } @catch (NSException *e) {}
    dispatch_async(dispatch_get_main_queue(), ^{ @try { PVXGlassPinned(board); } @catch (NSException *e) {} });
}
%end

%hook ZaloTabBarViewController
// Ẩn tab: the hidden tabs never reach the bar; indices Zalo asks for are kept in range.
- (void)setViewControllers:(NSArray *)vcs animated:(BOOL)animated { %orig(PVXFilterTabs(vcs), animated); }
- (void)setViewControllers:(NSArray *)vcs { %orig(PVXFilterTabs(vcs)); }
- (void)setSelectedIndex:(NSUInteger)index {
    NSUInteger n = [[(UITabBarController *)self viewControllers] count];
    %orig(index < n ? index : 0);
    PVXFollowCovers();
}
- (void)changeSelectedTabIndex:(NSUInteger)index {
    NSUInteger n = [[(UITabBarController *)self viewControllers] count];
    %orig(index < n ? index : 0);
    PVXFollowCovers();
}
- (id)getItemAtIndex:(long long)index {
    long long at = PVXVisibleTabIndex(index);
    if (at < 0 || at >= (long long)[[(UITabBarController *)self tabBar].items count]) return nil;
    return %orig(at);
}
- (id)getTabbarViewWithIndex:(long long)index {
    long long at = PVXVisibleTabIndex(index);
    if (at < 0 || at >= (long long)[[(UITabBarController *)self tabBar].items count]) return nil;
    return %orig(at);
}
- (void)viewDidLayoutSubviews {
    %orig;
    @try { PVXCheckTabs((UITabBarController *)self); } @catch (NSException *e) {}
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    UIView *bar = nil;
    @try { bar = [(NSObject *)self valueForKey:@"tabBar"]; } @catch (NSException *e) {}
    if ([bar isKindOfClass:UIView.class]) PVAttachTabPress(bar);
    for (UIView *v in ((UIViewController *)self).view.subviews)
        if ([NSStringFromClass(v.class) rangeOfString:@"tab" options:NSCaseInsensitiveSearch].location != NSNotFound) PVAttachTabPress(v);
}
%end

// Chặn quảng cáo ở tầng dữ liệu: tin "Được tài trợ" trong danh sách chat,
// quảng cáo trong Nhật ký và Story quảng cáo không được tải về / đưa vào.
@interface NSObject (PVAdsSel)
- (void)processRemoveAllOldAds;
@end

static id PVEmptyLike(id r) {
    if ([r isKindOfClass:NSArray.class]) return @[];
    if ([r isKindOfClass:NSOrderedSet.class]) return [NSOrderedSet orderedSet];
    if ([r isKindOfClass:NSDictionary.class]) return @{};
    return r;
}

// Media Box: the clips, the banner and the suggested accounts are never fetched or built.
// Zalo's own builders answer nothing in these cases too, so the page simply has no such part.
%hook MediaboxListDataService
- (void)fetchVideoChannelData { if (!PVMedia.shared.blockAds) %orig; }
- (void)fetchSuggestionOAData { if (!PVMedia.shared.blockAds) %orig; }
- (void)fetchOAAdsMediaBox { if (!PVMedia.shared.blockAds) %orig; }
- (id)buildVideoChannelSection { return PVMedia.shared.blockAds ? nil : %orig; }
- (id)buildSuggestionData { return PVMedia.shared.blockAds ? nil : %orig; }
%end
%hook MediaBoxListViewModel
- (BOOL)isWaitingForVideoChannel { return PVMedia.shared.blockAds ? NO : %orig; }
%end
%hook QuickActionProcessor
- (id)getQuickActionMediaBoxWithViewType:(int)type { return PVMedia.shared.blockAds ? nil : %orig; }
%end

%hook InboxDataManager
// Zalo asks this for every row, folder and unread count: the one place to leave a chat out.
- (BOOL)isThreadNoShow:(id)entity { return %orig || PVXPromoThread(entity) || PVLeftHides(entity); }
- (void)_pullInboxAdsFromServer { if (PVMedia.shared.blockAds) return; %orig; }
- (void)pullRequestZinstantInboxAdsData { if (PVMedia.shared.blockAds) return; %orig; }
- (void)handleAdsReceive:(id)ads { if (PVMedia.shared.blockAds) return; %orig; }
- (void)createHistoryWithAdsData:(id)ads { if (PVMedia.shared.blockAds) return; %orig; }
- (void)checkPullZinstantAdsPromotion {
    if (!PVMedia.shared.blockAds) { %orig; return; }
    static BOOL cleaned;
    if (!cleaned) {
        cleaned = YES;
        PVLog(@"ads: removing sponsored chats from the chat list");
        @try { [(NSObject *)self performSelector:@selector(processRemoveAllOldAds)]; } @catch (NSException *e) {}
    }
}
%end

%hook TimelineState
- (id)adsFeeds { id r = %orig; return PVMedia.shared.blockAds ? PVEmptyLike(r) : r; }
%end
%hook TimelineStateBuilder
- (id)withAdsFeeds:(id)feeds { return %orig(PVMedia.shared.blockAds ? PVEmptyLike(feeds) : feeds); }
%end

%hook StoryAdsManager
- (id)storyAds { id r = %orig; return PVMedia.shared.blockAds ? PVEmptyLike(r) : r; }
+ (id)getStoryAdsMemory { id r = %orig; return PVMedia.shared.blockAds ? PVEmptyLike(r) : r; }
%end

// Gửi ảnh/video ở chất lượng cao nhất tài khoản được dùng. Zalo's picker quality: 0 = thường
// (nén), 1 = HD, 2 = gốc (see +[ZAPhotoExporter isHighQualityMainResourceForQuality:encodeType:]).
// "Gốc" belongs to a paid zCloud plan and the server decides: asked for without one, the
// photo came out worse than HD. Zalo's own answer (canSendOriginal) is followed.
#define PV_FULL (PVOriginal.fullPhotos)
#define PV_ORIG (PVMedia.shared.sendOriginal || PV_FULL)
#define kPVQualityOriginal [PVOriginal albumQuality]

%hook UXMediaPickerUnities
+ (long long)getSavedPickerQuality { return PV_ORIG ? kPVQualityOriginal : %orig; }
+ (long long)getCurrentChatPickerQuality { return PV_ORIG ? kPVQualityOriginal : %orig; }
+ (id)getSendingInfoPhotoItem:(id)item pickerType:(unsigned long long)type pickerQuality:(long long)q ownerId:(id)owner toUserId:(id)to isSendToGroup:(BOOL)group shouldRemoveEditPhoto:(BOOL)remove {
    return %orig(item, type, PV_ORIG ? kPVQualityOriginal : q, owner, to, group, remove);
}
+ (int)autoTrimVideoIfNeed:(id)item isHighQuality:(BOOL)hq { return %orig(item, PV_ORIG ? YES : hq); }
%end

%hook BaseChatTVC
// "… đang soạn tin" above the message box.
- (long long)checkDockTypingView { long long r = %orig; PVXGlassTyping(self); return r; }
- (long long)setCornerViewTypingChat { long long r = %orig; PVXGlassTyping(self); return r; }
%end

%hook BaseChatTVC
- (long long)getCurrentPhotoPickerQuality { return PV_ORIG ? kPVQualityOriginal : %orig; }
%end

// "Ép gửi ảnh gốc". HD is Zalo's own way for a large photo and needs no plan: only the phone
// makes it small, 2560 pixels on the long side, and compresses it. Neither is done here. The
// largest file the server takes for HD (its setting maxHDSize) is kept to: compression goes
// up step by step until the photo fits, and only then does Zalo shrink it.
%hook ChatDataManager
+ (unsigned long long)getMaxDimesionWithPickerQuality:(long long)q {
    return q == 1 && PV_FULL ? MAX(%orig, (unsigned long long)10000) : %orig;   // 10000 is Zalo's number for "Gốc"
}
+ (id)restrictImageDataWithImage:(id)image imageType:(unsigned long long)type encodeType:(unsigned long long)encode pickerQuality:(long long)q maxFileSize:(unsigned long long)most isReduceSize:(BOOL *)reduced photoSize:(CGSize *)size {
    Class encoder = %c(ZAChatImageEncoder);
    SEL sel = @selector(encodeImage:encodeType:compressionQuality:);
    if (q == 1 && PV_FULL && most && [image isKindOfClass:UIImage.class] && [encoder respondsToSelector:sel]) {
        CGSize own = ((UIImage *)image).size;
        static const double steps[] = { .97, .93, .88, .82 };
        for (int i = 0; i < 4 && own.width > 0 && own.height > 0; i++) @autoreleasepool {
            NSData *data = ((id (*)(id, SEL, id, unsigned long long, double))objc_msgSend)(encoder, sel, image, encode, steps[i]);
            if (!data.length) break;
            if (data.length >= most) continue;
            if (reduced) *reduced = NO;
            if (size) *size = own;
            PVLog(@"photo: full %.0fx%.0f kb=%lu most=%llu q=%d jxl=%d", own.width, own.height, (unsigned long)(data.length / 1024), most / 1024, (int)(steps[i] * 100 + .5), encode == 1);
            return data;
        }
        PVLog(@"photo: full too large %.0fx%.0f most=%llu", own.width, own.height, most / 1024);
    }
    return %orig;
}
%end
%hook ZAPhotoExporter
// With Zalo's newer format (1) the HD photo is the one main file, compressed like a small one.
- (id)exportPhotoDataForMediaId:(id)mid ownerId:(id)owner threadId:(id)thread withPHAsset:(id)asset expectSize:(CGSize)size encodeType:(unsigned long long)encode reduceRate:(double)rate shouldSaveThumb:(BOOL)thumb keepOriginal:(BOOL)keep identifierMsg:(id)msg exportQueue:(id)queue startExportHandler:(id)begin source:(long long)source completion:(id)completion {
    if (encode == 1 && !keep && PV_FULL) rate = MAX(rate, .95);
    return %orig(mid, owner, thread, asset, size, encode, rate, thumb, keep, msg, queue, begin, source, completion);
}
%end

%hook UXChatPickerViewController
- (void)setPickerQuality:(long long)q { %orig(PV_ORIG ? kPVQualityOriginal : q); }
%end
%hook UXChatPickerFullViewController
- (void)setPickerQuality:(long long)q { %orig(PV_ORIG ? kPVQualityOriginal : q); }
- (BOOL)mediaPickerPageView:(id)view isHighQualityForItem:(id)item { return PV_ORIG ? YES : %orig; }
%end
%hook ResourceUploadInfo
- (void)setPickerQuality:(long long)q { %orig(PV_ORIG ? kPVQualityOriginal : q); }
%end
%hook UploadResourceRequest
- (void)setPickerQuality:(long long)q { %orig(PV_ORIG ? kPVQualityOriginal : q); }
%end

%hook ResourceExportUploader
- (id)preUploadForAsset:(id)asset pickerQuality:(long long)q withMessageType:(unsigned long long)type toUserId:(id)to isE2eeChat:(BOOL)e2ee andRegisterDelegateForObject:(id)obj {
    return %orig(asset, PV_ORIG ? kPVQualityOriginal : q, type, to, e2ee, obj);
}
%end

%hook ChatDataManager
+ (id)createPhotoChatToUserId:(id)to isHighQuality:(BOOL)hq withDecorLog:(id)log isSendToGroup:(BOOL)group referenceSrc:(long long)src {
    return %orig(to, PV_ORIG ? YES : hq, log, group, src);
}
+ (id)createPhotoChatWithQuickMessageMedia:(id)media isHighQuality:(BOOL)hq ownerId:(id)owner toUserId:(id)to isSendToGroup:(BOOL)group referenceSrc:(long long)src {
    return %orig(media, PV_ORIG ? YES : hq, owner, to, group, src);
}
%end

%hook ZAChatVideoExporter
+ (id)exportVideoWithPHAsset:(id)asset isHighQuality:(BOOL)hq videoID:(id)vid mediaID:(id)mid saveToFile:(id)file entryPoint:(int)entry progressBlock:(id)progress completion:(id)completion {
    return %orig(asset, PV_ORIG ? YES : hq, vid, mid, file, entry, progress, completion);
}
+ (id)_exportVideoWithPHAsset:(id)asset isHighQuality:(BOOL)hq videoID:(id)vid mediaID:(id)mid saveToFile:(id)file entryPoint:(int)entry progressBlock:(id)progress completion:(id)completion transcodeUploadId:(id)tid {
    return %orig(asset, PV_ORIG ? YES : hq, vid, mid, file, entry, progress, completion, tid);
}
+ (void)exportEditedVideoResourcesWithVideoID:(id)vid forMediaID:(id)mid isHighQuality:(BOOL)hq entryPoint:(int)entry shouldSaveVideoToGallery:(BOOL)save videoOutputPath:(id)vout thumbOutputPath:(id)tout progressBlock:(id)progress completion:(id)completion {
    %orig(vid, mid, PV_ORIG ? YES : hq, entry, save, vout, tout, progress, completion);
}
+ (id)createVideoIdWithAssetUrl:(id)url isHighQuality:(BOOL)hq { return %orig(url, PV_ORIG ? YES : hq); }
%end

// Mở link bằng Safari (như Facebook PV): outside web links skip Zalo's
// in-app browser. Every overload of UrlHelper is covered, since callers use
// different ones; the in-app browser itself is the last net.
#define PV_SAFARI(u) if ([PVMedia.shared openInSafariIfExternal:(u)]) return
%hook UrlHelper
+ (void)openURL:(id)u withSourceId:(long long)a { PV_SAFARI(u); %orig; }
+ (void)openURL:(id)u withSourceId:(long long)a navigationMode:(long long)n { PV_SAFARI(u); %orig; }
+ (void)openURL:(id)u withSourceId:(long long)a withFeatureId:(long long)f navigationMode:(long long)n { PV_SAFARI(u); %orig; }
+ (void)openURL:(id)u withSourceId:(long long)a sourceOpen:(long long)s { PV_SAFARI(u); %orig; }
+ (void)openURL:(id)u withSourceId:(long long)a sourceOpen:(long long)s navigationMode:(long long)n { PV_SAFARI(u); %orig; }
+ (void)openURL:(id)u withSourceId:(long long)a sourceOpen:(long long)s withFeatureId:(long long)f navigationMode:(long long)n { PV_SAFARI(u); %orig; }
+ (void)openURL:(id)u withSourceId:(long long)a query:(id)q { PV_SAFARI(u); %orig; }
+ (void)openURL:(id)u withSourceId:(long long)a navigationMode:(long long)n query:(id)q { PV_SAFARI(u); %orig; }
%end

%hook ZCFChatActionHelper
+ (void)openURL:(id)u sourceId:(long long)a { PV_SAFARI(u); %orig; }
%end

static char kPVWebFirstLoad, kPVWebBounce;
// Close a web page we sent to Safari, but never in the middle of its own
// push/present animation: doing that leaves UIKit's transition view on top and
// every tap is swallowed (Zalo "treo" after sharing / coming back).
static void PVCloseWeb(UIViewController *vc, int tries) {
    if (!vc || tries > 20) return;
    if (vc.transitionCoordinator || vc.isBeingPresented || vc.isMovingToParentViewController || !vc.view.window) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ PVCloseWeb(vc, tries + 1); });
        return;
    }
    UINavigationController *nav = vc.navigationController;
    if (nav && nav.viewControllers.count > 1 && nav.topViewController == vc) [nav popViewControllerAnimated:YES];
    else if (vc.presentingViewController) [vc dismissViewControllerAnimated:YES completion:nil];
    else if (nav.presentingViewController) [nav dismissViewControllerAnimated:YES completion:nil];
}
%hook UXWebViewController
- (void)loadRequest:(NSURLRequest *)request {
    UIViewController *vc = (UIViewController *)self;
    if (!objc_getAssociatedObject(vc, &kPVWebFirstLoad)) {
        objc_setAssociatedObject(vc, &kPVWebFirstLoad, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if ([request isKindOfClass:NSURLRequest.class] && [PVMedia.shared openInSafariIfExternal:request.URL]) {
            objc_setAssociatedObject(vc, &kPVWebBounce, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ PVCloseWeb(vc, 0); });
            return;
        }
    }
    %orig;
}
%end

// Tải video: remember what Zalo plays.
%hook AVPlayerItem
- (instancetype)initWithAsset:(AVAsset *)asset automaticallyLoadedAssetKeys:(NSArray *)keys {
    id r = %orig;
    if ([asset isKindOfClass:AVURLAsset.class]) [PVMedia.shared noteVideoURL:((AVURLAsset *)asset).URL];
    return r;
}
- (instancetype)initWithURL:(NSURL *)url {
    id r = %orig;
    [PVMedia.shared noteVideoURL:url];
    return r;
}
- (instancetype)initWithAsset:(AVAsset *)asset {
    id r = %orig;
    if ([asset isKindOfClass:AVURLAsset.class]) [PVMedia.shared noteVideoURL:((AVURLAsset *)asset).URL];
    return r;
}
%end

%hook AVPlayer
- (void)replaceCurrentItemWithPlayerItem:(AVPlayerItem *)item {
    %orig;
    if ([item.asset isKindOfClass:AVURLAsset.class]) [PVMedia.shared noteVideoURL:((AVURLAsset *)item.asset).URL];
}
%end

// The rows of Zalo's settings.
%hook BasicSettingCellV2
- (void)layoutSubviews { %orig; PVXSettingRow((UIView *)self); }
%end
%hook PersonalInfoSettingCell
- (void)layoutSubviews {
    %orig;
    PVXAccountCard((UIView *)self);
    __weak UIView *weak = (UIView *)self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.32*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ if (weak) PVXAccountCard(weak); });
}
%end
@interface ZDSSwitch : UIView
- (CALayer *)zdsTrackLayer;
@end
%hook ZDSSwitch
- (void)setZdsStateViewModel:(id)model { %orig; if (PVInkOn()) PVInkSwitch([self zdsTrackLayer]); }
- (void)layoutSubviews { %orig; if (PVInkOn()) PVInkSwitch([self zdsTrackLayer]); }
%end

%hook GreyStrangerActionView
- (void)layoutSubviews { %orig; PVXGlassStranger((UIView *)self); }
%end
%hook RolledMediaView
- (void)layoutSubviews { %orig; PVXGlassRolled((UIView *)self); }
%end
%hook _TtC14ZAChatBubbleUI13AccessoryView
- (void)layoutSubviews { %orig; PVXGlassAccessory((UIView *)self); }
%end
%hook ChatFooterActionView
- (void)layoutViews { %orig; PVXGlassFooter((UIView *)self); }
%end
%hook ZDSButton
- (void)layoutSubviews { %orig; PVXGlassRound((UIView *)self); }
- (void)_zdsUpdateBackgroundColor { %orig; PVXGlassRound((UIView *)self); }
%end
%hook InputFunctionCell
- (void)layoutSubviews { %orig; PVXGlassFunction((UIView *)self); }
%end
%hook HNSegmentedControl
- (void)layoutSubviews { %orig; PVXGlassSwitch((UIView *)self); }
%end
// The day beside the scroll bar while a chat is scrolled: drawn on a text layer, not a view.
%hook MSTimeScrollBarTextLayer
- (void)fadeInText { %orig; PVXGlassDate((CALayer *)self, 1); }
- (void)fadeOutText { %orig; PVXGlassDate((CALayer *)self, 0); }
- (void)updateTextFrame { %orig; PVXGlassDate((CALayer *)self, -1); }
- (void)setPosition:(CGPoint)at { %orig; PVXGlassDate((CALayer *)self, -1); }
- (void)setBounds:(CGRect)bounds { %orig; PVXGlassDate((CALayer *)self, -1); }
%end
// The call page.
%hook NZButton
- (void)setImage:(UIImage *)image forState:(UIControlState)state { UIImage *sign = PVXCallSign((UIButton *)self, image, state); %orig(sign, state); }
- (void)layoutSubviews { %orig; PVXCallButton((UIButton *)self); }
%end
%hook ZCallIconLabelView
- (void)layoutSubviews { %orig; PVXCallNote((UIView *)self); }
%end
%hook ZCallFullDeviceStatusView
- (void)layoutSubviews { %orig; PVXCallNote((UIView *)self); }
%end
%hook _TtC17ZACallComponentUI20ZACallbackgroundView
- (void)layoutSubviews { %orig; PVXCallBack((UIView *)self, -1); }
- (void)showNormalBackgroundWithAnimated:(BOOL)animated { %orig; PVXCallBack((UIView *)self, 1); }
- (void)showDimNormalBackground { %orig; PVXCallBack((UIView *)self, 1); }
- (void)showDimNormalBackgroundWithAnimated:(BOOL)animated { %orig; PVXCallBack((UIView *)self, 1); }
- (void)showImageBackgroundWithAnimated:(BOOL)animated { %orig; PVXCallBack((UIView *)self, 0); }
- (void)showDimImageBackgroundWithAnimated:(BOOL)animated { %orig; PVXCallBack((UIView *)self, 0); }
- (void)showImageBackgroundWith:(id)image identifier:(id)name animated:(BOOL)animated { %orig; PVXCallBack((UIView *)self, 0); }
- (void)showDimImageBackgroundWith:(id)image identifier:(id)name animated:(BOOL)animated { %orig; PVXCallBack((UIView *)self, 0); }
- (void)hideAllViews { %orig; PVXCallBack((UIView *)self, 0); }
%end
// "Cập nhật trạng thái", a page drawn by Zalo's server.
%hook _TtC15ZSOCEmojiStatus18EmojiStatusManager
- (void)openEmojiStatusComposerWithSource:(long long)source { PVXStatusAsked(); %orig; }
%end
%hook ZInstantActionListViewController
- (void)viewWillAppear:(BOOL)animated { %orig; PVXStatusPage((UIViewController *)self); }
- (void)zinstantActionListView:(id)view didLoadWithRoot:(id)root { %orig; PVXStatusPage((UIViewController *)self); }
- (void)zinstantActionListView:(id)view didUpdateViewWithRoot:(id)root { %orig; PVXStatusPage((UIViewController *)self); }
%end
%hook ZINSIOSView
- (void)reloadView { %orig; PVXStatusPart(); PVXZinsPart((UIView *)self); }
%end
%hook TimeTableItemCell
- (void)layoutSubviews { %orig; PVXGlassDay((UIView *)self); }
%end
%hook ReactionAnimatingView
- (void)showWithCount:(long long)count exploseBlock:(id)burst completion:(id)done { %orig; PVXGlassCount((UIView *)self, YES); }
- (void)hideWithCompletion:(id)done { PVXGlassCount((UIView *)self, NO); %orig; }
%end

%hook StickerTableItemCell
- (void)updateRecallViewWithStickerItem:(id)item {
    %orig;
    [PVAntiRecall.shared decorateSticker:(UIView *)self item:item];
}
%end

%hook TalkTableItem
- (id)shortTimeText { return PVUExactTime(self, %orig); }
%end
%hook ALGroupInfoCollectionViewCell
- (void)layoutSubviews { %orig; PVXGlassNotice((UIView *)self); }
%end
%hook ALGroupInfoTableItemCell
- (void)layoutSubviews { %orig; PVXGlassNotice((UIView *)self); }
%end

%hook ALStoryMessageTableItemCell
- (void)applyMenuButtonImageConfigNormal:(id)normal highlighted:(id)pressed selected:(id)chosen {
    PVGlassBubblePlan(normal);
    %orig;
    PVGlassBubblePlan(nil);
}
%end
// The four shortcuts under "Noel của bạn thế nào?".
%hook ZAHintFeedSuggestionButton
- (void)layoutSubviews {
    PVXHintRow((UIView *)self);
    %orig;
    PVXHintChip((UIView *)self);
}
%end

%hook ALChatTableItemCell
- (void)applyMenuButtonImageConfigNormal:(id)normal highlighted:(id)pressed selected:(id)chosen {
    PVGlassBubblePlan(normal);
    %orig;
    PVGlassBubblePlan(nil);
}
- (void)displayTalkTableItem:(id)item shouldRetryDownload:(BOOL)retry {
    %orig;
    [PVAntiRecall.shared noteCell:(UIView *)self item:item];
    [PVAntiRecall.shared decorateCell:(UIView *)self];
    // A template card is drawn after the cell is filled in.
    if ([NSStringFromClass([(id)self class]) isEqualToString:@"ALInstantTableItemCell"]) {
        __weak UIView *weak = (UIView *)self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.5*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            if (weak) PVGlassBubbleCell(weak);
        });
    }
}
- (void)layoutSubviews {
    %orig;
    [PVAntiRecall.shared decorateCell:(UIView *)self];
    double cost = PVXCostBegin();
    PVGlassBubbleCell((UIView *)self);
    PVXCostEnd(cost);
    PVXGlassChatButtons((UIView *)self);
    PVXGlassNames((UIView *)self);
    PVXBubbleWords((UIView *)self);
    PVUTapCopy((UIView *)self);
}
- (void)prepareForReuse {
    [PVAntiRecall.shared restoreCell:(UIView *)self];
    %orig;
    PVGlassBubbleReuse((UIView *)self);
}
%end

// A voice message made from a chosen file: tell the uploader where the file is.
%hook ZAUploadModel
// A time already used up on the first try refused every later one at once.
- (long long)uploadTimeOut {
    long long left = %orig;
    NSString *path = [(id)self respondsToSelector:NSSelectorFromString(@"localFilePath")] ? ((id (*)(id, SEL))objc_msgSend)(self, NSSelectorFromString(@"localFilePath")) : nil;
    return PVXVoiceOurs(path) ? MAX(left, 240) : left;
}
// Despite its name it gives nothing back: it writes the path into the model. Taken for an
// object, what happened to be left in the register was kept and let go again on every
// photo, video and file sent, which can end the app.
- (void)getDataFilePathForChat:(id)chat {
    %orig;
    NSString *mine = PVXVoiceFile(chat);
    if (!mine) return;
    NSString *found = [(id)self respondsToSelector:NSSelectorFromString(@"localFilePath")] ? ((id (*)(id, SEL))objc_msgSend)(self, NSSelectorFromString(@"localFilePath")) : nil;
    BOOL own = [found isKindOfClass:NSString.class] && found.length && [NSFileManager.defaultManager fileExistsAtPath:found];
    PVLog(own ? @"voice: upload path found by zalo" : @"voice: upload path used");
    PVXVoiceOnItsWay(chat, own ? found : mine);
    if (own) return;
    @try { [(NSObject *)self setValue:mine forKey:@"localFilePath"]; } @catch (NSException *e) {}
}
%end
// Zalo's list of accounts is short by a setting of its own. Room for a few more.
%hook FeatureManager
- (long long)maxSwitchAccount { return MAX(%orig, 8); }
%end
%hook ZAUploadManager
- (void)uploadFailWithModel:(id)model withInfo:(id)info {
    NSString *path = [model respondsToSelector:NSSelectorFromString(@"localFilePath")] ? ((id (*)(id, SEL))objc_msgSend)(model, NSSelectorFromString(@"localFilePath")) : nil;
    %orig;
    if ([path isKindOfClass:NSString.class]) PVXVoiceRefused(path, info);
}
%end
static _Atomic double gStickerAt = -1000;
%hook StickerCollectionViewCell
- (void)launcherButtonStickerDidTouchedUp:(id)button {
    gStickerAt = CACurrentMediaTime();
    PVLog(@"sticker: pressed");
    %orig;
}
%end
%hook GIFCollectionViewCell
- (void)launcherButtonStickerDidTouchedUp:(id)button {
    gStickerAt = CACurrentMediaTime();
    PVLog(@"sticker: pressed");
    %orig;
}
%end
// "Số tài khoản" in the chat: a page of Zalo's own that sends through its server. Someone could
// not send one; these lines tell how far it came. Step names only, no number, bank or name.
@interface NSObject (PVBankStep)
- (NSString *)actionName;
@end
%hook QRWalletAttachmentViewController
- (void)viewDidLoad { %orig; PVLog(@"bank: page opened"); }
- (void)_updateUIWhenLoadSuccess { %orig; PVLog(@"bank: page ready"); }
- (void)_updateUIWhenLoadFailed { %orig; PVLog(@"bank: page not loaded"); }
- (void)zinstantProcessAction:(id)action callback:(id)callback {
    NSString *name = [action respondsToSelector:@selector(actionName)] ? [action actionName] : nil;
    if ([name isKindOfClass:NSString.class]) PVLog(@"bank: step %@", name);
    %orig;
}
- (void)didFinishSendAttachmentWithFailedTaskID:(int)failed hasSuccessTask:(BOOL)some {
    PVLog(@"bank: finished sent=%d failed=%d", some, failed);
    %orig;
}
%end
%hook QRWalletAttachmentProcessor
- (void)_sendTextBankCardWithObject:(id)card completion:(id)done error:(id)error { PVLog(@"bank: card sent as words"); %orig; }
%end
%hook StickerPanelNavigationViewCell
- (void)updateHighlightedStyle:(BOOL)chosen animated:(BOOL)animated {
    %orig;
    PVXGlassStickerTab((UIView *)self);
}
%end
%hook BaseChatTVC
- (void)stickerPanelView:(id)panel didSelectItemESEntity:(id)item sourceLog:(id)log {
    gStickerAt = CACurrentMediaTime();
    PVLog(@"sticker: tapped");
    %orig;
}
- (void)stickerPanelView:(id)panel didSelectRecentEntity:(id)item sourceLog:(id)log {
    gStickerAt = CACurrentMediaTime();
    PVLog(@"sticker: tapped");
    %orig;
}
%end
%hook ZAChatSendingManager
- (void)__updateSendingStatusWithChat:(id)chat destList:(id)list success:(BOOL)success error:(id)error {
    %orig;
    PVXVoiceAnswered(chat, success, error);
    // Stickers that do not go out: the kind of message and Zalo's error number, nothing else.
    SEL kind = NSSelectorFromString(@"mediatype");
    long long type = [chat respondsToSelector:kind] ? ((long long (*)(id, SEL))objc_msgSend)(chat, kind) : -1;
    if (!success || gStickerAt > CACurrentMediaTime() - 20)
        PVLog(@"send: type=%lld ok=%d code=%ld", type, success, [error isKindOfClass:NSError.class] ? (long)[(NSError *)error code] : 0L);
}
%end

%hook MenuButton
// A bubble can get its size after its cell has laid out, which left it without glass.
- (void)layoutSubviews {
    %orig;
    PVGlassBubble((UIButton *)self);
}
- (void)setBackgroundImage:(UIImage *)image forState:(UIControlState)state {
    %orig(PVGlassBubbleImage((UIButton *)self, image, state), state);
}
- (void)az_setBackgroundImage:(UIImage *)image forState:(UIControlState)state {
    %orig(PVGlassBubblePair((UIButton *)self, image, state), state);
}
%end

// The steps Zalo takes with iOS's call screen, with the time each one held the app. When
// a call freezes, the log ends at the step that never came back.
// The pictures of a call that is being filmed, for PVCallVideo.
static __thread double gDrawn;                   // dots of the layer being drawn to
static double PVDots(id layer) {
    CGSize size = [layer isKindOfClass:CAMetalLayer.class] ? ((CAMetalLayer *)layer).drawableSize : CGSizeZero;
    return size.width * size.height;
}
%hook ZRTCNV12MetalRenderer
- (BOOL)renderFrame:(void *)frame to:(id)layer {
    if (PVCallPictureWanted()) gDrawn = PVDots(layer);
    return %orig;
}
- (void *)createTextureFromPixelBuffer:(void *)picture pixelFormat:(unsigned long long)format planeIndex:(unsigned long long)plane {
    if (plane == 0 && PVCallPictureWanted()) PVCallPicture((__bridge const void *)self, (CVPixelBufferRef)picture, gDrawn);
    return %orig;
}
%end
static __thread struct { int count; const uint8_t *from[3]; size_t stride[3], width, height; } gPlanes;
%hook ZRTCI420MetalRenderer
- (BOOL)renderFrame:(void *)frame to:(id)layer {
    if (PVCallPictureWanted()) gDrawn = PVDots(layer);
    return %orig;
}
- (BOOL)copyTextureDataFromFrame:(const void *)frame {
    if (!PVCallPictureWanted()) return %orig;
    gPlanes.count = 1;                           // 1 + the planes seen; 0 is off
    BOOL done = %orig;
    if (gPlanes.count == 4) {                    // the frame still holds its planes here
        CVPixelBufferRef picture = PVCallPictureFromPlanes(gPlanes.from, gPlanes.stride, gPlanes.width, gPlanes.height);
        if (picture) { PVCallPicture((__bridge const void *)self, picture, gDrawn); CVPixelBufferRelease(picture); }
    }
    gPlanes.count = 0;
    return done;
}
- (BOOL)copyImageData:(const void *)data stride:(unsigned long long)stride toTexture:(id<MTLTexture>)texture {
    int n = gPlanes.count;
    if (n >= 1 && n <= 3 && data) {
        gPlanes.from[n - 1] = (const uint8_t *)data; gPlanes.stride[n - 1] = stride;
        if (n == 1) { gPlanes.width = texture.width; gPlanes.height = texture.height; }
        gPlanes.count = n + 1;
    }
    return %orig;
}
%end

%hook RTCVideoCaptureIosObjC
- (void)captureOutput:(id)output didOutputSampleBuffer:(CMSampleBufferRef)sample fromConnection:(AVCaptureConnection *)connection {
    if (sample && PVCallPictureWanted()) {
        // Zalo may leave the camera's picture lying on its side and turn it later.
        AVCaptureVideoOrientation way = connection.videoOrientation;
        PVCallOwnPicture(CMSampleBufferGetImageBuffer(sample), way == AVCaptureVideoOrientationPortrait ? 0 : way == AVCaptureVideoOrientationPortraitUpsideDown ? 2 : 1);
    }
    %orig;
}
%end

%hook ProviderDelegate
- (void)providerDidReset:(id)provider { PVCallNote(@"provider reset by the system", 0); %orig; }
- (void)_initialize { if (!PVCallsMayRegister()) return; PVCallsRegistered(); %orig; }
- (void)reportNewIncomingCallWithUUID:(id)uuid shouldIncludeInRecents:(BOOL)recents isVideoCall:(BOOL)video update:(id)update source:(long long)source completion:(id)completion {
    if (PVOwnCalls()) {                          // told what it hears when iOS will not take a call: it rings by itself
        void (^answer)(NSError *) = completion;
        if (answer) dispatch_async(dispatch_get_main_queue(), ^{ answer([NSError errorWithDomain:CXErrorDomainIncomingCall code:CXErrorCodeIncomingCallErrorUnknown userInfo:nil]); });
        return;
    }
    PVCallsTakeBack();
    %orig;
}
- (void)triggerReportNewIncomingCallWithVideo:(BOOL)video delay:(BOOL)delay completion:(id)completion {
    PVCallsTakeBack();
    %orig;
}
- (void)provider:(id)provider performAnswerCallAction:(id)action {
    CFTimeInterval began = CACurrentMediaTime();
    PVCallStep(@"answer");
    %orig;
    PVCallStep([NSString stringWithFormat:@"answered in %d ms", (int)MIN(999999, (CACurrentMediaTime() - began) * 1000)]);
}
- (void)provider:(id)provider performEndCallAction:(id)action {
    CFTimeInterval began = CACurrentMediaTime();
    PVCallEnding();
    PVCallStep(@"end");
    %orig;
    PVCallStep([NSString stringWithFormat:@"ended in %d ms", (int)MIN(999999, (CACurrentMediaTime() - began) * 1000)]);
}
- (void)provider:(id)provider didActivateAudioSession:(id)session { PVCallStep(@"audio on"); %orig; }
- (void)provider:(id)provider didDeactivateAudioSession:(id)session { PVCallStep(@"audio off"); %orig; }
%end

// Zalo can do these steps without waiting (its own zrtcAsync switch, set by its server). It
// is turned on for the one step that finds the call queue held up; all others stay as they
// are. A step already running on the queue is left alone.
static BOOL gCallNoWait;                         // main thread only
static BOOL PVCallMustNotWait(ZrtpVoipService *service, BOOL always) {
    if (!NSThread.isMainThread || (!always && !PVCallQueueInDoubt())) return NO;
    if (![service respondsToSelector:@selector(moduleQueueTag)] || ![service respondsToSelector:@selector(voipServiceQueue)]) return NO;
    void *tag = service.moduleQueueTag;
    if (!tag || dispatch_get_specific(tag)) return NO;
    return !PVCallQueueAnswers(service.voipServiceQueue);
}
%hook ZrtpVoipService
- (void)finishCallByReason:(long long)reason { %orig; PVOwnCallFinished(); }
// Refused by iOS, Zalo asks its server for the call a second time.
- (void)requestNewVoiceCall {
    static long long last; static CFTimeInterval at;   // Zalo's call queue only
    if (PVOwnCalls()) {
        id entity = [self respondsToSelector:NSSelectorFromString(@"callEntity")] ? ((id (*)(id, SEL))objc_msgSend)(self, NSSelectorFromString(@"callEntity")) : nil;
        SEL number = NSSelectorFromString(@"callID");
        long long now = [entity respondsToSelector:number] ? ((long long (*)(id, SEL))objc_msgSend)(entity, number) : 0;
        if (now && now == last && CACurrentMediaTime() - at < 5) return;
        last = now; at = CACurrentMediaTime();
    }
    %orig;
}
// "Loa của bạn bị lỗi" starts here, with Zalo's own number for it.
- (void)voipStreamOnAudioDeviceError:(id)stream withCode:(long long)code {
    PVCallSoundFault((long)code);
    %orig;
}
- (void)runSyncInModuleQueue:(id)block {
    if (!PVCallMustNotWait(self, YES)) { %orig; return; }
    BOOL before = gCallNoWait;
    gCallNoWait = YES;
    %orig;
    gCallNoWait = before;
}
- (void)getSyncInModuleQueue:(id)block {
    if (!PVCallMustNotWait(self, NO)) { %orig; return; }
    BOOL before = gCallNoWait;
    gCallNoWait = YES;
    %orig;
    gCallNoWait = before;
}
%end
%hook ZCallFeatureConfiguration
- (BOOL)zrtcAsync { return (NSThread.isMainThread && gCallNoWait) ? YES : %orig; }
%end

// Another person's profile photo or cover: black in a screenshot, by a mark set where the
// two are opened. The same viewer shows other pictures, which keep what Zalo says of them.
static BOOL gFaceOpening;                        // main thread
%hook ProfilePhoto
- (void)viewAvatarOfProfile:(id)profile fromView:(id)view thumb:(id)thumb { gFaceOpening = PVFaceShots(); %orig; gFaceOpening = NO; }
- (void)viewCoverOfProfile:(id)profile fromView:(id)view thumb:(id)thumb { gFaceOpening = PVFaceShots(); %orig; gFaceOpening = NO; }
%end
%hook UXSocialMediaViewControllerContext
- (void)setNeedBlockScreenShot:(BOOL)block { %orig(block && !gFaceOpening); }
%end

// Zalo's calls the own way: see PVOwnCall.h. The switch is Zalo's; its servers no longer turn
// it off, but all the code behind it is there and is used whenever iOS refuses a call.
%hook CallEntity
- (void)setIsUseCallkit:(BOOL)use {
    BOOL own = PVOwnCalls();
    %orig(use && !own);
    if (own && use) PVOwnCallBegins(NO);
}
%end
%hook GroupCallEntity
- (void)setIsUseCallkit:(BOOL)use {
    BOOL own = PVOwnCalls();
    %orig(use && !own);
    if (own && use) PVOwnCallBegins(YES);
}
%end
// With Siri allowed Zalo leaves all of a call's start to iOS.
%hook ChatFeatureSettings
- (BOOL)enableSiri { return %orig && !(PVOwnCallPlacedNow() && PVOwnCalls()); }
%end
// Apple's call push also comes while Zalo is open. It then made one call into two: Zalo's own
// and one of iOS's, which stayed when the first was over. iOS asks for its report only when
// the app is not in front, so there the push just hands its message to Zalo.
static __thread BOOL gPushInFront;
static void PVPushWithoutReport(dispatch_block_t report) {
    double at = CACurrentMediaTime();
    PVCallNote(@"push while open, not told to ios", 0);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        // The message itself did not reach Zalo: better iOS's call screen than no call.
        if (PVOwnCallOn() || PVOwnCallLastAt() > at - 10 || PVCallTalking()) return;
        PVCallNote(@"push without a call, told to ios", 0);
        PVOwnCallPushed();
        report();
    });
}
%hook PushKitFlowManager
- (void)APNSHandler:(id)handler didReceiveIncomingPushWithPayloadDictionary:(id)payload forType:(id)type {
    BOOL front = PVAppInFront() && PVOwnCalls();
    if (!front) PVOwnCallPushed();
    gPushInFront = front;
    %orig;
    gPushInFront = NO;
}
- (void)showDummyCallkitWithVideo:(BOOL)video { if (!gPushInFront) %orig; }
%end
%hook ZrtpVoipService
- (void)reportNewIncommingCallToCallKitWithId:(long long)call partnerID:(long long)partner receiverId:(long long)receiver displayName:(id)name isVideoCall:(BOOL)video isOACall:(BOOL)oa {
    if (!gPushInFront) { %orig; return; }
    PVPushWithoutReport(^{ [self reportNewIncommingCallToCallKitWithId:call partnerID:partner receiverId:receiver displayName:name isVideoCall:video isOACall:oa]; });
}
- (void)reportIncommingCallGroupToCallKitWithId:(long long)call inviterId:(long long)inviter groupId:(long long)group groupName:(id)name receiverId:(long long)receiver isVideoCall:(BOOL)video {
    if (!gPushInFront) { %orig; return; }
    PVPushWithoutReport(^{ [self reportIncommingCallGroupToCallKitWithId:call inviterId:inviter groupId:group groupName:name receiverId:receiver isVideoCall:video]; });
}
%end
static void PVRefuseStart(id completion) {
    void (^answer)(NSError *) = completion;
    if (answer) dispatch_async(dispatch_get_main_queue(), ^{ answer([NSError errorWithDomain:CXErrorDomainRequestTransaction code:CXErrorCodeRequestTransactionErrorUnknownCallProvider userInfo:nil]); });
    PVOwnCallStarts();
}

%hook CXCallController
- (void)requestTransaction:(CXTransaction *)transaction completion:(id)completion {
    BOOL starts = NO;
    for (CXAction *a in transaction.actions) if ([a isKindOfClass:CXStartCallAction.class]) starts = YES;
    if (starts && PVOwnCalls()) { PVRefuseStart(completion); return; }
    if (starts && PVCallsTakeBack()) {           // iOS hears of the two on different lines: the registration first
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [self requestTransaction:transaction completion:completion]; });
        return;
    }
    for (CXAction *a in transaction.actions) {
        if (![a isKindOfClass:CXStartCallAction.class]) continue;
        CXStartCallAction *s = (CXStartCallAction *)a;
        PVCallComing();
        PVCallStep(@"placing");
        [PVRecorder.shared noteCall:s.callUUID name:s.contactIdentifier.length ? s.contactIdentifier : s.handle.value];
    }
    %orig;
}
- (void)requestTransactionWithAction:(CXAction *)action completion:(id)completion {
    if ([action isKindOfClass:CXStartCallAction.class]) {
        if (PVOwnCalls()) { PVRefuseStart(completion); return; }
        if (PVCallsTakeBack()) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [self requestTransactionWithAction:action completion:completion]; });
            return;
        }
        CXStartCallAction *s = (CXStartCallAction *)action;
        PVCallComing();
        PVCallStep(@"placing");
        [PVRecorder.shared noteCall:s.callUUID name:s.contactIdentifier.length ? s.contactIdentifier : s.handle.value];
    }
    %orig;
}
%end

static BOOL PVIsChatScreen(UIViewController *vc) {
    static Class base; static dispatch_once_t once;
    dispatch_once(&once, ^{ base = NSClassFromString(@"BaseChatTVC"); });
    return base && [vc isKindOfClass:base];
}

// Comments of Nhật ký that somebody took back (PVComments).
%hook SocialDataParser
+ (id)parseCommentDictionary:(NSDictionary *)sent atIndex:(long long)index numTotal:(long long)total {
    id entity = %orig;
    PVCommentsParsed(entity, sent);
    return entity;
}
%end
%hook FeedCommentManager
+ (void)getAndParseFeedCommentListByFeedId:(NSString *)post lastComment:(NSString *)last parentFeedMemoryId:(id)memory sourceType:(long long)source success:(PVCommentsDone)done failure:(id)failure {
    %orig(post, last, memory, source, PVCommentsPage(post, last, done), failure);
}
%end
%hook PhotoCommentManager
+ (void)getAndParsePhotoCommentListByPhotoId:(NSString *)photo sourceId:(id)from lastComment:(NSString *)last parentFeedMemoryId:(id)memory sourceType:(long long)source success:(PVCommentsDone)done failure:(id)failure {
    %orig(photo, from, last, memory, source, PVCommentsPage(photo ? [@"p" stringByAppendingString:photo] : nil, last, done), failure);
}
%end
%hook SingleRequestManager
+ (void)removeCommentOnFeed:(id)post comment:(id)comment feedMemoryId:(id)memory success:(id)done failure:(id)failure { PVCommentsForget(comment); %orig; }
+ (void)removeCommentByPhotoId:(id)photo commentId:(id)comment feedMemoryId:(id)memory sourceId:(id)from success:(id)done failure:(id)failure { PVCommentsForget(comment); %orig; }
%end

%hook _ZDSNavigationBarBackgroundView
- (void)setBackgroundColor:(UIColor *)color { %orig(PVXHeaderColor((UIView *)self, color)); }
- (void)layoutSubviews {
    %orig;
    PVXHeaderLayout((UIView *)self);
}
- (void)didMoveToWindow {
    %orig;
    UIView *view = (UIView *)self;
    if (view.window) view.backgroundColor = PVXHeaderWanted(view);
}
%end

%hook UIViewController
// Before the first frame, so the screen does not flash solid and then change.
- (void)viewIsAppearing:(BOOL)animated {
    %orig;
    if (PVIsChatScreen(self)) { PVXApplyChatWallpaper(self); PVComposerPrepare(self); PVLockChatAppears(self); }
    else PVXApplyAppWallpaper(self);
    PVGlassChatBar(self);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    PVStyleScreenAppeared(self);
    PVXSurfaceReturned(self);
    PVGlassHeader(self);
    PVXCaptureUI(self);
    PVXCaptureButtons(self);
    PVXNoteSolid(self);
    if (!PVIsChatScreen(self)) return;
    [PVChat setCurrent:self];
    PVComposerShow(self);
    PVXApplyChatWallpaper(self);
    PVLockChatShown(self);
    if (!PVLockCovers(self)) [PVBookUI attachFloatButtonTo:self];
}
- (void)viewWillDisappear:(BOOL)animated {
    %orig;
    PVStyleCallLayout(self, YES);
    if (PVIsChatScreen(self)) { [PVBookUI detachFloatButtonFrom:self]; PVTranslateLeave(self); PVLockChatLeaves(self); }
}
// Not on viewWillDisappear: the bar is still on screen for the whole swipe back.
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    dispatch_async(dispatch_get_main_queue(), ^{ PVGlassPrune(); });
    if (PVIsChatScreen(self)) { PVComposerHide(self); PVLockChatGone(self); }
}
- (void)viewDidLayoutSubviews {
    %orig;
    PVStyleCallLayout(self, NO);
    if (PVIsChatScreen(self)) {
        PVComposerLayout(self);
        if (PVLockCovers(self)) PVLockChatLayout(self);
        else if (PVChat.current == self) [PVBookUI attachFloatButtonTo:self];
    }
    if (!PVIsChatScreen(self)) PVXApplyAppWallpaper(self);
    PVGlassHeader(self);
}
%end

@interface PVGestureTarget : NSObject
@end
@implementation PVGestureTarget
+ (void)open:(UITapGestureRecognizer *)g { if (g.state == UIGestureRecognizerStateRecognized) [PVCallUI openList]; }
@end

%hook UIWindow
- (void)sendEvent:(UIEvent *)event { PVSuperTouched(event, self); %orig; }
- (void)becomeKeyWindow {
    %orig;
    static char kAdded;
    if (objc_getAssociatedObject(self, &kAdded)) return;
    UITapGestureRecognizer *g = [[UITapGestureRecognizer alloc] initWithTarget:PVGestureTarget.class action:@selector(open:)];
    g.numberOfTouchesRequired = 3;
    g.numberOfTapsRequired = 2;
    g.cancelsTouchesInView = NO;
    [self addGestureRecognizer:g];
    objc_setAssociatedObject(self, &kAdded, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
%end

static void PVIntroduceOnce(void) {
    static BOOL tried;
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    if (tried || [d boolForKey:@"pvbiz.introduced.3"]) return;
    tried = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) { tried = NO; return; }
        UIWindow *key = nil;
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
            if ([s isKindOfClass:UIWindowScene.class] && s.activationState == UISceneActivationStateForegroundActive)
                for (UIWindow *w in ((UIWindowScene *)s).windows) if (w.isKeyWindow) key = w;
        UIViewController *top = key.rootViewController;
        while (top.presentedViewController) top = top.presentedViewController;
        if (!top || top.isBeingPresented || top.isBeingDismissed || top.transitionCoordinator ||
            [top isKindOfClass:UIAlertController.class] || [top isKindOfClass:UIActivityViewController.class]) { tried = NO; return; }
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Zalỏ Business · Bản quyền iOSVN"
            message:@"Mở Zalỏ Business: nút bánh răng nhỏ ở tab Cá nhân, thẻ cam trong Cài đặt, giữ lâu thanh tab, hoặc chạm 2 lần bằng 3 ngón.\n\nBản quyền © 2026 iOSVN (iosvn.com.vn) · GNU GPL v3."
            preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"Mở ngay" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [PVCallUI openList]; }]];
        [a addAction:[UIAlertAction actionWithTitle:@"Để sau" style:UIAlertActionStyleCancel handler:nil]];
        [top presentViewController:a animated:YES completion:nil];
        [d setBool:YES forKey:@"pvbiz.introduced.3"];
    });
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static int PVIgnoringTouches(void) { return UIApplication.sharedApplication.isIgnoringInteractionEvents ? 1 : 0; }
#pragma clang diagnostic pop

%ctor {
    PVRemoteStart();   // what is switched off from afar is off before anything reads its settings
    PVGlassStartSystem();
    PVXApplyPendingRestore();   // a restored backup goes in place before Zalo opens its data
    PVXStart();
    PVLockStart();
    PVToolsStart();
    PVXNoticesStart();
    PVWallVideoTidy();
    PVSeasonStart();
    PVHelpStart();
    PVAppIconStart();
    PVStyleStart();
    PVUStart();
    PVCrashStart();
    PVBoxStart();
    PVDriveStart();
    PVFontLoad();
    PVLog(@"ZaloPV %@ loaded", PVVersion()); PVLog(@"ZaloPV loaded in %@ %@", NSBundle.mainBundle.bundleIdentifier, [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"]);
    [PVRecorder.shared start];
    [PVCallUI.shared start];
    [PVAutoReply.shared start];
    [PVAntiRecall.shared start];
    [PVMedia.shared start];
    [PVBizPlus registerDefaults];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 12 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ PVLeftSweep(); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_BACKGROUND, 0), ^{ PVPruneImports(); });
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil
                                                     queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        PVIntroduceOnce();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            UIViewController *top = UIApplication.sharedApplication.keyWindow.rootViewController;
            while (top.presentedViewController) top = top.presentedViewController;
            if ([top isKindOfClass:UINavigationController.class]) top = ((UINavigationController *)top).topViewController;
            // What sits in front of the user: class names and counts only.
            NSMutableArray *front = [NSMutableArray array], *wins = [NSMutableArray array];
            NSUInteger visible = 0;
            UIWindow *key = nil;
            for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
                if (![sc isKindOfClass:UIWindowScene.class]) continue;
                for (UIWindow *w in ((UIWindowScene *)sc).windows) {
                    if (w.isKeyWindow) key = w;
                    if (w.hidden || w.alpha < 0.01) continue;
                    visible++;
                    [wins addObject:NSStringFromClass(w.class)];
                    UIView *last = w.subviews.lastObject;
                    if (last && last != w.rootViewController.viewIfLoaded && CGRectContainsRect(last.frame, w.bounds) && last.userInteractionEnabled && !last.hidden)
                        [front addObject:NSStringFromClass(last.class)];
                }
            }
            PVLog(@"app: active again, top=%@ windows=%lu key=%@ cover=%@ wins=%@ ignoring=%d", top ? NSStringFromClass(top.class) : @"-",
                  (unsigned long)visible, key ? NSStringFromClass(key.class) : @"-", front.count ? [front componentsJoinedByString:@","] : @"-",
                  wins.count ? [wins componentsJoinedByString:@","] : @"-",
                  PVIgnoringTouches());
            PVUnfreezeIfNeeded();
        });
    }];
}
