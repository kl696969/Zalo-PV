// SPDX-License-Identifier: GPL-3.0-or-later
// PVTools — see PVTools.h. Written for Zalỏ Business by iOSVN.
#import "PVTools.h"
#import "PVLunar.h"
#import "PVMenu.h"
#import "PVBookUI.h"
#import "PVKeep.h"
#import "PVCallGuard.h"
#import "PVRecorder.h"
#import "PVLog.h"
#import <UserNotifications/UserNotifications.h>
#import <WebKit/WebKit.h>
#import <objc/message.h>

static NSUserDefaults *prefs(void) { return NSUserDefaults.standardUserDefaults; }
static id ask(id target, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    return [target respondsToSelector:sel] ? ((id (*)(id, SEL))objc_msgSend)(target, sel) : nil;
}

#pragma mark - A voice message as a file

NSInteger const PVVoiceMenuType = 771203;
static NSInteger typeOf(id item) {
    SEL sel = NSSelectorFromString(@"menuType");
    return [item respondsToSelector:sel] ? ((NSInteger (*)(id, SEL))objc_msgSend)(item, sel) : 0;
}
BOOL PVVoiceInMenu(NSArray *items) {
    if (![items isKindOfClass:NSArray.class]) return NO;
    for (id item in items) if (typeOf(item) == PVVoiceMenuType) return YES;
    return NO;
}
static BOOL isVoice(id chat) {
    SEL kind = NSSelectorFromString(@"mediatype");
    return [chat respondsToSelector:kind] && ((unsigned long long (*)(id, SEL))objc_msgSend)(chat, kind) == 2;
}
NSArray *PVVoiceMenu(NSArray *items, id chat) {
    if (![items isKindOfClass:NSArray.class] || !items.count || PVVoiceInMenu(items) || !isVoice(chat)) return items;
    id item = [NSClassFromString(@"ContextMenuViewModel") new];
    Class ink = NSClassFromString(@"ZDSColor");
    id word = ask(ink, @"text_primary"), blue = ask(ink, @"accent_green_icon");
    if (!word || !blue) return items;
    NSDictionary *look = @{ @"setText:": @"Lưu tin thoại", @"setIconImage:": [UIImage systemImageNamed:@"square.and.arrow.down"] ?: [UIImage new], @"setTextColor:": word, @"setIconColor:": blue,
                            @"setDisabledTextColor:": ask(ink, @"text_disabled") ?: word, @"setDisabledIconColor:": ask(ink, @"icon_disabled") ?: blue };
    SEL number = NSSelectorFromString(@"setMenuType:");
    if (![item respondsToSelector:number]) return items;
    for (NSString *name in look) if (![item respondsToSelector:NSSelectorFromString(name)]) return items;
    for (NSString *name in look) ((void (*)(id, SEL, id))objc_msgSend)(item, NSSelectorFromString(name), look[name]);
    ((void (*)(id, SEL, NSInteger))objc_msgSend)(item, number, PVVoiceMenuType);
    NSMutableArray *menu = [items mutableCopy];
    [menu insertObject:item atIndex:MIN((NSUInteger)3, menu.count)];
    return menu;
}
void PVVoiceExport(id chat) {
    NSDictionary *media = [PVKeep describe:chat];
    if (![media[@"kind"] isEqualToString:@"voice"]) { [PVBookUI toast:@"Không đọc được tin thoại này"]; return; }
    id sent = ask(chat, @"createdate");
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]; f.dateFormat = @"yyyy-MM-dd HH.mm.ss";
    NSString *name = [@"Tin thoai " stringByAppendingString:[f stringFromDate:[sent isKindOfClass:NSDate.class] ? sent : NSDate.date]];
    [PVBookUI toast:@"Đang lấy tin thoại…"];
    [PVKeep copyOf:chat media:media named:name done:^(NSURL *file) {
        PVLog(@"voice: export ok=%d", file != nil);
        if (!file) { [PVBookUI toast:@"Tin thoại này đã hết hạn hoặc chưa tải được. Nghe thử một lần rồi lưu lại"]; return; }
        UIViewController *top = PVBizTop();
        UIActivityViewController *s = [[UIActivityViewController alloc] initWithActivityItems:@[ file ] applicationActivities:nil];
        s.popoverPresentationController.sourceView = top.view;
        s.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(top.view.bounds), CGRectGetMaxY(top.view.bounds) - 80, 1, 1);
        s.completionWithItemsHandler = ^(UIActivityType type, BOOL ok, NSArray *items, NSError *error) { [NSFileManager.defaultManager removeItemAtURL:file error:nil]; };
        [top presentViewController:s animated:YES completion:nil];
        if ([file.pathExtension isEqualToString:@"amr"]) [PVBookUI toast:@"Tin thoại kiểu cũ (AMR): cần VLC để nghe tệp này"];
    }];
}

#pragma mark - Screenshots of a profile photo

NSString *const PVFaceShotsKey = @"pvx.faceshots";
BOOL PVFaceShots(void) { return [prefs() boolForKey:PVFaceShotsKey]; }

#pragma mark - The lunar calendar

static const double kZone = 7;
static NSCalendar *plain(void) {
    static NSCalendar *c; static dispatch_once_t once;
    dispatch_once(&once, ^{ c = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian]; });
    return c;
}
static int today(void) {
    NSDateComponents *d = [plain() components:NSCalendarUnitDay | NSCalendarUnitMonth | NSCalendarUnitYear fromDate:NSDate.date];
    return PVDayNumber((int)d.day, (int)d.month, (int)d.year);
}
NSString *PVLunarToday(void) {
    PVLunarDate a = PVLunarOf(today(), kZone);
    return [NSString stringWithFormat:@"%d/%d âm", a.day, a.month];
}
static NSString *stem(int i) { return @[ @"Giáp", @"Ất", @"Bính", @"Đinh", @"Mậu", @"Kỷ", @"Canh", @"Tân", @"Nhâm", @"Quý" ][((i % 10) + 10) % 10]; }
static NSString *branch(int i) { return @[ @"Tý", @"Sửu", @"Dần", @"Mão", @"Thìn", @"Tỵ", @"Ngọ", @"Mùi", @"Thân", @"Dậu", @"Tuất", @"Hợi" ][((i % 12) + 12) % 12]; }
static NSString *both(int s, int b) { return [NSString stringWithFormat:@"%@ %@", stem(s), branch(b)]; }
static NSString *yearName(PVLunarDate a) { return both(a.year + 6, a.year + 8); }
static NSString *monthName(PVLunarDate a) { return both(a.year * 12 + a.month + 3, a.month + 1); }
static NSString *dayName(int n) { return both(n + 9, n + 1); }
// The good hours of a day go by its branch: the first two are those of the "green dragon".
static NSString *goodHours(int n) {
    int from = ((((n + 1) % 12) + 12) % 12 % 6 * 2 + 8) % 12;
    NSMutableArray *all = [NSMutableArray array];
    for (int h = 0; h < 12; h++) {
        int at = (h - from + 12) % 12;
        if (at == 0 || at == 1 || at == 4 || at == 5 || at == 7 || at == 10) [all addObject:[NSString stringWithFormat:@"%@ (%dh-%dh)", branch(h), (h * 2 + 23) % 24, (h * 2 + 1) % 24]];
    }
    return [all componentsJoinedByString:@", "];
}
static NSString *feast(PVLunarDate a) {
    if (a.leap) return nil;
    static NSDictionary *all; static dispatch_once_t once;
    dispatch_once(&once, ^{ all = @{ @"1/1": @"Tết Nguyên Đán", @"2/1": @"Mùng 2 Tết", @"3/1": @"Mùng 3 Tết", @"15/1": @"Rằm tháng Giêng", @"3/3": @"Tết Hàn thực", @"10/3": @"Giỗ Tổ Hùng Vương", @"15/4": @"Lễ Phật Đản",
        @"5/5": @"Tết Đoan Ngọ", @"7/7": @"Thất tịch", @"15/7": @"Vu Lan", @"15/8": @"Tết Trung thu", @"23/12": @"Ông Công, Ông Táo" }; });
    return all[[NSString stringWithFormat:@"%d/%d", a.day, a.month]];
}

@interface PVLunarCtl : UIViewController
@end
@implementation PVLunarCtl {
    int _month, _year, _chosen;
    UILabel *_title, *_big, *_small;
    UIStackView *_weeks;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Lịch âm";
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.view.tintColor = PVBizOrange();
    _chosen = today();
    int d; PVDayFromNumber(_chosen, &d, &_month, &_year);
    _title = [UILabel new]; _title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle2]; _title.textAlignment = NSTextAlignmentCenter;
    _title.adjustsFontSizeToFitWidth = YES;
    __weak typeof(self) weak = self;
    UIButton *(^step)(NSString *, NSString *, int) = ^(NSString *sign, NSString *name, int by) {
        UIButtonConfiguration *c = UIButtonConfiguration.grayButtonConfiguration;
        c.image = [UIImage systemImageNamed:sign]; c.cornerStyle = UIButtonConfigurationCornerStyleCapsule; c.buttonSize = UIButtonConfigurationSizeLarge;
        UIButton *b = [UIButton buttonWithConfiguration:c primaryAction:[UIAction actionWithHandler:^(UIAction *a) { [weak stepBy:by]; }]];
        b.accessibilityLabel = name;
        [b setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        return b;
    };
    UIStackView *head = [[UIStackView alloc] initWithArrangedSubviews:@[ step(@"chevron.left", @"Tháng trước", -1), _title, step(@"chevron.right", @"Tháng sau", 1) ]];
    head.spacing = 8; head.alignment = UIStackViewAlignmentCenter;
    UIStackView *names = [UIStackView new];
    names.distribution = UIStackViewDistributionFillEqually;
    for (NSString *n in @[ @"T2", @"T3", @"T4", @"T5", @"T6", @"T7", @"CN" ]) {
        UILabel *l = [UILabel new]; l.text = n; l.textAlignment = NSTextAlignmentCenter; l.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        l.textColor = [n isEqualToString:@"CN"] ? UIColor.systemRedColor : UIColor.secondaryLabelColor;
        [names addArrangedSubview:l];
    }
    _weeks = [UIStackView new]; _weeks.axis = UILayoutConstraintAxisVertical; _weeks.spacing = 4;
    _big = [UILabel new]; _big.font = [UIFont systemFontOfSize:24 weight:UIFontWeightBold]; _big.numberOfLines = 0; _big.textColor = PVBizOrange();
    _small = [UILabel new]; _small.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody]; _small.numberOfLines = 0;
    UIStackView *about = [[UIStackView alloc] initWithArrangedSubviews:@[ _big, _small ]];
    about.axis = UILayoutConstraintAxisVertical; about.spacing = 8; about.layoutMarginsRelativeArrangement = YES;
    about.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(16, 16, 16, 16);
    about.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor; about.layer.cornerRadius = 20;
    UIStackView *all = [[UIStackView alloc] initWithArrangedSubviews:@[ head, names, _weeks, about ]];
    all.axis = UILayoutConstraintAxisVertical; all.spacing = 12; all.translatesAutoresizingMaskIntoConstraints = NO;
    UIScrollView *page = [UIScrollView new];
    page.translatesAutoresizingMaskIntoConstraints = NO; page.alwaysBounceVertical = YES;
    [self.view addSubview:page]; [page addSubview:all];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide, *in = page.contentLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [page.topAnchor constraintEqualToAnchor:self.view.topAnchor], [page.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [page.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor], [page.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [all.topAnchor constraintEqualToAnchor:in.topAnchor constant:16], [all.bottomAnchor constraintEqualToAnchor:in.bottomAnchor constant:-24],
        [all.leadingAnchor constraintEqualToAnchor:in.leadingAnchor constant:16], [all.trailingAnchor constraintEqualToAnchor:in.trailingAnchor constant:-16],
        [all.widthAnchor constraintEqualToAnchor:page.frameLayoutGuide.widthAnchor constant:-32] ]];
    UIBarButtonItem *now = [[UIBarButtonItem alloc] initWithTitle:@"Hôm nay" style:UIBarButtonItemStylePlain target:self action:@selector(now)];
    UIBarButtonItem *find = [[UIBarButtonItem alloc] initWithTitle:@"Đổi ngày" style:UIBarButtonItemStylePlain target:self action:@selector(find)];
    self.navigationItem.rightBarButtonItems = @[ now, find ];
    [self draw];
}
- (void)now { [self choose:today()]; }
- (void)stepBy:(int)by {
    int m = _month - 1 + by, y = _year;
    if (m < 0) { m = 11; y--; } else if (m > 11) { m = 0; y++; }
    if (y < 1800 || y > 2198) return;
    _month = m + 1; _year = y;
    [self draw];
}
- (void)choose:(int)number {
    int d;
    _chosen = number;
    PVDayFromNumber(number, &d, &_month, &_year);
    [self draw];
}
// From a lunar date to the day.
- (void)find {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Tìm ngày âm" message:@"Nhập ngày/tháng/năm âm lịch, ví dụ 15/8/2027" preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.keyboardType = UIKeyboardTypeNumbersAndPunctuation; f.placeholder = @"15/8/2027"; }];
    __weak UIAlertController *weak = a;
    __weak typeof(self) me = self;
    void (^go)(BOOL) = ^(BOOL leap) {
        NSArray<NSString *> *p = [weak.textFields.firstObject.text componentsSeparatedByCharactersInSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet];
        PVLunarDate want = { p.count > 0 ? p[0].intValue : 0, p.count > 1 ? p[1].intValue : 0, p.count > 2 ? p[2].intValue : 0, leap };
        int n = want.year >= 1801 && want.year <= 2197 ? PVLunarToNumber(want, kZone) : 0;
        if (n) [me choose:n]; else [PVBookUI toast:leap ? @"Năm đó không nhuận tháng này" : @"Không có ngày âm này"];
    };
    [a addAction:[UIAlertAction actionWithTitle:@"Tìm" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { go(NO); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Tìm trong tháng nhuận" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { go(YES); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)draw {
    _title.text = [NSString stringWithFormat:@"Tháng %d, %d", _month, _year];
    for (UIView *v in _weeks.arrangedSubviews.copy) [v removeFromSuperview];
    int first = PVDayNumber(1, _month, _year), after = _month == 12 ? PVDayNumber(1, 1, _year + 1) : PVDayNumber(1, _month + 1, _year), now = today();
    __weak typeof(self) weak = self;
    for (int from = first - first % 7; from < after; from += 7) {   // a day number that 7 divides is a Monday
        UIStackView *week = [UIStackView new];
        week.distribution = UIStackViewDistributionFillEqually; week.spacing = 4;
        for (int n = from; n < from + 7; n++) {
            if (n < first || n >= after) { [week addArrangedSubview:[UIView new]]; continue; }
            PVLunarDate a = PVLunarOf(n, kZone);
            BOOL chosen = n == _chosen, special = a.day == 1 || a.day == 15 || feast(a);
            UIColor *day = chosen ? UIColor.whiteColor : n % 7 == 6 ? UIColor.systemRedColor : UIColor.labelColor;
            NSMutableAttributedString *t = [[NSMutableAttributedString alloc] initWithString:[NSString stringWithFormat:@"%d\n", n - first + 1]
                attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:21 weight:n == now ? UIFontWeightHeavy : UIFontWeightMedium], NSForegroundColorAttributeName: n == now && !chosen ? PVBizOrange() : day }];
            [t appendAttributedString:[[NSAttributedString alloc] initWithString:a.day == 1 || n == first ? [NSString stringWithFormat:@"%d/%d", a.day, a.month] : [NSString stringWithFormat:@"%d", a.day]
                attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:13 weight:special ? UIFontWeightBold : UIFontWeightRegular], NSForegroundColorAttributeName: chosen ? UIColor.whiteColor : special ? UIColor.systemRedColor : UIColor.secondaryLabelColor }]];
            UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
            b.titleLabel.numberOfLines = 2; b.titleLabel.textAlignment = NSTextAlignmentCenter;
            [b setAttributedTitle:t forState:UIControlStateNormal];
            b.backgroundColor = chosen ? PVBizOrange() : UIColor.secondarySystemGroupedBackgroundColor;
            b.layer.cornerRadius = 12;
            b.accessibilityLabel = [NSString stringWithFormat:@"Ngày %d, âm lịch %d tháng %d%@", n - first + 1, a.day, a.month, a.leap ? @" nhuận" : @""];
            [b.heightAnchor constraintEqualToConstant:54].active = YES;
            [b addAction:[UIAction actionWithHandler:^(UIAction *x) { [weak choose:n]; }] forControlEvents:UIControlEventTouchUpInside];
            [week addArrangedSubview:b];
        }
        [_weeks addArrangedSubview:week];
    }
    PVLunarDate a = PVLunarOf(_chosen, kZone);
    int d, m, y; PVDayFromNumber(_chosen, &d, &m, &y);
    NSString *name = feast(a), *weekday = @[ @"Thứ Hai", @"Thứ Ba", @"Thứ Tư", @"Thứ Năm", @"Thứ Sáu", @"Thứ Bảy", @"Chủ Nhật" ][_chosen % 7];
    _big.text = [NSString stringWithFormat:@"%d tháng %d%@ năm %@%@", a.day, a.month, a.leap ? @" nhuận" : @"", yearName(a), name ? [@"\n" stringByAppendingString:name] : @""];
    int full = a.day <= 15 ? _chosen + 15 - a.day : 0;
    if (!full) { int next = _chosen; do next++; while (PVLunarOf(next, kZone).day != 15); full = next; }
    int one = _chosen; if (a.day != 1) do one++; while (PVLunarOf(one, kZone).day != 1);
    int d1, m1, y1, d2, m2, y2; PVDayFromNumber(full, &d1, &m1, &y1); PVDayFromNumber(one, &d2, &m2, &y2);
    _small.text = [NSString stringWithFormat:@"%@, dương lịch %d/%d/%d\nNgày %@, tháng %@\nRằm gần nhất: %d/%d · Mùng một: %d/%d\nGiờ hoàng đạo: %@", weekday, d, m, y, dayName(_chosen), monthName(a), d1, m1, d2, m2, goodHours(_chosen)];
}
@end
UIViewController *PVLunarController(void) { return [PVLunarCtl new]; }

#pragma mark - Clearing what is only temporary

// The folders are those Zalo's own "Dữ liệu tạm" page clears. The photos of a chat lie in
// other places, one of them inside Library/Caches, so that one is never cleared as a whole.
static NSArray<NSString *> *tempPlaces(void) {
    Class reader = NSClassFromString(@"StorageDataReader");
    id one = [reader instancesRespondToSelector:NSSelectorFromString(@"getTempPaths")] ? [reader new] : nil;
    NSArray *said = ask(one, @"getTempPaths");
    NSMutableOrderedSet *all = [NSMutableOrderedSet orderedSet];
    NSString *home = [NSHomeDirectory().stringByStandardizingPath stringByAppendingString:@"/"], *docs = [home stringByAppendingString:@"Documents"], *library = [home stringByAppendingString:@"Library"],
             *caches = [library stringByAppendingString:@"/Caches"];
    if ([said isKindOfClass:NSArray.class])
        for (id p in said) {
            NSString *path = [p isKindOfClass:NSURL.class] ? [(NSURL *)p path] : [p isKindOfClass:NSString.class] ? p : nil;
            path = path.stringByStandardizingPath;
            if ([path hasPrefix:home] && ![@[ docs, library, caches ] containsObject:path]) [all addObject:path];
        }
    [all addObject:NSTemporaryDirectory().stringByStandardizingPath];
    return all.array;
}
static BOOL keepIt(NSString *name) {             // databases and locks that may be open
    NSString *e = name.pathExtension.lowercaseString;
    return [@[ @"db", @"sqlite", @"sqlite3", @"lock", @"crc", @"mmkv" ] containsObject:e] || [name hasSuffix:@"-wal"] || [name hasSuffix:@"-shm"] || [name hasSuffix:@"-journal"];
}
// Counts, or deletes, files nobody has written to for a while.
static unsigned long long sweep(BOOL away) {
    NSFileManager *fm = NSFileManager.defaultManager;
    unsigned long long sum = 0;
    for (NSString *place in tempPlaces()) @autoreleasepool {
        NSArray *keys = @[ NSURLIsRegularFileKey, NSURLFileAllocatedSizeKey, NSURLContentModificationDateKey ];
        for (NSURL *u in [fm enumeratorAtURL:[NSURL fileURLWithPath:place isDirectory:YES] includingPropertiesForKeys:keys options:0 errorHandler:^BOOL(NSURL *x, NSError *e) { return YES; }]) {
            NSDictionary *v = [u resourceValuesForKeys:keys error:nil];
            if (![v[NSURLIsRegularFileKey] boolValue] || keepIt(u.lastPathComponent) || -[v[NSURLContentModificationDateKey] timeIntervalSinceNow] < 3600) continue;
            unsigned long long n = [v[NSURLFileAllocatedSizeKey] unsignedLongLongValue];
            if (!away || [fm removeItemAtURL:u error:nil]) sum += n;
        }
    }
    NSURL *docs = [fm URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    // Backups that were made but never put anywhere: the page deletes them once they are saved.
    for (NSURL *u in [fm contentsOfDirectoryAtURL:[docs URLByAppendingPathComponent:@"PVBackup"] includingPropertiesForKeys:nil options:0 error:nil]) {
        NSNumber *n = nil; NSDate *at = nil;
        [u getResourceValue:&n forKey:NSURLFileAllocatedSizeKey error:nil]; [u getResourceValue:&at forKey:NSURLContentModificationDateKey error:nil];
        if (-at.timeIntervalSinceNow < 3600) continue;
        if (!away || [fm removeItemAtURL:u error:nil]) sum += n.unsignedLongLongValue;
    }
    return sum;
}
static NSString *size(unsigned long long n) { return [NSByteCountFormatter stringFromByteCount:(long long)n countStyle:NSByteCountFormatterCountStyleFile]; }

@interface PVCleanCtl : PVMenuController
@end
@implementation PVCleanCtl { NSString *_found, *_kept; BOOL _busy; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Dọn bộ nhớ đệm"; [self count]; }
- (void)count {
    __weak typeof(self) weak = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        unsigned long long n = sweep(NO), kept = [PVKeep bytesUsed];
        dispatch_async(dispatch_get_main_queue(), ^{
            PVCleanCtl *me = weak;
            if (!me) return;
            me->_found = size(n); me->_kept = size(kept);
            [me refresh];
        });
    });
}
- (NSArray<PVMenuSection *> *)sections {
    __weak typeof(self) weak = self;
    PVMenuItem *go = [PVMenuItem row:_busy ? @"Đang dọn…" : @"Dọn dữ liệu tạm" symbol:@"trash.fill" tone:PVToneOrange value:_found ?: @"đang tính" tap:^(UIView *from) { [weak clean]; }];
    PVMenuItem *web = [PVMenuItem row:@"Xoá bộ nhớ trang web" symbol:@"globe" tone:PVToneBlue value:nil tap:^(UIView *from) {
        [NSURLCache.sharedURLCache removeAllCachedResponses];
        [WKWebsiteDataStore.defaultDataStore removeDataOfTypes:[NSSet setWithObjects:WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, nil] modifiedSince:NSDate.distantPast completionHandler:^{ [PVBookUI toast:@"Đã xoá bộ nhớ trang web"]; }];
    }];
    web.detail = @"Không đăng xuất tài khoản nào";
    PVMenuItem *recall = [PVMenuItem row:@"Ảnh, video chống thu hồi" symbol:@"arrow.uturn.backward" tone:PVToneGray value:_kept tap:nil];
    recall.detail = @"Tự dọn. Chỉnh ở Tin đã bị thu hồi";
    go.leaves = web.leaves = recall.leaves = NO;
    return @[ [PVMenuSection title:nil style:PVMenuRows items:@[ go, web, recall ]
        footer:@"Chỉ xoá những thư mục Zalo tự coi là dữ liệu tạm: sticker đã tải, tệp tải dở, tệp trung gian. Tin nhắn, ảnh, video và tin thoại trong chat còn nguyên. Sticker sẽ tự tải lại khi cần."] ];
}
- (void)clean {
    if (_busy) return;
    if (PVCallNear() || PVRecorder.shared.recording) { [PVBookUI toast:@"Đang có cuộc gọi, dọn sau nhé"]; return; }
    _busy = YES;
    [self refresh];
    __weak typeof(self) weak = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        unsigned long long n = sweep(YES);
        PVLog(@"clean: mb=%llu", n >> 20);
        dispatch_async(dispatch_get_main_queue(), ^{
            [PVBookUI toast:[@"Đã dọn " stringByAppendingString:size(n)]];
            PVCleanCtl *me = weak;
            if (!me) return;
            me->_busy = NO;
            [me count];
        });
    });
}
@end
UIViewController *PVCleanController(void) { return [PVCleanCtl new]; }

#pragma mark - Reminders to back up

static NSString *const kEvery = @"pv.backup.every", *const kSince = @"pv.backup.since", *const kNote = @"pv.backup.remind";
NSInteger PVBackupEvery(void) { return [prefs() integerForKey:kEvery]; }
void PVSetBackupEvery(NSInteger days) {
    [prefs() setInteger:days forKey:kEvery];
    [prefs() setObject:NSDate.date forKey:kSince];
    if (!days) { PVBackupRemind(); return; }
    [UNUserNotificationCenter.currentNotificationCenter requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound completionHandler:^(BOOL ok, NSError *e) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!ok) [PVBookUI toast:@"Bật thông báo cho Zalỏ trong Cài đặt thì mới nhắc được"];
            PVBackupRemind();
        });
    }];
}
void PVBackupRemind(void) {
    UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
    NSInteger every = PVBackupEvery();
    [center removePendingNotificationRequestsWithIdentifiers:@[ kNote ]];
    if (every <= 0) return;
    NSDate *last = [prefs() objectForKey:@"pv.export.date"], *since = [prefs() objectForKey:kSince];
    if (![last isKindOfClass:NSDate.class]) last = nil;
    NSDate *from = last ?: ([since isKindOfClass:NSDate.class] ? since : NSDate.date);
    NSDate *due = [from dateByAddingTimeInterval:every * 86400.0];
    if (due.timeIntervalSinceNow < 0) due = NSDate.date;
    NSDateComponents *at = [plain() components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:due];
    at.hour = 20;
    NSDate *evening = [plain() dateFromComponents:at];
    if (evening.timeIntervalSinceNow < 60) evening = [plain() dateByAddingUnit:NSCalendarUnitDay value:1 toDate:evening options:0];
    UNMutableNotificationContent *n = [UNMutableNotificationContent new];
    n.title = @"Đến lịch sao lưu Zalo";
    n.body = last ? [NSString stringWithFormat:@"Lần gần nhất: %@. Mở Zalỏ Business, Sao lưu và khôi phục.", [NSDateFormatter localizedStringFromDate:last dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterNoStyle]]
                  : @"Bạn chưa có bản sao lưu nào. Mở Zalỏ Business, Sao lưu và khôi phục.";
    n.sound = UNNotificationSound.defaultSound;
    UNCalendarNotificationTrigger *t = [UNCalendarNotificationTrigger triggerWithDateMatchingComponents:
        [plain() components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay | NSCalendarUnitHour | NSCalendarUnitMinute fromDate:evening] repeats:NO];
    [center addNotificationRequest:[UNNotificationRequest requestWithIdentifier:kNote content:n trigger:t] withCompletionHandler:nil];
}
void PVToolsStart(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ if (PVBackupEvery() > 0) PVBackupRemind(); });
}
