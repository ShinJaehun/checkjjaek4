# OCI 운영 배포: E05 / E12

## 구성과 준비물

Cloudflare (HTTPS) → Nginx (HTTPS) → `127.0.0.1:3000` → `checkjjaek_web:80` → PostgreSQL 16 `checkjjaek_db` 순서다. OCI Ubuntu 24.04 E2.1.Micro의 기존 Docker, Docker Compose, Nginx를 사용한다. Compose 프로젝트 이름은 `checkjjaek`이며 운영 파일은 `~/apps/checkjjaek/.env`, `~/apps/checkjjaek/compose.prod.yml`에 둔다. PostgreSQL의 5432 포트는 호스트에 게시하지 않는다.

저장소의 `compose.prod.yml`과 `.env.example`을 운영 디렉터리로 복사하고, `.env.example`을 `.env`로 복사해 값을 채운다. `.env`는 `chmod 600 .env`로 보호한다. 비밀값, Cloudflare Origin 인증서의 개인키, DB 덤프는 Git에 넣지 않는다.

서버에 저장소 checkout이 있다면 그 디렉터리에서 최초 한 번 다음을 실행한다. 다른 컴퓨터에서 배포 파일을 준비한다면 같은 두 파일만 서버의 운영 디렉터리로 복사한다.

```bash
mkdir -p ~/apps/checkjjaek ~/backups/checkjjaek
cp compose.prod.yml ~/apps/checkjjaek/compose.prod.yml
cp -n .env.example ~/apps/checkjjaek/.env
chmod 600 ~/apps/checkjjaek/.env
```

`.env` 항목:

| 변수 | 필요 여부와 의미 |
| --- | --- |
| `APP_IMAGE` | 필수. 성공한 main CI에서 게시된 `ghcr.io/shinjaehun/checkjjaek4:sha-<40자리 커밋 SHA>` |
| `APP_PORT` | 선택. Nginx가 접속하는 호스트 loopback 포트, 기본 3000 |
| `CHECKJJAEK4_DATABASE_PASSWORD` | 필수. PostgreSQL `checkjjaek4` 역할과 Rails의 네 DB 공통 암호 |
| `CHECKJJAEK4_DATABASE_HOST` | 선택. Compose 내부 DB 서비스 이름, 기본 `db` |
| `SECRET_KEY_BASE` 또는 `RAILS_MASTER_KEY` | 둘 중 하나 필수. 기존 암호화 credentials를 쓴다면 master key 제공 |
| `KAKAO_REST_API_KEY` | 선택. 지정하지 않으면 Rails credentials의 `kakao.rest_api_key` 사용 |
| `RESEND_API_KEY` | 필수. Resend SMTP 인증 키. 웹 컨테이너에만 전달하며 Git에 저장하지 않음 |
| `RAILS_LOG_LEVEL`, `RAILS_MAX_THREADS`, `WEB_CONCURRENCY` | 선택. 기본 `info`, `5`, `1`; OCI E2 Micro에서 확인한 스레드 설정 |
| `OCI_STORAGE_ACCESS_KEY_ID`, `OCI_STORAGE_SECRET_ACCESS_KEY`, `OCI_STORAGE_REGION`, `OCI_STORAGE_ENDPOINT` | 필수. 이미지 버킷이 공유하는 OCI S3 호환 인증 및 연결 설정 |
| `OCI_AVATAR_BUCKET` | 필수. 사용자 아바타용 비공개 `checkjjaek-avatars` 버킷 (`oci_avatars`) |
| `OCI_GROUP_IMAGE_BUCKET` | 필수. 동아리 대표·배너 이미지용 비공개 `checkjjaek-group-images` 버킷 (`oci_group_images`) |
| `OCI_PHOTO_BUCKET` | 필수. 짹 사진과 독서 노트 이미지용 비공개 `checkjjaek-photos` 버킷 (`oci_photos`). [독서 노트 이미지 운영](book_note_images.md) |
| `JJAEK_PHOTO_UPLOADS_ENABLED`, `JJAEK_PHOTO_DAILY_LIMIT`, `JJAEK_PHOTO_RETAINED_LIMIT`, `JJAEK_PHOTO_STORAGE_LIMIT_BYTES` | A17 운영 제한. 기본 true / 4 / 50 / 1073741824. [사진 운영](jjaek_photos.md) 참고 |

`RAILS_ENV=production`, 웹 컨테이너의 Thruster 포트 80, `SOLID_QUEUE_IN_PUMA=1`은 Compose에서 고정한다. Puma는 기존 설정대로 컨테이너 안의 3000 포트를 사용한다. 운영 주소/도메인, GHCR 읽기 권한, Cloudflare와 Nginx 인증서도 서버에서 준비한다. GHCR 패키지가 private이면 서버에서 해당 패키지 `read:packages` 권한으로 `docker login ghcr.io`를 먼저 수행한다.

운영 메일은 Resend SMTP(`smtp.resend.com:465`, TLS)를 사용한다. 배포 전에 Resend에서 발급한 키를 서버의 `~/apps/checkjjaek/.env`에 `RESEND_API_KEY=...`로 등록하고 파일 권한 `600`을 유지한다. `account@jjaek.kr` 발신 도메인의 Resend 검증을 확인한다. 새 이미지와 `compose.prod.yml`을 배포한 뒤 아래 기존 Compose 절차로 웹 컨테이너를 재생성한다. 키 값은 명령 인자나 로그에 출력하지 않는다. 관리자 초대 메일과 비밀번호 재설정 메일의 발신자는 `책짹 <account@jjaek.kr>`, 회신 주소는 `support@jjaek.kr`이며 링크는 `https://jjaek.kr`을 사용한다.

## 최초 배포와 DB 준비

다음은 운영 디렉터리에서 실행한다. `APP_IMAGE`는 CI가 통과한 main 커밋의 GHCR 태그로 채운다. 저장소의 `.env.example`에는 비밀값이 없으므로 그대로 실행하지 않는다.

```bash
cd ~/apps/checkjjaek
chmod 600 .env
docker compose -p checkjjaek --env-file .env -f compose.prod.yml config --quiet
docker compose -p checkjjaek --env-file .env -f compose.prod.yml pull web
docker compose -p checkjjaek --env-file .env -f compose.prod.yml up -d db
docker compose -p checkjjaek --env-file .env -f compose.prod.yml run --rm web bin/rails db:prepare
docker compose -p checkjjaek --env-file .env -f compose.prod.yml up -d web
docker compose -p checkjjaek --env-file .env -f compose.prod.yml ps
curl -fsS http://127.0.0.1:3000/up
```

PostgreSQL 초기화는 `POSTGRES_DB=checkjjaek4_production`과 역할 `checkjjaek4`를 **빈 볼륨에서만** 만든다. `db:prepare`가 같은 컨테이너에 `checkjjaek4_production`, `_cache`, `_queue`, `_cable` 네 논리 DB와 각각의 schema를 준비한다. Production seed는 기본 스티커 정의 6개만 생성한다. PostgreSQL 공식 이미지의 `POSTGRES_USER`는 DB 생성 권한을 가진 역할이므로 보조 DB도 생성할 수 있다. 이미 생성된 볼륨에서는 PostgreSQL 초기화가 재실행되지 않으며, `db:prepare`를 다시 실행하면 기존 데이터는 유지하고 필요한 migration만 적용한다. 웹 컨테이너의 기존 entrypoint도 서버 시작 시 `db:prepare`를 실행한다.

다음으로 DB 네 개의 존재와 schema를 확인한다. 각 DB의 `schema_migrations` 조회가 성공해야 한다. 보조 DB의 migration 수는 0일 수 있다.

```bash
cd ~/apps/checkjjaek
docker compose -p checkjjaek --env-file .env -f compose.prod.yml exec db psql -U checkjjaek4 -d checkjjaek4_production -Atc "SELECT datname FROM pg_database WHERE datname LIKE 'checkjjaek4_production%' ORDER BY datname"
for db in checkjjaek4_production checkjjaek4_production_cache checkjjaek4_production_queue checkjjaek4_production_cable; do
  docker compose -p checkjjaek --env-file .env -f compose.prod.yml exec -T db psql -U checkjjaek4 -d "$db" -Atc 'SELECT COUNT(*) FROM schema_migrations'
done
```

## GHCR 게시와 일반 업데이트

기존 `CI`는 pull request와 main push에서 그대로 실행한다. `Publish GHCR image`는 **main push의 CI 전체가 성공한 경우에만** CI에서 검사한 정확한 커밋을 `sha-<commit SHA>` 태그로 게시한다. `latest`를 운영에 사용하지 않는다. GitHub Actions의 패키지 쓰기 권한이 필요하다.

### 서비스 중지 전 확인

1. GitHub Actions에서 배포할 main push의 **40자리 commit SHA**와 `CI` 전체 성공을 확인한다. 그 실행에 연결된 `Publish GHCR image`의 게시 성공과 GHCR 패키지의 `sha-<commit SHA>` 태그를 확인한다. 게시 단계의 이미지 digest를 패키지에 표시된 digest와 대조해 SHA·태그·digest를 기록한다.
2. 대상 릴리스에서 Compose나 환경변수 구성이 바뀌면 새 `compose.prod.yml`과 대상 환경 설정을 운영 파일과 별도로 준비한다. 아래 `OPS_TARGET_COMPOSE_FILE`과 `OPS_TARGET_ENV_FILE`에 준비한 파일을 지정해 설정 검증, 사전 pull과 `db:migrate:status`에 사용한다. FIN-03을 처음 반영할 때도 대상 Compose의 `web`이 `KAKAO_REST_API_KEY`를 전달하는지 확인한다. 키를 지정하지 않으면 기존 credentials의 `kakao.rest_api_key`를 사용한다. 기존 DB와 볼륨을 가리키는지 확인하고, 환경 파일은 권한 `600`으로 보호하며 값을 출력하지 않는다.
   대상 `web` 이미지를 미리 pull한다. 명령 앞의 `APP_IMAGE`는 해당 명령의 Compose 변수만 바꾸므로 운영 `.env`와 현재 웹 컨테이너에 영향이 없다. 운영 호스트의 GHCR 읽기 권한과 pull 성공을 확인하고, pull된 이미지에서 게시 digest를 확인한다. 하나라도 일치하지 않거나 확인에 실패하면 서비스를 중지하기 전에 해결한다.

```bash
set -euo pipefail
cd ~/apps/checkjjaek
OPS_TARGET_SHA='<main CI의 40자리 commit SHA>'
OPS_TARGET_DIGEST='sha256:<GHCR에 게시된 이미지 digest의 64자리 해시>'
[[ "$OPS_TARGET_SHA" =~ ^[0-9a-f]{40}$ && "$OPS_TARGET_DIGEST" =~ ^sha256:[0-9a-f]{64}$ ]] || exit 1
OPS_IMAGE_REPO=ghcr.io/shinjaehun/checkjjaek4
OPS_TARGET_IMAGE="$OPS_IMAGE_REPO:sha-$OPS_TARGET_SHA"
# 설정 변경 시 아래 경로를 별도로 준비한 대상 파일로 바꾼다.
OPS_TARGET_ENV_FILE=.env
OPS_TARGET_COMPOSE_FILE=compose.prod.yml

APP_IMAGE="$OPS_TARGET_IMAGE" docker compose -p checkjjaek --env-file "$OPS_TARGET_ENV_FILE" -f "$OPS_TARGET_COMPOSE_FILE" config --quiet
APP_IMAGE="$OPS_TARGET_IMAGE" docker compose -p checkjjaek --env-file "$OPS_TARGET_ENV_FILE" -f "$OPS_TARGET_COMPOSE_FILE" pull web
docker image inspect --format '{{range .RepoDigests}}{{println .}}{{end}}' "$OPS_TARGET_IMAGE" \
  | grep -Fx -- "$OPS_IMAGE_REPO@$OPS_TARGET_DIGEST"
OPS_TARGET_IMAGE_ID=$(docker image inspect --format '{{.Id}}' "$OPS_TARGET_IMAGE")
```

3. 현재 `.env`의 `APP_IMAGE`와 실제 운영 컨테이너의 이미지 참조·로컬 ID·registry digest를 대조하고, 실제 실행 중인 이미지와 호환 Compose·환경 설정으로 복귀할 수 있는지 확인한다. `.env`와 실제 실행 이미지가 다르면 원인을 확인한 뒤 백업 기준을 실제 실행 이미지로 잡는다. 복귀 이미지의 확보 기준은 [백업과 복원](#백업과-복원)을 따른다.
4. 현재 운영 DB에 대해 대상 이미지의 `db:migrate:status`로 적용 version과 pending 목록을 확인한다. `server`를 실행하지 않으므로 웹 entrypoint의 `db:prepare`는 실행되지 않는다. 운영 릴리스가 아래 전환보다 앞서거나 해당 version이 pending이면 [migration별 배포 예외](#migration별-배포-예외)와 해당 전환 리허설을 먼저 확인한다. SHA 문자열의 순서로 적용 여부를 판단할 수 없다.

```bash
APP_IMAGE="$OPS_TARGET_IMAGE" docker compose -p checkjjaek --env-file "$OPS_TARGET_ENV_FILE" -f "$OPS_TARGET_COMPOSE_FILE" \
  run --rm --no-deps --pull never web bin/rails db:migrate:status
```

### 중지 후 업데이트

1. 기존 운영 Compose와 `.env`로 웹을 중지하고 모든 쓰기를 중단한 뒤, 배포 직전의 [네 DB 백업](#쓰기-중단과-네-db-백업)과 [OCI 이미지 객체 보존](#oci-이미지-객체-보존)을 같은 복원 지점으로 확인한다. 두 확인을 마칠 때까지 설정 교체·migration·웹 재개를 보류한다.
2. 백업 확인 후, 설정이 바뀐 경우에만 사전 검증한 Compose와 환경 파일을 운영 경로에 반영한다. 운영 `.env`의 `APP_IMAGE`를 확인한 SHA 태그로 맞추고, 사전 pull을 수행한 Bash 세션에서 아래 명령으로 설정과 로컬 이미지 ID를 확인한 뒤 `db:prepare`를 실행한다. 예외 전환이 포함되면 여기서 멈추고 재개 전 검증을 수행한다. 기존 PostgreSQL 볼륨을 사용한다.

```bash
export APP_IMAGE="$OPS_TARGET_IMAGE"
docker compose -p checkjjaek --env-file .env -f compose.prod.yml config --quiet
[[ "$(docker image inspect --format '{{.Id}}' "$APP_IMAGE")" == "$OPS_TARGET_IMAGE_ID" ]] || exit 1
docker compose -p checkjjaek --env-file .env -f compose.prod.yml run --rm --no-deps --pull never web bin/rails db:prepare
```

3. DB 준비와 전환 검증이 끝나면 동일 이미지로 웹을 시작한다. 시작 시 entrypoint도 `db:prepare`를 실행한다. 실행 중인 이미지 ID와 `/up`을 확인한다.

```bash
[[ "$(docker image inspect --format '{{.Id}}' "$APP_IMAGE")" == "$OPS_TARGET_IMAGE_ID" ]] || exit 1
docker compose -p checkjjaek --env-file .env -f compose.prod.yml up -d --no-deps --pull never web
docker compose -p checkjjaek --env-file .env -f compose.prod.yml ps
[[ "$(docker inspect --format '{{.Image}}' checkjjaek_web)" == "$OPS_TARGET_IMAGE_ID" ]] || exit 1
curl -fsS http://127.0.0.1:3000/up
```

재시작만 필요한 경우 `docker compose -p checkjjaek --env-file .env -f compose.prod.yml restart web`을 사용한다. 배포 실패 시 이전 이미지·Compose·환경 설정이 **현재 DB 스키마와 데이터, 이미지 저장소 및 현재 개인정보 처리 정책**과 호환됨을 확인한 경우에만 이미지 교체로 복귀할 수 있다. 기록한 이전 이미지 ID를 확인하고 `.env`와 현재 shell의 `APP_IMAGE`를 같은 값으로 맞춘 뒤 위 `up -d --no-deps --pull never web`으로 재생성하고 `/up`을 확인한다. 이미 적용한 migration과 데이터는 그대로 남는다. 호환성이 깨졌으면 웹을 중단한 채 전환별 기준에 따라 호환 릴리스로 수정 배포하거나 배포 직전 백업을 복원한다.

## OCI Object Storage 환경변수 전환과 동아리 이미지 분리

1. 공개 접근과 공개 PAR이 없는 동아리 이미지 전용 버킷을 준비한다. 기존 S3 호환 인증 주체에 새 버킷의 객체 목록 조회·읽기·쓰기·삭제 권한을 부여한다.
2. 대상 릴리스용 환경 파일에서 아래 네 항목의 **이름만** 바꾸고 `OCI_GROUP_IMAGE_BUCKET`에 새 버킷 이름을 추가한다. `OCI_AVATAR_BUCKET`과 `OCI_PHOTO_BUCKET`은 기존 설정값을 사용한다.

   | 기존 이름 | 새 이름 |
   | --- | --- |
   | `OCI_AVATAR_ACCESS_KEY_ID` | `OCI_STORAGE_ACCESS_KEY_ID` |
   | `OCI_AVATAR_SECRET_ACCESS_KEY` | `OCI_STORAGE_SECRET_ACCESS_KEY` |
   | `OCI_AVATAR_REGION` | `OCI_STORAGE_REGION` |
   | `OCI_AVATAR_ENDPOINT` | `OCI_STORAGE_ENDPOINT` |

3. 해당 릴리스의 Compose와 환경 파일을 일반 업데이트 절차에 따라 검증하고 반영한다. [일반 업데이트](#ghcr-게시와-일반-업데이트)
4. 테스트용 동아리에서 대표·배너 이미지를 업로드하고 허용된 화면을 열어 원본과 Variant가 새 버킷에 생성되는지 확인한다. 비공개 동아리의 비회원은 이미지 URL에 접근할 수 없어야 한다. 두 이미지를 제거한 뒤 정리 작업이 원본과 Variant를 회수하는지, 기존 동아리 이미지·아바타·짹 사진은 계속 표시되는지 확인한다.

동아리 이미지·짹 사진·독서 노트 이미지의 정기 회수와 무기한 재시도는 계속 실행된다.
Queue DB에서 Job 클래스와 직렬화된 대상 ID를 기준으로 대기·실행 중·재시도 예약 상태를 확인해 신규 중복 등록을 생략한다.
완료·최종 실패 기록은 다음 등록을 막지 않으며, 배포 전 이미 등록된 Job은 큐에서 처리된다.

전환 전 동아리 이미지는 Blob에 기록된 `oci_photos`에서 계속 읽고 변환하고 삭제한다. 기존 객체와 Blob 행은 일괄 이동하지 않으며, 사진 버킷 접근 권한을 유지한다. 이전 릴리스로 복귀하려면 당시 Compose와 환경변수 이름도 함께 복구해야 한다. 새 버킷을 참조하는 Blob이 생긴 뒤에는 이전 이미지가 해당 Blob을 처리할 수 없으므로 새 서비스를 읽을 수 있는 릴리스로 수정 배포한다.

## Migration별 배포 예외

아래 전환이 pending인 운영 릴리스에서는 실제 운영 백업을 사용하는 별도 환경에서 먼저 전환과 복구를 검증한다. 운영에서 전환할 때는 [일반 업데이트](#ghcr-게시와-일반-업데이트)의 사전 pull과 배포 직전 백업을 완료하고, `db:prepare` 뒤 검증할 때까지 웹과 모든 쓰기를 멈춘다. 여러 전환을 건너뛰는 경우 대상 이미지가 포함한 pending migration을 순서대로 적용하고 각각의 결과를 검증한다.

### 통합 짹 전환

통합 이전 이미지로 **이미지만 바꾸는 rollback을 하지 않는다**. 백필·구형 컬럼 제거는 되돌릴 수 없으며,
rename만 되돌려도 구버전 호환이 회복되지 않는다. 배포 직전의 네 DB와 호환 GHCR 이미지를 함께 복구한다.

1. [통합 짹 리허설](#통합-짹-리허설)을 먼저 완료한다. 기존 운영에는 `jjaek_recommendations`가 없어도 정상이다.
   기존 추천 연결 생성(`20261103000000`) → 통합 백필(`20261106000000`) →
   rename(`20261107000000`) → 구형 컬럼 제거(`20261108000000`) 순서로 적용한다.
   기존 migration을 편집하거나 이미 적용한 version을 임의로 기록하지 않는다.
2. 웹·Puma 내장 Solid Queue·별도 console/one-off/예약 작업 등 **모든 쓰기**를 중단한다.
   아래 절차로 배포 직전 네 DB와 기존 이미지 정보를 백업하고 웹을 재개하지 않는다.
3. 전환 전 Jjaek·첨부 책·댓글·좋아요·태그·알림·moderation과 다시짹의 ID·시각·관계·공개 범위,
   기존 book_id와 추천 연결 순서를 대조 자료로 확보한다. 혼합 충돌·5권 초과는 임의 정리하지 말고 중단한다.
4. 사전 pull한 새 SHA 이미지로 일반 업데이트의 `db:prepare`까지만 수행한다. 웹과 내장 작업은 계속 중단한다.
   백필과 DDL은 잠금을 사용하므로 무중단 전환이 아니다.
5. 재개 전에 관계·ID·시각과 첨부 순서를 대조한다. 최종 테이블은 `jjaek_book_attachments`이며
   `book_id`/`recommendation`/`book_attachments_migrated`는 Jjaek에서 제거된다.
   `legacy_source_kind`와 첨부의 `visible_on_tombstone`이 과거 의미를 보존하는지 확인한다.
   A의 비공개 전환과 삭제 안내, B/C의 원문 식별 정보 제거·독립 토론, 두 사람 전용 접근도 확인한다. 삭제 원문 작성자 이름은 아래 익명화 기준을 적용한다.
6. 검증 성공 후에만 웹을 재개한다. 실패하면 중단 상태를 유지하고 아래 빈 DB 복원 절차로
   배포 직전 네 DB와 기존 이미지를 함께 복구한다. migration down이나 구버전 이미지 단독 시작은 복구 절차가 아니다.

잠금 시간·WAL/디스크 여유·OCI E2 Micro 1GB의 메모리는 리허설에서 측정한다. 출력 제거는 잠금이나 지연 해결의 근거가 아니다.
쓰기 재개 후 백업을 복원하면 백업 이후 데이터는 유실된다. 실제 복원 검증 없이 무손실 복구를 보장하지 않는다.

### UserBook 독서 기록 전환

- `20261120000000`은 기존 배치의 사용자·책별 상태와 시각을 `user_books`로 옮기고, 스티커 테이블 이름을 `user_book_stickers`로 바꿔 독서 기록에 연결한다. `bookshelf_entries.status`와 기존 스티커의 배치 참조를 제거하고, 배치 삭제 시 `book_activities`가 보존되도록 FK를 `ON DELETE SET NULL`로 바꾼다. 독서 기록은 배치보다 오래 남을 수 있어 `down`은 `ActiveRecord::IrreversibleMigration`을 발생시킨다. 기존 컬럼과 스티커 테이블을 사용하는 이미지는 전환된 DB와 호환되지 않는다. [독서 기록 migration](../../db/migrate/20261120000000_move_reading_records_to_user_books.rb)
- 사전 리허설에서 사용자·책별 배치의 중복 여부와 스티커 연결을 확인한다. 전환 뒤 배치 ID·책장·순서가 그대로이고 독서 상태·시각·스티커가 대응하는 `UserBook`에 연결되었는지 대조한다. 리허설의 테스트용 책을 꺼냈다가 다시 담아 독서 기록·스티커와 이전 활동 보존, 새 배치의 활동 기록을 확인한다.
- 구버전으로 돌아가야 하면 전환 직전의 네 DB와 그 백업 시점에 호환되는 이미지를 함께 복원한다. 그 백업이 아래 익명화 이전이면 외부 공개 전에 익명화가 적용된 호환 릴리스까지 다시 전환한다.

### 삭제 원문 작성자 이름 제거

- `20261128000000`은 원문 연결이 끊기고 삭제 시각이 있는 다시짹의 `quoted_source_author_name`을 `NULL`로 만든다. 스키마를 변경하지 않으며, 지운 이름을 되살릴 수 없어 `down`은 `ActiveRecord::IrreversibleMigration`을 발생시킨다. 이전 앱은 이름을 다시 저장하거나 복원된 이름을 표시할 수 있으므로 스키마가 맞더라도 운영 복귀 대상으로 사용할 수 없다. [작성자 이름 제거 migration](../../db/migrate/20261128000000_clear_deleted_requote_source_author_names.rb)
- 사전 리허설에서는 전환 대상 건수만 확인하고 이름을 로그나 대조 자료에 남기지 않는다. 전환 후 `quoted_jjaek_id IS NULL AND quoted_source_deleted_at IS NOT NULL AND quoted_source_author_name IS NOT NULL`인 행이 0건인지 확인한다. 리허설에서 삭제 표시와 기존 A/B/C 공개 범위가 유지되고, 새로 원문을 삭제해도 이름이 저장되거나 표시되지 않는지 확인한다. [다시짹 명세](../specs/requotes_mvp.md#source-상태와-기존-rejjaek)
- 익명화 이전 백업 복원은 [복원 검증과 서비스 재개](#복원-검증과-서비스-재개)의 절차를 따른다. 현재 DB를 유지한 채 앱만 수정 배포하는 경우에도 익명화 동작을 보존한 호환 릴리스를 사용한다.

## 백업과 복원

### 쓰기 중단과 네 DB 백업

아래 Bash 블록은 운영자가 **운영 디렉터리와 대상 컨테이너를 확인한 뒤** 실행한다.
오류 시 즉시 중단하며 웹을 자동으로 재시작하지 않는다. 운영 환경에서 이 문서를 작성하며 실행한 명령은 없다.

웹을 중단하면 `SOLID_QUEUE_IN_PUMA=1`의 내장 작업도 중단된다. 별도 실행한 작업·console·migration·외부 DB 클라이언트도
모두 종료하고, 백업부터 배포 또는 복구 완료까지 쓰기를 막는다. 네 덤프는 순차 실행되므로 하나의 DB 간 공통 snapshot이 아니다.
모든 쓰기가 멈춘 기간에만 논리적으로 일관된 네 DB 백업이 된다. 예약 작업이 다시 연결하지 않도록 별도로 확인한다.

같은 복원 지점의 primary·cache·queue·cable 덤프를 한 세트로 보관한다. 이 세트에 실제 실행한 앱의 SHA 태그·이미지 ID·registry digest를 기록한다. 설정을 교체하기 전에 기존 운영 Compose와 `.env`도 같은 복원 지점에 대응하도록 접근이 제한된 위치에 보존한다. `.env`의 권한은 `600`으로 유지하고 비밀값을 로그나 Git에 남기지 않는다. 동일 이미지를 GHCR에서 확보할 수 있는지 확인한다. 로컬 이미지 아카이브도 보관하는 경우 SHA 태그가 실행한 이미지 ID를 가리키는지 확인한 후 `docker image save`로 저장하고, 아카이브의 checksum을 같은 백업 세트에 기록한다.

```bash
set -euo pipefail
umask 077
cd ~/apps/checkjjaek
compose() { docker compose -p checkjjaek --env-file .env -f compose.prod.yml "$@"; }
OPS_DBS=(checkjjaek4_production checkjjaek4_production_cache checkjjaek4_production_queue checkjjaek4_production_cable)
OPS_BACKUP_DIR="$HOME/backups/checkjjaek/$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$OPS_BACKUP_DIR"
docker inspect --format '{{.Config.Image}}' checkjjaek_web > "$OPS_BACKUP_DIR/APP_IMAGE"
docker inspect --format '{{.Image}}' checkjjaek_web > "$OPS_BACKUP_DIR/IMAGE_ID"
docker image inspect --format '{{range .RepoDigests}}{{println .}}{{end}}' "$(cat "$OPS_BACKUP_DIR/IMAGE_ID")" \
  > "$OPS_BACKUP_DIR/IMAGE_REPO_DIGESTS"
OPS_IMAGE=$(cat "$OPS_BACKUP_DIR/APP_IMAGE")
[[ "$OPS_IMAGE" =~ ^ghcr\.io/shinjaehun/checkjjaek4:sha-[0-9a-f]{40}$ ]] || exit 1
compose stop web
OPS_CONNECTIONS=$(compose exec -T db psql -X -U checkjjaek4 -d postgres -v ON_ERROR_STOP=1 -Atc \
  "SELECT count(*) FROM pg_stat_activity WHERE datname IN ('checkjjaek4_production','checkjjaek4_production_cache','checkjjaek4_production_queue','checkjjaek4_production_cable')")
[[ "$OPS_CONNECTIONS" == 0 ]] || { echo '남은 DB 연결이 있습니다. 쓰기 작업을 중단하세요.'; exit 1; }
date -u +%FT%TZ > "$OPS_BACKUP_DIR/STARTED_AT_UTC"
compose exec -T db psql -X -U checkjjaek4 -d postgres -v ON_ERROR_STOP=1 -AtF $'\t' -c \
  "SELECT datname, pg_get_userbyid(datdba), pg_encoding_to_char(encoding), datcollate, datctype, datlocprovider FROM pg_database WHERE datname IN ('checkjjaek4_production','checkjjaek4_production_cache','checkjjaek4_production_queue','checkjjaek4_production_cable') ORDER BY datname" \
  > "$OPS_BACKUP_DIR/databases.tsv"
for OPS_DB in "${OPS_DBS[@]}"; do
  compose exec -T db psql -X -U checkjjaek4 -d "$OPS_DB" -v ON_ERROR_STOP=1 -AtF $'\t' \
    -c 'SELECT extname, extversion FROM pg_extension ORDER BY extname' > "$OPS_BACKUP_DIR/$OPS_DB.extensions.tsv"
  compose exec -T db pg_dump -U checkjjaek4 -Fc -d "$OPS_DB" > "$OPS_BACKUP_DIR/$OPS_DB.dump"
  test -s "$OPS_BACKUP_DIR/$OPS_DB.dump"
  wc -c < "$OPS_BACKUP_DIR/$OPS_DB.dump" > "$OPS_BACKUP_DIR/$OPS_DB.bytes"
  compose exec -T db pg_restore --list < "$OPS_BACKUP_DIR/$OPS_DB.dump" > "$OPS_BACKUP_DIR/$OPS_DB.list"
  compose exec -T db pg_restore --file=/dev/null < "$OPS_BACKUP_DIR/$OPS_DB.dump"
done
date -u +%FT%TZ > "$OPS_BACKUP_DIR/FINISHED_AT_UTC"
(cd "$OPS_BACKUP_DIR" && sha256sum APP_IMAGE IMAGE_ID IMAGE_REPO_DIGESTS STARTED_AT_UTC FINISHED_AT_UTC databases.tsv *.dump *.list *.bytes *.extensions.tsv > SHA256SUMS)
(cd "$OPS_BACKUP_DIR" && sha256sum -c SHA256SUMS)
```

`APP_IMAGE`는 `.env`의 희망 값이 아니라 실행하던 컨테이너의 태그다. `IMAGE_ID`와 백업 시작·종료 시각도 보관한다.
완료 파일이 없거나 명령 하나라도 실패하면 성공한 백업으로 취급하지 않는다. 파일 크기는 이상 징후 확인용이며 checksum은
복사 중 변조·손상을 확인한다. `--list`와 SQL 출력 전체 읽기는 아카이브의 해독 가능성을 확인할 뿐 실제 DB 복원·제약 검증을 대신하지 않는다.
덤프와 기록을 서버 밖의 보호된 위치에도 복사하고 checksum을 다시 확인한다. 비밀값을 출력하거나 Git에 보관하지 않는다.

### OCI 이미지 객체 보존

OCI Object Storage의 아바타·동아리 이미지·짹 사진·독서 노트 이미지 원본과 Variant는 DB 덤프에 포함되지 않는다. 배포 직전에는 네 DB를 덤프하는 것과 같은 쓰기 중단 구간에, 그 DB의 Blob이 참조하는 서비스·버킷·키의 객체를 별도 이미지 백업이나 복원 가능한 보존본에서 확보할 수 있는지 확인한다. 복원에 사용할 앱 릴리스도 해당 저장 서비스를 지원해야 한다. DB만 복원하면 백업 후 이미 삭제된 객체는 돌아오지 않는다. [사진 운영](jjaek_photos.md) · [독서 노트 이미지 운영](book_note_images.md)

일반 백업만 했다면 네 DB와 OCI 객체의 복원 가능성을 확인한 후 웹을 재개할 수 있다. 업데이트 직전이라면 두 확인을 마친 뒤에도 설정 반영과 migration 검증이 끝날 때까지 중단 상태를 유지한다.

### 복원 준비 — 아직 DB를 삭제하지 않는 확인 지점

기존 DB에 `db:prepare`를 실행한 뒤 `pg_restore --clean`으로 덮지 않는다.
[`--clean`은 복원할 객체만 삭제](https://www.postgresql.org/docs/16/app-pgrestore.html)하므로 새 버전의 테이블·외래키가 남을 수 있다.
복원에서는 대상 DB 전체를 삭제한 후 [`pg_restore --create`](https://www.postgresql.org/docs/16/app-pgrestore.html)가
아카이브의 DB 정의로 빈 DB를 만들고 복원하게 한다. DB 이름·encoding·locale·소유권·DB별 설정과 ACL도 확인한다.
복원할 이미지로도 아직 웹을 시작하거나 `db:prepare`를 실행하지 않는다.

아래의 백업 경로를 실제 값으로 바꾼다. 이 예시는 같은 PostgreSQL 16 클러스터의 네 DB와 기존 `checkjjaek4` 역할을 사용한다.
DB 이름이 다른 덤프, 다른 소유자/역할, 추가 tablespace·확장 기능이 있으면 이 절차를 그대로 진행하지 말고 별도 환경에서 먼저 조정·검증한다.
동일 GHCR 이미지를 구할 수 없으면 백업의 checksum과 일치하는 로컬 아카이브를 불러와 기록된 SHA 태그와 이미지 ID를 맞춘다. 네 DB와 호환되는 Compose·환경 설정을 사용한다. 익명화 이전 백업이라면 DB 삭제에 앞서 익명화까지 전환할 호환 릴리스도 확보한다.

```bash
set -euo pipefail
umask 077
cd ~/apps/checkjjaek
compose() { docker compose -p checkjjaek --env-file .env -f compose.prod.yml "$@"; }
OPS_DBS=(checkjjaek4_production checkjjaek4_production_cache checkjjaek4_production_queue checkjjaek4_production_cable)
OPS_BACKUP_DIR="$HOME/backups/checkjjaek/YYYYMMDDTHHMMSSZ"
test -s "$OPS_BACKUP_DIR/STARTED_AT_UTC"
test -s "$OPS_BACKUP_DIR/FINISHED_AT_UTC"
(cd "$OPS_BACKUP_DIR" && sha256sum -c SHA256SUMS)
export APP_IMAGE="$(cat "$OPS_BACKUP_DIR/APP_IMAGE")"
[[ "$APP_IMAGE" =~ ^ghcr\.io/shinjaehun/checkjjaek4:sha-[0-9a-f]{40}$ ]] || exit 1
compose config --quiet
compose stop web
compose up -d db
OPS_BACKUP_IMAGE_ID=$(cat "$OPS_BACKUP_DIR/IMAGE_ID")
if [[ "$(docker image inspect --format '{{.Id}}' "$APP_IMAGE" 2>/dev/null || true)" != "$OPS_BACKUP_IMAGE_ID" ]]; then
  compose pull web
fi
OPS_RESTORED_IMAGE_ID=$(docker image inspect --format '{{.Id}}' "$APP_IMAGE")
[[ "$OPS_RESTORED_IMAGE_ID" == "$OPS_BACKUP_IMAGE_ID" ]] || exit 1
for OPS_DB in "${OPS_DBS[@]}"; do
  test -s "$OPS_BACKUP_DIR/$OPS_DB.dump"
  compose exec -T db pg_restore --list --create < "$OPS_BACKUP_DIR/$OPS_DB.dump" > "$OPS_BACKUP_DIR/$OPS_DB.restore.list"
  awk -v name="$OPS_DB" '
    $0 == ";     dbname: " name { archive_name_matches = 1 }
    $4 == "DATABASE" && $5 == "-" && $6 == name { database_entry_matches = 1 }
    END { exit !(archive_name_matches && database_entry_matches) }
  ' "$OPS_BACKUP_DIR/$OPS_DB.restore.list"
  compose exec -T db pg_restore --file=/dev/null < "$OPS_BACKUP_DIR/$OPS_DB.dump"
done
cat "$OPS_BACKUP_DIR/APP_IMAGE" "$OPS_BACKUP_DIR/IMAGE_ID" "$OPS_BACKUP_DIR/databases.tsv"
compose exec -T db psql -X -U checkjjaek4 -d postgres -v ON_ERROR_STOP=1 -c \
  "SELECT version(); SELECT rolname, rolsuper, rolcreatedb FROM pg_roles WHERE rolname = 'checkjjaek4'; SELECT name, version FROM pg_available_extension_versions ORDER BY name, version; SELECT datname, usename, application_name, state FROM pg_stat_activity WHERE datname IN ('checkjjaek4_production','checkjjaek4_production_cache','checkjjaek4_production_queue','checkjjaek4_production_cable');"
```

PostgreSQL 16의 기본 `pg_restore --list` 출력에는 DB 생성용 `DATABASE` 항목이 빠진다.
`--list --create`는 이 항목을 목록에 포함하며, 목록 출력만 수행한다. 각 덤프의 `DATABASE` 항목을 확인하고
목록 머리말의 `dbname:` 전체 값도 대조한다. 이렇게 하면 예상 이름으로 시작하지만 공백 뒤에 다른 문자가 붙은 DB도 거부한다.

**중단 지점:** 호스트·Compose 프로젝트·DB 컨테이너·네 DB 이름, 백업 시각·완료 여부·전체 checksum,
DB 생성 TOC 항목, 복원용 이미지의 실제 확보와 ID 일치를 확인한다. `databases.tsv`의 소유자와 TOC의 객체 소유자가
기존 역할과 일치하는지 확인한다. 덤프는 역할 자체를 만들지 않으므로 필요한 역할이 없으면 중단한다.
현재 Compose의 `POSTGRES_USER=checkjjaek4`는 초기화 시 superuser로 생성되지만 이미 존재하는 볼륨의 실제 권한을 확인해야 한다.
`*.extensions.tsv`와 `pg_available_extension_versions`를 대조해 같은 확장 버전·라이브러리가 준비되어 있는지도 확인한다.
소유권/권한 오류를 피하려고 `--no-owner`/`--no-acl`로 우회하지 않는다.

활성 연결이 남으면 쓰기 작업을 찾아 중단한다. `--force`는 사용하지 않는다.
연결·권한·prepared transaction·논리 복제 등의 오류는 자동 정리하거나 무시하지 말고 중단한다.
복원할 덤프 자체도 신뢰할 수 있는 보관본이어야 한다. 현재 실패 상태도 보존해야 한다면 별도 경로에 먼저 백업한다.

### DB 재생성과 복원 — 네 DB의 현재 데이터를 삭제하는 지점

**사전 조건:** 위 준비 블록과 모든 수동 확인을 완료했고, 웹·내장 작업·외부 쓰기 프로세스가 모두 중단되어야 한다.
같은 Bash 세션에서만 이어서 실행한다. 네 DB의 현재 데이터는 아래 명령으로 사라진다.
확인 문자열을 입력하기 전까지 삭제하지 않으며, 백업이 불확실하면 여기서 멈춘다.
`docker compose down -v`나 PostgreSQL 볼륨 삭제는 하지 않는다.

```bash
read -r -p '네 운영 DB를 삭제하고 지정 백업으로 복원합니다. RESTORE-FOUR-DBS 입력: ' OPS_CONFIRM
[[ "$OPS_CONFIRM" == RESTORE-FOUR-DBS ]] || exit 1
for OPS_DB in "${OPS_DBS[@]}"; do
  compose exec -T db dropdb -U checkjjaek4 --maintenance-db=postgres --if-exists "$OPS_DB"
done
for OPS_DB in "${OPS_DBS[@]}"; do
  compose exec -T db pg_restore -U checkjjaek4 --dbname=postgres --create --exit-on-error \
    < "$OPS_BACKUP_DIR/$OPS_DB.dump"
done
```

[`dropdb --if-exists`](https://www.postgresql.org/docs/16/app-dropdb.html)는 이미 없는 DB만 오류 없이 건너뛴다.
부분 삭제·복원 실패 후에도 준비 절차와 사전 확인을 다시 완료하고 네 DB 삭제부터 재시도할 수 있다.
연결·권한 등 다른 오류는 기존 `set -euo pipefail`에 따라 계속 중단하며 `--force`는 사용하지 않는다.
`--create`는 덤프에 기록된 이름으로 DB를 생성하므로 앞선 이름 검사가 필수다. template0 기반 생성 정의와
확장 생성 명령을 사용하고 객체 소유권·ACL을 복원한다. 복원 전에 Rails schema나 확장을 임의로 만들지 않는다.
이 절차의 `--create`는 `--single-transaction`과 함께 사용할 수 없다. 오류 시 즉시 종료하지만 해당 DB는 부분 복원 상태일 수 있고,
네 DB 전체도 원자적으로 복원되지 않는다. 하나라도 실패하면 웹을 시작하지 말고 원인 확인 후 네 DB 재생성부터 다시 수행한다.

### 복원 검증과 서비스 재개

모든 복원이 성공한 뒤 다음을 확인한다. **확인 전에는 `db:prepare`·웹 시작을 하지 않는다.**

- 네 DB의 소유자·encoding·locale·확장 버전·DB별 설정/ACL이 백업과 일치한다.
- 네 DB의 schema와 `schema_migrations`가 백업 시점에 맞으며, 새 이미지가 추가했던 테이블·외래키가 남아 있지 않다.
  `20261107000000` 적용 전 백업이라면 `jjaek_book_attachments`가 없어야 한다. 구형 DB를 새 모델로 먼저 조회하지 않는다.
- 기본 데이터 건수뿐 아니라 ID·시각·첨부/인용 관계·댓글·좋아요·알림 등을 배포 직전 대조 자료와 비교한다.
- 복원된 Blob이 참조하는 서비스·버킷·키의 객체를 읽을 수 있는지 확인한다. 객체를 별도로 복원했다면 키와 대상 서비스가 DB 기록과 일치하는지 대조한다.
- 백업 시점과 호환되는 이미지로 `bin/rails db:migrate:status`와 읽기 검증을 수행한다. 이 명령은 DB를 준비하는 명령이 아니다.
  예상치 못한 pending migration이 있으면 웹 entrypoint가 실행하기 전에 중단한다.

```bash
# 복원 준비에서 export한 기존 APP_IMAGE를 사용하는 같은 세션이다.
compose run --rm --no-deps --pull never web bin/rails db:migrate:status
```

**익명화 이전 백업인 경우** 복원된 DB 검증을 마친 뒤에도 웹과 작업을 중단 상태로 유지한다. 격리된 리허설에서 새 원문 삭제 시 이름을 저장하거나 표시하지 않는 호환 릴리스를 검증한다. 운영 쓰기를 재개하기 전에 그 이미지의 `db:prepare`로 `20261128000000`을 포함한 pending migration을 적용한다. 운영 DB에서 해당 version 적용과 남은 이름 0건을 확인한 뒤 재개한다. 복원된 이름을 로그·덤프 비교 자료에 출력하지 않는다. [삭제 원문 작성자 이름 제거](#삭제-원문-작성자-이름-제거)

최종 재개 릴리스의 SHA 태그를 `.env`와 현재 shell의 `APP_IMAGE`에 모두 반영한다. 이미지 ID와 복원 DB의 호환성, 예상치 못한 pending migration이 없는지 확인하고 웹을 재개한다. 웹 entrypoint는 시작 시 `db:prepare`를 실행한다.

```bash
compose up -d --no-deps --pull never web
compose ps
curl -fsS http://127.0.0.1:3000/up
```

큐 DB까지 복원하면 백업 당시 대기 작업도 다시 실행될 수 있으므로 외부 메일 등 이미 발생한 부수 효과와 중복 가능성을 확인한다.
네 DB의 순차 백업·비원자적 복원, 백업 이후 데이터 유실과 Object Storage의 별도 보존 한계는 복원 성공과 별개로 남는다.

## 데이터 전환과 복구 리허설

실제 운영 배포 전에 **운영과 분리된 PostgreSQL 16·Compose 환경**에서 사용자가 수행한다.
운영 디렉터리·컨테이너 이름·볼륨·DB host·포트·credentials를 공유하지 않는다. 현재 Compose는 container_name이 고정이므로
프로젝트 이름만 바꾸면 격리가 보장되지 않는다. 고정 이름·볼륨·포트까지 분리한 복사본인지 확인한다.
위 운영 명령의 경로·Compose 함수·고정 대상도 리허설용으로 바꿔야 하며 운영 값을 그대로 복사해 실행하지 않는다.
운영 메일/작업 실행과 Object Storage 쓰기도 차단한다. 이 문서 작업에서는 환경을 구축하거나 리허설을 실행하지 않는다.

### 통합 짹 리허설

1. 기존 운영 네 DB 백업과 호환 이전 이미지를 확보한다. 위 아카이브 검증 후 별도 환경의 빈 DB로 복원한다.
   기존 DB에 추천 연결 테이블이 없는 경우를 포함하고, 빈 DB의 전체 migration 경로도 기존 migration spec으로 확인한다.
2. 전환 전 자료를 남긴다. 알려진 운영 수량은 짹 50개(단일 book_id 30개)·댓글 18개·좋아요 24개지만,
   리허설 입력은 해당 백업의 실제 값이다. 건수만 비교하지 말고 각 row의 ID·본문·시각·작성자·대상자·visibility·group_id,
   인용/삭제 marker, 첨부의 Book ID·position·row ID, 태그·알림·moderation 관계를 비교할 수 있도록 내보낸다.
3. 쓰기 중단 상태에서 새 이미지의 `bin/rails db:migrate:status`로 적용 대상을 확인한 뒤
   `bin/rails db:prepare`를 한 번 실행한다. 위 네 migration의 순서와 성공을 확인한다.
   혼합 충돌·미전환 오류가 있으면 자동 병합하지 말고 중단한다. 실행 시간·잠금·메모리·디스크/WAL도 기록한다.
4. 최종 구조를 확인한다. 기존 단일 book_id는 첨부 한 권, 기존 추천 row는 같은 ID·Book·position·시각이며
   새 테이블로 rename되었다. Jjaek의 세 구형 컬럼은 없어지고 기존 ID·본문·댓글·좋아요·태그·알림·moderation 관계가 남는다.
   이전 book_id와 일치한 첨부만 `visible_on_tombstone=true`이며 과거 `legacy_source_kind`/snapshot 의미가 보존된다.
5. 별도 검증 데이터에서 댓글 보존 tombstone의 기존 책은 표시되고 통합 이후 첨부는 삭제 후 노출되지 않는지 확인한다.
   A는 원문 삭제 후 본인 전용 전환·원문 종류와 삭제 시각 보존·삭제 안내, B/C는 원문 식별 정보 제거·독립 본문/댓글/좋아요 보존을 확인한다. 삭제 원문 이름은 익명화가 적용된 릴리스에서 확인한다.
   살아 있는 원문 접근 상실·복구와 프로필 대화의 당사자/제3자 접근을 HTML·Turbo에서 확인한다.
6. 새 이미지로 기본 작성·첨부 0/1/5권·수정/제거·서재 독립성, 검색/발견/책 상세/관리자,
   선택 완료/취소/Back·초안·모바일 페이지 링크/추가 버튼을 확인한다. 기존 권한 테스트를 약화하지 않는다.
7. 별도 환경의 전환된 네 DB를 위 복원 절차로 재생성하고 **전환 전 백업+이전 이미지**로 복귀한다.
   새 테이블·외래키 잔존이 없고 원래 schema_migrations·데이터·권한과 이전 이미지의 시작이 맞는지 확인한다.
   필요한 보조 DB·큐 상태도 확인하며, 다시 새 이미지로 전환할 수 있는지 확인한다.
8. 백업 위치·시각·이미지 SHA·비교 결과·소요 시간·실패 시 중단/복구 절차를 기록한다.
   이 확인 없이는 운영 전환이나 무손실 복구를 보장하지 않는다.

### 독서 기록·익명화 리허설

같은 격리 환경에서 배포 직전 네 DB를 복원하고, [독서 기록 전환](#userbook-독서-기록-전환)과 [삭제 원문 작성자 이름 제거](#삭제-원문-작성자-이름-제거)의 적용 여부와 대조 항목을 확인한다. 여러 전환이 pending이면 함께 리허설한다. 이전 백업으로의 복원도 검증하되, 익명화 이전 데이터는 외부 공개 없이 검증하고 운영 재개에는 익명화가 적용된 결과만 사용한다.

## Nginx, Cloudflare, 실제 IP

Cloudflare SSL/TLS를 **Full (strict)** 로 사용하고, Nginx 443에 유효한 Origin 인증서를 설정한다. OCI 보안 규칙과 호스트 방화벽에서는 443 접근을 Cloudflare IP 범위로 제한하고 3000/5432를 외부에 개방하지 않는다. 80은 필요한 인증서 발급 또는 리다이렉트 목적에만 연다. 알 수 없는 HTTPS SNI는 기본 server에서 거부한다.

Nginx의 `set_real_ip_from`에는 [Cloudflare가 게시하는 IPv4/IPv6 대역](https://www.cloudflare.com/ips/)만 넣고 변경될 때 갱신한다. `real_ip_header CF-Connecting-IP;`는 [Cloudflare의 원본 IP 복원 지침](https://developers.cloudflare.com/support/troubleshooting/restoring-visitor-ips/restoring-original-visitor-ips/)대로 이 신뢰 범위와 함께 사용한다. 다음은 공식 도메인과 인증서 경로를 채워 적용할 핵심 설정이다.

신뢰 대역 파일은 서버에서 다음처럼 만들고, Cloudflare 대역이 바뀌면 같은 명령으로 갱신한다.

```bash
curl -fsS https://www.cloudflare.com/ips-v4 -o /tmp/checkjjaek-cloudflare-v4 && \
curl -fsS https://www.cloudflare.com/ips-v6 -o /tmp/checkjjaek-cloudflare-v6 && \
awk 'NF == 1 { printf "set_real_ip_from %s;\n", $1 }' /tmp/checkjjaek-cloudflare-v4 /tmp/checkjjaek-cloudflare-v6 | sudo tee /etc/nginx/cloudflare-real-ip.conf >/dev/null
```

```nginx
map $http_upgrade $connection_upgrade {
    default upgrade;
    '' close;
}

server {
    listen 443 ssl;
    server_name <공식 도메인>;
    ssl_certificate <Origin 인증서 경로>;
    ssl_certificate_key <Origin 개인키 경로>;

    include /etc/nginx/cloudflare-real-ip.conf; # Cloudflare CIDR의 set_real_ip_from 목록
    real_ip_header CF-Connecting-IP;
    client_max_body_size 25m; # A17: up to four 5MB photos plus multipart fields

    location / {
        proxy_pass http://127.0.0.1:3000;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-Proto https;
        proxy_set_header X-Forwarded-For $remote_addr;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection $connection_upgrade;
    }
}
```

`X-Forwarded-For`를 복원된 `$remote_addr` 한 값으로 재설정해 외부 요청이 보낸 값을 이어 붙이지 않는다. Rails의 `request.remote_ip`는 이 값을 이용한다. 적용 전 `sudo nginx -t`로 검사한다. Cloudflare 우회 직접 접속과 임의의 `CF-Connecting-IP` 헤더가 원본 IP로 인정되지 않는지 확인한다.

### 요청 로그 개인정보 보호

`web`은 `THRUSTER_LOG_REQUESTS=false`로 Thruster의 요청 로그를 끈다. Rails·Puma 등의 표준 출력과 오류 출력은 Docker `json-file` 드라이버에 남긴다. `max-size: "10m"`로 순환하고 `max-file: "3"`으로 최대 세 파일을 보관한다. [Thruster 설정](https://github.com/basecamp/thruster/tree/v0.1.20#custom-configuration) · [Docker 로그 순환](https://docs.docker.com/engine/logging/drivers/json-file/#options)

Rails는 내 글 모아보기 GET 검색의 `q` 값과 상세 화면으로 이동할 때 전달하는 `return_to` 값 전체를 요청 파라미터와 요청 시작 URL 로그에서 마스킹한다. Rails 8.1.4.1의 시작 URL 필터는 쿼리 키의 원문을 비교하므로 `%71`처럼 파라미터 이름 자체를 인코딩하면 값이 URL 로그에 남을 수 있다. 운영의 `RAILS_LOG_LEVEL` 기본값은 `info`이며, `debug`에서는 Active Record가 검색어를 SQL 또는 바인드 값으로 기록할 수 있다.

짹·댓글 본문과 운영 조치의 공개 사유·내부 메모는 Rails 요청 파라미터 로그에서 `[FILTERED]`로 마스킹한다. 테스트용 입력으로 저장 성공과 검증 실패를 확인할 때 두 경우 모두 Rails 로그에서 해당 필드의 원문이 가려지는지 확인한다.

운영 Nginx는 `nginx.conf`의 `http` 블록에 다음 설정을 적용한다. access log에는 쿼리 문자열, Referer, User-Agent를 기록하지 않는다.

```nginx
log_format privacy_safe
    '$remote_addr [$time_local] '
    '"$request_method $uri $server_protocol" '
    '$status $body_bytes_sent $request_time';

access_log /var/log/nginx/access.log privacy_safe;
```

운영 반영 후 `nginx -t`와 reload 성공, 외부 접속의 HTTP 200 응답, access log의 테스트 검색어 노출 0건을 확인했다.

Nginx 로그의 logrotate 규칙은 `daily`, `rotate 14`, `compress`, `delaycompress`, `create 0640 www-data adm`을 유지한다. 운영 서버에서 logrotate를 설치하고 타이머를 활성화한 뒤 전체 설정을 검사한다.

```bash
sudo apt-get install --no-install-recommends logrotate
sudo systemctl enable --now logrotate.timer
sudo logrotate -d /etc/logrotate.conf
```

운영 서버의 설치·타이머 활성화·설정 검증을 완료했다. 실제 자동 순환은 아직 확인하지 않았다.

Compose 로그 설정을 적용할 때는 운영 디렉터리에서 설정을 검증한 뒤 `web`을 재생성한다. 환경 전체를 출력하지 않고 실행 중인 컨테이너의 Thruster 설정과 로그 순환 옵션만 확인한다.

```bash
cd ~/apps/checkjjaek
docker compose -p checkjjaek --env-file .env -f compose.prod.yml config --quiet
docker compose -p checkjjaek --env-file .env -f compose.prod.yml up -d --no-deps --pull never web
docker compose -p checkjjaek --env-file .env -f compose.prod.yml exec -T web printenv THRUSTER_LOG_REQUESTS
docker inspect --format '{{.HostConfig.LogConfig.Type}} {{index .HostConfig.LogConfig.Config "max-size"}} {{index .HostConfig.LogConfig.Config "max-file"}}' checkjjaek_web
curl -fsS http://127.0.0.1:3000/up
```

`THRUSTER_LOG_REQUESTS` 출력은 `false`, 로그 설정 출력은 `json-file 10m 3`이어야 한다. 검증 계정으로 개인정보가 없는 고유 문자열을 내 글 모아보기의 `q`에 사용해 검색하고, 검색 결과 상세에서 `return_to`가 전달되는 요청을 확인한다. 검증 시작 시각 이후의 `docker compose logs --since`로 web 로그를 확인한다. Nginx access·오류 로그와 Cloudflare에서 수집하는 요청 로그도 같은 시간 범위에서 점검한다. Rails 요청 기록에서 `q`와 `return_to`의 값은 `[FILTERED]`로 표시되고 Thruster의 요청별 기록은 없어야 한다. 검증 문자열이 발견되면 해당 로그의 수집 계층만 식별하고, 로그 원문은 검증 결과에 복사하지 않는다.

## 장애와 운영 검증

```bash
cd ~/apps/checkjjaek
docker compose -p checkjjaek --env-file .env -f compose.prod.yml ps
docker compose -p checkjjaek --env-file .env -f compose.prod.yml logs --tail=100 web db
docker compose -p checkjjaek --env-file .env -f compose.prod.yml exec db pg_isready -U checkjjaek4 -d checkjjaek4_production
docker compose -p checkjjaek --env-file .env -f compose.prod.yml run --rm web bin/rails runner 'puts Rails.cache.class.name'
docker compose -p checkjjaek --env-file .env -f compose.prod.yml run --rm web bin/rails runner 'abort unless Rails.cache.write("ops:cache-check", "ok", expires_in: 1.minute)'
docker compose -p checkjjaek --env-file .env -f compose.prod.yml run --rm web bin/rails runner 'abort unless Rails.cache.read("ops:cache-check") == "ok"; Rails.cache.delete("ops:cache-check")'
```

캐시는 Solid Cache, Queue는 Puma의 Solid Queue supervisor, Cable은 `config/cable.yml`의 `solid_cable`/cable DB를 사용한다. 웹 로그에서 Queue 시작 오류와 DB 접속 오류를 확인한다. 미읽음 알림이 있는 계정으로 홈을 새로고침해 navbar 배지 개수를 확인하고, 알림 목록에 진입하면 읽음 처리된 개수가 배지에 반영되는지 확인한다. Solid Cache는 별도 cache DB를 사용하므로 Rate Limit 카운터도 프로세스 간 공유된다. 위 명령은 같은 키를 두 번의 별도 `rails runner` 실행에서 쓰고 읽어 공유 캐시 접속을 검증한다.

인증 요청 Rate Limit은 `request.remote_ip`에 의존한다. 서로 다른 외부 네트워크의 통제된 요청이 Rails 요청 로그에서 각각의 테스트 IP로 인식되는지 확인한다. Nginx access log에 `$remote_addr`가 기록되는 환경에서는 같은 요청의 복원된 IP를 함께 대조한다. 같은 IP에서 테스트 계정으로 로그인 제한을 초과시켜 HTTP 429를 확인하고, 다른 IP의 테스트 요청에는 같은 제한이 전파되지 않는지 확인한다. 운영 사용자의 IP나 이메일 원문을 검증 로그에 따로 남기지 않는다.
