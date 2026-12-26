// SPDX-License-Identifier: GPL-3.0-or-later
// PVDrive — see PVDrive.h. Written for Zalỏ Business by iOSVN.
//
// Zalo's own backup on Google Drive takes the photos and leaves films, files and voice messages
// behind. This sends those along, through the sign-in Zalo already has. It is off until switched
// on, keeps to Wi-Fi, never writes over a file on the phone and takes only what belongs to the
// account signed in.
//
// Our files lie in the same hidden app folder, marked "pvzalo" and without the mark "user" by which
// Zalo finds its own: it neither counts nor clears them.
#import "PVDrive.h"
#import "PVDriveCore.h"
#import "PVBookUI.h"
#import "PVLog.h"
#import "PVMenu.h"
#import <Network/Network.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <stdatomic.h>

static NSString *const kOn = @"pvdrv.on", *const kMobile = @"pvdrv.mobile", *const kLast = @"pvdrv.last";
static const long long kMost = 500LL << 20;
static NSUserDefaults *prefs(void) { return NSUserDefaults.standardUserDefaults; }
static NSString *documents(void) { return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject; }

#pragma mark - Into Zalo

static BOOL looks(id obj, NSString *sel, const char *types) {
    Method m = obj ? class_getInstanceMethod(object_getClass(obj), NSSelectorFromString(sel)) : NULL;
    const char *is = m ? method_getTypeEncoding(m) : NULL;
    return is && !strcmp(is, types);
}
static id ask(id obj, NSString *sel) { return looks(obj, sel, "@16@0:8") ? ((id (*)(id, SEL))objc_msgSend)(obj, NSSelectorFromString(sel)) : nil; }
static BOOL yes(id obj, NSString *sel) { return looks(obj, sel, "B16@0:8") && ((BOOL (*)(id, SEL))objc_msgSend)(obj, NSSelectorFromString(sel)); }
static void set(id obj, NSString *sel, id value) { ((void (*)(id, SEL, id))objc_msgSend)(obj, NSSelectorFromString(sel), value); }
static NSString *str(id v) { return [v isKindOfClass:NSString.class] ? v : [v isKindOfClass:NSNumber.class] ? [v stringValue] : nil; }

@interface PVDriveWay : NSObject { @public NSString *uid, *space; id service, factory; } @end
@implementation PVDriveWay @end

static id manager(void) {
    Class flow = NSClassFromString(@"CloudDBFlowManager");
    SEL one = NSSelectorFromString(@"sharedCloudDBFlowManager");
    id it = [flow respondsToSelector:one] ? ((id (*)(id, SEL))objc_msgSend)(flow, one) : nil;
    return ask(it, @"mediaSyncMgr");
}
static PVDriveWay *way(NSString **problem) {
    id mgr = manager();
    if (!mgr) { *problem = @"Zalo chưa sẵn sàng, mở lại app rồi thử"; return nil; }
    if (!yes(mgr, @"isAuthorized")) { *problem = @"Chưa đăng nhập Google Drive trong Zalo"; return nil; }
    PVDriveWay *w = [PVDriveWay new];
    w->uid = str(ask(mgr, @"userId")); w->service = ask(mgr, @"service"); w->factory = ask(mgr, @"cloudDriveFactory");
    w->space = str(ask(w->service, @"appDataFolder")) ?: @"appDataFolder";
    BOOL number = w->uid.length && [w->uid rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location == NSNotFound;
    if (!number || !looks(w->service, @"executeApi:completionHandler:", "@32@0:8@16@?24") || !looks(w->factory, @"createListApi", "@16@0:8") ||
        !looks(w->factory, @"createFile", "@16@0:8") || !looks(w->factory, @"createUploadApiWithFile:fileURL:", "@32@0:8@16@24") ||
        !looks(w->factory, @"createDownloadApiWithFile:destinationFileURL:", "@32@0:8@16@24") || !looks(w->factory, @"createDeleteApiWithFile:", "@24@0:8@16")) {
        *problem = @"Bản Zalo này chưa dùng được với Google Drive"; return nil;
    }
    return w;
}

#pragma mark - The state shown

static _Atomic int gNet;            // 0 none or unknown, 1 Wi-Fi, 2 mobile data or Low Data Mode
static atomic_bool gBusy, gStop;
static NSString *gSay;              // main thread
static NSString *const kChanged = @"PVDriveChanged";
static void say(NSString *text) {
    dispatch_async(dispatch_get_main_queue(), ^{
        static NSTimeInterval last;
        NSTimeInterval now = NSDate.timeIntervalSinceReferenceDate;
        BOOL running = atomic_load(&gBusy);
        gSay = text;
        if (running && now - last < .4) return;
        last = now;
        [NSNotificationCenter.defaultCenter postNotificationName:kChanged object:nil];
    });
}
static void watchNetwork(void) {
    static nw_path_monitor_t m; static dispatch_once_t once;
    dispatch_once(&once, ^{
        m = nw_path_monitor_create();
        nw_path_monitor_set_queue(m, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
        nw_path_monitor_set_update_handler(m, ^(nw_path_t p) {
            BOOL up = nw_path_get_status(p) == nw_path_status_satisfied, dear = nw_path_is_expensive(p) || nw_path_is_constrained(p);
            atomic_store(&gNet, !up ? 0 : dear ? 2 : 1);
        });
        nw_path_monitor_start(m);
    });
}
static NSString *blocked(void) {
    int net = atomic_load(&gNet);
    if (atomic_load(&gStop)) return @"Đã dừng";
    if (!net) return @"Mất mạng, lần sau chạy tiếp";
    if (net == 2 && ![prefs() boolForKey:kMobile]) return @"Chờ Wi-Fi để chạy tiếp";
    return nil;
}

#pragma mark - One call at a time

// Runs on our own thread and waits; Zalo answers on a queue of its own. nil: it failed or was stopped.
static id run(PVDriveWay *w, id api, NSTimeInterval most, BOOL *failed) {
    *failed = YES;
    if (!api) return nil;
    __block id answer = nil; __block NSError *wrong = nil;
    dispatch_semaphore_t wait = dispatch_semaphore_create(0);
    set(api, @"setSpaces:", w->space);
    id ticket = ((id (*)(id, SEL, id, id))objc_msgSend)(w->service, NSSelectorFromString(@"executeApi:completionHandler:"), api, ^(id result, __unused id t, NSError *e) {
        answer = result; wrong = e;
        dispatch_semaphore_signal(wait);
    });
    NSTimeInterval began = NSDate.timeIntervalSinceReferenceDate;
    while (dispatch_semaphore_wait(wait, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC))) {
        if (!blocked() && NSDate.timeIntervalSinceReferenceDate - began < most) continue;
        if (looks(ticket, @"cancelTicket", "v16@0:8")) ((void (*)(id, SEL))objc_msgSend)(ticket, NSSelectorFromString(@"cancelTicket"));
        return nil;
    }
    if (wrong) { PVLog(@"drive: error %ld", (long)wrong.code); return nil; }
    *failed = NO;
    return answer;
}
static long long sizeOf(id file) { return looks(file, @"size", "q16@0:8") ? ((long long (*)(id, SEL))objc_msgSend)(file, NSSelectorFromString(@"size")) : 0; }

/// name on Drive → Zalo's file object; nil when it cannot be asked.
static NSDictionary<NSString *, id> *remote(PVDriveWay *w, NSMutableArray *every) {
    id api = ask(w->factory, @"createListApi");
    if (!looks(api, @"setCustomQuery:", "v24@0:8@16") || !looks(api, @"setPageSize:", "v20@0:8i16") || !looks(api, @"setShouldFetchAllPages:", "v20@0:8B16")) return nil;
    set(api, @"setCustomQuery:", [NSString stringWithFormat:@"trashed = false and properties has { key = 'pvzalo' and value = '1' } and properties has { key = 'pvuid' and value = '%@' }", w->uid]);
    ((void (*)(id, SEL, int))objc_msgSend)(api, NSSelectorFromString(@"setPageSize:"), 500);
    ((void (*)(id, SEL, BOOL))objc_msgSend)(api, NSSelectorFromString(@"setShouldFetchAllPages:"), YES);
    BOOL failed;
    id list = run(w, api, 180, &failed);
    NSDictionary *files = ask(list, @"idFiles");
    if (failed || !looks(list, @"idFiles", "@16@0:8") || (files && ![files isKindOfClass:NSDictionary.class])) return nil;
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (id one in files.allValues) {
        NSString *name = str(ask(one, @"name"));
        if (![name hasPrefix:PVDriveMark]) continue;
        [every addObject:one];
        if (!out[name] || sizeOf(one) > sizeOf(out[name])) out[name] = one;
    }
    return out;
}

#pragma mark - What is on the phone

// Films and voice messages lie at <account>/<chat>/<ending>/<message>.<ending>, files at
// Files/<fingerprint>/<name>. Files are shared by the accounts on this phone: Zalo keeps
// a note of whose each one is, and without that note it is left alone.
static BOOL mine(NSString *ident, NSString *name, NSString *uid) {
    Class c = NSClassFromString(@"ZAChatFileManager");
    SEL sel = NSSelectorFromString(@"getFileMetadataWithResourceID:");
    if (![c respondsToSelector:sel]) return NO;
    id note = ((id (*)(id, SEL, id))objc_msgSend)(c, sel, ident);
    if (!looks(note, @"hasOwnerWithUserID:", "B24@0:8@16")) return NO;
    return [str(ask(note, @"fileName")) isEqualToString:name] && ((BOOL (*)(id, SEL, id))objc_msgSend)(note, NSSelectorFromString(@"hasOwnerWithUserID:"), uid);
}
static NSDictionary<NSString *, NSNumber *> *local(NSString *uid) {     // path below Documents → bytes
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *top = documents();
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    void (^look)(NSString *, NSUInteger, BOOL (^)(NSArray<NSString *> *)) = ^(NSString *root, NSUInteger parts, BOOL (^take)(NSArray<NSString *> *)) {
        NSDirectoryEnumerator *walk = [fm enumeratorAtPath:[top stringByAppendingPathComponent:root]];
        for (NSString *rel in walk) @autoreleasepool {
            NSDictionary *is = walk.fileAttributes;
            NSString *path = [root stringByAppendingPathComponent:rel];
            NSArray *all = path.pathComponents;
            if ([is.fileType isEqual:NSFileTypeDirectory]) { if (all.count >= parts) [walk skipDescendants]; continue; }
            if (![is.fileType isEqual:NSFileTypeRegular] || all.count != parts || !is.fileSize || is.fileSize > kMost) continue;
            // Written within the last minute: it may still be on its way down.
            if (-is.fileModificationDate.timeIntervalSinceNow < 60 && -is.fileModificationDate.timeIntervalSinceNow > -60) continue;
            if (take(all)) out[path] = @(is.fileSize);
        }
    };
    look(uid, 4, ^BOOL(NSArray<NSString *> *p) { return PVDriveKind(p[3]) != nil; });
    look(@"Files", 3, ^BOOL(NSArray<NSString *> *p) { return ![p[2] hasPrefix:@"."] && [p[2] caseInsensitiveCompare:@"metadata.plist"] != NSOrderedSame && mine(p[1], p[2], uid); });
    return out;
}

#pragma mark - The three jobs

static void remember(NSString *uid, NSUInteger count) {
    [prefs() setObject:@{ @"uid": uid, @"when": NSDate.date, @"count": @(count) } forKey:kLast];
}
static NSString *megabytes(long long b) { return [NSByteCountFormatter stringFromByteCount:b countStyle:NSByteCountFormatterCountStyleFile]; }

static NSString *upload(PVDriveWay *w) {
    say(@"Đang xem có gì trên Drive…");
    NSDictionary *there = remote(w, nil);
    if (!there) return blocked() ?: @"Không đọc được Google Drive";
    say(@"Đang tìm video, tệp, tin thoại…");
    NSDictionary<NSString *, NSNumber *> *here = local(w->uid);
    NSMutableArray<NSString *> *todo = [NSMutableArray array];
    long long left = 0;
    for (NSString *path in here) {
        NSString *name = PVDriveName(path);
        // On Drive already, unless what is there is only a part of it.
        if (!name || (there[name] && sizeOf(there[name]) >= here[path].longLongValue)) continue;
        [todo addObject:path]; left += here[path].longLongValue;
    }
    [todo sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) { return [here[a] compare:here[b]]; }];     // small ones first
    PVLog(@"drive: up found=%lu there=%lu todo=%lu mb=%lld", (unsigned long)here.count, (unsigned long)there.count, (unsigned long)todo.count, left >> 20);
    NSUInteger sent = 0, bad = 0, inRow = 0;
    NSString *why = nil;
    for (NSString *path in todo) @autoreleasepool {
        if ((why = blocked())) break;
        say([NSString stringWithFormat:@"Đang gửi lên %lu/%lu, còn %@", (unsigned long)(sent + bad + 1), (unsigned long)todo.count, megabytes(left)]);
        left -= here[path].longLongValue;
        NSURL *at = [NSURL fileURLWithPath:[documents() stringByAppendingPathComponent:path]];
        id file = ask(w->factory, @"createFile"), old = there[PVDriveName(path)];
        if (![NSFileManager.defaultManager fileExistsAtPath:at.path] || !file) { bad++; continue; }
        set(file, @"setName:", PVDriveName(path));
        set(file, @"setMimeType:", @"application/octet-stream");
        set(file, @"setProperties:", @{ @"pvzalo": @"1", @"pvuid": w->uid });
        BOOL failed;
        run(w, ((id (*)(id, SEL, id, id))objc_msgSend)(w->factory, NSSelectorFromString(@"createUploadApiWithFile:fileURL:"), file, at), 3600, &failed);
        if (!failed) {
            sent++; inRow = 0;
            BOOL ignored;
            if (old) run(w, ((id (*)(id, SEL, id))objc_msgSend)(w->factory, NSSelectorFromString(@"createDeleteApiWithFile:"), old), 60, &ignored);
        } else if ((why = blocked())) break;
        else { bad++; if (++inRow >= 3) { why = @"Drive từ chối nhận, có thể đã đầy"; break; } }
    }
    PVLog(@"drive: up done sent=%lu bad=%lu", (unsigned long)sent, (unsigned long)bad);
    remember(w->uid, there.count + sent);
    if (why) return sent ? [NSString stringWithFormat:@"%@. Đã gửi %lu/%lu", why, (unsigned long)sent, (unsigned long)todo.count] : why;
    return bad ? [NSString stringWithFormat:@"Đã gửi %lu mục, %lu mục lỗi", (unsigned long)sent, (unsigned long)bad]
        : sent ? [NSString stringWithFormat:@"Đã gửi thêm %lu mục", (unsigned long)sent] : @"Drive đã có đủ, không có gì mới";
}

static NSMutableSet<NSString *> *gBack;      // paths brought back by us, under @synchronized(lock())
static id lock(void) { static id o; static dispatch_once_t once; dispatch_once(&once, ^{ o = [NSObject new]; }); return o; }
static NSURL *notes(void) { return [NSURL fileURLWithPath:[documents() stringByAppendingPathComponent:@"PVBusiness/drive-restored.plist"]]; }
static BOOL broughtBack(NSString *path) { @synchronized (lock()) { return path.length && [gBack containsObject:path]; } }
static void hooks(void);

static NSString *download(PVDriveWay *w) {
    say(@"Đang xem có gì trên Drive…");
    NSDictionary *there = remote(w, nil);
    if (!there) return blocked() ?: @"Không đọc được Google Drive";
    if (!there.count) return @"Trên Drive chưa có video, tệp, tin thoại nào";
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableDictionary<NSString *, id> *todo = [NSMutableDictionary dictionary];
    long long left = 0;
    for (NSString *name in there) {
        NSString *path = PVDrivePath(name, w->uid);
        long long bytes = sizeOf(there[name]);
        // What is on the phone stays as it is, whatever Drive has.
        if (!path || bytes <= 0 || bytes > kMost || [fm fileExistsAtPath:[documents() stringByAppendingPathComponent:path]]) continue;
        todo[path] = there[name]; left += bytes;
    }
    PVLog(@"drive: down there=%lu todo=%lu mb=%lld", (unsigned long)there.count, (unsigned long)todo.count, left >> 20);
    NSArray *order = [todo.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) { return [@(sizeOf(todo[a])) compare:@(sizeOf(todo[b]))]; }];
    NSUInteger got = 0, bad = 0, inRow = 0;
    NSString *why = nil;
    for (NSString *path in order) @autoreleasepool {
        if ((why = blocked())) break;
        long long bytes = sizeOf(todo[path]);
        NSNumber *room = nil;
        [[NSURL fileURLWithPath:documents()] getResourceValue:&room forKey:NSURLVolumeAvailableCapacityForImportantUsageKey error:nil];
        if (room && room.longLongValue < bytes + (500LL << 20)) { why = @"Máy sắp hết dung lượng"; break; }
        say([NSString stringWithFormat:@"Đang tải về %lu/%lu, còn %@", (unsigned long)(got + bad + 1), (unsigned long)order.count, megabytes(left)]);
        left -= bytes;
        NSURL *part = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[@"pvdrive-" stringByAppendingString:NSUUID.UUID.UUIDString]]];
        BOOL failed;
        run(w, ((id (*)(id, SEL, id, id))objc_msgSend)(w->factory, NSSelectorFromString(@"createDownloadApiWithFile:destinationFileURL:"), todo[path], part), 3600, &failed);
        NSURL *to = [NSURL fileURLWithPath:[documents() stringByAppendingPathComponent:path]];
        BOOL whole = !failed && (long long)[[fm attributesOfItemAtPath:part.path error:nil] fileSize] == bytes;
        if (whole) {
            [fm createDirectoryAtURL:to.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
            whole = [fm moveItemAtURL:part toURL:to error:nil];      // refuses when something lies there by now
        }
        [fm removeItemAtURL:part error:nil];
        if (whole) { got++; inRow = 0; @synchronized (lock()) { [gBack addObject:path]; } }
        else if ((why = blocked())) break;
        else { bad++; if (++inRow >= 3) { why = @"Tải về lỗi liên tiếp"; break; } }
    }
    if (got) {
        NSArray *all; @synchronized (lock()) { all = gBack.allObjects; }
        [fm createDirectoryAtURL:notes().URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        NSData *plist = [NSPropertyListSerialization dataWithPropertyList:all format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
        [plist writeToURL:notes() options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{ hooks(); });
    }
    PVLog(@"drive: down done got=%lu bad=%lu", (unsigned long)got, (unsigned long)bad);
    if (why) return got ? [NSString stringWithFormat:@"%@. Đã tải %lu/%lu", why, (unsigned long)got, (unsigned long)order.count] : why;
    return bad ? [NSString stringWithFormat:@"Đã tải về %lu mục, %lu mục lỗi", (unsigned long)got, (unsigned long)bad]
        : got ? [NSString stringWithFormat:@"Đã tải về %lu mục", (unsigned long)got] : @"Máy đã có đủ, không cần tải gì";
}
static NSString *wipe(PVDriveWay *w) {
    NSMutableArray *every = [NSMutableArray array];
    if (!remote(w, every)) return blocked() ?: @"Không đọc được Google Drive";
    NSUInteger gone = 0;
    NSString *why = nil;
    for (id file in every) @autoreleasepool {
        if ((why = blocked())) break;
        say([NSString stringWithFormat:@"Đang xoá %lu/%lu", (unsigned long)(gone + 1), (unsigned long)every.count]);
        BOOL failed;
        run(w, ((id (*)(id, SEL, id))objc_msgSend)(w->factory, NSSelectorFromString(@"createDeleteApiWithFile:"), file), 60, &failed);
        if (failed) { why = blocked() ?: @"Xoá bị lỗi"; break; }
        gone++;
    }
    PVLog(@"drive: wiped=%lu of=%lu", (unsigned long)gone, (unsigned long)every.count);
    if (!why) [prefs() removeObjectForKey:kLast];
    return why ? [NSString stringWithFormat:@"%@. Đã xoá %lu/%lu", why, (unsigned long)gone, (unsigned long)every.count]
        : every.count ? [NSString stringWithFormat:@"Đã xoá %lu mục trên Drive", (unsigned long)gone] : @"Trên Drive không có gì để xoá";
}
static void start(NSString *(*job)(PVDriveWay *)) {
    if (atomic_exchange(&gBusy, true)) return;
    atomic_store(&gStop, false);
    watchNetwork();
    dispatch_async(dispatch_get_main_queue(), ^{
        // Out of the app iOS leaves about half a minute; what is not done goes on next time.
        __block UIBackgroundTaskIdentifier task = [UIApplication.sharedApplication beginBackgroundTaskWithExpirationHandler:^{ atomic_store(&gStop, true); }];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            NSString *end = nil;
            @try {
                NSString *problem = nil;
                PVDriveWay *w = blocked() ? nil : way(&problem);
                end = w ? job(w) : problem ?: blocked();
            } @catch (NSException *e) { PVLog(@"drive: failed %@", e.name); end = @"Bị lỗi, gửi báo lỗi giúp iOSVN"; }
            atomic_store(&gBusy, false);
            say(end);
            dispatch_async(dispatch_get_main_queue(), ^{
                [NSNotificationCenter.defaultCenter postNotificationName:kChanged object:nil];
                if (task != UIBackgroundTaskInvalid) [UIApplication.sharedApplication endBackgroundTask:task];
            });
        });
    });
}

#pragma mark - What came back is found again

// Zalo asks its server for an old film or file and says "đã hết hạn" though it lies on the phone.
// Only for paths this feature has put there: nothing else is answered differently.
static NSString *below(NSString *path) {       // the same place, whatever the app's folder is called after a new install
    NSRange r = [path rangeOfString:@"/Documents/"];
    return r.location == NSNotFound ? nil : [path substringFromIndex:NSMaxRange(r)];
}
static NSString *filmOf(id chat) {
    Class c = NSClassFromString(@"ChatDownloadQueueManager");
    SEL sel = NSSelectorFromString(@"videoFilePath:");
    if (!yes(chat, @"isMessageVideo") || ![c respondsToSelector:sel]) return nil;
    NSString *way = below(str(((id (*)(id, SEL, id))objc_msgSend)(c, sel, chat)));
    if (!broughtBack(way)) way = below(str(ask(chat, @"_localFilePath")));
    NSString *at = broughtBack(way) ? [documents() stringByAppendingPathComponent:way] : nil;
    return at && [NSFileManager.defaultManager fileExistsAtPath:at] ? at : nil;
}
static NSString *fileOf(id chat) {
    Class c = NSClassFromString(@"ZAChatFileManager");
    SEL sel = NSSelectorFromString(@"getFilePathForChatEntity:createIfNeed:");
    if (![c respondsToSelector:sel]) return nil;
    NSString *way = below(str(((id (*)(id, SEL, id, BOOL))objc_msgSend)(c, sel, chat, NO)));
    NSString *at = broughtBack(way) ? [documents() stringByAppendingPathComponent:way] : nil;
    return at && [NSFileManager.defaultManager fileExistsAtPath:at] ? at : nil;
}
static void hook(NSString *cls, NSString *sel, const char *types, id (^make)(IMP was, SEL s)) {
    Class c = NSClassFromString(cls);
    SEL s = NSSelectorFromString(sel);
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    const char *is = m ? method_getTypeEncoding(m) : NULL;
    if (!is || strcmp(is, types)) { PVLog(@"drive: no hook"); return; }
    IMP was = method_getImplementation(m), now = imp_implementationWithBlock(make(was, s));
    if (!class_addMethod(c, s, now, types)) method_setImplementation(m, now);
}
static void hooks(void) {
    static BOOL done;
    @synchronized (lock()) { if (done || !gBack.count) return; done = YES; }
    hook(@"ZAVideoPlayingCache", @"_tryGetVideoURLForNormalVideoWithChatEntity:", "@24@0:8@16", ^id(IMP was, SEL s) { return ^id(id me, id chat) {
        id url = ((id (*)(id, SEL, id))was)(me, s, chat);
        if ([url isKindOfClass:NSURL.class] && [url isFileURL]) return url;
        NSString *at = filmOf(chat);
        return at ? [NSURL fileURLWithPath:at] : url;
    }; });
    hook(@"ChatEntity", @"isExpiredMediaUrl", "B16@0:8", ^id(IMP was, SEL s) { return ^BOOL(id me) { return ((BOOL (*)(id, SEL))was)(me, s) && !filmOf(me); }; });
    hook(@"ChatEntity", @"isExpiredFileUrl", "B16@0:8", ^id(IMP was, SEL s) { return ^BOOL(id me) { return ((BOOL (*)(id, SEL))was)(me, s) && !fileOf(me); }; });
    hook(@"ZAChatFileManager", @"hasFileOwnerWithChatEntity:", "B24@0:8@16", ^id(IMP was, SEL s) { return ^BOOL(id me, id chat) {
        if (((BOOL (*)(id, SEL, id))was)(me, s, chat)) return YES;
        static _Thread_local BOOL inside;
        if (inside || !fileOf(chat)) return NO;
        inside = YES;
        SEL add = NSSelectorFromString(@"addFileOwnerWithChatEntity:");
        BOOL ok = [me respondsToSelector:add] && ((BOOL (*)(id, SEL, id))objc_msgSend)(me, add, chat);
        inside = NO;
        return ok;
    }; });
}

#pragma mark - When it runs

// After Zalo's own backup or restore on Drive has ended, and once a day while the app is open.
static void follow(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        hook(@"CloudDBMediaSyncManager", @"zaChatMediaSyncSession:didFinishWithSuccessRate:error:", "v40@0:8@16d24@32", ^id(IMP was, SEL s) { return ^(id me, id session, double rate, id error) {
            ((void (*)(id, SEL, id, double, id))was)(me, s, session, rate, error);
            if (![prefs() boolForKey:kOn]) return;
            Class back = NSClassFromString(@"ZAChatMediaRestoreSession"), up = NSClassFromString(@"ZAChatMediaBackupSession");
            BOOL restore = back && [session isKindOfClass:back], backup = up && [session isKindOfClass:up];
            if (restore || backup) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ start(restore ? download : upload); });
        }; });
    });
}
static void daily(void) {
    static NSTimeInterval tried;
    NSTimeInterval now = NSDate.timeIntervalSinceReferenceDate;
    NSDictionary *last = [prefs() dictionaryForKey:kLast];
    NSDate *when = [last[@"when"] isKindOfClass:NSDate.class] ? last[@"when"] : nil;
    // Never of its own accord before the first time by hand: that is where it is seen how much there is.
    if (![prefs() boolForKey:kOn] || !when || -when.timeIntervalSinceNow < 86400 || now - tried < 3600) return;
    tried = now;
    watchNetwork();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        id mgr = manager();
        if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive || NSProcessInfo.processInfo.lowPowerModeEnabled || blocked() ||
            !yes(mgr, @"isAuthorized") || yes(mgr, @"isBackingUp") || yes(mgr, @"isRestoring") || ![str(ask(mgr, @"userId")) isEqual:last[@"uid"]]) return;
        start(upload);
    });
}
void PVDriveStart(void) {
    @synchronized (lock()) {
        gBack = [NSMutableSet set];
        for (id one in [NSArray arrayWithContentsOfURL:notes() error:nil]) if ([one isKindOfClass:NSString.class]) [gBack addObject:one];
    }
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *n) {
        hooks();
        if ([prefs() boolForKey:kOn]) { follow(); daily(); }
    }];
}
NSString *PVDriveSummary(void) { return atomic_load(&gBusy) ? @"Đang chạy" : [prefs() boolForKey:kOn] ? @"Bật" : @"Tắt"; }

#pragma mark - The page

@interface PVDriveCtl : PVMenuController
@end
@implementation PVDriveCtl { id _watch; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Google Drive";
    watchNetwork();
    __weak typeof(self) weak = self;
    _watch = [NSNotificationCenter.defaultCenter addObserverForName:kChanged object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *n) { [weak refresh]; }];
}
- (void)dealloc { if (_watch) [NSNotificationCenter.defaultCenter removeObserver:_watch]; }
- (NSArray<PVMenuSection *> *)sections {
    __weak typeof(self) weak = self;
    BOOL on = [prefs() boolForKey:kOn], busy = atomic_load(&gBusy), signedIn = yes(manager(), @"isAuthorized");
    NSDictionary *last = [prefs() dictionaryForKey:kLast];
    PVMenuItem *main = [PVMenuItem toggle:@"Kèm video, tệp, tin thoại" symbol:@"externaldrive.fill.badge.plus" tone:PVToneBlue
        detail:signedIn ? @"Chạy theo sao lưu Google Drive của Zalo" : @"Chưa đăng nhập Google Drive trong Zalo" isOn:^BOOL{ return [prefs() boolForKey:kOn]; } flip:^(BOOL now) {
        [prefs() setBool:now forKey:kOn];
        if (now) follow(); else atomic_store(&gStop, true);
        [weak refresh];
    }];
    PVMenuItem *mobile = [PVMenuItem toggle:@"Cho dùng mạng di động" symbol:@"antenna.radiowaves.left.and.right" tone:PVToneOrange detail:@"Tắt thì chỉ chạy bằng Wi-Fi" isOn:^BOOL{ return [prefs() boolForKey:kMobile]; } flip:^(BOOL now) { [prefs() setBool:now forKey:kMobile]; }];
    NSMutableArray *sections = [NSMutableArray arrayWithObject:[PVMenuSection title:nil style:PVMenuRows items:on ? @[ main, mobile ] : @[ main ]
        footer:signedIn ? @"Sao lưu của Zalo chỉ gửi ảnh lên Drive. Bật mục này để gửi thêm video, tệp và tin thoại đã có trong máy, dùng tài khoản Google bạn đã đăng nhập trong Zalo."
            : @"Zalỏ không có đăng nhập riêng. Mở phần sao lưu trong Cài đặt của Zalo, chọn \"Tài khoản Google Drive để sao lưu ảnh\" và đăng nhập tài khoản của bạn, rồi quay lại đây."]];
    if (!on) return sections;
    if (busy) {
        PVMenuItem *stop = [PVMenuItem row:@"Dừng" symbol:@"stop.fill" tone:PVToneRed value:nil tap:^(__unused UIView *v) { atomic_store(&gStop, true); }];
        stop.detail = gSay ?: @"Đang chạy…"; stop.leaves = NO;
        [sections addObject:[PVMenuSection title:nil style:PVMenuRows items:@[ stop ] footer:@"Để Zalỏ mở cho tới khi xong. Rời app thì phần còn lại chạy tiếp ở lần sau."]];
        return sections;
    }
    PVMenuItem *up = [PVMenuItem row:@"Gửi lên Drive ngay" symbol:@"icloud.and.arrow.up.fill" tone:PVToneGreen value:nil tap:^(__unused UIView *v) { start(upload); [weak refresh]; }];
    up.detail = gSay ?: ([last[@"when"] isKindOfClass:NSDate.class] ? [NSString stringWithFormat:@"Lần gần nhất: %@, có %@ mục", [NSDateFormatter localizedStringFromDate:last[@"when"] dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterShortStyle], last[@"count"]] : @"Bấm lần đầu tại đây, từ đó mỗi ngày tự chạy");
    PVMenuItem *down = [PVMenuItem row:@"Tải về máy này" symbol:@"icloud.and.arrow.down.fill" tone:PVToneBlue value:nil tap:^(__unused UIView *v) { start(download); [weak refresh]; }];
    down.detail = @"Chỉ tải mục máy chưa có, không ghi đè";
    PVMenuItem *wiper = [PVMenuItem row:@"Xoá phần này trên Drive" symbol:@"trash.fill" tone:PVToneRed value:nil tap:^(__unused UIView *v) { [weak askWipe]; }];
    up.leaves = down.leaves = wiper.leaves = NO;
    [sections addObject:[PVMenuSection title:nil style:PVMenuRows items:@[ up, down ] footer:@"Mỗi mục tối đa 500 MB, tính vào dung lượng Google của bạn. Video chưa mở xem lần nào thì chưa có trong máy nên không gửi được.\n\nĐổi máy: đăng nhập đúng tài khoản Zalo, khôi phục tin nhắn trước, rồi bấm Tải về máy này."]];
    [sections addObject:[PVMenuSection title:nil style:PVMenuRows items:@[ wiper ] footer:@"Xoá bản sao lưu trong Zalo không xoá phần này, phải bấm ở đây trước khi đăng xuất Google."]];
    return sections;
}
- (void)askWipe {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Xoá video, tệp, tin thoại trên Drive?" message:@"Chỉ xoá phần Zalỏ đã gửi lên cho tài khoản này. Tệp trong máy và ảnh Zalo sao lưu giữ nguyên. Không hoàn tác được." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *x) { start(wipe); [self refresh]; }]];
    [self presentViewController:a animated:YES completion:nil];
}
@end
UIViewController *PVDriveController(void) { return [PVDriveCtl new]; }
