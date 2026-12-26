// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
#import <UIKit/UIKit.h>

/// Riêng tư & giao diện, and Sao lưu: Ghost Mode, a cover in the app switcher,
/// a question before calls, hidden tabs, an accent colour, one chat wallpaper,
/// and a .zip backup of Zalo's data that can be restored after reinstalling.

FOUNDATION_EXPORT void PVXStart(void);               // observers; call once at launch
FOUNDATION_EXPORT void PVXApplyPendingRestore(void); // before Zalo opens its data: puts a restored backup in place

FOUNDATION_EXPORT BOOL PVXGhost(void);               // no "Đã xem", no "Đang nhập"
FOUNDATION_EXPORT BOOL PVXCallConfirm(void);
/// Asks before an outgoing call; `go` runs only after "Gọi".
FOUNDATION_EXPORT void PVXConfirmCall(BOOL video, void (^go)(void));

/// Where Zalo's original tab position sits now; -1 for a removed tab.
FOUNDATION_EXPORT long long PVXVisibleTabIndex(long long index);
/// A removed tab's name, which Zalo may try to write onto its neighbour.
FOUNDATION_EXPORT BOOL PVXDropTabTitle(NSString *title);
/// Tabs 1 Danh bạ, 2 Khám phá, 3 Nhật ký (Zalo's own order) that are switched off.
FOUNDATION_EXPORT BOOL PVXTabHidden(NSUInteger zaloIndex);
FOUNDATION_EXPORT NSArray *PVXFilterTabs(NSArray *viewControllers);
FOUNDATION_EXPORT void PVXCheckTabs(UITabBarController *controller);

/// Zalo's blue swapped for the chosen accent; the same colour when none is chosen.
FOUNDATION_EXPORT BOOL PVXAccentOn(void);
FOUNDATION_EXPORT UIColor *PVXAccentFor(UIColor *c);

FOUNDATION_EXPORT NSString *const PVInboxGlassKey;
FOUNDATION_EXPORT void PVXPlaceQuickButton(UIViewController *vc, UIButton *button);
FOUNDATION_EXPORT BOOL PVXSearchIsEditing(UIViewController *vc);
FOUNDATION_EXPORT BOOL PVXHasSearchGlass(UIViewController *vc);
FOUNDATION_EXPORT BOOL PVXListGlassActive(UIViewController *vc);
FOUNDATION_EXPORT void PVXRefreshSurfaces(void);
/// "Liquid LS": every piece of glass in the look of LSNguyen's ZaloLiquidGlass.
FOUNDATION_EXPORT NSString *const PVLiquidLSKey;
FOUNDATION_EXPORT BOOL PVXLiquidLS(void);
FOUNDATION_EXPORT void PVXLiquidLSChanged(void);
FOUNDATION_EXPORT void PVXLSEdge(UIView *glass);    // its bright edge; none in the other look
FOUNDATION_EXPORT void PVXRemakePanes(void);
FOUNDATION_EXPORT void PVXBounce(UIView *button);   // a small spring under the finger, in that look only
/// The log's list of every button of every screen, and the last ones pressed. No words, no names.
FOUNDATION_EXPORT void PVXCaptureButtons(UIViewController *vc);
FOUNDATION_EXPORT void PVXButtonPressed(UIControl *button, SEL action, id target);
FOUNDATION_EXPORT NSString *PVXButtonDump(void);
FOUNDATION_EXPORT NSURL *PVXWallURL(void);
FOUNDATION_EXPORT NSURL *PVXWallVideoURL(void);
FOUNDATION_EXPORT NSURL *PVXAppWallURL(void);
FOUNDATION_EXPORT NSURL *PVXAppWallVideoURL(void);
/// The call page's own picture or film. Without one it shows the whole app's.
FOUNDATION_EXPORT NSURL *PVXCallWallURL(void);
FOUNDATION_EXPORT NSURL *PVXCallWallVideoURL(void);
FOUNDATION_EXPORT BOOL PVXOwnCallWall(void);
/// Liquid Glass under the recording capsule. NO when there is none: the dark plate stays.
FOUNDATION_EXPORT BOOL PVXGlassPill(UIView *pill, CGFloat radius);
FOUNDATION_EXPORT void PVXApplyChatWallpaper(UIViewController *chat);
/// Whole-app wallpaper behind the five tab screens; their lists become see-through.
FOUNDATION_EXPORT void PVXApplyAppWallpaper(UIViewController *vc);
FOUNDATION_EXPORT void PVXGlassPinned(UIViewController *vc);
/// Refresh the primary list after scrolling or row reuse.
FOUNDATION_EXPORT void PVXTidyNavBar(UINavigationBar *bar);
FOUNDATION_EXPORT UIColor *PVXHeaderColor(UIView *view, UIColor *color);
FOUNDATION_EXPORT void PVXHeaderLayout(UIView *view);
/// The colour Zalo itself last asked that header for.
FOUNDATION_EXPORT UIColor *PVXHeaderWanted(UIView *view);
FOUNDATION_EXPORT void PVXWallList(UIScrollView *sv);
/// After a table lays out its rows and section headers: clears the letter bars.
FOUNDATION_EXPORT void PVXLetterBars(UITableView *table);
FOUNDATION_EXPORT void PVXSettingsSearch(UIViewController *vc, BOOL searching);
FOUNDATION_EXPORT void PVXGlassChip(UIView *chip);
FOUNDATION_EXPORT void PVXGlassFeed(UIView *footer);
FOUNDATION_EXPORT void PVXHintChip(UIView *chip);   // the shortcuts on the wall page
FOUNDATION_EXPORT void PVXHintRow(UIView *chip);
FOUNDATION_EXPORT void PVXGlassBadge(UIView *badge);
FOUNDATION_EXPORT void PVXGlassSigns(UIView *line);
FOUNDATION_EXPORT void PVXGlassSwipe(UIView *button);
FOUNDATION_EXPORT void PVXGlassFilter(UIView *chip);
FOUNDATION_EXPORT void PVXGlassSearchTabs(UIView *strip);
FOUNDATION_EXPORT void PVXRowArrived(UIView *row);
/// Nothing that was searched for is kept, and what was kept before is not shown.
FOUNDATION_EXPORT BOOL PVXNoSearchHistory(void);
FOUNDATION_EXPORT BOOL PVXSearchHistoryKey(NSString *key);
/// Hidden chats: no notices of messages, no ringing or call screen.
FOUNDATION_EXPORT BOOL PVXQuietHidden(void);
FOUNDATION_EXPORT BOOL PVXQuietHiddenCalls(void);
FOUNDATION_EXPORT BOOL PVXHiddenChat(id chatEntity);
FOUNDATION_EXPORT BOOL PVXHiddenThread(long long threadId, BOOL group);
/// The magnifier stays its normal colour when a hidden chat has new messages.
FOUNDATION_EXPORT BOOL PVXPromoThread(id inboxEntity);   // a row of the chat list
FOUNDATION_EXPORT BOOL PVXPromoChat(id chatEntity);      // a message about to be announced
FOUNDATION_EXPORT BOOL PVXCalmLens(void);
FOUNDATION_EXPORT NSString *const PVXLensNote;
FOUNDATION_EXPORT void PVXGlassTail(UIView *tail);
FOUNDATION_EXPORT void PVXGlassAction(UIView *button);
FOUNDATION_EXPORT void PVXGlassCamera(UIView *cell);
/// Parts of the chat and the share pages that were still solid.
FOUNDATION_EXPORT void PVXGlassNotice(UIView *cell);         // "… duyệt vào cộng đồng"
FOUNDATION_EXPORT void PVXGlassAccessory(UIView *view);     // the round buttons beside a photo
FOUNDATION_EXPORT void PVXGlassFooter(UIView *footer);      // "Sao chép số điện thoại"
FOUNDATION_EXPORT void PVXGlassRolled(UIView *view);        // "Ảnh đã hết hạn"
FOUNDATION_EXPORT void PVXGlassCount(UIView *view, BOOL on);// how many hearts were tapped
FOUNDATION_EXPORT void PVXGlassStranger(UIView *bar);       // "Người này chưa là bạn"
FOUNDATION_EXPORT void PVXGlassFunction(UIView *cell);      // a button of the "•••" board
FOUNDATION_EXPORT void PVXGlassShareSearch(UIView *row);
FOUNDATION_EXPORT void PVXGlassShareBar(UIView *bar);
FOUNDATION_EXPORT void PVXGlassPopup(UIButton *button);      // "Tin chưa đọc", "Tin nhắn mới" in a chat
FOUNDATION_EXPORT void PVXGlassLeft(UIView *pill);          // "Vị trí rời trò chuyện"
FOUNDATION_EXPORT void PVXGlassFloat(UIView *button);       // "Đăng bài"
FOUNDATION_EXPORT void PVXGlassNew(UIView *badge);          // "Mới"
FOUNDATION_EXPORT void PVXGlassPostAction(UIView *button);  // "Với bạn bè"
FOUNDATION_EXPORT UIColor *PVXPostActionPaint(UIView *button, UIColor *color);
FOUNDATION_EXPORT void PVXGlassAsk(UIView *cell, BOOL fresh);   // a row of "Lời mời kết bạn"
FOUNDATION_EXPORT void PVXGlassMenuBar(UIView *bar);            // "Đã nhận | Đã gửi"
FOUNDATION_EXPORT void PVXProfileFace(UIView *face);
FOUNDATION_EXPORT void PVXGlassSong(UIView *badge);
FOUNDATION_EXPORT void PVXPickerCover(UIView *picker);
FOUNDATION_EXPORT void PVXCoverBar(UIView *bar);
FOUNDATION_EXPORT void PVXProfileBar(UIView *bar);
FOUNDATION_EXPORT void PVXCalmSearch(id search);
/// Keeps every copy of the wallpaper in line while screens change places.
FOUNDATION_EXPORT void PVXFollowCovers(void);
/// How strongly the wallpaper is shaded, 0 to 0.9: the app's, or a chat's own.
FOUNDATION_EXPORT double PVXDimLevel(BOOL chat);
FOUNDATION_EXPORT void PVXSetDimLevel(BOOL chat, double level);
FOUNDATION_EXPORT UIColor *PVXDimColor(double level);
FOUNDATION_EXPORT void PVXGlassPanel(UIView *panel);
FOUNDATION_EXPORT void PVXGlassStickerTab(UIView *tab);
FOUNDATION_EXPORT void PVXGlassMenu(UIView *menu);
FOUNDATION_EXPORT void PVXHoldIndex(UIView *index);
FOUNDATION_EXPORT void PVXZinsPart(UIView *part);            // a part of a page drawn by Zalo's server
FOUNDATION_EXPORT void PVXGlassRound(UIView *button);         // the round dark buttons on pictures
FOUNDATION_EXPORT void PVXGlassIndex(UIView *index);          // the letters beside Danh bạ
FOUNDATION_EXPORT void PVXMenuGap(UIView *gap);              // the empty strips at both ends of its list
FOUNDATION_EXPORT UIImage *PVXHeldRow(UIImage *shot, UIView *row);     // the row under a long-press menu, on a ground of its own
FOUNDATION_EXPORT void PVXFilmHeader(UINavigationController *nav, BOOL opening);
FOUNDATION_EXPORT void PVXGlassDialog(UIView *dialog);
/// A sheet that rises from the bottom of the screen.
FOUNDATION_EXPORT void PVXGlassSheet(UIView *surface);
/// The board under the message field, the answered message above it, the arrow tile of
/// "Ảnh, file, link".
FOUNDATION_EXPORT void PVXGlassBoard(UIView *board);
FOUNDATION_EXPORT void PVXGlassQuote(UIView *quote);
FOUNDATION_EXPORT void PVXGlassShopMenu(UIView *bar);
FOUNDATION_EXPORT void PVXShopMenuSoon(UIView *bar);
FOUNDATION_EXPORT void PVXSearchComing(void);
FOUNDATION_EXPORT void PVXHoldRow(id owner, UIView *row);              // the row itself, while its picture is up
FOUNDATION_EXPORT void PVXHeldRowSeen(BOOL seen);
FOUNDATION_EXPORT void PVXGlassMore(UIView *item);
FOUNDATION_EXPORT void PVXBarLines(UIView *bar);
/// Heart, share and reactions beside a message; the download disc of a file.
FOUNDATION_EXPORT void PVXGlassChatButtons(UIView *cell);
FOUNDATION_EXPORT void PVXGlassReactions(UIView *chip);
FOUNDATION_EXPORT void PVXGlassSeen(UIView *view);
FOUNDATION_EXPORT void PVXGlassFaces(UIView *view);
FOUNDATION_EXPORT UIColor *PVXRowPaint(UIView *content, UIColor *color);
FOUNDATION_EXPORT void PVXRowLight(UIView *cell);
/// The chat that is sliding away in this navigation, or nil.
FOUNDATION_EXPORT UIViewController *PVXChatLeaving(UINavigationController *nav);
FOUNDATION_EXPORT UIViewController *PVXChatHeld(UINavigationController *nav);   // the same, but only until the list's own glass is on the header
FOUNDATION_EXPORT void PVXGlassLike(UIView *button);
FOUNDATION_EXPORT void PVXGlassStrip(UIView *strip);
FOUNDATION_EXPORT void PVXGlassTab(UIView *tab);
FOUNDATION_EXPORT BOOL PVXManyTabs(id configuration);
FOUNDATION_EXPORT CGFloat PVXLineLift(void);
FOUNDATION_EXPORT void PVXBubbleWords(UIView *cell);
FOUNDATION_EXPORT void PVXSettingRow(UIView *cell);
FOUNDATION_EXPORT void PVXAccountCard(UIView *cell);
FOUNDATION_EXPORT UIColor *PVXTabPaint(UIView *tab, UIColor *color);
FOUNDATION_EXPORT void PVXGlassPull(UIView *control);
FOUNDATION_EXPORT void PVXGlassLikers(UIView *view);
FOUNDATION_EXPORT void PVXGlassField(UIView *field);
FOUNDATION_EXPORT void PVXLetterBar(UITableView *table, UIView *bar);
FOUNDATION_EXPORT CGColorRef PVXFilterLayerColor(CALayer *layer, CGColorRef color);
/// Direct cell/header transparency when wallpaper is active (ZaloLiquidGlass technique).
FOUNDATION_EXPORT void PVXMakeCellTransparent(UIView *cell);
FOUNDATION_EXPORT void PVXRowGlass(UIView *cell);
FOUNDATION_EXPORT void PVXTabPill(UIView *line);
FOUNDATION_EXPORT void PVXNewPosts(id button);
FOUNDATION_EXPORT double PVXCostBegin(void);
FOUNDATION_EXPORT void PVXCostEnd(double began);
FOUNDATION_EXPORT void PVXGlassTyping(id chat);
FOUNDATION_EXPORT BOOL PVXShouldKeepCellClear(UIView *cell, UIColor *color);
FOUNDATION_EXPORT UIColor *PVXFilterViewBgColor(UIView *v, UIColor *color);

FOUNDATION_EXPORT void PVXSurfaceReturned(UIViewController *vc);
FOUNDATION_EXPORT void PVXGlassSwitch(UIView *bar);           // a pill with two or three choices
FOUNDATION_EXPORT void PVXGlassDate(CALayer *text, int shown);  // the day beside the scroll bar; 1 it comes, 0 it goes, -1 it moved
FOUNDATION_EXPORT UIImage *PVXCallSign(UIButton *button, UIImage *image, UIControlState state);  // the call page
FOUNDATION_EXPORT void PVXCallButton(UIButton *button);
FOUNDATION_EXPORT void PVXCallNote(UIView *note);
FOUNDATION_EXPORT void PVXCallBack(UIView *back, int plain);   // 1 Zalo's blue, 0 something else, -1 as before
FOUNDATION_EXPORT void PVXGlassNames(UIView *cell);            // sender's name, round sign of a file
FOUNDATION_EXPORT void PVXStatusAsked(void);                  // "Cập nhật trạng thái" is about to open
FOUNDATION_EXPORT void PVXStatusPage(UIViewController *vc);   // wallpaper and glass for it
FOUNDATION_EXPORT void PVXStatusPart(void);                   // it drew a part anew
FOUNDATION_EXPORT void PVXGlassDay(UIView *cell);              // "07:52 Hôm nay" between messages
FOUNDATION_EXPORT void PVXNoteSolid(UIViewController *vc);   // logs what is still solid on a page: class names and sizes
FOUNDATION_EXPORT void PVXNoticesStart(void);                // glass for notices, tips and quick replies
FOUNDATION_EXPORT void PVXCaptureUI(UIViewController *vc);   // remembers a screen's view structure (no text)
FOUNDATION_EXPORT NSString *PVXUIDump(void);
/// Record screen structure for the next ten minutes (it costs frames, so never by default).
FOUNDATION_EXPORT void PVXWatchScreens(void);
/// Light theme without a wallpaper: glass has nothing behind it (chat: counts the chat's own).
FOUNDATION_EXPORT BOOL PVXPlainLook(UIView *view, BOOL chat);
FOUNDATION_EXPORT UIViewController *PVXPrivacyController(void);
FOUNDATION_EXPORT UIViewController *PVXLookController(void);   // wallpaper, colours, glass
FOUNDATION_EXPORT UIViewController *PVXBackupController(void);
