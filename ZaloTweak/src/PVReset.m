// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
#import "PVReset.h"

static NSString *const kBefore = @"pvreset.before";
static NSUserDefaults *prefs(void) { return NSUserDefaults.standardUserDefaults; }

// Named one by one. Not here, on purpose, because losing it would cost somebody something: words the person
// wrote (away message, answers), locked and hidden chats with their PIN, fonts and pictures brought in, and how
// long recalled messages and call recordings are kept: back at the default, older ones would be deleted.
static NSArray<NSString *> *keys(void) {
    static NSArray *all; static dispatch_once_t once;
    dispatch_once(&once, ^{ all = @[
        @"pvrc.enabled", @"pvrc.comments", @"pvads.block", @"pvmedia.save", @"pvmedia.original", @"pvstory.anon", @"pvlink.safari", @"pv.photo.full", @"pv.photo.albumfiles",
        @"pvar.enabled", @"pvar.always", @"pvar.onlyrules", @"pvar.cooldown", @"pvai.auto", @"pvai.book", @"pvai.notell", @"pvai.nolearn", @"pvai.nomenu", @"pvbiz.hours.on", @"pvbiz.hours.start", @"pvbiz.hours.end", @"pvbiz.hours.days",
        @"pvbiz.floatbutton", @"pvbiz.quickbutton", @"pvbiz.floatpos",
        @"pvcr.enabled", @"pvcr.outgoing", @"pvcr.video", @"pvcr.button", @"pvcall.own", @"pvnotify.awake",
        @"pvu.nodelivered", @"pvu.hidelist", @"pvu.awake", @"pvu.seconds", @"pvu.tapcopy", @"pvu.msgsound",
        @"pvx.ghost", @"pvx.blur", @"pvx.faceshots", @"pvx.callconfirm", @"pvx.nomediabox", @"pvx.oaads.off", @"pvx.oablock", @"pvx.oakeep", @"pvx.nosearchhistory", @"pvx.calmlens",
        @"pvx.hidetab.1", @"pvx.hidetab.2", @"pvx.hidetab.3",
        @"pvx.accent", @"pvx.autoink", @"pvx.appwall", @"pvx.wall", @"pvx.callwall", @"pvx.chatfollows",
        @"pvx.appwalldim", @"pvx.appwalldim.level", @"pvx.walldim", @"pvx.walldim.level",
        @"pvx.glass", @"pvx.glass.inbox", @"pvx.glass.header", @"pvx.glass.bubble", @"pvx.glass.composer", @"pvx.glass.ls", @"pvx.glass.icontabs",
        @"pvx.faces", @"pvx.super.off", @"pvx.season", @"pvx.season.skip", @"pvx.season.nofall", @"pvx.season.nodao", @"pvx.season.nomai",
        @"pvdrv.on", @"pvdrv.mobile", @"pvx.tr.menu", @"pvx.tr.field", @"pvx.tr.engine", @"pvx.tr.mine", @"pvx.tr.theirs",
        @"pvfont.family", @"pvfont.scale", @"pv.style.active.v1", @"pv.style.volume.v1", @"pv.style.opacity.v1", @"pvr.nofetch",
    ]; });
    return all;
}
NSUInteger PVResetSettings(void) {
    // What is stored, not what counts right now: a feature may be switched off from afar.
    NSDictionary *own = [prefs() persistentDomainForName:NSBundle.mainBundle.bundleIdentifier ?: NSProcessInfo.processInfo.processName];
    NSMutableDictionary *before = [NSMutableDictionary dictionary];
    for (NSString *key in keys()) if (own[key]) before[key] = own[key];
    if (!before.count) return 0;
    [prefs() setObject:before forKey:kBefore];
    for (NSString *key in before) [prefs() removeObjectForKey:key];
    return before.count;
}
BOOL PVResetCanUndo(void) { return [prefs() dictionaryForKey:kBefore].count > 0; }
void PVResetUndo(void) {
    NSDictionary *before = [prefs() dictionaryForKey:kBefore];
    if (!before.count) return;
    for (NSString *key in keys()) {
        if (before[key]) [prefs() setObject:before[key] forKey:key];
        else [prefs() removeObjectForKey:key];
    }
    [prefs() removeObjectForKey:kBefore];
}
