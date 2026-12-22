// SPDX-License-Identifier: GPL-3.0-or-later
// PVCrash — after a crash, the next start writes where it happened into the log.
#import <Foundation/Foundation.h>

/// Listens for the reports iOS keeps itself, and notes an uncaught exception before the app goes.
FOUNDATION_EXPORT void PVCrashStart(void);
/// One line per crash in an iOS report: signal and code places only. For the simulator check too.
FOUNDATION_EXPORT NSString *PVCrashLine(NSDictionary *report);
