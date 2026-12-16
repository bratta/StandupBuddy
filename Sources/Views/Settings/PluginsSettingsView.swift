import AppKit
import SwiftUI

struct PluginsSettingsView: View {
    @Environment(AppModel.self) private var model

    @State private var testResults: [String: TestResult] = [:]
    @State private var expanded: Set<String> = []
    @State private var secretsPlugin: LoadedPlugin?
    @State private var showNewPlugin = false
    @State private var newTag = ""
    @State private var showRestoreConfirm = false
    @State private var actionError: String?

    enum TestResult {
        case running
        case success(String)
        case failure(String)
    }

    private var store: PluginStore { model.pluginStore }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    if store.plugins.isEmpty {
                        Text(store.pluginsFolderURL == nil
                             ? "Choose a data folder to use plugins."
                             : "No plugins yet. Use New Plugin… to create one, or Restore Defaults.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(store.plugins) { plugin in
                        row(plugin)
                    }
                } header: {
                    Text("API Plugins")
                } footer: {
                    Text("Each plugin is a JSON file in the plugins folder of your data folder. Edit them in any text editor, then press Reload.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let error = store.lastError ?? actionError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Button("Reveal in Finder", systemImage: "folder") { revealFolder() }
                    .disabled(store.pluginsFolderURL == nil)
                Button("Reload", systemImage: "arrow.clockwise") { Task { await model.reloadPlugins() } }
                Spacer()
                Button("Restore Defaults…") { showRestoreConfirm = true }
                    .disabled(store.pluginsFolderURL == nil)
                Button("New Plugin…", systemImage: "plus") {
                    newTag = ""
                    showNewPlugin = true
                }
                .disabled(store.pluginsFolderURL == nil)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
        }
        .task { await model.reloadPlugins() }
        .sheet(item: $secretsPlugin) { plugin in
            PluginSecretsSheet(plugin: plugin) {
                Task { await model.reloadPlugins() }
            }
        }
        .alert("New Plugin", isPresented: $showNewPlugin) {
            TextField("tag, e.g. cat_fact", text: $newTag)
            Button("Cancel", role: .cancel) {}
            Button("Create") { createPlugin() }
        } message: {
            Text("Creates a starter JSON file for {{tag}} in the plugins folder and shows it in Finder.")
        }
        .alert("Restore Default Plugins?", isPresented: $showRestoreConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Restore", role: .destructive) { restoreDefaults() }
        } message: {
            Text("This overwrites dad_joke.json, fun_fact.json and affirmation.json with the versions that ship with StandupBuddy. Your other plugins aren't touched.")
        }
    }

    // MARK: - Row

    @ViewBuilder
    private func row(_ plugin: LoadedPlugin) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                Toggle(isOn: Binding(
                    get: { plugin.enabled && plugin.isUsable },
                    set: { v in Task { await store.setEnabled(plugin.id, v) } }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(plugin.definition?.token ?? "\(plugin.id).json")
                                .font(.body.monospaced())
                            statusBadge(plugin)
                        }
                        Text(subtitle(plugin))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(!plugin.isUsable)
            }

            HStack(spacing: 8) {
                if !plugin.issues.isEmpty {
                    Button(expanded.contains(plugin.id) ? "Hide Issues" : "Show \(plugin.issues.count) Issue\(plugin.issues.count == 1 ? "" : "s")") {
                        if expanded.contains(plugin.id) { expanded.remove(plugin.id) } else { expanded.insert(plugin.id) }
                    }
                }
                if let def = plugin.definition, !def.secretSpecs.isEmpty {
                    Button("Set API Key…") { secretsPlugin = plugin }
                }
                Button("Test") { test(plugin) }
                    .disabled(plugin.hasErrors || plugin.definition == nil || !plugin.missingSecrets.isEmpty)
                Button("Show File") { NSWorkspace.shared.activateFileViewerSelecting([plugin.fileURL]) }
                    .disabled(plugin.notDownloaded)
            }
            .buttonStyle(.link)
            .font(.caption)

            if expanded.contains(plugin.id) {
                ForEach(plugin.issues) { issue in
                    Label(issue.message, systemImage: issue.severity == .error ? "xmark.octagon" : "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(issue.severity == .error ? .red : .orange)
                }
            }

            switch testResults[plugin.id] {
            case .running:
                ProgressView().controlSize(.small)
            case .success(let text):
                Text(text)
                    .font(.caption)
                    .textSelection(.enabled)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            case .failure(let message):
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            case nil:
                EmptyView()
            }
        }
        .padding(.vertical, 2)
    }

    private func subtitle(_ plugin: LoadedPlugin) -> String {
        guard let def = plugin.definition else { return plugin.fileURL.lastPathComponent }
        let parts = [def.name, def.description, def.host].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func statusBadge(_ plugin: LoadedPlugin) -> some View {
        let (label, color): (String, Color) = switch plugin.status {
        case .ok: ("OK", .green)
        case .warning: ("Warning", .orange)
        case .error: ("Error", .red)
        case .needsSetup: ("Needs setup", .blue)
        case .notDownloaded: ("Not downloaded", .gray)
        }
        Text(label)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .foregroundStyle(color)
            .background(color.opacity(0.15), in: Capsule())
    }

    // MARK: - Actions

    private func test(_ plugin: LoadedPlugin) {
        testResults[plugin.id] = .running
        Task {
            do {
                let text = try await store.test(plugin.id)
                testResults[plugin.id] = .success(text)
            } catch {
                testResults[plugin.id] = .failure(error.localizedDescription)
            }
        }
    }

    private func revealFolder() {
        guard let url = store.pluginsFolderURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func createPlugin() {
        actionError = nil
        do {
            let url = try store.createPlugin(tag: newTag)
            Task { await model.reloadPlugins() }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func restoreDefaults() {
        actionError = nil
        Task {
            do {
                try await store.restoreDefaults()
            } catch {
                actionError = "Couldn't restore defaults: \(error.localizedDescription)"
            }
        }
    }
}

// MARK: - Secrets sheet

private struct PluginSecretsSheet: View {
    let plugin: LoadedPlugin
    let onSave: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: String] = [:]
    @State private var error: String?

    private var specs: [PluginSecretSpec] { plugin.definition?.secretSpecs ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("API Keys for \(plugin.displayName)").font(.headline)
            Text("Stored in your Keychain on this Mac. They're never written to the plugin file.")
                .font(.caption)
                .foregroundStyle(.secondary)
            ForEach(specs, id: \.name) { spec in
                VStack(alignment: .leading, spacing: 4) {
                    Text(spec.displayLabel)
                    SecureField(spec.name, text: Binding(
                        get: { values[spec.name] ?? "" },
                        set: { values[spec.name] = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                    if let help = spec.help {
                        Text(help).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear {
            for spec in specs {
                values[spec.name] = PluginSecretsStore.load(pluginID: plugin.id, name: spec.name) ?? ""
            }
        }
    }

    private func save() {
        do {
            for spec in specs {
                try PluginSecretsStore.save(pluginID: plugin.id, name: spec.name, value: values[spec.name] ?? "")
            }
            onSave()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
