// Reserve Mach-O header space so hosts can rewrite the ONNX Runtime install
// name of the macOS/iOS dylib (`install_name_tool -change`, used by the Swift
// package tests and packaging). Rust 1.100 links without spare header room.
fn main() {
    let target_vendor = std::env::var("CARGO_CFG_TARGET_VENDOR").unwrap_or_default();
    if target_vendor == "apple" {
        println!("cargo:rustc-cdylib-link-arg=-Wl,-headerpad_max_install_names");
    }
    println!("cargo:rerun-if-changed=build.rs");
}
