// SPDX-License-Identifier: GPL-3.0-or-later
// PVReply — see PVReply.h. Written for Zalỏ Business by iOSVN.
#import "PVReply.h"
#import "PVAutoReply.h"
#import "PVBizPlus.h"
#import "PVBook.h"
#import "PVBookUI.h"
#import "PVLog.h"
#import "PVTile.h"
#import <Photos/Photos.h>
#import <PhotosUI/PhotosUI.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/message.h>
#import <objc/runtime.h>

static const NSInteger kMostFiles = 5;
static const long long kMostBytes = 100LL << 20;

#pragma mark - Where they are kept

static NSURL *folder(void) {
    NSURL *docs = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *d = [docs URLByAppendingPathComponent:@"PVBusiness/reply-media" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:d withIntermediateDirectories:YES
        attributes:@{ NSFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication } error:nil];
    return d;
}
static NSString *word(NSDictionary *file, NSString *key) { id v = file[key]; return [v isKindOfClass:NSString.class] ? v : nil; }
static NSURL *place(NSDictionary *file) {      // <id>/<name>, both plain names
    NSString *ident = word(file, @"id"), *name = word(file, @"name");
    if (!ident.length || !name.length || [ident containsString:@"/"] || [name containsString:@"/"] || [ident hasPrefix:@"."] || [name hasPrefix:@"."]) return nil;
    return [[folder() URLByAppendingPathComponent:ident isDirectory:YES] URLByAppendingPathComponent:name];
}
static NSString *tidyName(NSString *raw) {
    NSCharacterSet *bad = [NSCharacterSet characterSetWithCharactersInString:@"/\\:\n\r\t"];
    NSString *n = [[raw.lastPathComponent componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@"_"];
    while ([n hasPrefix:@"."]) n = [n substringFromIndex:1];
    NSString *ext = n.pathExtension, *stem = n.stringByDeletingPathExtension;
    if (stem.length > 80) stem = [stem substringToIndex:[stem rangeOfComposedCharacterSequenceAtIndex:80].location];
    if (!stem.length) stem = @"tep";
    return ext.length && ext.length < 12 ? [stem stringByAppendingPathExtension:ext] : stem;
}
// Puts a copy in place. problem: why not, in words.
static NSDictionary *keep(NSURL *from, NSData *data, NSString *name, NSString *kind, NSString *asset, NSString **problem) {
    NSMutableDictionary *file = [@{ @"id": NSUUID.UUID.UUIDString, @"kind": kind, @"name": tidyName(name) } mutableCopy];
    if (asset.length) file[@"asset"] = asset;
    NSURL *to = place(file);
    NSFileManager *fm = NSFileManager.defaultManager;
    NSNumber *size = data ? @(data.length) : nil;
    if (!data) [from getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    if (size.longLongValue > kMostBytes) { *problem = @"Tệp lớn quá, tối đa 100 MB"; return nil; }
    [fm createDirectoryAtURL:to.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    BOOL ok = data ? [data writeToURL:to options:NSDataWritingAtomic error:nil] : [fm copyItemAtURL:from toURL:to error:nil];
    long long bytes = [[fm attributesOfItemAtPath:to.path error:nil] fileSize];
    if (!ok || bytes <= 0) { [fm removeItemAtURL:to.URLByDeletingLastPathComponent error:nil]; *problem = @"Không chép được tệp này"; return nil; }
    [fm setAttributes:@{ NSFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication } ofItemAtPath:to.path error:nil];
    file[@"bytes"] = @(bytes);
    return file;
}
static void drop(NSDictionary *file) {
    NSURL *at = place(file);
    if (at) [NSFileManager.defaultManager removeItemAtURL:at.URLByDeletingLastPathComponent error:nil];
}
void PVReplyTidy(NSArray *rules) {
    NSMutableSet *named = [NSMutableSet set];
    for (NSDictionary *rule in rules) for (NSDictionary *f in PVReplyFiles(rule)) if (word(f, @"id")) [named addObject:word(f, @"id")];
    NSURL *top = folder();
    for (NSString *n in [NSFileManager.defaultManager contentsOfDirectoryAtPath:top.path error:nil])
        if (![named containsObject:n]) [NSFileManager.defaultManager removeItemAtURL:[top URLByAppendingPathComponent:n] error:nil];
}
NSString *PVReplyContents(NSDictionary *rule) {
    NSInteger photos = 0, films = 0, files = 0;
    for (NSDictionary *f in PVReplyFiles(rule)) {
        if ([f[@"kind"] isEqual:@"photo"]) photos++; else if ([f[@"kind"] isEqual:@"video"]) films++; else files++;
    }
    NSMutableArray *all = [NSMutableArray array];
    if (photos) [all addObject:[NSString stringWithFormat:@"%ld ảnh", (long)photos]];
    if (films) [all addObject:[NSString stringWithFormat:@"%ld video", (long)films]];
    if (files) [all addObject:[NSString stringWithFormat:@"%ld tệp", (long)files]];
    return [all componentsJoinedByString:@", "];
}

#pragma mark - Sending

// Zalo's functions are called only while they still look as they did in 26.12.02.
static BOOL looks(Method m, const char *types) { const char *is = m ? method_getTypeEncoding(m) : NULL; return is && !strcmp(is, types); }
static id chats(void) {
    Class c = NSClassFromString(@"ChatDataManager");
    return [c respondsToSelector:@selector(shared)] ? ((id (*)(id, SEL))objc_msgSend)(c, @selector(shared)) : nil;
}
static BOOL sendFile(NSURL *at, NSString *thread, BOOL group) {
    SEL sel = NSSelectorFromString(@"handleSendFileAtURLs:toThreadId:isGroupCSC:referenceSrc:completion:");
    if (!looks(class_getInstanceMethod(NSClassFromString(@"ChatDataManager"), sel), "v52@0:8@16@24B32q36@?44")) return NO;
    id mgr = chats();
    if (!mgr) return NO;
    ((void (*)(id, SEL, id, id, BOOL, long long, id))objc_msgSend)(mgr, sel, @[ at ], thread, group, 0, ^(__unused id x) {});
    return YES;
}
// A film from the photo library goes as a film. Never asks for the library: nobody is there to answer.
static BOOL sendFilm(NSString *asset, NSString *thread, BOOL group) {
    PHAuthorizationStatus may = [PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelReadWrite];
    if (!asset.length || (may != PHAuthorizationStatusAuthorized && may != PHAuthorizationStatusLimited)) return NO;
    Class data = NSClassFromString(@"ChatDataManager"), item = NSClassFromString(@"ZAAssetsItem");
    SEL sel = NSSelectorFromString(@"sendMediaWithAssets:ownerId:toUserId:isSendToGroup:pickerQuality:fromPhotoScr:fromVideoScr:referenceSrc:completion:");
    SEL make = NSSelectorFromString(@"initWithPHAsset:"), who = NSSelectorFromString(@"userId");
    if (!looks(class_getClassMethod(data, sel), "v76@0:8@16@24@32B40q44i52i56q60@?68") || !looks(class_getInstanceMethod(item, make), "@24@0:8@16")) return NO;
    id mgr = chats(), me = [mgr respondsToSelector:who] ? ((id (*)(id, SEL))objc_msgSend)(mgr, who) : nil;
    PHAsset *film = [PHAsset fetchAssetsWithLocalIdentifiers:@[ asset ] options:nil].firstObject;
    if (![me isKindOfClass:NSString.class] || ![me length] || !film) return NO;
    id one = ((id (*)(id, SEL, id))objc_msgSend)([item alloc], make, film);
    if (!one) return NO;
    ((void (*)(id, SEL, id, id, id, BOOL, long long, int, int, long long, id))objc_msgSend)(data, sel, @[ one ], me, thread, group, 1, 0, 0, 0, ^(__unused id x) {});
    return YES;
}
static BOOL sendOne(NSDictionary *file, NSString *thread, BOOL group) {
    NSURL *at = place(file);
    BOOL here = at && [NSFileManager.defaultManager fileExistsAtPath:at.path];
    @try {
        if ([file[@"kind"] isEqual:@"photo"] && here) {
            NSData *data = [NSData dataWithContentsOfURL:at];
            UIImage *image = data ? [UIImage imageWithData:data] : nil;
            if (image && PVBizSendImage(data, image.size, thread, group)) return YES;
        }
        if ([file[@"kind"] isEqual:@"video"] && sendFilm(word(file, @"asset"), thread, group)) return YES;
        return here && sendFile(at, thread, group);
    } @catch (NSException *e) { PVLog(@"reply: send failed %@", e.name); return NO; }
}
static void next(NSArray<NSDictionary *> *files, NSUInteger i, NSInteger sent, NSString *thread, BOOL group, BOOL (^wanted)(void), void (^done)(NSInteger, NSInteger)) {
    if (i >= files.count) {
        if (files.count) PVLog(@"reply: files sent=%ld of=%lu", (long)sent, (unsigned long)files.count);
        if (done) done(sent, files.count);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (wanted && !wanted()) { next(files, files.count, sent, thread, group, wanted, done); return; }
        next(files, i + 1, sent + (sendOne(files[i], thread, group) ? 1 : 0), thread, group, wanted, done);
    });
}
void PVReplySend(NSString *text, NSArray<NSDictionary *> *files, NSString *thread, BOOL group, BOOL (^wanted)(void), void (^done)(NSInteger sent, NSInteger of)) {
    if (!thread.length) { if (done) done(0, 1); return; }
    BOOL words = text.length && [PVAutoReply.shared sendText:text toThread:thread group:group];
    next(files ?: @[], 0, 0, thread, group, wanted, ^(NSInteger sent, NSInteger of) { if (done) done(sent + (words ? 1 : 0), of + (text.length ? 1 : 0)); });
}

#pragma mark - Writing one

@interface PVReplyEdit : UITableViewController <UITextFieldDelegate, PHPickerViewControllerDelegate, UIDocumentPickerDelegate>
@property (nonatomic, copy) void (^save)(NSDictionary *rule);
@property (nonatomic, copy) NSDictionary *was;
@end
@implementation PVReplyEdit { UITextField *_keys; UISegmentedControl *_how; UISwitch *_on; NSString *_text; NSMutableArray<NSDictionary *> *_files; NSMutableArray<NSDictionary *> *_added; BOOL _saved; NSInteger _busy; }
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.was ? @"Sửa câu trả lời" : @"Thêm câu trả lời";
    self.view.tintColor = PVBizOrange();
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    _keys = [UITextField new];
    _keys.text = self.was[@"keywords"]; _keys.placeholder = @"giá, bao nhiêu, báo giá";
    _keys.font = [UIFont systemFontOfSize:18]; _keys.clearButtonMode = UITextFieldViewModeWhileEditing;
    _keys.returnKeyType = UIReturnKeyDone; _keys.delegate = self;
    _how = [[UISegmentedControl alloc] initWithItems:@[ @"Có chứa", @"Đúng hẳn", @"Bắt đầu" ]];
    _how.selectedSegmentIndex = MIN(2, MAX(0, [self.was[@"match"] integerValue]));
    [_how addTarget:self action:@selector(changed) forControlEvents:UIControlEventValueChanged];
    _on = [UISwitch new]; _on.onTintColor = PVBizOrange(); _on.on = ![self.was[@"off"] boolValue];
    _text = PVReplyText(self.was);
    _files = [PVReplyFiles(self.was) mutableCopy]; _added = [NSMutableArray array];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(finish)];
}
- (void)dealloc { if (!_saved) for (NSDictionary *f in _added) drop(f); }      // left without saving
- (BOOL)textFieldShouldReturn:(UITextField *)f { [f resignFirstResponder]; return YES; }
- (void)changed { [self.view endEditing:YES]; [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationNone]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return self.was ? 5 : 4; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return s == 0 ? 2 : s == 2 ? (NSInteger)_files.count + (_files.count < kMostFiles ? 1 : 0) : 1;
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return s < 3 ? @[ @"Khi khách nhắn", @"Câu trả lời", @"Gửi kèm" ][s] : nil; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s == 0) return [@[ @"Tin có một trong các từ khoá này, ở đâu trong câu cũng được.", @"Cả tin chỉ gồm đúng một từ khoá.", @"Tin mở đầu bằng một từ khoá." ][_how.selectedSegmentIndex]
                        stringByAppendingString:@" Cách nhau bằng dấu phẩy, không phân biệt hoa thường và dấu."];
    if (s == 1) return @"Viết {tên} để thay bằng tên người nhắn.";
    if (s == 2) return @"Tối đa 5 mục, mỗi mục 100 MB. Zalỏ giữ một bản riêng nên xoá ở Ảnh vẫn gửi được. Video gửi dạng tệp nếu Zalo chưa được quyền xem Ảnh.";
    return nil;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.textLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold]; c.textLabel.numberOfLines = 0;
    c.detailTextLabel.font = [UIFont systemFontOfSize:15]; c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    if (ip.section == 0) {
        UIView *v = ip.row ? _how : _keys;
        [v removeFromSuperview];
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [c.contentView addSubview:v];
        UILayoutGuide *g = c.contentView.layoutMarginsGuide;
        [NSLayoutConstraint activateConstraints:@[ [v.leadingAnchor constraintEqualToAnchor:g.leadingAnchor], [v.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
            [v.topAnchor constraintEqualToAnchor:c.contentView.topAnchor constant:11], [v.bottomAnchor constraintEqualToAnchor:c.contentView.bottomAnchor constant:-11] ]];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (ip.section == 1) {
        c.textLabel.text = _text.length ? _text : @"Thêm câu trả lời";
        c.textLabel.font = [UIFont systemFontOfSize:17];
        c.textLabel.textColor = _text.length ? UIColor.labelColor : UIColor.secondaryLabelColor;
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (ip.section == 2 && ip.row < (NSInteger)_files.count) {
        NSDictionary *f = _files[ip.row];
        BOOL photo = [f[@"kind"] isEqual:@"photo"], film = [f[@"kind"] isEqual:@"video"];
        c.textLabel.text = photo ? @"Ảnh" : film ? @"Video" : f[@"name"];
        c.detailTextLabel.text = [NSByteCountFormatter stringFromByteCount:[f[@"bytes"] longLongValue] countStyle:NSByteCountFormatterCountStyleFile];
        c.imageView.image = PVTile(photo ? @"photo.fill" : film ? @"video.fill" : @"doc.fill");
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (ip.section == 2) {
        c.textLabel.text = _busy ? @"Đang chép…" : @"Thêm ảnh, video, tệp";
        c.textLabel.textColor = PVBizOrange();
        c.imageView.image = PVTile(@"plus.circle.fill");
    } else if (ip.section == 3) {
        c.textLabel.text = @"Dùng câu này";
        c.imageView.image = PVTile(@"power");
        c.accessoryView = _on; c.selectionStyle = UITableViewCellSelectionStyleNone;
    } else {
        c.textLabel.text = @"Xoá câu trả lời"; c.textLabel.textColor = UIColor.systemRedColor; c.textLabel.textAlignment = NSTextAlignmentCenter;
    }
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    [self.view endEditing:YES];
    __weak typeof(self) weak = self;
    if (ip.section == 1) {
        PVTextEditController *e = [PVTextEditController new];
        e.title = @"Câu trả lời"; e.text = _text; e.hint = @"Viết {tên} để thay bằng tên người nhắn.";
        e.onSave = ^(NSString *text) { typeof(self) me = weak; if (!me) return; me->_text = text.length > 2000 ? [text substringToIndex:2000] : text; [me.tableView reloadData]; };
        [self.navigationController pushViewController:e animated:YES];
    } else if (ip.section == 2 && ip.row == (NSInteger)_files.count && !_busy) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Gửi kèm" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        [a addAction:[UIAlertAction actionWithTitle:@"Ảnh hoặc video" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x) { [weak pickMedia]; }]];
        [a addAction:[UIAlertAction actionWithTitle:@"Tệp" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x) { [weak pickFile]; }]];
        [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        a.popoverPresentationController.sourceView = [t cellForRowAtIndexPath:ip];
        [self presentViewController:a animated:YES completion:nil];
    } else if (ip.section == 4) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Xoá câu trả lời này?" message:nil preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *x) {
            typeof(self) me = weak; if (!me) return;
            if (me.save) me.save(nil);
            [me.navigationController popViewControllerAnimated:YES];
        }]];
        [self presentViewController:a animated:YES completion:nil];
    }
}
- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip { return ip.section == 2 && ip.row < (NSInteger)_files.count; }
- (void)tableView:(UITableView *)t commitEditingStyle:(__unused UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
    [_files removeObjectAtIndex:ip.row];       // the copy itself goes when this is saved
    [t reloadData];
}
- (void)pickMedia {
    PHPickerConfiguration *cfg = [[PHPickerConfiguration alloc] initWithPhotoLibrary:PHPhotoLibrary.sharedPhotoLibrary];
    cfg.filter = [PHPickerFilter anyFilterMatchingSubfilters:@[ PHPickerFilter.imagesFilter, PHPickerFilter.videosFilter ]];
    cfg.selectionLimit = kMostFiles - (NSInteger)_files.count;
    PHPickerViewController *p = [[PHPickerViewController alloc] initWithConfiguration:cfg];
    p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
}
- (void)pickFile {
    UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[ UTTypeItem ] asCopy:YES];
    p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
}
- (void)took:(NSDictionary *)file problem:(NSString *)problem {
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_busy = MAX(0, self->_busy - 1);
        if (file && self->_files.count < kMostFiles) { [self->_files addObject:file]; [self->_added addObject:file]; }
        else { if (file) drop(file); [PVBookUI toast:problem ?: @"Không mở được mục này"]; }
        [self.tableView reloadData];
    });
}
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    _busy += results.count;
    [self.tableView reloadData];
    for (PHPickerResult *r in results) {
        NSItemProvider *ip = r.itemProvider;
        if ([ip hasItemConformingToTypeIdentifier:UTTypeMovie.identifier]) {
            [ip loadFileRepresentationForTypeIdentifier:UTTypeMovie.identifier completionHandler:^(NSURL *url, __unused NSError *e) {
                NSString *problem = nil;
                [self took:url ? keep(url, nil, url.lastPathComponent, @"video", r.assetIdentifier, &problem) : nil problem:problem];
            }];
        } else if ([ip canLoadObjectOfClass:UIImage.class]) {
            [ip loadObjectOfClass:UIImage.class completionHandler:^(id<NSItemProviderReading> got, __unused NSError *e) {
                UIImage *image = [(id)got isKindOfClass:UIImage.class] ? (UIImage *)got : nil;
                CGFloat longest = MAX(image.size.width, image.size.height), k = longest > 2048 ? 2048 / longest : 1;
                CGSize s = CGSizeMake(MAX(1, round(image.size.width * k)), MAX(1, round(image.size.height * k)));
                UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
                fmt.scale = 1; fmt.opaque = YES;
                NSData *jpeg = image ? [[[UIGraphicsImageRenderer alloc] initWithSize:s format:fmt] JPEGDataWithCompressionQuality:.88 actions:^(UIGraphicsImageRendererContext *ctx) {
                    [UIColor.whiteColor setFill]; [ctx fillRect:CGRectMake(0, 0, s.width, s.height)];
                    [image drawInRect:CGRectMake(0, 0, s.width, s.height)];
                }] : nil;
                NSString *problem = nil;
                [self took:jpeg.length ? keep(nil, jpeg, @"anh.jpg", @"photo", nil, &problem) : nil problem:problem];
            }];
        } else [self took:nil problem:nil];
    }
}
- (void)documentPicker:(__unused UIDocumentPickerViewController *)c didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    _busy++;
    [self.tableView reloadData];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL scoped = [url startAccessingSecurityScopedResource];
        NSString *problem = nil;
        NSDictionary *file = keep(url, nil, url.lastPathComponent, @"file", nil, &problem);
        if (scoped) [url stopAccessingSecurityScopedResource];
        [self took:file problem:problem];
    });
}
- (void)finish {
    [self.view endEditing:YES];
    if (_busy) { [PVBookUI toast:@"Đang chép tệp, chờ chút"]; return; }
    NSString *keys = [_keys.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (PVReplyFold(keys).length <= 2) { [PVBookUI toast:@"Nhập ít nhất một từ khoá"]; return; }
    if (!_text.length && !_files.count) { [PVBookUI toast:@"Viết câu trả lời hoặc thêm một tệp"]; return; }
    NSMutableDictionary *rule = [@{ @"keywords": keys, @"text": _text ?: @"" } mutableCopy];
    if (_how.selectedSegmentIndex) rule[@"match"] = @(_how.selectedSegmentIndex);
    if (!_on.on) rule[@"off"] = @YES;
    if (_files.count) rule[@"files"] = [_files copy];
    _saved = YES;
    if (self.save) self.save(rule);
    [self.navigationController popViewControllerAnimated:YES];
}
@end
UIViewController *PVReplyEditor(NSDictionary *rule, void (^save)(NSDictionary *rule)) {
    PVReplyEdit *e = [PVReplyEdit new];
    e.was = rule; e.save = save;
    return e;
}
