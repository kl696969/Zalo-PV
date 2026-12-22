// SPDX-License-Identifier: GPL-3.0-or-later
// PVDriveMediaSync — Mở rộng chức năng sao lưu & khôi phục Google Drive gốc của Zalo
// để tự động sao lưu/khôi phục thêm Video, Tập tin và Tin nhắn thoại.
#import <Foundation/Foundation.h>

@interface PVDriveMediaSync : NSObject
+ (instancetype)shared;

/// Cài đặt các hook tích hợp vào CloudDBMediaSyncManager, ChatEntity, ZAChatFileManager, ZAVideoPlayingCache.
- (void)start;

/// Đồng bộ tải lên các Video, Tập tin, Tin nhắn thoại chưa có trên Google Drive.
- (void)triggerBackupWithManager:(id)mediaMgr;

/// Chỉ chạy backup nếu đang rảnh và không vừa mới chạy trong khoảng cooldown.
- (void)triggerBackupIfIdleWithManager:(id)mediaMgr;

/// Tải về các Video, Tập tin, Tin nhắn thoại từ Google Drive về đúng thư mục Documents của Zalo.
- (void)triggerRestoreWithManager:(id)mediaMgr;

/// Xoá toàn bộ các tệp zpv1_ của module này trên Google Drive khi người dùng xoá bản sao lưu gốc.
- (void)deleteAllBackedUpMediaWithManager:(id)mediaMgr;

/// Chuỗi phụ ngắn gọn hiển thị thêm trong màn hình chi tiết sao lưu Google Drive của Zalo.
- (NSString *)statusSuffix;
@end
