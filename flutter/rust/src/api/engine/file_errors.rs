//! User-facing summaries for filesystem operations.
//!
//! Raw SFTP/IO errors are written to the log with operation context; callers
//! receive a short explanation that does not expose protocol/implementation
//! details such as `Failure: Failure` or OS error numbers.

fn subject(is_dir: Option<bool>) -> &'static str {
    match is_dir {
        Some(true) => "folder",
        Some(false) => "file",
        None => "item",
    }
}

pub(super) fn describe_file_error(action: &str, raw: &str, is_dir: Option<bool>) -> String {
    let lower = raw.to_ascii_lowercase();
    let subject = subject(is_dir);
    if lower.contains("permission denied")
        || lower.contains("access denied")
        || lower.contains("operation not permitted")
    {
        return format!("Could not {action} the {subject}: permission denied.");
    }
    if lower.contains("not empty") {
        return format!("Could not {action} the {subject}: the {subject} is not empty.");
    }
    if lower.contains("already exists") {
        return format!("Could not {action} the {subject}: that name already exists.");
    }
    if lower.contains("no such file")
        || lower.contains("not found")
        || lower.contains("does not exist")
    {
        return format!("Could not {action} the {subject}: it no longer exists.");
    }
    if lower.contains("timed out") || lower.contains("timeout") {
        return format!("Could not {action} the {subject}: the remote file service timed out.");
    }
    if lower.contains("unavailable") || lower.contains("sftp thread stopped") {
        return format!(
            "Could not {action} the {subject}: the remote file service is unavailable."
        );
    }
    if lower.contains("in use") || lower.contains("busy") || lower.contains("being used") {
        return format!("Could not {action} the {subject}: it is in use by another program.");
    }
    match action {
        "delete" => format!(
            "Could not delete the {subject}: it may be in use or you may not have permission."
        ),
        "rename" => format!(
            "Could not rename the {subject}: the name may already exist or you may not have permission."
        ),
        "open" => format!(
            "Could not open the {subject}: it may not exist or you may not have permission."
        ),
        _ => format!("Could not {action} the {subject}."),
    }
}

pub(super) fn log_file_error(
    action: &str,
    context: &str,
    raw: &str,
    is_dir: Option<bool>,
) -> String {
    log::warn!("{action} failed ({context}): {raw}");
    describe_file_error(action, raw, is_dir)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn summarizes_common_errors_without_protocol_details() {
        assert_eq!(
            describe_file_error("delete", "Failure: Permission denied", Some(true)),
            "Could not delete the folder: permission denied."
        );
        assert_eq!(
            describe_file_error("delete", "Directory not empty", Some(true)),
            "Could not delete the folder: the folder is not empty."
        );
        assert_eq!(
            describe_file_error("delete", "Failure: Failure", Some(true)),
            "Could not delete the folder: it may be in use or you may not have permission."
        );
        assert_eq!(
            describe_file_error("rename", "Failure", Some(false)),
            "Could not rename the file: the name may already exist or you may not have permission."
        );
    }
}
