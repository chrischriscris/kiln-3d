// What the parts of the window on Linux share. They are the same parts as those of the Mac: `window.c` has the window, the
// picture and its menu, `touch.c` what goes with a thing that is touched, and so on. GTK is only looked for when a window
// opens, so the same program runs where there is none; `stubs.c` has how.
#pragma once
#if defined(__linux__) && __has_include(<adwaita.h>)
#define HAS_GTK 1
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#include <adwaita.h>
#include <math.h>
#include <stdbool.h>
#include <string.h>
#include "../deeds.h"

// Finds GTK and what goes with it. Gives what is missing, or nothing.
const char *find_gtk(void);
// Whether there is a window. Until then all that Blood says goes nowhere.
extern bool ready;

// ---- What happened, as on a Mac.
void happened(uint32_t kind, float x, float y, float dx, float dy);
void happened_to(uint32_t kind, uint32_t held, float x, float y, float dx, float dy);
void told(Deed d, const char *words);
void said(uint32_t kind, const char *words, float x, float y, float dy);
void said_of(uint32_t kind, uint32_t held, const char *words);

// ---- JSON.
typedef struct J J;
struct J { char kind; const char *raw; size_t len; char *text; double number; J **all; char **keys; int count; };
J *read_json(const uint8_t *s, size_t n);
void free_json(J *j);
// All of these take nothing for an answer: no text, 0, no. `in` gives a part by name, `nth` by its place.
J *in(J *j, const char *key);
J *nth(J *j, int i);
int many(J *j);
const char *text(J *j);
double number(J *j);
bool yes(J *j);
const char *text_in(J *j, const char *key);
double number_in(J *j, const char *key);
bool yes_in(J *j, const char *key);
bool same_json(J *a, J *b);

// ---- From Blood's thread to the window's. A note is freed once it is read, except for what the reader took out.
typedef struct { J *d; float *f; size_t n; uint32_t a, b; float x, y, w, h; char *s, *t; GdkTexture *photo; } Note;
Note *note_with(const uint8_t *json, size_t n);
Note *note_of(const float *f, size_t n);
void later(void (*read)(Note *), Note *n);
void after(guint ms, void (*f)(gpointer), gpointer data);
char *text_of(const uint8_t *s, size_t n);
GdkTexture *photo_of(const uint8_t *rgba, size_t n, uint32_t w, uint32_t h);

// ---- Small things.
#define ON(w, signal, f, data) g_signal_connect(w, signal, G_CALLBACK(f), (gpointer)(data))
#define EACH(child, box) for (GtkWidget *child = gtk_widget_get_first_child(box); child; child = gtk_widget_get_next_sibling(child))
extern GtkWidget *window, *over, *canvas, *low;
// Set while values are put in by the program, so that nobody takes that for a hand.
extern bool quiet;
GdkPaintable *sign(const char *name);
GtkWidget *image(const char *name, int size);
void set_sign(GtkWidget *button, const char *name);
// A button without a frame, and one with words. Neither takes the keyboard when pressed.
GtkWidget *tool(const char *sign, const char *says, GCallback f, gpointer data);
GtkWidget *named(GtkWidget *button, const char *name);
GtkWidget *beside_sign(GtkWidget *b, const char *name);
GtkWidget *worded(const char *says, GCallback f, gpointer data);
GtkWidget *words(const char *s, const char *classes);
GtkWidget *row(int gap, ...);
GtkWidget *column(int gap, ...);
GtkWidget *gap(void);
// A column that is only its children: whatever lies between them goes to what is below.
GtkWidget *loose(int gap);
void room(GtkWidget *w, int sides, int ends);
void place(GtkWidget *w, GtkAlign across, GtkAlign down);
void says(GtkWidget *w, const char *s);
void empty(GtkWidget *box);
// A card that floats over the picture. `present` shows it or takes it away, gently.
GtkWidget *floating(GtkWidget *inside, const char *classes);
void present(GtkWidget *w, bool yes);
void mark_open(void);
void fit_shelf(void);
bool shown(GtkWidget *w);
GtkWidget *exactly(GtkWidget *child, int wide);
GtkWidget *at_most(GtkWidget *child, int wide);
// A few buttons in one, of which `light_one` turns one on.
GtkWidget *linked(int n, void (*f)(int which));
void light_one(GtkWidget *linked, int which);
// Puts it above the player, hidden for now.
void in_low(GtkWidget *w);
int wide_of(GtkWidget *w);
int tall_of(GtkWidget *w);
// A choice of texts, and what the hand did with it. Two may have the same name.
GtkWidget *choice(J *names, GCallback changed, gpointer data);
void set_choices(GtkWidget *drop, J *names);
// A slider from 0 to 1. `f` hears its value, and whether it stays.
GtkWidget *slider(const char *name, void (*f)(uint32_t id, float value, bool stays), uint32_t id);
void slide_to(GtkWidget *slider, double value);
// A field for one line. `f` hears when someone is done with it and it says something else than before.
GtkWidget *field(const char *name, void (*f)(GtkWidget *field, gpointer data), gpointer data);
void set_field(GtkWidget *field, const char *s);
const char *field_was(GtkWidget *field);
bool in_hand(GtkWidget *w);
// A picture with round corners that fills its place, or a faint surface without one. `shape` is its height for a width.
GtkWidget *photo_view(float round, float shape);
void set_photo(GtkWidget *photo, GdkTexture *t);
GdkTexture *photo_in(GtkWidget *photo);
void load_photo(GtkWidget *photo, const char *path, void (*then)(GtkWidget *photo));
void menu_at(GtkWidget *on, GMenu *m, double x, double y);
void on_right(GtkWidget *w, void (*f)(GtkGestureClick *, int, double, double, gpointer), gpointer data);
GdkRGBA colour_of(const char *hex);
void drop_picture(GtkSnapshot *s, GdkTexture *t, float x, float y, float w, float h, float round);
// Strokes along a path, dark behind white, so that it shows on anything.
void line_along(GtkSnapshot *s, GskPath *p, float wide, const GdkRGBA *c, float shade);
void dot_at(GtkSnapshot *s, float x, float y, float r, const GdkRGBA *c, const GdkRGBA *edge, float wide, float shade);
void draw_grip(GtkSnapshot *s, const char *sign, float x, float y);
extern const GdkRGBA WHITE, YELLOW, DARK;
GdkRGBA accent(void);
void look(const char *css);

// ---- The window.
void note(const char *s);
bool typing(void);
void to_picture(void);
bool writing(void);
void set_touching(bool yes);
GdkTexture *part_of_picture(float x, float y, float w, float h, int side);
GdkTexture *picture_now(void);
// A picture that fills its place, and how it gets another one: 1 is gently, 2 keeps the edges of pixels.
GtkWidget *picture_view(void);
void show_picture(GtkWidget *view, GdkTexture *t, uint32_t how);
// Fingers and wheels do the same on it as on the picture.
void moves_camera(GtkWidget *w);
// Where in the picture something happened.
bool on_canvas(GdkEvent *e, double *x, double *y);
// Something that covers all but the header.
void cover(GtkWidget *w);
void uncover(GtkWidget *w);
bool in_app(void);
void draw_blurred(GtkSnapshot *s, float w, float h);
// Moves what floats over the picture to where it can be seen, now that a panel opened or closed.
void make_room(void);
void act(const char *action);
char *remembered(const char *key);
void remember(const char *key, const char *value);
bool save_png(GdkTexture *t, const char *path);
// As a file of its own, not larger than an agent can see unless it is `whole`.
char *as_file(GdkPixbuf *p, bool whole);
GdkPixbuf *pixbuf_of(GdkTexture *t);
void pointer_down(bool yes);
bool pointer_is_down(void);

// ---- The parts.
void build_touch(void);
GtkWidget *card_view(void);
bool card_out(void);
void make_way(void);
void build_home(void);
void leave_wall(void);
bool wall_open(void);
void hide_shelf(void);
void hide_tools(bool yes);
void light_pencil(bool yes);
int tools_room(void);
void choose_file(bool model);
void build_details(void);
void toggle_details(void);
void find_setting(void);
bool details_open(void);
int details_left(void);
int details_right(void);
void fit_details(void);
void build_six(void);
void ask_six(void);
void ask_looks(void);
bool six_open(void);
bool six_key(guint key);
GtkWidget *build_strip(void);
GtkWidget *build_keys(void);
void strip_shows(double time, double duration);
bool key_picked(void);
// The sound under it: the button that turns it off, what goes with the one that is picked, and a menu to add one.
GtkWidget *build_speaker(void);
GtkWidget *build_sounds(void);
GMenu *sounds_menu(void);
bool sound_picked(void);
// The shots of a film over it, and what goes with the one that is picked.
GtkWidget *build_shots(void);
GtkWidget *build_shot(void);
// The titles over those, how tall they are, and what goes with the one that is picked.
GtkWidget *build_titles(void);
GtkWidget *build_title(void);
int titles_tall(void);
bool title_picked(void);
// Has the shot in hand fade in over a second, or no more if it does.
void fade_in(void);
bool film_open(void);
bool shot_picked(void);
// The film that this scene was opened from, if it was.
const char *film_before(void);
// A small frame of a shot. When there is another one, the list of shots has to show it.
GdkTexture *shot_photo(const char *name);
void renew_things(void);
// Whether there is a film in the window has changed.
void film_changed(void);
void fit_tools(void);
void choose_shot(void);
void choose_sound(void);
void fit_keys(void);
void build_sun(void);
void toggle_sun(void);
bool sun_open(void);
void build_talk(void);
void toggle_talk(void);
bool talk_open(void);
bool talk_busy(void);
const char *talk_name(void);
void light_circle(bool yes);
int talk_room(void);
GtkWidget *build_chat(int width);
void chat_shows(J *rows, const char *who, const char *text);
void chat_live(const char *who, const char *text);
void chat_to_the_end(void);
GtkWidget *build_message(void (*changed)(void));
GtkWidget *build_chips(void);
void catching(GtkWidget *panel);
bool message_ready(void);
void message_to(const char *name);
void start_message(void);
void message_adds(const char *s);
void send_message(void);
void build_questions(void);
void place_questions(void);
bool fold_question(void);
void build_compare(void);
void toggle_compare(void);
bool comparing(void);
void build_jobs(void);
void place_jobs(void);
void build_places(GtkWidget *film);
GMenuModel *places_menu(void);
void choose_place(const char *name);
void place_is(const char *name);
void add_place(void);
void remove_place(void);
const char *who_works(void);
void build_controls(void);
uint32_t key_bit(guint code);
void letters_of(guint layout);
void light_keys(uint32_t now);
bool controls_open(void);
void show_controls(bool yes);
void put_controls_aside(void);
void fit_controls(void);
void hand_is(bool a_mouse);
#endif
