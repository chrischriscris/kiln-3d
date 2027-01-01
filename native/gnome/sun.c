// The sundial over the picture, the time of day, and what goes with the light. Where the sun is and what that means is
// decided in Blood.
#include "gnome.h"
#if HAS_GTK
#include <langinfo.h>

enum { SHOW_SUN, SUN_AT, SUN_HAZE, SUN_SOFT, PUT_SKY };
static GtkWidget *sky, *words_, *panel, *controls, *none, *clock_, *name, *missing, *offer, *lights, *haze, *soft, *haze_row;
static float *places;
static size_t count;
static GdkRGBA colour;
static bool open_;

bool sun_open(void) { return open_; }
void toggle_sun(void) { happened_to(SUN, SHOW_SUN, 0, 0, 0, 1); }

typedef struct { GtkWidget parent; } Sky;
typedef struct { GtkWidgetClass parent; } SkyClass;
static GType sky_get_type(void);
G_DEFINE_TYPE(Sky, sky, GTK_TYPE_WIDGET)
static void sky_init(Sky *s) { gtk_widget_set_can_target(GTK_WIDGET(s), FALSE); }
static void stroke(GtkSnapshot *s, size_t from, size_t to, float w, float h, float wide, float much, float dash) {
    GskPathBuilder *b = gsk_path_builder_new();
    for (size_t i = from; i < to; i++) (i == from ? gsk_path_builder_move_to : gsk_path_builder_line_to)(b, places[i * 2] * w, places[i * 2 + 1] * h);
    GskPath *p = gsk_path_builder_free_to_path(b);
    for (int i = 0; i < 2; i++) {
        GskStroke *k = gsk_stroke_new(i ? wide : wide + 2.5);
        gsk_stroke_set_line_cap(k, GSK_LINE_CAP_ROUND), gsk_stroke_set_line_join(k, GSK_LINE_JOIN_ROUND);
        if (dash) gsk_stroke_set_dash(k, (float[]){0.1, dash - 0.1}, 2);
        gtk_snapshot_append_stroke(s, p, k, i ? &(GdkRGBA){1, 1, 1, much} : &(GdkRGBA){0, 0, 0, 0.16});
        gsk_stroke_free(k);
    }
    gsk_path_unref(p);
}
static void sky_snapshot(GtkWidget *me, GtkSnapshot *s) {
    float w = gtk_widget_get_width(me), h = gtk_widget_get_height(me);
    if (count < 5) return;
    gtk_snapshot_push_clip(s, &GRAPHENE_RECT_INIT(0, 0, w, h));
    stroke(s, 2, MIN(count, 75), w, h, 1.5, 0.6, 0);
    stroke(s, 0, 2, w, h, 1.5, 0.75, 0);
    dot_at(s, places[2] * w, places[3] * h, 3.5, &WHITE, NULL, 0, 0.45);
    if (count > 75) stroke(s, 75, count, w, h, 4.5, 1, 10);
    GskRoundedRect o;
    float x = places[0] * w, y = places[1] * h;
    gsk_rounded_rect_init_from_rect(&o, &GRAPHENE_RECT_INIT(x - 17, y - 17, 34, 34), 17);
    gtk_snapshot_append_outset_shadow(s, &o, &colour, 0, 0, 4, 28);
    dot_at(s, x, y, 17, &colour, &WHITE, 3, 0);
    gtk_snapshot_pop(s);
}
static void sky_class_init(SkyClass *k) { GTK_WIDGET_CLASS(k)->snapshot = sky_snapshot; }

static void light(int i) { happened_to(SUN, SUN_AT, i, 0, 0, 1); }
static void slid(uint32_t id, float v, bool stays) { happened_to(SUN, id, v, 0, 0, stays); }
static void put(void) { happened_to(SUN, PUT_SKY, 0, 0, 0, 1); }
static GtkWidget *slide(const char *less, const char *more, uint32_t id, GtkWidget **out) {
    char *both = g_strdup_printf("%s to %s", less, more);
    *out = slider(both, slid, id);
    g_free(both);
    gtk_widget_set_size_request(*out, 120, -1);
    return row(2, words(less, "soft"), *out, words(more, "soft"), NULL);
}

void build_sun(void) {
    sky = g_object_new(sky_get_type(), NULL);
    gtk_overlay_add_overlay(GTK_OVERLAY(over), sky);
    gtk_widget_insert_after(sky, over, canvas);
    clock_ = words("", "over-picture huge numeric"), name = words("", "over-picture large bold");
    gtk_label_set_xalign(GTK_LABEL(clock_), 0.5), gtk_label_set_xalign(GTK_LABEL(name), 0.5);
    words_ = column(0, clock_, name, NULL);
    gtk_widget_add_css_class(words_, "fades");
    gtk_widget_set_can_target(words_, FALSE);
    lights = linked(4, light);
    gtk_widget_set_halign(lights, GTK_ALIGN_CENTER);
    haze_row = slide("Clear", "Hazy", SUN_HAZE, &haze);
    controls = column(12, lights, row(22, haze_row, slide("Hard shadows", "Soft", SUN_SOFT, &soft), NULL), NULL);
    missing = words("", "soft");
    offer = worded("", G_CALLBACK(put), NULL);
    none = row(14, missing, offer, NULL);
    GtkWidget *either = column(0, controls, none, NULL);
    room(either, 18, 14);
    panel = floating(either, NULL);
    in_low(words_), in_low(panel);
}

// In the manner of the place where one is: with hours up to 12 or 24.
static char *said_time(int minutes) {
    const char *f = nl_langinfo(T_FMT);
    if (strstr(f, "%p") || strstr(f, "%r") || strstr(f, "%I") || strstr(f, "%l")) return g_strdup_printf("%d:%02d %s", (minutes / 60 + 11) % 12 + 1, minutes % 60, minutes % 1440 < 720 ? "AM" : "PM");
    return g_strdup_printf("%02d:%02d", minutes / 60 % 24, minutes % 60);
}
static GdkRGBA mix(GdkRGBA a, GdkRGBA b, double k) { return (GdkRGBA){a.red + (b.red - a.red) * k, a.green + (b.green - a.green) * k, a.blue + (b.blue - a.blue) * k, 1}; }

static void read_sun(Note *n) {
    J *d = n->d;
    if (d) {
        bool here = in(d, "minutes");
        open_ = many(d) > 0;
        if (here) {
            char *s = said_time(number_in(d, "minutes"));
            gtk_label_set_text(GTK_LABEL(clock_), s);
            g_free(s);
            gtk_label_set_text(GTK_LABEL(name), text_in(d, "name"));
            J *names = in(d, "names");
            int i = 0, on = -1;
            EACH(b, lights) {
                const char *one = text(nth(names, i));
                gtk_button_set_label(GTK_BUTTON(b), one);
                if (!strcmp(one, text_in(d, "name"))) on = i;
                i++;
            }
            light_one(lights, on);
            J *h = in(d, "haze");
            bool any = h && h->kind == 'n';
            gtk_widget_set_visible(haze_row, any);
            if (any) slide_to(haze, number(h));
            slide_to(soft, number_in(d, "soft"));
            double up = number_in(d, "up");
            colour = mix((GdkRGBA){1, 0.55, 0.16, 1}, (GdkRGBA){1, 0.83, 0.36, 1}, CLAMP(up / 40, 0, 1));
            if (up < 0) colour = mix(colour, (GdkRGBA){0.3, 0.34, 0.55, 1}, fmin(-up / 12, 0.8));
        } else if (open_) {
            gtk_label_set_text(GTK_LABEL(missing), text_in(d, "none"));
            gtk_button_set_label(GTK_BUTTON(offer), text_in(d, "offer"));
        }
        if (open_) gtk_widget_set_visible(controls, here), gtk_widget_set_visible(none, !here);
        present(words_, here);
        present(panel, open_);
    }
    g_free(places);
    places = n->f, count = n->n / 2;
    n->f = NULL;
    gtk_widget_queue_draw(sky);
}
void kiln_window_sun(const uint8_t *json, size_t n, const float *where, size_t many_) {
    Note *q = note_of(where, many_);
    if (q) q->d = read_json(json, n);
    later(read_sun, q);
}
#endif
