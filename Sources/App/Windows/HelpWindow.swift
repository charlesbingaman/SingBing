import Commands
import SwiftUI

/// The manual and the list of all keys. The keys shown are the ones in use now, also after they were changed.
struct HelpWindow: View {
    /// What `helpTopic` holds for the list of all keys, instead of the id of a topic.
    static let allKeys = "allKeys"
    static let errorLog = "errorLog"

    @Environment(AppModel.self) private var app
    /// Kept in the user defaults, so that a command can choose what the window opens with.
    @AppStorage("helpTopic") private var chosen = Manual.topics[0].id
    @State private var text = ""
    @FocusState private var isTyping: Bool

    private var typed: String { text.trimmingCharacters(in: .whitespaces) }
    private var topics: [Manual.Topic] { typed.isEmpty ? Manual.topics : Manual.topics(matching: text) }
    private var commands: [AppCommand] {
        guard !typed.isEmpty else { return AppCommand.allCases }
        return AppCommand.allCases.filter {
            [$0.title, $0.searchWords, $0.explanation, app.key(of: $0)?.symbol ?? ""].contains { $0.localizedStandardContains(typed) }
        }
    }
    /// The chosen page if the search still shows it, otherwise the first that it found.
    private var shown: String {
        if topics.contains(where: { $0.id == chosen }) || chosen == Self.errorLog && hasLog || chosen == Self.allKeys && !commands.isEmpty { return chosen }
        return topics.first?.id ?? Self.allKeys
    }

    private var hasLog: Bool { typed.isEmpty || [AppCommand.errorLog.title, AppCommand.errorLog.searchWords].contains { $0.localizedStandardContains(typed) } }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: DS.Space.m) {
                TextField("Search the manual", text: $text, prompt: Text("Search the manual").foregroundStyle(DS.Ink.tertiary))
                    .focused($isTyping).ownField($text, focus: $isTyping, symbol: "magnifyingglass", font: DS.Font.strong).padding(.horizontal, DS.Space.xs)
                SideList(name: "Topics", groups: groups, chosen: Binding { shown } set: { chosen = $0 })
            }
            .padding(.leading, DS.Space.s).padding(.top, WindowSize.top).padding(.bottom, DS.Space.s).frame(width: WindowSize.sideWide)
            page.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ownWindow(.help)
        .navigationTitle("SingBing Help")
        .frame(minWidth: WindowSize.helpLeast.width, minHeight: WindowSize.helpLeast.height)
    }

    private var groups: [(title: String?, items: [SideItem<String>])] {
        var all: [(title: String?, items: [SideItem<String>])] = []
        if !topics.isEmpty { all.append(("Manual", topics.map { SideItem(id: $0.id, title: $0.title, symbol: $0.symbol) })) }
        if !commands.isEmpty { all.append(("Keyboard", [SideItem(id: Self.allKeys, title: "All Keyboard Shortcuts", symbol: "command")])) }
        if hasLog { all.append(("Support", [SideItem(id: Self.errorLog, title: "Error Log", symbol: "stethoscope")])) }
        return all
    }

    @ViewBuilder private var page: some View {
        if topics.isEmpty, commands.isEmpty {
            VStack(spacing: DS.Space.m) {
                Text("Nothing found for “\(typed)”").font(DS.Font.strong).foregroundStyle(DS.Ink.primary).lineLimit(2)
                Text("Try another word, such as “queue” or “volume”.").font(DS.Font.small).foregroundStyle(DS.Ink.tertiary)
                ActionButton(title: "Clear search") { text = ""; isTyping = true }.padding(.top, DS.Space.xs)
            }
            .multilineTextAlignment(.center).padding(DS.Space.xl)
        } else if shown == Self.errorLog {
            ErrorLogPage(log: app.errors)
        } else if let topic = topics.first(where: { $0.id == shown }) {
            TopicPage(topic: topic).id(topic.id)
        } else {
            WindowPage(title: "Keyboard shortcuts") {
                ForEach(CommandMenu.allCases, id: \.self) { menu in
                    let here = commands.filter { $0.menu == menu }
                    if !here.isEmpty { WindowCard(title: menu.rawValue) { ForEach(here) { CommandRow(command: $0) } } }
                }
                Text("Keys can be changed in Settings, under Shortcuts.").font(DS.Font.small).foregroundStyle(DS.Ink.tertiary).padding(.horizontal, DS.Space.n)
            }
        }
    }
}

private struct TopicPage: View {
    let topic: Manual.Topic
    var body: some View {
        WindowPage(title: topic.title) {
            VStack(alignment: .leading, spacing: DS.Space.n) {
                ForEach(topic.paragraphs, id: \.self) { Text($0).font(DS.Font.body).lineSpacing(5).foregroundStyle(DS.Ink.primary).fixedSize(horizontal: false, vertical: true) }
            }
            .textSelection(.enabled).frame(maxWidth: WindowSize.text, alignment: .leading).padding(.horizontal, DS.Space.n)
            if !topic.commands.isEmpty { WindowCard { ForEach(topic.commands) { CommandRow(command: $0) } } }
        }
    }
}

private struct ErrorLogPage: View {
    let log: ErrorLog
    var body: some View {
        WindowPage(title: "Error log") {
            HStack(spacing: DS.Space.s) {
                ActionButton(title: "Copy All", symbol: "doc.on.doc", isMain: true, done: "Copied") { log.copy() }.disabled(log.entries.isEmpty)
                ActionButton(title: "Clear", isQuiet: true) { log.clear() }.disabled(log.entries.isEmpty)
            }.padding(.horizontal, DS.Space.n)
            if log.entries.isEmpty {
                Text("Nothing has gone wrong.").font(DS.Font.body).foregroundStyle(DS.Ink.secondary).padding(.horizontal, DS.Space.n)
            } else {
                WindowCard {
                    ForEach(log.entries) { one in
                        VStack(alignment: .leading, spacing: DS.Space.xs) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(one.title.prefix(1).uppercased() + one.title.dropFirst()).font(DS.Font.strong).foregroundStyle(DS.Ink.primary)
                                if one.count > 1 { Text("\(one.count) times").font(DS.Font.small).foregroundStyle(DS.Ink.tertiary) }
                                Spacer(minLength: DS.Space.s)
                                Text(one.date, format: .dateTime.day().month().hour().minute()).font(DS.Font.number).foregroundStyle(DS.Ink.tertiary)
                            }
                            Text(one.details).font(DS.Font.small).foregroundStyle(DS.Ink.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }.padding(.horizontal, DS.Space.n).padding(.vertical, DS.Space.s)
                    }
                }
            }
            Text("The log stays on this Mac, and nothing is sent anywhere. It doesn't hold the names of your songs.").font(DS.Font.small).foregroundStyle(DS.Ink.tertiary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, DS.Space.n)
        }
    }
}

private struct CommandRow: View {
    @Environment(AppModel.self) private var app
    let command: AppCommand
    var body: some View {
        WindowRow(title: command.title, detail: command.explanation) {
            if let key = app.key(of: command) { KeyHint(key: key) } else { Text("No key").font(DS.Font.small).foregroundStyle(DS.Ink.tertiary).fixedSize() }
        }
        .accessibilityElement(children: .combine)
    }
}

private extension Manual.Topic {
    var symbol: String {
        switch id {
        case "start": "folder"
        case "search": "magnifyingglass"
        case "pages": "square.grid.2x2"
        case "origin": "line.3.horizontal.decrease"
        case "playing": "play"
        case "volume": "speaker.wave.2"
        case "queue": "list.bullet"
        case "order": "shuffle"
        case "stopping": "moon"
        case "lists": "music.note.list"
        case "import": "square.and.arrow.down"
        case "layouts": "rectangle.3.group"
        case "color": "paintbrush.pointed"
        case "visualizer": "waveform"
        case "karaoke": "music.microphone"
        case "inside": "circle.grid.cross"
        case "strip": "rectangle.bottomthird.inset.filled"
        case "window": "pip"
        case "keys": "keyboard"
        case "problems": "lifepreserver"
        default: "book"
        }
    }
}
