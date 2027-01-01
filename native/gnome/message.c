// What one writes to the agent, and the pictures that go along with it.
#include "gnome.h"
#if HAS_GTK
#include <glib/gstdio.h>

enum { MOST_PICTURES = 5, MOST_TALL = 136 };
static GtkWidget *box, *hint, *chips;
static GtkTextBuffer *text_;
static GPtrArray *files;
static char *last_said;
static void (*changed)(void);

static char *written(void) {
    GtkTextIter a, b;
    gtk_text_buffer_get_bounds(text_, &a, &b);
    return g_strstrip(gtk_text_buffer_get_text(text_, &a, &b, FALSE));
}

// ---- Pictures from elsewhere.

static void show_chips(void);
static void take_out(GtkButton *_, gpointer file) {
    char *folder = g_path_get_dirname(file);
    g_unlink(file), g_rmdir(folder);
    g_free(folder);
    g_ptr_array_remove(files, file);
    show_chips();
}
static void show_chips(void) {
    empty(chips);
    for (guint i = 0; i < files->len; i++) {
        GtkWidget *o = gtk_overlay_new(), *p = photo_view(9, 0), *b = tool("close", "Leave This Picture Out", G_CALLBACK(take_out), files->pdata[i]);
        gtk_widget_set_size_request(p, 48, 48);
        load_photo(p, files->pdata[i], NULL);
        gtk_widget_add_css_class(b, "chip-close");
        gtk_image_set_pixel_size(GTK_IMAGE(gtk_button_get_child(GTK_BUTTON(b))), 9);
        place(b, GTK_ALIGN_END, GTK_ALIGN_START);
        room(b, 2, 2);
        gtk_overlay_set_child(GTK_OVERLAY(o), p), gtk_overlay_add_overlay(GTK_OVERLAY(o), b);
        gtk_box_append(GTK_BOX(chips), o);
    }
    gtk_widget_set_visible(chips, files->len);
    if (changed) changed();
}
static bool take_one(GdkPixbuf *p) {
    if (files->len >= MOST_PICTURES) {
        char *s = g_strdup_printf("%d pictures go along with a message", MOST_PICTURES);
        note(s);
        g_free(s);
        return false;
    }
    char *f = p ? as_file(p, false) : NULL;
    if (f) g_ptr_array_add(files, f);
    else note("The picture can't be read");
    return true;
}
// Files or a picture itself. Says no if there is none among them.
static bool take_pictures(const GValue *v) {
    int n = 0;
    if (G_VALUE_HOLDS(v, GDK_TYPE_TEXTURE)) {
        GdkPixbuf *p = pixbuf_of(g_value_get_object(v));
        take_one(p), n++;
        g_object_unref(p);
    } else if (G_VALUE_HOLDS(v, GDK_TYPE_FILE_LIST)) {
        GSList *all = gdk_file_list_get_files(g_value_get_boxed(v));
        for (GSList *l = all; l; l = l->next) {
            char *path = g_file_get_path(l->data);
            if (!path || !gdk_pixbuf_get_file_info(path, NULL, NULL)) { g_free(path); continue; }
            GdkPixbuf *p = gdk_pixbuf_new_from_file(path, NULL), *up = p ? gdk_pixbuf_apply_embedded_orientation(p) : NULL;
            n++;
            // Photos of a phone lie on their side until one asks how they were meant.
            bool go = take_one(up);
            if (p) g_object_unref(p);
            if (up) g_object_unref(up);
            g_free(path);
            if (!go) break;
        }
        g_slist_free(all);
    }
    if (n) show_chips();
    return n;
}

static void insert(const char *s) {
    gtk_text_buffer_delete_selection(text_, TRUE, TRUE);
    gtk_text_buffer_insert_at_cursor(text_, s, -1);
    gtk_text_view_scroll_mark_onscreen(GTK_TEXT_VIEW(box), gtk_text_buffer_get_insert(text_));
}
static void pasted_words(GObject *c, GAsyncResult *r, gpointer pictures) {
    char *s = gdk_clipboard_read_text_finish(GDK_CLIPBOARD(c), r, NULL);
    if (s) insert(s);
    g_free(s);
}
static void pasted(GObject *c, GAsyncResult *r, gpointer _) {
    const GValue *v = gdk_clipboard_read_value_finish(GDK_CLIPBOARD(c), r, NULL);
    // Files without a picture: just the words.
    if (!v || !take_pictures(v)) gdk_clipboard_read_text_async(GDK_CLIPBOARD(c), NULL, pasted_words, NULL);
}
static void pasted_either(GObject *c, GAsyncResult *r, gpointer _) {
    // Tables and the like come as a picture too, but their words are what one wants.
    char *s = gdk_clipboard_read_text_finish(GDK_CLIPBOARD(c), r, NULL);
    if (s && *s && !g_str_has_prefix(s, "http")) insert(s);
    else gdk_clipboard_read_value_async(GDK_CLIPBOARD(c), GDK_TYPE_TEXTURE, G_PRIORITY_DEFAULT, NULL, pasted, NULL);
    g_free(s);
}
static void paste(GtkTextView *v, gpointer _) {
    GdkClipboard *c = gtk_widget_get_clipboard(box);
    GdkContentFormats *f = gdk_clipboard_get_formats(c);
    bool files_ = gdk_content_formats_contain_gtype(f, GDK_TYPE_FILE_LIST), photo = gdk_content_formats_contain_gtype(f, GDK_TYPE_TEXTURE);
    if (!files_ && !photo) return;
    g_signal_stop_emission_by_name(v, "paste-clipboard");
    if (files_) gdk_clipboard_read_value_async(c, GDK_TYPE_FILE_LIST, G_PRIORITY_DEFAULT, NULL, pasted, NULL);
    else if (gdk_content_formats_contain_gtype(f, G_TYPE_STRING)) gdk_clipboard_read_text_async(c, NULL, pasted_either, NULL);
    else gdk_clipboard_read_value_async(c, GDK_TYPE_TEXTURE, G_PRIORITY_DEFAULT, NULL, pasted, NULL);
}
static gboolean dropped(GtkDropTarget *_, const GValue *v, double x, double y, gpointer __) {
    bool ok = take_pictures(v);
    if (ok) start_message();
    return ok;
}
// The whole panel takes pictures.
void catching(GtkWidget *panel) {
    GtkDropTarget *d = gtk_drop_target_new(G_TYPE_INVALID, GDK_ACTION_COPY);
    gtk_drop_target_set_gtypes(d, (GType[]){GDK_TYPE_FILE_LIST, GDK_TYPE_TEXTURE}, 2);
    gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(d), GTK_PHASE_CAPTURE);
    ON(d, "drop", dropped, NULL);
    gtk_widget_add_controller(panel, GTK_EVENT_CONTROLLER(d));
}

// ---- The box.

static void typed(GtkTextBuffer *_, gpointer __) {
    gtk_widget_set_visible(hint, !gtk_text_buffer_get_char_count(text_));
    if (changed) changed();
}
static gboolean key(GtkEventControllerKey *c, guint k, guint code, GdkModifierType m, gpointer _) {
    bool enter = k == GDK_KEY_Return || k == GDK_KEY_KP_Enter;
    if (k == GDK_KEY_Escape) to_picture();
    // Words that are still being put together end with that key.
    else if (enter && gtk_text_view_im_context_filter_keypress(GTK_TEXT_VIEW(box), gtk_event_controller_get_current_event(GTK_EVENT_CONTROLLER(c)))) return TRUE;
    else if (enter && !(m & (GDK_SHIFT_MASK | GDK_ALT_MASK))) send_message();
    // The way back to what one said last, to say it again a bit differently.
    else if (k == GDK_KEY_Up && last_said && !gtk_text_buffer_get_char_count(text_)) insert(last_said);
    else return FALSE;
    return TRUE;
}

bool message_ready(void) {
    char *s = written();
    bool any = files->len || *s;
    g_free(s);
    return any;
}
void start_message(void) { gtk_widget_grab_focus(box); }
void message_adds(const char *s) { insert(s); }
void message_to(const char *name) {
    char *s = g_strconcat("Message ", name, NULL);
    gtk_label_set_text(GTK_LABEL(hint), s);
    g_free(s);
}
void send_message(void) {
    if (!message_ready()) return;
    char *s = written();
    // The files come first, one on each line.
    GString *all = g_string_new(NULL);
    for (guint i = 0; i < files->len; i++) g_string_append_printf(all, "%s\n", (char *)files->pdata[i]);
    g_string_append(all, s);
    told((Deed){SAY, files->len, 0, 0, 0, 0}, all->str);
    g_string_free(all, TRUE);
    if (*s) g_free(last_said), last_said = s;
    else g_free(s);
    g_ptr_array_set_size(files, 0);
    gtk_text_buffer_begin_irreversible_action(text_);
    gtk_text_buffer_set_text(text_, "", 0);
    gtk_text_buffer_end_irreversible_action(text_);
    show_chips();
}

GtkWidget *build_message(void (*when_changed)(void)) {
    changed = when_changed;
    files = g_ptr_array_new();
    box = gtk_text_view_new();
    text_ = gtk_text_view_get_buffer(GTK_TEXT_VIEW(box));
    gtk_text_view_set_wrap_mode(GTK_TEXT_VIEW(box), GTK_WRAP_WORD_CHAR);
    gtk_text_view_set_accepts_tab(GTK_TEXT_VIEW(box), FALSE);
    gtk_accessible_update_property(GTK_ACCESSIBLE(box), GTK_ACCESSIBLE_PROPERTY_LABEL, "Message", -1);
    ON(text_, "changed", typed, NULL), ON(box, "paste-clipboard", paste, NULL);
    GtkEventController *c = gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(c, GTK_PHASE_CAPTURE);
    ON(c, "key-pressed", key, NULL);
    gtk_widget_add_controller(box, c);
    GtkWidget *s = gtk_scrolled_window_new(), *o = gtk_overlay_new();
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(s), GTK_POLICY_NEVER, GTK_POLICY_EXTERNAL);
    gtk_scrolled_window_set_propagate_natural_height(GTK_SCROLLED_WINDOW(s), TRUE);
    gtk_scrolled_window_set_max_content_height(GTK_SCROLLED_WINDOW(s), MOST_TALL);
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(s), box);
    hint = words("", "soft");
    place(hint, GTK_ALIGN_START, GTK_ALIGN_START);
    gtk_widget_set_can_target(hint, FALSE);
    gtk_overlay_set_child(GTK_OVERLAY(o), s), gtk_overlay_add_overlay(GTK_OVERLAY(o), hint);
    gtk_widget_set_hexpand(o, TRUE), gtk_widget_set_valign(o, GTK_ALIGN_CENTER);
    return o;
}
GtkWidget *build_chips(void) {
    chips = row(6, NULL);
    gtk_widget_set_visible(chips, FALSE);
    return chips;
}
#endif
