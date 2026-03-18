============================================================
 OCI DB Metric CLI
============================================================
OCI Monitoring API를 사용하여 PostgreSQL/MySQL 메트릭을
시계열 JSON + CSV로 수집하는 Shell 도구

============================================================
 파일 구성
============================================================
config.env          설정 파일 (프로파일, 네임스페이스, 시간범위 등)
fetch_metrics.sh    메트릭 수집 스크립트 (본체)
sample_commands.sh  OCI CLI 명령 샘플 모음 (테스트/디버깅용)
output/             수집 결과 저장 디렉토리

============================================================
 사전 요구사항
============================================================
- OCI CLI (oci) 설치 및 API Key 인증 설정
- jq (JSON 파서)
- config.env에 Compartment ID, Namespace, 시간범위 설정

============================================================
 사용법
============================================================
1. config.env 편집
   - NAMESPACE: oci_postgresql 또는 oci_mysql_database
   - START_TIME / END_TIME: 수집 구간 (UTC, ISO 8601)
   - INTERVAL: 1m, 5m, 1h

2. 실행
   ./fetch_metrics.sh                     # config.env 사용
   ./fetch_metrics.sh /path/to/config.env # 별도 설정 파일

3. 결과 확인
   output/metrics_{namespace}_{timestamp}/
     ├── PRIMARY_CpuUtilization.json    (원본 JSON)
     ├── PRIMARY_CpuUtilization.csv     (timestamp, value)
     ├── READ_REPLICA_CpuUtilization.json
     ├── READ_REPLICA_CpuUtilization.csv
     └── _metadata.json                 (수집 메타 정보)

============================================================
 OCI 메트릭 보관주기 (Interval별)
============================================================
  Interval    보관주기    비고
  --------    --------    --------------------------
  1m          7일         고해상도, 단기 분석용
  5m          30일        중기 모니터링
  1h          90일        장기 트렌드 분석

  * 보관주기 초과 시 데이터 소멸 → 벤치마크/로드테스트 후 즉시 수집 권장

============================================================
 지원 메트릭
============================================================
PostgreSQL (oci_postgresql)
  - PRIMARY / READ_REPLICA 역할별 수집
  - CPU, Memory, Connections, BufferCacheHitRatio, Deadlocks
  - ReadIops, WriteIops, ReadLatency, WriteLatency
  - ReadThroughput, WriteThroughput, Storage 등 16종

MySQL (oci_mysql_database)
  - Source DB + Read Replica 자동 감지
  - CPU, Memory, OCPU, Connections, Statements
  - Volume I/O, Network, Storage, Backup 등 20종
  - Replica: ChannelLag, ChannelFailure 추가
