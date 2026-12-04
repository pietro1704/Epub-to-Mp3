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
    Completed,
    Failed,
    Cancelled,
}

impl QueueEntryState {
    pub fn is_finished(self) -> bool {
        matches!(self, Self::Completed | Self::Failed | Self::Cancelled)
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
    /// The conversion job, once it finished.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub job_id: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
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
        ratio: f64,
    },
    Complete {
        id: String,
        job_id: String,
    },
    Fail {
        id: String,
        error: String,
    },
    /// A waiting or running conversion stops and stays in the history.
    Cancel {
        id: String,
    },
    /// Takes a conversion that is not running out of the list.
    Remove {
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
    /// The conversion to start now: the first waiting one while nothing runs.
    pub next: Option<String>,
    pub queued: usize,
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
                    job_id: None,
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
            Event::Progress { id, ratio } => {
                if let Some(entry) = self.running_mut(&id) {
                    // `max` also discards a NaN ratio.
                    entry.progress = ratio.max(entry.progress).min(1.0);
                }
            }
            Event::Complete { id, job_id } => {
                if let Some(entry) = self.running_mut(&id) {
                    entry.state = QueueEntryState::Completed;
                    entry.progress = 1.0;
                    entry.job_id = Some(job_id);
                }
                self.trim_history();
            }
            Event::Fail { id, error } => {
                if let Some(entry) = self.active_mut(&id) {
                    entry.state = QueueEntryState::Failed;
                    entry.error = Some(error);
                }
                self.trim_history();
            }
            Event::Cancel { id } => {
                if let Some(entry) = self.active_mut(&id) {
                    entry.state = QueueEntryState::Cancelled;
                }
                self.trim_history();
            }
            Event::Remove { id } => self
                .entries
                .retain(|entry| entry.id != id || entry.state == QueueEntryState::Running),
            Event::ClearFinished => self.entries.retain(|entry| !entry.state.is_finished()),
            Event::Recover => {
                for entry in &mut self.entries {
                    if entry.state == QueueEntryState::Running {
                        entry.state = QueueEntryState::Cancelled;
                    }
                }
            }
        }
    }

    pub fn summary(&self) -> QueueSummary {
        let running = self.running().map(|entry| entry.id.clone());
        let waiting = self
            .entries
            .iter()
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
                waiting.clone().next().map(|entry| entry.id.clone())
            } else {
                None
            },
            current: running,
            queued: waiting.count(),
            finished: finished.count(),
            order,
        }
    }

    fn running(&self) -> Option<&QueueEntry> {
        self.entries
            .iter()
            .find(|entry| entry.state == QueueEntryState::Running)
    }

    fn running_mut(&mut self, id: &str) -> Option<&mut QueueEntry> {
        self.entries
            .iter_mut()
            .find(|entry| entry.id == id && entry.state == QueueEntryState::Running)
    }

    fn waiting_mut(&mut self, id: &str) -> Option<&mut QueueEntry> {
        self.entries
            .iter_mut()
            .find(|entry| entry.id == id && entry.state == QueueEntryState::Queued)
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
            job_id: "j".into(),
        });
        queue.apply(Start { id: "b".into() });
        queue.apply(Fail {
            id: "b".into(),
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
            ratio: 0.5,
        });
        assert_eq!(queue.entries[0].progress, 0.0, "a waiting entry has none");
        queue.apply(Start { id: "a".into() });
        for ratio in [0.4, 0.2, f64::NAN, 7.0] {
            queue.apply(Progress {
                id: "a".into(),
                ratio,
            });
        }
        assert_eq!(queue.entries[0].progress, 1.0);
    }

    #[test]
    fn cancel_keeps_the_conversion_in_the_history_and_frees_the_slot() {
        let mut queue = queue(vec![add("a"), add("b")]);
        queue.apply(Start { id: "a".into() });
        queue.apply(Cancel { id: "a".into() });
        queue.apply(Cancel { id: "b".into() });
        assert_eq!(
            states(&queue),
            [
                ("a", QueueEntryState::Cancelled),
                ("b", QueueEntryState::Cancelled)
            ]
        );
        queue.apply(Complete {
            id: "a".into(),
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
        queue.apply(Cancel { id: "a".into() });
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
                job_id: "j".into(),
            });
        }
        assert_eq!(queue.entries.len(), MAX_FINISHED);
        assert_eq!(queue.entries[0].id, "5");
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
