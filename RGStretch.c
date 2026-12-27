// Makes a digit taller the way iOS 27 does: bars and the tops of bowls keep their thickness and shape, only the
// parts that run up and down get longer. Works on any outline, so on any font. No system calls: tested off the phone too.
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include "RGStretch.h"

#define N 512
#ifndef RG_K
#define RG_BEND .16
#define RG_UP .55
#define RG_K 30.   // how strictly only upright parts grow
#define RG_P .5
#define RG_S .06
#define RG_R .06
#define RG_CORNER .5
#endif

static double Lo(const RGOutline *o, int c) { double m = 1e9; for (int i = o->start[c]; i < o->start[c + 1]; i++) m = fmin(m, o->y[i]); return m; }
static double Hi(const RGOutline *o, int c) { double m = -1e9; for (int i = o->start[c]; i < o->start[c + 1]; i++) m = fmax(m, o->y[i]); return m; }

typedef struct { double x; int up; } Cross;
static int ByX(const void *a, const void *b) { double d = ((const Cross *)a)->x - ((const Cross *)b)->x; return d < 0 ? -1 : d > 0; }

// The widest unbroken ink at one height.
double RGInkAt(const RGOutline *o, double y) {
    Cross x[64]; int n = 0;
    for (int c = 0; c < o->count; c++) {
        int s = o->start[c], k = o->start[c + 1] - s;
        for (int i = 0; i < k && n < 64; i++) {
            int a = s + i, b = s + (i + 1) % k;
            if ((o->y[a] <= y) == (o->y[b] <= y)) continue;
            x[n].x = o->x[a] + (y - o->y[a]) / (o->y[b] - o->y[a]) * (o->x[b] - o->x[a]);
            x[n++].up = o->y[b] > o->y[a] ? 1 : -1;
        }
    }
    qsort(x, n, sizeof *x, ByX);
    double widest = 0, from = 0; int w = 0;
    for (int i = 0; i < n; i++) { if (!w) from = x[i].x; w += x[i].up; if (!w) widest = fmax(widest, x[i].x - from); }
    return widest;
}

// Rounds the bends of one contour, not its corners: between two corners the line is laid out evenly and every point
// becomes the average of those around it.
static void Round(double *x, double *y, int k, double tall, double reach, double corner) {
    if (k < 12) return;
    double *L = malloc((k + 1) * sizeof *L), *px = malloc((2 * k + 1) * sizeof *px), *py = malloc((2 * k + 1) * sizeof *py); char *fix = calloc(k, 1);
    if (!L || !px || !py || !fix) { free(L); free(px); free(py); free(fix); return; }
    L[0] = 0; for (int i = 0; i < k; i++) L[i + 1] = L[i] + hypot(x[(i + 1) % k] - x[i], y[(i + 1) % k] - y[i]);
    double all = L[k], win = .012 * tall; int fixed = 0, first = -1;
    for (int i = 0; i < k; i++) {   // the direction a little before and a little after
        double ax = 0, ay = 0, bx = 0, by = 0, t = 0;
        for (int j = 1; j < k && t < win; j++) { int a = (i - j + k) % k, b = (i - j + 1 + k) % k; double q = hypot(x[b] - x[a], y[b] - y[a]); t += q; ax = x[b] - x[a]; ay = y[b] - y[a]; if (t >= win) break; }
        t = 0;
        for (int j = 0; j < k - 1 && t < win; j++) { int a = (i + j) % k, b = (i + j + 1) % k; double q = hypot(x[b] - x[a], y[b] - y[a]); t += q; bx = x[b] - x[a]; by = y[b] - y[a]; if (t >= win) break; }
        double turn = fabs(atan2(ax * by - ay * bx, ax * bx + ay * by));
        if (turn > corner) { fix[i] = 1; fixed++; if (first < 0) first = i; }
    }
    int start = first < 0 ? 0 : first;
    for (int q = 0; q < k;) {
        int i = (start + q) % k;
        if (fixed && fix[i] && fix[(i + 1) % k]) { q++; continue; }
        // a run from i to the next corner, or all around
        int n = 1; while (q + n < k && !(fixed && fix[(i + n) % k])) n++;
        int last = fixed ? n : k;   // points i .. i+last, the ends stay
        if (last < 4) { q += n; continue; }
        double run = fixed ? 0 : all; if (fixed) for (int j = 0; j < last; j++) { int a = (i + j) % k, b = (i + j + 1) % k; run += hypot(x[b] - x[a], y[b] - y[a]); }
        double step = run / last; if (step <= 0) { q += n; continue; }
        int j = 0; double at = 0, len = 0;
        for (int m = 0; m <= last; m++) {   // evenly spaced
            double want = m * step;
            for (;;) { int a = (i + j) % k, b = (i + j + 1) % k; len = hypot(x[b] - x[a], y[b] - y[a]); if (at + len >= want || j >= last - 1) break; at += len; j++; }
            int a = (i + j) % k, b = (i + j + 1) % k; double t = len > 0 ? fmin(fmax((want - at) / len, 0), 1) : 0;
            px[m] = x[a] + (x[b] - x[a]) * t; py[m] = y[a] + (y[b] - y[a]) * t;
        }
        double sg = reach / step; int far = (int)ceil(sg * 2.6);
        for (int m = fixed ? 1 : 0; m < last; m++) {
            double sx = 0, sy = 0, sw = 0;
            for (int d = -far; d <= far; d++) {
                int g = m + d; double vx, vy, w = exp(-d * d / (2 * sg * sg));
                if (!fixed) { g = ((g % last) + last) % last; vx = px[g]; vy = py[g]; }
                else if (g < 0) { g = -g > last ? last : -g; vx = 2 * px[0] - px[g]; vy = 2 * py[0] - py[g]; }
                else if (g > last) { g = 2 * last - g; if (g < 0) g = 0; vx = 2 * px[last] - px[g]; vy = 2 * py[last] - py[g]; }
                else { vx = px[g]; vy = py[g]; }
                sx += vx * w; sy += vy * w; sw += w;
            }
            x[(i + m) % k] = sx / sw; y[(i + m) % k] = sy / sw;
        }
        q += n;
    }
    free(L); free(px); free(py); free(fix);
}

// How a change of height is shared out from bottom to top: m[0] = 0 ... m[N] = 1. Returns 0 if it can't be told.
static int Shares(const RGOutline *o, double lo, double hi, double stem, double *m) {
    static double d[N], ink[N], w[N], z[N], bent[N];   // main thread only
    for (int i = 0; i < N; i++) { d[i] = 1; bent[i] = 0; w[i] = 0; ink[i] = RGInkAt(o, lo + (i + .5) / N * (hi - lo)); }
    // How upright the outline is at each height, at its flattest point.
    for (int c = 0; c < o->count; c++) {
        int st = o->start[c], k = o->start[c + 1] - st;
        if (k < 3) continue;
        double *dx = calloc(k, sizeof *dx), *dy = calloc(k, sizeof *dy), *len = calloc(k, sizeof *len); char *cut = calloc(k, 1);
        if (!dx || !dy || !len || !cut) { free(dx); free(dy); free(len); free(cut); return 0; }
        for (int i = 0; i < k; i++) { int a = st + i, b = st + (i + 1) % k; dx[i] = o->x[b] - o->x[a]; dy[i] = o->y[b] - o->y[a]; len[i] = hypot(dx[i], dy[i]) + 1e-12; }
#define FLAT(i) (fabs(dy[i]) < .35 * len[i])
        // A straight flat cut no longer than about a stroke, with both corners turning the same way, ends a stroke: not a bar.
        int first = 0; while (first < k && FLAT(first)) first++;
        for (int q = 0; q < k && first < k; q++) {
            int i = (first + q) % k;
            if (!FLAT(i)) continue;
            int e = q; double X = 0, Y = 0, L = 0;
            while (e < k && FLAT((first + e) % k)) { int j = (first + e) % k; X += dx[j]; Y += dy[j]; L += len[j]; e++; }
            int p = (i + k - 1) % k, n = (first + e) % k; double D = hypot(X, Y);
            if (D < 1.35 * stem && L < D * 1.004 && (dx[p] * Y - dy[p] * X) * (X * dy[n] - Y * dx[n]) > 0) for (int j = q; j < e; j++) cut[(first + j) % k] = 1;
            q = e - 1;
        }
        for (int i = 0; i < k; i++) {
            if (cut[i] || len[i] < 1e-9) continue;
            double a = o->y[st + i], b = a + dy[i]; if (a > b) { double t = a; a = b; b = t; }
            int f = (int)floor((a - lo) / (hi - lo) * (N - 1)), g = (int)ceil((b - lo) / (hi - lo) * (N - 1));
            for (int j = f < 0 ? 0 : f; j <= g && j < N; j++) d[j] = fmin(d[j], fabs(dy[i]) / len[i]);
        }
        // How much the line bends there, over a piece of a tenth of the height; corners don't count.
        for (int i = 0; i < k; i++) {
            double fx = 0, fy = 0, gx = 0, gy = 0, t = 0; int a = i, half = 0;
            while (t < .05 * (hi - lo) && half++ < k) { a = (a + k - 1) % k; fx += dx[a]; fy += dy[a]; t += len[a]; }
            t = 0; int b = i; half = 0;
            while (t < .05 * (hi - lo) && half++ < k) { gx += dx[b]; gy += dy[b]; t += len[b]; b = (b + 1) % k; }
            double turn = fabs(atan2(fx * gy - fy * gx, fx * gx + fy * gy)), sharp = fabs(atan2(dx[(i + k - 1) % k] * dy[i] - dy[(i + k - 1) % k] * dx[i], dx[(i + k - 1) % k] * dx[i] + dy[(i + k - 1) % k] * dy[i]));
            if (sharp > .4 || turn > 1) continue;
            int j = (int)((o->y[st + i] - lo) / (hi - lo) * (N - 1));
            for (int m = j - N / 40; m <= j + N / 40; m++) if (m >= 0 && m < N) bent[m] = fmax(bent[m], turn);
        }
        free(dx); free(dy); free(len); free(cut);
    }
    // Between two flat places lies either a bar, which stays, or a piece that grows with its height.
    double all = 0;
    for (int i = 0; i < N; i++) {
        if (d[i] < .3) continue;
        int j = i; double fat = 0; while (j < N && d[j] >= .3) j++;
        fat = ink[(i + j) / 2];
        int bar = (double)(j - i) / N * (hi - lo) < 1.3 * stem && fat > 1.5 * stem;
        if (j - i > N * .06 && !bar) {
            double sum = 0;
            // A long slanted line, as in 2, 4 and 7: it grows evenly, with the bend that leads into it, up to where that runs upright.
            int from = -1, to = -1, slant = 0;
            for (int q = i; q < j; q++) if (bent[q] < RG_BEND * .7 && d[q] < .96) { slant++; if (from < 0) from = q; to = q; }
            if (slant < .3 * (j - i)) from = -1;
            else {
                while (to < j - 1 && d[to] < .985) to++;
                while (from > i && d[from] < .985) from--;
            }
            for (int q = i; q < j; q++) {
                // Round parts stay round: they grow only where they run straight up. Straight lines grow all along.
                double line = fmin(fmax((RG_BEND - bent[q]) / (RG_BEND * .6), 0), 1), side = pow(d[q], RG_K);
                if (from >= 0) { double in = to < j - 1 ? fmin((to - q) / (.06 * N) + .15, 1) : 1; if (from > i) in = fmin(in, (q - from) / (.06 * N) + .15); sum += z[q] = q < from || q > to ? 0 : in; continue; }
                sum += z[q] = fmax(line * d[q] * d[q], side) * pow(sin(M_PI * (q - i + .5) / (j - i)), RG_P);
            }
            if (from >= 0 && to < j - 1 && bent[to] > .1) {   // the hook of a 2 gets its part, where the bowl runs upright
                double more = .2 * sum, bump = 0;
                for (int q = i; q < j; q++) bump += exp(-pow((q - to - .035 * N) / (.02 * N), 2));
                for (int q = i; q < j; q++) z[q] += more * exp(-pow((q - to - .035 * N) / (.02 * N), 2)) / bump;
                sum += more;
            }
            double mid = (i + j) / 2. / N, share = (j - i) * (1 + RG_UP * (2 * mid - 1));   // the upper half a little more than the lower
            if (sum > 0) for (int q = i; q < j; q++) all += w[q] = z[q] / sum * share;
        }
        i = j;
    }
    int told = all > 0;
    if (!told) for (int i = 0; i < N; i++) w[i] = 1;
    double g[25], sum = 0; all = 0;
    for (int i = 0; i < 25; i++) { double t = -3 + i * .25; sum += g[i] = exp(-t * t / 2); }
    for (int i = 0; i < N; i++) { z[i] = 0; for (int j = 0; j < 25; j++) { int q = i + j - 12; if (q >= 0 && q < N) z[i] += w[q] * g[j] / sum; } all += z[i]; }
    m[0] = 0; for (int i = 0; i < N; i++) m[i + 1] = m[i] + z[i] / all;
    return 1;
}

// The outline is changed in place. y goes up. tall: height of a digit, stem: thickness of a stroke, s: how much taller.
void RGStretch(RGOutline *o, double tall, double stem, double s) {
    if (o->count < 1 || s <= 1 || stem <= 0) return;
    double lo = 1e9, hi = -1e9; int dots = o->count > 1;
    for (int c = 0; c < o->count; c++) { double a = Lo(o, c), b = Hi(o, c); lo = fmin(lo, a); hi = fmax(hi, b); if (b - a > tall * .35) dots = 0; }
    if (dots || hi - lo < tall * .35) {   // a colon or a dot: moved, not stretched
        for (int c = 0; c < o->count; c++) { double m = (Lo(o, c) + Hi(o, c)) / 2 * (s - 1); for (int i = o->start[c]; i < o->start[c + 1]; i++) o->y[i] += m; }
        return;
    }
    static double m[N + 1];
    if (!Shares(o, lo, hi, stem, m)) return;
    for (int i = 0; i < o->start[o->count]; i++) {
        double t = (o->y[i] - lo) / (hi - lo) * N; int q = t < 0 ? 0 : t >= N ? N - 1 : (int)t; double f = fmin(fmax(t - q, 0), 1);
        o->y[i] += (m[q] + (m[q + 1] - m[q]) * f) * tall * (s - 1);
    }
    // Long sides that leaned a little now have bends where the growing began and ended. They are drawn straight again:
    // each point of an upright stretch takes the average of its neighbours along the line, bowls and corners stay.
    double soft = fmin((s - 1) / .5, 1);   // comes in as the digits grow
    for (int c = 0; c < o->count; c++) {
        int st = o->start[c], k = o->start[c + 1] - st;
        if (k < 8) continue;
        double *nx = malloc(k * sizeof *nx), *up = malloc(k * sizeof *up);
        if (!nx || !up) { free(nx); free(up); return; }
        for (int round = 0; round < 3; round++) {
            for (int i = 0; i < k; i++) {
                int a = st + (i + k - 1) % k, b = st + (i + 1) % k, m0 = st + i;
                double u0 = hypot(o->x[m0] - o->x[a], o->y[m0] - o->y[a]) + 1e-12, u1 = hypot(o->x[b] - o->x[m0], o->y[b] - o->y[m0]) + 1e-12;
                double v0 = (o->y[m0] - o->y[a]) / u0, v1 = (o->y[b] - o->y[m0]) / u1;
                up[i] = v0 * v1 > 0 ? fmin(fabs(v0), fabs(v1)) : 0;   // 1: upright, and no corner
            }
            for (int i = 0; i < k; i++) {
                double x0 = o->x[st + i], y0 = o->y[st + i], sum = 0, all1 = 0;
                double w0 = fmin(fmax((up[i] - .93) / .06, 0), 1), reach = RG_S * tall * s * w0 * soft;
                nx[i] = x0;
                if (reach < 1e-4 * tall) continue;
                // as far on both sides, so that ends don't pull
                double far = 2 * reach;
                for (int side = -1; side <= 1; side += 2) {
                    double lim = 0;
                    for (int j = 1; j < k; j++) { int q = (i + side * j + k * 2) % k; if (up[q] < .93) break; lim = fabs(o->y[st + q] - y0); if (lim >= far) break; }
                    far = fmin(far, lim);
                }
                if (far < 1e-4 * tall) continue;
                double sg = far / 2, px = x0, py = y0;
                for (int side = -1; side <= 1; side += 2) {
                    px = x0; py = y0;
                    for (int j = 1; j < k; j++) {
                        int q = (i + side * j + k * 2) % k; double x1 = o->x[st + q], y1 = o->y[st + q], h = fabs(y1 - py), t = fabs((y1 + py) / 2 - y0);
                        if (t > far) break;
                        double g1 = exp(-t * t / (2 * sg * sg)) * h; sum += g1 * (x1 + px) / 2; all1 += g1;
                        px = x1; py = y1;
                    }
                }
                if (all1 > 0) nx[i] = sum / all1;
            }
            for (int i = 0; i < k; i++) o->x[st + i] = nx[i];
        }
        free(nx); free(up);
        Round(o->x + st, o->y + st, k, tall, RG_R * tall * soft, RG_CORNER);
    }
}

// Takes the sharpness off corners: a point near one becomes the average of the line around it.
static void Soften(double *x, double *y, int k, double reach) {
    if (k < 6 || k > 4000) return;
    double *nx = malloc(k * sizeof *nx), *ny = malloc(k * sizeof *ny);
    if (!nx || !ny) { free(nx); free(ny); return; }
    for (int i = 0; i < k; i++) {
        double sx = x[i], sy = y[i], sw = 1, dir[2][2];
        for (int side = 0; side < 2; side++) {
            int a = i; double at = 0, done = 0, X = x[i], Y = y[i];
            for (int m = 1; m <= 6; m++) {
                double want = m * reach * .45;
                for (int g = 0; g < k; g++) {
                    int b = side ? (a + 1) % k : (a + k - 1) % k; double l = hypot(x[b] - x[a], y[b] - y[a]);
                    if (at + l >= want && l > 0) { double t = (want - at) / l; X = x[a] + (x[b] - x[a]) * t; Y = y[a] + (y[b] - y[a]) * t; break; }
                    at += l; a = b;
                }
                double w = exp(-want * want / (2 * reach * reach)); sx += X * w; sy += Y * w; sw += w; done = want;
            }
            dir[side][0] = (X - x[i]) / done; dir[side][1] = (Y - y[i]) / done;
        }
        double bend = hypot(dir[0][0] + dir[1][0], dir[0][1] + dir[1][1]);   // 0 on a straight line
        nx[i] = bend < .02 ? x[i] : sx / sw; ny[i] = bend < .02 ? y[i] : sy / sw;
    }
    memcpy(x, nx, k * sizeof *nx); memcpy(y, ny, k * sizeof *ny);
    free(nx); free(ny);
}

// Makes every stroke thicker by 2 * e: the outline moves outwards, that of a hole inwards.
// corners: how far they are softened.
void RGBolder(RGOutline *o, double e, double corners) {
    if (e <= 0 && corners <= 0) return;
    {
        int total = o->start[o->count]; double *nx = malloc(total * sizeof *nx), *ny = malloc(total * sizeof *ny);
        if (!nx || !ny) { free(nx); free(ny); return; }
        for (int c = 0; c < o->count; c++) {
            int st = o->start[c], k = o->start[c + 1] - st, in = 0; double area = 0;
            for (int i = 0; i < k; i++) { int a = st + i, b = st + (i + 1) % k; area += o->x[a] * o->y[b] - o->x[b] * o->y[a]; }
            for (int h = 0; h < o->count; h++) {   // inside another one: a hole
                if (h == c || k < 1) continue;
                int s2 = o->start[h], k2 = o->start[h + 1] - s2, odd = 0; double X = o->x[st], Y = o->y[st];
                for (int i = 0; i < k2; i++) { int a = s2 + i, b = s2 + (i + 1) % k2; if ((o->y[a] > Y) != (o->y[b] > Y) && X < o->x[a] + (Y - o->y[a]) / (o->y[b] - o->y[a]) * (o->x[b] - o->x[a])) odd = !odd; }
                in ^= odd;
            }
            double side = (area > 0 ? 1 : -1) * (in ? -1 : 1) * e;
            for (int i = 0; i < k; i++) {
                int m = st + i, a = i, b = i; double ux, uy, vx, vy, u = 0, v = 0;
                for (int q = 1; q < k && u < 1e-9; q++) { a = (i + k - q) % k; u = hypot(o->x[m] - o->x[st + a], o->y[m] - o->y[st + a]); }
                for (int q = 1; q < k && v < 1e-9; q++) { b = (i + q) % k; v = hypot(o->x[st + b] - o->x[m], o->y[st + b] - o->y[m]); }
                if (u < 1e-9 || v < 1e-9) { nx[m] = o->x[m]; ny[m] = o->y[m]; continue; }
                ux = (o->x[m] - o->x[st + a]) / u; uy = (o->y[m] - o->y[st + a]) / u; vx = (o->x[st + b] - o->x[m]) / v; vy = (o->y[st + b] - o->y[m]) / v;
                double x = uy + vy, y = -(ux + vx), l = hypot(x, y);
                if (l < 1e-6) { nx[m] = o->x[m] + uy * side; ny[m] = o->y[m] - ux * side; continue; }
                double far = fmin(2 / l, 2);   // to the tip of a corner
                nx[m] = o->x[m] + x / l * side * far; ny[m] = o->y[m] + y / l * side * far;
            }
        }
        memcpy(o->x, nx, total * sizeof *nx); memcpy(o->y, ny, total * sizeof *ny);
        free(nx); free(ny);
        if (corners > 0) for (int c = 0; c < o->count; c++) Soften(o->x + o->start[c], o->y + o->start[c], o->start[c + 1] - o->start[c], corners);
    }
}

// MARK: the outline of a drawn digit

static void Keep(const double *x, const double *y, int a, int b, double tol, char *keep) {   // Douglas-Peucker
    double dx = x[b] - x[a], dy = y[b] - y[a], l = hypot(dx, dy), worst = 0; int at = -1;
    for (int i = a + 1; i < b; i++) {
        double t = l > 1e-9 ? fabs((x[i] - x[a]) * dy - (y[i] - y[a]) * dx) / l : hypot(x[i] - x[a], y[i] - y[a]);
        if (t > worst) { worst = t; at = i; }
    }
    if (at < 0 || worst <= tol) return;
    keep[at] = 1; Keep(x, y, a, at, tol, keep); Keep(x, y, at, b, tol, keep);
}

// The edge of the ink in a picture of w x h grey points (0 none, 255 full), rows from the top, with an empty border.
// Every contour has its ink on the same side. In units of `unit` points of the picture; y goes up from the row `base`.
// How the font put the digit together, from one piece or from several over each other, no longer matters.
int RGTrace(const unsigned char *px, int w, int h, int stride, double unit, double left, double base, RGOutline *o) {
    memset(o, 0, sizeof *o);
    if (w < 4 || h < 4 || w > 4000 || h > 4000 || unit <= 0) return 0;
    int all = 2 * w * h, *next = malloc(all * sizeof *next), room = 4096, n = 0, rooms = 32; char *keep = NULL;
    double *X = malloc(all * sizeof *X), *Y = malloc(all * sizeof *Y);
    o->x = malloc(room * sizeof(double)); o->y = malloc(room * sizeof(double)); o->start = malloc(rooms * sizeof(int));
    int ok = next && X && Y && o->x && o->y && o->start;
    if (ok) for (int i = 0; i < all; i++) next[i] = -1;
#define V(i, j) px[(j) * stride + (i)]
#define T_(i, j) (2 * ((j) * w + (i)))        // the crossing on the edge to the right of a grid point
#define L_(i, j) (2 * ((j) * w + (i)) + 1)    // and on the edge below it
    for (int j = 0; ok && j < h - 1; j++) for (int i = 0; i < w - 1; i++) {
        int c = (V(i, j) > 127) | (V(i + 1, j) > 127) << 1 | (V(i + 1, j + 1) > 127) << 2 | (V(i, j + 1) > 127) << 3;
        if (!c || c == 15) continue;
        int T = T_(i, j), B = T_(i, j + 1), L = L_(i, j), R = L_(i + 1, j);
        switch (c) {
            case 1: next[L] = T; break;  case 2: next[T] = R; break;  case 4: next[R] = B; break;  case 8: next[B] = L; break;
            case 3: next[L] = R; break;  case 6: next[T] = B; break;  case 12: next[R] = L; break; case 9: next[B] = T; break;
            case 7: next[L] = B; break;  case 11: next[B] = R; break; case 13: next[R] = T; break; case 14: next[T] = L; break;
            case 5: next[L] = T; next[R] = B; break;
            case 10: next[T] = R; next[B] = L; break;
        }
    }
    for (int from = 0; ok && from < all; from++) {
        if (next[from] < 0) continue;
        int k = 0;
        for (int e = from; e >= 0 && next[e] >= 0;) {
            int g = e / 2, i = g % w, j = g / w; double a = V(i, j), b = e & 1 ? V(i, j + 1) : V(i + 1, j), t = fabs(b - a) > 1e-9 ? (127.5 - a) / (b - a) : .5;
            X[k] = ((e & 1 ? i : i + t) - left) / unit; Y[k++] = (base - (e & 1 ? j + t : j)) / unit;
            int to = next[e]; next[e] = -1; e = to;
        }
        if (k < 12) continue;   // a speck
        // simplified, then long pieces divided again
        double tol = .22 / unit; int far = 0; double d = 0;
        for (int i = 1; i < k; i++) { double q = hypot(X[i] - X[0], Y[i] - Y[0]); if (q > d) { d = q; far = i; } }
        char *more = calloc(k + 1, 1); if (!more) { ok = 0; break; }
        keep = more; keep[0] = keep[far] = 1;
        double sx = X[k < all ? k : k - 1], sy = Y[k < all ? k : k - 1];
        if (k < all) { X[k] = X[0]; Y[k] = Y[0]; Keep(X, Y, far, k, tol, keep); }
        Keep(X, Y, 0, far, tol, keep);
        if (k < all) { X[k] = sx; Y[k] = sy; }
        if (o->count + 2 > rooms) { int *q = realloc(o->start, (rooms *= 2) * sizeof *q); if (!q) { free(keep); ok = 0; break; } o->start = q; }
        o->start[o->count++] = n;
        for (int i = 0; i < k;) {
            int e = i + 1; while (e < k && !keep[e]) e++;
            double x0 = X[i], y0 = Y[i], x1 = X[e % k], y1 = Y[e % k], l = hypot(x1 - x0, y1 - y0); int parts = (int)fmin(fmax(ceil(l / 3), 1), 60);
            static const double kNear[] = { .4, .8, 1.3, 1.9, 2.6 };   // more of them by the corners
            double at[80]; int q0 = 0; at[q0++] = 0;
            if (l > 5.6) { for (int m = 0; m < 5; m++) at[q0++] = kNear[m] / l; for (int m = 1; m < parts; m++) { double t = (double)m / parts; if (t * l > 3 && (1 - t) * l > 3) at[q0++] = t; } for (int m = 4; m >= 0; m--) at[q0++] = 1 - kNear[m] / l; }
            else for (int m = 1; m < parts; m++) at[q0++] = (double)m / parts;
            parts = q0;
            if (n + parts > room) {
                room = room * 2 + parts; double *p = realloc(o->x, room * sizeof *p); if (p) o->x = p; double *q = realloc(o->y, room * sizeof *q); if (q) o->y = q;
                if (!p || !q) { ok = 0; break; }
            }
            for (int m = 0; m < parts; m++) { o->x[n] = x0 + (x1 - x0) * at[m]; o->y[n++] = y0 + (y1 - y0) * at[m]; }
            i = e;
        }
        free(keep);
        o->start[o->count] = n;
    }
    free(next); free(X); free(Y);
    if (!ok || !o->count) { RGFree(o); return 0; }
    return 1;
}
void RGFree(RGOutline *o) { free(o->x); free(o->y); free(o->start); memset(o, 0, sizeof *o); }
