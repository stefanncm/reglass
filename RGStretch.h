#pragma once
typedef struct { int count; int *start; double *x, *y; } RGOutline;   // contour c has the points start[c] ..< start[c+1], closed
double RGInkAt(const RGOutline *o, double y);
void RGStretch(RGOutline *o, double tall, double stem, double s);
void RGBolder(RGOutline *o, double e, double corners);
int RGTrace(const unsigned char *px, int w, int h, int stride, double unit, double left, double base, RGOutline *o);   // free it with RGFree
void RGFree(RGOutline *o);
// RGDigits.c. In units of a digit whose flat height is 142 at the smallest, with upright strokes of 27.
double RGDraw(int digit, double h, double weight, double wide, RGOutline *o);
double RGSpace(int digit, double h, int right);
double RGColon(double h, double *dot, double *at);   // the width it takes; size of a dot and how far down the upper one lies
double RGInset(double h);
