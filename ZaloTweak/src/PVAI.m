// SPDX-License-Identifier: GPL-3.0-or-later
// PVAI — see PVAI.h. Written for Zalỏ Business by iOSVN.
//
// The owner brings the key of an AI service, or signs in where the service lets other apps do that.
// The phone talks to that service directly; iOSVN sees neither the key nor a word. Nothing is sent
// before the owner has read what is sent and agreed, and never from a hidden or locked chat.
//
// What it knows is what the owner wrote: about the shop, the products, the templates, and pairs of
// question and answer kept from answers the owner let go out. By itself it says only what stands there:
// PVAISafe holds back every price, number and link it cannot find in the owner's own words.
#import "PVAI.h"
#import "PVAICore.h"
#import "PVAntiRecall.h"
#import "PVAutoReply.h"
#import "PVBizPlus.h"
#import "PVBook.h"
#import "PVBookUI.h"
#import "PVExtras.h"
#import "PVLock.h"
#import "PVLog.h"
#import "PVMenu.h"
#import "PVOAds.h"
#import "PVTranslate.h"
#import <CommonCrypto/CommonDigest.h>
#import <SafariServices/SafariServices.h>
#import <Security/Security.h>
#import <arpa/inet.h>
#import <fcntl.h>
#import <netinet/in.h>
#import <objc/message.h>
#import <sys/socket.h>

static NSString *const kService = @"pvai.service", *const kBase = @"pvai.base", *const kModel = @"pvai.model.", *const kAgreed = @"pvai.agreed", *const kShop = @"pvai.shop", *const kTone = @"pvai.tone";
static NSString *const kAlone = @"pvai.auto", *const kBook = @"pvai.book", *const kNoTell = @"pvai.notell", *const kNoLearn = @"pvai.nolearn", *const kNoMenu = @"pvai.nomenu", *const kDay = @"pvai.day";
static NSUserDefaults *prefs(void) { return NSUserDefaults.standardUserDefaults; }
static NSString *text(id v) { return [v isKindOfClass:NSString.class] ? v : @""; }
static id ask(id obj, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    return [obj respondsToSelector:sel] ? ((id (*)(id, SEL))objc_msgSend)(obj, sel) : nil;
}
static NSString *trim(NSString *s) { return [s ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]; }

#pragma mark - The key

static NSMutableDictionary *slot(NSString *service) {
    return [@{ (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword, (__bridge id)kSecAttrService: @"vn.iosvn.zalopv.ai", (__bridge id)kSecAttrAccount: service } mutableCopy];
}
static NSMutableDictionary<NSString *, NSString *> *gKeys;       // main thread; "" is none
static NSString *keyOf(NSString *service) {
    if (!service) return nil;
    if (!gKeys) gKeys = [NSMutableDictionary dictionary];
    if (!gKeys[service]) {
        NSMutableDictionary *q = slot(service);
        q[(__bridge id)kSecReturnData] = @YES;
        CFTypeRef found = NULL;
        OSStatus s = SecItemCopyMatching((__bridge CFDictionaryRef)q, &found);
        NSData *d = s == errSecSuccess ? CFBridgingRelease(found) : nil;
        if (s != errSecSuccess && s != errSecItemNotFound) { PVLog(@"ai: key read %d", (int)s); return nil; }     // locked just now: ask again later
        gKeys[service] = [d isKindOfClass:NSData.class] ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: @"" : @"";
    }
    return gKeys[service].length ? gKeys[service] : nil;
}
static BOOL keep(NSString *service, NSString *key) {
    SecItemDelete((__bridge CFDictionaryRef)slot(service));
    if (!gKeys) gKeys = [NSMutableDictionary dictionary];
    gKeys[service] = @"";
    if (!key.length) return YES;
    NSMutableDictionary *q = slot(service);
    q[(__bridge id)kSecValueData] = [key dataUsingEncoding:NSUTF8StringEncoding];
    q[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    OSStatus s = SecItemAdd((__bridge CFDictionaryRef)q, NULL);
    if (s != errSecSuccess) { PVLog(@"ai: key write %d", (int)s); return NO; }
    gKeys[service] = key;
    return YES;
}

static NSString *service(void) { NSString *s = [prefs() stringForKey:kService]; return PVAIService(s) ? s : nil; }
static NSString *base(void) { NSString *s = service(); return [s isEqual:@"other"] ? PVAIBase([prefs() stringForKey:kBase]) : PVAIService(s)[@"base"]; }
static NSString *model(void) { NSString *s = service(); return s ? [prefs() stringForKey:[kModel stringByAppendingString:s]] : nil; }
static BOOL connected(void) { NSString *s = service(); return s && base().length && (keyOf(s) || [s isEqual:@"other"]); }
// Agreed to for this service and this address; another one is asked about anew.
static BOOL agreed(void) { return connected() && [[prefs() stringForKey:kAgreed] isEqual:[service() stringByAppendingString:base()]]; }
NSString *PVAIState(void) { return connected() ? PVAIService(service())[@"name"] : nil; }
BOOL PVAIAlone(void) { return [prefs() boolForKey:kAlone] && agreed(); }

#pragma mark - The service

@interface PVAIStraight : NSObject <NSURLSessionTaskDelegate>
@end
@implementation PVAIStraight      // the key goes where it was meant to go and nowhere else
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t willPerformHTTPRedirection:(NSHTTPURLResponse *)r newRequest:(NSURLRequest *)q completionHandler:(void (^)(NSURLRequest *))done { done(nil); }
@end
static NSURLSession *session(void) {
    static NSURLSession *s; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *c = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        c.timeoutIntervalForRequest = 60; c.timeoutIntervalForResource = 90;
        s = [NSURLSession sessionWithConfiguration:c delegate:[PVAIStraight new] delegateQueue:nil];
    });
    return s;
}
// done on the main thread: what came back as JSON, and the status (0: no connection).
static void call(NSString *address, NSString *who, NSString *key, NSDictionary *body, void (^done)(id json, NSInteger status)) {
    NSURL *url = [NSURL URLWithString:address];
    if (!url) { done(nil, 0); return; }
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:url];
    [r setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    if ([who isEqual:@"claude"]) { [r setValue:key forHTTPHeaderField:@"x-api-key"]; [r setValue:@"2023-06-01" forHTTPHeaderField:@"anthropic-version"]; }
    else if (key.length) [r setValue:[@"Bearer " stringByAppendingString:key] forHTTPHeaderField:@"Authorization"];
    if (body) {
        r.HTTPMethod = @"POST";
        [r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        r.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    }
    NSDate *began = NSDate.date;
    [[session() dataTaskWithRequest:r completionHandler:^(NSData *d, NSURLResponse *answer, NSError *e) {
        NSInteger status = [answer isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)answer).statusCode : 0;
        id json = d.length && d.length < (8 << 20) ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        PVLog(@"ai: %@ status=%ld ms=%ld", body ? @"ask" : @"list", (long)status, (long)(-began.timeIntervalSinceNow * 1000));
        dispatch_async(dispatch_get_main_queue(), ^{ done(json, status); });
    }] resume];
}
static void models(void (^done)(NSArray<NSString *> *names, NSString *trouble)) {
    NSString *who = service();
    call([base() stringByAppendingString:@"/models"], who, keyOf(who), nil, ^(id json, NSInteger status) {
        NSArray *names = PVAIModels(json);
        done(names, names.count ? nil : status == 200 ? @"Máy chủ này không cho biết có model nào" : PVAITrouble(status));
    });
}
static void think(NSString *rules, NSString *question, void (^done)(NSString *words, NSString *trouble)) {
    NSString *who = service(), *name = model();
    if (!connected()) { done(nil, @"Chưa nối tài khoản AI"); return; }
    if (!name.length) {
        models(^(NSArray<NSString *> *names, NSString *trouble) {
            NSString *pick = PVAIPick(who, names) ?: nil;
            if (![who isEqual:service()]) { done(nil, @"Đã đổi tài khoản AI, thử lại"); return; }
            if (!pick.length) { done(nil, trouble); return; }
            [prefs() setObject:pick forKey:[kModel stringByAppendingString:who]];
            think(rules, question, done);
        });
        return;
    }
    call([base() stringByAppendingString:[who isEqual:@"claude"] ? @"/messages" : @"/chat/completions"], who, keyOf(who), PVAIBody(who, name, rules, question), ^(id json, NSInteger status) {
        NSString *words = status == 200 ? PVAIWords(json) : nil;
        done(words, words ? nil : status == 200 ? @"AI không trả lời câu này" : PVAITrouble(status));
    });
}

#pragma mark - What is remembered

static NSMutableArray<NSDictionary *> *gPairs, *gUnknown;        // main thread
static BOOL gBroken;
static NSURL *file(void) {
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [NSURL fileURLWithPath:[docs stringByAppendingPathComponent:@"PVBusiness/ai.json"]];
}
static void load(void) {
    if (gPairs) return;
    gPairs = [NSMutableArray array]; gUnknown = [NSMutableArray array];
    NSData *d = [NSData dataWithContentsOfURL:file()];
    id all = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    gBroken = (d && ![all isKindOfClass:NSDictionary.class]) || (!d && [NSFileManager.defaultManager fileExistsAtPath:file().path]);
    if (![all isKindOfClass:NSDictionary.class]) return;
    for (NSArray *k in @[ @[ @"pairs", gPairs ], @[ @"unknown", gUnknown ] ]) if ([all[k[0]] isKindOfClass:NSArray.class])
        for (id p in all[k[0]]) if ([p isKindOfClass:NSDictionary.class] && [p[@"q"] isKindOfClass:NSString.class] && (k[1] == gUnknown || [p[@"a"] isKindOfClass:NSString.class])) [k[1] addObject:p];
}
static void save(void) {
    if (gBroken) { PVLog(@"ai: memory unreadable"); return; }
    [NSFileManager.defaultManager createDirectoryAtURL:file().URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    NSData *d = [NSJSONSerialization dataWithJSONObject:@{ @"pairs": gPairs, @"unknown": gUnknown } options:0 error:nil];
    if (![d writeToURL:file() options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil]) PVLog(@"ai: memory not saved");
}
static void remember(NSDictionary *pair) {
    if (!pair) return;
    load();
    PVAIRemember(gPairs, pair, NSUUID.UUID.UUIDString);
    NSString *q = PVReplyFold(pair[@"q"]);
    for (NSDictionary *u in gUnknown.copy) if ([PVReplyFold(u[@"q"]) isEqual:q]) [gUnknown removeObject:u];
    save();
}
static void unknown(NSString *question) {
    load();
    question = trim(question);
    if (!PVAITokens(question).count || question.length > 500 || PVAIPersonal(question)) return;
    NSString *q = PVReplyFold(question);
    for (NSDictionary *u in gUnknown) if ([PVReplyFold(u[@"q"]) isEqual:q]) return;
    [gUnknown insertObject:@{ @"q": question } atIndex:0];
    while (gUnknown.count > 50) [gUnknown removeLastObject];
    save();
}
static NSString *lines(NSArray<NSString *> *all, NSString *question, NSUInteger most, NSUInteger letters) {
    if (all.count > most) {      // those that have to do with the question first
        NSSet *want = [NSSet setWithArray:PVAITokens(question)];
        NSInteger (^fit)(NSString *) = ^NSInteger(NSString *s) { NSMutableSet *m = [NSMutableSet setWithArray:PVAITokens(s)]; [m intersectSet:want]; return m.count; };
        all = [all sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSString *a, NSString *b) { return [@(fit(b)) compare:@(fit(a))]; }];
        all = [all subarrayWithRange:NSMakeRange(0, most)];
    }
    NSMutableString *out = [NSMutableString string];
    for (NSString *s in all) { if (out.length + s.length > letters) break; [out appendFormat:@"- %@\n", [s stringByReplacingOccurrencesOfString:@"\n" withString:@"; "]]; }
    return out;
}
static NSDictionary *knowledge(NSString *question) {
    NSMutableArray *templates = [NSMutableArray array], *rules = [NSMutableArray array];
    for (NSDictionary *t in PVBook.shared.templates) if (text(t[@"text"]).length) [templates addObject:[NSString stringWithFormat:@"%@: %@", text(t[@"title"]), t[@"text"]]];
    for (NSDictionary *r in [prefs() arrayForKey:PVReplyKeyRules])
        if ([r isKindOfClass:NSDictionary.class] && ![r[@"off"] boolValue] && PVReplyText(r).length) [rules addObject:[NSString stringWithFormat:@"Hỏi về \"%@\": %@", text(r[@"keywords"]), PVReplyText(r)]];
    return @{ @"shop": text([prefs() stringForKey:kShop]), @"tone": text([prefs() stringForKey:kTone]), @"products": lines(PVBizPlus.productLines, question, 40, 6000),
              @"templates": lines(templates, question, 20, 4000), @"rules": lines(rules, question, 30, 4000) };
}

#pragma mark - The conversation

static BOOL mine(id message, NSString *thread, BOOL group) {
    NSString *from = [ask(message, @"fuid") description], *me = PVAntiRecall.shared.myUid;
    if (me.length && [from isEqual:me]) return YES;
    return !group && thread.length && ![from isEqual:thread];
}
static NSString *wordsOf(id message) {
    NSString *t = text(ask(message, @"getMessageForTranslate"));
    if (!t.length) t = text(ask(message, @"message"));
    t = trim(t);
    return [t hasPrefix:@"{"] || [t hasPrefix:@"["] ? @"" : t;
}
// What Zalo has of this chat in memory: {me, text, who}, oldest first. Empty for a chat not opened yet.
static NSArray<NSDictionary *> *talkOf(NSString *thread, BOOL group, NSUInteger most) {
    id data = ask(NSClassFromString(@"ChatDataManager"), @"sharedChatDataManager");
    SEL sel = NSSelectorFromString(@"getAllCurrentMsgsByThreadId:withType:"), ts = NSSelectorFromString(@"ts");
    if (!thread.length || ![data respondsToSelector:sel]) return @[];
    NSMutableArray *out = [NSMutableArray array];
    @try {
        NSArray *all = nil;
        for (NSString *t in group && [thread hasPrefix:@"g"] ? @[ thread, [thread substringFromIndex:1] ] : @[ thread ]) {
            all = ((id (*)(id, SEL, id, NSUInteger))objc_msgSend)(data, sel, t, group ? 1 : 0);
            if ([all isKindOfClass:NSArray.class] && all.count) break;
        }
        if (![all isKindOfClass:NSArray.class]) return @[];
        NSMutableArray *known = [NSMutableArray array];
        for (id m in all) if ([m respondsToSelector:ts] && [m respondsToSelector:NSSelectorFromString(@"fuid")]) [known addObject:@[ @(((double (*)(id, SEL))objc_msgSend)(m, ts)), m ]];
        [known sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSArray *a, NSArray *b) { return [a[0] compare:b[0]]; }];
        for (NSArray *one in known.reverseObjectEnumerator) {
            NSString *w = wordsOf(one[1]);
            BOOL me = mine(one[1], thread, group);
            if (!w.length) w = me ? nil : @"[gửi ảnh, tệp hoặc nhãn dán]";
            if (w) [out insertObject:@{ @"me": @(me), @"text": w, @"who": group && !me ? text(ask(one[1], @"displayname")) : @"" } atIndex:0];
            if (out.count >= most) break;
        }
    } @catch (NSException *e) { PVLog(@"ai: talk failed %@", e.name); }
    return out;
}

#pragma mark - Asking the owner first

static void agree(UIViewController *from, void (^go)(void)) {
    if (agreed()) { go(); return; }
    NSString *who = PVAIService(service())[@"name"], *extra = [service() isEqual:@"gemini"] ? @" Với lượt miễn phí của Gemini, Google dùng nội dung để cải thiện sản phẩm và có thể có người đọc." : [service() isEqual:@"other"] ? [NSString stringWithFormat:@" Máy chủ: %@.", [NSURL URLWithString:base()].host] : @"";
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[@"Gửi tin nhắn cho " stringByAppendingString:who]
        message:[NSString stringWithFormat:@"Để soạn câu trả lời, Zalỏ gửi thẳng tới %@: tên hiển thị và tối đa 16 tin gần nhất của cuộc trò chuyện đó, thông tin shop, sản phẩm, mẫu và câu đã nhớ liên quan.%@\n\nChỉ gửi khi bạn bấm nhờ AI, hoặc khi bạn bật AI tự trả lời. Chat ẩn và chat khoá không bao giờ được gửi.", who, extra] preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Không" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Đồng ý" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        if (!connected()) return;
        [prefs() setObject:[service() stringByAppendingString:base()] forKey:kAgreed];
        go();
    }]];
    [from presentViewController:a animated:YES completion:nil];
}

#pragma mark - Writing for the owner

static NSDictionary *gDraft;         // {thread, q, a, at, name}: what was written last, until it is sent
static BOOL gBusy;

void PVAIWrite(id message) {
    UIViewController *chat = PVChat.current, *top = PVBizTop();
    NSString *thread = PVChat.threadId, *name = PVChat.displayName;
    BOOL group = PVChat.isGroup;
    if (!chat || !thread.length) { [PVBookUI toast:@"Mở một cuộc trò chuyện trước"]; return; }
    if (!connected()) {
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:PVAIController()];
        [top presentViewController:nav animated:YES completion:nil];
        [PVBookUI toast:@"Nối tài khoản AI trước đã"];
        return;
    }
    if (PVXHiddenThread([group && [thread hasPrefix:@"g"] ? [thread substringFromIndex:1] : thread longLongValue], group) || PVLockHas(thread)) { [PVBookUI toast:@"Chat ẩn hoặc chat khoá không gửi cho AI"]; return; }
    agree(top, ^{
        if (gBusy) { [PVBookUI toast:@"AI đang soạn rồi, đợi chút"]; return; }
        NSArray *talk = talkOf(thread, group, 24);
        NSString *hint = trim(PVTranslateWritten(chat)), *focus = message ? wordsOf(message) : PVAIQuestion(talk);
        if (!focus.length && !hint.length) { [PVBookUI toast:@"Chưa có tin nào cần trả lời. Gõ ý chính rồi thử lại"]; return; }
        load();
        __weak UIViewController *open = chat;
        void (^put)(NSString *, NSString *) = ^(NSString *words, NSString *say) {
            if (!open || PVChat.current != open || ![PVChat.threadId isEqual:thread]) { [PVBookUI toast:@"Bạn đã rời chat nên bỏ câu vừa soạn"]; return; }
            // Something typed meanwhile stays.
            if (![trim(PVTranslateWritten(open)) isEqual:hint]) { [PVBookUI toast:@"Bạn đang gõ nên AI không chèn vào"]; return; }
            PVTranslateFill(open, words);
            gDraft = @{ @"thread": thread, @"q": focus, @"a": words, @"at": NSDate.date, @"name": group ? @"" : name ?: @"" };
            [PVBookUI toast:say];
        };
        NSDictionary *same = hint.length || group ? nil : PVAISame(gPairs, focus);
        if (same) { PVLog(@"ai: known answer"); put([PVBook.shared fill:same[@"a"] name:name], @"Đúng mẫu đã nhớ. Xem lại rồi gửi"); return; }
        gBusy = YES;
        [PVBookUI toast:@"AI đang soạn…"];
        NSString *question = focus.length ? focus : hint;
        think(PVAIRules(knowledge(question), PVAIRecall(gPairs, question, 6), NO), PVAIAsk(talk, group ? nil : name, focus, hint), ^(NSString *words, NSString *trouble) {
            gBusy = NO;
            if (PVAIDoesNotKnow(words)) { [PVBookUI toast:trouble ?: @"AI chưa đủ thông tin để trả lời"]; return; }
            put([PVBook.shared fill:words name:group ? nil : name], [words containsString:@"["] ? @"Điền chỗ trong ngoặc vuông rồi gửi" : @"Đã soạn xong. Xem lại rồi gửi");
        });
    });
}
// Kept only when the owner let it go out, changed or not. Something else altogether is not an answer to it.
void PVAISent(NSString *words, NSString *thread, BOOL group) {
    if (![words isKindOfClass:NSString.class] || ![thread isKindOfClass:NSString.class] || group) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSDictionary *d = gDraft;
        if (!d || ![d[@"thread"] isEqual:thread]) return;
        gDraft = nil;
        if ([prefs() boolForKey:kNoLearn] || -[d[@"at"] timeIntervalSinceNow] > 1800) return;
        NSArray *a = PVAITokens(d[@"a"]), *b = PVAITokens(words);
        NSMutableSet *both = [NSMutableSet setWithArray:a]; [both intersectSet:[NSSet setWithArray:b]];
        if (!a.count || !b.count || 2.0 * both.count / (a.count + b.count) < .35) return;
        NSDictionary *pair = PVAIPair(d[@"q"], words, d[@"name"]);
        if (pair) { remember(pair); PVLog(@"ai: remembered"); }
    });
}

#pragma mark - Answering by itself

static NSUInteger today(BOOL add) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]; f.dateFormat = @"yyyyMMdd";
    NSString *day = [f stringFromDate:NSDate.date];
    NSDictionary *was = [prefs() dictionaryForKey:kDay];
    NSUInteger n = [was[@"d"] isEqual:day] ? [was[@"n"] unsignedIntegerValue] : 0;
    if (add) [prefs() setObject:@{ @"d": day, @"n": @(++n) } forKey:kDay];
    return n;
}
void PVAIAnswer(id chat, NSString *thread, NSString *name, NSArray<NSString *> *asked, void (^done)(NSString *, NSString *)) {
    static NSMutableDictionary<NSString *, NSMutableArray *> *times; static NSMutableDictionary<NSString *, NSDate *> *told;
    if (!times) { times = [NSMutableDictionary dictionary]; told = [NSMutableDictionary dictionary]; }
    if (!PVAIAlone()) { done(nil, @"AI chưa bật"); return; }
    if (PVXHiddenChat(chat) || PVLockHas(thread)) { done(nil, @"chat ẩn hoặc khoá, không gửi cho AI"); return; }
    if (PVOAIs(thread)) { done(nil, @"tài khoản OA, AI không trả lời"); return; }
    if ([prefs() boolForKey:kBook] && ![PVBook.shared customerForZid:thread]) { done(nil, @"không có trong Sổ khách"); return; }
    NSString *question = trim([asked componentsJoinedByString:@"\n"]);
    if (!question.length || [question hasPrefix:@"{"]) { done(nil, @"tin không có chữ"); return; }
    if (!times[thread]) times[thread] = [NSMutableArray array];
    if (!PVAIMay(times[thread], today(NO), NSDate.date.timeIntervalSince1970)) { done(nil, @"đủ 8 câu một giờ hoặc 200 câu một ngày"); return; }
    NSMutableArray *talk = [talkOf(thread, NO, 16) mutableCopy];
    BOOL there = NO;
    for (NSDictionary *m in talk) there |= [m[@"text"] isEqual:asked.lastObject];
    if (there && [talk.lastObject[@"me"] boolValue]) { done(nil, @"bạn đã tự trả lời"); return; }
    if (!there) for (NSString *a in asked) [talk addObject:@{ @"me": @NO, @"text": a }];
    void (^go)(NSString *) = ^(NSString *words) {
        [times[thread] addObject:@(NSDate.date.timeIntervalSince1970)];
        if (times[thread].count > 20) [times[thread] removeObjectAtIndex:0];
        NSString *out = [PVBook.shared fill:words name:name];
        if (![prefs() boolForKey:kNoTell] && (!told[thread] || -told[thread].timeIntervalSinceNow > 12 * 3600)) { told[thread] = NSDate.date; out = [out stringByAppendingString:@"\n(Trợ lý AI trả lời tự động)"]; }
        done(out, nil);
    };
    load();
    NSDictionary *same = PVAISame(gPairs, question);
    if (same) { PVLog(@"ai: known answer"); go(same[@"a"]); return; }
    today(YES);
    NSDictionary *know = knowledge(question);
    NSArray *examples = PVAIRecall(gPairs, question, 6);
    think(PVAIRules(know, examples, YES), PVAIAsk(talk, name, question, nil), ^(NSString *words, NSString *trouble) {
        if (!words) { done(nil, trouble); return; }
        NSMutableString *own = [NSMutableString string];
        for (NSString *k in know) [own appendFormat:@"%@\n", know[k]];
        for (NSDictionary *e in examples) [own appendFormat:@"%@\n", e[@"pair"][@"a"]];
        for (NSDictionary *m in talk) if ([m[@"me"] boolValue]) [own appendFormat:@"%@\n", m[@"text"]];
        if (!PVAISafe(words, own)) { PVLog(@"ai: held back"); unknown(question); done(nil, PVAIDoesNotKnow(words) ? @"AI chưa biết câu này, đã ghi lại để bạn dạy" : @"AI nói số hoặc link không có trong thông tin shop nên không gửi"); return; }
        go(words);
    });
}

#pragma mark - The menu of a held message

NSInteger const PVAIMenuType = 771204;
static NSInteger typeOf(id item) {
    SEL sel = NSSelectorFromString(@"menuType");
    return [item respondsToSelector:sel] ? ((NSInteger (*)(id, SEL))objc_msgSend)(item, sel) : 0;
}
BOOL PVAIInMenu(NSArray *items) {
    if (![items isKindOfClass:NSArray.class]) return NO;
    for (id item in items) if (typeOf(item) == PVAIMenuType) return YES;
    return NO;
}
NSArray *PVAIMenu(NSArray *items, id chat) {
    if (![items isKindOfClass:NSArray.class] || !items.count || PVAIInMenu(items) || [prefs() boolForKey:kNoMenu] || !service() || !connected() || !wordsOf(chat).length) return items;
    if (mine(chat, PVChat.threadId, PVChat.isGroup)) return items;
    id item = [NSClassFromString(@"ContextMenuViewModel") new];
    Class ink = NSClassFromString(@"ZDSColor");
    id word = ask(ink, @"text_primary"), green = ask(ink, @"accent_green_icon");
    if (!item || !word || !green) return items;
    NSDictionary *look = @{ @"setText:": @"AI trả lời", @"setIconImage:": [UIImage systemImageNamed:@"sparkles"] ?: [UIImage new], @"setTextColor:": word, @"setIconColor:": green,
                            @"setDisabledTextColor:": ask(ink, @"text_disabled") ?: word, @"setDisabledIconColor:": ask(ink, @"icon_disabled") ?: green };
    SEL number = NSSelectorFromString(@"setMenuType:");
    if (![item respondsToSelector:number]) return items;
    for (NSString *n in look) if (![item respondsToSelector:NSSelectorFromString(n)]) return items;
    for (NSString *n in look) ((void (*)(id, SEL, id))objc_msgSend)(item, NSSelectorFromString(n), look[n]);
    ((void (*)(id, SEL, NSInteger))objc_msgSend)(item, number, PVAIMenuType);
    NSMutableArray *menu = [items mutableCopy];
    [menu insertObject:item atIndex:MIN((NSUInteger)3, menu.count)];
    return menu;
}

#pragma mark - Signing in at OpenRouter

// The sign-in its papers describe for any app: the page sends the browser to an address on this very
// phone, where we wait for one short code. Only who holds the secret made here can turn it into a key.
@interface PVAILogin : NSObject <SFSafariViewControllerDelegate>
@end
static PVAILogin *gLogin;
@implementation PVAILogin {
    NSString *_secret, *_state;
    uint16_t _port;
    NSMutableArray<dispatch_source_t> *_doors;
    SFSafariViewController *_page;
    void (^_done)(NSString *key, NSString *trouble);
    BOOL _over;
}
static NSString *chance(void) { uint8_t b[32]; return SecRandomCopyBytes(kSecRandomDefault, sizeof b, b) == errSecSuccess ? PVAIWebSafe([NSData dataWithBytes:b length:sizeof b]) : nil; }
static int door(BOOL six, uint16_t port) {
    int fd = socket(six ? AF_INET6 : AF_INET, SOCK_STREAM, 0), yes = 1;
    if (fd < 0) return -1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof yes);
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof yes);
    struct sockaddr_in a = { .sin_len = sizeof a, .sin_family = AF_INET, .sin_port = htons(port), .sin_addr.s_addr = htonl(INADDR_LOOPBACK) };
    struct sockaddr_in6 b = { .sin6_len = sizeof b, .sin6_family = AF_INET6, .sin6_port = htons(port), .sin6_addr = in6addr_loopback };
    if (bind(fd, six ? (struct sockaddr *)&b : (struct sockaddr *)&a, six ? sizeof b : sizeof a) || listen(fd, 8)) { close(fd); return -1; }
    return fd;
}
- (BOOL)listen {
    for (dispatch_source_t d in _doors) dispatch_source_cancel(d);
    _doors = [NSMutableArray array];
    int four = door(NO, _port);
    if (four < 0) return NO;
    struct sockaddr_in is; socklen_t n = sizeof is;
    if (getsockname(four, (struct sockaddr *)&is, &n)) { close(four); return NO; }
    _port = ntohs(is.sin_port);
    int six = door(YES, _port);
    for (NSNumber *fd in six < 0 ? @[ @(four) ] : @[ @(four), @(six) ]) {
        int f = fd.intValue;
        dispatch_source_t d = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, f, 0, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0));
        __weak typeof(self) weak = self;
        dispatch_source_set_event_handler(d, ^{
            int c = accept(f, NULL, NULL);
            if (c >= 0) [weak visitor:c]; 
        });
        dispatch_source_set_cancel_handler(d, ^{ close(f); });
        dispatch_resume(d);
        [_doors addObject:d];
    }
    return YES;
}
- (void)visitor:(int)c {
    int yes = 1; struct timeval most = { .tv_sec = 3 };
    fcntl(c, F_SETFL, fcntl(c, F_GETFL) & ~O_NONBLOCK);
    setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof yes);
    setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &most, sizeof most);
    char buf[8192]; size_t got = 0;
    while (got < sizeof buf - 1) {
        ssize_t r = recv(c, buf + got, sizeof buf - 1 - got, 0);
        if (r <= 0) break;
        got += r; buf[got] = 0;
        if (strstr(buf, "\r\n")) break;
    }
    NSString *code = PVAICode([[NSString alloc] initWithBytes:buf length:got encoding:NSUTF8StringEncoding], _state);
    NSString *say = code ? @"Đã nhận đăng nhập, đang quay lại Zalỏ…" : @"Chưa đăng nhập được. Đóng trang này rồi thử lại.";
    NSData *body = [[NSString stringWithFormat:@"<!doctype html><meta charset=utf-8><meta name=viewport content='width=device-width'><body style='font:20px -apple-system;padding:40px;text-align:center'>%@", say] dataUsingEncoding:NSUTF8StringEncoding];
    NSMutableData *all = [[[NSString stringWithFormat:@"HTTP/1.1 %@\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: %lu\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n", code ? @"200 OK" : @"404 Not Found", (unsigned long)body.length] dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
    [all appendData:body];
    send(c, all.bytes, all.length, 0);
    shutdown(c, SHUT_WR); close(c);
    if (code) dispatch_async(dispatch_get_main_queue(), ^{ [self trade:code]; });
}
- (void)startFrom:(UIViewController *)from done:(void (^)(NSString *, NSString *))done {
    _done = done; _secret = chance(); _state = chance();
    if (!_secret || !_state || ![self listen]) { [self end:nil trouble:@"Không mở được đăng nhập, dán key thay thế"]; return; }
    unsigned char h[CC_SHA256_DIGEST_LENGTH];
    NSData *raw = [_secret dataUsingEncoding:NSUTF8StringEncoding];
    CC_SHA256(raw.bytes, (CC_LONG)raw.length, h);
    NSURLComponents *u = [NSURLComponents componentsWithString:@"https://openrouter.ai/auth"];
    u.queryItems = @[ [NSURLQueryItem queryItemWithName:@"callback_url" value:[NSString stringWithFormat:@"http://localhost:%d/xong", _port]],
                      [NSURLQueryItem queryItemWithName:@"code_challenge" value:PVAIWebSafe([NSData dataWithBytes:h length:sizeof h])], [NSURLQueryItem queryItemWithName:@"code_challenge_method" value:@"S256"],
                      [NSURLQueryItem queryItemWithName:@"state" value:_state], [NSURLQueryItem queryItemWithName:@"key_label" value:@"Zalo PV"] ];
    _page = [[SFSafariViewController alloc] initWithURL:u.URL];
    _page.delegate = self; _page.modalPresentationStyle = UIModalPresentationFormSheet;
    // Away in a password app for a while, iOS may have taken the door down.
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(back) name:UIApplicationWillEnterForegroundNotification object:nil];
    [from presentViewController:_page animated:YES completion:nil];
}
- (void)back { if (!_over) [self listen]; }
- (void)trade:(NSString *)code {
    if (_over || !_secret) return;
    NSString *secret = _secret; _secret = nil;
    call(@"https://openrouter.ai/api/v1/auth/keys", @"openrouter", nil, @{ @"code": code, @"code_verifier": secret, @"code_challenge_method": @"S256" }, ^(id json, NSInteger status) {
        id key = [json isKindOfClass:NSDictionary.class] ? json[@"key"] : nil;
        BOOL good = status == 200 && [key isKindOfClass:NSString.class] && [key length];
        [self end:good ? key : nil trouble:good ? nil : @"OpenRouter không nhận đăng nhập này, thử lại"];
    });
}
- (void)safariViewControllerDidFinish:(SFSafariViewController *)c { if (_secret) [self end:nil trouble:nil]; }
- (void)end:(NSString *)key trouble:(NSString *)trouble {
    if (_over) return;
    _over = YES;
    [NSNotificationCenter.defaultCenter removeObserver:self];
    for (dispatch_source_t d in _doors) dispatch_source_cancel(d);
    void (^done)(NSString *, NSString *) = _done; _done = nil;
    PVLog(@"ai: sign-in ok=%d", key != nil);
    void (^close)(void) = ^{ if (done) done(key, trouble); gLogin = nil; };
    if (_page.presentingViewController && !_page.beingDismissed) [_page.presentingViewController dismissViewControllerAnimated:YES completion:close]; else close();
}
@end

#pragma mark - Pages

static void type(UIViewController *from, NSString *title, NSString *message, NSString *was, NSString *hint, BOOL secret, void (^done)(NSString *)) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.text = was; f.placeholder = hint; f.secureTextEntry = secret; f.autocorrectionType = UITextAutocorrectionTypeNo; f.autocapitalizationType = UITextAutocapitalizationTypeNone;
        if (secret) f.textContentType = UITextContentTypeOneTimeCode;      // iOS is not to offer keeping it as a password
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weak = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { done(trim(weak.textFields.firstObject.text)); }]];
    [from presentViewController:a animated:YES completion:nil];
}

@interface PVAITeach : PVMenuController        // one pair, written by hand
@property (nonatomic, copy) NSString *q, *a, *ident;
@end
@implementation PVAITeach
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.ident ? @"Câu đã nhớ" : @"Dạy AI một câu";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(keep)];
}
- (void)keep {
    if (!trim(self.q).length || !trim(self.a).length) { [PVBookUI toast:@"Điền cả câu hỏi và câu trả lời"]; return; }
    if (!PVAITokens(self.q).count) { [PVBookUI toast:@"Câu hỏi quá chung, viết rõ hơn"]; return; }
    load();
    if (self.ident) for (NSDictionary *p in gPairs.copy) if ([p[@"id"] isEqual:self.ident]) [gPairs removeObject:p];
    remember(@{ @"q": trim(self.q), @"a": trim(self.a) });
    [self.navigationController popViewControllerAnimated:YES];
}
- (void)edit:(NSString *)title text:(NSString *)now hint:(NSString *)hint done:(void (^)(NSString *))done {
    PVTextEditController *e = [PVTextEditController new];
    __weak typeof(self) weak = self;
    e.title = title; e.text = now; e.hint = hint; e.onSave = ^(NSString *t) { done(t); [weak refresh]; };
    [self open:e];
}
- (NSArray<PVMenuSection *> *)sections {
    __weak typeof(self) weak = self;
    PVMenuItem *q = [PVMenuItem row:@"Khách hỏi" symbol:@"questionmark.bubble.fill" tone:PVToneOrange value:nil tap:^(UIView *v) { [weak edit:@"Khách hỏi" text:weak.q hint:@"Ví dụ: Shop có ship đi tỉnh không?" done:^(NSString *t) { weak.q = t; }]; }];
    PVMenuItem *a = [PVMenuItem row:@"Trả lời" symbol:@"text.bubble.fill" tone:PVToneBlue value:nil tap:^(UIView *v) { [weak edit:@"Trả lời" text:weak.a hint:@"Viết đúng như bạn muốn gửi. {tên} sẽ được thay bằng tên khách." done:^(NSString *t) { weak.a = t; }]; }];
    q.detail = self.q.length ? self.q : @"Chạm để viết"; a.detail = self.a.length ? self.a : @"Chạm để viết";
    NSMutableArray *all = [NSMutableArray arrayWithObject:[PVMenuSection title:nil style:PVMenuRows items:@[ q, a ] footer:@"Khách hỏi gần giống hệt thì gửi đúng nguyên câu này, không cần hỏi AI. Khách hỏi tương tự thì AI dựa theo câu này để viết."]];
    if (self.ident) {
        PVMenuItem *gone = [PVMenuItem row:@"Quên câu này" symbol:@"trash.fill" tone:PVToneRed value:nil tap:^(UIView *v) {
            typeof(self) me = weak; if (!me) return;
            for (NSDictionary *p in gPairs.copy) if ([p[@"id"] isEqual:me.ident]) [gPairs removeObject:p];
            save();
            [me.navigationController popViewControllerAnimated:YES];
        }];
        gone.leaves = NO;
        [all addObject:[PVMenuSection title:nil style:PVMenuRows items:@[ gone ] footer:nil]];
    }
    return all;
}
@end

@interface PVAIMemory : PVMenuController
@end
@implementation PVAIMemory
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Ghi nhớ của AI"; }
- (void)teach:(NSString *)q answer:(NSString *)a ident:(NSString *)ident { PVAITeach *t = [PVAITeach new]; t.q = q; t.a = a; t.ident = ident; [self open:t]; }
- (NSArray<PVMenuSection *> *)sections {
    load();
    __weak typeof(self) weak = self;
    NSMutableArray *all = [NSMutableArray array], *rows = [NSMutableArray array];
    [all addObject:[PVMenuSection title:nil style:PVMenuRows items:@[ [PVMenuItem row:@"Dạy thêm một câu" symbol:@"plus.circle.fill" tone:PVToneGreen value:nil tap:^(UIView *v) { [weak teach:nil answer:nil ident:nil]; }] ] footer:nil]];
    if (gUnknown.count) {
        for (NSDictionary *u in gUnknown) [rows addObject:[PVMenuItem row:u[@"q"] symbol:@"questionmark" tone:PVToneOrange value:nil tap:^(UIView *v) { [weak teach:u[@"q"] answer:nil ident:nil]; }]];
        PVMenuItem *none = [PVMenuItem row:@"Bỏ qua hết" symbol:@"xmark" tone:PVToneGray value:nil tap:^(UIView *v) { [gUnknown removeAllObjects]; save(); [weak refresh]; }];
        none.leaves = NO; [rows addObject:none];
        [all addObject:[PVMenuSection title:@"Khách hỏi mà AI chưa biết" style:PVMenuRows items:rows footer:@"Chạm một câu để viết câu trả lời, lần sau AI biết."]];
        rows = [NSMutableArray array];
    }
    for (NSDictionary *p in gPairs) {
        PVMenuItem *row = [PVMenuItem row:p[@"q"] symbol:@"checkmark.bubble.fill" tone:PVToneBlue value:nil tap:^(UIView *v) { [weak teach:p[@"q"] answer:p[@"a"] ident:p[@"id"]]; }];
        row.detail = p[@"a"];
        [rows addObject:row];
    }
    [all addObject:[PVMenuSection title:rows.count ? [NSString stringWithFormat:@"Đã nhớ %lu câu", (unsigned long)rows.count] : @"Đã nhớ" style:PVMenuRows items:rows footer:rows.count ? nil : @"Chưa có câu nào. Dạy bằng tay, hoặc mở một chat rồi chọn Học từ chat này."]];
    if (gPairs.count) {
        PVMenuItem *gone = [PVMenuItem row:@"Quên hết" symbol:@"trash.fill" tone:PVToneRed value:nil tap:^(UIView *v) {
            UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Quên hết câu đã nhớ?" message:@"Không lấy lại được." preferredStyle:UIAlertControllerStyleAlert];
            [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
            [a addAction:[UIAlertAction actionWithTitle:@"Quên hết" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { [gPairs removeAllObjects]; save(); [weak refresh]; }]];
            [weak presentViewController:a animated:YES completion:nil];
        }];
        gone.leaves = NO;
        [all addObject:[PVMenuSection title:nil style:PVMenuRows items:@[ gone ] footer:nil]];
    }
    return all;
}
@end

@interface PVAIChoose : PVMenuController       // what to keep of a chat
@property (nonatomic, copy) NSArray<NSDictionary *> *found;
@end
@implementation PVAIChoose { NSMutableIndexSet *_on; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Học từ chat này";
    _on = [NSMutableIndexSet indexSet];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(leave)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(keep)];
}
- (void)leave { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)keep {
    NSUInteger n = _on.count;
    if (!n) { [PVBookUI toast:@"Bật câu muốn AI nhớ đã"]; return; }
    [self.found enumerateObjectsAtIndexes:_on options:0 usingBlock:^(NSDictionary *p, NSUInteger i, BOOL *stop) { remember(p); }];
    [self dismissViewControllerAnimated:YES completion:^{ [PVBookUI toast:[NSString stringWithFormat:@"Đã nhớ %lu câu", (unsigned long)n]]; }];
}
- (NSArray<PVMenuSection *> *)sections {
    NSMutableArray *rows = [NSMutableArray array];
    NSMutableIndexSet *on = _on;
    [self.found enumerateObjectsUsingBlock:^(NSDictionary *p, NSUInteger i, BOOL *stop) {
        [rows addObject:[PVMenuItem toggle:p[@"q"] symbol:@"text.bubble.fill" tone:PVToneBlue detail:p[@"a"] isOn:^BOOL{ return [on containsIndex:i]; } flip:^(BOOL yes) { if (yes) [on addIndex:i]; else [on removeIndex:i]; }]];
    }];
    return @[ [PVMenuSection title:@"Bật câu muốn AI nhớ" style:PVMenuRows items:rows footer:@"Câu có số điện thoại, số tài khoản, email đã được bỏ ra, tên người nhắn đổi thành {tên}. Đừng chọn câu có chuyện riêng: AI có thể dùng lại khi trả lời khách khác."] ];
}
@end
void PVAILearnFromChat(void) {
    NSString *thread = PVChat.threadId;
    if (!thread.length || PVChat.isGroup) { [PVBookUI toast:@"Mở một chat 1-1 trước"]; return; }
    if (PVXHiddenThread(thread.longLongValue, NO) || PVLockHas(thread)) { [PVBookUI toast:@"Chat ẩn hoặc chat khoá không dùng để dạy AI"]; return; }
    NSArray *found = PVAIPairsIn(talkOf(thread, NO, 400), PVChat.displayName);
    if (found.count > 60) found = [found subarrayWithRange:NSMakeRange(found.count - 60, 60)];
    if (!found.count) { [PVBookUI toast:@"Chưa thấy câu hỏi đáp nào. Cuộn lên để tải thêm tin rồi thử lại"]; return; }
    PVAIChoose *c = [PVAIChoose new];
    c.found = found.reverseObjectEnumerator.allObjects;
    [PVBizTop() presentViewController:[[UINavigationController alloc] initWithRootViewController:c] animated:YES completion:nil];
}

@interface PVAICtl : PVMenuController
@end
@implementation PVAICtl
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Trợ lý AI"; }
- (void)viewWillAppear:(BOOL)a {
    [super viewWillAppear:a];
    if (self.navigationController.viewControllers.firstObject == self && self.navigationController.presentingViewController)
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(leave)];
}
- (void)leave { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)check {      // a new key: is it any good, and which model
    NSString *who = service();
    [PVBookUI toast:@"Đang thử kết nối…"];
    __weak typeof(self) weak = self;
    models(^(NSArray<NSString *> *names, NSString *trouble) {
        NSString *pick = PVAIPick(who, names);
        if (![who isEqual:service()]) return;
        if (pick.length && ![names containsObject:model() ?: @""]) [prefs() setObject:pick forKey:[kModel stringByAppendingString:who]];
        [PVBookUI toast:trouble ?: @"Đã nối"];
        [weak refresh];
    });
}
- (void)chooseService {
    NSMutableArray *rows = [NSMutableArray array];
    __weak typeof(self) weak = self;
    NSDictionary *about = @{ @"gemini": @"Có lượt miễn phí. Dán key từ Google AI Studio", @"openai": @"Trả theo lượt dùng, tách khỏi gói ChatGPT", @"claude": @"Trả theo lượt dùng, tách khỏi gói Claude", @"openrouter": @"Đăng nhập là xong, không cần dán key. Một tài khoản dùng nhiều AI", @"other": @"Máy chủ riêng nói chuẩn OpenAI" };
    for (NSDictionary *s in PVAIServices()) {
        PVMenuItem *row = [PVMenuItem row:s[@"name"] symbol:@"sparkles" tone:PVTonePurple value:[s[@"id"] isEqual:service()] ? @"Đang dùng" : nil tap:^(UIView *v) { [prefs() setObject:s[@"id"] forKey:kService]; [weak refresh]; }];
        row.detail = about[s[@"id"]]; row.leaves = NO;
        [rows addObject:row];
    }
    PVMenuPresent(self, @"Dùng AI của", @[ [PVMenuSection title:nil style:PVMenuRows items:rows footer:nil] ]);
}
- (void)chooseModel {
    __weak typeof(self) weak = self;
    [PVBookUI toast:@"Đang lấy danh sách…"];
    NSString *who = service();
    models(^(NSArray<NSString *> *names, NSString *trouble) {
        typeof(self) me = weak;
        if (!me.viewIfLoaded.window || ![who isEqual:service()]) return;
        void (^take)(NSString *) = ^(NSString *n) { if (n.length) [prefs() setObject:n forKey:[kModel stringByAppendingString:who]]; [weak refresh]; };
        NSMutableArray *rows = [NSMutableArray array];
        NSString *pick = PVAIPick(who, names);
        PVMenuItem *own = [PVMenuItem row:@"Tự gõ tên model" symbol:@"keyboard" tone:PVToneGray value:nil tap:^(UIView *v) { if (weak) type(weak, @"Tên model", nil, model(), nil, NO, take); }];
        own.leaves = NO;
        if (trouble) { [PVBookUI toast:trouble]; if (![who isEqual:@"other"]) return; }
        for (NSString *n in pick ? [@[ pick ] arrayByAddingObjectsFromArray:names] : names) {
            if (rows.count && [n isEqual:pick]) continue;
            PVMenuItem *row = [PVMenuItem row:n symbol:@"cpu" tone:PVToneBlue value:[n isEqual:model()] ? @"Đang dùng" : rows.count ? nil : @"Nên dùng" tap:^(UIView *v) { take(n); }];
            row.leaves = NO;
            [rows addObject:row];
            if (rows.count >= 120) break;
        }
        PVMenuPresent(me, @"Model", @[ [PVMenuSection title:nil style:PVMenuRows items:@[ own ] footer:nil], [PVMenuSection title:nil style:PVMenuRows items:rows footer:nil] ]);
    });
}
- (void)write:(NSString *)key title:(NSString *)title hint:(NSString *)hint {
    PVTextEditController *e = [PVTextEditController new];
    __weak typeof(self) weak = self;
    e.title = title; e.text = [prefs() stringForKey:key]; e.hint = hint;
    e.onSave = ^(NSString *t) { [prefs() setObject:t.length > 12000 ? [t substringToIndex:12000] : t ?: @"" forKey:key]; [weak refresh]; };
    [self open:e];
}
- (void)login {
    if (gLogin) return;
    gLogin = [PVAILogin new];
    __weak typeof(self) weak = self;
    [gLogin startFrom:self done:^(NSString *key, NSString *trouble) {
        if (!key) { if (trouble) [PVBookUI toast:trouble]; return; }
        if (!keep(@"openrouter", key)) { [PVBookUI toast:@"iPhone không cho lưu key"]; return; }
        [weak refresh]; [weak check];
    }];
}
- (void)tryIt {
    __weak typeof(self) weak = self;
    agree(self, ^{
        if (weak) type(weak, @"Khách nhắn gì?", nil, nil, @"Ví dụ: shop ơi áo này bao nhiêu", NO, ^(NSString *q) {
            if (!q.length) return;
            load();
            void (^show)(NSString *, NSString *) = ^(NSString *title, NSString *words) {
                UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:words preferredStyle:UIAlertControllerStyleAlert];
                [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                [weak presentViewController:a animated:YES completion:nil];
            };
            NSDictionary *same = PVAISame(gPairs, q);
            if (same) { show(@"Đúng mẫu đã nhớ", [PVBook.shared fill:same[@"a"] name:nil]); return; }
            [PVBookUI toast:@"AI đang soạn…"];
            NSDictionary *know = knowledge(q); NSArray *examples = PVAIRecall(gPairs, q, 6);
            think(PVAIRules(know, examples, YES), PVAIAsk(@[ @{ @"me": @NO, @"text": q } ], nil, q, nil), ^(NSString *words, NSString *trouble) {
                NSMutableString *own = [NSMutableString string];
                for (NSString *k in know) [own appendFormat:@"%@\n", know[k]];
                for (NSDictionary *e in examples) [own appendFormat:@"%@\n", e[@"pair"][@"a"]];
                if (!words) show(@"Chưa được", trouble);
                else if (PVAIDoesNotKnow(words)) show(@"AI chưa biết câu này", @"Khi tự trả lời, AI sẽ không gửi gì cho câu này. Thêm vào Thông tin shop hoặc dạy một câu là được.");
                else if (!PVAISafe(words, own)) show(@"Sẽ không tự gửi", [words stringByAppendingString:@"\n\nCó số hoặc link không nằm trong thông tin bạn đã ghi."]);
                else show(@"Sẽ trả lời", [PVBook.shared fill:words name:nil]);
            });
        });
    });
}
- (NSArray<PVMenuSection *> *)sections {
    load();
    __weak typeof(self) weak = self;
    NSString *who = service(), *name = PVAIService(who)[@"name"];
    NSMutableArray *all = [NSMutableArray array], *link = [NSMutableArray array];
    PVMenuItem *(^row)(NSString *, NSString *, PVTone, NSString *, void (^)(UIView *)) = ^(NSString *title, NSString *symbol, PVTone tone, NSString *value, void (^tap)(UIView *)) { return [PVMenuItem row:title symbol:symbol tone:tone value:value tap:tap]; };
    [link addObject:row(@"Dùng AI của", @"sparkles", PVTonePurple, name ?: @"Chọn", ^(UIView *v) { [weak chooseService]; })];
    if ([who isEqual:@"openrouter"]) [link addObject:row(keyOf(who) ? @"Đăng nhập lại OpenRouter" : @"Đăng nhập OpenRouter", @"person.badge.key.fill", PVToneGreen, nil, ^(UIView *v) { [weak login]; })];
    if ([who isEqual:@"other"]) [link addObject:row(@"Địa chỉ máy chủ", @"server.rack", PVToneTeal, [NSURL URLWithString:base() ?: @""].host ?: @"Chưa có", ^(UIView *v) {
        if (weak) type(weak, @"Địa chỉ máy chủ", @"Bắt đầu bằng https://, thường kết thúc bằng /v1", [prefs() stringForKey:kBase], @"https://…/v1", NO, ^(NSString *t) {
            if (!PVAIBase(t)) { [PVBookUI toast:@"Địa chỉ phải là https:// và có tên miền"]; return; }
            // The key belongs to the old address.
            if (![PVAIBase(t) isEqual:base()]) keep(@"other", nil);
            [prefs() setObject:PVAIBase(t) forKey:kBase]; [prefs() removeObjectForKey:[kModel stringByAppendingString:@"other"]]; [weak refresh];
        });
    })];
    if (who) {
        [link addObject:row(@"API key", @"key.fill", PVToneOrange, keyOf(who) ? @"Đã lưu" : @"Chưa có", ^(UIView *v) {
            if (weak) type(weak, [@"API key của " stringByAppendingString:name], @"Lưu trong Keychain của iPhone này, chỉ gửi tới đúng nhà cung cấp. Để trống rồi Lưu là xoá key.", nil, @"Dán key vào đây", YES, ^(NSString *t) {
                if (!keep(who, t)) { [PVBookUI toast:@"iPhone không cho lưu key"]; return; }
                [weak refresh];
                if (t.length) [weak check]; else [PVBookUI toast:@"Đã xoá key"];
            });
        })];
        if ([PVAIService(who)[@"key"] length]) [link addObject:row(@"Lấy key ở đâu", @"safari.fill", PVToneBlue, nil, ^(UIView *v) { [UIApplication.sharedApplication openURL:[NSURL URLWithString:PVAIService(who)[@"key"]] options:@{} completionHandler:nil]; })];
        if (connected()) [link addObject:row(@"Model", @"cpu", PVToneTeal, model() ?: @"Tự chọn", ^(UIView *v) { [weak chooseModel]; })];
    }
    [all addObject:[PVMenuSection title:@"Kết nối" style:PVMenuRows items:link footer:@"Chi phí tính vào tài khoản AI của bạn. iOSVN không thấy key và tin nhắn."]];
    if (!connected()) return all;
    [all addObject:[PVMenuSection title:@"AI cần biết" style:PVMenuRows items:@[
        row(@"Thông tin shop", @"storefront.fill", PVToneOrange, [prefs() stringForKey:kShop].length ? @"Đã ghi" : @"Chưa có", ^(UIView *v) { [weak write:kShop title:@"Thông tin shop" hint:@"Ghi bảng giá, địa chỉ, giờ mở cửa, phí giao, đổi trả, bảo hành, số tài khoản… Câu nào khách hay hỏi thì ghi vào. AI chỉ nói những gì có ở đây, trong Sản phẩm, Mẫu trả lời và câu đã nhớ."]; }),
        row(@"Xưng hô và giọng văn", @"textformat", PVTonePink, [prefs() stringForKey:kTone].length ? @"Đã ghi" : nil, ^(UIView *v) { [weak write:kTone title:@"Xưng hô và giọng văn" hint:@"Ví dụ: Xưng em, gọi khách là anh chị. Ngắn gọn, thân thiện, mở đầu bằng Dạ."]; }),
        row(@"Ghi nhớ của AI", @"brain.head.profile", PVTonePurple, gUnknown.count ? [NSString stringWithFormat:@"%lu câu chờ dạy", (unsigned long)gUnknown.count] : gPairs.count ? [NSString stringWithFormat:@"%lu câu", (unsigned long)gPairs.count] : nil, ^(UIView *v) { [weak open:[PVAIMemory new]]; }),
        row(@"Hỏi thử", @"play.circle.fill", PVToneGreen, nil, ^(UIView *v) { [weak tryIt]; }),
    ] footer:nil]];
    BOOL reply = [prefs() boolForKey:PVReplyKeyEnabled];
    [all addObject:[PVMenuSection title:@"Tự trả lời" style:PVMenuRows items:@[
        [PVMenuItem toggle:@"AI tự trả lời khách" symbol:@"bolt.fill" tone:PVToneBlue detail:reply ? @"Tin khớp từ khoá thì gửi mẫu, còn lại để AI" : @"Cần bật thêm Tự trả lời ở menu chính" isOn:^BOOL{ return PVAIAlone(); } flip:^(BOOL on) {
            if (!on) { [prefs() setBool:NO forKey:kAlone]; return; }
            if (weak) agree(weak, ^{ [prefs() setBool:YES forKey:kAlone]; [weak refresh]; });
            [weak performSelector:@selector(refresh) withObject:nil afterDelay:.3];
        }],
        [PVMenuItem toggle:@"Chỉ khách trong Sổ khách" symbol:@"person.2.fill" tone:PVToneOrange detail:@"Bạn bè, người nhà không nhận câu của AI" isOn:^BOOL{ return [prefs() boolForKey:kBook]; } flip:^(BOOL on) { [prefs() setBool:on forKey:kBook]; }],
        [PVMenuItem toggle:@"Ghi rõ là AI trả lời" symbol:@"info.circle.fill" tone:PVToneTeal detail:@"Thêm một dòng ở câu đầu tiên" isOn:^BOOL{ return ![prefs() boolForKey:kNoTell]; } flip:^(BOOL on) { [prefs() setBool:!on forKey:kNoTell]; }],
    ] footer:@"Giá, số tài khoản, phần trăm hay link không có trong thông tin bạn ghi thì AI không được tự gửi: khách nhận tin vắng mặt và câu hỏi được ghi lại để bạn dạy. Không trả lời nhóm, OA, chat ẩn. Tối đa 8 câu một giờ cho mỗi người."]];
    [all addObject:[PVMenuSection title:@"Trong khung chat" style:PVMenuRows items:@[
        [PVMenuItem toggle:@"AI trả lời khi giữ tin nhắn" symbol:@"hand.tap.fill" tone:PVToneGreen detail:@"Soạn sẵn vào ô nhập, bạn xem rồi gửi" isOn:^BOOL{ return ![prefs() boolForKey:kNoMenu]; } flip:^(BOOL on) { [prefs() setBool:!on forKey:kNoMenu]; }],
        [PVMenuItem toggle:@"Nhớ câu AI soạn mà bạn đã gửi" symbol:@"checkmark.bubble.fill" tone:PVTonePurple detail:@"Nhớ cả phần bạn sửa, chỉ chat 1-1" isOn:^BOOL{ return ![prefs() boolForKey:kNoLearn]; } flip:^(BOOL on) { [prefs() setBool:!on forKey:kNoLearn]; }],
    ] footer:@"Gõ sẵn vài chữ ý chính vào ô nhập rồi nhờ AI, nó viết lại thành câu trọn vẹn."]];
    return all;
}
@end
UIViewController *PVAIController(void) { return [PVAICtl new]; }
