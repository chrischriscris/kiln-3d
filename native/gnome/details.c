// Every detail: what is in the scene on the left, and all that can be set about one of it on the right. The rows come from
// Blood with their names, values and choices. This only knows which control each kind of them gets.
#include "gnome.h"
#if HAS_GTK

enum { SIDE = 216, WIDE = 340, THREE = 184, ONE = 124, EDGE = 14 };
static GtkWidget *left, *right, *search, *rows, *things;
static GtkStringList *names;
static GtkSingleSelection *which;
static bool open_;
// What Blood said last, and what of it there is a row for: a chapter, or one of its settings.
static J *latest;
typedef struct { J *d; bool head, unfolded; } Shown;
static GArray *shown_;
static char *subject;
static GHashTable *unfolded, *sights;

bool details_open(void) { return open_; }
int details_left(void) { return open_ && shown(left) ? SIDE + 10 : 0; }
int details_right(void) { return open_ ? WIDE + 10 : 0; }

enum { TYPED, NUDGED, LEFT_OUT, AS_COMMAND, OVER_TIME };
static void set(const char *key, int how, const char *s, double steps, bool stays) {
    char *both = g_strdup_printf("%s\n%s", key, s);
    told((Deed){FIELD, how, steps, 0, 0, stays}, both);
    g_free(both);
}
// Settings that hands have set, by key.
static bool is_held(const char *key) {
    J *all = in(latest, "held");
    for (int i = 0; i < many(all); i++) if (!strcmp(text(nth(all, i)), key)) return true;
    return false;
}

// ---- One setting.

typedef struct { J *d; GtkWidget *w, *name, *unit, *hand, *pits[3], *choice, *flip, *well; int count; bool held; } Line;
static bool sliding;
static void refill(bool top);

static bool slides(Line *l) {
    const char *kind = text_in(l->d, "kind"), *v = text_in(l->d, "value");
    if (yes_in(l->d, "moves")) return false;
    // What can be one number or several slides while it is one.
    char *end;
    g_ascii_strtod(v, &end);
    return !strcmp(kind, "number") || (!strcmp(kind, "any") && *v && !*end);
}
// The rows may be other ones when the hand lets go, as when a material gets a copy.
static char *sliding_key;
static bool going;
static void slide_begins(GtkGestureDrag *g, double x, double y, Line *l) {
    to_picture();
    going = false, sliding = slides(l);
    if (!sliding) return;
    g_free(sliding_key);
    sliding_key = g_strdup(text_in(l->d, "key"));
}
static void slide_goes(GtkGestureDrag *g, double dx, double dy, Line *l) {
    going |= fabs(dx) >= 3;
    if (sliding && going) set(sliding_key, NUDGED, "", dx, false);
}
static void slide_ends(GtkGestureDrag *g, double dx, double dy, Line *l) {
    if (sliding && going) set(sliding_key, NUDGED, "", dx, true);
    if (sliding) sliding = false, refill(false);
}

static void typed(GtkWidget *f, gpointer line) {
    Line *l = line;
    GString *all = g_string_new(NULL);
    for (int i = 0; i < l->count; i++) g_string_append_printf(all, "%s%s", i ? "\t" : "", gtk_editable_get_text(GTK_EDITABLE(l->pits[i])));
    g_object_set_data_full(G_OBJECT(f), "was", g_strdup(gtk_editable_get_text(GTK_EDITABLE(f))), g_free);
    set(text_in(l->d, "key"), TYPED, all->str, 0, true);
    g_string_free(all, TRUE);
}
static void chose(GtkDropDown *d, GParamSpec *_, Line *l) { if (!quiet) set(text_in(l->d, "key"), TYPED, text(nth(in(l->d, "choices"), gtk_drop_down_get_selected(d))), 0, true); }
static void flipped(GtkSwitch *s, GParamSpec *_, Line *l) { if (!quiet) set(text_in(l->d, "key"), TYPED, gtk_switch_get_active(s) ? "true" : "false", 0, true); }
static void coloured(GtkColorDialogButton *w, GParamSpec *_, Line *l) {
    if (quiet) return;
    const GdkRGBA *c = gtk_color_dialog_button_get_rgba(w);
    int v[3];
    for (int i = 0; i < 3; i++) v[i] = lround(CLAMP((&c->red)[i], 0, 1) * 255);
    char *s = g_strdup_printf("#%02x%02x%02x", v[0], v[1], v[2]);
    set(text_in(l->d, "key"), TYPED, s, 0, true);
    g_free(s);
}

// What one can do with a setting. All rows have the same actions, for the one that was asked last.
static char *asked;
static GSimpleActionGroup *options;
static void option(GSimpleAction *a, GVariant *_, gpointer __) {
    const char *n = g_action_get_name(G_ACTION(a));
    if (!strcmp(n, "hold")) told((Deed){HOLD, 0, !g_variant_get_boolean(g_action_get_state(G_ACTION(a))), 0, 0, 0}, asked);
    else set(asked, !strcmp(n, "command") ? AS_COMMAND : !strcmp(n, "reset") ? LEFT_OUT : OVER_TIME, "", 0, true);
}
static GSimpleAction *of(const char *name) { return G_SIMPLE_ACTION(g_action_map_lookup_action(G_ACTION_MAP(options), name)); }
static void ask(Line *l, GtkWidget *on, double x, double y) {
    const char *key = text_in(l->d, "key");
    g_free(asked);
    asked = g_strdup(key);
    GMenu *m = g_menu_new();
    g_menu_append(m, "Copy as Command", "one.command"), g_menu_append(m, "Reset", "one.reset"), g_menu_append(m, "Change Over Time", "one.time"), g_menu_append(m, "Set by You", "one.hold");
    g_simple_action_set_enabled(of("reset"), yes_in(l->d, "set") && !yes_in(l->d, "needed"));
    g_simple_action_set_enabled(of("time"), !yes_in(l->d, "moves") && !g_str_has_prefix(key, "[\"animate\""));
    g_simple_action_set_state(of("hold"), g_variant_new_boolean(is_held(key)));
    menu_at(on, m, x, y);
    g_object_unref(m);
}
static void more(GtkButton *b, Line *l) { ask(l, GTK_WIDGET(b), -1, 0); }
static void right_press(GtkGestureClick *g, int n, double x, double y, gpointer l) { ask(l, ((Line *)l)->w, x, y); }

static Line *new_line(const char *kind) {
    Line *l = g_malloc0(sizeof(Line));
    bool three = !strcmp(kind, "three"), two = !strcmp(kind, "two");
    GtkWidget *v;
    int wide = 0;
    if (!strcmp(kind, "choice")) v = l->choice = choice(NULL, G_CALLBACK(chose), l), wide = ONE;
    else if (!strcmp(kind, "switch") || !strcmp(kind, "part")) {
        v = l->flip = gtk_switch_new();
        ON(v, "notify::active", flipped, l);
        gtk_widget_set_focus_on_click(v, FALSE);
    } else if (!strcmp(kind, "color")) {
        GtkColorDialog *d = gtk_color_dialog_new();
        gtk_color_dialog_set_with_alpha(d, FALSE);
        v = l->well = gtk_color_dialog_button_new(d);
        gtk_widget_set_size_request(v, 46, 24);
        ON(v, "notify::rgba", coloured, l);
    } else {
        l->count = three ? 3 : two ? 2 : 1;
        v = row(4, NULL);
        gtk_box_set_homogeneous(GTK_BOX(v), TRUE);
        for (int i = 0; i < l->count; i++) {
            GtkWidget *f = l->pits[i] = field("", typed, l);
            gtk_widget_add_css_class(f, "number");
            gtk_editable_set_alignment(GTK_EDITABLE(f), 1);
            gtk_widget_set_hexpand(f, TRUE);
            gtk_box_append(GTK_BOX(v), f);
        }
        wide = l->count > 1 || !strcmp(kind, "text") ? THREE : ONE;
    }
    if (wide) v = exactly(v, wide);
    gtk_widget_set_valign(v, GTK_ALIGN_CENTER);
    l->name = words("", NULL), l->unit = words("", "soft"), l->hand = image("held", 11);
    gtk_widget_add_css_class(l->hand, "soft");
    gtk_widget_set_tooltip_text(l->hand, "Set by you");
    gtk_label_set_ellipsize(GTK_LABEL(l->unit), PANGO_ELLIPSIZE_NONE);
    GtkWidget *dots = tool("more", "More", G_CALLBACK(more), l), *name = row(4, l->name, l->unit, l->hand, NULL);
    gtk_widget_add_css_class(dots, "small-tool"), gtk_widget_add_css_class(dots, "dots"), gtk_widget_add_css_class(dots, "soft");
    gtk_widget_set_valign(dots, GTK_ALIGN_CENTER);
    gtk_widget_set_hexpand(name, TRUE);
    GtkGesture *g = gtk_gesture_drag_new();
    ON(g, "drag-begin", slide_begins, l), ON(g, "drag-update", slide_goes, l), ON(g, "drag-end", slide_ends, l);
    gtk_widget_add_controller(name, GTK_EVENT_CONTROLLER(g));
    g_object_set_data(G_OBJECT(l->name), "grip", name);
    l->w = row(3, name, dots, v, NULL);
    gtk_widget_set_size_request(l->w, -1, 32);
    room(l->w, EDGE, 0);
    gtk_widget_add_css_class(l->w, "line");
    on_right(l->w, right_press, l);
    g_object_set_data_full(G_OBJECT(l->w), "line", l, g_free);
    return l;
}

static void fill(Line *l, J *d, bool fresh) {
    bool held = is_held(text_in(d, "key")), same = !fresh && same_json(l->d, d) && held == l->held;
    l->d = d, l->held = held;
    if (same) return;
    const char *name = text_in(d, "name"), *unit = text_in(d, "unit"), *help = text_in(d, "help"), *value = text_in(d, "value"), *kind = text_in(d, "kind");
    bool fixed = yes_in(d, "moves"), was = quiet, turn = !strcmp(unit, "°");
    quiet = true;
    gtk_label_set_text(GTK_LABEL(l->name), name);
    // Next to three numbers there is no room for what they are in.
    gtk_label_set_text(GTK_LABEL(l->unit), l->count > 1 && !turn ? unit : "");
    gtk_widget_set_visible(l->unit, l->count > 1 && *unit && !turn);
    gtk_widget_set_visible(l->hand, held);
    (yes_in(d, "set") ? gtk_widget_remove_css_class : gtk_widget_add_css_class)(l->w, "unset-line");
    char *tip = fixed ? g_strdup("Changes over time. Its keys are under Movement.") : *help ? g_strdup_printf("%s\n%s", name, help) : g_strdup(name);
    gtk_widget_set_tooltip_text(l->name, tip);
    g_free(tip);
    gtk_widget_set_cursor_from_name(g_object_get_data(G_OBJECT(l->name), "grip"), slides(l) ? "ew-resize" : NULL);
    char **all = g_strsplit(value, l->count > 1 ? "\t" : "\1", -1);
    int have = g_strv_length(all);
    bool number = l->count > 1 || !strcmp(kind, "number");
    static const char *const sides[] = {"x", "y", "z"};
    for (int i = 0; i < l->count; i++) {
        const char *one = i < have ? all[i] : "";
        char *s = number && *one && turn ? g_strconcat(one, unit, NULL) : l->count == 1 && number && *one && *unit ? g_strdup_printf("%s %s", one, unit) : g_strdup(one);
        GtkWidget *f = l->pits[i];
        set_field(f, s);
        gtk_entry_set_placeholder_text(GTK_ENTRY(f), l->count > 1 ? sides[i] : "Not set");
        gtk_widget_set_sensitive(f, !fixed);
        gtk_widget_set_tooltip_text(f, *s ? s : NULL);
        char *full = l->count > 1 ? g_strdup_printf("%s %s", name, sides[i]) : g_strdup(name);
        gtk_accessible_update_property(GTK_ACCESSIBLE(f), GTK_ACCESSIBLE_PROPERTY_LABEL, full, -1);
        g_free(full), g_free(s);
    }
    g_strfreev(all);
    if (l->choice) {
        set_choices(l->choice, in(d, "labels"));
        J *c = in(d, "choices");
        guint at = GTK_INVALID_LIST_POSITION;
        for (int i = 0; i < many(c); i++) if (!strcmp(text(nth(c, i)), value)) at = i;
        gtk_drop_down_set_selected(GTK_DROP_DOWN(l->choice), at);
    }
    if (l->flip) gtk_switch_set_active(GTK_SWITCH(l->flip), !strcmp(value, "true"));
    if (l->well) {
        GdkRGBA c = colour_of(value);
        if (strlen(value) == 7) gtk_color_dialog_button_set_rgba(GTK_COLOR_DIALOG_BUTTON(l->well), &c);
        gtk_widget_set_opacity(l->well, *value ? 1 : 0.4);
    }
    GtkWidget *w = l->choice ? l->choice : l->flip ? l->flip : l->well;
    if (w) {
        gtk_widget_set_sensitive(w, !fixed);
        gtk_accessible_update_property(GTK_ACCESSIBLE(w), GTK_ACCESSIBLE_PROPERTY_LABEL, name, -1);
    }
    quiet = was;
}

// ---- The rows.

static void fold(GtkButton *b, gpointer _) {
    const char *name = g_object_get_data(G_OBJECT(b), "name");
    for (guint i = 0; i < shown_->len; i++) {
        Shown *s = &g_array_index(shown_, Shown, i);
        if (s->head && !strcmp(text_in(s->d, "name"), name)) g_hash_table_insert(unfolded, g_strdup(name), GINT_TO_POINTER(s->unfolded ? 1 : 2));
    }
    refill(false);
}
static GtkWidget *new_heading(void) {
    GtkWidget *name = words("", "heading"), *arrow = image("open", 10), *b = gtk_button_new(), *about = words("", "soft small"), *r = row(10, b, gap(), about, NULL);
    gtk_button_set_child(GTK_BUTTON(b), row(4, name, arrow, NULL));
    gtk_widget_add_css_class(b, "flat"), gtk_widget_add_css_class(b, "plain-words");
    gtk_widget_set_focus_on_click(b, FALSE);
    ON(b, "clicked", fold, NULL);
    room(r, EDGE, 0);
    gtk_widget_set_margin_top(r, 10), gtk_widget_set_margin_bottom(r, 3);
    g_object_set_data(G_OBJECT(r), "name", name), g_object_set_data(G_OBJECT(r), "arrow", arrow), g_object_set_data(G_OBJECT(r), "about", about), g_object_set_data(G_OBJECT(r), "button", b);
    return r;
}
static void head(GtkWidget *r, Shown *s) {
    const char *name = text_in(s->d, "name");
    GObject *o = G_OBJECT(r);
    gtk_label_set_text(g_object_get_data(o, "name"), name);
    gtk_image_set_from_paintable(g_object_get_data(o, "arrow"), sign(s->unfolded ? "open" : "closed"));
    gtk_label_set_text(g_object_get_data(o, "about"), text_in(s->d, "about"));
    gtk_widget_set_tooltip_text(g_object_get_data(o, "about"), text_in(s->d, "about"));
    g_object_set_data_full(g_object_get_data(o, "button"), "name", g_strdup(name), g_free);
}

static bool has_all(char **some, const char *a, const char *b) {
    for (; *some; some++) if (**some && !strstr(a, *some) && !strstr(b, *some)) return false;
    return true;
}
// The rows for what is open, or for what someone looks for.
static GArray *wanted(void) {
    GArray *out = g_array_new(FALSE, TRUE, sizeof(Shown));
    char *typed_ = g_utf8_strdown(gtk_editable_get_text(GTK_EDITABLE(search)), -1), **some = g_strsplit_set(g_strstrip(typed_), " \t", -1);
    bool looks = *typed_;
    J *all = in(latest, "chapters");
    for (int i = 0; i < many(all); i++) {
        J *c = nth(all, i), *r = in(c, "rows");
        const char *name = text_in(c, "name");
        if (!looks && yes_in(c, "elsewhere")) continue;
        int own = GPOINTER_TO_INT(g_hash_table_lookup(unfolded, name));
        Shown h = {c, true, looks || (own ? own == 2 : yes_in(c, "open"))};
        guint at = out->len;
        g_array_append_val(out, h);
        char *both = g_strdup_printf("%s %s ", name, text_in(c, "about")), *about = g_utf8_strdown(both, -1);
        int n = 0;
        for (int k = 0; k < many(r); k++) if (!looks || has_all(some, text_in(nth(r, k), "find"), about)) {
            Shown one = {nth(r, k)};
            n++;
            if (h.unfolded) g_array_append_val(out, one);
        }
        g_free(both), g_free(about);
        if (!n) g_array_set_size(out, at);
    }
    g_strfreev(some), g_free(typed_);
    return out;
}

static void refill(bool top) {
    GArray *was = shown_, *now = wanted();
    // Only the kind counts while a hand is on one of them.
    bool same = was && now->len == was->len && gtk_widget_get_first_child(rows);
    GtkWidget *w = gtk_widget_get_first_child(rows);
    for (guint i = 0; same && i < now->len; i++, w = gtk_widget_get_next_sibling(w)) {
        Shown *a = &g_array_index(now, Shown, i);
        const char *about = w ? g_object_get_data(G_OBJECT(w), "is") : NULL;
        char *is = g_strdup_printf("%d%s%s", a->head, text_in(a->d, "kind"), sliding ? "" : text_in(a->d, a->head ? "name" : "key"));
        same = about && (sliding ? g_str_has_prefix(about, is) : !strcmp(about, is));
        g_free(is);
    }
    shown_ = now;
    if (was) g_array_free(was, TRUE);
    if (!same) {
        quiet = true;
        if (in_hand(rows)) to_picture();
        empty(rows);
        quiet = false;
    }
    w = gtk_widget_get_first_child(rows);
    for (guint i = 0; i < now->len; i++) {
        Shown *s = &g_array_index(now, Shown, i);
        if (!same) {
            w = s->head ? new_heading() : new_line(text_in(s->d, "kind"))->w;
            g_object_set_data_full(G_OBJECT(w), "is", g_strdup_printf("%d%s%s", s->head, text_in(s->d, "kind"), text_in(s->d, s->head ? "name" : "key")), g_free);
            gtk_box_append(GTK_BOX(rows), w);
        }
        if (s->head) head(w, s);
        else fill(g_object_get_data(G_OBJECT(w), "line"), s->d, !same);
        w = gtk_widget_get_next_sibling(w);
    }
    if (!now->len && *gtk_editable_get_text(GTK_EDITABLE(search))) {
        char *s = g_strdup_printf("No setting called “%s”", gtk_editable_get_text(GTK_EDITABLE(search)));
        empty(rows);
        w = words(s, "heading");
        room(w, EDGE, 10);
        gtk_box_append(GTK_BOX(rows), w);
        g_free(s);
    }
    GtkWidget *s = gtk_widget_get_ancestor(rows, GTK_TYPE_SCROLLED_WINDOW);
    if (top) gtk_adjustment_set_value(gtk_scrolled_window_get_vadjustment(GTK_SCROLLED_WINDOW(s)), 0);
}

// ---- The list of things. Only as many rows as fit are there, however long it is.

typedef struct { GtkWidget *w, *photo, *sign, *name, *about; } Thing;
static GPtrArray *bound;
static void put(GtkListItem *i) {
    J *d = nth(in(latest, "things"), gtk_list_item_get_position(i));
    Thing *t = g_object_get_data(G_OBJECT(i), "thing");
    if (!d || !t) return;
    static const char *const signs[][2] = {{"thing", "box"}, {"sun", "sun"}, {"light", "light"}, {"camera", "camera"}, {"sky", "sky"}, {"picture", "picture"}, {"look", "look"}, {"sound", "sound"}, {"shot", "film"}, {"title", "text"}};
    const char *name = "box";
    for (size_t k = 0; k < G_N_ELEMENTS(signs); k++) if (!strcmp(signs[k][0], text_in(d, "sign"))) name = signs[k][1];
    GdkTexture *p = strcmp(text_in(d, "sign"), "shot") ? g_hash_table_lookup(sights, text_in(d, "key")) : shot_photo(text_in(d, "name"));
    set_photo(t->photo, p);
    gtk_image_set_from_paintable(GTK_IMAGE(t->sign), sign(name));
    gtk_widget_set_visible(t->sign, !p);
    gtk_label_set_text(GTK_LABEL(t->name), text_in(d, "name")), gtk_label_set_text(GTK_LABEL(t->about), text_in(d, "about"));
    gtk_widget_set_tooltip_text(t->w, text_in(d, "name"));
}
static void set_up(GtkListItemFactory *_, GtkListItem *i, gpointer __) {
    Thing *t = g_malloc0(sizeof(Thing));
    t->photo = photo_view(10, 0), t->sign = image("box", 18), t->name = words("", "heading"), t->about = words("", "soft small");
    gtk_widget_set_size_request(t->photo, 40, 40);
    place(t->sign, GTK_ALIGN_CENTER, GTK_ALIGN_CENTER);
    gtk_widget_add_css_class(t->sign, "soft");
    GtkWidget *o = gtk_overlay_new(), *c = column(1, t->name, t->about, NULL);
    gtk_overlay_set_child(GTK_OVERLAY(o), t->photo), gtk_overlay_add_overlay(GTK_OVERLAY(o), t->sign);
    gtk_widget_set_valign(o, GTK_ALIGN_CENTER), gtk_widget_set_valign(c, GTK_ALIGN_CENTER);
    t->w = row(10, o, c, NULL);
    gtk_widget_set_size_request(t->w, -1, 52);
    g_object_set_data_full(G_OBJECT(i), "thing", t, g_free);
    gtk_list_item_set_child(i, t->w);
}
static void bind(GtkListItemFactory *_, GtkListItem *i, gpointer __) { g_ptr_array_add(bound, i), put(i); }
static void unbind(GtkListItemFactory *_, GtkListItem *i, gpointer __) { g_ptr_array_remove(bound, i); }
static void put_all(void) { for (guint i = 0; i < bound->len; i++) put(bound->pdata[i]); }
static void other_thing(GtkSingleSelection *s, GParamSpec *_, gpointer __) {
    J *d = nth(in(latest, "things"), gtk_single_selection_get_selected(s));
    if (!quiet && d) said(SUBJECT, text_in(d, "key"), 0, 0, 0);
}

// {"title", "key": of what it is about, "things": [{"key", "name", "about", "sign", "on"}], "chapters": [{"name", "about",
// "open", "elsewhere", "rows": [{"key", "name", "kind", "value", "unit", "help", "set", "needed", "moves", "find"}]}]}
static void read_details(Note *n) {
    J *d = n->d, *old = latest;
    if (!d) return;
    n->d = NULL;
    bool other = g_strcmp0(subject, text_in(d, "key"));
    g_free(subject);
    subject = g_strdup(text_in(d, "key"));
    latest = d;
    J *now = in(d, "things"), *was = in(old, "things");
    if (!same_json(now, was)) {
        bool same = many(now) == many(was);
        for (int i = 0; same && i < many(now); i++) same = !strcmp(text_in(nth(now, i), "key"), text_in(nth(was, i), "key"));
        quiet = true;
        if (!same) {
            const char **all = g_malloc0((many(now) + 1) * sizeof *all);
            for (int i = 0; i < many(now); i++) all[i] = text_in(nth(now, i), "name");
            gtk_string_list_splice(names, 0, g_list_model_get_n_items(G_LIST_MODEL(names)), all);
            g_free(all);
        }
        for (int i = 0; i < many(now); i++) if (yes_in(nth(now, i), "on")) {
            gtk_single_selection_set_selected(which, i);
            if (other || !same) gtk_list_view_scroll_to(GTK_LIST_VIEW(things), i, GTK_LIST_SCROLL_NONE, NULL);
        }
        put_all();
        quiet = false;
    }
    refill(other);
    free_json(old);
}
void kiln_window_details(const uint8_t *json, size_t n) { later(read_details, note_with(json, n)); }

void renew_things(void) { if (open_) put_all(); }

// Where each thing is in the picture, in the order of the list.
static void read_sights(Note *n) {
    if (!open_) return;
    J *all = in(latest, "things");
    g_hash_table_remove_all(sights);
    for (size_t i = 0; i < n->n / 4 && i < (size_t)many(all); i++) if (n->f[i * 4 + 2] > 0) {
        GdkTexture *t = part_of_picture(n->f[i * 4], n->f[i * 4 + 1], n->f[i * 4 + 2], n->f[i * 4 + 3], 40);
        if (t) g_hash_table_insert(sights, g_strdup(text_in(nth(all, i), "key")), t);
    }
    put_all();
}
void kiln_window_sights(const float *places, size_t n) { later(read_sights, note_of(places, n)); }

// ---- Opening it.

// Where there is little room, the picture needs it more than the list does.
void fit_details(void) {
    present(left, open_ && gtk_widget_get_width(over) >= 760);
    make_room();
}
void toggle_details(void) {
    open_ = !open_;
    if (open_ && talk_open()) toggle_talk();
    present(right, open_);
    hide_tools(open_);
    if (open_) hide_shelf();
    fit_details();
    happened(DETAILS, open_, 0, 0, 0);
    to_picture();
}
void find_setting(void) {
    if (!open_) toggle_details();
    gtk_widget_grab_focus(search);
}
static void looks_for(GtkSearchEntry *_, gpointer __) { if (latest) refill(true); }
static void stops(GtkSearchEntry *_, gpointer __) {
    if (*gtk_editable_get_text(GTK_EDITABLE(search))) gtk_editable_set_text(GTK_EDITABLE(search), "");
    else to_picture();
}

static GtkWidget *scroller(GtkWidget *in_) {
    GtkWidget *s = gtk_scrolled_window_new();
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(s), GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC);
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(s), in_);
    gtk_widget_set_vexpand(s, TRUE);
    return s;
}
void build_details(void) {
    unfolded = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, NULL);
    sights = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, g_object_unref);
    bound = g_ptr_array_new();
    look(".line { border-radius: 8px; } .unset-line > box > label { opacity: 0.62; } .unset-line entry { color: alpha(currentColor, 0.62); }"
         ".line .dots { opacity: 0; } .line:hover .dots, .line .dots:focus-visible { opacity: 1; }"
         ".things, .things row { background: none; } .things row { border-radius: 14px; margin: 1px 6px; padding: 0 7px; }"
         ".things row:hover { background: alpha(currentColor, 0.05); } .things row:selected { background: alpha(currentColor, 0.12); color: inherit; }"
         ".panel { border-radius: 22px; }");
    options = g_simple_action_group_new();
    static const char *const all[] = {"command", "reset", "time", "hold"};
    for (int i = 0; i < 4; i++) {
        GSimpleAction *a = i == 3 ? g_simple_action_new_stateful(all[i], NULL, g_variant_new_boolean(FALSE)) : g_simple_action_new(all[i], NULL);
        ON(a, "activate", option, NULL);
        g_action_map_add_action(G_ACTION_MAP(options), G_ACTION(a));
    }

    names = gtk_string_list_new(NULL);
    which = gtk_single_selection_new(G_LIST_MODEL(names));
    gtk_single_selection_set_autoselect(which, FALSE);
    ON(which, "notify::selected", other_thing, NULL);
    GtkListItemFactory *f = gtk_signal_list_item_factory_new();
    ON(f, "setup", set_up, NULL), ON(f, "bind", bind, NULL), ON(f, "unbind", unbind, NULL);
    things = gtk_list_view_new(GTK_SELECTION_MODEL(which), f);
    gtk_widget_add_css_class(things, "things");
    gtk_accessible_update_property(GTK_ACCESSIBLE(things), GTK_ACCESSIBLE_PROPERTY_LABEL, "In the scene", -1);
    GtkWidget *list = scroller(things);
    room(list, 0, 8);

    search = gtk_search_entry_new();
    gtk_search_entry_set_placeholder_text(GTK_SEARCH_ENTRY(search), "Find any setting");
    ON(search, "search-changed", looks_for, NULL), ON(search, "stop-search", stops, NULL);
    room(search, 12, 0);
    gtk_widget_set_margin_top(search, 12);
    rows = column(0, NULL);
    gtk_widget_set_margin_bottom(rows, 12);
    GtkWidget *in_ = column(4, search, scroller(rows), NULL);
    gtk_widget_add_css_class(in_, "details");
    gtk_widget_insert_action_group(in_, "one", G_ACTION_GROUP(options));
    left = floating(exactly(list, SIDE), "panel"), right = floating(exactly(in_, WIDE), "panel");
    for (int i = 0; i < 2; i++) {
        GtkWidget *w = i ? right : left;
        place(w, i ? GTK_ALIGN_END : GTK_ALIGN_START, GTK_ALIGN_FILL);
        gtk_widget_set_margin_top(w, 10), gtk_widget_set_margin_bottom(w, 10);
        gtk_widget_set_margin_start(w, i ? 0 : 10), gtk_widget_set_margin_end(w, i ? 10 : 0);
        gtk_widget_set_overflow(w, GTK_OVERFLOW_HIDDEN);
        gtk_widget_set_visible(w, FALSE);
        gtk_overlay_add_overlay(GTK_OVERLAY(over), w);
    }
}
#endif
