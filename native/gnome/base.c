// What all parts of the window use: JSON, notes from one thread to the other, icons, and controls put together.
#include "gnome.h"
#if HAS_GTK
#include <stdarg.h>
#include <stdlib.h>

const GdkRGBA WHITE = {1, 1, 1, 1}, YELLOW = {0.96, 0.76, 0.07, 1}, DARK = {0.1, 0.1, 0.1, 1};
bool quiet;

// ---- JSON. It comes from Blood, so it is well made.

static const char *skip(const char *s, const char *end) {
    while (s < end && (*s == ' ' || *s == '\n' || *s == '\t' || *s == '\r')) s++;
    return s;
}

static char *read_text(const char **at, const char *end) {
    const char *s = *at + 1;
    GString *out = g_string_new(NULL);
    while (s < end && *s != '"') {
        if (*s != '\\') {
            const char *from = s;
            while (s < end && *s != '"' && *s != '\\') s++;
            g_string_append_len(out, from, s - from);
            continue;
        }
        if (++s >= end) break;
        char c = *s++;
        if (c == 'u' && end - s >= 4) {
            char hex[5] = {s[0], s[1], s[2], s[3], 0};
            gunichar u = strtoul(hex, NULL, 16);
            s += 4;
            if (u >= 0xD800 && u < 0xDC00 && end - s >= 6 && s[0] == '\\' && s[1] == 'u') {
                char low[5] = {s[2], s[3], s[4], s[5], 0};
                u = 0x10000 + ((u - 0xD800) << 10) + (strtoul(low, NULL, 16) - 0xDC00);
                s += 6;
            }
            char utf[7] = {0};
            g_unichar_to_utf8(u ? u : 0xFFFD, utf);
            g_string_append_len(out, utf, strlen(utf));
        } else {
            char one = c == 'n' ? '\n' : c == 't' ? '\t' : c == 'r' ? '\r' : c == 'b' ? '\b' : c == 'f' ? '\f' : c;
            g_string_append_len(out, &one, 1);
        }
    }
    *at = s < end ? s + 1 : end;
    return g_string_free_and_steal(out);
}

static J *read_part(const char **at, const char *end) {
    const char *s = skip(*at, end);
    J *j = g_malloc0(sizeof(J));
    j->raw = s;
    if (s >= end) j->kind = 'z';
    else if (*s == '"') j->kind = 's', j->text = read_text(&s, end);
    else if (*s == '{' || *s == '[') {
        bool named = *s == '{';
        int space = 0;
        j->kind = *s++;
        while ((s = skip(s, end)) < end && *s != '}' && *s != ']') {
            if (*s == ',') { s++; continue; }
            char *key = NULL;
            if (named) {
                key = read_text(&s, end);
                s = skip(s, end);
                if (s < end && *s == ':') s++;
            }
            if (j->count == space) {
                space = space ? 2 * space : 8;
                j->all = g_realloc(j->all, space * sizeof *j->all);
                if (named) j->keys = g_realloc(j->keys, space * sizeof *j->keys);
            }
            if (named) j->keys[j->count] = key;
            j->all[j->count++] = read_part(&s, end);
        }
        if (s < end) s++;
    } else {
        const char *from = s;
        while (s < end && !strchr(",]} \n\t\r", *s)) s++;
        j->kind = *from == 't' || *from == 'f' ? 'b' : *from == 'n' ? 'z' : 'n';
        if (j->kind == 'b') j->number = *from == 't';
        // The same everywhere, also where numbers have a comma.
        if (j->kind == 'n') j->number = g_ascii_strtod(from, NULL);
    }
    j->len = s - j->raw;
    *at = s;
    return j;
}

J *read_json(const uint8_t *bytes, size_t n) {
    if (!n) return NULL;
    // Everything in it points into this copy, which goes when the first of them does.
    char *own = g_malloc0(n + 1);
    memcpy(own, bytes, n);
    const char *s = own;
    J *j = read_part(&s, own + n);
    j->raw = own;
    return j;
}
static void free_part(J *j) {
    if (!j) return;
    for (int i = 0; i < j->count; i++) {
        free_part(j->all[i]);
        if (j->keys) g_free(j->keys[i]);
    }
    g_free(j->all), g_free(j->keys), g_free(j->text), g_free(j);
}
void free_json(J *j) {
    if (!j) return;
    char *own = (char *)j->raw;
    free_part(j);
    g_free(own);
}
J *in(J *j, const char *key) {
    if (j && j->keys) for (int i = 0; i < j->count; i++) if (!strcmp(j->keys[i], key)) return j->all[i];
    return NULL;
}
J *nth(J *j, int i) { return j && i >= 0 && i < j->count ? j->all[i] : NULL; }
int many(J *j) { return j ? j->count : 0; }
const char *text(J *j) { return j && j->text ? j->text : ""; }
double number(J *j) { return j ? j->number : 0; }
bool yes(J *j) { return number(j) != 0; }
const char *text_in(J *j, const char *key) { return text(in(j, key)); }
double number_in(J *j, const char *key) { return number(in(j, key)); }
bool yes_in(J *j, const char *key) { return yes(in(j, key)); }
bool same_json(J *a, J *b) { return a == b || (a && b && a->len == b->len && !memcmp(a->raw, b->raw, a->len)); }

// ---- Notes.

char *text_of(const uint8_t *s, size_t n) { return g_utf8_make_valid(n ? (const char *)s : "", n); }

Note *note_with(const uint8_t *json, size_t n) {
    if (!ready) return NULL;
    Note *x = g_malloc0(sizeof(Note));
    x->d = read_json(json, n);
    return x;
}
Note *note_of(const float *f, size_t n) {
    if (!ready) return NULL;
    Note *x = g_malloc0(sizeof(Note));
    x->f = g_malloc0((n + 1) * 4), x->n = n;
    if (n) memcpy(x->f, f, n * 4);
    return x;
}
typedef struct { void (*read)(Note *); Note *n; } Post;
static gboolean deliver(gpointer p) {
    Post *q = p;
    q->read(q->n);
    free_json(q->n->d);
    g_free(q->n->f), g_free(q->n->s), g_free(q->n->t);
    if (q->n->photo) g_object_unref(q->n->photo);
    g_free(q->n);
    g_free(q);
    return G_SOURCE_REMOVE;
}
// In the order they were sent, and before the window draws again.
void later(void (*read)(Note *), Note *n) {
    if (!n) return;
    Post *q = g_malloc0(sizeof(Post));
    q->read = read, q->n = n;
    g_idle_add_full(G_PRIORITY_DEFAULT, deliver, q, NULL);
}
typedef struct { void (*f)(gpointer); gpointer data; } Once;
static gboolean once(gpointer p) {
    Once *o = p;
    o->f(o->data);
    g_free(o);
    return G_SOURCE_REMOVE;
}
void after(guint ms, void (*f)(gpointer), gpointer data) {
    Once *o = g_malloc0(sizeof(Once));
    o->f = f, o->data = data;
    if (ms) g_timeout_add(ms, once, o);
    else g_idle_add(once, o);
}

GdkTexture *photo_of(const uint8_t *rgba, size_t n, uint32_t w, uint32_t h) {
    if (!ready || !w || !h || n < (size_t)w * h * 4) return NULL;
    GBytes *b = g_bytes_new(rgba, (size_t)w * h * 4);
    GdkTexture *t = gdk_memory_texture_new(w, h, GDK_MEMORY_R8G8B8A8, b, (gsize)w * 4);
    g_bytes_unref(b);
    return t;
}

// ---- Icons. Systems differ in which ones they have, so Kiln has its own, in the manner of GNOME's: 16 by 16, in the
// colour of the text around them.

typedef struct { const char *name, *line, *body; float wide, dash; } Drawing;
// GTK refuses a path with a space at its end.
#define CIRCLE_AT(x, y, r) " M" #x " " #y " m0 -" #r " a" #r " " #r " 0 1 1 -0.01 0 z"
#define ROUND "M8 2 A6 6 0 1 1 7.99 2 Z"
#define HAND "M5 9 V4.2 A1 1 0 0 1 7 4.2 V3 A1 1 0 0 1 9 3 V3.8 A1 1 0 0 1 11 3.8 V5.6 A1 1 0 0 1 13 5.6 V10 C13 13 11.2 14.5 8.8 14.5 C6.5 14.5 5.3 13.2 4.4 11.6 L2.7 8.9 A1 1 0 0 1 4.3 7.7 Z"
static const Drawing drawings[] = {
    {"undo", "M6 3 L2.5 6.5 L6 10 M3 6.5 H10 A3.5 3.5 0 0 1 10 13.5 H7"},
    {"redo", "M10 3 L13.5 6.5 L10 10 M13 6.5 H6 A3.5 3.5 0 0 0 6 13.5 H9"},
    {"export", "M8 10 V2 M5 4.8 L8 1.8 L11 4.8 M4.5 7 H3 V14 H13 V7 H11.5"},
    {"six", "M1.8 3 H5 V7 H1.8 Z M6.4 3 H9.6 V7 H6.4 Z M11 3 H14.2 V7 H11 Z M1.8 9 H5 V13 H1.8 Z M6.4 9 H9.6 V13 H6.4 Z M11 9 H14.2 V13 H11 Z", NULL, 1.2},
    {"rendered", ROUND, "M8 2 A6 6 0 0 0 8 14 Z"},
    {"when-still", ROUND, NULL, 1.6, 2.36},
    {"plain", ROUND},
    {"sun", CIRCLE_AT(8, 8, 2.9) " M8 1 V2 M8 14 V15 M1 8 H2 M14 8 H15 M3.05 3.05 L3.8 3.8 M12.2 12.2 L12.95 12.95 M3.05 12.95 L3.8 12.2 M12.2 3.8 L12.95 3.05"},
    {"look", "M13.6 2.4 L8.2 7.8", "M6.6 7.6 L8.5 9.5 C8.9 12.4 6 14 2 13.5 C3.5 12.5 3 11 3.6 9.4 C4.2 8 5.5 7.4 6.6 7.6 Z", 2},
    {"home", CIRCLE_AT(8, 8, 2.3) " M2 5 V3 A1 1 0 0 1 3 2 H5 M11 2 H13 A1 1 0 0 1 14 3 V5 M14 11 V13 A1 1 0 0 1 13 14 H11 M5 14 H3 A1 1 0 0 1 2 13 V11"},
    {"details", "M1.5 3.5 H8.6 M12.4 3.5 H14.5 M1.5 8 H3.1 M6.9 8 H14.5 M1.5 12.5 H9.1 M12.9 12.5 H14.5 " CIRCLE_AT(10.5, 3.5, 1.8) CIRCLE_AT(5, 8, 1.8) CIRCLE_AT(11, 12.5, 1.8), NULL, 1.4},
    {"scenes", NULL, "M3 2 H6 A1 1 0 0 1 7 3 V6 A1 1 0 0 1 6 7 H3 A1 1 0 0 1 2 6 V3 A1 1 0 0 1 3 2 Z M10 2 H13 A1 1 0 0 1 14 3 V6 A1 1 0 0 1 13 7 H10 A1 1 0 0 1 9 6 V3 A1 1 0 0 1 10 2 Z M3 9 H6 A1 1 0 0 1 7 10 V13 A1 1 0 0 1 6 14 H3 A1 1 0 0 1 2 13 V10 A1 1 0 0 1 3 9 Z M10 9 H13 A1 1 0 0 1 14 10 V13 A1 1 0 0 1 13 14 H10 A1 1 0 0 1 9 13 V10 A1 1 0 0 1 10 9 Z"},
    {"talk", "M4 2.5 H12 A2 2 0 0 1 14 4.5 V9 A2 2 0 0 1 12 11 H8 L4.7 14 V11 H4 A2 2 0 0 1 2 9 V4.5 A2 2 0 0 1 4 2.5 Z"},
    {"menu", "M3 4 H13 M3 8 H13 M3 12 H13", NULL, 2},
    {"close", "M4 4 L12 12 M12 4 L4 12", NULL, 2},
    {"add", "M8 3 V13 M3 8 H13", NULL, 2},
    {"delete", "M2.8 4.5 H13.2 M6 4 V2.5 H10 V4 M4.4 5 L5 13.5 H11 L11.6 5"},
    {"copy", "M6.5 5.5 H12.5 A1 1 0 0 1 13.5 6.5 V12.5 A1 1 0 0 1 12.5 13.5 H6.5 A1 1 0 0 1 5.5 12.5 V6.5 A1 1 0 0 1 6.5 5.5 Z M3 10.5 A1 1 0 0 1 2.5 9.5 V3.5 A1 1 0 0 1 3.5 2.5 H9.5 A1 1 0 0 1 10.5 3"},
    {"numbers", "M6.5 2.5 L5 13.5 M11 2.5 L9.5 13.5 M2.8 5.8 H13.6 M2.4 10.2 H13.2"},
    {"moves", "M3 12.5 C3 4 13 12 13 3.5", CIRCLE_AT(3, 12.8, 1.9) CIRCLE_AT(13, 3.2, 1.9)},
    {"hand", HAND, NULL, 1.4},
    {"held", HAND, HAND, 1.4},
    {"more", NULL, CIRCLE_AT(3, 8, 1.4) CIRCLE_AT(8, 8, 1.4) CIRCLE_AT(13, 8, 1.4)},
    {"play", "M5 3.2 V12.8 L12.8 8 Z", "M5 3.2 V12.8 L12.8 8 Z", 1.2},
    {"pause", NULL, "M4 3 H6.6 V13 H4 Z M9.4 3 H12 V13 H9.4 Z"},
    {"stop", NULL, "M5 4 H11 A1 1 0 0 1 12 5 V11 A1 1 0 0 1 11 12 H5 A1 1 0 0 1 4 11 V5 A1 1 0 0 1 5 4 Z"},
    {"film", "M2.5 3 H13.5 V13 H2.5 Z M5.5 3 V13 M10.5 3 V13 M2.5 6.3 H5.5 M2.5 9.7 H5.5 M10.5 6.3 H13.5 M10.5 9.7 H13.5", NULL, 1.3},
    {"pencil", "M3 13 L3.6 10.2 L10.8 3 A1.5 1.5 0 0 1 13 5.2 L5.8 12.4 Z M9.4 4.4 L11.6 6.6"},
    {"box", "M8 1.8 L13.5 4.8 V11.2 L8 14.2 L2.5 11.2 V4.8 Z M2.5 4.8 L8 7.9 L13.5 4.8 M8 7.9 V14.2", NULL, 1.4},
    {"ball", ROUND " M2 8 C4 11 12 11 14 8", NULL, 1.4},
    {"cylinder", "M3.5 4 A4.5 2 0 1 1 12.5 4 A4.5 2 0 1 1 3.5 4 Z M3.5 4 V12 A4.5 2 0 0 0 12.5 12 V4", NULL, 1.4},
    {"cone", "M8 2 L3 12 A5 2 0 0 0 13 12 Z M3 12 A5 2 0 0 1 13 12", NULL, 1.4},
    {"ring", "M1.8 8 A6.2 4.6 0 1 1 14.2 8 A6.2 4.6 0 1 1 1.8 8 Z M5.2 7.2 C6 9 10 9 10.8 7.2 M5.8 7.9 C6.8 6.7 9.2 6.7 10.2 7.9", NULL, 1.4},
    {"light", "M6 11.3 C6 9.6 4 8.8 4 5.8 A4 4 0 1 1 12 5.8 C12 8.8 10 9.6 10 11.3 Z M6.5 14 H9.5", NULL, 1.4},
    {"text", "M3 4.8 V3 H13 V4.8 M8 3 V13 M6.2 13 H9.8"},
    {"from-file", "M1.8 12.5 V4 A1 1 0 0 1 2.8 3 H6 L7.6 4.8 H13.2 A1 1 0 0 1 14.2 5.8 V12.5 A0.8 0.8 0 0 1 13.4 13.3 H2.6 A0.8 0.8 0 0 1 1.8 12.5 Z", NULL, 1.5},
    {"send", "M8 13 V3.5 M4 7.5 L8 3.5 L12 7.5", NULL, 2},
    {"eye", "M1.5 8 C4.5 3 11.5 3 14.5 8 C11.5 13 4.5 13 1.5 8 Z", CIRCLE_AT(8, 8, 2.1), 1.4},
    {"find", CIRCLE_AT(7, 7, 4.3) " M10.3 10.3 L14 14"},
    {"check", "M3 8.5 L6.5 12 L13 4.5", NULL, 2},
    {"black", NULL, "M3 3.5 H13 A1 1 0 0 1 14 4.5 V11.5 A1 1 0 0 1 13 12.5 H3 A1 1 0 0 1 2 11.5 V4.5 A1 1 0 0 1 3 3.5 Z"},
    {"to-film", "M10 3.5 L5.5 8 L10 12.5", NULL, 2},
    {"wrong", NULL, "M8 1.2 L15.4 14.4 H0.6 Z M7.1 5.6 V10 H8.9 V5.6 Z M7.1 11.2 V13 H8.9 V11.2 Z"},
    {"question", "M5 5.6 A3 3 0 1 1 9.2 8.3 C8.3 8.7 8 9.1 8 9.9", CIRCLE_AT(8, 12.8, 1.2), 2},
    {"open", "M4 6 L8 10 L12 6", NULL, 2},
    {"closed", "M6 4 L10 8 L6 12", NULL, 2},
    {"circle", "M8 2.5 C12 2.5 14.5 4.3 14.5 6.8 C14.5 9.3 12 11 8 11 C4 11 1.5 9.3 1.5 6.8 C1.5 4.3 4 2.5 8 2.5 Z M4.5 10.2 C3.2 11 3.5 12.6 5 12.6 C6.4 12.6 6.2 14.6 4.5 14.6"},
    {"scope", CIRCLE_AT(8, 8, 4.4) " M8 1.2 V5 M8 11 V14.8 M1.2 8 H5 M11 8 H14.8"},
    {"new-talk", "M13 9 V12 A1 1 0 0 1 12 13 H4 A1 1 0 0 1 3 12 V4 A1 1 0 0 1 4 3 H7 M7 9 L7.4 7.2 L12.6 2 L14 3.4 L8.8 8.6 Z"},
    {"compare", "M3.5 3 H12.5 A1 1 0 0 1 13.5 4 V12 A1 1 0 0 1 12.5 13 H3.5 A1 1 0 0 1 2.5 12 V4 A1 1 0 0 1 3.5 3 Z M8 1.5 V14.5"},
    {"picture", "M2.5 3 H13.5 V13 H2.5 Z M3 11.5 L6.5 7.5 L9 10.5 L10.5 9 L13 11.5", CIRCLE_AT(10.8, 5.8, 1.1), 1.4},
    {"sky", "M4.5 12.5 A3 3 0 0 1 4.6 6.6 A4 4 0 0 1 12 7.5 A2.6 2.6 0 0 1 12 12.5 Z"},
    {"camera", CIRCLE_AT(8, 8.8, 2.2) " M2 5 H4.8 L6 3.2 H10 L11.2 5 H14 V13 H2 Z", NULL, 1.4},
    {"sound", "M10.4 5.6 A3.4 3.4 0 0 1 10.4 10.4 M12.4 3.6 A6.2 6.2 0 0 1 12.4 12.4", "M2 6 H4.6 L8 3 V13 L4.6 10 H2 Z", 1.5},
    {"muted", "M10.6 6.2 L14.2 9.8 M14.2 6.2 L10.6 9.8", "M2 6 H4.6 L8 3 V13 L4.6 10 H2 Z", 1.5},
    {"folder", "M2 4 H6.5 L8 5.5 H14 V12.5 H2 Z"},
    {"again", "M13 8 A5 5 0 1 1 11.2 4.2 M11.5 1.5 V4.6 H8.4"},
    {"sheet", "M2.5 2.5 H13.5 V13.5 H2.5 Z M6.2 2.5 V13.5 M9.8 2.5 V13.5 M2.5 6.2 H13.5 M2.5 9.8 H13.5", NULL, 1.3},
    {"across", "M2.5 8 H13.5 M5 5.5 L2.5 8 L5 10.5 M11 5.5 L13.5 8 L11 10.5", NULL, 1.8},
    {"turn", "M12.6 9.4 A5 5 0 1 1 11.9 4.9 M12.8 2 V5.6 H9.2", NULL, 1.8},
    {"size", "M3 3 L13 13 M3 7 V3 H7 M13 9 V13 H9", NULL, 1.8},
    {"keyboard", "M2.5 4 H13.5 A1 1 0 0 1 14.5 5 V11 A1 1 0 0 1 13.5 12 H2.5 A1 1 0 0 1 1.5 11 V5 A1 1 0 0 1 2.5 4 Z M5 9.7 H11 M4 6.6 H4.6 M6.4 6.6 H7 M8.9 6.6 H9.5 M11.4 6.6 H12", NULL, 1.4},
    {"up-down", "M8 2.5 V13.5 M5.5 5 L8 2.5 L10.5 5 M5.5 11 L8 13.5 L10.5 11", NULL, 1.8},
};

typedef struct { GObject parent; const Drawing *d; GskPath *line, *body; } Sign;
typedef struct { GObjectClass parent; } SignClass;
static void sign_paintable(GdkPaintableInterface *);
static void sign_symbolic(GtkSymbolicPaintableInterface *);
static GType sign_get_type(void);
G_DEFINE_TYPE_WITH_CODE(Sign, sign, G_TYPE_OBJECT, G_IMPLEMENT_INTERFACE(GDK_TYPE_PAINTABLE, sign_paintable) G_IMPLEMENT_INTERFACE(GTK_TYPE_SYMBOLIC_PAINTABLE, sign_symbolic))
static void sign_init(Sign *_) {}
static void sign_class_init(SignClass *_) {}
static void sign_draw(GtkSymbolicPaintable *p, GdkSnapshot *s, double w, double h, const GdkRGBA *colours, gsize n) {
    Sign *g = (Sign *)p;
    GdkRGBA c = n ? colours[0] : DARK;
    gtk_snapshot_save(s);
    gtk_snapshot_scale(s, w / 16, h / 16);
    if (g->body) gtk_snapshot_append_fill(s, g->body, GSK_FILL_RULE_EVEN_ODD, &c);
    if (g->line) {
        GskStroke *k = gsk_stroke_new(g->d->wide ? g->d->wide : 1.6);
        gsk_stroke_set_line_cap(k, GSK_LINE_CAP_ROUND);
        gsk_stroke_set_line_join(k, GSK_LINE_JOIN_ROUND);
        if (g->d->dash) gsk_stroke_set_dash(k, (float[]){0.1, g->d->dash - 0.1}, 2);
        gtk_snapshot_append_stroke(s, g->line, k, &c);
        gsk_stroke_free(k);
    }
    gtk_snapshot_restore(s);
}
static void sign_plain(GdkPaintable *p, GdkSnapshot *s, double w, double h) { sign_draw((GtkSymbolicPaintable *)p, s, w, h, NULL, 0); }
static int sixteen(GdkPaintable *_) { return 16; }
static void sign_paintable(GdkPaintableInterface *i) { i->snapshot = sign_plain, i->get_intrinsic_width = i->get_intrinsic_height = sixteen; }
static void sign_symbolic(GtkSymbolicPaintableInterface *i) { i->snapshot_symbolic = sign_draw; }

// The same one every time it is asked for.
GdkPaintable *sign(const char *name) {
    static Sign *made[G_N_ELEMENTS(drawings)];
    for (size_t i = 0; i < G_N_ELEMENTS(drawings); i++) if (!strcmp(drawings[i].name, name)) {
        if (!made[i]) {
            Sign *g = made[i] = g_object_new(sign_get_type(), NULL);
            g->d = &drawings[i];
            if (g->d->line) g->line = gsk_path_parse(g->d->line);
            if (g->d->body) g->body = gsk_path_parse(g->d->body);
        }
        return (GdkPaintable *)made[i];
    }
    g_warning("no sign called %s", name);
    return sign("plain");
}

// ---- Controls.

GtkWidget *image(const char *name, int size) {
    GtkWidget *i = gtk_image_new_from_paintable(sign(name));
    // It grows with its place otherwise.
    place(i, GTK_ALIGN_CENTER, GTK_ALIGN_CENTER);
    gtk_image_set_pixel_size(GTK_IMAGE(i), size);
    return i;
}
void set_sign(GtkWidget *b, const char *name) {
    GtkWidget *i = GTK_IS_BUTTON(b) ? gtk_button_get_child(GTK_BUTTON(b)) : b;
    if (GTK_IS_IMAGE(i) && gtk_image_get_paintable(GTK_IMAGE(i)) != sign(name)) gtk_image_set_from_paintable(GTK_IMAGE(i), sign(name));
}
void says(GtkWidget *w, const char *s) {
    gtk_widget_set_tooltip_text(w, s && *s ? s : NULL);
    gtk_accessible_update_property(GTK_ACCESSIBLE(w), GTK_ACCESSIBLE_PROPERTY_LABEL, s ? s : "", -1);
}
GtkWidget *tool(const char *name, const char *what, GCallback f, gpointer data) {
    GtkWidget *b = gtk_button_new();
    gtk_button_set_child(GTK_BUTTON(b), image(name, 16));
    gtk_widget_add_css_class(b, "flat");
    gtk_widget_set_focus_on_click(b, FALSE);
    says(b, what);
    if (f) ON(b, "clicked", f, data);
    return b;
}
// The same with its name, below the sign or beside it.
static GtkWidget *with_name(GtkWidget *b, const char *name, bool beside) {
    bool menu = GTK_IS_MENU_BUTTON(b);
    GtkWidget *i = menu ? gtk_menu_button_get_child(GTK_MENU_BUTTON(b)) : gtk_button_get_child(GTK_BUTTON(b)), *l = gtk_label_new(name);
    g_object_ref(i);
    if (menu) gtk_menu_button_set_child(GTK_MENU_BUTTON(b), NULL);
    else gtk_button_set_child(GTK_BUTTON(b), NULL);
    if (!beside) gtk_widget_add_css_class(l, "name");
    GtkWidget *both = beside ? row(7, i, l, NULL) : column(4, i, l, NULL);
    g_object_unref(i);
    place(both, GTK_ALIGN_CENTER, GTK_ALIGN_CENTER);
    if (menu) gtk_menu_button_set_child(GTK_MENU_BUTTON(b), both);
    else gtk_button_set_child(GTK_BUTTON(b), both);
    gtk_widget_add_css_class(b, beside ? "beside" : "named");
    g_object_set_data(G_OBJECT(b), "name", l);
    gtk_accessible_update_property(GTK_ACCESSIBLE(b), GTK_ACCESSIBLE_PROPERTY_LABEL, name, -1);
    return b;
}
GtkWidget *named(GtkWidget *b, const char *name) { return with_name(b, name, false); }
GtkWidget *beside_sign(GtkWidget *b, const char *name) { return with_name(b, name, true); }
GtkWidget *worded(const char *what, GCallback f, gpointer data) {
    GtkWidget *b = gtk_button_new_with_label(what);
    gtk_widget_set_focus_on_click(b, FALSE);
    GtkWidget *l = gtk_button_get_child(GTK_BUTTON(b));
    gtk_label_set_ellipsize(GTK_LABEL(l), PANGO_ELLIPSIZE_END);
    if (f) ON(b, "clicked", f, data);
    return b;
}
GtkWidget *words(const char *s, const char *classes) {
    GtkWidget *l = gtk_label_new(s);
    gtk_label_set_xalign(GTK_LABEL(l), 0);
    gtk_label_set_ellipsize(GTK_LABEL(l), PANGO_ELLIPSIZE_END);
    char **all = g_strsplit(classes ? classes : "", " ", -1);
    for (char **c = all; *c; c++) if (**c) gtk_widget_add_css_class(l, *c);
    g_strfreev(all);
    return l;
}
// A box that is only its children: whatever lies between them goes to what is below.
typedef struct { GtkBox parent; } Loose;
typedef struct { GtkBoxClass parent; } LooseClass;
static GType loose_get_type(void);
G_DEFINE_TYPE(Loose, loose, GTK_TYPE_BOX)
static gboolean loose_contains(GtkWidget *_, double x, double y) { return FALSE; }
static void loose_init(Loose *_) {}
static void loose_class_init(LooseClass *k) { GTK_WIDGET_CLASS(k)->contains = loose_contains; }
GtkWidget *loose(int space) { return g_object_new(loose_get_type(), "orientation", GTK_ORIENTATION_VERTICAL, "spacing", space, NULL); }

static GtkWidget *boxed(GtkOrientation way, int space, va_list all) {
    GtkWidget *b = gtk_box_new(way, space), *w;
    while ((w = va_arg(all, GtkWidget *))) gtk_box_append(GTK_BOX(b), w);
    return b;
}
GtkWidget *row(int space, ...) {
    va_list a;
    va_start(a, space);
    GtkWidget *b = boxed(GTK_ORIENTATION_HORIZONTAL, space, a);
    va_end(a);
    return b;
}
GtkWidget *column(int space, ...) {
    va_list a;
    va_start(a, space);
    GtkWidget *b = boxed(GTK_ORIENTATION_VERTICAL, space, a);
    va_end(a);
    return b;
}
GtkWidget *gap(void) {
    GtkWidget *g = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    gtk_widget_set_hexpand(g, TRUE);
    return g;
}
void room(GtkWidget *w, int sides, int ends) {
    gtk_widget_set_margin_start(w, sides), gtk_widget_set_margin_end(w, sides);
    gtk_widget_set_margin_top(w, ends), gtk_widget_set_margin_bottom(w, ends);
}
void place(GtkWidget *w, GtkAlign across, GtkAlign down) { gtk_widget_set_halign(w, across), gtk_widget_set_valign(w, down); }
void empty(GtkWidget *box) {
    GtkWidget *c;
    while ((c = gtk_widget_get_first_child(box))) gtk_box_remove(GTK_BOX(box), c);
}
// What it would like to have, without the space around it.
static int wants(GtkWidget *w, GtkOrientation way, int other) {
    int least, best;
    // GTK gives nothing for what isn't shown, but the card inside it is as large as it will be.
    bool in = !gtk_widget_get_visible(w) && gtk_widget_get_first_child(w);
    if (in) w = gtk_widget_get_first_child(w);
    gtk_widget_measure(w, way, other, &least, &best, NULL, NULL);
    if (in) return best;
    return best - (way == GTK_ORIENTATION_VERTICAL ? gtk_widget_get_margin_top(w) + gtk_widget_get_margin_bottom(w) : gtk_widget_get_margin_start(w) + gtk_widget_get_margin_end(w));
}
int wide_of(GtkWidget *w) { return wants(w, GTK_ORIENTATION_HORIZONTAL, -1); }
// GTK takes the width with the space beside it, as it gives it.
int tall_of(GtkWidget *w) { return wants(w, GTK_ORIENTATION_VERTICAL, wide_of(w) + (gtk_widget_get_visible(w) ? gtk_widget_get_margin_start(w) + gtk_widget_get_margin_end(w) : 0)); }

// Long words would make things wider than they should be. This has one child and is that wide, or at most that wide.
typedef struct { GtkWidget parent; int wide; bool less; } Frame;
typedef struct { GtkWidgetClass parent; } FrameClass;
static GType frame_get_type(void);
G_DEFINE_TYPE(Frame, frame, GTK_TYPE_WIDGET)
static void frame_measure(GtkWidget *w, GtkOrientation way, int other, int *least, int *best, int *_, int *__) {
    Frame *f = (Frame *)w;
    GtkWidget *c = gtk_widget_get_first_child(w);
    int a = 0, b = 0;
    if (way == GTK_ORIENTATION_HORIZONTAL) {
        gtk_widget_measure(c, way, -1, &a, &b, NULL, NULL);
        *least = f->less ? MIN(a, f->wide) : f->wide, *best = f->less ? MIN(b, f->wide) : f->wide;
    } else gtk_widget_measure(c, way, other < 0 ? (f->less ? -1 : f->wide) : other, least, best, NULL, NULL);
}
static void frame_allocate(GtkWidget *w, int a, int b, int base) { gtk_widget_allocate(gtk_widget_get_first_child(w), a, b, base, NULL); }
static GtkSizeRequestMode frame_mode(GtkWidget *_) { return GTK_SIZE_REQUEST_HEIGHT_FOR_WIDTH; }
static void frame_dispose(GObject *o) {
    GtkWidget *c = gtk_widget_get_first_child(GTK_WIDGET(o));
    if (c) gtk_widget_unparent(c);
    G_OBJECT_CLASS(frame_parent_class)->dispose(o);
}
static void frame_init(Frame *_) {}
static void frame_class_init(FrameClass *k) {
    GtkWidgetClass *w = GTK_WIDGET_CLASS(k);
    w->measure = frame_measure, w->size_allocate = frame_allocate, w->get_request_mode = frame_mode;
    G_OBJECT_CLASS(k)->dispose = frame_dispose;
}
static GtkWidget *framed(GtkWidget *child, int wide, bool less) {
    Frame *f = g_object_new(frame_get_type(), NULL);
    f->wide = wide, f->less = less;
    gtk_widget_set_parent(child, GTK_WIDGET(f));
    return GTK_WIDGET(f);
}
GtkWidget *exactly(GtkWidget *child, int wide) { return framed(child, wide, false); }
GtkWidget *at_most(GtkWidget *child, int wide) { return framed(child, wide, true); }

static void chose(GtkWidget *b, gpointer f) { ((void (*)(int))f)(GPOINTER_TO_INT(g_object_get_data(G_OBJECT(b), "which"))); }
// A few buttons in one, of which one is on.
GtkWidget *linked(int n, void (*f)(int)) {
    GtkWidget *r = row(0, NULL);
    gtk_widget_add_css_class(r, "linked");
    for (int i = 0; i < n; i++) {
        GtkWidget *b = gtk_button_new();
        gtk_widget_set_focus_on_click(b, FALSE);
        g_object_set_data(G_OBJECT(b), "which", GINT_TO_POINTER(i));
        ON(b, "clicked", chose, f);
        gtk_box_append(GTK_BOX(r), b);
    }
    return r;
}
void light_one(GtkWidget *r, int which) {
    int i = 0;
    EACH(b, r) (i++ == which ? gtk_widget_add_css_class : gtk_widget_remove_css_class)(b, "on");
}

// Above the player in the column at the bottom, until it is presented.
void in_low(GtkWidget *w) {
    gtk_widget_set_halign(w, GTK_ALIGN_CENTER);
    gtk_widget_set_visible(w, FALSE);
    gtk_box_insert_child_after(GTK_BOX(low), w, gtk_widget_get_prev_sibling(gtk_widget_get_last_child(low)));
}

GtkWidget *floating(GtkWidget *inside, const char *classes) {
    GtkWidget *b = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    gtk_box_append(GTK_BOX(b), inside);
    gtk_widget_set_vexpand(inside, TRUE);
    gtk_widget_add_css_class(b, "float");
    char **all = g_strsplit(classes ? classes : "", " ", -1);
    for (char **c = all; *c; c++) if (**c) gtk_widget_add_css_class(b, *c);
    g_strfreev(all);
    // What it lies on isn't pressed through it.
    GtkGesture *g = gtk_gesture_click_new();
    gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(g), 0);
    gtk_widget_add_controller(b, GTK_EVENT_CONTROLLER(g));
    return b;
}
static void gone(gpointer w) {
    if (!g_object_get_data(w, "shown")) gtk_widget_set_visible(w, FALSE);
    g_object_unref(w);
}
static void there(gpointer w) {
    if (g_object_get_data(w, "shown")) gtk_widget_remove_css_class(w, "away");
    g_object_unref(w);
}
bool shown(GtkWidget *w) { return w && g_object_get_data(G_OBJECT(w), "shown"); }
void present(GtkWidget *w, bool up) {
    if (!w || (shown(w) == up && gtk_widget_get_visible(w) == up)) return;
    g_object_set_data(G_OBJECT(w), "shown", up ? w : NULL);
    if (up) {
        if (!gtk_widget_get_visible(w)) gtk_widget_add_css_class(w, "away");
        gtk_widget_set_visible(w, TRUE);
        after(0, there, g_object_ref(w));
    } else {
        gtk_widget_add_css_class(w, "away");
        after(200, gone, g_object_ref(w));
    }
    mark_open();
}

static GtkStringList *names_of(J *names) {
    GtkStringList *l = gtk_string_list_new(NULL);
    for (int i = 0; i < many(names); i++) gtk_string_list_append(l, text(nth(names, i)));
    return l;
}
// The name that is chosen gets shorter when it doesn't fit; in the list it stays whole.
static void chosen_made(GtkSignalListItemFactory *_, GtkListItem *i, gpointer __) { gtk_list_item_set_child(i, words("", NULL)); }
static void chosen_is(GtkSignalListItemFactory *_, GtkListItem *i, gpointer __) {
    gtk_label_set_text(GTK_LABEL(gtk_list_item_get_child(i)), gtk_string_object_get_string(GTK_STRING_OBJECT(gtk_list_item_get_item(i))));
}
GtkWidget *choice(J *names, GCallback changed, gpointer data) {
    GtkWidget *d = gtk_drop_down_new(G_LIST_MODEL(names_of(names)), NULL);
    GtkListItemFactory *f = gtk_signal_list_item_factory_new();
    ON(f, "setup", chosen_made, NULL);
    ON(f, "bind", chosen_is, NULL);
    gtk_drop_down_set_list_factory(GTK_DROP_DOWN(d), gtk_drop_down_get_factory(GTK_DROP_DOWN(d)));
    gtk_drop_down_set_factory(GTK_DROP_DOWN(d), f);
    g_object_unref(f);
    gtk_widget_set_valign(d, GTK_ALIGN_CENTER);
    if (changed) ON(d, "notify::selected", changed, data);
    return d;
}
void set_choices(GtkWidget *drop, J *names) {
    GListModel *m = gtk_drop_down_get_model(GTK_DROP_DOWN(drop));
    bool same = m && (int)g_list_model_get_n_items(m) == many(names);
    for (int i = 0; same && i < many(names); i++) same = !strcmp(gtk_string_list_get_string(GTK_STRING_LIST(m), i), text(nth(names, i)));
    if (same) return;
    GtkStringList *l = names_of(names);
    bool was = quiet;
    quiet = true;
    gtk_drop_down_set_model(GTK_DROP_DOWN(drop), G_LIST_MODEL(l));
    quiet = was;
    g_object_unref(l);
}

// ---- A slider says at every step where it is, and once more when the hand lets go.

typedef struct { void (*f)(uint32_t, float, bool); uint32_t id; bool held; GtkWidget *w; } Slide;
static void slid(GtkRange *r, Slide *s) { if (!quiet) s->f(s->id, gtk_range_get_value(r), !s->held); }
static void let_go(gpointer p) {
    Slide *s = p;
    s->f(s->id, gtk_range_get_value(GTK_RANGE(s->w)), true);
    g_object_unref(s->w);
}
static gboolean slide_event(GtkEventControllerLegacy *_, GdkEvent *e, Slide *s) {
    GdkEventType t = gdk_event_get_event_type(e);
    if (t == GDK_BUTTON_PRESS || t == GDK_TOUCH_BEGIN) s->held = true;
    else if (s->held && (t == GDK_BUTTON_RELEASE || t == GDK_TOUCH_END || t == GDK_TOUCH_CANCEL)) {
        s->held = false;
        after(0, let_go, (g_object_ref(s->w), s));
    }
    return FALSE;
}
GtkWidget *slider(const char *name, void (*f)(uint32_t, float, bool), uint32_t id) {
    GtkWidget *w = gtk_scale_new_with_range(GTK_ORIENTATION_HORIZONTAL, 0, 1, 0.01);
    gtk_scale_set_draw_value(GTK_SCALE(w), FALSE);
    // A wheel over it scrolls the card, and changes nothing on the way.
    GListModel *l = gtk_widget_observe_controllers(w);
    for (guint i = 0; i < g_list_model_get_n_items(l); i++) {
        GtkEventController *c = g_list_model_get_item(l, i);
        if (GTK_IS_EVENT_CONTROLLER_SCROLL(c)) gtk_event_controller_set_propagation_phase(c, GTK_PHASE_NONE);
        g_object_unref(c);
    }
    g_object_unref(l);
    gtk_accessible_update_property(GTK_ACCESSIBLE(w), GTK_ACCESSIBLE_PROPERTY_LABEL, name, -1);
    Slide *s = g_malloc0(sizeof(Slide));
    *s = (Slide){f, id, false, w};
    g_object_set_data_full(G_OBJECT(w), "slide", s, g_free);
    ON(w, "value-changed", slid, s);
    GtkEventController *c = gtk_event_controller_legacy_new();
    gtk_event_controller_set_propagation_phase(c, GTK_PHASE_CAPTURE);
    ON(c, "event", slide_event, s);
    gtk_widget_add_controller(w, c);
    return w;
}
void slide_to(GtkWidget *w, double v) {
    Slide *s = g_object_get_data(G_OBJECT(w), "slide");
    if (s->held) return;
    bool was = quiet;
    quiet = true;
    gtk_range_set_value(GTK_RANGE(w), v);
    quiet = was;
}

// ---- A field remembers what it said, to tell whether someone changed it.

typedef struct { void (*f)(GtkWidget *, gpointer); gpointer data; } Done;
const char *field_was(GtkWidget *w) { const char *s = g_object_get_data(G_OBJECT(w), "was"); return s ? s : ""; }
void set_field(GtkWidget *w, const char *s) {
    g_object_set_data_full(G_OBJECT(w), "was", g_strdup(s), g_free);
    if (in_hand(w)) return;
    bool was = quiet;
    quiet = true;
    if (strcmp(gtk_editable_get_text(GTK_EDITABLE(w)), s)) gtk_editable_set_text(GTK_EDITABLE(w), s);
    gtk_editable_set_position(GTK_EDITABLE(w), 0);
    quiet = was;
}
bool in_hand(GtkWidget *w) {
    GtkWidget *f = window ? gtk_window_get_focus(GTK_WINDOW(window)) : NULL;
    return f && (f == w || gtk_widget_is_ancestor(f, w));
}
static void field_left(GtkEventControllerFocus *c, Done *d) {
    GtkWidget *w = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(c));
    gtk_editable_select_region(GTK_EDITABLE(w), 0, 0);
    // The program took it away.
    if (quiet) return;
    if (!strcmp(gtk_editable_get_text(GTK_EDITABLE(w)), field_was(w))) return;
    if (d->f) d->f(w, d->data);
}
static gboolean field_key(GtkEventControllerKey *c, guint key, guint code, GdkModifierType m, gpointer _) {
    if (key != GDK_KEY_Escape) return FALSE;
    GtkWidget *w = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(c));
    gtk_editable_set_text(GTK_EDITABLE(w), field_was(w));
    to_picture();
    return TRUE;
}
GtkWidget *field(const char *name, void (*f)(GtkWidget *, gpointer), gpointer data) {
    GtkWidget *w = gtk_entry_new();
    gtk_editable_set_width_chars(GTK_EDITABLE(w), 1);
    gtk_accessible_update_property(GTK_ACCESSIBLE(w), GTK_ACCESSIBLE_PROPERTY_LABEL, name, -1);
    Done *d = g_malloc0(sizeof(Done));
    *d = (Done){f, data};
    g_object_set_data_full(G_OBJECT(w), "done", d, g_free);
    ON(w, "activate", to_picture, NULL);
    GtkEventController *c = gtk_event_controller_focus_new(), *k = gtk_event_controller_key_new();
    ON(c, "leave", field_left, d);
    gtk_event_controller_set_propagation_phase(k, GTK_PHASE_CAPTURE);
    ON(k, "key-pressed", field_key, NULL);
    gtk_widget_add_controller(w, c);
    gtk_widget_add_controller(w, k);
    return w;
}

// ---- Drawing.

GdkRGBA colour_of(const char *hex) {
    unsigned v = strlen(hex) == 7 ? strtoul(hex + 1, NULL, 16) : 0x808080;
    return (GdkRGBA){(v >> 16) / 255.f, (v >> 8 & 255) / 255.f, (v & 255) / 255.f, 1};
}
GdkRGBA accent(void) {
    GdkRGBA c;
    GtkStyleContext *s = gtk_widget_get_style_context(window);
    return gtk_style_context_lookup_color(s, "accent_bg_color", &c) ? c : (GdkRGBA){0.21, 0.52, 0.89, 1};
}
// Fills that place, whatever shape the picture has.
void drop_picture(GtkSnapshot *s, GdkTexture *t, float x, float y, float w, float h, float round) {
    float a = gdk_texture_get_width(t), b = gdk_texture_get_height(t), k = fmaxf(w / a, h / b);
    GskRoundedRect r;
    gsk_rounded_rect_init_from_rect(&r, &GRAPHENE_RECT_INIT(x, y, w, h), round);
    gtk_snapshot_push_rounded_clip(s, &r);
    gtk_snapshot_append_scaled_texture(s, t, GSK_SCALING_FILTER_TRILINEAR, &GRAPHENE_RECT_INIT(x + (w - a * k) / 2, y + (h - b * k) / 2, a * k, b * k));
    gtk_snapshot_pop(s);
}
void line_along(GtkSnapshot *s, GskPath *p, float wide, const GdkRGBA *c, float shade) {
    for (int i = shade > 0 ? 0 : 1; i < 2; i++) {
        GskStroke *k = gsk_stroke_new(i ? wide : wide + 2.5);
        gsk_stroke_set_line_cap(k, GSK_LINE_CAP_ROUND);
        gsk_stroke_set_line_join(k, GSK_LINE_JOIN_ROUND);
        gtk_snapshot_append_stroke(s, p, k, i ? c : &(GdkRGBA){0, 0, 0, shade});
        gsk_stroke_free(k);
    }
}
void dot_at(GtkSnapshot *s, float x, float y, float r, const GdkRGBA *c, const GdkRGBA *edge, float wide, float shade) {
    GskRoundedRect o;
    gsk_rounded_rect_init_from_rect(&o, &GRAPHENE_RECT_INIT(x - r, y - r, 2 * r, 2 * r), r);
    if (shade > 0) gtk_snapshot_append_outset_shadow(s, &o, &(GdkRGBA){0, 0, 0, shade}, 0, 1, 0, 3);
    if (c && c->alpha > 0) {
        gtk_snapshot_push_rounded_clip(s, &o);
        gtk_snapshot_append_color(s, c, &o.bounds);
        gtk_snapshot_pop(s);
    }
    if (edge) gtk_snapshot_append_border(s, &o, (float[4]){wide, wide, wide, wide}, (GdkRGBA[4]){*edge, *edge, *edge, *edge});
}

// ---- A picture that fills its place, with round corners. Without one there is a faint surface. Its height goes with its
// width if it has a shape.

typedef struct { GtkWidget parent; GdkTexture *photo; float round, shape; } Photo;
typedef struct { GtkWidgetClass parent; } PhotoClass;
static GType photo_get_type(void);
G_DEFINE_TYPE(Photo, photo, GTK_TYPE_WIDGET)
static void photo_measure(GtkWidget *w, GtkOrientation way, int other, int *least, int *best, int *_, int *__) {
    Photo *p = (Photo *)w;
    *least = *best = way == GTK_ORIENTATION_VERTICAL && p->shape && other > 0 ? round(other * p->shape) : 0;
}
static GtkSizeRequestMode photo_mode(GtkWidget *w) { return ((Photo *)w)->shape ? GTK_SIZE_REQUEST_HEIGHT_FOR_WIDTH : GTK_SIZE_REQUEST_CONSTANT_SIZE; }
static void photo_snapshot(GtkWidget *me, GtkSnapshot *s) {
    Photo *p = (Photo *)me;
    float w = gtk_widget_get_width(me), h = gtk_widget_get_height(me);
    if (p->photo) return drop_picture(s, p->photo, 0, 0, w, h, p->round);
    GdkRGBA c;
    gtk_widget_get_color(me, &c);
    c.alpha *= 0.09;
    GskRoundedRect r;
    gsk_rounded_rect_init_from_rect(&r, &GRAPHENE_RECT_INIT(0, 0, w, h), p->round);
    gtk_snapshot_push_rounded_clip(s, &r);
    gtk_snapshot_append_color(s, &c, &r.bounds);
    gtk_snapshot_pop(s);
}
static void photo_dispose(GObject *o) {
    g_clear_object(&((Photo *)o)->photo);
    G_OBJECT_CLASS(photo_parent_class)->dispose(o);
}
static void photo_init(Photo *_) {}
static void photo_class_init(PhotoClass *k) {
    GtkWidgetClass *w = GTK_WIDGET_CLASS(k);
    w->measure = photo_measure, w->snapshot = photo_snapshot, w->get_request_mode = photo_mode;
    G_OBJECT_CLASS(k)->dispose = photo_dispose;
}
GtkWidget *photo_view(float round, float shape) {
    Photo *p = g_object_new(photo_get_type(), NULL);
    p->round = round, p->shape = shape;
    return GTK_WIDGET(p);
}
void set_photo(GtkWidget *w, GdkTexture *t) {
    if (g_set_object(&((Photo *)w)->photo, t)) gtk_widget_queue_draw(w);
}
GdkTexture *photo_in(GtkWidget *w) { return ((Photo *)w)->photo; }

// Reads it from a file, elsewhere, so that nothing waits for that.
static void read_file(GTask *t, gpointer _, gpointer path, GCancellable *__) { g_task_return_pointer(t, gdk_texture_new_from_filename(path, NULL), g_object_unref); }
static void has_read(GObject *w, GAsyncResult *r, gpointer then) {
    GdkTexture *t = g_task_propagate_pointer(G_TASK(r), NULL);
    if (!t) return;
    set_photo(GTK_WIDGET(w), t);
    g_object_unref(t);
    if (then) ((void (*)(GtkWidget *))then)(GTK_WIDGET(w));
}
void load_photo(GtkWidget *w, const char *path, void (*then)(GtkWidget *)) {
    GTask *t = g_task_new(w, NULL, has_read, then);
    g_task_set_task_data(t, g_strdup(path), g_free);
    g_task_run_in_thread(t, read_file);
    g_object_unref(t);
}

// ---- A menu that opens where it is asked for, and is gone after that.
static void unparent(gpointer p) { gtk_widget_unparent(p), g_object_unref(p); }
static void menu_shut(GtkPopover *p, gpointer _) { after(0, unparent, g_object_ref(p)); }
void menu_at(GtkWidget *on, GMenu *m, double x, double y) {
    GtkWidget *p = gtk_popover_menu_new_from_model(G_MENU_MODEL(m));
    gtk_widget_set_parent(p, on);
    if (x >= 0) gtk_popover_set_pointing_to(GTK_POPOVER(p), &(GdkRectangle){x, y, 1, 1}), gtk_popover_set_has_arrow(GTK_POPOVER(p), FALSE), gtk_widget_set_halign(p, GTK_ALIGN_START);
    ON(p, "closed", menu_shut, NULL);
    gtk_popover_popup(GTK_POPOVER(p));
}
void on_right(GtkWidget *w, void (*f)(GtkGestureClick *, int, double, double, gpointer), gpointer data) {
    GtkGesture *g = gtk_gesture_click_new();
    gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(g), GDK_BUTTON_SECONDARY);
    ON(g, "pressed", f, data);
    gtk_widget_add_controller(w, GTK_EVENT_CONTROLLER(g));
}

void look(const char *css) {
    GtkCssProvider *p = gtk_css_provider_new();
    gtk_css_provider_load_from_string(p, css);
    gtk_style_context_add_provider_for_display(gdk_display_get_default(), GTK_STYLE_PROVIDER(p), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    g_object_unref(p);
}
#endif
