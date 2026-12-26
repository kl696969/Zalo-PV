// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
//
// This program is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later
// version. See the LICENSE file at the root of this repository.

#import "PVTile.h"
#import "PVComposer.h"
#import "PVStyle.h"
#import "PVLogo.h"
#import "PVExtras.h"
#import "PVBookUI.h"
#import "PVLock.h"
#import "PVInk.h"
#include <math.h>
#import "PVBook.h"
#import "PVAutoReply.h"
#import "PVCallUI.h"
#import "PVShare.h"
#import "PVVoice.h"
#import "PVOriginal.h"
#import "PVMenu.h"
#import "PVBizPlus.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import "PVLog.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

UIColor *PVBizOrange(void) { return [UIColor colorWithRed:1.0 green:0.42 blue:0.07 alpha:1]; }

void PVApplyGlass(UIView *view, CGFloat radius, UIColor *tint) {
    // iOS 26: a button gets the system's own Liquid Glass button style, which
    // UIKit draws itself (3.0-3.1 put a UIGlassEffect view clipped by a corner
    // radius inside the button, and Zalo showed that as a black disc).
    // Older iOS, or anything that is not a button: a solid rounded fill.
    if (!view) return;
    if ([view isKindOfClass:UIButton.class] && tint) {
        UIButtonConfiguration *glass = nil;
        for (NSString *name in @[ @"prominentGlassButtonConfiguration", @"prominentGlassConfiguration" ]) {
            SEL sel = NSSelectorFromString(name);
            if ([UIButtonConfiguration respondsToSelector:sel]) {
                glass = ((UIButtonConfiguration *(*)(id, SEL))objc_msgSend)(UIButtonConfiguration.class, sel);
                break;
            }
        }
        static dispatch_once_t told;
        dispatch_once(&told, ^{ PVLog(@"ui: glass=%@", glass ? @"system" : @"solid"); });
        if (glass) {
            UIButton *b = (UIButton *)view;
            glass.baseBackgroundColor = tint;
            glass.baseForegroundColor = UIColor.whiteColor;
            glass.image = [b imageForState:UIControlStateNormal];
            glass.contentInsets = NSDirectionalEdgeInsetsZero;
            glass.cornerStyle = radius * 2 >= MIN(b.bounds.size.width, b.bounds.size.height) && b.bounds.size.width > 0
                ? UIButtonConfigurationCornerStyleCapsule : UIButtonConfigurationCornerStyleFixed;
            glass.background.cornerRadius = radius;
            b.backgroundColor = UIColor.clearColor;
            b.layer.cornerRadius = 0;
            b.layer.shadowOpacity = 0;   // glass brings its own depth
            b.configuration = glass;
            return;
        }
    }
    view.backgroundColor = tint ? [tint colorWithAlphaComponent:0.9] : UIColor.clearColor;
    view.layer.cornerRadius = radius;
    view.layer.cornerCurve = kCACornerCurveContinuous;
}

UIViewController *PVBizTop(void) {
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class] && s.activationState == UISceneActivationStateForegroundActive) scene = (UIWindowScene *)s;
    UIWindow *key = nil;
    for (UIWindow *w in scene.windows) if (w.isKeyWindow) key = w;
    if (!key) key = scene.windows.firstObject;
    UIViewController *vc = key.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    return vc;
}

static NSString *PVDate(double t, BOOL withTime) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = withTime ? @"HH:mm · EEEE dd/MM/yyyy" : @"dd/MM/yyyy";
    f.locale = [NSLocale localeWithLocaleIdentifier:@"vi_VN"];
    return [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:t]];
}

static UITableViewCell *PVCell(void) {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.textLabel.font = [UIFont systemFontOfSize:18 weight:UIFontWeightSemibold];
    c.textLabel.numberOfLines = 0;
    c.detailTextLabel.font = [UIFont systemFontOfSize:15];
    c.detailTextLabel.numberOfLines = 0;
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    c.imageView.tintColor = PVBizOrange();
    return c;
}

static void PVSetIcon(UITableViewCell *c, NSString *symbol) {
    c.imageView.image = [symbol hasPrefix:@"trash"] ? PVTileRed(symbol) : PVTile(symbol);
}

static void PVAction(UITableViewCell *c, NSString *text, NSString *symbol) {
    c.textLabel.text = text;
    c.textLabel.textColor = PVBizOrange();
    PVSetIcon(c, symbol);
}

static void PVAsk(UIViewController *on, NSString *title, NSString *message, NSString *value, NSString *placeholder,
                  UIKeyboardType kb, void (^done)(NSString *text)) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.text = value; f.placeholder = placeholder; f.keyboardType = kb;
        f.font = [UIFont systemFontOfSize:18];
        f.clearButtonMode = UITextFieldViewModeWhileEditing;
        f.autocapitalizationType = UITextAutocapitalizationTypeSentences;
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        done([a.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]);
    }]];
    [on presentViewController:a animated:YES completion:nil];
}

static void PVConfirm(UIViewController *on, NSString *title, NSString *button, void (^yes)(void)) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:button style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { yes(); }]];
    [on presentViewController:a animated:YES completion:nil];
}

// "350000", "350.000", "350k", "1.2tr", "1,5 triệu", "350.000đ" → đồng.
// Anything else (a minus sign, letters in the middle, two units, more than
// 1 000 tỷ) is rejected: returns NAN and the caller keeps the old value.
double PVParseMoney(NSString *s) {
    NSString *f = [[PVBookFold(s) stringByReplacingOccurrencesOfString:@" " withString:@""] lowercaseString];
    if (!f.length || [f containsString:@"-"]) return NAN;
    for (NSString *cur in @[ @"vnd", @"dong", @"đ", @"d" ]) if ([f hasSuffix:cur]) { f = [f substringToIndex:f.length - cur.length]; break; }
    double mult = 1;
    for (NSArray *u in @[ @[ @"trieu", @1000000 ], @[ @"tr", @1000000 ], @[ @"m", @1000000 ], @[ @"nghin", @1000 ], @[ @"ngan", @1000 ], @[ @"k", @1000 ] ])
        if ([f hasSuffix:u[0]]) { mult = [u[1] doubleValue]; f = [f substringToIndex:f.length - [u[0] length]]; break; }
    NSRegularExpression *re = mult > 1
        ? [NSRegularExpression regularExpressionWithPattern:@"^[0-9]{1,9}([.,][0-9]{1,3})?$" options:0 error:nil]       // 1.2tr, 350k
        : [NSRegularExpression regularExpressionWithPattern:@"^[0-9]{1,3}([.,]?[0-9]{3})*$" options:0 error:nil];       // 350000, 350.000
    if (![re firstMatchInString:f options:0 range:NSMakeRange(0, f.length)]) return NAN;
    double v = mult > 1 ? [[f stringByReplacingOccurrencesOfString:@"," withString:@"."] doubleValue]
                        : [[[f stringByReplacingOccurrencesOfString:@"." withString:@""] stringByReplacingOccurrencesOfString:@"," withString:@""] doubleValue];
    v = round(v * mult);
    return (isfinite(v) && v >= 0 && v <= 1e12) ? v : NAN;
}

#pragma mark - Text editor

@implementation PVTextEditController { UITextView *_tv; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    _tv = [UITextView new];
    _tv.font = [UIFont systemFontOfSize:19];
    _tv.text = self.text;
    _tv.layer.cornerRadius = 12;
    _tv.textContainerInset = UIEdgeInsetsMake(12, 10, 12, 10);
    _tv.translatesAutoresizingMaskIntoConstraints = NO;
    UILabel *hint = [UILabel new];
    hint.text = self.hint; hint.numberOfLines = 0;
    hint.font = [UIFont systemFontOfSize:15]; hint.textColor = UIColor.secondaryLabelColor;
    hint.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_tv]; [self.view addSubview:hint];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_tv.topAnchor constraintEqualToAnchor:g.topAnchor constant:16],
        [_tv.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:16],
        [_tv.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-16],
        [_tv.heightAnchor constraintEqualToConstant:220],
        [hint.topAnchor constraintEqualToAnchor:_tv.bottomAnchor constant:10],
        [hint.leadingAnchor constraintEqualToAnchor:_tv.leadingAnchor constant:4],
        [hint.trailingAnchor constraintEqualToAnchor:_tv.trailingAnchor],
    ]];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(save)];
}
- (void)viewDidAppear:(BOOL)a { [super viewDidAppear:a]; [_tv becomeFirstResponder]; }
- (void)save {
    if (self.onSave) self.onSave([_tv.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]);
    [self.navigationController popViewControllerAnimated:YES];
}
@end

#pragma mark - Appointment editor

@interface PVApptEditController : UITableViewController
@property (nonatomic, strong) NSMutableDictionary *customer;
@end
@implementation PVApptEditController { UIDatePicker *_picker; UITextField *_note; }
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Thêm lịch hẹn";
    self.view.tintColor = PVBizOrange();
    _picker = [UIDatePicker new];
    _picker.datePickerMode = UIDatePickerModeDateAndTime;
    if (@available(iOS 14.0, *)) _picker.preferredDatePickerStyle = UIDatePickerStyleInline;
    _picker.locale = [NSLocale localeWithLocaleIdentifier:@"vi_VN"];
    _picker.minimumDate = NSDate.date;
    _picker.date = [NSDate dateWithTimeIntervalSinceNow:3600 * 24];
    _note = [UITextField new];
    _note.placeholder = @"Nội dung (ví dụ: giao hàng, gọi lại báo giá)";
    _note.font = [UIFont systemFontOfSize:18];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(save)];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 2; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return 1; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return s == 1 ? @"Đến giờ hẹn iPhone sẽ báo bằng thông báo của Zalo." : nil;
}
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)ip { return ip.section == 0 ? 56 : 400; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    UIView *v = ip.section == 0 ? _note : _picker;
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [c.contentView addSubview:v];
    [NSLayoutConstraint activateConstraints:@[
        [v.leadingAnchor constraintEqualToAnchor:c.contentView.leadingAnchor constant:16],
        [v.trailingAnchor constraintEqualToAnchor:c.contentView.trailingAnchor constant:-16],
        [v.topAnchor constraintEqualToAnchor:c.contentView.topAnchor constant:6],
        [v.bottomAnchor constraintEqualToAnchor:c.contentView.bottomAnchor constant:-6],
    ]];
    return c;
}
- (void)save {
    NSMutableDictionary *a = [@{ @"id": NSUUID.UUID.UUIDString, @"date": @((long long)_picker.date.timeIntervalSince1970),
                                 @"note": _note.text ?: @"" } mutableCopy];
    NSMutableArray *list = self.customer[@"appts"];
    if (![list isKindOfClass:NSMutableArray.class]) { list = [NSMutableArray arrayWithArray:list ?: @[]]; self.customer[@"appts"] = list; }
    [list addObject:a];
    [list sortUsingComparator:^NSComparisonResult(NSDictionary *x, NSDictionary *y) { return [x[@"date"] compare:y[@"date"]]; }];
    [PVBook.shared touch:self.customer];
    [PVBook.shared scheduleReminderFor:a customer:self.customer];
    [self.navigationController popViewControllerAnimated:YES];
}
@end

#pragma mark - Tag picker

@interface PVTagsController : UITableViewController
@property (nonatomic, strong) NSMutableDictionary *customer;
@end
@implementation PVTagsController { NSArray *_tags; }
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Nhãn khách";
    self.view.tintColor = PVBizOrange();
    _tags = PVBook.shared.allTags;
}
- (NSMutableArray *)mine {
    NSMutableArray *m = self.customer[@"tags"];
    if (![m isKindOfClass:NSMutableArray.class]) { m = [NSMutableArray arrayWithArray:m ?: @[]]; self.customer[@"tags"] = m; }
    return m;
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _tags.count + 1; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s { return @"Chạm để gắn hoặc bỏ nhãn. Lọc khách theo nhãn ở màn Sổ khách."; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = PVCell();
    if (ip.row == (NSInteger)_tags.count) { PVAction(c, @"Tạo nhãn mới", @"plus.circle.fill"); return c; }
    NSString *tag = _tags[ip.row];
    c.textLabel.text = tag;
    BOOL on = [self.mine containsObject:tag];
    PVSetIcon(c, on ? @"checkmark.circle.fill" : @"circle");
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.row == (NSInteger)_tags.count) {
        PVAsk(self, @"Nhãn mới", nil, nil, @"Ví dụ: Khách sỉ", UIKeyboardTypeDefault, ^(NSString *s) {
            if (!s.length) return;
            if (![self.mine containsObject:s]) [self.mine addObject:s];
            [PVBook.shared touch:self.customer];
            self->_tags = PVBook.shared.allTags;
            [self.tableView reloadData];
        });
        return;
    }
    NSString *tag = _tags[ip.row];
    if ([self.mine containsObject:tag]) [self.mine removeObject:tag]; else [self.mine addObject:tag];
    [PVBook.shared touch:self.customer];
    [t reloadRowsAtIndexPaths:@[ ip ] withRowAnimation:UITableViewRowAnimationNone];
}
@end

#pragma mark - Templates

@interface PVTemplatesController : UITableViewController
@property (nonatomic) BOOL picking;
@property (nonatomic, copy) NSString *name;   // for {tên}
@end
@implementation PVTemplatesController
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.picking ? @"Chọn mẫu trả lời" : @"Mẫu trả lời nhanh";
    self.view.tintColor = PVBizOrange();
    if (self.picking && self.navigationController.viewControllers.firstObject == self)
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Đóng" style:UIBarButtonItemStylePlain target:self action:@selector(close)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(add)];
}
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self.tableView reloadData]; }
- (NSMutableArray *)items { return PVBook.shared.templates; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return self.items.count; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return self.picking ? @"Chạm một mẫu để gửi nhanh cho khách đang chat hoặc sao chép. {tên} được thay bằng tên khách."
                        : @"Viết {tên} để tự điền tên khách. Vuốt sang trái để xoá. Dùng mẫu bằng nút Zalỏ trong khung chat.";
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = PVCell();
    NSDictionary *m = self.items[ip.row];
    c.textLabel.text = m[@"title"];
    c.detailTextLabel.text = self.picking ? [PVBook.shared fill:m[@"text"] name:self.name] : m[@"text"];
    PVSetIcon(c, @"text.bubble.fill");
    c.accessoryType = self.picking ? UITableViewCellAccessoryNone : UITableViewCellAccessoryDisclosureIndicator;
    return c;
}
- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip { return !self.picking; }
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
    [self.items removeObjectAtIndex:ip.row];
    [PVBook.shared save];
    [t deleteRowsAtIndexPaths:@[ ip ] withRowAnimation:UITableViewRowAnimationAutomatic];
}
- (void)add { [self editAt:-1]; }
- (void)editAt:(NSInteger)i {
    NSMutableDictionary *m = i >= 0 ? self.items[i] : [@{ @"title": @"", @"text": @"" } mutableCopy];
    PVAsk(self, i >= 0 ? @"Tên mẫu" : @"Mẫu mới", @"Tên ngắn để dễ tìm, ví dụ: Báo giá", m[@"title"], @"Tên mẫu", UIKeyboardTypeDefault, ^(NSString *title) {
        if (!title.length) return;
        PVTextEditController *e = [PVTextEditController new];
        e.title = title;
        e.text = m[@"text"];
        e.hint = @"Viết {tên} ở chỗ muốn điền tên khách.";
        e.onSave = ^(NSString *text) {
            if (!text.length) return;
            m[@"title"] = title; m[@"text"] = text;
            if (i < 0) [self.items addObject:m];
            [PVBook.shared save];
            [self.tableView reloadData];
        };
        [self.navigationController pushViewController:e animated:YES];
    });
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (!self.picking) { [self editAt:ip.row]; return; }
    NSString *text = [PVBook.shared fill:self.items[ip.row][@"text"] name:self.name];
    NSString *thread = PVChat.threadId;
    BOOL group = PVChat.isGroup;
    void (^copy)(NSString *) = ^(NSString *toast) {
        UIPasteboard.generalPasteboard.string = text;
        [PVBookUI toast:toast];
    };
    // Outside a chat there is nobody to send to: copy straight away.
    if (!PVChat.current || !thread.length) { copy(@"Đã sao chép"); return; }
    // In a chat: two choices only, quick send or copy.
    UIAlertController *s = [UIAlertController alertControllerWithTitle:self.items[ip.row][@"title"] message:text preferredStyle:UIAlertControllerStyleActionSheet];
    [s addAction:[UIAlertAction actionWithTitle:@"Gửi nhanh" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        BOOL ok = [PVAutoReply.shared sendText:text toThread:thread group:group];
        if (!ok) UIPasteboard.generalPasteboard.string = text;
        [self dismissViewControllerAnimated:YES completion:^{
            [PVBookUI toast:ok ? @"Đã gửi" : @"Không gửi được, đã sao chép: chạm giữ ô chat → Dán"];
        }];
    }]];
    [s addAction:[UIAlertAction actionWithTitle:@"Sao chép" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        copy(@"Đã sao chép");
    }]];
    [s addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    s.popoverPresentationController.sourceView = [t cellForRowAtIndexPath:ip];
    [self presentViewController:s animated:YES completion:nil];
}
@end

#pragma mark - Customer

@interface PVCustomerController : UITableViewController
@property (nonatomic, strong) NSMutableDictionary *customer;
@end
@implementation PVCustomerController
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.tintColor = PVBizOrange();
    if (self.navigationController.viewControllers.firstObject == self)
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Đóng" style:UIBarButtonItemStylePlain target:self action:@selector(close)];
}
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; self.title = self.customer[@"name"]; [self.tableView reloadData]; }
- (NSMutableDictionary *)c { return self.customer; }
- (NSMutableArray *)list:(NSString *)k {
    NSMutableArray *m = self.c[k];
    if (![m isKindOfClass:NSMutableArray.class]) { m = [NSMutableArray arrayWithArray:m ?: @[]]; self.c[k] = m; }
    return m;
}
- (BOOL)isCurrentChat { NSString *t = PVChat.threadId; return t.length && [self.c[@"zid"] isEqual:t]; }

enum { SInfo, STags, SNote, SOrders, SAppts, SActions, SCount };

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return SCount; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    switch (s) {
        case SInfo: return 3;
        case SOrders: return [self list:@"orders"].count + 1;
        case SAppts: return [self list:@"appts"].count + 1;
        case SActions: return [self isCurrentChat] ? 2 : 1;
        default: return 1;
    }
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return @[ @"Thông tin", @"Nhãn", @"Ghi chú", @"Đơn hàng", @"Lịch hẹn", @"" ][s];
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s != SOrders) return nil;
    double sum = 0; NSUInteger n = 0;
    for (NSDictionary *o in [self list:@"orders"]) if (![o[@"status"] isEqual:@"Huỷ"]) { sum += [o[@"amount"] doubleValue]; n++; }
    return n ? [NSString stringWithFormat:@"%lu đơn · tổng %@ (không tính đơn huỷ)", (unsigned long)n, PVMoney(sum)] : nil;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = PVCell();
    if (ip.section == SInfo) {
        if (ip.row == 0) { c.textLabel.text = self.c[@"name"]; c.detailTextLabel.text = @"Tên khách"; PVSetIcon(c, @"person.fill"); }
        else if (ip.row == 1) { NSString *p = self.c[@"phone"]; c.textLabel.text = p.length ? p : @"Thêm số điện thoại"; c.detailTextLabel.text = p.length ? @"Chạm để gọi, chép hoặc sửa" : nil; PVSetIcon(c, @"phone.fill"); }
        else {
            BOOL linked = [self.c[@"zid"] length] > 0;
            c.textLabel.text = linked ? @"Đã liên kết với hội thoại Zalo" : @"Chưa liên kết hội thoại Zalo";
            c.detailTextLabel.text = PVChat.threadId.length && !self.isCurrentChat ? @"Chạm để liên kết với chat đang mở" : nil;
            PVSetIcon(c, linked ? @"link" : @"link.badge.plus");
        }
    } else if (ip.section == STags) {
        NSArray *tags = [self list:@"tags"];
        c.textLabel.text = tags.count ? [tags componentsJoinedByString:@" · "] : @"Gắn nhãn";
        PVSetIcon(c, @"tag.fill");
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (ip.section == SNote) {
        NSString *n = self.c[@"note"];
        c.textLabel.text = n.length ? n : @"Thêm ghi chú";
        c.textLabel.font = [UIFont systemFontOfSize:17];
        PVSetIcon(c, @"note.text");
    } else if (ip.section == SOrders) {
        NSArray *o = [self list:@"orders"];
        if (ip.row == (NSInteger)o.count) { PVAction(c, @"Thêm đơn hàng", @"plus.circle.fill"); return c; }
        NSDictionary *d = o[ip.row];
        c.textLabel.text = [NSString stringWithFormat:@"%@ — %@", d[@"title"], PVMoney([d[@"amount"] doubleValue])];
        c.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@", d[@"status"], PVDate([d[@"date"] doubleValue], NO)];
        PVSetIcon(c, [d[@"status"] isEqual:@"Hoàn tất"] ? @"checkmark.seal.fill" : [d[@"status"] isEqual:@"Huỷ"] ? @"xmark.circle" : @"bag.fill");
    } else if (ip.section == SAppts) {
        NSArray *a = [self list:@"appts"];
        if (ip.row == (NSInteger)a.count) { PVAction(c, @"Thêm lịch hẹn", @"calendar.badge.plus"); return c; }
        NSDictionary *d = a[ip.row];
        c.textLabel.text = PVDate([d[@"date"] doubleValue], YES);
        c.detailTextLabel.text = [d[@"note"] length] ? d[@"note"] : nil;
        BOOL past = [d[@"date"] doubleValue] < NSDate.date.timeIntervalSince1970;
        PVSetIcon(c, past ? @"calendar" : @"bell.fill");
        if (past) c.textLabel.textColor = UIColor.secondaryLabelColor;
    } else {
        if ([self isCurrentChat] && ip.row == 0) { PVAction(c, @"Gửi mẫu trả lời cho khách này", @"text.bubble.fill"); return c; }
        c.textLabel.text = @"Xoá khách khỏi sổ";
        c.textLabel.textColor = UIColor.systemRedColor;
        c.imageView.image = PVTileRed(@"trash.fill");
        c.imageView.tintColor = UIColor.systemRedColor;
    }
    return c;
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    UITableViewCell *cell = [t cellForRowAtIndexPath:ip];
    __weak typeof(self) w = self;
    void (^saved)(void) = ^{ [PVBook.shared touch:w.customer]; w.title = w.customer[@"name"]; [w.tableView reloadData]; };
    if (ip.section == SInfo && ip.row == 0) {
        PVAsk(self, @"Tên khách", nil, self.c[@"name"], @"Tên", UIKeyboardTypeDefault, ^(NSString *s) { if (s.length) { w.customer[@"name"] = s; saved(); } });
    } else if (ip.section == SInfo && ip.row == 1) {
        NSString *p = self.c[@"phone"];
        if (!p.length) { PVAsk(self, @"Số điện thoại", nil, nil, @"09…", UIKeyboardTypePhonePad, ^(NSString *s) { w.customer[@"phone"] = s ?: @""; saved(); }); return; }
        UIAlertController *s = [UIAlertController alertControllerWithTitle:p message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        [s addAction:[UIAlertAction actionWithTitle:@"Gọi điện" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            NSString *digits = [[p componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789+"].invertedSet] componentsJoinedByString:@""];
            NSURL *u = [NSURL URLWithString:[@"tel:" stringByAppendingString:digits]];
            if (u) [UIApplication.sharedApplication openURL:u options:@{} completionHandler:nil];
        }]];
        [s addAction:[UIAlertAction actionWithTitle:@"Chép số" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { UIPasteboard.generalPasteboard.string = p; [PVBookUI toast:@"Đã chép số"]; }]];
        [s addAction:[UIAlertAction actionWithTitle:@"Sửa số" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            PVAsk(w, @"Số điện thoại", nil, p, @"09…", UIKeyboardTypePhonePad, ^(NSString *v) { w.customer[@"phone"] = v ?: @""; saved(); });
        }]];
        [s addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        s.popoverPresentationController.sourceView = cell;
        [self presentViewController:s animated:YES completion:nil];
    } else if (ip.section == SInfo) {
        NSString *thread = PVChat.threadId;
        if (!thread.length || self.isCurrentChat) return;
        NSMutableDictionary *other = [PVBook.shared customerForZid:thread];
        if (other && other != self.c) { [PVBookUI toast:[NSString stringWithFormat:@"Chat này đã liên kết với %@", other[@"name"]]]; return; }
        self.c[@"zid"] = thread; saved();
        [PVBookUI toast:@"Đã liên kết với chat đang mở"];
    } else if (ip.section == STags) {
        PVTagsController *tc = [PVTagsController new]; tc.customer = self.c;
        [self.navigationController pushViewController:tc animated:YES];
    } else if (ip.section == SNote) {
        PVTextEditController *e = [PVTextEditController new];
        e.title = @"Ghi chú"; e.text = self.c[@"note"];
        e.hint = @"Sở thích, size, địa chỉ giao hàng, lưu ý khi tư vấn…";
        e.onSave = ^(NSString *s) { w.customer[@"note"] = s ?: @""; saved(); };
        [self.navigationController pushViewController:e animated:YES];
    } else if (ip.section == SOrders) {
        NSMutableArray *orders = [self list:@"orders"];
        if (ip.row == (NSInteger)orders.count) { [self addOrder]; return; }
        NSMutableDictionary *o = orders[ip.row];
        if (![o isKindOfClass:NSMutableDictionary.class]) { o = [o mutableCopy]; orders[ip.row] = o; }
        UIAlertController *s = [UIAlertController alertControllerWithTitle:o[@"title"] message:@"Đổi trạng thái đơn" preferredStyle:UIAlertControllerStyleActionSheet];
        for (NSString *st in PVBook.shared.orderStatuses)
            [s addAction:[UIAlertAction actionWithTitle:[st isEqual:o[@"status"]] ? [@"✓ " stringByAppendingString:st] : st style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { o[@"status"] = st; saved(); }]];
        [s addAction:[UIAlertAction actionWithTitle:@"Sửa số tiền" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            PVAsk(w, @"Số tiền", @"Ví dụ 350000, 350k hoặc 1.2tr", [NSString stringWithFormat:@"%.0f", [o[@"amount"] doubleValue]], @"Số tiền", UIKeyboardTypeDefault, ^(NSString *v) {
                double m = PVParseMoney(v);
                if (isnan(m)) { [PVBookUI toast:@"Số tiền không hợp lệ (ví dụ 350000, 350k, 1.2tr)"]; return; }
                o[@"amount"] = @(m); saved(); });
        }]];
        [s addAction:[UIAlertAction actionWithTitle:@"Xoá đơn" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
            PVConfirm(w, @"Xoá đơn hàng này?", @"Xoá", ^{ [orders removeObject:o]; saved(); });
        }]];
        [s addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
        s.popoverPresentationController.sourceView = cell;
        [self presentViewController:s animated:YES completion:nil];
    } else if (ip.section == SAppts) {
        NSMutableArray *appts = [self list:@"appts"];
        if (ip.row == (NSInteger)appts.count) {
            PVApptEditController *e = [PVApptEditController new]; e.customer = self.c;
            [self.navigationController pushViewController:e animated:YES];
            return;
        }
        NSDictionary *a = appts[ip.row];
        PVConfirm(self, @"Xoá lịch hẹn này?", @"Xoá", ^{ [PVBook.shared cancelReminderFor:a]; [appts removeObject:a]; saved(); });
    } else {
        if ([self isCurrentChat] && ip.row == 0) {
            PVTemplatesController *tc = [PVTemplatesController new];
            tc.picking = YES; tc.name = self.c[@"name"];
            [self.navigationController pushViewController:tc animated:YES];
            return;
        }
        PVConfirm(self, [NSString stringWithFormat:@"Xoá %@ cùng đơn hàng và lịch hẹn?", self.c[@"name"]], @"Xoá khách", ^{
            [PVBook.shared removeCustomer:w.customer];
            if (w.navigationController.viewControllers.firstObject == w) [w dismissViewControllerAnimated:YES completion:nil];
            else [w.navigationController popViewControllerAnimated:YES];
        });
    }
}

- (void)addOrder {
    __weak typeof(self) w = self;
    PVAsk(self, @"Đơn hàng mới", @"Tên hàng hoặc nội dung đơn", nil, @"Ví dụ: 2 áo size M", UIKeyboardTypeDefault, ^(NSString *title) {
        if (!title.length) return;
        PVAsk(w, @"Số tiền", @"Ví dụ 350000, 350k hoặc 1.2tr", nil, @"Số tiền", UIKeyboardTypeDefault, ^(NSString *money) {
            double amount = money.length ? PVParseMoney(money) : 0;
            if (isnan(amount)) { [PVBookUI toast:@"Số tiền không hợp lệ (ví dụ 350000, 350k, 1.2tr). Đơn chưa được tạo."]; return; }
            NSMutableDictionary *o = [@{ @"id": NSUUID.UUID.UUIDString, @"title": title, @"amount": @(amount),
                                         @"status": @"Mới", @"date": @((long long)NSDate.date.timeIntervalSince1970) } mutableCopy];
            [[w list:@"orders"] insertObject:o atIndex:0];
            NSMutableArray *tags = [w list:@"tags"];
            [tags removeObject:@"Khách mới"];
            if (![tags containsObject:@"Đã chốt đơn"]) [tags addObject:@"Đã chốt đơn"];
            [PVBook.shared touch:w.customer];
            [w.tableView reloadData];
        });
    });
}
@end

#pragma mark - Customer list

@interface PVCustomersController : UITableViewController <UISearchResultsUpdating, UIDocumentPickerDelegate>
@end
@implementation PVCustomersController { NSArray *_shown; NSString *_tag; UISearchController *_search; }
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Sổ khách";
    self.view.tintColor = PVBizOrange();
    _search = [[UISearchController alloc] initWithSearchResultsController:nil];
    _search.searchResultsUpdater = self;
    _search.obscuresBackgroundDuringPresentation = NO;
    _search.searchBar.placeholder = @"Tìm tên, số điện thoại, ghi chú";
    self.navigationItem.searchController = _search;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(add)];
    UIBarButtonItem *more = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis.circle"] style:UIBarButtonItemStylePlain target:self action:@selector(more:)];
    self.navigationItem.rightBarButtonItems = @[ add, more ];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refilter) name:PVBookDidChange object:nil];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self refilter]; }
- (void)updateSearchResultsForSearchController:(UISearchController *)s { [self refilter]; }
- (void)refilter {
    NSString *q = PVBookFold(_search.searchBar.text);
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *c in PVBook.shared.customers) {
        if (_tag && ![c[@"tags"] containsObject:_tag]) continue;
        if (q.length) {
            NSString *hay = PVBookFold([NSString stringWithFormat:@"%@ %@ %@ %@", c[@"name"], c[@"phone"], c[@"note"], [c[@"tags"] componentsJoinedByString:@" "]]);
            if (![hay containsString:q]) continue;
        }
        [out addObject:c];
    }
    _shown = out;
    [self.tableView reloadData];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 2; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 0 ? 1 : MAX(1, (NSInteger)_shown.count); }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return s == 1 ? [NSString stringWithFormat:@"%lu khách", (unsigned long)_shown.count] : nil;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = PVCell();
    if (ip.section == 0) {
        c.textLabel.text = _tag ? [@"Nhãn: " stringByAppendingString:_tag] : @"Lọc theo nhãn";
        c.detailTextLabel.text = _tag ? @"Chạm để đổi hoặc bỏ lọc" : nil;
        PVSetIcon(c, @"line.3.horizontal.decrease.circle.fill");
        return c;
    }
    if (_shown.count == 0) {
        c.textLabel.text = PVBook.shared.customers.count ? @"Không có khách khớp" : @"Chưa có khách";
        c.detailTextLabel.text = @"Mở một cuộc trò chuyện, bấm nút Zalỏ rồi chọn \"Lưu vào Sổ khách\". Hoặc bấm + ở trên.";
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    NSDictionary *k = _shown[ip.row];
    c.textLabel.text = k[@"name"];
    NSMutableArray *bits = [NSMutableArray array];
    if ([k[@"phone"] length]) [bits addObject:k[@"phone"]];
    if ([k[@"tags"] count]) [bits addObject:[k[@"tags"] componentsJoinedByString:@", "]];
    NSArray *orders = k[@"orders"];
    if (orders.count) [bits addObject:[NSString stringWithFormat:@"%lu đơn", (unsigned long)orders.count]];
    c.detailTextLabel.text = [bits componentsJoinedByString:@" · "];
    PVSetIcon(c, [k[@"tags"] containsObject:@"VIP"] ? @"star.circle.fill" : @"person.crop.circle.fill");
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0) { [self pickTag:[t cellForRowAtIndexPath:ip]]; return; }
    if (_shown.count == 0) return;
    [self.navigationController pushViewController:[PVBookUI controllerForCustomer:_shown[ip.row]] animated:YES];
}
- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip { return ip.section == 1 && _shown.count > 0; }
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
    NSMutableDictionary *k = _shown[ip.row];
    PVConfirm(self, [NSString stringWithFormat:@"Xoá %@ khỏi sổ?", k[@"name"]], @"Xoá", ^{ [PVBook.shared removeCustomer:k]; });
}
- (void)pickTag:(UIView *)src {
    UIAlertController *s = [UIAlertController alertControllerWithTitle:@"Lọc theo nhãn" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [s addAction:[UIAlertAction actionWithTitle:@"Tất cả khách" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { self->_tag = nil; [self refilter]; }]];
    for (NSString *tag in PVBook.shared.allTags)
        [s addAction:[UIAlertAction actionWithTitle:tag style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { self->_tag = tag; [self refilter]; }]];
    [s addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    s.popoverPresentationController.sourceView = src;
    [self presentViewController:s animated:YES completion:nil];
}
- (void)add {
    PVAsk(self, @"Khách mới", nil, PVChat.current && ![PVBook.shared customerForZid:PVChat.threadId] ? PVChat.displayName : nil, @"Tên khách", UIKeyboardTypeDefault, ^(NSString *name) {
        if (!name.length) return;
        NSString *zid = [name isEqual:PVChat.displayName] && ![PVBook.shared customerForZid:PVChat.threadId] ? PVChat.threadId : nil;
        NSMutableDictionary *c = [PVBook.shared newCustomerNamed:name zid:zid];
        [self.navigationController pushViewController:[PVBookUI controllerForCustomer:c] animated:YES];
    });
}
- (void)more:(UIBarButtonItem *)b {
    UIAlertController *s = [UIAlertController alertControllerWithTitle:@"Sao lưu Sổ khách" message:@"Tệp JSON gồm khách, đơn hàng, lịch hẹn và mẫu trả lời." preferredStyle:UIAlertControllerStyleActionSheet];
    [s addAction:[UIAlertAction actionWithTitle:@"Xuất bản sao lưu" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        PVShareFile(self,PVBook.shared.exportFile);
    }]];
    [s addAction:[UIAlertAction actionWithTitle:@"Nhập từ tệp (gộp thêm)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[ UTTypeJSON, UTTypeData ]];
        p.delegate = self;
        [self presentViewController:p animated:YES completion:nil];
    }]];
    [s addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    s.popoverPresentationController.barButtonItem = b;
    [self presentViewController:s animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)p didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSString *err = urls.firstObject ? [PVBook.shared importFromURL:urls.firstObject] : @"Không đọc được tệp.";
    [PVBookUI toast:err ?: @"Đã nhập xong"];
}
@end

#pragma mark - Appointments

@interface PVApptsController : UITableViewController
@end
@implementation PVApptsController { NSArray *_items; }
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Lịch hẹn sắp tới"; self.view.tintColor = PVBizOrange(); }
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; _items = PVBook.shared.upcomingAppointments; [self.tableView reloadData]; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return MAX(1, (NSInteger)_items.count); }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s { return @"Thêm lịch hẹn trong hồ sơ từng khách."; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = PVCell();
    if (!_items.count) { c.textLabel.text = @"Không có lịch hẹn"; c.selectionStyle = UITableViewCellSelectionStyleNone; return c; }
    NSDictionary *e = _items[ip.row];
    c.textLabel.text = [NSString stringWithFormat:@"%@ — %@", e[@"customer"][@"name"], PVDate([e[@"appt"][@"date"] doubleValue], YES)];
    c.detailTextLabel.text = [e[@"appt"][@"note"] length] ? e[@"appt"][@"note"] : nil;
    PVSetIcon(c, @"bell.fill");
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (!_items.count) return;
    [self.navigationController pushViewController:[PVBookUI controllerForCustomer:_items[ip.row][@"customer"]] animated:YES];
}
@end

#pragma mark - Floating button

@interface PVFloatButton : UIButton
- (void)comeForward;
@end
@implementation PVFloatButton { CGPoint _start; CGPoint _center; BOOL _dragging; NSTimer *_look; __weak UIView *_bar; double _searched; }
- (instancetype)init {
    self = [super initWithFrame:CGRectMake(0, 0, 40, 40)];
    self.layer.cornerRadius = 20;
    self.layer.shadowPath = [UIBezierPath bezierPathWithOvalInRect:self.bounds].CGPath;
    self.layer.shadowColor = UIColor.blackColor.CGColor;
    self.layer.shadowOpacity = 0.2; self.layer.shadowRadius = 4; self.layer.shadowOffset = CGSizeMake(0, 2);
    [self setImage:[UIImage systemImageNamed:@"briefcase.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
    self.tintColor = UIColor.whiteColor;
    PVApplyGlass(self, 20, PVBizOrange());
    self.accessibilityLabel = @"Zalỏ Business bán hàng";
    [self addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pan:)]];
    [self addTarget:self action:@selector(tapped) forControlEvents:UIControlEventTouchUpInside];
    return self;
}
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return [super pointInside:point withEvent:event] && !PVComposerOverlaps(self);
}
// Its own place, or just above the message field when that is in the way: the keyboard,
// the "•••" board and an answered message push the field up under it.
- (void)placeIfNeeded {
    UIView *sv = self.superview;
    if (_dragging || !sv) return;
    CGPoint to = [self spot];
    if (fabs(to.x - self.center.x) < .5 && fabs(to.y - self.center.y) < .5) return;
    static int told;
    if (told++ < 12) PVLog(@"ui: briefcase x=%d y=%d bar=%d of=%d", (int)to.x, (int)to.y, (int)MIN(9999, [self barTop]), (int)sv.bounds.size.height);
    if (!self.window || UIAccessibilityIsReduceMotionEnabled()) { self.center = to; return; }
    [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionAllowUserInteraction|UIViewAnimationOptionCurveEaseOut
        animations:^{ self.center = to; } completion:nil];
}
- (void)place { if (self.superview) self.center = [self spot]; }
// The boards under the message field ("•••", the recorder, stickers) lift it without a word to
// anybody, and the keyboard sometimes does. So the button looks for itself while it is shown.
- (void)didMoveToWindow {
    [super didMoveToWindow];
    [_look invalidate]; _look = nil;
    if (!self.window) return;
    __weak typeof(self) weak = self;
    _look = [NSTimer timerWithTimeInterval:.15 repeats:YES block:^(NSTimer *t) { if (weak) { [weak placeIfNeeded]; [weak comeForward]; } else [t invalidate]; }];
    _look.tolerance = .05;
    [NSRunLoop.mainRunLoop addTimer:_look forMode:NSRunLoopCommonModes];
}
// Only when something really lies over it: two views that both want to be in front never rest.
- (void)comeForward {
    UIView *sv = self.superview;
    NSUInteger mine = [sv.subviews indexOfObjectIdenticalTo:self];
    if (!sv || mine == NSNotFound) return;
    for (NSUInteger i = mine + 1; i < sv.subviews.count; i++) {
        UIView *over = sv.subviews[i];
        if (over.hidden || over.alpha < .05 || !CGRectContainsPoint(over.frame, self.center) || [NSStringFromClass(over.class) hasPrefix:@"PV"]) continue;
        if (PVInkMay(self)) [sv bringSubviewToFront:self];
        return;
    }
}
static UIView *barIn(UIView *v, int depth, int *left) {
    for (UIView *sub in v.subviews) {
        if (--*left < 0) return nil;
        if ([NSStringFromClass(sub.class) hasSuffix:@"KBChatbarView"] && !sub.hidden) return sub;
        if (sub.hidden || depth <= 0 || [sub isKindOfClass:UITableView.class] || [sub isKindOfClass:UICollectionView.class]) continue;
        UIView *found = barIn(sub,depth-1,left);
        if (found) return found;
    }
    return nil;
}
// Where Zalo's whole bar begins, measured on the bar itself.
- (CGFloat)barTop {
    if (!_bar.window || _bar.window != self.window) {
        double now = CACurrentMediaTime();
        if (now - _searched < 1) return CGFLOAT_MAX;
        _searched = now;
        int left = 500;
        _bar = barIn(self.window, 14, &left);
    }
    if (!_bar || _bar.hidden || _bar.alpha < .05 || _bar.bounds.size.height < 20) return CGFLOAT_MAX;
    CGFloat top = CGRectGetMinY([_bar convertRect:_bar.bounds toView:self.superview]);
    return top > 100 ? top : CGFLOAT_MAX;
}
- (CGPoint)spot {
    UIView *sv = self.superview;
    NSString *saved = [NSUserDefaults.standardUserDefaults stringForKey:@"pvbiz.floatpos"];
    CGPoint p = saved ? CGPointFromString(saved) : CGPointMake(1, 0.62);   // fractions of the screen
    CGRect safe = UIEdgeInsetsInsetRect(sv.bounds, sv.safeAreaInsets);
    CGFloat y = CGRectGetMinY(safe) + 28 + (CGRectGetHeight(safe) - 56) * p.y;
    CGFloat top = MIN(PVComposerTop(self), [self barTop]);
    if (top < CGFLOAT_MAX) y = MAX(CGRectGetMinY(safe) + 80, MIN(y, top - 20 - 10));
    return CGPointMake(CGRectGetMinX(safe) + 28 + (CGRectGetWidth(safe) - 56) * p.x, y);
}
- (void)pan:(UIPanGestureRecognizer *)g {
    UIView *sv = self.superview;
    if (g.state == UIGestureRecognizerStateBegan) { _start = [g locationInView:sv]; _center = self.center; _dragging = YES; }
    CGPoint now = [g locationInView:sv];
    self.center = CGPointMake(_center.x + now.x - _start.x, _center.y + now.y - _start.y);
    if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
        CGRect safe = UIEdgeInsetsInsetRect(sv.bounds, sv.safeAreaInsets);
        double fx = self.center.x < CGRectGetMidX(safe) ? 0 : 1;   // snap to the nearest side
        double fy = MIN(1, MAX(0, (self.center.y - CGRectGetMinY(safe) - 28) / MAX(1, CGRectGetHeight(safe) - 56)));
        [NSUserDefaults.standardUserDefaults setObject:NSStringFromCGPoint(CGPointMake(fx, fy)) forKey:@"pvbiz.floatpos"];
        _dragging = NO;
        if (UIAccessibilityIsReduceMotionEnabled()) { [self place]; return; }
        [UIView animateWithDuration:0.28 delay:0 usingSpringWithDamping:0.9 initialSpringVelocity:0
            options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionAllowUserInteraction
            animations:^{ [self place]; } completion:nil];
    }
}
- (void)tapped {
    NSString *thread = PVChat.threadId;
    NSMutableDictionary *cust = [PVBook.shared customerForZid:thread];
    NSString *name = cust[@"name"] ?: PVChat.displayName;
    NSMutableArray<PVMenuItem *> *items = [NSMutableArray array];
    UIViewController *chat = PVChat.current;
    __weak UIViewController *open = chat;
    if (chat)
        [items addObject:[PVMenuItem row:@"Gửi ảnh gốc" symbol:@"photo.on.rectangle.angled" tone:PVToneBlue value:@"dạng tệp" tap:^(UIView *from) { if (open) [PVOriginal offerFrom:open]; }]];
    if (chat)
        [items addObject:[PVMenuItem toggle:@"Ép gửi ảnh gốc" symbol:@"photo.stack.fill" tone:PVToneBlue detail:@"Gửi thành ảnh, giữ đủ độ phân giải"
            isOn:^BOOL { return PVOriginal.fullPhotos; } flip:^(BOOL on) { PVOriginal.fullPhotos = on; }]];
    [items addObject:[PVMenuItem row:@"Mẫu trả lời" symbol:@"text.bubble.fill" tone:PVToneBlue value:nil tap:^(UIView *from) {
        PVTemplatesController *tc = [PVTemplatesController new];
        tc.picking = YES; tc.name = name;
        [PVBizTop() presentViewController:[[UINavigationController alloc] initWithRootViewController:tc] animated:YES completion:nil];
    }]];
    if (thread.length)
        [items addObject:[PVMenuItem row:@"Gửi sản phẩm" symbol:@"shippingbox.fill" tone:PVToneTeal value:nil tap:^(UIView *from) {
            [PVBizTop() presentViewController:[[UINavigationController alloc] initWithRootViewController:[PVBizPlus catalogControllerPicking:YES]] animated:YES completion:nil];
        }]];
    if (thread.length && !PVChat.isGroup)
        [items addObject:[PVMenuItem row:cust ? @"Hồ sơ khách" : @"Lưu khách" symbol:cust ? @"person.text.rectangle.fill" : @"person.badge.plus" tone:PVToneOrange value:nil tap:^(UIView *from) {
            [PVBizTop() presentViewController:[[UINavigationController alloc] initWithRootViewController:[PVBookUI controllerForCurrentChat]] animated:YES completion:nil];
        }]];
    PVMenuItem *lock = PVLockItem();
    if (lock) [items addObject:lock];
    [items addObject:[PVMenuItem row:@"Sổ khách" symbol:@"person.2.fill" tone:PVToneGreen value:nil tap:^(UIView *from) {
        UIViewController *list = [PVBookUI customersController];
        list.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Đóng" style:UIBarButtonItemStylePlain target:list action:@selector(pvClose)];
        [PVBizTop() presentViewController:[[UINavigationController alloc] initWithRootViewController:list] animated:YES completion:nil];
    }]];
    NSString *tags = [cust[@"tags"] componentsJoinedByString:@" · "];
    PVMenuPresent(PVBizTop(), name ?: @"Zalỏ Business", @[ [PVMenuSection title:tags.length ? tags : nil style:PVMenuShortcuts items:items footer:nil] ]);
}
@end

@implementation UIViewController (PVClose)
- (void)pvClose { [self dismissViewControllerAnimated:YES completion:nil]; }
@end

#pragma mark - Toast + factory

@implementation PVBookUI
+ (UIViewController *)customersController { return [PVCustomersController new]; }
+ (UIViewController *)templatesControllerPicking:(BOOL)pick {
    PVTemplatesController *t = [PVTemplatesController new];
    t.picking = pick; t.name = [PVBook.shared customerForZid:PVChat.threadId][@"name"] ?: PVChat.displayName;
    return t;
}
+ (UIViewController *)appointmentsController { return [PVApptsController new]; }
+ (UIViewController *)controllerForCustomer:(NSMutableDictionary *)c { PVCustomerController *v = [PVCustomerController new]; v.customer = c; return v; }
+ (UIViewController *)controllerForCurrentChat {
    NSString *thread = PVChat.threadId;
    NSMutableDictionary *c = [PVBook.shared customerForZid:thread];
    if (!c) c = [PVBook.shared newCustomerNamed:PVChat.displayName zid:thread];
    return [self controllerForCustomer:c];
}

static char kFloatKey;
static UIView *PVFloatHost(UIViewController *chat) {
    UIView *host = chat.view;
    if ([host isKindOfClass:UIScrollView.class]) host = chat.navigationController.view ?: host.superview;
    return host;
}
+ (void)attachFloatButtonTo:(UIViewController *)chat {
    PVFloatButton *b = objc_getAssociatedObject(chat, &kFloatKey);
    BOOL want = [NSUserDefaults.standardUserDefaults boolForKey:PVBizKeyFloatButton];
    if (!want) { [b removeFromSuperview]; return; }
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (NSNotificationName name in @[ UIKeyboardWillChangeFrameNotification, UIKeyboardDidChangeFrameNotification, UIKeyboardDidShowNotification, UIKeyboardWillHideNotification, UITextViewTextDidBeginEditingNotification ])
            [NSNotificationCenter.defaultCenter addObserver:PVBookUI.class selector:@selector(keyboardMoved:) name:name object:nil];
    });
    if (!b) { b = [PVFloatButton new]; objc_setAssociatedObject(chat, &kFloatKey, b, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    UIView *host = PVFloatHost(chat);
    if (!host) return;
    if (b.superview != host) { [host addSubview:b]; [b place]; }
    else [b placeIfNeeded];
    [b comeForward];
}
// The message field moved. Several parts of it report in one go; answer once.
+ (void)floatButtonMakeRoom {
    static BOOL waiting;
    UIViewController *chat = PVChat.current;
    if (waiting || !chat) return;
    waiting = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        waiting = NO;
        PVFloatButton *b = PVChat.current ? objc_getAssociatedObject(PVChat.current, &kFloatKey) : nil;
        if (b.window) [b placeIfNeeded];
    });
}
// The keyboard can carry the message field along without Zalo setting its place again, and
// then nothing told the button to get out of the way. Asked at the start, and while it moves.
+ (void)keyboardMoved:(NSNotification *)note {
    if (!PVChat.current) return;
    [self floatButtonMakeRoom];
    for (NSNumber *wait in @[ @.08, @.2, @.35, @.6 ])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [PVBookUI floatButtonMakeRoom]; });
}
+ (void)detachFloatButtonFrom:(UIViewController *)chat {
    PVFloatButton *b = objc_getAssociatedObject(chat, &kFloatKey);
    if (b.superview && b.superview != chat.view) [b removeFromSuperview];
}

static char kCardKey;
+ (void)addSettingsCardTo:(UIViewController *)vc {
    UITableView *tv = nil;
    @try { id v = [vc valueForKey:@"tableView"]; if ([v isKindOfClass:UITableView.class]) tv = v; } @catch (NSException *e) {}
    if (!tv) for (UIView *s in vc.view.subviews) if ([s isKindOfClass:UITableView.class]) { tv = (UITableView *)s; break; }
    UIView *card = objc_getAssociatedObject(vc, &kCardKey);
    [PVBook shared];
    if (![NSUserDefaults.standardUserDefaults boolForKey:PVBizKeyQuickButton]) {
        if (card && tv && [card isDescendantOfView:tv]) {
            UIView *header = tv.tableHeaderView;
            UIView *old = nil;
            if (header != card) for (UIView *s in header.subviews) if (s != card) old = s;
            [card removeFromSuperview];
            if (old) { old.frame = CGRectMake(0, 0, tv.bounds.size.width, old.frame.size.height); [old removeFromSuperview]; }
            tv.tableHeaderView = old;
        }
        return;
    }
    if (card && (tv ? [card isDescendantOfView:tv] : vc.navigationItem.rightBarButtonItem != nil)) return;
    if (!card) {
        card = [[UIView alloc] initWithFrame:CGRectMake(0, 0, vc.view.bounds.size.width, 52)];
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.layer.cornerRadius = 12;
        PVApplyGlass(b, 12, PVBizOrange());
        b.translatesAutoresizingMaskIntoConstraints = NO;
        [b addTarget:PVBookUI.class action:@selector(openFromCard) forControlEvents:UIControlEventTouchUpInside];
        UIView *badge = [UIView new];
        badge.backgroundColor = UIColor.whiteColor;
        badge.layer.cornerRadius = 9;
        badge.layer.cornerCurve = kCACornerCurveContinuous;
        UIImageView *icon = [[UIImageView alloc] initWithImage:PVLogo()];
        icon.contentMode = UIViewContentModeScaleAspectFit;
        icon.translatesAutoresizingMaskIntoConstraints = NO;
        [badge addSubview:icon];
        UILabel *title = [UILabel new];
        title.text = @"Zalỏ Business · © iOSVN";
        title.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        title.textColor = UIColor.whiteColor;
        UIImageView *chev = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right"]];
        chev.tintColor = UIColor.whiteColor;
        for (UIView *v in @[ badge, title, chev ]) { v.translatesAutoresizingMaskIntoConstraints = NO; v.userInteractionEnabled = NO; [b addSubview:v]; }
        [card addSubview:b];
        [NSLayoutConstraint activateConstraints:@[
            [b.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
            [b.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
            [b.topAnchor constraintEqualToAnchor:card.topAnchor constant:6],
            [b.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-4],
            [badge.leadingAnchor constraintEqualToAnchor:b.leadingAnchor constant:10],
            [badge.centerYAnchor constraintEqualToAnchor:b.centerYAnchor],
            [badge.widthAnchor constraintEqualToConstant:30],
            [badge.heightAnchor constraintEqualToConstant:30],
            [icon.centerXAnchor constraintEqualToAnchor:badge.centerXAnchor],
            [icon.centerYAnchor constraintEqualToAnchor:badge.centerYAnchor],
            [icon.widthAnchor constraintEqualToConstant:24],
            [icon.heightAnchor constraintEqualToConstant:24],
            [title.leadingAnchor constraintEqualToAnchor:badge.trailingAnchor constant:12],
            [title.centerYAnchor constraintEqualToAnchor:b.centerYAnchor],
            [title.trailingAnchor constraintLessThanOrEqualToAnchor:chev.leadingAnchor constant:-8],
            [chev.trailingAnchor constraintEqualToAnchor:b.trailingAnchor constant:-16],
            [chev.centerYAnchor constraintEqualToAnchor:b.centerYAnchor],
        ]];
        objc_setAssociatedObject(vc, &kCardKey, card, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (tv) {
        UIView *old = tv.tableHeaderView;
        if (old && old != card) {
            // keep Zalo's own header under the card
            UIView *wrap = [[UIView alloc] initWithFrame:CGRectMake(0, 0, tv.bounds.size.width, 52 + old.frame.size.height)];
            card.frame = CGRectMake(0, 0, tv.bounds.size.width, 52);
            old.frame = CGRectMake(0, 52, tv.bounds.size.width, old.frame.size.height);
            [wrap addSubview:card]; [wrap addSubview:old];
            tv.tableHeaderView = wrap;
        } else {
            card.frame = CGRectMake(0, 0, tv.bounds.size.width, 52);
            tv.tableHeaderView = card;
        }
    } else {
        vc.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithImage:PVLogo() style:UIBarButtonItemStylePlain target:PVBookUI.class action:@selector(openFromCard)];
    }
}
+ (void)openFromCard { [PVCallUI openList]; }

static char kQuickKey;
+ (void)addQuickButtonTo:(UIViewController *)vc {
    PVStyleRememberMe(vc);
    UIView *host = vc.viewIfLoaded;
    if (!host.window) return;
    [PVBook shared];   // registers defaults
    UIButton *b = objc_getAssociatedObject(vc, &kQuickKey);
    if (![NSUserDefaults.standardUserDefaults boolForKey:PVBizKeyQuickButton]) { [b removeFromSuperview]; return; }
    if (!b) {
        b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(0, 0, 34, 34);
        b.layer.cornerRadius = 17;
        b.layer.shadowPath = [UIBezierPath bezierPathWithOvalInRect:b.bounds].CGPath;
        b.layer.shadowColor = UIColor.blackColor.CGColor; b.layer.shadowOpacity = 0.18; b.layer.shadowRadius = 3; b.layer.shadowOffset = CGSizeMake(0, 1);
        b.tintColor = UIColor.whiteColor;
        [b setImage:[UIImage systemImageNamed:@"gearshape.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
        PVApplyGlass(b, 17, PVBizOrange());
        b.accessibilityLabel = @"Mở cài đặt Zalỏ Business";
        [b addTarget:PVBookUI.class action:@selector(openFromCard) forControlEvents:UIControlEventTouchUpInside];
        objc_setAssociatedObject(vc, &kQuickKey, b, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    PVXPlaceQuickButton(vc,b);
}

+ (void)toast:(NSString *)text {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(),^{ [self toast:text]; }); return; }
    UIViewController *top = PVBizTop();
    UIView *host = top.view.window ?: top.view;
    if (!host) return;
    static __weak UIView *lastToast;
    [lastToast removeFromSuperview];
    UILabel *l = [UILabel new];
    l.text = text; l.numberOfLines = 0; l.textAlignment = NSTextAlignmentCenter;
    l.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    l.textColor = UIColor.whiteColor;
    CGSize sz = [l sizeThatFits:CGSizeMake(host.bounds.size.width - 80, 200)];
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, 0, sz.width + 36, sz.height + 22)];
    box.userInteractionEnabled = NO;
    PVApplyGlass(box, 18, [UIColor colorWithWhite:0.08 alpha:1]);
    l.frame = box.bounds;
    [box addSubview:l];
    box.center = CGPointMake(CGRectGetMidX(host.bounds), host.bounds.size.height - host.safeAreaInsets.bottom - 120);
    lastToast = box;
    box.alpha = 0;
    if (!UIAccessibilityIsReduceMotionEnabled()) box.transform = CGAffineTransformMakeTranslation(0,6);
    [host addSubview:box];
    UIViewAnimationOptions opts = UIViewAnimationOptionAllowUserInteraction|UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionCurveEaseOut;
    [UIView animateWithDuration:0.18 delay:0 options:opts animations:^{
        box.alpha = 1; box.transform = CGAffineTransformIdentity;
    } completion:^(BOOL f) {
        if (f && box.superview) [UIView animateWithDuration:0.22 delay:2.2 options:opts animations:^{ box.alpha = 0; }
            completion:^(BOOL g) { [box removeFromSuperview]; }];
    }];
}
@end
