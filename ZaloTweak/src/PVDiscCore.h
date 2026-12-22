// SPDX-License-Identifier: GPL-3.0-or-later
// A round coloured button painted in one piece (disc and white sign together) taken
// apart: the sign alone, and the colour of the disc, so that glass can be the disc.
// Plain C, so that the same code runs in a desktop check.
#pragma once
#include <math.h>

// px: premultiplied RGBA. Rewritten to the white sign on nothing. Returns 0, with px
// untouched, when the picture is not a coloured disc with a pale sign on it.
static inline int pvLiftDisc(unsigned char *px, int w, int h, float colour[3]) {
    int x0 = w, x1 = -1, y0 = h, y1 = -1;
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) if (px[4*(y*w+x)+3] > 128) {
        if (x < x0) x0 = x;
        if (x > x1) x1 = x;
        if (y < y0) y0 = y;
        if (y > y1) y1 = y;
    }
    float bw = x1-x0+1, bh = y1-y0+1;
    if (bw < 16 || bh < 16 || fabsf(bw-bh) > .08f*bw) return 0;
    float cx = (x0+x1)/2.f, cy = (y0+y1)/2.f, r = (bw < bh ? bw : bh)/2;
    // The rim of the disc: its colour, which may run from top to bottom.
    enum { N = 96 };
    float rim[N][4]; int n = 0;
    double sy = 0, syy = 0, s[3] = {0}, sc[3] = {0};
    for (int i = 0; i < N; i++) {
        float a = i*6.2831853f/N;
        int x = (int)lroundf(cx+cosf(a)*r*.88f), y = (int)lroundf(cy+sinf(a)*r*.88f);
        if (x < 0 || y < 0 || x >= w || y >= h) return 0;
        unsigned char *p = px+4*(y*w+x);
        if (p[3] < 230) continue;
        for (int c = 0; c < 3; c++) rim[n][c] = p[c]/255.f;
        rim[n][3] = (y-cy)/r;
        sy += rim[n][3]; syy += rim[n][3]*rim[n][3];
        for (int c = 0; c < 3; c++) { s[c] += rim[n][c]; sc[c] += rim[n][c]*rim[n][3]; }
        n++;
    }
    if (n < N*.85f) return 0;
    double det = n*syy-sy*sy;
    float base[3], slope[3];
    for (int c = 0; c < 3; c++) {
        slope[c] = det > 1e-6 ? (float)((n*sc[c]-sy*s[c])/det) : 0;
        base[c] = (float)(s[c]/n-slope[c]*sy/n);
    }
    int stray = 0;
    for (int i = 0; i < n; i++) for (int c = 0; c < 3; c++)
        if (fabsf(base[c]+slope[c]*rim[i][3]-rim[i][c]) > .16f) { stray++; break; }
    if (stray > n*.15f) return 0;
    int low = 0;
    float top = base[0];
    for (int c = 1; c < 3; c++) { if (base[c] < base[low]) low = c; if (base[c] > top) top = base[c]; }
    if (top-base[low] < .18f || base[low] > .75f) return 0;   // grey, or as pale as its sign
    float inside = 0, sign = 0;
    for (int pass = 0; pass < 2; pass++) {
        for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
            unsigned char *p = px+4*(y*w+x);
            float d = sqrtf((x-cx)*(x-cx)+(y-cy)*(y-cy))/r, t = 0;
            if (p[3] > 8 && d < .86f) {
                float back = base[low]+slope[low]*(y-cy)/r;
                t = (p[low]/(float)p[3]-back-.07f)/(.92f-back);
                t = t < 0 ? 0 : t > 1 ? 1 : t;
                t *= p[3]/255.f;
            }
            if (!pass) { if (d < .86f) { inside++; sign += t; } }
            else p[0] = p[1] = p[2] = p[3] = (unsigned char)lroundf(t*255);
        }
        if (!pass && (sign < .015f*inside || sign > .7f*inside)) return 0;
    }
    for (int c = 0; c < 3; c++) colour[c] = base[c] < 0 ? 0 : base[c] > 1 ? 1 : base[c];
    return 1;
}
