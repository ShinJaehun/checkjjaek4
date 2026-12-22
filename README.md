# 책짹

![책짹 배너](https://raw.githubusercontent.com/ShinJaehun/checkjjaek3/master/github_banner.png)

책짹은 책을 읽은 사람이 자기 생각을 짧게 남기고, 책과 서재를 중심으로 다른 사람의 독서 흐름을 따라갈 수 있도록 만든 독서 커뮤니티 서비스입니다.

`checkjjaek4`는 레거시 `checkjjaek3`에서 시작한 책 기반 SNS 실험을 다시 정리한 리부트 버전입니다. 예전 버전이 `Post` 중심의 범용 SNS 구조에 책, 사진, 메시지, 그룹을 붙여 가는 방식이었다면, 현재 버전은 처음부터 **책, 서재, 책장, 짹, 관계 기반 공개 범위**를 중심으로 다시 설계했습니다.

---

## 이 저장소에 대하여

이 저장소는 책짹의 현재 리부트 버전입니다.

- 현재 저장소: <https://github.com/ShinJaehun/checkjjaek4>
- 레거시 저장소: <https://github.com/ShinJaehun/checkjjaek3>

`checkjjaek4`는 새 서비스를 완전히 따로 만든 것이 아니라, 기존 책짹의 문제의식과 방향을 이어받아 Rails 최신 구조에 맞게 다시 만든 프로젝트입니다.

책짹의 핵심 방향은 다음과 같습니다.

- 사용자는 짹을 남깁니다.
- 사용자는 책을 자기 서재에 담습니다.
- 사용자는 짹에 책을 0~5권 첨부할 수 있습니다.
- 사용자는 다른 사람의 책과 짹을 관계에 따라 볼 수 있습니다.
- 사용자는 소식받기와 책친구 관계를 통해 독서 흐름을 이어갑니다.
- 사용자의 서재 활동은 피드에서 책활동으로 이어질 수 있습니다.

---

## 왜 다시 만들었나

레거시 `checkjjaek3`는 Ruby on Rails 기반으로 만들어진 책 중심 SNS였습니다. 당시에는 다음과 같은 기능 방향을 가지고 있었습니다.

- 글 작성
- 책과 연결된 글
- 사진과 연결된 글
- 메시지와 연결된 글
- 댓글
- 좋아요
- 팔로우
- 해시태그
- 그룹
- 그룹 가입/승인/정지
- 관리자 기능

하지만 레거시 구조는 기본적으로 `Post`를 중심으로 여러 종류의 컨텍스트를 polymorphic하게 붙이는 방식이었습니다. 책도, 메시지도, 사진도, 그룹 흐름도 결국 `Post`를 중심으로 확장되었습니다.

이 방식은 빠르게 기능을 붙이기에는 좋지만, 책짹이 정말 다루고 싶은 핵심인 **책을 읽는 사람의 서재, 독서 상태, 책에 대한 감정, 책친구와의 관계, 책짹의 공개 범위**를 명확하게 표현하기에는 한계가 있었습니다.

그래서 `checkjjaek4`에서는 단순히 기존 SNS에 책 기능을 추가하는 방향이 아니라, 책과 서재를 중요한 문맥으로 다루는 독서 커뮤니티로 다시 정의했습니다.

---

## 제품 방향

책짹은 일반적인 짧은 글 SNS가 아니라, 책과 서재가 중요한 의미를 가지는 독서 커뮤니티입니다.

서비스의 중심축은 다음과 같습니다.

- `User`
- `Book`
- `Bookshelf`
- `BookshelfEntry`
- `UserBook`
- `BookNote`
- `Jjaek`
- `BookActivity`
- `Follow`
- `BookFriendship`

책짹에서 중요한 것은 단순히 “글을 쓴다”가 아니라 다음 흐름입니다.

1. 책을 찾습니다.
2. 책을 내 서재에 담습니다.
3. 그 책의 상태를 정합니다.
4. 그 책에 대한 감정이나 인상을 스티커로 표시합니다.
5. 필요하면 짹을 씁니다. 서재에 등록하지 않은 책도 첨부할 수 있습니다.
6. 다른 사람의 서재와 짹을 관계에 따라 봅니다.
7. 소식받기와 책친구 관계를 통해 독서 흐름을 이어갑니다.

---

## 핵심 용어

### 책

서비스 안에서 공통으로 참조되는 도서 정보입니다.

책 자체에는 개인의 감정, 상태, 공개 범위를 저장하지 않습니다. 같은 책이라도 사용자마다 다른 서재 상태와 스티커, 책을 첨부한 짹을 가질 수 있습니다.

---

### 서재

사용자가 자기 책 목록과 독서 상태를 쌓는 전체 독서 공간입니다.

현재 구현에서는 `/users/:user_id/library` 화면이 서재 화면입니다. 별도의 `Library` 모델 없이 `Bookshelf`와 `BookshelfEntry`로 책장과 배치를, `UserBook`으로 사용자별 독서 기록을 관리합니다.

---

### 책장

서재 안의 하위 컬렉션입니다.

현재 구현에서는 기본 책장 “내 책장”과 사용자가 추가로 만든 일반 책장을 `Bookshelf` 모델로 다룹니다. 각 책장은 다음 속성을 가집니다.

- 이름
- 공개 범위
- 색상
- 정렬 순서
- 기본 책장 여부

---

### 서재 항목

`BookshelfEntry`는 사용자가 특정 책을 어느 책장에 담았는지와 그 책장 안에서의 순서를 기록합니다. 책장에서 꺼내면 배치를 제거하고, 다시 담을 때는 해당 책의 기존 `UserBook`을 연결합니다.

---

### 독서 기록

`UserBook`은 사용자와 책 조합별 독서 기록입니다. 대표 상태를 저장하고 `UserBookSticker`로 스티커를, `BookNote`로 독서 노트를 연결합니다. 책장에서 꺼내도 독서 기록은 보존됩니다.

---

### 대표 상태

사용자가 한 책에 대해 `UserBook`에 저장하는 기본 독서 상태입니다.

현재 구현에서는 다음 3개를 사용합니다.

- 읽고 싶어요
- 읽는 중
- 읽었어요

대표 상태는 한 책에 대해 하나만 선택할 수 있습니다.

---

### 스티커

스티커는 대표 상태와 별개로, 책에 대한 감정이나 의도를 표현하는 보조 태그입니다.

예를 들면 다음과 같습니다.

- 좋았어요
- 너무 좋았어요
- 마음에 남아요
- 다시 읽고 싶어요
- 추천받았어요
- 추천하고 싶어요

`UserBookSticker`를 통해 한 독서 기록에 여러 스티커를 붙일 수 있습니다.

---

### 독서 노트

`BookNote`는 본인만 볼 수 있는 개인 노트입니다. 한 `UserBook`에 여러 노트를 작성할 수 있으며, 제목은 선택 사항이고 본문은 Action Text에 저장합니다. 책을 꺼낸 뒤에도 기존 노트를 읽을 수 있고, 다시 담으면 편집할 수 있습니다.

---

### 짹

사용자가 남기는 기본 글입니다.

책을 0~5권 첨부할 수 있고, 특정 사용자의 프로필이나 동아리 문맥에서 남길 수도 있습니다. 과거 일반 짹·책짹·추천짹은 하나의 작성·표시 체계로 통합했으며, 사용자용 명칭은 첨부 유무와 관계없이 짹입니다.

---

### 책 첨부

짹과 책의 순서 있는 연결입니다.

현재 구현에서는 `JjaekBookAttachment`가 연결과 순서를 관리하고 `Jjaek#attached_books`로 조회합니다. 서재 등록은 첨부와 독립된 명시적 동작이며, 짹 작성만으로 서재에 책을 등록하지 않습니다. 상세 기준은 [통합 짹 명세](docs/specs/unified_jjaeks.md)를 따릅니다.

---

### 다시짹

다른 사용자의 짹을 인용하고 내 의견을 덧붙여 새 짹을 만드는 기능입니다.

현재 구현에서는 별도 모델을 만들지 않고, `Jjaek`이 `quoted_jjaek`을 참조하는 방식으로 다룹니다. 개인 다시짹 A와 동아리 공유 B/C는 게시 문맥과 권한 경계를 구분합니다. 공유 경로와 원문 삭제 정책은 [동아리 공유·다시짹 명세](docs/specs/group_sharing_requotes.md), 목록과 노출 범위는 [다시짹 명세](docs/specs/requotes_mvp.md)를 따릅니다.

---

### 책활동

책을 처음 담거나 책장에서 꺼낸 뒤 다시 담으면 새 배치에 `added_to_shelf` 유형의 `BookActivity`를 한 건 기록합니다. 독서 상태나 스티커가 실제로 바뀌면 한 번의 저장에 `bookshelf_entry_updated` 활동을 한 건 기록합니다. 상태와 스티커를 함께 바꿔도 한 건입니다. 이미 담긴 책의 중복 등록, 책장 이동, 변경 없는 독서 기록 저장은 활동을 만들지 않습니다.

홈·프로필 피드는 현재 배치에 연결된 추가 활동만 표시합니다. 책 상세의 `책친구의 독서 활동`은 열람이 허용된 추가 활동과 상태·스티커 변경 활동을 표시합니다. 책을 꺼내면 이전 활동은 기록으로 남고 화면에서는 숨겨지며, 다시 담아도 이전 활동은 표시되지 않습니다.

조회 시 현재 관계와 현재 책장의 공개 범위를 함께 적용합니다. 활동 자체에 별도 공개 범위를 저장하지 않습니다. 현재 상태는 `UserBook`에, 스티커 연결은 `UserBookSticker`에 저장합니다. [BookActivity 명세](docs/specs/book_activity_mvp.md)

---

## 주요 기능

### 1. 홈 피드

홈 화면은 짹과 책활동이 함께 흐르는 공간입니다.

현재 홈 피드는 다음을 합성합니다.

- 내가 쓴 짹
- 소식받는 사용자의 공개 짹
- 소식받는 책친구의 책친구 공개 짹
- 나를 대상으로 한 프로필 문맥 짹
- 나와 소식받는 책친구의 책활동

피드는 단일 `Post` 테이블이 아니라, `Jjaek`과 `BookActivity` 같은 도메인 모델이 만들어내는 결과물로 다룹니다.

---

### 2. 책 검색

책 검색은 `/book_search` 단일 페이지에서 기존 DB 책과 Kakao 책 검색 API 결과를 보여줍니다.

검색 결과에서는 다음을 할 수 있습니다.

- 책 제목으로 검색
- 이전/다음 페이지 이동
- 검색 결과에서 바로 서재에 담기
- 이미 서재에 담긴 책인지 표시
- 책장이 여러 개 있으면 담을 책장 선택
- 책 상세 화면으로 이동

책 검색 결과는 `BookSearches::SearchService`와 `BookSearches::KakaoAdapter`를 통해 정규화됩니다.

---

### 3. 책 상세 화면

책 상세 화면은 책 문맥 화면입니다.

책 상세 화면에서는 다음을 확인할 수 있습니다.

- 책 제목
- 저자
- 출판사
- 책 표지
- 설명
- 이 책이 첨부된 접근 가능한 짹 목록
- visible 다시짹 수

서재 등록 여부와 관계없이 기존 책과 외부 검색 책 상세에서 권한에 따라 짹을 작성할 수 있습니다. 현재 책 1권을 기본 첨부하며, 제거하거나 다른 책을 추가해 0~5권으로 작성할 수 있습니다.

현재 사용자가 그 책을 자기 서재에 담아 둔 경우에는 다음 기능도 열립니다.

- 대표 상태 수정
- 스티커 수정
- 책장 이동

독서 상태·스티커 수정과 책장 이동은 서재 등록 후에 제공합니다. 서재 등록은 짹 작성과 별도 동작입니다.

---

### 4. 서재와 책장

책짹의 서재는 사용자의 전체 독서 공간입니다.

현재 구현에서는 다음 구조를 가집니다.

- 사용자는 가입 시 기본 책장 “내 책장”을 가집니다.
- 사용자는 일반 책장을 추가할 수 있습니다.
- 책장은 공개 범위를 가집니다.
- 책장은 색상을 가질 수 있습니다.
- 일반 책장은 순서를 바꿀 수 있습니다.
- 기본 책장은 삭제하거나 이름/공개 범위를 바꿀 수 없습니다.
- 일반 책장은 비어 있을 때만 삭제할 수 있습니다.

서재 화면에서는 책장별 책 목록을 볼 수 있고, 정렬 방식을 선택할 수 있습니다.

지원하는 정렬 기준은 다음과 같습니다.

- 최근 수정순
- 수동 정렬
- 제목순
- 저자순
- 상태순

본인 서재의 `독서 노트` 탭에서 자신의 노트를 모아 볼 수 있습니다. [서재 화면 명세](docs/specs/library_screen.md)

---

### 5. 책 옮기기와 여러 책 정리

본인 서재의 `책장 관리` 메뉴에서 아래 전용 화면으로 들어갑니다.

```text
/users/:user_id/library/transfer
```

- 중간·큰 화면의 `책 옮기기`는 책장이 2개 이상일 때 사용할 수 있습니다. 위쪽과 아래쪽에 표시된 두 책장 사이에서 책을 드래그합니다. 대상 목록에 놓으면 지정한 위치에, 헤더에 놓으면 책장 끝에 추가됩니다.
- `여러 책 정리`는 PC와 모바일에서 사용할 수 있습니다. 책장이 하나여도 여러 권을 선택해 한꺼번에 꺼낼 수 있고, 다른 책장이 있으면 선택한 책을 그 책장 끝으로 옮길 수 있습니다.
- 기본 서재 화면에서 같은 책장 안의 책 순서를 바꾸려면 수동 정렬(`sort=manual`)을 사용합니다.

[책장 UI 명세](docs/specs/bookshelf_ui.md)

---

### 6. 프로필

프로필은 항상 공개 요약 화면으로 해석합니다.

프로필에서는 관계에 따라 보이는 내용이 달라집니다.

| 관계 | 볼 수 있는 내용 |
| --- | --- |
| 아무 관계 없음 | 공개 책장에 담긴 책 목록, 공개 짹 |
| 소식받기 | 공개 책장에 담긴 책 목록, 공개 짹 |
| 책친구 | 공개/책친구 범위의 책과 짹, 프로필 문맥 짹 작성 |
| 본인 | 전체 서재, 전체 짹, 모든 작성 진입 |

프로필 화면은 서재 관리 화면이 아닙니다. 책장 탭, 책장 정렬, 책장 관리, 책 이동 UI는 프로필이 아니라 서재 화면에서 제공합니다.

자기 프로필에서 개인 공간의 자기 짹·다시짹·댓글을 모아 볼 수 있습니다. 동아리의 자기 기록은 해당 동아리 상세에서 확인합니다.

---

### 7. 소식받기와 책친구

책짹에는 두 가지 관계가 있습니다.

### 소식받기

소식받기는 가벼운 단방향 관계입니다.

- 이 사람의 공개 짹을 내 피드에서 보고 싶다는 뜻입니다.
- 상대의 수락이 필요하지 않습니다.
- 공개 짹 중심의 피드 구독 관계입니다.

### 책친구

책친구는 신청과 수락이 필요한 신뢰 관계입니다.

- 책친구 공개 짹을 볼 수 있는 기준입니다.
- 프로필 문맥에서 더 넓은 상호작용을 열어 줍니다.
- 소식받기도 한 책친구의 책활동을 홈 피드에서 볼 수 있습니다. 책친구 관계만으로 홈에 자동 편입하지 않습니다.

소식받기와 책친구는 서로 다른 관계입니다. 팔로우를 했다고 책친구가 되는 것은 아니고, 책친구라고 해서 단순 팔로우와 같은 의미도 아닙니다.

---

### 8. 짹과 다시짹

현재 구현에서는 하나의 `Jjaek` 모델로 책 첨부 유무와 관계없이 작성·수정·표시하며, 다음 문맥과 인용 관계를 구분합니다.

- 개인 짹
- 동아리 짹
- 프로필 문맥 짹
- 다시짹

일반 개인 짹의 공개 범위는 다음 3가지입니다. 프로필 대화는 두 사람 전용이며, 동아리 짹은 해당 동아리의 접근 정책을 따릅니다.

- 전체 공개
- 책친구 공개
- 나만 보기

개인 다시짹 A는 원문보다 넓게 공개할 수 없습니다. 동아리 공유 B/C의 권한 경계는 위 canonical 명세를 따릅니다.

개인 다시짹 A의 공개 범위 예는 다음과 같습니다.

| 원문 공개 범위 | 다시짹 가능 범위 |
| --- | --- |
| 전체 공개 | 전체 공개, 책친구 공개, 나만 보기 |
| 책친구 공개 | 책친구 공개, 나만 보기 |
| 나만 보기 | 다시짹 불가 |

원문 삭제 후 개인 다시짹 A는 작성자 전용 나만 보기로 전환됩니다. 동아리 공유 B/C는 독립 본문과 댓글·좋아요를 목적지 동아리 접근 권한 안에서 보존합니다. 상세 처리 기준은 [동아리 공유·다시짹 명세](docs/specs/group_sharing_requotes.md)를 따릅니다.

---

### 9. 댓글과 좋아요

댓글과 좋아요는 `Jjaek`을 대상으로 합니다.

기본 원칙은 간단합니다.

- 해당 짹을 볼 수 있는 사람만 댓글을 달 수 있습니다.
- 해당 짹을 볼 수 있는 사람만 좋아요를 누를 수 있습니다.
- 상호작용 가능 범위는 공개 범위보다 넓어질 수 없습니다.

---

### 10. 알림

책짹은 `Notification` 모델 기반 알림 inbox를 가집니다.

현재 알림 대상은 다음과 같습니다.

- 책친구 요청
- 프로필 문맥 짹 작성
- 댓글 작성
- 다시짹 작성
- 공지 최초 게시

알림 화면에 들어가면 읽지 않은 알림이 읽음 처리됩니다. 알림은 원본 도메인 모델을 대체하지 않고, 사용자가 상호작용을 발견할 수 있도록 돕는 inbox 역할을 합니다.

알림 상단의 `공지사항`에서 게시된 시스템 공지와 현재 읽을 수 있는 동아리 공지를 확인할 수 있습니다.

---

## 레거시 checkjjaek3와 checkjjaek4 비교

| 구분 | checkjjaek3 | checkjjaek4 |
| --- | --- | --- |
| 기본 방향 | Post 중심 SNS | 책·서재·짹 중심 독서 커뮤니티 |
| Rails 버전 | Rails 6 계열 | Rails 8.1 계열 |
| 주요 UI 기술 | Webpacker, Turbolinks | Importmap, Turbo, Stimulus, Tailwind |
| 권한 | CanCanCan, Rolify | Pundit |
| 글 모델 | `Post` 중심 | `Jjaek` 중심 |
| 책 문맥 | `Book`에 polymorphic post 연결 | 책장 배치는 `BookshelfEntry`, 개인 독서 기록은 `UserBook`, 짹의 책 연결은 `JjaekBookAttachment` |
| 사진/메시지 | `Photo`, `Message`에 post 연결 | 현재 MVP 범위 밖 |
| 그룹 | 구현되어 있음 | Group·membership·운영 lifecycle·moderation 구현 |
| 팔로우 | 사용자 follow | 소식받기 `Follow` |
| 신뢰 관계 | 별도 책친구 개념 약함 | `BookFriendship` |
| 해시태그 | `Tag`와 post 연결 | 향후 확장 후보 |
| 서재 | 약함 | 핵심 도메인 |
| 책장 | 없음 또는 제한적 | `Bookshelf`로 구현 |
| 독서 상태 | post 문맥에 가까움 | `UserBook.status` |
| 스티커 | 없음 | `StickerDefinition`, `UserBookSticker` |
| 피드 이벤트 | Post 중심 | `Jjaek` + `BookActivity` 합성 |

---

## 기술 스택

현재 `checkjjaek4`는 다음 기술을 중심으로 구성되어 있습니다.

- Ruby
- Ruby on Rails 8.1
- PostgreSQL
- Devise
- Pundit
- Hotwire Turbo
- Stimulus
- Tailwind CSS
- Importmap
- Propshaft
- Solid Cache
- Solid Queue
- Solid Cable
- Active Storage
- RSpec
- Capybara
- Selenium
- Docker Compose / OCI 운영 배포

현재 저장소 설정상 `.ruby-version`은 다음 값을 사용합니다.

```text
ruby-4.0.2
```

---

## 프로젝트 구조 개요

대표적인 구조는 다음과 같습니다.

```text
app
├── controllers
│   ├── homes_controller.rb
│   ├── users_controller.rb
│   ├── users/libraries_controller.rb
│   ├── books_controller.rb
│   ├── book_searches_controller.rb
│   ├── bookshelf_entries_controller.rb
│   ├── bookshelves_controller.rb
│   ├── jjaeks_controller.rb
│   ├── comments_controller.rb
│   ├── likes_controller.rb
│   ├── relationships_controller.rb
│   └── notifications_controller.rb
├── models
│   ├── user.rb
│   ├── book.rb
│   ├── bookshelf.rb
│   ├── bookshelf_entry.rb
│   ├── user_book.rb
│   ├── user_book_sticker.rb
│   ├── book_note.rb
│   ├── sticker_definition.rb
│   ├── jjaek.rb
│   ├── jjaek_book_attachment.rb
│   ├── book_activity.rb
│   ├── follow.rb
│   ├── book_friendship.rb
│   ├── comment.rb
│   ├── like.rb
│   └── notification.rb
├── policies
├── services
├── views
└── javascript
    └── controllers

docs
├── architecture
├── specs
└── testing
```

---

## 핵심 도메인 모델

| 모델 | 역할 |
| --- | --- |
| `User` | 사용자 계정과 관계의 중심 |
| `Book` | 외부 검색 기반 도서 데이터 |
| `Bookshelf` | 사용자의 책장 |
| `BookshelfEntry` | 사용자의 책장 배치와 책장 안 순서 |
| `UserBook` | 사용자·책별 독서 기록과 대표 상태 |
| `UserBookSticker` | 사용자·책별 독서 기록과 스티커의 연결 |
| `StickerDefinition` | 스티커 종류 정의 |
| `BookNote` | `UserBook`에 연결된 본인 전용 노트. 선택 제목과 Action Text 본문을 저장 |
| `Jjaek` | 책 0~5권을 첨부할 수 있는 글. 개인·동아리·프로필 문맥과 다시짹 관계 관리 |
| `JjaekBookAttachment` | 짹과 책의 연결 및 첨부 순서 |
| `BookActivity` | 책 관련 활동을 피드에 보여주기 위한 이벤트 |
| `Follow` | 소식받기 관계 |
| `BookFriendship` | 신청/수락 기반 책친구 관계 |
| `Comment` | 짹 댓글 |
| `Like` | 짹 좋아요 |
| `Notification` | 상호작용 알림 |

---

## 주요 라우트

| 경로 | 설명 |
| --- | --- |
| `/` | 홈 피드 |
| `/book_search` | 책 검색 |
| `/books/:id` | 책 상세 |
| `/users/:id` | 사용자 프로필 |
| `/users/:user_id/library` | 사용자 서재 |
| `/users/:user_id/library/transfer` | 책 옮기기와 여러 책 정리 |
| `/account/relationships` | 관계 관리 |
| `/notifications` | 알림 |
| `/jjaeks/:id` | 짹 상세 |

---

## 설계 원칙

### Post 중심에서 벗어난다

레거시 버전의 모든 것을 `Post`에 연결하는 방식은 유지보수가 어려워질 수 있습니다. 현재 버전은 글, 책 상태, 스티커, 피드 이벤트를 분리해 각 모델의 책임을 명확히 합니다.

### 책과 서재를 중심에 둔다

책짹은 일반 SNS가 아니라 독서 커뮤니티입니다. 따라서 책과 서재는 부가 기능이 아니라 핵심 문맥입니다.

### 프로필과 서재를 구분한다

프로필은 관계 맺기와 공개 요약 화면입니다. 서재는 책장과 독서 상태를 자세히 관리하는 화면입니다.

### 관계에 따라 공개 범위를 다르게 본다

아무 관계 없음, 소식받기, 책친구, 본인 관계에 따라 보이는 책과 짹의 범위가 달라집니다.

### 현재 상태와 피드 이벤트를 분리한다

현재 독서 상태는 `UserBook`에 저장하고, 피드에 보여줄 활동은 `BookActivity`에 기록합니다. 피드 이벤트가 현재 상태의 source of truth가 되지 않도록 합니다.

### Group은 현재 구현, Classroom은 후속 개발

현재 Group은 가입·초대, 게시물, 운영 lifecycle과 moderation을 제공합니다. 개인 영역과 Group 영역은 게시 문맥과 접근 권한을 구분하며, 홈에는 Group 게시물을 포함하지 않고 `/groups`에서 가입한 동아리의 통합 활동 피드를 제공합니다. 기준은 [Group 명세](docs/specs/groups_mvp.md)와 [동아리 활동 피드 명세](docs/specs/group_activity_feed.md)입니다. Classroom은 주요 후속 개발 대상입니다.

---

## 앞으로의 개선 방향

Classroom의 교사·학생 계정, 교실 운영과 콘텐츠의 경계 및 후속 개발 계획은
[교실 명세](docs/specs/classrooms.md)에서 확인하고, 기존 Group 정책은
[동아리 명세](docs/specs/groups_mvp.md)를 따릅니다.

그 밖의 장기 검토 아이디어는 독서 연구 노트, 책 추천·통계·개인화,
태그·해시태그, 사용자 아바타·프로필 이미지, 책별 타임라인과 다시짹 UX,
피드 성능 측정·페이지네이션 및 필터·추천 피드입니다.
이 목록만으로 기능 정책이나 구현 범위가 확정되지는 않습니다.

개발은 Proposal → Specs → Design → Tasks와 Delta Specs 방식으로 진행합니다.
후속 후보를 선택하면 기존 정책과의 차이를 논의해 Delta Specs를 작성하고,
구현·검증이 완료되면 해당 canonical spec에 반영합니다.
작은 변경에 별도의 Proposal·Design·Tasks 파일을 강제하지 않습니다.

---

## 관련 문서

현재 저장소에서 작업할 때는 [개발 문서 안내](docs/README.md)와 다음 문서를 함께 참고합니다.

- `AGENTS.md`
- `docs/architecture/current_system.md`
- `docs/architecture/authorization.md`
- `docs/architecture/jjaek_visibility.md`
- `docs/specs/bookjjaek_reboot_spec.md`
- [교실 명세](docs/specs/classrooms.md) (후속 개발)
- [통합 짹 명세](docs/specs/unified_jjaeks.md)
- [2026년 11월 베타 피드백 결정 기록](docs/reviews/2026-11-beta-feedback-decisions.md)
- `docs/specs/groups_mvp.md`
- `docs/specs/moderation_mvp.md`
- `docs/specs/notifications_mvp.md`
- `docs/specs/book_search_mvp.md`
- `docs/specs/library_screen.md`
- [독서 노트 명세](docs/specs/book_notes.md)
- [공지사항 명세](docs/specs/announcements.md)
- [내 글 모아보기 명세](docs/specs/my_content_history.md)
- `docs/testing/rspec_strategy.md`
- [OCI 운영 배포 런북](docs/ops/deploy_oci.md)
- [독서 노트 이미지 운영 런북](docs/ops/book_note_images.md)
- [짹 사진 운영 런북](docs/ops/jjaek_photos.md)

---

## 공헌자

레거시 `checkjjaek3` README에 기록된 공헌자입니다.

- 양재원
- 최다영
- [황준우](https://github.com/zzulu)
- [오창희](https://github.com/5chang2)

---

## 저작권

- 책짹은 신재훈이 만들고 있습니다.
- 책짹은 GNU/GPL을 따릅니다.
