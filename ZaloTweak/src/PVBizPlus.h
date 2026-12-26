// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
//
// This program is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later
// version. See the LICENSE file at the root of this repository.

#import <UIKit/UIKit.h>

/// Business tools in the spirit of Zalo Business, kept on this phone only:
/// product catalogue, message to customers by label, working hours for the
/// auto-reply, and sales statistics from Sổ khách.

FOUNDATION_EXPORT NSString *const PVHoursKeyOn;      // BOOL, default NO: auto-reply only outside working hours
FOUNDATION_EXPORT NSString *const PVHoursKeyStart;   // minutes after midnight, default 480 (08:00)
FOUNDATION_EXPORT NSString *const PVHoursKeyEnd;     // minutes after midnight, default 1050 (17:30)
FOUNDATION_EXPORT NSString *const PVHoursKeyDays;    // [NSCalendar weekday], default Mon–Sat

/// YES when working hours are switched on and now falls inside them.
FOUNDATION_EXPORT BOOL PVBizInWorkingHours(void);
/// "08:00–17:30 · T2–T7", or "Tắt".
FOUNDATION_EXPORT NSString *PVBizHoursSummary(void);

/// A picture sent to a conversation through Zalo's own helper.
FOUNDATION_EXPORT BOOL PVBizSendImage(NSData *jpeg, CGSize size, NSString *thread, BOOL group);

@interface PVBizPlus : NSObject
+ (void)registerDefaults;
/// Product list. With `picking` (opened from a chat) a tap offers Gửi nhanh / Sao chép.
+ (UIViewController *)catalogControllerPicking:(BOOL)picking;
+ (UIViewController *)broadcastController;
+ (UIViewController *)statsController;
+ (UIViewController *)hoursController;
+ (NSUInteger)productCount;
/// One line for each product: name, price, description.
+ (NSArray<NSString *> *)productLines;
+ (NSString *)broadcastSummary;
@end
