// SPDX-License-Identifier: GPL-3.0-or-later
// Shared by the app tweak and the notification extension.
#import <Foundation/Foundation.h>

// Zalo's own promotions, judged by the sender line only, never by what was said.
static inline BOOL PVIsPromoTitle(NSString *title) {
	NSString *t = [title.lowercaseString stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
	if (t.length < 4 || t.length > 16) return NO;
	// News and clips that Media Box pushes on its own.
	if ([@[ @"zalo video", @"báo mới", @"bao moi", @"baomoi", @"zing mp3", @"zing news", @"znews" ] containsObject:t]) return YES;
	unichar first = [t characterAtIndex:0];
	BOOL zed = first == 'z' || first == 0x0225 || first == 0x0291 || first == 0x01B6;
	if ([t hasPrefix:@"zalo "]) t = [t substringFromIndex:5];
	else if (zed) t = [[t substringFromIndex:1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
	else return NO;
	return [@[ @"style", @"sticker", @"stickers", @"business", @"cloud" ] containsObject:t];
}

// What Zalo's server writes when the words of a push are locked and only Zalo's own
// extension could open them: "Bạn có tin nhắn mới", "Bạn có thông báo mới". Matched whole,
// so a real short message ("Bạn có rảnh không?") is never taken for one.
static inline BOOL PVIsGenericNotice(NSString *body) {
	NSString *t = [body stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
	// Zalo ends some of its texts with an invisible character.
	t = [[t componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\u200b\u200c\u200d\u2060\ufeff"]] componentsJoinedByString:@""];
	t = [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
	if (!t.length) return YES;
	if (t.length > 60) return NO;
	return [t.precomposedStringWithCanonicalMapping rangeOfString:
	    @"^((bạn )?(có|nhận được|vừa nhận được) )?((\\d+|một) )?(tin nhắn|thông báo) mới( từ zalo)?[.!…]?$"
	    @"|^(you have )?((a|\\d+) )?new (message|notification)s?[.!…]?$"
	    options:NSRegularExpressionSearch | NSCaseInsensitiveSearch].location != NSNotFound;
}
