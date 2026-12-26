// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
//
// This program is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later
// version. See the LICENSE file at the root of this repository.

#import "PVTile.h"
#import "PVAntiRecall.h"
#import "PVUtility.h"
#import "PVKeep.h"
#import "../../ZaloCompat/PVPushMedia.h"
#import <LocalAuthentication/LocalAuthentication.h>
#import "PVBook.h"
#import "PVBookUI.h"
#import "PVLog.h"
#import <objc/runtime.h>
#import <objc/message.h>

@interface NSObject (PVRecallSel)
- (BOOL)isMessageUndoOrDelete;
@end

NSString *const PVRecallKeyEnabled = @"pvrc.enabled";
NSString *const PVRecallDidChange = @"PVRecallDidChange";

static const NSTimeInterval kCacheAge = 48 * 3600;
static const NSUInteger kCacheMax = 4000;
// Archive housekeeping (menu "Chống thu hồi"): keep N days, at most M entries
// (oldest overwritten when full), and optionally hide the list behind Face ID.
static NSString *const PVRecallKeyDays = @"pvrc.days";      // 0 = keep until full
static NSString *const PVRecallKeyMax  = @"pvrc.max";
static NSString *const PVRecallKeyHide = @"pvrc.hide";
static NSUInteger PVArchiveMax(void) {
    NSInteger v = [NSUserDefaults.standardUserDefaults integerForKey:PVRecallKeyMax];
    return v >= 20 ? (NSUInteger)v : 200;
}

static id PVKV(id o, NSString *k) {
    if (!o) return nil;
    @try { return [o valueForKey:k]; } @catch (NSException *e) { return nil; }
}
static NSString *PVStr(id o, NSString *k) { id v = PVKV(o, k); return [v isKindOfClass:NSString.class] ? v : nil; }
static long long PVLL(id o, NSString *k) { id v = PVKV(o, k); return [v respondsToSelector:@selector(longLongValue)] ? [v longLongValue] : 0; }

/// "Tin nhắn đã được thu hồi" and similar texts are not originals.
static BOOL PVIsPlaceholder(NSString *s) {
    if (s.length == 0) return YES;
    if (s.length > 60) return NO;
    // Asked for every message shown, sent or loaded. Folding the accents is slow and
    // both wordings have a part without any.
    if ([s rangeOfString:@"thu" options:NSCaseInsensitiveSearch | NSLiteralSearch].location == NSNotFound &&
        [s rangeOfString:@"recall" options:NSCaseInsensitiveSearch | NSLiteralSearch].location == NSNotFound) return NO;
    NSString *f = PVBookFold(s);
    if ([f containsString:@"recalled"]) return YES;
    return [f containsString:@"thu hoi"] && ([f containsString:@"tin nhan"] || [f containsString:@"da thu hoi"] || [f containsString:@"bi thu hoi"]);
}

@interface PVAntiRecall ()
+ (void)showRecord:(NSDictionary *)r from:(UIViewController *)vc source:(UIView *)src;
@end

static NSString *gMyUid;

/// In a 1-1 chat the thread id is the other person: a message from them
/// tells us our own id (its tuid).
static void PVLearnMe(id e) {
    if ([PVKV(e, @"isGroup") boolValue]) return;
    NSString *thread = PVStr(e, @"threadId"), *fuid = PVStr(e, @"fuid"), *tuid = PVStr(e, @"tuid");
    if (thread.length && [fuid isEqualToString:thread] && tuid.length && ![tuid isEqualToString:gMyUid]) {
        gMyUid = tuid;
        [NSUserDefaults.standardUserDefaults setObject:tuid forKey:@"pvrc.me"];
    }
}

static BOOL PVIsMine(id e) {
    if ([PVKV(e, @"_isRecallDelByMySelf") boolValue]) return YES;
    NSString *fuid = PVStr(e, @"fuid"), *thread = PVStr(e, @"threadId");
    if (gMyUid.length && [fuid isEqualToString:gMyUid]) return YES;
    (void)thread;
    return NO;
}

static BOOL PVIsRecalled(id e) {
    if (PVLL(e, @"_recallTime") > 0) return YES;
    if ([e respondsToSelector:@selector(isMessageUndoOrDelete)]) {
        @try { if (((BOOL (*)(id, SEL))objc_msgSend)(e, @selector(isMessageUndoOrDelete))) return YES; } @catch (NSException *x) {}
    }
    return NO;
}

@implementation PVAntiRecall {
    NSMutableDictionary<NSString *, NSDictionary *> *_cache;   // message key → snapshot
    NSMutableArray<NSDictionary *> *_records;
    NSDictionary<NSString *, NSDictionary *> *_index;          // message key → record
    dispatch_queue_t _io;
    BOOL _cacheDirty, _saveQueued, _loaded;
}

+ (instancetype)shared {
    static PVAntiRecall *r; static dispatch_once_t once;
    dispatch_once(&once, ^{ r = [PVAntiRecall new]; });
    return r;
}

- (NSURL *)dir {
    NSURL *docs = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *d = [docs URLByAppendingPathComponent:@"PVBusiness" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:d withIntermediateDirectories:YES attributes:nil error:nil];
    return d;
}

- (void)start {
    [NSUserDefaults.standardUserDefaults registerDefaults:@{ PVRecallKeyEnabled: @YES, PVRecallKeyDays: @7, PVRecallKeyMax: @200, PVRecallKeyHide: @NO, @"pvrc.comments": @YES, PVKeepKeyMode: @(PVKeepSmart) }];
    gMyUid = [NSUserDefaults.standardUserDefaults stringForKey:@"pvrc.me"];
    _io = dispatch_queue_create("pv.recall", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    [PVKeep start];
    _cache = [NSMutableDictionary dictionary];
    _records = [NSMutableArray array];
    [self reindex];
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil
                                                usingBlock:^(NSNotification *n) { if (self->_loaded) [self flush]; }];
    // Scheduled clean-up: every time Zalo comes back, and every few hours while open.
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil
                                                usingBlock:^(NSNotification *n) { dispatch_async(self->_io, ^{ [self tidyArchive]; }); }];
    [NSTimer scheduledTimerWithTimeInterval:3 * 3600 repeats:YES block:^(NSTimer *t) { dispatch_async(self->_io, ^{ [self tidyArchive]; }); }];
    // Thousands of kept messages: read beside the launch, not in front of it. Saving
    // uses the same queue, so nothing is written before the old ones are in.
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ dispatch_sync(self->_io, ^{ [self loadKept]; }); });
}
- (void)loadKept {
    NSData *c = [NSData dataWithContentsOfURL:[self.dir URLByAppendingPathComponent:@"recall-cache.json"]];
    NSDictionary *cd = c ? [NSJSONSerialization JSONObjectWithData:c options:0 error:nil] : nil;
    NSData *a = [NSData dataWithContentsOfURL:[self.dir URLByAppendingPathComponent:@"recalled.json"]];
    NSArray *ad = a ? [NSJSONSerialization JSONObjectWithData:a options:NSJSONReadingMutableContainers error:nil] : nil;
    @synchronized (self) {
        // What arrived in the meantime is newer than what was on disk.
        if ([cd isKindOfClass:NSDictionary.class])
            for (NSString *key in cd) if (!_cache[key]) _cache[key] = cd[key];
        if ([ad isKindOfClass:NSArray.class]) [_records addObjectsFromArray:ad];
        [self reindex];
        _loaded = YES;
    }
    [self tidyArchive];
    dispatch_async(dispatch_get_main_queue(), ^{ [NSNotificationCenter.defaultCenter postNotificationName:PVRecallDidChange object:self]; });
    // Files that were still on their way when Zalo was closed.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), _io, ^{
        if (!self.enabled) return;
        int n = 0;
        for (NSDictionary *r in self.records) {
            if (!r[@"media"] || r[@"file"] || r[@"lost"] || NSDate.date.timeIntervalSince1970 - [r[@"recalledAt"] doubleValue] > 2 * 86400) continue;
            [self fetchAgain:r];
            if (++n >= 12) break;
        }
    });
}

- (BOOL)enabled { return [NSUserDefaults.standardUserDefaults boolForKey:PVRecallKeyEnabled]; }
- (NSString *)myUid { return gMyUid; }

- (void)prune {
    double cutoff = NSDate.date.timeIntervalSince1970 - kCacheAge;
    @synchronized (self) {
        NSMutableArray *old = [NSMutableArray array];
        [_cache enumerateKeysAndObjectsUsingBlock:^(NSString *k, NSDictionary *v, BOOL *stop) {
            if ([v[@"seen"] doubleValue] < cutoff) [old addObject:k];
        }];
        [_cache removeObjectsForKeys:old];
        if (_cache.count > kCacheMax) {
            NSArray *keys = [_cache keysSortedByValueUsingComparator:^NSComparisonResult(NSDictionary *x, NSDictionary *y) { return [x[@"seen"] compare:y[@"seen"]]; }];
            [_cache removeObjectsForKeys:[keys subarrayWithRange:NSMakeRange(0, _cache.count - kCacheMax)]];
        }
    }
}

/// Drops archived recalls older than the chosen number of days and trims the
/// list to its size limit (oldest first), then saves if anything changed.
- (void)tidyArchive {
    [self prune];   // Zalỏ can stay alive for days: the message cache is trimmed here too, not only at launch
    NSInteger days = [NSUserDefaults.standardUserDefaults integerForKey:PVRecallKeyDays];
    NSUInteger before, after;
    @synchronized (self) {
        before = _records.count;
        if (days > 0) {
            double cutoff = NSDate.date.timeIntervalSince1970 - days * 86400.0;
            NSIndexSet *old = [_records indexesOfObjectsPassingTest:^BOOL(NSDictionary *r, NSUInteger i, BOOL *s) { return [r[@"recalledAt"] doubleValue] < cutoff; }];
            [_records removeObjectsAtIndexes:old];
        }
        if (_records.count > PVArchiveMax()) [_records removeObjectsInRange:NSMakeRange(PVArchiveMax(), _records.count - PVArchiveMax())];
        after = _records.count;
        if (after != before) [self reindex];
    }
    [self tidyFiles];
    if (after == before) return;
    PVLog(@"recall: tidied archive %lu -> %lu", (unsigned long)before, (unsigned long)after);
    [self scheduleSave];
    dispatch_async(dispatch_get_main_queue(), ^{ [NSNotificationCenter.defaultCenter postNotificationName:PVRecallDidChange object:self]; });
}

- (void)scheduleSave {
    @synchronized (self) { if (_saveQueued) return; _saveQueued = YES; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC), _io, ^{ [self flush]; });
}

- (void)flush {
    // Snapshots are never changed once stored, so only the lists are copied under
    // the lock: writing thousands of messages as JSON inside it held up the chat.
    NSDictionary *cache; NSArray *records;
    @synchronized (self) {
        _saveQueued = NO;
        cache = [_cache copy];
        records = [_records copy];
    }
    NSData *c = nil, *a = nil;
    @try { c = [NSJSONSerialization dataWithJSONObject:cache options:0 error:nil]; } @catch (NSException *x) {}
    @try { a = [NSJSONSerialization dataWithJSONObject:records options:0 error:nil]; } @catch (NSException *x) {}
    NSDataWritingOptions o = NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication;
    [c writeToURL:[self.dir URLByAppendingPathComponent:@"recall-cache.json"] options:o error:nil];
    [a writeToURL:[self.dir URLByAppendingPathComponent:@"recalled.json"] options:o error:nil];
}

/// Keys a message is known by: thread + global id, thread + client id, and
/// Zalo's own message key. Recall code paths do not all carry the same ids.
static NSArray<NSString *> *PVKeysFor(id e) {
    NSMutableOrderedSet *k = [NSMutableOrderedSet orderedSet];
    NSString *thread = PVStr(e, @"threadId") ?: PVStr(e, @"msgParams_threadIdStr") ?: @"";
    long long gid = PVLL(e, @"globalId");
    if (gid > 0) [k addObject:[NSString stringWithFormat:@"g%@|%lld", thread, gid]];
    for (NSString *sel in @[ @"globalIdStr", @"msgParams_globalMsgIdStr" ]) {
        NSString *v = [e respondsToSelector:NSSelectorFromString(sel)] ? PVStr(e, sel) : nil;
        if (v.length && ![v isEqualToString:@"0"]) [k addObject:[NSString stringWithFormat:@"g%@|%@", thread, v]];
    }
    long long cid = PVLL(e, @"clientId");
    if (cid > 0) [k addObject:[NSString stringWithFormat:@"c%@|%lld", thread, cid]];
    NSString *cs = [e respondsToSelector:@selector(clientIdStr)] ? PVStr(e, @"clientIdStr") : nil;
    if (cs.length && ![cs isEqualToString:@"0"]) [k addObject:[NSString stringWithFormat:@"c%@|%@", thread, cs]];
    NSString *mk = [e respondsToSelector:NSSelectorFromString(@"getMessageKey")] ? PVStr(e, @"getMessageKey") : nil;
    if (mk.length) [k addObject:[@"k" stringByAppendingString:mk]];
    // Last: a push carries only the global id, no thread.
    if (gid > 0) [k addObject:[NSString stringWithFormat:@"p%lld", gid]];
    return k.array;
}

static NSArray<NSString *> *PVKeysForMessageId(id mid, NSString *thread) {
    NSMutableArray *k = [NSMutableArray array];
    if (!mid) return k;
    NSString *t = thread ?: PVStr(mid, @"threadId") ?: @"";
    long long gid = PVLL(mid, @"globalId"), cid = PVLL(mid, @"clientId");
    if (gid > 0) [k addObject:[NSString stringWithFormat:@"g%@|%lld", t, gid]];
    if (cid > 0) [k addObject:[NSString stringWithFormat:@"c%@|%lld", t, cid]];
    if (gid > 0) [k addObject:[NSString stringWithFormat:@"p%lld", gid]];   // known from a push only
    return k;
}

- (NSDictionary *)snapshot:(id)e text:(NSString *)text {
    NSString *thread = PVStr(e, @"threadId") ?: @"";
    NSNumber *group = PVKV(e, @"isGroup") ?: @NO;
    NSMutableDictionary *s = [@{ @"gid": @(PVLL(e, @"globalId")), @"keys": PVKeysFor(e), @"thread": thread, @"fuid": PVStr(e, @"fuid") ?: @"",
              @"name": PVStr(e, @"displayname") ?: @"", @"text": text ?: @"", @"type": @(PVLL(e, @"_messagetype")),
              @"group": group, @"ts": PVKV(e, @"ts") ?: @0, @"seen": @(NSDate.date.timeIntervalSince1970) } mutableCopy];
    NSDictionary *media = [PVKeep describe:e];
    if (media) s[@"media"] = media;
    return s;
}
/// Photos, videos and voice have no words of their own; they are kept for what they are.
static BOOL PVNothingIn(NSDictionary *snap) { return !snap[@"media"] && PVIsPlaceholder(snap[@"text"]); }

- (NSDictionary *)cachedForKeys:(NSArray *)keys {
    @synchronized (self) { for (NSString *k in keys) { NSDictionary *c = _cache[k]; if (c) return c; } }
    return nil;
}

- (void)keep:(NSDictionary *)snap {
    NSUInteger n;
    @synchronized (self) { for (NSString *k in snap[@"keys"]) _cache[k] = snap; n = _cache.count; }
    if (n % 40 == 1) PVLog(@"recall: %lu message keys kept", (unsigned long)n);
    [self scheduleSave];
}

- (void)noteIncoming:(id)e {
    if (!self.enabled || !e) return;
    PVLearnMe(e);
    NSString *text = PVStr(e, @"message");
    NSArray *keys = PVKeysFor(e);
    if (!keys.count || PVIsRecalled(e)) return;
    NSDictionary *snap = [self snapshot:e text:PVIsPlaceholder(text) ? @"" : text];
    if (PVNothingIn(snap)) return;
    [self keep:snap];
    [self secure:e media:snap[@"media"]];
}
/// The file behind a message, set aside while the sender still leaves it there. Which of
/// Zalo's steps shows us a message first differs: when it was the chat list, the message
/// counted as known by the time it "arrived" and its file was never asked for.
- (void)secure:(id)e media:(NSDictionary *)media {
    if (![media[@"id"] length] || PVIsMine(e)) return;
    double ts = [PVKV(e, @"ts") doubleValue], secs = ts > 1e12 ? ts / 1000.0 : ts;
    if (secs > 0 && NSDate.date.timeIntervalSince1970 - secs > 86400) return;   // an old one Zalo is catching up on
    [PVKeep arrived:e media:media];
}

- (void)notePushedText:(NSString *)text from:(NSString *)name globalId:(long long)gid at:(double)ts {
    if (!self.enabled || gid <= 0 || PVIsPlaceholder(text)) return;
    NSString *key = [NSString stringWithFormat:@"p%lld", gid];
    if ([self cachedForKeys:@[ key ]]) return;
    [self keep:@{ @"gid": @(gid), @"keys": @[ key ], @"thread": @"", @"fuid": @"", @"name": name ?: @"", @"text": text,
                  @"type": @0, @"group": @NO, @"ts": @(ts * 1000.0), @"seen": @(NSDate.date.timeIntervalSince1970) }];
}

- (void)notePushedMedia:(NSDictionary *)media text:(NSString *)text from:(NSString *)name globalId:(long long)gid at:(double)ts {
    if (!self.enabled || gid <= 0) return;
    NSString *key = [NSString stringWithFormat:@"p%lld", gid];
    if ([self cachedForKeys:@[ key ]][@"media"]) return;   // Zalo has shown it since, with more to go by
    [self keep:@{ @"gid": @(gid), @"keys": @[ key ], @"thread": @"", @"fuid": @"", @"name": name ?: @"", @"text": text ?: @"", @"media": media,
                  @"type": @0, @"group": @NO, @"ts": @(ts * 1000.0), @"seen": @(NSDate.date.timeIntervalSince1970) }];
}

// Known only from its notice so far, while the message itself still says which sticker it was.
static NSDictionary *PVWithMedia(NSDictionary *cached, id e) {
    NSDictionary *media = cached[@"media"] ? nil : [PVKeep describe:e];
    if (!media) return cached;
    NSMutableDictionary *more = [cached mutableCopy];
    more[@"media"] = media; more[@"text"] = @"";
    return more;
}
- (void)noteSeen:(id)e {
    if (!self.enabled || !e) return;
    NSArray *keys = PVKeysFor(e);
    if (!keys.count) return;
    PVLearnMe(e);
    NSDictionary *cached = [self cachedForKeys:keys];
    if (PVIsRecalled(e)) {
        if (cached && !PVIsMine(e)) [self file:PVWithMedia(cached, e)];
        return;
    }
    if (cached) { [self secure:e media:cached[@"media"]]; return; }
    NSString *text = PVStr(e, @"message");
    NSDictionary *snap = [self snapshot:e text:PVIsPlaceholder(text) ? @"" : text];
    if (PVNothingIn(snap)) return;
    [self keep:snap];
    [self secure:e media:snap[@"media"]];
}

- (void)file:(NSDictionary *)snap {
    if (PVNothingIn(snap)) return;
    NSArray *keys = snap[@"keys"] ?: @[];
    BOOL added = NO;
    @synchronized (self) {
        for (NSString *k in keys) if (_index[k]) return;
        NSMutableDictionary *r = [snap mutableCopy];
        r[@"recalledAt"] = @(NSDate.date.timeIntervalSince1970);
        [r removeObjectForKey:@"seen"];
        [_records insertObject:r atIndex:0];
        if (_records.count > PVArchiveMax()) [_records removeObjectsInRange:NSMakeRange(PVArchiveMax(), _records.count - PVArchiveMax())];
        [self reindex];
        added = YES;
    }
    if (!added) return;
    NSDictionary *media = snap[@"media"];
    if ([media[@"id"] length]) [PVKeep recalled:media done:^(NSString *file) { [self attach:file to:keys]; }];
    PVLog(@"recall: record %@", media[@"kind"] ?: @"text");   // what it was, for the exported log
    [self scheduleSave];
    dispatch_async(dispatch_get_main_queue(), ^{ [NSNotificationCenter.defaultCenter postNotificationName:PVRecallDidChange object:self]; });
}

/// The photo, video or voice of an archived message is on the phone now, or could not be had.
- (void)attach:(NSString *)file to:(NSArray *)keys {
    @synchronized (self) {
        NSDictionary *r = nil;
        for (NSString *k in keys) if ((r = _index[k])) break;
        NSUInteger at = r ? [_records indexOfObjectIdenticalTo:(id)r] : NSNotFound;
        if (at == NSNotFound) return;
        NSMutableDictionary *n = [r mutableCopy];
        n[file ? @"file" : @"lost"] = file ?: @YES;
        if (file) [n removeObjectForKey:@"lost"];
        _records[at] = n;
        [self reindex];
    }
    [self scheduleSave];
    dispatch_async(dispatch_get_main_queue(), ^{ [NSNotificationCenter.defaultCenter postNotificationName:PVRecallDidChange object:self]; });
}
/// Asks once more for the file of an archived message: Zalo was closed while it was still
/// coming, or there was no network then.
- (void)fetchAgain:(NSDictionary *)r {
    NSDictionary *media = [r[@"media"] isKindOfClass:NSDictionary.class] ? r[@"media"] : nil;
    if (![media[@"id"] length] || [PVKeep fileNamed:r[@"file"]]) return;
    static NSMutableSet *asking; static dispatch_once_t once;
    dispatch_once(&once, ^{ asking = [NSMutableSet set]; });
    NSString *ident = media[@"id"];
    @synchronized (asking) { if ([asking containsObject:ident]) return; [asking addObject:ident]; }
    NSArray *keys = [r[@"keys"] isKindOfClass:NSArray.class] ? r[@"keys"] : @[];
    [PVKeep recalled:media done:^(NSString *file) {
        @synchronized (asking) { [asking removeObject:ident]; }
        [self attach:file to:keys];
    }];
}
- (void)tidyFiles {
    NSMutableSet *names = [NSMutableSet set];
    @synchronized (self) {
        if (!_loaded) return;
        for (NSDictionary *r in _records) if ([r[@"file"] isKindOfClass:NSString.class]) [names addObject:r[@"file"]];
    }
    [PVKeep tidyKeeping:names];
}

- (void)reindex {
    NSMutableDictionary *ix = [NSMutableDictionary dictionary];
    for (NSDictionary *r in _records) {
        NSArray *keys = r[@"keys"];
        if (![keys isKindOfClass:NSArray.class] || !keys.count) keys = @[ [NSString stringWithFormat:@"gid%@", r[@"gid"]] ];
        for (NSString *k in keys) ix[k] = r;
    }
    _index = ix;
}

- (void)noteRecallOfEntity:(id)e original:(NSString *)text {
    if (!self.enabled || !e) return;
    NSArray *keys = PVKeysFor(e);
    NSDictionary *cached = [self cachedForKeys:keys];
    BOOL mine = PVIsMine(e);
    PVLog(@"recall: entity mine=%d cached=%d text=%d", mine, cached != nil, !PVIsPlaceholder(text));
    if (mine || !keys.count) return;
    if (cached) { [self file:PVWithMedia(cached, e)]; return; }
    if (PVIsPlaceholder(text)) text = PVStr(e, @"_originTextRecallMsg");
    if (PVIsPlaceholder(text)) text = PVStr(e, @"message");
    [self file:[self snapshot:e text:PVIsPlaceholder(text) ? @"" : text]];   // left out when there is nothing in it
}

- (void)noteRecallOperation:(id)op from:(NSString *)where {
    if (!self.enabled || !op) return;
    NSString *by = PVStr(op, @"fromUID"), *thread = PVStr(op, @"threadID");
    for (NSString *k in @[ @"orgMessageID", @"messageID" ]) {
        NSArray *keys = PVKeysForMessageId(PVKV(op, k), thread);
        NSDictionary *cached = [self cachedForKeys:keys];
        PVLog(@"recall: %@ %@ found=%d cached=%d", where, k, keys.count > 0, cached != nil);
        if (!cached) continue;
        if (by.length && [cached[@"fuid"] length] && ![by isEqualToString:cached[@"fuid"]]) continue;
        [self file:cached];
    }
}

- (void)noteRecallOfGlobalId:(long long)gid byEntity:(id)u {
    if (!self.enabled || gid <= 0) return;
    NSString *thread = PVStr(u, @"threadId") ?: @"";
    NSDictionary *cached = [self cachedForKeys:@[ [NSString stringWithFormat:@"g%@|%lld", thread, gid], [NSString stringWithFormat:@"p%lld", gid] ]];
    PVLog(@"recall: updateDBUndo cached=%d", cached != nil);
    if (!cached) return;
    NSString *by = PVStr(u, @"fuid");
    if (by.length && [cached[@"fuid"] length] && ![by isEqualToString:cached[@"fuid"]]) return;
    [self file:cached];
}

- (NSArray *)records { @synchronized (self) { return [_records copy]; } }
- (NSDictionary *)recordForEntity:(id)e {
    NSArray *keys = PVKeysFor(e);
    @synchronized (self) { for (NSString *k in keys) { NSDictionary *r = _index[k]; if (r) return r; } }
    return nil;
}
- (NSDictionary *)recordForGlobalId:(long long)gid {
    if (gid <= 0) return nil;
    @synchronized (self) { for (NSDictionary *r in _records) if ([r[@"gid"] longLongValue] == gid) return r; }
    return nil;
}
- (void)removeRecord:(NSDictionary *)r {
    @synchronized (self) { [_records removeObject:(id)r]; [self reindex]; }
    [self tidyFiles];
    [self scheduleSave];
    [NSNotificationCenter.defaultCenter postNotificationName:PVRecallDidChange object:self];
}
- (void)clear {
    @synchronized (self) { [_records removeAllObjects]; [_cache removeAllObjects]; [self reindex]; }
    [PVKeep clear];
    [self scheduleSave];
    [NSNotificationCenter.defaultCenter postNotificationName:PVRecallDidChange object:self];
}

/// Text to show instead of Zalo's "đã thu hồi" line, or nil.
- (NSString *)displayTextForEntity:(id)e placeholder:(NSString *)text {
    if (!self.enabled || !e || !PVIsPlaceholder(text)) return nil;
    NSDictionary *r = [self recordForEntity:e];
    if (!r) { [self noteSeen:e]; r = [self recordForEntity:e]; }
    if (!r) return nil;
    return [NSString stringWithFormat:@"↩︎ Đã thu hồi: %@%@", [PVAntiRecall previewOf:r], r[@"media"] ? @" · chạm để xem" : @""];
}

#pragma mark - Showing it

/// Media messages carry JSON; show a label and any link instead of raw JSON.
+ (NSString *)previewOf:(NSDictionary *)r {
    NSString *t = r[@"text"];
    NSDictionary *m = r[@"media"];
    if ([m isKindOfClass:NSDictionary.class]) {
        NSString *label = [PVKeep labelOf:m];
        if ([m[@"kind"] isEqualToString:@"card"]) return label;
        if (r[@"lost"] && !r[@"file"]) return [label stringByAppendingString:@" (chưa kịp giữ tệp)"];
        BOOL words = t.length && ![t hasPrefix:@"{"] && ![t hasPrefix:@"["] && ![t hasPrefix:@"http"];
        return words ? [NSString stringWithFormat:@"%@: %@", label, t] : label;
    }
    // Known from its notice alone ("[Hình ảnh]"): say what it was, and that the file is not here.
    NSString *noticed = [t hasPrefix:@"["] && t.length < 60 ? PVPushKind(t) : nil;
    if (noticed) return [[PVKeep labelOf:@{ @"kind": noticed }] stringByAppendingString:@" (chỉ biết qua thông báo, không giữ được tệp)"];
    if ([t hasPrefix:@"{"] || [t hasPrefix:@"["]) {
        id j = [NSJSONSerialization JSONObjectWithData:[t dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        if ([j isKindOfClass:NSDictionary.class]) {
            for (NSString *k in @[ @"title", @"description", @"msg", @"caption" ])
                if ([j[k] isKindOfClass:NSString.class] && [j[k] length]) return [@"[Đa phương tiện] " stringByAppendingString:j[k]];
        }
        return @"[Ảnh, video, sticker hoặc tệp]";
    }
    return t;
}

static NSURL *PVFirstLink(NSString *s) {
    NSDataDetector *d = [NSDataDetector dataDetectorWithTypes:NSTextCheckingTypeLink error:nil];
    NSTextCheckingResult *m = [d firstMatchInString:s ?: @"" options:0 range:NSMakeRange(0, s.length)];
    return m.URL;
}

static char kLabelKey, kLinesKey, kTapKey;

static UILabel *PVFindPlaceholderLabel(UIView *v, int depth) {
    if ([v isKindOfClass:UILabel.class] && PVIsPlaceholder(((UILabel *)v).text) && ((UILabel *)v).text.length) return (UILabel *)v;
    if (depth > 6) return nil;
    for (UIView *s in v.subviews) { UILabel *l = PVFindPlaceholderLabel(s, depth + 1); if (l) return l; }
    return nil;
}

static char kItemKey;
- (void)noteCell:(UIView *)cell item:(id)item {
    id e = PVKV(item, @"chatEntity");
    objc_setAssociatedObject(cell, &kItemKey, e, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self noteSeen:e];
}

static id PVCellEntity(UIView *cell) {
    id e = PVKV(cell, @"chatItem");
    return e ?: objc_getAssociatedObject(cell, &kItemKey);
}

- (void)decorateCell:(UIView *)cell {
    if (!self.enabled) return;
    id e = PVCellEntity(cell);
    if (!e || !PVIsRecalled(e)) return;
    NSDictionary *r = [self recordForEntity:e];
    if (!r) { [self noteSeen:e]; r = [self recordForEntity:e]; }
    if (!r) {
        static NSMutableSet *logged; if (!logged) logged = [NSMutableSet set];
        NSNumber *g = @(PVLL(e, @"globalId"));
        if (![logged containsObject:g]) { [logged addObject:g]; PVLog(@"recall: recalled cell but no copy kept"); }
        return;
    }
    NSString *line = [@"↩︎ Đã thu hồi: " stringByAppendingString:[[PVAntiRecall previewOf:r] stringByReplacingOccurrencesOfString:@"\n" withString:@" "]];
    if (r[@"media"]) line = [line stringByAppendingString:@" · chạm để xem"];
    UILabel *l = objc_getAssociatedObject(cell, &kLabelKey);
    if (!l || ![l isDescendantOfView:cell]) {
        id own = PVKV(cell, @"internalLabel");
        l = [own isKindOfClass:UILabel.class] && PVIsPlaceholder(((UILabel *)own).text) ? own : PVFindPlaceholderLabel(cell, 0);
        if (!l) { PVLog(@"recall: no placeholder label in %@", NSStringFromClass(cell.class)); return; }
        objc_setAssociatedObject(cell, &kLabelKey, l, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(cell, &kLinesKey, @(l.numberOfLines), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if ([l.text isEqualToString:line]) return;
    UIFont *f = l.font ?: [UIFont systemFontOfSize:16];
    l.attributedText = [[NSAttributedString alloc] initWithString:line attributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:f.pointSize weight:UIFontWeightSemibold],
        NSForegroundColorAttributeName: PVBizOrange() }];
    l.numberOfLines = 1;
    l.lineBreakMode = NSLineBreakByTruncatingTail;
    if (!objc_getAssociatedObject(cell, &kTapKey)) {
        UITapGestureRecognizer *g = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(cellTapped:)];
        g.cancelsTouchesInView = NO;
        [cell addGestureRecognizer:g];
        objc_setAssociatedObject(cell, &kTapKey, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static char kStickerKey;
- (void)decorateSticker:(UIView *)cell item:(id)item {
    id e = PVKV(item, @"chatEntity");
    UIImageView *mine = objc_getAssociatedObject(cell, &kStickerKey);
    objc_setAssociatedObject(cell, &kItemKey, e, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!self.enabled || !e || !PVIsRecalled(e) || PVIsMine(e)) { mine.image = nil; mine.hidden = YES; return; }
    NSDictionary *r = [self recordForEntity:e];
    if (!r) { [self noteSeen:e]; r = [self recordForEntity:e]; }
    if (!r) { [self file:[self snapshot:e text:@""]]; r = [self recordForEntity:e]; }   // its number is still in the message
    NSURL *file = [PVKeep fileNamed:r[@"file"]];
    UIView *tile = PVKV(cell, @"recallView");
    if (![r[@"media"] isKindOfClass:NSDictionary.class] || ![tile isKindOfClass:UIView.class]) { mine.image = nil; mine.hidden = YES; return; }
    if (!objc_getAssociatedObject(cell, &kTapKey)) {
        UITapGestureRecognizer *g = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(cellTapped:)];
        g.cancelsTouchesInView = NO;
        [cell addGestureRecognizer:g];
        objc_setAssociatedObject(cell, &kTapKey, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!file) {
        mine.image = nil; mine.hidden = YES;
        [self fetchAgain:r];
        static char triesKey;   // looked at again twice, then only when the chat is drawn anew
        int tries = [objc_getAssociatedObject(e, &triesKey) intValue];
        if (tries >= 2) return;
        objc_setAssociatedObject(e, &triesKey, @(tries + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak UIView *weak = cell; __weak id same = item;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (weak && same && objc_getAssociatedObject(weak, &kItemKey) == e) [self decorateSticker:weak item:same];
        });
        return;
    }
    if (!mine) {
        mine = [UIImageView new];
        mine.contentMode = UIViewContentModeScaleAspectFit;
        mine.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        mine.accessibilityLabel = @"Sticker đã thu hồi";
        mine.isAccessibilityElement = YES;
        objc_setAssociatedObject(cell, &kStickerKey, mine, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (mine.superview != tile) [tile addSubview:mine];
    // Above Zalo's own line, which goes on saying that it was taken back.
    CGRect b = tile.bounds;
    mine.frame = CGRectMake(10, 8, MAX(0, b.size.width - 20), MAX(0, b.size.height - 48));
    mine.backgroundColor = [UIColor colorWithWhite:.16 alpha:1];   // covers the tile's own sign
    mine.image = [UIImage imageWithContentsOfFile:file.path];
    mine.hidden = mine.image == nil;
}

- (void)restoreCell:(UIView *)cell {
    UILabel *l = objc_getAssociatedObject(cell, &kLabelKey);
    if (!l) return;
    NSNumber *n = objc_getAssociatedObject(cell, &kLinesKey);
    if (n) l.numberOfLines = n.integerValue;
    objc_setAssociatedObject(cell, &kLabelKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

- (void)cellTapped:(UITapGestureRecognizer *)g {
    id e = PVCellEntity(g.view);
    if (!PVIsRecalled(e)) return;
    NSDictionary *r = [self recordForEntity:e];
    if (r) [PVAntiRecall showRecord:r from:PVBizTop() source:g.view];
}

+ (id)entityOfCell:(UIView *)cell { return PVCellEntity(cell); }
+ (BOOL)isPlaceholder:(NSString *)text { return text.length > 0 && PVIsPlaceholder(text); }

+ (UIViewController *)archiveController { return [NSClassFromString(@"PVRecallController") new]; }

+ (void)showRecord:(NSDictionary *)r from:(UIViewController *)vc source:(UIView *)src {
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = @"HH:mm dd/MM/yyyy";
    NSString *when = [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:[r[@"recalledAt"] doubleValue]]];
    NSString *who = [r[@"name"] length] ? r[@"name"] : @"Người gửi";
    NSDictionary *m = [r[@"media"] isKindOfClass:NSDictionary.class] ? r[@"media"] : nil;
    NSURL *file = [PVKeep fileNamed:r[@"file"]];
    if (m && file) {
        [PVKeep show:file kind:m[@"kind"] title:who subtitle:[NSString stringWithFormat:@"%@ · thu hồi %@", [PVKeep labelOf:m], when] from:vc];
        return;
    }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"%@ đã thu hồi lúc %@", who, when]
                                                               message:[PVAntiRecall previewOf:r] preferredStyle:UIAlertControllerStyleAlert];
    NSString *raw = r[@"text"];
    if ([m[@"kind"] isEqualToString:@"card"]) {
        NSString *phone = m[@"phone"], *note = m[@"note"];
        a.message = [@[ [PVKeep labelOf:m], note ?: @"" ] componentsJoinedByString:note.length ? @"\n" : @""];
        raw = [NSString stringWithFormat:@"%@%@%@", m[@"name"] ?: @"", phone.length ? @" · " : @"", phone ?: @""];
        NSString *digits = [[phone componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"+0123456789"].invertedSet] componentsJoinedByString:@""];
        if (digits.length >= 6) {
            [a addAction:[UIAlertAction actionWithTitle:@"Chép số điện thoại" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
                UIPasteboard.generalPasteboard.string = digits; [PVBookUI toast:@"Đã chép số"];
            }]];
            [a addAction:[UIAlertAction actionWithTitle:[@"Gọi " stringByAppendingString:digits] style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
                [UIApplication.sharedApplication openURL:[NSURL URLWithString:[@"tel:" stringByAppendingString:digits]] options:@{} completionHandler:nil];
            }]];
        }
    } else if (m) {
        a.message = r[@"lost"] ? @"Người gửi thu hồi trước khi máy kịp giữ tệp này. Zalỏ đang thử tải lại, hãy mở lại sau vài giây."
                               : @"Đang lấy tệp, hãy mở lại sau vài giây.";
        [PVAntiRecall.shared fetchAgain:r];
        [a addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
        [vc presentViewController:a animated:YES completion:nil];
        return;
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Chép nội dung" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        UIPasteboard.generalPasteboard.string = raw; [PVBookUI toast:@"Đã chép"];
    }]];
    NSURL *link = PVFirstLink(raw);
    if (link) [a addAction:[UIAlertAction actionWithTitle:@"Mở liên kết / ảnh" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [UIApplication.sharedApplication openURL:link options:@{} completionHandler:nil];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    [vc presentViewController:a animated:YES completion:nil];
}
@end

#pragma mark - Archive screen

@interface PVRecallController : UITableViewController <UISearchResultsUpdating>
@end
@implementation PVRecallController { NSArray *_shown; UISearchController *_search; BOOL _unlocked; }
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (BOOL)hidden { return [NSUserDefaults.standardUserDefaults boolForKey:PVRecallKeyHide] && !_unlocked; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Chống thu hồi";
    self.view.tintColor = PVBizOrange();
    _search = [[UISearchController alloc] initWithSearchResultsController:nil];
    _search.searchResultsUpdater = self;
    _search.obscuresBackgroundDuringPresentation = NO;
    _search.searchBar.placeholder = @"Tìm theo tên hoặc nội dung";
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reload) name:PVRecallDidChange object:nil];
    // Hidden list locks again whenever Zalo leaves the screen.
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(lock) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [PVAntiRecall.shared tidyArchive];
    [self reload];
}
- (void)lock { if (_unlocked) { _unlocked = NO; [self reload]; } }
- (void)viewWillDisappear:(BOOL)a {
    [super viewWillDisappear:a];
    if (self.isMovingFromParentViewController || self.isBeingDismissed || self.navigationController.isBeingDismissed) _unlocked = NO;
}
- (void)updateSearchResultsForSearchController:(UISearchController *)s { [self reload]; }
- (void)reload {
    self.navigationItem.searchController = self.hidden ? nil : _search;
    // "Xoá hết" only once the list is visible (unlocked): it cannot bypass Face ID.
    self.navigationItem.rightBarButtonItem = self.hidden ? nil
        : [[UIBarButtonItem alloc] initWithTitle:@"Xoá hết" style:UIBarButtonItemStylePlain target:self action:@selector(clearAll)];
    NSString *q = PVBookFold(_search.searchBar.text);
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *r in PVAntiRecall.shared.records)
        if (!q.length || [PVBookFold([NSString stringWithFormat:@"%@ %@", r[@"name"], [PVAntiRecall previewOf:r]]) containsString:q]) [out addObject:r];
    _shown = out;
    [self.tableView reloadData];
}
- (void)clearAll {
    if (self.hidden) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Xoá toàn bộ tin đã lưu?" message:@"Tin trong Zalo không bị ảnh hưởng." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá hết" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { [PVAntiRecall.shared clear]; }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)unlock {
    LAContext *ctx = [LAContext new];
    NSError *err = nil;
    if (![ctx canEvaluatePolicy:LAPolicyDeviceOwnerAuthentication error:&err]) { _unlocked = YES; [self reload]; return; }
    [ctx evaluatePolicy:LAPolicyDeviceOwnerAuthentication localizedReason:@"Xem tin đã bị thu hồi" reply:^(BOOL ok, NSError *e) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (ok) { self->_unlocked = YES; [self reload]; } });
    }];
}
static NSString *PVDaysText(NSInteger d) { return d <= 0 ? @"Không tự xoá" : d == 1 ? @"Sau 1 ngày" : [NSString stringWithFormat:@"Sau %ld ngày", (long)d]; }
- (void)pickDays:(UIView *)src {
    UIAlertController *s = [UIAlertController alertControllerWithTitle:@"Tự dọn tin đã lưu" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSNumber *n in @[ @1, @3, @7, @30, @0 ]) {
        [s addAction:[UIAlertAction actionWithTitle:PVDaysText(n.integerValue) style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            [NSUserDefaults.standardUserDefaults setInteger:n.integerValue forKey:PVRecallKeyDays];
            [PVAntiRecall.shared tidyArchive]; [self reload];
        }]];
    }
    [s addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    s.popoverPresentationController.sourceView = src;
    [self presentViewController:s animated:YES completion:nil];
}
- (void)pickMax:(UIView *)src {
    UIAlertController *s = [UIAlertController alertControllerWithTitle:@"Giữ tối đa" message:@"Khi đầy, tin cũ nhất bị ghi đè." preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSNumber *n in @[ @50, @100, @200, @500, @1000 ]) {
        [s addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@ tin", n] style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            [NSUserDefaults.standardUserDefaults setInteger:n.integerValue forKey:PVRecallKeyMax];
            [PVAntiRecall.shared tidyArchive]; [self reload];
        }]];
    }
    [s addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    s.popoverPresentationController.sourceView = src;
    [self presentViewController:s animated:YES completion:nil];
}
static NSString *PVModeText(NSInteger m) { return m == PVKeepNone ? @"Không" : m == PVKeepWifi ? @"Chỉ Wi-Fi" : @"Tự động"; }
- (void)pickMode:(UIView *)src {
    UIAlertController *s = [UIAlertController alertControllerWithTitle:@"Giữ sẵn ảnh, video, voice"
        message:@"Tải sẵn tin mới nhận để còn xem được khi bị thu hồi. Bản giữ sẵn tự xoá sau 48 giờ, tối đa 500 MB." preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray *all = @[ @[ @(PVKeepSmart), @"Tự động (video chỉ tải khi có Wi-Fi)" ], @[ @(PVKeepWifi), @"Chỉ khi có Wi-Fi" ], @[ @(PVKeepNone), @"Không tải sẵn" ] ];
    for (NSArray *one in all) [s addAction:[UIAlertAction actionWithTitle:one[1] style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [NSUserDefaults.standardUserDefaults setInteger:[one[0] integerValue] forKey:PVKeepKeyMode]; PVUWriteOptions(); [self reload];
    }]];
    [s addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    s.popoverPresentationController.sourceView = src;
    [self presentViewController:s animated:YES completion:nil];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 2; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    if (s == 0) return 5;
    return self.hidden ? 1 : MAX(1, (NSInteger)_shown.count);
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    if (s != 1) return nil;
    return self.hidden ? @"Tin đã bị thu hồi" : [NSString stringWithFormat:@"Tin đã bị thu hồi (%lu)", (unsigned long)_shown.count];
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return s == 0 ? @"Khi người gửi thu hồi, nội dung gốc hiện màu cam trong khung chat và được lưu ở danh sách dưới, kể cả ảnh, video, tin thoại và danh thiếp. Tin đến lúc app đóng cũng được giữ tạm tối đa 48 giờ nếu chứng chỉ ký có App Group. Danh sách tự dọn theo số ngày đã chọn; khi đầy, tin cũ nhất bị ghi đè. Bật \"Ẩn danh sách\" để phải dùng Face ID / mật mã mới xem được." : nil;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:(ip.section == 0 && ip.row >= 2) ? UITableViewCellStyleValue1 : UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.textLabel.font = [UIFont systemFontOfSize:18 weight:UIFontWeightSemibold];
    c.detailTextLabel.font = [UIFont systemFontOfSize:16];
    c.detailTextLabel.numberOfLines = 3;
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    c.imageView.tintColor = PVBizOrange();
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    if (ip.section == 0) {
        if (ip.row <= 1) {
            UISwitch *sw = [UISwitch new]; sw.onTintColor = PVBizOrange();
            sw.on = ip.row == 0 ? PVAntiRecall.shared.enabled : [d boolForKey:PVRecallKeyHide];
            sw.tag = ip.row;
            [sw addTarget:self action:@selector(toggled:) forControlEvents:UIControlEventValueChanged];
            c.accessoryView = sw; c.selectionStyle = UITableViewCellSelectionStyleNone;
            c.textLabel.text = ip.row == 0 ? @"Chống thu hồi tin nhắn" : @"Ẩn danh sách";
            c.imageView.image = PVTile(ip.row == 0 ? @"arrow.uturn.backward.circle.fill" : @"eye.slash.fill");
        } else {
            c.textLabel.text = ip.row == 2 ? @"Tự dọn" : ip.row == 3 ? @"Giữ tối đa" : @"Giữ sẵn ảnh, video, voice";
            c.detailTextLabel.text = ip.row == 2 ? PVDaysText([d integerForKey:PVRecallKeyDays]) : ip.row == 3 ? [NSString stringWithFormat:@"%ld tin", (long)PVArchiveMax()]
                : PVModeText([d integerForKey:PVKeepKeyMode]);
            c.textLabel.adjustsFontSizeToFitWidth = YES;
            c.imageView.image = PVTile(ip.row == 2 ? @"clock.arrow.circlepath" : ip.row == 3 ? @"tray.full.fill" : @"photo.on.rectangle.angled");
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
        return c;
    }
    if (self.hidden) {
        c.textLabel.text = _shown.count ? @"Đã ẩn · chạm để xem" : @"Chưa có tin nào bị thu hồi";
        c.textLabel.textColor = PVBizOrange();
        c.imageView.image = PVTile(@"lock.fill");
        return c;
    }
    if (!_shown.count) {
        c.textLabel.text = @"Chưa có tin nào bị thu hồi";
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    NSDictionary *r = _shown[ip.row];
    NSDateFormatter *f = [NSDateFormatter new]; f.dateFormat = @"HH:mm dd/MM";
    c.textLabel.text = [NSString stringWithFormat:@"%@ · %@%@", [r[@"name"] length] ? r[@"name"] : @"Không rõ tên",
                        [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:[r[@"recalledAt"] doubleValue]]],
                        [r[@"group"] boolValue] ? @" · nhóm" : @""];
    c.detailTextLabel.text = [PVAntiRecall previewOf:r];
    NSString *kind = [r[@"media"] isKindOfClass:NSDictionary.class] ? r[@"media"][@"kind"] : nil;
    c.imageView.image = PVTile([kind isEqualToString:@"card"] ? @"person.crop.rectangle.fill" : [kind isEqualToString:@"voice"] ? @"waveform" : [kind isEqualToString:@"video"] ? @"video.fill"
                               : kind ? @"photo.fill" : @"arrow.uturn.backward");
    __weak UITableViewCell *weak = c;
    if (r[@"file"]) [PVKeep thumbnailFor:r[@"file"] kind:kind done:^(UIImage *i) { if (i) { weak.imageView.image = i; [weak setNeedsLayout]; } }];
    return c;
}
- (void)toggled:(UISwitch *)sw {
    [NSUserDefaults.standardUserDefaults setBool:sw.on forKey:sw.tag == 0 ? PVRecallKeyEnabled : PVRecallKeyHide];
    if (sw.tag == 1) { _unlocked = NO; [self reload]; }
    else PVUWriteOptions();
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    UIView *cell = [t cellForRowAtIndexPath:ip];
    if (ip.section == 0) { if (ip.row == 2) [self pickDays:cell]; else if (ip.row == 3) [self pickMax:cell]; else if (ip.row == 4) [self pickMode:cell]; return; }
    if (self.hidden) { if (_shown.count) [self unlock]; return; }
    if (!_shown.count) return;
    [PVAntiRecall showRecord:_shown[ip.row] from:self source:cell];
}
- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip { return ip.section == 1 && _shown.count && !self.hidden; }
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
    [PVAntiRecall.shared removeRecord:_shown[ip.row]];
}
@end

