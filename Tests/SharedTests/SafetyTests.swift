import CoreGraphics
import Foundation
import ImageIO
import Shared
import Testing
import TestSupport
import UniformTypeIdentifiers

@Suite struct SafetyTests {
    @Test func textIsCleaned() {
        #expect(SafeText.line("  So\u{0} \n\tfar\u{202E}gnp.\u{2028}x ") == "So fargnp. x")
        #expect(SafeText.line("\u{0}\u{7}\n ") == nil)
        #expect(SafeText.line(String(repeating: "a", count: 9_999))?.count == 500)
        #expect(SafeText.line("👩‍🎤 Hōkūleʻa عمر") == "👩‍🎤 Hōkūleʻa عمر")
        #expect(SafeText.block("a\r\nb\rc\u{2029}\u{0}d") == "a\nb\nc\nd")
        // One letter with a pile of marks is no way around the limit.
        #expect((SafeText.line("a" + String(repeating: "\u{301}", count: 100_000), limit: 10) ?? "").unicodeScalars.count <= 80)
    }

    @Test func filesHaveALimit() throws {
        let file = try Songs.folder().appending(path: "a")
        try Data(count: 1000).write(to: file)
        #expect(try SafeFile.read(file, limit: 1000).count == 1000)
        #expect(try SafeFile.read(file, limit: .max).count == 1000)
        #expect(throws: SafeFileError.tooLarge) { try SafeFile.read(file, limit: 999) }
    }

    @Test(.timeLimit(.minutes(1))) func onlyOrdinaryFilesInTheFolder() throws {
        let (folder, other) = (try Songs.folder(), try Songs.folder())
        try Data([1]).write(to: other.appending(path: "b"))
        try Data([1]).write(to: folder.appending(path: "a"))
        try FileManager.default.createSymbolicLink(at: folder.appending(path: "link"), withDestinationURL: other.appending(path: "b"))
        try FileManager.default.createSymbolicLink(at: folder.appending(path: "out"), withDestinationURL: other)
        #expect(mkfifo(folder.appending(path: "pipe").path, 0o600) == 0)
        #expect(try SafeFile.read(folder.appending(path: "a"), limit: 9, within: folder) == Data([1]))
        for name in ["link", "pipe", "", "gone", "out/b"] { #expect(throws: SafeFileError.self) { try SafeFile.read(folder.appending(path: name), limit: 9, within: folder) } }
        #expect(throws: SafeFileError.outsideFolder) { try SafeFile.read(folder.appending(path: "out/b"), limit: 9, within: folder) }
    }

    @Test func insideFollowsLinksAndCapitals() throws {
        let (folder, other) = (try Songs.folder(), try Songs.folder())
        try FileManager.default.createDirectory(at: folder.appending(path: "Sub"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: folder.appending(path: "out"), withDestinationURL: other)
        try FileManager.default.createSymbolicLink(at: other.appending(path: "in"), withDestinationURL: folder)
        #expect(SafeFile.isInside(folder, folder) && SafeFile.isInside(folder.appending(path: "Sub/new/file"), folder))
        #expect(SafeFile.isInside(other.appending(path: "in/new"), folder))
        #expect(!SafeFile.isInside(folder.appending(path: "out/new"), folder))
        #expect(!SafeFile.isInside(URL(filePath: folder.path + "-2/a"), folder))
        #expect(SafeFile.isInside(URL(filePath: folder.path.replacing("SingBing-", with: "SINGBING-")).appending(path: "sub/x"), folder))
        #expect(SafeFile.isInside(folder.appending(path: "sub/x"), folder.appending(path: "SUB")))
    }

    @Test(arguments: [UTType.jpeg, .png, .heic]) func ordinaryCoversPass(_ type: UTType) throws {
        let data = try picture(type, 300, 200)
        #expect(try ArtworkCheck.facts(data) == ArtworkFacts(type: type, width: 300, height: 200))
        let small = try ArtworkCheck.image(data, side: 30)
        #expect((small.width, small.height) == (30, 20))
    }

    @Test func badCoversAreRefused() throws {
        #expect(throws: ArtworkError.unknownFormat) { try ArtworkCheck.facts(Data("<svg xmlns='x'><script/></svg>".utf8)) }
        #expect(throws: ArtworkError.unknownFormat) { try ArtworkCheck.facts(Data("%PDF-1.7 something".utf8)) }
        #expect(throws: ArtworkError.unknownFormat) { try ArtworkCheck.facts(Data()) }
        #expect(throws: ArtworkError.damaged) { try ArtworkCheck.facts(Data([0xFF, 0xD8, 0xFF] + [UInt8](repeating: 7, count: 500))) }
        #expect(throws: ArtworkError.tooLarge) { try ArtworkCheck.facts(Data(count: ArtworkCheck.maxBytes + 1)) }
        // A tiny file that says it is enormous. The size is at bytes 16 to 23 of a PNG.
        var bomb = try picture(.png, 8, 8)
        bomb.replaceSubrange(16..<24, with: [0, 0, 0xEA, 0x60, 0, 0, 0xEA, 0x60])
        #expect(throws: ArtworkError.self) { try ArtworkCheck.image(bomb, side: 30) }
    }

    /// Any damage ends in an error or a picture, never in a crash.
    @Test func damagedCoversNeverCrash() throws {
        var random = SystemRandomNumberGenerator()
        for type in [UTType.jpeg, .png, .heic] {
            let good = try picture(type, 64, 64)
            for _ in 0..<150 {
                var bad = good
                for _ in 0..<8 { bad[Int.random(in: 0..<bad.count, using: &random)] = .random(in: 0...255, using: &random) }
                _ = try? ArtworkCheck.image(bad.prefix(Int.random(in: 1...bad.count, using: &random)), side: 32)
            }
        }
    }

    private func picture(_ type: UTType, _ width: Int, _ height: Int) throws -> Data {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 0.8, green: 0.3, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
