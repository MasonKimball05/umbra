import CGtk
import Foundation
import UmbraCore

private final class Work { let run: @Sendable () -> Void; init(_ run: @escaping @Sendable () -> Void) { self.run = run } }

// GTK runs its own loop, so work for the window's thread goes through it. It comes after clicks and drawing, or a program that never stops printing would freeze the window.
Main.post = { run in
    g_idle_add_full(G_PRIORITY_DEFAULT_IDLE, { data in
        Unmanaged<Work>.fromOpaque(data!).takeRetainedValue().run()
        return 0
    }, Unmanaged.passRetained(Work(run)).toOpaque(), nil)
}

// A copy for testing, with its own folder, runs beside the real one.
let app = umbra_app("com.masonkimball.Umbra", ProcessInfo.processInfo.environment["UMBRA_HOME"] == nil ? 0 : 1)!
var window: AppWindow?
// VTE leaves it to the app.
Session.answersStatus = true
@MainActor func show() {
    if let window { return window.present() }
    Crash.begin()
    umbra_allow_marks()
    window = AppWindow(app)
}
on(app, "activate") { show() }
umbra_on_open(app) { _, link, _ in
    let link = String(cString: link!)
    // The drop-down leaves an open window where it is.
    MainActor.assumeIsolated { if window == nil || !Workspace.isDropDown(link: link) { show() }; window?.workspace.follow(link: link) }
}
on(app, "shutdown") { window?.workspace.end() }
exit(umbra_run(app, CommandLine.argc, CommandLine.unsafeArgv))
