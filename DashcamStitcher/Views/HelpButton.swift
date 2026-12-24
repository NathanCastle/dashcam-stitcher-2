#if os(macOS)
import AppKit
import SwiftUI

/// Opens the Help Book in `DashcamStitcher.help`. Run `scripts/index-help.sh` after changing its pages.
enum AppHelp {
    /// Places in the book, named by `<a name>` in its pages.
    enum Topic: String {
        case tutorial, card
    }

    static func open() {
        NSApp.showHelp(nil)
    }

    static func open(_ topic: Topic) {
        let book = Bundle.main.object(forInfoDictionaryKey: "CFBundleHelpBookName") as? String
        NSHelpManager.shared.openHelpAnchor(topic.rawValue, inBook: book)
    }
}

struct HelpButton: View {
    var body: some View {
        Button("Help", systemImage: "questionmark.circle") { AppHelp.open() }
            .help("Step-by-step instructions (⌘?)")
    }
}
#endif
