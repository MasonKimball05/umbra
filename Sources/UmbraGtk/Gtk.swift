import CGtk
import Foundation
import UmbraCore

// GTK in a few words, so the rest of the app reads as what's on screen.

typealias Widget = UnsafeMutablePointer<GtkWidget>

/// GTK's casts: the C side takes many names for the same pointer.
func the<T>(_ widget: Widget) -> UnsafeMutablePointer<T> { UnsafeMutableRawPointer(widget).assumingMemoryBound(to: T.self) }
func the(_ widget: Widget) -> OpaquePointer { OpaquePointer(widget) }

final class Closure {
    let run: @MainActor () -> Void
    init(_ run: @escaping @MainActor () -> Void) { self.run = run }
}

@MainActor func on(_ object: gpointer, _ signal: String, _ run: @escaping @MainActor () -> Void) {
    umbra_on(object, signal, { data in MainActor.assumeIsolated { Unmanaged<Closure>.fromOpaque(data!).takeUnretainedValue().run() } }, Unmanaged.passRetained(Closure(run)).toOpaque(), { data, _ in Unmanaged<Closure>.fromOpaque(data!).release() })
}

final class PointClosure {
    let run: @MainActor (Double, Double) -> Void
    init(_ run: @escaping @MainActor (Double, Double) -> Void) { self.run = run }
}

@MainActor func onPress(_ widget: Widget, button: Int = 1, control: Bool = false, _ run: @escaping @MainActor (Double, Double) -> Void) {
    umbra_on_press(widget, guint(button), control ? 1 : 0, { data, x, y in MainActor.assumeIsolated { Unmanaged<PointClosure>.fromOpaque(data!).takeUnretainedValue().run(x, y) } }, Unmanaged.passRetained(PointClosure(run)).toOpaque())
}

@MainActor func styled(_ widget: Widget, _ classes: String...) -> Widget { for name in classes { gtk_widget_add_css_class(widget, name) }; return widget }

@MainActor func row(_ spacing: Int = 0, _ children: Widget?...) -> Widget { box(GTK_ORIENTATION_HORIZONTAL, spacing, children) }
@MainActor func column(_ spacing: Int = 0, _ children: Widget?...) -> Widget { box(GTK_ORIENTATION_VERTICAL, spacing, children) }
@MainActor private func box(_ way: GtkOrientation, _ spacing: Int, _ children: [Widget?]) -> Widget {
    let box = gtk_box_new(way, gint(spacing))!
    for child in children { if let child { gtk_box_append(the(box), child) } }
    return box
}
@MainActor func add(_ child: Widget, to box: Widget) { gtk_box_append(the(box), child) }
@MainActor func empty(_ box: Widget) { while let child = gtk_widget_get_first_child(box) { gtk_box_remove(the(box), child) } }

@MainActor func label(_ text: String, _ classes: String..., wraps: Bool = false, selectable: Bool = false, markup: Bool = false) -> Widget {
    let label = gtk_label_new(nil)!
    if markup { gtk_label_set_markup(the(label), text) } else { gtk_label_set_text(the(label), text) }
    gtk_label_set_xalign(the(label), 0)
    if wraps { gtk_label_set_wrap(the(label), 1); gtk_label_set_wrap_mode(the(label), PANGO_WRAP_WORD_CHAR); umbra_no_hyphens(the(label)) } else { gtk_label_set_ellipsize(the(label), PANGO_ELLIPSIZE_END) }
    if selectable { gtk_label_set_selectable(the(label), 1); gtk_widget_set_focusable(label, 0) }
    for name in classes { gtk_widget_add_css_class(label, name) }
    return label
}

@MainActor func button(_ text: String, _ classes: String..., run: @escaping @MainActor () -> Void) -> Widget {
    let button = gtk_button_new_with_label(text)!
    for name in classes { gtk_widget_add_css_class(button, name) }
    on(button, "clicked", run)
    return button
}
@MainActor func icon(_ name: String, _ help: String, run: @escaping @MainActor () -> Void) -> Widget {
    let button = gtk_button_new_from_icon_name(name)!
    gtk_widget_add_css_class(button, "flat")
    gtk_widget_set_tooltip_text(button, help)
    gtk_widget_set_focus_on_click(button, 0)
    on(button, "clicked", run)
    return button
}
/// A button round any content.
@MainActor func pressable(_ child: Widget, _ classes: String..., run: @escaping @MainActor () -> Void) -> Widget {
    let button = gtk_button_new()!
    gtk_button_set_child(the(button), child)
    for name in classes { gtk_widget_add_css_class(button, name) }
    on(button, "clicked", run)
    return button
}

@MainActor func grows(_ widget: Widget, across: Bool = true, down: Bool = false) -> Widget { gtk_widget_set_hexpand(widget, across ? 1 : 0); gtk_widget_set_vexpand(widget, down ? 1 : 0); return widget }
@MainActor func scrolls(_ child: Widget, across: Bool = false) -> Widget {
    let scroller = gtk_scrolled_window_new()!
    gtk_scrolled_window_set_policy(the(scroller), across ? GTK_POLICY_EXTERNAL : GTK_POLICY_NEVER, across ? GTK_POLICY_NEVER : GTK_POLICY_AUTOMATIC)
    gtk_scrolled_window_set_child(the(scroller), child)
    return scroller
}
@MainActor func pads(_ widget: Widget, _ all: Int) -> Widget { pads(widget, all, all) }
@MainActor func pads(_ widget: Widget, _ across: Int, _ down: Int) -> Widget {
    gtk_widget_set_margin_start(widget, gint(across)); gtk_widget_set_margin_end(widget, gint(across))
    gtk_widget_set_margin_top(widget, gint(down)); gtk_widget_set_margin_bottom(widget, gint(down))
    return widget
}

@MainActor func text(of entry: Widget) -> String { gtk_editable_get_text(OpaquePointer(entry)).map { String(cString: $0) } ?? "" }
@MainActor func set(_ entry: Widget, _ text: String) { gtk_editable_set_text(OpaquePointer(entry), text) }

/// A button that says what it does. `words` is its label, which can go when there's no room.
@MainActor func worded(_ picture: Widget, _ title: String, _ help: String, run: @escaping @MainActor (Widget) -> Void) -> (button: Widget, words: Widget) {
    let words = label(title), button = gtk_button_new()!
    gtk_button_set_child(the(button), row(7, picture, words))
    _ = styled(button, "flat", "worded")
    gtk_widget_set_tooltip_text(button, help)
    gtk_widget_set_focus_on_click(button, 0)
    umbra_call(button, title)
    let held = UInt(bitPattern: button)
    on(button, "clicked") { run(Widget(bitPattern: held)!) }
    return (button, words)
}

enum MenuItem {
    /// One of several, marked if it's the one now.
    case choice(String, Bool, @MainActor () -> Void)
    case item(String, @MainActor () -> Void)
    case heading(String)
    case line
}

@MainActor private func menuContents(_ items: [MenuItem], _ popover: Widget) -> Widget {
    let list = column(0)
    for item in items {
        switch item {
        case .item(let title, let run):
            add(pressable(label(title), "flat", "menu-item") { gtk_popover_popdown(the(popover)); run() }, to: list)
        case .choice(let title, let isOn, let run):
            let mark = gtk_image_new_from_icon_name("object-select-symbolic")!
            gtk_widget_set_opacity(mark, isOn ? 1 : 0)
            add(pressable(row(8, mark, label(title)), "flat", "menu-item") { gtk_popover_popdown(the(popover)); run() }, to: list)
        case .heading(let title): add(pads(label(title, "heading"), 8, 4), to: list)
        case .line: add(pads(gtk_separator_new(GTK_ORIENTATION_HORIZONTAL)!, 0, 4), to: list)
        }
    }
    guard items.count > 14 else { return list }
    let scroller = scrolls(list)
    gtk_widget_set_size_request(scroller, 190, -1)
    gtk_scrolled_window_set_max_content_height(the(scroller), 420)
    gtk_scrolled_window_set_propagate_natural_height(the(scroller), 1)
    return scroller
}

/// Opens a menu at a widget, or at a point in it.
@MainActor func openMenu(_ widget: Widget, _ items: [MenuItem], at point: (Double, Double)? = nil) {
    let popover = gtk_popover_new()!
    gtk_widget_set_parent(popover, widget)
    gtk_popover_set_child(the(popover), menuContents(items, popover))
    gtk_popover_set_has_arrow(the(popover), 0)
    if let (x, y) = point {
        gtk_widget_set_halign(popover, GTK_ALIGN_START)
        var spot = GdkRectangle(x: gint(x), y: gint(y), width: 1, height: 1)
        gtk_popover_set_pointing_to(the(popover), &spot)
    }
    // Held until it's closed: what was chosen may have redrawn the widget away.
    g_object_ref(popover); g_object_ref(widget)
    let held = UInt(bitPattern: popover), below = UInt(bitPattern: widget), hasHint = gtk_widget_get_has_tooltip(widget)
    // Its hint would cover the menu.
    gtk_widget_set_has_tooltip(widget, 0)
    on(popover, "closed") { Main.after(0.3) { let popover = Widget(bitPattern: held)!, widget = Widget(bitPattern: below)!; gtk_widget_set_has_tooltip(widget, hasHint); defer { g_object_unref(widget) }; if gtk_widget_get_parent(popover) != nil { gtk_widget_unparent(popover) }; g_object_unref(popover) } }
    gtk_popover_popup(the(popover))
}

/// A menu where the pointer is.
@MainActor func onMenu(_ widget: Widget, _ items: @escaping @MainActor () -> [MenuItem]) {
    onPress(widget, button: 3) { x, y in
        openMenu(widget, items(), at: (x, y))
    }
}

/// A button that opens a menu.
@MainActor func menuButton(_ title: String?, icon: String? = nil, _ items: [MenuItem]) -> Widget {
    let button = gtk_menu_button_new()!
    if let title { gtk_menu_button_set_label(the(button), title) }
    if let icon { gtk_menu_button_set_icon_name(the(button), icon) }
    gtk_widget_add_css_class(button, "flat")
    let popover = gtk_popover_new()!
    gtk_popover_set_child(the(popover), menuContents(items, popover))
    gtk_menu_button_set_popover(the(button), popover)
    return button
}

@MainActor func ask(_ parent: Widget, _ title: String, _ words: String, _ buttons: [String], _ then: @escaping @MainActor (Int) -> Void) {
    final class Answer { let run: @MainActor (Int) -> Void; init(_ run: @escaping @MainActor (Int) -> Void) { self.run = run } }
    var names: [UnsafePointer<CChar>?] = buttons.map { UnsafePointer(strdup($0)) } + [nil]
    umbra_ask(the(parent), title, words, &names, { data, answer in
        MainActor.assumeIsolated { Unmanaged<Answer>.fromOpaque(data!).takeRetainedValue().run(Int(answer)) }
    }, Unmanaged.passRetained(Answer(then)).toOpaque())
    for name in names { free(UnsafeMutablePointer(mutating: name)) }
}

@MainActor func copyText(_ text: String, from widget: Widget) { gdk_clipboard_set_text(gtk_widget_get_clipboard(widget), text) }

func escaped(_ text: String) -> String { text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }

extension RGB {
    var css: String { "rgb(\(red),\(green),\(blue))" }
    func css(_ alpha: Double) -> String { "rgba(\(red),\(green),\(blue),\(alpha))" }
    var native: GdkRGBA { GdkRGBA(red: Float(red) / 255, green: Float(green) / 255, blue: Float(blue) / 255, alpha: 1) }
}

extension Keys {
    /// `key` is as it would be without Shift.
    init?(_ key: guint, _ state: guint) {
        let key = Int32(gdk_keyval_to_lower(key))
        var held = Held()
        for (mask, one) in [(GDK_CONTROL_MASK, Held.control), (GDK_ALT_MASK, .alt), (GDK_SHIFT_MASK, .shift), (GDK_SUPER_MASK, .command)] where state & mask.rawValue != 0 { held.insert(one) }
        let name: String
        switch key {
        case GDK_KEY_Up: name = "up"
        case GDK_KEY_Down: name = "down"
        case GDK_KEY_Left: name = "left"
        case GDK_KEY_Right: name = "right"
        case GDK_KEY_Page_Up: name = "pageup"
        case GDK_KEY_Page_Down: name = "pagedown"
        case GDK_KEY_Home: name = "home"
        case GDK_KEY_End: name = "end"
        case GDK_KEY_F1...GDK_KEY_F12: name = "f\(key - GDK_KEY_F1 + 1)"
        default:
            guard let letter = UnicodeScalar(gdk_keyval_to_unicode(guint(key))), letter.value != 0 else { return nil }
            name = String(letter)
        }
        self.init(held, name)
    }
}
