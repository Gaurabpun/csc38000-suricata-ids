#!/bin/bash

set -e

# ============================================
# Find project root directory
# ============================================

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_DIR"

CONFIG="config/network.conf"
PROJECT_RULES="rules/local.rules"
GENERATED_YAML="/etc/suricata/suricata.generated.yaml"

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
echo "--------------------------------"

# ============================================
# Generate configured Suricata YAML
# ============================================

echo ""
echo "Generating Suricata configuration..."

# Preserve the previous generated YAML if it exists
YAML_BACKUP="$(mktemp)"

if [ -f "$GENERATED_YAML" ]; then
    cp "$GENERATED_YAML" "$YAML_BACKUP"
    HAD_EXISTING_YAML=true
else
    HAD_EXISTING_YAML=false
fi

cp "$YAML" "$GENERATED_YAML"

# Update HOME_NET
sed -i "s|^    HOME_NET:.*|    HOME_NET: \"[$HOME_NET]\"|" "$GENERATED_YAML"

# Add WEB_SERVER address group
sed -i "/^    EXTERNAL_NET:/a\\    WEB_SERVER: \"[$WEB_SERVER]\"" "$GENERATED_YAML"

# Update AF_PACKET monitoring interface
sed -i "/^af-packet:/,/^[^ ]/ s|^  - interface:.*|  - interface: $INTERFACE|" "$GENERATED_YAML"

echo "Generated YAML: $GENERATED_YAML"

# ============================================
# Prepare rules installation
# ============================================

echo ""
echo "Installing project rules..."

RULES_DIR="$(dirname "$LOCAL_RULES")"
mkdir -p "$RULES_DIR"

# Preserve existing rules in case validation fails
RULES_BACKUP="$(mktemp)"

if [ -f "$LOCAL_RULES" ]; then
    cp "$LOCAL_RULES" "$RULES_BACKUP"
    HAD_EXISTING_RULES=true
else
    HAD_EXISTING_RULES=false
fi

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
    echo "Rolling back changes..."

    # Restore previous rules
    if [ "$HAD_EXISTING_RULES" = true ]; then
        cp "$RULES_BACKUP" "$LOCAL_RULES"
        echo "Previous rules restored."
    else
        rm -f "$LOCAL_RULES"
        echo "New rules removed."
    fi

    # Restore previous generated YAML
    if [ "$HAD_EXISTING_YAML" = true ]; then
        cp "$YAML_BACKUP" "$GENERATED_YAML"
        echo "Previous generated YAML restored."
    else
        rm -f "$GENERATED_YAML"
        echo "New generated YAML removed."
    fi

    rm -f "$RULES_BACKUP" "$YAML_BACKUP"

    exit 1
fi

# Remove temporary backups after successful validation
rm -f "$RULES_BACKUP" "$YAML_BACKUP"

# ============================================
# Setup complete
# ============================================

echo ""
echo "================================"
echo " Suricata IDS Setup Complete!"
echo "================================"
echo "Generated YAML: $GENERATED_YAML"
echo "Installed rules: $LOCAL_RULES"
echo ""
echo "Suricata configuration validated successfully."
