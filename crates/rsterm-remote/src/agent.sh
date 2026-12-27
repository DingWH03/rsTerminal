#!/bin/sh
# rsterm-agent v0.2 — POSIX status reporter (compact tagged lines on stdout).
# Started via SSH exec (no PTY), fed on stdin (`sh -s`) or run as a /tmp file.
#
# Wire (LF lines), delta tags:
#   H a=rsterm-agent v=0.2.0
#   S t=<unix_sec> [h=<host>] [m=<kib_t>,<kib_a>,<kib_u>] [d=<mount>,<kib_t>,<kib_a>] [c=<l1>,<l5>,<l15>] [n=<rx_bps>,<tx_bps>] [w=<cwd>]
# Stable tags (h/d/w) are omitted when unchanged to save bandwidth.

# Re-exec under line buffering when launched from the uploaded script file.
# `sh -s` cannot re-read stdin after starting, so ssh.rs prefixes stdbuf for
# that path instead.
if [ -z "${RSTERM_AGENT_BUFFERED:-}" ] && command -v stdbuf >/dev/null 2>&1; then
    case $0 in
        *rsterm-agent*)
            RSTERM_AGENT_BUFFERED=1 exec stdbuf -oL -eL sh "$0" "$@"
            ;;
    esac
fi

# Keep numeric parsing and tool output independent of the login locale.
LC_ALL=C
export LC_ALL
if [ -z "${PATH:-}" ]; then
    PATH=/usr/local/bin:/usr/bin:/bin
    export PATH
fi

INTERVAL_MS=${RSTERM_INTERVAL_MS:-1000}
DISK_MOUNT=${RSTERM_DISK_MOUNT:-/}

PREV_H=
PREV_U=
PREV_W=
PREV_NET_RX=
PREV_NET_TX=
PREV_NET_TS=
PREV_DISK_TS=
DISK_TOKENS=
SHELL_PID=${RSTERM_SHELL_PID:-}

to_u() {
    case ${1:-} in
        ''|*[!0-9]*) printf '0' ;;
        *) printf '%s' "$1" ;;
    esac
}

emit_line() {
    printf '%s\n' "$1"
}

emit_line 'H a=rsterm-agent v=0.2.0'

# All readers below avoid awk/sed/tr forks where a shell builtin suffices; the
# agent runs once per second even on minimal/container hosts.

read_mem_kib() {
    MEM_TOTAL=
    MEM_AVAIL=
    MEM_FREE=
    if [ -r /proc/meminfo ]; then
        while read -r key value _; do
            case $key in
                MemTotal:) MEM_TOTAL=$value ;;
                MemAvailable:) MEM_AVAIL=$value ;;
                MemFree:) MEM_FREE=$value ;;
            esac
            if [ -n "$MEM_TOTAL" ] && [ -n "$MEM_AVAIL" ]; then
                break
            fi
        done < /proc/meminfo
        if [ -z "$MEM_AVAIL" ]; then
            MEM_AVAIL=$MEM_FREE
        fi
    fi
    TOTAL=$(to_u "$MEM_TOTAL")
    AVAIL=$(to_u "$MEM_AVAIL")
    USED=0
    if [ "$TOTAL" -gt 0 ] 2>/dev/null; then
        USED=$((TOTAL - AVAIL))
        if [ "$USED" -lt 0 ] 2>/dev/null; then
            USED=0
        fi
    fi
    # /proc/meminfo values are already KiB.
    printf '%s %s %s' "$TOTAL" "$AVAIL" "$USED"
}

read_cpu() {
    L1=0
    L5=0
    L15=0
    if [ -r /proc/loadavg ]; then
        read -r L1 L5 L15 _ < /proc/loadavg 2>/dev/null || true
    fi
    case $L1 in ''|*[!0-9.]*) L1=0 ;; esac
    case $L5 in ''|*[!0-9.]*) L5=0 ;; esac
    case $L15 in ''|*[!0-9.]*) L15=0 ;; esac
    printf '%s %s %s' "$L1" "$L5" "$L15"
}

read_default_iface() {
    DEFAULT_IFACE=
    BEST_METRIC=
    if [ -r /proc/net/route ]; then
        while read -r IFACE DEST _GATEWAY FLAGS _REF _USE METRIC _MASK _; do
            [ "$IFACE" != "Iface" ] || continue
            [ "$DEST" = "00000000" ] || continue
            case "$FLAGS" in
                ''|*[!0-9A-Fa-f]*) continue ;;
            esac
            case "${FLAGS#${FLAGS%?}}" in
                1|3|5|7|9|B|b|D|d|F|f) ;;
                *) continue ;;
            esac
            case "$METRIC" in ''|*[!0-9]*) METRIC=0 ;; esac
            if [ -z "$BEST_METRIC" ] || [ "$METRIC" -lt "$BEST_METRIC" ]; then
                BEST_METRIC=$METRIC
                DEFAULT_IFACE=$IFACE
            fi
        done < /proc/net/route
    fi
}

read_net_totals() {
    NET_RX_TOTAL=0
    NET_TX_TOTAL=0
    if [ -r /proc/net/dev ]; then
        read_default_iface
        while IFS= read -r line; do
            case $line in
                *:*) ;;
                *) continue ;;
            esac
            IFACE=${line%%:*}
            # Trim leading whitespace from the interface name.
            # shellcheck disable=SC2086
            set -- $IFACE
            [ $# -gt 0 ] || continue
            IFACE=$1
            if [ -n "$DEFAULT_IFACE" ]; then
                [ "$IFACE" = "$DEFAULT_IFACE" ] || continue
            else
                [ "$IFACE" != "lo" ] || continue
            fi
            DATA=${line#*:}
            # shellcheck disable=SC2086
            set -- $DATA
            [ $# -ge 9 ] || continue
            RX=$(to_u "${1:-0}")
            TX=$(to_u "${9:-0}")
            NET_RX_TOTAL=$((NET_RX_TOTAL + RX))
            NET_TX_TOTAL=$((NET_TX_TOTAL + TX))
        done < /proc/net/dev
    fi
}

read_disk_kib() {
    MOUNT=${1:-/}
    TOTAL_K=0
    AVAIL_K=0
    if command -v df >/dev/null 2>&1; then
        DF_OUT=$(df -Pk "$MOUNT" 2>/dev/null) || DF_OUT=
        NL='
'
        REST=${DF_OUT#*"$NL"}
        if [ -n "$REST" ] && [ "$REST" != "$DF_OUT" ]; then
            DATA=${REST%%"$NL"*}
            # shellcheck disable=SC2086
            set -- $DATA
            TOTAL_K=$(to_u "${2:-0}")
            AVAIL_K=$(to_u "${4:-0}")
        fi
    fi
    printf '%s %s %s' "$MOUNT" "$TOTAL_K" "$AVAIL_K"
}

# Emit repeated `d=mount,total_kib,avail_kib` tokens for meaningful mounts.
read_disks() {
    if [ -n "${RSTERM_DISK_MOUNT:-}" ]; then
        # shellcheck disable=SC2046
        set -- $(read_disk_kib "$RSTERM_DISK_MOUNT")
        M=$1 T=$2 A=$3
        if [ "$T" -gt 0 ] 2>/dev/null; then
            printf 'd=%s,%s,%s' "$M" "$T" "$A"
        fi
        return
    fi
    TOKENS=
    SEEN_DEV=
    SEEN_MNT=
    EMITTED=0
    if [ -r /proc/mounts ]; then
        while read -r DEV MNT FS OPTS _; do
            [ -n "$MNT" ] || continue
            if [ "$MNT" != "/" ]; then
                case $FS in
                    proc|sysfs|tmpfs|devtmpfs|devpts|debugfs|tracefs|securityfs|pstore|bpf|mqueue|fusectl|configfs|autofs|hugetlbfs|selinuxfs|functionfs|nsfs|overlay|squashfs|ramfs|devfs|binfmt_misc|efivarfs|rpc_pipefs|nfsd|iso9660|udf|cgroup|cgroup2) continue ;;
                    cgroup*|fuse.gvfsd*|fuse.portal*) continue ;;
                esac
                case $DEV in
                    /dev/*) ;;
                    *)
                        case $FS in
                            ext2|ext3|ext4|xfs|btrfs|f2fs|vfat|exfat|ntfs|ntfs3|jfs|reiserfs|zfs|ufs|hfs|hfsplus|apfs|vxfs|ocfs2|gfs2|nfs|nfs4|cifs|smb3) ;;
                            *) continue ;;
                        esac
                        ;;
                esac
            fi
            case " $SEEN_MNT " in
                *" $MNT "*) continue ;;
            esac
            SEEN_MNT="$SEEN_MNT $MNT"
            # shellcheck disable=SC2046
            set -- $(read_disk_kib "$MNT")
            MK=$1 TK=$2 AK=$3
            [ "$TK" -gt 0 ] 2>/dev/null || continue
            case " $SEEN_DEV " in
                *" $DEV "*) continue ;;
            esac
            SEEN_DEV="$SEEN_DEV $DEV"
            if [ -z "$TOKENS" ]; then
                TOKENS="d=${MK},${TK},${AK}"
            else
                TOKENS="${TOKENS} d=${MK},${TK},${AK}"
            fi
            EMITTED=$((EMITTED + 1))
            [ "$EMITTED" -lt 64 ] || break
        done < /proc/mounts
    fi
    if [ -n "$TOKENS" ]; then
        printf '%s' "$TOKENS"
        return
    fi
    # shellcheck disable=SC2046
    set -- $(read_disk_kib "${DISK_MOUNT:-/}")
    M=$1 T=$2 A=$3
    if [ "$T" -gt 0 ] 2>/dev/null; then
        printf 'd=%s,%s,%s' "$M" "$T" "$A"
    fi
}

# Resolve the interactive shell PID (cached in SHELL_PID across ticks).
# Must be called directly (not via command substitution) so the cache updates.
# The SSH agent has no controlling TTY; the interactive PTY shell does.
resolve_shell_pid() {
    if [ -n "$SHELL_PID" ] && [ -r "/proc/${SHELL_PID}/cwd" ]; then
        return 0
    fi
    SHELL_PID=
    [ -d /proc ] || return 0

    me=
    if command -v id >/dev/null 2>&1; then
        me=$(id -u 2>/dev/null) || me=
    fi
    if [ -z "$me" ] && [ -r /proc/self/status ]; then
        while read -r key value _; do
            case $key in
                Uid:) me=$value; break ;;
            esac
        done < /proc/self/status
    fi
    [ -n "$me" ] || return 0

    best=
    best_start=0
    for dir in /proc/[0-9]*; do
        [ -r "$dir/stat" ] || continue
        line=
        IFS= read -r line < "$dir/stat" 2>/dev/null || continue
        # /proc/<pid>/stat: "pid (comm) state ppid pgrp session tty_nr ... starttime(22)"
        comm=${line#*(}
        comm=${comm%)*}
        case $comm in
            bash|zsh|fish|sh|dash|ksh|tcsh|csh) ;;
            *) continue ;;
        esac
        rest=${line##*) }
        # shellcheck disable=SC2086
        set -- $rest
        tty=${5:-0}
        case $tty in
            ''|0) continue ;;
        esac
        [ -r "$dir/status" ] || continue
        uid=
        while read -r key value _; do
            case $key in
                Uid:) uid=$value; break ;;
            esac
        done < "$dir/status" 2>/dev/null
        [ "$uid" = "$me" ] || continue
        start=$(to_u "${20:-0}")
        pid=${dir#/proc/}
        if [ "$start" -gt "$best_start" ] 2>/dev/null || { [ "$start" -eq "$best_start" ] 2>/dev/null && [ "${best:-0}" -lt "$pid" ]; }; then
            best=$pid
            best_start=$start
        fi
    done
    if [ -n "$best" ]; then
        SHELL_PID=$best
    fi
    return 0
}

# Sets global CWD (empty when unknown). Called directly to preserve SHELL_PID.
read_cwd() {
    CWD=
    resolve_shell_pid
    [ -n "$SHELL_PID" ] || return 0
    if [ -r "/proc/${SHELL_PID}/cwd" ] && command -v readlink >/dev/null 2>&1; then
        CWD=$(readlink -f "/proc/${SHELL_PID}/cwd" 2>/dev/null) || CWD=
        if [ -z "$CWD" ]; then
            CWD=$(readlink "/proc/${SHELL_PID}/cwd" 2>/dev/null) || CWD=
        fi
    fi
    if [ -z "$CWD" ]; then
        # Stale pid / permission — rediscover on the next tick.
        SHELL_PID=
    fi
    return 0
}

read_host() {
    if [ -r /proc/sys/kernel/hostname ]; then
        HOST=
        read -r HOST < /proc/sys/kernel/hostname 2>/dev/null || true
        if [ -n "$HOST" ]; then
            printf '%s' "$HOST"
            return
        fi
    fi
    if command -v hostname >/dev/null 2>&1; then
        HOST=$(hostname 2>/dev/null) || HOST=
        # shellcheck disable=SC2086
        set -- $HOST
        HOST=${1:-}
        printf '%s' "${HOST:-unknown}"
    else
        printf 'unknown'
    fi
}

read_uptime() {
    RAW=
    if [ -r /proc/uptime ]; then
        read -r RAW _ < /proc/uptime 2>/dev/null || true
    fi
    UP=${RAW%%.*}
    to_u "$UP"
}

emit_status() {
    TS=$(date +%s 2>/dev/null || echo 0)
    TS=$(to_u "$TS")
    HOST=$(read_host)
    read_cwd
    UP=$(read_uptime)
    set -- $(read_mem_kib)
    MT=${1:-0} MA=${2:-0} MU=${3:-0}
    set -- $(read_cpu)
    L1=${1:-0} L5=${2:-0} L15=${3:-0}

    NET_AVAILABLE=0
    RX_BPS=0
    TX_BPS=0
    if [ -r /proc/net/dev ]; then
        NET_AVAILABLE=1
        read_net_totals
        if [ -n "$PREV_NET_TS" ] && [ "$TS" -gt "$PREV_NET_TS" ] 2>/dev/null; then
            DELTA_T=$((TS - PREV_NET_TS))
            DELTA_RX=$((NET_RX_TOTAL - PREV_NET_RX))
            DELTA_TX=$((NET_TX_TOTAL - PREV_NET_TX))
            [ "$DELTA_RX" -ge 0 ] 2>/dev/null || DELTA_RX=0
            [ "$DELTA_TX" -ge 0 ] 2>/dev/null || DELTA_TX=0
            RX_BPS=$((DELTA_RX / DELTA_T))
            TX_BPS=$((DELTA_TX / DELTA_T))
        fi
        PREV_NET_RX=$NET_RX_TOTAL
        PREV_NET_TX=$NET_TX_TOTAL
        PREV_NET_TS=$TS
    fi

    DISK_REFRESH=0
    if [ -z "$PREV_DISK_TS" ] || [ $((TS - PREV_DISK_TS)) -ge 60 ] 2>/dev/null || [ $((PREV_DISK_TS - TS)) -ge 60 ] 2>/dev/null; then
        DISK_TOKENS=$(read_disks)
        PREV_DISK_TS=$TS
        DISK_REFRESH=1
    fi

    # Always send volatile tags; stable tags only on change.
    out="S t=${TS} m=${MT},${MA},${MU} c=${L1},${L5},${L15}"
    if [ "$NET_AVAILABLE" = 1 ]; then
        out="${out} n=${RX_BPS},${TX_BPS}"
    fi
    if [ "$DISK_REFRESH" = 1 ] && [ -n "$DISK_TOKENS" ]; then
        out="${out} ${DISK_TOKENS}"
    fi

    if [ "$HOST" != "$PREV_H" ]; then
        out="${out} h=${HOST}"
        PREV_H=$HOST
    fi
    # Uptime: first sample + about once per minute thereafter.
    if [ -z "$PREV_U" ] || [ $((UP - PREV_U)) -ge 60 ] 2>/dev/null || [ $((PREV_U - UP)) -ge 60 ] 2>/dev/null; then
        out="${out} u=${UP}"
        PREV_U=$UP
    fi
    if [ -n "$CWD" ] && [ "$CWD" != "$PREV_W" ]; then
        # w= must be last — may contain spaces.
        out="${out} w=${CWD}"
        PREV_W=$CWD
    fi
    emit_line "$out"
}

emit_status || emit_line 'E c=sample m=first_sample_failed'

while true; do
    SEC=$(( $(to_u "$INTERVAL_MS") / 1000 ))
    if [ "$SEC" -lt 1 ] 2>/dev/null; then
        SEC=1
    fi
    sleep "$SEC" || exit 0
    emit_status || true
done
