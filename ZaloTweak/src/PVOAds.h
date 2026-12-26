// SPDX-License-Identifier: GPL-3.0-or-later
// PVOAds — advertisements that Official Accounts send as messages.
#import <UIKit/UIKit.h>

FOUNDATION_EXPORT BOOL PVOAHidesRow(id inboxEntity);     // a row of the chat list; any thread
FOUNDATION_EXPORT BOOL PVOAHidesChat(id chatEntity);     // a message about to be announced; any thread
FOUNDATION_EXPORT BOOL PVOAIs(NSString *thread);         // an Official Account the owner follows
/// For the notification extension: {oaAds, oaBlocked, oaNames}.
FOUNDATION_EXPORT NSDictionary *PVOAOptions(void);
FOUNDATION_EXPORT UIViewController *PVOAController(void);
/// "Chặn OA này" for the chat that is open, nil when it is none.
FOUNDATION_EXPORT NSString *PVOAVerb(NSString *thread);
FOUNDATION_EXPORT void PVOAFlip(NSString *thread, NSString *name);
