// SPDX-License-Identifier: GPL-3.0-or-later
//
// Which automatic answer a message gets, and which names on Google Drive are taken. AlbumTests/remote.sh runs it.
#import "PVReplyCore.h"
#import "PVDriveCore.h"
static int bad, all;
#define CHECK(x) do { all++; if (!(x)) { bad++; printf("FAIL line %d: %s\n", __LINE__, #x); } } while (0)
static NSString *say(NSArray *rules, NSString *text) { return PVReplyFind(rules, text)[@"text"]; }
int main(void) {
    @autoreleasepool {
        NSArray *old = @[ @{ @"keywords": @"giá, bao nhiêu, bn", @"text": @"A" }, @{ @"keywords": @"ship, phí giao", @"text": @"B" } ];   // as written by earlier builds
        CHECK([say(old, @"Shop ơi áo này GIA sao?") isEqual:@"A"]);
        CHECK([say(old, @"phi giao bao nhiêu") isEqual:@"A"]);           // the longer keyword
        CHECK(!say(old, @"giáo viên"));                                   // whole words only
        CHECK(!say(old, @"") && !say(old, nil) && !say(old, @"!!!") && !say(nil, @"giá") && !say(@[ @"x", @3 ], @"giá"));
        NSArray *r = @[ @{ @"keywords": @"menu", @"text": @"contains" }, @{ @"keywords": @"menu", @"text": @"whole", @"match": @1 }, @{ @"keywords": @"menu", @"text": @"starts", @"match": @2 } ];
        CHECK([say(r, @"Menu") isEqual:@"whole"]);
        CHECK([say(r, @"menu hôm nay") isEqual:@"starts"]);
        CHECK([say(r, @"cho xem menu") isEqual:@"contains"]);
        CHECK(!say(@[ r[1] ], @"menu hôm nay") && !say(@[ r[2] ], @"cho xem menu") && !say(@[ r[2] ], @"menus"));
        CHECK(!say(@[ @{ @"keywords": @"menu", @"text": @"x", @"off": @YES } ], @"menu"));
        CHECK(!PVReplyFind(@[ @{ @"keywords": @"menu", @"text": @"" } ], @"menu"));                       // nothing to send
        CHECK(PVReplyFind(@[ @{ @"keywords": @"menu", @"text": @"", @"files": @[ @{ @"id": @"1" } ] } ], @"menu"));
        CHECK(!PVReplyFind(@[ @{ @"keywords": @" ,;", @"text": @"x" } ], @"a b"));
        CHECK(PVReplyFiles(@{ @"files": @"x" }).count == 0 && PVReplyFiles(@{ @"files": @[ @1, @{} ] }).count == 1 && PVReplyFiles(nil).count == 0);

        for (NSString *p in @[ @"123/456/mp4/789.mp4", @"123/g9/amr/1.amr", @"Files/abc123/Báo giá tháng 12 (1).pdf" ]) CHECK([PVDrivePath(PVDriveName(p), @"123") isEqual:p]);
        CHECK([PVDriveName(@"a/b?>c") rangeOfString:@"/"].location == NSNotFound);
        for (NSString *p in @[ @"124/456/mp4/789.mp4", @"../123/456/mp4", @"123/../mp4/7.mp4", @"/123/456/mp4/7.mp4", @"123/456/mp4", @"123/456/mp4/x/7.mp4", @"Files/a/metadata.plist", @"Files/a/.x",
                               @"Files/x", @"Files/../../x", @"PVBusiness/a/b/c", @"123//mp4/7.mp4", @"123/a\\b/mp4/7.mp4" ]) CHECK(!PVDrivePath(PVDriveName(p), @"123"));
        CHECK(!PVDrivePath(@"zalopv1_", @"123") && !PVDrivePath(@"zalopv1_%%%", @"123") && !PVDrivePath(@"photo.zip", @"123") && !PVDrivePath((id)@5, @"123") && !PVDrivePath(PVDriveName(@"Files/a/b"), @""));
        CHECK(!PVDriveName(@"") && !PVDriveName([@"" stringByPaddingToLength:700 withString:@"x" startingAtIndex:0]));
        CHECK([PVDriveKind(@"a/7.MP4") isEqual:@"video"] && [PVDriveKind(@"a/7.amr") isEqual:@"voice"] && !PVDriveKind(@"a/7.jpg") && !PVDriveKind(@"a"));
        printf("%d checks, %d failed\n", all, bad);
    }
    return bad != 0;
}
