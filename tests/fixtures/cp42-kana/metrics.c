// Non-skippable real PangoFT2 test for the Noto Sans CJK JP kana fixture.
// An unsupported font, inactive kerning pair or fallback raster is a failure.
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
double emoon_web_measure(const uint8_t*, int32_t, const uint8_t*, int32_t,
                         double, int32_t, double, int32_t, double);
int32_t emoon_web_local_family(const uint8_t*, int32_t, uint8_t*, int32_t);
int32_t emoon_web_line_boxes(const uint8_t*, int32_t, const uint8_t*, int32_t,
                            double, int32_t, double, int32_t*, int32_t);
int32_t emoon_web_ellipsis(const uint8_t*, int32_t, const uint8_t*, int32_t,
                           double, int32_t, double, int32_t, double);
int32_t emoon_web_raster(const uint8_t*, int32_t, const uint8_t*, int32_t,
                         double, int32_t, int32_t, double, double, int32_t,
                         int32_t, int32_t, uint32_t, uint8_t*, int32_t);
#define CHECK(c) do { if (!(c)) { fprintf(stderr, "CP42 kana failure: %s (line %d)\n", #c, __LINE__); return 1; } } while (0)
static const uint8_t font[] = "Noto Sans CJK JP";
#define FONT_LEN ((int32_t)sizeof(font) - 1)
static double width(const char *s, double size, int mode) {
  return emoon_web_measure((const uint8_t*)s, (int32_t)strlen(s), font,
                           FONT_LEN, size, 400, -1, mode, 0);
}
int main(void) {
  uint8_t family[160] = {0};
  CHECK(emoon_web_local_family(font, FONT_LEN, family, sizeof(family)) == FONT_LEN);
  CHECK(memcmp(family, font, FONT_LEN) == 0);
  const char mixed[] = "キーで";
  const char doubled[] = "キーでキーで";
  const int32_t mlen = sizeof(mixed) - 1, dlen = sizeof(doubled) - 1;
  for (int size = 12; size <= 15; ++size) {
    const double hira = width("きーで", size, 0);
    const double split = width("きー", size, 0) + width("で", size, 0);
    CHECK(hira > 0 && hira < split);
    CHECK(width("きー", size, 0) == width("キー", size, 0));
    CHECK(width("漢ー", size, 0) == width("キー", size, 0));
    for (int mode = 0; mode <= 1; ++mode) {
      CHECK(width(mixed, size, mode) == hira);
      CHECK(width("漢ーで", size, mode) == hira);
      CHECK(width("キーを", size, mode) == split);
      CHECK(emoon_web_ellipsis((const uint8_t*)mixed, mlen, font, FONT_LEN,
                               size, 400, hira, mode, 0) == mlen);
    }
    printf("CP42_KANA font=%s size=%d same-script=%.8f mixed=%.8f split=%.8f\n",
           font, size, hira, width(mixed, size, 0), split);
  }
  const double room = width("きーで", 13, 0);
  CHECK(room > 38 && room < 39);
  int32_t out[5] = {-1,-1,-1,-1,-1};
  CHECK(emoon_web_line_boxes((const uint8_t*)doubled, dlen, font,
                             FONT_LEN, 13, 400, room, out, 4) == 2);
  CHECK(out[0] == mlen && out[2] == dlen);
  CHECK(out[1] == (int32_t)(room * 64) && out[3] == out[1] && out[4] == -1);
  uint8_t raster[2][80*40*4] = {{0}};
  for (int mode = 0; mode <= 1; ++mode) {
    CHECK(emoon_web_raster((const uint8_t*)mixed, mlen, font, FONT_LEN,
                          13, 400, mode, 0, 10, 5, 80, 40, 0xffffffffu,
                          raster[mode], sizeof(raster[mode])) == 1);
  }
  CHECK(memcmp(raster[0], raster[1], sizeof(raster[0])) == 0);
  int ink = 0;
  for (size_t i = 3; i < sizeof(raster[0]); i += 4) if (raster[0][i]) ++ink;
  CHECK(ink > 0);
  printf("CP42_KANA_PASS lineEnds=%d,%d widths64=%d,%d sentinel=%d rasterInk=%d\n",
         out[0], out[2], out[1], out[3], out[4], ink);
  return 0;
}
