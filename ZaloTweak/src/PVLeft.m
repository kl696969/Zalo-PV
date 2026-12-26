// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
#import "PVLeft.h"
#import "PVLog.h"
#import <UIKit/UIKit.h>
#import <objc/message.h>

static NSString *const kLeft = @"pvx.leftgroups";       // account/thread : when it was deleted, in seconds
static NSMutableDictionary<NSString *, NSNumber *> *gone;
static NSMutableSet<NSString *> *asked;                 // deleted a moment ago, "Hoàn tác" still offered
static BOOL sweeping;

static id told(id who, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    return [who respondsToSelector:sel] ? ((id (*)(id, SEL))objc_msgSend)(who, sel) : nil;
}
static NSString *keyFor(NSString *thread) {
    if (![thread isKindOfClass:NSString.class] || ![thread hasPrefix:@"leaved_"]) return nil;
    NSString *me = told(told(NSClassFromString(@"UXSessionContext"), @"manager"), @"userId");
    return [NSString stringWithFormat:@"%@/%@", [me isKindOfClass:NSString.class] ? me : @"", thread];
}
static double seconds(double t) { return t > 1e11 ? t / 1000 : t; }      // the server counts in thousandths
// Asked from Zalo's own queues as well.
static NSMutableDictionary *book(void) {
    if (!gone) {
        NSDictionary *was = [NSUserDefaults.standardUserDefaults dictionaryForKey:kLeft];
        gone = was ? [was mutableCopy] : [NSMutableDictionary dictionary];
        asked = [NSMutableSet set];
    }
    return gone;
}
static void save(void) {
    if (gone.count > 400)                               // the oldest go
        for (NSString *key in [[gone keysSortedByValueUsingSelector:@selector(compare:)] subarrayWithRange:NSMakeRange(0, gone.count - 300)]) [gone removeObjectForKey:key];
    [NSUserDefaults.standardUserDefaults setObject:gone.copy forKey:kLeft];
}
static double when(NSString *key) {
    if (!key) return 0;
    @synchronized (kLeft) { return [book()[key] doubleValue]; }
}
void PVLeftAsked(NSArray *histories) {
    if (![histories isKindOfClass:NSArray.class]) return;
    int count = 0;
    @synchronized (kLeft) {
        book();
        [asked removeAllObjects];
        for (id entity in histories) {
            NSString *key = keyFor(told(entity, @"threadid"));
            if (!key) continue;
            double at = NSDate.date.timeIntervalSince1970;
            if ([entity respondsToSelector:NSSelectorFromString(@"ts")])       // the phone's clock may run behind the server's
                at = MAX(at, seconds((double)((long long (*)(id, SEL))objc_msgSend)(entity, NSSelectorFromString(@"ts"))));
            gone[key] = @(at);
            [asked addObject:key];
            count++;
        }
        if (count) save();
    }
    if (count) PVLog(@"left groups: %d deleted by hand", count);
}
void PVLeftUndone(void) {
    @synchronized (kLeft) {
        book();
        if (!asked.count) return;
        for (NSString *key in asked) [gone removeObjectForKey:key];
        [asked removeAllObjects];
        save();
    }
    PVLog(@"left groups: undone");
}
void PVLeftDeleted(NSString *threadId) {
    NSString *key = keyFor(threadId);
    if (!key || sweeping) return;
    @synchronized (kLeft) {
        book()[key] = @(MAX([book()[key] doubleValue], NSDate.date.timeIntervalSince1970));
        [asked removeObject:key];
        save();
    }
}
BOOL PVLeftStale(id groupEntity, double leaveTime) {
    id number = told(groupEntity, @"groupId");
    NSString *key = number ? keyFor([NSString stringWithFormat:@"leaved_%@", number]) : nil;
    double deleted = when(key);
    if (deleted <= 0 || seconds(leaveTime) > deleted) return NO;
    PVLog(@"left groups: told again of one already deleted, %.0f min before that", (deleted - seconds(leaveTime)) / 60);
    return YES;
}
BOOL PVLeftHides(id entity) {
    static BOOL can; static dispatch_once_t once;
    dispatch_once(&once, ^{ can = [NSClassFromString(@"InboxEntity") instancesRespondToSelector:NSSelectorFromString(@"ts")]; });
    @synchronized (kLeft) { if (!book().count) return NO; }
    if (!can || ![entity isKindOfClass:NSClassFromString(@"InboxEntity")]) return NO;
    double deleted = when(keyFor(told(entity, @"threadid")));
    if (deleted <= 0) return NO;
    return seconds((double)((long long (*)(id, SEL))objc_msgSend)(entity, NSSelectorFromString(@"ts"))) <= deleted;
}
static void sweep(int round) {
    id groups = told(NSClassFromString(@"LeaveGroupDataManager"), @"sharedInstance"), inbox = told(NSClassFromString(@"InboxDataManager"), @"sharedInboxDataManager");
    SEL take = NSSelectorFromString(@"deleteLeavedGroupWithThreadId:"), find = NSSelectorFromString(@"getLeavedGroupWithThreadId:"), row = NSSelectorFromString(@"getInboxEntityByUserId:messageType:"), time = NSSelectorFromString(@"leavetime");
    if (![groups respondsToSelector:take] || ![groups respondsToSelector:find] || ![inbox respondsToSelector:row]) return;
    NSDictionary *all; NSSet *waiting;
    @synchronized (kLeft) { all = book().copy; waiting = asked.copy; }
    int kept = 0, listed = 0;
    for (NSString *key in all) {
        if ([waiting containsObject:key]) continue;     // may still be undone
        NSString *thread = key.lastPathComponent;
        if (![keyFor(thread) isEqualToString:key]) continue;       // another account's
        id group = ((id (*)(id, SEL, id))objc_msgSend)(groups, find, thread), entity = ((id (*)(id, SEL, id, long long))objc_msgSend)(inbox, row, thread, 1);
        if (!group && !entity) continue;
        if ([group respondsToSelector:time] && seconds(((double (*)(id, SEL))objc_msgSend)(group, time)) > [all[key] doubleValue]) continue;   // left once more since
        if (entity && !PVLeftHides(entity)) continue;
        kept += group != nil; listed += entity != nil;
        sweeping = YES;
        @try { ((void (*)(id, SEL, id))objc_msgSend)(groups, take, thread); } @catch (NSException *e) { PVLog(@"left groups: %@", e.name); }
        sweeping = NO;
    }
    if (kept || listed) PVLog(@"left groups: round %d, %d still on record and %d still listed, taken away", round, kept, listed);
}
static NSString *const kTold = @"pvx.kicktold";        // account/thread : when the kick notice was shown
BOOL PVLeftKickToldBefore(id group) {
    id number = told(group, @"groupId");
    NSString *key = number ? keyFor([NSString stringWithFormat:@"leaved_%@", number]) : nil;
    if (!key) return NO;
    double join = 0;
    if ([group respondsToSelector:NSSelectorFromString(@"tsJoin")])
        join = seconds(((double (*)(id, SEL))objc_msgSend)(group, NSSelectorFromString(@"tsJoin")));
    @synchronized (kTold) {
        NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
        NSMutableDictionary *all = [[d dictionaryForKey:kTold] mutableCopy] ?: [NSMutableDictionary dictionary];
        double before = [all[key] doubleValue];
        if (before > 0 && join <= before) {
            PVLog(@"left groups: kick told before, kept quiet");
            return YES;
        }
        all[key] = @(MAX(NSDate.date.timeIntervalSince1970, join));
        if (all.count > 400)
            for (NSString *old in [[all keysSortedByValueUsingSelector:@selector(compare:)] subarrayWithRange:NSMakeRange(0, all.count - 300)]) [all removeObjectForKey:old];
        [d setObject:all forKey:kTold];
    }
    PVLog(@"left groups: kick shown once");
    return NO;
}
void PVLeftSweep(void) {
    static BOOL begun;
    @synchronized (kLeft) {
        if (begun || !book().count) return;
        begun = YES;
    }
    int round = 0;
    for (NSNumber *wait in @[ @2, @8, @30 ]) {
        int now = ++round;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ sweep(now); });
    }
}
