// SPDX-License-Identifier: GPL-3.0-or-later
// Chống thu hồi with made-up messages and a file server on the test machine: a recalled
// voice or video is kept even when Zalo's own downloader never answers.
#import "PVKeep.h"
#import "PVMedia.h"
#import "PVGlass.h"
#import "../ZaloCompat/PVPushMedia.h"
#import "../ZaloCompat/PVPromo.h"

@implementation PVMedia
+ (instancetype)shared { return nil; }
@end

// Zalo's downloader as it behaved for recalled voice and video: it takes the request, and that is all.
@interface ZAChatSharingDownloader : NSObject @end
@implementation ZAChatSharingDownloader
+ (id)sharedIntance { static id one; if (!one) one = [self new]; return one; }
- (id)downloadDataWithChat:(id)chat progressing:(id)progress withCompletion:(id)completion { return nil; }
@end

@interface TestRich : NSObject
@property(nonatomic,copy) NSString *href;
@property(nonatomic) long long fileSize;
@end
@implementation TestRich @end
@interface TestChat : NSObject
@property(nonatomic) unsigned long long mediatype;
@property(nonatomic) long long globalId, clientId;
@property(nonatomic,strong) TestRich *richMsgNormal;
@property(nonatomic) BOOL isVideoFileType, isPhotoFileType;
@end
@implementation TestChat @end

static TestChat *chat(unsigned long long type, long long number, NSString *file) {
    TestChat *c = [TestChat new];
    c.mediatype = type; c.globalId = number;
    c.richMsgNormal = [TestRich new];
    c.richMsgNormal.href = [@"http://127.0.0.1:8765/" stringByAppendingString:file];
    return c;
}

static UIView *labelled(UIView *v, NSString *label) {
    if ([v isKindOfClass:UIButton.class] && [v.accessibilityLabel isEqualToString:label]) return v;
    for (UIView *s in v.subviews) { UIView *f = labelled(s, label); if (f) return f; }
    return nil;
}
static NSUInteger pieces(UIView *v) { NSUInteger n = 1; for (UIView *s in v.subviews) n += pieces(s); return n; }
// The close button of a kept picture is one round piece, and the header glass adds no second ring.
static void viewerCheck(void (^done)(NSString *wrong)) {
    UIViewController *v = [NSClassFromString(@"PVKeepViewer") new], *old = nil;
    [v setValue:[NSURL fileURLWithPath:@"/none.jpg"] forKey:@"file"]; [v setValue:@"photo" forKey:@"kind"];
    [v setValue:@"Lan" forKey:@"who"]; [v setValue:@"Ảnh" forKey:@"when"];
    UIWindow *w = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) if ([s isKindOfClass:UIWindowScene.class]) w = ((UIWindowScene *)s).windows.firstObject ?: w;
    old = w.rootViewController; w.rootViewController = v; [w layoutIfNeeded];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
        UIView *close = labelled(v.view, @"Đóng");
        CGSize size = close.bounds.size;
        NSUInteger before = pieces(v.view);
        PVGlassHeader(v); [w layoutIfNeeded];
        NSUInteger after = pieces(v.view);
        w.rootViewController = old;
        done(!close || fabs(size.width - 44) > .5 || fabs(size.height - 44) > .5 ? [@"viewer close button: " stringByAppendingString:NSStringFromCGSize(size)]
            : before != after ? @"viewer close button got a second ring" : nil);
    });
}

// done: nil when all is well, else what went wrong.
void keepCheck(void (^done)(NSString *wrong)) {
    // A push as the extension opens it: the picture's own address comes before its cover, and faces are left out.
    NSArray *found = PVPushMedia(@[ @{ @"message": @{ @"msgId": @"77", @"fromAvatar": @"https://a/face.jpg", @"thumbs": @[ @{ @"url": @"https://a/cover.jpg" } ],
        @"params": @"{\"href\":\"https://a/full.jpg\",\"w\":3}" } } ]);
    if (found.count != 2 || ![found[0][@"url"] isEqual:@"https://a/full.jpg"] || ![found[1][@"url"] isEqual:@"https://a/cover.jpg"]) { done([@"push addresses: " stringByAppendingString:found.description]); return; }
    if (PVPushNumber(@{ @"message": @{ @"msgId": @"77" } }, @[ @"msgId" ], 0) != 77) { done(@"push number"); return; }
    if (![PVPushKind(@"Lan: [Hình ảnh] đẹp") isEqual:@"photo"] || PVPushKind(@"xem video nhé")) { done(@"push kind"); return; }
    // By Zalo's number, whatever the words are; a receipt address is never opened; a sticker by its numbers.
    if (![PVPushKindOfType(32) isEqual:@"photo"] || ![PVPushKindOfType(44) isEqual:@"video"] || ![PVPushKindOfType(49) isEqual:@"gif"] || PVPushKindOfType(1)) { done(@"push type"); return; }
    if (PVPushMedia(@[ @{ @"ack_url": @"https://a/ack" } ]).count) { done(@"receipt address taken for a file"); return; }
    if (![PVPushSticker(@{ @"message": @{ @"msgId": @"77", @"extData": @{ @"content": @{ @"params": @"{\"id\":23311,\"catId\":10}" } } } }, 0) isEqual:@"23311"] || PVPushSticker(@{ @"id": @5 }, 0)) { done(@"push sticker"); return; }
    if (!PVIsGenericNotice(@"Bạn có tin nhắn mới\u200b") || !PVIsGenericNotice(@"Bạn có thông báo mới") || PVIsGenericNotice(@"Bạn có rảnh không?")) { done(@"wordless notice"); return; }
    [PVKeep start];
    TestChat *film = chat(41, 9, @"film.mp4");
    film.isVideoFileType = YES;
    TestChat *paper = chat(41, 10, @"film.mp4");
    // number, message, kind it must be, ending of the kept file ("" when nothing may be kept)
    NSArray *all = @[ @[ chat(2, 1, @"voice.aac"), @"voice", @"aac" ], @[ chat(3, 2, @"film.mp4"), @"video", @"mp4" ],
                      @[ chat(46, 3, @"film.mp4"), @"video", @"mp4" ], @[ film, @"video", @"mp4" ],
                      @[ chat(2, 5, @"locked.bin"), @"voice", @"" ], @[ chat(3, 6, @"missing.mp4"), @"video", @"" ] ];
    if ([PVKeep describe:paper]) { done(@"a plain file was taken for a video"); return; }
    __block NSString *wrong = nil;
    dispatch_group_t g = dispatch_group_create();
    for (NSArray *one in all) {
        NSDictionary *m = [PVKeep describe:one[0]];
        NSString *kind = one[1], *ending = one[2], *what = [NSString stringWithFormat:@"%@ %@", kind, m[@"id"]];
        if (![m[@"kind"] isEqual:kind]) { done([what stringByAppendingString:@": wrong kind"]); return; }
        [PVKeep arrived:one[0] media:m];
        dispatch_group_enter(g);
        [PVKeep recalled:m done:^(NSString *file) {
            NSURL *at = [PVKeep fileNamed:file];
            BOOL ok = ending.length ? at && [at.pathExtension isEqualToString:ending] : !file;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!ok) wrong = [what stringByAppendingFormat:@": got %@", file ?: @"nothing"];
                dispatch_group_leave(g);
            });
        }];
    }
    __block BOOL over = NO;
    void (^finish)(NSString *) = ^(NSString *w) { if (over) return; over = YES; done(w); };
    dispatch_group_notify(g, dispatch_get_main_queue(), ^{ if (wrong) finish(wrong); else viewerCheck(finish); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ finish(@"no answer in 15 seconds"); });
}
