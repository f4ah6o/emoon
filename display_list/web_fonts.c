/* Browser layout and painting must shape the same glyphs at the same
 * fractional advances. Do not round the pen position between glyphs. */
#include <math.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#if defined(__linux__)
#include <pango/pangoft2.h>
#if PANGO_VERSION_CHECK(1, 44, 0)
#define EMOON_FRACTIONAL_PANGO
/* A map and its FreeType faces belong to one thread. Cache a small
 * bounded set of faces, never application text, layouts or pixels. */
enum { FACE_LIMIT = 8 };
typedef struct {
  FT_Face face;
  char *file;
  int index;
  FT_F26Dot6 size;
} WebFace;

typedef struct {
  PangoFontMap *map;
  FT_Library library;
  WebFace faces[FACE_LIMIT];
  uint8_t coverage[8][256];
  unsigned next;
} WebFonts;

static void destroy_fonts(void *data) {
  WebFonts *fonts = data;
  for (int i = 0; i < FACE_LIMIT; ++i) {
    if (fonts->faces[i].face) FT_Done_Face(fonts->faces[i].face);
    g_free(fonts->faces[i].file);
  }
  if (fonts->library) FT_Done_FreeType(fonts->library);
  g_object_unref(fonts->map);
  g_free(fonts);
}

static GPrivate thread_fonts = G_PRIVATE_INIT(destroy_fonts);

static WebFonts *web_fonts(void) {
  WebFonts *fonts = g_private_get(&thread_fonts);
  if (!fonts) {
    PangoFontMap *map = pango_ft2_font_map_new();
    if (!map) return NULL;
    pango_ft2_font_map_set_resolution(PANGO_FT2_FONT_MAP(map), 96, 96);
    fonts = g_new0(WebFonts, 1);
    fonts->map = map;
    g_private_set(&thread_fonts, fonts);
  }
  return fonts;
}

/* Pango can keep an ASCII space in the preceding fallback run. CSS
 * takes that space from the first available font, so the next word
 * otherwise drifts, especially in mixed-script labels. Keep ordinary
 * kerning pairs together, and skip faces without a space of their own. */
static void use_primary_spaces(PangoLayout *layout, const uint8_t *text, int len,
                               PangoAttrList *attrs) {
  PangoFont *primary = NULL;
  int spans = 0;
  for (int i = 1; i < len && spans < 256; ++i) {
    if (text[i] != ' ' || text[i - 1] < 128) continue;
    if (!primary) {
      primary = pango_context_load_font(pango_layout_get_context(layout),
                                        pango_layout_get_font_description(layout));
      if (!primary || !pango_font_has_char(primary, ' ')) break;
    }
    const char *base = (const char *)text;
    const char *prev = g_utf8_find_prev_char(base, base + i);
    if (!prev || pango_font_has_char(primary, g_utf8_get_char(prev))) continue;
    int end = i + 1;
    while (end < len && text[end] == ' ') ++end;
    if (!attrs) attrs = pango_attr_list_new();
    PangoAttribute *attr = pango_attr_fallback_new(FALSE);
    attr->start_index = i;
    attr->end_index = end;
    pango_attr_list_insert(attrs, attr);
    i = end - 1;
    ++spans;
  }
  if (primary) g_object_unref(primary);
  if (attrs) {
    pango_layout_set_attributes(layout, attrs);
    pango_attr_list_unref(attrs);
  }
}

/* text-autospace: normal. Keep the gap in the private Pango layout
 * so measurement, elision and ink use exactly the same advances. The DOM
 * and command stream keep the original UTF-8, including combining marks. */
enum { GAP_LIMIT = 256, OBJECT_BYTES = 3 };
typedef struct {
  int count;
  int offset[GAP_LIMIT];
  int advance[GAP_LIMIT];
} WebGaps;

static int spacing_class(gunichar c) {
  if (!g_unichar_isalpha(c) && !g_unichar_isdigit(c)) return 0;
  if (!g_unichar_iswide(c)) return 1;
  switch (g_unichar_get_script(c)) {
    case G_UNICODE_SCRIPT_HAN:
    case G_UNICODE_SCRIPT_KATAKANA:
    case G_UNICODE_SCRIPT_HIRAGANA:
    case G_UNICODE_SCRIPT_HANGUL:
    case G_UNICODE_SCRIPT_BOPOMOFO:
      return 2;
    default:
      return c == 0x30fc ? 2 : 0;
  }
}

/* Pango itemizes Hiragana and Katakana separately. Browsers shape kana
 * together, so a kerning pair spanning two items can change the advance.
 * Use the resolved font, not a fixed tracking value. Accept only adjacent
 * single-glyph clusters whose glyph IDs and offsets stay the same. */
static int kana_letter(gunichar c) {
  return c >= 0x3041 && c <= 0x30ff && g_unichar_isalpha(c);
}

static int mixed_kana(const char *text, int len) {
  /* All the kana letters considered here start with UTF-8 byte E3. */
  if (!memchr(text, 0xe3, len)) return 0;
  GUnicodeScript previous = G_UNICODE_SCRIPT_INVALID_CODE;
  for (const char *p = text; p < text + len; p = g_utf8_next_char(p)) {
    gunichar c = g_utf8_get_char(p);
    if (!kana_letter(c)) {
      previous = G_UNICODE_SCRIPT_INVALID_CODE;
      continue;
    }
    GUnicodeScript script = g_unichar_get_script(c);
    if (previous != G_UNICODE_SCRIPT_INVALID_CODE && script != previous)
      return 1;
    previous = script;
  }
  return 0;
}

static void kana_pairs(PangoLayout *layout, const char *text, int len,
                       WebGaps *pairs) {
  pango_layout_set_text(layout, text, len);
  if (pango_layout_get_line_count(layout) != 1) return;
  PangoLayoutLine *line = pango_layout_get_line_readonly(layout, 0);
  if (!line || line->resolved_dir != PANGO_DIRECTION_LTR) return;
  PangoGlyphString *pair = pango_glyph_string_new();
  int count = 0;
  for (GSList *p = line->runs; p && p->next; p = p->next) {
    if (++count > GAP_LIMIT) { pairs->count = 0; break; }
    PangoGlyphItem *a = p->data, *b = p->next->data;
    PangoAnalysis *left = &a->item->analysis, *right = &b->item->analysis;
    if (left->script == right->script ||
        left->level || right->level || !left->font || left->font != right->font ||
        !a->glyphs->num_glyphs || !b->glyphs->num_glyphs) continue;
    int n = a->glyphs->num_glyphs - 1;
    int start = a->item->offset + a->glyphs->log_clusters[n];
    int at = b->item->offset;
    int end = at + (b->glyphs->num_glyphs > 1 ?
                    b->glyphs->log_clusters[1] : b->item->length);
    if (at != a->item->offset + a->item->length || b->glyphs->log_clusters[0] ||
        (n && a->glyphs->log_clusters[n-1] == a->glyphs->log_clusters[n]) ||
        start < 0 || start >= at || end <= at || end > len ||
        g_utf8_next_char(text + start) != text + at ||
        g_utf8_next_char(text + at) != text + end ||
        !kana_letter(g_utf8_get_char(text + start)) ||
        !kana_letter(g_utf8_get_char(text + at))) continue;
    const PangoGlyphInfo *x = &a->glyphs->glyphs[n], *y = &b->glyphs->glyphs[0];
    pango_shape_full(text + start, end - start, text, len, left, pair);
    if (pair->num_glyphs != 2) continue;
    const PangoGlyphInfo *u = pair->glyphs, *v = pair->glyphs + 1;
    if (u->glyph != x->glyph || v->glyph != y->glyph ||
        u->geometry.x_offset != x->geometry.x_offset ||
        u->geometry.y_offset != x->geometry.y_offset ||
        v->geometry.x_offset != y->geometry.x_offset ||
        v->geometry.y_offset != y->geometry.y_offset ||
        u->geometry.width <= 0 || x->geometry.width <= 0 ||
        // The synthetic advance corrects only the left glyph. If a font
        // also adjusts its right glyph, this bounded shortcut is not exact.
        v->geometry.width != y->geometry.width) continue;
    int delta = u->geometry.width - x->geometry.width;
    if (delta && abs(delta) <= x->geometry.width / 2) {
      pairs->offset[pairs->count] = at;
      pairs->advance[pairs->count++] = delta;
    }
  }
  pango_glyph_string_free(pair);
}


static GString *insert_gaps(const char *s, int len, double size, WebGaps *gaps,
                            PangoAttrList **attrs, const WebGaps *pairs,
                            int autospace) {
  int prev = 0, j = 0;
  int space = (int)lround(size * PANGO_SCALE / 8.0);
  gaps->count = 0;
  for (const char *p = s; p < s + len; p = g_utf8_next_char(p)) {
    gunichar c = g_utf8_get_char(p);
    if (g_unichar_ismark(c)) continue;
    int kind = autospace ? spacing_class(c) : 0;
    int advance = 0;
    if (j < pairs->count && pairs->offset[j] == p - s)
      advance = pairs->advance[j++];
    else if (kind && prev && kind != prev)
      advance = space;
    if (advance) {
      if (gaps->count == GAP_LIMIT) {
        gaps->count = 0;
        return NULL;
      }
      gaps->offset[gaps->count] = (int)(p - s);
      gaps->advance[gaps->count++] = advance;
    }
    prev = kind;
  }
  if (!gaps->count) return NULL;
  PangoRectangle ink = {0, 0, 0, 0};
  PangoRectangle box = {0, 0, 0, 0};
  *attrs = pango_attr_list_new();
  GString *out = g_string_sized_new(len + gaps->count * OBJECT_BYTES);
  int start = 0;
  for (int i = 0; i < gaps->count; ++i) {
    int at = gaps->offset[i];
    g_string_append_len(out, s + start, at - start);
    box.width = gaps->advance[i];
    PangoAttribute *gap = pango_attr_shape_new(&ink, &box);
    gap->start_index = out->len;
    g_string_append_unichar(out, 0xfffc);
    gap->end_index = out->len;
    pango_attr_list_insert(*attrs, gap);
    start = at;
  }
  g_string_append_len(out, s + start, len - start);
  return out;
}

static int source_offset(const WebGaps *gaps, int cut) {
  for (int i = 0; i < gaps->count && gaps->offset[i] < cut; ++i)
    cut -= OBJECT_BYTES;
  return cut;
}

typedef enum { CSS_ADVANCES, NATIVE_INK } WebShapeMode;

static PangoLayout *web_layout(WebFonts *fonts, const uint8_t *text, int len,
                               const uint8_t *family, int family_len,
                               double size, int weight, WebGaps *gaps,
                               WebShapeMode mode, double spacing, int autospace) {
  if (!text || !family || len < 1 || len > 16384 ||
      family_len < 1 || family_len > 256 ||
      !isfinite(size) || size <= 0 || size > 512 ||
      weight < 1 || weight > 1000 ||
      !isfinite(spacing) || fabs(spacing) > 128 ||
      (len + 1) * (size + fabs(spacing)) > 1048576 ||
      !g_utf8_validate((const gchar *)text, len, NULL) ||
      !g_utf8_validate((const gchar *)family, family_len, NULL)) return NULL;

  PangoContext *context = pango_font_map_create_context(fonts->map);
  if (!context) return NULL;
  pango_context_set_language(context, pango_language_from_string("en"));
  pango_context_set_base_dir(context, PANGO_DIRECTION_LTR);
  if (mode == CSS_ADVANCES) pango_context_set_round_glyph_positions(context, FALSE);
  PangoLayout *layout = pango_layout_new(context);
  g_object_unref(context);
  if (!layout) return NULL;
  PangoFontDescription *font = pango_font_description_new();
  gchar *name = g_strndup((const gchar *)family, family_len);
  pango_font_description_set_family(font, name);
  g_free(name);
  pango_font_description_set_weight(font, (PangoWeight)weight);
  pango_font_description_set_absolute_size(font, size * PANGO_SCALE);
  pango_layout_set_font_description(layout, font);
  pango_font_description_free(font);
  if (mode == NATIVE_INK) {
    pango_layout_set_text(layout, (const gchar *)text, len);
    return layout;
  }
  PangoAttrList *attrs = NULL;
  WebGaps pairs;
  pairs.count = gaps->count = 0;
  if (spacing == 0 && mixed_kana((const char *)text, len))
    kana_pairs(layout, (const char *)text, len, &pairs);
  GString *expanded = (autospace || pairs.count) ?
      insert_gaps((const char *)text, len, size, gaps, &attrs, &pairs, autospace) : NULL;
  if (expanded) {
    text = (const uint8_t *)expanded->str;
    len = (int)expanded->len;
  }
  pango_layout_set_text(layout, (const gchar *)text, len);
  /* Apply spacing to graphemes, not synthetic autospace objects.
   * Including a shaped object adds an extra unit while breaking lines
   * or eliding but not to the final width. Use the expanded byte ranges. */
  if (spacing != 0) {
    if (!attrs) attrs = pango_attr_list_new();
    int start = 0;
    int count = gaps->count;
    for (int i = 0; i <= count; ++i) {
      int end = i == count ? len : gaps->offset[i] + OBJECT_BYTES * i;
      PangoAttribute *attr = pango_attr_letter_spacing_new(
          (int)lround(spacing * PANGO_SCALE));
      attr->start_index = start;
      attr->end_index = end;
      pango_attr_list_insert(attrs, attr);
      start = end + OBJECT_BYTES;
    }
  }
  use_primary_spaces(layout, text, len, attrs);
  if (expanded) g_string_free(expanded, TRUE);
  return layout;
}
#endif
#endif

/* Pango can substitute the desktop default for an unknown name. Return
 * the actual family to the CSS resolver so it can distinguish that case
 * from a match or a standard alias. Copy only the bounded UTF-8 name. */
int32_t emoon_web_local_family(const uint8_t *name, int32_t len,
                               uint8_t *out, int32_t capacity) {
#ifndef EMOON_FRACTIONAL_PANGO
  (void)name; (void)len; (void)out; (void)capacity;
  return 0;
#else
  if (!name || len <= 0 || len > 160 || !out || capacity != 160 ||
      !g_utf8_validate((const gchar *)name, len, NULL)) return 0;
  WebFonts *fonts = web_fonts();
  if (!fonts) return 0;
  PangoContext *ctx = pango_font_map_create_context(fonts->map);
  if (!ctx) return 0;
  pango_context_set_language(ctx, pango_language_from_string("en"));
  PangoFontDescription *desc = pango_font_description_new();
  char family[161];
  memcpy(family, name, len);
  family[len] = 0;
  pango_font_description_set_family(desc, family);
  pango_font_description_set_absolute_size(desc, 16 * PANGO_SCALE);
  PangoFont *font = pango_context_load_font(ctx, desc);
  pango_font_description_free(desc);
  g_object_unref(ctx);
  if (!font) return 0;
  desc = pango_font_describe(font);
  const char *selected = pango_font_description_get_family(desc);
  size_t n = selected ? strlen(selected) : 0;
  if (n > 0 && n <= (size_t)capacity && !strchr(selected, ','))
    memcpy(out, selected, n);
  else
    n = 0;
  pango_font_description_free(desc);
  g_object_unref(font);
  return (int32_t)n;
#endif
}

/* Geometry for an unwrapped *native* text run. Keep Pango's default
 * glyph rounding and spacing for the GPUI ink box. Intrinsic widths and
 * line breaking use the fractional CSS path below. Share only the thread's
 * font map, not the layout or the caller's text. */
int32_t emoon_web_natural_metrics(const uint8_t *text, int32_t len,
                                 const uint8_t *family, int32_t family_len,
                                 double size, int32_t weight, double *out,
                                 int32_t capacity) {
#ifndef EMOON_FRACTIONAL_PANGO
  (void)text; (void)len; (void)family; (void)family_len;
  (void)size; (void)weight; (void)out; (void)capacity;
  return 0;
#else
  if (!out || capacity != 6) return 0;
  WebFonts *fonts = web_fonts();
  if (!fonts) return 0;
  PangoLayout *layout = web_layout(fonts, text, len, family, family_len, size,
                                   weight, NULL, NATIVE_INK, 0, 0);
  if (!layout) return 0;
  PangoRectangle logical = {0};
  pango_layout_get_extents(layout, NULL, &logical);
  int lines = pango_layout_get_line_count(layout);
  int missing = pango_layout_get_unknown_glyphs_count(layout);
  int baseline = pango_layout_get_baseline(layout);
  PangoRectangle first = {0};
  PangoLayoutLine *line = pango_layout_get_line_readonly(layout, 0);
  if (line) pango_layout_line_get_extents(line, NULL, &first);
  g_object_unref(layout);
  if (logical.width < 0 || logical.height < 0 || lines < 1 || missing < 0)
    return 0;
  out[0] = logical.width / (double)PANGO_SCALE;
  out[1] = logical.height / (double)PANGO_SCALE;
  out[2] = baseline / (double)PANGO_SCALE;
  out[3] = (first.height > 0 ? first.height : logical.height) / (double)PANGO_SCALE;
  out[4] = lines;
  out[5] = missing;
  return 1;
#endif
}

/* A single CSS normal line includes the primary font's strut as well as
 * the fonts selected for its glyphs. Round each baseline distance before
 * combining them. Rounding the total height can change the following row
 * and does not tell us where to place the fallback ink. */
int32_t emoon_web_normal_line(const uint8_t *text, int32_t len,
                             const uint8_t *family, int32_t family_len,
                             double size, int32_t weight, double *out,
                             int32_t capacity) {
#ifndef EMOON_FRACTIONAL_PANGO
  (void)text; (void)len; (void)family; (void)family_len;
  (void)size; (void)weight; (void)out; (void)capacity;
  return 0;
#else
  if (!out || capacity != 2) return 0;
  WebFonts *fonts = web_fonts();
  if (!fonts) return 0;
  PangoLayout *layout = web_layout(fonts, text, len, family, family_len, size,
                                   weight, NULL, NATIVE_INK, 0, 0);
  if (!layout) return 0;
  PangoLayoutLine *line = pango_layout_get_line_readonly(layout, 0);
  if (!line || pango_layout_get_line_count(layout) != 1) {
    g_object_unref(layout);
    return 0;
  }
  PangoRectangle box = {0};
  pango_layout_line_get_extents(line, NULL, &box);
  PangoContext *ctx = pango_layout_get_context(layout);
  PangoFont *font = pango_context_load_font(
      ctx, pango_layout_get_font_description(layout));
  if (!font) {
    g_object_unref(layout);
    return 0;
  }
  PangoFontMetrics *m = pango_font_get_metrics(font, pango_context_get_language(ctx));
  int a = pango_font_metrics_get_ascent(m);
  int d = pango_font_metrics_get_descent(m);
  int h = pango_font_metrics_get_height(m);
  pango_font_metrics_unref(m);
  g_object_unref(font);
  g_object_unref(layout);
  if (a < 0 || d < 0 || box.height <= 0 || box.y > 0 || box.y < -box.height)
    return 0;
  int gap = h > a && h - a > d ? PANGO_PIXELS(h - a - d) : 0;
  int above = MAX(PANGO_PIXELS(-box.y), PANGO_PIXELS(a) + gap / 2);
  int below = MAX(PANGO_PIXELS(box.height + box.y), PANGO_PIXELS(d) + gap - gap / 2);
  if (above + below <= 0) return 0;
  out[0] = above + below;
  out[1] = above;
  return 1;
#endif
}

/* width < 0: natural width, width == 0: min-content, width > 0: line count.
 * The only caller passes the actual byte lengths of its borrowed slices. */
double emoon_web_measure(const uint8_t *text, int32_t len,
                         const uint8_t *family, int32_t family_len,
                         double size, int32_t weight, double width, int32_t autospace, double spacing) {
#ifndef EMOON_FRACTIONAL_PANGO
  (void)autospace; (void)spacing;
  (void)text; (void)len; (void)family; (void)family_len;
  (void)size; (void)weight; (void)width;
  return -1;
#else
  if (!isfinite(width) || width > 1048576) return -1;
  WebFonts *fonts = web_fonts();
  if (!fonts) return -1;
  WebGaps gaps;
  PangoLayout *layout = web_layout(fonts, text, len, family, family_len, size,
                                   weight, &gaps, CSS_ADVANCES, spacing, autospace);
  if (!layout) return -1;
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
    /* Pango uses the full spacing when breaking and eliding, then
     * removes one unit at the edges in the reported width. The CSS
     * advance includes the final grapheme's spacing too. */
    double total = fmax(0, (double)advance + lround(spacing * PANGO_SCALE));
    result = ceil(total * (64.0 / PANGO_SCALE)) / 64.0;
  }
  g_object_unref(layout);
  return result;
#endif
}

/* Each pair gives a UTF-8 end offset and the visible advance in 1/64 px.
 * Keep the break space in the text, but let Pango exclude its advance.
 * Reject hard breaks, outsize words and partial results. The caller must
 * still check that the line count matches the existing layout. */
int32_t emoon_web_line_boxes(const uint8_t *text, int32_t len,
                             const uint8_t *family, int32_t family_len,
                             double size, int32_t weight, double room,
                             int32_t *out, int32_t capacity) {
#ifndef EMOON_FRACTIONAL_PANGO
  (void)text; (void)len; (void)family; (void)family_len; (void)size;
  (void)weight; (void)room; (void)out; (void)capacity;
  return 0;
#else
  if (!out || capacity < 4 || !isfinite(room) || room <= 0 || room > 1048576) return 0;
  WebFonts *fonts = web_fonts();
  if (!fonts) return 0;
  WebGaps gaps;
  PangoLayout *layout = web_layout(fonts, text, len, family, family_len, size,
                                   weight, &gaps, CSS_ADVANCES, 0.0, 0);
  if (!layout) return 0;
  int width = (int)(room * PANGO_SCALE);
  pango_layout_set_width(layout, width);
  pango_layout_set_wrap(layout, PANGO_WRAP_WORD);
  int count = pango_layout_get_line_count(layout);
  int end = 0, written = 0;
  int expanded_len = len + OBJECT_BYTES * gaps.count;
  if (count >= 2 && count <= capacity / 2) {
    for (int i = 0; i < count; ++i) {
      PangoLayoutLine *line = pango_layout_get_line_readonly(layout, i);
      if (!line || line->start_index != end || line->length <= 0 ||
          line->length > expanded_len - end || line->resolved_dir != PANGO_DIRECTION_LTR) break;
      PangoRectangle logical;
      pango_layout_line_get_extents(line, NULL, &logical);
      if (logical.width <= 0 || logical.width > width) break;
      end += line->length;
      int source_end = source_offset(&gaps, end);
      if (source_end <= (i ? out[2 * i - 2] : 0) || source_end > len) break;
      out[2 * i] = source_end;
      out[2 * i + 1] = (int32_t)ceil(logical.width * (64.0 / PANGO_SCALE));
      ++written;
    }
  }
  g_object_unref(layout);
  return end == expanded_len && written == count ? count : 0;
#endif
}

/* Return the byte offset of Pango's synthesized ellipsis run. A shaped
 * cluster (including combining marks and ligatures) must stay intact.
 * len means no elision, -1 means the platform does not support this run. */
int32_t emoon_web_ellipsis(const uint8_t *text, int32_t len,
                           const uint8_t *family, int32_t family_len,
                           double size, int32_t weight, double room, int32_t autospace, double spacing) {
#ifndef EMOON_FRACTIONAL_PANGO
  (void)autospace; (void)spacing;
  (void)text; (void)len; (void)family; (void)family_len;
  (void)size; (void)weight; (void)room;
  return -1;
#else
  if (!isfinite(room) || room < 0 || room > 1048576) return -1;
  WebFonts *fonts = web_fonts();
  if (!fonts) return -1;
  WebGaps gaps;
  PangoLayout *layout = web_layout(fonts, text, len, family, family_len, size,
                                   weight, &gaps, CSS_ADVANCES, spacing, autospace);
  if (!layout) return -1;
  pango_layout_set_width(layout, (int)(room * PANGO_SCALE));
  pango_layout_set_ellipsize(layout, PANGO_ELLIPSIZE_END);
  int cut = -1;
  PangoLayoutLine *line = pango_layout_get_line_readonly(layout, 0);
  if (line && line->resolved_dir == PANGO_DIRECTION_LTR &&
      pango_layout_get_line_count(layout) == 1) {
    if (!pango_layout_is_ellipsized(layout)) cut = len;
    for (GSList *p = line->runs; p && cut < 0; p = p->next) {
      PangoGlyphItem *run = p->data;
      if (run->item->analysis.flags & PANGO_ANALYSIS_FLAG_IS_ELLIPSIS)
        cut = source_offset(&gaps, run->item->offset);
    }
    /* CSS clips the first grapheme, rather than eliding the entire
     * line, when even that grapheme plus the ellipsis cannot fit. */
    if (cut == 0) {
      int count = 0;
      const PangoLogAttr *attrs = pango_layout_get_log_attrs_readonly(layout, &count);
      const char *base = pango_layout_get_text(layout);
      for (int i = 1; i < count; ++i) {
        if (attrs[i].is_cursor_position) {
          cut = (int)(g_utf8_offset_to_pointer(base, i) - base);
          if (autospace) cut = source_offset(&gaps, cut);
          break;
        }
      }
    }
  }
  g_object_unref(layout);
  return cut;
#endif
}

#ifdef EMOON_FRACTIONAL_PANGO
/* A private face keeps FT_Set_Transform away from Pango's cached metrics.
 * Leave color, bitmap, synthetic and variable faces on the GPUI path. */
static FT_Face run_face(WebFonts *fonts, PangoFont *font, double size) {
  if (!PANGO_IS_FC_FONT(font)) return NULL;
  FcPattern *pattern = pango_fc_font_get_pattern(PANGO_FC_FONT(font));
  FcChar8 *file = NULL;
  int index = 0;
  FcBool bold;
  FcMatrix *matrix;
  if (!pattern || FcPatternGetString(pattern, FC_FILE, 0, &file) != FcResultMatch ||
      FcPatternGetInteger(pattern, FC_INDEX, 0, &index) != FcResultMatch ||
      (FcPatternGetBool(pattern, FC_EMBOLDEN, 0, &bold) == FcResultMatch && bold) ||
      (FcPatternGetMatrix(pattern, FC_MATRIX, 0, &matrix) == FcResultMatch &&
       (matrix->xx != 1 || matrix->yy != 1 || matrix->xy != 0 || matrix->yx != 0)))
    return NULL;
  const FT_F26Dot6 px = (FT_F26Dot6)llround(size * 64);
  for (int i = 0; i < FACE_LIMIT; ++i) {
    WebFace *slot = &fonts->faces[i];
    if (slot->face && slot->index == index && !strcmp(slot->file, (const char *)file)) {
      if (slot->size != px && FT_Set_Char_Size(slot->face, 0, px, 72, 72)) return NULL;
      slot->size = px;
      return slot->face;
    }
  }
  if (!fonts->library && FT_Init_FreeType(&fonts->library)) return NULL;
  FT_Face face = NULL;
  if (FT_New_Face(fonts->library, (const char *)file, index, &face)) return NULL;
  if (!FT_IS_SCALABLE(face) || FT_HAS_COLOR(face) || FT_HAS_MULTIPLE_MASTERS(face) ||
      FT_Set_Char_Size(face, 0, px, 72, 72)) {
    FT_Done_Face(face);
    return NULL;
  }
  WebFace *slot = &fonts->faces[fonts->next++ % FACE_LIMIT];
  if (slot->face) FT_Done_Face(slot->face);
  g_free(slot->file);
  *slot = (WebFace){face, g_strdup((const char *)file), index, px};
  return face;
}

/* Linux Chromium uses text gamma 1.2 and contrast 0.2 (skia/BUILD.gn).
 * The grayscale mask has one curve per three-bit luminance. Quantize
 * channels before applying the fixed-point BT.709 weights. */
static unsigned ink_level(unsigned channel) {
  return ((channel >> 5) * 255 + 3) / 7;
}

static const uint8_t *ink_curve(WebFonts *fonts, uint32_t color) {
  unsigned r = ink_level(color >> 24);
  unsigned g = ink_level((color >> 16) & 255);
  unsigned b = ink_level((color >> 8) & 255);
  unsigned index = (54 * r + 183 * g + 19 * b) >> 13;
  uint8_t *curve = fonts->coverage[index];
  if (curve[255]) return curve;
  /* Invert ordinary source-over so that a partial edge looks like a
   * linear-light blend against the complementary shade. Gamma is stored
   * with six fractional bits. None of the eight shades is exactly 1/2. */
  const double gamma = floor(1.2 * 64) / 64;
  const double ink = ink_level(index << 5) / 255.0;
  const double paper = 1.0 - ink;
  const double background = pow(paper, gamma);
  const double span = pow(ink, gamma) - background;
  for (int i = 1; i < 255; ++i) {
    double a = i / 255.0;
    a += 0.2 * background * a * (1.0 - a);
    double shade = pow(background + a * span, 1.0 / gamma);
    curve[i] = (uint8_t)lround(255 * (shade - paper) / (ink - paper));
  }
  curve[255] = 255;
  return curve;
}

/* Match a grayscale subpixel rasterizer's four horizontal phases. Keep
 * full precision in the advance, then choose a phase at each glyph. */
static int draw_glyph(FT_Face face, PangoGlyph glyph, double x, int y,
                      int w, int h, uint32_t color, const uint8_t *curve,
                      uint8_t *dest) {
  if ((glyph & PANGO_GLYPH_UNKNOWN_FLAG) || x < -512 || x > w + 512) return 0;
  int q = (int)lround(x * 4);
  int left = (int)floor(q * 0.25);
  FT_Vector phase = { (q - left * 4) * 16, 0 };
  FT_Set_Transform(face, NULL, &phase);
  if (FT_Load_Glyph(face, glyph, FT_LOAD_NO_BITMAP | FT_LOAD_TARGET_LIGHT) ||
      FT_Render_Glyph(face->glyph, FT_RENDER_MODE_NORMAL)) return 0;
  FT_Bitmap *bmp = &face->glyph->bitmap;
  if (bmp->width == 0 || bmp->rows == 0) return 1;
  left += face->glyph->bitmap_left;
  int top = y - face->glyph->bitmap_top;
  if (bmp->pixel_mode != FT_PIXEL_MODE_GRAY || !bmp->buffer ||
      left < 0 || top < 0 || left >= w || top >= h ||
      bmp->width > (unsigned)(w - left) || bmp->rows > (unsigned)(h - top) ||
      bmp->pitch < (int)bmp->width) return 0;
  for (unsigned row = 0; row < bmp->rows; ++row) {
    const uint8_t *src = bmp->buffer + (size_t)row * bmp->pitch;
    uint8_t *p = dest + ((top + row) * w + left) * 4;
    for (unsigned col = 0; col < bmp->width; ++col, p += 4) {
      /* Composite coverage before applying the run's opacity. */
      unsigned alpha = color & 255u;
      p[0] = color >> 24;
      p[1] = color >> 16;
      p[2] = color >> 8;
      p[3] += ((alpha - p[3]) * curve[src[col]] + 127u) / 255u;
    }
  }
  return 1;
}
#endif

/* The display_list_gpui adapter supplies a fresh zero-filled RGBA8 buffer.
 * On failure ignore all partial output and draw the original text run. */
int32_t emoon_web_raster(const uint8_t *text, int32_t len,
                         const uint8_t *family, int32_t family_len,
                         double size, int32_t weight, int32_t autospace, double spacing,
                         double origin_x,
                         int32_t origin_y, int32_t width, int32_t height,
                         uint32_t color, uint8_t *dest, int32_t capacity) {
#ifndef EMOON_FRACTIONAL_PANGO
  (void)autospace; (void)spacing;
  (void)text; (void)len; (void)family; (void)family_len; (void)size; (void)weight;
  (void)origin_x; (void)origin_y; (void)width; (void)height; (void)color;
  (void)dest; (void)capacity;
  return 0;
#else
  if (!dest || len > 8192 || size < 1 || size > 128 ||
      !isfinite(origin_x) || origin_x < 0 || origin_x > width ||
      origin_y < 0 || origin_y > height || width < 1 || height < 1 ||
      width > 4096 || height > 256 || width * height > 131072 ||
      capacity != width * height * 4) return 0;
  WebFonts *fonts = web_fonts();
  if (!fonts) return 0;
  WebGaps gaps;
  PangoLayout *layout = web_layout(fonts, text, len, family, family_len, size,
                                   weight, &gaps, CSS_ADVANCES, spacing, autospace);
  if (!layout) return 0;
  int ok = 0;
  if (pango_layout_get_line_count(layout) != 1) goto done;
  int baseline = origin_y + PANGO_PIXELS(pango_layout_get_baseline(layout));
  PangoLayoutLine *line = pango_layout_get_line_readonly(layout, 0);
  if (!line || !line->runs) goto done;
  const uint8_t *curve = ink_curve(fonts, color);
  int count = 0;
  int64_t advance = 0;
  for (GSList *p = line->runs; p; p = p->next) {
    if (++count > 64) goto done;
    PangoGlyphItem *run = p->data;
    FT_Face face = NULL;
    for (int i = 0; i < run->glyphs->num_glyphs; ++i) {
      const PangoGlyphInfo *g = &run->glyphs->glyphs[i];
      /* A Pango shape may carry only advance (e.g. an autospace).
       * Empty glyphs have no ink and no meaningful color flag. */
      if (g->glyph == PANGO_GLYPH_EMPTY) {
        advance += g->geometry.width;
        continue;
      }
#if PANGO_VERSION_CHECK(1, 50, 0)
      if (g->attr.is_color) goto done;
#endif
      if (!face) {
        face = run_face(fonts, run->item->analysis.font, size);
        if (!face) goto done;
      }
      double x = origin_x + (advance + g->geometry.x_offset) / (double)PANGO_SCALE;
      int y = baseline + (int)lround(g->geometry.y_offset / (double)PANGO_SCALE);
      if (!draw_glyph(face, g->glyph, x, y, width, height, color, curve, dest)) {
        goto done;
      }
      advance += g->geometry.width;
    }
  }
  ok = 1;
done:
  g_object_unref(layout);
  return ok;
#endif
}
