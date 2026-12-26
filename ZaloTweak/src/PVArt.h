// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
#import <UIKit/UIKit.h>

/// A picture out of the pack the dylib carries inside itself (art/pack.py): the reaction
/// faces, drawn for Facebook VN. "1_like_base", "12_prop", "turn_11_love". Any thread.
FOUNDATION_EXPORT NSData *PVArtData(NSString *name);
FOUNDATION_EXPORT UIImage *PVArt(NSString *name);

/// Bộ biểu tượng cảm xúc: another face over Zalo's in every place that shows a reaction.
/// Only on this phone; what is sent stays Zalo's.
FOUNDATION_EXPORT void PVFacesDress(UIView *view);        // Zalo has just given the view a reaction, or taken it away
FOUNDATION_EXPORT void PVFacesFit(UIView *view);
FOUNDATION_EXPORT UIImage *PVFacesImage(NSString *icon, UIImage *theirs);
FOUNDATION_EXPORT void PVFacesChanged(void);
FOUNDATION_EXPORT NSString *PVFacesName(void);
FOUNDATION_EXPORT UIViewController *PVFacesController(void);

/// Siêu cảm xúc: a reaction one gives in a chat, in Nhật ký or to a story flies over the whole screen as a crowd.
FOUNDATION_EXPORT void PVSuperGiven(NSString *icon);     // Zalo is sending this reaction for the person
FOUNDATION_EXPORT void PVSuperLiked(UIView *button);     // "Thích" under a post is tapped
FOUNDATION_EXPORT void PVSuperPost(id manager, long long number);     // from the row that opens over it
FOUNDATION_EXPORT void PVSuperStory(UIView *bar, id number);
FOUNDATION_EXPORT void PVSuperTouched(UIEvent *event, UIWindow *window);   // where the crowd starts from

/// Hiệu ứng theo mùa: "12" Tết, "13" Noel, nil for the rest of the year. Which faces, that is: petals can fall without them.
FOUNDATION_EXPORT NSString *PVSeason(void);
FOUNDATION_EXPORT double PVPetalsFall(UIView *view, BOOL dao, BOOL mai);      // seconds until the last one is down, 0: no pictures
FOUNDATION_EXPORT void PVSeasonStart(void);
FOUNDATION_EXPORT void PVSeasonOverruled(void);          // somebody chose other faces while it lasts
FOUNDATION_EXPORT NSString *PVSeasonName(void);
FOUNDATION_EXPORT UIViewController *PVSeasonController(void);

/// Biểu tượng ứng dụng.
FOUNDATION_EXPORT NSString *PVAppIconName(void);
FOUNDATION_EXPORT void PVAppIconStart(void);
FOUNDATION_EXPORT UIViewController *PVAppIconController(void);
