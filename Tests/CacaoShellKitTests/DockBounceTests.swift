//
//  DockBounceTests.swift
//  CacaoShellKit
//

import CacaoShellKit
import Testing

@Suite("Dock Bounce Tests")
struct DockBounceTests {

    @Test("An icon rises and lands, over and over")
    func bounces() {
        let bounce = DockBounce(start: 100)
        #expect(bounce.height(at: 99) == 0)
        for number in 0 ..< 3 {
            let landing = 100 + Double(number) * DockBounce.period
            #expect(bounce.height(at: landing + 0.001) < 0.02)
            #expect(bounce.height(at: landing + 0.3) > 0.99)
            #expect(bounce.height(at: landing + DockBounce.period - 0.001) < 0.02)
        }
    }

    @Test("It stops where it lands, not in the air")
    func stops() {
        var bounce = DockBounce(start: 0)
        bounce.stop(at: DockBounce.period * 1.4)
        #expect(abs(bounce.end - DockBounce.period * 2) < 1e-9)
        #expect(bounce.height(at: DockBounce.period * 1.4) > 0)
        #expect(bounce.height(at: DockBounce.period * 2.4) == 0)
    }

    @Test("An app there at once still gets one bounce, and one that never comes isn't waited for")
    func limits() {
        var quick = DockBounce(start: 0)
        quick.stop(at: 0)
        #expect(abs(quick.end - DockBounce.period) < 1e-9)
        var never = DockBounce(start: 0)
        never.stop(at: 1000)
        #expect(never.end == DockBounce.period * Double(DockBounce.most))
        #expect(never.height(at: never.end + 0.2) == 0)
    }
}
