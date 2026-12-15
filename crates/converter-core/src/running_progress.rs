//! The latest chapter progress of a running conversion, read from the lines the core itself appends
//! to the job's `conversion.log`. Clients render the answer; they do not parse the log or decide
//! how far a running job may look finished.
use serde::Serialize;

/// A running job never shows more than this: only the final result establishes completion.
const RUNNING_FRACTION_CAP: f64 = 0.99;

#[derive(Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RunningProgress {
    pub completed: u32,
    pub total: u32,
    pub fraction: f64,
    pub chapter_index: Option<u32>,
}

/// The last `state=running` progress line with a non-empty total, or `None` before one exists.
pub fn running_progress_from_log(log: &str) -> Option<RunningProgress> {
    log.lines().rev().find_map(parse_line)
}

fn parse_line(line: &str) -> Option<RunningProgress> {
    if !line.contains("state=running ") {
        return None;
    }
    let chapter = field(line, "chapter=")?;
    let chapter_index = match chapter {
        "None" => None,
        some => Some(
            some.strip_prefix("Some(")?
                .strip_suffix(')')?
                .parse()
                .ok()?,
        ),
    };
    let completed = field(line, "completed=")?.parse().ok()?;
    let total: u32 = field(line, "total=")?.parse().ok()?;
    if total == 0 {
        return None;
    }
    let percent: f64 = field(line, "percent=")?.parse().unwrap_or(0.0);
    Some(RunningProgress {
        completed,
        total,
        fraction: (percent / 100.0).clamp(0.0, RUNNING_FRACTION_CAP),
        chapter_index,
    })
}

/// The value after ` key=` up to the next space.
fn field<'a>(line: &'a str, key: &str) -> Option<&'a str> {
    let start = line.find(&format!(" {key}"))? + key.len() + 1;
    line[start..].split(' ').next()
}

/// `{log}` in, the progress JSON (or `null`) out.
pub fn running_progress_json(request_json: &str) -> Result<String, serde_json::Error> {
    #[derive(serde::Deserialize)]
    struct Request {
        log: String,
    }
    let request: Request = serde_json::from_str(request_json)?;
    serde_json::to_string(&running_progress_from_log(&request.log))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn line(state: &str, chapter: &str, completed: u32, total: u32, percent: &str) -> String {
        format!(
            "[Rust] unix_ms=1 elapsed_ms=2 since_event_ms=3 state={state} chapter={chapter} completed={completed} total={total} percent={percent} engine=\"x\" model_id=\"\" voice=\"\" cached_segments=0 eta_seconds=None \n"
        )
    }

    #[test]
    fn the_latest_running_line_wins() {
        let log =
            line("running", "Some(1)", 1, 4, "25.0") + &line("running", "Some(2)", 2, 4, "50.0");
        let progress = running_progress_from_log(&log).unwrap();
        assert_eq!((progress.completed, progress.total), (2, 4));
        assert_eq!(progress.chapter_index, Some(2));
        assert_eq!(progress.fraction, 0.5);
    }

    #[test]
    fn a_running_job_never_looks_finished() {
        let log = line("running", "None", 4, 4, "100.0");
        let progress = running_progress_from_log(&log).unwrap();
        assert_eq!(progress.fraction, 0.99);
        assert_eq!(progress.chapter_index, None);
    }

    #[test]
    fn other_states_and_empty_totals_are_skipped() {
        let log = line("running", "Some(0)", 1, 3, "33.3")
            + &line("running", "None", 0, 0, "0.0")
            + &line("failed", "Some(2)", 2, 3, "66.6");
        assert_eq!(running_progress_from_log(&log).unwrap().completed, 1);
        assert_eq!(running_progress_from_log(""), None);
    }

    #[test]
    fn json_answers_null_without_progress() {
        assert_eq!(running_progress_json(r#"{"log":""}"#).unwrap(), "null");
        assert!(running_progress_json(&format!(
            r#"{{"log":{}}}"#,
            serde_json::to_string(&line("running", "Some(0)", 0, 2, "0.0")).unwrap()
        ))
        .unwrap()
        .contains("\"total\":2"));
    }
}
