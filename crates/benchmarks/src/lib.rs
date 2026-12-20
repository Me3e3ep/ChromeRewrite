//! Numeric benchmark observations. Process footprints may overlap.
pub use contracts::services::{Measurement, MetricsSink};
use std::time::Duration;

#[derive(Debug, Default)]
pub struct Recorder {
    samples: Vec<(Duration, Measurement)>,
}

impl MetricsSink for Recorder {
    fn record(&mut self, elapsed: Duration, sample: Measurement) {
        self.samples.push((elapsed, sample));
    }
}

impl Recorder {
    pub fn samples(&self) -> &[(Duration, Measurement)] {
        &self.samples
    }
}

/// Parse the physical footprint line from macOS vmmap summary output.
/// Returns bytes using binary units.
pub fn parse_footprint(output: &str) -> Option<u64> {
    let value = output.lines().find_map(|line| {
        line.trim()
            .strip_prefix("Physical footprint:")
            .map(str::trim)
    })?;
    let mut chars = value.chars();
    let number: String = chars
        .by_ref()
        .take_while(|c| c.is_ascii_digit() || *c == '.')
        .collect();
    let amount: f64 = number.parse().ok()?;
    let factor = match value[number.len()..].trim() {
        "B" => 1.0,
        "K" => 1024.0,
        "M" => 1024.0 * 1024.0,
        "G" => 1024.0 * 1024.0 * 1024.0,
        _ => return None,
    };
    let bytes = amount * factor;
    (bytes.is_finite() && bytes <= u64::MAX as f64).then_some(bytes as u64)
}

/// Query a caller-selected process. Errors remain visible to the caller.
pub fn process_footprint(pid: u32) -> std::io::Result<u64> {
    let output = std::process::Command::new("/usr/bin/vmmap")
        .args(["-summary", &pid.to_string()])
        .output()?;
    if !output.status.success() {
        return Err(std::io::Error::other("vmmap failed"));
    }
    parse_footprint(&String::from_utf8_lossy(&output.stdout))
        .ok_or_else(|| std::io::Error::other("missing physical footprint"))
}

/// Summarize repeated observations without summing overlapping process footprints.
pub fn median(values: &[u64]) -> Option<f64> {
    let mut sorted = values.to_vec();
    sorted.sort_unstable();
    let n = sorted.len();
    if n == 0 {
        None
    } else if n % 2 == 1 {
        Some(sorted[n / 2] as f64)
    } else {
        Some((sorted[n / 2 - 1] as f64 + sorted[n / 2] as f64) / 2.0)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_units_and_rejects_peak() {
        assert_eq!(
            parse_footprint("Physical footprint: 1.5G"),
            Some(1610612736)
        );
        assert_eq!(parse_footprint("Physical footprint (peak): 2G"), None);
    }

    #[test]
    fn records_numeric_events() {
        let mut recorder = Recorder::default();
        recorder.record(Duration::from_secs(2), Measurement::FilterBytes(42));
        assert_eq!(recorder.samples().len(), 1);
    }
}
