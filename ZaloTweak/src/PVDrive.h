// SPDX-License-Identifier: GPL-3.0-or-later
// PVDrive — films, files and voice messages next to the photos Zalo keeps on the owner's Google Drive.
#import <UIKit/UIKit.h>

FOUNDATION_EXPORT void PVDriveStart(void);                  // once at launch
FOUNDATION_EXPORT UIViewController *PVDriveController(void);
/// "Bật", "Tắt", or how far it is.
FOUNDATION_EXPORT NSString *PVDriveSummary(void);
