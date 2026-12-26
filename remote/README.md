# Nội dung tự cập nhật, không cần dựng lại IPA

Zalỏ xem `remote/zalo.txt` trên nhánh `main` khoảng 6 giờ một lần. Trong app luôn có sẵn bản `noi-dung.json` lúc dựng, nên mất mạng vẫn đọc được.

## Một lần duy nhất, trước khi dựng IPA

```
node remote/ky.js tao-khoa
node remote/ky.js ky
```

Khoá ký nằm ở `~/.iosvn/zalo-remote.pem`, ngoài kho mã. Chép ra USB cất đi. Lộ khoá là người khác đưa được nội dung vào app; mất khoá là IPA đã phát hành không nhận nội dung mới nữa.

## Mỗi lần muốn đổi

1. Sửa `remote/noi-dung.json`.
2. Chạy `node remote/ky.js ky`. Viết sai chỗ nào nó báo chỗ đó và không ký.
3. Đẩy `noi-dung.json` và `zalo.txt` lên `main`.

| Mục | Dùng để |
|---|---|
| `hoi_dap` | Câu hỏi. `nhom` là tên nhóm trong trang Hỏi đáp, `trang` là nút mở thẳng một trang, có thể bỏ |
| `ban_moi` | Báo có bản mới khi `ban` lớn hơn bản đang cài |
| `thong_bao` | Một dòng tin ở đầu menu: `{"chu": "...", "den": "2027-01-10"}` |
| `bao_loi` | Địa chỉ nhận báo lỗi. Để trống thì app cho chia sẻ tệp như trước |
| `tat` | Tắt tính năng đang lỗi, xem dưới |
| `mua` | Thêm ngày cho mùa: `{"bo": "12", "tu": "2036-01-14", "den": "2036-02-07"}` (12 là Tết, 13 là Noel) |
| `bieu_tuong` | Tên và ngày hiện của biểu tượng đã có trong IPA: `{"tep": "PV_Tet", "ten": "Tết", "tu": "01-10", "den": "03-01"}` |

## Tắt khẩn cấp

```
"tat": [{"khoa": "pvx.glass.bubble", "tu": "3.35.90", "den": "3.35.91", "ly_do": "Làm văng app khi mở nhóm lớn"}]
```

- Chỉ tắt được, không bật được, và chỉ các công tắc có trong `PVRemote.m`. Các mục riêng tư (Ẩn "Đã xem", Story ẩn danh, khoá trò chuyện) không nằm trong đó.
- `den` là bản cuối còn lỗi. Bản mới hơn tự chạy lại bình thường.
- Có hiệu lực từ lần mở app sau khi tải nội dung. App báo rõ cho người dùng, cài đặt của họ giữ nguyên.
- Người dùng tắt "Tự cập nhật nội dung" thì không nhận.

## Không làm được bằng cách này

Mã mới và tệp biểu tượng mới: iOS chỉ nhận khi nằm trong IPA.

Kiểm thử trên máy Mac: `bash AlbumTests/remote.sh`.
