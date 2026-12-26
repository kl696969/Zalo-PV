// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
#import <UIKit/UIKit.h>

/// "Dịch" in the menu of a held message, and over the message field for one's own words.
FOUNDATION_EXPORT NSInteger const PVTranslateMenuType;
FOUNDATION_EXPORT NSArray *PVTranslateMenu(NSArray *items, id chatEntity);
FOUNDATION_EXPORT BOOL PVTranslateInMenu(NSArray *items);
FOUNDATION_EXPORT void PVTranslateMessage(id chatEntity);

FOUNDATION_EXPORT void PVTranslateSync(void);            // the field moved, or its words changed
/// The words in the message field of a chat, and other ones in their place.
FOUNDATION_EXPORT NSString *PVTranslateWritten(UIViewController *chat);
FOUNDATION_EXPORT void PVTranslateFill(UIViewController *chat, NSString *text);
FOUNDATION_EXPORT void PVTranslateLeave(UIViewController *chat);
FOUNDATION_EXPORT void PVTranslateAvoid(UIView *panel);  // sticker suggestions over the field
FOUNDATION_EXPORT UIViewController *PVTranslateController(void);
