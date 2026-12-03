import AppKit

/// Standalone app for inspecting and debugging the renderer outside the screensaver host.
///
/// It owns one resizable window splitting a `TrinityMetalView` and a collapsible settings drawer,
/// and a menu bar with settings, diagnostics and full-screen commands.
@main
@MainActor
final class TrinityPreviewApp: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
	/// The single preview window, owned for the app's lifetime; it is not released when closed.
	private let window: NSWindow
	/// The window's content view and the renderer under inspection.
	private let metalView: TrinityMetalView
	/// Splits the window between the renderer and the settings drawer.
	private let split = NSSplitViewController()
	/// The settings drawer's split item, collapsed at launch.
	private let drawerItem: NSSplitViewItem
	/// View menu item toggling the drawer; its title reflects the drawer's state.
	private let settingsItem = NSMenuItem(
		title: String(localized: .menuShowSettings),
		action: #selector(TrinityPreviewApp.toggleSettings),
		keyEquivalent: "i"
	)
	/// Refreshes the diagnostics overlay once a second until the window closes.
	private var diagnosticsTimer: Timer?
	/// Performance overlay in the window's top-left corner; shown at launch.
	private let diagnosticLabel = NSTextField(labelWithString: "")
	/// View menu item toggling the overlay; its title reflects the overlay's state.
	private let diagnosticsItem = NSMenuItem(
		title: String(localized: .menuShowDiagnostics),
		action: #selector(TrinityPreviewApp.toggleDiagnostics),
		keyEquivalent: "d"
	)
	/// Top-centered, nonmodal progress and result feedback for screenshot saves.
	private let screenshotToast = TrinityScreenshotToast()
	/// Prevents concurrent captures while GPU readback and PNG writing are in progress.
	private var savingScreenshot = false
	/// Whether the overlay is shown.
	private var diagnosticsVisible = false

	/// Entry point: runs the shared application with this object as its delegate.
	static func main() {
		let application = NSApplication.shared
		let delegate = TrinityPreviewApp()
		application.delegate = delegate
		application.setActivationPolicy(.regular)
		application.run()
		withExtendedLifetime(delegate) {}
	}

	/// Creates the window and its Metal view; they are configured and shown at launch.
	override init() {
		window = NSWindow(
			contentRect: NSRect(x: 0, y: 0, width: 1280, height: 720),
			styleMask: [.titled, .closable, .miniaturizable, .resizable],
			backing: .buffered,
			defer: false
		)
		metalView = TrinityMetalView(frame: NSRect(origin: .zero, size: window.contentLayoutRect.size))
		drawerItem = NSSplitViewItem(inspectorWithViewController: TrinitySettingsDrawerController(metalView: metalView))
		super.init()
	}

	/// Builds the menus, shows the window and diagnostics overlay, and starts rendering.
	/// `--diagnostics` also logs the overlay's statistics every second.
	func applicationDidFinishLaunching(_ notification: Notification) {
		NSWindow.allowsAutomaticWindowTabbing = false
		buildMenu()
		window.title = String(localized: .previewWindowTitle)
		// Allow half- and quarter-screen tiles on smaller displays.
		window.minSize = NSSize(width: 320, height: 180)
		window.collectionBehavior = [.fullScreenPrimary]
		window.delegate = self
		window.isReleasedWhenClosed = false
		let content = NSViewController()
		content.view = metalView
		let contentItem = NSSplitViewItem(viewController: content)
		contentItem.minimumThickness = 320
		drawerItem.minimumThickness = 260
		drawerItem.maximumThickness = 400
		drawerItem.isCollapsed = true
		split.splitViewItems = [contentItem, drawerItem]
		window.contentViewController = split
		window.setContentSize(NSSize(width: 1280, height: 720))
		diagnosticLabel.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
		diagnosticLabel.textColor = .white
		diagnosticLabel.backgroundColor = NSColor.black.withAlphaComponent(0.8)
		diagnosticLabel.drawsBackground = true
		diagnosticLabel.translatesAutoresizingMaskIntoConstraints = false
		diagnosticLabel.isHidden = true
		metalView.addSubview(diagnosticLabel)
		NSLayoutConstraint.activate([
			diagnosticLabel.leadingAnchor.constraint(equalTo: metalView.leadingAnchor, constant: 16),
			diagnosticLabel.topAnchor.constraint(equalTo: metalView.topAnchor, constant: 16)
		])
		metalView.addSubview(screenshotToast)
		NSLayoutConstraint.activate([
			screenshotToast.centerXAnchor.constraint(equalTo: metalView.centerXAnchor),
			screenshotToast.topAnchor.constraint(equalTo: metalView.topAnchor, constant: 16),
			screenshotToast.widthAnchor.constraint(lessThanOrEqualTo: metalView.widthAnchor, constant: -32)
		])
		metalView.onError = { [weak self] message in self?.showError(message) }
		window.center()
		window.makeKeyAndOrderFront(nil)
		NSApplication.shared.activate(ignoringOtherApps: true)
		metalView.start()
		if let message = metalView.failureMessage { showError(message) }
		diagnosticsTimer = Timer.scheduledTimer(timeInterval: 1, target: self, selector: #selector(refreshDiagnostics), userInfo: nil, repeats: true)
		toggleDiagnostics()
	}

	/// Installs app commands and registers the Window menu so AppKit supplies native tiling actions.
	private func buildMenu() {
		let main = NSMenu()
		let appItem = NSMenuItem()
		let app = NSMenu()
		app.addItem(withTitle: String(localized: .menuAbout), action: #selector(about), keyEquivalent: "")
		app.addItem(.separator())
		app.addItem(withTitle: String(localized: .menuQuit), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
		appItem.submenu = app
		main.addItem(appItem)
		let fileTitle = String(localized: .menuFile)
		let fileItem = NSMenuItem(title: fileTitle, action: nil, keyEquivalent: "")
		let file = NSMenu(title: fileTitle)
		file.addItem(withTitle: String(localized: .menuSaveScreenshot), action: #selector(saveScreenshot), keyEquivalent: "s")
		fileItem.submenu = file
		main.addItem(fileItem)
		let viewTitle = String(localized: .menuView)
		let viewItem = NSMenuItem(title: viewTitle, action: nil, keyEquivalent: "")
		let view = NSMenu(title: viewTitle)
		settingsItem.keyEquivalentModifierMask = [.command, .option]
		view.addItem(settingsItem)
		view.addItem(diagnosticsItem)
		let fullscreen = view.addItem(withTitle: String(localized: .menuEnterFullScreen), action: #selector(toggleFullScreen), keyEquivalent: "f")
		fullscreen.keyEquivalentModifierMask = [.command, .control]
		viewItem.submenu = view
		main.addItem(viewItem)
		let windowTitle = String(localized: .menuWindow)
		let windowItem = NSMenuItem(title: windowTitle, action: nil, keyEquivalent: "")
		let windowMenu = NSMenu(title: windowTitle)
		windowMenu.addItem(withTitle: String(localized: .menuMinimize), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
		windowMenu.addItem(withTitle: String(localized: .menuZoom), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
		windowItem.submenu = windowMenu
		main.addItem(windowItem)
		NSApplication.shared.mainMenu = main
		// Keep native window commands in the responder chain; AppKit adds Move & Resize shortcuts.
		NSApplication.shared.windowsMenu = windowMenu
		for menu in [app, file, view] { for item in menu.items where item.action != #selector(NSApplication.terminate(_:)) { item.target = self } }
	}

	/// Shows the standard About panel. AppKit reads the version and build from the bundle's
	/// `CFBundleShortVersionString` and `CFBundleVersion`, set from `MARKETING_VERSION` and
	/// `CURRENT_PROJECT_VERSION`.
	@objc private func about() {
		NSApplication.shared.orderFrontStandardAboutPanel(options: [
			.applicationName: String(localized: .aboutApplicationName),
			.credits: NSAttributedString(string: String(localized: .aboutCredits))
		])
	}

	/// Enters or exits full screen.
	@objc private func toggleFullScreen() { window.toggleFullScreen(nil) }

	/// Opens or closes the settings drawer, animated unless Reduce Motion is on.
	@objc private func toggleSettings() {
		let collapse = !drawerItem.isCollapsed
		if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { drawerItem.isCollapsed = collapse }
		else { drawerItem.animator().isCollapsed = collapse }
	}

	/// Keeps the drawer and full-screen items' titles in step with the window's state and disables unavailable captures.
	func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
		if menuItem.action == #selector(toggleSettings) {
			menuItem.title = String(localized: drawerItem.isCollapsed ? .menuShowSettings : .menuHideSettings)
		}
		if menuItem.action == #selector(toggleFullScreen) {
			menuItem.title = String(localized: window.styleMask.contains(.fullScreen) ? .menuExitFullScreen : .menuEnterFullScreen)
		}
		if menuItem.action == #selector(saveScreenshot) {
			return !savingScreenshot && metalView.renderer != nil && metalView.failureMessage == nil && window.attachedSheet == nil
		}
		return true
	}

	/// Saves only the digital rain to a uniquely named Desktop PNG; reports capture or write failures.
	@objc private func saveScreenshot() {
		guard !savingScreenshot, let renderer = metalView.renderer else { return }

		savingScreenshot = true
		screenshotToast.show(String(localized: .screenshotSaving))
		// AppKit actions are synchronous; this task owns the asynchronous capture and file write.
		Task {
			defer { savingScreenshot = false }
			do {
				let desktop = try FileManager.default.url(for: .desktopDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
				let timestamp = Date.now.formatted(.iso8601.year().month().day().dateSeparator(.dash).time(includingFractionalSeconds: true).timeSeparator(.omitted)).replacing(":", with: "-")
				let url = desktop.appending(path: "Trinity-\(timestamp)-\(UUID().uuidString).png")
				let screenshot = try await renderer.screenshot()
				try await screenshot.savePNG(to: url)
				screenshotToast.show(String(localized: .screenshotSavedToDesktop), dismissAfter: 4)
			} catch {
				screenshotToast.show(String(localized: .screenshotSaveError(error.localizedDescription)), isError: true, dismissAfter: 10)
			}
		}
	}

	/// Shows or hides the performance overlay and updates the menu item's title.
	@objc private func toggleDiagnostics() {
		diagnosticsVisible.toggle()
		diagnosticLabel.isHidden = !diagnosticsVisible
		diagnosticsItem.title = String(localized: diagnosticsVisible ? .menuHideDiagnostics : .menuShowDiagnostics)
		refreshDiagnostics()
	}

	/// Updates the overlay with the requested and measured frame rates, render size, GPU time and
	/// skipped frames, and logs it when launched with `--diagnostics`. Does nothing while hidden.
	@objc private func refreshDiagnostics() {
		guard diagnosticsVisible, let stats = metalView.renderer?.diagnostics else { return }

		let requested = metalView.configuration.frameRate.requestedRate(on: window.screen)
		let integer = IntegerFormatStyle<Int>.number.grouping(.never)
		let summary = String(localized: .diagnosticsSummary(
			requested.formatted(.number.precision(.fractionLength(0))),
			stats.framesPerSecond.formatted(.number.precision(.fractionLength(1))),
			stats.width.formatted(integer),
			stats.height.formatted(integer),
			stats.gpuMilliseconds.formatted(.number.precision(.fractionLength(2))),
			stats.skippedFrames.formatted(integer)
		))
		// The spaces pad the label's background around the text.
		diagnosticLabel.stringValue = " \(summary) "
		if CommandLine.arguments.contains("--diagnostics") {
			TrinityLog.diagnostics.notice("\(summary, privacy: .public)")
		}
	}

	/// Presents a rendering failure as a sheet on the preview window.
	private func showError(_ message: String) {
		let alert = NSAlert()
		alert.messageText = String(localized: .renderingFailedTitle)
		alert.informativeText = message
		alert.beginSheetModal(for: window)
	}

	/// Stops rendering and the diagnostics timer when the window closes.
	func windowWillClose(_ notification: Notification) {
		screenshotToast.dismiss()
		metalView.stop()
		diagnosticsTimer?.invalidate()
	}

	/// Quits once the preview window closes.
	func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

	/// Stops rendering and the diagnostics timer before quitting.
	func applicationWillTerminate(_ notification: Notification) {
		screenshotToast.dismiss()
		metalView.stop()
		diagnosticsTimer?.invalidate()
	}
}
