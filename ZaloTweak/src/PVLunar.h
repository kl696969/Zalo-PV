// SPDX-License-Identifier: GPL-3.0-or-later
// PVLunar — the Vietnamese lunar calendar, reckoned on the phone for UTC+7.
// Written for Zalỏ Business by iOSVN.
#ifndef PVLUNAR_H
#define PVLUNAR_H
#include <stdbool.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct { int day, month, year; bool leap; } PVLunarDate;
int PVDayNumber(int day, int month, int year);              // days, 1 January 2000 = 2451545
void PVDayFromNumber(int number, int *day, int *month, int *year);
/// Good for the years 1800 to 2199. zone: hours before Greenwich, 7 for Vietnam.
PVLunarDate PVLunarOf(int number, double zone);
/// 0 when there is no such day.
int PVLunarToNumber(PVLunarDate date, double zone);
/// 0 to 11 for the longitude of the sun in steps of 30 degrees, at the start of the day after `number`.
int PVSunSign(int number, double zone);
#ifdef __cplusplus
}
#endif
#endif
