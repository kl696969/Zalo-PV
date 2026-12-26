// SPDX-License-Identifier: GPL-3.0-or-later
// PVKeep — the photo, video or voice behind a message, for Chống thu hồi.
//
// A copy is set aside when the message arrives (a second name for Zalo's own file when it
// is already on the phone, a download through Zalo otherwise). When the sender recalls the
// message, the copy moves to the archive; if there is none yet, the address noted on
// arrival is tried once more.
#import <UIKit/UIKit.h>

extern NSString *const PVKeepKeyMode;   // NSInteger, see PVKeepMode

typedef NS_ENUM(NSInteger, PVKeepMode) {
    PVKeepSmart = 0,     // photos and voice on any network, video up to 40 MB on Wi-Fi
    PVKeepWifi = 1,      // everything on Wi-Fi only
    PVKeepNone = 2,      // nothing in advance
};

@interface PVKeep : NSObject
/// {id, kind, ext, url, path, bytes}: plain values only, nil when the message is no media.
+ (NSDictionary *)describe:(id)chatEntity;
/// "Ảnh", "Video", "Tin thoại"… for a description.
+ (NSString *)labelOf:(NSDictionary *)media;
/// Looks at the network from now on, so that the first message does not find it unknown.
+ (void)start;
/// The server Zalo takes sticker pictures from; empty when it does not say.
+ (NSString *)stickerHost;
/// A message has just arrived or come into view: set its file aside, once.
+ (void)arrived:(id)chatEntity media:(NSDictionary *)media;
/// A file the notification extension saved while Zalo was closed; it moves in with the others.
+ (void)adopt:(NSURL *)file media:(NSDictionary *)media;
/// The file behind a message as it is on the phone now, fetched when it is not. done runs
/// on the main thread with a copy in the temporary folder, or nil.
+ (void)copyOf:(id)chatEntity media:(NSDictionary *)media named:(NSString *)name done:(void (^)(NSURL *file))done;
/// The message was recalled. done gets the file's name in the archive, or nil. Any queue.
+ (void)recalled:(NSDictionary *)media done:(void (^)(NSString *file))done;
/// Where a file of the archive is, nil when it is gone.
+ (NSURL *)fileNamed:(NSString *)name;
/// Small picture for the list; done is called on the main thread, maybe with nil.
+ (void)thumbnailFor:(NSString *)name kind:(NSString *)kind done:(void (^)(UIImage *image))done;
/// Deletes archive files not named in the set, and copies past their time.
+ (void)tidyKeeping:(NSSet<NSString *> *)names;
/// Deletes everything set aside or kept.
+ (void)clear;
/// Bytes on the phone; not for the main thread.
+ (unsigned long long)bytesUsed;
/// Shows a photo or video, or plays a voice message.
+ (void)show:(NSURL *)file kind:(NSString *)kind title:(NSString *)title subtitle:(NSString *)subtitle from:(UIViewController *)vc;
@end
