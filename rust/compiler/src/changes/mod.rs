//! The screens that a person has changed: the folder of changes with its signatures, records and history, what
//! happens to a change when its screen moves on, and the compiled copies kept for the next start.
//!
//! * `merge`: the line diff, the unified diff and its reverse, the three-way merge.
//! * `signing`: the HMAC-SHA256 signature of a file and its `.sig` sidecar.
//! * `record`: the base a change was made against and the signed record kept beside a change.
//! * `history`: the numbered versions of a screen, with undo, redo and goto.
//! * `decoders`: records and histories read back from their files.
//! * `storage`: the folder of changed files and the history store over it (folder and clock are arguments).
//! * `rules`: which screen a file name belongs to.
//! * `policy`: what to do with a change when its screen has moved on.
//! * `waiting`: the changes of a folder that wait, are applied again or have failed.
//! * `watcher_policy`: which screens changed between two looks at the folder.
//! * `copies`: compiled screens on disk, signed, with a header that says what they were made from.
//! * `drafts`: undo and redo of a skin that is being edited.
//! * `questions`: what the app asks about all of this.

pub mod copies;
pub mod decoders;
pub mod drafts;
pub mod history;
pub mod merge;
pub mod policy;
pub mod questions;
pub mod record;
pub mod rules;
pub mod signing;
pub mod storage;
pub mod waiting;
pub mod watcher_policy;

pub use history::{History, Move, Version};
pub use policy::{Candidate, Outcome, ReconciliationPolicy};
pub use record::{Base, OverrideRecord, State, Versioning};
pub use signing::{OverrideError, Signature, Signer};
pub use storage::{Folder, HistoryStore};
