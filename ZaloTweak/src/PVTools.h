// SPDX-License-Identifier: GPL-3.0-or-later
// PVTools — small helpers of Zalỏ Business: the lunar calendar, a voice message as a file,
// clearing what is only temporary, reminders to back up. Written by iOSVN.
#import <UIKit/UIKit.h>

FOUNDATION_EXPORT void PVToolsStart(void);

/// "Lưu tin thoại" among the things to do with a held message.
FOUNDATION_EXPORT NSInteger const PVVoiceMenuType;
FOUNDATION_EXPORT NSArray *PVVoiceMenu(NSArray *items, id chatEntity);
FOUNDATION_EXPORT BOOL PVVoiceInMenu(NSArray *items);
FOUNDATION_EXPORT void PVVoiceExport(id chatEntity);

/// Profile photos and covers show in screenshots.
FOUNDATION_EXPORT NSString *const PVFaceShotsKey;
FOUNDATION_EXPORT BOOL PVFaceShots(void);

/// "14/11" for today, by the Vietnamese calendar.
FOUNDATION_EXPORT NSString *PVLunarToday(void);
FOUNDATION_EXPORT UIViewController *PVLunarController(void);

FOUNDATION_EXPORT UIViewController *PVCleanController(void);

/// Days between two backups that iOS reminds of; 0: never.
FOUNDATION_EXPORT NSInteger PVBackupEvery(void);
FOUNDATION_EXPORT void PVSetBackupEvery(NSInteger days);
/// Sets the reminder anew: at launch and after each backup.
FOUNDATION_EXPORT void PVBackupRemind(void);
