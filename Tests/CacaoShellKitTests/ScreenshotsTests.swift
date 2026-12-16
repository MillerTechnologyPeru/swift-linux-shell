//
//  ScreenshotsTests.swift
//  CacaoShellKitTests
//

import Foundation
import Testing
@testable import CacaoShellKit

@Suite struct ScreenshotsTests {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))!
    }

    @Test func namesByWhenTheyWereTaken() {
        let taken = date(2026, 12, 15, 18, 40, 12)
        #expect(Screenshots.name(at: taken, calendar: calendar) == "Screenshot 2026-12-15 at 18.40.12")
        #expect(Screenshots.name(at: taken, screen: 2, calendar: calendar) == "Screenshot 2026-12-15 at 18.40.12 (2)")
        #expect(Screenshots.name(at: date(2027, 1, 2, 3, 4, 5), calendar: calendar) == "Screenshot 2027-01-02 at 03.04.05")
    }

    @Test func readsThePicturesFolder() {
        let home = URL(fileURLWithPath: "/home/someone", isDirectory: true)
        let text = """
        # written by xdg-user-dirs-update
        XDG_DESKTOP_DIR="$HOME/Desktop"
        XDG_PICTURES_DIR="$HOME/Images"
        """
        #expect(Screenshots.userDirectory("XDG_PICTURES_DIR", in: text, home: home) == "/home/someone/Images")
        #expect(Screenshots.userDirectory("XDG_PICTURES_DIR", in: "XDG_PICTURES_DIR=\"/data/pics\"", home: home) == "/data/pics")
        // The home folder itself turns it off.
        #expect(Screenshots.userDirectory("XDG_PICTURES_DIR", in: "XDG_PICTURES_DIR=\"$HOME/\"", home: home) == nil)
        #expect(Screenshots.userDirectory("XDG_PICTURES_DIR", in: "#XDG_PICTURES_DIR=\"$HOME/x\"", home: home) == nil)
        #expect(Screenshots.userDirectory("XDG_MUSIC_DIR", in: text, home: home) == nil)
    }

    @Test func savesInScreenshotsInPictures() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let environment = ["HOME": home.path]
        #expect(Screenshots.folder(environment: environment).path == home.path + "/Pictures/Screenshots")

        let configuration = home.appendingPathComponent(".config", isDirectory: true)
        try FileManager.default.createDirectory(at: configuration, withIntermediateDirectories: true)
        try Data("XDG_PICTURES_DIR=\"$HOME/Images\"\n".utf8).write(to: configuration.appendingPathComponent("user-dirs.dirs"))
        #expect(Screenshots.folder(environment: environment).path == home.path + "/Images/Screenshots")
    }

    @Test func numbersNamesThatAreTaken() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = Screenshots.newFile(named: "Shot", extension: "png", in: folder)
        #expect(first.lastPathComponent == "Shot.png")
        try Data().write(to: first)
        let second = Screenshots.newFile(named: "Shot", extension: "png", in: folder)
        #expect(second.lastPathComponent == "Shot 2.png")
        try Data().write(to: second)
        #expect(Screenshots.newFile(named: "Shot", extension: "png", in: folder).lastPathComponent == "Shot 3.png")
    }

    @Test func coversAreasWithWholePixels() {
        typealias Rect = Screenshots.PixelRect
        // At one pixel a point.
        #expect(Screenshots.pixels(covering: (10, 20, 30, 40), scale: 1, pictureWidth: 100, pictureHeight: 100)
            == Rect(x: 10, y: 20, width: 30, height: 40))
        // Dragged up and to the left.
        #expect(Screenshots.pixels(covering: (40, 60, -30, -40), scale: 1, pictureWidth: 100, pictureHeight: 100)
            == Rect(x: 10, y: 20, width: 30, height: 40))
        // At two, and rounded out.
        #expect(Screenshots.pixels(covering: (1.25, 1.75, 2.5, 1), scale: 2, pictureWidth: 100, pictureHeight: 100)
            == Rect(x: 2, y: 3, width: 6, height: 3))
        // Only what's in the picture.
        #expect(Screenshots.pixels(covering: (-10, 90, 30, 30), scale: 1, pictureWidth: 100, pictureHeight: 100)
            == Rect(x: 0, y: 90, width: 20, height: 10))
        #expect(Screenshots.pixels(covering: (200, 200, 10, 10), scale: 1, pictureWidth: 100, pictureHeight: 100) == nil)
        #expect(Screenshots.pixels(covering: (10, 10, 0, 0), scale: 1, pictureWidth: 100, pictureHeight: 100) == nil)
    }

    @Test func crops() {
        // 3 by 2, each pixel's bytes its number.
        let pixels = Data((0 ..< 6).flatMap { Array(repeating: UInt8($0), count: 4) })
        let cropped = Screenshots.crop(pixels, width: 3, height: 2, to: .init(x: 1, y: 0, width: 2, height: 2))
        #expect(Array(cropped) == [1, 1, 1, 1, 2, 2, 2, 2, 4, 4, 4, 4, 5, 5, 5, 5])
    }
}
