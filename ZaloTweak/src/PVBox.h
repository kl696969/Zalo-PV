// SPDX-License-Identifier: GPL-3.0-or-later
// PVBox — how the last run ended. Written for Zalỏ Business by iOSVN.
#import <Foundation/Foundation.h>

/// Main thread, at launch: writes into the log how the run before this one ended, if it ended in front or in a call.
FOUNDATION_EXPORT void PVBoxStart(void);
/// Every second or two: that the app is still there, and how much memory iOS leaves it. Any thread.
FOUNDATION_EXPORT void PVBoxTick(void);
/// The last thing a call did. calls: how many go on now, -1 unknown. Any thread.
FOUNDATION_EXPORT void PVBoxStep(NSString *what, int calls);
/// The app closes itself: no accident.
FOUNDATION_EXPORT void PVBoxClosed(void);
