// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
//
// This program is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later
// version. See the LICENSE file at the root of this repository.

#import "PVOwnCall.h"
#import "PVStyle.h"
#import "PVRecorder.h"
#import "PVAudioTap.h"
#import "PVLog.h"
#import "PVCallGuard.h"
#import "PVCallVideo.h"
#import "PVBookUI.h"
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CallKit/CallKit.h>
#import <UIKit/UIKit.h>
#include <mach/mach_time.h>

NSString *const PVRecKeyEnabled = @"pvcr.enabled";
NSString *const PVRecKeyOutgoing = @"pvcr.outgoing";
NSString *const PVRecKeyVideo = @"pvcr.video";
NSString *const PVRecKeyButton = @"pvcr.button";
NSString *const PVRecKeyDays = @"pvcr.days";
NSString *const PVRecKeyMaxMB = @"pvcr.maxmb";
NSString *const PVRecorderDidChange = @"PVRecorderDidChange";

static double PVSeconds(uint64_t machDelta) {
    static mach_timebase_info_data_t tb;
    if (!tb.denom) mach_timebase_info(&tb);
    return (double)machDelta * tb.numer / tb.denom / 1e9;
}

@implementation PVRecording
- (BOOL)video { return [_file.pathExtension isEqualToString:@"mp4"]; }
@end

#pragma mark - One stream written to AAC parts

@interface PVPart : NSObject
@property (nonatomic, strong) NSURL *url;
@property (nonatomic) uint64_t start;   // mach time of its first sample
@property (nonatomic) double rate;
@property (nonatomic) int64_t frames;
@end
@implementation PVPart
@end

@interface PVStreamWriter : NSObject
- (instancetype)initWithStream:(PVStream)s folder:(NSURL *)folder;
- (void)drain;
- (void)close;
@property (nonatomic, readonly) NSMutableArray<PVPart *> *parts;
@end

@implementation PVStreamWriter {
    PVStream _stream;
    NSURL *_folder;
    ExtAudioFileRef _file;
    PVPart *_part;
    int16_t *_buf;
}
- (instancetype)initWithStream:(PVStream)s folder:(NSURL *)folder {
    if ((self = [super init])) {
        _stream = s; _folder = folder; _parts = [NSMutableArray array];
        _buf = malloc(sizeof(int16_t) * 96000);
    }
    return self;
}
- (void)dealloc { [self close]; free(_buf); }

- (BOOL)openPartAtRate:(double)rate {
    [self closeFile];
    PVPart *p = [PVPart new];
    p.rate = rate;
    PVPart *prev = _parts.lastObject;
    if (prev) {
        static mach_timebase_info_data_t tb;
        if (!tb.denom) mach_timebase_info(&tb);
        double secs = prev.frames / prev.rate;
        p.start = prev.start + (uint64_t)(secs * 1e9 * tb.denom / tb.numer);
    } else {
        p.start = PVAudioTapStartTime(_stream);
    }
    p.url = [_folder URLByAppendingPathComponent:[NSString stringWithFormat:@"%d-%lu.m4a", (int)_stream, (unsigned long)_parts.count]];
    AudioStreamBasicDescription aac = {0};
    aac.mFormatID = kAudioFormatMPEG4AAC;
    aac.mSampleRate = rate;
    aac.mChannelsPerFrame = 1;
    OSStatus st = ExtAudioFileCreateWithURL((__bridge CFURLRef)p.url, kAudioFileM4AType, &aac, NULL,
                                            kAudioFileFlags_EraseFile, &_file);
    if (st != noErr) { PVLog(@"stream %d: cannot create AAC part (%d) at %.0f Hz", (int)_stream, (int)st, rate); _file = NULL; return NO; }
    // Apple's software encoder: the hardware one belongs to the audio system the call is using.
    UInt32 maker = kAppleSoftwareAudioCodecManufacturer;
    ExtAudioFileSetProperty(_file, kExtAudioFileProperty_CodecManufacturer, sizeof maker, &maker);
    AudioStreamBasicDescription pcm = {0};
    pcm.mFormatID = kAudioFormatLinearPCM;
    pcm.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked;
    pcm.mSampleRate = rate;
    pcm.mChannelsPerFrame = 1;
    pcm.mBitsPerChannel = 16;
    pcm.mBytesPerFrame = pcm.mBytesPerPacket = 2;
    pcm.mFramesPerPacket = 1;
    st = ExtAudioFileSetProperty(_file, kExtAudioFileProperty_ClientDataFormat, sizeof pcm, &pcm);
    if (st != noErr) { PVLog(@"stream %d: client format refused (%d)", (int)_stream, (int)st); ExtAudioFileDispose(_file); _file = NULL; return NO; }
    _part = p;
    [_parts addObject:p];
    PVLog(@"stream %d: part %lu at %.0f Hz", (int)_stream, (unsigned long)_parts.count, rate);
    return YES;
}

- (void)drain {
    for (;;) {
        size_t n = PVAudioTapRead(_stream, _buf, 96000);
        if (!n) return;
        double rate = PVAudioTapRate(_stream);
        if (rate <= 0) rate = 48000;
        if (!_file || fabs(_part.rate - rate) > 1) { if (![self openPartAtRate:rate]) return; }
        AudioBufferList list;
        list.mNumberBuffers = 1;
        list.mBuffers[0].mNumberChannels = 1;
        list.mBuffers[0].mDataByteSize = (UInt32)(n * 2);
        list.mBuffers[0].mData = _buf;
        OSStatus st = ExtAudioFileWrite(_file, (UInt32)n, &list);
        if (st != noErr) PVLog(@"stream %d: write failed (%d)", (int)_stream, (int)st);
        else _part.frames += (int64_t)n;
    }
}
- (void)closeFile { if (_file) { ExtAudioFileDispose(_file); _file = NULL; } }
- (void)close { [self drain]; [self closeFile]; }
@end

#pragma mark - Recorder

@interface PVRecorder () <CXCallObserverDelegate>
@end

@implementation PVRecorder {
    CXCallObserver *_observer;
    NSMutableDictionary<NSUUID *, NSString *> *_names;
    NSUUID *_call;
    BOOL _outgoing;
    NSThread *_writer;
    NSURL *_work;
    PVStreamWriter *_mic, *_remote;
    PVCallVideo *_film;
    BOOL _filmTried, _filmAsked;
    NSUUID *_autoDone;           // recorded on its own once; stopped by hand, it stays stopped
    NSTimer *_watch;             // while a call goes on that is not recorded from its start
    dispatch_group_t _writing;   // left only when the writer thread has closed its files
}

static BOOL PVMayRecord(void) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    return [d boolForKey:PVRecKeyEnabled] || [d boolForKey:PVRecKeyVideo] || [d boolForKey:PVRecKeyButton];
}
+ (instancetype)shared {
    static PVRecorder *r; static dispatch_once_t once;
    dispatch_once(&once, ^{ r = [PVRecorder new]; });
    return r;
}

+ (NSURL *)folder {
    NSURL *docs = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *dir = [docs URLByAppendingPathComponent:@"PVCallRecords" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

- (void)start {
    [NSUserDefaults.standardUserDefaults registerDefaults:@{ PVRecKeyEnabled : @NO, PVRecKeyOutgoing : @YES, PVRecKeyVideo : @NO, PVRecKeyButton : @NO, PVRecKeyDays : @30, PVRecKeyMaxMB : @500 }];
    // The picture used to need the sound's switch. Who had that one off must not find video
    // calls recorded now that each stands for itself.
    NSUserDefaults *settings = NSUserDefaults.standardUserDefaults;
    if (![settings boolForKey:@"pvcr.apart"]) {
        if (![settings boolForKey:PVRecKeyEnabled]) [settings setBool:NO forKey:PVRecKeyVideo];
        [settings setBool:YES forKey:@"pvcr.apart"];
    }
    // Scheduled clean-up: at launch, whenever Zalo comes back, every few hours.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [self tidyRecordings]; });
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [self tidyRecordings]; });
    }];
    [NSTimer scheduledTimerWithTimeInterval:3 * 3600 repeats:YES block:^(NSTimer *t) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [self tidyRecordings]; });
    }];
    _names = [NSMutableDictionary dictionary];
    PVAudioTapWant(PVMayRecord());
    PVAudioTapInstall();
    _observer = [PVCallObserver new];
    PVCallGuardStart(_observer);
    [_observer setDelegate:self queue:dispatch_get_main_queue()];
    PVLog(@"ready, auto-record %@", [NSUserDefaults.standardUserDefaults boolForKey:PVRecKeyEnabled] ? @"on" : @"off");
}

- (void)noteCall:(NSUUID *)uuid name:(NSString *)name {
    PVCallKnown(uuid);
    PVAudioTapWant(PVMayRecord());   // before the call sets up its audio
    if (uuid) dispatch_async(dispatch_get_main_queue(),^{ PVStyleKnownCall(uuid,self->_observer); });
    if (!uuid || name.length == 0) return;
    dispatch_async(dispatch_get_main_queue(), ^{ self->_names[uuid] = name; });
}

- (BOOL)recording { return _call != nil; }
- (NSString *)currentName { return _call ? (_names[_call] ?: @"Cuộc gọi Zalo") : nil; }

- (void)callObserver:(CXCallObserver *)observer callChanged:(CXCall *)call {
    PVCallListed();
    if (call.hasEnded) PVCallStep(@"over"); else if (call.hasConnected) PVCallStep(@"connected");
    PVStyleCallsChanged(observer,call);
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    if (call.hasEnded) {
        if ([call.UUID isEqual:_call]) [self finish];
        [self look];
        return;
    }
    if (!call.hasConnected || _call || !PVCallIsOurs(call.UUID)) return;
    if (![d boolForKey:PVRecKeyEnabled] || (call.isOutgoing && ![d boolForKey:PVRecKeyOutgoing]) || [call.UUID isEqual:_autoDone]) {
        // Whether it is a video call is known only a moment later, and the button can be
        // pressed at any time: so the call is looked at while it lasts.
        if (PVMayRecord()) [self watchCalls];
        return;
    }
    _autoDone = call.UUID;
    [self beginWhenFree:call];
}

- (CXCall *)callNow {
    for (CXCall *c in _observer.calls) if (c.hasConnected && !c.hasEnded && PVCallIsOurs(c.UUID)) return c;
    return nil;
}
- (void)watchCalls {
    if (!_watch) {
        _watch = [NSTimer timerWithTimeInterval:1 target:self selector:@selector(look) userInfo:nil repeats:YES];
        [NSRunLoop.mainRunLoop addTimer:_watch forMode:NSRunLoopCommonModes];
    }
    [self look];
}
- (void)look {
    if (!_watch) return;
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    CXCall *call = [self callNow];
    if (!call) { [_watch invalidate]; _watch = nil; }
    else if (!_call && [d boolForKey:PVRecKeyVideo] && ![call.UUID isEqual:_autoDone] &&
             (!call.isOutgoing || [d boolForKey:PVRecKeyOutgoing]) && PVCallHasVideo()) {
        _autoDone = call.UUID;
        [self beginWhenFree:call];
    }
    BOOL ready = call && !_call && PVCallTalking() && [d boolForKey:PVRecKeyButton];
    if (ready == _ready) return;
    _ready = ready;
    [NSNotificationCenter.defaultCenter postNotificationName:PVRecorderDidChange object:self];
}
- (void)recordNow:(BOOL)film {
    CXCall *call = [self callNow];
    if (_call || !call || !PVCallTalking()) return;
    if (_writing && dispatch_group_wait(_writing, DISPATCH_TIME_NOW) != 0) { [PVBookUI toast:@"Đang lưu bản trước, thử lại sau vài giây"]; return; }
    _starting = YES;
    [self beginCall:call];
    _filmTried = YES; _filmAsked = film;         // chosen by hand, the switches have no say
    [self look];
    NSUUID *uuid = _call;
    NSDate *since = _recordingSince;
    PVLog(@"record: started by hand film=%d", film);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (self->_heard || self->_recordingSince != since || ![self->_call isEqual:uuid]) return;
        PVLog(@"record: started by hand heard nothing");
        [self finish];
        [PVBookUI toast:@"Chưa nghe được tiếng cuộc gọi này. Tắt rồi gọi lại nhé"];
    });
}

- (void)beginWhenFree:(CXCall *)call {
    // The audio rings have one reader. A call that connects right after the
    // last one ended starts only once the previous writer has finished.
    if (_writing && dispatch_group_wait(_writing, DISPATCH_TIME_NOW) != 0) {
        NSUUID *uuid = call.UUID;
        dispatch_group_notify(_writing, dispatch_get_main_queue(), ^{
            if (self->_call) return;
            for (CXCall *c in self->_observer.calls)
                if ([c.UUID isEqual:uuid] && c.hasConnected && !c.hasEnded) { [self beginCall:c]; return; }
        });
        return;
    }
    [self beginCall:call];
}

- (void)beginCall:(CXCall *)call {
    _call = call.UUID;
    _outgoing = call.isOutgoing;
    _recordingSince = [NSDate date];
    _work = [[NSFileManager.defaultManager temporaryDirectory] URLByAppendingPathComponent:
             [@"pvcall-" stringByAppendingString:NSUUID.UUID.UUIDString] isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:_work withIntermediateDirectories:YES attributes:nil error:nil];
    _mic = [[PVStreamWriter alloc] initWithStream:PVStreamMic folder:_work];
    _remote = [[PVStreamWriter alloc] initWithStream:PVStreamRemote folder:_work];
    _writing = dispatch_group_create();
    PVAudioTapBegin();
    PVStreamWriter *mic = _mic, *remote = _remote;
    dispatch_group_t writing = _writing;
    NSUUID *uuid = _call;
    dispatch_group_enter(writing);
    _writer = [[NSThread alloc] initWithBlock:^{
        // Setting up files and an encoder uses the same audio system the call is only just
        // starting in. Wait until the call has been heard for a while; the rings hold what
        // was said meanwhile, so the recording still begins with the first word.
        BOOL settled = NO;
        while (!NSThread.currentThread.isCancelled) {
            if (!settled) {
                uint64_t a = PVAudioTapStartTime(PVStreamMic), b = PVAudioTapStartTime(PVStreamRemote);
                uint64_t first = a && b ? MIN(a, b) : MAX(a, b);
                if (first && PVSeconds(mach_absolute_time() - first) > 2) {
                    settled = YES;
                    dispatch_async(dispatch_get_main_queue(), ^{ [self heardCall:uuid]; });
                }
            }
            if (settled) @autoreleasepool { [mic drain]; [remote drain]; }
            [NSThread sleepForTimeInterval:0.1];
        }
        [mic close]; [remote close];
        dispatch_group_leave(writing);
    }];
    _writer.qualityOfService = NSQualityOfServiceUserInitiated;
    [_writer start];
    PVLog(@"recording %@ call (unit seen: %d)", _outgoing ? @"outgoing" : @"incoming", PVAudioTapSeenCallUnit());
}
- (void)heardCall:(NSUUID *)uuid {
    if (![_call isEqual:uuid]) return;
    _heard = YES;
    _starting = NO;
    _recordingSince = [NSDate dateWithTimeIntervalSinceNow:-2];
    [NSNotificationCenter.defaultCenter postNotificationName:PVRecorderDidChange object:self];
    if (_filmAsked) { _filmAsked = NO; [self film:YES]; }
}

- (BOOL)filming { return _film.on; }
- (void)film:(BOOL)on {
    if (!_call) return;
    _filmTried = YES;                            // the choice made by hand holds for this call
    if (on && !_film) _film = [[PVCallVideo alloc] initWithFolder:_work];
    if (on) [_film start]; else [_film stop];
    [NSNotificationCenter.defaultCenter postNotificationName:PVRecorderDidChange object:self];
}
- (void)filmIfVideo {
    if (_filmTried || !_heard || ![NSUserDefaults.standardUserDefaults boolForKey:PVRecKeyVideo] || !PVCallHasVideo()) return;
    [self film:YES];
}
- (void)stopCurrent {
    if (!_call) return;
    [self finish];
    if ([NSUserDefaults.standardUserDefaults boolForKey:PVRecKeyButton] && [self callNow]) [self watchCalls];
}

- (void)finish {
    NSString *name = self.currentName;
    NSDate *date = _recordingSince;
    BOOL outgoing = _outgoing;
    NSURL *work = _work;
    PVStreamWriter *mic = _mic, *remote = _remote;
    dispatch_group_t writing = _writing;
    PVCallVideo *film = _film;
    [film stop];
    _film = nil; _filmTried = _filmAsked = NO;
    PVAudioTapEnd();
    [_writer cancel];
    _heard = _starting = NO;
    _call = nil; _writer = nil; _mic = _remote = nil; _recordingSince = nil;
    [NSNotificationCenter.defaultCenter postNotificationName:PVRecorderDidChange object:self];

    // The export can outlive the app's time in the foreground after a call.
    __block UIBackgroundTaskIdentifier task = [UIApplication.sharedApplication beginBackgroundTaskWithExpirationHandler:^{
        [UIApplication.sharedApplication endBackgroundTask:task]; task = UIBackgroundTaskInvalid;
    }];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        // Export only once the writer has closed every part: reading parts the
        // writer is still appending to gave truncated or empty files.
        if (dispatch_group_wait(writing, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC)) != 0) {
            PVLog(@"writer still busy after 30 s, waiting");
            dispatch_group_wait(writing, DISPATCH_TIME_FOREVER);
        }
        PVLog(@"call ended: mic parts %lu (dropped %llu), remote parts %lu (dropped %llu)",
              (unsigned long)mic.parts.count, PVAudioTapDropped(PVStreamMic),
              (unsigned long)remote.parts.count, PVAudioTapDropped(PVStreamRemote));
        if (![self exportMic:mic.parts remote:remote.parts film:film.finishedParts work:work name:name date:date outgoing:outgoing])
            [self keepParts:[mic.parts arrayByAddingObjectsFromArray:remote.parts] name:name date:date outgoing:outgoing];
        [NSFileManager.defaultManager removeItemAtURL:work error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSNotificationCenter.defaultCenter postNotificationName:PVRecorderDidChange object:self];
            if (task != UIBackgroundTaskInvalid) [UIApplication.sharedApplication endBackgroundTask:task];
        });
    });
}

static NSString *PVRecordingName(NSString *name, NSDate *date) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.dateFormat = @"yyyy-MM-dd HH.mm.ss";
    NSString *safe = [[name componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/\\:?*\"<>|"]] componentsJoinedByString:@"_"];
    return [NSString stringWithFormat:@"%@ %@", safe.length ? safe : @"Cuoc goi", [f stringFromDate:date ?: [NSDate date]]];
}

/// A finished file goes in with its details already beside it, so a clean-up
/// running at that moment never meets a recording without a date (it took
/// such a file for the oldest one and deleted it).
- (BOOL)storeFile:(NSURL *)file as:(NSString *)title meta:(NSDictionary *)meta {
    NSURL *out = [[PVRecorder folder] URLByAppendingPathComponent:[title stringByAppendingPathExtension:file.pathExtension.length ? file.pathExtension : @"m4a"]];
    NSURL *side = [out URLByAppendingPathExtension:@"json"];
    NSFileManager *fm = NSFileManager.defaultManager;
    [[NSJSONSerialization dataWithJSONObject:meta options:0 error:nil] writeToURL:side atomically:YES];
    [fm removeItemAtURL:out error:nil];
    if ([fm moveItemAtURL:file toURL:out error:nil]) return YES;
    [fm removeItemAtURL:side error:nil];
    return NO;
}

/// Joining the two sides failed (the app was suspended, no space…): keep each
/// side as its own recording rather than losing the call.
- (void)keepParts:(NSArray<PVPart *> *)parts name:(NSString *)name date:(NSDate *)date outgoing:(BOOL)outgoing {
    NSUInteger kept = 0;
    for (PVPart *p in parts) {
        double seconds = p.rate > 0 ? p.frames / p.rate : 0;
        if (seconds < 1) continue;
        NSString *side = [p.url.lastPathComponent hasPrefix:[NSString stringWithFormat:@"%d-", (int)PVStreamMic]] ? @"tiếng của bạn" : @"đầu bên kia";
        NSString *shown = [NSString stringWithFormat:@"%@ (%@)", name.length ? name : @"Cuộc gọi", side];
        NSString *title = [NSString stringWithFormat:@"%@ %lu", PVRecordingName(shown, date), (unsigned long)++kept];
        [self storeFile:p.url as:title meta:@{ @"name" : shown, @"direction" : outgoing ? @"out" : @"in",
            @"date" : @((date ?: [NSDate date]).timeIntervalSince1970), @"duration" : @(seconds) }];
    }
    PVLog(@"record: kept %lu separate parts", (unsigned long)kept);
}

/// NO only when there was a recording and it could not be put together.
- (BOOL)exportMic:(NSArray<PVPart *> *)mic remote:(NSArray<PVPart *> *)remote film:(NSArray<PVCallVideoPart *> *)film work:(NSURL *)work
             name:(NSString *)name date:(NSDate *)date outgoing:(BOOL)outgoing {
    NSArray<PVPart *> *all = [mic arrayByAddingObjectsFromArray:remote];
    uint64_t base = UINT64_MAX;
    for (PVPart *p in all) if (p.frames > 0 && p.start && p.start < base) base = p.start;
    NSDictionary *(^details)(double) = ^(double length) {
        return @{ @"name" : name ?: @"", @"direction" : outgoing ? @"out" : @"in",
                  @"date" : @((date ?: [NSDate date]).timeIntervalSince1970), @"duration" : @(length) };
    };
    NSURL *movie = [work URLByAppendingPathComponent:@"joined.mp4"];
    double length = 0;
    if (base == UINT64_MAX) {
        if (film.count && [PVCallVideo join:film sound:nil base:0 to:movie seconds:&length] &&
            [self storeFile:movie as:PVRecordingName(name, date) meta:details(length)]) { [self tidyRecordings]; return YES; }
        PVLog(@"nothing captured, no file saved"); return YES;
    }

    AVMutableComposition *mix = [AVMutableComposition composition];
    for (NSArray<PVPart *> *parts in @[ mic, remote ]) {
        AVMutableCompositionTrack *track = nil;
        for (PVPart *p in parts) {
            if (p.frames <= 0) continue;
            AVURLAsset *asset = [AVURLAsset URLAssetWithURL:p.url options:@{ AVURLAssetPreferPreciseDurationAndTimingKey : @YES }];
            AVAssetTrack *src = [asset tracksWithMediaType:AVMediaTypeAudio].firstObject;
            if (!src) continue;
            if (!track) track = [mix addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:kCMPersistentTrackID_Invalid];
            CMTime at = CMTimeMakeWithSeconds(PVSeconds(p.start - base), 48000);
            NSError *err = nil;
            [track insertTimeRange:CMTimeRangeMake(kCMTimeZero, asset.duration) ofTrack:src atTime:at error:&err];
            if (err) PVLog(@"insert failed: %@", err.localizedDescription);
        }
    }
    double seconds = CMTimeGetSeconds(mix.duration);
    if (!(seconds >= 1)) {
        for (PVPart *p in all) if (p.rate > 0 && p.frames / p.rate >= 1) return NO;   // recorded, but the parts could not be read
        PVLog(@"recording shorter than 1 s, discarded"); return YES;
    }
    NSURL *out = [work URLByAppendingPathComponent:@"joined.m4a"];

    AVAssetExportSession *ex = [[AVAssetExportSession alloc] initWithAsset:mix presetName:AVAssetExportPresetAppleM4A];
    ex.outputURL = out;
    ex.outputFileType = AVFileTypeAppleM4A;
    NSMutableArray<AVAudioMixInputParameters *> *mixParams = [NSMutableArray array];
    for (AVAssetTrack *t in [mix tracksWithMediaType:AVMediaTypeAudio]) {
        AVMutableAudioMixInputParameters *p = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:t];
        [p setVolume:1.0f atTime:kCMTimeZero];
        [mixParams addObject:p];
    }
    if (mixParams.count) {
        AVMutableAudioMix *audioMix = [AVMutableAudioMix audioMix];
        audioMix.inputParameters = mixParams;
        ex.audioMix = audioMix;
    }
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [ex exportAsynchronouslyWithCompletionHandler:^{ dispatch_semaphore_signal(done); }];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    if (ex.status != AVAssetExportSessionStatusCompleted) { PVLog(@"export failed: %@", ex.error.localizedDescription); return NO; }

    if (film.count) {
        if ([PVCallVideo join:film sound:out base:PVSeconds(base) to:movie seconds:&length]) { out = movie; seconds = length; }
        else [NSFileManager.defaultManager removeItemAtURL:movie error:nil];   // the sound alone, then
    }
    if (![self storeFile:out as:PVRecordingName(name, date) meta:details(seconds)]) { PVLog(@"export: could not store the file"); return NO; }
    PVLog(@"saved recording (%.0f s)", seconds);
    [self tidyRecordings];   // full? the oldest make room for this one
    return YES;
}

- (NSArray<PVRecording *> *)recordings {
    NSArray<NSURL *> *files = [NSFileManager.defaultManager contentsOfDirectoryAtURL:[PVRecorder folder]
                                                          includingPropertiesForKeys:nil options:0 error:nil];
    NSMutableArray *list = [NSMutableArray array];
    for (NSURL *u in files) {
        if (![@[ @"m4a", @"mp4" ] containsObject:u.pathExtension]) continue;
        PVRecording *r = [PVRecording new];
        r.file = u;
        NSDictionary *meta = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:[u URLByAppendingPathExtension:@"json"]] ?: [NSData data] options:0 error:nil];
        r.name = [meta[@"name"] length] ? meta[@"name"] : u.URLByDeletingPathExtension.lastPathComponent;
        r.direction = meta[@"direction"] ?: @"in";
        r.date = meta[@"date"] ? [NSDate dateWithTimeIntervalSince1970:[meta[@"date"] doubleValue]] : nil;
        r.duration = [meta[@"duration"] doubleValue];
        [list addObject:r];
    }
    [list sortUsingComparator:^NSComparisonResult(PVRecording *a, PVRecording *b) { return [b.date ?: NSDate.distantPast compare:a.date ?: NSDate.distantPast]; }];
    return list;
}

static unsigned long long PVFileBytes(NSURL *u) {
    NSNumber *n = nil; [u getResourceValue:&n forKey:NSURLFileSizeKey error:nil];
    return n.unsignedLongLongValue;
}

- (unsigned long long)usedBytes {
    unsigned long long total = 0;
    for (PVRecording *r in [self recordings]) total += PVFileBytes(r.file) + PVFileBytes([r.file URLByAppendingPathExtension:@"json"]);
    return total;
}

- (void)tidyRecordings {
    @synchronized (self) {
        if (self.recording) return;                                   // never while a call is being written
        NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
        NSInteger days = [d integerForKey:PVRecKeyDays];
        unsigned long long cap = (unsigned long long)MAX([d integerForKey:PVRecKeyMaxMB], 50) * 1024 * 1024;
        NSMutableArray<PVRecording *> *list = [[self recordings] mutableCopy];   // newest first
        NSUInteger removed = 0;
        if (days > 0) {
            NSDate *cutoff = [NSDate dateWithTimeIntervalSinceNow:-days * 86400.0];
            for (PVRecording *r in [list copy]) if (r.date && [r.date compare:cutoff] == NSOrderedAscending) {
                [NSFileManager.defaultManager removeItemAtURL:r.file error:nil];
                [NSFileManager.defaultManager removeItemAtURL:[r.file URLByAppendingPathExtension:@"json"] error:nil];
                [list removeObject:r]; removed++;
            }
        }
        unsigned long long total = 0;
        for (PVRecording *r in list) total += PVFileBytes(r.file);
        while (total > cap && list.count > 1) {                       // keep at least the newest
            PVRecording *old = list.lastObject;
            total -= MIN(total, PVFileBytes(old.file));
            [NSFileManager.defaultManager removeItemAtURL:old.file error:nil];
            [NSFileManager.defaultManager removeItemAtURL:[old.file URLByAppendingPathExtension:@"json"] error:nil];
            [list removeLastObject]; removed++;
        }
        if (!removed) return;
        PVLog(@"record: tidied %lu", (unsigned long)removed);
    }
    dispatch_async(dispatch_get_main_queue(), ^{ [NSNotificationCenter.defaultCenter postNotificationName:PVRecorderDidChange object:self]; });
}

- (void)deleteRecording:(PVRecording *)r {
    [NSFileManager.defaultManager removeItemAtURL:r.file error:nil];
    [NSFileManager.defaultManager removeItemAtURL:[r.file URLByAppendingPathExtension:@"json"] error:nil];
    [NSNotificationCenter.defaultCenter postNotificationName:PVRecorderDidChange object:self];
}
@end
