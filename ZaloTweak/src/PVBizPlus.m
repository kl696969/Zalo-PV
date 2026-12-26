// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
//
// This program is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later
// version. See the LICENSE file at the root of this repository.

#import "PVTile.h"
#import "PVBizPlus.h"
#import "PVBook.h"
#import "PVBookUI.h"
#import "PVAutoReply.h"
#import "PVLog.h"
#import <PhotosUI/PhotosUI.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <math.h>

NSString *const PVHoursKeyOn = @"pvbiz.hours.on";
NSString *const PVHoursKeyStart = @"pvbiz.hours.start";
NSString *const PVHoursKeyEnd = @"pvbiz.hours.end";
NSString *const PVHoursKeyDays = @"pvbiz.hours.days";

static NSString *const kBroadcastTag = @"pvbiz.bc.tag";
static NSString *const kBroadcastText = @"pvbiz.bc.text";
static NSString *const kBroadcastSent = @"pvbiz.bc.sent";   // {campaign, ids}
static const NSUInteger kBroadcastBatch = 30;                // like Zalo Business: 30 people per send

static NSUserDefaults *PVD(void) { return NSUserDefaults.standardUserDefaults; }

static UITableViewCell *PVBCell(UITableViewCellStyle style) {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:style reuseIdentifier:nil];
    c.textLabel.font = [UIFont systemFontOfSize:18 weight:UIFontWeightSemibold];
    c.textLabel.numberOfLines = 0;
    c.detailTextLabel.font = [UIFont systemFontOfSize:16];
    c.detailTextLabel.numberOfLines = 0;
    if (style == UITableViewCellStyleSubtitle) c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    c.imageView.tintColor = PVBizOrange();
    return c;
}

#pragma mark - Working hours

static NSString *PVClock(NSInteger minutes) { return [NSString stringWithFormat:@"%02ld:%02ld", (long)(minutes / 60) % 24, (long)minutes % 60]; }
static NSArray<NSString *> *PVDayNames(void) { return @[ @"CN", @"T2", @"T3", @"T4", @"T5", @"T6", @"T7" ]; }   // index = weekday - 1

BOOL PVBizInWorkingHours(void) {
    NSUserDefaults *d = PVD();
    if (![d boolForKey:PVHoursKeyOn]) return NO;
    NSDateComponents *now = [NSCalendar.currentCalendar components:NSCalendarUnitWeekday | NSCalendarUnitHour | NSCalendarUnitMinute fromDate:NSDate.date];
    NSInteger m = now.hour * 60 + now.minute;
    NSInteger start = [d integerForKey:PVHoursKeyStart], end = [d integerForKey:PVHoursKeyEnd];
    NSArray *days = [d arrayForKey:PVHoursKeyDays] ?: @[];
    if (start == end) return [days containsObject:@(now.weekday)];
    if (start < end) return [days containsObject:@(now.weekday)] && m >= start && m < end;
    // Overnight shift (e.g. 20:00–02:00): after midnight it still belongs to the day before.
    if (m >= start) return [days containsObject:@(now.weekday)];
    NSInteger yesterday = now.weekday == 1 ? 7 : now.weekday - 1;
    return m < end && [days containsObject:@(yesterday)];
}

NSString *PVBizHoursSummary(void) {
    NSUserDefaults *d = PVD();
    if (![d boolForKey:PVHoursKeyOn]) return @"Tắt: trả lời mọi lúc";
    NSArray *days = [[d arrayForKey:PVHoursKeyDays] ?: @[] sortedArrayUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
        NSInteger x = a.integerValue == 1 ? 8 : a.integerValue, y = b.integerValue == 1 ? 8 : b.integerValue;   // Sunday last
        return [@(x) compare:@(y)];
    }];
    NSMutableArray *names = [NSMutableArray array];
    for (NSNumber *n in days) if (n.integerValue >= 1 && n.integerValue <= 7) [names addObject:PVDayNames()[n.integerValue - 1]];
    return [NSString stringWithFormat:@"%@–%@ · %@", PVClock([d integerForKey:PVHoursKeyStart]), PVClock([d integerForKey:PVHoursKeyEnd]),
            names.count ? [names componentsJoinedByString:@" "] : @"chưa chọn ngày"];
}

@interface PVHoursController : UITableViewController
@end
@implementation PVHoursController
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Giờ làm việc"; self.view.tintColor = PVBizOrange(); }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 3; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 0 ? 1 : s == 1 ? 2 : 7; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return @[ @"", @"Giờ mở cửa", @"Ngày làm việc" ][s]; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s == 0) return @"Bật thì trong giờ làm việc Zalỏ không tự trả lời (bạn tự trả lời khách); ngoài giờ và ngày nghỉ mới gửi tin vắng mặt. Cần bật \"Tự trả lời khi vắng\".";
    if (s == 1) return @"Giờ kết thúc nhỏ hơn giờ bắt đầu là ca qua đêm, ví dụ 20:00–02:00.";
    return nil;
}
- (UIDatePicker *)pickerFor:(NSString *)key {
    UIDatePicker *p = [UIDatePicker new];
    p.datePickerMode = UIDatePickerModeTime;
    p.preferredDatePickerStyle = UIDatePickerStyleCompact;
    p.locale = [NSLocale localeWithLocaleIdentifier:@"vi_VN"];
    p.minuteInterval = 5;
    NSInteger m = [PVD() integerForKey:key];
    NSDateComponents *dc = [NSCalendar.currentCalendar components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:NSDate.date];
    dc.hour = m / 60; dc.minute = m % 60;
    p.date = [NSCalendar.currentCalendar dateFromComponents:dc] ?: NSDate.date;
    objc_setAssociatedObject(p, @selector(pickerFor:), key, OBJC_ASSOCIATION_COPY_NONATOMIC);
    [p addTarget:self action:@selector(timeChanged:) forControlEvents:UIControlEventValueChanged];
    [p sizeToFit];
    return p;
}
- (void)timeChanged:(UIDatePicker *)p {
    NSString *key = objc_getAssociatedObject(p, @selector(pickerFor:));
    NSDateComponents *dc = [NSCalendar.currentCalendar components:NSCalendarUnitHour | NSCalendarUnitMinute fromDate:p.date];
    if (key) [PVD() setInteger:dc.hour * 60 + dc.minute forKey:key];
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = PVBCell(UITableViewCellStyleDefault);
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    if (ip.section == 0) {
        c.textLabel.text = @"Chỉ tự trả lời ngoài giờ";
        c.imageView.image = PVTile(@"clock.fill");
        UISwitch *sw = [UISwitch new]; sw.onTintColor = PVBizOrange();
        sw.on = [PVD() boolForKey:PVHoursKeyOn];
        [sw addTarget:self action:@selector(toggled:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
    } else if (ip.section == 1) {
        c.textLabel.text = ip.row == 0 ? @"Bắt đầu" : @"Kết thúc";
        c.accessoryView = [self pickerFor:ip.row == 0 ? PVHoursKeyStart : PVHoursKeyEnd];
    } else {
        NSInteger weekday = ip.row == 6 ? 1 : ip.row + 2;   // T2 … T7, CN
        c.textLabel.text = @[ @"Thứ Hai", @"Thứ Ba", @"Thứ Tư", @"Thứ Năm", @"Thứ Sáu", @"Thứ Bảy", @"Chủ nhật" ][ip.row];
        c.accessoryType = [[PVD() arrayForKey:PVHoursKeyDays] containsObject:@(weekday)] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
        c.selectionStyle = UITableViewCellSelectionStyleDefault;
    }
    return c;
}
- (void)toggled:(UISwitch *)sw { [PVD() setBool:sw.on forKey:PVHoursKeyOn]; }
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section != 2) return;
    NSInteger weekday = ip.row == 6 ? 1 : ip.row + 2;
    NSMutableArray *days = [[PVD() arrayForKey:PVHoursKeyDays] ?: @[] mutableCopy];
    if ([days containsObject:@(weekday)]) [days removeObject:@(weekday)]; else [days addObject:@(weekday)];
    [PVD() setObject:days forKey:PVHoursKeyDays];
    [t reloadRowsAtIndexPaths:@[ ip ] withRowAnimation:UITableViewRowAnimationNone];
}
@end

#pragma mark - Catalogue store

/// Documents/PVBusiness/catalog.json + products/<id>.jpg
@interface PVCatalog : NSObject
+ (instancetype)shared;
@property (nonatomic, readonly) NSMutableArray<NSMutableDictionary *> *items;   // {id,name,price,desc,img,created}
- (void)save;
- (NSURL *)imageURL:(NSDictionary *)p;
- (UIImage *)thumb:(NSDictionary *)p;
- (BOOL)storeImage:(UIImage *)image for:(NSMutableDictionary *)p;
- (void)remove:(NSMutableDictionary *)p;
- (NSString *)textFor:(NSDictionary *)p;
@end

@implementation PVCatalog { NSMutableArray *_items; NSCache *_thumbs; BOOL _loadFailed; }
+ (instancetype)shared {
    static PVCatalog *c; static dispatch_once_t once;
    dispatch_once(&once, ^{ c = [PVCatalog new]; [c load]; });
    return c;
}
- (NSURL *)dir {
    NSURL *docs = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *d = [[docs URLByAppendingPathComponent:@"PVBusiness" isDirectory:YES] URLByAppendingPathComponent:@"products" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:d withIntermediateDirectories:YES attributes:nil error:nil];
    return d;
}
- (NSURL *)file { return [self.dir.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"catalog.json"]; }
- (void)load {
    _thumbs = [NSCache new];
    NSData *d = [NSData dataWithContentsOfURL:self.file];
    id root = d ? [NSJSONSerialization JSONObjectWithData:d options:NSJSONReadingMutableContainers error:nil] : nil;
    _loadFailed = d && ![root isKindOfClass:NSDictionary.class];
    if (_loadFailed) PVLog(@"catalog: cannot load, refusing to overwrite");
    _items = [NSMutableArray array];
    if ([root isKindOfClass:NSDictionary.class] && [root[@"products"] isKindOfClass:NSArray.class])
        for (id p in root[@"products"]) if ([p isKindOfClass:NSDictionary.class] && [p[@"id"] isKindOfClass:NSString.class]) [_items addObject:[p mutableCopy]];
}
- (NSMutableArray *)items { return _items; }
- (void)save {
    if (_loadFailed) return;
    NSData *d = [NSJSONSerialization dataWithJSONObject:@{ @"version": @1, @"products": _items } options:NSJSONWritingPrettyPrinted error:nil];
    if (![d writeToURL:self.file options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil])
        PVLog(@"catalog: save failed");
}
- (NSURL *)imageURL:(NSDictionary *)p {
    NSString *f = p[@"img"];
    if (![f isKindOfClass:NSString.class] || !f.length || [f containsString:@"/"]) return nil;
    NSURL *u = [self.dir URLByAppendingPathComponent:f];
    return [NSFileManager.defaultManager fileExistsAtPath:u.path] ? u : nil;
}
- (UIImage *)thumb:(NSDictionary *)p {
    NSURL *u = [self imageURL:p];
    if (!u) return [UIImage systemImageNamed:@"shippingbox.fill"];
    UIImage *cached = [_thumbs objectForKey:u.path];
    if (cached) return cached;
    UIImage *full = [UIImage imageWithContentsOfFile:u.path];
    if (!full) return [UIImage systemImageNamed:@"shippingbox.fill"];
    CGSize s = CGSizeMake(56, 56);
    UIImage *t = [[[UIGraphicsImageRenderer alloc] initWithSize:s] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, s.width, s.height) cornerRadius:10] addClip];
        CGFloat k = MAX(s.width / full.size.width, s.height / full.size.height);
        CGSize d = CGSizeMake(full.size.width * k, full.size.height * k);
        [full drawInRect:CGRectMake((s.width - d.width) / 2, (s.height - d.height) / 2, d.width, d.height)];
    }];
    [_thumbs setObject:t forKey:u.path];
    return t;
}
- (BOOL)storeImage:(UIImage *)image for:(NSMutableDictionary *)p {
    if (!image) return NO;
    CGFloat longest = MAX(image.size.width, image.size.height), k = longest > 1600 ? 1600 / longest : 1;
    CGSize s = CGSizeMake(round(image.size.width * k), round(image.size.height * k));
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
    fmt.scale = 1; fmt.opaque = YES;
    UIImage *small = [[[UIGraphicsImageRenderer alloc] initWithSize:s format:fmt] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [UIColor.whiteColor setFill]; UIRectFill(CGRectMake(0, 0, s.width, s.height));
        [image drawInRect:CGRectMake(0, 0, s.width, s.height)];
    }];
    NSData *jpg = UIImageJPEGRepresentation(small, 0.85);
    NSString *name = [NSString stringWithFormat:@"%@-%lld.jpg", p[@"id"], (long long)NSDate.date.timeIntervalSince1970];
    if (![jpg writeToURL:[self.dir URLByAppendingPathComponent:name] options:NSDataWritingAtomic error:nil]) return NO;
    NSURL *old = [self imageURL:p];
    if (old) { [_thumbs removeObjectForKey:old.path]; [NSFileManager.defaultManager removeItemAtURL:old error:nil]; }
    p[@"img"] = name;
    return YES;
}
- (void)remove:(NSMutableDictionary *)p {
    NSURL *u = [self imageURL:p];
    if (u) [NSFileManager.defaultManager removeItemAtURL:u error:nil];
    [_items removeObjectIdenticalTo:p];
    [self save];
}
- (NSString *)textFor:(NSDictionary *)p {
    NSMutableArray *lines = [NSMutableArray arrayWithObject:p[@"name"] ?: @"Sản phẩm"];
    if ([p[@"price"] doubleValue] > 0) [lines addObject:[@"Giá: " stringByAppendingString:PVMoney([p[@"price"] doubleValue])]];
    if ([p[@"desc"] length]) [lines addObject:p[@"desc"]];
    return [lines componentsJoinedByString:@"\n"];
}
@end

/// Zalo's own business helper that sends a picture to a conversation. Its
/// signature is checked first, so a Zalo update that changes it is skipped
/// instead of called with the wrong arguments.
BOOL PVBizSendImage(NSData *jpeg, CGSize size, NSString *thread, BOOL group) {
    Class helper = NSClassFromString(@"BMChatHelper");
    SEL sel = NSSelectorFromString(@"sendImageData:imageSize:toThreadId:isGroup:trackingSource:");
    Method m = helper ? class_getClassMethod(helper, sel) : NULL;
    const char *types = m ? method_getTypeEncoding(m) : NULL;
    if (!types || strcmp(types, "B56@0:8@16{CGSize=dd}24@40B48i52") != 0) { PVLog(@"catalog: photo failed"); return NO; }
    @try {
        BOOL ok = ((BOOL (*)(id, SEL, id, CGSize, id, BOOL, int))objc_msgSend)(helper, sel, jpeg, size, thread, group, 0);
        PVLog(ok ? @"catalog: photo sent" : @"catalog: photo failed");
        return ok;
    } @catch (NSException *e) {
        PVLog(@"catalog: photo failed");
        return NO;
    }
}

#pragma mark - Product editor

@interface PVProductEditController : UITableViewController <PHPickerViewControllerDelegate, UITextFieldDelegate>
@property (nonatomic, strong) NSMutableDictionary *product;
@property (nonatomic) BOOL isNew;
@end
@implementation PVProductEditController { UITextField *_name, *_price; UIImage *_picked; NSString *_desc; }
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.isNew ? @"Thêm sản phẩm" : @"Sửa sản phẩm";
    self.view.tintColor = PVBizOrange();
    _desc = self.product[@"desc"] ?: @"";
    _name = [self field:@"Tên sản phẩm" text:self.product[@"name"]];
    _price = [self field:@"Giá, ví dụ 350k hoặc 1,2tr" text:[self.product[@"price"] doubleValue] > 0 ? PVMoney([self.product[@"price"] doubleValue]) : @""];
    _price.keyboardType = UIKeyboardTypeDefault;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(save)];
}
- (UITextField *)field:(NSString *)placeholder text:(NSString *)text {
    UITextField *f = [UITextField new];
    f.placeholder = placeholder; f.text = text;
    f.font = [UIFont systemFontOfSize:19];
    f.clearButtonMode = UITextFieldViewModeWhileEditing;
    f.returnKeyType = UIReturnKeyDone; f.delegate = self;
    f.translatesAutoresizingMaskIntoConstraints = NO;
    return f;
}
- (BOOL)textFieldShouldReturn:(UITextField *)f { [f resignFirstResponder]; return YES; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return self.isNew ? 4 : 5; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return 1; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return @[ @"Ảnh", @"Tên", @"Giá", @"Mô tả", @"" ][s]; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = PVBCell(UITableViewCellStyleSubtitle);
    if (ip.section == 1 || ip.section == 2) {
        UITextField *f = ip.section == 1 ? _name : _price;
        [f removeFromSuperview];
        [c.contentView addSubview:f];
        [NSLayoutConstraint activateConstraints:@[
            [f.leadingAnchor constraintEqualToAnchor:c.contentView.layoutMarginsGuide.leadingAnchor],
            [f.trailingAnchor constraintEqualToAnchor:c.contentView.layoutMarginsGuide.trailingAnchor],
            [f.topAnchor constraintEqualToAnchor:c.contentView.topAnchor constant:12],
            [f.bottomAnchor constraintEqualToAnchor:c.contentView.bottomAnchor constant:-12],
        ]];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (ip.section == 0) {
        c.imageView.image = _picked ? [self roundThumb:_picked] : [PVCatalog.shared thumb:self.product];
        c.textLabel.text = (_picked || [PVCatalog.shared imageURL:self.product]) ? @"Đổi ảnh" : @"Chọn ảnh sản phẩm";
        c.textLabel.textColor = PVBizOrange();
        c.detailTextLabel.text = @"Ảnh này được gửi kèm giá và mô tả";
    } else if (ip.section == 3) {
        c.textLabel.text = _desc.length ? _desc : @"Thêm mô tả (màu, size, chất liệu…)";
        c.textLabel.font = [UIFont systemFontOfSize:17];
        c.textLabel.textColor = _desc.length ? UIColor.labelColor : UIColor.secondaryLabelColor;
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else {
        c.textLabel.text = @"Xoá sản phẩm";
        c.textLabel.textColor = UIColor.systemRedColor;
        c.textLabel.textAlignment = NSTextAlignmentCenter;
    }
    return c;
}
- (UIImage *)roundThumb:(UIImage *)full {
    CGSize s = CGSizeMake(56, 56);
    return [[[UIGraphicsImageRenderer alloc] initWithSize:s] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 56, 56) cornerRadius:10] addClip];
        CGFloat k = MAX(56 / full.size.width, 56 / full.size.height);
        CGSize d = CGSizeMake(full.size.width * k, full.size.height * k);
        [full drawInRect:CGRectMake((56 - d.width) / 2, (56 - d.height) / 2, d.width, d.height)];
    }];
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0) {
        PHPickerConfiguration *cfg = [PHPickerConfiguration new];
        cfg.filter = PHPickerFilter.imagesFilter;
        cfg.selectionLimit = 1;
        PHPickerViewController *p = [[PHPickerViewController alloc] initWithConfiguration:cfg];
        p.delegate = self;
        [self presentViewController:p animated:YES completion:nil];
    } else if (ip.section == 3) {
        PVTextEditController *e = [PVTextEditController new];
        e.title = @"Mô tả"; e.text = _desc;
        e.hint = @"Gửi kèm dưới tên và giá sản phẩm.";
        __weak typeof(self) w = self;
        e.onSave = ^(NSString *text) { typeof(self) s = w; if (!s) return; s->_desc = text.length > 2000 ? [text substringToIndex:2000] : text; [s.tableView reloadData]; };
        [self.navigationController pushViewController:e animated:YES];
    } else if (ip.section == 4) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Xoá sản phẩm này?" message:nil preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
            [PVCatalog.shared remove:self.product];
            [self.navigationController popViewControllerAnimated:YES];
        }]];
        [self presentViewController:a animated:YES completion:nil];
    }
}
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    NSItemProvider *ip = results.firstObject.itemProvider;
    if (![ip canLoadObjectOfClass:UIImage.class]) return;
    [ip loadObjectOfClass:UIImage.class completionHandler:^(id<NSItemProviderReading> obj, NSError *e) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([(id)obj isKindOfClass:UIImage.class]) { self->_picked = (UIImage *)obj; [self.tableView reloadData]; }
            else [PVBookUI toast:@"Không mở được ảnh này"];
        });
    }];
}
- (void)save {
    [self.view endEditing:YES];
    NSString *name = [_name.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!name.length) { [PVBookUI toast:@"Nhập tên sản phẩm"]; return; }
    NSString *priceText = [_price.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    double price = priceText.length ? PVParseMoney(priceText) : 0;
    if (isnan(price)) { [PVBookUI toast:@"Giá chưa đúng, ví dụ 350k hoặc 350.000"]; return; }
    NSMutableDictionary *p = self.product;
    p[@"name"] = name.length > 120 ? [name substringToIndex:120] : name;
    p[@"price"] = @(price);
    p[@"desc"] = _desc ?: @"";
    if (_picked && ![PVCatalog.shared storeImage:_picked for:p]) [PVBookUI toast:@"Không lưu được ảnh"];
    if (self.isNew) [PVCatalog.shared.items insertObject:p atIndex:0];
    [PVCatalog.shared save];
    [self.navigationController popViewControllerAnimated:YES];
}
@end

#pragma mark - Catalogue list

@interface PVCatalogController : UITableViewController <UISearchResultsUpdating>
@property (nonatomic) BOOL picking;
@end
@implementation PVCatalogController { NSArray *_shown; UISearchController *_search; }
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.picking ? @"Gửi sản phẩm" : @"Danh mục sản phẩm";
    self.view.tintColor = PVBizOrange();
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(add)];
    if (self.picking && self.navigationController.viewControllers.firstObject == self)
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Đóng" style:UIBarButtonItemStylePlain target:self action:@selector(close)];
    _search = [[UISearchController alloc] initWithSearchResultsController:nil];
    _search.obscuresBackgroundDuringPresentation = NO;
    _search.searchResultsUpdater = self;
    _search.searchBar.placeholder = @"Tìm sản phẩm";
    self.navigationItem.searchController = _search;
}
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self filter]; }
- (void)updateSearchResultsForSearchController:(UISearchController *)s { [self filter]; }
- (void)filter {
    NSString *q = PVBookFold(_search.searchBar.text);
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *p in PVCatalog.shared.items)
        if (!q.length || [PVBookFold([NSString stringWithFormat:@"%@ %@", p[@"name"], p[@"desc"]]) containsString:q]) [out addObject:p];
    _shown = out;
    [self.tableView reloadData];
}
- (void)add {
    PVProductEditController *e = [PVProductEditController new];
    e.product = [@{ @"id": NSUUID.UUID.UUIDString, @"name": @"", @"price": @0, @"desc": @"",
                    @"created": @((long long)NSDate.date.timeIntervalSince1970) } mutableCopy];
    e.isNew = YES;
    [self.navigationController pushViewController:e animated:YES];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return MAX(1, (NSInteger)_shown.count); }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return self.picking ? @"Chạm một sản phẩm để gửi nhanh ảnh, giá và mô tả cho khách đang chat, hoặc sao chép."
                        : @"Danh mục chỉ lưu trong máy này. Mở từ nút cam trong khung chat để gửi cho khách.";
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = PVBCell(UITableViewCellStyleSubtitle);
    if (!_shown.count) {
        c.textLabel.text = PVCatalog.shared.items.count ? @"Không tìm thấy" : @"Chưa có sản phẩm. Bấm + để thêm.";
        c.textLabel.textColor = UIColor.secondaryLabelColor;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    NSDictionary *p = _shown[ip.row];
    c.imageView.image = [PVCatalog.shared thumb:p];
    c.textLabel.text = p[@"name"];
    NSString *price = [p[@"price"] doubleValue] > 0 ? PVMoney([p[@"price"] doubleValue]) : @"Chưa có giá";
    c.detailTextLabel.text = [p[@"desc"] length] ? [NSString stringWithFormat:@"%@ · %@", price, p[@"desc"]] : price;
    c.detailTextLabel.numberOfLines = 2;
    c.accessoryType = self.picking ? UITableViewCellAccessoryNone : UITableViewCellAccessoryDisclosureIndicator;
    return c;
}
- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip { return !self.picking && _shown.count > 0; }
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
    if (st != UITableViewCellEditingStyleDelete || ip.row >= (NSInteger)_shown.count) return;
    [PVCatalog.shared remove:_shown[ip.row]];
    [self filter];
}
- (void)edit:(NSMutableDictionary *)p {
    PVProductEditController *e = [PVProductEditController new];
    e.product = p;
    [self.navigationController pushViewController:e animated:YES];
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.row >= (NSInteger)_shown.count) return;
    NSMutableDictionary *p = _shown[ip.row];
    NSString *thread = PVChat.threadId;
    if (!self.picking || !PVChat.current || !thread.length) { [self edit:p]; return; }
    BOOL group = PVChat.isGroup;
    NSString *text = [PVCatalog.shared textFor:p];
    NSURL *img = [PVCatalog.shared imageURL:p];
    UIAlertController *s = [UIAlertController alertControllerWithTitle:p[@"name"] message:text preferredStyle:UIAlertControllerStyleActionSheet];
    [s addAction:[UIAlertAction actionWithTitle:@"Gửi nhanh" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        UIImage *photo = img ? [UIImage imageWithContentsOfFile:img.path] : nil;
        NSData *jpeg = img ? [NSData dataWithContentsOfURL:img] : nil;
        BOOL photoOK = !jpeg || PVBizSendImage(jpeg, photo.size, thread, group);
        // Text right after the picture, so the customer sees them together.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(jpeg ? 0.8 * NSEC_PER_SEC : 0)), dispatch_get_main_queue(), ^{
            BOOL textOK = [PVAutoReply.shared sendText:text toThread:thread group:group];
            if (!textOK) UIPasteboard.generalPasteboard.string = text;
            NSString *msg = photoOK && textOK ? @"Đã gửi sản phẩm"
                : textOK ? @"Đã gửi chữ, chưa gửi được ảnh"
                : @"Không gửi được, đã sao chép: chạm giữ ô chat → Dán";
            [self dismissViewControllerAnimated:YES completion:^{ [PVBookUI toast:msg]; }];
        });
    }]];
    [s addAction:[UIAlertAction actionWithTitle:@"Sao chép" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSMutableDictionary *item = [@{ UTTypeUTF8PlainText.identifier: text } mutableCopy];
        NSData *jpeg = img ? [NSData dataWithContentsOfURL:img] : nil;
        if (jpeg) item[UTTypeJPEG.identifier] = jpeg;
        UIPasteboard.generalPasteboard.items = @[ item ];
        [PVBookUI toast:jpeg ? @"Đã sao chép ảnh và chữ" : @"Đã sao chép"];
    }]];
    [s addAction:[UIAlertAction actionWithTitle:@"Sửa sản phẩm" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [self edit:p]; }]];
    [s addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    s.popoverPresentationController.sourceView = [t cellForRowAtIndexPath:ip];
    [self presentViewController:s animated:YES completion:nil];
}
@end

#pragma mark - Message by label

/// Sends one text to the customers of a label, a batch of 30 at a time with a
/// human pause between messages. Keeps running when its screen is closed.
@interface PVBroadcaster : NSObject
+ (instancetype)shared;
@property (nonatomic, readonly) BOOL running;
@property (nonatomic, readonly) NSUInteger doneInBatch, batchSize;
- (NSArray<NSDictionary *> *)recipientsForTag:(NSString *)tag;
- (NSSet<NSString *> *)sentForTag:(NSString *)tag text:(NSString *)text;
- (void)startTag:(NSString *)tag text:(NSString *)text;
- (void)stop;
@end
static NSString *const PVBroadcastChanged = @"PVBroadcastChanged";
@implementation PVBroadcaster { NSMutableArray *_queue; NSString *_tag, *_text; BOOL _running; NSUInteger _done, _size, _failed; NSString *_run; }
+ (instancetype)shared { static PVBroadcaster *b; static dispatch_once_t o; dispatch_once(&o, ^{ b = [PVBroadcaster new]; }); return b; }
- (BOOL)running { return _running; }
- (NSUInteger)doneInBatch { return _done; }
- (NSUInteger)batchSize { return _size; }
- (NSArray *)recipientsForTag:(NSString *)tag {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *c in PVBook.shared.customers)
        if ([c[@"zid"] length] && [c[@"tags"] containsObject:tag]) [out addObject:c];
    return out;
}
static NSString *PVCampaign(NSString *tag, NSString *text) { return [NSString stringWithFormat:@"%@\n%@", tag, text]; }
- (NSSet *)sentForTag:(NSString *)tag text:(NSString *)text {
    NSDictionary *d = [PVD() dictionaryForKey:kBroadcastSent];
    if (![d[@"campaign"] isEqual:PVCampaign(tag, text)]) return [NSSet set];
    return [NSSet setWithArray:[d[@"ids"] isKindOfClass:NSArray.class] ? d[@"ids"] : @[]];
}
- (void)markSent:(NSString *)cid {
    NSDictionary *d = [PVD() dictionaryForKey:kBroadcastSent];
    NSMutableArray *ids = [d[@"campaign"] isEqual:PVCampaign(_tag, _text)] && [d[@"ids"] isKindOfClass:NSArray.class] ? [d[@"ids"] mutableCopy] : [NSMutableArray array];
    [ids addObject:cid];
    [PVD() setObject:@{ @"campaign": PVCampaign(_tag, _text), @"ids": ids } forKey:kBroadcastSent];
}
- (void)startTag:(NSString *)tag text:(NSString *)text {
    if (_running || !tag.length || !text.length) return;
    NSSet *sent = [self sentForTag:tag text:text];
    _queue = [NSMutableArray array];
    for (NSDictionary *c in [self recipientsForTag:tag]) {
        if ([sent containsObject:c[@"id"]]) continue;
        [_queue addObject:@{ @"id": c[@"id"], @"zid": c[@"zid"], @"name": c[@"name"] ?: @"" }];
        if (_queue.count >= kBroadcastBatch) break;
    }
    if (!_queue.count) return;
    _tag = tag; _text = text; _running = YES; _done = 0; _failed = 0; _size = _queue.count;
    _run = NSUUID.UUID.UUIDString;
    [NSNotificationCenter.defaultCenter postNotificationName:PVBroadcastChanged object:nil];
    [self next:_run];
}
- (void)stop {
    if (!_running) return;
    _running = NO; _run = nil;
    [NSNotificationCenter.defaultCenter postNotificationName:PVBroadcastChanged object:nil];
    [PVBookUI toast:[NSString stringWithFormat:@"Đã dừng · gửi %lu/%lu", (unsigned long)_done, (unsigned long)_size]];
}
- (void)next:(NSString *)run {
    if (!_running || ![run isEqual:_run]) return;
    if (!_queue.count) {
        _running = NO;
        PVLog(@"broadcast: done");
        [NSNotificationCenter.defaultCenter postNotificationName:PVBroadcastChanged object:nil];
        [PVBookUI toast:_failed ? [NSString stringWithFormat:@"Đã gửi %lu, lỗi %lu", (unsigned long)(_done - _failed), (unsigned long)_failed]
                                : [NSString stringWithFormat:@"Đã gửi xong %lu tin", (unsigned long)_done]];
        return;
    }
    NSDictionary *c = _queue.firstObject;
    [_queue removeObjectAtIndex:0];
    BOOL ok = [PVAutoReply.shared sendText:[PVBook.shared fill:_text name:c[@"name"]] toThread:c[@"zid"] group:NO];
    _done++;
    if (ok) [self markSent:c[@"id"]]; else _failed++;
    [NSNotificationCenter.defaultCenter postNotificationName:PVBroadcastChanged object:nil];
    // 6–12 s between messages: bulk sending fast is what gets accounts limited.
    double delay = _queue.count ? 6.0 + arc4random_uniform(6000) / 1000.0 : 0.2;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self next:run]; });
}
@end

@interface PVBroadcastController : UITableViewController
@end
@implementation PVBroadcastController
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Gửi tin theo nhãn";
    self.view.tintColor = PVBizOrange();
    [NSNotificationCenter.defaultCenter addObserver:self.tableView selector:@selector(reloadData) name:PVBroadcastChanged object:nil];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self.tableView reloadData]; }
- (NSString *)tag { return [PVD() stringForKey:kBroadcastTag] ?: @""; }
- (NSString *)text { return [PVD() stringForKey:kBroadcastText] ?: @""; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 3; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 1 ? 2 : 1; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return @[ @"Gửi cho khách có nhãn", @"Nội dung", @"" ][s]; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s == 0) return @"Chỉ khách đã lưu từ khung chat (có liên kết Zalo) mới nhận được.";
    if (s == 1) return @"{tên} được thay bằng tên từng khách.";
    return @"Mỗi lượt tối đa 30 người như Zalo Business, cách nhau 6–12 giây. Khách đã nhận tin này sẽ không bị gửi lại. Gửi hàng loạt từ tài khoản cá nhân có thể bị Zalo hạn chế; chỉ gửi cho khách đã nhắn với bạn.";
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = PVBCell(UITableViewCellStyleSubtitle);
    PVBroadcaster *b = PVBroadcaster.shared;
    NSString *tag = self.tag, *text = self.text;
    if (ip.section == 0) {
        NSUInteger n = tag.length ? [b recipientsForTag:tag].count : 0;
        c.textLabel.text = tag.length ? tag : @"Chọn nhãn";
        c.detailTextLabel.text = tag.length ? [NSString stringWithFormat:@"%lu khách nhận được", (unsigned long)n] : nil;
        c.imageView.image = PVTile(@"tag.fill");
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (ip.section == 1 && ip.row == 0) {
        c.textLabel.text = text.length ? text : @"Viết nội dung";
        c.textLabel.font = [UIFont systemFontOfSize:17];
        c.textLabel.textColor = text.length ? UIColor.labelColor : UIColor.secondaryLabelColor;
        c.imageView.image = PVTile(@"square.and.pencil");
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (ip.section == 1) {
        c.textLabel.text = @"Lấy từ mẫu trả lời nhanh";
        c.imageView.image = PVTile(@"text.bubble.fill");
    } else {
        NSUInteger all = tag.length ? [b recipientsForTag:tag].count : 0;
        NSUInteger sent = (tag.length && text.length) ? [b sentForTag:tag text:text].count : 0;
        if (b.running) {
            c.textLabel.text = [NSString stringWithFormat:@"Đang gửi %lu/%lu · chạm để dừng", (unsigned long)b.doneInBatch, (unsigned long)b.batchSize];
            c.textLabel.textColor = UIColor.systemRedColor;
            c.imageView.image = PVTileRed(@"stop.circle.fill");
        } else {
            NSUInteger left = all > sent ? all - sent : 0;
            c.textLabel.text = left ? [NSString stringWithFormat:@"Gửi cho %lu người tiếp theo", (unsigned long)MIN(left, kBroadcastBatch)] : @"Không còn ai để gửi";
            c.textLabel.textColor = left && text.length ? PVBizOrange() : UIColor.secondaryLabelColor;
            c.imageView.image = PVTile(@"paperplane.fill");
        }
        c.detailTextLabel.text = all ? [NSString stringWithFormat:@"Đã nhận tin này: %lu/%lu khách", (unsigned long)MIN(sent, all), (unsigned long)all] : nil;
    }
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    PVBroadcaster *b = PVBroadcaster.shared;
    UIView *src = [t cellForRowAtIndexPath:ip];
    if (b.running && ip.section != 2) { [PVBookUI toast:@"Đang gửi, dừng trước khi đổi"]; return; }
    if (ip.section == 0) {
        UIAlertController *s = [UIAlertController alertControllerWithTitle:@"Chọn nhãn" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        for (NSString *tag in PVBook.shared.allTags) {
            NSUInteger n = [b recipientsForTag:tag].count;
            [s addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@ (%lu)", tag, (unsigned long)n] style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
                [PVD() setObject:tag forKey:kBroadcastTag]; [self.tableView reloadData];
            }]];
        }
        [s addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        s.popoverPresentationController.sourceView = src;
        [self presentViewController:s animated:YES completion:nil];
    } else if (ip.section == 1 && ip.row == 0) {
        PVTextEditController *e = [PVTextEditController new];
        e.title = @"Nội dung"; e.text = self.text;
        e.hint = @"Ví dụ: Chào {tên}, shop vừa về hàng mới…";
        e.onSave = ^(NSString *text) { [PVD() setObject:text.length > 2000 ? [text substringToIndex:2000] : text forKey:kBroadcastText]; };
        [self.navigationController pushViewController:e animated:YES];
    } else if (ip.section == 1) {
        UIAlertController *s = [UIAlertController alertControllerWithTitle:@"Chọn mẫu" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        for (NSDictionary *m in PVBook.shared.templates) {
            NSString *text = m[@"text"];
            if (![text isKindOfClass:NSString.class]) continue;
            [s addAction:[UIAlertAction actionWithTitle:m[@"title"] ?: @"Mẫu" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
                [PVD() setObject:text forKey:kBroadcastText]; [self.tableView reloadData];
            }]];
        }
        [s addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        s.popoverPresentationController.sourceView = src;
        [self presentViewController:s animated:YES completion:nil];
    } else if (b.running) {
        [b stop];
    } else {
        NSString *tag = self.tag, *text = self.text;
        if (!tag.length) { [PVBookUI toast:@"Chọn nhãn trước"]; return; }
        if (!text.length) { [PVBookUI toast:@"Viết nội dung trước"]; return; }
        NSUInteger all = [b recipientsForTag:tag].count, sent = [b sentForTag:tag text:text].count;
        NSUInteger n = MIN(all > sent ? all - sent : 0, kBroadcastBatch);
        if (!n) { [PVBookUI toast:@"Tất cả khách nhãn này đã nhận tin này"]; return; }
        NSString *sample = [PVBook.shared fill:text name:@"Lan"];
        UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Gửi cho %lu khách nhãn \"%@\"?", (unsigned long)n, tag]
            message:[NSString stringWithFormat:@"Mất khoảng %lu phút. Ví dụ tin khách Lan nhận:\n\n%@", (unsigned long)MAX(1, (n * 9 + 59) / 60), sample]
            preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        [a addAction:[UIAlertAction actionWithTitle:@"Gửi" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [b startTag:tag text:text]; }]];
        [self presentViewController:a animated:YES completion:nil];
    }
}
@end

#pragma mark - Statistics

@interface PVStatsController : UITableViewController
@end
@implementation PVStatsController { NSArray<NSArray *> *_sections; NSArray<NSString *> *_titles; }
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Thống kê bán hàng"; self.view.tintColor = PVBizOrange(); }
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self compute]; [self.tableView reloadData]; }
- (void)compute {
    NSCalendar *cal = NSCalendar.currentCalendar;
    NSDate *now = NSDate.date;
    double today = [cal startOfDayForDate:now].timeIntervalSince1970;
    double week = today - 6 * 86400;
    NSDate *monthStart = nil; [cal rangeOfUnit:NSCalendarUnitMonth startDate:&monthStart interval:NULL forDate:now];
    NSDate *yearStart = nil; [cal rangeOfUnit:NSCalendarUnitYear startDate:&yearStart interval:NULL forDate:now];
    NSDate *prevMonthStart = [cal dateByAddingUnit:NSCalendarUnitMonth value:-1 toDate:monthStart options:0];
    double month = monthStart.timeIntervalSince1970, prevMonth = prevMonthStart.timeIntervalSince1970, year = yearStart.timeIntervalSince1970;

    double sums[5] = {0}; NSUInteger counts[5] = {0};           // today, 7 days, this month, last month, this year
    double total = 0; NSUInteger orders = 0, newCustomers = 0, buyers = 0;
    NSMutableDictionary<NSString *, NSMutableArray *> *byStatus = [NSMutableDictionary dictionary];   // status → [count, sum]
    NSMutableArray *top = [NSMutableArray array];
    for (NSDictionary *c in PVBook.shared.customers) {
        if ([c[@"created"] doubleValue] >= month) newCustomers++;
        double spent = 0;
        for (NSDictionary *o in c[@"orders"]) {
            if (![o isKindOfClass:NSDictionary.class]) continue;
            NSString *status = [o[@"status"] isKindOfClass:NSString.class] && [o[@"status"] length] ? o[@"status"] : @"Mới";
            double amount = [o[@"amount"] doubleValue], when = [o[@"date"] doubleValue];
            NSMutableArray *st = byStatus[status] ?: (byStatus[status] = [@[ @0, @0.0 ] mutableCopy]);
            st[0] = @([st[0] unsignedIntegerValue] + 1); st[1] = @([st[1] doubleValue] + amount);
            if ([status isEqualToString:@"Huỷ"]) continue;      // cancelled orders are not revenue
            orders++; total += amount; spent += amount;
            double from[5] = { today, week, month, prevMonth, year };
            double to[5] = { INFINITY, INFINITY, INFINITY, month, INFINITY };
            for (int i = 0; i < 5; i++) if (when >= from[i] && when < to[i]) { sums[i] += amount; counts[i]++; }
        }
        if (spent > 0) { buyers++; [top addObject:@[ c[@"name"] ?: @"Khách", @(spent), @([c[@"orders"] count]) ]]; }
    }
    [top sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) { return [b[1] compare:a[1]]; }];
    NSString *(^row)(NSUInteger, double) = ^NSString *(NSUInteger n, double v) { return [NSString stringWithFormat:@"%@ · %lu đơn", PVMoney(v), (unsigned long)n]; };
    NSMutableArray *status = [NSMutableArray array];
    for (NSString *s in PVBook.shared.orderStatuses) {
        NSArray *st = byStatus[s];
        if (st) [status addObject:@[ s, row([st[0] unsignedIntegerValue], [st[1] doubleValue]) ]];
    }
    for (NSString *s in byStatus) if (![PVBook.shared.orderStatuses containsObject:s])
        [status addObject:@[ s, row([byStatus[s][0] unsignedIntegerValue], [byStatus[s][1] doubleValue]) ]];
    NSMutableArray *best = [NSMutableArray array];
    for (NSArray *t in [top subarrayWithRange:NSMakeRange(0, MIN(5, top.count))])
        [best addObject:@[ t[0], [NSString stringWithFormat:@"%@ · %@ đơn", PVMoney([t[1] doubleValue]), t[2]] ]];
    _titles = @[ @"Tổng quan", @"Doanh thu", @"Theo trạng thái đơn", @"Khách mua nhiều nhất" ];
    _sections = @[
        @[ @[ @"Khách trong sổ", [NSString stringWithFormat:@"%lu", (unsigned long)PVBook.shared.customers.count] ],
           @[ @"Khách mới tháng này", [NSString stringWithFormat:@"%lu", (unsigned long)newCustomers] ],
           @[ @"Khách đã mua", [NSString stringWithFormat:@"%lu", (unsigned long)buyers] ],
           @[ @"Tổng doanh thu", row(orders, total) ] ],
        @[ @[ @"Hôm nay", row(counts[0], sums[0]) ], @[ @"7 ngày qua", row(counts[1], sums[1]) ],
           @[ @"Tháng này", row(counts[2], sums[2]) ], @[ @"Tháng trước", row(counts[3], sums[3]) ],
           @[ @"Năm nay", row(counts[4], sums[4]) ] ],
        status.count ? status : @[ @[ @"Chưa có đơn hàng", @"" ] ],
        best.count ? best : @[ @[ @"Chưa có khách mua", @"" ] ],
    ];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return _sections.count; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _sections[s].count; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return _titles[s]; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return s == 1 ? @"Tính theo ngày ghi trong đơn hàng của Sổ khách; đơn \"Huỷ\" không tính vào doanh thu." : nil;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = PVBCell(UITableViewCellStyleSubtitle);
    NSArray *r = _sections[ip.section][ip.row];
    c.textLabel.text = r[0];
    c.detailTextLabel.text = [r[1] length] ? r[1] : nil;
    c.detailTextLabel.textColor = ip.section == 1 || (ip.section == 0 && ip.row == 3) ? PVBizOrange() : UIColor.secondaryLabelColor;
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    return c;
}
@end

#pragma mark - Entry points

@implementation PVBizPlus
+ (void)registerDefaults {
    [PVD() registerDefaults:@{ PVHoursKeyOn: @NO, PVHoursKeyStart: @480, PVHoursKeyEnd: @1050, PVHoursKeyDays: @[ @2, @3, @4, @5, @6, @7 ] }];
}
+ (UIViewController *)catalogControllerPicking:(BOOL)picking { PVCatalogController *c = [PVCatalogController new]; c.picking = picking; return c; }
+ (UIViewController *)broadcastController { return [PVBroadcastController new]; }
+ (UIViewController *)statsController { return [PVStatsController new]; }
+ (UIViewController *)hoursController { return [PVHoursController new]; }
+ (NSUInteger)productCount { return PVCatalog.shared.items.count; }
+ (NSArray<NSString *> *)productLines {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *p in PVCatalog.shared.items) [out addObject:[PVCatalog.shared textFor:p]];
    return out;
}
+ (NSString *)broadcastSummary {
    PVBroadcaster *b = PVBroadcaster.shared;
    if (b.running) return [NSString stringWithFormat:@"Đang gửi %lu/%lu", (unsigned long)b.doneInBatch, (unsigned long)b.batchSize];
    return @"Tối đa 30 khách mỗi lượt";
}
@end
