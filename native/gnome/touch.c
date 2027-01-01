// What goes with a thing that is touched: the line around it, its two knobs, and the card. What is on the card and what
// it does is decided in Blood. This only knows how GNOME shows such things.
#include "gnome.h"
#if HAS_GTK
#include <stdlib.h>

// ---- What lies over the picture. All of it is drawn at once, from the last that Blood said about each.

static GtkWidget *marks;
typedef struct { float *f; size_t n; } Places;
static Places knobs, way, spots, lines, ink;
static GdkTexture *line;
static float line_at[4], ink_paint[4];
static uint32_t ink_how;
static int picked_step;

static void take(Places *p, Note *n) {
    g_free(p->f);
    p->f = n->f, p->n = n->n;
    n->f = NULL;
    gtk_widget_queue_draw(marks);
}
static int stops(void) { return way.n ? (int)way.f[0] : 0; }
static int steps(void) { return way.n ? (int)(way.n - 1) / 2 : 0; }

typedef struct { GtkWidget parent; } Marks;
typedef struct { GtkWidgetClass parent; } MarksClass;
static GType marks_get_type(void);
G_DEFINE_TYPE(Marks, marks, GTK_TYPE_WIDGET)
static void marks_init(Marks *m) { gtk_widget_set_can_target(GTK_WIDGET(m), FALSE); }

void draw_grip(GtkSnapshot *s, const char *name, float x, float y) {
    dot_at(s, x, y, 12, &WHITE, NULL, 0, 0.35);
    gtk_snapshot_save(s);
    gtk_snapshot_translate(s, &GRAPHENE_POINT_INIT(x - 7.5, y - 7.5));
    gtk_symbolic_paintable_snapshot_symbolic(GTK_SYMBOLIC_PAINTABLE(sign(name)), s, 15, 15, &DARK, 1);
    gtk_snapshot_restore(s);
}
static GskPath *path_of(const float *p, size_t n, float w, float h, bool closed) {
    GskPathBuilder *b = gsk_path_builder_new();
    for (size_t i = 0; i + 1 < n; i += 2) (i ? gsk_path_builder_line_to : gsk_path_builder_move_to)(b, p[i] * w, p[i + 1] * h);
    if (closed && n > 3) gsk_path_builder_close(b);
    return gsk_path_builder_free_to_path(b);
}
static void stroke(GtkSnapshot *s, GskPath *p, float wide, const GdkRGBA *c) { line_along(s, p, wide, c, 0); }

static void marks_snapshot(GtkWidget *me, GtkSnapshot *s) {
    float w = gtk_widget_get_width(me), h = gtk_widget_get_height(me);
    GdkRGBA own = accent(), dark = {0.12, 0.12, 0.12, 0.9}, none = {0};
    if (line) gtk_snapshot_append_texture(s, line, &GRAPHENE_RECT_INIT(line_at[0] * w, line_at[1] * h, line_at[2] * w, line_at[3] * h));
    if (stops()) {
        const float *p = way.f + 1;
        for (int i = stops(); i < steps(); i++) dot_at(s, p[i * 2] * w, p[i * 2 + 1] * h, 2.25, &WHITE, NULL, 0, 0.35);
        for (int i = 0; i < stops(); i++) {
            bool this = i == picked_step;
            dot_at(s, p[i * 2] * w, p[i * 2 + 1] * h, this ? 9 : 7, this ? &YELLOW : &WHITE, this ? &WHITE : NULL, 3, 0.35);
        }
    }
    if (knobs.n >= 10) {
        const float *p = knobs.f;
        GskPath *ring = path_of(p + 6, knobs.n - 6, w, h, false), *stem = path_of(p + 2, 4, w, h, false);
        line_along(s, ring, 3, &WHITE, 0.2), line_along(s, stem, 3, &WHITE, 0.2);
        gsk_path_unref(ring), gsk_path_unref(stem);
        draw_grip(s, "turn", p[0] * w, p[1] * h);
        draw_grip(s, "size", p[2] * w, p[3] * h);
    }
    if (ink.n >= 4) {
        GskPath *p = path_of(ink.f, ink.n, w, h, ink_how & 1);
        double c[3];
        for (int i = 0; i < 3; i++) c[i] = ink_paint[i] <= 0.0031308 ? ink_paint[i] * 12.92 : 1.055 * pow(ink_paint[i], 1 / 2.4) - 0.055;
        GdkRGBA paint = {c[0], c[1], c[2], 1}, faint = {c[0], c[1], c[2], 0.35};
        if (ink_how & 2) gtk_snapshot_append_fill(s, p, GSK_FILL_RULE_WINDING, &faint);
        stroke(s, p, fmaxf(ink_paint[3], 0.75), &paint);
        gsk_path_unref(p);
    }
    // Dots that hands can take hold of. The looks are those in `inside.blood`: a point, the picked one, a handle, a
    // joint, the end of a limb, the middle that a shape turns around, a picked joint, and a point behind the thing.
    static const float sizes[] = {9, 12, 8, 12, 17, 13, 17, 8};
    const float *p = spots.f, *q = lines.f;
    size_t n = spots.n, m = lines.n;
    GskPathBuilder *b = gsk_path_builder_new();
    for (size_t i = 0; i + 3 < m; i += 4) gsk_path_builder_move_to(b, q[i] * w, q[i + 1] * h), gsk_path_builder_line_to(b, q[i + 2] * w, q[i + 3] * h);
    // From a picked point to its handles.
    for (size_t i = 0; i + 2 < n; i += 3) if (p[i + 2] == 1) for (size_t k = 0; k + 2 < n; k += 3) if (p[k + 2] == 2) gsk_path_builder_move_to(b, p[i] * w, p[i + 1] * h), gsk_path_builder_line_to(b, p[k] * w, p[k + 1] * h);
    GskPath *bones = gsk_path_builder_free_to_path(b);
    if (!gsk_path_is_empty(bones)) stroke(s, bones, 3.5, &(GdkRGBA){0, 0, 0, 0.35}), stroke(s, bones, 1.5, &WHITE);
    gsk_path_unref(bones);
    for (size_t i = 0; i + 2 < n; i += 3) {
        int kind = (int)p[i + 2] % 8;
        bool picked = kind == 1 || kind == 6, hollow = kind == 5;
        if (kind == 7) gtk_snapshot_push_opacity(s, 0.45);
        dot_at(s, p[i] * w, p[i + 1] * h, sizes[kind] / 2, hollow ? &none : picked || kind == 2 ? &own : &WHITE, hollow || picked ? &WHITE : kind >= 3 && kind < 7 ? &dark : &own, hollow ? 2.5 : 2, 0.4);
        if (kind == 7) gtk_snapshot_pop(s);
    }
}
static void marks_class_init(MarksClass *k) { GTK_WIDGET_CLASS(k)->snapshot = marks_snapshot; }

// White next to the thing and dark further out, so that it shows on anything. By distance, in twentieths of a point.
static const uint32_t *tones(void) {
    static uint32_t t[256];
    if (!t[1]) for (int i = 0; i < 255; i++) {
        double d = i / 20.0, white = fmin(fmax(2.7 - d, 0), 1), dark = 0.34 * exp(-fmax(d - 2, 0) / 3) * fmin((12.7 - d) / 3, 1);
        double a = white + dark * (1 - white);
        uint32_t w = lround(white * 255);
        t[i] = (uint32_t)lround(a * 255) << 24 | w << 16 | w << 8 | w;
    }
    return t;
}

// `far` has one byte for each of `w` by `h` spots. They go to that part of the picture, whose sides are 1.
static void read_outline(Note *n) {
    g_clear_object(&line);
    line = n->photo, n->photo = NULL;
    memcpy(line_at, (float[]){n->x, n->y, n->w, n->h}, sizeof line_at);
    gtk_widget_queue_draw(marks);
}
void kiln_window_outline(const uint8_t *far, size_t n, uint32_t w, uint32_t h, float x, float y, float wide, float tall) {
    Note *q = note_of(NULL, 0);
    if (!q) return;
    q->x = x, q->y = y, q->w = wide, q->h = tall;
    if (n && n >= (size_t)w * h) {
        const uint32_t *t = tones();
        uint32_t *out = g_malloc((size_t)w * h * 4);
        for (size_t k = 0; k < (size_t)w * h; k++) out[k] = t[far[k]];
        GBytes *b = g_bytes_new_take(out, (size_t)w * h * 4);
        q->photo = gdk_memory_texture_new(w, h, GDK_MEMORY_B8G8R8A8_PREMULTIPLIED, b, (gsize)w * 4);
        g_bytes_unref(b);
    }
    later(read_outline, q);
}

// The turning knob, the sizing knob, where its stem starts, then the arc.
static void read_knobs(Note *n) { take(&knobs, n); }
void kiln_window_knobs(const float *places, size_t n) { later(read_knobs, note_of(places, n)); }

// The way that a thing goes: how many keys it has, where they are, then the dots between them, one for each moment.
static void read_way(Note *n) { picked_step = (int)n->a, take(&way, n); }
void kiln_window_way(const float *places, size_t n, int32_t picked) {
    Note *q = note_of(places, n);
    if (q) q->a = (uint32_t)picked;
    later(read_way, q);
}

// Where each is and how it looks, by threes. Lines go under them, by both ends.
static void read_spots(Note *n) { take(&spots, n); }
static void read_lines(Note *n) { take(&lines, n); }
void kiln_window_dots(const float *spots_, size_t n, const float *lines_, size_t m) {
    later(read_spots, note_of(spots_, n));
    later(read_lines, note_of(lines_, m));
}

// The line that a hand draws, until the picture has it. Colours come as light, and `wide` is in points.
static void read_ink(Note *n) {
    memcpy(ink_paint, (float[]){n->x, n->y, n->w, n->h}, sizeof ink_paint);
    ink_how = n->a;
    take(&ink, n);
}
void kiln_window_ink(const float *places, size_t n, float r, float g, float b, float wide, uint32_t how) {
    Note *q = note_of(places, n);
    if (q) q->x = r, q->y = g, q->w = b, q->h = wide, q->a = how;
    later(read_ink, q);
}

// ---- The card.

enum { WIDE = 308, ROOM = 18, MOST = 100 };
// Rows from here on have words in them.
enum { WORDS_ROW = 30, WORDS_END = 40 };
static GtkWidget *card, *roll, *inner, *about, *remark, *hold, *more;
// By number, what may get other values later, and what a slider says.
static GtkWidget *controls[MOST], *sayings[MOST];
static char *built;
static J *latest;
static int card_x, card_y;
GtkWidget *card_view(void) { return card; }
bool card_out(void) { return shown(card); }

static GHashTable *pictures;
static GPtrArray *balls;

static GtkWidget *spread(GtkWidget *a, GtkWidget *b) { return row(8, a, gap(), b, NULL); }
static void pick(GtkButton *b, gpointer which) {
    if (more) gtk_menu_button_popdown(GTK_MENU_BUTTON(more));
    happened_to(BALL, GPOINTER_TO_INT(which), 0, 0, 0, 0);
}
// A material, as a small sphere of it.
static GtkWidget *ball_for(J *d, int which) {
    GtkWidget *b = gtk_button_new(), *p = gtk_picture_new();
    int id = number_in(d, "id");
    gtk_picture_set_content_fit(GTK_PICTURE(p), GTK_CONTENT_FIT_COVER);
    gtk_picture_set_can_shrink(GTK_PICTURE(p), TRUE);
    gtk_widget_set_size_request(p, 30, 30);
    gtk_widget_set_overflow(p, GTK_OVERFLOW_HIDDEN);
    gtk_picture_set_paintable(GTK_PICTURE(p), g_hash_table_lookup(pictures, GINT_TO_POINTER(id)));
    g_object_set_data(G_OBJECT(p), "id", GINT_TO_POINTER(id));
    g_ptr_array_add(balls, p);
    gtk_button_set_child(GTK_BUTTON(b), p);
    gtk_widget_add_css_class(b, "ball"), gtk_widget_add_css_class(b, "flat");
    if (yes_in(d, "on")) gtk_widget_add_css_class(b, "on");
    gtk_widget_set_focus_on_click(b, FALSE);
    place(b, GTK_ALIGN_CENTER, GTK_ALIGN_CENTER);
    says(b, text_in(d, "name"));
    ON(b, "clicked", pick, GINT_TO_POINTER(which));
    return b;
}
static void opened_more(GtkMenuButton *b, GParamSpec *_, gpointer __) { if (gtk_menu_button_get_active(b)) happened(MORE, 0, 0, 0, 0); }

static void slid(uint32_t id, float v, bool stays) { happened_to(SET, id, v, 0, 0, stays); }
static void coloured(GtkColorDialogButton *w, GParamSpec *_, gpointer id) {
    if (quiet) return;
    const GdkRGBA *c = gtk_color_dialog_button_get_rgba(w);
    double v[3] = {c->red, c->green, c->blue};
    for (int i = 0; i < 3; i++) v[i] = CLAMP(v[i], 0, 1), v[i] = v[i] <= 0.04045 ? v[i] / 12.92 : pow((v[i] + 0.055) / 1.055, 2.4);
    happened_to(SET, GPOINTER_TO_INT(id), v[0], v[1], v[2], 0);
}
static void pressed(GtkButton *_, gpointer id) { happened_to(SET, GPOINTER_TO_INT(id), 0, 0, 0, 1); }
static void picked(GtkDropDown *d, GParamSpec *_, gpointer id) { if (!quiet) happened_to(SET, GPOINTER_TO_INT(id), gtk_drop_down_get_selected(d), 0, 0, 1); }

// Words show while they are typed, and stay once that is over.
static char *written(GtkWidget *w) {
    GtkTextIter a, b;
    GtkTextBuffer *t = gtk_text_view_get_buffer(GTK_TEXT_VIEW(w));
    gtk_text_buffer_get_bounds(t, &a, &b);
    return gtk_text_buffer_get_text(t, &a, &b, FALSE);
}
static void say_words(GtkWidget *w, bool stays) {
    if (quiet) return;
    char *s = written(w);
    told((Deed){WORDS, GPOINTER_TO_INT(g_object_get_data(G_OBJECT(w), "id")), 0, 0, 0, stays}, s);
    g_free(s);
}
static void typed(GtkTextBuffer *_, gpointer w) { say_words(w, false); }
static void words_left(GtkEventControllerFocus *c, gpointer w) { say_words(w, true); }
static gboolean words_key(GtkEventControllerKey *_, guint key, guint code, GdkModifierType m, gpointer w) {
    if (key != GDK_KEY_Escape && ((key != GDK_KEY_Return && key != GDK_KEY_KP_Enter) || m & GDK_SHIFT_MASK)) return FALSE;
    to_picture();
    return TRUE;
}
static void write_words(GtkWidget *w, const char *s) {
    char *was = written(w);
    bool q = quiet;
    quiet = true;
    if (strcmp(was, s)) gtk_text_buffer_set_text(gtk_text_view_get_buffer(GTK_TEXT_VIEW(w)), s, -1);
    quiet = q;
    g_free(was);
}

static void number_done(GtkWidget *f, gpointer tag) {
    int id = GPOINTER_TO_INT(tag);
    char *t = g_strdup(gtk_editable_get_text(GTK_EDITABLE(f))), *end;
    g_strdelimit(t, ",", '.');
    double v = g_ascii_strtod(t, &end), times = 0;
    bool any = end != t;
    g_strstrip(end);
    // "30 cm" is as good as "0.3".
    static const struct { const char *name; double times; } units[] = {{"m", 1}, {"cm", 0.01}, {"mm", 0.001}, {"in", 0.0254}, {"ft", 0.3048}};
    bool turn = id >= 13 && id < 16;
    if (!*end || (turn && !strcmp(end, "°"))) times = 1;
    for (size_t i = 0; !turn && i < G_N_ELEMENTS(units); i++) if (!g_ascii_strcasecmp(end, units[i].name)) times = units[i].times;
    v *= times;
    g_free(t);
    if (!any || !times || (id >= 16 && v == 0)) {
        gtk_editable_set_text(GTK_EDITABLE(f), field_was(f));
        gtk_widget_error_bell(f);
        return;
    }
    happened_to(SET, id, v, 0, 0, 1);
}

static void numbers(void) { happened(NUMBERS, 0, 0, 0, 0); }
static void six(void) { ask_six(); }
static void copy_thing(void) { happened(DUPLICATE, 0, 0, 0, 0); }
static void delete_thing(void) { happened_to(DELETE, 1, 0, 0, 0, 0); }
static void go(void) { happened_to(KEY, 7, 0, 0, 0, 1); }

// What one set by hand has a tick. It can be let go of there, and other things held.
static void held(GtkCheckButton *b, gpointer id) { if (!quiet) told((Deed){HOLD, GPOINTER_TO_INT(id), gtk_check_button_get_active(b), 0, 0, 0}, ""); }
static void fill_holds(GtkMenuButton *b, gpointer _) {
    GtkWidget *c = column(4, words("Set by You", "heading"), NULL), *p = gtk_popover_new();
    room(c, 8, 6);
    J *all = in(latest, "holds");
    for (int i = 0; i < many(all); i++) {
        J *h = nth(all, i);
        GtkWidget *x = gtk_check_button_new_with_label(text_in(h, "name"));
        gtk_check_button_set_active(GTK_CHECK_BUTTON(x), yes_in(h, "on"));
        gtk_widget_set_focus_on_click(x, FALSE);
        ON(x, "toggled", held, GINT_TO_POINTER((int)number_in(h, "id")));
        gtk_box_append(GTK_BOX(c), x);
    }
    gtk_popover_set_child(GTK_POPOVER(p), c);
    gtk_menu_button_set_popover(b, p);
}
static void show_holds(void) {
    if (!hold) return;
    GString *on = g_string_new(NULL);
    J *all = in(latest, "holds");
    GtkPopover *p = gtk_menu_button_get_popover(GTK_MENU_BUTTON(hold));
    GtkWidget *x = p && gtk_popover_get_child(p) ? gtk_widget_get_first_child(gtk_popover_get_child(p)) : NULL;
    for (int i = 0; i < many(all); i++) {
        J *h = nth(all, i);
        if (yes_in(h, "on")) g_string_append_printf(on, "%s%s", on->len ? ", " : "", text_in(h, "name"));
        if (x && (x = gtk_widget_get_next_sibling(x))) gtk_check_button_set_active(GTK_CHECK_BUTTON(x), yes_in(h, "on"));
    }
    bool any = on->len;
    char *s = any ? g_strdup_printf("Set by you: %s. The agent leaves that alone.", on->str) : g_strdup("Nothing here is set by you");
    gtk_image_set_from_paintable(GTK_IMAGE(gtk_menu_button_get_child(GTK_MENU_BUTTON(hold))), sign(any ? "held" : "hand"));
    (any ? gtk_widget_remove_css_class : gtk_widget_add_css_class)(hold, "unset");
    says(hold, s);
    g_free(s);
    g_string_free(on, TRUE);
}

static GtkWidget *card_tool(const char *sign_, const char *name, const char *what, void (*f)(void), bool on) {
    GtkWidget *b = named(tool(sign_, what, G_CALLBACK(f), NULL), name);
    if (on) gtk_widget_add_css_class(b, "on");
    return b;
}
static GtkWidget *menu_of(const char *name, const char *what) {
    GtkWidget *b = gtk_menu_button_new();
    gtk_menu_button_set_child(GTK_MENU_BUTTON(b), image(name, 16));
    gtk_menu_button_set_has_frame(GTK_MENU_BUTTON(b), FALSE);
    gtk_widget_set_focus_on_click(b, FALSE);
    says(b, what);
    return b;
}

static GtkWidget *one_row(J *o, bool open) {
    const char *kind = text_in(o, "kind"), *name = text_in(o, "name");
    int id = CLAMP((int)number_in(o, "id"), 0, MOST - 1);
    gpointer tag = GINT_TO_POINTER(id);
    if (!strcmp(kind, "color")) {
        GtkColorDialog *d = gtk_color_dialog_new();
        gtk_color_dialog_set_with_alpha(d, FALSE);
        gtk_color_dialog_set_title(d, name);
        GtkWidget *w = controls[id] = gtk_color_dialog_button_new(d);
        gtk_widget_set_size_request(w, 60, 28);
        gtk_widget_set_valign(w, GTK_ALIGN_CENTER);
        gtk_accessible_update_property(GTK_ACCESSIBLE(w), GTK_ACCESSIBLE_PROPERTY_LABEL, name, -1);
        ON(w, "notify::rgba", coloured, tag);
        return spread(words(name, "soft"), w);
    }
    if (!strcmp(kind, "words")) {
        GtkWidget *w = controls[id] = gtk_text_view_new(), *box = column(0, w, NULL);
        gtk_text_view_set_wrap_mode(GTK_TEXT_VIEW(w), GTK_WRAP_WORD_CHAR);
        gtk_text_view_set_accepts_tab(GTK_TEXT_VIEW(w), FALSE);
        room(w, 10, 8);
        gtk_widget_add_css_class(box, "box");
        gtk_widget_set_tooltip_text(w, name);
        g_object_set_data(G_OBJECT(w), "id", tag);
        ON(gtk_text_view_get_buffer(GTK_TEXT_VIEW(w)), "changed", typed, w);
        GtkEventController *c = gtk_event_controller_focus_new(), *k = gtk_event_controller_key_new();
        ON(c, "leave", words_left, w);
        gtk_event_controller_set_propagation_phase(k, GTK_PHASE_CAPTURE);
        ON(k, "key-pressed", words_key, w);
        gtk_widget_add_controller(w, c), gtk_widget_add_controller(w, k);
        return box;
    }
    if (!strcmp(kind, "choice")) {
        GtkWidget *w = controls[id] = choice(in(o, "choices"), G_CALLBACK(picked), tag);
        gtk_widget_set_size_request(w, 150, -1);
        gtk_accessible_update_property(GTK_ACCESSIBLE(w), GTK_ACCESSIBLE_PROPERTY_LABEL, name, -1);
        return spread(words(name, "soft"), w);
    }
    if (!strcmp(kind, "buttons")) {
        GtkWidget *r = row(8, NULL);
        gtk_box_set_homogeneous(GTK_BOX(r), TRUE);
        J *all = in(o, "items");
        for (int i = 0; i < many(all); i++) {
            GtkWidget *b = worded(text_in(nth(all, i), "name"), G_CALLBACK(pressed), GINT_TO_POINTER((int)number_in(nth(all, i), "id")));
            gtk_widget_set_hexpand(b, TRUE);
            gtk_box_append(GTK_BOX(r), b);
        }
        return r;
    }
    char *both = g_strdup_printf("%s to %s", text_in(o, "less"), text_in(o, "more"));
    controls[id] = slider(both, slid, id);
    g_free(both);
    sayings[id] = words("", "bold");
    gtk_widget_set_visible(sayings[id], open);
    GtkWidget *names = gtk_center_box_new();
    gtk_center_box_set_start_widget(GTK_CENTER_BOX(names), words(text_in(o, "less"), "soft"));
    gtk_center_box_set_center_widget(GTK_CENTER_BOX(names), sayings[id]);
    gtk_center_box_set_end_widget(GTK_CENTER_BOX(names), words(text_in(o, "more"), "soft"));
    return column(0, names, controls[id], NULL);
}

// Everything on the card.
static GtkWidget *contents(J *d) {
    bool open = yes_in(d, "open");
    GtkWidget *title = words(text_in(d, "title"), "thing-title"), *head = row(8, title, gap(), NULL);
    about = words("", "soft");
    gtk_widget_set_valign(title, GTK_ALIGN_BASELINE_FILL), gtk_widget_set_valign(about, GTK_ALIGN_BASELINE_FILL);
    gtk_box_append(GTK_BOX(head), about);
    hold = NULL;
    if (many(in(d, "holds"))) {
        hold = menu_of("hand", "Set by You");
        gtk_widget_add_css_class(hold, "small-menu");
        gtk_widget_set_valign(hold, GTK_ALIGN_CENTER);
        gtk_menu_button_set_create_popup_func(GTK_MENU_BUTTON(hold), fill_holds, NULL, NULL);
        gtk_box_append(GTK_BOX(head), hold);
    }
    GtkWidget *all = column(14, head, NULL);

    J *b = in(d, "balls");
    g_ptr_array_set_size(balls, 0);
    more = NULL;
    if (many(b)) {
        GtkWidget *r = row(8, NULL);
        gtk_box_set_homogeneous(GTK_BOX(r), TRUE);
        for (int i = 0; i < MIN(many(b), 5); i++) gtk_box_append(GTK_BOX(r), ball_for(nth(b, i), i));
        if (many(b) > 5) {
            GtkWidget *g = gtk_grid_new(), *p = gtk_popover_new();
            gtk_grid_set_row_spacing(GTK_GRID(g), 6), gtk_grid_set_column_spacing(GTK_GRID(g), 6);
            room(g, 6, 6);
            for (int i = 0; i < many(b); i++) gtk_grid_attach(GTK_GRID(g), ball_for(nth(b, i), i), i % 6, i / 6, 1, 1);
            gtk_popover_set_child(GTK_POPOVER(p), g);
            more = menu_of("more", "More materials");
            place(more, GTK_ALIGN_CENTER, GTK_ALIGN_CENTER);
            gtk_menu_button_set_popover(GTK_MENU_BUTTON(more), p);
            ON(more, "notify::active", opened_more, NULL);
            gtk_box_append(GTK_BOX(r), more);
        }
        gtk_box_append(GTK_BOX(all), r);
    }
    J *rows = in(d, "rows");
    for (int i = 0; i < many(rows); i++) gtk_box_append(GTK_BOX(all), one_row(nth(rows, i), open));
    J *digits = in(d, "numbers");
    for (int k = 0; open && k < many(digits); k++) {
        J *o = nth(digits, k);
        GtkWidget *r = row(8, NULL);
        gtk_box_set_homogeneous(GTK_BOX(r), TRUE);
        for (int i = 0; i < 3; i++) {
            int id = CLAMP((int)number_in(o, "id") + i, 0, MOST - 1);
            const char *name = text(nth(in(o, "names"), i));
            GtkWidget *f = controls[id] = field(name, number_done, GINT_TO_POINTER(id));
            gtk_widget_add_css_class(f, "number");
            gtk_editable_set_alignment(GTK_EDITABLE(f), 1);
            gtk_widget_set_hexpand(f, TRUE);
            gtk_widget_set_sensitive(f, !yes_in(o, "fixed"));
            if (yes_in(o, "fixed")) gtk_widget_set_tooltip_text(f, "Changes over time");
            gtk_box_append(GTK_BOX(r), column(3, words(name, "soft small"), f, NULL));
        }
        gtk_box_append(GTK_BOX(all), r);
    }
    remark = words("", "soft small");
    gtk_label_set_ellipsize(GTK_LABEL(remark), PANGO_ELLIPSIZE_NONE);
    gtk_label_set_wrap(GTK_LABEL(remark), TRUE);
    gtk_box_append(GTK_BOX(all), remark);

    const char *some = in(d, "tools") ? text_in(d, "tools") : NULL;
    bool moves = yes_in(d, "moves"), whole = !some || !*some;
    if (whole || strcmp(some, "none")) {
        GtkWidget *t = row(2, NULL);
        if (whole) {
            gtk_box_append(GTK_BOX(t), card_tool("numbers", "Numbers", "Exact place, turn and size", numbers, open));
            if (!yes_in(d, "alone")) gtk_box_append(GTK_BOX(t), card_tool("six", "Variations", "Six versions of it to choose from (Ctrl+Alt+6)", six, false));
        }
        gtk_box_append(GTK_BOX(t), card_tool("moves", moves ? "Stop Moving" : "Animate", moves ? "Takes its movement away and leaves it where it is now" : "Make it move from here to another place", go, false));
        if (whole || !strcmp(some, "shape")) {
            gtk_box_append(GTK_BOX(t), card_tool("copy", "Copy", "Another one beside it (Ctrl+D)", copy_thing, false));
            gtk_box_append(GTK_BOX(t), card_tool("delete", "Delete", "Delete", delete_thing, false));
        }
        gtk_box_append(GTK_BOX(all), t);
    }
    room(all, ROOM, ROOM);
    gtk_widget_set_margin_top(all, ROOM - 4);
    return all;
}

// The values, into what is there.
static void fill(J *d) {
    bool was = quiet;
    quiet = true;
    gtk_label_set_text(GTK_LABEL(about), text_in(d, "about"));
    gtk_label_set_text(GTK_LABEL(remark), text_in(d, "note"));
    gtk_widget_set_visible(remark, *text_in(d, "note"));
    show_holds();
    J *rows = in(d, "rows"), *digits = in(d, "numbers");
    for (int i = 0; i < many(rows); i++) {
        J *o = nth(rows, i), *v = in(o, "value");
        int id = CLAMP((int)number_in(o, "id"), 0, MOST - 1);
        GtkWidget *w = controls[id];
        if (!w) continue;
        if (GTK_IS_COLOR_DIALOG_BUTTON(w)) {
            GdkRGBA c = colour_of(text(v));
            gtk_color_dialog_button_set_rgba(GTK_COLOR_DIALOG_BUTTON(w), &c);
        } else if (GTK_IS_DROP_DOWN(w)) gtk_drop_down_set_selected(GTK_DROP_DOWN(w), number(v));
        // Not under the fingers of someone who types.
        else if (GTK_IS_TEXT_VIEW(w)) { if (!in_hand(w)) write_words(w, text(v)); }
        else slide_to(w, number(v)), gtk_label_set_text(GTK_LABEL(sayings[id]), text_in(o, "says"));
    }
    for (int k = 0; k < many(digits); k++) for (int i = 0; i < 3; i++) {
        J *o = nth(digits, k);
        GtkWidget *f = controls[CLAMP((int)number_in(o, "id") + i, 0, MOST - 1)];
        const char *unit = text_in(o, "unit");
        char *s = g_strdup_printf("%.6g%s%s", number(nth(in(o, "values"), i)), strcmp(unit, "m") ? "" : " ", unit);
        if (f) set_field(f, s);
        g_free(s);
    }
    quiet = was;
}

// A low window doesn't show all of a long card at once: it scrolls.
static void fit_card(void) { gtk_scrolled_window_set_max_content_height(GTK_SCROLLED_WINDOW(roll), MAX(gtk_widget_get_height(over) - 14 - 16, 100)); }

static void put_at(int x, int y) {
    card_x = x, card_y = y;
    gtk_widget_set_margin_start(card, MAX(x, 0)), gtk_widget_set_margin_top(card, MAX(y, 0));
}
static graphene_rect_t low_frame(void) {
    graphene_rect_t r = GRAPHENE_RECT_INIT(0, 0, 0, 0);
    if (!gtk_widget_compute_bounds(low, over, &r)) r = GRAPHENE_RECT_INIT(0, 0, 0, 0);
    // It may not have that size yet.
    r.size.height = tall_of(low);
    return r;
}
static double both(graphene_rect_t a, graphene_rect_t b) {
    graphene_rect_t c;
    return graphene_rect_intersection(&a, &b, &c) ? c.size.width * c.size.height : 0;
}

// Beside the thing, on the side with more room, and clear of everything else.
static void put_beside(float x0, float y0, float wide, float tall) {
    double w = gtk_widget_get_width(over), h = gtk_widget_get_height(over), high = tall_of(card), left = x0 * w, right = (x0 + wide) * w, edge = 16, first = fmax(edge, tools_room() + 8), apart = 34, most = w - talk_room() - WIDE - edge;
    bool roomy = w - talk_room() - right >= left;
    double x = roomy ? fmax(fmin(right + apart, most), first) : fmax(fmin(left - apart - WIDE, most), first), under = low_frame().size.height;
    double floor_ = h - edge - (under > 1 ? under + 20 : 0), y = fmax(fmin((y0 + tall / 2) * h - high / 2, floor_ - high), 14);
    // Something that moves has its way beside it, and that should stay in sight as well.
    if (steps()) {
        double other = roomy ? fmax(fmin(left - apart - WIDE, most), edge) : fmin(right + apart, most), least = 1e9, best = x, all[] = {x, other, most, fmin(fmax(72, tools_room() + 8), most)};
        for (int i = 0; i < 4; i++) {
            graphene_rect_t here = GRAPHENE_RECT_INIT(all[i] - 10, y - 10, WIDE + 20, high + 20), thing = GRAPHENE_RECT_INIT(left, y0 * h, right - left, tall * h);
            double bad = i * 0.5 + 30 * both(here, thing) / fmax((right - left) * tall * h, 1);
            for (int k = 0; k < steps(); k++) if (graphene_rect_contains_point(&here, &GRAPHENE_POINT_INIT(way.f[1 + k * 2] * w, way.f[2 + k * 2] * h))) bad += k < stops() ? 8 : 1;
            if (bad < least) least = bad, best = all[i];
        }
        x = best;
    }
    put_at(round(x), round(y));
}

void make_way(void) {
    if (!shown(card)) return;
    fit_card();
    int w = gtk_widget_get_width(over), h = gtk_widget_get_height(over), most = w - talk_room() - 16 - WIDE;
    if (card_x > most) put_at(MAX(most, 16), card_y);
    // And above what is at the bottom, which may have become taller.
    graphene_rect_t l = low_frame();
    int floor_ = h - 36 - l.size.height - tall_of(card);
    bool beside = l.size.height < 1 || l.origin.x + l.size.width < card_x || l.origin.x > card_x + WIDE;
    if (!beside && card_y > floor_) put_at(card_x, MAX(floor_, 14));
}

// Everything on it comes as JSON. Nothing takes it away.
static void read_card(Note *n) {
    J *d = n->d;
    set_touching(d || n->x > 0.5);
    if (!d) {
        if (more) gtk_menu_button_popdown(GTK_MENU_BUTTON(more));
        if (in_hand(card)) to_picture();
        present(card, false);
        return;
    }
    fold_question();
    put_controls_aside();
    // Another thing, or other rows, make another card. Otherwise only the values change, under the finger that is on them.
    GString *what = g_string_new(NULL);
    g_string_append_printf(what, "%s %d %d", text_in(d, "title"), yes_in(d, "open"), yes_in(d, "moves"));
    J *b = in(d, "balls"), *rows = in(d, "rows");
    for (int i = 0; i < many(b); i++) g_string_append_printf(what, " %g%d", number_in(nth(b, i), "id"), yes_in(nth(b, i), "on"));
    for (int i = 0; i < many(rows); i++) {
        J *r = nth(rows, i);
        g_string_append_printf(what, " %s%s%d", text_in(r, "name"), text_in(r, "less"), many(in(r, "items")));
    }
    g_string_append_printf(what, " %s %d", text_in(d, "tools"), many(in(d, "holds")));
    bool out = shown(card);
    // Who types goes on typing, also when the card is another one.
    int typed_in = 0, caret = 0;
    char *half = NULL, *start = g_strconcat(text_in(d, "title"), " ", NULL);
    for (int i = WORDS_ROW; i < WORDS_END; i++) if (controls[i] && in_hand(controls[i]) && built && g_str_has_prefix(built, start)) {
        GtkTextBuffer *t = gtk_text_view_get_buffer(GTK_TEXT_VIEW(controls[i]));
        typed_in = i, half = written(controls[i]);
        g_object_get(t, "cursor-position", &caret, NULL);
    }
    g_free(start);
    J *old = latest;
    latest = d, n->d = NULL;
    if (!built || strcmp(what->str, built)) {
        g_free(built);
        built = g_strdup(what->str);
        memset(controls, 0, sizeof controls), memset(sayings, 0, sizeof sayings);
        bool here = in_hand(card);
        // What is taken away has nothing more to say.
        quiet = true;
        if (here) to_picture();
        empty(inner);
        quiet = false;
        gtk_box_append(GTK_BOX(inner), contents(d));
    } else typed_in = 0;
    g_string_free(what, TRUE);
    fill(d);
    free_json(old);
    fit_card();
    double w = gtk_widget_get_width(over), h = gtk_widget_get_height(over);
    graphene_rect_t thing = GRAPHENE_RECT_INIT(n->x * w, n->y * h, n->w * w, n->h * h);
    if (!out || both(thing, GRAPHENE_RECT_INIT(card_x, card_y, WIDE, tall_of(card))) > 0.25 * thing.size.width * thing.size.height) put_beside(n->x, n->y, n->w, n->h);
    else put_at(card_x, MAX(MIN(card_y, h - 16 - tall_of(card)), 14));
    present(card, true);
    make_way();
    GtkWidget *first = controls[typed_in ? typed_in : WORDS_ROW];
    if (first && GTK_IS_TEXT_VIEW(first) && (typed_in || yes_in(d, "write"))) {
        if (typed_in) write_words(first, half);
        gtk_widget_grab_focus(first);
        GtkTextBuffer *t = gtk_text_view_get_buffer(GTK_TEXT_VIEW(first));
        GtkTextIter a, z;
        gtk_text_buffer_get_bounds(t, &a, &z);
        if (typed_in) gtk_text_buffer_get_iter_at_offset(t, &a, caret), z = a;
        gtk_text_buffer_select_range(t, &z, &a);
    }
    g_free(half);
}
void kiln_window_card(const uint8_t *json, size_t n, float x, float y, float wide, float tall) {
    Note *q = note_with(json, n);
    if (q) q->x = x, q->y = y, q->w = wide, q->h = tall;
    later(read_card, q);
}

// What a ball looks like, as RGBA.
static void read_ball(Note *n) {
    if (!n->photo) return;
    g_hash_table_insert(pictures, GINT_TO_POINTER(n->a), n->photo);
    for (guint i = 0; i < balls->len; i++) if (GPOINTER_TO_UINT(g_object_get_data(balls->pdata[i], "id")) == n->a) gtk_picture_set_paintable(balls->pdata[i], GDK_PAINTABLE(n->photo));
    n->photo = NULL;
}
void kiln_window_ball(uint32_t which, const uint8_t *rgba, size_t n, uint32_t w, uint32_t h) {
    Note *q = note_of(NULL, 0);
    if (q) q->a = which, q->photo = photo_of(rgba, n, w, h);
    later(read_ball, q);
}

void build_touch(void) {
    pictures = g_hash_table_new_full(g_direct_hash, g_direct_equal, NULL, g_object_unref);
    balls = g_ptr_array_new();
    look(".thing-title { font-size: 1.5em; font-weight: 800; }"
         "button.snug { padding: 0 8px; }"
         "button.ball { padding: 4px; min-width: 30px; min-height: 30px; border-radius: 999px; }"
         "button.ball picture { border-radius: 999px; background: alpha(currentColor, 0.12); }"
         "button.ball.on, button.ball.on:hover { background: none; box-shadow: inset 0 0 0 2.5px currentColor; color: inherit; }"
         "menubutton.small-menu > button { min-width: 22px; min-height: 22px; padding: 0; border-radius: 999px; }");
    marks = g_object_new(marks_get_type(), NULL);
    gtk_overlay_add_overlay(GTK_OVERLAY(over), marks);
    gtk_widget_insert_after(marks, over, canvas);
    inner = column(0, NULL);
    roll = gtk_scrolled_window_new();
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(roll), GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC);
    gtk_scrolled_window_set_propagate_natural_height(GTK_SCROLLED_WINDOW(roll), TRUE);
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(roll), exactly(inner, WIDE));
    card = floating(roll, NULL);
    gtk_widget_set_overflow(card, GTK_OVERFLOW_HIDDEN);
    place(card, GTK_ALIGN_START, GTK_ALIGN_START);
    gtk_widget_set_visible(card, FALSE);
    gtk_overlay_add_overlay(GTK_OVERLAY(over), card);
}
#endif
