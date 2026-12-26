// SPDX-License-Identifier: GPL-3.0-or-later
// PVKeep — see PVKeep.h. Written for Zalỏ Business by iOSVN.
#import "PVKeep.h"
#import "PVLog.h"
#import "PVMedia.h"
#import "PVBookUI.h"
#import "PVCallGuard.h"
#import "../../ZaloCompat/PVFileKind.h"
#import "../../ZaloCompat/PVPushMedia.h"
#import <AVKit/AVKit.h>
#import <AVFoundation/AVFoundation.h>
#import <ImageIO/ImageIO.h>
#import <Network/Network.h>
#import <objc/message.h>
#include <stdatomic.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <unistd.h>

NSString *const PVKeepKeyMode = @"pvrc.media";

@interface PVMedia (Keep)
- (void)savePhoto:(NSURL *)url;
@end

static const NSTimeInterval kWait = 48 * 3600;               // like the kept texts
static const unsigned long long kRoom = 500ull << 20;        // for what is only set aside
static const long long kVideoMost = 40ll << 20, kAnyMost = 15ll << 20;

#pragma mark - Small helpers

static id val(id o, NSString *k) {
    if (!o) return nil;
    @try { return [o valueForKey:k]; } @catch (NSException *e) { return nil; }
}
static NSString *str(id v) {
    if ([v isKindOfClass:NSString.class]) return v;
    return [v isKindOfClass:NSNumber.class] && [v longLongValue] ? [v stringValue] : @"";
}
static NSString *clean(NSString *s, NSUInteger most) {
    s = [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return s.length > most ? [s substringToIndex:most] : s;
}
static dispatch_queue_t files(void) {
    static dispatch_queue_t q; static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("pv.keep", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0)); });
    return q;
}
static NSURL *folder(NSSearchPathDirectory where, NSString *name) {
    NSURL *top = [NSFileManager.defaultManager URLsForDirectory:where inDomains:NSUserDomainMask].firstObject;
    NSURL *d = [top URLByAppendingPathComponent:name isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:d withIntermediateDirectories:YES
        attributes:@{ NSFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication } error:nil];
    return d;
}
static NSURL *aside(void) { return folder(NSCachesDirectory, @"PVRecallAside"); }          // may go when iOS needs room
static NSURL *archive(void) { return folder(NSDocumentDirectory, @"PVBusiness/recall-media"); }

static _Atomic int gNet;   // 0 unknown or none, 1 Wi-Fi, 2 mobile data
static void watchNetwork(void) {
    static nw_path_monitor_t m; static dispatch_once_t once;
    dispatch_once(&once, ^{
        m = nw_path_monitor_create();
        nw_path_monitor_set_queue(m, files());
        nw_path_monitor_set_update_handler(m, ^(nw_path_t p) {
            BOOL up = nw_path_get_status(p) == nw_path_status_satisfied;
            BOOL dear = nw_path_is_expensive(p) || nw_path_is_constrained(p);
            atomic_store(&gNet, !up ? 0 : dear ? 2 : 1);
        });
        nw_path_monitor_start(m);
    });
}

static BOOL fits(NSString *kind, NSString *is) {
    static NSDictionary *ok; static dispatch_once_t once;
    dispatch_once(&once, ^{ ok = @{ @"photo": @[ @"jpg", @"png", @"gif", @"webp", @"jxl", @"heic" ], @"gif": @[ @"gif", @"webp", @"mp4", @"png", @"jpg" ],
                                    @"sticker": @[ @"png", @"webp", @"gif", @"jpg" ], @"video": @[ @"mp4", @"mov" ], @"voice": @[ @"amr", @"aac", @"m4a", @"mp3", @"mp4", @"caf", @"wav" ] }; });
    return is && [ok[kind] containsObject:is];
}
static NSString *waiting(NSString *ident) {      // name of the copy set aside, on the files queue
    for (NSString *n in [NSFileManager.defaultManager contentsOfDirectoryAtPath:aside().path error:nil])
        if ([n.stringByDeletingPathExtension isEqualToString:ident]) return n;
    return nil;
}
// A second name for the same bytes: at once, and no room taken while Zalo keeps its own.
static BOOL second(NSString *from, NSString *to) {
    [NSFileManager.defaultManager removeItemAtPath:to error:nil];
    if (link(from.fileSystemRepresentation, to.fileSystemRepresentation) == 0) { utimes(to.fileSystemRepresentation, NULL); return YES; }
    return [NSFileManager.defaultManager copyItemAtPath:from toPath:to error:nil];
}
static BOOL setAside(NSDictionary *media, NSString *from) {
    if (!from.length || ![NSFileManager.defaultManager fileExistsAtPath:from]) return NO;
    NSString *is = PVKindOfFile(from), *ident = media[@"id"];
    if (!fits(media[@"kind"], is)) return NO;
    if (waiting(ident)) return YES;
    return second(from, [aside().path stringByAppendingPathComponent:[ident stringByAppendingPathExtension:is]]);
}
static NSString *full(NSString *path) {
    return !path.length ? nil : [path hasPrefix:@"/"] ? path : [NSHomeDirectory() stringByAppendingPathComponent:path];
}

#pragma mark - Fetching through Zalo

// Zalo's own downloader for messages being shared on: it knows its addresses and opens
// locked files. It answers with where the file is.
// A recalled message is asked for by its address alone, and such a request can go without
// any answer: voice and video waited two minutes for one, and were lost when Zalo was
// closed before that. So this step has a short limit, and direct() below comes after it.
static void askZalo(id chat, NSDictionary *media, void (^done)(NSString *path)) {
    BOOL video = [media[@"kind"] isEqualToString:@"video"];
    // ZASharingLinkInfo has numbers of its own: 1 photo, 2 video, 0 the rest. With the
    // message's number a voice (2) was asked for as a video.
    unsigned long long sort = video ? 2 : [media[@"kind"] isEqualToString:@"photo"] ? 1 : 0;
    dispatch_async(dispatch_get_main_queue(), ^{
        __block BOOL answered = NO;
        void (^answer)(NSString *) = ^(NSString *path) {
            dispatch_async(files(), ^{ if (!answered) { answered = YES; done(path); } });
        };
        @try {
            Class loader = NSClassFromString(@"ZAChatSharingDownloader"), info = NSClassFromString(@"ZASharingLinkInfo");
            id shared = [loader respondsToSelector:NSSelectorFromString(@"sharedIntance")] ? ((id (*)(id, SEL))objc_msgSend)(loader, NSSelectorFromString(@"sharedIntance")) : nil;
            void (^progress)(id, double) = ^(id item, double part) {};
            void (^finished)(id, BOOL) = ^(id item, BOOL ok) { answer(ok ? str(val(item, @"localPath")) : nil); };
            SEL whole = NSSelectorFromString(@"downloadDataWithChat:progressing:withCompletion:");
            SEL parts = NSSelectorFromString(@"_downloadDataWithRequestId:linkInfo:cloudModel:progressing:withCompletion:");
            SEL make = NSSelectorFromString(@"initWithURL:thumbURL:fileExt:fileName:mediaType:isExternalLink:chatEntity:");
            if (chat && [shared respondsToSelector:whole]) {
                ((id (*)(id, SEL, id, id, id))objc_msgSend)(shared, whole, chat, progress, finished);
            } else if ([media[@"url"] length] && [shared respondsToSelector:parts] && [info instancesRespondToSelector:make]) {
                id link = ((id (*)(id, SEL, id, id, id, id, unsigned long long, BOOL, id))objc_msgSend)([info alloc], make, media[@"url"], nil, media[@"ext"], nil,
                                                                                                      sort, NO, nil);
                if (link) ((id (*)(id, SEL, id, id, id, id, id))objc_msgSend)(shared, parts, [@"pv-" stringByAppendingString:media[@"id"]], link, nil, progress, finished);
                else answer(nil);
            } else { answer(nil); return; }
        } @catch (NSException *e) { answer(nil); return; }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (video ? 90 : 20) * NSEC_PER_SEC), files(), ^{ if (!answered) { answered = YES; done(nil); } });
    });
}
// The file straight from the address in the message, without Zalo's downloader. What comes
// back is looked at like any other file, so a locked one or an error page is not kept.
static void direct(NSDictionary *media, void (^done)(NSString *path)) {
    NSURL *url = [NSURL URLWithString:media[@"url"] ?: @""];
    NSString *scheme = url.scheme.lowercaseString;
    if (!url.host.length || !([scheme isEqualToString:@"https"] || [scheme isEqualToString:@"http"])) { dispatch_async(files(), ^{ done(nil); }); return; }
    static NSURLSession *session; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *c = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        c.timeoutIntervalForRequest = 20; c.timeoutIntervalForResource = 180;
        session = [NSURLSession sessionWithConfiguration:c];
    });
    [[session downloadTaskWithURL:url completionHandler:^(NSURL *at, NSURLResponse *answer, NSError *error) {
        NSInteger code = [answer isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)answer).statusCode : 200;
        NSNumber *size = nil;
        [at getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
        NSString *mine = nil;
        if (at && !error && code / 100 == 2 && size.longLongValue <= (200ll << 20)) {   // iOS deletes its own copy as soon as this returns
            mine = [aside().path stringByAppendingPathComponent:[@"now-" stringByAppendingString:NSUUID.UUID.UUIDString]];
            if (![NSFileManager.defaultManager moveItemAtPath:at.path toPath:mine error:nil]) mine = nil;
        }
        dispatch_async(files(), ^{
            done(mine);
            if (mine) [NSFileManager.defaultManager removeItemAtPath:mine error:nil];
        });
    }] resume];
}
// Tries both ways and sets the file aside. how: which one brought it. On the files queue.
static void bring(id chat, NSDictionary *m, void (^done)(BOOL ok, NSString *how)) {
    void (^zalo)(void (^)(void)) = ^(void (^otherwise)(void)) {
        askZalo(chat, m, ^(NSString *path) { if (setAside(m, path)) done(YES, @"zalo"); else otherwise(); });
    };
    void (^link)(void (^)(void)) = ^(void (^otherwise)(void)) {
        direct(m, ^(NSString *path) { if (setAside(m, path)) done(YES, @"link"); else otherwise(); });
    };
    // A sticker is a small public picture: straight from its address, or from the other one.
    if ([m[@"kind"] isEqualToString:@"sticker"]) {
        link(^{
            NSMutableDictionary *n = [m mutableCopy]; n[@"url"] = m[@"other"] ?: @"";
            direct(n, ^(NSString *path) { BOOL ok = setAside(m, path); done(ok, ok ? @"link" : @"none"); });
        });
        return;
    }
    // With the message at hand Zalo can also open locked files; with the address alone the plain way is the sure one.
    if (chat) zalo(^{ link(^{ done(NO, @"none"); }); });
    else link(^{ zalo(^{ done(NO, @"none"); }); });
}

@implementation PVKeep

+ (NSString *)stickerHost {
    Class c = NSClassFromString(@"FeatureManager");
    SEL shared = NSSelectorFromString(@"sharedFeatureManager"), host = NSSelectorFromString(@"stickerDownloadDomain");
    id m = [c respondsToSelector:shared] ? ((id (*)(id, SEL))objc_msgSend)(c, shared) : nil;
    return [m respondsToSelector:host] ? str(((id (*)(id, SEL))objc_msgSend)(m, host)) : @"";
}

+ (NSDictionary *)describe:(id)e {
    if (![e respondsToSelector:NSSelectorFromString(@"mediatype")]) return nil;
    @try {
        unsigned long long type = ((unsigned long long (*)(id, SEL))objc_msgSend)(e, NSSelectorFromString(@"mediatype"));
        NSString *kind = type == 2 ? @"voice" : type == 3 || type == 46 ? @"video" : type == 11 || type == 28 ? @"photo" : type == 42 ? @"gif" : nil;
        if (type == 41) {   // sent "as a file": still a video or a photo
            SEL film = NSSelectorFromString(@"isVideoFileType"), still = NSSelectorFromString(@"isPhotoFileType");
            if ([e respondsToSelector:film] && ((BOOL (*)(id, SEL))objc_msgSend)(e, film)) kind = @"video";
            else if ([e respondsToSelector:still] && ((BOOL (*)(id, SEL))objc_msgSend)(e, still)) kind = @"photo";
        }
        id rich = val(e, @"richMsgNormal");
        if (type == 16) {
            // A contact card: the name, number and picture are in the message itself.
            SEL user = NSSelectorFromString(@"isRecommendProfile");
            if (![e respondsToSelector:user] || !((BOOL (*)(id, SEL))objc_msgSend)(e, user)) return nil;
            NSString *name = clean(str(val(rich, @"title")), 120), *phone = clean(str(val(rich, @"contactPhoneNumber")), 24);
            NSString *note = clean(str(val(rich, @"contactCaption")), 300);
            if ([note hasPrefix:@"{"]) note = @"";
            if (!name.length && !phone.length) return nil;
            return @{ @"kind": @"card", @"name": name, @"phone": phone, @"note": note, @"uid": clean(str(val(rich, @"contactId")), 40), @"url": clean(str(val(rich, @"thumb")), 1500) };
        }
        long long gid = [val(e, @"globalId") longLongValue], cid = [val(e, @"clientId") longLongValue];
        if (gid <= 0 && cid <= 0) return nil;
        // A sticker, also one already taken back (36, 54): its number stays in the message.
        if (type == 7 || type == 10 || type == 36 || type == 54) {
            long long number = [str(val(rich, @"eId")) longLongValue];
            if (number <= 0) return nil;
            NSArray *two = PVStickerAddresses([self stickerHost], [NSString stringWithFormat:@"%lld", number]);
            return @{ @"id": [NSString stringWithFormat:@"%lld-%lld", gid, cid], @"kind": @"sticker", @"type": @(type), @"ext": @"", @"path": @"", @"bytes": @0,
                      @"url": two[0], @"other": two[1] };
        }
        if (!kind) return nil;
        Class loader = NSClassFromString(@"ZAChatSharingDownloader");
        SEL address = NSSelectorFromString(@"origLinkDownloadWithChat:"), ending = NSSelectorFromString(@"fileExtensionWithChat:");
        NSString *url = [loader respondsToSelector:address] ? str(((id (*)(id, SEL, id))objc_msgSend)(loader, address, e)) : @"";
        if (!url.length) url = str(val(rich, @"href"));
        NSString *ext = [loader respondsToSelector:ending] ? str(((id (*)(id, SEL, id))objc_msgSend)(loader, ending, e)) : @"";
        NSString *path = str(val(val(e, @"chatResourcePath"), @"absolutePath")), *home = [NSHomeDirectory() stringByAppendingString:@"/"];
        if ([path hasPrefix:home]) path = [path substringFromIndex:home.length];   // the folder's name changes when the app is installed again
        return @{ @"id": [NSString stringWithFormat:@"%lld-%lld", gid, cid], @"kind": kind, @"type": @(type), @"ext": ext, @"url": url.length < 3000 ? url : @"",
                  @"path": path, @"bytes": @(MAX(0, [val(rich, @"fileSize") longLongValue])) };
    } @catch (NSException *x) { return nil; }
}
+ (NSString *)labelOf:(NSDictionary *)m {
    NSString *k = m[@"kind"];
    if ([k isEqualToString:@"card"]) {
        NSMutableArray *parts = [NSMutableArray array];
        for (NSString *p in @[ m[@"name"] ?: @"", m[@"phone"] ?: @"" ]) if (p.length) [parts addObject:p];
        return [@"Danh thiếp: " stringByAppendingString:[parts componentsJoinedByString:@" · "]];
    }
    return [k isEqualToString:@"photo"] ? @"Ảnh" : [k isEqualToString:@"video"] ? @"Video" : [k isEqualToString:@"voice"] ? @"Tin thoại" : [k isEqualToString:@"sticker"] ? @"Sticker" : @"Ảnh động";
}

#pragma mark - Setting aside, keeping

static NSMutableArray<void (^)(void)> *gLine;   // on the files queue
static int gBusy;
static void next(void) {
    while (gBusy < 2 && gLine.count) {
        void (^go)(void) = gLine.firstObject;
        [gLine removeObjectAtIndex:0];
        gBusy++;
        go();
    }
}
static BOOL allowed(NSDictionary *m) {
    NSInteger mode = [NSUserDefaults.standardUserDefaults integerForKey:PVKeepKeyMode];
    int net = atomic_load(&gNet);
    long long size = [m[@"bytes"] longLongValue];
    BOOL video = [m[@"kind"] isEqualToString:@"video"];
    if (mode == PVKeepNone || !net || (mode == PVKeepWifi && net != 1) || (video && net != 1)) return NO;
    return size <= (video ? kVideoMost : kAnyMost);
}
+ (void)start { watchNetwork(); }
+ (void)arrived:(id)chat media:(NSDictionary *)m {
    NSString *ident = m[@"id"];
    if (![ident length] || [m[@"kind"] isEqualToString:@"sticker"]) return;   // a sticker's address stays good: fetched only once recalled
    // Called for every sight of a message: each one is taken care of once.
    static NSMutableSet *seen; static dispatch_once_t once;
    dispatch_once(&once, ^{ seen = [NSMutableSet set]; });
    @synchronized (seen) {
        if ([seen containsObject:ident]) return;
        if (seen.count > 3000) [seen removeAllObjects];
        [seen addObject:ident];
    }
    watchNetwork();
    // Zalo often fetches the file by itself in the first seconds; then nothing is fetched
    // twice. A voice message is small and can be gone again at once, so it does not wait.
    double pause = [m[@"kind"] isEqualToString:@"voice"] ? .3 : 1.5;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(pause * NSEC_PER_SEC)), files(), ^{
        if (waiting(ident)) return;
        if (setAside(m, full(m[@"path"]))) { PVLog(@"recall: aside %@ ok=1 by=own", m[@"kind"]); return; }
        if (!allowed(m)) { PVLog(@"recall: aside %@ ok=0 by=wait", m[@"kind"]); return; }
        if (!gLine) gLine = [NSMutableArray array];
        if (gLine.count >= 80) [gLine removeObjectAtIndex:0];
        [gLine addObject:^{
            if (waiting(ident) || setAside(m, full(m[@"path"]))) { gBusy--; next(); return; }
            bring(chat, m, ^(BOOL ok, NSString *how) {
                PVLog(@"recall: aside %@ ok=%d by=%@", m[@"kind"], ok, how);
                gBusy--;
                next();
            });
        }];
        next();
    });
}
+ (void)adopt:(NSURL *)file media:(NSDictionary *)m {
    if (![m[@"id"] length] || !file) return;
    dispatch_async(files(), ^{
        if (setAside(m, file.path)) { PVLog(@"recall: aside %@ ok=1 by=push", m[@"kind"]); [NSFileManager.defaultManager removeItemAtURL:file error:nil]; }
    });
}
static NSString *moveIn(NSString *name) {
    NSURL *from = [aside() URLByAppendingPathComponent:name], *to = [archive() URLByAppendingPathComponent:name];
    [NSFileManager.defaultManager removeItemAtURL:to error:nil];
    if (![NSFileManager.defaultManager moveItemAtURL:from toURL:to error:nil]) return nil;
    utimes(to.fileSystemRepresentation, NULL);
    return name;
}
+ (void)recalled:(NSDictionary *)m done:(void (^)(NSString *))done {
    if (![m[@"id"] length]) { done(nil); return; }
    // Zalo is about to delete its own file: take the second name now, on this very thread.
    NSString *here = full(m[@"path"]), *held = nil;
    if (here && [NSFileManager.defaultManager fileExistsAtPath:here]) {
        held = [aside().path stringByAppendingPathComponent:[@"now-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        if (!second(here, held)) held = nil;
    }
    dispatch_async(files(), ^{
        NSString *name = waiting(m[@"id"]);
        if (!name && held && setAside(m, held)) name = waiting(m[@"id"]);
        if (held) [NSFileManager.defaultManager removeItemAtPath:held error:nil];
        if (name) { NSString *in = moveIn(name); PVLog(@"recall: media %@ kept=%d", m[@"kind"], in != nil); done(in); return; }
        bring(nil, m, ^(BOOL ok, NSString *how) {
            NSString *late = waiting(m[@"id"]), *in = late ? moveIn(late) : nil;
            PVLog(@"recall: media %@ fetched=%d by=%@", m[@"kind"], in != nil, how);
            done(in);
        });
    });
}
+ (void)copyOf:(id)chat media:(NSDictionary *)m named:(NSString *)name done:(void (^)(NSURL *))done {
    void (^give)(NSString *) = ^(NSString *from) {       // on the files queue
        NSString *is = from ? PVKindOfFile(from) : nil;
        NSURL *to = nil;
        if (fits(m[@"kind"], is)) {
            NSURL *dir = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:@"PVShare" isDirectory:YES];
            [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
            to = [dir URLByAppendingPathComponent:[name stringByAppendingPathExtension:is]];
            [NSFileManager.defaultManager removeItemAtURL:to error:nil];
            if (![NSFileManager.defaultManager copyItemAtPath:from toPath:to.path error:nil]) to = nil;
        }
        dispatch_async(dispatch_get_main_queue(), ^{ done(to); });
    };
    dispatch_async(files(), ^{
        NSString *here = full(m[@"path"]), *had = nil;
        if (here && [NSFileManager.defaultManager fileExistsAtPath:here] && fits(m[@"kind"], PVKindOfFile(here))) { give(here); return; }
        if ((had = waiting(m[@"id"]))) { give([aside().path stringByAppendingPathComponent:had]); return; }
        bring(chat, m, ^(BOOL ok, NSString *how) {
            NSString *got = ok ? waiting(m[@"id"]) : nil;
            give(got ? [aside().path stringByAppendingPathComponent:got] : nil);
        });
    });
}
+ (NSURL *)fileNamed:(NSString *)name {
    if (![name isKindOfClass:NSString.class] || !name.length || [name containsString:@"/"]) return nil;
    NSURL *u = [archive() URLByAppendingPathComponent:name];
    return [NSFileManager.defaultManager fileExistsAtPath:u.path] ? u : nil;
}
static unsigned long long sizeOf(NSURL *dir) {
    unsigned long long sum = 0;
    for (NSURL *u in [NSFileManager.defaultManager contentsOfDirectoryAtURL:dir includingPropertiesForKeys:@[ NSURLFileSizeKey ] options:0 error:nil]) {
        NSNumber *n = nil; [u getResourceValue:&n forKey:NSURLFileSizeKey error:nil]; sum += n.unsignedLongLongValue;
    }
    return sum;
}
+ (unsigned long long)bytesUsed { return sizeOf(aside()) + sizeOf(archive()); }
+ (void)tidyKeeping:(NSSet<NSString *> *)names {
    dispatch_async(files(), ^{
        NSFileManager *fm = NSFileManager.defaultManager;
        for (NSURL *u in [fm contentsOfDirectoryAtURL:archive() includingPropertiesForKeys:@[ NSURLContentModificationDateKey ] options:0 error:nil]) {
            NSDate *at = nil; [u getResourceValue:&at forKey:NSURLContentModificationDateKey error:nil];
            if (![names containsObject:u.lastPathComponent] && -at.timeIntervalSinceNow > 300) [fm removeItemAtURL:u error:nil];   // a new one may not be listed yet
        }
        NSMutableArray *kept = [NSMutableArray array];
        unsigned long long sum = 0;
        for (NSURL *u in [fm contentsOfDirectoryAtURL:aside() includingPropertiesForKeys:@[ NSURLContentModificationDateKey, NSURLFileSizeKey ] options:0 error:nil]) {
            NSDate *at = nil; NSNumber *n = nil;
            [u getResourceValue:&at forKey:NSURLContentModificationDateKey error:nil]; [u getResourceValue:&n forKey:NSURLFileSizeKey error:nil];
            if (-at.timeIntervalSinceNow > kWait) { [fm removeItemAtURL:u error:nil]; continue; }
            [kept addObject:@[ at ?: NSDate.distantPast, u, n ?: @0 ]]; sum += n.unsignedLongLongValue;
        }
        [kept sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) { return [a[0] compare:b[0]]; }];
        for (NSArray *one in kept) {
            if (sum <= kRoom) break;
            if ([fm removeItemAtURL:one[1] error:nil]) sum -= MIN(sum, [one[2] unsignedLongLongValue]);
        }
    });
}
+ (void)clear {
    dispatch_async(files(), ^{
        [gLine removeAllObjects];
        [NSFileManager.defaultManager removeItemAtURL:aside() error:nil];
        [NSFileManager.defaultManager removeItemAtURL:archive() error:nil];
    });
}

+ (void)thumbnailFor:(NSString *)name kind:(NSString *)kind done:(void (^)(UIImage *))done {
    static NSCache *seen; static dispatch_once_t once;
    dispatch_once(&once, ^{ seen = [NSCache new]; seen.countLimit = 200; });
    UIImage *had = name ? [seen objectForKey:name] : nil;
    NSURL *u = had ? nil : [self fileNamed:name];
    if (had || !u || [kind isEqualToString:@"voice"]) { done(had); return; }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *small = nil;
        if ([@[ @"mp4", @"mov" ] containsObject:u.pathExtension]) {
            AVAssetImageGenerator *g = [AVAssetImageGenerator assetImageGeneratorWithAsset:[AVURLAsset assetWithURL:u]];
            g.appliesPreferredTrackTransform = YES; g.maximumSize = CGSizeMake(160, 160);
            CGImageRef i = [g copyCGImageAtTime:kCMTimeZero actualTime:NULL error:nil];
            if (i) { small = [UIImage imageWithCGImage:i]; CGImageRelease(i); }
        } else {
            CGImageSourceRef s = CGImageSourceCreateWithURL((__bridge CFURLRef)u, NULL);
            CGImageRef i = s ? CGImageSourceCreateThumbnailAtIndex(s, 0, (__bridge CFDictionaryRef)@{ (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
                (id)kCGImageSourceCreateThumbnailWithTransform: @YES, (id)kCGImageSourceThumbnailMaxPixelSize: @160 }) : NULL;
            if (i) { small = [UIImage imageWithCGImage:i]; CGImageRelease(i); }
            if (s) CFRelease(s);
        }
        if (small) {
            UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(52, 52)];
            UIImage *from = small;
            small = [r imageWithActions:^(UIGraphicsImageRendererContext *c) {
                CGFloat k = MAX(52 / from.size.width, 52 / from.size.height), w = from.size.width * k, h = from.size.height * k;
                [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 52, 52) cornerRadius:10] addClip];
                [from drawInRect:CGRectMake((52 - w) / 2, (52 - h) / 2, w, h)];
            }];
            [seen setObject:small forKey:name];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ done(small); });
    });
}
+ (void)show:(NSURL *)file kind:(NSString *)kind title:(NSString *)title subtitle:(NSString *)subtitle from:(UIViewController *)vc {
    UIViewController *v = [[NSClassFromString(@"PVKeepViewer") alloc] init];
    [v setValue:file forKey:@"file"]; [v setValue:kind forKey:@"kind"];
    [v setValue:title ?: @"" forKey:@"who"]; [v setValue:subtitle ?: @"" forKey:@"when"];
    v.modalPresentationStyle = UIModalPresentationFullScreen;
    [vc presentViewController:v animated:YES completion:nil];
}
@end

#pragma mark - Looking at one

@interface PVKeepViewer : UIViewController <UIScrollViewDelegate>
@property (nonatomic, strong) NSURL *file;
@property (nonatomic, copy) NSString *kind, *who, *when;
@end
@implementation PVKeepViewer {
    UIImageView *_picture;
    UIScrollView *_zoom;
    AVPlayerViewController *_movie;
    UIButton *_play;
    id _voice;              // Zalo's item while its player has our voice message
    NSTimer *_look;
}
- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }
- (BOOL)moving { return [@[ @"mp4", @"mov" ] containsObject:self.file.pathExtension] && ![self.kind isEqualToString:@"voice"]; }
static UIImage *animated(NSURL *u) {
    CGImageSourceRef s = CGImageSourceCreateWithURL((__bridge CFURLRef)u, NULL);
    size_t n = s ? CGImageSourceGetCount(s) : 0;
    UIImage *out = nil;
    if (n > 1) {
        NSMutableArray *all = [NSMutableArray array];
        double long1 = 0;
        for (size_t i = 0; i < MIN(n, 120); i++) {
            CGImageRef f = CGImageSourceCreateThumbnailAtIndex(s, i, (__bridge CFDictionaryRef)@{ (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES, (id)kCGImageSourceThumbnailMaxPixelSize: @700 });
            if (!f) continue;
            [all addObject:[UIImage imageWithCGImage:f]]; CGImageRelease(f);
            NSDictionary *p = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(s, i, NULL)), *g = p[(id)kCGImagePropertyGIFDictionary];
            double d = [g[(id)kCGImagePropertyGIFUnclampedDelayTime] doubleValue];
            long1 += d > .015 ? d : .1;
        }
        if (all.count > 1) out = [UIImage animatedImageWithImages:all duration:long1];
    }
    if (s) CFRelease(s);
    return out ?: [UIImage imageWithContentsOfFile:u.path];
}
- (UIButton *)button:(NSString *)text symbol:(NSString *)symbol action:(SEL)action {
    SEL glass = NSSelectorFromString(@"glassButtonConfiguration");   // iOS 26, drawn by the system
    BOOL own = [UIButtonConfiguration respondsToSelector:glass];
    UIButtonConfiguration *c = own ? ((id (*)(id, SEL))objc_msgSend)(UIButtonConfiguration.class, glass) : [UIButtonConfiguration grayButtonConfiguration];
    c.title = text; c.image = [UIImage systemImageNamed:symbol]; c.imagePadding = 8; c.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    c.baseForegroundColor = UIColor.whiteColor;
    if (!own) c.background.backgroundColor = [UIColor colorWithWhite:1 alpha:.18];
    c.contentInsets = NSDirectionalEdgeInsetsMake(14, 18, 14, 18);
    c.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *a) { NSMutableDictionary *m = [a mutableCopy]; m[NSFontAttributeName] = [UIFont systemFontOfSize:18 weight:UIFontWeightSemibold]; return m; };
    UIButton *b = [UIButton buttonWithConfiguration:c primaryAction:nil];
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    BOOL voice = [self.kind isEqualToString:@"voice"];
    UILabel *head = [UILabel new];
    head.numberOfLines = 2; head.textColor = UIColor.whiteColor; head.font = [UIFont systemFontOfSize:19 weight:UIFontWeightSemibold];
    head.text = [NSString stringWithFormat:@"%@\n%@", self.who, self.when];
    UIButton *close = [self button:@"" symbol:@"xmark" action:@selector(leave)];
    close.accessibilityLabel = @"Đóng";
    UIButtonConfiguration *cross = close.configuration;
    cross.title = nil; cross.imagePadding = 0; cross.contentInsets = NSDirectionalEdgeInsetsZero;
    cross.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightMedium];
    close.configuration = cross;
    UIStackView *foot = [[UIStackView alloc] initWithArrangedSubviews:voice ? @[ [self button:@"Chia sẻ" symbol:@"square.and.arrow.up" action:@selector(share:)] ]
        : @[ [self button:@"Lưu vào Ảnh" symbol:@"square.and.arrow.down" action:@selector(save)], [self button:@"Chia sẻ" symbol:@"square.and.arrow.up" action:@selector(share:)] ]];
    foot.spacing = 12; foot.distribution = UIStackViewDistributionFillProportionally;
    UIView *middle;
    if (voice) {
        _play = [self button:@"Nghe" symbol:@"play.fill" action:@selector(toggle)];
        middle = [UIView new];
        _play.translatesAutoresizingMaskIntoConstraints = NO;
        [middle addSubview:_play];
        [NSLayoutConstraint activateConstraints:@[ [_play.centerXAnchor constraintEqualToAnchor:middle.centerXAnchor], [_play.centerYAnchor constraintEqualToAnchor:middle.centerYAnchor],
                                                   [_play.widthAnchor constraintGreaterThanOrEqualToConstant:180], [_play.heightAnchor constraintGreaterThanOrEqualToConstant:72] ]];
    } else if (self.moving) {
        _movie = [AVPlayerViewController new];
        _movie.player = [AVPlayer playerWithURL:self.file];
        [self addChildViewController:_movie];
        middle = _movie.view;
        [_movie didMoveToParentViewController:self];
    } else {
        _zoom = [UIScrollView new];
        _zoom.delegate = self; _zoom.maximumZoomScale = 5;
        _zoom.showsVerticalScrollIndicator = _zoom.showsHorizontalScrollIndicator = NO;
        _picture = [UIImageView new];
        _picture.contentMode = UIViewContentModeScaleAspectFit;
        [_zoom addSubview:_picture];
        middle = _zoom;
        NSURL *u = self.file;
        __weak PVKeepViewer *weak = self;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            UIImage *i = animated(u);
            dispatch_async(dispatch_get_main_queue(), ^{ PVKeepViewer *me = weak; if (!me) return; me->_picture.image = i; if (!i) [PVBookUI toast:@"Máy không đọc được ảnh này, hãy bấm Chia sẻ"]; });
        });
    }
    for (UIView *v in @[ middle, head, close, foot ]) { v.translatesAutoresizingMaskIntoConstraints = NO; [self.view addSubview:v]; }
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [close.widthAnchor constraintEqualToConstant:44], [close.heightAnchor constraintEqualToConstant:44],
        [close.topAnchor constraintEqualToAnchor:g.topAnchor constant:8], [close.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-14],
        [head.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:18], [head.centerYAnchor constraintEqualToAnchor:close.centerYAnchor],
        [head.trailingAnchor constraintLessThanOrEqualToAnchor:close.leadingAnchor constant:-12],
        [middle.topAnchor constraintEqualToAnchor:close.bottomAnchor constant:10], [middle.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [middle.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor], [middle.bottomAnchor constraintEqualToAnchor:foot.topAnchor constant:-12],
        [foot.centerXAnchor constraintEqualToAnchor:g.centerXAnchor], [foot.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-10],
        [foot.widthAnchor constraintLessThanOrEqualToAnchor:g.widthAnchor constant:-28],
    ]];
    [close setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (_zoom && _zoom.zoomScale == 1) { _picture.frame = _zoom.bounds; _zoom.contentSize = _zoom.bounds.size; }
}
- (UIView *)viewForZoomingInScrollView:(UIScrollView *)s { return _picture; }
- (void)viewDidAppear:(BOOL)a {
    [super viewDidAppear:a];
    if (!_movie || PVCallNear()) return;
    AVPlayer *p = _movie.player;
    dispatch_async(PVAudioQueue(), ^{
        if (!PVCallNear()) [AVAudioSession.sharedInstance setCategory:AVAudioSessionCategoryPlayback error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{ [p play]; });
    });
}
- (void)viewWillDisappear:(BOOL)a { [super viewWillDisappear:a]; [_movie.player pause]; [self quiet]; }
- (void)leave { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)save {
    if (self.moving) [PVMedia.shared saveVideo:self.file]; else [PVMedia.shared savePhoto:self.file];
}
- (void)share:(UIButton *)b {
    UIActivityViewController *s = [[UIActivityViewController alloc] initWithActivityItems:@[ self.file ] applicationActivities:nil];
    s.popoverPresentationController.sourceView = b;
    [self presentViewController:s animated:YES completion:nil];
}

// Voice messages are AMR or AAC. iOS no longer plays AMR; Zalo's own player does both.
- (id)player {
    Class c = NSClassFromString(@"ZAVoicePlayingManager");
    return [c respondsToSelector:NSSelectorFromString(@"sharedInstance")] ? ((id (*)(id, SEL))objc_msgSend)(c, NSSelectorFromString(@"sharedInstance")) : nil;
}
- (BOOL)playing {
    if (!_voice) return NO;
    id p = [self player];
    return [p respondsToSelector:NSSelectorFromString(@"isPlaying")] && ((BOOL (*)(id, SEL))objc_msgSend)(p, NSSelectorFromString(@"isPlaying"));
}
- (void)faceOf:(BOOL)on {
    UIButtonConfiguration *c = _play.configuration;
    c.title = on ? @"Dừng" : @"Nghe"; c.image = [UIImage systemImageNamed:on ? @"stop.fill" : @"play.fill"];
    _play.configuration = c;
}
- (void)quiet {
    [_look invalidate]; _look = nil;
    if (!_voice) return;
    id p = [self player];
    SEL stop = NSSelectorFromString(@"stopPlay");
    @try { if ([p respondsToSelector:stop]) ((BOOL (*)(id, SEL))objc_msgSend)(p, stop); } @catch (NSException *e) {}
    _voice = nil;
    [self faceOf:NO];
}
- (void)toggle {
    if (_voice) { [self quiet]; return; }
    if (PVCallNear()) { [PVBookUI toast:@"Đang có cuộc gọi"]; return; }
    @try {
        Class item = NSClassFromString(@"ZAVoicePlayItem"), util = NSClassFromString(@"ZAVoiceUtilities");
        SEL make = NSSelectorFromString(@"itemWithStreamURL:formatType:inEarMode:"), ear = NSSelectorFromString(@"inEarModeWithSourceType:"), go = NSSelectorFromString(@"playWithVoiceItem:atProgress:error:");
        id p = [self player];
        if (![item respondsToSelector:make] || ![p respondsToSelector:go]) { [PVBookUI toast:@"Không mở được trình phát, hãy bấm Chia sẻ"]; return; }
        unsigned long long mode = [util respondsToSelector:ear] ? ((unsigned long long (*)(id, SEL, unsigned long long))objc_msgSend)(util, ear, 0) : 0;
        _voice = ((id (*)(id, SEL, id, unsigned long long, unsigned long long))objc_msgSend)(item, make, self.file.path, [self.file.pathExtension isEqualToString:@"amr"] ? 1 : 2, mode);
        NSError *trouble = nil;
        if (!_voice || !((BOOL (*)(id, SEL, id, id, NSError **))objc_msgSend)(p, go, _voice, @0, &trouble)) {
            _voice = nil;
            PVLog(@"recall: voice play failed %ld", (long)trouble.code);
            [PVBookUI toast:@"Không phát được tin thoại này"];
            return;
        }
    } @catch (NSException *e) { _voice = nil; [PVBookUI toast:@"Không phát được tin thoại này"]; return; }
    [self faceOf:YES];
    __weak PVKeepViewer *weak = self;
    __block int still = 0;
    _look = [NSTimer scheduledTimerWithTimeInterval:.5 repeats:YES block:^(NSTimer *t) {
        PVKeepViewer *me = weak;
        if (!me) { [t invalidate]; return; }
        still = me.playing ? 0 : still + 1;
        if (still >= 3) { [t invalidate]; me->_look = nil; me->_voice = nil; [me faceOf:NO]; }
    }];
}
@end
