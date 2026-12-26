// SPDX-License-Identifier: GPL-3.0-or-later
// PVLock — see PVLock.h. Written for Zalỏ Business by iOSVN.
#import "PVLock.h"
#import "PVSeal.h"
#import "PVBook.h"
#import "PVBookUI.h"
#import "PVMenu.h"
#import "PVUtility.h"
#import "PVLog.h"
#import <LocalAuthentication/LocalAuthentication.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSString *const kChats = @"pvlock.chats", *const kPin = @"pvlock.pin", *const kShowWords = @"pvlock.words";
static NSUserDefaults *prefs(void) { return NSUserDefaults.standardUserDefaults; }

#pragma mark - Which chats

static id value(id o, NSString *key) {
    if (!o) return nil;
    @try { return [o valueForKey:key]; } @catch (NSException *e) { return nil; }
}
static NSString *keyOf(NSString *thread, BOOL group) {
    if (![thread isKindOfClass:NSString.class]) return nil;
    if (group && [thread hasPrefix:@"g"]) thread = [thread substringFromIndex:1];
    return thread.length ? [(group ? @"g" : @"u") stringByAppendingString:thread] : nil;
}
static NSString *keyOfChat(UIViewController *chat) {
    Class many = NSClassFromString(@"ChatGroupViewController");
    for (NSString *k in @[ @"rt_threadId", @"threadId", @"toUserID" ]) {
        id v = value(chat, k);
        if ([v isKindOfClass:NSString.class] && [v length]) return keyOf(v, many && [chat isKindOfClass:many]);
    }
    return nil;
}
static NSDictionary<NSString *, NSString *> *gLocked;      // key: name; read from any thread, replaced as a whole
static NSMutableSet<NSString *> *gOpen;                    // unlocked for now, main thread
static NSDictionary *locked(void) { @synchronized (kChats) { return gLocked ?: @{}; } }
static void setLocked(NSDictionary *all) {
    @synchronized (kChats) { gLocked = [all copy]; }
    [prefs() setObject:all forKey:kChats];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ PVUWriteOptions(); });
}
NSUInteger PVLockCount(void) { return locked().count; }
BOOL PVLockHas(NSString *thread) { NSDictionary *all = locked(); return all.count && thread.length && (all[keyOf(thread, NO)] || all[keyOf(thread, YES)]); }
static BOOL showsWords(void) { return [prefs() boolForKey:kShowWords]; }
NSArray<NSString *> *PVLockNames(void) { return showsWords() ? @[] : locked().allValues; }

#pragma mark - The PIN

// Only its stretched form is kept.
static BOOL hasPin(void) { return [prefs() dictionaryForKey:kPin] != nil; }
static NSData *stretched(NSString *pin, NSData *salt) {
    uint8_t out[32];
    return PVSealStretch(pin.UTF8String, salt.bytes, salt.length, 120000, out) ? [NSData dataWithBytes:out length:32] : nil;
}
static BOOL digits(NSString *pin) {
    return pin.length >= 4 && pin.length <= 12 && [pin rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789"].invertedSet].location == NSNotFound;
}
static BOOL setPin(NSString *pin) {
    NSMutableData *salt = [NSMutableData dataWithLength:16];
    arc4random_buf(salt.mutableBytes, 16);
    NSData *made = stretched(pin, salt);
    if (made) [prefs() setObject:@{ @"salt": salt, @"hash": made } forKey:kPin];
    return made != nil;
}
static BOOL rightPin(NSString *pin) {
    NSDictionary *d = [prefs() dictionaryForKey:kPin];
    NSData *salt = d[@"salt"], *hash = d[@"hash"];
    if (![salt isKindOfClass:NSData.class] || ![hash isKindOfClass:NSData.class] || hash.length != 32 || !pin.length) return NO;
    NSData *made = stretched(pin, salt);
    return made && PVSealSame(made.bytes, hash.bytes, 32);
}
static UIViewController *top(void) { return PVBizTop(); }
static void askPin(NSString *note, void (^done)(BOOL yes)) {
    static int wrong; static NSTimeInterval until;       // main thread
    NSTimeInterval left = until - NSProcessInfo.processInfo.systemUptime;
    if (left > 0) { [PVBookUI toast:[NSString stringWithFormat:@"Sai nhiều lần, thử lại sau %d giây", (int)ceil(left)]]; done(NO); return; }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Nhập mã PIN" message:note preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.secureTextEntry = YES; f.keyboardType = UIKeyboardTypeNumberPad; f.textAlignment = NSTextAlignmentCenter; }];
    __weak UIAlertController *weak = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) { done(NO); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Mở" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        if (rightPin(weak.textFields.firstObject.text)) { wrong = 0; done(YES); return; }
        if (++wrong % 5 == 0) until = NSProcessInfo.processInfo.systemUptime + 30 * (wrong / 5);
        askPin(@"Mã PIN chưa đúng", done);
    }]];
    [top() presentViewController:a animated:YES completion:nil];
}
// Face ID first; the PIN, or the phone's own passcode when there is no PIN.
static void prove(NSString *why, void (^done)(BOOL yes)) {
    static BOOL asking;
    if (asking) return;
    asking = YES;
    void (^end)(BOOL) = ^(BOOL yes) { asking = NO; done(yes); };
    LAContext *lock = [LAContext new];
    LAPolicy policy = hasPin() ? LAPolicyDeviceOwnerAuthenticationWithBiometrics : LAPolicyDeviceOwnerAuthentication;
    if (![lock canEvaluatePolicy:policy error:nil]) {
        if (hasPin()) askPin(nil, end); else end(YES);   // neither a PIN nor a passcode is left: nothing to ask for
        return;
    }
    if (hasPin()) lock.localizedFallbackTitle = @"Nhập mã PIN";
    [lock evaluatePolicy:policy localizedReason:why reply:^(BOOL yes, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL left = error.code == LAErrorUserCancel || error.code == LAErrorSystemCancel || error.code == LAErrorAppCancel;
            if (yes || !hasPin() || left) end(yes);
            else askPin(nil, end);
        });
    }];
}

#pragma mark - The cover

@interface PVLockCover : UIView
@property (nonatomic, weak) UIViewController *chat;
@property (nonatomic, copy) NSString *key;
@end
static void unlock(PVLockCover *cover);
@implementation PVLockCover
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    self.backgroundColor = UIColor.systemBackgroundColor;
    self.layer.zPosition = 20000;
    self.tag = 0x505655;                                // the glass of the chat leaves this one alone
    UIImageView *sign = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"lock.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:44 weight:UIImageSymbolWeightSemibold]]];
    sign.tintColor = PVBizOrange();
    UILabel *title = [UILabel new];
    title.text = @"Trò chuyện đã khoá"; title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle2]; title.textAlignment = NSTextAlignmentCenter;
    UIButtonConfiguration *c = UIButtonConfiguration.filledButtonConfiguration;
    c.title = @"Mở khoá"; c.image = [UIImage systemImageNamed:@"faceid"]; c.imagePadding = 8; c.buttonSize = UIButtonConfigurationSizeLarge;
    c.cornerStyle = UIButtonConfigurationCornerStyleCapsule; c.baseBackgroundColor = PVBizOrange();
    __weak PVLockCover *weak = self;
    UIButton *open = [UIButton buttonWithConfiguration:c primaryAction:[UIAction actionWithHandler:^(UIAction *a) { if (weak) unlock(weak); }]];
    UIButtonConfiguration *b = UIButtonConfiguration.plainButtonConfiguration;
    b.title = @"Quay lại"; b.buttonSize = UIButtonConfigurationSizeLarge; b.baseForegroundColor = UIColor.secondaryLabelColor;
    UIButton *back = [UIButton buttonWithConfiguration:b primaryAction:[UIAction actionWithHandler:^(UIAction *a) {
        UIViewController *chat = weak.chat;
        if (chat.navigationController.viewControllers.count > 1) [chat.navigationController popViewControllerAnimated:YES];
        else [chat dismissViewControllerAnimated:YES completion:nil];
    }]];
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[ sign, title, open, back ]];
    stack.axis = UILayoutConstraintAxisVertical; stack.alignment = UIStackViewAlignmentCenter; stack.spacing = 18;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[ [stack.centerXAnchor constraintEqualToAnchor:self.centerXAnchor], [stack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor constant:-20],
        [stack.widthAnchor constraintLessThanOrEqualToAnchor:self.widthAnchor constant:-40] ]];
    self.accessibilityViewIsModal = YES;
    return self;
}
@end

static char kCover;
static __weak UIViewController *gShown;
static BOOL gLeft;                               // for the background, since the last time
static PVLockCover *coverOf(UIViewController *chat) { return chat ? objc_getAssociatedObject(chat, &kCover) : nil; }
BOOL PVLockCovers(UIViewController *chat) { return coverOf(chat) != nil; }
static void place(UIViewController *chat, PVLockCover *cover) {
    UIView *host = chat.viewIfLoaded;
    if (!host) return;
    if (cover.superview != host) [host addSubview:cover];
    else if (host.subviews.lastObject != cover) [host bringSubviewToFront:cover];
    if (!CGRectEqualToRect(cover.frame, host.bounds)) cover.frame = host.bounds;
}
// The bar above holds the way to the chat's photos.
static void bar(UIViewController *chat, BOOL usable) {
    UINavigationController *nav = chat.navigationController;
    if (nav && nav.navigationBar.userInteractionEnabled != usable && (usable || nav.topViewController == chat)) nav.navigationBar.userInteractionEnabled = usable;
}
static BOOL cover(UIViewController *chat) {
    if (!locked().count) return NO;
    PVLockCover *cover = coverOf(chat);
    if (cover) { place(chat, cover); return YES; }
    NSString *key = keyOfChat(chat);
    if (!key || !locked()[key] || [gOpen containsObject:key] || !chat.viewIfLoaded) return NO;
    cover = [[PVLockCover alloc] initWithFrame:chat.view.bounds];
    cover.chat = chat; cover.key = key;
    objc_setAssociatedObject(chat, &kCover, cover, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    place(chat, cover);
    [chat.view endEditing:YES];
    return YES;
}
static void uncover(UIViewController *chat) {
    PVLockCover *cover = coverOf(chat);
    if (!cover) return;
    objc_setAssociatedObject(chat, &kCover, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    bar(chat, YES);
    [UIView animateWithDuration:.2 animations:^{ cover.alpha = 0; } completion:^(BOOL f) { [cover removeFromSuperview]; }];
    [chat.view setNeedsLayout];
}
static void unlock(PVLockCover *cover) {
    __weak PVLockCover *weak = cover;
    prove(@"Mở trò chuyện đã khoá", ^(BOOL yes) {
        PVLockCover *still = weak;
        if (!yes || !still) return;
        [gOpen addObject:still.key];
        PVLog(@"lock: opened");
        uncover(still.chat);
    });
}
void PVLockChatAppears(UIViewController *chat) { if (cover(chat)) bar(chat, NO); }
void PVLockChatShown(UIViewController *chat) {
    gShown = chat;
    NSString *key = locked().count ? keyOfChat(chat) : nil, *name = nil;
    if (key && locked()[key] && [(name = value(chat, @"displayName")) isKindOfClass:NSString.class] && name.length && ![name isEqualToString:locked()[key]]) {
        NSMutableDictionary *all = [locked() mutableCopy];   // the notices are told by the name
        all[key] = name;
        setLocked(all);
    }
    if (!cover(chat)) return;
    bar(chat, NO);
    PVLockCover *lid = coverOf(chat);
    if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive) unlock(lid);
}
void PVLockChatLayout(UIViewController *chat) { PVLockCover *lid = coverOf(chat); if (lid) place(chat, lid); }
void PVLockChatLeaves(UIViewController *chat) { if (coverOf(chat)) bar(chat, YES); }
void PVLockChatGone(UIViewController *chat) {
    if (gShown == chat) gShown = nil;
    UINavigationController *nav = chat.navigationController;
    if (nav && [nav.viewControllers containsObject:chat]) return;   // a photo or a page lies over it
    NSString *key = gOpen.count ? keyOfChat(chat) : nil;
    if (key) [gOpen removeObject:key];
}
void PVLockStart(void) {
    gOpen = [NSMutableSet set];
    NSDictionary *all = [prefs() dictionaryForKey:kChats];
    @synchronized (kChats) { gLocked = all; }
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    // Before iOS takes its picture for the app switcher.
    [nc addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        [gOpen removeAllObjects];
        gLeft = YES;
        UIViewController *chat = gShown;
        if (chat && cover(chat)) bar(chat, NO);
    }];
    [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        // Face ID itself makes the app inactive and active again: only a real return asks.
        BOOL back = gLeft;
        gLeft = NO;
        PVLockCover *lid = coverOf(gShown);
        if (!back || !lid.window) return;
        unlock(lid);
    }];
}

#pragma mark - The chat list and the notices

static char kRow;
@interface NSObject (PVLockRow)
- (id)messageItem;
- (id)subtitleView;
- (BOOL)isGroup;
@end
void PVLockRow(UIView *cell) {
    UILabel *mark = objc_getAssociatedObject(cell, &kRow);
    BOOL hide = NO;
    if (locked().count && !showsWords() && [cell respondsToSelector:@selector(messageItem)]) {
        id item = [cell messageItem];
        if ([item respondsToSelector:@selector(isGroup)]) {
            NSString *key = keyOf(value(item, @"threadid"), [item isGroup]);
            hide = key && locked()[key];
        }
    }
    if (!hide && !mark) return;
    UIView *words = [cell respondsToSelector:@selector(subtitleView)] ? [cell subtitleView] : nil;
    if (!hide || ![words isKindOfClass:UIView.class] || !words.superview) {
        [mark removeFromSuperview];
        objc_setAssociatedObject(cell, &kRow, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if ([words isKindOfClass:UIView.class]) words.alpha = 1;
        return;
    }
    if (!mark) {
        mark = [UILabel new];
        mark.text = @"🔒 Trò chuyện đã khoá";
        mark.font = [UIFont systemFontOfSize:14];
        mark.textColor = UIColor.secondaryLabelColor;
        objc_setAssociatedObject(cell, &kRow, mark, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (mark.superview != words.superview) [words.superview addSubview:mark];
    CGRect f = words.frame;
    f.size.height = MAX(20, MIN(f.size.height, 24));
    mark.frame = f;
    words.alpha = 0;
}
UNNotificationRequest *PVLockNotice(UNNotificationRequest *request) {
    if (![request isKindOfClass:UNNotificationRequest.class] || showsWords()) return request;
    NSDictionary *all = locked();
    UNNotificationContent *c = request.content;
    if (!all.count || !c.title.length) return request;
    BOOL hide = NO;
    NSString *thread = c.threadIdentifier;
    if (thread.length > 3) hide = all[keyOf(thread, NO)] || all[keyOf(thread, YES)];
    for (NSString *name in all.allValues) if (!hide && name.length) hide = [c.title isEqualToString:name] || (name.length > 3 && [c.title containsString:name]);
    if (!hide) return request;
    UNMutableNotificationContent *plain = [c mutableCopy];
    plain.body = @"🔒 Có tin nhắn mới";
    plain.subtitle = @"";
    plain.attachments = @[];
    return [UNNotificationRequest requestWithIdentifier:request.identifier content:plain trigger:request.trigger];
}

#pragma mark - Settings

static void choosePin(UIViewController *from, void (^done)(void)) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:hasPin() ? @"Đổi mã PIN" : @"Đặt mã PIN" message:@"Từ 4 đến 12 chữ số" preferredStyle:UIAlertControllerStyleAlert];
    for (NSString *hint in @[ @"Mã PIN mới", @"Nhập lại" ])
        [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = hint; f.secureTextEntry = YES; f.keyboardType = UIKeyboardTypeNumberPad; }];
    __weak UIAlertController *weak = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *one = weak.textFields[0].text, *two = weak.textFields[1].text;
        if (!digits(one)) [PVBookUI toast:@"Mã PIN cần 4 đến 12 chữ số"];
        else if (![one isEqualToString:two]) [PVBookUI toast:@"Hai lần nhập không giống nhau"];
        else [PVBookUI toast:setPin(one) ? @"Đã đặt mã PIN" : @"Không lưu được mã PIN"];
        if (done) done();
    }]];
    [from presentViewController:a animated:YES completion:nil];
}
static BOOL canAsk(void) { return hasPin() || [[LAContext new] canEvaluatePolicy:LAPolicyDeviceOwnerAuthentication error:nil]; }

PVMenuItem *PVLockItem(void) {
    UIViewController *chat = PVChat.current;
    NSString *key = keyOfChat(chat);
    if (!key || PVLockCovers(chat)) return nil;
    NSString *name = PVChat.displayName ?: @"Trò chuyện";
    if (locked()[key])
        return [PVMenuItem row:@"Bỏ khoá" symbol:@"lock.open.fill" tone:PVTonePurple value:nil tap:^(UIView *from) {
            prove(@"Bỏ khoá trò chuyện này", ^(BOOL yes) {
                if (!yes) return;
                NSMutableDictionary *all = [locked() mutableCopy];
                [all removeObjectForKey:key];
                setLocked(all);
                [PVBookUI toast:@"Đã bỏ khoá trò chuyện"];
            });
        }];
    return [PVMenuItem row:@"Khoá chat này" symbol:@"lock.fill" tone:PVTonePurple value:@"Face ID" tap:^(UIView *from) {
        if (!canAsk()) { [PVBookUI toast:@"Đặt mã PIN trước: Zalỏ Business, Riêng tư, Khoá trò chuyện"]; return; }
        NSMutableDictionary *all = [locked() mutableCopy];
        all[key] = name;
        [gOpen addObject:key];
        setLocked(all);
        PVLog(@"lock: added");
        [PVBookUI toast:@"Đã khoá. Lần mở sau sẽ hỏi Face ID"];
    }];
}

@interface PVLockCtl : PVMenuController
@end
@implementation PVLockCtl
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Khoá trò chuyện";
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(leave) name:UIApplicationDidEnterBackgroundNotification object:nil];
}
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }
- (void)leave { [self.navigationController popToRootViewControllerAnimated:NO]; }
- (NSArray<PVMenuSection *> *)sections {
    __weak typeof(self) weak = self;
    NSMutableArray *people = [NSMutableArray array];
    NSDictionary *all = locked();
    for (NSString *key in [all keysSortedByValueUsingSelector:@selector(localizedCaseInsensitiveCompare:)]) {
        BOOL group = [key hasPrefix:@"g"];
        PVMenuItem *item = [PVMenuItem row:all[key] symbol:group ? @"person.3.fill" : @"person.fill" tone:group ? PVToneTeal : PVToneBlue value:@"Bỏ khoá" tap:^(UIView *from) {
            NSMutableDictionary *left = [locked() mutableCopy];
            [left removeObjectForKey:key];
            setLocked(left);
            [weak refresh];
        }];
        item.leaves = NO;
        [people addObject:item];
    }
    if (!people.count) {
        PVMenuItem *none = [PVMenuItem row:@"Chưa khoá chat nào" symbol:@"lock.open.fill" tone:PVToneGray value:nil tap:nil];
        none.leaves = NO;
        [people addObject:none];
    }
    NSMutableArray *ways = [NSMutableArray arrayWithObject:[PVMenuItem row:@"Mã PIN riêng" symbol:@"number" tone:PVTonePurple value:hasPin() ? @"Đổi" : @"Đặt" tap:^(UIView *from) {
        if (weak) choosePin(weak, ^{ [weak refresh]; });
    }]];
    if (hasPin()) {
        PVMenuItem *drop = [PVMenuItem row:@"Bỏ mã PIN" symbol:@"minus.circle.fill" tone:PVToneGray value:nil tap:^(UIView *from) {
            if (![[LAContext new] canEvaluatePolicy:LAPolicyDeviceOwnerAuthentication error:nil]) { [PVBookUI toast:@"iPhone chưa có mật mã nên cần giữ mã PIN"]; return; }
            [prefs() removeObjectForKey:kPin];
            [weak refresh];
        }];
        drop.leaves = NO;
        [ways addObject:drop];
    }
    [ways addObject:[PVMenuItem toggle:@"Giấu nội dung tin" symbol:@"text.redaction" tone:PVTonePurple detail:@"Trong danh sách chat và thông báo" isOn:^BOOL { return !showsWords(); } flip:^(BOOL on) {
        [prefs() setBool:!on forKey:kShowWords];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ PVUWriteOptions(); });
    }]];
    return @[
        [PVMenuSection title:@"Đang khoá" style:PVMenuRows items:people footer:@"Để khoá: mở trò chuyện, chạm nút cặp cam rồi chọn Khoá chat này."],
        [PVMenuSection title:@"Cách mở" style:PVMenuRows items:ways footer:@"Không đặt mã PIN thì dùng Face ID hoặc mật mã iPhone. Chat khoá lại khi rời chat hoặc rời Zalỏ. Tìm kiếm của Zalo vẫn thấy tin trong chat đã khoá."],
    ];
}
@end
void PVLockOpenPage(UIViewController *from) {
    __weak UIViewController *weak = from;
    void (^open)(void) = ^{ [weak.navigationController pushViewController:[PVLockCtl new] animated:YES]; };
    if (!locked().count && !hasPin()) { open(); return; }
    prove(@"Mở trang Khoá trò chuyện", ^(BOOL yes) { if (yes) open(); });
}
