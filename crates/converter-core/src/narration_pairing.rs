//! Keeps the reader paired with the narration. A manual page turn suspends
//! following until the reader asks for it; the narrated page showing again
//! does not resume it.

#[derive(Debug, Default)]
pub struct NarrationPairing {
    suspended: bool,
}

impl NarrationPairing {
    pub fn suspend_after_manual_turn(&mut self) {
        self.suspended = true;
    }

    pub fn resume(&mut self) {
        self.suspended = false;
    }

    pub fn suspended(&self) -> bool {
        self.suspended
    }

    /// The page to turn to, or `None` to stay where the reader is.
    pub fn target_page(&mut self, shown: u32, narrated: Option<u32>, follow: bool) -> Option<u32> {
        let narrated = narrated?;
        if narrated == shown {
            return None;
        }
        (follow && !self.suspended).then_some(narrated)
    }
}
