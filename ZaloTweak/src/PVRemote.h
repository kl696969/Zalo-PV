// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
//
// What can change without a new IPA: questions and answers, word of a new version, a notice,
// a faulty feature switched off, names and dates of icons, dates of the seasons. Words only,
// never code. The file lies in the repository (remote/zalo.txt), signed with a key that is not
// there; a copy is inside the dylib. Foundation only, so that AlbumTests/remote.sh can run it.
#import <Foundation/Foundation.h>

FOUNDATION_EXPORT NSString *const PVRemoteChanged;               // posted on the main queue
FOUNDATION_EXPORT void PVRemoteStart(void);                      // before anything reads its settings
FOUNDATION_EXPORT void PVRemoteCheck(void (^done)(NSString *problem, BOOL fresh));

FOUNDATION_EXPORT BOOL PVRemoteCan(void);                        // this build has a key
FOUNDATION_EXPORT BOOL PVRemoteAllowed(void);
FOUNDATION_EXPORT void PVRemoteAllow(BOOL on);
FOUNDATION_EXPORT NSInteger PVRemoteNumber(void);

FOUNDATION_EXPORT NSArray<NSDictionary *> *PVRemoteHelp(void);   // id, nhom, hoi, dap, tu_khoa, trang, nut
FOUNDATION_EXPORT NSDictionary *PVRemoteNewer(void);             // ban, moi, link; nil when this is the latest
FOUNDATION_EXPORT NSString *PVRemoteNotice(void);
/// Features switched off from afar that the person had on: khoa, ten, ly_do, xong (already off in this run).
FOUNDATION_EXPORT NSArray<NSDictionary *> *PVRemoteOff(void);
FOUNDATION_EXPORT NSString *PVRemoteSeason(NSDate *date);        // "12", "13" or nil
FOUNDATION_EXPORT NSString *PVRemoteIconName(NSString *icon);
FOUNDATION_EXPORT BOOL PVRemoteIconShown(NSString *icon, NSDate *date);
FOUNDATION_EXPORT NSURL *PVRemoteReportURL(void);                // where a fault report goes; nil: nowhere yet
FOUNDATION_EXPORT NSURL *PVRemoteLink(NSString *address);        // only iOSVN's own pages

// For the check.
FOUNDATION_EXPORT NSDictionary *PVRemoteOpen(NSData *file, NSString *key);
FOUNDATION_EXPORT void PVRemoteTake(NSDictionary *content);
