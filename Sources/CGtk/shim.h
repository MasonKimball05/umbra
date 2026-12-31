#pragma once
// GTK's casts, signals and variadic calls are macros or C-only, which Swift can't import, so these few functions wrap them.
#include <gtk/gtk.h>
#include <vte/vte.h>

typedef void (*UmbraCall)(gpointer data);
typedef gboolean (*UmbraKey)(gpointer data, guint key, guint state);
typedef void (*UmbraText)(gpointer data, const char *text, guint size);
typedef void (*UmbraPoint)(gpointer data, double x, double y);
typedef void (*UmbraAnswer)(gpointer data, int answer);

/// Calls back with only `data`: what else a signal brings comes after it and is left out.
static inline void umbra_on(gpointer object, const char *signal, UmbraCall call, gpointer data, GClosureNotify gone) {
    g_signal_connect_data(object, signal, G_CALLBACK(call), data, gone, G_CONNECT_SWAPPED);
}

typedef struct { UmbraKey key; UmbraText text; UmbraPoint point; gpointer data; } UmbraHook;
static gboolean umbra_key_pressed(GtkEventControllerKey *c, guint key, guint code, GdkModifierType state, gpointer hook) {
    // The key itself, not the sign that Shift makes of it.
    GdkEvent *event = gtk_event_controller_get_current_event(GTK_EVENT_CONTROLLER(c));
    if ((state & GDK_SHIFT_MASK) && event) {
        guint plain = 0;
        if (gdk_display_translate_key(gdk_event_get_display(event), code, state & ~GDK_SHIFT_MASK, gdk_key_event_get_layout(event), &plain, NULL, NULL, NULL) && plain) key = plain;
    }
    return ((UmbraHook *)hook)->key(((UmbraHook *)hook)->data, key, state & gtk_accelerator_get_default_mod_mask());
}
/// Keys before the focused widget sees them. The call returns whether it took the key.
static inline void umbra_on_key(GtkWidget *widget, UmbraKey call, gpointer data) {
    UmbraHook *hook = g_new0(UmbraHook, 1);
    hook->key = call; hook->data = data;
    GtkEventController *keys = gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(keys, GTK_PHASE_CAPTURE);
    g_signal_connect(keys, "key-pressed", G_CALLBACK(umbra_key_pressed), hook);
    gtk_widget_add_controller(widget, keys);
}
static void umbra_committed(VteTerminal *t, const char *text, guint size, gpointer hook) { ((UmbraHook *)hook)->text(((UmbraHook *)hook)->data, text, size); }
/// What's typed or pasted, and answers VTE gives programs.
static inline void umbra_on_commit(GtkWidget *terminal, UmbraText call, gpointer data) {
    UmbraHook *hook = g_new0(UmbraHook, 1);
    hook->text = call; hook->data = data;
    g_signal_connect(terminal, "commit", G_CALLBACK(umbra_committed), hook);
}
static void umbra_pressed(GtkGestureClick *g, int count, double x, double y, gpointer hook) { ((UmbraHook *)hook)->point(((UmbraHook *)hook)->data, x, y); }
/// `keys` are what must be held, such as Control.
static void umbra_pressed_with(GtkGestureClick *g, int count, double x, double y, gpointer hook) {
    if (!(gtk_event_controller_get_current_event_state(GTK_EVENT_CONTROLLER(g)) & GDK_CONTROL_MASK)) return;
    gtk_gesture_set_state(GTK_GESTURE(g), GTK_EVENT_SEQUENCE_CLAIMED);
    umbra_pressed(g, count, x, y, hook);
}
static inline void umbra_on_press(GtkWidget *widget, guint button, gboolean control, UmbraPoint call, gpointer data) {
    UmbraHook *hook = g_new0(UmbraHook, 1);
    hook->point = call; hook->data = data;
    GtkGesture *g = gtk_gesture_click_new();
    gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(g), button);
    gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(g), GTK_PHASE_CAPTURE);
    g_signal_connect(g, "pressed", control ? G_CALLBACK(umbra_pressed_with) : G_CALLBACK(umbra_pressed), hook);
    gtk_widget_add_controller(widget, GTK_EVENT_CONTROLLER(g));
}

/// Where Umbra's own markers are in the output. VTE says when it has got as far as one, so the cursor is right there.
#define UMBRA_MARK "vte.ext.umbra.mark"
/// Before the first terminal is made.
static inline void umbra_allow_marks(void) { vte_install_termprop(UMBRA_MARK, VTE_PROPERTY_UINT, VTE_PROPERTY_FLAG_EPHEMERAL); }
static void umbra_reached(VteTerminal *t, const char *name, gpointer hook) {
    guint64 number = 0;
    if (vte_terminal_get_termprop_uint(t, name, &number)) ((UmbraHook *)hook)->text(((UmbraHook *)hook)->data, name, (int)number);
}
static inline void umbra_on_mark(GtkWidget *terminal, UmbraText call, gpointer data) {
    UmbraHook *hook = g_new0(UmbraHook, 1);
    hook->text = call; hook->data = data;
    g_signal_connect(terminal, "termprop-changed::" UMBRA_MARK, G_CALLBACK(umbra_reached), hook);
}
typedef void (*UmbraDraw)(gpointer data, cairo_t *cairo);
static void umbra_drawn(GtkDrawingArea *a, cairo_t *cairo, int width, int height, gpointer hook) { ((UmbraDraw)((gpointer *)hook)[0])(((gpointer *)hook)[1], cairo); }
static inline void umbra_on_draw(GtkWidget *area, UmbraDraw call, gpointer data) {
    gpointer *hook = g_new0(gpointer, 2);
    hook[0] = (gpointer)call; hook[1] = data;
    gtk_drawing_area_set_draw_func(GTK_DRAWING_AREA(area), umbra_drawn, hook, NULL);
}
typedef char *(*UmbraTip)(gpointer data, int x, int y);
static gboolean umbra_tipped(GtkWidget *w, int x, int y, gboolean keys, GtkTooltip *tip, gpointer hook) {
    char *words = ((UmbraTip)((gpointer *)hook)[0])(((gpointer *)hook)[1], x, y);
    if (!words) return FALSE;
    gtk_tooltip_set_text(tip, words);
    free(words);
    return TRUE;
}
static inline void umbra_on_tip(GtkWidget *widget, UmbraTip call, gpointer data) {
    gpointer *hook = g_new0(gpointer, 2);
    hook[0] = (gpointer)call; hook[1] = data;
    gtk_widget_set_has_tooltip(widget, TRUE);
    g_signal_connect(widget, "query-tooltip", G_CALLBACK(umbra_tipped), hook);
}

/// Alerts from the desktop. A press on one comes back with the terminal it's about.
static void umbra_noticed(GSimpleAction *a, GVariant *about, gpointer hook) { ((UmbraHook *)hook)->text(((UmbraHook *)hook)->data, g_variant_get_string(about, NULL), 0); }
static inline void umbra_on_notice(GtkApplication *app, UmbraText call, gpointer data) {
    UmbraHook *hook = g_new0(UmbraHook, 1);
    hook->text = call; hook->data = data;
    GSimpleAction *a = g_simple_action_new("terminal", G_VARIANT_TYPE_STRING);
    g_signal_connect(a, "activate", G_CALLBACK(umbra_noticed), hook);
    g_action_map_add_action(G_ACTION_MAP(app), G_ACTION(a));
    g_object_unref(a);
}
static inline void umbra_notify(GtkApplication *app, const char *about, const char *title, const char *words) {
    GNotification *n = g_notification_new(title);
    g_notification_set_body(n, words);
    g_notification_set_default_action_and_target(n, "app.terminal", "s", about);
    g_application_send_notification(G_APPLICATION(app), about, n);
    g_object_unref(n);
}
/// One of its windows, dialogs included, is the one in use.
static inline gboolean umbra_in_front(void) {
    GListModel *all = gtk_window_get_toplevels();
    gboolean is = FALSE;
    for (guint i = 0; i < g_list_model_get_n_items(all) && !is; i++) {
        GtkWindow *one = g_list_model_get_item(all, i);
        is = gtk_window_is_active(one);
        g_object_unref(one);
    }
    return is;
}
static inline void umbra_forget(GtkApplication *app, const char *about) { g_application_withdraw_notification(G_APPLICATION(app), about); }

/// What a screen reader calls it.
static inline void umbra_call(GtkWidget *widget, const char *name) {
    // A button's own words would win otherwise.
    gtk_accessible_reset_relation(GTK_ACCESSIBLE(widget), GTK_ACCESSIBLE_RELATION_LABELLED_BY);
    gtk_accessible_update_property(GTK_ACCESSIBLE(widget), GTK_ACCESSIBLE_PROPERTY_LABEL, name, -1); }

static inline GtkApplication *umbra_app(const char *id, gboolean alone) { return gtk_application_new(id, (alone ? G_APPLICATION_NON_UNIQUE : G_APPLICATION_DEFAULT_FLAGS) | G_APPLICATION_HANDLES_OPEN); }
/// Links from other apps, one at a time, also when this copy of Umbra only passes them on to the one that's open.
static void umbra_opened(GApplication *a, GFile **files, int count, const char *hint, gpointer hook) {
    for (int i = 0; i < count; i++) { char *link = g_file_get_uri(files[i]); ((UmbraHook *)hook)->text(((UmbraHook *)hook)->data, link, 0); g_free(link); }
}
static inline void umbra_on_open(GtkApplication *a, UmbraText run) {
    UmbraHook *hook = g_new0(UmbraHook, 1);
    hook->text = run;
    g_signal_connect(a, "open", G_CALLBACK(umbra_opened), hook);
}
/// Whether an app here takes links that start like this.
static inline gboolean umbra_takes(const char *scheme) {
    GAppInfo *app = g_app_info_get_default_for_uri_scheme(scheme);
    if (app) g_object_unref(app);
    return app != NULL;
}
static inline int umbra_run(GtkApplication *a, int count, char **words) { return g_application_run(G_APPLICATION(a), count, words); }
static inline void umbra_quit(GtkApplication *a) { g_application_quit(G_APPLICATION(a)); }

static void umbra_answered(GObject *dialog, GAsyncResult *result, gpointer hook) {
    void **both = hook;
    ((UmbraAnswer)both[0])(both[1], gtk_alert_dialog_choose_finish(GTK_ALERT_DIALOG(dialog), result, NULL));
    g_free(both);
}
/// Asks a question. The last button is Cancel, and Escape.
static inline void umbra_ask(GtkWindow *parent, const char *title, const char *words, const char *const *buttons, UmbraAnswer call, gpointer data) {
    GtkAlertDialog *d = g_object_new(GTK_TYPE_ALERT_DIALOG, "message", title, "detail", words, "buttons", buttons, "modal", TRUE, NULL);
    int count = 0;
    while (buttons[count]) count++;
    gtk_alert_dialog_set_cancel_button(d, count - 1);
    // Return alone never agrees to a yes-or-cancel question.
    gtk_alert_dialog_set_default_button(d, count == 2 ? 1 : 0);
    void **both = g_new(void *, 2);
    both[0] = call; both[1] = data;
    gtk_alert_dialog_choose(d, parent, NULL, umbra_answered, both);
    g_object_unref(d);
}

/// Newer GTK knows the desktop's light or dark setting; older has only a hint.
static inline gboolean umbra_is_dark(void) {
    GtkSettings *s = gtk_settings_get_default();
    if (!s) return TRUE;
    if (g_object_class_find_property(G_OBJECT_GET_CLASS(s), "gtk-interface-color-scheme")) {
        int scheme = 0;
        g_object_get(s, "gtk-interface-color-scheme", &scheme, NULL);
        if (scheme == 2 || scheme == 3) return scheme == 2;
    }
    gboolean dark = FALSE;
    g_object_get(s, "gtk-application-prefer-dark-theme", &dark, NULL);
    return dark;
}
static inline void umbra_on_dark(UmbraCall call, gpointer data) {
    GtkSettings *s = gtk_settings_get_default();
    if (g_object_class_find_property(G_OBJECT_GET_CLASS(s), "gtk-interface-color-scheme")) umbra_on(s, "notify::gtk-interface-color-scheme", call, data, NULL);
    umbra_on(s, "notify::gtk-application-prefer-dark-theme", call, data, NULL);
}

/// Web addresses in the text can be opened too, not only ones a program marked as links.
static inline void umbra_find_links(VteTerminal *t, gboolean files) {
    // Multiline, as VTE needs, and UTF-8 it has already checked.
    VteRegex *r = vte_regex_new_for_match("https?://[^\\s\"'<>`]+[^\\s\"'<>`.,;:!?)\\]}]", -1, 0x00000400u | 0x00080000u | 0x40000000u, NULL);
    if (r) { vte_terminal_match_set_cursor_name(t, vte_terminal_match_add_regex(t, r, 0), "pointer"); vte_regex_unref(r); }
    // Files, as FileLink reads them. A click opens those that are there.
    #define UMBRA_FILE "(?<![\\w/:.@+-])(?:\\.{0,2}/|~/)?"
    const char *kinds[] = {
        "File \"[^\"]+\", line \\d+",
        UMBRA_FILE "(?:[\\w.@+-]+/)*[\\w@+-][\\w.@+-]*\\.[A-Za-z]\\w{0,7}(?::\\d+(?::\\d+)?|\\(\\d+,\\d+\\))",
        UMBRA_FILE "(?:[\\w.@+-]+/)+[\\w@+-][\\w.@+-]*\\.[A-Za-z]\\w{0,7}(?![\\w/])" };
    for (int i = 0; files && i < 3; i++) {
        r = vte_regex_new_for_match(kinds[i], -1, 0x00000400u | 0x00080000u | 0x40000000u, NULL);
        if (r) { vte_terminal_match_set_cursor_name(t, vte_terminal_match_add_regex(t, r, 0), "pointer"); vte_regex_unref(r); }
    }
    vte_terminal_set_allow_hyperlink(t, TRUE);
}
static inline gboolean umbra_search(VteTerminal *t, const char *text) {
    char *plain = g_regex_escape_string(text, -1);
    VteRegex *r = *text ? vte_regex_new_for_search(plain, -1, 0x00000400u | 0x00080000u | 0x40000000u | 0x00000008u, NULL) : NULL;
    g_free(plain);
    vte_terminal_search_set_regex(t, r, 0);
    vte_terminal_search_set_wrap_around(t, TRUE);
    if (r) vte_regex_unref(r);
    return r != NULL;
}
static inline void umbra_open(GtkWindow *parent, const char *address) {
    GtkUriLauncher *l = gtk_uri_launcher_new(address);
    gtk_uri_launcher_launch(l, parent, NULL, NULL, NULL);
    g_object_unref(l);
}
static inline void umbra_open_folder(GtkWindow *parent, const char *path) {
    GFile *f = g_file_new_for_path(path);
    GtkFileLauncher *l = gtk_file_launcher_new(f);
    gtk_file_launcher_launch(l, parent, NULL, NULL, NULL);
    g_object_unref(l); g_object_unref(f);
}
static void umbra_picked(GObject *dialog, GAsyncResult *result, gpointer data) {
    UmbraHook *hook = data;
    gboolean saves = GPOINTER_TO_INT(g_object_get_data(dialog, "saves"));
    GFile *f = saves ? gtk_file_dialog_save_finish(GTK_FILE_DIALOG(dialog), result, NULL) : gtk_file_dialog_open_finish(GTK_FILE_DIALOG(dialog), result, NULL);
    char *path = f ? g_file_get_path(f) : NULL;
    hook->text(hook->data, path ? path : "", 0);
    g_free(path); if (f) g_object_unref(f); g_free(hook);
}
/// Asks for a file: to save as `name`, or one to open when that's NULL. Answers "" for none.
static inline void umbra_pick(GtkWindow *parent, const char *title, const char *name, const char *folder, UmbraText call, gpointer data) {
    GtkFileDialog *d = gtk_file_dialog_new();
    GFile *f = g_file_new_for_path(folder);
    UmbraHook *hook = g_new0(UmbraHook, 1);
    hook->text = call; hook->data = data;
    gtk_file_dialog_set_title(d, title);
    gtk_file_dialog_set_initial_folder(d, f);
    g_object_set_data(G_OBJECT(d), "saves", GINT_TO_POINTER(name != NULL));
    if (name) { gtk_file_dialog_set_initial_name(d, name); gtk_file_dialog_save(d, parent, NULL, umbra_picked, hook); }
    else gtk_file_dialog_open(d, parent, NULL, umbra_picked, hook);
    g_object_unref(f); g_object_unref(d);
}
/// A hyphen added where a command wraps would look like part of it.
static inline void umbra_no_hyphens(GtkLabel *label) {
    PangoAttrList *list = pango_attr_list_new();
    pango_attr_list_insert(list, pango_attr_insert_hyphens_new(FALSE));
    gtk_label_set_attributes(label, list);
    pango_attr_list_unref(list);
}
