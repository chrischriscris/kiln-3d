// The conversation with the agent, beside the picture. What either of them says is worked out in Blood.
#include "gnome.h"
#if HAS_GTK

enum { WIDE = 320 };
static GtkWidget *panel, *who, *think, *think_words, *doing, *doing_row, *wheel, *about, *about_pill, *about_sign, *ask, *circle, *compare;
static J *thoughts;
static char *name;
static bool busy, open_, circled, lit;

bool talk_open(void) { return open_; }
bool talk_busy(void) { return busy; }
const char *talk_name(void) { return name ? name : "Agent"; }
int talk_room(void) { return open_ ? WIDE + 10 : 0; }

static void refresh(void) {
    bool stop = busy && !message_ready();
    set_sign(ask, stop ? "stop" : "send");
    says(ask, stop ? "Stop" : "Send");
    gtk_widget_set_sensitive(ask, stop || message_ready());
}
static void send(void) {
    if (message_ready()) send_message();
    else if (busy) happened(STOP, 0, 0, 0, 0);
}
static void chose(GtkDropDown *d, GParamSpec *_, gpointer __) { if (!quiet) happened_to(WHO, gtk_drop_down_get_selected(d), 0, 0, 0, 0); }
static void circle_it(void) { happened(CIRCLE, 0, 0, 0, 0); }
static void fresh(void) { happened(FRESH, 0, 0, 0, 0); }

// ---- Which model it thinks with, and how hard.

static const char *on_of(J *all) {
    for (int i = 0; i < many(all); i++) if (yes_in(nth(all, i), "on")) return text_in(nth(all, i), "name");
    return NULL;
}
static void picked(GtkButton *b, gpointer kind) {
    gtk_menu_button_popdown(GTK_MENU_BUTTON(think));
    J *d = g_object_get_data(G_OBJECT(b), "d");
    // Shows it at once. A picture in the making can take a moment before anybody hears of it.
    const char *model = on_of(in(thoughts, "models")), *effort = on_of(in(thoughts, "efforts"));
    if (GPOINTER_TO_INT(kind) == MODEL) model = text_in(d, "name");
    else effort = text_in(d, "name");
    char *s = effort ? g_strdup_printf("%s, %s", model ? model : "", effort) : g_strdup(model ? model : "");
    gtk_label_set_text(GTK_LABEL(think_words), s);
    g_free(s);
    said(GPOINTER_TO_INT(kind), text_in(d, "id"), 0, 0, 0);
}
static GtkWidget *option(J *d, int kind) {
    GtkWidget *b = gtk_button_new(), *c = column(0, words(text_in(d, "name"), NULL), NULL), *tick = image("check", 14);
    if (*text_in(d, "about")) gtk_box_append(GTK_BOX(c), words(text_in(d, "about"), "soft small"));
    gtk_widget_set_opacity(tick, yes_in(d, "on"));
    gtk_button_set_child(GTK_BUTTON(b), row(16, c, gap(), tick, NULL));
    gtk_widget_add_css_class(b, "flat"), gtk_widget_add_css_class(b, "option");
    gtk_accessible_update_property(GTK_ACCESSIBLE(b), GTK_ACCESSIBLE_PROPERTY_LABEL, text_in(d, "name"), -1);
    g_object_set_data(G_OBJECT(b), "d", d);
    ON(b, "clicked", picked, GINT_TO_POINTER(kind));
    return b;
}
static GtkWidget *heading(const char *s) {
    GtkWidget *l = words(s, "heading small soft");
    room(l, 9, 4);
    return l;
}
// {"title", "models": [{"id", "name", "about", "older", "on"}], "efforts": [...]}
static void show_think(J *d) {
    if (same_json(d, thoughts)) return;
    J *old = thoughts;
    thoughts = d ? read_json((const uint8_t *)d->raw, d->len) : NULL;
    d = thoughts;
    gtk_widget_set_visible(think, *text_in(d, "title"));
    gtk_label_set_text(GTK_LABEL(think_words), text_in(d, "title"));
    GtkWidget *all = column(0, heading("Model"), NULL), *aside = column(0, NULL), *s = gtk_scrolled_window_new(), *p = gtk_popover_new();
    J *models = in(d, "models"), *efforts = in(d, "efforts");
    for (int i = 0; i < many(models); i++) {
        J *m = nth(models, i);
        gtk_box_append(GTK_BOX(yes_in(m, "older") && !yes_in(m, "on") ? aside : all), option(m, MODEL));
    }
    if (gtk_widget_get_first_child(aside)) {
        GtkWidget *e = gtk_expander_new("Older Models");
        gtk_expander_set_child(GTK_EXPANDER(e), aside);
        room(e, 6, 4);
        gtk_box_append(GTK_BOX(all), e);
    } else g_object_ref_sink(aside), g_object_unref(aside);
    if (many(efforts)) gtk_box_append(GTK_BOX(all), heading("Thinking Effort"));
    for (int i = 0; i < many(efforts); i++) gtk_box_append(GTK_BOX(all), option(nth(efforts, i), EFFORT));
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(s), GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC);
    gtk_scrolled_window_set_propagate_natural_height(GTK_SCROLLED_WINDOW(s), TRUE), gtk_scrolled_window_set_propagate_natural_width(GTK_SCROLLED_WINDOW(s), TRUE);
    gtk_scrolled_window_set_max_content_height(GTK_SCROLLED_WINDOW(s), 520);
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(s), all);
    gtk_popover_set_child(GTK_POPOVER(p), s);
    gtk_menu_button_set_popover(GTK_MENU_BUTTON(think), p);
    free_json(old);
}

// {"who": which of the "agents", "busy", "doing", "about": what is touched, "live": {"who", "text"}, "think": see above,
// "rows": [{"who", "text", "more", "pictures"}]}
static void read_talk(Note *n) {
    J *d = n->d, *agents = in(d, "agents");
    if (!panel || !d) return;
    int which = number_in(d, "who");
    quiet = true;
    set_choices(who, agents);
    gtk_drop_down_set_selected(GTK_DROP_DOWN(who), which);
    quiet = false;
    g_free(name);
    name = g_strdup(text(nth(agents, which)));
    show_think(in(d, "think"));
    busy = yes_in(d, "busy");
    gtk_widget_set_sensitive(who, !busy);
    message_to(name);
    gtk_label_set_text(GTK_LABEL(doing), text_in(d, "doing"));
    gtk_widget_set_visible(doing_row, busy);
    gtk_spinner_set_spinning(GTK_SPINNER(wheel), busy);
    gtk_label_set_text(GTK_LABEL(about), text_in(d, "about"));
    gtk_widget_set_visible(about_pill, *text_in(d, "about"));
    // What to say about it comes next.
    if (yes_in(d, "circled") && !circled && open_) start_message();
    circled = yes_in(d, "circled");
    gtk_image_set_from_paintable(GTK_IMAGE(about_sign), sign(circled ? "circle" : "scope"));
    light_circle(writing() && !circled && lit);
    gtk_widget_set_visible(compare, yes_in(d, "compare"));
    refresh();
    J *live = in(d, "live");
    chat_shows(in(d, "rows"), text_in(live, "who"), text_in(live, "text"));
}
void kiln_window_talk(const uint8_t *json, size_t n) { later(read_talk, note_with(json, n)); }

// More of what it is thinking or saying.
static void read_live(Note *n) { if (panel) chat_live(n->s, n->t); }
void kiln_window_live(const uint8_t *w, size_t n, const uint8_t *t, size_t m) {
    Note *q = note_of(NULL, 0);
    if (q) q->s = text_of(w, n), q->t = text_of(t, m);
    later(read_live, q);
}

void light_circle(bool y) {
    lit = y;
    if (!circle) return;
    (y || circled ? gtk_widget_add_css_class : gtk_widget_remove_css_class)(circle, "accent");
    (y || circled ? gtk_widget_remove_css_class : gtk_widget_add_css_class)(circle, "soft");
    gtk_widget_set_tooltip_text(circle, circled ? "Take the circle away" : "Circle something in the picture");
}

void toggle_talk(void) {
    if (!panel) return;
    open_ = !open_;
    present(panel, open_);
    if (open_ && details_open()) toggle_details();
    make_room();
    if (open_) chat_to_the_end(), start_message();
    else to_picture();
}

static GtkWidget *plain(const char *sign_, const char *what, void (*f)(void)) {
    GtkWidget *b = tool(sign_, what, G_CALLBACK(f), NULL);
    gtk_widget_add_css_class(b, "round-tool"), gtk_widget_add_css_class(b, "soft");
    return b;
}

void build_talk(void) {
    look(".flat-drop > button { background: none; font-weight: bold; padding: 0 6px; min-height: 30px; }"
         "button.option { padding: 5px 9px; border-radius: 9px; font-weight: normal; }"
         "button.round-tool { min-width: 28px; min-height: 28px; padding: 0; border-radius: 999px; }"
         "button.send { min-width: 28px; min-height: 28px; padding: 0; border-radius: 999px; }"
         "button.chip-close { min-width: 16px; min-height: 16px; padding: 0; border-radius: 999px; background: alpha(black, 0.65); color: white; }"
         ".think > button { font-weight: normal; }");
    who = choice(NULL, G_CALLBACK(chose), NULL);
    gtk_widget_add_css_class(who, "flat-drop");
    gtk_accessible_update_property(GTK_ACCESSIBLE(who), GTK_ACCESSIBLE_PROPERTY_LABEL, "Who to ask", -1);
    think = gtk_menu_button_new();
    think_words = words("", "small soft");
    gtk_menu_button_set_child(GTK_MENU_BUTTON(think), think_words);
    gtk_menu_button_set_always_show_arrow(GTK_MENU_BUTTON(think), TRUE);
    gtk_menu_button_set_has_frame(GTK_MENU_BUTTON(think), FALSE);
    gtk_widget_add_css_class(think, "think");
    gtk_widget_set_valign(think, GTK_ALIGN_CENTER);
    says(think, "Model and thinking effort");
    gtk_widget_set_visible(think, FALSE);
    GtkWidget *head = row(2, who, at_most(think, 170), gap(), plain("new-talk", "New conversation", fresh), NULL);
    room(head, 8, 5);

    wheel = gtk_spinner_new();
    doing = words("", "soft small");
    doing_row = row(7, wheel, doing, NULL);
    room(doing_row, 16, 0);
    gtk_widget_set_visible(doing_row, FALSE);

    about = words("", "small bold");
    about_sign = image("scope", 12);
    about_pill = row(5, about_sign, about, NULL);
    gtk_widget_set_visible(about_pill, FALSE);
    GtkWidget *field_ = build_message(refresh), *chips = build_chips();
    ask = tool("send", "Send", G_CALLBACK(send), NULL);
    gtk_widget_remove_css_class(ask, "flat");
    gtk_widget_add_css_class(ask, "send"), gtk_widget_add_css_class(ask, "suggested-action");
    circle = plain("circle", "Circle Something", circle_it);
    gtk_widget_set_valign(ask, GTK_ALIGN_END), gtk_widget_set_valign(circle, GTK_ALIGN_END);
    GtkWidget *box = column(6, about_pill, chips, row(6, circle, field_, ask, NULL), NULL), *edge = column(0, box, NULL);
    room(box, 6, 6);
    room(about_pill, 6, 0), room(chips, 4, 0);
    gtk_widget_add_css_class(edge, "box");
    room(edge, 10, 0);

    compare = gtk_button_new();
    gtk_button_set_child(GTK_BUTTON(compare), row(7, image("compare", 16), words("Before and After", NULL), NULL));
    gtk_widget_set_focus_on_click(compare, FALSE);
    ON(compare, "clicked", toggle_compare, NULL);
    gtk_widget_set_halign(compare, GTK_ALIGN_START);
    gtk_widget_set_margin_start(compare, 14);
    gtk_widget_set_visible(compare, FALSE);

    GtkWidget *all = column(8, head, build_chat(WIDE), doing_row, compare, edge, NULL);
    gtk_box_set_spacing(GTK_BOX(all), 8);
    gtk_widget_set_margin_bottom(all, 10);
    panel = floating(exactly(all, WIDE), "panel");
    catching(panel);
    gtk_widget_set_overflow(panel, GTK_OVERFLOW_HIDDEN);
    place(panel, GTK_ALIGN_END, GTK_ALIGN_FILL);
    gtk_widget_set_margin_top(panel, 10), gtk_widget_set_margin_bottom(panel, 10), gtk_widget_set_margin_end(panel, 10);
    gtk_widget_set_visible(panel, FALSE);
    gtk_overlay_add_overlay(GTK_OVERLAY(over), panel);
    refresh();
}
#endif
