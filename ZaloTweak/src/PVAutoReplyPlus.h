// SPDX-License-Identifier: GPL-3.0-or-later
// PVAutoReplyPlus — Auto trả lời tin nhắn riêng (1-1) theo từ khoá (độc lập với Tin nhắn vắng mặt),
// hỗ trợ bộ mẫu tin nhắn tái sử dụng kèm đính kèm Ảnh, Video và Tệp (File).
#import <UIKit/UIKit.h>

FOUNDATION_EXPORT NSString *const PVKeywordReplyKeyEnabled;        // BOOL, default NO
FOUNDATION_EXPORT NSString *const PVKeywordReplyKeyExclusive;      // BOOL, default YES (chặn bật đồng thời với Tin vắng mặt)
FOUNDATION_EXPORT NSString *const PVKeywordReplyKeyOnlyBackground; // BOOL, default NO (tắt = trả lời 24/7)
FOUNDATION_EXPORT NSString *const PVKeywordReplyKeyCooldownSec;    // NSInteger, default 15 giây / cặp (người, luật)
FOUNDATION_EXPORT NSString *const PVKeywordReplyKeyDelaySec;       // NSInteger, default 2 giây

@interface PVAutoReplyPlus : NSObject
+ (instancetype)shared;

@property (nonatomic, readonly) BOOL enabled;
@property (nonatomic, readonly) BOOL exclusiveWithAway;
@property (nonatomic, readonly) NSArray<NSString *> *recentLog;

/// Tắt Auto trả lời từ khoá và huỷ các tin đang chờ gửi.
- (void)disableKeywordReply;

/// Xử lý tin nhắn đến cho tính năng Auto trả lời từ khoá (chỉ chat 1-1).
/// Trả về YES nếu đã khớp từ khoá và tự xử lý (để Tin vắng mặt không gửi chồng lên).
/// Trả về NO nếu tắt, tin nhóm, tin của mình, hoặc không khớp từ khoá.
- (BOOL)handleIncomingChat:(id)chat;

/// Khớp tin nhắn đến (1-1) với bộ luật từ khoá đang bật.
/// Trả về nil nếu không khớp từ khoá nào (KHÔNG gửi tin vắng mặt).
/// Plan dict: { sig, ruleId, label, text, attachments: [ {id,kind,name,relPath,assetId,size} ] }.
- (NSDictionary *)matchPlanForText:(NSString *)text senderName:(NSString *)senderName;

/// Gửi lần lượt text -> ảnh -> video -> file tới hội thoại 1-1 (KHÔNG gửi nhóm).
- (void)sendPlan:(NSDictionary *)plan
        toThread:(NSString *)thread
      completion:(void (^)(BOOL ok, NSString *summary))completion;

/// Chuỗi mô tả ngắn cho chức năng "Thử khớp một tin nhắn".
- (NSString *)previewForText:(NSString *)text;

/// Tóm tắt hiển thị bên phải mục menu Zalỏ Business.
- (NSString *)menuSummary;

/// Số lượng luật đang bật / tổng số mẫu.
- (NSUInteger)templateCount;
- (NSUInteger)activeRuleCount;

/// Xoá bộ nhớ chống lặp từ khoá (khi bật lại tính năng).
- (void)forgetCooldowns;
@end

@interface PVAutoReplyPlus (UI)
/// Màn hình quản lý độc lập (Cài đặt từ khoá, Bộ mẫu, Luật từ khoá, Thử nghiệm & Nhật ký).
+ (UIViewController *)controller;
/// Kiểm tra tuỳ chọn chặn bật đồng thời trước khi bật Tin nhắn vắng mặt.
+ (void)checkCanEnableAwayFrom:(UIViewController *)from proceed:(void (^)(BOOL canProceed))proceed;
@end
