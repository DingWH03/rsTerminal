//! File listing sort / filter helpers for file-manager panes.

use std::cmp::Reverse;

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

/// Precompiled name filter reused across a directory or recursive search.
pub struct NameMatcher {
    query: String,
    query_lower: String,
    case_sensitive: bool,
    regex_filter: bool,
    regex: Option<Regex>,
}

impl NameMatcher {
    pub fn new(filter: &ListingFilter) -> Self {
        let query = filter.query.trim().to_string();
        let query_lower = query.to_lowercase();
        let (regex_filter, regex) = if filter.regex && !query.is_empty() {
            let pattern = if filter.case_sensitive {
                query.clone()
            } else {
                format!("(?i){query}")
            };
            (true, Regex::new(&pattern).ok())
        } else {
            (false, None)
        };
        Self {
            query,
            query_lower,
            case_sensitive: filter.case_sensitive,
            regex_filter,
            regex,
        }
    }

    pub fn is_match(&self, name: &str) -> bool {
        if self.query.is_empty() {
            return true;
        }
        if self.regex_filter {
            return self.regex.as_ref().is_some_and(|re| re.is_match(name));
        }
        if self.case_sensitive {
            return name.contains(&self.query);
        }
        if name.is_ascii() && self.query_lower.is_ascii() {
            let needle = self.query_lower.as_bytes();
            if needle.is_empty() {
                return true;
            }
            return name
                .as_bytes()
                .windows(needle.len())
                .any(|window| window.eq_ignore_ascii_case(needle));
        }
        name.to_lowercase().contains(&self.query_lower)
    }
}

/// Returns whether `name` matches the filter query (ignores show_hidden).
pub fn name_matches(name: &str, filter: &ListingFilter) -> bool {
    NameMatcher::new(filter).is_match(name)
}

fn matches_entry(entry: &FileEntry, matcher: &NameMatcher, show_hidden: bool) -> bool {
    if !show_hidden && entry.name.starts_with('.') {
        return false;
    }
    // Match against the file basename (last path segment) for nested names.
    let base = entry
        .name
        .rsplit(['/', '\\'])
        .next()
        .unwrap_or(entry.name.as_str());
    matcher.is_match(base)
}

#[derive(PartialEq, Eq, PartialOrd, Ord)]
enum PreparedValue {
    Name(String),
    Size(u64),
    Modified(Option<std::time::SystemTime>),
}

fn prepared_value(entry: &FileEntry, sort_key: FileSortKey) -> PreparedValue {
    match sort_key {
        FileSortKey::Name => PreparedValue::Name(entry.name.to_lowercase()),
        FileSortKey::Size => PreparedValue::Size(entry.size),
        FileSortKey::Modified => PreparedValue::Modified(entry.modified),
    }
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
    let matcher = NameMatcher::new(filter);
    let mut out: Vec<usize> = all
        .iter()
        .enumerate()
        .filter(|(_, entry)| matches_entry(entry, &matcher, filter.show_hidden))
        .map(|(index, _)| index)
        .collect();
    sort_entry_indices(all, &mut out, sort_key, sort_asc);
    out
}

pub fn sort_entry_indices(
    all: &[FileEntry],
    out: &mut [usize],
    sort_key: FileSortKey,
    sort_asc: bool,
) {
    if sort_asc {
        out.sort_by_cached_key(|&index| {
            all.get(index)
                .map(|entry| (!entry.is_dir, prepared_value(entry, sort_key)))
        });
    } else {
        out.sort_by_cached_key(|&index| {
            all.get(index)
                .map(|entry| (entry.is_dir, Reverse(prepared_value(entry, sort_key))))
        });
    }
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
    if sort_asc {
        out.sort_by_cached_key(|entry| (!entry.is_dir, prepared_value(entry, sort_key)));
    } else {
        out.sort_by_cached_key(|entry| (entry.is_dir, Reverse(prepared_value(entry, sort_key))));
    }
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
