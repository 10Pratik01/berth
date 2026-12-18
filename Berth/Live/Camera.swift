import CoreMediaIO
import Foundation

/// Whether any camera is in use. macOS says when this changes, but not which app is using it.
@MainActor
final class Camera: ObservableObject {
    static let shared = Camera()
    @Published private(set) var inUse = false
    private var devices: [CMIOObjectID] = []
    private var active = false
    private let listener: CMIOObjectPropertyListenerBlock = { _, _ in MainActor.assumeIsolated { Camera.shared.refresh() } }

    func watch(_ needed: Bool) {
        guard needed != active else { return }
        active = needed
        if needed {
            listen(CMIOObjectID(kCMIOObjectSystemObject), kCMIOHardwarePropertyDevices)
            refresh()
        } else {
            unlisten(CMIOObjectID(kCMIOObjectSystemObject), kCMIOHardwarePropertyDevices)
            devices.forEach { unlisten($0, kCMIODevicePropertyDeviceIsRunningSomewhere) }
            devices = []
            inUse = false
        }
    }

    private func refresh() {
        guard active else { return }
        var property = address(kCMIOHardwarePropertyDevices)
        var size: UInt32 = 0
        var list: [CMIOObjectID] = []
        if CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &property, 0, nil, &size) == 0, size > 0 {
            list = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
            var used: UInt32 = 0
            if CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &property, 0, nil, size, &used, &list) != 0 { list = [] }
        }
        for device in list where !devices.contains(device) { listen(device, kCMIODevicePropertyDeviceIsRunningSomewhere) }
        devices = list
        let running = list.contains { device in
            var property = address(kCMIODevicePropertyDeviceIsRunningSomewhere, scope: Int(kCMIOObjectPropertyScopeWildcard), element: Int(kCMIOObjectPropertyElementWildcard))
            var on: UInt32 = 0
            var used: UInt32 = 0
            return CMIOObjectGetPropertyData(device, &property, 0, nil, UInt32(MemoryLayout<UInt32>.size), &used, &on) == 0 && on != 0
        }
        if running != inUse { inUse = running }
    }

    private func address(_ selector: Int, scope: Int = Int(kCMIOObjectPropertyScopeGlobal), element: Int = Int(kCMIOObjectPropertyElementMain)) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(selector), mScope: CMIOObjectPropertyScope(scope), mElement: CMIOObjectPropertyElement(element))
    }
    private func listen(_ object: CMIOObjectID, _ selector: Int) {
        var property = address(selector, scope: Int(kCMIOObjectPropertyScopeWildcard), element: Int(kCMIOObjectPropertyElementWildcard))
        CMIOObjectAddPropertyListenerBlock(object, &property, .main, listener)
    }
    private func unlisten(_ object: CMIOObjectID, _ selector: Int) {
        var property = address(selector, scope: Int(kCMIOObjectPropertyScopeWildcard), element: Int(kCMIOObjectPropertyElementWildcard))
        CMIOObjectRemovePropertyListenerBlock(object, &property, .main, listener)
    }
}
