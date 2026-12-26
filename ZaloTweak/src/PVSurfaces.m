// SPDX-License-Identifier: GPL-3.0-or-later
#import "PVComposer.h"
#import "PVExtras.h"
#import "PVMenu.h"
#import "PVLog.h"
#import "PVGlass.h"
#import "PVInk.h"
#import "PVStyle.h"
#import "PVDiscCore.h"
#import <AVFoundation/AVFoundation.h>
#import <VideoToolbox/VideoToolbox.h>
#import <objc/runtime.h>
#import <objc/message.h>

NSString *const PVInboxGlassKey = @"pvx.glass.inbox";
@interface PVWeakBox : NSObject
@property(nonatomic,weak) UIView *view;
@end
@implementation PVWeakBox
@end
static char postKey;       // a row of a feed that has a card of its own
static char rootKey, listKey, chatKey, rowKey, barKey;
static NSHashTable<UIViewController *> *tabs, *chats;
static UIImage *appImage, *chatImage, *callImage;
static NSUserDefaults *prefs(void) { return NSUserDefaults.standardUserDefaults; }
// The three switches asked for on every colour change and every scrolled frame.
// Reading them from the defaults each time adds up to a dropped frame.
static CFTimeInterval flagsAt;
static BOOL flagApp, flagChat, flagGlass;
static void readFlags(void) {
    CFTimeInterval now = CACurrentMediaTime();
    if (now - flagsAt < .25) return;
    flagsAt = now;
    flagApp = [prefs() boolForKey:@"pvx.appwall"];
    flagChat = [prefs() boolForKey:@"pvx.wall"];
    flagGlass = [prefs() boolForKey:PVInboxGlassKey];
}
static BOOL appWallOn(void) { readFlags(); return flagApp; }
static BOOL chatWallOn(void) { readFlags(); return flagChat; }
// Light theme and no wallpaper: Zalo's header is one flat blue and its pages are
// white. Glass has nothing to bend there and turns into a white slab that swallows
// the white words on it, so Zalo's own look stays.
BOOL PVXPlainLook(UIView *view, BOOL chat) {
    if (view.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark) return NO;
    readFlags();
    return !flagApp && !(chat && flagChat);
}
// What a class is never changes, so its name is looked at once.
typedef NS_OPTIONS(NSUInteger, PVKind) {
    PVKindKnown = 1, PVKindLeave = 2, PVKindZaloCell = 4, PVKindList = 8, PVKindFloating = 16,
    PVKindParked = 32, PVKindIndex = 64, PVKindHeadBack = 128,
};
static BOOL popupName(NSString *low);
static PVKind kindOf(UIView *v) {
    static CFMutableDictionaryRef kinds;
    if (!kinds) kinds = CFDictionaryCreateMutable(NULL,0,NULL,NULL);
    Class type = object_getClass(v);
    PVKind kind = (PVKind)CFDictionaryGetValue(kinds,(__bridge const void *)type);
    if (kind) return kind;
    kind = PVKindKnown;
    NSString *name = NSStringFromClass(v.class);
    if ([v isKindOfClass:UIControl.class] || [v isKindOfClass:UIImageView.class] || [v isKindOfClass:UILabel.class] ||
        [v isKindOfClass:UIVisualEffectView.class] || [v isKindOfClass:UITabBar.class] ||
        [v isKindOfClass:UINavigationBar.class] || [name hasPrefix:@"PV"]) kind |= PVKindLeave;
    BOOL cell = [v isKindOfClass:UITableViewCell.class] || [v isKindOfClass:UICollectionViewCell.class];
    if (cell && ![name hasPrefix:@"UI"] && ![name hasPrefix:@"_UI"]) kind |= PVKindZaloCell;
    if (cell || [v isKindOfClass:UITableView.class] || [v isKindOfClass:UICollectionView.class] ||
        [v isKindOfClass:UITableViewHeaderFooterView.class] || [v isKindOfClass:UICollectionReusableView.class]) kind |= PVKindList;
    NSString *low = name.lowercaseString;
    if (popupName(low)) kind |= PVKindFloating;
    for (NSString *part in @[ @"popup", @"popover", @"sheet", @"alert", @"toast", @"record", @"voice", @"wave" ])
        if ([low containsString:part]) kind |= PVKindFloating;
    if ([name hasSuffix:@"ZDSTabs"] || [name hasSuffix:@"GlobalSearchTabView"] || [name hasSuffix:@"NewContactSubTabbarView"]) kind |= PVKindParked;
    if ([name hasSuffix:@"CustomizeSectionIndexView"]) kind |= PVKindIndex;
    if ([name containsString:@"NavigationBarBackgroundView"]) kind |= PVKindHeadBack;
    CFDictionarySetValue(kinds,(__bridge const void *)type,(const void *)kind);
    return kind;
}
// A chat shows its own picture only when asked to; otherwise the app's wallpaper.
static BOOL ownChatWall(void) {
    return [prefs() boolForKey:@"pvx.wall"] &&
        !([prefs() boolForKey:@"pvx.appwall"] && [prefs() boolForKey:@"pvx.chatfollows"]);
}
NSURL *PVXWallURL(void) {
    NSURL *docs = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *d = [docs URLByAppendingPathComponent:@"PVBusiness" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:d withIntermediateDirectories:YES attributes:nil error:nil];
    return [d URLByAppendingPathComponent:@"chat-wallpaper.jpg"];
}
NSURL *PVXWallVideoURL(void) {
    return [PVXWallURL().URLByDeletingLastPathComponent URLByAppendingPathComponent:@"chat-wallpaper.mp4"];
}
NSURL *PVXAppWallURL(void) {
    return [PVXWallURL().URLByDeletingLastPathComponent URLByAppendingPathComponent:@"app-wallpaper.jpg"];
}
NSURL *PVXAppWallVideoURL(void) {
    return [PVXWallURL().URLByDeletingLastPathComponent URLByAppendingPathComponent:@"app-wallpaper.mp4"];
}
NSURL *PVXCallWallURL(void) {
    return [PVXWallURL().URLByDeletingLastPathComponent URLByAppendingPathComponent:@"call-wallpaper.jpg"];
}
NSURL *PVXCallWallVideoURL(void) {
    return [PVXWallURL().URLByDeletingLastPathComponent URLByAppendingPathComponent:@"call-wallpaper.mp4"];
}
BOOL PVXOwnCallWall(void) {
    return [prefs() boolForKey:@"pvx.callwall"] && [NSFileManager.defaultManager fileExistsAtPath:PVXCallWallURL().path];
}
// Our changes often run inside a transition or keyboard animation. Without this
// the old solid colours fade out and new backgrounds slide or grow into place.
// How much of a stall is the mod's own, for the log.
static CFTimeInterval ownCost, ownTotal;
static __weak UIScrollView *latestMoving;   // the list last moved by a finger, for the log
static int ownDepth;
double PVXCostBegin(void) { return ownDepth++ ? 0 : CACurrentMediaTime(); }
void PVXCostEnd(double began) {
    if (--ownDepth || began <= 0) return;
    double took = CACurrentMediaTime()-began;
    ownCost += took; ownTotal += took;
}
static void unanimated(void (^changes)(void)) {
    double cost = PVXCostBegin();
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [UIView performWithoutAnimation:changes];
    [CATransaction commit];
    PVXCostEnd(cost);
}
// Zalo's "RightMenu" screens (group and My Documents info) are whole pages.
static BOOL popupName(NSString *low) {
    return [low containsString:@"menu"] && ![low containsString:@"rightmenu"];
}
static BOOL isList(UIView *v) {
    return [v isKindOfClass:UITableView.class] || [v isKindOfClass:UICollectionView.class];
}
// Tab roots and known native directory lists only. Never infer eligibility
// from the presence of a generic scroll view or a search label.
static BOOL tabPage(UIViewController *vc) {
    UITabBarController *tabs = vc.tabBarController;
    if (!tabs || [vc isKindOfClass:UINavigationController.class] || [vc isKindOfClass:UITabBarController.class]) return NO;
    UIViewController *ancestor = vc;
    for (int i = 0; i < 6 && ancestor; i++) {
        UIViewController *parent = ancestor.parentViewController;
        if (parent == tabs && [tabs.viewControllers containsObject:ancestor]) return YES;
        UINavigationController *nav = ancestor.navigationController;
        if (nav && nav.parentViewController == tabs && nav.viewControllers.firstObject == ancestor) return YES;
        if (!parent || [parent isKindOfClass:UINavigationController.class] || [parent isKindOfClass:UITabBarController.class]) break;
        ancestor = parent;
    }
    return NO;
}
static BOOL profilePage(UIViewController *vc) {
    NSString *type = [NSStringFromClass(vc.class) componentsSeparatedByString:@"."].lastObject;
    return [@[@"ProfileViewControllerV3",@"NIProfileTableViewController",@"NIPreviewProfileViewController",
              @"ProfileViewfullController"] containsObject:type];
}
static BOOL screenEligible(UIViewController *vc) {
    if (tabPage(vc)) return YES;
    // The profile page is pushed (or embedded) over a tab, so it is not a tab
    // root, but it needs the same wallpaper behind its cells.
    if (profilePage(vc)) return YES;
    UINavigationController *nav = vc.navigationController;
    if (!nav || nav.parentViewController != vc.tabBarController || !vc.tabBarController || nav.topViewController != vc) return NO;
    NSString *name = [NSStringFromClass(vc.class) componentsSeparatedByString:@"."].lastObject;
    return [@[@"ContactListViewController",@"FriendListViewController",@"GroupListViewController",
              @"ZSContactListViewController",@"ZSFriendListViewController",@"ZSGroupListViewController"] containsObject:name];
}
BOOL PVXListGlassActive(UIViewController *vc) {
    return screenEligible(vc) && [prefs() boolForKey:PVInboxGlassKey] && !PVXPlainLook(vc.viewIfLoaded,NO);
}

// Glass is a sibling BEHIND the content. Never put a tint, mask or blur over
// the table, its images, the user's avatar, or the interactive toolbar.
// Reuse one low-resolution sample per wallpaper for all panes. A clear
// effect can otherwise turn solid on a flat field or a masked scroll layer.
static UIImage *glassSample(UIImage *image) {
    if (!image || UIAccessibilityIsReduceTransparencyEnabled()) return nil;
    CGFloat longest = MAX(image.size.width,image.size.height);
    if (longest < 1) return nil;
    CGSize size = CGSizeMake(MAX(1,round(36*image.size.width/longest)),MAX(1,round(36*image.size.height/longest)));
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.scale = 1; format.opaque = YES;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context){
        CGContextSetInterpolationQuality(context.CGContext,kCGInterpolationHigh);
        [image drawInRect:(CGRect){CGPointZero,size}];
    }];
}
// Lightweight static frosted-glass panel for list rows. Avoids UIGlassEffect
// inside reusable cells (which replays its appear animation on every cell reuse
// and causes visible flickering and scroll stutter on iOS 26).
@interface PVPane : UIView
- (void)sample:(UIImage *)image inWall:(UIImageView *)wall;
- (void)useGlass;
- (void)useMotionGlass:(BOOL)moving;
/// Denser system glass, for words that lie over other words.
- (void)dense;
- (void)denseAt:(CGFloat)strength;
/// A menu, a dialog, a sheet: what lies beneath must not be read through it.
- (void)words;
/// The same: 0 over a page that is dimmed already, 1 for a menu or a sheet, 2 for a bar that messages go under.
- (void)wordsAt:(NSInteger)level;
/// The glass itself takes a colour (a red "Xóa"); nil for plain glass.
- (void)stain:(UIColor *)color;
@end
static NSHashTable<PVPane *> *panes;
// A piece of glass or a wallpaper that comes and goes, or jumps between two sizes, several times
// within a moment: what the eye sees as flicker. For the log: class names and sizes only.
@interface PVFlips : NSObject
@property(nonatomic) CFTimeInterval began;
@property(nonatomic) int count;
@property(nonatomic) CGSize last, before;
@property(nonatomic) int stood;            // 0 never looked at, 1 seen, 2 not seen
@property(nonatomic) BOOL asked;
@end
@implementation PVFlips
@end
static PVFlips *flipsOf(UIView *v) {
    static char flipKey;
    if (!v) return nil;
    PVFlips *f = objc_getAssociatedObject(v,&flipKey);
    if (!f) { f = [PVFlips new]; objc_setAssociatedObject(v,&flipKey,f,OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    return f;
}
static void flipped(UIView *v, UIView *host, NSString *what) {
    static int told;
    if (!v || told >= 40 || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    PVFlips *f = flipsOf(v);
    CFTimeInterval now = CACurrentMediaTime();
    if (now-f.began > 1.5) { f.began = now; f.count = 0; }
    if (++f.count != 3) return;
    told++;
    UIResponder *vc = host;
    while (vc && ![vc isKindOfClass:UIViewController.class]) vc = vc.nextResponder;
    CGSize size = v.bounds.size;
    PVLog(@"flick: %@ %@ %.0fx%.0f in %@ < %@ at %@ within %.1f s",[v isKindOfClass:UIImageView.class] || ![NSStringFromClass(v.class) isEqualToString:@"PVPane"] ? @"wallpaper" : @"glass",what,
          size.width,size.height,NSStringFromClass(host.class),NSStringFromClass(host.superview.class),vc ? NSStringFromClass(vc.class) : @"-",now-f.began);
}
// Taken away and put back in one go is never drawn: only what is left at the end of the turn
// counts. Without this the letters of Danh bạ and the "•••" board filled the log, and nobody
// had seen them blink.
static void maybeFlipped(UIView *v, UIView *host, NSString *what) {
    PVFlips *f = flipsOf(v);
    if (!f.stood) f.stood = v.hidden ? 2 : 1;   // as it is before the change now being made
    if (f.asked) return;
    f.asked = YES;
    __weak UIView *weak = v, *weakHost = host;
    dispatch_async(dispatch_get_main_queue(),^{
        UIView *pane = weak;
        // Gone for good by now, as when a header changes from one picture to another. 3.35.95 went
        // on here with nothing in hand and the app closed.
        if (!pane) return;
        UIView *under = pane.superview ?: weakHost;
        PVFlips *mark = flipsOf(pane);
        mark.asked = NO;
        if (!under.window) { mark.stood = 0; return; }       // the row itself went away
        int now = pane.window && !pane.hidden ? 1 : 2;
        if (now == mark.stood) return;
        mark.stood = now;
        flipped(pane,under,what);
    });
}
static void flippedSize(UIView *v) {
    PVFlips *f = flipsOf(v);
    CGSize size = v.bounds.size;
    if (CGSizeEqualToSize(size,f.last)) return;
    if (v.window && f.last.width > 0 && CGSizeEqualToSize(size,f.before)) flipped(v,v.superview,@"two sizes");
    f.before = f.last; f.last = size;
}
static UIColor *lsTint(void) {
    static UIColor *tint; static dispatch_once_t once;
    dispatch_once(&once,^{ tint = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        return [UIColor colorWithWhite:0 alpha:t.userInterfaceStyle == UIUserInterfaceStyleDark ? .18 : .06]; }]; });
    return tint;
}
// LS rounds whatever is as low as a button into a capsule, up to 22 points.
static CGFloat lsRadius(CGFloat radius, CGSize size) {
    return PVXLiquidLS() && radius >= 6 && size.height <= 60 ? MIN(22,size.height/2) : radius;
}
@implementation PVPane {
    CGFloat _strength;
    CAGradientLayer *_glint;
    UIVisualEffectView *_real;
    BOOL _moving;
    NSInteger _denseFor;
    UIColor *_stain;
    BOOL _words;
    NSInteger _level;                    // see wordsAt:
    UIView *_wash;
    CALayer *_ground;
}
// The colour of the glass: thicker over a page that goes by, red on "Xóa", the light smoke of
// Liquid LS. As the glass's own tint it can come and go while the glass comes up or the page
// under it slides, and giving the glass another tint makes it come up anew. So it is a plain
// layer under the glass, and the glass is never touched again once it is made.
- (void)ground {
    if (!_ground) {
        _ground = [CALayer layer];
        [self.layer insertSublayer:_ground atIndex:0];
    }
    BOOL dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark, ls = PVXLiquidLS();
    UIColor *colour = nil;
    if (_words || !_real) colour = nil;
    else if (_stain) colour = _stain;
    else if (_strength > 0) colour = [UIColor colorWithWhite:dark ? .1 : .97 alpha:ls ? MIN(_strength,.44) : _strength];
    else if (ls) colour = lsTint();
    CGColorRef now = [colour resolvedColorWithTraitCollection:self.traitCollection].CGColor;
    if (now == _ground.backgroundColor || (now && _ground.backgroundColor && CGColorEqualToColor(now,_ground.backgroundColor))) return;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    _ground.backgroundColor = now;
    [CATransaction commit];
}
// Clear glass only bends what is behind it: the names in a list could be read right through the
// menu over them. Here the glass is the frosted one, on a thin plate of its own. It reaches a little
// past the edge, where its lit rim is cut off, and a hairline marks the edge instead.
static const CGFloat wordsPast = 7;
- (void)words { [self wordsAt:1]; }
// How much of a plate lies under the frosted glass, and over it. With most of it plate, the menus
// were plain dark grey boxes: the frosting alone already makes names unreadable.
- (CGFloat)plate:(BOOL)over {
    static const CGFloat under[3] = {.14,.28,.36}, above[3] = {.24,.42,.50};
    if (!PVXLiquidLS() && _level < 2) return over ? .46 : .26;
    return over ? above[_level] : under[_level];
}
- (void)wordsAt:(NSInteger)level {
    level = MAX(0,MIN(2,level));
    if (level != _level) { _level = level; _denseFor = 0; }
    UIUserInterfaceStyle style = self.traitCollection.userInterfaceStyle;
    if (!_real) return;
    if (_words && _denseFor == style+1) return;
    if (!_words) {
        _words = YES;
        UIView *old = _real;
        _real = nil;
        [self useGlass];
        if (!_real) { _real = (UIVisualEffectView *)old; _words = NO; return; }
        [old removeFromSuperview];
    }
    BOOL dark = style == UIUserInterfaceStyleDark;
    // A layer of its own and not the glass's tint, which can flicker as the glass comes up.
    if (!_wash) {
        _wash = [UIView new];
        _wash.userInteractionEnabled = NO;
        _wash.autoresizingMask = UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    }
    if (_wash.superview != _real.contentView) { _wash.frame = _real.contentView.bounds; [_real.contentView addSubview:_wash]; }
    _wash.backgroundColor = [UIColor colorWithWhite:dark ? .11 : .97 alpha:[self plate:YES]];
    _denseFor = style+1;
    [self rim];
    [self setNeedsLayout];
}
- (void)useMotionGlass:(BOOL)moving {
    // Keep a native surface, remade when the backdrop starts or stops moving.
    // Only a backdrop that starts moving needs it: one that stops stays right. The
    // old surface leaves after the new one is drawn, or the pill blinks.
    if (moving && !_moving) {
        UIView *old = _real;
        _real = nil;
        [self rim];
        [self useGlass];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.12*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ [old removeFromSuperview]; });
    }
    if (moving) _moving = YES;
    [self useGlass];
}
- (void)dense { [self denseAt:.62]; }
- (void)remake {
    if (!_real) return;
    UIView *old = _real;
    BOOL words = _words;
    _real = nil; _denseFor = 0;
    [self useGlass];
    if (!_real) { _real = (UIVisualEffectView *)old; return; }
    if (words) [self wordsAt:_level];
    [self setNeedsLayout];
    [old removeFromSuperview];
}
- (void)didMoveToSuperview {
    [super didMoveToSuperview];
    PVXBounce(self.superview);
    if (self.superview.window) maybeFlipped(self,self.superview,@"put back");
}
- (void)willMoveToSuperview:(UIView *)next {
    if (!next && self.window) maybeFlipped(self,self.superview,@"put back");
    [super willMoveToSuperview:next];
}
- (void)setHidden:(BOOL)hidden {
    if (hidden != self.hidden && self.window) maybeFlipped(self,self.superview,@"on and off");
    [super setHidden:hidden];
}
- (void)denseAt:(CGFloat)strength {
    if (_words) { [self wordsAt:_level]; return; }
    _strength = strength;
    [self ground];
}
- (void)stain:(UIColor *)color {
    if (_stain == color || [_stain isEqual:color]) return;
    _stain = color;
    [self ground];
}
- (void)useGlass {
    Class c = NSClassFromString(@"UIGlassEffect");
    // UIKit's own glass adapts to Reduce Transparency itself.
    if (_real || !c || ![c respondsToSelector:@selector(effectWithStyle:)]) return;
    id effect = ((id (*)(id, SEL, NSInteger))objc_msgSend)(c, @selector(effectWithStyle:), PVXLiquidLS() && !_words ? 1 : 0);   // regular: text stays readable
    if (![effect isKindOfClass:UIVisualEffect.class]) return;
    _real = [[UIVisualEffectView alloc] initWithEffect:effect];
    _real.userInteractionEnabled = NO;
    _real.clipsToBounds = YES;
    _real.layer.cornerCurve = kCACornerCurveContinuous;
    [self addSubview:_real];
    _glint.hidden = YES;
    [self rim];
    [self setNeedsLayout];
}
- (instancetype)init {
    if ((self = [super initWithFrame:CGRectZero])) {
        if (!panes) panes = NSHashTable.weakObjectsHashTable;
        [panes addObject:self];
        self.userInteractionEnabled = NO;
        self.accessibilityElementsHidden = YES;
        self.clipsToBounds = YES;
        self.opaque = NO;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.borderWidth = 0.65;
        _glint = [CAGradientLayer layer];
        _glint.startPoint = CGPointMake(0.15, 0.0);
        _glint.endPoint = CGPointMake(0.25, 1.0);
        _glint.locations = @[@0, @0.28, @0.84, @1];
        [self.layer addSublayer:_glint];
        _glint.hidden = YES;   // only the system glass is shown, never a drawn one
        [self useGlass];
        [self rim];
    }
    return self;
}
- (void)rim {
    BOOL dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    self.backgroundColor = dark ? [UIColor colorWithWhite:0.06 alpha:0.56] : [UIColor colorWithWhite:1.0 alpha:0.68];
    self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:dark ? 0.22 : 0.72].CGColor;
    // iOS 26+: the system glass alone. Older iOS: no glass at all.
    self.backgroundColor = UIColor.clearColor; self.layer.borderWidth = 0; _glint.hidden = YES;
    if (_words && _real) {
        self.backgroundColor = [UIColor colorWithWhite:dark ? .11 : .97 alpha:[self plate:NO]];
        BOOL ls = PVXLiquidLS();       // the thin bright edge of Liquid LS, as on its other glass
        self.layer.borderWidth = ls ? .8 : .5;
        self.layer.borderColor = [UIColor colorWithWhite:dark || ls ? 1 : 0 alpha:ls ? (dark ? .36 : .58) : dark ? .16 : .1].CGColor;
    }
    [self ground];
    _glint.colors = @[(id)[UIColor colorWithWhite:1.0 alpha:dark ? 0.13 : 0.30].CGColor,
                      (id)[UIColor colorWithWhite:1.0 alpha:dark ? 0.04 : 0.08].CGColor,
                      (id)[UIColor colorWithWhite:1.0 alpha:0.01].CGColor,
                      (id)[UIColor colorWithWhite:1.0 alpha:dark ? 0.06 : 0.18].CGColor];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    if (!CGRectEqualToRect(_glint.frame, self.bounds)) {
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        _glint.frame = self.bounds;
        [CATransaction commit];
    }
    if (!CGRectEqualToRect(_ground.frame, self.bounds)) {
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        _ground.frame = self.bounds;
        [CATransaction commit];
    }
    if (_real && _words) {
        _real.frame = CGRectInset(self.bounds,-wordsPast,-wordsPast);
        _real.layer.cornerRadius = self.layer.cornerRadius+wordsPast;
        if (_real.layer.borderWidth > 0) _real.layer.borderWidth = 0;
    } else if (_real) { _real.frame = self.bounds; _real.layer.cornerRadius = self.layer.cornerRadius; PVXLSEdge(_real); }
    flippedSize(self);
}
- (void)sample:(UIImage *)image inWall:(UIImageView *)wall {
    (void)image; (void)wall;
}
- (void)traitCollectionDidChange:(UITraitCollection *)prev {
    [super traitCollectionDidChange:prev];
    if (prev.userInterfaceStyle != self.traitCollection.userInterfaceStyle) { [self rim]; if (_words) [self wordsAt:_level]; }
}
@end

void PVXRemakePanes(void) { for (PVPane *pane in panes.allObjects) [pane remake]; }

// UIKit makes a cell's content view when it is first asked for, and puts it above what is
// already there. Zalo adds some buttons (the stickers and GIFs of the panel) to the cell
// itself and never asks: our looking at it laid a clear sheet over them that took every tap.
static UIView *contentOf(UIView *cell) {
    if (![cell respondsToSelector:@selector(contentView)]) return nil;
    NSArray<UIView *> *before = cell.subviews;
    UIView *content = [(id)cell contentView];
    if (content && content.superview == cell && before.count && ![before containsObject:content]) [cell sendSubviewToBack:content];
    return content;
}
// Glass must never cover what it backs. Zalo can add a row's content after the
// pane is in, and underneath it, so subview order alone is not enough: where the
// host draws no background of its own, the pane sits below every sibling.
// Zalo sends views of its own to the back when it lays them out, and so do we. Each move asks
// for another layout: with both insisting, that never ended. After a few tries ours gives way.
static BOOL mayMove(UIView *v) {
    static char tryKey;
    NSMutableArray<NSNumber *> *tries = objc_getAssociatedObject(v,&tryKey);
    double now = CACurrentMediaTime();
    if (!tries) objc_setAssociatedObject(v,&tryKey,tries = [@[ @(now), @0 ] mutableCopy],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (now-tries[0].doubleValue > 2) { tries[0] = @(now); tries[1] = @0; }
    else if (tries[1].intValue >= 5) {
        static int told;
        if (tries[1].intValue == 5 && told++ < 8) { tries[1] = @6; PVLog(@"ui: gave way in %@",NSStringFromClass(v.superview.class)); }
        return NO;
    }
    tries[1] = @(tries[1].intValue+1);
    return YES;
}
static void lowest(UIView *v, UIView *host) {
    if (v.superview == host && host.subviews.firstObject != v && mayMove(v)) [host sendSubviewToBack:v];
}
static CGFloat paneDepth(UIView *host) {
    if ([host isKindOfClass:UINavigationBar.class]) return 0;
    for (UIView *sub in host.subviews) {
        if (sub.hidden || [sub isKindOfClass:PVPane.class]) continue;
        NSString *name = NSStringFromClass(sub.class);
        if ([name containsString:@"Background"] || [name hasPrefix:@"PVWall"] || [name hasPrefix:@"PVLoop"]) return 0;
    }
    return -1;
}
static void place(PVPane *panel, UIView *host, CGRect frame, CGFloat radius) {
    radius = lsRadius(radius,frame.size);
    panel.layer.zPosition = paneDepth(host);
    UIView *bgSub = nil;
    if ([host isKindOfClass:UINavigationBar.class]) {
        for (UIView *sub in host.subviews) {
            if ([NSStringFromClass(sub.class) containsString:@"BarBackground"]) { bgSub = sub; break; }
        }
    }
    if (panel.superview != host) {
        if (bgSub) [host insertSubview:panel aboveSubview:bgSub];
        else [host insertSubview:panel atIndex:0];
    } else if (!bgSub && ![host.subviews.firstObject isKindOfClass:PVPane.class] && !objc_getAssociatedObject(panel,&barKey)) {
        if (panel.layer.zPosition >= 0) lowest(panel,host);   // below zero it is drawn first anyway
    }
    if (!CGRectEqualToRect(panel.frame,frame)) panel.frame = frame;
    if (panel.layer.cornerRadius != radius) panel.layer.cornerRadius = radius;
}

// The shade over a wallpaper: dark in the dark theme, light in the light one. All of
// them are kept in a list, so the slider changes every screen at once.
@interface PVDimView : UIView
- (instancetype)initForChat:(BOOL)chat;
@end
static NSHashTable<PVDimView *> *dims;
double PVXDimLevel(BOOL chat) {
    NSString *key = chat ? @"pvx.walldim.level" : @"pvx.appwalldim.level";
    id value = [prefs() objectForKey:key];
    // Before the slider there was a switch.
    if (![value isKindOfClass:NSNumber.class]) return [prefs() boolForKey:chat ? @"pvx.walldim" : @"pvx.appwalldim"] ? .48 : 0;
    return MIN(.9,MAX(0,[value doubleValue]));
}
UIColor *PVXDimColor(double level) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        return t.userInterfaceStyle == UIUserInterfaceStyleDark ? [UIColor colorWithWhite:0 alpha:level] : [UIColor colorWithWhite:1 alpha:MIN(.92,level*1.12)];
    }];
}
@implementation PVDimView { BOOL _chat; }
- (instancetype)initForChat:(BOOL)chat {
    if ((self = [super initWithFrame:CGRectZero])) {
        _chat = chat;
        self.userInteractionEnabled = NO;
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
        if (!dims) dims = NSHashTable.weakObjectsHashTable;
        [dims addObject:self];
        [self show];
    }
    return self;
}
- (void)show {
    double level = PVXDimLevel(_chat);
    self.layer.backgroundColor = [PVXDimColor(level) resolvedColorWithTraitCollection:self.traitCollection].CGColor;
    self.hidden = level < .01;
}
- (void)traitCollectionDidChange:(UITraitCollection *)prev { [super traitCollectionDidChange:prev]; [self show]; }
- (void)didMoveToWindow { [super didMoveToWindow]; if (self.window) [self show]; }
@end
void PVXSetDimLevel(BOOL chat, double level) {
    [prefs() setDouble:level forKey:chat ? @"pvx.walldim.level" : @"pvx.appwalldim.level"];
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    for (PVDimView *dim in dims.allObjects) [dim show];
    [CATransaction commit];
}

@interface PVLoopWallView : UIImageView
- (instancetype)initWithVideo:(NSURL *)url poster:(UIImage *)poster soften:(NSInteger)soften;
- (void)stopLoop;
- (void)resume;
- (void)pause;
- (AVPlayer *)wallPlayer;
- (void)armFrames;
- (UIImage *)frameNow;
- (void)follow:(PVLoopWallView *)other;
- (void)refreshVideo;
@property(nonatomic) BOOL idle;            // nobody can see it now
@end
static __weak PVLoopWallView *frontWall;   // the mod's own screen, while it is up
static void resumeWalls(void);
// Size and frame rate of the chosen video, once: a heavy file under glass is a
// likely cause of dropped frames.
static void describeVideo(NSURL *url) {
    static NSMutableSet<NSString *> *seen;
    if (!seen) seen = [NSMutableSet set];
    if (!url.path || [seen containsObject:url.path]) return;
    [seen addObject:url.path];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
        AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
        CGSize size = track.naturalSize;
        AVAssetTrack *sound = [asset tracksWithMediaType:AVMediaTypeAudio].firstObject;
        PVLog(@"video: file %dx%d fps=%.0f mbps=%.1f sec=%.2f audio=%lu vsec=%.2f asec=%.2f", (int)fabs(size.width), (int)fabs(size.height),
              track.nominalFrameRate, track.estimatedDataRate/1e6, CMTimeGetSeconds(asset.duration),
              (unsigned long)[asset tracksWithMediaType:AVMediaTypeAudio].count,
              CMTimeGetSeconds(track.timeRange.duration), sound ? CMTimeGetSeconds(sound.timeRange.duration) : 0.0);
    });
}
// Give the looper a single silent segment. AVPlayerLooper can prepare the
// next item before the last sample instead of decoding dozens of joins in
// one long composition. Audio longer than the video cannot extend the loop.
// The old video layer goes only once the new one has a picture: removed at once,
// the still picture underneath showed through for a few frames (a blink).
static void retireLayer(AVPlayerLayer *old, AVPlayerLayer *fresh, int tries) {
    if (!fresh.readyForDisplay && fresh.superlayer && tries > 0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.03*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            retireLayer(old,fresh,tries-1);
        });
        return;
    }
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    old.player = nil;
    [old removeFromSuperlayer];
    [CATransaction commit];
}
static AVPlayerItem *pictureOnly(NSURL *url) {
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:@{AVURLAssetPreferPreciseDurationAndTimingKey:@YES}];
    AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
    if (track && CMTIMERANGE_IS_VALID(track.timeRange) && CMTimeGetSeconds(track.timeRange.duration) > .1) {
        AVMutableComposition *cut = [AVMutableComposition composition];
        AVMutableCompositionTrack *picture = [cut addMutableTrackWithMediaType:AVMediaTypeVideo preferredTrackID:kCMPersistentTrackID_Invalid];
        if ([picture insertTimeRange:track.timeRange ofTrack:track atTime:kCMTimeZero error:nil]) {
            picture.preferredTransform = track.preferredTransform;
            return [AVPlayerItem playerItemWithAsset:cut];
        }
    }
    return [AVPlayerItem playerItemWithURL:url];
}
@implementation PVLoopWallView {
    AVQueuePlayer *_player;
    AVPlayerLooper *_looper;
    AVPlayerLayer *_layer;
    UIView *_dim;
    BOOL _stopped;
    CFTimeInterval _restarted, _frameAt;
    UIImage *_frame;
}
- (instancetype)initWithVideo:(NSURL *)url poster:(UIImage *)poster soften:(NSInteger)soften {
    if ((self = [super initWithFrame:CGRectZero])) {
        self.image = poster;
        self.userInteractionEnabled = NO;
        self.accessibilityElementsHidden = YES;
        self.contentMode = UIViewContentModeScaleAspectFill;
        self.clipsToBounds = YES;
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
        AVPlayerItem *item = pictureOnly(url);
        _player = [AVQueuePlayer new];
        _player.muted = YES;
        _player.preventsDisplaySleepDuringVideoPlayback = NO;
        _player.automaticallyWaitsToMinimizeStalling = NO;   // a local file
        if (@available(iOS 15.0, *))
            [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(rateChanged:) name:AVPlayerRateDidChangeNotification object:_player];
        describeVideo(url);
        _looper = [AVPlayerLooper playerLooperWithPlayer:_player templateItem:item];
        _layer = [AVPlayerLayer playerLayerWithPlayer:_player];
        _layer.videoGravity = AVLayerVideoGravityResizeAspectFill;
        [self.layer addSublayer:_layer];
        if (soften) {
            _dim = [[PVDimView alloc] initForChat:soften == 2];
            _dim.frame = self.bounds;
            [self addSubview:_dim];
        }
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(appPaused) name:UIApplicationDidEnterBackgroundNotification object:nil];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(appActive) name:UIApplicationDidBecomeActiveNotification object:nil];
        // Start only after the wall actually belongs to a window.
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    _layer.frame = self.bounds;
    [CATransaction commit];
    if (_dim && self.subviews.lastObject != _dim) [self bringSubviewToFront:_dim];
}
// A wall hidden behind the mod's sheet would only fight it for the video decoder.
- (void)setIdle:(BOOL)idle {
    if (_idle == idle) return;
    _idle = idle;
    if (idle) [self pause]; else [self resume];
}
- (BOOL)behind { return _idle || (frontWall && frontWall != self && frontWall.window && frontWall.window == self.window); }
// Zalo's own audio handling can pause the muted wallpaper.
- (void)resume {
    if (!_stopped && self.window && !self.behind && _player.rate == 0 &&
        _player.timeControlStatus == AVPlayerTimeControlStatusPaused &&
        UIApplication.sharedApplication.applicationState == UIApplicationStateActive) [_player play];
}
- (AVPlayer *)wallPlayer { return _player; }
// A new view of the film needs a few frames before it draws. Until then its page showed the
// film's first picture and then jumped to where the film was: a blink at every chat opened.
// The looper plays copies of the item in turn, so each of them gets a way to be looked at.
- (void)armFrames {
    if (_stopped || !self.window) return;
    for (AVPlayerItem *item in _looper.loopingPlayerItems) {
        BOOL has = NO;
        for (AVPlayerItemOutput *o in item.outputs) if ([o isKindOfClass:AVPlayerItemVideoOutput.class]) has = YES;
        if (!has) [item addOutput:[[AVPlayerItemVideoOutput alloc] initWithPixelBufferAttributes:@{ (id)kCVPixelBufferIOSurfacePropertiesKey : @{} }]];
    }
}
- (UIImage *)frameNow {
    CFTimeInterval now = CACurrentMediaTime();
    if (_frame && now-_frameAt < .05) return _frame;
    AVPlayerItem *item = _player.currentItem;
    AVPlayerItemVideoOutput *look = nil;
    for (AVPlayerItemOutput *o in item.outputs) if ([o isKindOfClass:AVPlayerItemVideoOutput.class]) look = (id)o;
    CVPixelBufferRef buffer = look ? [look copyPixelBufferForItemTime:item.currentTime itemTimeForDisplay:NULL] : NULL;
    if (!buffer) return _frame && now-_frameAt < .25 ? _frame : nil;
    CGSize size = CGSizeMake(CVPixelBufferGetWidth(buffer),CVPixelBufferGetHeight(buffer)), shown = item.presentationSize;
    CGImageRef raw = NULL;
    // A film that is turned when shown comes out lying on its side here: leave that one.
    if (size.width > 0 && shown.width > 0 && fabs(size.width/size.height-shown.width/shown.height) < .03) VTCreateCGImageFromCVPixelBuffer(buffer,NULL,&raw);
    CVPixelBufferRelease(buffer);
    if (!raw) return nil;
    _frame = [UIImage imageWithCGImage:raw];
    _frameAt = now;
    CGImageRelease(raw);
    return _frame;
}
- (void)refreshVideo {
    if (_stopped || !self.window) return;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    AVPlayerLayer *fresh = [AVPlayerLayer playerLayerWithPlayer:_player];
    fresh.videoGravity = AVLayerVideoGravityResizeAspectFill;
    fresh.frame = self.bounds;
    [self.layer insertSublayer:fresh above:_layer];
    retireLayer(_layer,fresh,60);
    _layer = fresh;
    [CATransaction commit];
    [self resume];
}
- (void)pause { [_player pause]; }
- (void)tellBlank {
    static int told;
    if (told < 8 && self.window && !self.behind && _player.rate > 0 && !_layer.readyForDisplay) { told++; PVLog(@"flick: wallpaper film plays but is not drawn %.0fx%.0f picture=%d",self.bounds.size.width,self.bounds.size.height,self.image != nil); }
}
// Zalo pauses players at moments of its own. Start again at once: waiting for
// the next layout left a still screen frozen.
- (void)rateChanged:(NSNotification *)note {
    NSString *reason = nil;
    if (@available(iOS 15.0, *)) reason = note.userInfo[AVPlayerRateDidChangeReasonKey];
    __weak PVLoopWallView *weak = self;
    dispatch_async(dispatch_get_main_queue(),^{ [weak restart:reason]; });
}
- (void)restart:(NSString *)reason {
    if (_stopped || !self.window || self.behind || _player.rate != 0 ||
        _player.timeControlStatus != AVPlayerTimeControlStatusPaused ||
        UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    CFTimeInterval now = CACurrentMediaTime();
    if (now - _restarted < .5) {
        __weak PVLoopWallView *weak = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.5*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ [weak resume]; });
        return;
    }
    _restarted = now;
    static int logged;
    if (logged++ < 30) PVLog(@"video: paused, restarted reason=%@", reason ?: @"-");
    [_player play];
}
- (void)follow:(PVLoopWallView *)other {
    CMTime at = other->_player.currentTime;
    if (CMTIME_IS_NUMERIC(at)) [_player seekToTime:at toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
}
- (void)appPaused { [_player pause]; }
- (void)appActive { [self resume]; }
- (void)setHidden:(BOOL)hidden {
    if (hidden != self.hidden && self.window) maybeFlipped(self,self.superview,@"on and off");
    [super setHidden:hidden];
}
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) {
        maybeFlipped(self,self.superview,@"put back");
        // Playing, and nothing drawn: the still picture shows, or black.
        __weak PVLoopWallView *weak = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(1.2*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ [weak tellBlank]; });
    }
    if (self.window) [self resume];
    else {
        [_player pause];
        if (frontWall == self) {
            frontWall = nil;
            dispatch_async(dispatch_get_main_queue(),^{ resumeWalls(); });
        }
    }
}
- (void)stopLoop {
    _stopped = YES;
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_player pause];
    [_looper disableLooping];
    _layer.player = nil;
    _looper = nil;
    _player = nil;
}
- (void)dealloc { [self stopLoop]; }
@end

static UIImageView *backdrop(UIImage *image, NSURL *videoURL, NSInteger soften) {
    if (videoURL && [NSFileManager.defaultManager fileExistsAtPath:videoURL.path]) {
        return [[PVLoopWallView alloc] initWithVideo:videoURL poster:image soften:soften];
    }
    UIImageView *view = [[UIImageView alloc] initWithFrame:CGRectZero];
    view.image = image;
    view.userInteractionEnabled = NO;
    view.accessibilityElementsHidden = YES;
    view.contentMode = UIViewContentModeScaleAspectFill;
    view.clipsToBounds = YES;
    view.autoresizingMask = UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    if (soften) {
        PVDimView *dim = [[PVDimView alloc] initForChat:soften == 2];
        dim.frame = view.bounds;
        [view addSubview:dim];
    }
    return view;
}

// Zalo stacks several full-screen pages (Tất cả / Bạn bè / OA) and relies on
// their solid backgrounds to hide one another. Once those are cleared, each
// large list carries its own copy of the wallpaper, lined up with the screen
// behind it, so a page still covers the pages underneath.
static char screenWallKey, sharedKey;
static __weak UIViewController *mainTabs;
@interface PVWallSlice : UIImageView
@property(nonatomic,strong) UIView *original;
@property(nonatomic) BOOL chatOnly;
@property(nonatomic) BOOL header;
@property(nonatomic) BOOL shaded;  // replaces a blue header: white words sit on it
@property(nonatomic) BOOL hushed;  // behind a search: blurred
@property(nonatomic) BOOL alone;   // in a window of its own (a call): fills its place, the film is the app's
- (instancetype)initWithPicture:(UIImage *)image soften:(NSInteger)soften;
- (void)align;
- (void)refreshVideo;
@end
// The navigation bar survives pushes. Select its video from the current
// controller, never from a previously visible conversation or another scene.
static NSMapTable<UIViewController *,PVLoopWallView *> *chatPlayers;
static NSHashTable<PVWallSlice *> *covers;
static void bindChatPlayer(UIViewController *chat, UIImageView *view) {
    if (!chat || ![view isKindOfClass:PVLoopWallView.class]) return;
    if (!chatPlayers) chatPlayers = NSMapTable.weakToWeakObjectsMapTable;
    if ([chatPlayers objectForKey:chat] == view) return;
    [chatPlayers setObject:(id)view forKey:chat];
    for (PVWallSlice *cover in covers.allObjects)
        if (cover.header && cover.window == view.window) [cover align];
}
@implementation PVWallSlice {
    AVPlayerLayer *_videoLayer;
    UIImageView *_picture;
    CAGradientLayer *_scrim;
}
// In the light theme Zalo's header words are white and relied on the blue.
- (void)shade {
    BOOL on = self.shaded && self.traitCollection.userInterfaceStyle != UIUserInterfaceStyleDark;
    if (!on && !_scrim) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!_scrim) {
        _scrim = [CAGradientLayer layer];
        _scrim.colors = @[ (id)[UIColor colorWithWhite:0 alpha:.38].CGColor, (id)[UIColor colorWithWhite:0 alpha:.24].CGColor,
                           (id)[UIColor colorWithWhite:0 alpha:0].CGColor ];
        _scrim.locations = @[ @0, @.75, @1 ];
        _scrim.zPosition = 1;
        [self.layer addSublayer:_scrim];
    }
    _scrim.hidden = !on;
    _scrim.frame = self.bounds;
    [CATransaction commit];
}
- (void)setShaded:(BOOL)shaded { _shaded = shaded; [self shade]; }
- (void)setHidden:(BOOL)hidden {
    if (hidden != self.hidden && self.window) maybeFlipped(self,self.superview,@"on and off");
    [super setHidden:hidden];
}
- (void)didMoveToSuperview {
    [super didMoveToSuperview];
    if (self.superview.window) maybeFlipped(self,self.superview,@"put back");
}
// Behind a search the clear picture made the words hard to read: blur it there.
- (void)setHushed:(BOOL)hushed {
    if (!hushed || _hushed) return;
    _hushed = YES;
    UIVisualEffectView *blur = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
    blur.frame = self.bounds;
    blur.autoresizingMask = UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    blur.userInteractionEnabled = NO;
    [self addSubview:blur];
}
- (void)traitCollectionDidChange:(UITraitCollection *)prev { [super traitCollectionDidChange:prev]; [self shade]; }
- (instancetype)initWithPicture:(UIImage *)image soften:(NSInteger)soften {
    if ((self = [super initWithFrame:CGRectZero])) {
        self.userInteractionEnabled = NO;
        self.accessibilityElementsHidden = YES;
        self.clipsToBounds = YES;
        self.backgroundColor = UIColor.blackColor;
        _picture = backdrop(image,nil,soften);
        _picture.autoresizingMask = UIViewAutoresizingNone;
        [self addSubview:_picture];
    }
    return self;
}
- (PVLoopWallView *)chatSource {
    for (UIResponder *r = self.nextResponder; r; r = r.nextResponder) {
        if (![r isKindOfClass:UIViewController.class]) continue;
        UIViewController *vc = (id)r;
        if ([vc isKindOfClass:UINavigationController.class]) {
            UINavigationController *nav = (id)vc;
            vc = PVXChatLeaving(nav) ?: nav.topViewController;
        }
        PVLoopWallView *source = vc ? [chatPlayers objectForKey:vc] : nil;
        if (source.window == self.window && source) return source;
    }
    return nil;
}
// Keep the poster underneath until the first video frame is available.
// Match the root layer's bounds, crop and clock in every visible slice.
// Never make a second queue or sample a moving screen through a portal.
- (void)displayVideo:(AVPlayer *)player {
    if (!player) {
        _videoLayer.player = nil;
        [_videoLayer removeFromSuperlayer];
        _videoLayer = nil;
        return;
    }
    if (!_videoLayer) {
        _videoLayer = [AVPlayerLayer playerLayerWithPlayer:player];
        _videoLayer.videoGravity = AVLayerVideoGravityResizeAspectFill;
        [_picture.layer insertSublayer:_videoLayer atIndex:0];
    }
    if (_videoLayer.player != player) _videoLayer.player = player;
    if (!CGRectEqualToRect(_videoLayer.frame,_picture.bounds)) {
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        _videoLayer.frame = _picture.bounds;
        [CATransaction commit];
    }
}
- (void)align {
    CGRect full = self.bounds;
    UIView *live = nil;
    if (_alone && self.window) {
        // The app's film plays in the window underneath; one film can be drawn in both.
        UIView *main = frontWall.window ? frontWall : objc_getAssociatedObject(mainTabs,&sharedKey);
        if ([main isKindOfClass:PVLoopWallView.class] && main.window) { live = main; [(PVLoopWallView *)main resume]; }
    } else if (self.window) {
        UIView *screen = _header ? [self chatSource] : nil;
        for (UIView *v = self.superview; v && !screen && !_chatOnly; v = v.superview)
            for (UIView *sub in v.subviews)
                if (objc_getAssociatedObject(sub,&screenWallKey)) { screen = sub; break; }
        if (!screen && !_chatOnly) {
            UIView *main = objc_getAssociatedObject(mainTabs,&sharedKey);
            if (main.window == self.window) screen = main;
        }
        // A source that stays paused (a chat's wall after a slow swipe back, a wall
        // marked as behind) froze the strip from the search bar up into a still
        // picture. Fall back to the main wall, which plays on the list screens.
        if ([screen isKindOfClass:PVLoopWallView.class] && screen.window == self.window && !_chatOnly) {
            PVLoopWallView *candidate = (id)screen;
            [candidate resume];
            UIView *main = objc_getAssociatedObject(mainTabs,&sharedKey);
            if (candidate.wallPlayer.rate == 0 && main != candidate && [main isKindOfClass:PVLoopWallView.class] &&
                main.window == self.window) {
                [(PVLoopWallView *)main resume];
                if ([(PVLoopWallView *)main wallPlayer].rate > 0) screen = main;
            }
        }
        if ([screen isKindOfClass:PVLoopWallView.class] && screen.window == self.window) live = screen;
        [(PVLoopWallView *)live resume];
        UIView *reference = screen ?: self.window;
        CGRect r = [self convertRect:reference.bounds fromView:reference];
        if (live && !CGRectIsEmpty(r) && !CGRectIsInfinite(r)) {
            // Use both axes. Resizing the movie to the dimensions of a
            // narrower child would put the fan in two different positions.
            full = r;
            // A page that slides off already counts as being beside the screen, which
            // moved the picture out of its own page: the chat went black on the way back.
            if (self.bounds.size.width >= r.size.width*.95) full.origin.x = 0;
        } else {
            CGFloat y = MIN(0,r.origin.y);
            full.origin.y = y;
            full.size.height = MAX(CGRectGetMaxY(r),CGRectGetMaxY(self.bounds))-y;
        }
    }
    if (!CGRectEqualToRect(_picture.frame,full)) {
        [UIView performWithoutAnimation:^{ self->_picture.frame = full; }];
    }
    AVPlayer *player = (!self.hidden && self.window) ? [(PVLoopWallView *)live wallPlayer] : nil;
    if (player && !_videoLayer) {
        UIImage *now = [(PVLoopWallView *)live frameNow];
        if (now) _picture.image = now;
    }
    if (player || _videoLayer) [self displayVideo:player];
}
// A video layer that was off screen during pushes and pops can keep showing its
// last frame after it comes back (in and out of chats many times: the picture
// froze). A fresh layer on the same player starts drawing again; the poster
// underneath covers the one frame in between.
- (void)refreshVideo {
    AVPlayer *player = _videoLayer.player;
    if (!player || !self.window || self.hidden) return;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    AVPlayerLayer *fresh = [AVPlayerLayer playerLayerWithPlayer:player];
    fresh.videoGravity = AVLayerVideoGravityResizeAspectFill;
    fresh.frame = _picture.bounds;
    [_picture.layer insertSublayer:fresh above:_videoLayer];
    retireLayer(_videoLayer,fresh,60);
    _videoLayer = fresh;
    [CATransaction commit];
}
- (void)layoutSubviews { [super layoutSubviews]; [self align]; [self shade]; }
- (void)didMoveToWindow { [super didMoveToWindow]; [self align]; }
@end
// Once a second, look again at every visible slice. Nothing lays the header out
// after a cancelled or slow interactive swipe back, so a slice could keep
// showing a player that stopped (a still picture from the search bar up).
static __weak PVLoopWallView *callFilm;    // the call page's own one
static void watchCallFilm(void) {
    PVLoopWallView *film = callFilm;
    if (!film) return;
    BOOL seen = film.window != nil;
    for (UIView *v = film; v && seen; v = v.superview) seen = !v.hidden && v.alpha > .02;
    CGRect r = seen ? [film convertRect:film.bounds toView:nil] : CGRectZero;
    film.idle = r.size.width < 200;        // also while the call is only a small badge
    [film resume];
}
static void armFilms(void);
static void watchCovers(void) {
    static NSTimer *timer;
    if (timer) return;
    timer = [NSTimer timerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *t){
        if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
        for (PVWallSlice *cover in covers.allObjects)
            if (cover.window && !cover.hidden) [cover align];
        armFilms();
        watchCallFilm();
    }];
    timer.tolerance = 0.3;
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
}
// While pages change places a copy of the wallpaper moves with its page. Set right only
// once a second, it stood beside the real one until then. Follow it on every frame for
// as long as such a move takes.
@interface PVFollower : NSObject
@end
static CADisplayLink *followLink;
static CFTimeInterval followUntil;
@implementation PVFollower
- (void)tick {
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    for (PVWallSlice *cover in covers.allObjects) if (cover.window && !cover.hidden) [cover align];
    [CATransaction commit];
    if (CACurrentMediaTime() > followUntil) { [followLink invalidate]; followLink = nil; }
}
@end
void PVXFollowCovers(void) {
    if (!covers.count) return;
    followUntil = CACurrentMediaTime() + .8;
    for (PVWallSlice *cover in covers.allObjects) if (cover.window && !cover.hidden) [cover align];
    if (followLink) return;
    followLink = [CADisplayLink displayLinkWithTarget:[PVFollower new] selector:@selector(tick)];
    [followLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
static void coverList(UIScrollView *sv);
static void coverStacked(UIViewController *vc);
static void adoptStacked(UIViewController *vc, UIView *root, BOOL glass, UITabBar *bar);
// One wallpaper for the whole tab bar controller, so the area under the top
// bar and the tab bar shows it too. Tab screens themselves stay see-through.
static NSHashTable<UIViewController *> *hosts;
static void collectLists(UIView *v, CGSize screen, int depth, NSMutableArray<UIView *> *out) {
    if (v.hidden || v.alpha < .01 || depth > 12 ||
        [v isKindOfClass:UITableViewCell.class] || [v isKindOfClass:UICollectionViewCell.class]) return;
    if (isList(v) && v.bounds.size.width >= screen.width*.78 && v.bounds.size.height >= screen.height*.38) [out addObject:v];
    for (UIView *sub in v.subviews) collectLists(sub,screen,depth+1,out);
}
// Large lists lying on top of each other (not one inside the other).
static NSArray<UIView *> *findStacked(UIViewController *vc);
static NSArray<UIView *> *stackedLists(UIViewController *vc) {
    static __weak UIViewController *of; static NSPointerArray *kept; static CFTimeInterval at;
    CFTimeInterval now = CACurrentMediaTime();
    if (of == vc && now-at < (kept.count ? .3 : .06)) { NSArray *all = kept.allObjects; if (all.count == kept.count) return all; }
    NSArray<UIView *> *found = findStacked(vc);
    of = vc; at = now; kept = NSPointerArray.weakObjectsPointerArray;
    for (UIView *v in found) [kept addPointer:(__bridge void *)v];
    return found;
}
static NSArray<UIView *> *findStacked(UIViewController *vc) {
    UIViewController *page = vc;
    if (tabPage(vc)) {
        page = vc.tabBarController.selectedViewController ?: vc;
        if ([page isKindOfClass:UINavigationController.class])
            page = ((UINavigationController *)page).viewControllers.firstObject ?: page;
    }
    UIView *root = page.viewIfLoaded;
    if (!root.window) return @[];
    NSMutableArray<UIView *> *lists = [NSMutableArray array];
    collectLists(root,root.window.bounds.size,0,lists);
    NSMutableOrderedSet<UIView *> *found = [NSMutableOrderedSet orderedSet];
    for (NSUInteger i = 0; i < lists.count; i++)
        for (NSUInteger j = i+1; j < lists.count; j++) {
            UIView *a = lists[i], *b = lists[j];
            if ([a isDescendantOfView:b] || [b isDescendantOfView:a]) continue;
            CGRect ra = [a convertRect:a.bounds toView:nil], rb = [b convertRect:b.bounds toView:nil];
            CGRect both = CGRectIntersection(ra,rb);
            if (CGRectIsNull(both)) continue;
            if (both.size.width*both.size.height > .6*MIN(ra.size.width*ra.size.height,rb.size.width*rb.size.height)) {
                [found addObject:a]; [found addObject:b];
            }
        }
    return found.array;
}
static UIImageView *sharedWall(UIViewController *host) {
    return host ? objc_getAssociatedObject(host,&sharedKey) : nil;
}
static UIImageView *ensureSharedWall(UIViewController *host, UIImage *image, BOOL video) {
    if (!host.isViewLoaded) return nil;
    if ([host isKindOfClass:UITabBarController.class]) mainTabs = host;
    UIImageView *wall = sharedWall(host);
    if (!wall) {
        wall = backdrop(image,video ? PVXAppWallVideoURL() : nil,1);
        objc_setAssociatedObject(wall,&screenWallKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(host,&sharedKey,wall,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!hosts) hosts = NSHashTable.weakObjectsHashTable;
        [hosts addObject:host];
    }
    UIView *root = host.view;
    if (wall.superview != root) [root insertSubview:wall atIndex:0]; else lowest(wall,root);
    if (!CGRectEqualToRect(wall.frame,root.bounds)) wall.frame = root.bounds;
    if ([wall isKindOfClass:PVLoopWallView.class]) {
        PVLoopWallView *video = (id)wall;
        if ([host isKindOfClass:UINavigationController.class] && host.presentingViewController && video != frontWall) {
            UIImageView *main = sharedWall(mainTabs);
            if ([main isKindOfClass:PVLoopWallView.class] && main != wall) [video follow:(id)main];
            frontWall = video;
            for (UIViewController *other in hosts) {
                UIImageView *behind = sharedWall(other);
                if (behind != wall && [behind isKindOfClass:PVLoopWallView.class]) [(PVLoopWallView *)behind pause];
            }
        }
        [video resume];
    }
    return wall;
}
static UIImage *wallImage(NSURL *url) {
    UIImage *image = [UIImage imageWithContentsOfFile:url.path];
    // Decode now rather than in the first frame that shows it.
    if (@available(iOS 15.0, *)) return [image imageByPreparingForDisplay] ?: image;
    return image;
}

@interface PVSurfaceState : NSObject
@property(nonatomic,weak) UIView *root;
@property(nonatomic,weak) UIScrollView *list;
@property(nonatomic,weak) UITabBar *bar;
@property(nonatomic,strong) CAGradientLayer *clip;
@property(nonatomic) CGFloat addedBottom, appliedBottom, baselineBottom;
@property(nonatomic) CFTimeInterval nextPass, nextDeep, nextShell, nextDeepShell;
@property(nonatomic) CGSize priorSize, shellSize;
@property(nonatomic) NSUInteger shellCount;
@property(nonatomic) CGPoint priorOffset;
@property(nonatomic) BOOL coalesced, deep;
@property(nonatomic) NSUInteger passCount;
- (void)fitTabBar;
- (void)detachList;
@property(nonatomic,strong) UIImageView *wall;
@property(nonatomic,strong) UIImage *sample;
@property(nonatomic,strong) UIView *previous;
@property(nonatomic,strong) PVPane *search;
@property(nonatomic,weak) UIView *searchBar, *searchWords;   // the header row that has the glass, and its prompt
@property(nonatomic) CFTimeInterval wordsSeen, signsSeen;
@property(nonatomic,strong) NSArray<PVPane *> *discs;   // one round glass per header button
@property(nonatomic,strong) NSMapTable<UIView *,UIColor *> *colors, *layerColors, *tints;
@property(nonatomic,strong) NSMapTable<CALayer *,id> *sublayerColors;
@property(nonatomic,strong) NSHashTable<UIView *> *hiddenBgs, *nonOpaque;
@property(nonatomic,strong) NSMapTable<UIView *,UIBackgroundConfiguration *> *configs;
@property(nonatomic,strong) NSHashTable<PVPane *> *rows;
@property(nonatomic) BOOL glassEnabled, updating, ready, waiting;
@end
static BOOL neutralFor(UIColor *color, UITraitCollection *traits) {
    if (!color) return NO;
    UIColor *c = traits ? [color resolvedColorWithTraitCollection:traits] : color;
    CGFloat r=0,g=0,b=0,a=0,w=0;
    if ([c getRed:&r green:&g blue:&b alpha:&a]) {
        return a>.45 && MAX(r,MAX(g,b))-MIN(r,MIN(g,b))<.08;
    }
    if ([c getWhite:&w alpha:&a]) {
        return a>.45;
    }
    return NO;
}
static BOOL neutral(UIColor *color) { return neutralFor(color, nil); }
static BOOL feedList(UIScrollView *sv) {
    static Class feed; static dispatch_once_t once;
    dispatch_once(&once,^{ feed = NSClassFromString(@"_TtC12ZSOCCommonUI32ZSOCTimelineCustomCollectionView"); });
    return feed && [sv isKindOfClass:feed];
}
@implementation PVSurfaceState { CGFloat _clipTop; }
- (instancetype)init {
    if ((self = [super init])) {
        _colors = NSMapTable.weakToStrongObjectsMapTable;
        _layerColors = NSMapTable.weakToStrongObjectsMapTable;
        _tints = NSMapTable.weakToStrongObjectsMapTable;
        _sublayerColors = NSMapTable.weakToStrongObjectsMapTable;
        _hiddenBgs = NSHashTable.weakObjectsHashTable;
        _nonOpaque = NSHashTable.weakObjectsHashTable;
        _configs = NSMapTable.weakToStrongObjectsMapTable;
        _rows = NSHashTable.weakObjectsHashTable;
    }
    return self;
}
- (void)clearPanel:(UIView *)view {
    if (!view || [view isKindOfClass:UIControl.class] || [view isKindOfClass:UIImageView.class] ||
        [view isKindOfClass:UILabel.class] || [view isKindOfClass:UIVisualEffectView.class]) return;
    UIColor *color = view.backgroundColor;
    if (neutralFor(color, view.traitCollection)) {
        if (![_colors objectForKey:view]) [_colors setObject:color forKey:view];
        view.backgroundColor = UIColor.clearColor;
        if (view.opaque) { [_nonOpaque addObject:view]; view.opaque = NO; }
    }
    CGColorRef backing = view.layer.backgroundColor;
    if (backing && CGColorGetAlpha(backing) > .45) {
        UIColor *fill = [UIColor colorWithCGColor:backing];
        if (neutralFor(fill, view.traitCollection)) {
            if (![_layerColors objectForKey:view]) [_layerColors setObject:fill forKey:view];
            view.layer.backgroundColor = nil;
        }
    }
    for (CALayer *sl in view.layer.sublayers) {
        if ([sl isKindOfClass:CATextLayer.class] || [sl.delegate isKindOfClass:UIView.class] || sl.hidden) continue;
        if (sl.backgroundColor && CGColorGetAlpha(sl.backgroundColor) > .45) {
            UIColor *sf = [UIColor colorWithCGColor:sl.backgroundColor];
            if (neutralFor(sf, view.traitCollection)) {
                if (![_sublayerColors objectForKey:sl]) [_sublayerColors setObject:sf forKey:sl];
                sl.backgroundColor = nil;
            }
        }
        if ([sl isKindOfClass:CAShapeLayer.class]) {
            CAShapeLayer *sh = (CAShapeLayer *)sl;
            if (sh.fillColor && CGColorGetAlpha(sh.fillColor) > .45) {
                UIColor *sf = [UIColor colorWithCGColor:sh.fillColor];
                if (neutralFor(sf, view.traitCollection)) sh.fillColor = nil;
            }
        }
    }
}
// Respect UIKit's own adjusted inset. Only supply the missing space and
// never replace the host's mask or resize its Auto Layout constraints.
- (void)fitTabBar {
    UIScrollView *list = self.list;
    UITabBar *bar = self.bar;
    if (!list) return;
    CGFloat overlap = 0;
    if (bar && bar.window && list.window == bar.window && !bar.hidden && bar.alpha > .05) {
        CGRect barRect = [bar convertRect:bar.bounds toView:list];
        if (CGRectIntersectsRect(barRect,list.bounds)) {
            CGFloat height = CGRectGetMaxY(list.bounds)-CGRectGetMinY(barRect);
            if (height > 0 && height < MIN(180,list.bounds.size.height*.45)) overlap = ceil(height)+3;
        }
    }
    UIEdgeInsets inset = list.contentInset;
    // Separate the app's inset from our contribution. UIKit may add or
    // remove a banner/keyboard while the bar is already accounted for.
    if (_addedBottom == 0) _baselineBottom = inset.bottom;
    else if (fabs(inset.bottom-_appliedBottom) > .5) {
        CGFloat delta = inset.bottom-_appliedBottom;
        _baselineBottom = inset.bottom < _addedBottom ? inset.bottom : _baselineBottom+delta;
    }
    CGFloat system = list.adjustedContentInset.bottom-inset.bottom;
    _addedBottom = MAX(0,overlap-system-_baselineBottom);
    _appliedBottom = _baselineBottom+_addedBottom;
    if (fabs(inset.bottom-_appliedBottom) > .5) {
        inset.bottom = _appliedBottom;
        list.contentInset = inset;
    }
    if (feedList(list)) {                                              // has edges of its own
        if (_clip && list.layer.mask == _clip) list.layer.mask = nil;
        return;
    }
    if (list.layer.mask && list.layer.mask != _clip) return;
    if (!overlap) {
        if (_clip && list.layer.mask == _clip) list.layer.mask = nil;
        return;
    }
    if (!_clip) {
        _clip = [CAGradientLayer layer];
        _clipTop = -1;
    }
    // The last row melts away over the bar's upper edge. Cut straight, it looked torn off.
    CGRect frame = list.bounds;
    frame.size.height = MAX(1,frame.size.height-overlap+14);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!CGRectEqualToRect(_clip.frame,frame)) {
        _clip.frame = frame;
        _clip.locations = @[ @0, @(MIN(.4,16/frame.size.height)), @(MAX(.4,1-34/frame.size.height)), @1 ];
    }
    // The same under the header, but only for rows that have gone up past it.
    CGFloat past = list.bounds.origin.y+list.adjustedContentInset.top, top = 1-MIN(1,MAX(0,past/16));
    if (fabs(top-_clipTop) > .01) {
        _clipTop = top;
        id full = (id)UIColor.blackColor.CGColor;
        _clip.colors = @[ (id)[UIColor colorWithWhite:0 alpha:top].CGColor, full, full, (id)[UIColor colorWithWhite:0 alpha:0].CGColor ];
    }
    if (list.layer.mask != _clip) list.layer.mask = _clip;
    [CATransaction commit];
}
- (void)detachList {
    if (_clip && _list.layer.mask == _clip) _list.layer.mask = nil;
    _clip = nil;
    UIEdgeInsets inset = _list.contentInset;
    if (_addedBottom > 0 && fabs(inset.bottom-_appliedBottom)<.5) {
        inset.bottom = MAX(0,_baselineBottom);
        _list.contentInset = inset;
    }
    _addedBottom = 0;
    if (_list && objc_getAssociatedObject(_list,&listKey) == self) objc_setAssociatedObject(_list,&listKey,nil,OBJC_ASSOCIATION_ASSIGN);
}
- (void)reset {
    _updating = YES;
    [self detachList];
    if (_wall && isList(_root) && [(id)_root backgroundView] == _wall) [(id)_root setBackgroundView:_previous];
    if ([_wall isKindOfClass:PVLoopWallView.class]) [(PVLoopWallView *)_wall stopLoop];
    [_wall removeFromSuperview]; [_search removeFromSuperview];
    for (PVPane *disc in _discs) [disc removeFromSuperview];
    for (PVPane *p in _rows.allObjects) {
        if (p.superview) objc_setAssociatedObject(p.superview,&rowKey,nil,OBJC_ASSOCIATION_ASSIGN);
        [p removeFromSuperview];
    }
    for (UIView *v in _configs.keyEnumerator.allObjects) {
        UIBackgroundConfiguration *cfg = [(id)v backgroundConfiguration];
        if ([cfg.backgroundColor isEqual:UIColor.clearColor] && !cfg.customView && !cfg.image)
            [(id)v setBackgroundConfiguration:[_configs objectForKey:v]];
    }
    for (UIView *v in _layerColors.keyEnumerator.allObjects)
        if (!v.layer.backgroundColor) v.layer.backgroundColor = [_layerColors objectForKey:v].CGColor;
    for (UIView *v in _colors.keyEnumerator.allObjects)
        if ([v.backgroundColor isEqual:UIColor.clearColor]) v.backgroundColor = [_colors objectForKey:v];
    for (CALayer *sl in _sublayerColors.keyEnumerator.allObjects)
        if (!sl.backgroundColor) sl.backgroundColor = ((UIColor *)[_sublayerColors objectForKey:sl]).CGColor;
    for (UIView *v in _hiddenBgs.allObjects) v.hidden = NO;
    for (UIView *v in _nonOpaque.allObjects) v.opaque = YES;
    for (UIView *v in _tints.keyEnumerator.allObjects)
        v.tintColor = [_tints objectForKey:v];
}
@end

static BOOL plainEmptyView(UIView *v) {
    return v && [v isMemberOfClass:UIView.class] && !v.subviews.count && !v.layer.contents;
}
static void applyChat(UIViewController *chat);
static void refreshHeader(UIViewController *vc);
void PVXApplyChatWallpaper(UIViewController *chat) { unanimated(^{ applyChat(chat); }); }
static void applyChat(UIViewController *chat) {
    if (!chat.isViewLoaded) return;
    if (!chats) chats = NSHashTable.weakObjectsHashTable;
    [chats addObject:chat];
    refreshHeader(chat);
    BOOL own = ownChatWall();
    if (!own && ![prefs() boolForKey:@"pvx.appwall"]) return;
    if (own && !chatImage) chatImage = wallImage(PVXWallURL());
    if (!own && !appImage) appImage = wallImage(PVXAppWallURL());
    UIImage *picture = own ? chatImage : appImage;
    NSURL *videoURL = own ? PVXWallVideoURL() : PVXAppWallVideoURL();
    BOOL hasVideo = [NSFileManager.defaultManager fileExistsAtPath:videoURL.path];
    if (!picture && !hasVideo) return;
    UITableView *table = [chat isKindOfClass:UITableViewController.class] ? ((UITableViewController *)chat).tableView : nil;
    if (!table && [chat respondsToSelector:@selector(tableView)]) {
        id candidate = [(UITableViewController *)chat tableView];
        if ([candidate isKindOfClass:UITableView.class]) table = candidate;
    }
    if (!table) for (UIView *v in chat.view.subviews) if ([v isKindOfClass:UITableView.class]) { table = (id)v; break; }
    if (!table) return;
    PVSurfaceState *old = objc_getAssociatedObject(chat,&chatKey);
    if (table.backgroundView && table.backgroundView != old.wall && !plainEmptyView(table.backgroundView)) return;
    if (old && old.root == table && table.backgroundView == old.wall) return;
    [old reset];
    PVSurfaceState *state = [PVSurfaceState new];
    state.root = table; state.previous = table.backgroundView;
    NSInteger dim = own ? 2 : 1;
    if (!own && ensureSharedWall(chat.tabBarController,picture,hasVideo))
        state.wall = [[PVWallSlice alloc] initWithPicture:picture soften:dim];
    else state.wall = backdrop(picture,hasVideo ? videoURL : nil,dim);
    objc_setAssociatedObject(chat,&chatKey,state,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [state clearPanel:table];
    table.backgroundView = state.wall;
    bindChatPlayer(chat,state.wall);
}

// Only the large, vertical, primary list. Never walk into an avatar carousel,
// a search result overlay or the contents of a row to clear its background.
static UIScrollView *mainList(UIView *v, CGSize size, int depth) {
    if (v.hidden || depth > 6 || v.bounds.size.width < size.width*.78 || v.bounds.size.height < size.height*.38) return nil;
    if (isList(v)) return (id)v;
    if ([v isKindOfClass:UIScrollView.class] || [NSStringFromClass(v.class) containsString:@"WebView"]) return nil;
    if ([v isKindOfClass:UIControl.class] || [v isKindOfClass:UIImageView.class] ||
        [v isKindOfClass:UIVisualEffectView.class] || [v isKindOfClass:UILabel.class]) return nil;
    for (UIView *sub in v.subviews) {
        UIScrollView *found = mainList(sub,size,depth+1);
        if (found) return found;
    }
    return nil;
}

// Only neutral, full-width structural containers are cleared. Never walk
// through badges, artwork, avatar views, switches or a nested scrolling feed.
static BOOL listOverlay(UIView *v);
static void clearShells(PVSurfaceState *s, UIView *host, CGFloat width, int depth) {
    if (!host || width < 100 || depth > 6) return;
    for (UIView *v in host.subviews) {
        if (v.hidden || v.bounds.size.width < width*.78 || v.bounds.size.height < 36 ||
            v.layer.contents ||
            (v.layer.cornerRadius > 0 && v.layer.shadowOpacity > 0) ||
            [v isKindOfClass:PVPane.class] ||
            [v isKindOfClass:UIImageView.class] || [v isKindOfClass:UILabel.class] ||
            [v isKindOfClass:UIControl.class] || [v isKindOfClass:UIVisualEffectView.class] ||
            [v isKindOfClass:UIScrollView.class] || [v isKindOfClass:UINavigationBar.class] ||
            [v isKindOfClass:UITabBar.class] || [v isKindOfClass:UIToolbar.class] || listOverlay(v)) continue;
        [s clearPanel:v];
        clearShells(s,v,width,depth+1);
    }
}
// Tab roots and profile screens build their sections from nested containers,
// cells and inner scroll views. Clear every wide neutral backing, whatever its
// class, but never controls, artwork, text or transient panels.
// A view laid over a list to hide it, such as the settings search that shows
// its hint over the settings rows. Cleared, the rows showed through it and the
// hint and its big magnifier floated over them. It keeps its own colour.
static BOOL listOverlay(UIView *v) {
    UIView *parent = v.superview;
    if (!parent || isList(v) || [v isKindOfClass:UITableViewCell.class] || [v isKindOfClass:UICollectionViewCell.class] ||
        [v isKindOfClass:UITableViewHeaderFooterView.class] || [v isKindOfClass:UICollectionReusableView.class]) return NO;
    NSString *low = NSStringFromClass(v.class).lowercaseString;
    // The big search page is made of views called "…Result…View" that cover nothing. The
    // word alone kept every heading and row in them solid.
    if ([low containsString:@"globalsearch"]) return NO;
    if ([low containsString:@"search"] && ([low containsString:@"result"] || [low containsString:@"empty"] ||
        [low containsString:@"overlay"] || [low containsString:@"dim"])) return YES;
    CGRect mine = v.frame;
    if (mine.size.width < 200 || mine.size.height < 200) return NO;
    // Inside a list, a large view that is not one of its rows, headers or background.
    if (isList(parent) && v != [(id)parent backgroundView]) {
        CGRect seen = (CGRect){parent.bounds.origin, parent.bounds.size};
        CGRect both = CGRectIntersection(mine, seen);
        return !CGRectIsNull(both) && both.size.width*both.size.height > .6*seen.size.width*seen.size.height;
    }
    // Next to a list and above it.
    NSUInteger index = [parent.subviews indexOfObjectIdenticalTo:v];
    for (NSUInteger i = 0; i < index; i++) {
        UIView *below = parent.subviews[i];
        if (below.hidden || !isList(below)) continue;
        CGRect both = CGRectIntersection(mine, below.frame);
        if (!CGRectIsNull(both) && both.size.width*both.size.height > .6*below.frame.size.width*below.frame.size.height) return YES;
    }
    return NO;
}
static void deepClear(PVSurfaceState *s, UIView *host, CGFloat width, int depth) {
    if (!host || width < 250 || depth > 14) return;
    for (UIView *v in host.subviews) {
        if (v.hidden || v == s.wall || [v isKindOfClass:PVWallSlice.class] || [v isKindOfClass:PVPane.class] || [v isKindOfClass:UIControl.class] ||
            [v isKindOfClass:UILabel.class] || [v isKindOfClass:UIImageView.class] ||
            [v isKindOfClass:UIVisualEffectView.class] || [v isKindOfClass:UINavigationBar.class] ||
            [v isKindOfClass:UITabBar.class] || [v isKindOfClass:UITextView.class]) continue;
        NSString *low = NSStringFromClass(v.class).lowercaseString;
        if ([low containsString:@"popup"] || [low containsString:@"popover"] || [low containsString:@"sheet"] ||
            [low containsString:@"toast"] || popupName(low) || [low containsString:@"alert"]) continue;
        if (listOverlay(v)) continue;
        if (v.bounds.size.width >= width*.78 && v.bounds.size.height >= 4) [s clearPanel:v];
        deepClear(s,v,width,depth+1);
    }
}
static void tile(PVSurfaceState *state, UIView *content, BOOL show) {
    if (!content) return;
    PVPane *panel = objc_getAssociatedObject(content,&rowKey);
    CGFloat h = content.bounds.size.height;
    if (!show || !state.glassEnabled || h < 35 || content.bounds.size.width < 120) {
        if (panel && !panel.hidden) panel.hidden = YES;
        return;
    }
    if (!panel) {
        panel = [PVPane new];
        // iOS 26: the system's own Liquid Glass, made once per row and kept with
        // it (it moves with the reused cell, so it is never added again).
        [panel useGlass];
        objc_setAssociatedObject(content,&rowKey,panel,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (![state.rows containsObject:panel]) [state.rows addObject:panel];
    if (panel.hidden) panel.hidden = NO;
    CGFloat margin = MIN(7,MAX(0,(content.bounds.size.width-150)*.04));
    place(panel,content,CGRectInset(content.bounds,margin,2.5),MIN(22,(h-5)/2));
    [panel sample:state.sample inWall:state.wall];
}
// Only a pane as wide as the row takes the row's place: a small one inside an avatar,
// a badge or a button left the whole row without glass.
static BOOL containsOtherPane(UIView *host, int depth, CGFloat width) {
    if (depth > 2) return NO;
    for (UIView *v in host.subviews) {
        if (v.hidden || v.tag == 0x505655 || [v isKindOfClass:UIImageView.class] || [v isKindOfClass:UILabel.class] || [v isKindOfClass:UIControl.class]) continue;
        if ([v isKindOfClass:PVPane.class] && v == objc_getAssociatedObject(host,&rowKey) && !depth) continue;
        if (v.bounds.size.width < width*.5) continue;
        if ([v isKindOfClass:UIVisualEffectView.class] || [v isKindOfClass:UIScrollView.class]) return YES;
        if (containsOtherPane(v,depth+1,width)) return YES;
    }
    return NO;
}
static void decorateHeader(PVSurfaceState *state, UIView *header) {
    if (!header || header.hidden || [header isKindOfClass:UIImageView.class] ||
        [header isKindOfClass:UILabel.class] || [header isKindOfClass:UIControl.class] ||
        [header isKindOfClass:UIScrollView.class] || [header isKindOfClass:UIVisualEffectView.class]) return;
    if (header.layer.cornerRadius > 0 || header.layer.contents || header.layer.shadowOpacity > 0) return;
    [state clearPanel:header];
    UIView *content = [header isKindOfClass:UITableViewHeaderFooterView.class] ?
        ((UITableViewHeaderFooterView *)header).contentView : header;
    [state clearPanel:content];
    clearShells(state,content,content.bounds.size.width,0);
    BOOL profile = content.bounds.size.height >= 100 && content.bounds.size.height <= 285 &&
        [state.list isKindOfClass:UITableView.class] && ((UITableView *)state.list).tableHeaderView == header;
    if (profile && ![state.search isDescendantOfView:header] && !containsOtherPane(content,0,content.bounds.size.width)) tile(state,content,YES);
}
// The hairlines between rows, once every row has a rim of its own. Faded rather than
// hidden, because Zalo keeps switching "hidden" itself.
static NSHashTable *hairlines;
static void hideLine(id line) {
    if ([line isKindOfClass:UIView.class]) { if (((UIView *)line).alpha == 0) return; ((UIView *)line).alpha = 0; }
    else { if (((CALayer *)line).opacity == 0) return; ((CALayer *)line).opacity = 0; }
    if (!hairlines) hairlines = [NSHashTable hashTableWithOptions:NSPointerFunctionsWeakMemory|NSPointerFunctionsObjectPointerPersonality];
    [hairlines addObject:line];
}
static void showLines(void) {
    for (id line in hairlines.allObjects)
        if ([line isKindOfClass:UIView.class]) ((UIView *)line).alpha = 1; else ((CALayer *)line).opacity = 1;
    [hairlines removeAllObjects];
}
static void rowLines(UIView *host, CGFloat width, int depth) {
    for (CALayer *layer in host.layer.sublayers) {
        if ([layer.delegate isKindOfClass:UIView.class] || [layer isKindOfClass:CATextLayer.class]) continue;
        if (layer.bounds.size.height > 0 && layer.bounds.size.height <= 1.1 && layer.bounds.size.width >= width*.4) hideLine(layer);
    }
    for (UIView *v in host.subviews) {
        CGSize size = v.bounds.size;
        if ([v isKindOfClass:PVPane.class] || [v isKindOfClass:UILabel.class] || [v isKindOfClass:UIControl.class] || size.width < width*.4) continue;
        if (size.height > 0 && size.height <= 1.1) hideLine(v);
        else if (depth > 0 && size.height > 20 && ![v isKindOfClass:UIImageView.class]) rowLines(v,width,depth-1);
    }
}
static void hideLineIn(UIView *bar) { rowLines(bar,bar.bounds.size.width,1); }
static void refused(UIView *cell, int why) {
    static NSMutableSet *told;
    if (!told) told = [NSMutableSet set];
    NSString *name = NSStringFromClass(cell.class), *key = [name stringByAppendingFormat:@"%d",why];
    if (told.count >= 14 || [told containsObject:key]) return;
    [told addObject:key];
    PVLog(@"ui: cover row=%@ why=%d", name, why);
}
static void decorateRow(PVSurfaceState *state, UIView *cell) {
    UIView *content = contentOf(cell);
    if (objc_getAssociatedObject(content,&postKey)) { tile(state,content,NO); return; }
    CGFloat w = content.bounds.size.width, h = content.bounds.size.height;
    BOOL full = cell.bounds.size.width >= state.list.bounds.size.width*.65 || w >= state.list.bounds.size.width*.7;
    if (!full || h < 40 || h > 135 || content.layer.cornerRadius > 0) {
        if (full && h >= 40 && h <= 135) refused(cell,4);
        tile(state,content,NO); return;
    }
    // A row that shows nothing of its own when chosen keeps its glass.
    BOOL selected = ([(id)cell isSelected] || [(id)cell isHighlighted]) &&
        !([cell isKindOfClass:UITableViewCell.class] && ((UITableViewCell *)cell).selectionStyle == UITableViewCellSelectionStyleNone);
    PVPane *existing = objc_getAssociatedObject(content,&rowKey);
    CGFloat fastMargin = MIN(7,MAX(0,(w-150)*.04));
    if (existing && !existing.hidden && existing.superview == content &&
        CGRectEqualToRect(existing.frame,CGRectInset(content.bounds,fastMargin,2.5))) {
        if (selected) { tile(state,content,NO); }
        else if (state.deep) {
            [state clearPanel:cell]; [state clearPanel:content];
            clearShells(state,content,w,0);
            if (existing.layer.zPosition >= 0) lowest(existing,content);
            rowLines(cell,w,2);
        }
        return;
    }
    if (selected) { refused(cell,5); tile(state,content,NO); return; }
    UIBackgroundConfiguration *config = [(id)cell backgroundConfiguration];
    if (config.customView || config.image || containsOtherPane(content,0,w)) {
        refused(cell,config.customView ? 1 : config.image ? 2 : 3);
        tile(state,content,NO); return;
    }
    if (config && !config.customView && !config.image &&
        (!config.backgroundColor || neutral(config.backgroundColor))) {
        if (![state.configs objectForKey:cell]) [state.configs setObject:[config copy] forKey:cell];
        UIBackgroundConfiguration *copy = [config copy];
        copy.backgroundColor = UIColor.clearColor;
        copy.visualEffect = nil;   // iOS 26 gives plain rows one of its own
        [(id)cell setBackgroundConfiguration:copy];
    }
    [state clearPanel:cell];
    [state clearPanel:content];
    UIView *bg = [(id)cell backgroundView];
    if (bg && ![bg isKindOfClass:UIImageView.class] && ![bg isKindOfClass:UIVisualEffectView.class]) {
        [state clearPanel:bg]; clearShells(state,bg,w,0);
    }
    // Hide Zalo's private neutral *Background* subviews (ZaloLiquidGlass technique).
    for (UIView *sub in cell.subviews) {
        if (sub == content || sub.hidden || [sub isKindOfClass:PVPane.class]) continue;
        if ([NSStringFromClass(sub.class) containsString:@"Background"] &&
            sub.bounds.size.width >= w*.78 && sub.bounds.size.height >= h*.7) {
            [state.hiddenBgs addObject:sub];
            sub.hidden = YES;
        }
    }
    clearShells(state,content,w,0);
    tile(state,content,YES);
    if (state.glassEnabled) rowLines(cell,w,2);
    PVInkTree(content);
}
// Danh bạ lays three lists on one another and only the upper one is seen. A piece of glass for
// every row of all three, in the one frame the page opens in, was felt as a hitch.
static BOOL liesUnder(UIScrollView *list) {
    UIView *page = list;
    for (int up = 0; page.superview && up < 8 && ![page.superview isKindOfClass:UIWindow.class]; up++, page = page.superview) {
        BOOL past = NO;
        for (UIView *other in page.superview.subviews) {
            if (other == page) { past = YES; continue; }
            if (!past || other.hidden || other.alpha < .05 || other.bounds.size.height < list.bounds.size.height*.6 ||
                fabs(CGRectGetMidX(other.frame)-CGRectGetMidX(page.frame)) > page.bounds.size.width*.4) continue;
            NSMutableArray<UIView *> *in = [NSMutableArray array];
            collectLists(other,list.window.bounds.size,8,in);
            for (UIView *above in in) if ([[(id)above visibleCells] count]) return YES;
        }
    }
    return NO;
}
static void dressLater(PVSurfaceState *state) {
    if (state.waiting) return;
    state.waiting = YES;
    __weak PVSurfaceState *weak = state;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.45*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        PVSurfaceState *now = weak;
        now.waiting = NO; now.ready = YES;
        NSArray *cells = isList(now.list) ? [(id)now.list visibleCells] : nil;
        for (NSUInteger i = 0; i < cells.count; i++) {
            __weak UIView *cell = cells[i];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(i*.034*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ if (cell) PVXRowGlass(cell); });
        }
    });
}
static BOOL holdBack(PVSurfaceState *state) {
    if (state.ready || state.passCount > 40) return NO;
    if (state.waiting) return YES;
    if (!state.list.window || !liesUnder(state.list)) { state.ready = YES; return NO; }
    dressLater(state);
    return YES;
}
static void decorateRows(PVSurfaceState *state, UIView *parent, int depth) {
    if (!depth && state.glassEnabled && holdBack(state)) return;
    for (UIView *cell in parent.subviews) {
        if (state.glassEnabled && cell.bounds.size.height > 0 && cell.bounds.size.height <= 1.1 &&
            cell.bounds.size.width >= state.list.bounds.size.width*.4) { hideLine(cell); continue; }
        if (cell.hidden || cell == state.wall || [cell isKindOfClass:PVPane.class]) continue;
        if ([cell isKindOfClass:UITableViewHeaderFooterView.class]) {
            decorateHeader(state,cell); continue;
        }
        if (![cell isKindOfClass:UITableViewCell.class] && ![cell isKindOfClass:UICollectionViewCell.class]) {
            if (depth < 2 && cell.bounds.size.width >= state.list.bounds.size.width*.72 &&
                ![cell isKindOfClass:UIScrollView.class] && ![cell isKindOfClass:UIControl.class] &&
                ![cell isKindOfClass:UIImageView.class] && ![cell isKindOfClass:UIVisualEffectView.class])
                decorateRows(state,cell,depth+1);
            continue;
        }
        decorateRow(state,cell);
    }
}
static NSMutableDictionary<NSString *, NSString *> *uiShots;
static void shoot(UIView *v, UIWindow *w, int depth, NSMutableString *out, int *left);
static void wallList(UIScrollView *sv);
static char backingKey;
static BOOL liquidOn(void);
static BOOL wallBehind(void);
static BOOL dropPlates(UIView *v, CGRect *plate);
static NSHashTable<UIView *> *sheets;   // bottom sheets that carry glass
static BOOL greyOrEmpty(CGColorRef color);
static BOOL flatFill(UIView *v);
static UIView *named(UIView *v, NSString *name, int depth);
static void hideLineIn(UIView *bar);
static PVPane *backing(UIView *host, CGRect frame, CGFloat radius, BOOL real);
static void chatCover(UIScrollView *sv);
static void repaintPass(UIScrollView *sv);
static void pullShot(UIScrollView *sv);
static BOOL shotsWanted(void);
static void glassSearchField(UIViewController *vc);
static __weak UIViewController *searchUp;   // the search page that is up
static void repaintSoon(UIView *root);
static void oneFill(UIView *v, UIView *card, CGFloat alpha, int depth);
static void dropSearchSigns(UIWindow *w);
static BOOL hasGlyph(UIView *v, int depth);
static void noUnder(UIView *v);
static BOOL searchScreen(UIViewController *vc);
static void glassRow(UIView *cell, UIViewController *vc);
static void tintOwn(UITableView *table);
static char ownKey;
static void glassComposers(UIScrollView *sv);
static void feedPills(UIView *v, int depth);
static void solidParts(UIView *v, CGFloat width, NSMutableArray<UIView *> *out, int depth);
static BOOL chatScreen(UIViewController *vc);
static BOOL ownChatWall(void);
static BOOL liquidOn(void);
static BOOL greyOrEmpty(CGColorRef color);
static void headerCover(UIView *view, int kind);
static PVWallSlice *coverIn(UIView *host);
static UIView *ivarView(UIView *host, NSString *name);
static UIViewController *pvOwningVC(UIView *view);
static void dropRings(UIView *v, int depth);
static BOOL friendAsk(UIView *cell);
static void glassButton(UIView *button);
static void refuseGrey(UIView *v);
static PVPane *paneUnder(UIView *v, CGFloat radius);
static BOOL greyFill(UIView *v);
static void dropFill(UIView *v);
static BOOL themeFill(UIView *v);
static void pageAgain(UIView *part);
void PVXGlassPostAction(UIView *button);
extern void PVGlassChatBar(UIViewController *vc);
// Zalo parks or slides some tab strips (Nhật Ký / Zalo Video, Của tôi / Khám phá,
// the Danh bạ chips) under its solid header. With the header clear they showed
// through it, so the part above the header's lower edge is masked away.
static BOOL parkedStrip(UIView *v) {
    return (kindOf(v) & PVKindParked) != 0;
}
static void dropBacking(UIView *host) {
    PVPane *pane = objc_getAssociatedObject(host,&backingKey);
    [pane removeFromSuperview];
    objc_setAssociatedObject(host,&backingKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static BOOL underPane(UIView *view) {
    CGRect mine = CGRectInset(view.bounds,view.bounds.size.width*.2,view.bounds.size.height*.3);
    UIView *up = view.superview;
    for (int i = 0; up && i < 5; i++, up = up.superview)
        for (UIView *child in up.subviews)
            if ([child isKindOfClass:PVPane.class] && !child.hidden &&
                CGRectContainsRect([child convertRect:child.bounds toView:view],mine)) return YES;
    return NO;
}
// Nhật Ký / Zalo Video, Của tôi / Khám phá: one capsule behind the whole strip.
// One tab of such a strip ("Ưu tiên", "Khác"): Zalo paints each a solid block.
UIColor *PVXTabPaint(UIView *tab, UIColor *color) {
    if (!color || !liquidOn() || !appWallOn() || PVXPlainLook(tab,NO)) return color;
    return neutralFor(color,tab.traitCollection) ? UIColor.clearColor : color;
}
static void clearTab(UIView *v, CGSize full, int depth) {
    if ([v isKindOfClass:PVPane.class] || [v isKindOfClass:UIVisualEffectView.class]) return;
    BOOL big = v.bounds.size.width >= full.width*.7 && v.bounds.size.height >= full.height*.6;
    if (big && flatFill(v)) { v.backgroundColor = UIColor.clearColor; v.layer.backgroundColor = nil; v.opaque = NO; }
    if (big) for (CALayer *layer in v.layer.sublayers) {
        if ([layer.delegate isKindOfClass:UIView.class] || layer.bounds.size.width < full.width*.7 || layer.bounds.size.height < full.height*.6) continue;
        BOOL shape = [layer isKindOfClass:CAShapeLayer.class];
        CGColorRef raw = shape ? ((CAShapeLayer *)layer).fillColor : layer.backgroundColor;
        if (!raw || CGColorGetAlpha(raw) < .3 || !greyOrEmpty(raw)) continue;
        if (shape) ((CAShapeLayer *)layer).fillColor = UIColor.clearColor.CGColor; else layer.backgroundColor = nil;
    }
    if (depth > 0) for (UIView *sub in v.subviews) clearTab(sub,full,depth-1);
}
void PVXGlassTab(UIView *tab) {
    CGSize size = tab.bounds.size;
    PVPane *pane = objc_getAssociatedObject(tab,&backingKey);
    if (!tab.window || !liquidOn() || !appWallOn() || PVXPlainLook(tab,NO) || size.height < 28 || size.height > 60 || size.width < 36) { pane.hidden = YES; return; }
    unanimated(^{
        clearTab(tab,size,4);
        PVInkWords(tab);
        // The strip has one long pill for all of its tabs when it is as wide as the screen.
        UIView *strip = tab.superview;
        for (int i = 0; strip && i < 5 && ![NSStringFromClass(strip.class) hasSuffix:@"ZDSTabs"]; i++) strip = strip.superview;
        PVPane *whole = strip ? objc_getAssociatedObject(strip,&backingKey) : nil;
        if ((whole.superview && !whole.hidden) || underPane(tab)) { pane.hidden = YES; return; }
        backing(tab,CGRectInset(tab.bounds,3,5),(size.height-10)/2,YES);
    });
}
// The chosen tab of such a strip. Zalo draws a line under it, and the line lay across the rim of
// the glass. A lighter pill round the word instead, inside the long one.
void PVXTabPill(UIView *line) {
    static char pillKey;
    UIView *strip = line.superview;
    for (int i = 0; strip && i < 5 && ![NSStringFromClass(strip.class) hasSuffix:@"ZDSTabs"]; i++) strip = strip.superview;
    if (![line.layer isKindOfClass:CAShapeLayer.class]) return;
    CAShapeLayer *layer = (CAShapeLayer *)line.layer;
    PVPane *pane = strip ? objc_getAssociatedObject(strip,&backingKey) : nil;
    BOOL ours = objc_getAssociatedObject(line,&pillKey) != nil;
    if (!line.window || !liquidOn() || !pane.superview || pane.hidden || line.bounds.size.width < 8) {
        if (!ours) return;
        objc_setAssociatedObject(line,&pillKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        line.alpha = 1;
        UIBezierPath *(^make)(CGSize) = [layer respondsToSelector:NSSelectorFromString(@"zds_pathGenerator")] ? [layer valueForKey:@"zds_pathGenerator"] : nil;
        if (make) layer.path = make(line.bounds.size).CGPath;
        return;
    }
    CGRect glass = pane.frame, at = [line convertRect:line.bounds toView:strip];
    UIScrollView *list = nil;
    for (UIView *sub in strip.subviews) if ([sub isKindOfClass:UIScrollView.class]) { list = (UIScrollView *)sub; break; }
    // The line begins twelve points into its tab. The first one's pill stays clear of the end.
    CGFloat out = MAX(1,MIN(9,(list ? list.contentInset.left : 0)+12-(MAX(0,glass.origin.x)+3)));
    CGFloat high = glass.size.height-6;
    if (high < 16) return;
    CGRect pill = CGRectMake(-out,CGRectGetMinY(glass)+3-at.origin.y,line.bounds.size.width+2*out,high);
    unanimated(^{
        layer.path = [UIBezierPath bezierPathWithRoundedRect:pill cornerRadius:high/2].CGPath;
        line.clipsToBounds = NO;
        line.alpha = line.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark ? .2 : .14;
    });
    objc_setAssociatedObject(line,&pillKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static void stripPill(UIView *strip) {
    if (![strip respondsToSelector:NSSelectorFromString(@"zds_indicatorView")]) return;
    UIView *line = [strip valueForKey:@"zds_indicatorView"];
    if ([line isKindOfClass:UIView.class]) PVXTabPill(line);
}
void PVXGlassStrip(UIView *strip) {
    UIWindow *w = strip.window;
    CGSize size = strip.bounds.size;
    if (w && liquidOn()) rowLines(strip,size.width,1);
    if (!w || !liquidOn() || size.height < 32 || size.height > 54 ||
        size.width < w.bounds.size.width*.8 || underPane(strip)) { dropBacking(strip); stripPill(strip); return; }
    CGRect frame = CGRectInset(strip.bounds,8,3);
    UIViewController *page = pvOwningVC(strip);
    if (page && (chatScreen(page) || [NSStringFromClass(page.class) containsString:@"MyCloud"])) {
        // "Tất cả, Ảnh, File…" in My Documents: its solid black band is what kept the
        // messages from showing through. A piece of the wallpaper does that now.
        NSMutableArray<UIView *> *solid = [NSMutableArray array];
        solidParts(strip,size.width,solid,4);
        for (UIView *v in solid) { v.backgroundColor = UIColor.clearColor; v.layer.backgroundColor = nil; v.opaque = NO; }
        headerCover(strip,ownChatWall() ? 2 : 1);
        coverIn(strip).layer.zPosition = -3;
        UIScrollView *list = nil;
        for (UIView *sub in strip.subviews) if ([sub isKindOfClass:UIScrollView.class]) { list = (UIScrollView *)sub; break; }
        CGFloat wide = list.contentSize.width, room = size.width-wide;
        // Longer than the screen: a band across it, or the words run past the pill's end.
        if (room < 10) frame = CGRectInset(strip.bounds,-24,2);
        // All of them fit: in the middle of the pill, clear of its round ends.
        CGFloat side = wide > 0 && room >= 10 ? floor(room/2) : 0;
        if (list && fabs(list.contentInset.left-side) > .5) {
            list.contentInset = UIEdgeInsetsMake(0,side,0,side);
            if (!list.dragging) list.contentOffset = CGPointMake(-side,list.contentOffset.y);
        }
        // The tabs arrive after the strip itself was laid out.
        static char wideKey;
        NSNumber *known = objc_getAssociatedObject(strip,&wideKey);
        if (list && (!known || fabs(known.doubleValue-wide) > .5)) {
            objc_setAssociatedObject(strip,&wideKey,@(wide),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            __weak UIView *weak = strip;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.05*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
                if (weak) unanimated(^{ PVXGlassStrip(weak); });
            });
        }
    }
    PVPane *pane = backing(strip,frame,frame.origin.x < 0 ? 0 : (size.height-6)/2,YES);
    if (coverIn(strip)) { pane.layer.zPosition = -2; [strip insertSubview:pane aboveSubview:coverIn(strip)]; }
    stripPill(strip);
}
// A bar of Zalo's that hid something under it by being solid: the row of signs in the
// post composer lies on the photo picker's own title.
void PVXCoverBar(UIView *bar) {
    if (!bar.window || !appWallOn() || bar.bounds.size.width < bar.window.bounds.size.width*.8 || bar.bounds.size.height > 90) return;
    unanimated(^{
        NSMutableArray<UIView *> *solid = [NSMutableArray array];
        solidParts(bar,bar.bounds.size.width,solid,2);
        for (UIView *v in solid) { v.backgroundColor = UIColor.clearColor; v.layer.backgroundColor = nil; v.opaque = NO; }
        headerCover(bar,1);
        coverIn(bar).layer.zPosition = -3;
        PVInkTree(bar);
    });
}
// The plate does not reach the status bar, and on the newer profile it does not show at
// all: posts ran through the name and the clock. A strip of the wallpaper of our own, from
// the top of the screen to the end of the bar, comes and goes with the name.
static void profileStrip(UIView *bar) {
    static char stripKey;
    PVWallSlice *strip = objc_getAssociatedObject(bar,&stripKey);
    UIWindow *w = bar.window;
    if (!w || !appWallOn() || bar.bounds.size.width < w.bounds.size.width*.8) { strip.hidden = YES; return; }
    CGFloat shown = 0;
    Ivar level = class_getInstanceVariable(bar.class,"_barAlpha");
    if (level && ivar_getTypeEncoding(level)[0] == 'd') shown = *(double *)((char *)(__bridge void *)bar+ivar_getOffset(level));
    // The name is there and the page has gone up under it: that counts too.
    UIView *name = ivarView(bar,@"_userInfoView");
    UIScrollView *list = shown < 1 && name && !name.hidden && name.alpha > .05 ? mainList(pvOwningVC(bar).viewIfLoaded,w.bounds.size,0) : nil;
    if (list && list.contentOffset.y+list.adjustedContentInset.top > 160) shown = MAX(shown,name.alpha);
    shown = MAX(0,MIN(1,shown));
    if (!strip && shown < .02) return;
    if (!appImage) appImage = wallImage(PVXAppWallURL());
    if (!appImage) { strip.hidden = YES; return; }
    unanimated(^{
        PVWallSlice *mine = strip;
        if (!mine) {
            mine = [[PVWallSlice alloc] initWithPicture:appImage soften:1];
            mine.header = YES;
            objc_setAssociatedObject(bar,&stripKey,mine,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (!covers) covers = NSHashTable.weakObjectsHashTable;
            [covers addObject:mine]; watchCovers();
        }
        if (mine.superview != bar) [bar insertSubview:mine atIndex:0]; else lowest(mine,bar);
        CGFloat above = MAX(0,[bar convertPoint:CGPointZero toView:w].y);
        CGRect frame = CGRectMake(0,-above,bar.bounds.size.width,bar.bounds.size.height+above);
        if (!CGRectEqualToRect(mine.frame,frame)) mine.frame = frame;
        mine.alpha = shown;
        mine.hidden = shown < .02;
        [mine align];
    });
}
// The bar of a profile page fades in as the page scrolls. Its plate had been cleared with
// the rest, so the name in it lay across the words passing under it. The plate carries a
// piece of the wallpaper now and fades with it.
void PVXProfileBar(UIView *bar) {
    profileStrip(bar);
    UIView *plate = ivarView(bar,@"_backgroundColorView"), *shade = ivarView(bar,@"_backgroundGradientView");
    if (!plate || !bar.window || !appWallOn() || bar.bounds.size.width < bar.window.bounds.size.width*.8) return;
    unanimated(^{
        plate.backgroundColor = UIColor.clearColor; plate.layer.backgroundColor = nil; plate.opaque = NO;
        headerCover(plate,1);
        if (coverIn(plate) && plate.alpha > .95) shade.alpha = 0;   // both at once darken the strip
    });
}
// "Nhạc", "Album", "Với bạn bè" under a new post.
void PVXGlassAction(UIView *button) {
    CGSize size = button.bounds.size;
    PVPane *pane = objc_getAssociatedObject(button,&backingKey);
    if (!button.window || !liquidOn() || size.height < 24 || size.height > 60 || size.width < 24) { pane.hidden = YES; return; }
    unanimated(^{
        if (greyOrEmpty(button.layer.backgroundColor)) { button.backgroundColor = UIColor.clearColor; button.layer.backgroundColor = nil; button.opaque = NO; }
        button.layer.borderColor = UIColor.clearColor.CGColor;
        UIImageView *sign = [button isKindOfClass:UIButton.class] ? ((UIButton *)button).imageView : nil;
        for (UIView *sub in button.subviews)
            if ([sub isKindOfClass:UIImageView.class] && sub != sign && sub.bounds.size.width >= size.width*.9) hideLine(sub);
        for (CALayer *layer in button.layer.sublayers)
            if (![layer.delegate isKindOfClass:UIView.class] && layer.bounds.size.width >= size.width*.9 && greyOrEmpty(layer.backgroundColor)) {
                layer.backgroundColor = nil; layer.borderColor = UIColor.clearColor.CGColor;
            }
        backing(button,button.bounds,MIN(size.height/2,MAX(12,button.layer.cornerRadius)),YES);
    });
}
// "… đang soạn tin": a dark box stuck to the edge of the screen, one corner round.
void PVXGlassTyping(id chat) {
    UIView *box = ivarView(chat,@"_viewTypingChat");
    if (!box.window || box.hidden) return;
    PVPane *pane = objc_getAssociatedObject(box,&backingKey);
    CGSize size = box.bounds.size;
    if (!liquidOn() || PVXPlainLook(box,YES) || size.height < 12 || size.height > 44 || size.width < 40) {
        pane.hidden = YES; return;
    }
    unanimated(^{
        refuseGrey(box);
        box.backgroundColor = UIColor.clearColor; box.layer.backgroundColor = nil; box.opaque = NO;
        box.layer.mask = nil; box.layer.borderWidth = 0; box.clipsToBounds = NO;
        for (CALayer *layer in box.layer.sublayers) {
            if ([layer.delegate isKindOfClass:UIView.class] || layer.bounds.size.width < size.width*.8) continue;
            if (greyOrEmpty(layer.backgroundColor)) layer.backgroundColor = nil;
            if ([layer isKindOfClass:CAShapeLayer.class] && greyOrEmpty(((CAShapeLayer *)layer).fillColor)) ((CAShapeLayer *)layer).fillColor = nil;
        }
        for (UIView *sub in box.subviews)
            if (![sub isKindOfClass:PVPane.class] && ![sub isKindOfClass:UILabel.class] && sub.bounds.size.width >= size.width*.8 && greyFill(sub)) dropFill(sub);
        PVPane *own = backing(box,CGRectMake(-4,-1,size.width+8,size.height+2),(size.height+2)/2,YES);
        own.autoresizingMask = UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
        [own denseAt:.5];
        // Zalo puts it back at the very edge each time it docks it.
        CGRect at = box.frame;
        if (at.origin.x < 6) { at.origin.x = 10; at.origin.y -= 3; box.frame = at; }
    });
}
// "Có bài đăng mới", hanging over the timeline: a stretched picture, given a new size each time.
static void glassNewPosts(UIButton *button) {
    CGSize size = button.bounds.size;
    if (!button.window || button.hidden || !liquidOn() || PVXPlainLook(button,NO) || size.height < 24 || size.height > 64 || size.width < 50) return;
    refuseGrey(button);
    PVXGlassPostAction(button);
    unanimated(^{ [backing(button,CGRectInset(button.bounds,2,3),(size.height-6)/2,YES) denseAt:.62]; });
    if (button.traitCollection.userInterfaceStyle != UIUserInterfaceStyleDark) [button setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
}
void PVXNewPosts(id button) {
    static char waitKey;
    if (![button isKindOfClass:UIButton.class] || !NSThread.isMainThread || objc_getAssociatedObject(button,&waitKey)) return;
    objc_setAssociatedObject(button,&waitKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIButton *weak = button;
    for (NSNumber *wait in @[ @0.0, @0.4 ])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(wait.doubleValue*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            UIButton *now = weak;
            if (!now) return;
            glassNewPosts(now);
            if (wait.doubleValue > 0) objc_setAssociatedObject(now,&waitKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        });
}
// "Đăng bài", hanging over a profile: a black pill that Zalo paints as a picture for each state.
static UIView *postPill(UIView *v, int depth) {
    static Class type; static dispatch_once_t once;
    dispatch_once(&once,^{ type = NSClassFromString(@"_TtC12ZSOCCommonUI14BottomButtonV2"); });
    if (!type) return nil;
    for (UIView *sub in v.subviews) {
        if ([sub isKindOfClass:type]) return sub;
        if (depth > 0 && ![sub isKindOfClass:UIScrollView.class] && ![sub isKindOfClass:UIControl.class]) { UIView *in = postPill(sub,depth-1); if (in) return in; }
    }
    return nil;
}
static void glassPostPill(UIScrollView *sv) {
    static char seenKey, heldKey;
    CFTimeInterval now = CACurrentMediaTime();
    if (now - [objc_getAssociatedObject(sv,&seenKey) doubleValue] < .15) return;
    objc_setAssociatedObject(sv,&seenKey,@(now),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIView *pill = [(PVWeakBox *)objc_getAssociatedObject(sv,&heldKey) view];
    UIView *up = sv.superview;
    for (int i = 0; !pill.window && up && i < 4 && ![up isKindOfClass:UIWindow.class]; i++, up = up.superview) pill = postPill(up,1);
    if (!pill.window) return;
    PVWeakBox *box = [PVWeakBox new]; box.view = pill;
    objc_setAssociatedObject(sv,&heldKey,box,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIView *button = ivarView(pill,@"mainButton");
    if (!button.window || !liquidOn() || PVXPlainLook(button,NO)) return;
    if (greyFill(pill)) dropFill(pill);
    refuseGrey(button);
    PVXGlassPostAction(button);
    if (button.bounds.size.height < 24 || button.bounds.size.height > 64) return;
    unanimated(^{ backing(button,button.bounds,button.bounds.size.height/2,YES); });
    [(PVPane *)objc_getAssociatedObject(button,&backingKey) denseAt:.62];   // posts go by beneath it
}
// "Chụp ảnh", the first tile of the photo grid.
void PVXGlassCamera(UIView *cell) {
    UIView *tile = ivarView(cell,@"_cameraView");
    PVPane *pane = tile ? objc_getAssociatedObject(tile,&backingKey) : nil;
    if (!tile.superview || tile.hidden || !cell.window || !liquidOn() || (!appWallOn() && !chatWallOn())) { pane.hidden = YES; return; }
    unanimated(^{
        NSMutableArray<UIView *> *solid = [NSMutableArray array];
        solidParts(cell,cell.bounds.size.width,solid,4);
        for (UIView *v in solid) { v.backgroundColor = UIColor.clearColor; v.layer.backgroundColor = nil; v.opaque = NO; }
        UIView *thumb = ivarView(cell,@"_thumbnailView");
        thumb.backgroundColor = UIColor.clearColor;
        backing(tile,CGRectInset(tile.bounds,2,2),12,YES);
    });
}
// Zalo keeps four solid pages ready behind the settings search and shows one of them
// for a moment at each key. Hidden, they were passed over when the rest was cleared.
void PVXCalmSearch(id search) {
    if (!appWallOn()) return;
    for (NSString *name in @[ @"_resultSearchView", @"_waitingSearchView", @"_blurView", @"_tableViewResult", @"_emptySearch" ]) {
        Ivar ivar = class_getInstanceVariable(object_getClass(search),name.UTF8String);
        UIView *v = ivar ? object_getIvar(search,ivar) : nil;
        if (![v isKindOfClass:UIView.class] || !neutralFor(v.backgroundColor,v.traitCollection)) continue;
        v.backgroundColor = UIColor.clearColor;
        v.layer.backgroundColor = nil;
        v.opaque = NO;
    }
}
// Only wide slabs: the spinner's own ticks are small grey views too.
static void clearPullPart(UIView *v, CGFloat width, int depth) {
    if (depth > 3 || v.bounds.size.width < width*.7 || [v isKindOfClass:PVPane.class] || [v isKindOfClass:PVWallSlice.class] ||
        [v isKindOfClass:UIImageView.class] || [v isKindOfClass:UILabel.class] ||
        [v isKindOfClass:UIVisualEffectView.class]) return;
    if (neutralFor(v.backgroundColor,v.traitCollection)) { v.backgroundColor = UIColor.clearColor; v.opaque = NO; }
    if (v.layer.backgroundColor && neutralFor([UIColor colorWithCGColor:v.layer.backgroundColor],v.traitCollection))
        v.layer.backgroundColor = nil;
    for (UIView *child in v.subviews) clearPullPart(child,width,depth+1);
}
// The pull-to-load area: no solid slab over the wallpaper, and a glass disc
// behind the spinner.
void PVXGlassPull(UIView *control) {
    if (!control.window || ![prefs() boolForKey:@"pvx.appwall"]) return;
    clearPullPart(control,control.bounds.size.width,0);
    UIView *spinner = nil;
    for (UIView *child in control.subviews) {
        NSString *name = NSStringFromClass(child.class);
        if ([child isKindOfClass:UIActivityIndicatorView.class] || [name containsString:@"Spinner"]) spinner = child;
    }
    CGPoint at;
    if (spinner) at = spinner.center;
    else if ([control isKindOfClass:UIRefreshControl.class]) at = CGPointMake(CGRectGetMidX(control.bounds),CGRectGetMidY(control.bounds));
    else return;
    if (!liquidOn() || control.bounds.size.height < 44) { dropBacking(control); return; }
    backing(control,CGRectMake(at.x-20,at.y-20,40,40),20,YES);
}
// Whatever else the app parks above the first row only shows while pulling.
static void clearPull(UIScrollView *sv) {
    if (!appWallOn() || !isList(sv) ||
        sv.contentOffset.y + sv.adjustedContentInset.top > -1) return;
    for (UIView *sub in sv.subviews) {
        if ([sub isKindOfClass:UITableViewCell.class] || [sub isKindOfClass:UICollectionReusableView.class] ||
            sub.frame.origin.y >= 0 || sub.bounds.size.width < sv.bounds.size.width*.8) continue;
        clearPullPart(sub,sv.bounds.size.width,0);
    }
}
// The lower edge of the header as it is on this phone. A fixed height left the last
// ten points of a parked strip, glass and all, showing under the search row.
static CGFloat headerEdge(UIView *view, UIWindow *w) {
    CGFloat edge = 0, top = w.safeAreaInsets.top;
    for (UIResponder *r = view.nextResponder; r; r = r.nextResponder) {
        if (![r isKindOfClass:UINavigationController.class]) continue;
        for (UIView *v in ((UINavigationController *)r).viewIfLoaded.subviews) {
            if (v.hidden || v.alpha < .05 || !(kindOf(v) & PVKindHeadBack)) continue;
            CGRect rect = [v convertRect:v.bounds toView:w];
            CGFloat bottom = CGRectGetMaxY(rect);
            if (rect.size.width >= w.bounds.size.width*.9 && bottom > top+30 && bottom < top+80) edge = MAX(edge,bottom);
        }
        if (edge > 0) break;
    }
    return edge;
}
static void tuckStrip(UIView *strip) {
    static char maskKey;
    UIWindow *w = strip.window;
    if (!w) return;
    if (liquidOn() && appWallOn()) rowLines(strip,strip.bounds.size.width,1);
    CALayer *ours = objc_getAssociatedObject(strip,&maskKey);
    CGFloat bar = [NSStringFromClass(strip.class) hasSuffix:@"NewContactSubTabbarView"] ? 54 : 40;
    CGFloat edge = MAX(headerEdge(strip,w),w.safeAreaInsets.top + bar);
    CGFloat cut = edge - [strip convertRect:strip.bounds toView:w].origin.y;
    if (strip.bounds.size.height - cut < 4) cut = strip.bounds.size.height;   // parked: its underline goes too
    if (cut > .5 && [prefs() boolForKey:@"pvx.appwall"]) {
        if (strip.layer.mask && strip.layer.mask != ours) return;
        if (!ours) {
            ours = [CALayer layer];
            ours.backgroundColor = UIColor.blackColor.CGColor;
            objc_setAssociatedObject(strip,&maskKey,ours,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        CGRect b = strip.bounds;
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        ours.frame = CGRectMake(b.origin.x, b.origin.y+cut, b.size.width, MAX(0,b.size.height-cut));
        strip.layer.mask = ours;
        [CATransaction commit];
    } else if (ours && strip.layer.mask == ours) {
        strip.layer.mask = nil;
    }
}
static char letterBarKey;
static BOOL liquidOn(void) {
    static BOOL system; static dispatch_once_t once;
    dispatch_once(&once,^{ system = NSClassFromString(@"UIGlassEffect") != nil; });
    readFlags();
    return system && flagGlass;
}
static void glassIndex(UIView *index) {
    if (!index.window || !liquidOn()) return;
    index.backgroundColor = UIColor.clearColor;
    index.opaque = NO;
    backing(index,index.bounds,index.layer.cornerRadius,YES);
}
// Zalo throws out everything in it, our glass too, each time its letters change.
void PVXGlassIndex(UIView *index) { unanimated(^{ glassIndex(index); }); }
// Out of its way first, and never out of the window: glass that leaves the window comes up anew.
void PVXHoldIndex(UIView *index) {
    PVPane *pane = objc_getAssociatedObject(index,&backingKey);
    UIView *host = index.superview;
    if (!index.window || !host || pane.superview != index) return;
    unanimated(^{ [host insertSubview:pane belowSubview:index]; });
}
// Strips beside a scrolling list move with it, so follow them on each layout.
static void tuckNear(UIScrollView *sv) {
    if (![sv isKindOfClass:UITableView.class]) return;
    UIView *v = sv.superview;
    for (int level = 0; v && level < 4; level++, v = v.superview)
        for (UIView *sub in v.subviews)
            if (parkedStrip(sub)) tuckStrip(sub);
            else if (kindOf(sub) & PVKindIndex) glassIndex(sub);
}
static void tuckStrips(UIView *v, int depth) {
    for (UIView *sub in v.subviews) {
        if (parkedStrip(sub)) tuckStrip(sub);
        else if (depth < 4 && ![sub isKindOfClass:UIScrollView.class]) tuckStrips(sub,depth+1);
    }
}
// Nhật ký runs the whole height of the page, up to the tab bar and no further: posts were cut
// off there in a straight line, and went over the clock at the top. They melt away at both ends.
static void feedEdges(UIScrollView *sv) {
    static char edgeKey;
    if (!feedList(sv)) return;
    CAGradientLayer *edge = objc_getAssociatedObject(sv,&edgeKey);
    UIWindow *window = sv.window;
    CGRect at = window ? [sv convertRect:sv.bounds toView:nil] : CGRectZero;
    CGFloat tall = sv.bounds.size.height;
    if (!window || !liquidOn() || !wallBehind() || tall < 240 || (sv.layer.mask && sv.layer.mask != edge)) {
        if (edge && sv.layer.mask == edge && window) sv.layer.mask = nil;
        return;
    }
    UIViewController *vc = pvOwningVC(sv);
    UINavigationBar *nav = vc.navigationController.navigationBar;
    UITabBar *bar = vc.tabBarController.tabBar;
    CGFloat safe = window.safeAreaInsets.top, from = 0, full = 0, fade = 1, gone = 1;
    CGFloat under = nav.window == window && !nav.hidden && nav.alpha > .05 ? CGRectGetMaxY([nav convertRect:nav.bounds toView:nil]) : safe+16;
    BOOL up = under-CGRectGetMinY(at) > 8 && under < window.bounds.size.height*.3;
    if (up) { from = (safe-4-CGRectGetMinY(at))/tall; full = (under-CGRectGetMinY(at))/tall; }
    CGFloat top = bar.window == window && !bar.hidden && bar.alpha > .05 ? CGRectGetMinY([bar convertRect:bar.bounds toView:nil]) : 0;
    BOOL down = top > window.bounds.size.height*.6 && CGRectGetMaxY(at) > top-8;
    if (down) {
        CGFloat last = MIN(CGRectGetMaxY(at),top+11);
        fade = (last-38-CGRectGetMinY(at))/tall; gone = (last-CGRectGetMinY(at))/tall;
    }
    if (!up && !down) { if (edge && sv.layer.mask == edge) sv.layer.mask = nil; return; }
    from = MIN(1,MAX(0,from)); full = MIN(1,MAX(from,full)); fade = MIN(1,MAX(full,fade)); gone = MIN(1,MAX(fade,gone));
    if (!edge) {
        edge = [CAGradientLayer layer];
        objc_setAssociatedObject(sv,&edgeKey,edge,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSArray *stops = @[ @0, @(from), @(full), @(fade), @(gone), @1 ];
    id full_ = (id)UIColor.blackColor.CGColor, none = (id)[UIColor colorWithWhite:0 alpha:0].CGColor;
    if (![edge.locations isEqualToArray:stops] || !edge.colors) {
        edge.locations = stops;
        edge.colors = @[ up ? none : full_, up ? none : full_, full_, full_, down ? none : full_, down ? none : full_ ];
    }
    if (!CGRectEqualToRect(edge.frame,sv.bounds)) edge.frame = sv.bounds;
    if (sv.layer.mask != edge) sv.layer.mask = edge;
}
void PVXWallList(UIScrollView *sv) {
    if (sv.isDragging) latestMoving = sv;
    unanimated(^{
        feedEdges(sv);
        if (sv.superview && parkedStrip(sv.superview)) tuckStrip(sv.superview);
        tuckNear(sv);
        glassComposers(sv);
        chatCover(sv);
        repaintPass(sv);
        clearPull(sv);
        pullShot(sv);
        if (objc_getAssociatedObject(sv,&ownKey)) tintOwn((id)sv);
        wallList(sv);
    });
}
// Section letter bars are plain views Zalo fills before they reach the window,
// so they flashed black while scrolling. Cleared the moment the list lays out,
// not on the slower row pass. A lone letter gets a small glass chip, so rows
// passing under a pinned bar do not mix with it.
// Clear or grey, at any strength; a coloured banner is not.
static BOOL greyOrEmpty(CGColorRef color) {
    if (!color || CGColorGetAlpha(color) < .02) return YES;
    CGFloat r=0,g=0,b=0,a=0,w=0;
    UIColor *c = [UIColor colorWithCGColor:color];
    if ([c getRed:&r green:&g blue:&b alpha:&a]) return MAX(r,MAX(g,b))-MIN(r,MIN(g,b)) < .08;
    return [c getWhite:&w alpha:&a];
}
// The pill behind a header's words, so names scrolling under them stay readable.
static void letterChip(UIView *bar) {
    UILabel *label = nil;
    NSUInteger others = 0;
    for (UIView *sub in bar.subviews) {
        if ([sub isKindOfClass:PVPane.class]) continue;
        if (!label && [sub isKindOfClass:UILabel.class]) label = (UILabel *)sub;
        else others++;
    }
    PVPane *pane = objc_getAssociatedObject(bar,&backingKey);
    if (!label.text.length || others) { pane.hidden = YES; return; }
    CGFloat text = ceil([label sizeThatFits:CGSizeMake(CGFLOAT_MAX,label.bounds.size.height)].width);
    CGFloat width = MIN(MAX(28,text+18),bar.bounds.size.width-14);
    CGFloat x = label.textAlignment == NSTextAlignmentCenter ? CGRectGetMidX(label.frame)-width/2 : CGRectGetMinX(label.frame)-9;
    backing(bar,CGRectMake(x,CGRectGetMidY(label.frame)-12,width,24),12,YES);
}
static void clearBar(PVSurfaceState *state, UITableView *table, UIView *bar) {
    CGFloat width = table.bounds.size.width;
    CGSize size = bar.bounds.size;
    if (size.height < 16 || size.height > 64 || size.width < width*.9 ||
        [bar isKindOfClass:UITableViewCell.class] || [bar isKindOfClass:PVPane.class] ||
        [bar isKindOfClass:UIScrollView.class]) return;
    BOOL plain = [bar isMemberOfClass:UIView.class] && bar != table.tableHeaderView && bar != table.tableFooterView;
    // Zalo repaints these from its theme (view and layer both). While Liquid
    // Glass is on, a marked bar refuses the paint; see PVXFilter*.
    if (plain && liquidOn() && greyOrEmpty(bar.backgroundColor.CGColor) && greyOrEmpty(bar.layer.backgroundColor)) {
        objc_setAssociatedObject(bar,&letterBarKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(bar.layer,&letterBarKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        bar.backgroundColor = UIColor.clearColor;
        bar.layer.backgroundColor = nil;
        bar.opaque = NO;
    }
    [state clearPanel:bar];
    if ([bar isKindOfClass:UITableViewHeaderFooterView.class])
        [state clearPanel:((UITableViewHeaderFooterView *)bar).contentView];
    for (UIView *sub in bar.subviews)
        if (![sub isKindOfClass:PVPane.class] && sub.bounds.size.width >= width*.9) [state clearPanel:sub];
    if (plain && liquidOn()) letterChip(bar);
    else if (plain) ((PVPane *)objc_getAssociatedObject(bar,&backingKey)).hidden = YES;
}
static void clearBars(PVSurfaceState *state, UITableView *table) {
    for (UIView *bar in table.subviews) clearBar(state,table,bar);
}
// A button that got glass and is given its grey again by Zalo each time its state changes.
static char noGreyKey;
static BOOL anyNoGrey;
static void refuseGrey(UIView *v) {
    anyNoGrey = YES;
    objc_setAssociatedObject(v,&noGreyKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(v.layer,&noGreyKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
CGColorRef PVXFilterLayerColor(CALayer *layer, CGColorRef color) {
    if (anyNoGrey && color && objc_getAssociatedObject(layer,&noGreyKey) && liquidOn() && greyOrEmpty(color)) return NULL;
    return color && objc_getAssociatedObject(layer,&letterBarKey) && liquidOn() ? NULL : color;
}
/// A header as it joins the table, before it is ever drawn.
static PVSurfaceState *looseBars;
void PVXLetterBar(UITableView *table, UIView *bar) {
    PVSurfaceState *state = objc_getAssociatedObject(table,&listKey);
    if (!state && ![bar isKindOfClass:UITableViewCell.class] && [NSStringFromClass(bar.class) containsString:@"GlobalSearch"] && appWallOn()) {
        // Not after the next look at the page: it stood black until then.
        if (!looseBars) looseBars = [PVSurfaceState new];
        unanimated(^{ [looseBars clearPanel:bar]; });
        return;
    }
    if (!state || state.list != table || ![table isDescendantOfView:state.root]) return;
    unanimated(^{ clearBar(state,table,bar); });
}
void PVXLetterBars(UITableView *table) {
    PVSurfaceState *state = objc_getAssociatedObject(table,&listKey);
    if (!state || state.list != table || ![table isDescendantOfView:state.root]) return;
    unanimated(^{ clearBars(state,table); });
}
static BOOL wallBehind(void) {
    return [prefs() boolForKey:@"pvx.appwall"] && (appImage || [NSFileManager.defaultManager fileExistsAtPath:PVXAppWallVideoURL().path]);
}
// A row takes its glass when it is laid out itself. The pass over the whole list saw only
// the rows that were there when a list was taken on: in Danh bạ every later one stayed bare.
static void endDisc(UIView *cell) {
    UIView *end = ivarView(cell,@"_rightButton");
    if (!end.window || end.hidden || !liquidOn() || PVXPlainLook(end,NO)) return;
    refuseGrey(end);
    PVXGlassAction(end);
}
void PVXRowGlass(UIView *cell) {
    if (!cell.window || cell.hidden) return;
    // "Liên hệ hỗ trợ": its round button is sized and painted after the row.
    static Class support; static dispatch_once_t once;
    dispatch_once(&once,^{ support = NSClassFromString(@"RightButtonIconSettingCell"); });
    if (support && [cell isKindOfClass:support]) {
        endDisc(cell);
        __weak UIView *weak = cell;
        dispatch_async(dispatch_get_main_queue(),^{ if (weak) endDisc(weak); });
        return;
    }
    UIView *list = cell.superview;
    for (int i = 0; list && i < 3 && !isList(list); i++) list = list.superview;
    PVSurfaceState *state = list && isList(list) ? objc_getAssociatedObject(list,&listKey) : nil;
    if (!state.glassEnabled || state.updating || state.list != list || ![list isDescendantOfView:state.root] || holdBack(state)) return;
    // Laid out again with its glass in place, as on every touch: once in a while is enough.
    static char lookedKey;
    CFTimeInterval now = CACurrentMediaTime();
    PVPane *has = objc_getAssociatedObject(contentOf(cell),&rowKey);
    if (has && !has.hidden && has.superview == contentOf(cell) && fabs(has.bounds.size.height+5-contentOf(cell).bounds.size.height) < 1 &&
        now-[objc_getAssociatedObject(cell,&lookedKey) doubleValue] < .25) return;
    objc_setAssociatedObject(cell,&lookedKey,@(now),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    state.updating = YES;
    BOOL deep = state.deep; state.deep = YES;
    unanimated(^{ decorateRow(state,cell); });
    state.deep = deep;
    state.updating = NO;
}
static void wakeRows(UIView *v, int depth) {
    if (depth > 12) return;
    if (isList(v)) {
        [v setNeedsLayout];
        for (UIView *cell in [(id)v visibleCells]) [cell setNeedsLayout];
        return;
    }
    for (UIView *sub in v.subviews) wakeRows(sub,depth+1);
}
static void wallList(UIScrollView *sv) {
    coverList(sv);
    // An outer scroll view moved a cover: keep its picture still.
    // A copy: lists of results come and go while one types, and with them their pictures.
    for (PVWallSlice *cover in covers.allObjects)
        if (cover.superview != sv && cover.window == sv.window && [cover isDescendantOfView:sv]) [cover align];
    PVSurfaceState *state = objc_getAssociatedObject(sv,&listKey);
    if (!state || state.updating || state.list != sv || ![sv isDescendantOfView:state.root]) return;
    state.updating = YES;
    CFTimeInterval now = CACurrentMediaTime();
    BOOL moving = sv.dragging || sv.decelerating || !CGPointEqualToPoint(sv.contentOffset,state.priorOffset);
    BOOL resized = !CGSizeEqualToSize(state.priorSize,sv.bounds.size);
    if (!resized && now < state.nextPass && fabs(sv.contentInset.bottom-state.appliedBottom)<.5) {
        // The mask follows scrolling every frame. Row work is coalesced,
        // including a trailing pass even if scrolling stops immediately.
        if (state.clip && state.clip == sv.layer.mask && !CGPointEqualToPoint(state.clip.frame.origin,sv.bounds.origin)) {
            [CATransaction begin]; [CATransaction setDisableActions:YES];
            CGRect f = state.clip.frame; f.origin = sv.bounds.origin; state.clip.frame = f;
            [CATransaction commit];
        }
        if (!state.coalesced) {
            state.coalesced = YES;
            __weak UIScrollView *weakList = sv;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)((state.nextPass-now)*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
                state.coalesced = NO;
                UIScrollView *current = weakList;
                if (current && objc_getAssociatedObject(current,&listKey) == state) PVXWallList(current);
            });
        }
        state.updating = NO; return;
    }
    state.nextPass = now+1.0/30.0;
    state.deep = resized || !moving || now>=state.nextDeep;
    if (state.deep) state.nextDeep = now+.20;
    state.priorSize = sv.bounds.size;
    state.priorOffset = sv.contentOffset;
    state.passCount++;
    [state fitTabBar];
    // Without a wallpaper there is nothing to see through to: only the list lying below.
    // Danh bạ keeps three on top of each other, and their names ran into one another.
    BOOL through = wallBehind();
    if (through) [state clearPanel:sv];
    if (state.deep && [sv isKindOfClass:UITableView.class]) {
        UITableView *table = (id)sv;
        decorateHeader(state,table.tableHeaderView);
        decorateHeader(state,table.tableFooterView);
    }
    if (isList(sv)) {
        UIView *background = [(id)sv backgroundView];
        if (through && background && background != state.wall && [background isMemberOfClass:UIView.class] && !background.subviews.count && !background.layer.contents) {
            [state clearPanel:background];
            clearShells(state,background,sv.bounds.size.width,0);
        }
        decorateRows(state,sv,0);
    }
    state.updating = NO;
}

// Never draw a second field around the native back / editing / QR strip.
static __weak UITextField *editingSearch;
static BOOL nativeInput(UIView *v, int level) {
    if (!v || level>8 || v.hidden || v.alpha < .05 || [v isKindOfClass:UIScrollView.class] ||
        [v isKindOfClass:UIImageView.class] || [v isKindOfClass:PVPane.class] ||
        [v isKindOfClass:UITableViewCell.class] || [v isKindOfClass:UICollectionViewCell.class]) return NO;
    if ([v isKindOfClass:UITextField.class] || [v isKindOfClass:UISearchBar.class] || [v isKindOfClass:UITextView.class]) return YES;
    for (UIView *child in v.subviews) if (nativeInput(child,level+1)) return YES;
    return NO;
}
static BOOL hasTopTextInput(UIView *v, UIWindow *w, int level) {
    if (!v || !w || level>8 || v.hidden || v.alpha < .05 || [v isKindOfClass:PVPane.class] ||
        [v isKindOfClass:UIImageView.class] || [v isKindOfClass:UITableViewCell.class] ||
        [v isKindOfClass:UICollectionViewCell.class]) return NO;
    if (([v isKindOfClass:UITextField.class] || [v isKindOfClass:UISearchBar.class]) &&
        (v.isFirstResponder || (editingSearch && [editingSearch isDescendantOfView:v]))) {
        CGRect r = [v convertRect:v.bounds toView:w];
        if (!CGRectIsEmpty(r) && CGRectGetMidY(r) <= w.safeAreaInsets.top + 100) return YES;
    }
    if ([v isKindOfClass:UIScrollView.class] && ![v isKindOfClass:UISearchBar.class]) return NO;
    for (UIView *child in v.subviews) if (hasTopTextInput(child,w,level+1)) return YES;
    return NO;
}
static void dropHeader(PVSurfaceState *state) {
    [state.search removeFromSuperview];
    for (PVPane *disc in state.discs) [disc removeFromSuperview];
}
// The field you type a search in: some of Zalo's have a flat dark plate of their own.
static void glassEditing(UITextField *field) {
    UIWindow *w = field.window;
    if (!w || !liquidOn() || PVXPlainLook(field,NO)) return;
    for (UIView *up = field.superview; up && ![up isKindOfClass:UIScrollView.class]; up = up.superview)
        if ([NSStringFromClass(up.class) containsString:@"FullShareSearchView"]) { PVXGlassShareSearch(up); return; }
    CGRect at = [field convertRect:field.bounds toView:w];
    if (at.size.height < 18 || at.size.height > 56 || at.size.width < w.bounds.size.width*.45 ||
        CGRectGetMidY(at) > w.safeAreaInsets.top+100) return;
    NSMutableArray<UIView *> *parts = [NSMutableArray arrayWithObject:field];
    [parts addObjectsFromArray:field.subviews];
    UIView *box = field.superview;
    for (int i = 0; box && i < 3; i++, box = box.superview) {
        if (box.bounds.size.height > 60 || [box isKindOfClass:UINavigationBar.class]) break;
        [parts addObject:box];
        for (UIView *sub in box.subviews) if (sub != field && ![sub isKindOfClass:UIControl.class] && ![sub isKindOfClass:UILabel.class]) [parts addObject:sub];
    }
    CGRect plate = CGRectNull;
    for (UIView *v in parts) {
        if (v.hidden || v.alpha < .05 || [v isKindOfClass:PVPane.class] || [v isKindOfClass:PVWallSlice.class] || [v isKindOfClass:UIVisualEffectView.class]) continue;
        CGRect r = [v convertRect:v.bounds toView:w];
        if (r.size.height < 20 || r.size.height > 56 || r.size.width < at.size.width*.85 || fabs(CGRectGetMidY(r)-CGRectGetMidY(at)) > 12) continue;
        BOOL paint = neutralFor(v.backgroundColor,v.traitCollection) ||
            (v.layer.backgroundColor && neutralFor([UIColor colorWithCGColor:v.layer.backgroundColor],v.traitCollection));
        BOOL picture = [v isKindOfClass:UIImageView.class] && ((UIImageView *)v).image;
        if (!paint && !picture) continue;
        plate = CGRectIsNull(plate) || r.size.width < plate.size.width ? r : plate;
        if (paint) { v.backgroundColor = UIColor.clearColor; v.layer.backgroundColor = nil; v.opaque = NO; }
        if (picture) v.alpha = 0;
    }
    if (CGRectIsNull(plate)) return;
    if (field.clipsToBounds) plate = CGRectIntersection(plate,at);
    CGRect frame = [field convertRect:plate fromView:w];
    backing(field,frame,frame.size.height/2,YES);
}
static void watchSearch(void) {
    static dispatch_once_t once;
    dispatch_once(&once,^{
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserverForName:UITextFieldTextDidBeginEditingNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note){
            UITextField *field = note.object;
            UIWindow *w = field.window;
            if (!w || CGRectGetMidY([field convertRect:field.bounds toView:w]) > w.safeAreaInsets.top+100) return;
            editingSearch = field;
            // Its plate is painted while the search slides in.
            __weak UITextField *weakField = field;
            for (NSNumber *wait in @[ @0.0, @0.1, @0.35, @0.8 ])
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(wait.doubleValue*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
                    UITextField *current = weakField;
                    if (current.isFirstResponder) unanimated(^{ glassEditing(current); });
                });
            for (UIViewController *vc in tabs.allObjects) if (vc.viewIfLoaded.window == w) {
                PVSurfaceState *state = objc_getAssociatedObject(vc,&rootKey);
                dropHeader(state);
                [vc.view setNeedsLayout];
            }
            [w.rootViewController.viewIfLoaded setNeedsLayout];
        }];
        [center addObserverForName:UITextFieldTextDidEndEditingNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note){
            if (note.object != editingSearch) return;
            editingSearch = nil;
            // Quick search slides away for a while after the keyboard has gone.
            for (NSNumber *wait in @[ @0.0, @0.12, @0.3, @0.6 ])
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(wait.doubleValue*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
                    if (editingSearch) return;
                    for (UIViewController *vc in tabs.allObjects)
                        if (vc.viewIfLoaded.window) [vc.view setNeedsLayout];
                });
        }];
    });
}
BOOL PVXSearchIsEditing(UIViewController *vc) {
    UIWindow *w = vc.viewIfLoaded.window;
    if (!w) return NO;
    if (editingSearch && editingSearch.window == w && editingSearch.isFirstResponder) return YES;
    return hasTopTextInput(vc.viewIfLoaded, w, 0);
}
// Only a passive search prompt in the top strip is eligible for added glass.
static __weak UIView *foundWords;   // the prompt the last searchHost went by
static UIView *searchHost(UIView *v, CGFloat width, int depth) {
    if (!v || depth > 5 || v.hidden || [v isKindOfClass:PVPane.class] || [v isKindOfClass:UIImageView.class]) return nil;
    if ([v isKindOfClass:UIScrollView.class] && ![v isKindOfClass:UISearchBar.class]) return nil;
    if ([v isKindOfClass:UISearchBar.class]) return nil;
    NSString *label = [v isKindOfClass:UILabel.class] ? ((UILabel *)v).text :
        [v isKindOfClass:UITextField.class] ? ((UITextField *)v).placeholder :
        [v isKindOfClass:UIButton.class] ? ((UIButton *)v).currentTitle : nil;
    NSString *text = [label.lowercaseString stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([text isEqual:@"tìm kiếm"] || [text isEqual:@"search"]) {
        if (v.window && CGRectGetMidY([v convertRect:v.bounds toView:v.window]) > v.window.safeAreaInsets.top + 78) return nil;
        UIView *host = v.superview;
        while (host && host.bounds.size.height <= 112) {
            if (host.bounds.size.width >= width*.84 && host.bounds.size.height >= 34 &&
                ![host isKindOfClass:UIVisualEffectView.class] && ![host isKindOfClass:UIStackView.class]) {
                foundWords = v;
                return host;
            }
            host = host.superview;
        }
        return nil;
    }
    for (UIView *sub in v.subviews) {
        UIView *hit = searchHost(sub,width,depth+1);
        if (hit) return hit;
    }
    return nil;
}

static BOOL barContent(UIView *v, CGFloat width) {
    if ([v isKindOfClass:UIControl.class] || [v isKindOfClass:UILabel.class]) return YES;
    if (v.bounds.size.width >= width*.9 && !v.subviews.count) return NO;   // a backing or a hairline
    if ([v isKindOfClass:UIImageView.class]) return v.bounds.size.width < width*.5;
    return v.subviews.count > 0;
}
static BOOL PVXMovingWall(UIView *view) {
    UIWindow *window = view.window;
    if (!window) return NO;
    for (UIView *v = view; v && v != window; v = v.superview) {
        for (UIView *part in v.subviews)
            if ([part isKindOfClass:PVLoopWallView.class] && !part.hidden) return YES;
        if ([v isKindOfClass:UIScrollView.class]) break;
    }
    UIImageView *wall = sharedWall(mainTabs);
    if (wall.window == window && [wall isKindOfClass:PVLoopWallView.class] && !wall.hidden) return YES;
    for (PVLoopWallView *source in chatPlayers.objectEnumerator)
        if (source.window == window && !source.hidden) return YES;
    return NO;
}
static void liftBarPane(PVPane *panel, UIView *host) {
    objc_setAssociatedObject(panel,&barKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    BOOL video = PVXMovingWall(host);
    [panel useMotionGlass:video];
    for (UIView *child in host.subviews) {
        if ([child isKindOfClass:PVPane.class] || child.hidden || !barContent(child,host.bounds.size.width)) continue;
        NSArray *all = host.subviews;
        if (panel.superview != host || [all indexOfObject:panel] > [all indexOfObject:child])
            [host insertSubview:panel belowSubview:child];
        return;
    }
}
static UIColor *barAccent;
static BOOL hasGlyph(UIView *v, int depth) {
    if (v.hidden || v.alpha < .05 || [v isKindOfClass:PVPane.class]) return NO;
    if (([v isKindOfClass:UIImageView.class] && ((UIImageView *)v).image) ||
        ([v isKindOfClass:UILabel.class] && ((UILabel *)v).text.length)) return YES;
    if (depth < 3) for (UIView *sub in v.subviews) if (hasGlyph(sub,depth+1)) return YES;
    return NO;
}
static void headerButtons(UIView *v, UIView *host, CGFloat rowY, int depth, NSMutableArray<UIControl *> *out) {
    for (UIView *c in v.subviews) {
        if (c.hidden || c.alpha < .05 || [c isKindOfClass:PVPane.class] || [c isKindOfClass:UITextField.class] ||
            [c isKindOfClass:UIVisualEffectView.class]) continue;
        CGRect r = [c convertRect:c.bounds toView:host];
        if ([c isKindOfClass:UIControl.class] && r.size.width >= 20 && r.size.width <= 64 && r.size.height >= 20 &&
            r.size.height <= 56 && CGRectGetMidX(r) > host.bounds.size.width*.6 && CGRectGetMaxX(r) <= host.bounds.size.width+4 &&
            fabs(CGRectGetMidY(r)-rowY) <= 20 && hasGlyph(c,0)) { [out addObject:(UIControl *)c]; continue; }
        if (depth < 5) headerButtons(c,host,rowY,depth+1,out);
    }
}
// Any other capsule lying on this header (a field's backing, the chat bar's strip,
// another screen's copy) showed as a second rim beside ours.
static void dropStray(UIView *v, UIWindow *w, CGRect row, UIView *host, int depth, int *left) {
    if (depth > 12 || --*left < 0 || v.hidden || [v isKindOfClass:UIScrollView.class]) return;
    for (UIView *c in v.subviews.copy) {
        BOOL chat = [c.accessibilityIdentifier isEqualToString:@"PVChatHeaderGlass"];
        BOOL ours = [c.accessibilityIdentifier isEqualToString:PVHeaderGlassID];
        if (!chat && !([c isKindOfClass:PVPane.class] && !(ours && c.superview == host))) {
            dropStray(c,w,row,host,depth+1,left);
            continue;
        }
        CGRect r = [c convertRect:c.bounds toView:w];
        // The glass of a screen sliding past, or of the tab being left, is its own.
        CGRect home = [c.superview convertRect:c.superview.bounds toView:w];
        if (ours && home.size.width >= w.bounds.size.width*.84 && fabs(home.origin.x) > 1) continue;
        if (c.hidden || r.size.width < w.bounds.size.width*.6 || r.size.height < 28 || r.size.height > 66 ||
            fabs(CGRectGetMidY(r)-CGRectGetMidY(row)) > 14) continue;
        static int logged;
        if (logged++ < 8) PVLog(@"ui: header extra glass=%@ in=%@ x=%.0f w=%.0f", NSStringFromClass(c.class),
                                NSStringFromClass(c.superview.class), r.origin.x, r.size.width);
        if (chat) c.hidden = YES;
        else [c removeFromSuperview];
    }
}
// The row found before is still the search row. Looking it up again by its words
// and place on every layout lost it while the list was pulled down (the row slides
// past the limit), while a tab was changing and whenever Zalo swapped the words
// for another suggestion, and the glass went off and on.
static UIView *knownSearchBar(UIViewController *vc, PVSurfaceState *state) {
    UIView *host = state.searchBar;
    if (!host || !state.search || host.hidden || host.alpha < .05 || !host.window || host.window != vc.view.window) return nil;
    if (host.bounds.size.width < vc.view.bounds.size.width*.84 || host.bounds.size.height < 34) return nil;
    CFTimeInterval now = CACurrentMediaTime();
    UIView *words = state.searchWords;
    BOOL there = words.window && [words isDescendantOfView:host];
    for (UIView *v = words; there && v && v != host; v = v.superview) if (v.hidden || v.alpha < .05) there = NO;
    if (there) state.wordsSeen = now;
    // The words fade out and in when they change; a header given another job
    // (choosing chats, a title) stays without them.
    return now - state.wordsSeen < .8 ? host : nil;
}
// The bar is shared by the whole stack of screens. A tab's search glass left on it
// lay over the page opened on top (Cài đặt, and its own search field).
static BOOL buried(UIViewController *page) {   // another screen has the bar now
    UINavigationController *nav = page.navigationController;
    if (!nav || nav.topViewController == page) return NO;
    // a page inside the top screen counts as on top
    for (UIViewController *up = page.parentViewController; up; up = up.parentViewController) if (up == nav.topViewController) return NO;
    return YES;
}
static void leaveSearch(void) {
    for (UIViewController *page in tabs.allObjects) {
        PVSurfaceState *state = objc_getAssociatedObject(page,&rootKey);
        if (state.search.superview && buried(page)) dropHeader(state);
    }
}
// Swiping back from a chat: the navigation already names the list as its top screen
// while the chat is still under the finger. Until the slide has ended (or been let go)
// the header belongs to the chat; both sets of glass on it at once were the mess.
// What the header does while a chat opens or closes, step by step: which glass is up, from where
// and how wide, and the longest gap between two frames. A blink cannot be told from a picture.
@interface PVHeaderFilm : NSObject
@property(nonatomic,weak) UINavigationController *nav;
@property(nonatomic) BOOL opening;
@end
@implementation PVHeaderFilm {
    CADisplayLink *_link;
    CFTimeInterval _began, _last, _gap, _own;
    NSMutableArray<NSString *> *_steps;
    NSString *_state;
}
- (void)start {
    _steps = [NSMutableArray array];
    _began = _last = CACurrentMediaTime();
    _own = ownTotal;
    _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
    [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
- (void)tick {
    CFTimeInterval now = CACurrentMediaTime();
    _gap = MAX(_gap,now-_last); _last = now;
    UINavigationController *nav = _nav;
    int walls = 0;
    for (PVWallSlice *cover in covers.allObjects) if (cover.header && cover.window && !cover.hidden) walls++;
    NSString *state = nav ? [NSString stringWithFormat:@"%@w%d",PVGlassBarState(nav.navigationBar),walls] : nil;
    if (state && ![state isEqualToString:_state] && _steps.count < 12) {
        _state = state;
        [_steps addObject:[NSString stringWithFormat:@"%.0fms=%@",(now-_began)*1000,state]];
    }
    if (nav && now-_began < 1) return;
    [_link invalidate]; _link = nil;
    static int told, calm;
    if (told >= 24 || (_steps.count < 4 && _gap < .06 && calm++ >= 3)) return;
    told++;
    PVLog(@"flick: header %@ n=%lu gap=%.0f own=%.0f %@",_opening ? @"open" : @"back",(unsigned long)_steps.count,_gap*1000,(ownTotal-_own)*1000,[_steps componentsJoinedByString:@" "]);
}
@end
void PVXFilmHeader(UINavigationController *nav, BOOL opening) {
    static __weak PVHeaderFilm *running;
    if (!nav || running || !liquidOn()) return;
    PVHeaderFilm *film = [PVHeaderFilm new];
    film.nav = nav; film.opening = opening;
    running = film;
    [film start];                                      // the display link keeps it until it is done
}
static char heldKey;                                   // the chat whose header has been handed to the list already
static void applySearch(UIViewController *vc, PVSurfaceState *state);
UIViewController *PVXChatHeld(UINavigationController *nav) {
    UIViewController *from = PVXChatLeaving(nav);
    return from && objc_getAssociatedObject(nav,&heldKey) == from ? nil : from;
}
// The slide counts as running for almost half a second after the list has come to rest. All that
// time the chat's one long capsule lay over "Tìm kiếm" and its buttons, and then jumped. As soon
// as it is sure that the chat goes, the list's own glass takes its place, all in one go: the
// long capsule leaves only when the others are there.
static void handHeader(UINavigationController *nav, UIViewController *from, int tries) {
    if (!nav || !from || PVXChatLeaving(nav) != from || objc_getAssociatedObject(nav,&heldKey) == from) return;
    objc_setAssociatedObject(nav,&heldKey,from,OBJC_ASSOCIATION_ASSIGN);
    __block BOOL there = NO;
    __block PVSurfaceState *given = nil;
    BOOL glide = PVGlassBarStay(nav.navigationBar);
    unanimated(^{
        for (UIViewController *page in tabs.allObjects) {
            PVSurfaceState *state = objc_getAssociatedObject(page,&rootKey);
            if (!state.glassEnabled || state.updating || !page.viewIfLoaded.window || page.navigationController != nav || !tabPage(page)) continue;
            state.updating = YES;
            applySearch(page,state);
            state.updating = NO;
            if (state.search.superview && !state.search.hidden) { there = YES; given = state; }
        }
        if (glide) PVGlassBarGive(nav.navigationBar,there ? given.search : nil,given.discs);
        if (there) PVGlassChatBar(nav.topViewController);
    });
    static int told;
    if (told++ < 6) PVLog(@"ui: cover header=back ok=%d left=%d",there,tries);
    if (there) return;
    objc_setAssociatedObject(nav,&heldKey,nil,OBJC_ASSOCIATION_ASSIGN);        // its words are not in yet
    if (tries <= 0) return;
    __weak UINavigationController *weak = nav; __weak UIViewController *weakFrom = from;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.06*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ handHeader(weak,weakFrom,tries-1); });
}
UIViewController *PVXChatLeaving(UINavigationController *nav) {
    id<UIViewControllerTransitionCoordinator> slide = nav.transitionCoordinator;
    if (!slide) return nil;
    UIViewController *from = [slide viewControllerForKey:UITransitionContextFromViewControllerKey];
    if (!from || from == nav.topViewController || !chatScreen(from) || chatScreen(nav.topViewController) ||
        [nav.viewControllers containsObject:from]) return nil;
    static char slideKey;
    if (objc_getAssociatedObject(nav,&slideKey) != from) {
        objc_setAssociatedObject(nav,&slideKey,from,OBJC_ASSOCIATION_ASSIGN);
        objc_setAssociatedObject(nav,&heldKey,nil,OBJC_ASSOCIATION_ASSIGN);
        PVXFilmHeader(nav,NO);
        __weak UINavigationController *weak = nav;
        __weak UIViewController *weakFrom = from;
        // Under the finger the chat may still come back: then only once it has been let go for good.
        if (slide.isInteractive) [slide notifyWhenInteractionChangesUsingBlock:^(id<UIViewControllerTransitionCoordinatorContext> context) {
            if (!context.isInteractive && !context.isCancelled) dispatch_async(dispatch_get_main_queue(),^{ handHeader(weak,weakFrom,5); });
        }];
        else dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.1*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ handHeader(weak,weakFrom,5); });
        [slide animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
            dispatch_async(dispatch_get_main_queue(),^{
                UINavigationController *strong = weak;
                if (!strong) return;
                objc_setAssociatedObject(strong,&slideKey,nil,OBJC_ASSOCIATION_ASSIGN);
                objc_setAssociatedObject(strong,&heldKey,nil,OBJC_ASSOCIATION_ASSIGN);
                UIViewController *top = strong.topViewController;
                refreshHeader(top);
                PVGlassChatBar(top);
                if (!top || chatScreen(top)) return;
                PVXApplyAppWallpaper(top);
                for (UIViewController *page in tabs.allObjects)
                    if (page.viewIfLoaded.window && page.navigationController == strong) PVXApplyAppWallpaper(page);
            });
        }];
    }
    return from;
}
static void applySearch(UIViewController *vc, PVSurfaceState *state) {
    if (PVXChatHeld(vc.navigationController)) return;
    // The list is looked at again up to a second after it came back. With the next chat opened by
    // then, it laid its search glass on the chat's header and took the chat's own away: the
    // capsule behind the name was gone for up to a third of a second.
    if (buried(vc)) return;
    CGFloat w = vc.view.bounds.size.width;
    // The capsule goes while words are typed. The field had given its own glass up for it and was
    // left with none, and so were the signs beside it.
    if (PVXSearchIsEditing(vc)) { dropHeader(state); glassSearchField(vc); return; }
    UIView *host = knownSearchBar(vc,state);
    BOOL known = host != nil;
    if (!host) {
        foundWords = nil;
        host = searchHost(vc.view,w,0);
        if (!host && vc.navigationController.topViewController == vc)
            host = searchHost(vc.navigationController.navigationBar,w,0);
        if (host) { state.searchBar = host; state.searchWords = foundWords; state.wordsSeen = CACurrentMediaTime(); }
    }
    if (!host || host.bounds.size.width < 265) { dropHeader(state); dropSearchSigns(vc.view.window); state.searchBar = nil; return; }
    if (known && CACurrentMediaTime()-state.wordsSeen > .01) {
        // Words gone just now: look again once the wait is over.
        __weak UIViewController *weak = vc;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.85*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            UIViewController *page = weak;
            if (page.viewIfLoaded.window) [page.view setNeedsLayout];
        });
    }
    // Stretched by a pull: the glass keeps its place in the row until it settles.
    if (known && host.bounds.size.height > 112 && state.search.superview == host) return;
    if (![host isKindOfClass:UINavigationBar.class]) {
        [state clearPanel:host];
        clearShells(state,host,host.bounds.size.width,0);
    }
    CGFloat width = host.bounds.size.width;
    CGFloat height = MIN(40,host.bounds.size.height-4);
    CGFloat rowY = host.bounds.size.height-height/2-2;
    // One set of glass per header, however many screens share it.
    static char capsuleKey, discsKey;
    if (state.search.superview != host) state.signsSeen = 0;   // fresh on this header: nothing to wait for
    PVPane *capsule = objc_getAssociatedObject(host,&capsuleKey);
    NSMutableArray<PVPane *> *discs = objc_getAssociatedObject(host,&discsKey);
    if (!capsule) {
        capsule = [PVPane new];
        capsule.accessibilityIdentifier = PVHeaderGlassID;
        discs = [NSMutableArray array];
        objc_setAssociatedObject(host,&capsuleKey,capsule,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(host,&discsKey,discs,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSUInteger had = state.discs.count;                  // on the header it was on last
    if (state.search && state.search != capsule) dropHeader(state);
    state.search = capsule;
    state.discs = discs;

    // Keep the native controls and hit areas exactly where the app laid them out.
    // The buttons can sit beside the search field's own box, so look through the whole header.
    UIView *header = host;
    while (header.superview && header.superview.bounds.size.height <= 120 &&
           header.superview.bounds.size.width <= width+1) header = header.superview;
    NSMutableArray<UIControl *> *buttons = [NSMutableArray array];
    headerButtons(header,host,rowY,0,buttons);
    [buttons sortUsingComparator:^NSComparisonResult(UIControl *a, UIControl *b) {
        CGFloat x = CGRectGetMidX([a convertRect:a.bounds toView:host]), y = CGRectGetMidX([b convertRect:b.bounds toView:host]);
        return x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame;
    }];
    NSMutableArray<NSValue *> *signs = [NSMutableArray array];
    CGFloat midY = 0, spacing = 56;
    for (UIControl *button in buttons) {
        CGRect glyph = [button convertRect:PVGlassGlyphRect(button) toView:host];
        CGPoint at = CGPointMake(round(CGRectGetMidX(glyph)*2)/2,round(CGRectGetMidY(glyph)*2)/2);
        if (signs.count) spacing = MIN(spacing,at.x-signs.lastObject.CGPointValue.x);
        midY += at.y;
        [signs addObject:[NSValue valueWithCGPoint:at]];
    }
    // A tab's icons load a moment after its header. Fewer signs than a moment ago is
    // a passing state: wait for it rather than stretch the capsule and shrink it back.
    CFTimeInterval clock = CACurrentMediaTime();
    if (signs.count < MAX(had,discs.count) && capsule.superview != host && PVXChatLeaving(vc.navigationController)) return;
    if (signs.count >= discs.count) state.signsSeen = clock;
    else if (capsule.superview == host && clock-state.signsSeen < .5) {
        __weak UIViewController *weak = vc;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.55*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            UIViewController *page = weak;
            if (page.viewIfLoaded.window) [page.view setNeedsLayout];
        });
        return;
    }
    // Every circle and the capsule share one height and one centre line.
    CGFloat side = MAX(34,MIN(40,spacing-7));
    CGRect field = CGRectMake(8,rowY-height/2,width-16,height);
    if (signs.count) {
        midY = round(midY/signs.count*2)/2;
        CGFloat margin = MAX(8,MIN(12,width-signs.lastObject.CGPointValue.x-side/2));
        CGFloat gap = signs.count > 1 ? MAX(6,MIN(10,spacing-side)) : 8;
        CGFloat end = signs.firstObject.CGPointValue.x-side/2-gap;
        if (end-margin >= 150) field = CGRectMake(margin,midY-side/2,end-margin,side);
        else [signs removeAllObjects];   // no room for separate circles: the one capsule
    }
    PVGlassDropDiscs(header);
    dropSearchSigns(host.window);
    capsule.hidden = NO;
    place(capsule,host,field,field.size.height/2);
    liftBarPane(capsule,host);
    PVGlassNoteHeader(capsule);
    while (discs.count > signs.count) { [discs.lastObject removeFromSuperview]; [discs removeLastObject]; }
    while (discs.count < signs.count) {
        PVPane *disc = [PVPane new];
        disc.accessibilityIdentifier = PVHeaderGlassID;
        [discs addObject:disc];
    }
    for (NSUInteger i = 0; i < signs.count; i++) {
        PVPane *disc = discs[i];
        CGPoint at = signs[i].CGPointValue;
        disc.hidden = NO;
        place(disc,host,CGRectMake(at.x-side/2,midY-side/2,side,side),side/2);
        liftBarPane(disc,host);
        PVGlassNoteHeader(disc);
    }
    for (UIControl *button in buttons) {
        // The button's own grey plate would sit on top of the glass.
        if (button.backgroundColor && neutralFor(button.backgroundColor,button.traitCollection))
            button.backgroundColor = UIColor.clearColor;
        if (!barAccent || ![button isKindOfClass:UIButton.class] || [button.tintColor isEqual:barAccent]) continue;
        UIImage *icon = ((UIButton *)button).currentImage;
        if (icon.isSymbolImage || icon.renderingMode == UIImageRenderingModeAlwaysTemplate) {
            if (![state.tints objectForKey:button] && button.tintColor) [state.tints setObject:button.tintColor forKey:button];
            button.tintColor = barAccent;
        }
    }
    // The capsule is the field's glass now.
    UIView *own = named(host,@"GlobalSearchTextField",4);
    if (own) dropBacking(own);
    UIWindow *window = host.window;
    // A walk through the window: when something changed or twice a second, and never
    // in the middle of a transition, when two screens are up at once.
    static char strayKey;
    BOOL due = CACurrentMediaTime()-[objc_getAssociatedObject(host,&strayKey) doubleValue] > .5;
    if (window && (due || !known) && !vc.transitionCoordinator && !vc.navigationController.transitionCoordinator) {
        objc_setAssociatedObject(host,&strayKey,@(CACurrentMediaTime()),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        int left = 500;
        dropStray(window,window,[host convertRect:field toView:window],host,0,&left);
    }
    [capsule sample:state.sample inWall:state.wall];
}

// Zalo draws its own bar buttons, which leaves an empty system glass button on
// the navigation bar. Over a black header it was invisible.
static BOOL barHasContent(UIView *v, int depth) {
    if (depth > 12 || v.hidden) return NO;
    if (([v isKindOfClass:UILabel.class] && ((UILabel *)v).text.length) ||
        ([v isKindOfClass:UIImageView.class] && ((UIImageView *)v).image) ||
        [NSStringFromClass(v.class) containsString:@"Button"]) return YES;
    for (UIView *sub in v.subviews) if (barHasContent(sub,depth+1)) return YES;
    return NO;
}
static UIView *barPart(UIView *v, NSString *name, int depth) {
    if (depth > 4) return nil;
    for (UIView *sub in v.subviews) {
        if ([NSStringFromClass(sub.class) containsString:name]) return sub;
        UIView *found = barPart(sub,name,depth+1);
        if (found) return found;
    }
    return nil;
}
static UIView *zaloBar(UINavigationBar *bar) {
    for (UIView *v in bar.subviews)
        if (!v.hidden && v.alpha > .05 && [NSStringFromClass(v.class) containsString:@"ZDSNavigationBarContentView"]) return v;
    return nil;
}
/// Zalo draws its own button at the leading edge (back, or the tab's own).
static BOOL leadingButton(UIView *v, UIView *bar, int depth) {
    if (depth > 4 || v.hidden || v.alpha < .05) return NO;
    if ([v isKindOfClass:UIControl.class] && v.bounds.size.width > 20)
        return CGRectGetMaxX([v convertRect:v.bounds toView:bar]) < 100;
    for (UIView *sub in v.subviews) if (leadingButton(sub,bar,depth+1)) return YES;
    return NO;
}
void PVXTidyNavBar(UINavigationBar *bar) {
    static char hidKey;
    UIView *platter = barPart(bar,@"NavigationBarPlatterContainer",0);
    if (!platter) return;
    UINavigationController *nav = nil;
    for (UIResponder *r = bar.nextResponder; r && !nav; r = r.nextResponder)
        if ([r isKindOfClass:UINavigationController.class]) nav = (id)r;
    // The system's own buttons sit under Zalo's header. With that header clear
    // they show through as a second, off-centre glass circle. Hide them where
    // Zalo draws its button, or on a tab's first screen with nothing in them.
    UIView *own = zaloBar(bar);
    BOOL empty = [prefs() boolForKey:@"pvx.appwall"] && own && (leadingButton(own,bar,0) ||
        (nav.tabBarController && nav.parentViewController == nav.tabBarController &&
         nav.viewControllers.count == 1 && !barHasContent(platter,0)));
    BOOL ours = objc_getAssociatedObject(platter,&hidKey) != nil;
    if (empty && !platter.hidden) {
        objc_setAssociatedObject(platter,&hidKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        platter.hidden = YES;
    } else if (!empty && ours) {
        objc_setAssociatedObject(platter,&hidKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        platter.hidden = NO;
    }
}
static void pvMakeNavBarClear(UINavigationBar *navBar) {
    if (!navBar) return;
    static char kNavClearedKey;
    CGColorRef tone = navBar.standardAppearance.backgroundColor.CGColor;
    BOOL restyled = tone && CGColorGetAlpha(tone) > .05;
    if (!objc_getAssociatedObject(navBar, &kNavClearedKey) || restyled) {
        objc_setAssociatedObject(navBar, &kNavClearedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UINavigationBarAppearance *app = [UINavigationBarAppearance new];
        [app configureWithTransparentBackground];
        app.shadowColor = UIColor.clearColor;
        navBar.standardAppearance = app;
        navBar.scrollEdgeAppearance = app;
        navBar.compactAppearance = app;
        navBar.translucent = YES;
    }
    if (neutralFor(navBar.backgroundColor, navBar.traitCollection)) {
        navBar.backgroundColor = UIColor.clearColor;
        navBar.opaque = NO;
    }
    for (UIView *sub in navBar.subviews) {
        NSString *cls = NSStringFromClass(sub.class);
        if ([cls containsString:@"BarBackground"] || [cls containsString:@"Background"]) {
            if (neutralFor(sub.backgroundColor, sub.traitCollection)) {
                sub.backgroundColor = UIColor.clearColor;
                sub.opaque = NO;
            }
            for (UIView *child in sub.subviews) {
                if ([child isKindOfClass:UIVisualEffectView.class] && child.bounds.size.width >= navBar.bounds.size.width * .7) {
                    child.hidden = YES;
                } else if (![child isKindOfClass:UIControl.class] && ![child isKindOfClass:UILabel.class] &&
                           neutralFor(child.backgroundColor, child.traitCollection)) {
                    child.backgroundColor = UIColor.clearColor;
                    child.opaque = NO;
                }
            }
        }
    }
}
static PVWallSlice *coverIn(UIView *host) {
    for (UIView *v in host.subviews) if ([v isKindOfClass:PVWallSlice.class]) return (id)v;
    return nil;
}
// Zalo lays its search screen over the tab page and relies on a solid
// background to hide it. That screen gets its own copy of the wallpaper.
static BOOL searchScreen(UIViewController *vc) {
    NSString *name = [NSStringFromClass(vc.class) componentsSeparatedByString:@"."].lastObject;
    if (![name containsString:@"GlobalSearch"] || [name hasPrefix:@"PV"] || [vc isKindOfClass:UINavigationController.class]) return NO;
    if (vc.parentViewController == vc.tabBarController && vc.tabBarController) return NO;
    if (vc.navigationController.viewControllers.firstObject == vc) return NO;
    UIView *root = vc.viewIfLoaded;
    CGSize screen = root.window ? root.window.bounds.size : UIScreen.mainScreen.bounds.size;
    return root && root.bounds.size.width >= screen.width*.9 && root.bounds.size.height >= screen.height*.5;
}
// Zalo paints search and pushed screens (and the header above them) solid again
// whenever it builds or reloads rows, so clear those backings after each layout.
static char repaintKey, repaintPendingKey;
static NSHashTable<UIView *> *repaintRoots;
static int repaintDeep = 14;      // the results of a search lie deeper, in Zalo's own server-drawn pages
static void repaintTree(PVSurfaceState *s, UIView *host, CGFloat width, int depth) {
    if (depth > repaintDeep) return;
    for (UIView *v in host.subviews) {
        if (v.hidden || [v isKindOfClass:PVWallSlice.class] || [v isKindOfClass:PVPane.class] ||
            [v isKindOfClass:UIControl.class] ||
            [v isKindOfClass:UILabel.class] || [v isKindOfClass:UIImageView.class] ||
            [v isKindOfClass:UIVisualEffectView.class] || [v isKindOfClass:UITextView.class]) continue;
        NSString *low = NSStringFromClass(v.class).lowercaseString;
        if ([low containsString:@"popup"] || [low containsString:@"popover"] || [low containsString:@"sheet"] ||
            [low containsString:@"toast"] || popupName(low) || [low containsString:@"alert"]) continue;
        if (([host isKindOfClass:UITableViewCell.class] && v == ((UITableViewCell *)host).selectedBackgroundView)) continue;
        if (listOverlay(v)) continue;
        if ([v isKindOfClass:UITableViewCell.class] || [v isKindOfClass:UICollectionViewCell.class]) {
            UIBackgroundConfiguration *config = [(id)v backgroundConfiguration];
            if (config && !config.customView && !config.image && neutral(config.backgroundColor)) {
                if (![s.configs objectForKey:v]) [s.configs setObject:[config copy] forKey:v];
                UIBackgroundConfiguration *copy = [config copy];
                copy.backgroundColor = UIColor.clearColor;
                [(id)v setBackgroundConfiguration:copy];
            }
        }
        if (v.bounds.size.width >= width*.78 && v.bounds.size.height >= 4) [s clearPanel:v];
        repaintTree(s,v,width,depth+1);
    }
}
static void repaint(UIView *root) {
    PVSurfaceState *s = objc_getAssociatedObject(root,&repaintKey);
    if (!s) {
        s = [PVSurfaceState new];
        objc_setAssociatedObject(root,&repaintKey,s,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!repaintRoots) repaintRoots = NSHashTable.weakObjectsHashTable;
        [repaintRoots addObject:root];
    }
    s.nextShell = CACurrentMediaTime() + .1;
    [s clearPanel:root];
    repaintDeep = root == searchUp.viewIfLoaded ? 26 : 14;
    repaintTree(s,root,root.bounds.size.width,0);
    repaintDeep = 14;
}
static void repaintSoon(UIView *root) {
    if (objc_getAssociatedObject(root,&repaintPendingKey)) return;
    objc_setAssociatedObject(root,&repaintPendingKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weak = root;
    for (NSNumber *delay in @[@0.05,@0.2,@0.5,@1.0])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(delay.doubleValue*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            UIView *view = weak;
            if (!view) return;
            if (delay.doubleValue >= 1.0) objc_setAssociatedObject(view,&repaintPendingKey,nil,OBJC_ASSOCIATION_ASSIGN);
            if (view.window && [prefs() boolForKey:@"pvx.appwall"]) unanimated(^{ repaint(view); });
        });
}
// The settings search lays its hint and magnifier over the settings rows. With
// see-through rows both showed at once, so the rows step aside while it is up.
void PVXSettingsSearch(UIViewController *vc, BOOL searching) {
    static NSHashTable<UIView *> *aside;
    if (!aside) aside = NSHashTable.weakObjectsHashTable;
    if (!searching) {
        for (UIView *v in aside.allObjects) v.alpha = 1;
        [aside removeAllObjects];
        return;
    }
    if (liquidOn()) glassSearchField(vc);
    if (![vc respondsToSelector:@selector(tableView)]) return;
    UITableView *table = [(UITableViewController *)vc tableView];
    if (![table isKindOfClass:UITableView.class]) return;
    for (UIView *v in table.subviews)
        if (([v isKindOfClass:UITableViewCell.class] || [v isKindOfClass:UITableViewHeaderFooterView.class] ||
             v == table.tableHeaderView || v == table.tableFooterView) && !v.hidden && v.alpha > .99) {
            v.alpha = 0;
            [aside addObject:v];
        }
}
static void coverSearch(UIViewController *vc) {
    searchUp = vc;
    // The page with the results is put in place while words are typed, without another layout of
    // the search page around it: it stood there in Zalo's solid grey.
    static dispatch_once_t once;
    dispatch_once(&once,^{
        [NSNotificationCenter.defaultCenter addObserverForName:UITextFieldTextDidChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
            UIView *root = searchUp.viewIfLoaded;
            if (root.window && appWallOn()) repaintSoon(root);
        }];
    });
    if (![prefs() boolForKey:@"pvx.appwall"]) return;
    if (!appImage) appImage = wallImage(PVXAppWallURL());
    if (!appImage) return;
    for (UIViewController *outer = vc.parentViewController; outer; outer = outer.parentViewController)
        if (searchScreen(outer)) return;
    UIView *root = vc.view;
    UIView *current = isList(root) ? [(id)root backgroundView] : nil;
    PVWallSlice *cover = isList(root) ? ([current isKindOfClass:PVWallSlice.class] ? (id)current : nil) : coverIn(root);
    if (!cover) {
        if (current && !plainEmptyView(current)) return;
        cover = [[PVWallSlice alloc] initWithPicture:appImage soften:1];
        if (!covers) covers = NSHashTable.weakObjectsHashTable;
        [covers addObject:cover]; watchCovers();
        [UIView performWithoutAnimation:^{
            if (isList(root)) {
                cover.original = current;
                [(id)root setBackgroundView:cover];
            } else {
                cover.frame = root.bounds;
                cover.autoresizingMask = UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
                [root insertSubview:cover atIndex:0];
            }
        }];
        PVLog(@"ui: cover search=%@", NSStringFromClass(vc.class));
    }
    if (!isList(root)) lowest(cover,root);
    cover.hushed = YES;
    [cover align];
    repaint(root);
    repaintSoon(root);
    glassSearchField(vc);
}
static BOOL pvBlockedVC(UIViewController *vc);
static BOOL pushedScreen(UIViewController *vc) {
    UINavigationController *nav = vc.navigationController;
    if (!nav || vc.parentViewController != nav || pvBlockedVC(vc)) return NO;
    NSString *low = NSStringFromClass(vc.class).lowercaseString;
    // A settings page is a list of options even when its name says call or story
    // (Cuộc gọi, Nhật ký/Tường nhà); the words below mean the screens themselves.
    if ([low containsString:@"setting"]) return YES;
    for (NSString *word in @[@"call",@"web",@"video",@"scan",@"miniapp",@"livestream",@"map",@"record",@"story",@"crop",@"draw"])
        if ([low containsString:word]) return NO;
    return YES;
}
static UIViewController *hostFor(UIViewController *vc) {
    if (vc.tabBarController) return vc.tabBarController;
    UIViewController *root = vc.viewIfLoaded.window.rootViewController;
    if ([root isKindOfClass:UITabBarController.class] && [vc.view isDescendantOfView:root.view]) return root;
    return vc.navigationController ?: vc;
}
static BOOL holdsChat(UIView *v, int depth) {
    NSString *name = NSStringFromClass(v.class);
    if ([name isEqualToString:@"ZXCollectionView"] || [name hasPrefix:@"KBChat"]) return YES;
    if (depth > 6) return NO;
    for (UIView *sub in v.subviews) if (holdsChat(sub,depth+1)) return YES;
    return NO;
}
// One full-screen, solid copy of the wallpaper behind the screen, so it shows
// edge to edge and still hides the screen underneath during a push.
static void coverPushed(UIViewController *vc) {
    if (![prefs() boolForKey:@"pvx.appwall"]) return;
    UIView *root = vc.view;
    CGSize screen = root.window ? root.window.bounds.size : UIScreen.mainScreen.bounds.size;
    if (root.bounds.size.width < screen.width*.9 || root.bounds.size.height < screen.height*.5) return;
    BOOL video = [NSFileManager.defaultManager fileExistsAtPath:PVXAppWallVideoURL().path];
    if (!appImage) appImage = wallImage(PVXAppWallURL());
    if ((!appImage && !video) || !ensureSharedWall(hostFor(vc),appImage,video)) return;
    PVSurfaceState *s = objc_getAssociatedObject(vc,&rootKey);
    if (s && s.root != root) { [s reset]; s = nil; }
    if (!s) {
        s = [PVSurfaceState new]; s.root = root;
        objc_setAssociatedObject(vc,&rootKey,s,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!tabs) { tabs = NSHashTable.weakObjectsHashTable; watchSearch(); }
        [tabs addObject:vc];
        PVLog(@"ui: cover pushed=%@", NSStringFromClass(vc.class));
    }
    UIView *current = isList(root) ? [(id)root backgroundView] : nil;
    if (!s.wall && (!current || plainEmptyView(current))) {
        s.wall = [[PVWallSlice alloc] initWithPicture:appImage soften:1];
        if (isList(root)) { s.previous = current; [(id)root setBackgroundView:s.wall]; }
    }
    if (s.wall && !isList(root)) {
        if (s.wall.superview != root) [root insertSubview:s.wall atIndex:0];
        else lowest(s.wall,root);
        if (!CGRectEqualToRect(s.wall.frame,root.bounds)) s.wall.frame = root.bounds;
    }
    [(PVWallSlice *)s.wall align];
    [s clearPanel:root];
    if (vc.navigationController.topViewController == vc) pvMakeNavBarClear(vc.navigationController.navigationBar);
    CFTimeInterval now = CACurrentMediaTime();
    if (now >= s.nextShell) {
        s.nextShell = now + .2;
        // In a chat only the wide containers around the messages are cleared,
        // never the bubbles.
        if (holdsChat(root,0)) clearShells(s,root,root.bounds.size.width,0);
        else deepClear(s,root,root.bounds.size.width,0);
    }
    if (!holdsChat(root,0)) { repaint(root); repaintSoon(root); }
}

static void repaintPass(UIScrollView *sv) {
    for (UIView *root in repaintRoots) {
        if (root.window != sv.window || !sv.window || ![sv isDescendantOfView:root]) continue;
        PVSurfaceState *s = objc_getAssociatedObject(root,&repaintKey);
        if (!appWallOn()) continue;
        if (CACurrentMediaTime() >= s.nextShell) repaint(root);
        else repaintSoon(root);
    }
}
// Zalo's header backdrop gets its own copy of the wallpaper: it then matches the
// screen, hides rows scrolling under it, and cannot flash solid.
static char headerColorKey;
static BOOL chatScreen(UIViewController *vc) {
    Class base = NSClassFromString(@"BaseChatTVC");
    return [chats containsObject:vc] || (base && [vc isKindOfClass:base]);
}
// The bar this header is part of stands on a tab's own page, not on one opened from it.
static BOOL onTabPage(UIView *view) {
    for (UIResponder *r = view.nextResponder; r; r = r.nextResponder)
        if ([r isKindOfClass:UINavigationController.class]) return tabPage(((UINavigationController *)r).topViewController);
    return NO;
}
// Which picture the header gets: 0 none, 1 the app's, 2 the chat's own. A chat
// lets messages scroll under its header, so it is covered whatever Zalo asks for.
static int headerKind(UIView *view, BOOL solid) {
    UIViewController *top = nil;
    for (UIResponder *r = view.nextResponder; r && !top; r = r.nextResponder)
        if ([r isKindOfClass:UINavigationController.class])
            top = PVXChatLeaving((UINavigationController *)r) ?: ((UINavigationController *)r).topViewController;
    if (!top) return 0;
    BOOL app = [prefs() boolForKey:@"pvx.appwall"];
    if (chatScreen(top)) return ownChatWall() ? 2 : (app ? 1 : 0);
    // Elsewhere only a solid header is replaced: a profile's cover photo stays.
    return app && solid && ([tabs containsObject:top] || screenEligible(top) || pushedScreen(top) || searchScreen(top)) ? 1 : 0;
}
// The slice is on top of Zalo's header background, with only the chat capsule above it.
static BOOL sliceOnTop(UIView *view, UIView *cover) {
    NSArray<UIView *> *subs = view.subviews;
    NSUInteger n = subs.count;
    if (!n) return NO;
    if (subs[n-1] == cover) return YES;
    return n >= 2 && subs[n-2] == cover && [subs[n-1].accessibilityIdentifier isEqualToString:@"PVChatHeaderGlass"];
}
static void headerCover(UIView *view, int kind) {
    PVWallSlice *cover = coverIn(view);
    BOOL own = kind == 2;
    if (cover && kind && cover.chatOnly != own) { [cover removeFromSuperview]; cover = nil; }
    if (own && !chatImage) chatImage = wallImage(PVXWallURL());
    if (kind == 1 && !appImage) appImage = wallImage(PVXAppWallURL());
    UIImage *picture = own ? chatImage : appImage;
    if (!kind || !picture) {
        if (cover && !cover.hidden) { cover.hidden = YES; [cover displayVideo:nil]; }
        return;
    }
    if (!cover) {
        cover = [[PVWallSlice alloc] initWithPicture:picture soften:own ? 2 : 1];
        cover.chatOnly = own;
        cover.header = YES;
        cover.frame = view.bounds;
        cover.autoresizingMask = UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
        if (!covers) covers = NSHashTable.weakObjectsHashTable;
        [covers addObject:cover]; watchCovers();
        [UIView performWithoutAnimation:^{ [view insertSubview:cover atIndex:0]; }];
    }
    if (cover.hidden) cover.hidden = NO;
    [cover align];
    if (!sliceOnTop(view,cover) && [NSStringFromClass(view.class) containsString:@"NavigationBarBackgroundView"])
        [view bringSubviewToFront:cover];
}
// Zalo's colour is passed on untouched under our copy, since its pages decide
// where to start from it.
// Zalo's light-theme header: its blue, plain or as a painted gradient.
static BOOL zaloBlue(UIColor *color, UITraitCollection *traits) {
    if (!color) return NO;
    UIColor *c = [color resolvedColorWithTraitCollection:traits];
    CGColorRef raw = c.CGColor;
    if (raw && CGColorGetPattern(raw)) return CGColorGetAlpha(raw) > .45;
    CGFloat r=0,g=0,b=0,a=0;
    return [c getRed:&r green:&g blue:&b alpha:&a] && a>.45 && r<.35 && b>.75 && b-r>.5;
}
// Zalo adds its own background after asking for the colour: stay above it.
void PVXHeaderLayout(UIView *view) {
    PVWallSlice *cover = coverIn(view);
    if (cover && !cover.hidden) {
        [cover align];
        if (!sliceOnTop(view,cover)) [view bringSubviewToFront:cover];
    }
    PVGlassReorderHeader(view);   // after the slice, so the chat capsule stays on top of it
}
// The search page that is up. Zalo does not hang it on the tab's page, so it is remembered
// from when it was dressed instead of looked for among the pages.
static CFTimeInterval searchSoon;
// On its way in, not yet on the page: Zalo has cleared the header by now, and 3.35.99 still took the
// picture away in that gap when the search was opened a second time.
void PVXSearchComing(void) { searchSoon = CACurrentMediaTime(); }
static BOOL searchOver(UIView *header) {
    if (CACurrentMediaTime()-searchSoon < 1) return header.window != nil;
    UIView *root = searchUp.viewIfLoaded;
    return root.window && root.window == header.window && !root.hidden && root.alpha > .05;
}
static BOOL listTab(UIView *header) {
    if (!appWallOn()) return NO;
    UIViewController *top = nil;
    for (UIResponder *r = header.nextResponder; r && !top; r = r.nextResponder)
        if ([r isKindOfClass:UINavigationController.class]) top = ((UINavigationController *)r).topViewController;
    if ([top isKindOfClass:UITabBarController.class]) top = ((UITabBarController *)top).selectedViewController;
    if ([top isKindOfClass:UINavigationController.class]) top = ((UINavigationController *)top).topViewController;
    NSString *name = NSStringFromClass(top.class);
    return [name isEqualToString:@"InboxViewController"] || [name hasPrefix:@"NewContactTab"];
}
static char headerWaitKey;
static void headerWait(UIView *view, double wait) {
    objc_setAssociatedObject(view,&headerWaitKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weak = view;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(wait*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        UIView *header = weak;
        if (!header) return;
        objc_setAssociatedObject(header,&headerWaitKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UIColor *now = objc_getAssociatedObject(header,&headerColorKey);
        if (headerKind(header, zaloBlue(now,header.traitCollection) || (now && neutralFor(now,header.traitCollection)))) return;
        // Opening and closing a search Zalo clears the header and paints it again, twice over: the
        // picture went, came and went within a second. It stays for as long as the search is open.
        // Once more after it has closed: the header is painted a moment later.
        static char searchedKey;
        BOOL open = header.window && appWallOn() && searchOver(header), was = [objc_getAssociatedObject(header,&searchedKey) boolValue];
        objc_setAssociatedObject(header,&searchedKey,open ? @YES : nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (open || (was && header.window && appWallOn())) { headerWait(header,.7); return; }
        // Tin nhắn and Danh bạ have nothing of their own under the header. Zalo clears it there for a
        // second after the start, and the first chat opened brought the picture back: on, off, on.
        if (header.window && listTab(header)) return;
        unanimated(^{ headerCover(header,0); coverIn(header).shaded = NO; PVGlassReorderHeader(header); });
    });
}
UIColor *PVXHeaderColor(UIView *view, UIColor *color) {
    objc_setAssociatedObject(view,&headerColorKey,color,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    BOOL blue = zaloBlue(color,view.traitCollection);
    int kind = headerKind(view, blue || (color && neutralFor(color,view.traitCollection)));
    // From one screen to the next Zalo clears its header and paints it again a moment later. The
    // picture went and came with that, up to four times in a tenth of a second. It leaves only
    // when the header is still without a colour after that. A change of tab keeps the phone busy
    // for a quarter of a second, longer than the short wait: the picture still blinked there. A
    // page opened from a tab may show a photo under its header, so the wait stays short for it.
    PVWallSlice *there = coverIn(view);
    if (!kind && there && !there.hidden && view.window) {
        if (!objc_getAssociatedObject(view,&headerWaitKey)) headerWait(view,onTabPage(view) ? .7 : .15);
        return color;
    }
    unanimated(^{
        headerCover(view,kind);
        coverIn(view).shaded = blue;
        PVGlassReorderHeader(view);
    });
    static BOOL said;
    if (blue && kind && !said) { said = YES; PVLog(@"ui: cover header=blue"); }
    return color;
}
UIColor *PVXHeaderWanted(UIView *view) {
    return objc_getAssociatedObject(view,&headerColorKey) ?: view.backgroundColor;
}
// The screen on top changed: decide the header again from Zalo's own colour.
// The hairline under Zalo's header, which the list glass now ends at by itself.
static void headerLines(UIViewController *vc) {
    if (!liquidOn() || !appWallOn()) return;
    UIView *nav = vc.navigationController.viewIfLoaded;
    CGFloat width = nav.bounds.size.width;
    for (UIView *v in nav.subviews)
        if ((kindOf(v) & PVKindHeadBack) || [v isKindOfClass:UINavigationBar.class]) {
            rowLines(v,width,3);
            for (UIView *sub in v.subviews)
                if ((kindOf(sub) & PVKindHeadBack) || [NSStringFromClass(sub.class) containsString:@"BarBackground"]) rowLines(sub,width,2);
        }
}
static void refreshHeader(UIViewController *vc) {
    headerLines(vc);
    for (UIView *v in vc.navigationController.viewIfLoaded.subviews)
        if ([NSStringFromClass(v.class) containsString:@"NavigationBarBackgroundView"])
            v.backgroundColor = PVXHeaderWanted(v);
}

// The message list is a collection view of Zalo's own, not a table. The cover
// goes right behind it, in the view that also holds the input bar.
static char chatCoverKey, chatStateKey;
static NSHashTable<UIView *> *chatCovers;
static NSHashTable<UITableView *> *ownTables;
static void chatCover(UIScrollView *sv) {
    static Class type; static dispatch_once_t once;
    dispatch_once(&once,^{ type = NSClassFromString(@"ZXCollectionView"); });
    if (!type || ![sv isKindOfClass:type] || !sv.window) return;
    UIView *body = sv.superview;
    CGSize screen = sv.window.bounds.size;
    if (!body || body.bounds.size.width < screen.width*.9 || sv.bounds.size.height < screen.height*.3) return;
    BOOL own = ownChatWall();
    if (!own && ![prefs() boolForKey:@"pvx.appwall"]) return;
    UIImageView *cover = nil;
    for (UIView *v in body.subviews) if (objc_getAssociatedObject(v,&chatCoverKey)) { cover = (id)v; break; }
    UINavigationController *nav = nil;
    for (UIResponder *r = sv.nextResponder; r && !nav; r = r.nextResponder)
        if ([r isKindOfClass:UINavigationController.class]) nav = (id)r;
    if (!cover) {
        NSURL *file = own ? PVXWallVideoURL() : PVXAppWallVideoURL();
        BOOL video = [NSFileManager.defaultManager fileExistsAtPath:file.path];
        if (own && !chatImage) chatImage = wallImage(PVXWallURL());
        if (!own && !appImage) appImage = wallImage(PVXAppWallURL());
        UIImage *picture = own ? chatImage : appImage;
        if (!picture && !video) return;
        NSInteger dim = own ? 2 : 1;
        if (own) cover = backdrop(picture,video ? file : nil,dim);
        else {
            UIViewController *root = sv.window.rootViewController;
            if ([root isKindOfClass:UITabBarController.class]) ensureSharedWall(root,picture,video);
            cover = [[PVWallSlice alloc] initWithPicture:picture soften:dim];
        }
        objc_setAssociatedObject(cover,&chatCoverKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!chatCovers) chatCovers = NSHashTable.weakObjectsHashTable;
        [chatCovers addObject:cover];
        [body insertSubview:cover belowSubview:sv];
        PVLog(@"ui: cover chat=%@ own=%d video=%d", NSStringFromClass(body.class), own, video);
    }
    if ([body.subviews indexOfObject:cover] > [body.subviews indexOfObject:sv]) [body insertSubview:cover belowSubview:sv];
    // The message area starts under the header; reach up to the top of the
    // screen so header and messages share one picture.
    CGFloat top = MIN(220,MAX(0,[body convertPoint:body.bounds.origin toView:nil].y));
    CGRect full = CGRectMake(body.bounds.origin.x,body.bounds.origin.y-top,body.bounds.size.width,
        MAX(screen.height,top+body.bounds.size.height));
    if (!CGRectEqualToRect(cover.frame,full)) cover.frame = full;
    if ([cover isKindOfClass:PVWallSlice.class]) [(PVWallSlice *)cover align];
    else if (nav.topViewController && chatScreen(nav.topViewController) && [sv isDescendantOfView:nav.topViewController.viewIfLoaded])
        bindChatPlayer(nav.topViewController,cover);
    PVSurfaceState *s = objc_getAssociatedObject(body,&chatStateKey);
    if (!s) {
        s = [PVSurfaceState new];
        objc_setAssociatedObject(body,&chatStateKey,s,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CFTimeInterval now = CACurrentMediaTime();
    if (now < s.nextShell && s.passCount == body.subviews.count) return;
    s.nextShell = now + 1.0/15.0; s.passCount = body.subviews.count;
    [s clearPanel:body];
    for (UIView *part in body.subviews) {
        if (part == sv || part == cover) continue;
        // Leave the input bar, its children and its touch geometry to the chat controller.
        if ([NSStringFromClass(part.class) hasPrefix:@"KB"] || PVComposerOwnsSurface(part)) continue;
        BOOL strip = part.bounds.size.width >= screen.width*.9 && part.bounds.size.height >= 30 && part.bounds.size.height <= 60;
        if (!strip) continue;
        CGFloat y = [part convertPoint:part.bounds.origin toView:nil].y;
        if (y >= 80 && y <= 180) {
            [s clearPanel:part];
            headerCover(part,own ? 2 : 1);
        }
    }
    if (nav) pvMakeNavBarClear(nav.navigationBar);
}

static void armFilms(void) {
    for (UIViewController *host in hosts) {
        UIImageView *wall = sharedWall(host);
        if ([wall isKindOfClass:PVLoopWallView.class]) [(PVLoopWallView *)wall armFrames];
    }
    for (UIView *wall in chatCovers)
        if ([wall isKindOfClass:PVLoopWallView.class]) [(PVLoopWallView *)wall armFrames];
}
static void resumeWalls(void) {
    for (UIViewController *host in hosts) {
        UIImageView *wall = sharedWall(host);
        if ([wall isKindOfClass:PVLoopWallView.class]) [(PVLoopWallView *)wall resume];
    }
    for (UIView *wall in chatCovers)
        if ([wall isKindOfClass:PVLoopWallView.class]) [(PVLoopWallView *)wall resume];
    for (PVWallSlice *cover in covers.allObjects)
        if (cover.window && !cover.hidden) [cover align];
}

// The mod's own settings screens: the same wallpaper, with see-through cells.
// Runs on every layout of the table, so it must change nothing the second time.
// Zalỏ's own pages: one piece of glass per group, as in iOS Settings. A pane for every
// row made a column of loose pills that was hard to read over a busy picture.
static char ownPanesKey;
static void tintOwn(UITableView *table) {
    static UIColor *fill; static dispatch_once_t once;
    dispatch_once(&once,^{
        fill = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
            return [[UIColor.secondarySystemGroupedBackgroundColor resolvedColorWithTraitCollection:t] colorWithAlphaComponent:.72];
        }];
    });
    BOOL glass = liquidOn();
    NSMutableDictionary<NSNumber *, PVPane *> *panes = objc_getAssociatedObject(table,&ownPanesKey);
    if (!panes) {
        panes = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(table,&ownPanesKey,panes,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSMutableSet *seen = [NSMutableSet set];
    for (UITableViewCell *cell in table.visibleCells) {
        UIColor *want = glass ? UIColor.clearColor : fill;
        if (cell.backgroundColor != want) cell.backgroundColor = want;
        if (!glass) continue;
        NSIndexPath *ip = [table indexPathForCell:cell];
        if (!ip || [seen containsObject:@(ip.section)]) continue;
        [seen addObject:@(ip.section)];
        NSInteger rows = [table numberOfRowsInSection:ip.section];
        if (rows < 1) continue;
        CGRect first = [table rectForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:ip.section]];
        CGRect last = [table rectForRowAtIndexPath:[NSIndexPath indexPathForRow:rows-1 inSection:ip.section]];
        CGFloat top = CGRectGetMinY(first), bottom = CGRectGetMaxY(last);
        // A long list only needs glass where it can be seen.
        if (bottom-top > 2200) {
            top = MAX(top,CGRectGetMinY(table.bounds)-400);
            bottom = MIN(bottom,CGRectGetMaxY(table.bounds)+400);
        }
        // iOS 26 lays its rows out from edge to edge and moves only what is in them.
        CGFloat x = cell.frame.origin.x, inner = cell.contentView.frame.origin.x;
        if (x < 8) x = !table.editing && inner >= 8 && inner <= 30 ? inner : PVPageInset(table);
        CGFloat w = table.bounds.size.width-2*x;
        PVPane *pane = panes[@(ip.section)];
        if (!pane) {
            pane = [PVPane new];
            [pane useGlass];
            pane.layer.cornerRadius = 22;
            pane.layer.zPosition = -1;
            panes[@(ip.section)] = pane;
        }
        if (pane.superview != table) [table insertSubview:pane atIndex:0];
        CGRect frame = CGRectMake(x,top,w,bottom-top);
        if (!CGRectEqualToRect(pane.frame,frame)) pane.frame = frame;
        pane.hidden = NO;
        [pane dense];
    }
    table.backgroundView.layer.zPosition = -2;
    for (NSNumber *section in panes) if (![seen containsObject:section]) panes[section].hidden = YES;
}
static void coverOwn(UITableViewController *vc) {
    if (![prefs() boolForKey:@"pvx.appwall"] || !vc.navigationController) return;
    UITableView *table = vc.tableView;
    UIView *current = table.backgroundView;
    if (current && ![current isKindOfClass:PVWallSlice.class]) return;
    BOOL video = [NSFileManager.defaultManager fileExistsAtPath:PVXAppWallVideoURL().path];
    if (!appImage) appImage = wallImage(PVXAppWallURL());
    if ((!appImage && !video) || !ensureSharedWall(hostFor(vc),appImage,video)) return;
    if (!current) {
        PVWallSlice *slice = [[PVWallSlice alloc] initWithPicture:appImage soften:1];
        slice.hushed = YES;   // a settings page is for reading
        table.backgroundView = slice;
        current = slice;
    }
    table.backgroundColor = UIColor.clearColor;
    objc_setAssociatedObject(table,&ownKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!ownTables) ownTables = NSHashTable.weakObjectsHashTable;
    [ownTables addObject:table];
    [(PVWallSlice *)current align];
    pvMakeNavBarClear(vc.navigationController.navigationBar);
    tintOwn(table);
}
// A glass backing kept behind one fixed field or row.
static PVPane *backing(UIView *host, CGRect frame, CGFloat radius, BOOL real) {
    PVPane *pane = objc_getAssociatedObject(host,&backingKey);
    if (!pane) {
        pane = [PVPane new];
        objc_setAssociatedObject(host,&backingKey,pane,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (real) [pane useGlass];
    radius = lsRadius(radius,frame.size);
    CGFloat deep = paneDepth(host);
    if (pane.layer.zPosition != deep) pane.layer.zPosition = deep;
    if (pane.superview != host) [host insertSubview:pane atIndex:0];
    else if (deep >= 0) lowest(pane,host);
    if (!CGRectEqualToRect(pane.frame,frame)) pane.frame = frame;
    if (pane.layer.cornerRadius != radius) pane.layer.cornerRadius = radius;
    pane.hidden = NO;
    return pane;
}
// Flat dark chips and fields on the profile and the timeline composer.
static BOOL flatFill(UIView *v) {
    UIColor *color = v.backgroundColor;
    if (!color && v.layer.backgroundColor) color = [UIColor colorWithCGColor:v.layer.backgroundColor];
    return color && CGColorGetAlpha([color resolvedColorWithTraitCollection:v.traitCollection].CGColor) > .5 &&
        neutralFor(color,v.traitCollection);
}
static UIView *named(UIView *v, NSString *name, int depth);
static void glassChips(UIView *v, int depth) {
    if (depth > 8 || v.hidden || [v isKindOfClass:PVPane.class] || [v isKindOfClass:UILabel.class] ||
        [NSStringFromClass(v.class) containsString:@"GlobalSearchTextField"] ||
        [v isKindOfClass:UIImageView.class] || [v isKindOfClass:UIVisualEffectView.class]) return;
    CGSize size = v.bounds.size;
    BOOL has = objc_getAssociatedObject(v,&backingKey) != nil;
    if (size.height >= 28 && size.height <= 60 && size.width >= 60) {
        BOOL flat = flatFill(v);
        CGFloat radius = MAX(v.layer.cornerRadius,10);
        if (flat) {
            v.backgroundColor = UIColor.clearColor;
            v.layer.backgroundColor = nil;
            v.opaque = NO;
        }
        // A wide field already sits on its card's glass; a chip gets its own.
        if (has || (flat && size.width <= 230)) { backing(v,v.bounds,radius,YES); PVInkTree(v); PVInkLater(v); }
    }
    for (UIView *sub in v.subviews) glassChips(sub,depth+1);
}
static BOOL wallGlass(UIView *v) {
    return v.window && liquidOn() && [prefs() boolForKey:@"pvx.appwall"] && [prefs() boolForKey:PVGlassHeaderKey] && NSClassFromString(@"UIGlassEffect");
}
// A holiday dresses these in a colour of its own, and only grey ones were known as chips.
void PVXHintChip(UIView *chip) {
    static char hueKey;
    if (!wallGlass(chip) || chip.bounds.size.height < 20 || chip.bounds.size.width < 40) return;
    unanimated(^{
        UIColor *fill = chip.backgroundColor;
        if (!fill && chip.layer.backgroundColor) fill = [UIColor colorWithCGColor:chip.layer.backgroundColor];
        CGFloat r=0,g=0,b=0,a=0;
        if (fill && [[fill resolvedColorWithTraitCollection:chip.traitCollection] getRed:&r green:&g blue:&b alpha:&a] && a > .05)
            objc_setAssociatedObject(chip,&hueKey,MAX(r,MAX(g,b))-MIN(r,MIN(g,b)) > .08 ? [UIColor colorWithRed:r green:g blue:b alpha:.34] : nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if ([chip isKindOfClass:UIButton.class] && [(UIButton *)chip backgroundImageForState:UIControlStateNormal]) [(UIButton *)chip setBackgroundImage:nil forState:UIControlStateNormal];
        chip.backgroundColor = UIColor.clearColor;
        chip.layer.backgroundColor = nil;
        chip.opaque = NO;
        [backing(chip,chip.bounds,chip.bounds.size.height/2,YES) stain:objc_getAssociatedObject(chip,&hueKey)];
        PVInkTree(chip);
    });
}
// With a wider font the four of them ran out past the card, the last one to the edge of the
// screen. Gaps give way first, then the room inside each. Zalo puts each one in a box of its
// own and lays them out before they are on screen, so they are gathered from the box around
// all of them, now and once more when the page stands.
static void chipsIn(UIView *v, Class type, int depth, NSMutableArray<UIView *> *out) {
    for (UIView *sub in v.subviews) {
        if (sub.hidden) continue;
        if ([sub isKindOfClass:type]) { if (sub.bounds.size.width > 20) [out addObject:sub]; }
        else if (depth > 0) chipsIn(sub,type,depth-1,out);
    }
}
static void fitChips(UIView *chip) {
    static char paddingKey;
    UIWindow *window = chip.window;
    if (!window || !wallGlass(chip)) return;
    NSMutableArray<UIView *> *all = [NSMutableArray array];
    UIView *row = chip.superview;
    for (int up = 0; row && up < 6; up++, row = row.superview) {
        [all removeAllObjects];
        chipsIn(row,chip.class,up,all);
        if (all.count > 1) break;
    }
    if (all.count < 2 || !row) return;
    CGRect (^at)(UIView *) = ^CGRect(UIView *v) { return [v.superview convertRect:v.frame toView:row]; };
    CGFloat line = CGRectGetMidY(at(chip));
    [all filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(UIView *v, id x) { return fabs(CGRectGetMidY(at(v)) - line) < 6; }]];
    if (all.count < 2) return;
    [all sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) { return at(a).origin.x < at(b).origin.x ? NSOrderedAscending : NSOrderedDescending; }];
    CGFloat limit = [row convertPoint:CGPointMake(window.bounds.size.width - 14,0) fromView:window].x;
    CGFloat over = CGRectGetMaxX(at(all.lastObject)) - limit;
    static int told;
    if (told < 6 && over > -30) { told++; PVLog(@"ui: chips n=%lu over=%.0f box=%@", (unsigned long)all.count, over, NSStringFromClass(row.class)); }
    if (over < .5 || over > 120) return;
    CGFloat spare = 0;
    for (NSUInteger i = 1; i < all.count; i++) spare += MAX(0,CGRectGetMinX(at(all[i])) - CGRectGetMaxX(at(all[i-1])) - 4);
    CGFloat fromGaps = MIN(over,spare), each = MIN(22,(over - fromGaps) / all.count), x = CGRectGetMinX(at(all.firstObject));
    SEL ask = NSSelectorFromString(@"horizontalPadding"), give = NSSelectorFromString(@"setHorizontalPadding:");
    NSMutableArray<NSValue *> *old = [NSMutableArray array];
    for (UIView *v in all) [old addObject:[NSValue valueWithCGRect:at(v)]];
    unanimated(^{
        CGFloat put = x;
        for (NSUInteger i = 0; i < all.count; i++) {
            UIView *v = all[i];
            CGRect f = old[i].CGRectValue;
            if (i) { CGFloat gap = f.origin.x - CGRectGetMaxX(old[i-1].CGRectValue); put += gap - (spare > 0 ? fromGaps * MAX(0,gap - 4) / spare : 0); }
            f.origin.x = put; f.size.width -= each;
            if (each > .1 && [v respondsToSelector:ask] && [v respondsToSelector:give]) {
                NSNumber *own = objc_getAssociatedObject(v,&paddingKey);
                if (!own) { own = @(((CGFloat (*)(id,SEL))objc_msgSend)(v,ask)); objc_setAssociatedObject(v,&paddingKey,own,OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
                ((void (*)(id,SEL,CGFloat))objc_msgSend)(v,give,MAX(2,own.doubleValue - each / 2));
            }
            // A box that only holds this chip moves along with it, or it would cut it off.
            v.frame = [row convertRect:f toView:v.superview];
            put = CGRectGetMaxX(f);
        }
    });
}
void PVXHintRow(UIView *chip) {
    static BOOL busy;
    if (busy || !chip.superview) return;
    busy = YES;
    fitChips(chip);
    busy = NO;
    static BOOL waiting;
    if (waiting) return;
    waiting = YES;
    __weak UIView *weak = chip;
    dispatch_async(dispatch_get_main_queue(),^{ if (weak) { busy = YES; fitChips(weak); busy = NO; } });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.35*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        waiting = NO;
        if (weak) { busy = YES; fitChips(weak); busy = NO; }
    });
}
static void composerHosts(UIView *v, int depth) {
    for (UIView *sub in v.subviews) {
        NSString *name = NSStringFromClass(sub.class);
        if ([name containsString:@"ProfileQuickAccess"] || [name containsString:@"EntryPostFeedView"] ||
            [name containsString:@"ZAHintFeedBackgroundView"]) glassChips(sub,0);
        else if (depth < 6) composerHosts(sub,depth+1);
    }
}
static BOOL holdsHint(UIView *v, int depth) {
    for (UIView *sub in v.subviews)
        if (!sub.hidden && ([NSStringFromClass(sub.class) containsString:@"ZAHintFeed"] || (depth > 0 && holdsHint(sub,depth-1)))) return YES;
    return NO;
}
// Feed posts and the stories row are tall cells, so the row rules skip them.
static void glassPosts(UIScrollView *sv) {
    if (![sv isKindOfClass:UICollectionView.class] || ![prefs() boolForKey:PVInboxGlassKey]) return;
    for (UICollectionViewCell *cell in ((UICollectionView *)sv).visibleCells) {
        UIView *content = cell.contentView;
        PVPane *pane = objc_getAssociatedObject(content,&backingKey);
        CGSize size = content.bounds.size;
        // The cover photo block stays as it is: glass there turned the photo into a blur.
        BOOL post = size.height > 135 && size.width >= sv.bounds.size.width*.95 && !named(content,@"ProfileBAHeaderView",3) &&
            !named(content,@"ProfileBasicHeaderView",3) && !named(content,@"ProfileZStyleHeaderView",3);
        // "Noel của bạn thế nào?" is lower than a post, and its card was narrower than theirs.
        if (!post && size.height > 60 && size.width >= sv.bounds.size.width*.95) post = holdsHint(content,7);
        // Only undo our own: short rows may carry glass put there by other code.
        BOOL mine = objc_getAssociatedObject(content,&postKey) != nil;
        // Faces and pictures begin eight points in: a card drawn in by seven had them on its rim.
        if (post) {
            backing(content,CGRectInset(content.bounds,2,2.5),16,YES);
            // "Noel của bạn thế nào?" is as low as a row and had been given a row's glass too.
            PVPane *row = objc_getAssociatedObject(content,&rowKey);
            if (row && !row.hidden) row.hidden = YES;
        }
        else if (mine) pane.hidden = YES;
        if (post != mine)
            objc_setAssociatedObject(content,&postKey,post ? @YES : nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}
static void glassComposers(UIScrollView *sv) {
    static CFMutableDictionaryRef others;   // lists of any other class, seen on every frame
    if (!others) others = CFDictionaryCreateMutable(NULL,0,NULL,NULL);
    if (CFDictionaryContainsKey(others,(__bridge const void *)object_getClass(sv))) return;
    NSString *name = NSStringFromClass(sv.class);
    if (![name containsString:@"ProfileCollectionView"] && ![name containsString:@"ProfileQuickAccess"] &&
        ![name containsString:@"TimelineCustomCollectionView"]) {
        CFDictionarySetValue(others,(__bridge const void *)object_getClass(sv),NULL);
        return;
    }
    if (sv.window && [name containsString:@"ProfileCollectionView"]) glassPostPill(sv);
    if (!sv.window || ![prefs() boolForKey:@"pvx.appwall"] || ![prefs() boolForKey:PVGlassHeaderKey] ||
        !NSClassFromString(@"UIGlassEffect")) return;
    // Every post on screen is walked here. Thirty times a second is enough, with
    // one last pass when the scrolling stops.
    static char passKey, lastKey;
    CFTimeInterval now = CACurrentMediaTime();
    if (now - [objc_getAssociatedObject(sv,&passKey) doubleValue] < 1.0/30.0) {
        if (objc_getAssociatedObject(sv,&lastKey)) return;
        objc_setAssociatedObject(sv,&lastKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak UIScrollView *weak = sv;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.04*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            UIScrollView *list = weak;
            if (!list) return;
            objc_setAssociatedObject(list,&lastKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            unanimated(^{ glassComposers(list); });
        });
        return;
    }
    objc_setAssociatedObject(sv,&passKey,@(now),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    composerHosts(sv,0);
    if ([name containsString:@"QuickAccess"]) return;
    glassPosts(sv);
    if (liquidOn() && [sv isKindOfClass:UICollectionView.class])
        for (UICollectionViewCell *cell in ((UICollectionView *)sv).visibleCells) feedPills(contentOf(cell),0);
}
static void solidParts(UIView *v, CGFloat width, NSMutableArray<UIView *> *out, int depth) {
    UIColor *color = v.backgroundColor;
    if (color && CGColorGetAlpha([color resolvedColorWithTraitCollection:v.traitCollection].CGColor) > .5 &&
        v.bounds.size.width >= width*.7 && v.bounds.size.height >= 30 && neutralFor(color,v.traitCollection))
        [out addObject:v];
    if (depth <= 0) return;
    for (UIView *sub in v.subviews)
        if (![sub isKindOfClass:PVPane.class]) solidParts(sub,width,out,depth-1);
}
void PVXGlassPinned(UIViewController *vc) {
    if (!vc.viewIfLoaded.window || ![prefs() boolForKey:PVGlassHeaderKey] || !NSClassFromString(@"UIGlassEffect")) return;
    static char surfaceKey;
    for (NSString *key in @[ @"pinningItemCategoryView", @"reminderCategoryView" ]) {
        UIView *card = nil;
        @try { card = [vc valueForKey:key]; } @catch (NSException *e) {}
        if (![card isKindOfClass:UIView.class] || card.hidden || card.bounds.size.height < 30) continue;
        NSMutableArray<UIView *> *solid = [NSMutableArray array];
        solidParts(card,card.bounds.size.width,solid,4);
        UIView *surface = solid.firstObject;
        for (UIView *v in solid) v.backgroundColor = UIColor.clearColor;
        if (surface) objc_setAssociatedObject(card,&surfaceKey,surface,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        else surface = objc_getAssociatedObject(card,&surfaceKey);
        CGRect frame = surface && surface != card ? [surface convertRect:surface.bounds toView:card] : CGRectInset(card.bounds,8,3);
        // Messages scroll under it: a little denser, or their words show through these. As
        // dense as other bars it looked plain white over a picture.
        [backing(card,frame,MAX(surface.layer.cornerRadius,14),YES) denseAt:.22];
        // "Thu gọn" waits behind the card, which used to be solid.
        for (NSString *name in @[ @"collapseButton", @"editButton" ]) {
            UIView *button = nil;
            @try { button = [vc valueForKey:name]; } @catch (NSException *e) {}
            if (![button isKindOfClass:UIView.class] || !button.superview || [button isDescendantOfView:card]) continue;
            static char behindKey;
            BOOL behind = CGRectIntersectsRect(CGRectInset([button convertRect:button.bounds toView:card],4,4),frame);
            BOOL ours = objc_getAssociatedObject(button,&behindKey) != nil;
            if (behind && button.layer.opacity > 0) button.layer.opacity = 0;
            else if (!behind && ours) button.layer.opacity = 1;
            if (behind != ours) objc_setAssociatedObject(button,&behindKey,behind ? @YES : nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        static int logged;
        if (logged++ < 6) PVLog(@"ui: cover pinned=%@ surfaces=%lu", NSStringFromClass(card.class), (unsigned long)solid.count);
    }
}
static UIView *named(UIView *v, NSString *name, int depth) {
    if ([NSStringFromClass(v.class) containsString:name]) return v;
    if (depth <= 0) return nil;
    for (UIView *sub in v.subviews) {
        UIView *found = named(sub,name,depth-1);
        if (found) return found;
    }
    return nil;
}
// A round piece of glass behind each sign of the header while a search is typed.
static NSHashTable<PVPane *> *searchSigns;
static void dropSearchSigns(UIWindow *w) {
    for (PVPane *disc in searchSigns.allObjects) if (disc.superview && (!disc.window || disc.window == w)) [disc removeFromSuperview];
}
static void searchDiscs(UIView *v, UIView *bar, int depth) {
    static char discKey;
    for (UIView *c in v.subviews.copy) {
        if (c.hidden || c.alpha < .05 || [c isKindOfClass:PVPane.class] || [c isKindOfClass:UITextField.class] || [c isKindOfClass:UIVisualEffectView.class] ||
            [NSStringFromClass(c.class) containsString:@"TextField"]) continue;
        CGSize s = c.bounds.size;
        if ([c isKindOfClass:UIControl.class] && s.width >= 30 && s.width <= 64 && s.height >= 30 && s.height <= 56 && hasGlyph(c,0)) {
            // Under the button and not in it: some draw their sign on their own layer.
            CGRect glyph = [c convertRect:PVGlassGlyphRect((UIControl *)c) toView:v];
            CGFloat side = 36;
            CGRect at = CGRectMake(round((CGRectGetMidX(glyph)-side/2)*2)/2,round((CGRectGetMidY(glyph)-side/2)*2)/2,side,side);
            PVPane *disc = objc_getAssociatedObject(c,&discKey);
            if (!disc) {
                disc = [PVPane new];
                objc_setAssociatedObject(c,&discKey,disc,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                if (!searchSigns) searchSigns = NSHashTable.weakObjectsHashTable;
                [searchSigns addObject:disc];
            }
            if (disc.superview != v) [v insertSubview:disc belowSubview:c];
            if (!CGRectEqualToRect(disc.frame,at)) disc.frame = at;
            disc.layer.cornerRadius = side/2;
            disc.hidden = NO;
            continue;
        }
        if (depth < 5) searchDiscs(c,bar,depth+1);
    }
}
// Zalo's search field paints a flat dark picture behind the words.
static void glassSearchField(UIViewController *vc) {
    BOOL typing = PVXSearchIsEditing(vc);
    // The bar's content sits inside the navigation bar, not directly in the navigation view.
    NSMutableArray<UIView *> *bars = [NSMutableArray arrayWithArray:vc.navigationController.viewIfLoaded.subviews];
    [bars addObjectsFromArray:vc.navigationController.navigationBar.subviews];
    for (UIView *bar in bars) {
        if (![NSStringFromClass(bar.class) containsString:@"NavigationBarContentView"]) continue;
        UIView *field = named(bar,@"GlobalSearchTextField",4);
        if (!field) continue;
        for (UIView *sub in field.subviews) {
            if (![sub isKindOfClass:UIImageView.class] || sub.bounds.size.width < field.bounds.size.width*.9 ||
                sub.bounds.size.height < 24 || sub.bounds.size.height > 44) continue;
            sub.alpha = 0;
            if (PVGlassCapsuleBehind(field)) dropBacking(field);
            else backing(field,sub.frame,sub.bounds.size.height/2,YES);
        }
        if (typing && !PVGlassCapsuleBehind(field)) searchDiscs(bar,bar,0);
    }
}
// "Tải xuống", "Phát" on the pictures and films of a chat, "Huỷ" in the ring of a transfer: a
// round dark plate each, painted anew by Zalo whenever the button changes its state.
void PVXGlassRound(UIView *button) {
    static char plateKey;
    CGSize size = button.bounds.size;
    PVPane *pane = objc_getAssociatedObject(button,&backingKey);
    UIColor *was = objc_getAssociatedObject(button,&plateKey);
    UIColor *fill = button.layer.backgroundColor ? [UIColor colorWithCGColor:button.layer.backgroundColor] : nil;   // Zalo paints the layer
    if (!was && !fill) return;
    BOOL fits = button.window && size.width >= 28 && size.width <= 56 && fabs(size.width-size.height) < 1 && button.layer.cornerRadius >= size.width*.45;
    if (!fits || !liquidOn() || PVXPlainLook(button,NO)) {
        if (was && button.window) {
            if (pane) dropBacking(button);
            button.backgroundColor = was;
            objc_setAssociatedObject(button,&plateKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    CGFloat r=0,g=0,b=0,a=0;
    BOOL dark = [fill getRed:&r green:&g blue:&b alpha:&a] && a >= .3 && a < .95 && MAX(r,MAX(g,b)) < .2;
    if (dark) objc_setAssociatedObject(button,&plateKey,was = fill,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!was || (!dark && a > .02)) return;
    unanimated(^{
        if (dark) { button.backgroundColor = UIColor.clearColor; button.layer.backgroundColor = nil; }
        PVPane *mine = backing(button,button.bounds,size.width/2,YES);
        if (mine.overrideUserInterfaceStyle != UIUserInterfaceStyleDark) mine.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        static UIColor *smoke; static dispatch_once_t once;
        dispatch_once(&once,^{ smoke = [UIColor colorWithWhite:0 alpha:.3]; });   // a white sign over any picture
        [mine stain:smoke];
    });
}
// Zalo's filter chips ("Tất cả / Bạn bè / OA" and the like). The one that is
// chosen keeps a thinned fill, so it still reads as chosen through the glass.
void PVXGlassChip(UIView *chip) {
    PVPane *pane = objc_getAssociatedObject(chip,&backingKey);
    CGSize size = chip.bounds.size;
    if (!liquidOn() || PVXPlainLook(chip,YES) || size.height < 22 || size.height > 48 || size.width < 36) { pane.hidden = YES; return; }
    // The chip paints itself on a layer of its own, which lay over the glass.
    Ivar own = class_getInstanceVariable(chip.class,"_zds_backgroundLayer");
    CALayer *paint = own ? object_getIvar(chip,own) : nil;
    if ([paint isKindOfClass:CALayer.class]) {
        BOOL dark = chip.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
        BOOL chosen = [chip isKindOfClass:UIControl.class] && ((UIControl *)chip).selected;
        CGColorRef fill = paint.backgroundColor;
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        if (!fill || greyOrEmpty(fill))
            paint.backgroundColor = [UIColor colorWithWhite:dark ? 1 : 0 alpha:chosen ? (dark ? .24 : .14) : 0].CGColor;
        else if (CGColorGetAlpha(fill) > .62) paint.backgroundColor = [[UIColor colorWithCGColor:fill] colorWithAlphaComponent:.6].CGColor;
        paint.borderColor = UIColor.clearColor.CGColor;
        [CATransaction commit];
    }
    NSMutableArray<UIView *> *layers = [NSMutableArray arrayWithObject:chip];
    for (UIView *sub in chip.subviews) if (![sub isKindOfClass:PVPane.class]) [layers addObject:sub];
    for (UIView *v in layers) {
        UIColor *color = v.backgroundColor;
        if (!color && v.layer.backgroundColor) color = [UIColor colorWithCGColor:v.layer.backgroundColor];
        if (!color) continue;
        UIColor *seen = [color resolvedColorWithTraitCollection:v.traitCollection];
        if (CGColorGetAlpha(seen.CGColor) > .5 && neutralFor(color,v.traitCollection)) {
            v.backgroundColor = [seen colorWithAlphaComponent:.35];
            v.opaque = NO;
        }
    }
    backing(chip,chip.bounds,size.height/2,YES);
}
// A rounded button or counter pill: system glass under it, its own fill thinned
// so that the colour still tells what it is.
static BOOL pillFill(UIView *v) {
    UIColor *color = v.backgroundColor;
    if (!color && v.layer.backgroundColor) color = [UIColor colorWithCGColor:v.layer.backgroundColor];
    CGFloat r=0,g=0,b=0,a=0;
    if (!color || ![[color resolvedColorWithTraitCollection:v.traitCollection] getRed:&r green:&g blue:&b alpha:&a] || a <= .04)
        return NO;
    BOOL neutral = MAX(r,MAX(g,b))-MIN(r,MIN(g,b)) < .1;
    CGFloat keep = neutral ? .22 : .6;
    if (a > keep+.01) {
        v.backgroundColor = [UIColor colorWithRed:r green:g blue:b alpha:keep];
        v.opaque = NO;
    }
    return YES;
}
// Pills drawn by the feed itself (ComponentKit, server-driven blocks).
// "5 tháng 10": the flat grey tab with the date, over each post of a profile.
static BOOL datePill(UIView *v) {
    CGSize size = v.bounds.size;
    static char pillKey;
    PVPane *pane = objc_getAssociatedObject(v,&pillKey);
    if (!pane && (size.height < 20 || size.height > 36 || size.width < 44 || size.width > 220 || v.layer.cornerRadius < 1.5 || v.layer.cornerRadius >= 8)) return NO;
    UILabel *words = [v isKindOfClass:UILabel.class] ? (id)v : nil;
    if (!words && v.subviews.count <= 3) for (UIView *sub in v.subviews) if ([sub isKindOfClass:UILabel.class]) words = (id)sub;
    if (!words.text.length || !v.superview) { pane.hidden = YES; return pane != nil; }
    UIColor *fill = v.backgroundColor;
    if (!fill && v.layer.backgroundColor) fill = [UIColor colorWithCGColor:v.layer.backgroundColor];
    CGFloat r=0,g=0,b=0,a=0;
    BOOL grey = fill && [[fill resolvedColorWithTraitCollection:v.traitCollection] getRed:&r green:&g blue:&b alpha:&a] && a > .03 && MAX(r,MAX(g,b))-MIN(r,MIN(g,b)) < .12;
    if (!pane && !grey) return NO;
    if (grey) { v.backgroundColor = UIColor.clearColor; v.layer.backgroundColor = nil; v.opaque = NO; }
    if (!pane) { pane = [PVPane new]; objc_setAssociatedObject(v,&pillKey,pane,OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    [pane useGlass];
    // Under the view and not in it: a label draws its words below its own subviews.
    if (pane.superview != v.superview) [v.superview insertSubview:pane belowSubview:v];
    if (!CGRectEqualToRect(pane.frame,v.frame)) pane.frame = v.frame;
    pane.layer.cornerRadius = size.height/2;
    pane.hidden = v.hidden;
    return YES;
}
static void feedPills(UIView *v, int depth) {
    static Class like; static dispatch_once_t once;
    dispatch_once(&once,^{ like = NSClassFromString(@"ZASocialLikeButton"); });
    if (like && [v isKindOfClass:like]) { PVXGlassLike(v); return; }
    if (depth <= 12 && ![v isKindOfClass:PVPane.class] && datePill(v)) return;
    if (depth > 12 || v.hidden || [v isKindOfClass:PVPane.class] || [v isKindOfClass:UILabel.class] ||
        [v isKindOfClass:UIImageView.class] || [v isKindOfClass:UIVisualEffectView.class]) return;
    CGSize size = v.bounds.size;
    CGFloat radius = v.layer.cornerRadius;
    BOOL filled = objc_getAssociatedObject(v,&backingKey) != nil;
    if (size.height >= 24 && size.height <= 48 && size.width >= 28 && size.width <= 240 && radius >= 8 &&
        (pillFill(v) || filled || v.layer.borderWidth > 0))
        { backing(v,v.bounds,radius,YES); PVInkTree(v); }
    for (UIView *sub in v.subviews.copy) feedPills(sub,depth+1);
}
// What can actually be seen inside a button, in the button's own coordinates.
static CGRect inkRect(UIView *v, UIView *root, int depth) {
    if (v.hidden || v.alpha < .05 || [v isKindOfClass:PVPane.class] || [v isKindOfClass:UIVisualEffectView.class])
        return CGRectNull;
    CGRect out = CGRectNull;
    if ([v isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)v;
        if (label.text.length) {
            // The answer stands at the top of the label; the words are drawn in its middle.
            CGRect words = [label textRectForBounds:v.bounds limitedToNumberOfLines:label.numberOfLines];
            words.origin.y = (v.bounds.size.height-words.size.height)/2;
            out = [v convertRect:words toView:root];
        }
        return out;
    }
    if ([v isKindOfClass:UIImageView.class]) {
        if (((UIImageView *)v).image && v.bounds.size.width <= 60 && v.bounds.size.height <= 60)
            out = [v convertRect:v.bounds toView:root];
        return out;
    }
    pillFill(v);   // grey discs behind the icons
    // The heart is an animation and avatars draw themselves: small leaves count.
    BOOL leaf = !v.subviews.count && v.bounds.size.width >= 6 && v.bounds.size.width <= 44 && v.bounds.size.height <= 44 &&
        v.bounds.size.height >= 6 && (v.layer.sublayers.count || v.layer.contents);
    if (v != root && leaf) return [v convertRect:v.bounds toView:root];
    if (depth <= 0) return out;
    for (UIView *sub in v.subviews) out = CGRectUnion(out,inkRect(sub,root,depth-1));
    return out;
}
static BOOL showsInk(UIView *v, int depth) {
    if (v.hidden || v.alpha < .05 || v.bounds.size.width < 3 || v.bounds.size.height < 3 || [v isKindOfClass:PVPane.class]) return NO;
    if ([v isKindOfClass:UILabel.class]) return [((UILabel *)v).text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length > 0;
    if ([v isKindOfClass:UIImageView.class]) return ((UIImageView *)v).image != nil;
    if (v.layer.contents) return YES;
    for (CALayer *layer in v.layer.sublayers)
        if (!layer.hidden && !layer.delegate && (layer.contents || ([layer isKindOfClass:CAShapeLayer.class] && ((CAShapeLayer *)layer).path) ||
            ([layer isKindOfClass:CATextLayer.class] && ((CATextLayer *)layer).string))) return YES;
    if (depth < 5) for (UIView *sub in v.subviews) if (showsInk(sub,depth+1)) return YES;
    return NO;
}
static char pillKey;
static void pillBehind(UIView *element) {
    PVPane *pane = objc_getAssociatedObject(element,&pillKey);
    UIView *host = element.superview;
    CGRect ink = host ? inkRect(element,element,4) : CGRectNull;
    // A counter with nothing to count yet has a place but no words or sign in it.
    if (!liquidOn() || CGRectIsNull(ink) || !showsInk(element,0) || ink.size.width < 8 || ink.size.width > 220 || ink.size.height > 40) {
        pane.hidden = YES;
        return;
    }
    CGFloat height = MIN(36,MAX(28,ink.size.height+10));
    CGRect pill = CGRectMake(ink.origin.x-9, CGRectGetMidY(ink)-height/2, MAX(height,ink.size.width+18), height);
    if (!pane) {
        pane = [PVPane new];
        objc_setAssociatedObject(element,&pillKey,pane,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [pane useGlass];
    if (pane.superview != host) [host insertSubview:pane belowSubview:element];
    CGRect frame = [element convertRect:pill toView:host];
    if (!CGRectEqualToRect(pane.frame,frame)) pane.frame = frame;
    pane.layer.cornerRadius = height/2;
    pane.hidden = NO;
}
// Zalo cuts the hearts out of the page with a ring in the page's colour. On glass that
// was a thick black circle around each of them.
static void dropRings(UIView *v, int depth) {
    if (!v || [v isKindOfClass:PVPane.class] || [v isKindOfClass:UIVisualEffectView.class] || [v isKindOfClass:UILabel.class]) return;
    NSMutableArray<CALayer *> *layers = [NSMutableArray arrayWithObject:v.layer];
    for (CALayer *layer in v.layer.sublayers) if (![layer.delegate isKindOfClass:UIView.class]) [layers addObject:layer];
    for (CALayer *layer in layers) {
        if (layer.borderWidth > 0 && greyOrEmpty(layer.borderColor)) layer.borderWidth = 0;
        if (layer.backgroundColor && greyOrEmpty(layer.backgroundColor)) layer.backgroundColor = nil;
        if (![layer isKindOfClass:CAShapeLayer.class]) continue;
        CAShapeLayer *shape = (id)layer;
        if (shape.strokeColor && greyOrEmpty(shape.strokeColor)) shape.strokeColor = nil;
        if (shape.fillColor && greyOrEmpty(shape.fillColor)) shape.fillColor = nil;
    }
    if (depth > 0) for (UIView *sub in v.subviews) dropRings(sub,depth-1);
}
// Likes, comments and their counters under a post.
static void placePills(UIView *footer);
static UIView *ivarView(UIView *owner, NSString *name);
void PVXGlassFeed(UIView *footer) {
    placePills(footer);
    __weak UIView *weak = footer;
    for (NSNumber *wait in @[ @0.0, @0.35 ])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(wait.doubleValue*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            if (weak) placePills(weak);
        });
}
static void noPill(UIView *part) { if (part) ((PVPane *)objc_getAssociatedObject(part,&pillKey)).hidden = YES; }
static BOOL insideLike(UIView *v) {
    for (UIView *up = v.superview; up; up = up.superview) if ([NSStringFromClass(up.class) isEqualToString:@"ZASocialLikeButton"]) return YES;
    return NO;
}
static void placePills(UIView *footer) {
    // The faces and their number at the end of "Thích": the button's capsule holds them too.
    if ([NSStringFromClass(footer.class) isEqualToString:@"ZAFeedReactionInfoView"] && insideLike(footer)) {
        for (NSString *name in @[ @"_reactionContainerView", @"_commentLabel" ]) noPill(ivarView(footer,name));
        PVInkTree(footer);
        dropRings(ivarView(footer,@"_topReactionView"),4);
        return;
    }
    UIView *box = [NSStringFromClass(footer.class) isEqualToString:@"ZATimelineFeedFooterActionView"] ? ivarView(footer,@"_commentContainerView") : nil;
    if (box) {
        noPill(box); noPill(ivarView(footer,@"_commentLabel"));
        CGSize size = box.bounds.size;
        if (liquidOn() && size.height >= 22 && size.height <= 52 && size.width >= 28) { pillFill(box); backing(box,box.bounds,size.height/2,YES); }
        else ((PVPane *)objc_getAssociatedObject(box,&backingKey)).hidden = YES;
    }
    for (NSString *name in @[ @"_likeButton", @"_commentButton", @"_commentContainerView", @"_recentLikesView",
                              @"_quickButton", @"_privacyButton", @"_reactionContainerView", @"_commentLabel" ]) {
        if (box && [name hasPrefix:@"_comment"]) continue;
        Ivar ivar = class_getInstanceVariable(footer.class,name.UTF8String);
        const char *type = ivar ? ivar_getTypeEncoding(ivar) : NULL;
        if (!type || type[0] != '@') continue;
        id value = object_getIvar(footer,ivar);
        NSString *kind = [value isKindOfClass:UIView.class] ? NSStringFromClass([value class]) : nil;
        // These two draw their own shape and are handled where they lay out.
        if (kind && ![kind containsString:@"ZASocialLikeButton"] && ![kind containsString:@"ZSFeedRecentLikesView"])
            pillBehind(value);
    }
    PVInkTree(footer);
    dropRings(ivarView(footer,@"_topReactionView"),4);
    // Two signs standing close ("Bạn bè" and "•••") share one capsule, as iOS 26 groups
    // its buttons, in place of two that run into each other.
    UIView *who = ivarView(footer,@"_privacyButton"), *more = ivarView(footer,@"_quickButton");
    PVPane *a = who ? objc_getAssociatedObject(who,&pillKey) : nil, *b = more ? objc_getAssociatedObject(more,&pillKey) : nil;
    if (a && b && !a.hidden && !b.hidden && a.superview == b.superview && CGRectIntersectsRect(CGRectInset(a.frame,-3,0),b.frame)) {
        CGRect both = CGRectUnion(a.frame,b.frame);
        b.hidden = YES;
        a.frame = both;
        a.layer.cornerRadius = both.size.height/2;
    }
}
static UIView *ivarView(UIView *owner, NSString *name) {
    Ivar ivar = class_getInstanceVariable(owner.class,name.UTF8String);
    const char *type = ivar ? ivar_getTypeEncoding(ivar) : NULL;
    id value = type && type[0] == '@' ? object_getIvar(owner,ivar) : nil;
    return [value isKindOfClass:UIView.class] ? value : nil;
}
// "Thích | ❤ 4" is one capsule, with Zalo's own line between the halves. Each half used to
// carry a glass of its own inside it.
void PVXGlassLike(UIView *button) {
    CGSize size = button.bounds.size;
    PVPane *pane = objc_getAssociatedObject(button,&backingKey);
    if (!liquidOn() || size.height < 22 || size.height > 52 || size.width < 40) { pane.hidden = YES; return; }
    UIView *words = ivarView(button,@"_likeContainerView");
    if (words) {
        if (objc_getAssociatedObject(words,&backingKey)) dropBacking(words);
        UIColor *fill = words.backgroundColor;
        if (fill && greyOrEmpty([fill resolvedColorWithTraitCollection:words.traitCollection].CGColor)) { words.backgroundColor = UIColor.clearColor; words.opaque = NO; }
        if (words.layer.borderWidth > 0 && greyOrEmpty(words.layer.borderColor)) words.layer.borderWidth = 0;
    }
    pillFill(button);
    backing(button,button.bounds,size.height/2,YES);
}
// The black rings around likers' avatars are too heavy over a picture.
static void softRing(CALayer *layer) {
    if (![layer isKindOfClass:CALayer.class] || [layer.delegate isKindOfClass:PVPane.class] ||
        [layer.delegate isKindOfClass:UIVisualEffectView.class]) return;   // never our own glass
    CGColorRef soft = [UIColor colorWithWhite:1 alpha:.22].CGColor;
    CGColorRef veil = [UIColor colorWithWhite:0 alpha:.3].CGColor;
    BOOL (^dark)(CGColorRef) = ^BOOL(CGColorRef color) {
        CGFloat r=0,g=0,b=0,al=0;
        return color && [[UIColor colorWithCGColor:color] getRed:&r green:&g blue:&b alpha:&al] && al > .5 &&
            MAX(r,MAX(g,b)) < .3;
    };
    if ([layer isKindOfClass:CAShapeLayer.class]) {
        CAShapeLayer *shape = (id)layer;
        if (dark(shape.strokeColor)) { shape.strokeColor = soft; shape.lineWidth = MIN(shape.lineWidth,1); }
        if (dark(shape.fillColor)) shape.fillColor = veil;
    }
    if (layer.borderWidth > 0 && dark(layer.borderColor)) { layer.borderColor = soft; layer.borderWidth = 1; }
    if (dark(layer.backgroundColor)) layer.backgroundColor = veil;
    for (CALayer *sub in layer.sublayers) softRing(sub);
}
static void glassLikers(UIView *view);
void PVXGlassLikers(UIView *view) {
    glassLikers(view);
    // The rings are drawn, black, once the faces have arrived.
    static char waitKey;
    if (objc_getAssociatedObject(view,&waitKey)) return;
    objc_setAssociatedObject(view,&waitKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weak = view;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.4*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        UIView *now = weak;
        if (!now) return;
        objc_setAssociatedObject(now,&waitKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (now.window) unanimated(^{ glassLikers(now); });
    });
}
static void glassLikers(UIView *view) {
    if (!liquidOn()) return;
    CGRect all = CGRectNull;
    for (NSString *name in @[ @"_avatarContainerView", @"_moreView" ]) {
        UIView *part = ivarView(view,name);
        if (!part || part.hidden || part.bounds.size.width < 8) continue;
        all = CGRectUnion(all,[part convertRect:part.bounds toView:view]);
    }
    for (NSString *name in @[ @"_avatarStrokeLayer", @"_moreViewLayer", @"_moreLabelBorderLayer" ]) {
        Ivar ivar = class_getInstanceVariable(view.class,name.UTF8String);
        const char *type = ivar ? ivar_getTypeEncoding(ivar) : NULL;
        if (type && type[0] == '@') softRing(object_getIvar(view,ivar));
    }
    softRing(view.layer);
    PVPane *pane = objc_getAssociatedObject(view,&backingKey);
    if (CGRectIsNull(all) || all.size.height < 16 || all.size.height > 40) { pane.hidden = YES; return; }
    CGRect pill = CGRectInset(all,-5,-4);
    backing(view,pill,pill.size.height/2,YES);
}
// Text boxes outside the chat composer (the comment bar under a post).
void PVXGlassField(UIView *field) {
    // A new post is written on the page itself, often on a picture picked for it.
    if ([NSStringFromClass(field.class) containsString:@"PostFeed"]) {
        ((PVPane *)objc_getAssociatedObject(field,&backingKey)).hidden = YES;
        return;
    }
    if (!field.window || !liquidOn() || ![prefs() boolForKey:@"pvx.glass.composer"]) return;
    for (UIView *sibling in field.superview.subviews)
        if ([sibling.accessibilityIdentifier isEqualToString:@"PVComposerBackground"]) {
            ((PVPane *)objc_getAssociatedObject(field,&backingKey)).hidden = YES;
            return;
        }
    Class chat = NSClassFromString(@"BaseChatTVC");
    for (UIResponder *r = field.nextResponder; r; r = r.nextResponder) {
        if (![r isKindOfClass:UIViewController.class]) continue;
        UIViewController *vc = (id)r;
        if ([vc isKindOfClass:UINavigationController.class]) vc = ((UINavigationController *)vc).topViewController;
        if (chat && [vc isKindOfClass:chat]) return;   // the chat has its own glass
    }
    CGSize size = field.bounds.size;
    if (size.width < 100 || size.height < 24 || size.height > 200) return;
    NSMutableArray<UIView *> *fills = [NSMutableArray arrayWithObject:field];
    for (UIView *sub in field.subviews) {
        if ([sub isKindOfClass:PVPane.class]) continue;
        [fills addObject:sub];
        [fills addObjectsFromArray:sub.subviews];
    }
    UIView *wrap = field.superview;
    for (int i = 0; wrap && i < 2 && wrap.bounds.size.height <= size.height+20; i++, wrap = wrap.superview)
        [fills addObject:wrap];
    for (UIView *v in fills)
        if (flatFill(v)) { v.backgroundColor = UIColor.clearColor; v.layer.backgroundColor = nil; v.opaque = NO; }
    // The first letter stood right in the curve of the pill.
    CGFloat left = MIN(6,MAX(0,[field convertPoint:CGPointZero toView:nil].x-3));
    backing(field,CGRectMake(-left,0,size.width+2*left,size.height),MIN(16,size.height/2),YES);
}
// Unread numbers: tinted system glass in the badge's own colour.
static UIColor *badgeFill(UIView *badge) {
    NSMutableArray<CALayer *> *layers = [NSMutableArray arrayWithObject:badge.layer];
    for (CALayer *layer in badge.layer.sublayers) if (!layer.delegate) [layers addObject:layer];
    UIColor *found = nil;
    for (CALayer *layer in layers) {
        BOOL shape = [layer isKindOfClass:CAShapeLayer.class];
        CGColorRef raw = shape ? ((CAShapeLayer *)layer).fillColor : layer.backgroundColor;
        if (!raw) continue;
        CGFloat r=0,g=0,b=0,a=0;
        if (![[UIColor colorWithCGColor:raw] getRed:&r green:&g blue:&b alpha:&a] ||
            MAX(r,MAX(g,b))-MIN(r,MIN(g,b)) < .25 || a <= .7) continue;
        found = [UIColor colorWithRed:r green:g blue:b alpha:.55];
        if (shape) { ((CAShapeLayer *)layer).fillColor = UIColor.clearColor.CGColor; ((CAShapeLayer *)layer).strokeColor = nil; }
        else layer.backgroundColor = nil;
    }
    return found;
}
static UIColor *greyBadge(UIView *badge) {
    UIColor *fill = nil;
    NSMutableArray<CALayer *> *layers = [NSMutableArray arrayWithObject:badge.layer];
    for (CALayer *layer in badge.layer.sublayers) if (!layer.delegate) [layers addObject:layer];
    for (CALayer *layer in layers) {
        BOOL shape = [layer isKindOfClass:CAShapeLayer.class];
        CGColorRef raw = shape ? ((CAShapeLayer *)layer).fillColor : layer.backgroundColor;
        if (!raw || CGColorGetAlpha(raw) < .3) continue;
        fill = [UIColor colorWithCGColor:raw];
        if (shape) ((CAShapeLayer *)layer).fillColor = UIColor.clearColor.CGColor; else layer.backgroundColor = nil;
    }
    return [fill colorWithAlphaComponent:.1];
}
static UILabel *badgeLabel(UIView *v, int depth) {
    for (UIView *sub in v.subviews) {
        if ([sub isKindOfClass:UILabel.class] && !sub.hidden) return (UILabel *)sub;
        UILabel *in = depth < 3 && ![sub isKindOfClass:UIVisualEffectView.class] ? badgeLabel(sub,depth+1) : nil;
        if (in) return in;
    }
    return nil;
}
void PVXGlassBadge(UIView *badge) {
    static char glassKey;
    UIVisualEffectView *glass = objc_getAssociatedObject(badge,&glassKey);
    CGSize size = badge.bounds.size;
    if (!liquidOn() || size.height < 14 || size.height > 28 || size.width < 14) { glass.hidden = YES; return; }
    Class c = NSClassFromString(@"UIGlassEffect");
    if (![c respondsToSelector:@selector(effectWithStyle:)]) return;
    if (badge.layer.contents) { glass.hidden = YES; return; }   // drawn in one piece, number and all
    UIColor *color = badgeFill(badge);
    if (!color) color = greyBadge(badge);   // painted grey again under the glass: off again
    if (color) {
        badge.layer.borderWidth = 0;   // Zalo's dark ring around it
        if (!glass) {
            id effect = ((id (*)(id, SEL, NSInteger))objc_msgSend)(c, @selector(effectWithStyle:), 0);
            if (![effect isKindOfClass:UIVisualEffect.class]) return;
            glass = [[UIVisualEffectView alloc] initWithEffect:effect];
            glass.userInteractionEnabled = NO;
            glass.clipsToBounds = YES;
            objc_setAssociatedObject(badge,&glassKey,glass,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        // Its colour lies on the glass. Zalo paints a badge again at every change of its number,
        // and new glass each time was a blink.
        if (![glass.contentView.backgroundColor isEqual:color]) glass.contentView.backgroundColor = color;
    }
    if (!glass) return;
    if (glass.superview != badge) [badge insertSubview:glass atIndex:0];
    glass.layer.zPosition = -1;
    UILabel *number = badgeLabel(badge,0);
    CGRect face = badge.bounds;
    // A badge without a number is a dot, not an empty disc.
    if (!number.text.length && !hasGlyph(badge,1) && size.width < size.height+3) {
        CGFloat side = MIN(11,size.height);
        face = CGRectMake((size.width-side)/2,(size.height-side)/2,side,side);
        for (CALayer *layer in badge.layer.sublayers) if (!layer.delegate) layer.opacity = 0;
        badge.layer.backgroundColor = nil;
        badge.backgroundColor = UIColor.clearColor;
    }
    number.layer.zPosition = 1;
    glass.frame = face;
    glass.layer.cornerRadius = face.size.height/2;
    glass.hidden = NO;
}
// "Thêm", "Xóa", "Chưa đọc" behind a row that is pulled aside: three solid squares
// became three pieces of glass, each keeping its colour.
void PVXGlassSwipe(UIView *button) {
    static char colourKey;
    PVPane *pane = objc_getAssociatedObject(button,&backingKey);
    CGSize size = button.bounds.size;
    if (!liquidOn() || ![prefs() boolForKey:PVInboxGlassKey] || size.width < 24 || size.height < 30 || size.height > 140) {
        UIColor *own = pane ? objc_getAssociatedObject(button,&colourKey) : nil;
        if (own && !liquidOn()) button.backgroundColor = own;
        pane.hidden = YES;
        return;
    }
    unanimated(^{
        UIColor *fill = button.backgroundColor;
        if (fill && CGColorGetAlpha([fill resolvedColorWithTraitCollection:button.traitCollection].CGColor) > .3) {
            objc_setAssociatedObject(button,&colourKey,fill,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            button.backgroundColor = UIColor.clearColor;
            button.layer.backgroundColor = nil;
            button.opaque = NO;
        }
        UIColor *own = objc_getAssociatedObject(button,&colourKey);
        if (!own) return;   // nothing solid to replace
        UIView *board = button.superview;
        if (board && flatFill(board)) { board.backgroundColor = UIColor.clearColor; board.layer.backgroundColor = nil; board.opaque = NO; }
        CGRect frame = CGRectInset(button.bounds,3,3);
        PVPane *glass = backing(button,frame,MIN(20,frame.size.height/2),YES);
        [glass stain:neutralFor(own,button.traitCollection) ? nil : [own colorWithAlphaComponent:.62]];
    });
}
// The pin, the crossed-out bell: a small round glass behind each, in a readable colour.
void PVXGlassSigns(UIView *line) {
    static char signKey;
    for (NSString *name in @[ @"_pinImageView", @"_muteImageView" ]) {
        UIImageView *sign = (UIImageView *)ivarView(line,name);
        PVPane *pane = sign ? objc_getAssociatedObject(sign,&signKey) : nil;
        BOOL shown = [sign isKindOfClass:UIImageView.class] && !sign.hidden && sign.alpha > .05 && sign.image &&
            sign.superview && sign.bounds.size.width >= 8 && sign.bounds.size.width <= 28 && liquidOn() && !PVXPlainLook(line,NO);
        if (!shown) { pane.hidden = YES; continue; }
        if (sign.image.renderingMode != UIImageRenderingModeAlwaysTemplate && PVInkMay(sign)) sign.image = [sign.image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        UIColor *ink = line.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark ? [UIColor colorWithWhite:.93 alpha:1] : [UIColor colorWithWhite:.2 alpha:1];
        if (![sign.tintColor isEqual:ink]) sign.tintColor = ink;
        if (!pane) {
            pane = [PVPane new];
            objc_setAssociatedObject(sign,&signKey,pane,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [pane useGlass];
        if (pane.superview != sign.superview) [sign.superview insertSubview:pane belowSubview:sign];
        CGFloat side = MAX(sign.bounds.size.width,sign.bounds.size.height)+7;
        CGRect frame = CGRectMake(sign.center.x-side/2,sign.center.y-side/2,side,side);
        if (!CGRectEqualToRect(pane.frame,frame)) pane.frame = frame;
        pane.layer.cornerRadius = side/2;
        pane.hidden = NO;
    }
}
// The sticker and emoji boxes: one sheet of glass instead of Zalo's solid fill.
void PVXGlassPanel(UIView *panel) {
    PVPane *pane = objc_getAssociatedObject(panel,&backingKey);
    CGSize size = panel.bounds.size;
    if (!panel.window || !NSClassFromString(@"UIGlassEffect") || ![prefs() boolForKey:@"pvx.glass.composer"] ||
        size.height < 44 || size.width < 120) { pane.hidden = YES; return; }
    NSMutableArray<UIView *> *solid = [NSMutableArray array];
    solidParts(panel,size.width,solid,6);
    for (UIView *v in solid) { v.backgroundColor = UIColor.clearColor; v.opaque = NO; }
    for (NSString *name in @[ @"_backgroundView", @"_effectView" ]) {
        Ivar ivar = class_getInstanceVariable(panel.class,name.UTF8String);
        const char *type = ivar ? ivar_getTypeEncoding(ivar) : NULL;
        id value = type && type[0] == '@' ? object_getIvar(panel,ivar) : nil;
        if ([value isKindOfClass:UIView.class]) ((UIView *)value).hidden = YES;
    }
    backing(panel,panel.bounds,MAX(panel.layer.cornerRadius,20),YES);
    // The way to the sticker shop kept a dark square of its own at the end of the strip.
    UIView *shop = ivarView(panel,@"_stickerStoreButton");
    if (shop && !shop.hidden && shop.bounds.size.width >= 20) {
        shop.backgroundColor = UIColor.clearColor;
        shop.layer.backgroundColor = nil;
        shop.opaque = NO;
        CGFloat side = MIN(34,MIN(shop.bounds.size.width,shop.bounds.size.height)-2);
        backing(shop,CGRectMake((shop.bounds.size.width-side)/2,(shop.bounds.size.height-side)/2,side,side),side/2,YES);
    }
    UIView *strip = ivarView(panel,@"_stickerPanelNavigationView");
    if ([strip isKindOfClass:UICollectionView.class])
        for (UIView *tab in ((UICollectionView *)strip).visibleCells) PVXGlassStickerTab(tab);
}
// The chosen group in the strip: Zalo shows and hides one picture of a dark square, so the
// glass goes inside that view and is shown and hidden with it.
void PVXGlassStickerTab(UIView *tab) {
    UIImageView *mark = (UIImageView *)ivarView(tab,@"_highlightedView");
    if (![mark isKindOfClass:UIImageView.class] || !tab.window || !NSClassFromString(@"UIGlassEffect") ||
        ![prefs() boolForKey:@"pvx.glass.composer"] || mark.bounds.size.width < 16 || mark.bounds.size.height < 16) return;
    unanimated(^{
        if (mark.image) mark.image = nil;
        mark.backgroundColor = UIColor.clearColor;
        CGFloat side = MIN(mark.bounds.size.width,mark.bounds.size.height);
        backing(mark,mark.bounds,MIN(12,side/2),YES);
    });
}
// The page behind a held row or message was dimmed so far that glass over it had nothing to show.
// Half as dark is enough to set the menu off. YES where the page is dimmed at all.
static BOOL softDim(UIView *menu) {
    static char dimKey;
    UIWindow *w = menu.window;
    if (!w || !liquidOn()) return NO;
    CGSize screen = w.bounds.size;
    NSMutableArray<UIView *> *near = [menu.subviews mutableCopy];
    for (UIView *up = menu; up && up != w; up = up.superview) { [near addObject:up]; [near addObjectsFromArray:up.superview.subviews]; }
    BOOL dim = NO;
    for (UIView *v in near) {
        CGFloat r=0,g=0,b=0,a=0;
        if (v.hidden || v.bounds.size.width < screen.width*.95 || v.bounds.size.height < screen.height*.95 || [v isKindOfClass:UIImageView.class] ||
            [v isKindOfClass:UIVisualEffectView.class] || [NSStringFromClass(v.class) hasPrefix:@"PV"]) continue;
        if (![[v.backgroundColor resolvedColorWithTraitCollection:v.traitCollection] getRed:&r green:&g blue:&b alpha:&a] || a < .2 || MAX(r,MAX(g,b)) > .12) continue;
        if (a > .97) {                                    // black itself, seen through as a view
            if (v.subviews.count || v.alpha < .5 || v.alpha > .95) continue;
            v.backgroundColor = [UIColor colorWithWhite:0 alpha:.46/v.alpha];
        } else if (a > .5) v.backgroundColor = [UIColor colorWithWhite:0 alpha:.46];
        else if (!objc_getAssociatedObject(v,&dimKey)) { if (a >= .3) dim = YES; continue; }
        objc_setAssociatedObject(v,&dimKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        dim = YES;
    }
    return dim;
}
// The "+" menu and other bubble menus: glass in place of the solid card.
void PVXGlassMenu(UIView *menu) {
    PVPane *pane = objc_getAssociatedObject(menu,&backingKey);
    CGSize size = menu.bounds.size;
    if (!menu.window || !NSClassFromString(@"UIGlassEffect") || ![prefs() boolForKey:PVGlassHeaderKey] ||
        size.height < 40 || size.width < 100) { pane.hidden = YES; return; }
    NSMutableArray<UIView *> *solid = [NSMutableArray array];
    solidParts(menu,size.width,solid,6);
    UIView *host = menu.superview;   // the hosting view paints the card too
    for (int i = 0; host && i < 3 && host.bounds.size.width <= size.width+32; i++, host = host.superview)
        if (host.backgroundColor) [solid addObject:host];
    CGFloat radius = 16;
    for (UIView *v in solid) {
        radius = MAX(radius,v.layer.cornerRadius);
        v.backgroundColor = UIColor.clearColor;
        v.opaque = NO;
    }
    [backing(menu,menu.bounds,radius,YES) wordsAt:softDim(menu) ? 0 : 1];
}
// Zalo's list in such a menu begins and ends with an empty strip a few points high, painted in the
// menu's own colour. Too low to count as a part of the card, both stayed solid on the glass: a
// white bar at the top and one at the bottom, dark grey in the dark theme.
void PVXMenuGap(UIView *gap) {
    if (!gap.window || !NSClassFromString(@"UIGlassEffect") || ![prefs() boolForKey:PVGlassHeaderKey]) return;
    static Class type; static dispatch_once_t once;
    dispatch_once(&once,^{ type = NSClassFromString(@"ZDSPopoverBubbleView"); });
    UIView *menu = gap.superview;
    while (menu && !(type && [menu isKindOfClass:type])) menu = menu.superview;
    if (!menu) return;
    unanimated(^{ gap.backgroundColor = UIColor.clearColor; gap.opaque = NO; });
    // The rows come together with it: take their solid ground away before they are seen.
    __weak UIView *weak = menu;
    dispatch_async(dispatch_get_main_queue(),^{ if (weak) PVXGlassMenu(weak); });
}
// The row that is held is shown again, as a picture, above the dimmed list. Zalo first gives it a
// solid ground so that the picture hides the row itself; the wallpaper takes such grounds away
// from everything in a list, and the name, the face and the signs were there twice, a little apart.
static PVPane *rowPane(UIView *v, int depth) {
    for (UIView *sub in v.subviews)
        if ([sub isKindOfClass:PVPane.class] && !sub.hidden && sub.bounds.size.width >= v.bounds.size.width*.7 && sub.bounds.size.height >= v.bounds.size.height*.6) return (id)sub;
    if (depth > 0) for (UIView *sub in v.subviews) {
        PVPane *in = sub.hidden ? nil : rowPane(sub,depth-1);
        if (in) return in;
    }
    return nil;
}
UIImage *PVXHeldRow(UIImage *shot, UIView *row) {
    UIWindow *w = row.window;
    CGSize size = row.bounds.size;
    if (!shot || !w || !liquidOn() || !appWallOn() || size.width < 200 || size.height < 36 || size.height > 220 ||
        fabs(shot.size.width-size.width) > 1 || fabs(shot.size.height-size.height) > 1) return shot;
    BOOL dark = row.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    PVPane *pane = rowPane(row,4);
    CGRect card = pane ? [pane convertRect:pane.bounds toView:row] : CGRectInset(row.bounds,7,2.5);
    CGFloat radius = pane.layer.cornerRadius > 0 ? pane.layer.cornerRadius : 16;
    UIImageView *main = sharedWall(mainTabs);
    UIImage *wall = [main isKindOfClass:PVLoopWallView.class] ? [(PVLoopWallView *)main frameNow] ?: appImage : appImage;
    CGRect screen = [row convertRect:w.bounds fromView:w];
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.scale = shot.scale; format.opaque = NO;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:shot.size format:format] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextRef c = context.CGContext;
        UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:card cornerRadius:MIN(radius,card.size.height/2)];
        CGContextSaveGState(c);
        [path addClip];
        [(dark ? [UIColor colorWithWhite:.12 alpha:1] : [UIColor colorWithWhite:.93 alpha:1]) setFill];
        UIRectFill(card);
        if (wall.size.width > 0 && wall.size.height > 0) {
            CGFloat by = MAX(screen.size.width/wall.size.width,screen.size.height/wall.size.height);
            CGSize full = CGSizeMake(wall.size.width*by,wall.size.height*by);
            [wall drawInRect:CGRectMake(CGRectGetMidX(screen)-full.width/2,CGRectGetMidY(screen)-full.height/2,full.width,full.height)];
            [[PVXDimColor(PVXDimLevel(NO)) resolvedColorWithTraitCollection:row.traitCollection] setFill];
            UIRectFillUsingBlendMode(card,kCGBlendModeNormal);
            [(dark ? [UIColor colorWithWhite:0 alpha:.36] : [UIColor colorWithWhite:1 alpha:.52]) setFill];
            UIRectFillUsingBlendMode(card,kCGBlendModeNormal);
        }
        CGContextRestoreGState(c);
        [shot drawInRect:CGRectMake(0,0,shot.size.width,shot.size.height)];
    }];
}
// That picture is a little smaller than the row, and the row stayed under it: with glass in place of
// a solid list its edge and the end of its time stood out all round. The row is out of sight for as
// long as its picture is up, and back as soon as the picture begins to fade.
@interface PVHeldRow : NSObject
@property(nonatomic,weak) UIView *row;
@property(nonatomic,weak) id owner;
@property(nonatomic) CGPoint at;
@property(nonatomic) CFTimeInterval began;
@property(nonatomic,strong) CALayer *mask;
@property(nonatomic,strong) CADisplayLink *link;
@end
static PVHeldRow *heldRow;
static UIView *heldPicture(id owner) {
    Ivar ivar = owner ? class_getInstanceVariable(object_getClass(owner),"$__lazy_storage_$_snapshotView") : NULL;
    if (!ivar) return nil;
    id value = (__bridge id)*(void **)((char *)(__bridge void *)owner+ivar_getOffset(ivar));
    return [value isKindOfClass:UIImageView.class] ? value : nil;
}
@implementation PVHeldRow
- (void)show:(BOOL)on {
    UIView *row = self.row;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    if (on) { if (self.mask && row.layer.mask == self.mask) row.layer.mask = nil; }
    else if (row && !row.layer.mask) { if (!self.mask) self.mask = [CALayer layer]; row.layer.mask = self.mask; }
    [CATransaction commit];
}
- (void)end {
    [self show:YES];
    [self.link invalidate]; self.link = nil;
    if (heldRow == self) heldRow = nil;
}
- (void)tick {
    UIView *row = self.row, *picture = heldPicture(self.owner);
    BOOL up = picture.window && !picture.hidden && picture.alpha > .05;
    BOOL same = row.window && hypot(row.frame.origin.x-self.at.x,row.frame.origin.y-self.at.y) < 1;   // not given to another chat meanwhile
    if (up && same) { if (!self.mask) [self show:NO]; return; }
    if (self.mask || !row || CACurrentMediaTime()-self.began > 1) [self end];
}
@end
void PVXHoldRow(id owner, UIView *row) {
    if (![row isKindOfClass:UIView.class] || !row.window || !liquidOn() || !appWallOn()) return;
    [heldRow end];
    PVHeldRow *held = [PVHeldRow new];
    held.row = row; held.owner = owner; held.at = row.frame.origin; held.began = CACurrentMediaTime();
    heldRow = held;
    held.link = [CADisplayLink displayLinkWithTarget:held selector:@selector(tick)];
    [held.link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    [held tick];
    static int said;
    if (said++ < 6) PVLog(@"ui: cover extra=heldrow away=%d", held.mask != nil);
}
// Zalo takes the picture again when the theme changes: the row has to be there for that.
void PVXHeldRowSeen(BOOL seen) { if (heldRow.mask) [heldRow show:seen]; }
// Long-press menus, confirm dialogs and the notices after them: each solid card
// gets glass, the dimmed screen around it stays as it is.
static NSInteger cardsLevel = 1;
static BOOL cardsOverWords;   // a dialog or a menu, not a card that is part of the page
static void glassCards(UIView *v, CGFloat cardWidth, int depth) {
    if (depth > 9 || v.hidden || [v isKindOfClass:PVPane.class] || [v isKindOfClass:UILabel.class] ||
        [v isKindOfClass:UIImageView.class] || [v isKindOfClass:UIVisualEffectView.class] ||
        [v isKindOfClass:UITextField.class] || [v isKindOfClass:UITextView.class]) return;
    CGSize size = v.bounds.size;
    CGSize screen = UIScreen.mainScreen.bounds.size;
    BOOL carded = objc_getAssociatedObject(v,&backingKey) != nil;
    if (![v isKindOfClass:UIControl.class] && size.width >= 100 && size.height >= 36 &&
        (size.height < screen.height*.9 || size.width < screen.width*.9) && (carded || flatFill(v))) {
        BOOL part = cardWidth > 0 && size.width >= cardWidth*.7;   // a panel inside a card
        CGFloat radius = v.layer.cornerRadius > 0 ? v.layer.cornerRadius : 14;
        v.backgroundColor = UIColor.clearColor;
        v.layer.backgroundColor = nil;
        v.opaque = NO;
        if (!cardWidth || (carded && !part)) {
            PVPane *card = backing(v,v.bounds,radius,YES);
            if (cardsOverWords) [card wordsAt:cardsLevel];
            cardWidth = size.width;
        }
    }
    for (UIView *sub in v.subviews) glassCards(sub,cardWidth,depth+1);
}
void PVXGlassDialog(UIView *dialog) {
    if (!dialog.window || !liquidOn()) return;
    cardsOverWords = YES;
    cardsLevel = [NSStringFromClass(dialog.class) isEqualToString:@"ContextMenuView"] && softDim(dialog) ? 0 : 1;
    glassCards(dialog,0,0);
    cardsOverWords = NO;
}
// The sheets that rise from the bottom ("Hiện trạng thái truy cập", option lists).
static BOOL holdsWeb(UIView *v, int depth) {
    if ([NSStringFromClass(v.class) hasPrefix:@"WK"]) return YES;
    if (depth > 0) for (UIView *sub in v.subviews) if (holdsWeb(sub,depth-1)) return YES;
    return NO;
}
// A thin fill of a card and the same thin fill again on each of its rows: the rows came out
// lighter than the card around them, in stripes. The card's is enough.
static void oneFill(UIView *v, UIView *card, CGFloat alpha, int depth) {
    if (depth > 26 || v.hidden || [v isKindOfClass:PVPane.class] || [v isKindOfClass:UIVisualEffectView.class] || [v isKindOfClass:UILabel.class] || [v isKindOfClass:UIImageView.class]) return;
    CGColorRef raw = v.layer.backgroundColor;
    CGFloat r=0,g=0,b=0,a=0;
    BOOL thin = raw && [[UIColor colorWithCGColor:raw] getRed:&r green:&g blue:&b alpha:&a] && a > .03 && a <= .5 && MAX(r,MAX(g,b))-MIN(r,MIN(g,b)) < .08;
    if (thin && v.bounds.size.height >= 24 && v.bounds.size.width >= 120) {
        if (card && ![v isKindOfClass:UIControl.class] && v.bounds.size.width >= card.bounds.size.width*.9 && fabs(a-alpha) < .12) { v.backgroundColor = UIColor.clearColor; v.layer.backgroundColor = nil; }
        else { card = v; alpha = a; }
    }
    for (UIView *sub in v.subviews) oneFill(sub,card,alpha,depth+1);
}
void PVXGlassSheet(UIView *surface) {
    static char laterKey;
    UIWindow *w = surface.window;
    CGSize size = surface.bounds.size;
    PVPane *pane = objc_getAssociatedObject(surface,&backingKey);
    if (!w || size.width < 200 || size.height < 60) return;
    if (!liquidOn() || PVXPlainLook(surface,YES) || holdsWeb(surface,9)) {
        pane.hidden = YES;
        [sheets removeObject:surface];
        return;
    }
    unanimated(^{
        NSMutableArray<UIView *> *solid = [NSMutableArray array];
        solidParts(surface,size.width,solid,20);
        for (UIView *v in solid) {
            if ([v isKindOfClass:UIControl.class]) { pillFill(v); continue; }   // a grey button stays a button
            v.backgroundColor = UIColor.clearColor; v.layer.backgroundColor = nil; v.opaque = NO;
        }
        CGFloat radius = MAX(surface.layer.cornerRadius,20);
        CGRect frame = surface.bounds;
        // Square at the bottom, where it meets the edge of the screen.
        if (CGRectGetMaxY([surface convertRect:frame toView:w]) >= w.bounds.size.height-1) frame.size.height += radius;
        [backing(surface,frame,radius,YES) words];
    });
    unanimated(^{ oneFill(surface,nil,0,0); });
    if (!sheets) sheets = NSHashTable.weakObjectsHashTable;
    [sheets addObject:surface];
    if (objc_getAssociatedObject(surface,&laterKey)) return;
    objc_setAssociatedObject(surface,&laterKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weak = surface;   // its page is filled in while it rises
    for (NSNumber *wait in @[ @0.05, @0.25, @0.6, @1.2, @2.4 ])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(wait.doubleValue*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            UIView *sheet = weak;
            if (wait.doubleValue > 2 && sheet) objc_setAssociatedObject(sheet,&laterKey,@NO,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (sheet) PVXGlassSheet(sheet);
        });
}

#pragma mark - Pages drawn by Zalo's server

// A part of such a page was drawn anew, with its solid grounds. Only the pages that carry our
// glass or wallpaper are looked at: a sheet, the search.
void PVXZinsPart(UIView *part) {
    static NSHashTable<UIView *> *fresh;
    static BOOL waiting;
    if (!liquidOn() && !appWallOn()) return;
    if (!fresh) fresh = NSHashTable.weakObjectsHashTable;
    [fresh addObject:part];
    if (waiting) return;
    waiting = YES;
    dispatch_async(dispatch_get_main_queue(),^{
        waiting = NO;
        NSArray<UIView *> *parts = fresh.allObjects;
        [fresh removeAllObjects];
        UIView *search = searchUp.viewIfLoaded;
        BOOL searching = NO;
        NSMutableArray<UIView *> *found = [NSMutableArray array];
        // A new part is painted before it is on the page: those are looked at a little later.
        NSHashTable<UIView *> *early = NSHashTable.weakObjectsHashTable;
        for (UIView *v in parts) if (v.window) pageAgain(v); else [early addObject:v];
        if (early.count) dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.3*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ for (UIView *v in early.allObjects) pageAgain(v); });
        for (UIView *v in parts) {
            if (!v.window) continue;
            for (UIView *up = v; up; up = up.superview) {
                if (up == search) { searching = YES; break; }
                if ([sheets containsObject:up]) { if (![found containsObject:up]) [found addObject:up]; break; }
            }
        }
        if (searching && appWallOn()) unanimated(^{ repaint(search); });
        for (UIView *host in found) PVXGlassSheet(host);
    });
}

// The round buttons beside a message (heart, share, who reacted) and the download
// disc of a file: Zalo paints a solid plate, often into the picture itself.
static BOOL dropPlates(UIView *v, CGRect *plate) {
    BOOL had = NO;
    if (flatFill(v)) { v.backgroundColor = UIColor.clearColor; v.layer.backgroundColor = nil; v.opaque = NO; *plate = v.bounds; had = YES; }
    if ([v isKindOfClass:UIButton.class]) {
        UIButton *button = (UIButton *)v;
        UIImage *back = [button backgroundImageForState:UIControlStateNormal], *bare = back ? PVInkWithoutPlate(back) : nil;
        if (bare && PVInkMay(button)) { [button setBackgroundImage:bare forState:UIControlStateNormal]; *plate = button.bounds; had = YES; }
        UIImage *sign = [button imageForState:UIControlStateNormal];
        bare = sign && sign.renderingMode != UIImageRenderingModeAlwaysTemplate ? PVInkWithoutPlate(sign) : nil;
        if (bare && PVInkMay(button)) {
            CGSize s = sign.size;
            CGRect in = button.imageView.frame;
            if (!had) *plate = in.size.width > 4 ? in : CGRectMake((v.bounds.size.width-s.width)/2,(v.bounds.size.height-s.height)/2,s.width,s.height);
            [button setImage:bare forState:UIControlStateNormal];
            had = YES;
        }
    } else if ([v isKindOfClass:UIImageView.class]) {
        UIImage *bare = ((UIImageView *)v).image ? PVInkWithoutPlate(((UIImageView *)v).image) : nil;
        if (bare && PVInkMay(v)) { ((UIImageView *)v).image = bare; *plate = v.bounds; had = YES; }
    }
    return had;
}
static CGRect disc(UIView *v, BOOL hide) {
    static char plateRectKey;
    PVPane *pane = objc_getAssociatedObject(v,&backingKey);
    CGSize size = v.bounds.size;
    if (!v || v.hidden || v.alpha < .05 || size.width < 16 || size.height < 16 || size.width > 130 || size.height > 60) { pane.hidden = YES; return CGRectNull; }
    CGRect plate = CGRectNull;
    BOOL had = dropPlates(v,&plate);
    for (UIView *sub in v.subviews) {
        if (sub.hidden || [sub isKindOfClass:PVPane.class] || [sub isKindOfClass:UILabel.class] ||
            sub.bounds.size.width < size.width*.75 || sub.bounds.size.height < size.height*.75) continue;
        CGRect inner = CGRectNull;
        if (dropPlates(sub,&inner)) { plate = [sub convertRect:inner toView:v]; had = YES; }
        else if ([sub isKindOfClass:UIImageView.class] && !([v isKindOfClass:UIButton.class] && sub == ((UIButton *)v).imageView) && ((UIImageView *)sub).image) {
            hideLine(sub);   // a tinted plate, or the shadow painted for it
            if (!had) { plate = v.bounds; had = YES; }
        }
    }
    // Its size changes with the count in it, so "all of it" is remembered as such.
    BOOL whole = had && fabs(plate.size.width-size.width) < 5 && fabs(plate.size.height-size.height) < 5;
    if (had) objc_setAssociatedObject(v,&plateRectKey,whole ? (id)@YES : [NSValue valueWithCGRect:plate],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    else {
        NSValue *known = objc_getAssociatedObject(v,&plateRectKey);
        if (!known) return CGRectNull;   // no plate of its own: nothing to replace
        plate = [known isKindOfClass:NSNumber.class] ? v.bounds : known.CGRectValue;
    }
    v.layer.shadowOpacity = 0;
    if (hide) { pane.hidden = YES; return plate; }
    if (plate.size.width < 14 || plate.size.height < 14) return CGRectNull;
    backing(v,plate,MIN(plate.size.width,plate.size.height)/2,YES);
    return plate;
}
static void fileDiscs(UIView *v, int depth, int *left) {
    for (UIView *sub in v.subviews) {
        if (--*left < 0) return;
        if (sub.hidden || [sub isKindOfClass:PVPane.class] || [sub isKindOfClass:UILabel.class]) continue;
        CGSize s = sub.bounds.size;
        if (s.width >= 28 && s.width <= 54 && fabs(s.width-s.height) < 2 && sub.layer.cornerRadius >= s.width*.4 && flatFill(sub)) pillFill(sub);
        if (depth > 0) fileDiscs(sub,depth-1,left);
    }
}
// Any small plate that Zalo paints with a colour of its own, whatever the colour.
static void glassPlate(UIView *v, CGFloat radius) {
    PVPane *pane = objc_getAssociatedObject(v,&backingKey);
    CGSize size = v.bounds.size;
    if (!v || v.hidden || v.alpha < .05 || size.width < 12 || size.height < 11) { pane.hidden = YES; return; }
    v.backgroundColor = UIColor.clearColor;
    v.layer.backgroundColor = nil;
    v.opaque = NO;
    v.layer.borderWidth = 0;
    v.layer.shadowOpacity = 0;
    backing(v,v.bounds,MIN(radius,MIN(size.width,size.height)/2),YES);
}
static BOOL chatGlass(UIView *v) {
    return v.window && liquidOn() && [prefs() boolForKey:PVGlassBubbleKey] && !PVXPlainLook(v,YES);
}
// "Heart 2" beside a message. Zalo draws it anew after a tap without laying out the
// message, so its dark plate covered the glass until the chat was opened again.
void PVXGlassReactions(UIView *chip) {
    if (!chatGlass(chip)) return;
    unanimated(^{ disc(chip,NO); });
}
// "Đã gửi", "Đã nhận", "Đã xem" under the last message.
void PVXGlassSeen(UIView *view) {
    if (!chatGlass(view)) return;
    unanimated(^{
        UIView *chip = ivarView(view,@"_seenButton");
        BOOL words = [chip isKindOfClass:UIButton.class] && [(UIButton *)chip currentTitle].length;
        if (!words) { ((PVPane *)objc_getAssociatedObject(chip,&backingKey)).hidden = YES; return; }
        glassPlate(chip,chip.bounds.size.height/2);
        PVInkTree(chip);
    });
}
// The row of faces after holding the heart, with "+" and the crossed heart.
void PVXGlassFaces(UIView *view) {
    if (!chatGlass(view)) return;
    unanimated(^{
        UIView *row = ivarView(view,@"_reactionView");
        glassPlate(row,MIN(26,row.bounds.size.height/2));
        UIView *more = ivarView(view,@"_addReactButton");
        if (more) more.backgroundColor = [UIColor colorWithWhite:1 alpha:.16];   // it lies on the row's glass
        glassPlate(ivarView(view,@"_removeReactButton"),40);
        // The little tail painted in the old plate's colour.
        UIView *up = view.superview;
        for (int i = 0; up && i < 3; i++, up = up.superview) if ([NSStringFromClass(up.class) isEqualToString:@"ReactionView"]) {
            ivarView(up,@"_pointImageView").alpha = 0;
            break;
        }
    });
}
// A row of Zalo's settings, after it has been filled in.
void PVXSettingRow(UIView *cell) {
    if (!cell.window || !appWallOn() || !liquidOn() || !PVInkOn()) return;
    unanimated(^{
        PVInkLead((UIImageView *)ivarView(cell,@"_iconImageView"));
        UIView *value = [cell isKindOfClass:NSClassFromString(@"RightTitleSettingCell")] ? ivarView(cell,@"_rightTitleLabel") : nil;
        PVInkValue((UILabel *)value);
    });
}
// The account at the top of "Tài khoản và bảo mật". Its frame gets its size after the row
// has been looked at, so it was taken for an empty one.
void PVXAccountCard(UIView *cell) {
    UIView *card = ivarView(cell,@"_zdsContentView");
    if (!card || !cell.window || !appWallOn() || !liquidOn() || ![prefs() boolForKey:PVInboxGlassKey] || PVXPlainLook(cell,NO)) return;
    unanimated(^{
        UIView *content = contentOf(cell);
        ((PVPane *)objc_getAssociatedObject(content,&backingKey)).hidden = YES;
        PVInkWords(card);
        NSMutableArray<UIView *> *solid = [NSMutableArray array];
        solidParts(card,card.bounds.size.width,solid,3);
        for (UIView *v in solid) { v.backgroundColor = UIColor.clearColor; v.layer.backgroundColor = nil; v.opaque = NO; }
        glassPlate(card,16);
    });
}
void PVXBubbleWords(UIView *cell) { if (chatGlass(cell)) PVInkBubble(cell); }
BOOL PVXManyTabs(id configuration) {
    if (!liquidOn() || ![configuration respondsToSelector:NSSelectorFromString(@"zds_layoutMode")]) return NO;
    @try {
        if ([[configuration valueForKey:@"zds_layoutMode"] integerValue] != 1) return NO;
        id source = [configuration valueForKey:@"zds_dataSourceProvider"];
        if (![source respondsToSelector:@selector(items)]) return NO;
        NSArray *items = [source valueForKey:@"items"];
        return [items isKindOfClass:NSArray.class] && items.count >= 6;
    } @catch (NSException *e) { return NO; }
}
CGFloat PVXLineLift(void) { return liquidOn() && (appWallOn() || chatWallOn()) ? 5 : 0; }
// A pressed or open conversation: Zalo painted the whole width blue, corner to corner.
// Now the row's own glass lights up. Gives the colour to use in place of Zalo's.
@interface PVRowLight : UIView
@end
@implementation PVRowLight
@end
static UIView *rowOf(UIView *v) {
    for (int i = 0; v && i < 4; i++, v = v.superview) if ([v isKindOfClass:UICollectionViewCell.class]) return v;
    return nil;
}
UIColor *PVXRowPaint(UIView *content, UIColor *color) {
    if (!color || !liquidOn() || !appWallOn() || ![prefs() boolForKey:PVInboxGlassKey] || PVXPlainLook(content,NO)) return color;
    CGFloat r=0,g=0,b=0,a=0;
    UIColor *plain = [color resolvedColorWithTraitCollection:content.traitCollection];
    if (![plain getRed:&r green:&g blue:&b alpha:&a] || a < .3 || b-r < .12) return color;   // only the blue
    UIView *row = rowOf(content);
    dispatch_async(dispatch_get_main_queue(),^{ PVXRowLight(row); });
    return UIColor.clearColor;
}
void PVXRowLight(UIView *cell) {
    static char lightKey;
    if (![cell isKindOfClass:UICollectionViewCell.class]) return;
    UICollectionViewCell *row = (id)cell;
    PVRowLight *light = objc_getAssociatedObject(row,&lightKey);
    BOOL on = (row.selected || row.highlighted) && row.window && liquidOn() && appWallOn() &&
        [prefs() boolForKey:PVInboxGlassKey] && !PVXPlainLook(row,NO);
    if (!on && !light) return;
    unanimated(^{
        PVRowLight *mine = light;
        if (!mine) {
            mine = [PVRowLight new];
            mine.userInteractionEnabled = NO;
            objc_setAssociatedObject(row,&lightKey,mine,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        UIView *host = row.contentView;
        if (on && mine.superview != host) [host addSubview:mine];
        mine.frame = CGRectInset(host.bounds,7,2.5);
        mine.layer.cornerRadius = MIN(20,mine.bounds.size.height/2);
        mine.layer.cornerCurve = kCACornerCurveContinuous;
        mine.backgroundColor = [UIColor colorWithWhite:row.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark ? 1 : 0 alpha:.1];
        mine.hidden = !on;
    });
}
void PVXGlassChatButtons(UIView *cell) {
    if (!cell.window || !liquidOn() || ![prefs() boolForKey:PVGlassBubbleKey] || PVXPlainLook(cell,YES)) return;
    unanimated(^{
        UIView *react = ivarView(cell,@"_reactionButton"), *back = ivarView(cell,@"_reactionBGImageView");
        // Two parts make the heart: a plate and the button on it. One piece of glass for both.
        CGRect under = back && back != react && !back.hidden && back.superview ? disc(back,NO) : CGRectNull;
        CGRect face = react.superview && back.superview ? [react convertRect:react.bounds toView:back] : CGRectNull;
        disc(react,!CGRectIsNull(under) && CGRectContainsPoint(CGRectInset(under,-2,-2),CGPointMake(CGRectGetMidX(face),CGRectGetMidY(face))));
        disc(ivarView(cell,@"_accessoryButton"),NO);
        PVXGlassAccessory(ivarView(cell,@"_accessoryView"));
        PVXGlassFooter(ivarView(cell,@"_footerView"));
        PVXGlassRolled(ivarView(cell,@"_rolledMediaView"));
        glassPlate(ivarView(cell,@"_convertToTextButton"),10);
        disc(ivarView(cell,@"_reactionListView"),NO);
        if ([NSStringFromClass(cell.class) containsString:@"File"]) { int left = 70; fileDiscs(cell,6,&left); }
    });
    PVXGlassSeen(ivarView(cell,@"_seenView"));
}
// "Chia sẻ" and the others beside a photo: buttons in a view of their own.
void PVXGlassAccessory(UIView *view) {
    if (!view || view.hidden || !chatGlass(view)) return;
    unanimated(^{
        for (UIView *sub in view.subviews) {
            if ([sub isKindOfClass:PVPane.class] || [sub isKindOfClass:UILabel.class]) continue;
            if ([sub isKindOfClass:UIControl.class]) { disc(sub,NO); continue; }
            for (UIView *in in sub.subviews) if ([in isKindOfClass:UIControl.class]) disc(in,NO);
        }
    });
}
// "A được B duyệt vào cộng đồng" and other news of a group, a white pill between messages.
void PVXGlassNotice(UIView *cell) {
    UIView *pill = ivarView(cell,@"_bubbleView");
    if (!pill || pill.hidden || pill.bounds.size.height < 16 || pill.bounds.size.width < 40 || !chatGlass(cell)) return;
    unanimated(^{
        if (flatFill(pill)) { pill.backgroundColor = UIColor.clearColor; pill.layer.backgroundColor = nil; pill.opaque = NO; }
        pill.layer.borderWidth = 0;
        backing(pill,pill.bounds,pill.layer.cornerRadius > 0 ? pill.layer.cornerRadius : MIN(14,pill.bounds.size.height/2),YES);
    });
}
// A grey of any strength, see-through ones included.
static BOOL greyFill(UIView *v) {
    UIColor *color = v.backgroundColor;
    if (!color && v.layer.backgroundColor) color = [UIColor colorWithCGColor:v.layer.backgroundColor];
    CGFloat r=0,g=0,b=0,a=0;
    return color && [[color resolvedColorWithTraitCollection:v.traitCollection] getRed:&r green:&g blue:&b alpha:&a] &&
        a > .03 && MAX(r,MAX(g,b))-MIN(r,MIN(g,b)) < .14;
}
static void dropFill(UIView *v) { v.backgroundColor = UIColor.clearColor; v.layer.backgroundColor = nil; v.opaque = NO; }
// "Sao chép số điện thoại" and its kind, under a message.
void PVXGlassFooter(UIView *footer) {
    if (!footer || footer.hidden || !chatGlass(footer) || footer.bounds.size.height < 18) return;
    unanimated(^{
        NSMutableArray<UIView *> *plates = [NSMutableArray array];
        for (UIView *item in footer.subviews)
            if (![item isKindOfClass:PVPane.class] && !item.hidden && (greyFill(item) || objc_getAssociatedObject(item,&backingKey))) [plates addObject:item];
        if (!plates.count && (greyFill(footer) || objc_getAssociatedObject(footer,&backingKey))) [plates addObject:footer];
        if (greyFill(footer)) dropFill(footer);
        for (UIView *v in plates) {
            CGFloat radius = MAX(MAX(v.layer.cornerRadius,footer.layer.cornerRadius),12);
            dropFill(v);
            if (v.bounds.size.height >= 18 && v.bounds.size.height <= 90) backing(v,v.bounds,MIN(radius,v.bounds.size.height/2),YES);
        }
    });
}
// "Ảnh đã hết hạn": a black slab where the photo was. In a bubble the bubble's glass is
// enough; on its own it is given a sheet.
void PVXGlassRolled(UIView *view) {
    if (!view || view.hidden || !chatGlass(view) || view.bounds.size.width < 60 || view.bounds.size.height < 60) return;
    unanimated(^{
        NSMutableArray<UIView *> *solid = [NSMutableArray array];
        solidParts(view,view.bounds.size.width,solid,3);
        for (UIView *v in solid) dropFill(v);
        if (PVGlassBubbleBehind(view)) ((PVPane *)objc_getAssociatedObject(view,&backingKey)).hidden = YES;
        else backing(view,view.bounds,16,YES);
    });
}
// "15" after tapping the heart fifteen times. The count comes and goes with its own fade.
void PVXGlassCount(UIView *view, BOOL on) {
    static char hueKey;
    UILabel *count = (UILabel *)ivarView(view,@"_countLabel");
    if (![count isKindOfClass:UILabel.class] || !liquidOn() || (on && PVXPlainLook(view,YES))) return;
    UIColor *hue = objc_getAssociatedObject(count,&hueKey);
    if (!hue && count.backgroundColor && CGColorGetAlpha(count.backgroundColor.CGColor) > .5) {
        hue = [count.backgroundColor colorWithAlphaComponent:.55];
        objc_setAssociatedObject(count,&hueKey,hue,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!hue) return;
    unanimated(^{
        dropFill(count);
        PVPane *pane = paneUnder(count,count.bounds.size.height/2);
        [pane stain:hue];
        pane.hidden = !on;
    });
}
// "Người này chưa là bạn" over the messages, with its three buttons.
void PVXGlassStranger(UIView *bar) {
    PVPane *pane = objc_getAssociatedObject(bar,&backingKey);
    CGSize size = bar.bounds.size;
    if (!chatGlass(bar) || size.width < 200 || size.height < 40) { pane.hidden = YES; return; }
    unanimated(^{
        NSMutableArray<UIView *> *solid = [NSMutableArray array];
        solidParts(bar,size.width,solid,3);
        for (UIView *v in solid) if (![v isKindOfClass:UIControl.class]) dropFill(v);
        dropFill(bar);
        UIView *box = bar.superview;
        if (box.bounds.size.height <= size.height+12 && flatFill(box)) dropFill(box);
        for (NSString *name in @[ @"_button1", @"_button2", @"_button3" ]) {
            UIView *button = ivarView(bar,name);
            button.layer.borderWidth = 0;
            glassButton(button);
        }
        // Messages pass under it.
        [backing(bar,CGRectInset(bar.bounds,4,3),20,YES) dense];
        PVInkTree(bar);
    });
}
// The search row of "Gửi danh thiếp" and the other share pages. The row, the field and the
// field's own plate each had a piece of glass, none of them in the same place.
void PVXGlassShareSearch(UIView *row) {
    PVPane *pane = objc_getAssociatedObject(row,&backingKey);
    UIView *field = named(row,@"TextField",6);
    CGRect at = field ? [field convertRect:field.bounds toView:row] : CGRectNull;
    if (!row.window || !liquidOn() || PVXPlainLook(row,NO) || CGRectIsNull(at) || at.size.height < 18) { pane.hidden = YES; return; }
    unanimated(^{
        for (UIView *v = field; v && v != row.superview; v = v.superview) {
            if (greyFill(v)) dropFill(v);
            v.layer.borderWidth = 0;
            for (UIView *sub in v.subviews) {
                if ([sub isKindOfClass:PVPane.class] || [sub isKindOfClass:UILabel.class] || sub.bounds.size.width < at.size.width*.8) continue;
                if ([sub isKindOfClass:UIImageView.class] || [NSStringFromClass(sub.class) containsString:@"Background"]) sub.alpha = 0;
            }
            if (v != row) ((PVPane *)objc_getAssociatedObject(v,&backingKey)).hidden = YES;
        }
        CGRect room = CGRectInfinite;
        if (row.clipsToBounds) room = row.bounds;
        for (UIView *up = row.superview; up && ![up isKindOfClass:UIScrollView.class]; up = up.superview) {
            for (PVPane *old in @[ objc_getAssociatedObject(up,&backingKey) ?: (id)NSNull.null, objc_getAssociatedObject(up,&rowKey) ?: (id)NSNull.null ])
                if ([old isKindOfClass:PVPane.class]) old.hidden = YES;
            if (up.clipsToBounds) room = CGRectIntersection(room,[up convertRect:up.bounds toView:row]);
        }
        // Around the words, as tall as the row lets it be, as wide as the rows below.
        CGFloat middle = CGRectGetMidY(at), half = 18;
        if (!CGRectIsInfinite(room)) half = MIN(half,MIN(middle-CGRectGetMinY(room),CGRectGetMaxY(room)-middle)-1);
        half = MAX(half,12);
        backing(row,CGRectMake(7,middle-half,row.bounds.size.width-14,2*half),half,YES);
    });
}
// The bar at the bottom of those pages: whom it goes to, the send button, "Gửi kèm số điện
// thoại". Cleared with the rest of the page, its words lay among the names behind it.
void PVXGlassShareBar(UIView *bar) {
    PVPane *pane = objc_getAssociatedObject(bar,&backingKey);
    CGSize size = bar.bounds.size;
    if (!bar.window || bar.hidden || !liquidOn() || PVXPlainLook(bar,NO) || size.width < 200 || size.height < 40) {
        pane.hidden = YES;
        [sheets removeObject:bar];
        return;
    }
    unanimated(^{
        NSMutableArray<UIView *> *solid = [NSMutableArray array];
        solidParts(bar,size.width,solid,4);
        for (UIView *v in solid) if (![v isKindOfClass:UIControl.class]) dropFill(v);
        dropFill(bar);
        UIView *send = ivarView(bar,@"_sendButton");
        if (send && greyFill(send)) dropFill(send);   // a square of the old bar around the round button
        hideLineIn(bar);
        bar.layer.shadowOpacity = 0;
        bar.layer.mask = nil;
        CGRect frame = bar.bounds;
        frame.size.height += 24;   // round at the top, straight on under the keyboard
        [backing(bar,frame,22,YES) dense];
        PVInkTree(bar);
    });
    if (!sheets) sheets = NSHashTable.weakObjectsHashTable;
    [sheets addObject:bar];
}
// One of Zalo's own round-ended buttons, made of glass whatever it was painted with.
static void glassButton(UIView *button) {
    CGSize size = button.bounds.size;
    if (!button || button.hidden || size.height < 20 || size.height > 60 || size.width < 40) return;
    if ([button isKindOfClass:UIButton.class] && [(UIButton *)button currentBackgroundImage]) [(UIButton *)button setBackgroundImage:nil forState:UIControlStateNormal];
    dropFill(button);
    backing(button,button.bounds,size.height/2,YES);
}
// A row of "Lời mời kết bạn". A new one was a blue band from edge to edge: now its glass is
// blue. `fresh`: Zalo has just decided the colour again.
void PVXGlassAsk(UIView *cell, BOOL fresh) {
    static char hueKey;
    UIView *content = contentOf(cell);
    if (!content || !liquidOn() || !appWallOn() || ![prefs() boolForKey:PVInboxGlassKey] || PVXPlainLook(cell,NO)) return;
    if (fresh) objc_setAssociatedObject(cell,&hueKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    unanimated(^{
        for (UIView *v in @[ cell, content ]) {
            CGFloat r=0,g=0,b=0,a=0;
            if (![[v.backgroundColor resolvedColorWithTraitCollection:v.traitCollection] getRed:&r green:&g blue:&b alpha:&a] || a < .05 || b-r < .1) continue;
            objc_setAssociatedObject(cell,&hueKey,[UIColor colorWithRed:r green:g blue:b alpha:.45],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            dropFill(v);
        }
        if (!cell.window || content.bounds.size.height < 40 || content.bounds.size.height > 320) return;
        glassButton(ivarView(cell,@"_denyButton"));
        glassButton(ivarView(cell,@"_addFriendButton"));
        UIView *words = ivarView(cell,@"_messageContainButton");
        if (words.layer.borderWidth > 0) words.layer.borderColor = [UIColor colorWithWhite:1 alpha:.22].CGColor;
        [backing(content,CGRectInset(content.bounds,7,2.5),16,YES) stain:objc_getAssociatedObject(cell,&hueKey)];
    });
}
// "Đã nhận | Đã gửi": a solid band under the header. Rows go under it, so it carries a
// piece of the wallpaper below its glass.
void PVXGlassMenuBar(UIView *bar) {
    CGSize size = bar.bounds.size;
    if (!bar.window || !liquidOn() || !appWallOn() || PVXPlainLook(bar,NO) || size.height < 28 || size.height > 56 || size.width < bar.window.bounds.size.width*.8) return;
    unanimated(^{
        dropFill(bar);
        for (UIView *v in bar.subviews) if (![v isKindOfClass:PVPane.class] && ![v isKindOfClass:PVWallSlice.class] && v.bounds.size.height > 20 && greyFill(v)) dropFill(v);
        rowLines(bar,size.width,1);
        headerCover(bar,1);
        coverIn(bar).layer.zPosition = -3;
        PVPane *pane = backing(bar,CGRectInset(bar.bounds,8,2),(size.height-4)/2,YES);
        pane.layer.zPosition = -2;
        if (coverIn(bar)) [bar insertSubview:pane aboveSubview:coverIn(bar)];
        PVInkTree(bar);
    });
}
// The menu of a shop or an official account, in the place of the composer. The strip, the button
// that goes back to the keyboard and each choice have a solid ground of their own.
static void bareGrounds(UIView *v, int depth) {
    if ([v isKindOfClass:PVPane.class] || [v isKindOfClass:PVWallSlice.class] || [v isKindOfClass:UILabel.class] || [v isKindOfClass:UIImageView.class]) return;
    if (greyFill(v)) { if (v.bounds.size.width <= 2 || v.bounds.size.height <= 2) v.alpha = .35; else dropFill(v); }
    if (depth > 0) for (UIView *sub in v.subviews) bareGrounds(sub,depth-1);
}
void PVXGlassShopMenu(UIView *bar) {
    CGSize size = bar.bounds.size;
    if (!bar.window || !liquidOn() || !(chatWallOn() || appWallOn()) || PVXPlainLook(bar,YES) || size.height < 30 || size.height > 80 || size.width < bar.window.bounds.size.width*.8) return;
    unanimated(^{
        bareGrounds(bar,4);
        UIView *board = bar.superview;
        if (board.bounds.size.height <= 140 && greyFill(board)) dropFill(board);
        // Under the menu Zalo lays a plain view in its footer colour, down to the edge of the screen.
        // It does not move with the menu: from the middle of it on, the page was a solid strip.
        for (UIView *foot in board.subviews) {
            CGRect f = foot.frame;
            if (foot == bar || foot.class != UIView.class || foot.hidden || foot.subviews.count || f.size.width < size.width*.95 ||
                f.size.height < 20 || f.size.height > 160 || fabs(CGRectGetMinY(f)-CGRectGetMinY(bar.frame)) > 60 || !greyFill(foot)) continue;
            dropFill(foot);
            static int said;
            if (said++ < 6) PVLog(@"ui: cover extra=shopstrip height=%.0f off=%.0f",f.size.height,fabs(CGRectGetMinY(f)-CGRectGetMinY(bar.frame)));
        }
        [backing(bar,CGRectInset(bar.bounds,6,3),(size.height-6)/2,YES) wordsAt:2];
        PVInkTree(bar);
        // The choices that open over one of them.
        for (UIView *list in board.subviews) {
            if (list == bar || [list isKindOfClass:PVPane.class] || list.layer.cornerRadius <= 0 || list.bounds.size.width < 60 || list.bounds.size.height < 30 ||
                (!greyFill(list) && !objc_getAssociatedObject(list,&backingKey))) continue;
            BOOL choices = NO;
            for (UIView *sub in list.subviews) if ([sub isKindOfClass:UIScrollView.class] || [sub isKindOfClass:UIButton.class]) choices = YES;
            if (!choices) continue;
            bareGrounds(list,4);
            PVPane *pane = backing(list,list.bounds,MAX(12,list.layer.cornerRadius),YES);
            pane.autoresizingMask = UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
            [pane wordsAt:1];
        }
    });
}
void PVXShopMenuSoon(UIView *bar) {
    PVXGlassShopMenu(bar);
    __weak UIView *weak = bar;
    for (NSNumber *wait in @[ @0.0, @0.3 ])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(wait.doubleValue*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ if (weak) PVXGlassShopMenu(weak); });
}
// The black ring between a profile picture and the page.
void PVXProfileFace(UIView *face) {
    if (!face.window || !liquidOn() || !appWallOn()) return;
    unanimated(^{
        UIView *plate = ivarView(face,@"avatarBackgroundView");
        if (plate && greyFill(plate)) dropFill(plate);
        dropRings(face,2);
    });
}
// The song of a profile, in the header.
void PVXGlassSong(UIView *badge) {
    CGSize size = badge.bounds.size;
    PVPane *pane = objc_getAssociatedObject(badge,&backingKey);
    if (!badge.window || !liquidOn() || size.height < 20 || size.height > 60 || size.width < 20) { pane.hidden = YES; return; }
    unanimated(^{
        CGRect plate = pane ? badge.bounds : CGRectNull;
        if (greyFill(badge)) { dropFill(badge); plate = badge.bounds; }
        for (UIView *v in badge.subviews) {
            if ([v isKindOfClass:PVPane.class] || [v isKindOfClass:UIControl.class] || [v isKindOfClass:UILabel.class] || v.hidden ||
                v.bounds.size.width < size.width*.7 || v.bounds.size.height < size.height*.7) continue;
            BOOL blur = [v isKindOfClass:UIVisualEffectView.class];
            if (!blur && !greyFill(v)) continue;
            plate = v.frame;
            if (blur) v.alpha = 0; else dropFill(v);
        }
        if (!CGRectIsNull(plate)) backing(badge,plate,plate.size.height/2,YES);
    });
}
// "Đăng bài", floating over a profile.
// Leans on the right side of the screen: there the glass goes on past the edge, so that
// only its left end is round.
static CGRect leaning(UIView *pill) {
    CGRect f = pill.bounds;
    if (pill.superview && CGRectGetMaxX(pill.frame) >= pill.superview.bounds.size.width - 1) f.size.width += f.size.height;
    return f;
}
// "Vị trí rời trò chuyện".
void PVXGlassLeft(UIView *pill) {
    CGSize size = pill.bounds.size;
    static char had;
    if (!chatGlass(pill) || size.height < 20 || size.height > 80 || size.width < 20) return;
    unanimated(^{
        if (greyFill(pill)) { dropFill(pill); objc_setAssociatedObject(pill,&had,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        if (!objc_getAssociatedObject(pill,&had)) return;
        pill.layer.shadowOpacity = 0;            // would show through the glass
        backing(pill,leaning(pill),size.height/2,YES);
    });
}
// "Tin chưa đọc", "Tin nhắn mới" and "Bạn được nhắc tên": the white is a picture behind the words.
void PVXGlassPopup(UIButton *button) {
    CGSize size = button.bounds.size;
    static char had;
    if (![button isKindOfClass:UIButton.class] || !chatGlass(button) || size.height < 20 || size.height > 80 || size.width < 20) return;
    unanimated(^{
        if ([button backgroundImageForState:UIControlStateNormal]) {
            for (NSNumber *state in @[ @(UIControlStateNormal), @(UIControlStateHighlighted), @(UIControlStateSelected) ]) [button setBackgroundImage:nil forState:state.unsignedIntegerValue];
            objc_setAssociatedObject(button,&had,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!objc_getAssociatedObject(button,&had)) return;
        button.layer.shadowOpacity = 0;
        backing(button,leaning(button),size.height/2,YES);
    });
}
void PVXGlassFloat(UIView *button) {
    CGSize size = button.bounds.size;
    static char plateKey;
    if (!button.window || !liquidOn() || PVXPlainLook(button,NO) || size.height < 24 || size.height > 80 || size.width < 40) return;
    unanimated(^{
        UIView *edge = ivarView(button,@"_borderView");
        NSNumber *known = objc_getAssociatedObject(button,&plateKey);
        UIView *plate = known ? (known.boolValue && edge ? edge : button) : nil;
        for (UIView *v in edge ? @[ button, edge ] : @[ button ]) {
            if (greyFill(v)) { if (!plate || v == edge) plate = v; dropFill(v); }
            v.layer.borderWidth = 0;
            v.layer.shadowOpacity = 0;
            for (CALayer *layer in v.layer.sublayers)
                if (![layer.delegate isKindOfClass:UIView.class] && layer.backgroundColor && greyOrEmpty(layer.backgroundColor)) { layer.backgroundColor = nil; if (!plate) plate = v; }
        }
        if (!plate) return;
        objc_setAssociatedObject(button,&plateKey,@(plate == edge),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        backing(plate,plate.bounds,plate.bounds.size.height/2,YES);
    });
}
// "Mới" beside a row: green glass, and words that read on it.
void PVXGlassNew(UIView *badge) {
    CGFloat r=0,g=0,b=0,a=0;
    UIColor *fill = badge.layer.backgroundColor ? [UIColor colorWithCGColor:badge.layer.backgroundColor] : nil;
    BOOL hued = [fill getRed:&r green:&g blue:&b alpha:&a] && a > .5 && MAX(r,MAX(g,b))-MIN(r,MIN(g,b)) >= .25;
    PVXGlassBadge(badge);
    if (!hued || !liquidOn() || badge.bounds.size.height < 14 || badge.bounds.size.height > 28) return;
    UILabel *words = badgeLabel(badge,0);
    if (badge.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark) words.textColor = UIColor.whiteColor;
}
// "Với bạn bè", "Nhạc", "Album" under a new post: Zalo gives them their colour as a
// picture for each state, and again whenever one changes.
void PVXGlassPostAction(UIView *button) {
    if (button.window && liquidOn() && [button isKindOfClass:UIButton.class]) {
        UIControlState states[] = { UIControlStateNormal, UIControlStateHighlighted, UIControlStateSelected, UIControlStateDisabled };
        for (int i = 0; i < 4; i++)
            if ([(UIButton *)button backgroundImageForState:states[i]]) [(UIButton *)button setBackgroundImage:nil forState:states[i]];
    }
    PVXGlassAction(button);
}
UIColor *PVXPostActionPaint(UIView *button, UIColor *color) {
    PVPane *pane = objc_getAssociatedObject(button,&backingKey);
    return pane && !pane.hidden && liquidOn() && color && greyOrEmpty([color resolvedColorWithTraitCollection:button.traitCollection].CGColor) ? UIColor.clearColor : color;
}
// "Vị trí", "Tài liệu" and the rest of the "•••" board: disc and sign are one picture. The
// sign is lifted off, and glass in the disc's colour takes the disc's place.
void PVXGlassFunction(UIView *cell) {
    static char fromKey, liftKey, hueKey, waitKey;
    UIImageView *view = (UIImageView *)ivarView(cell,@"_thumbImageView");
    if (![view isKindOfClass:UIImageView.class] || !view.superview) return;
    UIImage *now = view.image, *source = now ? objc_getAssociatedObject(now,&fromKey) : nil;
    BOOL on = cell.window && liquidOn() && [prefs() boolForKey:PVComposerGlassKey] && !PVXPlainLook(cell,YES);
    if (!on) {
        if (!cell.window) return;
        if (source) view.image = source;
        if (source) noUnder(view);
        return;
    }
    static NSMapTable<UIImage *,UIImage *> *known;   // neither side is kept alive by it
    if (!known) known = NSMapTable.weakToWeakObjectsMapTable;
    if (now && !source) {
        id lifted = objc_getAssociatedObject(now,&liftKey) ?: [known objectForKey:now];
        CGImageRef raw = now.CGImage;
        if (!lifted && raw) {
            lifted = NSNull.null;
            CGFloat w = CGImageGetWidth(raw), h = CGImageGetHeight(raw), fit = MIN(1,192/MAX(1,MAX(w,h)));
            int cols = MAX(1,(int)lround(w*fit)), rows = MAX(1,(int)lround(h*fit));
            unsigned char *px = calloc((size_t)cols*rows,4);
            CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
            CGContextRef c = px ? CGBitmapContextCreate(px,cols,rows,8,4*cols,space,(CGBitmapInfo)kCGImageAlphaPremultipliedLast) : NULL;
            float hue[3];
            if (c) {
                CGContextDrawImage(c,CGRectMake(0,0,cols,rows),raw);
                CGContextFlush(c);
                if (pvLiftDisc(px,cols,rows,hue)) {
                    CGImageRef sign = CGBitmapContextCreateImage(c);
                    UIImage *made = sign ? [[UIImage imageWithCGImage:sign scale:MAX(.1,now.scale*fit) orientation:now.imageOrientation]
                        imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal] : nil;
                    if (sign) CGImageRelease(sign);
                    if (made) {
                        objc_setAssociatedObject(made,&fromKey,now,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        objc_setAssociatedObject(made,&hueKey,[UIColor colorWithRed:hue[0] green:hue[1] blue:hue[2] alpha:.6],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        lifted = made;
                        [known setObject:made forKey:now];
                    }
                }
                CGContextRelease(c);
            }
            CGColorSpaceRelease(space);
            free(px);
            if (lifted == (id)NSNull.null) objc_setAssociatedObject(now,&liftKey,lifted,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if ([lifted isKindOfClass:UIImage.class]) view.image = now = lifted;
    }
    UIColor *hue = now ? objc_getAssociatedObject(now,&hueKey) : nil;
    unanimated(^{
        CGSize s = view.bounds.size;
        if (hue && s.width >= 24 && fabs(s.width-s.height) < 3)
            [paneUnder(view,MIN(s.width,s.height)/2) stain:hue];
        else noUnder(view);
    });
    // Pictures from the network come after the board is laid out. Looked for often at first: a
    // disc that is there already and only then turns to glass is a blink.
    if (hue || objc_getAssociatedObject(cell,&waitKey)) return;
    objc_setAssociatedObject(cell,&waitKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weak = cell;
    for (NSNumber *wait in @[ @.03, @.08, @.16, @.3, @.6, @1.2 ])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(wait.doubleValue*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            UIView *again = weak;
            if (again.window) PVXGlassFunction(again);
            if (again && wait.doubleValue > 1) objc_setAssociatedObject(again,&waitKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        });
}
// The photo grid pulled up over a new post or a chat. The page under it had its colours
// cleared, this grid's too, and the unfinished post showed between the photos.
void PVXPickerCover(UIView *picker) {
    UIWindow *w = picker.window;
    if (!w) return;
    PVWallSlice *cover = coverIn(picker);
    CGRect at = [picker convertRect:picker.bounds toView:w];
    BOOL full = appWallOn() && at.size.width >= w.bounds.size.width*.9 && at.size.height >= w.bounds.size.height*.7 && at.origin.y < w.bounds.size.height*.2;
    if (!full && !cover) return;
    if (!appImage) appImage = wallImage(PVXAppWallURL());
    if (!appImage) return;
    unanimated(^{
        PVWallSlice *mine = cover;
        if (!mine) {
            mine = [[PVWallSlice alloc] initWithPicture:appImage soften:1];
            if (!covers) covers = NSHashTable.weakObjectsHashTable;
            [covers addObject:mine]; watchCovers();
        }
        if (mine.superview != picker) [picker insertSubview:mine atIndex:0];
        else lowest(mine,picker);
        if (!CGRectEqualToRect(mine.frame,picker.bounds)) mine.frame = picker.bounds;
        mine.hidden = !full;
        [mine align];
    });
}
// Under the message field: the "•••" board. Stickers and emoji have a panel of their
// own on it, and behind the system keyboard there is nothing to dress.
void PVXGlassBoard(UIView *board) {
    CGSize size = board.bounds.size;
    PVPane *pane = objc_getAssociatedObject(board,&backingKey);
    BOOL shown = NO, own = NO;
    for (UIView *v in board.subviews) {
        if (v.hidden || v.alpha < .05 || [v isKindOfClass:PVPane.class] || v.bounds.size.height < 90 || v.bounds.size.width < size.width*.7) continue;
        shown = YES;
        if (named(v,@"StickerPanel",4) || named(v,@"EmojiKeyboard",4)) own = YES;
    }
    if (!board.window || !shown || size.height < 90 || !liquidOn() || ![prefs() boolForKey:PVComposerGlassKey] || PVXPlainLook(board,YES)) {
        pane.hidden = YES;
        [sheets removeObject:board];
        return;
    }
    unanimated(^{
        NSMutableArray<UIView *> *solid = [NSMutableArray array];
        solidParts(board,size.width,solid,5);
        for (UIView *v in solid) {
            if ([v isKindOfClass:UIControl.class]) continue;
            v.backgroundColor = UIColor.clearColor; v.layer.backgroundColor = nil; v.opaque = NO;
        }
        if (own) { pane.hidden = YES; return; }
        CGRect frame = board.bounds;
        frame.size.height += 24;   // round at the top, straight on along the bottom of the screen
        BOOL photos = NO;
        for (UIView *v in board.subviews) if (!v.hidden && named(v,@"MediaPicker",4)) photos = YES;
        // Photos fill the board to its corners; the pane's own corners stuck out behind them.
        if (photos) frame = CGRectInset(frame,-24,-1);
        backing(board,frame,photos ? 0 : 24,YES);
    });
    if (!sheets) sheets = NSHashTable.weakObjectsHashTable;
    [sheets addObject:board];
}
void PVXBarLines(UIView *bar) {
    if (bar.window && liquidOn() && (appWallOn() || chatWallOn())) rowLines(bar,bar.bounds.size.width,2);
}
// The message being answered, above the field.
void PVXGlassQuote(UIView *quote) {
    CGSize size = quote.bounds.size;
    PVPane *pane = objc_getAssociatedObject(quote,&backingKey);
    if (!quote.window || size.width < 200 || size.height < 24 || !liquidOn() || ![prefs() boolForKey:PVComposerGlassKey] || PVXPlainLook(quote,YES)) {
        pane.hidden = YES;
        [sheets removeObject:quote];
        return;
    }
    unanimated(^{
        quote.backgroundColor = UIColor.clearColor;
        quote.layer.backgroundColor = nil;
        quote.opaque = NO;
        quote.layer.mask = nil;   // system glass does not draw inside a mask or a faded view
        if (quote.alpha > .8) quote.alpha = 1;   // fading out: leave it
        // Clear glass let the words of the chat stand among its own: two lines that could not be read.
        [backing(quote,CGRectInset(quote.bounds,6,2),MIN(16,(size.height-4)/2),YES) wordsAt:2];
        PVInkTree(quote);
    });
    if (!sheets) sheets = NSHashTable.weakObjectsHashTable;
    [sheets addObject:quote];
}
// The small triangle under a speech bubble. System glass has no such shape, so a small
// round bead hangs under the bubble instead, like the dots of a thought.
static char tailKey;
static UIView *bubbleTail(UIView *in, UIView *bubble, int depth) {
    CGSize size = bubble.bounds.size;
    for (UIView *sub in in.subviews) {
        if (sub == bubble || sub.hidden || [bubble isDescendantOfView:sub] || [sub isDescendantOfView:bubble] || [sub isKindOfClass:PVPane.class]) {
            if (sub == bubble || sub.hidden || [sub isKindOfClass:PVPane.class] || [sub isDescendantOfView:bubble]) continue;
        } else {
            CGRect r = [sub convertRect:sub.bounds toView:bubble];
            if (r.size.width >= 3 && r.size.width <= 24 && r.size.height >= 3 && r.size.height <= 24 && !sub.subviews.count &&
                CGRectGetMidY(r) > size.height-4 && CGRectGetMidY(r) < size.height+13 &&
                CGRectGetMidX(r) > 0 && CGRectGetMidX(r) < size.width) return sub;
        }
        UIView *found = depth < 3 ? bubbleTail(sub,bubble,depth+1) : nil;
        if (found) return found;
    }
    return nil;
}
static void glassTail(UIView *tail, UIView *bubble) {
    UIView *host = bubble.superview;
    if (!host) return;
    PVPane *bead = objc_getAssociatedObject(tail,&tailKey);
    if (!bead) {
        bead = [PVPane new];
        objc_setAssociatedObject(tail,&tailKey,bead,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [bead useGlass];
    hideLine(tail);
    CGRect at = [tail convertRect:tail.bounds toView:host], over = [bubble convertRect:bubble.bounds toView:host];
    CGRect frame = CGRectMake(CGRectGetMidX(at)-4.5,CGRectGetMaxY(over)-1.5,9,9);
    if (bead.superview != host) [host insertSubview:bead aboveSubview:bubble];
    if (!CGRectEqualToRect(bead.frame,frame)) bead.frame = frame;
    bead.layer.cornerRadius = 4.5;
}
void PVXGlassTail(UIView *tail) {
    if (!tail.window || !liquidOn()) return;
    UIView *bubble = nil;
    for (UIView *sub in tail.superview.subviews)
        if (sub != tail && !sub.hidden && ![sub isKindOfClass:PVPane.class] && sub.bounds.size.width >= 36 &&
            sub.bounds.size.height >= 18 && sub.bounds.size.height <= 60) { bubble = sub; break; }
    if (!bubble) return;
    unanimated(^{
        if (flatFill(bubble)) { bubble.backgroundColor = UIColor.clearColor; bubble.layer.backgroundColor = nil; bubble.opaque = NO; }
        backing(bubble,bubble.bounds,bubble.bounds.size.height/2,YES);
        glassTail(tail,bubble);
    });
}
// Screens built from stacked blocks instead of a list (the "Cá nhân" tab).
static void glassBlocks(PVSurfaceState *s, UIView *host, CGFloat width, int depth) {
    if (depth > 13) return;
    for (UIView *v in host.subviews) {
        if (v.hidden || [v isKindOfClass:PVPane.class] || [v isKindOfClass:UILabel.class] ||
            [v isKindOfClass:UIImageView.class] || [v isKindOfClass:UIControl.class]) continue;
        CGSize size = v.bounds.size;
        if (size.height > 0 && size.height <= 1.1 && size.width >= width*.4) { hideLine(v); continue; }
        if ([NSStringFromClass(v.class) hasPrefix:@"ZINS"] && size.width >= width*.9 && size.height >= 44 && size.height <= 135) {
            [s clearPanel:v];
            backing(v,CGRectInset(v.bounds,7,2.5),16,YES);   // Cá nhân rows: system glass too
            rowLines(v,width,4);
            PVInkTree(v);
            continue;
        }
        // "Trạng thái…" over the avatar, and other small dark pills.
        if ([NSStringFromClass(v.class) hasPrefix:@"ZINS"] && size.height >= 24 && size.height <= 48 &&
            size.width >= 40 && size.width <= 240 && v.layer.cornerRadius >= 8 && (flatFill(v) || objc_getAssociatedObject(v,&backingKey))) {
            v.backgroundColor = UIColor.clearColor;
            v.layer.backgroundColor = nil;
            v.opaque = NO;
            backing(v,v.bounds,v.layer.cornerRadius,YES);
            PVInkTree(v);
            // Its little tail kept the old solid colour. A bead of glass takes its place.
            UIView *up = v.superview, *tail = nil;
            for (int level = 0; up && level < 3 && !tail; level++, up = up.superview) tail = bubbleTail(up,v,0);
            if (tail) glassTail(tail,v);
            continue;
        }
        glassBlocks(s,v,width,depth+1);
    }
}
// Rows of the other full screens (privacy, birthday, info pages).
// "Thêm bạn": the QR card, the number field and the two rows under them.
static BOOL glassAddFriend(UIView *cell, UIViewController *vc) {
    NSString *screen = vc ? NSStringFromClass(vc.class) : @"";
    if (![screen containsString:@"AddFriendViewController"] && ![screen containsString:@"FindFriendViewController"])
        return NO;
    UIView *content = contentOf(cell);
    if (!content || !liquidOn()) return YES;
    cell.backgroundColor = UIColor.clearColor;
    content.backgroundColor = UIColor.clearColor;
    for (UIView *sub in content.subviews) glassCards(sub,0,0);
    CGSize size = content.bounds.size;
    BOOL carded = NO;   // a card inside already carries the glass
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithArray:content.subviews];
    for (NSUInteger i = 0; i < queue.count && i < 60 && !carded; i++) {
        if ([queue[i] isKindOfClass:PVPane.class]) continue;
        carded = objc_getAssociatedObject(queue[i],&backingKey) != nil;
        [queue addObjectsFromArray:queue[i].subviews];
    }
    if (!carded && size.height >= 35 && size.height <= 135)
        backing(content,CGRectInset(content.bounds,7,2.5),MIN(16,(size.height-5)/2),YES);
    else ((PVPane *)objc_getAssociatedObject(content,&backingKey)).hidden = YES;
    return YES;
}
// Round buttons on a page ("Tìm tin nhắn", "Tắt thông báo"): the disc turns into glass.
static CGRect disc(UIView *v, BOOL hide);
// Glass under a view and not in it: a picture is drawn below its own subviews.
static char underKey;
static void noUnder(UIView *v) { ((PVPane *)objc_getAssociatedObject(v,&underKey)).hidden = YES; }
static PVPane *paneUnder(UIView *v, CGFloat radius) {
    PVPane *pane = objc_getAssociatedObject(v,&underKey);
    if (!pane) { pane = [PVPane new]; objc_setAssociatedObject(v,&underKey,pane,OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    [pane useGlass];
    if (v.superview && pane.superview != v.superview) [v.superview insertSubview:pane belowSubview:v];
    if (!CGRectEqualToRect(pane.frame,v.frame)) pane.frame = v.frame;
    pane.layer.cornerRadius = radius;
    pane.hidden = v.hidden || !v.superview;
    return pane;
}
// The disc is the background of the sign's own image view. A face fills its view and has none.
static BOOL signPlates;   // only on a page known to have such buttons are pictures looked into
static void signDisc(UIImageView *v) {
    static char plateKey;
    if (!v.image || [NSStringFromClass(v.class) containsString:@"Avatar"]) return;
    CGSize s = v.bounds.size;
    if (s.width < 34 || s.width > 58 || fabs(s.width-s.height) > 2) return;
    BOOL known = objc_getAssociatedObject(v,&plateKey) != nil;
    if (!known) {
        UIImage *bare = nil;
        if (flatFill(v) && (v.contentMode == UIViewContentModeCenter || v.image.size.width < s.width*.8 ||
                            v.image.renderingMode == UIImageRenderingModeAlwaysTemplate)) known = YES;
        else if (signPlates && (bare = PVInkWithoutPlate(v.image)) && PVInkMay(v)) { v.image = bare; known = YES; }
        if (!known) return;
        objc_setAssociatedObject(v,&plateKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (flatFill(v)) { v.backgroundColor = UIColor.clearColor; v.layer.backgroundColor = nil; v.opaque = NO; }
    paneUnder(v,s.width/2);
}
static void pageDiscs(UIView *v, int depth, int *left) {
    for (UIView *sub in v.subviews) {
        if (--*left < 0) return;
        if ([sub isKindOfClass:UIImageView.class]) { signDisc((UIImageView *)sub); continue; }
        if (sub.hidden || [sub isKindOfClass:PVPane.class] || [sub isKindOfClass:UILabel.class] ||
            [sub isKindOfClass:UISwitch.class] || [sub isKindOfClass:UIVisualEffectView.class]) continue;
        CGSize s = sub.bounds.size;
        if (s.width >= 34 && s.width <= 58 && fabs(s.width-s.height) < 2 &&
            ([sub isKindOfClass:UIControl.class] || sub.layer.cornerRadius >= s.width*.4)) {
            NSString *name = NSStringFromClass(sub.class);
            if (![name containsString:@"Avatar"] && ![name containsString:@"Story"] && !CGRectIsNull(disc(sub,NO))) continue;
        }
        if (depth > 0) pageDiscs(sub,depth-1,left);
    }
}
// The last tile of "Ảnh, file, link", with the arrow.
void PVXGlassMore(UIView *item) {
    UIView *nav = ivarView(item,@"_navContainer");
    if (!item.window || !liquidOn() || PVXPlainLook(item,NO) || !nav.superview || nav.hidden || nav.bounds.size.width < 20) return;
    unanimated(^{
        for (UIView *v in @[ item, nav ]) { v.backgroundColor = UIColor.clearColor; v.layer.backgroundColor = nil; v.opaque = NO; }
        UIView *thumb = ivarView(item,@"_thumbView");
        if (![(id)thumb respondsToSelector:@selector(image)] || ![(UIImageView *)thumb image]) { thumb.backgroundColor = UIColor.clearColor; thumb.layer.backgroundColor = nil; }
        item.layer.borderWidth = 0;
        backing(nav,nav.bounds,MAX(8,item.layer.cornerRadius),YES);
    });
}
static BOOL insideCell(UIView *cell) {
    UIView *up = cell.superview;
    for (int i = 0; up && i < 5; i++, up = up.superview) {
        if ([up isKindOfClass:UICollectionViewCell.class] || [up isKindOfClass:UITableViewCell.class]) return YES;
        if ([up isKindOfClass:UIScrollView.class]) return NO;
    }
    return NO;
}
// "Chỉnh sửa" and the like: a grey button as wide as its row is the glass itself.
static UIControl *wideButton(UIView *v, CGFloat width, int depth) {
    for (UIView *sub in v.subviews) {
        if (sub.hidden || sub.alpha < .05 || [sub isKindOfClass:PVPane.class] || sub.bounds.size.width < width*.6) continue;
        if ([sub isKindOfClass:UIControl.class] && sub.bounds.size.height >= 26 && sub.bounds.size.height <= 56 &&
            (objc_getAssociatedObject(sub,&backingKey) || CGColorGetAlpha([sub.backgroundColor resolvedColorWithTraitCollection:sub.traitCollection].CGColor) > .5 ||
             ([sub isKindOfClass:UIButton.class] && ((UIButton *)sub).currentBackgroundImage))) return (UIControl *)sub;
        UIControl *found = depth > 0 ? wideButton(sub,width,depth-1) : nil;
        if (found) return found;
    }
    return nil;
}
// "Kết bạn", the round phone: Zalo's solid blue turned into blue glass. Only at the end
// of the row, so a letter on a coloured disc in place of a photo stays what it is.
static void stainButtons(UIView *v, UIView *row, int depth, int *left) {
    static char hueKey;
    for (UIView *sub in v.subviews) {
        if (--*left < 0) return;
        if (sub.hidden || [sub isKindOfClass:PVPane.class] || [sub isKindOfClass:UILabel.class] || [sub isKindOfClass:UIImageView.class]) continue;
        CGSize size = sub.bounds.size;
        CGFloat x = [sub convertPoint:CGPointZero toView:row].x;
        if (x > row.bounds.size.width*.55 && size.height >= 24 && size.height <= 48 && size.width >= 24 && size.width <= 140) {
            UIColor *fill = sub.backgroundColor;
            if (!fill && sub.layer.backgroundColor) fill = [UIColor colorWithCGColor:sub.layer.backgroundColor];
            CGFloat r=0,g=0,b=0,a=0;
            CGFloat radius = MAX(sub.layer.cornerRadius,sub.superview.bounds.size.height == size.height ? sub.superview.layer.cornerRadius : 0);
            if (fill && [[fill resolvedColorWithTraitCollection:sub.traitCollection] getRed:&r green:&g blue:&b alpha:&a] && a > .5 &&
                MAX(r,MAX(g,b))-MIN(r,MIN(g,b)) > .15 && radius >= size.height*.25) {
                objc_setAssociatedObject(sub,&hueKey,[UIColor colorWithRed:r green:g blue:b alpha:.6],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                sub.backgroundColor = UIColor.clearColor; sub.layer.backgroundColor = nil; sub.opaque = NO;
            }
            UIColor *hue = objc_getAssociatedObject(sub,&hueKey);
            if (hue) { [backing(sub,sub.bounds,MAX(radius,size.height*.25),YES) stain:hue]; continue; }
        }
        if (depth > 0) stainButtons(sub,row,depth-1,left);
    }
}
// "Link", "File": round chips under the "Tin nhắn" heading.
void PVXGlassFilter(UIView *chip) {
    CGSize size = chip.bounds.size;
    PVPane *pane = objc_getAssociatedObject(chip,&backingKey);
    if (!chip.window || !liquidOn() || !appWallOn() || size.height < 22 || size.height > 50 || size.width < 40 || size.width > 220) { pane.hidden = YES; return; }
    unanimated(^{
        if (greyOrEmpty(chip.layer.backgroundColor)) { chip.backgroundColor = UIColor.clearColor; chip.layer.backgroundColor = nil; chip.opaque = NO; }
        backing(chip,chip.bounds,size.height/2,YES);
    });
}
// "Của tôi", "Khám phá" on the search page: a see-through grey band across the screen.
void PVXGlassSearchTabs(UIView *strip) {
    if (!strip.window || !liquidOn() || !appWallOn()) return;
    unanimated(^{
        NSMutableArray<UIView *> *parts = [NSMutableArray arrayWithObject:strip];
        [parts addObjectsFromArray:strip.subviews];
        for (UIView *v in parts)
            if (![v isKindOfClass:PVPane.class] && v.bounds.size.width >= strip.bounds.size.width*.8 && v.bounds.size.height > 20 && greyOrEmpty(v.layer.backgroundColor)) {
                v.backgroundColor = UIColor.clearColor; v.layer.backgroundColor = nil; v.opaque = NO;
            }
        PVXGlassStrip(strip);
    });
}
static void glassPlate(UIView *v, CGFloat radius);
// "Lời mời kết bạn": with a greeting in it such a row is taller than the others.
static BOOL friendAsk(UIView *cell) {
    static Class type; static dispatch_once_t once;
    dispatch_once(&once,^{ type = NSClassFromString(@"IncommingFriendRequestCell"); });
    return type && [cell isKindOfClass:type];
}
static UIView *borderedCard(UIView *v, CGFloat width, int depth) {
    static char cardKey;
    for (UIView *sub in v.subviews) {
        if (sub.hidden || [sub isKindOfClass:PVPane.class] || [sub isKindOfClass:UILabel.class] || [sub isKindOfClass:UIImageView.class]) continue;
        CGSize s = sub.bounds.size;
        if (s.width >= width*.8 && s.height >= 44 && sub.layer.cornerRadius >= 5) {
            if (objc_getAssociatedObject(sub,&cardKey)) return sub;
            if (sub.layer.borderWidth > 0) {
                objc_setAssociatedObject(sub,&cardKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                return sub;
            }
        }
        UIView *in = depth > 0 ? borderedCard(sub,width,depth-1) : nil;
        if (in) return in;
    }
    return nil;
}
static void glassRow(UIView *cell, UIViewController *vc) {
    if (glassAddFriend(cell,vc)) return;
    UIView *end = ivarView(cell,@"_rightButton");   // "Liên hệ hỗ trợ": the round button at the end
    if (end && !end.hidden && [cell isKindOfClass:NSClassFromString(@"RightButtonIconSettingCell")]) PVXGlassAction(end);
    if ([NSStringFromClass(cell.class) hasSuffix:@"GSAssetFilterCell"]) return;   // its chips have their own
    UIView *inner = cell.bounds.size.height < 130 && [cell respondsToSelector:@selector(contentView)] ? named(contentOf(cell),@"FullShareSearchView",3) : nil;
    if (inner) { PVXGlassShareSearch(inner); return; }   // the row is only there to hold the field
    if (vc && liquidOn() && [prefs() boolForKey:PVInboxGlassKey] && searchScreen(vc)) { int left = 40; stainButtons(cell,cell,6,&left); }
    if (![prefs() boolForKey:PVInboxGlassKey] || screenEligible(vc) || [chats containsObject:vc] ||
        !objc_getAssociatedObject(vc,&rootKey)) return;
    UIView *content = contentOf(cell);
    if (!content) return;
    CGSize size = content.bounds.size;
    PVPane *pane = objc_getAssociatedObject(content,&backingKey);
    rowLines(cell,size.width,2);
    // A row inside a row ("Ảnh, file, link"): the outer one has the glass for both.
    if (insideCell(cell)) { if (pane) pane.hidden = YES; return; }
    CGFloat tallest = [NSStringFromClass(cell.class) hasSuffix:@"RMArchiveCollectionViewCell"] ? 260 : friendAsk(cell) ? 320 : 135;
    int left = 60;
    // The first block of "Thông tin" (picture, name, three buttons) is taller than a row.
    CGFloat discs = [NSStringFromClass(vc.class) containsString:@"RightMenu"] ? 340 : 170;
    // "Thêm tài khoản": the plus and its dark disc are one picture. A face is refused there.
    signPlates = discs > 170 || [NSStringFromClass(cell.class) hasPrefix:@"SwitchAccount"];
    if (size.height >= 50 && size.height <= discs) pageDiscs(content,6,&left);
    signPlates = NO;
    UIControl *wide = size.height <= 135 ? wideButton(content,size.width,3) : nil;
    if (wide) {
        CGFloat radius = wide.layer.cornerRadius > 0 ? wide.layer.cornerRadius : wide.bounds.size.height/2;
        CGRect plate = CGRectNull;
        // A coloured one (blue, red) keeps its colour, without a second pill around it.
        if (dropPlates(wide,&plate) || objc_getAssociatedObject(wide,&backingKey)) backing(wide,wide.bounds,radius,YES);
        if (pane) pane.hidden = YES;
        return;
    }
    PVInkWords(content);
    if (PVInkHeading(content)) { if (pane) pane.hidden = YES; return; }
    UIView *card = borderedCard(content,size.width,4);   // the account at the top: a frame with nothing in it
    if (card) {
        glassPlate(card,MAX(12,card.layer.cornerRadius));
        if (pane) pane.hidden = YES;
        return;
    }
    // A short row is a heading ("Cá nhân", "Thông tin cá nhân"): words alone.
    if (size.height < 40 || size.height > tallest || size.width < cell.superview.bounds.size.width*.8 ||
        content.layer.cornerRadius > 0 || [(id)cell isSelected] || [(id)cell isHighlighted]) {
        if (pane) pane.hidden = YES;
        return;
    }
    backing(content,CGRectInset(content.bounds,7,2.5),MIN(16,(size.height-5)/2),YES);
}

// On a first load Nhật ký sometimes leaves its tabs at the very top, under the
// clock. Put them under the header, where Zalo places them afterwards.
static void dropTabs(UIViewController *vc) {
    UIView *root = vc.view;
    if (!root.window) return;
    UIView *strip = named(root,@"ZDSTabs",2);
    if (!strip || strip.bounds.size.height > 60 || strip.bounds.size.width < root.window.bounds.size.width*.9) return;
    CGFloat top = [strip convertPoint:strip.bounds.origin toView:nil].y;
    if (top < -1 || top >= 30) return;
    for (UIView *v in vc.navigationController.viewIfLoaded.subviews) {
        if (v.hidden || ![NSStringFromClass(v.class) containsString:@"NavigationBarBackgroundView"]) continue;
        CGFloat bottom = CGRectGetMaxY([v convertRect:v.bounds toView:nil]);
        if (bottom < 80 || bottom > 180) continue;
        CGRect frame = strip.frame; frame.origin.y += bottom-top; strip.frame = frame;
        static int logged;
        if (logged++ < 10) PVLog(@"ui: tabs moved from %d to %d", (int)top, (int)bottom);
        return;
    }
}
// Where the time goes when the app hitches: main-thread turns over 0.2 s.
static void watchReturn(void) {
    static dispatch_once_t once;
    dispatch_once(&once,^{
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil
            queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
                for (UIViewController *vc in tabs.allObjects) if (vc.viewIfLoaded.window) PVXApplyAppWallpaper(vc);
            }];
    });
}
static void watchStalls(void) {
    static dispatch_once_t once;
    dispatch_once(&once,^{
        __block CFTimeInterval woke = 0;
        __block int logged = 0;
        CFRunLoopObserverRef observer = CFRunLoopObserverCreateWithHandler(NULL,
            kCFRunLoopAfterWaiting|kCFRunLoopBeforeWaiting, true, LONG_MAX, ^(CFRunLoopObserverRef o, CFRunLoopActivity activity) {
                CFTimeInterval now = CACurrentMediaTime();
                if (activity == kCFRunLoopAfterWaiting) { woke = now; ownCost = 0; return; }
                CFTimeInterval busy = woke ? now-woke : 0;
                woke = 0;
                // A list that is moving shows far shorter stops: dropped frames, told once a minute.
                static int late16, late33, late100; static CFTimeInterval since; static double ownMoving;
                UIScrollView *list = latestMoving;
                BOOL moving = list.window && (list.isDragging || list.isDecelerating);
                if (moving && busy < 10) {
                    if (since <= 0) since = now;
                    if (busy > .016) { late16++; ownMoving += ownCost; }
                    if (busy > .033) late33++;
                    if (busy > .1) late100++;
                }
                if (since > 0 && now-since > 60) {
                    static int minutes;
                    if (late33 && minutes++ < 60) PVLog(@"perf: scroll over16=%d over33=%d over100=%d own=%.0f",late16,late33,late100,ownMoving*1000);
                    since = 0; late16 = late33 = late100 = 0; ownMoving = 0;
                }
                if (busy < (moving ? .1 : .2) || busy > 10 || logged >= 60 ||
                    UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
                logged++;
                UIViewController *top = UIApplication.sharedApplication.keyWindow.rootViewController;
                if ([top isKindOfClass:UITabBarController.class]) top = ((UITabBarController *)top).selectedViewController;
                if ([top isKindOfClass:UINavigationController.class]) top = ((UINavigationController *)top).topViewController;
                PVLog(@"perf: main busy %.0f ms own=%.0f at %@%@", busy*1000, ownCost*1000, NSStringFromClass(top.class), moving ? @" moving" : @"");
            });
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, kCFRunLoopCommonModes);
        CFRelease(observer);
    });
}
// The search pages inside Cài đặt: keep the view tree while a field is in use.
static void watchFields(void) {
    static dispatch_once_t once;
    dispatch_once(&once,^{
        [NSNotificationCenter.defaultCenter addObserverForName:UITextFieldTextDidBeginEditingNotification object:nil
            queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
                UIView *field = note.object;
                __weak UIWindow *weak = [field isKindOfClass:UIView.class] ? field.window : nil;
                if (!weak || !shotsWanted()) return;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(1.0*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
                    UIWindow *w = weak;
                    if (!w) return;
                    NSMutableString *out = [NSMutableString stringWithString:@"== go-chu\n"];
                    int left = 700;
                    shoot(w,w,0,out,&left);
                    @synchronized (NSUserDefaults.class) {
                        if (!uiShots) uiShots = [NSMutableDictionary dictionary];
                        uiShots[@"field"] = out;
                    }
                });
            }];
    });
}

static void applyApp(UIViewController *vc);
void PVXApplyAppWallpaper(UIViewController *vc) { unanimated(^{ applyApp(vc); }); }
static void applyApp(UIViewController *vc) {
    watchStalls(); watchFields(); leaveSearch(); watchReturn();
    // The light and the dark picture iOS takes of a screen that is left: nothing is dressed anew.
    if (UIApplication.sharedApplication.applicationState == UIApplicationStateBackground && objc_getAssociatedObject(vc,&rootKey)) return;
    // Light or dark, wallpaper or none: what may carry glass differs, so start over.
    static int lastPlain = -1;
    if (vc.viewIfLoaded.window) {
        int plain = PVXPlainLook(vc.view,NO);
        if (lastPlain >= 0 && plain != lastPlain) dispatch_async(dispatch_get_main_queue(),^{ PVXRefreshSurfaces(); });
        lastPlain = plain;
    }
    if (vc.isViewLoaded) tuckStrips(vc.view,0);
    if (vc.isViewLoaded) refreshHeader(vc);
    if (vc.isViewLoaded && tabPage(vc)) {
        dropTabs(vc);
        // This runs on every layout: one pending pair of later looks, not one per layout.
        static char lookKey;
        __weak UIViewController *later = vc;
        if (!objc_getAssociatedObject(vc,&lookKey)) {
            objc_setAssociatedObject(vc,&lookKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            for (NSNumber *wait in @[ @0.0, @0.6 ])
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(wait.doubleValue*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
                    UIViewController *page = later;
                    if (wait.doubleValue > 0 && page) objc_setAssociatedObject(page,&lookKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    if (page.isViewLoaded) dropTabs(page);
                });
        }
    }
    if (vc.isViewLoaded && searchScreen(vc)) { coverSearch(vc); return; }
    if (vc.isViewLoaded && [NSStringFromClass(vc.class) hasPrefix:@"PV"] && [vc isKindOfClass:UITableViewController.class]) {
        coverOwn((id)vc); return;
    }
    if (vc.isViewLoaded && !screenEligible(vc) && pushedScreen(vc) && ![chats containsObject:vc]) { coverPushed(vc); return; }
    if (vc.isViewLoaded && screenEligible(vc) && pushedScreen(vc) && vc.navigationController.viewControllers.firstObject != vc &&
        ![chats containsObject:vc] && [prefs() boolForKey:@"pvx.appwall"] && sharedWall(hostFor(vc)) && !holdsChat(vc.view,0)) {
        repaint(vc.view); repaintSoon(vc.view);
    }
    if (!vc.isViewLoaded || !screenEligible(vc) || vc.view.bounds.size.width < 250 || vc.view.bounds.size.height < 230) return;
    if ([chats containsObject:vc]) return;
    static UIColor *accent;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        NSString *hex = [prefs() stringForKey:@"pvx.accent"];
        unsigned rgb = 0;
        if (hex.length == 6 && [[NSScanner scannerWithString:hex] scanHexInt:&rgb])
            accent = [UIColor colorWithRed:((rgb>>16)&255)/255. green:((rgb>>8)&255)/255. blue:(rgb&255)/255. alpha:1];
    });
    if (accent) {
        barAccent = accent;
        UITabBar *bar = vc.tabBarController.tabBar;
        if (![bar.tintColor isEqual:accent]) bar.tintColor = accent;
        UINavigationBar *nav = vc.navigationController.navigationBar;
        if (nav && ![nav.tintColor isEqual:accent]) nav.tintColor = accent;
    }
    UIView *root = vc.view;
    UIScrollView *list = mainList(root,root.bounds.size,0);
    BOOL tab = vc.tabBarController && (vc.parentViewController == vc.tabBarController ||
        vc.navigationController.viewControllers.firstObject == vc);
    if (!list && !tab && !profilePage(vc)) return;
    if (isList(root) && [(id)root backgroundView] && !plainEmptyView([(id)root backgroundView]) &&
        ![[(id)root backgroundView] isKindOfClass:PVWallSlice.class] && !objc_getAssociatedObject(vc,&rootKey)) return;
    if (!tabs) { tabs = NSHashTable.weakObjectsHashTable; watchSearch(); }
    [tabs addObject:vc];
    BOOL glassEnabled = PVXListGlassActive(vc);
    BOOL hasAppWall = [prefs() boolForKey:@"pvx.appwall"];
    BOOL hasAppVideo = hasAppWall && [NSFileManager.defaultManager fileExistsAtPath:PVXAppWallVideoURL().path];
    if (hasAppWall && !appImage) appImage = wallImage(PVXAppWallURL());
    if (vc.view.window) PVInkUse(hasAppWall && liquidOn() ? appImage : nil,vc.view.window.traitCollection,PVXDimLevel(NO) > .2);
    if (!glassEnabled && !appImage && !hasAppVideo) return;
    PVSurfaceState *s = objc_getAssociatedObject(vc,&rootKey);
    if (s && !s.updating && s.root != root) {
        [s reset]; s = nil;
    }
    if (!s) {
        s = [PVSurfaceState new]; s.root = root; s.glassEnabled = glassEnabled;
        objc_setAssociatedObject(vc,&rootKey,s,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (s.updating) return;
    s.updating = YES;
    s.glassEnabled = glassEnabled;   // the theme is not always known on the first pass
    UIImageView *shared = nil;
    if ((appImage || hasAppVideo) && tabPage(vc))
        shared = ensureSharedWall(vc.tabBarController,appImage,hasAppVideo);
    if (shared) {
        // A list used as the root keeps its own background for sliceList.
        if (!s.wall && !isList(root)) {
            s.wall = [UIImageView new];
            s.wall.userInteractionEnabled = NO;
            s.wall.accessibilityElementsHidden = YES;
            [root insertSubview:s.wall atIndex:0];
        }
    } else if ((appImage || hasAppVideo) && !s.wall) {
        if (glassEnabled && appImage) s.sample = glassSample(appImage);
        NSInteger dim = 1;
        if (ensureSharedWall(vc.tabBarController,appImage,hasAppVideo))
            s.wall = [[PVWallSlice alloc] initWithPicture:appImage soften:dim];
        else {
            s.wall = backdrop(appImage,hasAppVideo ? PVXAppWallVideoURL() : nil,dim);
            objc_setAssociatedObject(s.wall,&screenWallKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (isList(root)) {
            UIView *before = [(id)root backgroundView];
            s.previous = [before isKindOfClass:PVWallSlice.class] ? ((PVWallSlice *)before).original : before;
            [(id)root setBackgroundView:s.wall];
        } else [root insertSubview:s.wall atIndex:0];
    }
    if (s.wall && isList(root) && [(id)root backgroundView] != s.wall &&
        (![(id)root backgroundView] || plainEmptyView([(id)root backgroundView]) ||
         [[(id)root backgroundView] isKindOfClass:PVWallSlice.class])) [(id)root setBackgroundView:s.wall];
    if (s.wall && !isList(root) && s.wall.superview != root) [root insertSubview:s.wall atIndex:0];
    if (s.wall && !isList(root)) {
        lowest(s.wall,root);
        if (!CGRectEqualToRect(s.wall.frame,root.bounds)) s.wall.frame = root.bounds;
    }
    s.bar = vc.tabBarController.tabBar;
    if (list && list != s.list) {
        if (s.list) [s detachList];
        // Drop a stacked-list state first: its mask and inset must not linger.
        PVSurfaceState *other = objc_getAssociatedObject(list,&listKey);
        if (other && other != s) [other reset];
        s.list = list;
        objc_setAssociatedObject(list,&listKey,s,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (s.wall || shared) {
        [s clearPanel:root];
        if (shared && [root isDescendantOfView:shared.superview])
            for (UIView *v = root.superview; v && v != shared.superview; v = v.superview) [s clearPanel:v];
        if (vc.navigationController.topViewController == vc && tabPage(vc))
            pvMakeNavBarClear(vc.navigationController.navigationBar);
        // Also clear any custom non-UINavigationBar top strip (e.g. Zalo's #222222 header bar).
        CGFloat topLimit = (root.window ? root.window.safeAreaInsets.top : 48.0) + 64.0;
        for (UIView *sub in root.subviews) {
            if (sub.hidden || sub == s.wall || sub == list || [sub isKindOfClass:PVPane.class] ||
                [sub isKindOfClass:UITabBar.class] || [sub isKindOfClass:UILabel.class] ||
                [sub isKindOfClass:UIImageView.class] || [sub isKindOfClass:UIControl.class]) continue;
            if (sub.frame.origin.y <= topLimit && sub.bounds.size.width >= root.bounds.size.width * 0.85 &&
                sub.bounds.size.height >= 34.0 && sub.bounds.size.height <= 130.0) {
                [s clearPanel:sub];
                clearShells(s, sub, root.bounds.size.width, 0);
            }
        }
        CFTimeInterval shellNow = CACurrentMediaTime();
        BOOL shellChanged = !CGSizeEqualToSize(s.shellSize,root.bounds.size) || s.shellCount != root.subviews.count;
        if (![root isKindOfClass:UIScrollView.class] && (shellChanged || shellNow >= s.nextShell)) {
            s.shellSize = root.bounds.size;
            s.shellCount = root.subviews.count;
            s.nextShell = shellNow + 0.35;
            clearShells(s,root,root.bounds.size.width,0);
        }
        // The full walk waits while a list is in motion, to keep scrolling smooth.
        BOOL moving = s.list.dragging || s.list.decelerating;
        if ((tabPage(vc) || profilePage(vc)) && (shellChanged || (!moving && shellNow >= s.nextDeepShell))) {
            s.nextDeepShell = shellNow + 0.35;
            deepClear(s,root,root.bounds.size.width,0);
        }
    }
    if (list && wallBehind()) for (UIView *v = list.superview; v && v != root && [v isDescendantOfView:root]; v = v.superview)
        if (v.bounds.size.width >= root.bounds.size.width*.78) [s clearPanel:v];

    if (glassEnabled && tabPage(vc)) applySearch(vc,s);
    if (glassEnabled && [NSStringFromClass(vc.class) containsString:@"TabMeViewController"])
        glassBlocks(s,root,root.bounds.size.width,0);
#if !TARGET_OS_SIMULATOR
    static char loggedKey;
    if (!objc_getAssociatedObject(vc, &loggedKey)) {
        objc_setAssociatedObject(vc, &loggedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        PVLog(@"ui: tab=%@ appwall=%d glass=%d wall=%d nav=%@ list=%@ search=%d edit=%d",
              NSStringFromClass(vc.class), [prefs() boolForKey:@"pvx.appwall"], glassEnabled, s.wall != nil || shared != nil,
              vc.navigationController.navigationBar ? NSStringFromClass(vc.navigationController.navigationBar.class) : @"-",
              list ? NSStringFromClass(list.class) : @"-",
              s.search.superview != nil, PVXSearchIsEditing(vc));
    }
#endif
    s.updating = NO;
    if (list) PVXWallList(list);
    coverStacked(vc);
    adoptStacked(vc,root,glassEnabled,s.bar);
}

// A screen is back in front (e.g. after the profile page): do the whole job
// again, now and once more after Zalo has finished restyling.
void PVXSurfaceReturned(UIViewController *vc) {
    if (vc.viewIfLoaded.window && vc.navigationController.topViewController == vc) {
        // Back from a screen (a chat closed): give every visible video a fresh
        // layer, or a picture that stopped while hidden stays frozen.
        static char depthKey;
        UINavigationController *nav = vc.navigationController;
        NSUInteger depth = nav.viewControllers.count;
        NSNumber *last = objc_getAssociatedObject(nav,&depthKey);
        objc_setAssociatedObject(nav,&depthKey,@(depth),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        BOOL popped = last && depth < last.unsignedIntegerValue;
        if (popped) {
            UIImageView *main = sharedWall(mainTabs);
            if ([main isKindOfClass:PVLoopWallView.class] && main.window == vc.view.window) [(PVLoopWallView *)main refreshVideo];
        }
        for (PVWallSlice *cover in covers.allObjects) {
            if (cover.window != vc.viewIfLoaded.window || cover.hidden) continue;
            [cover align];
            if (popped) [cover refreshVideo];
        }
    }
    if (chatScreen(vc) || !screenEligible(vc)) return;
    __weak UIViewController *weakVC = vc;
    void (^again)(void) = ^{
        UIViewController *strong = weakVC;
        if (!strong.viewIfLoaded.window) return;
        PVSurfaceState *s = objc_getAssociatedObject(strong,&rootKey);
        s.nextShell = 0; s.nextDeepShell = 0; s.nextDeep = 0; s.nextPass = 0;
        PVXApplyAppWallpaper(strong);
    };
    again();
    for (NSNumber *delay in @[@0.05,@0.15,@0.35,@1.0])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(delay.doubleValue*NSEC_PER_SEC)),dispatch_get_main_queue(),again);
}

BOOL PVXHasSearchGlass(UIViewController *vc) {
    PVSurfaceState *state = objc_getAssociatedObject(vc,&rootKey);
    // While you type, the tab's row is only waiting: no round pills on it meanwhile.
    if (state.searchBar.window && PVXListGlassActive(vc) && tabPage(vc)) return YES;
    return state.search.superview != nil || (PVXListGlassActive(vc) && tabPage(vc) && vc.viewIfLoaded.bounds.size.width < 265);
}

// Look for a free rectangle, never stack the PV shortcut over a native action.
static BOOL freeSlot(UIView *host, UIButton *button, CGRect rect, int depth) {
    if (!CGRectContainsRect(host.bounds,rect) && depth==0) return NO;
    for (UIView *v in host.subviews) {
        if (v == button || v.hidden || v.alpha < .05 || [v isKindOfClass:PVPane.class] ||
            !CGRectIntersectsRect(rect,v.frame)) continue;
        if ([v isKindOfClass:UIControl.class] || [v isKindOfClass:UILabel.class] ||
            [v isKindOfClass:UIImageView.class] || v.gestureRecognizers.count || v.isAccessibilityElement) return NO;
        if (depth>=4 || !freeSlot(v,button,[host convertRect:rect toView:v],depth+1)) return NO;
    }
    return YES;
}
void PVXPlaceQuickButton(UIViewController *vc, UIButton *button) {
    UIView *root = vc.viewIfLoaded;
    if (!root || !button) return;
    UIScrollView *list = mainList(root,root.bounds.size,0);
    UIView *header = [list isKindOfClass:UITableView.class] ? ((UITableView *)list).tableHeaderView : nil;
    UIView *bar = searchHost(root,root.bounds.size.width,0);
    if (PVXSearchIsEditing(vc) || nativeInput(bar,0)) bar = nil;
    for (int location=0;location<2;location++) {
        UIView *host = location == 0 ? header : bar;
        if (!host || host.hidden || !host.userInteractionEnabled || [host isKindOfClass:UIStackView.class] ||
            [host isKindOfClass:UINavigationBar.class] || host.bounds.size.width < 260) continue;
        BOOL top = host == header;
        if (top && host.bounds.size.height < 105) continue;
        CGFloat y = top ? 18 : host.bounds.size.height-MIN(24,host.bounds.size.height*.5)-17;
        for (NSInteger i=0;i<3;i++) {
            CGFloat x = top ? host.bounds.size.width-57 : host.bounds.size.width-89;
            if (top) { if (i == 1) x = 23; if (i == 2) y += 45; }
            else x -= 8*i;
            CGRect f = CGRectMake(x,y,34,34);
            if (!freeSlot(host,button,CGRectInset(f,-3,-2),0)) continue;
            if (button.superview!=host) [host addSubview:button];
            if (!CGRectEqualToRect(button.frame,f)) button.frame = f;
            if (host.subviews.lastObject != button) [host bringSubviewToFront:button];
            return;
        }
    }
    // The existing menu gestures still work when there is no free slot.
    [button removeFromSuperview];
}

static char pvCellClearedKey, pvCellStampKey, pvCellSizeKey;
static UIViewController *pvOwningVC(UIView *v) {
    UIResponder *r = v.nextResponder;
    for (int i = 0; r && i < 16; i++, r = r.nextResponder) {
        if ([r isKindOfClass:UIViewController.class]) return (UIViewController *)r;
    }
    return nil;
}
// A screen that belongs to one of the tabs (the tab's root, or a page inside it
// such as Danh bạ's friend list). Zalo shows its whole tab bar controller as a
// presented screen, so the "presented and short" test below blocked the list
// pages that sit under a header: their rows stayed solid grey/black.
static BOOL pvWallScreen(UIViewController *vc) {
    for (int i = 0; vc && i < 6; i++, vc = vc.parentViewController) {
        if ([vc isKindOfClass:UINavigationController.class] || [vc isKindOfClass:UITabBarController.class]) return NO;
        if (tabPage(vc) || profilePage(vc)) return YES;
    }
    return NO;
}
static BOOL pvBlockedVC(UIViewController *vc) {
    if (!vc) return NO;
    NSString *cls = NSStringFromClass(vc.class);
    if ([cls hasPrefix:@"PV"] || [vc isKindOfClass:UIAlertController.class] ||
        [vc isKindOfClass:UIActivityViewController.class] || [vc isKindOfClass:UIImagePickerController.class] ||
        [vc isKindOfClass:UIDocumentPickerViewController.class]) return YES;
    NSString *low = cls.lowercaseString;
    if (pvWallScreen(vc)) {
        return [low containsString:@"popup"] || [low containsString:@"popover"] || [low containsString:@"alert"] ||
               [low containsString:@"sheet"] || [low containsString:@"picker"];
    }
    if ([low containsString:@"photo"] || ([low containsString:@"media"] && ![low hasPrefix:@"mediabox"]) || [low containsString:@"viewer"] ||
        [low containsString:@"camera"] || [low containsString:@"gallery"] || [low containsString:@"picker"] ||
        [low containsString:@"sheet"] || [low containsString:@"popup"] || [low containsString:@"popover"] ||
        [low containsString:@"alert"] || popupName(low) || [low containsString:@"reaction"] ||
        [low containsString:@"sticker"] || [low containsString:@"emoji"]) return YES;
    // "Ai được xem bài đăng này?" opened from a new post: a whole page in a navigation of
    // its own. Its view starts under the header, so it never measured as a full screen.
    UINavigationController *own = vc.navigationController;
    if (own.presentingViewController && vc.parentViewController == own && [NSStringFromClass(own.class) containsString:@"FeedPrivacyNavigation"] &&
        own.viewIfLoaded.bounds.size.height >= UIScreen.mainScreen.bounds.size.height*.97) return NO;
    if (vc.presentingViewController) {
        // The style belongs to whatever was presented. Asked of a page inside it, the answer
        // is the default, a sheet: "Ai được xem bài đăng này?" was left black for that.
        UIViewController *raised = vc.presentingViewController.presentedViewController ?: vc;
        UIModalPresentationStyle st = raised.modalPresentationStyle;
        if (raised != vc && (st == UIModalPresentationOverFullScreen || st == UIModalPresentationCustom)) {
            // Either a whole page or a panel over the screen below: a page is solid. Its
            // paint is taken off once it has the wallpaper, so the answer is kept.
            static char solidKey;
            BOOL solid = objc_getAssociatedObject(vc,&solidKey) != nil;
            if (!solid && vc.isViewLoaded) {
                CGColorRef fill = [vc.view.backgroundColor resolvedColorWithTraitCollection:vc.view.traitCollection].CGColor;
                solid = fill && CGColorGetAlpha(fill) > .95 && vc.view.bounds.size.height >= UIScreen.mainScreen.bounds.size.height*.97;
                if (solid) objc_setAssociatedObject(vc,&solidKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (!solid) return YES;
        }
        if (st == UIModalPresentationPopover || st == UIModalPresentationFormSheet ||
            st == UIModalPresentationPageSheet || st == UIModalPresentationOverCurrentContext) return YES;
        if (vc.isViewLoaded && vc.view.bounds.size.height > 10 &&
            vc.view.bounds.size.height < UIScreen.mainScreen.bounds.size.height * 0.85) return YES;
    }
    return NO;
}
static BOOL pvCellWallActive(UIView *cell) {
    if (!cell || !cell.window) return NO;
    BOOL appWall = appWallOn(), chatWall = chatWallOn();
    if (!appWall && !chatWall) return NO;
    UIViewController *vc = pvOwningVC(cell);
    if (!vc) return NO;
    if (pvBlockedVC(vc)) return NO;
    if ([chats containsObject:vc]) return chatWall || appWall;
    return appWall;
}
// The page view that holds one list and nothing that stacks: the cover can sit
// there, behind the list, whatever Zalo does with the list's own background.
static UIView *pageOf(UIView *list) {
    UIView *page = list.superview;
    if (!page || [page isKindOfClass:UIScrollView.class] ||
        page.bounds.size.width > list.bounds.size.width*1.1 || page.bounds.size.height > list.bounds.size.height*1.15) return nil;
    NSMutableArray<UIView *> *inside = [NSMutableArray array];
    collectLists(page,list.window.bounds.size,0,inside);
    return inside.count == 1 ? page : nil;
}
static BOOL addCover(UIScrollView *sv) {
    UIView *page = pageOf(sv);
    UIView *current = [(id)sv backgroundView];
    PVWallSlice *cover = page ? coverIn(page) : ([current isKindOfClass:PVWallSlice.class] ? (id)current : nil);
    if (cover) {
        if (page) lowest(cover,page);
        [cover align];
        return NO;
    }
    if (!page && current && !plainEmptyView(current)) return NO;
    cover = [[PVWallSlice alloc] initWithPicture:appImage soften:1];
    if (!covers) covers = NSHashTable.weakObjectsHashTable;
    [covers addObject:cover]; watchCovers();
    [UIView performWithoutAnimation:^{
        if (page) {
            cover.frame = page.bounds;
            cover.autoresizingMask = UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
            [page insertSubview:cover atIndex:0];
        } else {
            cover.original = current;
            [(id)sv setBackgroundView:cover];
        }
        [cover align];
    }];
    return YES;
}
// Every stacked page is covered in one go: which one Zalo shows on top can
// change without that list being laid out again.
static void coverStacked(UIViewController *vc) {
    if (![prefs() boolForKey:@"pvx.appwall"]) return;
    NSArray<UIView *> *lists = stackedLists(vc);
    if (!lists.count) return;
    if (!appImage) appImage = wallImage(PVXAppWallURL());
    if (!appImage) return;
    NSUInteger added = 0, inPage = 0;
    for (UIView *list in lists) {
        added += addCover((id)list);
        inPage += pageOf(list) != nil;
    }
    if (added) PVLog(@"ui: cover screen=%@ lists=%lu added=%lu page=%lu", NSStringFromClass(vc.class),
                     (unsigned long)lists.count, (unsigned long)added, (unsigned long)inPage);
}
// Danh bạ keeps three lists on top of each other and only one of them was
// styled, often not the one on screen. Give each of the others its own state.
static NSHashTable<PVSurfaceState *> *extras;
static void adoptStacked(UIViewController *vc, UIView *root, BOOL glass, UITabBar *bar) {
    if (!tabPage(vc)) return;
    for (UIView *list in stackedLists(vc)) {
        if (objc_getAssociatedObject(list,&listKey) || ![list isDescendantOfView:root]) continue;
        PVSurfaceState *state = [PVSurfaceState new];
        state.root = root; state.glassEnabled = glass; state.list = (UIScrollView *)list; state.bar = bar;
        objc_setAssociatedObject(list,&listKey,state,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!extras) extras = NSHashTable.weakObjectsHashTable;
        [extras addObject:state];
        static int logged;
        if (logged++ < 8) PVLog(@"ui: cover extra=%@ glass=%d", NSStringFromClass(vc.class), glass);
        PVXWallList((UIScrollView *)list);
    }
}
// Zalo hides the settings rows behind a second list while you search.
static BOOL liesOverList(UIView *v) {
    UIView *parent = v.superview;
    NSUInteger index = [parent.subviews indexOfObjectIdenticalTo:v];
    if (!parent || index == NSNotFound) return NO;
    for (NSUInteger i = 0; i < index; i++) {
        UIView *below = parent.subviews[i];
        if (below.hidden || below.alpha < .05 || !isList(below)) continue;
        CGRect both = CGRectIntersection(v.frame, below.frame);
        if (!CGRectIsNull(both) && both.size.width*both.size.height > .6*below.frame.size.width*below.frame.size.height) return YES;
    }
    return NO;
}
// A list of results lying over another one covers nothing while it has no rows. Its own
// black came out then: the whole search page went black when nothing was found.
static void seeThrough(UIScrollView *sv) {
    if (neutralFor(sv.backgroundColor,sv.traitCollection)) sv.backgroundColor = UIColor.clearColor;
    if (sv.layer.backgroundColor && neutralFor([UIColor colorWithCGColor:sv.layer.backgroundColor],sv.traitCollection)) sv.layer.backgroundColor = nil;
    sv.opaque = NO;
}
static void coverList(UIScrollView *sv) {
    if (!isList(sv) || !sv.window) return;
    CGSize screen = sv.window.bounds.size;
    if (sv.bounds.size.width < screen.width*.78 || sv.bounds.size.height < screen.height*.38) return;
    UIView *current = [(id)sv backgroundView];
    // A page that stands somewhere else than last time is on its way in or out.
    static char stoodKey;
    CGPoint stands = [sv convertPoint:sv.bounds.origin toView:nil];
    NSValue *stood = objc_getAssociatedObject(sv,&stoodKey);
    if (!stood || fabs(stood.CGPointValue.x-stands.x) > .5 || fabs(stood.CGPointValue.y-stands.y) > .5) {
        objc_setAssociatedObject(sv,&stoodKey,[NSValue valueWithCGPoint:stands],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        PVXFollowCovers();
    }
    if ([current isKindOfClass:PVWallSlice.class]) {
        if (liesOverList(sv)) { current.hidden = [[(id)sv visibleCells] count] == 0; if (current.hidden) seeThrough(sv); }
        [(PVWallSlice *)current align]; return;
    }
    PVWallSlice *cover = coverIn(sv.superview);
    if (cover && liesOverList(sv)) {
        // Cleared like any list, both showed at once. Its own picture hides the
        // one below; with no rows it covers nothing.
        BOOL rows = [[(id)sv visibleCells] count] > 0;
        if (!rows) seeThrough(sv);
        if (!rows || (current && !plainEmptyView(current))) return;
        if (!appImage) appImage = wallImage(PVXAppWallURL());
        PVWallSlice *quiet = [[PVWallSlice alloc] initWithPicture:appImage soften:1];
        quiet.hushed = YES;
        [(id)sv setBackgroundView:quiet];
        return;
    }
    if (cover) { if (sv.superview) lowest(cover,sv.superview); return; }
    UIViewController *vc = pvOwningVC(sv);
    if (!vc || pvBlockedVC(vc) || !screenEligible(vc)) return;
    coverStacked(vc);
}
static void pvStripCellSub(UIView *v, CGSize size, int depth) {
    if (!v || depth > 6 || v.hidden || [v isKindOfClass:PVPane.class] || [v isKindOfClass:UILabel.class] ||
        [v isKindOfClass:UIVisualEffectView.class] || [v isKindOfClass:UITextView.class] || [v isKindOfClass:UITextField.class]) return;
    if ([v isKindOfClass:UIControl.class] && v.bounds.size.width < size.width*.65) return;
    if (v.bounds.size.height <= 2.5) return;
    if ([v isKindOfClass:UIImageView.class]) {
        UIImageView *iv = (UIImageView *)v;
        if (iv.bounds.size.width >= size.width*.65 && iv.bounds.size.height >= size.height*.65) {
            BOOL stretch = iv.image && (!UIEdgeInsetsEqualToEdgeInsets(iv.image.capInsets, UIEdgeInsetsZero) ||
                                        (iv.image.size.width <= 44.0 && iv.image.size.height <= 44.0));
            if (stretch) iv.image = nil;
            iv.backgroundColor = UIColor.clearColor;
            iv.layer.backgroundColor = nil;
            iv.opaque = NO;
        }
        return;
    }
    if ((v.bounds.size.width >= size.width*.45 && v.bounds.size.height >= size.height*.45) ||
        (v.bounds.size.width >= 120.0 && v.bounds.size.height >= 20.0 && neutralFor(v.backgroundColor, v.traitCollection))) {
        if (neutralFor(v.backgroundColor, v.traitCollection)) { v.backgroundColor = UIColor.clearColor; v.opaque = NO; }
        if (v.layer.backgroundColor && neutralFor([UIColor colorWithCGColor:v.layer.backgroundColor], v.traitCollection))
            v.layer.backgroundColor = nil;
        for (CALayer *sl in v.layer.sublayers) {
            if ([sl isKindOfClass:CATextLayer.class] || [sl.delegate isKindOfClass:UIView.class] || sl.hidden) continue;
            if (sl.backgroundColor && neutralFor([UIColor colorWithCGColor:sl.backgroundColor], v.traitCollection))
                sl.backgroundColor = nil;
            if ([sl isKindOfClass:CAShapeLayer.class]) {
                CAShapeLayer *sh = (CAShapeLayer *)sl;
                if (sh.fillColor && neutralFor([UIColor colorWithCGColor:sh.fillColor], v.traitCollection))
                    sh.fillColor = nil;
            }
        }
    }
    for (UIView *sub in v.subviews) pvStripCellSub(sub, size, depth + 1);
}
static BOOL pvIsInsideCell(UIView *v) {
    UIView *cur = v.superview;
    for (int i = 0; cur && i < 6; i++, cur = cur.superview) {
        if ([cur isKindOfClass:UITableViewCell.class] || [cur isKindOfClass:UICollectionViewCell.class] ||
            [cur isKindOfClass:UITableViewHeaderFooterView.class] || [cur isKindOfClass:UICollectionReusableView.class]) return YES;
    }
    return NO;
}
UIColor *PVXFilterViewBgColor(UIView *v, UIColor *color) {
    static BOOL inFilter;
    if (inFilter || !v || !color || !NSThread.isMainThread) return color;
    UIColor *held = PVComposerFilterColor(v,color);
    if (held != color) return held;
    if (objc_getAssociatedObject(v,&letterBarKey) && liquidOn()) return UIColor.clearColor;
    if (anyNoGrey && objc_getAssociatedObject(v,&noGreyKey) && liquidOn() && greyOrEmpty([color resolvedColorWithTraitCollection:v.traitCollection].CGColor)) return UIColor.clearColor;
    if (sheets.count && v.window && !(kindOf(v) & PVKindLeave) && neutralFor(color,v.traitCollection))
        for (UIView *sheet in sheets)
            if (v.bounds.size.width >= sheet.bounds.size.width*.7 && [v isDescendantOfView:sheet]) { v.opaque = NO; return UIColor.clearColor; }
    BOOL appWall = appWallOn(), chatWall = chatWallOn();
    if (!appWall && !chatWall) return color;
    PVKind kind = kindOf(v);
    if (kind & PVKindLeave) return color;
    // Allow pre-window clearing only for Zalo's own cell subclasses (never UIKit/PV cells).
    if (!v.window) {
        if (!(kind & PVKindZaloCell) || !appWall || !neutralFor(color, v.traitCollection)) return color;
        v.opaque = NO;
        return UIColor.clearColor;
    }
    inFilter = YES;
    UIColor *out = color;
    if (neutralFor(color, v.traitCollection)) {
        BOOL listOrCell = (kind & PVKindList) != 0;
        BOOL nestedCell = !listOrCell && pvIsInsideCell(v) && (v.bounds.size.width == 0 || v.bounds.size.width >= 140.0);
        BOOL bigBox = !listOrCell && !nestedCell && v.bounds.size.width >= 260.0 && v.bounds.size.height >= 120.0 && !listOverlay(v);
        BOOL topHeader = !listOrCell && !nestedCell && !bigBox && v.frame.origin.y <= 140.0 &&
                         v.bounds.size.width >= 280.0 && v.bounds.size.height >= 40.0 && v.bounds.size.height <= 140.0;
        if ((listOrCell || nestedCell || bigBox || topHeader) && !PVComposerOwnsSurface(v)) {
            UIViewController *vc = pvOwningVC(v);
            BOOL okVC = vc && !pvBlockedVC(vc) && ([chats containsObject:vc] ? (chatWall || appWall) : appWall);
            if (topHeader && (!vc || !tabPage(vc))) okVC = NO;
            if (okVC) {
                if (!(kind & PVKindFloating)) {
                    v.opaque = NO;
                    out = UIColor.clearColor;
                }
            }
        }
    }
    inFilter = NO;
    return out;
}
// A row filled in before it was on screen was passed over, and stayed black until the
// list moved.
void PVXRowArrived(UIView *row) { if (row.window && (appWallOn() || chatWallOn() || liquidOn())) [row setNeedsLayout]; }
BOOL PVXShouldKeepCellClear(UIView *cell, UIColor *color) {
    if (!objc_getAssociatedObject(cell, &pvCellClearedKey)) return NO;
    return pvCellWallActive(cell) && neutralFor(color, cell.traitCollection);
}
// The list that holds a cleared cell, on a tab page: its own background, its
// header and footer, and plain pages between it and the screen (Danh bạ's pager).
static PVSurfaceState *looseState;   // put back by PVXRefreshSurfaces
static void pvClearListChrome(UIView *cell, UIViewController *vc) {
    UIView *list = cell.superview;
    for (int i = 0; list && i < 4 && !isList(list); i++) list = list.superview;
    if (!list || !isList(list) || !pvWallScreen(vc)) return;
    static char listStampKey;
    CFTimeInterval now = CACurrentMediaTime();
    NSNumber *stamp = objc_getAssociatedObject(list,&listStampKey);
    if (stamp && now - stamp.doubleValue < .5) return;
    objc_setAssociatedObject(list,&listStampKey,@(now),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!looseState) looseState = [PVSurfaceState new];
    [looseState clearPanel:list];
    UIView *bg = [(id)list backgroundView];
    if (bg && ![bg isKindOfClass:UIImageView.class]) { [looseState clearPanel:bg]; clearShells(looseState,bg,list.bounds.size.width,0); }
    if ([list isKindOfClass:UITableView.class]) {
        UIView *ends[2] = { ((UITableView *)list).tableHeaderView, ((UITableView *)list).tableFooterView };
        for (int i = 0; i < 2; i++) {
            if (!ends[i]) continue;
            [looseState clearPanel:ends[i]]; clearShells(looseState,ends[i],list.bounds.size.width,0);
        }
    }
    UIView *top = vc.viewIfLoaded;
    for (UIView *v = list.superview; v && top && v != top.superview && [v isDescendantOfView:top]; v = v.superview) {
        if ([v isKindOfClass:UIScrollView.class] && !isList(v)) { [looseState clearPanel:v]; continue; }
        if (v.bounds.size.width >= list.bounds.size.width*.78) [looseState clearPanel:v];
    }
}
static char pvCellLaterKey;
static BOOL paintedInside(UIView *v, CGSize row, int depth) {
    for (UIView *sub in v.subviews) {
        if (sub.hidden || (kindOf(sub) & PVKindLeave) || sub.bounds.size.width < row.width*.45 || sub.bounds.size.height < row.height*.45) continue;
        if (neutralFor(sub.backgroundColor,sub.traitCollection) || (depth > 0 && paintedInside(sub,row,depth-1))) return YES;
    }
    return NO;
}
// Sticker and GIF cells have no fill of their own: nothing to clear, only a button to keep on top.
static BOOL stickerCell(UIView *cell) {
    static Class kind; static dispatch_once_t once;
    dispatch_once(&once, ^{ kind = NSClassFromString(@"StickerPanelCollectionViewCell"); });
    if (!kind || ![cell isKindOfClass:kind]) return NO;
    UIView *button = ivarView(cell,@"_button");
    if (button.superview != cell) return YES;
    BOOL above = NO;
    for (UIView *sub in cell.subviews) {
        if (sub == button) { above = YES; continue; }
        if (!above || sub.hidden || !sub.userInteractionEnabled || sub.alpha < .02) continue;
        static BOOL told;
        if (!told) { told = YES; PVLog(@"sticker: was covered cell=%@",NSStringFromClass(cell.class)); }
        [cell bringSubviewToFront:button];
        break;
    }
    return YES;
}
void PVXMakeCellTransparent(UIView *cell) {
    if (stickerCell(cell)) return;
#if !TARGET_OS_SIMULATOR
    if (cell.window && ([cell isKindOfClass:UITableViewCell.class] || [cell isKindOfClass:UICollectionViewCell.class])) {
        static NSMutableSet<NSString *> *loggedClasses;
        static dispatch_once_t onceLog;
        dispatch_once(&onceLog, ^{ loggedClasses = [NSMutableSet set]; });
        NSString *cellCls = NSStringFromClass(cell.class);
        if (![loggedClasses containsObject:cellCls] && loggedClasses.count < 12) {
            UIViewController *vc = pvOwningVC(cell);
            NSString *vcName = vc ? NSStringFromClass(vc.class) : @"-";
            if (![vcName hasPrefix:@"PV"]) {
                [loggedClasses addObject:cellCls];
                UIView *cv = contentOf(cell);
                UIView *bv = [cell respondsToSelector:@selector(backgroundView)] ? [(id)cell backgroundView] : nil;
                NSMutableString *subDesc = [NSMutableString string];
                NSUInteger n = 0;
                for (UIView *sub in (cv ? cv.subviews : cell.subviews)) {
                    if (n++ >= 3) break;
                    [subDesc appendFormat:@"%@(%dx%d,bg=%d,c=%d) ",
                     NSStringFromClass(sub.class), (int)sub.bounds.size.width, (int)sub.bounds.size.height,
                     sub.backgroundColor != nil && ![sub.backgroundColor isEqual:UIColor.clearColor],
                     sub.layer.contents != nil];
                }
                PVLog(@"ui: cell=%@ vc=%@ active=%d tab=%d bg=%d lbg=%d c=%d cbg=%d cc=%d bgv=%@ subs=[%@]",
                      cellCls, vcName, pvCellWallActive(cell), vc ? tabPage(vc) : 0,
                      cell.backgroundColor != nil && ![cell.backgroundColor isEqual:UIColor.clearColor],
                      cell.layer.backgroundColor != NULL, cell.layer.contents != nil,
                      cv.backgroundColor != nil && ![cv.backgroundColor isEqual:UIColor.clearColor],
                      cv.layer.contents != nil, bv ? NSStringFromClass(bv.class) : @"-", subDesc);
            }
        }
    }
#endif
    if (!pvCellWallActive(cell)) return;
    if (PVInkOn() && ![chats containsObject:pvOwningVC(cell)]) PVInkRow(cell);
    if ([prefs() boolForKey:@"pvx.appwall"]) pvClearListChrome(cell, pvOwningVC(cell));
    UIView *content = contentOf(cell);
    UIView *existingBg = [cell respondsToSelector:@selector(backgroundView)] ? [(id)cell backgroundView] : nil;
    CFTimeInterval now = CACurrentMediaTime();
    NSNumber *stamp = objc_getAssociatedObject(cell, &pvCellStampKey);
    NSValue *prevSize = objc_getAssociatedObject(cell, &pvCellSizeKey);
    BOOL contentClear = !content || !content.backgroundColor || [content.backgroundColor isEqual:UIColor.clearColor];
    if (stamp && prevSize && now - stamp.doubleValue < 0.25 &&
        CGSizeEqualToSize(prevSize.CGSizeValue, cell.bounds.size) &&
        [cell.backgroundColor isEqual:UIColor.clearColor] && contentClear && !existingBg && !paintedInside(content,cell.bounds.size,2)) {
        // Zalo may still paint a layer inside this row, and nothing would lay it out
        // again: those rows stayed black between glass ones. Look once more.
        if (!objc_getAssociatedObject(cell,&pvCellLaterKey)) {
            objc_setAssociatedObject(cell,&pvCellLaterKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            __weak UIView *weak = cell;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.28*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
                UIView *row = weak;
                if (!row) return;
                objc_setAssociatedObject(row,&pvCellLaterKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                if (row.window) unanimated(^{ PVXMakeCellTransparent(row); });
            });
        }
        return;
    }
    objc_setAssociatedObject(cell, &pvCellStampKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(cell, &pvCellSizeKey, [NSValue valueWithCGSize:cell.bounds.size], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(cell, &pvCellClearedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (neutralFor(cell.backgroundColor, cell.traitCollection)) cell.backgroundColor = UIColor.clearColor;
    if (cell.layer.backgroundColor && neutralFor([UIColor colorWithCGColor:cell.layer.backgroundColor], cell.traitCollection))
        cell.layer.backgroundColor = nil;
    cell.opaque = NO;
    if (existingBg && ![existingBg isKindOfClass:UIImageView.class] && ![existingBg isKindOfClass:UIVisualEffectView.class]) {
        if (neutralFor(existingBg.backgroundColor, existingBg.traitCollection)) {
            existingBg.backgroundColor = UIColor.clearColor;
            existingBg.opaque = NO;
        }
        if (existingBg.layer.backgroundColor && neutralFor([UIColor colorWithCGColor:existingBg.layer.backgroundColor], existingBg.traitCollection))
            existingBg.layer.backgroundColor = nil;
        pvStripCellSub(existingBg, cell.bounds.size, 0);
        if (!existingBg.subviews.count) [(id)cell setBackgroundView:nil];
    }
    if ([cell respondsToSelector:@selector(backgroundConfiguration)]) {
        UIBackgroundConfiguration *cfg = [(id)cell backgroundConfiguration];
        if (cfg && !cfg.customView && !cfg.image && !cfg.visualEffect &&
            (!cfg.backgroundColor || neutralFor(cfg.backgroundColor, cell.traitCollection))) {
            UIBackgroundConfiguration *copy = [cfg copy];
            copy.backgroundColor = UIColor.clearColor;
            [(id)cell setBackgroundConfiguration:copy];
        }
    }
    if (content) {
        if (neutralFor(content.backgroundColor, content.traitCollection)) content.backgroundColor = UIColor.clearColor;
        if (content.layer.backgroundColor && neutralFor([UIColor colorWithCGColor:content.layer.backgroundColor], content.traitCollection))
            content.layer.backgroundColor = nil;
        content.opaque = NO;
        pvStripCellSub(content, cell.bounds.size, 0);
    }
    for (UIView *sub in cell.subviews) {
        if (sub == content || sub.hidden || [sub isKindOfClass:PVPane.class]) continue;
        if ([NSStringFromClass(sub.class) containsString:@"Background"] &&
            sub.bounds.size.width >= cell.bounds.size.width*.5 &&
            (!sub.backgroundColor || neutralFor(sub.backgroundColor, sub.traitCollection))) {
            sub.hidden = YES;
        }
    }
    glassRow(cell,pvOwningVC(cell));
}

void PVXRefreshSurfaces(void) {
    flagsAt = 0;
    showLines();
    [looseState reset]; looseState = nil;
    [looseBars reset]; looseBars = nil;
    for (PVSurfaceState *state in extras.allObjects) [state reset];
    [extras removeAllObjects];
    appImage = chatImage = callImage = nil;
    [UIView performWithoutAnimation:^{
        for (PVWallSlice *cover in covers.allObjects) {
            UIView *host = cover.superview;
            if (isList(host) && [(id)host backgroundView] == cover) [(id)host setBackgroundView:cover.original];
            else [cover removeFromSuperview];
            [host setNeedsLayout];
        }
        [covers removeAllObjects];
        for (UIView *cover in chatCovers.allObjects) {
            if ([cover isKindOfClass:PVLoopWallView.class]) [(PVLoopWallView *)cover stopLoop];
            [cover.superview setNeedsLayout];
            [cover removeFromSuperview];
        }
        [chatCovers removeAllObjects];
        [chatPlayers removeAllObjects];
        for (UIView *root in repaintRoots.allObjects) {
            [(PVSurfaceState *)objc_getAssociatedObject(root,&repaintKey) reset];
            objc_setAssociatedObject(root,&repaintKey,nil,OBJC_ASSOCIATION_ASSIGN);
            [root setNeedsLayout];
        }
        [repaintRoots removeAllObjects];
        for (UITableView *table in ownTables.allObjects) {
            objc_setAssociatedObject(table,&ownKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            table.backgroundColor = UIColor.systemGroupedBackgroundColor;
            for (PVPane *pane in [objc_getAssociatedObject(table,&ownPanesKey) allValues]) [pane removeFromSuperview];
            objc_setAssociatedObject(table,&ownPanesKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            for (UITableViewCell *cell in table.visibleCells) { cell.backgroundView = nil; cell.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor; }
            [table setNeedsLayout];
        }
        [ownTables removeAllObjects];
        for (UIViewController *host in hosts.allObjects) {
            UIImageView *wall = sharedWall(host);
            if ([wall isKindOfClass:PVLoopWallView.class]) [(PVLoopWallView *)wall stopLoop];
            [wall removeFromSuperview];
            objc_setAssociatedObject(host,&sharedKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [hosts removeAllObjects];
        for (UIViewController *vc in tabs.allObjects) {
            PVSurfaceState *s = objc_getAssociatedObject(vc,&rootKey);
            [s reset];
            objc_setAssociatedObject(vc,&rootKey,nil,OBJC_ASSOCIATION_ASSIGN);
            if (vc.isViewLoaded) { PVXApplyAppWallpaper(vc); [vc.view setNeedsLayout]; wakeRows(vc.view,0); }
        }
        for (UIViewController *vc in chats.allObjects) {
            PVSurfaceState *s = objc_getAssociatedObject(vc,&chatKey);
            [s reset];
            objc_setAssociatedObject(vc,&chatKey,nil,OBJC_ASSOCIATION_ASSIGN);
            if (vc.isViewLoaded) PVXApplyChatWallpaper(vc);
        }
    }];
}

#pragma mark - Screen structure for diagnostics

// Class names, sizes and colours only: never text, labels, images or names.
static void shoot(UIView *v, UIWindow *w, int depth, NSMutableString *out, int *left) {
    if (depth > 24 || *left <= 0 || v.hidden || v.alpha < .02) return;
    CGRect r = [v convertRect:v.bounds toView:w];
    if (!CGRectIntersectsRect(r,w.bounds)) return;
    (*left)--;
    CGFloat red=0,green=0,blue=0,alpha=0;
    NSString *bg = @"-";
    if (v.backgroundColor && [v.backgroundColor getRed:&red green:&green blue:&blue alpha:&alpha] && alpha > .01)
        bg = [NSString stringWithFormat:@"%02x%02x%02x/%d",(int)(red*255),(int)(green*255),(int)(blue*255),(int)(alpha*100)];
    [out appendFormat:@"%*s%@ %d,%d %dx%d bg=%@%@%@%@\n", depth, "", NSStringFromClass(v.class),
        (int)r.origin.x, (int)r.origin.y, (int)r.size.width, (int)r.size.height, bg,
        v.opaque ? @" o" : @"", v.layer.contents ? @" c" : @"",
        v.layer.cornerRadius > 0 ? @" r" : @""];
    for (UIView *sub in v.subviews) shoot(sub,w,depth+1,out,left);
}
// Walking the whole window drops frames, right after a screen opens or a field is
// tapped. Only for ten minutes after the user has sent a log.
static CFTimeInterval shotsUntil;
static BOOL shotsWanted(void) { return shotsUntil > 0 && CACurrentMediaTime() < shotsUntil; }
void PVXWatchScreens(void) { shotsUntil = CACurrentMediaTime() + 600; }
void PVXCaptureUI(UIViewController *vc) {
    if (!vc.isViewLoaded || !shotsWanted()) return;
    NSString *name = NSStringFromClass(vc.class);
    if ([name hasPrefix:@"PV"] || (!screenEligible(vc) && ![chats containsObject:vc] && ![name containsString:@"Profile"] && !searchScreen(vc) && !pushedScreen(vc))) return;
    // Walking the window costs a few frames, so not on every visit.
    static NSMutableDictionary<NSString *, NSNumber *> *taken;
    if (!taken) taken = [NSMutableDictionary dictionary];
    CFTimeInterval now = CACurrentMediaTime();
    if (taken[name] && now - taken[name].doubleValue < 8) return;
    taken[name] = @(now);
    __weak UIViewController *weakVC = vc;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIViewController *strong = weakVC;
        UIWindow *w = strong.viewIfLoaded.window;
        if (!w) return;
        NSMutableString *out = [NSMutableString stringWithFormat:@"== %@ tab=%d eligible=%d\n",
                                name, strong.tabBarController != nil, screenEligible(strong)];
        int left = 700;
        shoot(w,w,0,out,&left);
        @synchronized (NSUserDefaults.class) {
            if (!uiShots) uiShots = [NSMutableDictionary dictionary];
            if (uiShots.count < 16 || uiShots[name]) uiShots[name] = out;
        }
    });
}
// Pulling a list down opens Zalo's quick search; keep what is on screen then.
static void pullShot(UIScrollView *sv) {
    if (!sv.dragging || !shotsWanted() || !isList(sv) || !sv.window || sv.contentOffset.y + sv.adjustedContentInset.top > -60 ||
        sv.bounds.size.height < sv.window.bounds.size.height*.5) return;
    static CFTimeInterval last;
    CFTimeInterval now = CACurrentMediaTime();
    if (now - last < 20) return;
    last = now;
    __weak UIWindow *weak = sv.window;
    NSString *list = NSStringFromClass(sv.class);
    for (int i = 0; i < 2; i++)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)((i ? 0.9 : 0.05)*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            UIWindow *w = weak;
            if (!w) return;
            NSMutableString *out = [NSMutableString stringWithFormat:@"== keo-xuong %d list=%@\n",i,list];
            int left = 700;
            shoot(w,w,0,out,&left);
            @synchronized (NSUserDefaults.class) {
                if (!uiShots) uiShots = [NSMutableDictionary dictionary];
                uiShots[[NSString stringWithFormat:@"pull%d",i]] = out;
            }
        });
}
#pragma mark - Every button, for the log

NSString *PVVersion(void);

// One line for each button of a screen: class, place, size, colour behind it, the name of its
// picture in Zalo's own files, the method it calls, and whether glass lies under it. Never a
// title, a label, a name or a value.
static NSMutableDictionary<NSString *, NSString *> *buttonShots;
static NSMutableArray<NSString *> *presses;
static dispatch_queue_t shotQueue(void) {
    static dispatch_queue_t q; static dispatch_once_t once;
    dispatch_once(&once,^{ q = dispatch_queue_create("pv.buttons",dispatch_queue_attr_make_with_qos_class(NULL,QOS_CLASS_UTILITY,0)); });
    return q;
}
static NSURL *buttonFile(void) {
    return [[NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject URLByAppendingPathComponent:@"zalopv-buttons.plist"];
}
static void readButtons(void) {
    if (buttonShots) return;
    NSDictionary *kept = [NSDictionary dictionaryWithContentsOfURL:buttonFile() error:nil];
    buttonShots = [kept[@"v"] isEqual:PVVersion()] && [kept[@"s"] isKindOfClass:NSDictionary.class] ? [kept[@"s"] mutableCopy] : [NSMutableDictionary dictionary];
}
static NSString *codeName(NSString *name) {
    static NSCharacterSet *odd; static dispatch_once_t once;
    dispatch_once(&once,^{ odd = [[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.-:$@"] invertedSet]; });
    return [name isKindOfClass:NSString.class] && name.length && name.length <= 60 && [name rangeOfCharacterFromSet:odd].location == NSNotFound ? name : nil;
}
static NSString *pictureOf(UIView *v, int depth) {
    UIImage *image = [v isKindOfClass:UIImageView.class] ? ((UIImageView *)v).image : [v isKindOfClass:UIButton.class] ? ((UIButton *)v).currentImage : nil;
    if (image) {
        id asset = image.imageAsset;
        SEL ask = NSSelectorFromString(@"assetName");
        NSString *name = [asset respondsToSelector:ask] ? codeName(((id (*)(id,SEL))objc_msgSend)(asset,ask)) : nil;
        // Pictures made while running are called by a number of their own.
        return name && [name rangeOfString:@"^[0-9A-Fa-f]{8}-" options:NSRegularExpressionSearch].location == NSNotFound ? name : @"có";
    }
    if (depth > 0) for (UIView *sub in v.subviews) { NSString *name = sub.hidden ? nil : pictureOf(sub,depth-1); if (name) return name; }
    return nil;
}
static NSString *fillOf(UIView *v, CGSize size, int depth, BOOL *solid) {
    if (v.hidden || v.alpha < .02 || v.bounds.size.width < size.width*.6 || v.bounds.size.height < size.height*.5) return nil;
    if ([v isKindOfClass:PVPane.class] || [v isKindOfClass:UIVisualEffectView.class]) return nil;
    CGFloat r=0,g=0,b=0,a=0;
    CGColorRef c = v.layer.backgroundColor;
    if ((!c || CGColorGetAlpha(c) < .02) && [v.layer isKindOfClass:CAShapeLayer.class]) c = ((CAShapeLayer *)v.layer).fillColor;
    if (c && CGColorGetAlpha(c) > .02 && [[UIColor colorWithCGColor:c] getRed:&r green:&g blue:&b alpha:&a]) {
        if (a > .5) *solid = YES;
        return [NSString stringWithFormat:@"%02X%02X%02X/%d",(int)(MIN(1,MAX(0,r))*255),(int)(MIN(1,MAX(0,g))*255),(int)(MIN(1,MAX(0,b))*255),(int)(a*100)];
    }
    if ([v isKindOfClass:UIImageView.class] && ((UIImageView *)v).image && (((UIImageView *)v).image.capInsets.left > 0)) { *solid = YES; return @"tấm-ảnh"; }
    if (v.layer.contents && ![v isKindOfClass:UIImageView.class] && ![v isKindOfClass:UILabel.class]) return @"vẽ-liền";
    if (depth > 0) for (UIView *sub in v.subviews) { NSString *found = fillOf(sub,size,depth-1,solid); if (found) return found; }
    return nil;
}
static BOOL glassView(UIView *v) {
    if (v.hidden || v.alpha < .02) return NO;
    NSString *name = NSStringFromClass(v.class);
    return [v isKindOfClass:PVPane.class] || [name isEqualToString:@"PVGlassLook"] || ([v isKindOfClass:UIVisualEffectView.class] && ((UIVisualEffectView *)v).effect) || [name containsString:@"LiquidLens"];
}
static NSString *glassUnder(UIView *v, int depth) {
    // The mod's own buttons have iOS's glass style: iOS draws it without a view of its own.
    if ([v isKindOfClass:UIButton.class] && [NSStringFromClass(v.class) hasPrefix:@"PV"] && ((UIButton *)v).configuration) return @"của iOS";
    for (UIView *sub in v.subviews) if (glassView(sub)) return @"trong nút";
    if (depth > 0) for (UIView *sub in v.subviews) if (!sub.hidden && glassUnder(sub,depth-1)) return @"trong nút";
    return nil;
}
static NSString *glassBehind(UIView *v) {
    CGRect me = [v convertRect:v.bounds toView:nil];
    CGPoint middle = CGPointMake(CGRectGetMidX(me),CGRectGetMidY(me));
    UIView *up = v;
    for (int i = 0; up.superview && i < 9; i++, up = up.superview) {
        if (glassView(up.superview)) return @"nằm trong khung kính";
        for (UIView *sub in up.superview.subviews) {
            if (sub == up) break;                      // what comes later lies above it
            if (glassView(sub) && CGRectContainsPoint([sub convertRect:sub.bounds toView:nil],middle))
                return sub.bounds.size.height > me.size.height*2.4 ? @"thẻ kính phía sau" : @"phía sau";
        }
    }
    return nil;
}
static NSString *callOf(UIControl *c) {
    for (id target in c.allTargets) {
        if (target == NSNull.null) continue;
        for (NSNumber *event in @[@(UIControlEventTouchUpInside),@(UIControlEventTouchDown),@(UIControlEventValueChanged),@(UIControlEventPrimaryActionTriggered)])
            for (NSString *action in [c actionsForTarget:target forControlEvent:event.unsignedIntegerValue])
                if (codeName(action) && ![action isEqualToString:@"down:"] && ![action isEqualToString:@"up:"]) return [NSString stringWithFormat:@"%@.%@",NSStringFromClass([target class]),action];
    }
    return nil;
}
// Zalo's own colour stays under the piece of wallpaper on a header: that is no bare plate.
static BOOL wallOver(UIView *v, int depth) {
    for (UIView *sub in v.subviews)
        if (!sub.hidden && ([sub isKindOfClass:PVWallSlice.class] || (depth > 0 && wallOver(sub,depth-1)))) return YES;
    return NO;
}
static void listButtons(UIView *v, UIWindow *w, int depth, int *left, int *count, int *bare, NSMutableString *out) {
    if (depth > 60 || --*left < 0 || *count >= 170 || v.hidden || v.alpha < .02 || [v isKindOfClass:UIVisualEffectView.class] || [v isKindOfClass:PVPane.class] || [v isKindOfClass:UITabBar.class]) return;
    BOOL control = [v isKindOfClass:UIControl.class], tap = NO;
    if (!control && v.userInteractionEnabled && v.gestureRecognizers.count && v.bounds.size.height <= 90)
        for (UIGestureRecognizer *g in v.gestureRecognizers) if ([g isKindOfClass:UITapGestureRecognizer.class] && g.enabled) tap = YES;
    CGRect r = [v convertRect:v.bounds toView:w];
    if ((control || tap) && r.size.width >= 14 && r.size.height >= 14 && CGRectIntersectsRect(r,w.bounds)) {
        BOOL solid = NO;
        NSString *fill = fillOf(v,v.bounds.size,3,&solid);
        NSString *glass = glassUnder(v,3) ?: glassBehind(v), *picture = pictureOf(v,3), *call = control ? callOf((UIControl *)v) : nil;
        if (solid && !glass && [v isKindOfClass:UINavigationBar.class] && wallOver(v,3)) glass = @"hình nền";
        if (solid && !glass) ++*bare;
        ++*count;
        [out appendFormat:@"  %@ %@ %.0f,%.0f %.0fx%.0f nền=%@%@%@%@ kính=%@%@ trong %@\n",control ? @"nút" : @"chạm",NSStringFromClass(v.class),r.origin.x,r.origin.y,r.size.width,r.size.height,
            fill ?: @"không",v.layer.cornerRadius > 0 ? [NSString stringWithFormat:@" bo%.0f",v.layer.cornerRadius] : @"",picture ? [@" hình=" stringByAppendingString:picture] : @"",
            call ? [@" gọi=" stringByAppendingString:call] : @"",glass ?: @"không",solid && !glass ? @" <== NỀN ĐẶC CHƯA CÓ KÍNH" : @"",NSStringFromClass(v.superview.class)];
    }
    for (UIView *sub in v.subviews) listButtons(sub,w,depth+1,left,count,bare,out);
}
static __weak UIViewController *buttonScreen;
static void takeButtons(UIViewController *vc) {
    UIWindow *w = vc.viewIfLoaded.window;
    if (!w || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    CFTimeInterval began = CACurrentMediaTime();
    int left = 3000, count = 0, bare = 0;
    NSMutableString *out = [NSMutableString string];
    listButtons(w,w,0,&left,&count,&bare,out);
    if (!count) return;
    NSString *name = NSStringFromClass(vc.class);
    readButtons();
    NSDateFormatter *clock = [NSDateFormatter new];
    clock.dateFormat = @"HH:mm:ss";
    NSString *all = [NSString stringWithFormat:@"-- %@ · %@ · %d nút, %d nút nền đặc chưa có kính · %.0f ms%@\n%@",name,[clock stringFromDate:NSDate.date],count,bare,
                     (CACurrentMediaTime()-began)*1000,PVXLiquidLS() ? @" · Liquid LS" : @"",out];
    // A page seen again keeps its fullest list: a menu that was open, a panel that was up.
    NSString *more = [name stringByAppendingString:@" (nhiều nút nhất)"];
    if (buttonShots.count >= 90 && !buttonShots[name]) return;
    if (!buttonShots[more] || buttonShots[more].length < all.length) buttonShots[more] = all;
    buttonShots[name] = all;
    if ([buttonShots[more] isEqualToString:all]) [buttonShots removeObjectForKey:name];
    NSDictionary *keep = @{ @"v": PVVersion(), @"s": [buttonShots copy] };
    dispatch_async(shotQueue(),^{ [keep writeToURL:buttonFile() error:nil]; });
}
static void takeSoon(double wait) {
    static BOOL waiting; static CFTimeInterval last;
    if (waiting) return;
    waiting = YES;
    wait = MAX(wait,last+3-CACurrentMediaTime());      // a few milliseconds each: not more than one in three seconds
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(wait*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        waiting = NO; last = CACurrentMediaTime();
        UIViewController *vc = buttonScreen;
        if (vc) takeButtons(vc);
    });
}
void PVXCaptureButtons(UIViewController *vc) {
    UIView *view = vc.viewIfLoaded;
    if (!view.window || [vc isKindOfClass:UINavigationController.class] || [vc isKindOfClass:UITabBarController.class] || view.window.windowLevel != UIWindowLevelNormal ||
        view.bounds.size.height < view.window.bounds.size.height*.45 || view.bounds.size.width < view.window.bounds.size.width*.6) return;
    // A page inside a page (the panel of a chat) goes under the name of the page.
    for (UIViewController *up = vc.parentViewController; up && ![up isKindOfClass:UINavigationController.class] && ![up isKindOfClass:UITabBarController.class] && up.parentViewController; up = up.parentViewController) vc = up;
    NSString *name = NSStringFromClass(vc.class), *window = NSStringFromClass(view.window.class);
    if ([name hasPrefix:@"PV"] || [name hasPrefix:@"UI"] || [window hasPrefix:@"UIText"] || [window hasPrefix:@"UIRemote"] || [window hasPrefix:@"PV"]) return;
    buttonScreen = vc;
    takeSoon(1.2);
}
void PVXButtonPressed(UIControl *button, SEL action, id target) {
    NSString *call = codeName(NSStringFromSelector(action));
    if (!call || [call isEqualToString:@"down:"] || [call isEqualToString:@"up:"] || [NSStringFromClass([target class]) hasPrefix:@"PV"]) return;
    CGRect r = [button convertRect:button.bounds toView:nil];
    NSString *line = [NSString stringWithFormat:@"  %@ %.0f,%.0f %.0fx%.0f gọi=%@.%@ ở %@\n",NSStringFromClass(button.class),
        r.origin.x,r.origin.y,r.size.width,r.size.height,NSStringFromClass([target class]),call,NSStringFromClass(buttonScreen.class)];
    if (!presses) presses = [NSMutableArray array];
    [presses addObject:line];
    if (presses.count > 40) [presses removeObjectAtIndex:0];
    if (buttonScreen) takeSoon(.9);       // what opened may have buttons of its own
}
NSString *PVXButtonDump(void) {
    __block NSString *all = @"";
    void (^read)(void) = ^{
        readButtons();
        if (!buttonShots.count && !presses.count) return;
        NSMutableString *out = [NSMutableString stringWithString:@"\n=== Các nút của từng màn hình (tên lớp, chỗ, cỡ, màu, lệnh; không có chữ hay tên người) ===\n"];
        for (NSString *key in [buttonShots.allKeys sortedArrayUsingSelector:@selector(compare:)]) [out appendString:buttonShots[key]];
        if (presses.count) { [out appendString:@"=== Nút vừa bấm ===\n"]; [out appendString:[presses componentsJoinedByString:@""]]; }
        all = out;
    };
    if (NSThread.isMainThread) read(); else dispatch_sync(dispatch_get_main_queue(),read);
    return all;
}

NSString *PVXUIDump(void) {
    @synchronized (NSUserDefaults.class) {
        if (!uiShots.count) return @"";
        return [@"\n=== Cấu trúc màn hình (chỉ tên lớp, kích thước, màu) ===\n"
                stringByAppendingString:[uiShots.allValues componentsJoinedByString:@""]];
    }
}

#pragma mark - Buttons Zalo's page engine paints

// "Nhận ưu đãi" on the card of an Official Account and the grey pills above the keyboard ("Đăng ký
// gói"): the server says how they look and the page engine paints a plain colour on the layer of a
// view. Grey turns into clear glass, a colour of its own into glass of that colour.
static BOOL answersTaps(UIView *v) {
    SEL tap = NSSelectorFromString(@"shouldReceiveClick");
    for (UIView *up = v; up && up.bounds.size.height <= v.bounds.size.height+8 && up.bounds.size.width <= v.bounds.size.width+8; up = up.superview)
        if ([up respondsToSelector:tap] && ((BOOL (*)(id, SEL))objc_msgSend)(up,tap)) return YES;
    return NO;
}
static void pagePart(UIView *v, BOOL menu) {
    static char toneKey;
    CGSize size = v.bounds.size;
    if (v.hidden || ![NSStringFromClass(v.class) hasPrefix:@"ZINSIOS"] || size.height < 24 || size.height > 60 || size.width < 44 || size.width < size.height*1.3) return;
    CGColorRef raw = v.layer.backgroundColor;
    CGFloat r=0,g=0,b=0,a=0;
    BOOL filled = raw && [[UIColor colorWithCGColor:raw] getRed:&r green:&g blue:&b alpha:&a] && a > .3;
    BOOL ours = objc_getAssociatedObject(v,&backingKey) != nil;
    if (!filled && !ours) return;
    if (filled) {
        BOOL hue = MAX(r,MAX(g,b))-MIN(r,MIN(g,b)) > .14;
        // A white plate in the dark theme lies under a bar code, and grey that nobody can tap is a label.
        if (!hue && !themeFill(v)) return;
        if (!menu && !answersTaps(v)) return;
        objc_setAssociatedObject(v,&toneKey,hue ? [UIColor colorWithRed:r green:g blue:b alpha:.5] : nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        dropFill(v);
    }
    UIColor *tone = objc_getAssociatedObject(v,&toneKey);
    [backing(v,v.bounds,MAX(v.layer.cornerRadius,8),YES) stain:tone];
    if (!tone) { PVInkTree(v); PVInkLater(v); }
}
static void pageWalk(UIView *v, BOOL menu, int depth, int *left) {
    if (--*left < 0 || depth > 16 || v.hidden || [v isKindOfClass:PVPane.class] || [v isKindOfClass:UIVisualEffectView.class] || [v isKindOfClass:UILabel.class] || [v isKindOfClass:UIImageView.class]) return;
    pagePart(v,menu);
    for (UIView *sub in v.subviews) pageWalk(sub,menu,depth+1,left);
}
static BOOL menuOfOA(UIView *v) { NSString *n = NSStringFromClass(v.class); return [n hasPrefix:@"ZInstant"] && ([n containsString:@"QuickMenuView"] || [n containsString:@"OAMenu"]); }
void PVXGlassCardParts(UIView *card) {
    if (!chatGlass(card)) return;
    int left = 220;
    unanimated(^{ int n = left; pageWalk(card,NO,0,&n); });
}
// Painted anew by itself, after a tap or when its words arrive.
static void pageAgain(UIView *part) {
    if (!part.window) return;
    int up = 0;
    for (UIView *v = part; v && up < 40; v = v.superview, up++) {
        BOOL menu = menuOfOA(v);
        if (!menu && ![v isKindOfClass:UITableViewCell.class] && ![v isKindOfClass:UICollectionViewCell.class]) continue;
        if (menu ? liquidOn() && !PVXPlainLook(part,YES) : chatGlass(part) && [NSStringFromClass(v.class) hasPrefix:@"AL"]) unanimated(^{ pagePart(part,menu); });
        return;
    }
}

#pragma mark - Notices, bars and tips that were still solid

// Grey that belongs to the theme in use. A dark notice in the light theme has white words,
// and those would vanish on light glass: it stays as Zalo made it.
static BOOL themeFill(UIView *v) {      // see pagePart as well
    if (!flatFill(v)) return NO;
    UIColor *color = v.backgroundColor ?: [UIColor colorWithCGColor:v.layer.backgroundColor];
    CGFloat r=0,g=0,b=0,a=0;
    if (![[color resolvedColorWithTraitCollection:v.traitCollection] getRed:&r green:&g blue:&b alpha:&a]) return NO;
    return (r+g+b)/3 < .5 ? v.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark : v.traitCollection.userInterfaceStyle != UIUserInterfaceStyleDark;
}
static void barPlates(UIView *v, CGSize full, int depth, NSMutableArray<UIView *> *out) {
    if (v.hidden || [v isKindOfClass:PVPane.class] || [v isKindOfClass:UIVisualEffectView.class] || [v isKindOfClass:UILabel.class] ||
        v.bounds.size.width < full.width*.8 || v.bounds.size.height < full.height*.7) return;
    if (themeFill(v)) [out addObject:v];
    if (depth > 0) for (UIView *sub in v.subviews) barPlates(sub,full,depth-1,out);
}
static void glassNotice(UIView *bar) {
    static char plateKey;
    CGSize size = bar.bounds.size;
    PVPane *pane = objc_getAssociatedObject(bar,&backingKey);
    if (!bar.window || !liquidOn() || PVXPlainLook(bar,YES) || size.height < 24 || size.height > 220 || size.width < 60) { pane.hidden = YES; return; }
    if (menuOfOA(bar)) { int left = 160; unanimated(^{ int n = left; pageWalk(bar,YES,0,&n); }); }
    unanimated(^{
        NSMutableArray<UIView *> *plates = [NSMutableArray array];
        barPlates(bar,size,3,plates);
        UIView *plate = plates.lastObject;       // the innermost is the card itself
        if (plate) {
            CGRect at = [plate convertRect:plate.bounds toView:bar];
            CGFloat radius = plate.layer.cornerRadius;
            // From edge to edge it was a stripe; as glass it becomes a pill with some air.
            if (radius < 4) { if (at.size.width >= bar.window.bounds.size.width-2) at = CGRectInset(at,6,2); radius = MIN(16,at.size.height/2); }
            for (UIView *v in plates) { dropFill(v); v.layer.shadowOpacity = 0; v.layer.borderWidth = 0; }
            objc_setAssociatedObject(bar,&plateKey,@[ [NSValue valueWithCGRect:at], @(radius), [NSValue valueWithCGSize:size] ],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        NSArray *was = objc_getAssociatedObject(bar,&plateKey);
        if (!was) return;
        CGRect at = [was[0] CGRectValue]; CGSize then = [was[2] CGSizeValue];
        at.size.width += size.width-then.width; at.size.height += size.height-then.height;
        [backing(bar,at,MIN([was[1] doubleValue],at.size.height/2),YES) dense];
        PVInkWords(bar);
    });
}
// These classes are only there once Zalo's frameworks are, and some have no layout of their own.
void PVXNoticesStart(void) {
    static dispatch_once_t once;
    dispatch_once(&once,^{
        if (!NSClassFromString(@"UIGlassEffect")) return;
        int found = 0;
        for (NSString *name in @[ @"LiveLocationBannerView", @"E2EEChatBannerView", @"WarningBannerView", @"OARelationBannerView", @"MentionViewHeader",
                @"C4WRollSuggestionView", @"ZDOAQuickReplyView", @"OAQuickReplyCollectionViewCell", @"TransparentQuickReplyView", @"ContactSuggestionView",
                @"PhotoSuggestionView", @"MCAIFeedbackSnackBar", @"MSPlayingBottomView", @"ReplyStickerPopup", @"PCBannerView", @"ZAPhotoPermissionBanner",
                @"NotifPermissionRemindBanner", @"ALFloatingNotiView", @"_TtC10ZAZCloudUI18ZABannerStatusView", @"CDBRestoreBanner", @"CDBPwdRemindView",
                @"ZAWarningFullStorageBannerView", @"ContactBanner", @"GroupInviteBottomView", @"UXPhotoHDToastView", @"UXSocialPhotoSavingToastView",
                @"ZASocialTooltipView", @"ZInstantOAMenuV2View", @"ZInstantOAQuickMenuView", @"ZInstantQuickMenuView",
                @"_TtC12ChatCommonUIP33_8464F196BCFD5F5BB76E1E1A3B72F5CC17FullWidthSnackbar" ]) {
            Class type = NSClassFromString(name);
            if (![type isSubclassOfClass:UIView.class]) continue;
            SEL sel = @selector(layoutSubviews);
            Class parent = class_getSuperclass(type);
            __block IMP before = NULL;
            IMP mine = imp_implementationWithBlock(^(UIView *me) {
                if (before) ((void (*)(id, SEL))before)(me,sel);
                else { struct objc_super up = { me, parent }; ((void (*)(struct objc_super *, SEL))objc_msgSendSuper)(&up,sel); }
                glassNotice(me);
            });
            Method own = class_getInstanceMethod(type,sel);
            if (!class_addMethod(type,sel,mine,method_getTypeEncoding(own))) before = method_setImplementation(own,mine);
            found++;
        }
        PVLog(@"ui: notices found=%d",found);
    });
}

// What is still solid on a page, by class name and size, for the log: the only way to know
// about pages nobody has sent a picture of.
static void findSolid(UIView *v, UIWindow *w, int depth, NSMutableArray<NSString *> *out, int *left) {
    if (--*left < 0 || depth > 26 || out.count >= 6 || v.hidden || v.alpha < .05) return;
    NSString *name = NSStringFromClass(v.class);
    if ([name hasPrefix:@"PV"] || [name hasPrefix:@"WK"] || [v isKindOfClass:UILabel.class] || [v isKindOfClass:UIVisualEffectView.class] ||
        [v isKindOfClass:UISwitch.class] || [v isKindOfClass:UIImageView.class]) return;
    CGRect at = [v convertRect:v.bounds toView:w];
    if (!CGRectIntersectsRect(at,w.bounds)) return;
    if (at.size.width >= 40 && at.size.height >= 20 && flatFill(v) && !underPane(v)) {
        NSString *line = [NSString stringWithFormat:@"%@ %dx%d",name,(int)at.size.width,(int)at.size.height];
        if (![out containsObject:line]) [out addObject:line];
        return;
    }
    for (UIView *sub in v.subviews) findSolid(sub,w,depth+1,out,left);
}
void PVXNoteSolid(UIViewController *vc) {
    static NSMutableDictionary<NSString *, NSNumber *> *seen;
    NSString *name = NSStringFromClass(vc.class);
    if (!liquidOn() || !vc.isViewLoaded || [name hasPrefix:@"PV"] || (!appWallOn() && !chatWallOn()) || pvBlockedVC(vc)) return;
    if (!seen) seen = [NSMutableDictionary dictionary];
    if (seen[name].intValue >= 2 || seen.count > 40) return;
    seen[name] = @(seen[name].intValue+1);
    __weak UIViewController *weak = vc;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(2*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        UIWindow *w = weak.viewIfLoaded.window;
        if (!w) return;
        NSMutableArray<NSString *> *out = [NSMutableArray array];
        int left = 700;
        findSolid(weak.view,w,0,out,&left);
        for (NSString *line in out) PVLog(@"ui: solid %@ at %@",line,name);
    });
}

#pragma mark - A pill with two choices, and the day between messages

// The dark slab is taken away; the plate under the choice in use becomes a lighter spot.
static void switchParts(UIView *v, UIView *bar, UIColor *chosen, int depth) {
    if (v.hidden || [v isKindOfClass:PVPane.class] || [v isKindOfClass:UILabel.class] || [v isKindOfClass:UIImageView.class] || [v isKindOfClass:UIVisualEffectView.class]) return;
    CGFloat w = v.bounds.size.width/MAX(1,bar.bounds.size.width), h = v.bounds.size.height/MAX(1,bar.bounds.size.height);
    if (h > .5 && greyFill(v)) {
        if (w > .8) dropFill(v);
        else if (w > .2 && ![v.backgroundColor isEqual:chosen]) { v.layer.shadowOpacity = 0; v.backgroundColor = chosen; }
    }
    if (h > .5 && v.layer.borderWidth > 0) v.layer.borderWidth = 0;
    for (CALayer *layer in v.layer.sublayers) {
        if ([layer.delegate isKindOfClass:UIView.class] || layer.bounds.size.height < bar.bounds.size.height*.5) continue;
        BOOL shape = [layer isKindOfClass:CAShapeLayer.class], whole = layer.bounds.size.width > bar.bounds.size.width*.8;
        CGColorRef raw = shape ? ((CAShapeLayer *)layer).fillColor : layer.backgroundColor;
        if (!raw || CGColorGetAlpha(raw) < .3 || !greyOrEmpty(raw)) continue;
        CGColorRef next = whole ? UIColor.clearColor.CGColor : chosen.CGColor;
        if (shape) ((CAShapeLayer *)layer).fillColor = next; else layer.backgroundColor = next;
    }
    if (depth > 0) for (UIView *sub in v.subviews) switchParts(sub,bar,chosen,depth-1);
}
void PVXGlassSwitch(UIView *bar) {
    if (!bar) return;
    PVPane *pane = objc_getAssociatedObject(bar,&backingKey);
    CGSize size = bar.bounds.size;
    if (!bar.window || !liquidOn() || PVXPlainLook(bar,YES) || size.height < 24 || size.height > 64 || size.width < 100) { pane.hidden = YES; return; }
    BOOL dark = bar.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    static UIColor *light, *deep; static dispatch_once_t once;
    dispatch_once(&once,^{ light = [UIColor colorWithWhite:1 alpha:.26]; deep = [UIColor colorWithWhite:0 alpha:.13]; });
    unanimated(^{
        switchParts(bar,bar,dark ? light : deep,4);
        backing(bar,bar.bounds,size.height/2,YES);
    });
}
void PVXGlassDay(UIView *cell) {
    static char had;
    if (!chatGlass(cell)) return;
    for (NSString *name in @[ @"_timeButton", @"_unreadButton" ]) {
        UIButton *pill = (UIButton *)ivarView(cell,name);
        CGSize size = pill.bounds.size;
        if (![pill isKindOfClass:UIButton.class] || pill.hidden || size.height < 14 || size.height > 48 || size.width < 30) continue;
        unanimated(^{
            if ([pill backgroundImageForState:UIControlStateNormal]) {
                [pill setBackgroundImage:nil forState:UIControlStateNormal];
                objc_setAssociatedObject(pill,&had,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (greyFill(pill)) { dropFill(pill); objc_setAssociatedObject(pill,&had,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
            if (objc_getAssociatedObject(pill,&had)) backing(pill,pill.bounds,size.height/2,YES);
        });
    }
}

void PVXGlassDate(CALayer *text, int shown) {
    if (!NSThread.isMainThread) return;
    CALayer *up = text.superlayer;
    while (up && ![up.delegate isKindOfClass:UIView.class]) up = up.superlayer;
    UIView *host = (UIView *)up.delegate;
    if (!host.window) return;
    PVPane *pane = objc_getAssociatedObject(host,&backingKey);
    if (!liquidOn() || PVXPlainLook(host,YES)) { pane.hidden = YES; return; }
    CGRect at = [text.superlayer convertRect:text.frame toLayer:host.layer];
    if (at.size.width < 20 || at.size.height < 12 || at.size.height > 60) { pane.hidden = YES; return; }
    BOOL wasHidden = !pane || pane.hidden;
    if (wasHidden && shown != 1) return;         // nothing to follow before it has come
    unanimated(^{
        text.backgroundColor = UIColor.clearColor.CGColor;
        text.borderWidth = 0; text.shadowOpacity = 0;
        PVPane *mine = backing(host,at,at.size.height/2,YES);
        if (wasHidden) mine.alpha = 0;
    });
    if (shown < 0) return;
    pane = objc_getAssociatedObject(host,&backingKey);
    static char goingKey;
    objc_setAssociatedObject(pane,&goingKey,@(shown == 0),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [UIView animateWithDuration:.2 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{ pane.alpha = shown; } completion:^(BOOL done) {
        if ([objc_getAssociatedObject(pane,&goingKey) boolValue]) pane.hidden = YES;
    }];
}

#pragma mark - "Cập nhật trạng thái"

// Zalo's server draws this page: its colour, its cards and its snow are layers of its own page
// engine. The page keeps its white words and signs, so our picture and glass stay dark here.
static __weak UIViewController *statusPage;
static double statusAsked;
static char statusKey;
void PVXStatusAsked(void) { statusAsked = CACurrentMediaTime(); }
static BOOL pageLayer(CALayer *layer) {
    NSString *name = NSStringFromClass(layer.class);
    return [name hasPrefix:@"ZINSIOS"] && [name containsString:@"Background"];
}
static BOOL pageFill(UIView *v) {
    if (v.layer.backgroundColor && CGColorGetAlpha(v.layer.backgroundColor) > .02) return YES;
    for (CALayer *layer in v.layer.sublayers) if (pageLayer(layer) && !layer.hidden) return YES;
    return NO;
}
// A moving picture (the snow) can be the background of a view as well: that one stays.
static void dropPageFill(UIView *v) {
    dropFill(v);
    for (CALayer *layer in v.layer.sublayers) {
        if (!pageLayer(layer)) continue;
        layer.backgroundColor = nil;
        BOOL keep = NO;
        for (CALayer *part in layer.sublayers) {
            NSString *name = NSStringFromClass(part.class);
            if ([name containsString:@"Gradient"] || [name hasSuffix:@"BackgroundImageLayer"]) part.hidden = YES; else keep = YES;
        }
        if (!keep) layer.hidden = YES;
    }
}
static void statusWalk(UIView *v, CGSize page, BOOL wall, int depth, int *left, int *cards) {
    for (UIView *sub in v.subviews) {
        if (--*left < 0) return;
        if (sub.hidden || [sub isKindOfClass:PVPane.class] || [sub isKindOfClass:PVWallSlice.class] || [sub isKindOfClass:UIVisualEffectView.class] ||
            [sub isKindOfClass:UILabel.class] || [sub isKindOfClass:UIImageView.class]) continue;
        CGSize size = sub.bounds.size;
        if (size.width >= page.width*.95 && size.height >= page.height*.6) { if (wall && pageFill(sub)) dropPageFill(sub); }
        else if (liquidOn() && size.width >= page.width*.8 && size.width < page.width*.97 && size.height >= 80 &&
                 (pageFill(sub) || objc_getAssociatedObject(sub,&backingKey))) {
            CGFloat radius = sub.layer.cornerRadius;
            for (CALayer *layer in sub.layer.sublayers) if (pageLayer(layer)) radius = MAX(radius,layer.cornerRadius);
            dropPageFill(sub);
            PVPane *pane = backing(sub,sub.bounds,radius >= 4 ? radius : 14,YES);
            if (pane.overrideUserInterfaceStyle != UIUserInterfaceStyleDark) pane.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
            (*cards)++;
            continue;
        }
        if (depth < 24) statusWalk(sub,page,wall,depth+1,left,cards);
    }
}
static void statusDress(UIViewController *vc) {
    UIView *root = vc.viewIfLoaded;
    if (!root.window) return;
    BOOL wall = [prefs() boolForKey:@"pvx.appwall"];
    if (wall && !appImage) appImage = wallImage(PVXAppWallURL());
    if (!appImage) wall = NO;
    if (!wall && !liquidOn()) return;
    __block int cards = 0;
    unanimated(^{
        if (wall) {
            PVWallSlice *cover = coverIn(root);
            if (!cover) {
                cover = [[PVWallSlice alloc] initWithPicture:appImage soften:1];
                cover.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
                cover.frame = root.bounds;
                cover.autoresizingMask = UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
                UIView *shade = [[UIView alloc] initWithFrame:cover.bounds];
                shade.autoresizingMask = cover.autoresizingMask;
                shade.backgroundColor = [UIColor colorWithWhite:0 alpha:.26];
                shade.layer.zPosition = 1;
                [cover addSubview:shade];
                if (!covers) covers = NSHashTable.weakObjectsHashTable;
                [covers addObject:cover]; watchCovers();
                [root insertSubview:cover atIndex:0];
            }
            lowest(cover,root);
            [cover align];
        }
        int left = 1600;
        statusWalk(root,root.bounds.size,wall,0,&left,&cards);
    });
    if (cards && ![objc_getAssociatedObject(vc,&statusKey) isEqual:@2]) {
        objc_setAssociatedObject(vc,&statusKey,@2,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        PVLog(@"ui: cover extra=%@ glass=%d", NSStringFromClass(vc.class), MIN(cards,999));
    }
}
static BOOL statusWords(UIView *v, int depth, int *left) {
    for (UIView *sub in v.subviews) {
        if (--*left < 0) return NO;
        NSString *words = sub.accessibilityLabel;
        if (words.length < 60 && ([words containsString:@"Cập nhật trạng thái"] || [words containsString:@"Hiển thị trong 24 giờ"])) return YES;
        if (depth < 24 && statusWords(sub,depth+1,left)) return YES;
    }
    return NO;
}
static int statusWhy(UIViewController *vc) {
    if (CACurrentMediaTime()-statusAsked < 4 && statusAsked > 0) return 1;
    if ([vc respondsToSelector:@selector(apiInfo)]) {
        id info = ((id (*)(id,SEL))objc_msgSend)(vc,@selector(apiInfo));
        NSString *about = [info isKindOfClass:NSDictionary.class] ? [info description].lowercaseString : @"";
        if ([about containsString:@"emoji"] && [about containsString:@"status"] && ![about containsString:@"detail"]) return 2;
    }
    int left = 500;
    return vc.viewIfLoaded.window && statusWords(vc.view,0,&left) ? 3 : 0;
}
// Asked as the page comes up, once it is loaded, and whenever it draws a part anew.
void PVXStatusPage(UIViewController *vc) {
    NSNumber *known = objc_getAssociatedObject(vc,&statusKey);
    if (!known) {
        int why = statusWhy(vc);
        if (!why) return;
        objc_setAssociatedObject(vc,&statusKey,@1,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        PVLog(@"ui: cover extra=%@ why=%d", NSStringFromClass(vc.class), why);
    }
    statusPage = vc;
    __weak UIViewController *weak = vc;
    statusDress(vc);
    for (NSNumber *wait in @[ @.05, @.3, @.9 ])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(wait.doubleValue*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ if (weak) statusDress(weak); });
}
void PVXStatusPart(void) {
    static BOOL waiting;
    if (waiting || !statusPage) return;
    waiting = YES;
    dispatch_async(dispatch_get_main_queue(),^{ waiting = NO; if (statusPage) statusDress(statusPage); });
}

#pragma mark - The call page

static char callKindKey;
UIImage *PVXCallSign(UIButton *button, UIImage *image, UIControlState state) {
    if (!image || !liquidOn()) return image;
    int kind = 0;
    UIImage *sign = PVInkCallSign(image,&kind);
    if (state == UIControlStateNormal) {
        objc_setAssociatedObject(button,&callKindKey,@(kind),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [button setNeedsLayout];
    }
    return sign;
}
void PVXCallButton(UIButton *button) {
    PVPane *pane = objc_getAssociatedObject(button,&backingKey);
    int kind = [objc_getAssociatedObject(button,&callKindKey) intValue];
    CGRect at = button.imageView.frame;
    if (at.size.width < 20) at = button.bounds;
    CGFloat side = MIN(at.size.width,at.size.height);
    if (!kind || !liquidOn() || side < 24 || side > 140) { pane.hidden = YES; return; }
    at = CGRectMake(CGRectGetMidX(at)-side/2,CGRectGetMidY(at)-side/2,side,side);
    unanimated(^{
        PVPane *mine = backing(button,at,side/2,YES);
        if (mine.overrideUserInterfaceStyle != UIUserInterfaceStyleDark) mine.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        static UIColor *red; static dispatch_once_t once;
        dispatch_once(&once,^{ red = [UIColor colorWithRed:1 green:.12 blue:.12 alpha:.4]; });
        [mine stain:kind == 2 ? red : nil];
    });
}
// "Bạn đang dùng loa ngoài" and the other short notes under the name.
void PVXCallNote(UIView *note) {
    UIView *plate = ivarView(note,@"_backgroundView");
    if (![plate isKindOfClass:UIView.class] || !liquidOn()) return;
    CGSize size = plate.bounds.size;
    PVPane *pane = objc_getAssociatedObject(plate,&backingKey);
    BOOL fill = plate.backgroundColor && CGColorGetAlpha(plate.backgroundColor.CGColor) > .04;
    if (!fill && !pane) return;
    if (size.width < 30 || size.height < 14 || size.height > 120) { pane.hidden = YES; return; }
    unanimated(^{
        if (fill) dropFill(plate);
        PVPane *mine = backing(plate,plate.bounds,MIN(size.height/2,16),YES);
        if (mine.overrideUserInterfaceStyle != UIUserInterfaceStyleDark) mine.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    });
}
// The blue behind a voice call gives way to the call page's own wallpaper, or else to the
// app's. A picture the other person or Zalo set for calls, one chosen under "Phong cách của
// tôi", and a video call's empty background all stay.
void PVXCallBack(UIView *back, int plain) {
    static char plainKey, wallKey;
    if (plain >= 0) objc_setAssociatedObject(back,&plainKey,@(plain),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    BOOL own = PVXOwnCallWall();
    BOOL want = [objc_getAssociatedObject(back,&plainKey) boolValue] && (own || [prefs() boolForKey:@"pvx.appwall"]) && !PVStyleHasCallPicture();
    if (want && own && !callImage) callImage = wallImage(PVXCallWallURL());
    if (want && !own && !appImage) appImage = wallImage(PVXAppWallURL());
    UIImage *picture = own ? callImage : appImage;
    UIView *wall = objc_getAssociatedObject(back,&wallKey);
    if (wall && (wall.superview != back || (want && own == [wall isKindOfClass:PVWallSlice.class]))) {
        if ([wall isKindOfClass:PVLoopWallView.class]) [(PVLoopWallView *)wall stopLoop];
        [wall removeFromSuperview];
        objc_setAssociatedObject(back,&wallKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        wall = nil;
    }
    if (!want || !picture) {
        if (!wall || wall.hidden) return;
        wall.hidden = YES;
        if ([wall isKindOfClass:PVWallSlice.class]) [(PVWallSlice *)wall displayVideo:nil];
        else watchCallFilm();
        return;
    }
    unanimated(^{
        UIView *mine = wall;
        if (!mine) {
            NSURL *film = own && [NSFileManager.defaultManager fileExistsAtPath:PVXCallWallVideoURL().path] ? PVXCallWallVideoURL() : nil;
            mine = own ? backdrop(picture,film,0) : [[PVWallSlice alloc] initWithPicture:picture soften:1];
            mine.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
            mine.frame = back.bounds;
            mine.autoresizingMask = UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
            UIView *shade = [[UIView alloc] initWithFrame:mine.bounds];
            shade.autoresizingMask = mine.autoresizingMask;
            shade.backgroundColor = [UIColor colorWithWhite:0 alpha:own ? .38 : .3];
            shade.layer.zPosition = 1;
            [mine addSubview:shade];
            if (!covers) covers = NSHashTable.weakObjectsHashTable;
            if (!own) { ((PVWallSlice *)mine).alone = YES; [covers addObject:(PVWallSlice *)mine]; }
            else if (film) callFilm = (PVLoopWallView *)mine;
            watchCovers();
            objc_setAssociatedObject(back,&wallKey,mine,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [back addSubview:mine];
            PVLog(@"ui: cover extra=%@ glass=%d own=%d film=%d", NSStringFromClass(back.class), liquidOn(), own,
                  own ? film != nil : [NSFileManager.defaultManager fileExistsAtPath:PVXAppWallVideoURL().path]);
        }
        mine.hidden = NO;
        if (back.subviews.lastObject != mine && mayMove(mine)) [back bringSubviewToFront:mine];
        if (own) watchCallFilm(); else [(PVWallSlice *)mine align];
    });
}
BOOL PVXGlassPill(UIView *pill, CGFloat radius) {
    if (!liquidOn()) { [objc_getAssociatedObject(pill,&backingKey) removeFromSuperview]; return NO; }
    if (pill.bounds.size.width < 20) return YES;
    unanimated(^{
        PVPane *mine = backing(pill,pill.bounds,radius,YES);
        if (mine.overrideUserInterfaceStyle != UIUserInterfaceStyleDark) mine.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        static UIColor *smoke; static dispatch_once_t once;
        dispatch_once(&once,^{ smoke = [UIColor colorWithWhite:0 alpha:.28]; });   // the pill also lies over light pages
        [mine stain:smoke];
    });
    return YES;
}

#pragma mark - Beside and inside a message

// The name over a bubble that has no room for it, and the round sign of a file.
void PVXGlassNames(UIView *cell) {
    if (!chatGlass(cell)) return;
    UIView *name = ivarView(cell,@"_ownerLabelBackground");
    if ([name isKindOfClass:UIView.class]) {
        CGSize size = name.bounds.size;
        PVPane *pane = objc_getAssociatedObject(name,&backingKey);
        if (!name.hidden && size.width >= 20 && size.height >= 12 && size.height <= 44 && (pane || greyFill(name)))
            unanimated(^{ if (greyFill(name)) dropFill(name); backing(name,name.bounds,size.height/2,YES); });
        else pane.hidden = YES;
    }
    static Class file; static dispatch_once_t once;
    dispatch_once(&once,^{ file = NSClassFromString(@"ALFileTableItemCell"); });
    if (!file || ![cell isKindOfClass:file]) return;
    UIView *sign = ivarView(cell,@"_stateDlButton");
    if ([sign isKindOfClass:UIView.class] && !sign.hidden) unanimated(^{ disc(sign,NO); });
}
