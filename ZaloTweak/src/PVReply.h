// SPDX-License-Identifier: GPL-3.0-or-later
// PVReply — the files an automatic answer carries, and the page where one is written.
#import <UIKit/UIKit.h>
#import "PVReplyCore.h"

/// Sends the words, then the files one after another with a pause between. `wanted` is asked before
/// each file: NO ends it there. done says how many went out of how many. Main thread.
FOUNDATION_EXPORT void PVReplySend(NSString *text, NSArray<NSDictionary *> *files, NSString *thread, BOOL group, BOOL (^wanted)(void), void (^done)(NSInteger sent, NSInteger of));
/// "Chữ, 2 ảnh, 1 tệp".
FOUNDATION_EXPORT NSString *PVReplyContents(NSDictionary *rule);
/// The page for one answer; rule nil: a new one. save gets the finished answer, or nil when it was deleted.
FOUNDATION_EXPORT UIViewController *PVReplyEditor(NSDictionary *rule, void (^save)(NSDictionary *rule));
/// Deletes the files no answer names any more.
FOUNDATION_EXPORT void PVReplyTidy(NSArray *rules);
