// How one gets around: which keys fly, the card that shows them, and what fingers or a mouse do. It comes by itself with
// a scene that is opened until someone closed it once, and from then on when they ask for it.
#include "gnome.h"
#if HAS_GTK

static GtkWidget *controls, *both, *flying, *rule, *around, *rule_2, *things;
static bool flat, mouse;
static uint32_t down;
static guint layout;
static struct { GtkWidget *w; uint32_t bit; } caps[8];
static int cap_count;

// The keys by where they are, not by what is written on them, so they lie together on every keyboard.
static const struct { guint code; uint32_t bit; } keys[] = {{25, KEY_FORWARDS}, {38, KEY_LEFT}, {39, KEY_BACK}, {40, KEY_RIGHT}, {24, KEY_DOWN}, {26, KEY_UP}, {113, KEY_LOOK_LEFT}, {114, KEY_LOOK_RIGHT}, {111, KEY_LOOK_UP}, {116, KEY_LOOK_DOWN}};
uint32_t key_bit(guint code) {
    for (size_t i = 0; i < G_N_ELEMENTS(keys); i++) if (keys[i].code == code) return keys[i].bit;
    return 0;
}

static GtkWidget *cap(const char *s, uint32_t bit) {
    GtkWidget *l = gtk_label_new(s);
    gtk_widget_add_css_class(l, "key");
    if (bit & down) gtk_widget_add_css_class(l, "lit");
    if (bit && cap_count < 8) caps[cap_count].w = l, caps[cap_count++].bit = bit;
    return l;
}
// With what is written on that key here.
static GtkWidget *letter(uint32_t bit) {
    char s[8] = "?";
    for (size_t i = 0; i < 6; i++) if (keys[i].bit == bit) {
        guint key;
        if (gdk_display_translate_key(gdk_display_get_default(), keys[i].code, 0, layout, &key, NULL, NULL, NULL)) {
            gunichar u = g_unichar_toupper(gdk_keyval_to_unicode(key));
            if (u) s[g_unichar_to_utf8(u, s)] = 0;
        }
    }
    return cap(s, bit);
}

// What hands do and what that does, one below the other, under a name.
static GtkWidget *table(const char *name) {
    GtkWidget *g = gtk_grid_new();
    gtk_grid_set_row_spacing(GTK_GRID(g), 6), gtk_grid_set_column_spacing(GTK_GRID(g), 16);
    gtk_grid_attach(GTK_GRID(g), words(name, "heading"), 0, 0, 2, 1);
    return g;
}
static void add(GtkWidget *g, GtkWidget *hands, const char *does) {
    int n = 0;
    while (gtk_grid_get_child_at(GTK_GRID(g), 0, n)) n++;
    gtk_widget_set_size_request(hands, -1, 26);
    gtk_grid_attach(GTK_GRID(g), hands, 0, n, 1, 1);
    gtk_grid_attach(GTK_GRID(g), words(does, NULL), 1, n, 1, 1);
}

static void fill(void) {
    empty(both);
    cap_count = 0;
    const char *fingers = mouse ? "Drag" : "Two fingers";
    flying = table("Flying");
    add(flying, row(4, letter(KEY_FORWARDS), letter(KEY_LEFT), letter(KEY_BACK), letter(KEY_RIGHT), NULL), "Move");
    add(flying, row(4, letter(KEY_UP), letter(KEY_DOWN), NULL), flat ? "Nearer, further" : "Up, down");
    add(flying, row(4, cap("Shift", KEY_FAST), NULL), "Faster");
    if (!flat) add(flying, words(fingers, "bold"), "Look around");
    around = table(flat ? "Without keys" : "Around things");
    add(around, words(fingers, "bold"), flat ? "Move" : "Go around");
    add(around, words(mouse ? "Wheel" : "Pinch", "bold"), "Nearer, further");
    add(around, words("Double-click", "bold"), "Go to a thing");
    add(around, words(mouse ? "Right button" : "Shift, two fingers", "bold"), flat ? "Go around" : "Sideways");
    add(around, row(4, cap("F", 0), NULL), "Go to what is selected");
    things = table("With a thing");
    add(things, words("Click", "bold"), "Select it");
    add(things, words("Drag it", "bold"), "Move it");
    add(things, words("Shift and drag it", "bold"), "Lift it");
    add(things, words("Click it again", "bold"), "Its parts");
    add(things, row(4, cap("Esc", 0), NULL), "Let go");
    rule = gtk_separator_new(GTK_ORIENTATION_VERTICAL), rule_2 = gtk_separator_new(GTK_ORIENTATION_VERTICAL);
    gtk_box_append(GTK_BOX(both), flying), gtk_box_append(GTK_BOX(both), rule), gtk_box_append(GTK_BOX(both), around);
    gtk_box_append(GTK_BOX(both), rule_2), gtk_box_append(GTK_BOX(both), things);
    fit_controls();
}

// Where there is no room for all, flying is what one can't guess, and what to do with a thing shows by trying. Where there is none for that either, it goes.
void fit_controls(void) {
    if (!flying) return;
    gtk_widget_set_visible(rule, TRUE), gtk_widget_set_visible(around, TRUE), gtk_widget_set_visible(rule_2, TRUE), gtk_widget_set_visible(things, TRUE);
    int left = 16 + details_left(), space = gtk_widget_get_width(over) - talk_room() - details_right() - left - 16, beside = 2 * MAX(tools_room() + 8 - left, 0);
    int two = wide_of(flying) + wide_of(around) + 150, three = two + wide_of(things) + 46;
    gtk_widget_set_visible(rule, two < space - beside), gtk_widget_set_visible(around, two < space - beside);
    gtk_widget_set_visible(rule_2, three < space - beside), gtk_widget_set_visible(things, three < space - beside);
    if (shown(controls) && wide_of(flying) + 80 > space - beside) put_controls_aside();
}

bool controls_open(void) { return shown(controls); }
void show_controls(bool y) {
    if (y) fill();
    // Whoever closes it knows it.
    else remember("controls", "closed");
    present(controls, y);
}
void put_controls_aside(void) { present(controls, false); }

void light_keys(uint32_t now) {
    if (now == down) return;
    down = now;
    for (int i = 0; i < cap_count; i++) (caps[i].bit & now ? gtk_widget_add_css_class : gtk_widget_remove_css_class)(caps[i].w, "lit");
}
void hand_is(bool a_mouse) {
    if (a_mouse == mouse) return;
    mouse = a_mouse;
    if (controls_open()) fill();
}
void letters_of(guint l) {
    if (l == layout) return;
    layout = l;
    if (controls_open()) fill();
}
static void shut(void) { show_controls(false); }

void build_controls(void) {
    both = row(22, NULL);
    GtkWidget *b = tool("close", "Close Controls", G_CALLBACK(shut), NULL), *all = row(14, both, b, NULL);
    gtk_widget_add_css_class(b, "small-tool");
    gtk_widget_set_tooltip_text(b, "Close (Esc). The menu has it again, or F1");
    gtk_widget_set_valign(b, GTK_ALIGN_START);
    room(all, 20, 16);
    controls = floating(all, NULL);
    in_low(controls);
    // Until one of them is used, a computer without a touchpad has a mouse.
    char *all_devices = NULL, *small = NULL;
    if (g_file_get_contents("/proc/bus/input/devices", &all_devices, NULL, NULL)) small = g_ascii_strdown(all_devices, -1), mouse = !strstr(small, "touchpad") && !strstr(small, "trackpad");
    g_free(all_devices), g_free(small);
}

static void read_ways(Note *n) {
    bool other = flat != !!n->a;
    flat = n->a;
    char *closed = remembered("controls");
    if (n->b && in_app() && !closed) show_controls(true);
    else if (other && controls_open()) fill();
    g_free(closed);
}
void kiln_window_ways(uint32_t is_flat, uint32_t opened) {
    Note *n = note_of(NULL, 0);
    if (n) n->a = is_flat, n->b = opened;
    later(read_ways, n);
}
#endif
