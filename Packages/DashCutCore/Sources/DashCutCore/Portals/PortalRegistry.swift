import Foundation

/// Central registry of supported traffic violation reporting portals.
public struct PortalRegistry: Sendable {

    public static let shared = PortalRegistry()

    public let allPortals: [any ReportPortalAdapter]

    public init(portals: [any ReportPortalAdapter] = [KaohsiungPoliceAdapter()]) {
        self.allPortals = portals
    }

    public var defaultPortal: any ReportPortalAdapter {
        allPortals.first ?? KaohsiungPoliceAdapter()
    }

    public func portal(forID id: String) -> (any ReportPortalAdapter)? {
        allPortals.first { $0.portalID == id }
    }

    public static var allPortals: [any ReportPortalAdapter] {
        shared.allPortals
    }

    public static var defaultPortal: any ReportPortalAdapter {
        shared.defaultPortal
    }

    public static func portal(forID id: String) -> (any ReportPortalAdapter)? {
        shared.portal(forID: id)
    }
}
