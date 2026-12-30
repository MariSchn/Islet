import AppKit

@MainActor
enum AirDrop {
    private static let service = NSSharingService(named: .sendViaAirDrop)

    static var icon: NSImage? { service?.image }

    /// Opens the picker with the devices nearby.
    static func send(_ items: [URL]) {
        let items = sendable(items)
        guard let service, service.canPerform(withItems: items) else { return NSSound.beep() }
        service.perform(withItems: items)
    }

    /// A phone opens a link, but not the file of a saved link. AirDrop takes only one link at a time, but any number of files.
    static func sendable(_ items: [URL]) -> [URL] {
        guard items.count == 1, items[0].pathExtension == "webloc", let data = try? Data(contentsOf: items[0]),
              let address = try? PropertyListDecoder().decode([String: String].self, from: data)["URL"], let link = URL(string: address)
        else { return items }
        return [link]
    }
}
