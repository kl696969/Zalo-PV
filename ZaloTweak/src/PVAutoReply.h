// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
//
// This program is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later
// version. See the LICENSE file at the root of this repository.

#import <Foundation/Foundation.h>

extern NSString *const PVReplyKeyEnabled;   // BOOL, default NO
extern NSString *const PVReplyKeyAway;      // default away text
extern NSString *const PVReplyKeyRules;     // [{keywords, text, match 0-2, off, files}]
extern NSString *const PVReplyKeyOnlyRules; // BOOL, default NO: silent when no keyword fits, instead of the away text
extern NSString *const PVReplyKeyCooldown;
extern NSString *const PVNotifyKeyBackground; // BOOL, local banners for new messages while Zalo runs in the background (default NO: a push now carries the words, so nothing has to stay awake for them)
extern NSString *const PVReplyKeyAlways;   // BOOL, reply even while Zalo is open (default NO)  // minutes between replies to one person (default 120)

/// Replies to new 1-1 messages while Zalo runs in the background.
@interface PVAutoReply : NSObject
+ (instancetype)shared;
- (void)start;
/// YES while auto-reply needs Zalo's connection kept open in the background.
@property (nonatomic, readonly) BOOL keepsSocket;
/// Lets Zalo report the background it was kept from reporting. Any thread.
- (void)tellNetworkTheTruth:(NSString *)why;
/// YES while the silent sound keeps Zalo awake in the background.
@property (atomic, readonly) BOOL holdsAudio;
/// Forget who was answered lately, so switching on (or testing) starts fresh.
- (void)forgetReplied;
/// Called from the incoming-message hook with Zalo's ChatEntity.
- (void)incomingChat:(id)chat;
/// Text the rules would send for a message (for the in-app tester).
- (NSString *)replyForText:(NSString *)text;
- (void)note:(NSString *)line;
/// One line on whether this install can get Zalo's push notifications (shown in the menu).
+ (NSString *)pushSummary;
+ (BOOL)pushWorks;
+ (void)checkPermission;
+ (void)notePushToken:(BOOL)ok error:(NSError *)error;
+ (void)wrapNotificationDelegate:(id)delegate;
+ (void)noteNativeNotification:(id)request;
+ (void)sendTestNotification:(void (^)(NSString *message, BOOL ok))report;
@property (nonatomic, readonly) NSArray<NSString *> *recentLog;
/// Sends a text into a thread through Zalo's own send path.
- (BOOL)sendText:(NSString *)text toThread:(NSString *)thread group:(BOOL)group;
@end
