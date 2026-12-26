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

#include <atomic>
#include <signal.h>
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

#pragma mark - How far the extension came

// The line "loaded" needs the shared folder. When the extension is started and stops before
// it has one, nothing told of it. One letter for each step goes to its own folder instead,
// and the next start writes down the last ones: b began, g shared folder found, n not found,
// r a push came in, o it was handed back, e an error Zalo did not catch, s stopped by a
// signal, x closed by itself after the start from the app.
static int gSteps = -1;
static char gLast;
static NSString *gBefore;
static long gBeforeAge;
static void ZCStep(char c) {
	if (gSteps < 0 || (c == gLast && c != 'b')) return;
	gLast = c;
	write(gSteps, &c, 1);
}
static void ZCSignal(int number) {   // only what may be done in a signal: one write
	char c = 's';
	if (gSteps >= 0) write(gSteps, &c, 1);
	signal(number, SIG_DFL);
	raise(number);
}
static NSUncaughtExceptionHandler *gNextHandler;
static void ZCUncaught(NSException *e) {
	ZCStep('e');
	if (gNextHandler) gNextHandler(e);
}
__attribute__((constructor(102))) static void ZCBegan(void) {
	@autoreleasepool {
		if (![NSBundle.mainBundle.bundlePath.lastPathComponent isEqualToString:@"NotificationServiceExtension.appex"]) return;
		NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches"];
		[NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
		NSString *path = [dir stringByAppendingPathComponent:@"zpv-steps"];
		NSString *all = [NSString stringWithContentsOfFile:path encoding:NSASCIIStringEncoding error:nil];
		gBefore = all.length > 12 ? [all substringFromIndex:all.length - 12] : all;
		NSDate *at = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil].fileModificationDate;
		gBeforeAge = at ? (long)MIN(999999, MAX(0, -at.timeIntervalSinceNow)) : -1;
		gSteps = open(path.fileSystemRepresentation, O_CREAT | O_WRONLY | O_TRUNC | O_APPEND, 0644);
		ZCStep('b');
		gNextHandler = NSGetUncaughtExceptionHandler();
		NSSetUncaughtExceptionHandler(ZCUncaught);
		static const int numbers[] = { SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP };
		for (int number : numbers) signal(number, ZCSignal);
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
static BOOL ZCAppInFront(void) {   // open on the screen, by its own word of the last half hour
	double at = [ZCAppNotices()[@"front"] doubleValue], age = NSDate.date.timeIntervalSince1970 - at;
	return at > 0 && age >= -2 && age < 1800;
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

// An Official Account the owner has put away, or an advertisement of one the app knows.
// The name is all there is to tell it by: it has to be the very same.
static BOOL ZCOfficialAd(NSDictionary *opts, UNNotificationContent *c) {
	NSString *title = [c.title stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
	if (!title.length) return NO;
	NSArray *blocked = opts[@"oaBlocked"], *names = opts[@"oaNames"];
	if ([blocked isKindOfClass:NSArray.class] && [blocked containsObject:title]) return YES;
	return [opts[@"oaAds"] boolValue] && [names isKindOfClass:NSArray.class] && [names containsObject:title] && PVIsAdText(c.body);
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

#pragma mark - One message, one notice

static NSString *ZCPlain(NSString *s) {
	NSString *t = [[s ?: @"" componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\u200b\u200c\u200d\u2060\ufeff"]] componentsJoinedByString:@""];
	return [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}
static NSString *ZCNoticeKey(long long gid, UNNotificationContent *c) {   // the number and a sum of the words, not the words
	unsigned long long sum = 1469598103934665603ull;
	const char *p = [NSString stringWithFormat:@"%@|%@", ZCPlain(c.title), ZCPlain(c.body)].UTF8String;
	for (; p && *p; p++) sum = (sum ^ (unsigned char)*p) * 1099511628211ull;
	return [NSString stringWithFormat:@"%lld-%llx", gid, sum];
}
// YES for the first push with these words about this message in ten minutes. Two pushes can
// be handled at the same moment, before Zalo has noted the first one.
static BOOL ZCFirstNotice(long long gid, UNNotificationContent *c) {
	if (gid <= 0) return YES;
	NSString *key = ZCNoticeKey(gid, c);
	__block BOOL first = YES;
	ZCUpdateStatus(^(NSMutableDictionary *d) {
		double now = NSDate.date.timeIntervalSince1970;
		NSMutableDictionary *up = [d[@"up"] isKindOfClass:NSDictionary.class] ? [d[@"up"] mutableCopy] : [NSMutableDictionary dictionary];
		for (NSString *k in up.allKeys) if (now - [up[k] doubleValue] > 600) [up removeObjectForKey:k];
		first = up[key] == nil;
		if (first && up.count < 300) up[key] = @(now);
		d[@"up"] = up;
	});
	return first;
}
// The same words from the same sender already stand in Notification Center.
static BOOL ZCStandsAlready(NSString *identifier, UNNotificationContent *c) {
	NSString *title = ZCPlain(c.title), *body = ZCPlain(c.body);
	if (!body.length) return NO;
	__block BOOL there = NO;
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	[UNUserNotificationCenter.currentNotificationCenter getDeliveredNotificationsWithCompletionHandler:^(NSArray<UNNotification *> *list) {
		for (UNNotification *n in list) {
			if ([n.request.identifier isEqualToString:identifier] || -n.date.timeIntervalSinceNow > 180) continue;
			NSString *t = ZCPlain(n.request.content.title), *b = ZCPlain(n.request.content.body);
			if ([b isEqualToString:body] && (!title.length || !t.length || [t containsString:title] || [title containsString:t])) { there = YES; break; }
		}
		dispatch_semaphore_signal(done);
	}];
	dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC));
	return there;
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
		NSString *real = [kind isEqualToString:@"sticker"] ? kind : film ? ([kind isEqualToString:@"voice"] ? @"voice" : [kind isEqualToString:@"gif"] ? @"gif" : @"video") : sound ? @"voice" : [kind isEqualToString:@"gif"] ? @"gif" : @"photo";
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
	id payload = nil; NSDictionary *info = nil;
	@try { payload = [service valueForKey:@"payload"]; info = [payload valueForKey:@"dataInfo"]; } @catch (NSException *e) {}
	NSDictionary *message = [info isKindOfClass:NSDictionary.class] && [info[@"message"] isKindOfClass:NSDictionary.class] ? info[@"message"] : info;
	long long type = PVPushNumber(message, @[ @"msgType" ], 0);
	NSString *kind = PVPushKindOfType(type) ?: PVPushKind(body);
	BOOL locked = NO;
	@try { locked = [[payload valueForKey:@"isE2eeContent"] boolValue]; } @catch (NSException *e) {}
	NSInteger mode = [opts[@"mediaMode"] integerValue];   // PVKeepMode: 0 by itself, 1 Wi-Fi only, 2 not in advance
	if (!kind || gid <= 0 || ![opts[@"keepText"] boolValue]) {
		ZCLog(@"push kind: type=%lld kind=- from=0 locked=%d", type, locked);
		done(NO); return;
	}
	NSArray *from = nil;
	@try {
		NSMutableArray *parts = [NSMutableArray array];
		for (NSString *k in @[ @"dataInfo", @"contentInfo", @"apsInfo" ]) { id v = [payload valueForKey:k]; if (v) [parts addObject:v]; }
		from = PVPushMedia(parts);
	} @catch (NSException *e) {}
	if ([kind isEqualToString:@"sticker"]) {
		NSString *number = PVPushSticker(info, 0);
		NSMutableArray *two = [NSMutableArray array];
		if (number) for (NSString *u in PVStickerAddresses(opts[@"stickerHost"], number)) [two addObject:@{ @"url": u, @"key": @"sticker", @"worth": @3 }];
		from = [two arrayByAddingObjectsFromArray:from ?: @[]];
	}
	ZCLog(@"push kind: type=%lld kind=%@ from=%lu locked=%d", type, kind, (unsigned long)from.count, locked);
	// Which fields such a push has: names only, for the log.
	NSMutableSet *names = [NSMutableSet set];
	for (NSDictionary *one in from) if ([one[@"key"] length] < 30) [names addObject:one[@"key"]];
	if (!from.count) PVPushNames(info, 0, names);
	ZCUpdateStatus(^(NSMutableDictionary *d) {
		d[@"nseMediaSeen"] = @([d[@"nseMediaSeen"] unsignedLongValue] + 1);
		NSMutableSet *all = [NSMutableSet setWithArray:[d[@"mediaKeys"] isKindOfClass:NSArray.class] ? d[@"mediaKeys"] : @[]];
		for (NSString *n in names) [all addObject:[NSString stringWithFormat:@"%@:%@", kind, n]];
		if (all.count <= 120) d[@"mediaKeys"] = [all.allObjects sortedArrayUsingSelector:@selector(compare:)];
		// What it is and where it can be had go in first: when the file does not come down
		// here, the app fetches it from the same address once it is opened.
		NSMutableDictionary *recent = [d[@"recent"] isKindOfClass:NSDictionary.class] ? [d[@"recent"] mutableCopy] : [NSMutableDictionary dictionary];
		NSString *k = [NSString stringWithFormat:@"p%lld", gid];
		NSMutableDictionary *entry = [recent[k] mutableCopy] ?: [@{ @"gid": @(gid), @"name": @"", @"text": @"", @"ts": @(NSDate.date.timeIntervalSince1970) } mutableCopy];
		entry[@"kind"] = kind;
		if (from.count && !entry[@"url"]) entry[@"url"] = from[0][@"url"];
		recent[k] = entry; d[@"recent"] = recent;
	});
	if (!from.count || mode == 2 || !ZCMediaFolder()) { done(NO); return; }
	NSURLSessionConfiguration *c = NSURLSessionConfiguration.ephemeralSessionConfiguration;
	c.timeoutIntervalForRequest = 8; c.timeoutIntervalForResource = 20;
	c.URLCache = nil;   // the extension has little memory
	if (mode == 1 || [kind isEqualToString:@"video"]) c.allowsExpensiveNetworkAccess = NO;
	NSURLSession *session = [NSURLSession sessionWithConfiguration:c];
	ZCFetch(session, from, 0, gid, kind, ^(BOOL ok) { [session finishTasksAndInvalidate]; done(ok); });
}

#pragma mark - A push this extension never saw

// The first push after Zalo has been installed can reach the screen without iOS having
// started this extension: "Bạn có thông báo mới", and the photo in it was lost once it was
// taken back. The locked message is still inside the notice that stands in Notification
// Center. So the next push (the "taken back" one too) reads it: a second service object of
// Zalo's opens it exactly as it would have, which also keeps its words and its file.
static char kZCLate;   // on that second object
static dispatch_group_t ZCMissed(void) {
	static dispatch_group_t g; static dispatch_once_t once;
	dispatch_once(&once, ^{ g = dispatch_group_create(); });
	return g;
}
static BOOL ZCNeverOpened(UNNotification *n, NSString *own) {
	UNNotificationContent *c = n.request.content;
	NSDictionary *info = c.userInfo;
	return ![n.request.identifier isEqualToString:own] && -n.date.timeIntervalSinceNow < 48 * 3600 &&
	    !ZCPlain(c.title).length && info[@"zalo"] && !info[@"pvquiet"] && !info[@"pvgid"];
}
static void ZCShowLate(UNNotificationRequest *old, UNNotificationContent *c) {
	UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
	BOOL quiet = c.userInfo[@"pvquiet"] != nil || (!c.title.length && !c.body.length);
	BOOL words = !quiet && ZCPlain(c.body).length && !ZCIsGenericText(c.body);
	ZCLog(@"push late: read words=%d quiet=%d", words, quiet);
	if (quiet) { [center removeDeliveredNotificationsWithIdentifiers:@[ old.identifier ]]; return; }
	if (!words) return;
	UNMutableNotificationContent *copy = [c mutableCopy];
	copy.sound = nil;    // it has rung once
	copy.badge = nil;
	NSString *name = [@"zpv-late-" stringByAppendingString:old.identifier];
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	[center addNotificationRequest:[UNNotificationRequest requestWithIdentifier:name content:copy trigger:nil]
	         withCompletionHandler:^(NSError *error) {
		if (!error) [UNUserNotificationCenter.currentNotificationCenter removeDeliveredNotificationsWithIdentifiers:@[ old.identifier ]];
		ZCLog(@"push late: shown=%d", error == nil);
		dispatch_semaphore_signal(done);
	}];
	dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
}
static void ZCReadMissed(Class service, NSString *own) {
	static NSObject *gate; static BOOL busy; static dispatch_once_t once;
	dispatch_once(&once, ^{ gate = [NSObject new]; });
	@synchronized (gate) { if (busy) return; busy = YES; }
	dispatch_group_t g = ZCMissed();
	dispatch_group_enter(g);
	void (^over)(void) = ^{
		@synchronized (gate) { busy = NO; }
		dispatch_group_leave(g);
	};
	[UNUserNotificationCenter.currentNotificationCenter getDeliveredNotificationsWithCompletionHandler:^(NSArray<UNNotification *> *list) {
		NSMutableArray<UNNotification *> *missed = [NSMutableArray array];
		for (UNNotification *n in list) if (ZCNeverOpened(n, own)) [missed addObject:n];
		if (!missed.count) { over(); return; }
		[missed sortUsingComparator:^NSComparisonResult(UNNotification *a, UNNotification *b) { return [b.date compare:a.date]; }];
		// Each one is tried once.
		NSMutableArray<UNNotification *> *todo = [NSMutableArray array];
		ZCUpdateStatus(^(NSMutableDictionary *d) {
			double now = NSDate.date.timeIntervalSince1970;
			NSMutableDictionary *tried = [d[@"late"] isKindOfClass:NSDictionary.class] ? [d[@"late"] mutableCopy] : [NSMutableDictionary dictionary];
			for (NSString *k in tried.allKeys) if (now - [tried[k] doubleValue] > 49 * 3600) [tried removeObjectForKey:k];
			for (UNNotification *n in missed) {
				if (todo.count >= 4) break;   // the newest ones; the others at the next push
				if (tried[n.request.identifier] || tried.count >= 400) continue;
				tried[n.request.identifier] = @(now);
				[todo addObject:n];
			}
			d[@"late"] = tried;
			if (todo.count) d[@"nseLate"] = @([d[@"nseLate"] unsignedLongValue] + todo.count);
		});
		if (!todo.count) { over(); return; }
		[NSProcessInfo.processInfo performExpiringActivityWithReason:@"zpv-late" usingBlock:^(BOOL expired) {
			if (!expired) dispatch_group_wait(g, dispatch_time(DISPATCH_TIME_NOW, 24 * NSEC_PER_SEC));
		}];
		dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
			for (UNNotification *n in todo.reverseObjectEnumerator) {   // one after the other: there is little memory
				@autoreleasepool {
					NSDictionary *aps = n.request.content.userInfo[@"aps"];
					BOOL may = [aps isKindOfClass:NSDictionary.class] && [aps[@"mutable-content"] respondsToSelector:@selector(boolValue)] && [aps[@"mutable-content"] boolValue];
					ZCLog(@"push late: found age=%d mutable=%d", (int)MIN(999999, -n.date.timeIntervalSinceNow), may);
					dispatch_semaphore_t done = dispatch_semaphore_create(0);
					UNNotificationServiceExtension *second = [service new];
					objc_setAssociatedObject(second, &kZCLate, @YES, OBJC_ASSOCIATION_RETAIN);
					@try {
						[second didReceiveNotificationRequest:n.request withContentHandler:^(UNNotificationContent *c) {
							ZCShowLate(n.request, c);
							dispatch_semaphore_signal(done);
						}];
						dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 9 * NSEC_PER_SEC));
					} @catch (NSException *e) { ZCLog(@"push late: read words=0 quiet=0"); }
				}
			}
			over();
		});
	}];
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

static std::atomic<bool> gGotPush(false);

@implementation ZPVNotificationService
- (void)zpv_didReceiveNotificationRequest:(UNNotificationRequest *)request
                       withContentHandler:(void (^)(UNNotificationContent *))handler {
	UNNotificationContent *incoming = request.content;
	NSDate *start = NSDate.date;
	gGotPush = true;
	ZCStep('r');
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
	BOOL second = objc_getAssociatedObject(service, &kZCLate) != nil;
	if (!second) ZCReadMissed([service class], request.identifier);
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
		BOOL quiet = merged || onPurpose || hiddenChat || ([opts[@"quietPromo"] boolValue] && PVIsPromoTitle(give.title)) || ZCOfficialAd(opts, give);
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
		// A chat locked in Zalỏ: that there is a message, not what it says. Only its name is known here.
		if (!drop && !quiet && give.title.length && [opts[@"locked"] isKindOfClass:NSArray.class]) {
			for (NSString *name in opts[@"locked"]) {
				if (![name isKindOfClass:NSString.class] || !name.length) continue;
				if (![give.title isEqualToString:name] && !(name.length > 3 && [give.title containsString:name])) continue;
				UNMutableNotificationContent *plain = [give mutableCopy];
				plain.body = @"🔒 Có tin nhắn mới";
				plain.subtitle = @"";
				plain.attachments = @[];
				give = plain;
				break;
			}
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
			void (^now)(void) = ^{
				if (quiet && !drop) ZCRemoveAfterDelivery(request.identifier);
				ZCStep('o');
				if (handler) handler(give);
			};
			if (second) { now(); return; }
			// iOS may stop the extension once this notice is out: first the one that was missed.
			dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
				dispatch_group_wait(ZCMissed(), dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC));
				now();
			});
		};
		// Muted, one more photo of an album: silent, but still worth keeping.
		BOOL silentOnly = held && (why == ZCMuted || why == ZCAlbumSame || why == ZCLessNoise);
		if (merged || (quiet && !silentOnly) || (held && why == ZCGotAlready)) { hand(); return; }   // nothing to keep, or the app has it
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
		// The app has had this message over its own connection, and most often has shown it: a
		// second notice with the same words was what came up twice. Only when nobody shows it
		// within two seconds does this one stand.
		if (held && why == ZCGotAlready && !onPurpose) {
			dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
				BOOL dealt = ZCAppInFront();
				for (int i = 0; i < 8 && !dealt; i++) {
					dealt = ZCAppDealtWith(gid) || ZCStandsAlready(request.identifier, finalOut);
					if (!dealt) usleep(250000);
				}
				deliver(dealt || !ZCFirstNotice(gid, finalOut));
			});
			return;
		}
		// Zalo is kept awake and fetches the message over its own connection: give it a
		// moment to show the real words, then this one is not needed.
		if (!onPurpose && (generic || words) && gid > 0 && -start.timeIntervalSinceNow < 15 && ZCAppAwake()) {
			int turns = generic ? 14 : 6;   // with the words in hand, wait only a second and a half
			dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
				BOOL dealt = NO;
				for (int i = 0; i < turns && !(dealt = ZCAppDealtWith(gid)); i++) usleep(250000);
				deliver(dealt || !ZCFirstNotice(gid, finalOut));
			});
			return;
		}
		deliver(!onPurpose && !ZCFirstNotice(gid, finalOut));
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
				d[@"nseBuild"] = @"3.36.1";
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
		if (isNSE) {
			ZCStep(group ? 'g' : 'n');
			if (gBefore.length) ZCLog(@"push before: steps=%@ ago=%ld", gBefore, gBeforeAge);
			// Started by the app only to be checked by iOS: gone again, so that the first
			// push starts it afresh and does not meet one that is half asleep.
			double asked = [ZCAppNotices()[@"warm"] doubleValue], age = NSDate.date.timeIntervalSince1970 - asked;
			if (asked > 0 && age >= -2 && age < 8) {
				dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
					if (gGotPush) return;
					ZCLog(@"push warm: closed");
					ZCStep('x');
					_exit(0);
				});
			}
		}
		ZPVInstallCloudProtection();
		if (!group) NSLog(@"[Zalo PV] this certificate grants no App Group: extensions cannot share Zalo's data");
	}
}
