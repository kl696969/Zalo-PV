// SPDX-License-Identifier: GPL-3.0-or-later
// PVWallVideo — a lighter copy of the video behind the app. Written for Zalỏ Business by iOSVN.
#import <Foundation/Foundation.h>
/// Makes the file at that place lighter, in place: 720 points on the short side, at most 30
/// pictures a second, no sound. Not for the main thread. NO: it stays as it was.
FOUNDATION_EXPORT BOOL PVWallVideoLighten(NSURL *file);
/// Some time after launch: the videos chosen before this existed. Used from the next launch on.
FOUNDATION_EXPORT void PVWallVideoTidy(void);
