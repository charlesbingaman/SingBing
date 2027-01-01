import Commands
import SwiftUI

/// The manual and the list of all keys. The keys shown are the ones in use now, also after they were changed.
struct HelpWindow: View {
    /// What `helpTopic` holds for the list of all keys, instead of the id of a topic.
    static let allKeys = "allKeys"

    @Environment(AppModel.self) private var app
    /// Kept in the user defaults, so that a command can choose what the window opens with.
    @AppStorage("helpTopic") private var chosen = Manual.topics[0].id
    @State private var text = ""

    private var isSearching: Bool { !text.trimmingCharacters(in: .whitespaces).isEmpty }
    private var topics: [Manual.Topic] { isSearching ? Manual.topics(matching: text) : Manual.topics }
    private var commands: [AppCommand] {
        let typed = text.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return AppCommand.allCases }
        return AppCommand.allCases.filter {
            [$0.title, $0.searchWords, $0.explanation, app.settings.choices.key(for: $0)?.symbol ?? ""].contains { $0.localizedStandardContains(typed) }
        }
    }
    /// The chosen page if the search still shows it, otherwise the first that it found.
    private var shown: String {
        if topics.contains(where: { $0.id == chosen }) || chosen == Self.allKeys && !commands.isEmpty { return chosen }
        return topics.first?.id ?? Self.allKeys
    }

    var body: some View {
        NavigationSplitView {
            List(selection: Binding { shown } set: { if let new = $0 { chosen = new } }) {
                SwiftUI.Section("Manual") { ForEach(topics) { Text($0.title).tag($0.id) } }
                if !commands.isEmpty {
                    SwiftUI.Section("Keyboard") { Label("All Keyboard Shortcuts", systemImage: "command").tag(Self.allKeys) }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 320)
        } detail: {
            if topics.isEmpty, commands.isEmpty {
                ContentUnavailableView.search(text: text)
            } else if let topic = topics.first(where: { $0.id == shown }) {
                TopicPage(topic: topic).id(topic.id)
            } else {
                KeysPage(commands: commands)
            }
        }
        .searchable(text: $text, placement: .sidebar, prompt: "Search the manual")
        .navigationTitle("SingBing Help")
        .frame(minWidth: 680, minHeight: 460)
        .tint(app.now.scheme.accentColor)
    }
}

private struct TopicPage: View {
    let topic: Manual.Topic
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.n) {
                Text(topic.title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                ForEach(topic.paragraphs, id: \.self) { Text($0).font(.title3).lineSpacing(3) }
                if !topic.commands.isEmpty {
                    Divider().padding(.vertical, DS.Space.s)
                    VStack(alignment: .leading, spacing: DS.Space.m) { ForEach(topic.commands) { CommandRow(command: $0) } }
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: 640, alignment: .leading)
            .padding(DS.Space.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct KeysPage: View {
    let commands: [AppCommand]
    var body: some View {
        Form {
            ForEach(CommandMenu.allCases, id: \.self) { menu in
                let here = commands.filter { $0.menu == menu }
                if !here.isEmpty { SwiftUI.Section(menu.rawValue) { ForEach(here) { CommandRow(command: $0) } } }
            }
            SwiftUI.Section {} footer: { Text("Keys can be changed in Settings, under Shortcuts.") }
        }
        .formStyle(.grouped)
    }
}

private struct CommandRow: View {
    @Environment(AppModel.self) private var app
    let command: AppCommand
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: DS.Space.xs / 2) {
                Text(command.title)
                Text(command.explanation).font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: DS.Space.n)
            Text(app.settings.choices.key(for: command)?.symbol ?? "No key").monospacedDigit().foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
