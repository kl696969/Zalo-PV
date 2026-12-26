// SPDX-License-Identifier: GPL-3.0-or-later
// PVCrash — see PVCrash.h. Written for Zalỏ Business by iOSVN.
//
// Zalo has crash handlers of its own; a second set of signal handlers would get in their
// way. MetricKit is iOS's own record and is only read. Files and offsets are kept, never the
// text of an exception, which can quote what was on the screen.
#import "PVCrash.h"
#import "PVLog.h"
#import <MetricKit/MetricKit.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <unistd.h>

static NSString *plain(NSString *s, NSUInteger most) {   // the shape the exported log lets through
    NSCharacterSet *ok = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.-"];
    NSString *t = [[s componentsSeparatedByCharactersInSet:ok.invertedSet] componentsJoinedByString:@"_"];
    return t.length > most ? [t substringToIndex:most] : t;
}
static void frames(NSDictionary *at, NSMutableArray *out) {
    while ([at isKindOfClass:NSDictionary.class] && out.count < 22) {
        NSString *file = [at[@"binaryName"] isKindOfClass:NSString.class] ? at[@"binaryName"] : @"?";
        [out addObject:[NSString stringWithFormat:@"%@+0x%llx", plain(file, 40), [at[@"offsetIntoBinaryTextSegment"] unsignedLongLongValue]]];
        NSArray *below = at[@"subFrames"];
        at = [below isKindOfClass:NSArray.class] ? below.firstObject : nil;
    }
}
NSString *PVCrashLine(NSDictionary *report) {
    NSDictionary *about = report[@"diagnosticMetaData"], *tree = report[@"callStackTree"];
    NSArray *stacks = [tree isKindOfClass:NSDictionary.class] ? tree[@"callStacks"] : nil;
    if (![stacks isKindOfClass:NSArray.class] || !stacks.count) return nil;
    NSDictionary *guilty = stacks.firstObject;
    for (NSDictionary *s in stacks) if ([s isKindOfClass:NSDictionary.class] && [s[@"threadAttributed"] boolValue]) { guilty = s; break; }
    NSMutableArray *places = [NSMutableArray array];
    NSArray *roots = [guilty isKindOfClass:NSDictionary.class] ? guilty[@"callStackRootFrames"] : nil;
    frames([roots isKindOfClass:NSArray.class] ? roots.firstObject : nil, places);
    if (![about isKindOfClass:NSDictionary.class]) about = @{};
    return [NSString stringWithFormat:@"crash: signal=%d type=%d at %@", [about[@"signal"] intValue], [about[@"exceptionType"] intValue], [places componentsJoinedByString:@" "]];
}

@interface PVCrash : NSObject <MXMetricManagerSubscriber>
@end
@implementation PVCrash
- (void)didReceiveMetricPayloads:(NSArray<MXMetricPayload *> *)payloads {}
- (void)didReceiveDiagnosticPayloads:(NSArray<MXDiagnosticPayload *> *)payloads {
    for (MXDiagnosticPayload *p in payloads) for (MXCrashDiagnostic *c in p.crashDiagnostics) {
        id report = [NSJSONSerialization JSONObjectWithData:c.JSONRepresentation options:0 error:nil];
        NSString *line = [report isKindOfClass:NSDictionary.class] ? PVCrashLine(report) : nil;
        if (line) PVLog(@"%@", line);
    }
}
@end

static NSUncaughtExceptionHandler *gBefore;
static void uncaught(NSException *e) {
    // The other logger of the mod puts itself in front later and calls this one again.
    static BOOL been;
    if (been) return;
    been = YES;
    NSMutableString *line = [NSMutableString stringWithFormat:@"%@ crash: exception=%@ at", PVLogStamp(NSDate.date), plain(e.name, 60)];
    int n = 0;
    for (NSNumber *a in e.callStackReturnAddresses) {
        if (++n > 22) break;
        Dl_info info;
        const char *slash = NULL;
        if (!dladdr((const void *)a.unsignedLongValue, &info) || !info.dli_fname) continue;
        slash = strrchr(info.dli_fname, '/');
        [line appendFormat:@" %@+0x%lx", plain(@(slash ? slash + 1 : info.dli_fname), 40), a.unsignedLongValue - (unsigned long)info.dli_fbase];
    }
    [line appendString:@"\n"];
    // Written here and now: the log's own queue will not get another turn.
    int fd = open(PVLogFile().fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) { NSData *d = [line dataUsingEncoding:NSUTF8StringEncoding]; (void)write(fd, d.bytes, d.length); close(fd); }
    if (gBefore && gBefore != uncaught) gBefore(e);
}

void PVCrashStart(void) {
    static PVCrash *listener; static dispatch_once_t once;
    dispatch_once(&once, ^{
        listener = [PVCrash new];
        [MXMetricManager.sharedManager addSubscriber:listener];
        // After Zalo has put its own handler in place, so that both are called.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            gBefore = NSGetUncaughtExceptionHandler();
            if (gBefore != uncaught) NSSetUncaughtExceptionHandler(uncaught); else gBefore = NULL;
        });
    });
}
