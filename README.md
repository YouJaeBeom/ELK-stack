# ELK Stack 데이터 분석 플랫폼

Docker Compose 로 구성한 **Elasticsearch · Logstash · Kibana** 기반 로그·이벤트
수집/검색/분석 환경입니다. `docker compose up` 한 번으로 3-티어 스택이 기동되고,
`data/` 에 넣은 JSON 로그가 Logstash 파이프라인을 거쳐 Elasticsearch 에 적재된 뒤
Kibana 에서 바로 탐색·시각화됩니다.

---

## 아키텍처

```
                +----------------------+
                |      Analyst         |
                |  (Kibana / REST)     |
                +----------+-----------+
                           |
                           v
 +------------+      +-----+------+      +----------------+
 |  Raw Logs  | ---> |  Logstash  | ---> | Elasticsearch  |
 |  (JSON)    |      |  pipeline  |      |  (index/search)|
 +------------+      +------------+      +-------+--------+
                                                 |
                                                 v
                                          +------+-------+
                                          |    Kibana    |
                                          | Dashboard/UI |
                                          +--------------+
```

- **Elasticsearch** — 로그 인덱싱·검색·집계 엔진 (`:9200`)
- **Logstash** — 수집 파이프라인, 필터링·정규화 (`:5044`, `:9600`)
- **Kibana** — 시각화·탐색·DSL 실행 UI (`:5601`)

---

## 디렉터리 구조

```
ELK stack/
├── docker-compose.yml            # ELK 3-티어 오케스트레이션
├── .env                          # 버전/포트/JVM 옵션 외부화
├── elasticsearch/
│   └── config/elasticsearch.yml  # ES 노드 설정
├── logstash/
│   ├── config/logstash.yml       # Logstash 런타임 설정
│   └── pipeline/logstash.conf    # 입력/필터/출력 파이프라인
├── kibana/
│   └── config/kibana.yml         # Kibana 서버 설정
├── data/
│   └── sample_logs.json          # 예제 API 액세스 로그 (NDJSON)
├── scripts/
│   ├── ingest_bulk.sh            # _bulk API 로 직접 적재
│   └── search_examples.sh        # 검색/집계 쿼리 예제 모음
└── README.md
```

---

## 사전 요구사항

| 항목 | 버전 |
|---|---|
| Docker Engine | 24.x 이상 |
| Docker Compose | v2.20 이상 |
| 메모리 | 최소 4GB (ES 1GB + Logstash 512MB + Kibana ~500MB) |
| 디스크 | 최소 5GB |

Linux 호스트의 경우 ES 기동 전 다음 커널 파라미터가 필요합니다:

```bash
sudo sysctl -w vm.max_map_count=262144
# 영구 적용
echo "vm.max_map_count=262144" | sudo tee -a /etc/sysctl.conf
```

---

## 빠른 시작

### 1. 스택 기동

```bash
docker compose up -d
```

### 2. 헬스 체크

```bash
# Elasticsearch
curl -s http://localhost:9200/_cluster/health?pretty

# Kibana
open http://localhost:5601        # macOS
xdg-open http://localhost:5601    # Linux
```

`status` 가 `green` 또는 `yellow` 로 나오면 정상입니다.

### 3. 샘플 로그 적재

Logstash 는 기동 시 `./data/sample_logs.json` 을 한 번 읽어
`analytics-logs-YYYY.MM.dd` 인덱스로 적재합니다. 즉시 확인하려면:

```bash
docker compose logs -f logstash
```

또는 Logstash 없이 `_bulk` API 로 바로 넣고 싶다면:

```bash
bash scripts/ingest_bulk.sh
```

### 4. 검색 예제 실행

```bash
bash scripts/search_examples.sh         # 전체 예제
bash scripts/search_examples.sh errors  # 5xx 에러만
bash scripts/search_examples.sh slow    # 응답 시간 TOP 5
bash scripts/search_examples.sh agg     # 서비스별 집계
```

### 5. Kibana Discover / 대시보드

1. `http://localhost:5601` 접속
2. **Stack Management → Data Views → Create data view**
3. Index pattern: `analytics-logs-*`, Timestamp field: `@timestamp`
4. **Discover** 에서 원본 탐색, **Dashboard** 에서 시각화 구성

---

## 데이터 파이프라인 설명

`logstash/pipeline/logstash.conf` 의 주요 단계:

| 단계 | 역할 |
|---|---|
| `input.file` | NDJSON 파일을 스트리밍 입력, `codec => json` 으로 자동 파싱 |
| `input.beats` | Filebeat 등 외부 shipper 연결 가능 (`:5044`) |
| `filter.date` | `timestamp` 문자열을 `@timestamp` 로 정규화 |
| `filter.mutate` | `status_code`, `response_time_ms`, `bytes` 를 정수 타입 캐스팅 |
| 조건부 `severity` | 4xx → warning, 5xx → error 로 분류 |
| `filter.geoip` | `client_ip` 로 지리 정보 enrich |
| `output.elasticsearch` | `analytics-logs-YYYY.MM.dd` 일별 인덱스로 적재 |

---

## 데이터 분석 시나리오

샘플 로그(`data/sample_logs.json`)로 수행 가능한 분석:

1. **SLO 모니터링** — 서비스별 평균 응답시간 / p99 / 에러율
2. **이상 탐지** — `status_code >= 500` 이벤트의 시간대 분포
3. **트래픽 패턴** — `client_ip` 기반 지역 분포, 엔드포인트별 호출 빈도
4. **보안 분석** — `/v1/login` 401 누적 카운트 (브루트포스 탐지)
5. **캐퍼시티 플래닝** — 평균 `bytes` 전송량 및 피크 구간

샘플 집계 쿼리:

```bash
curl -s -H "Content-Type: application/json" \
  http://localhost:9200/analytics-logs-*/_search?pretty -d '{
  "size": 0,
  "aggs": {
    "by_service": {
      "terms": { "field": "service.keyword" },
      "aggs": { "avg_rt": { "avg": { "field": "response_time_ms" } } }
    }
  }
}'
```

---

## 새로운 데이터 넣기

본격적으로 내 데이터를 적재·분석할 때 참고할 가이드입니다.
어디에 파일을 두고, 어떤 파이프라인/스크립트를 작성하면 되는지 정리했습니다.

### 1. 데이터는 어디에 두는가 — `data/` 디렉터리 규약

모든 원본 데이터는 **호스트의 `./data/` 디렉터리**에 둡니다. 이 경로는
`docker-compose.yml` 에서 Logstash 컨테이너의 `/usr/share/logstash/ingest_data/`
로 마운트되어 있어, 파일을 떨궈두기만 하면 Logstash 가 자동으로 읽습니다.

권장 하위 구조(프로젝트/도메인 단위로 분리):

```
data/
├── sample_logs.json                   # 플랫폼 기본 예제
├── project_a/                         # 프로젝트 A 의 원본 NDJSON
│   ├── 2026-04-01.ndjson
│   └── 2026-04-02.ndjson
├── project_b_events/                  # 프로젝트 B 의 이벤트 스트림
│   └── events-*.json
└── model_training_metrics/            # 모델 학습 메트릭 로그
    └── run-*.jsonl
```

**규칙**
- 한 줄에 한 JSON 오브젝트(**NDJSON / JSONL**) 로 저장할 것. 배열 JSON 은 피함.
- 파일은 **append-only** 로 쓸 것. 중간 수정은 Logstash 의 `sincedb` 추적을 깨뜨림.
- 대용량 원본 CSV/Parquet 는 먼저 `scripts/` 의 변환 스크립트로 NDJSON 으로 정규화.
- 민감 정보(개인정보/키)는 **절대 커밋 금지**. `.gitignore` 에 `data/` 하위
  실데이터 경로를 추가하세요.

### 2. 인덱스 네임스페이스 규약

프로젝트별로 **인덱스 접두사**를 분리해서 서로 침범하지 않게 합니다.
`logstash/pipeline/` 아래에 프로젝트별 파이프라인 파일을 만들고,
`output.elasticsearch` 의 `index` 를 다음 규칙으로 지정하세요.

```
<project>-<stream>-YYYY.MM.dd
```

예)

| 프로젝트 | 인덱스 이름 | Kibana Data View |
|---|---|---|
| 플랫폼 샘플 | `analytics-logs-2026.04.14` | `analytics-logs-*` |
| 프로젝트 A | `project-a-logs-2026.04.14` | `project-a-logs-*` |
| 프로젝트 B | `project-b-events-2026.04.14` | `project-b-events-*` |
| 모델 학습 메트릭 | `ml-metrics-2026.04.14` | `ml-metrics-*` |

### 3. 새 데이터 소스 연결 — 3가지 방법

#### (A) 파일 드롭 방식 — 가장 빠른 경로

1. `data/project_a/` 에 NDJSON 파일을 둔다.
2. `logstash/pipeline/project_a.conf` 를 새로 만든다:

   ```ruby
   input {
     file {
       path => "/usr/share/logstash/ingest_data/project_a/*.ndjson"
       start_position => "beginning"
       sincedb_path => "/usr/share/logstash/data/sincedb_project_a"
       codec => "json"
       tags => ["project_a"]
     }
   }

   filter {
     # 도메인 필터 (예: 날짜 정규화, 필드 타입 캐스팅)
     date {
       match => ["event_time", "ISO8601"]
       target => "@timestamp"
     }
     mutate {
       convert => { "duration_ms" => "integer" }
     }
   }

   output {
     if "project_a" in [tags] {
       elasticsearch {
         hosts => ["http://elasticsearch:9200"]
         index => "project-a-logs-%{+YYYY.MM.dd}"
       }
     }
   }
   ```

3. 재기동:

   ```bash
   docker compose restart logstash
   ```

#### (B) 배치 적재 방식 — `scripts/` 에 추가

대량 원본을 한 번에 밀어 넣을 때는 **Elasticsearch `_bulk` API** 를 직접 호출하는
스크립트를 `scripts/` 아래에 만듭니다. `scripts/ingest_bulk.sh` 를 템플릿으로
복제해서 프로젝트별로 작성하세요.

예) `scripts/ingest_project_a.sh` 뼈대:

```bash
#!/usr/bin/env bash
set -euo pipefail

ES="${ES:-http://localhost:9200}"
INDEX="project-a-logs-$(date +%Y.%m.%d)"
SRC="data/project_a/2026-04-02.ndjson"

# NDJSON → _bulk 형식 (각 라인 앞에 index 메타 삽입)
awk -v idx="$INDEX" '
  { printf("{\"index\":{\"_index\":\"%s\"}}\n%s\n", idx, $0) }
' "$SRC" | \
curl -s -H "Content-Type: application/x-ndjson" \
  -XPOST "$ES/_bulk" --data-binary @- | \
  jq '.errors, .items | length'
```

- 멱등성을 보장하려면 문서 ID(`_id`)를 원본 필드에서 계산해 `index` 메타에 포함.
- 수백만 건 이상은 10k~50k 단위로 청크 분할해서 호출.

#### (C) 스트리밍 방식 — Beats / TCP / HTTP

운영 단계에서 실시간 수집이 필요하면 다음을 사용하세요. 플랫폼은 이미 포트를
열어 둔 상태입니다.

| 소스 | 포트 | 설명 |
|---|---|---|
| **Filebeat / Metricbeat** | `5044` | 호스트 로그/메트릭 shipper |
| **TCP JSON** | `5000` (옵션) | 앱에서 JSON 라인을 직접 전송 |
| **HTTP ingest** | ES `9200` `_bulk` | 앱/스크립트에서 직접 적재 |

Filebeat 예시(`filebeat.yml`):

```yaml
output.logstash:
  hosts: ["localhost:5044"]
filebeat.inputs:
  - type: filestream
    paths:
      - /var/log/myapp/*.log
    fields:
      project: project_a
    fields_under_root: true
```

### 4. Kibana 에서 바로 분석 시작

1. **Stack Management → Data Views → Create data view**
2. Name: `project-a-logs`, Index pattern: `project-a-logs-*`, Timestamp: `@timestamp`
3. **Discover** 에서 탐색 → **Lens / Dashboard** 로 시각화 저장
4. 대시보드는 `Saved Objects → Export` 로 내보내 저장소에 커밋하면 팀이 공유 가능.

### 5. 재현성·버전관리 팁

- 파이프라인 설정(`logstash/pipeline/*.conf`), Data View JSON, Kibana
  saved objects 는 **코드로 관리**해서 저장소에 함께 커밋.
- `.env` 에 프로젝트별 메모리(`LS_JAVA_OPTS`, `ES_JAVA_OPTS`) 를 조정해
  데이터 규모에 맞게 리소스를 스케일.
- 실데이터는 커밋 금지, **스키마 문서**(`docs/schemas/project_a.md`)만 커밋 권장.

### 6. 체크리스트 — 새 프로젝트 온보딩

- [ ] `data/<project>/` 디렉터리 생성 및 NDJSON 포맷 확정
- [ ] 인덱스 접두사(`<project>-<stream>-`) 결정
- [ ] `logstash/pipeline/<project>.conf` 작성 (input/filter/output)
- [ ] (옵션) `scripts/ingest_<project>.sh` 배치 로더 작성
- [ ] `docker compose restart logstash` 후 `_cat/indices?v` 로 인덱싱 확인
- [ ] Kibana Data View 생성 및 Discover 에서 필드 검증
- [ ] 대시보드 구성 및 Saved Objects 내보내기 → 저장소에 커밋
- [ ] 스키마/분석 목적 문서를 `docs/` 에 남기기

---

## Kubernetes 로 확장

본 Compose 설계는 다음과 같이 K8s 로 이식할 수 있습니다:

| Compose | Kubernetes 대응 |
|---|---|
| `elasticsearch` service + volume | `StatefulSet` + `PersistentVolumeClaim` (Headless Service) |
| `logstash` service | `Deployment` + `ConfigMap` (pipeline.conf) |
| `kibana` service | `Deployment` + `Service (ClusterIP)` + `Ingress` |
| `.env` | `ConfigMap` + `Secret` |
| `healthcheck` | `livenessProbe` / `readinessProbe` |
| `networks: elk` | 기본 Pod 네트워크 또는 NetworkPolicy |

운영 환경에서는 **Elastic Cloud on Kubernetes (ECK) Operator** 사용을 권장합니다.

---

## 운영 명령어

```bash
# 상태 확인
docker compose ps

# 로그 실시간 조회
docker compose logs -f elasticsearch
docker compose logs -f logstash
docker compose logs -f kibana

# 재시작
docker compose restart logstash

# 전체 중지
docker compose down

# 볼륨까지 전체 삭제 (데이터 초기화)
docker compose down -v
```

---

## 트러블슈팅

| 증상 | 원인 / 해결 |
|---|---|
| ES 컨테이너가 바로 종료됨 | `vm.max_map_count` 미설정 → `sysctl -w vm.max_map_count=262144` |
| Logstash 가 문서를 적재하지 않음 | `sincedb` 캐시 문제 → Compose 에서 `sincedb_path => "/dev/null"` 로 설정됨. 재적재 시 `docker compose restart logstash` |
| Kibana 에서 인덱스 패턴이 없음 | 로그가 아직 적재되지 않음. `docker compose logs logstash` 로 파이프라인 상태 확인 |
| 포트 충돌 (9200/5601) | `.env` 에서 포트 변경 후 `docker compose up -d --force-recreate` |

---

## 보안 관련 주의

데모 환경이므로 `xpack.security.enabled=false` 로 설정되어 있습니다.
프로덕션 배포 시 반드시 다음을 활성화하세요:

- TLS (HTTP/Transport)
- 사용자 인증 및 RBAC
- 네트워크 수준 접근 제어 (Security Group / NetworkPolicy)
- Kibana 리버스 프록시 + SSO
- `action.destructive_requires_name=true` (이미 설정됨)

---

## 기술 스택

- **Elasticsearch** 8.13.4
- **Logstash** 8.13.4
- **Kibana** 8.13.4
- **Docker Compose** v2
- **Linux** 컨테이너 런타임
