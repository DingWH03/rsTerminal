//! File listing sort / filter helpers for file-manager panes.

use std::cmp::Ordering;

use regex::Regex;
use rsterm_fs::FileEntry;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum FileSortKey {
    #[default]
    Name,
    Size,
    Modified,
}

/// In-memory / recursive name filter options.
#[derive(Debug, Clone, Default)]
pub struct ListingFilter {
    pub query: String,
    pub case_sensitive: bool,
    pub regex: bool,
    pub show_hidden: bool,
}

impl ListingFilter {
    pub fn from_legacy(filter: &str, show_hidden: bool) -> Self {
        Self {
            query: filter.to_string(),
            case_sensitive: false,
            regex: false,
            show_hidden,
        }
    }
}

/// Returns whether `name` matches the filter query (ignores show_hidden).
pub fn name_matches(name: &str, filter: &ListingFilter) -> bool {
    let q = filter.query.trim();
    if q.is_empty() {
        return true;
    }
    if filter.regex {
        let re = if filter.case_sensitive {
            Regex::new(q)
        } else {
            Regex::new(&format!("(?i){q}"))
        };
        match re {
            Ok(re) => re.is_match(name),
            Err(_) => false,
        }
    } else if filter.case_sensitive {
        name.contains(q)
    } else {
        name.to_lowercase().contains(&q.to_lowercase())
    }
}

fn matches_entry(entry: &FileEntry, filter: &ListingFilter) -> bool {
    if !filter.show_hidden && entry.name.starts_with('.') {
        return false;
    }
    // Match against the file basename (last path segment) for nested names.
    let base = entry
        .name
        .rsplit(['/', '\\'])
        .next()
        .unwrap_or(entry.name.as_str());
    name_matches(base, filter)
}

/// Return indices into `all` for the current filtered/sorted view.
///
/// File panes store the canonical entry list once and keep only lightweight
/// indices for the visible projection, avoiding a second clone of every name
/// and metadata string in large directories.
pub fn recompute_entry_indices(
    all: &[FileEntry],
    filter: &ListingFilter,
    sort_key: FileSortKey,
    sort_asc: bool,
) -> Vec<usize> {
    let mut out: Vec<usize> = all
        .iter()
        .enumerate()
        .filter(|(_, entry)| matches_entry(entry, filter))
        .map(|(index, _)| index)
        .collect();
    sort_entry_indices(all, &mut out, sort_key, sort_asc);
    out
}

fn compare_entries(a: &FileEntry, b: &FileEntry, sort_key: FileSortKey) -> Ordering {
    let dir_ord = a.is_dir.cmp(&b.is_dir).reverse();
    if dir_ord != Ordering::Equal {
        return dir_ord;
    }
    match sort_key {
        FileSortKey::Name => a.name.to_lowercase().cmp(&b.name.to_lowercase()),
        FileSortKey::Size => a.size.cmp(&b.size),
        FileSortKey::Modified => a.modified.cmp(&b.modified),
    }
}

pub fn sort_entry_indices(
    all: &[FileEntry],
    out: &mut [usize],
    sort_key: FileSortKey,
    sort_asc: bool,
) {
    out.sort_by(|&left, &right| {
        let primary = match (all.get(left), all.get(right)) {
            (Some(a), Some(b)) => compare_entries(a, b, sort_key),
            _ => left.cmp(&right),
        };
        if sort_asc { primary } else { primary.reverse() }
    });
}

/// Rebuild display `entries` from `all_entries` using filter / sort options.
pub fn recompute_entries(
    all: &[FileEntry],
    filter: &ListingFilter,
    sort_key: FileSortKey,
    sort_asc: bool,
) -> Vec<FileEntry> {
    recompute_entry_indices(all, filter, sort_key, sort_asc)
        .into_iter()
        .filter_map(|index| all.get(index).cloned())
        .collect()
}

pub fn sort_entries(out: &mut [FileEntry], sort_key: FileSortKey, sort_asc: bool) {
    out.sort_by(|a, b| {
        let dir_ord = a.is_dir.cmp(&b.is_dir).reverse();
        if dir_ord != Ordering::Equal {
            return dir_ord;
        }
        let primary = match sort_key {
            FileSortKey::Name => a.name.to_lowercase().cmp(&b.name.to_lowercase()),
            FileSortKey::Size => a.size.cmp(&b.size),
            FileSortKey::Modified => a.modified.cmp(&b.modified),
        };
        if sort_asc { primary } else { primary.reverse() }
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use rsterm_fs::FileEntry;

    #[test]
    fn recompute_basic() {
        let all = vec![
            FileEntry {
                name: "b".into(),
                is_dir: false,
                is_symlink: false,
                size: 2,
                modified: None,
                permissions: None,
                owner: None,
                group: None,
            },
            FileEntry {
                name: "a".into(),
                is_dir: true,
                is_symlink: false,
                size: 0,
                modified: None,
                permissions: None,
                owner: None,
                group: None,
            },
            FileEntry {
                name: ".h".into(),
                is_dir: false,
                is_symlink: false,
                size: 1,
                modified: None,
                permissions: None,
                owner: None,
                group: None,
            },
        ];
        let filter = ListingFilter::from_legacy("", false);
        let out = recompute_entries(&all, &filter, FileSortKey::Name, true);
        assert_eq!(out.len(), 2);
        assert!(out[0].is_dir);
    }

    #[test]
    fn entry_indices_filter_and_sort_without_cloning_entries() {
        let all = vec![
            FileEntry {
                name: "b.txt".into(),
                is_dir: false,
                is_symlink: false,
                size: 2,
                modified: None,
                permissions: None,
                owner: None,
                group: None,
            },
            FileEntry {
                name: "a".into(),
                is_dir: true,
                is_symlink: false,
                size: 0,
                modified: None,
                permissions: None,
                owner: None,
                group: None,
            },
            FileEntry {
                name: ".hidden".into(),
                is_dir: false,
                is_symlink: false,
                size: 1,
                modified: None,
                permissions: None,
                owner: None,
                group: None,
            },
        ];
        let filter = ListingFilter::from_legacy("", false);
        let indices = recompute_entry_indices(&all, &filter, FileSortKey::Name, true);
        assert_eq!(indices, vec![1, 0]);
        assert_eq!(all[indices[0]].name, "a");
        assert_eq!(all[indices[1]].name, "b.txt");
    }

    #[test]
    fn regex_and_case() {
        let filter = ListingFilter {
            query: r"^foo".into(),
            case_sensitive: false,
            regex: true,
            show_hidden: true,
        };
        assert!(name_matches("FooBar", &filter));
        assert!(!name_matches("barFoo", &filter));
    }
}
