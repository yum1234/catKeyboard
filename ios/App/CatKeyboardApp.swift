import SwiftUI

@main
struct CatKeyboardApp: App {
    var body: some Scene {
        WindowGroup { SetupView() }
    }
}

/// Walks through enabling the keyboard, with a field to try it in.
struct SetupView: View {
    @State private var text = ""

    var body: some View {
        Form {
            Section {
                Text("catKeyboard searches Emoji Kitchen and works alongside your normal keyboard.")
            }
            Section("Set up") {
                Text("1. Open Settings, tap Keyboards and turn on catKeyboard.")
                Text("2. Turn on Allow Full Access. iOS requires it before a keyboard can download "
                    + "images or copy them. catKeyboard only connects to Google's image server.")
                Button("Open Settings") {
                    UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!)
                }
            }
            Section("Try it") {
                Text("Tap below, then hold the globe key and pick catKeyboard. "
                    + "Tap an image to copy it and paste it into any chat.")
                TextField("Tap here", text: $text)
            }
        }
    }
}
