// The conversation with the agent as one text, so that all of it can be selected and copied. What the lines say is worked
// out in Blood.
#include "gnome.h"
#if HAS_GTK
#include <ctype.h>

enum { SIDE = 16, SIGN = 20 };
// A thought longer than this is cut, until one asks for the rest.
enum { MOST_THOUGHT = 420, SOME_THOUGHT = 300 };

static GtkWidget *scroll, *chat;
static GtkTextBuffer *words_;
static int across;
static J *rows;
static bool stick = true;
// Where each of them starts in the text, and which are open.
static GArray *starts;
static GHashTable *opened;
static char *live_who, *live_text;
// What is drawn behind which part of the text, and what opens when one presses it.
enum { BUBBLE, BOX, BAR };
typedef struct { int kind, from, to, wide; } Paper;
typedef struct { int from, to; char *what; } Opens;
static GArray *papers, *presses;

static bool is_open(int n) { return g_hash_table_contains(opened, GINT_TO_POINTER(n + 1)); }
static int here(void) { return gtk_text_buffer_get_char_count(words_); }

// ---- Signs and pictures between the words.

enum { SOFT, OWN, WARNING };
typedef struct { GObject parent; const char *name; int tint; GdkTexture *photo; float wide, tall, down; } Bit;
typedef struct { GObjectClass parent; } BitClass;
static void bit_paintable(GdkPaintableInterface *);
static GType bit_get_type(void);
G_DEFINE_TYPE_WITH_CODE(Bit, bit, G_TYPE_OBJECT, G_IMPLEMENT_INTERFACE(GDK_TYPE_PAINTABLE, bit_paintable))
static void bit_init(Bit *_) {}
static void bit_dispose(GObject *o) {
    g_clear_object(&((Bit *)o)->photo);
    G_OBJECT_CLASS(bit_parent_class)->dispose(o);
}
static void bit_class_init(BitClass *k) { G_OBJECT_CLASS(k)->dispose = bit_dispose; }
static void bit_draw(GdkPaintable *p, GdkSnapshot *s, double w, double h) {
    Bit *b = (Bit *)p;
    if (b->photo) return drop_picture(s, b->photo, 0, 0, w, h, 9);
    GdkRGBA c;
    gtk_widget_get_color(chat, &c);
    c.alpha *= 0.62;
    if (b->tint == OWN) c = accent();
    else if (b->tint == WARNING) c = (GdkRGBA){0.9, 0.5, 0.05, 1};
    gtk_snapshot_save(s);
    gtk_snapshot_translate(s, &GRAPHENE_POINT_INIT(0, b->down));
    gtk_symbolic_paintable_snapshot_symbolic(GTK_SYMBOLIC_PAINTABLE(sign(b->name)), s, w, h, &c, 1);
    gtk_snapshot_restore(s);
}
static int bit_wide(GdkPaintable *p) { return ((Bit *)p)->wide; }
static int bit_tall(GdkPaintable *p) { return ((Bit *)p)->tall; }
static void bit_paintable(GdkPaintableInterface *i) { i->snapshot = bit_draw, i->get_intrinsic_width = bit_wide, i->get_intrinsic_height = bit_tall; }

// ---- Writing. Everything goes to the end, and gets its look from tags with names that say what they do.

static GtkTextTag *tag(const char *name) { return gtk_text_tag_table_lookup(gtk_text_buffer_get_tag_table(words_), name); }
static GtkTextTag *lines_from(int first, int others, int before, int right, GtkJustification side) {
    char *name = g_strdup_printf("%d %d %d %d %d", first, others, before, right, side);
    GtkTextTag *t = tag(name);
    if (!t) {
        PangoTabArray *tabs = pango_tab_array_new_with_positions(1, TRUE, PANGO_TAB_LEFT, others - first > 0 ? others - first : 20);
        t = gtk_text_buffer_create_tag(words_, name, "left-margin", MIN(first, others), "indent", first - others, "pixels-above-lines", before, "right-margin", right, "justification", side, "tabs", tabs, NULL);
        pango_tab_array_free(tabs);
    }
    g_free(name);
    return t;
}
static void put(const char *s, int n, const char *look) {
    GtkTextIter e;
    gtk_text_buffer_get_end_iter(words_, &e);
    gtk_text_buffer_insert_with_tags(words_, &e, s, n, tag(look), NULL);
}
static void put_on(int from, GtkTextTag *t) {
    GtkTextIter a, b;
    gtk_text_buffer_get_iter_at_offset(words_, &a, from);
    gtk_text_buffer_get_end_iter(words_, &b);
    gtk_text_buffer_apply_tag(words_, t, &a, &b);
}
static void put_bit(const char *name, int tint, float size, float down, GdkTexture *photo, float wide, float tall) {
    Bit *b = g_object_new(bit_get_type(), NULL);
    b->name = name, b->tint = tint, b->down = down, b->photo = photo ? g_object_ref(photo) : NULL;
    b->wide = photo ? wide : size, b->tall = photo ? tall : size;
    GtkTextIter e;
    gtk_text_buffer_get_end_iter(words_, &e);
    gtk_text_buffer_insert_paintable(words_, &e, GDK_PAINTABLE(b));
    g_object_unref(b);
}
static void opens(int from, char *what) {
    Opens o = {from, here(), what};
    g_array_append_val(presses, o);
}
static void paper(int kind, int from, int wide) {
    Paper p = {kind, from, here(), wide};
    g_array_append_val(papers, p);
}

// Agents write **bold** and `code` even when asked not to.
static void styled(const char *s, const char *look, bool strong) {
    int from = here();
    const char *at = s, *end;
#define FLUSH if (at > from_) put(from_, at - from_, strong ? "strong" : look)
    const char *from_ = s;
    while (*at) {
        if (!strncmp(at, "**", 2) && (end = strstr(at + 2, "**")) && end > at + 2) {
            FLUSH;
            put(at + 2, end - at - 2, "strong");
            from_ = at = end + 2;
        } else if (*at == '`' && (end = strchr(at + 1, '`')) && end > at + 1) {
            FLUSH;
            put(at + 1, end - at - 1, "code");
            from_ = at = end + 1;
        } else if (*at == '*' && at[1] && !isspace(at[1]) && at[1] != '*' && (at == s || !isalnum(at[-1])) && (end = strchr(at + 1, '*')) && !isspace(end[-1]) && !isalnum(end[1])) {
            FLUSH;
            put(at + 1, end - at - 1, strong ? "strong" : look);
            from_ = at = end + 1;
        } else if (*at == '[' && (end = strstr(at, "](")) && strchr(end, ')') && !memchr(at, '\n', end - at) && strncmp(end + 2, "http", 4) == 0) {
            FLUSH;
            const char *close = strchr(end, ')');
            int a = here();
            put(at + 1, end - at - 1, "link");
            opens(a, g_strdup_printf("web:%.*s", (int)(close - end - 2), end + 2));
            from_ = at = close + 1;
        } else at++;
    }
    FLUSH;
    put_on(from, tag(look));
}

// Paragraphs, with bullets, numbers, headings and code as far as they come up in a few sentences.
static void paragraphs(const char *s, const char *look, int left, int before) {
    char **all = g_strsplit(s, "\n", -1);
    bool code = false, blank = false, first = true;
    for (char **w = all; *w; w++) {
        char *whole = g_strdup(*w), *l = g_strstrip(*w);
        if (g_str_has_prefix(l, "```")) code = !code;
        else if (!*l) blank = true;
        else {
            int space = first ? before : blank ? 7 : 2, hang = 0, from = here(), hashes = strspn(l, "#"), digits = strspn(l, "0123456789");
            if (code) put(whole, -1, "code");
            else {
                bool strong = hashes && hashes < 5 && l[hashes] == ' ';
                if (g_str_has_prefix(l, "- ") || g_str_has_prefix(l, "* ") || g_str_has_prefix(l, "• ")) put("•\t", -1, look), l += *l == '-' || *l == '*' ? 2 : strlen("• "), hang = 12;
                else if (digits && digits < 3 && (l[digits] == '.' || l[digits] == ')') && l[digits + 1] == ' ') put(l, digits + 1, look), put("\t", 1, look), l += digits + 2, hang = 20;
                else if (strong) l += hashes + 1;
                styled(l, look, strong);
            }
            put("\n", 1, look);
            put_on(from, lines_from(SIDE + left, SIDE + left + hang, space, SIDE, GTK_JUSTIFY_LEFT));
            blank = first = false;
        }
        g_free(whole);
    }
    g_strfreev(all);
}

// Small ones for the text. The files can be large, and are the same ones again and again.
static GdkTexture *small_picture(const char *path) {
    static GHashTable *all;
    if (!all) all = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, g_object_unref);
    GdkTexture *t = g_hash_table_lookup(all, path);
    if (t) return t;
    GdkPixbuf *p = gdk_pixbuf_new_from_file_at_size(path, 640, 640, NULL);
    if (!p) return NULL;
    t = gdk_texture_new_for_pixbuf(p);
    g_object_unref(p);
    g_hash_table_insert(all, g_strdup(path), t);
    return t;
}
static bool add_pictures(J *paths, int left, bool right, int before, double wide, double tall) {
    int from = here(), n = 0;
    for (int i = 0; i < many(paths); i++) {
        const char *path = text(nth(paths, i));
        GdkTexture *t = small_picture(path);
        if (!t) continue;
        double w = gdk_texture_get_width(t), h = gdk_texture_get_height(t), k = fmin(fmin(wide / w, tall / h), 1);
        if (n++) put(" ", 1, "plain");
        int at = here();
        put_bit(NULL, 0, 0, 0, t, round(w * k), round(h * k));
        opens(at, g_strconcat("pic:", path, NULL));
    }
    if (!n) return false;
    put("\n", 1, "plain");
    put_on(from, lines_from(SIDE + left, SIDE + left, before, SIDE, right ? GTK_JUSTIFY_RIGHT : GTK_JUSTIFY_LEFT));
    return true;
}

static bool is(const char *a, const char *b) { return !strcmp(a, b); }
static bool is_step(const char *k) { return is(k, "did") || is(k, "step") || is(k, "failed") || is(k, "stop"); }

static void add_row(const char *kind, const char *text_, const char *more, J *pictures, int n, J *last, bool live) {
    const char *before = text_in(last, "who");
    bool open = is_open(n), first = !last;
    int inside = across - 2 * SIDE;

    if (is(kind, "you")) {
        // One's own words stand on the right, in a bubble that is as wide as they are.
        bool any = add_pictures(pictures, 0, true, first ? 4 : 20, 150, 110);
        if (!*text_) return;
        PangoLayout *l = gtk_widget_create_pango_layout(chat, text_);
        int w, h, from = here();
        pango_layout_set_width(l, (inside - 46) * PANGO_SCALE);
        pango_layout_set_wrap(l, PANGO_WRAP_WORD_CHAR);
        pango_layout_get_pixel_size(l, &w, &h);
        g_object_unref(l);
        w += 2;
        int left = across - SIDE - 11 - w;
        char **all = g_strsplit(text_, "\n", -1);
        for (char **p = all; *p; p++) {
            int at = here();
            put(*p, -1, "plain"), put("\n", 1, "plain");
            put_on(at, lines_from(left, left, p == all ? (any ? 14 : first ? 12 : 24) : 0, SIDE + 10, GTK_JUSTIFY_LEFT));
        }
        g_strfreev(all);
        paper(BUBBLE, from, w);
        return;
    }
    int space = first ? 6 : is(before, "you") ? 18 : is_step(kind) && is_step(before) ? 5 : 10;
    // The box of the one before reaches a bit further down than its words.
    if (*text_in(last, "more") && !many(in(last, "pictures")) && is_open(n - 1)) space += 9;
    if (is(kind, "mate")) return paragraphs(text_, "plain", 0, space);
    if (is(kind, "thought")) {
        int from = here();
        bool cut = !live && g_utf8_strlen(text_, -1) > MOST_THOUGHT;
        if (cut && !open) {
            const char *at = g_utf8_offset_to_pointer(text_, SOME_THOUGHT), *blank = g_strrstr_len(text_, at - text_, " ");
            char *some = g_strdup_printf("%.*s …", (int)((blank ? blank : at) - text_), text_);
            paragraphs(some, "soft", 11, space);
            g_free(some);
        } else paragraphs(text_, "soft", 11, space);
        if (cut) {
            int at = here();
            put(open ? "Less" : "More", 4, "press");
            opens(at, g_strdup_printf("row:%d", n));
            put("\n", 1, "soft");
            put_on(at, lines_from(SIDE + 11, SIDE + 11, 3, SIDE, GTK_JUSTIFY_LEFT));
        }
        paper(BAR, from, 0);
        return;
    }

    // Something that happened: a sign, a few words, and behind them what exactly.
    bool wrong = is(kind, "wrong"), asks = is(kind, "ask"), failed = is(kind, "failed"), loud = wrong || asks;
    const char *name = asks ? "question" : wrong ? "wrong" : failed ? "close" : is(kind, "stop") ? "stop" : is(kind, "did") ? "check" : many(pictures) ? "eye" : "find";
    int from = here();
    put_bit(name, asks ? OWN : wrong || failed ? WARNING : SOFT, loud ? 14 : 12, 2, NULL, 0, 0);
    put("\t", 1, loud ? "plain" : "soft");
    styled(text_, loud ? "plain" : "soft", false);
    if (*more) {
        put("\u00a0\u00a0", -1, "soft");
        put_bit(open ? "open" : "closed", SOFT, 9, 0, NULL, 0, 0);
        opens(from, g_strdup_printf("row:%d", n));
    }
    put("\n", 1, loud ? "plain" : "soft");
    put_on(from, lines_from(SIDE, SIDE + SIGN, space, SIDE, GTK_JUSTIFY_LEFT));
    if (*more && open) {
        int box = here();
        char **all = g_strsplit(more, "\n", -1);
        for (char **p = all; *p; p++) {
            int at = here(), indent = strspn(*p, " ");
            // Where something is stands back behind what it is now.
            size_t name_ = strcspn(*p, ":\"{}[]");
            bool colon = (*p)[name_] == ':' && ((*p)[name_ + 1] == ' ' || !(*p)[name_ + 1]);
            if (colon) put(*p, name_ + 1, "soft code"), put(*p + name_ + 1, -1, "small code");
            else put(*p, -1, "small code");
            put("\n", 1, "small code");
            put_on(at, lines_from(SIDE + 10, SIDE + 18 + 7 * indent, p == all ? 13 : 3, SIDE + 10, GTK_JUSTIFY_LEFT));
        }
        g_strfreev(all);
        paper(BOX, box, 0);
    }
    add_pictures(pictures, SIGN, false, *more && open ? 15 : 6, inside - SIGN, 150);
}

// ---- What is behind the words.

typedef struct { GtkTextView parent; } Chat;
typedef struct { GtkTextViewClass parent; } ChatClass;
static GType chat_get_type(void);
G_DEFINE_TYPE(Chat, chat, GTK_TYPE_TEXT_VIEW)
static void chat_init(Chat *_) {}
static GdkRectangle around(int from, int to) {
    GtkTextIter i;
    GdkRectangle a, b;
    gtk_text_buffer_get_iter_at_offset(words_, &i, from);
    gtk_text_view_get_iter_location(GTK_TEXT_VIEW(chat), &i, &a);
    // Without the line break at its end.
    gtk_text_buffer_get_iter_at_offset(words_, &i, MAX(from, to - 1));
    gtk_text_view_get_iter_location(GTK_TEXT_VIEW(chat), &i, &b);
    return (GdkRectangle){a.x, a.y, b.x + b.width - a.x, b.y + b.height - a.y};
}
static void chat_layer(GtkTextView *v, GtkTextViewLayer layer, GtkSnapshot *s) {
    if (layer != GTK_TEXT_VIEW_LAYER_BELOW_TEXT) return;
    GdkRectangle seen;
    gtk_text_view_get_visible_rect(v, &seen);
    GdkRGBA ink;
    gtk_widget_get_color(chat, &ink);
    for (guint i = 0; i < papers->len; i++) {
        Paper *p = &g_array_index(papers, Paper, i);
        GdkRectangle a = around(p->from, p->to);
        if (a.y > seen.y + seen.height + 20 || a.y + a.height < seen.y - 20) continue;
        graphene_rect_t r = p->kind == BUBBLE ? GRAPHENE_RECT_INIT(across - SIDE - 11 - p->wide - 11, a.y - 7, p->wide + 22, a.height + 14) : p->kind == BOX ? GRAPHENE_RECT_INIT(SIDE, a.y - 8, across - 2 * SIDE, a.height + 16) : GRAPHENE_RECT_INIT(SIDE, a.y, 2, a.height);
        GskRoundedRect o;
        gsk_rounded_rect_init_from_rect(&o, &r, p->kind == BUBBLE ? 14 : p->kind == BOX ? 9 : 1);
        GdkRGBA c = ink;
        c.alpha *= p->kind == BUBBLE ? 0.13 : p->kind == BOX ? 0.07 : 0.18;
        gtk_snapshot_push_rounded_clip(s, &o);
        gtk_snapshot_append_color(s, &c, &r);
        gtk_snapshot_pop(s);
    }
}
// Only the words.
static void chat_copy(GtkTextView *v) {
    GtkTextIter a, b;
    if (!gtk_text_buffer_get_selection_bounds(words_, &a, &b)) return;
    char *all = gtk_text_buffer_get_slice(words_, &a, &b, FALSE);
    GString *s = g_string_new(all);
    g_free(all);
    g_string_replace(s, "\u00a0\u00a0\ufffc", "", 0), g_string_replace(s, "\ufffc\t", "", 0), g_string_replace(s, "\ufffc", "", 0);
    g_string_replace(s, "•\t", "- ", 0), g_string_replace(s, "\t", " ", 0);
    char *from = s->str;
    while (*from == '\n') from++;
    while (s->len && s->str[s->len - 1] == '\n') g_string_truncate(s, s->len - 1);
    if (from < s->str + s->len) gdk_clipboard_set_text(gtk_widget_get_clipboard(chat), from);
    g_string_free(s, TRUE);
}
static void chat_class_init(ChatClass *k) { GTK_TEXT_VIEW_CLASS(k)->snapshot_layer = chat_layer, GTK_TEXT_VIEW_CLASS(k)->copy_clipboard = chat_copy; }

// ---- The text as a whole.

static GtkAdjustment *height(void) { return gtk_scrolled_window_get_vadjustment(GTK_SCROLLED_WINDOW(scroll)); }
static void go_down(void) { gtk_adjustment_set_value(height(), gtk_adjustment_get_upper(height())); }
void chat_to_the_end(void) { stick = true, go_down(); }
// GTK moves it as well, when it finds out how tall the lines are. Only a hand leaves the end.
static bool finger;
static gboolean rolled(GtkEventControllerScroll *_, double dx, double dy, gpointer __) { if (dy < 0) stick = false; return FALSE; }
static void grabbed(GtkGestureClick *_, int n, double x, double y, gpointer __) { finger = true; }
static void let_go(GtkGesture *_, GdkEventSequence *__, gpointer ___) { finger = false; }
static void moved(GtkAdjustment *a, gpointer _) {
    bool end = gtk_adjustment_get_value(a) + gtk_adjustment_get_page_size(a) >= gtk_adjustment_get_upper(a) - 30;
    if (end || finger) stick = end;
}
// Who is at the end stays there while it grows.
static void grown(GtkAdjustment *a, gpointer _) { if (stick) go_down(); }

// Writes everything from row `k` on anew. What is before it stays as it is, and so does what is selected there.
static void write_from(int k) {
    if (k < (int)starts->len) {
        GtkTextIter a, b;
        int at = g_array_index(starts, int, k);
        gtk_text_buffer_get_iter_at_offset(words_, &a, at);
        gtk_text_buffer_get_end_iter(words_, &b);
        gtk_text_buffer_delete(words_, &a, &b);
        g_array_set_size(starts, k);
        while (papers->len && g_array_index(papers, Paper, papers->len - 1).from >= at) g_array_set_size(papers, papers->len - 1);
        while (presses->len && g_array_index(presses, Opens, presses->len - 1).from >= at) g_free(g_array_index(presses, Opens, presses->len - 1).what), g_array_set_size(presses, presses->len - 1);
    }
    for (int i = k; i < many(rows); i++) {
        J *r = nth(rows, i);
        int at = here();
        g_array_append_val(starts, at);
        add_row(text_in(r, "who"), text_in(r, "text"), text_in(r, "more"), in(r, "pictures"), i, nth(rows, i - 1), false);
    }
    // What it is just now saying stands behind the rows, as if it was one.
    if (live_text && *live_text) {
        int at = here();
        g_array_append_val(starts, at);
        add_row(live_who, live_text, "", NULL, many(rows), nth(rows, many(rows) - 1), true);
    }
}

void chat_shows(J *now, const char *who, const char *text_) {
    int k = 0, was = many(rows), n = many(now);
    while (k < n && k < was && same_json(nth(now, k), nth(rows, k))) k++;
    if (rows && k == was && k == n && !g_strcmp0(text_, live_text)) return;
    bool mine = false;
    for (int i = k; i < was; i++) g_hash_table_remove(opened, GINT_TO_POINTER(i + 1));
    for (int i = k; i < n; i++) mine |= is(text_in(nth(now, i), "who"), "you");
    // Its own copy, as the note goes.
    J *old = rows;
    rows = now ? read_json((const uint8_t *)now->raw, now->len) : NULL;
    free_json(old);
    g_free(live_who), g_free(live_text);
    live_who = g_strdup(who), live_text = g_strdup(text_);
    // Who reads further up isn't taken away from there, unless they said something themselves.
    if (mine || k < was) stick = true;
    write_from(k);
    if (stick) go_down();
}
void chat_live(const char *who, const char *text_) {
    if (!g_strcmp0(who, live_who) && !g_strcmp0(text_, live_text)) return;
    // Mostly there is only more of it.
    g_free(live_who), g_free(live_text);
    live_who = g_strdup(who), live_text = g_strdup(text_);
    write_from(many(rows));
    if (stick) go_down();
}

// ---- Pressing on it.

static Opens *at(double x, double y) {
    GtkTextIter i;
    int a, b;
    gtk_text_view_window_to_buffer_coords(GTK_TEXT_VIEW(chat), GTK_TEXT_WINDOW_WIDGET, x, y, &a, &b);
    if (!gtk_text_view_get_iter_at_location(GTK_TEXT_VIEW(chat), &i, a, b)) return NULL;
    int n = gtk_text_iter_get_offset(&i);
    for (guint k = 0; k < presses->len; k++) {
        Opens *o = &g_array_index(presses, Opens, k);
        if (n >= o->from && n < o->to) return o;
    }
    return NULL;
}
static void shut(GtkPopover *p, gpointer _) { after(0, (void (*)(gpointer))gtk_widget_unparent, p); }
static void pressed(GtkGestureClick *g, int n, double x, double y, gpointer _) {
    Opens *o = n == 1 && !gtk_text_buffer_get_has_selection(words_) ? at(x, y) : NULL;
    if (!o) return;
    if (g_str_has_prefix(o->what, "row:")) {
        int k = atoi(o->what + 4);
        if (!g_hash_table_remove(opened, GINT_TO_POINTER(k + 1))) g_hash_table_add(opened, GINT_TO_POINTER(k + 1));
        // What was opened last is there to be seen. Anything else stays where it is.
        stick = stick && k + 1 >= many(rows);
        write_from(k);
        if (stick) go_down();
        return;
    }
    if (g_str_has_prefix(o->what, "web:")) {
        GtkUriLauncher *l = gtk_uri_launcher_new(o->what + 4);
        gtk_uri_launcher_launch(l, GTK_WINDOW(window), NULL, NULL, NULL);
        g_object_unref(l);
        return;
    }
    GdkTexture *t = gdk_texture_new_from_filename(o->what + 4, NULL);
    if (!t) return;
    double w = gdk_texture_get_width(t), h = gdk_texture_get_height(t), k = fmin(fmin(640 / w, 480 / h), 1);
    GtkWidget *p = gtk_popover_new(), *i = photo_view(9, 0);
    set_photo(i, t);
    g_object_unref(t);
    gtk_widget_set_size_request(i, round(w * k), round(h * k));
    gtk_popover_set_child(GTK_POPOVER(p), i);
    gtk_widget_set_parent(p, chat);
    gtk_popover_set_position(GTK_POPOVER(p), GTK_POS_LEFT);
    gtk_popover_set_pointing_to(GTK_POPOVER(p), &(GdkRectangle){SIDE, y, 1, 1});
    ON(p, "closed", shut, NULL);
    gtk_popover_popup(GTK_POPOVER(p));
}
static void over_it(GtkEventControllerMotion *_, double x, double y, gpointer __) {
    static bool was;
    bool now = at(x, y);
    if (now != was) gtk_widget_set_cursor_from_name(chat, now ? "pointer" : "text");
    was = now;
}
// Writing begins wherever one is in the panel.
static gboolean key(GtkEventControllerKey *_, guint k, guint code, GdkModifierType m, gpointer __) {
    gunichar c = gdk_keyval_to_unicode(k);
    if (k == GDK_KEY_Escape) return to_picture(), TRUE;
    if (c < 32 || c == 127 || m & (GDK_CONTROL_MASK | GDK_ALT_MASK | GDK_SUPER_MASK)) return FALSE;
    char s[8] = {0};
    g_unichar_to_utf8(c, s);
    start_message();
    message_adds(s);
    return TRUE;
}

GtkWidget *build_chat(int width) {
    across = width;
    starts = g_array_new(FALSE, TRUE, sizeof(int)), papers = g_array_new(FALSE, TRUE, sizeof(Paper)), presses = g_array_new(FALSE, TRUE, sizeof(Opens));
    opened = g_hash_table_new(g_direct_hash, g_direct_equal);
    chat = g_object_new(chat_get_type(), "editable", FALSE, "cursor-visible", FALSE, "wrap-mode", GTK_WRAP_WORD_CHAR, "top-margin", 4, "bottom-margin", 12, "pixels-inside-wrap", 1, NULL);
    gtk_widget_add_css_class(chat, "chat");
    gtk_accessible_update_property(GTK_ACCESSIBLE(chat), GTK_ACCESSIBLE_PROPERTY_LABEL, "Conversation", -1);
    words_ = gtk_text_view_get_buffer(GTK_TEXT_VIEW(chat));
    gtk_text_buffer_set_enable_undo(words_, FALSE);
    GdkRGBA soft = {0.5, 0.5, 0.5, 1}, own = accent();
    gtk_text_buffer_create_tag(words_, "plain", "scale-set", FALSE, NULL);
    gtk_text_buffer_create_tag(words_, "soft", "scale", 0.92, "foreground-rgba", &soft, NULL);
    gtk_text_buffer_create_tag(words_, "press", "scale", 0.92, "weight", 600, NULL);
    gtk_text_buffer_create_tag(words_, "strong", "weight", 700, NULL);
    gtk_text_buffer_create_tag(words_, "link", "foreground-rgba", &own, "underline", PANGO_UNDERLINE_SINGLE, NULL);
    gtk_text_buffer_create_tag(words_, "code", "family", "monospace", "scale", 0.9, NULL);
    gtk_text_buffer_create_tag(words_, "small code", "family", "monospace", "scale", 0.85, NULL);
    gtk_text_buffer_create_tag(words_, "soft code", "family", "monospace", "scale", 0.85, "foreground-rgba", &soft, NULL);
    GtkGesture *g = gtk_gesture_click_new();
    // After the text itself, which may have selected something.
    ON(g, "released", pressed, NULL);
    gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(g), GTK_PHASE_CAPTURE);
    gtk_widget_add_controller(chat, GTK_EVENT_CONTROLLER(g));
    GtkEventController *m = gtk_event_controller_motion_new(), *k = gtk_event_controller_key_new();
    ON(m, "motion", over_it, NULL), ON(k, "key-pressed", key, NULL);
    gtk_widget_add_controller(chat, m), gtk_widget_add_controller(chat, k);
    scroll = gtk_scrolled_window_new();
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(scroll), GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC);
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(scroll), chat);
    gtk_widget_set_vexpand(scroll, TRUE);
    GtkEventController *w = gtk_event_controller_scroll_new(GTK_EVENT_CONTROLLER_SCROLL_VERTICAL);
    gtk_event_controller_set_propagation_phase(w, GTK_PHASE_CAPTURE);
    ON(w, "scroll", rolled, NULL);
    GtkGesture *hold = gtk_gesture_click_new();
    gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(hold), GTK_PHASE_CAPTURE);
    ON(hold, "pressed", grabbed, NULL), ON(hold, "end", let_go, NULL);
    gtk_widget_add_controller(scroll, w), gtk_widget_add_controller(scroll, GTK_EVENT_CONTROLLER(hold));
    ON(height(), "value-changed", moved, NULL), ON(height(), "changed", grown, NULL);
    return scroll;
}
#endif
