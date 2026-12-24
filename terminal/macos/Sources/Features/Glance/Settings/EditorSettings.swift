import GlanceCore
import GlanceKit
import SwiftUI

/// Editor (spec 2026-10-08-settings-design.md, "Sections"): Razor Code's format on save. The words are the old Settings window's.
struct EditorSettings: View {
    let model: SettingsModel

    var body: some View {
        if !model.surfaces.terminal {
            SettingsNote(text: "Editor tabs live in the built-in terminal's windows. Turn it on in General.",
                         action: "General") { SettingsNavigation.shared.show(.general, focus: "general.terminal") }
        }
        SettingsGroup(title: "Editor tab") {
            SettingsRow(id: "editor.formatOnSave", name: "Format on save",
                        detail: "Razor Code formats a file each time you save it, the same as ⇧⌥F: Prettier for web "
                            + "languages, the project's own formatter for Python, Swift, Go, Rust and shell.") {
                SettingsSwitch(label: "Format on save",
                               isOn: Binding(get: { model.formatOnSave }, set: { model.setFormatOnSave($0) }))
            }
        }
        .opacity(model.surfaces.terminal ? 1 : 0.5)
        .disabled(!model.surfaces.terminal)
    }
}
