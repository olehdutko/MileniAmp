import AppKit

@MainActor
final class AboutWindow: NSWindowController {
    private let version: String?
    private let check = NSButton()
    private let releases = NSButton()
    private let updateStatus = NSTextField(wrappingLabelWithString: "")
    private static let releasesURL = URL(string: "https://github.com/olehdutko/MileniAmp/releases/latest")!
    private static let foundationURL = URL(string: "https://standby-ukraine.com/")!

    init(bundle: Bundle = .main, icon: NSImage?, foundationLogo: NSImage? = nil) {
        version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 300),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = localized("about.title")
        window.isReleasedWhenClosed = false
        window.center()

        let logo = NSImageView()
        logo.image = icon
        logo.imageScaling = .scaleProportionallyUpOrDown
        logo.widthAnchor.constraint(equalToConstant: 64).isActive = true
        logo.heightAnchor.constraint(equalToConstant: 64).isActive = true
        logo.setAccessibilityElement(false)
        let name = text(applicationName, size: 24, weight: .semibold)
        let versionLabel = text(String(format: localized("about.version"), version ?? "—", build ?? "—"),
                                size: 13, weight: .regular, color: .secondaryLabelColor)
        versionLabel.setAccessibilityIdentifier("about.version")
        let heading = stack([name, versionLabel], spacing: 4)
        let header = NSStackView(views: [logo, heading])
        header.alignment = .centerY
        header.spacing = 12

        configure(check, key: "about.checkUpdates", id: "about.checkUpdates", action: #selector(checkForUpdates))
        configure(releases, key: "about.viewRelease", id: "about.viewRelease", action: #selector(openRelease))
        releases.isHidden = true
        let updateActions = NSStackView(views: [check, releases])
        updateActions.alignment = .centerY
        updateActions.spacing = 8
        updateStatus.preferredMaxLayoutWidth = 412
        updateStatus.font = .systemFont(ofSize: 13)
        updateStatus.textColor = .secondaryLabelColor
        updateStatus.setAccessibilityIdentifier("about.updateStatus")
        updateStatus.isHidden = true
        let updates = stack([updateActions, updateStatus], spacing: 8)

        let divider = NSBox()
        divider.boxType = .separator
        let supportMark = foundationMark(logo: foundationLogo)
        let support = text(localized("about.ukraineMessage"), size: 13, weight: .regular)
        support.preferredMaxLayoutWidth = 412
        let donate = DonationButton()
        configure(donate, key: "about.donate", id: "about.donate", action: #selector(openFoundation))
        donate.applyFoundationStyle()
        let supportActions = NSView()
        for view in [supportMark, donate] {
            view.translatesAutoresizingMaskIntoConstraints = false
            supportActions.addSubview(view)
        }
        NSLayoutConstraint.activate([
            supportMark.leadingAnchor.constraint(equalTo: supportActions.leadingAnchor),
            supportMark.centerYAnchor.constraint(equalTo: supportActions.centerYAnchor),
            donate.trailingAnchor.constraint(equalTo: supportActions.trailingAnchor),
            donate.leadingAnchor.constraint(greaterThanOrEqualTo: supportMark.trailingAnchor, constant: 12),
            donate.centerYAnchor.constraint(equalTo: supportActions.centerYAnchor),
            supportActions.heightAnchor.constraint(greaterThanOrEqualTo: supportMark.heightAnchor),
            supportActions.heightAnchor.constraint(greaterThanOrEqualTo: donate.heightAnchor)
        ])
        let supportSection = stack([support, supportActions], spacing: 10)
        let layout = stack([header, updates, divider, supportSection], spacing: 16)
        layout.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 24, right: 24)
        layout.translatesAutoresizingMaskIntoConstraints = false

        guard let content = window.contentView else { return }
        content.addSubview(layout)
        NSLayoutConstraint.activate([
            layout.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            layout.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            layout.topAnchor.constraint(equalTo: content.topAnchor),
            updates.widthAnchor.constraint(equalTo: divider.widthAnchor),
            divider.widthAnchor.constraint(equalTo: layout.widthAnchor, constant: -48),
            updateStatus.widthAnchor.constraint(lessThanOrEqualTo: updates.widthAnchor),
            support.widthAnchor.constraint(equalTo: divider.widthAnchor),
            supportActions.widthAnchor.constraint(equalTo: divider.widthAnchor)
        ])
        window.initialFirstResponder = check
        resizeToFit()
    }

    required init?(coder: NSCoder) { nil }

    private func foundationMark(logo: NSImage?) -> NSView {
        guard let logo, logo.isValid else {
            return text("Stand by Ukraine", size: 16, weight: .semibold)
        }
        let image = NSImageView()
        image.image = logo
        image.imageScaling = .scaleProportionallyUpOrDown
        image.setAccessibilityElement(true)
        image.setAccessibilityLabel("Stand by Ukraine")
        image.setAccessibilityIdentifier("about.foundationLogo")
        let background = NSView()
        background.wantsLayer = true
        background.layer?.backgroundColor = NSColor(srgbRed: 0.07, green: 0.07, blue: 0.08, alpha: 1).cgColor
        background.layer?.cornerRadius = 8
        background.addSubview(image)
        image.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            image.widthAnchor.constraint(equalToConstant: 126),
            image.heightAnchor.constraint(equalToConstant: 46),
            image.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 12),
            image.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -12),
            image.topAnchor.constraint(equalTo: background.topAnchor, constant: 8),
            image.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -8)
        ])
        return background
    }

    private func text(_ value: String, size: CGFloat, weight: NSFont.Weight,
                      color: NSColor = .labelColor) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: value)
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = color
        return label
    }

    private func stack(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let view = NSStackView(views: views)
        view.orientation = .vertical
        view.alignment = .leading
        view.spacing = spacing
        return view
    }

    private func configure(_ button: NSButton, key: String, id: String, action: Selector) {
        button.title = localized(key)
        button.bezelStyle = .rounded
        button.controlSize = .large
        button.target = self
        button.action = action
        button.setAccessibilityIdentifier(id)
    }

    private func resizeToFit() {
        guard let window, let content = window.contentView, let layout = content.subviews.first else { return }
        content.layoutSubtreeIfNeeded()
        let size = NSSize(width: content.bounds.width, height: ceil(layout.fittingSize.height))
        var frame = window.frameRect(forContentRect: CGRect(origin: .zero, size: size))
        frame.origin = CGPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        window.setFrame(frame, display: window.isVisible)
    }

    @objc func checkForUpdates() {
        guard check.isEnabled else { return }
        check.isEnabled = false
        releases.isHidden = true
        showStatus(localized("about.checking"))
        Task { [weak self] in
            guard let self else { return }
            defer { self.check.isEnabled = true }
            do {
                switch try await ReleaseCheck.latest(comparedTo: self.version) {
                case let .available(version):
                    self.releases.isHidden = false
                    self.clearStatus()
                    AppDialogCenter.shared.showText(String(format: localized("about.updateAvailable"), version),
                                                    kind: .notice, in: self.window)
                case .current:
                    self.clearStatus()
                    AppDialogCenter.shared.show("about.upToDate", kind: .notice, in: self.window)
                }
            } catch {
                self.releases.isHidden = false
                self.clearStatus()
                AppDialogCenter.shared.show("about.updateFailed", kind: .error, in: self.window)
            }
        }
    }

    private func showStatus(_ text: String) {
        updateStatus.stringValue = text
        updateStatus.isHidden = false
        resizeToFit()
    }

    private func clearStatus() {
        updateStatus.stringValue = ""
        updateStatus.isHidden = true
        resizeToFit()
    }

    @objc private func openRelease() { NSWorkspace.shared.open(Self.releasesURL) }
    @objc private func openFoundation() { NSWorkspace.shared.open(Self.foundationURL) }
}

@MainActor
private final class DonationButton: NSButton {
    private static let gradient = NSGradient(
        starting: NSColor(srgbRed: 0, green: 117.0 / 255, blue: 225.0 / 255, alpha: 1),
        ending: NSColor(srgbRed: 231.0 / 255, green: 208.0 / 255, blue: 0, alpha: 1)
    )

    override var intrinsicContentSize: NSSize {
        NSSize(width: super.intrinsicContentSize.width + 24, height: 38)
    }

    override func draw(_ dirtyRect: NSRect) {
        let shape = shapePath
        Self.gradient?.draw(in: shape, angle: 0)
        if isHighlighted {
            NSColor.black.withAlphaComponent(0.14).setFill()
            shape.fill()
        }
        super.draw(dirtyRect)
    }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        shapePath.fill()
    }

    private var shapePath: NSBezierPath {
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2)
    }

    func applyFoundationStyle() {
        isBordered = false
        focusRingType = .exterior
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.62)
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 3
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor.white,
            .shadow: shadow
        ])
    }
}

enum ReleaseCheck {
    enum Result: Equatable {
        case current
        case available(String)
    }

    private struct Release: Decodable {
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
    }

    private enum CheckError: Error { case invalidResponse }

    private static let endpoint = URL(string: "https://api.github.com/repos/olehdutko/MileniAmp/releases/latest")!

    static func latest(comparedTo installed: String?) async throws -> Result {
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 15
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url == endpoint, http.statusCode == 200 else {
            throw CheckError.invalidResponse
        }
        return try compare(data, installed: installed)
    }

    static func compare(_ data: Data, installed: String?) throws -> Result {
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard !release.draft, !release.prerelease, let installed,
              let current = versionParts(installed), let latest = versionParts(release.tag_name) else {
            throw CheckError.invalidResponse
        }
        return current.lexicographicallyPrecedes(latest)
            ? .available(latest.map(String.init).joined(separator: ".")) : .current
    }

    private static func versionParts(_ value: String) -> [Int]? {
        let version = value.hasPrefix("v") ? value.dropFirst() : value[...]
        let fields = version.split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count == 3, fields.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }) else {
            return nil
        }
        let parts = fields.compactMap { Int($0) }
        return parts.count == 3 ? parts : nil
    }
}
