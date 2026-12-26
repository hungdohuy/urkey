import Foundation

/// The server address a user types (self-hosting, ADR 0018; native-apps.md §8.2 question 4).
///
/// Logins are signed for the exact API origin, so " Vault.Example.com/ " and
/// "https://vault.example.com" must become the same text before anything is signed or saved.
public enum ServerAddress {
    /// The origin (`https://host[:port]`), or `nil` when the text is not one. Without a scheme it means
    /// `https`, or `http` for this machine. Plain `http` to any other host is refused, like everywhere.
    public static func normalized(_ typed: String) -> String? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        guard text.contains("://") else { return origin("https://" + text, orLoopback: true) }
        return origin(text, orLoopback: false)
    }

    private static func origin(_ text: String, orLoopback: Bool) -> String? {
        guard let parts = URLComponents(string: text),
            var scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http",
            let host = parts.encodedHost?.lowercased(), !host.isEmpty, !host.contains("%"),
            parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
            parts.path.isEmpty || parts.path == "/"
        else { return nil }
        if orLoopback, APIClient.allows(scheme: "http", host: host) { scheme = "http" }
        guard APIClient.allows(scheme: scheme, host: host) else { return nil }
        guard let port = parts.port, port != (scheme == "https" ? 443 : 80) else { return "\(scheme)://\(host)" }
        return (1...65535).contains(port) ? "\(scheme)://\(host):\(port)" : nil
    }
}
