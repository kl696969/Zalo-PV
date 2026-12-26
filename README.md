# iOSVN · Zalỏ

**Zalỏ** (tên trong ứng dụng: **Zalỏ Business**) là bản Zalo tùy chỉnh cho iPhone của iOSVN: một thư viện (`ZaloTweak/`, tệp `ZaloPV.dylib`) tiêm vào IPA Zalo gốc, thêm công cụ bán hàng, chống thu hồi, chặn quảng cáo, tải ảnh/video, ghi âm cuộc gọi, hình nền video và giao diện Liquid Glass của iOS 26.

Đây là bản không chính thức. Bản quyền © 2026 iOSVN ([iosvn.com.vn](https://iosvn.com.vn)), phát hành theo giấy phép **GNU GPL phiên bản 3**. Hỏi đáp, báo lỗi, bản mới: kênh Telegram [t.me/ioscrackvn](https://t.me/ioscrackvn).

## Tải và cài đặt

1. Tải tệp IPA ở mục [Releases](https://github.com/iOSVNNews/Zalo-PV/releases) mới nhất, đối chiếu SHA-256 ghi trong bản phát hành.
2. Ký lại IPA bằng chứng chỉ của bạn (chứng chỉ nên có ít nhất một App Group để thông báo chạy được).
3. Bản dùng mã gói gốc `vn.com.vng.zingalo` nên sẽ thay Zalo App Store. Hãy sao lưu tin nhắn trước khi cài.

Trên màn hình chính ứng dụng tên **Zalỏ**.

Trong cùng bản phát hành còn có:

- **`.deb`** cho máy đã jailbreak, dùng với Zalo cài từ App Store: `rootless`, `rootfull`, `roothide`. Gói này không kèm biểu tượng riêng và chưa thử trên máy thật.
- **`ZaloPV.dylib`** và **`ZaloPVCompat.dylib`** để tự tiêm vào IPA Zalo của bạn.

## Mới nhất: 3.37.5

Chạy trên Zalo 26.12.02.r1. Đây là bản của mã nguồn, IPA ở mục Releases có thể cũ hơn.

- **Trợ lý AI:** soạn trả lời vào ô nhập, ghi nhớ mẫu bạn đã duyệt, tự trả lời khi vắng nếu bạn bật. Dùng API key của bạn (Gemini, OpenAI, Claude, OpenRouter, máy chủ riêng) hoặc đăng nhập OpenRouter.
- **Ẩn tin quảng cáo từ OA,** tin đơn hàng, OTP, lịch hẹn vẫn hiện.
- **Kính cho nút gợi ý và nút màu trong chat với OA.**
- **Tự trả lời gửi kèm ảnh, video, tệp,** chọn cách khớp từ khoá và tắt riêng từng câu.
- **Google Drive kèm video, tệp, tin thoại,** tắt sẵn, chỉ chạy bằng Wi-Fi.
- **Đào mai rơi** khi mở app, dịp Tết dương và Tết âm theo lịch âm Việt Nam. Chọn "Đào mai rơi" ở Hiệu ứng theo mùa thì có quanh năm. Bật riêng cánh đào, cánh mai hoặc trộn cả hai.
- **Báo lỗi ghi được chỗ bị văng,** nhất là lúc đang gọi, kể cả khi app tắt đột ngột.
- **Hỏi đáp** ngay trong Zalỏ Business: câu trả lời có sẵn trong app, tìm không dấu, có nút mở thẳng mục cần tìm.
- **Gửi báo lỗi cho iOSVN:** ghi vài chữ, xem trước toàn bộ rồi bấm gửi. Nhật ký không có tên người, nội dung tin hay số tài khoản.
- **Giữ bình luận bị xoá** ở Nhật ký: bình luận bạn đã xem mà sau đó bị xoá sẽ hiện lại đúng chỗ, có dấu "đã bị xoá".
- **Đặt lại mặc định:** đưa mọi cài đặt của Zalỏ về như lúc mới cài, hoàn tác được, có nút đóng app để áp dụng hết. Tin nhắn, sổ khách, mẫu trả lời, chat đã khoá và bản ghi âm giữ nguyên.
- **Đổi biểu tượng ứng dụng ổn định hơn,** iOS từ chối thì nói rõ lý do.
- **Nội dung tự cập nhật:** câu trả lời mới, tin về bản mới và việc tạm tắt một tính năng đang lỗi không cần cài lại IPA.
- **13 bộ biểu tượng cảm xúc, Siêu cảm xúc, hiệu ứng theo mùa** và 10 biểu tượng ứng dụng do iOSVN vẽ.
- **Kính và hình nền đứng yên hơn** khi mở chat, mở tìm kiếm và đổi tab. Thanh menu của Official Account, bảng nhấn giữ và khung trả lời đều là kính.

Toàn bộ thay đổi: [CHANGELOG.md](CHANGELOG.md).

## Tính năng

Hầu hết tính năng bật/tắt được trong menu **Zalỏ Business**.

**Mở menu:** nút bánh răng nhỏ ở tab Cá nhân, thẻ "Zalỏ Business" đầu màn Cài đặt của Zalo, giữ lâu thanh tab, hoặc chạm 2 lần bằng 3 ngón. Trong khung chat có nút cặp hồ sơ nhỏ để gửi mẫu và lưu khách.

### Bán hàng
- **Sổ khách:** tên, số điện thoại, nhãn, ghi chú, đơn hàng, lịch hẹn có nhắc; lưu người đang chat vào sổ; xuất/nhập sao lưu.
- **Mẫu trả lời nhanh** có `{tên}`, gửi nhanh hoặc chèn vào ô chat.
- **Danh mục sản phẩm** (ảnh, giá, mô tả) gửi vào chat, **gửi tin theo nhãn** (tối đa 30 người mỗi lượt, cách nhau 6–12 giây), **giờ làm việc** cho tự trả lời, **thống kê bán hàng**.
- **Tự trả lời khi vắng:** trả lời tin 1-1 khi Zalo chạy nền (hoặc mọi lúc, tuỳ chọn), theo từ khoá (gửi kèm được ảnh, video, tệp) hoặc tin vắng mặt, mỗi người một lần trong khoảng chờ.

### Tin nhắn và nội dung
- **Chống thu hồi:** giữ bản sao tin nhận; khi người gửi thu hồi, nội dung gốc hiện ngay trong bong bóng chat (màu cam) và được lưu vào danh sách riêng.
- **Giữ bình luận bị xoá** ở Nhật ký, tắt được trong Riêng tư.
- **Chặn quảng cáo:** tin "Được tài trợ" ở danh sách chat, quảng cáo Nhật ký, Story quảng cáo, banner khuyến mãi, quảng cáo kênh Video.
- **Tải Story, ảnh, video:** nút ⬇︎ trên màn xem toàn màn hình và trên Zalo Video; mở nút Lưu có sẵn của Zalo cho Story/Nhật ký của người khác.
- **Gửi ảnh, video nguyên độ phân giải**, **mở link bằng Safari**, **xem Story ẩn danh**.
- **Gửi giọng nói từ video, nhạc:** nút "Video, nhạc" ngay trong bảng ghi âm, tối đa 5 phút, tiếng sát bản gốc, có nghe thử. **Lưu tin thoại ra tệp.**
- **Khoá từng trò chuyện** bằng Face ID hoặc mã PIN; danh sách chat và thông báo không hiện nội dung của chat đã khoá.
- **Giờ chính xác đến giây** dưới tin nhắn, **chạm hai lần để chép tin**.

### Cuộc gọi
- **Ghi âm cuộc gọi:** tự ghi khi cuộc gọi kết nối, có 2 tiếng bíp báo cho đầu bên kia; nghe lại (phát, tạm dừng, tua 10 giây), chia sẻ, vuốt để xoá.
- **Ghi hình cuộc gọi video**, và nút "Ghi" để bấm lúc nào ghi từ lúc đó. Rời Zalỏ vẫn ghi tiếp.
- **Phong cách cuộc gọi trên máy này:** ảnh/video nền khi đổ chuông và khi kết nối, nhạc chuông (cả khi ứng dụng ở nền), nhạc chờ, thẻ cá nhân.

### Giao diện
- **Liquid Glass của iOS 26:** thanh tab kính, dải kính trên thanh tiêu đề chat, viên kính sau các nút trên thanh tiêu đề, bong bóng tin nhắn kính, kính ô nhập tin nhắn. Ý tưởng từ ZaloLiquidGlass của LSNguyen; mã trong Zalỏ được viết riêng (`PVGlass.m`).
- **Hình nền ảnh hoặc video** riêng cho cả ứng dụng, khung chat và màn hình cuộc gọi, có làm dịu nền.
- **13 bộ biểu tượng cảm xúc**, Siêu cảm xúc và hiệu ứng theo mùa dịp Noel, Tết. Chỉ máy bạn thấy.
- **Phông chữ và cỡ chữ** (Google Fonts có tiếng Việt, hoặc tệp .ttf/.otf của bạn), **màu nhấn**, **tự phối màu biểu tượng** theo ảnh nền.
- **Riêng tư:** chế độ ẩn (Ghost Mode), che màn hình trong trình chuyển ứng dụng, hỏi trước khi gọi, ẩn tab Danh bạ/Khám phá/Nhật ký.

### Sao lưu
- **Sao lưu và khôi phục** tin nhắn, ảnh, video và cài đặt của Zalo thành một tệp, lưu vào Tệp, iCloud Drive hoặc nơi khác; **đặt mật khẩu** (AES-256) và **nhắc sao lưu** theo tuần hoặc tháng. Từ iOS 26 việc sao lưu vẫn chạy khi bạn thoát Zalỏ.

- **Google Drive kèm video, tệp, tin thoại:** gửi thêm phần Zalo không sao lưu, bằng tài khoản Google đã đăng nhập trong Zalo. Tắt sẵn, chỉ Wi-Fi, không ghi đè tệp trong máy.

### Tiện ích
- **Lịch âm** Việt Nam, **dọn bộ nhớ đệm**, **chụp màn hình ảnh đại diện và ảnh bìa** (tắt sẵn).
- **Hỏi đáp** và **Báo lỗi** gửi thẳng cho iOSVN, **đặt lại mặc định** có hoàn tác.
- **Nhật ký lỗi** để gửi báo lỗi: không có tên người, nội dung tin, mã cuộc trò chuyện hay số tài khoản.

### Không đổi được biểu tượng ứng dụng
Trên iOS 18, khi app được ký bằng cert mang tên bundle khác `vn.com.vng.zingalo`, iOS từ chối đổi biểu tượng. Hãy chọn sẵn ảnh trong app ký, ngay trước khi cài.

### Nội dung tự cập nhật
Khoảng 6 giờ một lần Zalỏ xem một tệp trên kho GitHub này. Tệp chỉ có chữ, phải đúng chữ ký của iOSVN mới dùng, và không gửi gì của bạn đi. Tắt được trong Hỏi đáp. Cách làm: [remote/README.md](remote/README.md).

### Khôi phục zCloud
Khoá bảo vệ lưu bằng Apple nằm trong iCloud Keychain của riêng VNG, chỉ Zalo tải từ App Store đọc được. Trên bản ký lại, hãy khôi phục bằng **mã bảo vệ** hoặc **Google Drive**. Nếu chưa có mã, mở Zalo gốc để tạo hoặc đổi mã trước khi chuyển sang Zalỏ.

**Lưu ý:** tự trả lời, gửi tin theo nhãn, chống thu hồi và xem Story ẩn danh có thể trái điều khoản sử dụng của Zalo; bạn tự chịu rủi ro với tài khoản của mình. Chỉ ghi âm cuộc gọi khi các bên đồng ý. Kho mã không chứa mã nguồn của Zalo.

## Thông báo và chia sẻ tệp trên bản cài lại (ZaloCompat)

Tin nhắn Zalo được mã hoá đầu cuối: phần xử lý thông báo của Zalo (NotificationServiceExtension) giải mã bằng khoá lưu trong App Group và keychain dùng chung. Bản cài lại mất các nhóm này nên thông báo bị mất, phần chia sẻ tệp vào Zalo cũng lỗi. `ZaloCompat/` (`ZaloPVCompat.dylib`) được gắn vào Zalỏ **và mọi extension**, chuyển App Group, NSUserDefaults nhóm và keychain sang nhóm mà chứng chỉ ký cấp. Cần chứng chỉ có ít nhất một App Group.

Nguồn gốc: lớp tương thích lấy từ [zxPluginsInject](https://github.com/asdfzxcvbn/zxPluginsInject) (asdfzxcvbn) qua Facebook VN (GPL-3.0), iOSVN chỉnh cho Zalo.

## Build

Cần [Theos](https://theos.dev). Trong `ZaloTweak/` chạy `make FINALPACKAGE=1` để có `ZaloPV.dylib`, trong `ZaloCompat/` để có `ZaloPVCompat.dylib`; đóng gói IPA bằng `Packaging/build-ipa.sh`, gói `.deb` bằng `Packaging/build-deb.sh`. GitHub Actions build hai thư viện này và chạy thử trên trình giả lập. Chi tiết kỹ thuật (các lớp/hàm Zalo được hook) ở [`ZaloTweak/README.md`](ZaloTweak/README.md). Tên tệp `ZaloPV.dylib`, `ZaloPVCompat.dylib` và tên kho mã giữ nguyên để không làm hỏng đường nạp thư viện.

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
- `ZaloCompat/` (App Group, NSUserDefaults nhóm, keychain) lấy từ zxPluginsInject (asdfzxcvbn) qua Facebook VN (GPL-3.0), iOSVN chỉnh cho Zalo.
- Đổi video TS sang MP4 dùng FFmpeg 7.1.6 (LGPL 2.1, chỉ demuxer mpegts / muxer mp4, không mạng), mã nguồn: https://github.com/FFmpeg/FFmpeg/tree/bfc1195a2bc9b3d88cd4d1fddfb23193a6ef08ee
- Chuyển hướng hàm C (`PVRebind.c`) do iOSVN tự viết, không dùng thư viện ngoài.

**Thương hiệu:** Zalo là thương hiệu của Công ty Cổ phần VNG. Dự án này độc lập, không liên kết, không được VNG tài trợ hay xác nhận.
