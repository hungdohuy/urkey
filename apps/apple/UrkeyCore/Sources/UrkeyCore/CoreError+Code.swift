// Hand-written helpers next to the generated bindings (Generated/urkey_ffi.swift).

extension CoreError {
    /// The non-secret error code: `locked`, `decrypt`, `read_only` or `invalid: …`.
    public var code: String {
        switch self {
        case .Failed(let code): code
        }
    }
}
