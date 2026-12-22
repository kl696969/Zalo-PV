// SPDX-License-Identifier: GPL-3.0-or-later
// PVAutoReplyPlus — Tự động trả lời tin nhắn riêng (1-1) theo từ khoá,
// hỗ trợ bộ mẫu tin nhắn tái sử dụng kèm đính kèm Ảnh, Video và Tệp (File).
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
#import "PVBizPlus.h"
#import "PVBook.h"
#import "PVBookUI.h"
#import "PVLog.h"
#import "PVTile.h"
#import <Photos/Photos.h>
#import <PhotosUI/PhotosUI.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/message.h>
#import <objc/runtime.h>

NSString *const PVKeywordReplyKeyEnabled        = @"pvarp.enabled";
NSString *const PVKeywordReplyKeyExclusive      = @"pvarp.exclusive";
NSString *const PVKeywordReplyKeyOnlyBackground = @"pvarp.onlyBg";
NSString *const PVKeywordReplyKeyCooldownSec    = @"pvarp.cooldownSec";
NSString *const PVKeywordReplyKeyDelaySec       = @"pvarp.delaySec";
static NSString *const kPVKRCancelledKey        = @"pvarp.cancelled";

static NSString *const kTemplatesFile = @"reply-templates.json";
static NSString *const kRulesFile     = @"reply-rules.json";
static NSString *const kMediaFolder   = @"reply-media";
static const NSUInteger kMaxAttachmentsPerTemplate = 5;
static const long long  kMaxAttachmentBytes        = 100LL * 1024LL * 1024LL; // 100 MB
static const double     kSendStepDelay             = 0.9;                     // giây giữa các phần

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

static BOOL PVRPSendImageData(NSData *jpeg, CGSize size, NSString *thread) {
    if (!jpeg.length || !thread.length) return NO;
    Class helper = NSClassFromString(@"BMChatHelper");
    SEL sel = NSSelectorFromString(@"sendImageData:imageSize:toThreadId:isGroup:trackingSource:");
    Method m = helper ? class_getClassMethod(helper, sel) : NULL;
    const char *types = m ? method_getTypeEncoding(m) : NULL;
    if (!types || strcmp(types, "B56@0:8@16{CGSize=dd}24@40B48i52") != 0) {
        PVLog(@"autoreply+: BMChatHelper signature mismatch");
        return NO;
    }
    @try {
        return ((BOOL (*)(id, SEL, id, CGSize, id, BOOL, int))objc_msgSend)(helper, sel, jpeg, size, thread, NO, 0);
    } @catch (NSException *e) {
        PVLog(@"autoreply+: sendImageData threw %@", e.name);
        return NO;
    }
}

static BOOL PVRPSendFileURL(NSURL *fileURL, NSString *thread) {
    if (!fileURL.isFileURL || !thread.length) return NO;
    if (![NSFileManager.defaultManager fileExistsAtPath:fileURL.path]) return NO;
    Class cdm = NSClassFromString(@"ChatDataManager");
    SEL sharedSel = NSSelectorFromString(@"shared");
    SEL sendSel = NSSelectorFromString(@"handleSendFileAtURLs:toThreadId:isGroupCSC:referenceSrc:completion:");
    if (!cdm || ![cdm respondsToSelector:sharedSel]) {
        PVLog(@"autoreply+: ChatDataManager missing");
        return NO;
    }
    Method m = class_getInstanceMethod(cdm, sendSel);
    const char *types = m ? method_getTypeEncoding(m) : NULL;
    if (!types || strcmp(types, "v52@0:8@16@24B32q36@?44") != 0) {
        PVLog(@"autoreply+: handleSendFileAtURLs signature mismatch");
        return NO;
    }
    @try {
        id mgr = ((id (*)(id, SEL))objc_msgSend)(cdm, sharedSel);
        if (!mgr) return NO;
        void (^done)(id) = ^(id errInfo) {
            if (errInfo) PVLog(@"autoreply+: file callback info=%@", NSStringFromClass([errInfo class]));
        };
        ((void (*)(id, SEL, id, id, BOOL, long long, id))objc_msgSend)(
            mgr, sendSel, @[ fileURL ], thread, NO, 0LL, done);
        return YES;
    } @catch (NSException *e) {
        PVLog(@"autoreply+: handleSendFileAtURLs threw %@", e.name);
        return NO;
    }
}

static BOOL PVRPSendPHAsset(NSString *assetId, NSString *thread) {
    if (!assetId.length || !thread.length) return NO;
    PHAsset *asset = [PHAsset fetchAssetsWithLocalIdentifiers:@[ assetId ] options:nil].firstObject;
    if (!asset) {
        PVLog(@"autoreply+: PHAsset not found");
        return NO;
    }
    Class itemCls = NSClassFromString(@"ZAAssetsItem");
    SEL initSel = NSSelectorFromString(@"initWithPHAsset:");
    Class cdm = NSClassFromString(@"ChatDataManager");
    SEL sendSel = NSSelectorFromString(@"sendMediaWithAssets:ownerId:toUserId:isSendToGroup:pickerQuality:fromPhotoScr:fromVideoScr:referenceSrc:completion:");
    if (!itemCls || ![itemCls instancesRespondToSelector:initSel] || !cdm) {
        PVLog(@"autoreply+: ZAAssetsItem/ChatDataManager missing");
        return NO;
    }
    Method m = class_getClassMethod(cdm, sendSel);
    const char *types = m ? method_getTypeEncoding(m) : NULL;
    if (!types || strcmp(types, "v76@0:8@16@24@32B40q44i52i56q60@?68") != 0) {
        PVLog(@"autoreply+: sendMediaWithAssets signature mismatch");
        return NO;
    }
    NSString *ownerId = PVRPOwnerUid();
    if (!ownerId.length) {
        PVLog(@"autoreply+: ownerId empty");
        return NO;
    }
    @try {
        id item = ((id (*)(id, SEL, id))objc_msgSend)([itemCls alloc], initSel, asset);
        if (!item) return NO;
        void (^done)(id) = ^(id res) { (void)res; };
        // pickerQuality: 1 (HD) hoặc 2 (gốc); ở đây dùng 1 cho cân bằng tốc độ & chất lượng.
        ((void (*)(id, SEL, id, id, id, BOOL, long long, int, int, long long, id))objc_msgSend)(
            cdm, sendSel, @[ item ], ownerId, thread, NO, 1LL, 0, 0, 0LL, done);
        return YES;
    } @catch (NSException *e) {
        PVLog(@"autoreply+: sendMediaWithAssets threw %@", e.name);
        return NO;
    }
}

#pragma mark - Store & Engine

@interface PVAutoReplyPlus ()
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *templates;
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *rules;
- (NSURL *)mediaDir;
- (NSURL *)fileURLForAttachment:(NSDictionary *)att;
- (void)removeMediaForAttachment:(NSDictionary *)att;
- (NSMutableDictionary *)templateWithId:(NSString *)tid;
- (void)save;
- (NSDictionary *)planForTemplate:(NSDictionary *)tmpl label:(NSString *)label senderName:(NSString *)senderName;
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

- (NSURL *)templatesURL { return [self.baseDir URLByAppendingPathComponent:kTemplatesFile]; }
- (NSURL *)rulesURL     { return [self.baseDir URLByAppendingPathComponent:kRulesFile]; }

static NSMutableArray *PVRPMutableList(id raw) {
    if (![raw isKindOfClass:NSArray.class]) return [NSMutableArray array];
    NSData *d = [NSJSONSerialization dataWithJSONObject:raw options:0 error:nil];
    id m = d ? [NSJSONSerialization JSONObjectWithData:d options:NSJSONReadingMutableContainers | NSJSONReadingMutableLeaves error:nil] : nil;
    return [m isKindOfClass:NSMutableArray.class] ? m : [NSMutableArray array];
}

- (BOOL)enabled { return [PVRPPrefs() boolForKey:PVKeywordReplyKeyEnabled]; }
- (BOOL)exclusiveWithAway {
    id v = [PVRPPrefs() objectForKey:PVKeywordReplyKeyExclusive];
    return v ? [v boolValue] : YES;
}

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
    }
}

- (NSString *)menuSummary {
    NSUInteger active = self.activeRuleCount;
    if (self.enabled) {
        return [NSString stringWithFormat:@"Đang bật · %lu luật", (unsigned long)active];
    }
    return active ? [NSString stringWithFormat:@"%lu luật", (unsigned long)active] : nil;
}

- (void)load {
    if (_loaded) return;
    _loaded = YES;
    _log = [NSMutableArray array];
    _handled = [NSMutableOrderedSet orderedSet];
    _pending = [NSMutableSet set];
    _lastSent = [NSMutableDictionary dictionary];
    [PVRPPrefs() registerDefaults:@{
        PVKeywordReplyKeyEnabled:        @NO,
        PVKeywordReplyKeyExclusive:      @YES,
        PVKeywordReplyKeyOnlyBackground: @NO,
        PVKeywordReplyKeyCooldownSec:    @15,
        PVKeywordReplyKeyDelaySec:       @2,
    }];

    NSFileManager *fm = NSFileManager.defaultManager;
    BOOL hasT = [fm fileExistsAtPath:self.templatesURL.path];
    BOOL hasR = [fm fileExistsAtPath:self.rulesURL.path];

    NSData *td = hasT ? [NSData dataWithContentsOfURL:self.templatesURL] : nil;
    NSData *rd = hasR ? [NSData dataWithContentsOfURL:self.rulesURL] : nil;
    id tObj = td ? [NSJSONSerialization JSONObjectWithData:td options:0 error:nil] : nil;
    id rObj = rd ? [NSJSONSerialization JSONObjectWithData:rd options:0 error:nil] : nil;

    if ((hasT && ![tObj isKindOfClass:NSArray.class]) || (hasR && ![rObj isKindOfClass:NSArray.class])) {
        _loadFailed = YES;
        PVLog(@"autoreply+: cannot parse JSON store, refusing to overwrite");
    }

    _templates = PVRPMutableList(tObj);
    _rules = PVRPMutableList(rObj);

    // Khởi tạo dữ liệu mẫu ban đầu nếu chưa có tệp lưu.
    if (!hasT && !hasR) {
        NSArray *seeds = @[
            @{ @"keywords": @"giá, bao nhiêu, bn, báo giá", @"text": @"Chào {tên}, bạn gửi giúp mình ảnh hoặc mã sản phẩm, mình kiểm tra giá rồi báo bạn ngay nhé." },
            @{ @"keywords": @"ship, phí giao, vận chuyển", @"text": @"Bạn cho mình xin địa chỉ nhận hàng để mình báo phí giao nhé." },
            @{ @"keywords": @"còn hàng, còn không, còn size, còn màu", @"text": @"Bạn cho mình xin mẫu, màu và size cần mua để mình kiểm tra hàng nhé." },
        ];
        for (NSDictionary *old in seeds) {
            NSString *kw = [old[@"keywords"] isKindOfClass:NSString.class] ? old[@"keywords"] : @"";
            NSString *txt = [old[@"text"] isKindOfClass:NSString.class] ? old[@"text"] : @"";
            if (!kw.length || !txt.length) continue;
            NSString *tid = NSUUID.UUID.UUIDString;
            NSString *title = [[kw componentsSeparatedByString:@","].firstObject stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if (!title.length) title = @"Mẫu trả lời";
            else title = [@"Mẫu: " stringByAppendingString:title];
            [_templates addObject:[@{
                @"id": tid,
                @"title": title,
                @"text": txt,
                @"attachments": [NSMutableArray array],
            } mutableCopy]];
            [_rules addObject:[@{
                @"id": NSUUID.UUID.UUIDString,
                @"enabled": @YES,
                @"keywords": kw,
                @"matchMode": @(PVMatchContains),
                @"templateId": tid,
            } mutableCopy]];
        }
        [self save];
    }
}

- (void)save {
    if (_loadFailed) return;
    NSDataWritingOptions opts = NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication;
    @try {
        NSData *td = [NSJSONSerialization dataWithJSONObject:_templates options:NSJSONWritingPrettyPrinted error:nil];
        if (td) [td writeToURL:self.templatesURL options:opts error:nil];
        NSData *rd = [NSJSONSerialization dataWithJSONObject:_rules options:NSJSONWritingPrettyPrinted error:nil];
        if (rd) [rd writeToURL:self.rulesURL options:opts error:nil];
    } @catch (NSException *e) {
        PVLog(@"autoreply+: save failed %@", e.name);
    }
}

- (NSMutableDictionary *)templateWithId:(NSString *)tid {
    if (!tid.length) return nil;
    for (NSMutableDictionary *t in _templates) {
        if ([t[@"id"] isEqualToString:tid]) return t;
    }
    return nil;
}

- (NSUInteger)templateCount { return _templates.count; }
- (NSUInteger)activeRuleCount {
    NSUInteger n = 0;
    for (NSDictionary *r in _rules) if ([r[@"enabled"] boolValue]) n++;
    return n;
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

#pragma mark - Keyword matching

- (NSDictionary *)planForTemplate:(NSDictionary *)tmpl label:(NSString *)label senderName:(NSString *)senderName {
    if (!tmpl) return nil;
    NSString *rawText = [tmpl[@"text"] isKindOfClass:NSString.class] ? tmpl[@"text"] : @"";
    NSString *text = rawText.length ? [PVBook.shared fill:rawText name:senderName] : @"";
    NSArray *atts = [tmpl[@"attachments"] isKindOfClass:NSArray.class] ? [tmpl[@"attachments"] copy] : @[];
    if (!text.length && !atts.count) return nil;
    NSString *sig = [NSString stringWithFormat:@"tmpl:%@:%lu", tmpl[@"id"] ?: @"?", (unsigned long)atts.count];
    return @{
        @"sig": sig,
        @"label": label ?: (tmpl[@"title"] ?: @"Mẫu"),
        @"text": text,
        @"attachments": atts,
    };
}

- (NSDictionary *)matchPlanForText:(NSString *)text senderName:(NSString *)senderName {
    NSString *msg = PVRPFold([text substringToIndex:MIN(text.length, (NSUInteger)4096)]);
    NSDictionary *bestRule = nil;
    NSString *bestKw = nil;
    NSUInteger bestScore = 0;

    if (msg.length) {
        NSString *paddedMsg = [NSString stringWithFormat:@" %@ ", msg];
        for (NSDictionary *rule in _rules) {
            if (![rule[@"enabled"] boolValue]) continue;
            NSDictionary *tmpl = [self templateWithId:rule[@"templateId"]];
            if (!tmpl) continue;
            NSString *rawTxt = [tmpl[@"text"] isKindOfClass:NSString.class] ? tmpl[@"text"] : @"";
            NSArray *atts = [tmpl[@"attachments"] isKindOfClass:NSArray.class] ? tmpl[@"attachments"] : @[];
            if (!rawTxt.length && !atts.count) continue;

            NSInteger mode = [rule[@"matchMode"] integerValue];
            NSString *kws = [rule[@"keywords"] isKindOfClass:NSString.class] ? rule[@"keywords"] : @"";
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
                    bestRule = rule;
                    bestKw = [part stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                }
            }
        }
    }

    if (bestRule) {
        NSDictionary *tmpl = [self templateWithId:bestRule[@"templateId"]];
        NSString *label = [NSString stringWithFormat:@"%@ (khớp \"%@\")", tmpl[@"title"] ?: @"Mẫu", bestKw ?: @""];
        NSMutableDictionary *plan = [[self planForTemplate:tmpl label:label senderName:senderName] mutableCopy];
        if (plan) {
            plan[@"ruleId"] = bestRule[@"id"] ?: @"";
            return plan;
        }
    }

    return nil;
}

- (NSString *)previewForText:(NSString *)text {
    NSDictionary *plan = [self matchPlanForText:text senderName:@"Khách"];
    if (!plan) return @"Không khớp từ khoá nào — bot sẽ giữ im lặng (không trả lời).";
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

    // Chốt an toàn runtime: nếu tuỳ chọn không bật đồng thời đang bật mà cả hai cùng YES (ví dụ sau khi khôi phục backup).
    if (self.exclusiveWithAway && [PVRPPrefs() boolForKey:PVReplyKeyEnabled]) {
        [PVRPPrefs() setBool:NO forKey:PVReplyKeyEnabled];
        [PVRPPrefs() setObject:NSUUID.UUID.UUIDString forKey:@"pvar.cancelled"];
        [self note:@"đã tự tắt Tin nhắn vắng mặt (chế độ không bật đồng thời)"];
    }

    NSString *thread = PVRPGet(chat, @"threadId");
    NSString *from = PVRPGet(chat, @"fuid");
    if ([thread isKindOfClass:NSNumber.class]) thread = [(NSNumber *)thread stringValue];
    if ([from isKindOfClass:NSNumber.class]) from = [(NSNumber *)from stringValue];

    // Chỉ xử lý tin nhắn riêng 1-1; bỏ qua tuyệt đối nhóm và tin của chính mình.
    BOOL group = [PVRPGet(chat, @"isGroup") boolValue];
    if (group) return NO;
    if (![thread isKindOfClass:NSString.class] || ![from isKindOfClass:NSString.class] || ![thread isEqualToString:from]) return NO;
    if (from.length < 3 || [from hasPrefix:@"-"]) return NO;

    double ts = [PVRPGet(chat, @"ts") doubleValue];
    double secs = ts > 1e12 ? ts / 1000.0 : ts;
    if (secs > 0 && NSDate.date.timeIntervalSince1970 - secs > 300) return NO;

    long long gid = [PVRPGet(chat, @"globalId") longLongValue];
    long long cid = [PVRPGet(chat, @"clientId") longLongValue];
    NSString *text = PVRPGet(chat, @"message");
    if (![text isKindOfClass:NSString.class]) text = @"";

    NSString *mkey = (gid || cid)
        ? [NSString stringWithFormat:@"%@|%lld|%lld", thread, gid, cid]
        : [NSString stringWithFormat:@"%@|%@|%lu", thread, PVRPGet(chat, @"ts"), (unsigned long)text.hash];

    @synchronized (self) {
        if ([_handled containsObject:mkey]) return NO;
        [_handled addObject:mkey];
        if (_handled.count > 300) [_handled removeObjectAtIndex:0];
    }

    NSString *who = PVRPGet(chat, @"displayname");
    if (![who isKindOfClass:NSString.class] || !who.length) who = from;

    if ([PVRPPrefs() boolForKey:PVKeywordReplyKeyOnlyBackground] &&
        UIApplication.sharedApplication.applicationState == UIApplicationStateActive) {
        [self note:[NSString stringWithFormat:@"bỏ qua %@: đang mở Zalo (chỉ chạy nền)", who]];
        return NO;
    }

    NSDictionary *plan = [self matchPlanForText:text senderName:who];
    if (!plan) return NO; // Không khớp từ khoá -> nhường cho Tin vắng mặt (nếu bật)

    NSString *ruleId = [plan[@"ruleId"] isKindOfClass:NSString.class] ? plan[@"ruleId"] : @"";
    NSString *rkey = [NSString stringWithFormat:@"%@|%@", thread, ruleId.length ? ruleId : (plan[@"sig"] ?: @"")];
    double cooldownSec = MAX(0.0, [PVRPPrefs() doubleForKey:PVKeywordReplyKeyCooldownSec]);
    double now = NSDate.date.timeIntervalSince1970;

    @synchronized (self) {
        if ([_pending containsObject:rkey]) {
            [self note:[NSString stringWithFormat:@"bỏ qua %@: đang chờ gửi %@", who, plan[@"label"] ?: @""]];
            return YES;
        }
        double prev = [_lastSent[rkey] doubleValue];
        if (cooldownSec > 0 && prev > 0 && now - prev < cooldownSec) {
            [self note:[NSString stringWithFormat:@"bỏ qua lặp nhanh: %@ (%@)", who, plan[@"label"] ?: @""]];
            return YES;
        }
        [_pending addObject:rkey];
    }

    NSString *generation = [PVRPPrefs() stringForKey:kPVKRCancelledKey] ?: @"";
    double delaySec = [PVRPPrefs() doubleForKey:PVKeywordReplyKeyDelaySec];
    if (delaySec <= 0) delaySec = 0.5;

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delaySec * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        @synchronized (self) { [self->_pending removeObject:rkey]; }
        if (!self.enabled) return;
        NSString *curGen = [PVRPPrefs() stringForKey:kPVKRCancelledKey] ?: @"";
        if (![generation isEqualToString:curGen]) return;
        if ([PVRPPrefs() boolForKey:PVKeywordReplyKeyOnlyBackground] &&
            UIApplication.sharedApplication.applicationState == UIApplicationStateActive) {
            [self note:[NSString stringWithFormat:@"không gửi %@: bạn đang mở Zalo", who]];
            return;
        }
        @synchronized (self) {
            self->_lastSent[rkey] = @(NSDate.date.timeIntervalSince1970);
        }
        [self note:[NSString stringWithFormat:@"trả lời %@ → %@", who, plan[@"label"] ?: @""]];
        [self sendPlan:plan toThread:thread completion:nil];
    });

    return YES;
}

#pragma mark - Sending sequentially (1-1 ONLY)

- (void)sendPlan:(NSDictionary *)plan toThread:(NSString *)thread completion:(void (^)(BOOL ok, NSString *summary))completion {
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
            sentOK:0
            failed:0
             parts:[NSMutableArray array]
        completion:completion];
}

- (void)runSteps:(NSArray<NSDictionary *> *)steps
           index:(NSUInteger)idx
          thread:(NSString *)thread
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

    NSDictionary *item = steps[idx];
    BOOL ok = NO;
    NSString *tag = @"?";

    if ([item[@"step"] isEqualToString:@"text"]) {
        tag = @"chữ";
        ok = [PVAutoReply.shared sendText:item[@"text"] toThread:thread group:NO];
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
                if (jpeg.length && img) ok = PVRPSendImageData(jpeg, img.size, thread);
            }
            if (!ok && assetId.length) ok = PVRPSendPHAsset(assetId, thread);
        } else if ([kind isEqualToString:@"video"]) {
            tag = @"video";
            if (assetId.length) ok = PVRPSendPHAsset(assetId, thread);
            if (!ok && fileURL) {
                // Fallback khi PHAsset đã bị xoá hoặc video chọn từ ứng dụng Tệp.
                ok = PVRPSendFileURL(fileURL, thread);
                if (ok) tag = @"video (dạng tệp)";
            }
        } else {
            tag = @"tệp";
            if (fileURL) ok = PVRPSendFileURL(fileURL, thread);
        }
    }

    if (ok) { sentOK++; [parts addObject:tag]; }
    else    { failed++; [self note:[NSString stringWithFormat:@"  lỗi gửi %@", tag]]; }

    if (idx + 1 < steps.count) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kSendStepDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self runSteps:steps index:idx + 1 thread:thread sentOK:sentOK failed:failed parts:parts completion:completion];
        });
    } else {
        [self runSteps:steps index:idx + 1 thread:thread sentOK:sentOK failed:failed parts:parts completion:completion];
    }
}

@end

#pragma mark - Helpers for UI

static void PVRPDisableAway(void) {
    [PVRPPrefs() setBool:NO forKey:PVReplyKeyEnabled];
    [PVRPPrefs() setObject:NSUUID.UUID.UUIDString forKey:@"pvar.cancelled"];
}

static void PVRPAskEnable(UIViewController *from, void (^done)(BOOL on)) {
    void (^showConfirm)(BOOL) = ^(BOOL turningOffAway) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Bật Auto trả lời từ khoá?"
            message:@"Tính năng độc lập với Tin nhắn vắng mặt: chỉ gửi mẫu khi tin nhắn riêng (1-1) khớp từ khoá, tuyệt đối không can thiệp trong nhóm. Tự động gửi tin trên tài khoản cá nhân là trái điều khoản của Zalo và có thể bị hạn chế."
            preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) { done(NO); }]];
        [a addAction:[UIAlertAction actionWithTitle:@"Bật" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            if (turningOffAway) PVRPDisableAway();
            [PVRPPrefs() setBool:YES forKey:PVKeywordReplyKeyEnabled];
            [PVAutoReplyPlus.shared forgetCooldowns];
            done(YES);
        }]];
        [from presentViewController:a animated:YES completion:nil];
    };

    if (PVAutoReplyPlus.shared.exclusiveWithAway && [PVRPPrefs() boolForKey:PVReplyKeyEnabled]) {
        UIAlertController *warn = [UIAlertController alertControllerWithTitle:@"Không thể bật đồng thời"
            message:@"\"Tự trả lời khi vắng\" đang bật và tuỳ chọn chặn bật đồng thời đang được kích hoạt. Bạn muốn tắt Tin nhắn vắng mặt để bật Auto trả lời từ khoá?"
            preferredStyle:UIAlertControllerStyleAlert];
        [warn addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) { done(NO); }]];
        [warn addAction:[UIAlertAction actionWithTitle:@"Tắt Tin vắng mặt & Bật Auto từ khoá" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
            PVRPDisableAway();
            [PVRPPrefs() setBool:YES forKey:PVKeywordReplyKeyEnabled];
            [PVAutoReplyPlus.shared forgetCooldowns];
            [PVBookUI toast:@"Đã tắt Tin nhắn vắng mặt và bật Auto từ khoá"];
            done(YES);
        }]];
        [from presentViewController:warn animated:YES completion:nil];
        return;
    }

    showConfirm(NO);
}

static void PVRPStopReply(void) {
    [PVAutoReplyPlus.shared disableKeywordReply];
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

#pragma mark - Template Editor

@interface PVReplyTemplateEditController : UITableViewController <PHPickerViewControllerDelegate, UIDocumentPickerDelegate>
@property (nonatomic, strong) NSMutableDictionary *tmpl;
@property (nonatomic) BOOL isNew;
@property (nonatomic, copy) void (^onSaved)(NSMutableDictionary *saved);
@end

@implementation PVReplyTemplateEditController {
    NSString *_title;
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
    self.title = self.isNew ? @"Mẫu mới" : @"Sửa mẫu";
    self.view.tintColor = PVBizOrange();
    _title = [self.tmpl[@"title"] isKindOfClass:NSString.class] ? self.tmpl[@"title"] : @"";
    _text = [self.tmpl[@"text"] isKindOfClass:NSString.class] ? self.tmpl[@"text"] : @"";
    _attachments = [[self.tmpl[@"attachments"] isKindOfClass:NSArray.class] ? self.tmpl[@"attachments"] : @[] mutableCopy];
    _addedMedia = [NSMutableArray array];
    _removedMedia = [NSMutableArray array];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(save)];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    // Nếu người dùng huỷ/back không bấm Lưu thì dọn file mới vừa copy vào.
    if (self.isMovingFromParentViewController && !_committed) {
        for (NSDictionary *att in _addedMedia) [PVAutoReplyPlus.shared removeMediaForAttachment:att];
    }
}

- (void)save {
    NSString *cleanTitle = [_title stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *cleanText = [_text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!cleanTitle.length) { [PVBookUI toast:@"Hãy nhập tên mẫu"]; return; }
    if (!cleanText.length && !_attachments.count) { [PVBookUI toast:@"Hãy nhập nội dung chữ hoặc thêm đính kèm"]; return; }

    self.tmpl[@"title"] = cleanTitle.length > 80 ? [cleanTitle substringToIndex:80] : cleanTitle;
    self.tmpl[@"text"] = cleanText;
    self.tmpl[@"attachments"] = [_attachments mutableCopy];

    PVAutoReplyPlus *store = PVAutoReplyPlus.shared;
    if (self.isNew) [store.templates insertObject:self.tmpl atIndex:0];
    [store save];

    for (NSDictionary *att in _removedMedia) [store removeMediaForAttachment:att];
    _committed = YES;
    if (self.onSaved) self.onSaved(self.tmpl);
    [self.navigationController popViewControllerAnimated:YES];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 4; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    if (s == 0) return 2;
    if (s == 1) return _attachments.count + 3;
    return 1;
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return @[ @"Nội dung", @"Đính kèm (gửi sau chữ)", @"Kiểm tra", @"" ][s];
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s == 0) return @"Dùng {tên} để tự chèn tên khách hàng.";
    if (s == 1) return @"Tối đa 5 mục mỗi mẫu, mỗi tệp tối đa 100 MB. Nên chọn video từ Ảnh để gửi dạng bong bóng video gốc của Zalo.";
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = PVRPCell(UITableViewCellStyleSubtitle);
    if (ip.section == 0 && ip.row == 0) {
        c.textLabel.text = _title.length ? _title : @"Nhập tên mẫu";
        c.textLabel.textColor = _title.length ? UIColor.labelColor : UIColor.secondaryLabelColor;
        c.detailTextLabel.text = @"Tên ngắn để dễ chọn khi tạo luật từ khoá";
        c.imageView.image = PVTile(@"tag.fill");
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (ip.section == 0) {
        c.textLabel.text = _text.length ? _text : @"Nhập nội dung chữ (tuỳ chọn nếu có đính kèm)";
        c.textLabel.font = [UIFont systemFontOfSize:16];
        c.textLabel.textColor = _text.length ? UIColor.labelColor : UIColor.secondaryLabelColor;
        c.textLabel.numberOfLines = 4;
        c.imageView.image = PVTile(@"text.bubble.fill");
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (ip.section == 1 && ip.row < (NSInteger)_attachments.count) {
        NSDictionary *att = _attachments[ip.row];
        NSString *kind = att[@"kind"];
        c.textLabel.text = att[@"name"] ?: @"Đính kèm";
        NSString *sz = PVRPFormatBytes([att[@"size"] longLongValue]);
        c.detailTextLabel.text = sz.length ? [NSString stringWithFormat:@"%@ · %@", PVRPKindLabel(kind), sz] : PVRPKindLabel(kind);
        c.imageView.image = PVTile(PVRPKindSymbol(kind));
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (ip.section == 1) {
        NSInteger action = ip.row - (NSInteger)_attachments.count;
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
        c.textLabel.textColor = _attachments.count >= kMaxAttachmentsPerTemplate ? UIColor.secondaryLabelColor : PVBizOrange();
    } else if (ip.section == 2) {
        BOOL canSend = PVChat.threadId.length > 0 && !PVChat.isGroup;
        c.textLabel.text = @"Gửi thử mẫu này vào chat đang mở";
        c.detailTextLabel.text = canSend
            ? [@"Gửi cho: " stringByAppendingString:PVChat.displayName ?: PVChat.threadId]
            : (PVChat.isGroup ? @"Đang mở nhóm — chỉ hỗ trợ gửi thử chat 1-1" : @"Mở một chat 1-1 trước rồi quay lại đây");
        c.textLabel.textColor = canSend ? PVBizOrange() : UIColor.secondaryLabelColor;
        c.imageView.image = PVTile(@"paperplane.fill");
    } else {
        c.textLabel.text = self.isNew ? @"Huỷ bỏ" : @"Xoá mẫu này";
        c.textLabel.textColor = UIColor.systemRedColor;
        c.textLabel.textAlignment = NSTextAlignmentCenter;
    }
    return c;
}

- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip {
    return ip.section == 1 && ip.row < (NSInteger)_attachments.count;
}

- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
    if (st != UITableViewCellEditingStyleDelete || ip.section != 1 || ip.row >= (NSInteger)_attachments.count) return;
    NSDictionary *att = _attachments[ip.row];
    [_attachments removeObjectAtIndex:ip.row];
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
    if (ip.section == 0 && ip.row == 0) {
        PVRPPromptText(self, @"Tên mẫu", _title, @"Ví dụ: Báo giá & Catalogue PDF", ^(NSString *s) {
            if (!weak) return;
            typeof(self) me = weak;
            me->_title = s;
            [me.tableView reloadData];
        });
    } else if (ip.section == 0) {
        PVTextEditController *e = [PVTextEditController new];
        e.title = @"Nội dung mẫu";
        e.text = _text;
        e.hint = @"Có thể dùng {tên} để tự điền tên khách hàng.";
        e.onSave = ^(NSString *val) {
            if (!weak) return;
            typeof(self) me = weak;
            me->_text = val ?: @"";
            [me.tableView reloadData];
        };
        [self.navigationController pushViewController:e animated:YES];
    } else if (ip.section == 1 && ip.row >= (NSInteger)_attachments.count) {
        if (_attachments.count >= kMaxAttachmentsPerTemplate) {
            [PVBookUI toast:@"Tối đa 5 đính kèm mỗi mẫu"];
            return;
        }
        NSInteger action = ip.row - (NSInteger)_attachments.count;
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
        if (!thread.length || PVChat.isGroup) {
            [PVBookUI toast:PVChat.isGroup ? @"Chỉ hỗ trợ gửi thử chat 1-1" : @"Mở một cuộc trò chuyện 1-1 trước"];
            return;
        }
        NSDictionary *tempTmpl = @{ @"id": @"preview", @"title": _title ?: @"Thử", @"text": _text ?: @"", @"attachments": [_attachments copy] };
        NSDictionary *plan = [PVAutoReplyPlus.shared planForTemplate:tempTmpl label:@"Gửi thử" senderName:PVChat.displayName];
        if (!plan) { [PVBookUI toast:@"Mẫu chưa có nội dung hoặc đính kèm"]; return; }
        [PVBookUI toast:@"Đang gửi thử…"];
        [PVAutoReplyPlus.shared sendPlan:plan toThread:thread completion:^(BOOL ok, NSString *summary) {
            [PVBookUI toast:summary];
        }];
    } else if (ip.section == 3) {
        if (self.isNew) {
            [self.navigationController popViewControllerAnimated:YES];
            return;
        }
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Xoá mẫu này?"
            message:@"Các luật đang dùng mẫu này sẽ tạm ngừng gửi cho tới khi chọn mẫu khác."
            preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
            PVAutoReplyPlus *store = PVAutoReplyPlus.shared;
            for (NSDictionary *att in self->_attachments) [store removeMediaForAttachment:att];
            for (NSDictionary *att in self->_removedMedia) [store removeMediaForAttachment:att];
            for (NSDictionary *att in self->_addedMedia) [store removeMediaForAttachment:att];
            [store.templates removeObjectIdenticalTo:self.tmpl];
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
        [PVBookUI toast:@"Đang lưu video vào mẫu…"];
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
        [PVBookUI toast:@"Đang lưu ảnh vào mẫu…"];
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
    // Detect movie UTI if user picked a video file from Files.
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

#pragma mark - Templates List

@interface PVReplyTemplatesController : UITableViewController
@property (nonatomic) BOOL picking;
@property (nonatomic, copy) void (^onPick)(NSDictionary *tmpl);
@end

@implementation PVReplyTemplatesController

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.picking ? @"Chọn mẫu trả lời" : @"Mẫu tin nhắn";
    self.view.tintColor = PVBizOrange();
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(addNew)];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (void)addNew {
    PVReplyTemplateEditController *e = [PVReplyTemplateEditController new];
    e.isNew = YES;
    e.tmpl = [@{
        @"id": NSUUID.UUID.UUIDString,
        @"title": @"",
        @"text": @"",
        @"attachments": [NSMutableArray array],
    } mutableCopy];
    __weak typeof(self) weak = self;
    if (self.picking) {
        e.onSaved = ^(NSMutableDictionary *saved) {
            if (weak.onPick) weak.onPick(saved);
        };
    }
    [self.navigationController pushViewController:e animated:YES];
}

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return MAX(1, (NSInteger)PVAutoReplyPlus.shared.templates.count);
}

- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return self.picking
        ? @"Chạm một mẫu để dùng cho luật từ khoá, hoặc bấm + để tạo mẫu mới."
        : @"Mỗi mẫu có thể gồm chữ, ảnh, video và tệp; dùng lại được cho nhiều từ khoá khác nhau.";
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = PVRPCell(UITableViewCellStyleSubtitle);
    NSArray *list = PVAutoReplyPlus.shared.templates;
    if (!list.count) {
        c.textLabel.text = @"Chưa có mẫu nào. Bấm + để tạo.";
        c.textLabel.textColor = UIColor.secondaryLabelColor;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    NSDictionary *tmpl = list[ip.row];
    NSArray *atts = [tmpl[@"attachments"] isKindOfClass:NSArray.class] ? tmpl[@"attachments"] : @[];
    NSString *badge = PVRPAttachmentBadge(atts);
    NSString *txt = [tmpl[@"text"] isKindOfClass:NSString.class] ? tmpl[@"text"] : @"";
    c.textLabel.text = tmpl[@"title"] ?: @"Mẫu";
    c.detailTextLabel.text = txt.length ? [NSString stringWithFormat:@"%@ · %@", badge, txt] : badge;
    c.detailTextLabel.numberOfLines = 2;
    c.imageView.image = PVTile(atts.count ? @"doc.on.doc.fill" : @"text.bubble.fill");
    c.accessoryType = self.picking ? UITableViewCellAccessoryNone : UITableViewCellAccessoryDisclosureIndicator;
    return c;
}

- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip {
    return !self.picking && PVAutoReplyPlus.shared.templates.count > 0;
}

- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
    PVAutoReplyPlus *store = PVAutoReplyPlus.shared;
    if (st != UITableViewCellEditingStyleDelete || ip.row >= (NSInteger)store.templates.count) return;
    NSDictionary *tmpl = store.templates[ip.row];
    for (NSDictionary *att in tmpl[@"attachments"]) [store removeMediaForAttachment:att];
    [store.templates removeObjectAtIndex:ip.row];
    [store save];
    [t reloadData];
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    NSArray *list = PVAutoReplyPlus.shared.templates;
    if (ip.row >= (NSInteger)list.count) return;
    NSMutableDictionary *tmpl = list[ip.row];
    if (self.picking) {
        if (self.onPick) self.onPick(tmpl);
        [self.navigationController popViewControllerAnimated:YES];
        return;
    }
    PVReplyTemplateEditController *e = [PVReplyTemplateEditController new];
    e.tmpl = tmpl;
    [self.navigationController pushViewController:e animated:YES];
}

@end

#pragma mark - Rule Editor

@interface PVReplyRuleEditController : UITableViewController
@property (nonatomic, strong) NSMutableDictionary *rule;
@property (nonatomic) BOOL isNew;
@end

@implementation PVReplyRuleEditController {
    NSString *_keywords;
    NSInteger _matchMode;
    BOOL _enabled;
    NSString *_templateId;
}

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.isNew ? @"Luật từ khoá mới" : @"Sửa luật từ khoá";
    self.view.tintColor = PVBizOrange();
    _keywords = [self.rule[@"keywords"] isKindOfClass:NSString.class] ? self.rule[@"keywords"] : @"";
    _matchMode = [self.rule[@"matchMode"] integerValue];
    _enabled = self.rule[@"enabled"] ? [self.rule[@"enabled"] boolValue] : YES;
    _templateId = [self.rule[@"templateId"] isKindOfClass:NSString.class] ? self.rule[@"templateId"] : nil;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(save)];
}

- (void)save {
    NSString *cleanKw = [_keywords stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!cleanKw.length) { [PVBookUI toast:@"Hãy nhập ít nhất 1 từ khoá"]; return; }
    if (!_templateId.length || ![PVAutoReplyPlus.shared templateWithId:_templateId]) {
        [PVBookUI toast:@"Hãy chọn mẫu tin nhắn sẽ gửi"];
        return;
    }
    self.rule[@"keywords"] = cleanKw;
    self.rule[@"matchMode"] = @(_matchMode);
    self.rule[@"enabled"] = @(_enabled);
    self.rule[@"templateId"] = _templateId;
    PVAutoReplyPlus *store = PVAutoReplyPlus.shared;
    if (self.isNew) [store.rules addObject:self.rule];
    [store save];
    [self.navigationController popViewControllerAnimated:YES];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return self.isNew ? 2 : 3; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 0 ? 3 : 1; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return @[ @"Điều kiện khớp", @"Mẫu tin nhắn sẽ gửi", @"" ][s];
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s == 0) return @"Nhiều từ khoá cách nhau bằng dấu phẩy. Không phân biệt hoa/thường và dấu tiếng Việt.";
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = PVRPCell(UITableViewCellStyleSubtitle);
    if (ip.section == 0 && ip.row == 0) {
        UISwitch *sw = [UISwitch new];
        sw.onTintColor = PVBizOrange();
        sw.on = _enabled;
        [sw addTarget:self action:@selector(toggleEnabled:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.text = @"Bật luật này";
        c.imageView.image = PVTile(@"power");
    } else if (ip.section == 0 && ip.row == 1) {
        c.textLabel.text = _keywords.length ? _keywords : @"Nhập từ khoá (vd: giá, báo giá, bg)";
        c.textLabel.textColor = _keywords.length ? UIColor.labelColor : UIColor.secondaryLabelColor;
        c.imageView.image = PVTile(@"key.fill");
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (ip.section == 0) {
        c.textLabel.text = @"Kiểu khớp";
        c.detailTextLabel.text = PVRPMatchModeName(_matchMode);
        c.imageView.image = PVTile(@"slider.horizontal.3");
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (ip.section == 1) {
        NSDictionary *tmpl = [PVAutoReplyPlus.shared templateWithId:_templateId];
        if (tmpl) {
            c.textLabel.text = tmpl[@"title"] ?: @"Mẫu";
            c.detailTextLabel.text = PVRPAttachmentBadge(tmpl[@"attachments"]);
        } else {
            c.textLabel.text = @"Chọn mẫu tin nhắn";
            c.textLabel.textColor = PVBizOrange();
        }
        c.imageView.image = PVTile(@"doc.on.doc.fill");
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else {
        c.textLabel.text = @"Xoá luật này";
        c.textLabel.textColor = UIColor.systemRedColor;
        c.textLabel.textAlignment = NSTextAlignmentCenter;
    }
    return c;
}

- (void)toggleEnabled:(UISwitch *)sw { _enabled = sw.on; }

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    __weak typeof(self) weak = self;
    if (ip.section == 0 && ip.row == 1) {
        PVRPPromptText(self, @"Từ khoá", _keywords, @"giá, báo giá, bao nhiêu", ^(NSString *s) {
            if (!weak) return;
            typeof(self) me = weak;
            me->_keywords = s;
            [me.tableView reloadData];
        });
    } else if (ip.section == 0 && ip.row == 2) {
        UIAlertController *s = [UIAlertController alertControllerWithTitle:@"Kiểu khớp từ khoá" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        for (NSNumber *m in @[ @(PVMatchContains), @(PVMatchExact), @(PVMatchPrefix) ]) {
            [s addAction:[UIAlertAction actionWithTitle:PVRPMatchModeName(m.integerValue) style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
                self->_matchMode = m.integerValue;
                [self.tableView reloadData];
            }]];
        }
        [s addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        s.popoverPresentationController.sourceView = [t cellForRowAtIndexPath:ip];
        [self presentViewController:s animated:YES completion:nil];
    } else if (ip.section == 1) {
        PVReplyTemplatesController *picker = [PVReplyTemplatesController new];
        picker.picking = YES;
        picker.onPick = ^(NSDictionary *tmpl) {
            if (!weak) return;
            typeof(self) me = weak;
            me->_templateId = tmpl[@"id"];
            [me.tableView reloadData];
        };
        [self.navigationController pushViewController:picker animated:YES];
    } else if (ip.section == 2) {
        [PVAutoReplyPlus.shared.rules removeObjectIdenticalTo:self.rule];
        [PVAutoReplyPlus.shared save];
        [self.navigationController popViewControllerAnimated:YES];
    }
}

@end

#pragma mark - Main Controller

@interface PVAutoReplyPlusController : UITableViewController
@end

@implementation PVAutoReplyPlusController

static NSString *PVRPCooldownText(NSInteger sec) {
    if (sec <= 0) return @"Không chờ";
    if (sec < 60) return [NSString stringWithFormat:@"%ld giây", (long)sec];
    if (sec < 3600) return [NSString stringWithFormat:@"%ld phút", (long)(sec / 60)];
    return [NSString stringWithFormat:@"%ld giờ", (long)(sec / 3600)];
}

static NSString *PVRPDelayText(NSInteger sec) {
    if (sec <= 1) return @"Nhanh (1 giây)";
    if (sec >= 5) return @"Chậm (5 giây)";
    return @"Tự nhiên (2 giây)";
}

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Auto từ khoá (1-1)";
    self.view.tintColor = PVBizOrange();
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 5; }

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    if (s == 0) return 5;
    if (s == 1) return 1;
    if (s == 2) return (NSInteger)PVAutoReplyPlus.shared.rules.count + 1;
    if (s == 3) return 2;
    return MAX(1, (NSInteger)PVAutoReplyPlus.shared.recentLog.count);
}

- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return @[ @"Cài đặt (chỉ tin nhắn riêng 1-1)", @"Bộ mẫu tin nhắn", @"Luật trả lời theo từ khoá", @"Thử nghiệm", @"Hoạt động gần đây" ][s];
}

- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s == 0) return @"Hoạt động độc lập với Tin nhắn vắng mặt: chỉ gửi khi tin nhắn riêng 1-1 khớp từ khoá, không gửi trong nhóm và không bị giới hạn giờ làm việc.";
    if (s == 1) return @"Soạn sẵn mẫu gồm chữ (hỗ trợ {tên}), ảnh, video hoặc tệp (PDF, Word, ZIP…) rồi gắn cho các luật từ khoá bên dưới.";
    if (s == 2) return @"Ưu tiên: Khớp chính xác → Bắt đầu bằng → Chứa từ khoá dài nhất. Vuốt sang trái để xoá nhanh.";
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = PVRPCell(UITableViewCellStyleSubtitle);
    NSUserDefaults *d = PVRPPrefs();
    PVAutoReplyPlus *store = PVAutoReplyPlus.shared;

    if (ip.section == 0) {
        if (ip.row == 0) {
            UISwitch *sw = [UISwitch new]; sw.onTintColor = PVBizOrange();
            sw.on = [d boolForKey:PVKeywordReplyKeyEnabled];
            [sw addTarget:self action:@selector(toggleEnabled:) forControlEvents:UIControlEventValueChanged];
            c.accessoryView = sw; c.selectionStyle = UITableViewCellSelectionStyleNone;
            c.textLabel.text = @"Bật Auto trả lời từ khoá";
            c.imageView.image = PVTile(@"text.bubble.fill");
        } else if (ip.row == 1) {
            UISwitch *sw = [UISwitch new]; sw.onTintColor = PVBizOrange();
            sw.on = store.exclusiveWithAway;
            [sw addTarget:self action:@selector(toggleExclusive:) forControlEvents:UIControlEventValueChanged];
            c.accessoryView = sw; c.selectionStyle = UITableViewCellSelectionStyleNone;
            c.textLabel.text = @"Không bật cùng Tin vắng mặt";
            c.detailTextLabel.text = @"Chặn bật đồng thời Auto từ khoá và Tự trả lời khi vắng";
            c.imageView.image = PVTile(@"arrow.triangle.branch");
        } else if (ip.row == 2) {
            UISwitch *sw = [UISwitch new]; sw.onTintColor = PVBizOrange();
            sw.on = [d boolForKey:PVKeywordReplyKeyOnlyBackground];
            [sw addTarget:self action:@selector(toggleOnlyBackground:) forControlEvents:UIControlEventValueChanged];
            c.accessoryView = sw; c.selectionStyle = UITableViewCellSelectionStyleNone;
            c.textLabel.text = @"Chỉ trả lời khi Zalo chạy nền";
            c.detailTextLabel.text = @"Tắt: trả lời mọi lúc 24/7 · Bật: tạm dừng khi đang mở Zalo";
            c.imageView.image = PVTile(@"moon.fill");
        } else if (ip.row == 3) {
            NSInteger sec = [d integerForKey:PVKeywordReplyKeyCooldownSec];
            c.textLabel.text = @"Chống lặp cùng 1 từ khoá";
            c.detailTextLabel.text = [NSString stringWithFormat:@"%@ · hỏi từ khoá khác vẫn trả lời ngay", PVRPCooldownText(sec)];
            c.imageView.image = PVTile(@"timer");
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else {
            NSInteger delay = [d integerForKey:PVKeywordReplyKeyDelaySec];
            c.textLabel.text = @"Độ trễ trước khi gửi";
            c.detailTextLabel.text = PVRPDelayText(delay);
            c.imageView.image = PVTile(@"bolt.fill");
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
    } else if (ip.section == 1) {
        c.textLabel.text = @"Quản lý mẫu tin nhắn & đính kèm";
        c.detailTextLabel.text = [NSString stringWithFormat:@"%lu mẫu (chữ, ảnh, video, tệp)", (unsigned long)store.templateCount];
        c.imageView.image = PVTile(@"doc.on.doc.fill");
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (ip.section == 2) {
        if (ip.row == (NSInteger)store.rules.count) {
            c.textLabel.text = @"Thêm luật từ khoá";
            c.textLabel.textColor = PVBizOrange();
            c.imageView.image = PVTile(@"plus.circle.fill");
        } else {
            NSDictionary *r = store.rules[ip.row];
            NSDictionary *tmpl = [store templateWithId:r[@"templateId"]];
            BOOL on = [r[@"enabled"] boolValue];
            c.textLabel.text = r[@"keywords"] ?: @"(trống)";
            c.textLabel.textColor = on ? UIColor.labelColor : UIColor.secondaryLabelColor;
            NSString *badge = tmpl ? PVRPAttachmentBadge(tmpl[@"attachments"]) : @"Chưa chọn mẫu";
            c.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@ · %@%@",
                                      PVRPMatchModeName([r[@"matchMode"] integerValue]),
                                      tmpl ? (tmpl[@"title"] ?: @"Mẫu") : @"!",
                                      badge,
                                      on ? @"" : @" · Đang tắt"];
            c.imageView.image = PVTile(@"key.fill");
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
    } else if (ip.section == 3 && ip.row == 0) {
        c.textLabel.text = @"Thử khớp một tin nhắn";
        c.detailTextLabel.text = @"Gõ thử tin khách nhắn để xem mẫu & đính kèm sẽ gửi";
        c.imageView.image = PVTile(@"play.circle.fill");
    } else if (ip.section == 3) {
        BOOL canSend = PVChat.threadId.length > 0 && !PVChat.isGroup;
        c.textLabel.text = @"Gửi thử một mẫu vào chat đang mở";
        c.detailTextLabel.text = canSend
            ? [@"Gửi cho: " stringByAppendingString:PVChat.displayName ?: PVChat.threadId]
            : (PVChat.isGroup ? @"Đang mở nhóm — chỉ gửi thử chat 1-1" : @"Mở một chat 1-1 trước rồi quay lại đây");
        c.imageView.image = PVTile(@"paperplane.fill");
    } else {
        NSArray *log = store.recentLog;
        c.textLabel.font = [UIFont systemFontOfSize:14];
        c.textLabel.text = log.count ? log[ip.row] : @"Chưa có hoạt động";
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    return c;
}

- (void)toggleEnabled:(UISwitch *)sw {
    if (!sw.on) { PVRPStopReply(); return; }
    PVRPAskEnable(self, ^(BOOL on) { [sw setOn:on animated:YES]; [self.tableView reloadData]; });
}

- (void)toggleExclusive:(UISwitch *)sw {
    [PVRPPrefs() setBool:sw.on forKey:PVKeywordReplyKeyExclusive];
    if (sw.on && PVAutoReplyPlus.shared.enabled && [PVRPPrefs() boolForKey:PVReplyKeyEnabled]) {
        PVRPDisableAway();
        [PVBookUI toast:@"Đã tự tắt Tin nhắn vắng mặt"];
        [self.tableView reloadData];
    }
}

- (void)toggleOnlyBackground:(UISwitch *)sw {
    [PVRPPrefs() setBool:sw.on forKey:PVKeywordReplyKeyOnlyBackground];
}

- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip {
    return ip.section == 2 && ip.row < (NSInteger)PVAutoReplyPlus.shared.rules.count;
}

- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
    PVAutoReplyPlus *store = PVAutoReplyPlus.shared;
    if (st != UITableViewCellEditingStyleDelete || ip.row >= (NSInteger)store.rules.count) return;
    [store.rules removeObjectAtIndex:ip.row];
    [store save];
    [t reloadData];
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    NSUserDefaults *d = PVRPPrefs();
    PVAutoReplyPlus *store = PVAutoReplyPlus.shared;

    if (ip.section == 0 && ip.row == 3) {
        UIAlertController *s = [UIAlertController alertControllerWithTitle:@"Chống lặp cùng 1 từ khoá" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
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
        for (NSNumber *sec in @[ @1, @2, @5 ]) {
            [s addAction:[UIAlertAction actionWithTitle:PVRPDelayText(sec.integerValue) style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
                [d setInteger:sec.integerValue forKey:PVKeywordReplyKeyDelaySec];
                [self.tableView reloadData];
            }]];
        }
        [s addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
        s.popoverPresentationController.sourceView = [t cellForRowAtIndexPath:ip];
        [self presentViewController:s animated:YES completion:nil];
    } else if (ip.section == 1) {
        [self.navigationController pushViewController:[PVReplyTemplatesController new] animated:YES];
    } else if (ip.section == 2) {
        PVReplyRuleEditController *e = [PVReplyRuleEditController new];
        if (ip.row == (NSInteger)store.rules.count) {
            e.isNew = YES;
            e.rule = [@{
                @"id": NSUUID.UUID.UUIDString,
                @"enabled": @YES,
                @"keywords": @"",
                @"matchMode": @(PVMatchContains),
                @"templateId": store.templates.firstObject[@"id"] ?: @"",
            } mutableCopy];
        } else {
            e.rule = store.rules[ip.row];
        }
        [self.navigationController pushViewController:e animated:YES];
    } else if (ip.section == 3 && ip.row == 0) {
        PVRPPromptText(self, @"Khách nhắn gì?", @"", @"Ví dụ: shop ơi cho xin báo giá", ^(NSString *s) {
            UIAlertController *res = [UIAlertController alertControllerWithTitle:@"Kết quả khớp"
                message:[store previewForText:s] preferredStyle:UIAlertControllerStyleAlert];
            [res addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:res animated:YES completion:nil];
        });
    } else if (ip.section == 3) {
        NSString *thread = PVChat.threadId;
        if (!thread.length || PVChat.isGroup) {
            [PVBookUI toast:PVChat.isGroup ? @"Chỉ hỗ trợ gửi thử chat 1-1" : @"Mở một chat 1-1 trước"];
            return;
        }
        PVReplyTemplatesController *picker = [PVReplyTemplatesController new];
        picker.picking = YES;
        picker.onPick = ^(NSDictionary *tmpl) {
            NSDictionary *plan = [store planForTemplate:tmpl label:@"Gửi thử" senderName:PVChat.displayName];
            if (!plan) { [PVBookUI toast:@"Mẫu trống"]; return; }
            [PVBookUI toast:@"Đang gửi thử…"];
            [store sendPlan:plan toThread:thread completion:^(BOOL ok, NSString *summary) {
                [PVBookUI toast:summary];
            }];
        };
        [self.navigationController pushViewController:picker animated:YES];
    }
}

@end

@implementation PVAutoReplyPlus (UI)
+ (UIViewController *)controller {
    return [PVAutoReplyPlusController new];
}

+ (void)checkCanEnableAwayFrom:(UIViewController *)from proceed:(void (^)(BOOL canProceed))proceed {
    if (!(PVAutoReplyPlus.shared.enabled && PVAutoReplyPlus.shared.exclusiveWithAway)) {
        if (proceed) proceed(YES);
        return;
    }
    UIAlertController *warn = [UIAlertController alertControllerWithTitle:@"Không thể bật đồng thời"
        message:@"\"Auto trả lời theo từ khoá\" đang bật và tuỳ chọn chặn bật đồng thời đang được kích hoạt. Bạn muốn tắt Auto từ khoá để tiếp tục bật Tin nhắn vắng mặt?"
        preferredStyle:UIAlertControllerStyleAlert];
    [warn addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) {
        if (proceed) proceed(NO);
    }]];
    [warn addAction:[UIAlertAction actionWithTitle:@"Tắt Auto từ khoá & Tiếp tục" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        [PVAutoReplyPlus.shared disableKeywordReply];
        [PVBookUI toast:@"Đã tắt Auto trả lời theo từ khoá"];
        if (proceed) proceed(YES);
    }]];
    [from presentViewController:warn animated:YES completion:nil];
}
@end
