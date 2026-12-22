// SPDX-License-Identifier: GPL-3.0-or-later
// PVCallGuard — keeps Zalỏ's own sounds out of the way of a call.
//
// Zalo's call code runs on one queue of its own. Answering, ending and leaving the app all
// make the main thread wait for that queue, so when the queue is held up in the audio
// system the whole call freezes: no button works, not even the one that ends it.
// Nothing of ours may therefore hold up the audio system around a call.
#import <Foundation/Foundation.h>
#import <CallKit/CallKit.h>

/// Every player and audio session change of ours goes here, never on the main thread.
FOUNDATION_EXPORT dispatch_queue_t PVAudioQueue(void);
/// The observer that knows the calls going on.
FOUNDATION_EXPORT void PVCallGuardStart(CXCallObserver *calls);
/// A call is about to ring or to be placed.
FOUNDATION_EXPORT void PVCallComing(void);
/// iOS lists the call now, so its own list says when it is over.
FOUNDATION_EXPORT void PVCallListed(void);
/// YES while a call rings or goes on, and in the seconds before iOS lists it.
FOUNDATION_EXPORT BOOL PVCallNear(void);
/// One line in the log for a step of a call: no name, no number.
FOUNDATION_EXPORT void PVCallStep(NSString *step);
