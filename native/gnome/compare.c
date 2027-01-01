// Before and after: a line across the picture that hands can drag, with the picture of before at the left of it, and what
// is different, to put back one by one. What that means is decided in Blood.
#include "gnome.h"
#if HAS_GTK

// As `held` has them.
enum { BESIDE_IT, ANOTHER_TIME, PUT_BACK, ALL_BACK, TOUCH_IT };
static GtkWidget *divider, *old, *before, *now, *bar, *moments, *count, *list;
static double part = 0.5, from_x;

typedef struct { GtkWidget parent; } Divider;
typedef struct { GtkWidgetClass parent; } DividerClass;
static GType divider_get_type(void);
G_DEFINE_TYPE(Divider, divider, GTK_TYPE_WIDGET)
static void divider_init(Divider *_) {}
static void divider_measure(GtkWidget *_, GtkOrientation __, int ___, int *least, int *best, int *____, int *_____) { *least = *best = 0; }
static int line_at(void) { return round(part * gtk_widget_get_width(divider)); }
static void put(GtkWidget *w, int x, int y, int a, int b) { gtk_widget_allocate(w, a, b, -1, gsk_transform_translate(NULL, &GRAPHENE_POINT_INIT(x, y))); }
static void divider_allocate(GtkWidget *me, int w, int h, int _) {
    int x = round(part * w), a = wide_of(before), b = wide_of(now);
    put(old, 0, 0, w, h);
    put(before, x - a - 12, 16, a, tall_of(before)), put(now, x + 12, 16, b, tall_of(now));
    gtk_widget_set_opacity(before, x - a > 24), gtk_widget_set_opacity(now, x + b < w - 24);
}
// Only the line itself is in the way of what is behind it.
static gboolean divider_contains(GtkWidget *_, double x, double y) { return fabs(x - line_at()) < 14; }
static void divider_snapshot(GtkWidget *me, GtkSnapshot *s) {
    float x = line_at(), h = gtk_widget_get_height(me);
    gtk_snapshot_push_clip(s, &GRAPHENE_RECT_INIT(0, 0, x, h));
    gtk_widget_snapshot_child(me, old, s);
    gtk_snapshot_pop(s);
    GskRoundedRect r;
    gsk_rounded_rect_init_from_rect(&r, &GRAPHENE_RECT_INIT(x - 1, 0, 2, h), 0);
    gtk_snapshot_append_outset_shadow(s, &r, &(GdkRGBA){0, 0, 0, 0.4}, 0, 0, 0, 4);
    gtk_snapshot_append_color(s, &WHITE, &r.bounds);
    draw_grip(s, "across", x, roundf(h * 0.5f));
    gtk_widget_snapshot_child(me, before, s), gtk_widget_snapshot_child(me, now, s);
}
static void divider_class_init(DividerClass *k) {
    GtkWidgetClass *w = GTK_WIDGET_CLASS(k);
    w->measure = divider_measure, w->size_allocate = divider_allocate, w->contains = divider_contains, w->snapshot = divider_snapshot;
}

bool comparing(void) { return shown(divider); }

static void begins(GtkGestureDrag *_, double x, double y, gpointer __) { from_x = x, to_picture(); }
static void goes(GtkGestureDrag *_, double dx, double dy, gpointer __) {
    part = CLAMP((from_x + dx) / gtk_widget_get_width(divider), 0.02, 0.98);
    gtk_widget_queue_allocate(divider), gtk_widget_queue_draw(divider);
}

static void shut_list(void) { gtk_popover_popdown(GTK_POPOVER(list)); }
static void chose(GtkDropDown *d, GParamSpec *_, gpointer __) { if (!quiet) happened_to(COMPARE, ANOTHER_TIME, gtk_drop_down_get_selected(d), 0, 0, 0); }
static void finish(void) { shut_list(), happened_to(COMPARE, BESIDE_IT, 0, 0, 0, 0); }
static void back(GtkButton *_, gpointer i) { happened_to(COMPARE, PUT_BACK, GPOINTER_TO_INT(i), 0, 0, 0); }
static void all_back(void) { shut_list(), happened_to(COMPARE, ALL_BACK, 0, 0, 0, 0); }
static void touch(GtkButton *_, gpointer i) { happened_to(COMPARE, TOUCH_IT, GPOINTER_TO_INT(i), 0, 0, 0); }

// One row for each thing that is different.
static GtkWidget *rows_of(J *changes) {
    GtkWidget *all = column(8, NULL), *s = gtk_scrolled_window_new(), *both = column(12, s, NULL);
    for (int i = 0; i < many(changes); i++) {
        J *c = nth(changes, i);
        // Without a thing there is nothing to touch.
        GtkWidget *name = words(text_in(c, "name"), "heading"), *b = worded("Put Back", G_CALLBACK(back), GINT_TO_POINTER(i)), *about = words(text_in(c, "about"), "soft small");
        if (yes_in(c, "thing")) {
            GtkWidget *l = gtk_button_new();
            gtk_button_set_child(GTK_BUTTON(l), name);
            gtk_widget_add_css_class(l, "plain-words"), gtk_widget_add_css_class(l, "flat");
            gtk_widget_set_halign(l, GTK_ALIGN_START);
            gtk_widget_set_focus_on_click(l, FALSE);
            ON(l, "clicked", touch, GINT_TO_POINTER(i));
            name = l;
        }
        gtk_widget_set_tooltip_text(about, text_in(c, "about"));
        gtk_widget_set_valign(b, GTK_ALIGN_CENTER);
        GtkWidget *w = column(1, name, about, NULL);
        gtk_widget_set_hexpand(w, TRUE);
        gtk_box_append(GTK_BOX(all), row(8, w, b, NULL));
    }
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(s), GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC);
    gtk_scrolled_window_set_propagate_natural_height(GTK_SCROLLED_WINDOW(s), TRUE);
    gtk_scrolled_window_set_max_content_height(GTK_SCROLLED_WINDOW(s), 340);
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(s), all);
    if (many(changes) > 1) {
        GtkWidget *b = worded("Put All Back", G_CALLBACK(all_back), NULL);
        gtk_widget_set_halign(b, GTK_ALIGN_END);
        gtk_box_append(GTK_BOX(both), b);
    }
    room(both, 8, 8);
    return exactly(both, 308);
}

// {"moments": [names], "which": of them, "changes": [{"name", "about", "thing": whether it is there to be touched}]}
static void read_compare(Note *n) {
    J *d = n->d;
    if (!d) {
        shut_list();
        present(divider, false), present(bar, false);
        return;
    }
    quiet = true;
    set_choices(moments, in(d, "moments"));
    gtk_drop_down_set_selected(GTK_DROP_DOWN(moments), number_in(d, "which"));
    quiet = false;
    J *changes = in(d, "changes");
    int k = many(changes);
    char *s = k == 1 ? g_strdup("1 Change") : k ? g_strdup_printf("%d Changes", k) : g_strdup("No Changes");
    gtk_menu_button_set_label(GTK_MENU_BUTTON(count), s);
    g_free(s);
    gtk_widget_set_sensitive(count, k > 0);
    if (!k) shut_list();
    gtk_popover_set_child(GTK_POPOVER(list), rows_of(changes));
    // The line starts in the middle of what one can see.
    if (!comparing()) {
        fold_question();
        double w = gtk_widget_get_width(over);
        part = (w - talk_room() - details_right() + details_left()) / 2 / w;
    }
    present(divider, true), present(bar, true);
    gtk_widget_queue_allocate(divider);
}
void kiln_window_compare(const uint8_t *json, size_t n) { later(read_compare, note_with(json, n)); }

// The picture of before, as in `kiln_window_show`.
static void read_before(Note *n) { show_picture(old, n->photo, n->a); }
int32_t kiln_window_before(const uint8_t *rgba, size_t len, uint32_t w, uint32_t h, uint32_t fade) {
    if (len < (size_t)w * h * 4) return -1;
    Note *n = note_of(NULL, 0);
    if (n) n->photo = photo_of(rgba, len, w, h), n->a = fade;
    later(read_before, n);
    return 0;
}

void toggle_compare(void) { happened_to(COMPARE, BESIDE_IT, 0, 0, 0, 0); }

static GtkWidget *tag_of(const char *s) {
    GtkWidget *l = words(s, "heading small");
    room(l, 11, 5);
    GtkWidget *f = floating(l, "bar-tag");
    gtk_widget_set_can_target(f, FALSE);
    return f;
}

void build_compare(void) {
    divider = g_object_new(divider_get_type(), NULL);
    old = picture_view(), before = tag_of("Before"), now = tag_of("Now");
    gtk_widget_set_can_target(old, FALSE), gtk_widget_set_focusable(old, FALSE);
    gtk_widget_set_parent(old, divider), gtk_widget_set_parent(before, divider), gtk_widget_set_parent(now, divider);
    gtk_widget_add_css_class(divider, "fades");
    gtk_widget_set_visible(divider, FALSE);
    gtk_widget_set_cursor_from_name(divider, "col-resize");
    GtkGesture *g = gtk_gesture_drag_new();
    ON(g, "drag-begin", begins, NULL), ON(g, "drag-update", goes, NULL);
    gtk_widget_add_controller(divider, GTK_EVENT_CONTROLLER(g));
    moves_camera(divider);
    // Under everything that lies over the picture.
    gtk_overlay_add_overlay(GTK_OVERLAY(over), divider);
    gtk_widget_insert_after(divider, over, canvas);

    moments = choice(NULL, G_CALLBACK(chose), NULL);
    gtk_accessible_update_property(GTK_ACCESSIBLE(moments), GTK_ACCESSIBLE_PROPERTY_LABEL, "Compare with", -1);
    count = gtk_menu_button_new();
    list = gtk_popover_new();
    gtk_menu_button_set_popover(GTK_MENU_BUTTON(count), list);
    gtk_menu_button_set_direction(GTK_MENU_BUTTON(count), GTK_ARROW_UP);
    GtkWidget *in = row(8, at_most(moments, 260), count, worded("Done", G_CALLBACK(finish), NULL), NULL);
    room(in, 10, 8);
    bar = floating(in, "wide-bar");
    gtk_widget_set_halign(bar, GTK_ALIGN_CENTER);
    gtk_widget_set_visible(bar, FALSE);
    gtk_box_insert_child_after(GTK_BOX(low), bar, gtk_widget_get_first_child(low));
    look(".bar-tag { border-radius: 999px; } .wide-bar button { border-radius: 999px; padding: 4px 14px; } button.plain-words { padding: 0 2px; min-height: 0; }");
}
#endif
