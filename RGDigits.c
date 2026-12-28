// The ten digits, built from straight lines and arcs, at any height. Our own drawing: upright sides, round tops, and
// only straight parts that get longer. The proportions at each height follow measurements of a clock that grows this way.
// Units: a round digit of the smallest height is 147 high. y goes down from the top of the round digits.
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include "RGStretch.h"

enum { KN = 8 };
static const double kH[KN] = { 147, 175, 204, 264, 320, 380, 440, 560 };
typedef const double Row[KN];
static Row kV  = { 27, 28, 29, 31, 33, 35, 36, 37 };               // upright strokes
static Row kB  = { 23.5, 24.2, 26, 28, 29.8, 31.5, 33, 34.2 };     // level strokes
static Row kO  = { 2.5, 2.6, 2.8, 3, 3.3, 3.6, 3.8, 4.4 };         // flat digits are this much lower and higher
static Row kW[10] = {
    { 110, 112, 115, 120.5, 126, 131, 133, 133.5 }, { 63, 65, 68, 71, 75, 79, 81, 83 }, { 103, 104, 106.5, 112, 118, 123.5, 126.5, 128.5 },
    { 106, 108, 111, 116, 121.5, 127.5, 129.5, 130 }, { 115, 117, 119.5, 126, 133, 137.5, 140, 142 }, { 105, 107, 111, 118, 124, 130, 133, 134 },
    { 109, 112, 115, 121, 127, 132, 135.5, 136 }, { 99, 101, 104, 110, 115, 121, 124, 125 }, { 110, 112, 115, 121, 127.5, 132, 135, 136 }, { 109, 112, 115, 121, 127, 132, 135.5, 136 } };
static Row kHook = { 45, 51, 59.5, 75, 93, 110, 128, 164.5 };      // where the hook of 2 and 3 ends
static Row kHook6 = { 42, 49, 58, 75, 92, 110, 128, 163 };
static Row kLow3 = { 105, 122, 146, 185, 227, 269, 311, 397 };     // where the lower hook of 3 begins
static Row kWaist = { 60.5, 73, 87.5, 114, 139.5, 167, 195, 249 };  // the middle of 3 and 8: its upper side
static Row kBowl6 = { 50.5, 61, 74, 96, 117, 140, 164, 209 };
static Row kEnd5 = { 85, 101, 120, 151, 181, 216, 249, 314 };       // the three of 5 and that of 4 from the flat top
static Row kBowl5 = { 47.5, 59, 72, 93, 113, 137, 160, 204 };
static Row kLow5 = { 101, 120, 145, 184, 222, 266, 308, 390 };
static Row kBar4 = { 95, 113, 137, 179, 224, 270, 315, 409 };
static Row kRight4 = { 19, 19, 19.3, 20, 21, 21, 21, 22 };
static Row kFoot7 = { 39.5, 41, 43, 45, 47, 49, 50, 50 };
static Row kFlagY = { 25, 27, 29, 33, 35, 37, 38, 39 }, kFlagX = { 35, 36, 38, 40, 42, 44, 44.5, 46 }, kFlagL = { 50, 54, 58, 63, 68, 73, 75, 78.5 }, kFlagS = { 26, 28, 30, 33, 36, 38, 39, 40 };
static Row kMid2L = { 57, 56, 58, 59, 60, 61, 61, 60 };              // the slanted line of 2, half way down
static Row kBar3 = { 35, 35, 36, 37, 38, 40, 40, 40.5 };

static Row kApex4 = { 22, 25, 29, 36, 42, 48, 52, 58 };           // and how far down its open part begins

// Slanted strokes: this wide on a level line, to be as thick across as the upright ones at any slope.
static double Slant(double v, double slope) { return .97 * v * hypot(1, slope); }

static double At(const double *r, double h) {
    int i = 0; while (i < KN - 2 && h > kH[i + 1]) i++;
    return r[i] + (r[i + 1] - r[i]) * (h - kH[i]) / (kH[i + 1] - kH[i]);
}

typedef struct { RGOutline *o; int n, room, rooms, bad; } Pen;
static void P(Pen *p, double x, double y) {
    if (p->bad) return;
    if (p->n == p->room) {
        int r = p->room * 2 + 256; double *a = realloc(p->o->x, r * sizeof *a); if (a) p->o->x = a; double *b = realloc(p->o->y, r * sizeof *b); if (b) p->o->y = b;
        if (!a || !b) { p->bad = 1; return; }
        p->room = r;
    }
    p->o->x[p->n] = x; p->o->y[p->n++] = y;
}
// A straight line from the last point, with more points near its ends, for the rounding of corners.
static void Line(Pen *p, double x, double y) {
    if (p->bad || p->n <= p->o->start[p->o->count - 1]) { P(p, x, y); return; }
    double x0 = p->o->x[p->n - 1], y0 = p->o->y[p->n - 1], l = hypot(x - x0, y - y0);
    static const double near[] = { .8, 1.6, 2.6, 3.8, 5.2 };
    if (l < .01) return;
    if (l > 11) { for (int i = 0; i < 5; i++) P(p, x0 + (x - x0) * near[i] / l, y0 + (y - y0) * near[i] / l); for (int i = 4; i >= 0; i--) P(p, x - (x - x0) * near[i] / l, y - (y - y0) * near[i] / l); }
    P(p, x, y);
}
static void Begin(Pen *p) {
    if (p->o->count + 2 > p->rooms) { int *q = realloc(p->o->start, (p->rooms += 4) * sizeof *q); if (!q) { p->bad = 1; return; } p->o->start = q; }
    p->o->start[p->o->count++] = p->n;
}
static void End(Pen *p) {   // the closing line gets its points too
    if (p->bad) return;
    int s = p->o->start[p->o->count - 1]; double x = p->o->x[s], y = p->o->y[s];
    Line(p, x, y); if (p->n > s + 1) p->n--;
    p->o->start[p->o->count] = p->n;
}
// A quarter of a round top or bottom: from angle f to t in quarters, 0 right, 1 down, 2 left, 3 up. a wide, b high.
#define ROUND 2.27
static double Pw(double v, double n) { return (v < 0 ? -1 : 1) * pow(fabs(v), n); }
static void Arc(Pen *p, double cx, double cy, double a, double b, double f, double t, double n) {
    int k = (int)ceil(fabs(t - f) * 16);
    for (int i = 0; i <= k; i++) { double g = (f + (t - f) * i / k) * M_PI / 2; double c = cos(g), s = sin(g); if (fabs(c) < 1e-9) c = 0; if (fabs(s) < 1e-9) s = 0; double x = cx + a * Pw(c, 2 / n), y = cy + b * Pw(s, 2 / n); if (i) P(p, x, y); else Line(p, x, y); }
}
// The same, only as far as its x is beyond (side > 0) or before `to`. Gives the point there.
static double AngleAtX(double cx, double a, double x, double n) { double c = fmin(fmax(fabs((x - cx) / a), 0), 1); return acos(pow(c, n / 2)) / (M_PI / 2); }
static void Curve(Pen *p, double x1, double y1, double x2, double y2) {   // from the last point, bent towards (x1, y1)
    double x0 = p->o->x[p->n - 1], y0 = p->o->y[p->n - 1];
    for (int i = 1; i <= 24; i++) { double t = i / 24., u = 1 - t; P(p, u * u * x0 + 2 * u * t * x1 + t * t * x2, u * u * y0 + 2 * u * t * y1 + t * t * y2); }
}

// h: height of a round digit (147 the smallest), weight: how thick the strokes are, wide: how wide the digit is, 1: as measured.
// Fills `o` (free it with RGFree) and gives the width.
double RGDraw(int digit, double h, double weight, double wide, RGOutline *o) {
#define X(row) (At(row, h) * wide)
    memset(o, 0, sizeof *o);
    if (digit < 0 || digit > 9 || h < 100) return 0;
    Pen pen = { o, 0, 0, 0, 0 }, *p = &pen;
    double V = At(kV, h) * weight, B = .95 * V, W = X(kW[digit]) + (V - At(kV, h)) * (digit == 1 ? 1 : .7), f = At(kO, h), g = h - f;
    double a = W / 2, b = fmin(1.13 * a, h / 2 - 1), ai = a - V, bi = fmin(1.2 * ai, h / 2 - B - 1), n = ROUND, more = V - At(kV, h);
    const double C1 = 1.02, CB = 1.3;   // how round the waist of 3 and 8 is, outside and inside
    if (ai < 4 && digit != 1) return 0;
    switch (digit) {
    case 0:
        Begin(p); Arc(p, a, b, a, b, 2, 4, n); Arc(p, a, h - b, a, b, 0, 2, n); End(p);
        Begin(p); Arc(p, a, h - B - bi, ai, bi, 2, 0, n); Arc(p, a, B + bi, ai, bi, 4, 2, n); End(p);
        break;
    case 1: {
        double s = W - V, fy = At(kFlagY, h), fl = At(kFlagL, h) + more * .9, fs = At(kFlagS, h) + more * .9;
        Begin(p); Line(p, 0, f + fy); Line(p, X(kFlagX) + more * .2, f); Line(p, W, f); Line(p, W, g); Line(p, s, g); Line(p, s, f + fs); Line(p, 0, f + fl); End(p);
        break; }
    case 2: {
        double r = W - 2, ar = r / 2, br = fmin(1.13 * ar, h * .4), bar = g - B, hook = At(kHook, h), mid = h / 2;
        double xl = 4, ml = X(kMid2L) - more * .3, kl = (ml - xl) / (bar - mid);
        for (int i = 0; i < 4; i++) kl = fmax(kl, (r - xl - Slant(V, kl)) / (bar - .88 * br - .12 * h));   // wide ones: the bowl keeps its room
        double kr = kl, xr = xl + Slant(V, kl);
        double tr = bar - (r - xr) / kr, m = fmin(fmax(tr - br, .12 * h), .24 * h), top = fmin(br, tr - m);
        double ri = r - V, ali = ar - V, bli = fmin(1.2 * ali, h * .3), tl = bar - (ri - xl) / kl, mi = fmin(fmax(tl - B - bli, .12 * h), .24 * h), topi = fmin(B + bli, tl - mi);
        Begin(p); Line(p, 0, hook); Arc(p, ar, fmin(br, hook - .5), ar, fmin(br, hook - .5), 2, 3, n); Arc(p, ar, top, ar, top, 3, 4, n); Line(p, r, tr - m); Curve(p, r, tr, r - m * kr, tr + m);
        Line(p, xr, bar); Line(p, W, bar); Line(p, W, g); Line(p, 0, g); Line(p, 0, fmin(bar + xl / kl, g - 1)); Line(p, ri - mi * kl, tl + mi); Curve(p, ri, tl, ri, tl - mi);
        Arc(p, ar, topi, ali, topi - B, 4, 3, n); Arc(p, ar, B + fmin(bli, hook - B - .5), ali, fmin(bli, hook - B - .5), 3, 2, n); Line(p, V, hook); End(p);
        break; }
    case 3: case 8: {
        double c1 = At(kWaist, h) - (B - At(kB, h)) / 2, c2 = c1 + B, in = 3, au = a - in, r = W - in, bw = fmin(C1 * au, c2 / 2), bl = fmin(C1 * a, (h - c1) / 2), nw = 2.2, mid = (c1 + c2) / 2;
        double bu = fmin(1.13 * au, c2 - bw - 1), aui = au - V, bui = fmin(1.2 * aui, (c1 - B) / 2), biw = fmin(CB * aui, c1 - B - bui), bli = fmin(1.2 * ai, (h - B - c2) / 2), blw = fmin(CB * ai, h - B - c2 - bli);
        double bd = fmin(b, h - c1 - bl);   // two rounds above each other share the height there is (0.2.89: spikes and crossing lines in small clocks)
        // where the two round sides meet, at the right
        double u = pow(fmin(fmax((mid - (c2 - bw)) / bw, 0), 1), nw), q1 = asin(pow(u, .5)) / (M_PI / 2), v = pow(fmin(fmax((c1 + bl - mid) / bl, 0), 1), nw), q2 = asin(pow(v, .5)) / (M_PI / 2);
        double x1 = a + au * pow(1 - u, 1 / nw), x2 = a + a * pow(1 - v, 1 / nw), x = (x1 + x2) / 2;
        if (digit == 8) {
            Begin(p); Arc(p, a, bu, au, bu, 2, 4, n); Arc(p, a, c2 - bw, au, bw, 0, q1, nw); P(p, x, mid); Arc(p, a, c1 + bl, a, bl, 4 - q2, 4, nw);
            Arc(p, a, h - bd, a, bd, 0, 2, n); Arc(p, a, c1 + bl, a, bl, 2, 2 + q2, nw); P(p, W - x, mid); Arc(p, a, c2 - bw, au, bw, 2 - q1, 2, nw); End(p);
            Begin(p); Arc(p, a, c1 - biw, aui, biw, 2, 0, n); Arc(p, a, B + bui, aui, bui, 4, 2, n); End(p);
            Begin(p); Arc(p, a, h - B - bli, ai, bli, 2, 0, n); Arc(p, a, c2 + blw, ai, blw, 4, 2, n); End(p);
        } else {
            double l = 1.5, bar = X(kBar3) - more * .3, hook = At(kHook, h), low = At(kLow3, h);
            double hu = fmin(bu, hook - .5), hi = fmin(bui, hook - B - .5), lo = fmin(b, h - low - .5), li = fmin(bli, h - B - low - .5);
            Begin(p); Line(p, l, hook); Arc(p, (l + r) / 2, hu, (r - l) / 2, hu, 2, 3, n); Arc(p, (l + r) / 2, bu, (r - l) / 2, bu, 3, 4, n); Arc(p, a, c2 - bw, au, bw, 0, q1, nw); P(p, x, mid); Arc(p, a, c1 + bl, a, bl, 4 - q2, 4, nw);
            Arc(p, a, h - bd, a, bd, 0, 1, n); Arc(p, a, h - lo, a, lo, 1, 2, n); Line(p, 0, low); Line(p, V, low); Arc(p, a, h - B - li, ai, li, 2, 1, n); Arc(p, a, h - B - bli, ai, bli, 1, 0, n); Arc(p, a, c2 + blw, ai, blw, 4, 3, n);
            Line(p, bar, c2); Line(p, bar, c1); Arc(p, a, c1 - biw, r - V - a, biw, 1, 0, n); Arc(p, (l + r) / 2, B + bui, (r - l) / 2 - V, bui, 4, 3, n); Arc(p, (l + r) / 2, B + hi, (r - l) / 2 - V, hi, 3, 2, n); Line(p, l + V, hook); End(p);
        }
        break; }
    case 4: {
        double bar = At(kBar4, h) + f - (B - At(kB, h)) / 2, r = W - X(kRight4), s = r - V, high = bar - 4 - f, down = fmin(At(kApex4, h) * (.35 + .65 * weight), .4 * high);
        // The slanted line meets the upright one `down` below the top, whatever the width and the thickness.
        double k = V, slope = 0, x0 = s;
        for (int i = 0; i < 8; i++) { x0 = (s - k) / (1 - down / high); slope = x0 / high; k = Slant(V, slope); }
        double meet = f + down;
        Begin(p); Line(p, 0, bar - 4); Line(p, x0, f); Line(p, r, f); Line(p, r, bar); Line(p, W, bar); Line(p, W, bar + B); Line(p, r, bar + B); Line(p, r, g); Line(p, s, g); Line(p, s, bar + B); Line(p, 0, bar + B); End(p);
        Begin(p); Line(p, s, bar); Line(p, s, meet); Line(p, x0 + k - (bar - f) * slope, bar); End(p);
        break; }
    case 5: {
        double end = f + At(kEnd5, h), y = f + At(kBowl5, h), low = f + At(kLow5, h), xt = 9.5, xe = 2.5, s = V * .92, k = (xt - xe) / (end - f), cx = a;
        double e = s + xe, al = (cx - (xt + s - k * (y + 13 - f))) / fmin(fmax(.62 + (1 - weight) * .3, .5), .85), bl2 = fmin(.47 * W, .53 * (h - y)), bt = fmin(b, (h - y) / 2), bti = fmin(1.2 * ai, (h - y - 2 * B) / 2), wi = W - V, ac = (wi - e) / 2;
        double cr = xt + s - k * (y + 13 - f), q = AngleAtX(cx, al, cr, n);
        double cy = y + bl2 - bl2 * pow(sin(q * M_PI / 2), 2 / n);
        Begin(p); Line(p, xt, f); Line(p, W - 8, f); Line(p, W - 8, f + B); Line(p, xt + s - k * B, f + B); Line(p, cr, cy);
        Arc(p, cx, y + bl2, al, bl2, 2 + q, 3, n); Arc(p, cx, y + bt, a, bt, 3, 4, n); double lo = fmin(b, h - low - .5), li = fmin(bi, h - B - low - .5);
        double bd = fmin(b, h - y - bt), bdi = fmin(bi, h - y - 2 * B - bti);
        Arc(p, a, h - bd, a, bd, 0, 1, n); Arc(p, a, h - lo, a, lo, 1, 2, n); Line(p, 0, low); Line(p, V, low);
        Arc(p, a, h - B - li, ai, li, 2, 1, n); Arc(p, a, h - B - bdi, ai, bdi, 1, 0, n); double le = fmin(bti, end - y - B - .5); Arc(p, e + ac, y + B + bti, ac, bti, 4, 3, n); Arc(p, e + ac, y + B + le, ac, le, 3, 2, n); Line(p, e, end); Line(p, xe, end); End(p);
        break; }
    case 6: case 9: {
        double y = At(kBowl6, h), hook = At(kHook6, h), r = W - 2, ar = r / 2, cx = .53 * W, al = (cx - V) / fmin(fmax(.614 + (1 - weight) * .3, .5), .85), bl2 = fmin(.47 * W, .53 * (h - y)), bt = fmin(b, (h - y) / 2), bti = fmin(1.2 * ai, (h - y - 2 * B) / 2), bu = fmin(1.13 * ar, h - b), bui = 1.2 * (ar - V);
        double hu = fmin(bu, hook - .5), hi = fmin(bui, hook - B - .5);
        double q = AngleAtX(cx, al, V, n), cy = y + bl2 - bl2 * pow(sin(q * M_PI / 2), 2 / n);
        bui = fmin(bui, cy - B); hi = fmin(hi, fmax(bui, 1));
        double bd = fmin(b, h - y - bt), bdi = fmin(bi, h - y - 2 * B - bti);
        Begin(p); Arc(p, ar, bu, ar, bu, 2, 3, n); Arc(p, ar, hu, ar, hu, 3, 4, n); Line(p, r, hook); Line(p, r - V, hook); Arc(p, ar, B + hi, ar - V, hi, 4, 3, n); Arc(p, ar, B + bui, ar - V, bui, 3, 2, n); Line(p, V, cy);
        Arc(p, cx, y + bl2, al, bl2, 2 + q, 3, n); Arc(p, cx, y + bt, W - cx, bt, 3, 4, n); Arc(p, a, h - bd, a, bd, 0, 1, n); Arc(p, a, h - b, a, b, 1, 2, n); End(p);
        Begin(p); Arc(p, a, h - B - bdi, ai, bdi, 2, 0, n); Arc(p, a, y + B + bti, ai, bti, 4, 2, n); End(p);
        if (digit == 9) for (int i = 0; i < p->n; i++) { o->x[i] = W - o->x[i]; o->y[i] = h - o->y[i]; }
        break; }
    case 7: {
        double r = X(kFoot7) + more * .5, k = (W - r) / (g - f - B * .95), l = r - Slant(V, k);
        Begin(p); Line(p, 0, f); Line(p, W, f); Line(p, W, f + B * .95); Line(p, r, g); Line(p, l, g); Line(p, l + k * (g - f - B), f + B); Line(p, 0, f + B); End(p);
        break; }
    }
    if (p->bad || !o->count) { RGFree(o); return 0; }
    return W;
}

// What the clock is laid out with: room at the left and right of each digit, that of the colon, its dots.
static const double kLeft[10] = { 7.5, 5, 6.5, 5.5, 7, 7, 8, 3, 7, 7 }, kRight[10] = { 7.5, 12, 6, 5.5, 6, 4, 8, 4, 7, 7 };
static Row kGap = { 1, 1.05, 1.1, 1.18, 1.25, 1.35, 1.5, 1.5 }, kColon = { 47, 48, 50, 53, 55, 57, 59, 60 };
static Row kDot = { 30.5, 31.5, 33, 36, 38.5, 41, 43, 44.5 }, kDotAt = { .259, .265, .272, .28, .285, .288, .29, .292 };
double RGSpace(int digit, double h, int right) { return (right ? kRight : kLeft)[digit] * At(kGap, h); }
double RGColon(double h, double *dot, double *at) { *dot = At(kDot, h); *at = At(kDotAt, h) * h; return At(kColon, h); }
double RGInset(double h) { return At(kO, h); }
