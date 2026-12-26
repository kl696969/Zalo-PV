// SPDX-License-Identifier: GPL-3.0-or-later
// PVOAds — see PVOAds.h. Written for Zalỏ Business by iOSVN.
//
// "Chặn quảng cáo" knew Zalo's own promotions by their sender. An Official Account sends its
// advertisements as ordinary messages. A chat whose last message is one leaves the list and is not
// announced, and is back with the next message that is none. Nothing is deleted, the page shows
// what was put away, and an account can be kept or put away for good.
#import "PVOAds.h"
#import "PVBookUI.h"
#import "PVLog.h"
#import "PVMedia.h"
#import "PVMenu.h"
#import "PVUtility.h"
#import "../../ZaloCompat/PVPromo.h"
#import <objc/message.h>
#import <stdatomic.h>

static NSString *const kShow = @"pvx.oaads.off", *const kBlock = @"pvx.oablock", *const kKeep = @"pvx.oakeep", *const kNames = @"pvx.oanames";
static NSUserDefaults *prefs(void) { return NSUserDefaults.standardUserDefaults; }
static id lock(void) { static id o; static dispatch_once_t once; dispatch_once(&once, ^{ o = [NSObject new]; }); return o; }

// Asked for every row of the list on every pass: all of it is kept in memory. Under lock().
static NSMutableDictionary<NSString *, NSString *> *gBlock, *gKeep, *gNames;      // account → name
static NSMutableDictionary<NSString *, NSArray *> *gSeen;                         // account → [time of its last message, whether that is an advertisement]
static NSMutableDictionary<NSString *, NSString *> *gAway;                        // put away right now
static void load(void) {
    if (gBlock) return;
    NSMutableDictionary *(^read)(NSString *) = ^(NSString *key) {
        NSMutableDictionary *out = [NSMutableDictionary dictionary];
        [[prefs() dictionaryForKey:key] enumerateKeysAndObjectsUsingBlock:^(id k, id v, __unused BOOL *stop) { if ([v isKindOfClass:NSString.class]) out[k] = v; }];
        return out;
    };
    gBlock = read(kBlock); gKeep = read(kKeep); gNames = read(kNames);
    gSeen = [NSMutableDictionary dictionary]; gAway = [NSMutableDictionary dictionary];
}
static NSString *word(id obj, NSString *sel) {
    SEL s = NSSelectorFromString(sel);
    if (![obj respondsToSelector:s]) return nil;
    id v = ((id (*)(id, SEL))objc_msgSend)(obj, s);
    return [v isKindOfClass:NSString.class] && [v length] ? v : [v isKindOfClass:NSNumber.class] ? [v stringValue] : nil;
}
BOOL PVOAIs(NSString *thread) {
    Class flow = NSClassFromString(@"VipFlowManager");
    SEL one = NSSelectorFromString(@"sharedVipFlowManager"), is = NSSelectorFromString(@"checkIsVipWithUserId:");
    if (!thread.length || ![flow respondsToSelector:one]) return NO;
    id it = ((id (*)(id, SEL))objc_msgSend)(flow, one);
    return [it respondsToSelector:is] && ((BOOL (*)(id, SEL, id))objc_msgSend)(it, is, thread);
}
static BOOL adsOn(void) { return PVMedia.shared.blockAds && ![prefs() boolForKey:kShow]; }

BOOL PVOAHidesRow(id entity) {
    static BOOL can; static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class c = NSClassFromString(@"InboxEntity");
        can = [c instancesRespondToSelector:NSSelectorFromString(@"ts")] && [c instancesRespondToSelector:NSSelectorFromString(@"threadid")] && [c instancesRespondToSelector:NSSelectorFromString(@"isGroupMessage")];
    });
    if (!can || ![entity isKindOfClass:NSClassFromString(@"InboxEntity")]) return NO;
    if (((BOOL (*)(id, SEL))objc_msgSend)(entity, NSSelectorFromString(@"isGroupMessage"))) return NO;
    NSString *thread = word(entity, @"threadid");
    if (!thread) return NO;
    long long at = ((long long (*)(id, SEL))objc_msgSend)(entity, NSSelectorFromString(@"ts"));
    BOOL ads = adsOn();
    @synchronized (lock()) {
        load();
        if (gBlock[thread]) return YES;
        if (gKeep[thread] || !ads) return NO;
        NSArray *seen = gSeen[thread];
        if (seen && [seen[0] longLongValue] == at) return [seen[1] boolValue];
    }
    BOOL oa = PVOAIs(thread);
    SEL own = NSSelectorFromString(@"_isowner");
    BOOL mine = [entity respondsToSelector:own] && ((BOOL (*)(id, SEL))objc_msgSend)(entity, own);
    BOOL ad = NO;
    if (oa && !mine) {
        NSString *a = word(entity, @"message") ?: @"", *b = word(entity, @"_previewTxt") ?: @"";
        ad = PVIsAdText([NSString stringWithFormat:@"%@ %@", a, b]);
    }
    NSString *name = word(entity, @"_displayname") ?: thread;
    BOOL fresh = NO;
    @synchronized (lock()) {
        gSeen[thread] = @[ @(at), @(ad) ];
        if (ad) gAway[thread] = name; else [gAway removeObjectForKey:thread];
        if (oa && ![gNames[thread] isEqualToString:name] && gNames.count < 500) { gNames[thread] = name; [prefs() setObject:[gNames copy] forKey:kNames]; fresh = YES; }
    }
    if (fresh) {      // the extension is told soon, once for all rows of this pass
        static atomic_bool waiting;
        if (!atomic_exchange(&waiting, true)) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ atomic_store(&waiting, false); PVUWriteOptions(); });
    }
    if (ad) PVLog(@"oa: row put away");
    return ad;
}
BOOL PVOAHidesChat(id chat) {
    NSString *thread = word(chat, @"fuid");
    if (!thread) return NO;
    @synchronized (lock()) { load(); if (gBlock[thread]) return YES; if (gKeep[thread]) return NO; }
    if (!adsOn() || !PVOAIs(thread)) return NO;
    BOOL ad = NO;
    @try { ad = PVIsAdText([NSString stringWithFormat:@"%@ %@", word(chat, @"message") ?: @"", word(chat, @"getTitle") ?: @""]); } @catch (NSException *e) {}
    if (ad) PVLog(@"oa: notice left out");
    return ad;
}
NSDictionary *PVOAOptions(void) {
    BOOL ads = adsOn();
    @synchronized (lock()) {
        load();
        NSMutableDictionary *names = [gNames mutableCopy];
        [names removeObjectsForKeys:gKeep.allKeys];
        return @{ @"oaAds": @(ads), @"oaBlocked": gBlock.allValues, @"oaNames": ads ? names.allValues : @[] };
    }
}

#pragma mark - By hand

static void redraw(void) {
    PVUWriteOptions();
    dispatch_async(dispatch_get_main_queue(), ^{
        Class c = NSClassFromString(@"InboxDataManager");
        SEL one = NSSelectorFromString(@"sharedInboxDataManager"), again = NSSelectorFromString(@"refreshUIInboxView");
        id it = [c respondsToSelector:one] ? ((id (*)(id, SEL))objc_msgSend)(c, one) : nil;
        if ([it respondsToSelector:again]) ((void (*)(id, SEL))objc_msgSend)(it, again);
    });
}
static void put(NSString *thread, NSString *name, int where) {       // 0 neither, 1 put away for good, 2 always shown
    if (!thread.length) return;
    @synchronized (lock()) {
        load();
        [gBlock removeObjectForKey:thread]; [gKeep removeObjectForKey:thread]; [gSeen removeObjectForKey:thread]; [gAway removeObjectForKey:thread];
        if (where == 1) gBlock[thread] = name.length ? name : thread;
        if (where == 2) gKeep[thread] = name.length ? name : thread;
        [prefs() setObject:[gBlock copy] forKey:kBlock]; [prefs() setObject:[gKeep copy] forKey:kKeep];
    }
    redraw();
}
static BOOL blocked(NSString *thread) { @synchronized (lock()) { load(); return gBlock[thread] != nil; } }
NSString *PVOAVerb(NSString *thread) { return blocked(thread) ? @"Bỏ chặn OA" : PVOAIs(thread) ? @"Chặn OA này" : nil; }
void PVOAFlip(NSString *thread, NSString *name) {
    BOOL was = blocked(thread);
    put(thread, name, was ? 0 : 1);
    [PVBookUI toast:was ? @"Đã bỏ chặn" : @"Đã chặn, OA này không còn trong danh sách và không báo tin"];
}

@interface PVOACtl : PVMenuController
@end
@implementation PVOACtl
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Quảng cáo từ OA"; }
- (PVMenuSection *)list:(NSDictionary<NSString *, NSString *> *)all title:(NSString *)title footer:(NSString *)footer symbol:(NSString *)symbol tone:(PVTone)tone {
    __weak typeof(self) weak = self;
    NSMutableArray *rows = [NSMutableArray array];
    for (NSString *thread in [all keysSortedByValueUsingSelector:@selector(localizedCaseInsensitiveCompare:)]) {
        NSString *name = all[thread];
        PVMenuItem *row = [PVMenuItem row:name symbol:symbol tone:tone value:nil tap:^(UIView *from) { [weak choose:thread name:name from:from]; }];
        row.leaves = NO;
        [rows addObject:row];
    }
    return [PVMenuSection title:title style:PVMenuRows items:rows footer:footer];
}
- (NSArray<PVMenuSection *> *)sections {
    __weak typeof(self) weak = self;
    NSDictionary *away, *block, *keep, *names;
    @synchronized (lock()) { load(); away = [gAway copy]; block = [gBlock copy]; keep = [gKeep copy]; names = [gNames copy]; }
    BOOL ads = PVMedia.shared.blockAds;
    PVMenuItem *on = [PVMenuItem toggle:@"Ẩn tin quảng cáo từ OA" symbol:@"nosign" tone:PVToneGreen detail:ads ? nil : @"Cần bật Chặn quảng cáo ở menu chính" isOn:^BOOL{ return adsOn(); } flip:^(BOOL now) {
        [prefs() setBool:!now forKey:kShow];
        @synchronized (lock()) { load(); [gSeen removeAllObjects]; [gAway removeAllObjects]; }
        redraw();
        [weak refresh];
    }];
    NSMutableArray *all = [NSMutableArray arrayWithObject:[PVMenuSection title:nil style:PVMenuRows items:@[ on ] footer:@"OA có tin mới nhất là quảng cáo thì tạm rời danh sách và không báo. Có tin khác, như đơn hàng, mã OTP, lịch hẹn, OA hiện lại ngay. Tin không bị xoá, tìm tên OA vẫn mở được."]];
    if (away.count) [all addObject:[self list:away title:@"Đang ẩn vì quảng cáo" footer:@"Bấm vào để luôn hiện hoặc chặn hẳn." symbol:@"eye.slash.fill" tone:PVToneOrange]];
    if (block.count) [all addObject:[self list:block title:@"Đã chặn" footer:@"Mọi tin của các OA này đều bị ẩn, kể cả tin quan trọng." symbol:@"nosign" tone:PVToneRed]];
    if (keep.count) [all addObject:[self list:keep title:@"Luôn hiện" footer:nil symbol:@"checkmark.circle.fill" tone:PVToneGreen]];
    NSMutableDictionary *rest = [names mutableCopy];
    [rest removeObjectsForKeys:away.allKeys]; [rest removeObjectsForKeys:block.allKeys]; [rest removeObjectsForKeys:keep.allKeys];
    if (rest.count) [all addObject:[self list:rest title:@"OA bạn quan tâm" footer:@"Muốn OA thôi gửi quảng cáo từ gốc: mở trang OA trong Zalo, chọn Bỏ quan tâm. Tin giao dịch vẫn nhận được." symbol:@"checkmark.seal.fill" tone:PVToneBlue]];
    return all;
}
- (void)choose:(NSString *)thread name:(NSString *)name from:(UIView *)from {
    int now; @synchronized (lock()) { load(); now = gBlock[thread] ? 1 : gKeep[thread] ? 2 : 0; }
    __weak typeof(self) weak = self;
    NSMutableArray *items = [NSMutableArray array];
    for (NSArray *one in @[ @[ @0, @"Tự động", @"wand.and.stars", @"Chỉ ẩn khi tin mới nhất là quảng cáo" ], @[ @2, @"Luôn hiện", @"checkmark.circle.fill", @"Kể cả khi gửi quảng cáo" ], @[ @1, @"Chặn hẳn", @"nosign", @"Ẩn mọi tin, tắt thông báo" ] ]) {
        int where = [one[0] intValue];
        PVMenuItem *row = [PVMenuItem row:one[1] symbol:one[2] tone:where == 1 ? PVToneRed : where == 2 ? PVToneGreen : PVToneBlue value:where == now ? @"Đang dùng" : nil tap:^(__unused UIView *v) { put(thread, name, where); [weak refresh]; }];
        row.detail = one[3]; row.leaves = NO;
        [items addObject:row];
    }
    PVMenuPresent(self, name, @[ [PVMenuSection title:nil style:PVMenuRows items:items footer:nil] ]);
}
@end
UIViewController *PVOAController(void) { return [PVOACtl new]; }
