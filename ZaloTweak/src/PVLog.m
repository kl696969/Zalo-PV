// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
//
// This program is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later
// version. See the LICENSE file at the root of this repository.

#import "PVLog.h"
#include <fcntl.h>
#include <unistd.h>
#include <time.h>

NSURL *PVLogFile(void) {
    NSURL *docs = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *dir = [docs URLByAppendingPathComponent:@"PVCallRecords" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir URLByAppendingPathComponent:@"pvzalo.log"];
}

static NSURL *PVOldLogFile(void) { return [PVLogFile().URLByDeletingLastPathComponent URLByAppendingPathComponent:@"pvzalo-cu.log"]; }

NSString *PVLogStamp(NSDate *date) {
    time_t seconds = (time_t)date.timeIntervalSince1970;
    struct tm t;
    gmtime_r(&seconds, &t);
    return [NSString stringWithFormat:@"%04d-%02d-%02d %02d:%02d:%02d +0000",
            t.tm_year + 1900, t.tm_mon + 1, t.tm_mday, t.tm_hour, t.tm_min, t.tm_sec];
}

// The export only lets known lines out, yet the file itself lay in the app's folder with names
// of chats in it. Numbers long enough to be an account, a chat or a message are not kept.
static NSString *scrubbed(NSString *line) {
    const char *c = line.UTF8String;
    int run = 0; BOOL look = NO;
    for (const char *p = c; p && *p && !look; p++) {
        BOOL hex = (*p >= '0' && *p <= '9') || (*p >= 'a' && *p <= 'f') || (*p >= 'A' && *p <= 'F');
        run = hex ? run + 1 : 0;
        look = run >= 9 || *p == '@' || (*p == ':' && p[1] == '/' && p[2] == '/');
    }
    if (!look) return line;
    static NSArray<NSArray *> *rules; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *made = [NSMutableArray array];
        for (NSArray *rule in @[ @[ @"(https?://[^/\\s?#]+)[^\\s]*", @"$1/…" ], @[ @"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\\.[A-Za-z0-9-]+)+", @"<email>" ],
                                 @[ @"(?<![0-9A-Za-z+x])(?=[a-f]*[0-9])[0-9a-f]{16,}(?![0-9A-Za-z])", @"<mã>" ], @[ @"(?<![=x0-9A-Fa-f-])[0-9]{9,}", @"<số>" ] ]) {
            NSRegularExpression *rx = [NSRegularExpression regularExpressionWithPattern:rule[0] options:0 error:nil];
            if (rx) [made addObject:@[ rx, rule[1] ]];
        }
        rules = made;
    });
    for (NSArray *rule in rules)
        line = [(NSRegularExpression *)rule[0] stringByReplacingMatchesInString:line options:0 range:NSMakeRange(0, line.length) withTemplate:rule[1]];
    return line;
}
// What earlier versions wrote down goes, once.
static void forgetOld(void) {
    static NSString *const key = @"pv.log.scrubbed";
    if ([NSUserDefaults.standardUserDefaults boolForKey:key]) return;
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:key];
    [NSFileManager.defaultManager removeItemAtURL:PVLogFile() error:nil];
    [NSFileManager.defaultManager removeItemAtURL:PVOldLogFile() error:nil];
}

void PVLog(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *line = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    line = scrubbed(line);
    NSLog(@"[PVZalo] %@", line);
    static dispatch_queue_t q; static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("pv.log", DISPATCH_QUEUE_SERIAL); dispatch_async(q, ^{ forgetOld(); }); });
    // A date written as is follows the phone's own clock setting: "3:44:49 CH" on a phone
    // set to twelve hours. The export did not know that shape and left every line out.
    NSString *stamped = [NSString stringWithFormat:@"%@ %@\n", PVLogStamp(NSDate.date), line];
    dispatch_async(q, ^{
        NSURL *log = PVLogFile();
        NSDictionary *attrs = [NSFileManager.defaultManager attributesOfItemAtPath:log.path error:nil];
        // Full: the last stretch stays readable beside the new one. It used to be thrown
        // away, and a log sent right after that had nothing in it.
        if ([attrs fileSize] > 1024 * 1024) rename(log.fileSystemRepresentation, PVOldLogFile().fileSystemRepresentation);
        NSData *bytes = [stamped dataUsingEncoding:NSUTF8StringEncoding];
        int fd = open(log.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0644);
        if (fd < 0) return;
        (void)write(fd, bytes.bytes, bytes.length);
        close(fd);
    });
}

// Line by line: when the app is ended in the middle of a write, that one line is
// damaged. Read in one piece, it made the whole log unreadable.
static void readInto(NSURL *file, NSMutableString *out) {
    NSData *all = [NSData dataWithContentsOfURL:file options:NSDataReadingMappedIfSafe error:nil];
    const char *p = all.bytes, *end = p + all.length;
    while (p && p < end) {
        const char *stop = memchr(p, '\n', (size_t)(end - p)) ?: end;
        NSString *line = [[NSString alloc] initWithBytes:p length:(NSUInteger)(stop - p) encoding:NSUTF8StringEncoding];
        if (line.length) { [out appendString:line]; [out appendString:@"\n"]; }
        p = stop + 1;
    }
}
NSString *PVLogRead(NSURL *file) {
    NSMutableString *out = [NSMutableString string];
    if (file) readInto(file, out);
    return out;
}
NSString *PVLogText(void) {
    NSMutableString *out = [NSMutableString string];
    readInto(PVOldLogFile(), out);
    readInto(PVLogFile(), out);
    return out;
}
