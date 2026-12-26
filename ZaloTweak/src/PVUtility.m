// Zalo PV — iOSVN (iosvn.com.vn)
// SPDX-License-Identifier: GPL-3.0-or-later
#import "PVUtility.h"
#import "PVExtras.h"
#import "PVBookUI.h"
#import "PVAntiRecall.h"
#import "PVMedia.h"
#import "PVKeep.h"
#import "PVLock.h"
#import "PVLog.h"
#import "PVCallUI.h"
#import "../../ZaloCompat/PVPromo.h"
#import "PVOAds.h"
#import <UserNotifications/UserNotifications.h>
#import <AVFoundation/AVFoundation.h>
#import <Photos/Photos.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/message.h>
#import <objc/runtime.h>

NSString *const PVUKeyNoReceipt = @"pvu.nodelivered";
NSString *const PVUKeyHideList  = @"pvu.hidelist";
NSString *const PVUKeyAwake     = @"pvu.awake";
NSString *const PVUKeySeconds   = @"pvu.seconds";
NSString *const PVUKeyTapCopy   = @"pvu.tapcopy";
static NSString *const kSound   = @"pvu.msgsound";

@interface NSObject (PVUChatWords)
- (id)chatEntity;
- (id)createdate;
- (id)message;
- (id)menuButton;
@end
static NSUserDefaults *prefs(void) { return NSUserDefaults.standardUserDefaults; }
static BOOL on(NSString *key) { return [prefs() boolForKey:key]; }

#pragma mark - Shared with the notification extension

// The folder both the app and its extensions can reach. nil when the signing
// certificate grants no App Group.
static NSURL *sharedRoot(void) {
    NSURL *mapped = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:@"group.vn.com.vng.zingalo"];
    if (!mapped) return nil;
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).lastObject;
    if (docs.length && [mapped.path hasPrefix:docs]) return nil;   // private stand-in, not shared
    return mapped.URLByDeletingLastPathComponent;
}
static NSURL *appSoundURL(void) {
    return [PVXWallURL().URLByDeletingLastPathComponent URLByAppendingPathComponent:@"message-sound.caf"];
}
void PVUWriteOptions(void) {
    NSURL *root = sharedRoot();
    if (!root) return;
    // Text of pushed messages is kept only for Chống thu hồi; promotions follow
    // "Chặn quảng cáo"; the counts for the error log hold no names or text.
    NSMutableDictionary *o = [@{ @"keepText": @(PVAntiRecall.shared.enabled), @"mediaMode": @([prefs() integerForKey:PVKeepKeyMode]), @"quietPromo": @(PVMedia.shared.blockAds), @"quietHidden": @(PVXQuietHidden()), @"stickerHost": [PVKeep stickerHost],
                         @"diag": @YES, @"msgSound": @(on(kSound)), @"locked": PVLockNames() } mutableCopy];
    [o addEntriesFromDictionary:PVOAOptions()];
    [o writeToURL:[root URLByAppendingPathComponent:@"zalopv-opts.plist"] error:nil];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *sounds = [root URLByAppendingPathComponent:@"Library/Sounds" isDirectory:YES];
    NSURL *shared = [sounds URLByAppendingPathComponent:@"zpv-msg.caf"];
    [fm removeItemAtURL:shared error:nil];
    if (on(kSound) && [fm fileExistsAtPath:appSoundURL().path]) {
        [fm createDirectoryAtURL:sounds withIntermediateDirectories:YES attributes:nil error:nil];
        [fm copyItemAtURL:appSoundURL() toURL:shared error:nil];
    }
}
static NSDictionary *status(void) {
    NSURL *root = sharedRoot();
    NSDictionary *d = root ? [NSDictionary dictionaryWithContentsOfURL:[root URLByAppendingPathComponent:@"zalopv-nse-status.plist"]] : nil;
    return [d isKindOfClass:NSDictionary.class] ? d : @{};
}
// Told to the notification extension: that the app is awake behind the lock screen, and
// which messages it has dealt with (shown, or left out on purpose).
static void tellExtension(void (^change)(NSMutableDictionary *told)) {
    static dispatch_queue_t q; static NSMutableDictionary *told; static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("pv.told", DISPATCH_QUEUE_SERIAL); told = [NSMutableDictionary dictionary]; });
    dispatch_async(q, ^{
        NSURL *root = sharedRoot();
        if (!root) return;
        change(told);
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:told format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
        [data writeToURL:[root URLByAppendingPathComponent:@"zalopv-shown.plist"]
                 options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil];
    });
}
void PVUNoticeAwake(BOOL awake) {
    double now = awake ? NSDate.date.timeIntervalSince1970 : 0;
    tellExtension(^(NSMutableDictionary *told) { told[@"awake"] = @(now); });
}
void PVUNoticeFront(BOOL front) {
    double now = front ? NSDate.date.timeIntervalSince1970 : 0;
    tellExtension(^(NSMutableDictionary *told) { told[@"front"] = @(now); });
}
void PVUNoticeDone(long long gid) {
    if (gid <= 0) return;
    double now = NSDate.date.timeIntervalSince1970;
    tellExtension(^(NSMutableDictionary *told) {
        NSMutableDictionary *done = [told[@"done"] mutableCopy] ?: [NSMutableDictionary dictionary];
        for (NSString *k in done.allKeys) if (now - [done[k] doubleValue] > 600) [done removeObjectForKey:k];
        done[[NSString stringWithFormat:@"%lld", gid]] = @(now);
        told[@"done"] = done;
    });
}
// Texts the extension read while the app was closed, handed to Chống thu hồi.
static void importPushed(void) {
    if (!PVAntiRecall.shared.enabled) return;
    NSDictionary *recent = status()[@"recent"];
    if (![recent isKindOfClass:NSDictionary.class]) return;
    NSUInteger n = 0;
    for (NSDictionary *e in recent.allValues) {
        if (![e isKindOfClass:NSDictionary.class] || ![e[@"gid"] respondsToSelector:@selector(longLongValue)] ||
            ![e[@"text"] isKindOfClass:NSString.class]) continue;
        NSString *file = e[@"file"], *kind = e[@"kind"];
        if ([file isKindOfClass:NSString.class] && [kind isKindOfClass:NSString.class] && ![file containsString:@"/"]) {
            NSURL *at = [[sharedRoot() URLByAppendingPathComponent:@"zalopv-media"] URLByAppendingPathComponent:file];
            NSDictionary *media = @{ @"id": [NSString stringWithFormat:@"%lld-0", [e[@"gid"] longLongValue]], @"kind": kind, @"type": @0, @"ext": file.pathExtension,
                                     @"url": [e[@"url"] isKindOfClass:NSString.class] ? e[@"url"] : @"", @"path": @"", @"bytes": @0 };
            if ([NSFileManager.defaultManager fileExistsAtPath:at.path]) [PVKeep adopt:at media:media];
            [PVAntiRecall.shared notePushedMedia:media text:[e[@"cover"] boolValue] ? @"chỉ còn ảnh bìa của video" : @""
                from:[e[@"name"] isKindOfClass:NSString.class] ? e[@"name"] : @"" globalId:[e[@"gid"] longLongValue] at:[e[@"ts"] doubleValue]];
            continue;
        }
        if ([kind isKindOfClass:NSString.class] && [e[@"url"] isKindOfClass:NSString.class] && [e[@"url"] length]) {
            // Not brought down in time, but its address is known.
            NSDictionary *media = @{ @"id": [NSString stringWithFormat:@"%lld-0", [e[@"gid"] longLongValue]], @"kind": kind, @"type": @0, @"ext": @"", @"url": e[@"url"], @"path": @"", @"bytes": @0 };
            [PVAntiRecall.shared notePushedMedia:media text:@"" from:[e[@"name"] isKindOfClass:NSString.class] ? e[@"name"] : @"" globalId:[e[@"gid"] longLongValue] at:[e[@"ts"] doubleValue]];
            continue;
        }
        if ([kind isKindOfClass:NSString.class]) {
            NSDictionary *words = @{ @"photo": @"[Hình ảnh]", @"video": @"[Video]", @"voice": @"[Tin nhắn thoại]", @"gif": @"[GIF]", @"sticker": @"[Sticker]" };
            [PVAntiRecall.shared notePushedText:words[kind] ?: e[@"text"] from:[e[@"name"] isKindOfClass:NSString.class] ? e[@"name"] : @"" globalId:[e[@"gid"] longLongValue] at:[e[@"ts"] doubleValue]];
            continue;
        }
        [PVAntiRecall.shared notePushedText:e[@"text"] from:[e[@"name"] isKindOfClass:NSString.class] ? e[@"name"] : @""
                                   globalId:[e[@"gid"] longLongValue] at:[e[@"ts"] doubleValue]];
        n++;
    }
    if (n) PVLog(@"recall: %lu pushed texts kept", (unsigned long)n);
}
// iOS checks a newly installed extension the first time it starts it, and a push that comes in
// just then is shown as it arrived: "Bạn có thông báo mới". The extension writes its version
// when it starts, so after an installation it is started once from here, with nothing to do.
@interface NSObject (PVWarm)
+ (id)extensionWithIdentifier:(NSString *)name error:(NSError **)error;
- (void)beginExtensionRequestWithInputItems:(NSArray *)items completion:(void (^)(id number))done;
- (void)cancelExtensionRequestWithIdentifier:(id)number;
@end
void PVUWarmNotices(void) {
    static BOOL asked;                           // once in a run of the app
    if (asked || !NSThread.isMainThread) return;
    asked = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        if ([status()[@"nseBuild"] isEqual:PVVersion()]) return;
        NSURL *at = [NSBundle.mainBundle.builtInPlugInsURL URLByAppendingPathComponent:@"NotificationServiceExtension.appex"];
        NSString *name = [NSBundle bundleWithURL:at].bundleIdentifier;
        Class kind = NSClassFromString(@"NSExtension");
        if (!name.length || ![kind respondsToSelector:@selector(extensionWithIdentifier:error:)]) { PVLog(@"push: warm none"); return; }
        static id extension;                     // kept while it runs
        @try {
            extension = [kind extensionWithIdentifier:name error:nil];
            if (![extension respondsToSelector:@selector(beginExtensionRequestWithInputItems:completion:)]) { PVLog(@"push: warm none"); return; }
            double now = NSDate.date.timeIntervalSince1970;
            tellExtension(^(NSMutableDictionary *told) { told[@"warm"] = @(now); });   // it closes itself again
            [NSThread sleepForTimeInterval:.4];
            [extension beginExtensionRequestWithInputItems:@[] completion:^(id number) {
                PVLog(@"push: warm started=%d", number != nil);
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                    @try {
                        if (number && [extension respondsToSelector:@selector(cancelExtensionRequestWithIdentifier:)]) [extension cancelExtensionRequestWithIdentifier:number];
                    } @catch (NSException *e) {}
                    PVLog(@"push: warm loaded=%d", [status()[@"nseBuild"] isEqual:PVVersion()]);
                });
            }];
        } @catch (NSException *e) { PVLog(@"push: warm none"); }
    });
}
NSString *PVUNoticeReport(void) {
    NSDictionary *d = status();
    NSMutableString *s = [NSMutableString stringWithString:@"\n=== Thông báo (không có tên hay nội dung) ===\n"];
    [s appendFormat:@"app group: %@\n", sharedRoot() ? @"có" : @"KHÔNG (tiện ích thông báo không đọc được dữ liệu của app)"];
    for (NSString *k in @[ @"nseLoaded", @"nseReceived", @"nseCallbacks", @"nseWithId", @"nseWithText", @"nseRewritten",
                           @"nseGid", @"nseGeneric", @"nseEmptyFallback", @"nseWords", @"nseTimeouts", @"nseQuieted", @"nseDropped", @"nseMerged", @"savedWithText", @"nseMediaSeen", @"nseMedia", @"nseLate" ])
        [s appendFormat:@"%@: %lu\n", k, (unsigned long)[d[k] unsignedLongValue]];
    NSDictionary *held = d[@"nseHeld"];
    if ([held isKindOfClass:NSDictionary.class] && held.count) {   // Zalo's own reasons for showing nothing, by number
        NSMutableArray *parts = [NSMutableArray array];
        for (NSString *k in [held.allKeys sortedArrayUsingSelector:@selector(compare:)])
            [parts addObject:[NSString stringWithFormat:@"%ld=%lu", (long)k.integerValue, (unsigned long)[held[k] unsignedLongValue]]];
        [s appendFormat:@"nseHeld: %@\n", [parts componentsJoinedByString:@" "]];
    }
    if ([d[@"stubText"] isKindOfClass:NSString.class] && [d[@"stubCount"] unsignedLongValue] >= 3)   // always the same words: nobody's message
        [s appendFormat:@"câu chung của Apple: \"%@\" ×%lu\n", d[@"stubText"], (unsigned long)[d[@"stubCount"] unsignedLongValue]];
    if ([d[@"mediaKeys"] isKindOfClass:NSArray.class]) [s appendFormat:@"trường ảnh/video/voice trong gói đẩy: %@\n", [d[@"mediaKeys"] componentsJoinedByString:@", "]];
    if ([d[@"nseBuild"] isKindOfClass:NSString.class] && [d[@"nseBuild"] length] < 12) [s appendFormat:@"nseBuild: %@\n", d[@"nseBuild"]];
    __block NSUInteger real = 0, stub = 0, own = 0;
    dispatch_semaphore_t got = dispatch_semaphore_create(0);
    [UNUserNotificationCenter.currentNotificationCenter getDeliveredNotificationsWithCompletionHandler:^(NSArray<UNNotification *> *list) {
        for (UNNotification *n in list) {
            if ([n.request.identifier hasPrefix:@"pv"]) own++;
            else if (PVIsGenericNotice(n.request.content.body)) stub++; else real++;
        }
        dispatch_semaphore_signal(got);
    }];
    if (dispatch_semaphore_wait(got, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC)) == 0)
        [s appendFormat:@"đang có trên máy: %lu có chữ, %lu không chữ, %lu do Zalỏ\n", (unsigned long)real, (unsigned long)stub, (unsigned long)own];
    // Whether iOS itself hides the words on the lock screen ("Hiển thị bản xem trước").
    __block NSInteger preview = -1;
    dispatch_semaphore_t asked = dispatch_semaphore_create(0);
    [UNUserNotificationCenter.currentNotificationCenter getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *n) {
        preview = n.showPreviewsSetting;
        dispatch_semaphore_signal(asked);
    }];
    dispatch_semaphore_wait(asked, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC));
    [s appendFormat:@"iPhone hiện bản xem trước: %@\n", preview == UNShowPreviewsSettingAlways ? @"luôn" : preview == UNShowPreviewsSettingWhenAuthenticated ? @"khi đã mở khoá"
        : preview == UNShowPreviewsSettingNever ? @"KHÔNG BAO GIỜ" : @"chưa rõ"];
    if (d[@"nseCanFilter"]) [s appendFormat:@"quyền lọc thông báo: %@\n", [d[@"nseCanFilter"] boolValue] ? @"còn" : @"không"];
    double at = [d[@"nseReceivedAt"] doubleValue];
    if (at > 0) [s appendFormat:@"lần nhận cuối: %@\n", PVLogStamp([NSDate dateWithTimeIntervalSince1970:at])];
    NSArray *keys = d[@"infoKeys"];
    if ([keys isKindOfClass:NSArray.class]) [s appendFormat:@"tên trường trong gói đẩy: %@\n", [keys componentsJoinedByString:@", "]];
    return s;
}

// Promotions still in Notification Center are cleared when Zalo is opened.
static void sweepPromos(void) {
    if (!PVMedia.shared.blockAds) return;
    UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
    [center getDeliveredNotificationsWithCompletionHandler:^(NSArray<UNNotification *> *list) {
        NSMutableArray *ids = [NSMutableArray array];
        for (UNNotification *n in list)
            if (PVIsPromoTitle(n.request.content.title)) [ids addObject:n.request.identifier];
        if (ids.count) [center removeDeliveredNotificationsWithIdentifiers:ids];
    }];
}

#pragma mark - Receipts

BOOL PVUDropReceipt(BOOL *isSeen) {
    if (*isSeen && PVXGhost()) *isSeen = NO;
    return !*isSeen && on(PVUKeyNoReceipt);
}

#pragma mark - In a chat

NSString *PVUExactTime(id item, NSString *zalo) {
    if (![zalo isKindOfClass:NSString.class] || !zalo.length || !on(PVUKeySeconds)) return zalo;
    id chat = [item respondsToSelector:@selector(chatEntity)] ? [item performSelector:@selector(chatEntity)] : nil;
    NSDate *at = [chat respondsToSelector:@selector(createdate)] ? [chat performSelector:@selector(createdate)] : nil;
    if (![at isKindOfClass:NSDate.class]) return zalo;
    static NSDateFormatter *format; static dispatch_once_t once;
    dispatch_once(&once, ^{
        format = [NSDateFormatter new];
        format.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];   // 24 hours on every phone
        format.dateFormat = @"HH:mm:ss";
    });
    return [format stringFromDate:at];
}

@interface PVUCopyTap : UITapGestureRecognizer
@end
@implementation PVUCopyTap
@end
@interface PVUCopier : NSObject
@end
@implementation PVUCopier
+ (void)tapped:(UITapGestureRecognizer *)tap {
    UIView *cell = tap.view;
    id chat = on(PVUKeyTapCopy) ? [PVAntiRecall entityOfCell:cell] : nil;
    SEL kind = NSSelectorFromString(@"mediatype");
    if (![chat respondsToSelector:kind] || ((unsigned long long (*)(id, SEL))objc_msgSend)(chat, kind) != 0) return;   // text only
    UIView *bubble = [cell respondsToSelector:@selector(menuButton)] ? [cell performSelector:@selector(menuButton)] : nil;
    if (![bubble isKindOfClass:UIView.class] || !CGRectContainsPoint(bubble.bounds, [tap locationInView:bubble])) return;
    NSString *words = [chat respondsToSelector:@selector(message)] ? [chat performSelector:@selector(message)] : nil;
    if (![words isKindOfClass:NSString.class] || !words.length || [PVAntiRecall isPlaceholder:words]) return;
    UIPasteboard.generalPasteboard.string = words;
    [PVBookUI toast:@"Đã chép tin nhắn"];
}
@end
void PVUTapCopy(UIView *cell) {
    static char key;
    if (!on(PVUKeyTapCopy) || objc_getAssociatedObject(cell, &key)) return;
    PVUCopyTap *tap = [[PVUCopyTap alloc] initWithTarget:PVUCopier.class action:@selector(tapped:)];
    tap.numberOfTapsRequired = 2;
    tap.cancelsTouchesInView = NO;
    tap.delaysTouchesEnded = NO;
    [cell addGestureRecognizer:tap];
    objc_setAssociatedObject(cell, &key, tap, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

#pragma mark - Hide the chat list

static char kMaskKey;
void PVUMaskInboxCell(UIView *cell) {
    UIVisualEffectView *mask = objc_getAssociatedObject(cell, &kMaskKey);
    if (!on(PVUKeyHideList)) {
        if (mask) { [mask removeFromSuperview]; objc_setAssociatedObject(cell, &kMaskKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        return;
    }
    UIView *host = [cell respondsToSelector:@selector(contentView)] ? [(UITableViewCell *)cell contentView] : cell;
    if (!mask) {
        mask = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
        mask.userInteractionEnabled = NO;   // taps still open the chat
        mask.clipsToBounds = YES;
        mask.tag = 0x505655;   // the row glass ignores this one
        mask.layer.cornerRadius = 16;
        objc_setAssociatedObject(cell, &kMaskKey, mask, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (mask.superview != host) [host addSubview:mask];
    else if (host.subviews.lastObject != mask) [host bringSubviewToFront:mask];
    mask.frame = CGRectInset(host.bounds, 8, 4);
    cell.accessibilityElementsHidden = YES;
}

#pragma mark - Screen awake and saving pictures

BOOL PVUKeepAwake(void) { return on(PVUKeyAwake); }

static void biggestPicture(UIView *v, UIWindow *w, UIImage **best, CGFloat *area, int depth) {
    if (depth > 14 || v.hidden || v.alpha < .05) return;
    if ([v isKindOfClass:UIImageView.class]) {
        UIImage *img = ((UIImageView *)v).image;
        CGRect r = CGRectIntersection([v convertRect:v.bounds toView:w], w.bounds);
        CGFloat shown = CGRectIsNull(r) ? 0 : r.size.width * r.size.height;
        if (img && !img.isSymbolImage && img.size.width * img.scale >= 120 && shown > *area && r.size.width >= w.bounds.size.width * .5) {
            *best = img; *area = shown;
        }
    }
    for (UIView *sub in v.subviews) biggestPicture(sub, w, best, area, depth + 1);
}
BOOL PVUSaveViewerPicture(UIViewController *viewer) {
    UIWindow *w = viewer.viewIfLoaded.window;
    if (!w || !PVMedia.shared.allowSave) return NO;
    UIImage *best = nil; CGFloat area = 0;
    biggestPicture(viewer.view, w, &best, &area, 0);
    if (!best) return NO;
    [PHPhotoLibrary.sharedPhotoLibrary performChanges:^{
        [PHAssetChangeRequest creationRequestForAssetFromImage:best];
    } completionHandler:^(BOOL ok, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [PVBookUI toast:ok ? @"Đã lưu vào Ảnh" : @"Chưa lưu được. Hãy cho phép Zalo thêm ảnh trong Cài đặt."];
        });
    }];
    return YES;
}

#pragma mark - Message sound

NSURL *PVUMessageSound(NSString *name, NSString *ext) {
    if (name.length != 9 || [name caseInsensitiveCompare:@"ChatSound"] != NSOrderedSame) return nil;
    if (ext.length && [ext caseInsensitiveCompare:@"wav"] != NSOrderedSame) return nil;
    if (!on(kSound)) return nil;
    NSURL *file = appSoundURL();
    return [NSFileManager.defaultManager fileExistsAtPath:file.path] ? file : nil;
}
// iOS only plays notification sounds that are PCM and under 30 seconds.
static BOOL storeSound(NSURL *source) {
    NSError *error = nil;
    AVAudioFile *input = [[AVAudioFile alloc] initForReading:source error:&error];
    if (!input || input.length <= 0) return NO;
    AVAudioFormat *format = input.processingFormat;
    AVAudioFrameCount frames = (AVAudioFrameCount)MIN((double)input.length, format.sampleRate * 29.0);
    AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:frames];
    if (!buffer || ![input readIntoBuffer:buffer frameCount:frames error:&error]) return NO;
    NSDictionary *settings = @{ AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @(format.sampleRate),
                                AVNumberOfChannelsKey: @(format.channelCount), AVLinearPCMBitDepthKey: @16,
                                AVLinearPCMIsFloatKey: @NO, AVLinearPCMIsBigEndianKey: @NO };
    NSURL *out = appSoundURL();
    [NSFileManager.defaultManager removeItemAtURL:out error:nil];
    AVAudioFile *output = [[AVAudioFile alloc] initForWriting:out settings:settings
                                                 commonFormat:format.commonFormat interleaved:format.isInterleaved error:&error];
    return output && [output writeFromBuffer:buffer error:&error];
}

#pragma mark - Choosing the message sound

@interface PVUSoundPicker : NSObject <UIDocumentPickerDelegate>
@property(nonatomic,copy) void (^done)(void);
@end
@implementation PVUSoundPicker
+ (instancetype)shared { static PVUSoundPicker *p; static dispatch_once_t once; dispatch_once(&once, ^{ p = [PVUSoundPicker new]; }); return p; }
- (void)open:(UIViewController *)from {
    UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[ UTTypeAudio ] asCopy:YES];
    p.delegate = self;
    [from presentViewController:p animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if (!urls.firstObject) return;
    if (!storeSound(urls.firstObject)) { [PVBookUI toast:@"Không đọc được tệp âm thanh này"]; return; }
    [prefs() setBool:YES forKey:kSound];
    PVUWriteOptions();
    if (self.done) self.done();
    [PVBookUI toast:@"Đã đặt âm báo tin nhắn"];
}
@end

BOOL PVUHasMessageSound(void) {
    return on(kSound) && [NSFileManager.defaultManager fileExistsAtPath:appSoundURL().path];
}
void PVUChooseMessageSound(UIViewController *from, void (^done)(void)) {
    PVUSoundPicker.shared.done = done;
    if (!PVUHasMessageSound()) { [PVUSoundPicker.shared open:from]; return; }
    UIAlertController *s = [UIAlertController alertControllerWithTitle:@"Âm báo tin nhắn" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [s addAction:[UIAlertAction actionWithTitle:@"Chọn tệp khác" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [PVUSoundPicker.shared open:from]; }]];
    [s addAction:[UIAlertAction actionWithTitle:@"Dùng âm mặc định của Zalo" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [prefs() setBool:NO forKey:kSound];
        PVUWriteOptions();
        if (done) done();
    }]];
    [s addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    // Hung on a whole screen, iOS 26 leaves it room for one line. A point in the middle will do.
    s.popoverPresentationController.sourceView = from.view;
    s.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(from.view.bounds), CGRectGetMidY(from.view.bounds), 1, 1);
    s.popoverPresentationController.permittedArrowDirections = 0;
    [from presentViewController:s animated:YES completion:nil];
}

#pragma mark - Start

typedef struct __SecTask *PVUSecTask;
extern PVUSecTask SecTaskCreateFromSelf(CFAllocatorRef allocator);
extern CFTypeRef SecTaskCopyValueForEntitlement(PVUSecTask task, CFStringRef entitlement, CFErrorRef *error);
BOOL PVUHasCloudKit(void) {
    static BOOL has;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        PVUSecTask task = SecTaskCreateFromSelf(NULL);
        if (!task) return;
        id value = CFBridgingRelease(SecTaskCopyValueForEntitlement(task, CFSTR("com.apple.developer.icloud-services"), NULL));
        id containers = CFBridgingRelease(SecTaskCopyValueForEntitlement(task, CFSTR("com.apple.developer.icloud-container-identifiers"), NULL));
        CFRelease(task);
        // CloudKit wants an array naming the service (a wildcard string also ends
        // the app) and, for the default container, at least one container.
        has = [value isKindOfClass:NSArray.class] &&
              ([value containsObject:@"CloudKit"] || [value containsObject:@"CloudKit-Anonymous"]) &&
              [containers isKindOfClass:NSArray.class] && [containers count] > 0;
        PVLog(@"zcloud: cloudkit=%d", has);
    });
    return has;
}

void PVUStart(void) {
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil
                                                     queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        if (on(PVUKeyAwake)) UIApplication.sharedApplication.idleTimerDisabled = YES;
        sweepPromos();
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            @autoreleasepool { PVUWriteOptions(); importPushed(); }
        });
    }];
}
