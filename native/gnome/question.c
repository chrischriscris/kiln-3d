// What the agent asks, at the spot in the picture that it is about: a mark for each question, and one card for the one
// that is open. What the answers do is decided in Blood.
#include "gnome.h"
#if HAS_GTK

enum { WIDE = 288, ROOM = 16, DOT = 32, MOST = 32, FOLDED = -1 };
static GtkWidget *card, *own, *spots[MOST];
static J *latest;
static float *places;
static size_t known;
static int open_ = FOLDED;

// As `held` has them.
enum { PEEK, UNPEEK, PICK, OWN_WORDS, YOU_DECIDE, UNFOLDED };
static void tell(int what, float which, const char *s) {
    char *both = g_strdup_printf("%d\n%s", open_, s);
    told((Deed){ASK, what, which, 0, 0, 0}, both);
    g_free(both);
}
static void show_card(int which);
static J *all(void) { return in(latest, "questions"); }
static J *question(int id) {
    for (int i = 0; i < many(all()); i++) if ((int)number_in(nth(all(), i), "id") == id) return nth(all(), i);
    return NULL;
}

static void spot(GtkButton *_, gpointer id) { show_card(open_ == GPOINTER_TO_INT(id) ? FOLDED : GPOINTER_TO_INT(id)); }
static void pick(GtkButton *_, gpointer i) { tell(PICK, GPOINTER_TO_INT(i), ""); }
static void decide(void) { tell(YOU_DECIDE, 0, ""); }
static void send(void) {
    char *s = g_strstrip(g_strdup(gtk_editable_get_text(GTK_EDITABLE(own))));
    if (*s) tell(OWN_WORDS, 0, s);
    g_free(s);
}
static gboolean own_key(GtkEventControllerKey *_, guint k, guint code, GdkModifierType m, gpointer __) { return k == GDK_KEY_Escape && fold_question(); }
// As long as the pointer is on an answer, or the keyboard, the picture shows what it would do.
static void peek(gpointer i) { if (open_ != FOLDED) tell(PEEK, GPOINTER_TO_INT(i), ""); }
static void unpeek(void) { if (open_ != FOLDED) tell(UNPEEK, 0, ""); }
static void pointer_on(GtkEventControllerMotion *_, double x, double y, gpointer i) { peek(i); }
static void pointer_off(GtkEventControllerMotion *_, gpointer i) { unpeek(); }
static void keys_on(GtkEventControllerFocus *_, gpointer i) { peek(i); }
static void keys_off(GtkEventControllerFocus *_, gpointer i) { unpeek(); }

bool fold_question(void) {
    if (open_ == FOLDED) return false;
    show_card(FOLDED);
    return true;
}

static GtkWidget *contents(J *q) {
    const char *who = text_in(latest, "who"), *about = text_in(q, "about");
    char *s = *about ? g_strdup_printf("%s, about %s", who, about) : g_strdup(who);
    GtkWidget *from = words(s, "soft small"), *text_ = words(text_in(q, "text"), "large bold"), *rows = column(8, column(3, from, text_, NULL), NULL);
    g_free(s);
    gtk_label_set_ellipsize(GTK_LABEL(text_), PANGO_ELLIPSIZE_NONE);
    gtk_label_set_wrap(GTK_LABEL(text_), TRUE);
    gtk_widget_set_margin_bottom(text_, 4);
    J *answers = in(q, "answers");
    for (int i = 0; i < many(answers); i++) {
        J *a = nth(answers, i);
        GtkWidget *b = worded(text_in(a, "name"), G_CALLBACK(pick), GINT_TO_POINTER(i));
        gtk_widget_set_tooltip_text(b, text_in(a, "name"));
        if (yes_in(a, "shows")) {
            GtkEventController *m = gtk_event_controller_motion_new(), *f = gtk_event_controller_focus_new();
            ON(m, "enter", pointer_on, GINT_TO_POINTER(i)), ON(m, "leave", pointer_off, NULL);
            ON(f, "enter", keys_on, GINT_TO_POINTER(i)), ON(f, "leave", keys_off, NULL);
            gtk_widget_add_controller(b, m), gtk_widget_add_controller(b, f);
        }
        gtk_box_append(GTK_BOX(rows), b);
    }
    own = gtk_entry_new();
    gtk_entry_set_placeholder_text(GTK_ENTRY(own), many(answers) ? "Something else" : "Answer");
    gtk_editable_set_width_chars(GTK_EDITABLE(own), 1);
    gtk_widget_set_hexpand(own, TRUE);
    gtk_accessible_update_property(GTK_ACCESSIBLE(own), GTK_ACCESSIBLE_PROPERTY_LABEL, "Answer", -1);
    ON(own, "activate", send, NULL);
    GtkEventController *k = gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(k, GTK_PHASE_CAPTURE);
    ON(k, "key-pressed", own_key, NULL);
    gtk_widget_add_controller(own, k);
    GtkWidget *b = worded("You Decide", G_CALLBACK(decide), NULL);
    s = g_strconcat("Leave it to ", who, NULL);
    gtk_widget_set_tooltip_text(b, s);
    g_free(s);
    gtk_box_append(GTK_BOX(rows), row(8, own, b, NULL));
    room(rows, ROOM, ROOM);
    return rows;
}

// Puts the marks where they belong, or at the edge if that is out of sight, and the card beside its own.
void place_questions(void) {
    double w = gtk_widget_get_width(over), h = gtk_widget_get_height(over), edge = 14, left = fmax(edge, tools_room() + details_left() + 8), right = w - talk_room() - details_right() - edge;
    double xs[MOST], ys[MOST];
    for (int i = 0; i < MIN(many(all()), MOST); i++) {
        bool here = known >= (size_t)(i + 1) * 2;
        if (!spots[i]) continue;
        gtk_widget_set_visible(spots[i], here);
        xs[i] = ys[i] = -1e6;
        if (!here) continue;
        double x = fmin(fmax(places[i * 2] * w - DOT / 2, left), right - DOT), y = fmin(fmax(places[i * 2 + 1] * h - DOT - 8, 14), h - edge - DOT);
        // Two about the same thing stand side by side.
        for (int k = 0; k < i; k++) if (fabs(xs[k] - x) < DOT && fabs(ys[k] - y) < DOT) x = xs[k] + DOT + 4;
        xs[i] = x, ys[i] = y;
        gtk_widget_set_margin_start(spots[i], MAX(round(x), 0)), gtk_widget_set_margin_top(spots[i], MAX(round(y), 0));
        if (!card || open_ != (int)number_in(nth(all(), i), "id")) continue;
        double beside = x + DOT + 12;
        if (beside + WIDE > right) beside = x - 12 - WIDE;
        gtk_widget_set_margin_start(card, MAX(round(fmin(fmax(beside, left), right - WIDE)), 0));
        gtk_widget_set_margin_top(card, MAX(round(fmin(fmax(y - 14, 14), h - edge - tall_of(card))), 0));
    }
}

static void take_off(gpointer w) { gtk_overlay_remove_overlay(GTK_OVERLAY(over), w); }
static void show_card(int which) {
    if (open_ != FOLDED && which == FOLDED && question(open_)) tell(UNPEEK, 0, "");
    J *q = which == FOLDED ? NULL : question(which);
    open_ = FOLDED;
    if (card) {
        GtkWidget *old = card;
        card = NULL;
        if (in_hand(old)) to_picture();
        present(old, false);
        after(330, take_off, old);
    }
    if (q) {
        open_ = which;
        tell(UNFOLDED, 0, "");
        card = floating(exactly(contents(q), WIDE), "panel");
        place(card, GTK_ALIGN_START, GTK_ALIGN_START);
        gtk_widget_set_visible(card, FALSE);
        gtk_overlay_add_overlay(GTK_OVERLAY(over), card);
        gtk_widget_insert_after(card, over, card_view());
        put_controls_aside();
        present(card, true);
    }
    place_questions();
}

// Whether they are in the middle of writing something. An empty box is where the last thing was sent from.
static bool mid_word(void) {
    if (!typing()) return false;
    GtkWidget *f = gtk_window_get_focus(GTK_WINDOW(window));
    return GTK_IS_TEXT_VIEW(f) ? gtk_text_buffer_get_char_count(gtk_text_view_get_buffer(GTK_TEXT_VIEW(f))) : *gtk_editable_get_text(GTK_EDITABLE(f));
}

// {"who": the agent, "new": the one that was asked just now, "questions": [{"id", "text", "about", "answers": [{"name", "shows"}]}]}
static void read_asks(Note *n) {
    J *d = n->d, *old = latest;
    if (!d) return;
    J *was = open_ == FOLDED ? NULL : question(open_);
    latest = d, n->d = NULL;
    g_free(places);
    places = NULL, known = 0;
    for (int i = 0; i < MOST; i++) {
        if (spots[i]) gtk_overlay_remove_overlay(GTK_OVERLAY(over), spots[i]);
        spots[i] = NULL;
    }
    for (int i = 0; i < MIN(many(all()), MOST); i++) {
        J *q = nth(all(), i);
        GtkWidget *b = spots[i] = tool("question", text_in(q, "text"), G_CALLBACK(spot), GINT_TO_POINTER((int)number_in(q, "id")));
        gtk_widget_remove_css_class(b, "flat"), gtk_widget_add_css_class(b, "spot");
        place(b, GTK_ALIGN_START, GTK_ALIGN_START);
        gtk_widget_set_visible(b, FALSE);
        gtk_overlay_add_overlay(GTK_OVERLAY(over), b);
        gtk_widget_insert_before(b, over, card_view());
    }
    // The open one is gone, or a new one came while nobody is in the middle of something.
    if (open_ != FOLDED && !same_json(was, question(open_))) show_card(FOLDED);
    int new = number_in(d, "new");
    if (new && open_ == FOLDED && !card_out() && !mid_word() && !pointer_is_down()) show_card(new);
    else place_questions();
    free_json(old);
}
void kiln_window_asks(const uint8_t *json, size_t n) { later(read_asks, note_with(json, n)); }

// Two numbers for each of them.
static void read_spots(Note *n) {
    g_free(places);
    places = n->f, known = n->n, n->f = NULL;
    place_questions();
}
void kiln_window_ask_spots(const float *p, size_t n) { later(read_spots, note_of(p, n)); }

void build_questions(void) {}
#endif
