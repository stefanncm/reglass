// Icon styles as on iOS 27 from the one flat picture an iOS 17 app has: the plate is worked out from the
// picture's edge, what differs from it is the symbol. Where the edge isn't one even colour (photos, games) there
// is no plate: such an icon only gets darker, grey or tinted as a whole. Plain C, may run on any thread.
#include "RGIconArt.h"
#include <math.h>
#include <stdlib.h>

static float clamp(float v, float a, float b) { return v < a ? a : v > b ? b : v; }
static float smooth(float x, float a, float b) { float t = clamp((x - a) / (b - a), 0, 1); return t * t * (3 - 2 * t); }
static float lum(const float *c) { return .299f * c[0] + .587f * c[1] + .114f * c[2]; }
static float hue(const float *c) { return fmaxf(c[0], fmaxf(c[1], c[2])) - fminf(c[0], fminf(c[1], c[2])); }

typedef struct { int n[256], all; } Hist;
static void count(Hist *h, float v) { h->n[(int)(clamp(v, 0, 1) * 255 + .5f)]++; h->all++; }
static float at(const Hist *h, float part) {
    int want = (int)(part * h->all), sum = 0;
    for (int i = 0; i < 256; i++) { sum += h->n[i]; if (sum > want) return i / 255.f; }
    return 1;
}

// colour = c0 + c1 * y + c2 * x along the edge, least squares in which what doesn't fit counts less each time
static int fit(const float *p, const unsigned char *a, int n, float co[3][3]) {
    int out = n * 14 / 240, in = n * 24 / 240, corner = n * 52 / 240, got = 0, good = 0;
    for (int round = 0; round < 9; round++) {
        double A[3][3] = {{0}}, B[3][3] = {{0}};
        got = good = 0;
        for (int y = out; y < n - out; y++) for (int x = out; x < n - out; x++) {
            if (y >= in && y < n - in && x >= in && x < n - in) { x = n - in - 1; continue; }
            if ((y < corner || y >= n - corner) && (x < corner || x >= n - corner)) continue;
            int i = y * n + x;
            if (a[i] < 250) continue;
            const float *c = p + 3 * i; double v[3] = { 1, (double)y / n, (double)x / n }, w = 1;
            if (round) {
                float r = 0;
                for (int k = 0; k < 3; k++) r = fmaxf(r, fabsf(c[k] - (co[k][0] + co[k][1] * (float)v[1] + co[k][2] * (float)v[2])));
                got++; if (r < .05f) good++;
                w = 1 / (1 + (r / .03) * (r / .03)); w *= w;
            }
            for (int r = 0; r < 3; r++) { for (int s = 0; s < 3; s++) A[r][s] += w * v[r] * v[s]; for (int k = 0; k < 3; k++) B[r][k] += w * v[r] * c[k]; }
        }
        if (round == 8) break;
        for (int i = 0; i < 3; i++) {   // Gauss-Jordan; the matrix is positive
            double d = A[i][i]; if (d < 1e-9) return 0;
            for (int s = 0; s < 3; s++) { A[i][s] /= d; B[i][s] /= d; }
            for (int r = 0; r < 3; r++) if (r != i) { double f = A[r][i]; for (int s = 0; s < 3; s++) { A[r][s] -= f * A[i][s]; B[r][s] -= f * B[i][s]; } }
        }
        for (int k = 0; k < 3; k++) for (int r = 0; r < 3; r++) co[k][r] = (float)B[r][k];
    }
    return got > n && good > .9f * got;
}

int RGIconArt(unsigned char *px, int n, RGIconLook look, const float tint[3]) {
    if (n < 16 || n > 1100) return 0;
    size_t N = (size_t)n * n;
    float *p = malloc(N * 3 * sizeof *p), *m = malloc(N * sizeof *m); unsigned char *a = malloc(N);
    if (!p || !m || !a) { free(p); free(m); free(a); return 0; }
    for (size_t i = 0; i < N; i++) {
        a[i] = px[4 * i + 3];
        for (int k = 0; k < 3; k++) p[3 * i + k] = a[i] ? fminf(px[4 * i + k] / (float)a[i], 1) : 0;
    }
    float co[3][3] = {{0}}, plate[3] = {0};
    int ok = fit(p, a, n, co), rim = n / 60 > 0 ? n / 60 : 1;

    // How much of each point is symbol.
    Hist far = {{0}, 0}; long shown = 0, solid = 0;
#define PLATE(k) clamp(co[k][0] + co[k][1] * y / n + co[k][2] * x / n, 0, 1)
    if (ok) {
        for (int y = 0; y < n; y++) for (int x = 0; x < n; x++) {
            int i = y * n + x; float d = 0;
            for (int k = 0; k < 3; k++) { float q = PLATE(k); d = fmaxf(d, fabsf(p[3 * i + k] - q)); }
            m[i] = d;
            if (a[i] < 128) continue;
            shown++; if (d > .08f) count(&far, d);
        }
        float T = far.all ? clamp(at(&far, .7f) * .6f, .12f, .4f) : .3f;
        for (int y = 0; y < n; y++) for (int x = 0; x < n; x++) {
            int i = y * n + x;
            m[i] = x < rim || y < rim || x >= n - rim || y >= n - rim ? 0 : smooth(m[i], .04f, T);   // not iOS's thin line around light icons
            if (a[i] >= 128 && m[i] > .9f) solid++;
        }
        for (int k = 0; k < 3; k++) plate[k] = clamp(co[k][0] + co[k][1] * .5f + co[k][2] * .5f, 0, 1);
        if (solid < shown * .004 || solid > shown * .8) ok = 0;   // nothing on it, or no plate to speak of
    }

    // Its brightness: one colour becomes white, several keep their differences.
    Hist L = {{0}, 0}; double colourful = 0;
    for (size_t i = 0; i < N; i++) if (a[i] >= 128 && (!ok || m[i] > .9f)) { count(&L, lum(p + 3 * i)); colourful += hue(p + 3 * i); }
    float lo = at(&L, ok ? .04f : .02f), hi = at(&L, ok ? .96f : .98f);
    int neutral = L.all && colourful / L.all < .12, flat = ok && (hi - lo < .12f || at(&L, .8f) - at(&L, .1f) < .05f), under = neutral && hi < lum(plate);
    float top = fmaxf(plate[0], fmaxf(plate[1], plate[2])), t3[3];
    for (int k = 0; k < 3; k++) t3[k] = tint ? clamp(tint[k], 0, 1) : 1;

    for (int y = 0; y < n; y++) for (int x = 0; x < n; x++) {
        int i = y * n + x; if (!a[i]) continue;
        const float *c = p + 3 * i; float g = m[i], fy = (float)y / n, out[3], see = 1;
        float v = flat ? 1 : clamp((lum(c) - lo) / fmaxf(hi - lo, .1f), 0, 1);
        if (!flat && ok) v = under ? .3f + .7f * v : .62f + .38f * v;
        if (look == RGIconDark) {
            if (!ok) for (int k = 0; k < 3; k++) out[k] = c[k] * .82f;
            else {
                float base = (29 - 12 * fy) / 255, big = fmaxf(c[0], fmaxf(c[1], c[2]));
                for (int k = 0; k < 3; k++) {
                    float s = neutral && hue(plate) > .2f ? plate[k] / top * fmaxf(top, .86f) * (1.03f - .25f * fy) * v : neutral ? v * (.97f - .12f * fy) : c[k] * (big < .75f ? .75f / fmaxf(big, .2f) : 1);
                    out[k] = base * (1 - g) + clamp(s, 0, 1) * g;
                }
            }
        } else {
            if (ok) v *= .93f - .2f * fy; else { v = v * .8f + .1f; g = 1; }
            if (look == RGIconClear) {   // the plate: what is behind it * .33 + 12
                see = .67f * (1 - g) + g;
                for (int k = 0; k < 3; k++) out[k] = (12 / 255.f * (1 - g) + v * g) / see;
            } else for (int k = 0; k < 3; k++) {
                int light = look == RGIconTintLight;
                float t = t3[k], q = light ? powf(t, 1.6f) * .27f : t * (.2f - .11f * fy), s = light ? (t * .47f + .53f) * 1.04f : t * 1.03f;
                if (!ok && light) out[k] = q * (1 - v) + s * v * .95f; else out[k] = q * (1 - g) + clamp(v * s, 0, 1) * g;
            }
        }
        // A thin line of light, strongest at the top left and bottom right. Not on a picture without round corners.
        if (a[0] < 128 && n >= 100) {
            int r = rim > 1 ? rim - 1 : 1, low = a[i];
            int near4[4] = { x >= r ? a[i - r] : 0, x < n - r ? a[i + r] : 0, y >= r ? a[i - r * n] : 0, y < n - r ? a[i + r * n] : 0 };
            for (int j = 0; j < 4; j++) if (near4[j] < low) low = near4[j];
            float e = (a[i] - low) / 255.f * (.16f + .5f * fabsf((x + y) / (2.f * n) - .5f));
            if (e > 0) { float s2 = see + (1 - see) * e; for (int k = 0; k < 3; k++) out[k] = (out[k] * see * (1 - e) + (look >= RGIconTintLight ? t3[k] : 1) * e) / s2; see = s2; }
        }
        float A = see * a[i];
        for (int k = 0; k < 3; k++) px[4 * i + k] = (unsigned char)(clamp(out[k], 0, 1) * A + .5f);
        px[4 * i + 3] = (unsigned char)(A + .5f);
    }
    free(p); free(m); free(a);
    return ok ? 2 : 1;
}
