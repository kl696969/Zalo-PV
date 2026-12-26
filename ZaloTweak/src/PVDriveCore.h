// SPDX-License-Identifier: GPL-3.0-or-later
// Names on Google Drive and the paths they stand for. Foundation only, so it can be tried anywhere.
#import <Foundation/Foundation.h>

static NSString *const PVDriveMark = @"zalopv1_";

/// "123/456/mp4/789.mp4", below Documents, as a name on Drive; nil when it is too long.
static inline NSString *PVDriveName(NSString *path) {
    NSData *raw = [path dataUsingEncoding:NSUTF8StringEncoding];
    if (!raw.length || raw.length > 600) return nil;
    NSString *b = [raw base64EncodedStringWithOptions:0];
    b = [[b stringByReplacingOccurrencesOfString:@"+" withString:@"-"] stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    return [PVDriveMark stringByAppendingString:[b stringByReplacingOccurrencesOfString:@"=" withString:@""]];
}
/// Back again. What Drive says is not trusted: only a plain path into this account's own
/// folder or into Files is taken, nothing that climbs out or lands elsewhere.
static inline NSString *PVDrivePath(NSString *name, NSString *uid) {
    if (![name isKindOfClass:NSString.class] || ![name hasPrefix:PVDriveMark] || !uid.length || name.length > 1000) return nil;
    NSString *b = [name substringFromIndex:PVDriveMark.length];
    b = [[b stringByReplacingOccurrencesOfString:@"-" withString:@"+"] stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    while (b.length % 4) b = [b stringByAppendingString:@"="];
    NSData *raw = [[NSData alloc] initWithBase64EncodedString:b options:0];
    NSString *path = raw.length ? [[NSString alloc] initWithData:raw encoding:NSUTF8StringEncoding] : nil;
    if (!path.length || memchr(raw.bytes, 0, raw.length) || [path containsString:@"\\"]) return nil;
    NSArray<NSString *> *parts = [path componentsSeparatedByString:@"/"];
    for (NSString *p in parts) if (!p.length || [p hasPrefix:@"."]) return nil;
    BOOL own = [parts[0] isEqualToString:uid] && parts.count == 4, file = [parts[0] isEqualToString:@"Files"] && parts.count == 3;
    if (!own && !file) return nil;
    if (file && [parts[2] caseInsensitiveCompare:@"metadata.plist"] == NSOrderedSame) return nil;
    return path;
}
/// "video", "voice" or nil, by the ending.
static inline NSString *PVDriveKind(NSString *path) {
    NSString *e = path.pathExtension.lowercaseString;
    if ([@[ @"mp4", @"mov", @"m4v" ] containsObject:e]) return @"video";
    if ([@[ @"amr", @"aac", @"m4a", @"mp3", @"opus", @"caf", @"wav" ] containsObject:e]) return @"voice";
    return nil;
}
