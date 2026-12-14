import Foundation
import IOKit
import IOKit.serial

/// A serial port as macOS sees it, with what's known about the USB device behind it.
public struct USBSerialPort: Equatable {
    public var path: String              // /dev/cu.usbmodem141103
    public var vendorID: Int?
    public var productID: Int?
    public var productName: String?      // "IC_7300MK2"
    public var serialNumber: String?     // "IC-7300MK2 12345678"
    public var interfaceNumber: Int?
    /// The USB device's location: ports with the same location belong to the same device.
    public var locationID: Int?

    public init(path: String, vendorID: Int? = nil, productID: Int? = nil, productName: String? = nil,
                serialNumber: String? = nil, interfaceNumber: Int? = nil, locationID: Int? = nil) {
        self.path = path
        self.vendorID = vendorID
        self.productID = productID
        self.productName = productName
        self.serialNumber = serialNumber
        self.interfaceNumber = interfaceNumber
        self.locationID = locationID
    }

    /// Every serial port, read from the I/O Registry.
    public static func all() -> [USBSerialPort] {
        var out: [USBSerialPort] = []
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kIOSerialBSDServiceValue), &iter) == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iter) }
        while case let svc = IOIteratorNext(iter), svc != 0 {
            defer { IOObjectRelease(svc) }
            guard let path = property(svc, kIOCalloutDeviceKey, searchParents: false) as? String else { continue }
            out.append(USBSerialPort(
                path: path,
                vendorID: property(svc, "idVendor") as? Int,
                productID: property(svc, "idProduct") as? Int,
                productName: property(svc, "USB Product Name") as? String,
                serialNumber: property(svc, "USB Serial Number") as? String,
                interfaceNumber: property(svc, "bInterfaceNumber") as? Int,
                locationID: property(svc, "locationID") as? Int))
        }
        return out.sorted { $0.path < $1.path }
    }

    /// A property of the service or, failing that, of the nearest parent that has it.
    private static func property(_ svc: io_object_t, _ key: String, searchParents: Bool = true) -> Any? {
        let options = searchParents ? IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents) : 0
        return IORegistryEntrySearchCFProperty(svc, kIOServicePlane, key as CFString, kCFAllocatorDefault, options)
    }
}

/// Finds an Icom radio's USB (B) port among the serial ports, so the config doesn't depend on which
/// USB socket the radio is plugged into (macOS names the ports after the socket).
public enum IcomPortFinder {
    public static let icomVendorID = 0x0C26

    public enum Failure: Error, Equatable, CustomStringConvertible {
        /// No Icom radio on USB: switched off at the cable, unplugged, or not yet enumerated.
        case noRadio
        /// More than one Icom radio and no serial number to choose between them.
        case severalRadios([String])
        /// The radio with this serial number isn't plugged in.
        case notFound(serial: String)
        /// The radio shows fewer than two serial ports, so USB (B) can't be told apart.
        case noUSBB(String)

        public var description: String {
            switch self {
            case .noRadio:
                return "no Icom radio on USB"
            case .severalRadios(let names):
                return "more than one Icom radio (\(names.joined(separator: ", "))); set link.usbSerial to the one to use"
            case .notFound(let serial):
                return "the radio \"\(serial)\" isn't on USB"
            case .noUSBB(let name):
                return "\(name) has only one serial port, so USB (B) can't be found; set link.port instead"
            }
        }
    }

    public struct Found: Equatable {
        public var path: String
        public var radio: String          // serial number, or product name if there's none
    }

    /// The USB (B) port: the radio's second serial port, by USB interface number.
    /// `serial` picks one radio when several are plugged in.
    public static func usbB(in ports: [USBSerialPort], serial: String? = nil) -> Result<Found, Failure> {
        let icom = ports.filter { $0.vendorID == icomVendorID }
        // One group per radio.
        let radios = Dictionary(grouping: icom) { $0.serialNumber ?? $0.locationID.map { "location \($0)" } ?? "?" }
        let chosen: (key: String, ports: [USBSerialPort])
        if let serial {
            guard let p = radios[serial] else { return .failure(.notFound(serial: serial)) }
            chosen = (serial, p)
        } else {
            guard !radios.isEmpty else { return .failure(.noRadio) }
            guard radios.count == 1, let only = radios.first else {
                return .failure(.severalRadios(radios.keys.sorted()))
            }
            chosen = (only.key, only.value)
        }
        let ordered = chosen.ports.sorted { ($0.interfaceNumber ?? Int.max, $0.path) < ($1.interfaceNumber ?? Int.max, $1.path) }
        let name = chosen.ports.first?.serialNumber ?? chosen.ports.first?.productName ?? chosen.key
        guard ordered.count >= 2 else { return .failure(.noUSBB(name)) }
        return .success(Found(path: ordered[1].path, radio: name))
    }

    /// "USB (A)" or "USB (B)" for an Icom radio's port, for `ctr2bridge ports`.
    public static func role(of port: USBSerialPort, in ports: [USBSerialPort]) -> String? {
        guard port.vendorID == icomVendorID else { return nil }
        let same = ports.filter {
            $0.vendorID == icomVendorID && $0.serialNumber == port.serialNumber && $0.locationID == port.locationID
        }.sorted { ($0.interfaceNumber ?? Int.max, $0.path) < ($1.interfaceNumber ?? Int.max, $1.path) }
        guard same.count >= 2, let i = same.firstIndex(of: port) else { return nil }
        return i == 0 ? "USB (A)" : i == 1 ? "USB (B)" : nil
    }
}
