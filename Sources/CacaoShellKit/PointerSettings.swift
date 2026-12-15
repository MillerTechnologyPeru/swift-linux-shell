//
//  PointerSettings.swift
//  CacaoShellKit
//

/// How mice, touchpads and pointing sticks work: how fast they move the
/// pointer, which way they scroll and what makes a click.
///
/// The settings service serves them under GNOME's keys and the window
/// server sets the devices by them, so both read the keys' values here.
public struct PointerSettings: Codable, Equatable, Hashable, Sendable {

    /// Whether the right button is the main one, on mice and touchpads
    /// both.
    public var primaryButtonIsRight: Bool

    /// From -1 to 1, 0 being the device's own speed.
    public var mouseSpeed: Double

    public var mouseAcceleration: Acceleration

    /// Whether the content follows the finger, as on a touchscreen, and
    /// not the view.
    public var mouseScrollsNaturally: Bool

    /// Whether the touchpad works at all.
    public var touchpadUse: TouchpadUse

    public var touchpadSpeed: Double

    public var touchpadAcceleration: Acceleration

    public var touchpadScrollsNaturally: Bool

    /// Whether a light touch is a click.
    public var tapToClick: Bool

    /// Whether the touchpad rests while a key is typed, for the palms on it.
    public var disabledWhileTyping: Bool

    public var scrollMethod: ScrollMethod

    public var clickMethod: ClickMethod

    public var pointingStickSpeed: Double

    public var pointingStickAcceleration: Acceleration

    public init(
        primaryButtonIsRight: Bool = false,
        mouseSpeed: Double = 0,
        mouseAcceleration: Acceleration = .automatic,
        mouseScrollsNaturally: Bool = false,
        touchpadUse: TouchpadUse = .always,
        touchpadSpeed: Double = 0,
        touchpadAcceleration: Acceleration = .automatic,
        touchpadScrollsNaturally: Bool = true,
        tapToClick: Bool = true,
        disabledWhileTyping: Bool = true,
        scrollMethod: ScrollMethod = .twoFingers,
        clickMethod: ClickMethod = .fingers,
        pointingStickSpeed: Double = 0,
        pointingStickAcceleration: Acceleration = .automatic
    ) {
        self.primaryButtonIsRight = primaryButtonIsRight
        self.mouseSpeed = mouseSpeed
        self.mouseAcceleration = mouseAcceleration
        self.mouseScrollsNaturally = mouseScrollsNaturally
        self.touchpadUse = touchpadUse
        self.touchpadSpeed = touchpadSpeed
        self.touchpadAcceleration = touchpadAcceleration
        self.touchpadScrollsNaturally = touchpadScrollsNaturally
        self.tapToClick = tapToClick
        self.disabledWhileTyping = disabledWhileTyping
        self.scrollMethod = scrollMethod
        self.clickMethod = clickMethod
        self.pointingStickSpeed = pointingStickSpeed
        self.pointingStickAcceleration = pointingStickAcceleration
    }

    /// Reads saved settings, with the defaults for what isn't there.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        func read<T: Decodable>(_ key: CodingKeys, into value: inout T) throws {
            value = try container.decodeIfPresent(T.self, forKey: key) ?? value
        }
        try read(.primaryButtonIsRight, into: &primaryButtonIsRight)
        try read(.mouseSpeed, into: &mouseSpeed)
        try read(.mouseAcceleration, into: &mouseAcceleration)
        try read(.mouseScrollsNaturally, into: &mouseScrollsNaturally)
        try read(.touchpadUse, into: &touchpadUse)
        try read(.touchpadSpeed, into: &touchpadSpeed)
        try read(.touchpadAcceleration, into: &touchpadAcceleration)
        try read(.touchpadScrollsNaturally, into: &touchpadScrollsNaturally)
        try read(.tapToClick, into: &tapToClick)
        try read(.disabledWhileTyping, into: &disabledWhileTyping)
        try read(.scrollMethod, into: &scrollMethod)
        try read(.clickMethod, into: &clickMethod)
        try read(.pointingStickSpeed, into: &pointingStickSpeed)
        try read(.pointingStickAcceleration, into: &pointingStickAcceleration)
    }

    /// Whether the pointer goes further the faster the device moves:
    /// GNOME's `accel-profile`.
    public enum Acceleration: String, Codable, CaseIterable, Sendable {

        /// As the device has it.
        case automatic = "default"

        /// The pointer goes as far as the device, however fast.
        case off = "flat"

        case on = "adaptive"
    }

    /// GNOME's `send-events`.
    public enum TouchpadUse: String, Codable, CaseIterable, Sendable {

        case always = "enabled"

        case never = "disabled"

        /// While no mouse is connected.
        case withoutMouse = "disabled-on-external-mouse"
    }

    /// What scrolls on a touchpad.
    public enum ScrollMethod: String, Codable, CaseIterable, Sendable {

        case twoFingers

        /// One finger along the right or bottom edge.
        case edge

        case none
    }

    /// What's a secondary click on a touchpad that's pressed: GNOME's
    /// `click-method`.
    public enum ClickMethod: String, Codable, CaseIterable, Sendable {

        /// As the device has it.
        case automatic = "default"

        /// Nothing: every press is of the main button.
        case none = "none"

        /// A press in the bottom right corner.
        case areas = "areas"

        /// A press with two fingers anywhere.
        case fingers = "fingers"
    }
}

// MARK: - Portal keys

public extension PointerSettings {

    static let mouseNamespace = "org.gnome.desktop.peripherals.mouse"

    static let touchpadNamespace = "org.gnome.desktop.peripherals.touchpad"

    static let pointingStickNamespace = "org.gnome.desktop.peripherals.pointingstick"

    /// The settings under GNOME's namespaces and keys.
    var portalValues: [String: [String: PortalValue]] {
        [
            Self.mouseNamespace: [
                "left-handed": .bool(primaryButtonIsRight),
                "speed": .double(mouseSpeed),
                "accel-profile": .string(mouseAcceleration.rawValue),
                "natural-scroll": .bool(mouseScrollsNaturally),
            ],
            Self.touchpadNamespace: [
                "send-events": .string(touchpadUse.rawValue),
                "speed": .double(touchpadSpeed),
                "accel-profile": .string(touchpadAcceleration.rawValue),
                "natural-scroll": .bool(touchpadScrollsNaturally),
                "tap-to-click": .bool(tapToClick),
                "disable-while-typing": .bool(disabledWhileTyping),
                "two-finger-scrolling-enabled": .bool(scrollMethod == .twoFingers),
                "edge-scrolling-enabled": .bool(scrollMethod == .edge),
                "click-method": .string(clickMethod.rawValue),
            ],
            Self.pointingStickNamespace: [
                "speed": .double(pointingStickSpeed),
                "accel-profile": .string(pointingStickAcceleration.rawValue),
            ],
        ]
    }

    /// Takes a key's value. Returns false, and changes nothing, for a key
    /// that isn't here or a value the key can't have.
    @discardableResult
    mutating func take(_ value: PortalValue, namespace: String, key: String) -> Bool {
        switch (namespace, key, value) {
        case (Self.mouseNamespace, "left-handed", let .bool(isRight)):
            primaryButtonIsRight = isRight
        case (Self.mouseNamespace, "speed", let .double(speed)):
            return Self.take(speed, as: &mouseSpeed)
        case (Self.mouseNamespace, "accel-profile", let .string(name)):
            return Self.take(name, as: &mouseAcceleration)
        case (Self.mouseNamespace, "natural-scroll", let .bool(on)):
            mouseScrollsNaturally = on
        case (Self.touchpadNamespace, "send-events", let .string(name)):
            return Self.take(name, as: &touchpadUse)
        case (Self.touchpadNamespace, "speed", let .double(speed)):
            return Self.take(speed, as: &touchpadSpeed)
        case (Self.touchpadNamespace, "accel-profile", let .string(name)):
            return Self.take(name, as: &touchpadAcceleration)
        case (Self.touchpadNamespace, "natural-scroll", let .bool(on)):
            touchpadScrollsNaturally = on
        case (Self.touchpadNamespace, "tap-to-click", let .bool(on)):
            tapToClick = on
        case (Self.touchpadNamespace, "disable-while-typing", let .bool(on)):
            disabledWhileTyping = on
        // A method's key turns it on, in place of the other, or itself off.
        case (Self.touchpadNamespace, "two-finger-scrolling-enabled", let .bool(on)):
            take(on, for: .twoFingers)
        case (Self.touchpadNamespace, "edge-scrolling-enabled", let .bool(on)):
            take(on, for: .edge)
        case (Self.touchpadNamespace, "click-method", let .string(name)):
            return Self.take(name, as: &clickMethod)
        case (Self.pointingStickNamespace, "speed", let .double(speed)):
            return Self.take(speed, as: &pointingStickSpeed)
        case (Self.pointingStickNamespace, "accel-profile", let .string(name)):
            return Self.take(name, as: &pointingStickAcceleration)
        default:
            return false
        }
        return true
    }

    private mutating func take(_ on: Bool, for method: ScrollMethod) {
        if on {
            scrollMethod = method
        } else if scrollMethod == method {
            scrollMethod = .none
        }
    }

    private static func take(_ speed: Double, as setting: inout Double) -> Bool {
        guard speed.isFinite else { return false }
        setting = min(max(speed, -1), 1)
        return true
    }

    private static func take<Choice: RawRepresentable<String>>(_ name: String, as setting: inout Choice) -> Bool {
        guard let choice = Choice(rawValue: name) else { return false }
        setting = choice
        return true
    }
}
