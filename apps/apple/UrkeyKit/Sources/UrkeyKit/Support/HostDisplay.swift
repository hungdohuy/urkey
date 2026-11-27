import Foundation
import UrkeyCore

/// How a host is shown to a person (the AutoFill "Fill anyway?" prompt). One Rust implementation
/// (`vault_core::domain::display_host`) normalises both sides: lower case, punycode (so a
/// look-alike alphabet shows as `xn--…`), no userinfo, port or trailing dot. Two different hosts
/// therefore never show the same text.
public enum HostDisplay {
    /// The normalised host of a URL or domain; empty when there is none.
    public static func host(_ urlOrHost: String) -> String { displayHost(urlOrHost: urlOrHost) }

    /// The registrable domain (eTLD+1); empty for an IP literal, a public suffix or no host.
    public static func site(_ urlOrHost: String) -> String { displaySite(urlOrHost: urlOrHost) }

    /// `host`, or `host (site site)` when the host is below its registrable domain, so a prompt
    /// shows which site a sub-domain belongs to.
    public static func label(_ urlOrHost: String) -> String {
        let host = host(urlOrHost)
        let site = site(host)
        return site.isEmpty || site == host ? host : "\(host) (site \(site))"
    }
}
