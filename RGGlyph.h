// The white symbol out of the coloured square that a control has in Settings, as it looks in Control Center. Plain sums, so they can
// be tried out without a phone.
#include <stdbool.h>
#include <stdint.h>
bool RGGlyph(const uint8_t *px, int n, uint8_t *out, int box[4]);   // box: x, y, width, height. NO: nothing that could be a symbol
