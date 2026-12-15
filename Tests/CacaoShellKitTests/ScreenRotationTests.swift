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

    @Test func aPanelMountedSidewaysIsTheRightWayUpTurned() {
        #expect(ScreenRotation(transform: 3, panel: 3) == .none)
        #expect(ScreenRotation.none.transform(panel: 3) == 3)
        for panel in 0 ..< 4 {
            for rotation in ScreenRotation.allCases {
                #expect(ScreenRotation(transform: rotation.transform(panel: panel), panel: panel) == rotation)
            }
        }
    }
}
