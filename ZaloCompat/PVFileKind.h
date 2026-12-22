// SPDX-License-Identifier: GPL-3.0-or-later
// What a file really is, by its first bytes. Shared by the app tweak and the notification
// extension. Zalo may hand over a locked file it could not open, or a web page in place of
// a photo; neither is worth keeping.
#import <Foundation/Foundation.h>

static inline NSString *PVKindOfFile(NSString *path) {
	NSFileHandle *h = [NSFileHandle fileHandleForReadingAtPath:path];
	NSData *d = [h readDataOfLength:16];
	[h closeFile];
	if (d.length < 12) return nil;
	const uint8_t *b = (const uint8_t *)d.bytes;
	if (b[0] == 0xFF && b[1] == 0xD8) return @"jpg";
	if (!memcmp(b, "\x89PNG", 4)) return @"png";
	if (!memcmp(b, "GIF8", 4)) return @"gif";
	if (!memcmp(b, "RIFF", 4) && !memcmp(b + 8, "WEBP", 4)) return @"webp";
	if ((b[0] == 0xFF && b[1] == 0x0A) || !memcmp(b, "\0\0\0\x0cJXL ", 8)) return @"jxl";
	if (!memcmp(b, "#!AMR", 5)) return @"amr";
	if (!memcmp(b, "ID3", 3)) return @"mp3";
	if (b[0] == 0xFF && (b[1] & 0xF6) == 0xF0) return @"aac";
	if (b[0] == 0xFF && (b[1] & 0xE0) == 0xE0) return @"mp3";
	if (!memcmp(b, "caff", 4)) return @"caf";
	if (!memcmp(b, "RIFF", 4) && !memcmp(b + 8, "WAVE", 4)) return @"wav";
	if (!memcmp(b + 4, "ftyp", 4)) {
		if (!memcmp(b + 8, "M4A", 3)) return @"m4a";
		if (!memcmp(b + 8, "hei", 3) || !memcmp(b + 8, "mif1", 4) || !memcmp(b + 8, "hev", 3)) return @"heic";
		if (!memcmp(b + 8, "qt  ", 4)) return @"mov";
		return @"mp4";
	}
	return nil;
}
