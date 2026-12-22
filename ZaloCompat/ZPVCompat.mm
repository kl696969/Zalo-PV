// SPDX-License-Identifier: GPL-3.0-or-later
// ZaloPVCompat — gives a re-signed Zalo and its extensions one shared place
// to keep what Zalo normally keeps in its App Group and keychain group.
//
// Why Zalo needs it: Zalo messages are end-to-end encrypted, and the push for
// a new message is decrypted by Zalo's NotificationServiceExtension with keys
// the app leaves in group.vn.com.vng.zingalo and in a shared keychain group.
// A re-signed build holds neither, so the extension cannot decrypt and the
// notification is lost; the share extension fails the same way when sending a
// file into Zalo. Loaded into the app AND every extension, this points all
// group containers, group defaults suites and foreign keychain groups at the
// ones the signing certificate does grant (see Paths.mm / SecRebinds.xm),
// exactly as Facebook PV does for Facebook.
//
// Adapted from Facebook PV's FBPNotifyBridge (GPL-3.0) by iOSVN, 2026.

#import <Foundation/Foundation.h>
#import <UserNotifications/UserNotifications.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <sys/file.h>
#include <unistd.h>

#import "Header.h"
#import "PVPromo.h"
#import "PVFileKind.h"
#import "PVPushMedia.h"

#pragma mark - Shared log

static NSURL *ZCLogFile(void) {
	NSURL *group = getAppGroupPathIfExists();
	if (!group) return nil;
	return [group URLByAppendingPathComponent:@"zalopv-compat.log"];
}

void ZCLog(NSString *format, ...) {
	va_list args;
	va_start(args, format);
	NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
	va_end(args);
	NSURL *file = ZCLogFile();
	if (!file) return;
	static NSDateFormatter *df;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		df = [NSDateFormatter new];
		df.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];   // 24 hours, whatever the phone shows
		df.dateFormat = @"yyyy-MM-dd HH:mm:ss";
		df.timeZone = [NSTimeZone timeZoneWithAbbreviation:@"UTC"];
	});
	NSString *who = NSBundle.mainBundle.bundleIdentifier.pathExtension ?: @"?";
	NSString *line = [NSString stringWithFormat:@"%@ +0000 [%@] %@\n", [df stringFromDate:NSDate.date], who, message];
	@synchronized ([NSFileManager class]) {
		NSFileHandle *h = [NSFileHandle fileHandleForWritingToURL:file error:nil];
		if (!h) {
			[line writeToURL:file atomically:NO encoding:NSUTF8StringEncoding error:nil];
			return;
		}
		[h seekToEndOfFile];
		[h writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
		if (h.offsetInFile > 400000) {   // keep it small
			[h closeFile];
			NSData *all = [NSData dataWithContentsOfURL:file];
			[[all subdataWithRange:NSMakeRange(all.length - 200000, 200000)] writeToURL:file atomically:YES];
			return;
		}
		[h closeFile];
	}
}

#pragma mark - App-Group container

@interface NSFileManager (ZPVCompat)
- (NSURL *)zpv_containerURLForSecurityApplicationGroupIdentifier:(NSString *)groupIdentifier;
@end

@implementation NSFileManager (ZPVCompat)
- (NSURL *)zpv_containerURLForSecurityApplicationGroupIdentifier:(NSString *)groupIdentifier {
	if (fbpShouldLeaveAppGroupAlone(groupIdentifier)) {
		return [self zpv_containerURLForSecurityApplicationGroupIdentifier:groupIdentifier];
	}
	if (NSURL *ours = getAppGroupPathIfExists()) {
		NSURL *fake = [ours URLByAppendingPathComponent:groupIdentifier];
		prepareGroupContainer(fake);
		return fake;
	}
	// No App Group on this certificate: a private stand-in so Zalo never gets
	// nil (it shares nothing with the extensions).
	NSArray *paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
	NSString *fakePath = [[paths lastObject] stringByAppendingPathComponent:groupIdentifier];
	NSURL *fallback = [NSURL fileURLWithPath:fakePath];
	prepareGroupContainer(fallback);
	return fallback;
}
@end

#pragma mark - group-suite NSUserDefaults

@interface NSUserDefaults (ZPVCompat)
- (instancetype)initZPVWithSuiteName:(NSString *)suiteName container:(NSURL *)container;
@end

@implementation NSUserDefaults (ZPVCompat)
- (instancetype)initZPVWithSuiteName:(NSString *)suiteName container:(NSURL *)container {
	if (fbpShouldLeaveAppGroupAlone(suiteName) || ![suiteName hasPrefix:@"group"]) {
		return [self initZPVWithSuiteName:suiteName container:container];
	}
	NSURL *appGroupURL = getAppGroupPathIfExists();
	if (!appGroupURL) return [self initZPVWithSuiteName:suiteName container:container];
	NSURL *custom = [appGroupURL URLByAppendingPathComponent:suiteName];
	if (!prepareDefaultsContainer(custom)) return [self initZPVWithSuiteName:suiteName container:container];
	return [self initZPVWithSuiteName:suiteName container:custom];
}
@end

#pragma mark - Shared delivery marker & counters (NSE <-> app)

static NSURL *ZCStatusFile(void) {
	NSURL *group = getAppGroupPathIfExists();
	if (!group) return nil;
	return [group URLByAppendingPathComponent:@"zalopv-nse-status.plist"];
}

static NSString *ZCMsgIDFromRequest(UNNotificationRequest *request) {
	NSDictionary *info = request.content.userInfo;
	for (NSString *k in @[ @"msgId", @"msg_id", @"globalMsgId", @"global_msg_id", @"messageId", @"id" ]) {
		id v = info[k];
		if ([v isKindOfClass:NSString.class] && ((NSString *)v).length) return (NSString *)v;
		if ([v isKindOfClass:NSNumber.class]) return [(NSNumber *)v stringValue];
	}
	return request.identifier.length ? request.identifier : nil;
}

static BOOL ZCIsGenericText(NSString *body) { return PVIsGenericNotice(body); }

// What the app itself has already dealt with while it is kept awake in the background:
// { awake: time, done: { message id: time } }.
static NSDictionary *ZCAppNotices(void) {
	NSURL *group = getAppGroupPathIfExists();
	NSDictionary *d = group ? [NSDictionary dictionaryWithContentsOfURL:[group URLByAppendingPathComponent:@"zalopv-shown.plist"]] : nil;
	return [d isKindOfClass:NSDictionary.class] ? d : @{};
}
static BOOL ZCAppAwake(void) {
	double age = NSDate.date.timeIntervalSince1970 - [ZCAppNotices()[@"awake"] doubleValue];
	return age >= -2 && age < 12;
}
static BOOL ZCAppDealtWith(long long gid) {
	NSDictionary *done = ZCAppNotices()[@"done"];
	return [done isKindOfClass:NSDictionary.class] && done[[NSString stringWithFormat:@"%lld", gid]] != nil;
}

// Switches set in the app ("Tiện ích thêm"); all off when the file is missing.
static NSDictionary *ZCOptions(void) {
	NSURL *group = getAppGroupPathIfExists();
	if (!group) return @{};
	return [NSDictionary dictionaryWithContentsOfURL:[group URLByAppendingPathComponent:@"zalopv-opts.plist"]] ?: @{};
}

static NSDictionary *ZCUpdateStatus(void (^mutate)(NSMutableDictionary *d)) {
	NSURL *file = ZCStatusFile();
	if (!file) return nil;
	@synchronized ([NSFileManager class]) {
		// The app and the extension are separate processes: lock across both.
		int lock = open([file.path stringByAppendingString:@".lock"].fileSystemRepresentation, O_CREAT | O_RDWR, 0644);
		if (lock >= 0) flock(lock, LOCK_EX);
		NSMutableDictionary *d = [[NSDictionary dictionaryWithContentsOfURL:file] mutableCopy] ?: [NSMutableDictionary dictionary];
		if (mutate) mutate(d);
		d[@"lastGroup"] = file.URLByDeletingLastPathComponent.lastPathComponent ?: @"?";
		NSData *data = [NSPropertyListSerialization dataWithPropertyList:d format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
		if (data) {
			[data writeToURL:file options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil];
		}
		if (lock >= 0) { flock(lock, LOCK_UN); close(lock); }
		return [d copy];
	}
}

// Kept only while "Giữ chữ tin khi app đang đóng" is on, for 48 hours.
static void ZCRecordPush(long long gid, NSString *name, NSString *text, BOOL generic, BOOL keep) {
	ZCUpdateStatus(^(NSMutableDictionary *d) {
		if (!keep) { [d removeObjectForKey:@"recent"]; return; }
		NSTimeInterval now = NSDate.date.timeIntervalSince1970;
		NSMutableDictionary *recent = [d[@"recent"] isKindOfClass:NSDictionary.class]
		    ? [d[@"recent"] mutableCopy] : [NSMutableDictionary dictionary];
		NSTimeInterval cutoff = now - 48.0 * 3600.0;
		for (NSString *k in recent.allKeys) {
			NSDictionary *entry = recent[k];
			if (![entry isKindOfClass:NSDictionary.class] || [entry[@"ts"] doubleValue] < cutoff) [recent removeObjectForKey:k];
		}
		if (recent.count >= 200) {
			NSArray *sorted = [recent keysSortedByValueUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
				return [a[@"ts"] compare:b[@"ts"]];
			}];
			for (NSUInteger i = 0; i + 199 < sorted.count; i++) [recent removeObjectForKey:sorted[i]];
		}
		if (gid > 0 && text.length && !generic) {
			recent[[NSString stringWithFormat:@"p%lld", gid]] = @{ @"gid": @(gid), @"name": name ?: @"",
			    @"text": text.length > 500 ? [text substringToIndex:500] : text, @"ts": @(now) };
			d[@"savedWithText"] = @([d[@"savedWithText"] unsignedLongValue] + 1);
		}
		d[@"recent"] = recent;
	});
}

// Apple grants some apps the right to drop a push. A re-signed build keeps it
// only if the certificate carries it, so ask the running process.
static BOOL ZCCanFilter(void) {
	static BOOL can;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		typedef CFTypeRef (*CreateTask)(CFAllocatorRef);
		typedef CFTypeRef (*CopyValue)(CFTypeRef, CFStringRef, CFErrorRef *);
		CreateTask create = (CreateTask)dlsym(RTLD_DEFAULT, "SecTaskCreateFromSelf");
		CopyValue copy = (CopyValue)dlsym(RTLD_DEFAULT, "SecTaskCopyValueForEntitlement");
		if (!create || !copy) return;
		CFTypeRef task = create(kCFAllocatorDefault);
		if (!task) return;
		CFTypeRef value = copy(task, CFSTR("com.apple.developer.usernotifications.filtering"), NULL);
		can = value && CFGetTypeID(value) == CFBooleanGetTypeID() && CFBooleanGetValue((CFBooleanRef)value);
		if (value) CFRelease(value);
		CFRelease(task);
	});
	return can;
}

// Without that right: take the silenced promotion back out of Notification
// Center once it has landed, along with any older ones still there.
static void ZCRemoveAfterDelivery(NSString *identifier) {
	[NSProcessInfo.processInfo performExpiringActivityWithReason:@"zpv-promo" usingBlock:^(BOOL expired) {
		if (expired) return;
		UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
		static const useconds_t waits[] = { 300000, 700000, 1500000 };
		for (size_t i = 0; i < 3; i++) {
			usleep(waits[i]);
			if (identifier.length) [center removeDeliveredNotificationsWithIdentifiers:@[ identifier ]];
		}
		dispatch_semaphore_t done = dispatch_semaphore_create(0);
		[center getDeliveredNotificationsWithCompletionHandler:^(NSArray<UNNotification *> *list) {
			NSMutableArray *old = [NSMutableArray array];
			for (UNNotification *n in list)
				if (PVIsPromoTitle(n.request.content.title)) [old addObject:n.request.identifier];
			if (old.count) [center removeDeliveredNotificationsWithIdentifiers:old];
			dispatch_semaphore_signal(done);
		}];
		dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
	}];
}

// The global id of the message Zalo's extension just parsed, 0 if unknown.
static long long ZCGlobalID(id service) {
	@try {
		id v = [[service valueForKey:@"payload"] valueForKey:@"globalID"];
		long long gid = [v respondsToSelector:@selector(longLongValue)] ? [v longLongValue] : 0;
		return gid > 0 ? gid : PVPushNumber([[service valueForKey:@"payload"] valueForKey:@"dataInfo"], @[ @"msgId", @"globalMsgId" ], 0);
	} @catch (NSException *e) {
		return 0;
	}
}

#pragma mark - The words Zalo had ready

// Zalo's extension opens the message first and only then decides whether to show it. When
// it decides not to (most often: the app already has this message over its own connection)
// it hands back an empty notice. Its App Store build may drop such a push; a re-signed one
// may not, and iOS then shows the wordless "Bạn có thông báo mới". The opened words are
// still in the extension at that moment, so they are used instead.
enum {
	// Zalo's number for this one is 0: "the messages were read on the computer, take their
	// notices away". It comes as a push of its own, has nothing in it to show, and was the
	// wordless "Bạn có thông báo mới" most often seen.
	ZCReadOnPC = 1,
	ZCSilent = 2,       // a push meant for the app alone, no reason given
	ZCFault = 100,      // + Zalo's number: 2 another account, 3 no session, 4 not readable
	ZCAlbumSame = 20001, ZCGotAlready = 20002, ZCReadAlready = 20003, ZCMuted = 20004,
	ZCLessNoise = 20005, ZCTakenBack = 20006, ZCOpenedAlready = 20010,
};
static char kZCHeld;   // on the service object: @(why), 0 without a reason

static BOOL ZCHeldOnPurpose(long why) {
	return why == ZCReadOnPC || why == ZCAlbumSame || why == ZCReadAlready || why == ZCMuted || why == ZCLessNoise || why == ZCTakenBack;
}
// "Trò chuyện ẩn": Zalo marks such a notice with a category of its own.
static BOOL ZCHiddenChat(id service) {
	@try {
		UNNotificationContent *c = [service valueForKey:@"bestAttemptContent"];
		return [c isKindOfClass:UNNotificationContent.class] && [c.categoryIdentifier isEqualToString:@"cate.no.action"];
	} @catch (NSException *e) { return NO; }
}
// The opened content, nil when it says no more than Apple's text or belongs to a hidden chat.
static UNNotificationContent *ZCReadyWords(id service, UNNotificationContent *incoming) {
	@try {
		UNNotificationContent *c = [service valueForKey:@"bestAttemptContent"];
		if (![c isKindOfClass:UNNotificationContent.class]) return nil;
		if ([c.categoryIdentifier isEqualToString:@"cate.no.action"]) return nil;
		// Never opened: this is still Apple's text, whatever it says.
		if ([c.body ?: @"" isEqualToString:incoming.body ?: @""] && [c.title ?: @"" isEqualToString:incoming.title ?: @""]) return nil;
		if (c.body.length && !PVIsGenericNotice(c.body)) return [c copy];
		// "Lan: Bạn có tin nhắn mới" still says who wrote.
		if (c.body.length && c.title.length && ![c.title isEqualToString:incoming.title ?: @""]) return [c copy];
	} @catch (NSException *e) {}
	return nil;
}

#pragma mark - The file behind a photo, video or voice

// With Zalo closed only this extension sees a message arrive. When the sender takes it back
// before Zalo is opened, the photo is gone, so it is fetched here, while the push is shown,
// and left in the shared folder for Chống thu hồi.
static NSURL *ZCMediaFolder(void) {
	NSURL *group = getAppGroupPathIfExists();
	if (!group) return nil;
	NSURL *dir = [group URLByAppendingPathComponent:@"zalopv-media" isDirectory:YES];
	[NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES
	    attributes:@{ NSFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication } error:nil];
	return dir;
}
static void ZCTidyMedia(NSURL *dir) {   // 48 hours, 100 MB
	NSMutableArray *all = [NSMutableArray array];
	unsigned long long sum = 0;
	for (NSURL *u in [NSFileManager.defaultManager contentsOfDirectoryAtURL:dir includingPropertiesForKeys:@[ NSURLContentModificationDateKey, NSURLFileSizeKey ] options:0 error:nil]) {
		NSDate *at = nil; NSNumber *n = nil;
		[u getResourceValue:&at forKey:NSURLContentModificationDateKey error:nil];
		[u getResourceValue:&n forKey:NSURLFileSizeKey error:nil];
		if (-at.timeIntervalSinceNow > 48 * 3600) { [NSFileManager.defaultManager removeItemAtURL:u error:nil]; continue; }
		[all addObject:@[ at ?: NSDate.distantPast, u, n ?: @0 ]]; sum += n.unsignedLongLongValue;
	}
	[all sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) { return [a[0] compare:b[0]]; }];
	for (NSArray *one in all) {
		if (sum <= 100ull << 20) break;
		if ([NSFileManager.defaultManager removeItemAtURL:one[1] error:nil]) sum -= MIN(sum, [one[2] unsignedLongLongValue]);
	}
}
static void ZCFetch(NSURLSession *session, NSArray<NSDictionary *> *from, NSUInteger i, long long gid, NSString *kind, void (^done)(BOOL ok)) {
	NSURL *url = i < MIN(from.count, 4u) ? [NSURL URLWithString:from[i][@"url"]] : nil;
	if (i >= MIN(from.count, 4u)) { done(NO); return; }
	void (^next)(void) = ^{ ZCFetch(session, from, i + 1, gid, kind, done); };
	if (!url.host.length) { next(); return; }
	[[session downloadTaskWithURL:url completionHandler:^(NSURL *at, NSURLResponse *answer, NSError *error) {
		NSInteger code = [answer isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)answer).statusCode : 200;
		NSString *is = at && !error && code / 100 == 2 ? PVKindOfFile(at.path) : nil;
		NSURL *dir = is ? ZCMediaFolder() : nil;
		NSURL *to = [dir URLByAppendingPathComponent:[NSString stringWithFormat:@"%lld.%@", gid, is]];
		[NSFileManager.defaultManager removeItemAtURL:to error:nil];
		if (!dir || ![NSFileManager.defaultManager moveItemAtURL:at toURL:to error:nil]) { next(); return; }
		BOOL film = [@[ @"mp4", @"mov" ] containsObject:is], sound = [@[ @"amr", @"aac", @"m4a", @"mp3", @"caf", @"wav" ] containsObject:is];
		// A push for a video may only carry its cover picture.
		NSString *real = film ? ([kind isEqualToString:@"voice"] ? @"voice" : [kind isEqualToString:@"gif"] ? @"gif" : @"video") : sound ? @"voice" : [kind isEqualToString:@"gif"] ? @"gif" : @"photo";
		ZCUpdateStatus(^(NSMutableDictionary *d) {
			NSMutableDictionary *recent = [d[@"recent"] isKindOfClass:NSDictionary.class] ? [d[@"recent"] mutableCopy] : [NSMutableDictionary dictionary];
			NSString *k = [NSString stringWithFormat:@"p%lld", gid];
			NSMutableDictionary *entry = [recent[k] mutableCopy];
			if (!entry) return;
			entry[@"file"] = to.lastPathComponent; entry[@"kind"] = real;
			entry[@"url"] = from[i][@"url"];
			if (![real isEqualToString:kind]) entry[@"cover"] = @YES;
			recent[k] = entry; d[@"recent"] = recent;
			d[@"nseMedia"] = @([d[@"nseMedia"] unsignedLongValue] + 1);
		});
		ZCTidyMedia(dir);
		done(YES);
	}] resume];
}
// done is called once: when the file is there, when there is none to be had, or never later than the session allows.
static void ZCKeepMedia(id service, NSString *body, long long gid, NSDictionary *opts, void (^done)(BOOL ok)) {
	NSString *kind = PVPushKind(body);
	NSInteger mode = [opts[@"mediaMode"] integerValue];   // PVKeepMode: 0 by itself, 1 Wi-Fi only, 2 not in advance
	if (!kind || gid <= 0 || ![opts[@"keepText"] boolValue] || mode == 2 || !ZCMediaFolder()) { done(NO); return; }
	NSArray *from = nil;
	@try {
		id payload = [service valueForKey:@"payload"];
		NSMutableArray *parts = [NSMutableArray array];
		for (NSString *k in @[ @"dataInfo", @"contentInfo", @"apsInfo" ]) { id v = [payload valueForKey:k]; if (v) [parts addObject:v]; }
		from = PVPushMedia(parts);
	} @catch (NSException *e) {}
	// Which fields such a push has: names only, for the log.
	NSMutableSet *names = [NSMutableSet set];
	for (NSDictionary *one in from) if ([one[@"key"] length] < 30) [names addObject:one[@"key"]];
	ZCUpdateStatus(^(NSMutableDictionary *d) {
		d[@"nseMediaSeen"] = @([d[@"nseMediaSeen"] unsignedLongValue] + 1);
		NSMutableSet *all = [NSMutableSet setWithArray:[d[@"mediaKeys"] isKindOfClass:NSArray.class] ? d[@"mediaKeys"] : @[]];
		for (NSString *n in names) [all addObject:[NSString stringWithFormat:@"%@:%@", kind, n]];
		if (all.count <= 40) d[@"mediaKeys"] = [all.allObjects sortedArrayUsingSelector:@selector(compare:)];
	});
	if (!from.count) { done(NO); return; }
	NSURLSessionConfiguration *c = NSURLSessionConfiguration.ephemeralSessionConfiguration;
	c.timeoutIntervalForRequest = 8; c.timeoutIntervalForResource = 20;
	c.URLCache = nil;   // the extension has little memory
	if (mode == 1 || [kind isEqualToString:@"video"]) c.allowsExpensiveNetworkAccess = NO;
	NSURLSession *session = [NSURLSession sessionWithConfiguration:c];
	ZCFetch(session, from, 0, gid, kind, ^(BOOL ok) { [session finishTasksAndInvalidate]; done(ok); });
}

#pragma mark - Never lose a notification

// If Zalo's extension still cannot read a message, it may hand back empty
// content, which iOS then shows as nothing at all. Keep what Apple delivered
// (Zalo's server-side text, e.g. "Bạn có tin nhắn mới") rather than silence.
@interface ZPVNotificationService : NSObject
- (void)zpv_didReceiveNotificationRequest:(UNNotificationRequest *)request
                       withContentHandler:(void (^)(UNNotificationContent *))handler;
- (void)zpv_serviceExtensionTimeWillExpire;
- (void)zpv_suppressNotificationWithError:(NSError *)why;
@end

@implementation ZPVNotificationService
- (void)zpv_didReceiveNotificationRequest:(UNNotificationRequest *)request
                       withContentHandler:(void (^)(UNNotificationContent *))handler {
	UNNotificationContent *incoming = request.content;
	NSDate *start = NSDate.date;
	NSString *msgId = ZCMsgIDFromRequest(request);
	BOOL inHasText = incoming.title.length || incoming.body.length;
	ZCUpdateStatus(^(NSMutableDictionary *d) {
		d[@"nseReceived"] = @([d[@"nseReceived"] unsignedLongValue] + 1);
		d[@"nseReceivedAt"] = @(start.timeIntervalSince1970);
		if (msgId.length) d[@"nseWithId"] = @([d[@"nseWithId"] unsignedLongValue] + 1);
		if (inHasText) d[@"nseWithText"] = @([d[@"nseWithText"] unsignedLongValue] + 1);
	});
	ZCLog(@"push in: id=%@ title=%lu body=%lu keys=%lu", msgId ? @"yes" : @"no",
	      (unsigned long)incoming.title.length, (unsigned long)incoming.body.length,
	      (unsigned long)incoming.userInfo.count);
	NSDictionary *opts = ZCOptions();
	if ([opts[@"diag"] boolValue]) {
		NSArray *names = [incoming.userInfo.allKeys filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id k, NSDictionary *b) {
			return [k isKindOfClass:NSString.class] && ((NSString *)k).length < 40;
		}]];
		ZCUpdateStatus(^(NSMutableDictionary *d) {
			NSMutableSet *all = [NSMutableSet setWithArray:[d[@"infoKeys"] isKindOfClass:NSArray.class] ? d[@"infoKeys"] : @[]];
			[all addObjectsFromArray:names];
			if (all.count <= 60) d[@"infoKeys"] = [all.allObjects sortedArrayUsingSelector:@selector(compare:)];
		});
	}
	id service = self;
	objc_setAssociatedObject(service, &kZCHeld, nil, OBJC_ASSOCIATION_RETAIN);
	// Zalo may answer from one thread while the time-out fires on another:
	// only the first answer is passed on.
	NSObject *once = [NSObject new];
	__block BOOL done = NO;
	[self zpv_didReceiveNotificationRequest:request withContentHandler:^(UNNotificationContent *out) {
		@synchronized (once) {
			if (done) return;
			done = YES;
		}
		BOOL empty = !out.title.length && !out.body.length;
		BOOL hadText = incoming.title.length || incoming.body.length;
		BOOL changed = ![out.body isEqualToString:incoming.body ?: @""] || ![out.title isEqualToString:incoming.title ?: @""];
		NSNumber *held = objc_getAssociatedObject(service, &kZCHeld);
		long why = held.longValue;
		UNNotificationContent *words = empty && hadText ? ZCReadyWords(service, incoming) : nil;
		UNNotificationContent *finalOut = (empty && hadText) ? (words ?: incoming) : out;
		// muted, already read, taken back; and what never had anything to show
		BOOL onPurpose = empty && held && (ZCHeldOnPurpose(why) || (why == ZCSilent && !words));
		BOOL generic = ZCIsGenericText(finalOut.body) || (empty && hadText && !words && !incoming.title.length);
		ZCUpdateStatus(^(NSMutableDictionary *d) {
			d[@"nseCallbacks"] = @([d[@"nseCallbacks"] unsignedLongValue] + 1);
			if (words) d[@"nseWords"] = @([d[@"nseWords"] unsignedLongValue] + 1);
			if (held) {
				NSMutableDictionary *whys = [d[@"nseHeld"] isKindOfClass:NSDictionary.class] ? [d[@"nseHeld"] mutableCopy] : [NSMutableDictionary dictionary];
				NSString *k = [NSString stringWithFormat:@"%ld", why];
				if (whys[k] || whys.count < 20) whys[k] = @([whys[k] unsignedLongValue] + 1);
				d[@"nseHeld"] = whys;
			}
			// The text that stands for "locked": the same one again and again, with no title.
			if (hadText && !incoming.title.length && incoming.body.length < 60) {
				if ([d[@"stubText"] isEqual:incoming.body]) d[@"stubCount"] = @([d[@"stubCount"] unsignedLongValue] + 1);
				else if ([d[@"stubCount"] unsignedLongValue] < 3) { d[@"stubText"] = incoming.body; d[@"stubCount"] = @1; }
			}
			if (empty && hadText) d[@"nseEmptyFallback"] = @([d[@"nseEmptyFallback"] unsignedLongValue] + 1);
			if (changed && !empty) d[@"nseRewritten"] = @([d[@"nseRewritten"] unsignedLongValue] + 1);
		});
		long long gid = ZCGlobalID(service);
		ZCRecordPush(gid, finalOut.title, finalOut.body, generic || (held && why == ZCTakenBack), [opts[@"keepText"] boolValue]);
		void (^deliver)(BOOL) = ^(BOOL merged) {
		// One that goes away again carries no words: the app must not take it for the notice to keep.
		UNNotificationContent *give = (merged || onPurpose || ([opts[@"quietHidden"] boolValue] && ZCHiddenChat(service))) && hadText ? incoming : finalOut;
		// Promotions: dropped when iOS lets this build do that, otherwise
		// delivered silently and removed right after.
		// The same goes for a notice without words about a message the app has shown.
		BOOL hiddenChat = [opts[@"quietHidden"] boolValue] && ZCHiddenChat(service);
		BOOL quiet = merged || onPurpose || hiddenChat || ([opts[@"quietPromo"] boolValue] && PVIsPromoTitle(give.title));
		BOOL drop = quiet && ZCCanFilter();
		NSURL *group = getAppGroupPathIfExists();
		if ((generic || words) && gid > 0 && !quiet) {   // so the app can still pair the two later
			UNMutableNotificationContent *marked = [give mutableCopy];
			NSMutableDictionary *info = [marked.userInfo mutableCopy] ?: [NSMutableDictionary dictionary];
			info[@"pvgid"] = [NSString stringWithFormat:@"%lld", gid];
			marked.userInfo = info;
			give = marked;
		}
		BOOL ownSound = !quiet && [opts[@"msgSound"] boolValue] && give.sound && gid > 0 &&
		    [NSFileManager.defaultManager fileExistsAtPath:[group URLByAppendingPathComponent:@"Library/Sounds/zpv-msg.caf"].path];
		if (drop) {
			give = [UNNotificationContent new];
		} else if (quiet || ownSound) {
			UNMutableNotificationContent *copy = [give mutableCopy];
			if (quiet) {
				copy.sound = nil;
				copy.badge = nil;
				NSMutableDictionary *info = [copy.userInfo mutableCopy] ?: [NSMutableDictionary dictionary];
				info[@"pvquiet"] = @1;
				copy.userInfo = info;
				if (@available(iOS 15.0, *)) copy.interruptionLevel = UNNotificationInterruptionLevelPassive;
			} else {
				copy.sound = [UNNotificationSound soundNamed:@"zpv-msg.caf"];
			}
			give = copy;
		}
		ZCUpdateStatus(^(NSMutableDictionary *d) {
			if (gid > 0) d[@"nseGid"] = @([d[@"nseGid"] unsignedLongValue] + 1);
			if (merged) d[@"nseMerged"] = @([d[@"nseMerged"] unsignedLongValue] + 1);
			if (generic) d[@"nseGeneric"] = @([d[@"nseGeneric"] unsignedLongValue] + 1);
			d[@"nseCanFilter"] = @(ZCCanFilter());
			if (drop) d[@"nseDropped"] = @([d[@"nseDropped"] unsignedLongValue] + 1);
			else if (quiet) d[@"nseQuieted"] = @([d[@"nseQuieted"] unsignedLongValue] + 1);
		});
		ZCLog(@"push out after %.1fs: %@ generic=%d", -start.timeIntervalSinceNow,
		      empty ? (hadText ? (words ? @"EMPTY -> words Zalo had ready" : @"EMPTY -> keeping Apple's text") : @"empty (silent push)")
		            : (changed ? @"decrypted / rewritten by Zalo" : @"unchanged"),
		      generic);
		ZCLog(@"push held: why=%ld words=%d gid=%d", held ? why : -1L, words != nil, gid > 0);
		void (^hand)(void) = ^{
			if (quiet && !drop) ZCRemoveAfterDelivery(request.identifier);
			if (handler) handler(give);
		};
		if (quiet || merged || (held && why == ZCGotAlready)) { hand(); return; }   // nothing to keep, or the app has it
		// The notice waits a little for its file, since iOS may stop the extension once it is
		// shown; a longer download goes on beside it as long as iOS allows.
		dispatch_semaphore_t kept = dispatch_semaphore_create(0);
		ZCKeepMedia(service, finalOut.body, gid, opts, ^(BOOL ok) { dispatch_semaphore_signal(kept); });
		dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
			BOOL late = dispatch_semaphore_wait(kept, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)) != 0;
			if (late) [NSProcessInfo.processInfo performExpiringActivityWithReason:@"zpv-media" usingBlock:^(BOOL expired) {
				if (!expired) dispatch_semaphore_wait(kept, dispatch_time(DISPATCH_TIME_NOW, 16 * NSEC_PER_SEC));
			}];
			hand();
		});
		};
		// Zalo is kept awake and fetches the message over its own connection: give it a
		// moment to show the real words, then this one is not needed.
		if (!onPurpose && (generic || words) && gid > 0 && -start.timeIntervalSinceNow < 15 && ZCAppAwake()) {
			int turns = generic ? 14 : 6;   // with the words in hand, wait only a second and a half
			dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
				BOOL dealt = NO;
				for (int i = 0; i < turns && !(dealt = ZCAppDealtWith(gid)); i++) usleep(250000);
				deliver(dealt);
			});
			return;
		}
		deliver(NO);
	}];
}
- (void)zpv_serviceExtensionTimeWillExpire {
	ZCUpdateStatus(^(NSMutableDictionary *d) {
		d[@"nseTimeouts"] = @([d[@"nseTimeouts"] unsignedLongValue] + 1);
	});
	ZCLog(@"push: Zalo's extension ran out of time");
	[self zpv_serviceExtensionTimeWillExpire];
}
- (void)zpv_suppressNotificationWithError:(NSError *)why {
	BOOL chat = [why isKindOfClass:NSError.class] && [why.domain isEqualToString:@"me.zalo.suppress.notifications"];
	long number = chat ? ((long)why.code ?: (long)ZCReadOnPC) : [why isKindOfClass:NSError.class] ? ZCFault + (long)why.code : (long)ZCSilent;
	objc_setAssociatedObject(self, &kZCHeld, @(number), OBJC_ASSOCIATION_RETAIN);
	[self zpv_suppressNotificationWithError:why];
}
@end

extern "C++" void ZPVInstallCloudProtection(void);

#pragma mark - Install

static BOOL zpvExchange(Class cls, SEL original, SEL replacement) {
	if (!cls) return NO;
	Method a = class_getInstanceMethod(cls, original), b = class_getInstanceMethod(cls, replacement);
	if (!a || !b) return NO;
	method_exchangeImplementations(a, b);
	return YES;
}

static void zpvGraft(Class target, Class donorClass, SEL original, SEL replacement) {
	Method donor = class_getInstanceMethod(donorClass, replacement);
	if (!target || !donor || !class_getInstanceMethod(target, original)) return;
	class_addMethod(target, replacement, method_getImplementation(donor), method_getTypeEncoding(donor));
	zpvExchange(target, original, replacement);
}

__attribute__((constructor)) static void ZPVCompatInit(void) {
	@autoreleasepool {
		if (!fbpClaimProcessOnce("ZPVCompatInstalled")) return;

		BOOL container = zpvExchange(NSFileManager.class,
		                             @selector(containerURLForSecurityApplicationGroupIdentifier:),
		                             @selector(zpv_containerURLForSecurityApplicationGroupIdentifier:));
		BOOL suite = zpvExchange(NSUserDefaults.class, @selector(_initWithSuiteName:container:),
		                         @selector(initZPVWithSuiteName:container:));

		NSDictionary *ext = NSBundle.mainBundle.infoDictionary[@"NSExtension"];
		NSString *point = [ext isKindOfClass:NSDictionary.class] ? ext[@"NSExtensionPointIdentifier"] : nil;
		if ([point isEqualToString:@"com.apple.usernotifications.service"]) {
			NSString *principal = ext[@"NSExtensionPrincipalClass"];
			Class service = principal.length ? NSClassFromString(principal) : Nil;
			zpvGraft(service, ZPVNotificationService.class, @selector(didReceiveNotificationRequest:withContentHandler:),
			         @selector(zpv_didReceiveNotificationRequest:withContentHandler:));
			zpvGraft(service, ZPVNotificationService.class, @selector(serviceExtensionTimeWillExpire),
			         @selector(zpv_serviceExtensionTimeWillExpire));
			zpvGraft(service, ZPVNotificationService.class, NSSelectorFromString(@"_suppressNotificationWithError:"),
			         @selector(zpv_suppressNotificationWithError:));
		}

		NSURL *group = getAppGroupPathIfExists();
		BOOL isNSE = [point isEqualToString:@"com.apple.usernotifications.service"];
		NSDictionary *status = ZCUpdateStatus(^(NSMutableDictionary *d) {
			NSTimeInterval now = NSDate.date.timeIntervalSince1970;
			if (isNSE) {
				d[@"nseLoaded"] = @([d[@"nseLoaded"] unsignedLongValue] + 1);
				d[@"nseLoadedAt"] = @(now);
				d[@"nseBuild"] = @"3.35.48";
			} else if (!fbpIsAppExtensionProcess()) {
				d[@"appLaunchedAt"] = @(now);
			}
		});
		ZCLog(@"loaded: original-entitlements=%d appgroup=%@ keychain=%@ container=%d suite=%d grp=%@ nseLoaded=%lu nseRecv=%lu nseCb=%lu saved=%lu",
		      fbpProcessHasOriginalEntitlements(), group ? @"yes" : @"NONE", fbpResolvedAccessGroup() ? @"yes" : @"?",
		      container, suite, group.lastPathComponent ?: @"-",
		      [status[@"nseLoaded"] unsignedLongValue],
		      [status[@"nseReceived"] unsignedLongValue],
		      [status[@"nseCallbacks"] unsignedLongValue],
		      [status[@"savedWithText"] unsignedLongValue]);
		ZPVInstallCloudProtection();
		if (!group) NSLog(@"[Zalo PV] this certificate grants no App Group: extensions cannot share Zalo's data");
	}
}
