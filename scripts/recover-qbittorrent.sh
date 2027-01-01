#!/bin/bash

set -euo pipefail

# KingyPiNAS - Automatic qBittorrent recovery
# Stage 3 - Dry-run recovery, live safety checks and cooldown
# No automatic container restarts enabled

# -----------------------------------------------------------------------------
# Configuration
# -----------------------------------------------------------------------------

RECOVERY_MODE="dry-run"

if [[ "${1:-}" == "--execute" ]]; then

    if (( $# != 1 )); then
        echo "Execute mode does not accept test file arguments"
        exit 1
    fi

    if ! mountpoint -q /srv; then
        echo "RAID is not mounted"
        exit 1
    fi

    RECOVERY_MODE="execute"
    STATUS_FILE="/srv/home-server/dashboard/status.json"
    STATE_FILE="/srv/kingypinas-state/qbittorrent-live.json"

else
    STATUS_FILE="${1:-/srv/home-server/dashboard/status.json}"
    STATE_FILE="${2:-/srv/kingypinas-state/qbittorrent-dry-run.json}"
fi

RECOVERY_HISTORY_FILE="${STATE_FILE%.json}-history.json"
LOCK_FILE="${STATE_FILE%.json}.lock"

# Timing thresholds (seconds)
MAX_DATA_AGE=120
MAX_SAMPLE_GAP=120
MIN_FAULT_DURATION=300
RECOVERY_COOLDOWN=1800

# Timestamp validation
TIMESTAMP_PATTERN='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[+-][0-9]{2}:[0-5][0-9]$'

# -----------------------------------------------------------------------------
# Functions
# -----------------------------------------------------------------------------

verify_recovery() {
    local attempt
    local live_info

    # Allow qBittorrent time to reconnect and rebuild its DHT table.
    for (( attempt=1; attempt<=8; attempt++ )); do
        sleep 15

        echo "Post-recovery verification: attempt $attempt of 8"

        if validate_live_conditions &&
            live_info=$(docker exec qbittorrent curl -fsS --max-time 10 \
                http://127.0.0.1:8080/api/v2/transfer/info) &&
            jq -se '
                length == 1 and
                (.[0] |
                    type == "object" and
                    .connection_status == "connected" and
                    (.dht_nodes | type == "number" and . > 0 and . == floor)
                )
            ' <<< "$live_info" >/dev/null; then

            echo "Recovery successful: connectivity restored"
            return 0
        fi
    done

    echo "Recovery unsuccessful: restored connectivity not confirmed"
    return 1
}

perform_recovery() {
    case "$RECOVERY_MODE" in
        dry-run)
            dry_run_recovery
            ;;

        execute)
            echo "Restarting qBittorrent container"

            if docker restart qbittorrent; then
                echo "qBittorrent restart command succeeded"
                verify_recovery
            else
                echo "qBittorrent restart command failed"
                return 1
            fi
            ;;

        *)
            echo "Invalid recovery mode"
            return 1
            ;;
    esac
}

validate_live_connectivity() {
    local live_info

    # Obtain current connectivity information directly from qBittorrent.
    if ! live_info=$(docker exec qbittorrent curl -fsS --max-time 10 \
        http://127.0.0.1:8080/api/v2/transfer/info); then
        echo "Unable to obtain live connectivity information"
        return 1
    fi

    # Validate the API response.
    if ! jq -se '
        length == 1 and
        (.[0] |
            type == "object" and
            (
                .connection_status == "connected" or
                .connection_status == "firewalled" or
                .connection_status == "disconnected"
            ) and
            (.dht_nodes | type == "number" and . >= 0 and . == floor)
        )
    ' <<< "$live_info" >/dev/null; then
        echo "Invalid live connectivity information"
        return 1
    fi

    # Confirm that the connectivity fault still exists.
    if jq -e '
        (
            .connection_status == "firewalled" or
            .connection_status == "disconnected"
        ) and
        .dht_nodes == 0
    ' <<< "$live_info" >/dev/null; then
        echo "Live connectivity fault confirmed"
        return 0
    fi

    echo "Live connectivity fault no longer present"
    return 1
}

record_recovery_attempt() {
    local timestamp="$1"

    jq -n --argjson timestamp "$timestamp" '{
        last_recovery_attempt_epoch: $timestamp
    }' > "${RECOVERY_HISTORY_FILE}.tmp" || return 1

    mv "${RECOVERY_HISTORY_FILE}.tmp" "$RECOVERY_HISTORY_FILE"
}

validate_recovery_cooldown() {
    local now="$1"
    local history_json
    local last_attempt
    local elapsed

    if ! history_json=$(cat "$RECOVERY_HISTORY_FILE"); then
        echo "Unable to read recovery history"
        return 1
    fi

    if ! jq -se --argjson now "$now" '
        if length == 1 and (.[0] | type) == "object" then
            .[0] |
            has("last_recovery_attempt_epoch") and
            (
                (.last_recovery_attempt_epoch == null) or
                (
                    (.last_recovery_attempt_epoch |
                        type == "number" and . > 0 and . == floor)
                    and
                    (.last_recovery_attempt_epoch <= $now)
                )
            )
        else
            false
        end
    ' <<< "$history_json" >/dev/null; then
        echo "Invalid recovery history"
        return 1
    fi

    last_attempt=$(jq -r '.last_recovery_attempt_epoch' <<< "$history_json")

    if [[ "$last_attempt" == "null" ]]; then
        echo "No previous recovery attempt"
        return 0
    fi

    elapsed=$((now - last_attempt))

    if (( elapsed < RECOVERY_COOLDOWN )); then
        echo "Recovery cooldown active"
        return 1
    fi

    echo "Recovery cooldown passed"
    return 0
}

dry_run_recovery()  {
    echo "[DRY RUN] Would restart qBittorrent container"
}

validate_live_conditions() {
    local live_vpn_health
    local live_qbittorrent_state

    # Obtain live VPN health.
    if ! live_vpn_health=$(docker inspect -f '{{.State.Health.Status}}' gluetun); then
        echo "Unable to determine live VPN health"
        return 1
    fi

    # Obtain live qBittorrent state.
    if ! live_qbittorrent_state=$(docker inspect -f '{{.State.Status}}' qbittorrent); then
        echo "Unable to determine live qBittorrent state"
        return 1
    fi

    # Check that VPN is healthy.
    if [[ "$live_vpn_health" != "healthy" ]]; then
        echo "Live VPN is not healthy"
        return 1
    fi

    # Check that qBittorrent is running.
    if [[ "$live_qbittorrent_state" != "running" ]]; then
        echo "Live qBittorrent is not running"
        return 1
    fi

    echo "Live safety checks passed"
    return 0
}

clear_fault_state() {
    jq -n '{
        fault_type: null,
        first_fault_epoch: null,
        last_fault_epoch: null
    }' > "${STATE_FILE}.tmp" || return 1

    mv "${STATE_FILE}.tmp" "$STATE_FILE"
}

start_fault_state() {
    local new_fault_type="$1"
    local timestamp="$2"

    jq -n \
        --arg fault "$new_fault_type" \
        --argjson timestamp "$timestamp" \
        '{
            fault_type: $fault,
            first_fault_epoch: $timestamp,
            last_fault_epoch: $timestamp
        }' > "${STATE_FILE}.tmp" || return 1

    mv "${STATE_FILE}.tmp" "$STATE_FILE"
}

update_fault_state() {
    local existing_state_json="$1"
    local timestamp="$2"

    jq --argjson timestamp "$timestamp" \
        '.last_fault_epoch = $timestamp' \
        <<< "$existing_state_json" \
        > "${STATE_FILE}.tmp" || return 1

    mv "${STATE_FILE}.tmp" "$STATE_FILE"
}

validate_recovery_state() {
    local recovery_json="$1"

    # Validate JSON structure.
    if ! jq -se 'length == 1 and (.[0] | type) == "object"' \
        <<< "$recovery_json" >/dev/null; then
        echo "Invalid recovery JSON structure"
        return 1
    fi

    # Validate required fields.
    if ! jq -e 'has("fault_type") and
                has("first_fault_epoch") and
                has("last_fault_epoch")' \
        <<< "$recovery_json" >/dev/null; then
        echo "Missing required recovery state fields"
        return 1
    fi

    # Validate fault type.
    if ! jq -e '(.fault_type == "qbittorrent_connectivity") or
                (.fault_type == null)' \
        <<< "$recovery_json" >/dev/null; then
        echo "Invalid recovery fault type"
        return 1
    fi

    # Validate state consistency and timestamps.
    if ! jq -e '
        (
            (.fault_type == null) and
            (.first_fault_epoch == null) and
            (.last_fault_epoch == null)
        )
        or
        (
            (.fault_type == "qbittorrent_connectivity") and
            (.first_fault_epoch | type == "number" and . > 0 and . == floor) and
            (.last_fault_epoch | type == "number" and . > 0 and . == floor) and
            (.first_fault_epoch <= .last_fault_epoch)
        )
    ' <<< "$recovery_json" >/dev/null; then
        echo "Invalid or inconsistent recovery state"
        return 1
    fi

    return 0
}

validate_monitoring_data() {
    local monitoring_json="$1"

    # Validate JSON structure.
    if ! jq -se 'length == 1 and (.[0] | type) == "object"' \
        <<< "$monitoring_json" >/dev/null; then
        echo "Invalid monitoring JSON structure"
        return 1
    fi

    # Validate DHT node count.
    if ! jq -e '(.qbittorrent_dht_nodes | type) == "number" and
                (.qbittorrent_dht_nodes >= 0) and
                (.qbittorrent_dht_nodes == (.qbittorrent_dht_nodes | floor))' \
        <<< "$monitoring_json" >/dev/null; then
        echo "Invalid DHT node measurement"
        return 1
    fi

    # Validate qBittorrent connection status.
    if ! jq -e '(.qbittorrent_connection_status == "connected") or
                (.qbittorrent_connection_status == "firewalled") or
                (.qbittorrent_connection_status == "disconnected")' \
        <<< "$monitoring_json" >/dev/null; then
        echo "Invalid or unavailable qBittorrent connection status"
        return 1
    fi

    # Validate VPN health.
    if ! jq -e '(.vpn_health == "healthy") or
                (.vpn_health == "unhealthy") or
                (.vpn_health == "starting")' \
        <<< "$monitoring_json" >/dev/null; then
        echo "Invalid or unavailable VPN health status"
        return 1
    fi

    # Validate container state.
    if ! jq -e '(.qbittorrent_state == "created") or
                (.qbittorrent_state == "running") or
                (.qbittorrent_state == "paused") or
                (.qbittorrent_state == "restarting") or
                (.qbittorrent_state == "removing") or
                (.qbittorrent_state == "exited") or
                (.qbittorrent_state == "dead")' \
        <<< "$monitoring_json" >/dev/null; then
        echo "Invalid or unavailable qBittorrent container state"
        return 1
    fi

    # Validate timestamp type and length.
    if ! jq -e '(.generated_at | type == "string" and length == 25)' \
        <<< "$monitoring_json" >/dev/null; then
        echo "Invalid or unavailable generated timestamp"
        return 1
    fi

    return 0
}

# -----------------------------------------------------------------------------
# Prevent overlapping recovery checks
# -----------------------------------------------------------------------------

if ! exec 9>>"$LOCK_FILE"; then
    echo "Unable to open recovery lock file"
    exit 1
fi

if flock -n -E 75 9; then
    :
else
    lock_rc=$?

    if (( lock_rc == 75 )); then
        echo "Another recovery check is already running"
        exit 0
    fi

    echo "Unable to acquire recovery lock"
    exit 1
fi

# -----------------------------------------------------------------------------
# Read and validate the monitoring snapshot
# -----------------------------------------------------------------------------

status_json=$(cat "$STATUS_FILE")


if ! validate_monitoring_data "$status_json"; then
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

    # Identify a potential connectivity fault.
    if [[ ( "$qbittorrent_connection_status" == "firewalled" ||
            "$qbittorrent_connection_status" == "disconnected" )
        && "$qbittorrent_dht_nodes" == "0" ]]; then

        echo "Potential fault detected"

        # Read the existing recovery state.
        state_json=$(cat "$STATE_FILE")

        # Validate recovery state.
        if ! validate_recovery_state "$state_json"; then
            exit 1
        fi

        fault_type=$(jq -r '.fault_type' <<< "$state_json")
        first_fault_epoch=$(jq -r '.first_fault_epoch' <<< "$state_json")
        last_fault_epoch=$(jq -r '.last_fault_epoch' <<< "$state_json")

        echo "Fault type: $fault_type"
        echo "First Fault time: $first_fault_epoch"
        echo "Last Fault time: $last_fault_epoch"

        # Record a newly detected fault.
        if [[ "$fault_type" == "null" ]]; then
            echo "New fault detected"

	    start_fault_state "qbittorrent_connectivity" "$generated_epoch"


        # Evaluate an existing fault.
        elif [[ "$fault_type" == "qbittorrent_connectivity" ]]; then
            echo "Existing fault detected"

            sample_gap=$((generated_epoch - last_fault_epoch))
            fault_duration=$((generated_epoch - first_fault_epoch))

            echo "Sample gap: $sample_gap seconds"
            echo "Fault duration: $fault_duration seconds"

            # Determine whether the fault history can be continued.
            if (( sample_gap < 0 )); then
                echo "Out-of-order measurement"
	        clear_fault_state

            elif (( sample_gap == 0 )); then
                echo "Duplicate measurement"

            elif (( sample_gap > MAX_SAMPLE_GAP )); then
                echo "Excessive gap between observations"
		start_fault_state "$fault_type" "$generated_epoch"

            else
                echo "Continuing fault detected"

                update_fault_state "$state_json" "$generated_epoch"

                if (( fault_duration >= MIN_FAULT_DURATION )); then
                    echo "Persistent fault confirmed"

                    if validate_live_conditions && validate_live_connectivity; then
                        attempt_epoch=$(date +%s)

                        if validate_recovery_cooldown "$attempt_epoch"; then
                            if record_recovery_attempt "$attempt_epoch"; then
                                perform_recovery
                            else
                                echo "Recovery aborted: unable to record attempt"
                            fi
                        else
                            echo "Recovery aborted: cooldown check failed"
                        fi
                    else
                        echo "Recovery aborted: live safety checks failed"
                    fi
                else
                    echo "Fault duration below recovery threshold"
                fi

            fi

        else
            echo "Invalid fault type"
            exit 1
        fi

    else
        echo "No potential fault detected"
        clear_fault_state
    fi

else
    echo "Preliminary checks failed"
fi
