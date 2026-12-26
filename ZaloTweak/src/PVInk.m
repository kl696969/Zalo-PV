// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
#import "PVInk.h"
#import "PVInkCore.h"
#import "PVLog.h"
#import <CoreText/CoreText.h>
#import <objc/runtime.h>

NSString *const PVInkKey = @"pvx.autoink";
static UIColor *gInk, *gSoft, *gFaint;   // signs, small words, the faintest words
static BOOL gDark;
static __weak UIImage *gWall;
static NSString *gState;
static NSHashTable *gTouched;            // image views, layers and tab items to put back
static char srcKey, outKey, inkKey, tintKey, wordKey, plateKey, lookKey, leadKey, leadOutKey, leadInkKey;

BOOL PVInkOn(void) { return gInk != nil; }

typedef struct { unsigned char *px; int w, h; } PVBits;
static PVBits bitsOf(CGImageRef image, int limit) {
    PVBits b = {NULL,0,0};
    size_t w = image ? CGImageGetWidth(image) : 0, h = image ? CGImageGetHeight(image) : 0;
    if (!w || !h) return b;
    double k = MIN(1.0,(double)limit/MAX(w,h));
    b.w = MAX(1,(int)lround(w*k)); b.h = MAX(1,(int)lround(h*k));
    b.px = calloc((size_t)b.w*b.h,4);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = b.px ? CGBitmapContextCreate(b.px,b.w,b.h,8,4*b.w,space,(CGBitmapInfo)kCGImageAlphaPremultipliedLast) : NULL;
    if (c) CGContextDrawImage(c,CGRectMake(0,0,b.w,b.h),image);
    else { free(b.px); b.px = NULL; }
    CGContextRelease(c); CGColorSpaceRelease(space);
    return b;
}
static CGImageRef imageOf(PVBits b) CF_RETURNS_RETAINED {
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(b.px,b.w,b.h,8,4*b.w,space,(CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGImageRef out = c ? CGBitmapContextCreateImage(c) : NULL;
    CGContextRelease(c); CGColorSpaceRelease(space);
    return out;
}
static PVRGB rgbOf(UIColor *color) {
    CGFloat r=0,g=0,b=0,a=0;
    [color getRed:&r green:&g blue:&b alpha:&a];
    return (PVRGB){r,g,b};
}

static void putBack(void) {
    NSArray *all = gTouched.allObjects;
    [gTouched removeAllObjects];
    for (id item in all) {
        id src = objc_getAssociatedObject(item,&srcKey), out = objc_getAssociatedObject(item,&outKey);
        if ([item isKindOfClass:UIImageView.class]) {
            UIImageView *view = item;
            if (src && view.image == out) view.image = src;
            UIColor *tint = objc_getAssociatedObject(view,&tintKey);
            if (tint) view.tintColor = tint;
        } else if ([item isKindOfClass:UIButton.class]) {
            [(NSDictionary *)src enumerateKeysAndObjectsUsingBlock:^(NSNumber *state, NSArray<UIImage *> *two, BOOL *stop) {
                if ([item imageForState:state.unsignedIntegerValue] == two[1]) [item setImage:two[0] forState:state.unsignedIntegerValue];
            }];
        } else if ([item isKindOfClass:CALayer.class]) {
            CALayer *layer = item;
            if (src && layer.contents == out) layer.contents = src;
            if (objc_getAssociatedObject(layer,&wordKey)) {
                objc_setAssociatedObject(layer,&wordKey,nil,OBJC_ASSOCIATION_RETAIN);
                [layer setNeedsDisplay];
            }
        } else if ([item isKindOfClass:UITabBarItem.class]) {
            NSDictionary *was = src;
            UITabBarItem *tab = item;
            if (was[@"image"] && tab.image == out) tab.image = was[@"image"];
            if (was[@"selected"]) tab.selectedImage = was[@"selected"];
        } else if ([item isKindOfClass:UITabBar.class] && src) {
            ((UITabBar *)item).standardAppearance = src;
            ((UITabBar *)item).scrollEdgeAppearance = src;
        }
        const void *keys[] = { &srcKey, &outKey, &inkKey, &tintKey };
        for (int i = 0; i < 4; i++) objc_setAssociatedObject(item,keys[i],nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}
static UIImage *sourceOf(UIImage *image);
static UIImage *named(UIImage *image);
static void sweep(void);
static void touched(id item) {
    if (!gTouched) gTouched = [NSHashTable hashTableWithOptions:NSPointerFunctionsWeakMemory|NSPointerFunctionsObjectPointerPersonality];
    [gTouched addObject:item];
}

void PVInkUse(UIImage *wallpaper, UITraitCollection *traits, BOOL dimmed) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    BOOL on = wallpaper.CGImage && ([d objectForKey:PVInkKey] == nil || [d boolForKey:PVInkKey]);
    BOOL dark = traits.userInterfaceStyle == UIUserInterfaceStyleDark;
    NSString *accent = [d stringForKey:@"pvx.accent"];
    NSString *state = on ? [NSString stringWithFormat:@"%d%d%@",dark,dimmed,accent ?: @""] : nil;
    if (state == gState || ([state isEqualToString:gState] && gWall == wallpaper)) return;
    // Leaving the app, iOS takes its picture once light and once dark. That is no change of theme,
    // and everything was painted over twice for it. Asked again when the app is back.
    if (gState && UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) return;
    gState = state; gWall = wallpaper;
    BOOL had = gInk != nil;
    gInk = nil;
    putBack();
    if (had || on) dispatch_async(dispatch_get_main_queue(),^{ sweep(); });   // everything there is, once
    if (!on) return;
    gDark = dark;
    float hue = -1;
    unsigned rgb = 0;
    if (accent.length == 6 && [[NSScanner scannerWithString:accent] scanHexInt:&rgb]) {
        float s = 0, l = 0;
        pvToHSL((PVRGB){((rgb>>16)&255)/255.f,((rgb>>8)&255)/255.f,(rgb&255)/255.f},&hue,&s,&l);
        if (s < .15f) hue = -1;
    }
    PVBits b = bitsOf(wallpaper.CGImage,48);
    if (!b.px) return;
    PVRGB ink = pvPickInk(b.px,b.w*b.h,dark,dimmed,hue);
    free(b.px);
    gSoft = [UIColor colorWithWhite:dark ? .84 : .22 alpha:1];
    gFaint = [UIColor colorWithWhite:dark ? .70 : .36 alpha:1];
    gInk = [UIColor colorWithRed:ink.r green:ink.g blue:ink.b alpha:1];
    // The small words lean towards the same colour, so a page reads as one piece.
    CGFloat w = dark ? .84 : .22, k = .22;
    gSoft = [UIColor colorWithRed:w*(1-k)+ink.r*k green:w*(1-k)+ink.g*k blue:w*(1-k)+ink.b*k alpha:1];
}

// 1 grey, 2 Zalo's blue, 0 anything else.
static int toneOf(UIColor *color, CGFloat *level) {
    CGFloat r=0,g=0,b=0,a=0;
    if (![color getRed:&r green:&g blue:&b alpha:&a] || a < .3) return 0;
    CGFloat mx = MAX(r,MAX(g,b)), mn = MIN(r,MIN(g,b)), mid = (r+g+b)/3;
    if (level) *level = mid;
    if (mx-mn < .1) return mid > .28 && mid < .76 ? 1 : 0;
    float h=0,s=0,l=0;
    pvToHSL((PVRGB){r,g,b},&h,&s,&l);
    // Many of Zalo's greys lean towards blue ("Bạn đang nghĩ gì?"). They are still grey.
    if (mx-mn < .17 && s < .24) return mid > .28 && mid < .76 ? 1 : 0;
    return h > 195 && h < 242 && s > .5 && mx-mn > .3 ? 2 : 0;
}
UIColor *PVInkWord(UIColor *color) {
    if (!gInk || !color || !NSThread.isMainThread) return color;
    CGFloat level = 0;
    static UITraitCollection *dark, *light;
    if (!dark) {
        dark = [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleDark];
        light = [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleLight];
    }
    if (toneOf([color resolvedColorWithTraitCollection:gDark ? dark : light],&level) != 1) return color;
    // A step apart stays a step apart.
    return (gDark ? level < .42 : level > .62) ? gFaint : gSoft;
}

static void inkRow(UIView *v, int depth, int *left) {
    if (--*left < 0) return;
    if ([v isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)v;
        UIColor *was = label.textColor, *want = PVInkWord(was);
        if (want != was && ![want isEqual:was]) label.textColor = want;
        else PVInkLabel(label);   // painted piece by piece
        return;
    }
    if (depth < 6 && ![v isKindOfClass:UISwitch.class]) for (UIView *sub in v.subviews) if (!sub.hidden) inkRow(sub,depth+1,left);
}
// The second lines on a settings page ("Chưa liên kết"): some get their grey before the
// wallpaper is known, or inside a styled text, and stayed too dark to read.
void PVInkWords(UIView *row) {
    if (!gInk || !row) return;
    int left = 40;
    inkRow(row,0,&left);
}
// On glass there is a picture behind the words of a message, and Zalo's mid grey sinks into it.
static void brighten(UIView *v, int depth, int *left) {
    if (--*left < 0) return;
    if ([v isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)v;
        CGFloat level = 0;
        if (!label.text.length || toneOf([label.textColor resolvedColorWithTraitCollection:label.traitCollection],&level) != 1) return;
        BOOL dark = label.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
        if (dark ? level < .76 : level > .3) label.textColor = [UIColor colorWithWhite:dark ? .82 : .26 alpha:1];
        return;
    }
    if ([v isKindOfClass:UIImageView.class] || [v isKindOfClass:UIVisualEffectView.class] || [NSStringFromClass(v.class) hasPrefix:@"PV"]) return;
    if (depth < 6) for (UIView *sub in v.subviews) if (!sub.hidden) brighten(sub,depth+1,left);
}
void PVInkBubble(UIView *cell) {
    int left = 60;
    brighten(cell,0,&left);
}
// The one label of a heading, in the colour picked for this wallpaper instead of blue.
static void countParts(UIView *v, int depth, UILabel *__strong *label, int *parts) {
    for (UIView *sub in v.subviews) {
        if (sub.hidden || sub.alpha < .05 || sub.bounds.size.width < 4 || sub.bounds.size.height < 4 ||
            [NSStringFromClass(sub.class) hasPrefix:@"PV"]) continue;
        if ([sub isKindOfClass:UILabel.class]) {
            if (((UILabel *)sub).text.length) { (*parts)++; *label = (UILabel *)sub; }
        } else if ([sub isKindOfClass:UIControl.class] || ([sub isKindOfClass:UIImageView.class] && ((UIImageView *)sub).image)) *parts += 5;
        else if (depth < 5) countParts(sub,depth+1,label,parts);
    }
}
BOOL PVInkHeading(UIView *content) {
    if (!gInk || content.bounds.size.height > 62) return NO;
    UILabel *label = nil; int parts = 0;
    countParts(content,0,&label,&parts);
    if (parts != 1) return NO;
    if ([label.textColor isEqual:gInk]) return YES;
    if (toneOf([label.textColor resolvedColorWithTraitCollection:label.traitCollection],NULL) != 2) return NO;
    label.textColor = gInk;
    return YES;
}

// A sign in Zalo's blue or in grey, in the colour that suits the picture. Photos,
// logos and signs in other colours are left alone.
static CGImageRef inked(CGImageRef src, BOOL lead) CF_RETURNS_RETAINED {
    PVBits b = bitsOf(src,160);
    if (!b.px) return NULL;
    int n = b.w*b.h, clear = 0, solid = 0, coloured = 0, blue = 0, white = 0;
    double grey = 0, strength = 0;
    for (int i = 0; i < n; i++) {
        unsigned char *p = b.px+4*i;
        if (p[3] < 40) { clear++; continue; }
        if (p[3] < 150) continue;
        solid++;
        float k = p[3];
        PVRGB c = {p[0]/k,p[1]/k,p[2]/k};
        float mx = fmaxf(c.r,fmaxf(c.g,c.b)), mn = fminf(c.r,fminf(c.g,c.b)), h, s, l;
        if (mx-mn > .22f) {
            coloured++; strength += mx-mn;
            pvToHSL(c,&h,&s,&l);
            if (h > 195 && h < 242) blue++;
        } else { grey += (c.r+c.g+c.b)/3; if (mn > .8f) white++; }
    }
    CGImageRef out = NULL;
    int plain = solid-coloured;
    BOOL isBlue = solid && coloured > .45*solid && blue > .92*coloured;
    double mid = plain ? grey/plain : 0;
    BOOL isGrey = solid && coloured < .04*solid && mid > .2 && mid < .78 && white < .1*solid;
    // The group sign beside a name is a blue plate with a white figure, nearly full.
    BOOL plate = isBlue || (solid && blue > .4*solid && blue > .85*coloured && white > .08*solid);
    if (plate && clear > .012*n && solid > 12 && n < 80*80) isBlue = YES; else if (!(clear > .15*n)) isBlue = isGrey = NO;
    if (solid > 12 && (isBlue || isGrey)) {
        PVRGB ink = rgbOf(isBlue || lead ? gInk : gSoft);
        float full = isBlue ? (float)(strength/coloured) : 1;
        // White on a blue plate would vanish on a light one.
        PVRGB on = isBlue && white > .06*solid && pvLum(ink) > .4f ? (PVRGB){.08f,.09f,.11f} : (PVRGB){1,1,1};
        for (int i = 0; i < n; i++) {
            unsigned char *p = b.px+4*i;
            float k = p[3];
            if (k < 1) continue;
            float t = 1;
            if (isBlue) {
                float mx = fmaxf(p[0],fmaxf(p[1],p[2])), mn = fminf(p[0],fminf(p[1],p[2]));
                t = fminf(1,(mx-mn)/k/(full*.9f));
            }
            p[0] = (unsigned char)(k*(ink.r*t+on.r*(1-t)));
            p[1] = (unsigned char)(k*(ink.g*t+on.g*(1-t)));
            p[2] = (unsigned char)(k*(ink.b*t+on.b*(1-t)));
        }
        out = imageOf(b);
    }
    free(b.px);
    return out;
}
// The verdict stays with the picture, so each one is looked at once per colour.
static UIImage *inkedImage(UIImage *image, BOOL lead) {
    if (!image.CGImage || !gInk) return nil;
    const void *byKey = lead ? &leadInkKey : &inkKey, *toKey = lead ? &leadOutKey : &outKey;
    if (objc_getAssociatedObject(image,byKey) == gInk) {
        id out = objc_getAssociatedObject(image,toKey);
        return [out isKindOfClass:UIImage.class] ? out : nil;
    }
    CGImageRef made = inked(image.CGImage,lead);
    UIImage *out = nil;
    if (made) {
        CGFloat scale = image.scale*CGImageGetWidth(made)/MAX(1,CGImageGetWidth(image.CGImage));
        out = [[UIImage imageWithCGImage:made scale:MAX(.1,scale) orientation:image.imageOrientation]
               imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
        CGImageRelease(made);
        // Our own work is never coloured again.
        const void *by[] = { &inkKey, &leadInkKey }, *to[] = { &outKey, &leadOutKey };
        for (int i = 0; i < 2; i++) {
            objc_setAssociatedObject(out,by[i],gInk,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(out,to[i],NSNull.null,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    objc_setAssociatedObject(image,byKey,gInk,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(image,toKey,out ?: (id)NSNull.null,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return out;
}
// Zalo's signs take their colour where they are loaded, so a page finds them ready and has
// nothing to repaint. Each is painted once for a wallpaper and kept under its name.
static char fromKey;
static UIImage *sourceOf(UIImage *image) { return image ? objc_getAssociatedObject(image,&fromKey) ?: image : nil; }
static UIImage *named(UIImage *image) {
    UIImage *src = sourceOf(image);
    CGSize s = src.size;
    if (!gInk || !src.CGImage || src.isSymbolImage || src.images || src.renderingMode == UIImageRenderingModeAlwaysTemplate ||
        s.width < 6 || s.height < 6 || s.width > 34 || s.height > 34 ||
        !UIEdgeInsetsEqualToEdgeInsets(src.capInsets,UIEdgeInsetsZero) || !UIEdgeInsetsEqualToEdgeInsets(src.alignmentRectInsets,UIEdgeInsetsZero)) return src;
    if (src != image && objc_getAssociatedObject(image,&inkKey) == gInk) return image;
    static char namedKey, namedInk;
    if (objc_getAssociatedObject(src,&namedInk) == gInk) return objc_getAssociatedObject(src,&namedKey) ?: src;
    UIImage *out = inkedImage(src,NO);
    if (out) {
        // As a tab or a bar button a picture is used as a mask, unless it says otherwise.
        out = [out imageWithRenderingMode:src.renderingMode];
        const void *by[] = { &inkKey, &leadInkKey }, *to[] = { &outKey, &leadOutKey };
        for (int i = 0; i < 2; i++) {
            objc_setAssociatedObject(out,by[i],gInk,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(out,to[i],NSNull.null,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        objc_setAssociatedObject(out,&fromKey,src,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(src,&namedKey,out,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(src,&namedInk,gInk,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return out ?: src;
}
UIImage *PVInkNamed(UIImage *image, NSString *name) {
    if (!image || !NSThread.isMainThread || ![image isKindOfClass:UIImage.class] || ![name isKindOfClass:NSString.class]) return image;
    if (!gInk) return sourceOf(image);
    static NSMutableDictionary<NSString *, UIImage *> *known;   // the loader may hand out a new copy each time
    static __weak UIColor *when;
    if (!known || when != gInk) { known = [NSMutableDictionary dictionary]; when = gInk; }
    UIImage *had = known[name];
    if (had && CGSizeEqualToSize(had.size,image.size) && had.scale == image.scale) return named(had);
    known[name] = sourceOf(image);
    return named(image);
}

// Whoever puts its own picture back as fast as we change it gets its way.
static BOOL mayChange(id item) {
    static char fightKey;
    NSMutableArray<NSNumber *> *fight = objc_getAssociatedObject(item,&fightKey);
    double at = CACurrentMediaTime();
    if (!fight) objc_setAssociatedObject(item,&fightKey,fight = [@[ @(at), @0 ] mutableCopy],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (at-fight[0].doubleValue > 2) { fight[0] = @(at); fight[1] = @0; }
    else if (fight[1].intValue >= 6) return NO;
    fight[1] = @(fight[1].intValue+1);
    return YES;
}
// The same for what the glass code and the words change while a view is being laid out. A row
// used again while scrolling gets there now and then, an endless loop within a blink.
BOOL PVInkMay(id item) {
    static char countKey;
    NSMutableArray<NSNumber *> *count = objc_getAssociatedObject(item,&countKey);
    double at = CACurrentMediaTime();
    if (!count) objc_setAssociatedObject(item,&countKey,count = [@[ @(at), @0 ] mutableCopy],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (at-count[0].doubleValue > 2) { count[0] = @(at); count[1] = @0; }
    else if (count[1].intValue >= 24) {
        static int told;
        if (count[1].intValue == 24 && told++ < 8) { count[1] = @25; PVLog(@"ui: loop stopped at %@",NSStringFromClass([item class])); }
        return NO;
    }
    count[1] = @(count[1].intValue+1);
    return YES;
}
// A button puts its own picture into its image view each time it is laid out. Changing it
// there made the button lay itself out again, for ever: the app stood still. So the button
// is given the coloured picture itself. YES: the view belongs to a button, leave it alone.
static BOOL inkButton(UIImageView *view, UIImage *now) {
    UIButton *button = (UIButton *)view.superview;
    if (![button isKindOfClass:UIButton.class]) return NO;
    if (now.renderingMode == UIImageRenderingModeAlwaysTemplate || now.isSymbolImage) return NO;   // only a tint: no layout
    if (button.configuration || button.currentImage != now) return button.currentImage == now || button.imageView == view;
    static const UIControlState states[] = { UIControlStateNormal, UIControlStateHighlighted, UIControlStateSelected };
    NSMutableDictionary *was = [objc_getAssociatedObject(button,&srcKey) mutableCopy] ?: [NSMutableDictionary dictionary];
    UIImage *own[3];
    for (int i = 0; i < 3; i++) own[i] = [button imageForState:states[i]];   // all read before the first is changed
    BOOL any = NO;
    for (int i = 0; i < 3; i++) {
        UIImage *out = own[i] && (i == 0 || own[i] != own[0]) ? inkedImage(own[i],NO) : nil;
        if (!out || (!any && !mayChange(button))) continue;
        was[@(states[i])] = @[ own[i], out ];
        [button setImage:out forState:states[i]];
        any = YES;
    }
    if (any) { objc_setAssociatedObject(button,&srcKey,was,OBJC_ASSOCIATION_RETAIN_NONATOMIC); touched(button); }
    return YES;
}
static void inkView(UIImageView *view) {
    UIImage *now = view.image;
    if (!now || inkButton(view,now)) return;
    UIImage *out = objc_getAssociatedObject(view,&outKey);
    if (out && now == out && objc_getAssociatedObject(view,&inkKey) == gInk) return;
    BOOL lead = objc_getAssociatedObject(view,&leadKey) != nil;
    if (now.renderingMode == UIImageRenderingModeAlwaysTemplate || now.isSymbolImage) {
        if (lead && view.tintColor == gSoft) { view.tintColor = gInk; touched(view); return; }
        int tone = toneOf([view.tintColor resolvedColorWithTraitCollection:view.traitCollection],NULL);
        if (!tone || view.tintColor == gInk || view.tintColor == gSoft) return;
        if (!objc_getAssociatedObject(view,&tintKey)) objc_setAssociatedObject(view,&tintKey,view.tintColor,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        view.tintColor = tone == 2 || lead ? gInk : gSoft;
        touched(view);
        return;
    }
    out = inkedImage(now,lead);
    if (!out || !PVInkMay(view)) return;
    objc_setAssociatedObject(view,&srcKey,now,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view,&outKey,out,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view,&inkKey,gInk,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    view.image = out;
    touched(view);
}
// The sign a settings row starts with: Zalo draws some of them grey, and those stayed
// white between headings that had taken the wallpaper's colour.
void PVInkLead(UIImageView *view) {
    if (!gInk || ![view isKindOfClass:UIImageView.class]) return;
    if (!objc_getAssociatedObject(view,&leadKey)) {
        objc_setAssociatedObject(view,&leadKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UIImage *src = objc_getAssociatedObject(view,&srcKey), *out = objc_getAssociatedObject(view,&outKey);
        if (src && out && view.image == out) {
            objc_setAssociatedObject(view,&inkKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);   // so the next line is not undone
            objc_setAssociatedObject(view,&outKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            view.image = src;
        }
    }
    inkView(view);
}
// What a row is set to ("Đang bật", "Mọi người").
void PVInkValue(UILabel *label) {
    if (!gInk || ![label isKindOfClass:UILabel.class] || !label.text.length || [label.textColor isEqual:gInk]) return;
    UIColor *now = label.textColor;
    if ([now isEqual:gSoft] || [now isEqual:gFaint] || toneOf([now resolvedColorWithTraitCollection:label.traitCollection],NULL) == 1) label.textColor = gInk;
}
// Zalo's blue switch, in the same hue but deep enough for its white knob.
void PVInkSwitch(CALayer *track) {
    if (!gInk || !track.backgroundColor || toneOf([UIColor colorWithCGColor:track.backgroundColor],NULL) != 2) return;
    CGFloat h=0,s=0,b=0,a=0;
    if (![gInk getHue:&h saturation:&s brightness:&b alpha:&a]) return;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    track.backgroundColor = [UIColor colorWithHue:h saturation:MAX(.62,s) brightness:.70 alpha:1].CGColor;
    [CATransaction commit];
}
// Zalo puts its own picture back without laying the row out again (a new state, a theme
// change): some rows of one page then stood in blue among the others. Met as it happens.
// It is exchanged on its way in, so the view is set once and not set again.
UIImage *PVInkIn(UIImageView *view, UIImage *image) {
    if (!image || !NSThread.isMainThread) return image;
    if (objc_getAssociatedObject(image,&fromKey)) image = gInk ? named(image) : sourceOf(image);   // painted for an earlier wallpaper
    if (!gInk || !objc_getAssociatedObject(view,&inkKey) || image == objc_getAssociatedObject(view,&outKey)) return image;
    if (image.renderingMode == UIImageRenderingModeAlwaysTemplate || image.isSymbolImage || [view.superview isKindOfClass:UIButton.class]) return image;
    UIImage *out = inkedImage(image,objc_getAssociatedObject(view,&leadKey) != nil);
    if (!out) return image;
    objc_setAssociatedObject(view,&srcKey,image,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view,&outKey,out,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view,&inkKey,gInk,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    touched(view);
    return out;
}
// All that is on screen or waiting behind it, once after the colour has changed.
static void sweepView(UIView *v, int depth, int *left) {
    if (--*left < 0 || depth > 40) return;
    if ([v isKindOfClass:UIImageView.class]) {
        UIImageView *view = (UIImageView *)v;
        UIImage *now = view.image;
        if (now && objc_getAssociatedObject(now,&fromKey)) { UIImage *next = gInk ? named(now) : sourceOf(now); if (next != now) view.image = next; }
        else if (gInk && now && now.size.width <= 32 && now.size.height <= 32 && ![view.superview isKindOfClass:UIButton.class]) inkView(view);
        return;
    }
    if ([v isKindOfClass:UILabel.class] || [v isKindOfClass:UIVisualEffectView.class] || [NSStringFromClass(v.class) hasPrefix:@"PV"]) return;
    if ([v isKindOfClass:UIButton.class] && !((UIButton *)v).configuration) {
        UIButton *b = (UIButton *)v;
        for (NSNumber *state in @[ @(UIControlStateNormal), @(UIControlStateHighlighted), @(UIControlStateSelected) ]) {
            UIImage *now = [b imageForState:state.unsignedIntegerValue], *next = now && objc_getAssociatedObject(now,&fromKey) ? (gInk ? named(now) : sourceOf(now)) : now;
            if (next != now) [b setImage:next forState:state.unsignedIntegerValue];
        }
    }
    for (UIView *sub in v.subviews) sweepView(sub,depth+1,left);
}
static void sweepPage(UIViewController *vc, NSMutableSet *seen, int *left) {
    if (!vc || [seen containsObject:vc] || seen.count > 60) return;
    [seen addObject:vc];
    if (vc.isViewLoaded && !vc.view.window) sweepView(vc.view,0,left);
    for (UIViewController *child in vc.childViewControllers) sweepPage(child,seen,left);
    sweepPage(vc.presentedViewController,seen,left);
}
static void sweep(void) {
    int left = 6000;
    NSMutableSet *seen = [NSMutableSet set];
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) { sweepView(w,0,&left); sweepPage(w.rootViewController,seen,&left); }
    }
    [CATransaction commit];
    PVLog(@"ui: colours once views=%d on=%d",6000-MAX(0,left),gInk != nil);
}
// Zalo's server-driven rows put the picture straight into a layer.
static void inkContents(CALayer *layer) {
    id now = layer.contents;
    if (!now || layer.bounds.size.width > 34 || layer.bounds.size.height > 34 || layer.bounds.size.width < 6 ||
        CFGetTypeID((__bridge CFTypeRef)now) != CGImageGetTypeID()) return;
    id seen = objc_getAssociatedObject(layer,&srcKey), out = objc_getAssociatedObject(layer,&outKey);
    if (objc_getAssociatedObject(layer,&inkKey) == gInk && (now == out || now == seen)) {
        if (now == seen && out && out != (id)NSNull.null) layer.contents = out;
        return;
    }
    CGImageRef made = inked((__bridge CGImageRef)now,NO);
    objc_setAssociatedObject(layer,&srcKey,now,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(layer,&outKey,made ? (__bridge id)made : NSNull.null,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(layer,&inkKey,gInk,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!made) return;
    layer.contents = (__bridge id)made;
    CGImageRelease(made);
    touched(layer);
}
// Words drawn by the same rows: one colour for the whole piece, or none.
static void inkWords(CALayer *layer) {
    Ivar ivar = class_getInstanceVariable(object_getClass(layer),"_string");
    NSAttributedString *text = ivar ? object_getIvar(layer,ivar) : nil;
    if (![text isKindOfClass:NSAttributedString.class]) return;
    __block int all = -1;
    __block CGFloat level = 0;
    [text enumerateAttributesInRange:NSMakeRange(0,text.length) options:0 usingBlock:^(NSDictionary *at, NSRange range, BOOL *stop) {
        id raw = at[(id)kCTForegroundColorAttributeName] ?: at[NSForegroundColorAttributeName];
        UIColor *color = [raw isKindOfClass:UIColor.class] ? raw :
            raw && CFGetTypeID((__bridge CFTypeRef)raw) == CGColorGetTypeID() ? [UIColor colorWithCGColor:(__bridge CGColorRef)raw] : nil;
        int tone = color ? toneOf(color,&level) : 0;
        if (all >= 0 && tone != all) { all = 0; *stop = YES; return; }
        all = tone;
    }];
    UIColor *want = all == 2 ? gInk : all == 1 ? gSoft : nil;
    if (objc_getAssociatedObject(layer,&wordKey) == want) return;
    objc_setAssociatedObject(layer,&wordKey,want,OBJC_ASSOCIATION_RETAIN);   // read while drawing, on any thread
    [layer setNeedsDisplay];
    touched(layer);
}
UIColor *PVInkOfLayer(CALayer *layer) { return objc_getAssociatedObject(layer,&wordKey); }

static BOOL wordLayer(CALayer *layer) {
    static Class type; static dispatch_once_t once;
    dispatch_once(&once,^{ type = NSClassFromString(@"ZINSIOSTextLayer"); });
    return type && [layer isKindOfClass:type];
}
static void inkWalk(UIView *v, int depth, int *left) {
    if (--*left < 0) return;
    if ([v isKindOfClass:UIImageView.class]) {
        CGSize s = v.bounds.size;
        if (s.width >= 6 && s.width <= 32 && s.height >= 6 && s.height <= 32) inkView((UIImageView *)v);
        return;
    }
    if ([v isKindOfClass:UILabel.class] || [v isKindOfClass:UISwitch.class] || [v isKindOfClass:UIVisualEffectView.class]) return;
    NSString *name = NSStringFromClass(v.class);
    if ([name hasPrefix:@"PV"]) return;
    if ([name hasPrefix:@"ZINS"]) {
        if (wordLayer(v.layer)) inkWords(v.layer); else inkContents(v.layer);
        for (CALayer *layer in v.layer.sublayers) {
            if (layer.hidden || [layer.delegate isKindOfClass:UIView.class]) continue;
            if (wordLayer(layer)) inkWords(layer); else inkContents(layer);
        }
    }
    if (depth < 10) for (UIView *sub in v.subviews) if (!sub.hidden) inkWalk(sub,depth+1,left);
}
void PVInkTree(UIView *row) {
    if (!gInk || !row) return;
    int left = 90;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    inkWalk(row,0,&left);
    [CATransaction commit];
}

// Pictures that arrive after the row was laid out: one more look, never more than one waiting.
static char waitKey;
void PVInkLater(UIView *row) {
    if (!gInk || !row || objc_getAssociatedObject(row,&waitKey)) return;
    objc_setAssociatedObject(row,&waitKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weak = row;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.35*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        UIView *now = weak;
        if (!now) return;
        objc_setAssociatedObject(now,&waitKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (now.window) PVInkTree(now);
    });
}

// A row is laid out several times in one go. One look is enough, the later one catches the rest.
void PVInkRow(UIView *row) {
    static char lastKey, lastInk;
    if (!gInk || !row) return;
    double now = CACurrentMediaTime();
    if (objc_getAssociatedObject(row,&waitKey) && objc_getAssociatedObject(row,&lastInk) == gInk && now-[objc_getAssociatedObject(row,&lastKey) doubleValue] < .1) return;
    objc_setAssociatedObject(row,&lastKey,@(now),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(row,&lastInk,gInk,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    PVInkTree(row);
    PVInkLater(row);
}

void PVInkTabs(UITabBar *bar) {
    if (!gInk) return;
    for (UITabBarItem *item in bar.items) {
        if (objc_getAssociatedObject(item,&outKey) == item.image && objc_getAssociatedObject(item,&inkKey) == gInk) continue;
        UIImage *image = item.image, *selected = item.selectedImage;
        UIImage *plain = image.renderingMode == UIImageRenderingModeAlwaysOriginal ? inkedImage(image,NO) : nil;
        UIImage *chosen = selected.renderingMode == UIImageRenderingModeAlwaysOriginal ? inkedImage(selected,NO) : nil;
        if (!plain && !chosen) continue;
        NSMutableDictionary *was = [NSMutableDictionary dictionary];
        if (plain) { was[@"image"] = image; }
        if (chosen) { was[@"selected"] = selected; }
        if (plain) item.image = plain;
        if (chosen) item.selectedImage = chosen;
        objc_setAssociatedObject(item,&srcKey,was,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(item,&outKey,item.image,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(item,&inkKey,gInk,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        touched(item);
    }
    UITabBarAppearance *look = bar.standardAppearance;
    if (objc_getAssociatedObject(look,&lookKey) == gInk || [look.stackedLayoutAppearance.selected.iconColor isEqual:gInk]) return;
    UITabBarAppearance *next = [look copy];
    for (UITabBarItemAppearance *part in @[ next.stackedLayoutAppearance, next.inlineLayoutAppearance, next.compactInlineLayoutAppearance ]) {
        part.normal.iconColor = gSoft;
        part.selected.iconColor = gInk;
        NSMutableDictionary *words = [part.selected.titleTextAttributes mutableCopy] ?: [NSMutableDictionary dictionary];
        words[NSForegroundColorAttributeName] = gInk;
        part.selected.titleTextAttributes = words;
        words = [part.normal.titleTextAttributes mutableCopy] ?: [NSMutableDictionary dictionary];
        words[NSForegroundColorAttributeName] = gSoft;
        part.normal.titleTextAttributes = words;
    }
    objc_setAssociatedObject(bar,&srcKey,look,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    touched(bar);
    bar.standardAppearance = next;
    bar.scrollEdgeAppearance = next;
    objc_setAssociatedObject(bar.standardAppearance,&lookKey,gInk,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Words that carry their colour in the text itself (the last message in the chat list).
void PVInkLabel(UIView *view) {
    if (!gInk || !view) return;
    if (![view isKindOfClass:UILabel.class]) {
        // Zalo's newer rows wrap the label in two views of their own.
        for (UIView *sub in view.subviews) PVInkLabel(sub);
        return;
    }
    UILabel *label = (UILabel *)view;
    NSAttributedString *text = label.attributedText;
    if (!text.length || objc_getAssociatedObject(label,&wordKey) == text) return;
    NSMutableAttributedString *next = nil;
    for (NSString *key in @[ NSForegroundColorAttributeName, (id)kCTForegroundColorAttributeName ]) {
        __block NSMutableAttributedString *made = next;
        [text enumerateAttribute:key inRange:NSMakeRange(0,text.length) options:0 usingBlock:^(id raw, NSRange range, BOOL *stop) {
            BOOL plain = raw && ![raw isKindOfClass:UIColor.class] && CFGetTypeID((__bridge CFTypeRef)raw) == CGColorGetTypeID();
            UIColor *color = plain ? [UIColor colorWithCGColor:(__bridge CGColorRef)raw] : raw;
            if (![color isKindOfClass:UIColor.class]) return;
            if ([color isEqual:gSoft] || [color isEqual:gFaint]) return;   // done before
            UIColor *want = PVInkWord(color);
            if (want == color || [want isEqual:color]) return;
            if (!made) made = [text mutableCopy];
            [made addAttribute:key value:plain ? (__bridge id)want.CGColor : want range:range];
        }];
        next = made;
    }
    if (next && !PVInkMay(label)) return;
    if (next) label.attributedText = next;
    objc_setAssociatedObject(label,&wordKey,label.attributedText,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

UIImage *PVInkWithoutPlate(UIImage *image) {
    id known = image ? objc_getAssociatedObject(image,&plateKey) : nil;
    if (known) return [known isKindOfClass:UIImage.class] ? known : nil;
    PVBits b = bitsOf(image.CGImage,200);
    if (!b.px) return nil;
    int n = b.w*b.h, solid = 0, bins[16] = {0}, x0 = b.w, x1 = -1, y0 = b.h, y1 = -1;
    for (int i = 0; i < n; i++) {
        unsigned char *p = b.px+4*i;
        if (p[3] < 70) continue;
        solid++;
        x0 = MIN(x0,i%b.w); x1 = MAX(x1,i%b.w); y0 = MIN(y0,i/b.w); y1 = MAX(y1,i/b.w);
        bins[MIN(15,(p[0]+p[1]+p[2])*16/(3*p[3]+1))]++;
    }
    int top = 0;
    for (int i = 1; i < 16; i++) if (bins[i] > bins[top]) top = i;
    float plate[3] = {0}, count = 0, far = 0;
    for (int i = 0; i < n; i++) {
        unsigned char *p = b.px+4*i;
        if (p[3] < 70 || MIN(15,(p[0]+p[1]+p[2])*16/(3*p[3]+1)) != top) continue;
        for (int c = 0; c < 3; c++) plate[c] += p[c]/(float)p[3];
        count++;
    }
    for (int c = 0; c < 3; c++) plate[c] /= MAX(1,count);
    // A disc fills its own box by 78 %, a sign such as an arrow or a heart far less.
    BOOL round = solid > .45*n && solid > .72*(x1-x0+1)*(y1-y0+1) && count > .5*solid &&
        MAX(plate[0],MAX(plate[1],plate[2]))-MIN(plate[0],MIN(plate[1],plate[2])) < .12f;
    UIImage *out = nil;
    if (round) {
        for (int i = 0; i < n; i++) {
            unsigned char *p = b.px+4*i;
            if (p[3] < 70) continue;
            for (int c = 0; c < 3; c++) far = fmaxf(far,fabsf(p[c]/(float)p[3]-plate[c]));
        }
        for (int i = 0; i < n; i++) {
            unsigned char *p = b.px+4*i;
            float a = p[3]/255.f, off = 0, k = 0;
            if (a > .02f) for (int c = 0; c < 3; c++) off = fmaxf(off,fabsf(p[c]/(float)p[3]-plate[c]));
            if (far > .22f) k = fminf(1,fmaxf(0,(off-.06f)/(far*.92f-.06f)));
            for (int c = 0; c < 3; c++) {
                float own = k > .02f ? (p[c]/(float)p[3]-(1-k)*plate[c])/k : 0;
                p[c] = (unsigned char)(255*fminf(1,fmaxf(0,own))*k*a);
            }
            p[3] = (unsigned char)(255*k*a);
        }
        CGImageRef made = imageOf(b);
        if (made) {
            CGFloat scale = image.scale*b.w/MAX(1,CGImageGetWidth(image.CGImage));
            out = [[UIImage imageWithCGImage:made scale:scale orientation:image.imageOrientation] imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
            CGImageRelease(made);
            objc_setAssociatedObject(out,&plateKey,NSNull.null,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    free(b.px);
    objc_setAssociatedObject(image,&plateKey,out ?: (id)NSNull.null,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return out;
}

// A button of the call page is one picture, disc and sign together. The disc goes, glass takes
// its place. kind: 0 leave it (white means "on"), 1 a see-through disc, 2 the red one.
UIImage *PVInkCallSign(UIImage *image, int *kind) {
    static char doneKey, kindKey;
    *kind = 0;
    if (!image.CGImage || image.isSymbolImage) return image;
    NSNumber *known = objc_getAssociatedObject(image,&kindKey);
    if (known) { *kind = known.intValue; return objc_getAssociatedObject(image,&doneKey) ?: image; }
    UIImage *made = nil;
    PVBits b = bitsOf(image.CGImage,280);
    if (b.px && b.w >= 40 && abs(b.w-b.h) <= b.w/10) {
        // The disc's own colour, read near its rim where no sign reaches.
        int spots[4][2] = { {b.w/2,b.h/10}, {b.w/2,b.h-1-b.h/10}, {b.w/10,b.h/2}, {b.w-1-b.w/10,b.h/2} };
        float sum[4] = {0,0,0,0}, least = 255, most = 0;
        for (int i = 0; i < 4; i++) {
            unsigned char *p = b.px+4*(spots[i][1]*b.w+spots[i][0]);
            for (int c = 0; c < 4; c++) sum[c] += p[c]/4.f;
            least = MIN(least,p[3]); most = MAX(most,p[3]);
        }
        float a = sum[3]/255;
        if (a > .04 && most-least < 40) {
            PVRGB plate = { sum[0]/255/a, sum[1]/255/a, sum[2]/255/a };
            if (a < .75) *kind = 1;
            else if (plate.r > .7 && plate.g < .6 && plate.b < .6) *kind = 2;
            else if (MAX(plate.r,MAX(plate.g,plate.b)) < .5) *kind = 1;
            if (*kind) {
                float low = MIN(plate.r,MIN(plate.g,plate.b)), peak = 0;
                // A button that cannot be used yet has a faint sign: on glass it was hardly there.
                for (int i = 0; i < b.w*b.h && a < .75; i++) peak = MAX(peak,(b.px[4*i+3]/255.f-a)/(1-a));
                float lift = peak > .08f && peak < .6f ? .6f/peak : 1;
                for (int i = 0; i < b.w*b.h; i++) {
                    unsigned char *p = b.px+4*i;
                    float pa = p[3]/255.f, t;
                    if (a < .75) t = (pa-a)/(1-a);
                    else t = pa < .02 ? 0 : (MIN(p[0],MIN(p[1],p[2]))/255.f/pa-low)/(1-low)*pa;
                    t = t < .06f ? 0 : t*lift > 1 ? 1 : t*lift;
                    float k = a < .75 && pa > .01f ? t/pa : 0;     // the sign keeps its colour
                    if (a < .75) for (int c = 0; c < 3; c++) p[c] = (unsigned char)MIN(255*t,p[c]*k);
                    else p[0] = p[1] = p[2] = (unsigned char)(255*t);
                    p[3] = (unsigned char)(255*t);
                }
                CGImageRef out = imageOf(b);
                if (out) {
                    CGFloat scale = image.scale*CGImageGetWidth(out)/MAX(1,CGImageGetWidth(image.CGImage));
                    made = [[UIImage imageWithCGImage:out scale:MAX(.1,scale) orientation:image.imageOrientation] imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
                    CGImageRelease(out);
                    objc_setAssociatedObject(made,&kindKey,@(*kind),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                } else *kind = 0;
            }
        }
    }
    free(b.px);
    objc_setAssociatedObject(image,&kindKey,@(*kind),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (made) objc_setAssociatedObject(image,&doneKey,made,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return made ?: image;
}
