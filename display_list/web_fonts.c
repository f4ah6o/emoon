/* Browser layout measures advances before glyph positions are snapped to
 * device pixels. GPUI rasterizes the resulting run. Keep this optional on
 * platforms or Pango versions that lack fractional positioning. */
#include <math.h>
#include <stdint.h>
#if defined(__linux__)
#include <pango/pangoft2.h>
#if PANGO_VERSION_CHECK(1, 44, 0)
#define EMOON_FRACTIONAL_PANGO
/* A map owns fontconfig caches and may not be shared between threads.
 * Retain no text or layouts beyond a call. */
static GPrivate thread_map = G_PRIVATE_INIT(g_object_unref);
static PangoFontMap *web_map(void) {
  PangoFontMap *map = g_private_get(&thread_map);
  if (map == NULL) {
    map = pango_ft2_font_map_new();
    if (map == NULL) return NULL;
    pango_ft2_font_map_set_resolution(PANGO_FT2_FONT_MAP(map), 96, 96);
    g_private_set(&thread_map, map);
  }
  return map;
}
#endif
#endif

/* width < 0: natural width, width == 0: min-content, width > 0: line count.
 * The only caller passes the actual byte lengths of its borrowed slices. */
double emoon_web_measure(const uint8_t *text, int32_t len,
                         const uint8_t *family, int32_t family_len,
                         double size, int32_t weight, double width) {
#ifndef EMOON_FRACTIONAL_PANGO
  (void)text; (void)len; (void)family; (void)family_len;
  (void)size; (void)weight; (void)width;
  return -1;
#else
  if (!text || !family || len < 1 || len > 16384 ||
      family_len < 1 || family_len > 256 ||
      !isfinite(size) || size <= 0 || size > 512 ||
      weight < 1 || weight > 1000 || !isfinite(width) || width > 1048576 ||
      (len + 1) * size > 1048576 ||
      !g_utf8_validate((const gchar *)text, len, NULL) ||
      !g_utf8_validate((const gchar *)family, family_len, NULL)) return -1;

  PangoFontMap *map = web_map();
  if (!map) return -1;
  PangoContext *context = pango_font_map_create_context(map);
  if (!context) return -1;
  pango_context_set_language(context, pango_language_from_string("en"));
  pango_context_set_base_dir(context, PANGO_DIRECTION_LTR);
  pango_context_set_round_glyph_positions(context, FALSE);
  PangoLayout *layout = pango_layout_new(context);
  g_object_unref(context);
  if (!layout) return -1;
  PangoFontDescription *font = pango_font_description_new();
  gchar *name = g_strndup((const gchar *)family, family_len);
  pango_font_description_set_family(font, name);
  g_free(name);
  pango_font_description_set_weight(font, (PangoWeight)weight);
  pango_font_description_set_absolute_size(font, size * PANGO_SCALE);
  pango_layout_set_font_description(layout, font);
  pango_font_description_free(font);
  pango_layout_set_text(layout, (const gchar *)text, len);
  if (width >= 0) {
    pango_layout_set_wrap(layout, width == 0 ? PANGO_WRAP_WORD : PANGO_WRAP_WORD_CHAR);
    pango_layout_set_width(layout, (int)(width * PANGO_SCALE));
  }
  double result;
  if (width > 0) {
    result = pango_layout_get_line_count(layout);
  } else {
    int advance = 0;
    pango_layout_get_size(layout, &advance, NULL);
    /* Blink's LayoutUnit has 6 fractional bits. Round the run, not
     * the individual glyphs, to avoid cumulative width errors. */
    result = ceil(advance * (64.0 / PANGO_SCALE)) / 64.0;
  }
  g_object_unref(layout);
  return result;
#endif
}
