# User Avatar MVP

## 상태

이 문서는 checkjjaek4의 사용자 avatar 기능을 위한 활성 하위 spec이다.
기본 32종 avatar의 배정·표시와 A03 사용자 이미지 업로드를 다룬다.

이 spec은 아래 문서를 전제로 한다.

- `docs/specs/bookjjaek_reboot_spec.md`
- `docs/architecture/current_system.md`

---

## 목적

checkjjaek4에서 사용자를 시각적으로 구분할 수 있도록 기본 avatar 이미지를 도입한다.

이 단계의 목표는 다음과 같다.

- 모든 사용자에게 기본 avatar를 제공한다.
- 사용자가 직접 이미지를 업로드하지 않아도 프로필, 짹, 댓글 등에서 일관된 사용자 이미지를 보여준다.
- 기존 `suksuk_praise`의 `user_profile_XX_128.png`, `user_profile_XX_512.png` asset을 재사용한다.
- Active Storage 기반 사용자 이미지 업로드와 기본 avatar fallback을 제공한다.
- bulk 사용자 생성 시 같은 avatar가 지나치게 몰리지 않도록 한다.

---

## 포함 범위

- 기본 avatar 이미지 asset 추가
  - `app/assets/images/avatars/user_profile_01_128.png` ~ `user_profile_32_128.png`
  - `app/assets/images/avatars/user_profile_01_512.png` ~ `user_profile_32_512.png`
- `users.default_avatar_index` 컬럼 추가
- `User` 모델의 default avatar index 검증
- 신규 사용자 생성 시 기본 avatar index 자동 배정
- avatar helper 추가
- profile header, Jjaek 카드, 댓글 등 주요 사용자 표시 위치에 avatar 표시
- Active Storage 사용자 이미지 업로드·교체·삭제와 128px·512px variant 표시

---

## 제외 범위

이번 MVP에서는 아래를 구현하지 않는다.

- 이미지 crop/edit UI
- 관리자용 avatar 변경 화면
- 사용자가 기본 avatar를 직접 고르는 화면
- avatar 이미지 생성/관리 기능

---

## 기본 정책

- 사용자는 하나의 `default_avatar_index`를 가진다.
- `default_avatar_index`는 1..32 범위의 정수다.
- 기본 avatar asset 파일명은 아래 규칙을 따른다.

```text
avatars/user_profile_XX_128.png
avatars/user_profile_XX_512.png
```

예:

```text
avatars/user_profile_01_128.png
avatars/user_profile_01_512.png
```

- `XX`는 2자리 zero-padding 숫자다.
- 작은 UI에서는 128px asset을 사용한다.
- profile header처럼 큰 UI에서는 512px asset을 사용할 수 있다.
- 화면에서 표시되는 실제 크기는 CSS class로 제어한다.

---

## 기본 avatar 배정 정책

신규 사용자가 생성될 때 `default_avatar_index`가 비어 있으면 자동으로 값을 배정한다.

단순 완전 랜덤 대신, 중복을 최대한 줄이기 위해 아래 방식을 사용한다.

1. 현재 사용자들의 `default_avatar_index` 사용 빈도를 계산한다.
2. 1..32 중 사용 빈도가 가장 낮은 index 후보들을 찾는다.
3. 가장 적게 사용된 후보들 중 하나를 랜덤으로 선택한다.
4. 선택한 값을 신규 사용자의 `default_avatar_index`로 저장한다.

예:

```text
1번 avatar: 3명
2번 avatar: 1명
3번 avatar: 1명
4번 avatar: 0명
...
```

이 경우 사용 빈도 0인 index들 중에서 랜덤 선택한다.

이 방식은 중복을 완전히 막지는 않는다. 다만 bulk 사용자 생성 시 특정 avatar에 지나치게 몰리는 현상을 줄인다.

---

## A03 Delta Specs — 사용자 이미지 업로드 `(확정)`

### ADDED

- `User`는 Active Storage의 아바타 한 개를 가진다. 새 이미지는 이전 이미지를 교체하고, 삭제하면 기존 기본 avatar index의 이미지로 돌아간다.
- 서버는 JPEG, PNG, WebP만 허용하고 원본 파일 크기를 5MB 이하로 검증한다. SVG와 나머지 형식은 거부하며, 거부된 업로드는 저장된 아바타를 변경하지 않는다.
- 본인만 계정 설정에서 미리보기·업로드·교체·삭제를 할 수 있다. 기존 계정 설정 저장 흐름은 유지한다.
- 탈퇴 transaction이 성공한 뒤 업로드 아바타를 제거한다. 실패나 rollback이면 기존 이미지를 보존한다. 탈퇴 사용자의 표시에는 기존 placeholder를 사용한다.
- 인증된 avatar 응답은 Variant 처리 후 조회자의 활성 상태, 소유자의 탈퇴 여부, 현재 첨부와 Blob의 동일성을 다시 확인한다. 그사이 교체·삭제된 이미지는 `404`로 응답한다.
- 개발·테스트는 Disk, 운영은 비공개 OCI Object Storage 아바타 전용 버킷을 Active Storage S3 호환 서비스로 사용한다. 접속 정보는 환경변수로 주입한다.

### MODIFIED

- avatar helper는 업로드 이미지가 있으면 128px·512px variant를 우선 표시하고, 없으면 32종 기본 asset을 표시한다. 기존 호출 방식은 유지한다.

### REMOVED / 범위 제외

- crop/edit UI, 관리자 업로드, 기본 avatar 선택 UI, 게시물 사진 업로드는 이번 범위가 아니다.
- 사진 공유는 A03 범위 밖이며, 이후 승인된 [A17](jjaek_photos_a17.md)에서 별도 비공개 사진 버킷으로 구현한다.
  A17은 Active Storage 기본 공개 라우트를 닫고 기존 avatar도 로그인된 128/512px 중계 경로로 제공한다.
  avatar 업로드 API는 실제 multipart 파일만 허용하고 다른 Blob의 signed ID를 받지 않는다.

## Active Storage 확장 정책

`User` 모델에는 아래 구조를 둔다.

```ruby
has_one_attached :avatar
```

avatar 표시 helper는 아래 우선순위를 따른다.

1. 사용자가 직접 업로드한 `avatar`가 있으면 Active Storage variant를 사용한다.
2. 업로드 avatar가 없으면 `default_avatar_index` 기반 asset avatar를 사용한다.

업로드 이미지는 128px·512px variant로 표시한다. 원본은 5MB 이하로 제한한다.

---

## Helper 정책

avatar 출력은 view에서 직접 asset path를 조립하지 않고 helper를 사용한다.

예상 helper:

```ruby
user_avatar_path(user, size:)
user_avatar_image(user, size:, **options)
```

기본 동작:

- `user.default_avatar_index`가 1..32 범위면 해당 index를 사용한다.
- 값이 없거나 범위 밖이면 1번 avatar를 fallback으로 사용한다.
- `size: 128`이면 `user_profile_XX_128.png`를 사용한다.
- `size: 512`이면 `user_profile_XX_512.png`를 사용한다.
- `user.avatar.attached?`가 true이면 Active Storage variant를 우선 사용한다. 탈퇴 사용자는 항상 placeholder를 사용한다.

---

## 표시 위치

MVP에서는 아래 위치에 우선 적용한다.
업로드 사진과 기본 사용자 아바타는 모두 원형으로 표시한다.

### 1. Profile header

- 사용자 이름 근처에 큰 avatar를 표시한다.
- 512px asset을 사용하되, 실제 화면 크기는 CSS로 제한한다.

### 2. Jjaek 카드

- Jjaek 작성자 이름 옆에 작은 avatar를 표시한다.
- 128px asset을 사용한다.

### 3. 댓글 목록

- 댓글 작성자 이름 옆에 작은 avatar를 표시한다.
- 128px asset을 사용한다.

### 4. 알림 / 관계 화면

- 초기 MVP 필수 범위는 아니었지만 현재 알림과 관계 화면에도 avatar를 표시한다.

---

## 구현 원칙

- view에서 avatar 파일명을 직접 조립하지 않는다.
- helper를 통해서만 avatar 이미지를 출력한다.
- `default_avatar_index` 배정 로직은 모델 callback 또는 별도 service로 분리한다.
- bulk 사용자 생성 시에도 같은 로직을 타게 한다.
- avatar index는 사용자 생성 후 자동으로 배정되어야 한다.
- 기존 사용자에게는 migration 또는 task로 default avatar index를 backfill할 수 있어야 한다.

---

## 기존 사용자 처리

기존 사용자에게 `default_avatar_index`가 없는 경우가 생길 수 있다.

MVP에서는 migration 또는 별도 task를 통해 기존 사용자에게 값을 채운다.

처리 기준:

- `default_avatar_index`가 nil인 사용자만 대상으로 한다.
- 신규 사용자와 같은 배정 정책을 사용한다.
- 이미 값이 있는 사용자는 건드리지 않는다.

---

## 테스트 기준

### Model / service

- 신규 사용자는 생성 시 `default_avatar_index`를 가진다.
- `default_avatar_index`는 1..32 범위다.
- 이미 `default_avatar_index`가 지정되어 있으면 덮어쓰지 않는다.
- bulk 생성 시 가능한 한 사용 빈도가 낮은 avatar index가 선택된다.
- 범위 밖 index는 validation error가 난다.

### Helper

- `user_avatar_path(user, size: 128)`은 `avatars/user_profile_XX_128.png`를 반환한다.
- `user_avatar_path(user, size: 512)`은 `avatars/user_profile_XX_512.png`를 반환한다.
- index가 nil이거나 범위 밖이면 fallback index를 사용한다.
- `user_avatar_image`는 image tag를 반환한다.
- 업로드 이미지가 있으면 요청한 크기의 variant를 반환하고, 없으면 기본 asset을 반환한다.

### Request / view

- profile page에 사용자의 avatar 이미지가 표시된다.
- Jjaek 카드에 작성자의 avatar 이미지가 표시된다.
- 댓글이 있는 경우 댓글 작성자의 avatar 이미지가 표시된다.

---

## 후속 작업

아래는 구현된 기본 avatar MVP 이후의 미구현 작업이다.

- 기본 avatar 선택 화면
- 관리자 또는 교사용 bulk 사용자 생성 시 avatar 중복 최소화 개선
- 사진 첨부는 [A17](jjaek_photos_a17.md)로 별도 확정되었다.

---

## 구현 방향 판단

`checkjjaek4`의 avatar MVP는 `suksuk_praise`의 구조를 기준으로 삼는다.

- `users.default_avatar_index`로 기본 avatar를 고정한다.
- 기본 이미지는 `app/assets/images/avatars/user_profile_XX_128.png`, `user_profile_XX_512.png`를 사용한다.
- helper는 기본 asset avatar와 Active Storage 업로드 avatar를 같은 호출 방식으로 표시한다.
- 신규 사용자 생성 시에는 `default_avatar_index`를 자동 배정한다.
- 단순 완전 랜덤보다는 현재 사용 빈도가 가장 낮은 avatar index 후보 중에서 랜덤 선택하는 방식을 우선 검토한다.

`checkjjaek3`는 Active Storage custom avatar 구조를 참고하는 정도로만 본다. 기본 asset 배정은 유지하면서 A03 업로드 기능을 추가한다.
