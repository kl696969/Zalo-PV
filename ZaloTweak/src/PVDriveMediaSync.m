// SPDX-License-Identifier: GPL-3.0-or-later
// PVDriveMediaSync — Mở rộng sao lưu & khôi phục Google Drive gốc của Zalo
// (CloudDBMediaSyncManager / ZAGDriveService) cho Video, Tập tin và Tin nhắn thoại.
//
// Nguyên tắc an toàn:
// - Không đụng vào gói .zip ảnh gốc của Zalo.
// - Không gắn khoá metadata @"user" lên tệp tải lên để tránh bộ dọn rác ảnh Zalo động chạm.
// - Dùng khoá riêng @"zpv_uid" + @"zpv" = @"1" + @"k" = @"v"|@"f"|@"a" trong appDataFolder.
#import "PVDriveMediaSync.h"
#import "PVLog.h"
#import <UIKit/UIKit.h>
#import <CommonCrypto/CommonDigest.h>
#import <objc/runtime.h>
#import <objc/message.h>

static NSString *const PVDrivePropUid = @"zpv_uid";
static NSString *const PVDrivePropTag = @"zpv";
static NSString *const PVDrivePropKind = @"k";
static NSString *const PVDriveCloudPrefix = @"zpv1_";
static NSString *const PVDriveSyncedCountPrefix = @"pvdms.syncedCount.";
static NSString *const PVDriveRestoredCountPrefix = @"pvdms.restoredCount.";

static const unsigned long long PVDriveMaxFileBytes = 500ULL * 1024 * 1024;
static const NSUInteger PVDriveMaxRelPathBytes = 600;
static const NSTimeInterval PVDriveBackupCooldownSec = 15.0;
static const NSTimeInterval PVDriveRestoreCooldownSec = 15.0;

typedef void (^PVGDriveCompletion)(id resultObj, id ticket, NSError *error);

#pragma mark - Forward Declarations (Zalo 261202.1)

@interface NSObject (PVDriveZaloAPI)
// CloudDBFlowManager
+ (id)sharedCloudDBFlowManager;
- (id)mediaSyncMgr;

// CloudDBMediaSyncManager
- (BOOL)isAuthorized;
- (BOOL)isBackingUp;
- (BOOL)isRestoring;
- (NSString *)userId;
- (id)service;
- (id)cloudDriveFactory;
- (void)zaChatMediaSyncSession:(id)session didFinishWithSuccessRate:(double)rate error:(NSError *)error;
- (void)didChangeSyncMsgProcessState:(BOOL)inProgress error:(NSError *)error;
- (void)executeBackupAfterPrepareMsgError:(NSError *)error;
- (void)zaGDriveFilesCacheSession:(id)session didFinishSyncDriveListFilesWithError:(NSError *)error;
- (void)_startRestoreRealtime;
- (void)zaChatMediaDeleteAllSessionDelegate:(id)session successRate:(double)rate error:(NSError *)error;

// ZAGDriveService / Factory / APIs
- (NSString *)appDataFolder;
- (id)executeApi:(id)api completionHandler:(PVGDriveCompletion)completion;
- (id)createListApi;
- (id)createFile;
- (id)createUploadApiWithFile:(id)file fileURL:(NSURL *)fileURL;
- (id)createDownloadApiWithFile:(id)file destinationFileURL:(NSURL *)fileURL;
- (id)createDeleteApiWithFile:(id)file;
- (void)setSpaces:(NSString *)spaces;
- (void)setPageSize:(int)pageSize;
- (void)setShouldFetchAllPages:(BOOL)shouldFetchAllPages;
- (void)setCustomQuery:(NSString *)customQuery;

// ZAGDriveListObject / ZAGDriveFileObject
- (NSDictionary *)idFiles;
- (NSDictionary *)files;
- (NSString *)name;
- (void)setName:(NSString *)name;
- (NSString *)identifier;
- (NSString *)mimeType;
- (void)setMimeType:(NSString *)mimeType;
- (NSDictionary *)properties;
- (void)setProperties:(NSDictionary *)properties;

// CDBGDriveBackupDetailViewController
- (id)photoItem;
- (void)_reloadContent;
- (void)_setValue:(id)value onItem:(id)item;

// ChatEntity
- (NSString *)_localFilePath;
- (BOOL)isExpiredMediaUrl;
- (BOOL)isExpiredFileUrl;
- (BOOL)isMessageVideo;
- (BOOL)isVideoGIF;
- (BOOL)isVideoStream;
- (int)mediatype;

// ChatDownloadQueueManager
+ (NSString *)videoFilePath:(id)chat;

// ZAChatFileManager
+ (NSString *)getFilePathForChatEntity:(id)chat createIfNeed:(BOOL)createIfNeed;
+ (NSString *)getFileNameFromChatEntity:(id)chat;
+ (NSString *)getOldResourceFilePathWithChatEntity:(id)chat fileName:(NSString *)fileName;
- (BOOL)hasFileOwnerWithChatEntity:(id)chat;
- (BOOL)addFileOwnerWithChatEntity:(id)chat;

// NSString (ZAAddition)
+ (NSString *)createMediaFilePathFromUidByOwnerId:(NSString *)ownerId
                                     withToUserId:(NSString *)toUserId
                                      withMediaId:(NSString *)mediaId
                                    withExtension:(NSString *)extension
                                 shouldCreatePath:(BOOL)shouldCreatePath;

// ZAVideoPlayingCache
- (id)_tryGetVideoURLForNormalVideoWithChatEntity:(id)chat;
@end

#pragma mark - Scan Item

@interface PVDriveScanItem : NSObject
@property (nonatomic, copy) NSString *relPath;
@property (nonatomic, copy) NSString *absPath;
@property (nonatomic, copy) NSString *kind;      // @"v" | @"f" | @"a"
@property (nonatomic, copy) NSString *cloudName;
@property (nonatomic, copy) NSString *mimeType;
@property (nonatomic, assign) unsigned long long fileSize;
@end

@implementation PVDriveScanItem
@end

#pragma mark - Safe Helpers

static long long PVDriveRemoteFileSize(id obj) {
    if (!obj || ![obj respondsToSelector:@selector(size)]) return 0;
    @try {
        return ((long long (*)(id, SEL))objc_msgSend)(obj, @selector(size));
    } @catch (NSException *e) {
        return 0;
    }
}

static NSString *PVDriveDocumentsDir(void) {
    NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *dir = paths.firstObject;
    return dir.length ? dir.stringByStandardizingPath : nil;
}

static NSString *PVDriveSHA1Hex16(NSString *input) {
    NSData *data = [input dataUsingEncoding:NSUTF8StringEncoding];
    if (!data.length) return @"0000000000000000";
    unsigned char digest[CC_SHA1_DIGEST_LENGTH];
    CC_SHA1(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:16];
    for (int i = 0; i < 8; i++) {
        [hex appendFormat:@"%02x", digest[i]];
    }
    return hex;
}

static NSString *PVDriveBase64URLEncode(NSString *text) {
    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
    if (!data.length) return nil;
    NSString *b64 = [data base64EncodedStringWithOptions:0];
    b64 = [b64 stringByReplacingOccurrencesOfString:@"+" withString:@"-"];
    b64 = [b64 stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    b64 = [b64 stringByReplacingOccurrencesOfString:@"=" withString:@""];
    return b64;
}

static NSString *PVDriveBase64URLDecode(NSString *encoded) {
    if (!encoded.length) return nil;
    NSString *b64 = [encoded stringByReplacingOccurrencesOfString:@"-" withString:@"+"];
    b64 = [b64 stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    NSUInteger mod = b64.length % 4;
    if (mod == 2) b64 = [b64 stringByAppendingString:@"=="];
    else if (mod == 3) b64 = [b64 stringByAppendingString:@"="];
    else if (mod == 1) return nil;
    NSData *data = [[NSData alloc] initWithBase64EncodedString:b64 options:0];
    if (!data.length) return nil;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

static NSString *PVDriveCloudNameForRelPath(NSString *userId, NSString *relPath) {
    NSData *utf8 = [relPath dataUsingEncoding:NSUTF8StringEncoding];
    if (!utf8.length || utf8.length > PVDriveMaxRelPathBytes) return nil;
    NSString *enc = PVDriveBase64URLEncode(relPath);
    if (!enc.length) return nil;
    NSString *hash = PVDriveSHA1Hex16([NSString stringWithFormat:@"%@:%@", userId ?: @"", relPath]);
    return [NSString stringWithFormat:@"%@%@_%@", PVDriveCloudPrefix, hash, enc];
}

static NSString *PVDriveValidatedRelPathFromCloudName(NSString *cloudName, NSString *docsDir) {
    if (![cloudName isKindOfClass:NSString.class] || ![cloudName hasPrefix:PVDriveCloudPrefix]) return nil;
    if (!docsDir.length) return nil;
    NSString *rest = [cloudName substringFromIndex:PVDriveCloudPrefix.length];
    NSRange sep = [rest rangeOfString:@"_"];
    if (sep.location == NSNotFound || sep.location != 16 || sep.location + 1 >= rest.length) return nil;
    NSString *enc = [rest substringFromIndex:sep.location + 1];
    NSString *rel = PVDriveBase64URLDecode(enc);
    if (!rel.length) return nil;
    if ([rel hasPrefix:@"/"] || [rel hasPrefix:@"\\"] || [rel containsString:@"\\"]) return nil;
    NSData *relData = [rel dataUsingEncoding:NSUTF8StringEncoding];
    if (!relData.length || memchr(relData.bytes, '\0', relData.length) != NULL) return nil;
    NSArray<NSString *> *parts = [rel componentsSeparatedByString:@"/"];
    if (!parts.count) return nil;
    for (NSString *p in parts) {
        if (!p.length || [p isEqualToString:@"."] || [p isEqualToString:@".."]) return nil;
    }
    NSString *stdDocs = docsDir.stringByStandardizingPath;
    NSString *resolved = [stdDocs stringByAppendingPathComponent:rel].stringByStandardizingPath;
    NSString *prefix = [stdDocs hasSuffix:@"/"] ? stdDocs : [stdDocs stringByAppendingString:@"/"];
    if (![resolved hasPrefix:prefix]) return nil;
    return rel;
}

static NSString *PVDriveEscapeQueryValue(NSString *val) {
    if (!val.length) return @"";
    NSString *s = [val stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
    s = [s stringByReplacingOccurrencesOfString:@"'" withString:@"\\'"];
    return s;
}

static NSString *PVDriveMimeTypeForExt(NSString *ext) {
    static NSDictionary<NSString *, NSString *> *map;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        map = @{
            @"mp4": @"video/mp4",
            @"m4v": @"video/mp4",
            @"mov": @"video/quicktime",
            @"avi": @"video/x-msvideo",
            @"mkv": @"video/x-matroska",
            @"amr": @"audio/amr",
            @"aac": @"audio/aac",
            @"m4a": @"audio/mp4",
            @"mp3": @"audio/mpeg",
            @"opus": @"audio/opus",
            @"caf": @"audio/x-caf",
            @"wav": @"audio/wav",
            @"ogg": @"audio/ogg",
            @"3gp": @"audio/3gpp",
            @"pdf": @"application/pdf",
            @"zip": @"application/zip",
            @"rar": @"application/vnd.rar",
            @"7z": @"application/x-7z-compressed",
            @"txt": @"text/plain",
            @"csv": @"text/csv",
            @"json": @"application/json",
            @"doc": @"application/msword",
            @"docx": @"application/vnd.openxmlformats-officedocument.wordprocessingml.document",
            @"xls": @"application/vnd.ms-excel",
            @"xlsx": @"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
            @"ppt": @"application/vnd.ms-powerpoint",
            @"pptx": @"application/vnd.openxmlformats-officedocument.presentationml.presentation",
        };
    });
    NSString *m = ext.length ? map[ext.lowercaseString] : nil;
    return m.length ? m : @"application/octet-stream";
}

static NSSet<NSString *> *PVDriveVideoExts(void) {
    static NSSet<NSString *> *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [NSSet setWithArray:@[@"mp4", @"mov", @"m4v", @"avi", @"mkv"]]; });
    return s;
}

static NSSet<NSString *> *PVDriveVoiceExts(void) {
    static NSSet<NSString *> *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [NSSet setWithArray:@[@"amr", @"aac", @"m4a", @"mp3", @"opus", @"caf", @"wav", @"ogg", @"3gp"]]; });
    return s;
}

static NSSet<NSString *> *PVDriveLegacyIgnoredExts(void) {
    static NSSet<NSString *> *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        s = [NSSet setWithArray:@[
            @"jpg", @"jpeg", @"png", @"webp", @"heic", @"gif",
            @"plist", @"tmp", @"part", @"download", @"db", @"sqlite", @"sqlite-wal", @"sqlite-shm", @"ds_store"
        ]];
    });
    return s;
}

static BOOL PVDriveIsIgnoredFileName(NSString *fileName) {
    if (!fileName.length) return YES;
    if ([fileName hasPrefix:@"."]) return YES;
    NSString *lower = fileName.lowercaseString;
    if ([lower isEqualToString:@"metadata.plist"] ||
        [lower isEqualToString:@".ds_store"] ||
        [lower hasSuffix:@"_thumb.jpg"] ||
        [lower hasSuffix:@".tmp"] ||
        [lower hasSuffix:@".part"] ||
        [lower hasSuffix:@".download"]) {
        return YES;
    }
    return NO;
}

static NSString *PVDriveCanonicalFilePathForChat(id chat) {
    if (!chat) return nil;
    Class fmCls = NSClassFromString(@"ZAChatFileManager");
    if (!fmCls) return nil;
    NSFileManager *fm = NSFileManager.defaultManager;
    if ([fmCls respondsToSelector:@selector(getFilePathForChatEntity:createIfNeed:)]) {
        @try {
            NSString *p = [fmCls getFilePathForChatEntity:chat createIfNeed:NO];
            if ([p isKindOfClass:NSString.class] && p.length && [fm fileExistsAtPath:p]) return p;
        } @catch (NSException *e) {}
    }
    if ([fmCls respondsToSelector:@selector(getFileNameFromChatEntity:)] &&
        [fmCls respondsToSelector:@selector(getOldResourceFilePathWithChatEntity:fileName:)]) {
        @try {
            NSString *fn = [fmCls getFileNameFromChatEntity:chat];
            if ([fn isKindOfClass:NSString.class] && fn.length) {
                NSString *oldP = [fmCls getOldResourceFilePathWithChatEntity:chat fileName:fn];
                if ([oldP isKindOfClass:NSString.class] && oldP.length && [fm fileExistsAtPath:oldP]) return oldP;
            }
        } @catch (NSException *e) {}
    }
    return nil;
}

static BOOL PVDriveIsNormalVideoChat(id chat) {
    if (!chat) return NO;
    BOOL isVideo = NO;
    if ([chat respondsToSelector:@selector(isMessageVideo)]) {
        @try { isVideo = [chat isMessageVideo]; } @catch (NSException *e) {}
    } else if ([chat respondsToSelector:@selector(mediatype)]) {
        @try { int mt = [chat mediatype]; isVideo = (mt == 3 || mt == 46); } @catch (NSException *e) {}
    }
    if (!isVideo) return NO;
    if ([chat respondsToSelector:@selector(isVideoGIF)]) {
        @try { if ([chat isVideoGIF]) return NO; } @catch (NSException *e) {}
    }
    if ([chat respondsToSelector:@selector(isVideoStream)]) {
        @try { if ([chat isVideoStream]) return NO; } @catch (NSException *e) {}
    }
    return YES;
}

static void PVDriveMirrorVideoIfNeeded(id chat, NSString *srcPath) {
    if (!srcPath.length || !PVDriveIsNormalVideoChat(chat)) return;
    Class dqCls = NSClassFromString(@"ChatDownloadQueueManager");
    if (!dqCls || ![dqCls respondsToSelector:@selector(videoFilePath:)]) return;
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm fileExistsAtPath:srcPath]) return;
    NSString *dstPath = nil;
    @try { dstPath = [dqCls videoFilePath:chat]; } @catch (NSException *e) {}
    if (![dstPath isKindOfClass:NSString.class] || !dstPath.length) return;
    NSString *stdSrc = srcPath.stringByStandardizingPath;
    NSString *stdDst = dstPath.stringByStandardizingPath;
    if ([stdSrc isEqualToString:stdDst]) return;
    if ([fm fileExistsAtPath:stdDst]) return;
    NSDictionary *attrs = [fm attributesOfItemAtPath:stdSrc error:nil];
    unsigned long long sz = [attrs fileSize];
    if (sz == 0 || sz > PVDriveMaxFileBytes) return;
    NSString *parent = [stdDst stringByDeletingLastPathComponent];
    if (parent.length && ![fm fileExistsAtPath:parent]) {
        [fm createDirectoryAtPath:parent withIntermediateDirectories:YES attributes:nil error:nil];
    }
    NSError *err = nil;
    if (![fm linkItemAtPath:stdSrc toPath:stdDst error:&err]) {
        err = nil;
        if (![fm copyItemAtPath:stdSrc toPath:stdDst error:&err]) {
            PVLog(@"gdrive-ext: mirror video failed %@ -> %@ (%@)", stdSrc.lastPathComponent, stdDst.lastPathComponent, err.localizedDescription);
            return;
        }
    }
    PVLog(@"gdrive-ext: mirrored video -> %@", stdDst.lastPathComponent);
}

#pragma mark - Runtime Swizzle Helper

static NSMutableSet<NSString *> *PVDriveHookedSet(void) {
    static NSMutableSet<NSString *> *set;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ set = [NSMutableSet set]; });
    return set;
}

static BOOL PVDriveHookInstance(const char *className, SEL sel, id (^makeBlock)(IMP orig)) {
    Class cls = objc_getClass(className);
    if (!cls) return NO;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NO;
    NSString *key = [NSString stringWithFormat:@"%s::%s", className, sel_getName(sel)];
    NSMutableSet<NSString *> *set = PVDriveHookedSet();
    @synchronized (set) {
        if ([set containsObject:key]) return YES;
        IMP orig = method_getImplementation(m);
        id block = makeBlock(orig);
        if (!block) return NO;
        IMP newImp = imp_implementationWithBlock(block);
        if (!class_addMethod(cls, sel, newImp, method_getTypeEncoding(m))) {
            method_setImplementation(m, newImp);
        }
        [set addObject:key];
        return YES;
    }
}

#pragma mark - PVDriveMediaSync

@interface PVDriveMediaSync ()
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, strong) NSHashTable<UIViewController *> *detailControllers;
@property (nonatomic, assign) BOOL started;
@property (nonatomic, assign) BOOL busy;
@property (nonatomic, assign) NSInteger activeMode; // 0 idle, 1 backup, 2 restore, 3 delete
@property (nonatomic, assign) NSUInteger doneCount;
@property (nonatomic, assign) NSUInteger totalCount;
@property (nonatomic, assign) NSUInteger lastSyncedCount;
@property (nonatomic, copy) NSString *lastUserId;
@property (nonatomic, assign) CFTimeInterval lastBackupEnd;
@property (nonatomic, assign) CFTimeInterval lastRestoreEnd;
@property (nonatomic, assign) NSUInteger pendingBackupToken;
@property (nonatomic, assign) NSUInteger pendingRestoreToken;
@property (nonatomic, assign) UIBackgroundTaskIdentifier bgTask;
@end

@implementation PVDriveMediaSync

+ (instancetype)shared {
    static PVDriveMediaSync *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [PVDriveMediaSync new]; });
    return inst;
}

- (instancetype)init {
    if ((self = [super init])) {
        _queue = dispatch_queue_create("com.iosvn.zalopv.gdrive.ext", DISPATCH_QUEUE_SERIAL);
        _detailControllers = [NSHashTable weakObjectsHashTable];
        _bgTask = UIBackgroundTaskInvalid;
    }
    return self;
}

- (void)start {
    if (self.started) return;
    self.started = YES;
    [self installHooks];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self installHooks];
    });
}

- (void)registerDetailVC:(UIViewController *)vc {
    if (!vc) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.detailControllers addObject:vc];
    });
}

- (void)notifyDetailControllers {
    dispatch_async(dispatch_get_main_queue(), ^{
        for (UIViewController *vc in self.detailControllers.allObjects) {
            if ([vc respondsToSelector:@selector(_reloadContent)]) {
                @try { [vc _reloadContent]; } @catch (NSException *e) {}
            }
        }
    });
}

- (void)beginBGTask {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.bgTask != UIBackgroundTaskInvalid) return;
        __weak typeof(self) ws = self;
        self.bgTask = [UIApplication.sharedApplication beginBackgroundTaskWithName:@"PVDriveMediaSync" expirationHandler:^{
            __strong typeof(self) ss = ws;
            if (!ss) return;
            PVLog(@"gdrive-ext: background task expiring");
            [ss endBGTask];
        }];
    });
}

- (void)endBGTask {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.bgTask != UIBackgroundTaskInvalid) {
            UIBackgroundTaskIdentifier t = self.bgTask;
            self.bgTask = UIBackgroundTaskInvalid;
            [UIApplication.sharedApplication endBackgroundTask:t];
        }
    });
}

- (NSUInteger)savedSyncedCountForUser:(NSString *)userId {
    if (!userId.length) return 0;
    return (NSUInteger)[NSUserDefaults.standardUserDefaults integerForKey:[PVDriveSyncedCountPrefix stringByAppendingString:userId]];
}

- (void)saveSyncedCount:(NSUInteger)count forUser:(NSString *)userId {
    if (!userId.length) return;
    [NSUserDefaults.standardUserDefaults setInteger:(NSInteger)count forKey:[PVDriveSyncedCountPrefix stringByAppendingString:userId]];
    @synchronized (self) {
        self.lastUserId = userId;
        self.lastSyncedCount = count;
    }
}

- (NSString *)statusSuffix {
    NSInteger mode = 0;
    NSUInteger done = 0, total = 0, synced = 0;
    NSString *uid = nil;
    @synchronized (self) {
        mode = self.activeMode;
        done = self.doneCount;
        total = self.totalCount;
        synced = self.lastSyncedCount;
        uid = self.lastUserId;
    }
    if (mode == 1) {
        if (total > 0) return [NSString stringWithFormat:@" · +Video/Tệp/Thoại: đang tải lên %lu/%lu", (unsigned long)done, (unsigned long)total];
        return @" · +Video/Tệp/Thoại: đang quét…";
    }
    if (mode == 2) {
        if (total > 0) return [NSString stringWithFormat:@" · +Video/Tệp/Thoại: đang khôi phục %lu/%lu", (unsigned long)done, (unsigned long)total];
        return @" · +Video/Tệp/Thoại: đang kiểm tra…";
    }
    if (mode == 3) {
        return @" · +Video/Tệp/Thoại: đang xoá…";
    }
    if (!uid.length) {
        Class flowCls = NSClassFromString(@"CloudDBFlowManager");
        if (flowCls && [flowCls respondsToSelector:@selector(sharedCloudDBFlowManager)]) {
            @try {
                id flow = [flowCls sharedCloudDBFlowManager];
                id mgr = [flow respondsToSelector:@selector(mediaSyncMgr)] ? [flow mediaSyncMgr] : nil;
                if ([mgr respondsToSelector:@selector(userId)]) uid = [mgr userId];
            } @catch (NSException *e) {}
        }
    }
    if (synced == 0 && uid.length) synced = [self savedSyncedCountForUser:uid];
    if (synced > 0) {
        return [NSString stringWithFormat:@" · +%lu video/tệp/thoại", (unsigned long)synced];
    }
    return nil;
}

#pragma mark - Manager Context Helper

- (BOOL)extractContextFromManager:(id)mediaMgr
                           userId:(NSString **)outUid
                          service:(id *)outService
                          factory:(id *)outFactory
                            space:(NSString **)outSpace {
    if (!mediaMgr) return NO;
    BOOL auth = NO;
    @try {
        if ([mediaMgr respondsToSelector:@selector(isAuthorized)]) auth = [mediaMgr isAuthorized];
    } @catch (NSException *e) {}
    if (!auth) return NO;
    NSString *uid = nil;
    id svc = nil;
    id fac = nil;
    @try {
        if ([mediaMgr respondsToSelector:@selector(userId)]) uid = [mediaMgr userId];
        if ([mediaMgr respondsToSelector:@selector(service)]) svc = [mediaMgr service];
        if ([mediaMgr respondsToSelector:@selector(cloudDriveFactory)]) fac = [mediaMgr cloudDriveFactory];
    } @catch (NSException *e) {}
    if (![uid isKindOfClass:NSString.class] || !uid.length || !svc || !fac) return NO;
    if (![svc respondsToSelector:@selector(executeApi:completionHandler:)]) return NO;
    NSString *space = nil;
    @try {
        if ([svc respondsToSelector:@selector(appDataFolder)]) space = [svc appDataFolder];
    } @catch (NSException *e) {}
    if (![space isKindOfClass:NSString.class] || !space.length) space = @"appDataFolder";
    if (outUid) *outUid = uid;
    if (outService) *outService = svc;
    if (outFactory) *outFactory = fac;
    if (outSpace) *outSpace = space;
    return YES;
}

- (void)listRemoteFilesWithUserId:(NSString *)uid
                          service:(id)svc
                          factory:(id)fac
                            space:(NSString *)space
                       completion:(void (^)(NSDictionary<NSString *, id> *byName, NSArray *allObjects, NSError *error))completion {
    if (![fac respondsToSelector:@selector(createListApi)]) {
        completion(nil, nil, [NSError errorWithDomain:@"PVDriveMediaSync" code:1 userInfo:@{ NSLocalizedDescriptionKey: @"missing createListApi" }]);
        return;
    }
    id api = nil;
    @try {
        api = [fac createListApi];
        [api setSpaces:space];
        [api setPageSize:500];
        [api setShouldFetchAllPages:YES];
        NSString *safeUid = PVDriveEscapeQueryValue(uid);
        NSString *q = [NSString stringWithFormat:@"trashed = false and properties has { key='%@' and value='%@' } and properties has { key='%@' and value='1' }",
                       PVDrivePropUid, safeUid, PVDrivePropTag];
        [api setCustomQuery:q];
    } @catch (NSException *e) {
        completion(nil, nil, [NSError errorWithDomain:@"PVDriveMediaSync" code:2 userInfo:@{ NSLocalizedDescriptionKey: e.reason ?: @"list api init failed" }]);
        return;
    }
    if (!api) {
        completion(nil, nil, [NSError errorWithDomain:@"PVDriveMediaSync" code:3 userInfo:@{ NSLocalizedDescriptionKey: @"nil list api" }]);
        return;
    }
    [svc executeApi:api completionHandler:^(id resultObj, id ticket, NSError *error) {
        if (error) {
            completion(nil, nil, error);
            return;
        }
        NSMutableDictionary<NSString *, id> *byName = [NSMutableDictionary dictionary];
        NSMutableArray *all = [NSMutableArray array];
        NSDictionary *idMap = nil;
        NSDictionary *nameMap = nil;
        @try {
            if ([resultObj respondsToSelector:@selector(idFiles)]) idMap = [resultObj idFiles];
            if ([resultObj respondsToSelector:@selector(files)]) nameMap = [resultObj files];
        } @catch (NSException *e) {}
        if ([idMap isKindOfClass:NSDictionary.class] && idMap.count) {
            for (id f in idMap.allValues) {
                NSString *n = nil;
                @try { if ([f respondsToSelector:@selector(name)]) n = [f name]; } @catch (NSException *e) {}
                if ([n isKindOfClass:NSString.class] && [n hasPrefix:PVDriveCloudPrefix]) {
                    [all addObject:f];
                    id existing = byName[n];
                    if (!existing) {
                        byName[n] = f;
                    } else {
                        long long s1 = PVDriveRemoteFileSize(existing);
                        long long s2 = PVDriveRemoteFileSize(f);
                        if (s2 > s1) byName[n] = f;
                    }
                }
            }
        } else if ([nameMap isKindOfClass:NSDictionary.class] && nameMap.count) {
            for (id nKey in nameMap) {
                id f = nameMap[nKey];
                NSString *n = nil;
                @try { if ([f respondsToSelector:@selector(name)]) n = [f name]; } @catch (NSException *e) {}
                if (!n && [nKey isKindOfClass:NSString.class]) n = nKey;
                if ([n isKindOfClass:NSString.class] && [n hasPrefix:PVDriveCloudPrefix]) {
                    [all addObject:f];
                    byName[n] = f;
                }
            }
        }
        completion(byName, all, nil);
    }];
}

#pragma mark - Local Directory Scanner

- (NSArray<NSString *> *)ownerFoldersForUserId:(NSString *)userId docsDir:(NSString *)docsDir {
    NSMutableArray<NSString *> *roots = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSString *stdDocs = docsDir.stringByStandardizingPath;
    NSString *docsPrefix = [stdDocs hasSuffix:@"/"] ? stdDocs : [stdDocs stringByAppendingString:@"/"];

    if ([NSString respondsToSelector:@selector(createMediaFilePathFromUidByOwnerId:withToUserId:withMediaId:withExtension:shouldCreatePath:)]) {
        @try {
            NSString *sample = [NSString createMediaFilePathFromUidByOwnerId:userId
                                                                withToUserId:@"0"
                                                                 withMediaId:@"0"
                                                               withExtension:@"tmp"
                                                            shouldCreatePath:NO];
            if ([sample isKindOfClass:NSString.class] && sample.length) {
                NSString *stdSample = sample.stringByStandardizingPath;
                if ([stdSample hasPrefix:docsPrefix]) {
                    NSString *rel = [stdSample substringFromIndex:docsPrefix.length];
                    NSString *first = rel.pathComponents.firstObject;
                    if (first.length && ![seen containsObject:first] && ![first isEqualToString:@"Files"]) {
                        [seen addObject:first];
                        [roots addObject:first];
                    }
                }
            }
        } @catch (NSException *e) {}
    }

    if (userId.length && ![seen containsObject:userId] && ![userId isEqualToString:@"Files"]) {
        NSString *literalDir = [stdDocs stringByAppendingPathComponent:userId];
        BOOL isDir = NO;
        if ([NSFileManager.defaultManager fileExistsAtPath:literalDir isDirectory:&isDir] && isDir) {
            [seen addObject:userId];
            [roots addObject:userId];
        }
    }
    return roots;
}

- (NSArray<PVDriveScanItem *> *)scanLocalMediaForUserId:(NSString *)userId {
    NSString *docsDir = PVDriveDocumentsDir();
    if (!docsDir.length || !userId.length) return @[];
    NSString *stdDocs = docsDir.stringByStandardizingPath;
    NSString *docsPrefix = [stdDocs hasSuffix:@"/"] ? stdDocs : [stdDocs stringByAppendingString:@"/"];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableArray<PVDriveScanItem *> *items = [NSMutableArray array];
    NSMutableSet<NSString *> *seenRel = [NSMutableSet set];

    void (^considerFile)(NSString *absPath, NSString *relPath, NSString *kind) = ^(NSString *absPath, NSString *relPath, NSString *kind) {
        if (!absPath.length || !relPath.length || !kind.length) return;
        if ([seenRel containsObject:relPath]) return;
        if ([relPath hasPrefix:@"PVCallRecords/"] || [relPath hasPrefix:@"Data/CloudDB/"]) return;
        NSString *fn = relPath.lastPathComponent;
        if (PVDriveIsIgnoredFileName(fn)) return;
        NSDictionary *attrs = [fm attributesOfItemAtPath:absPath error:nil];
        if (![attrs.fileType isEqualToString:NSFileTypeRegular]) return;
        unsigned long long sz = [attrs fileSize];
        if (sz == 0 || sz > PVDriveMaxFileBytes) return;
        NSString *cloudName = PVDriveCloudNameForRelPath(userId, relPath);
        if (!cloudName.length) return;
        [seenRel addObject:relPath];
        PVDriveScanItem *it = [PVDriveScanItem new];
        it.relPath = relPath;
        it.absPath = absPath;
        it.kind = kind;
        it.cloudName = cloudName;
        it.mimeType = PVDriveMimeTypeForExt(fn.pathExtension);
        it.fileSize = sz;
        [items addObject:it];
    };

    NSArray<NSURLResourceKey> *keys = @[NSURLIsRegularFileKey, NSURLIsDirectoryKey];

    // 1. Canonical file attachments: <Documents>/Files/<resourceID>/<fileName>
    NSString *filesRoot = [stdDocs stringByAppendingPathComponent:@"Files"];
    BOOL filesIsDir = NO;
    if ([fm fileExistsAtPath:filesRoot isDirectory:&filesIsDir] && filesIsDir) {
        NSDirectoryEnumerator<NSURL *> *en = [fm enumeratorAtURL:[NSURL fileURLWithPath:filesRoot isDirectory:YES]
                                      includingPropertiesForKeys:keys
                                                         options:NSDirectoryEnumerationSkipsHiddenFiles
                                                    errorHandler:nil];
        for (NSURL *url in en) {
            NSNumber *isDirNum = nil;
            [url getResourceValue:&isDirNum forKey:NSURLIsDirectoryKey error:nil];
            if (isDirNum.boolValue) {
                if ([url.lastPathComponent isEqualToString:@"ChatFilePreview"]) [en skipDescendants];
                continue;
            }
            NSNumber *isRegNum = nil;
            [url getResourceValue:&isRegNum forKey:NSURLIsRegularFileKey error:nil];
            if (!isRegNum.boolValue) continue;
            NSString *absPath = url.path.stringByStandardizingPath;
            if (![absPath hasPrefix:docsPrefix]) continue;
            NSString *relPath = [absPath substringFromIndex:docsPrefix.length];
            considerFile(absPath, relPath, @"f");
        }
    }

    // 2. Owner folders: Videos, Voice messages, and legacy 4-segment file attachments
    NSSet<NSString *> *videoExts = PVDriveVideoExts();
    NSSet<NSString *> *voiceExts = PVDriveVoiceExts();
    NSSet<NSString *> *legacyIgnored = PVDriveLegacyIgnoredExts();
    NSArray<NSString *> *ownerFolders = [self ownerFoldersForUserId:userId docsDir:stdDocs];

    for (NSString *folder in ownerFolders) {
        NSString *rootPath = [stdDocs stringByAppendingPathComponent:folder];
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:rootPath isDirectory:&isDir] || !isDir) continue;
        NSDirectoryEnumerator<NSURL *> *en = [fm enumeratorAtURL:[NSURL fileURLWithPath:rootPath isDirectory:YES]
                                      includingPropertiesForKeys:keys
                                                         options:NSDirectoryEnumerationSkipsHiddenFiles
                                                    errorHandler:nil];
        for (NSURL *url in en) {
            NSNumber *isDirNum = nil;
            [url getResourceValue:&isDirNum forKey:NSURLIsDirectoryKey error:nil];
            if (isDirNum.boolValue) {
                NSString *dname = url.lastPathComponent;
                if ([dname isEqualToString:@"ChatFilePreview"] || [dname isEqualToString:@"CloudDB"]) [en skipDescendants];
                continue;
            }
            NSNumber *isRegNum = nil;
            [url getResourceValue:&isRegNum forKey:NSURLIsRegularFileKey error:nil];
            if (!isRegNum.boolValue) continue;
            NSString *absPath = url.path.stringByStandardizingPath;
            if (![absPath hasPrefix:docsPrefix]) continue;
            NSString *relPath = [absPath substringFromIndex:docsPrefix.length];
            NSString *ext = relPath.pathExtension.lowercaseString;
            if ([videoExts containsObject:ext]) {
                considerFile(absPath, relPath, @"v");
            } else if ([voiceExts containsObject:ext]) {
                considerFile(absPath, relPath, @"a");
            } else if (relPath.pathComponents.count >= 4 && ![legacyIgnored containsObject:ext]) {
                considerFile(absPath, relPath, @"f");
            }
        }
    }

    return items;
}

#pragma mark - Backup Pipeline

- (void)triggerBackupIfIdleWithManager:(id)mediaMgr {
    if (!mediaMgr) return;
    @try {
        if ([mediaMgr respondsToSelector:@selector(isBackingUp)] && [mediaMgr isBackingUp]) return;
    } @catch (NSException *e) {}
    [self triggerBackupWithManager:mediaMgr];
}

- (void)triggerBackupWithManager:(id)mediaMgr {
    NSString *uid = nil;
    id svc = nil, fac = nil;
    NSString *space = nil;
    if (![self extractContextFromManager:mediaMgr userId:&uid service:&svc factory:&fac space:&space]) {
        return;
    }

    CFTimeInterval now = CACurrentMediaTime();
    @synchronized (self) {
        if (self.busy) return;
        if (now - self.lastBackupEnd < PVDriveBackupCooldownSec && self.lastBackupEnd > 0) return;
        self.busy = YES;
        self.activeMode = 1;
        self.doneCount = 0;
        self.totalCount = 0;
        self.lastUserId = uid;
    }
    [self beginBGTask];
    [self notifyDetailControllers];

    dispatch_async(self.queue, ^{
        NSArray<PVDriveScanItem *> *localItems = [self scanLocalMediaForUserId:uid];
        NSUInteger vCnt = 0, fCnt = 0, aCnt = 0;
        for (PVDriveScanItem *it in localItems) {
            if ([it.kind isEqualToString:@"v"]) vCnt++;
            else if ([it.kind isEqualToString:@"f"]) fCnt++;
            else if ([it.kind isEqualToString:@"a"]) aCnt++;
        }
        PVLog(@"gdrive-ext: backup scan uid=%@ total=%lu (video=%lu file=%lu voice=%lu)",
              uid, (unsigned long)localItems.count, (unsigned long)vCnt, (unsigned long)fCnt, (unsigned long)aCnt);

        if (!localItems.count) {
            [self saveSyncedCount:0 forUser:uid];
            [self finishOperationWithMode:1 note:@"no local items"];
            return;
        }

        [self listRemoteFilesWithUserId:uid service:svc factory:fac space:space
                             completion:^(NSDictionary<NSString *, id> *byName, NSArray *allObjects, NSError *error) {
            if (error) {
                PVLog(@"gdrive-ext: backup list failed: %@", error.localizedDescription);
                [self finishOperationWithMode:1 note:@"list error"];
                return;
            }
            NSMutableArray<PVDriveScanItem *> *toUpload = [NSMutableArray array];
            NSUInteger skipped = 0;
            for (PVDriveScanItem *it in localItems) {
                id remote = byName[it.cloudName];
                if (remote) {
                    long long rSize = PVDriveRemoteFileSize(remote);
                    if (rSize > 0 && (unsigned long long)rSize == it.fileSize) {
                        skipped++;
                        continue;
                    }
                }
                [toUpload addObject:it];
            }
            PVLog(@"gdrive-ext: backup diff remote=%lu skipped=%lu upload=%lu",
                  (unsigned long)allObjects.count, (unsigned long)skipped, (unsigned long)toUpload.count);

            @synchronized (self) {
                self.doneCount = 0;
                self.totalCount = toUpload.count;
            }
            [self notifyDetailControllers];

            if (!toUpload.count) {
                [self saveSyncedCount:skipped forUser:uid];
                [self finishOperationWithMode:1 note:@"up to date"];
                return;
            }

            [self uploadItems:toUpload
                        index:0
                     uploaded:0
                      skipped:skipped
                       failed:0
                       userId:uid
                      service:svc
                      factory:fac
                        space:space];
        }];
    });
}

- (void)uploadItems:(NSArray<PVDriveScanItem *> *)items
              index:(NSUInteger)idx
           uploaded:(NSUInteger)uploaded
            skipped:(NSUInteger)skipped
             failed:(NSUInteger)failed
             userId:(NSString *)uid
            service:(id)svc
            factory:(id)fac
              space:(NSString *)space {
    if (idx >= items.count) {
        [self saveSyncedCount:(skipped + uploaded) forUser:uid];
        PVLog(@"gdrive-ext: backup done uploaded=%lu skipped=%lu failed=%lu",
              (unsigned long)uploaded, (unsigned long)skipped, (unsigned long)failed);
        [self finishOperationWithMode:1 note:@"backup complete"];
        return;
    }

    PVDriveScanItem *it = items[idx];
    if (![NSFileManager.defaultManager fileExistsAtPath:it.absPath]) {
        [self uploadItems:items index:idx + 1 uploaded:uploaded skipped:skipped failed:failed + 1
                   userId:uid service:svc factory:fac space:space];
        return;
    }

    id fileObj = nil;
    id uploadApi = nil;
    @try {
        fileObj = [fac createFile];
        [fileObj setName:it.cloudName];
        [fileObj setMimeType:it.mimeType ?: @"application/octet-stream"];
        // IMPORTANT: Do NOT set @"user" property here, or Zalo's photo cache/roller treats it as a photo.
        [fileObj setProperties:@{
            PVDrivePropUid: uid,
            PVDrivePropTag: @"1",
            PVDrivePropKind: it.kind ?: @"f"
        }];
        uploadApi = [fac createUploadApiWithFile:fileObj fileURL:[NSURL fileURLWithPath:it.absPath]];
        [uploadApi setSpaces:space];
    } @catch (NSException *e) {
        PVLog(@"gdrive-ext: upload api build failed %@: %@", it.relPath.lastPathComponent, e.reason);
        [self uploadItems:items index:idx + 1 uploaded:uploaded skipped:skipped failed:failed + 1
                   userId:uid service:svc factory:fac space:space];
        return;
    }

    if (!uploadApi) {
        [self uploadItems:items index:idx + 1 uploaded:uploaded skipped:skipped failed:failed + 1
                   userId:uid service:svc factory:fac space:space];
        return;
    }

    [svc executeApi:uploadApi completionHandler:^(id resultObj, id ticket, NSError *error) {
        NSUInteger nextUploaded = uploaded;
        NSUInteger nextFailed = failed;
        if (error) {
            nextFailed++;
            PVLog(@"gdrive-ext: upload error %@ (%@): %@", it.kind, it.relPath.lastPathComponent, error.localizedDescription);
        } else {
            nextUploaded++;
        }
        @synchronized (self) {
            self.doneCount = idx + 1;
        }
        [self notifyDetailControllers];
        [self uploadItems:items index:idx + 1 uploaded:nextUploaded skipped:skipped failed:nextFailed
                   userId:uid service:svc factory:fac space:space];
    }];
}

#pragma mark - Restore Pipeline

- (void)triggerRestoreWithManager:(id)mediaMgr {
    NSString *uid = nil;
    id svc = nil, fac = nil;
    NSString *space = nil;
    if (![self extractContextFromManager:mediaMgr userId:&uid service:&svc factory:&fac space:&space]) {
        return;
    }

    CFTimeInterval now = CACurrentMediaTime();
    @synchronized (self) {
        if (self.busy) return;
        if (now - self.lastRestoreEnd < PVDriveRestoreCooldownSec && self.lastRestoreEnd > 0) return;
        self.busy = YES;
        self.activeMode = 2;
        self.doneCount = 0;
        self.totalCount = 0;
        self.lastUserId = uid;
    }
    [self beginBGTask];
    [self notifyDetailControllers];

    NSString *docsDir = PVDriveDocumentsDir();
    if (!docsDir.length) {
        [self finishOperationWithMode:2 note:@"no docsDir"];
        return;
    }

    [self listRemoteFilesWithUserId:uid service:svc factory:fac space:space
                         completion:^(NSDictionary<NSString *, id> *byName, NSArray *allObjects, NSError *error) {
        if (error) {
            PVLog(@"gdrive-ext: restore list failed: %@", error.localizedDescription);
            [self finishOperationWithMode:2 note:@"list error"];
            return;
        }
        NSFileManager *fm = NSFileManager.defaultManager;
        NSMutableArray<NSDictionary *> *toDownload = [NSMutableArray array];
        NSUInteger skipped = 0;
        NSUInteger invalid = 0;

        for (NSString *cloudName in byName) {
            id f = byName[cloudName];
            NSString *relPath = PVDriveValidatedRelPathFromCloudName(cloudName, docsDir);
            if (!relPath.length) {
                invalid++;
                continue;
            }
            NSString *finalPath = [docsDir stringByAppendingPathComponent:relPath].stringByStandardizingPath;
            long long rSize = PVDriveRemoteFileSize(f);
            if ([fm fileExistsAtPath:finalPath]) {
                NSDictionary *attrs = [fm attributesOfItemAtPath:finalPath error:nil];
                unsigned long long lSize = [attrs fileSize];
                if (lSize > 0 && (rSize <= 0 || lSize == (unsigned long long)rSize)) {
                    skipped++;
                    continue;
                }
            }
            [toDownload addObject:@{ @"file": f, @"name": cloudName, @"rel": relPath, @"dest": finalPath }];
        }

        PVLog(@"gdrive-ext: restore scan remote=%lu skip=%lu invalid=%lu download=%lu",
              (unsigned long)byName.count, (unsigned long)skipped, (unsigned long)invalid, (unsigned long)toDownload.count);

        @synchronized (self) {
            self.doneCount = 0;
            self.totalCount = toDownload.count;
        }
        [self notifyDetailControllers];

        if (!toDownload.count) {
            [self saveSyncedCount:byName.count forUser:uid];
            [self finishOperationWithMode:2 note:@"nothing to restore"];
            return;
        }

        [self downloadItems:toDownload
                      index:0
                   restored:0
                    skipped:skipped
                     failed:0
                     userId:uid
                 totalKnown:byName.count
                    service:svc
                    factory:fac
                      space:space];
    }];
}

- (void)downloadItems:(NSArray<NSDictionary *> *)items
                index:(NSUInteger)idx
             restored:(NSUInteger)restored
              skipped:(NSUInteger)skipped
               failed:(NSUInteger)failed
               userId:(NSString *)uid
           totalKnown:(NSUInteger)totalKnown
              service:(id)svc
              factory:(id)fac
                space:(NSString *)space {
    if (idx >= items.count) {
        [NSUserDefaults.standardUserDefaults setInteger:(NSInteger)(skipped + restored)
                                                 forKey:[PVDriveRestoredCountPrefix stringByAppendingString:uid]];
        [self saveSyncedCount:totalKnown forUser:uid];
        PVLog(@"gdrive-ext: restore done restored=%lu skipped=%lu failed=%lu",
              (unsigned long)restored, (unsigned long)skipped, (unsigned long)failed);
        [self finishOperationWithMode:2 note:@"restore complete"];
        return;
    }

    NSDictionary *entry = items[idx];
    id driveObj = entry[@"file"];
    NSString *finalPath = entry[@"dest"];
    NSString *relPath = entry[@"rel"];
    NSString *tmpPath = [NSTemporaryDirectory() stringByAppendingPathComponent:
                         [NSString stringWithFormat:@"zpv_dl_%@.tmp", NSUUID.UUID.UUIDString]];

    id dlApi = nil;
    @try {
        dlApi = [fac createDownloadApiWithFile:driveObj destinationFileURL:[NSURL fileURLWithPath:tmpPath]];
        [dlApi setSpaces:space];
    } @catch (NSException *e) {
        PVLog(@"gdrive-ext: download api build failed %@: %@", relPath.lastPathComponent, e.reason);
        [self downloadItems:items index:idx + 1 restored:restored skipped:skipped failed:failed + 1
                     userId:uid totalKnown:totalKnown service:svc factory:fac space:space];
        return;
    }

    if (!dlApi) {
        [self downloadItems:items index:idx + 1 restored:restored skipped:skipped failed:failed + 1
                     userId:uid totalKnown:totalKnown service:svc factory:fac space:space];
        return;
    }

    [svc executeApi:dlApi completionHandler:^(id resultObj, id ticket, NSError *error) {
        NSFileManager *fm = NSFileManager.defaultManager;
        BOOL ok = NO;
        if (!error && [fm fileExistsAtPath:tmpPath]) {
            NSDictionary *attrs = [fm attributesOfItemAtPath:tmpPath error:nil];
            if ([attrs fileSize] > 0) {
                NSString *parent = [finalPath stringByDeletingLastPathComponent];
                if (parent.length && ![fm fileExistsAtPath:parent]) {
                    [fm createDirectoryAtPath:parent withIntermediateDirectories:YES attributes:nil error:nil];
                }
                NSError *mvErr = nil;
                if ([fm fileExistsAtPath:finalPath]) {
                    ok = [fm replaceItemAtURL:[NSURL fileURLWithPath:finalPath]
                                withItemAtURL:[NSURL fileURLWithPath:tmpPath]
                               backupItemName:nil
                                      options:0
                             resultingItemURL:nil
                                        error:&mvErr];
                } else {
                    ok = [fm moveItemAtPath:tmpPath toPath:finalPath error:&mvErr];
                }
                if (!ok) {
                    PVLog(@"gdrive-ext: restore move failed %@: %@", relPath.lastPathComponent, mvErr.localizedDescription);
                }
            }
        } else if (error) {
            PVLog(@"gdrive-ext: restore download error %@: %@", relPath.lastPathComponent, error.localizedDescription);
        }
        if ([fm fileExistsAtPath:tmpPath]) [fm removeItemAtPath:tmpPath error:nil];

        @synchronized (self) {
            self.doneCount = idx + 1;
        }
        [self notifyDetailControllers];
        [self downloadItems:items index:idx + 1
                   restored:(ok ? restored + 1 : restored)
                    skipped:skipped
                     failed:(ok ? failed : failed + 1)
                     userId:uid
                 totalKnown:totalKnown
                    service:svc
                    factory:fac
                      space:space];
    }];
}

#pragma mark - Delete All Pipeline

- (void)deleteAllBackedUpMediaWithManager:(id)mediaMgr {
    NSString *uid = nil;
    id svc = nil, fac = nil;
    NSString *space = nil;
    if (![self extractContextFromManager:mediaMgr userId:&uid service:&svc factory:&fac space:&space]) {
        return;
    }

    @synchronized (self) {
        if (self.busy) return;
        self.busy = YES;
        self.activeMode = 3;
        self.doneCount = 0;
        self.totalCount = 0;
        self.lastUserId = uid;
    }
    [self beginBGTask];
    [self notifyDetailControllers];

    [self listRemoteFilesWithUserId:uid service:svc factory:fac space:space
                         completion:^(NSDictionary<NSString *, id> *byName, NSArray *allObjects, NSError *error) {
        if (error) {
            PVLog(@"gdrive-ext: delete list failed: %@", error.localizedDescription);
            [self finishOperationWithMode:3 note:@"list error"];
            return;
        }
        if (!allObjects.count) {
            [self saveSyncedCount:0 forUser:uid];
            [self finishOperationWithMode:3 note:@"nothing to delete"];
            return;
        }
        PVLog(@"gdrive-ext: deleting %lu backed up media items", (unsigned long)allObjects.count);
        @synchronized (self) {
            self.doneCount = 0;
            self.totalCount = allObjects.count;
        }
        [self notifyDetailControllers];
        [self deleteItems:allObjects index:0 deleted:0 failed:0 userId:uid service:svc factory:fac];
    }];
}

- (void)deleteItems:(NSArray *)items
              index:(NSUInteger)idx
            deleted:(NSUInteger)deleted
             failed:(NSUInteger)failed
             userId:(NSString *)uid
            service:(id)svc
            factory:(id)fac {
    if (idx >= items.count) {
        [self saveSyncedCount:0 forUser:uid];
        PVLog(@"gdrive-ext: delete done deleted=%lu failed=%lu", (unsigned long)deleted, (unsigned long)failed);
        [self finishOperationWithMode:3 note:@"delete complete"];
        return;
    }
    id driveObj = items[idx];
    id delApi = nil;
    @try {
        delApi = [fac createDeleteApiWithFile:driveObj];
    } @catch (NSException *e) {
        [self deleteItems:items index:idx + 1 deleted:deleted failed:failed + 1 userId:uid service:svc factory:fac];
        return;
    }
    if (!delApi) {
        [self deleteItems:items index:idx + 1 deleted:deleted failed:failed + 1 userId:uid service:svc factory:fac];
        return;
    }
    [svc executeApi:delApi completionHandler:^(id resultObj, id ticket, NSError *error) {
        @synchronized (self) {
            self.doneCount = idx + 1;
        }
        [self deleteItems:items index:idx + 1
                  deleted:(error ? deleted : deleted + 1)
                   failed:(error ? failed + 1 : failed)
                   userId:uid service:svc factory:fac];
    }];
}

- (void)finishOperationWithMode:(NSInteger)mode note:(NSString *)note {
    CFTimeInterval now = CACurrentMediaTime();
    @synchronized (self) {
        self.busy = NO;
        self.activeMode = 0;
        self.doneCount = 0;
        self.totalCount = 0;
        if (mode == 1) self.lastBackupEnd = now;
        if (mode == 2) self.lastRestoreEnd = now;
    }
    [self notifyDetailControllers];
    [self endBGTask];
    PVLog(@"gdrive-ext: op(%ld) finished (%@)", (long)mode, note ?: @"");
}

#pragma mark - Debounced Scheduling

- (void)scheduleBackupCheckForManager:(id)mediaMgr delay:(NSTimeInterval)delay {
    if (!mediaMgr) return;
    __weak id weakMgr = mediaMgr;
    NSUInteger token = 0;
    @synchronized (self) { token = ++self.pendingBackupToken; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        @synchronized (self) { if (token != self.pendingBackupToken) return; }
        id mgr = weakMgr;
        if (mgr) [self triggerBackupIfIdleWithManager:mgr];
    });
}

- (void)scheduleRestoreForManager:(id)mediaMgr delay:(NSTimeInterval)delay {
    if (!mediaMgr) return;
    __weak id weakMgr = mediaMgr;
    NSUInteger token = 0;
    @synchronized (self) { token = ++self.pendingRestoreToken; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        @synchronized (self) { if (token != self.pendingRestoreToken) return; }
        id mgr = weakMgr;
        if (mgr) [self triggerRestoreWithManager:mgr];
    });
}

#pragma mark - Hooks Installation

- (void)installHooks {
    // 1. CloudDBMediaSyncManager — backup, restore, delete-all lifecycle hooks
    PVDriveHookInstance("CloudDBMediaSyncManager", @selector(zaChatMediaSyncSession:didFinishWithSuccessRate:error:), ^id(IMP orig) {
        return ^(id selfObj, id session, double rate, NSError *error) {
            ((void (*)(id, SEL, id, double, id))orig)(selfObj, @selector(zaChatMediaSyncSession:didFinishWithSuccessRate:error:), session, rate, error);
            Class bkCls = NSClassFromString(@"ZAChatMediaBackupSession");
            Class rsCls = NSClassFromString(@"ZAChatMediaRestoreSession");
            if (bkCls && [session isKindOfClass:bkCls]) {
                [PVDriveMediaSync.shared triggerBackupWithManager:selfObj];
            } else if (rsCls && [session isKindOfClass:rsCls]) {
                [PVDriveMediaSync.shared triggerRestoreWithManager:selfObj];
            }
        };
    });

    PVDriveHookInstance("CloudDBMediaSyncManager", @selector(didChangeSyncMsgProcessState:error:), ^id(IMP orig) {
        return ^(id selfObj, BOOL inProgress, NSError *error) {
            ((void (*)(id, SEL, BOOL, id))orig)(selfObj, @selector(didChangeSyncMsgProcessState:error:), inProgress, error);
            if (!inProgress && !error) {
                [PVDriveMediaSync.shared scheduleBackupCheckForManager:selfObj delay:4.0];
            }
        };
    });

    PVDriveHookInstance("CloudDBMediaSyncManager", @selector(executeBackupAfterPrepareMsgError:), ^id(IMP orig) {
        return ^(id selfObj, NSError *error) {
            ((void (*)(id, SEL, id))orig)(selfObj, @selector(executeBackupAfterPrepareMsgError:), error);
            if (!error) {
                [PVDriveMediaSync.shared scheduleBackupCheckForManager:selfObj delay:4.0];
            }
        };
    });

    PVDriveHookInstance("CloudDBMediaSyncManager", @selector(zaGDriveFilesCacheSession:didFinishSyncDriveListFilesWithError:), ^id(IMP orig) {
        return ^(id selfObj, id session, NSError *error) {
            ((void (*)(id, SEL, id, id))orig)(selfObj, @selector(zaGDriveFilesCacheSession:didFinishSyncDriveListFilesWithError:), session, error);
            if (!error) {
                [PVDriveMediaSync.shared scheduleRestoreForManager:selfObj delay:2.0];
            }
        };
    });

    PVDriveHookInstance("CloudDBMediaSyncManager", @selector(_startRestoreRealtime), ^id(IMP orig) {
        return ^(id selfObj) {
            ((void (*)(id, SEL))orig)(selfObj, @selector(_startRestoreRealtime));
            [PVDriveMediaSync.shared scheduleRestoreForManager:selfObj delay:2.0];
        };
    });

    PVDriveHookInstance("CloudDBMediaSyncManager", @selector(zaChatMediaDeleteAllSessionDelegate:successRate:error:), ^id(IMP orig) {
        return ^(id selfObj, id session, double rate, NSError *error) {
            ((void (*)(id, SEL, id, double, id))orig)(selfObj, @selector(zaChatMediaDeleteAllSessionDelegate:successRate:error:), session, rate, error);
            [PVDriveMediaSync.shared deleteAllBackedUpMediaWithManager:selfObj];
        };
    });

    // 2. CDBGDriveBackupDetailViewController — append compact status suffix to Zalo's native subtitle
    PVDriveHookInstance("CDBGDriveBackupDetailViewController", @selector(_setValue:onItem:), ^id(IMP orig) {
        return ^(id selfObj, id value, id item) {
            [PVDriveMediaSync.shared registerDetailVC:(UIViewController *)selfObj];
            id patched = value;
            @try {
                if ([selfObj respondsToSelector:@selector(photoItem)] &&
                    item == [selfObj photoItem] &&
                    [value isKindOfClass:NSString.class]) {
                    NSString *suffix = [PVDriveMediaSync.shared statusSuffix];
                    if (suffix.length && ![(NSString *)value containsString:suffix]) {
                        patched = [(NSString *)value stringByAppendingString:suffix];
                    }
                }
            } @catch (NSException *e) {}
            ((void (*)(id, SEL, id, id))orig)(selfObj, @selector(_setValue:onItem:), patched, item);
        };
    });

    // 3. ZAVideoPlayingCache — mirror played/sent local videos into canonical Documents path
    PVDriveHookInstance("ZAVideoPlayingCache", @selector(_tryGetVideoURLForNormalVideoWithChatEntity:), ^id(IMP orig) {
        return ^id(id selfObj, id chat) {
            id res = ((id (*)(id, SEL, id))orig)(selfObj, @selector(_tryGetVideoURLForNormalVideoWithChatEntity:), chat);
            if ([res isKindOfClass:NSURL.class] && [(NSURL *)res isFileURL]) {
                PVDriveMirrorVideoIfNeeded(chat, [(NSURL *)res path]);
            }
            return res;
        };
    });

    // 4. ChatEntity — post-restore runtime container path & expiry bridges
    PVDriveHookInstance("ChatEntity", @selector(_localFilePath), ^id(IMP orig) {
        return ^id(id selfObj) {
            NSString *res = ((id (*)(id, SEL))orig)(selfObj, @selector(_localFilePath));
            NSFileManager *fm = NSFileManager.defaultManager;
            if ([res isKindOfClass:NSString.class] && res.length) {
                if ([fm fileExistsAtPath:res]) return res;
                NSRange r = [res rangeOfString:@"/Documents/"];
                if (r.location != NSNotFound) {
                    NSString *docs = PVDriveDocumentsDir();
                    if (docs.length) {
                        NSString *rel = [res substringFromIndex:r.location + @"/Documents/".length];
                        NSString *remapped = [docs stringByAppendingPathComponent:rel];
                        if ([fm fileExistsAtPath:remapped]) return remapped;
                    }
                }
            }
            if (PVDriveIsNormalVideoChat(selfObj)) {
                Class dqCls = NSClassFromString(@"ChatDownloadQueueManager");
                if (dqCls && [dqCls respondsToSelector:@selector(videoFilePath:)]) {
                    @try {
                        NSString *vp = [dqCls videoFilePath:selfObj];
                        if ([vp isKindOfClass:NSString.class] && vp.length && [fm fileExistsAtPath:vp]) {
                            return vp;
                        }
                    } @catch (NSException *e) {}
                }
            }
            return res;
        };
    });

    PVDriveHookInstance("ChatEntity", @selector(isExpiredMediaUrl), ^id(IMP orig) {
        return ^BOOL(id selfObj) {
            BOOL expired = ((BOOL (*)(id, SEL))orig)(selfObj, @selector(isExpiredMediaUrl));
            if (expired && PVDriveIsNormalVideoChat(selfObj)) {
                @try {
                    NSString *lp = [selfObj _localFilePath];
                    if ([lp isKindOfClass:NSString.class] && lp.length && [NSFileManager.defaultManager fileExistsAtPath:lp]) {
                        return NO;
                    }
                } @catch (NSException *e) {}
            }
            return expired;
        };
    });

    PVDriveHookInstance("ChatEntity", @selector(isExpiredFileUrl), ^id(IMP orig) {
        return ^BOOL(id selfObj) {
            BOOL expired = ((BOOL (*)(id, SEL))orig)(selfObj, @selector(isExpiredFileUrl));
            if (expired && [selfObj respondsToSelector:@selector(mediatype)]) {
                @try {
                    if ([selfObj mediatype] == 41 && PVDriveCanonicalFilePathForChat(selfObj).length) {
                        return NO;
                    }
                } @catch (NSException *e) {}
            }
            return expired;
        };
    });

    // 5. ZAChatFileManager — auto-register ownership for restored file attachments
    PVDriveHookInstance("ZAChatFileManager", @selector(hasFileOwnerWithChatEntity:), ^id(IMP orig) {
        return ^BOOL(id selfObj, id chat) {
            BOOL has = ((BOOL (*)(id, SEL, id))orig)(selfObj, @selector(hasFileOwnerWithChatEntity:), chat);
            if (has) return YES;
            if (chat && [chat respondsToSelector:@selector(mediatype)]) {
                @try {
                    if ([chat mediatype] == 41 && PVDriveCanonicalFilePathForChat(chat).length) {
                        if ([selfObj respondsToSelector:@selector(addFileOwnerWithChatEntity:)]) {
                            [selfObj addFileOwnerWithChatEntity:chat];
                        }
                        return YES;
                    }
                } @catch (NSException *e) {}
            }
            return NO;
        };
    });

    PVLog(@"gdrive-ext: hooks ensured (%lu installed)", (unsigned long)PVDriveHookedSet().count);
}

@end
