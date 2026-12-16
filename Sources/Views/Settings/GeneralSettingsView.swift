import SwiftUI

struct GeneralSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section("Markdown Engine") {
                Picker(selection: Binding(
                    get: { model.markdownFlavor },
                    set: { v in Task { await model.setStringSetting(key: Setting.markdownFormatKey, value: v.rawValue) } }
                )) {
                    ForEach(MarkdownFlavor.allCases) { flavor in
                        Text(flavor.displayName).tag(flavor)
                    }
                } label: {
                    VStack(alignment: .leading) {
                        Text("Formatting style")
                        Text("Slack uses single-asterisk bold and does not support underline.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {

                Toggle(isOn: Binding(
                    get: { model.formatDateEnabled },
                    set: { v in Task { await model.setSetting(key: Setting.formatDateEnabledKey, value: v) } }
                )) {
                    VStack(alignment: .leading) {
                        Text("{{today}} or {{format_date}}")
                            .font(.body.monospaced())
                        Text("Replaced with the current workday name (e.g. Friday).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("Accepts an optional strftime format: {{today('%Y-%m-%d')}}.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: Binding(
                    get: { model.yesterdayEnabled },
                    set: { v in Task { await model.setSetting(key: Setting.yesterdayEnabledKey, value: v) } }
                )) {
                    VStack(alignment: .leading) {
                        Text("{{previous}} or {{yesterday}}")
                            .font(.body.monospaced())
                        Text("Replaced with the previous workday name (e.g. Friday).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("Accepts an optional strftime format: {{previous('%Y-%m-%d')}}.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }



                Toggle(isOn: Binding(
                    get: { model.emojiOfDayEnabled },
                    set: { v in Task { await model.setSetting(key: Setting.emojiOfDayEnabledKey, value: v) } }
                )) {
                    VStack(alignment: .leading) {
                        Text("{{emoji_of_day}}")
                            .font(.body.monospaced())
                        Text("Replaced with a consistent emoji for today's date — changes each day, the same for everyone.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: Binding(
                    get: { model.entryDateEnabled },
                    set: { v in Task { await model.setSetting(key: Setting.entryDateEnabledKey, value: v) } }
                )) {
                    VStack(alignment: .leading) {
                        Text("{{entry_date}}")
                            .font(.body.monospaced())
                        Text("Replaced with the entry's own date (e.g. 2025-06-02).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("Accepts an optional strftime format: {{entry_date('%A')}}.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Built-in Text Replacements")
            } footer: {
                Text("API-driven replacements like {{dad_joke}}, {{fun_fact}} and {{affirmation}} are plugins now. Manage them in the Plugins tab.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}
