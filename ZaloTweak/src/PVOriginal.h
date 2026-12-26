// SPDX-License-Identifier: GPL-3.0-or-later
#import <UIKit/UIKit.h>

@interface PVOriginal : NSObject
+ (BOOL)cloudAvailable;
+ (NSInteger)albumQuality;
/// "Ép gửi ảnh gốc": photos go out as photos, with every pixel and next to no compression.
/// Zalo's HD shrinks them to 2560 pixels first; see the photo exporter's hooks in Tweak.xm.
@property(class,nonatomic) BOOL fullPhotos;
+ (void)offerFrom:(UIViewController *)chat;
@end
