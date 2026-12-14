//! Chapter heading/text projection and canonical TOC hierarchy mapping.
//!
//! - `toc_titles`: TOC titles, levels and hierarchy indices.
//! - `markup`: element classification and inline references.
//! - `blocks`: block extraction onto the normalized text axis.
//! - `notes`: note references and anchor positions on that axis.
mod blocks;
mod markup;
mod notes;
#[cfg(test)]
mod tests;
mod toc_titles;

pub(super) use blocks::block_classes;
pub(crate) use blocks::{html_language_spans, html_to_text_projection};
pub(super) use markup::{first_heading, is_note_label, push_reference};
pub(super) use notes::{anchor_positions, note_positions};
pub(super) use toc_titles::{compact_levels, hierarchy_indices, toc_levels, toc_qualified_title};
