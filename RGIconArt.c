// Icon styles as on iOS 27 from the one flat picture an iOS 17 app has: the plate is worked out from the
// picture's edge, what differs from it is the symbol. Where the edge isn't one even colour (photos, games) there
// is no plate: such an icon only gets darker, grey or tinted as a whole. Plain C, may run on any thread.
#include "RGIconArt.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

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

// A plate is an even colour or an even run of colours: 1, y, x and, for the ones that bend, y*y, x*x, x*y.
typedef struct { double c[3][6]; int terms; } Plate;
static float plateAt(const Plate *q, int k, float y, float x) {
    float v = (float)(q->c[k][0] + q->c[k][1] * y + q->c[k][2] * x);
    if (q->terms > 3) v += (float)(q->c[k][3] * y * y + q->c[k][4] * x * x + q->c[k][5] * x * y);
    return clamp(v, 0, 1);
}
static float off(const Plate *q, const float *c, float y, float x) {
    float d = 0; for (int k = 0; k < 3; k++) d = fmaxf(d, fabsf(c[k] - plateAt(q, k, y, x))); return d;
}
// Least squares in which what doesn't fit counts less each time. Along a band of the edge (out - in, in 240ths), or,
// with `only`, over the points marked there. Returns the part of the points that fit.
static float fit(const float *p, const unsigned char *a, int n, int out, int in, const float *only, float near, Plate *q) {
    out = n * out / 240; in = n * in / 240; if (in <= out) in = out + 1;
    if (only) { out = 0; in = n; }
    int corner = n * 52 / 240, got = 0, good = 0, T = q->terms, step = only && n > 100 ? 2 : 1;
    for (int round = 0; round < 9; round++) {
        double A[6][6] = {{0}}, B[6][3] = {{0}};
        got = good = 0;
        for (int y = out; y < n - out; y += step) for (int x = out; x < n - out; x += step) {
            if (!only) {
                if (y >= in && y < n - in && x >= in && x < n - in) { x = n - in - 1; continue; }
                if ((y < corner || y >= n - corner) && (x < corner || x >= n - corner)) continue;
            }
            int i = y * n + x;
            if (a[i] < 250 || (only && only[i] <= .9f)) continue;
            double fy = (double)y / n, fx = (double)x / n, v[6] = { 1, fy, fx, fy * fy, fx * fx, fx * fy }, w = 1;
            const float *c = p + 3 * i;
            if (round) {
                float r = off(q, c, (float)fy, (float)fx);
                got++; if (r < near) good++;
                w = 1 / (1 + (r / .03) * (r / .03)); w *= w;
            }
            for (int r = 0; r < T; r++) { for (int t = 0; t < T; t++) A[r][t] += w * v[r] * v[t]; for (int k = 0; k < 3; k++) B[r][k] += w * v[r] * c[k]; }
        }
        if (round == 8) break;
        for (int i = 0; i < T; i++) {   // Gauss-Jordan; the matrix is positive
            double d = A[i][i]; if (d < 1e-9) return 0;
            for (int t = 0; t < T; t++) A[i][t] /= d;
            for (int k = 0; k < 3; k++) B[i][k] /= d;
            for (int r = 0; r < T; r++) if (r != i) { double f = A[r][i]; for (int t = 0; t < T; t++) A[r][t] -= f * A[i][t]; for (int k = 0; k < 3; k++) B[r][k] -= f * B[i][k]; }
        }
        for (int k = 0; k < 3; k++) for (int r = 0; r < T; r++) q->c[k][r] = B[r][k];
    }
    return got > n / step ? (float)good / got : 0;
}

// Where a symbol ends, a point is part symbol, part plate. How much of each: its distance from the plate against that
// of the full colour next to it, in the same direction of colour (from GlassKit 27). The plate's part is then taken
// out of the colour, or a line of the old plate stays around everything. Such points come back as -1 - weight.
static void edges(const float *p, const unsigned char *a, float *d, int n, float still, float full, const Plate *q, float *u) {
    int r = n >= 120 ? 3 : 2; size_t N = (size_t)n * n;
    unsigned char *near = calloc(N, 1); float *w = malloc(N * sizeof *w);
    if (near && w) {
        for (int y = 0; y < n; y++) for (int x = 0; x < n; x++) if (a[y * n + x] > 128 && d[y * n + x] < still + .04f)
            for (int j = y - r; j <= y + r; j++) if (j >= 0 && j < n) for (int i = x - r; i <= x + r; i++) if (i >= 0 && i < n) near[j * n + i] = 1;
        for (size_t i = 0; i < N; i++) w[i] = -1;
        for (int y = 0; y < n; y++) for (int x = 0; x < n; x++) {
            int i = y * n + x; if (!near[i] || a[i] < 128 || d[i] <= still) continue;
            float fy = (float)y / n, fx = (float)x / n, e[3], v[3], top = d[i], len = 0;
            for (int k = 0; k < 3; k++) { e[k] = plateAt(q, k, fy, fx); v[k] = p[3 * i + k] - e[k]; len += v[k] * v[k]; }
            for (int j = y - r; j <= y + r; j++) if (j >= 0 && j < n) for (int l = x - r; l <= x + r; l++) if (l >= 0 && l < n) {
                int o = j * n + l; if (a[o] < 128 || d[o] <= top) continue;
                float dot = 0, far = 0;
                for (int k = 0; k < 3; k++) { float t = p[3 * o + k] - e[k]; dot += t * v[k]; far += t * t; }
                if (dot > 0 && dot * dot > .85f * len * far) top = d[o];
            }
            if (top < full) continue;   // no solid colour beside it: a soft shadow
            float g = clamp((d[i] - still * .6f) / (top - still * .6f), 0, 1), k0 = fmaxf(d[i] / top, .3f);
            w[i] = g;
            for (int k = 0; k < 3; k++) u[3 * i + k] = clamp(e[k] + v[k] / k0, 0, 1);
        }
        for (size_t i = 0; i < N; i++) if (w[i] >= 0) d[i] = -1 - w[i];
    }
    free(near); free(w);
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
    float *u = malloc(N * 3 * sizeof *u);   // the symbol's own colours, without the plate that shines through at its edges
    if (!u) { free(p); free(m); free(a); return 0; }
    memcpy(u, p, N * 3 * sizeof *u);
    Plate q0 = { {{0}}, 3 }; float plate[3] = {0};
    int bent = 0, rim = n / 60 > 0 ? n / 60 : 1;
    int ok = fit(p, a, n, 14, 24, 0, .05f, &q0) > .9f;
    if (!ok) ok = fit(p, a, n, 7, 15, 0, .05f, &q0) > .75f;   // a big round symbol that nearly reaches the edge
    if (!ok) { q0.terms = 6; ok = bent = fit(p, a, n, 7, 24, 0, .06f, &q0) > .9f; }

    // How much of each point is symbol.
    Hist far = {{0}, 0}; long shown = 0, solid = 0;
    if (ok) {
        for (int y = 0; y < n; y++) for (int x = 0; x < n; x++) {
            int i = y * n + x; float d = off(&q0, p + 3 * i, (float)y / n, (float)x / n);
            m[i] = d;
            if (a[i] < 128) continue;
            shown++; if (d > .08f) count(&far, d);
        }
        float T = far.all ? clamp(at(&far, .7f) * .6f, .12f, .4f) : .3f;
        edges(p, a, m, n, bent ? .1f : .05f, T, &q0, u);
        for (int y = 0; y < n; y++) for (int x = 0; x < n; x++) {
            int i = y * n + x;
            if (m[i] < 0) m[i] = -m[i] - 1; else   // an edge, worked out already
            m[i] = smooth(m[i], bent ? .1f : .04f, bent ? fmaxf(T, .25f) : T);
            if (x < rim || y < rim || x >= n - rim || y >= n - rim) m[i] = 0;   // not iOS's thin line around light icons
            if (a[i] >= 128 && m[i] > .9f) solid++;
        }
        for (int k = 0; k < 3; k++) plate[k] = plateAt(&q0, k, .5f, .5f);
        if (solid < shown * .004 || solid > shown * .8) ok = 0;   // nothing on it, or no plate to speak of
    }

    // Its brightness: one colour becomes white, several keep their differences.
    Hist L = {{0}, 0}; double colourful = 0;
    for (size_t i = 0; i < N; i++) if (a[i] >= 128 && (!ok || m[i] > .9f)) { count(&L, lum(u + 3 * i)); colourful += hue(u + 3 * i); }
    float lo = at(&L, ok ? .04f : .02f), hi = at(&L, ok ? .96f : .98f);
    int neutral = L.all && colourful / L.all < .12, flat = ok && (hi - lo < .12f || at(&L, .8f) - at(&L, .1f) < (neutral && at(&L, .8f) < lum(plate) - .3f ? .2f : .05f));
    // One coloured shape with something on it (a compass on a disc, an arrow on a box) is a plate of its own. In Dark
    // it stays, with what is on it, also where that has the colour of the plate around it. In the others a very big
    // one goes the way of the plate and what is on it shows.
    unsigned char *on = 0;
    if (ok && !neutral && solid > shown * (look == RGIconDark ? .28 : .5)) {
        Plate q1 = { {{0}}, 3 }; int *way = malloc(N * sizeof *way);
        if (fit(u, a, n, 0, 0, m, .08f, &q1) > .55f && way && (on = malloc(N))) {
            // Everything that can be reached from the edge without crossing the shape lies outside of it.
            int have = 0, x0 = n, x1 = 0, y0 = n, y1 = 0;
            for (size_t i = 0; i < N; i++) on[i] = 1;
            for (int i = 0; i < n; i++) { int e[4] = { i, (n - 1) * n + i, i * n, i * n + n - 1 }; for (int j = 0; j < 4; j++) if (on[e[j]]) { on[e[j]] = 0; way[have++] = e[j]; } }
            while (have) {
                int i = way[--have], x = i % n, y = i / n, e[4] = { x ? i - 1 : -1, x < n - 1 ? i + 1 : -1, y ? i - n : -1, y < n - 1 ? i + n : -1 };
                for (int j = 0; j < 4; j++) if (e[j] >= 0 && on[e[j]] && (m[e[j]] < .5f || a[e[j]] < 128)) { on[e[j]] = 0; way[have++] = e[j]; }
            }
            long some = 0, whole = 0; int r = n >= 120 ? 3 : 2;
            for (int y = 0; y < n; y++) for (int x = 0; x < n; x++) {
                int i = y * n + x; if (!on[i]) continue;
                whole++; if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; if (y > y1) y1 = y;
                int brim = 0;   // the shape's own edge is no part of what is on it
                for (int j = -r; j <= r && !brim; j++) for (int k = -r; k <= r; k++) if (y + j < 0 || y + j >= n || x + k < 0 || x + k >= n || !on[i + j * n + k]) { brim = 1; break; }
                float e = brim ? 0 : smooth(off(&q1, p + 3 * i, (float)y / n, (float)x / n), .06f, .3f);
                on[i] = (unsigned char)(1 + 254 * e + .5f); if (e > .9f) some++;
            }
            // Full enough for a box or a disc: the hole in a letter is no sign on a plate.
            if (some < shown * .008 || some > whole * .35 || whole < .74 * (x1 - x0 + 1.) * (y1 - y0 + 1.)) { free(on); on = 0; }
        }
        free(way);
    }
    float t3[3];
    for (int k = 0; k < 3; k++) t3[k] = tint ? clamp(tint[k], 0, 1) : 1;

    for (int y = 0; y < n; y++) for (int x = 0; x < n; x++) {
        int i = y * n + x; if (!a[i]) continue;
        const float *c = u + 3 * i; float g = m[i], fy = (float)y / n, out[3], see = 1;
        float v = flat ? 1 : clamp((lum(c) - lo) / fmaxf(hi - lo, .1f), 0, 1);
        if (!flat && ok) v = neutral ? .2f + .8f * v : .62f + .38f * v;
        if (on) {   // on the shape: white shows white, a colour a little less; the shape itself is only a hint
            float e = on[i] / 255.f;
            if (look >= RGIconClear) { v = (.55f + .45f * lum(p + 3 * i)) * e + .45f * (1 - e); g = on[i] ? .2f + .8f * e : g * .2f; }
        }
        if (look == RGIconDark) {
            if (!ok) for (int k = 0; k < 3; k++) out[k] = c[k] * .82f;
            else {
                float base = (29 - 12 * fy) / 255, big = fmaxf(c[0], fmaxf(c[1], c[2])), here[3], top = 0;
                for (int k = 0; k < 3; k++) { here[k] = plateAt(&q0, k, fy, (float)x / n); top = fmaxf(top, here[k]); }
                float in[3];
                for (int k = 0; k < 3; k++) in[k] = clamp(neutral && hue(plate) > .2f ? here[k] / fmaxf(top, .01f) * fmaxf(top, .86f) * (1.03f - .15f * fy) * v : neutral ? v * (.97f - .12f * fy) : c[k] * (big < .75f ? .75f / fmaxf(big, .2f) : 1), 0, 1);
                // A deep blue can hardly be seen on black.
                float pale = in[2] >= in[0] && in[2] >= in[1] ? clamp((.42f - lum(in)) * 1.6f, 0, .4f) : 0;
                for (int k = 0; k < 3; k++) {
                    float s = in[k] + (1 - in[k]) * pale;
                    out[k] = on && on[i] > 1 ? p[3 * i + k] * (.96f - .04f * fy) : base * (1 - g) + clamp(s, 0, 1) * g;
                }
            }
        } else {
            if (ok) v *= .93f - .2f * fy; else { v = v * .8f + .1f; g = 1; }
            if (look == RGIconClear) {   // the plate: what is behind it * .33 + 12, in the dark one * .13 + 4.5. tint[0]: how far towards that
                float deep = tint ? clamp(tint[0], 0, 1) : 0;
                see = (.67f + .2f * deep) * (1 - g) + g;
                for (int k = 0; k < 3; k++) out[k] = ((12 - 7.5f * deep) / 255.f * (1 - g) + v * g) / see;
            } else for (int k = 0; k < 3; k++) {
                int light = look == RGIconTintLight;
                float t = t3[k], q = light ? RGTintPlate(t3, k) : t * (.2f - .11f * fy), s = light ? (t * .47f + .53f) * 1.04f : t * 1.03f;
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
    free(p); free(u); free(m); free(a); free(on);
    return ok ? 2 : 1;
}
