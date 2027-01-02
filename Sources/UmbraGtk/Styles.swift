import UmbraCore

/// The whole window in the theme's colors, whatever the desktop's own are.
func styles(_ t: Theme, _ settings: Preferences) -> String {
    let chosen = t.raised.mixed(t.text, 0.05), edge = t.accent.mixed(t.background, 0.35), panel = t.layout.panelRadius, control = t.layout.controlRadius
    // On a tinted window, what's under the pointer lets the tint through.
    let hover = t.layout == .umbra ? t.raised.css : t.text.css(t.isDark ? 0.09 : 0.07)
    let i = t.island, shown = t.layout == .hop ? i : t
    func fall(_ stops: [RGB]) -> String { stops.count == 1 ? stops[0].css : "linear-gradient(135deg, \(stops.map(\.css).joined(separator: ", ")))" }
    return """
    window, .chrome { background: \(t.chrome.css); color: \(t.text.css); }
    headerbar { background: \(t.chrome.css); color: \(t.text.css); border: none; box-shadow: none; min-height: 40px; }
    headerbar .title { font-size: 13px; }
    label, button, entry, checkbutton { font-size: 13px; }
    .muted { color: \(t.muted.css); }
    .detail { font-size: 11.5px; }
    .heading { font-size: 11.5px; font-weight: 500; color: \(t.muted.css); }
    .title { font-size: 13.5px; font-weight: 600; }
    .heading-big { font-size: 19px; font-weight: 600; }
    .accent { color: \(t.accent.css); }
    .ai { color: \(t.ai.css); }
    .warning { color: \(t.warning.css); }
    .bad { color: \(t.ansi[1].css); }
    .good { color: \(t.ansi[2].css); }
    textview.editor { font-family: \(settings.fontName.isEmpty ? "monospace" : "\"\(settings.fontName.filter { $0 != "\"" && $0 != "\\" })\""); font-size: \(Int(settings.fontSize))pt; }
    .code { font-family: monospace; font-size: 12px; }
    .struck { text-decoration: line-through; }
    .side .muted, .side .heading, .top .muted { color: \(t.faint.css); }
    separator { background: \(t.border.css); min-width: 1px; min-height: 1px; }
    paned > separator { background: transparent; background-image: none; border: none; min-width: \(Look.gap)px; min-height: \(Look.gap)px; }
    paned > separator:hover { background-image: linear-gradient(\(t.accent.css), \(t.accent.css)); background-size: 2px 40px; background-position: center; background-repeat: no-repeat; }
    paned.vertical > separator:hover { background-size: 40px 2px; }

    button { background: \(t.raised.css); background-image: none; color: \(t.text.css); border: 1px solid \(t.border.css); box-shadow: none; text-shadow: none; border-radius: \(control)px; font-weight: 500; }
    button:hover { background: \(t.raised.mixed(t.text, 0.09).css); }
    button:disabled { opacity: 0.45; }
    button:focus-visible, entry:focus-within { outline: 2px solid \(t.accent.css(0.6)); outline-offset: -1px; }
    button.flat { background: transparent; border-color: transparent; font-weight: 400; }
    button.flat:hover, button.flat:checked { background: \(t.raised.css); }
    menubutton.flat > button { background: transparent; border-color: transparent; font-weight: 600; padding: 0 8px; min-height: 26px; }
    menubutton.flat > button:hover { background: \(t.raised.css); }
    button.main { background: \(t.accent.css); color: \(t.onAccent.css); border-color: transparent; }
    button.main:hover { background: \(t.accent.mixed(t.onAccent, 0.09).css); }
    button.compact { min-height: 22px; padding: 0 11px; }
    button.compact label { font-size: 12px; }
    button.compact.flat { padding: 0 6px; }
    button.image-button { min-width: 26px; min-height: 24px; padding: 0; color: \(t.muted.css); }
    button.image-button:hover { color: \(t.text.css); }
    button.small { min-height: 18px; min-width: 18px; }
    button.small image { -gtk-icon-size: 12px; }
    windowcontrols button { background: transparent; border-color: transparent; color: \(t.muted.css); }
    window:backdrop .top { opacity: 0.8; }

    .tab { border-radius: 8px; padding-right: 5px; color: \(t.muted.css); }
    .tab:hover { background: \(t.raised.css); }
    .tab.chosen { background: \(chosen.css); color: \(t.text.css); }
    .tab button { color: inherit; }
    .tab .tab-name { padding: 0 4px 0 10px; min-height: 26px; }
    .tab .tab-name:hover { background: transparent; }

    .search { background: \(t.background.css); color: \(t.muted.css); border-radius: 8px; min-height: 28px; padding: 0 9px; font-weight: 400; }
    .side-item { border-radius: 8px; padding-right: 6px; }
    .side-item:hover { background: \(t.raised.css); }
    button.door { min-height: 19px; padding: 0 8px; border-color: transparent; background: \(t.text.css(0.11)); } button.door:hover { background: \(t.text.css(0.2)); } button.door label { font-size: 11.5px; }
    button.door.bare { background: transparent; font-weight: 400; color: \(t.faint.css); padding: 0 6px; } button.door.bare:hover { background: \(hover); }
    button.worded { padding: 0 8px; min-height: 26px; color: \(t.text.mixed(t.faint, 0.4).css); } button.worded:hover { color: \(t.text.css); }
    button.worded.foot { min-height: 28px; padding: 0 11px; color: \(t.text.css); } button.worded.foot image { color: \(t.faint.css); }
    button.worded.update, .side button.flat.worded.update:hover, .top button.flat.worded.update:hover { background: \(t.accent.css); color: \(t.onAccent.css); font-weight: 600; } button.worded.update image { color: \(t.onAccent.css); }
    button.worded.next, .side button.flat.worded.next, .top button.flat.worded.next { background: \(t.warning.css(0.16)); box-shadow: inset 0 0 0 1px \(t.warning.css(0.5)); color: \(t.text.css); font-weight: 600; } button.worded.next image { color: \(t.warning.css); }
    button.worded.options { padding: 0; min-width: 18px; min-height: 18px; color: inherit; }
    menubutton.flat.picker > button { background: \(t.raised.css); }
    button.choice { padding: 0 10px; min-height: 42px; }
    .side-item .side-open { padding: 0 10px; min-height: 38px; }
    .side-item .side-open:hover { background: transparent; }

    .frame { background: \(fall(t.backdrop)); }
    .side button.flat:hover, .top button.flat:hover { background: \(hover); }
    .side button.image-button { color: \(t.faint.css); }
    .side button.image-button:hover { color: \(t.text.css); }
    .side .side-item:hover { background: \(hover); }
    .side .tab-name:hover, .side .side-open:hover { background: transparent; }
    .rule { min-height: 1px; background: \(t.text.css(0.14)); }
    .address { background: \(t.text.css(0.08)); border-color: transparent; border-radius: 10px; min-height: 34px; padding: 0 11px; font-weight: 400; }
    .address:hover { background: \(t.text.css(0.13)); }
    .device { background: \(t.text.css(0.06)); border-color: transparent; border-radius: 13px; padding: 0 4px; }
    .device:hover { background: \(t.text.css(0.14)); }
    .device.wide { min-height: 54px; } .device.narrow { min-height: 38px; min-width: 36px; }
    .device .accent, .device .muted { margin-top: 1px; }
    .tiny { font-size: 10.5px; }
    .strong { font-weight: 600; } .step { font-weight: 600; } .update-bar { padding: 7px 12px; }
    .settings-side { background: \(t.chrome.css); border-right: 1px solid \(t.border.css); } button.page-row { color: \(t.text.css); } button.page-row.chosen { background: \(t.accent.css(0.18)); font-weight: 600; }
    .side-row { padding: 0 11px; min-height: 34px; color: \(t.faint.css); }
    .tab.tall { border-radius: 9px; } .tab.tall .tab-name { min-height: 34px; padding-left: 12px; }
    .side .tab { color: \(t.text.css); }
    .side .tab.chosen { background: rgba(255,255,255,\(t.isDark ? 0.15 : 0.85)); }
    .side .tab:hover:not(.chosen) { background: \(hover); }
    .tab .rail-tab { min-width: 34px; min-height: 34px; padding: 0 4px; } .tab.narrow { padding: 0; }
    .tight windowcontrols { border-spacing: 0; }
    .tight windowcontrols button { min-width: 20px; min-height: 22px; padding: 0 1px; margin: 0; }
    .tight windowcontrols button image { padding: 2px; min-width: 0; }
    .mark-13 { font-size: 12px; } .mark-14, .mark-15 { font-size: 14px; } .mark-16 { font-size: 16px; }

    .panel { background: \(t.background.css); border: 1px solid \(t.border.css); border-radius: \(panel)px; }
    .panel.focused { border-color: \(edge.css); }
    .panel.shadow { opacity: \(1 - Look.shade); }
    .panel.runs { border-color: \(t.ai.css); }
    .terminal { background: \(t.background.css); padding: 6px 10px 6px 18px; }
    .pane-header { padding: 0 6px 0 12px; min-height: \(Look.paneHeader)px; }
    .pane-header label { font-size: 11.5px; }
    .pane-header button label { font-weight: 600; }
    .pane-header.shared { background: \(t.background.mixed(t.ai, 0.1).css); }
    .pane-header.runs { background: \(t.background.mixed(t.ai, 0.2).css); }

    .modes { background: \(t.chrome.css); border-radius: 8px; padding: 2px; }
    .modes button { background: transparent; border-color: transparent; color: \(t.muted.css); min-height: 22px; padding: 0; font-weight: 400; }
    .modes button.on { background: \(t.raised.css); color: \(t.text.css); font-weight: 600; }
    .modes button.on.run { background: \(t.ai.css); color: \(t.onAI.css); }
    .command { background: \(t.chrome.css); border-radius: \(control)px; padding: 8px 10px; }
    .step { padding: 0; min-height: 0; border: none; }
    .step:hover { background: transparent; }
    .mark { min-width: 12px; min-height: 12px; border-radius: 8px; border: 2px solid \(t.border.mixed(t.muted, 0.5).css); }
    .mark.now { min-width: 8px; min-height: 8px; border: 4px solid \(t.ai.css); }
    .mark.done { border-color: \(t.ai.css); background: \(t.ai.css); color: \(t.onAI.css); }
    .mark.failed { border-color: \(t.ansi[1].css); background: \(t.ansi[1].css); color: \(t.background.css); }
    .mark.ran { min-width: 10px; min-height: 10px; border: none; margin: 3px; background: \(t.ai.css); }
    .mark.gave-code { min-width: 10px; min-height: 10px; border: none; margin: 3px; background: \(t.ansi[1].css); }
    .wants { font-size: 10.5px; font-weight: 600; padding: 1px 6px; border-radius: 9px; }
    .wants-dot { min-width: 7px; min-height: 7px; border-radius: 4px; }
    .wants-finished { color: \(t.ansi[2].css); background: \(t.background.mixed(t.ansi[2], 0.2).css); }
    .wants-failed { color: \(t.ansi[1].css); background: \(t.background.mixed(t.ansi[1], 0.2).css); }
    .wants-waiting { color: \(t.warning.css); background: \(t.background.mixed(t.warning, 0.2).css); }
    .wants-dot.wants-finished { background: \(t.ansi[2].css); }
    .wants-dot.wants-failed { background: \(t.ansi[1].css); }
    .wants-dot.wants-waiting { background: \(t.warning.css); }
    .mark.skipped { min-width: 6px; min-height: 6px; margin: 3px; border-color: \(t.border.css); }
    .mark image { -gtk-icon-size: 10px; }
    .path { min-width: 2px; border-radius: 1px; background: \(t.border.css); }
    .path.lit { background: \(t.ai.css); }

    .floating { background: \(t.background.css); border: 1px solid \(t.border.css); border-radius: \(panel)px; box-shadow: 0 10px 28px rgba(0,0,0,\(t.isDark ? 0.45 : 0.18)); }
    .finder { padding: 4px; }
    .dim { background: \(t.layout == .umbra ? t.chrome.css(0.6) : t.layout == .eclipse ? t.chrome.css(0.35) : "rgba(0,0,0,\(t.isDark ? 0.45 : 0.3))"); }
    entry, .field, spinbutton, textview, textview text { background: \(t.background.css); color: \(t.text.css); caret-color: \(t.accent.css); }
    entry, .field, spinbutton { border: 1px solid \(t.border.css); border-radius: \(control)px; box-shadow: none; min-height: 28px; }
    .panel entry { background: \(t.chrome.css); border-color: transparent; min-height: 24px; font-size: 12px; }
    entry > text > placeholder { color: \(t.muted.css); }
    entry selection, label selection, textview text selection { background: \(t.selection.css); color: \(t.text.css); }
    .palette-entry { background: transparent; border: none; outline: none; padding: 0 16px; min-height: 48px; }
    .palette-entry, .palette-entry text { font-size: 16px; }
    .island { background: #000; color: \(i.text.css); border-radius: 0 0 18px 18px; }
    .island.open { background: linear-gradient(to bottom, #000 25%, \(RGB(0).mixed(t.accent, 0.26).css)); border-radius: 0 0 28px 28px; box-shadow: 0 10px 30px rgba(0,0,0,0.45); }
    .island-top { padding: 0 8px 0 10px; min-height: 38px; }
    .island .muted, .island .heading { color: \(i.muted.css); } .island .accent { color: \(i.accent.css); } .island .ai { color: \(i.ai.css); }
    .island button.flat { color: \(i.text.css); }
    .island button.flat:hover { background: rgba(255,255,255,0.09); }
    .island popover button.flat, .island popover .muted { color: \(t.text.css); } .island popover button.flat:hover { background: \(t.text.css(0.08)); }
    .island button.door { color: \(i.text.css); background: rgba(255,255,255,0.14); } .island button.door:hover { background: rgba(255,255,255,0.24); }
    .island button.door.bare { background: transparent; } .island button.door.bare:hover { background: rgba(255,255,255,0.09); }
    .island button.image-button { color: \(i.muted.css); }
    .island .chip { border-radius: 13px; padding-right: 0; } .island .chip.named { background: rgba(255,255,255,0.05); padding-right: 5px; } .island .chip:hover { background: rgba(255,255,255,0.09); }
    .island .chip-open { min-height: 24px; padding: 0 8px; border-radius: 13px; } .island .chip.named .chip-open { padding: 0 5px 0 10px; } .island .chip .chip-open:hover { background: transparent; }
    .island .chip .small { color: \(i.muted.css); }
    .island .chip.chosen { background: rgba(255,255,255,0.13); } .island .chip.chosen .chip-open > box > label { font-weight: 600; font-size: 12.5px; } .island .chip-open > box > label.detail { font-size: 11px; }
    .island .palette-entry { background: \(i.raised.css); color: \(i.text.css); caret-color: \(i.accent.css); border-radius: 21px; min-height: 40px; }
    .island .palette-entry image { color: \(i.muted.css); margin-right: 8px; }
    .island .palette-item.picked, .island .palette-item.picked:hover { background: rgba(255,255,255,0.14); }
    .island .card { background: rgba(255,255,255,0.09); border-radius: 17px; padding-right: 10px; } .island .card:hover { background: rgba(255,255,255,0.15); }
    
    .island .card-open, .island .card-open:hover { background: transparent; padding: 0 12px; min-height: 54px; }
    .island progressbar trough { background: rgba(255,255,255,0.16); } .island progressbar progress { background-image: linear-gradient(to right, \(i.warning.css), \(i.ai.css)); }
    .island .side-item:hover { background: rgba(255,255,255,0.09); }
    .island .tool { border-radius: 14px; min-height: 52px; padding: 0; } .island .tool label { font-weight: 500; }
    .island .tool.on { border-color: \(i.accent.css(0.8)); color: \(i.accent.css); }
    .picture.large { min-width: 34px; min-height: 34px; border-radius: 9px; } .picture.little { min-width: 26px; min-height: 26px; border-radius: 7px; }
    .picture.by-you { background: \(shown.accent.css(0.2)); color: \(shown.accent.css); } .picture.by-ai { background: \(shown.ai.css(0.2)); }
    .picture.by-you.strong { background: \(shown.accent.css); color: \(shown.onAccent.css); } .picture.by-ai.strong, .island .picture.by-ai.strong { background: \(shown.ai.css); } .picture.by-ai.strong .ai, .island .picture.by-ai.strong .ai { color: \(shown.onAI.css); }
    button.icon-tile { border: 2px solid transparent; border-radius: 10px; padding: 4px 0; } button.icon-tile:hover { background: transparent; } button.icon-tile.chosen { border-color: \(t.accent.css); } .icon-tile.chosen label { font-weight: 600; }
    .square { background: \(t.text.css(0.25)); border-radius: 3px; } .little-island { background: #000; border-radius: 0 0 6px 6px; }
    .palette-item { min-height: \(t.layout == .umbra ? 28 : 38)px; padding: 0 \(t.layout == .umbra ? 10 : 8)px; }
    .palette-item.picked, .palette-item.picked:hover { background: \(t.selection.css); }
    popover > contents, popover > arrow { background: \(t.background.css); color: \(t.text.css); border: 1px solid \(t.border.css); border-radius: \(panel)px; box-shadow: 0 6px 18px rgba(0,0,0,0.28); }
    .menu-item { padding: 0 12px; min-height: 28px; } .menu-item:focus-visible { outline: none; background: \(t.selection.css); } .menu-item:hover { background: \(t.selection.css); }
    list { background: transparent; color: \(t.text.css); }
    list row { padding: 4px 8px; margin: 0 6px; border-radius: \(control)px; }
    list row:hover { background: \(t.raised.css); }
    list row:selected { background: \(t.selection.css); color: \(t.text.css); }
    .problem { background: \(t.warning.css(0.15)); padding: 8px 10px; }
    .bottom { padding: 6px 14px; min-height: 28px; }
    progressbar trough { background: \(t.border.css); min-height: 5px; border: none; border-radius: 3px; } progressbar progress { min-width: 0; margin: 0; border: none; background: \(t.accent.css); min-height: 5px; border: none; border-radius: 3px; }
    progressbar.full progress { background: \(t.warning.css); }
    .fades undershoot.left { background: linear-gradient(to right, \(t.chrome.css), \(t.chrome.css(0)) 18px); } .fades undershoot.right { background: linear-gradient(to left, \(t.chrome.css), \(t.chrome.css(0)) 18px); }
    .more undershoot.bottom { background: none; box-shadow: inset 0 -1px \(t.text.css(0.14)); }
    .dark-fades undershoot.left { background: linear-gradient(to right, black, rgba(0,0,0,0) 18px); } .dark-fades undershoot.right { background: linear-gradient(to left, black, rgba(0,0,0,0) 18px); }
    scrollbar { background: transparent; border: none; } scrollbar slider { background: \(t.muted.css(0.5)); }
    checkbutton check { background: \(t.background.css); border: 1px solid \(t.muted.css); color: \(t.onAccent.css); box-shadow: none; } checkbutton check:checked { background: \(t.accent.css); border-color: \(t.accent.css); }

    button.tile { padding: 2px; }
    button.tile:hover { background: transparent; }
    .mini { border-radius: 8px; border: 1px solid \(t.border.css); padding: 6px; min-height: 42px; outline: 2px solid transparent; outline-offset: 1px; }
    .tile.chosen .mini { outline-color: \(t.accent.css); }
    .tile.chosen label { font-weight: 600; }
    .mini.layout-hop { padding-top: 0; }
    .mini .inner { border-radius: 4px; padding: 7px; }
    .bar { min-height: 3px; border-radius: 2px; }
    .cursor { min-width: 4px; min-height: 7px; border-radius: 1px; }

    """ + Layout.allCases.map { layout in
        let one = settings.preview(layout, isDark: t.isDark), name = ".layout-\(layout.rawValue)"
        return "\(name) { background: \(fall(one.backdrop)); } \(name) .inner { background: \(one.background.css); border-radius: \(layout == .hop ? 7 : 4)px; } \(name) .words { background: \(one.text.css(0.45)); }\n"
    }.joined() + Theme.all.enumerated().map { index, one in
        ".t\(index) { background: \(one.chrome.css); } .t\(index) .inner { background: \(one.background.css); } .t\(index) .side { background: \(one.muted.css(0.6)); } .t\(index) .words { background: \(one.text.css); } .t\(index) .cursor { background: \(one.accent.css); } "
            + [2, 3, 4, 5].map { ".t\(index) .c\($0) { background: \(one.ansi[$0].css); }" }.joined(separator: " ")
    }.joined(separator: "\n")
}
