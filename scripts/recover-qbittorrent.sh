#!/bin/bash

set -euo pipefail

# KingyPiNAS - Automatic qBittorrent recovery
# Stage 1 - Monitoring validation and fault detection
# Observation only - no automatic recovery actions

# -----------------------------------------------------------------------------
# Configuration
# -----------------------------------------------------------------------------

STATUS_FILE="${1:-/srv/home-server/dashboard/status.json}"
MAX_DATA_AGE=120
TIMESTAMP_PATTERN='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[+-][0-9]{2}:[0-5][0-9]$'

# -----------------------------------------------------------------------------
# Read and validate the monitoring snapshot
# -----------------------------------------------------------------------------

# Read the JSON file once to ensure all checks use the same snapshot.
status_json=$(cat "$STATUS_FILE")

# Validate that the monitoring data contains exactly one JSON object.
if ! jq -se 'length == 1 and (.[0] | type) == "object"' <<< "$status_json" >/dev/null; then
    echo "Invalid monitoring JSON structure"
    exit 1
fi

# Validate that the DHT node count is a non-negative whole number.
if ! jq -e '(.qbittorrent_dht_nodes | type) == "number" and
            (.qbittorrent_dht_nodes >= 0) and
            (.qbittorrent_dht_nodes == (.qbittorrent_dht_nodes | floor))' <<< "$status_json" >/dev/null; then
    echo "Invalid DHT node measurement"
    exit 1
fi

# Validate qBittorrent connection status.
if ! jq -e '(.qbittorrent_connection_status == "connected") or
            (.qbittorrent_connection_status == "firewalled") or
            (.qbittorrent_connection_status == "disconnected")' <<< "$status_json" >/dev/null; then
    echo "Invalid or unavailable qBittorrent connection status"
    exit 1
fi

# Validate VPN health status.
if ! jq -e '(.vpn_health == "healthy") or
            (.vpn_health == "unhealthy") or
            (.vpn_health == "starting")' <<< "$status_json" >/dev/null; then
    echo "Invalid or unavailable VPN health status"
    exit 1
fi

# Validate qBittorrent container state.
if ! jq -e '(.qbittorrent_state == "created") or
            (.qbittorrent_state == "running") or
            (.qbittorrent_state == "paused") or
            (.qbittorrent_state == "restarting") or
            (.qbittorrent_state == "removing") or
            (.qbittorrent_state == "exited") or
            (.qbittorrent_state == "dead")' <<< "$status_json" >/dev/null; then
    echo "Invalid or unavailable qBittorrent container state"
    exit 1
fi

# Validate the generated timestamp type and length.
if ! jq -e '(.generated_at | type == "string" and length == 25)' <<< "$status_json" >/dev/null; then
    echo "Invalid or unavailable generated timestamp"
    exit 1
fi

# -----------------------------------------------------------------------------
# Extract and display monitoring measurements
# -----------------------------------------------------------------------------

generated_at=$(jq -r '.generated_at' <<< "$status_json")
vpn_health=$(jq -r '.vpn_health' <<< "$status_json")
qbittorrent_state=$(jq -r '.qbittorrent_state' <<< "$status_json")
qbittorrent_connection_status=$(jq -r '.qbittorrent_connection_status' <<< "$status_json")
qbittorrent_dht_nodes=$(jq -r '.qbittorrent_dht_nodes' <<< "$status_json")

echo "Generated at: $generated_at"
echo "VPN Health: $vpn_health"
echo "qBittorrent state: $qbittorrent_state"
echo "Connection status: $qbittorrent_connection_status"
echo "DHT nodes: $qbittorrent_dht_nodes"

# -----------------------------------------------------------------------------
# Validate timestamp and data freshness
# -----------------------------------------------------------------------------

# Check that the timestamp matches the expected format.
if [[ ! "$generated_at" =~ $TIMESTAMP_PATTERN ]]; then
    echo "Invalid monitoring timestamp format"
    exit 1
fi

# Convert timestamps to epoch seconds.
current_epoch=$(date +%s)

if ! generated_epoch=$(date -d "$generated_at" +%s); then
    echo "Invalid monitoring timestamp"
    exit 1
fi

# Reject stale or future monitoring data.
data_age=$((current_epoch - generated_epoch))
echo "Data age: $data_age seconds"

if (( data_age >= 0 && data_age <= MAX_DATA_AGE )); then
    echo "Data freshness check passed"
else
    echo "Data freshness check failed"
    exit 0
fi

# -----------------------------------------------------------------------------
# Evaluate potential connectivity faults
# -----------------------------------------------------------------------------

# Only evaluate connectivity when the VPN is healthy and qBittorrent is running.
if [[ "$vpn_health" == "healthy" && "$qbittorrent_state" == "running" ]]; then
    echo "Preliminary checks passed"

    # A firewalled or disconnected connection with zero DHT nodes indicates
    # a potential fault. Report only; do not restart the container.
    if [[ ( "$qbittorrent_connection_status" == "firewalled" || "$qbittorrent_connection_status" == "disconnected" )
        && "$qbittorrent_dht_nodes" == "0" ]]; then
        echo "Potential fault detected"
    else
        echo "No potential fault detected"
    fi
else
    echo "Preliminary checks failed"
fi
