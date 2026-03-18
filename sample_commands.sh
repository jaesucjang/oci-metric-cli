#!/bin/bash
# ============================================================
# sample_commands.sh - OCI CLI 메트릭 명령 샘플 모음
# ============================================================
# 복사해서 바로 실행 가능한 OCI CLI 명령 예시
# Profile: WESANG_POC
# ============================================================

PROFILE="DEFAULT"
COMPARTMENT="ocid1.compartment.oc1..aaaaaaaaysqvuhm6tqk7ery5pgw5usbowktw7z4jjarrnkuyasfb4pfzrxta"

# ============================================================
# 1. 기본 인증/접근 확인
# ============================================================

# OCI CLI 버전 확인
echo "=== OCI CLI Version ==="
oci --version

# 인증 테스트
echo "=== Auth Test ==="
oci iam region list --profile $PROFILE --output table

# ============================================================
# 2. 리소스 목록 조회
# ============================================================

# PostgreSQL 인스턴스 목록
echo "=== PostgreSQL Instances ==="
oci psql db-system-collection list-db-systems \
  --profile $PROFILE \
  --compartment-id "$COMPARTMENT" \
  --output table \
  --query 'data.items[].{name:"display-name",state:"lifecycle-state",shape:"shape"}'

# MySQL 인스턴스 목록
echo "=== MySQL Instances ==="
oci mysql db-system list \
  --profile $PROFILE \
  --compartment-id "$COMPARTMENT" \
  --output table \
  --query 'data[].{name:"display-name",state:"lifecycle-state",shape:"shape-name"}'

# ============================================================
# 3. 사용 가능한 메트릭 확인
# ============================================================

# PostgreSQL 메트릭 목록
echo "=== PostgreSQL Metrics ==="
oci monitoring metric list \
  --profile $PROFILE \
  --compartment-id "$COMPARTMENT" \
  --namespace oci_postgresql \
  --output json | jq -r '.data[].name' | sort -u

# MySQL 메트릭 목록
echo "=== MySQL Metrics ==="
oci monitoring metric list \
  --profile $PROFILE \
  --compartment-id "$COMPARTMENT" \
  --namespace oci_mysql_database \
  --output json | jq -r '.data[].name' | sort -u

# ============================================================
# 4. 단일 메트릭 조회 - PostgreSQL
# ============================================================

# PostgreSQL PRIMARY CpuUtilization (최근 1시간)
echo "=== PostgreSQL PRIMARY CpuUtilization ==="
oci monitoring metric-data summarize-metrics-data \
  --profile $PROFILE \
  --compartment-id "$COMPARTMENT" \
  --namespace oci_postgresql \
  --query-text 'CpuUtilization[1m]{dbInstanceRole = "PRIMARY"}.mean()' \
  --start-time "$(date -u -d '1 hour ago' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v-1H +%Y-%m-%dT%H:%M:%SZ)" \
  --end-time "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  --output json

# PostgreSQL READ_REPLICA MemoryUtilization
echo "=== PostgreSQL READ_REPLICA MemoryUtilization ==="
oci monitoring metric-data summarize-metrics-data \
  --profile $PROFILE \
  --compartment-id "$COMPARTMENT" \
  --namespace oci_postgresql \
  --query-text 'MemoryUtilization[1m]{dbInstanceRole = "READ_REPLICA"}.mean()' \
  --start-time "$(date -u -d '1 hour ago' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v-1H +%Y-%m-%dT%H:%M:%SZ)" \
  --end-time "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  --output json

# ============================================================
# 5. 단일 메트릭 조회 - MySQL
# ============================================================

# MySQL CPUUtilization
echo "=== MySQL CPUUtilization ==="
oci monitoring metric-data summarize-metrics-data \
  --profile $PROFILE \
  --compartment-id "$COMPARTMENT" \
  --namespace oci_mysql_database \
  --query-text 'CPUUtilization[1m].mean()' \
  --start-time "$(date -u -d '1 hour ago' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v-1H +%Y-%m-%dT%H:%M:%SZ)" \
  --end-time "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  --output json

# MySQL Replica ChannelLag
echo "=== MySQL Replica ChannelLag ==="
oci monitoring metric-data summarize-metrics-data \
  --profile $PROFILE \
  --compartment-id "$COMPARTMENT" \
  --namespace oci_mysql_database \
  --query-text 'ChannelLag[1m]{resourceName = "mysqlreadreplica20260318141319"}.mean()' \
  --start-time "$(date -u -d '1 hour ago' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v-1H +%Y-%m-%dT%H:%M:%SZ)" \
  --end-time "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  --output json

# ============================================================
# 6. JSON → CSV 변환 파이프라인
# ============================================================

# 메트릭 JSON을 CSV로 변환 (timestamp, value)
echo "=== JSON to CSV Example ==="
oci monitoring metric-data summarize-metrics-data \
  --profile $PROFILE \
  --compartment-id "$COMPARTMENT" \
  --namespace oci_postgresql \
  --query-text 'CpuUtilization[1m]{dbInstanceRole = "PRIMARY"}.mean()' \
  --start-time "$(date -u -d '1 hour ago' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v-1H +%Y-%m-%dT%H:%M:%SZ)" \
  --end-time "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  --output json \
| jq -r '"timestamp,value", (.data[0]."aggregated-datapoints"[]? | [.timestamp, .value] | @csv)'

# CSV 파일로 저장
# ... | jq -r '...' > cpu_utilization.csv

# ============================================================
# 7. 유용한 dimension 확인
# ============================================================

# PostgreSQL dimension 확인 (dbInstanceRole 등)
echo "=== PostgreSQL Dimensions ==="
oci monitoring metric list \
  --profile $PROFILE \
  --compartment-id "$COMPARTMENT" \
  --namespace oci_postgresql \
  --name CpuUtilization \
  --output json | jq '.data[].dimensions'

# MySQL dimension 확인 (resourceName 등)
echo "=== MySQL Dimensions ==="
oci monitoring metric list \
  --profile $PROFILE \
  --compartment-id "$COMPARTMENT" \
  --namespace oci_mysql_database \
  --name CPUUtilization \
  --output json | jq '.data[].dimensions'
