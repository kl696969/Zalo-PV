// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
//
// This program is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later
// version. See the LICENSE file at the root of this repository.

#import "PVTile.h"
#import "PVMenu.h"
#import "PVVoice.h"
#import "PVOriginal.h"
#import "PVAccounts.h"
#import "PVTranslate.h"
#import "PVStyle.h"
#import "PVCallUI.h"
#import "PVShare.h"
#import <UserNotifications/UserNotifications.h>
#import "PVLog.h"
#import "PVDiagnostics.h"
#import "PVRecorder.h"
#import "PVCallGuard.h"
#import "PVOwnCall.h"
#import "PVLock.h"
#import "PVTools.h"
#import "PVListen.h"
#import "PVAutoReply.h"
#import "PVReply.h"
#import "PVDrive.h"
#import "PVOAds.h"
#import "PVAI.h"
#import "PVBook.h"
#import "PVBookUI.h"
#import "PVAntiRecall.h"
#import "PVMedia.h"
#import "PVAlbum.h"
#import "PVBizPlus.h"
#import "PVFont.h"
#import "PVExtras.h"
#import "PVUtility.h"
#import "PVHelp.h"

NSString *PVVersion(void) { return @"3.37.5"; }
#import <AVKit/AVKit.h>
#import <AVFoundation/AVFoundation.h>

static UIColor *PVOrange(void) { return [UIColor colorWithRed:1.0 green:0.42 blue:0.07 alpha:1]; }

static UIWindowScene *PVActiveScene(void) {
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class] && s.activationState == UISceneActivationStateForegroundActive) return (UIWindowScene *)s;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class]) return (UIWindowScene *)s;
    return nil;
}


#pragma mark - UIKit owned presentations

static void PVShowSheet(UIViewController *sheet, UIView *anchor, unsigned attempts) {
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    UIViewController *top = PVBizTop();
    if (!top.viewIfLoaded.window || top.transitionCoordinator || top.isBeingPresented || top.isBeingDismissed ||
        [top isKindOfClass:UIAlertController.class]) {
        if (attempts > 0) {
            if ([top.transitionCoordinator animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> ctx) {
                dispatch_async(dispatch_get_main_queue(),^{ PVShowSheet(sheet,anchor,attempts-1); });
            }]) return;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC),dispatch_get_main_queue(),^{
                PVShowSheet(sheet,anchor,attempts-1);
            });
        } else [PVBookUI toast:@"Chờ màn hình đóng rồi thử lại."];
        return;
    }
    if ([top isKindOfClass:UIActivityViewController.class] || [top isKindOfClass:UIDocumentPickerViewController.class]) return;
    UIPopoverPresentationController *pop = sheet.popoverPresentationController;
    if (pop) {
        UIView *v = anchor.window == top.view.window && [anchor isDescendantOfView:top.view] ? anchor : top.view;
        pop.sourceView = v;
        pop.sourceRect = CGRectMake(CGRectGetMidX(v.bounds),CGRectGetMidY(v.bounds),1,1);
    }
    [top presentViewController:sheet animated:YES completion:nil];
}

void PVPresentDetached(UIViewController *vc, UIView *source) {
    dispatch_async(dispatch_get_main_queue(), ^{ PVShowSheet(vc,source,20); });
}

// Callers from previous builds still invoke this when the app becomes active.
// UIKit now owns dismissal. Never remove a transition view or change the key window.
void PVUnfreezeIfNeeded(void) {}

static UIViewController *PVTopController(void) {
    UIWindowScene *scene = PVActiveScene();
    UIWindow *key = nil;
    for (UIWindow *w in scene.windows) if (w.isKeyWindow) key = w;
    if (!key) key = scene.windows.firstObject;
    UIViewController *vc = key.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    return vc;
}

#pragma mark - Asked before a switch goes on

static void PVAskRecord(UIViewController *from, void (^done)(BOOL on)) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Bật tự ghi âm cuộc gọi?"
        message:@"Mọi cuộc gọi Zalo sẽ được ghi lại kèm tiếng bíp báo cho đầu bên kia. Ghi âm và lưu giọng nói của người khác là dữ liệu cá nhân: hãy báo cho họ và không chia sẻ bản ghi khi chưa được đồng ý."
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) { done(NO); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Bật" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:PVRecKeyEnabled];
        [AVAudioSession.sharedInstance requestRecordPermission:^(BOOL granted) {}];
        done(YES);
    }]];
    [from presentViewController:a animated:YES completion:nil];
}
static void PVAskFilm(UIViewController *from, void (^done)(BOOL on)) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Bật ghi hình cuộc gọi video?"
        message:@"Cuộc gọi video được ghi cả hình lẫn tiếng, kèm tiếng bíp báo cho đầu bên kia. Hình ảnh của người khác là dữ liệu cá nhân: hãy báo cho họ và không chia sẻ khi chưa được đồng ý."
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) { done(NO); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Bật" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:PVRecKeyVideo];
        [AVAudioSession.sharedInstance requestRecordPermission:^(BOOL granted) {}];
        done(YES);
    }]];
    [from presentViewController:a animated:YES completion:nil];
}
static void PVAskButton(UIViewController *from, void (^done)(BOOL on)) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Hiện nút ghi trong cuộc gọi?"
        message:@"Trong cuộc gọi Zalo có một nút \"Ghi\" nhỏ ở trên cùng, bấm lúc nào thì ghi từ lúc đó. Khi bắt đầu ghi, đầu bên kia nghe tiếng bíp báo. Hãy báo cho họ và không chia sẻ bản ghi khi chưa được đồng ý."
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) { done(NO); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Bật" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:PVRecKeyButton];
        [AVAudioSession.sharedInstance requestRecordPermission:^(BOOL granted) {}];
        done(YES);
    }]];
    [from presentViewController:a animated:YES completion:nil];
}
static NSString *PVRecSwitch(NSInteger row) { return @[ PVRecKeyEnabled, PVRecKeyVideo, PVRecKeyButton, PVRecKeyOutgoing ][row]; }
static void PVStopReply(void) {
    [NSUserDefaults.standardUserDefaults setBool:NO forKey:PVReplyKeyEnabled];
    [NSUserDefaults.standardUserDefaults setObject:NSUUID.UUID.UUIDString forKey:@"pvar.cancelled"];
}
static void PVAskReply(UIViewController *from, void (^done)(BOOL on)) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Bật tự trả lời?"
        message:@"Tài khoản cá nhân tự động gửi tin là trái điều khoản của Zalo và có thể bị hạn chế hoặc khoá. Zalo phải chạy nền (không vuốt tắt) và sẽ hao pin hơn."
        preferredStyle:UIAlertControllerStyleAlert];
    void (^on)(BOOL) = ^(BOOL always) {
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:PVReplyKeyEnabled];
        [NSUserDefaults.standardUserDefaults setBool:always forKey:PVReplyKeyAlways];
        [PVAutoReply.shared forgetReplied];
        done(YES);
    };
    [a addAction:[UIAlertAction actionWithTitle:@"Chỉ khi tôi không mở Zalo" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { on(NO); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Mọi lúc, cả khi đang mở Zalo" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { on(YES); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) { done(NO); }]];
    [from presentViewController:a animated:YES completion:nil];
}

#pragma mark - List

@interface PVRecordsController : UITableViewController
@end

@implementation PVRecordsController {
    NSArray<PVRecording *> *_items;
    NSDateFormatter *_recordDate;
    BOOL _readingRecords, _reloadAgain;
}

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Ghi âm cuộc gọi";
    _recordDate = [NSDateFormatter new];
    _recordDate.dateFormat = @"dd/MM/yyyy HH:mm";
    self.view.tintColor = PVOrange();
    self.tableView.allowsMultipleSelectionDuringEditing = YES;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reload) name:PVRecorderDidChange object:nil];
    [self reload];
}

- (void)updateBar {
    self.navigationItem.rightBarButtonItem = _items.count
        ? [[UIBarButtonItem alloc] initWithTitle:self.editing ? @"Xong" : @"Chọn" style:self.editing ? UIBarButtonItemStyleDone : UIBarButtonItemStylePlain target:self action:@selector(toggleEditing)]
        : nil;
    NSUInteger n = self.tableView.indexPathsForSelectedRows.count;
    UIBarButtonItem *del = [[UIBarButtonItem alloc] initWithTitle:n ? [NSString stringWithFormat:@"Xoá %lu bản đã chọn", (unsigned long)n] : @"Chọn bản ghi để xoá" style:UIBarButtonItemStylePlain target:self action:@selector(deleteSelected)];
    del.tintColor = UIColor.systemRedColor; del.enabled = n > 0;
    UIBarButtonItem *all = [[UIBarButtonItem alloc] initWithTitle:@"Xoá hết" style:UIBarButtonItemStylePlain target:self action:@selector(deleteAll)];
    all.tintColor = UIColor.systemRedColor;
    self.toolbarItems = @[ del, [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil], all ];
    [self.navigationController setToolbarHidden:!self.editing animated:YES];
}

- (void)pickLimit:(BOOL)days from:(UIView *)src {
    UIAlertController *s = [UIAlertController alertControllerWithTitle:days ? @"Tự xoá bản ghi" : @"Dung lượng tối đa"
        message:days ? nil : @"Khi vượt mức, bản ghi cũ nhất bị ghi đè." preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray *opts = days ? @[ @7, @30, @90, @0 ] : @[ @100, @250, @500, @1000, @2000 ];
    for (NSNumber *n in opts) {
        NSString *title = days ? (n.integerValue ? [NSString stringWithFormat:@"Sau %@ ngày", n] : @"Không tự xoá")
                               : [NSString stringWithFormat:@"%@ MB", n];
        [s addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            [NSUserDefaults.standardUserDefaults setInteger:n.integerValue forKey:days ? PVRecKeyDays : PVRecKeyMaxMB];
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [PVRecorder.shared tidyRecordings]; });
            [self reload];
        }]];
    }
    [s addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    s.popoverPresentationController.sourceView = src;
    [self presentViewController:s animated:YES completion:nil];
}

- (void)toggleEditing { [self setEditing:!self.editing animated:YES]; [self updateBar]; }
- (void)viewWillDisappear:(BOOL)a { [super viewWillDisappear:a]; [self.navigationController setToolbarHidden:YES animated:NO]; }

- (void)deleteRecordings:(NSArray<PVRecording *> *)list title:(NSString *)title {
    if (!list.count) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:@"Không khôi phục lại được." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        for (PVRecording *r in list) [PVRecorder.shared deleteRecording:r];
        [self setEditing:NO animated:YES];
        [self reload];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)deleteSelected {
    NSMutableArray *list = [NSMutableArray array];
    for (NSIndexPath *ip in self.tableView.indexPathsForSelectedRows) if (ip.section == 1 && ip.row < (NSInteger)_items.count) [list addObject:_items[ip.row]];
    [self deleteRecordings:list title:[NSString stringWithFormat:@"Xoá %lu bản ghi đã chọn?", (unsigned long)list.count]];
}

- (void)deleteAll { [self deleteRecordings:_items title:[NSString stringWithFormat:@"Xoá cả %lu bản ghi?", (unsigned long)_items.count]]; }

- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip { return ip.section == 1 && _items.count > 0; }

- (UISwipeActionsConfiguration *)tableView:(UITableView *)t trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section != 1 || !_items.count) return nil;
    PVRecording *r = _items[ip.row];
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Xoá"
        handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            [PVRecorder.shared deleteRecording:r];
            done(YES);
        }];
    del.image = [UIImage systemImageNamed:@"trash.fill"];
    UISwipeActionsConfiguration *cfg = [UISwipeActionsConfiguration configurationWithActions:@[ del ]];
    cfg.performsFirstActionWithFullSwipe = YES;
    return cfg;
}

- (void)tableView:(UITableView *)t didDeselectRowAtIndexPath:(NSIndexPath *)ip { if (self.editing) [self updateBar]; }
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)reload {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(),^{ [self reload]; }); return; }
    if (_readingRecords) { _reloadAgain = YES; return; }
    _readingRecords = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        NSArray *records = [PVRecorder.shared recordings];
        dispatch_async(dispatch_get_main_queue(),^{
            self->_readingRecords = NO;
            if (self->_reloadAgain) { self->_reloadAgain = NO; [self reload]; return; }
            self->_items = records;
            if (!records.count && self.editing) [self setEditing:NO animated:NO];
            [self.tableView reloadData];
            [self updateBar];
        });
    });
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 2; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 0 ? 6 : MAX(1, (NSInteger)_items.count); }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return s == 0 ? @"Cài đặt" : @"Bản ghi trên máy"; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s == 0) return @"Ba công tắc ghi độc lập với nhau. Chỉ bật ghi hình thì cuộc gọi thường không bị ghi; chỉ bật ghi âm thì cuộc gọi video chỉ ghi tiếng. Đầu bên kia nghe hai tiếng bíp báo cuộc gọi đang được ghi. Hãy báo cho người nghe và chỉ dùng bản ghi đúng mục đích. Bản ghi quá số ngày đã chọn tự bị xoá; khi vượt dung lượng, bản cũ nhất bị ghi đè. Ghi hình lấy hình người bên kia, kèm hình của bạn ở góc, khoảng 15 MB mỗi phút; thu nhỏ cuộc gọi trên app khác vẫn ghi tiếp.";
    return @"Chạm để nghe hoặc chia sẻ. Vuốt sang trái để xoá nhanh, hoặc bấm \"Chọn\" ở góc trên để xoá nhiều bản / xoá hết. Bản ghi chỉ nằm trên iPhone này.";
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.textLabel.font = [UIFont systemFontOfSize:18 weight:UIFontWeightSemibold];
    c.detailTextLabel.font = [UIFont systemFontOfSize:15];
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    if (ip.section == 0 && ip.row >= 4) {
        UITableViewCell *v = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        v.textLabel.font = [UIFont systemFontOfSize:18 weight:UIFontWeightSemibold];
        v.detailTextLabel.font = [UIFont systemFontOfSize:16];
        NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
        if (ip.row == 4) {
            NSInteger days = [d integerForKey:PVRecKeyDays];
            v.textLabel.text = @"Tự xoá";
            v.detailTextLabel.text = days > 0 ? [NSString stringWithFormat:@"Sau %ld ngày", (long)days] : @"Không tự xoá";
            v.imageView.image = PVTile(@"clock.arrow.circlepath");
        } else {
            v.textLabel.text = @"Dung lượng tối đa";
            v.detailTextLabel.text = [NSString stringWithFormat:@"%@ / %ld MB",
                [NSByteCountFormatter stringFromByteCount:(long long)PVRecorder.shared.usedBytes countStyle:NSByteCountFormatterCountStyleFile],
                (long)[d integerForKey:PVRecKeyMaxMB]];
            v.imageView.image = PVTile(@"internaldrive.fill");
        }
        v.imageView.tintColor = PVOrange();
        v.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return v;
    }
    if (ip.section == 0) {
        UISwitch *sw = [UISwitch new];
        sw.onTintColor = PVOrange();
        sw.on = [NSUserDefaults.standardUserDefaults boolForKey:PVRecSwitch(ip.row)];
        sw.tag = ip.row;
        [sw addTarget:self action:@selector(toggled:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.text = @[ @"Tự ghi âm cuộc gọi", @"Tự ghi hình cuộc gọi video", @"Nút ghi trong cuộc gọi", @"Tự ghi cả cuộc gọi đi" ][ip.row];
        c.detailTextLabel.text = @[ @"Bắt đầu khi bấm nghe, dừng khi cúp máy", @"Lưu cả hình lẫn tiếng thành video", @"Bấm lúc nào ghi từ lúc đó", @"Tắt để chỉ tự ghi cuộc gọi đến" ][ip.row];
        c.detailTextLabel.numberOfLines = 0;
        c.imageView.image = ip.row == 0 ? PVTileRed(@"record.circle.fill") : PVTile(@[ @"", @"video.fill", @"hand.tap.fill", @"phone.arrow.up.right.fill" ][ip.row]);
        c.imageView.tintColor = PVOrange();
        return c;
    }
    if (_items.count == 0) {
        c.textLabel.text = _readingRecords ? @"Đang tải bản ghi…" : @"Chưa có bản ghi";
        c.detailTextLabel.text = @"Bật công tắc ở trên rồi nghe một cuộc gọi Zalo";
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    PVRecording *r = _items[ip.row];
    NSDateFormatter *f = _recordDate;
    int secs = (int)round(r.duration);
    c.textLabel.text = r.name;
    c.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@ · %d:%02d",
                              [r.direction isEqualToString:@"out"] ? @"Gọi đi" : @"Gọi đến",
                              r.date ? [f stringFromDate:r.date] : @"", secs / 60, secs % 60];
    c.imageView.image = PVTile(r.video ? @"video.fill" : [r.direction isEqualToString:@"out"] ? @"phone.arrow.up.right.fill" : @"phone.arrow.down.left.fill");
    c.imageView.tintColor = PVOrange();
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}

- (void)toggled:(UISwitch *)sw {
    void (^set)(BOOL) = ^(BOOL on) { [sw setOn:on animated:YES]; };
    if (sw.on && sw.tag == 0) { PVAskRecord(self, set); return; }
    if (sw.on && sw.tag == 1) { PVAskFilm(self, set); return; }
    if (sw.on && sw.tag == 2) { PVAskButton(self, set); return; }
    [NSUserDefaults.standardUserDefaults setBool:sw.on forKey:PVRecSwitch(sw.tag)];
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    if (self.editing) {
        if (ip.section != 1) [t deselectRowAtIndexPath:ip animated:NO];
        [self updateBar];
        return;
    }
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0 && ip.row >= 4) { [self pickLimit:ip.row == 4 from:[t cellForRowAtIndexPath:ip]]; return; }
    if (ip.section != 1 || _items.count == 0) return;
    PVRecording *r = _items[ip.row];
    UIAlertController *s = [UIAlertController alertControllerWithTitle:r.name message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [s addAction:[UIAlertAction actionWithTitle:r.video ? @"Xem" : @"Nghe" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        if (PVRecorder.shared.recording) { [PVBookUI toast:@"Không phát khi đang ghi âm."]; return; }
        if (r.video) {
            AVPlayerViewController *movie = [AVPlayerViewController new];
            movie.player = [AVPlayer playerWithURL:r.file];
            movie.modalPresentationStyle = UIModalPresentationFullScreen;
            PVPresentDetached(movie,nil);
            dispatch_async(PVAudioQueue(), ^{    // a call leaves the sound set up for talking
                if (!PVCallNear()) [AVAudioSession.sharedInstance setCategory:AVAudioSessionCategoryPlayback error:nil];
                dispatch_async(dispatch_get_main_queue(), ^{ [movie.player play]; });
            });
            return;
        }
        PVListen *player = [[PVListen alloc] initWithFile:r.file name:r.name date:r.date canPlay:^BOOL{
            return !PVRecorder.shared.recording;
        }];
        PVPresentDetached(player,nil);
    }]];
    if (r.video)
        [s addAction:[UIAlertAction actionWithTitle:@"Lưu vào Ảnh" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            PVSaveLocalMovie(r.file,NO,^(BOOL ok, NSString *text) {
                dispatch_async(dispatch_get_main_queue(), ^{ [PVBookUI toast:text.length ? text : ok ? @"Đã lưu vào Ảnh" : @"Không lưu được"]; });
            });
        }]];
    [s addAction:[UIAlertAction actionWithTitle:@"Lưu vào Tệp" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        PVPresentDetached([[UIDocumentPickerViewController alloc] initForExportingURLs:@[ r.file ] asCopy:YES], nil);
    }]];
    [s addAction:[UIAlertAction actionWithTitle:@"Chia sẻ" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        PVShareFile(self,r.file);
    }]];
    [s addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        [PVRecorder.shared deleteRecording:r];
    }]];
    [s addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    s.popoverPresentationController.sourceView = [t cellForRowAtIndexPath:ip];
    [self presentViewController:s animated:YES completion:nil];
}
@end


#pragma mark - Auto reply

@interface PVAutoReplyController : UITableViewController
@end

@implementation PVAutoReplyController
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Tự trả lời khi vắng";
    self.view.tintColor = PVOrange();
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self.tableView reloadData]; }
- (NSUserDefaults *)d { return NSUserDefaults.standardUserDefaults; }
- (NSArray *)rules { return [self.d arrayForKey:PVReplyKeyRules] ?: @[]; }

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 4; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    if (s == 0) return 7;
    if (s == 1) return self.rules.count + 1;
    if (s == 2) return 2;
    return MAX(1, (NSInteger)PVAutoReply.shared.recentLog.count);
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return @[ @"Cài đặt", @"Trả lời theo từ khoá", @"Thử", @"Hoạt động gần đây" ][s];
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s == 0) return @"Trả lời tin 1-1 ngay khi Zalo xuống nền (bấm nút Home hoặc vuốt về màn hình chính), không cần chờ. Đừng vuốt tắt Zalo trong đa nhiệm, khởi động lại máy cũng phải mở Zalo lại. Trong lúc đó bạn bè có thể thấy bạn đang hoạt động. Mỗi người một lần trong khoảng chờ, không trả lời nhóm. Hao pin hơn; nhạc ở app khác vẫn phát bình thường.";
    if (s == 1) return @"Mỗi câu có từ khoá riêng, gửi kèm được ảnh, video, tệp và tắt riêng được. Một tin khớp nhiều câu thì chỉ gửi câu khớp sát nhất.";
    return nil;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.textLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    c.textLabel.numberOfLines = 0;
    c.detailTextLabel.font = [UIFont systemFontOfSize:15];
    c.detailTextLabel.numberOfLines = 0;
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    if (ip.section == 0 && ip.row == 0) {
        UISwitch *sw = [UISwitch new];
        sw.onTintColor = PVOrange();
        sw.on = [self.d boolForKey:PVReplyKeyEnabled];
        [sw addTarget:self action:@selector(toggle:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.text = @"Tự trả lời khi vắng";
        c.imageView.image = PVTile(@"arrowshape.turn.up.left.fill");
    } else if (ip.section == 0 && ip.row == 1) {
        c.textLabel.text = @"Tin vắng mặt";
        c.detailTextLabel.text = [self.d stringForKey:PVReplyKeyAway];
        c.imageView.image = PVTile(@"text.bubble.fill");
    } else if (ip.section == 0 && ip.row == 4) {
        c.textLabel.text = @"Giờ làm việc";
        c.detailTextLabel.text = PVBizHoursSummary();
        c.imageView.image = PVTile(@"clock.fill");
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (ip.section == 0 && ip.row == 5) {
        UISwitch *sw = [UISwitch new];
        sw.onTintColor = PVOrange();
        sw.on = [self.d boolForKey:PVReplyKeyOnlyRules];
        [sw addTarget:self action:@selector(toggleOnlyRules:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.text = @"Chỉ trả lời khi khớp từ khoá";
        c.detailTextLabel.text = @"Tin không khớp thì im lặng, không gửi tin vắng mặt";
        c.imageView.image = PVTile(@"key.fill");
    } else if (ip.section == 0 && ip.row == 6) {
        c.textLabel.text = @"AI tự trả lời";
        c.detailTextLabel.text = PVAIAlone() ? @"Đang bật: tin không khớp từ khoá thì AI trả lời" : @"Đang tắt. Chạm để nối AI và bật";
        c.imageView.image = PVTile(@"sparkles");
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (ip.section == 0 && ip.row == 3) {
        UISwitch *sw = [UISwitch new];
        sw.onTintColor = PVOrange();
        sw.on = [self.d boolForKey:PVReplyKeyAlways];
        [sw addTarget:self action:@selector(toggleAlways:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.text = @"Trả lời cả khi đang mở Zalo";
        c.detailTextLabel.text = @"Bật để thử ngay hoặc để máy tự trả lời mọi lúc";
        c.imageView.image = PVTile(@"bolt.fill");
    } else if (ip.section == 0) {
        NSInteger m = [self.d integerForKey:PVReplyKeyCooldown];
        c.textLabel.text = @"Mỗi người chỉ trả lời 1 lần trong";
        c.detailTextLabel.text = m >= 60 ? [NSString stringWithFormat:@"%ld giờ", (long)m / 60] : [NSString stringWithFormat:@"%ld phút", (long)m];
        c.imageView.image = PVTile(@"timer");
    } else if (ip.section == 1) {
        if (ip.row == (NSInteger)self.rules.count) {
            c.textLabel.text = @"Thêm câu trả lời";
            c.textLabel.textColor = PVOrange();
            c.imageView.image = PVTile(@"plus.circle.fill");
        } else {
            NSDictionary *r = self.rules[ip.row];
            c.textLabel.text = r[@"keywords"];
            BOOL off = [r[@"off"] boolValue];
            NSString *files = PVReplyContents(r), *how = @[ @"", @"đúng hẳn", @"bắt đầu bằng" ][MIN(2, MAX(0, [r[@"match"] integerValue]))];
            NSMutableArray *more = [NSMutableArray array];
            if (off) [more addObject:@"Đang tắt"];
            if (how.length) [more addObject:[@"Khớp " stringByAppendingString:how]];
            if (files.length) [more addObject:[@"Kèm " stringByAppendingString:files]];
            NSString *say = PVReplyText(r), *extra = [more componentsJoinedByString:@" · "];
            c.detailTextLabel.text = say.length && extra.length ? [NSString stringWithFormat:@"%@\n%@", say, extra] : say.length ? say : extra;
            c.imageView.image = PVTile(@"key.fill");
            c.imageView.alpha = off ? .4 : 1; c.textLabel.textColor = off ? UIColor.secondaryLabelColor : UIColor.labelColor;
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
    } else if (ip.section == 2 && ip.row == 1) {
        c.textLabel.text = @"Gửi thử tin vắng mặt vào chat đang mở";
        c.detailTextLabel.text = PVChat.threadId.length ? [@"Gửi cho: " stringByAppendingString:PVChat.displayName ?: @"chat này"] : @"Mở một cuộc trò chuyện trước rồi vào lại đây";
        c.imageView.image = PVTile(@"paperplane.fill");
    } else if (ip.section == 2) {
        c.textLabel.text = @"Thử với một tin nhắn";
        c.detailTextLabel.text = @"Gõ thử tin của khách để xem câu sẽ được gửi";
        c.imageView.image = PVTile(@"play.circle.fill");
    } else {
        NSArray *log = PVAutoReply.shared.recentLog;
        c.textLabel.font = [UIFont systemFontOfSize:15];
        c.textLabel.text = log.count ? log[ip.row] : @"Chưa có hoạt động";
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    c.imageView.tintColor = PVOrange();
    return c;
}

- (void)toggleOnlyRules:(UISwitch *)sw { [self.d setBool:sw.on forKey:PVReplyKeyOnlyRules]; }
- (void)toggleAlways:(UISwitch *)sw { [self.d setBool:sw.on forKey:PVReplyKeyAlways]; if (sw.on) [PVAutoReply.shared forgetReplied]; }

- (void)toggle:(UISwitch *)sw {
    if (!sw.on) { PVStopReply(); return; }
    PVAskReply(self, ^(BOOL on) { [sw setOn:on animated:YES]; [self.tableView reloadData]; });
}

- (void)editWithTitle:(NSString *)title fields:(NSArray<NSString *> *)values placeholders:(NSArray<NSString *> *)ph done:(void (^)(NSArray<NSString *> *))done {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleAlert];
    for (NSUInteger i = 0; i < values.count; i++) {
        [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.text = values[i]; f.placeholder = ph[i]; f.font = [UIFont systemFontOfSize:17]; }];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSMutableArray *out = [NSMutableArray array];
        for (UITextField *f in a.textFields) [out addObject:[f.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @""];
        done(out);
        [self.tableView reloadData];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0 && ip.row == 6) {
        [self.navigationController pushViewController:PVAIController() animated:YES];
    } else if (ip.section == 0 && ip.row == 4) {
        [self.navigationController pushViewController:[PVBizPlus hoursController] animated:YES];
    } else if (ip.section == 0 && ip.row == 1) {
        [self editWithTitle:@"Tin vắng mặt" fields:@[ [self.d stringForKey:PVReplyKeyAway] ?: @"" ] placeholders:@[ @"Nội dung" ] done:^(NSArray *v) {
            if ([v[0] length]) [self.d setObject:v[0] forKey:PVReplyKeyAway];
        }];
    } else if (ip.section == 0 && ip.row == 2) {
        UIAlertController *s = [UIAlertController alertControllerWithTitle:@"Khoảng chờ cho mỗi người" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        for (NSNumber *m in @[ @30, @60, @120, @360, @1440 ]) {
            NSString *label = m.integerValue >= 60 ? [NSString stringWithFormat:@"%ld giờ", (long)m.integerValue / 60] : @"30 phút";
            [s addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
                [self.d setInteger:m.integerValue forKey:PVReplyKeyCooldown]; [self.tableView reloadData];
            }]];
        }
        [s addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
        s.popoverPresentationController.sourceView = [t cellForRowAtIndexPath:ip];
        [self presentViewController:s animated:YES completion:nil];
    } else if (ip.section == 1) {
        BOOL adding = ip.row == (NSInteger)self.rules.count;
        NSDictionary *old = adding ? nil : self.rules[ip.row];
        __weak typeof(self) weak = self;
        [self.navigationController pushViewController:PVReplyEditor(old, ^(NSDictionary *rule) {
            typeof(self) me = weak; if (!me) return;
            NSMutableArray *rules = [me.rules mutableCopy];
            NSUInteger at = old ? [rules indexOfObject:old] : NSNotFound;      // the list may have changed meanwhile
            if (rule && at == NSNotFound) [rules addObject:rule];
            else if (rule) rules[at] = rule;
            else if (at != NSNotFound) [rules removeObjectAtIndex:at];
            [me.d setObject:rules forKey:PVReplyKeyRules];
            PVReplyTidy(rules);
        }) animated:YES];
    } else if (ip.section == 2 && ip.row == 1) {
        NSString *thread = PVChat.threadId;
        if (!thread.length) { [PVBookUI toast:@"Mở một cuộc trò chuyện trước"]; return; }
        [PVAutoReply.shared note:[NSString stringWithFormat:@"gửi thử cho %@", PVChat.displayName ?: thread]];
        BOOL ok = [PVAutoReply.shared sendText:[self.d stringForKey:PVReplyKeyAway] toThread:thread group:PVChat.isGroup];
        [PVBookUI toast:ok ? @"Đã gửi thử, xem trong chat" : @"Không gửi được, xem Hoạt động gần đây"];
        [self.tableView reloadData];
    } else if (ip.section == 2) {
        [self editWithTitle:@"Khách nhắn gì?" fields:@[ @"" ] placeholders:@[ @"Ví dụ: shop ơi áo này bao nhiêu" ] done:^(NSArray *v) {
            UIAlertController *res = [UIAlertController alertControllerWithTitle:@"Sẽ trả lời" message:[PVAutoReply.shared replyForText:v[0]] preferredStyle:UIAlertControllerStyleAlert];
            [res addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:res animated:YES completion:nil];
        }];
    }
}

- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip {
    return ip.section == 1 && ip.row < (NSInteger)self.rules.count;
}
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
    NSMutableArray *rules = [self.rules mutableCopy];
    [rules removeObjectAtIndex:ip.row];
    [self.d setObject:rules forKey:PVReplyKeyRules];
    PVReplyTidy(rules);
    [t reloadData];
}
@end

#pragma mark - Root menu

// Who made this, where to ask, the licence.
@interface PVAboutController : PVMenuController
@end
@implementation PVAboutController
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Giới thiệu"; }
- (NSArray<PVMenuSection *> *)sections {
    PVMenuItem *(^link)(NSString *, NSString *, PVTone, NSString *, NSString *) = ^(NSString *title, NSString *symbol, PVTone tone, NSString *detail, NSString *url) {
        PVMenuItem *i = [PVMenuItem row:title symbol:symbol tone:tone value:nil tap:^(UIView *from) {
            [UIApplication.sharedApplication openURL:[NSURL URLWithString:url] options:@{} completionHandler:nil];
        }];
        i.detail = detail;
        return i;
    };
    return @[ [PVMenuSection title:[@"Zalỏ Business " stringByAppendingString:PVVersion()] style:PVMenuRows items:@[
        link(@"Kênh Telegram iOSVN", @"paperplane.fill", PVToneBlue, @"Hỏi đáp, báo lỗi, bản mới", @"https://t.me/ioscrackvn"),
        link(@"Trang iOSVN", @"globe", PVToneGreen, @"iosvn.com.vn", @"https://iosvn.com.vn"),
        link(@"Mã nguồn", @"chevron.left.forwardslash.chevron.right", PVToneGray, @"github.com/iOSVNNews/Zalo-PV", @"https://github.com/iOSVNNews/Zalo-PV"),
    ] footer:@"Bản quyền © 2026 iOSVN (iosvn.com.vn). Phần mềm tự do theo giấy phép GNU GPL v3. Zalo là thương hiệu của VNG; Zalỏ Business không liên kết với VNG."] ];
}
@end

// The orange buttons that lead here.
@interface PVButtonsController : PVMenuController
@end
@implementation PVButtonsController
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Nút mở nhanh"; }
- (NSArray<PVMenuSection *> *)sections {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    return @[ [PVMenuSection title:nil style:PVMenuRows items:@[
        [PVMenuItem toggle:@"Nút cam trong khung chat" symbol:@"briefcase.fill" tone:PVToneOrange detail:@"Gửi mẫu, lưu khách. Kéo để đổi chỗ" isOn:^BOOL{ return [d boolForKey:PVBizKeyFloatButton]; } flip:^(BOOL on) {
            [d setBool:on forKey:PVBizKeyFloatButton];
            if (PVChat.current) [PVBookUI attachFloatButtonTo:PVChat.current];
        }],
        [PVMenuItem toggle:@"Nút ở tab Cá nhân" symbol:@"gearshape.fill" tone:PVToneOrange detail:@"Gồm cả thẻ trong Cài đặt của Zalo" isOn:^BOOL{ return [d boolForKey:PVBizKeyQuickButton]; } flip:^(BOOL on) {
            [d setBool:on forKey:PVBizKeyQuickButton];
            [NSNotificationCenter.defaultCenter postNotificationName:PVBizQuickButtonChanged object:nil];
        }],
    ] footer:@"Lúc nào cũng mở được menu này bằng cách giữ lâu thanh tab, hoặc chạm 2 lần bằng 3 ngón."] ];
}
@end

NSString *PVSafeLog(void) {
    NSString *raw = PVLogText();
    // Zalo's extensions (notifications, sharing) log through the
    // compat layer into the shared container it maps the App Group to.
    NSURL *grp = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:@"group.vn.com.vng.zingalo"];
    NSString *ext = grp ? PVLogRead([grp.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"zalopv-compat.log"]) : nil;
    if (ext.length) raw = [(raw ?: @"") stringByAppendingString:ext];
    return [[PVLessOfIt(PVPublicDiagnostics(raw)) stringByAppendingString:[PVXUIDump() stringByAppendingString:PVXButtonDump()]] stringByAppendingString:PVUNoticeReport()];
}

@interface PVRootController : PVMenuController
@end
@implementation PVRootController { BOOL _chat, _readingLog; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Zalỏ Business";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
    _chat = PVChat.current != nil && PVChat.threadId.length > 0;
}
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)viewWillAppear:(BOOL)a {
    [super viewWillAppear:a];
    self.tableView.tableHeaderView = PVStyleProfileHeader(self.tableView.bounds.size.width);
}
- (void)viewWillDisappear:(BOOL)a { [super viewWillDisappear:a]; PVStyleStopPreview(); }
- (void)refreshSoon { dispatch_async(dispatch_get_main_queue(), ^{ [self refresh]; }); }

// What people switch most, on tiles large enough to hit without looking twice.
- (NSArray<PVMenuItem *> *)tiles {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    __weak typeof(self) weak = self;
    return @[
        [PVMenuItem toggle:@"Chống thu hồi" symbol:@"arrow.uturn.backward" tone:PVToneOrange detail:nil isOn:^BOOL{ return PVAntiRecall.shared.enabled; } flip:^(BOOL on) {
            [d setBool:on forKey:PVRecallKeyEnabled]; PVUWriteOptions();
        }],
        [PVMenuItem toggle:@"Chặn quảng cáo" symbol:@"nosign" tone:PVToneGreen detail:nil isOn:^BOOL{ return PVMedia.shared.blockAds; } flip:^(BOOL on) {
            [d setBool:on forKey:PVAdsKeyBlock]; PVUWriteOptions();
        }],
        [PVMenuItem toggle:@"Ẩn \"Đã xem\"" symbol:@"eye.slash.fill" tone:PVTonePurple detail:nil isOn:^BOOL{ return PVXGhost(); } flip:^(BOOL on) {
            [d setBool:on forKey:@"pvx.ghost"];
        }],
        [PVMenuItem toggle:@"Tự trả lời" symbol:@"arrowshape.turn.up.left.fill" tone:PVToneBlue detail:nil isOn:^BOOL{ return [d boolForKey:PVReplyKeyEnabled]; } flip:^(BOOL on) {
            if (!on) { PVStopReply(); [weak refreshSoon]; }
            else if (weak) PVAskReply(weak, ^(BOOL yes) { [weak refreshSoon]; });
        }],
        [PVMenuItem toggle:@"Ghi âm cuộc gọi" symbol:@"record.circle.fill" tone:PVToneRed detail:nil isOn:^BOOL{ return [d boolForKey:PVRecKeyEnabled]; } flip:^(BOOL on) {
            if (!on) [d setBool:NO forKey:PVRecKeyEnabled];
            else if (weak) PVAskRecord(weak, ^(BOOL yes) { [weak refreshSoon]; });
        }],
        [PVMenuItem toggle:@"Ghi hình cuộc gọi video" symbol:@"video.fill" tone:PVToneRed detail:nil isOn:^BOOL{ return [d boolForKey:PVRecKeyVideo]; } flip:^(BOOL on) {
            if (!on) [d setBool:NO forKey:PVRecKeyVideo];
            else if (weak) PVAskFilm(weak, ^(BOOL yes) { [weak refreshSoon]; });
        }],
        [PVMenuItem toggle:@"Gọi Zalo không lẫn Messenger" symbol:@"phone.arrow.down.left.fill" tone:PVToneGreen detail:PVCallsShareName() ? @"Chuông trong Zalo, không hiện màn hình gọi của iPhone" : @"Máy này không cần: Zalo ký tên riêng" isOn:^BOOL{ return PVCallsShareName() && (![d objectForKey:PVOwnCallsKey] || [d boolForKey:PVOwnCallsKey]); } flip:^(BOOL on) {
            [d setBool:on forKey:PVOwnCallsKey];
        }],
        [PVMenuItem toggle:@"Giữ chạy nền (tốn pin)" symbol:@"moon.zzz.fill" tone:PVToneTeal detail:nil isOn:^BOOL{ return [d boolForKey:PVNotifyKeyBackground]; } flip:^(BOOL on) {
            [d setBool:on forKey:PVNotifyKeyBackground];
            if (on) [UNUserNotificationCenter.currentNotificationCenter requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound | UNAuthorizationOptionBadge completionHandler:^(BOOL g, NSError *e) {
                [PVAutoReply checkPermission];
            }];
        }],
    ];
}
static NSString *PVCount(NSUInteger n, NSString *unit) { return n ? [NSString stringWithFormat:@"%lu %@", (unsigned long)n, unit] : nil; }
- (NSArray<PVMenuSection *> *)sections {
    __weak typeof(self) weak = self;
    PVMenuItem *(^go)(NSString *, NSString *, PVTone, NSString *, UIViewController *(^)(void)) = ^(NSString *title, NSString *symbol, PVTone tone, NSString *value, UIViewController *(^page)(void)) {
        return [PVMenuItem row:title symbol:symbol tone:tone value:value tap:^(UIView *from) { [weak open:page()]; }];
    };
    NSUInteger products = PVBizPlus.productCount;
    NSMutableArray *all = [NSMutableArray array];
    if (_chat) {
        NSDictionary *cust = [PVBook.shared customerForZid:PVChat.threadId];
        NSMutableArray *now = [NSMutableArray arrayWithObjects:
            go(@"Gửi mẫu", @"text.bubble.fill", PVToneBlue, nil, ^{ return [PVBookUI templatesControllerPicking:YES]; }),
            go(@"Gửi sản phẩm", @"shippingbox.fill", PVToneTeal, nil, ^{ return [PVBizPlus catalogControllerPicking:YES]; }), nil];
        UIViewController *chat = PVChat.current;
        if (chat) {
            __weak UIViewController *target = chat;
            [now insertObject:[PVMenuItem row:@"Gửi ảnh gốc" symbol:@"photo.on.rectangle.angled" tone:PVToneBlue value:@"dạng tệp" tap:^(UIView *from) {
                [weak dismissViewControllerAnimated:YES completion:^{ if (target) [PVOriginal offerFrom:target]; }];
            }] atIndex:0];
        }
        if ([PVVoice canSendFrom:chat]) {
            __weak UIViewController *open = chat;
            [now insertObject:[PVMenuItem row:@"Gửi giọng nói" symbol:@"waveform" tone:PVTonePink value:@"video, nhạc" tap:^(UIView *from) {
                [weak dismissViewControllerAnimated:YES completion:^{ if (open) [PVVoice offerFrom:open]; }];
            }] atIndex:0];
        }
        NSString *verb = PVChat.isGroup ? nil : PVOAVerb(PVChat.threadId), *oa = PVChat.threadId, *oaName = PVChat.displayName;
        if (verb) [now insertObject:[PVMenuItem row:verb symbol:@"nosign" tone:PVToneRed value:nil tap:^(UIView *from) {
            [weak dismissViewControllerAnimated:YES completion:^{ PVOAFlip(oa, oaName); }];
        }] atIndex:0];
        if (PVAIState() && !PVChat.isGroup) [now insertObject:[PVMenuItem row:@"Học từ chat này" symbol:@"brain.head.profile" tone:PVTonePurple value:nil tap:^(UIView *from) {
            [weak dismissViewControllerAnimated:YES completion:^{ PVAILearnFromChat(); }];
        }] atIndex:0];
        if (!verb || PVAIState()) [now insertObject:[PVMenuItem row:@"AI soạn trả lời" symbol:@"sparkles" tone:PVTonePurple value:nil tap:^(UIView *from) {
            [weak dismissViewControllerAnimated:YES completion:^{ PVAIWrite(nil); }];
        }] atIndex:0];
        PVMenuItem *lock = PVLockItem();
        if (lock) {
            void (^flip)(UIView *) = lock.tap;
            lock.tap = ^(UIView *from) { [weak dismissViewControllerAnimated:YES completion:^{ flip(nil); }]; };
            [now addObject:lock];
        }
        if (!PVChat.isGroup) [now addObject:go(cust ? @"Hồ sơ khách" : @"Lưu khách", cust ? @"person.text.rectangle.fill" : @"person.badge.plus", PVToneOrange, nil, ^{ return [PVBookUI controllerForCurrentChat]; })];
        [all addObject:[PVMenuSection title:[@"Đang chat: " stringByAppendingString:PVChat.displayName ?: @""] style:PVMenuShortcuts items:now footer:nil]];
    }
    PVAccountsWarm();
    NSUInteger signedIn = PVAccountCount();
    PVMenuItem *change = [PVMenuItem row:@"Đổi tài khoản Zalo" symbol:@"person.2.circle.fill" tone:PVToneBlue
        value:signedIn > 1 ? [NSString stringWithFormat:@"%lu tài khoản", (unsigned long)signedIn] : nil
        tap:^(UIView *from) { PVAccountsPresent(weak); }];
    NSArray *news = PVHelpNews(self);
    if (news.count) [all insertObject:[PVMenuSection title:nil style:PVMenuRows items:news footer:nil] atIndex:0];
    [all addObject:[PVMenuSection title:nil style:PVMenuRows items:@[ change, go(@"Hỏi đáp", @"questionmark.bubble.fill", PVToneOrange, nil, ^{ return PVHelpController(); }) ] footer:nil]];
    [all addObject:[PVMenuSection title:@"Bật tắt nhanh" style:PVMenuTiles items:[self tiles] footer:nil]];
    [all addObject:[PVMenuSection title:@"Bán hàng" style:PVMenuShortcuts items:@[
        go(@"Sổ khách", @"person.2.fill", PVToneOrange, PVCount(PVBook.shared.customers.count, @"khách"), ^{ return [PVBookUI customersController]; }),
        go(@"Mẫu trả lời", @"text.bubble.fill", PVToneBlue, PVCount(PVBook.shared.templates.count, @"mẫu"), ^{ return [PVBookUI templatesControllerPicking:NO]; }),
        go(@"Sản phẩm", @"shippingbox.fill", PVToneTeal, PVCount(products, @"món"), ^{ return [PVBizPlus catalogControllerPicking:NO]; }),
        go(@"Lịch hẹn", @"calendar", PVToneRed, PVCount(PVBook.shared.upcomingAppointments.count, @"lịch"), ^{ return [PVBookUI appointmentsController]; }),
        go(@"Gửi theo nhãn", @"megaphone.fill", PVTonePurple, nil, ^{ return [PVBizPlus broadcastController]; }),
        go(@"Thống kê", @"chart.bar.fill", PVToneGreen, nil, ^{ return [PVBizPlus statsController]; }),
    ] footer:nil]];
    [all addObject:[PVMenuSection title:@"Tin nhắn và cuộc gọi" style:PVMenuRows items:@[
        go(@"Tin đã bị thu hồi", @"tray.full.fill", PVToneOrange, PVCount(PVAntiRecall.shared.records.count, @"tin"), ^{ return [PVAntiRecall archiveController]; }),
        go(@"Cài đặt tự trả lời", @"arrowshape.turn.up.left.fill", PVToneBlue, nil, ^UIViewController *{ return [PVAutoReplyController new]; }),
        go(@"Trợ lý AI", @"sparkles", PVTonePurple, PVAIState(), ^{ return PVAIController(); }),
        go(@"Dịch tin nhắn", @"character.bubble.fill", PVToneTeal, nil, ^{ return PVTranslateController(); }),
        go(@"Bản ghi âm cuộc gọi", @"waveform", PVToneRed, nil, ^UIViewController *{ return [PVRecordsController new]; }),
        go(@"Tải ảnh, video, Story", @"arrow.down.circle.fill", PVToneGreen, PVCount(PVMedia.shared.recentVideos.count, @"video"), ^{ return [PVMedia videosController]; }),
    ] footer:nil]];
    [all addObject:[PVMenuSection title:@"Giao diện" style:PVMenuRows items:@[
        go(@"Hình nền và kính", @"photo.fill", PVToneBlue, nil, ^{ return PVXLookController(); }),
        go(@"Phông chữ và cỡ chữ", @"textformat.size", PVTonePink, PVFontCurrentName(), ^{ return PVFontPicker(); }),
        go(@"Nhạc chuông và cuộc gọi", @"music.note", PVTonePurple, nil, ^{ return PVStyleController(); }),
    ] footer:nil]];
    PVMenuItem *test = [PVMenuItem row:@"Gửi thử một thông báo" symbol:@"bell.fill" tone:PVToneTeal value:nil tap:^(UIView *from) {
        [PVAutoReply sendTestNotification:^(NSString *msg, BOOL ok) { [PVBookUI toast:msg]; }];
    }];
    PVMenuItem *log = [PVMenuItem row:@"Xuất nhật ký lỗi" symbol:@"doc.text.magnifyingglass" tone:PVToneGray value:nil tap:^(UIView *from) { [weak exportLog:from]; }];
    test.leaves = log.leaves = NO;
    [all addObject:[PVMenuSection title:@"Riêng tư và dữ liệu" style:PVMenuRows items:@[
        go(@"Riêng tư", @"lock.fill", PVTonePurple, nil, ^{ return PVXPrivacyController(); }),
        go(@"Quảng cáo từ OA", @"nosign", PVToneRed, nil, ^{ return PVOAController(); }),
        go(@"Sao lưu và khôi phục", @"archivebox.fill", PVToneGreen, nil, ^{ return PVXBackupController(); }),
        go(@"Dọn bộ nhớ đệm", @"trash.fill", PVToneOrange, nil, ^{ return PVCleanController(); }),
        go(@"Đặt lại mặc định", @"arrow.counterclockwise", PVToneRed, nil, ^{ return PVResetController(); }),
    ] footer:nil]];
    [all addObject:[PVMenuSection title:@"Khác" style:PVMenuRows items:@[
        go(@"Lịch âm", @"moon.stars.fill", PVToneRed, PVLunarToday(), ^{ return PVLunarController(); }),
        go(@"Nút mở nhanh", @"hand.tap.fill", PVToneOrange, nil, ^UIViewController *{ return [PVButtonsController new]; }),
        test, go(@"Gửi báo lỗi cho iOSVN", @"paperplane.fill", PVToneBlue, nil, ^{ return PVReportController(); }), log,
        go(@"Giới thiệu", @"info", PVToneGray, PVVersion(), ^UIViewController *{ return [PVAboutController new]; }),
    ] footer:@"Mở lại màn hình này: giữ lâu thanh tab. Giữ ở tab Cá nhân thì ra bảng đổi tài khoản."]];
    return all;
}
- (void)exportLog:(UIView *)from {
    if (_readingLog) return;
    _readingLog = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        @autoreleasepool {
            NSString *safe = PVSafeLog();
            dispatch_async(dispatch_get_main_queue(), ^{
                self->_readingLog = NO;
                if (!self.viewIfLoaded.window || self.presentedViewController ||
                    self.navigationController.topViewController != self ||
                    UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
                if (!safe.length) { [PVBookUI toast:@"Chưa có sự kiện để xuất"]; return; }
                PVXWatchScreens();
                UIAlertController *s = [UIAlertController alertControllerWithTitle:@"Xuất nhật ký lỗi"
                    message:@"Lỗi về hình ảnh: mở lại màn hình bị lỗi trong 10 phút tới rồi xuất thêm một lần, nhật ký sẽ có cả cấu trúc màn hình."
                    preferredStyle:UIAlertControllerStyleActionSheet];
                [s addAction:[UIAlertAction actionWithTitle:@"Chia sẻ tệp…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
                    PVExportLog(self,safe,NO);
                }]];
                [s addAction:[UIAlertAction actionWithTitle:@"Chép nhật ký" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
                    [UIPasteboard.generalPasteboard setItems:@[@{@"public.utf8-plain-text":safe}]
                        options:@{UIPasteboardOptionLocalOnly:@YES,UIPasteboardOptionExpirationDate:[NSDate dateWithTimeIntervalSinceNow:180]}];
                    [PVBookUI toast:@"Đã chép. Dán trong vòng 3 phút."];
                }]];
                [s addAction:[UIAlertAction actionWithTitle:@"Lưu vào Tệp" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
                    PVExportLog(self,safe,YES);
                }]];
                [s addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
                PVPresentDetached(s,from);
            });
        }
    });
}
@end

// The pages an answer of Hỏi đáp may lead to; remote/ky.js reads the names here.
UIViewController *PVPageNamed(NSString *name, NSString **title) {
    static NSDictionary<NSString *, NSArray *> *pages; static dispatch_once_t once;
    dispatch_once(&once, ^{ pages = @{
        @"sao-luu": @[ @"Sao lưu và khôi phục", ^{ return PVXBackupController(); } ],
        @"quang-cao-oa": @[ @"Quảng cáo từ OA", ^UIViewController *{ return PVOAController(); } ],
        @"google-drive": @[ @"Google Drive", ^UIViewController *{ return PVDriveController(); } ],
        @"rieng-tu": @[ @"Riêng tư", ^{ return PVXPrivacyController(); } ],
        @"giao-dien": @[ @"Hình nền và kính", ^{ return PVXLookController(); } ],
        @"phong-chu": @[ @"Phông chữ và cỡ chữ", ^{ return PVFontPicker(); } ],
        @"am-thanh": @[ @"Nhạc chuông và cuộc gọi", ^{ return PVStyleController(); } ],
        @"tu-tra-loi": @[ @"Cài đặt tự trả lời", ^UIViewController *{ return [PVAutoReplyController new]; } ],
        @"tro-ly-ai": @[ @"Trợ lý AI", ^{ return PVAIController(); } ],
        @"dich": @[ @"Dịch tin nhắn", ^{ return PVTranslateController(); } ],
        @"thu-hoi": @[ @"Tin đã bị thu hồi", ^{ return [PVAntiRecall archiveController]; } ],
        @"ghi-am": @[ @"Bản ghi âm cuộc gọi", ^UIViewController *{ return [PVRecordsController new]; } ],
        @"tai-ve": @[ @"Tải ảnh, video, Story", ^{ return [PVMedia videosController]; } ],
        @"don-dep": @[ @"Dọn bộ nhớ đệm", ^{ return PVCleanController(); } ],
        @"so-khach": @[ @"Sổ khách", ^{ return [PVBookUI customersController]; } ],
        @"mau": @[ @"Mẫu trả lời", ^{ return [PVBookUI templatesControllerPicking:NO]; } ],
        @"gui-nhan": @[ @"Gửi theo nhãn", ^{ return [PVBizPlus broadcastController]; } ],
        @"nut-mo": @[ @"Nút mở nhanh", ^UIViewController *{ return [PVButtonsController new]; } ],
        @"dat-lai": @[ @"Đặt lại mặc định", ^{ return PVResetController(); } ],
        @"bao-loi": @[ @"Báo lỗi", ^{ return PVReportController(); } ],
    }; });
    NSArray *page = [name isKindOfClass:NSString.class] ? pages[name] : nil;
    if (!page) return nil;
    if (title) *title = page[0];
    return ((UIViewController *(^)(void))page[1])();
}

#pragma mark - Recording pill

@interface PVPillWindow : UIWindow
@end
@implementation PVPillWindow
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
    UIView *v = [super hitTest:p withEvent:e];
    return v == self || v == self.rootViewController.view ? nil : v; // let touches through except on the pill
}
@end

/// A small dark capsule: a red dot that breathes and the time. It says what it
/// is for three seconds, then keeps out of the way of the call screen.
@interface PVRecPill : UIControl
- (void)showReady;                   // nothing is recorded yet, a touch starts it
- (void)showSeconds:(int)seconds;
@end
@implementation PVRecPill { UIView *_dot; UILabel *_text; }
- (instancetype)init {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    self.backgroundColor = [UIColor colorWithWhite:0.07 alpha:0.82];
    self.layer.cornerRadius = 15;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.borderWidth = 0.5;
    self.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.18].CGColor;
    _dot = [UIView new];
    _dot.backgroundColor = [UIColor colorWithRed:1 green:0.27 blue:0.23 alpha:1];
    _dot.layer.cornerRadius = 4.5;
    _text = [UILabel new];
    _text.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightSemibold];
    _text.textColor = UIColor.whiteColor;
    for (UIView *v in @[ _dot, _text ]) {
        v.userInteractionEnabled = NO;
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:v];
    }
    [NSLayoutConstraint activateConstraints:@[
        [self.heightAnchor constraintEqualToConstant:30],
        [_dot.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:11],
        [_dot.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_dot.widthAnchor constraintEqualToConstant:9], [_dot.heightAnchor constraintEqualToConstant:9],
        [_text.leadingAnchor constraintEqualToAnchor:_dot.trailingAnchor constant:7],
        [_text.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-12],
        [_text.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    ]];
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    BOOL glass = PVXGlassPill(self, 15);
    self.backgroundColor = glass ? UIColor.clearColor : [UIColor colorWithWhite:0.07 alpha:0.82];
    self.layer.borderWidth = glass ? 0 : 0.5;
}
- (void)didMoveToWindow {
    [super didMoveToWindow];
    [_dot.layer removeAllAnimations];
    if (!self.window || UIAccessibilityIsReduceMotionEnabled()) return;
    CABasicAnimation *breathe = [CABasicAnimation animationWithKeyPath:@"opacity"];
    breathe.fromValue = @1; breathe.toValue = @0.35; breathe.duration = 0.9;
    breathe.autoreverses = YES; breathe.repeatCount = HUGE_VALF; breathe.removedOnCompletion = NO;
    [_dot.layer addAnimation:breathe forKey:@"breathe"];
}
// Small to look at, still easy to hit.
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)e { return CGRectContainsPoint(CGRectInset(self.bounds, -12, -9), p); }
- (void)setHighlighted:(BOOL)on { [super setHighlighted:on]; self.alpha = on ? 0.6 : 1; }
- (void)showReady {
    [_dot.layer removeAllAnimations];
    _text.text = PVRecorder.shared.starting ? @"Đang mở…" : @"Ghi";
    self.accessibilityLabel = @"Ghi cuộc gọi này từ bây giờ";
}
- (void)showSeconds:(int)s {
    NSString *time = s >= 3600 ? [NSString stringWithFormat:@"%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60]
                               : [NSString stringWithFormat:@"%d:%02d", s / 60, s % 60];
    BOOL film = PVRecorder.shared.filming;
    _text.text = s < 3 ? (film ? @"Đang ghi hình" : @"Đang ghi âm") : film ? [@"Hình " stringByAppendingString:time] : time;
    self.accessibilityLabel = [film ? @"Đang ghi hình cuộc gọi, " : @"Đang ghi âm cuộc gọi, " stringByAppendingString:time];
}
@end

@implementation PVCallUI {
    PVPillWindow *_pill;
    PVRecPill *_label;
    NSTimer *_tick;
    NSLayoutConstraint *_top;
    BOOL _offers;                                // the pill stands for "start", not for a recording
}

+ (instancetype)shared {
    static PVCallUI *u; static dispatch_once_t once;
    dispatch_once(&once, ^{ u = [PVCallUI new]; });
    return u;
}

- (void)start {
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refresh) name:PVRecorderDidChange object:nil];
}

+ (void)openList {
    UIViewController *top = PVTopController();
    if (!top || ([top isKindOfClass:UINavigationController.class] &&
        [((UINavigationController *)top).viewControllers.firstObject isKindOfClass:PVRootController.class])) return;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[PVRootController new]];
    if (top.transitionCoordinator || top.isBeingDismissed || [top isKindOfClass:UIActivityViewController.class] ||
        [top isKindOfClass:UIAlertController.class] || [top isKindOfClass:UIDocumentPickerViewController.class]) return;
    [top presentViewController:nav animated:!UIAccessibilityIsReduceMotionEnabled() completion:nil];
}

- (void)refresh {
    BOOL offers = PVRecorder.shared.ready || PVRecorder.shared.starting;
    if (_pill && offers != _offers) [self hidePill];
    _offers = offers;
    if (PVRecorder.shared.heard || offers) { [self showPill]; [self tick]; } else [self hidePill];
}

- (void)showPill {
    if (_pill) return;
    UIWindowScene *scene = PVActiveScene();
    if (!scene) return;
    _pill = [[PVPillWindow alloc] initWithWindowScene:scene];
    _pill.windowLevel = UIWindowLevelAlert + 10;
    _pill.backgroundColor = UIColor.clearColor;
    UIViewController *root = [UIViewController new];
    root.view.backgroundColor = UIColor.clearColor;
    _pill.rootViewController = root;

    _label = [PVRecPill new];
    _label.translatesAutoresizingMaskIntoConstraints = NO;
    [_label addTarget:self action:@selector(pillTapped) forControlEvents:UIControlEventTouchUpInside];
    [root.view addSubview:_label];
    [NSLayoutConstraint activateConstraints:@[
        [_label.centerXAnchor constraintEqualToAnchor:root.view.centerXAnchor],
        _top = [_label.topAnchor constraintEqualToAnchor:root.view.safeAreaLayoutGuide.topAnchor constant:PVStyleCallPageShown() ? 62 : 2],
    ]];
    _pill.hidden = NO;
    [self tick];
    _tick = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(tick) userInfo:nil repeats:YES];
}

// On the call page Zalo has its name and "HD" at the top: below those, above the picture.
- (void)stepAside {
    CGFloat want = PVStyleCallPageShown() ? 62 : 2;
    if (!_top || _top.constant == want) return;
    _top.constant = want;
    if (UIAccessibilityIsReduceMotionEnabled()) return;
    [UIView animateWithDuration:.25 animations:^{ [self->_pill.rootViewController.view layoutIfNeeded]; }];
}

- (void)tick {
    [self stepAside];
    if (_offers) { [_label showReady]; return; }
    [PVRecorder.shared filmIfVideo];
    NSDate *since = PVRecorder.shared.recordingSince;
    int s = since ? (int)-since.timeIntervalSinceNow : 0;
    [_label showSeconds:s];
}

- (void)hidePill {
    [_tick invalidate]; _tick = nil;
    _pill.hidden = YES; _pill = nil; _label = nil; _top = nil;
}

- (void)pillTapped {
    if (_offers) {
        if (PVRecorder.shared.starting) return;
        if (!PVCallHasVideo()) { [PVRecorder.shared recordNow:NO]; return; }
        UIAlertController *ask = [UIAlertController alertControllerWithTitle:@"Ghi từ bây giờ" message:@"Đầu bên kia nghe tiếng bíp báo." preferredStyle:UIAlertControllerStyleActionSheet];
        [ask addAction:[UIAlertAction actionWithTitle:@"Cả hình lẫn tiếng" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [PVRecorder.shared recordNow:YES]; }]];
        [ask addAction:[UIAlertAction actionWithTitle:@"Chỉ tiếng" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [PVRecorder.shared recordNow:NO]; }]];
        [ask addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        ask.popoverPresentationController.sourceView = _label;
        [PVTopController() presentViewController:ask animated:YES completion:nil];
        return;
    }
    UIAlertController *s = [UIAlertController alertControllerWithTitle:@"Đang ghi âm cuộc gọi" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    BOOL film = PVRecorder.shared.filming;
    if (film || PVCallHasVideo()) [s addAction:[UIAlertAction actionWithTitle:film ? @"Dừng ghi hình, vẫn ghi tiếng" : @"Ghi cả hình" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [PVRecorder.shared film:!film];
    }]];
    [s addAction:[UIAlertAction actionWithTitle:@"Dừng ghi cuộc này" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        [PVRecorder.shared stopCurrent];
    }]];
    [s addAction:[UIAlertAction actionWithTitle:@"Mở danh sách bản ghi" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [PVCallUI openList];
    }]];
    [s addAction:[UIAlertAction actionWithTitle:@"Tiếp tục ghi" style:UIAlertActionStyleCancel handler:nil]];
    s.popoverPresentationController.sourceView = _label;
    [PVTopController() presentViewController:s animated:YES completion:nil];
}
@end
