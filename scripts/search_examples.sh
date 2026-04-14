#!/usr/bin/env bash
#
# ELK 검색 예제 모음
# Elasticsearch REST API 를 사용하여 수집된 로그를 분석합니다.
#
# 사용법:
#   ./scripts/search_examples.sh           # 전체 예제 순차 실행
#   ./scripts/search_examples.sh health    # 특정 예제만 실행
#
set -euo pipefail

ES_HOST="${ES_HOST:-http://localhost:9200}"
INDEX="analytics-logs-*"

banner() {
  echo ""
  echo "=============================================================="
  echo " $1"
  echo "=============================================================="
}

check_health() {
  banner "1. 클러스터 헬스 체크"
  curl -s "${ES_HOST}/_cluster/health?pretty"
}

list_indices() {
  banner "2. 인덱스 목록"
  curl -s "${ES_HOST}/_cat/indices/analytics-logs-*?v"
}

count_docs() {
  banner "3. 전체 문서 수"
  curl -s "${ES_HOST}/${INDEX}/_count?pretty"
}

errors_only() {
  banner "4. HTTP 5xx 에러 로그 검색"
  curl -s -H "Content-Type: application/json" \
    "${ES_HOST}/${INDEX}/_search?pretty" -d '{
      "size": 10,
      "query": {
        "range": { "status_code": { "gte": 500 } }
      },
      "_source": ["service","endpoint","status_code","response_time_ms","client_ip"]
    }'
}

slow_requests() {
  banner "5. 응답 시간 상위 5개 (느린 요청)"
  curl -s -H "Content-Type: application/json" \
    "${ES_HOST}/${INDEX}/_search?pretty" -d '{
      "size": 5,
      "sort": [{ "response_time_ms": "desc" }],
      "_source": ["service","endpoint","response_time_ms","status_code"]
    }'
}

aggregate_by_service() {
  banner "6. 서비스별 요청수 + 평균 응답시간 집계"
  curl -s -H "Content-Type: application/json" \
    "${ES_HOST}/${INDEX}/_search?pretty" -d '{
      "size": 0,
      "aggs": {
        "by_service": {
          "terms": { "field": "service.keyword", "size": 10 },
          "aggs": {
            "avg_rt": { "avg": { "field": "response_time_ms" } },
            "error_rate": {
              "filter": { "range": { "status_code": { "gte": 400 } } }
            }
          }
        }
      }
    }'
}

case "${1:-all}" in
  health)  check_health ;;
  indices) list_indices ;;
  count)   count_docs ;;
  errors)  errors_only ;;
  slow)    slow_requests ;;
  agg)     aggregate_by_service ;;
  all)
    check_health
    list_indices
    count_docs
    errors_only
    slow_requests
    aggregate_by_service
    ;;
  *)
    echo "unknown command: $1"
    echo "usage: $0 [health|indices|count|errors|slow|agg|all]"
    exit 1
    ;;
esac
