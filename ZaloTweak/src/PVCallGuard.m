// SPDX-License-Identifier: GPL-3.0-or-later
// PVCallGuard — see PVCallGuard.h. Written for Zalỏ Business by iOSVN.
#import "PVCallGuard.h"
#import "PVOwnCall.h"
#import "PVAutoReply.h"
#import "PVRecorder.h"
#import "PVLog.h"
#import "PVBox.h"
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/message.h>
#include <stdatomic.h>
#include <dlfcn.h>
#include <pthread.h>
#include <mach/mach.h>

static CXCallObserver *gCalls;
static NSMutableSet<NSUUID *> *gKnown;           // calls Zalo gave to iOS in this run; main thread only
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
static void writeTracesNow(mach_port_t mainThread) {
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

static void writeTraces(mach_port_t mainThread) {
    static _Atomic bool busy;                    // one writer at a time
    if (atomic_exchange(&busy, true)) return;
    writeTracesNow(mainThread);
    atomic_store(&busy, false);
}

#pragma mark - The steps of a call

void PVCallStep(NSString *step) {
    PVBoxStep(step, -1);
    PVLog(@"call: %@ rec=%d app=%ld", step, [NSUserDefaults.standardUserDefaults boolForKey:@"pvcr.enabled"],
          NSThread.isMainThread ? (long)UIApplication.sharedApplication.applicationState : 0L);
}

#pragma mark - Leaving the app during a call

// On one phone the other side heard nothing and Zalo reported the speaker as faulty once
// another app was opened, and iOS still showed a call after it had ended. The log did not
// say who stopped the sound. These lines do: iOS (interruption, route, sleep), the camera,
// or Zalo's own audio unit. They only look on; mend() below is what changes something.
static _Atomic double gLiveAt;                   // when a call was last seen going on
static void noteState(NSString *what, long code) {
    AVAudioSession *s = AVAudioSession.sharedInstance;
    AVAudioSessionPortDescription *out = s.currentRoute.outputs.firstObject;
    int calls = 0;
    for (CXCall *c in gCalls.calls) if (!c.hasEnded) calls++;
    PVBoxStep(what, calls);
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
// Zalo's numbers for the sound of a call, from the part of it that counts what goes in and
// out: 22 microphone works again, 23 nothing recorded, 24 too little, 25 only silence,
// 26 speaker works again, 27 nothing played, 28 too little, 29 and 30 too fast. Those above 30
// say that something was started and are no faults: taking them for faults used up every
// attempt below before the sound was really gone.
enum { PVMicBack = 22, PVMicDead = 23, PVMicEmpty = 25, PVSpeakerBack = 26, PVSpeakerDead = 27 };

static id asked(id who, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    return [who respondsToSelector:sel] ? ((id (*)(id, SEL))objc_msgSend)(who, sel) : nil;
}
static long stateOf(id call, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    return [call respondsToSelector:sel] ? ((long (*)(id, SEL))objc_msgSend)(call, sel) : -1;
}
static id zaloCalls(void) { return asked(NSClassFromString(@"ZrtpVoipService"), @"sharedZrtpVoipService"); }
// 5 is Zalo's number for a connected call. A phone call of the carrier is not ours to touch.
static BOOL talking(void) {
    id me = zaloCalls();
    return me && (stateOf(asked(me, @"callEntity"), @"callState") == 5 || stateOf(asked(me, @"groupCallEntity"), @"groupCallState") == 5);
}
BOOL PVCallHasVideo(void) {
    id me = zaloCalls();
    SEL video = NSSelectorFromString(@"isVideoCall");
    for (NSArray *one in @[ @[ @"callEntity", @"callState" ], @[ @"groupCallEntity", @"groupCallState" ] ]) {
        id call = me ? asked(me, one[0]) : nil;
        if (stateOf(call, one[1]) == 5 && [call respondsToSelector:video] && ((BOOL (*)(id, SEL))objc_msgSend)(call, video)) return YES;
    }
    return NO;
}
// Another app that starts to play takes the sound away from a session that does not mix,
// and iOS lets an app in the background have it back only if it does. So the call mixes
// from the moment Zalo is left, and whenever its sound has to be started again.
static void mix(void) {
    AVAudioSession *s = AVAudioSession.sharedInstance;
    if (![s.category isEqualToString:AVAudioSessionCategoryPlayAndRecord] || (s.categoryOptions & AVAudioSessionCategoryOptionMixWithOthers)) return;
    BOOL loud = [s.currentRoute.outputs.firstObject.portType isEqualToString:AVAudioSessionPortBuiltInSpeaker];
    NSError *error = nil;
    BOOL ok = [s setCategory:s.category mode:s.mode options:s.categoryOptions | AVAudioSessionCategoryOptionMixWithOthers error:&error];
    // A new category forgets that the speaker had been chosen.
    if (ok && loud && ![s.currentRoute.outputs.firstObject.portType isEqualToString:AVAudioSessionPortBuiltInSpeaker])
        [s overrideOutputAudioPort:AVAudioSessionPortOverrideSpeaker error:nil];
    noteState(@"call mixes with other sound", ok ? 0 : (long)error.code);
}
// "Loa của bạn bị lỗi" stayed until the call was over: Zalo reads iOS's news of an
// interruption and does nothing with it, and starts its sound again only when the route
// changes. So once the sound was taken away or reported dead, the session is switched on
// and Zalo is asked for its own restart, which it only does for a connected call.
static _Atomic bool gHurt, gMending;
static _Atomic int gMends;                       // for this call
static const long PVOtherFirst = 561017449;      // "!pri": a call of another app has the sound
static void mend(double wait) {
    if (atomic_load(&gMends) >= 6 || atomic_exchange(&gMending, true)) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        id me = zaloCalls();
        SEL again = NSSelectorFromString(@"zrtcReInitializeNativeAudio");
        if (!atomic_load(&gHurt) || !liveCall() || !talking() || ![me respondsToSelector:again]) {
            atomic_store(&gMending, false);
            return;
        }
        int nth = atomic_fetch_add(&gMends, 1) + 1;
        mix();
        NSError *error = nil;
        BOOL on = [AVAudioSession.sharedInstance setActive:YES error:&error];
        // While a call in Messenger has the sound every try fails, and six of them were used up
        // before it was over: the message then stayed. Waiting for its end costs no try.
        BOOL wait = !on && error.code == PVOtherFirst;
        static _Atomic bool waiting;
        if (wait) atomic_fetch_sub(&gMends, 1);
        if (!wait || !atomic_exchange(&waiting, true)) noteState(@"mending, session", on ? 0 : (long)error.code);
        if (!wait) atomic_store(&waiting, false);
        if (on) {
            atomic_store(&gHurt, false);         // Zalo reports it again if it is still so
            ((void (*)(id, SEL))objc_msgSend)(me, again);
            PVCallNote(@"mending, sound asked for again", nth);
        }
        atomic_store(&gMending, false);
        if (!on) mend(3);                        // another app still holds the sound
    });
}
void PVCallSoundFault(long code) {
    PVCallNote(@"speaker or mic fault", code);
    if (code == PVMicBack || code == PVSpeakerBack) { atomic_store(&gHurt, false); return; }
    if ((code != PVMicDead && code != PVMicEmpty && code != PVSpeakerDead) || !liveCall()) return;
    atomic_store(&gHurt, true);
    mend(atomic_load(&gMends) ? 2 : .3);
}
static void listenForHurt(void) {
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserverForName:AVAudioSessionInterruptionNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        if (!liveCall() || !talking()) return;   // a ringing call is interrupted by its own ringing
        atomic_store(&gHurt, true);
        BOOL over = [n.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue] == AVAudioSessionInterruptionTypeEnded;
        if (over && atomic_load(&gMends) >= 6) atomic_store(&gMends, 5);   // now it can work: one more
        mend(over ? .3 : 1);
    }];
    [nc addObserverForName:AVAudioSessionMediaServicesWereResetNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        if (liveCall()) { atomic_store(&gHurt, true); mend(1.2); }
    }];
    // iOS does not always tell when an interruption is over.
    [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        if (!atomic_load(&gHurt) || !liveCall()) return;
        if (atomic_load(&gMends) > 4) atomic_store(&gMends, 4);   // back in front, where it can work
        mend(.5);
    }];
    [nc addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        if (liveCall() && talking()) dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ mix(); });
    }];
}

// A call that was over in Zalo stayed on the Dynamic Island: Zalo had closed its own screen
// and iOS still listed it, by then as a "Messenger video" call. Two apps signed with one
// certificate can go by one name for iOS's call service; the one that registers last owns
// the calls of both, and what the other says about its own call is no longer heard. So Zalo
// registers anew, ends the call, and then gives the name back: see lend().
// Looked at every second on the main thread while iOS lists a call.
static BOOL gTalked;                             // main thread only, like the next ones
static int gQuietFor, gWay;
static UIBackgroundTaskIdentifier gCloseTask;
static void closeTask(BOOL on) {                 // time to finish it when Zalo is left at once
    UIApplication *app = UIApplication.sharedApplication;
    if (on && !gCloseTask) gCloseTask = [app beginBackgroundTaskWithName:@"pv.call" expirationHandler:^{ closeTask(NO); }];
    else if (!on && gCloseTask) { UIBackgroundTaskIdentifier old = gCloseTask; gCloseTask = 0; [app endBackgroundTask:old]; }
}
static void makeProvider(id owner);
static BOOL screenUp(void);
static void closeForgotten(void) {
    if (talking()) { gTalked = YES; gQuietFor = gWay = 0; closeTask(NO); return; }
    if (!gTalked || !liveCall()) {
        if (gWay) PVCallNote(@"the system let the call go, way", gWay);
        gQuietFor = gWay = 0; closeTask(NO);
        return;
    }
    if (gWay > 2) return;                        // both tried
    BOOL screen = screenUp();                    // Zalo's call screen, also when made small
    closeTask(YES);
    if (++gQuietFor < (screen ? 8 : 2) + gWay * 3) return;
    id flow = asked(NSClassFromString(@"CallKitFlowManager"), @"sharedCallKitFlowManager");
    SEL ours = NSSelectorFromString(@"_isZaloCallWithCXCall:"), end = NSSelectorFromString(@"_reportEndCallWithUUID:");
    if (![flow respondsToSelector:ours] || ![flow respondsToSelector:end]) { gWay = 3; closeTask(NO); return; }
    NSMutableArray<NSUUID *> *left = [NSMutableArray array];
    BOOL other = NO;
    for (CXCall *c in gCalls.calls) {
        if (c.hasEnded || PVIsOwnCall(c)) continue;   // iOS does not know that one
        BOOL mine = [gKnown containsObject:c.UUID] || ((BOOL (*)(id, SEL, id))objc_msgSend)(flow, ours, c);
        if (mine && !c.hasConnected) other = YES;   // one that rings is a new call
        else if (mine && !c.isOnHold) [left addObject:c.UUID];
    }
    if (other || !left.count) { gQuietFor = 0; return; }
    void (^report)(void) = ^{ for (NSUUID *one in left) ((void (*)(id, SEL, id))objc_msgSend)(flow, end, one); };
    switch (++gWay) {
        case 1: {
            id owner = asked(flow, @"handler");
            CXProvider *old = asked(owner, @"provider");
            SEL anew = NSSelectorFromString(@"_initialize");
            if (![old isKindOfClass:CXProvider.class] || ![owner respondsToSelector:anew]) break;
            [old invalidate];
            makeProvider(owner);                 // makes the provider and answers for it, as at launch
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ if (!talking()) report(); });
            break;
        }
        case 2: {
            static CXCallController *asker;
            if (!asker) asker = [[CXCallController alloc] initWithQueue:dispatch_get_main_queue()];
            for (NSUUID *one in left)
                [asker requestTransaction:[[CXTransaction alloc] initWithAction:[[CXEndCallAction alloc] initWithCallUUID:one]] completion:^(NSError *error) {
                    PVCallNote(@"asked the system to end it", error.code);
                }];
            break;
        }
        default:
            PVCallNote(@"the system keeps the call", (long)left.count);
            closeTask(NO);
            return;
    }
    PVCallNote(@"call over in zalo, way", gWay);
}
// Whether the app is signed under the name it goes by: 0 means it can share that name with
// other apps of the same certificate, see closeForgotten().
static long ownName(void) {
    typedef CFTypeRef (*Create)(CFAllocatorRef);
    typedef CFTypeRef (*Copy)(CFTypeRef, CFStringRef, CFErrorRef *);
    Create create = (Create)dlsym(RTLD_DEFAULT, "SecTaskCreateFromSelf");
    Copy copy = (Copy)dlsym(RTLD_DEFAULT, "SecTaskCopyValueForEntitlement");
    CFTypeRef task = create && copy ? create(kCFAllocatorDefault) : NULL;
    if (!task) return -1;
    id name = CFBridgingRelease(copy(task, CFSTR("application-identifier"), NULL));
    CFRelease(task);
    return [name isKindOfClass:NSString.class] ? [name hasSuffix:[@"." stringByAppendingString:NSBundle.mainBundle.bundleIdentifier ?: @"?"]] : -1;
}
// While Zalo stayed registered, a call answered for Messenger came to Zalo: iOS showed it as
// "Zalỏ" and Messenger heard nothing. So under a shared name Zalo is registered only while it
// has a call: it withdraws when idle, and registers anew just before it reports or places one.
static _Atomic bool gLent;
static BOOL sharesName(void) {
    static long own; static dispatch_once_t once;
    dispatch_once(&once, ^{ own = ownName(); });
    return own == 0;
}
BOOL PVCallsShareName(void) { return sharesName(); }
BOOL PVCallTalking(void) { return talking(); }
// Withdrawing leaves the name with nobody: Messenger, registered long before, then showed a
// call whose buttons did nothing. So with calls of Zalo's own (PVOwnCall) there is no
// registration at all, except for a call that came by Apple's call push.
static BOOL gMaking;                             // main thread
static void makeProvider(id owner) {
    gMaking = YES;
    ((void (*)(id, SEL))objc_msgSend)(owner, NSSelectorFromString(@"_initialize"));
    gMaking = NO;
}
BOOL PVCallsMayRegister(void) {
    if (gMaking || !PVOwnCalls()) return YES;
    atomic_store(&gLent, true);                  // as if withdrawn; taken back when it is needed
    dispatch_async(PVAudioQueue(), ^{ noteState(@"not registered with ios", 0); });
    return NO;
}
static id callOwner(void) { return asked(asked(NSClassFromString(@"CallKitFlowManager"), @"sharedCallKitFlowManager"), @"handler"); }
BOOL PVCallIsOurs(NSUUID *uuid) {                // main thread
    if ([gKnown containsObject:uuid]) return YES;
    id flow = asked(NSClassFromString(@"CallKitFlowManager"), @"sharedCallKitFlowManager");
    SEL ours = NSSelectorFromString(@"_isZaloCallWithCXCall:");
    if (![flow respondsToSelector:ours]) return YES;
    for (CXCall *c in gCalls.calls) if ([c.UUID isEqual:uuid]) return ((BOOL (*)(id, SEL, id))objc_msgSend)(flow, ours, c);
    return NO;
}
static BOOL ourCall(void) {
    if (talking() || CACurrentMediaTime() - atomic_load(&gComing) < 6) return YES;
    for (CXCall *c in gCalls.calls) if (!c.hasEnded && PVCallIsOurs(c.UUID)) return YES;
    return NO;
}
static void lend(void) {                         // main thread
    if (atomic_load(&gLent) || !sharesName() || ourCall()) return;
    @synchronized (gCalls) {
        CXProvider *provider = asked(callOwner(), @"provider");
        if (![provider isKindOfClass:CXProvider.class]) return;
        atomic_store(&gLent, true);
        [provider invalidate];
    }
    dispatch_async(PVAudioQueue(), ^{ noteState(@"calls left to the other app", 0); });
}
CXProvider *PVCallProvider(void) {
    CXProvider *provider = asked(callOwner(), @"provider");
    return [provider isKindOfClass:CXProvider.class] ? provider : nil;
}
BOOL PVCallsLent(void) { return atomic_load(&gLent); }
BOOL PVCallsTakeBack(void) {
    if (!atomic_load(&gLent)) return NO;
    @synchronized (gCalls) {
        id owner = callOwner();
        SEL anew = NSSelectorFromString(@"_initialize");
        if (!atomic_load(&gLent) || ![owner respondsToSelector:anew]) return NO;
        atomic_store(&gLent, false);
        makeProvider(owner);
    }
    dispatch_async(PVAudioQueue(), ^{ noteState(@"calls taken back", 0); });
    return YES;
}
void PVCallsRegistered(void) {                   // Zalo made a provider: at launch, or for a call
    atomic_store(&gLent, false);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ lend(); });
}
void PVCallKnown(NSUUID *uuid) {
    if (!uuid) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!gKnown) gKnown = [NSMutableSet set];
        if (gKnown.count > 50) [gKnown removeAllObjects];
        [gKnown addObject:uuid];
    });
}
// After such a call the next one could not be answered and came in as missed. If Zalo's call
// queue is still held up by the one that is over, write down where it stands.
static dispatch_queue_t callQueue(void);
static mach_port_t gMain;
void PVMainTrace(void) { if (gMain) writeTraces(gMain); }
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
// Whatever iOS still lists, a recording ends with the call as Zalo knows it.
static BOOL screenUp(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes)
        if ([scene isKindOfClass:UIWindowScene.class])
            for (UIWindow *w in ((UIWindowScene *)scene).windows)
                if (!w.hidden && [NSStringFromClass(w.class) isEqualToString:@"ZaloCallWindow"]) return YES;
    return NO;
}
static void stopRecordingAfter(void) {           // every second, main thread
    static int quiet;
    if (talking() || !PVRecorder.shared.recording) { quiet = 0; return; }
    if (++quiet < (screenUp() ? 40 : 6)) return; // the screen stays while Zalo looks for the network
    quiet = 0;
    PVCallNote(@"recording stopped with the call", 0);
    [PVRecorder.shared stopCurrent];
}
// Zalo leaves the session set for talking when a call is over. Whatever plays next then came
// from the earpiece, with the volume of a call. Once nothing of the call is left the session
// goes back to what it is when Zalo starts.
static void giveSoundBack(BOOL first) {
    if (liveCall() || talking() || PVOwnCallOn()) return;
    dispatch_async(PVAudioQueue(), ^{
        AVAudioSession *s = AVAudioSession.sharedInstance;
        if (PVCallNear() || PVAutoReply.shared.holdsAudio || ![s.category isEqualToString:AVAudioSessionCategoryPlayAndRecord]) return;
        // Later on it could be a voice message being recorded: then only a call's own mode counts.
        if (!first && ![s.mode isEqualToString:AVAudioSessionModeVoiceChat] && ![s.mode isEqualToString:AVAudioSessionModeVideoChat]) return;
        NSError *error = nil;
        [s setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:nil];
        BOOL ok = [s setCategory:AVAudioSessionCategorySoloAmbient mode:AVAudioSessionModeDefault options:0 error:&error];
        noteState(@"sound given back", ok ? 0 : (long)error.code);
    });
}
// iOS freezes an app whose sound has stopped. A clock that ticks every second shows it.
static void beat(void) {
    static dispatch_source_t clock;              // main thread only
    static CFAbsoluteTime last;
    if (clock) return;
    last = CFAbsoluteTimeGetCurrent();
    static dispatch_once_t once;
    dispatch_once(&once, ^{ PVCallNote(@"signed under its own name", ownName()); });
    atomic_store(&gLiveAt, CACurrentMediaTime());
    clock = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(clock, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), NSEC_PER_SEC, NSEC_PER_SEC / 5);
    dispatch_source_set_event_handler(clock, ^{
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        if (now - last > 4) PVCallNote(@"app stood still", (long)MIN(99999, now - last));
        last = now;
        closeForgotten();
        stopRecordingAfter();
        static int idle;
        idle = atomic_load(&gLent) || ourCall() ? 0 : idle + 1;
        if (idle >= 2) lend();
        static int over;
        over = liveCall() || talking() || PVOwnCallOn() ? 0 : over + 1;
        if (over == 3 || over == 6 || over == 10) giveSoundBack(over == 3);
        if (liveCall()) atomic_store(&gLiveAt, CACurrentMediaTime());
        else if (CACurrentMediaTime() - atomic_load(&gLiveAt) > 12) {
            atomic_store(&gHurt, false); atomic_store(&gMends, 0);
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
    int calls = 0;
    for (CXCall *c in gCalls.calls) if (!c.hasEnded) calls++;
    // A new call is the first after none. "One is listed" also held when one of two was over:
    // that wiped out that the call had been talked in, and the one left was never closed.
    static _Atomic int before;
    if (atomic_exchange(&before, calls) == 0 && calls) {
        atomic_store(&gHurt, false); atomic_store(&gMends, 0);
        if (NSThread.isMainThread && !talking() && !gWay) { gTalked = NO; gQuietFor = 0; }
    }
    if (NSThread.isMainThread && calls) beat();
}
// "Out of the app for a while, back in, and it is frozen": such a freeze left no line at all,
// since whatever writes about a slow main thread waits for that thread. This one does not.
// It asks every two seconds while Zalo is in front, and right after iOS let the app run again.
static _Atomic bool gFront;
BOOL PVAppInFront(void) { return atomic_load(&gFront); }
static void watchApp(void) {
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(NSNotification *n) { atomic_store(&gFront, true); }];
    [nc addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil usingBlock:^(NSNotification *n) { atomic_store(&gFront, false); }];
    NSThread *t = [[NSThread alloc] initWithBlock:^{
        static _Atomic int answered;             // number of the last question the main thread took
        int asked = 0, told = 0;
        double since = 0, last = CACurrentMediaTime(), awake = -1000;
        while (1) @autoreleasepool {
            [NSThread sleepForTimeInterval:1];
            PVBoxTick();
            double now = CACurrentMediaTime();
            if (now - last > 5) { awake = now; since = now; }   // was frozen by iOS: the clock starts here
            last = now;
            BOOL open = atomic_load(&answered) != asked;
            if (!open) {
                if (told) { PVLog(@"callguard: app goes on again after=%d s", (int)MIN(9999, now - since)); told = 0; }
                if (!atomic_load(&gFront) && now - awake > 30) continue;
                int number = ++asked;
                since = now;
                dispatch_async(dispatch_get_main_queue(), ^{ atomic_store(&answered, number); });
                [NSThread sleepForTimeInterval:1];
                last = CACurrentMediaTime();
                if (last - now > 5) awake = since = last;
                continue;
            }
            if (!atomic_load(&gFront) && now - awake > 30) { since = now; continue; }
            // Twice, some seconds apart: the same place is a wait, another place a loop.
            if (told < 3 && now - since > 3 + told * 4) {
                told++;
                PVLog(@"callguard: app stuck main=%d s back=%d s", (int)MIN(9999, now - since), awake < 0 ? 0 : (int)MIN(9999, now - awake));
                PVMainTrace();
            }
        }
    }];
    t.name = @"pv.watch";
    t.qualityOfService = NSQualityOfServiceUtility;
    [t start];
}
void PVCallGuardStart(CXCallObserver *calls) {
    gCalls = calls;
    atomic_store(&gComing, -1000.0); atomic_store(&gEnding, -1000.0); atomic_store(&gLiveAt, -1000.0);
    listen();
    listenForHurt();
    gMain = pthread_mach_thread_np(pthread_self());   // called on the main thread, at launch
    watchApp();
}
