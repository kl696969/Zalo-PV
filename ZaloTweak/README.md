# Zalỏ Business (dylib tiêm vào IPA Zalo gốc)

Tiêm vào IPA Zalo gốc đã giải mã (261202.2). Tên trên màn hình chính "Zalỏ", trong ứng dụng "Zalỏ Business", mã gói gốc `vn.com.vng.zingalo`, biểu tượng Z kèm cặp hồ sơ.
Mở menu: nút "Zalỏ" ở tab Cá nhân (`ZSTabMeViewController`), giữ lâu thanh tab (`ZaloTabBarViewController.tabBar`), thẻ "Zalỏ Business" đầu màn Cài đặt của Zalo (`SettingUI40TableViewController`), giữ lâu thanh tab (`UITabBar`), chạm 2 lần bằng 3 ngón, hoặc nút tròn cam trong khung chat.

## Bán hàng
- **Sổ khách** (`PVBook`, `PVBookUI`): khách gồm tên, SĐT, nhãn, ghi chú, đơn hàng (số tiền, trạng thái), lịch hẹn có thông báo nhắc.
  Lưu ở `Documents/PVBusiness/book.json`; xuất / nhập JSON để sao lưu.
- **Lưu người đang chat**: nhận diện màn chat qua `BaseChatTVC` (`rt_threadId`, `displayName`), liên kết hồ sơ với hội thoại.
- **Mẫu trả lời nhanh** có `{tên}`: chèn vào ô chat (`_textView` → `BaseGrowingTextView.text`), gửi luôn qua `ChatSendHelper`, hoặc chép.
- **Nút bán hàng nổi** trong khung chat, kéo để đổi chỗ, tắt được trong menu.

## Chống thu hồi (`PVAntiRecall`)
- Giữ bản sao tin nhận được 48 giờ (`InsertDataChatProcessor preInsert…`, `TalkTableItem initWithChatEntity:…`/`setChatEntity:`, `+[InboxEntity _updatePreviewContentForInbox:withChat:]`), lưu ở `Documents/PVBusiness/recall-cache.json`.
- Bắt lệnh thu hồi theo `ChatOperationItem.orgMessageID` (`+[ChatUIManager processUndoMessageWithOperationItem:completion:]`, `-[ChatOperationProcessor _processUndoMessageWithOperationItem:]`) và `-[TalkTableItem updateUndoWithParser:]`.
- Tin của chính mình không lưu: nhận ra qua `_isRecallDelByMySelf`, và uid của mình học từ `tuid` trong chat 1-1.
- Bắt lúc tin bị thu hồi: `-[ChatEntity preprocessMessageUndo]`, `-set_recallTime:`, `-set_originTextRecallMsg:`,
  `+[UndoChatProcessor updateDBUndoWithChatEntity:undoGlobalId:…]`. Bỏ qua tin tự thu hồi (`_isRecallDelByMySelf`).
- Như ZaloTool: bắt `-[ChatEntity setMessage:]` khi Zalo thay nội dung bằng dòng "đã thu hồi" (lúc đó tin gốc còn trong entity); nhận diện tin theo nhiều khoá (thread + globalId / clientId / `getMessageKey`).
- Hiện bản gốc ngay trong bong bóng chat: thay chữ đưa vào `-[TalkTableItem createParserForMessageItemWithText:allowParseAll:]` (entity truyền qua threadDictionary lúc `initWithChatEntity:` / `setChatEntity:`).
- Thu hồi của Zalo vẫn chạy bình thường; bản gốc được lưu ở `recalled.json` và hiện màu cam thay dòng
  "Tin nhắn đã được thu hồi" trong `ALChatTableItemCell` (chạm để xem đủ, chép, mở liên kết).

## Chặn quảng cáo và tải video (`PVMedia`)
- Tầng dữ liệu: không tải quảng cáo danh sách chat (`InboxDataManager _pullInboxAdsFromServer`, `pullRequestZinstantInboxAdsData`, `handleAdsReceive:`, `createHistoryWithAdsData:`) và xoá tin "Được tài trợ" cũ (`processRemoveAllOldAds`); `TimelineState.adsFeeds` và `StoryAdsManager.storyAds` trả rỗng.
- Ẩn các view quảng cáo/khuyến mãi (banner, quảng cáo Nhật ký `ZInstantFeedAdsView`, quảng cáo kênh Video `ZCH*Ads*`…)
  khi chúng gắn vào cửa sổ, layout hoặc bị hiện lại. Bật/tắt trong menu (mặc định bật).
- Bật nút Lưu sẵn có của Zalo cho Story và ảnh/video Nhật ký của người khác (`-[UXStoryMediaObject isAllowDownloadCurrentStory]`, `-[UXSocialMediaViewControllerContext isAllowSave]`).
- Nút tròn ⬇︎ trên mọi trình xem toàn màn hình (`ZAbstractMediaViewerController`, gồm `UXMediaViewerViewController` và `SocialVideoViewfullViewController`). Video Nhật ký gọi `-[SocialVideoViewfullViewController saveVideo]` của Zalo; Story dùng `-[UXStoryMediaPage saveStoryToCameraRoll]`; Nhật ký/chat lấy `localHDPlaybackURL` / `localPlaybackURL` / `MP4PlaybackURL` (`ZLVideoPlaybackItem`) hoặc ảnh `localFullImageURL` / `imageURL` của trang đang xem.
- Zalo Video (kênh Video, `ZCHPlayerCell`): nút ⬇︎ góc trên phải mỗi video; lấy `ZVideoItem` gắn với `ZMoviePlayerView` trong ô, chọn URL chất lượng cao nhất (ưu tiên tệp trên máy, 1080/FHD, tránh HLS).
- Ảnh chat ưu tiên `localHDImageURL` / `remoteHDImageURL` trước bản thường.
- Gửi ảnh/video nguyên độ phân giải: mức chất lượng của bộ chọn Zalo (0 thường, 1 HD, 2 gốc) ép về 2 (`UXMediaPickerUnities`, `BaseChatTVC getCurrentPhotoPickerQuality`, `setPickerQuality:`, `ResourceExportUploader preUploadForAsset:pickerQuality:…`), bật `ZCFPickerConfig enableOriginalPicker / canUploadOriginalQuality`, `isHighQuality` = YES cho ảnh và `ZAChatVideoExporter`.
- Mở link bằng Safari: chặn ở mọi biến thể `+[UrlHelper openURL:withSourceId:…]`, `+[ZCFChatActionHelper openURL:sourceId:]` và lần tải đầu của `-[UXWebViewController loadRequest:]`; trang thuộc Zalo/VNG (zalo.me, zaloapp.com, zalopay.vn…) vẫn mở trong app.
- Xem Story ẩn danh: `-[StorySeenManager didSeenStory:ofUser:fromSrc:]` trả NO, `-[RetryRequestManager sendRequestIncreaseStoryView:ofUser:fromSrc:]` không gửi.
- Ghi lại URL từ bộ phát của Zalo: `ZFFMoviePlayer` (FFmpeg, dùng cho Zalo Video) và `ZAVMediaPlayer` (`setContentURL:` / `prepareToPlay` / `play`), gắn với view của bộ phát để nút tải trên `ZCHPlayerCell` lấy đúng video.
- Ghi lại video trình phát riêng của Zalo nhận (`-[ZMoviePlayerController setContentVideo:]`, `ZVideoItem.mediaURLs`).
- Ghi lại URL video Zalo vừa phát (`AVPlayerItem initWithAsset:…` / `initWithURL:`), tải về và lưu vào Ảnh. Không tải được video HLS (.m3u8).

## Ghi âm cuộc gọi
- Lấy hai luồng âm thanh trong engine WebRTC của Zalo: micrô (`AudioUnitRender`, bus 1) và tiếng đầu bên kia (render callback của Voice-Processing I/O), qua PVRebind (bộ chuyển hướng hàm C tự viết của iOSVN).
- Bắt đầu khi cuộc gọi kết nối (`CXCallObserver`), dừng khi cúp máy; mỗi luồng ghi AAC rồi trộn thành một M4A.
- Phát hai tiếng bíp vào luồng gửi đi khi bắt đầu ghi để đầu bên kia biết.

## Tự trả lời khi vắng
- Bắt tin mới qua `-[InsertDataChatProcessor preInsertChatWithIncomingChatData:chatEntity:receiveMessage:]`.
- Chỉ chat 1-1, chỉ khi Zalo chạy nền, mỗi người một lần trong khoảng chờ; trả lời theo từ khoá hoặc tin vắng mặt.
- Nhận tin từ hai chỗ: `preInsert…` và `+[InboxEntity _updatePreviewContentForInbox:withChat:]` (lọc trùng theo thread + id).
- Có công tắc "Trả lời cả khi đang mở Zalo" và nút "Gửi thử vào chat đang mở".
- Gửi bằng đường của Zalo (dự phòng: `+[MiniShopChatController sendTextToThreadId:text:footer:needParse:completion:]`): `+[ChatSendHelper createTextChatEntitiesWithText:andMentionInfo:threadId:isSendToGroup:]` rồi `+sendLocalMessage:needUpload:createNewChat:`.
- Giữ Zalo chạy nền bằng âm thanh câm trộn với app khác (hao pin hơn), kiểm tra lại sau 1,5 / 5 / 15 giây và sau khi bị ngắt âm thanh.
- Zalo tự tạm dừng kết nối chat khi xuống nền (`-[ContextFlowManager pauseSocket]`); khi bật tự trả lời, Zalỏ bỏ qua bước này để vẫn nhận tin.
- Tài khoản cá nhân tự gửi tin là trái điều khoản của Zalo; người dùng tự chịu rủi ro.

Nhật ký: `Documents/PVCallRecords/pvzalo.log` trong Zalo.

Build: `make FINALPACKAGE=1` (Theos), rồi `cyan -i Zalo.ipa -o Zalỏ.ipa -f .theos/obj/ZaloPV.dylib -n "Zalỏ" -k icon.png -s`.

## Giấy phép

Bản quyền © 2026 iOSVN (iosvn.com.vn). Phát hành theo GNU GPL phiên bản 3 hoặc mới hơn — xem `../LICENSE`.
