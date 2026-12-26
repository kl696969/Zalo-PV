// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
//
// This program is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later
// version. See the LICENSE file at the root of this repository.

#import "PVTile.h"
#import "PVMedia.h"
#import "PVOriginal.h"
#import "PVUtility.h"
#include <malloc/malloc.h>
#import "PVAlbum.h"
#import "PVClip.h"
#import "PVPreview.h"
#import "PVCallUI.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface PVMedia (HLS)
- (void)saveHLS:(NSURL *)url from:(UIButton *)button;
@end
@interface PVMedia (Private)
- (void)saveVideo:(NSURL *)url from:(UIButton *)button;
- (void)chooseClipFrom:(UIButton *)button;
- (void)pickMovie;
@end
#import "PVBookUI.h"
#import "PVLog.h"
#import <Photos/Photos.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import <objc/message.h>

NSString *const PVAdsKeyBlock = @"pvads.block";
NSString *const PVMediaKeySave = @"pvmedia.save";
NSString *const PVStoryKeyAnon = @"pvstory.anon";
NSString *const PVMediaKeyOriginal = @"pvmedia.original";
NSString *const PVLinkKeySafari = @"pvlink.safari";


static char kItemKey2, kCellDLKey, kFlashKey, kOriginalIconKey;

#pragma mark - Download feedback (like Facebook PV: no progress UI, a tick when done)

static void PVDownloadStarted(UIButton *b) {
    if (!b) return;
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ PVDownloadStarted(b); }); return; }
    b.enabled = NO; b.alpha = 0.45;
    objc_setAssociatedObject(b,&kFlashKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [b setImage:objc_getAssociatedObject(b,&kOriginalIconKey) forState:UIControlStateNormal];
}

static void PVDownloadFinished(UIButton *b, BOOL ok, NSString *message) {
    dispatch_async(dispatch_get_main_queue(), ^{
        b.enabled = YES; b.alpha = 1;
        UINotificationFeedbackGenerator *h = [UINotificationFeedbackGenerator new];
        [h notificationOccurred:ok ? UINotificationFeedbackTypeSuccess : UINotificationFeedbackTypeError];
        if (b) {
            NSObject *flash = [NSObject new];
            objc_setAssociatedObject(b,&kFlashKey,flash,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [b setImage:[UIImage systemImageNamed:ok ? @"checkmark" : @"xmark" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightBold]] forState:UIControlStateNormal];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (objc_getAssociatedObject(b,&kFlashKey) == flash)
                    [b setImage:objc_getAssociatedObject(b,&kOriginalIconKey) forState:UIControlStateNormal];
            });
        }
        if (message.length) [PVBookUI toast:message];
    });
}

/// Download button styled like Facebook PV's: a white glyph with a soft shadow,
/// no background, sized like the viewer's own header controls.
static UIButton *PVMakeDownloadButton(Class cls) {
    UIButton *b = [cls buttonWithType:UIButtonTypeCustom];
    b.frame = CGRectMake(0, 0, 40, 40);
    b.tintColor = UIColor.whiteColor;
    [b setImage:[UIImage systemImageNamed:@"arrow.down.to.line" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
    b.backgroundColor = UIColor.clearColor;
    b.imageView.contentMode = UIViewContentModeScaleAspectFit;
    b.layer.shadowColor = UIColor.blackColor.CGColor;
    b.layer.shadowOpacity = 0.55; b.layer.shadowRadius = 3; b.layer.shadowOffset = CGSizeZero;
    objc_setAssociatedObject(b,&kOriginalIconKey,[b imageForState:UIControlStateNormal],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    b.exclusiveTouch = YES;
    b.accessibilityLabel = @"Tải về";
    return b;
}

/// Right-hand header column, one row under the viewer's own top-right control.
static CGPoint PVDownloadSpot(UIView *host) {
    UIEdgeInsets s = host.window ? host.window.safeAreaInsets : host.safeAreaInsets;
    return CGPointMake(host.bounds.size.width - s.right - 26, MAX(s.top, 20) + 41 + 44);
}

@interface PVMedia () <UIDocumentPickerDelegate>
@end

@implementation PVMedia {
    NSSet<Class> *_adClasses;
    NSCache *_viewClasses;
    NSMutableArray<NSDictionary *> *_videos, *_clipChoices;
    BOOL _block, _save, _anon, _original, _safari;

}

+ (UIViewController *)videosController { return [NSClassFromString(@"PVVideosController") new]; }

+ (instancetype)shared {
    static PVMedia *m; static dispatch_once_t once;
    dispatch_once(&once, ^{ m = [PVMedia new]; });
    return m;
}

- (void)start {
    [NSUserDefaults.standardUserDefaults registerDefaults:@{ PVAdsKeyBlock: @YES, PVMediaKeySave: @YES, PVStoryKeyAnon: @YES, PVMediaKeyOriginal: @YES, PVLinkKeySafari: @YES }];
    _videos = [NSMutableArray array];
    _clipChoices = [NSMutableArray array];
    _block = [NSUserDefaults.standardUserDefaults boolForKey:PVAdsKeyBlock];
    _save = [NSUserDefaults.standardUserDefaults boolForKey:PVMediaKeySave];
    _anon = [NSUserDefaults.standardUserDefaults boolForKey:PVStoryKeyAnon];
    _original = [NSUserDefaults.standardUserDefaults boolForKey:PVMediaKeyOriginal];
    _safari = [NSUserDefaults.standardUserDefaults boolForKey:PVLinkKeySafari];
    [NSNotificationCenter.defaultCenter addObserverForName:NSUserDefaultsDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        self->_block = [NSUserDefaults.standardUserDefaults boolForKey:PVAdsKeyBlock];
        self->_save = [NSUserDefaults.standardUserDefaults boolForKey:PVMediaKeySave];
        self->_anon = [NSUserDefaults.standardUserDefaults boolForKey:PVStoryKeyAnon];
        self->_original = [NSUserDefaults.standardUserDefaults boolForKey:PVMediaKeyOriginal];
        self->_safari = [NSUserDefaults.standardUserDefaults boolForKey:PVLinkKeySafari];
    }];
    // Ad and promotion views in Zalo 26.12 (chat list banners, Nhật ký / Khám phá
    // feed ads, Video channel ads and sponsored comments).
    NSArray *names = @[
        @"AdsContentOverlayView", @"ZInstantFeedAdsView", @"ZAPromoteBanner", @"PromotionBubbleView", @"PromotionImageBubbleView",
        @"LocationOAAdsCell", @"GifAdsContentComponentController",
        @"_TtC8ZChannel16ZCHAdsBannerView", @"_TtC8ZChannel20ZCHCommentAdsBoxView", @"_TtC8ZChannel25ZCHNativeAdsContainerView",
        @"_TtC8ZChannel26ZCHCommentAdsContainerView", @"_TtC8ZChannel19ZCHNativeAdsBoxView", @"_TtC8ZChannel16ZCHAdsCTABoxView",
        @"_TtC8ZChannel23ZCHAdsCTAMessageBoxView", @"_TtC8ZChannel20ZCHAdsSponsorTagView", @"_TtC8ZChannel28ZCHPlayerCellVideoAdsCTAView",
        @"_TtC8ZChannel32ZCHPlayerCellPromotedCommentView", @"_TtC8ZChannel30ZCHLiveStreamPromoteBannerView",
        @"_TtC8ZChannel26ZCHLiveStreamPromotionView",
    ];
    NSMutableSet *set = [NSMutableSet set];
    for (NSString *n in names) { Class c = NSClassFromString(n); if (c) [set addObject:c]; }
    _adClasses = set;
    _viewClasses = [NSCache new]; _viewClasses.countLimit = 2048;
    PVLog(@"ads: %lu of %lu ad view classes found", (unsigned long)set.count, (unsigned long)names.count);
}

- (BOOL)blockAds { return _block; }
- (BOOL)allowSave { return _save; }
- (BOOL)anonStory { return _anon; }
- (BOOL)sendOriginal { return _original; }
- (BOOL)linksInSafari { return _safari; }

/// Zalo / VNG pages stay inside Zalo (log-in checks, Zalo Pay, mini apps, OA).
static BOOL PVIsZaloHost(NSString *host) {
    host = host.lowercaseString;
    if (!host.length) return YES;
    for (NSString *s in @[ @"zalo.me", @"zaloapp.com", @"zalo.vn", @"zalopay.vn", @"zalopay.com.vn", @"zadn.vn", @"zdn.vn",
                           @"zingmp3.vn", @"zing.vn", @"vng.com.vn", @"zaloweb.me", @"zalo.cloud", @"zaloplatforms.com", @"zalo.ai" ])
        if ([host isEqualToString:s] || [host hasSuffix:[@"." stringByAppendingString:s]]) return YES;
    return NO;
}

- (BOOL)openInSafariIfExternal:(id)u {
    if (!_safari || !u) return NO;
    NSURL *url = [u isKindOfClass:NSURL.class] ? u : ([u isKindOfClass:NSString.class] ? [NSURL URLWithString:[(NSString *)u stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]] : nil);
    NSString *scheme = url.scheme.lowercaseString;
    if (!([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) || PVIsZaloHost(url.host)) return NO;
    PVLog(@"links: open in Safari %@", url.host);
    dispatch_async(dispatch_get_main_queue(), ^{ [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil]; });
    return YES;
}

- (BOOL)isAdView:(UIView *)v {
    if (!_adClasses.count) return NO;
    Class cls = object_getClass(v);
    if (!cls) return NO;
    NSNumber *cached = [_viewClasses objectForKey:cls];
    if (cached) return cached.boolValue;
    BOOL matches = NO;
    for (Class c = cls; c && c != UIView.class; c = class_getSuperclass(c))
        if ([_adClasses containsObject:c]) { matches = YES; break; }
    [_viewClasses setObject:@(matches) forKey:cls];
    return matches;
}

#pragma mark - Videos

- (void)noteVideoURL:(NSURL *)url {
    if (!PVUsableMovieURL(url)) return;
    if ([@[@"wav",@"amr",@"caf",@"opus"] containsObject:url.pathExtension.lowercaseString]) return;
    @synchronized (self) {
        NSUInteger i = [_videos indexOfObjectPassingTest:^BOOL(NSDictionary *v, NSUInteger idx, BOOL *stop) {
            return [v[@"url"] isEqual:url];
        }];
        if (i != NSNotFound) [_videos removeObjectAtIndex:i];
        [_videos insertObject:@{ @"url": url, @"at": NSDate.date } atIndex:0];
        if (_videos.count > 15) [_videos removeLastObject];
    }
}

static NSInteger PVQualityScore(NSURL *u) {
    NSString *s = u.absoluteString.lowercaseString;
    NSInteger q = 0;
    if (u.isFileURL) q += 6;
    if ([s containsString:@"2160"] || [s containsString:@"4k"]) q += 8;
    if ([s containsString:@"1440"]) q += 7;
    if ([s containsString:@"1080"] || [s containsString:@"fhd"]) q += 6;
    if ([s containsString:@"720"]) q += 3;
    if ([s containsString:@"hd"]) q += 2;
    if ([s containsString:@"480"]) q -= 1;
    if ([s containsString:@"360"] || [s containsString:@"240"]) q -= 3;
    if ([s containsString:@".m3u8"]) q -= 20;
    return q;
}

static NSArray<NSURL *> *PVURLsOfItem(id item) {
    NSMutableArray *out = [NSMutableArray array];
    id urls = nil;
    @try { urls = [item valueForKey:@"mediaURLs"]; } @catch (NSException *e) {}
    if (![urls isKindOfClass:NSArray.class]) return out;
    for (id u in (NSArray *)urls) {
        id v = u;
        if (![v isKindOfClass:NSURL.class] && ![v isKindOfClass:NSString.class])
            for (NSString *k in @[ @"url", @"URL", @"mediaURL", @"urlString", @"link" ]) {
                @try { id x = [u valueForKey:k]; if (x) { v = x; break; } } @catch (NSException *e) {}
            }
        NSURL *url = [v isKindOfClass:NSURL.class] ? v : ([v isKindOfClass:NSString.class] ? ([v hasPrefix:@"/"] ? [NSURL fileURLWithPath:v] : [NSURL URLWithString:v]) : nil);
        if (url) [out addObject:url];
    }
    return out;
}

static NSURL *PVBestURL(NSArray<NSURL *> *urls) {
    NSURL *best = nil; NSInteger score = NSIntegerMin;
    for (NSURL *u in urls) { if (!PVUsableMovieURL(u)) continue; NSInteger s = PVQualityScore(u); if (s > score) { score = s; best = u; } }
    return best;
}

- (void)noteVideoItem:(id)item {
    NSURL *best = PVBestURL(PVURLsOfItem(item));
    if (best) [self noteVideoURL:best];
}

- (NSArray *)recentVideos { @synchronized (self) { return [_videos copy]; } }

- (void)pickMovie {
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:@[UTTypeMovie] asCopy:YES];
    picker.allowsMultipleSelection = NO;
    picker.delegate = self;
    PVPresentDetached(picker,nil);
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller { PVLog(@"clip: cancelled"); }

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *file = urls.firstObject;
    if (!file.isFileURL) { [PVBookUI toast:@"Không nhận được tệp video."]; return; }
    PVLog(@"clip: file");
    [PVBookUI toast:@"Đang lưu video vào Ảnh…"];
    PVSaveLocalMovie(file,NO,^(BOOL ok,NSString *message) {
        PVLog(@"album: %@",ok ? @"saved" : message);
        PVDownloadFinished(nil,ok,message);
    });
}

- (void)chooseClipFrom:(UIButton *)button {
    // A preloaded source is never proof of identity. Require explicit confirmation.
    NSMutableOrderedSet<NSURL *> *options = [NSMutableOrderedSet orderedSet];
    @synchronized (self) {
        for (NSDictionary *entry in _videos)
            if ([entry[@"at"] timeIntervalSinceNow] >= -120) [options addObject:entry[@"url"]];
        for (NSDictionary *entry in _clipChoices)
            if ([entry[@"at"] timeIntervalSinceNow] >= -300) [options addObject:entry[@"url"]];
    }
    if (options.count) {
        PVLog(@"clip: preview");
        __weak UIButton *anchor = button;
        PVPreview *preview = [[PVPreview alloc] initWithMovies:options.array onSelect:^(NSURL *chosen) {
            PVLog(@"clip: selected");
            [self saveVideo:chosen from:anchor];
        } onBrowse:^{ [self pickMovie]; }];
        PVPresentDetached([[UINavigationController alloc] initWithRootViewController:preview],button);
        return;
    }
    PVLog(@"clip: empty");
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Chưa nhận được nguồn video"
        message:@"Phát clip rồi thử lại. Nếu đã có tệp video gốc, bạn có thể chọn để lưu vào Ảnh."
        preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Chọn video từ Tệp" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self pickMovie];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    PVPresentDetached(sheet,button);
}

- (void)saveVideo:(NSURL *)url { [self saveVideo:url from:nil]; }

- (void)saveVideo:(NSURL *)url from:(UIButton *)button {
    if (!PVUsableMovieURL(url)) { [self chooseClipFrom:button]; return; }
    if (!url.isFileURL && [url.pathExtension.lowercaseString isEqualToString:@"m3u8"]) { [self saveHLS:url from:button]; return; }
    PVDownloadStarted(button);
    void (^toPhotos)(NSURL *,BOOL) = ^(NSURL *file, BOOL temporary) {
        PVSaveLocalMovie(file,temporary,^(BOOL ok,NSString *message) {
            PVLog(@"album: %@",ok ? @"saved" : message);
            PVDownloadFinished(button,ok,message);
        });
    };
    if (url.isFileURL) { toPhotos(url,NO); return; }
    [PVBookUI toast:@"Đang tải video…"];
    [[NSURLSession.sharedSession downloadTaskWithURL:url completionHandler:^(NSURL *tmp, NSURLResponse *resp, NSError *err) {
        NSString *type = resp.MIMEType.lowercaseString ?: @"";
        NSInteger code = [resp isKindOfClass:NSHTTPURLResponse.class] ? [(NSHTTPURLResponse *)resp statusCode] : 0;
        if (code != 200 || ![resp.URL.scheme.lowercaseString isEqualToString:@"https"]) {
            PVDownloadFinished(button,NO,@"Không tải được video. Kiểm tra mạng và mở lại video."); return;
        }
        if (!err && [type containsString:@"mpegurl"]) { [self saveHLS:resp.URL from:button]; return; }
        if (!tmp || err || [type hasPrefix:@"text/"] || [type containsString:@"json"]) {
            PVLog(@"video: download failed %ld", (long)err.code);
            PVDownloadFinished(button, NO, @"Không tải được video này");
            return;
        }
        NSString *ext = [type containsString:@"quicktime"] ? @"mov" :
            ([type containsString:@"mp2t"] || [url.pathExtension.lowercaseString isEqualToString:@"ts"] ? @"ts" : @"mp4");
        NSURL *dst = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:
                      [NSString stringWithFormat:@"ZaloPV-%@.%@", NSUUID.UUID.UUIDString, ext]];
        if (![NSFileManager.defaultManager moveItemAtURL:tmp toURL:dst error:nil]) {
            PVDownloadFinished(button,NO,@"Không đủ chỗ hoặc không ghi được tệp video."); return;
        }
        toPhotos(dst,YES);
    }] resume];
}
@end



#pragma mark - HLS (Zalo Video streams)

static NSData *PVFetchSync(NSURL *u, NSInteger *status) {
    __block NSData *out = nil; __block NSInteger code = 0;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:u];
    r.timeoutInterval = 30;
    if (![u.scheme.lowercaseString isEqualToString:@"https"]) return nil;
    NSURLSessionDataTask *task = [NSURLSession.sharedSession dataTaskWithRequest:r completionHandler:^(NSData *d, NSURLResponse *resp, NSError *e) {
        code = [resp isKindOfClass:NSHTTPURLResponse.class] ? [(NSHTTPURLResponse *)resp statusCode] : 0;
        if (!e && code == 200 && [resp.URL.scheme.lowercaseString isEqualToString:@"https"]) out = d;
        dispatch_semaphore_signal(sem);
    }];
    [task resume];
    if (dispatch_semaphore_wait(sem,dispatch_time(DISPATCH_TIME_NOW,45 * NSEC_PER_SEC))) {
        [task cancel]; if (status) *status = 0; return nil;
    }
    if (status) *status = code;
    return out;
}
static NSString *PVAttr(NSString *line, NSString *name) {
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:[NSString stringWithFormat:@"%@=(\"([^\"]*)\"|([^,]*))", name] options:0 error:nil];
    NSTextCheckingResult *m = [re firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];
    if (!m) return nil;
    NSRange r = [m rangeAtIndex:2].location != NSNotFound ? [m rangeAtIndex:2] : [m rangeAtIndex:3];
    return [line substringWithRange:r];
}
@implementation PVMedia (HLS)
- (void)saveHLS:(NSURL *)url from:(UIButton *)button {
    PVDownloadStarted(button);
    dispatch_async(dispatch_get_main_queue(), ^{ [PVBookUI toast:@"Đang tải các đoạn video…"]; });
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSURL *list = url;
        NSInteger code = 0;
        NSData *text = PVFetchSync(list, &code);
        NSString *body = text ? [[NSString alloc] initWithData:text encoding:NSUTF8StringEncoding] : nil;
        if (![body hasPrefix:@"#EXTM3U"]) { PVLog(@"clip: playlist failed"); PVDownloadFinished(button, NO, @"Không tải được danh sách video"); return; }
        if ([body containsString:@"#EXT-X-SESSION-KEY:"] || [body containsString:@"TYPE=AUDIO"]) {
            PVDownloadFinished(button,NO,@"Video được bảo vệ hoặc có âm thanh tách riêng. Hãy chọn tệp gốc."); return;
        }
        // Master playlist: pick the highest-bandwidth variant.
        if ([body containsString:@"#EXT-X-STREAM-INF"]) {
            NSArray *lines = [[body stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"] componentsSeparatedByString:@"\n"];
            long best = -1; NSURL *pick = nil;
            for (NSUInteger i = 0; i + 1 < lines.count; i++) {
                if (![lines[i] hasPrefix:@"#EXT-X-STREAM-INF"]) continue;
                long bw = [PVAttr(lines[i], @"BANDWIDTH") longLongValue];
                NSString *next = [lines[i + 1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
                if (bw > best && next.length && ![next hasPrefix:@"#"]) { best = bw; pick = [NSURL URLWithString:next relativeToURL:list].absoluteURL; }
            }
            if (!pick) { PVDownloadFinished(button, NO, @"Không đọc được video"); return; }
            list = pick;
            text = PVFetchSync(list, &code);
            body = text ? [[NSString alloc] initWithData:text encoding:NSUTF8StringEncoding] : nil;
            if (![body hasPrefix:@"#EXTM3U"]) { PVDownloadFinished(button, NO, @"Không tải được video"); return; }
        }
        if (![body containsString:@"#EXT-X-ENDLIST"] || [body containsString:@"BYTERANGE"] ||
            [body containsString:@"#EXT-X-DISCONTINUITY"] || [body containsString:@"#EXT-X-GAP"]) {
            PVDownloadFinished(button,NO,@"Chưa thể lưu trọn vẹn luồng này. Hãy chọn tệp gốc."); return;
        }
        NSMutableArray<NSURL *> *segs = [NSMutableArray array];
        NSURL *initURL = nil;
        for (NSString *raw in [body componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
            NSString *line = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if (!line.length) continue;
            if ([line hasPrefix:@"#EXT-X-MAP:"]) {
                if (initURL || segs.count) { PVDownloadFinished(button,NO,@"Không thể ghép các đoạn video khác định dạng."); return; }
                NSString *part = PVAttr(line,@"URI");
                initURL = part ? [NSURL URLWithString:part relativeToURL:list].absoluteURL : nil;
                if (![initURL.scheme.lowercaseString isEqualToString:@"https"]) {
                    PVDownloadFinished(button,NO,@"Dữ liệu đầu video không hợp lệ."); return;
                }
            } else if ([line hasPrefix:@"#EXT-X-KEY:"]) {
                if (![PVAttr(line,@"METHOD") isEqualToString:@"NONE"]) {
                    PVDownloadFinished(button,NO,@"Không lưu được video có bảo vệ."); return;
                }
            } else if (![line hasPrefix:@"#"]) {
                NSURL *part = [NSURL URLWithString:line relativeToURL:list].absoluteURL;
                if (![part.scheme.lowercaseString isEqualToString:@"https"] || segs.count >= 4096) {
                    PVDownloadFinished(button,NO,@"Danh sách video không hợp lệ."); return;
                }
                [segs addObject:part];
            }
        }
        if (!segs.count) { PVDownloadFinished(button, NO, @"Không đọc được video"); return; }
        BOOL fmp4 = initURL != nil || [@[ @"m4s", @"mp4" ] containsObject:segs.firstObject.pathExtension.lowercaseString];
        NSURL *dst = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:[NSString stringWithFormat:@"ZaloVideo-%@.%@", NSUUID.UUID.UUIDString, fmp4 ? @"mp4" : @"ts"]];
        [NSFileManager.defaultManager createFileAtPath:dst.path contents:nil attributes:nil];
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingToURL:dst error:nil];
        if (!fh) { PVDownloadFinished(button,NO,@"Không tạo được tệp video."); return; }
        if (initURL) [segs insertObject:initURL atIndex:0];
        BOOL complete = YES;
        NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 180;
        for (NSURL *segment in segs) {
            @autoreleasepool {
                if (NSProcessInfo.processInfo.systemUptime >= deadline) { complete = NO; break; }
                NSData *data = PVFetchSync(segment,NULL);
                if (!data.length || ![fh writeData:data error:nil]) { complete = NO; break; }
            }
        }
        if (!complete) {
            PVLog(@"clip: segment failed");
            [fh closeFile]; [NSFileManager.defaultManager removeItemAtURL:dst error:nil];
            PVDownloadFinished(button,NO,@"Không lưu đủ video. Kiểm tra mạng và dung lượng."); return;
        }
        [fh closeFile];
        PVSaveLocalMovie(dst,YES,^(BOOL ok,NSString *message) {
            PVLog(@"album: %@",ok ? @"saved" : message);
            PVDownloadFinished(button,ok,message);
        });
    });
}
@end

#pragma mark - Download button on viewers

static id PVKVm(id o, NSString *k) {
    if (!o || !k.length) return nil;
    @try { return [o valueForKeyPath:k]; } @catch (NSException *e) { return nil; }
}

static NSURL *PVURLFrom(id v) {
    if ([v isKindOfClass:NSURL.class]) return v;
    if (![v isKindOfClass:NSString.class] || ![v length]) return nil;
    NSString *s = v;
    if ([s hasPrefix:@"/"]) return [NSURL fileURLWithPath:s];
    NSURL *u = [NSURL URLWithString:s];
    return u.scheme ? u : nil;
}

/// The page on screen in a full-screen viewer: the one under the middle of the pager.
static UIView *PVCurrentPage(UIViewController *viewer) {
    id centre = PVKVm(viewer, @"centerPage");
    if ([centre isKindOfClass:UIView.class]) return centre;
    UIScrollView *pager = PVKVm(viewer, @"photoAlbumView");
    if (![pager isKindOfClass:UIScrollView.class]) return nil;
    CGPoint mid = CGPointMake(pager.contentOffset.x + pager.bounds.size.width / 2, pager.contentOffset.y + pager.bounds.size.height / 2);
    for (UIView *v in pager.subviews) if (!v.hidden && CGRectContainsPoint(v.frame, mid)) return v;
    return nil;
}

/// {video or photo URL} for the page's object, best quality first.
static NSDictionary *PVMediaOf(UIView *page) {
    NSMutableArray *objects = [NSMutableArray array];
    for (NSString *k in @[ @"pageObject", @"currentPageObject", @"pageController.currentPageObject", @"controller.currentPageObject", @"videoController.playbackItem", @"object" ]) {
        id o = PVKVm(page, k); if (o) [objects addObject:o];
    }
    NSArray *videoKeys = @[ @"localHDPlaybackURL", @"videoItem.localHDPlaybackURL", @"localPlaybackURL", @"MP4PlaybackURL", @"mediaItemSrcVideo",
                            @"story.videoItem.localHDPlaybackURL", @"story.videoItem.localPlaybackURL", @"story.videoItem.MP4PlaybackURL",
                            @"videoItem.localPlaybackURL", @"videoItem.MP4PlaybackURL", @"HLSPlaybackURL", @"story.videoItem.HLSPlaybackURL" ];
    NSArray *photoKeys = @[ @"localHDImageURL", @"remoteHDImageURL", @"assetHDImageURL", @"localFullImageURL", @"story.photoUrl", @"imageURL", @"photoUrl", @"object.imageURL" ];
    for (id o in objects) for (NSString *k in videoKeys) { NSURL *u = PVURLFrom(PVKVm(o, k)); if (u) return @{ @"video": u }; }
    for (id o in objects) for (NSString *k in photoKeys) { NSURL *u = PVURLFrom(PVKVm(o, k)); if (u) return @{ @"photo": u }; }
    return nil;
}

@interface PVDownloadButton : UIButton
@property (nonatomic, weak) UIViewController *viewer;
@end
@implementation PVDownloadButton
@end

static char kDLKey;

@implementation PVMedia (Viewer)
- (void)attachDownloadButtonTo:(UIViewController *)viewer {
    if (!viewer.viewIfLoaded.window) return;
    PVDownloadButton *b = objc_getAssociatedObject(viewer, &kDLKey);
    if (!b) {
        b = (PVDownloadButton *)PVMakeDownloadButton(PVDownloadButton.class);
        b.viewer = viewer;
        [b addTarget:self action:@selector(downloadTapped:) forControlEvents:UIControlEventTouchUpInside];
        objc_setAssociatedObject(viewer, &kDLKey, b, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIView *host = viewer.view;
    if (b.superview != host) [host addSubview:b];
    CGPoint target = PVDownloadSpot(host);
    if (!CGPointEqualToPoint(target,b.center)) b.center = target;
    if (host.subviews.lastObject != b) [host bringSubviewToFront:b];
}

- (void)downloadTapped:(PVDownloadButton *)b {
    UIViewController *viewer = b.viewer;
    UIView *page = PVCurrentPage(viewer);
    NSDictionary *media = PVMediaOf(page);
    if (!media) {
        // Nhật ký video viewer: the post's own video file.
        NSURL *u = PVURLFrom(PVKVm(viewer, @"feedItem.firstVideoMedia.mediaItemSrcVideo"))
                ?: PVURLFrom(PVKVm(viewer, @"fullView.videoURL")) ?: PVURLFrom(PVKVm(viewer, @"containerView.videoURL"));
        if (!u) { id item = PVKVm(viewer, @"playerView.player.contentVideo"); if (item) u = PVBestURL(PVURLsOfItem(item)); }
        if (u) media = @{ @"video": u };
    }
    PVLog(@"download: video=%d photo=%d", media[@"video"] != nil, media[@"photo"] != nil);
    if (media[@"video"]) { [self saveVideo:media[@"video"] from:b]; return; }
    if (media[@"photo"]) { [self savePhoto:media[@"photo"] from:b]; return; }
    // Avatar and cover viewers have no media item: save the picture on screen.
    if (![NSStringFromClass(viewer.class) containsString:@"Video"] &&
        ![page respondsToSelector:NSSelectorFromString(@"saveStoryToCameraRoll")] && PVUSaveViewerPicture(viewer)) return;
    // Fall back to Zalo's own savers (Zalo shows its own progress then).
    if ([viewer respondsToSelector:NSSelectorFromString(@"saveVideo")]) {
        ((void (*)(id, SEL))objc_msgSend)(viewer, NSSelectorFromString(@"saveVideo"));
        return;
    }
    if ([page respondsToSelector:NSSelectorFromString(@"saveStoryToCameraRoll")]) {
        ((void (*)(id, SEL))objc_msgSend)(page, NSSelectorFromString(@"saveStoryToCameraRoll"));
        return;
    }
    PVDownloadFinished(b, NO, @"Chưa lấy được ảnh/video này, đợi tải xong rồi bấm lại");
}


- (void)notePlayer:(id)player item:(id)item {
    id view = nil;
    @try { view = [player valueForKey:@"view"]; } @catch (NSException *e) {}
    if ([view isKindOfClass:UIView.class]) objc_setAssociatedObject(view, &kItemKey2, item, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static id PVFindItemIn(UIView *v, int depth) {
    if (!v.window || v.hidden || v.alpha < 0.01) return nil;
    if (depth && ([v isKindOfClass:UICollectionViewCell.class] || [v isKindOfClass:UITableViewCell.class])) return nil;
    id item = objc_getAssociatedObject(v, &kItemKey2);
    if (item && CGRectIntersectsRect([v convertRect:v.bounds toView:v.window],v.window.bounds)) return item;
    if (depth > 8) return nil;
    for (UIView *s in v.subviews) { id i = PVFindItemIn(s, depth + 1); if (i) return i; }
    return nil;
}

/// Zalo's own engines (ZFFMoviePlayer / ZAVMediaPlayer) about to play.
- (void)notePlayback:(id)player {
    NSMutableArray *urls = [NSMutableArray array];
    id item = PVKVm(player, @"contentVideo");
    if (item) [urls addObjectsFromArray:PVURLsOfItem(item)];
    NSURL *u = PVURLFrom(PVKVm(player, @"contentURL"));
    if (u) [urls addObject:u];
    id asset = PVKVm(player, @"asset") ?: PVKVm(player, @"player.currentItem.asset");
    if ([asset isKindOfClass:AVURLAsset.class]) [urls addObject:((AVURLAsset *)asset).URL];
    NSURL *best = PVBestURL(urls);
    if (!best) return;
    [self noteVideoURL:best];
    id view = PVKVm(player, @"view");
    if ([view isKindOfClass:UIView.class]) objc_setAssociatedObject(view, &kItemKey2, best, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

- (void)attachDownloadButtonToCell:(UIView *)cell {
    if (!self.allowSave || !cell.window) { [objc_getAssociatedObject(cell, &kCellDLKey) removeFromSuperview]; return; }
    UIButton *b = objc_getAssociatedObject(cell, &kCellDLKey);
    if (!b) {
        b = PVMakeDownloadButton(UIButton.class);
        b.accessibilityLabel = @"Tải video";
        [b addTarget:self action:@selector(cellDownloadTapped:) forControlEvents:UIControlEventTouchUpInside];
        objc_setAssociatedObject(cell, &kCellDLKey, b, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIView *host = [cell respondsToSelector:@selector(contentView)] ? [(UICollectionViewCell *)cell contentView] : cell;
    if (b.superview != host) [host addSubview:b];
    CGPoint target = PVDownloadSpot(host);
    if (!CGPointEqualToPoint(target,b.center)) b.center = target;
    if (host.subviews.lastObject != b) [host bringSubviewToFront:b];
}

#pragma mark - Current player only
// Do not walk arbitrary objects or Swift memory on a tap.
static NSURL *PVHTTP(id v) {
    NSURL *u = nil;
    if ([v isKindOfClass:NSURL.class]) u = v;
    else if ([v isKindOfClass:NSString.class] && [(NSString *)v hasPrefix:@"http"]) u = [NSURL URLWithString:v];
    if (![u.scheme hasPrefix:@"http"]) return nil;
    NSString *ext = u.pathExtension.lowercaseString;
    if ([@[ @"jpg", @"jpeg", @"png", @"webp", @"gif", @"json", @"js", @"css", @"html" ] containsObject:ext]) return nil;
    return u;
}

#pragma mark - Exact clip of a Zalo Video cell

// The cell keeps the clip it shows in its Swift stored property `video`
// (a ZCHVideo). Its offset comes from the runtime's ivar list, never a
// hard-coded layout, and every pointer is checked to be a live Objective-C
// object before use, so an unexpected layout yields "not found", not a crash.
static uintptr_t *gZClassPtrs; static unsigned gZClassCount;
static int PVZCmp(const void *a, const void *b) { uintptr_t x = *(const uintptr_t *)a, y = *(const uintptr_t *)b; return x < y ? -1 : x > y; }
BOOL PVIsLiveObject(void *p) {
    if (!p || ((uintptr_t)p & 7) || (intptr_t)p < 0x100000000LL || malloc_size(p) < 16) return NO;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class *list = objc_copyClassList(&gZClassCount);
        gZClassPtrs = malloc(sizeof(uintptr_t) * (gZClassCount + 1));
        for (unsigned i = 0; i < gZClassCount; i++) gZClassPtrs[i] = (uintptr_t)(__bridge void *)list[i];
        free(list);
        qsort(gZClassPtrs, gZClassCount, sizeof(uintptr_t), PVZCmp);
    });
    // Read the first word ourselves instead of asking the runtime: no objc call
    // touches the pointer until its class word is a known class. A Swift heap
    // object keeps its class pointer as is; an ObjC object may pack flags into
    // its isa, so the arm64 and arm64e class masks are tried too.
    uintptr_t word = *(const uintptr_t *)p;
    const uintptr_t candidates[3] = { word, word & 0x0000000ffffffff8ULL, word & 0x007ffffffffffff8ULL };
    for (int i = 0; i < 3; i++) {
        uintptr_t c = candidates[i];
        if (c && bsearch(&c, gZClassPtrs, gZClassCount, sizeof(uintptr_t), PVZCmp)) return YES;
    }
    return NO;
}
static id PVSwiftIvarObject(id o, const char *name) {
    for (Class c = object_getClass(o); c; c = class_getSuperclass(c)) {
        Ivar v = class_getInstanceVariable(c, name);
        if (!v) continue;
        ptrdiff_t off = ivar_getOffset(v);
        if (off < 8 || (size_t)off + 8 > malloc_size((__bridge void *)o)) return nil;
        void *p = *(void **)((uint8_t *)(__bridge void *)o + off);
        return PVIsLiveObject(p) ? (__bridge id)p : nil;
    }
    return nil;
}
// A Swift String is two words; long native strings keep UTF-8 at +32 in a
// heap object, bridged ones hold an NSString.
static NSString *PVSwiftString(const uint8_t *at) {
    uint64_t count = ((const uint64_t *)at)[0], obj = ((const uint64_t *)at)[1];
    if (obj & (1ULL << 61)) return nil;
    uint64_t ptr = obj & 0x0FFFFFFFFFFFFFFFULL;
    if (!ptr) return nil;
    if (obj & (1ULL << 62)) return PVIsLiveObject((void *)ptr) && [(__bridge id)(void *)ptr isKindOfClass:NSString.class] ? (__bridge NSString *)(void *)ptr : nil;
    uint64_t len = count & 0x0000FFFFFFFFFFFFULL;
    if (len < 12 || len > 4096 || ptr < 0x100000000ULL || malloc_size((void *)ptr) < len + 32) return nil;
    return [[NSString alloc] initWithBytes:(const void *)(ptr + 32) length:(NSUInteger)len encoding:NSUTF8StringEncoding];
}
static void PVModelURLs(void *obj, int depth, NSMutableArray<NSURL *> *out, NSMutableSet *seen) {
    if (!obj || depth > 3 || out.count > 20 || !PVIsLiveObject(obj)) return;
    NSValue *k = [NSValue valueWithPointer:obj];
    if ([seen containsObject:k]) return;
    [seen addObject:k];
    id o = (__bridge id)obj;
    if ([o isKindOfClass:NSString.class] || [o isKindOfClass:NSURL.class]) { NSURL *u = PVHTTP(o); if (u) [out addObject:u]; return; }
    if ([o isKindOfClass:UIView.class] || [o isKindOfClass:UIViewController.class] || [o isKindOfClass:CALayer.class] || [o isKindOfClass:UIImage.class]) return;
    size_t size = malloc_size(obj);
    if (strstr(class_getName(object_getClass(o)), "ContiguousArrayStorage")) {
        uint64_t cnt = *(uint64_t *)((uint8_t *)obj + 16);
        for (uint64_t i = 0; i < cnt && i < 8 && 32 + (i + 1) * 16 <= size; i++) { NSURL *u = PVHTTP(PVSwiftString((uint8_t *)obj + 32 + i * 16)); if (u) [out addObject:u]; }
        for (uint64_t i = 0; i < cnt && i < 8 && 32 + (i + 1) * 8 <= size; i++) PVModelURLs(*(void **)((uint8_t *)obj + 32 + i * 8), depth + 1, out, seen);
        return;
    }
    for (Class c = object_getClass(o); c && c != NSObject.class; c = class_getSuperclass(c)) {
        const char *name = class_getName(c);
        if (!strncmp(name, "NS", 2) || !strncmp(name, "UI", 2) || !strncmp(name, "_NS", 3)) break;
        unsigned n = 0; Ivar *iv = class_copyIvarList(c, &n);
        for (unsigned i = 0; i < n; i++) {
            ptrdiff_t off = ivar_getOffset(iv[i]);
            if (off < 8 || (size_t)off + 16 > size) continue;
            uint8_t *at = (uint8_t *)obj + off;
            NSURL *u = PVHTTP(PVSwiftString(at));
            if (u) { [out addObject:u]; continue; }
            PVModelURLs(*(void **)at, depth + 1, out, seen);
        }
        free(iv);
    }
}

- (void)noteZChannelImpl:(id)impl object:(id)obj from:(NSString *)where {
    // A previous player's event cannot identify the currently displayed cell.
}

- (void)noteZChannelPrecache:(id)url {
    NSURL *u = PVHTTP(url);
    if (!PVUsableMovieURL(u)) return;
    @synchronized (self) {
        // Replace the long-lived component lookup with a short playback list.
        NSIndexSet *old = [_clipChoices indexesOfObjectsPassingTest:^BOOL(NSDictionary *entry, NSUInteger idx, BOOL *stop) {
            return [entry[@"url"] isEqual:u] || [entry[@"at"] timeIntervalSinceNow] < -300;
        }];
        [_clipChoices removeObjectsAtIndexes:old];
        [_clipChoices insertObject:@{@"url":u,@"at":NSDate.date} atIndex:0];
        if (_clipChoices.count > 12) [_clipChoices removeLastObject];
    }
}


/// The clip this very cell shows: a playable URL stored in its ZCHVideo, or a
/// pre-loaded URL whose path carries that video's own id. Nil if unsure.
- (NSURL *)exactClipForCell:(UIView *)cell {
    if (!cell) return nil;
    id video = PVSwiftIvarObject(cell, "video");
    if (!video) return nil;
    NSMutableArray<NSURL *> *found = [NSMutableArray array];
    @try { PVModelURLs((__bridge void *)video, 0, found, [NSMutableSet set]); } @catch (NSException *e) {}
    NSMutableArray<NSURL *> *media = [NSMutableArray array];
    for (NSURL *u in found) if (PVUsableMovieURL(u) && [@[ @"m3u8", @"mp4", @"mov", @"m4v" ] containsObject:u.pathExtension.lowercaseString]) [media addObject:u];
    if (media.count) {
        // Highest rendition the model lists (paths carry /<height>/).
        NSURL *best = media.firstObject; NSInteger bestH = -1;
        for (NSURL *u in media) {
            NSInteger h = 0;
            for (NSString *part in u.pathComponents) if (part.integerValue >= 144 && part.integerValue <= 4320 && [part rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location == NSNotFound) h = part.integerValue;
            if (h > bestH) { bestH = h; best = u; }
        }
        PVLog(@"clip: exact model");
        return best;
    }
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    for (NSString *key in @[ @"encodedId", @"id" ]) {
        @try {
            if (![video respondsToSelector:NSSelectorFromString(key)]) continue;
            id v = [video valueForKey:key];
            NSString *s = [v isKindOfClass:NSNumber.class] ? [v stringValue] : ([v isKindOfClass:NSString.class] ? v : nil);
            if (s.length >= 6) [ids addObject:s];
        } @catch (NSException *e) {}
    }
    if (!ids.count) return nil;
    @synchronized (self) {
        // Pre-loaded sources first, then everything recently played.
        for (NSArray *list in @[ _clipChoices ?: @[], _videos ?: @[] ]) {
            for (NSDictionary *entry in list) {
                NSURL *u = entry[@"url"];
                if (!PVUsableMovieURL(u)) continue;
                for (NSString *part in u.pathComponents)
                    if ([ids containsObject:part] || [ids containsObject:part.stringByDeletingPathExtension]) { PVLog(@"clip: exact id"); return u; }
            }
        }
    }
    return nil;
}

- (void)cellDownloadTapped:(UIButton *)b {
    UIView *cell = b.superview;
    while (cell && ![cell isKindOfClass:UICollectionViewCell.class] && ![cell isKindOfClass:UITableViewCell.class]) cell = cell.superview;
    if (!b.enabled || !b.window) return;
    NSURL *exact = [self exactClipForCell:cell];
    if (exact) { [self saveVideo:exact from:b]; return; }
    BOOL ambiguous = NO;
    AVAsset *asset = PVCurrentAsset(cell ?: b.superview,&ambiguous);
    if (ambiguous) { PVLog(@"clip: ambiguous"); [self chooseClipFrom:b]; return; }
    if ([asset isKindOfClass:AVComposition.class]) {
        PVLog(@"clip: composition");
        PVDownloadStarted(b);
        [PVBookUI toast:@"Đang chuẩn bị video…"];
        PVSaveComposition((AVComposition *)asset,^(BOOL ok,NSString *message) {
            PVLog(@"album: %@",ok ? @"saved" : message);
            PVDownloadFinished(b,ok,message);
        });
        return;
    }
    NSURL *u = [asset isKindOfClass:AVURLAsset.class] ? ((AVURLAsset *)asset).URL : nil;
    if (asset && !PVUsableMovieURL(u)) { PVLog(@"clip: unsupported"); [self chooseClipFrom:b]; return; }
    if (u) { PVLog(@"clip: player"); [self saveVideo:u from:b]; return; }
    // Use the playback item already associated with the visible view.
    // Never depend on Swift field layout or infer identity from URL components.
    id item = PVFindItemIn(cell ?: b.superview,0);
    u = [item isKindOfClass:NSURL.class] ? item : (item ? PVBestURL(PVURLsOfItem(item)) : nil);
    if (PVUsableMovieURL(u)) { PVLog(@"clip: matched"); [self saveVideo:u from:b]; return; }
    PVLog(@"clip: unavailable");
    [self chooseClipFrom:b];
}

- (void)savePhoto:(NSURL *)url { [self savePhoto:url from:nil]; }

- (void)savePhoto:(NSURL *)url from:(UIButton *)button {
    NSString *scheme = url.scheme.lowercaseString;
    if (!url || !(url.isFileURL || [scheme isEqualToString:@"https"] || [scheme isEqualToString:@"http"])) {
        PVLog(@"album: photo failed (unusable address)");
        PVDownloadFinished(button, NO, @"Không tải được ảnh này");
        return;
    }
    PVDownloadStarted(button);
    void (^save)(NSData *) = ^(NSData *data) {
        UIImage *img = data.length ? [UIImage imageWithData:data] : nil;
        if (!img) { PVLog(@"album: photo failed (not an image, %lu bytes)", (unsigned long)data.length); PVDownloadFinished(button, NO, @"Không tải được ảnh này"); return; }
        if (![NSBundle.mainBundle.infoDictionary[@"NSPhotoLibraryAddUsageDescription"] length]) {
            PVDownloadFinished(button,NO,@"Bản cài thiếu mô tả quyền thêm ảnh."); return;
        }
        [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelAddOnly handler:^(PHAuthorizationStatus st) {
            if (st != PHAuthorizationStatusAuthorized && st != PHAuthorizationStatusLimited) {
                PVDownloadFinished(button, NO, @"Hãy cho Zalo quyền truy cập Ảnh trong Cài đặt");
                return;
            }
            [PHPhotoLibrary.sharedPhotoLibrary performChanges:^{
                PHAssetCreationRequest *r = [PHAssetCreationRequest creationRequestForAsset];
                [r addResourceWithType:PHAssetResourceTypePhoto data:data options:nil];
            } completionHandler:^(BOOL ok, NSError *e) {
                if (ok) PVLog(@"album: saved");
                else PVLog(@"album: photo failed (%@ %ld)", e.domain, (long)e.code);
                PVDownloadFinished(button, ok, ok ? @"Đã lưu ảnh vào Ảnh" : @"Không lưu được ảnh");
            }];
        }];
    };
    if (url.isFileURL) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{ save([NSData dataWithContentsOfURL:url]); });
        return;
    }
    [[NSURLSession.sharedSession dataTaskWithURL:url completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        NSInteger status = [r isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)r).statusCode : 200;
        NSString *mime = r.MIMEType.lowercaseString ?: @"";
        if (e || status < 200 || status >= 300 || (mime.length && ![mime hasPrefix:@"image/"] && ![mime isEqualToString:@"application/octet-stream"])) {
            PVLog(@"album: photo failed (http %ld, %@)", (long)status, e ? [NSString stringWithFormat:@"%@ %ld", e.domain, (long)e.code] : mime);
            PVDownloadFinished(button, NO, @"Không tải được ảnh này");
            return;
        }
        save(d);
    }] resume];
}
@end

#pragma mark - Screen

@interface PVVideosController : UITableViewController
@end
@implementation PVVideosController { NSArray *_items; }
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = @"Tải video & Story"; self.view.tintColor = PVBizOrange();
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Tệp"
        style:UIBarButtonItemStylePlain target:PVMedia.shared action:@selector(pickMovie)];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; _items = PVMedia.shared.recentVideos; [self.tableView reloadData]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 2; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 0 ? 5 : MAX(1, (NSInteger)_items.count); }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return s == 0 ? @"Story, ảnh, video Nhật ký" : @"Video vừa xem trong Zalo"; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s == 0) return @"Bật để ưu tiên Gốc trong album chat khi Zalo cho phép. Nếu tài khoản chưa có quyền gửi Gốc, album dùng HD. Ép gửi ảnh gốc: Zalo HD thu ảnh còn 2560 điểm ảnh; bật mục này thì ảnh giữ đủ độ phân giải của máy và gần như không nén, vẫn hiện là ảnh trong chat. Người nhận mở ảnh rồi chọn HD để xem bản lớn. Gửi lâu hơn và tốn dữ liệu hơn. Cần đúng từng byte thì dùng nút cặp, Gửi ảnh gốc (dạng tệp). Khi xem Story, ảnh hay video toàn màn hình sẽ có nút ⬇︎ để tải về Ảnh. Xem Story ẩn danh: người đăng không thấy bạn trong danh sách đã xem (bật trước khi mở Story; lượt xem đã gửi trước đó không gỡ được).";
    return @"Kiểm tra thời gian và nguồn trước khi chọn. Danh sách gần đây có thể chứa clip tải trước. Nút Tệp cho phép chọn video gốc để lưu vào Ảnh.";
}
- (void)safariToggled:(UISwitch *)sw { [NSUserDefaults.standardUserDefaults setBool:sw.on forKey:PVLinkKeySafari]; }
- (void)filesToggled:(UISwitch *)sw { PVOriginal.fullPhotos = sw.on; }
- (void)originalToggled:(UISwitch *)sw { [NSUserDefaults.standardUserDefaults setBool:sw.on forKey:PVMediaKeyOriginal]; }
- (void)anonToggled:(UISwitch *)sw { [NSUserDefaults.standardUserDefaults setBool:sw.on forKey:PVStoryKeyAnon]; }
- (void)saveToggled:(UISwitch *)sw { [NSUserDefaults.standardUserDefaults setBool:sw.on forKey:PVMediaKeySave]; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.textLabel.font = [UIFont systemFontOfSize:18 weight:UIFontWeightSemibold];
    c.detailTextLabel.font = [UIFont systemFontOfSize:14];
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    c.imageView.tintColor = PVBizOrange();
    if (ip.section == 0 && ip.row == 3) {
        c.textLabel.text = @"Ép gửi ảnh gốc";
        c.detailTextLabel.numberOfLines = 0;
        c.detailTextLabel.text = @"Gửi thành ảnh, đủ độ phân giải, không cần zCloud";
        c.imageView.image = PVTile(@"photo.stack.fill");
        UISwitch *sw = [UISwitch new]; sw.onTintColor = PVBizOrange();
        sw.on = PVOriginal.fullPhotos;
        [sw addTarget:self action:@selector(filesToggled:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw; c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    if (ip.section == 0 && ip.row == 4) {
        c.textLabel.text = @"Mở link bằng Safari";
        c.detailTextLabel.text = @"Link web ngoài mở ra Safari, trang của Zalo vẫn mở trong app";
        c.imageView.image = PVTile(@"safari.fill");
        UISwitch *sw = [UISwitch new]; sw.onTintColor = PVBizOrange();
        sw.on = PVMedia.shared.linksInSafari;
        [sw addTarget:self action:@selector(safariToggled:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw; c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    if (ip.section == 0 && ip.row == 2) {
        c.textLabel.text = @"Ưu tiên Gốc · zCloud";
        c.detailTextLabel.numberOfLines = 0;
        c.detailTextLabel.text = [PVOriginal cloudAvailable] ? @"Album hỗ trợ gửi Gốc khi bật" :
            @"Album chỉ có HD. Dùng nút cặp để gửi tệp gốc.";
        c.imageView.image = PVTile(@"photo.badge.checkmark");
        UISwitch *sw = [UISwitch new]; sw.onTintColor = PVBizOrange();
        sw.on = PVMedia.shared.sendOriginal;
        [sw addTarget:self action:@selector(originalToggled:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw; c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    if (ip.section == 0 && ip.row == 1) {
        c.textLabel.text = @"Xem Story ẩn danh";
        c.imageView.image = PVTile(@"eye.slash.fill");
        UISwitch *sw = [UISwitch new]; sw.onTintColor = PVBizOrange();
        sw.on = PVMedia.shared.anonStory;
        [sw addTarget:self action:@selector(anonToggled:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw; c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    if (ip.section == 0) {
        c.textLabel.text = @"Cho phép lưu Story, ảnh, video";
        c.imageView.image = PVTile(@"square.and.arrow.down.fill");
        UISwitch *sw = [UISwitch new]; sw.onTintColor = PVBizOrange();
        sw.on = PVMedia.shared.allowSave;
        [sw addTarget:self action:@selector(saveToggled:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw; c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    if (!_items.count) {
        c.textLabel.text = @"Chưa có video nào";
        c.detailTextLabel.text = @"Mở một video trong Zalo trước";
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    NSDictionary *v = _items[ip.row];
    NSDateFormatter *f = [NSDateFormatter new]; f.dateFormat = @"HH:mm:ss";
    c.textLabel.text = [NSString stringWithFormat:@"%@Video lúc %@", ip.row == 0 ? @"Mới nhất · " : @"", [f stringFromDate:v[@"at"]]];
    NSURL *u = v[@"url"];
    c.detailTextLabel.text = u.isFileURL ? @"Đã có trên máy" : u.host;
    c.imageView.image = PVTile(@"arrow.down.circle.fill");
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 1 && _items.count) {
        PVPreview *preview = [[PVPreview alloc] initWithMovies:@[_items[ip.row][@"url"]]
            onSelect:^(NSURL *url) { [PVMedia.shared saveVideo:url]; } onBrowse:^{ [PVMedia.shared pickMovie]; }];
        PVPresentDetached([[UINavigationController alloc] initWithRootViewController:preview],nil);
    }
}
@end

