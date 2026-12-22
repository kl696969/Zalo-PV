// SPDX-License-Identifier: GPL-3.0-or-later
// PVCallGuard — see PVCallGuard.h. Written for Zalỏ Business by iOSVN.
#import "PVCallGuard.h"
#import "PVLog.h"
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/message.h>
#include <stdatomic.h>
#include <dlfcn.h>
#include <pthread.h>
#include <mach/mach.h>

static CXCallObserver *gCalls;
static _Atomic double gComing;

dispatch_queue_t PVAudioQueue(void) {
    static dispatch_queue_t q; static dispatch_once_t once;
    dispatch_once(&once, ^{
        q = dispatch_queue_create("pv.audio", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    });
    return q;
}
static BOOL liveCall(void) {
    for (CXCall *c in gCalls.calls) if (!c.hasEnded) return YES;
    return NO;
}
BOOL PVCallNear(void) { return CACurrentMediaTime() - atomic_load(&gComing) < 6 || liveCall(); }

#pragma mark - What a frozen call is waiting for

// Written to the log only when the main thread or Zalo's call queue has not answered for
// four seconds during a call: which code each thread stands in, as file + offset. No
// names, numbers or message text.
#define PV_FRAMES 28
#define PV_THREADS 96
typedef struct { int count; uintptr_t pc[PV_FRAMES]; } PVTrace;

static uintptr_t plain(uintptr_t p) { return p & 0x0000007FFFFFFFFFULL; }   // without the signature bits
static BOOL readTwo(uintptr_t at, uintptr_t out[2]) {
    vm_size_t got = 0;
    return vm_read_overwrite(mach_task_self(), at, sizeof(uintptr_t) * 2, (vm_address_t)out, &got) == KERN_SUCCESS &&
           got == sizeof(uintptr_t) * 2;
}
// Between suspend and resume nothing here may allocate or take a lock: the stopped
// thread could be holding it.
static void traceThread(thread_t thread, PVTrace *t) {
    t->count = 0;
#if defined(__arm64__)
    if (thread_suspend(thread) != KERN_SUCCESS) return;
    arm_thread_state64_t st;
    mach_msg_type_number_t n = ARM_THREAD_STATE64_COUNT;
    if (thread_get_state(thread, ARM_THREAD_STATE64, (thread_state_t)&st, &n) == KERN_SUCCESS) {
        t->pc[t->count++] = plain((uintptr_t)arm_thread_state64_get_pc(st));
        t->pc[t->count++] = plain((uintptr_t)arm_thread_state64_get_lr(st));
        uintptr_t fp = plain((uintptr_t)arm_thread_state64_get_fp(st)), pair[2];
        while (t->count < PV_FRAMES && fp && !(fp & 7) && readTwo(fp, pair)) {
            uintptr_t next = plain(pair[0]), ret = plain(pair[1]);
            if (!ret) break;
            t->pc[t->count++] = ret;
            if (next <= fp) break;
            fp = next;
        }
    }
    thread_resume(thread);
#endif
}
static NSString *traceText(const PVTrace *t, BOOL *telling) {
    NSMutableString *line = [NSMutableString string];
    for (int i = 0; i < t->count; i++) {
        Dl_info info;
        if (!dladdr((const void *)t->pc[i], &info) || !info.dli_fname) { [line appendString:@" ?"]; continue; }
        const char *slash = strrchr(info.dli_fname, '/');
        const char *image = slash ? slash + 1 : info.dli_fname;
        BOOL app = !strcmp(image, "Zalo") || !strncmp(image, "ZaloPV", 6);
        if (app || strstr(image, "Audio") || strstr(image, "AVF") || strstr(image, "CallKit")) *telling = YES;
        if (info.dli_sname && !app) [line appendFormat:@" %s:%.60s", image, info.dli_sname];
        else [line appendFormat:@" %s+0x%lx", image, (unsigned long)(t->pc[i] - (uintptr_t)info.dli_fbase)];
    }
    return line;
}
static void writeTraces(mach_port_t mainThread) {
    static PVTrace traces[PV_THREADS];           // one watcher at a time
    thread_act_array_t threads = NULL;
    mach_msg_type_number_t count = 0;
    if (task_threads(mach_task_self(), &threads, &count) != KERN_SUCCESS) return;
    thread_t me = pthread_mach_thread_np(pthread_self());
    mach_msg_type_number_t most = MIN(count, (mach_msg_type_number_t)PV_THREADS);
    for (mach_msg_type_number_t i = 0; i < most; i++) {
        traces[i].count = 0;
        if (threads[i] != me) traceThread(threads[i], &traces[i]);
    }
    for (mach_msg_type_number_t i = 0; i < most; i++) {
        if (!traces[i].count) continue;
        BOOL telling = NO;
        NSString *text = traceText(&traces[i], &telling);
        if (threads[i] == mainThread) PVLog(@"callguard: main%@", text);
        else if (telling) PVLog(@"callguard: t%u%@", i, text);
    }
    for (mach_msg_type_number_t i = 0; i < count; i++) mach_port_deallocate(mach_task_self(), threads[i]);
    vm_deallocate(mach_task_self(), (vm_address_t)threads, sizeof(thread_t) * count);
}

#pragma mark - The steps of a call

void PVCallStep(NSString *step) {
    PVLog(@"call: %@ rec=%d app=%ld", step, [NSUserDefaults.standardUserDefaults boolForKey:@"pvcr.enabled"],
          NSThread.isMainThread ? (long)UIApplication.sharedApplication.applicationState : 0L);
}

#pragma mark - Leaving the app during a call

// On one phone the other side heard nothing and Zalo reported the speaker as faulty once
// another app was opened, and iOS still showed a call after it had ended. The log did not
// say who stopped the sound. These lines do: iOS (interruption, route, sleep), the camera,
// or Zalo's own audio unit. They only look on; nothing about the call is changed.
static _Atomic double gLiveAt;                   // when a call was last seen going on
static void noteState(NSString *what, long code) {
    AVAudioSession *s = AVAudioSession.sharedInstance;
    AVAudioSessionPortDescription *out = s.currentRoute.outputs.firstObject;
    int calls = 0;
    for (CXCall *c in gCalls.calls) if (!c.hasEnded) calls++;
    PVLog(@"call: note %@ code=%ld calls=%d cat=%@ mode=%@ opts=%lu out=%@ other=%d", what, code, calls,
          [s.category stringByReplacingOccurrencesOfString:@"AVAudioSessionCategory" withString:@""] ?: @"-",
          [s.mode stringByReplacingOccurrencesOfString:@"AVAudioSessionMode" withString:@""] ?: @"-",
          (unsigned long)s.categoryOptions, out.portType ?: @"-", s.isOtherAudioPlaying);
}
void PVCallNote(NSString *what, long code) {
    double now = CACurrentMediaTime();
    if (liveCall()) atomic_store(&gLiveAt, now);
    if (now - atomic_load(&gLiveAt) > 60) return;
    // Asking for the route can take a while: not on the thread that brought the news.
    dispatch_async(PVAudioQueue(), ^{ noteState(what, code); });
}
// After such a call the next one could not be answered and came in as missed. If Zalo's call
// queue is still held up by the one that is over, write down where it stands.
static dispatch_queue_t callQueue(void);
static mach_port_t gMain;
static _Atomic bool gWatching;
static void lookAfterwards(void) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        dispatch_queue_t q = callQueue();
        if (!q) return;
        dispatch_semaphore_t here = dispatch_semaphore_create(0);
        dispatch_async(q, ^{ dispatch_semaphore_signal(here); });
        BOOL answers = dispatch_semaphore_wait(here, dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC)) == 0;
        noteState(answers ? @"call queue free afterwards" : @"call queue held up afterwards", 0);
        if (answers || liveCall() || atomic_exchange(&gWatching, true)) return;   // one writer at a time
        writeTraces(gMain);
        atomic_store(&gWatching, false);
    });
}
// iOS freezes an app whose sound has stopped. A clock that ticks every second shows it.
static void beat(void) {
    static dispatch_source_t clock;              // main thread only
    static CFAbsoluteTime last;
    if (clock) return;
    last = CFAbsoluteTimeGetCurrent();
    atomic_store(&gLiveAt, CACurrentMediaTime());
    clock = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(clock, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), NSEC_PER_SEC, NSEC_PER_SEC / 5);
    dispatch_source_set_event_handler(clock, ^{
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        if (now - last > 4) PVCallNote(@"app stood still", (long)MIN(99999, now - last));
        last = now;
        if (liveCall()) atomic_store(&gLiveAt, CACurrentMediaTime());
        else if (CACurrentMediaTime() - atomic_load(&gLiveAt) > 12) {
            noteState(@"twelve seconds after", 0);   // what is left once a call should be gone
            lookAfterwards();
            dispatch_source_cancel(clock); clock = nil;
        }
    });
    dispatch_resume(clock);
}
static void listen(void) {
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    void (^on)(NSNotificationName, NSString *, NSString *) = ^(NSNotificationName name, NSString *what, NSString *key) {
        [nc addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *n) {
            id v = key ? n.userInfo[key] : nil;
            PVCallNote(what, [v isKindOfClass:NSNumber.class] ? [v longValue] : [v isKindOfClass:NSError.class] ? (long)[(NSError *)v code] : 0);
        }];
    };
    on(UIApplicationDidEnterBackgroundNotification, @"left the app", nil);
    on(UIApplicationWillEnterForegroundNotification, @"back in the app", nil);
    on(AVAudioSessionInterruptionNotification, @"sound interrupted", AVAudioSessionInterruptionTypeKey);   // 1 begins, 0 ends
    on(AVAudioSessionRouteChangeNotification, @"sound goes elsewhere", AVAudioSessionRouteChangeReasonKey);
    on(AVAudioSessionMediaServicesWereLostNotification, @"sound system lost", nil);
    on(AVAudioSessionMediaServicesWereResetNotification, @"sound system started again", nil);
    on(AVCaptureSessionWasInterruptedNotification, @"camera interrupted", AVCaptureSessionInterruptionReasonKey);
    on(AVCaptureSessionInterruptionEndedNotification, @"camera goes on", nil);
    on(AVCaptureSessionDidStartRunningNotification, @"camera on", nil);
    on(AVCaptureSessionDidStopRunningNotification, @"camera off", nil);
    on(AVCaptureSessionRuntimeErrorNotification, @"camera error", AVCaptureSessionErrorKey);
}

#pragma mark - Watching a call

static dispatch_queue_t callQueue(void) {
    Class service = NSClassFromString(@"ZrtpVoipService");
    SEL shared = NSSelectorFromString(@"sharedZrtpVoipService"), queue = NSSelectorFromString(@"voipServiceQueue");
    if (![service respondsToSelector:shared]) return nil;
    id me = ((id (*)(id, SEL))objc_msgSend)(service, shared);
    return [me respondsToSelector:queue] ? ((id (*)(id, SEL))objc_msgSend)(me, queue) : nil;
}
static _Atomic double gMainAt, gQueueAt;         // when each last answered
static _Atomic bool gMainAsked, gQueueAsked;     // a question is still open

static void ask(dispatch_queue_t q, _Atomic bool *open, _Atomic double *at) {
    if (!q || atomic_exchange(open, true)) return;
    dispatch_async(q, ^{ atomic_store(at, CACurrentMediaTime()); atomic_store(open, false); });
}
static void watch(void) {
    double began = CACurrentMediaTime(), last = began;
    atomic_store(&gMainAt, began); atomic_store(&gQueueAt, began);
    dispatch_queue_t calls = nil;
    int told = 0;
    while (CACurrentMediaTime() - MAX(began, atomic_load(&gComing)) < 90) {
        @autoreleasepool {
            [NSThread sleepForTimeInterval:1];
            double now = CACurrentMediaTime();
            if (now - last > 2.5) {              // iOS had put the app to sleep: start counting again
                atomic_store(&gMainAt, now); atomic_store(&gQueueAt, now);
            }
            last = now;
            BOOL settled = now - began > 6;
            if (settled && !told && !liveCall()) break;
            if (!calls && now - began > 1.5) { calls = callQueue(); atomic_store(&gQueueAt, now); }
            ask(dispatch_get_main_queue(), &gMainAsked, &gMainAt);
            ask(calls, &gQueueAsked, &gQueueAt);
            double main = atomic_load(&gMainAsked) ? now - atomic_load(&gMainAt) : 0;
            double queue = atomic_load(&gQueueAsked) ? now - atomic_load(&gQueueAt) : 0;
            double worst = MAX(main, queue);
            if ((worst > 4 && told == 0) || (worst > 15 && told == 1)) {
                told++;
                PVLog(@"callguard: call stuck main=%.0f s queue=%.0f s", main, queue);
                writeTraces(gMain);
            } else if (told && worst < 2) {
                PVLog(@"callguard: call goes on again");
                told = 0;
            }
        }
    }
    atomic_store(&gWatching, false);
}

#pragma mark - The main thread does not wait for ever

// Zalo's main thread waits for the call queue with no limit. While it waits, iOS gets no
// answer to "answer" or "end", so the call screen shows "connecting" and then "ending"
// until iOS gives up on the call by itself.
static dispatch_semaphore_t gOwed;               // main thread only: a question still unanswered
static _Atomic double gEnding;

BOOL PVCallQueueAnswers(dispatch_queue_t queue) {
    if (!queue || !NSThread.isMainThread) return YES;
    if (gOwed) {
        if (dispatch_semaphore_wait(gOwed, DISPATCH_TIME_NOW) != 0) return NO;
        gOwed = nil;
        PVLog(@"callguard: call queue answers again");
    }
    dispatch_semaphore_t here = dispatch_semaphore_create(0);
    dispatch_async(queue, ^{ dispatch_semaphore_signal(here); });
    if (dispatch_semaphore_wait(here, dispatch_time(DISPATCH_TIME_NOW, 1200 * NSEC_PER_MSEC)) == 0) return YES;
    gOwed = here;
    PVLog(@"callguard: call queue held up, not waiting for it");
    return NO;
}
BOOL PVCallQueueInDoubt(void) {
    return gOwed != nil || atomic_load(&gWatching) || CACurrentMediaTime() - atomic_load(&gEnding) < 20;
}
void PVCallEnding(void) { atomic_store(&gEnding, CACurrentMediaTime()); }

void PVCallComing(void) {
    atomic_store(&gComing, CACurrentMediaTime());
    if (atomic_exchange(&gWatching, true)) return;
    NSThread *t = [[NSThread alloc] initWithBlock:^{ watch(); }];
    t.name = @"pv.callguard";
    t.qualityOfService = NSQualityOfServiceUserInitiated;
    [t start];
}
void PVCallListed(void) {
    atomic_store(&gComing, -1000.0);
    if (NSThread.isMainThread && liveCall()) beat();
}
void PVCallGuardStart(CXCallObserver *calls) {
    gCalls = calls;
    atomic_store(&gComing, -1000.0); atomic_store(&gEnding, -1000.0); atomic_store(&gLiveAt, -1000.0);
    listen();
    gMain = pthread_mach_thread_np(pthread_self());   // called on the main thread, at launch
}
