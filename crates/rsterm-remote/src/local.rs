//! Local-machine status sampling for local terminal sessions.
//!
//! Produces the same [`RemoteStatus`] shape as the SSH status agent so the
//! Monitor sidebar and terminal status bar can consume local and remote
//! sessions through one code path.

use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use crate::status::{CpuInfo, DiskInfo, MemInfo, NetworkInfo, RemoteStatus};

const SAMPLE_INTERVAL: Duration = Duration::from_millis(900);
const DISK_SAMPLE_INTERVAL: Duration = Duration::from_secs(60);

#[derive(Clone, Copy)]
struct CpuTimes {
    total: u64,
    idle: u64,
}

#[derive(Default)]
struct LocalSampler {
    last_sample: Option<Instant>,
    prev_cpu: Option<CpuTimes>,
    prev_net: Option<(u64, u64, Instant)>,
    disk: Vec<DiskInfo>,
    disk_sampled_at: Option<Instant>,
}

static SAMPLER: OnceLock<Mutex<LocalSampler>> = OnceLock::new();

/// Sample local host metrics at most about once per second.
///
/// Returns `None` when called again before the sampling interval elapsed.
pub fn sample_local_status() -> Option<RemoteStatus> {
    let mut sampler = SAMPLER
        .get_or_init(|| Mutex::new(LocalSampler::default()))
        .lock()
        .ok()?;
    let now = Instant::now();
    if sampler
        .last_sample
        .is_some_and(|last| now.duration_since(last) < SAMPLE_INTERVAL)
    {
        return None;
    }
    sampler.last_sample = Some(now);

    let (cpu_times, usage) = read_cpu(sampler.prev_cpu);
    if cpu_times.is_some() {
        sampler.prev_cpu = cpu_times;
    }
    let (load1, load5, load15) = read_loadavg(usage);
    let net = read_net_bytes().map(|(rx, tx)| {
        let (mut rx_bps, mut tx_bps) = (0u64, 0u64);
        if let Some((prev_rx, prev_tx, prev_at)) = sampler.prev_net {
            let elapsed = now.duration_since(prev_at).as_secs_f64().max(0.001);
            rx_bps = (rx.saturating_sub(prev_rx) as f64 / elapsed) as u64;
            tx_bps = (tx.saturating_sub(prev_tx) as f64 / elapsed) as u64;
        }
        sampler.prev_net = Some((rx, tx, now));
        NetworkInfo { rx_bps, tx_bps }
    });
    let disk = if sampler
        .disk_sampled_at
        .is_none_or(|last| now.duration_since(last) >= DISK_SAMPLE_INTERVAL)
    {
        sampler.disk_sampled_at = Some(now);
        sampler.disk = read_disk();
        sampler.disk.clone()
    } else {
        sampler.disk.clone()
    };

    Some(RemoteStatus {
        schema: 1,
        ts_ms: now_ms(),
        cwd: None,
        hostname: read_hostname(),
        mem: read_mem(),
        disk,
        cpu: Some(CpuInfo {
            load1,
            load5,
            load15,
            usage_percent: usage,
        }),
        net,
        uptime_secs: read_uptime(),
        ext: serde_json::Value::Null,
    })
}

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

#[cfg(unix)]
fn read_hostname() -> Option<String> {
    let mut buf = [0u8; 256];
    let rc = unsafe { libc::gethostname(buf.as_mut_ptr() as *mut libc::c_char, buf.len()) };
    if rc != 0 {
        return std::env::var("HOSTNAME").ok();
    }
    let end = buf.iter().position(|&b| b == 0).unwrap_or(buf.len());
    let name = String::from_utf8_lossy(&buf[..end]).trim().to_string();
    if name.is_empty() {
        std::env::var("HOSTNAME").ok()
    } else {
        Some(name)
    }
}

#[cfg(windows)]
fn read_hostname() -> Option<String> {
    std::env::var("COMPUTERNAME")
        .or_else(|_| std::env::var("HOSTNAME"))
        .ok()
}

#[cfg(not(any(unix, windows)))]
fn read_hostname() -> Option<String> {
    std::env::var("HOSTNAME").ok()
}

#[cfg(unix)]
fn read_uptime() -> Option<u64> {
    if let Ok(s) = std::fs::read_to_string("/proc/uptime")
        && let Some(v) = s
            .split_whitespace()
            .next()
            .and_then(|x| x.parse::<f64>().ok())
            .filter(|v| v.is_finite() && *v >= 0.0)
    {
        return Some(v as u64);
    }
    let mut ts = std::mem::MaybeUninit::<libc::timespec>::uninit();
    let rc = unsafe { libc::clock_gettime(libc::CLOCK_MONOTONIC, ts.as_mut_ptr()) };
    if rc == 0 {
        let ts = unsafe { ts.assume_init() };
        Some(ts.tv_sec.max(0) as u64)
    } else {
        None
    }
}

#[cfg(windows)]
fn read_uptime() -> Option<u64> {
    let ms = unsafe { windows_sys::Win32::System::SystemInformation::GetTickCount64() };
    Some(ms / 1000)
}

#[cfg(not(any(unix, windows)))]
fn read_uptime() -> Option<u64> {
    None
}

#[cfg(unix)]
fn read_loadavg(cpu_usage: Option<f64>) -> (f64, f64, f64) {
    if let Ok(s) = std::fs::read_to_string("/proc/loadavg") {
        let mut parts = s.split_whitespace();
        let l1 = parts.next().and_then(|x| x.parse::<f64>().ok());
        let l5 = parts.next().and_then(|x| x.parse::<f64>().ok());
        let l15 = parts.next().and_then(|x| x.parse::<f64>().ok());
        if let (Some(l1), Some(l5), Some(l15)) = (l1, l5, l15) {
            return (l1, l5, l15);
        }
    }
    #[cfg(not(target_os = "android"))]
    {
        let mut values = [0.0f64; 3];
        let count = unsafe { libc::getloadavg(values.as_mut_ptr(), 3) };
        if count >= 1 {
            return (
                values[0],
                if count >= 2 { values[1] } else { 0.0 },
                if count >= 3 { values[2] } else { 0.0 },
            );
        }
    }
    let _ = cpu_usage;
    (0.0, 0.0, 0.0)
}

#[cfg(windows)]
fn read_loadavg(cpu_usage: Option<f64>) -> (f64, f64, f64) {
    // Windows has no load average; scale CPU usage by logical core count for a
    // comparable trend value.
    let cores = std::thread::available_parallelism()
        .map(|n| n.get())
        .unwrap_or(1) as f64;
    let load = cpu_usage.unwrap_or(0.0) / 100.0 * cores;
    (load, load, load)
}

#[cfg(not(any(unix, windows)))]
fn read_loadavg(_cpu_usage: Option<f64>) -> (f64, f64, f64) {
    (0.0, 0.0, 0.0)
}

#[cfg(unix)]
fn read_cpu(prev: Option<CpuTimes>) -> (Option<CpuTimes>, Option<f64>) {
    #[cfg(any(target_os = "linux", target_os = "android"))]
    {
        let Ok(raw) = std::fs::read_to_string("/proc/stat") else {
            return (None, None);
        };
        let Some(line) = raw.lines().next() else {
            return (None, None);
        };
        if !line.starts_with("cpu ") {
            return (None, None);
        }
        let vals: Vec<u64> = line
            .split_whitespace()
            .skip(1)
            .filter_map(|x| x.parse::<u64>().ok())
            .collect();
        if vals.len() < 4 {
            return (None, None);
        }
        // user nice system idle iowait irq softirq steal ...
        let idle = vals[3].saturating_add(vals.get(4).copied().unwrap_or(0));
        let total = vals.iter().copied().fold(0u64, u64::saturating_add);
        let current = CpuTimes { total, idle };
        (Some(current), usage_from_delta(prev, current))
    }
    #[cfg(not(any(target_os = "linux", target_os = "android")))]
    {
        let _ = prev;
        (None, None)
    }
}

#[cfg(windows)]
fn read_cpu(prev: Option<CpuTimes>) -> (Option<CpuTimes>, Option<f64>) {
    use windows_sys::Win32::Foundation::FILETIME;
    use windows_sys::Win32::System::Threading::GetSystemTimes;
    let mut idle = FILETIME {
        dwLowDateTime: 0,
        dwHighDateTime: 0,
    };
    let mut kernel = FILETIME {
        dwLowDateTime: 0,
        dwHighDateTime: 0,
    };
    let mut user = FILETIME {
        dwLowDateTime: 0,
        dwHighDateTime: 0,
    };
    if unsafe { GetSystemTimes(&mut idle, &mut kernel, &mut user) } == 0 {
        return (None, None);
    }
    let to_u64 = |ft: FILETIME| ((ft.dwHighDateTime as u64) << 32) | ft.dwLowDateTime as u64;
    let idle = to_u64(idle);
    let total = to_u64(kernel).saturating_add(to_u64(user));
    let current = CpuTimes { total, idle };
    (Some(current), usage_from_delta(prev, current))
}

#[cfg(not(any(unix, windows)))]
fn read_cpu(_prev: Option<CpuTimes>) -> (Option<CpuTimes>, Option<f64>) {
    (None, None)
}

fn usage_from_delta(prev: Option<CpuTimes>, current: CpuTimes) -> Option<f64> {
    let prev = prev?;
    let total_delta = current.total.saturating_sub(prev.total);
    if total_delta == 0 {
        return None;
    }
    let idle_delta = current.idle.saturating_sub(prev.idle);
    Some(
        ((total_delta.saturating_sub(idle_delta)) as f64 / total_delta as f64 * 100.0)
            .clamp(0.0, 100.0),
    )
}

#[cfg(any(target_os = "linux", target_os = "android"))]
fn read_mem() -> Option<MemInfo> {
    let raw = std::fs::read_to_string("/proc/meminfo").ok()?;
    let mut total = 0u64;
    let mut available = None;
    let mut free = 0u64;
    let mut buffers = 0u64;
    let mut cached = 0u64;
    for line in raw.lines() {
        let Some((key, rest)) = line.split_once(':') else {
            continue;
        };
        let Some(kib) = rest
            .split_whitespace()
            .next()
            .and_then(|x| x.parse::<u64>().ok())
        else {
            continue;
        };
        let bytes = kib.saturating_mul(1024);
        match key {
            "MemTotal" => total = bytes,
            "MemAvailable" => available = Some(bytes),
            "MemFree" => free = bytes,
            "Buffers" => buffers = bytes,
            "Cached" => cached = bytes,
            _ => {}
        }
    }
    if total == 0 {
        return None;
    }
    let avail = available.unwrap_or_else(|| free.saturating_add(buffers).saturating_add(cached));
    let avail = avail.min(total);
    Some(MemInfo {
        total,
        avail,
        used: total.saturating_sub(avail),
    })
}

#[cfg(all(unix, not(any(target_os = "linux", target_os = "android"))))]
fn read_mem() -> Option<MemInfo> {
    let pages = unsafe { libc::sysconf(libc::_SC_PHYS_PAGES) };
    let avail_pages = unsafe { libc::sysconf(libc::_SC_AVPHYS_PAGES) };
    let page_size = unsafe { libc::sysconf(libc::_SC_PAGESIZE) };
    if pages <= 0 || avail_pages <= 0 || page_size <= 0 {
        return None;
    }
    let total = (pages as u64).saturating_mul(page_size as u64);
    let avail = (avail_pages as u64)
        .saturating_mul(page_size as u64)
        .min(total);
    Some(MemInfo {
        total,
        avail,
        used: total.saturating_sub(avail),
    })
}

#[cfg(windows)]
fn read_mem() -> Option<MemInfo> {
    use windows_sys::Win32::System::SystemInformation::{GlobalMemoryStatusEx, MEMORYSTATUSEX};
    let mut status = MEMORYSTATUSEX {
        dwLength: std::mem::size_of::<MEMORYSTATUSEX>() as u32,
        dwMemoryLoad: 0,
        ullTotalPhys: 0,
        ullAvailPhys: 0,
        ullTotalPageFile: 0,
        ullAvailPageFile: 0,
        ullTotalVirtual: 0,
        ullAvailVirtual: 0,
        ullAvailExtendedVirtual: 0,
    };
    if unsafe { GlobalMemoryStatusEx(&mut status) } == 0 {
        return None;
    }
    let total = status.ullTotalPhys;
    let avail = status.ullAvailPhys.min(total);
    Some(MemInfo {
        total,
        avail,
        used: total.saturating_sub(avail),
    })
}

#[cfg(not(any(unix, windows)))]
fn read_mem() -> Option<MemInfo> {
    None
}

#[cfg(any(target_os = "linux", target_os = "android"))]
fn parse_default_route_interface(raw: &str) -> Option<String> {
    let mut selected: Option<(u64, String)> = None;
    for line in raw.lines().skip(1) {
        let fields: Vec<&str> = line.split_whitespace().collect();
        if fields.len() < 8 || fields[1] != "00000000" {
            continue;
        }
        let flags = u16::from_str_radix(fields[3], 16).ok()?;
        if flags & 0x1 == 0 {
            continue;
        }
        let metric = fields[6].parse::<u64>().unwrap_or(u64::MAX);
        if selected.as_ref().is_none_or(|(best, _)| metric < *best) {
            selected = Some((metric, fields[0].to_string()));
        }
    }
    selected.map(|(_, name)| name)
}

#[cfg(any(target_os = "linux", target_os = "android"))]
fn parse_proc_net_dev(raw: &str, preferred: Option<&str>) -> (u64, u64) {
    let mut rx_total = 0u64;
    let mut tx_total = 0u64;
    let mut preferred_total = None;
    for line in raw.lines() {
        let Some((name, rest)) = line.split_once(':') else {
            continue;
        };
        let name = name.trim();
        if name.is_empty() {
            continue;
        }
        let fields: Vec<&str> = rest.split_whitespace().collect();
        if fields.len() < 9 {
            continue;
        }
        let rx = fields[0].parse::<u64>().unwrap_or(0);
        let tx = fields[8].parse::<u64>().unwrap_or(0);
        if preferred == Some(name) {
            let (prev_rx, prev_tx) = preferred_total.unwrap_or((0u64, 0u64));
            preferred_total = Some((prev_rx.saturating_add(rx), prev_tx.saturating_add(tx)));
        }
        if name == "lo" {
            continue;
        }
        rx_total = rx_total.saturating_add(rx);
        tx_total = tx_total.saturating_add(tx);
    }
    preferred_total.unwrap_or((rx_total, tx_total))
}

#[cfg(any(target_os = "linux", target_os = "android"))]
fn read_net_bytes() -> Option<(u64, u64)> {
    let route = std::fs::read_to_string("/proc/net/route").ok();
    let preferred = route.as_deref().and_then(parse_default_route_interface);
    let raw = std::fs::read_to_string("/proc/net/dev").ok()?;
    Some(parse_proc_net_dev(&raw, preferred.as_deref()))
}

#[cfg(not(any(target_os = "linux", target_os = "android")))]
fn read_net_bytes() -> Option<(u64, u64)> {
    None
}

#[cfg(unix)]
const MAX_REPORTED_DISKS: usize = 64;

#[cfg(unix)]
fn is_virtual_filesystem(fs: &str) -> bool {
    matches!(
        fs,
        "proc"
            | "sysfs"
            | "tmpfs"
            | "devtmpfs"
            | "devpts"
            | "debugfs"
            | "tracefs"
            | "securityfs"
            | "pstore"
            | "bpf"
            | "mqueue"
            | "fusectl"
            | "configfs"
            | "autofs"
            | "hugetlbfs"
            | "selinuxfs"
            | "functionfs"
            | "nsfs"
            | "overlay"
            | "squashfs"
            | "ramfs"
            | "devfs"
            | "binfmt_misc"
            | "efivarfs"
            | "rpc_pipefs"
            | "nfsd"
            | "iso9660"
            | "udf"
            | "fuse.portal"
    ) || fs.starts_with("cgroup")
        || fs.starts_with("fuse.gvfsd")
}

/// Decide whether a `/proc/mounts` entry represents a disk/filesystem worth
/// showing. LVM (`/dev/mapper/...`, `/dev/dm-*`), LUKS and regular block
/// partitions are all included regardless of their mount point.
#[cfg(unix)]
fn is_disk_mount(spec: &str, mount: &str, fs: &str) -> bool {
    if mount.is_empty() || mount.contains('\n') {
        return false;
    }
    if mount == "/" {
        return true;
    }
    if is_virtual_filesystem(fs) {
        return false;
    }
    if spec.starts_with("/dev/") {
        return true;
    }
    matches!(
        fs,
        "ext2"
            | "ext3"
            | "ext4"
            | "xfs"
            | "btrfs"
            | "f2fs"
            | "vfat"
            | "exfat"
            | "ntfs"
            | "ntfs3"
            | "jfs"
            | "reiserfs"
            | "zfs"
            | "ufs"
            | "hfs"
            | "hfsplus"
            | "apfs"
            | "vxfs"
            | "ocfs2"
            | "gfs2"
            | "nfs"
            | "nfs4"
            | "cifs"
            | "smb3"
    )
}

#[cfg(unix)]
fn decode_mount_path(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len());
    let bytes = raw.as_bytes();
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'\\' && i + 3 < bytes.len() {
            let octal = &raw[i + 1..i + 4];
            if let Ok(value) = u8::from_str_radix(octal, 8)
                && value > 0
            {
                out.push(value as char);
                i += 4;
                continue;
            }
        }
        let ch = raw[i..].chars().next().unwrap_or('\0');
        out.push(ch);
        i += ch.len_utf8();
    }
    out
}

#[cfg(unix)]
fn linux_disk_mounts(raw: &str) -> Vec<String> {
    let mut mounts: Vec<String> = Vec::new();
    for line in raw.lines() {
        let mut parts = line.split_whitespace();
        let Some(spec) = parts.next() else {
            continue;
        };
        let Some(mount_raw) = parts.next() else {
            continue;
        };
        let Some(fs) = parts.next() else {
            continue;
        };
        let mount = decode_mount_path(mount_raw);
        if is_disk_mount(spec, &mount, fs) && !mounts.iter().any(|m| m == &mount) {
            mounts.push(mount);
        }
    }
    if let Some(pos) = mounts.iter().position(|m| m == "/") {
        let root = mounts.remove(pos);
        mounts.insert(0, root);
    } else {
        mounts.insert(0, "/".into());
    }
    mounts
}

#[cfg(unix)]
#[allow(clippy::unnecessary_cast)]
fn read_disk() -> Vec<DiskInfo> {
    use std::ffi::CString;
    use std::os::unix::fs::MetadataExt;

    let mut mounts: Vec<String> = Vec::new();
    #[cfg(any(target_os = "linux", target_os = "android"))]
    {
        if let Ok(raw) = std::fs::read_to_string("/proc/mounts") {
            mounts = linux_disk_mounts(&raw);
        }
    }
    #[cfg(target_os = "macos")]
    {
        mounts.push("/".into());
        if let Ok(entries) = std::fs::read_dir("/Volumes") {
            for entry in entries.flatten() {
                let path = entry.path();
                if path.is_dir()
                    && let Some(name) = path.to_str()
                    && !name.starts_with("/Volumes/.")
                {
                    mounts.push(name.to_string());
                }
            }
        }
    }
    #[cfg(not(any(target_os = "linux", target_os = "android", target_os = "macos")))]
    {
        mounts.push("/".into());
    }
    if !mounts.iter().any(|m| m == "/") {
        mounts.insert(0, "/".into());
    }

    let mut out = Vec::new();
    let mut seen_devs = std::collections::HashSet::new();
    for mount in mounts {
        if out.len() >= MAX_REPORTED_DISKS {
            break;
        }
        let Ok(c_path) = CString::new(mount.as_str()) else {
            continue;
        };
        let mut stat = std::mem::MaybeUninit::<libc::statvfs>::uninit();
        if unsafe { libc::statvfs(c_path.as_ptr(), stat.as_mut_ptr()) } != 0 {
            continue;
        }
        let stat = unsafe { stat.assume_init() };
        let frsize = if stat.f_frsize > 0 {
            stat.f_frsize as u64
        } else {
            stat.f_bsize as u64
        };
        let total = (stat.f_blocks as u64).saturating_mul(frsize);
        let avail = (stat.f_bavail as u64).saturating_mul(frsize).min(total);
        if total == 0 {
            continue;
        }
        let dev = std::fs::metadata(&mount).map(|m| m.dev()).unwrap_or(0);
        if dev != 0 && !seen_devs.insert(dev) {
            continue;
        }
        out.push(DiskInfo {
            mount,
            total,
            avail,
        });
    }
    out
}

#[cfg(windows)]
#[allow(clippy::unnecessary_cast)]
fn read_disk() -> Vec<DiskInfo> {
    use std::os::windows::ffi::OsStrExt;
    use windows_sys::Win32::Storage::FileSystem::{
        GetDiskFreeSpaceExW, GetDriveTypeW, GetLogicalDrives,
    };
    let mask = unsafe { GetLogicalDrives() };
    let mut out = Vec::new();
    for index in 0..26u32 {
        if mask & (1 << index) == 0 {
            continue;
        }
        let letter = (b'A' + index as u8) as char;
        let root = format!("{letter}:\\");
        let wide: Vec<u16> = std::ffi::OsStr::new(&root)
            .encode_wide()
            .chain(std::iter::once(0))
            .collect();
        let drive_type = unsafe { GetDriveTypeW(wide.as_ptr()) };
        // DRIVE_REMOVABLE = 2, DRIVE_FIXED = 3.
        if drive_type != 2 && drive_type != 3 {
            continue;
        }
        let mut avail = 0u64;
        let mut total = 0u64;
        let mut free = 0u64;
        if unsafe { GetDiskFreeSpaceExW(wide.as_ptr(), &mut avail, &mut total, &mut free) } == 0 {
            continue;
        }
        let _ = free;
        if total == 0 {
            continue;
        }
        out.push(DiskInfo {
            mount: root,
            total,
            avail,
        });
    }
    out
}

#[cfg(not(any(unix, windows)))]
fn read_disk() -> Vec<DiskInfo> {
    Vec::new()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn local_sample_reports_host_memory_and_disk() {
        // Reset throttle so this test always gets a fresh sample.
        if let Ok(mut sampler) = SAMPLER
            .get_or_init(|| Mutex::new(LocalSampler::default()))
            .lock()
        {
            sampler.last_sample = None;
        }
        let status = sample_local_status().expect("first sample should be available");
        assert!(status.hostname.is_some());
        assert!(status.cpu.is_some());
        #[cfg(any(target_os = "linux", target_os = "android"))]
        {
            assert!(status.mem.as_ref().is_some_and(|m| m.total > 0));
            assert!(!status.disk.is_empty());
            assert!(status.net.is_some());
        }
        let _ = (status.ts_ms, status.uptime_secs);
    }

    #[cfg(any(target_os = "linux", target_os = "android"))]
    #[test]
    fn proc_net_dev_sums_non_loopback_interfaces_without_default_route() {
        let raw = "Inter-|   Receive                                                |  Transmit
 face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets errs drop fifo colls carrier compressed
    lo: 1000 10 0 0 0 0 0 0 2000 20 0 0 0 0 0 0
  eth0: 5000 20 0 0 0 0 0 0 3000 15 0 0 0 0 0 0
  wlan0: 700 5 0 0 0 0 0 0 900 6 0 0 0 0 0 0
";
        assert_eq!(parse_proc_net_dev(raw, None), (5700, 3900));
    }

    #[cfg(any(target_os = "linux", target_os = "android"))]
    #[test]
    fn default_route_interface_avoids_container_double_counting() {
        let route =
            "Iface\tDestination\tGateway \tFlags\tRefCnt\tUse\tMetric\tMask\tMTU\tWindow\tIRTT
eth0\t00000000\t010011AC\t0003\t0\t0\t100\t00000000\t0\t0\t0
wlan0\t00000000\t010011AC\t0003\t0\t0\t600\t00000000\t0\t0\t0
";
        let iface = parse_default_route_interface(route);
        assert_eq!(iface.as_deref(), Some("eth0"));
        let dev = "Inter-|   Receive                                                |  Transmit
 face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets errs drop fifo colls carrier compressed
    lo: 1000 10 0 0 0 0 0 0 2000 20 0 0 0 0 0 0
  eth0: 5000 20 0 0 0 0 0 0 3000 15 0 0 0 0 0 0
  wlan0: 700 5 0 0 0 0 0 0 900 6 0 0 0 0 0 0
 docker0: 9000 10 0 0 0 0 0 0 8000 10 0 0 0 0 0 0
";
        assert_eq!(parse_proc_net_dev(dev, iface.as_deref()), (5000, 3000));
        assert_eq!(parse_proc_net_dev(dev, Some("missing")), (14700, 11900));
    }

    #[cfg(unix)]
    #[test]
    fn linux_mounts_include_lvm_and_skip_virtual_filesystems() {
        let raw = "rootfs / rootfs rw 0 0
/dev/mapper/vg-root / ext4 rw,relatime 0 0
/dev/mapper/vg-data /srv/data xfs rw,relatime 0 0
/dev/mapper/vg-home /home\\040dir ext4 rw,relatime 0 0
/dev/sda1 /boot/efi vfat ro,relatime 0 0
proc /proc proc rw 0 0
sysfs /sys sysfs rw 0 0
tmpfs /run tmpfs rw 0 0
/dev/loop0 /snap/core squashfs ro 0 0
";
        let mounts = linux_disk_mounts(raw);
        assert_eq!(mounts.first().map(String::as_str), Some("/"));
        assert!(mounts.iter().any(|m| m == "/srv/data"));
        assert!(mounts.iter().any(|m| m == "/home dir"));
        assert!(mounts.iter().any(|m| m == "/boot/efi"));
        assert!(!mounts.iter().any(|m| m == "/proc"));
        assert!(!mounts.iter().any(|m| m == "/sys"));
        assert!(!mounts.iter().any(|m| m == "/run"));
        assert!(!mounts.iter().any(|m| m == "/snap/core"));
    }
}
