import Foundation

/// A script in the resources. `@NAME@` placeholders are filled in before it gets installed.
enum ScriptTemplate: String {
    case hook = "islet-hook.sh"
    case piExtension = "pi-extension.js"
    case remoteInstall = "remote-install.sh"
    case statusLine = "islet-statusline.sh"

    var text: String {
        try! String(contentsOf: Bundle.module.url(forResource: rawValue, withExtension: nil)!, encoding: .utf8)
    }

    func filled(agent: AgentSession.Agent, port: UInt16, token: String) -> String {
        let values = ["@AGENT@": agent.rawValue, "@PORT@": "\(port)", "@HEX_PORT@": String(format: "%04X", port), "@TOKEN@": token]
        return values.reduce(text) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
    }
}
