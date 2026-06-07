import Cocoa
import Foundation

class FeedbackWindow: NSWindow {
    /// GitHub truncates or rejects longer new-issue URLs
    private static let maxIssueUrlLength = 8000
    static var shared: FeedbackWindow?
    var issueTitle: TextArea!
    var body: TextArea!
    var sendButton: NSButton!
    var debugProfile: NSButton!
    static var canBecomeKey_ = true
    override var canBecomeKey: Bool { Self.canBecomeKey_ }

    convenience init() {
        self.init(contentRect: .zero, styleMask: [.titled, .miniaturizable, .closable], backing: .buffered, defer: false)
        setupWindow()
        setupView()
        setFrameAutosaveNameSafely("FeedbackWindow")
        Self.shared = self
    }

    private func setupWindow() {
        title = NSLocalizedString("Send feedback", comment: "")
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
    }

    private func setupView() {
        let appIcon = LightImageView()
        appIcon.translatesAutoresizingMaskIntoConstraints = false
        appIcon.updateContents(.cgImage(App.appIcon), NSSize(width: 80, height: 80))
        appIcon.fit(80, 80)
        let appText = StackView([
            BoldLabel(NSLocalizedString("Share improvement ideas, or report bugs", comment: "")),
            HyperlinkLabel(NSLocalizedString("View existing discussions", comment: ""), App.repository + "/issues"),
        ], .vertical)
        appText.spacing = GridView.interPadding / 2
        let header = NSStackView(views: [appIcon, appText])
        header.translatesAutoresizingMaskIntoConstraints = false
        header.spacing = GridView.interPadding
        sendButton = NSButton(title: "Continue on GitHub…", target: nil, action: #selector(sendCallback))
        sendButton.keyEquivalent = "\r"
        let buttons = StackView([
            NSButton(title: NSLocalizedString("Cancel", comment: ""), target: nil, action: #selector(cancel)),
            sendButton,
        ])
        buttons.spacing = GridView.interPadding
        issueTitle = TextArea(80, 1, NSLocalizedString("Title", comment: ""), checkEmptyFields)
        body = TextArea(80, 12, NSLocalizedString("I think the app could be improved with…", comment: ""), checkEmptyFields)
        debugProfile = NSButton(checkboxWithTitle: "Include debug profile (CPU, memory, etc)", target: nil, action: nil)
        debugProfile.state = .on
        let warning = BoldLabel("ℹ️ " + "Your browser will open a new GitHub issue with this text, for you to review and submit publicly")
        let view = GridView([
            [header],
            [NSView()],
            [warning],
            [issueTitle],
            [body],
            [debugProfile],
            [buttons],
        ])
        view.cell(atColumnIndex: 0, rowIndex: 6).xPlacement = .trailing
        setContentSize(view.fittingSize)
        contentView = view
        checkEmptyFields()
    }

    private func checkEmptyFields() {
        sendButton.isEnabled = !body.stringValue.isEmpty && !issueTitle.stringValue.isEmpty
        sendButton.toolTip = sendButton.isEnabled ? "" : NSLocalizedString("Please fill in the form", comment: "")
    }

    // allow to close with the escape key
    @objc func cancel(_ sender: Any?) {
        close()
    }

    /// the issue is created by the user in their browser; the app holds no GitHub credentials
    @objc private func sendCallback() {
        let withProfile = issueUrl(assembleBody(debugProfile.state == .on))
        let url = withProfile.absoluteString.count <= Self.maxIssueUrlLength ? withProfile : issueUrl(assembleBody(false))
        NSWorkspace.shared.open(url)
        issueTitle.stringValue = ""
        body.stringValue = ""
        close()
    }

    private func issueUrl(_ issueBody: String) -> URL {
        var components = URLComponents(string: App.repository + "/issues/new")!
        components.queryItems = [URLQueryItem(name: "title", value: issueTitle.stringValue), URLQueryItem(name: "body", value: issueBody)]
        return components.url!
    }

    private func assembleBody(_ includeDebugProfile: Bool) -> String {
        var result = body.stringValue
        if includeDebugProfile {
            result += "\n\n<details>\n<summary><strong>Debug profile</strong></summary>\n<p>"
            result += "\n\n" + DebugProfile.make()
            result += "\n\n" + "</p>\n</details>"
        }
        return result
    }

    override func close() {
        hideAppIfLastWindowIsClosed()
        super.close()
    }
}
