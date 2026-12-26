// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
#import "PVTranslate.h"
#import "PVMenu.h"
#import "PVBook.h"
#import "PVBookUI.h"
#import "PVComposer.h"
#import "PVLog.h"
#import <AVFoundation/AVFoundation.h>
#import <NaturalLanguage/NaturalLanguage.h>
#import <objc/message.h>
#import <objc/runtime.h>

NSInteger const PVTranslateMenuType = 771202;
static NSString *const kInMenu = @"pvx.tr.menu", *const kOverField = @"pvx.tr.field", *const kEngine = @"pvx.tr.engine";
static NSString *const kTheirs = @"pvx.tr.theirs", *const kMine = @"pvx.tr.mine", *const kChats = @"pvx.tr.chats", *const kLately = @"pvx.tr.lately";
typedef NS_ENUM(NSInteger, PVEngine) { PVEngineUnset, PVEngineGoogle, PVEnginePhone };

static NSUserDefaults *prefs(void) { return NSUserDefaults.standardUserDefaults; }
static BOOL on(NSString *key) { return [prefs() objectForKey:key] ? [prefs() boolForKey:key] : YES; }
static id ask(id target, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    return [target respondsToSelector:sel] ? ((id (*)(id, SEL))objc_msgSend)(target, sel) : nil;
}
static BOOL hasWords(NSString *text) {
    return [text isKindOfClass:NSString.class] && [text rangeOfCharacterFromSet:NSCharacterSet.letterCharacterSet].location != NSNotFound;
}

#pragma mark - Languages

static NSArray<NSArray<NSString *> *> *languages(void) {
    static NSArray *all; static dispatch_once_t once;
    dispatch_once(&once, ^{ all = @[
        @[ @"vi", @"Tiếng Việt" ], @[ @"en", @"Tiếng Anh" ], @[ @"zh-CN", @"Tiếng Trung giản thể" ], @[ @"zh-TW", @"Tiếng Trung phồn thể" ],
        @[ @"ja", @"Tiếng Nhật" ], @[ @"ko", @"Tiếng Hàn" ], @[ @"th", @"Tiếng Thái" ], @[ @"lo", @"Tiếng Lào" ], @[ @"km", @"Tiếng Khmer" ],
        @[ @"my", @"Tiếng Miến Điện" ], @[ @"id", @"Tiếng Indonesia" ], @[ @"ms", @"Tiếng Mã Lai" ], @[ @"tl", @"Tiếng Philippines" ],
        @[ @"hi", @"Tiếng Hindi" ], @[ @"fr", @"Tiếng Pháp" ], @[ @"de", @"Tiếng Đức" ], @[ @"es", @"Tiếng Tây Ban Nha" ],
        @[ @"pt", @"Tiếng Bồ Đào Nha" ], @[ @"it", @"Tiếng Ý" ], @[ @"nl", @"Tiếng Hà Lan" ], @[ @"ru", @"Tiếng Nga" ],
        @[ @"uk", @"Tiếng Ukraina" ], @[ @"pl", @"Tiếng Ba Lan" ], @[ @"tr", @"Tiếng Thổ Nhĩ Kỳ" ], @[ @"ar", @"Tiếng Ả Rập" ],
    ]; });
    return all;
}
static NSString *nameOf(NSString *code) {
    for (NSArray *pair in languages()) if ([pair[0] isEqualToString:code]) return pair[1];
    NSString *name = code.length ? [[NSLocale localeWithLocaleIdentifier:@"vi"] localizedStringForLanguageCode:code] : nil;
    return name.length ? [name stringByReplacingCharactersInRange:NSMakeRange(0,1) withString:[name substringToIndex:1].localizedUppercaseString] : @"Tự nhận ngôn ngữ";
}
static NSString *appleCode(NSString *code) {
    return [code isEqualToString:@"zh-CN"] ? @"zh-Hans" : [code isEqualToString:@"zh-TW"] ? @"zh-Hant" : code;
}
static NSString *commonCode(NSString *code) {
    return [code isEqualToString:@"zh-Hans"] ? @"zh-CN" : [code isEqualToString:@"zh-Hant"] ? @"zh-TW" : code;
}
static NSString *theirs(void) { return [prefs() stringForKey:kTheirs] ?: @"vi"; }
static NSString *mine(NSString *thread) {
    NSString *own = thread ? [prefs() dictionaryForKey:kChats][thread] : nil;
    return [own isKindOfClass:NSString.class] ? own : [prefs() stringForKey:kMine] ?: @"en";
}
// Each chat keeps the language last used in it; a new chat starts with the common one.
static void setMine(NSString *thread, NSString *code) {
    if (!thread.length) { [prefs() setObject:code forKey:kMine]; return; }
    NSMutableDictionary *all = [[prefs() dictionaryForKey:kChats] mutableCopy] ?: [NSMutableDictionary dictionary];
    if (all.count > 300) [all removeAllObjects];
    all[thread] = code;
    [prefs() setObject:all forKey:kChats];
}
static UIMenu *languageMenu(NSString *chosen, void (^pick)(NSString *code)) {
    // Five at hand: the one in use, those picked lately, then the common ones. The rest wait one tap away,
    // so the list no longer covers the chat. No title: iOS draws it over the rows once a list scrolls.
    NSMutableOrderedSet<NSString *> *near = [NSMutableOrderedSet orderedSet];
    if (chosen.length) [near addObject:chosen];
    [near addObjectsFromArray:[prefs() stringArrayForKey:kLately] ?: @[]];
    [near addObjectsFromArray:@[ @"en", @"vi", @"zh-CN", @"ko", @"ja" ]];
    NSArray<NSString *> *first = [near.array subarrayWithRange:NSMakeRange(0, 5)];
    UIAction *(^row)(NSString *) = ^UIAction *(NSString *code) {
        NSString *name = [nameOf(code) stringByReplacingOccurrencesOfString:@"Tiếng " withString:@""];
        UIAction *one = [UIAction actionWithTitle:name image:nil identifier:nil handler:^(UIAction *a) {
            NSMutableOrderedSet *lately = [NSMutableOrderedSet orderedSetWithObject:code];
            [lately addObjectsFromArray:[prefs() stringArrayForKey:kLately] ?: @[]];
            [prefs() setObject:[lately.array subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)4, lately.count))] forKey:kLately];
            pick(code);
        }];
        one.accessibilityLabel = nameOf(code);
        if ([code isEqualToString:chosen]) one.state = UIMenuElementStateOn;
        return one;
    };
    NSMutableArray *rows = [NSMutableArray array], *rest = [NSMutableArray array];
    for (NSString *code in first) [rows addObject:row(code)];
    for (NSArray *pair in languages()) if (![first containsObject:pair[0]]) [rest addObject:row(pair[0])];
    [rows addObject:[UIMenu menuWithTitle:@"Tiếng khác" image:[UIImage systemImageNamed:@"ellipsis"] identifier:nil options:0 children:rest]];
    return [UIMenu menuWithTitle:@"" children:rows];
}

#pragma mark - Engines

typedef void (^PVTranslated)(NSString *text, NSString *from, NSString *trouble);

static BOOL phoneCan(void) {
    if (@available(iOS 18.0, *)) return [NSClassFromString(@"_TtC13ZATranslation27ZCFNativeTranslationManager") respondsToSelector:NSSelectorFromString(@"shared")];
    return NO;
}
static void withGoogle(NSString *text, NSString *to, PVTranslated done) {
    NSURLComponents *form = [NSURLComponents new];
    form.queryItems = @[ [NSURLQueryItem queryItemWithName:@"q" value:text] ];
    // The words travel in the body, never in the address. A plus sign stands for a space there.
    NSString *body = [form.percentEncodedQuery stringByReplacingOccurrencesOfString:@"+" withString:@"%2B"];
    NSString *where = [@"https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&dt=t&dj=1&tl=" stringByAppendingString:to];
    NSMutableURLRequest *ask = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:where] cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:12];
    ask.HTTPMethod = @"POST";
    [ask setValue:@"application/x-www-form-urlencoded;charset=utf-8" forHTTPHeaderField:@"Content-Type"];
    ask.HTTPBody = [body dataUsingEncoding:NSUTF8StringEncoding];
    static NSURLSession *session; static dispatch_once_t once;
    dispatch_once(&once, ^{ session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration]; });
    [[session dataTaskWithRequest:ask completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger code = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        NSMutableString *out = [NSMutableString string];
        NSString *from = nil;
        id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if ([json isKindOfClass:NSDictionary.class]) {
            id parts = json[@"sentences"], src = json[@"src"];
            if ([parts isKindOfClass:NSArray.class])
                for (id part in parts)
                    if ([part isKindOfClass:NSDictionary.class] && [part[@"trans"] isKindOfClass:NSString.class]) [out appendString:part[@"trans"]];
            if ([src isKindOfClass:NSString.class]) from = src;
        }
        NSString *trouble = out.length ? nil : error ? @"Không có mạng, hoặc mạng đang chậm." : code == 429 ? @"Google đang giới hạn lượt dịch. Thử lại sau ít phút." : @"Google chưa trả lời được. Thử lại sau.";
        if (trouble) PVLog(@"translate: google status %ld error %ld", (long)code, (long)error.code);
        dispatch_async(dispatch_get_main_queue(), ^{ done(out.length ? out : nil, from, trouble); });
    }] resume];
}
static NSString *guess(NSString *text) {
    NLLanguageRecognizer *eye = [NLLanguageRecognizer new];
    [eye processString:text];
    return eye.dominantLanguage;
}
// Apple's own translator, which works without a network once its languages are on the phone.
// Zalo brings the bridge to it, as Apple offers it to Swift alone.
static void withPhone(NSString *text, NSString *to, PVTranslated done) {
    __block BOOL over = NO;
    NSString *from = guess(text);
    void (^finish)(NSString *, NSString *) = ^(NSString *result, NSString *trouble) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (over) return;
            over = YES;
            done(result, commonCode(from), trouble);
        });
    };
    NSString *missing = @"iPhone chưa có gói ngôn ngữ này. Mở bảng Dịch của iPhone để tải về, rồi thử lại.";
    id bridge = phoneCan() ? ask(NSClassFromString(@"_TtC13ZATranslation27ZCFNativeTranslationManager"), @"shared") : nil;
    SEL go = NSSelectorFromString(@"preloadTranslationsFor:source:target:completion:");
    if (![bridge respondsToSelector:go]) { finish(nil, @"Máy dịch của iPhone cần iOS 18 trở lên."); return; }
    if ([from isEqualToString:appleCode(to)]) { finish(text, nil); return; }
    void (^answer)(NSArray *, NSString *, double) = ^(NSArray *results, NSString *source, double time) {
        id first = [results isKindOfClass:NSArray.class] ? results.firstObject : nil;
        BOOL good = [first isKindOfClass:NSString.class] && [first length] > 0;
        finish(good ? first : nil, good ? nil : missing);
    };
    ((void (*)(id, SEL, id, id, id, id))objc_msgSend)(bridge, go, @[ text ], from, appleCode(to), answer);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 12 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ finish(nil, missing); });
}
static void translate(NSString *text, NSString *to, PVTranslated done) {
    if (text.length > 4500) text = [text substringToIndex:[text rangeOfComposedCharacterSequenceAtIndex:4500].location];
    if ([prefs() integerForKey:kEngine] == PVEnginePhone) withPhone(text, to, done); else withGoogle(text, to, done);
}
static BOOL systemSheet(UIViewController *from, NSString *text) {
    Class type = NSClassFromString(@"_TtC13ZATranslation20ZATranslationManager");
    SEL can = NSSelectorFromString(@"isTranslationSupported"), show = NSSelectorFromString(@"showTranslateTextOnViewController:text:source:");
    id manager = [type respondsToSelector:can] && ((BOOL (*)(id, SEL))objc_msgSend)(type, can) ? ask(type, @"shared") : nil;
    if (!from || ![manager respondsToSelector:show]) return NO;
    ((void (*)(id, SEL, id, id, NSInteger))objc_msgSend)(manager, show, from, text, 0);
    return YES;
}
// Asked once, before the first word leaves the phone; the answer can be changed in the menu.
static void withEngine(UIViewController *from, void (^go)(void)) {
    if ([prefs() integerForKey:kEngine] != PVEngineUnset) { go(); return; }
    PVMenuItem *google = [PVMenuItem row:@"Google" symbol:@"globe" tone:PVToneBlue value:nil tap:^(UIView *v) { [prefs() setInteger:PVEngineGoogle forKey:kEngine]; go(); }];
    google.detail = @"Nhanh, nhiều thứ tiếng. Câu cần dịch được gửi tới Google";
    NSMutableArray *rows = [NSMutableArray arrayWithObject:google];
    if (phoneCan()) {
        PVMenuItem *phone = [PVMenuItem row:@"iPhone tự dịch" symbol:@"iphone" tone:PVToneGreen value:nil tap:^(UIView *v) { [prefs() setInteger:PVEnginePhone forKey:kEngine]; go(); }];
        phone.detail = @"Kín đáo, chữ không rời máy. Cần tải gói ngôn ngữ, ít thứ tiếng hơn";
        [rows addObject:phone];
    }
    PVMenuPresent(from, @"Dịch bằng gì?", @[ [PVMenuSection title:nil style:PVMenuRows items:rows footer:@"Chỉ câu bạn bấm Dịch mới được gửi đi. Đổi lại trong Zalỏ Business, mục Dịch tin nhắn."] ]);
}

#pragma mark - The card of a message

@interface PVTranslateCard : UIViewController
@property (nonatomic, copy) NSString *text, *to, *thread;
@end
@implementation PVTranslateCard {
    UILabel *_from, *_original;
    UITextView *_result;
    UIButton *_into, *_copy, *_speak, *_apple;
    UIActivityIndicatorView *_wait;
    AVSpeechSynthesizer *_voice;
    NSUInteger _ticket;
    BOOL _chosen;
}
- (UIButton *)button:(NSString *)title symbol:(NSString *)symbol action:(SEL)action {
    UIButtonConfiguration *look = UIButtonConfiguration.tintedButtonConfiguration;
    look.title = title;
    look.image = [UIImage systemImageNamed:symbol withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightSemibold]];
    look.imagePadding = 8;
    look.buttonSize = UIButtonConfigurationSizeLarge;
    look.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    UIButton *b = [UIButton buttonWithConfiguration:look primaryAction:nil];
    if (action) [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Dịch";
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.view.tintColor = PVBizOrange();
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(shut)];
    _from = [UILabel new];
    _from.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    _from.textColor = UIColor.secondaryLabelColor;
    _from.text = @"Tin gốc";
    _original = [UILabel new];
    _original.font = [UIFont systemFontOfSize:17];
    _original.textColor = UIColor.secondaryLabelColor;
    _original.numberOfLines = 5;
    _original.text = self.text;
    _into = [UIButton buttonWithType:UIButtonTypeSystem];
    _into.showsMenuAsPrimaryAction = YES;
    _into.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    _result = [UITextView new];
    _result.editable = NO; _result.scrollEnabled = NO;
    _result.backgroundColor = UIColor.clearColor;
    _result.textContainerInset = UIEdgeInsetsZero; _result.textContainer.lineFragmentPadding = 0;
    _result.font = [UIFont systemFontOfSize:22 weight:UIFontWeightMedium];
    _result.textColor = UIColor.labelColor;
    _wait = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    _wait.hidesWhenStopped = YES;
    _copy = [self button:@"Chép" symbol:@"doc.on.doc" action:@selector(take)];
    _speak = [self button:@"Nghe" symbol:@"speaker.wave.2.fill" action:@selector(say)];
    _apple = [self button:@"Mở bảng Dịch của iPhone" symbol:@"iphone" action:@selector(apple)];
    _apple.hidden = YES;
    UIStackView *keys = [[UIStackView alloc] initWithArrangedSubviews:@[ _copy, _speak ]];
    keys.spacing = 12; keys.distribution = UIStackViewDistributionFillEqually;
    UIView *line = [UIView new];
    line.backgroundColor = UIColor.separatorColor;
    [line.heightAnchor constraintEqualToConstant:1 / UIScreen.mainScreen.scale].active = YES;
    UIStackView *words = [[UIStackView alloc] initWithArrangedSubviews:@[ _from, _original, line, _into, _wait, _result ]];
    words.axis = UILayoutConstraintAxisVertical; words.spacing = 8; words.alignment = UIStackViewAlignmentFill;
    [words setCustomSpacing:16 afterView:_original]; [words setCustomSpacing:14 afterView:line];
    words.layoutMargins = UIEdgeInsetsMake(18, 18, 20, 18); words.layoutMarginsRelativeArrangement = YES;
    words.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    words.layer.cornerRadius = 22; words.layer.cornerCurve = kCACornerCurveContinuous;
    UIStackView *all = [[UIStackView alloc] initWithArrangedSubviews:@[ words, keys, _apple ]];
    all.axis = UILayoutConstraintAxisVertical; all.spacing = 16;
    all.translatesAutoresizingMaskIntoConstraints = NO;
    UIScrollView *page = [UIScrollView new];
    page.translatesAutoresizingMaskIntoConstraints = NO;
    page.alwaysBounceVertical = YES;
    [page addSubview:all];
    [self.view addSubview:page];
    [NSLayoutConstraint activateConstraints:@[
        [page.topAnchor constraintEqualToAnchor:self.view.topAnchor], [page.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [page.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor], [page.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [all.topAnchor constraintEqualToAnchor:page.contentLayoutGuide.topAnchor constant:12], [all.bottomAnchor constraintEqualToAnchor:page.contentLayoutGuide.bottomAnchor constant:-24],
        [all.leadingAnchor constraintEqualToAnchor:page.frameLayoutGuide.leadingAnchor constant:16], [all.trailingAnchor constraintEqualToAnchor:page.frameLayoutGuide.trailingAnchor constant:-16],
    ]];
    [self run];
}
- (void)shut { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)viewDidDisappear:(BOOL)a { [super viewDidDisappear:a]; [_voice stopSpeakingAtBoundary:AVSpeechBoundaryImmediate]; }
- (void)run {
    __weak typeof(self) weak = self;
    NSUInteger ticket = ++_ticket;
    UIButtonConfiguration *look = UIButtonConfiguration.plainButtonConfiguration;
    look.attributedTitle = [[NSAttributedString alloc] initWithString:nameOf(self.to) attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold] }];
    look.image = [UIImage systemImageNamed:@"chevron.up.chevron.down" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightSemibold]];
    look.imagePlacement = NSDirectionalRectEdgeTrailing; look.imagePadding = 6;
    look.contentInsets = NSDirectionalEdgeInsetsMake(6, 0, 6, 0);
    _into.configuration = look;
    _into.accessibilityHint = @"Đổi ngôn ngữ dịch sang";
    _into.menu = languageMenu(self.to, ^(NSString *code) {
        PVTranslateCard *me = weak;
        if (!me) return;
        me->_chosen = YES; me.to = code;
        [me run];
    });
    [_voice stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
    _result.text = nil; _apple.hidden = YES; _copy.enabled = _speak.enabled = NO;
    [_wait startAnimating];
    translate(self.text, self.to, ^(NSString *text, NSString *from, NSString *trouble) {
        PVTranslateCard *me = weak;
        if (!me || ticket != me->_ticket) return;
        // Held a message already in one's own language: show it in the other one.
        if (!me->_chosen && text && [from isEqualToString:me.to]) {
            NSString *other = mine(me.thread);
            me->_chosen = YES;
            if (![other isEqualToString:me.to]) { me.to = other; [me run]; return; }
        }
        [me->_wait stopAnimating];
        if (from.length) me->_from.text = nameOf(from);
        me->_result.text = text ?: trouble;
        me->_result.textColor = text ? UIColor.labelColor : UIColor.secondaryLabelColor;
        me->_copy.enabled = me->_speak.enabled = text.length > 0;
        me->_apple.hidden = text.length > 0 || [prefs() integerForKey:kEngine] != PVEnginePhone;
    });
}
- (void)take {
    UIPasteboard.generalPasteboard.string = _result.text;
    UIButtonConfiguration *look = _copy.configuration;
    look.title = @"Đã chép";
    _copy.configuration = look;
}
- (void)say {
    if (_voice.speaking) { [_voice stopSpeakingAtBoundary:AVSpeechBoundaryImmediate]; return; }
    if (!_voice) { _voice = [AVSpeechSynthesizer new]; _voice.usesApplicationAudioSession = NO; }
    AVSpeechUtterance *line = [AVSpeechUtterance speechUtteranceWithString:_result.text];
    line.voice = [AVSpeechSynthesisVoice voiceWithLanguage:[self.to isEqualToString:@"vi"] ? @"vi-VN" : self.to];
    [_voice speakUtterance:line];
}
- (void)apple { if (!systemSheet(self, self.text)) [PVBookUI toast:@"iPhone này chưa có bảng Dịch"]; }
@end

void PVTranslateMessage(id chat) {
    NSString *text = ask(chat, @"getMessageForTranslate");
    if (!hasWords(text)) text = ask(chat, @"message");
    UIViewController *from = PVBizTop();
    if (!hasWords(text)) { [PVBookUI toast:@"Tin này không có chữ để dịch"]; return; }
    NSString *thread = PVChat.threadId;
    withEngine(from, ^{
        PVTranslateCard *card = [PVTranslateCard new];
        card.text = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        card.to = theirs(); card.thread = thread;
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:card];
        UISheetPresentationController *sheet = nav.sheetPresentationController;
        sheet.detents = @[ UISheetPresentationControllerDetent.mediumDetent, UISheetPresentationControllerDetent.largeDetent ];
        sheet.prefersGrabberVisible = YES;
        sheet.preferredCornerRadius = 28;
        [PVBizTop() presentViewController:nav animated:YES completion:nil];
    });
}

#pragma mark - The menu of a held message

static NSInteger typeOf(id item) {
    SEL sel = NSSelectorFromString(@"menuType");
    return [item respondsToSelector:sel] ? ((NSInteger (*)(id, SEL))objc_msgSend)(item, sel) : 0;
}
BOOL PVTranslateInMenu(NSArray *items) {
    if (![items isKindOfClass:NSArray.class]) return NO;
    for (id item in items) if (typeOf(item) == PVTranslateMenuType) return YES;
    return NO;
}
NSArray *PVTranslateMenu(NSArray *items, id chat) {
    if (!on(kInMenu) || ![items isKindOfClass:NSArray.class] || !items.count || PVTranslateInMenu(items)) return items;
    if (!hasWords(ask(chat, @"getMessageForTranslate"))) return items;
    Class model = NSClassFromString(@"ContextMenuViewModel"), ink = NSClassFromString(@"ZDSColor");
    id item = [model new], word = ask(ink, @"text_primary"), green = ask(ink, @"accent_green_icon");
    if (!word || !green) return items;
    for (NSString *name in @[ @"setText:", @"setIconImage:", @"setMenuType:", @"setTextColor:", @"setIconColor:", @"setDisabledTextColor:", @"setDisabledIconColor:" ])
        if (![item respondsToSelector:NSSelectorFromString(name)]) return items;
    void (^set)(NSString *, id) = ^(NSString *name, id value) { if (value) ((void (*)(id, SEL, id))objc_msgSend)(item, NSSelectorFromString(name), value); };
    set(@"setText:", @"Dịch");
    UIImage *sign = ask(NSClassFromString(@"ZDSIcon"), @"zds_ic_translator_line_32");
    set(@"setIconImage:", [sign isKindOfClass:UIImage.class] ? sign : [UIImage systemImageNamed:@"character.bubble"]);
    set(@"setTextColor:", word);
    set(@"setIconColor:", green);
    set(@"setDisabledTextColor:", ask(ink, @"text_disabled"));
    set(@"setDisabledIconColor:", ask(ink, @"icon_disabled"));
    ((void (*)(id, SEL, NSInteger))objc_msgSend)(item, NSSelectorFromString(@"setMenuType:"), PVTranslateMenuType);
    NSMutableArray *menu = [NSMutableArray arrayWithCapacity:items.count + 1];
    for (id other in items) {
        NSString *title = ask(other, @"text");   // Zalo's own one, where it has it, gives way
        if ([title isKindOfClass:NSString.class] && ([title hasPrefix:@"Dịch"] || [title hasPrefix:@"Translate"])) continue;
        [menu addObject:other];
    }
    [menu insertObject:item atIndex:MIN((NSUInteger)3, menu.count)];   // the end of the first row
    return menu;
}

#pragma mark - Over the message field

static UIView *growing(UIViewController *chat) {
    id field = nil;
    @try { field = [chat valueForKey:@"textView"]; } @catch (NSException *e) {}
    return [field isKindOfClass:UIView.class] ? field : nil;
}
static UITextView *editor(UIViewController *chat) {
    id view = growing(chat);
    for (NSString *name in @[ @"internalTextView", @"textView" ]) view = ask(view, name) ?: view;
    return [view isKindOfClass:UITextView.class] ? view : nil;
}
static NSString *written(UITextView *view) {
    NSString *text = ask(view, @"getRealText");
    return [text isKindOfClass:NSString.class] ? text : view.text;
}
// The same steps Zalo takes when it puts a whole text into its field.
static void fillIn(UIViewController *chat, UITextView *view, NSString *text) {
    @try {
        SEL draft = NSSelectorFromString(@"setDraftText:withData:"), reset = NSSelectorFromString(@"resetCommand");
        view.text = @"";
        if ([view respondsToSelector:draft]) {
            ((void (*)(id, SEL, id, id))objc_msgSend)(view, draft, text, @{});
            if ([view respondsToSelector:reset]) ((void (*)(id, SEL))objc_msgSend)(view, reset);
        } else [view insertText:text];
        view.selectedRange = NSMakeRange(view.textStorage.length, 0);
        UIView *field = growing(chat);
        for (NSArray *pair in @[ @[ field ?: view, @"refreshHeight" ], @[ chat, @"changeFunctionBtnToSendText" ] ]) {
            SEL sel = NSSelectorFromString(pair[1]);
            if ([pair[0] respondsToSelector:sel]) ((void (*)(id, SEL))objc_msgSend)(pair[0], sel);
        }
    } @catch (NSException *e) { PVLog(@"translate: field refused %@", e.reason); }
}

NSString *PVTranslateWritten(UIViewController *chat) { UITextView *v = chat ? editor(chat) : nil; return v ? written(v) : nil; }
void PVTranslateFill(UIViewController *chat, NSString *text) { UITextView *v = editor(chat); if (v) fillIn(chat, v, text); }

@interface PVTranslateBar : UIView
@property (nonatomic, weak) UIViewController *chat;
- (void)sync;
@end
static __weak UIView *stickers;
static char barKey;
static const CGFloat kArrow = 34;   // the part of the pill that opens the list

@implementation PVTranslateBar {
    UIButton *_go, *_pick;
    NSString *_before, *_after, *_shown;
    BOOL _busy, _up;
}
static UIButtonConfiguration *glassLook(void) {
    SEL sel = NSSelectorFromString(@"glassButtonConfiguration");   // iOS 26, drawn by the system
    if ([UIButtonConfiguration respondsToSelector:sel]) return ((id (*)(id, SEL))objc_msgSend)(UIButtonConfiguration.class, sel);
    UIButtonConfiguration *look = UIButtonConfiguration.grayButtonConfiguration;
    look.background.visualEffect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThickMaterial];
    look.background.backgroundColor = UIColor.clearColor;
    return look;
}
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    _go = [UIButton buttonWithType:UIButtonTypeCustom];
    _pick = [UIButton buttonWithType:UIButtonTypeCustom];
    [_go addTarget:self action:@selector(tapped) forControlEvents:UIControlEventTouchUpInside];
    _pick.showsMenuAsPrimaryAction = YES;
    [self addSubview:_go]; [self addSubview:_pick];
    self.alpha = 0; self.hidden = YES;
    return self;
}
- (NSString *)thread { return PVChat.current == self.chat ? PVChat.threadId : nil; }
- (void)dress {
    UITextView *view = editor(self.chat);
    BOOL undo = !_busy && _after && [written(view) isEqualToString:_after];
    NSString *to = mine(self.thread);
    NSString *state = [NSString stringWithFormat:@"%d%d%@", _busy, undo, to];
    if ([state isEqualToString:_shown]) return;
    _shown = state;
    UIButtonConfiguration *look = glassLook();
    look.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    look.baseForegroundColor = UIColor.labelColor;
    look.showsActivityIndicator = _busy;
    NSString *title = _busy ? @"Đang dịch" : undo ? @"Câu gốc" : [nameOf(to) stringByReplacingOccurrencesOfString:@"Tiếng " withString:@""];
    look.attributedTitle = [[NSAttributedString alloc] initWithString:title attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold] }];
    look.titleLineBreakMode = NSLineBreakByTruncatingTail;
    look.image = [UIImage systemImageNamed:undo ? @"arrow.uturn.backward" : @"character.bubble" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightSemibold]];
    look.imagePadding = 5;
    look.contentInsets = NSDirectionalEdgeInsetsMake(0, 11, 0, kArrow);   // the arrow lies on the same piece of glass
    _go.configuration = look;
    _go.accessibilityLabel = _busy ? @"Đang dịch" : undo ? @"Lấy lại câu gốc" : [@"Dịch sang " stringByAppendingString:nameOf(to)];
    UIButtonConfiguration *arrow = UIButtonConfiguration.plainButtonConfiguration;
    arrow.baseForegroundColor = UIColor.secondaryLabelColor;
    arrow.contentInsets = NSDirectionalEdgeInsetsZero;
    arrow.image = [UIImage systemImageNamed:@"chevron.up" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:11 weight:UIImageSymbolWeightBold]];
    _pick.configuration = arrow;
    _pick.accessibilityLabel = @"Chọn ngôn ngữ dịch sang";
    __weak typeof(self) weak = self;
    _pick.menu = languageMenu(to, ^(NSString *code) {
        PVTranslateBar *me = weak;
        if (!me) return;
        setMine(me.thread, code);
        // Chosen over a finished translation: start again from one's own words.
        if (me->_after && [written(editor(me.chat)) isEqualToString:me->_after]) [me run:me->_before]; else [me sync];
    });
    [self setNeedsLayout];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat high = CGRectGetHeight(self.bounds), wide = CGRectGetWidth(self.bounds);
    _go.frame = self.bounds;
    _pick.frame = CGRectMake(wide - kArrow, 0, kArrow, high);
}
// Small to look at, still easy to hit: a touch just outside counts as one on the edge.
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)event {
    CGRect b = self.bounds;
    if (self.hidden || self.alpha < .05 || !CGRectContainsPoint(CGRectInset(b, -6, -5), p)) return nil;
    return [super hitTest:CGPointMake(MIN(MAX(p.x, 0), CGRectGetMaxX(b) - 1), MIN(MAX(p.y, 0), CGRectGetMaxY(b) - 1)) withEvent:event];
}
- (void)place {
    UIView *host = self.superview;
    CGFloat top = PVComposerTop(self);
    if (!host || top == CGFLOAT_MAX) return;
    CGFloat high = 32, left = host.safeAreaInsets.left + 12;
    CGFloat most = CGRectGetWidth(host.bounds) - left - host.safeAreaInsets.right - 68;   // the business button keeps its side
    CGFloat wide = MIN(most, ceil([_go sizeThatFits:CGSizeMake(most, high)].width));
    CGRect spot = CGRectMake(left, top - high - 8, wide, high);
    UIView *panel = stickers;
    if (panel.window && panel.window == host.window && !panel.hidden && panel.alpha > .05) {
        CGRect r = [panel convertRect:panel.bounds toView:host];
        if (r.size.height < 220 && CGRectIntersectsRect(CGRectInset(r, 0, -4), spot)) spot.origin.y = CGRectGetMinY(r) - high - 8;
    }
    for (UIView *other in host.subviews)
        if (other != self && !other.hidden && [NSStringFromClass(other.class) isEqualToString:@"PVFloatButton"] && CGRectIntersectsRect(CGRectInset(other.frame, -6, -6), spot)
            && CGRectGetMidX(other.frame) < CGRectGetMidX(host.bounds)) spot.origin.x = CGRectGetMaxX(other.frame) + 10;
    if (!CGRectEqualToRect(self.frame, spot)) self.frame = spot;
}
- (void)sync {
    UIViewController *chat = self.chat;
    UITextView *view = editor(chat);
    NSString *text = written(view);
    BOOL want = on(kOverField) && PVChat.current == chat && view.window && !view.hidden && (_busy || (text.length > 1 && hasWords(text)));
    if (!text.length) { _before = _after = nil; }
    if (want) {
        [self dress];
        BOOL fresh = !_up;
        if (fresh) [UIView performWithoutAnimation:^{ [self place]; [self layoutIfNeeded]; }];
        else [self place];
    }
    if (want == _up) return;
    _up = want;
    if (want) self.hidden = NO;
    [UIView animateWithDuration:UIAccessibilityIsReduceMotionEnabled() ? 0 : .18 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
        animations:^{ self.alpha = want ? 1 : 0; } completion:^(BOOL done) { if (!self->_up) self.hidden = YES; }];
}
- (void)tapped {
    if (_busy) return;
    UITextView *view = editor(self.chat);
    NSString *text = written(view);
    if (_after && [text isEqualToString:_after]) {
        NSString *own = _before;
        _before = _after = nil;
        fillIn(self.chat, view, own);
        [self sync];
        return;
    }
    if (!hasWords(text)) return;
    __weak typeof(self) weak = self;
    withEngine(PVBizTop(), ^{ [weak run:text]; });
}
- (void)run:(NSString *)own {
    if (_busy || !own.length) return;
    _busy = YES;
    [self sync];
    NSString *was = written(editor(self.chat));
    __weak typeof(self) weak = self;
    translate(own, mine(self.thread), ^(NSString *text, NSString *from, NSString *trouble) {
        PVTranslateBar *me = weak;
        if (!me) return;
        me->_busy = NO;
        UITextView *view = editor(me.chat);
        if (!text) [PVBookUI toast:trouble];
        else if (view && [written(view) isEqualToString:was]) {   // sent or typed on meanwhile: leave it alone
            me->_before = own;
            fillIn(me.chat, view, text);
            me->_after = written(view);
        }
        [me sync];
    });
}
@end

void PVTranslateAvoid(UIView *panel) { stickers = panel; PVTranslateSync(); }
void PVTranslateLeave(UIViewController *chat) {
    UIView *bar = objc_getAssociatedObject(chat, &barKey);
    if (bar.superview && bar.superview != chat.viewIfLoaded) [bar removeFromSuperview];
}
void PVTranslateSync(void) {
    static BOOL waiting;
    if (waiting) return;
    waiting = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        waiting = NO;
        UIViewController *chat = PVChat.current;
        if (!chat) return;
        PVTranslateBar *bar = objc_getAssociatedObject(chat, &barKey);
        if (!bar && (!on(kOverField) || !editor(chat).text.length)) return;
        if (!bar) {
            bar = [[PVTranslateBar alloc] initWithFrame:CGRectMake(0, 0, 120, 32)];
            bar.chat = chat;
            objc_setAssociatedObject(chat, &barKey, bar, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        UIView *host = chat.view;
        if ([host isKindOfClass:UIScrollView.class]) host = chat.navigationController.view ?: host.superview;
        if (bar.superview != host) [host addSubview:bar];
        [bar sync];
    });
}
__attribute__((constructor)) static void PVTranslateListen(void) {
    [NSNotificationCenter.defaultCenter addObserverForName:UITextViewTextDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        if (NSThread.isMainThread) PVTranslateSync();
    }];
}

#pragma mark - Settings

@interface PVTranslateLanguages : PVMenuController
@property (nonatomic, copy) NSString *key, *start;
@end
@implementation PVTranslateLanguages
- (NSArray<PVMenuSection *> *)sections {
    __weak typeof(self) weak = self;
    NSString *now = [prefs() stringForKey:self.key] ?: self.start;
    NSMutableArray *rows = [NSMutableArray array];
    for (NSArray *pair in languages()) {
        BOOL chosen = [pair[0] isEqualToString:now];
        PVMenuItem *row = [PVMenuItem row:pair[1] symbol:chosen ? @"checkmark" : @"character.bubble" tone:chosen ? PVToneOrange : PVToneGray value:chosen ? @"Đang chọn" : nil tap:^(UIView *from) {
            [prefs() setObject:pair[0] forKey:weak.key];
            [weak.navigationController popViewControllerAnimated:YES];
        }];
        row.leaves = NO;
        [rows addObject:row];
    }
    return @[ [PVMenuSection title:nil style:PVMenuRows items:rows footer:nil] ];
}
@end

@interface PVTranslateCtl : PVMenuController
@end
@implementation PVTranslateCtl
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Dịch tin nhắn"; }
- (PVMenuItem *)language:(NSString *)title symbol:(NSString *)symbol key:(NSString *)key start:(NSString *)start {
    __weak typeof(self) weak = self;
    return [PVMenuItem row:title symbol:symbol tone:PVToneBlue value:nameOf([prefs() stringForKey:key] ?: start) tap:^(UIView *from) {
        PVTranslateLanguages *page = [PVTranslateLanguages new];
        page.title = title; page.key = key; page.start = start;
        [weak open:page];
    }];
}
- (PVMenuItem *)engine:(NSString *)title symbol:(NSString *)symbol detail:(NSString *)detail kind:(PVEngine)kind {
    __weak typeof(self) weak = self;
    BOOL chosen = [prefs() integerForKey:kEngine] == kind;
    PVMenuItem *row = [PVMenuItem row:title symbol:chosen ? @"checkmark" : symbol tone:chosen ? PVToneOrange : PVToneGray value:chosen ? @"Đang dùng" : nil tap:^(UIView *from) {
        [prefs() setInteger:kind forKey:kEngine];
        [weak refresh];
    }];
    row.detail = detail; row.leaves = NO;
    return row;
}
- (NSArray<PVMenuSection *> *)sections {
    NSMutableArray *engines = [NSMutableArray arrayWithObject:[self engine:@"Google" symbol:@"globe" detail:@"Nhanh, nhiều thứ tiếng. Câu cần dịch được gửi tới Google" kind:PVEngineGoogle]];
    if (phoneCan()) [engines addObject:[self engine:@"iPhone tự dịch" symbol:@"iphone" detail:@"Chữ không rời máy. Cần tải gói ngôn ngữ, ít thứ tiếng hơn" kind:PVEnginePhone]];
    return @[
        [PVMenuSection title:@"Nút Dịch" style:PVMenuRows items:@[
            [PVMenuItem toggle:@"Khi giữ một tin nhắn" symbol:@"hand.tap.fill" tone:PVToneGreen detail:nil isOn:^BOOL{ return on(kInMenu); } flip:^(BOOL yes) { [prefs() setBool:yes forKey:kInMenu]; }],
            [PVMenuItem toggle:@"Ở ô nhập, khi đang gõ" symbol:@"keyboard.fill" tone:PVToneGreen detail:nil isOn:^BOOL{ return on(kOverField); } flip:^(BOOL yes) { [prefs() setBool:yes forKey:kOverField]; PVTranslateSync(); }],
        ] footer:@"Gõ xong bấm Dịch, xem lại rồi mới gửi. Bấm lần nữa để lấy lại câu gốc."],
        [PVMenuSection title:@"Ngôn ngữ" style:PVMenuRows items:@[
            [self language:@"Tin nhận được dịch sang" symbol:@"tray.and.arrow.down.fill" key:kTheirs start:@"vi"],
            [self language:@"Tin của tôi dịch sang" symbol:@"paperplane.fill" key:kMine start:@"en"],
        ] footer:@"Đổi ngôn ngữ ngay trong một trò chuyện thì trò chuyện đó nhớ riêng."],
        [PVMenuSection title:@"Máy dịch" style:PVMenuRows items:engines footer:@"Chỉ câu bạn bấm Dịch mới được dịch."],
    ];
}
@end
UIViewController *PVTranslateController(void) { return [PVTranslateCtl new]; }
