//
//  NightLight.swift
//  CacaoShellKit
//

import Foundation

/// Warms the screens' colors in the evening: when, and to what.
///
/// It's kept under GNOME's names, with GNOME's defaults.
public struct NightLight: Equatable, Sendable {

    public var isOn: Bool

    /// How warm the screens are, in kelvin: 6500 is as they are, and less
    /// is warmer.
    public var temperature: Double

    /// Whether it's from sunset to sunrise.
    public var isAutomatic: Bool

    /// When it starts and ends otherwise, in hours since midnight.
    public var start: Double

    public var end: Double

    public init(isOn: Bool = false, temperature: Double = 2700, isAutomatic: Bool = true, start: Double = 20, end: Double = 6) {
        self.isOn = isOn
        self.temperature = temperature
        self.isAutomatic = isAutomatic
        self.start = start
        self.end = end
    }

    public init(_ options: DesktopOptions) {
        self.init(
            isOn: options[.nightLight],
            temperature: min(max(Double(options[.nightLightTemperature]), 1000), Self.daylight),
            isAutomatic: options[.nightLightFollowsSun],
            start: options[.nightLightStart],
            end: options[.nightLightEnd]
        )
    }

    /// The namespace its settings are in.
    public static let namespace = "org.gnome.settings-daemon.plugins.color"

    /// The temperature of a screen left as it is.
    public static let daylight = 6500.0

    /// How long it takes to come on and to go, in hours.
    static let fade = 0.5

    // MARK: When

    /// How far it's on at a time, from 0 to 1, for someone at a place.
    public func strength(at date: Date, in timeZone: TimeZone, place: Place? = nil) -> Double {
        guard isOn else { return 0 }
        let hour = Self.hour(of: date, in: timeZone)
        guard isAutomatic else {
            return Self.strength(at: hour, from: start, to: end)
        }
        switch (place ?? Place(timeZone)).sun(on: date, in: timeZone) {
        case let .rises(sunrise, sets: sunset): return Self.strength(at: hour, from: sunset, to: sunrise)
        case .staysUp: return 0
        case .staysDown: return 1
        }
    }

    /// The temperature to show then.
    public func temperature(at date: Date, in timeZone: TimeZone, place: Place? = nil) -> Double {
        Self.daylight + (temperature - Self.daylight) * strength(at: date, in: timeZone, place: place)
    }

    static func strength(at hour: Double, from start: Double, to end: Double) -> Double {
        let length = wrapped(end - start)
        let since = wrapped(hour - start)
        guard since < length else { return 0 }
        return min(1, since / fade, (length - since) / fade)
    }

    /// Hours within a day.
    private static func wrapped(_ hours: Double) -> Double {
        let rest = hours.truncatingRemainder(dividingBy: 24)
        return rest < 0 ? rest + 24 : rest
    }

    private static func hour(of date: Date, in timeZone: TimeZone) -> Double {
        wrapped((date.timeIntervalSince1970 + Double(timeZone.secondsFromGMT(for: date))) / 3600)
    }

    // MARK: To what

    /// How much of red, green and blue shows a white of a temperature,
    /// from 0 to 1 and all 1 for daylight: the color of something that
    /// glows at it.
    public static func tint(_ temperature: Double) -> (red: Double, green: Double, blue: Double) {
        guard temperature < daylight else { return (1, 1, 1) }
        let color = glow(temperature)
        let white = glow(daylight)
        return (min(1, color.red / white.red), min(1, color.green / white.green), min(1, color.blue / white.blue))
    }

    /// The color of something that glows at a temperature up to 6600 K, a
    /// curve fitted to what's been measured.
    private static func glow(_ temperature: Double) -> (red: Double, green: Double, blue: Double) {
        let hundreds = temperature / 100
        let green = 99.4708025861 * log(hundreds) - 161.1195681661
        let blue = hundreds <= 19 ? 0 : 138.5177312231 * log(hundreds - 10) - 305.0447927307
        return (1, min(max(green / 255, 0), 1), min(max(blue / 255, 0), 1))
    }
}

// MARK: - Where the sun is

public extension NightLight {

    /// Somewhere on Earth, for when the sun is up there.
    struct Place: Equatable, Sendable {

        /// Degrees north of the equator, and east of Greenwich.
        public var latitude: Double

        public var longitude: Double

        public init(latitude: Double, longitude: Double) {
            self.latitude = latitude
            self.longitude = longitude
        }

        /// What the sun does in a day, in hours since midnight there.
        public enum Sun: Equatable, Sendable {
            case rises(Double, sets: Double)
            case staysUp
            case staysDown
        }

        /// The city a time zone is named for, such as `Europe/Madrid`,
        /// which is near enough for the sun and asks nobody where they
        /// are. For a zone without one, it's on the equator, where the
        /// zone's noon is.
        public init(_ timeZone: TimeZone, zones: [String] = Place.zoneFiles) {
            for file in zones {
                guard let table = try? String(contentsOfFile: file, encoding: .utf8),
                      let place = Place(timeZone.identifier, in: table)
                else { continue }
                self = place
                return
            }
            self.init(latitude: 0, longitude: Double(timeZone.secondsFromGMT()) / 240)
        }

        /// The time zone database's lists of zones and where they are.
        public static let zoneFiles = ["/usr/share/zoneinfo/zone.tab", "/usr/share/zoneinfo/zone1970.tab"]

        /// The place of a zone in such a list.
        init?(_ zone: String, in table: String) {
            for line in table.split(separator: "\n") where !line.hasPrefix("#") {
                let fields = line.split(separator: "\t")
                guard fields.count >= 3, fields[2] == zone else { continue }
                // Such as `+4024-00341` or `-0333+0360000`: degrees, minutes
                // and perhaps seconds.
                let text = fields[1]
                guard let split = text.dropFirst().firstIndex(where: { $0 == "+" || $0 == "-" }),
                      let latitude = Self.degrees(text[..<split], digits: 2),
                      let longitude = Self.degrees(text[split...], digits: 3)
                else { return nil }
                self.init(latitude: latitude, longitude: longitude)
                return
            }
            return nil
        }

        private static func degrees(_ text: Substring, digits: Int) -> Double? {
            let number = text.dropFirst()
            guard number.count >= digits + 2, let degrees = Double(number.prefix(digits)),
                  let minutes = Double(number.dropFirst(digits).prefix(2))
            else { return nil }
            let seconds = Double(number.dropFirst(digits + 2)) ?? 0
            return (degrees + minutes / 60 + seconds / 3600) * (text.hasPrefix("-") ? -1 : 1)
        }

        /// When the sun rises and sets on a date, to a few minutes.
        public func sun(on date: Date, in timeZone: TimeZone) -> Sun {
            let offset = Double(timeZone.secondsFromGMT(for: date))
            let days = ((date.timeIntervalSince1970 + offset) / 86400).rounded(.down)
            // The time of year as an angle, from the first of January 1970.
            let year = 2 * Double.pi * (days.truncatingRemainder(dividingBy: 365.2425)) / 365.2425
            let equationOfTime = 229.18 * (0.000075 + 0.001868 * cos(year) - 0.032077 * sin(year)
                - 0.014615 * cos(2 * year) - 0.040849 * sin(2 * year))
            let declination = 0.006918 - 0.399912 * cos(year) + 0.070257 * sin(year)
                - 0.006758 * cos(2 * year) + 0.000907 * sin(2 * year)
                - 0.002697 * cos(3 * year) + 0.00148 * sin(3 * year)
            let latitude = latitude * .pi / 180
            // The sun's upper edge at the horizon, bent by the air.
            let angle = cos(90.833 * .pi / 180) / (cos(latitude) * cos(declination)) - tan(latitude) * tan(declination)
            guard angle > -1 else { return .staysUp }
            guard angle < 1 else { return .staysDown }
            let half = acos(angle) * 180 / .pi * 4
            let noon = 720 - 4 * longitude - equationOfTime + offset / 60
            return .rises(NightLight.wrapped((noon - half) / 60), sets: NightLight.wrapped((noon + half) / 60))
        }
    }
}
