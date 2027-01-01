// A window on Linux: shows pictures, and says what the person did with their hands. What that means is decided in Blood.
// GTK wants the main thread, which sits in `kiln_window_run`. Every other call comes from the thread that makes the
// pictures, and none of them waits for the main one except `kiln_window_shot`.
#include "gnome.h"
#if HAS_GTK
#include <locale.h>
#include <pthread.h>
#include <stdatomic.h>
#include <time.h>

GtkWidget *window, *over, *canvas, *low;

static int32_t fail(uint8_t *err, size_t cap, const char *what) {
    size_t n = strnlen(what, cap);
    memcpy(err, what, n);
    memset(err + n, 0, cap - n);
    return -1;
}

// ---- What happened, waiting to be asked for.

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t bell = PTHREAD_COND_INITIALIZER;
enum { MOST = 1024 };
// Some come with words.
static struct { Deed d; char *words; } waiting[MOST];
static int waits;
// The words of the last one that was asked for.
static char *heard;

// Movements of one kind add up, so a slow picture never leaves a queue of old ones behind.
void happened_to(uint32_t kind, uint32_t held, float x, float y, float dx, float dy) {
    pthread_mutex_lock(&lock);
    Deed *last = waits ? &waiting[waits - 1].d : NULL, now = {kind, held, x, y, dx, dy};
    bool same = last && last->kind == kind && last->held == held;
    if (same && (kind == SIZE || kind == SEEK || kind == SEEN || ((kind == SET || (kind == SUN && held >= 2) || (kind == KEY && held == 2) || (kind == SHOT && (held == TRIM_SHOT || held == FADE_SHOT)) || (kind == TITLING && (held == MOVE_TITLE || held == TITLE_SIZE))) && last->dy == 0) || (kind == KEY && held == 3))) *last = now;
    else if (same && last->x == x && last->y == y && kind >= TURN && kind <= NEARER) last->dx += dx, last->dy += dy;
    // Every bit of a line that someone draws counts.
    else if (same && kind == DRAG && !writing()) last->x = x, last->y = y, last->dx += dx, last->dy += dy;
    else if (waits < MOST) waiting[waits].d = now, waiting[waits++].words = NULL;
    else if (kind == CLOSED || kind == RELEASE) *last = now;
    pthread_cond_signal(&bell);
    pthread_mutex_unlock(&lock);
}
void happened(uint32_t kind, float x, float y, float dx, float dy) { happened_to(kind, 0, x, y, dx, dy); }
void said(uint32_t kind, const char *s, float x, float y, float dy) { told((Deed){kind, 0, x, y, 0, dy}, s); }
void said_of(uint32_t kind, uint32_t held, const char *s) { told((Deed){kind, held, 0, 0, 0, 0}, s); }

static bool same_line(const char *a, const char *b) {
    size_t n = strcspn(a, "\n");
    return n == strcspn(b, "\n") && !memcmp(a, b, n);
}
void told(Deed d, const char *s) {
    pthread_mutex_lock(&lock);
    Deed *last = waits ? &waiting[waits - 1].d : NULL;
    // What is still on its way takes the place of what it was a moment ago.
    if (last && last->kind == d.kind && last->held == d.held && last->dy == 0 && (d.kind == WORDS || (d.kind == TITLING && d.held == TITLE_WORDS) || (d.kind == FIELD && same_line(waiting[waits - 1].words, s)))) {
        *last = d;
        free(waiting[waits - 1].words);
        waiting[waits - 1].words = strdup(s);
    } else if (waits < MOST) waiting[waits].d = d, waiting[waits++].words = strdup(s);
    pthread_cond_signal(&bell);
    pthread_mutex_unlock(&lock);
}

int32_t kiln_window_words(uint8_t *out, size_t n) {
    size_t have = heard ? strlen(heard) : 0;
    memcpy(out, heard ? heard : "", have < n ? have : n);
    return (int32_t)have;
}

// Waits for `ms` at most. Gives 1 if there was something.
int32_t kiln_window_next(Deed *out, size_t n, uint32_t ms) {
    pthread_mutex_lock(&lock);
    if (!waits && ms) {
        struct timespec t;
        clock_gettime(CLOCK_REALTIME, &t);
        t.tv_nsec += ms % 1000 * 1000000L;
        t.tv_sec += ms / 1000 + t.tv_nsec / 1000000000L;
        t.tv_nsec %= 1000000000L;
        while (!waits && !pthread_cond_timedwait(&bell, &lock, &t)) {}
    }
    int32_t any = waits > 0 && n > 0;
    if (any) {
        out[0] = waiting[0].d;
        free(heard);
        heard = waiting[0].words;
        memmove(waiting, waiting + 1, --waits * sizeof *waiting);
    }
    pthread_mutex_unlock(&lock);
    return any;
}

// ---- The picture.

// The one that is shown. Blood's thread reads it as well, to keep a small one.
static GMutex photo_lock;
static GdkTexture *photo;
static GBytes *photo_bytes;
static int photo_wide, photo_tall;

static atomic_uint pencil;
bool writing(void) { return pencil; }
static uint32_t flying;
static bool pressed;
void pointer_down(bool y) { pressed = y; }
bool pointer_is_down(void) { return pressed; }

typedef struct { GtkWidget parent; GdkTexture *now, *before; bool sharp; gint64 since; guint tick; int w, h; double scale; } Canvas;
typedef struct { GtkWidgetClass parent; } CanvasClass;
static GType canvas_get_type(void);
G_DEFINE_TYPE(Canvas, canvas, GTK_TYPE_WIDGET)

static void tell_size(gpointer _) {
    Canvas *c = (Canvas *)canvas;
    GdkSurface *s = gtk_native_get_surface(GTK_NATIVE(window));
    double k = s ? gdk_surface_get_scale(s) : 1;
    int w = gtk_widget_get_width(canvas), h = gtk_widget_get_height(canvas);
    if (w < 1 || h < 1 || (w == c->w && h == c->h && k == c->scale)) return;
    c->w = w, c->h = h, c->scale = k;
    happened(SIZE, round(w * k), round(h * k), k, 0);
    fit_details();
    fit_keys();
    fit_controls(), fit_shelf();
    place_questions();
}
static void canvas_allocate(GtkWidget *w, int a, int b, int base) { if (w == canvas) after(0, tell_size, NULL); }

static void fill(GtkSnapshot *s, GdkTexture *t, float w, float h, bool sharp) {
    float a = gdk_texture_get_width(t), b = gdk_texture_get_height(t), k = fmaxf(w / a, h / b);
    // What isn't the same size by a hair is meant to be.
    if (fabsf(a * k - w) < 2) k = w / a;
    gtk_snapshot_append_scaled_texture(s, t, sharp ? GSK_SCALING_FILTER_NEAREST : GSK_SCALING_FILTER_LINEAR, &GRAPHENE_RECT_INIT((w - a * k) / 2, (h - b * k) / 2, a * k, b * k));
}
static double fading(Canvas *c) { return c->before ? fmin((g_get_monotonic_time() - c->since) / 180000.0, 1) : 1; }
static void canvas_snapshot(GtkWidget *w, GtkSnapshot *s) {
    Canvas *c = (Canvas *)w;
    float wide = gtk_widget_get_width(w), tall = gtk_widget_get_height(w);
    gtk_snapshot_append_color(s, &(GdkRGBA){0, 0, 0, 1}, &GRAPHENE_RECT_INIT(0, 0, wide, tall));
    if (!c->now) return;
    gtk_snapshot_push_clip(s, &GRAPHENE_RECT_INIT(0, 0, wide, tall));
    double k = fading(c);
    if (k < 1) {
        gtk_snapshot_push_cross_fade(s, k);
        fill(s, c->before, wide, tall, c->sharp);
        gtk_snapshot_pop(s);
    }
    fill(s, c->now, wide, tall, c->sharp);
    if (k < 1) gtk_snapshot_pop(s);
    gtk_snapshot_pop(s);
}
static gboolean canvas_tick(GtkWidget *w, GdkFrameClock *_, gpointer __) {
    Canvas *c = (Canvas *)w;
    gtk_widget_queue_draw(w);
    if (fading(c) < 1) return G_SOURCE_CONTINUE;
    g_clear_object(&c->before);
    c->tick = 0;
    return G_SOURCE_REMOVE;
}
static void canvas_init(Canvas *c) { gtk_widget_set_focusable(GTK_WIDGET(c), TRUE); }
static void canvas_class_init(CanvasClass *k) {
    GTK_WIDGET_CLASS(k)->snapshot = canvas_snapshot;
    GTK_WIDGET_CLASS(k)->size_allocate = canvas_allocate;
    gtk_widget_class_set_accessible_role(GTK_WIDGET_CLASS(k), GTK_ACCESSIBLE_ROLE_IMG);
}
GtkWidget *picture_view(void) { return g_object_new(canvas_get_type(), NULL); }
void show_picture(GtkWidget *w, GdkTexture *t, uint32_t how) {
    Canvas *c = (Canvas *)w;
    g_clear_object(&c->before);
    if (how & 1 && c->now && t) {
        c->before = g_object_ref(c->now);
        c->since = g_get_monotonic_time();
        if (!c->tick) c->tick = gtk_widget_add_tick_callback(w, canvas_tick, NULL, NULL);
    }
    // Pixel art keeps its edges.
    c->sharp = how & 2;
    g_set_object(&c->now, t);
    gtk_widget_queue_draw(w);
}
void draw_blurred(GtkSnapshot *s, float w, float h) {
    if (photo) {
        gtk_snapshot_push_clip(s, &GRAPHENE_RECT_INIT(0, 0, w, h));
        gtk_snapshot_push_blur(s, 40);
        // Larger than its place, because the edges of what is blurred can be seen through.
        gtk_snapshot_save(s);
        gtk_snapshot_translate(s, &GRAPHENE_POINT_INIT(-80, -80));
        fill(s, photo, w + 160, h + 160, false);
        gtk_snapshot_restore(s);
        gtk_snapshot_pop(s);
        gtk_snapshot_pop(s);
    }
    GdkRGBA c;
    if (!gtk_style_context_lookup_color(gtk_widget_get_style_context(window), "window_bg_color", &c)) c = DARK;
    c.alpha = photo ? 0.72 : 1;
    gtk_snapshot_append_color(s, &c, &GRAPHENE_RECT_INIT(0, 0, w, h));
}

// `rgba` is width * height * 4 bytes, top row first. With `fade` it takes the place of the last one gently. If the
// window is behind, only the newest is worth showing.
static struct { GBytes *rgba; uint32_t w, h, fade; bool due; } coming;
static void read_photo(Note *_) {
    g_mutex_lock(&photo_lock);
    GBytes *b = coming.rgba;
    int w = coming.w, h = coming.h;
    uint32_t fade = coming.fade;
    coming.rgba = NULL, coming.due = false;
    g_mutex_unlock(&photo_lock);
    if (!b) return;
    GdkTexture *t = gdk_memory_texture_new(w, h, GDK_MEMORY_R8G8B8X8, b, (gsize)w * 4);
    show_picture(canvas, t, fade);
    g_mutex_lock(&photo_lock);
    if (photo) g_object_unref(photo), g_bytes_unref(photo_bytes);
    photo = t, photo_bytes = b, photo_wide = w, photo_tall = h;
    g_mutex_unlock(&photo_lock);
}
int32_t kiln_window_show(const uint8_t *rgba, size_t len, uint32_t w, uint32_t h, uint32_t fade) {
    if (!ready) return 0;
    if (!w || !h || len < (size_t)w * h * 4) return -1;
    GBytes *b = g_bytes_new(rgba, (size_t)w * h * 4);
    g_mutex_lock(&photo_lock);
    if (coming.rgba) g_bytes_unref(coming.rgba);
    bool due = coming.due;
    coming.rgba = b, coming.w = w, coming.h = h, coming.fade = fade, coming.due = true;
    g_mutex_unlock(&photo_lock);
    if (!due) later(read_photo, note_of(NULL, 0));
    return 0;
}

GdkTexture *picture_now(void) { return photo ? g_object_ref(photo) : NULL; }
static GdkPixbuf *shown_pixbuf(void) {
    g_mutex_lock(&photo_lock);
    GdkPixbuf *p = photo_bytes ? gdk_pixbuf_new_from_bytes(photo_bytes, GDK_COLORSPACE_RGB, TRUE, 8, photo_wide, photo_tall, photo_wide * 4) : NULL;
    g_mutex_unlock(&photo_lock);
    return p;
}
GdkPixbuf *pixbuf_of(GdkTexture *t) {
    int w = gdk_texture_get_width(t), h = gdk_texture_get_height(t);
    GdkTextureDownloader *d = gdk_texture_downloader_new(t);
    gdk_texture_downloader_set_format(d, GDK_MEMORY_R8G8B8A8);
    gsize stride;
    GBytes *b = gdk_texture_downloader_download_bytes(d, &stride);
    gdk_texture_downloader_free(d);
    GdkPixbuf *p = gdk_pixbuf_new_from_bytes(b, GDK_COLORSPACE_RGB, TRUE, 8, w, h, stride);
    g_bytes_unref(b);
    return p;
}
static GdkTexture *texture_of(GdkPixbuf *p) {
    GBytes *b = gdk_pixbuf_read_pixel_bytes(p);
    GdkTexture *t = gdk_memory_texture_new(gdk_pixbuf_get_width(p), gdk_pixbuf_get_height(p), gdk_pixbuf_get_has_alpha(p) ? GDK_MEMORY_R8G8B8A8 : GDK_MEMORY_R8G8B8, b, gdk_pixbuf_get_rowstride(p));
    g_bytes_unref(b);
    return t;
}
// What is around a part of it, whose sides are 1, as a square of so many points.
GdkTexture *part_of_picture(float x, float y, float wide, float tall, int side) {
    GdkPixbuf *all = shown_pixbuf();
    if (!all) return NULL;
    double w = photo_wide, h = photo_tall, size = fmin(fmax(fmax(wide * w, tall * h) * 1.12, 24), fmin(w, h));
    int s = size, a = fmin(fmax((x + wide / 2) * w - size / 2, 0), w - s), b = fmin(fmax((y + tall / 2) * h - size / 2, 0), h - s);
    GdkPixbuf *cut = gdk_pixbuf_new_subpixbuf(all, a, b, s, s), *small = gdk_pixbuf_scale_simple(cut, side * 2, side * 2, GDK_INTERP_BILINEAR);
    GdkTexture *t = texture_of(small);
    g_object_unref(small), g_object_unref(cut), g_object_unref(all);
    return t;
}
bool save_png(GdkTexture *t, const char *path) { return gdk_texture_save_to_png(t, path); }

char *as_file(GdkPixbuf *p, bool whole) {
    int w = gdk_pixbuf_get_width(p), h = gdk_pixbuf_get_height(p);
    double k = whole ? 1 : fmin(1568.0 / MAX(w, h), 1);
    // In a folder of its own, because the scene names it after the file.
    char *folder = g_dir_make_tmp("kiln-XXXXXX", NULL);
    if (!folder) return NULL;
    char *to = g_build_filename(folder, whole ? "Picture.png" : "Picture.jpg", NULL);
    int a = MAX(round(w * k), 1), b = MAX(round(h * k), 1);
    // On white, as a .jpg can't be seen through.
    GdkPixbuf *out = whole ? g_object_ref(p) : gdk_pixbuf_composite_color_simple(p, a, b, GDK_INTERP_BILINEAR, 255, 8, 0xffffff, 0xffffff);
    gboolean ok = whole ? gdk_pixbuf_save(out, to, "png", NULL, NULL) : gdk_pixbuf_save(out, to, "jpeg", NULL, "quality", "88", NULL);
    g_object_unref(out);
    g_free(folder);
    if (ok) return to;
    g_free(to);
    return NULL;
}

// Saves what is shown, small. This is on Blood's thread, so that it also works right before the end.
void kiln_window_keep(const uint8_t *path, size_t n) {
    if (!ready) return;
    GdkPixbuf *p = shown_pixbuf();
    if (!p) return;
    double k = fmin(720.0 / gdk_pixbuf_get_width(p), 1);
    GdkPixbuf *small = gdk_pixbuf_composite_color_simple(p, MAX(gdk_pixbuf_get_width(p) * k, 1), MAX(gdk_pixbuf_get_height(p) * k, 1), GDK_INTERP_BILINEAR, 255, 8, 0xffffff, 0xffffff);
    char *to = text_of(path, n);
    gdk_pixbuf_save(small, to, "jpeg", NULL, "quality", "85", NULL);
    g_free(to);
    g_object_unref(small), g_object_unref(p);
}

// ---- Hands. Places go from 0 to 1. Ways are in picture heights both, so that turning feels the same in all directions.

static double here_x, here_y, from_x, from_y;
static bool holding, dragged, touched;
static guint button;
static guint32 last_tap;
static double tap_x, tap_y;

static void moved(uint32_t kind, double x, double y, double dx, double dy) {
    double w = gtk_widget_get_width(canvas), h = gtk_widget_get_height(canvas);
    happened(kind, x / w, y / h, dx / h, dy / h);
}
static void fly(uint32_t now) {
    // Going faster is nothing by itself.
    if (!(now & ~KEY_FAST)) now = 0;
    if (now == flying) return;
    flying = now;
    happened_to(FLY, now, 0, 0, 0, 0);
    light_keys(now);
}
void to_picture(void) { gtk_widget_grab_focus(canvas); }

static void went(double x, double y, GdkModifierType m) {
    // A finger is never quite still when it taps.
    if (!dragged && hypot(x - from_x, y - from_y) < 3) return;
    dragged = true;
    double w = gtk_widget_get_width(canvas), h = gtk_widget_get_height(canvas);
    if (button > 1) moved(SLIDE, from_x, from_y, x - here_x, y - here_y);
    else happened_to(DRAG, !!(m & GDK_SHIFT_MASK), x / w, y / h, (x - from_x) / h, (y - from_y) / h);
    if (button == 1) from_x = x, from_y = y;
}
bool on_canvas(GdkEvent *e, double *x, double *y) {
    double ax, ay;
    graphene_point_t p;
    if (!gdk_event_get_position(e, x, y)) return false;
    gtk_native_get_surface_transform(GTK_NATIVE(window), &ax, &ay);
    if (!gtk_widget_compute_point(window, canvas, &GRAPHENE_POINT_INIT(*x - ax, *y - ay), &p)) return false;
    *x = p.x, *y = p.y;
    return true;
}
static gboolean hands(GtkEventControllerLegacy *_, GdkEvent *e, gpointer __) {
    double x, y;
    GdkEventType t = gdk_event_get_event_type(e);
    bool down = t == GDK_BUTTON_PRESS || t == GDK_TOUCH_BEGIN, up = t == GDK_BUTTON_RELEASE || t == GDK_TOUCH_END || t == GDK_TOUCH_CANCEL;
    if (!down && !up && t != GDK_MOTION_NOTIFY && t != GDK_TOUCH_UPDATE) return FALSE;
    if (!on_canvas(e, &x, &y)) return FALSE;
    if (down && !holding) {
        holding = pressed = true, dragged = false;
        touched = t == GDK_TOUCH_BEGIN;
        button = touched ? 1 : gdk_button_event_get_button(e);
        here_x = from_x = x, here_y = from_y = y;
        // Whoever was typing a number is done with it now.
        to_picture();
        fold_question();
        if (button == 1) moved(PRESS, x, y, 0, 0);
        return TRUE;
    }
    if (up && holding && (touched || gdk_button_event_get_button(e) == button)) {
        holding = pressed = false;
        if (dragged) moved(RELEASE, x, y, 0, 0);
        else {
            int apart;
            g_object_get(gtk_widget_get_settings(canvas), "gtk-double-click-time", &apart, NULL);
            guint32 now = gdk_event_get_time(e);
            bool twice = last_tap && now - last_tap < (guint32)apart && hypot(x - tap_x, y - tap_y) < 6;
            moved(twice ? GO_TO : TAP, x, y, 0, 0);
            last_tap = twice ? 0 : now, tap_x = x, tap_y = y;
        }
        return TRUE;
    }
    if (holding && !down && !up) {
        // A line is as smooth as there are places of it.
        guint n = 0;
        GdkTimeCoord *all = writing() ? gdk_event_get_history(e, &n) : NULL;
        for (guint i = 0; i < n; i++) if (all[i].flags & GDK_AXIS_FLAG_X && all[i].flags & GDK_AXIS_FLAG_Y) {
            double ax, ay, now_x, now_y;
            gdk_event_get_position(e, &now_x, &now_y);
            ax = x + all[i].axes[GDK_AXIS_X] - now_x, ay = y + all[i].axes[GDK_AXIS_Y] - now_y;
            went(ax, ay, gdk_event_get_modifier_state(e));
        }
        g_free(all);
        went(x, y, gdk_event_get_modifier_state(e));
    }
    here_x = x, here_y = y;
    return FALSE;
}

static gboolean scrolled(GtkEventControllerScroll *c, double dx, double dy, gpointer _) {
    GdkModifierType m = gtk_event_controller_get_current_event_state(GTK_EVENT_CONTROLLER(c));
    bool wheel = gtk_event_controller_scroll_get_unit(c) == GDK_SCROLL_UNIT_WHEEL, near = m & GDK_CONTROL_MASK;
    hand_is(wheel);
    double w = gtk_widget_get_width(canvas), h = gtk_widget_get_height(canvas);
    // The picture goes along with the fingers, as a page does.
    if (wheel) happened(NEARER, here_x / w, here_y / h, -0.1 * dy, 0);
    else if (near) happened(NEARER, here_x / w, here_y / h, -3 * dy / h, 0);
    else moved(!flying && m & GDK_SHIFT_MASK ? SLIDE : TURN, here_x, here_y, -dx, -dy);
    return TRUE;
}
static double pinch;
static void pinch_begins(GtkGesture *g, GdkEventSequence *_, gpointer __) { pinch = 1, hand_is(false); }
static void pinched(GtkGestureZoom *g, double scale, gpointer _) {
    double x = here_x, y = here_y;
    gtk_gesture_get_bounding_box_center(GTK_GESTURE(g), &x, &y);
    if (scale > 0) happened(NEARER, x / gtk_widget_get_width(canvas), y / gtk_widget_get_height(canvas), log(scale / pinch), 0);
    pinch = scale > 0 ? scale : pinch;
}

void moves_camera(GtkWidget *w) {
    GtkEventController *c = gtk_event_controller_scroll_new(GTK_EVENT_CONTROLLER_SCROLL_BOTH_AXES);
    ON(c, "scroll", scrolled, NULL);
    gtk_widget_add_controller(w, c);
    GtkGesture *g = gtk_gesture_zoom_new();
    ON(g, "begin", pinch_begins, NULL);
    ON(g, "scale-changed", pinched, NULL);
    gtk_widget_add_controller(w, GTK_EVENT_CONTROLLER(g));
}

// ---- Keys.

bool typing(void) {
    GtkWidget *f = window ? gtk_window_get_focus(GTK_WINDOW(window)) : NULL;
    return f && (GTK_IS_TEXT(f) || (GTK_IS_TEXT_VIEW(f) && gtk_text_view_get_editable(GTK_TEXT_VIEW(f))));
}
// GTK doesn't say whether a key is only still down.
static guint still_down;

static gboolean key_down(GtkEventControllerKey *c, guint key, guint code, GdkModifierType m, gpointer _) {
    if (key == GDK_KEY_Escape && !six_open() && !wall_open() && !in_hand(canvas) && gtk_window_get_focus(GTK_WINDOW(window)) != canvas && typing()) {
        to_picture();
        return TRUE;
    }
    if (typing()) return FALSE;
    if (wall_open()) {
        if (key == GDK_KEY_Escape) leave_wall();
        return key == GDK_KEY_Escape;
    }
    if (six_open()) return six_key(key);
    bool again = still_down == code, more = m & (GDK_CONTROL_MASK | GDK_ALT_MASK | GDK_SUPER_MASK), shift = m & GDK_SHIFT_MASK;
    still_down = code;
    letters_of(gtk_event_controller_key_get_group(c));
    uint32_t bit = more || writing() ? 0 : key_bit(code);
    // Arrows look around while one flies, and go around things otherwise.
    if (bit & KEYS_MOVING || (bit && flying)) {
        fly(flying | bit | (shift ? KEY_FAST : 0));
        return TRUE;
    }
    if (flying && (key == GDK_KEY_Shift_L || key == GDK_KEY_Shift_R)) fly(flying | KEY_FAST);
    // Nobody may say when a key goes up while others are down.
    if (flying && more) fly(0);
    if (more) return FALSE;
    float x = key == GDK_KEY_Left ? -1 : key == GDK_KEY_Right ? 1 : 0, y = key == GDK_KEY_Up ? -1 : key == GDK_KEY_Down ? 1 : 0;
    // The arrows move the camera, where fingers move what it sees.
    if (x || y) happened(shift ? SLIDE : TURN, 0.5, 0.5, -x * 0.05, -y * 0.05);
    else if (key == GDK_KEY_plus || key == GDK_KEY_equal || key == GDK_KEY_KP_Add) happened(NEARER, 0.5, 0.5, 0.1, 0);
    else if (key == GDK_KEY_minus || key == GDK_KEY_KP_Subtract) happened(NEARER, 0.5, 0.5, -0.1, 0);
    else if (key == GDK_KEY_Escape && fold_question()) return TRUE;
    else if (key == GDK_KEY_Escape && controls_open() && !card_out() && !writing()) show_controls(false);
    else if (key == GDK_KEY_Escape && comparing() && !card_out() && !writing()) toggle_compare();
    else if (key == GDK_KEY_Escape) happened(BACK, 0, 0, 0, 0);
    else if (key == GDK_KEY_space && !again) act("play");
    else if ((key == GDK_KEY_f || key == GDK_KEY_F) && !again) happened_to(GO_TO, 1, 0.5, 0.5, 0, 0);
    else if ((key == GDK_KEY_p || key == GDK_KEY_P) && !again) act("pencil");
    else if ((key == GDK_KEY_Return || key == GDK_KEY_KP_Enter) && writing()) happened_to(PENCIL, 1, 0, 0, 0, 0);
    else return FALSE;
    return TRUE;
}
static void key_up(GtkEventControllerKey *c, guint key, guint code, GdkModifierType m, gpointer _) {
    if (still_down == code) still_down = 0;
    uint32_t bit = key_bit(code);
    if (bit) fly(flying & ~bit);
    else if (key == GDK_KEY_Shift_L || key == GDK_KEY_Shift_R) fly(flying & ~KEY_FAST);
}
static void left_canvas(GtkEventControllerFocus *_, gpointer __) { fly(0); }

// ---- What floats on top of it.

static GtkWidget *title, *state, *card, *card_title, *card_text, *player, *player_row, *play, *moment, *toast, *toast_text, *film;
static GtkWidget *view_sign, *redo_button, *back, *help, *undo_button, *view_button, *menu_button, *details_button, *talk_button, *sun_button, *look_button, *to_film, *right_side;
static double done = 1;
static bool playing, away, app, touching;
static uint32_t view_now;
static const char *const view_names[] = {"Rendered", "Rendered When Still", "Plain"}, *const view_signs[] = {"rendered", "when-still", "plain"};
// What undo and redo would do, or nothing.
static char *undoes, *redoes;
void set_touching(bool y) { touching = y; }
bool in_app(void) { return app; }

static bool any_undo(void) { return undoes && *undoes; }
static bool any_redo(void) { return redoes && *redoes; }

// ---- What one can do, by name. The menu, the buttons and the keys all go through these.

static void show_view(int which) {
    view_now = which;
    gtk_image_set_from_paintable(GTK_IMAGE(view_sign), sign(view_signs[which]));
    happened_to(VIEW, which, 0, 0, 0, 0);
}

static void new_scene(void) { leave_wall(); happened(NEW, 0, 0, 0, 0); }
static void new_film(void) { leave_wall(); happened_to(NEW, 2, 0, 0, 0, 0); }
static void split(void) { if (film_open()) happened_to(SHOT, SPLIT_SHOT, 0, 0, 0, 1); }
static void fade(void) { if (film_open()) fade_in(); }
static void end_black(void) { if (film_open()) happened_to(SHOT, FADE_OUT, 0, 0, 0, 1); }
static void add_words(void) { if (film_open()) happened_to(TITLING, ADD_TITLE, 0, 0, 0, 1); }
static void go_to_film(void) { if (film_before()) happened_to(SHOT, TO_FILM, 0, 0, 0, 1); }
static void new_drawing(void) { leave_wall(); happened_to(NEW, 1, 0, 0, 0, 0); }
static void open_scene(void) { choose_file(false); }
static void from_file(void) { if (film_open()) choose_shot(); else choose_file(true); }
static void all_scenes(void) { happened(SCENES, 0, 0, 0, 0); }
static void rename_scene(void) { if (app) gtk_widget_grab_focus(title); }
static void take_pencil(void) { leave_wall(); happened(PENCIL, 0, 0, 0, 0); }
static void agent(void) { leave_wall(); toggle_talk(); }
static void details(void) { leave_wall(); toggle_details(); }
static void beside(void) { leave_wall(); toggle_compare(); }
static void circle(void) {
    leave_wall();
    if (!talk_open()) toggle_talk();
    happened(CIRCLE, 0, 0, 0, 0);
}
static void find(void) { leave_wall(); find_setting(); }
static void sundial(void) { leave_wall(); toggle_sun(); }
static void controls(void) { leave_wall(); show_controls(!controls_open()); }
static void go_home(void) { if (away) happened(HOME, 0, 0, 0, 0); }
static void undo(void) { if (any_undo()) happened(UNDO, 0, 0, 0, 0); }
static void redo(void) { if (any_redo()) happened(REDO, 0, 0, 0, 0); }
static void again(void) { if (touching || shot_picked() || title_picked()) happened(DUPLICATE, 0, 0, 0, 0); }
static void six(void) { if (touching) ask_six(); }
static void take_out(void) { if (touching || key_picked() || sound_picked() || shot_picked() || title_picked()) happened(DELETE, 0, 0, 0, 0); }
static void start_or_stop(void) { if (shown(player)) happened(PLAY, 0, 0, 0, 0); }
static void copy_camera(void) { happened(COPY_CAMERA, 0, 0, 0, 0); }
static void film_(void) { happened_to(MAKE, 0, 0, 0, 0, 0); }
static void quick_film(void) { happened_to(MAKE, 1, 0, 0, 0, 0); }
static void large_picture(void) { happened_to(MAKE, 2, 0, 0, 0, 0); }
static void sprites(void) { happened_to(MAKE, 3, 0, 0, 0, 0); }
static void full_screen(void) { (gtk_window_is_fullscreen(GTK_WINDOW(window)) ? gtk_window_unfullscreen : gtk_window_fullscreen)(GTK_WINDOW(window)); }
static void close_window(void) { gtk_window_close(GTK_WINDOW(window)); }
static void copy_picture(void) { if (photo) gdk_clipboard_set_texture(gtk_widget_get_clipboard(window), photo), note("Picture copied"); }

static void saved(GObject *d, GAsyncResult *r, gpointer t) {
    GError *e = NULL;
    GFile *f = gtk_file_dialog_save_finish(GTK_FILE_DIALOG(d), r, &e);
    if (f) {
        char *p = g_file_get_path(f);
        if (!p || !save_png(t, p)) note("The picture can't be saved there");
        g_free(p);
        g_object_unref(f);
    }
    if (e) g_error_free(e);
    g_object_unref(t);
}
static void save_picture(void) {
    if (!photo) return;
    GtkFileDialog *d = gtk_file_dialog_new();
    char *name = g_strdup(gtk_window_get_title(GTK_WINDOW(window)));
    if (g_str_has_suffix(name, ".json")) name[strlen(name) - 5] = 0;
    char *file = g_strconcat(name, ".png", NULL);
    gtk_file_dialog_set_title(d, "Save Picture");
    gtk_file_dialog_set_initial_name(d, file);
    gtk_file_dialog_save(d, GTK_WINDOW(window), NULL, saved, g_object_ref(photo));
    g_free(name), g_free(file);
    g_object_unref(d);
}

// Files and pictures from elsewhere.
static bool takes(const char *path) {
    static const char *const kinds[] = {".glb", ".obj", ".json", ".svg", ".png", ".jpg", ".jpeg", ".ttf", ".otf", ".wav", ".mp3", ".m4a", ".aac", ".flac", ".aif", ".aiff", ".caf", ".ogg", ".opus", ".mp4", ".mov"};
    char *s = path ? g_ascii_strdown(path, -1) : NULL;
    bool ok = false;
    for (size_t i = 0; s && i < G_N_ELEMENTS(kinds); i++) ok |= g_str_has_suffix(s, kinds[i]);
    g_free(s);
    return ok;
}
static bool take_file(const GValue *v, float x, float y, float exactly) {
    char *p = NULL;
    if (G_VALUE_HOLDS(v, GDK_TYPE_FILE_LIST)) {
        GSList *l = gdk_file_list_get_files(g_value_get_boxed(v));
        p = l ? g_file_get_path(l->data) : NULL;
        g_slist_free(l);
    } else if (G_VALUE_HOLDS(v, GDK_TYPE_TEXTURE)) {
        GdkPixbuf *b = pixbuf_of(g_value_get_object(v));
        p = as_file(b, true);
        g_object_unref(b);
    }
    bool ok = takes(p);
    if (ok) leave_wall(), said(OPEN, p, x, y, exactly);
    g_free(p);
    return ok;
}
static gboolean dropped(GtkDropTarget *_, const GValue *v, double x, double y, gpointer __) { return take_file(v, x / gtk_widget_get_width(canvas), y / gtk_widget_get_height(canvas), 1); }
static void pasted(GObject *c, GAsyncResult *r, gpointer _) {
    const GValue *v = gdk_clipboard_read_value_finish(GDK_CLIPBOARD(c), r, NULL);
    if (v) take_file(v, 0.5, 0.55, 0);
}
static void paste(void) {
    GdkClipboard *c = gtk_widget_get_clipboard(window);
    GdkContentFormats *f = gdk_clipboard_get_formats(c);
    GType t = gdk_content_formats_contain_gtype(f, GDK_TYPE_FILE_LIST) ? GDK_TYPE_FILE_LIST : gdk_content_formats_contain_gtype(f, GDK_TYPE_TEXTURE) ? GDK_TYPE_TEXTURE : G_TYPE_INVALID;
    if (app && t != G_TYPE_INVALID) gdk_clipboard_read_value_async(c, t, G_PRIORITY_DEFAULT, NULL, pasted, NULL);
}

// Everybody presses this. It has nothing to do, and says so.
static void save(void) { note("Saved. Kiln saves every change as you make it."); }
static void focus_thing(void) { leave_wall(); happened_to(GO_TO, 1, 0.5, 0.5, 0, 0); }
static void set_camera(void) { happened(SET_CAMERA, 0, 0, 0, 0); }

static bool sieved;
static void swap_denoiser(void) { happened(DENOISER, 0, 0, 0, 0); }

// Which ones only the app has, and which are for hands that have something.
enum { ALWAYS, IN_APP };
static const struct { const char *name, *says, *keys; void (*f)(void); int where; } acts[] = {
    {"new", "New", "<Control>n", new_scene, IN_APP},
    {"new-drawing", "New Drawing", "<Control><Shift>n", new_drawing, IN_APP},
    {"new-film", "New Film", "<Control><Alt>n", new_film, IN_APP},
    {"open", "Open…", "<Control>o", open_scene, IN_APP},
    {"scenes", "Scenes", "<Control><Shift>o", all_scenes, IN_APP},
    {"rename", "Rename…", "F2", rename_scene, IN_APP},
    {"film", "Make Film", "<Control>r", film_, IN_APP},
    {"quick-film", "Make Quick Film", "<Control><Alt>r", quick_film, IN_APP},
    {"large-picture", "Make Large Picture", "<Control><Shift>r", large_picture, IN_APP},
    {"sprites", "Make Sprite Sheet", "<Control><Shift><Alt>r", sprites, IN_APP},
    {"add-computer", "Add Computer…", NULL, add_place, IN_APP},
    {"remove-computer", "", NULL, remove_place, IN_APP},
    {"undo", "Undo", "<Control>z", undo},
    {"redo", "Redo", "<Control><Shift>z|<Control>y", redo},
    {"duplicate", "Duplicate", "<Control>d", again},
    {"split", "Split Shot", "<Control>b", split},
    {"fade-in", "Fade In", "<Control>t", fade},
    {"fade-out", "Fade Out at the End", NULL, end_black},
    {"add-title", "Add Title", "<Control><Alt>t", add_words},
    {"to-film", "Back to Film", NULL, go_to_film, IN_APP},
    {"six", "Variations", "<Control><Alt>6", six},
    {"delete", "Delete", "Delete|BackSpace", take_out},
    {"copy-picture", "Copy Picture", "<Control>c", copy_picture},
    {"paste", "Paste", "<Control>v", paste, IN_APP},
    {"save", "Save", "<Control>s", save},
    {"save-picture", "Save Picture…", "<Control><Shift>s", save_picture},
    {"copy-camera", "Copy Camera", "<Control><Shift>c", copy_camera},
    {"find", "Find Setting", "<Control>f", find},
    {"agent", "Agent", "<Control>l", agent, IN_APP},
    {"circle", "Circle Something", "<Control><Shift>l", circle, IN_APP},
    {"details", "Details", "<Control>i", details},
    {"sun", "Sun", "<Control><Alt>s", sundial},
    {"look", "Style", "<Control><Alt>k", ask_looks},
    {"compare", "Before and After", "<Control><Alt>b", beside},
    {"focus", "Focus on Selection", NULL, focus_thing},
    {"home", "Reset View", "<Control>0", go_home},
    {"set-camera", "Use This View as Camera", "<Control><Shift>0|<Control>parenright", set_camera},
    {"play", "Play", NULL, start_or_stop},
    {"full-screen", "Full Screen", "F11", full_screen},
    {"pencil", "Pencil", NULL, take_pencil, IN_APP},
    {"from-file", "From a File…", NULL, from_file, IN_APP},
    {"denoiser", "Get Intel's Denoiser", NULL, swap_denoiser, IN_APP},
    {"controls", "Controls", "F1|<Control>question", controls},
    {"close", "Close", "<Control>w|<Control>q", close_window},
};
void act(const char *name) {
    for (size_t i = 0; i < G_N_ELEMENTS(acts); i++) if (!strcmp(acts[i].name, name) && (app || acts[i].where != IN_APP)) return acts[i].f();
}
static void action(GSimpleAction *a, GVariant *_, gpointer f) { ((void (*)(void))f)(); }
static void put_thing(GSimpleAction *_, GVariant *v, gpointer __) { happened_to(PUT, g_variant_get_int32(v), 0.5, 0.55, 0, 0); }
static void view_action(GSimpleAction *a, GVariant *v, gpointer _) {
    leave_wall();
    g_simple_action_set_state(a, v);
    show_view(g_variant_get_int32(v));
    if (!app) return;
    char *s = g_strdup_printf("%d", g_variant_get_int32(v));
    remember("view", s);
    g_free(s);
}
static void place_action(GSimpleAction *a, GVariant *v, gpointer _) {
    g_simple_action_set_state(a, v);
    choose_place(g_variant_get_string(v, NULL));
}
static GSimpleActionGroup *actions;
void place_is(const char *name) { g_simple_action_set_state(G_SIMPLE_ACTION(g_action_map_lookup_action(G_ACTION_MAP(actions), "on")), g_variant_new_string(name)); }
static void add_shortcut(GtkEventController *c, const char *keys, const char *name, GVariant *v) {
    GtkShortcut *s = gtk_shortcut_new(gtk_shortcut_trigger_parse_string(keys), gtk_named_action_new(name));
    if (v) gtk_shortcut_set_arguments(s, v);
    gtk_shortcut_controller_add_shortcut(GTK_SHORTCUT_CONTROLLER(c), s);
}
static void build_actions(void) {
    actions = g_simple_action_group_new();
    GtkEventController *keys = gtk_shortcut_controller_new();
    for (size_t i = 0; i < G_N_ELEMENTS(acts); i++) {
        GSimpleAction *a = g_simple_action_new(acts[i].name, NULL);
        ON(a, "activate", action, acts[i].f);
        g_action_map_add_action(G_ACTION_MAP(actions), G_ACTION(a));
        g_simple_action_set_enabled(a, acts[i].where != IN_APP);
        char *name = g_strconcat("win.", acts[i].name, NULL);
        if (acts[i].keys) add_shortcut(keys, acts[i].keys, name, NULL);
        g_free(name);
    }
    GSimpleAction *v = g_simple_action_new_stateful("view", G_VARIANT_TYPE_INT32, g_variant_new_int32(0)), *p = g_simple_action_new("put", G_VARIANT_TYPE_INT32), *c = g_simple_action_new_stateful("on", G_VARIANT_TYPE_STRING, g_variant_new_string(""));
    ON(v, "activate", view_action, NULL);
    ON(p, "activate", put_thing, NULL);
    ON(c, "activate", place_action, NULL);
    g_simple_action_set_enabled(p, FALSE);
    g_action_map_add_action(G_ACTION_MAP(actions), G_ACTION(v));
    g_action_map_add_action(G_ACTION_MAP(actions), G_ACTION(p));
    g_action_map_add_action(G_ACTION_MAP(actions), G_ACTION(c));
    for (int i = 0; i < 3; i++) add_shortcut(keys, (const char *[]){"<Control>1", "<Control>2", "<Control>3"}[i], "win.view", g_variant_new_int32(i));
    for (int i = 0; i < 7; i++) {
        char *k = g_strdup_printf("<Alt>%d", i + 1);
        add_shortcut(keys, k, "win.put", g_variant_new_int32(i));
        g_free(k);
    }
    // Whoever types gets the keys first.
    gtk_event_controller_set_propagation_phase(keys, GTK_PHASE_BUBBLE);
    gtk_widget_add_controller(window, keys);
    gtk_widget_insert_action_group(window, "win", G_ACTION_GROUP(actions));
}
static void allow(const char *name, bool y) { g_simple_action_set_enabled(G_SIMPLE_ACTION(g_action_map_lookup_action(G_ACTION_MAP(actions), name)), y); }
static void mark(GtkWidget *b, bool y) { (y ? gtk_widget_add_css_class : gtk_widget_remove_css_class)(b, "open"); }
static void mark_now(gpointer _) {
    mark(sun_button, sun_open()), mark(details_button, details_open()), mark(talk_button, talk_open());
}
// The button that opens something shows whether it is open.
void mark_open(void) { if (sun_button) after(0, mark_now, NULL); }

static void refresh(void) {
    allow("undo", any_undo()), allow("redo", any_redo()), allow("home", away), allow("set-camera", away), allow("focus", touching);
    allow("duplicate", touching || shot_picked() || title_picked()), allow("split", film_open()), allow("fade-in", film_open()), allow("fade-out", film_open()), allow("add-title", film_open()), allow("six", touching), allow("delete", touching || key_picked() || sound_picked() || shot_picked() || title_picked()), allow("play", shown(player));
    gtk_widget_set_sensitive(undo_button, any_undo());
    gtk_widget_set_sensitive(redo_button, any_redo());
    char *u = g_strdup_printf("Undo%s%s (Ctrl+Z)", any_undo() ? " " : "", any_undo() ? undoes : ""), *d = g_strdup_printf("Redo%s%s (Ctrl+Shift+Z)", any_redo() ? " " : "", any_redo() ? redoes : "");
    gtk_widget_set_tooltip_text(undo_button, u), gtk_widget_set_tooltip_text(redo_button, d);
    g_free(u), g_free(d);
}
// These take part at any time, so whether something is in hand is looked at when they are pressed.
static void loosen(void) { for (const char *const *n = (const char *const[]){"duplicate", "six", "delete", "split", "fade-in", "fade-out", "add-title", "play", NULL}; *n; n++) allow(*n, true); }

// Entries by the names of what they do. A name with a word before it says something else than usual.
static void entry(GMenu *m, const char *name, const char *says_) {
    for (size_t i = 0; i < G_N_ELEMENTS(acts); i++) if (!strcmp(acts[i].name, name)) {
        char *a = g_strconcat("win.", name, NULL);
        GMenuItem *x = g_menu_item_new(says_ ? says_ : acts[i].says, a);
        if (acts[i].keys) {
            char **k = g_strsplit(acts[i].keys, "|", 2);
            g_menu_item_set_attribute(x, "accel", "s", k[0]);
            g_strfreev(k);
        } else if (!strcmp(name, "play")) g_menu_item_set_attribute(x, "accel", "s", "space");
        else if (!strcmp(name, "focus")) g_menu_item_set_attribute(x, "accel", "s", "f");
        else if (!strcmp(name, "pencil")) g_menu_item_set_attribute(x, "accel", "s", "p");
        g_menu_append_item(m, x);
        g_object_unref(x);
        g_free(a);
    }
}
static GMenu *entries(const char *const *names) {
    GMenu *m = g_menu_new();
    for (; *names; names++) entry(m, *names, NULL);
    return m;
}
static void section(GMenu *m, GMenu *s) { g_menu_append_section(m, NULL, G_MENU_MODEL(s)), g_object_unref(s); }
static void below(GMenu *m, const char *name, GMenu *s) { g_menu_append_submenu(m, name, G_MENU_MODEL(s)), g_object_unref(s); }
#define LIST(...) entries((const char *const[]){__VA_ARGS__, NULL})
static GMenu *views(void) {
    GMenu *m = g_menu_new();
    for (int i = 0; i < 3; i++) {
        char *a = g_strdup_printf("win.view(%d)", i), *k = g_strdup_printf("<Control>%d", i + 1);
        GMenuItem *x = g_menu_item_new(view_names[i], a);
        g_menu_item_set_attribute(x, "accel", "s", k);
        g_menu_append_item(m, x);
        g_object_unref(x), g_free(a), g_free(k);
    }
    return m;
}
static void fill_menu(GtkMenuButton *b, gpointer _) {
    refresh();
    GMenu *m = g_menu_new(), *more = g_menu_new();
    if (app) {
        section(m, LIST("new", "new-drawing", "new-film", "open", "scenes", "save", "rename"));
        GMenu *put = g_menu_new(), *things = g_menu_new(), *make = LIST("film", "quick-film", "large-picture", "sprites");
        const char *const names[] = {"Box", "Ball", "Cylinder", "Cone", "Ring", "Light", "Text"};
        for (int i = 0; i < 7; i++) {
            char *a = g_strdup_printf("win.put(%d)", i), *k = g_strdup_printf("<Alt>%d", i + 1);
            GMenuItem *x = g_menu_item_new(names[i], a);
            g_menu_item_set_attribute(x, "accel", "s", k);
            g_menu_append_item(things, x);
            g_object_unref(x), g_free(a), g_free(k);
        }
        section(put, things), section(put, LIST("pencil", "from-file")), below(put, "Sound", sounds_menu());
        GMenuModel *on = places_menu();
        g_menu_append_submenu(make, "On", on);
        g_object_unref(on);
        below(more, "Add", put), below(more, "Make", make);
    }
    GMenu *edit = g_menu_new(), *steps = g_menu_new(), *view = g_menu_new();
    char *u = any_undo() ? g_strdup_printf("Undo %s", undoes) : NULL, *r = any_redo() ? g_strdup_printf("Redo %s", redoes) : NULL;
    entry(steps, "undo", u), entry(steps, "redo", r);
    g_free(u), g_free(r);
    section(edit, steps), section(edit, LIST("duplicate", "split", "fade-in", "fade-out", "add-title", "six", "delete"));
    section(edit, app ? LIST("copy-camera", "paste", "find") : LIST("copy-camera", "find"));
    if (app) section(view, LIST("agent", "circle"));
    section(view, views()), section(view, LIST("details", "sun", "look", "compare"));
    GMenu *last = LIST("focus", "home", "set-camera");
    entry(last, "play", playing ? "Pause" : NULL), entry(last, "full-screen", NULL);
    section(view, last);
    below(more, "Edit", edit), below(more, "View", view);
    section(m, more);
    section(m, LIST("copy-picture", "save-picture"));
    GMenu *end = g_menu_new();
    if (app) entry(end, "denoiser", sieved ? "Remove Intel's Denoiser" : NULL);
    entry(end, "controls", NULL), entry(end, "close", NULL);
    section(m, end);
    gtk_menu_button_set_menu_model(b, G_MENU_MODEL(m));
    g_object_unref(m);
}
// What leaves Kiln, all in one place.
static void fill_export(GtkMenuButton *b, gpointer _) {
    refresh();
    GMenu *m = g_menu_new();
    section(m, LIST("save-picture", "copy-picture"));
    if (app) {
        GMenu *make = LIST("film", "quick-film", "large-picture", "sprites");
        GMenuModel *on = places_menu();
        g_menu_append_submenu(make, "Make On", on);
        g_object_unref(on);
        section(m, make);
    }
    gtk_menu_button_set_menu_model(b, G_MENU_MODEL(m));
    g_object_unref(m);
}
static void menu_moved(GtkMenuButton *b, GParamSpec *_, gpointer __) { if (!gtk_menu_button_get_active(b)) loosen(), to_picture(); }

static void name_changed(GtkEditable *_, gpointer __);
static void fit_title(void) {
    PangoLayout *l = gtk_widget_create_pango_layout(title, gtk_editable_get_text(GTK_EDITABLE(title)));
    PangoFontDescription *f = pango_font_description_from_string("Bold");
    int w, h;
    pango_layout_set_font_description(l, f);
    pango_layout_get_pixel_size(l, &w, &h);
    pango_font_description_free(f);
    g_object_unref(l);
    gtk_widget_set_size_request(title, CLAMP(w + 20, 54, 300), -1);
}
static void name_changed(GtkEditable *_, gpointer __) { fit_title(); }
static void renamed(GtkWidget *f, gpointer _) { said(RENAME, gtk_editable_get_text(GTK_EDITABLE(f)), 0, 0, 0); }

static GtkWidget *menu_button_of(const char *name, const char *what) {
    GtkWidget *b = gtk_menu_button_new();
    gtk_menu_button_set_child(GTK_MENU_BUTTON(b), image(name, 16));
    gtk_menu_button_set_has_frame(GTK_MENU_BUTTON(b), FALSE);
    gtk_widget_set_focus_on_click(b, FALSE);
    gtk_widget_set_tooltip_text(b, what);
    return b;
}
static void pressed_tool(GtkButton *_, gpointer name) { act(name); }
static GtkWidget *tool_for(const char *name, const char *what) { return tool(strcmp(name, "controls") ? name : "question", what, G_CALLBACK(pressed_tool), (gpointer)name); }

// The system's own buttons to close a window and so on, on the side where they are elsewhere.
static GtkWidget *own_buttons(GtkPackType side) {
    GtkWidget *c = gtk_window_controls_new(side);
    g_object_bind_property(c, "empty", c, "visible", G_BINDING_SYNC_CREATE | G_BINDING_INVERT_BOOLEAN);
    return c;
}

static GtkWidget *scenes_button;
void cover(GtkWidget *w) {
    gtk_widget_add_css_class(w, "fades");
    gtk_widget_set_visible(w, FALSE);
    gtk_overlay_add_overlay(GTK_OVERLAY(over), w);
    present(w, true);
}
static void take_off(gpointer w) { gtk_overlay_remove_overlay(GTK_OVERLAY(over), w); }
void uncover(GtkWidget *w) {
    present(w, false);
    after(330, take_off, w);
}
// The system lets go of what has the keys then, and gives them to the scene's name. So they go back.
static GtkWidget *had_keys, *has_keys;
static gint64 since;
static void other_keys(GtkWindow *w, GParamSpec *_, gpointer __) {
    GtkWidget *f = gtk_window_get_focus(w);
    if (f == has_keys) return;
    gint64 now = g_get_monotonic_time();
    // Not one that they only went through.
    if (has_keys && now - since > 100000) g_set_weak_pointer(&had_keys, has_keys);
    g_set_weak_pointer(&has_keys, f), since = now;
}
static void hand_back(gpointer _) {
    if (g_get_monotonic_time() - since < 300000 && had_keys && gtk_widget_get_mapped(had_keys)) gtk_widget_grab_focus(had_keys);
}
static void other_width(AdwBreakpoint *_, gpointer __) { after(60, hand_back, NULL); }

static GtkWidget *build_header(const char *name) {
    title = field("Name", renamed, NULL);
    gtk_editable_set_text(GTK_EDITABLE(title), name);
    gtk_widget_add_css_class(title, "title");
    gtk_editable_set_editable(GTK_EDITABLE(title), FALSE);
    gtk_widget_set_can_focus(title, FALSE), gtk_widget_set_can_target(title, FALSE);
    ON(title, "changed", name_changed, NULL);
    fit_title();
    state = words("", "soft small");
    gtk_widget_set_margin_start(state, 10);
    GtkWidget *names = column(0, title, state, NULL);
    gtk_widget_set_valign(names, GTK_ALIGN_CENTER);

    view_button = menu_button_of("rendered", "Real light, or plain and quick (Ctrl+1 to Ctrl+3)");
    view_sign = gtk_menu_button_get_child(GTK_MENU_BUTTON(view_button));
    GMenu *v = views();
    gtk_menu_button_set_menu_model(GTK_MENU_BUTTON(view_button), G_MENU_MODEL(v));
    g_object_unref(v);
    GtkWidget *out = menu_button_of("export", "Save a picture, a film or a sprite sheet");
    gtk_menu_button_set_create_popup_func(GTK_MENU_BUTTON(out), fill_export, NULL, NULL);
    menu_button = menu_button_of("menu", "Everything else, with its keys");
    gtk_menu_button_set_create_popup_func(GTK_MENU_BUTTON(menu_button), fill_menu, NULL, NULL);
    ON(view_button, "notify::active", menu_moved, NULL);
    ON(out, "notify::active", menu_moved, NULL);
    ON(menu_button, "notify::active", menu_moved, NULL);
    undo_button = tool_for("undo", "Undo (Ctrl+Z)"), redo_button = tool_for("redo", "Redo (Ctrl+Shift+Z)");
    sun_button = beside_sign(tool_for("sun", "Time of day, and where the light comes from (Ctrl+Alt+S)"), "Sun");
    details_button = beside_sign(tool_for("details", "Everything in the scene, and every setting of it (Ctrl+I)"), "Details");
    scenes_button = beside_sign(tool_for("scenes", "New scene, your scenes and the examples (Ctrl+Shift+O)"), "Scenes");
    talk_button = beside_sign(tool("talk", "Ask the agent to build or change something (Ctrl+L)", G_CALLBACK(pressed_tool), "agent"), "Agent");
    gtk_widget_set_visible(scenes_button, FALSE), gtk_widget_set_visible(talk_button, FALSE);
    GtkWidget *style = look_button = beside_sign(tool_for("look", "Real, cartoon, comic, ink or pixels (Ctrl+Alt+K)"), "Style");
    beside_sign(view_button, "View"), beside_sign(out, "Export");
    GtkWidget *steps = row(0, undo_button, redo_button, NULL), *looks = row(0, view_button, sun_button, style, NULL), *right = row(12, steps, looks, out, row(0, details_button, talk_button, menu_button, NULL), NULL);
    // Where there is no room for the names, the signs stay, and say theirs under the pointer.
    AdwBreakpoint *slim = adw_breakpoint_new(adw_breakpoint_condition_parse("max-width: 1020px"));
    for (GtkWidget **b = (GtkWidget *[]){scenes_button, view_button, sun_button, style, out, details_button, talk_button, NULL}; *b; b++)
        adw_breakpoint_add_setters(slim, g_object_get_data(G_OBJECT(*b), "name"), "visible", FALSE, NULL);
    ON(slim, "apply", other_width, NULL), ON(slim, "unapply", other_width, NULL);
    adw_window_add_breakpoint(ADW_WINDOW(window), slim);
    // It moves the window, and pressed twice it fills the screen, as everywhere else.
    GtkWidget *all = row(4, own_buttons(GTK_PACK_START), scenes_button, names, gap(), right, own_buttons(GTK_PACK_END), NULL), *handle = gtk_window_handle_new();
    room(all, 6, 4);
    gtk_window_handle_set_child(GTK_WINDOW_HANDLE(handle), all);
    gtk_widget_add_css_class(handle, "top");
    return handle;
}

static void build_low(void) {
    card_title = words("", "heading");
    card_text = words("", NULL);
    gtk_label_set_ellipsize(GTK_LABEL(card_text), PANGO_ELLIPSIZE_END);
    gtk_label_set_wrap(GTK_LABEL(card_text), TRUE);
    gtk_label_set_lines(GTK_LABEL(card_text), 8);
    gtk_label_set_max_width_chars(GTK_LABEL(card_text), 60);
    gtk_label_set_selectable(GTK_LABEL(card_text), TRUE);
    gtk_widget_set_focusable(card_text, FALSE);
    GtkWidget *mark = image("wrong", 20);
    gtk_widget_add_css_class(mark, "warning");
    gtk_widget_set_valign(mark, GTK_ALIGN_START);
    GtkWidget *in = row(14, mark, column(4, card_title, card_text, NULL), NULL);
    room(in, 18, 16);
    card = floating(in, NULL);

    play = tool_for("play", "Play");
    moment = words("0.0 s", "numeric");
    gtk_label_set_xalign(GTK_LABEL(moment), 1);
    gtk_label_set_ellipsize(GTK_LABEL(moment), PANGO_ELLIPSIZE_NONE);
    gtk_widget_set_size_request(moment, 48, -1);
    gtk_widget_set_valign(play, GTK_ALIGN_CENTER);
    GtkWidget *speaker = build_speaker(), *right = right_side = column(4, moment, speaker, NULL);
    gtk_widget_set_halign(speaker, GTK_ALIGN_END), gtk_widget_set_valign(right, GTK_ALIGN_CENTER);
    GtkWidget *frames = build_strip();
    player_row = row(8, play, column(1, build_titles(), build_shots(), frames, NULL), right, NULL);
    GtkWidget *both = column(0, player_row, build_shot(), build_title(), build_keys(), build_sounds(), NULL);
    room(both, 12, 8);
    player = floating(both, NULL);

    toast_text = words("", "heading");
    room(toast_text, 18, 9);
    toast = floating(toast_text, "bar");
    low = loose(12);
    place(low, GTK_ALIGN_CENTER, GTK_ALIGN_END);
    room(low, 16, 24);
    for (int i = 0; i < 3; i++) {
        GtkWidget *w = (GtkWidget *[]){toast, card, player}[i];
        gtk_widget_set_halign(w, GTK_ALIGN_CENTER);
        gtk_widget_set_visible(w, FALSE);
        gtk_box_append(GTK_BOX(low), w);
    }
    gtk_overlay_add_overlay(GTK_OVERLAY(over), low);

    // The way back, only while one looks from elsewhere, and the way to help.
    GtkWidget *b = beside_sign(tool_for("home", "Look through the scene's camera again (Ctrl+0)"), "Reset View");
    back = floating(b, "bar pill");
    place(back, GTK_ALIGN_CENTER, GTK_ALIGN_START);
    gtk_widget_set_margin_top(back, 12);
    gtk_widget_set_visible(back, FALSE);
    help = floating(tool_for("controls", "How to move around (F1)"), "round pill");
    place(help, GTK_ALIGN_END, GTK_ALIGN_END);
    room(help, 14, 14);
    to_film = floating(beside_sign(tool_for("to-film", "Back to the film that this scene is in"), "Film"), "bar pill");
    place(to_film, GTK_ALIGN_START, GTK_ALIGN_START);
    gtk_widget_set_margin_top(to_film, 12), gtk_widget_set_margin_start(to_film, 14);
    gtk_widget_set_visible(to_film, FALSE);
    gtk_overlay_add_overlay(GTK_OVERLAY(over), to_film);
    gtk_overlay_add_overlay(GTK_OVERLAY(over), back), gtk_overlay_add_overlay(GTK_OVERLAY(over), help);
}

static GtkWidget *label_in(GtkWidget *w) {
    if (GTK_IS_LABEL(w)) return w;
    EACH(c, w) { GtkWidget *l = label_in(c); if (l) return l; }
    return NULL;
}
void film_changed(void) {
    const char *s = film_before();
    if (s) gtk_label_set_text(GTK_LABEL(label_in(to_film)), s);
    present(to_film, s);
    // The time and the sound stay beside the frames and the lane, below the names.
    gtk_widget_set_margin_top(right_side, film_open() ? 24 + titles_tall() : 0);
    // These are about a scene.
    for (size_t i = 0; i < 5; i++) allow((const char *[]){"sun", "look", "compare", "pencil", "circle"}[i], !film_open() && (i < 3 || app));
    allow("put", app && !film_open());
    gtk_widget_set_sensitive(sun_button, !film_open()), gtk_widget_set_sensitive(look_button, !film_open());
    if (app) fit_tools();
}

void make_room(void) {
    gtk_widget_set_margin_start(low, 16 + details_left());
    gtk_widget_set_margin_end(low, 16 + talk_room() + details_right());
    gtk_widget_set_margin_start(back, details_left()), gtk_widget_set_margin_end(back, talk_room() + details_right());
    gtk_widget_set_margin_start(to_film, 14 + details_left());
    gtk_widget_set_margin_end(help, 14 + talk_room() + details_right());
    place_jobs();
    place_questions();
    fit_keys();
    fit_controls(), fit_shelf();
    make_way();
}

// ---- The end of it.

static void leave(bool stop) {
    happened(CLOSED, stop, 0, 0, 0);
    gtk_widget_set_visible(window, FALSE);
}
static void answered(AdwAlertDialog *_, const char *what, gpointer __) {
    if (!strcmp(what, "stop")) leave(true);
    else if (!strcmp(what, "keep")) leave(false);
}
static gboolean closing(GtkWindow *_, gpointer __) {
    if (app && (talk_busy() || who_works())) {
        char *s = g_strdup_printf("%s is still working", who_works() ? who_works() : talk_name());
        AdwAlertDialog *a = ADW_ALERT_DIALOG(adw_alert_dialog_new(s, "It can go on without the window. When you open Kiln again, you see how far it is."));
        g_free(s);
        adw_alert_dialog_add_responses(a, "cancel", "Cancel", "stop", "Stop", "keep", "Keep Working", NULL);
        adw_alert_dialog_set_response_appearance(a, "stop", ADW_RESPONSE_DESTRUCTIVE);
        adw_alert_dialog_set_response_appearance(a, "keep", ADW_RESPONSE_SUGGESTED);
        adw_alert_dialog_set_default_response(a, "keep");
        adw_alert_dialog_set_close_response(a, "cancel");
        ON(a, "response", answered, NULL);
        adw_dialog_present(ADW_DIALOG(a), window);
    } else leave(false);
    return TRUE;
}
static void covered(GtkWindow *w, GParamSpec *_, gpointer __) { happened(SEEN, !gtk_window_is_suspended(w), 0, 0, 0); }
static void other_window(GtkWindow *w, GParamSpec *_, gpointer __) { if (!gtk_window_is_active(w)) fly(0), still_down = 0; }
static void other_scale(GObject *_, GParamSpec *__, gpointer ___) { tell_size(NULL); }

static const char STYLE[] =
    ".float { background-color: @popover_bg_color; color: @popover_fg_color; border-radius: 18px; box-shadow: 0 0 0 1px alpha(black, 0.09), 0 2px 5px alpha(black, 0.12), 0 6px 20px alpha(black, 0.16); transition: opacity 180ms; }"
    ".float.bar, .float.round { border-radius: 999px; }"
    ".top { background: @window_bg_color; color: @window_fg_color; }"
    ".top windowcontrols button { min-width: 24px; min-height: 24px; margin: 0 5px; }"
    ".top button.flat, .top menubutton > button { min-width: 18px; min-height: 32px; padding: 0 8px; border-radius: 9px; font-weight: 500; }"
    ".float button.named { min-width: 0; min-height: 44px; padding: 2px 6px; border-radius: 10px; }"
    ".named .name, .name { font-size: 0.75em; font-weight: normal; }"
    ".float.wide-bar { border-radius: 24px; }"
    ".away { opacity: 0; }"
    "entry.title { background: none; box-shadow: none; outline: none; font-weight: bold; min-height: 24px; padding: 0 10px; }"
    "entry.title:focus-within { background: alpha(currentColor, 0.08); border-radius: 999px; }"
    ".float scale { padding: 12px 8px; }"
    ".tools button.beside { font-weight: 500; min-height: 28px; padding: 0 8px; border-radius: 9px; }"
    "button.piece { min-width: 60px; min-height: 62px; padding: 0 0 2px; border-radius: 12px; }"
    "button.piece image { transition: transform 140ms; } button.piece:hover image { transform: scale(1.09); }"
    ".pill > button { min-height: 34px; min-width: 34px; padding: 0; border-radius: 999px; } .pill > button.beside { padding: 0 14px 0 11px; }"
    ".float scale > trough > highlight { background: alpha(currentColor, 0.8); }"
    "button.on, button.on:hover { background: alpha(currentColor, 0.16); }"
    ".soft { color: alpha(currentColor, 0.62); }"
    ".small { font-size: 0.85em; }"
    ".warning { color: @warning_color; }"
    ".numeric { font-feature-settings: \"tnum\"; }"
    ".bold { font-weight: 600; }"
    ".large { font-size: 1.15em; }"
    ".huge { font-size: 44px; font-weight: 600; }"
    ".over-picture { color: white; text-shadow: 0 1px 10px alpha(black, 0.6); transition: opacity 180ms; }"
    "button.small-tool { min-width: 22px; min-height: 22px; padding: 0; border-radius: 999px; }"
    "entry.number { min-height: 26px; padding: 0 6px; font-size: 10.5pt; font-feature-settings: \"tnum\"; }"
    ".details dropdown > button { min-height: 26px; padding: 0 8px; font-size: 0.92em; }"
    ".details dropdown { min-height: 26px; }"
    ".details switch { transform: scale(0.8); }"
    ".unset { opacity: 0.62; }"
    ".thing { padding: 7px 10px; border-radius: 12px; }"
    ".top button.open { background: alpha(currentColor, 0.13); }"
    ".thing.on { background: alpha(currentColor, 0.1); color: inherit; }"
    ".box { background: alpha(currentColor, 0.08); border-radius: 18px; }"
    ".box textview, .box textview text, .chat, .chat text { background: none; }"
    "button.spot { background: @accent_bg_color; color: @accent_fg_color; border: 2px solid white; border-radius: 999px; padding: 0; min-width: 28px; min-height: 28px; box-shadow: 0 1px 5px alpha(black, 0.45); }"
    ".fades { transition: opacity 180ms; }"
    "button.tile, button.shot { padding: 0; background: none; box-shadow: none; }"
    ".key { background: alpha(currentColor, 0.12); border-radius: 7px; font-weight: 600; min-width: 26px; min-height: 26px; padding: 0 7px; }"
    ".key.lit { background: @accent_bg_color; color: @accent_fg_color; }"
    "progressbar.thin > trough, progressbar.thin > trough > progress { min-height: 3px; }"
    "progressbar.held > trough > progress { background: alpha(currentColor, 0.4); }"
    "button.curve { padding: 0; min-width: 28px; min-height: 28px; }"
    ".strip-row dropdown > button, .strip-row button { min-height: 28px; }"
    "button.think > box { padding: 0; } menubutton.think > button { padding: 0 4px; font-weight: normal; font-size: 0.92em; min-height: 26px; }";

int32_t kiln_window_open(const uint8_t *name, size_t n, uint32_t w, uint32_t h, uint32_t quietly, uint8_t *err, size_t cap) {
    const char *why = find_gtk();
    if (why) return fail(err, cap, why);
    // Numbers keep their point for everyone else in this program.
    gtk_disable_setlocale();
    setlocale(LC_ALL, "");
    setlocale(LC_NUMERIC, "C");
    g_set_prgname("org.kiln.Kiln");
    g_set_application_name("Kiln");
    if (!gtk_init_check()) return fail(err, cap, "there is no screen to open a window on; `kiln render` needs none");
    adw_init();
    ready = true;
    look(STYLE);
    double wide = 1200, tall = 860;
    GListModel *all = gdk_display_get_monitors(gdk_display_get_default());
    GdkMonitor *m = g_list_model_get_item(all, 0);
    if (m) {
        GdkRectangle r;
        gdk_monitor_get_geometry(m, &r);
        wide = fmin(wide, r.width * 0.85), tall = fmin(tall, r.height * 0.85);
        g_object_unref(m);
    }
    double k = fmin(wide / w, tall / h);
    char *s = text_of(name, n);
    window = adw_window_new();
    gtk_window_set_title(GTK_WINDOW(window), s);
    gtk_window_set_icon_name(GTK_WINDOW(window), "org.kiln.Kiln");
    gtk_window_set_default_size(GTK_WINDOW(window), fmax(round(w * k), 640), fmax(round(h * k), 460));
    gtk_widget_set_size_request(window, 760, 460);
    over = gtk_overlay_new();
    canvas = picture_view();
    gtk_widget_set_hexpand(canvas, TRUE), gtk_widget_set_vexpand(canvas, TRUE);
    gtk_overlay_set_child(GTK_OVERLAY(over), canvas);
    gtk_accessible_update_property(GTK_ACCESSIBLE(canvas), GTK_ACCESSIBLE_PROPERTY_LABEL, "Picture of the scene", -1);

    GtkEventController *c = gtk_event_controller_legacy_new();
    ON(c, "event", hands, NULL);
    gtk_widget_add_controller(canvas, c);
    moves_camera(canvas);
    for (int i = 0; i < 2; i++) {
        c = gtk_event_controller_key_new();
        ON(c, "key-pressed", key_down, NULL);
        ON(c, "key-released", key_up, NULL);
        gtk_widget_add_controller(i ? window : canvas, c);
    }
    c = gtk_event_controller_focus_new();
    ON(c, "leave", left_canvas, NULL);
    gtk_widget_add_controller(canvas, c);
    build_actions();

    // From what is closest to the picture to what lies over everything.
    build_low();
    build_sun();
    build_compare();
    build_touch();
    build_controls();
    build_details();
    build_six();
    GtkWidget *top = build_header(s);
    gtk_widget_set_vexpand(over, TRUE);
    adw_window_set_content(ADW_WINDOW(window), column(0, top, over, NULL));
    g_free(s);
    refresh();
    loosen();
    ON(window, "close-request", closing, NULL);
    ON(window, "notify::suspended", covered, NULL);
    ON(window, "notify::is-active", other_window, NULL);
    ON(window, "notify::focus-widget", other_keys, NULL);
    ON(canvas, "notify::scale-factor", other_scale, NULL);
    gtk_window_present(GTK_WINDOW(window));
    ON(gtk_native_get_surface(GTK_NATIVE(window)), "notify::scale", other_scale, NULL);
    to_picture();
    return 0;
}

static GMainLoop *loop;
// Comes back after `kiln_window_close`.
void kiln_window_run(void) {
    if (!ready) return;
    loop = g_main_loop_new(NULL, FALSE);
    g_main_loop_run(loop);
}
static void read_close(Note *_) {
    gtk_widget_set_visible(window, FALSE);
    g_main_loop_quit(loop);
}
void kiln_window_close(void) { later(read_close, note_of(NULL, 0)); }

static void read_progress(Note *n) {
    done = n->x;
    char *s = done < 1 ? g_strdup_printf("Rendering %d%%", (int)(done * 100)) : g_strdup("Finished");
    gtk_label_set_text(GTK_LABEL(state), s);
    g_free(s);
}
void kiln_window_progress(float x) {
    Note *n = note_of(NULL, 0);
    if (n) n->x = x;
    later(read_progress, n);
}

static void read_away(Note *n) { away = n->a, allow("home", away), present(back, away); }
static void read_denoiser(Note *n) { sieved = n->a; }
void kiln_window_denoiser(uint32_t here) {
    Note *n = note_of(NULL, 0);
    if (n) n->a = here;
    later(read_denoiser, n);
}
void kiln_window_away(uint32_t y) {
    Note *n = note_of(NULL, 0);
    if (n) n->a = y;
    later(read_away, n);
}

// The moment shown. Without a duration there is nothing to play.
typedef struct { double time, duration; } Clock;
static void read_clock(Note *n) {
    Clock *c = (Clock *)n->s;
    present(player, c->duration > 0);
    strip_shows(c->time, c->duration);
    char *s = g_strdup_printf("%.1f s", c->time);
    gtk_label_set_text(GTK_LABEL(moment), s);
    g_free(s);
    if (playing == n->a) return;
    playing = n->a;
    set_sign(play, playing ? "pause" : "play");
    says(play, playing ? "Pause" : "Play");
}
void kiln_window_clock(double time, double duration, uint32_t is_playing) {
    Note *n = note_of(NULL, 0);
    if (n) n->s = g_malloc0(sizeof(Clock)), *(Clock *)n->s = (Clock){time, duration}, n->a = is_playing;
    later(read_clock, n);
}

// Shows a card with what is wrong, or takes it away if there is no title.
static void read_say(Note *n) {
    if (*n->s) {
        gtk_label_set_text(GTK_LABEL(card_title), n->s);
        gtk_label_set_text(GTK_LABEL(card_text), n->t);
        gtk_accessible_announce(GTK_ACCESSIBLE(window), n->s, GTK_ACCESSIBLE_ANNOUNCEMENT_PRIORITY_MEDIUM);
    }
    present(card, *n->s);
}
static Note *note_said(const uint8_t *a, size_t an, const uint8_t *b, size_t bn) {
    Note *n = note_of(NULL, 0);
    if (n) n->s = text_of(a, an), n->t = text_of(b, bn);
    return n;
}
void kiln_window_say(const uint8_t *t, size_t a, const uint8_t *w, size_t b) { later(read_say, note_said(t, a, w, b)); }

static guint toast_ends;
static gboolean toast_over(gpointer _) {
    toast_ends = 0;
    present(toast, false);
    return G_SOURCE_REMOVE;
}
void note(const char *s) {
    gtk_label_set_text(GTK_LABEL(toast_text), s);
    gtk_widget_set_tooltip_text(toast, s);
    present(toast, true);
    gtk_accessible_announce(GTK_ACCESSIBLE(window), s, GTK_ACCESSIBLE_ANNOUNCEMENT_PRIORITY_MEDIUM);
    if (toast_ends) g_source_remove(toast_ends);
    toast_ends = g_timeout_add(5000, toast_over, NULL);
}
static void read_note(Note *n) { note(n->s); }
void kiln_window_note(const uint8_t *s, size_t n) { later(read_note, note_said(s, n, NULL, 0)); }

static void read_steps(Note *n) {
    g_free(undoes), g_free(redoes);
    undoes = n->s, redoes = n->t;
    n->s = n->t = NULL;
    if (any_undo()) hide_shelf();
    refresh();
    loosen();
}
void kiln_window_steps(const uint8_t *u, size_t a, const uint8_t *r, size_t b) { later(read_steps, note_said(u, a, r, b)); }

// ---- What is remembered from one time to the next, by the app alone.

static char *memory_file(void) {
    const char *m = g_getenv("KILN_MEMORY");
    return m ? g_build_filename(m, "window.ini", NULL) : g_build_filename(g_get_home_dir(), ".local/share/kiln/window.ini", NULL);
}
char *remembered(const char *key) {
    GKeyFile *k = g_key_file_new();
    char *f = memory_file(), *s = app && g_key_file_load_from_file(k, f, G_KEY_FILE_NONE, NULL) ? g_key_file_get_string(k, "window", key, NULL) : NULL;
    g_free(f), g_key_file_free(k);
    return s;
}
void remember(const char *key, const char *value) {
    if (!app) return;
    GKeyFile *k = g_key_file_new();
    char *f = memory_file();
    g_key_file_load_from_file(k, f, G_KEY_FILE_NONE, NULL);
    g_key_file_set_string(k, "window", key, value);
    g_key_file_save_to_file(k, f, NULL);
    g_free(f), g_key_file_free(k);
}

// Turns the window of one scene into that of the app, before it runs.
void kiln_window_furnish(void) {
    if (!ready) return;
    app = true;
    for (size_t i = 0; i < G_N_ELEMENTS(acts); i++) if (acts[i].where == IN_APP) allow(acts[i].name, true);
    allow("put", true);
    char *last = remembered("view");
    if (last && (*last == '1' || *last == '2')) {
        g_simple_action_set_state(G_SIMPLE_ACTION(g_action_map_lookup_action(G_ACTION_MAP(actions), "view")), g_variant_new_int32(*last - '0'));
        show_view(*last - '0');
    }
    g_free(last);
    build_jobs();
    build_questions();
    build_talk();
    build_home();
    film = tool_for("film", "Make Film");
    gtk_widget_set_valign(film, GTK_ALIGN_CENTER);
    gtk_box_append(GTK_BOX(player_row), film);
    build_places(film);
    gtk_widget_set_visible(scenes_button, TRUE), gtk_widget_set_visible(talk_button, TRUE);
    gtk_editable_set_editable(GTK_EDITABLE(title), TRUE);
    gtk_widget_set_can_focus(title, TRUE), gtk_widget_set_can_target(title, TRUE);
    gtk_widget_set_tooltip_text(title, "Rename");
    g_object_set_data_full(G_OBJECT(title), "was", g_strdup(gtk_editable_get_text(GTK_EDITABLE(title))), g_free);
    GtkDropTarget *d = gtk_drop_target_new(G_TYPE_INVALID, GDK_ACTION_COPY);
    gtk_drop_target_set_gtypes(d, (GType[]){GDK_TYPE_FILE_LIST, GDK_TYPE_TEXTURE}, 2);
    ON(d, "drop", dropped, NULL);
    gtk_widget_add_controller(canvas, GTK_EVENT_CONTROLLER(d));
    to_picture();
}

// Whether the pencil is in hand.
static void read_pencil(Note *n) {
    gtk_widget_set_cursor_from_name(canvas, n->a ? "crosshair" : NULL);
    light_pencil(n->a == 1);
    light_circle(n->a == 2);
    if (n->a) hide_shelf(), fly(0);
}
void kiln_window_pencil(uint32_t y) {
    pencil = y;
    Note *n = note_of(NULL, 0);
    if (n) n->a = y;
    later(read_pencil, n);
}

static void read_title(Note *n) {
    gtk_window_set_title(GTK_WINDOW(window), n->s);
    set_field(title, n->s);
    fit_title();
    hide_shelf();
}
void kiln_window_retitle(const uint8_t *s, size_t n) { later(read_title, note_said(s, n, NULL, 0)); }
static void read_copy(Note *n) { gdk_clipboard_set_text(gtk_widget_get_clipboard(window), n->s); }
// Only a Mac can show films as they are made without rays.
void kiln_window_view(uint32_t which) { (void)which; }
void kiln_window_copy(const uint8_t *s, size_t n) { later(read_copy, note_said(s, n, NULL, 0)); }

// Saves what the window looks like. It draws itself once more for that, so it also works where nothing can look at screens.
typedef struct { GMutex lock; GCond done; char *path; int state; } Shot;
static void read_shot(Note *n) {
    Shot *x = *(Shot **)n->s;
    int w = gtk_widget_get_width(window), h = gtk_widget_get_height(window);
    GdkPaintable *p = gtk_widget_paintable_new(window);
    GtkSnapshot *s = gtk_snapshot_new();
    double k = gdk_surface_get_scale(gtk_native_get_surface(GTK_NATIVE(window)));
    gtk_snapshot_scale(s, k, k);
    gdk_paintable_snapshot(p, s, w, h);
    GskRenderNode *node = gtk_snapshot_free_to_node(s);
    GdkTexture *t = node ? gsk_renderer_render_texture(gtk_native_get_renderer(GTK_NATIVE(window)), node, &GRAPHENE_RECT_INIT(0, 0, w * k, h * k)) : NULL;
    bool ok = t && save_png(t, x->path);
    if (t) g_object_unref(t);
    if (node) gsk_render_node_unref(node);
    g_object_unref(p);
    g_mutex_lock(&x->lock);
    x->state = ok ? 1 : 2;
    g_cond_signal(&x->done);
    g_mutex_unlock(&x->lock);
}
int32_t kiln_window_shot(const uint8_t *path, size_t n, uint8_t *err, size_t cap) {
    if (!ready) return -1;
    Shot x = {.path = text_of(path, n)};
    g_mutex_init(&x.lock), g_cond_init(&x.done);
    Note *q = note_of(NULL, 0);
    q->s = g_malloc0(sizeof(Shot *)), *(Shot **)q->s = &x;
    later(read_shot, q);
    g_mutex_lock(&x.lock);
    while (!x.state) g_cond_wait(&x.done, &x.lock);
    g_mutex_unlock(&x.lock);
    g_free(x.path);
    return x.state == 1 ? 0 : fail(err, cap, "the picture of the window can't be saved there");
}
#endif
