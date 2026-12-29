// Actual PangoFT2 fallback and primary strut reference for CP51.
// Fail closed if the selected font lacks genuine fallback or the
// normal and fixed line have indistinguishable baselines.
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <pango/pangoft2.h>
int32_t emoon_web_normal_line(const uint8_t*,int32_t,const uint8_t*,int32_t,double,int32_t,double*,int32_t);
int32_t emoon_web_natural_metrics(const uint8_t*,int32_t,const uint8_t*,int32_t,double,int32_t,double*,int32_t);
#define CHECK(c) do { if (!(c)) { fprintf(stderr,"CP51 line failure: %s line %d\n",#c,__LINE__); return 1; } } while (0)
static const char font[]="Arial,Liberation Sans,Noto Sans CJK JP";
static const char text[]="第2章を開く";
static int normal(const char *s,double size,double *out,int cap) {
  return emoon_web_normal_line((const uint8_t*)s,(int32_t)strlen(s),(const uint8_t*)font,sizeof(font)-1,size,400,out,cap);
}
static int measured(const char *s,double size,double *out) {
  return emoon_web_natural_metrics((const uint8_t*)s,(int32_t)strlen(s),(const uint8_t*)font,sizeof(font)-1,size,400,out,6);
}
int main(void) {
  PangoFontMap *map=pango_ft2_font_map_new();
  CHECK(map);
  pango_ft2_font_map_set_resolution(PANGO_FT2_FONT_MAP(map),96,96);
  PangoContext *ctx=pango_font_map_create_context(map);
  pango_context_set_language(ctx,pango_language_from_string("en"));
  pango_context_set_base_dir(ctx,PANGO_DIRECTION_LTR);
  PangoFontDescription *desc=pango_font_description_new();
  pango_font_description_set_family(desc,font);
  pango_font_description_set_weight(desc,PANGO_WEIGHT_NORMAL);
  PangoLayout *layout=pango_layout_new(ctx);
  int fixture_height=0, fixture_delta=0;
  for (int i=0;i<4;++i) {
    const double size=(double[]){12,12.5,13,14}[i];
    pango_font_description_set_absolute_size(desc,size*PANGO_SCALE);
    pango_layout_set_font_description(layout,desc);
    pango_layout_set_text(layout,text,-1);
    CHECK(pango_layout_get_line_count(layout)==1 && pango_layout_get_unknown_glyphs_count(layout)==0);
    PangoLayoutLine *line=pango_layout_get_line_readonly(layout,0);
    CHECK(line);
    int saw_noto=0,saw_latin=0;
    for (GSList *run=line->runs;run;run=run->next) {
      PangoGlyphItem *g=run->data;
      CHECK(g->item->analysis.font);
      PangoFontDescription *actual=pango_font_describe(g->item->analysis.font);
      const char *name=pango_font_description_get_family(actual);
      CHECK(name);
      saw_noto |= strcmp(name,"Noto Sans CJK JP")==0;
      saw_latin |= strcmp(name,"Liberation Sans")==0 || strcmp(name,"Arial")==0;
      pango_font_description_free(actual);
    }
    CHECK(saw_noto && saw_latin);
    PangoRectangle logical={0};
    pango_layout_line_get_extents(line,NULL,&logical);
    PangoFont *primary=pango_context_load_font(ctx,desc);
    CHECK(primary);
    PangoFontMetrics *m=pango_font_get_metrics(primary,pango_context_get_language(ctx));
    int a=pango_font_metrics_get_ascent(m),d=pango_font_metrics_get_descent(m),h=pango_font_metrics_get_height(m);
    pango_font_metrics_unref(m);g_object_unref(primary);
    int gap=h>a && h-a>d ? PANGO_PIXELS(h-a-d):0;
    int above=MAX(PANGO_PIXELS(-logical.y),PANGO_PIXELS(a)+gap/2);
    int below=MAX(PANGO_PIXELS(logical.height+logical.y),PANGO_PIXELS(d)+gap-gap/2);
    double actual[2]={-1,-1},latin[6]={0},mixed[6]={0};
    CHECK(normal(text,size,actual,2)==1 && measured("Hg",size,latin)==1 && measured(text,size,mixed)==1);
    CHECK(actual[0]==above+below && actual[1]==above && actual[0]>actual[1] && actual[1]>0);
    CHECK(mixed[4]==1 && mixed[5]==0 && latin[4]==1 && latin[5]==0);
    int top=(int)floor(latin[2]+.5),bottom=(int)floor(latin[3]-latin[2]+.5);
    int fixed=(int)(top+floor((actual[0]-top-bottom)/2.0));
    int delta=fixed-above;
    printf("CP51_NORMAL size=%.1f height=%.0f above=%.0f fixed=%d delta=%d fallback=%d latin=%d\n",size,actual[0],actual[1],fixed,delta,saw_noto,saw_latin);
    if (size==12.5) { fixture_height=(int)actual[0]; fixture_delta=delta; }
  }
  CHECK(fixture_height>0 && fixture_delta!=0);
  double sentinel[3]={-13,-17,-19};
  CHECK(normal("Read\nanother",14,sentinel,2)==0);
  CHECK(normal(text,14,sentinel,1)==0);
  CHECK(normal(text,0,sentinel,2)==0);
  CHECK(normal(text,14,sentinel,3)==0);
  CHECK(normal("\xff",14,sentinel,2)==0);
  CHECK(sentinel[0]==-13 && sentinel[1]==-17 && sentinel[2]==-19);
  g_object_unref(layout);pango_font_description_free(desc);g_object_unref(ctx);g_object_unref(map);
  printf("CP51_NORMAL_HEIGHT=%d\nCP51_FIXED_DELTA=%d\nCP51_NORMAL_PASS\n",fixture_height,fixture_delta);
  return 0;
}
