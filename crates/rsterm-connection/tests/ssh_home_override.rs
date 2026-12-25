use std::sync::atomic::{AtomicU64, Ordering};

#[test]
fn android_sandbox_override_controls_ssh_home_dir() {
    static NEXT: AtomicU64 = AtomicU64::new(0);
    let dir = std::env::temp_dir().join(format!(
        "rsterm-ssh-home-{}-{}",
        std::process::id(),
        NEXT.fetch_add(1, Ordering::Relaxed)
    ));
    assert!(rsterm_connection::ssh_keys::set_ssh_home_dir(dir.clone()));
    assert_eq!(rsterm_connection::ssh_keys::ssh_home_dir(), Some(dir));
}
