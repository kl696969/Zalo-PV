// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
//
// This program is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later
// version. See the LICENSE file at the root of this repository.

#import <Foundation/Foundation.h>
/// Appends a line to Documents/PVCallRecords/pvzalo.log (and NSLog).
FOUNDATION_EXPORT void PVLog(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
FOUNDATION_EXPORT NSURL *PVLogFile(void);
/// Everything logged that can still be read, oldest first.
FOUNDATION_EXPORT NSString *PVLogText(void);
/// Any log file, line by line; damaged lines are left out.
FOUNDATION_EXPORT NSString *PVLogRead(NSURL *file);
/// "2026-12-22 08:44:49 +0000", whatever clock the phone shows.
FOUNDATION_EXPORT NSString *PVLogStamp(NSDate *date);
