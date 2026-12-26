// SPDX-License-Identifier: GPL-3.0-or-later
// PVSeal — a backup file under a password. Written for Zalỏ Business by iOSVN.
//
// The file is locked where it lies, so no second copy is needed on a full phone:
//   data      AES-256 in counter mode, counter starting at the 16 bytes "nonce"
//   trailer   68 bytes: "PVSEAL01", rounds (32 bits, little end first), salt 16, nonce 16, proof 24
// PBKDF2-HMAC-SHA256(password, salt, rounds) gives 64 bytes: the AES key, then the key of
// HMAC-SHA256 over data + the trailer up to the proof; its first 24 bytes are the proof.
#ifndef PVSEAL_H
#define PVSEAL_H
#include <stdint.h>
#include <stdbool.h>
#include <stdio.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef enum { PVSealOK = 0, PVSealFile = 1, PVSealNone = 2, PVSealWrong = 3, PVSealStopped = 4 } PVSealAnswer;
/// done and total in bytes; NO stops. May be NULL.
typedef bool (*PVSealTell)(void *who, uint64_t done, uint64_t total);
bool PVSealedFile(const char *path);
PVSealAnswer PVSealLock(const char *path, const char *password, PVSealTell tell, void *who);
/// Nothing in the file changes before the password has proved right and the file whole.
PVSealAnswer PVSealOpen(const char *path, const char *password, PVSealTell tell, void *who);
/// PBKDF2-HMAC-SHA256, 32 bytes.
bool PVSealStretch(const char *password, const uint8_t *salt, size_t saltLength, uint32_t rounds, uint8_t out[32]);
bool PVSealSame(const uint8_t *a, const uint8_t *b, size_t n);   // takes as long whatever differs
#ifdef __cplusplus
}
#endif
#endif
