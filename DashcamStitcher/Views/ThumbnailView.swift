import DashcamCore
import SwiftUI

struct ThumbnailView: View {
    let location: ClipLocation
    let second: Int
    @Environment(EditorModel.self) private var editor
    @State private var image: CGImage?

    var body: some View {
        Rectangle()
            .fill(.quaternary)
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                }
            }
            .clipped()
            .task(id: "\(location.rootID)\(location.path)\(second)\(editor.isOffline)") {
                if let loaded = await editor.thumbnails.thumbnail(at: location, second: second) { image = loaded }
            }
    }
}
