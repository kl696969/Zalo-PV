// Zalo PV — iOSVN (iosvn.com.vn)
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Small optional features. Their switches live on the screens they belong to.
#import <UIKit/UIKit.h>

FOUNDATION_EXPORT NSString *const PVUKeyNoReceipt;
FOUNDATION_EXPORT NSString *const PVUKeyHideList;
FOUNDATION_EXPORT NSString *const PVUKeyAwake;
FOUNDATION_EXPORT NSString *const PVUKeySeconds;
FOUNDATION_EXPORT NSString *const PVUKeyTapCopy;
/// The hour under a message with its seconds, or Zalo's own words.
FOUNDATION_EXPORT NSString *PVUExactTime(id item, NSString *zalo);
/// Two taps on a text message copy it.
FOUNDATION_EXPORT void PVUTapCopy(UIView *cell);

FOUNDATION_EXPORT void PVUStart(void);
/// Whether this signed build may use CloudKit. Without the entitlement
/// +[CKContainer defaultContainer] ends the app, and no @try can stop it.
FOUNDATION_EXPORT BOOL PVUHasCloudKit(void);
/// Hands the current switches to the notification extension.
FOUNDATION_EXPORT void PVUWriteOptions(void);

/// "Đã nhận": returns YES when the receipt must not be sent. A "seen" receipt
/// is first turned into a plain "received" one while Ghost Mode is on.
FOUNDATION_EXPORT BOOL PVUDropReceipt(BOOL *isSeen);
FOUNDATION_EXPORT void PVUMaskInboxCell(UIView *cell);
FOUNDATION_EXPORT BOOL PVUKeepAwake(void);
/// Saves the biggest picture on the viewer (avatar, cover). NO if there is none.
FOUNDATION_EXPORT BOOL PVUSaveViewerPicture(UIViewController *viewer);

/// The chosen message sound when Zalo asks for its own, else nil.
FOUNDATION_EXPORT NSURL *PVUMessageSound(NSString *name, NSString *ext);
FOUNDATION_EXPORT BOOL PVUHasMessageSound(void);
FOUNDATION_EXPORT void PVUChooseMessageSound(UIViewController *from, void (^done)(void));

/// Notification counts and field names only, never names or text.
FOUNDATION_EXPORT NSString *PVUNoticeReport(void);
FOUNDATION_EXPORT void PVUNoticeAwake(BOOL awake);
FOUNDATION_EXPORT void PVUNoticeDone(long long gid);
FOUNDATION_EXPORT void PVUWarmNotices(void);          // starts a newly installed notice extension once
FOUNDATION_EXPORT void PVUNoticeFront(BOOL front);   // Zalo is open on the screen, or no longer
