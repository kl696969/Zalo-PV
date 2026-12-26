// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
#import "PVRemote.h"
#import "PVRemoteKey.h"
#import "PVLog.h"
#import <Security/Security.h>

FOUNDATION_EXPORT NSString *PVVersion(void);
NSString *const PVRemoteChanged = @"PVRemoteChanged";
static NSString *const kWhere = @"https://raw.githubusercontent.com/iOSVNNews/Zalo-PV/main/remote/zalo.txt";
static NSString *const kNoFetch = @"pvr.nofetch", *const kNext = @"pvr.next", *const kEarly = @"pvr.early";
static const NSUInteger kMost = 512 * 1024;
static NSUserDefaults *prefs(void) { return NSUserDefaults.standardUserDefaults; }

// Inside the dylib, so that it can be read without a network.
#ifdef __APPLE__
__asm__(".section __DATA,__pvremote\n.p2align 4\n.globl _pv_remote\n_pv_remote:\n.incbin \"" PV_REMOTE "\"\n.globl _pv_remote_end\n_pv_remote_end:\n.byte 0\n.text\n");
#else
__asm__(".section .rodata\n.globl pv_remote\npv_remote:\n.incbin \"" PV_REMOTE "\"\n.globl pv_remote_end\npv_remote_end:\n.byte 0\n.text\n");
#endif
extern const unsigned char pv_remote[], pv_remote_end[];

#pragma mark - Reading

static id kind(id thing, Class wanted) { return [thing isKindOfClass:wanted] ? thing : nil; }
static NSString *text(NSDictionary *from, NSString *key) { NSString *s = kind(from[key], NSString.class); return s.length ? s : nil; }
static NSArray<NSDictionary *> *list(NSDictionary *from, NSString *key) {
    NSMutableArray *out = [NSMutableArray array];
    for (id one in kind(from[key], NSArray.class)) if ([one isKindOfClass:NSDictionary.class]) [out addObject:one];
    return out;
}
static NSDictionary *parse(NSData *json) {
    NSDictionary *root = json.length ? kind([NSJSONSerialization JSONObjectWithData:json options:0 error:nil], NSDictionary.class) : nil;
    return [root[@"app"] isEqual:@"zalo"] && kind(root[@"so"], NSNumber.class) ? root : nil;
}
static NSData *unhex(NSString *hex) {
    NSMutableData *out = [NSMutableData data];
    for (NSUInteger i = 0; i + 2 <= hex.length; i += 2) {
        unsigned byte = 0;
        if (![[NSScanner scannerWithString:[hex substringWithRange:NSMakeRange(i, 2)]] scanHexInt:&byte]) return nil;
        uint8_t b = (uint8_t)byte;
        [out appendBytes:&b length:1];
    }
    return out;
}
// "iOSVN1 <signature>", a line break, then the JSON that was signed (ECDSA P-256 over SHA-256).
NSDictionary *PVRemoteOpen(NSData *file, NSString *key) {
    NSData *point = unhex(key);
    if (point.length != 65 || file.length < 16 || file.length > kMost) return nil;
    NSRange line = [file rangeOfData:[NSData dataWithBytes:"\n" length:1] options:0 range:NSMakeRange(0, MIN(file.length, (NSUInteger)256))];
    if (line.location == NSNotFound) return nil;
    NSString *head = [[NSString alloc] initWithData:[file subdataWithRange:NSMakeRange(0, line.location)] encoding:NSUTF8StringEncoding];
    if (![head hasPrefix:@"iOSVN1 "]) return nil;
    NSData *sign = [[NSData alloc] initWithBase64EncodedString:[head substringFromIndex:7] options:NSDataBase64DecodingIgnoreUnknownCharacters];
    NSData *json = [file subdataWithRange:NSMakeRange(NSMaxRange(line), file.length - NSMaxRange(line))];
    if (!sign.length || !json.length) return nil;
    SecKeyRef open = SecKeyCreateWithData((__bridge CFDataRef)point, (__bridge CFDictionaryRef)@{
        (__bridge id)kSecAttrKeyType: (__bridge id)kSecAttrKeyTypeECSECPrimeRandom,
        (__bridge id)kSecAttrKeyClass: (__bridge id)kSecAttrKeyClassPublic }, NULL);
    if (!open) return nil;
    BOOL good = SecKeyVerifySignature(open, kSecKeyAlgorithmECDSASignatureMessageX962SHA256, (__bridge CFDataRef)json, (__bridge CFDataRef)sign, NULL);
    CFRelease(open);
    return good ? parse(json) : nil;
}

#pragma mark - The copy in use

static NSURL *keptFile(void) {
    NSURL *home = [NSFileManager.defaultManager URLForDirectory:NSApplicationSupportDirectory inDomain:NSUserDomainMask appropriateForURL:nil create:YES error:nil];
    return [home URLByAppendingPathComponent:@"pvremote.txt"];
}
BOOL PVRemoteCan(void) { return [PV_REMOTE_KEY length] == 130; }
BOOL PVRemoteAllowed(void) { return PVRemoteCan() && ![prefs() boolForKey:kNoFetch]; }
static NSDictionary *current;
static NSDictionary *content(void) {
    @synchronized (NSJSONSerialization.class) {
        if (!current) {
            current = parse([NSData dataWithBytesNoCopy:(void *)pv_remote length:(NSUInteger)(pv_remote_end - pv_remote) freeWhenDone:NO]) ?: @{};
            NSDictionary *kept = PVRemoteAllowed() ? PVRemoteOpen([NSData dataWithContentsOfURL:keptFile()], PV_REMOTE_KEY) : nil;
            if ([kept[@"so"] integerValue] > [current[@"so"] integerValue]) current = kept;
        }
        return current;
    }
}
void PVRemoteTake(NSDictionary *given) { @synchronized (NSJSONSerialization.class) { current = given; } }
NSInteger PVRemoteNumber(void) { return [content()[@"so"] integerValue]; }
static void tell(void) { dispatch_async(dispatch_get_main_queue(), ^{ [NSNotificationCenter.defaultCenter postNotificationName:PVRemoteChanged object:nil]; }); }
void PVRemoteAllow(BOOL on) {
    [prefs() setBool:!on forKey:kNoFetch];
    [prefs() removeObjectForKey:kNext];
    PVRemoteTake(nil);
    tell();
}

#pragma mark - What it says

NSURL *PVRemoteLink(NSString *address) {
    NSURL *url = [address isKindOfClass:NSString.class] ? [NSURL URLWithString:address] : nil;
    NSString *host = url.host.lowercaseString, *path = url.path.lowercaseString ?: @"";
    if (![url.scheme isEqual:@"https"] || url.user || !host) return nil;
    if ([host isEqual:@"iosvn.com.vn"] || [host hasSuffix:@".iosvn.com.vn"]) return url;
    if ([host isEqual:@"github.com"] && [path hasPrefix:@"/iosvnnews/"]) return url;
    if ([host isEqual:@"t.me"] && ([path isEqual:@"/ioscrackvn"] || [path hasPrefix:@"/ioscrackvn/"])) return url;
    return nil;
}
NSURL *PVRemoteReportURL(void) {
    NSURL *url = PVRemoteLink(text(content(), @"bao_loi"));
    return [url.host.lowercaseString hasSuffix:@"iosvn.com.vn"] ? url : nil;
}
// "2026-12-24" once, "12-24" every year. A year may turn between the two.
static BOOL within(NSDictionary *one, NSDate *date) {
    static NSDateFormatter *write; static dispatch_once_t once;
    dispatch_once(&once, ^{
        write = [NSDateFormatter new];
        write.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        write.calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
        write.dateFormat = @"yyyy-MM-dd";
    });
    NSString *from = text(one, @"tu"), *to = text(one, @"den"), *day = [write stringFromDate:date];
    BOOL yearly = (from ?: to).length == 5;
    if (yearly) day = [day substringFromIndex:5];
    BOOL begun = !from || [day compare:from] != NSOrderedAscending, open = !to || [day compare:to] != NSOrderedDescending;
    return yearly && from && to && [from compare:to] == NSOrderedDescending ? begun || open : begun && open;
}
NSArray<NSDictionary *> *PVRemoteHelp(void) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *one in list(content(), @"hoi_dap")) if (text(one, @"hoi") && text(one, @"dap")) [out addObject:one];
    return out;
}
NSDictionary *PVRemoteNewer(void) {
    NSDictionary *new = kind(content()[@"ban_moi"], NSDictionary.class);
    NSString *version = text(new, @"ban");
    if (!version || [version compare:PVVersion() options:NSNumericSearch] != NSOrderedDescending) return nil;
    NSMutableArray *lines = [NSMutableArray array];
    for (id line in kind(new[@"moi"], NSArray.class)) if ([line isKindOfClass:NSString.class] && [line length]) [lines addObject:line];
    return @{ @"ban": version, @"moi": lines, @"link": PVRemoteLink(text(new, @"link")) ?: PVRemoteLink(@"https://github.com/iOSVNNews/Zalo-PV/releases") };
}
NSString *PVRemoteNotice(void) {
    NSDictionary *notice = kind(content()[@"thong_bao"], NSDictionary.class);
    return notice && within(notice, NSDate.date) ? text(notice, @"chu") : nil;
}
NSString *PVRemoteSeason(NSDate *date) {
    for (NSDictionary *one in list(content(), @"mua")) {
        NSString *set = text(one, @"bo");
        if (([set isEqual:@"12"] || [set isEqual:@"13"]) && (text(one, @"tu") && text(one, @"den")) && within(one, date)) return set;
    }
    return nil;
}
static NSDictionary *icon(NSString *name) {
    for (NSDictionary *one in list(content(), @"bieu_tuong")) if ([one[@"tep"] isEqual:name]) return one;
    return nil;
}
NSString *PVRemoteIconName(NSString *name) { return text(icon(name), @"ten"); }
BOOL PVRemoteIconShown(NSString *name, NSDate *date) { NSDictionary *one = icon(name); return !one || within(one, date); }

#pragma mark - Switching a faulty feature off

// Off, never on, and only these: what hides or locks something (Ẩn "Đã xem", Story ẩn danh, khoá trò
// chuyện) is not here, nobody's privacy is to end from afar. Each: the value that means off, its name.
static NSDictionary<NSString *, NSArray *> *switches(void) {
    static NSDictionary *all; static dispatch_once_t once;
    dispatch_once(&once, ^{ all = @{
        @"pvrc.enabled": @[ @NO, @"Chống thu hồi" ],
        @"pvrc.comments": @[ @NO, @"Giữ bình luận bị xoá" ],
        @"pvads.block": @[ @NO, @"Chặn quảng cáo" ],
        @"pvx.oaads.off": @[ @YES, @"Ẩn tin quảng cáo từ OA" ],
        @"pvai.auto": @[ @NO, @"AI tự trả lời khách" ],
        @"pvar.enabled": @[ @NO, @"Tự trả lời" ],
        @"pvdrv.on": @[ @NO, @"Google Drive kèm video, tệp, tin thoại" ],
        @"pvcr.enabled": @[ @NO, @"Ghi âm cuộc gọi" ],
        @"pvcr.video": @[ @NO, @"Ghi hình cuộc gọi video" ],
        @"pvcall.own": @[ @NO, @"Gọi Zalo không lẫn Messenger" ],
        @"pvnotify.awake": @[ @NO, @"Giữ chạy nền" ],
        @"pvmedia.save": @[ @NO, @"Tải ảnh, video, Story" ],
        @"pvmedia.original": @[ @NO, @"Gửi ảnh, video nguyên độ phân giải" ],
        @"pvx.appwall": @[ @NO, @"Hình nền cả ứng dụng" ],
        @"pvx.wall": @[ @NO, @"Hình nền khung chat" ],
        @"pvx.callwall": @[ @NO, @"Hình nền cuộc gọi" ],
        @"pvx.glass.inbox": @[ @NO, @"Kính ở danh sách" ],
        @"pvx.glass.header": @[ @NO, @"Kính ở đầu trang chat" ],
        @"pvx.glass.bubble": @[ @NO, @"Kính ở bong bóng tin nhắn" ],
        @"pvx.glass.composer": @[ @NO, @"Kính ở ô nhập tin nhắn" ],
        @"pvx.glass.ls": @[ @NO, @"Liquid LS" ],
        @"pvx.autoink": @[ @NO, @"Tự phối màu biểu tượng" ],
        @"pvx.accent": @[ @"", @"Màu nhấn" ],
        @"pvfont.family": @[ @"", @"Phông chữ riêng" ],
        @"pvx.faces": @[ @"off", @"Bộ biểu tượng cảm xúc" ],
        @"pvx.super.off": @[ @YES, @"Siêu cảm xúc" ],
        @"pvx.season": @[ @"off", @"Hiệu ứng theo mùa" ],
        @"pvbiz.floatbutton": @[ @NO, @"Nút cam trong khung chat" ],
        @"pvu.tapcopy": @[ @NO, @"Chạm hai lần để chép tin" ],
    }; });
    return all;
}
static NSArray<NSDictionary *> *faulty(void) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *one in list(content(), @"tat")) {
        NSString *from = text(one, @"tu"), *to = text(one, @"den"), *me = PVVersion();
        // Without a last version it would stay off in the build that mends it.
        if (!to || !text(one, @"khoa") || !switches()[one[@"khoa"]] || [me compare:to options:NSNumericSearch] == NSOrderedDescending ||
            (from && [me compare:from options:NSNumericSearch] == NSOrderedAscending)) continue;
        [out addObject:one];
    }
    return out;
}
// Laid over the person's own settings for this run (what comes from the command line is asked
// first), so theirs stay as they were and count again once the fault is mended.
static NSDictionary *laid;
static void lay(void) {
    NSMutableDictionary *off = [NSMutableDictionary dictionary];
    for (NSDictionary *one in faulty()) off[one[@"khoa"]] = switches()[one[@"khoa"]][0];
    if (!off.count && !laid.count) return;
    NSMutableDictionary *all = [[prefs() volatileDomainForName:NSArgumentDomain] mutableCopy] ?: [NSMutableDictionary dictionary];
    [all removeObjectsForKeys:laid.allKeys ?: @[]];
    [all addEntriesFromDictionary:off];
    @try {
        [prefs() removeVolatileDomainForName:NSArgumentDomain];
        [prefs() setVolatileDomain:all forName:NSArgumentDomain];
    } @catch (NSException *problem) { PVLog(@"remote: not laid, %@", problem.name); return; }
    laid = off;
    PVLog(@"remote: no=%ld off=%@", (long)PVRemoteNumber(), [off.allKeys componentsJoinedByString:@","]);
}
NSArray<NSDictionary *> *PVRemoteOff(void) {
    NSString *app = NSBundle.mainBundle.bundleIdentifier ?: NSProcessInfo.processInfo.processName;
    NSDictionary *own = [prefs() persistentDomainForName:app], *usual = [prefs() volatileDomainForName:NSRegistrationDomain];
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *one in faulty()) {
        NSString *key = one[@"khoa"];
        id off = switches()[key][0], mine = own[key] ?: usual[key];
        BOOL on = [off isKindOfClass:NSString.class] ? [mine isKindOfClass:NSString.class] && [mine length] && ![mine isEqual:off]
                                                     : [mine respondsToSelector:@selector(boolValue)] ? [mine boolValue] != [off boolValue] : [off boolValue];
        if (on) [out addObject:@{ @"khoa": key, @"ten": switches()[key][1], @"ly_do": text(one, @"ly_do") ?: @"Đang có lỗi, iOSVN tạm tắt để sửa.", @"xong": @(laid[key] != nil) }];
    }
    return out;
}

#pragma mark - Fetching

static void fetched(NSData *data, NSInteger status, void (^done)(NSString *, BOOL)) {
    NSString *problem = nil;
    BOOL fresh = NO;
    NSDictionary *new = nil;
    if (status == 404) problem = @"Chưa có nội dung trên máy chủ";
    else if (status != 200 || !data.length) problem = @"Không tải được, thử lại sau";
    else if (!(new = PVRemoteOpen(data, PV_REMOTE_KEY))) problem = @"Nội dung tải về không đúng chữ ký nên đã bỏ";
    else if (PVRemoteAllowed() && [new[@"so"] integerValue] > PVRemoteNumber()) {     // an older one, signed or not, is not taken
        fresh = YES;
        [data writeToURL:keptFile() options:NSDataWritingAtomic error:nil];
        PVRemoteTake(new);
    }
    [prefs() setDouble:NSDate.date.timeIntervalSince1970 + (problem ? 3600 : 6 * 3600) forKey:kNext];
    PVLog(@"remote: status=%ld no=%ld fresh=%d", (long)status, (long)PVRemoteNumber(), fresh);
    if (fresh) tell();
    if (done) dispatch_async(dispatch_get_main_queue(), ^{ done(problem, fresh); });
}
void PVRemoteCheck(void (^done)(NSString *problem, BOOL fresh)) {
    if (!PVRemoteAllowed()) { if (done) done(@"Đang tắt cập nhật nội dung", NO); return; }
    NSURLSessionConfiguration *plain = NSURLSessionConfiguration.ephemeralSessionConfiguration;      // no cookies, nothing kept
    plain.timeoutIntervalForResource = 20;
    NSMutableURLRequest *ask = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:kWhere] cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:15];
    [ask setValue:@"Zalo-iOSVN" forHTTPHeaderField:@"User-Agent"];
    NSURLSession *session = [NSURLSession sessionWithConfiguration:plain];
    [[session dataTaskWithRequest:ask completionHandler:^(NSData *data, NSURLResponse *response, __unused NSError *error) {
        fetched(data, [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0, done);
    }] resume];
    [session finishTasksAndInvalidate];
}
static void checkIfDue(void) {
    double next = [prefs() doubleForKey:kNext], now = NSDate.date.timeIntervalSince1970;
    if (next > now && next < now + 86400) return;       // the clock may have been set back
    PVRemoteCheck(nil);
}
void PVRemoteStart(void) {
    lay();
    if (!PVRemoteAllowed()) return;
    // Two starts in a row that did not last: ask for the switches now instead of later.
    NSInteger early = [prefs() integerForKey:kEarly];
    [prefs() setInteger:early + 1 forKey:kEarly];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [prefs() removeObjectForKey:kEarly]; });
    if (early >= 2) {
        PVLog(@"remote: %ld short runs, asking at once", (long)early);
        PVRemoteCheck(^(__unused NSString *problem, BOOL fresh) { if (fresh) lay(); });
    }
    [NSNotificationCenter.defaultCenter addObserverForName:@"UIApplicationDidEnterBackgroundNotification" object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *n) {
        [prefs() removeObjectForKey:kEarly];            // left, not fallen
    }];
    [NSNotificationCenter.defaultCenter addObserverForName:@"UIApplicationDidBecomeActiveNotification" object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *n) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ checkIfDue(); });
    }];
}
