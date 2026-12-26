// SPDX-License-Identifier: GPL-3.0-or-later
// PVAI — an assistant that writes answers, through the owner's own account at an AI service.
#import <UIKit/UIKit.h>

FOUNDATION_EXPORT UIViewController *PVAIController(void);
FOUNDATION_EXPORT NSString *PVAIState(void);                 // "Gemini", nil when nothing is connected
/// Writes an answer into the message field of the chat that is open; the owner reads and sends it.
/// message nil: whatever was asked last. Words already in the field are taken as what to say.
FOUNDATION_EXPORT void PVAIWrite(id message);
FOUNDATION_EXPORT void PVAILearnFromChat(void);              // questions and answers of the open chat, to choose from
FOUNDATION_EXPORT void PVAISent(NSString *text, NSString *thread, BOOL group);      // a message is on its way out

/// Automatic answers by the assistant are switched on and it is connected.
FOUNDATION_EXPORT BOOL PVAIAlone(void);
/// Main thread. done gets the words that may go out unread, or nil and why not.
FOUNDATION_EXPORT void PVAIAnswer(id chat, NSString *thread, NSString *name, NSArray<NSString *> *asked, void (^done)(NSString *text, NSString *why));

FOUNDATION_EXPORT NSInteger const PVAIMenuType;
FOUNDATION_EXPORT NSArray *PVAIMenu(NSArray *items, id chat);
FOUNDATION_EXPORT BOOL PVAIInMenu(NSArray *items);
