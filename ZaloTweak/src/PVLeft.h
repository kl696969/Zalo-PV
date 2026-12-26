// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
#import <Foundation/Foundation.h>

/// A group that was left, or that threw its member out, stays in the chat list as a row of its
/// own. Zalo deletes such a row only when the "Hoàn tác" bar is gone, and writes it anew when
/// the server tells of the leaving once more. What was deleted is remembered here and stays away.
FOUNDATION_EXPORT void PVLeftAsked(NSArray *histories);      // the bar comes up for these
FOUNDATION_EXPORT void PVLeftUndone(void);                   // "Hoàn tác"
FOUNDATION_EXPORT void PVLeftDeleted(NSString *threadId);    // Zalo took the row away
FOUNDATION_EXPORT BOOL PVLeftStale(id groupEntity, double leaveTime);   // told again of a leaving already deleted
FOUNDATION_EXPORT BOOL PVLeftHides(id inboxEntity);
FOUNDATION_EXPORT void PVLeftSweep(void);                    // the list has been read: finish what was cut short
/// "Bạn đã được xóa khỏi nhóm …": YES when this kick was already shown once. The server tells of
/// an old kick again (at every start for some groups); the bar then comes up as if it were new.
/// A kick after joining the group again (a later tsJoin) is new and is shown.
FOUNDATION_EXPORT BOOL PVLeftKickToldBefore(id groupEntity);
