#include "RGGlyph.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

// px: n x n points of premultiplied RGBA. out: how much of the symbol is at each point. box: where it is.
bool RGGlyph(const uint8_t *px, int n, uint8_t *out, int box[4]) {
    memset(out, 0, (size_t)n * n);
    long solid = 0; for (int i = 0; i < n * n; i++) solid += px[4 * i + 3] > 242;
    int m = (int)lround(n * .06); if (m < 2) m = 2;
    if (solid < .7 * n * n) { for (int i = 0; i < n * n; i++) out[i] = px[4 * i + 3]; }   // no square behind it: it is the symbol already
    else {
        uint8_t *d = calloc((size_t)n * n, 1); if (!d) return false;
        long hist[256] = { 0 }, all = 0; float r = .24f * n;
        // What its colour should be on a height: between a fourth and three fourths of it. A symbol can reach one side (Notes), rarely both.
        int y0 = (int)lround(n * .24), y1 = (int)lround(n * .76); float ends[2][3];
        for (int t = 0; t < 2; t++) for (int c = 0; c < 3; c++) {
            uint8_t v[10]; int q = 0;   // the middle one of ten
            for (int k = 0; k < 5; k++) { int yy = t ? y1 - k : y0 + k; v[q++] = px[4 * (yy * n + m + 1) + c]; v[q++] = px[4 * (yy * n + n - 2 - m) + c]; }
            for (int i = 1; i < 10; i++) for (int j = i; j > 0 && v[j] < v[j - 1]; j--) { uint8_t s = v[j]; v[j] = v[j - 1]; v[j - 1] = s; }
            ends[t][c] = (v[4] + v[5]) / 2.f;
        }
        for (int y = 0; y < n; y++) {
            // The colour of the square, on this height (many go from light to dark): at both sides, where no symbol reaches.
            int yy = y < n * .24 ? (int)lround(n * .24) : y > n * .76 ? (int)lround(n * .76) : y; float side[2][3] = { { 0 } }, off[2] = { 0 }, bg[3];
            for (int c = 0; c < 3; c++) {
                float should = ends[0][c] + (ends[1][c] - ends[0][c]) * (yy - y0) / (float)(y1 - y0);
                for (int k = 0; k < 3; k++) { side[0][c] += px[4 * (yy * n + m + k) + c] / 3.f; side[1][c] += px[4 * (yy * n + n - 1 - m - k) + c] / 3.f; }
                for (int s = 0; s < 2; s++) off[s] = fmaxf(off[s], fabsf(side[s][c] - should));
                bg[c] = should;
            }
            if (off[0] < 14 && off[1] < 14) for (int c = 0; c < 3; c++) bg[c] = (side[0][c] + side[1][c]) / 2;
            else if (off[0] < 14 || off[1] < 14) for (int c = 0; c < 3; c++) bg[c] = side[off[0] < off[1] ? 0 : 1][c];
            for (int x = m; x < n - m; x++) {
                if (y < m || y >= n - m) continue;
                float cx = fminf(fmaxf(x + .5f, r), n - r), cy = fminf(fmaxf(y + .5f, r), n - r);   // its corners are round
                if (hypotf(x + .5f - cx, y + .5f - cy) >= r - m) continue;
                float far = 0; for (int c = 0; c < 3; c++) far = fmaxf(far, fabsf(px[4 * (y * n + x) + c] - bg[c]));
                uint8_t v = (uint8_t)lroundf(fminf(far, 255)); d[y * n + x] = v; hist[v]++; all++;
            }
        }
        long left = (long)(all * .02); int top = 255; while (top > 0 && (left -= hist[top]) > 0) top--;
        if (top < 38) { free(d); return false; }
        float from = .08f * 255, to = top * .92f;
        for (int i = 0; i < n * n; i++) if (d[i]) out[i] = (uint8_t)lroundf(fminf(fmaxf((d[i] - from) / (to - from), 0), 1) * 255);
        free(d);
    }
    long much = 0; int a = n, b = n, c = -1, e = -1;
    for (int y = 0; y < n; y++) for (int x = 0; x < n; x++) if (out[y * n + x] > 64) { much += out[y * n + x] > 127; if (x < a) a = x; if (y < b) b = y; if (x > c) c = x; if (y > e) e = y; }
    if (much < .01 * n * n || much > .7 * n * n || c - a < n / 8 || e - b < n / 8) return false;
    a = a > 0 ? a - 1 : 0; b = b > 0 ? b - 1 : 0; c = c < n - 1 ? c + 1 : c; e = e < n - 1 ? e + 1 : e;
    box[0] = a; box[1] = b; box[2] = c - a + 1; box[3] = e - b + 1;
    return true;
}
