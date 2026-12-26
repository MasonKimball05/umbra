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

/// What a screen reader calls it.
static inline void umbra_call(GtkWidget *widget, const char *name) {
    // A button's own words would win otherwise.
    gtk_accessible_reset_relation(GTK_ACCESSIBLE(widget), GTK_ACCESSIBLE_RELATION_LABELLED_BY);
    gtk_accessible_update_property(GTK_ACCESSIBLE(widget), GTK_ACCESSIBLE_PROPERTY_LABEL, name, -1); }

static inline GtkApplication *umbra_app(const char *id, gboolean alone) { return gtk_application_new(id, alone ? G_APPLICATION_NON_UNIQUE : G_APPLICATION_DEFAULT_FLAGS); }
static inline int umbra_run(GtkApplication *a) { return g_application_run(G_APPLICATION(a), 0, NULL); }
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
static inline void umbra_find_links(VteTerminal *t) {
    // Multiline, as VTE needs, and UTF-8 it has already checked.
    VteRegex *r = vte_regex_new_for_match("https?://[^\\s\"'<>`]+[^\\s\"'<>`.,;:!?)\\]}]", -1, 0x00000400u | 0x00080000u | 0x40000000u, NULL);
    if (r) { vte_terminal_match_set_cursor_name(t, vte_terminal_match_add_regex(t, r, 0), "pointer"); vte_regex_unref(r); }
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
/// A hyphen added where a command wraps would look like part of it.
static inline void umbra_no_hyphens(GtkLabel *label) {
    PangoAttrList *list = pango_attr_list_new();
    pango_attr_list_insert(list, pango_attr_insert_hyphens_new(FALSE));
    gtk_label_set_attributes(label, list);
    pango_attr_list_unref(list);
}
