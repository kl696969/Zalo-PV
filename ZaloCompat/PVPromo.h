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

// An advertisement from an Official Account, by its words. Asked only about accounts known to be
// one, never about a person. One word of an order, a payment, a code or an appointment and it is
// none, whatever else it says: missing an advertisement costs nothing, missing such a message may.
static inline BOOL PVIsAdText(NSString *text) {
	NSString *t = [[text substringToIndex:MIN(text.length, (NSUInteger)2000)] precomposedStringWithCanonicalMapping].lowercaseString;
	if (t.length < 6) return NO;
	for (NSString *w in @[ @"otp", @"mã xác", @"mã giao dịch", @"mã đơn", @"mã vé", @"xác thực", @"xác minh", @"xác nhận", @"giao dịch", @"số dư", @"biến động", @"đơn hàng", @"vận đơn",
	                       @"giao hàng", @"kiện hàng", @"bưu phẩm", @"hoá đơn", @"hóa đơn", @"thanh toán", @"đến hạn", @"quá hạn", @"cước", @"đặt lịch", @"lịch hẹn", @"lịch khám", @"nhắc hẹn",
	                       @"kết quả", @"hồ sơ", @"bảo hành", @"vé máy bay", @"chuyến bay", @"check-in", @"đặt chỗ", @"đặt phòng", @"hợp đồng", @"cảnh báo", @"mật khẩu", @"đăng nhập",
	                       @"sự cố", @"cắt điện", @"tiền điện", @"tiền nước", @"học phí", @"phụ huynh", @"tiêm chủng", @"khiếu nại", @"phạt nguội", @"khẩn" ])
		if ([t containsString:w]) return NO;
	for (NSString *w in @[ @"ưu đãi", @"khuyến mãi", @"khuyến mại", @"giảm giá", @"giảm đến", @"giảm tới", @"giảm ngay", @"giảm sốc", @"giá sốc", @"voucher", @"flash sale", @"siêu sale", @"mega sale",
	                       @"săn deal", @"deal hot", @"quà tặng", @"có quà", @"nhận quà", @"quà giáng sinh", @"quà tết", @"tặng bạn", @"tặng ngay", @"tặng thêm", @"tặng kèm", @"mua ngay",
	                       @"mua 1 tặng", @"freeship", @"trúng thưởng", @"bốc thăm", @"quay số", @"vòng quay", @"black friday", @"đăng ký gói", @"đăng kí gói", @"tiết kiệm đến", @"tiết kiệm tới",
	                       @"uu dai", @"khuyen mai", @"giam gia" ])
		if ([t containsString:w]) return YES;
	return NO;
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
