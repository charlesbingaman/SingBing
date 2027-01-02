// swift-tools-version: 6.2
import PackageDescription

// The app and its modules. No outside dependencies. Modules may depend on Shared, never on each other:
// the app puts them together.
// "AppSecurity", because a module called Security would hide Apple's framework.
let all = ["MusicLibrary", "Playback", "Analysis", "AppSecurity", "SongInfo", "SongParts", "LivingColor", "Commands", "Link"]
// ./test.sh Playback builds Shared and Playback only, so unfinished work in another module doesn't stop it.
let modules = Context.environment["SINGBING_ONLY"].map { only in all.filter { $0 == only } } ?? all
let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]

let package = Package(
    name: "SingBing",
    platforms: [.macOS("27.0")],
    products: [.library(name: "SingBingBackend", targets: ["Shared"] + modules)],
    targets: [
        .target(name: "Shared", swiftSettings: strict),
        // Generated songs with tags and covers, for tests and demos only.
        .target(name: "TestSupport", dependencies: ["Shared"], swiftSettings: strict),
        .testTarget(name: "SharedTests", dependencies: ["Shared", "TestSupport"], swiftSettings: strict),
    ] + modules.flatMap { name -> [Target] in [
        .target(name: name, dependencies: ["Shared"], swiftSettings: strict),
        .testTarget(name: name + "Tests", dependencies: [.byName(name: name), "Shared", "TestSupport"], swiftSettings: strict),
    ] } + (modules == all ? [
        // The app. scripts/make-app.sh puts it in its bundle, with the helper beside it.
        .executableTarget(name: "SingBing", dependencies: ["Shared"] + all.map { .byName(name: $0) }, path: "Sources/App", swiftSettings: strict),
        // The XPC service that measures songs, apart from the player, because Apple's analysis can crash.
        .executableTarget(name: "Measurer", dependencies: ["Shared", "Analysis"], swiftSettings: strict),
        .testTarget(name: "AppTests", dependencies: ["SingBing", "Shared"] + all.map { .byName(name: $0) }, swiftSettings: strict),
        .testTarget(name: "TogetherTests", dependencies: ["Shared", "TestSupport"] + all.map { .byName(name: $0) }, swiftSettings: strict),
    ] : []),
    swiftLanguageModes: [.v6]
)
