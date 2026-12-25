# Library Screen Spec

## 목적

Library Screen은 사용자의 전체 서재를 보여주고 관리하기 위한 전용 화면이다.

프로필은 공개 요약 화면으로 유지하고, 책장·책 목록 관리의 진입점은 Library Screen에서 제공한다. 정렬과 관리 조작의 세부 동작은 [책장 UI 명세](bookshelf_ui.md)를 따른다.

---

## 용어

### Library

Library는 사용자의 전체 서재 화면이다.

중요:

- `Library`는 새 DB 모델이 아니다.
- `Library`는 화면/라우팅 개념이다.
- 책장과 배치는 `Bookshelf`와 `BookshelfEntry`, 대표 상태·스티커·독서 노트는 사용자와 책의 조합별 `UserBook`을 통해 조회한다.

### Bookshelf

Bookshelf는 Library 안의 책장이다.

예:

- 내 책장
- 수업 추천
- 방학에 읽을 책
- 친구에게 추천할 책

### BookshelfEntry

BookshelfEntry는 사용자가 특정 책을 어느 책장에 담았는지와 그 책장 안의 순서를 기록한다.

현재 정책대로 하나의 `BookshelfEntry`는 하나의 `Bookshelf`에만 속한다.

### `/bookshelf_entries`

`/bookshelf_entries`는 더 이상 대표 서재 화면으로 사용하지 않는다.

대표 서재 화면은 `/users/:user_id/library`다.

다만 `BookshelfEntry` 자체의 생성/수정/이동/삭제 흐름은 유지한다.

- 책 검색이나 책 상세에서 책을 서재에 담을 때 `BookshelfEntry`를 생성한다.
- 책 상태와 스티커를 수정하면 현재 배치의 `UserBook`에 저장한다.
- Library 안에서 책을 다른 책장으로 옮길 때 `BookshelfEntry`의 `bookshelf_id`를 변경한다.
- 서재에서 책을 제거할 때 `BookshelfEntry`를 삭제하고 `UserBook`의 상태·스티커·독서 노트와 활동 이력을 보존한다.
- 책 정보 카드에서 한 권을, `선택 정리`에서 선택한 책을 확인 후 꺼낼 수 있다. [책장 정리와 선택 정리](bookshelf_ui.md#책장-정리와-선택-정리)

---

## 기본 경로

Library Screen의 기본 경로는 다음으로 한다.

```text
/users/:user_id/library
```

Rails route:

```ruby
resources :users, only: %i[index show] do
  resource :library, only: :show
end
```

Controller:

```text
Users::LibrariesController#show
```

`Library`는 사용자별 하위 화면이라는 의미가 강하므로 `Users::LibrariesController`를 사용한다.

학생 서재는 [교실 명세](classrooms.md)에 따라 `/classrooms/:classroom_id/students/:student_id/library`에서 제공한다. 학생 내비게이션은 본인 서재를, 교실 학생 프로필은 해당 학생의 서재를 연결한다.

학생 서재는 데스크톱 책장 탭, 모바일 책장 선택, 빈 책장과 관리 모달을 일반 서재와 공유한다. 본인은 기본 수동 정렬과 책장 관리 메뉴를 사용한다. 방문자는 최근 등록순을 기본으로 선택한 책장을 읽는다.

학생 본인의 `/classrooms/:classroom_id/students/:student_id/library/transfer`에서 데스크톱 책장 정리는 일반 서재와 같이 출발 책장을 위에, 도착 책장을 아래에 표시한다. 두 책장 사이 이동, 책장 내부 정렬, 선택 이동·꺼내기에는 일반 서재와 같은 조작과 오류 복구를 사용한다. 책장이 하나뿐이면 이 경로는 선택 정리로 열린다.

학생은 서재의 `책장 관리` 메뉴에서 `책장 정리`와 `선택 정리`를 각각 시작하며, 두 작업 화면에서 현재 책장의 서재로 돌아갈 수 있다.

학생 서재의 도서 카드는 현재 독서 상태와 스티커를 표시한다. 교실 책 상세의 ‘나의 독서’에서는 학생 본인이 현재 배치의 상태와 스티커를 편집한다. 학생 독서 노트는 교실 1차 범위에서 보류한다.

---

## 화면 배치 원칙

현재 구현은 프로필 화면과 Library Screen의 역할을 나눈다.

프로필 화면:

- 사용자 정보
- 최근 활동
- 공개 가능한 책 목록 요약
- self / accepted book_friend에게만 “서재 보기” 링크 제공
- 책장 탭/정렬/관리/책 이동 UI는 제공하지 않음

Library Screen:

- 책장 탭
- 책장별 책 목록
- 본인 전용 [독서 노트 모아보기](book_notes.md)
- 책 이동
- 일반 책장 생성
- 일반 책장 수정/삭제
- 책장 색상
- 책장 순서 변경
- 책 목록 정렬

---

## Library Screen에서 제공할 기능

Library Screen은 Bookshelf UI의 주 화면이다.

### 서재 타이틀 카드

- 흰색 카드에 기존 크기와 배치의 아바타와 “사용자 이름의 서재” 제목을 표시한다. 책장 수와 총 책 권수는 타이틀 카드에서 생략한다.
- 책장별 카드 수와 선택된 책장 정보는 기존 집계를 사용하며 타인 서재의 private 책장은 기존 공개 범위를 적용한다.
- 공통 `bookshelf_visibility_badge(bookshelf)`는 선택된 책장 header 등에서 계속 사용한다.

### 서재 탭

- 본인 서재는 타이틀 카드 아래에 `책장`과 `독서 노트` 탭을 표시한다. 기본은 책장이며 `library_tab=notes`로 독서 노트 탭에 바로 진입할 수 있다. 타인 서재는 기존 책장만 제공한다.
- 선택한 탭의 콘텐츠만 렌더링한다. 탭 링크는 기존 책장 선택·정렬과 노트 페이지를 유지한다. 서재의 `library_tab`은 책 상세의 `tab`과 독립적이며, 기존 `#book-notes` 링크는 본인 서재의 노트 탭으로 연결한다.
- 책장 탭 상단에 `책 찾기`와 `책장 관리`를 둔다. 관리 메뉴는 생성·순서 변경 모달과 선택한 책장의 `선택 정리`, PC 전용 `책장 정리`에 연결한다. 일반 책장 설정은 선택한 책장의 `설정` 버튼에서 연다.
- [독서 노트 탭](book_notes.md)은 노트 카드와 페이지네이션을 제공한다. 노트 상세에서 돌아오면 선택했던 노트 페이지로 복귀한다.

### 책장 표시

- 접근 가능한 Bookshelf를 탭으로 표시한다.
- 기본 책장 “내 책장”은 항상 첫 번째다.
- 일반 책장은 `position ASC, id ASC` 순서로 표시한다.
- 책장 탭에는 이름, 책 개수, `color_key` 색상을 표시한다.
- 선택된 책장의 책은 서가형 표지 목록으로 표시한다. 표지를 선택하면 정보 카드가 열리고, `상세 보기` 버튼으로 책 상세에 이동한다. 배치와 정렬 UI는 [책장 UI 명세](bookshelf_ui.md#서가형-책-목록과-정보-카드)를 따른다.

### 책장 선택

기존 query parameter 정책을 유지한다.

```text
/users/:user_id/library?bookshelf_id=3
```

- `bookshelf_id`가 없으면 기본 책장을 선택한다.
- 접근 불가능한 `bookshelf_id`가 주어지면 접근 가능한 기본 책장 또는 첫 책장으로 fallback한다.

### 책 목록 정렬

선택한 책장의 헤더에서 책 목록 정렬을 바꾼다. 책장 탭을 전환할 때는 현재 `sort`를 유지한다.

```text
/users/:user_id/library?bookshelf_id=3&sort=title
```

지원 값, 기본값과 검증 실패 시 정렬 보존은 [책 카드 정렬](bookshelf_ui.md#책-카드-정렬)을 따른다. 같은 책장 안에서 사용자 지정순을 바꾸면 각 조작을 즉시 저장한다. [책장 안 책 순서 변경](bookshelf_ui.md#책장-안-책-순서-변경)

### 책 이동

본인은 `책장 관리` 메뉴에서 현재 책장의 `책장 정리`와 `선택 정리`를 각각 시작한다. 두 진입점은 `/users/:user_id/library/transfer`를 사용하며, 다른 작업을 하려면 현재 책장의 서재로 돌아간다. 중간·큰 화면의 `책장 정리`는 책장이 두 개 이상일 때 드래그 이동과 순서 변경을 제공한다. `선택 정리`는 PC·모바일에서 현재 책장 하나를 열며(`mode=organize`), 한 권 이상을 선택해 옮기거나 꺼낼 수 있다. 책장이 하나여도 선택한 책을 꺼낼 수 있다. [책장 정리와 선택 정리](bookshelf_ui.md#책장-정리와-선택-정리)

개별 책은 책 상세의 `나의 독서 → 책장 관리`에서도 라디오 선택으로 옮길 수 있다. 이동은 본인의 기존 `BookshelfEntry` 배치를 본인의 다른 책장으로 변경한다. [책 상세 이동 UI와 권한](bookshelf_ui.md#book-상세-라디오-배지-모달-기반-책-이동)

### 책장 생성

self는 일반 Bookshelf를 생성할 수 있다.

- 입력값은 `name`, `visibility`, `color_key`로 제한한다.
- `is_default`는 서버에서 `false`로 고정한다.
- 생성 성공 후 새 책장 탭으로 이동한다.
- 사용자당 Bookshelf 수는 기본 책장 포함 최대 20개다.

### 책장 수정

self는 일반 Bookshelf를 수정할 수 있다.

- 수정 가능한 값은 `name`, `visibility`, `color_key`다.
- 기본 책장 “내 책장”은 수정할 수 없다.
- 다른 사용자의 Bookshelf는 수정할 수 없다.

### 책장 삭제

self는 빈 일반 Bookshelf를 삭제할 수 있다.

- 기본 책장은 삭제할 수 없다.
- 책이 들어 있는 일반 Bookshelf는 삭제할 수 없다.
- 다른 사용자의 Bookshelf는 삭제할 수 없다.

### 책장 순서 변경

본인은 `책장 관리 → 책장 순서 변경` 모달에서 일반 책장 전체 순서를 바꾸고 `저장`을 눌러 한 번에 저장한다. 기본 책장은 첫 번째에 고정된다. 모달 조작, 취소와 실패 시 복구는 [일반 책장 순서 변경 UI](bookshelf_ui.md#일반-책장-순서-변경-ui)를 따른다.

---

## 권한 정책

Library Screen은 프로필보다 깊은 서재 화면이다.

따라서 Library Screen 접근은 `self`와 `accepted book_friend`에게만 허용한다.

`follow`의 추가 의미는 Library 접근 권한이 아니라 홈 피드 구독이다.
`stranger`와 `follow`는 프로필에서 public 책 목록을 볼 수 있지만, 상대의 Library Screen에는 접근할 수 없다.
global admin도 관리자 자격만으로 일반 프로필의 `BookshelfEntry` 조회 범위를 넓히거나 타인의 Library Screen에 접근할 수 없다. 타인의 private 책장은 프로필과 Library 모두에서 제외한다.

### Library 접근 권한

| viewer 관계 | Library 접근 |
| --- | --- |
| self | 가능 |
| accepted book_friend | 가능 |
| follow | 불가 |
| stranger | 불가 |

follow가 상대의 public Jjaek을 홈 피드에서 받아보는 관계라면, book_friend는 상대의 서재 구조까지 볼 수 있는 관계다.

```text
follow = 소식받기
book_friend = 서재 접근
```

### Library 안에서 볼 수 있는 책장

Library 안에서 볼 수 있는 책장은 Bookshelf visibility 정책을 따른다.

| viewer 관계 | 볼 수 있는 책장 |
| --- | --- |
| self | `public` + `book_friends` + `private` |
| accepted book_friend | `public` + `book_friends` |

### 상태/스티커 노출 정책

상태/스티커 노출 정책도 기존 정책을 따른다.

| viewer 관계 | 책 제목/표지/저자 | 상태/스티커 |
| --- | --- | --- |
| self | 볼 수 있음 | 볼 수 있음 |
| accepted book_friend | 볼 수 있음 | 볼 수 있음 |

관리 기능은 self에게만 제공한다.

self만 가능한 기능:

- 책 이동
- 한 권 꺼내기와 선택 정리
- 책장 생성
- 책장 수정
- 책장 삭제
- 책장 순서 변경

---

## 프로필 화면에 남길 것

현재 프로필 화면은 가볍게 유지한다.

프로필 화면에 남기는 것:

- 사용자 정보
- 공개 가능한 책 목록 요약
- 최근 활동: visible Jjaek + visible BookActivity
- self / accepted book_friend에게만 “서재 보기” 링크

프로필 화면에서 제거하거나 축소한 것:

- 전체 책장 탭
- 책장 생성 form
- 책장 수정/삭제 form
- 책장 순서 변경 버튼
- 책 목록 정렬 UI
- 책 이동 조작

---

## 현재 범위와 후속 검토 대상

현재 Library Screen 구현은 다음 구조를 도입하지 않는다.

- `Library` 모델 생성
- Library 자체를 위한 DB 구조 변경
- 기존 Bookshelf / BookshelfEntry 모델 변경

추가 기능으로 검토할 후보는 다음과 같다.

- 별도 책장 관리 전용 dashboard 도입
- 사용자별 책 문맥 화면 도입
- 작은 화면의 서재 탐색·책장 이동 UI 추가 개선

작은 화면의 책장 전환과 선택 기반 책장 이동은 이미 구현되어 있다.
추가 개선 범위는 사용성 확인 뒤 별도로 정한다.

BookActivity는 현재 관계와 현재 책장의 visibility를 함께 적용하며, 별도 visibility를 갖지 않는다. 이 연동은 이미 구현되었으며 상세 정책은 `docs/specs/book_activity_mvp.md`를 따른다.

---

## 구현 완료 요약

현재 구현은 다음 상태다.

1. `/users/:user_id/library` route와 `Users::LibrariesController#show`가 Library Screen을 제공한다.
2. Library Screen은 책장 탭, 책장별 책 목록과 정렬, 책장 관리와 본인 독서 노트 탭을 제공한다. 본인 전용 transfer 화면에서 `책장 정리`와 `선택 정리`를 제공한다.
3. Library Screen 접근은 `self / accepted book_friend`에게만 허용한다.
4. `stranger / follow`가 Library Screen에 접근하면 프로필 화면으로 redirect된다.
5. 프로필 화면은 요약 화면으로 정리되었고, 책장 탭/정렬/관리/책 이동 UI를 제공하지 않는다.
6. 프로필 화면에는 공개 가능한 책 목록 요약과 self / accepted book_friend 대상 “서재 보기” 링크만 남긴다.
7. `/bookshelf_entries` index 화면과 route는 제거되었고, `BookshelfEntry`의 생성/수정/이동/삭제 흐름만 유지한다.

후속 후보는 위 `현재 범위와 후속 검토 대상` 절에서 관리한다.

---

## 테스트 기준

Library Screen 관련 최소 테스트 기준은 다음과 같다.

### 접근

1. 비로그인 사용자는 Library Screen 접근 시 로그인 화면으로 이동한다.
2. self는 자신의 Library Screen을 볼 수 있다.
3. accepted book_friend는 상대의 Library Screen을 볼 수 있다.
4. stranger는 Library Screen에 접근할 수 없다.
5. follow는 Library Screen에 접근할 수 없다.
6. stranger / follow가 Library Screen에 접근하면 프로필 화면으로 redirect된다.

### 책장 탭

1. 기본 책장은 항상 첫 번째로 보인다.
2. 일반 책장은 `position` 순으로 보인다.
3. 접근 불가능한 책장은 탭에 보이지 않는다.
4. 허용되지 않은 `bookshelf_id`는 접근 가능한 책장으로 fallback된다.
5. accepted book_friend는 `public` + `book_friends` 책장만 볼 수 있다.
6. accepted book_friend는 `private` 책장을 볼 수 없다.

### 책 목록

1. 선택한 책장의 책만 표시된다.
2. sort query parameter가 동작한다.
3. 상태/스티커 노출 정책이 기존과 동일하게 유지된다.

### 관리 기능

1. self는 책장을 생성할 수 있다.
2. self는 일반 책장을 수정할 수 있다.
3. self는 빈 일반 책장을 삭제할 수 있다.
4. self는 책장 순서를 변경할 수 있다.
5. self는 책을 다른 자기 책장으로 이동할 수 있다.
6. self도 기본 책장은 수정/삭제/이동할 수 없다.
7. 타인은 관리 UI를 볼 수 없다.

### 프로필 연동

1. self / accepted book_friend 프로필 화면에 Library Screen으로 이동하는 링크가 보인다.
2. Library Screen 도입 후에도 기존 프로필의 최근 활동/Jjaek 흐름이 깨지지 않는다.
3. stranger / follow는 프로필에서 public 책 목록을 볼 수 있다.
4. follow는 Library 접근 권한이 아니라 홈 피드 구독 관계로만 해석된다.

---

## 관련 문서

- `docs/specs/bookshelf_foundation.md`
- `docs/specs/bookshelf_ui.md`
- `docs/architecture/current_system.md`
- `docs/architecture/authorization.md`
