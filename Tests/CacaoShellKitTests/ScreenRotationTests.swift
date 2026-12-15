//
//  ScreenRotationTests.swift
//  CacaoShellKitTests
//

import Testing
@testable import CacaoShellKit

@Suite struct ScreenRotationTests {

    @Test func transformsTurnTheOtherWay() {
        #expect(ScreenRotation.allCases.map { $0.transform() } == [0, 3, 2, 1])
        for rotation in ScreenRotation.allCases {
            #expect(ScreenRotation(transform: rotation.transform()) == rotation)
            // A mirrored screen stays mirrored.
            #expect(rotation.transform(replacing: 5) == rotation.transform() + 4)
            #expect(ScreenRotation(transform: rotation.transform(replacing: 5)) == rotation)
        }
    }
}
