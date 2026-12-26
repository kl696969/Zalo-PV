// Zalo PV — iOSVN (iosvn.com.vn)
// SPDX-License-Identifier: GPL-3.0-or-later
//
// PVComments against a pretend Zalo: pages of ten, newest first asked for, older ones after. AlbumTests/remote.sh runs it.
#import "PVComments.h"
static int bad, all;
#define CHECK(x) do { all++; if (!(x)) { bad++; printf("FAIL line %d: %s\n", __LINE__, #x); } } while (0)
void PVLog(NSString *fmt, ...) {}
@interface CommentEntity : NSObject
@property (nonatomic, strong) NSString *commentid, *comment, *kcomment;
@property (nonatomic, strong) NSDate *createdate;
@end
@implementation CommentEntity
@end
@interface SocialDataParser : NSObject
@end
@implementation SocialDataParser
+ (id)parseCommentDictionary:(NSDictionary *)d atIndex:(long long)i numTotal:(long long)n {
    CommentEntity *e = [CommentEntity new];
    e.commentid = d[@"cid"]; e.comment = e.kcomment = d[@"con"]; e.createdate = [NSDate dateWithTimeIntervalSince1970:[d[@"tim"] doubleValue]];
    PVCommentsParsed(e, d);                       // what the hook does
    return e;
}
@end
static NSMutableArray *server;                    // oldest first
static NSDictionary *say(int n) { return @{ @"cid": [NSString stringWithFormat:@"%d", n], @"con": [NSString stringWithFormat:@"câu %d", n], @"tim": @(1000 + n * 10) }; }
static NSDictionary *page(NSString *post, NSString *last) {
    NSUInteger to = server.count;
    if (last.length) for (NSUInteger i = 0; i < server.count; i++) if ([server[i][@"tim"] doubleValue] >= 1000 + last.intValue * 10) { to = i; break; }
    NSUInteger from = to > 10 ? to - 10 : 0;
    NSMutableArray *list = [NSMutableArray array];
    for (NSUInteger i = from; i < to; i++) [list addObject:[SocialDataParser parseCommentDictionary:server[i] atIndex:0 numTotal:0]];
    __block NSDictionary *got = nil;
    PVCommentsPage(post, last, ^(NSDictionary *r) { got = r; })(@{ @"resultParsedComment": list, @"resultLastComment": from ? server[from][@"cid"] : @"-1", @"resultNumTotal": @(server.count), @"resultNumReceived": @(list.count) });
    return got;
}
static NSString *ids(NSDictionary *r) { return [[r[@"resultParsedComment"] valueForKey:@"commentid"] componentsJoinedByString:@","]; }
static void drop(int n) { for (NSDictionary *d in server.copy) if ([d[@"cid"] intValue] == n) [server removeObject:d]; }
int main(void) {
    @autoreleasepool {
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:PVCommentsKey];
        server = [NSMutableArray array];
        for (int i = 1; i <= 25; i++) [server addObject:say(i)];
        CHECK([ids(page(@"a", @"")) isEqual:@"16,17,18,19,20,21,22,23,24,25"]);
        CHECK([ids(page(@"a", @"16")) isEqual:@"6,7,8,9,10,11,12,13,14,15"]);
        // One taken back in the middle, one the very newest, one on the older page.
        drop(20); drop(25); drop(9);
        NSDictionary *r = page(@"a", @"");
        CHECK([ids(r) isEqual:@"14,15,16,17,18,19,20,21,22,23,24,25"]);
        CHECK([[r[@"resultParsedComment"][6] comment] hasPrefix:@"câu 20"] && [[r[@"resultParsedComment"][6] comment] containsString:@"đã bị xoá"] && [[r[@"resultParsedComment"][5] comment] isEqual:@"câu 19"]);
        CHECK([r[@"resultNumTotal"] intValue] == 24 && [r[@"resultLastComment"] isEqual:@"14"] && [r[@"resultNumReceived"] intValue] == 10);
        CHECK([ids(page(@"a", @"14")) isEqual:@"3,4,5,6,7,8,9,10,11,12,13"]);
        CHECK([ids(page(@"a", @"3")) isEqual:@"1,2"]);                   // never seen before, nothing made up
        CHECK([ids(page(@"a", @"")) isEqual:@"14,15,16,17,18,19,20,21,22,23,24,25"]);      // still there the next time, once each
        // Another post is its own.
        CHECK([ids(page(@"b", @"")) isEqual:@"13,14,15,16,17,18,19,21,22,23,24"] || [ids(page(@"b", @"")) isEqual:@"14,15,16,17,18,19,21,22,23,24"]);
        // Removed by the person: stays away.
        PVCommentsForget(@"20"); drop(18); PVCommentsForget([SocialDataParser parseCommentDictionary:say(18) atIndex:0 numTotal:0]);
        CHECK([ids(page(@"a", @"")) isEqual:@"13,14,15,16,17,19,21,22,23,24,25"]);
        // Back again on the server (hidden for a while): an ordinary one.
        [server addObject:say(25)];
        r = page(@"a", @"");
        CHECK([[[r[@"resultParsedComment"] lastObject] comment] isEqual:@"câu 25"] && [ids(r) hasSuffix:@"24,25"]);
        // All of them gone.
        [server removeAllObjects];
        CHECK([page(@"a", @"")[@"resultParsedComment"] count] == 23);
        CHECK([page(@"c", @"")[@"resultParsedComment"] count] == 0);
        // Strange answers go through as they are.
        __block id got = @1;
        PVCommentsPage(@"a", nil, ^(NSDictionary *x) { got = x; })(nil); CHECK(got == nil);
        PVCommentsPage(@"a", nil, ^(NSDictionary *x) { got = x; })(@{ @"resultParsedComment": @[ @5, @"x" ] }); CHECK([got[@"resultParsedComment"] count] == 2);
        PVCommentsPage(@"a", nil, ^(NSDictionary *x) { got = x; })((id)@"lỗi"); CHECK([got isEqual:@"lỗi"]);
        CHECK(PVCommentsPage(@"a", nil, nil) == nil);
        [NSUserDefaults.standardUserDefaults setBool:NO forKey:PVCommentsKey];
        CHECK([page(@"a", @"")[@"resultParsedComment"] count] == 0);
        printf("%s %d checks, %d failed\n", bad ? "FAIL" : "PASS", all, bad);
    }
    return bad != 0;
}
