//! Explicit PID sampling only. Never enumerates browser profiles.
fn main() {
    let args: Vec<_> = std::env::args().skip(1).collect();
    if args.is_empty() {
        eprintln!("usage: footprint PID [PID ...]");
        std::process::exit(2);
    }
    for arg in args {
        let pid = arg
            .parse::<u32>()
            .ok()
            .filter(|p| *p > 0)
            .unwrap_or_else(|| {
                eprintln!("invalid PID");
                std::process::exit(2);
            });
        match benchmarks::process_footprint(pid) {
            Ok(bytes) => println!("{pid},{bytes}"),
            Err(error) => {
                eprintln!("PID {pid}: {error}");
                std::process::exit(1);
            }
        }
    }
}
