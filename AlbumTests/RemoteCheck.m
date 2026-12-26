// Zalo PV — iOSVN (iosvn.com.vn)
// SPDX-License-Identifier: GPL-3.0-or-later
//
// PVRemote on its own: what is taken, what is thrown away, what is switched off. AlbumTests/remote.sh runs it.
#import "PVRemote.h"
#import "PVReset.h"
#import "PVRemoteKey.h"
static int bad, all;
#define CHECK(x) do { all++; if (!(x)) { bad++; printf("FAIL line %d: %s\n", __LINE__, #x); } } while (0)
static NSString *version = @"3.35.91";
NSString *PVVersion(void) { return version; }
void PVLog(NSString *fmt, ...) {}
static NSData *file(const char *name) { return [NSData dataWithContentsOfFile:[@(getenv("DIR")) stringByAppendingPathComponent:@(name)]]; }
static NSDate *day(NSString *s) { NSDateFormatter *f = [NSDateFormatter new]; f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]; f.dateFormat = @"yyyy-MM-dd HH:mm"; return [f dateFromString:[s stringByAppendingString:@" 12:00"]]; }
int main(void) {
    @autoreleasepool {
        NSString *key = PV_REMOTE_KEY;
        // Signature.
        NSDictionary *good = PVRemoteOpen(file("good.txt"), key);
        CHECK([good[@"so"] integerValue] == 7);
        CHECK(!PVRemoteOpen(file("changed.txt"), key));
        CHECK(!PVRemoteOpen(file("other.txt"), key));
        CHECK(!PVRemoteOpen(file("wrongapp.txt"), key));
        CHECK(!PVRemoteOpen(file("cut.txt"), key));
        CHECK(!PVRemoteOpen(file("junk.txt"), key));
        CHECK(!PVRemoteOpen(nil, key));
        CHECK(!PVRemoteOpen(file("good.txt"), @""));
        CHECK(!PVRemoteOpen([NSMutableData dataWithLength:600 * 1024], key));
        // The copy inside.
        CHECK(PVRemoteNumber() >= 1 && PVRemoteHelp().count >= 8);
        // Odd shapes are read as nothing.
        PVRemoteTake(@{ @"hoi_dap": @[ @1, @{ @"hoi": @5, @"dap": @"x" }, @{ @"hoi": @"a", @"dap": @"b" } ], @"tat": @"x", @"ban_moi": @[], @"thong_bao": @3, @"bao_loi": @[], @"mua": @{}, @"bieu_tuong": @1 });
        CHECK(PVRemoteHelp().count == 1 && !PVRemoteNewer() && !PVRemoteNotice() && !PVRemoteOff().count && !PVRemoteReportURL() && !PVRemoteSeason(NSDate.date) && PVRemoteIconShown(@"PV_Tet", NSDate.date));
        // Versions and links.
        PVRemoteTake(@{ @"ban_moi": @{ @"ban": @"3.35.91", @"moi": @[ @"a" ] } }); CHECK(!PVRemoteNewer());
        PVRemoteTake(@{ @"ban_moi": @{ @"ban": @"3.4.0" } }); CHECK(!PVRemoteNewer());
        PVRemoteTake(@{ @"ban_moi": @{ @"ban": @"3.35.100", @"moi": @[ @"a", @4 ], @"link": @"https://evil.example/x" } });
        CHECK([PVRemoteNewer()[@"moi"] count] == 1 && [[PVRemoteNewer()[@"link"] host] isEqual:@"github.com"]);
        for (NSString *no in @[ @"http://iosvn.com.vn/", @"https://iosvn.com.vn.evil.com/", @"https://eviliosvn.com.vn/", @"https://github.com/other/x", @"https://t.me/ioscrackvn2", @"https://a@iosvn.com.vn/", @"javascript:alert(1)", @"" ]) CHECK(!PVRemoteLink(no));
        for (NSString *yes in @[ @"https://iosvn.com.vn/a", @"https://v.iosvn.com.vn/bao-loi", @"https://github.com/iOSVNNews/Zalo-PV/releases", @"https://t.me/ioscrackvn" ]) CHECK(PVRemoteLink(yes));
        PVRemoteTake(@{ @"bao_loi": @"https://github.com/iOSVNNews/x" }); CHECK(!PVRemoteReportURL());
        PVRemoteTake(@{ @"bao_loi": @"https://v.iosvn.com.vn/bao-loi" }); CHECK(PVRemoteReportURL());
        // Dates, both kinds, a year that turns.
        PVRemoteTake(@{ @"mua": @[ @{ @"bo": @"13", @"tu": @"12-20", @"den": @"01-05" }, @{ @"bo": @"12", @"tu": @"2036-01-14", @"den": @"2036-02-07" }, @{ @"bo": @"99", @"tu": @"06-01", @"den": @"06-30" } ],
                        @"bieu_tuong": @[ @{ @"tep": @"PV_Tet", @"ten": @"Tết", @"tu": @"01-10", @"den": @"03-01" } ] });
        CHECK([PVRemoteSeason(day(@"2027-12-20")) isEqual:@"13"] && [PVRemoteSeason(day(@"2028-01-05")) isEqual:@"13"] && !PVRemoteSeason(day(@"2028-01-06")) && !PVRemoteSeason(day(@"2027-12-19")));
        CHECK([PVRemoteSeason(day(@"2036-02-07")) isEqual:@"12"] && !PVRemoteSeason(day(@"2037-02-07")) && !PVRemoteSeason(day(@"2027-06-10")));
        CHECK(PVRemoteIconShown(@"PV_Tet", day(@"2027-02-01")) && !PVRemoteIconShown(@"PV_Tet", day(@"2027-06-01")) && PVRemoteIconShown(@"PV_Neon", day(@"2027-06-01")) && [PVRemoteIconName(@"PV_Tet") isEqual:@"Tết"]);
        // Switched off: only what is known, only in the faulty versions, the person's own setting untouched.
        NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
        [d registerDefaults:@{ @"pvx.glass.header": @YES, @"pvads.block": @YES }];
        [d setBool:YES forKey:@"pvcr.enabled"]; [d setBool:YES forKey:@"pvx.ghost"]; [d setObject:@"5" forKey:@"pvx.faces"]; [d setBool:NO forKey:@"pvx.wall"];
        PVRemoteTake(@{ @"so": @9, @"tat": @[
            @{ @"khoa": @"pvx.glass.header", @"den": @"3.35.95", @"ly_do": @"lỗi" }, @{ @"khoa": @"pvcr.enabled", @"tu": @"3.35.90", @"den": @"3.35.91" }, @{ @"khoa": @"pvx.faces", @"den": @"3.35.91" },
            @{ @"khoa": @"pvads.block", @"den": @"3.35.90" }, @{ @"khoa": @"pvx.ghost", @"den": @"9.9.9" }, @{ @"khoa": @"pvx.super.off" }, @{ @"khoa": @"pvx.wall", @"den": @"3.35.91" }, @{ @"khoa": @"pvx.super.off", @"tu": @"3.36.0", @"den": @"3.37.0" } ] });
        CHECK(PVRemoteOff().count == 3 && ![PVRemoteOff()[0][@"xong"] boolValue]);          // wall was off anyway
        CHECK([d boolForKey:@"pvcr.enabled"]);
        PVRemoteStart();
        CHECK(![d boolForKey:@"pvx.glass.header"] && ![d boolForKey:@"pvcr.enabled"] && [[d stringForKey:@"pvx.faces"] isEqual:@"off"]);
        CHECK([d boolForKey:@"pvads.block"] && [d boolForKey:@"pvx.ghost"] && ![d boolForKey:@"pvx.super.off"]);
        NSArray *off = PVRemoteOff();
        CHECK(off.count == 3 && [off[0][@"xong"] boolValue] && [off[0][@"ly_do"] isEqual:@"lỗi"]);
        PVRemoteTake(@{ @"so": @10, @"tat": @[] });
        PVRemoteStart();
        CHECK([d boolForKey:@"pvx.glass.header"] && [d boolForKey:@"pvcr.enabled"] && [[d stringForKey:@"pvx.faces"] isEqual:@"5"] && !PVRemoteOff().count);
        // Back to the defaults and back again; what a person wrote, locked or keeps stays.
        [d setObject:@"tôi bận" forKey:@"pvar.away"]; [d setObject:@"x" forKey:@"pvlock.pin"]; [d setInteger:0 forKey:@"pvrc.days"]; [d setBool:YES forKey:@"pvu.hidelist"]; [d setBool:NO forKey:@"pvads.block"];
        CHECK(!PVResetCanUndo() && PVResetSettings() == 6);
        CHECK(![d boolForKey:@"pvcr.enabled"] && ![d boolForKey:@"pvx.ghost"] && ![d boolForKey:@"pvu.hidelist"] && [d boolForKey:@"pvads.block"] && ![d objectForKey:@"pvx.faces"]);
        CHECK([[d stringForKey:@"pvar.away"] isEqual:@"tôi bận"] && [[d stringForKey:@"pvlock.pin"] isEqual:@"x"] && [d objectForKey:@"pvrc.days"]);
        CHECK(PVResetCanUndo() && PVResetSettings() == 0 && PVResetCanUndo());      // a second time does not lose the way back
        [d setBool:YES forKey:@"pvx.blur"];
        PVResetUndo();
        CHECK([d boolForKey:@"pvcr.enabled"] && [d boolForKey:@"pvx.ghost"] && [d boolForKey:@"pvu.hidelist"] && ![d boolForKey:@"pvads.block"] && [[d stringForKey:@"pvx.faces"] isEqual:@"5"] && ![d boolForKey:@"pvx.blur"] && !PVResetCanUndo());
        printf("%s %d checks, %d failed\n", bad ? "FAIL" : "PASS", all, bad);
    }
    return bad != 0;
}
