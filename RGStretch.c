// Makes a digit taller the way iOS 27 does: bars and the tops of bowls keep their thickness and shape, only the
// parts that run up and down get longer. Works on any outline, so on any font. No system calls: tested off the phone too.
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include "RGStretch.h"

#define N 512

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

// The outline is changed in place. y goes up. tall: height of a digit, stem: thickness of a stroke, s: how much taller.
void RGStretch(RGOutline *o, double tall, double stem, double s) {
    if (o->count < 1 || s <= 1 || stem <= 0) return;
    double lo = 1e9, hi = -1e9; int dots = o->count > 1;
    for (int c = 0; c < o->count; c++) { double a = Lo(o, c), b = Hi(o, c); lo = fmin(lo, a); hi = fmax(hi, b); if (b - a > tall * .35) dots = 0; }
    if (dots || hi - lo < tall * .35) {   // a colon or a dot: moved, not stretched
        for (int c = 0; c < o->count; c++) { double m = (Lo(o, c) + Hi(o, c)) / 2 * (s - 1); for (int i = o->start[c]; i < o->start[c + 1]; i++) o->y[i] += m; }
        return;
    }
    static double d[N], ink[N], w[N], z[N], m[N + 1];   // main thread only
    for (int i = 0; i < N; i++) { d[i] = 1; w[i] = 0; ink[i] = RGInkAt(o, lo + (i + .5) / N * (hi - lo)); }
    // How upright the outline is at each height, at its flattest point.
    for (int c = 0; c < o->count; c++) {
        int st = o->start[c], k = o->start[c + 1] - st;
        if (k < 3) continue;
        double *dx = calloc(k, sizeof *dx), *dy = calloc(k, sizeof *dy), *len = calloc(k, sizeof *len); char *cut = calloc(k, 1);
        if (!dx || !dy || !len || !cut) { free(dx); free(dy); free(len); free(cut); return; }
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
            for (int q = i; q < j; q++) sum += z[q] = pow(d[q], 6) * pow(sin(M_PI * (q - i + .5) / (j - i)), 1.3);
            if (sum > 0) for (int q = i; q < j; q++) all += w[q] = z[q] / sum * (j - i);
        }
        i = j;
    }
    if (all <= 0) { for (int i = 0; i < N; i++) w[i] = 1; }
    double g[25], sum = 0; all = 0;
    for (int i = 0; i < 25; i++) { double t = -3 + i * .25; sum += g[i] = exp(-t * t / 2); }
    for (int i = 0; i < N; i++) { z[i] = 0; for (int j = 0; j < 25; j++) { int q = i + j - 12; if (q >= 0 && q < N) z[i] += w[q] * g[j] / sum; } all += z[i]; }
    m[0] = 0; for (int i = 0; i < N; i++) m[i + 1] = m[i] + z[i] / all;
    for (int i = 0; i < o->start[o->count]; i++) {
        double t = (o->y[i] - lo) / (hi - lo) * N; int q = t < 0 ? 0 : t >= N ? N - 1 : (int)t; double f = fmin(fmax(t - q, 0), 1);
        o->y[i] += (m[q] + (m[q + 1] - m[q]) * f) * tall * (s - 1);
    }
}
