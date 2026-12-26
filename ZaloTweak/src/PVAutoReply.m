// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
//
// This program is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later
// version. See the LICENSE file at the root of this repository.

#import "PVOwnCall.h"
#import "PVAutoReply.h"
#import "PVReply.h"
#import "PVAI.h"
#import "PVBizPlus.h"
#import "PVBook.h"
#import "PVLog.h"
#import "PVExtras.h"
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <CallKit/CallKit.h>
#import "PVCallGuard.h"
#import "PVUtility.h"
#import "PVMedia.h"
#import "../../ZaloCompat/PVPromo.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <UserNotifications/UserNotifications.h>
#import "PVAntiRecall.h"

NSString *const PVReplyKeyEnabled = @"pvar.enabled";
NSString *const PVReplyKeyAway = @"pvar.away";
NSString *const PVReplyKeyRules = @"pvar.rules";
NSString *const PVReplyKeyCooldown = @"pvar.cooldown";
NSString *const PVReplyKeyAlways = @"pvar.always";
NSString *const PVReplyKeyOnlyRules = @"pvar.onlyrules";
NSString *const PVNotifyKeyBackground = @"pvnotify.awake";
static NSString *const kLastReplied = @"pvar.last";

static id PVGet(id obj, NSString *key) {
    SEL s = NSSelectorFromString(key);
    if (!obj || ![obj respondsToSelector:s]) return nil;
    @try { return [obj valueForKey:key]; } @catch (__unused NSException *e) { return nil; }
}

@interface PVAutoReply () <CXCallObserverDelegate>
@end

@implementation PVAutoReply {
    NSTimer *_watch;
    AVAudioPlayer *_silence;      // only on PVAudioQueue
    _Atomic BOOL _wantSilence;
    BOOL _honest;                 // this time in the background, Zalo's network core knows of it
    NSDate *_ticked; int _mute;   // main thread: the watch below
    CXCallObserver *_calls;
    NSMutableArray<NSString *> *_log;
    NSMutableSet<NSString *> *_pending;
    NSMutableOrderedSet<NSString *> *_handled;   // messages already looked at
    NSMutableOrderedSet<NSString *> *_notified;  // messages already shown as a banner
    NSMutableDictionary<NSString *, NSNumber *> *_recentText;   // thread|sender|text → when shown
    NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *_asked;   // main thread: waiting for the assistant
}

+ (instancetype)shared {
    static PVAutoReply *r; static dispatch_once_t once;
    dispatch_once(&once, ^{ r = [PVAutoReply new]; });
    return r;
}

- (void)start {
    [NSUserDefaults.standardUserDefaults registerDefaults:@{
        PVReplyKeyEnabled : @NO,
        PVReplyKeyAlways : @NO,
        PVNotifyKeyBackground : @NO,
        PVReplyKeyCooldown : @120,
        PVReplyKeyAway : @"Chào bạn, mình đang bận và sẽ trả lời sớm nhất có thể nhé.",
        PVReplyKeyRules : @[
            @{ @"keywords" : @"giá, bao nhiêu, bn, báo giá", @"text" : @"Chào bạn, bạn gửi giúp mình ảnh hoặc mã sản phẩm, mình kiểm tra giá rồi báo bạn ngay nhé." },
            @{ @"keywords" : @"ship, phí giao, vận chuyển", @"text" : @"Bạn cho mình xin địa chỉ nhận hàng để mình báo phí giao nhé." },
            @{ @"keywords" : @"còn hàng, còn không, còn size, còn màu", @"text" : @"Bạn cho mình xin mẫu, màu và size cần mua để mình kiểm tra hàng nhé." },
        ],
    }];
    _log = [NSMutableArray array];
    _pending = [NSMutableSet set];
    _handled = [NSMutableOrderedSet orderedSet];
    _notified = [NSMutableOrderedSet orderedSet];
    _recentText = [NSMutableDictionary dictionary];
    _calls = [PVCallObserver new];
    [_calls setDelegate:self queue:dispatch_get_main_queue()];
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserver:self selector:@selector(enteredBackground) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [nc addObserver:self selector:@selector(becameActive) name:UIApplicationDidBecomeActiveNotification object:nil];
    [PVAutoReply readSigning];
    [PVAutoReply checkPermission];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [PVAutoReply logEntitlements]; });
    @try {
        [PVAutoReply wrapNotificationDelegate:UNUserNotificationCenter.currentNotificationCenter.delegate];
    } @catch (NSException *e) {}
    [nc addObserver:self selector:@selector(interrupted:) name:AVAudioSessionInterruptionNotification object:nil];
}

- (BOOL)enabled { return [NSUserDefaults.standardUserDefaults boolForKey:PVReplyKeyEnabled]; }
- (BOOL)notifies { return [NSUserDefaults.standardUserDefaults boolForKey:PVNotifyKeyBackground]; }
/// Zalo has to stay alive in the background for auto-reply or for local banners.
/// Token registration alone does not confirm VNG APNs delivery to a re-signed IPA.
- (BOOL)keepAlive { return self.enabled || self.notifies; }
- (BOOL)always { return [NSUserDefaults.standardUserDefaults boolForKey:PVReplyKeyAlways]; }
- (BOOL)shouldStayQuiet { return UIApplication.sharedApplication.applicationState == UIApplicationStateActive && !self.always; }
- (NSArray<NSString *> *)recentLog { return [_log copy]; }
- (void)note:(NSString *)line {
    PVLog(@"autoreply: %@", [line hasPrefix:@"  "] ? line : @"step");   // the other lines name who wrote: only the list in the app has them
    dispatch_async(dispatch_get_main_queue(), ^{
        [self->_log insertObject:[NSString stringWithFormat:@"%@  %@", [NSDateFormatter localizedStringFromDate:[NSDate date] dateStyle:NSDateFormatterNoStyle timeStyle:NSDateFormatterShortStyle], line] atIndex:0];
        if (self->_log.count > 50) [self->_log removeLastObject];
    });
}


#pragma mark - Push diagnostics

static NSString *gApsEnv;          // aps-environment of the signing profile, nil if none
static BOOL gHasProfile;
static NSString *gAuth = @"?";
static NSString *gToken = @"chưa đăng ký";
static BOOL gTokenOK, gAuthOK = YES;

+ (void)readSigning {
    NSString *path = [NSBundle.mainBundle pathForResource:@"embedded" ofType:@"mobileprovision"];
    NSData *d = path ? [NSData dataWithContentsOfFile:path] : nil;
    gHasProfile = d != nil;
    if (!d) return;
    NSData *open = [@"<?xml" dataUsingEncoding:NSUTF8StringEncoding], *close = [@"</plist>" dataUsingEncoding:NSUTF8StringEncoding];
    NSRange a = [d rangeOfData:open options:0 range:NSMakeRange(0, d.length)];
    NSRange b = a.location == NSNotFound ? a : [d rangeOfData:close options:0 range:NSMakeRange(a.location, d.length - a.location)];
    if (a.location == NSNotFound || b.location == NSNotFound) return;
    NSDictionary *p = [NSPropertyListSerialization propertyListWithData:[d subdataWithRange:NSMakeRange(a.location, NSMaxRange(b) - a.location)] options:0 format:NULL error:nil];
    id env = p[@"Entitlements"][@"aps-environment"];
    gApsEnv = [env isKindOfClass:NSString.class] ? env : @"không có";
}

typedef struct __SecTask *PVSecTaskRef;
extern PVSecTaskRef SecTaskCreateFromSelf(CFAllocatorRef allocator);
extern CFTypeRef SecTaskCopyValueForEntitlement(PVSecTaskRef task, CFStringRef entitlement, CFErrorRef *error);

/// What the signer really granted this install, as flags and counts only
/// (no team id, no group names): tells at once whether signing cut the
/// push entitlement, the App Groups or the notification extension.
+ (void)logEntitlements {
    PVSecTaskRef task = SecTaskCreateFromSelf(NULL);
    id (^ent)(NSString *) = ^id(NSString *key) {
        if (!task) return nil;
        CFTypeRef v = SecTaskCopyValueForEntitlement(task, (__bridge CFStringRef)key, NULL);
        return v ? CFBridgingRelease(v) : nil;
    };
    id aps = ent(@"aps-environment");
    NSArray *groups = ent(@"com.apple.security.application-groups");
    NSArray *chains = ent(@"keychain-access-groups");
    if (task) CFRelease(task);
    NSArray *modes = NSBundle.mainBundle.infoDictionary[@"UIBackgroundModes"];
    NSString *plugins = NSBundle.mainBundle.builtInPlugInsPath;
    NSString *nse = [plugins stringByAppendingPathComponent:@"NotificationServiceExtension.appex/NotificationServiceExtension"];
    BOOL nsePresent = [NSFileManager.defaultManager fileExistsAtPath:nse];
    BOOL nseCompat = NO;
    if (nsePresent) {
        NSData *head = [[NSFileHandle fileHandleForReadingAtPath:nse] readDataOfLength:65536];
        nseCompat = head && [head rangeOfData:[@"ZaloPVCompat.dylib" dataUsingEncoding:NSUTF8StringEncoding] options:0 range:NSMakeRange(0, head.length)].location != NSNotFound;
    }
    PVLog(@"push: entitlements aps=%@ groups=%lu keychain=%lu bgAudio=%d bgVoip=%d nse=%d nseCompat=%d",
          [aps isKindOfClass:NSString.class] ? aps : @"none",
          (unsigned long)([groups isKindOfClass:NSArray.class] ? groups.count : 0),
          (unsigned long)([chains isKindOfClass:NSArray.class] ? chains.count : 0),
          [modes containsObject:@"audio"], [modes containsObject:@"voip"], nsePresent, nseCompat);
}

/// Native and our own banners for the same chat must not pile up: a native
/// notification with real text wins; an empty or generic one ("stub") goes.
static BOOL PVIsStub(UNNotificationContent *c) {
    if (c.userInfo[@"pvquiet"]) return YES;   // silenced by the extension, about to go
    NSString *body = [c.body ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!c.title.length && !body.length) return YES;
    return PVIsGenericNotice(body);
}
static BOOL PVHasExactString(id v, NSString *s, int depth) {
    if (depth > 3 || !v) return NO;
    if ([v isKindOfClass:NSString.class]) return [v isEqualToString:s];
    if ([v isKindOfClass:NSNumber.class]) return [[v stringValue] isEqualToString:s];
    if ([v isKindOfClass:NSDictionary.class]) { for (id x in [v allValues]) if (PVHasExactString(x, s, depth + 1)) return YES; }
    if ([v isKindOfClass:NSArray.class]) { for (id x in v) if (PVHasExactString(x, s, depth + 1)) return YES; }
    return NO;
}
// Same chat only on an exact id: the thread identifier, or a payload value
// equal to the thread id (never a substring of another chat's id).
static BOOL PVSameChat(UNNotification *n, NSString *thread) {
    if (thread.length < 4) return NO;
    UNNotificationContent *c = n.request.content;
    if ([c.threadIdentifier isEqualToString:thread]) return YES;
    return PVHasExactString(c.userInfo, thread, 0);
}
static NSString *PVTrim(NSString *s) { return [s ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]; }
/// Zalo's own banner for the same message: the same chat id, or (when Zalo's
/// push carries a different thread id) the same text from the same sender.
static BOOL PVSameMessage(UNNotification *n, NSString *thread, NSString *title, NSString *body) {
    if (PVSameChat(n, thread)) return YES;
    NSString *nb = PVTrim(n.request.content.body), *mine = PVTrim(body);
    if (mine.length < 2 || !nb.length) return NO;
    BOOL text = [nb isEqualToString:mine] || (mine.length >= 8 && [nb containsString:mine]);
    if (!text) return NO;
    NSString *nt = PVTrim(n.request.content.title);
    return !title.length || !nt.length || [nt containsString:title] || [title containsString:nt] || [nb containsString:title];
}
// The message's number, written on our banners and on the pushes that may meet them.
static NSString *PVNoticeNumber(UNNotification *n) {
    id mark = n.request.content.userInfo[@"pvgid"];
    return [mark isKindOfClass:NSString.class] && [mark length] ? mark : nil;
}
+ (void)collapseFor:(NSString *)thread { [self collapseFor:thread title:nil body:nil gid:0]; }
+ (void)collapseFor:(NSString *)thread title:(NSString *)title body:(NSString *)body gid:(long long)gid {
    if (!thread.length) return;
    NSString *number = gid > 0 ? [NSString stringWithFormat:@"%lld", gid] : nil;
    UNUserNotificationCenter *nc = UNUserNotificationCenter.currentNotificationCenter;
    [nc getDeliveredNotificationsWithCompletionHandler:^(NSArray<UNNotification *> *list) {
        NSMutableArray *stubs = [NSMutableArray array], *ours = [NSMutableArray array];
        BOOL nativeWithText = NO;
        NSDate *shown = nil;   // when ours for this chat came up
        for (UNNotification *n in list)
            if ([n.request.identifier hasPrefix:@"pv.msg."] && PVSameChat(n, thread) && (!shown || [n.date compare:shown] == NSOrderedDescending)) shown = n.date;
        for (UNNotification *n in list) {
            NSString *ident = n.request.identifier ?: @"";
            if ([ident hasPrefix:@"pv.msg."]) {   // of this message only, when both carry a number
                NSString *mine = PVNoticeNumber(n);
                if (PVSameChat(n, thread) && (!mine || !number || [mine isEqualToString:number])) [ours addObject:ident];
                continue;
            }
            if ([ident hasPrefix:@"pv"]) continue;
            // "Bạn có thông báo mới" names no chat. The extension writes the message's number
            // on it; without one, the notice that came along with ours is the same message.
            if (body.length && PVIsStub(n.request.content)) {
                NSString *mark = PVNoticeNumber(n);
                BOOL numbered = mark && number;
                if (numbered ? [mark isEqualToString:number] : shown && fabs([n.date timeIntervalSinceDate:shown]) < 15) { [stubs addObject:ident]; continue; }
            }
            if (PVSameChat(n, thread) && PVIsStub(n.request.content)) [stubs addObject:ident];
            else if (!PVIsStub(n.request.content) && (PVNoticeNumber(n) && number ? [PVNoticeNumber(n) isEqualToString:number]
                                                                                 : PVSameMessage(n, thread, title, body))) nativeWithText = YES;
        }
        NSMutableArray *drop = [stubs mutableCopy];
        if (nativeWithText) [drop addObjectsFromArray:ours];   // Zalo's own text is the one to keep
        if (drop.count) {
            [nc removeDeliveredNotificationsWithIdentifiers:drop];
            PVLog(@"notify: collapsed %lu stub(s), %lu duplicate(s)", (unsigned long)stubs.count, (unsigned long)(nativeWithText ? ours.count : 0));
        }
    }];
}

+ (void)notePushToken:(BOOL)ok error:(NSError *)error {
    gTokenOK = ok;
    gToken = ok ? @"đã đăng ký" : [NSString stringWithFormat:@"lỗi: %@", error.localizedDescription ?: @"?"];
    PVLog(@"push: token %@", gToken);
}

// Registration and delivery are distinct. Do not report an unverified delivery.
+ (BOOL)pushWorks { return gAuthOK && gTokenOK && [gApsEnv isEqualToString:@"production"]; }

+ (NSString *)pushSummary {
    NSString *profile = !gHasProfile ? @"chưa rõ hồ sơ" : (gApsEnv ?: @"chưa rõ môi trường");
    return [NSString stringWithFormat:@"Quyền %@ · %@ · token %@ · chưa xác nhận máy chủ gửi", gAuth, profile, gToken];
}

+ (void)checkPermission {
    [UNUserNotificationCenter.currentNotificationCenter getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *s) {
        switch (s.authorizationStatus) {
            case UNAuthorizationStatusAuthorized: gAuth = @"bật"; gAuthOK = YES; break;
            case UNAuthorizationStatusDenied: gAuth = @"TẮT"; gAuthOK = NO; break;
            case UNAuthorizationStatusNotDetermined: gAuth = @"chưa hỏi"; gAuthOK = NO; break;
            default: gAuth = @"tạm thời"; gAuthOK = YES; break;
        }
        PVLog(@"push: permission=%@ alert=%ld lock=%ld aps=%@ profile=%d", gAuth, (long)s.alertSetting, (long)s.lockScreenSetting, gApsEnv ?: @"-", gHasProfile);
    }];
}

static NSMutableDictionary<NSString *, NSValue *> *gOrigWillPresent;
static NSMutableSet<NSString *> *gWrappedDelegateClasses;

static void PVWrappedWillPresent(id self, SEL _cmd, UNUserNotificationCenter *center,
                                 UNNotification *notification,
                                 void (^completionHandler)(UNNotificationPresentationOptions)) {
    NSString *ident = notification.request.identifier ?: @"";
    if ([ident hasPrefix:@"pvbook."] || [ident hasPrefix:@"pv.test."] || [ident hasPrefix:@"pv.backup."]) {
        PVLog(@"notify: present local %@", [ident hasPrefix:@"pvbook."] ? @"appt" : @"test");
        if (completionHandler) {
            completionHandler(UNNotificationPresentationOptionBanner |
                              UNNotificationPresentationOptionList |
                              UNNotificationPresentationOptionSound);
        }
        return;
    }
    // Silenced by the extension and about to be taken away again: never a strip on the screen.
    if (notification.request.content.userInfo[@"pvquiet"]) {
        if (completionHandler) completionHandler(UNNotificationPresentationOptionNone);
        return;
    }
    if ([ident hasPrefix:@"pv.msg."]) {
        if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
            PVLog(@"notify: present msg");
            if (completionHandler) {
                completionHandler(UNNotificationPresentationOptionBanner |
                                  UNNotificationPresentationOptionList |
                                  UNNotificationPresentationOptionSound);
            }
        } else if (completionHandler) {
            completionHandler(UNNotificationPresentationOptionNone);
        }
        return;
    }
    NSValue *origVal = nil;
    @synchronized (PVAutoReply.class) {
        for (Class c = object_getClass(self); c; c = class_getSuperclass(c)) {
            origVal = gOrigWillPresent[NSStringFromClass(c)];
            if (origVal) break;
        }
    }
    if (origVal) {
        void (*origFn)(id, SEL, UNUserNotificationCenter *, UNNotification *, void (^)(UNNotificationPresentationOptions)) = origVal.pointerValue;
        origFn(self, _cmd, center, notification, completionHandler);
    } else if (completionHandler) {
        completionHandler(UNNotificationPresentationOptionNone);
    }
}

/// Modeled on Facebook PV's FBUNUserNotificationCenterDelegate hook:
/// Zalo's delegate may silence unfamiliar local notification IDs (especially
/// in Inactive / lock-screen transition states). Wrap whichever delegate is set.
+ (void)wrapNotificationDelegate:(id)delegate {
    if (!delegate) return;
    Class cls = object_getClass(delegate);
    if (!cls) return;
    NSString *name = NSStringFromClass(cls);
    SEL sel = @selector(userNotificationCenter:willPresentNotification:withCompletionHandler:);
    @synchronized (PVAutoReply.class) {
        if (!gOrigWillPresent) gOrigWillPresent = [NSMutableDictionary dictionary];
        if (!gWrappedDelegateClasses) gWrappedDelegateClasses = [NSMutableSet set];
        if ([gWrappedDelegateClasses containsObject:name]) return;
        [gWrappedDelegateClasses addObject:name];
        Method m = class_getInstanceMethod(cls, sel);
        if (m) {
            IMP orig = method_getImplementation(m);
            if (orig == (IMP)PVWrappedWillPresent) return;
            gOrigWillPresent[name] = [NSValue valueWithPointer:(void *)orig];
            const char *types = method_getTypeEncoding(m);
            if (!class_addMethod(cls, sel, (IMP)PVWrappedWillPresent, types)) {
                method_setImplementation(m, (IMP)PVWrappedWillPresent);
            }
        } else {
            class_addMethod(cls, sel, (IMP)PVWrappedWillPresent, "v@:@@@?");
        }
    }
    PVLog(@"notify: delegate wrapped");
}

static BOOL PVIsGenericPushBody(NSString *body) { return PVIsGenericNotice(body); }

+ (void)noteNativeNotification:(id)request {
    if (![request isKindOfClass:UNNotificationRequest.class]) return;
    UNNotificationRequest *req = (UNNotificationRequest *)request;
    NSString *ident = req.identifier ?: @"";
    if (!ident.length || [ident hasPrefix:@"pv."] || [ident hasPrefix:@"pvbook."]) return;
    PVLog(@"push: native request");
    NSString *thread = req.content.threadIdentifier;
    BOOL realText = !PVIsGenericPushBody(req.content.body);
    if (realText) {
        [UNUserNotificationCenter.currentNotificationCenter getDeliveredNotificationsWithCompletionHandler:^(NSArray<UNNotification *> *list) {
            NSMutableArray<NSString *> *drop = [NSMutableArray array];
            for (UNNotification *n in list) {
                NSString *nid = n.request.identifier;
                if (!nid.length || [nid isEqualToString:ident] || [nid hasPrefix:@"pv."] || [nid hasPrefix:@"pvbook."]) continue;
                if (thread.length && ![thread isEqualToString:n.request.content.threadIdentifier ?: @""]) continue;
                if (PVIsGenericPushBody(n.request.content.body)) [drop addObject:nid];
            }
            if (drop.count) [UNUserNotificationCenter.currentNotificationCenter removeDeliveredNotificationsWithIdentifiers:drop];
        }];
    }
    if (thread.length) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [PVAutoReply collapseFor:thread]; });
}

/// Modeled on Facebook PV's test notification: verifies local permission,
/// notification center delivery, and delegate presentation on this signed build.
+ (void)sendTestNotification:(void (^)(NSString *message, BOOL ok))report {
    NSString *env = gHasProfile ? (gApsEnv ?: @"none") : @"no-profile";
    BOOL reg = UIApplication.sharedApplication.isRegisteredForRemoteNotifications;
    UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
    [PVAutoReply wrapNotificationDelegate:center.delegate];
    [center getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *s) {
        void (^reply)(NSString *, BOOL) = ^(NSString *msg, BOOL ok) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (report) report(msg, ok); });
        };
        if (s.authorizationStatus == UNAuthorizationStatusNotDetermined) {
            [center requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound | UNAuthorizationOptionBadge
                                  completionHandler:^(BOOL granted, NSError *err) {
                [PVAutoReply checkPermission];
                if (!granted) { reply(@"Chưa cấp quyền thông báo. Hãy bật trong Cài đặt iPhone.", NO); return; }
                [PVAutoReply sendTestNotification:report];
            }];
            return;
        }
        if (s.authorizationStatus != UNAuthorizationStatusAuthorized &&
            s.authorizationStatus != UNAuthorizationStatusProvisional) {
            gAuthOK = NO;
            reply(@"iOS đang chặn thông báo của Zalỏ. Hãy bật trong Cài đặt iPhone.", NO);
            return;
        }
        gAuthOK = YES;
        UNMutableNotificationContent *c = [UNMutableNotificationContent new];
        c.title = @"Zalỏ Business · Thử thông báo";
        c.body = [NSString stringWithFormat:@"Thông báo cục bộ hoạt động. aps=%@ · đăng ký=%@", env, reg ? @"có" : @"chưa"];
        c.sound = UNNotificationSound.defaultSound;
        if (@available(iOS 15.0, *)) c.interruptionLevel = UNNotificationInterruptionLevelActive;
        c.userInfo = @{ @"pv" : @1 };
        UNNotificationRequest *r = [UNNotificationRequest requestWithIdentifier:[@"pv.test." stringByAppendingString:NSUUID.UUID.UUIDString]
                                                                       content:c
                                                                       trigger:[UNTimeIntervalNotificationTrigger triggerWithTimeInterval:3.0 repeats:NO]];
        [center addNotificationRequest:r withCompletionHandler:^(NSError *e) {
            if (e) {
                PVLog(@"notify: error %ld", (long)e.code);
                reply([NSString stringWithFormat:@"iOS từ chối thông báo (mã %ld).", (long)e.code], NO);
                return;
            }
            PVLog(@"notify: scheduled");
            reply(@"Đã gửi thử! Banner sẽ hiện sau 3 giây (có thể về màn hình chính để thử).", YES);
        }];
    }];
}

#pragma mark - Staying awake in the background

// A silent, looping sound mixed with other apps keeps the process (and Zalo's
// connection) alive while it is in the background. Music in other apps keeps
// playing; nothing shows on the lock screen.
- (void)enteredBackground {
    PVUNoticeFront(NO);
    _ticked = nil; _mute = 0;
    if (!self.keepAlive || [self inCall]) return;
    [self startSilence];
    // Zalo's own audio code may switch the session off as it goes to the
    // background; check again shortly after.
    for (NSNumber *d in @[ @1.5, @5, @15 ]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(d.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (self.keepAlive && UIApplication.sharedApplication.applicationState == UIApplicationStateBackground && ![self inCall])
                [self startSilence];
        });
    }
}

- (void)interrupted:(NSNotification *)n {
    if ([n.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue] != AVAudioSessionInterruptionTypeEnded) return;
    if (self.keepAlive && UIApplication.sharedApplication.applicationState == UIApplicationStateBackground && ![self inCall]) {
        [self startSilenceAgain:YES];
    }
}

- (BOOL)keepsSocket { return self.keepAlive && !_honest; }
// Zalo's network core is told "in the background" after all. As long as it believes the app
// is open, the server sends nothing through Apple; and once iOS has frozen the app, the
// connection it trusts is a dead one: messages wait unseen, and "answered" never reaches
// the caller, whose phone goes on ringing.
- (void)tellNetworkTheTruth:(NSString *)why {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ [self tellNetworkTheTruth:why]; }); return; }
    if (!self.keepsSocket || UIApplication.sharedApplication.applicationState == UIApplicationStateActive) return;
    _honest = YES;
    PVUNoticeAwake(NO);
    Class c = NSClassFromString(@"ChatSocketStreamManager");
    SEL shared = NSSelectorFromString(@"sharedChatSocketStreamManager"), update = NSSelectorFromString(@"updateApplicationState");
    id m = [c respondsToSelector:shared] ? ((id (*)(id, SEL))objc_msgSend)(c, shared) : nil;
    if ([m respondsToSelector:update]) ((void (*)(id, SEL))objc_msgSend)(m, update);
    PVLog(@"net: background told, %@", why);
}
- (void)becameActive {
    _honest = NO;
    PVUNoticeFront(YES);
    PVUWarmNotices();
    PVUNoticeAwake(NO);
    [self stopSilence];
    [PVAutoReply checkPermission];
    @try {
        [PVAutoReply wrapNotificationDelegate:UNUserNotificationCenter.currentNotificationCenter.delegate];
    } @catch (NSException *e) {}
    // Our banners are only a stand-in while Zalo was away; clear them once it is open.
    UNUserNotificationCenter *nc = UNUserNotificationCenter.currentNotificationCenter;
    [nc getDeliveredNotificationsWithCompletionHandler:^(NSArray<UNNotification *> *list) {
        NSMutableArray *ids = [NSMutableArray array];
        for (UNNotification *n in list) if ([n.request.identifier hasPrefix:@"pv.msg."]) [ids addObject:n.request.identifier];
        if (ids.count) [nc removeDeliveredNotificationsWithIdentifiers:ids];
    }];
}

- (BOOL)inCall {
    for (CXCall *c in _calls.calls) if (!c.hasEnded) return YES;
    return PVCallNear();
}
- (void)callObserver:(CXCallObserver *)o callChanged:(CXCall *)call {
    if (!call.hasEnded) { [self stopSilence]; return; }
    if (!self.keepAlive || UIApplication.sharedApplication.applicationState != UIApplicationStateBackground) return;
    // Zalo is still putting the call's audio away, and restarts it when the session changes
    // under it: that could leave its call queue busy when the next call comes. Wait a little.
    __block UIBackgroundTaskIdentifier task = [UIApplication.sharedApplication beginBackgroundTaskWithExpirationHandler:^{
        [UIApplication.sharedApplication endBackgroundTask:task]; task = UIBackgroundTaskInvalid;
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (self.keepAlive && UIApplication.sharedApplication.applicationState == UIApplicationStateBackground && ![self inCall])
            [self startSilence];
        dispatch_async(PVAudioQueue(), ^{ dispatch_async(dispatch_get_main_queue(), ^{
            if (task == UIBackgroundTaskInvalid) return;
            [UIApplication.sharedApplication endBackgroundTask:task]; task = UIBackgroundTaskInvalid;
        }); });
    });
}

- (NSData *)silentWav {
    const uint32_t rate = 8000, frames = rate; // one second
    NSMutableData *d = [NSMutableData data];
    uint32_t dataBytes = frames * 2, riff = 36 + dataBytes, fmtLen = 16, byteRate = rate * 2;
    uint16_t pcm = 1, ch = 1, align = 2, bits = 16;
    [d appendBytes:"RIFF" length:4]; [d appendBytes:&riff length:4]; [d appendBytes:"WAVEfmt " length:8];
    [d appendBytes:&fmtLen length:4]; [d appendBytes:&pcm length:2]; [d appendBytes:&ch length:2];
    [d appendBytes:&rate length:4]; [d appendBytes:&byteRate length:4]; [d appendBytes:&align length:2]; [d appendBytes:&bits length:2];
    [d appendBytes:"data" length:4]; [d appendBytes:&dataBytes length:4];
    [d increaseLengthBy:dataBytes];
    return d;
}

- (void)startSilence { [self startSilenceAgain:NO]; }
- (void)startSilenceAgain:(BOOL)again {
    _wantSilence = YES;
    if (self.notifies && !_honest) PVUNoticeAwake(YES);   // renewed every four seconds by the watch below
    dispatch_async(PVAudioQueue(), ^{
        if (!self->_wantSilence) return;
        if (again) [self->_silence stop];
        if (self->_silence.isPlaying) return;
        NSError *err = nil;
        AVAudioSession *s = AVAudioSession.sharedInstance;
        [s setCategory:AVAudioSessionCategoryPlayback withOptions:AVAudioSessionCategoryOptionMixWithOthers error:&err];
        [s setActive:YES error:nil];
        if (!self->_silence) self->_silence = [[AVAudioPlayer alloc] initWithData:[self silentWav] error:&err];
        self->_silence.numberOfLoops = -1;
        self->_silence.volume = 1;   // the sound itself is silence; at volume 0 iOS may not count it as playing
        BOOL ok = [self->_silence play];
        dispatch_async(dispatch_get_main_queue(), ^{ if (self->_wantSilence) self->_holdsAudio = ok; });
        [self note:ok ? @"giữ Zalo chạy nền" : [NSString stringWithFormat:@"không giữ được nền: %@", err.localizedDescription ?: @"?"]];
    });
    // Whatever stops it (a voice message, another app), start again before iOS freezes Zalo.
    if (!_watch) _watch = [NSTimer scheduledTimerWithTimeInterval:4 repeats:YES block:^(NSTimer *t) {
        if (UIApplication.sharedApplication.applicationState != UIApplicationStateBackground || !self.keepAlive) return;
        NSDate *before = self->_ticked;
        self->_ticked = NSDate.date;
        if ([self inCall]) { self->_mute = 0; return; }
        self->_mute = self->_holdsAudio ? 0 : self->_mute + 1;
        if (before && -before.timeIntervalSinceNow > 15) [self tellNetworkTheTruth:@"was frozen"];
        else if (self->_mute >= 3) [self tellNetworkTheTruth:@"not kept awake"];
        [self startSilence];
    }];
}

- (void)forgetReplied { [NSUserDefaults.standardUserDefaults removeObjectForKey:kLastReplied]; }
- (void)stopSilence {
    _holdsAudio = NO;
    // During a call the watch goes on, to pick up after it; in the open app it is not needed.
    if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive) { [_watch invalidate]; _watch = nil; }
    if (!_wantSilence) return;
    _wantSilence = NO;
    dispatch_async(PVAudioQueue(), ^{
        if (self->_wantSilence || !self->_silence.isPlaying) return;
        [self->_silence stop];
        [self note:@"thôi giữ nền"];
    });
}

#pragma mark - Replying

/// {text, files}: what a message gets, nil for silence.
- (NSDictionary *)answerFor:(NSString *)text {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    NSDictionary *rule = PVReplyFind([d arrayForKey:PVReplyKeyRules], text);
    if (rule) return @{ @"text": PVReplyText(rule), @"files": PVReplyFiles(rule) };
    NSString *away = [d boolForKey:PVReplyKeyOnlyRules] ? nil : [d stringForKey:PVReplyKeyAway];
    return away.length ? @{ @"text": away, @"files": @[] } : nil;
}
- (NSString *)replyForText:(NSString *)text {
    NSDictionary *a = [self answerFor:text];
    NSString *files = PVReplyContents(a);
    if (!a) return @"Không trả lời: tin này không khớp từ khoá nào.";
    return files.length ? [[a[@"text"] length] ? [a[@"text"] stringByAppendingString:@"\n\n"] : @"" stringByAppendingFormat:@"Gửi kèm: %@", files] : a[@"text"];
}

// Push notifications are tied to VNG's signing, so a re-signed Zalo gets none.
/// Zalo's own mute ("Tắt thông báo" for a chat or group, with its exceptions
/// such as @mentions): a muted chat gets no banner from Zalỏ either.
static BOOL PVZaloMuted(NSString *thread, BOOL group, id chat) {
    Class cls = NSClassFromString(@"MuteDataManager");
    if (!cls || ![cls respondsToSelector:@selector(sharedMuteDataManager)]) return NO;
    id mgr = ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedMuteDataManager));
    SEL mkId = NSSelectorFromString(@"createMuteIdWithTheadId:isGroup:"), isMuting = NSSelectorFromString(@"isMutingWithMuteId:");
    if (![mgr respondsToSelector:mkId] || ![mgr respondsToSelector:isMuting]) return NO;
    BOOL muted = NO;
    @try {
        NSMutableArray *ids = [NSMutableArray arrayWithObject:thread];
        if (group && [thread hasPrefix:@"g"]) [ids addObject:[thread substringFromIndex:1]];
        for (NSString *t in ids) {
            id muteId = ((id (*)(id, SEL, id, BOOL))objc_msgSend)(mgr, mkId, t, group);
            if (muteId && ((BOOL (*)(id, SEL, id))objc_msgSend)(mgr, isMuting, muteId)) { muted = YES; break; }
        }
        SEL exc = NSSelectorFromString(@"canNotifyWhileMutedWithChatEntity:");
        Class chatCls = NSClassFromString(@"ChatEntity");
        if (muted && chatCls && [chat isKindOfClass:chatCls] && [mgr respondsToSelector:exc] && ((BOOL (*)(id, SEL, id))objc_msgSend)(mgr, exc, chat)) muted = NO;
    } @catch (NSException *e) { muted = NO; }
    return muted;
}

// While the app is kept alive in the background its chat connection still
// delivers messages; show each new one as a local banner instead.
- (void)bannerFor:(id)chat {
    if (!chat || !self.notifies || !gAuthOK) return;
    NSString *thread = PVGet(chat, @"threadId");
    NSString *from = PVGet(chat, @"fuid");
    if (![thread isKindOfClass:NSString.class] || ![from isKindOfClass:NSString.class] || from.length < 3 || [from hasPrefix:@"-"]) return;
    NSString *me = PVAntiRecall.shared.myUid;
    if (me.length && [from isEqualToString:me]) return;                       // sent by me
    BOOL group = [PVGet(chat, @"isGroup") boolValue];
    if (!group && ![thread isEqualToString:from]) return;                      // my own message in a 1-1 chat
    double ts = [PVGet(chat, @"ts") doubleValue];
    double secs = ts > 1e12 ? ts / 1000.0 : ts;
    if (secs > 0 && NSDate.date.timeIntervalSince1970 - secs > 180) return;   // backlog
    long long number = [PVGet(chat, @"globalId") longLongValue];
    // The wordless push about a message left out on purpose is left out as well.
    if (PVZaloMuted(thread, group, chat)) { PVUNoticeDone(number); PVLog(@"notify: muted chat"); return; }   // respect "Tắt thông báo"
    if (PVMedia.shared.blockAds && PVXPromoChat(chat)) { PVUNoticeDone(number); return; }
    NSString *mkey = [NSString stringWithFormat:@"%@|%lld|%lld", thread, [PVGet(chat, @"globalId") longLongValue], [PVGet(chat, @"clientId") longLongValue]];
    // The same message can reach us twice (first without its server id, then
    // with it): the same sender and text within 20 s is shown once.
    id rawText = PVGet(chat, @"message");
    NSString *tkey = [NSString stringWithFormat:@"%@|%@|%@", thread, from, [rawText isKindOfClass:NSString.class] ? rawText : @""];
    @synchronized (self) {
        if ([_notified containsObject:mkey]) return;
        NSNumber *last = _recentText[tkey];
        if (last && NSDate.date.timeIntervalSince1970 - last.doubleValue < 20) { PVUNoticeDone(number); PVLog(@"notify: same text again"); return; }
        _recentText[tkey] = @(NSDate.date.timeIntervalSince1970);
        if (_recentText.count > 200) [_recentText removeAllObjects];
        [_notified addObject:mkey];
        if (_notified.count > 300) [_notified removeObjectAtIndex:0];
    }
    // A hidden chat stays hidden here too: no name, no words, or no notice at all.
    BOOL hidden = PVXHiddenChat(chat);
    if (hidden && PVXQuietHidden()) { PVUNoticeDone(number); return; }
    NSString *who = hidden ? nil : PVGet(chat, @"displayname");
    if (![who isKindOfClass:NSString.class] || !who.length) who = @"Zalo";
    NSString *text = hidden ? @"Bạn có tin nhắn mới" : PVGet(chat, @"message");
    if (![text isKindOfClass:NSString.class] || !text.length) text = @"Đã gửi tin nhắn mới (ảnh, tệp, sticker…)";
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.notifies || !gAuthOK || UIApplication.sharedApplication.applicationState == UIApplicationStateActive) return;
        UNMutableNotificationContent *c = [UNMutableNotificationContent new];
        c.title = who;
        if (group) c.subtitle = @"Tin nhắn nhóm";
        c.body = text.length > 400 ? [[text substringToIndex:400] stringByAppendingString:@"…"] : text;
        c.sound = UNNotificationSound.defaultSound;
        if (@available(iOS 15.0, *)) c.interruptionLevel = UNNotificationInterruptionLevelActive;
        c.threadIdentifier = thread;
        NSString *mark = number > 0 ? [NSString stringWithFormat:@"%lld", number] : @"";
        c.userInfo = @{ @"pv" : @1, @"pvgid" : mark };
        UNNotificationRequest *r = [UNNotificationRequest requestWithIdentifier:[@"pv.msg." stringByAppendingString:mkey] content:c trigger:nil];
        UNUserNotificationCenter *nc = UNUserNotificationCenter.currentNotificationCenter;
        [PVAutoReply wrapNotificationDelegate:nc.delegate];
        NSString *title = c.title, *body = c.body;
        [nc getDeliveredNotificationsWithCompletionHandler:^(NSArray<UNNotification *> *list) {
            // Zalo already showed this message (its own push or banner): ours would be the second one.
            for (UNNotification *n in list) {
                NSString *ident = n.request.identifier ?: @"";
                if ([ident hasPrefix:@"pv"] || PVIsStub(n.request.content)) continue;
                NSString *theirs = PVNoticeNumber(n);
                if (-n.date.timeIntervalSinceNow < 120 && (theirs && mark.length ? [theirs isEqualToString:mark] : PVSameMessage(n, thread, title, body))) { PVLog(@"notify: native already shown"); return; }
            }
            [nc addNotificationRequest:r withCompletionHandler:^(NSError *e) {
                if (e) { PVLog(@"notify: error %ld", (long)e.code); return; }
                PVUNoticeDone(number);
                PVLog(@"notify: scheduled");
                // Zalo's push can land a few seconds after ours: look again, keep one.
                for (NSNumber *s in @[ @1, @3, @8, @25 ])
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, s.longLongValue * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                        [PVAutoReply collapseFor:thread title:title body:body gid:number];
                    });
            }];
        }];
    });
}

- (void)incomingChat:(id)chat {
    [self bannerFor:chat];
    NSString *generation = [NSUserDefaults.standardUserDefaults stringForKey:@"pvar.cancelled"] ?: @"";
    if (!self.enabled || !chat) return;
    NSString *thread = PVGet(chat, @"threadId");
    NSString *from = PVGet(chat, @"fuid");
    if ([thread isKindOfClass:NSNumber.class]) thread = [(NSNumber *)thread stringValue];
    if ([from isKindOfClass:NSNumber.class]) from = [(NSNumber *)from stringValue];
    BOOL group = [PVGet(chat, @"isGroup") boolValue];
    long long gid = [PVGet(chat, @"globalId") longLongValue], cid = [PVGet(chat, @"clientId") longLongValue];
    // Some messages arrive before they have a number. By number alone, every later one
    // from that person looked like the first and got no answer.
    NSString *mkey = gid || cid ? [NSString stringWithFormat:@"%@|%lld|%lld", thread, gid, cid] :
        [NSString stringWithFormat:@"%@|%@|%lu", thread, PVGet(chat, @"ts"), (unsigned long)[[PVGet(chat, @"message") description] hash]];
    @synchronized (self) {
        if ([_handled containsObject:mkey]) return;
        [_handled addObject:mkey];
        if (_handled.count > 300) [_handled removeObjectAtIndex:0];
    }
    NSString *who = PVGet(chat, @"displayname");
    if (![who isKindOfClass:NSString.class] || !who.length) who = [from isKindOfClass:NSString.class] ? from : @"?";
    BOOL background = UIApplication.sharedApplication.applicationState != UIApplicationStateActive || self.always;
    if (background) [self note:[NSString stringWithFormat:@"có tin mới từ %@", who]];
    if (group) { if (background) [self note:@"  bỏ qua: tin nhóm"]; return; }
    if (![thread isKindOfClass:NSString.class] || ![from isKindOfClass:NSString.class] || ![thread isEqualToString:from]) {
        if (background) [self note:@"  bỏ qua: tin của mình hoặc không phải chat 1-1"];
        return;
    }
    if (from.length < 3 || [from hasPrefix:@"-"]) return;           // system threads
    double ts = [PVGet(chat, @"ts") doubleValue];
    double secs = ts > 1e12 ? ts / 1000.0 : ts;
    if (secs > 0 && [NSDate date].timeIntervalSince1970 - secs > 300) { if (background) [self note:@"  bỏ qua: tin cũ"]; return; } // old/offline backlog
    NSString *text = PVGet(chat, @"message");
    if (![text isKindOfClass:NSString.class]) text = @"";

    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.enabled) return;
        if ([self shouldStayQuiet]) { [self note:[NSString stringWithFormat:@"%@ nhắn khi bạn đang mở Zalo nên không trả lời (đổi ở \"Trả lời cả khi đang mở Zalo\")", who]]; return; }
        if (![generation isEqual:([NSUserDefaults.standardUserDefaults stringForKey:@"pvar.cancelled"] ?: @"")]) return;
        if ([self->_pending containsObject:thread]) { if (text.length) [self->_asked[thread] addObject:text]; return; }
        NSDictionary *last = [NSUserDefaults.standardUserDefaults dictionaryForKey:kLastReplied];
        double cooldown = [NSUserDefaults.standardUserDefaults doubleForKey:PVReplyKeyCooldown] * 60.0;
        double prev = [last[thread] doubleValue];
        BOOL lately = prev > 0 && NSDate.date.timeIntervalSince1970 - prev < cooldown;
        // A keyword has its written answer; everything else, and a second question, goes to the assistant.
        if (PVAIAlone() && text.length && !PVBizInWorkingHours() && (lately || !PVReplyFind([NSUserDefaults.standardUserDefaults arrayForKey:PVReplyKeyRules], text))) {
            [self assistant:chat thread:thread name:who text:text generation:generation lately:lately];
            return;
        }
        if (lately) { [self note:@"  bỏ qua: đã trả lời người này gần đây"]; return; }
        if (PVBizInWorkingHours()) { [self note:@"  bỏ qua: đang trong giờ làm việc"]; return; }
        NSDictionary *reply = [self answerFor:text];
        if (!reply) { [self note:@"  bỏ qua: không khớp từ khoá nào"]; return; }
        [self->_pending addObject:thread];
        // Answer after a short, human pause.
        double delay = 4.0 + arc4random_uniform(4000) / 1000.0;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self->_pending removeObject:thread];
            NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
            if (!self.enabled || ![generation isEqual:([defaults stringForKey:@"pvar.cancelled"] ?: @"")]) return;
            if (![reply isEqual:[self answerFor:text]]) return;
            double latest = [[defaults dictionaryForKey:kLastReplied][thread] doubleValue];
            if (latest > 0 && NSDate.date.timeIntervalSince1970 - latest < [defaults doubleForKey:PVReplyKeyCooldown] * 60.0) return;
            if ([self shouldStayQuiet]) { [self note:@"  không gửi: bạn đang mở Zalo"]; return; }
            if (PVBizInWorkingHours()) return;
            // Counted as answered before the first part leaves: nobody is to get it twice.
            NSMutableDictionary *current = [[defaults dictionaryForKey:kLastReplied] mutableCopy] ?: [NSMutableDictionary dictionary];
            current[thread] = @(NSDate.date.timeIntervalSince1970);
            [defaults setObject:current forKey:kLastReplied];
            NSString *name = PVGet(chat, @"displayname");
            if (![name isKindOfClass:NSString.class]) name = @"";
            PVReplySend([PVBook.shared fill:reply[@"text"] name:name], reply[@"files"], thread, NO, ^BOOL {
                return self.enabled && [generation isEqual:([defaults stringForKey:@"pvar.cancelled"] ?: @"")] && ![self shouldStayQuiet];
            }, ^(NSInteger sent, NSInteger of) {
                if (sent) { [self note:[NSString stringWithFormat:of > sent ? @"đã trả lời %@, còn %ld mục không gửi được" : @"đã trả lời %@", name.length ? name : thread, (long)(of - sent)]]; return; }
                [self note:@"  không gửi được"];
                NSMutableDictionary *back = [[defaults dictionaryForKey:kLastReplied] mutableCopy];
                [back removeObjectForKey:thread];
                if (back) [defaults setObject:back forKey:kLastReplied];
            });
        });
    });
}

// People write in pieces: what comes within ten seconds is answered as one. When the assistant has no
// answer, the away message goes out as it would have without it.
- (void)assistant:(id)chat thread:(NSString *)thread name:(NSString *)name text:(NSString *)text generation:(NSString *)generation lately:(BOOL)lately {
    if (!_asked) _asked = [NSMutableDictionary dictionary];
    _asked[thread] = [NSMutableArray arrayWithObject:text];
    [_pending addObject:thread];
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    BOOL (^wanted)(void) = ^BOOL { return self.enabled && [generation isEqual:([d stringForKey:@"pvar.cancelled"] ?: @"")] && ![self shouldStayQuiet] && !PVBizInWorkingHours(); };
    void (^over)(void) = ^{ [self->_pending removeObject:thread]; [self->_asked removeObjectForKey:thread]; };
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((8 + arc4random_uniform(3000) / 1000.0) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!wanted()) { over(); return; }
        NSArray *asked = [self->_asked[thread] copy];
        PVAIAnswer(chat, thread, name, asked, ^(NSString *words, NSString *why) {
            NSArray *all = [self->_asked[thread] copy];
            over();
            if (!wanted()) return;
            if (why) [self note:[@"  AI không gửi: " stringByAppendingString:why]];
            NSDictionary *away = words ? nil : [self answerFor:text];
            if (!words && (lately || !away || [why isEqual:@"bạn đã tự trả lời"])) return;
            NSMutableDictionary *current = [[d dictionaryForKey:kLastReplied] mutableCopy] ?: [NSMutableDictionary dictionary];
            current[thread] = @(NSDate.date.timeIntervalSince1970);
            [d setObject:current forKey:kLastReplied];
            PVReplySend(words ?: [PVBook.shared fill:away[@"text"] name:name], words ? @[] : away[@"files"], thread, NO, wanted, ^(NSInteger sent, NSInteger of) {
                [self note:sent ? [NSString stringWithFormat:words ? @"AI đã trả lời %@" : @"đã trả lời %@", name] : @"  không gửi được"];
            });
            // More was asked while the assistant was thinking.
            if (words && all.count > asked.count)
                [self assistant:chat thread:thread name:name text:[[all subarrayWithRange:NSMakeRange(asked.count, all.count - asked.count)] componentsJoinedByString:@"\n"] generation:generation lately:YES];
        });
    });
}

// Zalo's own path for a text typed in a chat: build the chat entities, then
// store and queue them (E2EE threads included).
- (BOOL)sendText:(NSString *)text toThread:(NSString *)thread group:(BOOL)group {
    if (!text.length || !thread.length) return NO;
    // 1. The path a message typed in a chat takes.
    Class helper = NSClassFromString(@"ChatSendHelper");
    SEL make = NSSelectorFromString(@"createTextChatEntitiesWithText:andMentionInfo:threadId:isSendToGroup:");
    SEL send = NSSelectorFromString(@"sendLocalMessage:needUpload:createNewChat:");
    if ([helper respondsToSelector:make] && [helper respondsToSelector:send]) {
        @try {
            NSArray *chats = ((id (*)(id, SEL, id, id, id, BOOL))objc_msgSend)(helper, make, text, nil, thread, group);
            if ([chats isKindOfClass:NSArray.class] && chats.count) {
                for (id c in chats) ((void (*)(id, SEL, id, BOOL, BOOL))objc_msgSend)(helper, send, c, NO, YES);
                [self note:@"  đã gửi (đường chat)"];
                return YES;
            }
            [self note:@"  đường chat không tạo được tin, thử đường khác"];
        } @catch (NSException *e) {
            [self note:[NSString stringWithFormat:@"  lỗi đường chat: %@", e.reason]];
        }
    }
    // 2. The path Zalo's shop tools use to send a text to a conversation.
    Class shop = NSClassFromString(@"MiniShopChatController");
    SEL st = NSSelectorFromString(@"sendTextToThreadId:text:footer:needParse:completion:");
    if ([shop respondsToSelector:st]) {
        @try {
            ((void (*)(id, SEL, id, id, id, BOOL, id))objc_msgSend)(shop, st, thread, text, nil, NO, nil);
            [self note:@"  đã gửi (đường dự phòng)"];
            return YES;
        } @catch (NSException *e) {
            [self note:[NSString stringWithFormat:@"  lỗi đường dự phòng: %@", e.reason]];
        }
    }
    [self note:@"  không gửi được"];
    return NO;
}
@end
