// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
#import "PVArt.h"

// Inside the dylib, for those who put only the dylib into their own IPA.
__asm__(".section __DATA,__pvart\n.p2align 4\n.globl _pv_art\n_pv_art:\n.incbin \"" PV_ART "\"\n.globl _pv_art_end\n_pv_art_end:\n.byte 0\n.text\n");
extern const unsigned char pv_art[], pv_art_end[];

typedef struct { char name[32]; uint32_t at, size; } Entry;
NSData *PVArtData(NSString *name) {
    static NSDictionary<NSString *, NSData *> *all; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *found = [NSMutableDictionary dictionary];
        uint32_t count = 0;
        size_t whole = (size_t)(pv_art_end - pv_art);
        if (whole > 8 && !memcmp(pv_art, "PVA1", 4)) memcpy(&count, pv_art + 4, 4);
        size_t body = 8 + (size_t)count * sizeof(Entry);
        for (uint32_t i = 0; i < count && body <= whole; i++) {
            Entry e; memcpy(&e, pv_art + 8 + i * sizeof(Entry), sizeof e);
            e.name[31] = 0;
            if (body + (size_t)e.at + e.size > whole) break;
            found[@(e.name)] = [NSData dataWithBytesNoCopy:(void *)(pv_art + body + e.at) length:e.size freeWhenDone:NO];
        }
        all = found;
    });
    return name ? all[name] : nil;
}
UIImage *PVArt(NSString *name) {
    static NSCache<NSString *, UIImage *> *kept; static dispatch_once_t once;
    dispatch_once(&once, ^{ kept = [NSCache new]; kept.countLimit = 120; });
    UIImage *image = [kept objectForKey:name];
    if (image) return image;
    NSData *data = PVArtData(name);
    image = data ? [UIImage imageWithData:data scale:3] : nil;
    if (@available(iOS 15.0, *)) image = [image imageByPreparingForDisplay] ?: image;
    if (image) [kept setObject:image forKey:name];
    return image;
}
