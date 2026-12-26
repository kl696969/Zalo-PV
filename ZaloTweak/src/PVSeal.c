// SPDX-License-Identifier: GPL-3.0-or-later
// PVSeal — see PVSeal.h. Written for Zalỏ Business by iOSVN.
#include "PVSeal.h"
#include <CommonCrypto/CommonCrypto.h>
#include <CommonCrypto/CommonRandom.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

enum { kTrailer = 68, kSigned = 44, kProof = 24, kPart = 1 << 18, kRounds = 600000 };
static const char kSign[8] = { 'P', 'V', 'S', 'E', 'A', 'L', '0', '1' };

static uint32_t get32(const uint8_t *p) { return (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24; }

bool PVSealSame(const uint8_t *a, const uint8_t *b, size_t n) {
    uint8_t d = 0;
    for (size_t i = 0; i < n; i++) d |= a[i] ^ b[i];
    return d == 0;
}
bool PVSealStretch(const char *password, const uint8_t *salt, size_t saltLength, uint32_t rounds, uint8_t out[32]) {
    return CCKeyDerivationPBKDF(kCCPBKDF2, password, strlen(password), salt, saltLength, kCCPRFHmacAlgSHA256, rounds, out, 32) == kCCSuccess;
}
static bool keysFor(const char *password, const uint8_t *trailer, uint8_t keys[64]) {
    return password && *password &&
        CCKeyDerivationPBKDF(kCCPBKDF2, password, strlen(password), trailer + 12, 16, kCCPRFHmacAlgSHA256, get32(trailer + 8), keys, 64) == kCCSuccess;
}
static bool sizeOf(FILE *f, uint64_t *size) {
    if (fseeko(f, 0, SEEK_END) != 0) return false;
    off_t n = ftello(f);
    if (n < 0) return false;
    *size = (uint64_t)n;
    return true;
}
static bool trailerOf(FILE *f, uint64_t size, uint8_t t[kTrailer]) {
    if (size < kTrailer || fseeko(f, (off_t)(size - kTrailer), SEEK_SET) != 0 || fread(t, 1, kTrailer, f) != kTrailer) return false;
    uint32_t rounds = get32(t + 8);
    return memcmp(t, kSign, 8) == 0 && rounds >= 1000 && rounds <= 20000000;
}
bool PVSealedFile(const char *path) {
    FILE *f = path ? fopen(path, "rb") : NULL;
    if (!f) return false;
    uint64_t size = 0; uint8_t t[kTrailer];
    bool yes = sizeOf(f, &size) && trailerOf(f, size, t);
    fclose(f);
    return yes;
}

// Goes through the data once: turns it (in place) and/or sums it up.
static PVSealAnswer pass(FILE *f, uint64_t bytes, const uint8_t *trailer, const uint8_t keys[64], bool turn, uint8_t proof[32],
                         PVSealTell tell, void *who, uint64_t before, uint64_t total) {
    uint8_t *part = malloc(kPart), *made = malloc(kPart);
    CCCryptorRef c = NULL;
    CCHmacContext h;
    PVSealAnswer answer = part && made ? PVSealOK : PVSealFile;
    if (answer == PVSealOK && turn &&
        CCCryptorCreateWithMode(kCCEncrypt, kCCModeCTR, kCCAlgorithmAES, ccNoPadding, trailer + 28, keys, kCCKeySizeAES256, NULL, 0, 0, kCCModeOptionCTR_BE, &c) != kCCSuccess)
        answer = PVSealFile;
    if (proof) CCHmacInit(&h, kCCHmacAlgSHA256, keys + 32, 32);
    for (uint64_t at = 0; answer == PVSealOK && at < bytes;) {
        size_t n = bytes - at < kPart ? (size_t)(bytes - at) : (size_t)kPart, out = 0;
        if (fseeko(f, (off_t)at, SEEK_SET) != 0 || fread(part, 1, n, f) != n) { answer = PVSealFile; break; }
        if (turn) {
            if (CCCryptorUpdate(c, part, n, made, kPart, &out) != kCCSuccess || out != n ||
                fseeko(f, (off_t)at, SEEK_SET) != 0 || fwrite(made, 1, n, f) != n) { answer = PVSealFile; break; }
        }
        if (proof) CCHmacUpdate(&h, turn ? made : part, n);
        at += n;
        if (tell && !tell(who, before + at, total)) answer = PVSealStopped;
    }
    if (proof && answer == PVSealOK) { CCHmacUpdate(&h, trailer, kSigned); CCHmacFinal(&h, proof); }
    if (c) CCCryptorRelease(c);
    free(part); free(made);
    return answer;
}

PVSealAnswer PVSealLock(const char *path, const char *password, PVSealTell tell, void *who) {
    FILE *f = path ? fopen(path, "r+b") : NULL;
    if (!f) return PVSealFile;
    uint64_t size = 0;
    uint8_t t[kTrailer], keys[64], proof[32];
    memcpy(t, kSign, 8);
    t[8] = kRounds & 255; t[9] = kRounds >> 8 & 255; t[10] = kRounds >> 16 & 255; t[11] = kRounds >> 24 & 255;
    PVSealAnswer answer = PVSealFile;
    if (sizeOf(f, &size) && CCRandomGenerateBytes(t + 12, 32) == kCCSuccess && keysFor(password, t, keys)) {
        answer = pass(f, size, t, keys, true, proof, tell, who, 0, size);
        if (answer == PVSealOK) {
            memcpy(t + kSigned, proof, kProof);
            if (fseeko(f, (off_t)size, SEEK_SET) != 0 || fwrite(t, 1, kTrailer, f) != kTrailer) answer = PVSealFile;
        }
    }
    memset(keys, 0, sizeof keys);
    if (fclose(f) != 0 && answer == PVSealOK) answer = PVSealFile;
    return answer;
}

PVSealAnswer PVSealOpen(const char *path, const char *password, PVSealTell tell, void *who) {
    FILE *f = path ? fopen(path, "r+b") : NULL;
    if (!f) return PVSealFile;
    uint64_t size = 0;
    uint8_t t[kTrailer], keys[64], proof[32];
    PVSealAnswer answer = PVSealFile;
    if (sizeOf(f, &size)) {
        if (!trailerOf(f, size, t)) answer = PVSealNone;
        else if (!keysFor(password, t, keys)) answer = PVSealWrong;
        else {
            uint64_t bytes = size - kTrailer;
            answer = pass(f, bytes, t, keys, false, proof, tell, who, 0, bytes * 2);
            if (answer == PVSealOK && !PVSealSame(proof, t + kSigned, kProof)) answer = PVSealWrong;
            if (answer == PVSealOK) answer = pass(f, bytes, t, keys, true, NULL, tell, who, bytes, bytes * 2);
            if (answer == PVSealOK && (fflush(f) != 0 || ftruncate(fileno(f), (off_t)bytes) != 0)) answer = PVSealFile;
        }
    }
    memset(keys, 0, sizeof keys);
    if (fclose(f) != 0 && answer == PVSealOK) answer = PVSealFile;
    return answer;
}
