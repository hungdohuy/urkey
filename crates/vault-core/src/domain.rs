//! Domain matching for AutoFill (ADR 0022 "Matching", iOS design Q-N4-6).
//!
//! A login matches a requested site when the hosts are equal ([`Rank::Exact`]) or when both have
//! the same registrable domain, eTLD+1 ([`Rank::SameSite`]), computed with the pinned Public
//! Suffix List in `data/public_suffix_list.dat` (ICANN and private sections, MPL-2.0, see
//! `data/README.md`). No fuzzy matching: `evilexample.com` and `example.com.evil.com` never match
//! `example.com`. Hosts are compared as lower-cased ASCII; internationalised labels are converted
//! to punycode (so list entries and input meet in the same form). Ports and paths are ignored; an
//! IP literal or a single-label host matches only exactly.
//!
//! Callers pass hosts. [`host_of_url`] extracts one from a URL the way a browser would (userinfo
//! and port removed, `\` read as `/`), so `https://example.com@evil.com/` has the host `evil.com`.

use std::collections::HashSet;
use std::sync::OnceLock;

const LIST: &str = include_str!("../data/public_suffix_list.dat");

/// How well an item's host matches the requested host. `Exact` is greater than `SameSite`.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum Rank {
    /// Same registrable domain, different host (`login.example.com` for `www.example.com`).
    SameSite,
    /// The same host.
    Exact,
}

struct Rules {
    normal: HashSet<String>,
    /// Parents of `*.parent` rules.
    wildcard: HashSet<String>,
    /// Exception rules without the `!`.
    exception: HashSet<String>,
}

fn rules() -> &'static Rules {
    static RULES: OnceLock<Rules> = OnceLock::new();
    RULES.get_or_init(|| {
        let mut r = Rules {
            normal: HashSet::new(),
            wildcard: HashSet::new(),
            exception: HashSet::new(),
        };
        for line in LIST.lines() {
            let line = line.trim();
            let Some(rule) = line.split_whitespace().next() else {
                continue;
            };
            if rule.starts_with("//") {
                continue;
            }
            if let Some(e) = rule.strip_prefix('!') {
                if let Some(n) = normalize(e) {
                    r.exception.insert(n);
                }
            } else if let Some(p) = rule.strip_prefix("*.") {
                if let Some(n) = normalize(p) {
                    r.wildcard.insert(n);
                }
            } else if let Some(n) = normalize(rule) {
                r.normal.insert(n);
            }
        }
        r
    })
}

/// RFC 3492 punycode of one label that has non-ASCII characters (no `xn--` prefix).
fn punycode(label: &str) -> Option<String> {
    fn digit(d: u32) -> char {
        char::from_u32(if d < 26 {
            u32::from(b'a') + d
        } else {
            u32::from(b'0') + d - 26
        })
        .unwrap_or('a')
    }
    fn adapt(mut delta: u32, points: u32, first: bool) -> u32 {
        delta = if first { delta / 700 } else { delta / 2 };
        delta += delta / points;
        let mut k = 0;
        while delta > 455 {
            delta /= 35;
            k += 36;
        }
        k + 36 * delta / (delta + 38)
    }
    let input: Vec<u32> = label.chars().map(u32::from).collect();
    let mut out: String = label.chars().filter(char::is_ascii).collect();
    let basic = u32::try_from(out.len()).ok()?;
    let total = u32::try_from(input.len()).ok()?;
    let mut handled = basic;
    if basic > 0 {
        out.push('-');
    }
    let (mut n, mut delta, mut bias) = (128u32, 0u32, 72u32);
    while handled < total {
        let m = input.iter().copied().filter(|&c| c >= n).min()?;
        delta = delta.checked_add((m - n).checked_mul(handled + 1)?)?;
        n = m;
        for &c in &input {
            if c < n {
                delta = delta.checked_add(1)?;
            }
            if c == n {
                let mut q = delta;
                let mut k = 36;
                loop {
                    let t = if k <= bias {
                        1
                    } else if k >= bias + 26 {
                        26
                    } else {
                        k - bias
                    };
                    if q < t {
                        break;
                    }
                    out.push(digit(t + (q - t) % (36 - t)));
                    q = (q - t) / (36 - t);
                    k += 36;
                }
                out.push(digit(q));
                bias = adapt(delta, handled + 1, handled == basic);
                delta = 0;
                handled += 1;
            }
        }
        delta = delta.checked_add(1)?;
        n += 1;
    }
    Some(out)
}

/// Lower-cased ASCII form of a host: one trailing dot removed, non-ASCII labels in punycode.
/// `None` for an empty host or an empty label.
fn normalize(host: &str) -> Option<String> {
    let host = host.strip_suffix('.').unwrap_or(host);
    if host.is_empty() || host.len() > 253 {
        return None;
    }
    let mut labels = Vec::new();
    for label in host.split('.') {
        if label.is_empty() {
            return None;
        }
        if label.is_ascii() {
            labels.push(label.to_ascii_lowercase());
        } else {
            labels.push(format!("xn--{}", punycode(&label.to_lowercase())?));
        }
    }
    Some(labels.join("."))
}

/// An IP literal: IPv6 (contains `:`, with or without brackets) or anything a browser reads as
/// IPv4. Like the WHATWG URL parser, a host whose final label is numeric (`127.1`,
/// `2130706433`, `0x7f.0.0.1`) is an IPv4 address, so it never gets a registrable domain and
/// matches only exactly.
fn is_ip(host: &str) -> bool {
    if host.contains(':') || host.starts_with('[') {
        return true;
    }
    let last = host.rsplit('.').next().unwrap_or("");
    let decimal = !last.is_empty() && last.bytes().all(|b| b.is_ascii_digit());
    let hex = last
        .to_ascii_lowercase()
        .strip_prefix("0x")
        .is_some_and(|h| h.bytes().all(|b| b.is_ascii_hexdigit()));
    decimal || hex
}

/// The registrable domain (eTLD+1) of `host`, lower-cased ASCII, or `None` when the host is a
/// public suffix itself, an IP literal, a single label or malformed.
pub fn registrable_domain(host: &str) -> Option<String> {
    let host = normalize(host)?;
    if is_ip(&host) {
        return None;
    }
    let labels: Vec<&str> = host.split('.').collect();
    let n = labels.len();
    let suffix = |i: usize| labels[i..].join(".");
    let r = rules();
    // An exception rule prevails: the public suffix is the rule minus its leftmost label.
    let mut suffix_len = (0..n)
        .find(|&i| r.exception.contains(&suffix(i)))
        .map(|i| n - i - 1);
    if suffix_len.is_none() {
        // Longest matching rule; the default rule "*" makes the last label the suffix.
        suffix_len = Some(
            (0..n)
                .find(|&i| {
                    r.normal.contains(&suffix(i))
                        || (n - i >= 2 && r.wildcard.contains(&suffix(i + 1)))
                })
                .map_or(1, |i| n - i),
        );
    }
    let len = suffix_len? + 1;
    (n >= len).then(|| suffix(n - len))
}

/// How the item's host matches the requested host, or `None` for no match.
pub fn match_rank(item_host: &str, requested_host: &str) -> Option<Rank> {
    let (a, b) = (normalize(item_host)?, normalize(requested_host)?);
    if a == b {
        return Some(Rank::Exact);
    }
    if is_ip(&a) || is_ip(&b) {
        return None;
    }
    let (ra, rb) = (registrable_domain(&a)?, registrable_domain(&b)?);
    (ra == rb).then_some(Rank::SameSite)
}

/// The host of a URL, lower-cased, without userinfo, port, path, query or fragment; `None` when
/// there is none. A URL without a scheme is read as host and path (`example.org/login`).
/// IPv6 literals keep their brackets removed.
pub fn host_of_url(url: &str) -> Option<String> {
    let url = url.trim();
    let rest = url.split_once("://").map_or(url, |(_, r)| r);
    let authority = rest.split(['/', '\\', '?', '#']).next().unwrap_or("");
    // Browsers take the host after the last `@`: `example.com@evil.com` is evil.com.
    let hostport = authority.rsplit_once('@').map_or(authority, |(_, h)| h);
    let host = if let Some(v6) = hostport.strip_prefix('[') {
        v6.split(']').next().unwrap_or("")
    } else {
        hostport.split(':').next().unwrap_or("")
    };
    if host.is_empty() {
        return None;
    }
    // `normalize` removes one trailing dot; a second one is an empty label and is rejected.
    normalize(host).or_else(|| (host.contains(':')).then(|| host.to_ascii_lowercase()))
}

/// The host to show a person (the "Fill anyway?" prompt): `host_of_url` of a URL or bare host,
/// so lower case, punycode (`xn--...` for a look-alike alphabet), without userinfo, port, path
/// or one trailing dot. `bank.com@x` shows as `x`. Two different hosts never show the same text;
/// an empty string when there is no host.
pub fn display_host(url_or_host: &str) -> String {
    host_of_url(url_or_host).unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;

    const VECTORS: &str = include_str!("../data/test_psl.txt");

    fn arg(s: &str) -> Option<String> {
        let s = s.trim();
        if s == "null" {
            None
        } else {
            Some(s.trim_matches('\'').to_owned())
        }
    }

    /// The official vectors of publicsuffix.org (`checkPublicSuffix(input, expected)`).
    #[test]
    fn official_psl_vectors() {
        let mut checked = 0;
        for line in VECTORS.lines() {
            let Some(body) = line.trim().strip_prefix("checkPublicSuffix(") else {
                continue;
            };
            let body = body.trim_end_matches(';').trim_end_matches(')');
            let (input, expected) = body.split_once(", ").expect("two arguments");
            let input = arg(input).unwrap_or_default();
            // Expected values are in the form of the input; compare in punycode.
            let expected = arg(expected).map(|e| normalize(&e).expect("valid expected"));
            assert_eq!(registrable_domain(&input), expected, "input {input:?}");
            checked += 1;
        }
        assert!(checked >= 78, "only {checked} vectors found");
    }

    #[test]
    fn punycode_matches_rfc_samples() {
        assert_eq!(
            normalize("bücher.example").as_deref(),
            Some("xn--bcher-kva.example")
        );
        assert_eq!(
            normalize("食狮.com.cn").as_deref(),
            Some("xn--85x722f.com.cn")
        );
        assert_eq!(normalize("EXAMPLE.Com.").as_deref(), Some("example.com"));
    }

    #[test]
    fn registrable_domains() {
        let d = |h: &str| registrable_domain(h);
        assert_eq!(d("www.example.co.uk").as_deref(), Some("example.co.uk"));
        assert_eq!(d("co.uk"), None);
        assert_eq!(d("a.b.github.io").as_deref(), Some("b.github.io")); // private section
        assert_eq!(d("github.io"), None);
        assert_eq!(d("www.ck"), Some("www.ck".into())); // exception rule
        assert_eq!(d("a.foo.ck").as_deref(), Some("a.foo.ck")); // wildcard rule *.ck
        assert_eq!(d("foo.ck"), None);
        assert_eq!(d("192.168.1.1"), None);
        assert_eq!(d("::1"), None);
        assert_eq!(d("localhost"), None);
        assert_eq!(d(""), None);
    }

    #[test]
    fn ranks() {
        use Rank::{Exact, SameSite};
        assert!(Exact > SameSite);
        assert_eq!(match_rank("example.com", "example.com"), Some(Exact));
        assert_eq!(match_rank("EXAMPLE.com", "example.COM."), Some(Exact));
        assert_eq!(
            match_rank("login.example.com", "www.example.com"),
            Some(SameSite)
        );
        assert_eq!(match_rank("example.com", "www.example.com"), Some(SameSite));
        assert_eq!(
            match_rank("a.example.co.uk", "b.example.co.uk"),
            Some(SameSite)
        );
        // Different sites under a public suffix never match.
        assert_eq!(match_rank("alice.github.io", "bob.github.io"), None);
        assert_eq!(match_rank("a.co.uk", "b.co.uk"), None);
        assert_eq!(match_rank("co.uk", "co.uk"), Some(Exact));
        // IP literals and single labels only match exactly.
        assert_eq!(match_rank("10.0.0.1", "10.0.0.1"), Some(Exact));
        assert_eq!(match_rank("10.0.0.1", "10.0.0.2"), None);
        assert_eq!(match_rank("1.2.3.4", "9.2.3.4"), None);
        assert_eq!(match_rank("localhost", "localhost"), Some(Exact));
        assert_eq!(match_rank("localhost", "app.localhost"), None);
        assert_eq!(match_rank("", "example.com"), None);
    }

    #[test]
    fn look_alikes_do_not_match() {
        assert_eq!(match_rank("example.com", "evilexample.com"), None);
        assert_eq!(match_rank("evilexample.com", "example.com"), None);
        assert_eq!(match_rank("example.com", "example.com.evil.com"), None);
        assert_eq!(match_rank("example.com", "example.com-evil.com"), None);
        assert_eq!(match_rank("example.com", "examp1e.com"), None);
        assert_eq!(match_rank("example.com", "example.co"), None);
        assert_eq!(match_rank("example.com", "xn--xample-9ua.com"), None);
        assert_eq!(match_rank("example.com", "éxample.com"), None);
    }

    #[test]
    fn hosts_from_urls() {
        let h = |u: &str| host_of_url(u);
        assert_eq!(
            h("https://Example.com:8443/login?x=1#f").as_deref(),
            Some("example.com")
        );
        assert_eq!(h("example.org/path").as_deref(), Some("example.org"));
        assert_eq!(h("example.org").as_deref(), Some("example.org"));
        // Userinfo tricks: the host is what follows the last `@`.
        assert_eq!(
            h("https://example.com@evil.com/").as_deref(),
            Some("evil.com")
        );
        assert_eq!(
            h("https://example.com:pw@evil.com:1/").as_deref(),
            Some("evil.com")
        );
        assert_eq!(
            h("https://evil.com\\@example.com/").as_deref(),
            Some("evil.com")
        );
        assert_eq!(
            h("https://evil.com/@example.com").as_deref(),
            Some("evil.com")
        );
        assert_eq!(
            h("https://evil.com?@example.com").as_deref(),
            Some("evil.com")
        );
        assert_eq!(h("https://[::1]:8080/x").as_deref(), Some("::1"));
        assert_eq!(h("https://"), None);
        assert_eq!(h(""), None);
        assert_eq!(
            h("https://example.com.evil.com/").as_deref(),
            Some("example.com.evil.com")
        );
    }

    #[test]
    fn numeric_final_label_is_an_ip_literal() {
        for h in [
            "127.1",
            "0x7f.0.0.1",
            "2130706433",
            "1.2.3",
            "0x7f000001",
            "a.0x1",
        ] {
            assert!(is_ip(h), "{h}");
            assert_eq!(registrable_domain(h), None, "{h}");
        }
        assert!(!is_ip("1.com") && !is_ip("example.0xg") && !is_ip("a.0x1.com"));
        assert_eq!(match_rank("127.1", "127.1"), Some(Rank::Exact));
        assert_eq!(match_rank("a.b.127.1", "c.b.127.1"), None);
        assert_eq!(match_rank("127.1", "127.0.0.1"), None);
    }

    #[test]
    fn only_one_trailing_dot_is_removed() {
        assert_eq!(normalize("example.com.").as_deref(), Some("example.com"));
        assert_eq!(normalize("example.com.."), None);
        assert_eq!(host_of_url("https://example.com../").as_deref(), None);
        assert_eq!(
            host_of_url("https://example.com./").as_deref(),
            Some("example.com")
        );
        assert_eq!(match_rank("example.com", "example.com.."), None);
    }

    #[test]
    fn display_hosts_are_normalised() {
        // Cyrillic "а" in place of the Latin one shows as punycode, never as the real name.
        let fake = display_host("https://\u{430}pple.com/login");
        assert!(fake.starts_with("xn--"), "{fake}");
        assert_ne!(fake, display_host("https://apple.com"));
        assert_eq!(display_host("bank.com@x"), "x");
        assert_eq!(display_host("https://bank.com@evil.com:8443/p"), "evil.com");
        assert_eq!(
            display_host("HTTPS://User:pw@Example.COM./x"),
            "example.com"
        );
        assert_eq!(display_host("example.com"), "example.com");
        assert_eq!(display_host("https://[::1]:80/"), "::1");
        assert_eq!(display_host(""), "");
        // Equal displays mean the same host.
        assert_eq!(
            display_host("https://www.example.com:443"),
            display_host("WWW.EXAMPLE.COM.")
        );
    }
}
