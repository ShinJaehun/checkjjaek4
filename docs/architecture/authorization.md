# Authorization Architecture

## 목적

이 문서는 checkjjaek4의 권한 구조를 정리하기 위한 architecture 문서다.

이 문서는 아래를 설명한다.

- Pundit 기반 권한 구조
- 관계 기준 용어
- 프로필 권한
- Jjaek 권한
- 댓글/좋아요 권한
- 관련 policy 파일 위치

이 문서는 새로운 정책을 정의하지 않는다.
현재 구현은 `docs/architecture/current_system.md`,
목표 상태와 제품 정책은 관련 spec 문서를 기준으로 읽는다.

---

## 권한 구조 개요

checkjjaek4의 서버측 권한 판단은 Pundit policy 중심으로 유지한다.

원칙:

- controller는 가능한 한 `authorize`, `policy_scope`를 호출하는 자리로 남긴다
- 단건 권한 판단은 policy에 둔다
- 목록 조회 범위 판단은 policy scope에 둔다
- view는 가능한 한 controller와 policy에서 정리된 결과를 소비한다

관련 위치:

- `app/policies/application_policy.rb`
- `app/policies/user_policy.rb`
- `app/policies/jjaek_policy.rb`
- `app/policies/bookshelf_policy.rb`
- `app/policies/bookshelf_entry_policy.rb`
- `app/policies/comment_policy.rb`
- `app/policies/like_policy.rb`
- `app/policies/home_policy.rb`
- `app/policies/book_policy.rb`
- `app/policies/book_activity_policy.rb`
- `app/policies/book_friendship_policy.rb`
- `app/policies/book_search_policy.rb`
- `app/policies/search_policy.rb`
- `app/policies/discovery_policy.rb`
- `app/policies/registration_invitation_policy.rb`
- `app/policies/group_policy.rb`
- `app/policies/group_membership_policy.rb`

---

## 시스템 관리자 일반 활동 제한

`HomePolicy`, `DiscoveryPolicy`, `SearchPolicy`, `BookSearchPolicy`는 시스템 관리자에게 일반 탐색을 허용하지 않는다. `JjaekPolicy#visible_content?`는 인용 원문 및 기존 알림의 조회 판정을 제공하고 `visible_for_interaction?`는 시스템 관리자의 일반 반응을 차단한다. 사용자·동아리·짹·댓글·이미지 조사와 관리자 제재는 기존 읽기 및 운영자 권한을 적용한다. 상세 화면의 복귀 문맥은 권한 판정에 사용하지 않는다.

공통 헤더는 `UserPolicy#view_admin_inventory?`로 운영 메뉴를 선택한다. `Account::SettingsController`는 프로필·아바타·관계 설정을 변경할 때 `UserPolicy#update_profile_settings?`로 일반 회원 본인인지 확인한다. 비밀번호 변경은 기존 계정 잠금과 현재 비밀번호 검증을 사용한다.

## 통합 검색

통합 검색의 페이지 접근은 `SearchPolicy`, 결과 범위는 사용자 `SearchScope`, Jjaek `SearchScope`, Group `NameSearchScope`로 제한한다.
사용자 검색은 시스템 관리자를 제외한다. Jjaek 검색은 기존 일반 조회 scope에서 숨김·삭제 항목과 시스템 관리자 작성 항목을 제외한 뒤 페이지를 계산한다.
태그 검색도 같은 Jjaek `SearchScope`에서 시작하고, 동아리·사용자 범위 요청은 대상 접근 권한을 확인한 뒤 추가 필터로만 적용한다.
Group 이름 검색은 비회원에게 운영 중인 비공개 동아리 이름·공개 상태·링크만 허용하는 예외이고 상세·내부 콘텐츠의 권한은 확대하지 않는다.
검색 결과의 관리자·회원 정보는 기존 Group 목록 scope로 제한하고 독서 상태는 기존 `BookshelfEntryPolicy::ReadingStateScope`를 따른다.
기준은 `docs/specs/unified_search.md`를 따른다.

---

## 발견과 회원가입 초대

`DiscoveryPolicy#show?`는 로그인한 일반 회원에게 발견 화면 접근을 허용한다. 추천 후보는 기존 Jjaek·BookshelfEntry·Group policy scope와 화면 전용 공개 조건을 함께 적용하며, 상세 접근 권한은 그대로 유지한다. 날짜별 선정 기준은 `docs/specs/discovery_page_mvp.md`를 따른다.

`RegistrationInvitationPolicy`의 목록 scope와 발송·재발송·취소 권한은 현재 시스템 관리자에게만 열린다. 재발송·취소는 아직 사용·취소·이메일 정리되지 않은 초대에만 허용한다. 초대 링크를 통한 가입은 별도의 서버 검증과 초대 행 잠금으로 처리하며, 세부 기준은 `docs/specs/registration_invitations_c08.md`를 따른다.

---

## 인증된 사진 첨부

사진 원본/Variant의 접근도 부모 `JjaekPolicy#view_photos?`를 매 요청 적용한다.
이는 `show?`와 원문 열람 권한을 모두 요구하고 삭제 짹은 거부한다. ID는 부모의 `photos` 첨부로 한정한다.
기본 Active Storage 공개 Blob/representation/Disk/direct-upload 경로는 닫고 아바타도 로그인 경로를 사용한다.
사진 파일을 아바타 입력의 signed Blob 참조로 다시 연결할 수 없다. [A17](../specs/jjaek_photos_a17.md) 참고.

B04 동아리 대표·배너 이미지도 인증 경로에서만 고정 크기 Variant로 중계한다.
`GroupPolicy#view_images?`는 기존 `show?`를 재사용하며 이름만 검색할 수 있는 비공개 동아리의
이미지 접근을 허용하지 않는다. 매 요청의 Group 권한·부모 첨부 ID·이미지 종류를 확인하고 변환 대기 후
권한과 소속을 다시 검사한다. 변경은 기존 `update?`를 따르며 아바타 경로의 동아리 이미지 재사용도 차단한다.
[B04 명세](../specs/group_profile_branding_b04.md) 참고.

## 관계 기준 용어

이 문서에서 쓰는 관계 기준 용어는 아래와 같다.

- `self`
  - 현재 사용자와 프로필/콘텐츠 작성자가 같은 경우
- `follow`
  - 현재 사용자가 해당 사용자를 소식받는 관계인 경우
- `book_friend`
  - 책친구 신청/수락이 완료된 경우
- `stranger`
  - `self`, `follow`, `book_friend` 어느 쪽에도 해당하지 않는 경우

---

## 프로필 권한

### 현재 구현

현재 구현 기준 프로필 / Library 권한 요약:

- 프로필은 항상 공개 요약 화면으로 해석한다.
- Library는 책장 구조가 있는 깊은 서재 상세/관리 화면으로 해석한다.
- 로그인 사용자는 타인 프로필의 공개 가능한 콘텐츠를 볼 수 있다.
- 프로필 책 목록은 관계별 접근 범위에 따라 flat summary 형태로 표시한다.
- `stranger / follow`는 프로필에서 `public` 책 목록만 볼 수 있다.
- `self / accepted book_friend`는 프로필에서 접근 가능한 책 목록 요약을 볼 수 있다.
- 프로필에서는 누구에게도 책장 탭, 책장 정렬 UI, 책장 관리 UI, 책 이동 UI를 보여주지 않는다.
- `stranger / follow`는 프로필에서 Library 링크를 볼 수 없다.
- `self / accepted book_friend`는 프로필에서 Library 링크를 볼 수 있다.
- 프로필 책 목록은 `BookshelfPolicy` / `BookshelfEntryPolicy::ProfileScope`의 Bookshelf visibility 기준을 따른다.
- Bookshelf visibility는 `self`: 전체, `book_friend`: `public` + `book_friends`, `stranger/follow`: `public`만 허용한다.
- 로그인 사용자는 프로필 Jjaek 섹션을 볼 수 있다.
- `stranger / follow`는 `public_jjaek`만 볼 수 있다.
- `book_friend`는 `public_jjaek` + `book_friends`를 볼 수 있다.
- `self`는 전체 Jjaek을 볼 수 있다.
- 위 visibility 목록은 일반 개인 Jjaek 기준이다. 타인 프로필 대화는 작성자·대상자에게만 표시하고,
  두 당사자의 프로필에서 보낸 짹과 받은 짹을 함께 조회한다. 현재 책친구·Follow 관계와 무관하다.
- `stranger / follow`는 프로필 책 목록에서 상태와 스티커를 볼 수 없다.
- `self / accepted book_friend`는 프로필 책 목록에서 상태와 스티커를 볼 수 있다.
- 프로필 최근 활동은 현재 배치에 연결된 added_to_shelf BookActivity만 표시한다. self는 모든 책장, accepted book_friend는 현재 public/book_friends 책장의 활동만 볼 수 있다. private 변경·이동 시 과거 추가 활동도 숨긴다. 배치가 제거된 활동은 이력을 보존하고 노출 대상에서 제외한다.
- accepted 책친구의 타인 프로필에서만 profile-context Jjaek 작성 진입을 사용할 수 있다. 자기 프로필에서는 일반 Jjaek을 홈(`/`)에서 작성한다.
- Bookshelf 생성/수정/삭제/순서 변경은 Library에서 owner만 가능하며, 새 Bookshelf는 현재 사용자의 Bookshelf로만 생성한다.
- 기본 Bookshelf는 수정/삭제/순서 변경할 수 없고, 책이 들어 있는 일반 Bookshelf는 삭제할 수 없다.
- `BookshelfEntry`의 책장 이동은 Library에서 owner만 가능하며, 대상 Bookshelf도 현재 사용자의 Bookshelf여야 한다.
- Library Screen 접근은 `self / accepted book_friend`에게만 허용하며, follow-only / stranger는 프로필로 redirect한다.
- global admin 자격만으로 타인의 Library에 접근하거나 private 책장을 볼 수 없다.
 
### 목표 상태

프로필 목표 규칙은 `docs/specs/social_relationships_mvp.md`를 기준으로 본다.

목표 상태 기준 프로필 Jjaek 조회 권한 요약:

- `stranger`: `public_jjaek`
- `follow`: `public_jjaek`
- `book_friend`: `public_jjaek` + `book_friends`
- `self`: 전체

이 규칙은 Jjaek 조회 범위에 대한 정책이며,
홈 피드 편입 규칙과는 별도로 해석한다.

### Library 접근 정책

Library는 프로필보다 깊은 서재 화면이며, 별도 DB 모델이 아니라 `Bookshelf` / `BookshelfEntry`를 보여주는 사용자별 화면/라우팅 개념이다.

Library 접근 권한:

- `self`: 자신의 Library 전체 접근 가능
- `book_friend`: 상대의 Library 접근 가능
- `follow`: 상대의 Library 접근 불가
- `stranger`: 상대의 Library 접근 불가

Library 안에서 볼 수 있는 책장:

- `self`: `public` + `book_friends` + `private`
- `book_friend`: `public` + `book_friends`

`follow`의 추가 의미는 Library 접근 권한이 아니라 홈 피드 편입이다.
즉, `follow`는 상대의 public Jjaek을 홈 피드에서 받아보는 관계이며,
상대의 서재 구조까지 볼 수 있는 권한은 아니다.

---

## Jjaek 권한

### 조회

현재 구현 기준:

- `JjaekPolicy#show?`는 현재 사용자가 해당 Jjaek을 볼 수 있는지 판단한다
- `target_user_id`가 작성자와 다른 프로필 대화는 `profile_conversation?`으로 구분하고
  저장된 visibility보다 먼저 작성자·대상자만 허용한다. Scope·FeedScope와 이를 사용하는
  프로필·검색·태그·발견·인용 원문 검사에도 같은 규칙을 적용한다.
- `cleanup_profile_reactions?`는 읽을 수 없는 프로필 대화에 자기 반응이 남은 사용자에게
  기존 상세 URL의 정리 화면만 허용한다. 대화 본문·상대 정보·다른 댓글과 interaction 요약은 렌더링하지 않는다.
  일반 상세 열람 권한인 `show?`를 부여하는 예외가 아니다.
- quoted Jjaek이 있는 경우 quoted Jjaek도 현재 사용자에게 visible 해야 한다
- 동아리의 `짹`과 `책짹`은 개인 visibility보다 동아리 콘텐츠 접근 권한을 우선한다
- 공개 동아리는 로그인 사용자가 조회할 수 있고, 승인/비공개 동아리는 active member만 조회할 수 있다

목표 상태 기준 보완:

- 타인 프로필에서는 `stranger`도 `public_jjaek`을 조회할 수 있어야 한다
- `follow`의 추가 의미는 홈 피드 편입이며,
  프로필 조회 권한 자체는 `stranger`의 `public_jjaek` 조회와 구분한다

관련 위치:

- `app/policies/jjaek_policy.rb`

### 작성

현재 구현 기준:

- 로그인 사용자만 작성 가능하다
- 작성자는 현재 사용자 본인이어야 한다
- 책 첨부 작성은 개인 서재 등록과 독립이다. 통합 작성 계약은 `../specs/unified_jjaeks.md` 11절을 따른다
- profile-context 작성은 대상 사용자에 대한 권한 규칙을 함께 따른다
- 신규 프로필 대화는 현재 accepted 책친구만 작성한다. 생성·수정의 visibility 입력은 무시하고
  기존 저장값을 일괄 변경하지 않는다. 작성·수정 화면과 카드에는 두 사람 전용 안내를 표시한다.
- 동아리의 `짹`과 `책짹`은 active member만 작성할 수 있다
- 동아리 첨부도 개인 서재 등록을 요구하지 않으며 현재 Group 작성 권한을 따른다

관련 위치:

- `app/policies/jjaek_policy.rb`
- `app/policies/user_policy.rb`

### 수정 / 삭제

현재 구현 기준:

- 일반 Jjaek의 수정과 삭제는 작성자 본인만 가능하다
- 동아리 Jjaek은 active 작성자만 수정할 수 있고, 작성자는 탈퇴 또는 내보내기 후에도 자기 기존 글을 삭제할 수 있다
- 동아리 관리자에게 타인 Jjaek 수정·삭제 권한은 아직 없다
- 삭제된 Jjaek은 다시 수정하거나 삭제할 수 없으며 새 댓글·좋아요·ReJjaek도 만들 수 없다
- 댓글이 없는 글은 hard delete하고, 댓글이 있는 글은 본문을 제거한 tombstone과 기존 댓글을 보존한다
- tombstone의 기존 Comment는 원래 Jjaek context의 read boundary 안에서 읽을 수 있지만 수정할 수 없다.
  Comment 작성자의 자기 삭제와 살아 있는 Comment의 hide/restore moderation은 계속 허용한다

관련 위치:

- `app/policies/jjaek_policy.rb`

### ReJjaek 가능 여부

현재 구현 기준:

- 현재 사용자가 원문 Jjaek을 볼 수 있어야 한다
- 원문이 `private_jjaek`이면 ReJjaek할 수 없다
- 타인 프로필 대화는 저장 visibility와 관계없이 새 개인 다시짹·동아리 공유를 금지한다.
  기존 인용 row와 연결은 유지하며, 원문의 두 사람 전용 접근을 현재 독자에게 재검사한다.
- 원문 자체가 ReJjaek이면 다시 인용할 수 없다
- active 공개 동아리의 Jjaek·책짹은 membership 없이 개인 영역으로 ReJjaek할 수 있다
- 승인·비공개·inactive·pending 동아리 원문은 개인 영역으로 ReJjaek할 수 없다
- 개인 영역에서는 동일 사용자·원문당 한 번, 동아리에서는 동일 사용자·원문·목적지 동아리당 한 번만 다시짹할 수 있다. 버튼·GET·POST·모델·DB 제약에서 중복을 검사한다
- 전체 공개 개인 원문은 작성 가능한 여러 동아리에 각각 의견을 붙여 공유할 수 있고, 동아리 원문은 같은 동아리의 읽기·쓰기 권한을 갖춘 회원이 인용할 수 있다. 동아리 간 직접 공유와 중첩 다시짹은 금지한다
- 기존 ReJjaek은 살아 있는 source의 현재 read 권한을 계속 요구한다. source hidden이나 friendship·visibility·Group context 변화로
  source를 읽을 수 없으면 ReJjaek도 볼 수 없으며 과거 접근 사실은 우회 권한이 되지 않는다
- source hidden은 ReJjaek row와 관계를 보존하고 일반 조회만 제한하므로, restore 뒤에는 현재 권한으로 다시 판단한다
- source 삭제 시 개인 ReJjaek은 기존대로 연결을 끊고 작성자 전용 private 콘텐츠가 된다. 이 deleted-source A 자체는 삭제 상태가 아니어서 일반 personal Jjaek의 작성자 lifecycle과 허용된 interaction을 따른다
- 동아리 인용 B·C는 source 삭제 뒤 원문 식별 정보를 노출하지 않고 목적지 동아리의 현재 읽기 권한에 따라 독립 본문·댓글·좋아요를 유지하며 일반 Group Jjaek lifecycle을 따른다
- A·B·C 경로와 source 삭제 후 처리의 canonical 정책은 `docs/specs/group_sharing_requotes.md`, 목록 노출은 `docs/specs/requotes_mvp.md`를 따른다

### ReJjaek 목록 조회

- 원본 Jjaek을 볼 수 있는 사용자만 ReJjaek 목록에 접근할 수 있다
- `private_jjaek` 원문의 목록은 원문 작성자에게만 열린다
- ReJjaek 자체에 대해서는 ReJjaek 목록을 제공하지 않는다
- 일반 독자의 목록에는 현재 읽을 수 있는 ReJjaek만 표시한다. 원문 작성자는 읽을 수 없는 유효 동아리 다시짹을 제한 카드로 확인할 수 있다
- 상세 MVP 기준은 `docs/specs/requotes_mvp.md`를 따른다

관련 위치:

- `app/policies/jjaek_policy.rb`
- `app/models/jjaek.rb`

### 내 글 모아보기

- 현재 로그인 계정의 짹·다시짹·댓글만 조회한다. `/account/content_history`는 개인 공간, `/groups/:group_id/my_content_history`는 경로에 지정된 동아리로 범위를 제한한다.
- 현재 읽기 권한을 적용하며 댓글은 부모 짹, 다시짹은 살아 있는 인용 원문의 읽기 범위도 확인한다. 관리자 조사 권한과 과거 동아리에서 자기 콘텐츠를 삭제할 수 있는 제한 화면은 조회 범위를 넓히지 않는다. [내 글 모아보기 조회 정책](../specs/my_content_history.md#확정-정책)

---

## FeedScope

현재 구현에는 홈 피드 전용 `JjaekPolicy::FeedScope`가 있다.

현재 구현 기준:

- 홈 피드는 일반 조회 scope와 별도 규칙으로 계산된다
- 내 Jjaek
- 현재 사용자가 작성하거나 대상인 두 사람 전용 대화 (visibility·Follow·현재 책친구 관계와 무관)
- 소식받는 사용자의 공개 Jjaek
- 소식받는 accepted 책친구의 책친구 공개 Jjaek
- 현재 `feed_records`는 `group_id`가 없는 개인 Jjaek만 반환하며 Group Jjaek은 포함하지 않는다

홈에서 Group Jjaek을 제외하는 구현은 `docs/specs/group_activity_feed.md`의 확정 정책과 일치한다.
가입한 동아리의 통합 활동 피드는 `/groups`에서 `JjaekPolicy::GroupActivityScope`로 조회한다.

이 scope는 프로필 조회 권한과 분리해서 읽어야 한다.
특정 사용자의 `public_jjaek`을 프로필에서 볼 수 있다고 해서
그 사용자의 글이 홈 피드에 자동으로 들어오지는 않는다.

관련 위치:

- `app/policies/jjaek_policy.rb`
- `app/controllers/homes_controller.rb`

---

## 댓글 / 좋아요 권한

현재 구현 기준:

- 댓글 읽기와 새 댓글·좋아요 interaction은 부모 Jjaek의 현재 접근 가능 여부를 기준으로 판단한다
- 프로필 대화는 두 당사자만 기존 댓글을 읽고 새 댓글·좋아요를 만들 수 있다. 과거 제3자는 자기 댓글을
  수정하거나 남의 반응을 지울 수 없으며 자기 댓글 삭제·좋아요 철회만 가능하다. HTML·Turbo 삭제 응답은
  부모를 읽을 수 없을 때 상세 패널이나 좋아요 요약을 렌더링하지 않고 정리 화면 또는 안전한 경로로 보낸다.
- 개인 짹의 기존 좋아요 철회에는 부모 짹의 현재 열람 경계와 프로필 대화의 과거 자기 반응 정리 예외를 적용한다. 동아리 좋아요 추가와 취소는 동일한 `LikePolicy` 조건을 적용한다. 정상 운영 중 활동 가능한 현재 회원이 숨김·삭제되지 않은 읽기 가능한 짹에만 실행할 수 있다.
- 동아리 댓글은 기존 `Comment` 모델을 사용하고 부모 동아리 Jjaek의 열람 범위를 상속한다
- 정상 운영 중인 공개 동아리에서 이용 제한이 없는 비회원은 댓글을 읽을 수 있다. 쓰기와 자기 댓글 수정에는 정상 운영과 현재 회원의 활동 권한을 적용한다.
- 탈퇴하거나 내보내진 사용자는 새 댓글 작성·수정은 불가하며 기존 자기 댓글은 삭제할 수 있다
- deleted parent에서는 원래 Jjaek context를 읽을 수 있는 사용자가 tombstone과 기존 Comment를 읽을 수 있지만,
  새 Comment 작성과 기존 Comment 수정은 금지한다. Comment 작성자의 자기 삭제와 Comment hide/restore moderation은 유지한다
- 동아리 좋아요는 active 동아리의 active member만 새로 만들 수 있다
- membership 종료 등으로 부모 Jjaek 자체의 read boundary를 잃으면 기존 자기 Like도 철회할 수 없다
- 동아리 관리자의 타인 댓글 삭제 권한은 아직 구현하지 않는다

관련 위치:

- `app/policies/comment_policy.rb`
- `app/policies/like_policy.rb`
- `app/policies/jjaek_policy.rb`

---

## 공지사항 권한

- `AnnouncementPolicy`는 활성 계정에 게시된 시스템 공지의 열람을 허용한다. 동아리 공지는 `GroupPolicy#read_announcements?`가 적용하는 일반 콘텐츠 읽기 범위를 따르며 통합·동아리별 목록과 상세에 같은 열람 기준을 적용한다. [공지 열람 정책](../specs/announcements.md#열람과-브랜딩)
- 시스템 공지는 활성 global admin이, 동아리 공지는 운영 중이며 운영 정지가 없는 동아리의 현재 관리자가 관리한다. 해당 범위의 작성 중·철회 공지는 관리 경로에서 확인한다. [공지 관리 정책](../specs/announcements.md#작성과-게시)

---

## 동아리 기반 권한

현재 구현된 동아리 기반은 `GroupPolicy`와 `GroupMembershipPolicy`를 사용한다.

- 일반 사용자가 만든 동아리는 `pending_approval`이며 global admin만 `active`로 승인할 수 있다
- 최초 개설 승인 대기(`closed_at` 없음)는 global admin만 사유를 남겨 거절하고, 현재 group admin 본인만 취소할 수 있다. 승인·거절·취소는 Group 잠금 안에서 policy를 재검사한다. `rejected` / `cancelled` 결과·이력은 신청자와 global admin만 조회하며 수정·운영·재승인·재활성화는 허용하지 않는다. 일반 내 동아리 목록에서는 제외한다. 세부 기준은 `docs/specs/account_group_lifecycle.md`를 따른다
- 재운영 승인 대기(`closed_at` 있음)는 global admin만 필수 사유로 거절하고 현재 group admin 본인만 확인 후 철회한다. `reject?` / `withdraw_reactivation?`를 Group 잠금 안에서 재검사하며 두 경로 모두 기존 종료 metadata·콘텐츠·membership을 보존하고 `inactive`로 복귀한다. 사유·이력은 기존 관리자 관리 문맥에만 표시하며 상세 정책은 `docs/specs/account_group_lifecycle.md`를 따른다
- 신규 신청의 개설 목적은 동아리 관리자 관리·신청 결과 화면과 global admin 승인·관리 화면에서만 노출한다
- `active` 동아리만 기존 group type에 따른 일반 발견·가입·초대·작성 흐름을 제공한다
- 동아리 관리자만 active 동아리를 `inactive`로 종료하고 inactive 동아리를 다시 승인 대기로 전환할 수 있다
- 운영 종료는 동아리 관리자가 사유를 입력해 lifecycle·종료 사유·종료 시각을 함께 저장하며, 재활성화 요청은 이 정보를 보존한다
- 동아리 관리자는 자기 동아리 관리 화면에서 `GroupLifecycleEvent`와 Group 대상 platform `ModerationAction`을 실제 event 단위의 시간순 운영 이력으로 열람한다. lifecycle detail과 platform 공개 사유는 볼 수 있지만 platform 내부 메모는 볼 수 없다
- 현재 동아리 관리자는 `GET /groups/:id/content`의 콘텐츠 관리 화면에 접근한다. `GroupPolicy#view_content_inventory?`는 active/inactive 동아리의 현재 관리자에게만 허용하며, pending 동아리와 관리자 아닌 global admin에게는 허용하지 않는다. 운영 정지는 기존 read boundary를 없애지 않는다
- 이 화면의 스레드 및 유형별 항목 조회는 자기 동아리로 제한된 `Groups::ContentThreadQuery`를 사용한다. 운영 이력과 숨김·복구 링크에는 기존 `JjaekPolicy`·`CommentPolicy`의 Group authority 판정을 적용한다. 시스템 관리자 활동의 링크는 기존 platform 판정을 적용한다. 진입 목록으로 돌아갈 때는 해당 동아리의 인가된 경로와 허용된 조건을 사용한다.
- `/groups/:id/manage`는 현재 동아리 관리자만 접근할 수 있다. 공지 관리가 허용되면 그 화면으로 이동하며, 그 외에는 관리자가 조회 가능한 회원 관리로 이동한다. 동아리 관리 내비게이션은 각 링크가 제공하는 기능의 기존 policy를 적용한다.
- `/admin`은 기존 관리자 조회 권한으로 검사한다. 각 관리 화면과 조치 URL은 기존 policy를 적용한다.
- global admin은 전용 policy query와 admin inventory scope를 통해 전체 User와 모든 Group metadata를 검색·필터·정렬·페이지네이션하여 조회한다
- global admin은 admin 상세 화면에서 lifecycle과 platform operation moderation을 반영한 통합 현재 상태, 목적·사유·내부 메모를 포함한 전체 운영 이력과 내부 콘텐츠를 조사하고 pending 동아리를 승인한다
- admin Group 운영 관리 card의 action button은 `suspend_operation?` 또는 `restore_operation?`이 허용될 때만 표시하며, 각 action page와 실행도 같은 policy predicate를 사용한다
- global admin은 `JjaekPolicy::AdminInventoryScope`와 `CommentPolicy::AdminInventoryScope`를 통해 admin User·Group 운영 상세 안에서 private visibility, private Group, inactive Group과 작성자 삭제 tombstone을 포함한 관련 콘텐츠를 read-only로 조사한다
- User admin 상세는 작성자 기준의, Group 운영 상세는 Group 문맥 기준의 필터 가능한 chronological content inventory를 제공한다
- 일반 User와 group admin은 admin User·Group 상세 URL에 접근할 수 없으며, 이 운영 조회 권한은 일반 홈 feed scope를 넓히지 않는다
- `JjaekPolicy#show?`는 global admin이 admin 상세에서 발견한 특정 private·Group Jjaek을 직접 조사할 수 있게 하지만 타인의 update/destroy 권한은 부여하지 않으며 Comment의 author mutation 원칙도 유지한다
- global admin은 현재 global admin이 아닌 작성자의 Jjaek만 정의된 사유로 숨기고 별도 공개 복구 사유로 복구할 수 있다. 숨겨진 원문을 참조하는 ReJjaek 관계는 보존하고 일반 scope에서는 제외한다. 원문 복구 뒤에는 현재 읽기 권한을 다시 적용한다. 작성자는 숨겨진 자기 원문·숨김 주체·공개 사유를 확인하고 기존 자기 삭제 권한을 유지한다. 대상 작성자인 global admin에게도 작성자 권한이 우선한다.
- `JjaekPolicy`와 `CommentPolicy`는 `GroupPolicy#read_content_as_group_admin?`으로 현재 운영 책임자의 읽기 범위를 확인한다. 두 숨김 권한의 원문과 작성자를 같은 기준으로 열람·검색하며, 부모 짹과 댓글은 각 대상별로 판단한다. 조치 권한의 저장값은 숨김 안내와 복구 판정에 사용한다.
- Jjaek 상세의 platform hide/restore Action link와 각 Action page GET/POST는 각각 같은 `JjaekPolicy#hide?`/`#restore?`를 사용한다. Group authority의 Action link와 GET/POST도 각각 같은 `#hide_as_group_admin?`/`#restore_as_group_admin?`를 사용한다
- Comment 카드의 platform hide/restore Action link와 각 Action page GET/POST는 각각 같은 `CommentPolicy#hide?`/`#restore?`를 사용한다. Group authority의 Action link와 GET/POST도 각각 같은 `#hide_as_group_admin?`/`#restore_as_group_admin?`를 사용하며, 기존 Comment CRUD/Turbo 권한과 흐름은 분리해 유지한다
- global admin과 Group admin은 모두 hide/restore 시 선택적 내부 메모를 입력한다. global admin은 platform/group-origin 메모를 모두 열람하고, 현재 Group admin은 자기 Group의 group-origin 메모만 관리자 변경과 관계없이 열람한다. 작성자·일반 회원, 권한을 잃은 이전 Group admin에게는 노출하지 않으며 platform-origin과 다른 Group 메모도 Group admin에게 노출하지 않는다
- Group moderation history UI도 현재 Group admin 권한에 귀속한다. 현재 관리자는 자기 Group Jjaek 상세에서 이전 관리자의 조치를 포함한 group-origin hide/restore 이력만 누적 열람하고, 작성자·일반 회원·이전 관리자·다른 Group 관리자·비회원은 열람하지 못한다. platform-origin 이력은 이 영역에 포함하지 않는다
- group-origin hide는 기존 Group read boundary 안의 일반 사용자에게 Group 목록의 hidden 카드와 단건 상세 접근을 허용하되 원문 body 대신 authority별 placeholder와 공개 사유만 제공한다. 좋아요 관련 요약·댓글 수·댓글 보기·글 보기와 기존 댓글 읽기 맥락은 유지하지만 새 interaction 권한은 추가하지 않으며, 내부 메모와 Group moderation history는 노출하지 않는다. Group boundary 밖 사용자에게는 post 존재를 새로 노출하지 않는다
- 대상 작성자가 아닌 global admin은 Jjaek 단건 상세의 platform-origin과 group-origin hide/restore 전체 이력을 `created_at`, `id` 내림차순으로 조사한다. 표시용 역할 배지는 기존 열람과 내부 메모 권한에 영향을 주지 않는다. 각 action은 immutable `moderation_authority` snapshot에 따라 `시스템 관리자` 또는 `동아리 관리자`로 source를 구분하며 실제 actor, 공개 사유, 선택적 내부 메모와 시각을 표시한다. 대상 작성자인 global admin에게는 author-first 경계가 우선한다
- platform-origin hidden Jjaek은 기존 피드·프로필·도서·동아리 읽기 범위 안에서 숨김 안내·공개 사유와 단건 상세를 제공한다. 원문 권한이 없는 조회자는 대체 카드만 읽는다. 기존 좋아요 요약·댓글 수와 읽기 맥락을 유지하며 새 Like·Comment·ReJjaek에는 기존 권한을 적용한다.
- 현재 Group admin의 이력과 내부 메모는 각 Group 권한 조치에 한정한다. 복구는 정상 운영과 현재 Group 권한 숨김을 요구하고, 원문 열람과 별도로 판단한다.
- global admin은 운영상 필요한 경우 active/inactive 동아리의 관리자를 다른 active member에게 이전할 수 있다
- global admin의 `GroupPolicy::Scope`는 public/approval/private 및 pending/active/inactive 상태와 관계없이 모든 동아리를 포함한다
- global admin의 `show?`와 `read_jjaeks?`는 이 전체 Group을 운영 목적으로 조사하기 위한 권한이다
- global admin 권한은 일반 동아리 수정·종료·재활성화·작성·membership 관리 권한을 부여하지 않는다
- pending 동아리는 동아리 관리자만 기본 상태를 확인하며 내부 콘텐츠를 읽거나 작성할 수 없다
- inactive 동아리는 active membership이 기본 정보와 기존 내부 콘텐츠를 읽을 수 있다
- pending/inactive 동아리에서는 membership accept/approve 등 active participation을 만드는 동작을 허용하지 않는다
- 공개 동아리와 승인 동아리는 로그인 사용자가 발견하고 기본 정보를 조회할 수 있다
- 비공개 동아리는 동아리 관리자와 active member가 목록과 기본 상세를 조회할 수 있다
- 일반 사용자는 공개·승인·비공개 동아리를 생성할 수 있다
- 공개 동아리는 즉시 active membership을 만들고, 승인 동아리는 pending 가입 요청을 만든다
- 개인별 내 동아리 순서 저장은 `GroupPolicy::MembershipScope`가 허용한 동아리에 대한 본인의 active membership 전체를 대상으로 하며, 목록에서 제외된 현재 membership도 포함한다. 내 동아리 목록에는 제외 설정을 적용하며, 과거 동아리는 별도의 참여 이력 scope로 표시한다. `Groups::MembershipOrder`는 해당 범위 안의 본인 제외 설정에만 복원을 허용하며 새 제외에는 `GroupPolicy#hide_from_list?`를 적용한다. 잠금과 transaction 안에서 초안 기준 상태 및 전체 membership ID를 검증하며, position은 개인 표시 순서에만 적용한다
- 동아리 관리자만 자기 동아리의 pending membership을 active로 승인할 수 있다
- 비공개 동아리 관리자만 membership이 없는 사용자를 `invited` 상태로 초대할 수 있다
- 초대받은 당사자만 초대를 수락해 `active`로 바꾸거나 거절해 삭제할 수 있다
- `invited`는 비공개 동아리의 목록·상세·내부 Jjaek 접근 권한을 부여하지 않는다
- 사용자는 자신의 pending 요청을 취소하거나 자신의 active 일반 membership에서 탈퇴할 수 있다
- 현재 동아리 관리자 membership은 탈퇴·삭제할 수 없다
- 현재 동아리 관리자는 운영 정지되지 않은 active 동아리에서 같은 동아리의 적격 회원에게 [내부 인계를 요청](../specs/account_group_lifecycle.md#내부-관리자-수락-기반-인계-gr-transfer)할 수 있다. 대상만 수락·거절하고 요청자만 대기 중 취소할 수 있으며, 요청 scope는 본인이 참여한 요청으로 제한한다. 즉시 이전 경로는 기존 active/inactive 동아리의 global admin 권한을 적용한다.
- 이전 관리자는 일반 active member로 남아 기존 자발적 탈퇴 경로를 사용할 수 있다
- 동아리 관리자만 이름과 소개를 수정할 수 있고 동아리 종류는 수정할 수 없다
- 동아리 관리자만 active 일반 member를 직접 내보낼 수 있으며 관리자 membership은 대상이 될 수 없다
- 승인 동아리 관리자만 pending 요청을 거절할 수 있다
- 비공개 동아리 관리자만 아직 수락되지 않은 `invited` membership을 취소할 수 있다
- 일반 member의 자발적 탈퇴와 관리자의 내보내기는 membership을 즉시 삭제한다
- 내보내기·거절·초대 취소는 ban이 아니므로 이후 가입 또는 재초대를 영구 차단하지 않는다
- `GroupMembershipEvent`는 membership lifecycle 사건을 Group 단위 append-only history로 보존하며 membership 삭제 여부와 독립적이다
- `GroupMembershipRemoval`은 내보내기 후 stale private Group 접근 안내를 위한 현재 표식이며 history나 ban으로 사용하지 않는다
- 활동 정지·해제 감사는 `ModerationAction`에만 기록하고 membership lifecycle history에 복제하지 않는다
- GroupMembership 대상 moderation row의 `membership_group_id`/`membership_user_id`는 현재 membership이나 FK가 아니라 target hard delete 후에도 남는 역사적 attribution이다
- `GroupMemberBan`은 현재 Group/User 이용 제한 상태이며 membership 생성·승인·초대·수락을 차단한다. ban/unban 사유와 이력은 같은 Group/User attribution을 가진 `ModerationAction`으로 보존한다
- 이용 제한 action의 button, canonical page GET과 실행 POST는 모두 대상 `GroupMembership`의 `GroupMembershipPolicy#ban_from_group?`를 사용한다. 이용 제한 해제 action의 button, canonical page GET과 실행 POST는 모두 대상 `GroupMemberBan`의 `GroupMemberBanPolicy#unban?`를 사용한다
- `ban_from_group?`와 `unban?`는 실제 해당 Group의 group admin에게만 허용하며 global admin 자격 자체로는 허용하지 않는다. 시스템 관리자는 보존된 소유권으로 Group 관리자 권한을 행사할 수 없다
- Ban은 `GroupMembership`을 삭제하고 Unban은 `GroupMemberBan` marker만 삭제하므로 두 canonical route의 target은 의도적으로 비대칭이다. Unban은 membership을 자동 생성하거나 복구하지 않는다

동아리에서는 같은 `Jjaek` 모델과 optional `group` / `book` association으로 `짹`과 `책짹`을 제공한다.
동아리 콘텐츠 읽기는 공개 동아리의 로그인 사용자 또는 승인/비공개 동아리의 active member에게 허용하고,
작성은 모든 동아리 종류에서 active member에게만 허용한다.
동아리 Jjaek은 active 작성자가 수정·삭제할 수 있고, 탈퇴하거나 내보내진 작성자도 자기 기존 글은 삭제할 수 있다.
과거 실제 회원은 `GroupPolicy::PastMembershipScope`에서 참여 사건 또는 이용 제한 감사 attribution으로 확인한다.
현재 active membership은 이 scope에서 제외하며 신청·초대만 한 사용자는 포함하지 않는다.
과거 동아리 목록 카드에는 현재 이름·유형·운영 상태와 본인 회원 상태, 대표 색상과 썸네일을 표시한다. 관리자·회원 정보는 제외한다. `GroupPolicy#view_images?`는 기존 `show?` 또는 `cleanup_content?`를 적용하며 요청한 동아리의 대표·커버 이미지 제공에만 사용한다.
`/groups/:id`는 일반 상세 준비 전에 `cleanup_content?`를 검사한다. `CleanupContentScope`는 읽기 불가인 과거 참여 동아리와 이용 제한 동아리를 찾는다. 현재 읽을 수 있는 공개 동아리 등의 일반 상세는 유지한다.
`PublicOrMemberContentScope`는 일반 단건과 목록의 열람 경계를 제공하고 `ReadableContentScope`는 운영 조사 예외를 적용한다. Jjaek·Comment의 `GroupCleanupScope`는 해당 정리 범위에서 작성자 본인 소유를 강제하며 controller가 해당 Group ID로 제한한다.
제한 타이틀은 과거 동아리 카드와 같은 식별 정보, 등록된 커버와 본인의 접근 제한 공개 사유를 표시한다. 대표 이미지가 없으면 기본 아이콘을 표시한다. `MyContentHistoryQuery`의 제한 조회는 타인·다른 동아리·부모 본문·인용 원문을 제외한다. 자기 숨김 콘텐츠와 숨김 부모 아래 댓글의 본문은 SQL 조회와 검색에서 제외하며 숨김 첨부 요약도 제공하지 않는다.
Jjaek tombstone은 제외하고 그 아래 자기 댓글은 포함한다. 삭제에는 기존 `destroy?`를 적용한다. `group_restricted_content` 복귀 문맥과 현재 `cleanup_content?`를 검사하고 정규화한 목록 조건으로 실제 콘텐츠 Group의 숫자 ID 경로에 복귀한다.
일반 `show?`·읽기·수정·작성·피드 scope와 인용 원문 권한은 확대하지 않는다.

일반 콘텐츠 열람과 작성자 삭제는 독립적으로 판단한다. [GR-01A 확정 정책](../specs/account_group_lifecycle.md#gr-01a-동아리-접근-및-자기-콘텐츠-정리)과 [구현 상태](current_system.md#gr-01a-확정-정책과-현재-구현의-차이)를 참고한다.
`hide_from_list?`는 현재 활동 불가능하거나 과거 실제 회원인 동아리만 허용한다. 숨김/복원 대상은 서버의
현재/과거 scope로 제한하고 Group → User 잠금 안에서 본인의 `GroupListHiding`만 변경한다.
숨김은 membership·운영 감사·콘텐츠와 독립적이며 활동 자격 회복 시 해당 설정을 transaction 안에서 삭제한다.
상세 정책은 `docs/specs/groups_mvp.md`의 Delta Specs를 따른다.
동아리 관리자의 타인 Jjaek·Comment 숨김/복구, 전체 공개 개인 원문의 동아리 공유와 같은 동아리 내부 인용 다시짹을 제공한다.
active 공개 동아리의 Jjaek·책짹을 개인 영역으로 ReJjaek하는 기능은 제공한다.
Group Jjaek의 일반 조회 권한은 위 정책을 따르지만 현재 홈 `FeedScope`에서는 모든 Group Jjaek이 제외된다.
이는 `docs/specs/group_activity_feed.md`의 확정 정책이며, 가입한 동아리 콘텐츠는 `/groups` 통합 활동 피드에서 현재 읽기 권한에 따라 조회한다.

동아리 권한의 제품 정책은 `docs/specs/groups_mvp.md`를 기준으로 본다.
global admin은 일반 Group 목록과 admin inventory에서 모든 Group을 볼 수 있고 각 `show?`로 단건 운영 조사를 수행한다.
Jjaek·Comment는 admin User·Group 상세의 전용 inventory scope에서 visibility와 Group 접근 관계없이 발견할 수 있다.
`private_jjaek`의 나만 보기와 `book_friends` visibility도 일반 사용자 사이의 공개 범위이며 global admin의 운영 조사를 차단하지 않는다.
global admin은 특정 User 프로필에서는 `ProfileScope`를 통해 그 작성자의 모든 visibility Jjaek을 조사한다.
BookshelfEntry와 BookActivity의 프로필 scope에는 global admin 전체 조회 예외가 없다. 타인의 private 책장과 그 책의 BookActivity는 일반 프로필에 노출하지 않는다.
이 조사 권한은 full Library 접근이나 Bookshelf·BookshelfEntry mutation 권한을 부여하지 않는다.
일반 Jjaek scope와 홈 `FeedScope`에는 global admin 우회를 추가하지 않는다.
운영 조사 권한은 Comment·Like·ReJjaek 등 일반 사용자 상호작용 권한으로 이어지지 않는다.
`return_to`는 검증된 이동 맥락일 뿐 조회 권한의 근거가 아니며, 목적지의 policy와 scope를 우회하지 않는다.
group admin은 운영 정지되지 않은 active 자기 Group에서 타인 짹·책짹·Comment를 숨기고 기존 group-origin hide를 복구할 수 있다. 운영 정지·종료·재운영 승인 대기에는 두 조치를 모두 차단한다. Platform-origin hide의 복구는 시스템 관리자 권한을 적용한다.
현재 global admin 작성 콘텐츠의 신규 Group hide와 자기 콘텐츠의 hide/restore는 direct request에서도 거부한다.
Comment의 author-first는 해당 Comment 작성자를 기준으로 한다. 관리자 계정에 남아 있는 적법한 group-origin hide는 정상 운영 중인 Group의 현재 관리자가 복구할 수 있으며 작성자 self-restore는 차단한다.
시스템 관리자는 일반 회원의 personal·Group Comment를 platform 권한으로 숨김·복구하고 group-origin hide도 복구할 수 있다. 관리자 자신의 Comment에는 이 권한을 적용하지 않으며 과거 감사 이력과 Group authority 복구 예외를 보존한다.
hide/restore authority는 `ModerationAction`에 조치 당시 `platform`/`group` snapshot으로 보존하며 actor의 현재 역할로 추론하지 않는다.
`CommentPolicy#view_original_content?`는 현재 Group 관리자 읽기 범위를 검사한다.
`#view_admin_inventory?`와 `#view_group_moderation_history?`는 원문 열람과 별도로 이력·메모를 판단한다.
global admin은 타인 댓글의 두 권한 이력을, 현재 Group admin은 Group 권한 이력만 본다. 작성자와 일반 사용자에게는 전체 이력·메모를 표시하지 않는다.
숨겨진 짹과 댓글의 작성자 표시는 각각 기존 `view_original_content?`를 따른다. 짹의 숨김과 삭제가 겹친 경우에도 `view_deleted_tombstone?`만으로 작성자 정보가 표시되지는 않는다.
상세 경계는 `docs/specs/moderation_mvp.md`를 따른다.

단일 시스템 관리자는 일반 active User를 `suspend?`로 정지하고 suspended User를 `restore?`로 복구할 수 있다. 시스템 관리자 계정과 탈퇴한 User는 정지·복구 대상에서 제외된다. 일반 User와 Group 관리자는 플랫폼 제재 권한을 갖지 않는다.
admin User 상세의 action button, 계정 정지 action page의 GET/POST는 모두 `UserPolicy#suspend?`를 사용하고,
계정 복구 action button과 action page의 GET/POST는 모두 `UserPolicy#restore?`를 사용한다.
정지·복구 권한은 타인을 대신한 일반 작성·수정·삭제·reaction 권한으로 이어지지 않는다.
이 User 권한의 UI 용어는 **계정 정지 / 계정 복구**이며 서비스 전체 로그인과 신규 mutation에 적용된다.
group admin은 일반 active 회원의 `GroupMembership`에만 적용되는 **동아리 활동 정지 / 동아리 활동 복구**와 현재 membership을 종료하고 재참여를 막는 **동아리 이용 제한 / 해제** 권한을 가진다. global admin은 모든 Group의 회원·제한·감사 이력을 조사하지만 Group membership moderation을 실행하지 않는다. service-wide 제재는 별도 User 계정 정지·복구를 사용한다.
global admin은 active Group을 **동아리 운영 정지 / 동아리 운영 복구**할 수 있다. 이는 회원 제한 및 group admin의 자발적 `inactive` 운영 종료와 별도다. 운영 정지 중 일반 열람은 현재 회원으로 제한하고 기존 데이터는 보존한다. 새 콘텐츠·membership·회원 moderation·Group lifecycle mutation도 차단한다.
세 상태는 서로 자동 전파되지 않는다.

Group 자체의 platform operation suspend/restore 이력 중 내부 메모 등 비공개 감사 정보는 global admin만 조사한다.
admin Group 상세는 `GroupLifecycleEvent`와 Group 대상 `ModerationAction` 전체를 실제 event 단위의 시간순 운영 이력으로
표시한다. Group admin의 동아리 관리 화면도 같은 두 종류의 event와 platform 공개 사유를 표시하지만 내부 메모는 제외하며,
일반 회원에게는 현재 운영 정지 상태와 공개 사유만 제공한다. 이 경계는 기존 회원 단위의 group-origin moderation 이력
열람 권한을 넓히지 않는다.

## Teacher 자격과 교실 기반 권한

시스템 관리자 계정은 Teacher 자격을 취득하거나 교실을 개설·담당할 수 없다. 교실의 운영 조사·제재 및 학생 관리는 별도 시스템 운영 권한을 따른다.

CL-01의 Teacher 자격 변경은 구현되었다. canonical 정책은 [교실 명세](../specs/classrooms.md)를 따른다.

- `UserPolicy#manage_teacher_qualification?`은 정상 활성 global admin에게 정상 활성 회원의 교사 등록·등록 해제와
  정지·탈퇴 회원의 기존 등록 해제를 허용한다. 관리자 회원 상세의 조치 링크와 자격 변경 페이지 GET·POST에 적용한다.
  저장 시 조치자와 대상 User 잠금 안에서 대상의 최신 계정 상태를 포함한 권한을 다시 확인하고 요청한 조치 유형과 현재 자격의 일치를 검사한다.
- `users.teacher`는 다른 역할 및 계정 상태와 독립적이며 현재 일반 SNS policy와 인증 경계를 변경하지 않는다.
  회원가입·계정 설정 및 일반 계정 변경 parameter에는 포함하지 않는다.
- 자격 변경은 관리자 전용 별도 `TeacherQualificationChange`에 조치자, 대상, 유형, 시각과 입력한 선택적 메모를 기록한다.

CL-02의 Classroom 운영 권한은 `ClassroomPolicy`와 담당 교사·global admin 전용 scope를 사용한다.

- 정상 활성 등록 교사만 pending+active 합계 3개 한도에서 신청할 수 있다. global admin 승인 시에도 대상 교사의 최신 자격과 한도를 확인한다.
- 정상 활성 담당 교사는 정지된 교실의 기본 정보와 정지 사유를 보고 active 교실을 종료할 수 있다. 교사 등록 해제 상태도 종료는 허용한다.
  종료된 교실의 담당 교사 조회는 정상 활성 계정과 Teacher 자격이 모두 필요하다.
- global admin은 운영 metadata·이력을 조사하고 승인·거절·정지·복구를 수행한다. 복구 시 정상 활성 등록 교사를 요구한다.
  담당 교사의 계정 정지·등록 해제와 Classroom 자동 정지·취소의 상태 변경은 같은 transaction에서 처리한다.
- 수동 생명주기 변경은 담당 User와 조치자를 ID 순으로 잠근 뒤 Classroom을 잠근다. 담당 교사·기간이 바뀌었으면 거부하고 현재 권한과 이력 ID를 재검증한다.
- `ClassroomPolicy#transfer?`와 `#transfer_to?`는 정상 운영 교실의 적격 담당 교사와 운영 정지 교실의 정상 활성 시스템 관리자에게 각각 인계 요청을 허용한다. 대상에게는 개설 신청과 같은 적격 계정·3개 한도 조건을 적용한다. `ClassroomTransferRequestPolicy`는 대상의 수락·거절과 요청자의 직접 취소를 대기 상태에서만 허용한다.
- 기존 인계 선택·확인 및 제출은 담당 교사와 관리자별 교실 조회 범위에 `transfer?`를 적용한다. `ClassroomPolicy::TransferTargetScope`로 적격 대상을 조회하고, `Classrooms::RequestTransfer`가 요청을 생성한다. 실제 인계를 실행하는 `Classrooms::Transfer`는 대기 요청과 지정된 수락자를 요구한다. 관련 User를 ID 순으로 잠근 뒤 Classroom과 요청을 잠그고 요청 권한·담당 정보·대상 상태와 한도를 다시 확인한다.
- `Classrooms::RequestTransfer`와 DB 제약은 운영 정지 교실의 관리자 요청에만 자동 운영 재개 옵션을 허용한다. 자동 재개 시 인계 요청자의 `restore_operation?` 권한도 수락 트랜잭션에서 검증한다. 정지 유지로 인계받은 적격 현재 담당 교사의 복구 요청은 User와 Classroom 잠금 아래 `request_operation_restoration?`로 확인하며 실제 복구는 시스템 관리자가 수행한다.
- 인계 및 운영 복구 요청 알림은 본인 수신함에서 사건 당시 교실 이름을 표시한다. 대상과 이전 담당 교사는 접근 가능한 교실 목록으로, 요청자와 복구 알림을 받은 관리자는 현재 `edit?` 또는 `admin_show?`가 허용하는 기존 관리 화면으로 이동한다. 이 조건을 충족하지 못하면 열 수 있는 목록이나 알림함을 사용한다. 교실 피드·학생 정보·비공개 대화는 각 화면의 기존 policy를 적용한다.
- 수락·거절·취소 PATCH는 `ClassroomTransferRequestPolicy::Scope`에서 정상 계정의 요청자 또는 대상 교사에게만 요청을 조회하고, 대기 상태와 조치별 권한을 확인한다. 요청 요약은 `/classrooms`의 받은 대기 요청 카드에 표시하며 교실 상세·피드·학생 명단·서재·독서 활동의 개별 정책은 독립적으로 적용한다. 요청 상세 GET 경로는 제공하지 않는다.

CL-03 학생 관리에 CL-04에서 global admin의 명단 및 인증 정보 관리 권한을 추가했다.

- `ClassroomPolicy#view_students?`, `#manage_students?`, `StudentManagementScope`를 적용한다. 정상 운영 교실은 정상 활성 등록 담당 교사와 정상 활성 global admin이 관리한다. 정지 교실의 global admin 및 종료 교실의 적격 담당 교사·global admin은 읽기 전용 명단만 조회한다. pending·rejected·cancelled 접근 및 다른 교사 접근은 차단한다.
- 교실은 학생 관리 scope에서, 학생은 해당 교실 association에서 조회한다. 기존 일반 Classroom scope는 유지한다. 관리자 교실 목록과 상세의 학생 명단 링크는 `ClassroomPolicy#view_students?`가 허용할 때 표시한다.
- 학생 명단의 관리자 타이틀과 관리자 내비게이션은 명단 접근이 허용된 요청에서 `ClassroomPolicy#admin_show?`가 참일 때 표시한다. 인증 정보 도구에는 별도로 `#manage_students?`를 적용한다.
- 타이틀 카드의 활성 학생 캐릭터·이름·프로필 링크는 `ClassroomStudentProfilePolicy::Scope`를 따른다. 타이틀과 교사용 운영 이력의 소개 표시는 `ClassroomFeedPolicy#show?`를 따른다. 시스템 관리자 개설 심사와 감사 이력은 기존 관리자 경계를 적용한다.
- 교실 설정은 `ClassroomPolicy#edit?`를 사용하는 `/classrooms/:id/edit`에 통합한다. 승인 대기·운영 중에는 기존 담당 교사 관리 권한을, 종료 뒤에는 기존 운영 이력 열람 권한을 적용한다. `PATCH /classrooms/:id`의 이름·소개 수정은 교사 자격과 승인 대기·정상 운영 상태를 별도로 확인한다. 정지 교실의 기존 종료 권한을 유지한다. 교사용 콘텐츠 관리는 `ClassroomPolicy#manage_content?`와 `ClassroomFeedPolicy#create?`로 정상 운영 교실의 현재 담당 교사에게 제한한다.
- `Classrooms::RegisterStudents`, `UpdateStudent`, `UpdateStudentRoster`, `ManageStudentCredentials`는 actor User → Classroom → 필요한 Student를 잠근 뒤 관리 권한을 다시 확인한다. 일괄 편집은 해당 교실의 최신 활성 학생과 제출 명단·수정 시각의 일치를 검증한다. PIN 조회 및 다운로드 등 인증 정보 요청도 같은 권한 경계를 사용한다. `StudentManagementEvent`는 관리자 명단 및 관리 조치와 인증 정보 관련 조치를 기록한다.
- `StudentPortal::BaseController`와 `StudentSessionsController`가 Devise와 분리된 Student용 Rails session을 관리한다. Student 로그인 시 User와 remember-me를 제거하며 Warden User 인증 시 Student context를 제거한다. 기존 User용 controller의 인증 경계는 유지한다.
- `StudentPolicy`는 현재 로그인한 본인의 정보 열람 및 PIN 변경을 인가한다. 학생 전용 요청은 현재 Student·Classroom 소속과 상태, 양쪽 `session_version`, 20분 미사용 TTL을 확인한다. PIN 변경·비활성화 및 교실 정지·종료와 인증 세대 변경을 같은 저장에 적용한다. QR 교체는 인증 세대를 변경하지 않는다.
- 교사와 global admin의 PIN 열람·변경 및 명단 관리 권한은 학생 콘텐츠 열람 권한과 독립적이다. 학생 로그인 토큰은 교실 선택 URL이며, 인증 완료에는 Student PIN이 필요하다.

현재 교실 피드와 비공개 짹은 `ClassroomFeedPolicy`, `ClassroomJjaekPolicy`, `ClassroomCommentPolicy`, `ClassroomLikePolicy`를 적용한다.

- 심사·운영·학생 관리에는 기존 `ClassroomPolicy`를 사용한다. 피드는 현재 담당 교사의 자격과 계정 상태 또는 로그인 학생의 교실 소속·활성 상태를 별도 확인한다.
- 목록·태그·커서 조회와 단건·댓글·좋아요·책 선택은 모두 현재 읽기 범위를 확인한다. 참여자에게 운영 정지 중에는 콘텐츠를 차단하고 운영 종료 뒤에는 적격 담당 교사에게 읽기 전용으로 제공한다. 시스템 관리자 조사는 아래 CL-08C-2의 공개 콘텐츠 범위를 적용한다.
- 수정·삭제는 작성자에게만 허용한다. 댓글과 좋아요는 부모 짹의 권한을 상속한다. 교사 요청은 User → Classroom, 학생 요청은 Classroom → Student 순으로 잠그고 현재 권한과 학생 인증 세대를 재검증한다.
- `ClassroomJjaekPolicy`의 단건 조회와 `Scope`는 같은 담당 기간과 당사자 조건을 적용한다. 적격 현재 담당 교사는 상대 교사 ID와 교실의 `teacher_assignment_version`이 모두 일치하는 비공개 짹을 읽는다. 비활성 학생과의 현재 기간 대화 및 종료 교실의 현재 기간 대화는 교사에게 읽기 전용이다. 정상 운영 교실의 활성 학생은 본인의 과거 기간 대화를 읽을 수 있다. 과거 대화의 짹·댓글·좋아요 변경과 책 첨부 편집은 차단하며 관련 UI도 같은 정책을 따른다. 다시 담당하게 된 교사에게도 과거 기간의 접근 권한을 부여하지 않는다.
- `ClassroomStudentProfilePolicy`는 학생 관리 권한과 독립적으로 교실 콘텐츠 접근을 적용한다. 활성 학생은 같은 교실의 활성 학생 프로필에서 공개 짹을 읽을 수 있으며 본인이나 해당 교실의 적격 담당 교사만 그 학생의 비공개 짹을 읽을 수 있다. 비활성 학생 프로필은 적격 담당 교사에게 제공하고 시스템 관리자에게는 공개 조사 범위를 적용한다.
- `ClassroomTeacherProfilePolicy`는 교실 피드의 읽기 권한을 교사 프로필에 적용한다. 학생만 정상 운영 교실의 현재 담당 교사에게 프로필에서 비공개 짹을 쓸 수 있다. 학생 프로필로의 비공개 작성은 현재 담당 교사에게만 허용한다. 작성 컨트롤러는 교실 잠금 아래 프로필 경로, 필요한 교사 ID와 폼의 담당 기간을 확인하며 교실 피드 작성 요청의 수신자 지정은 거부한다.
- `NotificationPolicy::Scope`는 User 또는 Student 수신자 관계를 확인한다. 교실 비공개 짹·댓글 알림은 목록, 페이지네이션, 미확인 개수 및 읽음 변경 전에 `ClassroomJjaekPolicy::Scope`와 실제 알림 대상의 존재를 확인한다. 링크가 연결되는 교실 콘텐츠 요청에서도 같은 정책을 적용한다. 신규 알림 전달은 커밋 이후 대화 상대 교사 User → Classroom 순으로 잠그고 교사 ID와 담당 기간을 재확인한다.
- `StudentLibraryPolicy`의 읽기와 학생 소유자 목록은 교실 전용 학생 프로필의 읽기 범위를 적용한다. 서재와 Transfer Mode의 대상 학생을 교실 소속 scope에서 조회한다. 서재 표시에는 `ClassroomFeedPolicy::ReadScope`를, Transfer Mode와 변경 요청에는 참여자 `Scope`와 `manage?`의 학생 본인 확인을 적용한다. 등록, 책장 관리, 이동·정렬·배치 제거는 Classroom → Student 잠금에서 인증과 관리 권한을 재확인하고 학생 본인의 책장과 배치만 조회한다.
- 교실 책 상세는 교실 콘텐츠 읽기 범위를 사용하며 책짹 목록은 교실 공개 짹으로 제한한다. 교실 검색·외부 미리보기·서재 등록에는 활성 학생 본인 권한과 기존 Student 결과 토큰 검증을 적용한다. 독서 상태와 스티커 편집은 Classroom → Student 잠금 안에서 본인 관리 권한과 현재 배치를 다시 확인한다.
- `StudentBookActivityPolicy::Scope`는 학생 서재 읽기 범위와 연결된 배치를 SQL에서 확인한다. 프로필 페이지와 책 상세의 최근 3건을 제한하기 전에 이 범위를 적용한다. 교실 짹의 독서 배지도 같은 서재 읽기 범위의 학생 배치에서 조회한다.
- 학생 독서 노트는 구현 보류 상태다. 수업 활동의 추가 접근 제한 및 담당 교사 인계는 [교실 명세](../specs/classrooms.md)를 따른다.

### CL-08C-2 공개 콘텐츠 조사와 조치 권한

[교실 명세](../specs/classrooms.md#교실-콘텐츠-관리-cl-08c)를 따른다.

- 시스템 관리자는 정상 운영·운영 정지·운영 종료 교실에서 교실 상세, 공개 피드, 공개 짹·댓글 상세, 교실 전용 학생·교사 프로필을 조사한다. 조사 중에도 GA-01의 일반 활동 제한을 적용한다. 학생 관리와 비공개 대화에는 각 기능의 권한 정책을 적용한다.
- 운영자 목록·검색·집계에는 교실 범위와 공개 조건을 페이지네이션과 집계 전에 적용한다. 댓글과 댓글 조치 요청은 부모 짹의 교실·공개 조건과 댓글 자체의 작성자·상태를 각각 검증한다. 비공개 부모와 그 댓글은 운영 조사와 조치에서 제외한다. 비공개 대화의 일반 권한은 CL-06을 유지한다.
- CL-08C-3의 관리자 활동 진입은 `ClassroomFeedPolicy#investigate?`를 사용한다. 두 콘텐츠 관리 화면의 쿼리에는 먼저 인가된 교실 짹 scope를 넘긴다. 숨김·복구와 이력 링크는 각 짹·댓글에 `ClassroomContentModerationPolicy`를 적용한다.
- `ClassroomContentModerationPolicy`는 현재 담당 교사의 기존 읽기 범위에서 두 권한의 공개 숨김 원문을 허용한다. 운영 이력은 개별 조치의 저장 권한, 복구는 현재 유효한 숨김의 저장 권한을 적용한다. `OriginalContentScope`는 인가된 공개 목록에서 삭제 전 본문을 제외한 검색 범위를 집계·페이지네이션 전에 적용한다.
- 목록의 숨김·복구 양식은 인가된 교사용 콘텐츠 관리 또는 관리자 활동 경로와 허용된 필터만 복귀 문맥으로 사용한다. 본인 작성 이력의 숨김 필터는 기존 교실 짹 scope와 작성자 조건을 적용한 뒤 상태를 확인한다.
- `ClassroomFeedPolicy::ReadScope`와 `read?`는 기존 참여 권한에 운영 조사 범위를 더한다. 시스템 관리자의 `ClassroomJjaekPolicy::Scope` 및 단건 조회는 공개 짹으로 제한한다. CL-08C-2A의 `StudentLibraryPolicy`는 같은 세 교실 상태에서 시스템 관리자에게 학생 서재·독서 상태·스티커·활동·배지의 읽기 권한을 적용한다.
- 일반 학생에게는 기존 읽기 범위에서 숨김 대체 카드와 공개 사유를 제공한다. 숨김 댓글은 목록과 개수에 포함하고 숨긴 부모의 기존 댓글에는 부모의 읽기 범위를 적용한다. 태그 검색은 비숨김 짹을 조회한다. 원문과 이력에는 `ClassroomContentModerationPolicy`의 작성자·운영 권한을 적용한다.
- Pundit의 단건 읽기, 운영 이력 조회, 숨김·복구 및 작성자 변경 권한을 적용한다. 담당 교사의 조치는 정상 운영 중인 담당 교실에 한정한다. 시스템 관리자는 위 세 상태에서 조치한다. 복구는 현재 숨김의 저장된 권한과 대상 상태를 확인하고 author-first를 적용한다. UI, HTML·Turbo 직접 요청, 알림 링크에 같은 대상별 권한을 적용한다.

## 계정 탈퇴 권한과 보존

- 로그인한 일반 사용자는 전용 확인 화면에서 현재 비밀번호를 검증한 뒤 자기 계정만 탈퇴할 수 있다
- global admin과 active Group 관리자는 직접 탈퇴할 수 없다
- 운영 정지 여부와 Teacher 자격 보유 여부에 관계없이 현재 담당하는 active Classroom이 있으면 탈퇴할 수 없다. pending Classroom은 탈퇴 시 취소하며 이력을 보존한다.
- 탈퇴는 hard delete가 아니라 `withdrawn_at` 설정과 User 익명화이며 Jjaek·Comment 작성자 연결을 보존한다
- `closed_at`이 없는 최초 pending Group은 관리자 외 membership·콘텐츠·예상 밖 event가 없을 때만 신청을 정리한다
- `closed_at`이 있는 재운영 pending Group은 삭제하지 않고 inactive로 복귀시키며 `group_admin_id`와 withdrawn User, 콘텐츠, lifecycle history로 역사적 관리자 attribution을 보존한다
- 탈퇴 사용자의 일반 membership과 사회적 관계·개인 독서 운영 데이터는 제거한다
- withdrawn user를 대상으로 Follow, BookFriendship, Group 초대와 profile-context Jjaek을 만들 수 없다

관련 위치:

- `app/policies/group_policy.rb`
- `app/policies/group_membership_policy.rb`
- `app/policies/jjaek_policy.rb`


책 상세의 개인 원본 조회는 `JjaekPolicy::BookScope`에서 부모 짹의 현재 접근 권한을 적용하며 서재 등록을 요구하지 않는다.
group_id 문맥은 등록 여부와 무관하게 해당 동아리의 GroupContentScope를 사용한다.
작성·수정은 통합 Rails 폼을 사용하며, 책 상세에서 들어온 게시 문맥은 개인/해당 동아리로 유지한다.
기존 book_post_destination 요청은 호환 검증만 남기고 새 UI는 nested Group 경로를 사용한다.
저장 직전 Pundit 인가와 Group → Jjaek 잠금 순서를 유지한다.
