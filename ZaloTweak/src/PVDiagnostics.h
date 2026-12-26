// SPDX-License-Identifier: GPL-3.0-or-later
#import <Foundation/Foundation.h>

static BOOL PVCompatLineOK(NSString *body) {
    static NSRegularExpression *re;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        re = [NSRegularExpression regularExpressionWithPattern:
            @"^\\[[a-z]{2,40}\\] (loaded: original-entitlements=[01] appgroup=(yes|NONE) keychain=(yes|\\?) container=[01] suite=[01]( grp=[A-Za-z0-9-]{1,40} nseLoaded=[0-9]{1,9} nseRecv=[0-9]{1,9} nseCb=[0-9]{1,9} saved=[0-9]{1,9})?"
            @"|push in: (id=(yes|no) )?title=[0-9]{1,4} body=[0-9]{1,5} keys=[0-9]{1,3}"
            @"|push out after [0-9]{1,3}\\.[0-9]s: (EMPTY -> words Zalo had ready|EMPTY -> keeping Apple's text|empty \\(silent push\\)|decrypted / rewritten by Zalo|unchanged)( generic=[01])?"
            @"|push kind: type=-?[0-9]{1,8} kind=(-|photo|video|voice|gif|sticker) from=[0-9]{1,3} locked=[01]"
            @"|push held: why=-?[0-9]{1,6} words=[01] gid=[01]"
            @"|push late: (found age=-?[0-9]{1,7} mutable=[01]|read words=[01] quiet=[01]|shown=[01])"
            @"|push before: steps=[a-z]{1,16} ago=-?[0-9]{1,7}|push warm: closed"
            @"|push: Zalo's extension ran out of time)$" options:0 error:nil];
    });
    return body.length < 260 && [re firstMatchInString:body options:0 range:NSMakeRange(0, body.length)] != nil;
}

static NSString *const PVCallLine =
    @"^(callguard: (call stuck main=[0-9]{1,4} s queue=[0-9]{1,4} s|app stuck main=[0-9]{1,4} s back=[0-9]{1,4} s|app goes on again after=[0-9]{1,4} s|call goes on again|call queue held up, not waiting for it|call queue answers again|(main|t[0-9]{1,3})[A-Za-z0-9_.+:$<>\\[\\]() ,~*&?-]+)"
    @"|call: note [a-z0-9 ,-]{1,40} code=-?[0-9]{1,20} calls=[0-9]{1,2} cat=[A-Za-z-]{1,24} mode=[A-Za-z-]{1,24} opts=[0-9]{1,6} out=[A-Za-z-]{1,24} other=[01]"
    @"|call: (coming|placing|answer|answered in [0-9]{1,6} ms|end|ended in [0-9]{1,6} ms|audio on|audio off|connected|over|engine=(main|queue|other))( rec=[01])?( app=[0-2])?"
    @"|call ended: mic parts [0-9]{1,4} \\(dropped [0-9]{1,12}\\), remote parts [0-9]{1,4} \\(dropped [0-9]{1,12}\\)"
    @"|recording (incoming|outgoing) call \\(unit seen: [01]\\)"
    @"|recording shorter than 1 s, discarded|nothing captured, no file saved|saved recording \\([0-9]{1,6} s\\)|ready, auto-record (on|off)"
    @"|stream [01]: (part [0-9]{1,4} at [0-9]{1,6} Hz|cannot create AAC part \\(-?[0-9]{1,12}\\) at [0-9]{1,6} Hz|client format refused \\(-?[0-9]{1,12}\\)|write failed \\(-?[0-9]{1,12}\\)))$";
static NSString *const PVVoiceLine =
    @"^voice: (converted (part=[0-9]{1,2}/[0-9]{1,2} )?sec=[0-9]{1,4} bytes=[0-9]{1,10}|queued|cancelled|main silent|picked n=[0-9]{1,3}|sent again|upload path (used|found by zalo)|named by zalo=[01] placed=[01]|export ok=[01]|no sound track|long refused bytes=[0-9]{1,9} parts=[0-9]{1,2} placed=[01]|board button shown=[01] board=[0-9]{1,4}x[0-9]{1,4}|sound as it was channels=[12] rate=[0-9]{4,6}|sound channels=[12] of=[0-9]{1,2} rate=[0-9]{4,6} kbps=[0-9]{1,3}|read way=[01] status=-?[0-9] code=-?[0-9]{1,10} write=-?[0-9]{1,10} close=-?[0-9]{1,10} ms=[0-9]{1,8} of=[0-9]{1,8}"
    @"|asking (on=[A-Za-z0-9_.()]{1,90}|window=[01] left=[0-9]{1,3})|lighter copy sec=[0-9]{1,4} bytes=[0-9]{1,10} placed=[01]|failed step=(item|send|again|closed)"
    @"|upload failed error=[A-Za-z0-9_.:/< -]{1,160}|message sent=[01] error=[A-Za-z0-9_.:/< -]{1,160})$";

// The words after the time stamp, with the stamp in one form: older logs also hold
// "2026-12-22 8:44:49 SA +0000" from phones set to twelve hours.
static NSString *PVLogBody(NSString *line, NSString **when) {
    static NSRegularExpression *stamp;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ stamp = [NSRegularExpression regularExpressionWithPattern:
        @"^([0-9]{4}-[0-9]{2}-[0-9]{2})[\\s\\u00a0\\u202f]+([0-9]{1,2}):([0-9]{2}:[0-9]{2})(?:[\\s\\u00a0\\u202f]+([^0-9\\s+-]{1,12}))?[\\s\\u00a0\\u202f]+([-+][0-9]{4}) " options:0 error:nil]; });
    NSTextCheckingResult *m = [stamp firstMatchInString:line options:0 range:NSMakeRange(0, MIN(line.length, 60))];
    if (!m) return nil;
    NSInteger hour = [line substringWithRange:[m rangeAtIndex:2]].integerValue;
    if ([m rangeAtIndex:4].location != NSNotFound) {
        NSString *half = [line substringWithRange:[m rangeAtIndex:4]].uppercaseString;
        BOOL evening = [half isEqualToString:@"CH"] || [half hasPrefix:@"P"];
        hour = hour % 12 + (evening ? 12 : 0);
    }
    if (when) *when = [NSString stringWithFormat:@"%@ %02ld:%@ %@", [line substringWithRange:[m rangeAtIndex:1]], (long)hour,
                       [line substringWithRange:[m rangeAtIndex:3]], [line substringWithRange:[m rangeAtIndex:5]]];
    return [line substringFromIndex:NSMaxRange(m.range)];
}

// The exported snapshot is an allowlist, never an excerpt of the live log.
static NSString *PVPublicDiagnostics(NSString *raw) {
    NSMutableString *safe = [NSMutableString string];
    [raw enumerateLinesUsingBlock:^(NSString *line, BOOL *stop) {
        NSString *when = nil, *body = PVLogBody(line, &when);
        if (!body) return;
        NSString *event = nil;
        if ([body hasPrefix:@"ZaloPV "] && [body containsString:@" loaded"]) {
            NSString *version = [body componentsSeparatedByString:@" "].count >= 2 ? [body componentsSeparatedByString:@" "][1] : nil;
            if (version.length && version.length <= 12 && [version rangeOfCharacterFromSet:
                [NSCharacterSet characterSetWithCharactersInString:@"0123456789."].invertedSet].location == NSNotFound)
                event = [@"ZaloPV " stringByAppendingString:version];
        } else if ([body hasPrefix:@"album: "]) event = [body isEqualToString:@"album: saved"] ? @"album: saved" : @"album: failed";
        else if ([@[@"clip: preview", @"clip: selected", @"clip: empty", @"clip: player", @"clip: composition", @"clip: file", @"clip: unavailable",
                     @"clip: ambiguous", @"clip: matched", @"clip: unsupported", @"clip: cancelled", @"clip: playlist failed", @"clip: segment failed", @"clip: exact model", @"clip: exact id"] containsObject:body]) event = body;
        else if ([body hasPrefix:@"download: "]) event = ([body containsString:@"(null)"] || [body containsString:@"unavailable"]) ? @"download: unavailable" : @"download: requested";
        else if ([body hasPrefix:@"notify: "]) {
            if ([body hasSuffix:@"shown"] || [body hasSuffix:@"scheduled"]) event = @"notify: scheduled";
            else if ([body hasPrefix:@"notify: present "]) event = body;
            else if ([body isEqualToString:@"notify: delegate wrapped"]) event = body;
            else if ([@[@"notify: muted chat", @"notify: native already shown", @"notify: same text again"] containsObject:body]) event = body;
            else if ([body hasPrefix:@"notify: collapsed "] && body.length < 80) event = body;
            else event = @"notify: error";
        }
        else if ([body isEqualToString:@"push: native request"]) event = body;
        else if ([body hasPrefix:@"push: entitlements "] && body.length < 160) event = body;   // flags and counts only
        else if ([body hasPrefix:@"notify: collapsed "] && body.length < 80) event = body;
        else if ([body hasPrefix:@"record: tidied "] && body.length < 30) event = body;
        else if (([body hasPrefix:@"tabs: hidden "] || [body hasPrefix:@"backup: restored "] || [body hasPrefix:@"clean: mb="]) && body.length < 40) event = body;
        else if ([body hasPrefix:@"record: route="]) {
            NSString *route = [body substringFromIndex:14];
            if ([@[@"speaker", @"receiver", @"headphones", @"bluetooth", @"other"] containsObject:route]) event = body;
        }
        else if ([@[ @"push: warm none", @"push: warm started=0", @"push: warm started=1", @"push: warm loaded=0", @"push: warm loaded=1" ] containsObject:body]) event = body;
        else if ([body hasPrefix:@"push: permission="]) event = [body hasPrefix:@"push: permission=bật "] ? @"push: allowed" : @"push: check settings";
        else if ([body hasPrefix:@"push: token "]) event = [body containsString:@"đã đăng ký"] ? @"push: registered" : @"push: registration error";
        else if ([body hasPrefix:@"app: active again, top="]) {
            // Class names and counts only, in this exact shape.
            static NSRegularExpression *ui;
            static dispatch_once_t once;
            dispatch_once(&once, ^{ ui = [NSRegularExpression regularExpressionWithPattern:
                @"^app: active again, top=[A-Za-z0-9_.-]{1,60} windows=[0-9]{1,2} key=[A-Za-z0-9_.-]{1,60} cover=[A-Za-z0-9_.,-]{1,200} wins=[A-Za-z0-9_.,-]{1,300} ignoring=[01]$" options:0 error:nil]; });
            event = body.length < 700 && [ui firstMatchInString:body options:0 range:NSMakeRange(0, body.length)]
                ? [@"ui: " stringByAppendingString:[body substringFromIndex:19]] : @"app: active";
        }
        else if ([body hasPrefix:@"app: active"]) event = @"app: active";
        else if ([body isEqualToString:@"ui: glass=system"] || [body isEqualToString:@"ui: glass=solid"]) event = body;
        else if ([body hasPrefix:@"ui: glass bubbles="]) event = body;
        else if ([body hasPrefix:@"ui: letterbar h="] || [body hasPrefix:@"ui: bubble fill="] || [body hasPrefix:@"ui: bubble image left state="]) event = body;
        // Video, hitch and tab lines: numbers, class names and Zalo's own tab names.
        // Faults that were written down and then dropped here. Codes and names of code only: what
        // iOS says of an error in words may hold a file's name, so the words stay behind.
        else if ([body hasPrefix:@"export failed: "]) event = @"recording: export failed";
        else if ([body hasPrefix:@"insert failed: "]) event = @"recording: insert failed";
        else if ([body hasPrefix:@"writer still busy"]) event = @"recording: writer still busy";
        else if ([body hasPrefix:@"book: reminder failed"]) event = @"book: reminder failed";
        else if ([body hasPrefix:@"book: insert failed"]) event = @"book: insert failed";
        else if ([body hasPrefix:@"translate: field refused"]) event = @"translate: field refused";
        else if (body.length < 160 && [body rangeOfString:
                 @"^(app icon: [A-Za-z0-9_-]{1,40} (set|failed [A-Za-z0-9._]{1,60} -?[0-9]{1,9})"
                 @"|book: (cannot load, refusing to overwrite|notifications not allowed|save failed -?[0-9]{1,9})"
                 @"|catalog: (cannot load, refusing to overwrite|save failed)"
                 @"|season: [a-z0-9]{1,12} (comes down|quiet, the phone saves motion or power|failed, no (picture|window))"
                 @"|accounts: (page opened direct=[01]|no navigation at [A-Za-z0-9_.]{1,90}|failed [A-Za-z]{1,60})"
                 @"|translate: google status -?[0-9]{1,9} error -?[0-9]{1,9}"
                 @"|video: download failed -?[0-9]{1,9}|ui: liquid ls=[01]"
                 @"|reset: [0-9]{1,4} settings"
                 @"|ai: (key read -?[0-9]{1,7}|key write -?[0-9]{1,7}|(ask|list) status=[0-9]{1,3} ms=[0-9]{1,7}|memory unreadable|memory not saved|talk failed [A-Za-z]{1,60}|known answer|remembered|held back|sign-in ok=[01])"
                 @"|oa: (row put away|notice left out)"
                 @"|reply: (files sent=[0-9]{1,2} of=[0-9]{1,2}|send failed [A-Za-z]{1,60})"
                 @"|drive: (error -?[0-9]{1,9}|no hook|failed [A-Za-z]{1,60}|up found=[0-9]{1,7} there=[0-9]{1,7} todo=[0-9]{1,7} mb=[0-9]{1,8}|up done sent=[0-9]{1,7} bad=[0-9]{1,7}"
                 @"|down there=[0-9]{1,7} todo=[0-9]{1,7} mb=[0-9]{1,8}|down done got=[0-9]{1,7} bad=[0-9]{1,7}|wiped=[0-9]{1,7} of=[0-9]{1,7})"
                 @"|last run: signal=[0-9]{1,2} front=[01] calls=[0-9] free=[0-9]{1,5} low=[0-9]{1,5} warned=[0-9]{1,3} lasted=[0-9]{1,7} step=[A-Za-z0-9_.-]{0,48}"
                 @"|perf: scroll over16=[0-9]{1,6} over33=[0-9]{1,6} over100=[0-9]{1,6} own=[0-9]{1,7})$"
                 options:NSRegularExpressionSearch].location != NSNotFound) event = body;
        else if (body.length < 200 && [body rangeOfString:
                 @"^(video: file [0-9]{1,5}x[0-9]{1,5} [a-z0-9=. ]{1,80}"
                 @"|video: lighter ok=[01] [0-9]{1,5}x[0-9]{1,5} kb=[0-9]{1,9} to [0-9]{1,9} code=-?[0-9]{1,9}"
                 @"|video: paused, restarted reason=[A-Za-z0-9_.-]{1,60}"
                 @"|perf: main busy [0-9]{1,6} ms( own=[0-9]{1,6})? at [A-Za-z0-9_.]{1,90}( moving)?"
                 @"|tabs: (name at [0-9] was|label was|bar) [^\\[\\]]{1,100}"
                 @"|ui: colours once views=[0-9]{1,5} on=[01]|ui: briefcase x=-?[0-9]{1,5} y=-?[0-9]{1,5} bar=[0-9]{1,5} of=[0-9]{1,5}|ui: notices found=[0-9]{1,3}|ui: (gave way in|loop stopped at) [A-Za-z0-9_.]{1,90}"
                 @"|ui: solid [A-Za-z0-9_.]{1,90} [0-9]{1,4}x[0-9]{1,4} at [A-Za-z0-9_.]{1,90}"
                 @"|backup: videos=[0-9]{1,7} mb=[0-9]{1,7}"
                 @"|left groups: [A-Za-z0-9 ,.-]{1,90}"
                 @"|comments: (kept [0-9]{1,4}|failed [A-Za-z]{1,60})"
                 @"|app icon: (set|lost|failed [A-Za-z0-9._]{1,60} -?[0-9]{1,8}) [A-Za-z0-9_-]{1,40}"
                 @"|super: [a-z0-9]{1,8} set=[0-9]{1,2} picture=[01] (great|little)"
                 @"|ui: tabs moved from -?[0-9]{1,4} to [0-9]{1,4})$"
                 options:NSRegularExpressionSearch].location != NSNotFound) event = body;
        else if ([@[@"share: presented", @"share: left app", @"share: finished", @"share: back", @"share: closed by Zalỏ",
                     @"share: already gone", @"share: gave up", @"share: busy", @"share: cleared leftover", @"share: hid extra window",
                     @"catalog: photo sent", @"catalog: photo failed", @"broadcast: done", @"font: custom", @"font: downloaded",
                     @"ghost: on", @"backup: made", @"backup: staged", @"backup: locked=1", @"backup: locked=0", @"lock: opened", @"lock: added", @"ui: app wallpaper on"] containsObject:body]) event = body;
        // What held the touches after a share, and the zCloud account check: class
        // names and flags only. Without these an exported log could not explain either.
        else if (body.length < 420 && [body rangeOfString:
                 @"^(share: hid extra window [A-Za-z0-9_.]{1,90} key=[01]"
                 @"|share: touch goes to (-|[A-Za-z0-9_.]{1,90}\\(level -?[0-9]{1,8} key=[01]\\)>[A-Za-z0-9_.<]{1,300})"
                 @"|share: (closed|let touches through) [A-Za-z0-9_.]{1,90}"
                 @"|share: after top=[A-Za-z0-9_.]{1,90} views=[A-Za-z0-9_.,]{0,300}"
                 @"|record: kept [0-9]{1,3} separate parts|record: started by hand (film=[01]|heard nothing)"
                 @"|zcloud: (cloudkit=[01]|account check without cloudkit|apple key unavailable))$"
                 options:NSRegularExpressionSearch].location != NSNotFound) event = body;
        // What blinked: class names, sizes and moments. These were written for a while without
        // ever getting into an exported log.
        else if ([body hasPrefix:@"flick: "] && body.length < 420 && [body rangeOfString:
                 @"^flick: ((glass|wallpaper) (on and off|put back|two sizes) [0-9]{1,5}x[0-9]{1,5} in [A-Za-z0-9_.]{1,90} < [A-Za-z0-9_.()]{1,90} at [A-Za-z0-9_.-]{1,90} within [0-9.]{1,5} s"
                 @"|wallpaper film plays but is not drawn [0-9]{1,5}x[0-9]{1,5} picture=[01]"
                 @"|header (open|back) n=[0-9]{1,2} gap=[0-9]{1,5}( own=[0-9]{1,5})?( [0-9]{1,5}ms=[A-Za-z0-9]{1,30}){0,12})$"
                 options:NSRegularExpressionSearch].location != NSNotFound) event = body;
        // Wallpaper placement: class names and counts only.
        else if ([body hasPrefix:@"ui: cover "] && body.length < 160 &&
                 [body rangeOfString:@"^ui: cover (search|pushed|chat|screen|pinned|header|chatbar|extra|row)=[A-Za-z0-9_.]{1,90}( [a-z]+=[0-9]{1,4}){0,4}$"
                             options:NSRegularExpressionSearch].location != NSNotFound) event = body;
        else if ([body isEqualToString:@"ui: mirror ready"]) event = body;
        // Call sounds: whether iOS rings with the chosen song, and how late one started.
        else if ([body hasPrefix:@"style: system ring="] || [body hasPrefix:@"style: ready "] || [body hasPrefix:@"style: sound started after "]) event = body;
        // A call: its steps, and what a frozen one stands in. Names of code only; older
        // lines that carry the caller's name do not have this shape.
        else if (([body hasPrefix:@"call"] || [body hasPrefix:@"recording "] || [body hasPrefix:@"stream "] || [body hasPrefix:@"saved recording"] ||
                  [body hasPrefix:@"nothing captured"] || [body hasPrefix:@"ready, auto-record "]) && body.length < 3000 &&
                 [body rangeOfString:PVCallLine options:NSRegularExpressionSearch].location != NSNotFound) event = body;
        // Voice from a file: steps, seconds, sizes and Zalo's error codes only.
        else if (body.length < 90 && [body rangeOfString:
                 @"^(bank: (page opened|page ready|page not loaded|step [A-Za-z0-9._-]{1,60}|finished sent=[01] failed=-?[0-9]{1,3}|card sent as words)|net: background told, (call coming|was frozen|not kept awake)|film: (begins [0-9]{1,5}x[0-9]{1,5} as [0-9]{1,5}x[0-9]{1,5} own=[01]|cannot write code=-?[0-9]{1,8}|part refused code=-?[0-9]{1,8}|stopped frames=[0-9]{1,7} code=-?[0-9]{1,8}|part frames=[0-9]{1,7} small=[01] code=-?[0-9]{1,8}|joined parts=[0-9]{1,3} sound=[01] code=-?[0-9]{1,8})|photo: full (too large )?[0-9]{1,5}x[0-9]{1,5} (kb=[0-9]{1,7} )?most=[0-9]{1,9}( q=[0-9]{1,3} jxl=[01])?|sticker: (tapped|pressed|was covered cell=[A-Za-z0-9_.]{1,60})"
                 @"|send: type=-?[0-9]{1,6} ok=[01] code=-?[0-9]{1,12}|recall: voice play failed -?[0-9]{1,12}"
                 @"|recall: record (text|photo|video|voice|gif|sticker|card)|recall: (aside|media) (photo|video|voice|gif|sticker) (ok|kept|fetched)=[01]( by=(own|zalo|link|none|wait|push))?)$"
                 options:NSRegularExpressionSearch].location != NSNotFound) event = body;
        else if ([body hasPrefix:@"voice: "] && body.length < 200 &&
                 [body rangeOfString:PVVoiceLine
                             options:NSRegularExpressionSearch].location != NSNotFound) event = body;
        // What else was put into the app: file names of code.
        else if (body.length < 900 && [body rangeOfString:@"^mods:( [A-Za-z0-9_.-]{1,50}){1,16}$" options:NSRegularExpressionSearch].location != NSNotFound) event = body;
        // Where a crash happened: files and offsets only.
        else if ([body hasPrefix:@"crash: "] && body.length < 1800 &&
                 [body rangeOfString:@"^crash: (signal=[0-9]{1,3} type=[0-9]{1,3}|exception=[A-Za-z0-9_.-]{1,60}) at( [A-Za-z0-9_.?-]{1,40}\\+0x[0-9a-f]{1,16})*$"
                             options:NSRegularExpressionSearch].location != NSNotFound) event = body;
        // Compat layer (Zalo's extensions): only these exact shapes, counts and flags.
        else if (PVCompatLineOK(body)) event = body;
        else if ([body hasPrefix:@"zch: "]) event = [body containsString:@"(none)"] ? @"video: no source" : @"video: event";
        if (event.length) [safe appendFormat:@"%@ %@\n",when,event];
    }];
    if (safe.length > 150000) {
        NSRange cut = [safe rangeOfString:@"\n" options:0 range:NSMakeRange(safe.length-150000,150000)];
        if (cut.location != NSNotFound) [safe deleteCharactersInRange:NSMakeRange(0,NSMaxRange(cut))];
    }
    return safe.copy;
}

// What is left still told more than a fault needs: the hour of every notification for days, the
// folder number of this installation, the names of the tabs, that somebody reads unseen. Kept are
// the last twelve hours, the latest few lines about notifications (the counts below tell the
// rest), and no numbers of that kind.
static NSString *PVLessOfIt(NSString *safe) {
    static NSRegularExpression *mark, *group;
    static NSDateFormatter *read;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        mark = [NSRegularExpression regularExpressionWithPattern:@"[0-9A-Fa-f]{8}-(?:[0-9A-Fa-f]{4}-){3}[0-9A-Fa-f]{12}" options:0 error:nil];
        group = [NSRegularExpression regularExpressionWithPattern:@" grp=[A-Za-z0-9-]{1,40}" options:0 error:nil];
        read = [NSDateFormatter new];
        read.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        read.dateFormat = @"yyyy-MM-dd HH:mm:ss Z";
    });
    NSDate *from = [NSDate dateWithTimeIntervalSinceNow:-12 * 3600];
    NSMutableArray<NSString *> *kept = [NSMutableArray array];
    [safe enumerateLinesUsingBlock:^(NSString *line, BOOL *stop) {
        if (line.length > 25) {
            NSDate *at = [read dateFromString:[line substringToIndex:25]];
            if (at && [at compare:from] == NSOrderedAscending) return;
        }
        for (NSString *word in @[ @" ghost: on", @" tabs: " ]) if ([line containsString:word]) return;
        line = [group stringByReplacingMatchesInString:line options:0 range:NSMakeRange(0, line.length) withTemplate:@" grp=yes"];
        [kept addObject:[mark stringByReplacingMatchesInString:line options:0 range:NSMakeRange(0, line.length) withTemplate:@"<mã>"]];
    }];
    int left = 40;
    for (NSInteger i = (NSInteger)kept.count - 1; i >= 0; i--)
        if ([kept[i] containsString:@"extension] "] && left-- <= 0) [kept removeObjectAtIndex:i];
    return kept.count ? [[kept componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"] : @"";
}
