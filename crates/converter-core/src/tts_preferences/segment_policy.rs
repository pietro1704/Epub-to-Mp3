//! Persisted per-job recovery state: consecutive failures and provider retry deadlines.
use super::TtsPreferences;
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(try_from = "SegmentPolicyState")]
pub struct SegmentPolicy {
    consecutive_failures: usize,
    #[serde(default, skip_serializing_if = "is_zero")]
    recovery_remaining: usize,
    #[serde(default, skip_serializing_if = "is_zero_u64")]
    primary_retry_at_ms: u64,
    #[serde(default, skip_serializing_if = "is_zero_u64")]
    secondary_retry_at_ms: u64,
}
fn is_zero_u64(value: &u64) -> bool {
    *value == 0
}
#[cfg(not(target_arch = "wasm32"))]
fn now_ms() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis()
        .min(u128::from(u64::MAX)) as u64
}
fn is_zero(value: &usize) -> bool {
    *value == 0
}
#[cfg(target_arch = "wasm32")]
fn now_ms() -> u64 {
    js_sys::Date::now().max(0.0).min(u64::MAX as f64) as u64
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct SegmentPolicyState {
    consecutive_failures: usize,
    #[serde(default)]
    recovery_remaining: usize,
    #[serde(default)]
    primary_retry_at_ms: u64,
    #[serde(default)]
    secondary_retry_at_ms: u64,
}
impl TryFrom<SegmentPolicyState> for SegmentPolicy {
    type Error = String;
    fn try_from(state: SegmentPolicyState) -> Result<Self, Self::Error> {
        if state.consecutive_failures > 2 || state.recovery_remaining > 8 {
            return Err("TTS policy state must contain zero to two consecutive failures".into());
        }
        Ok(Self {
            consecutive_failures: state.consecutive_failures,
            recovery_remaining: state.recovery_remaining,
            primary_retry_at_ms: state.primary_retry_at_ms,
            secondary_retry_at_ms: state.secondary_retry_at_ms,
        })
    }
}
impl SegmentPolicy {
    pub fn is_initial(&self) -> bool {
        self.consecutive_failures == 0
            && self.recovery_remaining == 0
            && self.primary_retry_at_ms == 0
            && self.secondary_retry_at_ms == 0
    }

    pub fn primary_succeeded(&mut self) {
        self.consecutive_failures = 0;
        self.recovery_remaining = 0;
        self.primary_retry_at_ms = 0;
    }
    pub fn secondary_succeeded(&mut self) {
        self.secondary_retry_at_ms = 0;
    }
    pub fn should_try_secondary(&self) -> bool {
        self.secondary_retry_at_ms <= now_ms()
    }
    pub fn defer_primary_for(&mut self, delay: std::time::Duration) {
        self.primary_retry_at_ms =
            now_ms().saturating_add(delay.as_millis().min(u128::from(u64::MAX)) as u64);
    }
    pub fn defer_secondary_for(&mut self, delay: std::time::Duration) {
        self.secondary_retry_at_ms =
            now_ms().saturating_add(delay.as_millis().min(u128::from(u64::MAX)) as u64);
    }
    /// Recovery counters are persisted with the job; cancellation never consumes a retry.
    pub fn should_try_primary(&mut self, preferences: &TtsPreferences) -> bool {
        if preferences.continues_native() && self.primary_retry_at_ms > now_ms() {
            return false;
        }
        if preferences.continues_native() && self.recovery_remaining > 0 {
            // Older jobs persisted an eight-segment cooldown. A single
            // fallback segment now bounds recovery latency without probing
            // concurrently or synthesizing throwaway health-check audio.
            self.recovery_remaining = 0;
            false
        } else {
            true
        }
    }
    pub fn provider_failed(
        &mut self,
        cancelled: bool,
        preferences: &TtsPreferences,
    ) -> Result<(), String> {
        if cancelled {
            return Err("Conversion cancelled".into());
        }
        if preferences.continues_native() {
            self.consecutive_failures = (self.consecutive_failures + 1).min(2);
            if self.consecutive_failures >= 2 {
                self.recovery_remaining = 1;
            }
            Ok(())
        } else {
            self.primary_failed(false, preferences.secondary.is_some())
        }
    }
    pub fn primary_failed(&mut self, cancelled: bool, has_secondary: bool) -> Result<(), String> {
        if cancelled {
            return Err("Conversion cancelled".into());
        }
        self.consecutive_failures += 1;
        if self.consecutive_failures >= 3 {
            return Err(
                "Primary voice failed for three consecutive segments; retry conversion".into(),
            );
        }
        if !has_secondary {
            return Err("Primary voice failed and no secondary voice is enabled".into());
        }
        Ok(())
    }
}
