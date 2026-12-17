/// BES-based W820NB models, from the Edifier Connect products database
public struct HeadsetModel: Equatable, Sendable {
    public let name: String
    /// Product id in the advertised UUID 0000XXXX-0000-1000-8000-00805F9B34FB
    let productID: String
    /// Control service 4809XXXX-1A48-11E9-AB14-D663BD873D93
    let serviceID: String

    public static let all = [
        HeadsetModel(name: "W820NB Plus", productID: "A500", serviceID: "A501"),
        HeadsetModel(name: "W820NB", productID: "3800", serviceID: "3801"),
        HeadsetModel(name: "W820NB Double Gold", productID: "7900", serviceID: "7901"),
        HeadsetModel(name: "W820NB Triple Gold", productID: "3501", serviceID: "3501"),
        HeadsetModel(name: "W820NB Classic", productID: "A100", serviceID: "A101"),
    ]

    public var advertisedUUID: String { "0000\(productID)-0000-1000-8000-00805F9B34FB" }
    public var serviceUUID: String { "4809\(serviceID)-1A48-11E9-AB14-D663BD873D93" }

    public static func withService(_ uuid: String) -> HeadsetModel? {
        all.first { $0.serviceUUID.caseInsensitiveCompare(uuid) == .orderedSame }
    }
}
