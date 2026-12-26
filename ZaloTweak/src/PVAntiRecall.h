// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
//
// This program is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later
// version. See the LICENSE file at the root of this repository.

#import <UIKit/UIKit.h>

/// Chống thu hồi: keeps a copy of messages received in the last 48 hours,
/// and when a sender recalls one, files the original in an archive and shows
/// it in place of "Tin nhắn đã được thu hồi" in the chat.
/// Zalo's own recall still runs (the database stays consistent); only the
/// copy kept by Zalo PV survives.
extern NSString *const PVRecallKeyEnabled;   // BOOL, default YES
extern NSString *const PVRecallDidChange;

@interface PVAntiRecall : NSObject
+ (instancetype)shared;
- (void)start;
@property (nonatomic, readonly) BOOL enabled;
/// The signed-in user's Zalo id, once learned (nil before).
@property (nonatomic, readonly) NSString *myUid;

/// Hook entry points, all called before Zalo's own code runs.
- (void)noteIncoming:(id)chatEntity;                       // a message arrived
- (void)noteSeen:(id)chatEntity;                           // a message was loaded for the chat list or a chat
/// A text the notification extension read while the app was closed.
- (void)notePushedMedia:(NSDictionary *)media text:(NSString *)text from:(NSString *)name globalId:(long long)gid at:(double)ts;
- (void)notePushedText:(NSString *)text from:(NSString *)name globalId:(long long)gid at:(double)ts;
- (void)noteRecallOfEntity:(id)chatEntity original:(NSString *)text;   // an entity is being turned into a recall
- (void)noteRecallOfGlobalId:(long long)gid byEntity:(id)undoEntity;   // a recall packet names its target
- (void)noteRecallOperation:(id)operationItem from:(NSString *)where;   // ChatOperationItem of a recall

/// Archive, newest first: {gid, thread, fuid, name, text, type, group, ts, recalledAt}.
- (NSArray<NSDictionary *> *)records;
- (NSDictionary *)recordForGlobalId:(long long)gid;
- (NSDictionary *)recordForEntity:(id)chatEntity;
/// For Zalo's text parser: the original to show in place of a recall line, or nil.
- (NSString *)displayTextForEntity:(id)chatEntity placeholder:(NSString *)text;
- (void)removeRecord:(NSDictionary *)r;
- (void)clear;

/// Puts the original back into a recalled chat cell (ALChatTableItemCell).
- (void)noteCell:(UIView *)cell item:(id)talkTableItem;
- (void)decorateCell:(UIView *)cell;
- (void)restoreCell:(UIView *)cell;
/// A sticker taken back is a dark tile of Zalo's: the sticker itself is laid over it.
- (void)decorateSticker:(UIView *)cell item:(id)stickerItem;

+ (UIViewController *)archiveController;
+ (NSString *)previewOf:(NSDictionary *)record;
/// The message a chat cell shows.
+ (id)entityOfCell:(UIView *)cell;
+ (BOOL)isPlaceholder:(NSString *)text;
- (void)tidyArchive;
@end
