// SPDX-License-Identifier: GPL-3.0-or-later
#import "PVTile.h"
#import "PVStyle.h"
#ifndef PV_STYLE_DEMO
#import "PVUtility.h"
#import "PVExtras.h"
#else
static BOOL PVXOwnCallWall(void) { return NO; }
#endif
#import "PVBookUI.h"
#import "PVCallGuard.h"
#if !TARGET_OS_SIMULATOR && !defined(PV_STYLE_DEMO)
#import "PVLog.h"
#endif

#import <AVFoundation/AVFoundation.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <PhotosUI/PhotosUI.h>
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>

typedef NS_ENUM(NSInteger, PVPhase) { PVIdle, PVIncoming, PVOutgoing, PVConnected };
typedef NS_ENUM(NSInteger, PVAsset) { PVRingingImage, PVConnectedImage, PVProfileImage, PVRingtone, PVWaiting, PVProfileMusic };
static NSString *const PVStyleActive = @"pv.style.active.v1";
static NSString *const PVStyleVolume = @"pv.style.volume.v1";
static NSString *const PVStyleOpacity = @"pv.style.opacity.v1";

static NSString *PVAssetTitle(PVAsset asset) {
    return @[@"Nền khi đổ chuông",@"Nền khi đang gọi",@"Ảnh bìa cá nhân",@"Nhạc chuông đến",@"Nhạc chờ gọi đi",@"Nhạc trên thẻ cá nhân"][asset];
}
static NSString *PVAssetKey(PVAsset asset) { return [NSString stringWithFormat:@"pv.style.item.%ld",(long)asset]; }

static NSURL *PVBundledTestSound(void) {
    return [NSBundle.mainBundle URLForResource:@"pv_test_ring" withExtension:@"mp3"];
}
static NSString *PVAssetExtKey(PVAsset asset) { return [NSString stringWithFormat:@"pv.style.ext.%ld",(long)asset]; }
static NSString *PVInferAudioExt(NSURL *url, NSData *data) {
    NSString *ext = url.pathExtension.lowercaseString;
    if ([ext isEqualToString:@"mp3"] || [ext isEqualToString:@"m4a"] || [ext isEqualToString:@"wav"] || [ext isEqualToString:@"caf"] || [ext isEqualToString:@"aiff"])
        return ext;
    if (data.length >= 12) {
        const uint8_t *b = data.bytes;
        if (memcmp(b, "ID3", 3) == 0 || (b[0] == 0xFF && (b[1] & 0xE0) == 0xE0)) return @"mp3";
        if (memcmp(b, "RIFF", 4) == 0) return @"wav";
        if (memcmp(b + 4, "ftyp", 4) == 0) return @"m4a";
        if (memcmp(b, "caff", 4) == 0) return @"caf";
    }
    return @"mp3";
}
static NSURL *PVLocalAsset(PVAsset asset) {
    NSURL *dir = [[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject
        URLByAppendingPathComponent:@"PVAppearance" isDirectory:YES];
    return [dir URLByAppendingPathComponent:@[@"ring.jpg",@"talk.jpg",@"cover.jpg",@"ring.audio",@"wait.audio",@"profile.audio"][asset]];
}
static NSURL *PVPlayableAudioURL(PVAsset asset) {
    if (asset < PVRingtone) return nil;
    NSString *ext = [NSUserDefaults.standardUserDefaults stringForKey:PVAssetExtKey(asset)];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *dir = PVLocalAsset(asset).URLByDeletingLastPathComponent;
    NSString *base = asset == PVRingtone ? @"ring" : (asset == PVWaiting ? @"wait" : @"profile");
    if (ext.length) {
        NSURL *typed = [dir URLByAppendingPathComponent:[NSString stringWithFormat:@"%@.%@", base, ext]];
        if ([fm fileExistsAtPath:typed.path]) return typed;
    }
    NSURL *raw = PVLocalAsset(asset);
    if (![fm fileExistsAtPath:raw.path]) return nil;
    NSData *data = [NSData dataWithContentsOfURL:raw options:NSDataReadingMappedIfSafe error:nil];
    if (!data.length) return nil;
    NSString *guessed = PVInferAudioExt(nil, data);
    NSURL *typed = [dir URLByAppendingPathComponent:[NSString stringWithFormat:@"%@.%@", base, guessed]];
    if ([data writeToURL:typed options:NSDataWritingAtomic|NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil]) {
        [NSUserDefaults.standardUserDefaults setObject:guessed forKey:PVAssetExtKey(asset)];
        return typed;
    }
    return raw;
}
static NSURL *PVLocalVideo(PVAsset asset) {
    if (asset != PVRingingImage && asset != PVConnectedImage) return nil;
    return [PVLocalAsset(asset).URLByDeletingPathExtension URLByAppendingPathExtension:@"mp4"];
}
static NSString *PVAssetName(PVAsset asset) {
    NSString *name = [NSUserDefaults.standardUserDefaults stringForKey:PVAssetKey(asset)];
    NSURL *vid = PVLocalVideo(asset);
    BOOL hasFile = [NSFileManager.defaultManager fileExistsAtPath:PVLocalAsset(asset).path] ||
                   (vid && [NSFileManager.defaultManager fileExistsAtPath:vid.path]);
    return name.length && hasFile ? name : nil;
}
static float PVStyleSetting(NSString *key, float fallback, float max) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    return [d objectForKey:key] ? MIN(max,MAX(0,[d floatForKey:key])) : fallback;
}
static UIImage *PVStylePicture(NSURL *file, NSInteger max) {
    if (!file.isFileURL) return nil;
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)file,NULL);
    if (!src) return nil;
    NSDictionary *options = @{(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
        (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform:@YES,
        (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize:@(max),
        (__bridge NSString *)kCGImageSourceShouldCacheImmediately:@YES};
    CGImageRef cg = CGImageSourceCreateThumbnailAtIndex(src,0,(__bridge CFDictionaryRef)options);
    CFRelease(src);
    if (!cg) return nil;
    UIImage *image = [UIImage imageWithCGImage:cg];
    CGImageRelease(cg);
    return image;
}
static AVAudioPlayer *PVLoadPlayer(NSURL *url) {
    if (!url.isFileURL) return nil;
    NSNumber *bytes = nil;
    if (![url getResourceValue:&bytes forKey:NSURLFileSizeKey error:nil] || !bytes.unsignedLongLongValue ||
        bytes.unsignedLongLongValue > 40ULL*1024*1024) return nil;
    NSData *data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:nil];
    AVAudioPlayer *player = data ? [[AVAudioPlayer alloc] initWithData:data error:nil] : nil;
    return isfinite(player.duration) && player.duration > 0 ? player : nil;
}
// ---- Sounds ready to play ------------------------------------------------
// A chosen song usually starts with silence and has to be decoded first, which
// is heard as a late start. Keep a plain copy without the silence. The name holds
// the date of the song it came from, so a new song never plays the old copy.
static NSString *PVReadyBase(PVAsset asset) { return asset == PVRingtone ? @"ring-ready-" : @"wait-ready-"; }
static NSURL *PVReadyURL(PVAsset asset) {
    if (asset != PVRingtone && asset != PVWaiting) return nil;
    NSURL *raw = PVLocalAsset(asset);
    NSDate *made = nil;
    if (![raw getResourceValue:&made forKey:NSURLContentModificationDateKey error:nil] || !made) return nil;
    return [raw.URLByDeletingLastPathComponent URLByAppendingPathComponent:
            [NSString stringWithFormat:@"%@%.0f.caf", PVReadyBase(asset), made.timeIntervalSince1970 * 1000]];
}
static NSURL *PVReadySound(PVAsset asset) {
    NSURL *url = PVAssetName(asset).length ? PVReadyURL(asset) : nil;
    return url && [NSFileManager.defaultManager fileExistsAtPath:url.path] ? url : nil;
}
static BOOL PVWriteReady(NSURL *from, NSURL *to, double most) {
    AVAudioFile *in = [[AVAudioFile alloc] initForReading:from error:nil];
    AVAudioFormat *format = in.processingFormat;
    if (!in || in.length <= 0 || format.sampleRate < 8000 || format.isInterleaved) return NO;
    NSDictionary *plain = @{ AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @(format.sampleRate),
                             AVNumberOfChannelsKey: @(format.channelCount), AVLinearPCMBitDepthKey: @16,
                             AVLinearPCMIsFloatKey: @NO, AVLinearPCMIsBigEndianKey: @NO };
    AVAudioFile *out = [[AVAudioFile alloc] initForWriting:to settings:plain commonFormat:format.commonFormat
                                              interleaved:NO error:nil];
    AVAudioPCMBuffer *part = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:32768];
    if (!out || !part) return NO;
    // The first sound that can be heard, looked for in the first five seconds.
    AVAudioFramePosition start = 0, limit = MIN(in.length, (AVAudioFramePosition)(5 * format.sampleRate));
    BOOL heard = NO;
    while (!heard && in.framePosition < limit) {
        AVAudioFramePosition at = in.framePosition;
        if (![in readIntoBuffer:part error:nil] || !part.frameLength) break;
        for (AVAudioFrameCount i = 0; i < part.frameLength && !heard; i++)
            for (AVAudioChannelCount c = 0; c < format.channelCount; c++)
                if (fabsf(part.floatChannelData[c][i]) > 0.006f) { heard = YES; start = at + i; break; }
    }
    in.framePosition = heard ? MAX(0, start - (AVAudioFramePosition)(0.01 * format.sampleRate)) : 0;
    AVAudioFramePosition left = (AVAudioFramePosition)(most * format.sampleRate);
    while (left > 0 && in.framePosition < in.length) {
        if (![in readIntoBuffer:part frameCount:(AVAudioFrameCount)MIN(left, 32768) error:nil] || !part.frameLength) break;
        if (![out writeFromBuffer:part error:nil]) return NO;
        left -= part.frameLength;
    }
    return out.length > format.sampleRate / 4;
}
static void PVMakeReady(PVAsset asset) {
    NSURL *to = PVAssetName(asset).length ? PVReadyURL(asset) : nil;
    NSURL *dir = PVLocalAsset(asset).URLByDeletingLastPathComponent;
    NSFileManager *fm = NSFileManager.defaultManager;
    if (to && ![fm fileExistsAtPath:to.path]) {
        NSURL *from = PVPlayableAudioURL(asset) ?: PVLocalAsset(asset);
        NSURL *temp = [dir URLByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"caf"]];
        BOOL made = NO;
        @autoreleasepool { made = PVWriteReady(from, temp, asset == PVRingtone ? 30 : 75); }   // closes the file
        // Readable while the phone is locked, or iOS could not ring with it.
        if (made) [fm setAttributes:@{ NSFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication } ofItemAtPath:temp.path error:nil];
        if (!made || ![fm moveItemAtURL:temp toURL:to error:nil]) [fm removeItemAtURL:temp error:nil];
#if !TARGET_OS_SIMULATOR && !defined(PV_STYLE_DEMO)
        PVLog(@"style: ready %@ made=%d", asset == PVRingtone ? @"ring" : @"wait", made);
#endif
    }
    for (NSURL *old in [fm contentsOfDirectoryAtURL:dir includingPropertiesForKeys:nil options:0 error:nil])
        if ([old.lastPathComponent hasPrefix:PVReadyBase(asset)] && ![old.lastPathComponent isEqualToString:to.lastPathComponent])
            [fm removeItemAtURL:old error:nil];
}

// Import only the item explicitly selected in a system picker. Do not persist
// a security-scoped URL, original image metadata or a music library identifier.
static NSString *PVStoreAsset(PVAsset asset, NSURL *url) {
    if (!url.isFileURL) return @"Tệp không hợp lệ.";
    NSData *data;
    NSString *name;
    if (asset < PVRingtone) {
        UIImage *image = PVStylePicture(url,1920);
        if (!image) return @"Không đọc được ảnh này.";
        data = UIImageJPEGRepresentation(image,0.92);
        name = @"Ảnh đã chọn";
    } else {
        if (!PVLoadPlayer(url)) return @"Chọn tệp âm thanh phát được, tối đa 40 MB.";
        data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:nil];
        name = @"Âm thanh đã chọn";
    }
    NSURL *dest = PVLocalAsset(asset);
    [NSFileManager.defaultManager createDirectoryAtURL:dest.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    [dest.URLByDeletingLastPathComponent setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
    if (!data.length || ![data writeToURL:dest options:NSDataWritingAtomic|NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil])
        return @"Không lưu được tệp. Hãy kiểm tra dung lượng iPhone.";
    if (asset >= PVRingtone) {
        NSString *ext = PVInferAudioExt(url, data);
        NSString *base = asset == PVRingtone ? @"ring" : (asset == PVWaiting ? @"wait" : @"profile");
        NSURL *typed = [dest.URLByDeletingLastPathComponent URLByAppendingPathComponent:[NSString stringWithFormat:@"%@.%@", base, ext]];
        [data writeToURL:typed options:NSDataWritingAtomic|NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil];
        [NSUserDefaults.standardUserDefaults setObject:ext forKey:PVAssetExtKey(asset)];
    }
    NSURL *oldVid = PVLocalVideo(asset);
    if (oldVid) [NSFileManager.defaultManager removeItemAtURL:oldVid error:nil];
    [NSUserDefaults.standardUserDefaults setObject:name forKey:PVAssetKey(asset)];
    return nil;
}
static NSString *PVStoreVideo(PVAsset asset, NSURL *url) {
    NSURL *dst = PVLocalVideo(asset);
    NSNumber *bytes = nil;
    if (!dst || !url.isFileURL || ![url getResourceValue:&bytes forKey:NSURLFileSizeKey error:nil] ||
        !bytes.unsignedLongLongValue || bytes.unsignedLongLongValue > 60ULL*1024*1024)
        return @"Chọn video phát được, tối đa 60 MB.";
    AVURLAsset *av = [AVURLAsset URLAssetWithURL:url options:nil];
    if (av.hasProtectedContent || ![av tracksWithMediaType:AVMediaTypeVideo].count)
        return @"Video không đọc được hoặc được bảo vệ.";
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtURL:dst.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    [dst.URLByDeletingLastPathComponent setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
    [fm removeItemAtURL:dst error:nil];
    if (![fm copyItemAtURL:url toURL:dst error:nil]) return @"Không lưu được video.";
    [fm setAttributes:@{NSFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication} ofItemAtPath:dst.path error:nil];
    AVAssetImageGenerator *gen = [AVAssetImageGenerator assetImageGeneratorWithAsset:av];
    gen.appliesPreferredTrackTransform = YES;
    gen.maximumSize = CGSizeMake(1280, 1280);
    CGImageRef cg = [gen copyCGImageAtTime:CMTimeMakeWithSeconds(0.1, 600) actualTime:NULL error:nil];
    if (cg) {
        UIImage *poster = [UIImage imageWithCGImage:cg]; CGImageRelease(cg);
        [UIImageJPEGRepresentation(poster, 0.85) writeToURL:PVLocalAsset(asset) options:NSDataWritingAtomic|NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil];
    }
    [NSUserDefaults.standardUserDefaults setObject:@"Video đã chọn" forKey:PVAssetKey(asset)];
    return nil;
}

static CFTimeInterval gCallSeen;
static __weak AVAudioPlayer *gZaloWaiting;   // Zalo's own player, playing our waiting music

// ---- The ringtone iOS itself plays ---------------------------------------
// With Zalo in the background or the phone locked it is iOS that rings, with the
// file Zalo registered, and nothing the app plays is allowed to start. So the
// chosen song has to be registered in its place. The public property only takes
// the name of a file inside the app; behind it is a file URL plus permission for
// the system to read it, which also works for a file the app stores.
static id gZaloRing;
static BOOL gSystemRings;
static NSHashTable<CXProvider *> *gProviders;
static NSURL *PVRingURL(id value) {
    if ([value isKindOfClass:NSURL.class]) return value;
    return [value respondsToSelector:@selector(URL)] ? [value valueForKey:@"URL"] : nil;
}
static NSString *PVRingPass(id value) {
    return [value respondsToSelector:NSSelectorFromString(@"sandboxExtensionToken")] ? [value valueForKey:@"sandboxExtensionToken"] : nil;
}
void PVStyleDressProvider(CXProviderConfiguration *config) {
    if (![config respondsToSelector:NSSelectorFromString(@"setRingtoneSoundURL:")]) return;
    @try {
        id now = [config valueForKey:@"ringtoneSoundURL"];
        NSURL *file = PVRingURL(now);
        BOOL ours = [file.path containsString:@"/PVAppearance/"];
        if (!ours && now) gZaloRing = now;
        NSURL *want = [NSUserDefaults.standardUserDefaults boolForKey:PVStyleActive] ? PVReadySound(PVRingtone) : nil;
        if (!want) {
            if (ours) [config setValue:gZaloRing forKey:@"ringtoneSoundURL"];
            gSystemRings = NO;
            return;
        }
        if (ours && [file.path isEqualToString:want.path]) { gSystemRings = YES; return; }
        Class box = NSClassFromString(@"CXSandboxExtendedURL");
        id value = [box instancesRespondToSelector:@selector(initWithURL:)] ? [[box alloc] initWithURL:want] : want;
        // Zalo's own tone carries a permission slip and ours got none: iOS could not
        // read the song. Leave Zalo's tone, and the app plays the song when open.
        if (!value || (PVRingPass(gZaloRing).length && !PVRingPass(value).length)) { gSystemRings = NO; return; }
        [config setValue:value forKey:@"ringtoneSoundURL"];
        gSystemRings = [PVRingURL([config valueForKey:@"ringtoneSoundURL"]).path isEqualToString:want.path];
    } @catch (NSException *e) { gSystemRings = NO; }
}
void PVStyleKnowProvider(CXProvider *provider) {
    if (!provider) return;
    if (!gProviders) gProviders = NSHashTable.weakObjectsHashTable;
    [gProviders addObject:provider];
}
// The song, or the switch, changed after Zalo had registered.
static void PVRegisterRing(void) {
    if (PVCallNear()) return;   // not while iOS is using it; done again after the call
    for (CXProvider *provider in gProviders.allObjects) {
        CXProviderConfiguration *config = provider.configuration;
        if (config) provider.configuration = config;   // the hook dresses it
    }
#if !TARGET_OS_SIMULATOR && !defined(PV_STYLE_DEMO)
    PVLog(@"style: system ring=%d providers=%lu", gSystemRings, (unsigned long)gProviders.count);
#endif
}
static NSString *const PVPreviewChanged = @"PVStylePreviewChanged";
@interface PVStyleEngine : NSObject <AVAudioPlayerDelegate>
+ (instancetype)shared;
@property(nonatomic,weak) CXCallObserver *calls;
@property(nonatomic,strong) NSMutableSet<NSUUID *> *known;
@property(nonatomic,strong) NSUUID *current;
@property(nonatomic) PVPhase phase;
@property(nonatomic,strong) UIImageView *wall;
@property(nonatomic,strong) AVQueuePlayer *wallPlayer;
@property(nonatomic,strong) AVPlayerLooper *wallLooper;
@property(nonatomic,strong) AVPlayerLayer *wallLayer;
@property(nonatomic,strong) AVAudioPlayer *player, *cachedWait, *cachedRing;
@property(nonatomic) NSUInteger generation;
@property(atomic) NSUInteger audition;
@property(nonatomic) BOOL blocked;
@property(nonatomic,weak) UIWindow *callWindow;
@property(nonatomic,strong) UIImage *pendingPicture;
@property(nonatomic) NSUInteger retries;
@property(nonatomic) BOOL retryScheduled;
// These four are only used on PVAudioQueue.
@property(nonatomic) BOOL hasSession;
@property(nonatomic,copy) AVAudioSessionCategory prevCategory;
@property(nonatomic,copy) AVAudioSessionMode prevMode;
@property(nonatomic) AVAudioSessionCategoryOptions prevOptions;
@property(nonatomic,weak) UIViewController *visibleCall;
@property(nonatomic) BOOL reflow;
- (void)detachPicture;
- (void)placePicture;
- (void)refresh;
- (void)stopPreview;
- (void)preview:(PVAsset)asset;
@end

@implementation PVStyleEngine
+ (instancetype)shared {
    static PVStyleEngine *engine;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        engine = [PVStyleEngine new];
        engine.known = [NSMutableSet set];
        NSURL *testSound = PVBundledTestSound();
        NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
        if (testSound && ![d boolForKey:@"pv.style.testseeded.v1"]) {
            [d setBool:YES forKey:@"pv.style.testseeded.v1"];
            for (PVAsset a = PVRingtone; a <= PVWaiting; a++) {
                if (!PVAssetName(a).length) {
                    if (!PVStoreAsset(a, testSound)) {
                        [d setObject:@"Nhạc test có sẵn" forKey:PVAssetKey(a)];
                    }
                }
            }
#if !TARGET_OS_SIMULATOR && !defined(PV_STYLE_DEMO)
            PVLog(@"style: seeded test sound active=%d", [d boolForKey:PVStyleActive]);
#endif
        }
        [engine preloadAudio];
        NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
        [nc addObserver:engine selector:@selector(suspend:) name:UIApplicationWillResignActiveNotification object:nil];
        [nc addObserver:engine selector:@selector(resume:) name:UIApplicationDidBecomeActiveNotification object:nil];
        [nc addObserver:engine selector:@selector(interrupt:) name:AVAudioSessionInterruptionNotification object:nil];
        [nc addObserver:engine selector:@selector(windowReady:) name:UIWindowDidBecomeKeyNotification object:nil];
        [nc addObserver:engine selector:@selector(route:) name:AVAudioSessionRouteChangeNotification object:nil];
    });
    return engine;
}
- (void)suspend:(NSNotification *)n { [self clear]; }
- (void)resume:(NSNotification *)n { [self refresh]; }
- (void)interrupt:(NSNotification *)n {
    if ([n.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue] == AVAudioSessionInterruptionTypeBegan)
        dispatch_async(dispatch_get_main_queue(),^{ [self silence]; });
}
- (void)route:(NSNotification *)n {
    if ([n.userInfo[AVAudioSessionRouteChangeReasonKey] unsignedIntegerValue] == AVAudioSessionRouteChangeReasonOldDeviceUnavailable)
        dispatch_async(dispatch_get_main_queue(),^{ [self silence]; });
}
- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)player successfully:(BOOL)ok {
    if (player == self.player) [self silence];
}
- (void)silence {
    BOOL preview = _player != nil && _phase == PVIdle;
    _audition++;
    AVAudioPlayer *playing = _player;
    _player = nil;
    // Only a preview borrows the audio session, and only outside a call is it given back:
    // switching it off under a call cuts that call's sound or freezes it.
    if (playing) dispatch_async(PVAudioQueue(), ^{
        [playing stop];
        if (!self.hasSession) return;
        self.hasSession = NO;
        if (PVCallNear()) return;
        AVAudioSession *s = AVAudioSession.sharedInstance;
        [s setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:nil];
        if (self.prevCategory) [s setCategory:self.prevCategory mode:self.prevMode ?: AVAudioSessionModeDefault options:self.prevOptions error:nil];
    });
    if (preview) [NSNotificationCenter.defaultCenter postNotificationName:PVPreviewChanged object:self];
}
- (void)clear {
    _generation++; _pendingPicture = nil; _callWindow = nil; _retries = 0; _retryScheduled = NO;
    [self silence];
    [_wallPlayer pause]; [_wallLooper disableLooping]; _wallLayer.player = nil;
    _wallPlayer = nil; _wallLooper = nil; _wallLayer = nil;
    [_wall removeFromSuperview]; _wall = nil; _phase = PVIdle; _current = nil;
    _visibleCall = nil;
}
- (void)detachPicture {
    [_wallPlayer pause];
    [_wall removeFromSuperview];
    _visibleCall = nil;
}
- (void)stopPreview { if (_phase == PVIdle) [self silence]; }
- (void)preloadAudio {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        PVMakeReady(PVRingtone);
        PVMakeReady(PVWaiting);
        dispatch_async(dispatch_get_main_queue(), ^{ PVRegisterRing(); });
        if (![NSUserDefaults.standardUserDefaults boolForKey:PVStyleActive]) return;
        AVAudioPlayer *w = PVAssetName(PVWaiting).length ? PVLoadPlayer(PVReadySound(PVWaiting) ?: PVPlayableAudioURL(PVWaiting) ?: PVLocalAsset(PVWaiting)) : nil;
        AVAudioPlayer *r = PVAssetName(PVRingtone).length ? PVLoadPlayer(PVReadySound(PVRingtone) ?: PVPlayableAudioURL(PVRingtone) ?: PVLocalAsset(PVRingtone)) : nil;
        // Loaded only. Preparing a player switches the audio session on: seven seconds after
        // each call that brought the call's sound back, on the earpiece, and it stayed.
        dispatch_async(dispatch_get_main_queue(), ^{
            self.cachedWait = w;
            self.cachedRing = r;
        });
    });
}
- (void)applyHiFiRingbackSession {
    AVAudioSession *s = AVAudioSession.sharedInstance;
    // Exit narrowband VoiceChat mode (8kHz phone EQ) while the other phone rings. Zalo
    // sets up its own session again when the call connects; it is never undone from here.
    if ([s.category isEqualToString:AVAudioSessionCategoryPlayAndRecord]) {
        if (![s.mode isEqualToString:AVAudioSessionModeDefault]) {
            AVAudioSessionCategoryOptions opts = s.categoryOptions | AVAudioSessionCategoryOptionMixWithOthers;
            [s setCategory:AVAudioSessionCategoryPlayAndRecord mode:AVAudioSessionModeDefault options:opts error:nil];
        }
    } else if ([s.category isEqualToString:AVAudioSessionCategoryAmbient] ||
               [s.category isEqualToString:AVAudioSessionCategorySoloAmbient]) {
        [s setCategory:AVAudioSessionCategoryPlayback mode:AVAudioSessionModeDefault options:AVAudioSessionCategoryOptionMixWithOthers error:nil];
    }
    [s setActive:YES error:nil];
#if !TARGET_OS_SIMULATOR && !defined(PV_STYLE_DEMO)
    PVLog(@"style: hifi session cat=%@ mode=%@ sr=%.0f", s.category, s.mode, s.sampleRate);
#endif
}
- (void)play:(PVAsset)asset preview:(BOOL)preview {
    [self silence];
    if (!PVAssetName(asset).length) return;
    NSUInteger token = _audition;
    AVAudioPlayer *pre = !preview ? (asset == PVWaiting ? _cachedWait : (asset == PVRingtone ? _cachedRing : nil)) : nil;
    void (^startWith)(AVAudioPlayer *) = ^(AVAudioPlayer *player) {
        if (token != self.audition || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
        if (preview && (self.blocked || self.phase != PVIdle)) return;
        if (!preview && self.phase != PVIncoming && self.phase != PVOutgoing) return;
        if (!player) {
            if (preview) [PVBookUI toast:@"Không phát được âm thanh lúc này."];
            return;
        }
        player.volume = PVStyleSetting(PVStyleVolume, 0.8f, 1.0f);
        player.numberOfLoops = preview ? 0 : -1;
        player.delegate = self;
        self.player = player;
        BOOL waiting = !preview && self.phase == PVOutgoing;
        dispatch_async(PVAudioQueue(), ^{
            if (token != self.audition) return;   // answered or hung up meanwhile
            if (preview) {
                AVAudioSession *session = AVAudioSession.sharedInstance;
                if (!self.hasSession) {
                    self.prevCategory = session.category;
                    self.prevMode = session.mode;
                    self.prevOptions = session.categoryOptions;
                    self.hasSession = YES;
                }
                [session setCategory:AVAudioSessionCategoryPlayback mode:AVAudioSessionModeDefault options:0 error:nil];
                [session setActive:YES error:nil];
            } else if (waiting) {
                [self applyHiFiRingbackSession];
            }   // an incoming call: the session is iOS's to switch, the song just plays in it
            if (token != self.audition) return;
            player.currentTime = 0;
            BOOL ok = [player play];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (token != self.audition) return;
#if !TARGET_OS_SIMULATOR && !defined(PV_STYLE_DEMO)
                if (ok && !preview && gCallSeen > 0) PVLog(@"style: sound started after %d ms", (int)((CACurrentMediaTime() - gCallSeen) * 1000));
#endif
                if (ok) return;
                [self silence];
                if (preview) [PVBookUI toast:@"Không phát được âm thanh lúc này."];
            });
        });
        if (preview) [NSNotificationCenter.defaultCenter postNotificationName:PVPreviewChanged object:self];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(preview ? 30 : 90)*NSEC_PER_SEC),dispatch_get_main_queue(),^{
            if (token == self.audition) [self silence];
        });
    };
    if (pre) { startWith(pre); return; }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        AVAudioPlayer *player = PVLoadPlayer((preview ? nil : PVReadySound(asset)) ?: PVPlayableAudioURL(asset) ?: PVLocalAsset(asset));
        dispatch_async(dispatch_get_main_queue(),^{ startWith(player); });
    });
}
- (void)preview:(PVAsset)asset {
    if (_blocked || _phase != PVIdle) { [PVBookUI toast:@"Chờ cuộc gọi kết thúc để nghe thử."]; return; }
    [self play:asset preview:YES];
}
- (void)windowReady:(NSNotification *)note {
    if (_phase != PVIdle && (_pendingPicture || _wall)) { _retries = 0; [self placePicture]; }
#ifndef PV_STYLE_DEMO
    else if (_phase == PVIdle && _known.count && _calls.calls.count) [self refresh];
#endif
}
- (void)retryPicture {
    if (_retries >= 8 || _retryScheduled) return;
    _retryScheduled = YES;
    NSUInteger ticket = _generation;
    _retries++;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(_retries < 3 ? 250 : 1000)*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if (ticket != self.generation) return;
        self.retryScheduled = NO;
        if (self.pendingPicture || self.wall) [self placePicture];
    });
}
static BOOL PVIsCallVC(UIViewController *vc) {
    if (!vc) return NO;
#ifdef PV_STYLE_DEMO
    if ([NSStringFromClass(vc.class) isEqualToString:@"SampleCall"]) return YES;
#endif
    NSString *name = NSStringFromClass(vc.class);
    return [name hasSuffix:@"ZaloCallViewController"];
}
// A call can arrive before the in-app controller, or in a different
// window. Follow the foreground call only, never draw on the chat fallback.
static UIViewController *PVVisibleCall(UIViewController *vc, int depth) {
    if (!vc || depth > 10 || vc.isBeingDismissed) return nil;
    if (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed)
        return PVVisibleCall(vc.presentedViewController,depth+1);
    if (!vc.viewIfLoaded.window || vc.viewIfLoaded.hidden || vc.viewIfLoaded.alpha <= .01) return nil;
    if (PVIsCallVC(vc)) return vc;
    if ([vc isKindOfClass:UINavigationController.class])
        return PVVisibleCall(((UINavigationController *)vc).visibleViewController,depth+1);
    if ([vc isKindOfClass:UITabBarController.class])
        return PVVisibleCall(((UITabBarController *)vc).selectedViewController,depth+1);
    for (UIViewController *child in vc.childViewControllers.reverseObjectEnumerator) {
        UIViewController *call = PVVisibleCall(child,depth+1);
        if (call) return call;
    }
    return nil;
}
static UIWindow *PVFindCallWindow(void) {
    UIWindow *fallback = PVBizTop().viewIfLoaded.window;
    if (!fallback.hidden && PVVisibleCall(fallback.rootViewController,0)) return fallback;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class] || sc.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows.reverseObjectEnumerator) {
            if (!w.hidden && w.alpha >= .05 && PVVisibleCall(w.rootViewController,0)) return w;
        }
    }
    return fallback;
}
// Stay inside the full-screen call UI. The minimized badge and the chat
// behind it are never candidates. Prefer the dedicated blue backdrop.
static BOOL fullCall(UIView *v) {
    UIWindow *w = v.window;
    if (!w || w.hidden || w.alpha < .05 || v.hidden || v.alpha < .05) return NO;
    CGRect screen = w.screen.bounds;
    CGRect r = CGRectIntersection(w.bounds,[v convertRect:v.bounds toView:w]);
    return !CGRectIsEmpty(r) && r.size.width >= screen.size.width*.75 && r.size.height >= screen.size.height*.65;
}
static UIView *callBackdrop(UIView *v, int depth) {
    if (depth < 0 || !fullCall(v)) return nil;
    if ([NSStringFromClass(v.class) hasSuffix:@"ZACallbackgroundView"]) return v;
    for (UIView *sub in v.subviews) {
        if ([sub isKindOfClass:UIControl.class] || [sub isKindOfClass:UIScrollView.class] ||
            [sub isKindOfClass:UIImageView.class]) continue;
        UIView *result = callBackdrop(sub,depth-1);
        if (result) return result;
    }
    return nil;
}
static void mountCallArt(UIImageView *wall, UIView *host) {
    UIView *anchor = nil;
    // A full-size background picture or plain blue fill may be added after
    // viewDidAppear. Stay below the first interactive/content view.
    for (UIView *v in host.subviews) {
        if (v == wall || v.hidden) continue;
        BOOL paint = [v isMemberOfClass:UIView.class] && !v.subviews.count && v.backgroundColor;
        if (!fullCall(v) || (!paint && ![v isMemberOfClass:UIImageView.class])) break;
        anchor = v;
    }
    if (anchor) {
        if ([host.subviews indexOfObject:wall] != [host.subviews indexOfObject:anchor]+1)
            [host insertSubview:wall aboveSubview:anchor];
    } else if (host.subviews.firstObject != wall) [host insertSubview:wall atIndex:0];
    if (!CGRectEqualToRect(wall.frame,host.bounds)) wall.frame = host.bounds;
}
- (void)placePicture {
    if ((!_pendingPicture && !_wall) || _phase == PVIdle) return;
    UIWindow *window = PVFindCallWindow();
    UIViewController *vc = PVVisibleCall(window.rootViewController,0);
    UIView *root = vc.viewIfLoaded;
    if (!vc || !fullCall(root) || root.window != window || [root isKindOfClass:UIScrollView.class]) {
        [self detachPicture]; [self retryPicture]; return;
    }
    UIView *host = callBackdrop(root,5) ?: root;
    _callWindow = window;
    _visibleCall = vc;
    _retries = 0;
    if (_wall) {
        mountCallArt(_wall,host);
        if (!CGRectEqualToRect(_wallLayer.frame,_wall.bounds)) _wallLayer.frame = _wall.bounds;
        if (_wallPlayer && _wallPlayer.rate == 0) [_wallPlayer play];
        return;
    }
    UIImageView *wall = [[UIImageView alloc] initWithImage:self.pendingPicture];
    self.pendingPicture = nil;
    wall.frame = host.bounds;
    wall.accessibilityElementsHidden = YES;
    wall.userInteractionEnabled = NO;
    wall.autoresizingMask = UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    wall.contentMode = UIViewContentModeScaleAspectFill;
    wall.clipsToBounds = YES;
    wall.alpha = 0;
    self.wall = wall;
    PVAsset vidAsset = self.phase == PVConnected ? PVConnectedImage : PVRingingImage;
    NSURL *vidURL = PVLocalVideo(vidAsset);
    if (vidURL && [NSFileManager.defaultManager fileExistsAtPath:vidURL.path]) {
        // The picture alone: a player with a sound track, even muted, joins in the call's audio.
        AVURLAsset *clip = [AVURLAsset URLAssetWithURL:vidURL options:nil];
        AVAssetTrack *film = [clip tracksWithMediaType:AVMediaTypeVideo].firstObject;
        AVMutableComposition *mute = [AVMutableComposition composition];
        AVMutableCompositionTrack *reel = film ? [mute addMutableTrackWithMediaType:AVMediaTypeVideo preferredTrackID:kCMPersistentTrackID_Invalid] : nil;
        BOOL cut = [reel insertTimeRange:film.timeRange ofTrack:film atTime:kCMTimeZero error:nil];
        if (cut) reel.preferredTransform = film.preferredTransform;
        AVPlayerItem *item = cut ? [AVPlayerItem playerItemWithAsset:mute] : [AVPlayerItem playerItemWithURL:vidURL];
        AVQueuePlayer *qp = [AVQueuePlayer new];
        qp.muted = YES; qp.actionAtItemEnd = AVPlayerActionAtItemEndNone;
        qp.preventsDisplaySleepDuringVideoPlayback = NO;
        self.wallLooper = [AVPlayerLooper playerLooperWithPlayer:qp templateItem:item];
        AVPlayerLayer *layer = [AVPlayerLayer playerLayerWithPlayer:qp];
        layer.videoGravity = AVLayerVideoGravityResizeAspectFill;
        layer.frame = wall.bounds;
        [wall.layer addSublayer:layer];
        self.wallLayer = layer;
        self.wallPlayer = qp;
        [qp play];
    }
    mountCallArt(wall,host);
    [UIView animateWithDuration:UIAccessibilityIsReduceMotionEnabled()?0:0.22 animations:^{
        wall.alpha = PVStyleSetting(PVStyleOpacity,0.55f,0.95f);
    }];
}
- (void)show:(PVPhase)phase identifier:(NSUUID *)identifier window:(UIWindow *)window {
    if (_phase == phase && [_current isEqual:identifier]) {
        if (_pendingPicture || _wall) [self placePicture];
        return;
    }
    [self clear];
    if (phase == PVIdle || !window || window.hidden) return;
    _phase = phase; _current = identifier; _callWindow = window;
    NSUInteger ticket = _generation;
    PVAsset imageAsset = phase == PVConnected ? PVConnectedImage : PVRingingImage;
    if (PVAssetName(imageAsset).length && !PVXOwnCallWall()) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
            UIImage *picture = PVStylePicture(PVLocalAsset(imageAsset),1600);
            if (!picture && [NSFileManager.defaultManager fileExistsAtPath:PVLocalVideo(imageAsset).path])
                picture = [UIImage new]; // the clip can play even without a poster
            dispatch_async(dispatch_get_main_queue(),^{
                if (ticket != self.generation || !picture) return;
                self.pendingPicture = picture;
                [self placePicture];
            });
        });
    }
    if (phase != PVConnected) {
        // iOS is already ringing with the same song; a second one would echo.
        BOOL skipDup = (phase == PVIncoming && gSystemRings) || (phase == PVOutgoing && gZaloWaiting.isPlaying);
        if (!skipDup) [self play:(phase == PVIncoming ? PVRingtone : PVWaiting) preview:NO];
    }
}
- (void)refresh {
    CXCall *live = nil;
    NSUInteger count = 0;
    for (CXCall *c in _calls.calls) {
        if (c.hasEnded) continue;
        live = c; count++;
    }
    _blocked = count > 0;
    if (count != 1 || live.isOnHold || ![_known containsObject:live.UUID] ||
        ![NSUserDefaults.standardUserDefaults boolForKey:PVStyleActive] ||
        UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
        [self clear]; return;
    }
    UIWindow *window = PVFindCallWindow();
    PVPhase phase = live.hasConnected ? PVConnected : (live.isOutgoing ? PVOutgoing : PVIncoming);
    if (!window || window.hidden) {
        if (_phase != phase || ![_current isEqual:live.UUID]) [self clear];
        return;
    }
    [self show:phase identifier:live.UUID window:window];
}
@end

void PVStyleKnownCall(NSUUID *identifier, CXCallObserver *calls) {
    if (!identifier || !calls) return;
    PVStyleEngine *e = PVStyleEngine.shared;
    e.calls = calls;
    if (![e.known containsObject:identifier]) gCallSeen = CACurrentMediaTime();
    [e.known addObject:identifier];
    [e refresh];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,120*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        for (CXCall *c in e.calls.calls) if (!c.hasEnded && [identifier isEqual:c.UUID]) return;
        [e.known removeObject:identifier];
    });
}
void PVStyleCallsChanged(CXCallObserver *calls, CXCall *changed) {
    PVStyleEngine *engine = PVStyleEngine.shared;
    engine.calls = calls;
    // stop drops what was prepared: get it ready again for the next call.
    if (changed.hasEnded && [engine.known containsObject:changed.UUID])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,7*NSEC_PER_SEC),dispatch_get_main_queue(),^{
            if (engine.phase == PVIdle && !PVCallNear()) [engine preloadAudio];
        });
    if (changed.hasEnded) [engine.known removeObject:changed.UUID];
    if (changed.hasEnded || changed.hasConnected || changed.isOnHold) [engine silence];
    [engine refresh];
}

void PVStyleCallLayout(UIViewController *vc, BOOL leaving) {
    if (!PVIsCallVC(vc)) return;
    PVStyleEngine *e = PVStyleEngine.shared;
    if (leaving) {
        if (e.visibleCall == vc) [e detachPicture];
        return;
    }
    if (e.phase == PVIdle || e.reflow || (!e.wall && !e.pendingPicture)) return;
    e.reflow = YES;
    __weak UIViewController *weak = vc;
    dispatch_async(dispatch_get_main_queue(),^{
        e.reflow = NO;
        if (weak.viewIfLoaded.window && !weak.isBeingDismissed) [e placePicture];
    });
}
void PVStyleScreenAppeared(UIViewController *vc) {
    if (!PVIsCallVC(vc)) return;
    PVStyleEngine *engine = PVStyleEngine.shared;
    if (!engine.known.count) return;
    [engine refresh];
    NSUInteger generation = engine.generation;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,300*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if (engine.generation == generation && engine.phase != PVIdle) [engine placePicture];
    });
}

void PVStyleStopPreview(void) { [PVStyleEngine.shared stopPreview]; }
void PVStyleStart(void) { (void)PVStyleEngine.shared; }
// Zalo's own player is about to play our waiting music. If it already plays, the
// new one goes on from the same spot instead of playing over it.
float PVStyleTakeOver(AVAudioPlayer *next) {
    PVStyleEngine *e = PVStyleEngine.shared;
    // An incoming song leaves the session alone: iOS is about to hand it to the call.
    if (![next.url.lastPathComponent hasPrefix:@"ring"]) [e applyHiFiRingbackSession];
    if (e.phase == PVOutgoing) {
        // Dial tone, then ringback: the song goes on, it does not start over.
        AVAudioPlayer *playing = e.player.isPlaying ? e.player : gZaloWaiting;
        if (playing && playing != next && next.duration > 1) next.currentTime = fmod(playing.currentTime, next.duration);
        if (e.player.isPlaying) dispatch_async(dispatch_get_main_queue(), ^{ [e silence]; });
    }
    gZaloWaiting = next;
    return PVStyleSetting(PVStyleVolume,0.8f,1.0f);
}

static NSURL *PVStyleReplacementForName(NSString *low, BOOL *isWait) {
    if (!low.length || ![NSUserDefaults.standardUserDefaults boolForKey:PVStyleActive]) return nil;
    BOOL outgoing = [low isEqualToString:@"ios_dialtone"] || [low isEqualToString:@"zalo_ringback"] ||
                    [low containsString:@"ringback"] || [low containsString:@"_rbt"];
    BOOL incoming = !outgoing && [low isEqualToString:@"phone2"];
    if (!outgoing && !incoming) return nil;
    PVAsset asset = outgoing ? PVWaiting : PVRingtone;
    if (!PVAssetName(asset).length) return nil;
    NSURL *u = PVReadySound(asset) ?: PVPlayableAudioURL(asset);
    if (!u) return nil;
    if (outgoing) {
        if (isWait) *isWait = YES;
    }
#if !TARGET_OS_SIMULATOR && !defined(PV_STYLE_DEMO)
    PVLog(@"style: replaced %@ -> %@", low, u.lastPathComponent);
#endif
    return u;
}
NSURL *PVStyleReplaceBundleResource(NSString *name, NSString *ext) {
    if (!name.length || name.length > 32) return nil;
    NSString *low = name.lowercaseString;
    if (![low isEqualToString:@"ios_dialtone"] && ![low isEqualToString:@"zalo_ringback"] && ![low isEqualToString:@"phone2"]) return nil;
    if (ext.length && ![ext.lowercaseString isEqualToString:@"mp3"]) return nil;
    return PVStyleReplacementForName(low, NULL);
}
NSURL *PVStyleReplaceSoundURL(NSURL *url) {
    if (!url.isFileURL) return nil;
    NSString *path = url.path;
    if ([path containsString:@"/PVAppearance/"]) return nil;
    NSString *stem = url.URLByDeletingPathExtension.lastPathComponent.lowercaseString;
    NSString *lowPath = path.lowercaseString;
    if ([lowPath containsString:@"/rbt/"] || [lowPath containsString:@"ringback"]) {
        return PVStyleReplacementForName(@"ringback", NULL);
    }
    return PVStyleReplacementForName(stem, NULL);
}

#ifdef PV_STYLE_DEMO
void PVShowDemo(UIViewController *owner);
#else
static __weak UIViewController *profileTab;
void PVStyleRememberMe(UIViewController *vc) { profileTab = vc; }

static UITabBarController *PVFindTabs(UIViewController *root) {
    if ([root isKindOfClass:UITabBarController.class]) return (UITabBarController *)root;
    for (UIViewController *child in root.childViewControllers) {
        UITabBarController *tabs = PVFindTabs(child);
        if (tabs) return tabs;
    }
    return nil;
}

#endif

static void PVLoadCover(UIImageView *view, PVAsset asset, NSInteger pixels) {
    if (!PVAssetName(asset).length) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        UIImage *picture = PVStylePicture(PVLocalAsset(asset),pixels);
        dispatch_async(dispatch_get_main_queue(),^{ view.image = picture; });
    });
}
UIView *PVStyleProfileHeader(CGFloat width) {
    BOOL music = PVAssetName(PVProfileMusic).length > 0;
    if (!music && !PVAssetName(PVProfileImage).length) return nil;
    // A table can still have zero bounds in viewDidLoad. A negative inset
    // would invert the cover. Start with a real width and resize with the table.
    if (width < 300) width = MAX(320,UIScreen.mainScreen.bounds.size.width);
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0,0,width,156)];
    header.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    UIImageView *cover = [[UIImageView alloc] initWithFrame:CGRectInset(header.bounds,20,4)];
    cover.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    cover.contentMode = UIViewContentModeScaleAspectFill;
    cover.clipsToBounds = YES;
    cover.layer.cornerRadius = 22;
    cover.backgroundColor = [UIColor colorWithRed:.89 green:.31 blue:.06 alpha:1];
    PVLoadCover(cover,PVProfileImage,1080);
    [header addSubview:cover];
    UIView *scrim = [[UIView alloc] initWithFrame:cover.bounds];
    scrim.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:.4];
    scrim.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [cover addSubview:scrim];
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(38,21,width-76,42)];
    title.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    title.text = @"Góc của tôi";
    title.font = [UIFont systemFontOfSize:25 weight:UIFontWeightBold];
    title.textColor = UIColor.whiteColor;
    [header addSubview:title];
    UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(38,62,width-76,19)];
    hint.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    hint.text = music ? PVAssetName(PVProfileMusic) : @"Chỉ hiển thị trên iPhone này";
    hint.textColor = UIColor.whiteColor;
    hint.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    [header addSubview:hint];
    if (music) {
        for (NSUInteger i=0;i<2;i++) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
            b.frame = CGRectMake(38+i*120,95,i?80:110,44);
            b.backgroundColor = UIColor.whiteColor;
            b.tintColor = UIColor.blackColor;
            b.layer.cornerRadius = 22;
            [b setTitle:i ? @"Dừng" : @"Phát 30 giây" forState:UIControlStateNormal];
            [b addAction:[UIAction actionWithHandler:^(UIAction *a){
                if (i) PVStyleStopPreview(); else [PVStyleEngine.shared preview:PVProfileMusic];
            }] forControlEvents:UIControlEventTouchUpInside];
            [header addSubview:b];
        }
    }
    return header;
}

// Symbols use a fixed optical box. Only an actual photo is aspect-filled.
static UIImage *PVAssetGlyph(PVAsset asset) {
    static NSArray<UIImage *> *icons;
    static dispatch_once_t token;
    dispatch_once(&token,^{
        NSArray *names = @[@"photo.fill",@"phone.fill",@"person.crop.circle.fill",@"bell.fill",@"waveform",@"music.note.list"];
        NSArray *colors = @[UIColor.systemOrangeColor,UIColor.systemTealColor,UIColor.systemBlueColor,
                            UIColor.systemPinkColor,UIColor.systemIndigoColor,UIColor.systemPurpleColor];
        NSMutableArray *built = [NSMutableArray array];
        for (NSInteger i=0;i<6;i++) {
            UIImage *symbol = [UIImage systemImageNamed:names[i] withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightSemibold]];
            symbol = [(symbol ?: [UIImage systemImageNamed:@"sparkles"]) imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
            UIImage *badge = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(34,34)] imageWithActions:^(UIGraphicsImageRendererContext *ctx){
                [colors[i] setFill];
                [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0,0,34,34) cornerRadius:10] fill];
                CGFloat scale = MIN(1,20/MAX(1,MAX(symbol.size.width,symbol.size.height)));
                CGFloat w = scale*symbol.size.width, h = scale*symbol.size.height;
                [symbol drawInRect:CGRectMake((34-w)/2,(34-h)/2,w,h)];
            }];
            [built addObject:[badge imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal]];
        }
        icons = [built copy];
    });
    return icons[asset];
}

@interface PVThemeController : UITableViewController <PHPickerViewControllerDelegate,UIDocumentPickerDelegate>
@property(nonatomic) PVAsset selection;
@property(nonatomic) BOOL importing, initialLayout;
@end
@implementation PVThemeController
- (void)viewDidLoad {
    [super viewDidLoad];
    (void)PVStyleEngine.shared;
    self.title = @"Phong cách của tôi";
    self.view.tintColor = UIColor.systemOrangeColor;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 64;
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(updatePreview:) name:PVPreviewChanged object:nil];
}
- (void)updatePreview:(NSNotification *)note {
    PVStyleEngine *engine = PVStyleEngine.shared;
    if (engine.phase != PVIdle || !engine.player) { self.navigationItem.rightBarButtonItem = nil; return; }
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Dừng" style:UIBarButtonItemStylePlain target:self action:@selector(stopMusic)];
    self.navigationItem.rightBarButtonItem.accessibilityLabel = @"Dừng nghe thử";
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (!_initialLayout && self.tableView.bounds.size.width >= 300) {
        _initialLayout = YES;
        [self updateHeader];
    }
}
- (void)updateHeader { self.tableView.tableHeaderView = PVStyleProfileHeader(self.tableView.bounds.size.width); }
- (void)stopMusic { PVStyleStopPreview(); }
- (void)viewWillDisappear:(BOOL)animate { [super viewWillDisappear:animate]; [self stopMusic]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t {
    return 4;
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
#ifndef PV_STYLE_DEMO
    if (s == 2) return 4;
#endif
    return s == 0 ? 1 : s == 3 ? 2 : 3;
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return @[@"Cuộc gọi trong ứng dụng",@"Hình nền",@"Âm thanh",@"Thẻ cá nhân Zalỏ"][s];
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
#ifdef PV_STYLE_DEMO
    if (!s) return @"Bản xem thử độc lập. Chọn ảnh và nhạc bên dưới rồi mô phỏng cuộc gọi. Không cần tài khoản.";
    if (s == 1) return @"Một ảnh dùng khi đổ chuông và một ảnh dùng sau khi bắt máy.";
    if (s == 3) return @"Thẻ của bạn chỉ hiện trong bản xem thử này.";
#endif
    return @[@"Ảnh nền hiện khi Zalỏ đang mở. Nhạc chuông đến dùng cả khi Zalỏ ở nền và khi khóa máy.",
        @"Ảnh nằm sau các nút trên màn hình gọi. Nếu video hoặc giao diện gốc che kín nền, ảnh sẽ không hiện.",
        @"Nhạc chuông đến lấy 30 giây đầu của bài, to nhỏ theo âm lượng chuông của iPhone. Nhạc dừng khi bắt máy.",
        @"Thẻ này hiện trong menu Zalỏ. Ảnh và nhạc không đăng lên trang cá nhân Zalo."][s];
}
- (PVAsset)asset:(NSIndexPath *)ip {
    if (ip.section == 1) return ip.row ? PVConnectedImage : PVRingingImage;
    if (ip.section == 2) return ip.row ? PVWaiting : PVRingtone;
    return ip.row ? PVProfileMusic : PVProfileImage;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.textLabel.numberOfLines = 0;
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    c.imageView.tintColor = UIColor.systemOrangeColor;
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    if (ip.section == 0) {
#ifdef PV_STYLE_DEMO
        c.textLabel.text = @"Mô phỏng cuộc gọi";
        c.imageView.image = PVTile(@"play.circle.fill");
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        c.selectionStyle = UITableViewCellSelectionStyleDefault;
#else
        c.textLabel.text = @"Bật nền và nhạc";
        UISwitch *toggle = [UISwitch new];
        toggle.onTintColor = UIColor.systemOrangeColor;
        toggle.on = [NSUserDefaults.standardUserDefaults boolForKey:PVStyleActive];
        [toggle addTarget:self action:@selector(toggle:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = toggle;
#endif
#ifndef PV_STYLE_DEMO
    } else if (ip.section == 2 && ip.row == 3) {
        c.textLabel.text = @"Âm báo tin nhắn";
        c.detailTextLabel.text = PVUHasMessageSound() ? @"Đang dùng tệp của bạn" : @"Mặc định của Zalo · chạm để chọn tệp";
        c.detailTextLabel.numberOfLines = 0;
        c.imageView.image = PVTile(@"music.note");
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        c.selectionStyle = UITableViewCellSelectionStyleDefault;
#endif
    } else if (ip.row == 2) {
        BOOL volume = ip.section == 2;
        c.textLabel.text = volume ? @"Âm lượng" : @"Độ đậm ảnh";
        UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(0,0,MIN(160,t.bounds.size.width*.36),44)];
        slider.tag = ip.section;
        slider.maximumValue = volume ? 1 : .95;
        slider.value = PVStyleSetting(volume?PVStyleVolume:PVStyleOpacity,volume ? .8 : .55,slider.maximumValue);
        slider.accessibilityLabel = c.textLabel.text;
        [slider addTarget:self action:@selector(slide:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = slider;
    } else {
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        c.selectionStyle = UITableViewCellSelectionStyleDefault;
        {
            PVAsset asset = [self asset:ip];
            c.textLabel.text = PVAssetTitle(asset);
            c.detailTextLabel.text = PVAssetName(asset) ?: (asset < PVRingtone ? @"Chọn từ Ảnh" : @"Chọn từ Tệp");
            c.imageView.image = PVAssetGlyph(asset);
            c.imageView.contentMode = UIViewContentModeScaleAspectFit;
            c.detailTextLabel.numberOfLines = 0;
            if (asset < PVRingtone && PVAssetName(asset).length) {
                UIImageView *thumb = [[UIImageView alloc] initWithFrame:CGRectMake(0,0,44,36)];
                thumb.contentMode = UIViewContentModeScaleAspectFill;
                thumb.layer.cornerRadius = 9; thumb.clipsToBounds = YES;
                PVLoadCover(thumb,asset,150);
                c.accessoryView = thumb;
            }
        }
    }
    return c;
}
- (void)toggle:(UISwitch *)s {
    [NSUserDefaults.standardUserDefaults setBool:s.on forKey:PVStyleActive];
    [PVStyleEngine.shared refresh];
    PVRegisterRing();
}
- (void)slide:(UISlider *)s {
    if (s.tag == 2) {
        [NSUserDefaults.standardUserDefaults setFloat:s.value forKey:PVStyleVolume];
        PVStyleEngine.shared.player.volume = s.value;
    } else {
        [NSUserDefaults.standardUserDefaults setFloat:s.value forKey:PVStyleOpacity];
        PVStyleEngine.shared.wall.alpha = s.value;
    }
}
- (void)pick:(PVAsset)asset {
    self.selection = asset;
    if (asset < PVRingtone) {
        PHPickerConfiguration *config = [PHPickerConfiguration new];
        if (asset == PVRingingImage || asset == PVConnectedImage)
            config.filter = [PHPickerFilter anyFilterMatchingSubfilters:@[PHPickerFilter.imagesFilter, PHPickerFilter.videosFilter]];
        else
            config.filter = PHPickerFilter.imagesFilter;
        PHPickerViewController *p = [[PHPickerViewController alloc] initWithConfiguration:config];
        p.delegate = self;
        [self presentViewController:p animated:YES completion:nil];
    } else {
        UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeAudio] asCopy:YES];
        p.delegate = self;
        [self presentViewController:p animated:YES completion:nil];
    }
}
- (void)finished:(NSString *)error {
    dispatch_async(dispatch_get_main_queue(),^{
        self.importing = NO;
        if (!error) [PVStyleEngine.shared preloadAudio];
        // Chosen last, shown first: it takes the place of "Nền cuộc gọi".
        if (!error && (self.selection == PVRingingImage || self.selection == PVConnectedImage))
            [NSUserDefaults.standardUserDefaults setBool:NO forKey:@"pvx.callwall"];
        [self.tableView reloadData]; [self updateHeader];
        if (error) [PVBookUI toast:error];
        else if (![NSUserDefaults.standardUserDefaults boolForKey:PVStyleActive])
            [PVBookUI toast:@"Đã lưu. Bật 'Bật nền và nhạc' ở trên để áp dụng."];
    });
}
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    NSItemProvider *item = results.firstObject.itemProvider;
    if (!item) { if (results.count) [PVBookUI toast:@"Không tải được ảnh đã chọn."]; return; }
    PVAsset asset = self.selection;
    self.importing = YES;
    if ((asset == PVRingingImage || asset == PVConnectedImage) && [item hasItemConformingToTypeIdentifier:UTTypeMovie.identifier]) {
        [item loadFileRepresentationForTypeIdentifier:UTTypeMovie.identifier completionHandler:^(NSURL *url, NSError *error){
            [self finished:url ? PVStoreVideo(asset, url) : @"Không tải được video đã chọn."];
        }];
        return;
    }
    [item loadFileRepresentationForTypeIdentifier:UTTypeImage.identifier completionHandler:^(NSURL *url,NSError *error){
        [self finished:url ? PVStoreAsset(asset,url) : @"Không tải được ảnh đã chọn."];
    }];
}
- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    self.importing = YES;
    PVAsset asset = self.selection;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        [self finished:PVStoreAsset(asset,url)];
    });
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
#ifndef PV_STYLE_DEMO
    if (ip.section == 2 && ip.row == 3) {
        __weak typeof(self) weakSelf = self;
        PVUChooseMessageSound(self, ^{ [weakSelf.tableView reloadData]; });
        return;
    }
#endif
    if (ip.row == 2 || self.importing) return;
#ifdef PV_STYLE_DEMO
    if (ip.section == 0) { PVShowDemo(self); return; }
#else
    if (ip.section == 0) return;
#endif
    PVAsset asset = [self asset:ip];
    [self stopMusic];
    if (!PVAssetName(asset).length && !(asset >= PVRingtone && PVBundledTestSound())) { [self pick:asset]; return; }
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:PVAssetTitle(asset) message:PVAssetName(asset) ?: @"Chưa chọn tệp" preferredStyle:UIAlertControllerStyleActionSheet];
    if (asset >= PVRingtone && PVAssetName(asset).length) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"Nghe thử" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){
            [PVStyleEngine.shared preview:asset];
        }]];
    }
    if (asset >= PVRingtone && PVBundledTestSound()) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"Dùng nhạc test có sẵn" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){
            NSString *err = PVStoreAsset(asset, PVBundledTestSound());
            if (!err) [NSUserDefaults.standardUserDefaults setObject:@"Nhạc test có sẵn" forKey:PVAssetKey(asset)];
            [self finished:err];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Chọn tệp khác" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){ [self pick:asset]; }]];
    if (PVAssetName(asset).length) {
    [sheet addAction:[UIAlertAction actionWithTitle:@"Gỡ khỏi Zalỏ" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a){
        NSURL *url = PVLocalAsset(asset);
        NSURL *vid = PVLocalVideo(asset);
        if ([NSFileManager.defaultManager fileExistsAtPath:url.path] && ![NSFileManager.defaultManager removeItemAtURL:url error:nil]) {
            [PVBookUI toast:@"Không thể gỡ tệp."]; return;
        }
        if (asset >= PVRingtone) {
            NSString *ext = [NSUserDefaults.standardUserDefaults stringForKey:PVAssetExtKey(asset)];
            NSString *base = asset == PVRingtone ? @"ring" : (asset == PVWaiting ? @"wait" : @"profile");
            if (ext.length) {
                NSURL *typed = [url.URLByDeletingLastPathComponent URLByAppendingPathComponent:[NSString stringWithFormat:@"%@.%@", base, ext]];
                [NSFileManager.defaultManager removeItemAtURL:typed error:nil];
            }
            [NSUserDefaults.standardUserDefaults removeObjectForKey:PVAssetExtKey(asset)];
        }
        if (vid) [NSFileManager.defaultManager removeItemAtURL:vid error:nil];
        [NSUserDefaults.standardUserDefaults removeObjectForKey:PVAssetKey(asset)];
        [PVStyleEngine.shared clear];
        if (asset >= PVRingtone) [PVStyleEngine.shared preloadAudio];
        [self updateHeader]; [t reloadData];
    }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = t;
    sheet.popoverPresentationController.sourceRect = [t rectForRowAtIndexPath:ip];
    [self presentViewController:sheet animated:YES completion:nil];
}
@end
UIViewController *PVStyleController(void) { return [[PVThemeController alloc] initWithStyle:UITableViewStyleInsetGrouped]; }

// The call page itself is on screen, not its small window.
BOOL PVStyleCallPageShown(void) {
    UIWindow *window = PVFindCallWindow();
    UIViewController *vc = PVVisibleCall(window.rootViewController,0);
    return vc && fullCall(vc.viewIfLoaded);
}
// A picture chosen for calls comes before the wallpaper.
BOOL PVStyleHasCallPicture(void) {
    return [NSUserDefaults.standardUserDefaults boolForKey:PVStyleActive] && !PVXOwnCallWall() &&
        (PVAssetName(PVRingingImage).length || PVAssetName(PVConnectedImage).length);
}
