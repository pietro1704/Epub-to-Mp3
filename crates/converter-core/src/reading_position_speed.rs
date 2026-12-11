//! The playback speed of one book, kept with its saved reading position and shared by every
//! client (card PLAYBACK-SPEED-PERSIST). Clients store the position record; converter-core
//! decides which speed applies and how the record changes. Other fields of the record are kept.
use serde::Deserialize;
use serde_json::{json, Map, Value};

/// Speeds a player can run at; anything else stored or requested is not a speed.
const SPEEDS: std::ops::RangeInclusive<f64> = 0.5..=4.0;
const KEY: &str = "playbackSpeed";

fn usable(speed: f64) -> bool {
    speed.is_finite() && SPEEDS.contains(&speed)
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct ReadRequest {
    #[serde(default)]
    position: Option<Map<String, Value>>,
    default_speed: f64,
}

/// `{position: {..}|null, defaultSpeed}` in, `{speed, source: "book"|"default"}` out.
pub fn read_json(request_json: &str) -> Result<String, serde_json::Error> {
    let request: ReadRequest = serde_json::from_str(request_json)?;
    let own = request
        .position
        .as_ref()
        .and_then(|position| position.get(KEY))
        .and_then(Value::as_f64)
        .filter(|speed| usable(*speed));
    let answer = match own {
        Some(speed) => json!({"speed": speed, "source": "book"}),
        None => json!({"speed": request.default_speed, "source": "default"}),
    };
    serde_json::to_string(&answer)
}

#[derive(Deserialize)]
struct WriteRequest {
    #[serde(default)]
    position: Option<Map<String, Value>>,
    /// `null` removes the book's own speed.
    #[serde(default)]
    speed: Option<f64>,
}

/// `{position: {..}|null, speed: number|null}` in, `{position: {..}}` out. A speed outside
/// 0.5..=4.0 is an error and the caller keeps the record it has.
pub fn write_json(request_json: &str) -> Result<String, serde_json::Error> {
    let request: WriteRequest = serde_json::from_str(request_json)?;
    let mut position = request.position.unwrap_or_default();
    match request.speed {
        Some(speed) if usable(speed) => {
            position.insert(KEY.into(), json!(speed));
        }
        Some(speed) => {
            return Err(serde::de::Error::custom(format!(
                "playback speed {speed} is outside 0.5..=4.0"
            )))
        }
        None => {
            position.remove(KEY);
        }
    }
    serde_json::to_string(&json!({"position": position}))
}

#[cfg(test)]
#[path = "reading_position_speed_tests.rs"]
mod tests;
