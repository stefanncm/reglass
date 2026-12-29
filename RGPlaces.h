// Where the controls of Control Center go on their grid. Plain sums, so they can be tried out without a phone.
#include <stdbool.h>
typedef struct { int x, y, w, h; } RGCell;   // x < 0: has no place yet
void RGPlaceRest(RGCell *c, int n, int cols);                               // those without a place, off the grid or on top of another get the first free one
bool RGPlaceMove(RGCell *c, int n, int k, int x, int y, int cols, int rows);   // k goes to x, y; whoever is there makes room. NO: no room, nothing changed
int  RGPlaceTop(RGCell *c, const bool *top, int n, int cols);                // as RGPlaceRest, but those of "top" get rows of their own above all others; how many rows
void RGPlacePages(int rows);   // a page has that many rows, and nothing lies across the end of one. 0: no pages
int  RGPlaceTidy(RGCell *c, int n);   // pages with nothing on them go; how many are left
int  RGPlaceRows(const RGCell *c, int n);
