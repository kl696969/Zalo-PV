// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
//
// The faces drawn for Facebook VN, over Zalo's own wherever a reaction is shown: the row under
// a held message, the chip on a bubble, the list of who reacted. Zalo's picture stays
// underneath, unseen, and what is sent is Zalo's own reaction.
#import "PVArt.h"
#import "PVBookUI.h"
#import "PVLog.h"
#import <ImageIO/ImageIO.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSString *const kSet = @"pvx.faces";                            // "1" to "13", "off"; nothing chosen: only the season's
static const int kSets = 13;
static NSString *const kNames[] = { @"Kẹo bóng", @"Mochi", @"Kiểu Facebook", @"Mèo con", @"Thỏ con", @"Gấu con", @"Ngôi sao", @"Ma nhỏ", @"Nhãn dán", @"Đèn neon", @"Kim cương", @"Tết", @"Noel" };
static NSUserDefaults *prefs(void) { return NSUserDefaults.standardUserDefaults; }
static BOOL still(void) { return UIAccessibilityIsReduceMotionEnabled() || NSProcessInfo.processInfo.lowPowerModeEnabled; }
static NSString *chosen(void) {
    NSString *season = PVSeason();
    if (season) return season;
    NSString *set = [prefs() stringForKey:kSet];
    return set.integerValue >= 1 && set.integerValue <= kSets ? set : nil;
}
// Zalo names a reaction by the letters once typed for it. The six in the row under a message have a
// face made of moving parts; the others one picture each, by Zalo's own number for them.
static NSString *faceOf(NSString *icon) {
    static NSDictionary *all; static dispatch_once_t once;
    dispatch_once(&once,^{
        NSMutableDictionary *names = [@{ @"/-heart": @"love", @"/-strong": @"like", @":>": @"haha", @":o": @"wow", @":-((": @"sad", @":-h": @"angry" } mutableCopy];
        NSArray *letters = @[ @":d", @"b-)", @":')", @"", @":))", @":-bye", @"$-)", @":)", @":$", @";p", @"/-showlove", @";-d", @":b", @":-*", @":*", @":3", @":p", @";g", @"8-)", @":;", @";-)", @"x-)", @":v", @";f", @";d",
            @":-l", @":-<", @":|", @":l", @":-r", @";-x", @":handclap", @":-dig", @">-|", @":(", @";o", @"p-(", @":--|", @":((", @"8*", @";!", @":!", @"", @"", @";-s", @":q", @";xx", @";-/", @";?", @"",
            @";-a", @"8*)", @":x", @"--b", @":wipe", @"&-(", @":~", @":-f", @":t", @"|-)", @":-o", @":z", @";-!", @"/-beer", @"/-coffee", @"/-rose", @"/-fade", @"/-bd", @"/-bome", @"/-cake", @"", @"/-break", @"/-shit", @"/-li", @"",
            @"/-weak", @"/-ok", @"/-v", @"/-thanks", @"/-punch", @"/-share", @"_()_", @"/-no", @"/-bad", @"/-loveu", @"/-flag", @":-|", @":+", @";8" ];
        [letters enumerateObjectsUsingBlock:^(NSString *one, NSUInteger i, __unused BOOL *stop) { if (one.length) names[one] = [NSString stringWithFormat:@"%lu",(unsigned long)i + 1]; }];
        all = names;
    });
    return [icon isKindOfClass:NSString.class] ? all[icon.lowercaseString] : nil;
}
static BOOL numbered(NSString *face) { return face.integerValue > 0; }
static NSString *baseOf(NSString *set, NSString *face) { return numbered(face) ? [NSString stringWithFormat:@"z_%@_%@",set,face] : [NSString stringWithFormat:@"%@_%@_base",set,face]; }
static UIImage *art(NSString *name) { return PVArt(name); }
static void logOnce(NSString *line) {
    static NSMutableSet *said;
    if (!said) said = [NSMutableSet set];
    if (said.count > 60 || [said containsObject:line]) return;
    [said addObject:line];
    PVLog(@"%@", line);
}
// A cut stone rocks in place, and the light runs from face to face: sixteen pictures of it, traced
// one by one, in a sheet of four by four. Nil where a face has none and stands still.
static NSArray *turning(NSString *name) {
    static NSCache<NSString *,NSArray *> *kept; static dispatch_once_t once;
    dispatch_once(&once,^{ kept = [NSCache new]; kept.countLimit = 9; });
    NSArray *frames = [kept objectForKey:name];
    if (frames) return frames.count ? frames : nil;
    NSMutableArray *all = [NSMutableArray array];
    NSData *film = PVArtData([@"turn_" stringByAppendingString:name]);
    CGImageSourceRef source = film ? CGImageSourceCreateWithData((__bridge CFDataRef)film,NULL) : NULL;
    CGImageRef sheet = source ? CGImageSourceCreateImageAtIndex(source,0,NULL) : NULL;
    size_t cell = sheet ? CGImageGetWidth(sheet) / 4 : 0;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    // Drawn out one by one: a crop would keep the sheet, and unpack it again on the main thread.
    for (int i = 0; cell > 8 && i < 16; i++) {
        CGContextRef c = CGBitmapContextCreate(NULL,cell,cell,8,0,space,kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
        if (!c) break;
        CGContextDrawImage(c,CGRectMake(-(CGFloat)(i % 4) * cell,-(CGFloat)(3 - i / 4) * cell,4 * cell,4 * cell),sheet);
        CGImageRef one = CGBitmapContextCreateImage(c);
        CGContextRelease(c);
        if (one) [all addObject:CFBridgingRelease(one)];
    }
    CGColorSpaceRelease(space);
    if (sheet) CGImageRelease(sheet);
    if (source) CFRelease(source);
    if (all.count != 16) [all removeAllObjects];
    [kept setObject:all forKey:name];
    return all.count ? all : nil;
}
static BOOL festive(NSString *set) { return set.integerValue == 12 || set.integerValue == 13; }   // each face one picture
static BOOL glittering(NSString *set) { return [set isEqual:@"11"]; }
static NSString *const kGlasses = @"11_haha_top";                      // of the laughing stone, a picture of their own

#pragma mark - One face

@interface PVFaceLayer : CALayer
@property(nonatomic,strong) CALayer *base, *part, *top, *shine;
@property(nonatomic,strong) NSArray<CALayer *> *sparks;
@end
@implementation PVFaceLayer
@end

// Seven faces that never rest, at the full rate of the screen and over a film, held up stories.
static void slowly(CAAnimation *a) { if (@available(iOS 15.0, *)) a.preferredFrameRateRange = CAFrameRateRangeMake(15,30,30); }
static CAKeyframeAnimation *move(NSString *path, NSArray<NSNumber *> *values, double seconds) {
    CAKeyframeAnimation *a = [CAKeyframeAnimation animationWithKeyPath:path];
    a.values = values; a.duration = seconds; a.repeatCount = HUGE_VALF; a.removedOnCompletion = NO;
    a.calculationMode = kCAAnimationCubic;
    slowly(a);
    return a;
}
static void enliven(PVFaceLayer *f, NSString *name, CGFloat side) {
    if (still()) return;
    CALayer *b = f.base, *p = f.part;
    if ([name isEqual:@"like"]) {
        [p addAnimation:move(@"transform.rotation.z",@[@0,@-.30,@.10,@-.05,@0,@0],1.7) forKey:@"a"];
        [p addAnimation:move(@"transform.scale",@[@1,@1.12,@1.02,@1,@1,@1],1.7) forKey:@"b"];
    } else if ([name isEqual:@"love"]) [p addAnimation:move(@"transform.scale",@[@1,@1.2,@.96,@1.12,@1,@1],1.25) forKey:@"a"];
    else if ([name isEqual:@"care"]) {
        [f addAnimation:move(@"transform.rotation.z",@[@-.09,@.09,@-.09],2.2) forKey:@"a"];
        [p addAnimation:move(@"transform.scale",@[@1,@1.09,@1,@1.09,@1],2.2) forKey:@"b"];
    } else if ([name isEqual:@"haha"]) {
        [f addAnimation:move(@"transform.rotation.z",@[@0,@-.12,@.10,@-.08,@.06,@0,@0],1.5) forKey:@"a"];
        [p addAnimation:move(@"transform.scale.y",@[@1,@1.13,@.95,@1.1,@1,@1],1.5) forKey:@"b"];
    } else if ([name isEqual:@"wow"]) {
        [p addAnimation:move(@"transform.scale",@[@.9,@1.1,@1.06,@.9],1.9) forKey:@"a"];
        [f addAnimation:move(@"transform.translation.y",@[@0,@(-side * .05),@0],1.9) forKey:@"b"];
    } else if ([name isEqual:@"sad"]) {
        [b addAnimation:move(@"transform.rotation.z",@[@-.06,@.06,@-.06],2.8) forKey:@"a"];
        [p addAnimation:move(@"transform.translation.y",@[@(-side * .06),@(side * .08),@(side * .16)],1.8) forKey:@"b"];
        [p addAnimation:move(@"opacity",@[@0,@1,@1,@0],1.8) forKey:@"c"];
    } else if ([name isEqual:@"angry"]) {
        [f addAnimation:move(@"transform.translation.x",@[@0,@(-side * .03),@(side * .03),@(-side * .03),@(side * .02),@0,@0,@0],1.1) forKey:@"a"];
        [p addAnimation:move(@"transform.translation.y",@[@0,@(side * .025),@0,@0],1.1) forKey:@"b"];
    }
}

// A picture that cannot be taken apart moves as a whole, and petals or snow come down over it.
static void sway(PVFaceLayer *f, NSString *name, CGFloat side, NSString *set) {
    if (still()) return;
    if ([name isEqual:@"love"]) [f addAnimation:move(@"transform.scale",@[@1,@1.10,@.98,@1.07,@1,@1],1.4) forKey:@"a"];
    else if ([name isEqual:@"like"]) [f addAnimation:move(@"transform.rotation.z",@[@0,@-.16,@.07,@-.04,@0,@0],1.9) forKey:@"a"];
    else if ([name isEqual:@"haha"]) [f addAnimation:move(@"transform.rotation.z",@[@0,@-.12,@.10,@-.08,@.06,@0,@0],1.5) forKey:@"a"];
    else if ([name isEqual:@"care"]) [f addAnimation:move(@"transform.rotation.z",@[@-.08,@.08,@-.08],2.2) forKey:@"a"];
    else if ([name isEqual:@"wow"]) { [f addAnimation:move(@"transform.scale",@[@.95,@1.07,@1.04,@.95],1.9) forKey:@"a"]; [f addAnimation:move(@"transform.translation.y",@[@0,@(-side * .05),@0],1.9) forKey:@"b"]; }
    else if ([name isEqual:@"sad"]) [f addAnimation:move(@"transform.rotation.z",@[@-.05,@.05,@-.05],2.8) forKey:@"a"];
    else [f addAnimation:move(@"transform.translation.x",@[@0,@(-side * .03),@(side * .03),@(-side * .03),@(side * .02),@0,@0,@0],1.1) forKey:@"a"];
    UIImage *flake = art([set stringByAppendingString:@"_prop"]);
    if (flake) for (int i = 0; i < 2; i++) {
        CALayer *one = [CALayer layer];
        CGFloat wide = side * (i ? .17 : .22);
        one.contents = (id)flake.CGImage; one.minificationFilter = kCAFilterTrilinear; one.opacity = 0;
        one.bounds = CGRectMake(0,0,wide,wide); one.position = CGPointMake(side * (i ? .74 : .28),0);
        double beat = 2.4 + .7 * i;
        CAKeyframeAnimation *fall = move(@"position.y",@[@0,@(side * .95)],beat), *see = move(@"opacity",@[@0,@1,@1,@0],beat), *turn = move(@"transform.rotation.z",@[@0,@(i ? 2.4 : -2.4)],beat);
        for (CAKeyframeAnimation *a in @[fall,see,turn]) { a.calculationMode = kCAAnimationLinear; a.timeOffset = 1.1 * i; }
        [one addAnimation:fall forKey:@"a"]; [one addAnimation:see forKey:@"b"]; [one addAnimation:turn forKey:@"c"];
        [f addSublayer:one];
    }
}
static char moodOf(NSInteger n) {
    static const char mood[] = "-hrhhhrpbbhrrpppbrrrrrhbsrrdrssbrrsdrddspssssssssrpprrddsrrpdrdsrrrrspbppbsrrbrbpbbbbrrdss";     // by number, from 1
    return n > 0 && n < (NSInteger)sizeof mood - 1 ? mood[n] : 'b';
}
// The other pictures move as a whole, each after its mood.
static void stir(PVFaceLayer *f, NSInteger n, CGFloat side) {
    if (still()) return;
    char m = moodOf(n);
    if (m == 'h') [f addAnimation:move(@"transform.rotation.z",@[@0,@-.12,@.10,@-.08,@.06,@0,@0],1.6) forKey:@"a"];             // laughs
    else if (m == 'p') [f addAnimation:move(@"transform.scale",@[@1,@1.12,@.97,@1.07,@1,@1],1.5) forKey:@"a"];                  // beats
    else if (m == 's') [f addAnimation:move(@"transform.translation.x",@[@0,@(-side * .03),@(side * .03),@(-side * .03),@(side * .02),@0,@0,@0],1.2) forKey:@"a"];      // shakes
    else if (m == 'd') [f addAnimation:move(@"transform.translation.y",@[@0,@(side * .035),@0],2.6) forKey:@"a"];                // sinks
    else if (m == 'r') [f addAnimation:move(@"transform.rotation.z",@[@-.07,@.07,@-.07],2.4) forKey:@"a"];                      // sways
    else [f addAnimation:move(@"transform.translation.y",@[@0,@(-side * .05),@0,@(-side * .03),@0,@0],1.8) forKey:@"a"];        // hops
}
// The laughing stone wears dark glasses. It throws them up on its forehead, laughs with its eyes shut,
// and lets them drop on its nose again.
static void flick(PVFaceLayer *f, CGFloat side) {
    if (still()) return;
    double turn = 3.4;
    NSArray *when = @[@0,@.34,@.42,@.48,@.80,@.88,@.92,@.96,@1];
    CAMediaTimingFunction *ease = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut], *fall = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn], *rise = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    CAKeyframeAnimation *up = move(@"transform.translation.y",@[@0,@0,@(-side * .255),@(-side * .205),@(-side * .205),@0,@(-side * .03),@0,@0],turn);
    CAKeyframeAnimation *tilt = move(@"transform.rotation.z",@[@0,@0,@-.20,@-.07,@-.07,@.03,@-.02,@0,@0],turn);
    for (CAKeyframeAnimation *a in @[up,tilt]) { a.calculationMode = kCAAnimationLinear; a.keyTimes = when; a.timingFunctions = @[ease,rise,ease,ease,fall,rise,fall,ease]; }
    [f.top addAnimation:up forKey:@"a"]; [f.top addAnimation:tilt forKey:@"b"];
    // It shakes with laughter only while they are up.
    CAKeyframeAnimation *shake = move(@"transform.rotation.z",@[@0,@0,@.05,@-.09,@.08,@-.08,@.07,@-.04,@0,@0],turn), *mouth = move(@"transform.scale.y",@[@1,@1,@1.06,@1.15,@.97,@1.15,@.97,@1.1,@1,@1],turn);
    for (CAKeyframeAnimation *a in @[shake,mouth]) a.keyTimes = @[@0,@.34,@.42,@.50,@.57,@.64,@.71,@.78,@.88,@1];
    [f addAnimation:shake forKey:@"a"]; [f.part addAnimation:mouth forKey:@"b"];
}

// Stars that catch the light one after another, and a band of it going over the stone.
static const CGFloat kSparks[4][3] = {{.24,.24,.34},{.76,.36,.24},{.44,.70,.20},{.66,.58,.17}};      // where, and how large
static void glitter(PVFaceLayer *f, CGFloat side) {
    if (still()) return;
    if (!f.sparks) {
        UIImage *star = PVArt(@"spark");
        CALayer *shine = [CALayer layer], *outline = [CALayer layer];
        outline.contents = f.base.contents; outline.contentsGravity = kCAGravityResizeAspect;
        shine.mask = outline;
        CAGradientLayer *band = [CAGradientLayer layer];
        band.colors = @[(id)[UIColor colorWithWhite:1 alpha:0].CGColor,(id)[UIColor colorWithWhite:1 alpha:.72].CGColor,(id)[UIColor colorWithWhite:1 alpha:0].CGColor];
        band.startPoint = CGPointMake(0,.5); band.endPoint = CGPointMake(1,.5);
        [shine addSublayer:band];
        [f insertSublayer:shine above:f.base];
        f.shine = shine;
        NSMutableArray *all = [NSMutableArray array];
        for (int i = 0; i < 4; i++) {
            CALayer *one = [CALayer layer];
            one.contents = (id)star.CGImage; one.contentsGravity = kCAGravityResizeAspect; one.minificationFilter = kCAFilterTrilinear; one.opacity = 0;
            [f addSublayer:one];
            [all addObject:one];
        }
        f.sparks = all;
    }
    CGRect box = CGRectMake(0,0,side,side);
    CGPoint middle = CGPointMake(side / 2,side / 2);
    f.shine.bounds = f.shine.mask.bounds = box; f.shine.position = f.shine.mask.position = middle;
    CALayer *band = f.shine.sublayers.firstObject;
    band.bounds = CGRectMake(0,0,side * .34,side * 1.7);
    band.position = CGPointMake(-side * .6,side / 2);
    band.transform = CATransform3DMakeRotation(.42,0,0,1);
    CAKeyframeAnimation *sweep = move(@"position.x",@[@(-side * .6),@(side * 1.6),@(side * 1.6)],3.1);
    sweep.keyTimes = @[@0,@.30,@1]; sweep.calculationMode = kCAAnimationLinear;
    [band addAnimation:sweep forKey:@"s"];
    for (int i = 0; i < (int)f.sparks.count; i++) {
        CALayer *one = f.sparks[i];
        CGFloat wide = side * kSparks[i][2];
        one.bounds = CGRectMake(0,0,wide,wide);
        one.position = CGPointMake(side * kSparks[i][0],side * kSparks[i][1]);
        double beat = 1.5 + .37 * i;
        NSArray *times = @[@0,@.16,@.34,@1];
        CAKeyframeAnimation *see = move(@"opacity",@[@0,@1,@0,@0],beat), *size = move(@"transform.scale",@[@.2,@1.15,@.2,@.2],beat), *turn = move(@"transform.rotation.z",@[@0,@.5,@1.0,@1.0],beat);
        for (CAKeyframeAnimation *a in @[see,size,turn]) { a.keyTimes = times; a.calculationMode = kCAAnimationLinear; a.timeOffset = beat * .31 * i; }
        [one addAnimation:see forKey:@"a"]; [one addAnimation:size forKey:@"b"]; [one addAnimation:turn forKey:@"c"];
    }
}
static void rock(CALayer *layer, NSString *name) {
    NSArray *frames = still() ? nil : turning(name);
    if (!frames) return;
    CAKeyframeAnimation *film = [CAKeyframeAnimation animationWithKeyPath:@"contents"];
    film.values = [frames arrayByAddingObject:frames.firstObject];
    film.calculationMode = kCAAnimationLinear;                         // one melts into the next
    film.duration = 2.4; film.repeatCount = HUGE_VALF; film.removedOnCompletion = NO;
    slowly(film);
    [layer addAnimation:film forKey:@"turn"];
}


static char mineKey, maskKey;
static NSHashTable<UIView *> *seen;                                    // every view that shows a reaction, to dress again when the set changes
static void blank(CALayer *layer) {
    if (objc_getAssociatedObject(layer,&maskKey)) return;
    CALayer *empty = [CALayer layer];
    objc_setAssociatedObject(layer,&maskKey,@[layer.mask ?: (id)NSNull.null,empty],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    layer.mask = empty;
}
static void unblank(CALayer *layer) {
    NSArray *was = objc_getAssociatedObject(layer,&maskKey);
    if (!was) return;
    if (layer.mask == was[1]) layer.mask = was[0] == NSNull.null ? nil : was[0];
    objc_setAssociatedObject(layer,&maskKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static void undress(CALayer *host) {
    PVFaceLayer *mine = objc_getAssociatedObject(host,&mineKey);
    if (!mine) return;
    [mine removeFromSuperlayer];
    objc_setAssociatedObject(host,&mineKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    for (CALayer *sub in host.sublayers.copy) unblank(sub);
}
static CALayer *plate(UIImage *image, PVFaceLayer *mine) {
    CALayer *l = [CALayer layer];
    l.contents = (id)image.CGImage; l.contentsGravity = kCAGravityResizeAspect; l.minificationFilter = kCAFilterTrilinear;
    [mine addSublayer:l];
    return l;
}
static BOOL dress(CALayer *host, NSString *set, NSString *face) {
    CGSize size = host.bounds.size;
    CGFloat side = MIN(size.width,size.height) * 1.1;                  // the drawing leaves room round the disc
    if (side < 6) return NO;
    BOOL lively = side >= 25;                                          // the chip on a bubble holds still
    NSString *name = [NSString stringWithFormat:@"%@_%@",set,face], *kind = lively ? name : [name stringByAppendingString:@"_still"];
    PVFaceLayer *mine = objc_getAssociatedObject(host,&mineKey);
    if (mine && ![mine.name isEqual:kind]) { undress(host); mine = nil; }
    if (!mine) {
        UIImage *base = art(baseOf(set,face)), *part = numbered(face) ? nil : art([name stringByAppendingString:@"_part"]);
        if (!base || (!part && !numbered(face) && !festive(set))) return NO;
        mine = [PVFaceLayer layer];
        mine.name = kind; mine.zPosition = 1000;
        mine.base = plate(base,mine); mine.part = plate(part,mine);
        if ([name isEqual:@"11_haha"] && art(kGlasses)) mine.top = plate(art(kGlasses),mine);
        objc_setAssociatedObject(host,&mineKey,mine,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!lively) ;
        else if ([name isEqual:@"11_love"] || [name isEqual:@"11_like"]) {          // a stone all of one piece
            if (!still()) [mine addAnimation:move(@"transform.scale",@[@1,@1.09,@1,@1.06,@1,@1],1.5) forKey:@"a"];
        }
        else if (numbered(face)) stir(mine,face.integerValue,side);
        else if (festive(set)) sway(mine,face,side,set);
        else if (mine.top) flick(mine,side);
        else enliven(mine,face,side);
        if (lively && glittering(set) && !numbered(face)) { rock(mine.base,name); if (mine.top) rock(mine.top,kGlasses); }
    }
    if (mine.superlayer != host) [host addSublayer:mine];
    CGRect box = CGRectMake(0,0,side,side);
    CGPoint middle = CGPointMake(CGRectGetMidX(host.bounds),CGRectGetMidY(host.bounds));
    if (!CGRectEqualToRect(mine.bounds,box) || !CGPointEqualToPoint(mine.position,middle)) {
        mine.bounds = box; mine.position = middle;
        for (CALayer *l in @[mine.base,mine.part]) { l.bounds = box; l.position = CGPointMake(side / 2,side / 2); }
        mine.top.bounds = box; mine.top.position = CGPointMake(side / 2,side / 2);
        if (lively && glittering(set)) glitter(mine,side);
    }
    for (CALayer *sub in host.sublayers.copy) if (sub != mine) blank(sub);
    return YES;
}
// The view keeps the letters itself, also when Zalo's own Swift changes them past the hooks.
static NSString *iconOf(UIView *view) {
    SEL sel = NSSelectorFromString(@"rIcon");
    return [view respondsToSelector:sel] ? ((id (*)(id,SEL))objc_msgSend)(view,sel) : nil;
}
void PVFacesFit(UIView *view) {
    NSString *set = nil, *face = faceOf(iconOf(view));
    if (!NSThread.isMainThread) return;
    if (face) set = chosen();
    if (!set && !objc_getAssociatedObject(view.layer,&mineKey)) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!set || !dress(view.layer,set,face)) undress(view.layer);
    [CATransaction commit];
    if (set && objc_getAssociatedObject(view.layer,&mineKey)) logOnce([NSString stringWithFormat:@"faces: %@_%@ in %@ %.0fpt",set,face,NSStringFromClass(view.superview.class),view.bounds.size.width]);
}
void PVFacesDress(UIView *view) {
    if (NSThread.isMainThread) {
        if (!seen) seen = NSHashTable.weakObjectsHashTable;
        [seen addObject:view];
    }
    PVFacesFit(view);
}
void PVFacesChanged(void) { for (UIView *view in seen.allObjects) PVFacesFit(view); }

static void drawFace(NSString *set, NSString *face, CGRect box) {
    [[art(baseOf(set,face)) imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal] drawInRect:box];
    if (!numbered(face)) [[art([NSString stringWithFormat:@"%@_%@_part",set,face]) imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal] drawInRect:box];
    if (glittering(set) && [face isEqual:@"haha"]) [art(kGlasses) drawInRect:box];
}
// For the pictures Zalo asks for one by one: those that fly up when somebody reacts, and stories.
UIImage *PVFacesImage(NSString *icon, UIImage *theirs) {
    NSString *face = faceOf(icon), *set = face ? chosen() : nil;
    if (!set) return theirs;
    static NSCache<NSString *,UIImage *> *kept; static dispatch_once_t once;
    dispatch_once(&once,^{ kept = [NSCache new]; kept.countLimit = 24; });
    CGSize size = theirs ? theirs.size : CGSizeMake(40,40);
    if (size.width < 4 || size.height < 4 || size.width > 400 || size.height > 400) return theirs;
    NSString *key = [NSString stringWithFormat:@"%@_%@_%.1f_%.1f",set,face,size.width,size.height];
    UIImage *image = [kept objectForKey:key];
    if (image) return image;
    if (!art(baseOf(set,face))) return theirs;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = MAX(3,theirs.scale); format.opaque = NO;
    CGFloat side = MIN(size.width,size.height) * 1.08;
    image = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        drawFace(set,face,CGRectMake((size.width - side) / 2,(size.height - side) / 2,side,side));
    }];
    if (image) [kept setObject:image forKey:key];
    return image ?: theirs;
}

#pragma mark - Siêu cảm xúc

// Ported from Facebook VN: a reaction given in a chat breaks into a crowd that flies over the whole
// screen. Only this phone draws it; what is sent stays Zalo's one reaction.
static NSString *const kNoSuper = @"pvx.super.off";
typedef enum { Love, Like, Haha, Wow, Sad, Angry, Care } Way;
static BOOL super_(void) { return ![prefs() boolForKey:kNoSuper]; }
static Way wayOf(NSString *face) {
    if (numbered(face)) {                                              // after their mood, as they move in the row
        switch (moodOf(face.integerValue)) { case 'h': return Haha; case 'p': return Love; case 's': return Angry; case 'd': return Sad; case 'r': return Care; default: return Like; }
    }
    NSUInteger i = [@[@"love",@"like",@"haha",@"wow",@"sad",@"angry"] indexOfObject:face ?: @""];
    return i == NSNotFound ? Love : (Way)i;
}
static UIImage *drawn(NSString *key, void (^draw)(void)) {
    static NSCache<NSString *,UIImage *> *kept; static dispatch_once_t once;
    dispatch_once(&once,^{ kept = [NSCache new]; kept.countLimit = 20; });
    UIImage *image = [kept objectForKey:key];
    if (image) return image;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = 3; format.opaque = NO;
    image = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(88,88) format:format] imageWithActions:^(__unused UIGraphicsImageRendererContext *context) { draw(); }];
    if (image) [kept setObject:image forKey:key];
    return image;
}
static UIImage *sign(NSString *letter) {
    return drawn([@"sign " stringByAppendingString:letter],^{
        NSDictionary *how = @{NSFontAttributeName:[UIFont systemFontOfSize:68]};
        CGSize wide = [letter sizeWithAttributes:how];
        [letter drawAtPoint:CGPointMake(44 - wide.width / 2,44 - wide.height / 2) withAttributes:how];
    });
}
// A face of the set, or one of its pictures by name.
static UIImage *flyer(NSString *set, NSString *what) {
    BOOL picture = [what containsString:@"_"];
    if (!art(picture ? what : baseOf(set,what))) return nil;
    return drawn([NSString stringWithFormat:@"%@ %@",set,what],^{
        if (!picture) drawFace(set,what,CGRectMake(0,0,88,88));
        else [art(what) drawInRect:CGRectMake(0,[what isEqual:kGlasses] ? 8 : 0,88,88)];
    });
}
// Zalo's own picture, where no set is chosen or the reaction is one the sets do not know.
static UIImage *theirs(NSString *icon) {
    Class cls = NSClassFromString(@"ESDataManager");
    SEL one = NSSelectorFromString(@"sharedESDataManager"), get = NSSelectorFromString(@"getImageFromEmoticonEmojiString:withSize:shouldCache:");
    id manager = [cls respondsToSelector:one] ? ((id (*)(id,SEL))objc_msgSend)(cls,one) : nil;
    if (![manager respondsToSelector:get]) return nil;
    UIImage *image = ((id (*)(id,SEL,id,CGSize,BOOL))objc_msgSend)(manager,get,icon,CGSizeMake(88,88),NO);
    return [image isKindOfClass:UIImage.class] && image.CGImage ? image : nil;
}
static double between(double low, double high) { return low + (high - low) * arc4random_uniform(10001) / 10000.; }
static int flying;
static UIView *skyOver(UIWindow *window) {
    UIView *sky = [[UIView alloc] initWithFrame:window.bounds];
    sky.userInteractionEnabled = NO; sky.isAccessibilityElement = NO; sky.accessibilityElementsHidden = YES;
    sky.layer.zPosition = 9000;                                        // the menu that is just closing stays below
    [window addSubview:sky];
    return sky;
}
static void clearAfter(UIView *sky, double seconds) {
    flying++;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)((seconds + .1) * NSEC_PER_SEC)),dispatch_get_main_queue(),^{ flying--; [sky removeFromSuperview]; });
}
static CALayer *flyingOne(UIView *sky, UIImage *picture, UIImage *star, CGFloat side, int i) {
    CALayer *one = [CALayer layer];
    one.contents = (id)picture.CGImage; one.contentsGravity = kCAGravityResizeAspect; one.minificationFilter = kCAFilterTrilinear;
    one.bounds = CGRectMake(0,0,side,side); one.opacity = 0;
    [sky.layer addSublayer:one];
    if (star && side > 30) {                                           // it glints on the way
        CALayer *spark = [CALayer layer];
        CGFloat wide = side * .42;
        spark.contents = (id)star.CGImage; spark.bounds = CGRectMake(0,0,wide,wide); spark.opacity = 0;
        spark.position = CGPointMake(side * (i % 2 ? .28 : .70),side * (i % 3 ? .30 : .55));
        CAKeyframeAnimation *see = move(@"opacity",@[@0,@1,@0,@0],.62 + .11 * (i % 4)), *size = move(@"transform.scale",@[@.2,@1.2,@.2,@.2],.62 + .11 * (i % 4));
        see.timeOffset = size.timeOffset = .13 * (i % 5);
        [spark addAnimation:see forKey:@"a"]; [spark addAnimation:size forKey:@"b"];
        [one addSublayer:spark];
    }
    return one;
}
static CAKeyframeAnimation *keys(NSString *path, NSArray *values, NSArray<NSNumber *> *times) {
    CAKeyframeAnimation *a = [CAKeyframeAnimation animationWithKeyPath:path];
    a.values = values; a.keyTimes = times;
    return a;
}
static NSValue *at(CGFloat x, CGFloat y) { return [NSValue valueWithCGPoint:CGPointMake(x,y)]; }
// The great one: it swells where the face was given, and a crowd of it follows, each face in a way of
// its own. A heart is thrown to every side, a thumb goes up like a fountain, a laugh tumbles about, a
// wonder comes at the eye, tears rain, anger bursts, and an embrace floats up among hearts.
static void greatFace(UIWindow *window, CGPoint from, NSString *set, NSString *face, UIImage *picture, BOOL little) {
    if (!window || !picture || flying > 4 || still()) return;
    Way kind = wayOf(face);
    BOOL own = !numbered(face);                                        // the six: tears, flames and stars go with them
    CGSize screen = window.bounds.size;
    CGFloat wide = screen.width, tall = screen.height;
    UIView *sky = skyOver(window);
    UIImage *star = glittering(set) ? PVArt(@"spark") : nil, *other = nil;
    if (own && kind == Sad) other = sign(@"💧");
    else if (own && kind == Angry) other = sign(@"🔥");
    else if (own && kind == Wow) other = sign(@"✨");
    else if (own && kind == Haha && glittering(set) && art(kGlasses)) other = flyer(set,kGlasses);
    if (festive(set)) other = flyer(set,[set stringByAppendingString:@"_prop"]) ?: other;   // petals, or snow
    CFTimeInterval now = [sky.layer convertTime:CACurrentMediaTime() fromLayer:nil], last = little ? .8 : 1.1;
    CATransform3D deep = CATransform3DIdentity; deep.m34 = -1 / 420.;
    sky.layer.sublayerTransform = deep;
    CGPoint centre = little ? CGPointMake(from.x,from.y - 60) : CGPointMake(wide / 2,MIN(from.y,tall * .52));
    CALayer *first = flyingOne(sky,picture,star,little ? 84 : MIN(210,wide * .46),0);
    CAAnimationGroup *pop = [CAAnimationGroup animation];
    NSMutableArray *acts = [NSMutableArray arrayWithObjects:
        keys(@"position",@[at(from.x,from.y),at(centre.x,centre.y),at(centre.x,centre.y + (kind == Sad ? 40 : 0))],@[@0,@.30,@1]),
        keys(@"transform.scale",@[@.15,@1.12,@.94,@1.04,kind == Sad ? @.8 : kind == Wow ? @2.4 : @1.5],@[@0,@.30,@.45,@.62,@1]),
        keys(@"opacity",@[@0,@1,@1,@0],@[@0,@.10,@.66,@1]),nil];
    if (kind == Angry) [acts addObject:keys(@"transform.rotation.z",@[@0,@0,@-.16,@.16,@-.16,@.16,@-.12,@0],@[@0,@.28,@.36,@.44,@.52,@.60,@.68,@1])];
    if (kind == Haha) [acts addObject:keys(@"transform.rotation.z",@[@0,@-.28,@.26,@-.24,@.20,@0],@[@0,@.30,@.42,@.54,@.66,@1])];
    if (kind == Like) [acts addObject:keys(@"transform.rotation.z",@[@.5,@-.35,@.08,@0,@0],@[@0,@.30,@.45,@.62,@1])];
    pop.animations = acts; pop.duration = little ? .8 : 1.05; pop.beginTime = now;
    [first addAnimation:pop forKey:@"fly"];
    static const int crowd[] = {64,54,52,42,66,58,44};
    int count = little ? 14 : crowd[kind];
    CAMediaTimingFunction *straight = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear], *burst = [CAMediaTimingFunction functionWithControlPoints:.10:.80:.30:1];
    for (int i = 0; i < count; i++) {
        BOOL odd = other && (own && kind == Sad && !festive(set) ? i % 3 != 0 : i % 3 == 1);
        CGFloat side = little ? between(16,42) : i % 13 == 0 ? between(96,136) : i % 4 == 0 ? between(56,86) : between(18,48);
        if (odd) side = MIN(side,52);
        CALayer *one = flyingOne(sky,odd ? other : picture,odd || i % 5 ? nil : star,side,i);
        int hand = i % 2 ? 1 : -1;
        double angle = i * 2.39996 + between(-.25,.25), reach = between(.20,1.25), lean = between(.25,.9) * hand, over = between(.6,1.1) * (i % 3 ? 1 : -1);
        double wait = (CGFloat[]){.26,.62,1.0}[i % 3] + between(0,.24), length = between(2.2,3.6);
        CGFloat sway = between(16,46) * hand;
        UIBezierPath *path = [UIBezierPath bezierPath];
        CAKeyframeAnimation *go = [CAKeyframeAnimation animationWithKeyPath:@"position"], *grow = keys(@"transform.scale",@[@.2,@1.15,@1,@.85],@[@0,@.20,@.36,@1]), *spin = keys(@"transform.rotation.z",@[@0,@(lean),@(-lean * .5),@(lean * .4)],nil), *flip = nil, *show = keys(@"opacity",@[@0,@1,@1,@0],@[@0,@.06,@.70,@1]);
        if (kind == Like) {                                            // up, over, and down past the edge
            CGFloat top = little ? centre.y - between(40,300) : between(-.04,.46) * tall, away = little ? between(-190,190) : between(-.85,.85) * wide, low = little ? from.y + 60 : tall + side;
            [path moveToPoint:centre];
            [path addQuadCurveToPoint:CGPointMake(centre.x + away,low) controlPoint:CGPointMake(centre.x + away * .45,2 * top - (centre.y + low) / 2)];
            wait = (little ? .10 : .22) + i * (little ? .02 : .026); length = little ? between(1.0,1.5) : between(1.7,2.4);
            go.timingFunctions = @[straight];
            spin.values = @[@(-lean * .4),@(lean),@(lean * 2.2)];
            show.values = @[@0,@1,@1,little ? @0 : @.9]; show.keyTimes = @[@0,@.05,little ? @.6 : @.9,@1];
        } else if (kind == Haha) {                                     // thrown, laughing, then let fall
            CGPoint thrown = CGPointMake(centre.x + cos(angle) * reach * wide * .60,centre.y + sin(angle) * reach * tall * .40);
            [path moveToPoint:centre];
            [path addQuadCurveToPoint:thrown controlPoint:CGPointMake((centre.x + thrown.x) / 2,MIN(centre.y,thrown.y) - 60)];
            [path addLineToPoint:CGPointMake(thrown.x + sway * .3,thrown.y + 10)];
            [path addQuadCurveToPoint:CGPointMake(thrown.x + sway * 2,tall + side) controlPoint:CGPointMake(thrown.x + sway,thrown.y - 40)];
            go.keyTimes = @[@0,@.22,@.62,@1];
            go.timingFunctions = @[burst,straight,[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn]];
            spin.values = @[@0,@(lean),@-.34,@.34,@-.34,@.34,@-.30,@.30,@(lean * 3)]; spin.keyTimes = @[@0,@.18,@.24,@.31,@.38,@.45,@.52,@.60,@1];
            show.keyTimes = @[@0,@.06,@.94,@1]; length = between(2.0,2.8);
        } else if (kind == Wow) {                                      // small and far, then large and past the eye
            [path moveToPoint:CGPointMake(centre.x + cos(angle) * 14,centre.y + sin(angle) * 14)];
            [path addLineToPoint:CGPointMake(centre.x + cos(angle) * wide * between(.45,.85),centre.y + sin(angle) * tall * between(.30,.60))];
            CAMediaTimingFunction *nearer = [CAMediaTimingFunction functionWithControlPoints:.55:0:.85:.45];
            go.timingFunctions = @[nearer];
            grow.values = @[@.08,odd ? @1.2 : @2.4]; grow.keyTimes = nil; grow.timingFunctions = @[nearer];
            spin.values = @[@0,@(lean * .5)];
            show.keyTimes = @[@0,@.12,@.80,@1];
            wait = .26 + i * .036; length = between(1.0,1.5);
        } else if (kind == Sad) {                                      // rain, two drops to every face
            CGFloat x = between(.02,.98) * wide;
            [path moveToPoint:CGPointMake(x,-side)];
            [path addLineToPoint:CGPointMake(x - 24,tall + side)];
            go.timingFunctions = @[[CAMediaTimingFunction functionWithControlPoints:.45:.10:.85:.75]];
            grow.values = @[@1,@1]; grow.keyTimes = nil;
            spin.values = odd ? @[@.05,@.05] : @[@(-lean * .3),@(lean * .3),@(-lean * .3)];
            show.values = @[@1,@1]; show.keyTimes = nil;
            wait = .2 + between(0,1.9); length = odd ? between(.8,1.2) : between(1.6,2.3);
        } else if (kind == Angry) {                                    // off in every direction at once, in two bangs
            double far = MAX(wide,tall) * between(.55,.95);
            [path moveToPoint:centre];
            [path addLineToPoint:CGPointMake(centre.x + cos(angle) * far,centre.y + sin(angle) * far)];
            go.timingFunctions = @[[CAMediaTimingFunction functionWithControlPoints:.12:.62:.55:1]];
            grow.values = @[@.3,@1.35,@1]; grow.keyTimes = @[@0,@.25,@1];
            spin.values = @[@0,@(lean * 4)];
            show.keyTimes = @[@0,@.05,@.75,@1];
            wait = (CGFloat[]){.32,.66,1.0}[i % 3] + between(0,.10); length = between(.9,1.4);
        } else if (kind == Care) {                                     // slowly up, rocking
            CGFloat x = between(.06,.94) * wide, start = tall * between(.80,1.02), end = tall * between(-.05,.30);
            [path moveToPoint:CGPointMake(centre.x + (x - centre.x) * .5,start + 40)];
            [path addCurveToPoint:CGPointMake(x,(start + end) / 2) controlPoint1:CGPointMake(x + sway * 1.6,start - 40) controlPoint2:CGPointMake(x + sway * 1.6,(start + end) / 2 + 60)];
            [path addCurveToPoint:CGPointMake(x + sway * .4,end) controlPoint1:CGPointMake(x - sway * 1.6,(start + end) / 2 - 60) controlPoint2:CGPointMake(x - sway * 1.2,end + 60)];
            go.calculationMode = kCAAnimationPaced;
            grow.values = @[@.4,@1,@1.12,@1,@1.12,@1]; grow.keyTimes = nil;
            spin.values = @[@(-lean * .35),@(lean * .35),@(-lean * .35),@(lean * .35)];
            show.keyTimes = @[@0,@.12,@.75,@1];
            wait = .15 + between(0,1.5); length = between(2.6,3.8);
        } else {                                                       // evenly round the middle, and past the edges
            CGPoint thrown = CGPointMake(centre.x + cos(angle) * reach * wide * .62,centre.y + sin(angle) * reach * tall * .46);
            // Then each goes where it likes: round, up, off to the side.
            double way = between(-M_PI,0) + between(-.5,.5), far = between(120,380);
            CGPoint gone = CGPointMake(thrown.x + cos(way) * far,thrown.y + sin(way) * far);
            [path moveToPoint:centre];
            [path addQuadCurveToPoint:thrown controlPoint:CGPointMake((centre.x + thrown.x) / 2 + sway * 2,(centre.y + thrown.y) / 2 - 40)];
            [path addCurveToPoint:gone controlPoint1:CGPointMake(thrown.x + between(-150,150),thrown.y + between(-150,110)) controlPoint2:CGPointMake(gone.x + between(-150,150),gone.y + between(-110,150))];
            lean *= 2.2;
            spin.values = @[@0,@(lean),@(-lean * .6),@(lean * 1.3)];
            go.keyTimes = @[@0,@.24,@1];
            go.timingFunctions = @[burst,straight];
            flip = keys(@"transform.rotation.y",@[@0,@(over),@(-over),@(over * .6),@0],nil);
        }
        go.path = path.CGPath;
        CAAnimationGroup *all = [CAAnimationGroup animation];
        all.animations = flip ? @[go,grow,spin,flip,show] : @[go,grow,spin,show];
        all.duration = length; all.beginTime = now + wait;
        [one addAnimation:all forKey:@"fly"];
        last = MAX(last,wait + length);
    }
    static UIImpactFeedbackGenerator *tap, *thud;
    if (!tap) { tap = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium]; thud = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleHeavy]; }
    if (!little) [kind == Angry ? thud : tap impactOccurred];
    clearAfter(sky,last);
}
static CGPoint fingerAt;
static CFTimeInterval fingerWhen;
static __weak UIWindow *fingerIn;
void PVSuperTouched(UIEvent *event, UIWindow *window) {
    if (event.type != UIEventTypeTouches || !super_()) return;
    UITouch *touch = event.allTouches.anyObject;
    if (!touch) return;
    fingerAt = [window convertPoint:[touch locationInView:window] toCoordinateSpace:window.screen.coordinateSpace];
    fingerWhen = CACurrentMediaTime(); fingerIn = window;
}
static UIWindow *underneath(void) {
    // A story may have a window of its own over the app's: then the one that was touched.
    UIWindow *mine = fingerIn, *best = nil;
    if (mine && !mine.hidden && mine.alpha > .5 && mine.rootViewController && mine.windowLevel > UIWindowLevelNormal && mine.windowLevel < UIWindowLevelStatusBar &&
        CACurrentMediaTime() - fingerWhen < 3 && CGRectEqualToRect(mine.bounds,mine.screen.bounds) && ![NSStringFromClass(mine.class) containsString:@"TextEffects"]) return mine;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes)
        if ([scene isKindOfClass:UIWindowScene.class] && scene.activationState == UISceneActivationStateForegroundActive)
            for (UIWindow *w in ((UIWindowScene *)scene).windows)
                if (!w.hidden && w.alpha > .5 && w.windowLevel == UIWindowLevelNormal && w.rootViewController && (!best || w.isKeyWindow)) best = w;
    return best;
}
// Called where Zalo sends a reaction of one's own, never for one that comes in.
void PVSuperGiven(NSString *icon) {
    if (![icon isKindOfClass:NSString.class] || !icon.length || !super_()) return;
    NSString *kept = icon.copy;
    dispatch_async(dispatch_get_main_queue(),^{
        static CFTimeInterval last; static NSString *before;
        CFTimeInterval now = CACurrentMediaTime();
        BOOL again = [before isEqual:kept] && now - last < 2;          // tapped many times over: smaller ones
        if (now - last < .15) return;
        last = now; before = kept;
        if (still() || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
        UIWindow *window = underneath();
        if (!window) return;
        CGPoint from = [window convertPoint:fingerAt fromCoordinateSpace:window.screen.coordinateSpace];
        if (now - fingerWhen > 3 || !CGRectContainsPoint(window.bounds,from)) from = CGPointMake(CGRectGetMidX(window.bounds),window.bounds.size.height * .6);
        NSString *face = faceOf(kept), *set = face ? chosen() : nil;
        UIImage *picture = set ? flyer(set,face) : nil;
        if (!picture) { set = nil; picture = theirs(kept); }
        logOnce([NSString stringWithFormat:@"super: %@ set=%@ picture=%d %@",face ?: @"other",set ?: @"0",picture != nil,again ? @"little" : @"great"]);
        greatFace(window,from,set,face,picture,again);
    });
}

// Nhật ký and stories know a reaction by number; the letters stand in a list of theirs.
static id ask(id who, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    return [who respondsToSelector:sel] ? ((id (*)(id,SEL))objc_msgSend)(who,sel) : nil;
}
void PVSuperLiked(UIView *button) {
    id data = ask(button,@"likeData");
    SEL liked = NSSelectorFromString(@"isLiked");
    if (![data respondsToSelector:liked] || ((BOOL (*)(id,SEL))objc_msgSend)(data,liked)) return;      // it is being taken back
    PVSuperGiven(@"/-heart");
}
void PVSuperPost(id manager, long long number) {
    id config = ask(manager,@"reactionConfig"), item = nil;
    for (NSString *name in @[@"getReactionConfigItemWithID:",@"getDefaultReactionConfigItemWithID:"]) {
        SEL sel = NSSelectorFromString(name);
        if (!item && [config respondsToSelector:sel]) item = ((id (*)(id,SEL,long long))objc_msgSend)(config,sel,number);
    }
    NSString *letters = ask(item,@"effectText");
    if ([letters isKindOfClass:NSString.class] && letters.length) PVSuperGiven(letters);
    else logOnce(@"super: post set=0 picture=0 great");
}
void PVSuperStory(UIView *bar, id number) {
    NSString *letters = nil;
    for (NSString *list in @[@"reactionModels",@"sourceReactionModels"]) {
        NSArray *models = ask(bar,list);
        if (![models isKindOfClass:NSArray.class]) continue;
        for (id model in models) {
            id one = ask(model,@"effectId");
            if (!letters.length && one && [[one description] isEqualToString:[number description]]) letters = ask(model,@"emoticonText");
        }
    }
    if ([letters isKindOfClass:NSString.class] && letters.length) PVSuperGiven(letters);
    else logOnce(@"super: story set=0 picture=0 great");
}

#pragma mark - Choosing

NSString *PVFacesName(void) {
    NSString *set = chosen();
    return set ? kNames[set.integerValue - 1] : @"Của Zalo";
}
static NSArray<NSString *> *order(void) { return @[@"love",@"like",@"haha",@"wow",@"sad",@"angry",@"2"]; }
static UIImage *strip(NSString *set, CGFloat width) {
    CGFloat step = floor(width / 7), side = step * .96;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(step * 7,step)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        for (int i = 0; set && i < 7; i++) drawFace(set,order()[i],CGRectMake(i * step + (step - side) / 2,(step - side) / 2,side,side));
    }];
}
@interface PVFacesCell : UITableViewCell
@property(nonatomic,strong) UIImageView *strip;
@property(nonatomic,strong) UILabel *name;
@end
@implementation PVFacesCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    if (!(self = [super initWithStyle:style reuseIdentifier:identifier])) return nil;
    _name = [UILabel new]; _name.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    _strip = [UIImageView new]; _strip.contentMode = UIViewContentModeLeft;
    [self.contentView addSubview:_name]; [self.contentView addSubview:_strip];
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = self.contentView.bounds.size;
    CGFloat width = size.width - 32;
    _strip.hidden = !_strip.image;
    if (!_strip.image) { _name.frame = CGRectMake(16,0,width,size.height); return; }
    _name.frame = CGRectMake(16,12,width,24);
    _strip.frame = CGRectMake(16,42,width,MAX(0,size.height - 52));
}
@end

@interface PVFacesCtl : UITableViewController
@end
@implementation PVFacesCtl {
    NSMutableDictionary<NSString *,UIImage *> *_strips;
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Bộ biểu tượng cảm xúc";
    self.view.tintColor = UIColor.systemOrangeColor;
    _strips = [NSMutableDictionary dictionary];
    [self.tableView registerClass:PVFacesCell.class forCellReuseIdentifier:@"set"];
}
- (NSString *)setAt:(NSIndexPath *)path { return path.section ? [NSString stringWithFormat:@"%ld",(long)path.row + 1] : path.row ? @"super" : @"off"; }
- (void)superFlipped:(UISwitch *)on { [prefs() setBool:!on.on forKey:kNoSuper]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table { return 2; }
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return section ? kSets : 2; }
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
    return section ? @"Chỉ máy bạn thấy các hình này. Khi bấm, bạn vẫn gửi cảm xúc thường của Zalo. Đủ cả 89 biểu tượng trong danh sách mở bằng dấu +." : @"Siêu cảm xúc: bạn thả cảm xúc ở tin nhắn, Nhật ký hoặc story thì cả đàn bay khắp màn hình, mỗi kiểu bay một cách. Bấm nhanh nhiều lần thì bung nhỏ hơn. Chạm vào dòng này để xem thử lần lượt. Không bay khi máy bật Giảm chuyển động hoặc Tiết kiệm pin.";
}
- (CGFloat)rowWidth { return self.tableView.bounds.size.width - 40 - 32 - 44; }   // card margins, its own, the tick
- (CGFloat)tableView:(UITableView *)table heightForRowAtIndexPath:(NSIndexPath *)path { return path.section ? 54 + MAX(20,floor(self.rowWidth / 7)) : 52; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    PVFacesCell *cell = [table dequeueReusableCellWithIdentifier:@"set" forIndexPath:path];
    NSString *set = [self setAt:path];
    CGFloat width = self.rowWidth;
    if (path.section && !_strips[set] && width > 110) {
        // Fourteen pictures a row: unpacked off the main thread, or the page is slow to open.
        _strips[set] = strip(nil,width);
        static dispatch_queue_t queue; static dispatch_once_t once;
        dispatch_once(&once,^{ queue = dispatch_queue_create("com.iosvn.pv.faces",dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,QOS_CLASS_USER_INITIATED,0)); });
        NSInteger row = path.row;
        __weak PVFacesCtl *page = self;
        dispatch_async(queue,^{
            UIImage *drawn = strip(set,width);
            dispatch_async(dispatch_get_main_queue(),^{
                PVFacesCtl *here = page;
                if (!here) return;
                here->_strips[set] = drawn;
                PVFacesCell *shown = (PVFacesCell *)[here.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:1]];
                if ([shown isKindOfClass:PVFacesCell.class]) shown.strip.image = drawn;
            });
        });
    }
    cell.accessoryView = nil;
    if ([set isEqual:@"super"]) {
        cell.name.text = @"Siêu cảm xúc";
        cell.strip.image = nil;
        UISwitch *on = [UISwitch new];
        on.on = super_(); on.onTintColor = UIColor.systemOrangeColor; on.accessibilityLabel = cell.name.text;
        [on addTarget:self action:@selector(superFlipped:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryType = UITableViewCellAccessoryNone;
        cell.accessoryView = on;
        [cell setNeedsLayout];
        return cell;
    }
    cell.name.text = path.section ? [NSString stringWithFormat:@"%@ · %@",set,kNames[path.row]] : @"Như Zalo gốc";
    cell.strip.image = path.section ? _strips[set] : nil;
    [cell setNeedsLayout];
    cell.accessoryType = [chosen() ?: @"off" isEqual:set] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    if ([[self setAt:path] isEqual:@"super"]) {                        // a look at it, one after another
        static NSUInteger turn;
        NSArray *icons = @[@"/-heart",@"/-strong",@":>",@":o",@":-((",@":-h"];
        PVSuperGiven(icons[turn++ % icons.count]);
        return;
    }
    [prefs() setObject:[self setAt:path] forKey:kSet];
    PVSeasonOverruled();
    PVFacesChanged();
    [table reloadData];
}
@end
UIViewController *PVFacesController(void) { return [PVFacesCtl new]; }
