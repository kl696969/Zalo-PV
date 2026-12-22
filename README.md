# iOSVN · Zalỏ

**Zalỏ** (tên trong ứng dụng: **Zalỏ Business**) là bản Zalo tùy chỉnh cho iPhone của iOSVN: một thư viện (`ZaloTweak/`, tệp `ZaloPV.dylib`) tiêm vào IPA Zalo gốc, thêm công cụ bán hàng, chống thu hồi, chặn quảng cáo, tải ảnh/video, ghi âm cuộc gọi, hình nền video và giao diện Liquid Glass của iOS 26.

Đây là bản không chính thức. Bản quyền © 2026 iOSVN ([iosvn.com.vn](https://iosvn.com.vn)), phát hành theo giấy phép **GNU GPL phiên bản 3**. Hỏi đáp, báo lỗi, bản mới: kênh Telegram [t.me/ioscrackvn](https://t.me/ioscrackvn).

## Tải và cài đặt

1. Tải tệp IPA ở mục [Releases](https://github.com/iOSVNNews/Zalo-PV/releases) mới nhất, đối chiếu SHA-256 ghi trong bản phát hành.
2. Ký lại IPA bằng chứng chỉ của bạn (chứng chỉ nên có ít nhất một App Group để thông báo chạy được).
3. Bản dùng mã gói gốc `vn.com.vng.zingalo` nên sẽ thay Zalo App Store. Hãy sao lưu tin nhắn trước khi cài.

Trên màn hình chính ứng dụng tên **Zalỏ**.

## Bản 3.35.48

Bản này có **hai tệp** cần thay cùng lúc: `ZaloPV.dylib` và `ZaloPVCompat.dylib` (tệp thứ hai chạy trong tiện ích thông báo).

- **Bớt thông báo trống chữ:** khi bạn đọc tin trên máy tính, máy chủ gửi thêm một gói để xoá thông báo cũ trên điện thoại. Gói này không có nội dung, nhưng bản ký lại vẫn hiện nó thành "Bạn có thông báo mới". Nay Zalỏ cho nó đến im lặng rồi gỡ đi.
- **Chống thu hồi khi đã tắt hẳn Zalo:** ảnh, video, tin thoại được tải ngay trong lúc thông báo hiện, nếu gói thông báo có kèm địa chỉ tệp. Tin mã hoá đầu cuối thì không tải được theo cách này. Video có thể chỉ còn ảnh bìa.
- Nếu Zalỏ bị văng, lần mở sau nhật ký ghi lại vị trí trong mã (không có tên hay nội dung). iOS có thể đưa báo cáo này trễ một chút.
- Trang tìm kiếm không còn đen khi không có kết quả; nút "+" ở Chuyển tài khoản có kính.

## Bản 3.35.47

- **Xuất nhật ký lỗi** ghi thêm chuyện gì xảy ra với âm thanh và camera khi rời Zalỏ lúc đang gọi (để tìm nguyên nhân lỗi "Loa của bạn bị lỗi" và biểu tượng cuộc gọi còn lại sau khi tắt). Không có tên, số hay nội dung; chưa thay đổi cách cuộc gọi hoạt động.

## Bản 3.35.46

- **Chống thu hồi giữ được tin thoại và video:** Zalỏ lấy tệp ngay khi tin tới (trước đây có lúc bỏ sót), và khi bộ tải của Zalo không trả lời thì tải thẳng từ địa chỉ trong tin. Tin thoại được lấy gần như tức thì. Nhận thêm video gửi dạng tệp.
- Tệp đang tải dở lúc đóng Zalo được tải tiếp ở lần mở sau; chạm vào tin đã thu hồi cũng thử tải lại.
- Video chỉ được giữ sẵn khi có Wi-Fi và không quá 40 MB (đổi trong **Chống thu hồi**). Không có Wi-Fi thì chỉ thử tải sau khi tin bị thu hồi, có thể không còn.
- **Xuất nhật ký lỗi** ghi lại từng thông báo tới (có chữ hay không) và cài đặt xem trước của iPhone. Không có tên hay nội dung.

## Bản 3.35.44

- **Sticker không còn khung kính:** sticker đơn, cụm nhiều sticker và ảnh không kèm chữ hiện trong suốt như Zalo gốc. Khi trả lời tin khác thì vẫn có bong bóng.
- **Bong bóng hết thò ra một bên:** kính vừa khít phần nội dung (ảnh, GIF, danh thiếp, thẻ cuộc gọi).
- **Thêm kính trong chat:** danh thiếp và hai nút dưới, "Sao chép số điện thoại", nút chia sẻ cạnh ảnh, số đếm khi thả tim, "Ảnh đã hết hạn", thanh "Người này chưa là bạn", 12 nút trong bảng "•••" (giữ màu của từng nút).
- **Gửi danh thiếp:** ô tìm kiếm còn một lớp kính, thanh gửi phía dưới có nền kính, bỏ ô vuông đen quanh nút gửi.
- **Trang Thông tin:** kính cho ba nút tròn và nhãn "Mới".
- **Đăng nhật ký:** bỏ khung kính đè lên ảnh nền, bỏ vòng tròn thừa sau nút "Aa", sửa nút "Với bạn bè"; trang chọn ảnh không còn nhìn xuyên xuống bài đang viết; "Ai được xem bài đăng này?" có hình nền và kính.
- **Trang cá nhân:** bỏ vòng đen quanh tim và quanh ảnh đại diện, ảnh bìa không còn bị kính làm mờ, bài viết không chạy lồng vào tên và đồng hồ, nút "Đăng bài" / "Nhắn tin" và viên nhạc bằng kính.
- **Lời mời kết bạn:** kính cho thanh "Đã nhận / Đã gửi", mọi dòng (dòng mới là kính xanh thay cho dải xanh đặc) và nút Từ chối / Đồng ý.

## Bản 3.35.43

- **Chống thu hồi ảnh, video, tin thoại và danh thiếp:** tin mới nhận được giữ sẵn tối đa 48 giờ (500 MB). Khi bị thu hồi, chạm vào dòng màu cam trong chat hoặc mở **Tin đã bị thu hồi** để xem, nghe, lưu vào Ảnh hoặc chia sẻ. Danh thiếp giữ tên và số điện thoại. Chọn tải sẵn **Tự động / Chỉ Wi-Fi / Không** trong trang Chống thu hồi.
- **Sửa cuộc gọi bấm nghe mà bên kia vẫn đổ chuông, và tin đến mà không báo:** khi Zalỏ xuống nền, kết nối nay được báo đúng trạng thái cho máy chủ. Trước đây tính năng giữ chạy nền che trạng thái này, nên khi iPhone tạm dừng ứng dụng thì tin và cuộc gọi đi vào một kết nối đã chết.
- **Giữ chạy nền** nay tắt sẵn cho đỡ tốn pin, vì thông báo qua Apple đã có tên và nội dung. Tự trả lời khi vắng vẫn tự giữ chạy nền khi bật.
- **Gửi ảnh, video nét nhất:** dùng mức cao nhất tài khoản được phép. Bản gốc là quyền của gói zCloud trả phí; ép gửi gốc khi không có gói làm ảnh kém hơn HD.
- **Xuất nhật ký lỗi** ghi thêm các bước gửi sticker và số thông báo đang có trên máy.

## Bản 3.35.42

- **Thông báo có tên và nội dung thật:** nhiều thông báo trước đây chỉ hiện "Bạn có thông báo mới" dù Zalo đã mở khoá được chữ, vì Zalo quyết định không hiện (thường do ứng dụng đang chạy nền đã nhận tin đó rồi). Nay Zalỏ dùng lại phần chữ đã mở khoá.
- Thông báo của chat đã tắt tiếng, tin đã đọc ở máy khác, tin đã thu hồi không còn hiện thành "Bạn có thông báo mới".
- Hai tin liền nhau trong một chat không còn bị nhầm là một.
- **Xuất nhật ký lỗi** ghi thêm số lần Zalo không hiện thông báo và mã lý do. Không có tên hay nội dung.

## Bản 3.35.41

- **Cuộc gọi không còn đứng ở "đang kết nối" / "đang kết thúc":** khi phần xử lý cuộc gọi của Zalo bị giữ lại, bấm Nghe hay Kết thúc chỉ chờ tối đa khoảng 1 giây rồi chạy tiếp, thay vì chờ mãi làm mọi nút đều đơ. Cuộc gọi bình thường không đổi gì. Nhật ký ghi lại lúc bị giữ và chỗ đang giữ.

## Bản 3.35.40

- **Xuất nhật ký lỗi** không còn trống trên máy để giờ 12 tiếng. Trên các máy đó giờ trong nhật ký có chữ "SA/CH", bộ lọc lúc xuất không nhận ra nên bỏ hết. Các dòng cũ đã ghi trên máy cũng đọc lại được, chỉ cần cài đè, không gỡ ứng dụng.

## Bản 3.35.39

- **Hết hai thông báo cho một tin:** khi Zalỏ đang chạy nền và đã hiện tin có tên, có chữ, thì dòng "Bạn có thông báo mới" (thông báo Zalo gửi qua Apple, bản ký lại không mở khoá được chữ) bị gộp đi. Khi ứng dụng đã tắt hẳn, dòng đó vẫn hiện như cũ để không lỡ tin.
- **Chặn quảng cáo** chặn cả thông báo zCloud, zStyle, Zalo Video… do Zalỏ tự hiện khi chạy nền, kèm dòng "Bạn có thông báo mới" của chính tin đó. Chat đã tắt thông báo cũng vậy.
- **Chống thu hồi** không còn lưu nhầm câu "Bạn có thông báo mới" làm nội dung tin.

## Bản 3.35.38

- **Xuất nhật ký lỗi** nay có đủ các bước của cuộc gọi (đổ chuông, bấm nghe, có tiếng, cúp máy), thời gian từng bước, chỗ đang kẹt nếu cuộc gọi bị đơ, và mã lỗi khi gửi giọng nói. Bản 3.35.35 đến 3.35.37 có ghi nhưng bộ lọc lúc xuất bỏ mất các dòng này. Không có tên, số điện thoại hay nội dung.
- Nhật ký vẫn đọc được khi ứng dụng bị tắt giữa chừng, và khi đầy thì giữ lại phần cũ thay vì xoá hết.

## Bản 3.35.37

- **Bảng thả cảm xúc** (hàng mặt cười, nút tim gạch) là kính. Trước đó Zalo xếp bảng này xong trước khi hiện lên nên phần kính bị bỏ qua.
- **My Documents:** đủ cả tab "Bộ sưu tập" trong viên kính, gạch chân tab đang chọn nằm gọn trong kính. Máy màn hình hẹp vẫn vuốt ngang được, chữ không lòi ra mép kính.
- **Trong tin nhắn:** dòng dung lượng file và câu được trả lời sáng lên cho dễ đọc.
- **Cài đặt của Zalo:** biểu tượng đầu dòng, chữ bên phải ("Đang bật", "Mọi người") và công tắc cũng đổi màu theo hình nền. Thẻ tài khoản ở "Tài khoản và bảo mật" có kính.

## Bản 3.35.36

- **Bấm nghe cuộc gọi đến bị đơ:** trong Zalo, nút nghe, nút tắt và cả lúc thoát ra màn hình chính đều đứng chờ một hàng đợi xử lý cuộc gọi, nên hàng đợi đó kẹt là không bấm được gì. Bản này gỡ những chỗ Zalỏ chen vào âm thanh đúng lúc nghe máy: nhạc chuông, nhạc chờ, chế độ giữ nền và ghi âm.
- **Ghi âm cuộc gọi** chỉ mở file sau khi cuộc gọi đã có tiếng khoảng 2 giây. Đoạn đầu được giữ sẵn trong bộ nhớ nên bản ghi vẫn đủ từ câu đầu tiên. Tắt ghi âm thì Zalỏ không đụng vào âm thanh cuộc gọi.
- Nếu cuộc gọi còn kẹt quá 4 giây, nhật ký ghi lại phần nào của máy đang chờ phần nào (không ghi tên, số hay nội dung).

## Bản 3.35.35

- **Gửi giọng nói từ video, nhạc:** mỗi tin giữ dưới 290 KB. Nhật ký cho thấy các file trên khoảng 320 KB đều bị từ chối khi tải lên. Clip dài hơn một phút rưỡi được chia thành nhiều tin nối nhau, bảng hỏi trước khi gửi ghi rõ số tin.
- **Thanh tab** khi ẩn bớt tab vẫn rộng như mặc định, các tab chia đều (iOS 26).
- Hai tab **"Ưu tiên / Khác"** trên danh sách chat là kính, không còn hai khối đen.

## Bản 3.35.34

- **Đổi tài khoản Zalo một chạm:** giữ lâu tab **Cá nhân**, hoặc dòng "Đổi tài khoản Zalo" trên cùng của Zalỏ Business. Bảng này dùng chức năng chuyển tài khoản có sẵn của Zalo, nên mỗi tài khoản đăng nhập một lần. Tin và cuộc gọi chỉ báo cho tài khoản đang dùng.
- **Gửi giọng nói từ video, nhạc:** clip ngắn không còn mất hộp hỏi "Gửi". File tạo ra đúng chuẩn thu âm của Zalo (44,1 kHz, 64 kbps). Nếu máy chủ từ chối, Zalỏ tự gửi lại một lần bằng bản nhẹ hơn và ghi mã lỗi vào nhật ký.
- **Chặn quảng cáo** thêm Media Box: dải "Báo Mới", video gợi ý, trang gợi ý, dòng Zalo Video và thông báo của chúng. Muốn bỏ luôn dòng Media Box: Riêng tư, "Ẩn hẳn mục Media Box".
- **Vuốt từ chat về danh sách:** hình nền chat không còn đen, thanh trên giữ nguyên tới khi vuốt xong, hết vòng kính trống cạnh nút QR.
- **Thả cảm xúc:** viên đếm tim giữ kính ngay, không phải vào lại chat. Bảng chọn cảm xúc, nút chuyển giọng nói thành chữ và "Đã nhận" cũng là kính.
- **Danh sách chat:** số 5+, dấu @ là kính trong, dòng đang chạm sáng lên thay cho mảng xanh.
- **Cài đặt:** tiêu đề nhóm đổi màu theo nền và bỏ viên kính thừa, dòng phụ dễ đọc hơn, thẻ tài khoản có kính. Trang Media Box có hình nền.

## Bản 3.35.33

- **"Ai được xem bài đăng này?"** và các trang toàn màn hình mở kiểu trượt lên có hình nền và kính như các trang khác.
- **Màu tự phối đều tay:** các dòng trong Cài đặt không còn dòng xanh đậm dòng xanh sáng, biểu tượng ở Cá nhân và dưới bài đăng cũng đổi theo nền, chữ xám ngả xanh dễ đọc hơn.
- **Trang cá nhân:** thanh trên che được chữ trôi qua bên dưới, ngày đăng là viên kính, hai nút sát nhau dùng chung một viên kính, bỏ vòng đen quanh biểu tượng tim, kính không còn làm méo ảnh đại diện.
- Nút tròn ở dòng "Liên hệ hỗ trợ" là kính.

## Bản 3.35.32

- **Dịch tin nhận được:** giữ tin nhắn, chọn **Dịch**. Bản dịch hiện trong một tấm từ dưới lên, có nút Chép, Nghe và đổi ngôn ngữ (25 thứ tiếng).
- **Dịch tin của mình trước khi gửi:** gõ xong bấm nút **Dịch sang…** ngay trên ô nhập, chữ trong ô đổi sang tiếng đã chọn. Bấm lần nữa để lấy lại câu gốc. Mỗi trò chuyện nhớ ngôn ngữ riêng.
- **Máy dịch** chọn lần đầu dùng: Google (câu cần dịch được gửi tới Google) hoặc iPhone tự dịch (chữ không rời máy, iOS 18 trở lên). Đổi lại trong Zalỏ Business, mục Dịch tin nhắn.

## Bản 3.35.31

- **Trò chuyện ẩn** có trang riêng trong Riêng tư, mở bằng Face ID hoặc mật mã iPhone. Trang này liệt kê người và nhóm đang ẩn, để mở trò chuyện hoặc bỏ ẩn.
- **Giấu hẳn khỏi tìm kiếm:** gõ tên, số điện thoại hay mã PIN đều không ra người đang ẩn, kể cả tin nhắn của họ. Muốn thấy lại thì bỏ ẩn hoặc tắt công tắc trong trang này.

## Bản 3.35.30

- **Trang kết quả tìm kiếm:** hết nền đen lúc vừa gõ. Dòng tiêu đề, "Link", "File", "Kết bạn", nút gọi và hàng "Của tôi / Khám phá" đều có kính.
- **Nút cam trong chat** mở một tấm có ô lớn thay cho danh sách chữ. **Gửi giọng nói** sửa lỗi bảng chọn bị ép còn một dòng trên iOS 26.
- **Cuộc gọi từ trò chuyện ẩn** không hiện gì khi Zalỏ đang chạy. Khi Zalỏ đã tắt, iOS bắt buộc báo cuộc gọi, nên Zalỏ báo và kết thúc cùng lúc.

## Bản 3.35.29

- **Gửi giọng nói** dễ tìm hơn: đứng đầu menu của nút cam trong chat, và thành ô lớn trong menu Zalỏ Business khi đang mở chat. Chọn video hoặc tệp âm thanh, Zalỏ lấy tiếng gửi thành tin thoại.

## Bản 3.35.28

- **Không lưu lịch sử tìm kiếm:** bật trong Riêng tư. Tìm gì cũng không ghi lại, và ẩn cả những mục đã tìm trước đó.
- **Tắt kính lúp đỏ:** kính lúp đỏ là dấu Zalo báo có tin mới ở trò chuyện ẩn. Bật mục này thì nó giữ màu bình thường.
- **Im lặng với trò chuyện ẩn:** hai công tắc riêng cho tin nhắn (không thông báo, không kêu) và cuộc gọi (không đổ chuông, không hiện màn hình gọi). Tin và cuộc gọi nhỡ vẫn nằm trong trò chuyện ẩn. Thông báo khi ở nền của Zalỏ cũng thôi hiện tên và nội dung của trò chuyện ẩn.
- **Làm tối nền bằng thanh kéo** từ Tắt tới 90%, có ảnh xem thử và đổi ngay khi kéo. Thay cho hai công tắc cũ.
- **Thêm kính:** ba nút khi vuốt ngang (Thêm, Xóa, Chưa đọc), số tin chưa đọc màu xám, chuông tắt tiếng, ghim, chân ô trạng thái, nút Nhạc/Album khi đăng bài, ô Chụp ảnh.
- **Sửa giao diện Zalỏ:** các thẻ không còn tràn sát mép màn hình, dòng ghi chú xuống hàng đầy đủ, biểu tượng ở lưới Bán hàng thẳng hàng.
- **Sửa nền:** hết nháy đen khi gõ trong tìm kiếm Cài đặt, nền ở tab Danh bạ đi theo màn hình ngay khi đổi tab, danh sách mờ dần ở mép trên và dưới.

## Bản 3.35.27

- **Menu Zalỏ Business làm lại:** sáu ô bật tắt lớn ở trên cùng, mục Bán hàng thành lưới biểu tượng, phần còn lại chia nhóm ngắn với chữ to và màu riêng cho từng loại.
- Trang "Riêng tư & giao diện" tách làm hai: **Hình nền và kính**, **Riêng tư**. Chỉ hiện mục đang dùng được.
- Các trang của Zalỏ dùng một tấm kính cho mỗi nhóm trên nền làm mờ, dễ đọc hơn trên ảnh nền rối.

## Bản 3.35.26

- **Nút cam bán hàng trong chat** tự dịch lên trên ô nhập khi mở bàn phím, bảng "•••" hoặc thanh trả lời tin, rồi về chỗ cũ khi đóng.
- **Thêm kính:** bảng "•••" (Vị trí, Tài liệu, Nhắc hẹn…), thanh trích dẫn khi trả lời, ba nút tròn và hàng "Ảnh, file, link" ở trang Thông tin.
- Nút tim cạnh tin nhắn: bỏ phần nền và bóng vẽ sẵn còn sót dưới kính.

## Bản 3.35.25

- **Tự phối màu theo ảnh nền:** biểu tượng xanh, biểu tượng xám và chữ nhỏ tự đổi sang màu nổi trên nền đang dùng, kể cả thanh tab. Bật/tắt ở Hình nền và kính.
- **Thêm kính:** nút tim, nút chia sẻ và cảm xúc cạnh tin nhắn, nút lọc và các hàng ở Danh bạ, bảng trượt từ dưới lên, nút "Chỉnh sửa" ở trang thông tin. Bỏ đường kẻ giữa các hàng kính và kính ở dòng tiêu đề nhóm.
- **Sửa kính:** cụm tìm kiếm khi cuộn và khi tìm trong Cài đặt, hàng đen lẫn giữa các hàng kính, chữ tin nhắn lọt qua thanh ghim. Nền sáng không đặt ảnh thì giữ giao diện gốc của Zalo.
- **Tự trả lời khi vắng** giữ kết nối khi Zalỏ ở nền. Lúc bật chọn được "Chỉ khi tôi không mở Zalo" hoặc "Mọi lúc". Không vuốt tắt ứng dụng; tốn pin hơn và bạn bè có thể thấy bạn đang hoạt động.

## Bản 3.35.24

- **Nhạc chuông đến** đã chọn được đăng ký với iPhone, để đổ chuông cả khi Zalỏ ở nền và khi khoá máy (30 giây đầu của bài). **Nhạc chờ** phát ngay, không nhường chỗ cho lúc im lặng.
- **Khôi phục zCloud bằng Apple** không còn làm văng ứng dụng; xem giới hạn ở mục [Khôi phục zCloud](#khôi-phục-zcloud).
- **Kính cụm tìm kiếm** giữ nguyên khi kéo danh sách, đổi tab và khi Zalo đổi chữ gợi ý.
- **Nhẹ hơn:** đọc kho tin chống thu hồi song song lúc mở ứng dụng, bớt việc trên mỗi khung hình khi cuộn, gõ và đổi màn; cho phép hiệu ứng 120 Hz trên iPhone có màn hình ProMotion.
- **Viên báo ghi âm** nhỏ gọn; biểu tượng trong menu Zalỏ Business cùng một kiểu và một cỡ.
- Khôi phục sao lưu xoá nhật ký SQLite cũ cạnh cơ sở dữ liệu; ghi âm vẫn giữ từng phía nếu ghép tệp lỗi.

## Tính năng

Hầu hết tính năng bật/tắt được trong menu **Zalỏ Business**.

**Mở menu:** nút bánh răng nhỏ ở tab Cá nhân, thẻ "Zalỏ Business" đầu màn Cài đặt của Zalo, giữ lâu thanh tab, hoặc chạm 2 lần bằng 3 ngón. Trong khung chat có nút cặp hồ sơ nhỏ để gửi mẫu và lưu khách.

### Bán hàng
- **Sổ khách:** tên, số điện thoại, nhãn, ghi chú, đơn hàng, lịch hẹn có nhắc; lưu người đang chat vào sổ; xuất/nhập sao lưu.
- **Mẫu trả lời nhanh** có `{tên}`, gửi nhanh hoặc chèn vào ô chat.
- **Danh mục sản phẩm** (ảnh, giá, mô tả) gửi vào chat, **gửi tin theo nhãn** (tối đa 30 người mỗi lượt, cách nhau 6–12 giây), **giờ làm việc** cho tự trả lời, **thống kê bán hàng**.
- **Tự trả lời khi vắng:** trả lời tin 1-1 khi Zalo chạy nền (hoặc mọi lúc, tuỳ chọn), theo từ khoá hoặc tin vắng mặt, mỗi người một lần trong khoảng chờ.

### Tin nhắn và nội dung
- **Chống thu hồi:** giữ bản sao tin nhận; khi người gửi thu hồi, nội dung gốc hiện ngay trong bong bóng chat (màu cam) và được lưu vào danh sách riêng.
- **Chặn quảng cáo:** tin "Được tài trợ" ở danh sách chat, quảng cáo Nhật ký, Story quảng cáo, banner khuyến mãi, quảng cáo kênh Video.
- **Tải Story, ảnh, video:** nút ⬇︎ trên màn xem toàn màn hình và trên Zalo Video; mở nút Lưu có sẵn của Zalo cho Story/Nhật ký của người khác.
- **Gửi ảnh, video nguyên độ phân giải**, **mở link bằng Safari**, **xem Story ẩn danh**.
- **Gửi video hoặc âm thanh thành tin thoại** (tối đa 5 phút đầu, hỏi trước khi gửi).

### Cuộc gọi
- **Ghi âm cuộc gọi:** tự ghi khi cuộc gọi kết nối, có 2 tiếng bíp báo cho đầu bên kia; nghe lại (phát, tạm dừng, tua 10 giây), chia sẻ, vuốt để xoá.
- **Phong cách cuộc gọi trên máy này:** ảnh/video nền khi đổ chuông và khi kết nối, nhạc chuông (cả khi ứng dụng ở nền), nhạc chờ, thẻ cá nhân.

### Giao diện
- **Liquid Glass của iOS 26:** thanh tab kính, dải kính trên thanh tiêu đề chat, viên kính sau các nút trên thanh tiêu đề, bong bóng tin nhắn kính, kính ô nhập tin nhắn. Ý tưởng từ ZaloLiquidGlass của LSNguyen; mã trong Zalỏ được viết riêng (`PVGlass.m`).
- **Hình nền ảnh hoặc video** cho toàn ứng dụng và cho khung chat, có làm dịu nền.
- **Phông chữ và cỡ chữ** (Google Fonts có tiếng Việt, hoặc tệp .ttf/.otf của bạn), **màu nhấn**, **tự phối màu biểu tượng** theo ảnh nền.
- **Riêng tư:** chế độ ẩn (Ghost Mode), che màn hình trong trình chuyển ứng dụng, hỏi trước khi gọi, ẩn tab Danh bạ/Khám phá/Nhật ký.

### Sao lưu
- **Sao lưu và khôi phục** tin nhắn, ảnh, video và cài đặt của Zalo thành một tệp .zip, lưu vào Tệp, iCloud Drive hoặc nơi khác. Từ iOS 26 việc sao lưu vẫn chạy khi bạn thoát Zalỏ.

### Khôi phục zCloud
Khoá bảo vệ lưu bằng Apple nằm trong iCloud Keychain của riêng VNG, chỉ Zalo tải từ App Store đọc được. Trên bản ký lại, hãy khôi phục bằng **mã bảo vệ** hoặc **Google Drive**. Nếu chưa có mã, mở Zalo gốc để tạo hoặc đổi mã trước khi chuyển sang Zalỏ.

**Lưu ý:** tự trả lời, gửi tin theo nhãn, chống thu hồi và xem Story ẩn danh có thể trái điều khoản sử dụng của Zalo; bạn tự chịu rủi ro với tài khoản của mình. Chỉ ghi âm cuộc gọi khi các bên đồng ý. Kho mã không chứa mã nguồn của Zalo.

## Thông báo và chia sẻ tệp trên bản cài lại (ZaloCompat)

Tin nhắn Zalo được mã hoá đầu cuối: phần xử lý thông báo của Zalo (NotificationServiceExtension) giải mã bằng khoá lưu trong App Group và keychain dùng chung. Bản cài lại mất các nhóm này nên thông báo bị mất, phần chia sẻ tệp vào Zalo cũng lỗi. `ZaloCompat/` (`ZaloPVCompat.dylib`) được gắn vào Zalỏ **và mọi extension**, chuyển App Group, NSUserDefaults nhóm và keychain sang nhóm mà chứng chỉ ký cấp. Cần chứng chỉ có ít nhất một App Group.

Nguồn gốc: lớp tương thích lấy từ [zxPluginsInject](https://github.com/asdfzxcvbn/zxPluginsInject) (asdfzxcvbn) qua Facebook PV (GPL-3.0), iOSVN chỉnh cho Zalo.

## Build

Cần [Theos](https://theos.dev). Trong `ZaloTweak/` chạy `make FINALPACKAGE=1` để có `ZaloPV.dylib`, trong `ZaloCompat/` để có `ZaloPVCompat.dylib`; đóng gói bằng `Packaging/build-ipa.sh`. GitHub Actions build hai thư viện này và chạy thử trên trình giả lập. Chi tiết kỹ thuật (các lớp/hàm Zalo được hook) ở [`ZaloTweak/README.md`](ZaloTweak/README.md). Tên tệp `ZaloPV.dylib`, `ZaloPVCompat.dylib` và tên kho mã giữ nguyên để không làm hỏng đường nạp thư viện.

## Giấy phép và bản quyền

Bản quyền © 2026 iOSVN ([iosvn.com.vn](https://iosvn.com.vn)) — nhóm phát triển iOSVNNews.

Chương trình này là phần mềm tự do: bạn có thể phân phối lại và/hoặc sửa đổi theo các điều khoản của **Giấy phép Công cộng GNU (GNU General Public License) phiên bản 3** do Free Software Foundation công bố, hoặc (tuỳ bạn chọn) bất kỳ phiên bản nào mới hơn.

Chương trình được phân phối với hy vọng sẽ hữu ích nhưng **KHÔNG CÓ BẤT KỲ BẢO ĐẢM NÀO**, kể cả bảo đảm ngầm định về khả năng thương mại hay sự phù hợp cho một mục đích cụ thể. Xem toàn văn giấy phép (tiếng Anh, bản có giá trị pháp lý) trong tệp [`LICENSE`](LICENSE) hoặc tại <https://www.gnu.org/licenses/gpl-3.0.html>.

Tóm tắt nghĩa vụ khi dùng lại mã:

- Giữ nguyên thông báo bản quyền và giấy phép này trong mã nguồn.
- Bản phân phối (kể cả IPA/dylib đã sửa) phải kèm hoặc công khai **mã nguồn đầy đủ** theo cùng giấy phép GPLv3.
- Ghi rõ bạn đã thay đổi những gì và khi nào.

**Mã của bên thứ ba:**

- Cách chống thu hồi tham khảo hướng tiếp cận của ZaloTool (BVN); không sao chép mã.
- `ZaloCompat/` (App Group, NSUserDefaults nhóm, keychain) lấy từ zxPluginsInject (asdfzxcvbn) qua Facebook PV (GPL-3.0), iOSVN chỉnh cho Zalo.
- Đổi video TS sang MP4 dùng FFmpeg 7.1.6 (LGPL 2.1, chỉ demuxer mpegts / muxer mp4, không mạng), mã nguồn: https://github.com/FFmpeg/FFmpeg/tree/bfc1195a2bc9b3d88cd4d1fddfb23193a6ef08ee
- Chuyển hướng hàm C (`PVRebind.c`) do iOSVN tự viết, không dùng thư viện ngoài.

**Thương hiệu:** Zalo là thương hiệu của Công ty Cổ phần VNG. Dự án này độc lập, không liên kết, không được VNG tài trợ hay xác nhận.
