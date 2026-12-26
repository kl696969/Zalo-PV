// SPDX-License-Identifier: GPL-3.0-or-later
#import "PVCallVideo.h"
#import "PVLog.h"
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#include <stdatomic.h>

@implementation PVCallVideoPart
@end

// iOS's own screen capture gave white films: it takes the app's main window, and a call has
// a window of its own above that. So the pictures are taken where Zalo draws and films them.
static _Atomic(bool) gKeeping;                   // a call is being filmed
static _Atomic(int) gWaiting;                    // pictures on their way to the writer
static __weak PVCallVideo *gKeeper;

@interface PVCallVideo ()
- (void)drawn:(CVPixelBufferRef)picture by:(const void *)drawer area:(double)area;
- (void)own:(CVPixelBufferRef)picture turn:(int)turn;
@end

#pragma mark - Two pictures in one

static BOOL twoPlanes(CVPixelBufferRef p) {
    OSType kind = CVPixelBufferGetPixelFormatType(p);
    return kind == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || kind == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange;
}
// Draws `from` over the box (x y w h, all even) of `to`, turned by quarter turns clockwise.
// Brightness is brought to the range the film uses. Both are locked by the caller.
static void place(CVPixelBufferRef to, size_t x, size_t y, size_t w, size_t h, CVPixelBufferRef from, int turn) {
    BOOL full = CVPixelBufferGetPixelFormatType(from) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange;
    static uint8_t light[256], tint[256], same[256];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (int i = 0; i < 256; i++) {
            light[i] = (uint8_t)(16 + i * 219 / 255); tint[i] = (uint8_t)(128 + (i - 128) * 224 / 255); same[i] = (uint8_t)i;
        }
    });
    for (int plane = 0; plane < 2; plane++) {
        int step = plane + 1;                    // colour has half the rows and columns, two bytes each
        const uint8_t *src = CVPixelBufferGetBaseAddressOfPlane(from, plane);
        uint8_t *dst = CVPixelBufferGetBaseAddressOfPlane(to, plane);
        size_t ss = CVPixelBufferGetBytesPerRowOfPlane(from, plane), ds = CVPixelBufferGetBytesPerRowOfPlane(to, plane);
        size_t sw = CVPixelBufferGetWidthOfPlane(from, plane), sh = CVPixelBufferGetHeightOfPlane(from, plane);
        size_t bw = w / step, bh = h / step;
        const uint8_t *map = !full ? same : plane ? tint : light;
        if (!src || !dst || !sw || !sh) return;
        for (size_t j = 0; j < bh; j++) {
            uint8_t *row = dst + (y / step + j) * ds + x;
            for (size_t i = 0; i < bw; i++) {
                size_t u, v;                     // where this dot is in the picture as the camera left it
                if (turn == 1) { u = j * sw / bh; v = sh - 1 - i * sh / bw; }
                else if (turn == 3) { u = sw - 1 - j * sw / bh; v = i * sh / bw; }
                else if (turn == 2) { u = sw - 1 - i * sw / bw; v = sh - 1 - j * sh / bh; }
                else { u = i * sw / bw; v = j * sh / bh; }
                const uint8_t *dot = src + v * ss + u * step;
                if (plane) { row[2 * i] = map[dot[0]]; row[2 * i + 1] = map[dot[1]]; }
                else row[i] = map[dot[0]];
            }
        }
    }
}

@implementation PVCallVideo {
    NSURL *_folder;
    dispatch_queue_t _q;                         // the writer and everything below it
    AVAssetWriter *_writer;
    AVAssetWriterInput *_input;
    PVCallVideoPart *_part;
    CMTime _last;
    NSUInteger _frames;
    int _w, _h, _failed;                         // one size for every part, as one track needs
    BOOL _open;
    NSMutableArray<PVCallVideoPart *> *_parts;
    dispatch_group_t _closing;
    const void *_drawer;                         // whose picture is kept, how large, since when
    double _area;
    CFTimeInterval _seen, _ownSeen;
    CVPixelBufferRef _own;                       // this phone's camera, the last picture
    int _ownTurn;
    CVPixelBufferPoolRef _pool;
    size_t _poolW, _poolH;
}
- (instancetype)initWithFolder:(NSURL *)folder {
    if (!(self = [super init])) return nil;
    _folder = folder;
    _q = dispatch_queue_create("pv.call.video", DISPATCH_QUEUE_SERIAL);
    _parts = [NSMutableArray array];
    _closing = dispatch_group_create();
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(left) name:UIApplicationDidEnterBackgroundNotification object:nil];
    return self;
}
- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    if (_own) CVPixelBufferRelease(_own);
    if (_pool) CVPixelBufferPoolRelease(_pool);
}

- (void)start {
    if (_on) return;
    _on = YES;
    [self open];
    gKeeper = self;
    atomic_store(&gKeeping, true);
}
- (void)stop {
    if (!_on) return;
    _on = NO;
    atomic_store(&gKeeping, false);
    [self close];
    dispatch_async(_q, ^{                        // the camera has few of these to give
        if (self->_own) CVPixelBufferRelease(self->_own);
        self->_own = NULL;
    });
}
- (void)open { dispatch_async(_q, ^{ self->_open = YES; self->_failed = 0; }); }
// iOS stops an encoder when its app is left: close what there is and go on with a new one.
- (void)left {
    if (!_on) return;
    [self close];
    [self open];
}

// From Zalo's drawing thread. The rest is done here: the call never waits for it.
- (void)drawn:(CVPixelBufferRef)picture by:(const void *)drawer area:(double)area {
    CVPixelBufferRetain(picture);
    dispatch_async(_q, ^{
        // Several people in a group call, or two sizes of one: the largest on the screen is
        // kept, and another only once that one has been gone a while.
        CFTimeInterval now = CACurrentMediaTime();
        if (!self->_drawer || self->_drawer == drawer || now - self->_seen > 1.5 || area > self->_area * 1.2) {
            self->_drawer = drawer; self->_area = area; self->_seen = now;
            [self film:picture];
        }
        CVPixelBufferRelease(picture);
        atomic_fetch_sub(&gWaiting, 1);
    });
}
- (void)own:(CVPixelBufferRef)picture turn:(int)turn {
    CVPixelBufferRetain(picture);
    dispatch_async(_q, ^{
        if (self->_own) CVPixelBufferRelease(self->_own);
        self->_own = picture; self->_ownTurn = turn; self->_ownSeen = CACurrentMediaTime();
        if (self->_ownSeen - self->_seen > 1.2) [self film:NULL];   // the other side shows nothing
        atomic_fetch_sub(&gWaiting, 1);
    });
}

// On _q. The other side's picture with this phone's own in the corner, or the latter alone.
- (void)film:(CVPixelBufferRef)picture {
    CMTime at = CMClockGetTime(CMClockGetHostTimeClock());
    if (!_open || (_writer && CMTIME_IS_VALID(_last) && CMTimeGetSeconds(CMTimeSubtract(at, _last)) < 1.0 / 31)) return;
    CVPixelBufferRef own = _own && CACurrentMediaTime() - _ownSeen < .7 && twoPlanes(_own) ? _own : NULL;
    if (picture && !twoPlanes(picture)) own = NULL;
    if (!picture && !own) return;
    if (!own) { [self write:picture at:at]; return; }
    size_t ow = CVPixelBufferGetWidth(own), oh = CVPixelBufferGetHeight(own);
    if (_ownTurn & 1) { size_t t = ow; ow = oh; oh = t; }
    size_t w = picture ? CVPixelBufferGetWidth(picture) & ~(size_t)1 : ow & ~(size_t)1;
    size_t h = picture ? CVPixelBufferGetHeight(picture) & ~(size_t)1 : oh & ~(size_t)1;
    if (w < 32 || h < 32) return;
    if (!_pool || _poolW != w || _poolH != h) {
        if (_pool) CVPixelBufferPoolRelease(_pool);
        _pool = NULL;
        NSDictionary *kind = @{ (id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
            (id)kCVPixelBufferWidthKey : @(w), (id)kCVPixelBufferHeightKey : @(h), (id)kCVPixelBufferIOSurfacePropertiesKey : @{} };
        if (CVPixelBufferPoolCreate(kCFAllocatorDefault, NULL, (__bridge CFDictionaryRef)kind, &_pool)) { _pool = NULL; return; }
        _poolW = w; _poolH = h;
    }
    CVPixelBufferRef both = NULL;
    if (CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, _pool, &both)) return;
    CVPixelBufferLockBaseAddress(both, 0);
    CVPixelBufferLockBaseAddress(own, kCVPixelBufferLock_ReadOnly);
    if (picture) {
        CVPixelBufferLockBaseAddress(picture, kCVPixelBufferLock_ReadOnly);
        place(both, 0, 0, w, h, picture, 0);
        CVPixelBufferUnlockBaseAddress(picture, kCVPixelBufferLock_ReadOnly);
        size_t bw = (size_t)(MIN(w, h) * .3) & ~(size_t)1, bh = (bw * oh / ow) & ~(size_t)1, gap = (size_t)(MIN(w, h) * .03) & ~(size_t)1;
        if (bw >= 16 && bh >= 16 && bh + gap < h) place(both, w - bw - gap, gap, bw, bh, own, _ownTurn);
    } else place(both, 0, 0, w, h, own, _ownTurn);
    CVPixelBufferUnlockBaseAddress(own, kCVPixelBufferLock_ReadOnly);
    CVPixelBufferUnlockBaseAddress(both, 0);
    [self write:both at:at];
    CVPixelBufferRelease(both);
}
- (void)write:(CVPixelBufferRef)picture at:(CMTime)at {
    if (!_writer && ![self beginWith:picture at:at]) return;
    if (_writer.status == AVAssetWriterStatusFailed) {   // begin again
        PVLog(@"film: stopped frames=%lu code=%ld", (unsigned long)_frames, (long)_writer.error.code);
        if (_frames) [_parts addObject:_part];
        _writer = nil; _input = nil; _part = nil;
        if (++_failed > 5) _open = NO;
        return;
    }
    if (_writer.status != AVAssetWriterStatusWriting || !_input.readyForMoreMediaData) return;
    CMVideoFormatDescriptionRef kind = NULL;
    CMSampleBufferRef sample = NULL;
    CMSampleTimingInfo when = { kCMTimeInvalid, at, kCMTimeInvalid };
    if (!CMVideoFormatDescriptionCreateForImageBuffer(kCFAllocatorDefault, picture, &kind) &&
        !CMSampleBufferCreateReadyWithImageBuffer(kCFAllocatorDefault, picture, kind, &when, &sample) && [_input appendSampleBuffer:sample]) { _last = at; _frames++; }
    if (sample) CFRelease(sample);
    if (kind) CFRelease(kind);
}
- (BOOL)beginWith:(CVPixelBufferRef)picture at:(CMTime)at {
    size_t w = CVPixelBufferGetWidth(picture), h = CVPixelBufferGetHeight(picture);
    if (!_w) {                                   // the first picture settles it; later ones are fitted in
        double k = 720.0 / MIN(w, h);
        _w = (int)(w * k / 2) * 2; _h = (int)(h * k / 2) * 2;
        if (MAX(_w, _h) > 1600) { _w = w > h ? 1280 : 720; _h = w > h ? 720 : 1280; }
    }
    NSDictionary *how = @{ AVVideoCodecKey : AVVideoCodecTypeH264, AVVideoWidthKey : @(_w), AVVideoHeightKey : @(_h),
        AVVideoScalingModeKey : AVVideoScalingModeResizeAspect,
        AVVideoCompressionPropertiesKey : @{ AVVideoAverageBitRateKey : @2000000, AVVideoMaxKeyFrameIntervalKey : @60, AVVideoExpectedSourceFrameRateKey : @30 } };
    PVCallVideoPart *part = [PVCallVideoPart new];
    part.url = [_folder URLByAppendingPathComponent:[NSString stringWithFormat:@"film-%@.mov", NSUUID.UUID.UUIDString]];
    part.start = CMTimeGetSeconds(at);
    NSError *error = nil;
    AVAssetWriter *writer = [AVAssetWriter assetWriterWithURL:part.url fileType:AVFileTypeQuickTimeMovie error:&error];
    if (![writer canApplyOutputSettings:how forMediaType:AVMediaTypeVideo]) writer = nil;
    AVAssetWriterInput *input = writer ? [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:how] : nil;
    input.expectsMediaDataInRealTime = YES;
    writer.movieFragmentInterval = CMTimeMake(2, 1);   // readable up to here if iOS or Zalo ends it
    if (input && [writer canAddInput:input]) [writer addInput:input]; else writer = nil;
    if (![writer startWriting]) {
        PVLog(@"film: cannot write code=%ld", (long)(error ?: writer.error).code);
        if (++_failed > 5) _open = NO;
        return NO;
    }
    [writer startSessionAtSourceTime:at];
    PVLog(@"film: begins %zux%zu as %dx%d own=%d", w, h, _w, _h, _own != NULL);
    _writer = writer; _input = input; _part = part; _last = kCMTimeInvalid; _frames = 0;
    return YES;
}
- (void)close {
    dispatch_group_enter(_closing);
    BOOL small = UIApplication.sharedApplication.applicationState == UIApplicationStateBackground;
    dispatch_async(_q, ^{
        self->_open = NO;
        AVAssetWriter *writer = self->_writer;
        PVCallVideoPart *part = self->_part;
        NSUInteger frames = self->_frames;
        AVAssetWriterInput *input = self->_input;
        self->_writer = nil; self->_input = nil; self->_part = nil;
        if (!writer) { dispatch_group_leave(self->_closing); return; }
        // Added before it is finished: if iOS cuts the last seconds off, the rest still opens.
        if (frames) [self->_parts addObject:part];
        if (writer.status != AVAssetWriterStatusWriting) {
            PVLog(@"film: part frames=%lu small=%d code=%ld", (unsigned long)frames, small, (long)writer.error.code);
            dispatch_group_leave(self->_closing);
            return;
        }
        [input markAsFinished];
        [writer finishWritingWithCompletionHandler:^{
            PVLog(@"film: part frames=%lu small=%d code=%ld", (unsigned long)frames, small, (long)writer.error.code);
            dispatch_group_leave(self->_closing);
        }];
    });
}
- (NSArray<PVCallVideoPart *> *)finishedParts {
    dispatch_group_wait(_closing, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC));
    __block NSArray *all;
    dispatch_sync(_q, ^{ all = [self->_parts copy]; });
    return all;
}

+ (BOOL)join:(NSArray<PVCallVideoPart *> *)parts sound:(NSURL *)sound base:(double)base to:(NSURL *)file seconds:(double *)seconds {
    if (!parts.count) return NO;
    NSDictionary *exact = @{ AVURLAssetPreferPreciseDurationAndTimingKey : @YES };
    AVMutableComposition *film = [AVMutableComposition composition];
    AVMutableCompositionTrack *pictures = nil;
    CMTime end = kCMTimeZero;
    if (!sound) base = parts.firstObject.start;
    for (PVCallVideoPart *part in parts) {
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:part.url options:exact];
        AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
        if (!track) continue;
        CMTimeRange range = track.timeRange;
        CMTime at = CMTimeMakeWithSeconds(part.start - base, 600);
        if (CMTimeCompare(at, end) < 0) {        // begins before the sound, or before the last part ended
            CMTime cut = CMTimeSubtract(end, at);
            if (CMTimeCompare(cut, range.duration) >= 0) continue;
            range = CMTimeRangeMake(CMTimeAdd(range.start, cut), CMTimeSubtract(range.duration, cut));
            at = end;
        }
        if (!pictures) {
            pictures = [film addMutableTrackWithMediaType:AVMediaTypeVideo preferredTrackID:kCMPersistentTrackID_Invalid];
            pictures.preferredTransform = track.preferredTransform;
        }
        NSError *error = nil;
        if ([pictures insertTimeRange:range ofTrack:track atTime:at error:&error]) end = CMTimeAdd(at, range.duration);
        else PVLog(@"film: part refused code=%ld", (long)error.code);
    }
    if (!pictures || CMTimeGetSeconds(end) < 1) return NO;
    if (sound) {
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:sound options:exact];
        AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeAudio].firstObject;
        if (!track || ![[film addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:kCMPersistentTrackID_Invalid]
                insertTimeRange:track.timeRange ofTrack:track atTime:kCMTimeZero error:nil]) return NO;
    }
    AVAssetExportSession *out = [[AVAssetExportSession alloc] initWithAsset:film presetName:AVAssetExportPresetPassthrough];
    out.outputURL = file;
    out.outputFileType = AVFileTypeMPEG4;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [out exportAsynchronouslyWithCompletionHandler:^{ dispatch_semaphore_signal(done); }];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    PVLog(@"film: joined parts=%lu sound=%d code=%ld", (unsigned long)parts.count, sound != nil, (long)out.error.code);
    if (seconds) *seconds = CMTimeGetSeconds(film.duration);
    return out.status == AVAssetExportSessionStatusCompleted;
}
@end

BOOL PVCallPictureWanted(void) { return atomic_load_explicit(&gKeeping, memory_order_relaxed); }
static PVCallVideo *keeper(void) {
    PVCallVideo *one = PVCallPictureWanted() ? gKeeper : nil;
    if (!one) return nil;
    if (atomic_fetch_add(&gWaiting, 1) >= 4) { atomic_fetch_sub(&gWaiting, 1); return nil; }   // behind: leave this one out
    return one;
}
void PVCallPicture(const void *drawer, CVPixelBufferRef picture, double area) {
    if (picture) [keeper() drawn:picture by:drawer area:area];
}
void PVCallOwnPicture(CVPixelBufferRef picture, int turn) {
    if (picture) [keeper() own:picture turn:turn];
}
CVPixelBufferRef PVCallPictureFromPlanes(const uint8_t *const planes[3], const size_t strides[3], size_t width, size_t height) {
    CVPixelBufferRef out = NULL;
    NSDictionary *kind = @{ (id)kCVPixelBufferIOSurfacePropertiesKey : @{} };
    if (!width || !height || strides[0] < width || CVPixelBufferCreate(kCFAllocatorDefault, width, height,
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, (__bridge CFDictionaryRef)kind, &out)) return NULL;
    size_t half = (width + 1) / 2, rows = (height + 1) / 2;
    if (strides[1] < half || strides[2] < half || CVPixelBufferLockBaseAddress(out, 0)) { CVPixelBufferRelease(out); return NULL; }
    uint8_t *y = CVPixelBufferGetBaseAddressOfPlane(out, 0), *uv = CVPixelBufferGetBaseAddressOfPlane(out, 1);
    size_t ys = CVPixelBufferGetBytesPerRowOfPlane(out, 0), uvs = CVPixelBufferGetBytesPerRowOfPlane(out, 1);
    size_t uvw = MIN(half, CVPixelBufferGetWidthOfPlane(out, 1)), uvh = MIN(rows, CVPixelBufferGetHeightOfPlane(out, 1));
    for (size_t i = 0; i < height; i++) memcpy(y + i * ys, planes[0] + i * strides[0], width);
    for (size_t i = 0; i < uvh; i++) {
        const uint8_t *u = planes[1] + i * strides[1], *v = planes[2] + i * strides[2];
        uint8_t *to = uv + i * uvs;
        for (size_t j = 0; j < uvw; j++) { to[2 * j] = u[j]; to[2 * j + 1] = v[j]; }
    }
    CVPixelBufferUnlockBaseAddress(out, 0);
    return out;
}
