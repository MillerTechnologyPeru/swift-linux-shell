//
//  Pointers.swift
//  CacaoWindowServer
//
//  The pointing devices' settings and kinds, as the shim has them.
//

import CacaoShellKit
import CWLRoots

extension CWLPointerSettings {

    /// A mouse's or a pointing stick's.
    init(speed: Double, acceleration: PointerSettings.Acceleration, scrollsNaturally: Bool, isLeftHanded: Bool) {
        self.init()
        use = CWLPointerUseAlways
        self.speed = speed
        self.acceleration = CWLAcceleration(acceleration)
        natural_scroll = scrollsNaturally
        left_handed = isLeftHanded
    }

    init(touchpad settings: PointerSettings) {
        self.init(
            speed: settings.touchpadSpeed,
            acceleration: settings.touchpadAcceleration,
            scrollsNaturally: settings.touchpadScrollsNaturally,
            isLeftHanded: settings.primaryButtonIsRight
        )
        use = switch settings.touchpadUse {
        case .always: CWLPointerUseAlways
        case .never: CWLPointerUseNever
        case .withoutMouse: CWLPointerUseWithoutMouse
        }
        tap_to_click = settings.tapToClick
        disable_while_typing = settings.disabledWhileTyping
        scroll_method = switch settings.scrollMethod {
        case .none: CWLScrollMethodNone
        case .twoFingers: CWLScrollMethodTwoFingers
        case .edge: CWLScrollMethodEdge
        }
        click_method = switch settings.clickMethod {
        case .automatic: CWLClickMethodAutomatic
        case .none: CWLClickMethodNone
        case .areas: CWLClickMethodAreas
        case .fingers: CWLClickMethodFingers
        }
    }
}

extension CWLAcceleration {

    init(_ acceleration: PointerSettings.Acceleration) {
        self = switch acceleration {
        case .automatic: CWLAccelerationAutomatic
        case .off: CWLAccelerationOff
        case .on: CWLAccelerationOn
        }
    }
}

extension Set<PointingDevices.Kind> {

    /// The kinds in the shim's bits, one for each `CWLPointerKind`.
    init(bits: UInt32) {
        self = []
        for (kind, shimKind) in [
            (PointingDevices.Kind.mouse, CWLPointerKindMouse),
            (.touchpad, CWLPointerKindTouchpad),
            (.pointingStick, CWLPointerKindPointingStick),
        ] where bits & (1 << shimKind.rawValue) != 0 {
            insert(kind)
        }
    }
}
