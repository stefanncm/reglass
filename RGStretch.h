#pragma once
typedef struct { int count; int *start; double *x, *y; } RGOutline;   // contour c has the points start[c] ..< start[c+1], closed
double RGInkAt(const RGOutline *o, double y);
void RGStretch(RGOutline *o, double tall, double stem, double s);
