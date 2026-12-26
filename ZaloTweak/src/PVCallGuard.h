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
/// Asked on the main thread before it waits for Zalo's call queue. NO when the queue has not
/// answered for more than a second (or did not answer the last time): then do not wait.
FOUNDATION_EXPORT BOOL PVCallQueueAnswers(dispatch_queue_t queue);
/// YES around a call, when the small questions Zalo asks its queue need the same care.
FOUNDATION_EXPORT BOOL PVCallQueueInDoubt(void);
/// The user or iOS is ending the call now.
FOUNDATION_EXPORT void PVCallEnding(void);
/// What happens to a call's sound and picture from outside, one log line each: words and
/// numbers in a fixed shape, no names. Nothing is written when no call is near.
FOUNDATION_EXPORT void PVCallNote(NSString *what, long code);
/// A call Zalo gave to iOS: only such a one may be closed for it.
FOUNDATION_EXPORT void PVCallKnown(NSUUID *uuid);
/// Zalo's news of the speaker and microphone. Starts the sound again when it is really gone.
FOUNDATION_EXPORT void PVCallSoundFault(long code);
/// One line in the log for a step of a call: no name, no number.
FOUNDATION_EXPORT void PVCallStep(NSString *step);
/// Under a name shared with other apps Zalo is registered with iOS only while it has a call.
FOUNDATION_EXPORT CXProvider *PVCallProvider(void);
FOUNDATION_EXPORT BOOL PVCallsLent(void);
FOUNDATION_EXPORT BOOL PVCallsTakeBack(void);    // YES: registered anew just now
FOUNDATION_EXPORT void PVCallsRegistered(void);
FOUNDATION_EXPORT BOOL PVCallIsOurs(NSUUID *uuid);   // main thread; iOS lists other apps' calls too
/// The connected call has a picture.
FOUNDATION_EXPORT BOOL PVCallHasVideo(void);
FOUNDATION_EXPORT BOOL PVCallTalking(void);     // connected as Zalo knows it, whatever iOS still lists
/// Writes where the main thread stands to the log. From another thread, when it does not answer.
FOUNDATION_EXPORT void PVMainTrace(void);
/// Signed under a name that other apps of the certificate go by too.
FOUNDATION_EXPORT BOOL PVCallsShareName(void);
/// Zalo itself says that a call is connected.
/// Asked by Zalo's own set-up. NO: it leaves iOS's call service alone.
FOUNDATION_EXPORT BOOL PVCallsMayRegister(void);
/// Zalo is open in front of the user. Any thread.
FOUNDATION_EXPORT BOOL PVAppInFront(void);
