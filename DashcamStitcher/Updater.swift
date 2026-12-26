// Only the direct download updates itself. The App Store target doesn't define SPARKLE or link the framework,
// because App Store apps may not include an updater.
#if SPARKLE
import Combine
import Sparkle
import SwiftUI

@Observable
final class Updater: NSObject {
    private(set) var canCheck = false
    private(set) var checksAutomatically = false

    @ObservationIgnored private var isBusy: () -> Bool = { false }
    @ObservationIgnored private var observers: Set<AnyCancellable> = []
    @ObservationIgnored private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)

    /// Checks wait while `isBusy`, so an update never interrupts an export.
    func start(isBusy: @escaping () -> Bool) {
        // A debug build would offer to replace itself with the released app.
        #if !DEBUG
        guard observers.isEmpty else { return }
        self.isBusy = isBusy
        controller.updater.publisher(for: \.canCheckForUpdates)
            .sink { [weak self] in self?.canCheck = $0 }.store(in: &observers)
        controller.updater.publisher(for: \.automaticallyChecksForUpdates)
            .sink { [weak self] in self?.checksAutomatically = $0 }.store(in: &observers)
        controller.startUpdater()
        #endif
    }

    func check() { controller.checkForUpdates(nil) }

    func setChecksAutomatically(_ isOn: Bool) { controller.updater.automaticallyChecksForUpdates = isOn }
}

extension Updater: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        if isBusy() { throw CocoaError(.userCancelled) }
    }
}

struct UpdateCommands: Commands {
    let updater: Updater
    let export: ExportModel

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { updater.check() }
                .disabled(!updater.canCheck || export.isActive)
            Toggle("Check for Updates Automatically", isOn: Binding(
                get: { updater.checksAutomatically }, set: { updater.setChecksAutomatically($0) }))
        }
    }
}
#endif
