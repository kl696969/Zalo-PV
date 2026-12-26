// SPDX-License-Identifier: GPL-3.0-or-later
// Which answer belongs to a message. Foundation only, so it can be tried on any computer.
// Copyright (C) 2026 iOSVN.
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, PVReplyHow) { PVReplyContains = 0, PVReplyWhole = 1, PVReplyStarts = 2 };

// " chu thuong khong dau ": words only, one space between them and at both ends, so that
// a keyword is found as whole words.
static inline NSString *PVReplyFold(NSString *s) {
    NSString *f = [[s ?: @"" stringByFoldingWithOptions:NSDiacriticInsensitiveSearch | NSCaseInsensitiveSearch | NSWidthInsensitiveSearch
                                                 locale:[NSLocale localeWithLocaleIdentifier:@"vi_VN"]] lowercaseString];
    f = [f stringByReplacingOccurrencesOfString:@"đ" withString:@"d"];
    NSMutableString *out = [NSMutableString stringWithString:@" "];
    BOOL space = YES;
    for (NSUInteger i = 0; i < f.length; i++) {
        unichar c = [f characterAtIndex:i];
        if ([NSCharacterSet.alphanumericCharacterSet characterIsMember:c]) { [out appendFormat:@"%C", c]; space = NO; }
        else if (!space) { [out appendString:@" "]; space = YES; }
    }
    if (!space) [out appendString:@" "];
    return out;
}
static inline NSArray<NSDictionary *> *PVReplyFiles(NSDictionary *rule) {
    NSMutableArray *out = [NSMutableArray array];
    id all = [rule isKindOfClass:NSDictionary.class] ? rule[@"files"] : nil;
    if ([all isKindOfClass:NSArray.class]) for (id one in all) if ([one isKindOfClass:NSDictionary.class]) [out addObject:one];
    return out;
}
static inline NSString *PVReplyText(NSDictionary *rule) { id t = rule[@"text"]; return [t isKindOfClass:NSString.class] ? t : @""; }

/// The answer that fits best, nil for none: a whole message before its beginning, that before a
/// word somewhere in it, and then the longer keyword. One switched off or with nothing to send is passed over.
static inline NSDictionary *PVReplyFind(NSArray *rules, NSString *text) {
    NSString *msg = PVReplyFold([text substringToIndex:MIN(text.length, (NSUInteger)4096)]);
    NSDictionary *best = nil; NSUInteger most = 0;
    if (msg.length <= 2) return nil;
    for (NSDictionary *rule in rules) {
        if (![rule isKindOfClass:NSDictionary.class] || [rule[@"off"] boolValue]) continue;
        if (!PVReplyText(rule).length && !PVReplyFiles(rule).count) continue;
        id words = rule[@"keywords"];
        if (![words isKindOfClass:NSString.class]) continue;
        NSInteger how = [rule[@"match"] integerValue];
        for (NSString *k in [words componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@",;\n"]]) {
            NSString *key = PVReplyFold(k);
            if (key.length <= 2) continue;
            BOOL fits = how == PVReplyWhole ? [msg isEqualToString:key] : how == PVReplyStarts ? [msg hasPrefix:key] : [msg containsString:key];
            NSUInteger worth = key.length + (how == PVReplyWhole ? 20000 : how == PVReplyStarts ? 10000 : 0);
            if (fits && worth > most) { best = rule; most = worth; }
        }
    }
    return best;
}
