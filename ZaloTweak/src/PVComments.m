// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
#import "PVComments.h"
#import "PVLog.h"
#import <objc/message.h>
#import <objc/runtime.h>

NSString *const PVCommentsKey = @"pvrc.comments";
static const NSUInteger kPosts = 200, kEach = 300, kMostBytes = 12000;
static const double kAge = 45 * 86400;
static char kSent;

static BOOL on(void) { return [NSUserDefaults.standardUserDefaults boolForKey:PVCommentsKey]; }
static dispatch_queue_t io(void) {
    static dispatch_queue_t q; static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("pv.comments", DISPATCH_QUEUE_SERIAL); });
    return q;
}
static NSURL *file(void) {
    NSURL *docs = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *dir = [docs URLByAppendingPathComponent:@"PVBusiness" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir URLByAppendingPathComponent:@"comments.json"];
}
// {post: {seen, all: {id: {at, sent, gone}}}}; read and written under the lock.
static NSMutableDictionary *posts(void) {
    static NSMutableDictionary *kept;
    if (kept) return kept;
    NSData *data = [NSData dataWithContentsOfURL:file()];
    id read = data ? [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:nil] : nil;
    kept = [NSMutableDictionary dictionary];
    if ([read isKindOfClass:NSDictionary.class]) for (NSString *post in read)
        if ([read[post] isKindOfClass:NSDictionary.class] && [read[post][@"all"] isKindOfClass:NSDictionary.class]) kept[post] = read[post];
    return kept;
}
static id lock(void) { static id one; static dispatch_once_t once; dispatch_once(&once, ^{ one = [NSObject new]; }); return one; }
static void saveSoon(void) {
    static BOOL waiting;
    if (waiting) return;
    waiting = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), io(), ^{
        NSData *data = nil;
        @synchronized (lock()) {
            waiting = NO;
            NSMutableDictionary *all = posts();
            double old = NSDate.date.timeIntervalSince1970 - kAge;
            for (NSString *post in all.allKeys) if ([all[post][@"seen"] doubleValue] < old) [all removeObjectForKey:post];
            if (all.count > kPosts) {
                NSArray *order = [all keysSortedByValueUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [a[@"seen"] compare:b[@"seen"]]; }];
                [all removeObjectsForKeys:[order subarrayWithRange:NSMakeRange(0, all.count - kPosts)]];
            }
            data = [NSJSONSerialization dataWithJSONObject:all options:0 error:nil];
        }
        [data writeToURL:file() options:NSDataWritingAtomic error:nil];
    });
}

#pragma mark - Zalo's entity

static id ask(id thing, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    return [thing respondsToSelector:sel] ? ((id (*)(id, SEL))objc_msgSend)(thing, sel) : nil;
}
static NSString *idOf(id comment) {
    id found = [comment isKindOfClass:NSString.class] ? comment : ask(comment, @"commentid");
    return [found isKindOfClass:NSString.class] && [found length] ? found : nil;
}
static double timeOf(id entity) {
    NSDate *date = ask(entity, @"createdate");
    return [date isKindOfClass:NSDate.class] ? date.timeIntervalSince1970 : 0;
}
// Made by Zalo's own parser out of what the server had sent: as real as the others.
static id madeAgain(NSDictionary *sent) {
    Class parser = NSClassFromString(@"SocialDataParser");
    SEL sel = NSSelectorFromString(@"parseCommentDictionary:atIndex:numTotal:");
    if (![parser respondsToSelector:sel]) return nil;
    id entity = ((id (*)(id, SEL, id, long long, long long))objc_msgSend)(parser, sel, sent, 1, 3);
    if (!idOf(entity) || !timeOf(entity)) return nil;
    for (NSString *part in @[ @"comment", @"kcomment" ]) {
        NSString *words = ask(entity, part);
        SEL set = NSSelectorFromString([NSString stringWithFormat:@"set%@%@:", [part substringToIndex:1].uppercaseString, [part substringFromIndex:1]]);
        if (![entity respondsToSelector:set]) continue;
        words = [words isKindOfClass:NSString.class] && words.length ? [words stringByAppendingString:@"  (🗑 đã bị xoá)"] : @"(🗑 đã bị xoá)";     // after the words: marks inside them keep their place
        ((void (*)(id, SEL, id))objc_msgSend)(entity, set, words);
    }
    return entity;
}
void PVCommentsParsed(id entity, NSDictionary *sent) {
    if (entity && [sent isKindOfClass:NSDictionary.class] && on()) objc_setAssociatedObject(entity, &kSent, sent, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

#pragma mark - A page

static NSDictionary *withGone(NSString *post, NSString *last, NSDictionary *result) {
    NSArray *list = result[@"resultParsedComment"];
    if (![list isKindOfClass:NSArray.class] || !post.length) return result;
    BOOL first = !last.length;
    id end = result[@"resultLastComment"];
    BOOL lastPage = [end respondsToSelector:@selector(integerValue)] && [end integerValue] == -1;
    NSMutableDictionary *here = [NSMutableDictionary dictionary];
    double oldest = INFINITY, newest = -INFINITY;
    for (id one in list) {
        NSString *name = idOf(one); double at = timeOf(one);
        if (!name || !at) return result;                 // not what this was written for
        here[name] = one;
        oldest = MIN(oldest, at); newest = MAX(newest, at);
    }
    NSMutableArray *back = [NSMutableArray array];
    NSUInteger gone = 0, fresh = 0;
    @synchronized (lock()) {
        NSMutableDictionary *kept = posts()[post];
        if (!kept && !list.count) return result;
        if (!kept) kept = posts()[post] = [@{ @"all": [NSMutableDictionary dictionary] } mutableCopy];
        NSMutableDictionary *all = kept[@"all"];
        kept[@"seen"] = @(NSDate.date.timeIntervalSince1970);
        // The stretch of time this page speaks for: what was known in it and is not here has been taken away.
        // Without comments a page speaks for the post only when it is the only one.
        double from = lastPage ? -INFINITY : oldest, to = first ? INFINITY : [all[last][@"at"] doubleValue] ?: newest;
        if (list.count || (first && lastPage)) for (NSString *name in all.allKeys) {
            NSDictionary *one = all[name]; double at = [one[@"at"] doubleValue];
            if (here[name]) continue;
            if (at > from && at < to) {
                if (!one[@"gone"]) { fresh++; NSMutableDictionary *mark = [one mutableCopy]; mark[@"gone"] = kept[@"seen"]; all[name] = mark; }
                id entity = madeAgain(one[@"sent"]);
                if (entity) [back addObject:entity];
            }
        }
        for (NSString *name in here) {
            NSDictionary *sent = objc_getAssociatedObject(here[name], &kSent);
            if (![sent isKindOfClass:NSDictionary.class] || ![NSJSONSerialization isValidJSONObject:sent]) continue;
            NSMutableDictionary *slim = [sent mutableCopy];
            [slim removeObjectForKey:@"recently_liked"];
            if ([NSJSONSerialization dataWithJSONObject:slim options:0 error:nil].length > kMostBytes) continue;
            all[name] = @{ @"at": @(timeOf(here[name])), @"sent": slim };       // here again: not gone after all
        }
        if (all.count > kEach) {
            NSArray *order = [all keysSortedByValueUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [a[@"at"] compare:b[@"at"]]; }];
            [all removeObjectsForKeys:[order subarrayWithRange:NSMakeRange(0, all.count - kEach)]];
        }
        for (NSString *name in all) if (all[name][@"gone"]) gone++;
        saveSoon();
    }
    if (fresh) PVLog(@"comments: kept %lu", (unsigned long)fresh);
    if (!back.count) return result;
    // Zalo's order is by time, the oldest first or last: each goes beside its neighbour in time.
    BOOL rising = list.count < 2 || timeOf(list.firstObject) <= timeOf(list.lastObject);
    NSArray *merged = [[list arrayByAddingObjectsFromArray:back] sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(id a, id b) {
        double x = timeOf(a), y = timeOf(b);
        return x == y ? NSOrderedSame : (x < y) == rising ? NSOrderedAscending : NSOrderedDescending;
    }];
    NSMutableDictionary *more = [result mutableCopy];
    more[@"resultParsedComment"] = [merged mutableCopy];
    // Counted in, or the page would stop loading older ones too early.
    if ([more[@"resultNumTotal"] respondsToSelector:@selector(integerValue)]) more[@"resultNumTotal"] = @([more[@"resultNumTotal"] integerValue] + (NSInteger)gone);
    return more;
}
PVCommentsDone PVCommentsPage(NSString *post, NSString *last, PVCommentsDone done) {
    if (!done || !on()) return done;
    post = [post isKindOfClass:NSString.class] ? [post copy] : nil;
    last = [last isKindOfClass:NSString.class] ? [last copy] : nil;
    return ^(NSDictionary *result) {
        NSDictionary *given = result;
        @try { if ([result isKindOfClass:NSDictionary.class]) given = withGone(post, last, result); }
        @catch (NSException *problem) { PVLog(@"comments: failed %@", problem.name); given = result; }
        done(given);
    };
}
void PVCommentsForget(id comment) {
    NSString *name = idOf(comment);
    if (!name) return;
    @synchronized (lock()) {
        for (NSString *post in posts()) [posts()[post][@"all"] removeObjectForKey:name];
        saveSoon();
    }
}
