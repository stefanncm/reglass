#pragma once
typedef struct { int count; int *start; double *x, *y; } RGOutline;   // contour c has the points start[c] ..< start[c+1], closed
double RGInkAt(const RGOutline *o, double y);
void RGStretch(RGOutline *o, double tall, double stem, double s);
void RGBolder(RGOutline *o, double e, double corners);
int RGTrace(const unsigned char *px, int w, int h, int stride, double unit, double left, double base, RGOutline *o);   // free it with RGFree
void RGFree(RGOutline *o);
