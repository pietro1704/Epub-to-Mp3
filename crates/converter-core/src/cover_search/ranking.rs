//! Orders candidates, drops repeats and picks the recommended one.
use super::query::fold;
use super::{CoverCandidate, CoverSource};

const RECOMMENDED_TITLE_PRECISION: f32 = 0.6;

/// A token matches a whole word, or a word cut short by a truncated file name.
fn matches(token: &str, wanted: &[String]) -> bool {
    wanted
        .iter()
        .any(|w| w == token || (w.len() >= 4 && token.starts_with(w.as_str())))
}

struct Score {
    total: f32,
    confident: bool,
}

fn score(candidate: &CoverCandidate, wanted: &[String]) -> Score {
    let title = fold(&candidate.title);
    let author = fold(&candidate.author);
    let share = |tokens: &[String]| {
        if tokens.is_empty() {
            0.0
        } else {
            tokens.iter().filter(|t| matches(t, wanted)).count() as f32 / tokens.len() as f32
        }
    };
    let precision = share(&title);
    let leading = wanted
        .first()
        .is_some_and(|first| title.iter().any(|t| t == first));
    // Larger artwork first when the text match ties.
    let source = match candidate.source {
        CoverSource::Itunes => 0.3,
        CoverSource::OpenLibrary => 0.2,
        CoverSource::GoogleBooks => 0.1,
        CoverSource::Book => 0.0,
    };
    Score {
        total: 3.0 * precision + if leading { 2.0 } else { 0.0 } + 2.0 * share(&author) + source,
        confident: leading && precision >= RECOMMENDED_TITLE_PRECISION,
    }
}

/// Best first, one entry per image. The recommendation is the best confident online
/// match, else the first cover found inside the book, else the best one.
pub(super) fn rank(
    query: &str,
    candidates: Vec<CoverCandidate>,
) -> (Vec<CoverCandidate>, Option<String>) {
    let wanted = fold(query);
    let mut seen = Vec::new();
    let mut scored: Vec<(Score, CoverCandidate)> = Vec::new();
    for candidate in candidates {
        if !seen.contains(&candidate.image) {
            seen.push(candidate.image.clone());
            scored.push((score(&candidate, &wanted), candidate));
        }
    }
    // Stable: ties keep the order each source gave.
    scored.sort_by(|a, b| b.0.total.total_cmp(&a.0.total));
    let recommended = scored
        .iter()
        .find(|(score, c)| score.confident && c.source != CoverSource::Book)
        .or_else(|| scored.iter().find(|(_, c)| c.source == CoverSource::Book))
        .or_else(|| scored.first())
        .map(|(_, c)| c.id.clone());
    (scored.into_iter().map(|(_, c)| c).collect(), recommended)
}
