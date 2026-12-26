// SPDX-License-Identifier: GPL-3.0-or-later
// PVBox — see PVBox.h. Written for Zalỏ Business by iOSVN.
//
// "Now and then it crashes in a call", and the log simply stopped: only an exception left a line.
// So a small file lies mapped into memory. What is written there stays when the app is gone in
// the same instant, whoever ended it: a fault in the code, iOS for want of memory, or a hang.
// The next start reads it. Numbers, names of code files and the steps of a call, nothing else.
#import "PVBox.h"
#import "PVLog.h"
#import <UIKit/UIKit.h>
#include <fcntl.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach/mach.h>
#include <os/proc.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <sys/mman.h>
#include <sys/ucontext.h>
#include <unistd.h>

#define PV_BOX_MAGIC 0x50564231u
#define PV_BOX_IMAGES 1500
#define PV_BOX_FRAMES 24
typedef struct { uint64_t base, size; char name[40]; } PVBoxImage;
typedef struct {
    uint32_t magic;
    _Atomic int alive, front, calls, warnings, freeNow, freeLow, sig, code, count, images;
    _Atomic int64_t began, last;
    char step[48];
    _Atomic uint64_t pc[PV_BOX_FRAMES];
    PVBoxImage image[PV_BOX_IMAGES];
} PVBoxFile;
static PVBoxFile *gBox;

static NSString *clean(NSString *s, NSUInteger most) {
    NSCharacterSet *ok = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.-"];
    NSString *t = [[s componentsSeparatedByCharactersInSet:ok.invertedSet] componentsJoinedByString:@"_"];
    return t.length > most ? [t substringToIndex:most] : t;
}

#pragma mark - The run before

static void tellOf(const PVBoxFile *was) {
    int sig = was->sig, count = MIN(MAX(was->count, 0), PV_BOX_FRAMES), images = MIN(MAX(was->images, 0), PV_BOX_IMAGES);
    if (!was->alive || (!sig && !was->front && was->calls <= 0)) return;   // closed by hand, or by iOS while it lay in the background
    if (sig) {
        NSMutableString *line = [NSMutableString stringWithFormat:@"crash: signal=%d type=%d at", MIN(sig, 99), MIN(abs((int)was->code), 999)];
        for (int i = 0; i < count; i++) {
            uint64_t pc = was->pc[i];
            for (int k = 0; k < images; k++) {
                const PVBoxImage *one = &was->image[k];
                if (pc < one->base || pc >= one->base + one->size) continue;
                char name[41] = { 0 };
                memcpy(name, one->name, 40);
                NSString *file = @(name);
                [line appendFormat:@" %@+0x%llx", file.length ? clean(file, 40) : @"?", pc - one->base];
                break;
            }
        }
        PVLog(@"%@", line);
    }
    char step[49] = { 0 };
    memcpy(step, was->step, 48);
    PVLog(@"last run: signal=%d front=%d calls=%d free=%d low=%d warned=%d lasted=%lld step=%@", MIN(sig, 99), was->front, MAX(0, MIN(9, was->calls)),
          was->freeNow, was->freeLow, MIN(999, was->warnings), MAX(0, MIN(9999999, was->last - was->began)), clean(@(step) ?: @"-", 48));
}

#pragma mark - While it runs

static int freeMB(void) { return (int)MIN(99999, os_proc_available_memory() >> 20); }
void PVBoxTick(void) {
    if (!gBox) return;
    int now = freeMB();
    atomic_store(&gBox->freeNow, now);
    if (now < atomic_load(&gBox->freeLow)) atomic_store(&gBox->freeLow, now);
    atomic_store(&gBox->last, (int64_t)time(NULL));
}
// Which code lies where: the places of a crash are only addresses, and those change with every start.
static void listImages(BOOL tell) {
    if (!gBox) return;
    static _Atomic bool busy;
    if (atomic_exchange(&busy, true)) return;
    NSString *home = NSBundle.mainBundle.bundlePath;
    NSMutableArray<NSString *> *added = [NSMutableArray array];
    int n = 0;
    for (uint32_t i = 0, all = _dyld_image_count(); i < all && n < PV_BOX_IMAGES; i++) {
        const struct mach_header_64 *head = (const struct mach_header_64 *)_dyld_get_image_header(i);
        const char *path = _dyld_get_image_name(i);
        if (!head || !path || head->magic != MH_MAGIC_64) continue;
        uint64_t size = 0;
        const uint8_t *at = (const uint8_t *)(head + 1);
        for (uint32_t k = 0; k < head->ncmds && !size; k++) {
            const struct load_command *c = (const struct load_command *)at;
            if (c->cmd == LC_SEGMENT_64 && !strcmp(((const struct segment_command_64 *)c)->segname, "__TEXT")) size = ((const struct segment_command_64 *)c)->vmsize;
            at += c->cmdsize;
        }
        const char *slash = strrchr(path, '/');
        PVBoxImage *one = &gBox->image[n++];
        one->base = (uint64_t)head; one->size = size;
        strncpy(one->name, slash ? slash + 1 : path, sizeof one->name);
        // What was put into the app besides Zalo's own frameworks: another mod can be the one that falls over.
        NSString *whole = tell ? @(path) : nil;
        if (added.count < 16 && [whole hasPrefix:home] && [whole hasSuffix:@".dylib"]) [added addObject:clean(whole.lastPathComponent, 50)];
    }
    atomic_store(&gBox->images, n);
    if (tell && added.count) PVLog(@"mods: %@", [added componentsJoinedByString:@" "]);
    atomic_store(&busy, false);
}
void PVBoxStep(NSString *what, int calls) {
    if (!gBox) return;
    char step[48] = { 0 };
    strncpy(step, what.UTF8String ?: "", 47);
    memcpy(gBox->step, step, 48);
    if (calls < 0) return;
    // Zalo brings more code in for its first call.
    if (atomic_exchange(&gBox->calls, calls) == 0 && calls) dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ listImages(NO); });
}
void PVBoxClosed(void) { if (gBox) atomic_store(&gBox->alive, 0); }

#pragma mark - A fault

// Zalo's own handlers stay in charge: this one notes where it happened, puts them back and steps
// aside, and the same fault then goes to them. Nothing here may allocate or take a lock.
static struct sigaction gBefore[32];
static uint64_t bare(uint64_t p) { return p & 0x0000007FFFFFFFFFULL; }
static void fault(int sig, siginfo_t *info, void *context) {
    sigaction(sig, &gBefore[sig], NULL);
    static _Atomic bool been;
    if (gBox && !atomic_exchange(&been, true)) {
        int n = 0;
#if defined(__arm64__)
        ucontext_t *uc = context;
        if (uc && uc->uc_mcontext) {
            atomic_store(&gBox->pc[n++], bare((uint64_t)arm_thread_state64_get_pc(uc->uc_mcontext->__ss)));
            atomic_store(&gBox->pc[n++], bare((uint64_t)arm_thread_state64_get_lr(uc->uc_mcontext->__ss)));
            uint64_t fp = bare((uint64_t)arm_thread_state64_get_fp(uc->uc_mcontext->__ss)), pair[2];
            while (n < PV_BOX_FRAMES && fp && !(fp & 7)) {
                vm_size_t got = 0;
                if (vm_read_overwrite(mach_task_self(), (vm_address_t)fp, sizeof pair, (vm_address_t)pair, &got) != KERN_SUCCESS || got != sizeof pair) break;
                uint64_t next = bare(pair[0]), back = bare(pair[1]);
                if (!back) break;
                atomic_store(&gBox->pc[n++], back);
                if (next <= fp) break;
                fp = next;
            }
        }
#endif
        atomic_store(&gBox->count, n);
        atomic_store(&gBox->code, info ? info->si_code : 0);
        atomic_store(&gBox->sig, sig);
    }
    // A fault comes again by itself once this returns; one that was sent has to be sent again.
    if (sig == SIGABRT || (info && info->si_code == SI_USER)) pthread_kill(pthread_self(), sig);
}
static void listen(void) {
    struct sigaction mine = { 0 };
    mine.sa_sigaction = fault;
    mine.sa_flags = SA_SIGINFO | SA_ONSTACK;
    sigemptyset(&mine.sa_mask);
    int all[] = { SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGABRT, SIGFPE };
    for (size_t i = 0; i < sizeof all / sizeof *all; i++) sigaction(all[i], &mine, &gBefore[all[i]]);
}

void PVBoxStart(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *caches = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
        int fd = open([caches URLByAppendingPathComponent:@"pvbox"].fileSystemRepresentation, O_RDWR | O_CREAT, 0600);
        if (fd < 0) return;
        PVBoxFile *was = calloc(1, sizeof *was);
        if (was && read(fd, was, sizeof *was) == (ssize_t)sizeof *was && was->magic == PV_BOX_MAGIC) tellOf(was);
        free(was);
        void *map = ftruncate(fd, sizeof(PVBoxFile)) ? MAP_FAILED : mmap(NULL, sizeof(PVBoxFile), PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
        close(fd);
        if (map == MAP_FAILED) return;
        memset(map, 0, sizeof(PVBoxFile));
        PVBoxFile *box = map;
        box->magic = PV_BOX_MAGIC;
        atomic_store(&box->freeLow, 99999);
        atomic_store(&box->began, (int64_t)time(NULL));
        atomic_store(&box->front, UIApplication.sharedApplication && UIApplication.sharedApplication.applicationState == UIApplicationStateActive);   // not made yet at launch
        gBox = box;
        PVBoxTick();
        atomic_store(&box->alive, 1);
        NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
        [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(__unused NSNotification *n) { atomic_store(&box->front, 1); }];
        [nc addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil usingBlock:^(__unused NSNotification *n) { atomic_store(&box->front, 0); }];
        [nc addObserverForName:UIApplicationWillTerminateNotification object:nil queue:nil usingBlock:^(__unused NSNotification *n) { PVBoxClosed(); }];
        [nc addObserverForName:UIApplicationDidReceiveMemoryWarningNotification object:nil queue:nil usingBlock:^(__unused NSNotification *n) { atomic_fetch_add(&box->warnings, 1); }];
        // After Zalo has put its own handlers in place, so that they are the ones called next.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ listen(); });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ listImages(YES); });
    });
}
