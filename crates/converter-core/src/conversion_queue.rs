//! Queue and history of the conversions started from the Conversion tab.
//!
//! Every client shows the same list: the conversion running now (the current
//! one), the conversions waiting for their turn, and the finished ones (the
//! history). Clients keep one [`ConversionQueue`] value (they persist its JSON)
//! and change it only through [`ConversionQueue::apply`], so the rules for
//! "what runs next", "what the history keeps" and "what a restart means" live
//! here, not in Swift, Dart or the web.
use serde::{Deserialize, Serialize};
use serde_json::Value;

/// Finished conversions the history keeps; older ones are dropped first.
pub const MAX_FINISHED: usize = 50;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum QueueEntryState {
    Queued,
    Running,
    /// Waits in its place in the queue but is never picked as `next` until it
    /// is resumed. A running conversion that is paused stops (the client stops
    /// its job) and keeps its progress.
    Paused,
    Completed,
    Failed,
    Cancelled,
}

impl QueueEntryState {
    pub fn is_finished(self) -> bool {
        matches!(self, Self::Completed | Self::Failed | Self::Cancelled)
    }

    /// Queued or paused: it still has its turn in the waiting list.
    pub fn is_waiting(self) -> bool {
        matches!(self, Self::Queued | Self::Paused)
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct QueueEntry {
    pub id: String,
    /// What the row shows (the book title or file name).
    pub title: String,
    /// What the client converts (a file path or a library book id); opaque here.
    pub source: String,
    /// The options this conversion was queued with; opaque here, returned unchanged.
    #[serde(default)]
    pub payload: Value,
    pub state: QueueEntryState,
    /// Share of the conversion done, from 0 to 1.
    #[serde(default)]
    pub progress: f64,
    /// Execution identity for this entry. Legacy rows start at zero.
    #[serde(default, skip_serializing_if = "attempt_is_zero")]
    pub attempt: u32,
    /// The conversion job, once it finished.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub job_id: Option<String>,
    /// Interrupted job whose artifacts can be recovered by the next attempt.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub resume_job_id: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

fn attempt_is_zero(attempt: &u32) -> bool {
    *attempt == 0
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
pub struct NewQueueEntry {
    pub id: String,
    pub title: String,
    pub source: String,
    #[serde(default)]
    pub payload: Value,
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum QueueEvent {
    /// Puts a conversion at the end of the queue. A repeated id is ignored.
    Add {
        entry: NewQueueEntry,
    },
    /// The client began this conversion. Only one runs at a time.
    Start {
        id: String,
    },
    Progress {
        id: String,
        #[serde(default)]
        attempt: Option<u32>,
        ratio: f64,
    },
    Complete {
        id: String,
        #[serde(default)]
        attempt: Option<u32>,
        job_id: String,
    },
    Fail {
        id: String,
        #[serde(default)]
        attempt: Option<u32>,
        error: String,
    },
    /// A waiting or running conversion stops and stays in the history.
    Cancel {
        id: String,
        #[serde(default)]
        attempt: Option<u32>,
    },
    /// Takes a conversion that is not running out of the list.
    Remove {
        id: String,
    },
    /// Moves a waiting (queued or paused) conversion to position `to` of the
    /// waiting list, counted from 0 without it; a larger `to` moves it last.
    /// The running conversion and the history keep their places.
    Move {
        id: String,
        to: usize,
    },
    /// A queued or running conversion keeps its place but does not run until
    /// it is resumed. Late progress, completion, failure or cancellation from
    /// the job it stopped are ignored.
    Pause {
        id: String,
        #[serde(default)]
        job_id: Option<String>,
    },
    /// A paused conversion waits for its turn again, in the same place.
    Resume {
        id: String,
    },
    ClearFinished,
    /// The app started again: a conversion that was running did not finish.
    Recover,
}

/// What the list renders and what the client does next.
#[derive(Debug, Clone, Default, PartialEq, Serialize)]
pub struct QueueSummary {
    /// The running conversion, highlighted in the list.
    pub current: Option<String>,
    /// The conversion to start now: the first queued one (paused ones are
    /// skipped) while nothing runs. Clients start exactly this one.
    pub next: Option<String>,
    pub queued: usize,
    /// Waiting conversions that are paused; they keep their place in `order`.
    pub paused: usize,
    pub finished: usize,
    /// Display order: the running one, the waiting ones in turn, then the
    /// history with the newest first.
    pub order: Vec<String>,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct ConversionQueue {
    /// Oldest first.
    #[serde(default)]
    pub entries: Vec<QueueEntry>,
}

impl ConversionQueue {
    pub fn apply(&mut self, event: QueueEvent) {
        use QueueEvent as Event;
        match event {
            Event::Add { entry } => {
                if entry.id.is_empty() || self.entries.iter().any(|known| known.id == entry.id) {
                    return;
                }
                self.entries.push(QueueEntry {
                    id: entry.id,
                    title: entry.title,
                    source: entry.source,
                    payload: entry.payload,
                    state: QueueEntryState::Queued,
                    progress: 0.0,
                    attempt: 0,
                    job_id: None,
                    resume_job_id: None,
                    error: None,
                });
                self.trim_history();
            }
            Event::Start { id } => {
                let busy = self.running().is_some();
                if let Some(entry) = self.waiting_mut(&id).filter(|_| !busy) {
                    entry.state = QueueEntryState::Running;
                }
            }
            Event::Progress { id, attempt, ratio } => {
                if let Some(entry) = self
                    .active_attempt_mut(&id, attempt)
                    .filter(|entry| entry.state == QueueEntryState::Running)
                {
                    // `max` also discards a NaN ratio.
                    entry.progress = ratio.max(entry.progress).min(1.0);
                }
            }
            Event::Complete {
                id,
                attempt,
                job_id,
            } => {
                if let Some(entry) = self
                    .active_attempt_mut(&id, attempt)
                    .filter(|entry| entry.state == QueueEntryState::Running)
                {
                    entry.state = QueueEntryState::Completed;
                    entry.progress = 1.0;
                    entry.job_id = Some(job_id);
                    entry.resume_job_id = None;
                }
                self.trim_history();
            }
            Event::Fail { id, attempt, error } => {
                if let Some(entry) = self.active_attempt_mut(&id, attempt) {
                    entry.state = QueueEntryState::Failed;
                    entry.error = Some(error);
                    entry.resume_job_id = None;
                }
                self.trim_history();
            }
            Event::Cancel { id, attempt } => {
                if let Some(entry) = self.active_attempt_mut(&id, attempt) {
                    entry.state = QueueEntryState::Cancelled;
                    entry.resume_job_id = None;
                }
                self.trim_history();
            }
            Event::Remove { id } => self
                .entries
                .retain(|entry| entry.id != id || entry.state == QueueEntryState::Running),
            Event::Move { id, to } => self.move_waiting(&id, to),
            Event::Pause { id, job_id } => {
                if let Some(entry) = self.active_mut(&id) {
                    if entry.state == QueueEntryState::Running {
                        let Some(next_attempt) = entry.attempt.checked_add(1) else {
                            return;
                        };
                        entry.attempt = next_attempt;
                        entry.resume_job_id = job_id.filter(|id| !id.is_empty());
                    }
                    entry.state = QueueEntryState::Paused;
                }
            }
            Event::Resume { id } => {
                if let Some(entry) = self
                    .entries
                    .iter_mut()
                    .find(|entry| entry.id == id && entry.state == QueueEntryState::Paused)
                {
                    entry.state = QueueEntryState::Queued;
                }
            }
            Event::ClearFinished => self.entries.retain(|entry| !entry.state.is_finished()),
            Event::Recover => {
                for entry in &mut self.entries {
                    if entry.state == QueueEntryState::Running {
                        entry.state = QueueEntryState::Cancelled;
                        entry.resume_job_id = None;
                    }
                }
            }
        }
    }

    pub fn summary(&self) -> QueueSummary {
        let running = self.running().map(|entry| entry.id.clone());
        let waiting = self.entries.iter().filter(|entry| entry.state.is_waiting());
        let queued = waiting
            .clone()
            .filter(|entry| entry.state == QueueEntryState::Queued);
        let finished = self
            .entries
            .iter()
            .rev()
            .filter(|entry| entry.state.is_finished());
        let order = running
            .iter()
            .cloned()
            .chain(waiting.clone().map(|entry| entry.id.clone()))
            .chain(finished.clone().map(|entry| entry.id.clone()))
            .collect();
        QueueSummary {
            next: if running.is_none() {
                queued.clone().next().map(|entry| entry.id.clone())
            } else {
                None
            },
            current: running,
            queued: queued.count(),
            paused: self
                .entries
                .iter()
                .filter(|entry| entry.state == QueueEntryState::Paused)
                .count(),
            finished: finished.count(),
            order,
        }
    }

    fn running(&self) -> Option<&QueueEntry> {
        self.entries
            .iter()
            .find(|entry| entry.state == QueueEntryState::Running)
    }

    fn move_waiting(&mut self, id: &str, to: usize) {
        let positions: Vec<usize> = self
            .entries
            .iter()
            .enumerate()
            .filter_map(|(index, entry)| entry.state.is_waiting().then_some(index))
            .collect();
        let Some(from) = positions
            .iter()
            .position(|&index| self.entries[index].id == id)
        else {
            return;
        };
        let to = to.min(positions.len() - 1);
        if from < to {
            for pair in positions[from..=to].windows(2) {
                self.entries.swap(pair[0], pair[1]);
            }
        } else {
            for pair in positions[to..=from].windows(2).rev() {
                self.entries.swap(pair[0], pair[1]);
            }
        }
    }

    fn waiting_mut(&mut self, id: &str) -> Option<&mut QueueEntry> {
        self.entries
            .iter_mut()
            .find(|entry| entry.id == id && entry.state == QueueEntryState::Queued)
    }

    // Older clients omit the attempt; they can still update the original run.
    fn active_attempt_mut(&mut self, id: &str, attempt: Option<u32>) -> Option<&mut QueueEntry> {
        self.active_mut(id)
            .filter(|entry| entry.attempt == attempt.unwrap_or_default())
    }

    fn active_mut(&mut self, id: &str) -> Option<&mut QueueEntry> {
        self.entries.iter_mut().find(|entry| {
            entry.id == id
                && matches!(
                    entry.state,
                    QueueEntryState::Queued | QueueEntryState::Running
                )
        })
    }

    fn trim_history(&mut self) {
        let mut excess = self
            .entries
            .iter()
            .filter(|entry| entry.state.is_finished())
            .count()
            .saturating_sub(MAX_FINISHED);
        self.entries.retain(|entry| {
            if excess > 0 && entry.state.is_finished() {
                excess -= 1;
                false
            } else {
                true
            }
        });
    }
}

/// JSON in, JSON out: `{state?: {entries}, events: [..]}` is applied in order
/// and the answer is `{entries, summary}`.
pub fn conversion_queue_json(request: &str) -> Result<String, serde_json::Error> {
    #[derive(Deserialize)]
    struct Request {
        #[serde(default)]
        state: ConversionQueue,
        #[serde(default)]
        events: Vec<QueueEvent>,
    }
    let Request { mut state, events } = serde_json::from_str(request)?;
    for event in events {
        state.apply(event);
    }
    serde_json::to_string(&serde_json::json!({
        "entries": state.entries,
        "summary": state.summary(),
    }))
}

#[cfg(test)]
mod tests {
    use super::QueueEvent::*;
    use super::*;

    fn add(id: &str) -> QueueEvent {
        Add {
            entry: NewQueueEntry {
                id: id.into(),
                title: format!("Book {id}"),
                source: format!("/books/{id}.epub"),
                payload: Value::Null,
            },
        }
    }

    fn queue(events: Vec<QueueEvent>) -> ConversionQueue {
        let mut queue = ConversionQueue::default();
        for event in events {
            queue.apply(event);
        }
        queue
    }

    fn states(queue: &ConversionQueue) -> Vec<(&str, QueueEntryState)> {
        queue
            .entries
            .iter()
            .map(|entry| (entry.id.as_str(), entry.state))
            .collect()
    }

    #[test]
    fn an_added_conversion_waits_and_does_not_start_by_itself() {
        let queue = queue(vec![add("a")]);
        assert_eq!(states(&queue), [("a", QueueEntryState::Queued)]);
        let summary = queue.summary();
        assert_eq!((summary.current, summary.next), (None, Some("a".into())));
    }

    #[test]
    fn one_conversion_runs_at_a_time_and_the_next_follows_in_order() {
        let mut queue = queue(vec![add("a"), add("b"), add("c")]);
        queue.apply(Start { id: "a".into() });
        queue.apply(Start { id: "b".into() });
        assert_eq!(
            states(&queue),
            [
                ("a", QueueEntryState::Running),
                ("b", QueueEntryState::Queued),
                ("c", QueueEntryState::Queued)
            ]
        );
        let summary = queue.summary();
        assert_eq!(summary.current.as_deref(), Some("a"));
        assert_eq!(summary.next, None, "nothing starts while one runs");
        queue.apply(Complete {
            id: "a".into(),
            attempt: None,
            job_id: "job-a".into(),
        });
        assert_eq!(queue.summary().next.as_deref(), Some("b"));
        assert_eq!(queue.entries[0].job_id.as_deref(), Some("job-a"));
        assert_eq!(queue.entries[0].progress, 1.0);
    }

    #[test]
    fn the_list_shows_current_then_waiting_then_history_newest_first() {
        let mut queue = queue(vec![add("a"), add("b"), add("c"), add("d")]);
        queue.apply(Start { id: "a".into() });
        queue.apply(Complete {
            id: "a".into(),
            attempt: None,
            job_id: "j".into(),
        });
        queue.apply(Start { id: "b".into() });
        queue.apply(Fail {
            id: "b".into(),
            attempt: None,
            error: "boom".into(),
        });
        queue.apply(Start { id: "c".into() });
        let summary = queue.summary();
        assert_eq!(summary.order, ["c", "d", "b", "a"]);
        assert_eq!((summary.queued, summary.finished), (1, 2));
        assert_eq!(queue.entries[1].error.as_deref(), Some("boom"));
    }

    #[test]
    fn progress_never_goes_back_and_only_counts_while_running() {
        let mut queue = queue(vec![add("a")]);
        queue.apply(Progress {
            id: "a".into(),
            attempt: None,
            ratio: 0.5,
        });
        assert_eq!(queue.entries[0].progress, 0.0, "a waiting entry has none");
        queue.apply(Start { id: "a".into() });
        for ratio in [0.4, 0.2, f64::NAN, 7.0] {
            queue.apply(Progress {
                id: "a".into(),
                attempt: None,
                ratio,
            });
        }
        assert_eq!(queue.entries[0].progress, 1.0);
    }

    #[test]
    fn cancel_keeps_the_conversion_in_the_history_and_frees_the_slot() {
        let mut queue = queue(vec![add("a"), add("b")]);
        queue.apply(Start { id: "a".into() });
        queue.apply(Cancel {
            id: "a".into(),
            attempt: None,
        });
        queue.apply(Cancel {
            id: "b".into(),
            attempt: None,
        });
        assert_eq!(
            states(&queue),
            [
                ("a", QueueEntryState::Cancelled),
                ("b", QueueEntryState::Cancelled)
            ]
        );
        queue.apply(Complete {
            id: "a".into(),
            attempt: None,
            job_id: "late".into(),
        });
        assert_eq!(queue.entries[0].state, QueueEntryState::Cancelled);
        assert_eq!(queue.summary().current, None);
    }

    #[test]
    fn a_running_conversion_is_not_removed_but_the_rest_can_be() {
        let mut queue = queue(vec![add("a"), add("b"), add("c")]);
        queue.apply(Start { id: "a".into() });
        queue.apply(Remove { id: "a".into() });
        queue.apply(Remove { id: "b".into() });
        assert_eq!(
            states(&queue),
            [
                ("a", QueueEntryState::Running),
                ("c", QueueEntryState::Queued)
            ]
        );
        queue.apply(Cancel {
            id: "a".into(),
            attempt: None,
        });
        queue.apply(ClearFinished);
        assert_eq!(states(&queue), [("c", QueueEntryState::Queued)]);
    }

    #[test]
    fn a_repeated_id_is_ignored_and_a_restart_cancels_the_running_one() {
        let mut queue = queue(vec![add("a"), add("a"), add("b")]);
        assert_eq!(queue.entries.len(), 2);
        queue.apply(Start { id: "a".into() });
        queue.apply(Recover);
        assert_eq!(
            states(&queue),
            [
                ("a", QueueEntryState::Cancelled),
                ("b", QueueEntryState::Queued)
            ]
        );
        assert_eq!(queue.summary().next.as_deref(), Some("b"));
    }

    #[test]
    fn the_history_keeps_the_newest_finished_conversions() {
        let mut queue = ConversionQueue::default();
        for index in 0..MAX_FINISHED + 5 {
            let id = index.to_string();
            queue.apply(add(&id));
            queue.apply(Start { id: id.clone() });
            queue.apply(Complete {
                id,
                attempt: None,
                job_id: "j".into(),
            });
        }
        assert_eq!(queue.entries.len(), MAX_FINISHED);
        assert_eq!(queue.entries[0].id, "5");
    }

    fn ids(queue: &ConversionQueue) -> Vec<String> {
        queue.summary().order
    }

    fn move_to(id: &str, to: usize) -> QueueEvent {
        Move { id: id.into(), to }
    }

    #[test]
    fn a_waiting_conversion_moves_within_the_waiting_list() {
        let mut queue = queue(vec![add("a"), add("b"), add("c"), add("d")]);
        queue.apply(Start { id: "a".into() });
        queue.apply(move_to("d", 0));
        assert_eq!(ids(&queue), ["a", "d", "b", "c"]);
        queue.apply(move_to("d", 1));
        assert_eq!(ids(&queue), ["a", "b", "d", "c"]);
        queue.apply(move_to("b", 99));
        assert_eq!(
            ids(&queue),
            ["a", "d", "c", "b"],
            "a large position moves it last"
        );
        queue.apply(move_to("a", 3));
        assert_eq!(
            ids(&queue),
            ["a", "d", "c", "b"],
            "the running one keeps its place"
        );
        queue.apply(Complete {
            id: "a".into(),
            attempt: None,
            job_id: "j".into(),
        });
        assert_eq!(
            queue.summary().next.as_deref(),
            Some("d"),
            "the next follows the new order"
        );
        queue.apply(move_to("a", 0));
        assert_eq!(
            ids(&queue),
            ["d", "c", "b", "a"],
            "the history keeps its place"
        );
    }

    #[test]
    fn a_paused_conversion_keeps_its_place_and_is_skipped_until_resumed() {
        let mut queue = queue(vec![add("a"), add("b"), add("c")]);
        queue.apply(Pause {
            id: "a".into(),
            job_id: None,
        });
        let summary = queue.summary();
        assert_eq!(summary.order, ["a", "b", "c"]);
        assert_eq!(summary.next.as_deref(), Some("b"));
        assert_eq!((summary.queued, summary.paused), (2, 1));
        queue.apply(Start { id: "a".into() });
        assert_eq!(
            queue.entries[0].state,
            QueueEntryState::Paused,
            "a paused one never starts"
        );
        queue.apply(Resume { id: "a".into() });
        assert_eq!(queue.summary().next.as_deref(), Some("a"));
        assert_eq!(queue.summary().paused, 0);
    }

    #[test]
    fn pausing_the_running_conversion_frees_the_slot_and_ignores_its_late_events() {
        let mut queue = queue(vec![add("a"), add("b")]);
        queue.apply(Start { id: "a".into() });
        queue.apply(Progress {
            id: "a".into(),
            attempt: None,
            ratio: 0.4,
        });
        queue.apply(Pause {
            id: "a".into(),
            job_id: None,
        });
        let summary = queue.summary();
        assert_eq!(
            (summary.current, summary.next.as_deref()),
            (None, Some("b"))
        );
        assert_eq!(summary.order, ["a", "b"]);
        // The stopped job reports late; none of it reaches the paused entry.
        queue.apply(Progress {
            id: "a".into(),
            attempt: None,
            ratio: 0.9,
        });
        queue.apply(Cancel {
            id: "a".into(),
            attempt: None,
        });
        queue.apply(Fail {
            id: "a".into(),
            attempt: None,
            error: "stopped".into(),
        });
        queue.apply(Complete {
            id: "a".into(),
            attempt: None,
            job_id: "late".into(),
        });
        assert_eq!(queue.entries[0].state, QueueEntryState::Paused);
        assert_eq!(
            queue.entries[0].progress, 0.4,
            "progress is kept, not advanced"
        );
        assert_eq!(queue.entries[0].job_id, None);
        queue.apply(Start { id: "b".into() });
        queue.apply(Resume { id: "a".into() });
        assert_eq!(
            queue.summary().next,
            None,
            "a resumed one waits for the running one"
        );
        queue.apply(Recover);
        assert_eq!(
            queue.entries[0].state,
            QueueEntryState::Queued,
            "a restart keeps the resumed one"
        );
        assert_eq!(queue.summary().next.as_deref(), Some("a"));
    }

    #[test]
    fn a_paused_conversion_can_be_moved_and_removed_but_not_resumed_twice() {
        let mut queue = queue(vec![add("a"), add("b"), add("c")]);
        queue.apply(Pause {
            id: "c".into(),
            job_id: None,
        });
        queue.apply(move_to("c", 0));
        assert_eq!(ids(&queue), ["c", "a", "b"]);
        assert_eq!(queue.summary().next.as_deref(), Some("a"));
        queue.apply(Resume { id: "b".into() });
        assert_eq!(
            queue.entries.iter().find(|e| e.id == "b").unwrap().state,
            QueueEntryState::Queued
        );
        queue.apply(Remove { id: "c".into() });
        assert_eq!(ids(&queue), ["a", "b"]);
        queue.apply(Pause {
            id: "missing".into(),
            job_id: None,
        });
        queue.apply(move_to("missing", 0));
        assert_eq!(ids(&queue), ["a", "b"]);
    }

    #[test]
    fn finished_conversions_are_not_paused_resumed_or_moved() {
        let mut queue = queue(vec![add("a"), add("b")]);
        queue.apply(Start { id: "a".into() });
        queue.apply(Fail {
            id: "a".into(),
            attempt: None,
            error: "boom".into(),
        });
        queue.apply(Pause {
            id: "a".into(),
            job_id: None,
        });
        queue.apply(Resume { id: "a".into() });
        queue.apply(move_to("a", 0));
        assert_eq!(
            states(&queue),
            [
                ("a", QueueEntryState::Failed),
                ("b", QueueEntryState::Queued)
            ]
        );
        assert_eq!(ids(&queue), ["b", "a"]);
    }

    #[test]
    fn a_prior_attempt_cannot_change_the_same_entry_after_it_resumes() {
        let mut queue = queue(vec![
            add("a"),
            Start { id: "a".into() },
            Pause {
                id: "a".into(),
                job_id: None,
            },
            Resume { id: "a".into() },
        ]);
        queue.apply(Fail {
            id: "a".into(),
            attempt: None,
            error: "stale".into(),
        });
        assert_eq!(queue.summary().next.as_deref(), Some("a"));
        queue.apply(Start { id: "a".into() });
        queue.apply(Progress {
            id: "a".into(),
            attempt: Some(0),
            ratio: 0.9,
        });
        queue.apply(Cancel {
            id: "a".into(),
            attempt: Some(0),
        });
        queue.apply(Complete {
            id: "a".into(),
            attempt: None,
            job_id: "stale".into(),
        });
        assert_eq!(queue.summary().current.as_deref(), Some("a"));
        assert_eq!(queue.entries[0].progress, 0.0);
        let attempt = Some(queue.entries[0].attempt);
        queue.apply(Progress {
            id: "a".into(),
            attempt,
            ratio: 0.3,
        });
        assert_eq!(queue.entries[0].progress, 0.3);
        queue.apply(Complete {
            id: "a".into(),
            attempt,
            job_id: "current".into(),
        });
        assert_eq!(queue.entries[0].job_id.as_deref(), Some("current"));
    }

    #[test]
    fn json_round_trips_the_state_and_the_opaque_payload() {
        let first = conversion_queue_json(
            r#"{"events":[{"type":"add","entry":{"id":"a","title":"A","source":"/a.epub","payload":{"chapters":"1-3"}}},{"type":"start","id":"a"}]}"#,
        )
        .unwrap();
        let first: Value = serde_json::from_str(&first).unwrap();
        let second = conversion_queue_json(
            &serde_json::json!({"state": {"entries": first["entries"]}, "events": [
                {"type": "complete", "id": "a", "job_id": "job-1"}
            ]})
            .to_string(),
        )
        .unwrap();
        let second: Value = serde_json::from_str(&second).unwrap();
        assert_eq!(second["entries"][0]["payload"]["chapters"], "1-3");
        assert_eq!(second["entries"][0]["state"], "completed");
        assert_eq!(second["summary"]["finished"], 1);
    }
}
