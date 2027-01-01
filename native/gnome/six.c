// Six versions of a thing over the blurred picture, to choose one by looking. What they are and what becomes of them is
// decided in Blood.
#include "gnome.h"
#if HAS_GTK

enum { SHOW, OTHERS, NEAR, USE, LEAVE, LOOKS };
static GtkWidget *wall, *shots[6], *photos[6], *names[6], *bar, *use, *near;
static int which = -1, columns = 3;
static void want(int what) { happened_to(SIX, what, 0, 0, 0, 0); }

// Two rows of three where the window is wide, else three of two.
static graphene_rect_t place_of(int i, double w, double h) {
    int n = columns = w > h * 1.05 ? 3 : 2;
    double edge = 30, top = 14, under = 84, between = 16, a = floor((w - 2 * edge - (n - 1) * between) / n), b = floor((h - top - under - (6 / n - 1) * between) / (6 / n));
    return GRAPHENE_RECT_INIT(edge + i % n * (a + between), top + i / n * (b + between), a, b);
}

typedef struct { GtkWidget parent; } Choices;
typedef struct { GtkWidgetClass parent; } ChoicesClass;
static GType choices_get_type(void);
G_DEFINE_TYPE(Choices, choices, GTK_TYPE_WIDGET)
static void choices_init(Choices *_) {}
static void choices_measure(GtkWidget *w, GtkOrientation way, int __, int *least, int *best, int *____, int *_____) {
    // Children have to be measured before they get their places.
    int a, b;
    EACH(c, w) gtk_widget_measure(c, way, -1, &a, &b, NULL, NULL);
    *least = *best = 0;
}
static void choices_allocate(GtkWidget *me, int w, int h, int _) {
    if (me != wall) return;
    for (int i = 0; i < 6; i++) {
        graphene_rect_t r = place_of(i, w, h);
        gtk_widget_allocate(shots[i], r.size.width, r.size.height, -1, gsk_transform_translate(NULL, &r.origin));
    }
    int a = wide_of(bar), b = tall_of(bar);
    gtk_widget_allocate(bar, a, b, -1, gsk_transform_translate(NULL, &GRAPHENE_POINT_INIT((w - a) / 2, h - b - 16)));
}
static void choices_snapshot(GtkWidget *w, GtkSnapshot *s) {
    draw_blurred(s, gtk_widget_get_width(w), gtk_widget_get_height(w));
    GTK_WIDGET_CLASS(choices_parent_class)->snapshot(w, s);
}
static void choices_dispose(GObject *o) {
    GtkWidget *c;
    while ((c = gtk_widget_get_first_child(GTK_WIDGET(o)))) gtk_widget_unparent(c);
    G_OBJECT_CLASS(choices_parent_class)->dispose(o);
}
static void choices_class_init(ChoicesClass *k) {
    GtkWidgetClass *w = GTK_WIDGET_CLASS(k);
    w->measure = choices_measure, w->size_allocate = choices_allocate, w->snapshot = choices_snapshot;
    G_OBJECT_CLASS(k)->dispose = choices_dispose;
}

static void choose(int i) {
    which = i;
    for (int k = 0; k < 6; k++) (k == i ? gtk_widget_add_css_class : gtk_widget_remove_css_class)(shots[k], "chosen");
    gtk_widget_set_sensitive(use, i >= 0), gtk_widget_set_sensitive(near, i >= 0);
}
static void use_it(void) { if (which >= 0) happened_to(SIX, USE, which, 0, 0, 0); }
static void near_it(void) { if (which >= 0) happened_to(SIX, NEAR, which, 0, 0, 0); }
static void others(void) { want(OTHERS); }
static void leave(void) { want(LEAVE); }
static void pick(GtkButton *_, gpointer i) { choose(GPOINTER_TO_INT(i)); }
static void twice(GtkGestureClick *_, int n, double x, double y, gpointer i) { if (n == 2) choose(GPOINTER_TO_INT(i)), use_it(); }
static void beside(GtkGestureClick *_, int n, double x, double y, gpointer __) { leave(); }

bool six_open(void) { return wall; }
bool six_key(guint key) {
    int n = columns, i = which, by = key == GDK_KEY_Left ? -1 : key == GDK_KEY_Right ? 1 : key == GDK_KEY_Up ? -n : key == GDK_KEY_Down ? n : 0;
    if (by) choose(i < 0 ? 0 : i + by >= 0 && i + by < 6 ? i + by : i);
    else if (key >= GDK_KEY_1 && key <= GDK_KEY_6) choose(key - GDK_KEY_1);
    else if (key >= GDK_KEY_KP_1 && key <= GDK_KEY_KP_6) choose(key - GDK_KEY_KP_1);
    else if (key == GDK_KEY_Escape) leave();
    else if (key == GDK_KEY_Return || key == GDK_KEY_KP_Enter) use_it();
    else return false;
    return true;
}

static void build(void) {
    wall = g_object_new(choices_get_type(), NULL);
    for (int i = 0; i < 6; i++) {
        GtkWidget *b = shots[i] = gtk_button_new(), *o = gtk_overlay_new();
        photos[i] = photo_view(18, 0), names[i] = words("", "tag heading");
        place(names[i], GTK_ALIGN_START, GTK_ALIGN_END);
        room(names[i], 12, 12);
        gtk_overlay_set_child(GTK_OVERLAY(o), photos[i]), gtk_overlay_add_overlay(GTK_OVERLAY(o), names[i]);
        gtk_button_set_child(GTK_BUTTON(b), o);
        gtk_widget_add_css_class(b, "shot"), gtk_widget_add_css_class(b, "flat");
        gtk_widget_set_focus_on_click(b, FALSE);
        ON(b, "clicked", pick, GINT_TO_POINTER(i));
        GtkGesture *g = gtk_gesture_click_new();
        gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(g), GTK_PHASE_CAPTURE);
        ON(g, "pressed", twice, GINT_TO_POINTER(i));
        gtk_widget_add_controller(b, GTK_EVENT_CONTROLLER(g));
        gtk_widget_set_parent(b, wall);
    }
    near = worded("More Like This One", G_CALLBACK(near_it), NULL), use = worded("Use It", G_CALLBACK(use_it), NULL);
    gtk_widget_add_css_class(use, "suggested-action");
    GtkWidget *in_ = row(8, worded("Cancel", G_CALLBACK(leave), NULL), worded("Six Others", G_CALLBACK(others), NULL), near, use, NULL);
    room(in_, 10, 8);
    bar = floating(in_, "wide-bar");
    gtk_widget_set_parent(bar, wall);
    GtkGesture *g = gtk_gesture_click_new();
    ON(g, "released", beside, NULL);
    gtk_widget_add_controller(wall, GTK_EVENT_CONTROLLER(g));
}

static void ask(int what) {
    graphene_rect_t r = place_of(0, gtk_widget_get_width(over), gtk_widget_get_height(over));
    double k = gdk_surface_get_scale(gtk_native_get_surface(GTK_NATIVE(window)));
    happened_to(SIX, what, fabs(r.size.width * k), fabs(r.size.height * k), 0, 0);
}
void ask_six(void) { ask(SHOW); }
void ask_looks(void) { ask(LOOKS); }

// {"name": of all of them, "names": [of the six], "near": whether the first is what the others are close to}
static void read_six(Note *n) {
    J *d = n->d, *all = in(d, "names");
    if (!d) {
        if (!wall) return;
        uncover(wall);
        wall = NULL;
        to_picture();
        return;
    }
    bool new = !wall;
    if (new) build();
    gtk_accessible_update_property(GTK_ACCESSIBLE(wall), GTK_ACCESSIBLE_PROPERTY_LABEL, text_in(d, "name"), -1);
    for (int i = 0; i < 6; i++) {
        gtk_label_set_text(GTK_LABEL(names[i]), text(nth(all, i)));
        gtk_widget_set_visible(names[i], *text(nth(all, i)));
        gtk_widget_set_visible(shots[i], i < many(all));
        gtk_accessible_update_property(GTK_ACCESSIBLE(shots[i]), GTK_ACCESSIBLE_PROPERTY_LABEL, text(nth(all, i)), -1);
        set_photo(photos[i], NULL);
    }
    choose(yes_in(d, "near") ? 0 : -1);
    if (new) cover(wall), to_picture();
}
void kiln_window_six(const uint8_t *json, size_t n) { later(read_six, note_with(json, n)); }

static void read_tile(Note *n) { if (wall && n->photo && n->a < 6) set_photo(photos[n->a], n->photo); }
void kiln_window_tile(uint32_t i, const uint8_t *rgba, size_t n, uint32_t w, uint32_t h) {
    Note *q = note_of(NULL, 0);
    if (q) q->a = i, q->photo = photo_of(rgba, n, w, h);
    later(read_tile, q);
}

void build_six(void) {
    look("button.shot { padding: 4px; border-radius: 22px; background: none; }"
         "button.shot:hover { background: alpha(currentColor, 0.18); } button.shot.chosen, button.shot.chosen:hover { background: white; }"
         ".tag { background: alpha(@window_bg_color, 0.86); border-radius: 999px; padding: 5px 12px; }");
}
#endif
