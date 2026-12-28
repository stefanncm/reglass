// RGIconArt.c: icon styles from a flat picture.
typedef enum { RGIconPlain, RGIconDark, RGIconClear, RGIconTintLight, RGIconTintDark } RGIconLook;
// px: n x n points, RGBA, premultiplied, changed in place. tint: 0 - 1, red, green, blue. 0: left alone, 1: no plate found, 2: plate and symbol
int RGIconArt(unsigned char *px, int n, RGIconLook look, const float tint[3]);
