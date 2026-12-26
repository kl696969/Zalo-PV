// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Hỏi đáp, word of a new version, and a fault report sent to iOSVN. What they say comes from PVRemote.
#import "PVMenu.h"

FOUNDATION_EXPORT void PVHelpStart(void);
FOUNDATION_EXPORT UIViewController *PVHelpController(void);
FOUNDATION_EXPORT UIViewController *PVReportController(void);
FOUNDATION_EXPORT UIViewController *PVResetController(void);    // Đặt lại mặc định
/// Rows for the top of Zalỏ Business: a new version, a notice, what is switched off from afar. Empty most days.
FOUNDATION_EXPORT NSArray<PVMenuItem *> *PVHelpNews(PVMenuController *page);

// Answered by PVCallUI.m, which knows the pages and the log.
FOUNDATION_EXPORT UIViewController *PVPageNamed(NSString *name, NSString **title);
FOUNDATION_EXPORT NSString *PVSafeLog(void);           // what an export holds; slow, not on the main queue
