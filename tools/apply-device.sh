#!/bin/sh
# apply-device.sh - apply device/ files and binary patches to a Kindle PW5 over SSH.
#
# Run from the Mac/host:
#   KINDLE_HOST=root@<kindle-ip> tools/apply-device.sh
#   tools/apply-device.sh root@<kindle-ip> [port] [options]
#
# Options:
#   --yes        do not prompt (still backs up unless --no-backup)
#   --no-backup  do not back up files before overwriting (not recommended)
#   --dry-run    show what would change; make no changes
#   --no-binaries  only sync device/ files, skip binary patch checks
#   --include-redacted-settings  also upload device/mnt/us/koreader/settings.reader.lua
#
# Files are uploaded over one multiplexed SSH connection, MD5-checked before and
# after writing, and backed up under /mnt/us/backups/apply-<timestamp>/ when
# enabled. Binary files are only patched when the device copy is the expected
# stock MD5; already-patched copies are verified and skipped; unknown MD5s abort
# before any changes are made.

set -u
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_DIR=$(dirname "$SCRIPT_DIR")
DEVICE_DIR="$REPO_DIR/device"
PATCHER="$SCRIPT_DIR/patch_binaries.py"

HOST_ARG=""
PORT_ARG=""
ASSUME_YES=0
BACKUP=1
DRY_RUN=0
NO_BINARIES=0
INCLUDE_REDACTED=0

usage() {
  cat <<'EOF'
usage: KINDLE_HOST=root@<kindle-ip> tools/apply-device.sh [user@host] [port] [options]
       tools/apply-device.sh root@<kindle-ip> [port] [options]

options:
  --yes                          skip confirmation prompts (backup stays enabled)
  --no-backup                    do not back up overwritten files
  --dry-run                      show plan only; make no changes
  --no-binaries                  sync device/ files only
  --include-redacted-settings    also upload redacted settings.reader.lua
  -h, --help                     show this help
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --yes|-y) ASSUME_YES=1 ;;
    --no-backup) BACKUP=0 ;;
    --dry-run|-n) DRY_RUN=1 ;;
    --no-binaries) NO_BINARIES=1 ;;
    --include-redacted-settings) INCLUDE_REDACTED=1 ;;
    -h|--help) usage; exit 0 ;;
    --*) echo "unknown option: $1" >&2; usage; exit 2 ;;
    *)
      if [ -z "$HOST_ARG" ]; then HOST_ARG="$1"
      elif [ -z "$PORT_ARG" ]; then PORT_ARG="$1"
      else echo "unexpected argument: $1" >&2; usage; exit 2
      fi
      ;;
  esac
  shift
done

HOST="${HOST_ARG:-${KINDLE_HOST:-}}"
PORT="${PORT_ARG:-${KINDLE_PORT:-22}}"
if [ -z "$HOST" ]; then
  usage >&2
  exit 2
fi
if [ ! -d "$DEVICE_DIR" ] || [ ! -f "$PATCHER" ]; then
  echo "ERROR: run this script from a checkout containing device/ and tools/patch_binaries.py" >&2
  exit 2
fi

TMP_LOCAL=$(mktemp -d "${TMPDIR:-/tmp}/kpw-apply.XXXXXX") || exit 1
CTL="${TMPDIR:-/tmp}/kpw-ctl-$$"
SSH_EXTRA="${KINDLE_SSH_OPTS:-}"
ROOT_WAS_RO=0
ROOT_REMOUNTED=0
BACKUP_DIR="/mnt/us/backups/apply-$(date +%Y%m%d-%H%M%S)"

cleanup() {
  # shellcheck disable=SC2086
  ssh $SSH_EXTRA -o ControlPath="$CTL" -O exit -p "$PORT" "$HOST" >/dev/null 2>&1 || true
  rm -f "$CTL"
  rm -rf "$TMP_LOCAL"
}
trap cleanup EXIT INT TERM HUP

ssh_cmd() {
  # stdin is /dev/null so calls made inside `while read` loops cannot consume
  # the loop's input file.
  # shellcheck disable=SC2086
  ssh $SSH_EXTRA -o ConnectTimeout=6 \
    -o ControlMaster=auto -o ControlPath="$CTL" -o ControlPersist=600 \
    -p "$PORT" "$HOST" "$@" </dev/null
}

ssh_send() {
  # shellcheck disable=SC2086
  ssh $SSH_EXTRA -o ConnectTimeout=6 \
    -o ControlMaster=auto -o ControlPath="$CTL" -o ControlPersist=600 \
    -p "$PORT" "$HOST" "$@"
}

md5_local() {
  if command -v md5sum >/dev/null 2>&1; then
    md5sum "$1" | awk '{print $1}'
  else
    md5 -q "$1"
  fi
}

remote_md5() {
  ssh_cmd "if [ -f '$1' ]; then md5sum '$1' | awk '{print \$1}'; else echo MISSING; fi"
}

echo "Connecting to $HOST port $PORT ..."
if ! ssh_cmd true; then
  echo "ERROR: SSH connection failed" >&2
  exit 1
fi

rootfs_opts=$(ssh_cmd "awk '\$2 == \"/\" {print \$4; exit}' /proc/mounts")
case ",$rootfs_opts," in
  *,rw,*) ROOT_WAS_RO=0 ;;
  *) ROOT_WAS_RO=1 ;;
esac

ensure_rootfs_rw() {
  case "$1" in
    /mnt/us/*) return 0 ;;
  esac
  if [ "$ROOT_WAS_RO" = 1 ] && [ "$ROOT_REMOUNTED" = 0 ]; then
    echo "Remounting rootfs rw..."
    if ! ssh_cmd "mntroot rw"; then
      echo "ERROR: mntroot rw failed" >&2
      exit 1
    fi
    ROOT_REMOUNTED=1
  fi
}

backup_target() {
  [ "$BACKUP" = 1 ] || return 0
  dst=$1
  dir=${dst%/*}
  [ -n "$dir" ] || dir=/
  ssh_cmd "if [ -e '$dst' ]; then mkdir -p '$BACKUP_DIR$dir' && cp '$dst' '$BACKUP_DIR$dst'; fi"
}

upload_file() {
  src=$1
  dst=$2
  expected=$3
  ensure_rootfs_rw "$dst"
  if ! backup_target "$dst"; then
    echo "ERROR: backup failed for $dst" >&2
    return 1
  fi
  if ! ssh_send "mkdir -p '${dst%/*}'; cat > /var/tmp/apply-device.tmp" < "$src"; then
    echo "ERROR: upload failed for $dst" >&2
    return 1
  fi
  got=$(ssh_cmd "md5sum /var/tmp/apply-device.tmp | awk '{print \$1}'")
  if [ "$got" != "$expected" ]; then
    echo "ERROR: upload checksum mismatch for $dst (temp $got, expected $expected)" >&2
    ssh_cmd "rm -f /var/tmp/apply-device.tmp" >/dev/null 2>&1 || true
    return 1
  fi
  if ! ssh_cmd "cat /var/tmp/apply-device.tmp > '$dst' && rm -f /var/tmp/apply-device.tmp"; then
    echo "ERROR: write failed for $dst" >&2
    return 1
  fi
  got=$(ssh_cmd "md5sum '$dst' | awk '{print \$1}'")
  if [ "$got" != "$expected" ]; then
    echo "ERROR: post-write checksum mismatch for $dst (got $got, expected $expected)" >&2
    return 1
  fi
  echo "UPDATED $dst"
}

confirm_proceed() {
  [ "$ASSUME_YES" = 1 ] && return 0
  printf 'Apply these changes to %s? [y/N] ' "$HOST"
  if ! IFS= read -r ans; then return 1; fi
  case "$ans" in y|Y|yes|YES) return 0 ;; *) return 1 ;; esac
}

confirm_backup() {
  [ "$BACKUP" = 0 ] && return 0
  [ "$ASSUME_YES" = 1 ] && return 0
  printf 'Back up overwritten files to %s? [Y/n] ' "$BACKUP_DIR"
  if ! IFS= read -r ans; then BACKUP=0; return 0; fi
  case "$ans" in n|N|no|NO) BACKUP=0 ;; *) BACKUP=1 ;; esac
}

DEVICE_PLAN="$TMP_LOCAL/device.plan"
BIN_PLAN="$TMP_LOCAL/bin.plan"
: > "$DEVICE_PLAN"
: > "$BIN_PLAN"
PREFLIGHT_FAIL=0
DEVICE_SKIP=0
BIN_SKIP=0

echo "== device/ files =="
find "$DEVICE_DIR" -type f ! -name '.DS_Store' | LC_ALL=C sort > "$TMP_LOCAL/device.files"
while IFS= read -r local; do
  rel=${local#"$DEVICE_DIR"/}
  dst="/$rel"
  if [ "$rel" = "mnt/us/koreader/settings.reader.lua" ] && [ "$INCLUDE_REDACTED" != 1 ]; then
    echo "SKIP  $dst (redacted device_id; use --include-redacted-settings to apply)"
    continue
  fi
  local_md5=$(md5_local "$local")
  remote=$(remote_md5 "$dst")
  if [ "$remote" = "$local_md5" ]; then
    DEVICE_SKIP=$((DEVICE_SKIP + 1))
  else
    printf '%s|%s|%s\n' "$local" "$dst" "$local_md5" >> "$DEVICE_PLAN"
    echo "PLAN UPDATE $dst"
  fi
done < "$TMP_LOCAL/device.files"

if [ "$NO_BINARIES" != 1 ]; then
  echo "== binary patches =="
  while IFS='|' read -r name target stock patched; do
    remote=$(remote_md5 "$target")
    if [ "$remote" = "$patched" ]; then
      BIN_SKIP=$((BIN_SKIP + 1))
    elif [ "$remote" = "$stock" ]; then
      printf '%s|%s|%s|%s\n' "$name" "$target" "$stock" "$patched" >> "$BIN_PLAN"
      echo "PLAN PATCH $target ($name stock -> patched)"
    else
      echo "FAIL  $target: md5 ${remote:-?} is neither stock $stock nor patched $patched" >&2
      PREFLIGHT_FAIL=1
    fi
  done <<'BINARIES'
audiomgrd|/usr/bin/audiomgrd|749d1f61e6ec7359b756b9eac5b4740c|3255f775a1c65a9b1f9e151a81d1a3b0
libbluetooth.so|/usr/lib/libbluetooth.so|5607a4b1e0bb44ce22f0bfa17a6d17db|54bc2242507b184920c31b714af77e74
KinAMP|/mnt/us/KinAMP/KinAMP|9b5a05bf72a038882a7dfb7cf9fb07bd|f4b815242d3765537d020550dd70ffcb
powerd|/usr/bin/powerd|9d18603a3fd714f4143741e1fdcb522a|f9dbdfc482afc5acc9541ed1ec05b2da
BINARIES
fi

DEVICE_CHANGES=$(wc -l < "$DEVICE_PLAN" | tr -d ' ')
BIN_CHANGES=$(wc -l < "$BIN_PLAN" | tr -d ' ')
if [ "$PREFLIGHT_FAIL" = 1 ]; then
  echo "Aborting before any changes (unrecognized binary MD5)." >&2
  exit 1
fi
if [ "$BIN_CHANGES" != 0 ] && ! command -v python3 >/dev/null 2>&1; then
  echo "ERROR: python3 is needed to patch stock binaries" >&2
  exit 1
fi

echo "Plan: $DEVICE_CHANGES device file(s) to update ($DEVICE_SKIP already match), $BIN_CHANGES binary file(s) to patch ($BIN_SKIP already patched)"
if [ "$DRY_RUN" = 1 ]; then
  echo "DRY-RUN: no changes made."
  exit 0
fi
if [ "$DEVICE_CHANGES" = 0 ] && [ "$BIN_CHANGES" = 0 ]; then
  echo "Nothing to do; device already matches."
  exit 0
fi
if ! confirm_proceed; then
  echo "Aborted."
  exit 1
fi
confirm_backup

echo "== applying device/ files =="
while IFS='|' read -r local dst local_md5; do
  [ -n "$local" ] || continue
  upload_file "$local" "$dst" "$local_md5" || exit 1
done < "$DEVICE_PLAN"

if [ "$BIN_CHANGES" != 0 ]; then
  echo "== applying binary patches =="
  mkdir -p "$TMP_LOCAL/stock" "$TMP_LOCAL/out"
  while IFS='|' read -r name target stock patched; do
    [ -n "$name" ] || continue
    stock_file="$TMP_LOCAL/stock/$name"
    if ! ssh_cmd "cat '$target'" > "$stock_file"; then
      echo "ERROR: could not download $target" >&2
      exit 1
    fi
    if [ "$(md5_local "$stock_file")" != "$stock" ]; then
      echo "ERROR: downloaded $target does not match expected stock md5" >&2
      exit 1
    fi
    case "$name" in
      audiomgrd) flag=--audiomgrd ;;
      libbluetooth.so) flag=--libbluetooth ;;
      KinAMP) flag=--kinamp ;;
      powerd) flag=--powerd ;;
      *) echo "ERROR: unknown binary target $name" >&2; exit 1 ;;
    esac
    python3 "$PATCHER" "$flag" "$stock_file" --outdir "$TMP_LOCAL/out" || exit 1
    patched_file="$TMP_LOCAL/out/$name"
    if [ "$(md5_local "$patched_file")" != "$patched" ]; then
      echo "ERROR: patched output checksum mismatch for $name" >&2
      exit 1
    fi
    upload_file "$patched_file" "$target" "$patched" || exit 1
    echo "PATCHED $target ($name)"
  done < "$BIN_PLAN"
fi

ssh_cmd "sync" || exit 1
if [ "$ROOT_REMOUNTED" = 1 ]; then
  ssh_cmd "mntroot ro" >/dev/null 2>&1 || true
fi
if [ "$BACKUP" = 1 ] && ssh_cmd "[ -d '$BACKUP_DIR' ]" >/dev/null 2>&1; then
  echo "Backups: $BACKUP_DIR"
fi
echo "Done: $DEVICE_CHANGES device file(s), $BIN_CHANGES binary file(s) applied."
echo "Reboot the Kindle to load upstart/binary/display changes."
