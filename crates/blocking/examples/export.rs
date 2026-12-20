//! Print synthetic WebKit rules and an approximate Rust heap payload measurement.
fn main() {
    let rules = blocking::synthetic_rules();
    eprintln!(
        "{} heap payload: {} bytes; JSON: {} bytes",
        rules.version(),
        rules.heap_payload_bytes(),
        rules.webkit_json().len()
    );
    println!("{}", rules.webkit_json());
}
