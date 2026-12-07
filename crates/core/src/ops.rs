use serde::{Deserialize, Serialize};

use crate::id::Id;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum Op {
    CreatePage {
        id: Id,
        title: String,
        journal_day: Option<i32>,
        document_mode: bool,
    },
    RenamePage {
        id: Id,
        title: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        expected_version: Option<i64>,
    },
    DeletePage {
        id: Id,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        expected_version: Option<i64>,
    },
    RestorePage {
        id: Id,
    },
    InsertBlock {
        id: Id,
        page_id: Id,
        parent_id: Option<Id>,
        order_key: String,
        content: String,
    },
    UpdateBlock {
        id: Id,
        content: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        expected_version: Option<i64>,
    },
    MoveBlock {
        id: Id,
        page_id: Id,
        parent_id: Option<Id>,
        order_key: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        expected_version: Option<i64>,
    },
    DeleteBlock {
        id: Id,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        expected_version: Option<i64>,
    },
    RestoreBlock {
        id: Id,
    },
    SetCollapsed {
        id: Id,
        collapsed: bool,
    },
    SetPageFavorite {
        id: Id,
        favorite: bool,
    },
    SetPageShowLinkedRefs {
        id: Id,
        show: bool,
    },
    SetPageShowUnlinkedRefs {
        id: Id,
        show: bool,
    },
    SetPageTracked {
        id: Id,
        tracked: bool,
    },
    SetPageDefaultTag {
        id: Id,
        is_default: bool,
    },
    SetPageDocumentMode {
        id: Id,
        document_mode: bool,
    },
}

impl Op {
    pub fn is_view_state(&self) -> bool {
        matches!(
            self,
            Self::SetCollapsed { .. }
                | Self::SetPageFavorite { .. }
                | Self::SetPageShowLinkedRefs { .. }
                | Self::SetPageShowUnlinkedRefs { .. }
        )
    }

    pub fn without_expected_version(&self) -> Self {
        match self {
            Self::RenamePage { id, title, .. } => Self::RenamePage {
                id: *id,
                title: title.clone(),
                expected_version: None,
            },
            Self::DeletePage { id, .. } => Self::DeletePage {
                id: *id,
                expected_version: None,
            },
            Self::UpdateBlock { id, content, .. } => Self::UpdateBlock {
                id: *id,
                content: content.clone(),
                expected_version: None,
            },
            Self::MoveBlock {
                id,
                page_id,
                parent_id,
                order_key,
                ..
            } => Self::MoveBlock {
                id: *id,
                page_id: *page_id,
                parent_id: *parent_id,
                order_key: order_key.clone(),
                expected_version: None,
            },
            Self::DeleteBlock { id, .. } => Self::DeleteBlock {
                id: *id,
                expected_version: None,
            },
            other => other.clone(),
        }
    }
}
