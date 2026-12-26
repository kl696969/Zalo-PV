// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
#import "PVGlass.h"
#import "PVInk.h"
#import "PVExtras.h"
#import "PVLog.h"
#import <objc/runtime.h>
#import <objc/message.h>

NSString *const PVGlassBubbleKey = @"pvx.glass.bubble";
NSString *const PVGlassHeaderKey = @"pvx.glass.header";
NSString *const PVGlassIconTabsKey = @"pvx.glass.icontabs";

// Only the system's own Liquid Glass (iOS 26 and later). Older iOS keeps Zalo's
// own bubbles and headers untouched: no drawn imitation.
static BOOL PVNativeGlass(void) {
    static BOOL yes; static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class c = NSClassFromString(@"UIGlassEffect");
        yes = c && [c respondsToSelector:@selector(effectWithStyle:)];
    });
    return yes;
}
BOOL PVGlassBubblesOn(void) { return PVNativeGlass() && [NSUserDefaults.standardUserDefaults boolForKey:PVGlassBubbleKey]; }
BOOL PVGlassHeaderOn(void) { return PVNativeGlass() && [NSUserDefaults.standardUserDefaults boolForKey:PVGlassHeaderKey]; }

static const NSInteger kPillTag = 0x5A4750;   // "ZGP"
static char kBubbleBackKey, kBubbleSavedKey, kPillsKey, kCtrlPillKey, kOrigZKey, kPillCtrlsKey, kHeaderTimeKey, kHeaderSizeKey;

static void PVRestoreControls(UIView *p) {
    NSHashTable *ctrls = objc_getAssociatedObject(p, &kPillCtrlsKey);
    for (UIControl *c in ctrls.allObjects) {
        NSNumber *origZ = objc_getAssociatedObject(c, &kOrigZKey);
        if (origZ) {
            c.layer.zPosition = (CGFloat)origZ.doubleValue;
            objc_setAssociatedObject(c, &kOrigZKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    [ctrls removeAllObjects];
}

static void PVGlassSay(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        PVLog(@"ui: glass bubbles=%@ header=%@ native=%@", PVGlassBubblesOn() ? @"on" : @"off",
              PVGlassHeaderOn() ? @"on" : @"off", NSClassFromString(@"UIGlassEffect") ? @"yes" : @"no");
    });
}

void PVGlassStartSystem(void) {
    if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion < 26) return;
    if ([NSBundle.mainBundle.bundlePath.pathExtension.lowercaseString isEqualToString:@"appex"]) return;
    // The Info.plist key alone leaves parts of iOS 26's design off for this app; these
    // let UIKit use it in full (floating tab bar, glass that shows its true colours).
    CFPreferencesSetAppValue(CFSTR("com.apple.SwiftUI.IgnoreSolariumLinkedOnCheck"), kCFBooleanTrue, kCFPreferencesCurrentApplication);
    CFPreferencesSetAppValue(CFSTR("com.apple.SwiftUI.IgnoreSolariumOptOut"), kCFBooleanTrue, kCFPreferencesCurrentApplication);
    CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication);
}

/// iOS 26 glass, not reacting to touch; nil before iOS 26. Style 0 is the frosted
/// one, 1 the clear one.
static UIVisualEffect *PVGlassOfStyle(NSInteger style, UIColor *tint) {
    Class c = NSClassFromString(@"UIGlassEffect");
    if (!c || ![c respondsToSelector:@selector(effectWithStyle:)]) return nil;
    id e = ((id (*)(id, SEL, NSInteger))objc_msgSend)(c, @selector(effectWithStyle:), style);
    if ([e respondsToSelector:@selector(setInteractive:)]) ((void (*)(id, SEL, BOOL))objc_msgSend)(e, @selector(setInteractive:), NO);
    if (tint && [e respondsToSelector:@selector(setTintColor:)]) ((void (*)(id, SEL, id))objc_msgSend)(e, @selector(setTintColor:), tint);
    return e;
}

static UIVisualEffect *PVClearGlass(UIColor *tint) { return PVGlassOfStyle(1, tint); }

#pragma mark - Liquid LS

NSString *const PVLiquidLSKey = @"pvx.glass.ls";
static int lsState = -1;
static NSHashTable *looks;
BOOL PVXLiquidLS(void) {
    if (lsState < 0) lsState = [NSUserDefaults.standardUserDefaults boolForKey:PVLiquidLSKey];
    return lsState == 1;
}
// The thin bright edge is what its glass is known by. A bar from side to side has none.
void PVXLSEdge(UIView *glass) {
    CGSize size = glass.bounds.size;
    BOOL on = PVXLiquidLS() && size.width >= 16 && size.height >= 14 && size.width < (glass.window ?: UIApplication.sharedApplication.keyWindow).bounds.size.width - 3 && size.height < 420;
    CGFloat width = on ? .8 : 0;
    if (glass.layer.borderWidth != width) glass.layer.borderWidth = width;
    if (on) glass.layer.borderColor = [UIColor colorWithWhite:1 alpha:glass.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark ? .36 : .58].CGColor;
}
@interface PVXSpring : NSObject
@end
@implementation PVXSpring
static char springKey;
+ (void)down:(UIControl *)c {
    if (!PVXLiquidLS() || c.bounds.size.height > 64 || c.bounds.size.width > 220 || !CGAffineTransformIsIdentity(c.transform) || UIAccessibilityIsReduceMotionEnabled()) return;
    objc_setAssociatedObject(c,&springKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [UIView animateWithDuration:.15 delay:0 usingSpringWithDamping:.6 initialSpringVelocity:.9
        options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{ c.transform = CGAffineTransformMakeScale(1.08,1.08); } completion:nil];
}
+ (void)up:(UIControl *)c {
    if (!objc_getAssociatedObject(c,&springKey)) return;
    objc_setAssociatedObject(c,&springKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [UIView animateWithDuration:.34 delay:0 usingSpringWithDamping:.52 initialSpringVelocity:.7
        options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{ c.transform = CGAffineTransformIdentity; } completion:nil];
}
@end
void PVXBounce(UIView *view) {
    static char asked;
    if (![view isKindOfClass:UIControl.class] || [view isKindOfClass:UITextField.class] || [view isKindOfClass:UISwitch.class] || [view isKindOfClass:UISlider.class] ||
        objc_getAssociatedObject(view,&asked)) return;
    objc_setAssociatedObject(view,&asked,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIControl *c = (UIControl *)view;
    [c addTarget:PVXSpring.class action:@selector(down:) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [c addTarget:PVXSpring.class action:@selector(up:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
}

static UIColor *PVAccent(void) {
    NSString *hex = [NSUserDefaults.standardUserDefaults stringForKey:@"pvx.accent"];
    unsigned v = 0;
    if (hex.length == 6 && [[NSScanner scannerWithString:hex] scanHexInt:&v])
        return [UIColor colorWithRed:((v >> 16) & 0xFF) / 255.0 green:((v >> 8) & 0xFF) / 255.0 blue:(v & 0xFF) / 255.0 alpha:1];
    return [UIColor colorWithRed:0.0 green:0.41 blue:1.0 alpha:1];
}

#pragma mark - The glass look

/// Holder for the system Liquid Glass (iOS 26+) on bubbles, pills and the chat
/// header. Before iOS 26 it shows nothing and the callers leave Zalo's own look.
typedef NS_ENUM(NSInteger, PVGlassKind) { PVGlassIncoming, PVGlassOutgoing, PVGlassPill };

@interface PVGlassLook : UIView
@property (nonatomic) PVGlassKind kind;
- (instancetype)initWithKind:(PVGlassKind)kind;
- (void)setRadius:(CGFloat)r;
@end

@implementation PVGlassLook {
    CAGradientLayer *_shine;
    UIVisualEffectView *_glass;   // iOS 26: real glass; the drawn look is only the fallback
    UIView *_tint;                // outgoing colour over the glass, so reused cells never swap effects
    NSInteger _effectShade;       // which shade the glass effect was made with, 0 = none
    NSInteger _styled;   // kind*2+dark+1 last drawn, 0 = never
}
- (instancetype)initWithKind:(PVGlassKind)kind {
    if ((self = [super initWithFrame:CGRectZero])) {
        _kind = kind;
        if (!looks) looks = NSHashTable.weakObjectsHashTable;
        [looks addObject:self];
        self.userInteractionEnabled = NO;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.masksToBounds = YES;
        _shine = [CAGradientLayer layer];
        _shine.startPoint = CGPointMake(0.5, 0);
        _shine.endPoint = CGPointMake(0.5, 1);
        _shine.locations = @[ @0, @0.55 ];
        [self.layer addSublayer:_shine];
        if (PVClearGlass(nil)) {
            _shine.hidden = YES;
            _glass = [[UIVisualEffectView alloc] initWithEffect:nil];
            _glass.userInteractionEnabled = NO;
            _glass.clipsToBounds = YES;
            _glass.layer.cornerCurve = kCACornerCurveContinuous;
            _glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [self addSubview:_glass];
            _tint = [UIView new];
            _tint.userInteractionEnabled = NO;
            _tint.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [_glass.contentView addSubview:_tint];
        }
    }
    return self;
}

- (void)setRadius:(CGFloat)r { self.layer.cornerRadius = r; _glass.layer.cornerRadius = r; }

- (void)restyle { _styled = 0; _effectShade = 0; [self setNeedsLayout]; }
- (void)styleGlass:(BOOL)dark {
    BOOL pill = _kind == PVGlassPill, ls = PVXLiquidLS();
    // The shade under a header's white words is a plain layer. As the glass's own tint it came
    // and went from frame to frame for half a second after a chat was opened: a recording shows
    // the capsule light and dark by turns behind the chat's name, eight times in twelve frames.
    // The list's search field, the same glass with next to no tint and no style forced on it,
    // stands still in that recording, so this one is made the same way.
    UIUserInterfaceStyle look = pill ? UIUserInterfaceStyleUnspecified : dark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
    [UIView performWithoutAnimation:^{
        self->_glass.overrideUserInterfaceStyle = look;
        // Setting a glass effect again replays its appear animation: the pills
        // blinked on every restyle. Set it only when it is missing or its shade changes.
        NSInteger shadeKey = (pill ? 1 : 3) + (ls ? 10 : 0);
        if (!self->_glass.effect || self->_effectShade != shadeKey) {
            self->_effectShade = shadeKey;
            self->_glass.effect = PVClearGlass(nil);   // bubbles and pills bend the picture
        }
        // Clear glass lets a bright picture through; a light shade keeps names readable.
        BOOL shade = self->_kind == PVGlassIncoming && dark;
        self->_tint.hidden = self->_kind != PVGlassOutgoing && !shade;
        self->_tint.backgroundColor = shade ? [UIColor colorWithWhite:0 alpha:0.18]
            : [PVAccent() colorWithAlphaComponent:dark ? 0.30 : 0.16];
    }];
    self.backgroundColor = pill ? [UIColor colorWithWhite:0 alpha:ls ? (dark ? 0.25 : 0.35) : dark ? 0.10 : 0.16] : UIColor.clearColor;
    self.layer.borderWidth = 0;
}
- (void)setKind:(PVGlassKind)kind { if (_kind != kind) { _kind = kind; _styled = 0; [self setNeedsLayout]; } }
- (void)traitCollectionDidChange:(UITraitCollection *)prev { [super traitCollectionDidChange:prev]; _styled = 0; [self setNeedsLayout]; }
- (void)layoutSubviews {
    [super layoutSubviews];
    BOOL dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    NSInteger want = _kind * 2 + (dark ? 1 : 0) + 1;
    if (_styled != want && _glass) {
        _styled = want;
        [self styleGlass:dark];
    } else if (_styled != want) {
        // No system glass on this iOS: show nothing rather than a drawn copy.
        _styled = want;
        self.backgroundColor = UIColor.clearColor;
        self.layer.borderWidth = 0;
        _shine.hidden = YES;
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _shine.frame = self.bounds;
    [CATransaction commit];
    if (_glass) {
        _glass.frame = self.bounds;
        _tint.frame = _glass.contentView.bounds;
        _glass.layer.cornerRadius = self.layer.cornerRadius;
        PVXLSEdge(_glass);
    }
}
@end

void PVXLiquidLSChanged(void) {
    lsState = -1;
    PVLog(@"ui: liquid ls=%d", PVXLiquidLS());
    for (PVGlassLook *look in looks.allObjects) [look restyle];
    PVXRemakePanes();
    PVXRefreshSurfaces();
}

#pragma mark - Bubbles


// Template messages (OA cards, rich messages, locations) draw bubbles too,
// but they are not subclasses of the message cell.
static BOOL PVIsBubbleCell(UIView *v) {
    static NSArray<Class> *classes; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *found = [NSMutableArray array];
        for (NSString *name in @[ @"ALMessageTableItemCell", @"ALInstantTableItemCell", @"ALSingleVipRichTableItemCell",
                                  @"ALIntroduceTableItemCell", @"ALLocationTableItemCell" ]) {
            Class c = NSClassFromString(name);
            if (c) [found addObject:c];
        }
        classes = found;
    });
    for (Class c in classes) if ([v isKindOfClass:c]) return YES;
    return NO;
}

static BOOL PVInMessageCell(UIView *v) {
    UIView *p = v.superview;
    for (int i = 0; p && i < 5; i++, p = p.superview)
        if (PVIsBubbleCell(p)) return YES;
    return NO;
}

static PVGlassLook *PVAttachGlass(UIButton *b, UIView *cell);
static UIView *PVBubbleCellOf(UIButton *bubble);
// A message that answers a story has two bubbles: the words, and over them a card with the
// story's picture and title, which is a button of its own.
static UIButton *PVStoryButton(UIView *cell) {
    static SEL ask; static dispatch_once_t once;
    dispatch_once(&once, ^{ ask = NSSelectorFromString(@"storyMenuButton"); });
    if (![cell respondsToSelector:ask]) return nil;
    UIButton *b = ((id (*)(id, SEL))objc_msgSend)(cell, ask);
    return [b isKindOfClass:UIButton.class] ? b : nil;
}

// Zalo's picture leaves a strip free at the side of the sender (it once held the tail).
// The glass filled the whole button and stood out past everything inside the bubble.
static char kBubbleMarginKey;
static UIEdgeInsets plannedMargin;
static BOOL ownPair;
id PVGlassBubblePair(UIButton *bubble, id pair, UIControlState state) {
    ownPair = YES;
    id out = PVGlassBubbleImage(bubble, pair, state);
    ownPair = NO;
    return out;
}
void PVGlassBubblePlan(id config) {
    plannedMargin = UIEdgeInsetsZero;
    if (![config respondsToSelector:@selector(edgeInsets)]) return;
    NSMethodSignature *form = [config methodSignatureForSelector:@selector(edgeInsets)];
    if (strcmp(form.methodReturnType, @encode(UIEdgeInsets))) return;
    UIEdgeInsets m = ((UIEdgeInsets (*)(id, SEL))objc_msgSend)(config, @selector(edgeInsets));
    if (MIN(MIN(m.top, m.bottom), MIN(m.left, m.right)) >= 0 && MAX(MAX(m.top, m.bottom), MAX(m.left, m.right)) <= 16) plannedMargin = m;
}
static char kCardMarginKey;                      // how far a card drawn by Zalo's server stands in from its button
static CGRect PVBubbleBody(UIButton *b) {
    NSValue *card = objc_getAssociatedObject(b, &kCardMarginKey);
    if (card) {
        CGRect in = UIEdgeInsetsInsetRect(b.bounds, card.UIEdgeInsetsValue);
        if (in.size.width >= b.bounds.size.width * .7 && in.size.height >= 40) return in;
    }
    UIEdgeInsets m = [objc_getAssociatedObject(b, &kBubbleMarginKey) UIEdgeInsetsValue];
    CGRect body = UIEdgeInsetsInsetRect(b.bounds, m);
    return body.size.width < 24 || body.size.height < 16 ? b.bounds : body;
}
// Stickers and bare photos have no bubble: Zalo gives their button no picture, and glass
// there was a slab around a cut-out figure. One that answers a message, or has words
// under it, does get a picture.
static BOOL PVMayBeBare(UIView *cell) {
    static NSArray<Class> *bare; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *found = [NSMutableArray array];
        for (NSString *name in @[ @"ALStickerTableItemCell", @"ALGroupStickerTableItemCell", @"ALMultimediaTableItemCell" ]) {
            Class c = NSClassFromString(name);
            if (c) [found addObject:c];
        }
        bare = found;
    });
    for (Class c in bare) if ([cell isKindOfClass:c]) return YES;
    return NO;
}
static BOOL PVHasBubble(UIButton *b) {
    NSDictionary *saved = objc_getAssociatedObject(b, &kBubbleSavedKey);
    return saved[@(UIControlStateNormal)] || [b backgroundImageForState:UIControlStateNormal];
}
// Zalo takes the picture off with each reuse and gives it again if the next one has a bubble.
void PVGlassBubbleReuse(UIView *cell) {
    if (!PVMayBeBare(cell) || ![cell respondsToSelector:@selector(menuButton)]) return;
    UIView *b = ((id (*)(id, SEL))objc_msgSend)(cell, @selector(menuButton));
    if (b) objc_setAssociatedObject(b, &kBubbleSavedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
BOOL PVGlassBubbleBehind(UIView *v) {
    for (int i = 0; v && i < 6; i++, v = v.superview) {
        UIView *g = objc_getAssociatedObject(v, &kBubbleBackKey);
        if (g.superview == v) return YES;
        if (PVIsBubbleCell(v)) {
            UIView *b = [v respondsToSelector:@selector(menuButton)] ? ((id (*)(id, SEL))objc_msgSend)(v, @selector(menuButton)) : nil;
            g = b ? objc_getAssociatedObject(b, &kBubbleBackKey) : nil;
            return g && g.superview == b;
        }
    }
    return NO;
}
/// Zalo hands every bubble background to the button here. For a message bubble
/// the glass goes in at that very moment and Zalo's picture is kept aside, so it
/// is never drawn: nothing to paint over or strip afterwards.
UIImage *PVGlassBubbleImage(UIButton *bubble, UIImage *image, UIControlState state) {
    if (!PVGlassBubblesOn() || PVXPlainLook(bubble,YES)) return image;
    UIView *cell = PVBubbleCellOf(bubble);
    if (!cell || (!image && !objc_getAssociatedObject(bubble, &kBubbleBackKey))) return image;
    if (state != UIControlStateNormal && PVMayBeBare(cell) && !PVHasBubble(bubble)) return image;   // nothing to stand behind
    if (state == UIControlStateNormal && image)
        objc_setAssociatedObject(bubble, &kBubbleMarginKey, [NSValue valueWithUIEdgeInsets:plannedMargin], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    PVAttachGlass(bubble, cell);
    NSMutableDictionary *saved = objc_getAssociatedObject(bubble, &kBubbleSavedKey);
    if (!saved) {
        saved = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(bubble, &kBubbleSavedKey, saved, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // Zalo's light-and-dark pair ends in a plain "no picture" here, our own answer to it
    // coming back. Only Zalo taking the pair away counts.
    if (image) saved[@(state)] = image;
    else if (ownPair || !saved[@(state)] || [saved[@(state)] isKindOfClass:UIImage.class]) [saved removeObjectForKey:@(state)];
    return nil;
}

/// MenuButton overrides insertSubview:…, so the glass goes in through UIView's own method.
static void PVInsertAtBack(UIView *host, UIView *v) {
    void (*ins)(id, SEL, UIView *, NSInteger) = (void (*)(id, SEL, UIView *, NSInteger))
        class_getMethodImplementation(UIView.class, @selector(insertSubview:atIndex:));
    ins(host, @selector(insertSubview:atIndex:), v, 0);
}

/// Cards (a photo with "Quét mã QR" under it, files, links) paint their own
/// solid panels over the bubble, which hid the glass. Clear the neutral ones
/// that sit inside the bubble, and remember them so they can be put back.
static char kFillKey, kFillsKey, kEdgeKey, kEdgeLayerKey;
// Such a card has a thin dark outline of its own. On the glass it was a black frame inside the
// bright one.
static BOOL PVDropEdge(UIView *v) {
    BOOL done = NO;
    if (v.layer.borderWidth > 0) {
        objc_setAssociatedObject(v, &kEdgeKey, @(v.layer.borderWidth), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        v.layer.borderWidth = 0;
        done = YES;
    }
    // Its border, the outline outside that and the shadow are three layers of one view.
    NSMutableArray<CALayer *> *gone = [NSMutableArray array];
    for (CALayer *layer in v.layer.sublayers) {
        NSString *name = NSStringFromClass(layer.class);
        if (layer.hidden || [layer.delegate isKindOfClass:UIView.class] || (![name containsString:@"Border"] && ![name containsString:@"BoxShadow"])) continue;
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        layer.hidden = YES;
        [CATransaction commit];
        [gone addObject:layer];
    }
    if (gone.count) {
        [gone addObjectsFromArray:objc_getAssociatedObject(v, &kEdgeLayerKey) ?: @[]];
        objc_setAssociatedObject(v, &kEdgeLayerKey, gone, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        done = YES;
    }
    return done;
}
extern void PVXGlassCardParts(UIView *card);
static void PVClearFills(UIView *v, UIButton *b, NSHashTable *cleared, int depth) {
    for (UIView *sub in v.subviews) {
        if (sub.hidden || [sub isKindOfClass:PVGlassLook.class]) continue;
        UIColor *color = sub.backgroundColor;
        CGFloat r = 0, g = 0, bl = 0, a = 0;
        if ([NSStringFromClass(sub.class) hasPrefix:@"ZINSIOS"] && sub.bounds.size.width >= b.bounds.size.width * .75 && sub.bounds.size.height >= b.bounds.size.height * .6 &&
            PVDropEdge(sub)) [cleared addObject:sub];
        if (color && [[color resolvedColorWithTraitCollection:sub.traitCollection] getRed:&r green:&g blue:&bl alpha:&a] &&
            a > .6 && MAX(r, MAX(g, bl)) - MIN(r, MIN(g, bl)) < .14) {
            CGRect f = [sub convertRect:sub.bounds toView:b];
            CGRect in = CGRectIntersection(f, b.bounds);
            if (f.size.height >= 24 && f.size.width >= b.bounds.size.width * .75 &&
                in.size.width * in.size.height >= f.size.width * f.size.height * .9) {
                objc_setAssociatedObject(sub, &kFillKey, color, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [cleared addObject:sub];
                sub.backgroundColor = UIColor.clearColor;
                static NSMutableSet *told;
                if (!told) told = [NSMutableSet set];
                NSString *name = NSStringFromClass(sub.class);
                if (told.count < 8 && ![told containsObject:name]) { [told addObject:name]; PVLog(@"ui: bubble fill=%@", name); }
            }
        }
        if (depth > 0) PVClearFills(sub, b, cleared, depth - 1);
    }
}
static void PVRestoreFills(UIButton *b) {
    NSHashTable *cleared = objc_getAssociatedObject(b, &kFillsKey);
    for (UIView *v in cleared.allObjects) {
        UIColor *color = objc_getAssociatedObject(v, &kFillKey);
        if (color) v.backgroundColor = color;
        NSNumber *edge = objc_getAssociatedObject(v, &kEdgeKey);
        if (edge) { v.layer.borderWidth = edge.doubleValue; objc_setAssociatedObject(v, &kEdgeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        for (CALayer *layer in (NSArray *)objc_getAssociatedObject(v, &kEdgeLayerKey)) layer.hidden = NO;
        objc_setAssociatedObject(v, &kEdgeLayerKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [cleared removeAllObjects];
}
// The card itself, where it is narrower than the row it is sent in: the glass takes its shape and
// not that of the whole row, which went from one edge of the screen to the other.
static BOOL PVCardMargin(UIView *in, UIView *host, NSHashTable *cleared, UIEdgeInsets *margin) {
    CGSize all = host.bounds.size;
    CGRect best = CGRectZero;
    for (UIView *v in cleared.allObjects) {
        if (v.hidden || !v.window || ![v isDescendantOfView:in] || ![NSStringFromClass(v.class) hasPrefix:@"ZINSIOS"]) continue;
        CGRect f = [v convertRect:v.bounds toView:host];
        if (f.size.width < all.width * .75 || f.size.width > all.width - 8 || f.size.height < all.height * .75 || f.origin.x < 0 || f.origin.y < -1 ||
            CGRectGetMaxX(f) > all.width + 1 || CGRectGetMaxY(f) > all.height + 1) continue;
        if (f.size.width * f.size.height > best.size.width * best.size.height) best = f;
    }
    if (CGRectIsEmpty(best)) return NO;
    *margin = UIEdgeInsetsMake(MAX(0, best.origin.y), best.origin.x, MAX(0, all.height - CGRectGetMaxY(best)), MAX(0, all.width - CGRectGetMaxX(best)));
    return YES;
}

static UIView *PVBubbleCellOf(UIButton *bubble) {
    UIView *cell = bubble.superview;
    for (int i = 0; cell && i < 5; i++, cell = cell.superview) {
        if (!PVIsBubbleCell(cell)) continue;
        if ([cell respondsToSelector:@selector(menuButton)] && ((id (*)(id, SEL))objc_msgSend)(cell, @selector(menuButton)) == bubble) return cell;
        return PVStoryButton(cell) == bubble ? cell : nil;
    }
    return nil;
}

/// The glass as the bubble's own background: at the back, following its size.
static PVGlassLook *PVAttachGlass(UIButton *b, UIView *cell) {
    PVGlassLook *g = objc_getAssociatedObject(b, &kBubbleBackKey);
    BOOL out = CGRectGetMidX([b convertRect:b.bounds toView:cell]) > cell.bounds.size.width * 0.5;
    if (!g) {
        g = [[PVGlassLook alloc] initWithKind:out ? PVGlassOutgoing : PVGlassIncoming];
        g.tag = kPillTag + 1;
        g.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        objc_setAssociatedObject(b, &kBubbleBackKey, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    g.kind = out ? PVGlassOutgoing : PVGlassIncoming;
    // The size can still be zero here; the glass grows with the button and is rounded on layout.
    CGRect body = PVBubbleBody(b);
    CGSize s = body.size;
    [UIView performWithoutAnimation:^{
        if (g.superview != b) PVInsertAtBack(b, g);
        else if (b.subviews.firstObject != g) [b sendSubviewToBack:g];
        g.frame = body;
        [g setRadius:MIN(18.0, s.height / 2)];
    }];
    return g;
}

// A template card with no bubble behind it: glass inside the card itself, so
// it can never end up over the card's words.
static void PVGlassCard(UIView *cell) {
    static char cardKey, cardFillsKey;
    for (NSString *name in @[ @"_zinstantView", @"_containInstantView" ]) {
        Ivar ivar = class_getInstanceVariable(cell.class, name.UTF8String);
        const char *type = ivar ? ivar_getTypeEncoding(ivar) : NULL;
        UIView *card = type && type[0] == '@' ? object_getIvar(cell, ivar) : nil;
        if (![card isKindOfClass:UIView.class] || card.hidden || card.bounds.size.height < 30 ||
            card.bounds.size.width < 120) continue;
        NSHashTable *cleared = objc_getAssociatedObject(card, &cardFillsKey);
        if (!cleared) {
            cleared = [NSHashTable weakObjectsHashTable];
            objc_setAssociatedObject(card, &cardFillsKey, cleared, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        PVClearFills(card, (UIButton *)card, cleared, 10);
        PVXGlassCardParts(card);
        PVGlassLook *g = objc_getAssociatedObject(card, &cardKey);
        if (!g) {
            g = [[PVGlassLook alloc] initWithKind:PVGlassIncoming];
            g.tag = kPillTag + 1;
            g.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            objc_setAssociatedObject(card, &cardKey, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [UIView performWithoutAnimation:^{
            if (g.superview != card) PVInsertAtBack(card, g);
            UIEdgeInsets margin = UIEdgeInsetsZero;
            PVCardMargin(card, card, cleared, &margin);
            CGRect body = UIEdgeInsetsInsetRect(card.bounds, margin);
            if (!CGRectEqualToRect(g.frame, body)) g.frame = body;
            [g setRadius:16];
        }];
        return;
    }
}

// A contact card: a solid blue sheet over the glass and two black halves under it, each
// too narrow to be taken for a panel. A cover photo the person chose stays.
static void PVGlassNameCard(UIView *cell, UIButton *b, BOOL on) {
    static char hiddenKey;
    Class card = NSClassFromString(@"ALRecommendProfileCell");
    if (!card || ![cell isKindOfClass:card]) return;
    id (^part)(Class, const char *) = ^id(Class c, const char *name) {
        Ivar ivar = class_getInstanceVariable(c, name);
        const char *type = ivar ? ivar_getTypeEncoding(ivar) : NULL;
        return type && type[0] == '@' ? object_getIvar(cell, ivar) : nil;
    };
    UIView *sheet = part(card, "_cardBackgroundView");
    if (![sheet isKindOfClass:UIView.class]) sheet = nil;
    CALayer *dim = part(card, "_dimBackgroundLayer");   // only over a photo
    BOOL photo = [dim isKindOfClass:CALayer.class] && dim.superlayer;
    BOOL ours = sheet && objc_getAssociatedObject(sheet, &hiddenKey);
    if (sheet && on && !photo) {
        sheet.alpha = 0;
        objc_setAssociatedObject(sheet, &hiddenKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else if (ours) {
        sheet.alpha = 1;
        objc_setAssociatedObject(sheet, &hiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!on) return;
    for (Class c = cell.class; c && c != UIView.class; c = class_getSuperclass(c))   // some have a pair at two levels
        for (NSString *name in @[ @"_buttonInFooter", @"_rightButtonInFooter" ]) {
            UIButton *half = part(c, name.UTF8String);
            if (![half isKindOfClass:UIButton.class] || half.hidden) continue;
            CGFloat r = 0, g = 0, bl = 0, a = 0;
            if ([[half.backgroundColor resolvedColorWithTraitCollection:half.traitCollection] getRed:&r green:&g blue:&bl alpha:&a] &&
                a > .05 && MAX(r, MAX(g, bl)) - MIN(r, MIN(g, bl)) < .14) { half.backgroundColor = UIColor.clearColor; half.opaque = NO; }
            half.layer.backgroundColor = nil;
            if (half.currentBackgroundImage) [half setBackgroundImage:nil forState:UIControlStateNormal];
        }
}

static void PVGlassBubbleOne(UIView *cell, UIButton *b);
void PVGlassBubbleCell(UIView *cell) {
    UIButton *story = PVStoryButton(cell);
    if (story.superview) PVGlassBubbleOne(cell, story);
    if (![cell respondsToSelector:@selector(menuButton)]) return;
    UIButton *b = ((id (*)(id, SEL))objc_msgSend)(cell, @selector(menuButton));
    if (![b isKindOfClass:UIButton.class]) return;
    PVGlassBubbleOne(cell, b);
}
static void PVGlassBubbleOne(UIView *cell, UIButton *b) {
    PVGlassLook *g = objc_getAssociatedObject(b, &kBubbleBackKey);
    BOOL want = PVGlassBubblesOn() && PVIsBubbleCell(cell) && !PVXPlainLook(cell,YES);
    // Outside ordinary messages the button is only known to sit behind the words
    // when Zalo gave it a background picture.
    Class message = NSClassFromString(@"ALMessageTableItemCell");
    BOOL template = want && message && ![cell isKindOfClass:message];
    if (template && !b.currentBackgroundImage && ![objc_getAssociatedObject(b, &kBubbleSavedKey) count]) {
        want = NO;
        PVGlassCard(cell);
    }
    if (want && PVMayBeBare(cell) && !PVHasBubble(b)) want = NO;
    if (!want) {
        PVGlassNameCard(cell, b, NO);
        if (g) { [g removeFromSuperview]; objc_setAssociatedObject(b, &kBubbleBackKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        PVRestoreFills(b);
        NSDictionary *saved = [objc_getAssociatedObject(b, &kBubbleSavedKey) copy];
        if (saved.count) {
            objc_setAssociatedObject(b, &kBubbleSavedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            SEL own = NSSelectorFromString(@"az_setBackgroundImage:forState:");   // Zalo's light-and-dark pairs are no UIImage
            for (NSNumber *st in saved)
                if ([saved[st] isKindOfClass:UIImage.class]) [b setBackgroundImage:saved[st] forState:st.unsignedIntegerValue];
                else if ([b respondsToSelector:own]) ((void (*)(id, SEL, id, NSUInteger))objc_msgSend)(b, own, saved[st], st.unsignedIntegerValue);
        }
        return;
    }
    PVGlassSay();
    PVAttachGlass(b, cell);
    // Only now, with the glass in place, take Zalo's bubble image off (the hook keeps it).
    // In every state: an image set for another state before the glass existed stayed
    // on top of it, so only its clear margin showed the glass.
    UIControlState states[] = { UIControlStateNormal, UIControlStateHighlighted, UIControlStateSelected,
        UIControlStateSelected | UIControlStateHighlighted, UIControlStateDisabled, b.state };
    for (NSUInteger i = 0; i < sizeof states / sizeof *states; i++) {
        UIImage *cur = [b backgroundImageForState:states[i]];
        if (cur) [b setBackgroundImage:cur forState:states[i]];
    }
    NSHashTable *cleared = objc_getAssociatedObject(b, &kFillsKey);
    if (!cleared) {
        cleared = [NSHashTable weakObjectsHashTable];
        objc_setAssociatedObject(b, &kFillsKey, cleared, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // The cell, not just the bubble: a card's panel can be the bubble's sibling.
    if (!b.hidden && b.alpha > .05 && b.bounds.size.height >= 24)
        PVClearFills(cell, b, cleared, template ? 10 : 4);   // template cards nest deeply
    if (template) PVXGlassCardParts(cell);
    if (template || objc_getAssociatedObject(b, &kCardMarginKey)) {
        UIEdgeInsets margin;
        BOOL inside = template && PVCardMargin(cell, b, cleared, &margin);
        NSValue *now = inside ? [NSValue valueWithUIEdgeInsets:margin] : nil, *was = objc_getAssociatedObject(b, &kCardMarginKey);
        if (now != was && ![now isEqual:was]) {
            objc_setAssociatedObject(b, &kCardMarginKey, now, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            PVAttachGlass(b, cell);
        }
    }
    PVGlassNameCard(cell, b, YES);
    if (b.currentBackgroundImage) {
        static dispatch_once_t left;
        dispatch_once(&left, ^{ PVLog(@"ui: bubble image left state=%lu", (unsigned long)b.state); });
    }
}

void PVGlassBubble(UIButton *bubble) {
    if (!PVGlassBubblesOn()) return;
    UIView *cell = PVBubbleCellOf(bubble);
    if (cell) PVGlassBubbleCell(cell);
}

#pragma mark - Chat title bar

static BOOL PVIsChat(UIViewController *vc) {
    static Class base; static dispatch_once_t once;
    dispatch_once(&once, ^{ base = NSClassFromString(@"BaseChatTVC"); });
    return base && [vc isKindOfClass:base];
}

// The list's own capsules, wherever in the bar it put them.
static void PVHideListPanes(UIView *v, int depth) {
    for (UIView *sub in v.subviews) {
        if ([NSStringFromClass(sub.class) isEqualToString:@"PVPane"]) sub.hidden = YES;
        else if (depth > 0) PVHideListPanes(sub, depth - 1);
    }
}

// The content can be INSIDE UXNavigationBar, or next to it. During
// transitions pick the front visible instance, not the departing title.
static UIView *PVBarContent(UINavigationBar *bar) {
    for (UIView *parent in @[bar,bar.superview ?: bar]) {
        for (UIView *v in parent.subviews.reverseObjectEnumerator) {
            if (v.hidden || v.alpha <= .01 || v.bounds.size.width < bar.bounds.size.width*.6 ||
                ![NSStringFromClass(v.class) containsString:@"ZDSNavigationBarContentView"]) continue;
            if (CGRectIntersectsRect(v.frame, [bar convertRect:bar.bounds toView:parent])) return v;
        }
    }
    return nil;
}
static void PVOrderChatPane(UIView *pane, UIView *content) {
    UIView *parent = content.superview;
    if (!parent || !pane) return;
    NSArray *views = parent.subviews;
    NSUInteger index = [views indexOfObjectIdenticalTo:content];
    if (index == NSNotFound) return;
    // The video background can be inserted *between* the pane and the controls.
    if (!index || views[index-1] != pane) [parent insertSubview:pane belowSubview:content];
}
// Zalo's own header background (_ZDSNavigationBarBackgroundView) next to the bar.
// The video slice sits in it, so a capsule anywhere below it is hidden (3.34 log:
// "chatbar=UXNavigationBar own=0", the capsule was behind the header background).
static UIView *PVBarBackground(UINavigationBar *bar) {
    CGRect barRect = bar.frame;
    for (UIView *parent in @[bar, bar.superview ?: bar]) {
        for (UIView *v in parent.subviews.reverseObjectEnumerator) {
            if (v.hidden || v.alpha <= .01 || ![NSStringFromClass(v.class) containsString:@"NavigationBarBackgroundView"]) continue;
            if (v.bounds.size.width < bar.bounds.size.width*.9) continue;
            CGRect r = parent == bar ? [bar convertRect:v.frame toView:bar.superview] : v.frame;
            if (CGRectIntersectsRect(r, barRect)) return v;
        }
    }
    return nil;
}
static char kChatBarKey;
void PVGlassReorderHeader(UIView *background) {
    // The capsule lives inside the header background: keep it above the video slice.
    for (UIView *v in background.subviews.reverseObjectEnumerator) {
        if (![v.accessibilityIdentifier isEqualToString:@"PVChatHeaderGlass"]) continue;
        if (!v.hidden && background.subviews.lastObject != v) [background bringSubviewToFront:v];
        return;
    }
    UIView *host = background.superview;
    UINavigationBar *bar = [host isKindOfClass:UINavigationBar.class] ? (id)host : nil;
    if (!bar) for (UIView *v in host.subviews)
        if ([v isKindOfClass:UINavigationBar.class]) { bar = (id)v; break; }
    if (!bar) return;
    UIView *pane = objc_getAssociatedObject(bar,&kChatBarKey);
    if (!pane || pane.hidden) return;
    UIView *content = PVBarContent(bar);
    if (content && content.superview == pane.superview) PVOrderChatPane(pane,content);
}
// From one header to the other in one frame, glass gone here and new glass there, is what the eye
// took for a blink. The long capsule now grows out of the search field when a chat opens and
// draws in to it when the chat closes. Only the layers move: whatever is laid out meanwhile
// finds everything at its place already.
static NSHashTable<UIView *> *headerGlass;
static char kStayKey;                 // until when the chat's capsule is still drawing in
static const CFTimeInterval kGlide = .24;
static BOOL PVBarStays(UIView *pane) {
    return pane && !pane.hidden && CACurrentMediaTime() < [objc_getAssociatedObject(pane,&kStayKey) doubleValue];
}
static void PVGlide(UIView *pane, CGRect from, CGRect to, BOOL hold) {
    if (from.size.width < 20 || to.size.width < 20) return;
    CAMediaTimingFunction *ease = [CAMediaTimingFunction functionWithControlPoints:.25 :.8 :.25 :1];
    void (^move)(CALayer *, CGRect, CGRect) = ^(CALayer *layer, CGRect a, CGRect b) {
        CABasicAnimation *size = [CABasicAnimation animationWithKeyPath:@"bounds.size.width"], *place = [CABasicAnimation animationWithKeyPath:@"position.x"];
        size.fromValue = @(a.size.width); size.toValue = @(b.size.width);
        place.fromValue = @(CGRectGetMidX(a)); place.toValue = @(CGRectGetMidX(b));
        for (CABasicAnimation *one in @[size,place]) {
            one.duration = kGlide; one.timingFunction = ease;
            if (hold) { one.fillMode = kCAFillModeForwards; one.removedOnCompletion = NO; }   // until it is hidden
        }
        [layer addAnimation:size forKey:@"pvGlideWidth"];
        [layer addAnimation:place forKey:@"pvGlidePlace"];
    };
    move(pane.layer,from,to);
    CGRect a = CGRectMake(0,0,from.size.width,1), b = CGRectMake(0,0,to.size.width,1);
    for (UIView *glass in pane.subviews) if ([glass isKindOfClass:UIVisualEffectView.class]) move(glass.layer,a,b);   // its edge goes along
}
static void PVGlideEnd(UIView *pane) {
    objc_setAssociatedObject(pane,&kStayKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSMutableArray<UIView *> *all = [NSMutableArray arrayWithObject:pane];
    [all addObjectsFromArray:pane.subviews];
    for (UIView *v in all) { [v.layer removeAnimationForKey:@"pvGlideWidth"]; [v.layer removeAnimationForKey:@"pvGlidePlace"]; }
}
// The list's search glass on this header, or none.
static UIView *PVListCapsule(UINavigationBar *bar) {
    CGFloat y = CGRectGetMidY([bar convertRect:bar.bounds toView:nil]);
    for (UIView *pane in headerGlass.allObjects) {
        if (pane.hidden || !pane.window || pane.window != bar.window || pane.bounds.size.width < 140) continue;
        CGRect at = [pane convertRect:pane.bounds toView:nil];
        if (fabs(CGRectGetMidY(at)-y) < 16 && at.origin.x >= -1 && CGRectGetMaxX(at) <= bar.window.bounds.size.width+1) return pane;
    }
    return nil;
}
// The navigation bar stays from screen to screen. The chat used to show whatever
// capsule the message list had left on it, which the list takes away again
// whenever it reloads while the chat is open.
void PVGlassChatBar(UIViewController *vc) {
    UINavigationController *nav = vc.navigationController;
    if (!nav || vc.parentViewController != nav) return;
    UINavigationBar *bar = nav.navigationBar;
    PVGlassLook *pane = objc_getAssociatedObject(bar, &kChatBarKey);
    BOOL want = PVGlassHeaderOn() && PVClearGlass(nil) && (PVIsChat(nav.topViewController) || PVXChatHeld(nav)) && !bar.hidden && !PVXPlainLook(bar,YES) &&
                bar.bounds.size.height >= 36 && !UIAccessibilityIsReduceTransparencyEnabled();
    if (!want) { if (!PVBarStays(pane)) pane.hidden = YES; return; }
    BOOL slides = nav.transitionCoordinator.isAnimated && !nav.transitionCoordinator.isInteractive && PVIsChat(nav.topViewController);
    BOOL fresh = !pane || pane.hidden || !pane.window;
    if (pane && objc_getAssociatedObject(pane,&kStayKey) && PVIsChat(nav.topViewController)) PVGlideEnd(pane);   // opened again at once
    UIView *field = fresh && slides && !UIAccessibilityIsReduceMotionEnabled() ? PVListCapsule(bar) : nil;
    CGRect fieldAt = field ? [field convertRect:field.bounds toView:nil] : CGRectZero;
    if (fresh && slides) PVXFilmHeader(nav,YES);
    // Below the words and buttons: under Zalo's own bar when it has one.
    UIView *content = PVBarContent(bar);
    UIView *back = content ? nil : PVBarBackground(bar);
    UIView *host = content ? content.superview : (back ?: bar);
    if (!pane) {
        pane = [[PVGlassLook alloc] initWithKind:PVGlassPill];
        pane.tag = kPillTag;
        pane.accessibilityIdentifier = @"PVChatHeaderGlass";
        objc_setAssociatedObject(bar, &kChatBarKey, pane, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGRect frame = CGRectMake(4, 2, bar.bounds.size.width - 8, MIN(44.0, bar.bounds.size.height - 4));
    [UIView performWithoutAnimation:^{
        if (content) {
            PVOrderChatPane(pane,content);
            CGRect rect = [bar convertRect:frame toView:host];
            rect.origin.y = round(CGRectGetMidY(content.frame) - rect.size.height/2);
            if (!CGRectEqualToRect(pane.frame,rect)) pane.frame = rect;
        } else if (back) {
            // One strip from the back button to the menu, on top of the video slice.
            if (pane.superview != back) [back addSubview:pane];
            else if (back.subviews.lastObject != pane) [back bringSubviewToFront:pane];
            CGRect rect = [bar convertRect:frame toView:back];
            if (!CGRectEqualToRect(pane.frame,rect)) pane.frame = rect;
        } else {
            if (pane.superview != bar) PVInsertAtBack(bar, pane);
            pane.frame = frame;
        }
        [pane setRadius:frame.size.height / 2];
        // Never two capsules on top of each other.
        PVHideListPanes(bar, 3);
        if (content) PVHideListPanes(content, 3);
    }];
    pane.hidden = NO;
    if (field && pane.superview) PVGlide(pane,[pane.superview convertRect:fieldAt fromView:nil],pane.frame,NO);
    static BOOL said;
    if (!said) { said = YES; PVLog(@"ui: cover chatbar=%@ own=%d back=%d", NSStringFromClass(host.class), content != nil, back != nil); }
}

// A chat closes: its capsule stays for the moment it takes to draw in to the search field.
BOOL PVGlassBarStay(UINavigationBar *bar) {
    UIView *pane = objc_getAssociatedObject(bar,&kChatBarKey);
    if (!pane.window || pane.hidden || UIAccessibilityIsReduceMotionEnabled()) return NO;
    objc_setAssociatedObject(pane,&kStayKey,@(CACurrentMediaTime()+kGlide),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return YES;
}
void PVGlassBarGive(UINavigationBar *bar, UIView *field, NSArray<UIView *> *discs) {
    UIView *pane = objc_getAssociatedObject(bar,&kChatBarKey);
    if (!field.window || !pane.superview || pane.hidden) { if (pane) PVGlideEnd(pane); return; }
    CGRect to = [pane.superview convertRect:[field convertRect:field.bounds toView:nil] fromView:nil];
    PVGlide(pane,pane.frame,to,YES);
    // The field's own glass is there already, unseen, and is shown when the other has arrived.
    CABasicAnimation *wait = [CABasicAnimation animationWithKeyPath:@"opacity"];
    wait.fromValue = wait.toValue = @0;
    wait.duration = kGlide-.03;
    [field.layer addAnimation:wait forKey:@"pvGlideWait"];
    for (UIView *disc in discs) {
        CABasicAnimation *grow = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
        grow.fromValue = @.3; grow.toValue = @1; grow.duration = kGlide;
        grow.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        [disc.layer addAnimation:grow forKey:@"pvGlideGrow"];
    }
    __weak UIView *weak = pane;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(kGlide*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        UIView *gone = weak;
        if (!gone || !objc_getAssociatedObject(gone,&kStayKey)) return;   // a chat has it again
        gone.hidden = YES;
        PVGlideEnd(gone);
    });
}
// "C4x432": the chat's capsule, "L12x300": the list's, "d2": round ones.
NSString *PVGlassBarState(UINavigationBar *bar) {
    UIView *pane = objc_getAssociatedObject(bar,&kChatBarKey), *field = PVListCapsule(bar);
    NSMutableString *out = [NSMutableString string];
    if (pane.window && !pane.hidden) [out appendFormat:@"C%.0fx%.0f",MAX(0,[pane convertPoint:CGPointZero toView:nil].x),pane.bounds.size.width];
    if (field) [out appendFormat:@"L%.0fx%.0f",MAX(0,[field convertPoint:CGPointZero toView:nil].x),field.bounds.size.width];
    int discs = 0;
    for (UIView *disc in headerGlass.allObjects) if (disc != field && !disc.hidden && disc.window && disc.window == bar.window && disc.bounds.size.width < 60) discs++;
    [out appendFormat:@"d%d",discs];
    return out;
}

#pragma mark - Header buttons

static BOOL PVHasGlassInside(UIView *v, int depth) {
    if (depth > 2) return NO;
    for (UIView *s in v.subviews) {
        if (s.tag == kPillTag) continue;
        if ([s isKindOfClass:UIVisualEffectView.class] && s.bounds.size.width >= v.bounds.size.width * 0.7) return YES;
        if (PVHasGlassInside(s, depth + 1)) return YES;
    }
    return NO;
}

static BOOL PVGlassyName(UIView *v) {
    NSString *n = NSStringFromClass(v.class);
    return [v isKindOfClass:UIVisualEffectView.class] || [n containsString:@"Glass"] || [n containsString:@"Platter"];
}

// The two-way switch may sit in a button of its own, or beside one, instead of being one.
static UIView *PVFindSwitch(UIView *v, int depth) {
    if (v.hidden) return nil;
    NSString *name = NSStringFromClass(v.class);
    if ([name containsString:@"SimpleSwitch"] || [name containsString:@"SegmentedControl"]) return v;
    if (depth > 0) for (UIView *s in v.subviews) { UIView *found = PVFindSwitch(s, depth - 1); if (found) return found; }
    return nil;
}
static BOOL PVOverSwitch(UIView *c) {
    UIView *top = c;
    for (int i = 0; i < 3 && top.superview && top.superview.bounds.size.height <= 90; i++) top = top.superview;
    UIView *two = PVFindSwitch(top, 6);
    return two && CGRectIntersectsRect(CGRectInset([two convertRect:two.bounds toView:nil], 4, 4), CGRectInset([c convertRect:c.bounds toView:nil], 4, 4));
}

// The magnifier at the start of a search prompt ("Tìm kiếm", "Tra hóa đơn"): its
// words sit right next to it. It already lies on the search glass; a pill of its
// own peeked out above the field in the top-left corner and shook with the video.
static BOOL PVSearchPromptIcon(UIView *c) {
    UIView *row = c.superview;
    for (int level = 0; row && level < 2; level++, row = row.superview) {
        CGRect me = [c convertRect:c.bounds toView:row];
        for (UIView *s in row.subviews) {
            if (s == c || s.hidden || s.alpha < .05) continue;
            BOOL words = ([s isKindOfClass:UILabel.class] && ((UILabel *)s).text.length) ||
                         [s isKindOfClass:UITextField.class];
            if (!words) continue;
            CGRect r = s.frame;
            CGFloat gap = CGRectGetMinX(r) - CGRectGetMaxX(me);
            CGFloat overlap = MIN(CGRectGetMaxY(r), CGRectGetMaxY(me)) - MAX(CGRectGetMinY(r), CGRectGetMinY(me));
            if (gap >= -6 && gap <= 30 && overlap >= MIN(r.size.height, me.size.height) * .5) return YES;
        }
    }
    return NO;
}

static void PVCollect(UIView *v, UIWindow *w, CGFloat top, BOOL inGlass, NSMutableArray<UIControl *> *out, int depth) {
    if (depth > 10 || v.hidden || v.alpha < 0.05 || v.tag == kPillTag) return;
    CGRect r = [v convertRect:v.bounds toView:w];
    if (CGRectGetMinY(r) > top + 64 || CGRectGetMaxY(r) < top - 8) return;
    if (depth > 0 && [v isKindOfClass:UIScrollView.class]) return;
    inGlass = inGlass || PVGlassyName(v);
    if ([v isKindOfClass:UIControl.class]) {
        if (inGlass || [v isKindOfClass:UITextField.class] || [v isKindOfClass:UISwitch.class] ||
            [v isKindOfClass:UISlider.class] || [v isKindOfClass:UISegmentedControl.class]) return;
        CGFloat cw = r.size.width, ch = r.size.height;
        if (cw < 20 || ch < 20 || cw > 66 || ch > 56) return;
        if (CGRectGetMinY(r) < top - 18 || CGRectGetMaxY(r) > top + 64) return;
        if (CGRectGetMaxX(r) <= 0 || CGRectGetMinX(r) >= w.bounds.size.width) return;
        // Skip circular full-bleed profile photos/avatars, keep circular toolbar icon buttons.
        if (v.layer.cornerRadius >= MIN(cw,ch)*.42 && v.clipsToBounds && [v isKindOfClass:UIButton.class]) {
            UIImage *icon = ((UIButton *)v).currentImage;
            if (icon && !icon.isSymbolImage && icon.renderingMode != UIImageRenderingModeAlwaysTemplate &&
                icon.size.width >= 28 && icon.size.height >= 28) return;
        }
        if (PVHasGlassInside(v, 0)) return;
        if (PVSearchPromptIcon(v)) return;
        PVXBounce(v);
        [out addObject:(UIControl *)v];
        return;
    }
    for (UIView *s in v.subviews) PVCollect(s, w, top, inGlass, out, depth + 1);
}

// A full screen photo or story viewer, or a page inside one.
static BOOL PVIsViewer(UIViewController *vc) {
    Class base = NSClassFromString(@"ZAbstractMediaViewerController");
    for (; vc; vc = vc.parentViewController) {
        NSString *name = NSStringFromClass(vc.class);
        if ([name containsString:@"Picker"] || [name containsString:@"Editable"]) return NO;   // choosing, not viewing
        if ((base && [vc isKindOfClass:base]) || [name containsString:@"MediaViewer"] || [name containsString:@"PhotoViewer"]) return YES;
    }
    return NO;
}
// Where the button's picture is drawn, in the button's own coordinates.
static CGRect PVGlyphRect(UIControl *c) {
    [c layoutIfNeeded];
    UIImageView *image = [c isKindOfClass:UIButton.class] ? ((UIButton *)c).imageView : nil;
    if (!image.image || image.hidden) {
        image = nil;
        for (UIView *s in c.subviews)
            if ([s isKindOfClass:UIImageView.class] && !s.hidden && ((UIImageView *)s).image) { image = (id)s; break; }
    }
    CGRect r = image ? [c convertRect:image.bounds fromView:image] : c.bounds;
    return CGRectIsEmpty(r) || r.size.width > 56 || r.size.height > 56 ? c.bounds : r;
}

// A lone button's disc lives inside the button, centred on the sign, so it moves,
// fades and leaves with the button and cannot drift from it or stay behind.
// A header that already is one long capsule takes no second layer of glass:
// round discs and field capsules inside it looked stacked on one another.
void PVGlassNoteHeader(UIView *pane) {
    if (!headerGlass) headerGlass = NSHashTable.weakObjectsHashTable;
    [headerGlass addObject:pane];
}
BOOL PVGlassCapsuleBehind(UIView *control) {
    UIWindow *window = control.window;
    if (!window) return NO;
    CGRect rect = [control convertRect:control.bounds toView:window];
    UIView *top = control;
    for (int i = 0; top.superview && i < 6; i++) top = top.superview;
    for (UIView *pane in headerGlass.allObjects)
        if (!pane.hidden && pane.window == window && [pane isDescendantOfView:top] &&
            CGRectContainsPoint(CGRectInset([pane convertRect:pane.bounds toView:window],-2,-6),
                                CGPointMake(CGRectGetMidX(rect), CGRectGetMidY(rect)))) return YES;
    UIView *up = control.superview;
    for (int i = 0; up && i < 6; i++, up = up.superview) {
        NSMutableArray<UIView *> *near = [NSMutableArray arrayWithArray:up.subviews];
        for (UIView *child in up.subviews)
            if ([NSStringFromClass(child.class) containsString:@"NavigationBar"]) [near addObjectsFromArray:child.subviews];
        for (UIView *v in near) {
            if (v.hidden || v.alpha < .05 || ![NSStringFromClass(v.class) isEqualToString:@"PVPane"]) continue;
            CGRect pane = [v convertRect:v.bounds toView:window];
            if (pane.size.width >= window.bounds.size.width * .8 && pane.size.height >= 34 && pane.size.height <= 64 &&
                CGRectContainsPoint(CGRectInset(pane, -4, -6), CGPointMake(CGRectGetMidX(rect), CGRectGetMidY(rect)))) return YES;
        }
    }
    return NO;
}
static char kViewerClearedKey, kViewerTimeKey, kDiscsKey;
static void PVViewerDisc(UIView *b, BOOL on) {
    PVGlassLook *p = objc_getAssociatedObject(b,&kCtrlPillKey);
    CGFloat w = b.bounds.size.width, h = b.bounds.size.height;
    if (!on || w < 22 || h < 22 || w > 190 || h > 64) {
        if (p) { [p removeFromSuperview]; objc_setAssociatedObject(b,&kCtrlPillKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        UIColor *color = objc_getAssociatedObject(b,&kViewerClearedKey);
        if (color) { b.backgroundColor = color; objc_setAssociatedObject(b,&kViewerClearedKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        return;
    }
    if (!p) {
        p = [[PVGlassLook alloc] initWithKind:PVGlassPill];
        p.tag = kPillTag;
        objc_setAssociatedObject(b,&kCtrlPillKey,p,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGRect disc;
    if (w <= 66) {
        CGRect glyph = [b isKindOfClass:UIControl.class] ? PVGlyphRect((UIControl *)b) : b.bounds;
        CGFloat side = 38;
        if (b.clipsToBounds) side = MIN(side,MIN(w,h));
        disc = CGRectMake(CGRectGetMidX(glyph)-side/2,CGRectGetMidY(glyph)-side/2,side,side);
    } else {
        CGFloat tall = MIN(38,h);
        disc = CGRectMake(0,(h-tall)/2,w,tall);
    }
    // The button's own grey plate would hide the glass.
    CGFloat red,green,blue,alpha;
    if (!objc_getAssociatedObject(b,&kViewerClearedKey) && [b.backgroundColor getRed:&red green:&green blue:&blue alpha:&alpha] &&
        alpha > .05 && MAX(red,MAX(green,blue)) - MIN(red,MIN(green,blue)) < .08) {
        objc_setAssociatedObject(b,&kViewerClearedKey,b.backgroundColor,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        b.backgroundColor = UIColor.clearColor;
    }
    [UIView performWithoutAnimation:^{
        p.layer.zPosition = -1;
        if (p.superview != b) [b insertSubview:p atIndex:0];
        if (!CGRectEqualToRect(p.frame,disc)) p.frame = disc;
        [p setRadius:disc.size.height/2];
    }];
}
CGRect PVGlassGlyphRect(UIControl *control) { return PVGlyphRect(control); }
void PVGlassDropDiscs(UIView *v) {
    for (UIView *child in v.subviews.copy) {
        if (child.tag == kPillTag) {
            if ([child.accessibilityIdentifier isEqualToString:@"PVChatHeaderGlass"]) { if (!PVBarStays(child)) child.hidden = YES; continue; }
            PVRestoreControls(child);
            [child removeFromSuperview];
            continue;
        }
        if (objc_getAssociatedObject(child,&kCtrlPillKey)) PVViewerDisc(child,NO);
        PVGlassDropDiscs(child);
    }
}
static void PVViewerNamed(id owner, BOOL on) {
    static const char *const names[] = { "_closeHeaderButton", "_optionHeaderButton", "_closeButton", "_optionButton",
        "_saveButton", "_shareButton", "_deleteButton", "_captureFrameButton", "_likeButton", "_commentButton",
        "_shareBottomButton", "_heartReactionButton", "_rolfReactionButton", "_thumbUpReactionButton" };
    for (unsigned i = 0; i < sizeof(names)/sizeof(*names); i++) {
        Ivar ivar = class_getInstanceVariable(object_getClass(owner),names[i]);
        const char *type = ivar ? ivar_getTypeEncoding(ivar) : NULL;
        if (!type || type[0] != '@') continue;
        id view = object_getIvar(owner,ivar);
        if ([view isKindOfClass:UIView.class]) PVViewerDisc(view,on);
    }
}
static void PVViewerWalk(UIView *v, UIWindow *w, BOOL on, int depth, int *budget) {
    if (depth > 10 || --*budget < 0 || v.hidden || v.tag == kPillTag || [v isKindOfClass:UIScrollView.class]) return;
    NSString *name = NSStringFromClass(v.class);
    if ([name hasPrefix:@"UXSocialMedia"] && [name hasSuffix:@"BarView"]) PVViewerNamed(v,on);
    if ([v isKindOfClass:UIControl.class]) {
        if ([v isKindOfClass:UITextField.class] || [v isKindOfClass:UISwitch.class] ||
            [v isKindOfClass:UISlider.class] || [v isKindOfClass:UISegmentedControl.class]) return;
        CGRect r = [v convertRect:v.bounds toView:w];
        BOOL edge = CGRectGetMinY(r) < MAX(20.0,w.safeAreaInsets.top)+64 || CGRectGetMaxY(r) > w.bounds.size.height-180;
        // Faces are buttons too: leave round photos alone.
        UIImage *icon = [v isKindOfClass:UIButton.class] ? ((UIButton *)v).currentImage : nil;
        BOOL face = v.layer.cornerRadius >= MIN(r.size.width,r.size.height)*.42 && v.clipsToBounds && icon && !icon.isSymbolImage &&
            icon.renderingMode != UIImageRenderingModeAlwaysTemplate && icon.size.width >= 28 && icon.size.height >= 28;
        if (edge && !face) PVViewerDisc(v,on);
        return;
    }
    for (UIView *child in v.subviews) PVViewerWalk(child,w,on,depth+1,budget);
}
static void PVGlassViewer(UIViewController *vc, BOOL later) {
    UIWindow *w = vc.viewIfLoaded.window;
    if (!w) return;
    CFTimeInterval now = CACurrentMediaTime();
    NSNumber *last = objc_getAssociatedObject(vc,&kViewerTimeKey);
    if (later || !last || now - last.doubleValue >= .1) {
        objc_setAssociatedObject(vc,&kViewerTimeKey,@(now),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        BOOL on = PVGlassHeaderOn();
        int budget = 500;
        PVViewerNamed(vc,on);
        PVViewerWalk(vc.view,w,on,0,&budget);
    }
    if (later) return;
    // The bottom row arrives after the photo does, without laying the screen out again.
    static char kQueued;
    if (objc_getAssociatedObject(vc,&kQueued)) return;
    objc_setAssociatedObject(vc,&kQueued,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIViewController *weak = vc;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,600*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        UIViewController *again = weak;
        if (!again) return;
        objc_setAssociatedObject(again,&kQueued,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        PVGlassViewer(again,YES);
    });
}

static BOOL PVIsContainer(UIViewController *vc) {
    return [vc isKindOfClass:UINavigationController.class] || [vc isKindOfClass:UITabBarController.class] ||
           [vc isKindOfClass:UIPageViewController.class] || [vc isKindOfClass:UIAlertController.class] ||
           [vc isKindOfClass:UISplitViewController.class];
}

// A header disc whose button has left the bar (a search closed, a screen popped)
// stayed behind, a second circle over the back button. No screen lays it out any
// more, so every pass sweeps all of them.
static NSHashTable<PVGlassLook *> *headerPills;
void PVGlassPrune(void) {
    for (PVGlassLook *p in headerPills.allObjects) {
        if (!p.superview) continue;
        BOOL alive = NO;
        for (UIControl *c in [objc_getAssociatedObject(p,&kPillCtrlsKey) allObjects])
            if (c.superview == p.superview && c.window && !c.hidden) { alive = YES; break; }
        if (!alive) [p removeFromSuperview];
    }
}

void PVGlassHeader(UIViewController *vc) {
    if ([NSStringFromClass(vc.class) isEqualToString:@"PVKeepViewer"]) return;   // its buttons are glass already
    PVGlassChatBar(vc);
    if (PVXChatHeld(vc.navigationController)) return;   // the header is still the chat's
    PVGlassPrune();
    if (PVIsViewer(vc)) { PVGlassViewer(vc,NO); return; }
    NSMutableSet<PVGlassLook *> *pills = objc_getAssociatedObject(vc, &kPillsKey);
    // A chat has the one capsule, so no round pills on top of it.
    if (!PVGlassHeaderOn() || PVXHasSearchGlass(vc) || PVIsChat(vc) || (vc.isViewLoaded && PVXPlainLook(vc.view,NO))) {
        for (PVGlassLook *p in pills) { PVRestoreControls(p); [p removeFromSuperview]; }
        [pills removeAllObjects];
        for (UIView *b in [objc_getAssociatedObject(vc,&kDiscsKey) allObjects]) PVViewerDisc(b,NO);
        return;
    }
    if (!vc.isViewLoaded || PVIsContainer(vc)) return;
    if (vc.navigationController && vc.navigationController.topViewController != vc) return;
    UIWindow *w = vc.view.window;
    // Off screen or mid-transition: keep what is there rather than tearing it down.
    if (!w || vc.view.bounds.size.width < w.bounds.size.width * 0.9 || vc.view.bounds.size.height < 300) return;
    CFTimeInterval now = CACurrentMediaTime();
    NSNumber *lastT = objc_getAssociatedObject(vc, &kHeaderTimeKey);
    NSValue *lastS = objc_getAssociatedObject(vc, &kHeaderSizeKey);
    if (lastT && lastS && now - lastT.doubleValue < 0.08 && CGSizeEqualToSize(lastS.CGSizeValue, vc.view.bounds.size)) return;
    objc_setAssociatedObject(vc, &kHeaderTimeKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(vc, &kHeaderSizeKey, [NSValue valueWithCGSize:vc.view.bounds.size], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    PVGlassSay();
    CGFloat top = MAX(20.0, w.safeAreaInsets.top);

    NSMutableArray<UIControl *> *found = [NSMutableArray array];
    PVCollect(vc.view, w, top, NO, found, 0);
    UINavigationBar *bar = vc.navigationController.navigationBar;
    if (bar && !bar.hidden && vc.navigationController.topViewController == vc) {
        PVCollect(bar, w, top, NO, found, 0);
        UIView *content = PVBarContent(bar);
        if (content && content.superview != bar && ![content isDescendantOfView:vc.view])
            PVCollect(content,w,top,NO,found,0);
    }
#if !TARGET_OS_SIMULATOR
    static char kHdrLogKey;
    if (!objc_getAssociatedObject(vc, &kHdrLogKey)) {
        objc_setAssociatedObject(vc, &kHdrLogKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        PVLog(@"ui: glassHdr vc=%@ found=%lu top=%.0f bar=%d",
              NSStringFromClass(vc.class), (unsigned long)found.count, top, bar && !bar.hidden);
    }
#endif

    // A two-way switch ("Aa" and the brush) is a pill of its own, in its own colour.
    [found filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(UIView *c, NSDictionary *b) {
        if (PVOverSwitch(c)) { PVViewerDisc(c, NO); return NO; }
        for (int i = 0; c && i < 4; i++, c = c.superview) {
            NSString *name = NSStringFromClass(c.class);
            if ([name containsString:@"SimpleSwitch"] || [name containsString:@"SegmentedControl"]) return NO;
            // A face with its name is no button: the glass on it bent the photo.
            if ([name containsString:@"Avatar"] || [name containsString:@"UserInfoView"]) return NO;
        }
        return YES;
    }]];
    // Neighbours in one superview share a pill, like iOS 26 groups bar buttons.
    [found sortUsingComparator:^NSComparisonResult(UIControl *a, UIControl *b) {
        if (a.superview != b.superview) return (uintptr_t)a.superview < (uintptr_t)b.superview ? NSOrderedAscending : NSOrderedDescending;
        return a.frame.origin.x < b.frame.origin.x ? NSOrderedAscending : NSOrderedDescending;
    }];
    NSMutableArray<NSMutableArray<UIControl *> *> *groups = [NSMutableArray array];
    for (UIControl *c in found) {
        NSMutableArray *g = groups.lastObject;
        UIControl *last = g.lastObject;
        if (last && last.superview == c.superview && CGRectGetMinX(c.frame) - CGRectGetMaxX(last.frame) <= 10 &&
            fabs(CGRectGetMidY(c.frame) - CGRectGetMidY(last.frame)) <= 6) [g addObject:c];
        else [groups addObject:[NSMutableArray arrayWithObject:c]];
    }

    if (!pills) { pills = [NSMutableSet set]; objc_setAssociatedObject(vc, &kPillsKey, pills, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    NSMutableSet *used = [NSMutableSet set];
    for (NSArray<UIControl *> *g in groups) {
        UIControl *first = g.firstObject;
        if (PVGlassCapsuleBehind(first)) {
            for (UIControl *c in g) PVViewerDisc(c,NO);
            PVGlassLook *old = objc_getAssociatedObject(first, &kCtrlPillKey);
            if (old && [pills containsObject:old]) { PVRestoreControls(old); [old removeFromSuperview]; [pills removeObject:old]; }
            continue;
        }
        if (g.count == 1) {
            NSHashTable *discs = objc_getAssociatedObject(vc,&kDiscsKey);
            if (!discs) { discs = NSHashTable.weakObjectsHashTable; objc_setAssociatedObject(vc,&kDiscsKey,discs,OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
            [discs addObject:first];
            PVViewerDisc(first,YES);
            continue;
        }
        UIView *sup = first.superview;
        CGRect u = first.frame;
        for (UIControl *c in g) u = CGRectUnion(u, c.frame);
        // Each pill belongs to the first button of its group, so it never jumps between buttons.
        PVGlassLook *p = objc_getAssociatedObject(first, &kCtrlPillKey);
        if (p && ![pills containsObject:p]) {
            if (p.superview && !p.hidden) {
                // Reclaim only if this VC now owns the top navigation bar; avoid stealing from active parent/child.
                if (sup != bar) continue;
            }
            [pills addObject:p];
            p.hidden = NO;
        }
        CGFloat h = MIN(40.0, MAX(34.0, u.size.height - 4));
        CGFloat wd = g.count == 1 ? MAX(h, MIN(u.size.width, 56.0)) : u.size.width + 8;
        CGRect f = CGRectMake(round(CGRectGetMidX(u) - wd / 2), round(CGRectGetMidY(u) - h / 2), round(wd), round(h));
        // Never past the edge of the screen, where its round end was cut off.
        CGRect stands = [sup convertRect:f toView:w];
        CGFloat over = CGRectGetMaxX(stands) - (w.bounds.size.width - 5), under = 5 - CGRectGetMinX(stands);
        if (over > 0 && over < 30) f.size.width -= over;
        if (under > 0 && under < 30) { f.origin.x += under; f.size.width -= under; }
        if (!p) {
            p = [[PVGlassLook alloc] initWithKind:PVGlassPill];
            p.tag = kPillTag;
            objc_setAssociatedObject(first, &kCtrlPillKey, p, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [pills addObject:p];
            if (!headerPills) headerPills = NSHashTable.weakObjectsHashTable;
            [headerPills addObject:p];
        }
        [used addObject:p];
        UIView *back = first;
        for (UIControl *c in g) if ([sup.subviews indexOfObject:c] < [sup.subviews indexOfObject:back]) back = c;
        [UIView performWithoutAnimation:^{
            // Keep zPosition non-negative so an opaque parent backing layer never buries the pill.
            p.layer.zPosition = 0.0;
            if (p.superview != sup || [sup.subviews indexOfObject:p] > [sup.subviews indexOfObject:back])
                [sup insertSubview:p belowSubview:back];
            if (!CGRectEqualToRect(p.frame, f)) p.frame = f;
            [p setRadius:h / 2];
            NSHashTable *ctrls = objc_getAssociatedObject(p, &kPillCtrlsKey);
            if (!ctrls) { ctrls = NSHashTable.weakObjectsHashTable; objc_setAssociatedObject(p, &kPillCtrlsKey, ctrls, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
            for (UIControl *c in g) {
                [ctrls addObject:c];
                if (!objc_getAssociatedObject(c, &kOrigZKey))
                    objc_setAssociatedObject(c, &kOrigZKey, @(c.layer.zPosition), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                if (c.layer.zPosition < 1.0) c.layer.zPosition = 1.0;
            }
        }];
    }
    // A button gone for good: its pill goes too. One that only failed the check for
    // a moment keeps its pill, hidden, instead of the pill being rebuilt (the flicker).
    // A pill is hidden only after its button has been missing for a while: a single
    // pass that misses it (mid-scroll, mid-layout) no longer makes it blink.
    static char kSeenKey;
    for (PVGlassLook *p in pills.allObjects) {
        if ([used containsObject:p]) {
            objc_setAssociatedObject(p, &kSeenKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (p.hidden) p.hidden = NO;
            continue;
        }
        if (p.superview.window) {
            NSNumber *seen = objc_getAssociatedObject(p, &kSeenKey);
            if (!p.hidden && (!seen || now - seen.doubleValue > 0.6)) p.hidden = YES;
            else if (!p.hidden) {
                // Look again once the grace time is over, in case nothing lays out meanwhile.
                __weak UIViewController *weakVC = vc;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    UIViewController *again = weakVC;
                    if (again.viewIfLoaded.window) PVGlassHeader(again);
                });
            }
            continue;
        }
        PVRestoreControls(p);
        [p removeFromSuperview];
        [pills removeObject:p];
    }
}

#pragma mark - Tab bar

static char kTabTitleKey;
static char kWideKey;

static BOOL PVTabLookMatches(UITabBarAppearance *a, UITabBarAppearance *ref) {
    if (!a) return YES;
    if (a.backgroundImage || a.shadowImage) return NO;
    if ((a.backgroundEffect == nil) != (ref.backgroundEffect == nil)) return NO;
    UIColor *c = a.backgroundColor, *r = ref.backgroundColor;
    if (!c || !r) return (c == nil || CGColorGetAlpha(c.CGColor) < .01) == (r == nil || CGColorGetAlpha(r.CGColor) < .01);
    return [c isEqual:r];
}
static UITabBarAppearance *PVTabGlassCopy(UITabBarAppearance *a) {
    UITabBarAppearance *c = a ? [a copy] : [UITabBarAppearance new];
    [c configureWithDefaultBackground];   // iOS 26: the system's Liquid Glass bar; item colours stay
    c.shadowColor = UIColor.clearColor;
    return c;
}
/// iOS 26 draws the floating tab bar in Liquid Glass unless the app gives it a
/// solid look; Zalo does (solid dark on most tabs). Put the system glass back
/// each time Zalo sets its look again.
static void PVTabBarGlass(UITabBar *bar) {
    if (@available(iOS 26.0, *)) {
        if (!PVGlassHeaderOn()) return;
        static UITabBarAppearance *ref;
        if (!ref) { ref = [UITabBarAppearance new]; [ref configureWithDefaultBackground]; }
        if (!PVTabLookMatches(bar.standardAppearance, ref) || !PVTabLookMatches(bar.scrollEdgeAppearance, ref)) {
            bar.standardAppearance = PVTabGlassCopy(bar.standardAppearance);
            bar.scrollEdgeAppearance = PVTabGlassCopy(bar.scrollEdgeAppearance ?: bar.standardAppearance);
        }
        if (bar.backgroundImage) bar.backgroundImage = nil;
        if (bar.barTintColor) bar.barTintColor = nil;
        if (bar.backgroundColor && CGColorGetAlpha(bar.backgroundColor.CGColor) > .01) bar.backgroundColor = nil;
        if (!bar.translucent) bar.translucent = YES;
        // A solid plate Zalo laid under the items (its own view, not UIKit's).
        for (UIView *v in bar.subviews) {
            NSString *n = NSStringFromClass(v.class);
            if (v.hidden || [n hasPrefix:@"_"] || [n hasPrefix:@"UI"] || [v isKindOfClass:UIControl.class] ||
                v.bounds.size.width < bar.bounds.size.width * .9 || v.bounds.size.height < bar.bounds.size.height * .6) continue;
            BOOL plate = [v isKindOfClass:UIImageView.class] ||
                (v.backgroundColor && CGColorGetAlpha(v.backgroundColor.CGColor) > .45 && !v.subviews.count);
            if (plate) v.hidden = YES;
        }
    }
}

// iOS 26 makes the floating bar as wide as its tabs: with two of Zalo's five hidden it
// shrank to a stub in the middle. A tab is as wide as its name, so the names get blank
// room at both ends and the bar comes out at its usual width; iOS still does the layout,
// the sliding lens and the touches itself.
static NSString *const kRoom = @"\u00a0";
NSString *PVPlainTitle(NSString *title) {
    return [title stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:kRoom]];
}
static void PVWidenTabs(UITabBar *bar) {
    if (!NSClassFromString(@"UIGlassEffect")) return;
    NSUInteger count = bar.items.count;
    CGFloat width = bar.bounds.size.width;
    BOOL few = count >= 2 && count <= 4 && width >= 300 && width <= 480;
    if (!few && !objc_getAssociatedObject(bar, &kWideKey)) return;
    objc_setAssociatedObject(bar, &kWideKey, few ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSDictionary *look = bar.standardAppearance.stackedLayoutAppearance.normal.titleTextAttributes;
    UIFont *font = look[NSFontAttributeName] ?: [UIFont systemFontOfSize:10 weight:UIFontWeightMedium];
    NSDictionary *as = @{ NSFontAttributeName: font };
    CGFloat blank = MAX(1.5, [kRoom sizeWithAttributes:as].width);
    CGFloat each = (width - 42 - 8) / MAX(1, count);
    for (UITabBarItem *item in bar.items) {
        NSString *plain = PVPlainTitle(item.title);
        if (!plain.length) continue;
        CGFloat spare = few ? each * .96 - 31 - [plain sizeWithAttributes:as].width : 0;
        NSInteger side = MAX(0, MIN(40, (NSInteger)(spare / 2 / blank)));
        NSString *room = [@"" stringByPaddingToLength:(NSUInteger)side withString:kRoom startingAtIndex:0];
        NSString *want = [NSString stringWithFormat:@"%@%@%@", room, plain, room];
        if ([want isEqualToString:item.title]) continue;
        item.title = want;
        item.accessibilityLabel = plain;
    }
}

void PVGlassTabBar(UITabBar *bar) {
    PVTabBarGlass(bar);
    PVInkTabs(bar);
    BOOL bare = [NSUserDefaults.standardUserDefaults boolForKey:PVGlassIconTabsKey];
    for (UITabBarItem *item in bar.items) {
        NSString *saved = objc_getAssociatedObject(item, &kTabTitleKey);
        if (bare) {
            if (!saved && item.title.length) objc_setAssociatedObject(item, &kTabTitleKey, item.title, OBJC_ASSOCIATION_COPY_NONATOMIC);
            if (item.title) item.title = nil;
        } else if (saved) {
            objc_setAssociatedObject(item, &kTabTitleKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
            item.title = saved;
        }
    }
    if (!bare) PVWidenTabs(bar);
}

#pragma mark - Scroll edge blur

static void PVHideEdge(UIScrollView *sv, SEL sel) {
    if (![sv respondsToSelector:sel]) return;
    id e = ((id (*)(id, SEL))objc_msgSend)(sv, sel);
    if (![e respondsToSelector:@selector(setHidden:)] || ![e respondsToSelector:@selector(isHidden)]) return;
    if (!((BOOL (*)(id, SEL))objc_msgSend)(e, @selector(isHidden))) ((void (*)(id, SEL, BOOL))objc_msgSend)(e, @selector(setHidden:), YES);
}

void PVGlassScrollView(UIScrollView *sv) {
    if (@available(iOS 26.0,*)) {
        if (![sv isKindOfClass:UITableView.class] && ![sv isKindOfClass:UICollectionView.class]) return;
        static char lastEdgeKey;
        NSNumber *last = objc_getAssociatedObject(sv,&lastEdgeKey);
        CFTimeInterval now = CACurrentMediaTime();
        if (last && now - last.doubleValue < .5) return;
        objc_setAssociatedObject(sv,&lastEdgeKey,@(now),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else return;
    PVHideEdge(sv, @selector(topEdgeEffect));
    PVHideEdge(sv, @selector(bottomEdgeEffect));
}
