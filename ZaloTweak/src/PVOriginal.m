// SPDX-License-Identifier: GPL-3.0-or-later
#import "PVOriginal.h"
#import "PVBook.h"
#import "PVBookUI.h"
#if !TARGET_OS_SIMULATOR
#import "PVLog.h"
#else
#define PVLog(...) do {} while (0)
#endif
#import <Photos/Photos.h>
#import <PhotosUI/PhotosUI.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <ImageIO/ImageIO.h>
#import <objc/runtime.h>
#import <objc/message.h>

@protocol PVAlbumConfig <NSObject>
+ (BOOL)canSendOriginal;
@end

@protocol PVDocumentTarget <NSObject>
- (void)didPickDocumentAtURLs:(NSArray<NSURL *> *)urls;
@end

// One private temporary directory per selection. PVPruneImports already
// removes old batches after uploads have had time to finish.
static NSURL *PVOriginalFolder(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *base = [fm URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *dir = [[base URLByAppendingPathComponent:@"PVImport" isDirectory:YES]
                  URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    return [fm createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil] ? dir : nil;
}

static void PVDiscardOriginals(NSURL *dir) {
    if (!dir || ![dir.URLByDeletingLastPathComponent.lastPathComponent isEqual:@"PVImport"] ||
        ![[NSUUID alloc] initWithUUIDString:dir.lastPathComponent]) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{
        [NSFileManager.defaultManager removeItemAtURL:dir error:nil];
    });
}

// Check the file signature without decoding or recompressing pixels. Retain
// the original extension where it matches, even for a provider's .tmp file.
static NSURL *PVStoreOriginal(NSURL *source, NSString *suggested, NSURL *folder, BOOL move) {
    if (!source.isFileURL || !folder) return nil;
    NSNumber *regular = nil, *size = nil;
    [source getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nil];
    [source getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    if (!regular.boolValue || !size.unsignedLongLongValue) return nil;
    CGImageSourceRef ref = CGImageSourceCreateWithURL((__bridge CFURLRef)source,NULL);
    if (!ref) return nil;
    NSString *uti = [(__bridge NSString *)CGImageSourceGetType(ref) copy];
    BOOL valid = CGImageSourceGetCount(ref) > 0 && CGImageSourceGetStatus(ref) == kCGImageStatusComplete;
    CFRelease(ref);
    UTType *type = uti ? [UTType typeWithIdentifier:uti] : nil;
    if (!valid || ![type conformsToType:UTTypeImage]) return nil;
    NSString *name = (suggested.length ? suggested : source.lastPathComponent).lastPathComponent;
    NSString *ext = name.pathExtension;
    if (!ext.length || ![[UTType typeWithFilenameExtension:ext] isEqual:type]) ext = type.preferredFilenameExtension;
    if (!ext.length) return nil;
    NSString *stem = name.stringByDeletingPathExtension.precomposedStringWithCanonicalMapping;
    if (!stem.length || [stem hasPrefix:@"."] || [stem containsString:@":"] ||
        [stem rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound ||
        [stem lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 190) stem = @"Photo";
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *target = nil;
    for (NSUInteger n=1; n<=100; n++) {
        NSString *base = n == 1 ? stem : [NSString stringWithFormat:@"%@-%lu",stem,(unsigned long)n];
        target = [folder URLByAppendingPathComponent:[base stringByAppendingPathExtension:ext]];
        if (![fm fileExistsAtPath:target.path]) break;
    }
    BOOL ok = move ? [fm moveItemAtURL:source toURL:target error:nil] :
                     [fm copyItemAtURL:source toURL:target error:nil];
    if (!ok) return nil;
    NSNumber *written = nil;
    [target getResourceValue:&written forKey:NSURLFileSizeKey error:nil];
    return [size isEqual:written] ? target : nil;
}

@interface PVOriginal () <PHPickerViewControllerDelegate>
@property(nonatomic,weak) UIViewController *chat;
@property(nonatomic,copy) NSString *thread;
@property(nonatomic,strong) NSURL *folder;
@property(nonatomic,strong) NSMutableArray<NSURL *> *files;
@property(nonatomic,copy) NSArray<PHPickerResult *> *results;
@property(nonatomic,weak) UIAlertController *progress;
@property(nonatomic) BOOL cancelled, handedOff;
@property(nonatomic,strong) NSProgress *load;
@end

static char ownerKey;
@implementation PVOriginal
+ (BOOL)cloudAvailable {
    Class<PVAlbumConfig> config = NSClassFromString(@"ZCFPickerConfig");
    return [config respondsToSelector:@selector(canSendOriginal)] && [config canSendOriginal];
}
+ (NSInteger)albumQuality {
    // Never cache an entitlement across a change of account or plan.
    return [self cloudAvailable] ? 2 : 1;
}
static NSString *const PVFullKey = @"pv.photo.full";
+ (BOOL)fullPhotos {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    return [d objectForKey:PVFullKey] ? [d boolForKey:PVFullKey] : [d boolForKey:@"pv.photo.albumfiles"];   // the switch of 3.35.55
}
+ (void)setFullPhotos:(BOOL)on { [NSUserDefaults.standardUserDefaults setBool:on forKey:PVFullKey]; }

+ (PHPickerConfiguration *)pickerConfiguration {
    PHPickerConfiguration *config = [[PHPickerConfiguration alloc] initWithPhotoLibrary:PHPhotoLibrary.sharedPhotoLibrary];
    config.filter = PHPickerFilter.imagesFilter;
    config.selectionLimit = 10;
    config.selection = PHPickerConfigurationSelectionOrdered;
    config.preferredAssetRepresentationMode = PHPickerConfigurationAssetRepresentationModeCurrent;
    return config;
}

+ (void)offerFrom:(UIViewController *)chat {
    if (!chat || PVChat.current != chat || !chat.viewIfLoaded.window || chat.presentedViewController) {
        [PVBookUI toast:@"Hãy mở lại cuộc trò chuyện rồi chọn ảnh."]; return;
    }
    PVOriginal *job = [PVOriginal new];
    job.chat = chat;
    job.thread = PVChat.threadId;
    PHPickerConfiguration *config = [self pickerConfiguration];
    PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:config];
    picker.delegate = job;
    objc_setAssociatedObject(picker,&ownerKey,job,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [chat presentViewController:picker animated:YES completion:nil];
}

- (BOOL)sameChat {
    return self.chat && self.chat == PVChat.current && self.chat.viewIfLoaded.window &&
           (!self.thread.length || [self.thread isEqual:PVChat.threadId]);
}

- (void)dealloc {
    if (!_handedOff) PVDiscardOriginals(_folder);
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:^{
        if (!results.count) return;
        if (![self sameChat]) { [PVBookUI toast:@"Cuộc trò chuyện đã đổi. Chưa gửi ảnh."]; return; }
        self.folder = PVOriginalFolder();
        if (!self.folder) { [PVBookUI toast:@"Không đủ chỗ lưu tệp ảnh."]; return; }
        self.results = results;
        self.files = [NSMutableArray array];
        UIAlertController *progress = [UIAlertController alertControllerWithTitle:@"Chuẩn bị ảnh gốc"
            message:@"Đang đọc ảnh…" preferredStyle:UIAlertControllerStyleAlert];
        self.progress = progress;
        [progress addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
            self.cancelled = YES;
            [self.load cancel];
        }]];
        [self.chat presentViewController:progress animated:YES completion:^{ [self next]; }];
    }];
}

- (void)received:(NSURL *)url {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.load = nil;
        if (self.cancelled) return;
        if (!url || ![self sameChat]) {
            [self.progress dismissViewControllerAnimated:YES completion:^{
                [PVBookUI toast:url ? @"Cuộc trò chuyện đã đổi. Chưa gửi ảnh." :
                    @"Không đọc được ảnh. Kiểm tra iCloud hoặc dung lượng máy. Chưa gửi tệp nào."];
            }];
            return;
        }
        [self.files addObject:url];
        [self next];
    });
}

- (void)next {
    if (self.cancelled) return;
    NSUInteger i = self.files.count;
    if (i == self.results.count) {
        [self.progress dismissViewControllerAnimated:YES completion:^{ [self confirm]; }];
        return;
    }
    self.progress.message = [NSString stringWithFormat:@"Đang lấy ảnh %lu/%lu…",(unsigned long)i+1,(unsigned long)self.results.count];
    PHPickerResult *result = self.results[i];
    // Never request broader Photos permission. When the selected asset is
    // visible to PhotoKit, copy the original still resource directly.
    PHAuthorizationStatus status = [PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelReadWrite];
    if (result.assetIdentifier.length && (status == PHAuthorizationStatusAuthorized || status == PHAuthorizationStatusLimited)) {
        PHAsset *asset = [PHAsset fetchAssetsWithLocalIdentifiers:@[result.assetIdentifier] options:nil].firstObject;
        for (PHAssetResource *resource in (asset ? [PHAssetResource assetResourcesForAsset:asset] : @[])) {
            if (resource.type != PHAssetResourceTypePhoto) continue;
            NSURL *tmp = [self.folder URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
            PHAssetResourceRequestOptions *options = [PHAssetResourceRequestOptions new];
            options.networkAccessAllowed = YES;
            [PHAssetResourceManager.defaultManager writeDataForAssetResource:resource toFile:tmp options:options completionHandler:^(NSError *error) {
                [self received:error ? nil : PVStoreOriginal(tmp,resource.originalFilename,self.folder,YES)];
            }];
            return;
        }
    }
    // Never substitute a rendered copy or a preview for the camera master.
    [self.progress dismissViewControllerAnimated:YES completion:^{
        if (self.cancelled || ![self sameChat]) return;
        UIAlertController *warning = [UIAlertController alertControllerWithTitle:@"Chưa gửi ảnh nào"
            message:@"Không đọc được bản gốc của một ảnh. Kiểm tra quyền truy cập ảnh đã chọn trong Cài đặt hoặc chọn lại ảnh khác."
            preferredStyle:UIAlertControllerStyleAlert];
        [warning addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
        [warning addAction:[UIAlertAction actionWithTitle:@"Cài đặt" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [UIApplication.sharedApplication openURL:[NSURL URLWithString:UIApplicationOpenSettingsURLString] options:@{} completionHandler:nil];
        }]];
        [self.chat presentViewController:warning animated:YES completion:nil];
    }];
}

- (void)send {
    if (self.cancelled || self.handedOff || !self.files.count || ![self sameChat] || !self.thread.length ||
        ![self.chat respondsToSelector:@selector(didPickDocumentAtURLs:)]) {
        [PVBookUI toast:@"Không còn đúng cuộc trò chuyện. Chưa gửi tệp."]; return;
    }
    self.handedOff = YES;
    [(id<PVDocumentTarget>)self.chat didPickDocumentAtURLs:self.files.copy];
}

- (void)confirm {
    if (![self sameChat] || !self.files.count || self.cancelled) return;
    long long bytes = 0;
    for (NSURL *url in self.files) {
        NSNumber *size = nil;
        [url getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
        bytes += size.longLongValue;
    }
    NSString *count = [NSByteCountFormatter stringFromByteCount:bytes countStyle:NSByteCountFormatterCountStyleFile];
    BOOL direct = self.thread.length && [self.chat respondsToSelector:@selector(didPickDocumentAtURLs:)];
    NSString *title = direct ? [NSString stringWithFormat:@"Gửi %lu tệp ảnh đến %@?",(unsigned long)self.files.count,
        PVChat.displayName ?: @"cuộc trò chuyện này"] : @"Lưu ảnh vào Tệp";
    NSString *note = @"Dùng bản gốc trước khi cắt hoặc chỉnh sửa.";
    NSString *message = [NSString stringWithFormat:@"%@ · %@\n%@\nẢnh có thể chứa vị trí chụp. Live Photo chỉ gửi phần ảnh tĩnh.%@",
        count, self.files.count == 1 ? self.files.firstObject.lastPathComponent : @"Không nén lại", note,
        direct ? @"" : @"\nChat này chưa hỗ trợ gửi trực tiếp. Sau khi lưu, chọn Gửi tệp trong Zalo."];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:direct ? @"Gửi tệp" : @"Lưu vào Tệp" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        if (direct) { [self send]; return; }
        if (![self sameChat]) return;
        UIDocumentPickerViewController *export = [[UIDocumentPickerViewController alloc] initForExportingURLs:self.files asCopy:YES];
        objc_setAssociatedObject(export,&ownerKey,self,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self.chat presentViewController:export animated:YES completion:nil];
    }]];
    [self.chat presentViewController:alert animated:YES completion:nil];
}
@end
