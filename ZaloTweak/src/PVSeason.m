// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Christmas and Tet: the faces of the season stand in for the chosen ones, and for a few seconds
// after the app is opened snow or petals come down. What was chosen is back when it is over.
#import "PVArt.h"
#import "PVLunar.h"
#import "PVMenu.h"
#import "PVLog.h"
#import "PVRemote.h"

static NSString *const kSeason = @"pvx.season";             // "auto", "noel", "tet", "dao", "off"
static NSString *const kSkip   = @"pvx.season.skip";        // the season somebody chose other faces in
static NSString *const kFall   = @"pvx.season.nofall";      // only the faces, nothing comes down
static NSString *const kNoDao  = @"pvx.season.nodao";       // which petals; neither set: mixed
static NSString *const kNoMai  = @"pvx.season.nomai";
static NSUserDefaults *prefs(void) { return NSUserDefaults.standardUserDefaults; }

static NSString *byDate(NSDate *date, NSInteger *year) {
    NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    NSDateComponents *day = [calendar components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:date];
    *year = day.year;
    NSString *said = PVRemoteSeason(date);     // dates of a year not in the list above, or a longer season
    if (said) return said;
    if (day.month == 12 && day.day >= 15 && day.day <= 30) return @"13";
    if ((day.month == 12 && day.day == 31) || (day.month == 1 && day.day <= 3)) return @"dao";     // New Year's Day
    // Tet by the lunar calendar as Vietnam reckons it: from the 23rd of the last month, when the
    // kitchen gods leave, to the tenth of the first.
    PVLunarDate moon = PVLunarOf(PVDayNumber((int)day.day,(int)day.month,(int)day.year),7);
    if ((moon.month == 12 && moon.day >= 23) || (moon.month == 1 && !moon.leap && moon.day <= 10)) return @"12";
    return nil;
}
static NSString *seasonTag(NSString **set) {
    static NSString *lastSet, *lastTag, *lastMode; static NSTimeInterval until;
    @synchronized (NSCalendar.class) {
        NSString *mode = [prefs() stringForKey:kSeason] ?: @"auto";
        NSTimeInterval now = NSDate.date.timeIntervalSince1970;
        if (![mode isEqual:lastMode] || now > until) {
            NSInteger year = 0;
            lastMode = mode; until = now + 600;
            lastSet = [mode isEqual:@"noel"] ? @"13" : [mode isEqual:@"tet"] ? @"12" : [mode isEqual:@"dao"] ? @"dao" : [mode isEqual:@"auto"] ? byDate(NSDate.date,&year) : nil;
            lastTag = lastSet ? [NSString stringWithFormat:@"%@-%@-%ld",mode,lastSet,(long)year] : nil;
        }
        *set = lastSet;
        return lastTag;
    }
}
// The season itself, whatever faces were chosen.
static NSString *season(void) { NSString *set = nil; seasonTag(&set); return set; }
NSString *PVSeason(void) {
    NSString *set = nil, *tag = seasonTag(&set);
    if (!tag || [set isEqual:@"dao"] || [tag isEqual:[prefs() stringForKey:kSkip]]) return nil;      // "dao": petals only
    // Who keeps Zalo's own faces is not given others by the calendar.
    if ([tag hasPrefix:@"auto"] && [[prefs() stringForKey:@"pvx.faces"] isEqual:@"off"]) return nil;
    return set;
}
void PVSeasonOverruled(void) {
    NSString *set = nil, *tag = seasonTag(&set);
    if (tag) [prefs() setObject:tag forKey:kSkip];
}

#pragma mark - What comes down

static __weak UIView *sky;
static void clearSky(void) {
    UIView *now = sky;
    if (!now) return;
    sky = nil;
    [UIView animateWithDuration:.35 animations:^{ now.alpha = 0; } completion:^(__unused BOOL done) { [now removeFromSuperview]; }];
}
static double between(double low, double high) { return low + (high - low) * arc4random_uniform(10001) / 10000.; }
static UIWindow *mainWindow(void) {
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class] && s.activationState == UISceneActivationStateForegroundActive)
            for (UIWindow *w in ((UIWindowScene *)s).windows) if (w.isKeyWindow && !w.hidden) return w;
    return nil;
}
// NO: it cannot be now, and is worth another try a little later. Asked for by hand, it always comes.
static BOOL comeDown(NSString *wanted) {
    NSString *set = wanted ?: season();
    if (!set || sky) return YES;
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return NO;
    BOOL petals = ![set isEqual:@"13"], dao = ![prefs() boolForKey:kNoDao], mai = ![prefs() boolForKey:kNoMai];
    if (petals && !dao && !mai) return YES;
    UIWindow *window = mainWindow();
    if (!wanted) {
        if ([prefs() boolForKey:kFall]) return YES;
        if (UIAccessibilityIsReduceMotionEnabled() || NSProcessInfo.processInfo.lowPowerModeEnabled) { PVLog(@"season: %@ quiet, the phone saves motion or power",set); return YES; }
        if (!window || window.rootViewController.presentedViewController) return NO;      // a call, a photo, a question
    }
    UIImage *flake = PVArt(petals ? @"petal_1" : @"13_prop");
    if (!window || !flake) { PVLog(@"season: %@ failed, %@",set,window ? @"no picture" : @"no window"); return NO; }
    PVLog(@"season: %@ comes down",set);
    UIView *view = [[UIView alloc] initWithFrame:window.bounds];
    view.userInteractionEnabled = NO; view.accessibilityElementsHidden = YES;
    [window addSubview:view];
    sky = view;
    if (petals) {
        double lasts = PVPetalsFall(view,dao,mai);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)((lasts + .2) * NSEC_PER_SEC)),dispatch_get_main_queue(),^{ [view removeFromSuperview]; });
        return YES;
    }
    CGSize screen = window.bounds.size;
    CFTimeInterval now = [view.layer convertTime:CACurrentMediaTime() fromLayer:nil];
    double last = 0;
    for (int i = 0; i < 30; i++) {
        CALayer *one = [CALayer layer];
        CGFloat side = between(14,30), x = between(0,screen.width), sway = between(14,44) * (i % 2 ? 1 : -1);
        one.contents = (id)flake.CGImage; one.minificationFilter = kCAFilterTrilinear; one.bounds = CGRectMake(0,0,side,side); one.opacity = 0;
        [view.layer addSublayer:one];
        UIBezierPath *way = [UIBezierPath bezierPath];
        [way moveToPoint:CGPointMake(x,-30)];
        [way addCurveToPoint:CGPointMake(x + sway,screen.height + 30) controlPoint1:CGPointMake(x + sway * 2,screen.height * .33) controlPoint2:CGPointMake(x - sway * 2,screen.height * .66)];
        CAKeyframeAnimation *fall = [CAKeyframeAnimation animationWithKeyPath:@"position"], *turn = [CAKeyframeAnimation animationWithKeyPath:@"transform.rotation.z"], *see = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
        fall.path = way.CGPath;
        turn.values = @[@0,@(between(1.5,5) * (i % 2 ? 1 : -1))];
        see.values = @[@0,@.95,@.95,@0]; see.keyTimes = @[@0,@.08,@.8,@1];
        CAAnimationGroup *all = [CAAnimationGroup animation];
        all.animations = @[fall,turn,see];
        all.duration = between(5.5,8.5); double wait = between(0,6); all.beginTime = now + wait;
        if (@available(iOS 15.0, *)) all.preferredFrameRateRange = CAFrameRateRangeMake(15,30,30);
        [one addAnimation:all forKey:@"fall"];
        last = MAX(last,wait + all.duration);
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)((last + .2) * NSEC_PER_SEC)),dispatch_get_main_queue(),^{ [view removeFromSuperview]; });
    return YES;
}
static void soon(int tries) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(2.5 * NSEC_PER_SEC)),dispatch_get_main_queue(),^{ if (!comeDown(nil) && tries > 0) soon(tries - 1); });
}
void PVSeasonStart(void) {
    static CFTimeInterval before;
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
        if (!season() || (before > 0 && CACurrentMediaTime() - before < 600)) return;
        before = CACurrentMediaTime();
        soon(8);
    }];
}

#pragma mark - Choosing

static NSArray<NSArray<NSString *> *> *modes(void) {
    return @[ @[ @"auto", @"Tự động theo ngày", @"calendar" ], @[ @"noel", @"Noel", @"snowflake" ], @[ @"tet", @"Tết", @"sparkles" ], @[ @"dao", @"Đào mai rơi", @"camera.macro" ], @[ @"off", @"Tắt", @"xmark" ] ];
}
static NSString *mode(void) { return [prefs() stringForKey:kSeason] ?: @"auto"; }
NSString *PVSeasonName(void) {
    for (NSArray<NSString *> *m in modes()) if ([m[0] isEqual:mode()]) return [m[0] isEqual:@"auto"] ? @"Tự động" : m[1];
    return nil;
}
@interface PVSeasonCtl : PVMenuController
@end
@implementation PVSeasonCtl
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Hiệu ứng theo mùa"; }
- (NSArray<PVMenuSection *> *)sections {
    __weak typeof(self) weak = self;
    NSMutableArray *rows = [NSMutableArray array];
    for (NSArray<NSString *> *m in modes()) {
        BOOL now = [m[0] isEqual:mode()];
        PVMenuItem *row = [PVMenuItem row:m[1] symbol:m[2] tone:now ? PVToneOrange : PVToneGray value:now ? @"Đang dùng" : nil tap:^(__unused UIView *from) {
            [prefs() setObject:m[0] forKey:kSeason];
            [prefs() removeObjectForKey:kSkip];
            clearSky();
            PVFacesChanged();
            [weak refresh];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.5 * NSEC_PER_SEC)),dispatch_get_main_queue(),^{ NSString *set = season(); if (set) comeDown(set); });      // a look at it
        }];
        row.leaves = NO;
        [rows addObject:row];
    }
    PVMenuItem *fall = [PVMenuItem toggle:@"Tuyết và cánh hoa rơi" symbol:@"cloud.snow.fill" tone:PVToneBlue detail:@"Vài giây khi mở app, không chắn chạm" isOn:^BOOL{ return ![prefs() boolForKey:kFall]; } flip:^(BOOL on) {
        [prefs() setBool:!on forKey:kFall];
        if (!on) clearSky();
    }];
    PVMenuItem *(^kind)(NSString *, NSString *, PVTone, NSString *) = ^(NSString *title, NSString *symbol, PVTone tone, NSString *key) {
        return [PVMenuItem toggle:title symbol:symbol tone:tone detail:nil isOn:^BOOL{ return ![prefs() boolForKey:key]; } flip:^(BOOL on) {
            [prefs() setBool:!on forKey:key];
            clearSky();
            // A look at what is left, unless nothing or only snow is wanted.
            if ([mode() isEqual:@"off"] || [mode() isEqual:@"noel"] || [prefs() boolForKey:kFall]) return;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.5 * NSEC_PER_SEC)),dispatch_get_main_queue(),^{ comeDown(@"dao"); });
        }];
    };
    return @[
        [PVMenuSection title:nil style:PVMenuRows items:rows footer:@"Tự động: tuyết rơi dịp Noel (15 đến 30/12), đào mai rơi dịp Tết dương (31/12 đến 3/1) và Tết âm (23 tháng Chạp đến mùng 10, theo lịch âm Việt Nam). Noel và Tết âm đổi cả bộ cảm xúc, hết mùa trở về bộ của bạn.\n\nĐào mai rơi: có hoa quanh năm, không đổi bộ cảm xúc."],
        [PVMenuSection title:@"Loại hoa" style:PVMenuRows items:@[ kind(@"Cánh đào",@"camera.macro",PVTonePink,kNoDao), kind(@"Cánh mai",@"camera.macro",PVToneOrange,kNoMai) ] footer:@"Bật cả hai thì hoa trộn lẫn, bật một cái thì chỉ rơi loại đó. Tắt cả hai thì không có hoa, tuyết Noel vẫn rơi."],
        [PVMenuSection title:nil style:PVMenuRows items:@[ fall ] footer:@"Không rơi khi máy bật Giảm chuyển động hoặc Tiết kiệm pin."],
    ];
}
@end
UIViewController *PVSeasonController(void) { return [PVSeasonCtl new]; }
