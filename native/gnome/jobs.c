// What Kiln does in the background for this window: a small card for every film and picture, with its last frame. What
// they say is worked out in Blood.
#include "gnome.h"
#if HAS_GTK

enum { WIDE = 292 };
static GtkWidget *pile;
typedef struct { GtkWidget *view, *line, *bar, *photo, *sign; char *state; } Held;
static GHashTable *cards, *frames;
static char *at_work;

const char *who_works(void) { return at_work; }

static void stop(GtkButton *_, gpointer id) { said_of(JOB, 0, id); }
static void go(GtkButton *_, gpointer id) { said_of(JOB, 1, id); }
static void forget(GtkButton *_, gpointer id) { said_of(JOB, 2, id); }
static void open_file(GtkButton *_, gpointer path) {
    GFile *f = g_file_new_for_path(path);
    GtkFileLauncher *l = gtk_file_launcher_new(f);
    gtk_file_launcher_launch(l, GTK_WINDOW(window), NULL, NULL, NULL);
    g_object_unref(l), g_object_unref(f);
}
static void find(GtkButton *_, gpointer path) {
    GFile *f = g_file_new_for_path(path);
    GtkFileLauncher *l = gtk_file_launcher_new(f);
    gtk_file_launcher_open_containing_folder(l, GTK_WINDOW(window), NULL, NULL, NULL);
    g_object_unref(l), g_object_unref(f);
}
// The tools are in the middle of the left side. The list of every detail takes their place.
void place_jobs(void) {
    if (pile) gtk_widget_set_margin_start(pile, details_open() ? 10 + details_left() : 10 + 72 * (int)MAX(g_hash_table_size(cards), 1) > gtk_widget_get_height(over) / 2 - 165 ? tools_room() + 10 : 10);
}

// The words that go along with a button live as long as it does.
static GtkWidget *small(const char *name, const char *what, void (*f)(GtkButton *, gpointer), const char *of) {
    char *own = g_strdup(of);
    GtkWidget *b = tool(name, what, G_CALLBACK(f), own);
    g_object_set_data_full(G_OBJECT(b), "of", own, g_free);
    gtk_widget_add_css_class(b, "small-tool"), gtk_widget_add_css_class(b, "soft");
    gtk_image_set_pixel_size(GTK_IMAGE(gtk_button_get_child(GTK_BUTTON(b))), 13);
    gtk_widget_set_valign(b, GTK_ALIGN_CENTER);
    return b;
}
static GtkWidget *inside(J *d, Held *h) {
    const char *state = text_in(d, "state"), *k = text_in(d, "id"), *out = text_in(d, "out"), *kind = text_in(d, "kind"), *called = text_in(d, "name");
    bool active = !strcmp(state, "working") || !strcmp(state, "waiting"), done = !strcmp(state, "done");
    // Its last frame, or a sign until there is one. A press opens the file once it is done.
    GtkWidget *b = small("play", "", open_file, out), *o = gtk_overlay_new();
    h->photo = photo_view(9, 0), h->sign = image(!strcmp(kind, "film") ? "film" : !strcmp(kind, "sprites") ? "sheet" : "picture", 18);
    gtk_widget_add_css_class(h->sign, "soft");
    place(h->sign, GTK_ALIGN_CENTER, GTK_ALIGN_CENTER);
    gtk_widget_set_size_request(h->photo, 76, 48);
    GdkTexture *t = g_hash_table_lookup(frames, k);
    set_photo(h->photo, t), gtk_widget_set_visible(h->sign, !t);
    gtk_overlay_set_child(GTK_OVERLAY(o), h->photo), gtk_overlay_add_overlay(GTK_OVERLAY(o), h->sign);
    gtk_button_set_child(GTK_BUTTON(b), o);
    gtk_widget_remove_css_class(b, "small-tool"), gtk_widget_remove_css_class(b, "soft"), gtk_widget_add_css_class(b, "frame-button");
    gtk_widget_set_can_target(b, done), gtk_widget_set_focusable(b, done);
    char *s = g_strconcat(done ? "Open " : "Last frame of ", called, NULL);
    says(b, s);
    g_free(s);
    GtkWidget *name = words(called, "heading"), *middle = column(active ? 4 : 1, name, NULL);
    gtk_label_set_ellipsize(GTK_LABEL(name), PANGO_ELLIPSIZE_MIDDLE);
    h->line = words("", "soft small numeric");
    gtk_label_set_wrap(GTK_LABEL(h->line), TRUE), gtk_label_set_lines(GTK_LABEL(h->line), 3);
    gtk_box_append(GTK_BOX(middle), h->line);
    h->bar = NULL;
    if (active) {
        h->bar = gtk_progress_bar_new();
        gtk_widget_add_css_class(h->bar, "thin");
        gtk_accessible_update_property(GTK_ACCESSIBLE(h->bar), GTK_ACCESSIBLE_PROPERTY_LABEL, "How far it is", -1);
        gtk_box_append(GTK_BOX(middle), h->bar);
    }
    gtk_widget_set_hexpand(middle, TRUE), gtk_widget_set_valign(middle, GTK_ALIGN_CENTER);
    GtkWidget *all = row(0, b, middle, NULL);
    gtk_widget_set_margin_start(middle, 10), gtk_widget_set_margin_end(middle, 6);
    if (active) gtk_box_append(GTK_BOX(all), small("stop", "Stop", stop, k));
    else {
        gtk_box_append(GTK_BOX(all), done ? small("find", "Show in Files", find, out) : small("again", "Go on", go, k));
        gtk_box_append(GTK_BOX(all), small("close", "Dismiss", forget, k));
    }
    room(all, 8, 8);
    g_free(h->state);
    h->state = g_strdup(state);
    return all;
}
static void free_held(gpointer p) {
    Held *h = p;
    if (h->view) gtk_box_remove(GTK_BOX(pile), h->view);
    g_free(h->state), g_free(h);
}

// {"working": who is, or nothing, "jobs": [{"id", "kind", "name", "line", "state", "done": from 0 to 1, "held", "out"}]}
static void read_jobs(Note *n) {
    J *all = in(n->d, "jobs");
    g_free(at_work);
    at_work = *text_in(n->d, "working") ? g_strdup(text_in(n->d, "working")) : NULL;
    if (!pile) return;
    GtkWidget *before = NULL;
    for (int i = 0; i < many(all); i++) {
        J *j = nth(all, i);
        const char *k = text_in(j, "id");
        Held *h = g_hash_table_lookup(cards, k);
        // A card stays the same one while only its numbers change, so that a press on it isn't lost.
        if (!h || strcmp(h->state, text_in(j, "state"))) {
            bool old = h;
            if (!h) g_hash_table_insert(cards, g_strdup(k), h = g_malloc0(sizeof(Held)));
            GtkWidget *was = h->view;
            h->view = floating(exactly(inside(j, h), WIDE), "job");
            gtk_widget_set_halign(h->view, GTK_ALIGN_START);
            gtk_accessible_update_property(GTK_ACCESSIBLE(h->view), GTK_ACCESSIBLE_PROPERTY_LABEL, text_in(j, "name"), -1);
            if (was) gtk_box_remove(GTK_BOX(pile), was);
            gtk_box_insert_child_after(GTK_BOX(pile), h->view, before);
            if (!old) gtk_widget_set_visible(h->view, FALSE), present(h->view, true);
        }
        gtk_label_set_text(GTK_LABEL(h->line), text_in(j, "line"));
        gtk_widget_set_tooltip_text(h->line, text_in(j, "line"));
        if (h->bar) {
            gtk_progress_bar_set_fraction(GTK_PROGRESS_BAR(h->bar), CLAMP(number_in(j, "done"), 0, 1));
            (yes_in(j, "held") ? gtk_widget_add_css_class : gtk_widget_remove_css_class)(h->bar, "held");
        }
        before = h->view;
    }
    GHashTableIter it;
    gpointer k;
    g_hash_table_iter_init(&it, cards);
    while (g_hash_table_iter_next(&it, &k, NULL)) {
        bool here = false;
        for (int i = 0; i < many(all); i++) here |= !strcmp(text_in(nth(all, i), "id"), k);
        if (!here) g_hash_table_remove(frames, k), g_hash_table_iter_remove(&it);
    }
    place_jobs();
}
void kiln_window_jobs(const uint8_t *json, size_t n) { later(read_jobs, note_with(json, n)); }

// The last frame of one of them, as a .png.
static void read_frame(Note *n) {
    if (!n->photo || !frames) return;
    Held *h = g_hash_table_lookup(cards, n->s);
    if (h) set_photo(h->photo, n->photo), gtk_widget_set_visible(h->sign, FALSE);
    g_hash_table_insert(frames, g_strdup(n->s), n->photo);
    n->photo = NULL;
}
void kiln_window_frame(const uint8_t *job, size_t n, const uint8_t *png, size_t len) {
    Note *q = note_of(NULL, 0);
    if (!q) return;
    GBytes *b = g_bytes_new(png, len);
    q->s = text_of(job, n), q->photo = gdk_texture_new_from_bytes(b, NULL);
    g_bytes_unref(b);
    later(read_frame, q);
}

// ---- The computers that can do it.

static GMenu *places;
static GtkWidget *film_button;
static char *chosen;
void choose_place(const char *name) { said_of(COMPUTER, 0, name); }
void remove_place(void) { if (chosen && *chosen) said_of(COMPUTER, 2, chosen); }
static void added(AdwAlertDialog *_, const char *what, gpointer list) {
    if (strcmp(what, "add")) return;
    const char *address = gtk_editable_get_text(g_object_get_data(list, "address")), *name = gtk_editable_get_text(g_object_get_data(list, "name"));
    char *both = g_strdup_printf("%s\n%s", address, name);
    said_of(COMPUTER, 1, both);
    g_free(both);
}
void add_place(void) {
    AdwAlertDialog *a = ADW_ALERT_DIALOG(adw_alert_dialog_new("Add Computer", "Kiln logs in there over SSH, with a key of yours. Everything else it brings along."));
    GtkWidget *l = gtk_list_box_new();
    gtk_list_box_set_selection_mode(GTK_LIST_BOX(l), GTK_SELECTION_NONE);
    gtk_widget_add_css_class(l, "boxed-list");
    for (int i = 0; i < 2; i++) {
        GtkWidget *e = adw_entry_row_new();
        adw_preferences_row_set_title(ADW_PREFERENCES_ROW(e), i ? "Name" : "Address, such as me@192.168.0.7");
        gtk_list_box_append(GTK_LIST_BOX(l), e);
        g_object_set_data(G_OBJECT(l), i ? "name" : "address", e);
    }
    adw_alert_dialog_set_extra_child(a, l);
    adw_alert_dialog_add_responses(a, "cancel", "Cancel", "add", "Add", NULL);
    adw_alert_dialog_set_response_appearance(a, "add", ADW_RESPONSE_SUGGESTED);
    adw_alert_dialog_set_default_response(a, "add"), adw_alert_dialog_set_close_response(a, "cancel");
    ON(a, "response", added, l);
    adw_dialog_present(ADW_DIALOG(a), window);
}

static void fill_places(J *names, const char *now) {
    g_free(chosen);
    chosen = g_strdup(now);
    g_menu_remove_all(places);
    GMenu *who = g_menu_new(), *rest = g_menu_new();
    int n = many(names);
    char *together = n > 1 ? g_strdup("All of Them") : g_strdup_printf("This Computer and %s", text(nth(names, 0)));
    for (int i = -1; i <= n; i++) {
        if (i == n && !n) break;
        const char *is = i < 0 ? "" : i == n ? "all" : text(nth(names, i));
        GMenuItem *m = g_menu_item_new(i < 0 ? "This Computer" : i == n ? together : is, NULL);
        g_menu_item_set_action_and_target(m, "win.on", "s", is);
        g_menu_append_item(who, m);
        g_object_unref(m);
    }
    bool all = !strcmp(now, "all");
    g_menu_append(rest, "Add Computer…", "win.add-computer");
    if (*now && !all) {
        char *s = g_strdup_printf("Remove “%s”", now);
        g_menu_append(rest, s, "win.remove-computer");
        g_free(s);
    }
    g_menu_append_section(places, NULL, G_MENU_MODEL(who)), g_menu_append_section(places, NULL, G_MENU_MODEL(rest));
    g_object_unref(who), g_object_unref(rest);
    place_is(now);
    char *s = *now ? g_strdup_printf("Make Film on %s", all ? together : now) : g_strdup("Make Film");
    says(film_button, s);
    g_free(s), g_free(together);
}
// {"chosen": a name, or nothing for this computer, "computers": [names]}
static void read_computers(Note *n) { if (places) fill_places(in(n->d, "computers"), text_in(n->d, "chosen")); }
void kiln_window_computers(const uint8_t *json, size_t n) { later(read_computers, note_with(json, n)); }

// The menu of computers, which the button that makes films also has.
GMenuModel *places_menu(void) { return g_object_ref(G_MENU_MODEL(places)); }
static void film_menu(GtkGestureClick *_, int n, double x, double y, gpointer b) { menu_at(b, places, x, y); }
void build_places(GtkWidget *film) {
    places = g_menu_new();
    film_button = film;
    on_right(film, film_menu, film);
    fill_places(NULL, "");
}

// Starts the background Kiln that keeps its things in `memory`, unless there is one. It doesn't belong to this process.
void kiln_window_rouse(const uint8_t *program, size_t n, const uint8_t *memory, size_t m) {
    if (!ready) return;
    char *p = text_of(program, n), *where = text_of(memory, m), *args[] = {p, "serve", where, "start", NULL};
    g_spawn_async(NULL, args, NULL, G_SPAWN_STDOUT_TO_DEV_NULL | G_SPAWN_STDERR_TO_DEV_NULL, NULL, NULL, NULL, NULL);
    g_free(p), g_free(where);
}

void build_jobs(void) {
    look(".job { border-radius: 17px; } button.frame-button { padding: 0; border-radius: 9px; background: none; }");
    cards = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, free_held);
    frames = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, g_object_unref);
    pile = loose(8);
    // Below the name of the scene, and beside the tools where the window is too low for both.
    place(pile, GTK_ALIGN_START, GTK_ALIGN_START);
    gtk_widget_set_margin_top(pile, 10);
    gtk_overlay_add_overlay(GTK_OVERLAY(over), pile);
    place_jobs();
}
#endif
