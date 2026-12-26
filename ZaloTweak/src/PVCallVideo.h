// SPDX-License-Identifier: GPL-3.0-or-later
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>

/// The picture of a call, written to a movie without sound: the other side with this phone's
/// own camera in the corner, taken where Zalo draws and films them. So it goes on with the
/// call made small over other apps. The sound comes from PVRecorder, which joins the two.
@interface PVCallVideoPart : NSObject
@property (nonatomic, strong) NSURL *url;
@property (nonatomic) double start;    // seconds of the host clock, the one mach_absolute_time counts
@end

@interface PVCallVideo : NSObject      // main thread
- (instancetype)initWithFolder:(NSURL *)folder;
- (void)start;
- (void)stop;
@property (nonatomic, readonly) BOOL on;
/// The finished parts. Waits until the last one is closed; not on main.
- (NSArray<PVCallVideoPart *> *)finishedParts;
/// The parts and the call's sound in one mp4, neither encoded again. `base`: host-clock
/// second at which the sound begins; without sound the first picture is the beginning.
+ (BOOL)join:(NSArray<PVCallVideoPart *> *)parts sound:(NSURL *)sound base:(double)base to:(NSURL *)file seconds:(double *)seconds;
@end

/// Called where Zalo draws the other side (`area`: how large) and where it gets its own camera
/// (`turn`: quarter turns clockwise to stand upright). Cheap unless a call is being filmed.
FOUNDATION_EXPORT BOOL PVCallPictureWanted(void);
FOUNDATION_EXPORT void PVCallPicture(const void *drawer, CVPixelBufferRef picture, double area);
FOUNDATION_EXPORT void PVCallOwnPicture(CVPixelBufferRef picture, int turn);
/// Three planes as the call's decoder leaves them, put together for the movie.
FOUNDATION_EXPORT CVPixelBufferRef PVCallPictureFromPlanes(const uint8_t *const planes[3], const size_t strides[3], size_t width, size_t height) CF_RETURNS_RETAINED;
