import Foundation
import UrkeyCore

/// The core's own parser for Secret Key texts, for tests that compare stored bytes with a kit.
enum UrkeyCoreParse {
    static func secretKey(_ text: String) throws -> Data {
        try parseSecretKey(text: Data(text.utf8))
    }
}
