// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Other icons for the Home Screen. They lie in the IPA itself (Packaging/icons), where iOS
// wants them: an IPA made with only the dylib has none, and the page says so.
#import "PVArt.h"
#import "PVMenu.h"
#import "PVBookUI.h"
#import "PVLog.h"
#import "PVRemote.h"

static NSArray<NSArray<NSString *> *> *icons(void) {
    static NSArray *all; static dispatch_once_t once;
    dispatch_once(&once,^{
        NSDictionary *there = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleIcons"][@"CFBundleAlternateIcons"];
        NSMutableArray *found = [NSMutableArray array];
        NSMutableSet *left = [NSMutableSet setWithArray:[there isKindOfClass:NSDictionary.class] ? there.allKeys : @[]];
        for (NSArray *one in @[ @[ @"PV_Cam", @"Cam iOSVN" ], @[ @"PV_Bien_Xanh", @"Biển xanh" ], @[ @"PV_Liquid_Glass", @"Liquid Glass" ], @[ @"PV_Kim_Cuong", @"Kim cương" ], @[ @"PV_Vang_Den", @"Vàng đen" ], @[ @"PV_Neon", @"Neon" ],
                                @[ @"PV_Cuc_Quang", @"Cực quang" ], @[ @"PV_Hoang_Hon", @"Hoàng hôn" ], @[ @"PV_Tet", @"Tết" ], @[ @"PV_Noel", @"Noel" ] ])
            if ([there isKindOfClass:NSDictionary.class] && there[one[0]]) { [found addObject:one]; [left removeObject:one[0]]; }
        // Any other in the IPA: its name comes with the content, or from its file.
        for (NSString *name in [left.allObjects sortedArrayUsingSelector:@selector(compare:)])
            if ([name hasPrefix:@"PV_"]) [found addObject:@[ name, [[name substringFromIndex:3] stringByReplacingOccurrencesOfString:@"_" withString:@" "] ]];
        all = found;
    });
    return all;
}
static NSString *now(void) { return UIApplication.sharedApplication.alternateIconName; }
NSString *PVAppIconName(void) {
    for (NSArray<NSString *> *one in icons()) if ([one[0] isEqual:now()]) return PVRemoteIconName(one[0]) ?: one[1];
    return @"Mặc định";
}
#pragma mark - Whether iOS will take a change at all

// With another bundle in the signature than the app's own, iOS 18.7 on an iPhone XS Max turned every
// change down with -54; another phone is said to take it all the same. So only a refusal that was
// really met is spoken of, and it is forgotten as soon as a change goes through.
static NSString *const kRefused = @"pvx.icon.refused";     // the bundle and the iOS it was met with
static NSString *here(void) { return [NSString stringWithFormat:@"%@ %@", NSBundle.mainBundle.bundleIdentifier, UIDevice.currentDevice.systemVersion]; }
static BOOL refused(void) { return [[NSUserDefaults.standardUserDefaults stringForKey:kRefused] isEqual:here()]; }
typedef struct __SecTask *PVIconSecTask;
extern PVIconSecTask SecTaskCreateFromSelf(CFAllocatorRef allocator);
extern CFTypeRef SecTaskCopyValueForEntitlement(PVIconSecTask task, CFStringRef entitlement, CFErrorRef *error);
static BOOL signedForAnother(void) {
    static BOOL other; static dispatch_once_t once;
    dispatch_once(&once, ^{
        PVIconSecTask task = SecTaskCreateFromSelf(NULL);
        if (!task) return;
        id value = CFBridgingRelease(SecTaskCopyValueForEntitlement(task, CFSTR("application-identifier"), NULL));
        CFRelease(task);
        NSString *whole = [value isKindOfClass:NSString.class] ? value : nil, *mine = NSBundle.mainBundle.bundleIdentifier;
        NSRange dot = [whole rangeOfString:@"."];
        other = mine.length && whole.length && dot.location != NSNotFound && ![[whole substringFromIndex:dot.location + 1] isEqual:mine];
    });
    return other;
}
static NSString *const kSigned = @"iOS trên máy này không cho đổi biểu tượng, thường là vì app được ký bằng cert của bundle khác. Bạn chọn biểu tượng trong app ký, ngay trước khi cài.";

#pragma mark - Changing it

static NSString *const kChosen = @"pvx.icon", *const kLost = @"pvx.icon.lost";     // "-": Zalỏ's usual one
static NSUserDefaults *prefs(void) { return NSUserDefaults.standardUserDefaults; }
static const int kTries = 6;
static BOOL same(NSString *a, NSString *b) { return a == b || [a isEqualToString:b]; }

// iOS turns a change down while it is busy with the one before it, and now and then does not
// answer at all. So: one at a time, asked again after longer and longer waits, and of several
// taps the last one wins. What the icon is afterwards counts, not what the answer says.
static BOOL busy, waiting;
static NSString *next; static void (^nextDone)(NSError *);
static void change(NSString *name, int tries, void (^done)(NSError *)) {
    if (busy) { next = name; nextDone = done; waiting = YES; return; }
    busy = YES;
    __block BOOL answered = NO;
    void (^after)(NSError *) = ^(NSError *error) {
        if (answered) return;
        answered = YES;
        if (same(name, now())) error = nil;
        else if (!error) error = [NSError errorWithDomain:@"PVIcon" code:1 userInfo:nil];
        if (!error) [prefs() removeObjectForKey:kRefused];
        BOOL again = error && tries > 1 && !(error.code == -54 && refused());
        if (!again && error.code == -54) [prefs() setObject:here() forKey:kRefused];
        if (!again || tries == kTries) PVLog(@"app icon: %@ %@", error ? [NSString stringWithFormat:@"failed %@ %ld", error.domain, (long)error.code] : @"set", name ?: @"default");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((again && !waiting ? .7 * (kTries + 1 - tries) : .1) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            busy = NO;
            if (waiting) {
                NSString *then = next; void (^thenDone)(NSError *) = nextDone;
                waiting = NO; next = nil; nextDone = nil;
                change(then, kTries, thenDone);
            } else if (again) change(name, tries - 1, done);
            else if (done) done(error);
        });
    };
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) { after([NSError errorWithDomain:@"PVIcon" code:2 userInfo:nil]); return; }
    [UIApplication.sharedApplication setAlternateIconName:name completionHandler:^(NSError *error) { dispatch_async(dispatch_get_main_queue(), ^{ after(error); }); }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ after(nil); });
}
// The chosen one gone at the next start (an IPA put on anew, or Zalo itself): put back once a
// start, and left alone after three starts in a row.
void PVAppIconStart(void) {
    __block BOOL looked = NO;
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
        if (looked) return;
        looked = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            NSString *chosen = [prefs() stringForKey:kChosen];
            if (refused()) return;
            if (!chosen) { if (now()) [prefs() setObject:now() forKey:kChosen]; return; }
            if ([chosen isEqual:@"-"] || same(chosen, now())) { [prefs() removeObjectForKey:kLost]; return; }
            BOOL there = NO;
            for (NSArray<NSString *> *one in icons()) there |= [one[0] isEqual:chosen];
            NSInteger lost = [prefs() integerForKey:kLost];
            PVLog(@"app icon: lost %@", chosen);
            if (!there || lost >= 3 || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
            [prefs() setInteger:lost + 1 forKey:kLost];
            change(chosen, kTries, nil);
        });
    }];
}

static UIImage *picture(NSString *name) {
    if (!name) {
        NSArray *files = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleIcons"][@"CFBundlePrimaryIcon"][@"CFBundleIconFiles"];
        name = [files isKindOfClass:NSArray.class] ? files.lastObject : nil;
    }
    return name ? [UIImage imageNamed:name] : nil;
}
@interface PVAppIconCtl : PVMenuController
@end
@implementation PVAppIconCtl
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Biểu tượng ứng dụng"; }
- (void)use:(NSString *)name {
    if (same(name, now()) && !busy) return;
    __weak typeof(self) weak = self;
    [prefs() setObject:name ?: @"-" forKey:kChosen];
    [prefs() removeObjectForKey:kLost];
    change(name, kTries, ^(NSError *error) {
        if (error.code == -54 && signedForAnother()) {
            UIAlertController *say = [UIAlertController alertControllerWithTitle:@"iOS không cho đổi" message:kSigned preferredStyle:UIAlertControllerStyleAlert];
            [say addAction:[UIAlertAction actionWithTitle:@"Đã hiểu" style:UIAlertActionStyleDefault handler:nil]];
            [weak presentViewController:say animated:YES completion:nil];
        } else [PVBookUI toast:error ? @"iOS đang bận, chưa đổi được. Đợi vài giây rồi chọn lại" : @"Đã đổi biểu tượng"];
        if (error) [prefs() setObject:now() ?: @"-" forKey:kChosen];
        [weak refresh];
    });
}
- (PVMenuItem *)row:(NSString *)name title:(NSString *)title {
    BOOL used = name == now() || [name isEqual:now()];
    __weak typeof(self) weak = self;
    PVMenuItem *row = [PVMenuItem row:title symbol:@"app.fill" tone:PVToneOrange value:used ? @"Đang dùng" : nil tap:^(__unused UIView *from) { [weak use:name]; }];
    row.picture = picture(name);
    row.leaves = NO;
    return row;
}
- (NSArray<PVMenuSection *> *)sections {
    NSMutableArray *rows = [NSMutableArray arrayWithObject:[self row:nil title:@"Mặc định"]];
    for (NSArray<NSString *> *one in icons())
        if ([one[0] isEqual:now()] || PVRemoteIconShown(one[0], NSDate.date)) [rows addObject:[self row:one[0] title:PVRemoteIconName(one[0]) ?: one[1]]];
    return @[ [PVMenuSection title:nil style:PVMenuRows items:rows footer:refused() && signedForAnother() ? kSigned : rows.count > 1 && UIApplication.sharedApplication.supportsAlternateIcons ? @"Hình do iOSVN vẽ. iOS sẽ báo một lần mỗi khi đổi. Màn hình chính vẫn hiện hình cũ thì khởi động lại iPhone." : @"Bản đang cài không kèm biểu tượng khác. Hãy cài IPA Zalỏ của iOSVN."] ];
}
@end
UIViewController *PVAppIconController(void) { return [PVAppIconCtl new]; }
