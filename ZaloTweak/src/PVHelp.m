// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
#import "PVHelp.h"
#import "PVRemote.h"
#import "PVReset.h"
#import "PVBox.h"
#import "PVExtras.h"
#import "PVArt.h"
#import "PVUtility.h"
#import "PVCallUI.h"
#import "PVBookUI.h"
#import "PVBook.h"
#import "PVShare.h"
#import "PVLog.h"
#import <sys/utsname.h>

static NSUserDefaults *prefs(void) { return NSUserDefaults.standardUserDefaults; }
static NSString *const kTold = @"pvr.told";
static NSString *const kChannel = @"https://t.me/ioscrackvn";
static void leave(NSURL *url) { if (url) [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil]; }
static PVMenuItem *plain(PVMenuItem *item, NSString *detail) { item.detail = detail; item.leaves = NO; return item; }

#pragma mark - Hỏi đáp

@interface PVHelpCtl : PVMenuController <UISearchResultsUpdating>
@end
@implementation PVHelpCtl { UISearchController *_search; NSString *_open; BOOL _asking; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Hỏi đáp";
    _search = [[UISearchController alloc] initWithSearchResultsController:nil];
    _search.obscuresBackgroundDuringPresentation = NO;
    _search.searchResultsUpdater = self;
    _search.searchBar.placeholder = @"Tìm, gõ không dấu cũng được";
    self.navigationItem.searchController = _search;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refresh) name:PVRemoteChanged object:nil];
}
- (void)updateSearchResultsForSearchController:(UISearchController *)s { [self refresh]; }
// Every word somebody typed has to be somewhere in the question, its answer or its other names.
- (NSArray<NSDictionary *> *)found {
    NSMutableArray *words = [[PVBookFold(_search.searchBar.text ?: @"") componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet] mutableCopy];
    [words removeObject:@""];
    if (!words.count) return PVRemoteHelp();
    NSMutableArray *title = [NSMutableArray array], *rest = [NSMutableArray array];
    for (NSDictionary *one in PVRemoteHelp()) {
        NSArray *other = [one[@"tu_khoa"] isKindOfClass:NSArray.class] ? one[@"tu_khoa"] : @[];
        NSString *question = PVBookFold([NSString stringWithFormat:@"%@ %@", one[@"hoi"], [other componentsJoinedByString:@" "]]), *all = [question stringByAppendingString:PVBookFold(one[@"dap"])];
        BOOL inTitle = YES, inAll = YES;
        for (NSString *word in words) { inTitle &= [question containsString:word]; inAll &= [all containsString:word]; }
        if (inTitle) [title addObject:one]; else if (inAll) [rest addObject:one];
    }
    return [title arrayByAddingObjectsFromArray:rest];
}
- (NSArray<PVMenuSection *> *)sections {
    __weak typeof(self) weak = self;
    // Under the name of their group, in the order the groups first come; what was searched for in one list, best first.
    BOOL looking = _search.searchBar.text.length > 0;
    NSMutableArray<NSString *> *groups = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSMutableArray *> *under = [NSMutableDictionary dictionary];
    for (NSDictionary *one in [self found]) {
        NSString *name = [one[@"id"] isKindOfClass:NSString.class] ? one[@"id"] : one[@"hoi"];
        NSString *group = !looking && [one[@"nhom"] isKindOfClass:NSString.class] ? one[@"nhom"] : @"";
        NSMutableArray *rows = under[group];
        if (!rows) { rows = under[group] = [NSMutableArray array]; [groups addObject:group]; }
        BOOL open = [name isEqual:_open];
        [rows addObject:plain([PVMenuItem row:one[@"hoi"] symbol:open ? @"chevron.down" : @"questionmark" tone:open ? PVToneOrange : PVToneBlue value:nil tap:^(__unused UIView *from) {
            typeof(self) me = weak;
            if (!me) return;
            me->_open = open ? nil : name;
            [me refresh];
        }], open ? one[@"dap"] : nil)];
        NSString *title = nil;
        // An older build may not have the page: then there is only the answer.
        UIViewController *page = open && [one[@"trang"] isKindOfClass:NSString.class] ? PVPageNamed(one[@"trang"], &title) : nil;
        if (page) [rows addObject:[PVMenuItem row:[one[@"nut"] isKindOfClass:NSString.class] ? one[@"nut"] : [@"Mở " stringByAppendingString:title] symbol:@"arrow.right" tone:PVToneGreen value:nil
            tap:^(__unused UIView *from) { [weak open:PVPageNamed(one[@"trang"], NULL)]; }]];
    }
    NSMutableArray *all = [NSMutableArray array];
    for (NSString *group in groups) [all addObject:[PVMenuSection title:group.length ? group : nil style:PVMenuRows items:under[group] footer:nil]];
    if (!groups.count) [all addObject:[PVMenuSection title:nil style:PVMenuRows items:@[] footer:@"Chưa có câu trả lời cho ý này. Bạn gửi báo lỗi hoặc hỏi trên Telegram nhé."]];
    [all addObject:[PVMenuSection title:@"Vẫn chưa được?" style:PVMenuRows items:@[
        [PVMenuItem row:@"Gửi báo lỗi cho iOSVN" symbol:@"paperplane.fill" tone:PVToneOrange value:nil tap:^(__unused UIView *from) { [weak open:PVReportController()]; }],
        plain([PVMenuItem row:@"Hỏi trên Telegram" symbol:@"bubble.left.and.bubble.right.fill" tone:PVToneBlue value:nil tap:^(__unused UIView *from) { leave([NSURL URLWithString:kChannel]); }], nil),
    ] footer:nil]];
    if (PVRemoteCan()) {
        PVMenuItem *now = plain([PVMenuItem row:@"Kiểm tra ngay" symbol:@"arrow.clockwise" tone:PVToneTeal value:nil tap:^(__unused UIView *from) {
            typeof(self) me = weak;
            if (!me || me->_asking) return;
            me->_asking = YES;
            PVRemoteCheck(^(NSString *problem, BOOL fresh) {
                typeof(self) back = weak;
                if (back) back->_asking = NO;
                [PVBookUI toast:problem ?: fresh ? @"Đã có nội dung mới" : @"Đang là nội dung mới nhất"];
            });
        }], nil);
        [all addObject:[PVMenuSection title:@"Nội dung" style:PVMenuRows items:PVRemoteAllowed() ? @[ [self fetching], now ] : @[ [self fetching] ]
            footer:[NSString stringWithFormat:@"Nội dung số %ld. Zalỏ xem trên GitHub của iOSVN vài lần mỗi ngày: câu trả lời mới, tin về bản mới, tính năng đang lỗi cần tạm tắt. Chỉ tải chữ về, không gửi gì của bạn đi. Tắt thì dùng nội dung có sẵn trong app.", (long)PVRemoteNumber()]]];
    }
    return all;
}
- (PVMenuItem *)fetching {
    return [PVMenuItem toggle:@"Tự cập nhật nội dung" symbol:@"icloud.and.arrow.down.fill" tone:PVToneGreen detail:nil isOn:^BOOL{ return PVRemoteAllowed(); } flip:^(BOOL on) { PVRemoteAllow(on); }];
}
@end
UIViewController *PVHelpController(void) { return [PVHelpCtl new]; }

#pragma mark - Báo lỗi

@interface PVReadCtl : UIViewController
@property (nonatomic, copy) NSString *words;
@end
@implementation PVReadCtl
- (void)loadView {
    UITextView *view = [UITextView new];
    view.editable = NO;
    view.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];
    view.textContainerInset = UIEdgeInsetsMake(16, 12, 16, 12);
    view.backgroundColor = UIColor.systemBackgroundColor;
    view.text = self.words;
    self.view = view;
}
@end

static NSString *phone(void) { struct utsname name; return uname(&name) ? @"?" : @(name.machine) ?: @"?"; }
@interface PVReportCtl : PVMenuController
@end
@implementation PVReportCtl { NSString *_words, *_contact, *_log; BOOL _busy; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Báo lỗi";
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *log = nil;
        @autoreleasepool { log = PVSafeLog() ?: @""; }
        dispatch_async(dispatch_get_main_queue(), ^{ self->_log = log; [self refresh]; });
    });
}
// All of it, as it goes out: shown before sending, nothing is added afterwards.
- (NSDictionary *)report {
    NSString *log = _log ?: @"";
    if (log.length > 120000) log = [log substringFromIndex:[log rangeOfComposedCharacterSequenceAtIndex:log.length - 120000].location];
    NSMutableArray *off = [NSMutableArray array];
    for (NSDictionary *one in PVRemoteOff()) if ([one[@"xong"] boolValue]) [off addObject:one[@"khoa"]];
    return @{
        @"app": @"zalo", @"ban": PVVersion(), @"may": phone(), @"ios": UIDevice.currentDevice.systemVersion ?: @"?",
        @"goc": [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"?",
        @"noi_dung": @(PVRemoteNumber()), @"dang_tat": off,
        @"mo_ta": _words ?: @"", @"lien_he": _contact ?: @"", @"nhat_ky": log,
    };
}
- (NSString *)readable {
    NSDictionary *r = [self report];
    return [NSString stringWithFormat:@"Zalỏ %@ · Zalo %@ · iOS %@ · %@\nNội dung số %@, đang tắt từ xa: %@\n\nMô tả: %@\nLiên hệ: %@\n\n%@",
        r[@"ban"], r[@"goc"], r[@"ios"], r[@"may"], r[@"noi_dung"], [r[@"dang_tat"] count] ? [r[@"dang_tat"] componentsJoinedByString:@", "] : @"không",
        _words.length ? _words : @"(trống)", _contact.length ? _contact : @"(không để lại)", r[@"nhat_ky"]];
}
- (NSArray<PVMenuSection *> *)sections {
    __weak typeof(self) weak = self;
    PVMenuItem *words = [PVMenuItem row:_words.length ? @"Mô tả lỗi" : @"Mô tả lỗi (cần có)" symbol:@"text.alignleft" tone:PVToneBlue value:nil tap:^(__unused UIView *from) { [weak write:NO]; }];
    words.detail = _words.length ? _words : @"Đang làm gì thì bị, ở màn hình nào";
    PVMenuItem *contact = [PVMenuItem row:@"Telegram của bạn" symbol:@"at" tone:PVToneTeal value:nil tap:^(__unused UIView *from) { [weak write:YES]; }];
    contact.detail = _contact.length ? _contact : @"Không bắt buộc. Để lại thì iOSVN mới hỏi lại bạn được";
    PVMenuItem *look = [PVMenuItem row:@"Xem trước nội dung gửi đi" symbol:@"eye.fill" tone:PVTonePurple value:_log ? nil : @"đang đọc…" tap:^(__unused UIView *from) {
        typeof(self) me = weak;
        if (!me || !me->_log) return;
        PVReadCtl *page = [PVReadCtl new];
        page.title = @"Nội dung gửi đi"; page.words = [me readable];
        [me open:page];
    }];
    BOOL direct = PVRemoteReportURL() != nil;
    PVMenuItem *send = plain([PVMenuItem row:_busy ? @"Đang gửi…" : direct ? @"Gửi cho iOSVN" : @"Chia sẻ tệp nhật ký" symbol:direct ? @"paperplane.fill" : @"square.and.arrow.up" tone:PVToneOrange value:nil
        tap:^(__unused UIView *from) { [weak send]; }], nil);
    PVMenuItem *channel = plain([PVMenuItem row:@"Mở kênh Telegram iOSVN" symbol:@"bubble.left.and.bubble.right.fill" tone:PVToneBlue value:nil tap:^(__unused UIView *from) { leave([NSURL URLWithString:kChannel]); }], nil);
    return @[
        [PVMenuSection title:nil style:PVMenuRows items:@[ words, contact, look ] footer:@"Nhật ký không có tên người, nội dung tin nhắn, mã cuộc trò chuyện hay số tài khoản. Đừng ghi mật khẩu hoặc mã xác nhận vào phần mô tả."],
        [PVMenuSection title:nil style:PVMenuRows items:direct ? @[ send ] : @[ send, channel ]
            footer:direct ? @"Bấm gửi thì nội dung trên mới đi, về thẳng Telegram của iOSVN." : @"Chưa mở gửi thẳng. Bạn chia sẻ tệp này lên kênh Telegram của iOSVN giúp mình."],
    ];
}
- (void)write:(BOOL)contact {
    PVTextEditController *page = [PVTextEditController new];
    page.title = contact ? @"Telegram của bạn" : @"Mô tả lỗi";
    page.text = (contact ? _contact : _words) ?: @"";
    page.hint = contact ? @"Ví dụ: @tenban" : @"Ví dụ: mở nhóm có nhiều ảnh rồi vuốt lên thì app bị đứng";
    __weak typeof(self) weak = self;
    page.onSave = ^(NSString *text) {
        typeof(self) me = weak;
        if (!me) return;
        NSUInteger most = contact ? 60 : 1500;
        if (text.length > most) text = [text substringToIndex:[text rangeOfComposedCharacterSequenceAtIndex:most].location];
        if (contact) me->_contact = text; else me->_words = text;
    };
    [self open:page];
}
- (void)send {
    if (_busy) return;
    if (!_log) { [PVBookUI toast:@"Đang đọc nhật ký, chờ một chút"]; return; }
    NSURL *where = PVRemoteReportURL();
    if (!where) { PVExportLog(self, [self readable], NO); return; }
    if (_words.length < 5) { [PVBookUI toast:@"Bạn ghi giúp vài chữ mô tả lỗi"]; return; }
    NSData *body = [NSJSONSerialization dataWithJSONObject:[self report] options:0 error:nil];
    if (!body) return;
    _busy = YES; [self refresh];
    NSMutableURLRequest *ask = [NSMutableURLRequest requestWithURL:where cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:30];
    ask.HTTPMethod = @"POST";
    [ask setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [ask setValue:@"Zalo-iOSVN" forHTTPHeaderField:@"User-Agent"];
    NSURLSession *session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
    [[session uploadTaskWithRequest:ask fromData:body completionHandler:^(NSData *data, NSURLResponse *response, __unused NSError *error) {
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        id answer = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSString *code = [answer isKindOfClass:NSDictionary.class] && [answer[@"ma"] isKindOfClass:NSString.class] ? answer[@"ma"] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{ [self sent:status code:code]; });
    }] resume];
    [session finishTasksAndInvalidate];
}
- (void)sent:(NSInteger)status code:(NSString *)code {
    _busy = NO;
    BOOL good = status == 200 && code.length && code.length < 20;
    PVLog(@"report: status=%ld", (long)status);
    if (good) _words = nil;
    [self refresh];
    if (!self.viewIfLoaded.window || self.presentedViewController) { [PVBookUI toast:good ? [@"Đã gửi, mã " stringByAppendingString:code] : @"Chưa gửi được báo lỗi"]; return; }
    UIAlertController *say = [UIAlertController alertControllerWithTitle:good ? @"Đã gửi báo lỗi" : @"Chưa gửi được"
        message:good ? [NSString stringWithFormat:@"Mã của bạn là %@. Khi hỏi trên Telegram, bạn gửi kèm mã này.", code]
            : status == 429 ? @"Bạn vừa gửi nhiều lần rồi. Chờ một lúc rồi gửi lại nhé." : @"Kiểm tra mạng rồi thử lại, hoặc chia sẻ tệp nhật ký lên kênh Telegram của iOSVN."
        preferredStyle:UIAlertControllerStyleAlert];
    if (good) [say addAction:[UIAlertAction actionWithTitle:@"Chép mã" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x) { UIPasteboard.generalPasteboard.string = code; }]];
    else [say addAction:[UIAlertAction actionWithTitle:@"Chia sẻ tệp" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x) {
        dispatch_async(dispatch_get_main_queue(), ^{ PVExportLog(self, [self readable], NO); });
    }]];
    [say addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:say animated:YES completion:nil];
}
@end
UIViewController *PVReportController(void) { return [PVReportCtl new]; }

#pragma mark - Đặt lại mặc định

@interface PVResetCtl : PVMenuController
@end
@implementation PVResetCtl
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Đặt lại mặc định"; }
- (NSArray<PVMenuSection *> *)sections {
    __weak typeof(self) weak = self;
    NSMutableArray *rows = [NSMutableArray arrayWithObject:plain([PVMenuItem row:@"Đặt lại toàn bộ cài đặt" symbol:@"arrow.counterclockwise" tone:PVToneRed value:nil tap:^(__unused UIView *from) { [weak ask]; }], nil)];
    if (PVResetCanUndo()) [rows addObject:plain([PVMenuItem row:@"Hoàn tác lần đặt lại vừa rồi" symbol:@"arrow.uturn.backward" tone:PVToneBlue value:nil tap:^(__unused UIView *from) {
        PVResetUndo();
        [weak done:@"Đã trả lại cài đặt cũ"];
    }], nil)];
    return @[ [PVMenuSection title:nil style:PVMenuRows items:rows footer:@"Đưa mọi công tắc, hình nền, kính, phông chữ, màu và bộ cảm xúc về như lúc mới cài. Ẩn \"Đã xem\" và che màn hình cũng về tắt.\n\nGiữ nguyên: tin nhắn, sổ khách, mẫu trả lời, sản phẩm, tin vắng mặt và câu trả lời tự động, chat đã khoá hoặc đã ẩn, mã PIN, tin đã thu hồi, bản ghi âm, biểu tượng ứng dụng. Cài đặt gốc của Zalo không bị đụng tới. Còn nền đen thì đó là giao diện tối của Zalo: vào Cài đặt › Giao diện và ngôn ngữ để đổi."] ];
}
- (void)ask {
    UIAlertController *ask = [UIAlertController alertControllerWithTitle:@"Đặt lại toàn bộ cài đặt của Zalỏ?" message:@"Tin nhắn và dữ liệu bán hàng vẫn giữ nguyên. Bạn hoàn tác được ngay tại trang này." preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weak = self;
    [ask addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [ask addAction:[UIAlertAction actionWithTitle:@"Đặt lại" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *x) {
        NSUInteger many = PVResetSettings();
        PVLog(@"reset: %lu settings", (unsigned long)many);
        if (many) [weak done:@"Đã đặt lại"]; else [PVBookUI toast:@"Đang là mặc định, không có gì để đặt lại"];
    }]];
    [self presentViewController:ask animated:YES completion:nil];
}
- (void)done:(NSString *)title {
    PVUWriteOptions();
    UIApplication.sharedApplication.idleTimerDisabled = PVUKeepAwake();
    PVXRefreshSurfaces();
    PVFacesChanged();
    [self refresh];
    // Fonts, tabs and the calls' sounds are read once, at the start.
    UIAlertController *say = [UIAlertController alertControllerWithTitle:title message:@"Cần đóng Zalỏ rồi mở lại để áp dụng hết. Chưa mở lại thì hình nền, kính, màu và phông chữ cũ có thể còn trên màn hình." preferredStyle:UIAlertControllerStyleAlert];
    [say addAction:[UIAlertAction actionWithTitle:@"Để sau" style:UIAlertActionStyleCancel handler:nil]];
    [say addAction:[UIAlertAction actionWithTitle:@"Đóng Zalỏ" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x) {
        [NSUserDefaults.standardUserDefaults synchronize];
        PVBoxClosed();
        [UIApplication.sharedApplication sendAction:NSSelectorFromString(@"suspend") to:UIApplication.sharedApplication from:nil forEvent:nil];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ exit(0); });
    }]];
    [self presentViewController:say animated:YES completion:nil];
}
@end
UIViewController *PVResetController(void) { return [PVResetCtl new]; }

#pragma mark - News

@interface PVNewerCtl : PVMenuController
@end
@implementation PVNewerCtl
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Bản mới"; }
- (NSArray<PVMenuSection *> *)sections {
    NSDictionary *new = PVRemoteNewer();
    if (!new) return @[ [PVMenuSection title:nil style:PVMenuRows items:@[] footer:@"Bạn đang dùng bản mới nhất."] ];
    NSMutableArray *rows = [NSMutableArray array];
    for (NSString *line in new[@"moi"]) [rows addObject:plain([PVMenuItem row:line symbol:@"sparkles" tone:PVToneOrange value:nil tap:nil], nil)];
    return @[
        [PVMenuSection title:[NSString stringWithFormat:@"Zalỏ %@", new[@"ban"]] style:PVMenuRows items:rows footer:[NSString stringWithFormat:@"Bạn đang dùng %@.", PVVersion()]],
        [PVMenuSection title:nil style:PVMenuRows items:@[ [PVMenuItem row:@"Mở trang tải" symbol:@"arrow.down.circle.fill" tone:PVToneGreen value:nil tap:^(__unused UIView *from) { leave(new[@"link"]); }] ]
            footer:@"Sao lưu trước, rồi ký bằng đúng chứng chỉ đang dùng và cài đè, đừng xoá app cũ."],
    ];
}
@end
NSArray<PVMenuItem *> *PVHelpNews(PVMenuController *page) {
    __weak PVMenuController *weak = page;
    NSMutableArray *rows = [NSMutableArray array];
    NSDictionary *new = PVRemoteNewer();
    if (new) [rows addObject:[PVMenuItem row:@"Có bản mới" symbol:@"arrow.down.circle.fill" tone:PVToneGreen value:new[@"ban"] tap:^(__unused UIView *from) { [weak open:[PVNewerCtl new]]; }]];
    NSString *notice = PVRemoteNotice();
    if (notice) [rows addObject:plain([PVMenuItem row:@"Tin từ iOSVN" symbol:@"megaphone.fill" tone:PVToneBlue value:nil tap:nil], notice)];
    for (NSDictionary *one in PVRemoteOff()) {
        NSString *why = [one[@"xong"] boolValue] ? one[@"ly_do"] : [one[@"ly_do"] stringByAppendingString:@" Sẽ tắt từ lần mở app sau."];
        [rows addObject:plain([PVMenuItem row:[@"iOSVN đang tạm tắt: " stringByAppendingString:one[@"ten"]] symbol:@"wrench.and.screwdriver.fill" tone:PVToneRed value:nil tap:nil], why)];
    }
    return rows;
}

// A feature that stops working by itself looks like a fault: said once, in words.
static void tellOff(void) {
    NSMutableArray *keys = [NSMutableArray array], *lines = [NSMutableArray array];
    for (NSDictionary *one in PVRemoteOff()) if ([one[@"xong"] boolValue]) {
        [keys addObject:one[@"khoa"]];
        [lines addObject:[NSString stringWithFormat:@"%@: %@", one[@"ten"], one[@"ly_do"]]];
    }
    NSString *all = [[keys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","], *told = [prefs() stringForKey:kTold];
    if (!keys.count) { if (told) [prefs() removeObjectForKey:kTold]; return; }
    if ([told isEqual:all]) return;
    [prefs() setObject:all forKey:kTold];
    UIAlertController *say = [UIAlertController alertControllerWithTitle:@"iOSVN tạm tắt tính năng đang lỗi"
        message:[[lines componentsJoinedByString:@"\n"] stringByAppendingString:@"\n\nCài đặt của bạn vẫn giữ nguyên, có bản sửa thì tự bật lại."] preferredStyle:UIAlertControllerStyleAlert];
    [say addAction:[UIAlertAction actionWithTitle:@"Đã hiểu" style:UIAlertActionStyleDefault handler:nil]];
    PVPresentDetached(say, nil);
}
void PVHelpStart(void) {
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *n) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive) tellOff();
        });
    }];
}
