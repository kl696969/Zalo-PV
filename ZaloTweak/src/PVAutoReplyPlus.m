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

NSString *const PVReplyKeyKeywordOnly = @"pvar.keywordOnly";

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

- (void)load {
    if (_loaded) return;
    _loaded = YES;
    [PVRPPrefs() registerDefaults:@{ PVReplyKeyKeywordOnly: @NO }];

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

    // Chuyển đổi 1 lần từ danh sách luật cũ (PVReplyKeyRules) sang bộ Mẫu + Luật mới.
    if (!hasT && !hasR) {
        NSArray *legacy = [PVRPPrefs() arrayForKey:PVReplyKeyRules];
        if (!legacy.count) {
            legacy = @[
                @{ @"keywords": @"giá, bao nhiêu, bn, báo giá", @"text": @"Chào {tên}, bạn gửi giúp mình ảnh hoặc mã sản phẩm, mình kiểm tra giá rồi báo bạn ngay nhé." },
                @{ @"keywords": @"ship, phí giao, vận chuyển", @"text": @"Bạn cho mình xin địa chỉ nhận hàng để mình báo phí giao nhé." },
                @{ @"keywords": @"còn hàng, còn không, còn size, còn màu", @"text": @"Bạn cho mình xin mẫu, màu và size cần mua để mình kiểm tra hàng nhé." },
            ];
        }
        for (NSDictionary *old in legacy) {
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
        return [self planForTemplate:tmpl label:label senderName:senderName];
    }

    if ([PVRPPrefs() boolForKey:PVReplyKeyKeywordOnly]) return nil;

    NSString *away = [PVRPPrefs() stringForKey:PVReplyKeyAway];
    if (!away.length) return nil;
    return @{
        @"sig": @"away",
        @"label": @"Tin vắng mặt mặc định",
        @"text": [PVBook.shared fill:away name:senderName],
        @"attachments": @[],
    };
}

- (NSString *)previewForText:(NSString *)text {
    NSDictionary *plan = [self matchPlanForText:text senderName:@"Khách"];
    if (!plan) return @"Không gửi (đang bật \"Chỉ trả lời khi khớp từ khoá\").";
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
        [PVAutoReply.shared note:[NSString stringWithFormat:@"  %@", summary]];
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
    else    { failed++; [PVAutoReply.shared note:[NSString stringWithFormat:@"  lỗi gửi %@", tag]]; }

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

static void PVRPAskEnable(UIViewController *from, void (^done)(BOOL on)) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Bật tự trả lời tin nhắn riêng?"
        message:@"Chỉ trả lời chat 1-1, không can thiệp trong nhóm. Tài khoản cá nhân tự động gửi tin là trái điều khoản của Zalo và có thể bị hạn chế. Zalo cần chạy nền và sẽ hao pin hơn."
        preferredStyle:UIAlertControllerStyleAlert];
    void (^turnOn)(BOOL) = ^(BOOL always) {
        [PVRPPrefs() setBool:YES forKey:PVReplyKeyEnabled];
        [PVRPPrefs() setBool:always forKey:PVReplyKeyAlways];
        [PVAutoReply.shared forgetReplied];
        done(YES);
    };
    [a addAction:[UIAlertAction actionWithTitle:@"Chỉ khi tôi không mở Zalo" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { turnOn(NO); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Mọi lúc, cả khi đang mở Zalo" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { turnOn(YES); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) { done(NO); }]];
    [from presentViewController:a animated:YES completion:nil];
}

static void PVRPStopReply(void) {
    [PVRPPrefs() setBool:NO forKey:PVReplyKeyEnabled];
    [PVRPPrefs() setObject:NSUUID.UUID.UUIDString forKey:@"pvar.cancelled"];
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

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Tự trả lời (1-1)";
    self.view.tintColor = PVBizOrange();
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 5; }

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    if (s == 0) return 6;
    if (s == 1) return 1;
    if (s == 2) return (NSInteger)PVAutoReplyPlus.shared.rules.count + 1;
    if (s == 3) return 2;
    return MAX(1, (NSInteger)PVAutoReply.shared.recentLog.count);
}

- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return @[ @"Cài đặt (chỉ tin nhắn riêng)", @"Mẫu tin nhắn", @"Luật trả lời theo từ khoá", @"Thử nghiệm", @"Hoạt động gần đây" ][s];
}

- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s == 0) return @"Chỉ tự trả lời chat riêng 1-1, tuyệt đối không can thiệp trong nhóm. Đừng vuốt tắt Zalo trong đa nhiệm để tự trả lời nền hoạt động.";
    if (s == 1) return @"Soạn sẵn mẫu gồm chữ, ảnh, video hoặc tệp (PDF, Word, ZIP…) rồi gắn cho các luật từ khoá bên dưới.";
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
            sw.on = [d boolForKey:PVReplyKeyEnabled];
            [sw addTarget:self action:@selector(toggleEnabled:) forControlEvents:UIControlEventValueChanged];
            c.accessoryView = sw; c.selectionStyle = UITableViewCellSelectionStyleNone;
            c.textLabel.text = @"Tự trả lời tin nhắn riêng";
            c.imageView.image = PVTile(@"arrowshape.turn.up.left.fill");
        } else if (ip.row == 1) {
            UISwitch *sw = [UISwitch new]; sw.onTintColor = PVBizOrange();
            sw.on = [d boolForKey:PVReplyKeyAlways];
            [sw addTarget:self action:@selector(toggleAlways:) forControlEvents:UIControlEventValueChanged];
            c.accessoryView = sw; c.selectionStyle = UITableViewCellSelectionStyleNone;
            c.textLabel.text = @"Trả lời cả khi đang mở Zalo";
            c.detailTextLabel.text = @"Bật để thử ngay hoặc để máy tự trả lời mọi lúc";
            c.imageView.image = PVTile(@"bolt.fill");
        } else if (ip.row == 2) {
            UISwitch *sw = [UISwitch new]; sw.onTintColor = PVBizOrange();
            sw.on = [d boolForKey:PVReplyKeyKeywordOnly];
            [sw addTarget:self action:@selector(toggleKeywordOnly:) forControlEvents:UIControlEventValueChanged];
            c.accessoryView = sw; c.selectionStyle = UITableViewCellSelectionStyleNone;
            c.textLabel.text = @"Chỉ trả lời khi khớp từ khoá";
            c.detailTextLabel.text = @"Bật: bỏ qua tin không khớp, không gửi tin vắng mặt";
            c.imageView.image = PVTile(@"line.3.horizontal.decrease.circle.fill");
        } else if (ip.row == 3) {
            c.textLabel.text = @"Tin vắng mặt mặc định";
            c.detailTextLabel.text = [d boolForKey:PVReplyKeyKeywordOnly]
                ? @"Đang tắt (chỉ trả lời theo từ khoá)"
                : ([d stringForKey:PVReplyKeyAway] ?: @"");
            c.imageView.image = PVTile(@"text.bubble.fill");
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else if (ip.row == 4) {
            NSInteger m = [d integerForKey:PVReplyKeyCooldown];
            c.textLabel.text = @"Mỗi người chỉ trả lời 1 lần trong";
            c.detailTextLabel.text = m <= 0 ? @"Không chờ (mỗi tin đều trả lời)"
                : (m >= 60 ? [NSString stringWithFormat:@"%ld giờ", (long)m / 60] : [NSString stringWithFormat:@"%ld phút", (long)m]);
            c.imageView.image = PVTile(@"timer");
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else {
            c.textLabel.text = @"Giờ làm việc";
            c.detailTextLabel.text = PVBizHoursSummary();
            c.imageView.image = PVTile(@"clock.fill");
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
        NSArray *log = PVAutoReply.shared.recentLog;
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

- (void)toggleAlways:(UISwitch *)sw {
    [PVRPPrefs() setBool:sw.on forKey:PVReplyKeyAlways];
    if (sw.on) [PVAutoReply.shared forgetReplied];
}

- (void)toggleKeywordOnly:(UISwitch *)sw {
    [PVRPPrefs() setBool:sw.on forKey:PVReplyKeyKeywordOnly];
    [self.tableView reloadData];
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
        PVRPPromptText(self, @"Tin vắng mặt mặc định", [d stringForKey:PVReplyKeyAway] ?: @"", @"Nội dung", ^(NSString *s) {
            if (s.length) { [d setObject:s forKey:PVReplyKeyAway]; [self.tableView reloadData]; }
        });
    } else if (ip.section == 0 && ip.row == 4) {
        UIAlertController *s = [UIAlertController alertControllerWithTitle:@"Khoảng chờ cho mỗi người" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        for (NSNumber *m in @[ @0, @5, @30, @60, @120, @360, @1440 ]) {
            NSString *label = m.integerValue <= 0 ? @"Không chờ"
                : (m.integerValue >= 60 ? [NSString stringWithFormat:@"%ld giờ", (long)m.integerValue / 60]
                                        : [NSString stringWithFormat:@"%ld phút", (long)m.integerValue]);
            [s addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
                [d setInteger:m.integerValue forKey:PVReplyKeyCooldown];
                [self.tableView reloadData];
            }]];
        }
        [s addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
        s.popoverPresentationController.sourceView = [t cellForRowAtIndexPath:ip];
        [self presentViewController:s animated:YES completion:nil];
    } else if (ip.section == 0 && ip.row == 5) {
        [self.navigationController pushViewController:[PVBizPlus hoursController] animated:YES];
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
@end
