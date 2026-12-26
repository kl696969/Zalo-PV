// SPDX-License-Identifier: GPL-3.0-or-later
#import "PVComposer.h"
#import "PVExtras.h"
#import <objc/runtime.h>
#import <objc/message.h>

NSString *const PVComposerGlassKey = @"pvx.glass.composer";
static char sessionKey, heldKey;
@class PVComposerSession;
static NSHashTable<PVComposerSession *> *sessions;
static __weak UIView *answered;
void PVComposerQuote(UIView *quote) { answered = quote; }

static BOOL neutral(UIColor *color, UIView *view) {
    CGFloat red,green,blue,alpha;
    return color && [[color resolvedColorWithTraitCollection:view.traitCollection] getRed:&red green:&green blue:&blue alpha:&alpha] &&
        alpha > .4 && MAX(red,MAX(green,blue)) - MIN(red,MIN(green,blue)) < .08;
}
// While the glass is up, Zalo's repaint of a cleared wrapper is refused. The
// color it asked for is kept, to be handed back when the glass comes down.
UIColor *PVComposerFilterColor(UIView *view, UIColor *color) {
    if (!objc_getAssociatedObject(view,&heldKey) || !neutral(color,view)) return color;
    objc_setAssociatedObject(view,&heldKey,color,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return UIColor.clearColor;
}

static BOOL component(UIView *view) {
    return [NSStringFromClass(view.class) containsString:@"KBChatInput"];
}
BOOL PVComposerOwnsSurface(UIView *view) {
    for (int i=0; view && i<9; i++,view=view.superview) {
        if (component(view)) return YES;
        if ([view isKindOfClass:UITableViewCell.class] || [view isKindOfClass:UICollectionViewCell.class]) break;
    }
    return NO;
}
static BOOL visible(UIView *v) {
    return v.window && !v.hidden && v.alpha > .01;
}
// Only search a visible chat's controls. Never walk message cells, text
// storage, the system keyboard, or another window.
static UIView *findField(UIView *v, int depth, BOOL inside, int *budget) {
    if (!v || depth < 0 || --*budget < 0 || !visible(v)) return nil;
    if (inside && [NSStringFromClass(v.class) containsString:@"HPGrowingTextView"] &&
        v.bounds.size.width >= 42 && v.bounds.size.height >= 28 &&
        CGRectIntersectsRect([v convertRect:v.bounds toView:v.window],v.window.bounds)) return v;
    if ([v isKindOfClass:UIScrollView.class] || [v isKindOfClass:UIControl.class] ||
        [v isKindOfClass:UINavigationBar.class] || [v isKindOfClass:UIVisualEffectView.class]) return nil;
    inside = inside || component(v);
    for (UIView *child in v.subviews.reverseObjectEnumerator) {
        UIView *field = findField(child,depth-1,inside,budget);
        if (field) return field;
        if (*budget <= 0) break;
    }
    return nil;
}
static UIView *fieldFor(UIViewController *chat) {
    UIView *body = chat.viewIfLoaded;
    if (!body.window) return nil;
    UINavigationController *nav = chat.navigationController;
    if (nav && nav.topViewController != chat) return nil;
    int budget = 96;
    UIView *field = findField(body,8,NO,&budget);
    if (!field && nav.viewIfLoaded.window == body.window) {
        budget = 112;
        field = findField(nav.viewIfLoaded,9,NO,&budget);
    }
    return field;
}

@interface PVComposerSession : NSObject
@property(nonatomic,weak) UIViewController *chat;
@end

@implementation PVComposerSession {
    __weak UIView *_field;
    UIVisualEffectView *_pane;
    NSHashTable<UIView *> *_cleared;
    NSHashTable<UIView *> *_opaque;
    BOOL _pending, _stopped, _clipped, _ls;
    NSUInteger _ticket;
}
- (void)restore {
    for (UIView *v in _cleared.allObjects) {
        UIColor *color = objc_getAssociatedObject(v,&heldKey);
        objc_setAssociatedObject(v,&heldKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (color && [v.backgroundColor isEqual:UIColor.clearColor]) {
            v.backgroundColor = color;
            if ([_opaque containsObject:v]) v.opaque = YES;
        }
    }
    [_cleared removeAllObjects];
    [_opaque removeAllObjects];
    [_pane removeFromSuperview];
    _pane = nil;
    if (!_clipped) _field.clipsToBounds = NO;
    _field = nil;
}
// The glass follows the editor as the message grows, in the same animation.
- (void)follow:(UIView *)field {
    UIView *host = field.superview;
    if (_stopped || field != _field || !_pane || !host || _pane.superview != host) return;
    CGRect rect = [field convertRect:field.bounds toView:host];
    if (CGRectIsEmpty(rect) || CGRectEqualToRect(_pane.frame,rect)) return;
    _pane.frame = rect;
    _pane.layer.cornerRadius = MIN(_ls ? 22 : 20, CGRectGetHeight(rect)*.5);
}
- (void)stop {
    _stopped = YES;
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [self restore];
}
- (void)dealloc { [self stop]; }
- (void)clearNeutral:(UIView *)view {
    UIColor *color = view.backgroundColor;
    if (neutral(color,view)) {
        objc_setAssociatedObject(view,&heldKey,color,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [_cleared addObject:view];
        if (view.opaque) [_opaque addObject:view];
        view.backgroundColor = UIColor.clearColor;
        view.opaque = NO;
    }
}
- (void)clearEditor:(UIView *)view depth:(int)depth {
    NSString *name = NSStringFromClass(view.class);
    if (view == _field || [name hasSuffix:@"MyTextView"] || [name hasSuffix:@"HPTextViewInternal"])
        [self clearNeutral:view];
    if (depth <= 0 || [view isKindOfClass:UITextView.class] || [view isKindOfClass:UIControl.class]) return;
    for (UIView *child in view.subviews) [self clearEditor:child depth:depth-1];
}
- (void)update {
    if (_stopped) return;
    UIViewController *chat = self.chat;
    UIView *field = fieldFor(chat);
    // Leaving or half swiped back: the navigation stack has already moved on,
    // so the search refuses, while the bar is still being drawn.
    if (!field && _field.window && !_field.hidden &&
        (chat.transitionCoordinator || chat.navigationController.topViewController != chat)) field = _field;
    UIView *host = field.superview;
    Class glass = NSClassFromString(@"UIGlassEffect");
    // System glass only (iOS 26+); older iOS keeps Zalo's own composer.
    if (!host || ![NSUserDefaults.standardUserDefaults boolForKey:PVComposerGlassKey] ||
        ![glass respondsToSelector:@selector(effectWithStyle:)] || [host isKindOfClass:UIStackView.class] ||
        PVXPlainLook(host,YES)) {
        [self restore]; return;
    }
    if (_field != field || _pane.superview != host || _ls != PVXLiquidLS()) [self restore];
    if (!_pane) {
        UIVisualEffect *effect = ((id(*)(id,SEL,NSInteger))objc_msgSend)(glass,@selector(effectWithStyle:),1);
        if (![effect isKindOfClass:UIVisualEffect.class]) { [self restore]; return; }
        // LS's field is a plain dark shade, so that words stay clear on a bright picture.
        _ls = PVXLiquidLS();
        _pane = [[UIVisualEffectView alloc] initWithEffect:_ls ? nil : effect];
        if (_ls) _pane.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
            return t.userInterfaceStyle == UIUserInterfaceStyleDark ? [UIColor colorWithWhite:0 alpha:.24] : [UIColor colorWithWhite:1 alpha:.42];
        }];
        _pane.userInteractionEnabled = NO;
        _pane.accessibilityElementsHidden = YES;
        _pane.clipsToBounds = YES;
        _pane.layer.cornerCurve = kCACornerCurveContinuous;
        _pane.accessibilityIdentifier = @"PVComposerBackground";
        _field = field;
        _clipped = field.clipsToBounds;
        _cleared = NSHashTable.weakObjectsHashTable;
        _opaque = NSHashTable.weakObjectsHashTable;
    }
    // A sibling, never a child of the growing editor. Keep its native
    // subview indices, text, selection, gestures and responder untouched.
    NSArray *views = host.subviews;
    NSUInteger pos = [views indexOfObjectIdenticalTo:field];
    if (pos == NSNotFound) { [self restore]; return; }
    if (pos == 0 || views[pos-1] != _pane) [host insertSubview:_pane belowSubview:field];
    if (_pane.superview != host || !_pane.window) { [self restore]; return; }
    CGRect rect = [field convertRect:field.bounds toView:host];
    if (!CGRectEqualToRect(_pane.frame,rect)) _pane.frame = rect;
    CGFloat radius = MIN(_ls ? 22 : 20, CGRectGetHeight(rect)*.5);
    if (_pane.layer.cornerRadius != radius) _pane.layer.cornerRadius = radius;
    PVXLSEdge(_pane);
    if (_pane.hidden) _pane.hidden = NO;
    field.clipsToBounds = YES;   // long messages stay inside the frame
    field.layer.cornerRadius = MIN(radius,16);
    [self clearEditor:field depth:4];
    // Two solid fills were still hiding the whole backdrop after the lens
    // was attached. Touch only those two wrappers, never keyboard contents.
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    if ([d boolForKey:@"pvx.appwall"] || [d boolForKey:@"pvx.wall"]) {
        UIView *v = host;
        for (int i=0; v && i<6; ++i,v=v.superview) {
            NSString *name = NSStringFromClass(v.class);
            if ([name hasSuffix:@"KBToolbarView"] || [name hasSuffix:@"KBChatInputComponentView"])
                [self clearNeutral:v];
            if (component(v)) break;
        }
    }
}
- (BOOL)overlaps:(UIView *)button {
    UIView *field = _field ?: fieldFor(self.chat);
    if (!field || !button.window || field.window != button.window) return NO;
    CGRect r = [field convertRect:field.bounds toView:button.superview];
    return CGRectIntersectsRect(CGRectInset(r,-6,-6),button.frame);
}
- (CGFloat)topFor:(UIView *)button {
    UIView *field = _field ?: fieldFor(self.chat), *bar = field;
    UIView *space = button.superview;
    if (!field || !space.window || field.window != space.window) return CGFLOAT_MAX;
    for (UIView *v = field; v; v = v.superview) {
        NSString *name = NSStringFromClass(v.class);
        if ([name hasSuffix:@"KBToolbarView"] || [name hasSuffix:@"KBChatbarView"]) bar = v;
        if ([name hasSuffix:@"KBChatbarView"]) break;
    }
    CGFloat top = CGRectGetMinY([bar convertRect:bar.bounds toView:space]);
    UIView *quote = answered;
    if (quote.window == space.window && !quote.hidden && quote.alpha > .05 && quote.bounds.size.height > 10) {
        CGRect r = [quote convertRect:quote.bounds toView:space];
        if (CGRectGetMaxY(r) > top-12 && CGRectGetMinY(r) < top) top = CGRectGetMinY(r);
    }
    return top;
}
- (void)schedule {
    if (_stopped || _pending) return;
    _pending = YES;
    __weak typeof(self) weak = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        PVComposerSession *s = weak;
        if (!s || s->_stopped) return;
        s->_pending = NO;
        [UIView performWithoutAnimation:^{ [s update]; }];
    });
}
- (void)changed:(NSNotification *)note {
    [self schedule];
    // One trailing pass after replacement / keyboard animation, never a timer loop.
    NSUInteger ticket = ++_ticket;
    __weak typeof(self) weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,350*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        PVComposerSession *s = weak;
        if (s && ticket == s->_ticket) [s schedule];
    });
}
- (void)typed:(NSNotification *)note {
    UIView *text = note.object;
    if (_field && [text isKindOfClass:UIView.class] && [text isDescendantOfView:_field]) [self changed:nil];
}
- (void)start {
    if (!sessions) sessions = NSHashTable.weakObjectsHashTable;
    [sessions addObject:self];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(typed:) name:UITextViewTextDidChangeNotification object:nil];
    for (NSString *name in @[UIKeyboardDidChangeFrameNotification,UIKeyboardDidHideNotification,
          UIApplicationDidBecomeActiveNotification,UIAccessibilityReduceTransparencyStatusDidChangeNotification])
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed:) name:name object:nil];
    [self changed:nil];
}
@end

void PVComposerFieldResized(UIView *field) {
    for (PVComposerSession *s in sessions.allObjects) [s follow:field];
}
void PVComposerShow(UIViewController *chat) {
    PVComposerSession *s = objc_getAssociatedObject(chat,&sessionKey);
    if (s) { [s schedule]; return; }
    s = [PVComposerSession new];
    s.chat = chat;
    objc_setAssociatedObject(chat,&sessionKey,s,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [s start];
}
// Before the first frame of the push, not after it has finished.
void PVComposerPrepare(UIViewController *chat) {
    PVComposerShow(chat);
    PVComposerSession *s = objc_getAssociatedObject(chat,&sessionKey);
    [UIView performWithoutAnimation:^{ [s update]; }];
}
void PVComposerLayout(UIViewController *chat) {
    [(PVComposerSession *)objc_getAssociatedObject(chat,&sessionKey) schedule];
}
void PVComposerHide(UIViewController *chat) {
    [(PVComposerSession *)objc_getAssociatedObject(chat,&sessionKey) stop];
    objc_setAssociatedObject(chat,&sessionKey,nil,OBJC_ASSOCIATION_ASSIGN);
}
CGFloat PVComposerTop(UIView *button) {
    for (UIResponder *r=button.nextResponder; r; r=r.nextResponder) {
        if (![r isKindOfClass:UIViewController.class]) continue;
        UIViewController *vc = (id)r;
        if ([vc isKindOfClass:UINavigationController.class]) vc = ((UINavigationController *)vc).topViewController;
        PVComposerSession *s = objc_getAssociatedObject(vc,&sessionKey);
        if (s) return [s topFor:button];
    }
    return CGFLOAT_MAX;
}
BOOL PVComposerOverlaps(UIView *button) {
    for (UIResponder *r=button.nextResponder; r; r=r.nextResponder) {
        if (![r isKindOfClass:UIViewController.class]) continue;
        UIViewController *vc = (id)r;
        if ([vc isKindOfClass:UINavigationController.class]) vc = ((UINavigationController *)vc).topViewController;
        PVComposerSession *s = objc_getAssociatedObject(vc,&sessionKey);
        if (s) return [s overlaps:button];
    }
    return NO;
}
