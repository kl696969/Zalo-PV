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

NSURL *PVLogFile(void) {
    NSURL *docs = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *dir = [docs URLByAppendingPathComponent:@"PVCallRecords" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir URLByAppendingPathComponent:@"pvzalo.log"];
}

static NSURL *PVOldLogFile(void) { return [PVLogFile().URLByDeletingLastPathComponent URLByAppendingPathComponent:@"pvzalo-cu.log"]; }

void PVLog(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *line = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSLog(@"[PVZalo] %@", line);
    static dispatch_queue_t q; static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("pv.log", DISPATCH_QUEUE_SERIAL); });
    NSString *stamped = [NSString stringWithFormat:@"%@ %@\n", [NSDate date], line];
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
NSString *PVLogText(void) {
    NSMutableString *out = [NSMutableString string];
    readInto(PVOldLogFile(), out);
    readInto(PVLogFile(), out);
    return out;
}
