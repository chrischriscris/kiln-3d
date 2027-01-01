// The film as a strip of small frames, the keys on it, and the curve between two of them. What a key is and what becomes
// of it is decided in Blood.
#include "gnome.h"
#if HAS_GTK
#include <ctype.h>

enum { OTHER_TRACK, PICK_KEY, KEY_TIME, KEY_CURVE, CURVE_DONE, KEY_PACE, ADD_KEY, SET_GOING, TYPED_TIME };
enum { GRASP_SOUND, PULL_SOUND, DROP_SOUND, SOUND_VOLUME, ADD_SOUND, MUTE_SOUND, PICK_SOUND };
// The sound goes in a lane of its own below the frames, if there is any.
enum { EDGE = 7, LOW = 44, TALL = 112, LANE = 32 };
enum { NOBODY, MOMENT, HEARD, MARK, FIRST, SECOND, FADE };
enum { FADE_DOT = 8 };
static J *course, *lanes, *shots;
// While a hand has an edge of a shot, the strip keeps showing this long a time, from this far before the start.
static double held_scale, held_shift;
// The small frames of each shot, by its name. So they go along with it when it is moved.
static GHashTable *clips;
static uint8_t *shapes;
static size_t shaped;
static GtkWidget *strip, *shots_view, *titles_view, *keys_row, *what, *pace, *when, *numbers, *trash;
static double time_now, duration_now;
static int wide = 460, tall = LOW;
static GPtrArray *stills;
// What the hand has: nothing, the moment, a key, or one of the two handles. Then which key, how long the film was when
// it was taken, the curve, where the hand came down, and how long a shot faded then.
static int held;
static bool moved;
static double at, long_, from_x, from_y, was_fade;
static float c[4];

bool key_picked(void) { return course && number_in(course, "picked") >= 0; }
bool sound_picked(void) { return lanes && number_in(lanes, "picked") >= 0; }
bool film_open(void) { return many(in(shots, "shots")) > 0; }
bool shot_picked(void) { return film_open() && number_in(shots, "picked") >= 0; }
bool title_picked(void) { return film_open() && in(shots, "title"); }
const char *film_before(void) { return in(shots, "back") ? text_in(shots, "back") : NULL; }
static int lane(void) { return lanes ? LANE : 0; }
static J *curve_now(void) { J *v = in(course, "curve"); return many(v) == 4 ? v : NULL; }

static double full(void) { return held_scale > 0 ? held_scale : held >= MARK ? long_ : fmax(duration_now, 1e-6); }
static double place_of(double t) { return EDGE + CLAMP((t + held_shift) / full(), 0, 1) * (gtk_widget_get_width(strip) - 2 * EDGE); }
static double time_at(double x) { return CLAMP((x - EDGE) / (gtk_widget_get_width(strip) - 2 * EDGE), 0, 1) * full(); }
// Without the sound under it.
static double film_tall(void) { return gtk_widget_get_height(strip) - lane(); }
static double row_at(void) { return film_tall() - 13; }

// The part of the strip that the curve goes through: from the key before to the one that is picked.
static graphene_rect_t box(void) {
    double a = place_of(number_in(course, "from")), b = place_of(number(nth(in(course, "marks"), number_in(course, "picked"))));
    return GRAPHENE_RECT_INIT(a, 26, b - a, row_at() - 26);
}
static graphene_point_t handle(int i, J *v) {
    graphene_rect_t r = box();
    return GRAPHENE_POINT_INIT(r.origin.x + number(nth(v, i * 2)) * r.size.width, CLAMP(r.origin.y + r.size.height - number(nth(v, i * 2 + 1)) * r.size.height, 8, film_tall() - 6));
}

typedef struct { GtkWidget parent; } Strip;
typedef struct { GtkWidgetClass parent; } StripClass;
static GType strip_get_type(void);
G_DEFINE_TYPE(Strip, strip, GTK_TYPE_WIDGET)
static void strip_init(Strip *_) {}
static void strip_measure(GtkWidget *_, GtkOrientation way, int other, int *least, int *best, int *__, int *___) {
    *least = way == GTK_ORIENTATION_VERTICAL ? tall : 80;
    *best = way == GTK_ORIENTATION_VERTICAL ? tall : wide;
}
// How loud it is, up and down from the middle: so many columns from `v` on.
static void waves(GtkSnapshot *s, const graphene_rect_t *r, const uint8_t *v, size_t n, const GdkRGBA *c) {
    GskPathBuilder *b = gsk_path_builder_new();
    double x = r->origin.x, y = r->origin.y + r->size.height / 2, high = r->size.height / 2 - 1.5, step = r->size.width / n;
    gsk_path_builder_move_to(b, x, y);
    for (size_t i = 0; i < n; i++) gsk_path_builder_line_to(b, x + (i + 0.5) * step, y - v[i] / 255.0 * high);
    gsk_path_builder_line_to(b, x + r->size.width, y);
    for (size_t i = n; i-- > 0;) gsk_path_builder_line_to(b, x + (i + 0.5) * step, y + v[i] / 255.0 * high);
    gsk_path_builder_close(b);
    GskPath *p = gsk_path_builder_free_to_path(b);
    gtk_snapshot_append_fill(s, p, GSK_FILL_RULE_WINDING, c);
    gsk_path_unref(p);
}
static void draw_lane(GtkSnapshot *s, double inner, double top) {
    bool one = sound_picked(), off = yes_in(lanes, "quiet");
    GskRoundedRect r;
    gsk_rounded_rect_init_from_rect(&r, &GRAPHENE_RECT_INIT(EDGE, top + 4, inner, LANE - 4), 7);
    gtk_snapshot_push_rounded_clip(s, &r);
    gtk_snapshot_append_color(s, &(GdkRGBA){0.14, 0.14, 0.14, 0.62}, &r.bounds);
    size_t n = shaped / (one ? 2 : 1);
    if (n) waves(s, &r.bounds, shapes, n, &(GdkRGBA){1, 1, 1, off ? 0.25 : one ? 0.34 : 0.85});
    GdkRGBA c = YELLOW;
    c.alpha = off ? 0.4 : 0.95;
    if (n && one) waves(s, &r.bounds, shapes + n, n, &c);
    gtk_snapshot_pop(s);
}
// Each shot by itself, as wide as it is long.
static void draw_shots(GtkSnapshot *s, double tall) {
    J *all = in(shots, "shots");
    for (int i = 0; i < many(all); i++) {
        J *d = nth(all, i);
        bool black = yes_in(d, "black");
        double t = number_in(d, "at"), a = place_of(t) + 1, w = fmax(place_of(t + number_in(d, "long")) - 1 - a, 1);
        GskRoundedRect r;
        gsk_rounded_rect_init_from_rect(&r, &GRAPHENE_RECT_INIT(a, 3, w, tall), fmin(7, w / 2));
        gtk_snapshot_push_rounded_clip(s, &r);
        gtk_snapshot_append_color(s, black ? &(GdkRGBA){0, 0, 0, 1} : &(GdkRGBA){0.5, 0.5, 0.5, 0.28}, &r.bounds);
        GPtrArray *c = clips ? g_hash_table_lookup(clips, text_in(d, "name")) : NULL;
        // While one trims, there may be room for more of them, or fewer.
        int n = c && c->len ? MAX(1, (int)number_in(d, "cells")) : 0;
        for (int k = 0; k < n; k++) {
            GdkTexture *p = c->pdata[MIN(c->len - 1, k * c->len / n)];
            double from = floor(w * k / n), to = floor(w * (k + 1) / n);
            if (p && to > from) drop_picture(s, p, a + from, 3, to - from, tall, 0);
        }
        // What it fades in over shows less and less.
        double f = number_in(d, "fade");
        if (f > 0) {
            double end = place_of(t + f);
            GskPathBuilder *b = gsk_path_builder_new(), *l = gsk_path_builder_new();
            gsk_path_builder_move_to(b, a - 1, 3), gsk_path_builder_line_to(b, end, 3), gsk_path_builder_line_to(b, a - 1, 3 + tall), gsk_path_builder_close(b);
            gsk_path_builder_move_to(l, a - 1, 3 + tall), gsk_path_builder_line_to(l, end, 3);
            GskPath *p = gsk_path_builder_free_to_path(b), *q = gsk_path_builder_free_to_path(l);
            gtk_snapshot_append_fill(s, p, GSK_FILL_RULE_WINDING, &(GdkRGBA){0, 0, 0, 0.6});
            line_along(s, q, 1.5, &(GdkRGBA){1, 1, 1, 0.9}, 0);
            gsk_path_unref(p), gsk_path_unref(q);
        }
        gtk_snapshot_pop(s);
    }
}
// Where a shot is taken by its upper corner to have it fade in: the picked one, and those that do.
static bool fades(int i) { return !curve_now() && (i == (int)number_in(shots, "picked") || number_in(nth(in(shots, "shots"), i), "fade") > 0); }
static graphene_point_t corner(int i) {
    J *d = nth(in(shots, "shots"), i);
    double t = number_in(d, "at"), a = place_of(t);
    return GRAPHENE_POINT_INIT(fmin(fmax(place_of(t + number_in(d, "fade")), a + FADE_DOT), place_of(t + number_in(d, "long")) - 1), FADE_DOT + 3);
}
static int corner_at(double x, double y) {
    int found = -1;
    double near = 9;
    for (int i = 0; i < many(in(shots, "shots")); i++) if (fades(i)) {
        graphene_point_t p = corner(i);
        if (hypot(p.x - x, p.y - y) < near) near = hypot(p.x - x, p.y - y), found = i;
    }
    return found;
}
static void strip_snapshot(GtkWidget *me, GtkSnapshot *s) {
    double w = gtk_widget_get_width(me), all = gtk_widget_get_height(me), h = film_tall(), inner = w - 2 * EDGE;
    J *v = curve_now();
    GskRoundedRect r;
    if (film_open() && !v) draw_shots(s, h - 6);
    else {
        gsk_rounded_rect_init_from_rect(&r, &GRAPHENE_RECT_INIT(EDGE, 3, inner, h - 6), 9);
        gtk_snapshot_push_rounded_clip(s, &r);
        gtk_snapshot_append_color(s, &(GdkRGBA){0.5, 0.5, 0.5, 0.28}, &r.bounds);
        for (guint i = 0; i < stills->len; i++) if (stills->pdata[i]) {
            double a = floor(inner * i / stills->len), b = floor(inner * (i + 1) / stills->len);
            drop_picture(s, stills->pdata[i], EDGE + a, 3, b - a, h - 6, 0);
        }
        if (v) gtk_snapshot_append_color(s, &(GdkRGBA){0, 0, 0, 0.55}, &r.bounds);
        gtk_snapshot_pop(s);
    }
    if (v) {
        graphene_rect_t b = box();
        double x = b.origin.x, y = b.origin.y + b.size.height, a = b.size.width, t = b.size.height, k[4];
        for (int i = 0; i < 4; i++) k[i] = number(nth(v, i));
        graphene_point_t p = handle(0, v), q = handle(1, v);
        GskPathBuilder *arms = gsk_path_builder_new(), *line = gsk_path_builder_new();
        gsk_path_builder_move_to(arms, x, y), gsk_path_builder_line_to(arms, p.x, p.y);
        gsk_path_builder_move_to(arms, x + a, y - t), gsk_path_builder_line_to(arms, q.x, q.y);
        gsk_path_builder_move_to(line, x, y), gsk_path_builder_cubic_to(line, x + k[0] * a, y - k[1] * t, x + k[2] * a, y - k[3] * t, x + a, y - t);
        GskPath *m = gsk_path_builder_free_to_path(arms), *n = gsk_path_builder_free_to_path(line);
        GdkRGBA soft = YELLOW;
        soft.alpha = 0.75;
        line_along(s, m, 1.5, &soft, 0), line_along(s, n, 2.5, &WHITE, 0);
        gsk_path_unref(m), gsk_path_unref(n);
        dot_at(s, p.x, p.y, 6, &YELLOW, NULL, 0, 0.6), dot_at(s, q.x, q.y, 6, &YELLOW, NULL, 0, 0.6);
    }
    if (lanes) draw_lane(s, inner, h);
    for (int i = 0; i < many(in(shots, "shots")); i++) if (fades(i)) dot_at(s, corner(i).x, corner(i).y, 4.5, &WHITE, NULL, 0, 0.6);
    double x = place_of(time_now);
    gsk_rounded_rect_init_from_rect(&r, &GRAPHENE_RECT_INIT(x - 2, 0, 4, all), 2);
    gtk_snapshot_append_outset_shadow(s, &r, &(GdkRGBA){0, 0, 0, 0.6}, 0, 0, 0, 3);
    gtk_snapshot_push_rounded_clip(s, &r);
    gtk_snapshot_append_color(s, &WHITE, &r.bounds);
    gtk_snapshot_pop(s);
    J *marks = in(course, "marks");
    for (int i = 0; i < many(marks); i++) {
        bool this = i == (int)number_in(course, "picked");
        dot_at(s, place_of(number(nth(marks, i))), row_at(), this ? 7 : 4.5, this ? &YELLOW : &WHITE, this ? &WHITE : NULL, 2, 0.6);
    }
    J *starts = in(lanes, "starts");
    for (int i = 0; i < many(starts); i++) dot_at(s, place_of(number(nth(starts, i))), all - (LANE - 4) / 2, 4, &YELLOW, &WHITE, 1.5, 0.6);
}
static void strip_class_init(StripClass *k) {
    GTK_WIDGET_CLASS(k)->measure = strip_measure, GTK_WIDGET_CLASS(k)->snapshot = strip_snapshot;
    gtk_widget_class_set_accessible_role(GTK_WIDGET_CLASS(k), GTK_ACCESSIBLE_ROLE_SLIDER);
}
static void strip_again(void) { gtk_widget_queue_draw(strip), gtk_widget_queue_draw(shots_view), gtk_widget_queue_draw(titles_view); }

// Steps of a round number of moments, each at least a few points wide.
static double even(double t) {
    double least = 4 * full() / fmax(gtk_widget_get_width(strip), 1), step = 0.01;
    for (int i = 0; step < least && i < 18; i++) step *= i % 3 == 1 ? 2.5 : 2;
    return round(t / step) * step;
}
static void scrub(double x) {
    time_now = time_at(x);
    strip_again();
    happened(SEEK, time_now, 0, 0, 0);
}
static void begins(GtkGestureDrag *g, double x, double y, gpointer _) {
    to_picture();
    J *v = curve_now(), *marks = in(course, "marks");
    held = MOMENT, moved = false, from_x = x, from_y = y;
    pointer_down(true);
    if (lanes && y > film_tall() + 1) {
        held = HEARD;
        long_ = fmax(duration_now, 1e-6);
        happened_to(SOUND, GRASP_SOUND, time_at(x), 0, 0, 0);
        return;
    }
    if (v) {
        double best = 13;
        for (int i = 0; i < 2; i++) {
            graphene_point_t h = handle(i, v);
            if (hypot(h.x - x, h.y - y) < best) best = hypot(h.x - x, h.y - y), held = FIRST + i;
        }
        for (int i = 0; i < 4; i++) c[i] = number(nth(v, i));
    }
    double near = 9;
    if (held == MOMENT && y > row_at() - 12) for (int i = 0; i < many(marks); i++) {
        double d = fabs(place_of(number(nth(marks, i))) - x);
        if (d < near) near = d, held = MARK, at = i;
    }
    int f = held == MOMENT ? corner_at(x, y) : -1;
    if (f >= 0) held = FADE, at = f, was_fade = number_in(nth(in(shots, "shots"), f), "fade");
    long_ = fmax(duration_now, 1e-6);
    if (held == MARK) happened_to(KEY, PICK_KEY, at, 0, 0, 1);
    else if (held == MOMENT) scrub(x);
}
static double fade_at(double dx) { return fmax(even(was_fade + dx / (gtk_widget_get_width(strip) - 2 * EDGE) * long_), 0); }
static void over_strip(GtkEventControllerMotion *_, double x, double y, gpointer __) { gtk_widget_set_cursor_from_name(strip, held == FADE || (!held && corner_at(x, y) >= 0) ? "ew-resize" : NULL); }
static gboolean strip_tip(GtkWidget *_, int x, int y, gboolean keys, GtkTooltip *t, gpointer __) {
    if (keys || held || corner_at(x, y) < 0) return FALSE;
    gtk_tooltip_set_text(t, "Drag to have this shot fade in");
    return TRUE;
}
static void goes(GtkGestureDrag *g, double dx, double dy, gpointer _) {
    double x = from_x + dx, y = from_y + dy;
    // A tap that shakes a little moves nothing.
    if (!moved && hypot(dx, dy) < (held == HEARD ? 3 : 1)) return;
    moved = true;
    if (held == HEARD) happened_to(SOUND, PULL_SOUND, time_at(x), 0, 0, 0);
    else if (held == MOMENT) scrub(x);
    else if (held == MARK) happened_to(KEY, KEY_TIME, at, even(time_at(x)), 0, 0);
    else if (held == FADE) held_scale = long_, happened_to(SHOT, FADE_SHOT, at, fade_at(dx), 0, 0);
    else if (held >= FIRST && curve_now()) {
        graphene_rect_t r = box();
        int i = held == FIRST ? 0 : 2;
        c[i] = CLAMP((x - r.origin.x) / fmax(r.size.width, 1), 0, 1);
        c[i + 1] = CLAMP((r.origin.y + r.size.height - y) / fmax(r.size.height, 1), -0.5, 1.6);
        happened_to(KEY, KEY_CURVE, c[0], c[1], c[2], c[3]);
    }
}
static void ends(GtkGestureDrag *g, double dx, double dy, gpointer _) {
    if (held == HEARD) happened_to(SOUND, DROP_SOUND, time_at(from_x + dx), 0, 0, moved);
    if (moved && held == MARK) happened_to(KEY, KEY_TIME, at, even(time_at(from_x + dx)), 0, 1);
    if (held == FADE) held_scale = held_shift = 0, happened_to(SHOT, FADE_SHOT, at, moved ? fade_at(dx) : was_fade, 0, 1);
    else if (moved && held >= FIRST) happened_to(KEY, CURVE_DONE, 0, 0, 0, 1);
    held = NOBODY;
    pointer_down(false);
    strip_again();
}

GtkWidget *build_strip(void) {
    stills = g_ptr_array_new();
    strip = g_object_new(strip_get_type(), NULL);
    gtk_widget_set_hexpand(strip, TRUE);
    GtkGesture *g = gtk_gesture_drag_new();
    ON(g, "drag-begin", begins, NULL), ON(g, "drag-update", goes, NULL), ON(g, "drag-end", ends, NULL);
    gtk_widget_add_controller(strip, GTK_EVENT_CONTROLLER(g));
    GtkEventController *m = gtk_event_controller_motion_new();
    ON(m, "motion", over_strip, NULL);
    gtk_widget_add_controller(strip, m);
    gtk_widget_set_has_tooltip(strip, TRUE);
    ON(strip, "query-tooltip", strip_tip, NULL);
    gtk_accessible_update_property(GTK_ACCESSIBLE(strip), GTK_ACCESSIBLE_PROPERTY_LABEL, "Moment", -1);
    return strip;
}

void strip_shows(double t, double duration) {
    if (duration == duration_now && (held == MOMENT || t == time_now)) return;
    duration_now = duration;
    if (held != MOMENT) time_now = t;
    gtk_accessible_update_property(GTK_ACCESSIBLE(strip), GTK_ACCESSIBLE_PROPERTY_VALUE_NOW, time_now, GTK_ACCESSIBLE_PROPERTY_VALUE_MAX, duration, -1);
    strip_again();
}

static void forget_stills(void) {
    for (guint i = 0; i < stills->len; i++) if (stills->pdata[i]) g_object_unref(stills->pdata[i]);
    g_ptr_array_set_size(stills, 0);
}
static void forget_clip(gpointer a) { g_ptr_array_unref(a); }
static void forget_frame(gpointer t) { if (t) g_object_unref(t); }
GdkTexture *shot_photo(const char *name) {
    GPtrArray *a = clips ? g_hash_table_lookup(clips, name) : NULL;
    return a && a->len ? a->pdata[a->len / 2] : NULL;
}
// Which shot small frame `n->a` belongs to follows from how many each of them has.
static void keep_clip(Note *n) {
    J *list = in(shots, "shots");
    guint all = 0, first = 0;
    for (int i = 0; i < many(list); i++) all += (guint)number_in(nth(list, i), "cells");
    if (!n->photo || all != n->b) return;
    if (!clips) clips = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, forget_clip);
    for (int i = 0; i < many(list); i++) {
        guint k = (guint)number_in(nth(list, i), "cells");
        const char *name = text_in(nth(list, i), "name");
        if (n->a < first + k) {
            GPtrArray *a = g_hash_table_lookup(clips, name);
            if (!a || a->len != k) {
                GPtrArray *new = g_ptr_array_new_with_free_func(forget_frame);
                for (guint j = 0; j < k; j++) {
                    GdkTexture *t = a && a->len ? a->pdata[j * a->len / k] : NULL;
                    g_ptr_array_add(new, t ? g_object_ref(t) : NULL);
                }
                g_hash_table_insert(clips, g_strdup(name), a = new);
            }
            forget_frame(a->pdata[n->a - first]);
            a->pdata[n->a - first] = n->photo, n->photo = NULL;
            if (n->a - first == k / 2) renew_things();
            return strip_again();
        }
        first += k;
    }
}
static void read_still(Note *n) {
    if (!n->b) {
        forget_stills();
        if (clips) g_hash_table_remove_all(clips);
    }
    if (film_open()) return keep_clip(n);
    if (n->photo && n->a < n->b) {
        if (stills->len != n->b) forget_stills(), g_ptr_array_set_size(stills, n->b);
        if (stills->pdata[n->a]) g_object_unref(stills->pdata[n->a]);
        stills->pdata[n->a] = n->photo, n->photo = NULL;
    }
    strip_again();
}
void kiln_window_still(uint32_t which, uint32_t count, const uint8_t *rgba, size_t n, uint32_t w, uint32_t h) {
    Note *q = note_of(NULL, 0);
    if (q) q->a = which, q->b = count, q->photo = photo_of(rgba, n, w, h);
    later(read_still, q);
}

// ---- What goes with the keys.

static void track(GtkDropDown *d, GParamSpec *_, gpointer __) { if (!quiet) happened_to(KEY, OTHER_TRACK, gtk_drop_down_get_selected(d), 0, 0, 1); }
static void add(void) { happened_to(KEY, ADD_KEY, 0, 0, 0, 1); }
static void forget(void) { happened(DELETE, 0, 0, 0, 0); }
static void pace_is(int i) { happened_to(KEY, KEY_PACE, i, 0, 0, 1); }
static void typed(GtkWidget *f, gpointer curve) {
    char *t = g_strdup(gtk_editable_get_text(GTK_EDITABLE(f)));
    double v[5];
    int n = 0;
    // A curve has commas between its numbers. In a single number one is a point.
    if (!curve) g_strdelimit(t, ",", '.');
    for (char *s = t; *s && n < 5;) {
        char *end;
        double one = isdigit(*s) || *s == '-' || *s == '.' ? g_ascii_strtod(s, &end) : (end = s, 0);
        if (end == s) s++;
        else v[n++] = one, s = end;
    }
    g_free(t);
    if (n != (curve ? 4 : 1)) {
        gtk_editable_set_text(GTK_EDITABLE(f), field_was(f));
        gtk_widget_error_bell(f);
    } else if (curve) {
        happened_to(KEY, KEY_CURVE, v[0], v[1], v[2], v[3]);
        happened_to(KEY, CURVE_DONE, 0, 0, 0, 1);
    } else happened_to(KEY, TYPED_TIME, 0, v[0], 0, 1);
}

typedef struct { float c[4]; bool any; } Small;
static void small_curve(GtkDrawingArea *a, cairo_t *t, int w, int h, gpointer p) {
    Small *k = p;
    GdkRGBA ink;
    gtk_widget_get_color(GTK_WIDGET(a), &ink);
    gdk_cairo_set_source_rgba(t, &ink);
    cairo_move_to(t, 2, 14);
    if (k->any) cairo_curve_to(t, 2 + 13 * k->c[0], 14 - 10 * k->c[1], 2 + 13 * k->c[2], 14 - 10 * k->c[3], 15, 4);
    else cairo_line_to(t, 15, 14), cairo_line_to(t, 15, 4);
    cairo_set_line_width(t, 1.8);
    cairo_set_line_cap(t, CAIRO_LINE_CAP_ROUND), cairo_set_line_join(t, CAIRO_LINE_JOIN_ROUND);
    cairo_stroke(t);
}

static GtkWidget *number_field(int points, const char *name, void (*f_)(GtkWidget *, gpointer), gpointer curve) {
    GtkWidget *f = field(name, f_, curve);
    gtk_widget_add_css_class(f, "number");
    gtk_editable_set_alignment(GTK_EDITABLE(f), 1);
    // It would like to be much wider by itself.
    gtk_editable_set_width_chars(GTK_EDITABLE(f), 1), gtk_editable_set_max_width_chars(GTK_EDITABLE(f), 1);
    gtk_widget_set_size_request(f, points, -1);
    gtk_widget_set_valign(f, GTK_ALIGN_CENTER);
    gtk_widget_set_tooltip_text(f, name);
    return f;
}

static GtkWidget *shutter;
GtkWidget *build_keys(void) {
    what = choice(NULL, G_CALLBACK(track), NULL);
    says(what, "What changes over time");
    pace = row(0, NULL);
    when = number_field(66, "When", typed, NULL);
    numbers = number_field(186, "Curve", typed, "curve");
    trash = tool("delete", "Delete Key", G_CALLBACK(forget), NULL);
    keys_row = row(8, what, tool("add", "Add Key", G_CALLBACK(add), NULL), pace, numbers, when, trash, NULL);
    gtk_widget_set_halign(keys_row, GTK_ALIGN_CENTER);
    gtk_widget_add_css_class(keys_row, "strip-row");
    gtk_widget_set_margin_top(keys_row, 8);
    shutter = gtk_revealer_new();
    gtk_revealer_set_child(GTK_REVEALER(shutter), keys_row);
    gtk_revealer_set_transition_duration(GTK_REVEALER(shutter), 180);
    gtk_revealer_set_transition_type(GTK_REVEALER(shutter), GTK_REVEALER_TRANSITION_TYPE_SLIDE_UP);
    return shutter;
}

void fit_keys(void) {
    int space = gtk_widget_get_width(over) - talk_room() - details_left() - details_right() - 32 - 36;
    bool picked = key_picked(), blends = picked && yes_in(course, "blends"), digits = blends && yes_in(course, "digits") && space > 755;
    gtk_widget_set_visible(pace, blends && space >= 460);
    gtk_widget_set_visible(numbers, digits);
    gtk_widget_set_visible(when, picked && space >= 560), gtk_widget_set_visible(trash, picked && space >= 560);
    int now = digits || (film_open() && space > 755) ? 618 : 460;
    if (now != wide) wide = now, gtk_widget_queue_resize(strip);
}

static void grown(double v, gpointer _) { tall = round(v), gtk_widget_queue_resize(strip); }
static void settled(gpointer _) { make_way(); }
// As tall as what is in it, and gently.
static bool fit_strip(void) {
    static int last = LOW;
    int to = (curve_now() ? TALL : LOW) + lane();
    if (to == last) return false;
    AdwAnimation *a = adw_timed_animation_new(strip, tall, last = to, 180, adw_callback_animation_target_new(grown, NULL, NULL));
    adw_animation_play(a);
    g_object_unref(a);
    return true;
}

static void read_course(Note *n) {
    J *d = n->d, *old = course;
    course = d, n->d = NULL;
    if (d) {
        bool picked = key_picked();
        J *names = in(d, "names"), *all = in(d, "paces"), *v = in(d, "curve");
        quiet = true;
        set_choices(what, names);
        gtk_drop_down_set_selected(GTK_DROP_DOWN(what), number_in(d, "which"));
        quiet = false;
        if (!gtk_widget_get_first_child(pace) || !same_json(all, in(old, "paces"))) {
            empty(pace);
            GtkWidget *l = linked(many(all), pace_is), *b = gtk_widget_get_first_child(l);
            for (int i = 0; i < many(all); i++, b = gtk_widget_get_next_sibling(b)) {
                J *k = in(nth(all, i), "curve");
                Small *s = g_malloc0(sizeof(Small));
                s->any = many(k) == 4;
                for (int j = 0; j < 4; j++) s->c[j] = number(nth(k, j));
                GtkWidget *a = gtk_drawing_area_new();
                gtk_widget_set_size_request(a, 17, 17);
                place(a, GTK_ALIGN_CENTER, GTK_ALIGN_CENTER);
                gtk_drawing_area_set_draw_func(GTK_DRAWING_AREA(a), small_curve, s, g_free);
                gtk_button_set_child(GTK_BUTTON(b), a);
                gtk_widget_add_css_class(b, "curve");
                says(b, text_in(nth(all, i), "name"));
            }
            gtk_box_append(GTK_BOX(pace), l);
            // GTK would go on thinking that it is empty, because it isn't shown yet.
            gtk_widget_queue_resize(pace);
        }
        light_one(gtk_widget_get_first_child(pace), picked && in(d, "pace") ? (int)number_in(d, "pace") : -1);
        set_field(when, text_in(d, "time"));
        char *s = many(v) == 4 ? g_strdup_printf("%.3g, %.3g, %.3g, %.3g", number(nth(v, 0)), number(nth(v, 1)), number(nth(v, 2)), number(nth(v, 3))) : g_strdup("");
        set_field(numbers, s);
        g_free(s);
    }
    free_json(old);
    fit_keys();
    bool other = gtk_revealer_get_reveal_child(GTK_REVEALER(shutter)) != !!d;
    gtk_revealer_set_reveal_child(GTK_REVEALER(shutter), !!d);
    if (fit_strip() || other) after(230, settled, NULL);
    make_way();
    strip_again();
}
void kiln_window_course(const uint8_t *json, size_t n) { later(read_course, note_with(json, n)); }

// ---- The shots of a film.

// A name for each, as wide as it is long. One can be taken elsewhere, and its edges make it longer or shorter.
typedef struct { GtkWidget parent; } Shots;
typedef struct { GtkWidgetClass parent; } ShotsClass;
static GType shots_get_type(void);
G_DEFINE_TYPE(Shots, shots, GTK_TYPE_WIDGET)
static void shots_init(Shots *_) {}
enum { NOTHING, ALL_OF_IT, START, END };
enum { NAMES = 23 };
// The one in hand, before which it would go, and what the hand has of it. Then how far an edge went, in seconds, and how
// long the film was.
static int which_shot, goes_to, part_of;
static bool shot_moved;
static double trimmed, whole, shot_x, shot_now;

static int shots_many(void) { return many(in(shots, "shots")); }
static double shots_long(void) { J *d = nth(in(shots, "shots"), shots_many() - 1); return number_in(d, "at") + number_in(d, "long"); }
static graphene_rect_t shot_spot(int i) {
    J *d = nth(in(shots, "shots"), i);
    double t = number_in(d, "at"), a = place_of(t) + 1;
    return GRAPHENE_RECT_INIT(a, 1, fmax(place_of(t + number_in(d, "long")) - 1 - a, 1), NAMES - 2);
}
static void draw_shot(GtkSnapshot *s, int i, graphene_rect_t b) {
    GskRoundedRect r;
    gsk_rounded_rect_init_from_rect(&r, &b, fmin(6, b.size.width / 2));
    gtk_snapshot_push_rounded_clip(s, &r);
    gtk_snapshot_append_color(s, &(GdkRGBA){0.14, 0.14, 0.14, part_of == ALL_OF_IT && shot_moved && i == which_shot ? 1 : 0.62}, &b);
    gtk_snapshot_pop(s);
    if (b.size.width > 34) {
        PangoLayout *l = gtk_widget_create_pango_layout(shots_view, text_in(nth(in(shots, "shots"), i), "name"));
        PangoAttrList *how = pango_attr_list_new();
        pango_attr_list_insert(how, pango_attr_scale_new(0.82)), pango_attr_list_insert(how, pango_attr_weight_new(PANGO_WEIGHT_MEDIUM));
        pango_layout_set_attributes(l, how);
        pango_layout_set_width(l, (b.size.width - 16) * PANGO_SCALE), pango_layout_set_ellipsize(l, PANGO_ELLIPSIZE_END);
        int w, h;
        pango_layout_get_pixel_size(l, &w, &h);
        gtk_snapshot_save(s);
        gtk_snapshot_translate(s, &GRAPHENE_POINT_INIT(b.origin.x + 9, b.origin.y + (b.size.height - h) / 2));
        gtk_snapshot_append_layout(s, l, &WHITE);
        gtk_snapshot_restore(s);
        pango_attr_list_unref(how), g_object_unref(l);
    }
    if (i == (int)number_in(shots, "picked")) gtk_snapshot_append_border(s, &r, (float[]){2, 2, 2, 2}, (GdkRGBA[]){YELLOW, YELLOW, YELLOW, YELLOW});
}
static void shots_snapshot(GtkWidget *_, GtkSnapshot *s) {
    int n = shots_many();
    bool going = part_of == ALL_OF_IT && shot_moved && which_shot < n;
    for (int i = 0; i < n; i++) if (!going || i != which_shot) draw_shot(s, i, shot_spot(i));
    if (!going) return;
    if (goes_to != which_shot && goes_to != which_shot + 1) {
        graphene_rect_t b = shot_spot(goes_to < n ? goes_to : n - 1);
        gtk_snapshot_append_color(s, &WHITE, &GRAPHENE_RECT_INIT((goes_to < n ? b.origin.x - 1 : b.origin.x + b.size.width + 1) - 1.5, 0, 3, NAMES));
    }
    graphene_rect_t b = shot_spot(which_shot);
    b.origin.x += shot_now - shot_x;
    draw_shot(s, which_shot, b);
}
static void shots_measure(GtkWidget *_, GtkOrientation way, int other, int *least, int *best, int *__, int *___) { *least = *best = way == GTK_ORIENTATION_VERTICAL ? NAMES : 80; }
static void shots_class_init(ShotsClass *k) { GTK_WIDGET_CLASS(k)->measure = shots_measure, GTK_WIDGET_CLASS(k)->snapshot = shots_snapshot; }

// What is under the pointer: the part in `what`, and whose it is.
static int find_shot(double x, int *part) {
    for (int i = 0; i < shots_many(); i++) {
        graphene_rect_t r = shot_spot(i);
        double a = r.origin.x, b = a + r.size.width, edge = fmin(7, r.size.width / 4);
        if (x < a - 1 || x > b + 1) continue;
        *part = x > b - edge ? END : x < a + edge ? START : ALL_OF_IT;
        return i;
    }
    *part = NOTHING;
    return 0;
}
static void over_shot(GtkEventControllerMotion *_, double x, double y, gpointer __) {
    int part = part_of;
    if (!part) find_shot(x, &part);
    gtk_widget_set_cursor_from_name(shots_view, part > ALL_OF_IT ? "ew-resize" : NULL);
}
static void takes_shot(GtkGestureDrag *g, double x, double y, gpointer _) {
    to_picture();
    which_shot = goes_to = find_shot(x, &part_of);
    shot_x = shot_now = x, trimmed = 0, shot_moved = false;
    whole = fmax(shots_long(), 1e-6);
    if (!part_of) return;
    pointer_down(true);
    happened_to(SHOT, PICK_SHOT, which_shot, 0, 0, 1);
}
static void moves_shot(GtkGestureDrag *g, double dx, double dy, gpointer _) {
    if (!part_of || (!shot_moved && fabs(dx) < 3)) return;
    shot_moved = true;
    shot_now = shot_x + dx;
    if (part_of == ALL_OF_IT) {
        goes_to = 0;
        for (int i = 0; i < shots_many(); i++) {
            graphene_rect_t r = shot_spot(i);
            if (r.origin.x + r.size.width / 2 < shot_now) goes_to = i + 1;
        }
        return gtk_widget_queue_draw(shots_view);
    }
    // What is under the hand stays there, though the film gets longer or shorter.
    held_scale = whole;
    trimmed = even(dx / (gtk_widget_get_width(strip) - 2 * EDGE) * whole);
    happened_to(SHOT, TRIM_SHOT, which_shot, trimmed, part_of == END, 0);
}
static void leaves_shot(GtkGestureDrag *g, double dx, double dy, gpointer _) {
    if (!part_of) return;
    if (shot_moved && part_of == ALL_OF_IT) happened_to(SHOT, PLACE_SHOT, which_shot, goes_to, 0, 1);
    if (shot_moved && part_of > ALL_OF_IT) happened_to(SHOT, TRIM_SHOT, which_shot, trimmed, part_of == END, 1);
    part_of = NOTHING;
    held_scale = held_shift = 0;
    pointer_down(false);
    strip_again();
}
static void opens_shot(GtkGestureClick *g, int n, double x, double y, gpointer _) {
    int part, i = find_shot(x, &part);
    if (n == 2 && part && !shot_moved) happened_to(SHOT, OPEN_SHOT, i, 0, 0, 1);
}
GtkWidget *build_shots(void) {
    shots_view = g_object_new(shots_get_type(), NULL);
    gtk_widget_set_visible(shots_view, FALSE);
    GtkGesture *d = gtk_gesture_drag_new(), *c = gtk_gesture_click_new();
    ON(d, "drag-begin", takes_shot, NULL), ON(d, "drag-update", moves_shot, NULL), ON(d, "drag-end", leaves_shot, NULL);
    ON(c, "released", opens_shot, NULL);
    gtk_widget_add_controller(shots_view, GTK_EVENT_CONTROLLER(d)), gtk_widget_add_controller(shots_view, GTK_EVENT_CONTROLLER(c));
    gtk_gesture_group(d, c);
    GtkEventController *m = gtk_event_controller_motion_new();
    ON(m, "motion", over_shot, NULL);
    gtk_widget_add_controller(shots_view, m);
    gtk_accessible_update_property(GTK_ACCESSIBLE(shots_view), GTK_ACCESSIBLE_PROPERTY_LABEL, "Shots", -1);
    return shots_view;
}

static GtkWidget *shot_shutter, *shot_length, *shot_fade, *shot_end, *shot_sound, *shot_open;
static void split_shot(void) { happened_to(SHOT, SPLIT_SHOT, 0, 0, 0, 1); }
static void open_shot(void) { happened_to(SHOT, OPEN_SHOT, number_in(shots, "picked"), 0, 0, 1); }
static void mute_shot(void) { happened_to(SHOT, SHOT_SOUND, 0, 0, 0, 1); }
static void end_shot(void) { happened_to(SHOT, FADE_OUT, 0, 0, 0, 1); }
void fade_in(void) {
    int i = shot_picked() ? (int)number_in(shots, "picked") : -1;
    if (i < 0) for (int k = 0; k < shots_many(); k++) if (number_in(nth(in(shots, "shots"), k), "at") <= time_now + 1e-6) i = k;
    if (i >= 0) happened_to(SHOT, FADE_SHOT, i, number_in(nth(in(shots, "shots"), i), "fade") > 0 ? 0 : 1, 0, 1);
}
static void more_shot(void) { if (!details_open()) toggle_details(); }
static void long_typed(GtkWidget *f, gpointer _) {
    char *t = g_strdelimit(g_strdup(gtk_editable_get_text(GTK_EDITABLE(f))), ",", '.');
    double v = g_ascii_strtod(t, NULL);
    g_free(t);
    if (f == shot_fade) return happened_to(SHOT, FADE_SHOT, -1, v, 0, 1);
    if (v > 0) return happened_to(SHOT, SHOT_LENGTH, 0, v, 0, 1);
    gtk_editable_set_text(GTK_EDITABLE(f), field_was(f));
    gtk_widget_error_bell(f);
}
static GtkWidget *about_it(GtkWidget *b, const char *s) { gtk_widget_set_tooltip_text(b, s); return b; }
GtkWidget *build_shot(void) {
    shot_length = number_field(58, "Length", long_typed, NULL);
    shot_fade = number_field(58, "Fade in", long_typed, NULL);
    gtk_widget_set_tooltip_text(shot_fade, "How long it takes to appear over the shot before it (Ctrl+T)");
    shot_end = about_it(worded("Fade Out", G_CALLBACK(end_shot), NULL), "Have the film go black at its end");
    gtk_widget_set_tooltip_text(shot_length, "How long this shot is");
    shot_sound = tool("sound", "Mute Shot", G_CALLBACK(mute_shot), NULL);
    shot_open = about_it(worded("Open Scene", G_CALLBACK(open_shot), NULL), "Change what is in this shot (double-click it)");
    GtkWidget *r = row(8, words("Length", NULL), shot_length, words("Fade in", NULL), shot_fade, shot_end, about_it(worded("Split", G_CALLBACK(split_shot), NULL), "Make two shots of it, at the moment that shows (Ctrl+B)"), shot_open,
        about_it(worded("Details", G_CALLBACK(more_shot), NULL), "Everything about this shot"), shot_sound, tool("delete", "Delete Shot", G_CALLBACK(forget), NULL), NULL);
    gtk_widget_set_halign(r, GTK_ALIGN_CENTER);
    gtk_widget_add_css_class(r, "strip-row");
    gtk_widget_set_margin_top(r, 8);
    shot_shutter = gtk_revealer_new();
    gtk_revealer_set_child(GTK_REVEALER(shot_shutter), r);
    gtk_revealer_set_transition_duration(GTK_REVEALER(shot_shutter), 180);
    gtk_revealer_set_transition_type(GTK_REVEALER(shot_shutter), GTK_REVEALER_TRANSITION_TYPE_SLIDE_UP);
    return shot_shutter;
}

// ---- The titles over them.

// Each is as wide as it is there for, and shows its words. One can be taken elsewhere, also by its edges.
typedef struct { GtkWidget parent; } Titles;
typedef struct { GtkWidgetClass parent; } TitlesClass;
static GType titles_get_type(void);
G_DEFINE_TYPE(Titles, titles, GTK_TYPE_WIDGET)
static void titles_init(Titles *_) {}
enum { TITLE_HIGH = 21 };
// The one in hand, what the hand has of it, how far that went, in seconds, and when the title began and ended before.
static int which_title, title_part;
static bool title_moved;
static double title_by, title_from, title_end;
static GtkWidget *title_shutter, *title_words, *title_about, *size_name, *title_size, *title_place;

int titles_tall(void) {
    int n = 0;
    J *all = in(shots, "titles");
    for (int i = 0; i < many(all); i++) n = MAX(n, (int)number_in(nth(all, i), "row") + 1);
    return n * (TITLE_HIGH + 2);
}
static graphene_rect_t title_spot(int i) {
    J *d = nth(in(shots, "titles"), i);
    double t = number_in(d, "at"), a = place_of(t) + 1;
    return GRAPHENE_RECT_INIT(a, titles_tall() - (number_in(d, "row") + 1) * (TITLE_HIGH + 2) + 1, fmax(place_of(t + number_in(d, "long")) - 1 - a, 3), TITLE_HIGH);
}
static void titles_snapshot(GtkWidget *_, GtkSnapshot *s) {
    J *all = in(shots, "titles");
    for (int i = 0; i < many(all); i++) {
        graphene_rect_t b = title_spot(i);
        GskRoundedRect r;
        gsk_rounded_rect_init_from_rect(&r, &b, fmin(6, b.size.width / 2));
        gtk_snapshot_push_rounded_clip(s, &r);
        gtk_snapshot_append_color(s, &(GdkRGBA){0.94, 0.94, 0.94, 0.95}, &b);
        gtk_snapshot_pop(s);
        GdkRGBA edge = {0, 0, 0, 0.16};
        gtk_snapshot_append_border(s, &r, (float[]){0.5, 0.5, 0.5, 0.5}, (GdkRGBA[]){edge, edge, edge, edge});
        if (b.size.width > 26) {
            PangoLayout *l = gtk_widget_create_pango_layout(titles_view, text_in(nth(all, i), "words"));
            PangoAttrList *how = pango_attr_list_new();
            pango_attr_list_insert(how, pango_attr_scale_new(0.82)), pango_attr_list_insert(how, pango_attr_weight_new(PANGO_WEIGHT_SEMIBOLD));
            pango_layout_set_attributes(l, how);
            pango_layout_set_width(l, (b.size.width - 14) * PANGO_SCALE), pango_layout_set_ellipsize(l, PANGO_ELLIPSIZE_END);
            int w, h;
            pango_layout_get_pixel_size(l, &w, &h);
            gtk_snapshot_save(s);
            gtk_snapshot_translate(s, &GRAPHENE_POINT_INIT(b.origin.x + 8, b.origin.y + (b.size.height - h) / 2));
            gtk_snapshot_append_layout(s, l, &(GdkRGBA){0.1, 0.1, 0.1, 1});
            gtk_snapshot_restore(s);
            pango_attr_list_unref(how), g_object_unref(l);
        }
        if (title_picked() && i == (int)number_in(in(shots, "title"), "which")) gtk_snapshot_append_border(s, &r, (float[]){2.5, 2.5, 2.5, 2.5}, (GdkRGBA[]){YELLOW, YELLOW, YELLOW, YELLOW});
    }
}
static void titles_measure(GtkWidget *_, GtkOrientation way, int other, int *least, int *best, int *__, int *___) { *least = *best = way == GTK_ORIENTATION_VERTICAL ? titles_tall() : 80; }
static void titles_class_init(TitlesClass *k) { GTK_WIDGET_CLASS(k)->measure = titles_measure, GTK_WIDGET_CLASS(k)->snapshot = titles_snapshot; }

static int find_title(double x, double y, int *part) {
    for (int i = many(in(shots, "titles")) - 1; i >= 0; i--) {
        graphene_rect_t r = title_spot(i);
        double a = r.origin.x, b = a + r.size.width, edge = fmin(7, r.size.width / 4);
        if (x < a - 1 || x > b + 1 || y < r.origin.y - 1 || y > r.origin.y + r.size.height + 1) continue;
        *part = x > b - edge ? END : x < a + edge ? START : ALL_OF_IT;
        return i;
    }
    *part = NOTHING;
    return -1;
}
static void over_title(GtkEventControllerMotion *_, double x, double y, gpointer __) {
    int part = title_part;
    if (!part) find_title(x, y, &part);
    gtk_widget_set_cursor_from_name(titles_view, part > ALL_OF_IT ? "ew-resize" : NULL);
}
static void takes_title(GtkGestureDrag *g, double x, double y, gpointer _) {
    to_picture();
    which_title = find_title(x, y, &title_part);
    title_by = 0, title_moved = false;
    if (!title_part) return;
    J *d = nth(in(shots, "titles"), which_title);
    title_from = number_in(d, "at"), title_end = title_from + number_in(d, "long");
    pointer_down(true);
    happened_to(TITLING, PICK_TITLE, which_title, 0, 0, 1);
}
static void moves_title(GtkGestureDrag *g, double dx, double dy, gpointer _) {
    if (!title_part || (!title_moved && fabs(dx) < 3)) return;
    title_moved = true;
    double inner = gtk_widget_get_width(strip) - 2 * EDGE, d = even(dx / inner * duration_now), best = 6 / inner * duration_now;
    title_by = d;
    // Its edges stop where a shot begins, and at the moment that shows.
    for (int i = -1; i < shots_many(); i++) for (int side = START; side <= END; side++) {
        if (title_part != ALL_OF_IT && title_part != side) continue;
        double off = (i < 0 ? time_now : number_in(nth(in(shots, "shots"), i), "at")) - (side == START ? title_from : title_end) - d;
        if (fabs(off) < best) best = fabs(off), title_by = d + off;
    }
    happened_to(TITLING, MOVE_TITLE, which_title, title_by, title_part - ALL_OF_IT, 0);
}
static void leaves_title(GtkGestureDrag *g, double dx, double dy, gpointer _) {
    if (!title_part) return;
    if (title_moved) happened_to(TITLING, MOVE_TITLE, which_title, title_by, title_part - ALL_OF_IT, 1);
    title_part = NOTHING;
    pointer_down(false);
}
static void write_title(GtkGestureClick *g, int n, double x, double y, gpointer _) {
    int part;
    if (n == 2 && find_title(x, y, &part) >= 0 && !title_moved) gtk_widget_grab_focus(title_words);
}
GtkWidget *build_titles(void) {
    titles_view = g_object_new(titles_get_type(), NULL);
    gtk_widget_set_visible(titles_view, FALSE);
    GtkGesture *d = gtk_gesture_drag_new(), *c = gtk_gesture_click_new();
    ON(d, "drag-begin", takes_title, NULL), ON(d, "drag-update", moves_title, NULL), ON(d, "drag-end", leaves_title, NULL);
    ON(c, "released", write_title, NULL);
    gtk_widget_add_controller(titles_view, GTK_EVENT_CONTROLLER(d)), gtk_widget_add_controller(titles_view, GTK_EVENT_CONTROLLER(c));
    gtk_gesture_group(d, c);
    GtkEventController *m = gtk_event_controller_motion_new();
    ON(m, "motion", over_title, NULL);
    gtk_widget_add_controller(titles_view, m);
    gtk_accessible_update_property(GTK_ACCESSIBLE(titles_view), GTK_ACCESSIBLE_PROPERTY_LABEL, "Titles", -1);
    return titles_view;
}

static const char *const spots[] = {"Top Left", "Top", "Top Right", "Left", "Middle", "Right", "Bottom Left", "Bottom", "Bottom Right"};
static char *words_were;
static void say_title(bool stays) { told((Deed){TITLING, TITLE_WORDS, 0, 0, 0, stays}, gtk_editable_get_text(GTK_EDITABLE(title_words))); }
static void title_typed(GtkEditable *_, gpointer __) { if (!quiet) say_title(false); }
static void title_left(GtkEventControllerFocus *_, gpointer __) { say_title(true); }
static gboolean title_key(GtkEventControllerKey *_, guint key, guint code, GdkModifierType m, gpointer __) {
    if (key == GDK_KEY_Escape) gtk_editable_set_text(GTK_EDITABLE(title_words), words_were ? words_were : "");
    else if (key != GDK_KEY_Return && key != GDK_KEY_KP_Enter) return FALSE;
    to_picture();
    return TRUE;
}
// The slider goes from 0 to 1, and the letters from a fortieth of the picture to two fifths.
static void title_sized(uint32_t _, float v, bool stays) { happened_to(TITLING, TITLE_SIZE, 0.025 * pow(16, v), 0, 0, stays); }
static void title_placed(GtkDropDown *d, GParamSpec *_, gpointer __) {
    guint i = gtk_drop_down_get_selected(d);
    if (quiet || i >= G_N_ELEMENTS(spots)) return;
    char *s = g_ascii_strdown(spots[i], -1);
    said_of(TITLING, TITLE_PLACE, s);
    g_free(s);
}
GtkWidget *build_title(void) {
    title_words = gtk_entry_new();
    gtk_editable_set_width_chars(GTK_EDITABLE(title_words), 22);
    gtk_entry_set_placeholder_text(GTK_ENTRY(title_words), "Words");
    says(title_words, "The words of this title");
    ON(title_words, "changed", title_typed, NULL);
    GtkEventController *f = gtk_event_controller_focus_new(), *k = gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(k, GTK_PHASE_CAPTURE);
    ON(f, "leave", title_left, NULL), ON(k, "key-pressed", title_key, NULL);
    gtk_widget_add_controller(title_words, f), gtk_widget_add_controller(title_words, k);
    title_about = words("", NULL);
    size_name = words("Size", NULL);
    title_size = slider("Size", title_sized, 0);
    gtk_widget_set_size_request(title_size, 100, -1);
    gtk_widget_set_tooltip_text(title_size, "How large the letters are");
    title_place = choice(NULL, G_CALLBACK(title_placed), NULL);
    says(title_place, "Where it is in the picture. Drag it there for any other place");
    GtkWidget *r = row(8, title_words, title_about, size_name, title_size, title_place, about_it(worded("Details", G_CALLBACK(more_shot), NULL), "Everything about this title: font, colour, and how its letters arrive"), tool("delete", "Delete Title", G_CALLBACK(forget), NULL), NULL);
    gtk_widget_set_halign(r, GTK_ALIGN_CENTER);
    gtk_widget_add_css_class(r, "strip-row");
    gtk_widget_set_margin_top(r, 8);
    title_shutter = gtk_revealer_new();
    gtk_revealer_set_child(GTK_REVEALER(title_shutter), r);
    gtk_revealer_set_transition_duration(GTK_REVEALER(title_shutter), 180);
    gtk_revealer_set_transition_type(GTK_REVEALER(title_shutter), GTK_REVEALER_TRANSITION_TYPE_SLIDE_UP);
    return title_shutter;
}
static void to_words(gpointer _) { gtk_widget_grab_focus(title_words); }
// Shows what goes with the title in hand. Gives whether there is one.
static bool show_title(void) {
    static bool fresh;
    J *t = in(shots, "title");
    if (!t) return fresh = false;
    bool scene = yes_in(t, "scene");
    GtkWidget *own[] = {title_words, size_name, title_size, title_place};
    for (size_t i = 0; i < G_N_ELEMENTS(own); i++) gtk_widget_set_visible(own[i], !scene);
    gtk_widget_set_visible(title_about, scene);
    if (scene) {
        char *s = g_strdup_printf("%s, a scene over the film", text_in(nth(in(shots, "titles"), number_in(t, "which")), "words"));
        gtk_label_set_text(GTK_LABEL(title_about), s);
        g_free(s);
    }
    quiet = true;
    if (!in_hand(title_words)) {
        g_free(words_were);
        words_were = g_strdup(text_in(t, "words"));
        gtk_editable_set_text(GTK_EDITABLE(title_words), words_were);
    }
    int i = 0;
    while (i < 9 && g_ascii_strcasecmp(spots[i], text_in(t, "place"))) i++;
    const char *all[11] = {0};
    for (int k = 0; k < 9; k++) all[k] = spots[k];
    if (i == 9) all[9] = "Own Place";
    GtkStringList *list = gtk_string_list_new(all);
    if (g_list_model_get_n_items(gtk_drop_down_get_model(GTK_DROP_DOWN(title_place))) != g_list_model_get_n_items(G_LIST_MODEL(list))) gtk_drop_down_set_model(GTK_DROP_DOWN(title_place), G_LIST_MODEL(list));
    g_object_unref(list);
    gtk_drop_down_set_selected(GTK_DROP_DOWN(title_place), i);
    quiet = false;
    slide_to(title_size, log(fmax(number_in(t, "size"), 1e-3) / 0.025) / log(16));
    // A new one is there to be written.
    if (yes_in(t, "fresh") && !fresh) after(200, to_words, NULL);
    fresh = yes_in(t, "fresh");
    return true;
}

static void read_shots(Note *n) {
    bool was = film_open();
    char *before = g_strdup(film_before() ? film_before() : "");
    J *old = shots;
    shots = n->d, n->d = NULL;
    free_json(old);
    bool now = film_open(), one = shot_picked(), off = yes_in(shots, "silent");
    if (one) {
        set_field(shot_length, text_in(shots, "length"));
        char *f = g_strdup_printf("%g s", number_in(nth(in(shots, "shots"), number_in(shots, "picked")), "fade"));
        set_field(shot_fade, f);
        g_free(f);
        gtk_widget_set_visible(shot_end, yes_in(shots, "last"));
        gtk_widget_set_visible(shot_sound, yes_in(shots, "heard"));
        set_sign(shot_sound, off ? "muted" : "sound");
        says(shot_sound, off ? "Unmute Shot" : "Mute Shot");
        gtk_widget_set_sensitive(shot_open, !yes_in(nth(in(shots, "shots"), number_in(shots, "picked")), "black"));
    }
    if (now != was) fit_keys();
    static int high;
    bool titled = show_title(), higher = high != titles_tall();
    high = titles_tall();
    if (higher || now != was || strcmp(before, film_before() ? film_before() : "")) film_changed();
    g_free(before);
    // The film gets shorter while a shot that ends with its scene has to do for a fade as well. The rest of it stays put.
    held_shift = part_of == START && shot_moved ? whole - shots_long() : held == FADE && moved ? long_ - shots_long() : 0;
    bool other = gtk_widget_get_visible(shots_view) != now || gtk_revealer_get_reveal_child(GTK_REVEALER(shot_shutter)) != one || gtk_revealer_get_reveal_child(GTK_REVEALER(title_shutter)) != titled || higher;
    gtk_widget_set_visible(shots_view, now), gtk_widget_set_visible(titles_view, high > 0);
    if (higher) gtk_widget_queue_resize(titles_view);
    gtk_revealer_set_reveal_child(GTK_REVEALER(title_shutter), titled);
    gtk_revealer_set_reveal_child(GTK_REVEALER(shot_shutter), one);
    if (other) after(230, settled, NULL);
    make_way();
    strip_again();
}
// {"shots": [{"name", "at", "long": in seconds, "cells": how many small frames it has, "fade", "black"}], "picked": its number or -1,
// "length", "heard", "silent", "last", "titles": [{"words", "at", "long", "row", "scene"}], "title": {"which", "words", "size",
// "place", "scene", "fresh": whether it still wants its words}}, or {"back": the name of the film that this scene was opened from}, or nothing.
void kiln_window_shots(const uint8_t *json, size_t n) { later(read_shots, note_with(json, n)); }

// ---- What goes with the sounds.

static GtkWidget *which_sound, *volume, *loud, *speaker, *sound_shutter;
static void other_sound(GtkDropDown *d, GParamSpec *_, gpointer __) { if (!quiet) happened_to(SOUND, PICK_SOUND, gtk_drop_down_get_selected(d), 0, 0, 1); }
static void mute(void) { happened_to(SOUND, MUTE_SOUND, 0, 0, 0, 1); }
static void more(void) { if (!details_open()) toggle_details(); }
// The slider goes from 0 to 1, and the sound from 40 decibels down to 12 up.
static void loud_is(double v) {
    char *s = g_strdup_printf("%s%.0f dB", v > 0.5 ? "+" : v < -0.5 ? "\u2212" : "", fabs(v));
    gtk_label_set_text(GTK_LABEL(loud), s);
    g_free(s);
}
static void volume_is(uint32_t _, float v, bool stays) {
    double at = round(v * 52 - 40);
    loud_is(at);
    if (stays) happened_to(SOUND, SOUND_VOLUME, at, 0, 0, 1);
}

static void add_sound(GSimpleAction *_, GVariant *v, gpointer __) { said_of(SOUND, ADD_SOUND, g_variant_get_string(v, NULL)); }
static void sound_file(GSimpleAction *_, GVariant *v, gpointer __) { choose_sound(); }
// The sounds that Kiln makes, and a file.
GMenu *sounds_menu(void) {
    static const char *const all[][2] = {{"Falling Things", "hits"}, {0}, {"Knock", "hit"}, {"Click", "click"}, {"Pop", "pop"}, {"Beep", "beep"}, {"Chime", "chime"}, {"Whoosh", "whoosh"}, {"Riser", "riser"}, {0}, {"Wind", "wind"}, {"Rain", "rain"}, {"Rumble", "rumble"}, {0}};
    GMenu *m = g_menu_new(), *part = g_menu_new();
    for (size_t i = 0; i < G_N_ELEMENTS(all); i++) {
        if (!all[i][0]) {
            g_menu_append_section(m, NULL, G_MENU_MODEL(part)), g_object_unref(part);
            part = g_menu_new();
            continue;
        }
        GMenuItem *x = g_menu_item_new(all[i][0], NULL);
        g_menu_item_set_action_and_target(x, "sound.add", "s", all[i][1]);
        g_menu_append_item(part, x);
        g_object_unref(x);
    }
    g_menu_append(part, "From File…", "sound.file");
    g_menu_append_section(m, NULL, G_MENU_MODEL(part)), g_object_unref(part);
    return m;
}

// Turns the sound off and on again, beside the lane that it belongs to.
GtkWidget *build_speaker(void) {
    speaker = tool("sound", "Turn Sound Off", G_CALLBACK(mute), NULL);
    gtk_widget_set_visible(speaker, FALSE);
    GSimpleActionGroup *g = g_simple_action_group_new();
    GSimpleAction *a = g_simple_action_new("add", G_VARIANT_TYPE_STRING), *b = g_simple_action_new("file", NULL);
    ON(a, "activate", add_sound, NULL), ON(b, "activate", sound_file, NULL);
    g_action_map_add_action(G_ACTION_MAP(g), G_ACTION(a)), g_action_map_add_action(G_ACTION_MAP(g), G_ACTION(b));
    gtk_widget_insert_action_group(window, "sound", G_ACTION_GROUP(g));
    return speaker;
}

GtkWidget *build_sounds(void) {
    which_sound = choice(NULL, G_CALLBACK(other_sound), NULL);
    says(which_sound, "Which sound");
    volume = slider("Volume", volume_is, 0);
    gtk_widget_set_size_request(volume, 140, -1);
    gtk_widget_set_tooltip_text(volume, "Volume");
    loud = words("", "numeric");
    gtk_label_set_xalign(GTK_LABEL(loud), 1);
    gtk_label_set_ellipsize(GTK_LABEL(loud), PANGO_ELLIPSIZE_NONE);
    gtk_widget_set_size_request(loud, 52, -1);
    GtkWidget *b = worded("Details", G_CALLBACK(more), NULL);
    gtk_widget_set_tooltip_text(b, "Everything about this sound");
    GtkWidget *r = row(8, which_sound, volume, loud, b, tool("delete", "Delete Sound", G_CALLBACK(forget), NULL), NULL);
    gtk_widget_set_halign(r, GTK_ALIGN_CENTER);
    gtk_widget_add_css_class(r, "strip-row");
    gtk_widget_set_margin_top(r, 8);
    sound_shutter = gtk_revealer_new();
    gtk_revealer_set_child(GTK_REVEALER(sound_shutter), r);
    gtk_revealer_set_transition_duration(GTK_REVEALER(sound_shutter), 180);
    gtk_revealer_set_transition_type(GTK_REVEALER(sound_shutter), GTK_REVEALER_TRANSITION_TYPE_SLIDE_UP);
    return sound_shutter;
}

static void read_lanes(Note *n) {
    J *old = lanes;
    lanes = n->d, n->d = NULL;
    free_json(old);
    g_free(shapes);
    shapes = (uint8_t *)n->s, shaped = n->n, n->s = NULL;
    bool one = sound_picked(), off = yes_in(lanes, "quiet");
    if (one) {
        quiet = true;
        set_choices(which_sound, in(lanes, "names"));
        gtk_drop_down_set_selected(GTK_DROP_DOWN(which_sound), number_in(lanes, "picked"));
        quiet = false;
        slide_to(volume, (number_in(lanes, "volume") + 40) / 52);
        if (!in_hand(volume)) loud_is(number_in(lanes, "volume"));
        gtk_widget_set_visible(volume, !yes_in(lanes, "keyed")), gtk_widget_set_visible(loud, !yes_in(lanes, "keyed"));
    }
    set_sign(speaker, off ? "muted" : "sound");
    says(speaker, off ? "Turn Sound On" : "Turn Sound Off");
    gtk_widget_set_visible(speaker, !!lanes);
    bool other = gtk_revealer_get_reveal_child(GTK_REVEALER(sound_shutter)) != one;
    gtk_revealer_set_reveal_child(GTK_REVEALER(sound_shutter), one);
    if (fit_strip() || other) after(230, settled, NULL);
    make_way();
    strip_again();
}
// {"names", "picked": its number or -1, "name", "about", "starts": in seconds, "volume": in decibels, "keyed": whether that
// changes over time, "quiet"}, or nothing if there is no sound.
void kiln_window_lanes(const uint8_t *json, size_t n, const uint8_t *heights, size_t many_) {
    Note *q = note_with(json, n);
    if (q) q->s = g_memdup2(heights, many_), q->n = many_;
    later(read_lanes, q);
}
#endif
