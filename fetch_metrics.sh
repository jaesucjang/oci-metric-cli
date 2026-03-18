#!/bin/bash
# ============================================================
# fetch_metrics.sh - OCI DB Metric Collector (Standalone)
# ============================================================
# PostgreSQL/MySQL 메트릭을 시계열 JSON+CSV로 수집
# 기반: /tmp/oci-db-metric-report/fetch_metrics.sh
#
# Usage:
#   ./fetch_metrics.sh                    # uses config.env
#   ./fetch_metrics.sh /path/to/config.env
# ============================================================

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CONFIG_FILE="${1:-${SCRIPT_DIR}/config.env}"

# --- Load config ---
if [ ! -f "$CONFIG_FILE" ]; then
  echo "ERROR: Config file not found: $CONFIG_FILE"
  echo "  Edit config.env with your settings"
  exit 1
fi
source "$CONFIG_FILE"

# --- Validate required fields ---
MISSING=""
[ -z "${COMPARTMENT_ID:-}" ] && MISSING="$MISSING COMPARTMENT_ID"
[ -z "${NAMESPACE:-}" ] && MISSING="$MISSING NAMESPACE"
[ -z "${START_TIME:-}" ] && MISSING="$MISSING START_TIME"
[ -z "${END_TIME:-}" ] && MISSING="$MISSING END_TIME"
if [ -n "$MISSING" ]; then
  echo "ERROR: Missing required fields:$MISSING"
  exit 1
fi
INTERVAL="${INTERVAL:-1m}"

# --- Dependency check ---
for CMD in oci jq; do
  if ! command -v $CMD &>/dev/null; then
    echo "ERROR: $CMD not found. Please install it first."
    exit 1
  fi
done

# --- OCI CLI args ---
OCI_PROFILE_ARG=""
if [ -n "${OCI_PROFILE:-}" ] && [ "$OCI_PROFILE" != "DEFAULT" ]; then
  OCI_PROFILE_ARG="--profile $OCI_PROFILE"
fi
OCI_CONFIG_ARG=""
OCI_CONFIG_PATH="${OCI_CONFIG_FILE:-$HOME/.oci/config}"
OCI_CONFIG_PATH="${OCI_CONFIG_PATH/#\~/$HOME}"
if [ -n "${OCI_CONFIG_FILE:-}" ] && [ "$OCI_CONFIG_FILE" != "~/.oci/config" ]; then
  OCI_CONFIG_ARG="--config-file $OCI_CONFIG_FILE"
fi

# --- Pre-checks ---
echo "[Pre-check] OCI CLI: $(which oci) ($(oci --version 2>&1 | head -1))"

if [ ! -f "$OCI_CONFIG_PATH" ]; then
  echo "ERROR: OCI config not found: $OCI_CONFIG_PATH"
  exit 1
fi
echo "[Pre-check] Config file: OK"

# Check API key
KEY_FILE=$(grep -A20 "^\[${OCI_PROFILE:-DEFAULT}\]" "$OCI_CONFIG_PATH" 2>/dev/null | grep "^key_file" | head -1 | cut -d= -f2 | tr -d ' ')
KEY_FILE="${KEY_FILE/#\~/$HOME}"
if [ -n "$KEY_FILE" ] && [ ! -f "$KEY_FILE" ]; then
  echo "ERROR: API key not found: $KEY_FILE"
  exit 1
fi
echo "[Pre-check] API key: OK"

# Auth test
echo "[Pre-check] Testing authentication..."
if ! oci iam region list $OCI_CONFIG_ARG $OCI_PROFILE_ARG --output json &>/dev/null; then
  echo "ERROR: OCI authentication failed!"
  echo "  Check: API key registered? key_file path? Tenancy/User OCID?"
  exit 1
fi
echo "[Pre-check] Authentication: OK"

# Compartment & namespace test
echo "[Pre-check] Testing compartment access..."
COMP_TEST=$(oci monitoring metric list \
  $OCI_CONFIG_ARG $OCI_PROFILE_ARG \
  --compartment-id "$COMPARTMENT_ID" \
  --namespace "$NAMESPACE" \
  --output json 2>&1)
if [ $? -ne 0 ]; then
  echo "ERROR: Cannot access compartment or namespace!"
  echo "$COMP_TEST"
  exit 1
fi
METRIC_COUNT=$(echo "$COMP_TEST" | jq '.data | length' 2>/dev/null || echo "0")
echo "[Pre-check] Compartment: OK ($METRIC_COUNT metrics available)"
if [ "$METRIC_COUNT" = "0" ]; then
  echo "WARNING: No metrics found for '$NAMESPACE'. Check compartment/namespace."
  exit 1
fi

# --- Output directory ---
if [ -z "${OUTPUT_DIR:-}" ]; then
  OUTPUT_DIR="${SCRIPT_DIR}/output/metrics_${NAMESPACE}_$(date +%Y%m%d_%H%M%S)"
fi
mkdir -p "$OUTPUT_DIR"

echo ""
echo "============================================================"
echo " OCI DB Metric Collector"
echo "============================================================"
echo " Namespace  : $NAMESPACE"
echo " Interval   : $INTERVAL"
echo " Period     : $START_TIME ~ $END_TIME"
echo " Compartment: ${COMPARTMENT_ID:0:40}..."
echo " Profile    : ${OCI_PROFILE:-DEFAULT}"
echo " Output     : $OUTPUT_DIR/"
echo "============================================================"
echo ""

MAX_PARALLEL=${MAX_PARALLEL:-10}
STATUS_DIR=$(mktemp -d)

# --- Worker function ---
fetch_metric() {
  local metric_name="$1"
  local query_text="$2"
  local out_prefix="$3"

  local OUTPUT
  OUTPUT=$(oci monitoring metric-data summarize-metrics-data \
    $OCI_CONFIG_ARG $OCI_PROFILE_ARG \
    --compartment-id "$COMPARTMENT_ID" \
    --namespace "$NAMESPACE" \
    --query-text "$query_text" \
    --start-time "$START_TIME" --end-time "$END_TIME" \
    --output json 2>&1)
  local RC=$?

  echo "$OUTPUT" > "${OUTPUT_DIR}/${out_prefix}.json"

  if [ $RC -ne 0 ]; then
    echo "FAIL" > "${STATUS_DIR}/${out_prefix}"
    echo "  [FAIL] ${metric_name}"
    return
  fi

  local CSV_DATA
  CSV_DATA=$(jq -r '.data[0]."aggregated-datapoints"[]? | [.timestamp, .value] | @csv' \
    "${OUTPUT_DIR}/${out_prefix}.json" 2>/dev/null)
  echo "$CSV_DATA" > "${OUTPUT_DIR}/${out_prefix}.csv"

  if [ -z "$CSV_DATA" ]; then
    echo "EMPTY" > "${STATUS_DIR}/${out_prefix}"
    echo "  [EMPTY] ${metric_name}"
  else
    local POINTS=$(echo "$CSV_DATA" | wc -l | tr -d ' ')
    echo "SUCCESS" > "${STATUS_DIR}/${out_prefix}"
    echo "  [OK] ${metric_name} ($POINTS pts)"
  fi
}

# --- Build job list: metric_name|query_text|out_prefix ---
JOBS=()

if [ "$NAMESPACE" = "oci_postgresql" ]; then
  METRICS=(CpuUtilization MemoryUtilization Connections BufferCacheHitRatio \
           Deadlocks TxidWrapLimit \
           ReadIops WriteIops ReadLatency WriteLatency \
           ReadThroughput WriteThroughput \
           DataUsedStorage DataTotalStorage UsedStorage WalUsedStorage)

  for ROLE in PRIMARY READ_REPLICA; do
    for M in "${METRICS[@]}"; do
      JOBS+=("${M}|${M}[${INTERVAL}]{dbInstanceRole = \"${ROLE}\"}.mean()|${ROLE}_${M}")
    done
  done

elif [ "$NAMESPACE" = "oci_mysql_database" ]; then
  METRICS=(CPUUtilization MemoryUtilization MemoryUsed MemoryAllocated \
           OCPUsUsed OCPUsAllocated \
           ActiveConnections CurrentConnections \
           Statements StatementLatency \
           DbVolumeReadOperations DbVolumeWriteOperations \
           DbVolumeReadBytes DbVolumeWriteBytes DbVolumeUtilization \
           NetworkReceiveBytes NetworkTransmitBytes \
           StorageUsed StorageAllocated \
           BackupSize BackupTime BackupFailure)

  REPLICA_ONLY_METRICS=(ChannelLag ChannelFailure)

  # Detect replicas
  REPLICA_NAMES=$(oci monitoring metric list \
    $OCI_CONFIG_ARG $OCI_PROFILE_ARG \
    --compartment-id "$COMPARTMENT_ID" \
    --namespace "$NAMESPACE" \
    --name "ChannelLag" \
    --output json 2>/dev/null | jq -r '.data[].dimensions.resourceName // empty' 2>/dev/null | sort -u)

  SOURCE_FILTER=""
  if [ -n "${RESOURCE_NAME:-}" ]; then
    SOURCE_FILTER="{resourceName = \"${RESOURCE_NAME}\"}"
  fi

  # Source metrics
  for M in "${METRICS[@]}"; do
    JOBS+=("${M}|${M}[${INTERVAL}]${SOURCE_FILTER}.mean()|${M}")
  done

  # Replica metrics
  if [ -n "$REPLICA_NAMES" ]; then
    for RNAME in $REPLICA_NAMES; do
      for M in "${METRICS[@]}"; do
        case "$M" in BackupSize|BackupTime|BackupFailure) continue ;; esac
        JOBS+=("REPLICA_${M}|${M}[${INTERVAL}]{resourceName = \"${RNAME}\"}.mean()|REPLICA_${M}")
      done
      for M in "${REPLICA_ONLY_METRICS[@]}"; do
        JOBS+=("REPLICA_${M}|${M}[${INTERVAL}]{resourceName = \"${RNAME}\"}.mean()|REPLICA_${M}")
      done
    done
  else
    echo "  (No Read Replicas detected)"
  fi
else
  echo "ERROR: Unknown namespace: $NAMESPACE"
  echo "  Supported: oci_postgresql, oci_mysql_database"
  exit 1
fi

# --- Run parallel ---
TOTAL=${#JOBS[@]}
echo "Fetching $TOTAL metrics (max ${MAX_PARALLEL} parallel)..."
echo ""

RUNNING_PIDS=()
for JOB in "${JOBS[@]}"; do
  IFS='|' read -r MNAME MQUERY MPREFIX <<< "$JOB"

  fetch_metric "$MNAME" "$MQUERY" "$MPREFIX" &
  RUNNING_PIDS+=($!)

  while [ ${#RUNNING_PIDS[@]} -ge $MAX_PARALLEL ]; do
    NEW_PIDS=()
    for pid in "${RUNNING_PIDS[@]}"; do
      if kill -0 "$pid" 2>/dev/null; then
        NEW_PIDS+=("$pid")
      fi
    done
    RUNNING_PIDS=("${NEW_PIDS[@]}")
    [ ${#RUNNING_PIDS[@]} -ge $MAX_PARALLEL ] && sleep 0.1
  done
done
wait

# --- Results ---
SUCCESS_COUNT=$(grep -rl "SUCCESS" "${STATUS_DIR}/" 2>/dev/null | wc -l | tr -d ' ')
FAIL_COUNT=$(grep -rl "FAIL" "${STATUS_DIR}/" 2>/dev/null | wc -l | tr -d ' ')
EMPTY_COUNT=$(grep -rl "EMPTY" "${STATUS_DIR}/" 2>/dev/null | wc -l | tr -d ' ')
rm -rf "$STATUS_DIR"

# --- Metadata ---
cat > "${OUTPUT_DIR}/_metadata.json" <<EOFMETA
{
  "namespace": "$NAMESPACE",
  "compartment_id": "$COMPARTMENT_ID",
  "start_time": "$START_TIME",
  "end_time": "$END_TIME",
  "interval": "$INTERVAL",
  "bench_start": "${BENCH_START:-}",
  "bench_end": "${BENCH_END:-}",
  "resource_name": "${RESOURCE_NAME:-}",
  "report_title": "${REPORT_TITLE:-OCI DB Metric Report}",
  "collected_at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)",
  "oci_profile": "${OCI_PROFILE:-DEFAULT}",
  "total_metrics": $TOTAL,
  "success": $SUCCESS_COUNT,
  "empty": $EMPTY_COUNT,
  "failed": $FAIL_COUNT
}
EOFMETA

echo ""
echo "============================================================"
echo " Collection Summary"
echo "============================================================"
echo " Success (with data) : $SUCCESS_COUNT"
echo " Success (empty)     : $EMPTY_COUNT"
echo " Failed              : $FAIL_COUNT"
echo " Total               : $TOTAL"
echo " Output              : $OUTPUT_DIR/"
echo "============================================================"

if [ $SUCCESS_COUNT -eq 0 ] && [ $FAIL_COUNT -gt 0 ]; then
  echo ""
  echo "ERROR: All metric collections failed!"
  exit 1
fi

if [ $SUCCESS_COUNT -eq 0 ] && [ $EMPTY_COUNT -gt 0 ]; then
  echo ""
  echo "WARNING: All metrics returned empty data."
  echo "  Possible: DB not running during time range, wrong compartment, or metrics not yet available"
fi

echo ""
echo "Done. CSV files ready in: $OUTPUT_DIR/"
