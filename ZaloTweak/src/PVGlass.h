// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
#import <UIKit/UIKit.h>

/// Liquid Glass on Zalo's own drawing: chat bubbles and the round buttons in
/// screen headers. Idea credit: LSNguyen's ZaloLiquidGlass; written for Zalỏ.

FOUNDATION_EXPORT NSString *const PVGlassBubbleKey;   // pvx.glass.bubble
FOUNDATION_EXPORT NSString *const PVGlassHeaderKey;   // pvx.glass.header
FOUNDATION_EXPORT NSString *const PVGlassIconTabsKey; // pvx.glass.icontabs: tab bar shows icons only

/// iOS 26: lets UIKit use its new design in full for Zalo. Call first thing at launch.
FOUNDATION_EXPORT void PVGlassStartSystem(void);

FOUNDATION_EXPORT BOOL PVGlassBubblesOn(void);
FOUNDATION_EXPORT BOOL PVGlassHeaderOn(void);

/// MenuButton (the bubble) is given its background image: returns the image to
/// really set (nil while glass bubbles are on), and keeps the original.
FOUNDATION_EXPORT UIImage *PVGlassBubbleImage(UIButton *bubble, UIImage *image, UIControlState state);
/// The same for Zalo's own light-and-dark pair of pictures, which is no UIImage.
FOUNDATION_EXPORT id PVGlassBubblePair(UIButton *bubble, id pair, UIControlState state);
/// The settings Zalo draws the next bubble picture from (its margins); nil when done.
FOUNDATION_EXPORT void PVGlassBubblePlan(id config);
FOUNDATION_EXPORT void PVGlassBubbleReuse(UIView *cell);
/// YES when the view stands on a bubble that is glass.
FOUNDATION_EXPORT BOOL PVGlassBubbleBehind(UIView *view);
/// After a chat cell lays out: puts glass behind its bubble, or takes it away.
FOUNDATION_EXPORT void PVGlassBubbleCell(UIView *cell);
/// After a bubble lays out: the same, for the cell that owns it.
FOUNDATION_EXPORT void PVGlassBubble(UIButton *bubble);
/// The chat's title bar gets its own glass capsule; other screens lose it.
FOUNDATION_EXPORT void PVGlassChatBar(UIViewController *vc);
/// A chat closes: its capsule stays while it draws in to the list's search field.
FOUNDATION_EXPORT BOOL PVGlassBarStay(UINavigationBar *bar);
FOUNDATION_EXPORT void PVGlassBarGive(UINavigationBar *bar, UIView *field, NSArray *discs);
FOUNDATION_EXPORT NSString *PVGlassBarState(UINavigationBar *bar);
/// After a screen lays out: glass pills behind the buttons in its header.
FOUNDATION_EXPORT void PVGlassHeader(UIViewController *vc);
FOUNDATION_EXPORT void PVGlassPrune(void);
FOUNDATION_EXPORT BOOL PVGlassCapsuleBehind(UIView *control);
/// Marks the glass the search header draws for itself (capsule and button discs).
#define PVHeaderGlassID @"PVHeaderGlass"
/// Remembers a piece of header glass, so no button lying on it gets a second one.
FOUNDATION_EXPORT void PVGlassNoteHeader(UIView *pane);
/// Takes away the discs and pills put on a header's buttons before its own glass came.
FOUNDATION_EXPORT void PVGlassDropDiscs(UIView *host);
/// Where a button's picture is drawn, in the button's own coordinates.
FOUNDATION_EXPORT CGRect PVGlassGlyphRect(UIControl *control);
/// Before the tab bar lays out: drops or brings back the words under the icons.
FOUNDATION_EXPORT void PVGlassTabBar(UITabBar *bar);
/// iOS 26 blurs the top and bottom edges of every list; Zalo's chat list has huge insets,
/// so that blur spread over whole chats. Turned off per scroll view as it lays out.
FOUNDATION_EXPORT void PVGlassScrollView(UIScrollView *sv);

FOUNDATION_EXPORT void PVGlassReorderHeader(UIView *background);
/// A tab's name without the blank room added to widen the bar.
FOUNDATION_EXPORT NSString *PVPlainTitle(NSString *title);
