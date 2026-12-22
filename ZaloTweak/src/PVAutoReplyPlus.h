// SPDX-License-Identifier: GPL-3.0-or-later
// PVAutoReplyPlus — Tự động trả lời tin nhắn riêng (1-1) theo từ khoá,
// hỗ trợ bộ mẫu tin nhắn tái sử dụng kèm đính kèm Ảnh, Video và Tệp (File).
#import <UIKit/UIKit.h>

FOUNDATION_EXPORT NSString *const PVReplyKeyKeywordOnly;   // BOOL, default NO: chỉ trả lời khi khớp từ khoá

@interface PVAutoReplyPlus : NSObject
+ (instancetype)shared;

/// Khớp tin nhắn đến (1-1) với bộ luật từ khoá đang bật.
/// Trả về nil nếu không gửi (ví dụ đang bật chế độ chỉ trả lời khi khớp từ khoá).
/// Plan dict: { sig, label, text, attachments: [ {id,kind,name,relPath,assetId,size} ] }.
- (NSDictionary *)matchPlanForText:(NSString *)text senderName:(NSString *)senderName;

/// Gửi lần lượt text -> ảnh -> video -> file tới hội thoại 1-1 (KHÔNG gửi nhóm).
- (void)sendPlan:(NSDictionary *)plan
        toThread:(NSString *)thread
      completion:(void (^)(BOOL ok, NSString *summary))completion;

/// Chuỗi mô tả ngắn cho chức năng "Thử với một tin nhắn".
- (NSString *)previewForText:(NSString *)text;

/// Số lượng luật đang bật / tổng số mẫu (để hiển thị phụ đề ngoài menu).
- (NSUInteger)templateCount;
- (NSUInteger)activeRuleCount;
@end

@interface PVAutoReplyPlus (UI)
/// Màn hình quản lý đầy đủ (Cài đặt, Mẫu tin nhắn, Luật từ khoá, Kiểm tra & Nhật ký).
+ (UIViewController *)controller;
@end
