// What the app has around the picture: the things one can put in, and the scenes one can go to. As everywhere in the
// window, this only shows them and says what was picked.
#include "gnome.h"
#include "../pieces.h"
#if HAS_GTK

static void fit_cast(void);
static GtkWidget *pieces_card, *film_card, *cast_list, *tools, *shelf, *few, *wall, *pencil;

// ---- Putting things in. A press puts the thing where there is room. A drag takes it along into the picture.

static bool out;
static double from_x, from_y, last_x, last_y;
static void put(GtkButton *_, gpointer kind) { if (!out) happened_to(PUT, GPOINTER_TO_INT(kind), 0.5, 0.55, 0, 0); }
static gboolean pulled(GtkEventControllerLegacy *_, GdkEvent *e, gpointer kind) {
    static bool down;
    double x, y, w = gtk_widget_get_width(canvas), h = gtk_widget_get_height(canvas);
    GdkEventType t = gdk_event_get_event_type(e);
    if ((t != GDK_BUTTON_PRESS && t != GDK_BUTTON_RELEASE && t != GDK_MOTION_NOTIFY && t != GDK_TOUCH_BEGIN && t != GDK_TOUCH_UPDATE && t != GDK_TOUCH_END) || !on_canvas(e, &x, &y)) return FALSE;
    graphene_rect_t r;
    if (t == GDK_BUTTON_PRESS || t == GDK_TOUCH_BEGIN) down = true, out = false, from_x = x, from_y = y;
    else if (t == GDK_BUTTON_RELEASE || t == GDK_TOUCH_END) {
        if (out) happened(RELEASE, x / w, y / h, 0, 0);
        down = false;
    } else if (down && out) happened_to(DRAG, !!(gdk_event_get_modifier_state(e) & GDK_SHIFT_MASK), x / w, y / h, (x - last_x) / h, (y - last_y) / h);
    else if (down && hypot(x - from_x, y - from_y) >= 5 && x >= 0 && y >= 0 && x < w && y < h && gtk_widget_compute_bounds(tools, over, &r) && !graphene_rect_contains_point(&r, &GRAPHENE_POINT_INIT(x, y))) {
        out = true;
        happened_to(PUT, GPOINTER_TO_INT(kind), x / w, y / h, 0, 1);
    }
    last_x = x, last_y = y;
    return FALSE;
}

// ---- A scene, as its picture.

static void open_scene(GtkWidget *b, gpointer _) {
    char *path = g_strdup(g_object_get_data(G_OBJECT(b), "path"));
    leave_wall();
    if (path) said(OPEN, path, 0.5, 0.55, 0);
    else happened_to(NEW, g_object_get_data(G_OBJECT(b), "film") ? 2 : 0, 0, 0, 0, 0);
    g_free(path);
}
static void add_scene(GtkWidget *b, gpointer _) { said_of(SHOT, ADD_SHOT, g_object_get_data(G_OBJECT(b), "path")); }
static void add_title(void) { happened_to(TITLING, ADD_TITLE, 0, 0, 0, 1); }
static void add_black(void) { said_of(SHOT, ADD_SHOT, ""); }
static void in_files(GSimpleAction *_, GVariant *path, gpointer __) {
    GFile *f = g_file_new_for_path(g_variant_get_string(path, NULL));
    GtkFileLauncher *l = gtk_file_launcher_new(f);
    gtk_file_launcher_open_containing_folder(l, GTK_WINDOW(window), NULL, NULL, NULL);
    g_object_unref(l), g_object_unref(f);
}
static void tile_menu(GtkGestureClick *_, int n, double x, double y, gpointer b) {
    GMenu *m = g_menu_new();
    GMenuItem *i = g_menu_item_new("Show in Files", NULL);
    g_menu_item_set_action_and_target(i, "home.find", "s", g_object_get_data(G_OBJECT(b), "path"));
    g_menu_append_item(m, i);
    menu_at(b, m, x, y);
    g_object_unref(i), g_object_unref(m);
}
static void has_photo(GtkWidget *p) { gtk_widget_set_visible(gtk_widget_get_next_sibling(p), FALSE); }
// Without a scene it makes a new one, or a new film.
static GtkWidget *tile_of(J *d, bool film, float round, float shape, void (*f)(GtkWidget *, gpointer)) {
    const char *path = d && in(d, "path") ? text_in(d, "path") : NULL, *name = path ? text_in(d, "name") : film ? "New film" : "New scene";
    if (path) film = yes_in(d, "film");
    GtkWidget *b = gtk_button_new(), *o = gtk_overlay_new(), *p = photo_view(round, shape), *s = image(film ? "film" : path ? "box" : "add", 24);
    gtk_widget_add_css_class(s, "soft");
    place(s, GTK_ALIGN_CENTER, GTK_ALIGN_CENTER);
    // Until there is a picture.
    gtk_overlay_set_child(GTK_OVERLAY(o), p), gtk_overlay_add_overlay(GTK_OVERLAY(o), s);
    gtk_button_set_child(GTK_BUTTON(b), o);
    gtk_widget_add_css_class(b, round > 14 ? "tile" : "small-tile"), gtk_widget_add_css_class(b, "flat");
    if (yes_in(d, "here")) gtk_widget_add_css_class(b, "here");
    gtk_widget_set_focus_on_click(b, FALSE);
    says(b, name);
    ON(b, "clicked", f, NULL);
    if (film) g_object_set_data(G_OBJECT(b), "film", b);
    if (!path) return b;
    if (film) {
        GtkWidget *badge = image("film", 12);
        gtk_widget_add_css_class(badge, "film-badge");
        place(badge, GTK_ALIGN_END, GTK_ALIGN_END);
        room(badge, 7, 7);
        gtk_overlay_add_overlay(GTK_OVERLAY(o), badge);
    }
    g_object_set_data_full(G_OBJECT(b), "path", g_strdup(path), g_free);
    if (f == open_scene && !yes_in(d, "example")) on_right(b, tile_menu, b);
    load_photo(p, text_in(d, "picture"), has_photo);
    return b;
}

// ---- All of them, over the blurred picture.

typedef struct { GtkWidget parent; } Wall;
typedef struct { GtkWidgetClass parent; } WallClass;
static GType wall_get_type(void);
G_DEFINE_TYPE(Wall, wall, GTK_TYPE_WIDGET)
static void wall_init(Wall *_) {}
static void wall_snapshot(GtkWidget *w, GtkSnapshot *s) {
    draw_blurred(s, gtk_widget_get_width(w), gtk_widget_get_height(w));
    GTK_WIDGET_CLASS(wall_parent_class)->snapshot(w, s);
}
static void wall_dispose(GObject *o) {
    GtkWidget *c = gtk_widget_get_first_child(GTK_WIDGET(o));
    if (c) gtk_widget_unparent(c);
    G_OBJECT_CLASS(wall_parent_class)->dispose(o);
}
static void wall_class_init(WallClass *k) {
    GTK_WIDGET_CLASS(k)->snapshot = wall_snapshot;
    G_OBJECT_CLASS(k)->dispose = wall_dispose;
    gtk_widget_class_set_layout_manager_type(GTK_WIDGET_CLASS(k), GTK_TYPE_BIN_LAYOUT);
}

bool wall_open(void) { return wall; }
void leave_wall(void) {
    if (!wall) return;
    uncover(wall);
    wall = NULL;
    to_picture();
}
static void beside(GtkGestureClick *_, int n, double x, double y, gpointer __) { leave_wall(); }

static void build_wall(J *all) {
    if (wall) gtk_overlay_remove_overlay(GTK_OVERLAY(over), wall);
    wall = g_object_new(wall_get_type(), NULL);
    GtkWidget *c = column(10, NULL), *s = gtk_scrolled_window_new();
    for (int examples = 0; examples < 2; examples++) {
        GtkWidget *f = gtk_flow_box_new();
        gtk_flow_box_set_selection_mode(GTK_FLOW_BOX(f), GTK_SELECTION_NONE);
        gtk_flow_box_set_homogeneous(GTK_FLOW_BOX(f), TRUE);
        gtk_flow_box_set_min_children_per_line(GTK_FLOW_BOX(f), 2), gtk_flow_box_set_max_children_per_line(GTK_FLOW_BOX(f), 12);
        gtk_flow_box_set_column_spacing(GTK_FLOW_BOX(f), 16), gtk_flow_box_set_row_spacing(GTK_FLOW_BOX(f), 14);
        int n = 0;
        for (int i = examples ? 0 : -2; i < many(all); i++) {
            J *d = i < 0 ? NULL : nth(all, i);
            if (d && yes_in(d, "example") != examples) continue;
            GtkWidget *b = tile_of(d, i == -1, 18, 0.625, open_scene), *name = words(d ? text_in(d, "name") : i == -1 ? "New film" : "New scene", "bold"), *one = column(7, b, name, NULL);
            gtk_widget_set_size_request(b, 226, -1);
            gtk_widget_set_margin_start(name, 2);
            GtkWidget *child = gtk_flow_box_child_new();
            gtk_flow_box_child_set_child(GTK_FLOW_BOX_CHILD(child), one);
            gtk_widget_set_focusable(child, FALSE);
            gtk_flow_box_append(GTK_FLOW_BOX(f), child);
            n++;
        }
        if (examples && n) {
            GtkWidget *h = words("Examples", "title-4");
            gtk_widget_set_margin_top(h, 18), gtk_widget_set_margin_start(h, 6);
            gtk_box_append(GTK_BOX(c), h);
        }
        if (n) gtk_box_append(GTK_BOX(c), f);
    }
    room(c, 28, 30);
    gtk_widget_set_margin_top(c, 74);
    gtk_widget_set_valign(c, GTK_ALIGN_START);
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(s), GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC);
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(s), c);
    gtk_widget_set_parent(s, wall);
    gtk_accessible_update_property(GTK_ACCESSIBLE(wall), GTK_ACCESSIBLE_PROPERTY_LABEL, "Scenes", -1);
    GtkGesture *g = gtk_gesture_click_new();
    ON(g, "released", beside, NULL);
    gtk_widget_add_controller(wall, GTK_EVENT_CONTROLLER(g));
    cover(wall);
    to_picture();
}

int tools_room(void) {
    graphene_rect_t r;
    return shown(tools) && gtk_widget_compute_bounds(tools, over, &r) ? r.origin.x + r.size.width : 0;
}
void hide_tools(bool y) { if (tools) present(tools, !y); }
void light_pencil(bool y) { if (pencil) (y ? gtk_widget_add_css_class : gtk_widget_remove_css_class)(pencil, "on"); }
void hide_shelf(void) { if (shelf) present(shelf, false); }

// As tall as there is room for. A part of the next one shows that there are more.
static int casts;
static void fit_cast(void) {
    if (!casts) return;
    GtkScrolledWindow *w = GTK_SCROLLED_WINDOW(cast_list);
    int step = 107, fits = CLAMP((gtk_widget_get_height(over) - 260) / step, 1, 3), high = MIN(casts * step, fits * step + 26);
    if (gtk_scrolled_window_get_max_content_height(w) == high) return;
    // The least can't be more than the most, not even in between.
    gtk_scrolled_window_set_min_content_height(w, -1), gtk_scrolled_window_set_max_content_height(w, high), gtk_scrolled_window_set_min_content_height(w, high);
}
// The scenes that can go in a film, below one another.
static void build_cast(J *all) {
    GtkWidget *c = column(6, NULL);
    for (int i = 0; i < many(all); i++) {
        J *d = nth(all, i);
        GtkWidget *t = tile_of(d, false, 13, 0, add_scene), *l = words(text_in(d, "name"), "small");
        char *how = g_strdup_printf("Add %s after this shot", text_in(d, "name"));
        gtk_widget_set_tooltip_text(t, how);
        g_free(how);
        gtk_widget_set_size_request(t, 124, 80);
        gtk_label_set_max_width_chars(GTK_LABEL(l), 12);
        gtk_widget_set_margin_start(l, 5);
        gtk_box_append(GTK_BOX(c), column(2, t, l, NULL));
    }
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(cast_list), c);
    gtk_widget_set_visible(cast_list, many(all));
    casts = many(all);
    fit_cast();
}
// Puts in what a film takes, or what a scene does.
void fit_tools(void) { gtk_widget_set_visible(pieces_card, !film_open()), gtk_widget_set_visible(film_card, film_open()); }

// {"cast": whether it is about what can go in the film that is open, "wall": whether to show all of them, "scenes": [{"path", "name", "picture", "example", "here"}]}
// As many scenes as there is room for beside the tools.
void fit_shelf(void) {
    if (!few) return;
    fit_cast();
    int room_ = gtk_widget_get_width(over) - talk_room() - details_right() - details_left() - 2 * tools_room() - 16 - 124, i = 0;
    EACH(w, few) if (gtk_widget_get_next_sibling(w)) gtk_widget_set_visible(w, ++i * 118 <= room_);
}
static void all_scenes(void) { happened(SCENES, 0, 0, 0, 0); }
static void read_scenes(Note *n) {
    J *all = in(n->d, "scenes");
    if (!few) return;
    if (yes_in(n->d, "cast")) return build_cast(all);
    if (yes_in(n->d, "wall")) return build_wall(all);
    empty(few);
    for (int i = 0; i < MIN(many(all), 5); i++) {
        GtkWidget *t = tile_of(nth(all, i), false, 13, 0, open_scene);
        gtk_widget_set_size_request(t, 112, 70);
        GtkWidget *l = words(text_in(nth(all, i), "name"), "small");
        gtk_label_set_max_width_chars(GTK_LABEL(l), 12);
        gtk_widget_set_halign(l, GTK_ALIGN_CENTER);
        gtk_box_append(GTK_BOX(few), column(3, t, l, NULL));
    }
    GtkWidget *b = worded("All Scenes", G_CALLBACK(all_scenes), NULL);
    gtk_widget_add_css_class(b, "flat");
    says(b, "All scenes");
    gtk_box_append(GTK_BOX(few), b);
    fit_shelf();
    present(shelf, many(all));
}
void kiln_window_scenes(const uint8_t *json, size_t n) { later(read_scenes, note_with(json, n)); }

static void picked(GObject *d, GAsyncResult *r, gpointer shot) {
    GError *e = NULL;
    GFile *f = gtk_file_dialog_open_finish(GTK_FILE_DIALOG(d), r, &e);
    if (e) g_error_free(e);
    if (!f) return;
    char *p = g_file_get_path(f);
    leave_wall();
    if (p && shot) said_of(SHOT, ADD_SHOT, p);
    else if (p) said(OPEN, p, 0.5, 0.55, 0);
    g_free(p);
    g_object_unref(f);
}
static void choose_of(const char *const *kinds, size_t n, const char *called, const char *title, bool shot) {
    GtkFileDialog *d = gtk_file_dialog_new();
    GtkFileFilter *k = gtk_file_filter_new();
    for (size_t i = 0; i < n; i++) gtk_file_filter_add_suffix(k, kinds[i]);
    gtk_file_filter_set_name(k, called);
    GListStore *all = g_list_store_new(GTK_TYPE_FILE_FILTER);
    g_list_store_append(all, k);
    gtk_file_dialog_set_filters(d, G_LIST_MODEL(all));
    gtk_file_dialog_set_title(d, title);
    gtk_file_dialog_open(d, GTK_WINDOW(window), NULL, picked, GINT_TO_POINTER(shot));
    g_object_unref(all), g_object_unref(k), g_object_unref(d);
}
void choose_file(bool model) {
    static const char *const kinds[] = {"json", "glb", "obj", "svg", "png", "jpg", "jpeg"};
    choose_of(kinds + model, G_N_ELEMENTS(kinds) - model, model ? "Models and pictures" : "Scenes, models and pictures", model ? "Choose a Model or a Picture to Put In" : "Choose a Scene, or a Model or Picture to Put In", false);
}
// A scene to put in the film.
void choose_shot(void) { choose_of((const char *const[]){"json"}, 1, "Scenes", "Choose a Scene to Put in the Film", true); }

void choose_sound(void) {
    static const char *const kinds[] = {"wav", "mp3", "m4a", "aac", "flac", "aif", "aiff", "caf", "ogg", "opus", "mp4", "mov"};
    choose_of(kinds, G_N_ELEMENTS(kinds), "Recordings and music", "Choose a Recording or Music to Put In", false);
}

static void sounds(GtkWidget *b) {
    GMenu *m = sounds_menu();
    menu_at(b, m, gtk_widget_get_width(b) + 6, 0);
    g_object_unref(m);
}
static void by_name(GtkButton *_, gpointer name) { act(name); }
void build_home(void) {
    // In the order that `THINGS` in `home.blood` has them, and the pencil last.
    static const struct { const char *name; const uint8_t *png; size_t n; } things[] = {
        {"Box", PIECE_BOX, sizeof PIECE_BOX}, {"Ball", PIECE_BALL, sizeof PIECE_BALL}, {"Cylinder", PIECE_CYLINDER, sizeof PIECE_CYLINDER}, {"Cone", PIECE_CONE, sizeof PIECE_CONE},
        {"Ring", PIECE_RING, sizeof PIECE_RING}, {"Light", PIECE_LIGHT, sizeof PIECE_LIGHT}, {"Text", PIECE_TEXT, sizeof PIECE_TEXT}, {"Draw", PIECE_DRAW, sizeof PIECE_DRAW}};
    look("button.tile, button.small-tile { padding: 3px; margin: 0; background: none; }"
         "button.tile { border-radius: 21px; } button.small-tile { border-radius: 16px; min-height: 0; }"
         "button.tile:hover, button.small-tile:hover { background: alpha(currentColor, 0.18); }"
         ".film-badge { background: rgba(0, 0, 0, 0.5); color: white; border-radius: 6px; padding: 3px 4px; }"
         "button.tile.here, button.small-tile.here { background: @accent_bg_color; }");
    GtkWidget *add = words("Add", "bold"), *grid = gtk_grid_new(), *all = column(2, add, grid, NULL);
    room(add, 6, 3);
    gtk_grid_set_row_spacing(GTK_GRID(grid), 2), gtk_grid_set_column_spacing(GTK_GRID(grid), 2);
    for (int i = 0; i < 8; i++) {
        bool draw = i == 7;
        GtkWidget *b = draw ? tool("pencil", "Draw shapes by hand (P)", G_CALLBACK(by_name), "pencil") : tool("box", NULL, G_CALLBACK(put), GINT_TO_POINTER(i));
        GBytes *png = g_bytes_new_static(things[i].png, things[i].n);
        GdkTexture *t = gdk_texture_new_from_bytes(png, NULL);
        GtkWidget *piece = gtk_image_new_from_paintable(GDK_PAINTABLE(t));
        g_object_unref(t), g_bytes_unref(png);
        gtk_image_set_pixel_size(GTK_IMAGE(piece), 43);
        GtkWidget *name = words(things[i].name, "name");
        gtk_widget_set_halign(name, GTK_ALIGN_CENTER);
        gtk_button_set_child(GTK_BUTTON(b), column(1, piece, name, NULL));
        gtk_widget_add_css_class(b, "piece");
        if (draw) pencil = b;
        else {
            char *how = g_strdup_printf("Click to add, or drag it to its place (Alt+%d)", i + 1);
            gtk_widget_set_tooltip_text(b, how);
            g_free(how);
            GtkEventController *c = gtk_event_controller_legacy_new();
            gtk_event_controller_set_propagation_phase(c, GTK_PHASE_CAPTURE);
            ON(c, "event", pulled, GINT_TO_POINTER(i));
            gtk_widget_add_controller(b, c);
        }
        gtk_accessible_update_property(GTK_ACCESSIBLE(b), GTK_ACCESSIBLE_PROPERTY_LABEL, things[i].name, -1);
        gtk_grid_attach(GTK_GRID(grid), b, i % 2, i / 2, 1, 1);
    }
    gtk_box_append(GTK_BOX(all), beside_sign(tool("sound", "Something to hear in the film, at the moment that shows", G_CALLBACK(sounds), NULL), "Sound"));
    gtk_box_append(GTK_BOX(all), beside_sign(tool("from-file", "A 3D model (.glb, .obj), a drawing (.svg), a picture or a sound", G_CALLBACK(by_name), "from-file"), "From File…"));
    room(all, 7, 7);
    pieces_card = all;
    cast_list = gtk_scrolled_window_new();
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(cast_list), GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC);
    GtkWidget *shot = words("Add Shot", "bold");
    room(shot, 6, 3);
    film_card = column(2, shot, cast_list, beside_sign(tool("text", "Words over the film, at the moment that shows (Ctrl+Alt+T)", G_CALLBACK(add_title), NULL), "Title"),
        beside_sign(tool("black", "A black shot, for a pause or an ending", G_CALLBACK(add_black), NULL), "Black"),
        beside_sign(tool("sound", "Something to hear all through the film, such as music", G_CALLBACK(sounds), NULL), "Sound"),
        beside_sign(tool("from-file", "A scene from another folder", G_CALLBACK(by_name), "from-file"), "From File…"), NULL);
    room(film_card, 7, 7);
    gtk_widget_set_visible(film_card, FALSE);
    tools = floating(column(0, pieces_card, film_card, NULL), "tools");
    place(tools, GTK_ALIGN_START, GTK_ALIGN_CENTER);
    gtk_widget_set_margin_start(tools, 10);
    g_object_set_data(G_OBJECT(tools), "shown", tools);
    gtk_overlay_add_overlay(GTK_OVERLAY(over), tools);
    few = row(6, NULL);
    room(few, 8, 8);
    shelf = floating(few, "panel");
    gtk_widget_set_halign(shelf, GTK_ALIGN_CENTER);
    gtk_widget_set_visible(shelf, FALSE);
    gtk_box_append(GTK_BOX(low), shelf);
    GSimpleActionGroup *g = g_simple_action_group_new();
    GSimpleAction *a = g_simple_action_new("find", G_VARIANT_TYPE_STRING);
    ON(a, "activate", in_files, NULL);
    g_action_map_add_action(G_ACTION_MAP(g), G_ACTION(a));
    gtk_widget_insert_action_group(window, "home", G_ACTION_GROUP(g));
}
#endif
