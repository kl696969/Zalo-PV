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
            @"|push held: why=-?[0-9]{1,6} words=[01] gid=[01]"
            @"|push: Zalo's extension ran out of time)$" options:0 error:nil];
    });
    return body.length < 260 && [re firstMatchInString:body options:0 range:NSMakeRange(0, body.length)] != nil;
}

static NSString *const PVCallLine =
    @"^(callguard: (call stuck main=[0-9]{1,4} s queue=[0-9]{1,4} s|call goes on again|call queue held up, not waiting for it|call queue answers again|(main|t[0-9]{1,3})[A-Za-z0-9_.+:$<>\\[\\]() ,~*&?-]+)"
    @"|call: note [a-z0-9 -]{1,40} code=-?[0-9]{1,20} calls=[0-9]{1,2} cat=[A-Za-z-]{1,24} mode=[A-Za-z-]{1,24} opts=[0-9]{1,6} out=[A-Za-z-]{1,24} other=[01]"
    @"|call: (coming|placing|answer|answered in [0-9]{1,6} ms|end|ended in [0-9]{1,6} ms|audio on|audio off|connected|over|engine=(main|queue|other))( rec=[01])?( app=[0-2])?"
    @"|call ended: mic parts [0-9]{1,4} \\(dropped [0-9]{1,12}\\), remote parts [0-9]{1,4} \\(dropped [0-9]{1,12}\\)"
    @"|recording (incoming|outgoing) call \\(unit seen: [01]\\)"
    @"|recording shorter than 1 s, discarded|nothing captured, no file saved|saved recording \\([0-9]{1,6} s\\)|ready, auto-record (on|off)"
    @"|stream [01]: (part [0-9]{1,4} at [0-9]{1,6} Hz|cannot create AAC part \\(-?[0-9]{1,12}\\) at [0-9]{1,6} Hz|client format refused \\(-?[0-9]{1,12}\\)|write failed \\(-?[0-9]{1,12}\\)))$";
static NSString *const PVVoiceLine =
    @"^voice: (converted (part=[0-9]{1,2}/[0-9]{1,2} )?sec=[0-9]{1,4} bytes=[0-9]{1,10}|queued|cancelled|sent again|upload path used"
    @"|asking on=[A-Za-z0-9_.()]{1,90}|lighter copy sec=[0-9]{1,4} bytes=[0-9]{1,10} placed=[01]|failed step=(item|send|again|closed)"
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
        else if (([body hasPrefix:@"tabs: hidden "] || [body hasPrefix:@"backup: restored "]) && body.length < 40) event = body;
        else if ([body hasPrefix:@"record: route="]) {
            NSString *route = [body substringFromIndex:14];
            if ([@[@"speaker", @"receiver", @"headphones", @"bluetooth", @"other"] containsObject:route]) event = body;
        }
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
        else if (body.length < 200 && [body rangeOfString:
                 @"^(video: file [0-9]{1,5}x[0-9]{1,5} [a-z0-9=. ]{1,80}"
                 @"|video: paused, restarted reason=[A-Za-z0-9_.-]{1,60}"
                 @"|perf: main busy [0-9]{1,6} ms at [A-Za-z0-9_.]{1,90}"
                 @"|tabs: (name at [0-9] was|label was|bar) [^\\[\\]]{1,100}"
                 @"|ui: tabs moved from -?[0-9]{1,4} to [0-9]{1,4})$"
                 options:NSRegularExpressionSearch].location != NSNotFound) event = body;
        else if ([@[@"share: presented", @"share: left app", @"share: finished", @"share: back", @"share: closed by Zalỏ",
                     @"share: already gone", @"share: gave up", @"share: busy", @"share: cleared leftover", @"share: hid extra window",
                     @"catalog: photo sent", @"catalog: photo failed", @"broadcast: done", @"font: custom", @"font: downloaded",
                     @"ghost: on", @"backup: made", @"backup: staged", @"ui: app wallpaper on"] containsObject:body]) event = body;
        // What held the touches after a share, and the zCloud account check: class
        // names and flags only. Without these an exported log could not explain either.
        else if (body.length < 420 && [body rangeOfString:
                 @"^(share: hid extra window [A-Za-z0-9_.]{1,90} key=[01]"
                 @"|share: touch goes to (-|[A-Za-z0-9_.]{1,90}\\(level -?[0-9]{1,8} key=[01]\\)>[A-Za-z0-9_.<]{1,300})"
                 @"|share: (closed|let touches through) [A-Za-z0-9_.]{1,90}"
                 @"|share: after top=[A-Za-z0-9_.]{1,90} views=[A-Za-z0-9_.,]{0,300}"
                 @"|record: kept [0-9]{1,3} separate parts"
                 @"|zcloud: (cloudkit=[01]|account check without cloudkit|apple key unavailable))$"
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
                 @"^(net: background told, (call coming|was frozen|not kept awake)|sticker: tapped"
                 @"|send: type=-?[0-9]{1,6} ok=[01] code=-?[0-9]{1,12}|recall: voice play failed -?[0-9]{1,12}"
                 @"|recall: record (text|photo|video|voice|gif|card)|recall: (aside|media) (photo|video|voice|gif) (ok|kept|fetched)=[01]( by=(own|zalo|link|none|wait|push))?)$"
                 options:NSRegularExpressionSearch].location != NSNotFound) event = body;
        else if ([body hasPrefix:@"voice: "] && body.length < 200 &&
                 [body rangeOfString:PVVoiceLine
                             options:NSRegularExpressionSearch].location != NSNotFound) event = body;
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
