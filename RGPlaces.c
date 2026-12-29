#include "RGPlaces.h"
#include <stdlib.h>
#include <string.h>

#define MOST 256
#define DEEP 96
static int sPage;
void RGPlacePages(int rows) { sPage = rows > 0 ? rows : 0; }
static bool Hit(RGCell a, RGCell b) { return a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h; }
static bool Free(const RGCell *c, const bool *set, int n, RGCell r, int cols, int rows) {
    if (r.x < 0 || r.y < 0 || r.x + r.w > cols || r.y + r.h > rows) return false;
    if (sPage && r.y / sPage != (r.y + r.h - 1) / sPage) return false;
    for (int i = 0; i < n; i++) if (set[i] && Hit(c[i], r)) return false;
    return true;
}
int RGPlaceRows(const RGCell *c, int n) { int y = 0; for (int i = 0; i < n; i++) if (c[i].x >= 0 && c[i].y + c[i].h > y) y = c[i].y + c[i].h; return y; }

void RGPlaceRest(RGCell *c, int n, int cols) {
    bool set[MOST] = { false }; if (n > MOST) n = MOST;
    for (int i = 0; i < n; i++) { if (c[i].w < 1) c[i].w = 1; if (c[i].h < 1) c[i].h = 1; if (c[i].w > cols) c[i].w = cols; }
    for (int i = 0; i < n; i++) if (c[i].x >= 0 && Free(c, set, n, c[i], cols, DEEP)) set[i] = true;
    for (int i = 0; i < n; i++) {
        if (set[i]) continue;
        RGCell r = c[i];
        for (r.y = 0; r.y < DEEP && !set[i]; r.y++) for (r.x = 0; r.x + r.w <= cols; r.x++) if (Free(c, set, n, r, cols, DEEP)) { c[i] = r; set[i] = true; break; }
    }
}

int RGPlaceTop(RGCell *c, const bool *top, int n, int cols) {
    if (n > MOST) n = MOST;
    RGCell a[MOST]; int m = 0, rows = 0;
    for (int t = 1; t >= 0; t--) {   // first those of the top among themselves, then the rest as if they weren't there
        m = 0; for (int i = 0; i < n; i++) if (top[i] == (t == 1)) a[m++] = c[i];
        RGPlaceRest(a, m, cols);
        int down = t ? 0 : rows; if (t) rows = RGPlaceRows(a, m);
        m = 0; for (int i = 0; i < n; i++) if (top[i] == (t == 1)) { c[i] = a[m++]; if (c[i].x >= 0) c[i].y += down; }
    }
    return rows;
}

bool RGPlaceMove(RGCell *c, int n, int k, int x, int y, int cols, int rows) {
    if (n > MOST || k < 0 || k >= n) return false;
    RGCell old[MOST]; memcpy(old, c, n * sizeof *c);
    RGCell to = c[k]; to.x = x; to.y = y;
    if (to.x + to.w > cols) to.x = cols - to.w;
    if (to.x < 0) to.x = 0;
    if (to.y + to.h > rows) to.y = rows - to.h;
    if (to.y < 0) to.y = 0;
    if (sPage && to.y % sPage + to.h > sPage) to.y = to.y / sPage * sPage + (to.h < sPage ? sPage - to.h : 0);
    bool set[MOST]; int out[MOST], m = 0; RGCell from = c[k];
    c[k] = to; set[k] = true;
    for (int i = 0; i < n; i++) if (i != k) { set[i] = !Hit(c[i], to); if (!set[i]) out[m++] = i; }
    // The large ones choose first, then from the top left.
    for (int i = 1; i < m; i++) for (int j = i; j > 0; j--) {
        RGCell a = c[out[j - 1]], b = c[out[j]]; int d = b.w * b.h - a.w * a.h;
        if (d > 0 || (d == 0 && (b.y < a.y || (b.y == a.y && b.x < a.x)))) { int t = out[j]; out[j] = out[j - 1]; out[j - 1] = t; } else break;
    }
    for (int q = 0; q < m; q++) {
        int i = out[q]; RGCell r = c[i];
        // As on iOS 27: into the room that has become free, the way they lay before; else to the nearest free place.
        r.x = from.x + (c[i].x - to.x); r.y = from.y + (c[i].y - to.y);
        if (Free(c, set, n, r, cols, rows)) { c[i] = r; set[i] = true; continue; }
        int best = 1 << 30; RGCell at = r;
        for (r.y = 0; r.y + r.h <= rows; r.y++) for (r.x = 0; r.x + r.w <= cols; r.x++) {
            if (!Free(c, set, n, r, cols, rows)) continue;
            int d = 4 * ((r.x - c[i].x) * (r.x - c[i].x) + (r.y - c[i].y) * (r.y - c[i].y)) + (r.y < c[i].y);   // rather down than up
            if (sPage) { int p = r.y / sPage - c[i].y / sPage; d += p < 0 ? 200000 * -p + 100000 : 100000 * p; }   // on its page if there is room, else on the next one
            if (d < best) { best = d; at = r; }
        }
        if (best == 1 << 30) { memcpy(c, old, n * sizeof *c); return false; }
        c[i] = at; set[i] = true;
    }
    return true;
}

int RGPlaceTidy(RGCell *c, int n) {
    if (!sPage) return 1;
    int last = (RGPlaceRows(c, n) - 1) / sPage, up = 0;
    for (int p = 0; p <= last; p++) {
        bool any = false; for (int i = 0; i < n; i++) if (c[i].x >= 0 && c[i].y / sPage == p - up) any = true;
        if (any) continue;
        for (int i = 0; i < n; i++) if (c[i].x >= 0 && c[i].y / sPage > p - up) c[i].y -= sPage;
        up++;
    }
    int k = last + 1 - up; return k > 0 ? k : 1;
}
