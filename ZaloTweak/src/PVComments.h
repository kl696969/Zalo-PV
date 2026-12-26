// Zalo PV — iOSVN (iosvn.com.vn)
// Copyright (C) 2026 iOSVN
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Giữ bình luận bị xoá: comments under posts and photos of Nhật ký that this phone has already
// loaded stay on it, and one that is gone at the next look is put back in its place, marked.
// Only what was loaded once can be kept; nothing is asked of Zalo. Foundation only, for AlbumTests/remote.sh.
#import <Foundation/Foundation.h>

FOUNDATION_EXPORT NSString *const PVCommentsKey;
typedef void (^PVCommentsDone)(NSDictionary *result);
/// Zalo has turned what the server sent into an entity.
FOUNDATION_EXPORT void PVCommentsParsed(id entity, NSDictionary *sent);
/// Goes in place of the block that takes a page. `last`: the comment the page starts before; empty: the newest page.
FOUNDATION_EXPORT PVCommentsDone PVCommentsPage(NSString *post, NSString *last, PVCommentsDone done);
/// The person removes one: that is no loss to undo. An entity or its id.
FOUNDATION_EXPORT void PVCommentsForget(id comment);
