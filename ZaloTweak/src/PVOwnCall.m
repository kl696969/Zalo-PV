// SPDX-License-Identifier: GPL-3.0-or-later
// PVOwnCall — see PVOwnCall.h. Written for Zalỏ Business by iOSVN.
#import "PVOwnCall.h"
#import "PVCallGuard.h"
#import "PVRecorder.h"
#import "PVLog.h"
#import "PVStyle.h"
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#include <stdatomic.h>

NSString *const PVOwnCallsKey = @"pvcall.own";

// Has what the rest of Zalỏ asks a CXCall for.
@interface PVOwnCall : NSObject
@property (nonatomic, strong) NSUUID *UUID;
@property (nonatomic, getter=isOutgoing) BOOL outgoing;
@property (nonatomic, getter=isOnHold) BOOL onHold;
@property (atomic) BOOL hasConnected, hasEnded;
@end
@implementation PVOwnCall
@end

static _Atomic double gPushedAt = -1000, gPlacedAt = -1000, gBeganAt = -1000;
static PVOwnCall *gCall;                         // under gLock
static NSObject *lock(void) { static NSObject *o; static dispatch_once_t once; dispatch_once(&once, ^{ o = [NSObject new]; }); return o; }
static PVOwnCall *current(void) { @synchronized (lock()) { return gCall; } }
static void setCurrent(PVOwnCall *call) { @synchronized (lock()) { gCall = call; } }

static NSHashTable<PVCallObserver *> *gObservers;   // main thread
@implementation PVCallObserver {
    __weak id<CXCallObserverDelegate> _told;
}
- (NSArray<CXCall *> *)calls {
    NSArray *known = super.calls ?: @[];
    PVOwnCall *own = current();
    return own && !own.hasEnded ? [known arrayByAddingObject:(CXCall *)own] : known;
}
- (void)setDelegate:(id<CXCallObserverDelegate>)delegate queue:(dispatch_queue_t)queue {
    [super setDelegate:delegate queue:queue];
    _told = delegate;
    if (!gObservers) gObservers = NSHashTable.weakObjectsHashTable;
    [gObservers addObject:self];
}
- (void)tell:(PVOwnCall *)call { [_told callObserver:self callChanged:(CXCall *)call]; }
@end
BOOL PVIsOwnCall(CXCall *call) { return [(id)call isKindOfClass:PVOwnCall.class]; }

BOOL PVOwnCalls(void) {
    if (!PVCallsShareName()) return NO;
    id wish = [NSUserDefaults.standardUserDefaults objectForKey:PVOwnCallsKey];
    if (wish && ![wish boolValue]) return NO;
    return CACurrentMediaTime() - atomic_load(&gPushedAt) > 20;
}
void PVOwnCallPushed(void) { atomic_store(&gPushedAt, CACurrentMediaTime()); }
void PVOwnCallPlacing(void) { atomic_store(&gPlacedAt, CACurrentMediaTime()); }

BOOL PVOwnCallPlacedNow(void) { return CACurrentMediaTime() - atomic_load(&gPlacedAt) < 8; }

static id asked(id who, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    return [who respondsToSelector:sel] ? ((id (*)(id, SEL))objc_msgSend)(who, sel) : nil;
}
static BOOL screenUp(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes)
        if ([scene isKindOfClass:UIWindowScene.class])
            for (UIWindow *w in ((UIWindowScene *)scene).windows)
                if (!w.hidden && [NSStringFromClass(w.class) isEqualToString:@"ZaloCallWindow"]) return YES;
    return NO;
}
static void tell(PVOwnCall *call) { for (PVCallObserver *o in gObservers.allObjects) [o tell:call]; }

// Zalo starts its microphone and speaker when iOS says "the sound is yours". iOS is not in
// this call, so it is said here, in the same words, and taken back at the end.
static BOOL gSound;                              // main thread
static BOOL flag(id who, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    return [who respondsToSelector:sel] && ((BOOL (*)(id, SEL))objc_msgSend)(who, sel);
}
static void sound(BOOL on) {
    id flow = asked(NSClassFromString(@"CallKitFlowManager"), @"sharedCallKitFlowManager");
    SEL sel = NSSelectorFromString(on ? @"startAudioWithSession:" : @"stopAudioWithSession:");
    if (gSound == on || ![flow respondsToSelector:sel]) return;
    gSound = on;
    AVAudioSession *session = AVAudioSession.sharedInstance;
    if (!on) { ((void (*)(id, SEL, id))objc_msgSend)(flow, sel, session); return; }
    PVOwnCall *call = current();
    dispatch_async(PVAudioQueue(), ^{
        NSError *error = nil;
        if (![session.category isEqualToString:AVAudioSessionCategoryPlayAndRecord])
            [session setCategory:AVAudioSessionCategoryPlayAndRecord mode:AVAudioSessionModeVoiceChat options:AVAudioSessionCategoryOptionAllowBluetooth error:nil];
        BOOL ok = [session setActive:YES error:&error];
        PVCallNote(@"own call sound", ok ? 0 : (long)error.code);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (gSound && current() == call) ((void (*)(id, SEL, id))objc_msgSend)(flow, sel, session);
        });
    });
}
static BOOL recording(void) {
    id mgr = asked(asked(NSClassFromString(@"ZrtpVoipService"), @"sharedZrtpVoipService"), @"audioMgr");
    return flag(mgr, @"recorded");
}
void PVOwnCallStarts(void) {                     // an outgoing one, once Zalo has set it up
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 400 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ if (current()) sound(YES); });
}

static NSTimer *gLook;                           // main thread, like all below
static int gQuiet, gAge, gTalk;
static void end(void) {
    PVOwnCall *call = current();
    [gLook invalidate]; gLook = nil;
    if (!call) return;
    PVCallNote(@"own call over", call.hasConnected);
    sound(NO);
    call.hasEnded = YES;
    setCurrent(nil);
    tell(call);
}
static void look(void) {
    PVOwnCall *call = current();
    if (!call) { [gLook invalidate]; gLook = nil; return; }
    gAge++;
    if (PVCallTalking()) {
        gQuiet = 0;
        // Answered: Zalo starts the microphone itself on this way. If it has not, it is told to.
        if (call.hasConnected) { if (++gTalk == 4 && !gSound && !recording()) { PVCallNote(@"own call has no mic yet", 0); sound(YES); } return; }
        call.hasConnected = YES;
        PVCallNote(@"own call connected", gAge / 4);
        tell(call);
        return;
    }
    gQuiet++;
    BOOL screen = screenUp();
    if (call.hasConnected) { if (gQuiet >= (screen ? 32 : 6)) end(); }   // the screen stays up while Zalo looks for the network
    // Rings: up to two minutes, less when nothing of it is to be seen in the open app.
    else if (gAge > 480 || (gQuiet > 60 && !screen && UIApplication.sharedApplication.applicationState == UIApplicationStateActive)) end();
}
static void begin(BOOL group) {
    if (current()) return;
    atomic_store(&gBeganAt, CACurrentMediaTime());
    PVOwnCall *call = [PVOwnCall new];
    call.UUID = NSUUID.UUID;
    call.outgoing = PVOwnCallPlacedNow();
    gQuiet = gAge = gTalk = 0;
    id me = asked(NSClassFromString(@"ZrtpVoipService"), @"sharedZrtpVoipService");
    id entity = asked(me, group ? @"groupCallEntity" : @"callEntity");
    NSString *name = asked(entity, group ? @"groupName" : @"displayName");
    if (![name isKindOfClass:NSString.class] || !name.length) name = asked(entity, @"displayName");
    PVCallComing();
    PVCallKnown(call.UUID);
    setCurrent(call);
    PVCallNote(call.outgoing ? @"own call placed" : @"own call comes", group);
    [PVRecorder.shared noteCall:call.UUID name:[name isKindOfClass:NSString.class] ? name : nil];
    // After noteCall: has let the others know the call as one of Zalo's.
    dispatch_async(dispatch_get_main_queue(), ^{ if (!call.hasEnded) tell(call); });
    [gLook invalidate];
    gLook = [NSTimer timerWithTimeInterval:.25 repeats:YES block:^(NSTimer *t) { look(); }];
    [NSRunLoop.mainRunLoop addTimer:gLook forMode:NSRunLoopCommonModes];
}
double PVOwnCallLastAt(void) { return atomic_load(&gBeganAt); }
BOOL PVOwnCallOn(void) { return current() != nil; }
// One call listed twice, here and by iOS: hanging up ended the one, and iOS kept the other.
void PVOwnCallGivenAway(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        PVOwnCall *call = current();
        if (!call || call.hasConnected) return;
        PVCallNote(@"own call given to ios", 0);
        [gLook invalidate]; gLook = nil;
        gSound = NO;                             // iOS says from now on whose the sound is
        call.hasEnded = YES;
        setCurrent(nil);
        tell(call);
        // Zalo reports the end only of a call it takes for iOS's.
        if (PVOwnCalls()) return;                // the switch would begin another own one
        id me = asked(NSClassFromString(@"ZrtpVoipService"), @"sharedZrtpVoipService");
        SEL use = NSSelectorFromString(@"setIsUseCallkit:");
        for (NSString *name in @[ @"callEntity", @"groupCallEntity" ]) {
            id entity = asked(me, name);
            if ([entity respondsToSelector:use]) ((void (*)(id, SEL, BOOL))objc_msgSend)(entity, use, YES);
        }
    });
}
void PVOwnCallBegins(BOOL group) { dispatch_async(dispatch_get_main_queue(), ^{ begin(group); }); }
void PVOwnCallFinished(void) {
    if (!current()) return;
    // Zalo works through the end of the call first; a state still "connected" goes on.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{ if (!PVCallTalking()) end(); });
}
