// SPDX-License-Identifier: GPL-3.0-or-later
// PVLunar — see PVLunar.h. Written for Zalỏ Business by iOSVN.
//
// The calendar by its rules: a month begins on the day of the new moon; the eleventh month
// holds the winter solstice; between two solstices with thirteen months, the first one in
// which the sun enters no new sign is the leap month. Positions of sun and moon after
// Jean Meeus, Astronomical Algorithms, chapters 25 and 49.
#include "PVLunar.h"
#include <math.h>

static double rad(double deg) { return deg * M_PI / 180; }

int PVDayNumber(int d, int m, int y) {
    int a = (14 - m) / 12, yy = y + 4800 - a, mm = m + 12 * a - 3;
    return d + (153 * mm + 2) / 5 + 365 * yy + yy / 4 - yy / 100 + yy / 400 - 32045;
}
void PVDayFromNumber(int n, int *d, int *m, int *y) {
    int a = n + 32044, b = (4 * a + 3) / 146097, c = a - 146097 * b / 4, e = (4 * c + 3) / 1461, f = c - 1461 * e / 4, g = (5 * f + 2) / 153;
    *d = f - (153 * g + 2) / 5 + 1; *m = g + 3 - 12 * (g / 10); *y = 100 * b + e - 4800 + g / 10;
}
// How far the earth's turning is behind even time, in days (Espenak and Meeus).
static double behind(double jd) {
    double y = 2000 + (jd - 2451545) / 365.25, t, s;
    if (y < 1860) { t = y - 1800; s = 13.72 - .332447 * t + .0068612 * t * t + .0041116 * pow(t, 3) - .00037436 * pow(t, 4) + .0000121272 * pow(t, 5) - .0000001699 * pow(t, 6) + .000000000875 * pow(t, 7); }
    else if (y < 1900) { t = y - 1860; s = 7.62 + .5737 * t - .251754 * t * t + .01680668 * pow(t, 3) - .0004473624 * pow(t, 4) + pow(t, 5) / 233174; }
    else if (y < 1920) { t = y - 1900; s = -2.79 + 1.494119 * t - .0598939 * t * t + .0061966 * pow(t, 3) - .000197 * pow(t, 4); }
    else if (y < 1941) { t = y - 1920; s = 21.20 + .84493 * t - .0761 * t * t + .0020936 * pow(t, 3); }
    else if (y < 1961) { t = y - 1950; s = 29.07 + .407 * t - t * t / 233 + pow(t, 3) / 2547; }
    else if (y < 1986) { t = y - 1975; s = 45.45 + 1.067 * t - t * t / 260 - pow(t, 3) / 718; }
    else if (y < 2005) { t = y - 2000; s = 63.86 + .3345 * t - .060374 * t * t + .0017275 * pow(t, 3) + .000651814 * pow(t, 4) + .00002373599 * pow(t, 5); }
    else if (y < 2050) { t = y - 2000; s = 62.92 + .32217 * t + .005589 * t * t; }
    else { t = (y - 1820) / 100; s = -20 + 32 * t * t - .5628 * (2150 - y); }
    return s / 86400;
}
// The k-th new moon after that of 6 January 2000, as a Julian date in universal time.
static double newMoon(int k) {
    double T = k / 1236.85, T2 = T * T, T3 = T2 * T, T4 = T3 * T;
    double jde = 2451550.09766 + 29.530588861 * k + .00015437 * T2 - .000000150 * T3 + .00000000073 * T4;
    double E = 1 - .002516 * T - .0000074 * T2;
    double M = rad(2.5534 + 29.10535670 * k - .0000014 * T2 - .00000011 * T3);
    double N = rad(201.5643 + 385.81693528 * k + .0107582 * T2 + .00001238 * T3 - .000000058 * T4);   // the moon's own
    double F = rad(160.7108 + 390.67050284 * k - .0016118 * T2 - .00000227 * T3 + .000000011 * T4);
    double O = rad(124.7746 - 1.56375588 * k + .0020672 * T2 + .00000215 * T3);
    jde += -.40720 * sin(N) + .17241 * E * sin(M) + .01608 * sin(2 * N) + .01039 * sin(2 * F) + .00739 * E * sin(N - M)
         - .00514 * E * sin(N + M) + .00208 * E * E * sin(2 * M) - .00111 * sin(N - 2 * F) - .00057 * sin(N + 2 * F)
         + .00056 * E * sin(2 * N + M) - .00042 * sin(3 * N) + .00042 * E * sin(M + 2 * F) + .00038 * E * sin(M - 2 * F)
         - .00024 * E * sin(2 * N - M) - .00017 * sin(O) - .00007 * sin(N + 2 * M) + .00004 * sin(2 * N - 2 * F)
         + .00004 * sin(3 * M) + .00003 * sin(N + M - 2 * F) + .00003 * sin(2 * N + 2 * F) - .00003 * sin(N + M + 2 * F)
         + .00003 * sin(N - M + 2 * F) - .00002 * sin(N - M - 2 * F) - .00002 * sin(3 * N + M) + .00002 * sin(4 * N);
    static const double pull[14][3] = {   // the planets: start, speed, days
        { 299.77, .107408, .000325 }, { 251.88, .016321, .000165 }, { 251.83, 26.651886, .000164 }, { 349.42, 36.412478, .000126 },
        { 84.66, 18.206239, .000110 }, { 141.74, 53.303771, .000062 }, { 207.14, 2.453732, .000060 }, { 154.84, 7.306860, .000056 },
        { 34.52, 27.261239, .000047 }, { 207.19, .121824, .000042 }, { 291.34, 1.844379, .000040 }, { 161.72, 24.198154, .000037 },
        { 239.56, 25.513099, .000035 }, { 331.55, 3.592518, .000023 } };
    for (int i = 0; i < 14; i++) jde += pull[i][2] * sin(rad(pull[i][0] + pull[i][1] * k - (i ? 0 : .009173 * T2)));
    return jde - behind(jde);
}
static int newMoonDay(int k, double zone) { return (int)floor(newMoon(k) + .5 + zone / 24); }

// Apparent longitude of the sun in degrees, good to about a hundredth of one.
static double sun(double jd) {
    double T = (jd + behind(jd) - 2451545) / 36525, T2 = T * T;
    double L = 280.46646 + 36000.76983 * T + .0003032 * T2, M = rad(357.52911 + 35999.05029 * T - .0001537 * T2);
    double C = (1.914602 - .004817 * T - .000014 * T2) * sin(M) + (.019993 - .000101 * T) * sin(2 * M) + .000289 * sin(3 * M);
    double at = L + C - .00569 - .00478 * sin(rad(125.04 - 1934.136 * T));
    at = fmod(at, 360);
    return at < 0 ? at + 360 : at;
}
int PVSunSign(int number, double zone) { return (int)(sun(number + .5 - zone / 24) / 30); }

// First day of the eleventh month of a year.
static int eleventh(int year, double zone) {
    int last = PVDayNumber(31, 12, year), k = (int)floor((last - 2451550.1) / 29.530588861) + 1;
    while (newMoonDay(k, zone) > last) k--;
    // The solstice is where the sun enters 270 degrees: it has to lie in this month.
    int day = newMoonDay(k, zone);
    if (PVSunSign(day - 1, zone) >= 9) day = newMoonDay(k - 1, zone);
    return day;
}
static int moonNear(int day, double zone) {      // the k whose month begins on that day
    int k = (int)floor((day - 2451550.1) / 29.530588861 + .5);
    while (newMoonDay(k, zone) > day) k--;
    while (newMoonDay(k + 1, zone) <= day) k++;
    return k;
}
// Which of the months after the eleventh is the leap one, 0 for none.
static int leapAfter(int k, int next, double zone) {
    if (newMoonDay(k + 12, zone) >= next) return 0;
    for (int i = 1; i < 13; i++)
        if (PVSunSign(newMoonDay(k + i, zone) - 1, zone) == PVSunSign(newMoonDay(k + i + 1, zone) - 1, zone)) return i;
    return 0;
}
PVLunarDate PVLunarOf(int number, double zone) {
    int d, m, y;
    PVDayFromNumber(number, &d, &m, &y);
    int from = eleventh(y, zone), to;
    if (from > number) { to = from; from = eleventh(y - 1, zone); } else { to = eleventh(y + 1, zone); y++; }
    // y is now the lunar year that most of these months belong to
    int k = moonNear(from, zone), now = moonNear(number, zone), i = now - k, leap = leapAfter(k, to, zone);
    PVLunarDate out = { number - newMoonDay(now, zone) + 1, 0, 0, leap && i == leap };
    if (leap && i >= leap) i--;
    out.month = (i + 10) % 12 + 1;
    out.year = i < 2 ? y - 1 : y;
    return out;
}
int PVLunarToNumber(PVLunarDate a, double zone) {
    if (a.day < 1 || a.day > 30 || a.month < 1 || a.month > 12) return 0;
    int from = eleventh(a.month > 10 ? a.year : a.year - 1, zone), to = eleventh(a.month > 10 ? a.year + 1 : a.year, zone);
    int k = moonNear(from, zone), i = (a.month + 1) % 12, leap = leapAfter(k, to, zone);
    if (a.leap && (!leap || i + 1 != leap)) return 0;
    if (leap && (a.leap || i >= leap)) i++;
    int day = newMoonDay(k + i, zone) + a.day - 1;
    return day < newMoonDay(k + i + 1, zone) ? day : 0;
}
