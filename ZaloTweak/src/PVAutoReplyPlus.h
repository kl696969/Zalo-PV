// SPDX-License-Identifier: GPL-3.0-or-later
// PVAutoReplyPlus — Auto trả lời tin nhắn riêng (1-1) theo mẫu từ khoá (đơn giản, độc lập với Tin nhắn vắng mặt),
// gồm đúng 5 mục: Bật/tắt, Khung giờ hoạt động, Delay lặp lại mỗi từ khoá, Độ trễ, Mẫu từ khoá (chữ + ảnh/video/tệp).
#import <UIKit/UIKit.h>

FOUNDATION_EXPORT NSString *const PVKeywordReplyKeyEnabled;     // BOOL, default NO
FOUNDATION_EXPORT NSString *const PVKeywordReplyKeyExclusive;   // BOOL, default YES (chặn bật đồng thời với Tin vắng mặt)
FOUNDATION_EXPORT NSString *const PVKeywordReplyKeyCooldownSec; // NSInteger, default 15 giây / cặp (người, mẫu)
FOUNDATION_EXPORT NSString *const PVKeywordReplyKeyDelaySec;    // NSInteger, default 2 giây
FOUNDATION_EXPORT NSString *const PVKeywordReplyKeyHoursOn;     // BOOL, default NO (tắt = trả lời 24/7)
FOUNDATION_EXPORT NSString *const PVKeywordReplyKeyHoursStart;  // NSInteger phút trong ngày (0..1439), default 480 (08:00)
FOUNDATION_EXPORT NSString *const PVKeywordReplyKeyHoursEnd;    // NSInteger phút trong ngày (0..1439), default 1320 (22:00)
FOUNDATION_EXPORT NSString *const PVKeywordReplyKeyHoursDays;   // NSArray<NSNumber *> weekday 1(CN)..7(T7)

@interface PVAutoReplyPlus : NSObject
+ (instancetype)shared;

@property (nonatomic, readonly) BOOL enabled;
@property (nonatomic, readonly) BOOL exclusiveWithAway;
@property (nonatomic, readonly) NSArray<NSString *> *recentLog;

/// Tắt Auto trả lời từ khoá và huỷ các tin đang chờ gửi.
- (void)disableKeywordReply;

/// Xử lý tin nhắn đến cho Auto trả lời (chỉ chat 1-1).
/// Trả về YES nếu đã khớp mẫu từ khoá và tự xử lý (để Tin vắng mặt không gửi chồng).
- (BOOL)handleIncomingChat:(id)chat;

/// Khớp tin nhắn đến (1-1) với danh sách mẫu từ khoá đang bật.
- (NSDictionary *)matchPlanForText:(NSString *)text senderName:(NSString *)senderName;

/// Gửi lần lượt text -> ảnh -> video -> file tới hội thoại 1-1 (KHÔNG gửi nhóm).
- (void)sendPlan:(NSDictionary *)plan
        toThread:(NSString *)thread
      completion:(void (^)(BOOL ok, NSString *summary))completion;

/// Chuỗi mô tả ngắn cho chức năng "Thử khớp một tin nhắn".
- (NSString *)previewForText:(NSString *)text;

/// Tóm tắt hiển thị bên phải mục menu Zalỏ Business.
- (NSString *)menuSummary;

/// Kiểm tra thời điểm hiện tại có nằm trong khung giờ hoạt động không.
- (BOOL)inActiveHours;

/// Tóm tắt khung giờ hoạt động.
- (NSString *)hoursSummary;

- (NSUInteger)templateCount;
- (NSUInteger)activeRuleCount;

/// Xoá bộ nhớ chống lặp từ khoá (khi bật lại tính năng).
- (void)forgetCooldowns;
@end

@interface PVAutoReplyPlus (UI)
/// Màn hình đơn giản (Bật tắt, Khung giờ, Delay lặp lại, Độ trễ, Mẫu từ khoá).
+ (UIViewController *)controller;
/// Kiểm tra tuỳ chọn chặn bật đồng thời trước khi bật Tin nhắn vắng mặt.
+ (void)checkCanEnableAwayFrom:(UIViewController *)from proceed:(void (^)(BOOL canProceed))proceed;
@end
