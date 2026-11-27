//! Swift binding generator for `apple-ffi` (build-time tool, used by `scripts/apple.sh`).

fn main() {
    uniffi::uniffi_bindgen_main()
}
