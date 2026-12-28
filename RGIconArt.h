// RGIconArt.c: icon styles from a flat picture.
#include <math.h>
// The plate in Tinted, Light: strong colours give a deep shade of themselves, pale ones and white a dark grey (read off
// the SE: white 31, yellow 69 55 0, teal 0 64 55).
static inline float RGTintPlate(const float t[3], int k) {
    float big = fmaxf(t[0], fmaxf(t[1], t[2])), low = fminf(t[0], fminf(t[1], t[2])), full = big > .01f ? fminf((big - low) / big * 1.8f, 1) : 0;
    return powf(t[k], 1.6f) * (.12f + .15f * full);
}
typedef enum { RGIconPlain, RGIconDark, RGIconClear, RGIconClearDark, RGIconTintLight, RGIconTintDark } RGIconLook;
// px: n x n points, RGBA, premultiplied, changed in place. tint: 0 - 1, red, green, blue. 0: left alone, 1: no plate found, 2: plate and symbol
int RGIconArt(unsigned char *px, int n, RGIconLook look, const float tint[3]);
