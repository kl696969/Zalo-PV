// SPDX-License-Identifier: GPL-3.0-or-later
// The addresses of a photo, video or voice inside an opened push, best one first.
// Plain Foundation, so the simulator check can run it.
#import <Foundation/Foundation.h>

static inline int PVPushKeyWorth(NSString *key) {
	NSString *k = key.lowercaseString;
	for (NSString *no in @[ @"ava", @"avt", @"icon", @"logo", @"badge", @"sound", @"deeplink", @"action", @"ack" ]) if ([k containsString:no]) return 0;
	if ([k containsString:@"thumb"]) return 1;
	for (NSString *yes in @[ @"href", @"hd", @"ori", @"raw", @"stream", @"media", @"file", @"aac", @"voice", @"video" ]) if ([k containsString:yes]) return 3;
	return 2;
}
static inline void PVPushWalk(id node, NSString *key, int depth, NSMutableArray *found) {
	if (depth > 10 || found.count > 24) return;
	if ([node isKindOfClass:NSDictionary.class]) {
		for (id k in node) if ([k isKindOfClass:NSString.class]) {
			// A key without a meaning of its own ("0", "url") keeps the one above it in view.
			NSString *path = key.length && ([k length] < 4) ? [NSString stringWithFormat:@"%@.%@", key, k] : k;
			PVPushWalk(node[k], path, depth + 1, found);
		}
	} else if ([node isKindOfClass:NSArray.class]) {
		for (id one in node) PVPushWalk(one, key, depth + 1, found);
	} else if ([node isKindOfClass:NSString.class]) {
		NSString *s = node;
		if ([s hasPrefix:@"{"] || [s hasPrefix:@"[{"]) {   // JSON inside a string
			id in = [NSJSONSerialization JSONObjectWithData:[s dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
			if (in) PVPushWalk(in, key, depth + 1, found);
			return;
		}
		int worth = PVPushKeyWorth(key);
		if (!worth || s.length > 3000 || !([s hasPrefix:@"https://"] || [s hasPrefix:@"http://"])) return;
		[found addObject:@{ @"url": s, @"key": key ?: @"", @"worth": @(worth) }];
	}
}
static inline NSArray<NSDictionary *> *PVPushMedia(NSArray *parts) {
	NSMutableArray *found = [NSMutableArray array];
	for (id part in parts) PVPushWalk(part, @"", 0, found);
	return [found sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [b[@"worth"] compare:a[@"worth"]]; }];
}
// The first number kept under one of these names, 0 when there is none.
static inline long long PVPushNumber(id node, NSArray<NSString *> *names, int depth) {
	if (depth > 6) return 0;
	if ([node isKindOfClass:NSDictionary.class]) {
		for (NSString *name in names) {
			id v = node[name];
			if (([v isKindOfClass:NSNumber.class] || [v isKindOfClass:NSString.class]) && [v longLongValue] > 0) return [v longLongValue];
		}
		for (id k in node) { long long n = PVPushNumber(node[k], names, depth + 1); if (n) return n; }
	} else if ([node isKindOfClass:NSArray.class]) {
		for (id one in node) { long long n = PVPushNumber(one, names, depth + 1); if (n) return n; }
	}
	return 0;
}
// "[Hình ảnh]", "[Video]", "[Tin nhắn thoại]", "[GIF]" and the English ones: photo, video,
// voice or gif; nil for any other words.
static inline NSString *PVPushKind(NSString *body) {
	NSString *b = body.precomposedStringWithCanonicalMapping.lowercaseString;
	if ([b containsString:@"[video"]) return @"video";
	if ([b containsString:@"[hình ảnh"] || [b containsString:@"[photo"] || [b containsString:@"[image"]) return @"photo";
	if ([b containsString:@"[tin nhắn thoại"] || [b containsString:@"[voice"]) return @"voice";
	if ([b containsString:@"[sticker"]) return @"sticker";
	return [b containsString:@"[gif"] ? @"gif" : nil;
}
// Zalo's number for the kind of message in a push. The words cannot be relied on: only a
// voice message was ever recognised by them on a real phone.
static inline NSString *PVPushKindOfType(long long type) {
	return type == 31 ? @"voice" : type == 32 || type == 37 ? @"photo" : type == 36 ? @"sticker" : type == 44 ? @"video" : type == 49 ? @"gif" : nil;
}
// A sticker is sent as numbers: its own and its set's. nil when there is none.
static inline NSString *PVPushSticker(id node, int depth) {
	if (depth > 10) return nil;
	if ([node isKindOfClass:NSString.class] && ([node hasPrefix:@"{"] || [node hasPrefix:@"[{"]))
		node = [NSJSONSerialization JSONObjectWithData:[node dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
	if ([node isKindOfClass:NSDictionary.class]) {
		NSString *own = nil; BOOL set = NO;
		for (NSString *k in node) {
			if (![k isKindOfClass:NSString.class]) continue;
			NSString *low = k.lowercaseString;
			id v = node[k];
			if ([@[ @"catid", @"cateid", @"cat_id", @"cate_id" ] containsObject:low]) set = YES;
			else if ([@[ @"id", @"eid", @"stickerid", @"sticker_id" ] containsObject:low] && ([v isKindOfClass:NSNumber.class] || [v isKindOfClass:NSString.class])) own = [v description];
		}
		if (set && own.length && own.length < 12 && own.longLongValue > 0) return [NSString stringWithFormat:@"%lld", own.longLongValue];
		for (id k in node) { NSString *in = PVPushSticker(node[k], depth + 1); if (in) return in; }
	} else if ([node isKindOfClass:NSArray.class]) for (id one in node) { NSString *in = PVPushSticker(one, depth + 1); if (in) return in; }
	return nil;
}
// The two addresses Zalo's own servers give a sticker's picture under.
static inline NSArray<NSString *> *PVStickerAddresses(NSString *host, NSString *number) {
	NSString *h = [host hasPrefix:@"http"] && host.length < 80 ? host : @"https://zalo-api.zadn.vn";
	while ([h hasSuffix:@"/"]) h = [h substringToIndex:h.length - 1];
	return @[ [NSString stringWithFormat:@"%@/api/emoticon/sticker/webpc?eid=%@&size=240", h, number], [NSString stringWithFormat:@"%@/api/emoticon/sticker?eid=%@&size=240", h, number] ];
}
// Names of the fields in a push, never what is in them: tells what Zalo sends for a kind of message.
static inline void PVPushNames(id node, int depth, NSMutableSet *names) {
	if (depth > 10 || names.count > 40) return;
	if ([node isKindOfClass:NSString.class] && ([node hasPrefix:@"{"] || [node hasPrefix:@"[{"]))
		node = [NSJSONSerialization JSONObjectWithData:[node dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
	if ([node isKindOfClass:NSDictionary.class]) for (id k in node) {
		if ([k isKindOfClass:NSString.class] && [k length] < 24 && [k rangeOfString:@"^[A-Za-z][A-Za-z_]*$" options:NSRegularExpressionSearch].location != NSNotFound) [names addObject:k];
		PVPushNames(node[k], depth + 1, names);
	} else if ([node isKindOfClass:NSArray.class]) for (id one in node) PVPushNames(one, depth + 1, names);
}
