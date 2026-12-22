// SPDX-License-Identifier: GPL-3.0-or-later
// PVAutoReplyPlus — Auto trả lời tin nhắn riêng (1-1) theo mẫu từ khoá (phiên bản đơn giản, độc lập).
//
// Các API nội bộ Zalo đã xác minh trực tiếp trên Zalo 261202.1 (arm64):
//   - Text : +[ChatSendHelper createTextChatEntitiesWithText:...] (qua PVAutoReply sendText:toThread:group:NO)
//   - Image: +[BMChatHelper sendImageData:imageSize:toThreadId:isGroup:trackingSource:]
//            encoding "B56@0:8@16{CGSize=dd}24@40B48i52"
//   - File : -[ChatDataManager handleSendFileAtURLs:toThreadId:isGroupCSC:referenceSrc:completion:]
//            encoding "v52@0:8@16@24B32q36@?44"
//   - Video: +[ChatDataManager sendMediaWithAssets:ownerId:toUserId:isSendToGroup:pickerQuality:fromPhotoScr:fromVideoScr:referenceSrc:completion:]
//            encoding "v76@0:8@16@24@32B40q44i52i56q60@?68"

#import "PVAutoReplyPlus.h"
#import "PVAutoReply.h"
#import "PVAntiRecall.h"
#import "PVBook.h"
#import "PVBookUI.h"
#import "PVLog.h"
#import "PVTile.h"
#import <Photos/Photos.h>
#import <PhotosUI/PhotosUI.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/message.h>
#import <objc/runtime.h>

NSString *const PVKeywordReplyKeyEnabled     = @"pvarp.enabled";
NSString *const PVKeywordReplyKeyAllowGroup  = @"pvarp.allowGroup";
NSString *const PVKeywordReplyKeyCooldownSec = @"pvarp.cooldownSec";
NSString *const PVKeywordReplyKeyDelaySec    = @"pvarp.delaySec";
NSString *const PVKeywordReplyKeyHoursOn     = @"pvarp.hours.on";
NSString *const PVKeywordReplyKeyHoursStart  = @"pvarp.hours.start";
NSString *const PVKeywordReplyKeyHoursEnd    = @"pvarp.hours.end";
NSString *const PVKeywordReplyKeyHoursDays   = @"pvarp.hours.days";

static const NSInteger kPVDelayRandom1to5 = -1;

static NSString *const kPVKRCancelledKey = @"pvarp.cancelled";
static NSString *const kItemsFile        = @"reply-items.json";
static NSString *const kLegacyTemplates  = @"reply-templates.json";
static NSString *const kLegacyRules      = @"reply-rules.json";
static NSString *const kMediaFolder      = @"reply-media";
static const NSUInteger kMaxAttachmentsPerItem = 5;
static const long long  kMaxAttachmentBytes    = 100LL * 1024LL * 1024LL; // 100 MB
static const double     kSendStepDelay         = 0.9;                     // giây giữa các phần

typedef NS_ENUM(NSInteger, PVMatchMode) {
    PVMatchContains = 0, // Chứa từ khoá
    PVMatchExact    = 1, // Khớp chính xác
    PVMatchPrefix   = 2, // Bắt đầu bằng
};

static NSUserDefaults *PVRPPrefs(void) { return NSUserDefaults.standardUserDefaults; }

static id PVRPGet(id obj, NSString *key) {
    SEL s = NSSelectorFromString(key);
    if (!obj || ![obj respondsToSelector:s]) return nil;
    @try { return [obj valueForKey:key]; } @catch (__unused NSException *e) { return nil; }
}

static NSString *PVRPClock(NSInteger minutes) {
    if (minutes < 0) minutes = 0;
    return [NSString stringWithFormat:@"%02ld:%02ld", (long)(minutes / 60) % 24, (long)(minutes % 60)];
}

static NSArray<NSString *> *PVRPDayNames(void) {
    return @[ @"CN", @"T2", @"T3", @"T4", @"T5", @"T6", @"T7" ];
}

static NSString *PVRPCooldownText(NSInteger sec) {
    if (sec <= 0) return @"Không chờ (0 giây)";
    if (sec < 60) return [NSString stringWithFormat:@"%ld giây", (long)sec];
    if (sec < 3600) return [NSString stringWithFormat:@"%ld phút", (long)(sec / 60)];
    return [NSString stringWithFormat:@"%ld giờ", (long)(sec / 3600)];
}

static NSString *PVRPDelayText(NSInteger sec) {
    if (sec < 0) return @"Ngẫu nhiên (1–5 giây)";
    if (sec <= 1) return @"1 giây";
    if (sec >= 5) return @"5 giây";
    return @"2 giây";
}

static NSString *PVRPFold(NSString *s) {
    NSString *f = [[s ?: @"" stringByFoldingWithOptions:NSDiacriticInsensitiveSearch | NSCaseInsensitiveSearch | NSWidthInsensitiveSearch
                                                 locale:[NSLocale localeWithLocaleIdentifier:@"vi_VN"]] lowercaseString];
    f = [f stringByReplacingOccurrencesOfString:@"đ" withString:@"d"];
    NSMutableString *out = [NSMutableString string];
    BOOL space = YES;
    for (NSUInteger i = 0; i < f.length; i++) {
        unichar c = [f characterAtIndex:i];
        if ([NSCharacterSet.alphanumericCharacterSet characterIsMember:c]) {
            [out appendFormat:@"%C", c];
            space = NO;
        } else if (!space) {
            [out appendString:@" "];
            space = YES;
        }
    }
    return [out stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
}

static NSString *PVRPSanitizeName(NSString *name) {
    NSString *base = [name lastPathComponent] ?: @"file";
    base = [base stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    base = [base stringByReplacingOccurrencesOfString:@"\\" withString:@"_"];
    base = [base stringByReplacingOccurrencesOfString:@".." withString:@"_"];
    base = [base stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!base.length) base = @"file";
    if (base.length > 120) {
        NSString *ext = base.pathExtension;
        NSString *stem = base.stringByDeletingPathExtension;
        NSUInteger keep = ext.length ? (119 - MIN(ext.length, (NSUInteger)20)) : 120;
        if (stem.length > keep) stem = [stem substringToIndex:keep];
        base = ext.length ? [stem stringByAppendingPathExtension:ext] : stem;
    }
    return base;
}

static NSString *PVRPMatchModeName(NSInteger mode) {
    switch (mode) {
        case PVMatchExact:  return @"Khớp chính xác";
        case PVMatchPrefix: return @"Bắt đầu bằng";
        default:            return @"Chứa từ khoá";
    }
}

static NSString *PVRPKindLabel(NSString *kind) {
    if ([kind isEqualToString:@"image"]) return @"Ảnh";
    if ([kind isEqualToString:@"video"]) return @"Video";
    return @"Tệp";
}

static NSString *PVRPKindSymbol(NSString *kind) {
    if ([kind isEqualToString:@"image"]) return @"photo.fill";
    if ([kind isEqualToString:@"video"]) return @"video.fill";
    return @"doc.fill";
}

static NSString *PVRPAttachmentBadge(NSArray *attachments) {
    if (!attachments.count) return @"Chỉ chữ";
    NSUInteger imgs = 0, vids = 0, files = 0;
    for (NSDictionary *a in attachments) {
        NSString *k = a[@"kind"];
        if ([k isEqualToString:@"image"]) imgs++;
        else if ([k isEqualToString:@"video"]) vids++;
        else files++;
    }
    NSMutableArray *parts = [NSMutableArray array];
    if (imgs)  [parts addObject:[NSString stringWithFormat:@"%lu ảnh", (unsigned long)imgs]];
    if (vids)  [parts addObject:[NSString stringWithFormat:@"%lu video", (unsigned long)vids]];
    if (files) [parts addObject:[NSString stringWithFormat:@"%lu tệp", (unsigned long)files]];
    return [parts componentsJoinedByString:@" · "];
}

static NSString *PVRPFormatBytes(long long bytes) {
    if (bytes <= 0) return @"";
    return [NSByteCountFormatter stringFromByteCount:bytes countStyle:NSByteCountFormatterCountStyleFile];
}

static NSMutableArray *PVRPMutableList(id raw) {
    if (![raw isKindOfClass:NSArray.class]) return [NSMutableArray array];
    NSData *d = [NSJSONSerialization dataWithJSONObject:raw options:0 error:nil];
    id m = d ? [NSJSONSerialization JSONObjectWithData:d options:NSJSONReadingMutableContainers | NSJSONReadingMutableLeaves error:nil] : nil;
    return [m isKindOfClass:NSMutableArray.class] ? m : [NSMutableArray array];
}

#pragma mark - Zalo native media/file senders (1-1 only)

static NSString *PVRPOwnerUid(void) {
    @try {
        Class cdm = NSClassFromString(@"ChatDataManager");
        SEL sharedSel = NSSelectorFromString(@"shared");
        SEL uidSel = NSSelectorFromString(@"userId");
        if (cdm && [cdm respondsToSelector:sharedSel]) {
            id mgr = ((id (*)(id, SEL))objc_msgSend)(cdm, sharedSel);
            if ([mgr respondsToSelector:uidSel]) {
                id uid = ((id (*)(id, SEL))objc_msgSend)(mgr, uidSel);
                if ([uid isKindOfClass:NSString.class] && [uid length]) return uid;
                if ([uid isKindOfClass:NSNumber.class]) return [(NSNumber *)uid stringValue];
            }
        }
        Class pfm = NSClassFromString(@"ProfileFlowManager");
        SEL pShared = NSSelectorFromString(@"sharedProfileFlowManager");
        SEL pEnt = NSSelectorFromString(@"myProfileEntity");
        if (pfm && [pfm respondsToSelector:pShared]) {
            id mgr = ((id (*)(id, SEL))objc_msgSend)(pfm, pShared);
            if ([mgr respondsToSelector:pEnt]) {
                id ent = ((id (*)(id, SEL))objc_msgSend)(mgr, pEnt);
                id uid = ent ? [ent valueForKey:@"userid"] : nil;
                if ([uid isKindOfClass:NSString.class] && [uid length]) return uid;
                if ([uid isKindOfClass:NSNumber.class]) return [(NSNumber *)uid stringValue];
            }
        }
    } @catch (NSException *e) {}
    return PVAntiRecall.shared.myUid;
}

static BOOL PVRPSendImageData(NSData *jpeg, CGSize size, NSString *thread, BOOL group) {
    if (!jpeg.length || !thread.length) return NO;
    Class helper = NSClassFromString(@"BMChatHelper");
    SEL sel = NSSelectorFromString(@"sendImageData:imageSize:toThreadId:isGroup:trackingSource:");
    Method m = helper ? class_getClassMethod(helper, sel) : NULL;
    const char *types = m ? method_getTypeEncoding(m) : NULL;
    if (!types || strcmp(types, "B56@0:8@16{CGSize=dd}24@40B48i52") != 0) {
        PVLog(@"kwreply: BMChatHelper signature mismatch");
        return NO;
    }
    @try {
        return ((BOOL (*)(id, SEL, id, CGSize, id, BOOL, int))objc_msgSend)(helper, sel, jpeg, size, thread, group, 0);
    } @catch (NSException *e) {
        PVLog(@"kwreply: sendImageData threw %@", e.name);
        return NO;
    }
}

static BOOL PVRPSendFileURL(NSURL *fileURL, NSString *thread, BOOL group) {
    if (!fileURL.isFileURL || !thread.length) return NO;
    if (![NSFileManager.defaultManager fileExistsAtPath:fileURL.path]) return NO;
    Class cdm = NSClassFromString(@"ChatDataManager");
    SEL sharedSel = NSSelectorFromString(@"shared");
    SEL sendSel = NSSelectorFromString(@"handleSendFileAtURLs:toThreadId:isGroupCSC:referenceSrc:completion:");
    if (!cdm || ![cdm respondsToSelector:sharedSel]) {
        PVLog(@"kwreply: ChatDataManager missing");
        return NO;
    }
    Method m = class_getInstanceMethod(cdm, sendSel);
    const char *types = m ? method_getTypeEncoding(m) : NULL;
    if (!types || strcmp(types, "v52@0:8@16@24B32q36@?44") != 0) {
        PVLog(@"kwreply: handleSendFileAtURLs signature mismatch");
        return NO;
    }
    @try {
        id mgr = ((id (*)(id, SEL))objc_msgSend)(cdm, sharedSel);
        if (!mgr) return NO;
        void (^done)(id) = ^(id errInfo) {
            if (errInfo) PVLog(@"kwreply: file callback info=%@", NSStringFromClass([errInfo class]));
        };
        ((void (*)(id, SEL, id, id, BOOL, long long, id))objc_msgSend)(
            mgr, sendSel, @[ fileURL ], thread, group, 0LL, done);
        return YES;
    } @catch (NSException *e) {
        PVLog(@"kwreply: handleSendFileAtURLs threw %@", e.name);
        return NO;
    }
}

static BOOL PVRPSendPHAsset(NSString *assetId, NSString *thread, BOOL group) {
    if (!assetId.length || !thread.length) return NO;
    PHAsset *asset = [PHAsset fetchAssetsWithLocalIdentifiers:@[ assetId ] options:nil].firstObject;
    if (!asset) {
        PVLog(@"kwreply: PHAsset not found");
        return NO;
    }
    Class itemCls = NSClassFromString(@"ZAAssetsItem");
    SEL initSel = NSSelectorFromString(@"initWithPHAsset:");
    Class cdm = NSClassFromString(@"ChatDataManager");
    SEL sendSel = NSSelectorFromString(@"sendMediaWithAssets:ownerId:toUserId:isSendToGroup:pickerQuality:fromPhotoScr:fromVideoScr:referenceSrc:completion:");
    if (!itemCls || ![itemCls instancesRespondToSelector:initSel] || !cdm) {
        PVLog(@"kwreply: ZAAssetsItem/ChatDataManager missing");
        return NO;
    }
    Method m = class_getClassMethod(cdm, sendSel);
    const char *types = m ? method_getTypeEncoding(m) : NULL;
    if (!types || strcmp(types, "v76@0:8@16@24@32B40q44i52i56q60@?68") != 0) {
        PVLog(@"kwreply: sendMediaWithAssets signature mismatch");
        return NO;
    }
    NSString *ownerId = PVRPOwnerUid();
    if (!ownerId.length) {
        PVLog(@"kwreply: ownerId empty");
        return NO;
    }
    @try {
        id item = ((id (*)(id, SEL, id))objc_msgSend)([itemCls alloc], initSel, asset);
        if (!item) return NO;
        void (^done)(id) = ^(id res) { (void)res; };
        ((void (*)(id, SEL, id, id, id, BOOL, long long, int, int, long long, id))objc_msgSend)(
            cdm, sendSel, @[ item ], ownerId, thread, group, 1LL, 0, 0, 0LL, done);
        return YES;
    } @catch (NSException *e) {
        PVLog(@"kwreply: sendMediaWithAssets threw %@", e.name);
        return NO;
    }
}

#pragma mark - Store & Engine

@interface PVAutoReplyPlus ()
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *items;
- (NSURL *)mediaDir;
- (NSURL *)fileURLForAttachment:(NSDictionary *)att;
- (void)removeMediaForAttachment:(NSDictionary *)att;
- (void)save;
- (void)note:(NSString *)line;
- (NSDictionary *)planForItem:(NSDictionary *)item label:(NSString *)label senderName:(NSString *)senderName;
- (NSDictionary *)storeImage:(UIImage *)image assetId:(NSString *)assetId;
- (NSDictionary *)storeFileAtURL:(NSURL *)src kind:(NSString *)kind assetId:(NSString *)assetId error:(NSString **)errorOut;
@end

@implementation PVAutoReplyPlus {
    BOOL _loaded;
    BOOL _loadFailed;
    NSMutableArray<NSString *> *_log;
    NSMutableOrderedSet<NSString *> *_handled;
    NSMutableSet<NSString *> *_pending;
    NSMutableDictionary<NSString *, NSNumber *> *_lastSent;
    NSMutableDictionary<NSString *, NSNumber *> *_recentBotTexts;
}

+ (instancetype)shared {
    static PVAutoReplyPlus *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        instance = [PVAutoReplyPlus new];
        [instance load];
    });
    return instance;
}

- (BOOL)enabled { return [PVRPPrefs() boolForKey:PVKeywordReplyKeyEnabled]; }
- (BOOL)replyInGroups { return [PVRPPrefs() boolForKey:PVKeywordReplyKeyAllowGroup]; }

- (void)disableKeywordReply {
    [PVRPPrefs() setBool:NO forKey:PVKeywordReplyKeyEnabled];
    [PVRPPrefs() setObject:NSUUID.UUID.UUIDString forKey:kPVKRCancelledKey];
    [self forgetCooldowns];
}

- (NSArray<NSString *> *)recentLog {
    @synchronized (self) { return [_log copy] ?: @[]; }
}

- (void)note:(NSString *)line {
    PVLog(@"kwreply: %@", line);
    NSString *stamp = [NSDateFormatter localizedStringFromDate:[NSDate date] dateStyle:NSDateFormatterNoStyle timeStyle:NSDateFormatterShortStyle];
    NSString *entry = [NSString stringWithFormat:@"%@  %@", stamp, line];
    @synchronized (self) {
        if (!_log) _log = [NSMutableArray array];
        [_log insertObject:entry atIndex:0];
        if (_log.count > 50) [_log removeLastObject];
    }
}

- (void)forgetCooldowns {
    @synchronized (self) {
        [_pending removeAllObjects];
        [_lastSent removeAllObjects];
        [_recentBotTexts removeAllObjects];
    }
}

- (BOOL)inActiveHours {
    NSUserDefaults *d = PVRPPrefs();
    if (![d boolForKey:PVKeywordReplyKeyHoursOn]) return YES;
    NSDateComponents *now = [NSCalendar.currentCalendar components:NSCalendarUnitWeekday | NSCalendarUnitHour | NSCalendarUnitMinute fromDate:NSDate.date];
    NSInteger m = now.hour * 60 + now.minute;
    NSInteger start = [d integerForKey:PVKeywordReplyKeyHoursStart];
    NSInteger end = [d integerForKey:PVKeywordReplyKeyHoursEnd];
    NSArray *days = [d arrayForKey:PVKeywordReplyKeyHoursDays] ?: @[];
    if (start == end) return [days containsObject:@(now.weekday)];
    if (start < end) return [days containsObject:@(now.weekday)] && m >= start && m < end;
    // Ca qua đêm (ví dụ 22:00–06:00)
    if (m >= start) return [days containsObject:@(now.weekday)];
    NSInteger yesterday = (now.weekday == 1) ? 7 : (now.weekday - 1);
    return m < end && [days containsObject:@(yesterday)];
}

- (NSString *)hoursSummary {
    NSUserDefaults *d = PVRPPrefs();
    if (![d boolForKey:PVKeywordReplyKeyHoursOn]) return @"24/7 (mọi lúc)";
    NSArray *days = [[d arrayForKey:PVKeywordReplyKeyHoursDays] ?: @[] sortedArrayUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
        NSInteger x = (a.integerValue == 1) ? 8 : a.integerValue;
        NSInteger y = (b.integerValue == 1) ? 8 : b.integerValue;
        return [@(x) compare:@(y)];
    }];
    NSMutableArray *names = [NSMutableArray array];
    for (NSNumber *n in days) {
        if (n.integerValue >= 1 && n.integerValue <= 7) [names addObject:PVRPDayNames()[n.integerValue - 1]];
    }
    NSString *dayStr = names.count == 7 ? @"Hàng ngày" : (names.count ? [names componentsJoinedByString:@" "] : @"chưa chọn ngày");
    return [NSString stringWithFormat:@"%@–%@ · %@",
            PVRPClock([d integerForKey:PVKeywordReplyKeyHoursStart]),
            PVRPClock([d integerForKey:PVKeywordReplyKeyHoursEnd]),
            dayStr];
}

- (NSString *)menuSummary {
    NSUInteger active = self.activeRuleCount;
    if (self.enabled) return [NSString stringWithFormat:@"Đang bật · %lu mẫu", (unsigned long)active];
    return active ? [NSString stringWithFormat:@"%lu mẫu", (unsigned long)active] : nil;
}

- (NSUInteger)templateCount { return _items.count; }

- (NSUInteger)activeRuleCount {
    NSUInteger n = 0;
    for (NSDictionary *it in _items) if ([it[@"enabled"] boolValue]) n++;
    return n;
}

- (NSURL *)baseDir {
    NSURL *docs = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *dir = [docs URLByAppendingPathComponent:@"PVBusiness" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

- (NSURL *)mediaDir {
    NSURL *dir = [self.baseDir URLByAppendingPathComponent:kMediaFolder isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

- (NSURL *)itemsURL          { return [self.baseDir URLByAppendingPathComponent:kItemsFile]; }
- (NSURL *)legacyTmplURL     { return [self.baseDir URLByAppendingPathComponent:kLegacyTemplates]; }
- (NSURL *)legacyRulesURL    { return [self.baseDir URLByAppendingPathComponent:kLegacyRules]; }

- (void)load {
    if (_loaded) return;
    _loaded = YES;
    _log = [NSMutableArray array];
    _handled = [NSMutableOrderedSet orderedSet];
    _pending = [NSMutableSet set];
    _lastSent = [NSMutableDictionary dictionary];
    _recentBotTexts = [NSMutableDictionary dictionary];

    [PVRPPrefs() registerDefaults:@{
        PVKeywordReplyKeyEnabled:     @NO,
        PVKeywordReplyKeyAllowGroup:  @NO,
        PVKeywordReplyKeyCooldownSec: @15,
        PVKeywordReplyKeyDelaySec:    @2,
        PVKeywordReplyKeyHoursOn:     @NO,
        PVKeywordReplyKeyHoursStart:  @480,
        PVKeywordReplyKeyHoursEnd:    @1320,
        PVKeywordReplyKeyHoursDays:   @[ @1, @2, @3, @4, @5, @6, @7 ],
    }];

    NSFileManager *fm = NSFileManager.defaultManager;
    if ([fm fileExistsAtPath:self.itemsURL.path]) {
        NSData *data = [NSData dataWithContentsOfURL:self.itemsURL];
        id obj = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if (![obj isKindOfClass:NSArray.class]) {
            _loadFailed = YES;
            PVLog(@"kwreply: cannot parse reply-items.json, refusing to overwrite");
        }
        _items = PVRPMutableList(obj);
        return;
    }

    // Tự động chuyển dữ liệu từ bản cũ (reply-rules.json + reply-templates.json).
    _items = [NSMutableArray array];
    BOOL hasLegacyT = [fm fileExistsAtPath:self.legacyTmplURL.path];
    BOOL hasLegacyR = [fm fileExistsAtPath:self.legacyRulesURL.path];
    if (hasLegacyT || hasLegacyR) {
        NSData *td = hasLegacyT ? [NSData dataWithContentsOfURL:self.legacyTmplURL] : nil;
        NSData *rd = hasLegacyR ? [NSData dataWithContentsOfURL:self.legacyRulesURL] : nil;
        NSArray *oldTemplates = td ? [NSJSONSerialization JSONObjectWithData:td options:0 error:nil] : @[];
        NSArray *oldRules = rd ? [NSJSONSerialization JSONObjectWithData:rd options:0 error:nil] : @[];
        if (![oldTemplates isKindOfClass:NSArray.class]) oldTemplates = @[];
        if (![oldRules isKindOfClass:NSArray.class]) oldRules = @[];

        NSMutableDictionary<NSString *, NSDictionary *> *byId = [NSMutableDictionary dictionary];
        for (NSDictionary *t in oldTemplates) {
            if ([t isKindOfClass:NSDictionary.class] && [t[@"id"] isKindOfClass:NSString.class]) {
                byId[t[@"id"]] = t;
            }
        }
        NSMutableSet<NSString *> *usedIds = [NSMutableSet set];
        for (NSDictionary *r in oldRules) {
            if (![r isKindOfClass:NSDictionary.class]) continue;
            NSString *tid = [r[@"templateId"] isKindOfClass:NSString.class] ? r[@"templateId"] : @"";
            NSDictionary *t = tid.length ? byId[tid] : nil;
            if (!t) continue;
            [usedIds addObject:tid];
            [_items addObject:[@{
                @"id": NSUUID.UUID.UUIDString,
                @"enabled": r[@"enabled"] ?: @YES,
                @"keywords": [r[@"keywords"] isKindOfClass:NSString.class] ? r[@"keywords"] : @"",
                @"matchMode": r[@"matchMode"] ?: @(PVMatchContains),
                @"text": [t[@"text"] isKindOfClass:NSString.class] ? t[@"text"] : @"",
                @"attachments": PVRPMutableList(t[@"attachments"]),
            } mutableCopy]];
        }
        // Chuyển cả các mẫu chưa gắn luật (ví dụ người dùng đã gõ từ khoá vào ô Tên mẫu ở bản cũ).
        for (NSDictionary *t in oldTemplates) {
            if (![t isKindOfClass:NSDictionary.class]) continue;
            NSString *tid = [t[@"id"] isKindOfClass:NSString.class] ? t[@"id"] : @"";
            if (tid.length && [usedIds containsObject:tid]) continue;
            NSString *kw = [t[@"title"] isKindOfClass:NSString.class] ? t[@"title"] : @"";
            if (!kw.length) continue;
            [_items addObject:[@{
                @"id": NSUUID.UUID.UUIDString,
                @"enabled": @YES,
                @"keywords": kw,
                @"matchMode": @(PVMatchContains),
                @"text": [t[@"text"] isKindOfClass:NSString.class] ? t[@"text"] : @"",
                @"attachments": PVRPMutableList(t[@"attachments"]),
            } mutableCopy]];
        }
        [self save];
        return;
    }

    // Dữ liệu ví dụ ban đầu khi cài mới hoàn toàn.
    [_items addObject:[@{
        @"id": NSUUID.UUID.UUIDString,
        @"enabled": @YES,
        @"keywords": @"giá, bao nhiêu, báo giá",
        @"matchMode": @(PVMatchContains),
        @"text": @"Chào {tên}, bạn gửi giúp mình ảnh hoặc mã sản phẩm để mình báo giá ngay nhé.",
        @"attachments": [NSMutableArray array],
    } mutableCopy]];
    [_items addObject:[@{
        @"id": NSUUID.UUID.UUIDString,
        @"enabled": @YES,
        @"keywords": @"stk, qr, chuyển khoản",
        @"matchMode": @(PVMatchContains),
        @"text": @"Mình gửi {tên} thông tin chuyển khoản nhé.",
        @"attachments": [NSMutableArray array],
    } mutableCopy]];
    [self save];
}

- (void)save {
    if (_loadFailed) return;
    NSDataWritingOptions opts = NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication;
    @try {
        NSData *data = [NSJSONSerialization dataWithJSONObject:_items options:NSJSONWritingPrettyPrinted error:nil];
        if (data) [data writeToURL:self.itemsURL options:opts error:nil];
    } @catch (NSException *e) {
        PVLog(@"kwreply: save failed %@", e.name);
    }
}

- (NSURL *)fileURLForAttachment:(NSDictionary *)att {
    NSString *rel = att[@"relPath"];
    if (![rel isKindOfClass:NSString.class] || !rel.length || [rel containsString:@".."]) return nil;
    NSURL *u = [self.mediaDir URLByAppendingPathComponent:rel];
    return [NSFileManager.defaultManager fileExistsAtPath:u.path] ? u : nil;
}

- (void)removeMediaForAttachment:(NSDictionary *)att {
    NSString *aid = att[@"id"];
    if (![aid isKindOfClass:NSString.class] || !aid.length || [aid containsString:@"/"] || [aid containsString:@".."]) return;
    NSURL *folder = [self.mediaDir URLByAppendingPathComponent:aid isDirectory:YES];
    [NSFileManager.defaultManager removeItemAtURL:folder error:nil];
}

- (NSDictionary *)storeImage:(UIImage *)image assetId:(NSString *)assetId {
    if (!image) return nil;
    CGFloat longest = MAX(image.size.width, image.size.height);
    CGFloat scale = longest > 1600 ? (1600.0 / longest) : 1.0;
    CGSize target = CGSizeMake(MAX(1, round(image.size.width * scale)), MAX(1, round(image.size.height * scale)));
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
    fmt.scale = 1;
    fmt.opaque = YES;
    UIImage *resized = [[[UIGraphicsImageRenderer alloc] initWithSize:target format:fmt] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [UIColor.whiteColor setFill];
        UIRectFill(CGRectMake(0, 0, target.width, target.height));
        [image drawInRect:CGRectMake(0, 0, target.width, target.height)];
    }];
    NSData *jpg = UIImageJPEGRepresentation(resized, 0.85);
    if (!jpg.length) return nil;

    NSString *aid = NSUUID.UUID.UUIDString;
    NSString *fname = [NSString stringWithFormat:@"anh-%@.jpg", [aid substringToIndex:6]];
    NSURL *folder = [self.mediaDir URLByAppendingPathComponent:aid isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil];
    NSURL *dst = [folder URLByAppendingPathComponent:fname];
    if (![jpg writeToURL:dst options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil]) {
        [NSFileManager.defaultManager removeItemAtURL:folder error:nil];
        return nil;
    }
    NSMutableDictionary *att = [@{
        @"id": aid,
        @"kind": @"image",
        @"name": fname,
        @"relPath": [aid stringByAppendingPathComponent:fname],
        @"size": @((long long)jpg.length),
    } mutableCopy];
    if (assetId.length) att[@"assetId"] = assetId;
    return att;
}

- (NSDictionary *)storeFileAtURL:(NSURL *)src kind:(NSString *)kind assetId:(NSString *)assetId error:(NSString **)errorOut {
    if (!src.isFileURL) {
        if (errorOut) *errorOut = @"Không đọc được đường dẫn tệp.";
        return nil;
    }
    BOOL scoped = [src startAccessingSecurityScopedResource];
    NSNumber *sizeVal = nil;
    [src getResourceValue:&sizeVal forKey:NSURLFileSizeKey error:nil];
    long long bytes = sizeVal.longLongValue;
    if (bytes > kMaxAttachmentBytes) {
        if (scoped) [src stopAccessingSecurityScopedResource];
        if (errorOut) *errorOut = @"Tệp quá lớn (tối đa 100 MB).";
        return nil;
    }

    NSString *aid = NSUUID.UUID.UUIDString;
    NSString *fname = PVRPSanitizeName(src.lastPathComponent);
    NSURL *folder = [self.mediaDir URLByAppendingPathComponent:aid isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil];
    NSURL *dst = [folder URLByAppendingPathComponent:fname];

    __block NSError *copyErr = nil;
    NSError *coordErr = nil;
    [[NSFileCoordinator new] coordinateReadingItemAtURL:src options:NSFileCoordinatorReadingWithoutChanges error:&coordErr byAccessor:^(NSURL *realURL) {
        [NSFileManager.defaultManager copyItemAtURL:realURL toURL:dst error:&copyErr];
    }];
    if (scoped) [src stopAccessingSecurityScopedResource];

    if (copyErr || coordErr || ![NSFileManager.defaultManager fileExistsAtPath:dst.path]) {
        [NSFileManager.defaultManager removeItemAtURL:folder error:nil];
        if (errorOut) *errorOut = @"Không sao chép được tệp vào ứng dụng.";
        return nil;
    }
    if (bytes <= 0) {
        bytes = [[NSFileManager.defaultManager attributesOfItemAtPath:dst.path error:nil][NSFileSize] longLongValue];
    }
    NSMutableDictionary *att = [@{
        @"id": aid,
        @"kind": kind ?: @"file",
        @"name": fname,
        @"relPath": [aid stringByAppendingPathComponent:fname],
        @"size": @(bytes),
    } mutableCopy];
    if (assetId.length) att[@"assetId"] = assetId;
    return att;
}

#pragma mark - Keyword matching & incoming hook

- (NSDictionary *)planForItem:(NSDictionary *)item label:(NSString *)label senderName:(NSString *)senderName {
    if (!item) return nil;
    NSString *rawText = [item[@"text"] isKindOfClass:NSString.class] ? item[@"text"] : @"";
    NSString *text = rawText.length ? [PVBook.shared fill:rawText name:senderName] : @"";
    NSArray *atts = [item[@"attachments"] isKindOfClass:NSArray.class] ? [item[@"attachments"] copy] : @[];
    if (!text.length && !atts.count) return nil;
    NSString *itemId = [item[@"id"] isKindOfClass:NSString.class] ? item[@"id"] : @"?";
    return @{
        @"itemId": itemId,
        @"label": label ?: (item[@"keywords"] ?: @"Mẫu"),
        @"text": text,
        @"attachments": atts,
    };
}

- (NSDictionary *)matchPlanForText:(NSString *)text senderName:(NSString *)senderName {
    NSString *msg = PVRPFold([text substringToIndex:MIN(text.length, (NSUInteger)4096)]);
    if (!msg.length) return nil;

    NSString *paddedMsg = [NSString stringWithFormat:@" %@ ", msg];
    NSDictionary *bestItem = nil;
    NSString *bestKw = nil;
    NSUInteger bestScore = 0;

    for (NSDictionary *item in _items) {
        if (![item[@"enabled"] boolValue]) continue;
        NSString *rawTxt = [item[@"text"] isKindOfClass:NSString.class] ? item[@"text"] : @"";
        NSArray *atts = [item[@"attachments"] isKindOfClass:NSArray.class] ? item[@"attachments"] : @[];
        if (!rawTxt.length && !atts.count) continue;

        NSInteger mode = [item[@"matchMode"] integerValue];
        NSString *kws = [item[@"keywords"] isKindOfClass:NSString.class] ? item[@"keywords"] : @"";
        for (NSString *part in [kws componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@",;\n"]]) {
            NSString *key = PVRPFold(part);
            if (!key.length) continue;
            BOOL matched = NO;
            NSUInteger score = 0;
            if (mode == PVMatchExact) {
                if ([msg isEqualToString:key]) { matched = YES; score = 10000 + key.length; }
            } else if (mode == PVMatchPrefix) {
                if ([msg isEqualToString:key] || [msg hasPrefix:[key stringByAppendingString:@" "]]) {
                    matched = YES; score = 5000 + key.length;
                }
            } else {
                NSString *paddedKey = [NSString stringWithFormat:@" %@ ", key];
                if ([paddedMsg containsString:paddedKey]) { matched = YES; score = key.length; }
            }
            if (matched && score > bestScore) {
                bestScore = score;
                bestItem = item;
                bestKw = [part stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            }
        }
    }

    if (!bestItem) return nil;
    NSString *label = [NSString stringWithFormat:@"khớp \"%@\"", bestKw ?: @""];
    return [self planForItem:bestItem label:label senderName:senderName];
}

- (NSString *)previewForText:(NSString *)text {
    NSDictionary *plan = [self matchPlanForText:text senderName:@"Khách"];
    if (!plan) return @"Không khớp mẫu từ khoá nào — bot sẽ giữ im lặng.";
    NSMutableString *out = [NSMutableString stringWithFormat:@"[%@]", plan[@"label"]];
    NSString *body = plan[@"text"];
    if (body.length) [out appendFormat:@"\n\n%@", body];
    NSArray *atts = plan[@"attachments"];
    if (atts.count) {
        [out appendString:@"\n\nĐính kèm:"];
        for (NSDictionary *a in atts) {
            [out appendFormat:@"\n• [%@] %@", PVRPKindLabel(a[@"kind"]), a[@"name"] ?: @"?"];
        }
    }
    return out;
}

- (BOOL)handleIncomingChat:(id)chat {
    if (!self.enabled || !chat) return NO;

    // Chốt an toàn runtime: không bao giờ chạy đồng thời với Tin nhắn vắng mặt.
    if ([PVRPPrefs() boolForKey:PVReplyKeyEnabled]) {
        [PVRPPrefs() setBool:NO forKey:PVReplyKeyEnabled];
        [PVRPPrefs() setObject:NSUUID.UUID.UUIDString forKey:@"pvar.cancelled"];
        [self note:@"đã tự tắt Tin nhắn vắng mặt (không chạy đồng thời)"];
    }

    NSString *thread = PVRPGet(chat, @"threadId");
    NSString *from = PVRPGet(chat, @"fuid");
    if ([thread isKindOfClass:NSNumber.class]) thread = [(NSNumber *)thread stringValue];
    if ([from isKindOfClass:NSNumber.class]) from = [(NSNumber *)from stringValue];

    if (![thread isKindOfClass:NSString.class] || !thread.length || ![from isKindOfClass:NSString.class] || from.length < 3 || [from hasPrefix:@"-"]) return NO;

    // Bỏ qua tuyệt đối tin của chính mình (cả 1-1 lẫn nhóm).
    if ([PVRPGet(chat, @"_isRecallDelByMySelf") boolValue] ||
        [PVRPGet(chat, @"isSend") boolValue] ||
        [PVRPGet(chat, @"isOut") boolValue]) return NO;

    NSString *myUid = PVRPOwnerUid();
    if (myUid.length && [from isEqualToString:myUid]) return NO;

    BOOL group = [PVRPGet(chat, @"isGroup") boolValue];
    if (group) {
        if (!self.replyInGroups) return NO;
        // Trong nhóm bắt buộc biết chính xác UID của mình để tránh tự trả lời vòng lặp.
        if (!myUid.length || [from isEqualToString:thread]) return NO;
    } else {
        if (![thread isEqualToString:from]) return NO;
    }

    // Kiểm tra nội dung TRƯỚC khi đưa vào _handled để tránh nuốt mất tin khi preInsert chưa có chữ.
    NSString *text = PVRPGet(chat, @"message");
    if (![text isKindOfClass:NSString.class]) text = @"";
    NSString *trimmed = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!trimmed.length) return NO;

    // Bỏ qua nếu trùng đúng nội dung bot vừa gửi vào hội thoại này trong 20 giây (chống vòng lặp).
    NSString *bkey = [NSString stringWithFormat:@"%@|%@", thread, PVRPFold(trimmed)];
    @synchronized (self) {
        NSNumber *sentAt = _recentBotTexts[bkey];
        if (sentAt && NSDate.date.timeIntervalSince1970 - sentAt.doubleValue < 20.0) return NO;
    }

    long long gid = [PVRPGet(chat, @"globalId") longLongValue];
    long long cid = [PVRPGet(chat, @"clientId") longLongValue];
    NSString *mkey = (gid || cid)
        ? [NSString stringWithFormat:@"%@|%lld|%lld", thread, gid, cid]
        : [NSString stringWithFormat:@"%@|%@|%lu", thread, PVRPGet(chat, @"ts"), (unsigned long)trimmed.hash];

    @synchronized (self) {
        if ([_handled containsObject:mkey]) return NO;
        [_handled addObject:mkey];
        if (_handled.count > 300) [_handled removeObjectAtIndex:0];
    }

    NSString *who = PVRPGet(chat, @"dName");
    if (![who isKindOfClass:NSString.class] || !who.length) who = PVRPGet(chat, @"senderName");
    if (![who isKindOfClass:NSString.class] || !who.length) who = PVRPGet(chat, @"displayname");
    if (![who isKindOfClass:NSString.class] || !who.length) who = from;
    NSString *whoLog = group ? [@"[Nhóm] " stringByAppendingString:who] : who;

    double ts = [PVRPGet(chat, @"ts") doubleValue];
    double secs = ts > 1e12 ? ts / 1000.0 : ts;
    if (secs > 0 && NSDate.date.timeIntervalSince1970 - secs > 300) {
        [self note:[NSString stringWithFormat:@"bỏ qua %@: tin cũ", whoLog]];
        return NO;
    }

    if (![self inActiveHours]) {
        [self note:[NSString stringWithFormat:@"bỏ qua %@: ngoài khung giờ hoạt động", whoLog]];
        return NO;
    }

    NSDictionary *plan = [self matchPlanForText:trimmed senderName:who];
    if (!plan) {
        NSString *snip = trimmed.length > 32 ? [[trimmed substringToIndex:32] stringByAppendingString:@"…"] : trimmed;
        [self note:[NSString stringWithFormat:@"tin từ %@: \"%@\" (không khớp từ khoá)", whoLog, snip]];
        return NO;
    }

    NSString *itemId = [plan[@"itemId"] isKindOfClass:NSString.class] ? plan[@"itemId"] : @"";
    NSString *rkey = [NSString stringWithFormat:@"%@|%@", thread, itemId];
    double cooldownSec = MAX(0.0, [PVRPPrefs() doubleForKey:PVKeywordReplyKeyCooldownSec]);
    double now = NSDate.date.timeIntervalSince1970;

    @synchronized (self) {
        if ([_pending containsObject:rkey]) {
            [self note:[NSString stringWithFormat:@"bỏ qua %@: đang chờ gửi (%@)", whoLog, plan[@"label"] ?: @""]];
            return YES;
        }
        double prev = [_lastSent[rkey] doubleValue];
        if (cooldownSec > 0 && prev > 0 && now - prev < cooldownSec) {
            [self note:[NSString stringWithFormat:@"bỏ qua lặp: %@ (%@)", whoLog, plan[@"label"] ?: @""]];
            return YES;
        }
        [_pending addObject:rkey];
    }

    NSString *generation = [PVRPPrefs() stringForKey:kPVKRCancelledKey] ?: @"";
    NSInteger delayCfg = [PVRPPrefs() integerForKey:PVKeywordReplyKeyDelaySec];
    double delaySec = (delayCfg < 0)
        ? (1.0 + (double)arc4random_uniform(4001) / 1000.0)
        : (delayCfg <= 0 ? 0.5 : (double)delayCfg);

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delaySec * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        @synchronized (self) { [self->_pending removeObject:rkey]; }
        if (!self.enabled) return;
        if (group && !self.replyInGroups) return;
        NSString *curGen = [PVRPPrefs() stringForKey:kPVKRCancelledKey] ?: @"";
        if (![generation isEqualToString:curGen]) return;
        if (![self inActiveHours]) {
            [self note:[NSString stringWithFormat:@"không gửi %@: vừa hết khung giờ hoạt động", whoLog]];
            return;
        }
        @synchronized (self) {
            self->_lastSent[rkey] = @(NSDate.date.timeIntervalSince1970);
        }
        [self note:[NSString stringWithFormat:@"trả lời %@ (%@)", whoLog, plan[@"label"] ?: @""]];
        [self sendPlan:plan toThread:thread group:group completion:nil];
    });

    return YES;
}

#pragma mark - Sending sequentially

- (void)sendPlan:(NSDictionary *)plan toThread:(NSString *)thread completion:(void (^)(BOOL ok, NSString *summary))completion {
    [self sendPlan:plan toThread:thread group:NO completion:completion];
}

- (void)sendPlan:(NSDictionary *)plan toThread:(NSString *)thread group:(BOOL)group completion:(void (^)(BOOL ok, NSString *summary))completion {
    if (!plan || !thread.length) {
        if (completion) completion(NO, @"Thiếu nội dung hoặc ID hội thoại");
        return;
    }
    NSMutableArray<NSDictionary *> *steps = [NSMutableArray array];
    NSString *text = plan[@"text"];
    if ([text isKindOfClass:NSString.class] && text.length) {
        [steps addObject:@{ @"step": @"text", @"text": text }];
    }
    NSArray *atts = [plan[@"attachments"] isKindOfClass:NSArray.class] ? plan[@"attachments"] : @[];
    for (NSDictionary *att in atts) {
        [steps addObject:@{ @"step": @"att", @"att": att }];
    }
    if (!steps.count) {
        if (completion) completion(NO, @"Mẫu trống");
        return;
    }
    [self runSteps:steps
             index:0
            thread:thread
             group:group
            sentOK:0
            failed:0
             parts:[NSMutableArray array]
        completion:completion];
}

- (void)runSteps:(NSArray<NSDictionary *> *)steps
           index:(NSUInteger)idx
          thread:(NSString *)thread
           group:(BOOL)group
          sentOK:(NSUInteger)sentOK
          failed:(NSUInteger)failed
           parts:(NSMutableArray<NSString *> *)parts
      completion:(void (^)(BOOL ok, NSString *summary))completion {
    if (idx >= steps.count) {
        NSString *summary = sentOK
            ? [NSString stringWithFormat:@"Đã gửi %@%@",
               [parts componentsJoinedByString:@", "],
               failed ? [NSString stringWithFormat:@" (lỗi %lu)", (unsigned long)failed] : @""]
            : [NSString stringWithFormat:@"Không gửi được (%lu lỗi)", (unsigned long)failed];
        [self note:[NSString stringWithFormat:@"  %@", summary]];
        if (completion) completion(sentOK > 0, summary);
        return;
    }

    NSString *targetThread = thread;
    if (group && [thread hasPrefix:@"g"] && thread.length > 1 && [thread substringFromIndex:1].longLongValue > 0) {
        targetThread = [thread substringFromIndex:1];
    }

    NSDictionary *item = steps[idx];
    BOOL ok = NO;
    NSString *tag = @"?";

    if ([item[@"step"] isEqualToString:@"text"]) {
        tag = @"chữ";
        NSString *txt = item[@"text"];
        NSString *bkey = [NSString stringWithFormat:@"%@|%@", thread, PVRPFold(txt)];
        @synchronized (self) {
            if (_recentBotTexts.count > 100) [_recentBotTexts removeAllObjects];
            _recentBotTexts[bkey] = @(NSDate.date.timeIntervalSince1970);
        }
        ok = [PVAutoReply.shared sendText:txt toThread:targetThread group:group];
        if (!ok && ![targetThread isEqualToString:thread]) {
            ok = [PVAutoReply.shared sendText:txt toThread:thread group:group];
        }
    } else {
        NSDictionary *att = item[@"att"];
        NSString *kind = att[@"kind"];
        NSString *assetId = att[@"assetId"];
        NSURL *fileURL = [self fileURLForAttachment:att];

        if ([kind isEqualToString:@"image"]) {
            tag = @"ảnh";
            if (fileURL) {
                NSData *jpeg = [NSData dataWithContentsOfURL:fileURL];
                UIImage *img = jpeg ? [UIImage imageWithData:jpeg] : nil;
                if (jpeg.length && img) {
                    ok = PVRPSendImageData(jpeg, img.size, targetThread, group);
                    if (!ok && ![targetThread isEqualToString:thread]) ok = PVRPSendImageData(jpeg, img.size, thread, group);
                }
            }
            if (!ok && assetId.length) {
                ok = PVRPSendPHAsset(assetId, targetThread, group);
                if (!ok && ![targetThread isEqualToString:thread]) ok = PVRPSendPHAsset(assetId, thread, group);
            }
        } else if ([kind isEqualToString:@"video"]) {
            tag = @"video";
            if (assetId.length) {
                ok = PVRPSendPHAsset(assetId, targetThread, group);
                if (!ok && ![targetThread isEqualToString:thread]) ok = PVRPSendPHAsset(assetId, thread, group);
            }
            if (!ok && fileURL) {
                ok = PVRPSendFileURL(fileURL, targetThread, group);
                if (!ok && ![targetThread isEqualToString:thread]) ok = PVRPSendFileURL(fileURL, thread, group);
                if (ok) tag = @"video (dạng tệp)";
            }
        } else {
            tag = @"tệp";
            if (fileURL) {
                ok = PVRPSendFileURL(fileURL, targetThread, group);
                if (!ok && ![targetThread isEqualToString:thread]) ok = PVRPSendFileURL(fileURL, thread, group);
            }
        }
    }

    if (ok) { sentOK++; [parts addObject:tag]; }
    else    { failed++; [self note:[NSString stringWithFormat:@"  lỗi gửi %@", tag]]; }

    if (idx + 1 < steps.count) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kSendStepDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self runSteps:steps index:idx + 1 thread:thread group:group sentOK:sentOK failed:failed parts:parts completion:completion];
        });
    } else {
        [self runSteps:steps index:idx + 1 thread:thread group:group sentOK:sentOK failed:failed parts:parts completion:completion];
    }
}

@end

#pragma mark - UI Helpers

static void PVRPAskEnable(UIViewController *from, void (^done)(BOOL on)) {
    if ([PVRPPrefs() boolForKey:PVReplyKeyEnabled]) {
        UIAlertController *warn = [UIAlertController alertControllerWithTitle:@"Không thể bật"
            message:@"\"Tự trả lời khi vắng\" đang bật. Hãy tắt \"Tự trả lời khi vắng\" trước rồi mới bật Auto trả lời."
            preferredStyle:UIAlertControllerStyleAlert];
        [warn addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) { done(NO); }]];
        [from presentViewController:warn animated:YES completion:nil];
        return;
    }

    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Bật Auto trả lời?"
        message:@"Tự động trả lời khi tin nhắn khớp từ khoá (mặc định chỉ chat 1-1; có thể bật thêm Trả lời trong nhóm). Tự động gửi tin trên tài khoản cá nhân là trái điều khoản của Zalo và có thể bị hạn chế."
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) { done(NO); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Bật" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [PVRPPrefs() setBool:YES forKey:PVKeywordReplyKeyEnabled];
        [PVAutoReplyPlus.shared forgetCooldowns];
        done(YES);
    }]];
    [from presentViewController:a animated:YES completion:nil];
}

static UITableViewCell *PVRPCell(UITableViewCellStyle style) {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:style reuseIdentifier:nil];
    c.textLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    c.textLabel.numberOfLines = 0;
    c.detailTextLabel.font = [UIFont systemFontOfSize:14];
    c.detailTextLabel.numberOfLines = 0;
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    c.imageView.tintColor = PVBizOrange();
    return c;
}

static void PVRPPromptText(UIViewController *vc, NSString *title, NSString *value, NSString *placeholder, void (^done)(NSString *text)) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.text = value;
        f.placeholder = placeholder;
        f.font = [UIFont systemFontOfSize:17];
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *t = [a.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
        done(t);
    }]];
    [vc presentViewController:a animated:YES completion:nil];
}

#pragma mark - Active Hours Controller

@interface PVKeywordHoursController : UITableViewController
@end

@implementation PVKeywordHoursController

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Khung giờ hoạt động";
    self.view.tintColor = PVBizOrange();
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 3; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    if (s == 0) return 1;
    if (s == 1) return 2;
    return 7;
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return @[ @"", @"Khoảng giờ cho phép trả lời", @"Ngày áp dụng" ][s];
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s == 0) return @"Tắt = Auto trả lời hoạt động 24/7. Bật = chỉ tự trả lời TRONG khung giờ và ngày được chọn.";
    if (s == 1) return @"Nếu giờ kết thúc nhỏ hơn giờ bắt đầu sẽ tính là ca qua đêm (ví dụ 22:00–06:00).";
    return nil;
}

- (UIDatePicker *)pickerForKey:(NSString *)key {
    UIDatePicker *p = [UIDatePicker new];
    p.datePickerMode = UIDatePickerModeTime;
    p.preferredDatePickerStyle = UIDatePickerStyleCompact;
    p.locale = [NSLocale localeWithLocaleIdentifier:@"vi_VN"];
    p.minuteInterval = 5;
    NSInteger m = [PVRPPrefs() integerForKey:key];
    NSDateComponents *dc = [NSCalendar.currentCalendar components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:NSDate.date];
    dc.hour = (m / 60) % 24;
    dc.minute = m % 60;
    p.date = [NSCalendar.currentCalendar dateFromComponents:dc] ?: NSDate.date;
    objc_setAssociatedObject(p, @selector(pickerForKey:), key, OBJC_ASSOCIATION_COPY_NONATOMIC);
    [p addTarget:self action:@selector(timeChanged:) forControlEvents:UIControlEventValueChanged];
    [p sizeToFit];
    return p;
}

- (void)timeChanged:(UIDatePicker *)p {
    NSString *key = objc_getAssociatedObject(p, @selector(pickerForKey:));
    NSDateComponents *dc = [NSCalendar.currentCalendar components:NSCalendarUnitHour | NSCalendarUnitMinute fromDate:p.date];
    if (key) [PVRPPrefs() setInteger:(dc.hour * 60 + dc.minute) forKey:key];
}

- (void)toggleHours:(UISwitch *)sw {
    [PVRPPrefs() setBool:sw.on forKey:PVKeywordReplyKeyHoursOn];
    [self.tableView reloadData];
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = PVRPCell(UITableViewCellStyleDefault);
    NSUserDefaults *d = PVRPPrefs();
    if (ip.section == 0) {
        UISwitch *sw = [UISwitch new];
        sw.onTintColor = PVBizOrange();
        sw.on = [d boolForKey:PVKeywordReplyKeyHoursOn];
        [sw addTarget:self action:@selector(toggleHours:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.text = @"Giới hạn khung giờ hoạt động";
        c.imageView.image = PVTile(@"clock.fill");
    } else if (ip.section == 1) {
        BOOL start = (ip.row == 0);
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.text = start ? @"Bắt đầu" : @"Kết thúc";
        c.imageView.image = PVTile(start ? @"sunrise.fill" : @"moon.fill");
        c.accessoryView = [self pickerForKey:start ? PVKeywordReplyKeyHoursStart : PVKeywordReplyKeyHoursEnd];
    } else {
        // Hiển thị T2..T7 rồi CN cuối cùng (weekday: 2,3,4,5,6,7,1)
        NSInteger wd = (ip.row == 6) ? 1 : (ip.row + 2);
        NSArray *days = [d arrayForKey:PVKeywordReplyKeyHoursDays] ?: @[];
        NSArray *fullNames = @[ @"Chủ nhật", @"Thứ 2", @"Thứ 3", @"Thứ 4", @"Thứ 5", @"Thứ 6", @"Thứ 7" ];
        c.textLabel.text = fullNames[wd - 1];
        c.accessoryType = [days containsObject:@(wd)] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    }
    return c;
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section != 2) return;
    NSInteger wd = (ip.row == 6) ? 1 : (ip.row + 2);
    NSMutableArray *days = [[PVRPPrefs() arrayForKey:PVKeywordReplyKeyHoursDays] ?: @[] mutableCopy];
    if ([days containsObject:@(wd)]) [days removeObject:@(wd)];
    else [days addObject:@(wd)];
    [PVRPPrefs() setObject:days forKey:PVKeywordReplyKeyHoursDays];
    [t reloadRowsAtIndexPaths:@[ ip ] withRowAnimation:UITableViewRowAnimationNone];
}

@end

#pragma mark - Unified Keyword Item Editor

@interface PVKeywordItemEditController : UITableViewController <PHPickerViewControllerDelegate, UIDocumentPickerDelegate>
@property (nonatomic, strong) NSMutableDictionary *item;
@property (nonatomic) BOOL isNew;
@end

@implementation PVKeywordItemEditController {
    BOOL _enabled;
    NSString *_keywords;
    NSInteger _matchMode;
    NSString *_text;
    NSMutableArray<NSDictionary *> *_attachments;
    NSMutableArray<NSDictionary *> *_addedMedia;
    NSMutableArray<NSDictionary *> *_removedMedia;
    BOOL _pickingVideo;
    BOOL _committed;
}

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.isNew ? @"Thêm mẫu từ khoá" : @"Sửa mẫu từ khoá";
    self.view.tintColor = PVBizOrange();
    _enabled = self.item[@"enabled"] ? [self.item[@"enabled"] boolValue] : YES;
    _keywords = [self.item[@"keywords"] isKindOfClass:NSString.class] ? self.item[@"keywords"] : @"";
    _matchMode = [self.item[@"matchMode"] integerValue];
    _text = [self.item[@"text"] isKindOfClass:NSString.class] ? self.item[@"text"] : @"";
    _attachments = [[self.item[@"attachments"] isKindOfClass:NSArray.class] ? self.item[@"attachments"] : @[] mutableCopy];
    _addedMedia = [NSMutableArray array];
    _removedMedia = [NSMutableArray array];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(save)];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if (self.isMovingFromParentViewController && !_committed) {
        for (NSDictionary *att in _addedMedia) [PVAutoReplyPlus.shared removeMediaForAttachment:att];
    }
}

- (void)save {
    NSString *cleanKw = [_keywords stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *cleanText = [_text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!cleanKw.length) { [PVBookUI toast:@"Hãy nhập ít nhất 1 từ khoá"]; return; }
    if (!cleanText.length && !_attachments.count) { [PVBookUI toast:@"Hãy nhập nội dung chữ hoặc thêm đính kèm"]; return; }

    self.item[@"enabled"] = @(_enabled);
    self.item[@"keywords"] = cleanKw;
    self.item[@"matchMode"] = @(_matchMode);
    self.item[@"text"] = cleanText;
    self.item[@"attachments"] = [_attachments mutableCopy];

    PVAutoReplyPlus *store = PVAutoReplyPlus.shared;
    if (self.isNew) [store.items insertObject:self.item atIndex:0];
    [store save];

    for (NSDictionary *att in _removedMedia) [store removeMediaForAttachment:att];
    _committed = YES;
    [self.navigationController popViewControllerAnimated:YES];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return self.isNew ? 3 : 4; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    if (s == 0) return 3;
    if (s == 1) return (NSInteger)_attachments.count + 4; // text + existing attachments + 3 add buttons
    return 1;
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return @[ @"Từ khoá kích hoạt", @"Nội dung trả lời", @"Kiểm tra", @"" ][s];
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s == 0) return @"Ngăn cách nhiều từ khoá bằng dấu phẩy (ví dụ: stk, qr). Không cần gõ hoa/thường hay có dấu.";
    if (s == 1) return @"Dùng {tên} để tự chèn tên người nhắn. Tối đa 5 đính kèm mỗi mẫu (100 MB/tệp).";
    return nil;
}

- (void)toggleEnabled:(UISwitch *)sw { _enabled = sw.on; }

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = PVRPCell(UITableViewCellStyleSubtitle);
    if (ip.section == 0) {
        if (ip.row == 0) {
            UISwitch *sw = [UISwitch new];
            sw.onTintColor = PVBizOrange();
            sw.on = _enabled;
            [sw addTarget:self action:@selector(toggleEnabled:) forControlEvents:UIControlEventValueChanged];
            c.accessoryView = sw;
            c.selectionStyle = UITableViewCellSelectionStyleNone;
            c.textLabel.text = @"Bật mẫu này";
            c.imageView.image = PVTile(@"power");
        } else if (ip.row == 1) {
            c.textLabel.text = _keywords.length ? _keywords : @"Nhập từ khoá (vd: stk, qr)";
            c.textLabel.textColor = _keywords.length ? UIColor.labelColor : UIColor.secondaryLabelColor;
            c.detailTextLabel.text = @"Chạm để sửa danh sách từ khoá";
            c.imageView.image = PVTile(@"key.fill");
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else {
            c.textLabel.text = @"Cách khớp";
            c.detailTextLabel.text = PVRPMatchModeName(_matchMode);
            c.imageView.image = PVTile(@"slider.horizontal.3");
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
    } else if (ip.section == 1) {
        if (ip.row == 0) {
            c.textLabel.text = _text.length ? _text : @"Nhập nội dung chữ (tuỳ chọn nếu có đính kèm)";
            c.textLabel.font = [UIFont systemFontOfSize:16];
            c.textLabel.textColor = _text.length ? UIColor.labelColor : UIColor.secondaryLabelColor;
            c.textLabel.numberOfLines = 4;
            c.imageView.image = PVTile(@"text.bubble.fill");
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else if (ip.row <= (NSInteger)_attachments.count) {
            NSDictionary *att = _attachments[ip.row - 1];
            NSString *kind = att[@"kind"];
            c.textLabel.text = att[@"name"] ?: @"Đính kèm";
            NSString *sz = PVRPFormatBytes([att[@"size"] longLongValue]);
            c.detailTextLabel.text = sz.length ? [NSString stringWithFormat:@"%@ · %@", PVRPKindLabel(kind), sz] : PVRPKindLabel(kind);
            c.imageView.image = PVTile(PVRPKindSymbol(kind));
            c.selectionStyle = UITableViewCellSelectionStyleNone;
        } else {
            NSInteger action = ip.row - 1 - (NSInteger)_attachments.count;
            if (action == 0) {
                c.textLabel.text = @"Thêm ảnh";
                c.imageView.image = PVTile(@"photo.badge.plus");
            } else if (action == 1) {
                c.textLabel.text = @"Thêm video";
                c.imageView.image = PVTile(@"video.badge.plus");
            } else {
                c.textLabel.text = @"Thêm tệp (PDF, Word, ZIP…)";
                c.imageView.image = PVTile(@"doc.badge.plus");
            }
            c.textLabel.textColor = _attachments.count >= kMaxAttachmentsPerItem ? UIColor.secondaryLabelColor : PVBizOrange();
        }
    } else if (ip.section == 2) {
        BOOL canSend = PVChat.threadId.length > 0 && (!PVChat.isGroup || PVAutoReplyPlus.shared.replyInGroups);
        c.textLabel.text = @"Gửi thử mẫu này vào chat đang mở";
        c.detailTextLabel.text = canSend
            ? [@"Gửi cho: " stringByAppendingString:PVChat.displayName ?: PVChat.threadId]
            : (PVChat.isGroup ? @"Đang mở nhóm — bật \"Trả lời trong nhóm\" để gửi thử" : @"Mở một cuộc trò chuyện trước rồi quay lại đây");
        c.textLabel.textColor = canSend ? PVBizOrange() : UIColor.secondaryLabelColor;
        c.imageView.image = PVTile(@"paperplane.fill");
    } else {
        c.textLabel.text = @"Xoá mẫu này";
        c.textLabel.textColor = UIColor.systemRedColor;
        c.textLabel.textAlignment = NSTextAlignmentCenter;
    }
    return c;
}

- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip {
    return ip.section == 1 && ip.row >= 1 && ip.row <= (NSInteger)_attachments.count;
}

- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
    if (st != UITableViewCellEditingStyleDelete || ip.section != 1 || ip.row < 1 || ip.row > (NSInteger)_attachments.count) return;
    NSDictionary *att = _attachments[ip.row - 1];
    [_attachments removeObjectAtIndex:ip.row - 1];
    [_removedMedia addObject:att];
    [t reloadData];
}

- (void)openPhotoPickerForVideo:(BOOL)video {
    _pickingVideo = video;
    PHPickerConfiguration *cfg = [[PHPickerConfiguration alloc] initWithPhotoLibrary:PHPhotoLibrary.sharedPhotoLibrary];
    cfg.filter = video ? PHPickerFilter.videosFilter : PHPickerFilter.imagesFilter;
    cfg.selectionLimit = 1;
    cfg.preferredAssetRepresentationMode = PHPickerConfigurationAssetRepresentationModeCurrent;
    PHPickerViewController *p = [[PHPickerViewController alloc] initWithConfiguration:cfg];
    p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
}

- (void)openFilePickerForTypes:(NSArray<UTType *> *)types {
    UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:YES];
    p.delegate = self;
    p.allowsMultipleSelection = NO;
    [self presentViewController:p animated:YES completion:nil];
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    __weak typeof(self) weak = self;
    if (ip.section == 0 && ip.row == 1) {
        PVRPPromptText(self, @"Từ khoá kích hoạt", _keywords, @"Ví dụ: stk, qr", ^(NSString *s) {
            if (!weak) return;
            typeof(self) me = weak;
            me->_keywords = s;
            [me.tableView reloadData];
        });
    } else if (ip.section == 0 && ip.row == 2) {
        UIAlertController *s = [UIAlertController alertControllerWithTitle:@"Cách khớp từ khoá" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        NSArray<NSNumber *> *modes = @[ @(PVMatchContains), @(PVMatchExact), @(PVMatchPrefix) ];
        for (NSNumber *m in modes) {
            [s addAction:[UIAlertAction actionWithTitle:PVRPMatchModeName(m.integerValue) style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
                if (!weak) return;
                typeof(self) me = weak;
                me->_matchMode = m.integerValue;
                [me.tableView reloadData];
            }]];
        }
        [s addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
        s.popoverPresentationController.sourceView = [t cellForRowAtIndexPath:ip];
        [self presentViewController:s animated:YES completion:nil];
    } else if (ip.section == 1 && ip.row == 0) {
        PVTextEditController *e = [PVTextEditController new];
        e.title = @"Nội dung trả lời";
        e.text = _text;
        e.hint = @"Có thể dùng {tên} để tự chèn tên người nhắn.";
        e.onSave = ^(NSString *val) {
            if (!weak) return;
            typeof(self) me = weak;
            me->_text = val ?: @"";
            [me.tableView reloadData];
        };
        [self.navigationController pushViewController:e animated:YES];
    } else if (ip.section == 1 && ip.row > (NSInteger)_attachments.count) {
        if (_attachments.count >= kMaxAttachmentsPerItem) {
            [PVBookUI toast:@"Tối đa 5 đính kèm mỗi mẫu"];
            return;
        }
        NSInteger action = ip.row - 1 - (NSInteger)_attachments.count;
        if (action == 0) {
            [self openPhotoPickerForVideo:NO];
        } else if (action == 1) {
            UIAlertController *s = [UIAlertController alertControllerWithTitle:@"Thêm video" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
            [s addAction:[UIAlertAction actionWithTitle:@"Chọn từ Ảnh (khuyên dùng)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
                [self openPhotoPickerForVideo:YES];
            }]];
            [s addAction:[UIAlertAction actionWithTitle:@"Chọn từ ứng dụng Tệp" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
                [self openFilePickerForTypes:@[ UTTypeMovie ]];
            }]];
            [s addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
            s.popoverPresentationController.sourceView = [t cellForRowAtIndexPath:ip];
            [self presentViewController:s animated:YES completion:nil];
        } else {
            [self openFilePickerForTypes:@[ UTTypeItem ]];
        }
    } else if (ip.section == 2) {
        NSString *thread = PVChat.threadId;
        BOOL isGroup = PVChat.isGroup;
        if (!thread.length || (isGroup && !PVAutoReplyPlus.shared.replyInGroups)) {
            [PVBookUI toast:isGroup ? @"Bật \"Trả lời trong nhóm\" trước" : @"Mở một cuộc trò chuyện trước"];
            return;
        }
        NSDictionary *tmp = @{ @"id": @"preview", @"keywords": _keywords ?: @"", @"text": _text ?: @"", @"attachments": [_attachments copy] };
        NSDictionary *plan = [PVAutoReplyPlus.shared planForItem:tmp label:@"Gửi thử" senderName:PVChat.displayName];
        if (!plan) { [PVBookUI toast:@"Mẫu chưa có nội dung hoặc đính kèm"]; return; }
        [PVBookUI toast:@"Đang gửi thử…"];
        [PVAutoReplyPlus.shared sendPlan:plan toThread:thread group:isGroup completion:^(BOOL ok, NSString *summary) {
            [PVBookUI toast:summary];
        }];
    } else if (ip.section == 3) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Xoá mẫu từ khoá này?" message:nil preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
            PVAutoReplyPlus *store = PVAutoReplyPlus.shared;
            for (NSDictionary *att in self->_attachments) [store removeMediaForAttachment:att];
            for (NSDictionary *att in self->_removedMedia) [store removeMediaForAttachment:att];
            for (NSDictionary *att in self->_addedMedia) [store removeMediaForAttachment:att];
            [store.items removeObjectIdenticalTo:self.item];
            [store save];
            self->_committed = YES;
            [self.navigationController popViewControllerAnimated:YES];
        }]];
        [self presentViewController:a animated:YES completion:nil];
    }
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    PHPickerResult *res = results.firstObject;
    if (!res) return;
    NSString *assetId = res.assetIdentifier;
    NSItemProvider *provider = res.itemProvider;

    if (_pickingVideo) {
        [PVBookUI toast:@"Đang lưu video…"];
        [provider loadFileRepresentationForTypeIdentifier:UTTypeMovie.identifier completionHandler:^(NSURL *url, NSError *err) {
            NSString *msg = nil;
            NSDictionary *att = url ? [PVAutoReplyPlus.shared storeFileAtURL:url kind:@"video" assetId:assetId error:&msg] : nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (att) {
                    [self->_attachments addObject:att];
                    [self->_addedMedia addObject:att];
                    [self.tableView reloadData];
                } else {
                    [PVBookUI toast:msg ?: @"Không thêm được video"];
                }
            });
        }];
    } else {
        if (![provider canLoadObjectOfClass:UIImage.class]) {
            [PVBookUI toast:@"Không đọc được ảnh này"];
            return;
        }
        [PVBookUI toast:@"Đang lưu ảnh…"];
        [provider loadObjectOfClass:UIImage.class completionHandler:^(id<NSItemProviderReading> obj, NSError *err) {
            UIImage *img = [(id)obj isKindOfClass:UIImage.class] ? (UIImage *)obj : nil;
            NSDictionary *att = img ? [PVAutoReplyPlus.shared storeImage:img assetId:assetId] : nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (att) {
                    [self->_attachments addObject:att];
                    [self->_addedMedia addObject:att];
                    [self.tableView reloadData];
                } else {
                    [PVBookUI toast:@"Không lưu được ảnh"];
                }
            });
        }];
    }
}

- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *u = urls.firstObject;
    if (!u) return;
    NSString *kind = _pickingVideo ? @"video" : @"file";
    _pickingVideo = NO;
    UTType *type = [UTType typeWithFilenameExtension:u.pathExtension.lowercaseString];
    if (type && [type conformsToType:UTTypeMovie]) kind = @"video";
    NSString *msg = nil;
    NSDictionary *att = [PVAutoReplyPlus.shared storeFileAtURL:u kind:kind assetId:nil error:&msg];
    if (att) {
        [_attachments addObject:att];
        [_addedMedia addObject:att];
        [self.tableView reloadData];
    } else {
        [PVBookUI toast:msg ?: @"Không thêm được tệp"];
    }
}

@end

#pragma mark - Main Simple Controller

@interface PVAutoReplyPlusController : UITableViewController
@end

@implementation PVAutoReplyPlusController

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Auto trả lời";
    self.view.tintColor = PVBizOrange();
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 3; }

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    if (s == 0) return 5;
    if (s == 1) return (NSInteger)PVAutoReplyPlus.shared.items.count + 1;
    return 1 + MAX(1, (NSInteger)PVAutoReplyPlus.shared.recentLog.count);
}

- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return @[ @"Cài đặt", @"Mẫu từ khoá trả lời tự động", @"Kiểm tra & Hoạt động gần đây" ][s];
}

- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s == 0) return @"Mặc định chỉ trả lời tin nhắn riêng (1-1). Bật \"Trả lời trong nhóm\" để bot trả lời cả trong nhóm. Không tự trả lời tin của chính mình.";
    if (s == 1) return @"Mỗi mẫu gộp sẵn Từ khoá + Nội dung chữ + Ảnh/Video/Tệp. Vuốt sang trái để xoá nhanh.";
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = PVRPCell(UITableViewCellStyleSubtitle);
    NSUserDefaults *d = PVRPPrefs();
    PVAutoReplyPlus *store = PVAutoReplyPlus.shared;

    if (ip.section == 0) {
        if (ip.row == 0) {
            UISwitch *sw = [UISwitch new];
            sw.onTintColor = PVBizOrange();
            sw.on = store.enabled;
            [sw addTarget:self action:@selector(toggleEnabled:) forControlEvents:UIControlEventValueChanged];
            c.accessoryView = sw;
            c.selectionStyle = UITableViewCellSelectionStyleNone;
            c.textLabel.text = @"Bật tự trả lời";
            BOOL awayOn = [d boolForKey:PVReplyKeyEnabled];
            c.detailTextLabel.text = store.enabled
                ? @"Đang bật"
                : (awayOn ? @"Đang tắt · Tắt \"Tự trả lời khi vắng\" trước để bật" : @"Đang tắt");
            c.imageView.image = PVTile(@"power");
        } else if (ip.row == 1) {
            UISwitch *sw = [UISwitch new];
            sw.onTintColor = PVBizOrange();
            sw.on = store.replyInGroups;
            [sw addTarget:self action:@selector(toggleAllowGroup:) forControlEvents:UIControlEventValueChanged];
            c.accessoryView = sw;
            c.selectionStyle = UITableViewCellSelectionStyleNone;
            c.textLabel.text = @"Trả lời trong nhóm";
            c.detailTextLabel.text = store.replyInGroups
                ? @"Đang bật: trả lời cả chat riêng và nhóm"
                : @"Đang tắt: chỉ trả lời tin nhắn riêng (1-1)";
            c.imageView.image = PVTile(@"person.3.fill");
        } else if (ip.row == 2) {
            c.textLabel.text = @"Khung giờ hoạt động";
            c.detailTextLabel.text = store.hoursSummary;
            c.imageView.image = PVTile(@"clock.fill");
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else if (ip.row == 3) {
            NSInteger sec = [d integerForKey:PVKeywordReplyKeyCooldownSec];
            c.textLabel.text = @"Delay lặp lại mỗi từ khoá";
            c.detailTextLabel.text = [NSString stringWithFormat:@"%@ · hỏi từ khoá khác vẫn trả lời ngay", PVRPCooldownText(sec)];
            c.imageView.image = PVTile(@"timer");
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else {
            NSInteger delay = [d integerForKey:PVKeywordReplyKeyDelaySec];
            c.textLabel.text = @"Độ trễ";
            c.detailTextLabel.text = delay < 0
                ? @"Chờ ngẫu nhiên 1–5 giây rồi mới gửi"
                : [NSString stringWithFormat:@"Chờ %@ rồi mới gửi", PVRPDelayText(delay)];
            c.imageView.image = PVTile(@"bolt.fill");
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
    } else if (ip.section == 1) {
        if (ip.row == (NSInteger)store.items.count) {
            c.textLabel.text = @"Thêm mẫu từ khoá";
            c.textLabel.textColor = PVBizOrange();
            c.imageView.image = PVTile(@"plus.circle.fill");
        } else {
            NSDictionary *it = store.items[ip.row];
            BOOL on = [it[@"enabled"] boolValue];
            NSString *kw = [it[@"keywords"] isKindOfClass:NSString.class] ? it[@"keywords"] : @"";
            NSString *txt = [it[@"text"] isKindOfClass:NSString.class] ? it[@"text"] : @"";
            NSString *badge = PVRPAttachmentBadge(it[@"attachments"]);
            NSString *snippet = txt.length ? (txt.length > 40 ? [[txt substringToIndex:40] stringByAppendingString:@"…"] : txt) : PVRPMatchModeName([it[@"matchMode"] integerValue]);
            c.textLabel.text = kw.length ? kw : @"(chưa nhập từ khoá)";
            c.textLabel.textColor = on ? UIColor.labelColor : UIColor.secondaryLabelColor;
            c.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@%@", snippet, badge, on ? @"" : @" · Đang tắt"];
            c.imageView.image = PVTile(@"key.fill");
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
    } else if (ip.row == 0) {
        c.textLabel.text = @"Thử khớp một tin nhắn";
        c.detailTextLabel.text = @"Gõ thử tin khách nhắn để kiểm tra mẫu sẽ gửi";
        c.imageView.image = PVTile(@"play.circle.fill");
    } else {
        NSArray *log = store.recentLog;
        c.textLabel.font = [UIFont systemFontOfSize:14];
        c.textLabel.text = log.count ? log[ip.row - 1] : @"Chưa có hoạt động";
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    return c;
}

- (void)toggleEnabled:(UISwitch *)sw {
    if (!sw.on) {
        [PVAutoReplyPlus.shared disableKeywordReply];
        [self.tableView reloadData];
        return;
    }
    PVRPAskEnable(self, ^(BOOL on) { [sw setOn:on animated:YES]; [self.tableView reloadData]; });
}

- (void)toggleAllowGroup:(UISwitch *)sw {
    [PVRPPrefs() setBool:sw.on forKey:PVKeywordReplyKeyAllowGroup];
    [self.tableView reloadData];
}

- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip {
    return ip.section == 1 && ip.row < (NSInteger)PVAutoReplyPlus.shared.items.count;
}

- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
    PVAutoReplyPlus *store = PVAutoReplyPlus.shared;
    if (st != UITableViewCellEditingStyleDelete || ip.row >= (NSInteger)store.items.count) return;
    NSDictionary *it = store.items[ip.row];
    for (NSDictionary *att in it[@"attachments"]) [store removeMediaForAttachment:att];
    [store.items removeObjectAtIndex:ip.row];
    [store save];
    [t reloadData];
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    NSUserDefaults *d = PVRPPrefs();
    PVAutoReplyPlus *store = PVAutoReplyPlus.shared;

    if (ip.section == 0 && ip.row == 2) {
        [self.navigationController pushViewController:[PVKeywordHoursController new] animated:YES];
    } else if (ip.section == 0 && ip.row == 3) {
        UIAlertController *s = [UIAlertController alertControllerWithTitle:@"Delay lặp lại mỗi từ khoá" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        for (NSNumber *sec in @[ @0, @15, @60, @300, @1800, @7200 ]) {
            [s addAction:[UIAlertAction actionWithTitle:PVRPCooldownText(sec.integerValue) style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
                [d setInteger:sec.integerValue forKey:PVKeywordReplyKeyCooldownSec];
                [self.tableView reloadData];
            }]];
        }
        [s addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
        s.popoverPresentationController.sourceView = [t cellForRowAtIndexPath:ip];
        [self presentViewController:s animated:YES completion:nil];
    } else if (ip.section == 0 && ip.row == 4) {
        UIAlertController *s = [UIAlertController alertControllerWithTitle:@"Độ trễ trước khi gửi" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        for (NSNumber *sec in @[ @(kPVDelayRandom1to5), @1, @2, @5 ]) {
            [s addAction:[UIAlertAction actionWithTitle:PVRPDelayText(sec.integerValue) style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
                [d setInteger:sec.integerValue forKey:PVKeywordReplyKeyDelaySec];
                [self.tableView reloadData];
            }]];
        }
        [s addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
        s.popoverPresentationController.sourceView = [t cellForRowAtIndexPath:ip];
        [self presentViewController:s animated:YES completion:nil];
    } else if (ip.section == 1) {
        PVKeywordItemEditController *e = [PVKeywordItemEditController new];
        if (ip.row == (NSInteger)store.items.count) {
            e.isNew = YES;
            e.item = [@{
                @"id": NSUUID.UUID.UUIDString,
                @"enabled": @YES,
                @"keywords": @"",
                @"matchMode": @(PVMatchContains),
                @"text": @"",
                @"attachments": [NSMutableArray array],
            } mutableCopy];
        } else {
            e.item = store.items[ip.row];
        }
        [self.navigationController pushViewController:e animated:YES];
    } else if (ip.section == 2 && ip.row == 0) {
        PVRPPromptText(self, @"Khách nhắn gì?", @"", @"Ví dụ: stk hoặc giá", ^(NSString *s) {
            UIAlertController *res = [UIAlertController alertControllerWithTitle:@"Kết quả khớp"
                message:[store previewForText:s] preferredStyle:UIAlertControllerStyleAlert];
            [res addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:res animated:YES completion:nil];
        });
    }
}

@end

@implementation PVAutoReplyPlus (UI)
+ (UIViewController *)controller {
    return [PVAutoReplyPlusController new];
}

+ (void)checkCanEnableAwayFrom:(UIViewController *)from proceed:(void (^)(BOOL canProceed))proceed {
    if (!PVAutoReplyPlus.shared.enabled) {
        if (proceed) proceed(YES);
        return;
    }
    UIAlertController *warn = [UIAlertController alertControllerWithTitle:@"Không thể bật"
        message:@"\"Auto trả lời\" đang bật. Hãy tắt \"Auto trả lời\" trước rồi mới bật Tự trả lời khi vắng."
        preferredStyle:UIAlertControllerStyleAlert];
    [warn addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) {
        if (proceed) proceed(NO);
    }]];
    [from presentViewController:warn animated:YES completion:nil];
}
@end
