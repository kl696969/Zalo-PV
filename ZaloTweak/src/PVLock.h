// SPDX-License-Identifier: GPL-3.0-or-later
// PVLock — single chats that open only by Face ID or a PIN. Written for Zalỏ Business by iOSVN.
#import <UIKit/UIKit.h>
#import <UserNotifications/UserNotifications.h>
@class PVMenuItem;

FOUNDATION_EXPORT void PVLockStart(void);
/// The chat screen's own moments, all on the main thread.
FOUNDATION_EXPORT void PVLockChatAppears(UIViewController *chat);   // before its first frame
FOUNDATION_EXPORT void PVLockChatShown(UIViewController *chat);
FOUNDATION_EXPORT void PVLockChatLayout(UIViewController *chat);
FOUNDATION_EXPORT void PVLockChatLeaves(UIViewController *chat);
FOUNDATION_EXPORT void PVLockChatGone(UIViewController *chat);
/// YES while the chat lies under the lock.
FOUNDATION_EXPORT BOOL PVLockCovers(UIViewController *chat);
/// "Khoá trò chuyện này" / "Bỏ khoá" for the chat that is open; nil without one.
FOUNDATION_EXPORT PVMenuItem *PVLockItem(void);
/// A row of the chat list: the last message of a locked chat is not shown.
FOUNDATION_EXPORT void PVLockRow(UIView *cell);
/// A notice about a locked chat without its words; any other comes back as it is.
FOUNDATION_EXPORT UNNotificationRequest *PVLockNotice(UNNotificationRequest *request);
/// Names of the locked chats for the notification extension, empty when words may be shown.
FOUNDATION_EXPORT NSArray<NSString *> *PVLockNames(void);
FOUNDATION_EXPORT NSUInteger PVLockCount(void);
FOUNDATION_EXPORT BOOL PVLockHas(NSString *thread);          // locked, one person or a group; any thread
/// The page with the locked chats and the PIN; asks first when there is something to see.
FOUNDATION_EXPORT void PVLockOpenPage(UIViewController *from);
