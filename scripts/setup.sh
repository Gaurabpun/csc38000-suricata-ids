#!/bin/bash

set -e

# ============================================
# Options
# ============================================

USE_SYSTEMD=true
USE_ROUTING=true

for ARG in "$@"; do
    case "$ARG" in
        --no-systemd)
            USE_SYSTEMD=false
            ;;
        --no-routing)
            USE_ROUTING=false
            ;;
        -h|--help)
            echo "Usage: sudo ./scripts/setup.sh [--no-systemd] [--no-routing]"
            echo ""
            echo "  --no-systemd   Generate and validate the configuration, but do not"
            echo "                 change or restart the Suricata systemd service."
            echo "  --no-routing   Do not write the IP forwarding / ICMP redirect settings"
            echo "                 (/etc/sysctl.d/99-suricata-routing.conf)."
            exit 0
            ;;
        *)
            echo "ERROR: Unknown option: $ARG"
            echo "Usage: sudo ./scripts/setup.sh [--no-systemd] [--no-routing]"
            exit 1
            ;;
    esac
done

# ============================================
# Find project root directory
# ============================================

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_DIR"

CONFIG="config/network.conf"
PROJECT_RULES="rules/local.rules"
GENERATED_YAML="/etc/suricata/suricata.generated.yaml"
SYSCTL_FILE="/etc/sysctl.d/99-suricata-routing.conf"

SERVICE="suricata.service"
DROPIN_DIR="/etc/systemd/system/suricata.service.d"
# The "zz-" prefix makes systemd apply this drop-in after other drop-ins
# (for example the override.conf created by "systemctl edit").
DROPIN_FILE="$DROPIN_DIR/zz-generated-config.conf"

echo "================================"
echo " Suricata IDS Setup"
echo "================================"

# ============================================
# Check permissions
# ============================================

if [ "$EUID" -ne 0 ]; then
    echo "ERROR: Please run this script with sudo."
    echo "Example: sudo ./scripts/setup.sh"
    exit 1
fi

# ============================================
# Check required project files
# ============================================

if [ ! -f "$CONFIG" ]; then
    echo "ERROR: network.conf not found."
    echo "Copy network.conf.example to network.conf first."
    exit 1
fi

if [ ! -f "$PROJECT_RULES" ]; then
    echo "ERROR: Project rules file not found: $PROJECT_RULES"
    exit 1
fi

# ============================================
# Load configuration
# ============================================

source "$CONFIG"

YAML="$SURICATA_YAML"

# ============================================
# Check required configuration variables
# ============================================

for VAR in INTERFACE ATTACKER_IP SENSOR_IP WEB_SERVER HOME_NET GATEWAY SURICATA_YAML LOCAL_RULES; do
    if [ -z "${!VAR}" ]; then
        echo "ERROR: $VAR is missing from network.conf"
        exit 1
    fi
done

# ============================================
# Check network interface
# ============================================

if ! ip link show "$INTERFACE" >/dev/null 2>&1; then
    echo "ERROR: Interface $INTERFACE does not exist."
    exit 1
fi

# The sensor's own MAC address. Packets the sensor forwards leave with this
# source MAC, so filtering on it keeps Suricata from capturing every routed
# packet twice (once arriving, once leaving on the same interface).
SENSOR_MAC="$(cat "/sys/class/net/$INTERFACE/address" 2>/dev/null || true)"

if [ -z "$SENSOR_MAC" ]; then
    echo "ERROR: Could not read the MAC address of $INTERFACE."
    echo "Run this script on the sensor VM, and check INTERFACE in network.conf."
    exit 1
fi

# ============================================
# Check Suricata installation
# ============================================

if ! command -v suricata >/dev/null 2>&1; then
    echo "ERROR: Suricata is not installed."
    exit 1
fi

# ============================================
# Check default Suricata rules
# ============================================

DEFAULT_RULES="/var/lib/suricata/rules/suricata.rules"

if [ ! -f "$DEFAULT_RULES" ]; then
    echo "ERROR: Default Suricata rules are missing."
    echo "Run the following command to install them:"
    echo "sudo suricata-update"
    exit 1
fi

# ============================================
# Check original Suricata YAML
# ============================================

if [ ! -f "$YAML" ]; then
    echo "ERROR: Suricata configuration not found: $YAML"
    exit 1
fi

# ============================================
# Create original YAML backup
# ============================================

BACKUP="${YAML}.backup"

if [ ! -f "$BACKUP" ]; then
    cp "$YAML" "$BACKUP"
    echo "Created YAML backup: $BACKUP"
fi

# ============================================
# Display configuration
# ============================================

echo ""
echo "Configuration validated successfully!"
echo "--------------------------------"
echo "Interface:     $INTERFACE"
echo "Attacker:      $ATTACKER_IP"
echo "Sensor:        $SENSOR_IP"
echo "Web Server:    $WEB_SERVER"
echo "HOME_NET:      $HOME_NET"
echo "Gateway:       $GATEWAY"
echo "Sensor MAC:    $SENSOR_MAC"
echo "--------------------------------"

# ============================================
# Rollback support
# ============================================
#
# Everything below this point can change the system. Temporary copies of
# what is about to be replaced are taken first, and an EXIT trap restores
# them if the script stops for ANY reason before it finishes: a failed
# command (set -e), an explicit error, or Ctrl-C / SIGTERM.

YAML_BACKUP="$(mktemp)"
RULES_BACKUP="$(mktemp)"
DROPIN_BACKUP="$(mktemp)"
SYSCTL_BACKUP="$(mktemp)"

HAD_EXISTING_YAML=false
HAD_EXISTING_RULES=false
HAD_EXISTING_DROPIN=false
HAD_EXISTING_SYSCTL=false

[ -f "$GENERATED_YAML" ] && cp "$GENERATED_YAML" "$YAML_BACKUP" && HAD_EXISTING_YAML=true
[ -f "$LOCAL_RULES" ]    && cp "$LOCAL_RULES" "$RULES_BACKUP"   && HAD_EXISTING_RULES=true
[ -f "$DROPIN_FILE" ]    && cp "$DROPIN_FILE" "$DROPIN_BACKUP"  && HAD_EXISTING_DROPIN=true
[ -f "$SYSCTL_FILE" ]    && cp "$SYSCTL_FILE" "$SYSCTL_BACKUP"  && HAD_EXISTING_SYSCTL=true

STATE_FILES=false
STATE_DROPIN=false
STATE_SYSCTL=false
STATE_RESTARTED=false
FINISHED=false

rollback() {
if [ "$STATE_DROPIN" = true ]; then
mkdir -p "$DROPIN_DIR"

    if [ "$HAD_EXISTING_DROPIN" = true ]; then
        if cp "$DROPIN_BACKUP" "$DROPIN_FILE"; then
            echo "Previous systemd drop-in restored."
        else
            echo "ERROR: Failed to restore previous systemd drop-in."
        fi
    else
        if rm -f "$DROPIN_FILE"; then
            rmdir "$DROPIN_DIR" 2>/dev/null || true
            echo "New systemd drop-in removed."
        else
            echo "ERROR: Failed to remove new systemd drop-in."
        fi
    fi

    if ! systemctl daemon-reload; then
        echo "WARNING: systemd daemon-reload failed during rollback."
    fi
fi

if [ "$STATE_FILES" = true ]; then
    if [ "$HAD_EXISTING_RULES" = true ]; then
        if cp "$RULES_BACKUP" "$LOCAL_RULES"; then
            echo "Previous rules restored."
        else
            echo "ERROR: Failed to restore previous rules."
        fi
    else
        if rm -f "$LOCAL_RULES"; then
            echo "New rules removed."
        else
            echo "ERROR: Failed to remove new rules."
        fi
    fi

    if [ "$HAD_EXISTING_YAML" = true ]; then
        if cp "$YAML_BACKUP" "$GENERATED_YAML"; then
            echo "Previous generated YAML restored."
        else
            echo "ERROR: Failed to restore previous generated YAML."
        fi
    else
        if rm -f "$GENERATED_YAML"; then
            echo "New generated YAML removed."
        else
            echo "ERROR: Failed to remove new generated YAML."
        fi
    fi
fi

if [ "$STATE_SYSCTL" = true ]; then
    if [ "$HAD_EXISTING_SYSCTL" = true ]; then
        if cp "$SYSCTL_BACKUP" "$SYSCTL_FILE"; then
            echo "Previous routing sysctl file restored."
        else
            echo "ERROR: Failed to restore previous routing sysctl file."
        fi
    else
        if rm -f "$SYSCTL_FILE"; then
            echo "New routing sysctl file removed (values already applied stay until reboot)."
        else
            echo "ERROR: Failed to remove new routing sysctl file."
        fi
    fi

    sysctl --system >/dev/null 2>&1 || true
fi

if [ "$STATE_RESTARTED" = true ]; then
    echo "Restarting $SERVICE with the previous configuration..."

    if systemctl restart "$SERVICE"; then
        echo "$SERVICE restarted."
    else
        echo "WARNING: Could not restart $SERVICE."
        echo "Check: journalctl -u $SERVICE -n 30"
    fi
fi

}

on_exit() {
local code=$?
trap - EXIT INT TERM
set +e

if [ "$FINISHED" != true ] && [ "$code" -ne 0 ]; then
    echo ""
    echo "Setup did not finish. Rolling back changes..."
    rollback
fi

rm -f "$YAML_BACKUP" "$RULES_BACKUP" "$DROPIN_BACKUP" "$SYSCTL_BACKUP"
exit "$code"

}

trap on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# ============================================
# Helper: make sure a rules file is listed in rule-files
# ============================================
#
# Compares absolute paths, resolving relative entries against
# default-rule-path, and ignores comments and quotes, so an entry such as
# "local.rules" or "/var/lib/suricata/rules/local.rules" # mine
# counts as already present. New entries go after the last item of the
# top-level rule-files list.

ensure_rule_file() {
    local yaml="$1" rules="$2" tmp rc=0
    tmp="$(mktemp)"

    awk -v rules="$rules" '
        function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
        function unquote(v) {
            if (v ~ /^".*"$/ || v ~ /^\047.*\047$/) v = substr(v, 2, length(v) - 2)
            return v
        }
        function norm(p) { gsub(/\/+/, "/", p); if (length(p) > 1) sub(/\/$/, "", p); return p }
        function absolute(v) { if (v ~ /^\//) return norm(v); return norm(rpath "/" v) }
        function item(line,   v) {
            v = line
            sub(/^[ \t]*-[ \t]*/, "", v)
            sub(/[ \t]+#.*$/, "", v)
            return unquote(trim(v))
        }

        # Pass 1: find default-rule-path, and the items and extent of rule-files
        FNR == NR {
            if ($0 ~ /^default-rule-path:/) {
                v = $0; sub(/^default-rule-path:/, "", v); sub(/[ \t]+#.*$/, "", v)
                rpath = unquote(trim(v))
            }
            if ($0 ~ /^rule-files:/) {
                blocks++
                if (blocks == 1) {
                    rest = $0; sub(/^rule-files:/, "", rest); sub(/[ \t]*#.*$/, "", rest)
                    if (trim(rest) != "") flow = 1
                    inrf = 1; last = FNR; indent = "  "
                    next
                }
                inrf = 0
            }
            if (inrf) {
                if ($0 ~ /^[^ \t#-]/) {
                    inrf = 0
                } else if ($0 ~ /^[ \t]*-/) {
                    last = FNR
                    indent = $0; sub(/-.*$/, "", indent)
                    items[n++] = item($0)
                }
            }
            next
        }

        # Pass 2: print the file, adding the entry after the last list item
        FNR == 1 {
            if (blocks == 0 || flow) exit 3
            present = 0
            for (k = 0; k < n; k++) if (absolute(items[k]) == absolute(rules)) present = 1
        }
        { print }
        FNR == last && !present && !done { print indent "- " rules; done = 1 }
    ' "$yaml" "$yaml" > "$tmp" || rc=$?

    if [ "$rc" -eq 0 ]; then
        cat "$tmp" > "$yaml"
    fi
    rm -f "$tmp"
    return "$rc"
}

# ============================================
# Helpers: read and rewrite the service's ExecStart
# ============================================

# Print the effective ExecStart command of $SERVICE (program and arguments,
# separated by single spaces) on one line. Fails with a message on stderr
# unless there is exactly one command whose arguments can be copied safely.
read_exec_argv() {
    local prop marker='argv[]=' count argv

    prop="$(systemctl show "$SERVICE" -p ExecStart --value 2>/dev/null | tr '\n' ' ')"
    count="$(printf '%s' "$prop" | grep -o 'argv\[\]=' | wc -l)"

    if [ "$count" -ne 1 ]; then
        echo "found $count ExecStart commands, expected exactly 1" >&2
        return 1
    fi

    argv="${prop#*"$marker"}"      # everything after "argv[]="
    argv="${argv%% ; *}"           # up to the next " ; " field separator
    argv="$(printf '%s' "$argv" | sed 's/^[ \t]*//; s/[ \t]*$//')"

    case "$argv" in
        ''|*'"'*|*"'"*|*'\'*)
            echo "ExecStart is empty or contains quotes or backslashes" >&2
            return 1
            ;;
    esac

    printf '%s\n' "$argv"
}

# From ORIG_ARGV (an array), build NEW_ARGV with the Suricata configuration
# path replaced by $GENERATED_YAML. Handles "-c PATH", "-cPATH", "--config PATH"
# and "--config=PATH", matching whole arguments only. If there is no config
# option at all, "-c PATH" is appended. Fails if the option is given twice
# or has no value.
build_new_argv() {
    local i=0 n=${#ORIG_ARGV[@]} found=0 tok
    NEW_ARGV=()

    while [ "$i" -lt "$n" ]; do
        tok="${ORIG_ARGV[$i]}"
        case "$tok" in
            -c|--config)
                [ $((i + 1)) -lt "$n" ] || return 1
		[ -n "${ORIG_ARGV[$((i + 1))]}" ] || return 1
		NEW_ARGV+=("$tok" "$GENERATED_YAML")
                i=$((i + 2)); found=$((found + 1))
                ;;
            --config=*)
                NEW_ARGV+=("--config=$GENERATED_YAML")
                i=$((i + 1)); found=$((found + 1))
                ;;
            -c?*)
                NEW_ARGV+=("-c$GENERATED_YAML")
                i=$((i + 1)); found=$((found + 1))
                ;;
            *)
                NEW_ARGV+=("$tok")
                i=$((i + 1))
                ;;
        esac
    done

    [ "$found" -le 1 ] || return 1
    [ "$found" -eq 1 ] || NEW_ARGV+=(-c "$GENERATED_YAML")
    return 0
}

# ============================================
# Generate configured Suricata YAML
# ============================================

echo ""
echo "Generating Suricata configuration..."

STATE_FILES=true

cp "$YAML" "$GENERATED_YAML"

# Update HOME_NET
sed -i "s|^    HOME_NET:.*|    HOME_NET: \"[$HOME_NET]\"|" "$GENERATED_YAML"

# Add WEB_SERVER address group (drop any earlier entry first so re-runs don't duplicate it)
sed -i '/^    WEB_SERVER:/d' "$GENERATED_YAML"
sed -i "/^    EXTERNAL_NET:/a\\    WEB_SERVER: \"[$WEB_SERVER]\"" "$GENERATED_YAML"

# Update AF_PACKET monitoring interface (first entry only; leave the 'default' entry alone)
sed -i "/^af-packet:/{n;s|^  - interface:.*|  - interface: $INTERFACE|}" "$GENERATED_YAML"

# Capture filter for the monitoring interface:
#  - "not host $SENSOR_IP" ignores the sensor's own traffic (EveBox, SSH, ...).
#  - "not ether src $SENSOR_MAC" drops the copy of each routed packet that
#    leaves the sensor, so every packet is inspected once.
# Any active bpf-filter already in the af-packet section is removed first so
# the key is never duplicated.
BPF_FILTER="not host $SENSOR_IP and not ether src $SENSOR_MAC"

sed -i '/^af-packet:/,/^[a-z]/{/^    bpf-filter:/d}' "$GENERATED_YAML"

BPF_TMP="$(mktemp)"
awk -v filter="$BPF_FILTER" '
    { print }
    /^af-packet:/ { inaf = 1; next }
    inaf && /^  - interface:/ && !done {
        print "    bpf-filter: \"" filter "\""
        done = 1
        inaf = 0
    }
' "$GENERATED_YAML" > "$BPF_TMP"
cat "$BPF_TMP" > "$GENERATED_YAML"
rm -f "$BPF_TMP"

if ! grep -q "^    bpf-filter: \"$BPF_FILTER\"" "$GENERATED_YAML"; then
    echo "ERROR: Could not add the capture filter to the af-packet section of $GENERATED_YAML."
    exit 1
fi

# Make sure the project rules file is loaded (exactly once)
if ! ensure_rule_file "$GENERATED_YAML" "$LOCAL_RULES"; then
    echo "ERROR: Could not update rule-files in $GENERATED_YAML."
    echo "It must contain a top-level 'rule-files:' list written one item per line."
    exit 1
fi

echo "Generated YAML: $GENERATED_YAML"

# ============================================
# Prepare rules installation
# ============================================

echo ""
echo "Installing project rules..."

RULES_DIR="$(dirname "$LOCAL_RULES")"
mkdir -p "$RULES_DIR"

# Install project rules
cp "$PROJECT_RULES" "$LOCAL_RULES"

# ============================================
# Validate generated configuration and rules
# ============================================

echo ""
echo "Validating Suricata configuration..."

if ! suricata -T -c "$GENERATED_YAML"; then
    echo ""
    echo "ERROR: Suricata configuration validation failed."
    exit 1
fi

# ============================================
# Routing: forwarding on, ICMP redirects off
# ============================================
#
# Kali and the target send their traffic through this sensor, so the sensor
# must forward packets. It must also NOT send ICMP redirects: a redirect tells
# a host "the destination is on your own subnet, go direct", and the host
# would then bypass the sensor and Suricata would only see half the traffic.

if [ "$USE_ROUTING" = false ]; then

    echo ""
    echo "Skipping routing configuration (--no-routing)."

else

    echo ""
    echo "Configuring IP forwarding and ICMP redirects..."

    STATE_SYSCTL=true

    cat > "$SYSCTL_FILE" << EOF
net.ipv4.ip_forward=1
net.ipv4.conf.all.send_redirects=0
net.ipv4.conf.$INTERFACE.send_redirects=0
EOF

    sysctl --system >/dev/null

    echo "Wrote $SYSCTL_FILE"
fi

# ============================================
# Point the Suricata service at the generated YAML
# ============================================

SERVICE_UPDATED=false

if [ "$USE_SYSTEMD" = false ]; then

    echo ""
    echo "Skipping systemd configuration (--no-systemd)."

elif ! command -v systemctl >/dev/null 2>&1 || ! systemctl cat "$SERVICE" >/dev/null 2>&1; then

    echo ""
    echo "WARNING: systemd service $SERVICE was not found, so the service was not changed."

else

    echo ""
    echo "Configuring $SERVICE to use the generated YAML..."

    # Work from the service's effective configuration WITHOUT this script's
    # own drop-in, so a re-run never builds on its previous output and any
    # other overrides (override.conf, a replaced unit file, ...) are respected.
    STATE_DROPIN=true
    rm -f "$DROPIN_FILE"
    systemctl daemon-reload

    if systemctl cat "$SERVICE" 2>/dev/null | grep -Eq '^ExecStart=[-@:+!]'; then
        echo "ERROR: $SERVICE uses a special ExecStart prefix (-, @, :, + or !)."
        echo "This script cannot copy that safely. Re-run with --no-systemd and start"
        echo "Suricata with the generated file yourself."
        exit 1
    fi

    if ! ORIG_ARGV_STR="$(read_exec_argv)"; then
        echo "ERROR: Could not read a single, plain ExecStart command for $SERVICE."
        echo "Re-run with --no-systemd and start Suricata with the generated file yourself."
        exit 1
    fi

    read -r -a ORIG_ARGV <<< "$ORIG_ARGV_STR"

    if ! build_new_argv; then
        echo "ERROR: The ExecStart line has an unusable -c/--config option:"
        echo "  $ORIG_ARGV_STR"
        exit 1
    fi

    NEW_EXEC="${NEW_ARGV[*]}"
    ESCAPED_EXEC="${NEW_EXEC//%/%%}"    # systemd treats a single % as a specifier

    # Tell the user about other drop-ins that set ExecStart: ours is applied
    # last, so later edits to ExecStart in those files only take effect after
    # this script is run again.
    OTHER_EXEC_FILES=""
    for F in $(systemctl show "$SERVICE" -p DropInPaths --value 2>/dev/null); do
        if grep -Eq '^ExecStart=.' "$F" 2>/dev/null; then
            OTHER_EXEC_FILES="$OTHER_EXEC_FILES $F"
        fi
    done

    if [ -n "$OTHER_EXEC_FILES" ]; then
        echo "NOTE: other drop-ins already set ExecStart:$OTHER_EXEC_FILES"
        echo "      Their command line is kept, with only the config path replaced."
        echo "      Re-run this script after editing ExecStart in those files."
    fi

    mkdir -p "$DROPIN_DIR"

    # Use the suricata account if it exists; otherwise run as root.
    if id -u suricata >/dev/null 2>&1; then
        RUN_OWNER="suricata"
    else
        RUN_OWNER="root"
    fi
    RUN_GROUP="$(id -gn "$RUN_OWNER")"

    cat > "$DROPIN_FILE" << EOF
# Managed by scripts/setup.sh; re-run the script instead of editing this file.
# This is the service's effective ExecStart (including any other drop-ins and
# overrides) with only the Suricata config path replaced. The zz- file name
# makes systemd apply it after the other drop-ins.
# To go back to the default: delete this file and run "systemctl daemon-reload".
[Service]
ExecStartPre=/usr/bin/install -d -o $RUN_OWNER -g $RUN_GROUP -m 0755 /run/suricata
ExecStart=
ExecStart=$ESCAPED_EXEC
EOF

    echo "Created systemd drop-in: $DROPIN_FILE"

    systemctl daemon-reload

    # Check what systemd will really run before restarting anything.
    if ! EFFECTIVE="$(read_exec_argv)" || [ "$EFFECTIVE" != "$NEW_EXEC" ]; then
        echo ""
        echo "ERROR: systemd would not run the expected command."
        echo "  expected: $NEW_EXEC"
        echo "  effective: ${EFFECTIVE:-(unreadable)}"
        echo "Another drop-in or unit file probably overrides ExecStart after ours."
        echo "Inspect the merged unit with: systemctl cat $SERVICE"
        exit 1
    fi

    echo "Restarting $SERVICE..."

    STATE_RESTARTED=true

    if ! systemctl restart "$SERVICE"; then
        echo ""
        echo "ERROR: Failed to restart $SERVICE."
        journalctl -u "$SERVICE" -n 20 --no-pager 2>/dev/null || true
        exit 1
    fi

    # Suricata can take a few seconds to load the rules; wait for it to
    # either settle or fail.
    STATE=""
    for _ in $(seq 1 15); do
        sleep 1
        STATE="$(systemctl is-active "$SERVICE" || true)"
        if [ "$STATE" = "failed" ] || [ "$STATE" = "inactive" ]; then
            break
        fi
    done

    if [ "$STATE" = "failed" ] || [ "$STATE" = "inactive" ]; then
        echo ""
        echo "ERROR: $SERVICE is $STATE after the restart."
        journalctl -u "$SERVICE" -n 20 --no-pager 2>/dev/null || true
        exit 1
    fi

    if [ "$STATE" != "active" ]; then
        echo ""
        echo "ERROR: $SERVICE did not become active within 15 seconds (state: $STATE)."
        journalctl -u "$SERVICE" -n 20 --no-pager 2>/dev/null || true
        exit 1
    fi

    SERVICE_UPDATED=true
    echo "$SERVICE is running with the generated configuration."
fi

# ============================================
# Setup complete
# ============================================

FINISHED=true

echo ""
echo "================================"
echo " Suricata IDS Setup Complete!"
echo "================================"
echo "Generated YAML: $GENERATED_YAML"
echo "Installed rules: $LOCAL_RULES"
echo ""
echo "Suricata configuration validated successfully."

if [ "$SERVICE_UPDATED" = true ]; then
    echo "Service drop-in: $DROPIN_FILE"
    echo "Check it with:   systemctl show $SERVICE -p ExecStart"
else
    echo ""
    echo "The Suricata service was NOT changed. To run Suricata with the"
    echo "generated configuration, start it with:"
    echo "  suricata -c $GENERATED_YAML --af-packet"
fi

if [ "$USE_ROUTING" = true ]; then
    echo ""
    echo "Next: route the other VMs through this sensor ($SENSOR_IP)."
    echo "  On the attacker ($ATTACKER_IP):"
    echo "    sudo ip route replace $WEB_SERVER/32 via $SENSOR_IP"
    echo "  On the web server ($WEB_SERVER):"
    echo "    sudo ip route replace $ATTACKER_IP/32 via $SENSOR_IP"
    echo "  These commands last until reboot; see the README for the persistent"
    echo "  nmcli (Kali) and Netplan (Ubuntu) versions."
    echo "  Check with: traceroute $WEB_SERVER   (the sensor must be hop 1)"
fi
