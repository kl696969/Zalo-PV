// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
//
// This program is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later
// version. See the LICENSE file at the root of this repository.

#import "PVTile.h"
#import "PVComposer.h"
#import "PVStyle.h"
#import "PVExtras.h"
#import "PVDrive.h"
#import "PVOAds.h"
#import "PVHidden.h"
#import "PVInk.h"
#import "PVArt.h"
#import "PVMenu.h"
#import "PVUtility.h"
#import "PVLock.h"
#import "PVTools.h"
#import "PVWallVideo.h"
#import "PVSeal.h"
#import "PVMedia.h"
#import "../../ZaloCompat/PVPromo.h"
#import "PVBookUI.h"
#import "PVLog.h"
#import "PVGlass.h"
#import <PhotosUI/PhotosUI.h>
#import <AVFoundation/AVFoundation.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <zlib.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <sys/stat.h>
#include <unistd.h>

static NSString *const kGhost = @"pvx.ghost";
static NSString *const kBlur = @"pvx.blur";
static NSString *const kCallConfirm = @"pvx.callconfirm";
static NSString *const kHideTab = @"pvx.hidetab.%lu";      // 1 Danh bạ, 2 Khám phá, 3 Nhật ký
static NSString *const kAccent = @"pvx.accent";            // "RRGGBB", empty = Zalo's blue
static NSString *const kWall = @"pvx.wall";                // BOOL: wallpaper file present and on
static NSString *const kChatFollows = @"pvx.chatfollows";  // BOOL: chats use the app wallpaper
static NSString *const kWallDim = @"pvx.walldim";          // BOOL, default YES
static NSString *const kAppWall = @"pvx.appwall";          // BOOL: whole-app wallpaper file present and on
static NSString *const kAppWallDim = @"pvx.appwalldim";    // BOOL, default YES
static NSString *const kCallWall = @"pvx.callwall";        // BOOL: the call page has its own wallpaper
static NSString *const kRestore = @"pvx.restore";          // {stage, group} waiting for the next launch

static NSUserDefaults *PVXD(void) { return NSUserDefaults.standardUserDefaults; }

#pragma mark - Ghost Mode, calls

static NSString *const kNoHistory = @"pvx.nosearchhistory", *const kCalmLens = @"pvx.calmlens", *const kQuietHidden = @"pvx.hiddenquiet", *const kQuietCalls = @"pvx.hiddencalls";
NSString *const PVXLensNote = @"PVXLensNote";
static NSString *const kNoMediaBox = @"pvx.nomediabox";

static NSString *nameFrom(id entity, SEL sel) {
    id name = [entity respondsToSelector:sel] ? ((id (*)(id, SEL))objc_msgSend)(entity, sel) : nil;
    return [name isKindOfClass:NSString.class] ? name : nil;
}
BOOL PVXPromoThread(id entity) {
    if (!entity) return NO;
    if (PVOAHidesRow(entity)) return YES;
    if (PVMedia.shared.blockAds && PVIsPromoTitle(nameFrom(entity, NSSelectorFromString(@"_displayname")))) return YES;
    if (![NSUserDefaults.standardUserDefaults boolForKey:kNoMediaBox]) return NO;
    // The same question Zalo asks before it puts an account into Media Box.
    Class list = NSClassFromString(@"InboxDataManager");
    SEL ask = NSSelectorFromString(@"isMessageVipGroupInboxEntity:onlyFindOnMem:");
    return [list respondsToSelector:ask] && ((BOOL (*)(id, SEL, id, BOOL))objc_msgSend)(list, ask, entity, YES);
}
BOOL PVXPromoChat(id chat) {
    return PVIsPromoTitle(nameFrom(chat, NSSelectorFromString(@"displayname"))) || PVOAHidesChat(chat);
}
static BOOL noHistory;
__attribute__((constructor)) static void PVXReadHistory(void) { noHistory = [NSUserDefaults.standardUserDefaults boolForKey:kNoHistory]; }
BOOL PVXNoSearchHistory(void) { return noHistory; }
BOOL PVXQuietHidden(void) { return [PVXD() boolForKey:kQuietHidden]; }
BOOL PVXQuietHiddenCalls(void) { return [PVXD() boolForKey:kQuietCalls]; }
static id PVXHiddenList(void) {
    Class c = NSClassFromString(@"SearchGlobalFlowManager");
    SEL shared = NSSelectorFromString(@"sharedSearchGlobalFlowManager");
    return [c respondsToSelector:shared] ? ((id (*)(id, SEL))objc_msgSend)(c, shared) : nil;
}
BOOL PVXHiddenChat(id chat) {
    id list = chat ? PVXHiddenList() : nil;
    SEL ask = NSSelectorFromString(@"checkIsHiddenChatWithChatEntity:");
    return [list respondsToSelector:ask] && ((BOOL (*)(id, SEL, id))objc_msgSend)(list, ask, chat);
}
BOOL PVXHiddenThread(long long threadId, BOOL group) {
    id list = threadId ? PVXHiddenList() : nil;
    SEL ask = NSSelectorFromString(group ? @"checkIsHiddenChatWithGroupId:" : @"checkIsHiddenChatWithUid:");
    return [list respondsToSelector:ask] && ((BOOL (*)(id, SEL, id))objc_msgSend)(list, ask, [NSString stringWithFormat:@"%lld", threadId]);
}
BOOL PVXCalmLens(void) { return [PVXD() boolForKey:kCalmLens]; }
// Every small setting of Zalo's goes through the same store, so say no early.
BOOL PVXSearchHistoryKey(NSString *key) {
    if (!noHistory || ![key isKindOfClass:NSString.class]) return NO;
    NSUInteger n = key.length;
    if (n < 17 || n > 28) return NO;
    static NSSet *keys; static dispatch_once_t once;
    dispatch_once(&once, ^{ keys = [NSSet setWithArray:@[ @"kRecentSearchingOA", @"kRecentSearchingOtherContact", @"kRecentMsgKeyword", @"kRecentExploreKeyword",
        @"list_recent_keyword", @"list_recent_contact", @"save_recent_keyword", @"save_recent_contact" ]]; });
    return [keys containsObject:key];
}
BOOL PVXGhost(void) { return [PVXD() boolForKey:kGhost]; }
BOOL PVXCallConfirm(void) { return [PVXD() boolForKey:kCallConfirm]; }

void PVXConfirmCall(BOOL video, void (^go)(void)) {
    if (!go) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *top = PVBizTop();
        if (!top) { go(); return; }
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Xác nhận cuộc gọi"
                                                                   message:@"Bạn có chắc muốn thực hiện cuộc gọi này không?"
                                                            preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        [a addAction:[UIAlertAction actionWithTitle:@"Gọi" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { go(); }]];
        [top presentViewController:a animated:YES completion:nil];
    });
}

#pragma mark - App switcher cover

static UIView *gCover;

static void PVXShowCover(void) {
    if (![PVXD() boolForKey:kBlur] || gCover) return;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        UIWindow *w = nil;
        for (UIWindow *x in ((UIWindowScene *)sc).windows) if (x.isKeyWindow) { w = x; break; }
        w = w ?: ((UIWindowScene *)sc).windows.firstObject;
        if (!w) continue;
        UIVisualEffectView *v = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThickMaterial]];
        v.frame = w.bounds;
        v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        UIImageView *lock = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"lock.fill"
            withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:44 weight:UIImageSymbolWeightSemibold]]];
        lock.tintColor = UIColor.secondaryLabelColor;
        lock.center = CGPointMake(CGRectGetMidX(w.bounds), CGRectGetMidY(w.bounds));
        lock.autoresizingMask = UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin |
                                UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
        [v.contentView addSubview:lock];
        [w addSubview:v];
        gCover = v;
        return;
    }
}
static void PVXHideCover(void) { [gCover removeFromSuperview]; gCover = nil; }

#pragma mark - Accent colour

static UIColor *gAccent;          // created once, outside the colour hooks
static __thread int gColorDepth;

BOOL PVXAccentOn(void) { return gAccent != nil; }

static UIColor *PVXHex(NSString *hex) {
    unsigned v = 0;
    if (hex.length != 6 || ![[NSScanner scannerWithString:hex] scanHexInt:&v]) return nil;
    return [UIColor colorWithRed:((v >> 16) & 0xFF) / 255.0 green:((v >> 8) & 0xFF) / 255.0 blue:(v & 0xFF) / 255.0 alpha:1];
}

/// Zalo's blue (#0068FF and its close variants): little red, mid green, full blue.
UIColor *PVXAccentFor(UIColor *c) {
    if (!gAccent || !c || gColorDepth) return c;
    gColorDepth++;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    UIColor *out = c;
    if ([c getRed:&r green:&g blue:&b alpha:&a] && r < 0.2 && g > 0.3 && g < 0.62 && b > 0.85 && a > 0.05)
        out = a < 0.99 ? [gAccent colorWithAlphaComponent:a] : gAccent;
    gColorDepth--;
    return out;
}

#pragma mark - Tabs

BOOL PVXTabHidden(NSUInteger i) { return i >= 1 && i <= 3 && [PVXD() boolForKey:[NSString stringWithFormat:kHideTab, (unsigned long)i]]; }

// Zalo keeps naming and badging tabs by their original position, so once tabs
// are removed those writes would land on the neighbour. The answer comes from
// the bar that was actually built: the switches in Settings only take effect
// the next time Zalo opens.
static BOOL gTabsFiltered;
static NSArray *gAllTabs, *gShownTabs;
static NSMutableSet<NSString *> *gHiddenTitles;
long long PVXVisibleTabIndex(long long index) {
    if (!gTabsFiltered || index < 0 || index >= (long long)gAllTabs.count) return index;
    NSUInteger at = [gShownTabs indexOfObjectIdenticalTo:gAllTabs[(NSUInteger)index]];
    return at == NSNotFound ? -1 : (long long)at;
}
BOOL PVXDropTabTitle(NSString *title) { return title && [gHiddenTitles containsObject:PVPlainTitle(title).precomposedStringWithCanonicalMapping]; }

NSArray *PVXFilterTabs(NSArray *vcs) {
    // Zalo's bar has five tabs: Tin nhắn, Danh bạ, Khám phá, Nhật ký, Cá nhân.
    if (vcs.count != 5) return vcs;
    if (!(PVXTabHidden(1) || PVXTabHidden(2) || PVXTabHidden(3))) {
        gTabsFiltered = NO;
        gHiddenTitles = nil;
        return vcs;
    }
    NSMutableArray *out = [NSMutableArray array];
    NSArray<NSArray<NSString *> *> *names = @[ @[], @[ @"Danh bạ", @"Contacts" ], @[ @"Khám phá", @"Discovery", @"Discover" ],
                                              @[ @"Nhật ký", @"Tường nhà", @"Timeline" ], @[] ];
    NSMutableSet<NSString *> *titles = [NSMutableSet set];
    [vcs enumerateObjectsUsingBlock:^(UIViewController *vc, NSUInteger i, BOOL *stop) {
        if (!PVXTabHidden(i)) { [out addObject:vc]; return; }
        for (NSString *name in names[i]) [titles addObject:name.precomposedStringWithCanonicalMapping];
        if (vc.tabBarItem.title.length) [titles addObject:PVPlainTitle(vc.tabBarItem.title).precomposedStringWithCanonicalMapping];
    }];
    gHiddenTitles = titles;
    gAllTabs = [vcs copy];
    gShownTabs = [out copy];
    gTabsFiltered = YES;
    PVLog(@"tabs: hidden %lu", (unsigned long)(vcs.count - out.count));
    return out;
}

// A last check on the bar as it is drawn: a tab that carries another tab's name
// gets its own back, and a button shows the name its item holds.
void PVXCheckTabs(UITabBarController *controller) {
    if (!gTabsFiltered) return;
    Class cls = NSClassFromString(@"ZTabbarProcessor");
    id processor = [cls respondsToSelector:NSSelectorFromString(@"sharedInstance")] ? [(id)cls valueForKey:@"sharedInstance"] : nil;
    if (![processor respondsToSelector:NSSelectorFromString(@"tabbarArray")]) return;
    NSMutableDictionary<NSNumber *, NSString *> *own = [NSMutableDictionary dictionary];
    for (id model in (NSArray *)[processor valueForKey:@"tabbarArray"]) {
        if (![model respondsToSelector:NSSelectorFromString(@"getTitle")]) return;
        NSString *title = [model valueForKey:@"title"];   // KVC reaches -getTitle
        if (title.length) own[[model valueForKey:@"tabbarIndex"]] = title.precomposedStringWithCanonicalMapping;
    }
    NSSet *others = [NSSet setWithArray:own.allValues];
    static int fixes;
    for (NSNumber *index in own) {
        long long at = PVXVisibleTabIndex(index.longLongValue);
        if (at < 0 || at >= (long long)gShownTabs.count) continue;
        UITabBarItem *item = ((UIViewController *)gShownTabs[(NSUInteger)at]).tabBarItem;
        NSString *now = PVPlainTitle(item.title).precomposedStringWithCanonicalMapping;
        if (!now.length || [now isEqualToString:own[index]]) continue;
        if (![others containsObject:now] && ![gHiddenTitles containsObject:now]) continue;
        item.title = own[index];
        if (fixes++ < 10) PVLog(@"tabs: name at %lld was %@, now %@", at, now, own[index]);
    }
    for (UIView *button in controller.tabBar.subviews) {
        if (![NSStringFromClass(button.class) isEqualToString:@"_ZDSTabBarButton"]) continue;
        UITabBarItem *item = [button valueForKey:@"barItem"];
        UILabel *label = [button valueForKey:@"titleLabel"];
        if (!item.title.length || [label.text isEqualToString:item.title]) continue;
        if (fixes++ < 10) PVLog(@"tabs: label was %@, item %@", label.text, item.title);
        label.text = item.title;
    }
    static BOOL reported;
    if (!reported && controller.tabBar.items.count) {
        reported = YES;
        PVLog(@"tabs: bar %@", [[controller.tabBar.items valueForKey:@"title"] componentsJoinedByString:@" | "]);
    }
}

#pragma mark - Start

void PVXStart(void) {
    [PVXD() registerDefaults:@{ kChatFollows: @YES, kWallDim: @YES, kAppWallDim: @YES, PVInboxGlassKey: @YES, PVGlassHeaderKey: @YES, PVGlassBubbleKey: @YES, PVComposerGlassKey: @YES, PVInkKey: @YES }];
    gAccent = PVXHex([PVXD() stringForKey:kAccent]);

    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { PVXShowCover(); }];
    [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { PVXHideCover(); }];
    if (PVXGhost()) PVLog(@"ghost: on");
}

#pragma mark - Backup: what goes in

/// The path of an enumerated item under the folder being walked. Cut by depth,
/// not by the root's length: the enumerator can answer with /private/var/…
/// for a root given as /var/….
static NSString *PVXRel(NSURL *u, NSDirectoryEnumerator *en) {
    NSArray<NSString *> *parts = u.pathComponents;
    NSUInteger depth = MIN((NSUInteger)en.level, parts.count);
    return [NSString pathWithComponents:[parts subarrayWithRange:NSMakeRange(parts.count - depth, depth)]];
}

static NSURL *PVXHome(void) { return [NSURL fileURLWithPath:NSHomeDirectory() isDirectory:YES]; }
static NSURL *PVXGroup(void) {
    // The compat layer maps Zalo's group to the signer's; this is the real folder.
    return [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:@"group.vn.com.vng.zingalo"];
}

/// Zalo keeps the videos played in a chat, and pictures seen there, only in these folders of
/// Library/Caches. Its server drops them after a while, so they belong in a backup.
static BOOL PVXSeenMedia(NSString *l) {
    for (NSString *p in @[ @"library/caches/streamingcaches/chat", @"library/caches/streamingcaches/group", @"library/caches/uxthemes" ])
        if ([l isEqualToString:p] || [l hasPrefix:[p stringByAppendingString:@"/"]]) return YES;
    return NO;
}
/// Caches, logs and other things Zalo rebuilds by itself stay out of the backup.
static BOOL PVXSkip(NSString *rel) {
    NSString *l = rel.lowercaseString;
    if ([l isEqualToString:@"library/caches"] || [l isEqualToString:@"library/caches/streamingcaches"]) return NO;   // on the way there
    if (PVXSeenMedia(l)) return [l hasSuffix:@".lock"];
    for (NSString *p in @[ @"library/caches", @"library/splashboard", @"library/webkit", @"library/saved application state",
                           @"library/cookies", @"library/httpstorages", @"library/logs", @"documents/logs", @"tmp",
                           @"library/pvrestore", @"documents/pvbackup", @"library/application support/pvappearance", @"library/application support/com.crashlytics",
                           @"library/application support/firebase", @"library/application support/google" ])
        if ([l isEqualToString:p] || [l hasPrefix:[p stringByAppendingString:@"/"]]) return YES;
    return [l hasSuffix:@".lock"] || [l containsString:@"/caches/"] || [l containsString:@"/cache/"];
}

/// Every file to back up: absolute path → path inside the archive.
static NSArray<NSArray *> *PVXCollect(unsigned long long *total) {
    NSMutableArray *out = [NSMutableArray array];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableArray *roots = [NSMutableArray arrayWithObjects:
        @[ [PVXHome() URLByAppendingPathComponent:@"Documents"], @"Documents" ],
        @[ [PVXHome() URLByAppendingPathComponent:@"Library"], @"Library" ], nil];
    if (PVXGroup()) [roots addObject:@[ PVXGroup(), @"AppGroup" ]];
    for (NSArray *r in roots) {
        NSURL *src = r[0]; NSString *prefix = r[1];
        NSDirectoryEnumerator *en = [fm enumeratorAtURL:src includingPropertiesForKeys:@[ NSURLIsDirectoryKey, NSURLIsSymbolicLinkKey, NSURLFileSizeKey ]
                                                options:0 errorHandler:^BOOL(NSURL *u, NSError *e) { return YES; }];
        for (NSURL *u in en) {
            NSString *rel = PVXRel(u, en);
            NSString *inZip = [prefix stringByAppendingPathComponent:rel];
            NSNumber *dir = nil, *isLink = nil, *size = nil;
            [u getResourceValue:&dir forKey:NSURLIsDirectoryKey error:nil];
            if (PVXSkip(inZip)) { if (dir.boolValue) [en skipDescendants]; continue; }
            [u getResourceValue:&isLink forKey:NSURLIsSymbolicLinkKey error:nil];
            if (dir.boolValue || isLink.boolValue) continue;
            [u getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
            [out addObject:@[ u.path, inZip, size ?: @0 ]];
            if (total) *total += size.unsignedLongLongValue;
        }
    }
    return out;
}

/// Already-compressed media is stored as is (fast); everything else is deflated.
static BOOL PVXStoreOnly(NSString *path) {
    static NSSet *ext;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ ext = [NSSet setWithArray:@[ @"jpg", @"jpeg", @"png", @"heic", @"webp", @"gif", @"mp4", @"mov", @"m4a",
                                                         @"aac", @"opus", @"amr", @"mp3", @"zip", @"rar", @"7z", @"gz", @"pdf", @"ts" ]]; });
    return [ext containsObject:path.pathExtension.lowercaseString];
}

static void W16(uint8_t *p, uint16_t v) { p[0] = v; p[1] = v >> 8; }
static void W32(uint8_t *p, uint32_t v) { p[0] = v; p[1] = v >> 8; p[2] = v >> 16; p[3] = v >> 24; }
static void W64(uint8_t *p, uint64_t v) { W32(p, (uint32_t)v); W32(p + 4, (uint32_t)(v >> 32)); }

/// Writes the backup .zip (zip64) to Documents/PVBackup, reporting progress
/// (bytes read so far, total). `stop` returning YES ends it early. Off the main thread.
static NSURL *PVXMakeBackup(NSString **problem, unsigned long long *bytesOut,
                            void (^progress)(unsigned long long done, unsigned long long total), BOOL (^stop)(void)) {
    NSFileManager *fm = NSFileManager.defaultManager;
    unsigned long long total = 0;
    NSArray *files = PVXCollect(&total);
    if (!files.count) { if (problem) *problem = @"Không tìm thấy dữ liệu để sao lưu"; return nil; }
    NSDateFormatter *df = [NSDateFormatter new]; df.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]; df.dateFormat = @"yyyyMMdd-HHmm";
    NSString *name = [@"ZaloBackup-" stringByAppendingString:[df stringFromDate:NSDate.date]];
    NSURL *outDir = [[PVXHome() URLByAppendingPathComponent:@"Documents"] URLByAppendingPathComponent:@"PVBackup" isDirectory:YES];
    name = [name stringByAppendingFormat:@"-%@", [NSUUID.UUID.UUIDString substringToIndex:8]];
    [fm createDirectoryAtURL:outDir withIntermediateDirectories:YES attributes:nil error:nil];
    NSURL *zip = [outDir URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"zip"]];
    FILE *o = fopen(zip.path.fileSystemRepresentation, "wb");
    if (!o) { if (problem) *problem = @"Không tạo được tệp sao lưu"; return nil; }

    NSMutableData *central = [NSMutableData data];
    uint64_t count = 0;
    unsigned long long done = 0;
    uint8_t *in = malloc(256 * 1024), *zbuf = malloc(256 * 1024);
    if (!in || !zbuf) {
        free(in); free(zbuf); fclose(o);
        [fm removeItemAtURL:zip error:nil];
        if (problem) *problem = @"Không đủ bộ nhớ để sao lưu";
        return nil;
    }
    BOOL failed = NO, cancelled = NO;
    NSData *manifest = [NSJSONSerialization dataWithJSONObject:@{ @"made": @((long long)NSDate.date.timeIntervalSince1970), @"files": @(files.count),
        @"bytes": @(total), @"zalo": [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"" } options:0 error:nil];
    NSURL *manifestURL = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:@"zalo-backup.json"];
    [manifest writeToURL:manifestURL atomically:YES];
    NSMutableArray *all = [files mutableCopy];
    [all addObject:@[ manifestURL.path, @"zalo-backup.json", @(manifest.length) ]];

    for (NSArray *f in all) {
        if (stop && stop()) { cancelled = YES; break; }
        @autoreleasepool {
            NSString *src = f[0];
            NSData *nameData = [[name stringByAppendingPathComponent:f[1]] dataUsingEncoding:NSUTF8StringEncoding];
            if (!nameData.length || nameData.length > 0xFFFF) continue;
            FILE *i = fopen(src.fileSystemRepresentation, "rb");
            if (!i) continue;                                   // gone or locked: skip that one file
            BOOL store = PVXStoreOnly(src) || PVXSeenMedia([f[1] lowercaseString]);
            uint64_t offset = (uint64_t)ftello(o);
            uint8_t lh[30] = {0}, x[20] = {0};
            W32(lh, 0x04034b50); W16(lh + 4, 45); W16(lh + 6, 0x0800); W16(lh + 8, store ? 0 : 8);
            W16(lh + 10, 0); W16(lh + 12, 0x21);                // a fixed DOS date (1980-01-01): times are not needed to restore
            W32(lh + 18, 0xFFFFFFFF); W32(lh + 22, 0xFFFFFFFF);
            W16(lh + 26, (uint16_t)nameData.length); W16(lh + 28, 20);
            W16(x, 0x0001); W16(x + 2, 16);
            if (fwrite(lh, 1, 30, o) != 30 || fwrite(nameData.bytes, 1, nameData.length, o) != nameData.length || fwrite(x, 1, 20, o) != 20) { failed = YES; fclose(i); break; }
            uLong crc = crc32(0, Z_NULL, 0);
            uint64_t usize = 0, csize = 0;
            z_stream z = {0};
            if (!store && deflateInit2(&z, 6, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY) != Z_OK) { failed = YES; fclose(i); break; }
            for (;;) {
                size_t k = fread(in, 1, 256 * 1024, i);
                if (ferror(i)) { failed = YES; break; }
                int flush = (k < 256 * 1024) ? Z_FINISH : Z_NO_FLUSH;
                crc = crc32(crc, in, (uInt)k);
                usize += k; done += k;
                if (store) {
                    if (k && fwrite(in, 1, k, o) != k) { failed = YES; break; }
                    csize += k;
                } else {
                    z.next_in = in; z.avail_in = (uInt)k;
                    do {
                        z.next_out = zbuf; z.avail_out = 256 * 1024;
                        if (deflate(&z, flush) == Z_STREAM_ERROR) { failed = YES; break; }
                        size_t got = 256 * 1024 - z.avail_out;
                        if (got && fwrite(zbuf, 1, got, o) != got) { failed = YES; break; }
                        csize += got;
                    } while (!failed && z.avail_out == 0);
                }
                if (progress) progress(MIN(done, total), total);
                if (failed || flush == Z_FINISH) break;
                if (stop && stop()) { cancelled = YES; break; }
            }
            if (!store) deflateEnd(&z);
            fclose(i);
            if (failed || cancelled) break;
            uint64_t end = (uint64_t)ftello(o);
            uint8_t c4[4]; W32(c4, (uint32_t)crc);
            uint8_t sz[16]; W64(sz, usize); W64(sz + 8, csize);
            if (fseeko(o, (off_t)(offset + 14), SEEK_SET) != 0 || fwrite(c4, 1, 4, o) != 4 ||
                fseeko(o, (off_t)(offset + 30 + nameData.length + 4), SEEK_SET) != 0 || fwrite(sz, 1, 16, o) != 16 ||
                fseeko(o, (off_t)end, SEEK_SET) != 0) { failed = YES; break; }
            uint8_t ch[46] = {0}, cx[28] = {0};
            W32(ch, 0x02014b50); W16(ch + 4, 0x031E); W16(ch + 6, 45); W16(ch + 8, 0x0800); W16(ch + 10, store ? 0 : 8);
            W16(ch + 12, 0); W16(ch + 14, 0x21); W32(ch + 16, (uint32_t)crc);
            W32(ch + 20, 0xFFFFFFFF); W32(ch + 24, 0xFFFFFFFF);
            W16(ch + 28, (uint16_t)nameData.length); W16(ch + 30, 28);
            W32(ch + 38, 0100644u << 16);
            W32(ch + 42, 0xFFFFFFFF);
            W16(cx, 0x0001); W16(cx + 2, 24); W64(cx + 4, usize); W64(cx + 12, csize); W64(cx + 20, offset);
            [central appendBytes:ch length:46]; [central appendData:nameData]; [central appendBytes:cx length:28];
            count++;
        }
    }
    free(in); free(zbuf);
    [fm removeItemAtURL:manifestURL error:nil];
    if (!failed && !cancelled) {
        uint64_t cdOff = (uint64_t)ftello(o);
        failed = fwrite(central.bytes, 1, central.length, o) != central.length;
        uint64_t z64 = (uint64_t)ftello(o);
        uint8_t e64[56] = {0}, loc[20] = {0}, eocd[22] = {0};
        W32(e64, 0x06064b50); W64(e64 + 4, 44); W16(e64 + 12, 45); W16(e64 + 14, 45);
        W64(e64 + 24, count); W64(e64 + 32, count); W64(e64 + 40, central.length); W64(e64 + 48, cdOff);
        W32(loc, 0x07064b50); W64(loc + 8, z64); W32(loc + 16, 1);
        W32(eocd, 0x06054b50); W16(eocd + 8, 0xFFFF); W16(eocd + 10, 0xFFFF); W32(eocd + 12, 0xFFFFFFFF); W32(eocd + 16, 0xFFFFFFFF);
        failed = failed || fwrite(e64, 1, 56, o) != 56 || fwrite(loc, 1, 20, o) != 20 || fwrite(eocd, 1, 22, o) != 22;
    }
    failed = (fclose(o) != 0) || failed;
    if (failed || cancelled || !count) {
        [fm removeItemAtURL:zip error:nil];
        if (problem) *problem = cancelled ? @"Đã dừng sao lưu" : @"Không ghi được tệp sao lưu (máy có thể đã hết dung lượng)";
        return nil;
    }
    NSNumber *size = nil; [zip getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    if (bytesOut) *bytesOut = size.unsignedLongLongValue;
    unsigned videos = 0; unsigned long long weight = 0;
    for (NSArray *f in files) {
        NSString *l = [f[1] lowercaseString];
        if (![l hasPrefix:@"library/caches/streamingcaches/"] && ![@[ @"mp4", @"mov" ] containsObject:l.pathExtension]) continue;
        videos++; weight += [f[2] unsignedLongLongValue];
    }
    PVLog(@"backup: made");
    PVLog(@"backup: videos=%u mb=%llu", videos, weight >> 20);
    return zip;
}

#pragma mark - Running on after the user leaves (iOS 26 continued processing)

/// A job the user started keeps running after they leave Zalo, with iOS's own
/// progress panel, through BGContinuedProcessingTask (iOS 26+). Older iOS, or a
/// refused request: the short background time a normal app gets.
@interface PVXLongJob : NSObject
@property (nonatomic, copy) void (^work)(void (^progress)(double fraction, NSString *subtitle), BOOL (^stop)(void), void (^finish)(BOOL ok));
@property (nonatomic, copy) NSString *title;
@property (atomic) BOOL expired;
@end
@implementation PVXLongJob
@end

static NSMutableDictionary<NSString *, PVXLongJob *> *gJobs;
static NSString *PVXTaskPrefix(void) { return [NSBundle.mainBundle.bundleIdentifier stringByAppendingString:@".pvbackup."]; }

static void PVXRunJob(PVXLongJob *job, id task) {
    NSProgress *prog = task ? [task valueForKey:@"progress"] : nil;
    prog.totalUnitCount = 1000;
    UIBackgroundTaskIdentifier bg = task ? UIBackgroundTaskInvalid : [UIApplication.sharedApplication beginBackgroundTaskWithExpirationHandler:^{ job.expired = YES; }];
    if (task) [task setValue:[^{ job.expired = YES; } copy] forKey:@"expirationHandler"];
    __block NSTimeInterval last = 0;
    job.work(^(double fraction, NSString *subtitle) {
        prog.completedUnitCount = (int64_t)(MIN(MAX(fraction, 0), 1) * 1000);
        NSTimeInterval now = NSDate.timeIntervalSinceReferenceDate;
        if (task && subtitle && now - last > 1) {
            last = now;
            SEL upd = NSSelectorFromString(@"updateTitle:subtitle:");
            if ([task respondsToSelector:upd]) ((void (*)(id, SEL, id, id))objc_msgSend)(task, upd, job.title, subtitle);
        }
    }, ^BOOL { return job.expired; }, ^(BOOL ok) {
        SEL fin = NSSelectorFromString(@"setTaskCompletedWithSuccess:");
        if (task && [task respondsToSelector:fin]) ((void (*)(id, SEL, BOOL))objc_msgSend)(task, fin, ok);
        if (bg != UIBackgroundTaskInvalid) dispatch_async(dispatch_get_main_queue(), ^{ [UIApplication.sharedApplication endBackgroundTask:bg]; });
    });
}

static void PVXStartLongJob(NSString *title, PVXLongJob *job) {
    job.title = title;
    Class req = NSClassFromString(@"BGContinuedProcessingTaskRequest"), sched = NSClassFromString(@"BGTaskScheduler");
    if (req && sched) {
        static dispatch_once_t once;
        dispatch_once(&once, ^{ gJobs = [NSMutableDictionary dictionary]; });
        NSString *ident = [PVXTaskPrefix() stringByAppendingString:NSUUID.UUID.UUIDString];
        @synchronized (gJobs) { gJobs[ident] = job; }
        void (^handler)(id) = ^(id task) {
            PVXLongJob *j; @synchronized (gJobs) { j = gJobs[ident]; [gJobs removeObjectForKey:ident]; }
            if (!j) { ((void (*)(id, SEL, BOOL))objc_msgSend)(task, NSSelectorFromString(@"setTaskCompletedWithSuccess:"), NO); return; }
            PVXRunJob(j, task);
        };
        BOOL registered = NO;
        @try {
            registered = ((BOOL (*)(id, SEL, id, id, id))objc_msgSend)([sched valueForKey:@"sharedScheduler"],
                NSSelectorFromString(@"registerForTaskWithIdentifier:usingQueue:launchHandler:"), ident, nil, handler);
        } @catch (NSException *e) { registered = NO; }
        id r = ((id (*)(id, SEL, id, id, id))objc_msgSend)([req alloc], NSSelectorFromString(@"initWithIdentifier:title:subtitle:"), ident, title, @"Đang bắt đầu…");
        NSError *err = nil;
        BOOL ok = NO;
        @try { ok = registered && r && ((BOOL (*)(id, SEL, id, NSError **))objc_msgSend)([sched valueForKey:@"sharedScheduler"], NSSelectorFromString(@"submitTaskRequest:error:"), r, &err); }
        @catch (NSException *e) { ok = NO; }
        if (ok) { PVLog(@"backup: continued task"); return; }
        @synchronized (gJobs) { [gJobs removeObjectForKey:ident]; }
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ PVXRunJob(job, nil); });
}

#pragma mark - Backup: reading the .zip back

static uint16_t U16(const uint8_t *p) { return (uint16_t)(p[0] | p[1] << 8); }
static uint32_t U32(const uint8_t *p) { return (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24; }
static uint64_t U64(const uint8_t *p) { return (uint64_t)U32(p) | (uint64_t)U32(p + 4) << 32; }

/// A clean relative path inside the archive (no "..", no absolute path), with
/// the archive's own top folder taken off.
static NSString *PVXCleanPath(NSString *raw) {
    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *p in [raw componentsSeparatedByString:@"/"]) {
        if (!p.length || [p isEqualToString:@"."]) continue;
        if ([p isEqualToString:@".."]) return nil;
        [parts addObject:p];
    }
    if (parts.count < 2) return nil;
    [parts removeObjectAtIndex:0];
    NSString *top = parts.firstObject;
    if (![@[ @"Documents", @"Library", @"AppGroup", @"zalo-backup.json" ] containsObject:top]) return nil;
    return [parts componentsJoinedByString:@"/"];
}

/// Unpacks a .zip (stored or deflate, zip64 aware) into `dst`. Off the main thread.
static BOOL PVXUnzip(NSURL *zipURL, NSURL *dst, NSUInteger *countOut, NSString **problem,
                     void (^progress)(unsigned long long done, unsigned long long total), BOOL (^stop)(void)) {
    FILE *f = fopen(zipURL.path.fileSystemRepresentation, "rb");
    if (!f) { if (problem) *problem = @"Không mở được tệp"; return NO; }
    BOOL ok = NO;
    uint8_t *tail = NULL, *cd = NULL;
    NSFileManager *fm = NSFileManager.defaultManager;
    @try {
        fseeko(f, 0, SEEK_END);
        off_t size = ftello(f);
        size_t tl = (size_t)MIN((off_t)(65536 + 22), size);
        tail = malloc(tl);
        fseeko(f, size - (off_t)tl, SEEK_SET);
        if (fread(tail, 1, tl, f) != tl) @throw [NSException exceptionWithName:@"zip" reason:@"read" userInfo:nil];
        long e = -1;
        for (long i = (long)tl - 22; i >= 0; i--) if (U32(tail + i) == 0x06054b50) { e = i; break; }
        if (e < 0) @throw [NSException exceptionWithName:@"zip" reason:@"Không tìm thấy cấu trúc ZIP" userInfo:nil];
        uint64_t entries = U16(tail + e + 10), cdSize = U32(tail + e + 12), cdOff = U32(tail + e + 16);
        if ((entries == 0xFFFF || cdSize == 0xFFFFFFFF || cdOff == 0xFFFFFFFF) && e >= 20 && U32(tail + e - 20) == 0x07064b50) {
            uint64_t z64 = U64(tail + e - 20 + 8);
            uint8_t rec[56];
            fseeko(f, (off_t)z64, SEEK_SET);
            if (fread(rec, 1, 56, f) == 56 && U32(rec) == 0x06064b50) { entries = U64(rec + 32); cdSize = U64(rec + 40); cdOff = U64(rec + 48); }
        }
        if (cdSize > 512ULL * 1024 * 1024 || cdOff + cdSize > (uint64_t)size) @throw [NSException exceptionWithName:@"zip" reason:@"Tệp hỏng" userInfo:nil];
        cd = malloc((size_t)cdSize);
        fseeko(f, (off_t)cdOff, SEEK_SET);
        if (fread(cd, 1, (size_t)cdSize, f) != cdSize) @throw [NSException exceptionWithName:@"zip" reason:@"read" userInfo:nil];
        size_t p = 0; NSUInteger written = 0;
        unsigned long long totalIn = (unsigned long long)cdOff, doneIn = 0;
        uint8_t *in = malloc(256 * 1024), *outb = malloc(256 * 1024);
        for (uint64_t n = 0; n < entries && p + 46 <= cdSize; n++) {
            if (U32(cd + p) != 0x02014b50 || p + 46 + U16(cd + p + 28) + U16(cd + p + 30) > cdSize) break;
            @autoreleasepool {
            const uint8_t *h = cd + p;
            uint16_t method = U16(h + 10), nameLen = U16(h + 28), extraLen = U16(h + 30), commentLen = U16(h + 32);
            uint64_t csize = U32(h + 20), usize = U32(h + 24), loff = U32(h + 42);
            NSString *name = [[NSString alloc] initWithBytes:h + 46 length:nameLen encoding:NSUTF8StringEncoding];
            const uint8_t *x = h + 46 + nameLen, *xe = x + extraLen;
            while (x + 4 <= xe) {               // zip64 sizes and offset, in that order, only for the fields that overflowed
                uint16_t id = U16(x), len = U16(x + 2);
                if (id == 0x0001) {
                    const uint8_t *q = x + 4;
                    if (usize == 0xFFFFFFFF && q + 8 <= x + 4 + len) { usize = U64(q); q += 8; }
                    if (csize == 0xFFFFFFFF && q + 8 <= x + 4 + len) { csize = U64(q); q += 8; }
                    if (loff == 0xFFFFFFFF && q + 8 <= x + 4 + len) { loff = U64(q); q += 8; }
                }
                x += 4 + len;
            }
            p += 46 + nameLen + extraLen + commentLen;
            NSString *rel = name ? PVXCleanPath(name) : nil;
            if (!rel || [name hasSuffix:@"/"]) continue;
            if (method != 0 && method != 8) continue;
            uint8_t lh[30];
            fseeko(f, (off_t)loff, SEEK_SET);
            if (fread(lh, 1, 30, f) != 30 || U32(lh) != 0x04034b50) continue;
            fseeko(f, (off_t)(loff + 30 + U16(lh + 26) + U16(lh + 28)), SEEK_SET);
            NSURL *t = [dst URLByAppendingPathComponent:rel];
            [fm createDirectoryAtURL:t.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
            FILE *o = fopen(t.path.fileSystemRepresentation, "wb");
            if (!o) continue;
            uint64_t left = csize, produced = 0;
            BOOL good = YES;
            if (method == 0) {
                while (left) {
                    size_t k = (size_t)MIN(left, (uint64_t)(256 * 1024));
                    if (fread(in, 1, k, f) != k || fwrite(in, 1, k, o) != k) { good = NO; break; }
                    left -= k; produced += k;
                }
            } else {
                z_stream z = {0};
                if (inflateInit2(&z, -MAX_WBITS) != Z_OK) good = NO;
                int st = Z_OK;
                while (good && st != Z_STREAM_END) {
                    if (!z.avail_in) {
                        if (!left) { good = NO; break; }
                        size_t k = (size_t)MIN(left, (uint64_t)(256 * 1024));
                        if (fread(in, 1, k, f) != k) { good = NO; break; }
                        left -= k; z.next_in = in; z.avail_in = (uInt)k;
                    }
                    z.next_out = outb; z.avail_out = 256 * 1024;
                    st = inflate(&z, Z_NO_FLUSH);
                    if (st != Z_OK && st != Z_STREAM_END) { good = NO; break; }
                    size_t got = 256 * 1024 - z.avail_out;
                    if (got && fwrite(outb, 1, got, o) != got) { good = NO; break; }
                    produced += got;
                }
                inflateEnd(&z);
            }
            fclose(o);
            doneIn += csize;
            if (progress) progress(MIN(doneIn, totalIn), totalIn);
            if (stop && stop()) { [fm removeItemAtURL:t error:nil]; @throw [NSException exceptionWithName:@"zip" reason:@"Đã dừng khôi phục" userInfo:nil]; }
            if (!good || produced != usize) { [fm removeItemAtURL:t error:nil]; @throw [NSException exceptionWithName:@"zip" reason:@"Tệp sao lưu bị hỏng hoặc không đủ dung lượng" userInfo:nil]; }
            written++;
            }
        }
        free(in); free(outb);
        if (countOut) *countOut = written;
        ok = written > 0;
        if (!ok && problem) *problem = @"Tệp này không phải bản sao lưu của Zalỏ";
    } @catch (NSException *ex) {
        if (problem) *problem = [ex.reason isEqualToString:@"read"] ? @"Không đọc được tệp" : ex.reason;
        ok = NO;
    }
    free(tail); free(cd);
    fclose(f);
    return ok;
}

/// Runs at launch, before Zalo opens its databases: files from the imported
/// backup replace the current ones, then the staging folder goes.
void PVXApplyPendingRestore(void) {
    NSDictionary *job = [PVXD() dictionaryForKey:kRestore];
    if (!job) return;
    [PVXD() removeObjectForKey:kRestore];
    [PVXD() synchronize];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *stage = [NSURL fileURLWithPath:job[@"stage"] ?: @""];
    if (![fm fileExistsAtPath:stage.path]) return;
    NSString *groupPath = job[@"group"];
    NSDictionary *targets = @{ @"Documents": [PVXHome() URLByAppendingPathComponent:@"Documents"],
                               @"Library": [PVXHome() URLByAppendingPathComponent:@"Library"] };
    NSMutableDictionary *map = [targets mutableCopy];
    if (groupPath.length && [fm fileExistsAtPath:groupPath]) map[@"AppGroup"] = [NSURL fileURLWithPath:groupPath];
    NSUInteger moved = 0;
    for (NSString *top in map) {
        NSURL *from = [stage URLByAppendingPathComponent:top];
        NSDirectoryEnumerator *en = [fm enumeratorAtURL:from includingPropertiesForKeys:@[ NSURLIsDirectoryKey ] options:0 errorHandler:nil];
        NSMutableSet<NSString *> *staged = [NSMutableSet set];
        for (NSURL *u in en) {
            NSNumber *dir = nil; [u getResourceValue:&dir forKey:NSURLIsDirectoryKey error:nil];
            if (!dir.boolValue) [staged addObject:PVXRel(u, en)];
        }
        for (NSString *rel in staged) {
            @autoreleasepool {
                if ([rel hasSuffix:@"-shm"]) continue;                  // SQLite rebuilds it
                NSURL *t = [map[top] URLByAppendingPathComponent:rel];
                [fm createDirectoryAtURL:t.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
                [fm removeItemAtURL:t error:nil];
                // A leftover journal from the current database would be replayed onto the restored one.
                for (NSString *tail in @[ @"-wal", @"-shm", @"-journal" ])
                    if (![staged containsObject:[rel stringByAppendingString:tail]] || [tail isEqualToString:@"-shm"])
                        [fm removeItemAtPath:[t.path stringByAppendingString:tail] error:nil];
                if ([fm moveItemAtURL:[from URLByAppendingPathComponent:rel] toURL:t error:nil]) moved++;
            }
        }
    }
    [fm removeItemAtURL:stage error:nil];
    PVLog(@"backup: restored %lu", (unsigned long)moved);
}

#pragma mark - Settings: Riêng tư & giao diện

// One switch, whatever it changes.
static void PVXSet(NSString *key, BOOL on) {
    [PVXD() setBool:on forKey:key];
    if ([key isEqualToString:PVUKeyAwake]) UIApplication.sharedApplication.idleTimerDisabled = on;
    if ([key isEqualToString:kNoHistory]) {
        noHistory = on;
        [PVBookUI toast:on ? @"Đã tắt lưu. Mở lại Zalỏ để ẩn hết mục cũ" : @"Mở lại Zalỏ để hiện lại lịch sử"];
    }
    if ([key isEqualToString:PVUKeyHideList]) [PVBookUI toast:@"Cuộn danh sách để áp dụng"];
    if ([key hasPrefix:@"pvx.hidetab"]) [PVBookUI toast:@"Thoát hẳn Zalỏ rồi mở lại để áp dụng"];
    if ([@[ kChatFollows, PVInboxGlassKey, PVInkKey ] containsObject:key]) { PVXRefreshSurfaces(); return; }
    if ([key isEqualToString:PVLiquidLSKey]) { PVXLiquidLSChanged(); return; }
    if ([key hasPrefix:@"pvx.glass"]) [PVBookUI toast:@"Mở lại khung chat hoặc màn hình đó để thấy thay đổi"];
}
static PVMenuItem *PVXSwitch(NSString *title, NSString *symbol, PVTone tone, NSString *detail, NSString *key) {
    return [PVMenuItem toggle:title symbol:symbol tone:tone detail:detail isOn:^BOOL{ return [PVXD() boolForKey:key]; } flip:^(BOOL on) { PVXSet(key, on); }];
}
// A small copy of the chosen picture, for its row.
static UIImage *PVXSized(NSURL *file, int side) {
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)file, NULL);
    if (!src) return nil;
    CGImageRef small = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)@{
        (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES, (id)kCGImageSourceCreateThumbnailWithTransform: @YES, (id)kCGImageSourceThumbnailMaxPixelSize: @(side) });
    CFRelease(src);
    if (!small) return nil;
    UIImage *image = [UIImage imageWithCGImage:small];
    CGImageRelease(small);
    return image;
}

static UIImage *PVXSmall(NSURL *file) { return PVXSized(file, 200); }
// How dark the wallpaper is, with a piece of it above the slider to judge by.
static PVMenuItem *PVXShade(BOOL chat) {
    PVMenuItem *item = [PVMenuItem slider:@"Làm tối nền" symbol:@"circle.lefthalf.filled" tone:PVToneGray level:^double { return PVXDimLevel(chat); } slide:^(double level, BOOL ended) {
        PVXSetDimLevel(chat, level);
        if (ended) PVXRefreshSurfaces();
    }];
    item.most = .9;
    item.picture = PVXSized(chat ? PVXWallURL() : PVXAppWallURL(), 1100);
    item.shade = ^UIColor *(double level) { return PVXDimColor(level); };
    return item;
}

@interface PVXPrivacyCtl : PVMenuController
@end
@implementation PVXPrivacyCtl
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Riêng tư"; }
- (NSArray<PVMenuSection *> *)sections {
    NSMutableArray *tabs = [NSMutableArray array];
    NSArray *names = @[ @"Danh bạ", @"Khám phá", @"Nhật ký" ], *signs = @[ @"person.2.fill", @"square.grid.2x2.fill", @"clock.fill" ];
    for (NSUInteger i = 0; i < 3; i++)
        [tabs addObject:PVXSwitch([@"Ẩn tab " stringByAppendingString:names[i]], signs[i], PVToneGray, nil, [NSString stringWithFormat:kHideTab, (unsigned long)i + 1])];
    __weak typeof(self) weak = self;
    PVMenuItem *locks = [PVMenuItem row:@"Khoá trò chuyện" symbol:@"faceid" tone:PVTonePurple value:PVLockCount() ? [NSString stringWithFormat:@"%lu chat", (unsigned long)PVLockCount()] : nil tap:^(UIView *from) { PVLockOpenPage(weak); }];
    PVMenuItem *hidden = [PVMenuItem row:@"Trò chuyện ẩn" symbol:@"lock.fill" tone:PVTonePurple value:nil tap:^(UIView *from) { PVHiddenOpenPage(weak); }];
    return @[
        [PVMenuSection title:@"Với người khác" style:PVMenuRows items:@[
            PVXSwitch(@"Ẩn \"Đã xem\" và \"Đang nhập\"", @"eye.slash.fill", PVTonePurple, nil, kGhost),
            PVXSwitch(@"Không gửi \"Đã nhận\"", @"checkmark.circle.fill", PVTonePurple, @"Thử nghiệm. Thấy tin bị gửi lại thì tắt", PVUKeyNoReceipt),
        ] footer:@"Muốn ẩn cả trạng thái online: Cài đặt của Zalo → Quyền riêng tư → Hiện trạng thái truy cập."],
        [PVMenuSection title:@"Trên iPhone này" style:PVMenuRows items:@[
            PVXSwitch(@"Che màn hình khi đa nhiệm", @"rectangle.on.rectangle.slash", PVToneBlue, nil, kBlur),
            PVXSwitch(@"Che danh sách tin nhắn", @"text.redaction", PVToneBlue, @"Làm mờ ảnh, tên và nội dung", PVUKeyHideList),
            PVXSwitch(@"Chụp được ảnh đại diện, ảnh bìa", @"camera.viewfinder", PVToneTeal, @"Zalo làm đen ảnh chụp màn hình hai loại này", PVFaceShotsKey),
            PVXSwitch(@"Hỏi lại trước khi gọi", @"phone.fill", PVToneGreen, nil, kCallConfirm),
            PVXSwitch(@"Ẩn hẳn mục Media Box", @"shippingbox.fill", PVToneGreen, @"Mất cả tin của trang ngân hàng, cửa hàng nằm trong đó", kNoMediaBox),
        ] footer:nil],
        [PVMenuSection title:@"Nhật ký" style:PVMenuRows items:@[
            PVXSwitch(@"Giữ bình luận bị xoá", @"text.bubble.fill", PVToneOrange, @"Chỉ giữ được bình luận bạn đã xem trước khi bị xoá", @"pvrc.comments"),
        ] footer:nil],
        [PVMenuSection title:@"Tìm kiếm" style:PVMenuRows items:@[
            PVXSwitch(@"Không lưu lịch sử tìm kiếm", @"clock.arrow.circlepath", PVToneOrange, @"Ẩn cả những mục đã tìm trước đó", kNoHistory),
        ] footer:nil],
        [PVMenuSection title:@"Khoá trò chuyện" style:PVMenuRows items:@[ locks ] footer:@"Khoá riêng từng chat bằng Face ID hoặc mã PIN. Chat vẫn nằm trong danh sách."],
        [PVMenuSection title:@"Trò chuyện ẩn" style:PVMenuRows items:@[ hidden ] footer:@"Giấu hẳn khỏi tìm kiếm, tắt thông báo và cuộc gọi, mở hoặc bỏ ẩn. Cần Face ID hoặc mật mã iPhone."],
        [PVMenuSection title:@"Thanh tab dưới" style:PVMenuRows items:tabs footer:@"Thử nghiệm. Đổi xong thoát hẳn Zalỏ rồi mở lại."],
    ];
}
@end

// Three places for a wallpaper. A chat or call page with its own keeps it, whatever the whole
// app shows; one without follows the app.
typedef NS_ENUM(NSInteger, PVXWall) { PVXWallApp, PVXWallChat, PVXWallCall };
static NSString *PVXWallKey(PVXWall w) { return w == PVXWallApp ? kAppWall : w == PVXWallChat ? kWall : kCallWall; }
static NSURL *PVXWallPicture(PVXWall w) { return w == PVXWallApp ? PVXAppWallURL() : w == PVXWallChat ? PVXWallURL() : PVXCallWallURL(); }
static NSURL *PVXWallFilm(PVXWall w) { return w == PVXWallApp ? PVXAppWallVideoURL() : w == PVXWallChat ? PVXWallVideoURL() : PVXCallWallVideoURL(); }
static BOOL PVXWallOwn(PVXWall w) {
    if (![PVXD() boolForKey:PVXWallKey(w)]) return NO;
    return w != PVXWallChat || ![PVXD() boolForKey:kAppWall] || ![PVXD() boolForKey:kChatFollows];
}
static void PVXWallUse(PVXWall w, BOOL on) {
    [PVXD() setBool:on forKey:PVXWallKey(w)];
    if (w == PVXWallChat && on) [PVXD() setBool:NO forKey:kChatFollows];   // picking one means wanting to see it
    PVXRefreshSurfaces();
}

@interface PVXLookCtl : PVMenuController <PHPickerViewControllerDelegate, UIColorPickerViewControllerDelegate>
@end
@implementation PVXLookCtl {
    PVXWall _picking;   // what the photo picker is open for
}
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Hình nền & kính"; }
- (PVMenuItem *)wall:(PVXWall)w {
    BOOL own = PVXWallOwn(w), app = [PVXD() boolForKey:kAppWall];
    __weak typeof(self) weak = self;
    NSString *title = w == PVXWallApp ? @"Nền cả ứng dụng" : w == PVXWallChat ? @"Nền tin nhắn" : @"Nền cuộc gọi";
    NSString *symbol = w == PVXWallApp ? @"photo.fill" : w == PVXWallChat ? @"bubble.left.and.bubble.right.fill" : @"phone.fill";
    NSString *value = own ? @"Nền riêng" : w == PVXWallApp ? @"Chọn" : w == PVXWallCall && PVStyleHasCallPicture() ? @"Theo Phong cách" : app ? @"Theo nền chung" : @"Chọn";
    if (own && w == PVXWallApp) value = @"Đổi";
    PVMenuItem *item = [PVMenuItem row:title symbol:symbol tone:w == PVXWallApp ? PVToneBlue : w == PVXWallChat ? PVToneTeal : PVToneGreen value:value tap:^(UIView *from) { [weak chooseWall:w from:from]; }];
    if (own) item.picture = PVXSmall(PVXWallPicture(w));
    return item;
}
- (NSArray<PVMenuSection *> *)sections {
    __weak typeof(self) weak = self;
    NSMutableArray *walls = [NSMutableArray arrayWithObject:[self wall:PVXWallApp]];
    if ([PVXD() boolForKey:kAppWall]) [walls addObject:PVXShade(NO)];
    [walls addObject:[self wall:PVXWallChat]];
    if (PVXWallOwn(PVXWallChat)) [walls addObject:PVXShade(YES)];
    [walls addObject:[self wall:PVXWallCall]];
    NSString *hex = [PVXD() stringForKey:kAccent];
    UIColor *own = PVXHex(hex);
    PVMenuItem *accent = [PVMenuItem row:@"Màu nhấn" symbol:@"paintpalette.fill" tone:PVTonePink value:own ? [@"#" stringByAppendingString:hex] : @"Xanh Zalo" tap:^(UIView *from) { [weak chooseColor]; }];
    if (own) accent.picture = PVTileColored(@"paintpalette.fill", own, own);
    NSMutableArray *colours = [NSMutableArray arrayWithObjects:
        PVXSwitch(@"Tự phối màu biểu tượng", @"paintbrush.fill", PVTonePink, @"Đổi theo ảnh nền cho dễ nhìn", PVInkKey), accent, nil];
    if (own) {
        PVMenuItem *back = [PVMenuItem row:@"Về màu xanh của Zalo" symbol:@"arrow.uturn.backward" tone:PVToneGray value:nil tap:^(UIView *from) {
            [PVXD() removeObjectForKey:kAccent];
            [weak refresh];
            [PVBookUI toast:@"Thoát hẳn Zalỏ rồi mở lại để về màu gốc"];
        }];
        back.leaves = NO;
        [colours addObject:back];
    }
    return @[
        [PVMenuSection title:@"Hình nền" style:PVMenuRows items:walls footer:@"Chỗ nào đặt nền riêng thì dùng nền đó, chỗ còn lại theo nền cả ứng dụng."],
        [PVMenuSection title:@"Màu sắc" style:PVMenuRows items:colours footer:nil],
        [PVMenuSection title:@"Trang trí" style:PVMenuRows items:@[
            [PVMenuItem row:@"Bộ biểu tượng cảm xúc" symbol:@"face.smiling.fill" tone:PVToneOrange value:PVFacesName() tap:^(UIView *from) { [weak open:PVFacesController()]; }],
            [PVMenuItem row:@"Hiệu ứng theo mùa" symbol:@"snowflake" tone:PVToneBlue value:PVSeasonName() tap:^(UIView *from) { [weak open:PVSeasonController()]; }],
            [PVMenuItem row:@"Biểu tượng ứng dụng" symbol:@"app.badge.fill" tone:PVTonePurple value:PVAppIconName() tap:^(UIView *from) { [weak open:PVAppIconController()]; }],
        ] footer:nil],
        [PVMenuSection title:@"Kính Liquid Glass" style:PVMenuRows items:@[
            PVXSwitch(@"Liquid LS", @"sparkles", PVTonePink, @"Kính kiểu của LSNguyen: trong hơn, viên bo tròn, nảy khi chạm", PVLiquidLSKey),
            PVXSwitch(@"Các tab và danh sách", @"rectangle.stack.fill", PVToneTeal, nil, PVInboxGlassKey),
            PVXSwitch(@"Nút trên thanh tiêu đề", @"capsule.fill", PVToneTeal, nil, PVGlassHeaderKey),
            PVXSwitch(@"Bong bóng tin nhắn", @"bubble.left.fill", PVToneTeal, nil, PVGlassBubbleKey),
            PVXSwitch(@"Ô nhập tin nhắn", @"character.cursor.ibeam", PVToneTeal, nil, PVComposerGlassKey),
        ] footer:@"Kính thật của hệ thống, cần iOS 26 trở lên. Tắt Liquid LS thì về kính của Zalỏ. Kiểu Liquid LS theo ZaloLiquidGlass của LSNguyen."],
        [PVMenuSection title:@"Trong khung chat" style:PVMenuRows items:@[
            PVXSwitch(@"Giờ chính xác đến giây", @"clock.fill", PVToneBlue, @"Dưới tin nhắn. Mở lại chat để thấy", PVUKeySeconds),
            PVXSwitch(@"Chạm hai lần để chép tin", @"doc.on.doc.fill", PVToneBlue, @"Chỉ tin chữ", PVUKeyTapCopy),
        ] footer:nil],
        [PVMenuSection title:@"Màn hình" style:PVMenuRows items:@[
            PVXSwitch(@"Thanh tab chỉ có biểu tượng", @"dock.rectangle", PVToneGray, nil, PVGlassIconTabsKey),
            PVXSwitch(@"Giữ màn hình luôn sáng", @"sun.max.fill", PVToneOrange, @"Khi đang mở Zalo; tốn pin hơn", PVUKeyAwake),
        ] footer:nil],
    ];
}
- (void)pick:(PHPickerFilter *)filter wall:(PVXWall)w {
    PHPickerConfiguration *cfg = [PHPickerConfiguration new]; cfg.filter = filter; cfg.selectionLimit = 1;
    PHPickerViewController *p = [[PHPickerViewController alloc] initWithConfiguration:cfg]; p.delegate = self;
    _picking = w;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self presentViewController:p animated:YES completion:nil]; });
}
- (void)chooseWall:(PVXWall)w from:(UIView *)from {
    BOOL own = PVXWallOwn(w), app = [PVXD() boolForKey:kAppWall];
    NSURL *file = PVXWallPicture(w), *film = PVXWallFilm(w);
    UIAlertController *s = [UIAlertController alertControllerWithTitle:w == PVXWallApp ? @"Nền cả ứng dụng" : w == PVXWallChat ? @"Nền tin nhắn" : @"Nền cuộc gọi" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [s addAction:[UIAlertAction actionWithTitle:@"Chọn ảnh" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [self pick:PHPickerFilter.imagesFilter wall:w]; }]];
    [s addAction:[UIAlertAction actionWithTitle:@"Chọn video (lặp, tắt tiếng)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [self pick:PHPickerFilter.videosFilter wall:w]; }]];
    if (!own && w != PVXWallApp && [NSFileManager.defaultManager fileExistsAtPath:file.path])
        [s addAction:[UIAlertAction actionWithTitle:@"Dùng lại nền riêng đã chọn" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { PVXWallUse(w, YES); [self refresh]; }]];
    if (own && w != PVXWallApp && app)
        [s addAction:[UIAlertAction actionWithTitle:@"Theo nền cả ứng dụng" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { PVXWallUse(w, NO); [self refresh]; }]];
    if (own)
        [s addAction:[UIAlertAction actionWithTitle:@"Xoá nền này" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            PVXWallUse(w, NO);
            [NSFileManager.defaultManager removeItemAtURL:file error:nil];
            [NSFileManager.defaultManager removeItemAtURL:film error:nil];
            [self refresh];
            [PVBookUI toast:@"Đã gỡ nền đã chọn"];
        }]];
    [s addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    s.popoverPresentationController.sourceView = from;
    [self presentViewController:s animated:YES completion:nil];
}
- (void)chooseColor {
    UIColorPickerViewController *p = [UIColorPickerViewController new];
    p.delegate = self; p.supportsAlpha = NO;
    p.selectedColor = PVXHex([PVXD() stringForKey:kAccent]) ?: [UIColor colorWithRed:0 green:0.41 blue:1 alpha:1];
    [self presentViewController:p animated:YES completion:nil];
}
- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)p { [self saveColor:p.selectedColor]; }
- (void)saveColor:(UIColor *)c {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![c getRed:&r green:&g blue:&b alpha:&a]) return;
    NSString *hex = [NSString stringWithFormat:@"%02X%02X%02X", (int)lround(MIN(MAX(r, 0), 1) * 255), (int)lround(MIN(MAX(g, 0), 1) * 255), (int)lround(MIN(MAX(b, 0), 1) * 255)];
    [PVXD() setObject:hex forKey:kAccent];
    [self refresh];
    [PVBookUI toast:@"Thoát hẳn Zalỏ rồi mở lại để đổi màu"];
}
- (void)savePickedWallpaper:(UIImage *)img wall:(PVXWall)w {
    if (!img || !isfinite(img.size.width) || !isfinite(img.size.height) || img.size.width<=0 || img.size.height<=0) {
        dispatch_async(dispatch_get_main_queue(),^{ [PVBookUI toast:@"Không tải được ảnh. Hãy thử một ảnh khác."]; });
        return;
    }
    CGFloat k = MIN(1, 2000 / MAX(img.size.width, img.size.height));
    CGSize s = CGSizeMake(MAX(1,round(img.size.width * k)), MAX(1,round(img.size.height * k)));
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat]; fmt.scale = 1; fmt.opaque = YES;
    UIImage *small = [[[UIGraphicsImageRenderer alloc] initWithSize:s format:fmt] imageWithActions:^(UIGraphicsImageRendererContext *ctx) { [img drawInRect:CGRectMake(0, 0, s.width, s.height)]; }];
    BOOL ok = [UIImageJPEGRepresentation(small, 0.88) writeToURL:PVXWallPicture(w) options:NSDataWritingAtomic|NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil];
    if (ok) [NSFileManager.defaultManager removeItemAtURL:PVXWallFilm(w) error:nil];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (ok) PVXWallUse(w, YES);
        [self refresh];
        [PVBookUI toast:!ok ? @"Không lưu được ảnh" : w == PVXWallApp ? @"Đã đặt ảnh nền, quay về các tab để xem" : w == PVXWallChat ? @"Đã đặt ảnh nền, mở một khung chat để xem" : @"Đã đặt ảnh nền cuộc gọi"];
    });
}
- (void)savePickedVideo:(NSURL *)url wall:(PVXWall)w {
    NSNumber *size = nil;
    if (!url.isFileURL || ![url getResourceValue:&size forKey:NSURLFileSizeKey error:nil] ||
        !size.unsignedLongLongValue || size.unsignedLongLongValue > 120ULL*1024*1024) {
        dispatch_async(dispatch_get_main_queue(),^{ [PVBookUI toast:@"Chọn video hợp lệ (tối đa 120 MB)."]; });
        return;
    }
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
    if (asset.hasProtectedContent || ![asset tracksWithMediaType:AVMediaTypeVideo].count) {
        dispatch_async(dispatch_get_main_queue(),^{ [PVBookUI toast:@"Video không đọc được hoặc được bảo vệ."]; });
        return;
    }
    NSURL *dst = PVXWallFilm(w);
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm removeItemAtURL:dst error:nil];
    NSError *err = nil;
    BOOL ok = [fm copyItemAtURL:url toURL:dst error:&err];
    if (ok) {
        dispatch_async(dispatch_get_main_queue(),^{ [PVBookUI toast:@"Đang chuyển video cho nhẹ…"]; });
        PVWallVideoLighten(dst);
        [fm setAttributes:@{NSFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication} ofItemAtPath:dst.path error:nil];
        AVAssetImageGenerator *gen = [AVAssetImageGenerator assetImageGeneratorWithAsset:asset];
        gen.appliesPreferredTrackTransform = YES;
        gen.maximumSize = CGSizeMake(1280, 1280);
        CGImageRef cg = [gen copyCGImageAtTime:CMTimeMakeWithSeconds(0.1, 600) actualTime:NULL error:nil];
        if (cg) {
            UIImage *poster = [UIImage imageWithCGImage:cg]; CGImageRelease(cg);
            [UIImageJPEGRepresentation(poster, 0.82) writeToURL:PVXWallPicture(w) options:NSDataWritingAtomic|NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil];
        }
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (ok) PVXWallUse(w, YES);
        [self refresh];
        [PVBookUI toast:!ok ? @"Không lưu được video nền." : w == PVXWallApp ? @"Đã đặt video nền cả app" : w == PVXWallChat ? @"Đã đặt video nền tin nhắn" : @"Đã đặt video nền cuộc gọi"];
    });
}
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    if (!results.count) return;
    NSItemProvider *ip = results.firstObject.itemProvider;
    PVXWall w = _picking;
    if ([ip hasItemConformingToTypeIdentifier:UTTypeMovie.identifier]) {
        [ip loadFileRepresentationForTypeIdentifier:UTTypeMovie.identifier completionHandler:^(NSURL *url, NSError *err) {
            if (!url || err) { dispatch_async(dispatch_get_main_queue(),^{ [PVBookUI toast:@"Không tải được video đã chọn."]; }); return; }
            [self savePickedVideo:url wall:w];
        }];
        return;
    }
    void (^fallbackFile)(void) = ^{
        if (![ip hasItemConformingToTypeIdentifier:UTTypeImage.identifier]) {
            dispatch_async(dispatch_get_main_queue(),^{ [PVBookUI toast:@"Không đọc được ảnh đã chọn."]; });
            return;
        }
        [ip loadFileRepresentationForTypeIdentifier:UTTypeImage.identifier completionHandler:^(NSURL *url, NSError *err) {
            UIImage *decoded = nil;
            if (url && !err) {
                CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
                if (src) {
                    NSDictionary *opts = @{(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
                                           (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform:@YES,
                                           (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize:@2000};
                    CGImageRef cg = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)opts);
                    CFRelease(src);
                    if (cg) { decoded = [UIImage imageWithCGImage:cg]; CGImageRelease(cg); }
                }
            }
            [self savePickedWallpaper:decoded wall:w];
        }];
    };
    if ([ip canLoadObjectOfClass:UIImage.class]) {
        [ip loadObjectOfClass:UIImage.class completionHandler:^(id<NSItemProviderReading> obj, NSError *e) {
            UIImage *img = [(id)obj isKindOfClass:UIImage.class] ? (UIImage *)obj : nil;
            if (!e && img && isfinite(img.size.width) && isfinite(img.size.height) && img.size.width>0 && img.size.height>0) {
                [self savePickedWallpaper:img wall:w];
            } else {
                fallbackFile();
            }
        }];
    } else {
        fallbackFile();
    }
}
@end

UIViewController *PVXLookController(void) { return [PVXLookCtl new]; }
UIViewController *PVXPrivacyController(void) { return [PVXPrivacyCtl new]; }

#pragma mark - Settings: Sao lưu & khôi phục

static bool PVXSealTell(void *who, uint64_t done, uint64_t total) { return ((__bridge BOOL (^)(double))who)(total ? (double)done / total : 1); }
// Locks or opens the file where it lies. Letters with marks are typed in more than one way: one form for all.
static PVSealAnswer PVXSeal(NSURL *file, NSString *password, BOOL lock, void (^progress)(double), BOOL (^stop)(void)) {
    BOOL (^tell)(double) = ^BOOL(double f) { if (progress) progress(f); return !(stop && stop()); };
    const char *path = file.path.fileSystemRepresentation, *word = password.precomposedStringWithCanonicalMapping.UTF8String;
    return lock ? PVSealLock(path, word, PVXSealTell, (__bridge void *)tell) : PVSealOpen(path, word, PVXSealTell, (__bridge void *)tell);
}

@interface PVXBackupCtl : PVMenuController <UIDocumentPickerDelegate>
@end
@implementation PVXBackupCtl { BOOL _busy; NSString *_status, *_password; __weak UIDocumentPickerViewController *_exportPicker; NSURL *_exportFile; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Sao lưu và khôi phục"; }
- (NSArray<PVMenuSection *> *)sections {
    __weak typeof(self) weak = self;
    NSDate *last = [NSUserDefaults.standardUserDefaults objectForKey:@"pv.export.date"];
    PVMenuItem *save = [PVMenuItem row:@"Xuất bản sao lưu (.zip)" symbol:@"archivebox.fill" tone:PVToneGreen value:nil tap:^(UIView *from) { [weak choose:0]; }];
    PVMenuItem *sealed = [PVMenuItem row:@"Xuất có mật khẩu" symbol:@"lock.doc.fill" tone:PVTonePurple value:nil tap:^(UIView *from) { [weak choosePassword]; }];
    sealed.detail = _busy && _status ? _status : @"Mã hoá AES-256, chỉ mở được bằng Zalỏ";
    NSInteger every = PVBackupEvery();
    PVMenuItem *remind = [PVMenuItem row:@"Nhắc sao lưu" symbol:@"bell.badge.fill" tone:PVToneOrange value:every == 7 ? @"Mỗi tuần" : every == 14 ? @"2 tuần" : every == 30 ? @"Mỗi tháng" : @"Tắt" tap:^(UIView *from) { [weak chooseReminder]; }];
    save.detail = _busy && _status ? _status : [last isKindOfClass:NSDate.class] ?
        [@"Lần gần nhất: " stringByAppendingString:[NSDateFormatter localizedStringFromDate:last dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterShortStyle]] :
        @"Chọn nơi lưu trong Tệp hoặc iCloud Drive";
    PVMenuItem *back = [PVMenuItem row:@"Khôi phục từ tệp" symbol:@"arrow.down.doc.fill" tone:PVToneBlue value:nil tap:^(UIView *from) { [weak choose:1]; }];
    back.detail = _busy && _status ? _status : @"Thay dữ liệu Zalo đang có trên máy";
    PVMenuItem *drive = [PVMenuItem row:@"Google Drive kèm video, tệp" symbol:@"externaldrive.fill.badge.plus" tone:PVToneBlue value:PVDriveSummary() tap:^(__unused UIView *from) { [weak open:PVDriveController()]; }];
    return @[
        [PVMenuSection title:@"Sao lưu" style:PVMenuRows items:@[ save, sealed, remind, drive ] footer:@"Gói tin nhắn, ảnh, video và cài đặt Zalo thành một tệp. Tệp .zip thường thì ai có tệp cũng mở được, nên để nơi khác ngoài iPhone thì dùng mật khẩu. Quên mật khẩu thì không có cách nào mở lại."
            @"\n\nVideo và ảnh phải từng mở xem trên máy này thì mới có để sao lưu. Tin nào chưa mở, bấm xem một lần rồi hãy sao lưu."
            @"\n\nMáy cần trống dung lượng bằng cỡ dữ liệu Zalo. Từ iOS 26, thoát Zalỏ trong lúc chờ thì sao lưu vẫn chạy tiếp."],
        [PVMenuSection title:@"Khôi phục" style:PVMenuRows items:@[ back ] footer:@"Đăng nhập đúng tài khoản cũ trước khi khôi phục. Dữ liệu hiện có sẽ bị thay bằng bản sao lưu ở lần mở Zalỏ tiếp theo."],
    ];
}
- (void)setBusy:(BOOL)b status:(NSString *)s { _busy = b; _status = s; [self refresh]; }
/// Progress text, at most a few times a second.
- (void)showStatus:(NSString *)s {
    static NSTimeInterval last;
    NSTimeInterval now = NSDate.timeIntervalSinceReferenceDate;
    if (!_busy || now - last < 0.3) return;
    last = now; _status = s; [self refresh];
}
- (void)choose:(NSInteger)which {
    if (_busy) { [PVBookUI toast:@"Đang xử lý, chờ chút"]; return; }
    if (which == 0) {
        NSString *password = _password;
        _password = nil;
        [self setBusy:YES status:@"Đang gom tin nhắn, ảnh, video…"];
        __weak typeof(self) weakSelf = self;
        PVXLongJob *job = [PVXLongJob new];
        job.work = ^(void (^progress)(double, NSString *), BOOL (^stop)(void), void (^finish)(BOOL)) {
            NSString *problem = nil; unsigned long long bytes = 0;
            NSURL *zip = PVXMakeBackup(&problem, &bytes, ^(unsigned long long d, unsigned long long t) {
                double f = t ? (double)d / t : 0;
                NSString *sub = [NSString stringWithFormat:@"%.0f%% · %.0f / %.0f MB", f * 100, d / 1048576.0, t / 1048576.0];
                progress(f, sub);
                dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf showStatus:[@"Đang sao lưu " stringByAppendingString:sub]]; });
            }, stop);
            if (zip && password) {
                dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf showStatus:@"Đang khoá bằng mật khẩu…"]; });
                PVSealAnswer answer = PVXSeal(zip, password, YES, ^(double f) { progress(f, @"Đang khoá bằng mật khẩu"); }, stop);
                NSURL *named = [zip.URLByDeletingPathExtension URLByAppendingPathExtension:@"zalobak"];
                if (answer == PVSealOK && [NSFileManager.defaultManager moveItemAtURL:zip toURL:named error:nil]) zip = named;
                else {
                    [NSFileManager.defaultManager removeItemAtURL:zip error:nil];   // half locked, or not locked at all
                    zip = nil;
                    problem = answer == PVSealStopped ? @"Đã dừng sao lưu" : @"Không khoá được tệp sao lưu";
                }
                PVLog(@"backup: locked=%d", zip != nil);
            }
            finish(zip != nil);
            dispatch_async(dispatch_get_main_queue(), ^{
                PVXBackupCtl *me = weakSelf;
                if (!me) { if (zip) [NSFileManager.defaultManager removeItemAtURL:zip error:nil]; return; }
                [me setBusy:NO status:nil];
                if (!zip) { [PVBookUI toast:problem ?: @"Không tạo được bản sao lưu"]; return; }
                [PVBookUI toast:[NSString stringWithFormat:@"Đã tạo bản sao lưu %.0f MB, chọn nơi lưu", bytes / 1048576.0]];
                UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initForExportingURLs:@[ zip ] asCopy:YES];
                me->_exportPicker = p; me->_exportFile = zip;
                p.delegate = me;
                [me presentViewController:p animated:YES completion:nil];
            });
        };
        PVXStartLongJob(@"Sao lưu Zalo", job);
    } else {
        UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[ UTTypeZIP, UTTypeData ] asCopy:YES];
        p.delegate = self;
        [self presentViewController:p animated:YES completion:nil];
    }
}
- (void)documentPicker:(UIDocumentPickerViewController *)c didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *u = urls.firstObject;
    if (c == _exportPicker) {
        [self finishExport:u];
        return;
    }
    if (!u) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Khôi phục bản sao lưu?"
        message:@"Tin nhắn, ảnh, video và cài đặt Zalo hiện có trên máy này sẽ bị thay bằng dữ liệu trong tệp. Không hoàn tác được."
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Khôi phục" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { [self restoreFrom:u]; }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)c {
    if (c == _exportPicker) [self finishExport:nil];
}
- (void)finishExport:(NSURL *)destination {
    if (_exportFile && ![destination.URLByStandardizingPath isEqual:_exportFile.URLByStandardizingPath])
        [NSFileManager.defaultManager removeItemAtURL:_exportFile error:nil];
    _exportFile = nil;
    _exportPicker = nil;
    if (destination) {
        [NSUserDefaults.standardUserDefaults setObject:NSDate.date forKey:@"pv.export.date"];
        [self.tableView reloadData];
        [PVBookUI toast:@"Đã xuất tệp sao lưu"];
        PVBackupRemind();
    }
}
- (void)choosePassword {
    if (_busy) { [PVBookUI toast:@"Đang xử lý, chờ chút"]; return; }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Mật khẩu bản sao lưu" message:@"Ít nhất 6 ký tự. Ghi lại ở nơi an toàn: Zalỏ không lưu mật khẩu và không lấy lại được." preferredStyle:UIAlertControllerStyleAlert];
    for (NSString *hint in @[ @"Mật khẩu", @"Nhập lại" ])
        [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = hint; f.secureTextEntry = YES; f.textContentType = UITextContentTypePassword; }];
    __weak UIAlertController *weak = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Sao lưu" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *one = weak.textFields[0].text, *two = weak.textFields[1].text;
        if (one.length < 6) { [PVBookUI toast:@"Mật khẩu cần ít nhất 6 ký tự"]; return; }
        if (![one isEqualToString:two]) { [PVBookUI toast:@"Hai lần nhập không giống nhau"]; return; }
        self->_password = one;
        [self choose:0];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)chooseReminder {
    __weak typeof(self) weak = self;
    NSMutableArray *items = [NSMutableArray array];
    for (NSArray *one in @[ @[ @"Mỗi tuần", @7 ], @[ @"Hai tuần một lần", @14 ], @[ @"Mỗi tháng", @30 ], @[ @"Tắt", @0 ] ]) {
        PVMenuItem *item = [PVMenuItem row:one[0] symbol:[one[1] intValue] ? @"bell.fill" : @"bell.slash.fill" tone:[one[1] intValue] ? PVToneOrange : PVToneGray value:PVBackupEvery() == [one[1] intValue] ? @"đang chọn" : nil
            tap:^(UIView *from) { PVSetBackupEvery([one[1] intValue]); [weak refresh]; }];
        item.leaves = NO;
        [items addObject:item];
    }
    PVMenuPresent(self, @"Nhắc sao lưu", @[ [PVMenuSection title:nil style:PVMenuRows items:items footer:@"iPhone hiện thông báo lúc 20 giờ, tính từ lần sao lưu gần nhất."] ]);
}
- (void)restoreFrom:(NSURL *)u {
    BOOL scoped = [u startAccessingSecurityScopedResource];
    BOOL sealed = PVSealedFile(u.path.fileSystemRepresentation);
    if (scoped) [u stopAccessingSecurityScopedResource];
    if (!sealed) { [self unpack:u password:nil]; return; }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Bản sao lưu có mật khẩu" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = @"Mật khẩu"; f.secureTextEntry = YES; }];
    __weak UIAlertController *weak = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) { [NSFileManager.defaultManager removeItemAtURL:u error:nil]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Tiếp tục" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [self unpack:u password:weak.textFields.firstObject.text ?: @""]; }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)unpack:(NSURL *)u password:(NSString *)password {
    [self setBusy:YES status:password ? @"Đang kiểm tra mật khẩu…" : @"Đang giải nén bản sao lưu…"];
    __weak typeof(self) weakSelf = self;
    PVXLongJob *job = [PVXLongJob new];
    job.work = ^(void (^progress)(double, NSString *), BOOL (^stop)(void), void (^finish)(BOOL)) {
        BOOL scoped = [u startAccessingSecurityScopedResource];
        NSURL *stage = [[PVXHome() URLByAppendingPathComponent:@"Library"] URLByAppendingPathComponent:@"PVRestore" isDirectory:YES];
        [NSFileManager.defaultManager removeItemAtURL:stage error:nil];
        NSString *problem = nil; NSUInteger n = 0;
        PVSealAnswer answer = password ? PVXSeal(u, password, NO, ^(double f) { progress(f / 2, @"Đang mở khoá"); }, stop) : PVSealOK;
        if (answer == PVSealWrong) {             // the file is as it was: ask once more
            if (scoped) [u stopAccessingSecurityScopedResource];
            finish(NO);
            dispatch_async(dispatch_get_main_queue(), ^{
                PVXBackupCtl *me = weakSelf;
                if (!me) { [NSFileManager.defaultManager removeItemAtURL:u error:nil]; return; }
                [me setBusy:NO status:nil];
                [PVBookUI toast:@"Sai mật khẩu, hoặc tệp đã bị hỏng"];
                [me restoreFrom:u];
            });
            return;
        }
        if (answer != PVSealOK) problem = answer == PVSealStopped ? @"Đã dừng khôi phục" : @"Không mở khoá được tệp";
        BOOL ok = answer == PVSealOK && PVXUnzip(u, stage, &n, &problem, ^(unsigned long long d, unsigned long long t) {
            double f = t ? (double)d / t : 0;
            NSString *sub = [NSString stringWithFormat:@"%.0f%% · %.0f / %.0f MB", f * 100, d / 1048576.0, t / 1048576.0];
            progress(f, sub);
            dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf showStatus:[@"Đang giải nén " stringByAppendingString:sub]]; });
        }, stop);
        if (scoped) [u stopAccessingSecurityScopedResource];
        [NSFileManager.defaultManager removeItemAtURL:u error:nil];   // the picker's copy
        if (ok) {
            NSMutableDictionary *job = [@{ @"stage": stage.path } mutableCopy];
            NSString *group = PVXGroup().path; if (group) job[@"group"] = group;
            [PVXD() setObject:job forKey:kRestore];
            [PVXD() synchronize];
            PVLog(@"backup: staged");
        } else [NSFileManager.defaultManager removeItemAtURL:stage error:nil];
        finish(ok);
        dispatch_async(dispatch_get_main_queue(), ^{
            PVXBackupCtl *me = weakSelf;
            if (!me) return;
            [me setBusy:NO status:nil];
            if (!ok) { [PVBookUI toast:problem ?: @"Không khôi phục được"]; return; }
            UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Sẵn sàng khôi phục"
                message:[NSString stringWithFormat:@"Đã giải nén %lu tệp. Thoát hẳn Zalỏ (vuốt tắt) rồi mở lại: dữ liệu sẽ được đặt vào trước khi Zalo mở.", (unsigned long)n]
                preferredStyle:UIAlertControllerStyleAlert];
            [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [me presentViewController:a animated:YES completion:nil];
        });
    };
    PVXStartLongJob(@"Khôi phục Zalo", job);
}
@end

UIViewController *PVXBackupController(void) { return [PVXBackupCtl new]; }
