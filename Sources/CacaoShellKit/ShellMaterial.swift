//
//  ShellMaterial.swift
//  CacaoShellKit
//

/// What the menu bar, the dock and the volume's display are made of, in numbers, for each to
/// draw: the same gray, covering as much of the desktop.
public enum ShellMaterial {

    /// How light the gray is, from 0, black, to 1, white.
    public static func white(isDark: Bool) -> Double {
        isDark ? 0.16 : 0.95
    }

    /// How much of the desktop it covers. With effects on the desktop shows
    /// through it, blurred by a compositor that blurs, except at high
    /// contrast.
    public static func opacity(hasEffects: Bool, isHighContrast: Bool) -> Double {
        hasEffects && !isHighContrast ? 0.55 : 1
    }
}
