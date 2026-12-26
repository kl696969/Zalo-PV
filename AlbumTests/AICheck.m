// SPDX-License-Identifier: GPL-3.0-or-later
//
// The AI assistant without a phone: what it asks, remembers and may send by itself; and which
// messages of an official account are advertisements. AlbumTests/remote.sh runs it.
#import "PVAICore.h"
#import "../ZaloCompat/PVPromo.h"
static int bad, all;
#define CHECK(x) do { all++; if (!(x)) { bad++; printf("FAIL line %d: %s\n", __LINE__, #x); } } while (0)
static NSDictionary *say(BOOL me, NSString *t) { return @{ @"me": @(me), @"text": t }; }
int main(void) {
    @autoreleasepool {
        // Services
        CHECK([PVAIPick(@"gemini", @[ @"gemini-2.5-flash", @"gemini-3.8-flash", @"gemini-3.8-flash-image", @"gemini-3.10-flash", @"gemini-4-pro" ]) isEqual:@"gemini-3.10-flash"]);
        CHECK([PVAIPick(@"gemini", @[ @"gemini-9-flash", @"gemini-flash-latest" ]) isEqual:@"gemini-flash-latest"]);
        CHECK([PVAIPick(@"openai", @[ @"gpt-4o-mini", @"gpt-5-mini", @"gpt-5-nano", @"gpt-5.4-mini", @"o4-mini" ]) isEqual:@"gpt-5.4-mini"]);
        CHECK([PVAIPick(@"claude", @[ @"claude-opus-9", @"claude-haiku-5-5", @"claude-haiku-4-5" ]) isEqual:@"claude-haiku-5-5"]);
        CHECK([PVAIPick(@"other", @[ @"llama" ]) isEqual:@"llama"] && !PVAIPick(@"openai", @[]));
        CHECK([PVAIModels(@{ @"data": @[ @{ @"id": @"models/gemini-x" }, @{ @"id": @3 }, @1, @{} ] }) isEqual:@[ @"gemini-x" ]] && !PVAIModels(nil).count);
        CHECK([PVAIBase(@" https://ai.nha.vn/v1/ ") isEqual:@"https://ai.nha.vn/v1"] && [PVAIBase(@"https://ai.nha.vn/v1/chat/completions") isEqual:@"https://ai.nha.vn/v1"]);
        for (NSString *b in @[ @"http://ai.nha.vn/v1", @"ai.nha.vn", @"https://a:b@nha.vn", @"https://localhost", @"", @"https://nha.vn/?k=1", @"file:///etc" ]) CHECK(!PVAIBase(b));
        CHECK(PVAIBody(@"claude", @"m", @"r", @"a")[@"system"] && PVAIBody(@"openai", @"m", @"r", @"a")[@"max_completion_tokens"] && PVAIBody(@"gemini", @"m", @"r", @"a")[@"max_tokens"]);
        for (NSString *s in @[ @"claude", @"openai", @"gemini" ]) CHECK([NSJSONSerialization isValidJSONObject:PVAIBody(s, @"m", @"r", @"a")]);

        // Answers
        NSDictionary *(^open)(id) = ^(id t) { return @{ @"choices": @[ @{ @"message": @{ @"content": t } } ] }; };
        CHECK([PVAIWords(open(@" \"Dạ còn ạ\" ")) isEqual:@"Dạ còn ạ"]);
        CHECK([PVAIWords(open(@"<think>x\ny</think>\nDạ **còn**")) isEqual:@"Dạ còn"]);
        CHECK([PVAIWords(open(@"```text\nDạ còn\n```")) isEqual:@"Dạ còn"]);
        CHECK([PVAIWords(@{ @"content": @[ @{ @"type": @"thinking", @"thinking": @"z" }, @{ @"type": @"text", @"text": @"Dạ" } ] }) isEqual:@"Dạ"]);
        CHECK(!PVAIWords(open(@"")) && !PVAIWords(open(NSNull.null)) && !PVAIWords(@{}) && !PVAIWords(@[]) && !PVAIWords(nil) && !PVAIWords(@{ @"choices": @[] }) && !PVAIWords(@{ @"choices": @[ @1 ] }));
        CHECK(PVAIDoesNotKnow(PVAINo) && PVAIDoesNotKnow(nil) && !PVAIDoesNotKnow(@"Dạ"));

        // Nothing invented goes out by itself
        NSString *own = @"Áo thun 350.000đ, quần 1,2tr. Giảm 10% từ 2 món. Ship 30k. STK 0123 456 789 VCB. Web shop.vn/ao";
        CHECK(PVAISafe(@"Dạ áo 350k ạ", own) && PVAISafe(@"Áo 350 nghìn, quần 1.200.000 đ, ship 30.000", own) && PVAISafe(@"Dạ còn 2 cái ạ, 8h shop mở", own));
        CHECK(!PVAISafe(@"Dạ áo 90 ạ", own) && !PVAISafe(@"Dạ áo 300k ạ", own) && !PVAISafe(@"Giảm 50% nhé", own) && PVAISafe(@"Giảm 10% nhé", own));
        CHECK(!PVAISafe(@"Chuyển khoản 999888777666", own) && PVAISafe(@"STK 0123456789", own));
        CHECK(!PVAISafe(@"Xem ở shopgia.com nhé", own) && PVAISafe(@"Xem ở shop.vn/ao nhé.", own));
        CHECK(!PVAISafe(@"Giá là [ghi giá]", own) && !PVAISafe(PVAINo, own) && !PVAISafe(@"", own));

        // Memory
        NSMutableArray *m = [NSMutableArray array];
        PVAIRemember(m, PVAIPair(@"Shop có ship tỉnh Nghệ An không?", @"Dạ có, 2 đến 3 ngày ạ", nil), @"1");
        PVAIRemember(m, PVAIPair(@"Bảo hành bao lâu vậy shop", @"Dạ bảo hành 12 tháng ạ", nil), @"2");
        PVAIRemember(m, PVAIPair(@"Áo có mấy màu", @"Dạ có đen và trắng", nil), @"3");
        CHECK(m.count == 3);
        CHECK([PVAIRecall(m, @"bao hanh bao lau", 3).firstObject[@"pair"][@"id"] isEqual:@"2"]);
        CHECK([PVAISame(m, @"shop ơi có ship tỉnh nghệ an ko ạ")[@"id"] isEqual:@"1"]);
        CHECK(!PVAISame(m, @"shop ơi có ship tỉnh hà giang ko") && !PVAISame(m, @"còn không shop") && !PVAIRecall(m, @"alo", 3).count && !PVAIRecall(m, @"", 3).count);
        PVAIRemember(m, PVAIPair(@"ao co may mau?", @"Dạ có thêm màu be", nil), @"9");
        CHECK(m.count == 3 && [m[0][@"a"] isEqual:@"Dạ có thêm màu be"] && [m[0][@"n"] intValue] == 2 && [m[0][@"id"] isEqual:@"3"]);
        CHECK([PVAIPair(@"giá áo", @"Chào Lan, áo 350k. Lanh thì 400k", @"Nguyễn Thị Lan")[@"a"] isEqual:@"Chào {tên}, áo 350k. Lanh thì 400k"]);
        CHECK(!PVAIPair(@"giao tới 0912 345 678 nhé", @"Dạ vâng ạ", nil) && !PVAIPair(@"giá áo", @"gửi vào a@b.vn", nil) && !PVAIPair(@"ok", @"Dạ vâng", nil) && !PVAIPair(nil, nil, nil));
        for (int i = 0; i < 600; i++) PVAIRemember(m, @{ @"q": [NSString stringWithFormat:@"câu số %d", i], @"a": @"x" }, @"z");
        CHECK(m.count == 500);

        // A conversation
        NSArray *talk = @[ say(NO, @"giá áo thun bao nhiêu"), say(YES, @"Dạ áo 350k nha bạn"), say(NO, @"màu nào"), say(NO, @"có màu đen không"), say(YES, @"Dạ có đủ màu ạ"), say(NO, @"ship mấy ngày"), say(NO, @"tới Huế") ];
        CHECK([PVAIQuestion(talk) isEqual:@"ship mấy ngày\ntới Huế"] && ![PVAIQuestion(@[ say(YES, @"x") ]) length] && PVAIPairsIn(talk, nil).count == 2);
        NSString *ask = PVAIAsk(talk, @"Lan", @"ship mấy ngày", @"2 ngày"), *rules = PVAIRules(@{ @"shop": own }, PVAIRecall(m, @"giá", 3), YES);
        CHECK([ask containsString:@"Tôi: Dạ áo 350k"] && [ask containsString:@"Khách: tới Huế"] && [ask containsString:@"2 ngày"]);
        CHECK([rules containsString:PVAINo] && [rules containsString:own] && ![PVAIRules(@{}, @[], NO) containsString:PVAINo]);

        // By itself
        NSMutableArray *times = [NSMutableArray array];
        for (int i = 0; i < 7; i++) [times addObject:@(1000 + i)];
        CHECK(PVAIMay(times, 7, 2000) && !PVAIMay(times, 200, 2000));
        [times addObject:@1500]; CHECK(!PVAIMay(times, 8, 2000) && PVAIMay(times, 8, 5200) && PVAIMay(nil, 0, 0));

        // Signing in
        CHECK([PVAICode(@"GET /xong?code=ab%2Fc&state=S1 HTTP/1.1\r\nHost: x", @"S1") isEqual:@"ab/c"]);
        for (NSString *r in @[ @"GET /xong?code=a&state=S2 HTTP/1.1", @"GET /xong?state=S1 HTTP/1.1", @"POST /xong?code=a&state=S1 HTTP/1.1", @"GET /?code=a&state=S1 HTTP/1.1", @"", @"GET" ]) CHECK(!PVAICode(r, @"S1"));
        CHECK(!PVAICode(@"GET /xong?code=a&state= HTTP/1.1", @""));
        unsigned char raw[] = { 0xfb, 0xff, 0xfe, 1 }; CHECK([PVAIWebSafe([NSData dataWithBytes:raw length:4]) isEqual:@"-__-AQ"]);

        // Official accounts
        for (NSString *t in @[ @"Hộp quà Giáng sinh đến rồi. Nhận ưu đãi 50% ngay hôm nay", @"FLASH SALE cuối năm, mua ngay", @"Đăng ký gói Premium để dùng thêm tính năng", @"Tặng bạn voucher 100k" ]) CHECK(PVIsAdText(t));
        for (NSString *t in @[ @"Mã OTP của bạn là 1234, ưu đãi không áp dụng", @"Đơn hàng của bạn đã giao, tặng bạn voucher", @"Lịch hẹn khám ngày mai", @"Xin chào", @"", @"Tiền điện tháng 12 của bạn" ]) CHECK(!PVIsAdText(t));
        CHECK(!PVIsAdText(nil));
        printf("AICheck: %d checks, %d failed\n", all, bad);
    }
    return bad != 0;
}
