# Current System Overview

## 목적

이 문서는 checkjjaek4의 현재 구현 상태를 빠르게 파악하기 위한 요약 문서다.

- spec을 대체하지 않는다
- 상세 설계 설명을 반복하지 않는다
- 코드 읽기 전에 전체 구조를 잡기 위한 지도 역할만 한다
- 계획, 목표 상태, 후속 기능은 다루지 않는다

---

## 핵심 도메인

현재 시스템의 핵심 모델:

- User
- Jjaek
- Book
- Bookshelf
- BookshelfEntry
- UserBook
- Follow
- BookFriendship
- Comment
- Like
- Notification
- BookActivity
- `Group`
- `GroupMembership`
- `ModerationAction`
- `TeacherQualificationChange`
- `Classroom`
- `ClassroomLifecycleEvent`
- `ClassroomJjaek`, `ClassroomComment`, `ClassroomLike`, `ClassroomJjaekBook`, `ClassroomJjaekTag`
- `Student`
- `StudentLoginAttempt`
- `StudentManagementEvent`

CL-01의 Teacher 자격 부여·회수, CL-02의 Classroom 개설·운영 생명주기 및 계정 연동, CL-03의 독립 Student 모델 및 등록 관리, CL-04의 학생 PIN·QR 인증과 인증 정보 관리, CL-05의 교실 피드·짹·댓글·좋아요, CL-06의 비공개 짹·교실 전용 교사 및 학생 프로필·알림은 구현되어 있다.
교실의 후속 기능은 [교실 명세](../specs/classrooms.md)의 개발 순서를 따른다.
교실의 확정된 목표 정책은 [교실 명세](../specs/classrooms.md)를 참고한다.

역할 요약:

- Jjaek: 사용자 콘텐츠 단위
- Book: 외부 검색 기반 도서 데이터
- Bookshelf: 사용자의 책장 단위와 책장 visibility, 기본 책장 여부
- BookshelfEntry: 사용자의 책장 배치와 순서
- UserBook: 사용자·책 조합별 독서 상태와 스티커를 보관하는 기록
- BookFriendship: 관계 기반 권한 확장
- Follow: 피드 구독
- Comment: Jjaek에 대한 댓글
- Like: Jjaek에 대한 좋아요
- Notification: 직접 상호작용 알림 inbox와 읽음 상태
- BookActivity: 책 관련 사용자 행동을 피드 이벤트로 기록하기 위한 기반 모델
- `Group`: 일반 사용자 독서 동아리와 동아리 종류·단일 관리자(`group_admin_id`)
- `User`: `withdrawn_at` 기반 terminal 탈퇴와 별도 `suspended_at` 기반 가역적 운영 정지 상태
- `User#teacher?`: 기본 false인 독립 Teacher 자격. 기존 User 인증 및 SNS 권한과 별개로 관리
- `Classroom`: 단일 `teacher_id`, 승인 대기·운영 중·운영 종료·거절·취소 lifecycle과 별도 운영 정지 metadata
- `Student`: 단일 `classroom_id`, 이름, 필수 출석번호, 시스템 캐릭터 key와 독립 `active` 상태를 보존하는 모델
- User·Group 공개 URL의 handle 및 ID-이름 주소 정책은 `docs/specs/public_urls.md`를 따른다.
- `Group`: 일반 회원이 신청하고 시스템 관리자가 승인하는 pending_approval/active/inactive 운영 상태
- `GroupMembership`: 사용자와 동아리 사이의 pending/invited/active 상태와 별도 활동 moderation 상태
- `/account/settings`에서 자기 이름, 프로필 이미지 업로드·교체·삭제와 새 책친구 신청·비공개 동아리 초대·소식받기 허용을 관리하고, 기존 계정 탈퇴 확인 화면으로 이동함. 상호작용 설정은 기존 관계에 소급 적용하지 않음 (`docs/specs/interaction_preferences.md`)
- 같은 설정 화면의 비밀번호 변경은 `PATCH /account/settings/password`에서 Devise의 현재 비밀번호·유효성 검증으로 처리함. 실패하면 입력값을 비우고 오류를 표시하며, 성공하면 로그아웃 후 새 비밀번호로 로그인하도록 안내함 (`docs/specs/account_password_settings.md`)
- 로그인 화면의 `로그인 상태 유지`는 기본 체크 해제이며 기존 Devise rememberable로 최대 30일 동안 인증을 복원함. 로그아웃 시 유지 토큰을 무효화하고 탈퇴 계정 인증 제한·쿠키 보안과 일반 세션 정책은 유지함 (`docs/specs/remember_me.md`)
- 업로드 아바타는 서버에서 JPEG·PNG·WebP와 원본 5MB 제한을 검증하고 128px·512px 정사각형 variant로 표시함. 기본 32종 아바타는 업로드가 없을 때 유지됨. 개발·테스트는 Disk, 운영은 비공개 `checkjjaek-avatars` 버킷(`oci_avatars`)을 사용함. A17 코드부터 기본 Active Storage 공개 경로 대신 로그인된 아바타 중계 경로를 사용함
- A17 코드는 통합 짹 사진 0~4장과 편집·삭제, 640/1600px Variant 카드/갤러리, 부모 policy 기반 파일 중계, 베타 한도를 추가함. `JjaekPhotoChanges`가 검증·OCI 저장·transaction과 성공 업로드 이력을 관리하고 `PurgeJjaekPhotoJob`/`CleanupJjaekPhotosJob`이 원본·Variant를 회수함. 운영의 비공개 `checkjjaek-photos` 버킷(`oci_photos`)은 짹 사진과 독서 노트 이미지를 저장함. [명세](../specs/jjaek_photos_a17.md)·[운영](../ops/jjaek_photos.md) 참고. 해당 작업의 migration·RSpec·브라우저·운영 검증은 아직 실행하지 않음
- `/users/:id`는 사용자 프로필 화면으로 유지하며, `/account/...`에는 자기 계정의 설정·관계·작성 기록 경로가 있음

---

## 주요 화면과 흐름

- 독립 통합 검색 `/search`는 사용자 이름·공개 handle, 첨부 유무와 무관한 짹·다시짹 본문, 동아리 이름을 GET으로 검색한다.
  전체 유형별 5건 미리보기와 개별 유형 30·50·100건 선택 페이지네이션을 제공하며 기존 책 검색은 유지한다.
  `SearchPolicy`, 사용자 `SearchScope`, Jjaek `SearchScope` 및 Group `NameSearchScope`로 결과 범위를 제한한다.
  D01 태그 모드는 저장된 정확한 태그 연결로 짹·다시짹을 검색하고, 클릭한 동아리·프로필 문맥 또는 전체 범위를 선택한다. 태그 연결은 작성·수정·삭제 때 갱신하며 기존 글은 수동 backfill한다.
  검색 결과는 통합 짹 카드의 읽기 전용 미리보기, 사용자 아바타·관계 배지·소식받기 수, 기존 동아리 카드를 사용한다.
  비공개 동아리는 비회원에게 이름·공개 상태·링크만 표시하고 기존 Group 목록 scope에서 허용된 동아리만 관리자·회원 미리보기를 표시한다.
  Group 목록과 검색은 `GroupMembership.card_previews_for`의 일괄 window query로 일반 회원 수·최대 3명 아바타를 조회한다. 상세 기준은 `docs/specs/unified_search.md`를 따른다.

- 상단 내비게이션은 데스크톱에서 링크를 한 줄로 표시한다. 로그인한 일반 회원은 모바일 상단에서 로고·책 찾기·알림 및 배지·프로필 아바타·메뉴 버튼을 사용한다. 주요 탐색 링크와 로그아웃은 펼침 메뉴에 표시한다. 시스템 관리자는 같은 레이아웃에서 운영 메뉴를 사용한다. 비로그인 사용자에게는 로그인 링크만 표시하며, 가입은 유효한 이메일 초대 링크로 진입한다.

### 발견 (/discover)

- 홈 피드와 독립된 로그인 사용자용 화면. 공개 개인 원본 첨부 짹이 있는 책 1권과 그 짹 최대 3개, 다른 사용자의 책 없는 공개 개인 원본 짹 최대 3개, 공개 책이 있는 다른 사용자의 서재 1곳, active 공개·승인 동아리 1곳을 보여줌
- 짹은 기존 `JjaekPolicy::Scope`에 개인 영역·전체 공개·삭제/숨김 아님·원본 조건을 더해 선정함. 책 첨부 관계로 후보를 나누며 여러 책에 연결된 짹을 중복 조회하지 않음. 두 사람 전용 프로필 대화는 제외하고 작성자의 책장 공개 여부를 후보 조건으로 쓰지 않음
- 추천 서재의 수량과 표지는 전체 공개 책장 항목만 사용함. 동아리는 기존 `GroupPolicy::Scope`와 active·유형·운영 상태를 함께 확인하고 미가입 동아리를 우선함. 동아리 게시물은 기존 읽기 권한과 `JjaekPolicy::GroupContentScope`를 통과한 최근 열람 가능 글 최대 3개를 표시하며 승인 동아리 비회원에게는 가입 승인 안내만 표시함
- 네 영역은 후보가 없을 때 각각 빈 상태를 표시하며 기존 책·짹·프로필·동아리 상세로 연결됨. 상단에 한국 시간 기준 발행 날짜를 표시하고 날짜·콘텐츠 ID에 따른 일일 순서로 추천함. 새 짹은 다음 날부터 후보에 포함하며 숨김·삭제·권한 변경은 매 요청 반영함. 개인·동아리 미리보기는 첨부 순서대로 최대 3권과 책 상세 링크를 표시하고 나머지는 외 N권으로 요약함

### 1. 홈 (/)

- `JjaekPolicy::FeedScope` 기반 Jjaek 피드와 `BookActivityPolicy::FeedScope` 기반 BookActivity 피드를 합성
- 내 Jjaek, 소식받는 사용자의 공개 Jjaek, 소식받는 accepted 책친구의 책친구 공개 Jjaek,
  현재 사용자가 작성하거나 대상인 두 사람 전용 profile-context Jjaek이 함께 섞일 수 있음
- `JjaekPolicy::FeedScope#feed_records`는 현재 `group_id`가 없는 개인 Jjaek만 반환하므로 Group Jjaek은 홈 피드에서 제외됨
- 홈과 동아리 활동 피드 경계는 `docs/specs/group_activity_feed.md`를 따르며, 가입한 동아리의 통합 활동 피드는 `/groups`에서 제공함
- BookActivity는 현재 사용자와 소식받는 accepted 책친구의 활동만 함께 섞임
- follow-only / stranger의 BookActivity는 홈 피드에 노출하지 않음
- Jjaek과 BookActivity는 `FeedPage`로 소스별 최대 21개를 조회해 20개씩 합성하며 `created_at DESC, 타입(Jjaek 우선) DESC, id DESC`로 정렬함

- 홈은 기존 일반 짹 작성 폼과 피드 순서로 표시하며, 상단 소개 카드와 카드 내부 책 검색·서재 바로가기는 제공하지 않는다. 홈·프로필·동아리·책 상세의 피드 목록은 최대 768px의 가운데 정렬을 공유한다

관련 코드:
- controller: app/controllers/homes_controller.rb
- view: app/views/homes/show.html.erb

---

### 2. 책 화면 (/books/:id)

- 책 타이틀 카드는 max-w-4xl(896px)을 사용하며 표지, 제목, 저자·역자·출판사·출간일과 외부 링크를 표시한다. 누락된 서지 행은 생략한다. ISBN과 소개는 외부 검색에서 아직 저장되지 않은 책의 미리보기에서만 기존 방식으로 표시한다. 메타데이터 저장·식별은 기존 흐름을 사용한다
- 등록된 책은 아래에 `나의 독서`와 `책짹` 탭을 제공한다. `BookShowContext`가 명시적 선택과 진입 문맥, 폼 실패를 반영하고 `book-detail` Stimulus가 현재 URL과 패널을 갱신한다. 나의 독서는 책장·상태·스티커·노트, 책짹은 작성 버튼·첨부 짹 목록·`책친구의 독서 활동`을 제공한다
- 책 상세 목록은 `Book#attached_jjaeks`에 개인 `BookScope` 또는 명시적인 동아리 문맥의 `GroupContentScope`를 적용한다. 서재 등록 여부로 읽기·작성 권한을 바꾸지 않으며 여러 권 첨부 시 각 책에 같은 짹이 한 번씩 표시된다
- `books/:id`의 첨부 짹 목록에는 ReJjaek을 직접 포함하지 않는다
- 원본 짹 카드의 다시짹 횟수는 유지한다
- ReJjaek 목록 조회 기준은 `docs/specs/requotes_mvp.md`를 본다
- 서재 미등록 책과 외부 검색 책 미리보기에도 현재 Pundit 작성 권한 안에서 통합 짹 폼을 제공한다. 현재 책 1권을 기본 첨부하며 제거·다른 책 추가로 0~5권을 선택한다
- 현재 사용자의 `BookshelfEntry`가 있을 때만 상태/스티커 편집 컨텍스트가 열림
- 개인 [독서 노트](../specs/book_notes.md)는 `UserBook`에 연결된다. 책 상세와 본인 서재에서 페이지 단위로 조회하며, 읽기 화면과 변경 요청에는 `BookNotePolicy`를 적용한다.
- 독서 노트 이미지 API는 `BookNoteImage`로 소유권·임시 상태·용량을 추적하며, `BookNoteImagePolicy`와 기존 비공개 스트리밍을 사용한다. 본문은 최대 800px Variant를, 갤러리와 Trix는 최대 1600px 최적화 원본을 요청한다. 두 파일은 운영 `oci_photos`에 저장하고 정기 Job에서 함께 회수한다. Trix는 이 API로 업로드하고 `BookNote#update_content`가 본문 식별자 검증과 이미지 연결을 같은 트랜잭션에서 처리한다.
- 노트 수정 모달은 콘텐츠 ID로 Web Lock을 요청한다. 수정 요청은 사용자 → 노트 행 잠금 안에서 폼의 `edit_version`을 비교하고, 제목·Action Text 변경과 이미지 연결을 같은 저장 트랜잭션에서 처리한다. 버전 충돌은 공통 alert와 함께 최신 노트 상세로 303 응답을 보내며 모달을 종료한다.
- 미등록 책은 탭 없이 타이틀 카드 아래에서 등록 모달과 인가된 짹 작성 버튼을 제공한다. 짹 버튼은 등록 여부와 무관하게 공통 인라인 폼을 펼치며, 접기와 탭 전환에서 폼 DOM을 유지한다. 검증 실패 응답은 열린 폼을 렌더링한다
- 독서 활동 모달은 기존 reading_state 폼에서 상태 3종·상태 없음·스티커 선택과 전체 해제를 한 번의 PATCH로 저장한다. `UserBook` 잠금·transaction 안에서 상태·스티커·BookActivity를 함께 저장한다. HTML 실패 응답은 제출값과 오류를 복원해 독서 활동 모달만 다시 열고, JSON 실패 응답은 현재 저장값과 오류를 반환한다
- 단일 첨부 개인·동아리 짹의 현재 독서 정보는 `BookshelfEntryPolicy::ReadingStateScope`로 허용된 배치와 그 `UserBook`·스티커를 controller에서 일괄 조회해 표시한다. 본인 또는 accepted 책친구이면서 현재 책장에 접근할 수 있어야 하며, 타인의 private 책장 정보는 표시하지 않는다
- 책 상세 작성은 공통 인라인 폼과 `selected_books[]`를 사용한다. 본문 200자·공개 범위·첨부 순서와 검증 실패 입력을 보존하며, 동아리 게시 대상은 기존 경로와 서버 인가로 결정한다. 구형 게시 위치 selector·`book-posting` Stimulus·book_id 게시 입력은 사용하지 않는다
- `prepare_book_show_form_context`가 개인/동아리 Pundit 작성 가능 여부를 준비한다. 책 문맥은 `book_context_id/token`으로 유지하며 현재 책을 실제 첨부해 저장하면 해당 책으로, 제거하고 저장하면 홈으로 이동한다. 공유·다시짹은 기존 별도 경로를 유지한다
- 담긴 책장 이름은 기존 색상의 `user_library_path(current_user, bookshelf_id:)` 링크다. `책장 관리` 버튼으로 이동과 꺼내기 모달을 열며, 책장이 여러 개면 `.ui-choice`에서 현재 책장을 기본 선택한다. 배치 제거 후 현재 책 상세에 등록 버튼을 표시하고 본인의 기존 노트 읽기 링크를 유지한다
- 서재에 담기·책장 이동·독서 활동 모달은 각각 고유 ID와 book-modal Stimulus 범위를 사용한다. 닫기·Escape·포커스 복귀·모바일 내부 스크롤·body scroll lock·Turbo cache 닫기를 유지한다
- `책친구의 독서 활동`은 `BookActivityPolicy::BookFriendScope`로 현재 accepted 관계와 public/book_friends 책장에 연결된 해당 책의 BookActivity를 조회해 `created_at DESC, id DESC` 순으로 최근 3건 표시한다. 상태·스티커 변경을 포함하며 홈의 소식받기 조건은 적용하지 않고 본인 활동은 제외한다. 첨부 짹은 `이 책의 책짹` 목록에 표시한다

관련 코드:
- controller: app/controllers/books_controller.rb (show)
- view:
  - app/views/books/show.html.erb
  - app/views/books/_book_header.html.erb
  - app/views/books/_bookshelf_panel.html.erb
  - app/views/books/_timeline.html.erb
  - app/views/books/_jjaek_form_panel.html.erb

---

### 3. 프로필 화면 (/users/:id)

- 관계에 따라 다른 데이터 노출
- 프로필은 항상 공개 요약 화면으로 해석한다
- navbar의 현재 사용자 avatar·이름은 자기 프로필로 연결되고, 자기 프로필 상단에서 책친구·설정 화면으로 이동한다. 타인 프로필 상단에는 이 계정 action을 표시하지 않는다
- 내 글 모아보기는 현재 읽을 수 있는 자기 짹·다시짹·댓글을 조회한다. 자기 프로필에서는 개인 공간, 동아리 상세에서는 해당 동아리의 기록을 표시한다 ([내 글 모아보기](../specs/my_content_history.md)).
- accepted 책친구의 타인 프로필에서만 profile-context Jjaek을 작성할 수 있고, 자기 프로필의 일반 Jjaek 작성은 홈(`/`)에서 시작함
- 타인 프로필 짹은 저장 visibility와 무관하게 작성자·대상자만 읽고 현재 책친구·Follow 관계가 없어도 과거 대화에 접근함.
  두 당사자의 프로필에는 보낸 짹·받은 짹을 함께 표시하며 작성·수정 폼에는 공개 범위 선택 대신 두 사람 전용 안내를 표시함
  피드·프로필·상세의 카드 헤더에는 두 사람의 썸네일과 프로필 링크를, 시각 옆에는 자물쇠와 열람자 기준 상대방 이름을 표시함.
- 로그인 사용자는 프로필의 최근 활동 섹션을 볼 수 있다
- stranger / follow-only는 프로필에서 `public` 책 목록을 flat summary 형태로 볼 수 있다
- self / accepted book_friend는 프로필에서 접근 가능한 책 목록 요약을 볼 수 있다
- `BookshelfEntryPolicy::ProfileScope`에는 global admin 전체 조회 예외가 없으며 타인의 private 책장은 프로필 요약에 표시하지 않는다
- 프로필 책 목록 요약은 현재 조회 순서를 유지한 채 4권씩 2열·2행 carousel page로 표시한다. 스티커는 실제 너비에 맞춰 최대 6개를 표시하고 공간이 부족할 때만 정확한 숨김 개수와 이름을 `+N`으로 제공한다. 전체 서재 화면의 책장·정렬·관리 흐름은 그대로 둔다
- 프로필에서는 누구에게도 책장 탭, 책장 정렬 UI, 책장 관리 UI, 책 이동 UI를 보여주지 않는다
- stranger / follow-only는 Library 링크를 볼 수 없다
- self / accepted book_friend는 프로필에서 Library 링크를 볼 수 있다
- 최근 활동 섹션은 profile owner가 작성하거나 받은 visible Jjaek과 visible BookActivity를 함께 보여준다
- 실제 Jjaek 노출 범위는 기존 profile Jjaek 정책을 따른다
- BookActivity 노출 범위는 `self / accepted book_friend` 기준이며 global admin 프로필 조회 예외는 없다
- stranger / follow-only 사용자는 프로필 최근 활동에서 BookActivity를 볼 수 없다
- 홈 피드는 현재 사용자와 소식받는 accepted book_friend의 BookActivity를 Jjaek과 함께 합성한다
- 책장 탭, 책장 관리, 책 이동, 책 목록 정렬은 Library Screen에서만 제공한다
- 상세 권한 규칙은 `docs/architecture/authorization.md`를 본다

관련 코드:
- controller: app/controllers/users_controller.rb (show)
- context 준비:
  - `ProfileContext#prepare_profile_context`: 정상 조회와 작성 실패 재렌더링의 표시 데이터 준비를 공유
  - `UsersController#prepare_profile_jjaek_form`: 정상 조회에서만 새 폼 생성. 작성 실패 시에는 기존 입력과 오류를 보존
- view:
  - app/views/users/show.html.erb
  - app/views/users/_profile_header.html.erb
  - app/views/users/_profile_jjaek_form.html.erb
  - app/views/users/_profile_public_books.html.erb
  - app/views/users/_activity_section.html.erb

---

### 4. 서재 화면 (/users/:user_id/library)

- 사용자별 전체 서재 화면
- Library는 새 DB 모델이 아니라 화면/라우팅 개념이다
- 책장과 배치는 `Bookshelf`와 `BookshelfEntry`, 독서 상태·스티커·노트는 `UserBook`과 연결된 기록을 사용한다
- self / accepted book_friend만 접근할 수 있다
- global admin 자격 자체로는 접근할 수 없으며 타인의 private 책장도 볼 수 없다
- stranger / follow-only가 접근하면 프로필 화면으로 redirect된다
- 접근 가능한 책장 탭, 선택된 책장 책 목록, 일반 책장 생성/수정/삭제, 색상, 순서 변경, 책 목록 정렬을 제공한다
- 책장 순서 변경과 내 동아리 관리 모달은 공통 CSS로 위·아래 버튼의 표시를 제어한다. 768px 이상에서 마우스 입력, 드래그 준비, 터치 미감지가 모두 확인될 때만 숨기며 키보드 포커스가 들어오면 다시 표시한다
- 서재 타이틀 카드는 아바타와 서재 제목을 표시한다. 책장별 집계는 기존 policy scope를 따른다
- 관리 기능은 self에게만 제공한다
- 기본 Library는 선택된 책장의 표지만 하나의 CSS Grid에 표시하고, 그리드의 각 줄 아래에 CSS 받침대를 그린다
- 기본 Library의 책장 전환 UI는 선택 책장을 바꾸는 탐색만 담당한다
- 기본 Library의 작은 화면에서는 `details` 기반 책장 선택기가 현재 책장의 이름·책 수·색상을 보여 준다. 펼치면 PC 탭의 색상 스타일을 재사용하는 링크로 현재 정렬을 유지하며 책장을 바꿀 수 있다
- 기본 Library의 중간/큰 화면에서는 기존 책장 탭을 표시한다
- 책 상세의 `나의 독서 → 책장 관리` 모달은 책장이 여러 개일 때 현재 책장을 기본 선택한 `.ui-choice` 라디오로 이동 대상을 받는다. [책 상세 이동 UI](../specs/bookshelf_ui.md#book-상세-라디오-배지-모달-기반-책-이동)
- 본인 서재의 기본 책 정렬은 `manual`, 타인 서재의 기본값은 `recent`다. [책 카드 정렬](../specs/bookshelf_ui.md#책-카드-정렬)
- 일반 책장 전체 순서는 모달의 `저장`으로 `PATCH /bookshelves/reorder`에 제출해 `Bookshelf.position`에 반영한다. [일반 책장 순서 변경 UI](../specs/bookshelf_ui.md#일반-책장-순서-변경-ui)
- 책장 안 책 순서는 본인의 `sort=manual` 목록에서 바꿀 수 있으며, 각 조작을 `PATCH /bookshelf_entries/reorder`로 즉시 저장해 `BookshelfEntry.position`에 반영한다. [책장 안 책 순서 변경](../specs/bookshelf_ui.md#책장-안-책-순서-변경)
- 표지를 클릭하면 `book-modal`이 제목·저자·출판사와 허용된 `UserBook`의 상태·스티커를 담은 정보 카드를 연다. 상세 버튼은 본인 책의 `나의 독서` 탭과 기존 편집 흐름으로 연결한다
- Library UX는 책장 tab/index를 사전 index 또는 바인더 tab처럼 보이게 하고, 선택된 책장과 책 목록 영역을 `Bookshelf.color_key` 기반 accent로 약하게 연결한다
- 책장 tab/index는 horizontal scroll로 탐색하며, 실제 overflow가 있을 때만 좌우 버튼을 표시하고 양 끝에서는 해당 방향을 비활성화한다. overflow가 없으면 버튼용 여백도 남기지 않으며, 탭·화면 크기 변경과 Turbo 재연결 시 상태를 갱신하고 선택된 tab을 자동으로 화면 안에 보이게 한다
- 기본 Library는 선택된 탭 색상의 얇은 외곽선과 은은한 그림자로 색상 헤더와 나무 서가를 감싼다. 헤더는 `bookshelf_header_class`와 `bookshelf_visibility_badge`를 재사용해 왼쪽에 책장 이름과 기존 집계의 책 수, 그 아래 공개 범위 배지를 표시한다. 기본 Library는 오른쪽에 정렬을 표시한다
- 새 책장 생성은 `책장 관리` 메뉴에서, 일반 책장 편집은 선택한 책장 헤더의 `설정`에서 공통 `bookshelf-management-modal`을 연다. [서재 관리 UI](../specs/bookshelf_ui.md#library-관리-ui-분리)
- 책장 생성·설정 모달의 공개 범위는 짹 작성 폼과 같은 아이콘·선택 스타일의 라디오 카드로 표시하고, 검증 실패 응답은 제출된 선택을 다시 표시한다
- 본인 서재는 `/`로 구분한 `책장 / 독서 노트` 텍스트 링크를 제공하고 `library_tab`으로 선택한 목록을 렌더링한다. 서재와 책 상세는 노트 제목·본문 미리보기·작성 시각을 표시하는 공통 노트 카드를 사용한다. 서재 카드 하단에는 책 정보도 표시한다
- 책장 화면 상단에서 탐색과 `책 찾기`·`책장 관리`를 좌우로 배치하며 좁은 폭에서는 줄바꿈한다. [서재 탭과 관리 진입점](../specs/library_screen.md#서재-탭)
- 기본 책장 “내 책장”은 삭제할 수 없다
- 일반 책장은 비어 있을 때만 삭제할 수 있고, 책이 들어 있는 책장은 삭제 버튼 대신 안내 문구를 보여준다
- `BookshelvesController#destroy`는 책 담기·이동과 같은 `with_active_user_lock` 안에서 책장을 조회하고 권한·기본 여부·빈 상태를 확인한 뒤 삭제한다. 성공 안내는 트랜잭션이 끝난 뒤 반환한다

### 4-1. 책장 정리와 선택 정리 (/users/:user_id/library/transfer)

- owner만 접근할 수 있다
- 서재 상단의 두 진입점은 현재 책장 ID를 전달한다. 두 작업은 서재에서 각각 열고 같은 책장의 서재로 돌아간다. 일반 서재에 책장이 두 개 미만이면 `책장 정리`는 서재로 돌아가며, `선택 정리`는 책장 하나에서도 열린다
- 작은 화면은 md 미만, 중간 화면은 md 이상 lg 미만, 큰 화면은 lg 이상으로 나눈다
- PC `책장 정리`에서는 위쪽에 출발 책장, 아래쪽에 이동 대상 책장을 표시하고 두 목록을 하나의 SortableJS group으로 연결한다
- 기본 Library와 PC `책장 정리`는 공통 책장 헤더와 같은 외곽선·그림자, 서가형 표지와 정보 카드를 사용한다. 이동 화면의 대상 헤더는 책장 끝에 추가하는 드롭 영역이다
- 중간/큰 화면에서는 source / target 책장 선택 UI를 각각 제공한다
- source와 target은 항상 달라야 하며, 중복되면 `changed=source|target` 기준으로 사용자가 바꾼 쪽은 유지하고 반대쪽을 다음 책장으로 순환 보정한다
- 다음 책장은 책장 정렬 순서 기준으로 순환하며, 마지막 책장 다음은 첫 책장이다
- 중간/큰 화면에서는 양쪽 목록 사이에서 Drag and Drop 이동할 수 있다. 드래그의 실제 출발 ID와 복귀용 패널 조합을 별도로 보낸다
- target list 안에 drop하면 `PATCH /bookshelf_entries/:id/move`에 `before_entry_id`를 함께 보내 해당 위치에 삽입한다
- target header에 drop하면 `before_entry_id` 없이 target 책장 끝에 append한다
- 모바일에서 데스크톱 `책장 정리` 화면을 열면 출발 책장의 서재로 돌아간다. 모바일에서는 서재에서 `선택 정리`에 진입한다
- `선택 정리`는 `mode=organize`에서 현재 책장 하나를 선택 상태로 표시한다. 표지나 체크박스로 고른 책은 기존 대화 상자에서 `PATCH /bookshelf_entries/bulk_move`로 이동하거나 `DELETE /bookshelf_entries/bulk_destroy`로 꺼낸다. 책장 탭·드롭다운 전환 시 선택을 비우며, 종료하면 현재 책장의 일반 서재로 돌아간다
- 모바일의 책장 간 이동은 `선택 정리`에서 일괄 처리하며 완료 후 현재 책장을 다시 연다
- bulk move는 선택된 entry id 순서를 보존하며, 대상 책장 끝에 append한다
- 단일·일괄 이동은 사용자 행 잠금 안에서 요청의 출발 책장과 현재 배치를 검증한다. 일괄 이동은 선택 전체를 검증한 뒤 처리하며 동일 책장 이동은 no-op이다
- 기본 Library와 관리 화면에서 소유자는 책 정보 카드에서 단일 꺼내기를 확인할 수 있다. 기존 `DELETE /bookshelf_entries/:id`가 표시된 책장을 검증하고 배치만 제거한다. 일괄 꺼내기 서버는 선택한 항목이 모두 본인 출발 책장에 남아 있는지 검증한 뒤 한 트랜잭션에서 처리한다
- 단일 이동·꺼내기 후에는 transfer 화면의 UI source / target 조합을 유지한다. 일괄 조작 및 카드 꺼내기 폼에서 응답을 확인할 수 없으면 알림 후 서버 상태를 다시 읽는다
- 같은 책장 안 reorder는 `PATCH /bookshelf_entries/reorder`에서 사용자 행 잠금 안에 변경 전 순서와 변경 후 구성원 전체를 확인한다. 비동기 상태 충돌은 JSON 오류를 표시한 뒤 새로고침하고, 책 상세·일괄 이동의 상태 충돌은 공통 flash와 303으로 전달한다
- 프로필 요약 카드와 Library·transfer 정보 카드는 공통 `bookshelf_entries/card_information` partial에서 제목, 저자·출판사, 상태·스티커를 표시한다. Library·transfer 정보 카드에는 공통 표지 partial도 표시하며 제목과 메타정보의 줄바꿈을 허용한다. 프로필은 제목과 메타정보를 한 줄씩 유지한다
- 프로필·Library·transfer는 공통 sticker-overflow Stimulus가 실제 영역·아이콘·요약 배지 너비를 측정해 최대 6개 아이콘을 한 줄로 표시한다. 공간이 부족할 때만 정확한 숨김 개수와 이름을 `+N`의 title·aria-label로 제공하고, ResizeObserver로 창 크기·carousel 표시 변경에 대응한다. 독서 정보가 없어도 목록 카드의 두 줄 공간은 유지한다

관련 코드:
- controller: app/controllers/users/libraries_controller.rb
- view: app/views/users/libraries/show.html.erb
  - app/views/users/libraries/transfer.html.erb
  - app/views/users/_bookshelf_section.html.erb
  - app/views/users/libraries/_transfer_bookshelf_panel.html.erb
  - app/views/bookshelf_entries/_shelf_bookshelf_entry.html.erb
  - app/views/bookshelf_entries/_card_information.html.erb

---

### 5. 관계 화면 (/account/relationships)

- 책친구(기본)·받은 신청·보낸 신청·소식받는 중·내 소식 구독자 5개 탭과 전체 인원수 COUNT를 표시하며 모바일 탭은 가로 스크롤함
- `RelationshipsQuery`가 현재 사용자 관계에 한정한 SQL scope와 COUNT를 사용하고, 선택한 탭만 사용자 이름 검색(handle 제외)·24건 limit/offset·avatar preload를 수행함. 책친구 ID는 SQL subquery로 조회함. 일반 통합 검색의 handle 검색은 유지함
- 사용자 관계는 이름·ID ASC, 신청은 생성 시각·ID DESC로 정렬함. 검색·탭 전환 시 첫 페이지로 이동하고 탭 전환은 검색어를 유지함. 잘못된 탭/페이지는 정규화하고 페이지 상한을 보정함
- 간결한 아바타·이름·handle 카드 그리드는 768px 미만 1열, 이상 최대 2열임. 기존 관계별 row partial과 공통 pagination partial을 재사용하며 24건 정책은 이 화면에만 적용함
- `RelationshipManagement`를 관계 조회·mutation controller에서 공유함. 관계 변경은 `tab`·`q`·`page`를 보존하고 Turbo에서 `relationships-panel`과 flash를 교체함. HTML 및 마지막 페이지 소멸 시 Turbo는 유효한 페이지로 303 redirect함. 과거 관계별 section 교체 template은 제거함

관련 코드:
- controller: app/controllers/relationships_controller.rb
- view: app/views/relationships/index.html.erb

---

### 5-1. 동아리 화면 (/groups)

- 로그인 사용자가 공개·승인·비공개 동아리를 만들 수 있고 공개·승인 동아리를 발견할 수 있음
- `/groups`는 타이틀 → 내 동아리 → 최근 동아리 소식의 단일 열 구조임. 카드 padding과 배지 간격을 줄이고 관리자·회원 정보를 하단 한 줄에 배치하며 별도 역할 라벨은 접근성 label로 제공함. 종류·현재 운영 상태·회원 상태 badge, 동아리·프로필 링크와 가입 승인 대기 안내를 유지함. 최근 동아리 소식은 기존 피드 partial·조회·정렬·무한 스크롤·액션을 그대로 사용함
- 현재 회원인 내 동아리 카드는 관리자 아바타·이름과 활성 일반 회원 아바타 최대 3개·전체 일반 회원 수를 표시하며 각 아바타는 프로필로 연결함. `GroupListContext#prepare_group_card_members`가 현재 목록의 Group별로 관리자·pending·invited를 제외하고 window count와 가입 시각·ID 순위를 함께 조회함. 순위 3위까지의 membership과 사용자·avatar만 일괄 preload하고 count·preview를 partial local로 전달해 카드별 추가 쿼리를 방지함. 상세 화면의 최대 5명 미리보기는 유지함
- 내 동아리의 개인 순서는 nullable `GroupMembership.position`으로 보존함. `GroupMembership.displayed_for`가 기존 `GroupPolicy::MembershipScope` 안에서 본인의 현재 active membership을 position 오름차순·NULL 마지막·동아리 최신 생성순으로 조회함. `GroupsController#index`의 일괄 조회와 전체 순서를 유지하고, 하나의 그리드에서 `group_carousel_controller.js`가 `matchMedia`로 모바일 1개·md 2개·lg 3개씩 표시함. 서버 HTML의 초기 표시는 PC 기준 3개이며 너비 변경 시 현재 카드·포커스를 보존하고 페이지 수·탐색 컨트롤을 갱신함. 0·1개에는 캐러셀을 만들지 않고 한 페이지면 컨트롤을 숨김
- “내 동아리 관리” 모달은 `GET /groups/membership_order`로 최신 목록을 불러옴. `group_membership_sort_controller.js`가 순서·제외·복원을 초안으로 관리하고 동일 경로의 PATCH 한 번으로 제출함. `Groups::MembershipOrder`는 User → Group → membership 순서로 잠근 뒤 기준 상태와 권한을 검증하고 제외·복원과 기존 `GroupMembership.reorder_for!`의 순서 저장을 하나의 transaction으로 처리함. 실패 시 현재 목록과 오류를 HTTP 422로 표시하고, 성공하면 `GroupListContext`와 기존 내 동아리 partial로 화면 목록을 갱신함
- 서버 초기 초안과 Stimulus의 `rankedCurrent`는 제외된 현재 membership을 포함한 전체 순서를 `membership_ids`로 전달함. `excluded_group_ids`는 표시 여부를 관리함. position 재부여와 수동·자동 복귀의 세부 기준은 [동아리 명세](../specs/groups_mvp.md#전체-순서-저장과-자동-복귀)를 따름
- 일반 `/groups/:id`와 `/admin/groups/:id`의 타이틀은 이름·종류 badge·현재 상태 badge 아래에 관리자 avatar와 최대 5명의 active 일반 회원 avatar, 관리자 제외 일반 회원 수를 표시함. 관리자와 회원 preview avatar는 두 화면 모두 일반 사용자 프로필로 연결함. admin 상세의 회원 현황도 active 참여 인원에서 관리자를 제외하며, 생성 시각은 타이틀에서 표시하지 않음
- 일반 회원의 새 동아리는 승인 대기로 생성되며 시스템 관리자 승인 후 active로 운영됨. 시스템 관리자는 동아리 개설·회원 가입·초대·관리자 이전 대상이 될 수 없으며 보존된 겸임 정보로 회원·동아리 관리자 권한을 행사할 수 없음
- 신규 신청은 일반 소개와 별도의 개설 목적을 제출하고 global admin 승인 목록에서 확인함
- active 동아리 관리자는 동아리를 inactive로 운영 종료하거나 재활성화 승인을 요청할 수 있음
- 운영 종료와 재활성화 요청은 동아리 관리 화면에서 전용 Action page로 진입해 확인·입력 후 수행함
- 운영 종료·재운영 요청·관리자 이전·승인·운영 정지·복구 Action page는 동아리 이름·종류·현재 상태·`group_admin`을 공통 context로 표시함. 현재 상태는 운영 정지와 재운영 승인 대기를 반영하는 공용 badge를 사용하고, 종료 시각·종료 사유 및 운영 이력은 과거 기록으로 별도 표시함
- Group 상세는 동아리 소식 피드와 사용자의 참여 상태를 표시한다. 읽기 권한이 있으면 타이틀 카드의 공지사항 버튼에서 별도 목록으로 연결한다. 소식 영역에서 진입하는 내가 쓴 글 모아보기 페이지의 타이틀 카드에는 현재 작성자의 프로필 썸네일과 이름을 표시한다.
- `/groups/:id/manage`는 현재 동아리 관리자를 기존 공지 관리로 안내하며 공지 관리가 불가능한 운영 상태에서는 회원 관리로 안내한다. 기존 관리 페이지들은 동아리 이름과 공통 내비게이션을 표시한다. `/groups/:id/members`는 동아리 관리자의 회원 관리와 global admin의 회원 조사 화면으로 사용한다.
- 관리자 동아리 상세·활동·회원 조사는 대표 썸네일, 대표 색상 띠, 상태·유형, 관리자 프로필 및 활성 회원 수가 있는 공통 타이틀 카드를 사용한다. 관리자 회원 조사는 기존 `context=admin`과 시스템 관리자 권한을 함께 확인하고 현재 화면에 맞춰 이동 링크를 표시한다.
- `/groups/:id/edit`는 동아리 정보와 꾸미기 아래 운영 이력·관리자 인계·운영 종료를 순서대로 표시함. 회원 관리는 현재 관리자 행을 맨 위에 두고 일반 회원의 관리 조치를 제공함.
- B04는 `Group`의 독립 `profile_image`·`cover_image`와 nullable `brand_color`를 추가함.
  기존 관리 화면에서 이미지를 업로드·교체·삭제하고 8색 키를 선택하며, 미설정 색은 ID 기반으로 결정함.
  사용자 설정과 같은 카드 스타일로 제목/상태·동아리 정보·동아리 꾸미기를 구분하고 정보·꾸미기는 독립 폼으로 저장함.
  각 폼은 기존 Group PATCH에 해당 필드만 제출하고 실패한 폼에 오류를 표시함. 승인 대기의 개설 목적 수정은 별도 폼으로 보존함.
  사용자 아바타는 저장 이미지의 X로 기존 DELETE 즉시 삭제를 수행하고, 새 파일 미리보기의 X는 선택만 취소함.
  운영 종료·운영 이력은 별도 영역을 유지하며 관리·순서 편집의 저장/취소는 공통 primary/secondary 버튼을 사용함.
  동아리 꾸미기 영역의 `group-image-preview`가 파일 선택 즉시 미리보기·선택 취소와 저장된 이미지의
  삭제 예정/취소를 처리함. X는 작은 원형 표시와 44px 터치·키보드 영역을 사용하며 실제 삭제는 제출 성공 시 수행함.
  선택 변경·해제·Turbo cache에서 Object URL을 회수하고 교체 선택은 삭제 표시를 해제함.
  일반·제한 상세에 상단 배너와 좌측 대표 이미지, 현재·과거 목록과 접근 가능한 검색·발견에 작은 대표 썸네일을 제공함.
  비공개 이름 전용 검색과 초대의 기존 정보 범위를 유지함.
  순서 편집은 현재·제외·과거 항목에 48px 대표 이미지를 표시하되 과거 동아리는 기존 Group scope와의
  교집합에만 첨부를 preload하고 접근 불가 시 URL 없이 기본 아이콘을 표시함.
  다시짹 목적지 선택은 기존 허용 목록·라디오·강조·공개 안내를 유지하면서 48px 대표 이미지·유형 배지·색상 띠를 사용하며,
  선택지의 대표 첨부를 일괄 preload함. 저장·정렬·게시 권한과 인증 이미지 제공 경로는 유지함.
  `/groups`의 현재·과거 동아리 카드, 최근 소식, 배너 유무와 관계없이 동아리 상세 타이틀 카드와 상세 피드에 공통 `groups/color_stripe`의 4px 띠를 표시함.
  과거 카드 조회에 `brand_color`를 포함하고 다시짹도 자신의 목적지 동아리를 사용함.
  인용 원문·홈·검색·개인 프로필·단건 짹 상세에는 띠를 추가하지 않음.
  `GroupImageChanges`가 5MiB JPEG/PNG/WebP를 검증·축소 WebP로 저장하고 Group 잠금 안의 첨부 변경을 처리함.
  `GroupImagesController`는 기존 Group 상세 권한 또는 정리 권한과 이미지의 부모·종류를 매 요청 검사해 고정 Variant만 private/no-store로 중계함.
  운영의 신규 동아리 원본과 Variant는 비공개 `checkjjaek-group-images` 버킷(`oci_group_images`)에 저장하고, 기존 Blob은 기록된 서비스에서 조회·정리함.
  libvips 잠금을 재사용하며 원본·공개 URL은 제공하지 않음.
  교체·삭제 파일은 `PurgeGroupImageJob`, 중단된 staging은 `CleanupGroupImagesJob`이 정리함.
  상세 계약과 검증 기준은 `docs/specs/group_profile_branding_b04.md`를 따름.
- global admin 운영 관리에는 User·Group monitoring inventory가 있으며, 고밀도 표에서 검색·기본 상태/역할/종류 필터·허용된 정렬·30/50/100건 선택 페이지네이션(기본 30건)을 조합할 수 있음. User 콘텐츠는 통합 테이블 항목으로, Group 콘텐츠는 전체 보기에서 스레드, 유형별 보기에서 개별 짹·댓글을 단위로 조회함. 상세 정책은 `docs/specs/moderation_mvp.md`를 따름. Group은 lifecycle 상태, 재활성화 대기와 platform 운영 정지를 하나의 현재 상태 필터로 제공하며 운영 정지가 다른 lifecycle 표시보다 우선함. 가입·생성 기간 필터는 아직 없음
- 관리자 교실 목록은 데스크톱 표와 모바일 카드에서 기본 썸네일, 교실 이름·현재 상태·담당 교사·신청 시각과 상세 링크를 표시함. 이름 검색, 상태 필터, 최근·오래된 생성순·이름순 정렬과 30·50·100건 보기를 조합함. 현재 페이지의 활성 학생 수와 최근 공개 짹·댓글의 유형 및 시각을 교실별로 집계하며 학생 명단은 기존 조회 권한이 있을 때 링크를 표시함.
- 관리자 교실 상세와 관리자 학생 명단은 교사 프로필·활성 학생 수·상태 및 현재 화면에 맞는 링크를 공통 타이틀 카드로 표시함. 명단에는 기존 권한이 허용하는 인증 정보 도구를 별도 영역에 표시하고, 상세의 종료 시각은 운영 관리에 표시함. 동아리·교실 설정과 관리자 상세는 최신순 공통 운영 이력 카드를 사용함. 같은 시각의 동아리 이력은 제재 기록을 우선하고 같은 종류에서는 ID 내림차순으로, 교실 이력은 ID 내림차순으로 정렬함. 교실의 운영 정지·복구 카드는 발생 원인과 관계없이 노란색으로 표시하며 자동 조치의 원인은 행위 제목 아래에 표시함.
- 관리자 교실 운영 정지·복구는 전용 확인 화면과 `Admin::ClassroomOperationModerationsController`를 사용함. 사유를 입력해 `Classrooms::ChangeLifecycle`로 처리하고, 복구 화면에서는 현재 정지 이력 항목을 재사용함. 관리자 승인·거절은 기존 `Admin::ClassroomOperationsController`에서 처리함.
- User 상세는 계정 lifecycle, 관리 중이거나 참여한 Group, 교사 등록 정보를 표시하고 인증 비밀정보는 노출하지 않음. 상세와 활동은 사용자 타이틀 카드를 공유하며 활동 화면의 필터 카드에서 조회 결과 건수를 표시함.
- Group inventory는 `closed_at` 유무로 개설 신청과 재활성화 요청을 구분하고 전용 승인 Action page로 연결함
- 일반 사용자의 신규 `pending_approval`이면서 `closed_at`이 없는 신청은 동시에 1개로 제한함. `GroupsController#create`는 User 행 잠금 아래 검사·생성·event 기록을 수행하며 기존 5회/24시간 rate limit과 global admin 직접 생성 예외를 유지함
- lifecycle 전이는 `GroupLifecycleEvent`에 신청·승인·개설 거절·개설 취소·종료·재활성화·재승인으로 누적되며 목적·종료 사유·거절 사유 snapshot과 처리자·시각을 보존함. 승인/거절은 기존 admin 승인 화면, 일반 취소는 별도 `Groups::ApplicationCancellationsController`에서 Group 행 잠금 아래 처리함
- 재운영 거절은 기존 `Admin::GroupApprovalsController#reject`, 철회는 `Groups::ReactivationRequestsController#withdraw`에서 처리함. `closed_at`이 있는 pending만 대상으로 하고 행 잠금 안에서 policy·상태를 재검사해 `inactive` 복귀와 `reactivation_rejected` / `reactivation_withdrawn` event를 함께 저장함. 종료 metadata·콘텐츠·membership을 보존하며 같은 Group에서 재신청할 수 있음. 철회는 관리 화면의 확인 버튼을 사용하고 재운영 요청 생성도 User → Group 잠금 아래 재검사함
- 신규 개설 거절·취소는 `rejected` / `cancelled` 종료 상태이며 같은 Group의 운영·재승인·재활성화를 차단함. `MembershipScope`의 내 동아리 목록과 일반 활동에서 제외하고, 신청자·global admin은 기존 Group 결과 화면에서 이력을 확인함. 개설 신청 화면은 본인의 최근 종료 신청 10건을 제공함
- 동아리 관리자는 동아리 관리에서 `GroupLifecycleEvent`와 Group 대상 `ModerationAction`을 실제 event 단위의 시간순 운영 이력으로 확인하며 platform 내부 메모는 볼 수 없음
- global admin은 admin 전용 show에서 lifecycle과 platform moderation을 반영한 통합 현재 상태, 목적·사유·내부 메모를 포함한 전체 운영 이력과 내부 콘텐츠를 조사함. 목록 query parameter를 보존한 돌아가기 경로도 제공함
- pending/inactive 동아리는 일반 발견과 새 가입·초대·글·댓글 작성에서 제외됨
- inactive 동아리의 기존 active member는 과거 내부 콘텐츠를 읽을 수 있음
- 단일 동아리 관리자는 내부적으로 `Group.group_admin_id`로 표현하며 항상 active membership을 가짐
- 기존 즉시 이전 경로는 운영 정지 상태가 아닌 active/inactive 동아리의 global admin만 사용함. 권한 해제·부여를 `GroupMembershipEvent`로 함께 기록함.
- [내부 관리자 인계](../specs/account_group_lifecycle.md#내부-관리자-수락-기반-인계-gr-transfer)는 동아리 설정에서 대상 선택·확인 화면으로 진입함. 정상 운영 중인 active 동아리에 한하며 대상은 같은 동아리의 적격 회원으로 조회함. 보낸 대기 요청은 동아리 설정, 받은 대기 요청은 동아리 목록에 표시함. 제출·취소 후 동아리 설정, 수락 후 동아리 상세, 거절 후 동아리 목록으로 이동함. 대상 수락 때 관리자 권한을 변경하며 동아리별 대기 한 건, 관리자 인계 버전, 연결된 감사 사건을 사용함.
- 동아리 설정은 `GroupAdminTransferEvent` 5종을 기존 운영 이력에 합쳐 표시함. 자동 취소 사유는 공개 범주로 변환함. 동아리 설정에 접근 가능한 사용자의 회원 관리 이력에서는 요청 ID가 인계 완료 사건에 연결된 권한 회수·부여 항목만 표시를 생략함. 권한 변경 감사 이벤트는 DB에 보존함.
- global admin의 admin Group inventory에는 종류와 lifecycle 상태에 관계없이 모든 Group이 포함되며 개설 거절·취소 필터도 제공함
- global admin은 public/book_friends/private Jjaek과 접근 관계가 없는 Group Jjaek·Comment도 admin inventory와 단건 상세에서 운영 목적으로 조사할 수 있음
- 특정 User 프로필에서는 global admin에게 해당 작성자의 모든 visibility Jjaek을 표시하지만 일반 Jjaek scope와 홈 feed scope는 넓히지 않음
- 이 운영 조사 권한은 일반 작성·반응 권한을 부여하지 않음
- 이전 관리자는 일반 active member로 남아 기존 탈퇴 경로를 사용할 수 있음
- 공개 동아리는 즉시 가입, 승인 동아리는 pending 요청 후 동아리 관리자 승인 방식
- pending 요청은 요청자 본인이 취소할 수 있음
- active 일반 member는 탈퇴할 수 있고 현재 동아리 관리자는 탈퇴할 수 없음
- 비공개 동아리는 동아리 관리자와 active member가 목록과 기본 상세에서 조회할 수 있음
- 일반 사용자가 비공개 동아리를 생성할 수 있음
- 비공개 동아리 관리자는 대상 사용자 프로필에서 새 `invited` membership으로 초대하거나 기존 pending 초대를 취소하며, 회원 관리 화면에서도 보낸 초대를 취소함. 두 화면 모두 같은 revoke action과 `GroupMembershipPolicy#revoke?`를 사용함
- 초대받은 사용자는 동아리 목록의 별도 초대 영역에서 수락하거나 거절할 수 있음
- `invited` 상태는 동아리 및 내부 콘텐츠 접근 권한을 부여하지 않고, 수락 후 `active`가 되면 권한을 얻음
- 동아리 관리자가 이름과 소개를 수정할 수 있으며 생성 후 동아리 종류 변경은 허용하지 않음
- 동아리 관리자는 회원 관리 화면에서 active 일반 회원을 직접 내보낼 수 있음
- group admin은 운영 정지되지 않은 active 동아리의 일반 active 회원을 별도 `moderation_status`로 새로 활동 정지하거나 기존 정지를 복구할 수 있고, inactive 동아리에서는 기존 활동 정지만 복구할 수 있음. 회원 관리 화면은 현재 정지 상태·공개 사유와 허용된 action 링크를 보여주고, 사유 입력·실행은 `/groups/:group_id/group_memberships/:group_membership_id/activity_suspensions/new` 또는 `activity_restorations/new`의 독립 page에서 처리함
- 활동 정지 membership은 active 상태와 내부 콘텐츠 읽기 권한을 유지함. 해당 동아리에서는 자기 콘텐츠 삭제를 할 수 있고, 짹·댓글 생성·수정과 좋아요 추가·취소를 차단함. User 계정 정지와 서로 자동 전파되지 않음
- 활동 정지는 현재 membership 삭제 시 종료되고 새 membership에 자동 승계되지 않으며 감사 row만 보존함
- `GroupMemberBan`은 active membership에 적용하는 현재 Group/User 이용 제한 상태로 membership을 종료하고 재가입·신청·승인·초대·수락을 차단하며, 해제해도 membership을 자동 복구하지 않음. pending 가입 신청은 승인·거절 심사만 제공함. 회원 관리 화면은 현재 제한 상태·원래 공개 사유와 허용된 action 링크만 표시함. Ban은 삭제 전 `GroupMembership`을 target으로 하는 `/groups/:group_id/group_memberships/:group_membership_id/member_bans/new`에서 `GroupMemberships::MemberBansController`가 처리하고, Unban은 현재 `GroupMemberBan`을 target으로 하는 `/groups/:group_id/group_member_bans/:group_member_ban_id/restorations/new`에서 `GroupMemberBans::RestorationsController`가 처리함. 두 route는 의도적으로 비대칭이며 각 button·GET·POST는 같은 action policy predicate를 사용함
- 새 이용 제한과 기존 제한 해제는 운영 정지되지 않은 active 동아리에서 허용하고, inactive 동아리에서는 기존 이용 제한의 해제만 허용함
- global admin의 Group 운영 정지는 `operation_suspended_at`과 Group 대상 `ModerationAction`으로 lifecycle `inactive`와 구분함. 운영 정지 중 일반 콘텐츠 열람은 현재 회원으로 제한함. 작성자 삭제는 별도 권한을 따르며 새 콘텐츠·membership·회원 moderation·Group 운영 mutation은 복구 전까지 차단함
- Group 개설·자발적 종료·재운영은 `GroupLifecycleEvent`에, platform operation 정지·복구는 `ModerationAction`에 별도로 기록하며 두 기록을 하나의 운영 이력에서 event 단위로 표시함. global admin은 전체 suspend/restore 이력과 내부 메모를 보고, Group admin은 동아리 관리 화면에서 platform 공개 사유를 포함한 이력을 보되 내부 메모는 볼 수 없음. 일반 회원에게는 현재 운영 정지 상태와 공개 사유만 표시함
- admin Group 상세의 운영 관리 card는 현재 운영 상태와 허용된 운영 정지 또는 복구 action page 링크만 표시하며, 공개 사유와 내부 메모는 운영 이력에 표시함. 복구 action page의 현재 정지 조치도 같은 이력 card를 사용함. 사유 입력과 실행은 `/admin/groups/:group_id/operation_suspensions/new`와 `/admin/groups/:group_id/operation_restorations/new`에서 각각 `Admin::GroupOperationSuspensionsController`, `Admin::GroupOperationRestorationsController`가 기존 정책·서비스로 처리함
- 승인 동아리 관리자는 pending 가입 요청을 거절할 수 있음
- 비공개 동아리 관리자는 아직 수락되지 않은 보낸 초대를 취소할 수 있음
- 일반 member의 자발적 탈퇴와 관리자의 내보내기는 membership을 즉시 삭제함
- 내보내기·거절·초대 취소는 ban이 아니며 재가입 또는 재초대를 영구 차단하지 않음
- append-only `GroupMembershipEvent`는 Group 단위로 가입·신청·승인·거절·초대·수락·거절·취소·탈퇴·내보내기·관리자 권한 해제·부여와 대상·처리자를 기록하며 membership 삭제 후에도 보존함
- `GroupMembershipRemoval`은 내보내진 사용자의 private Group stale URL 안내를 위한 현재 표식으로, 재가입 시 삭제되지만 과거 `removed` event는 유지됨
- active member는 동아리 안에서 책 0~5권을 선택적으로 첨부하는 통합 `Jjaek`을 작성할 수 있음
- 게시 문맥은 `group_id`, 책 연결은 `JjaekBookAttachment`로 관리하며 작성자의 서재 등록을 요구하지 않음
- 공개 동아리의 Jjaek은 로그인 사용자가, 승인/비공개 동아리의 Jjaek은 active member만 조회할 수 있음
- 동아리 Jjaek은 동아리 상세와 권한 있는 작성자 프로필에 표시하지만 현재 홈 `FeedScope`에서는 membership과 관계없이 제외됨
- 동아리 Jjaek은 일반 책 상세에서 제외하며, 인가된 group_id 맥락의 책 상세에서만 해당 동아리 목록을 표시함. 홈 제외와 `/groups` 통합 활동 피드는 `docs/specs/group_activity_feed.md`의 확정 정책을 구현한 것임
- 동아리 Jjaek은 기존 `Comment` 모델과 Turbo panel을 사용함
- 댓글 읽기는 부모 동아리 Jjaek 권한을 상속하고 active member만 작성·자기 수정할 수 있음
- 탈퇴하거나 내보내진 사용자의 기존 댓글은 유지되며 새 작성·수정은 불가하지만 자기 댓글 삭제는 가능함
- 동아리 Jjaek은 active 작성자가 수정·삭제할 수 있고 탈퇴하거나 내보내진 작성자는 수정할 수 없지만 자기 기존 글은 삭제할 수 있음
- `/groups`는 현재 membership 동아리 뒤에 `GroupPolicy::PastMembershipScope`의 과거 실제 참여 동아리를 최근 회원 자격 종료 순으로 표시함. 가입·승인·초대 수락·탈퇴·내보내기·관리자 역할 사건 및 이용 제한 감사 attribution을 활용하며, 단순 신청·초대는 제외함. 운영 종료·정지는 현재 membership과 구분함. 과거 카드는 현재 이름·유형·운영 상태, 탈퇴함/탈퇴 처리/이용 제한/이전 회원 배지와 48px 대표 썸네일을 표시하고 숫자 ID 링크를 유지함. 순서 편집·제외 영역도 `past_group_card`를 재사용하며 편집 화면 이름은 링크 없이 표시함. 옅은 회색 배경·차분한 테두리로 구분하고 blur·전체 opacity·카드별 참여 설명과 관리자·회원 정보·아바타·회원 수는 표시하지 않음. 과거 카드의 식별 정보에 필요한 컬럼과 대표 이미지 첨부를 일괄 조회하고 회원 정보 집계는 현재 카드에만 실행함. 소식 feed scope와 1/2/3 반응형 캐러셀은 유지함
- 순서 편집 화면에 목록에서 제거/제외 영역/복원을 통합함. “활동하지 않는 동아리” 영역은 회원 자격이 종료된 과거 동아리만 포함하고 영역 설명을 제공함. active membership이 유지된 운영 종료·운영 정지·회원 활동 정지 동아리는 현재 회원 정렬 대상임. `GroupListHiding`의 User/Group unique row로 저장하며 membership·콘텐츠·감사 이력은 보존함. `hide_from_list?`와 현재/과거 scope로 대상과 본인 설정을 검증하고 정상 활동 동아리는 제거를 거부함. 제외된 현재 membership은 전체 순서의 자리를 유지하고, 과거 동아리는 기존 회원 자격 종료 순서에 따라 표시하거나 복원함
- Group의 lifecycle/운영 정지 변경과 membership의 active/활동 상태 변경 callback이 같은 transaction에서 `GroupListHiding.restore_eligible_for!`를 호출함. active Group·운영 정지 없음·active 정상 membership·ban 없음이 모두 만족될 때 설정을 삭제함. unban은 membership을 복구하지 않으므로 자동 복귀하지 않고, 재가입/수락 시 복귀하며 이후 다시 정지되어도 과거 설정이 재적용되지 않음
- `/groups/:id`는 일반 상세 준비 전에 `cleanup_content?`를 검사함. 제한 타이틀은 공용 `groups/heading`과 `groups/cover_image`를 사용해 이름·유형·운영/회원 상태, 대표 색상 띠와 등록된 이미지를 표시함. 대표 이미지가 없으면 기본 아이콘을 표시함. 본인의 현재 이용 제한 공개 사유와 오른쪽의 승인 동아리 재신청·대기 UI도 제공함
- 짹·댓글의 `GroupCleanupScope`는 해당 Group의 본인 작성 기록만 조회함. `MyContentHistoryQuery`로 유형·상태·본문·정렬·페이지를 통합하고 기존 내 글 모아보기의 모바일 카드와 PC 표를 재사용함. `sources: Jjaek.none`을 사용하며 숨김 글·댓글과 숨김 부모 아래 댓글 본문을 검색과 조회 결과에서 제거함. 공개 가능한 자기 짹의 책·사진 요약과 기존 작성자 삭제를 제공함
- 삭제 후 고정 `group_restricted_content` 복귀 문맥과 현재 정리 권한을 확인함. 삭제한 콘텐츠의 실제 Group 숫자 ID 경로로 필터·정렬·페이지 크기를 유지해 303 복귀하며, 마지막 유효 페이지로 보정함. 목록이 비어도 정리 화면을 제공함
- 동아리 좋아요 추가와 자기 좋아요 취소는 같은 `LikePolicy` 조건을 사용함. 동아리가 정상 운영 중이고 현재 회원의 활동이 가능하며 숨김·삭제되지 않은 부모 글과 기존 인용 원문을 읽을 수 있어야 함. 제한 상태에서는 기존 좋아요와 읽기 범위 안의 집계는 보존함
- 정상 운영 중인 공개 동아리의 읽을 수 있는 원문은 기존 개인 다시짹 경로로 공유할 수 있음. 해당 동아리의 운영 정지, 회원 활동 정지 또는 이용 제한이 적용되면 이 경로를 차단함
- 승인·비공개·inactive·pending 동아리 원문의 개인 피드 외부 ReJjaek은 허용하지 않음. 전체 공개 개인 원문은 작성 가능한 동아리마다 의견을 붙여 공유할 수 있고, 동아리 원문은 같은 동아리의 읽기·쓰기 권한을 갖춘 회원이 인용할 수 있음. 다른 동아리 원문과 이미 다시짹한 글의 인용은 금지함
- 세 경로의 사용자 표시 용어는 다시짹이다. 카드의 통합 동작은 조회·A·B·C 중 둘 이상이 가능할 때 메뉴를 표시하고, 하나만 가능할 때 기존 경로로 바로 연결한다. B와 C의 메뉴 항목은 `동아리에 다시짹`이다. B의 작성 화면은 동아리 선택을 제공하며 C는 확정된 동아리를 카드로 보여준다. 카드 헤더와 알림은 접근 가능한 출처·목적지 문맥을 표시한다.
- 일반 독자의 다시짹 횟수와 목록은 연결된 개인·동아리 다시짹 중 현재 읽을 수 있는 항목만 포함함. 원문 작성자는 읽을 수 없는 유효 동아리 다시짹도 다시짹 횟수와 접근 제한 카드로 확인함. 공개 조회가 가능한 승인 동아리만 작성자·원문 종류·동아리 이름을 표시하고, 비공개 동아리의 제한 카드는 익명으로 표시함. 목록 조회는 새 다시짹 작성 권한과 별개이며, 동아리 원문 카드에도 다시짹 횟수와 목록 링크를 제공함
- 동아리 관리자의 타인 댓글·Jjaek 삭제는 구현되지 않음
- 동아리 hard delete, 이메일·링크 초대, 신고 queue와 별도 platform moderator 역할·dashboard는 구현되지 않음
- 현재 동아리 관리자는 `/groups/:id/content`에서 자기 동아리의 Jjaek·Comment thread를 검색·필터·정렬·페이지네이션하는 콘텐츠 관리 화면을 사용함. `Groups::ContentsController#index`는 `GroupPolicy#view_content_inventory?`로 active/inactive 동아리의 현재 관리자만 허용하고, 운영 정지 중에도 기존 read boundary 안의 조회는 유지하며 pending 동아리는 거부함
- 동아리 콘텐츠 관리와 시스템 조사 화면은 동아리짹·다시짹·댓글을 구분한다. 동아리 콘텐츠 관리의 다시짹 원문 요약은 현재 페이지의 참조를 일괄 조회하여 일반 Jjaek 열람 범위 안의 표시 가능한 원문만 사용한다.
- Group 화면은 `Groups::ContentThreadQuery`로 자기 동아리만 조회한다. 현재 관리자의 읽기 범위에서 두 숨김 권한의 본문과 작성자 이름을 검색한다. 작성자 이메일과 삭제 본문은 검색에서 제외한다. 시스템 관리자 조사 쿼리와 조치 경계는 독립적으로 적용한다.
- 두 동아리 콘텐츠 관리 화면은 `content_q`를 이름 있는 SQL 바인딩으로 전달한다. 건수 조회와 CTE 페이지 조회 모두 요청 및 SQL 로그에서 검색어를 필터링한다.
- global admin은 User 운영 상세의 필터 가능한 chronological content inventory에서 해당 사용자의 개인·동아리 Jjaek·다시짹·Comment를 직접 조사할 수 있음
- Group 운영 상세는 root Jjaek과 그 Comment를 하나의 thread로 묶고, 최신 Comment부터 root 순으로 표시하며 thread의 최근 활동 시각 기준으로 정렬·페이지네이션함
- 각 표는 실제 Jjaek 또는 Jjaek 안의 Comment 위치로 연결하며, global admin은 운영 조사를 위해 private visibility와 membership 없는 private/inactive Group Jjaek의 단건 상세를 열람할 수 있음
- User/Group content inventory는 검색·기본 상태 필터·정렬·페이지네이션을 제공함. User inventory는 item을 직접 필터하고, Group inventory는 root 또는 Comment가 조건에 맞는 thread를 선택한 뒤 전체 thread 문맥을 표시함. hidden Comment는 `hidden_at` 기준으로 숨김 상태로 다루며 Comment에는 별도 삭제 상태를 만들지 않음
- Group top-level inventory는 lifecycle 상태, 재활성화 대기와 operation suspended를 하나의 현재 상태 badge·필터로 제공함. `operation_suspended_at`이 있으면 lifecycle 상태보다 운영 정지를 우선 표시함
- 일반 Jjaek·홈 feed scope와 Group membership 권한은 변경하지 않고, global admin도 타인의 Jjaek·Comment를 작성자 대신 수정·삭제할 수 없음
- global admin은 현재 global admin이 아닌 작성자의 모든 현재 Jjaek 유형을 정의된 숨김 사유와 선택적 내부 메모로 숨기고, 별도 공개 복구 사유와 선택적 내부 메모로 복구할 수 있으며 상태와 append-only hide/restore 감사를 원자적으로 남김. 기존 감사 이력을 보존하며 관리자 자신의 짹에는 운영자 숨김·복구를 적용하지 않음
- Jjaek 상세의 콘텐츠 관리 card는 authority별 policy가 허용한 숨김 또는 복구 Action link만 표시함. platform 입력·실행은 `/admin/jjaeks/:jjaek_id/hides/new`와 `/admin/jjaeks/:jjaek_id/restorations/new`, Group authority 입력·실행은 `/jjaeks/:jjaek_id/group_hides/new`와 `/jjaeks/:jjaek_id/group_restorations/new`의 독립 page에서 기존 policy와 service로 처리함
- 숨긴 Jjaek은 기존 피드·프로필·도서·동아리 읽기 범위 안에서 숨김 표시·공개 사유와 기존 댓글·좋아요 집계를 유지한다. 숨긴 원문을 참조하는 다시짹의 일반 조회 범위는 유지하며, 원문 복구 뒤에는 현재 접근 권한을 다시 적용한다.
- 현재 동아리 관리자는 기존 읽기 범위에서 짹·댓글의 두 숨김 권한 원문을 열람한다. 피드·프로필·도서·상세·댓글, 목록·검색과 조치 화면은 대상별 원문 policy를 적용한다. 열람할 수 있는 다시짹과 관리 목록에서는 같은 동아리의 숨긴 인용 원문도 별도 판단 후 표시한다. 이력·복구에는 각 조치의 권한을 따로 적용한다.
- 대상 Jjaek의 작성자인 global admin에게는 작성자 권한이 우선하여 내부 메모·전체 감사·hide/restore 권한을 제공하지 않고, 작성자가 아닌 global admin은 원문과 전체 hide/restore 감사를 조사함
- group admin의 타인 짹 숨김과 기존 group-origin hide 복구는 운영 정지되지 않은 active 자기 동아리에서만 허용함. 운영 정지·종료·재운영 승인 대기에는 두 조치를 모두 차단함
  같은 Group authority의 hide는 현재 관리자가 복구하고 global admin hide와 현재 global admin 작성 글의 신규 hide는 대상에서 제외함. 관리자 계정의 과거 적법한 group-origin hide는 현재 Group admin이 복구할 수 있음
- group admin도 hide/restore 시 선택적 내부 메모를 저장함.
  global admin은 platform/group-origin 메모를 모두 열람하고, 현재 group admin은 자기 Group의 group-origin 메모만 관리자 변경과 관계없이 열람하며 작성자·일반 회원과 권한을 잃은 이전 관리자는 열람하지 못함
- Group Jjaek 상세의 운영 이력은 현재 group admin에게만 이전 관리자의 조치를 포함한 group-origin hide/restore 전체 cycle을 최신순으로 표시하며, visible 복구 뒤에도 유지되고 platform-origin 이력은 포함하지 않음
- 대상 작성자가 아닌 global admin은 Jjaek 단건 상세에서 platform/group-origin hide/restore 전체 이력을 authority source와 함께 `created_at`, `id` 내림차순으로 확인함. 현재 Group admin의 group-origin 전용 이력 권한은 변경하지 않음
- platform/Group restore Action page의 현재 hide 조치는 상세 운영 이력과 같은 entry 표현을 재사용하며, authority별 internal note 열람 경계를 유지함
- platform-origin hidden Jjaek의 일반 사용자 placeholder/detail에서도 새 Like·Comment·ReJjaek 등 hidden mutation, internal note/history 노출과 기존 visibility/Group boundary 확대는 허용하지 않음
- Comment hide/restore는 global admin과 현재 Group admin의 권한 경계, author-first, 조치 시점 `platform`/`group` authority snapshot, Jjaek과 같은 predefined hide reason 및 별도 자유 텍스트 restore reason으로 구현됨. 관리자 자신의 댓글에는 운영자 숨김·복구를 적용하지 않으며 과거 감사 이력과 Group authority의 기존 복구 예외를 유지함
- group admin의 타인 Comment 숨김과 기존 group-origin hide 복구는 운영 정지되지 않은 active 자기 동아리에서만 허용함. 운영 정지·종료·재운영 승인 대기에는 두 조치를 모두 차단함
- Comment 카드의 콘텐츠 관리 영역은 authority별 policy가 허용한 숨김 또는 복구 Action link만 표시함. platform 입력·실행은 `/admin/jjaeks/:jjaek_id/comments/:comment_id/hides/new`와 `/admin/jjaeks/:jjaek_id/comments/:comment_id/restorations/new`, Group authority 입력·실행은 `/jjaeks/:jjaek_id/comments/:comment_id/group_hides/new`와 `/jjaeks/:jjaek_id/comments/:comment_id/group_restorations/new`의 독립 page에서 기존 policy와 service로 처리하고 댓글 위치 anchor로 복귀함
- hidden Comment는 부모 Jjaek의 기존 read boundary 안에서 authority placeholder와 현재 공개 사유를 표시하고, 작성자·허용된 운영자에게만 원문을 보여줌. 작성자 hard delete는 유지하며 부모와 Comment의 hidden 상태는 독립됨. deleted parent에서도 원래 Jjaek context의 read boundary 안에서 tombstone과 기존 댓글을 읽되 새 댓글 작성·기존 댓글 수정은 금지하고, Comment 작성자 삭제와 살아 있는 Comment의 hide/restore는 유지함
- 숨겨진 짹과 댓글의 작성자 이름·프로필 이미지 등은 각 Policy의 원문 열람 범위에 있는 응답에서만 렌더링함. 숨김 짹의 삭제 기록에도 같은 기준을 적용하고, 댓글 복구 후에는 기본 카드와 작성자 정보가 다시 표시됨
- Comment 전체 hide/restore 이력과 internal note는 대상 작성자가 아닌 global admin에게, group-origin 이력·메모는 현재 Group admin에게만 표시함. 일반 사용자·작성자·이전 관리자는 전체 이력과 메모를 볼 수 없음. restore Action page의 현재 hide도 같은 moderation history entry 표현을 재사용함
- Comment moderation 전용 Turbo mutation은 사용하지 않으며, comments panel의 index/create/update/destroy와 inline open/close Turbo 갱신은 기존 구조를 유지함
- 댓글도 작성 권한도 없으면 빈 comments panel을 렌더링하지 않고, hidden Comment placeholder가 하나라도 있으면 panel을 유지함. hide는 Comment row와 count를 줄이지 않음
- append-only `ModerationAction` 감사 모델은 대상·처리자·공개 사유·내부 메모와 별도 restore row의 원 조치 연결을 보존하며, 대상 hard delete와 관계없이 감사 row를 유지함
- Jjaek·Comment hide/restore의 `platform`/`group` authority는 조치 시점 snapshot으로 감사 row에 보존되어 actor의 이후 역할 변경에 영향받지 않음
- 동아리 활동 정지·해제는 `ModerationAction`에만 기록하며 `GroupMembershipEvent`에 중복 저장하지 않음
- GroupMembership·GroupMemberBan 대상 `ModerationAction`은 membership 또는 ban row 삭제 뒤에도 Group/User attribution을 잃지 않도록 FK 없는 `membership_group_id`/`membership_user_id` snapshot을 보존함
- 회원 관리 화면은 `GroupMembershipEvent`와 GroupMembership 대상 `ModerationAction`을 Group 단위 최신순 회원 운영 이력으로 통합 표시함
- 이용 제한·해제는 `GroupMemberBan` 대상 append-only 감사 row로 같은 운영 이력에 표시하며 일반 `removed` lifecycle event로 기록하지 않음
- 시스템 관리자는 초기 구축 시 새 User로 생성하는 단일 운영 계정이다. PostgreSQL partial unique index가 최대 한 명을 보장하며 일반 앱 경로에서 승격·자격 해제·인계·계정 삭제·탈퇴·정지를 지원하지 않는다. 일반 계정 정지·복구와 관리자 비밀번호 복구는 기존 흐름을 사용한다.
- 관리자 역할 변경 task와 service는 제거됐다. 기존 `GlobalAdminRoleChange`의 전후 역할·사유·서버 실행 정보와 User 참조를 읽기 전용으로 보존한다. GA-01A에서 동아리 및 Teacher 역할을 제한한다. GA-01B는 일반 활동·서재·검색을 서버에서 막고 기존 상세 조사 권한을 유지한다. [GA-01C](../specs/global_admin_role_management.md)는 Devise 로그인과 루트 요청을 기존 관리자 첫 화면으로 연결하고 공통 헤더에서 운영 메뉴를 제공한다.
- 기존 로그인 세션과 Devise remember-me로 복원된 세션에도 현재 User에 대한 Pundit 정책을 적용함.
- CL-01에서 global admin은 기존 회원 관리 목록·상세의 교사 배지 및 상세 등록 상태를 확인하고
  `/admin/users/:user_id/teacher_qualification_changes/new`의 조치 페이지에서 선택적 메모와 함께 교사 등록·등록 해제를 수행함.
  신규 등록·재등록은 정상 활성 회원에게만 허용하고 정지·탈퇴 회원에게는 기존 등록 해제만 허용함
- `Users::ChangeTeacherQualification`은 조치자·대상 User를 ID 순서로 잠그고 현재 `UserPolicy#manage_teacher_qualification?`,
  대상의 최신 계정 상태·자격과 제출 시점 최근 감사 ID를 검증한 뒤 `users.teacher` 변경과 append-only `TeacherQualificationChange` 생성을 동일 transaction에서 처리함
- `TeacherQualificationChange`는 User·actor FK, grant/revoke 유형, 생성 시각과 선택적 메모(`reason`)를 보존함.
  admin User 상세의 교사 등록 이력에는 조치명, 조치 당시 시스템 관리자 배지, 조치자, 시각을 표시함.
  메모가 있을 때 상세 박스를 표시하며 기존 사유도 메모로 표시함.
  계정 제재와 `ModerationAction` 이력은 별도 유지함
- 계정 정지·복구·탈퇴는 자격 값과 이력에 자동 변경을 가하지 않음. 탈퇴 User의 기존 인증 차단 및 익명화는 유지되고
  새 User로 가입할 때 Teacher 자격을 승계하지 않음.
- CL-02의 `Classrooms::Apply`와 `Classrooms::ChangeLifecycle`은 User → Classroom 순서로 잠그고 Pundit 권한과 신청·승인 시 pending+active 합계 3개 한도를 확인함.
  승인 시 `approved_at`을 기록하며 Classroom 상태 변경, 담당 교사 snapshot 및 조치 이력 생성을 같은 transaction에서 처리함.
- CL-09C의 `Classrooms::Transfer`는 행위자·이전 교사·대상 교사 User 행을 중복 없이 ID 순 `FOR NO KEY UPDATE`로 잠근 뒤 교실을 잠근다. `ClassroomPolicy`의 현재 권한·대상 자격·한도와 요청 시점의 담당 교사·기간을 검증한다. 교사 ID 변경, 기간 증가 및 `teacher_transferred` 감사 기록은 같은 트랜잭션에서 처리한다. `ClassroomLifecycleEvent`의 `teacher_id`는 새 교사를, `previous_teacher_id`는 이전 교사를 가리킨다. 조치자·권한(`classroom` 또는 `platform`)·시각 및 전후 기간을 보존한다.
- CL-09E의 `Classrooms::TransfersController`는 교사 `/classrooms/:classroom_id/transfer/new`와 시스템 관리자 `/admin/classrooms/:classroom_id/transfer/new`에서 기존 대상 검색과 확인을 제공한다. 각 `/transfer` POST는 `Classrooms::RequestTransfer`에서 대기 요청만 생성한다. `ClassroomTransferRequest`는 교실·참여자·요청 권한과 담당 기간·처리 결과를 보존하며 부분 유일 인덱스로 교실당 대기 요청 한 건을 강제한다. `Classrooms::Transfer`는 대기 요청을 받아 대상의 수락에서만 실제 인계를 실행한다. 수락 처리와 `teacher_transferred` 이벤트는 같은 트랜잭션에서 저장하며, 이벤트의 `actor`는 요청자, `transfer_request.processed_by`는 수락자를 가리킨다.
- 운영 정지 교실의 관리자 요청만 `restore_on_acceptance`를 설정할 수 있으며 기존 요청의 기본값은 `false`다. 자동 운영 재개는 수락 트랜잭션에서 인계 후 수동 운영 복구와 같은 `Classroom#restore_operation!`을 호출한다. 새 담당 교사를 대상으로 기존 `operation_restored` 이력 및 알림을 사용한다. 정지 유지로 인계받은 교사의 복구 요청 시각은 교실에 기록하며, 복구·종료 또는 후속 인계 시 지운다. 관리자는 기존 복구 화면에서 승인한다.
- CL-09F는 교사와 관리자 인계 검색에 이름·공개 주소와 이메일 정확 일치를 적용한다. 검색 폼은 각 `/transfer/search`에 POST를 보내며 이메일을 후보 데이터와 결과 링크에서 제외한다. 후보 카드는 가입일과 최신 교사 자격 부여일을 표시한다. `/classrooms`에는 본인이 받은 대기 요청의 교실 요약과 수락·거절 버튼을 표시한다. 요청자는 교사 설정이나 관리자 교실 상세에서 대기 요청을 확인하고 취소한다. `/classroom_transfer_requests/:id`의 상세 GET은 없으며 그 하위 `/accept`, `/reject`, `/cancel` PATCH가 기존 서비스를 호출한다. 수락 후 교실 메인 또는 운영 정지 교실의 설정으로, 거절 후 교실 목록으로, 취소 후 요청자의 관리 화면으로 303 이동한다.
- CL-09G는 기존 요청·인계 감사 이벤트를 재사용하고 거절·직접 취소·자동 취소의 결과를 요청에 연결된 이벤트로 기록한다. 운영 복구 요청은 `suspension_event_id`로 현재 정지 감사 이벤트에 연결하며 유일 인덱스로 정지 기간당 한 건을 강제한다. 운영 이력 카드는 비전이 이벤트를 포함한 14종을 표시한다. 운영 조치의 최신 이벤트 확인은 기존 전이 조회 범위를 사용한다. 사건 당시 교실 이름은 이벤트의 `classroom_name`에 저장한다.
- 교실 종료·정지·복구 시 `Classroom#transition!`이 관련 대기 요청을 같은 트랜잭션에서 취소한다. 자격 회수·계정 정지·탈퇴는 `Classrooms::TeacherAccountChanges`를 거친다. 이 서비스는 영향받는 교실을 ID 순으로 잠근 뒤 관련 요청을 갱신한다. 앱에는 관리자 권한 회수 경로가 없으며, Active Record의 역할 변경 저장 콜백은 관리자 권한이 제거될 때 대기 요청을 같은 트랜잭션에서 취소한다. 운영 이력은 `teacher_transfer_requested`와 `teacher_transferred`를 같은 요청에 연결된 별도 이벤트로 표시한다. 요청 감사는 교실 운영 상태 변경의 확인 기준에 포함하지 않는다. 과거 비공개 대화 카드와 학생 작성 이력은 읽기 전용 표기를 유지한다.
- `Classrooms::TeacherAccountChanges`는 기존 교사 등록 해제·계정 정지·탈퇴 서비스의 User 잠금 및 transaction 안에서 담당 교실을 ID 순서로 잠가
  등록 해제 시 active 정지와 pending 취소, 계정 정지 시 active 정지, 탈퇴 시 pending 취소를 처리함. 기존 정지 시각·사유는 보존하고 복구는 별도 global admin 조치로만 수행함.
- `/classrooms` 목록·상세·관리 화면과 `/admin/classrooms` 운영 전용 화면은 `ClassroomPolicy`의 담당·관리자별 scope와 action policy를 적용함.
  정지 중에는 담당 교사에게 기본 정보와 정지 사유, 종료 조치만 제공함. 종료된 교실은 정상 활성 등록 교사와 global admin의 운영 조사 경계에 따라 조회함.
- 교실 관리 메뉴는 학생 관리, `/classrooms/:id/content` 콘텐츠 관리와 `/classrooms/:id/edit` 설정을 연결한다. 승인 대기·정상 운영 중인 교실의 담당 교사는 `PATCH /classrooms/:id`로 이름과 소개를 함께 저장하고 상세로 돌아간다. 적격 현재 담당 교사는 같은 설정 URL에서 종료 교실의 소개와 최신순 운영 이력을 읽는다. 교사용·관리자 이력은 조치자의 내부 사용자 ID를 표시하지 않는다. 기존 소개와 개설 목적 데이터는 `classrooms.description`에 보존되며 신청 시점 기록은 따로 관리한다. 대표·배경 이미지는 CL-08D 범위다.
- CL-08B는 교실 목록·상세·관리 헤더의 기본 이미지, 카드와 배지 배치를 동아리에 맞춘다. 목록·타이틀·짹 카드는 공통 대표 색상 띠를 사용한다. 상세 타이틀은 ‘이름 선생님’, 활성 학생 인원 및 캐릭터를 표시하고 학생 이름은 프로필 열람 범위에서 hover·초점으로 보여 준다. 소개는 교실 콘텐츠 열람 권한이 있는 경우에 표시한다. 설정의 종료 조치, 운영 이력 및 공개·비공개 짹 댓글의 표현도 대응하는 동아리 스타일을 적용한다.
- 교실 짹 댓글은 기존 Turbo Frame으로 열고 패널 제목 오른쪽에서 닫는다. 정상 운영 중 담당 교사는 상세 타이틀이나 학생 관리에서 기존 POST로 로그인 주소와 QR을 조회하며, 조회 화면은 진입 화면으로 돌아가는 링크를 표시한다.
- 교실 타이틀 카드는 관리 버튼 표시 여부와 관계없이 제목·배지·교사·학생 정보를 헤더에, 소개를 별도 행에 배치한다.
- `/classrooms/:classroom_id/my_content_history`는 현재 User 교사 또는 Student의 프로필 정보와 본인이 작성한 교실 짹·댓글을 표시한다. `ClassroomContentHistoryQuery`는 교실 짹 조회 scope를 적용한 뒤 유형·본문·상태로 필터링하고 `UNION ALL` 결과를 작성 시각 순서로 페이지네이션한다. 숨김 필터는 읽을 수 있는 본인의 숨겨진 짹·댓글을 표시하고 삭제 필터는 댓글 보존용 삭제 기록을 표시한다. 댓글 상태는 원글과 독립적으로 판단한다. 삭제 원글과 타인의 숨겨진 원글은 요약 대신 상태를 표시한다. 종료 교실의 적격 담당 교사는 읽기만 할 수 있다.
- `ClassroomAnnualClosureJob`은 production Solid Queue recurring 설정으로 매시간 실행함. 가장 최근 3월 1일 00:00 KST 경계보다 승인 시각이 앞선 active 교실을
  담당 User 및 Classroom 잠금 아래 재검사해 종료하며 실제 종료 시각과 시스템 event를 기록함. 잠금 대기 중 담당 교사 또는 기간이 변경되면 최신 관계의 User부터 다시 잠근다.
- `Notifications::ClassroomLifecycleNotifier`는 조치 시점 수신자를 선정하고 핵심 transaction commit 뒤 알림을 전달함.
  시스템 자동 종료 알림에만 actor 없는 Notification을 허용하며 중복 방지는 별도 unique index로 보장함.
- `/classrooms/:classroom_id/students`는 활성 학생 수·로그인 정보 카드, 필터·등록·편집 도구, 명단 테이블을 제공한다. 개별 등록과 수정은 같은 Turbo Frame에서 열리며 개별 등록은 활성 또는 전체 명단 하단에서 번호와 이름을 받는다. 여러 명 추가는 입력 행 이동·제외 후 남은 이름을 화면 순서로 제출한다. 일반·인라인 수정·일괄 편집 행은 같은 썸네일을 표시하며 내부 학생 ID는 화면에서 생략한다. 활성 학생 일괄 편집은 순서·번호·이름·비활성화 변경을 한 번에 저장한다. `Classrooms::UpdateStudentRoster`는 최신 명단과 수정 시각을 검증하고, 번호 교환 시 양의 임시 번호를 같은 트랜잭션 안에서 사용한다. 관리자 감사 기록과 학생 인증 세대 변경도 함께 반영한다. `ClassroomPolicy` 및 `StudentManagementScope`는 기존 관리·읽기 전용 권한을 적용한다.
- `Classrooms::RegisterStudents`, `UpdateStudent`, `ManageStudentCredentials`는 User 및 Classroom 잠금과 필요시 Student 잠금 아래 최신 권한 및 정원·번호를 확인함. 활성 학생 최대 40명과 활성 번호 partial unique index 및 양수 번호 DB constraint를 유지하고 활성 최대 번호 다음 번호와 사용 횟수가 적은 책짹 캐릭터를 배정함. `Student`는 비결정적 암호화 PIN 및 `session_version`, `Classroom`은 결정적 암호화 로그인 토큰 및 `session_version`을 보관함. 기존 데이터는 migration에서 발급함.
- `/c/:student_login_token/login`은 활성 학생 출석번호·캐릭터 선택과 PIN 입력을 제공함. `StudentPortal::BaseController`는 분리된 Rails session 및 20분 미사용 TTL, 인증 세대와 lifecycle을 검증함. `StudentPortal::ProfilesController`는 본인 학생 프로필로의 연결 및 PIN 변경을 제공함. User 인증은 Warden hook으로 Student context를 제거함. 학생 로그인 시에는 User 및 remember-me를 제거하고 session을 새로 설정함.
- `StudentPinAttemptLimiter`는 PostgreSQL `student_login_attempts`를 교실 잠금 아래 사용하여 5/15/200회 실패 제한을 분산 프로세스에서 공유함. PIN 변경·초기화, 비활성화와 교실 정지·종료에서 인증 세대를 변경함. `StudentManagementEvent`는 인증 정보 조회·변경 및 관리자 학생 관리 조치를 보존함.
- 인증 정보 관리는 `Classrooms::StudentCredentialsController`에서 제공함. 명단은 PIN을 포함하지 않으며 인가된 POST 조회 결과를 PIN 모달에 표시함. 변경 실패는 모달에서 처리하고 종료 시 표시와 입력을 지움. QR·Excel은 메모리에서 생성하고 인쇄용 카드는 브라우저 인쇄를 사용함. 민감 응답은 no-store, 로그는 PIN·토큰과 토큰 경로·redirect를 필터링함. 키 및 시도 제한·감사 정책의 세부 기준은 [교실 명세](../specs/classrooms.md)를 따름.
- 로그인한 학생은 소속 교실의 `/classrooms/:id` 피드에서 시작한다. 해당 경로와 콘텐츠 하위 경로는 학생 인증 및 교사 Devise 인증을 지원하며, 학생에게는 별도 레이아웃과 내비게이션을 제공한다.
- `ClassroomFeedPolicy`와 짹·댓글·좋아요 policy는 운영 및 학생 관리 권한과 별도의 콘텐츠 권한을 적용한다. 콘텐츠 변경은 교사 User → Classroom 또는 Classroom → Student 순으로 잠그고 부모 짹과 최신 권한을 확인한다.
- 교실 피드는 `FeedPage`와 무한 스크롤을 재사용한다. 교사 통합 목록은 운영 중인 교실의 짹만 포함하고, 각 교실 피드의 읽기 범위에는 종료 교실의 적격 담당 교사도 포함한다.
- `ClassroomJjaek`은 선택적 수신자 User 또는 Student를 저장한다. 수신자 없는 짹은 교실 공개로 처리한다. 교실과 교사·학생 프로필 피드는 페이지 한도 적용 전에 담당 기간과 당사자를 SQL에서 확인한다. 비공개 댓글·좋아요·책 선택은 부모 짹 정책을 따른다.
- CL-09B에서 `Classroom#teacher_assignment_version`은 교실별 양의 정수이며 기본값은 `1`이다. 비공개 짹은 생성 시 현재 값을 기록하고 이후 변경할 수 없다. 기존 비공개 짹의 상대 교사가 현재 담당 교사와 일치하면 `1`, 불일치하면 현재 기간으로 쓸 수 없는 `0`을 기록한다. 공개 짹에는 `NULL`을 유지한다. 정상 운영 교실의 활성 학생은 본인의 과거 대화를 읽기 전용으로 열람하며, 교사는 자신이 담당 중인 현재 기간의 대화만 열람한다. CL-09C는 비공개 작성 폼과 커밋 뒤 알림 전달 시 담당 기간을 다시 확인한다.
- `Classrooms::StudentProfilesController`는 `/classrooms/:classroom_id/students/:id`에서 학생 정보와 권한 범위의 짹을 같은 카드로 표시한다. 현재 담당 교사는 활성 학생의 프로필에서 비공개 짹을 작성한다. 학생 관리와 프로필은 별도 policy를 적용한다.
- `Classrooms::TeacherProfilesController`는 `/classrooms/:classroom_id/teacher`에서 현재 담당 교사의 교실 공개 짹과 열람 가능한 비공개 짹을 표시한다. 교실 피드는 공개 짹만 작성하며 두 프로필의 비공개 작성은 수신자별 POST 경로를 사용한다. 타이틀과 콘텐츠의 담당 교사 링크는 해당 교실의 프로필로 연결한다.
- CL-07A는 학생 소유 책장·배치·독서 기록·스티커·활동 모델을 추가한다. 기존 학생의 기본 책장은 마이그레이션으로 채우고 이후 등록 시 같은 트랜잭션에 생성한다. 배치의 학생·책 일치는 복합 외래 키를 사용하며 배치 제거는 활동을 분리해 보존한다. `StudentLibraryPolicy`가 읽기와 관리 권한을 제공한다.
- CL-07B는 학생 반응형 내비게이션, 기본 서재, 교실의 책 검색·책 상세 및 학생 서재 등록을 제공한다. 교실 검색은 기존 결과 토큰과 검색 서비스를 재사용한다. 학생의 등록 요청은 Classroom → Student 잠금 아래 기존 배치를 유지하거나 새 배치와 추가 활동을 함께 저장한다. 검색 카드는 Turbo Stream으로 갱신하고 책 상세는 학생 본인 배치 기준으로 읽기 탭을 구성한다.
- CL-07C의 학생 서재는 일반 서재의 책장 탭·관리 모달·도서 카드와 책장 정리·선택 정리의 partial·Stimulus를 공유한다. 학생 책장 생성은 같은 학생 행을 잠그고 기본 책장 포함 10개 한도를 검증한다. 학생 책장·배치 변경은 Classroom → Student 잠금 아래 학생 소유 범위로 처리하며, 이동은 현재 출발 책장을, 정렬은 직전 순서를 확인한다. 데스크톱 책장 정리는 출발 책장과 도착 책장을 위아래로 표시한다. 선택 정리는 책장이 하나여도 제공한다.
- CL-07D는 현재 배치를 가진 학생의 상태·스티커 저장과 변경 활동 한 건을 Classroom → Student 잠금 아래 함께 처리한다. 학생 프로필은 `FeedPage`로 현재 배치의 추가 활동과 짹을 합성한다. 교실 책 상세는 공개 책짹과 별도의 최근 독서 활동 3건을 표시하고, 단일 도서를 첨부한 학생 짹에는 적용 가능한 현재 상태·스티커를 표시한다. 일반 서재와 읽기 모달·배지·활동 카드 표현을 공유하고 학생의 조회·저장·권한은 교실 도메인에서 처리한다.
- 학생 독서 노트는 현재 제공하는 학생 서재·독서 상태·스티커·독서 활동 기록과 별개의 구현 보류 기능이다.
- 교실 태그는 기존 정규화 규칙을 사용하고 이름은 교실 전용 연결에 저장한다. 도서 첨부는 기존 `Book` 선택 검증과 검색을 사용하며 서명된 외부 검색 결과의 주체 유형과 ID를 검증한다. 교실 콘텐츠는 일반 검색, 책 상세, 소셜 피드와 운영 콘텐츠 목록에 포함되지 않는다.
- CL-08C-2에서 관리자 교실 상세에 공개 피드 진입을 연결한다. 시스템 관리자 조사 범위는 정상 운영·운영 정지·운영 종료 상태의 공개 교실 콘텐츠와 전용 프로필이며, 기존 학생 관리 권한과 별개다. 관리자 조사에서 비공개 짹·댓글을 제외한다.
- CL-08C-2A에서 `StudentLibraryPolicy`는 같은 교실 상태에서 시스템 관리자에게 학생 서재 읽기를 허용한다. 학생 프로필은 서재 링크와 현재 배치의 추가 활동을 제공하고, 교실 책 상세의 최근 활동과 공개 학생 짹의 독서 배지는 기존 배치 조건을 적용한다. 서재는 교사용 읽기 전용 UI를 사용한다. 검색·등록, Transfer Mode와 책장·배치·독서 기록 변경은 기존 참여 권한 및 학생 본인 조건을 적용한다.
- `Classrooms::ModerateContent`는 User → Classroom → 짹 → 필요한 댓글 순으로 잠그고, 현재 조치 권한과 이력 ID를 재검증해 숨김 상태 및 `ModerationAction`을 함께 저장한다. 교실 조치 권한은 `classroom` 또는 `platform`으로 보존한다. 현재 담당 교사는 [교실 숨김 표시 정책](../specs/classrooms.md#비공개-대화와-숨김-콘텐츠-표시)에 따라 공개 숨김 원문을 두 권한 모두 열람·검색하며 이력과 복구는 기존 조치 권한을 적용한다.
- 교사용 콘텐츠 관리와 `/admin/classrooms/:id/content` 관리자 활동은 `ClassroomContentThreadQuery`를 사용한다. 인가된 공개 짹에 댓글을 제한하고 열람 가능한 본문을 검색한다. 동아리는 기존 조회 범위의 `GroupContentThreadQuery`를 사용한다. 두 쿼리는 검색·상태를 개별 짹·댓글에 먼저 적용한다. 전체 보기는 일치 항목이 있는 스레드를 집계·페이지네이션하고, 유형별 보기는 일치 항목을 개별로 집계·페이지네이션한다.
- 네 콘텐츠 목록은 `shared/content_inventory_list`의 표·카드 외곽, 열 헤더, 스레드 구분선과 빈 상태를 사용한다. 각 도메인이 작성자·본문·첨부 표시와 인가된 링크를 결정한다. 관리자 활동은 `all_page`와 상위 목록의 `inventory[page]`를 따로 사용하며, 두 페이지 크기도 각각 보존한다. 활동의 초기화는 현재 유형과 페이지 크기로 첫 페이지를 조회한다. 조치 화면은 기존 권한을 적용해 허용된 복귀 조건만 전달한다.
- Group 운영 정지·복구는 User 계정 정지 및 GroupMemberBan과 서로 자동 전파되지 않음
- User 정지·복구는 User row lock 안에서 `suspended_at` 변경과 suspend/restore 감사 row 생성을 한 transaction으로 처리함
- admin User 상세는 현재 허용된 계정 정지 또는 복구 action link만 표시하고, 사유 입력과 실행은 `/admin/users/:user_id/account_suspensions/new`와 `/admin/users/:user_id/account_restorations/new`의 독립 page에서 각각 기존 policy와 service로 처리함
- 운영 계정의 헤더에서 로고는 `/admin`의 사용자 관리 목록으로 이동한다. 사용자 관리·동아리 관리·교실 관리·시스템 공지 관리·회원가입 초대는 모바일 펼침 메뉴에도 들어간다. 알림과 배지, 계정 설정은 모바일 헤더의 바로가기로 표시한다. 로그아웃은 모바일 펼침 메뉴에서 제공한다. 조사 상세에도 같은 헤더를 적용하고 본문에 각 페이지 제목과 기존 복귀 링크를 표시한다.
- `UsersHelper#user_display_name`은 운영 계정의 표시 이름으로 책짹 운영자 번역을 사용한다. 운영 계정 썸네일은 프로필의 512px 요청과 헤더·콘텐츠의 128px 요청에 해당하는 책짹 로고 자산을 사용한다. 일반 회원의 시스템 관리자 프로필 접근은 차단한다. 관리자 계정 설정은 비밀번호 변경을 제공한다. 사용자 관리의 현재 역할과 감사 이력의 조치 당시 역할에는 `UsersHelper#user_role_badge`를 사용한다. 현재 역할과 필터는 운영 계정에 시스템 관리자만 적용한다. 감사 이력은 기존 조치 유형이나 authority snapshot을 따르며 권한을 확정하기 어려운 회원 이력에는 배지를 추가하지 않는다. 사용자·동아리 inventory와 콘텐츠 timeline의 활동 종류 및 숨김·삭제 상태도 공용 배지 규칙을 사용한다.
- admin User 상세는 사용자 타이틀, 계정 관리, 동아리 관계, 교사 등록 관리 순으로 표시함. 계정 관리 카드 상단의 현재 상태와 조치 링크 아래에
  가입·탈퇴 및 전체 정지·복구 이력과 교사 등록·해제 이력을 최신순으로 표시함. 복구 화면의 현재 정지 조치도 같은 감사 항목 표현을 사용함.
- 정지 시 기존 콘텐츠·관계·서재·Group membership과 관리자 연결을 보존하고 콘텐츠 visibility나 Group lifecycle을 변경하지 않음
- 정지 User의 새 로그인과 기존 session의 다음 일반 요청을 차단하며, 올바른 비밀번호가 확인된 로그인에는 현재 공개 사유를 안내함
- Group membership 활동 정지·이용 제한은 group admin만 실행하며 global admin은 현재 회원·제한·감사 이력을 조사하고 service-wide 제재에는 User 계정 정지·복구를 사용함
- 신규 User 계정 정지와 Group 운영 정지는 각각 정의된 predefined 공개 사유를 선택하며 known key는 locale label로 표시하고 기존 자유 텍스트 감사 row는 그대로 표시함. 복구 공개 사유와 GroupMembership 활동 정지·복구 및 GroupMemberBan 제한·해제 사유는 자유 텍스트를 유지함
- Group operation 전체 이력 UI는 구현되어 있음. 회원가입·로그인·짹·댓글·좋아요와 동아리 개설·가입·초대 요청에는 기본 rate limit이 적용됨. 동아리 제한은 권한 확인 뒤 사용자별 카운터를 사용하며, 개설은 5회/24시간, 가입·신청은 합산 15회/1시간, 초대는 30회/1시간임
- 베타 신규 User 회원가입은 시스템 관리자의 이메일 초대 링크로만 가능함. `RegistrationInvitation`은 Group 초대와 별개이며 digest token, 7일 만료, 사용·취소 상태를 관리함. `Users::RegistrationsController`는 기존 Devise 가입 흐름의 검증과 로그인 동작을 유지하면서 초대 행 잠금 및 동일 transaction에서 User 생성·초대 사용을 처리함. 세부 정책은 `docs/specs/registration_invitations_c08.md`를 따름
- `/privacy`와 `/terms`는 비로그인 공개 페이지이며 공통 푸터와 초대 가입 화면에서 연결됨. 공통 푸터는 일반 화면에서는 layout에, 로그인·가입·비밀번호 재설정 화면에서는 배경 이미지가 있는 인증 영역 안에 한 번 표시됨. 새 초대 가입은 이용약관 동의를 서버에서 검증하고 User에 동의 시각·약관 버전을 남김. 기존 회원의 로그인과 계정 수정에는 동의 검증을 적용하지 않음
- 미사용 만료 초대는 만료부터 30일, 취소 초대는 취소부터 30일 뒤 Solid Queue 일일 작업에서 이메일을 초대별 비식별 주소로 교체함. 사용 완료 초대는 회원 이용 중 보존함. 자발적 탈퇴 시에는 관련 초대 이메일과 User 연결을 즉시 정리하고, 예외적으로 활성 초대가 남아 있으면 취소함. 영구 제재자의 식별정보 보존·파기 절차는 별도 정책으로 남아 있음

#### GR-01A 확정 정책과 현재 구현의 차이

GR-01B에서 [GR-01A 접근 정책](../specs/account_group_lifecycle.md#gr-01a-동아리-접근-및-자기-콘텐츠-정리)과 [콘텐츠 조치 정책](../specs/moderation_mvp.md#group-lifecycle과-운영-정지)을 적용했다.

- `GroupPolicy#read_public_or_member_jjaeks?`와 일반 콘텐츠 목록이 `PublicOrMemberContentScope`를 공유한다. 운영 정지·종료·재운영 승인 대기에는 현재 회원이 읽을 수 있고, 이용 제한 사용자의 일반 열람은 차단한다. 댓글·첨부 이미지와 동아리 문맥의 책 상세에도 이 읽기 경계를 적용한다.
- 짹·댓글의 작성자 삭제는 일반 열람과 별개다. GR-01C는 기존 제한 상세에서 통합 목록과 필터를 제공하고 삭제 후 목록 조건을 복원한다.
- 동아리 관리자 숨김·복구는 정상 운영 중에만 허용한다. 시스템 관리자는 기존 별도 권한으로 조사·숨김·복구를 수행하고, 조치 당시 감사 기록을 보존한다.

### 5-2. 계정 탈퇴

- 전용 확인 화면에서 현재 비밀번호를 재확인하고 하나의 transaction으로 처리함
- 업로드한 아바타는 탈퇴 transaction commit 뒤 정리하며, rollback이면 보존함. 탈퇴 사용자 이미지는 기존 placeholder로 표시함
- User row는 삭제하지 않고 `withdrawn_at`, 익명 이름과 비전송 placeholder 이메일로 갱신해 Jjaek·Comment 작성자 연결을 보존함
- 관련 `RegistrationInvitation`의 원래 이메일과 User 연결을 같은 transaction에서 정리하며, 탈퇴 실패 시 함께 rollback함
- Follow, BookFriendship, Like, 일반 GroupMembership과 개인 서재·UserBook·BookActivity를 정리함. 알림은 [탈퇴 시 보존·정리 정책](../specs/notifications_mvp.md#계정-탈퇴와-알림-보존-nt-fix-01)을 따름.
- active Group 관리자는 이전 또는 운영 종료 전 탈퇴할 수 없음
- active Classroom 담당자는 등록 자격과 운영 정지 여부와 관계없이 모든 담당 active 교실을 종료하기 전 탈퇴할 수 없음. 탈퇴 시 pending 교실을 취소하고 이력과 담당자 참조를 보존함
- 최초 개설 pending 신청은 관리자 외 membership·콘텐츠·예상 밖 event가 없을 때만 정리하며 아니면 탈퇴를 rollback함
- 재운영 pending Group은 삭제하지 않고 inactive로 복귀시키며 `group_admin_id`와 withdrawn User, 콘텐츠, lifecycle history로 역사적 관리자 attribution을 보존함
- withdrawn user 대상 Follow, 책친구, Group 초대와 profile-context Jjaek 생성을 차단함
- 새 이메일 초대로 재가입하면 새 User ID를 사용하며 과거 관계·동아리 자격·독서 기록·관리자 권한과 익명 콘텐츠를 승계하지 않음. 정지 계정의 이메일은 이 탈퇴 처리로 변경하지 않음

관련 코드:
- controller:
  - app/controllers/groups_controller.rb
  - app/controllers/group_memberships_controller.rb
- model:
  - app/models/group.rb
  - app/models/group_membership.rb
- policy:
  - app/policies/group_policy.rb
  - app/policies/group_membership_policy.rb
- view: app/views/groups/*

---

### 6. 알림 화면 (/notifications)

- `Notification` 모델 기반 알림 inbox. Group lifecycle 9개 사건(개설 거절·취소 및 재운영 거절·철회 포함), 관리자 이전
  2개 사건, 승인제 가입 workflow 3개 사건, 비공개 동아리 초대 workflow 4개 사건과 가입 신청 취소·내보내기는 실제
  `GroupLifecycleEvent`/`GroupMembershipEvent`를 source로 commit 이후 전달
- 가입 신청 취소는 사건 시점 Group admin에게 신청자 이름으로, 내보내기는 대상 회원에게 운영 주체 이름으로 알림. `joined`와 자발적 `left`는 운영 이력만 남김
- 동아리 이용 제한·해제는 실제 `ModerationAction`의 Group/User attribution과 공개 사유로 대상 회원에게 commit 후 알림. 해제 후 회원 자격은 자동 복구되지 않으며, 삭제된 ban row 없이도 표시·목적지를 결정함
- 비공개 동아리 초대·수락·거절·취소 Notification은 사건 시점의 invitee 또는 Group admin을 수신자로 확정하고 실제 actor를 표시함. 취소의 내부 event type은 `invitation_revoked`이며, 초대·취소는 `/groups`, 수락·거절은 현재 회원 관리 권한에 따라 회원 관리 또는 안전한 Group 목록으로 연결
- navbar를 서버에서 렌더링할 때만 현재 사용자의 unread count를 조회해 배지에 표시
- `/notifications` 진입 시 현재 수신 주체의 열람 가능한 unread 알림을 read 처리한다. 교사에게 기존 User 알림과 교실 비공개 짹·댓글 알림을 통합하고 학생에게 자신의 교실 알림만 제공한다. 교실 알림의 목록·배지·읽음 처리는 같은 SQL 권한 범위를 사용한다.
- User용 알림 상단에서 `/announcements`로 이동한다. 통합 목록과 동아리별 공지 목록·상세는 `AnnouncementPolicy`의 현재 권한 범위를 적용한다. 시스템 공지의 목록·상세·열람 가능한 알림은 책짹 운영자라는 발신자명과 128px 책짹 로고 썸네일을 표시한다.
- 알림 카드는 `NotificationsHelper`에서 기존 접근 권한과 이동 경로를 확인하고 `NotificationPresentationHelper`에서 본문과 이름별 24px 썸네일을 렌더링한다. 카드 링크는 하나이며 운영 조치, 동아리 신청 거절, 교실 생명주기의 공개 사유는 별도 인용 영역에 표시한다. 알림 목록은 현재 페이지에 필요한 발신자, 동아리 썸네일 및 교실 연관을 일괄 로드한다.
- 교실 생명주기 본문과 사유는 `NotificationsHelper`의 같은 이벤트 열람 조건을 적용한다. 교사 조치의 표시는 이벤트의 `actor_id`와 일치하는 일괄 로드된 알림 발신자를 사용하고, 연쇄 조치는 이벤트의 `cause`를 사용한다. 교실 짹·댓글 카드는 현재 읽을 수 있는 짹의 교실과 발신자를 공통 썸네일 구조로 표시한다.
- 교실 인계 및 운영 복구 요청 알림 6종은 `ClassroomLifecycleNotifier`와 `EventDelivery`를 통해 커밋 뒤 전달한다. 인계 완료의 발신자는 요청의 `processed_by`이며 감사 이벤트의 `actor`에는 요청자가 남는다. 자동 취소 알림은 발신자 없이 저장하고 전용 부분 유일 인덱스로 중복을 막는다. 수신자에게 사건 당시 교실 이름을 표시하고 링크는 현재 교실 정책으로 결정한다. [CL-09G 알림 정책](../specs/notifications_mvp.md#교실-인계와-운영-복구-요청-알림-cl-09g)
- 동아리 내부 관리자 인계 알림 5종은 `GroupAdminTransferEvent`에 연결하며 `GroupAdminTransferNotifier`와 `EventDelivery`를 통해 커밋 뒤 전달한다. 발신자 없는 자동 취소는 별도 부분 유일 인덱스로 중복을 막으며, 표시 사유는 운영 이력의 공개 범주를 공유한다. 설정·동아리 상세 링크는 현재 열람 권한을 적용한다. [GR-TRANSFER 알림 정책](../specs/notifications_mvp.md#동아리-내부-관리자-인계-알림-gr-transfer)
- 교실 공개 짹·댓글 숨김·복구 알림은 `ModerationAction`에 연결하며 조치 commit 이후 `ModerationNotifier`와 `EventDelivery`가 해당 User 또는 Student 작성자에게 전달한다. 본인 알림은 대상 삭제나 접근 상실 후에도 수신함에 남는다. 공통 카드에는 조치 당시의 공개 사유를 표시하며, 교실 식별 정보와 상세 링크에는 현재 읽기 권한을 적용한다. 현재 페이지에 필요한 조치 대상, 부모 짹, 교실은 일괄 로드한다. [CL-08C-4 알림 정책](../specs/notifications_mvp.md#교실-콘텐츠-조치-알림-cl-08c-4)
- 개설·재운영 신청 카드는 운영 상세를 열람할 수 있는 수신자에게 이벤트와 알림에 기록된 신청자와 동아리의 이름·썸네일을 표시한다. 관리자 이전 카드는 수신자의 권한 해제 또는 부여를 표시한다.
- 시스템·동아리 관리 내비게이션의 공지 관리 목록에서 작성·게시·철회한다. 작성 폼은 별도 작성·수정 화면과 공유하고 검증 오류는 목록에서 표시한다. 사용자용 동아리 공지 목록은 현재 동아리 브랜딩을 사용한다.
- 공지 수정 화면은 `content-edit`로 공지 ID별 Web Lock을 획득한다. `ManagedAnnouncementsController`는 기존 사용자·동아리 관리 잠금과 재인가를 거쳐 공지 행 잠금 안에서 `edit_version`을 비교한다. 검증 실패는 수정 폼을 다시 렌더링하고 충돌은 관리 상세로 303 이동한다.
- 최초 게시 트랜잭션에서 `AnnouncementDelivery`에 대상 ID를 저장한다. `AnnouncementNotificationJob`은 게시 commit 후와 운영 정기 실행에서 이를 배치 처리하고 `announcement_published` 알림과 배지를 갱신한다. 세부 정책은 [공지사항 명세](../specs/announcements.md)를 따름.
- `Users::WithdrawAccount`는 교실 비공개 알림을 제외한 본인 수신함과 다른 수신자에게 보낸 개인 상호작용 알림 5종을 정리한다. 공식 운영·공지 및 교실 비공개 발신 알림은 보존한다. 개별 알림 전달과 공지 배치는 User 행을 잠근 상태에서 탈퇴 여부를 확인한 뒤 저장한다. 보존된 알림은 기존 표시·이동 권한을 적용한다. [탈퇴와 알림 보존 정책](../specs/notifications_mvp.md#계정-탈퇴와-알림-보존-nt-fix-01)
- 책친구 요청 알림은 `/account/relationships?tab=received_book_friend_requests#received-book-friend-requests`로 연결
- 책친구 신청 수락 알림은 원래 신청자에게 전달하고, 수락한 사용자의 이름·avatar와 프로필 링크를 표시함
- profile-context Jjaek 알림은 관련 Jjaek 상세로 연결함. 댓글·ReJjaek 알림은 현재 해당 글을 읽을 수 있을 때 상세로 연결하고, 권한이 사라지면 원문·동아리 정보를 표시하지 않는 안내와 안전한 경로를 사용함
- 프로필 짹·다시짹·댓글의 알림은 콘텐츠 저장 성공 후 생성한다. 명세에 정한 알림 저장 예외는 서버 로그에 기록하고 콘텐츠의 성공 응답을 반환한다. 세부 기준은 [알림 명세](../specs/notifications_mvp.md)를 따름
- User 계정·Group 운영 정지/복구와 Jjaek·Comment 숨김/복구는 이번 조치의 `ModerationAction`을 참조하는 알림을 핵심 transaction commit 뒤 best-effort로 전달하며, group 수신자는 조치 시점 active membership으로 확정
- GroupMembership 활동 정지·복구도 대상 회원에게 실제 `ModerationAction`을 참조하는 알림을 commit 뒤 전달하며, 운영진 권한 표시·공개 사유와 현재 Group 접근 권한에 따른 링크를 사용
- moderation 알림은 실제 actor를 audit/알림에 보존하고 사용자 화면에 운영 주체와 공개 사유를 표시한다. 동아리 짹·댓글에 대한 시스템 관리자 조치는 저장된 `moderation_authority`와 현재 짹 상세 열람 권한을 바탕으로 동아리 문맥을 표시한다. 클릭 시 현재 policy를 다시 적용해 접근 불가 대상은 안전한 화면으로 연결한다.
- BookFriendship / Jjaek / Comment의 source of truth를 대체하지 않음

관련 코드:
- controller: app/controllers/notifications_controller.rb
- model: app/models/notification.rb
- view: app/views/notifications/index.html.erb

---

### 7. 책 검색 화면 (/book_search)

- `book_searches#show` 기반 검색 화면
- query string 기반 GET 검색
- query string 기반 이전/다음 pagination 제공
- 검색 결과의 `서재에 담기`는 책장이 하나이면 바로 등록하고, 2개 이상이면 기존 book-modal과 `ui-choice` 라디오를 사용하는 카드 전용 dialog를 표시함. 책장은 기본 책장 우선 순서이며 기본 책장을 미리 선택하고 카드별 dialog·input ID와 controller 범위를 분리함
- 대상 책장을 선택하지 않으면 기본 책장 “내 책장”에 담김
- Book의 제목·저자·출판사를 DB에서 검색하고, 기존 `BookSearches::SearchService`와 `KakaoAdapter`의 외부 결과를 `검색 결과` 한 목록에 기존 순서·중복 제거 정책대로 표시함. 각 검색의 페이지네이션은 유지하고 외부 API 건수를 전체 결과 건수로 표시하지 않음. 외부 장애 시 DB 결과와 안내를 유지함
- DB·외부 검색은 현재 사용자 소유 BookshelfEntry와 Bookshelf를 일괄 조회해 실제 책장을 카드에 전달함. 등록된 책은 기본 책장의 `내 서재에 있음` 또는 일반 책장의 `{실제 책장 이름}에 있음` 비활성 버튼을 표시함. POST 성공 시 기존 Turbo Stream으로 해당 카드만 교체하고 실제 등록 책장을 표시함. 현재 배치가 있는 책을 중복 등록하면 기존 책장과 활동을 유지하며, 제거한 책을 다시 담으면 기존 `UserBook`을 연결함
- 로그인 사용자의 Navbar·본인 Library 책 검색은 공통 Navbar에서 한 번 렌더링하는 global-book-search-dialog를 열고 GET으로 `/book_search`에 제출함. 공통 `book-modal`은 layout body가 소유하며 중첩된 동아리·카드·책장 모달 범위와 분리됨. 기존 검색 폼 partial·입력창 autofocus·닫기·Esc·실행 버튼으로 포커스 복귀·body scroll lock·Turbo 이동/캐시 전 닫기를 유지함. 모바일 헤더의 책 찾기 버튼으로 모달을 열면 펼친 메뉴를 접고, 모달을 닫으면 책 찾기 버튼으로 포커스를 돌려줌
- Navbar 검색은 group_id를 전달하지 않고 검증된 search_origin만 복귀 경로로 보존함. 동아리의 현재 작성 폼은 공통 composer의 책 선택창을 사용하며, 검색 모달과 독립된 선택 문맥·동아리 인가를 유지함
- Library 검색은 공통 모달을 재사용하고 현재 서재 경로·책장·정렬을 검증된 search_origin으로 유지함. 모든 검색 모달은 GET 제출 후 같은 결과 페이지로 이동하며 결과·재검색 폼·pagination·서재 등록은 해당 페이지에 유지함. 직접 진입용 book_search_entry_path는 사용처가 없어 제거했으며 `/book_search`는 오류 복귀에도 계속 사용함
- 검색어가 없으면 입력 폼만 표시하고 외부 검색과 빈 결과 메시지는 생략함. 같은 폼으로 다시 검색하면 group_id·최초 출발 화면을 유지하며 page를 전달하지 않아 첫 페이지에서 시작함
- 전역 책 검색은 동아리에서 열어도 개인 작성 문맥으로 진입함. 명시적인 group_id는 상세·등록·작성에 유지하고 서버에서 인가함. 현재 책 상세 폼에는 구형 개인/동아리 게시 위치 selector가 없으며 기존 서재 등록은 중복 생성하지 않음
- 검색 페이지의 출발 화면은 `search_origin`, 상세/lookup/등록에서 돌아갈 검색 결과는 `return_to`로 구분함. 검색어·페이지·group_id와 검증된 출발 문맥을 유지하며, 상세에서 검색 결과로 돌아온 뒤 출발 화면으로 복귀할 수 있음
- 두 문맥은 기존 `validated_jjaek_return_path`의 경로·권한 검사를 사용함. 검색 결과 경로의 `search_origin`만 한 단계 검증·보존하고 추가 중첩은 제거함. 출발 문맥이 없으면 해당 동아리 또는 본인 서재로 복귀함
- 결과 카드의 Turbo 등록 성공 응답은 전달받은 검색 결과 경로를 명시적으로 다시 사용하며, HTML 등록·redirect도 유지함
- 외부 검색 결과에는 로그인 사용자에 묶인 30분 유효 서명을 발급하며, 미등록 책의 `책 상세 보기`는 저장 없이 읽기 전용 미리보기를 표시함
- 일반 검색의 신규 Book은 검증된 검색 결과를 `서재에 담기` 할 때 BookshelfEntry와 함께 등록하며, 기존 Book 메타데이터는 변경하지 않음
- 통합 첨부용 `/book_search?attachment=1`은 일반 검색과 같은 공통 결과 카드·대형 표지를 사용하고 하단에 `추가`와 독립적인 `책장에 담기`를 표시한다. 독자용 결과 카드에는 ISBN을 표시하지 않지만 내부 식별에는 사용한다. 임시 선택은 `JjaekBooksController`와 `BookSelection`이 처리하며 `selected_books[]`의 순서·30분 참조 검증과 완료/취소 복원을 유지한다. 첨부 선택에 따른 Book 저장은 최종 게시에서 수행하며 명시적인 서재 등록과 독립적이다
- 첨부용 검색의 서재 등록은 `jjaeks/attachment_shelf`와 기존 등록 form·책장 선택 모달을 재사용하고 `bookshelf_entry_source=jjaek_attachment_search`로 제출한다. 성공 시 `attachment_search_shelf_` 영역과 flash만 갱신하며, 기존 작성 폼의 `attachment_shelf_` ID와 구분한다. 모달 form은 실제 모달 오류 ID를 사용자·등록 출처에 묶어 서명한 `shelf_error_target`을 전달한다. 실패 시 서명 검증을 통과한 오류 영역만 갱신하여 열린 모달·책장 선택·작성·첨부·검색 문맥을 보존한다. 검증되지 않은 target은 사용하지 않으며 모달 밖 첨부 등록 실패의 flash 응답은 유지한다
- 검색 등록은 유효한 canonical ISBN(ISBN-10의 978 변환 또는 ISBN-13)을 우선 식별자로 사용하고, ISBN이 없으면 검증된 외부 URL을 사용함. 두 식별자가 다른 Book을 가리키면 오류로 처리하며, DB 고유 인덱스로 동시 중복 등록을 방지함
- 외부 책 주소와 썸네일은 HTTP/HTTPS 및 유효한 호스트만 허용하고, 무효한 썸네일은 기본 표지를 사용함. 운영 DB에는 고유 인덱스 배포 전 별도 중복·충돌 감사가 필요함

관련 코드:
- controller: app/controllers/book_searches_controller.rb
- service:
  - app/services/book_searches/search_service.rb
  - app/services/book_searches/kakao_adapter.rb

### 8. 책 상세의 서재 미등록 상태

- 현재 사용자의 `BookshelfEntry`가 없어도 상세 열람과 인가된 짹 작성은 가능함. 독서 상태·스티커 편집은 서재 등록 후에만 제공함
- 이 상태에서 `서재에 담기`를 할 수 있음
- 타이틀 카드 아래의 책장에 담기 버튼으로 모달을 열고 단일 라디오 배지로 책장을 선택한다. 기본 책장 “내 책장”이 우선 선택되며 기존 등록 경로·search_result_token·group_id·return_to를 유지한다

---

## 공통 책 썸네일 정책

- 책 썸네일은 `app/views/books/_thumbnail.html.erb` 공통 partial을 사용한다.
- 책 표지는 사진처럼 crop해서 꾸미는 대상이 아니라, 책 정보를 전달하는 이미지로 본다.
- thumbnail이 있는 경우에는 고정 세로형 wrapper에 억지로 맞추지 않는다.
- thumbnail 이미지는 max-height / max-width 안에서 원본 비율을 유지해 자연스럽게 표시한다.
- 이미지를 wrapper에 맞추기 위해 찌그러뜨리거나 강제로 crop하지 않는다.
- 기본 object-fit은 `object-contain`을 사용한다.
- 표지 없음 fallback일 때만 size별 고정 박스를 사용한다.
- 화면별 크기는 partial의 `size` 옵션으로 조정한다.
- Kakao 썸네일 URL은 임의 크기 치환 없이 API 응답값을 우선 사용한다.
- crop이 필요한 별도 UI가 생기면 기본 정책이 아니라 명시적 옵션으로 분리한다.

---

## Jjaek 문맥

현재 통합 구조는 `docs/specs/unified_jjaeks.md` 6·14절을 따른다.

- `JjaekBookAttachment`/`jjaek_book_attachments`가 Jjaek과 Book의 순서 있는 연결을 담당한다.
  `attached_books`가 유일한 책 조회 association이며 본문과 선택적 책 0~5권을 함께 저장한다.
- Jjaek의 `book_id`, `recommendation`, `book_attachments_migrated`는 `20261108000000`에서 제거한다.
  기존 migration은 수정하지 않으며 추천 연결 생성 → 백필 → rename → 컬럼 제거 순서로 적용한다.
- `legacy_source_kind`는 기존 원문 삭제 snapshot 생성에만 사용하는 역사적 메타데이터다.
  현재 게시물 유형 판별에는 사용하지 않는다. 기존 `quoted_source_kind` 등 snapshot 값은 보존한다.
- 첨부의 `visible_on_tombstone`은 기존 book_id와 일치했던 연결에만 전환 시 true로 기록한다.
  과거 단일 책짹 tombstone은 그 책 정보를 유지한다. 새 첨부는 false이며 삭제 후 책 정보가 새로 표시되지 않는다.
  다시짹 tombstone에는 자신의 책 정보를 표시하지 않는다. 첨부 교체는 기존 표시 marker도 제거한다.
- 개인 다시짹 A의 원문 삭제 후 작성자 전용 전환과 B/C의 원문 식별 정보 제거·독립 토론 보존을 유지한다.
  두 사람 전용 대화·Group membership·숨김 및 살아 있는 인용 원문의 권한 재검사는 기존 Pundit 경계를 따른다.
- 작성·수정은 공통 인라인 Rails form과 `selected_books[]`를 사용한다. 서재 등록은 첨부의 선행 조건이 아니다.
  책 상세도 `Book#attached_jjaeks`로 조회하며 단일 book_id fallback은 없다.
- `jjaek-photos` 작성·수정 요청은 `X-Jjaek-Composer: true`로 저장 완료 응답을 요청한다.
  서버는 저장 성공 후에만 `204`와 `X-Jjaek-Saved-Location`을 반환하며, 클라이언트는 초안·파일 참조를
  정리한 뒤 해당 주소를 Turbo로 방문한다. 인증 실패 redirect는 초안을 유지하며 일반 HTML 저장 요청은 기존 `303`을 유지한다.
- 짹·다시짹 수정 화면은 콘텐츠 ID로 Web Lock을 요청한다. 짹 행을 잠근 뒤 `edit_version`을 비교하며 동아리 짹은 그 전에 Group을 잠근다. 본문·공개 범위·도서·사진 변경과 버전 증가를 함께 커밋한다. 버전 충돌 시 서버는 기존 저장 내용과 첨부를 보존하고 공통 alert와 함께 최신 상세로 보낸다. 사진 composer는 `409`와 `X-Jjaek-Conflict-Location`을 받으면 메모리 초안을 지우고 최신 상세를 방문한다. 일반 HTML 폼은 303으로 이동한다.
- `JjaekBooksController#index/create/destroy`는 임시 책 선택을 담당한다. `BookSelection`은 문맥 인가,
  사용자 바인딩·만료 검증과 캐시 참조 해석을 공유하고 최종 저장은 JjaeksController/model이 담당한다.
- `book-selection` Stimulus와 permanent 선택창은 검색·선택 완료·취소 snapshot 복원·본문 유지와 revision 응답 보호를 담당한다.
  `/recommendation_books`와 이전 책 상세 quote 입력/게시 위치 selector 경로는 제거했다.
  외부 검색 중에는 Book을 만들지 않고 최종 저장 시 기존 Book 재사용·메타데이터 보존·원자성을 유지한다.
- 검색·발견·관리자 화면은 첨부 권수로 콘텐츠 유형을 나누지 않는다. 관리자 유형은 짹·동아리짹·다시짹·댓글이다.
  복귀 URL은 인가된 경로와 허용 필터만 소비하며 중첩 `return_to` 같은 화면 metadata는 게시물 데이터로 전달하지 않는다.

ReJjaek은 원문을 복사하지 않고 `quoted_jjaek`으로 참조한다.
원문이 수정되면 quoted block도 최신 원문을 보여준다.
개인·동아리 짹과 다시짹은 첨부 유무와 무관하게 같은 Jjaek lifecycle/moderation 의미를 공유하며,
각 context는 read/create 범위를 정하지만 hidden/deleted 상태 의미를 바꾸지 않는다.
모든 Jjaek은 권한 범위에서 본문을 수정할 수 있고 실제 본문 수정 시각만 표시하며 수정 이력 전체 조회는 제공하지 않는다.
댓글이 없는 Jjaek 삭제는 hard delete하고, persisted 댓글이 있으면 본문을 제거한 tombstone과 기존 댓글을 보존한다.
삭제된 Jjaek에는 새 댓글·좋아요·ReJjaek과 기존 댓글 수정을 허용하지 않는다. tombstone과 기존 댓글은 원래 context의
열람 범위 안에서 읽고, Comment 작성자의 자기 삭제와 살아 있는 Comment의 moderation을 각 권한에 따라 수행한다. 개인 짹의 기존 좋아요 철회는 해당 개인 문맥의 권한을 적용한다. 동아리 짹의 tombstone에서는 좋아요 추가·취소를 차단한다.
원문이 삭제되지 않았지만 현재 사용자에게 보이지 않으면, 해당 사용자에게는 ReJjaek도 조회 시점 권한 기준으로 비노출한다.
source hidden 또는 friendship·visibility·Group context 변화로 현재 read 권한을 잃은 경우에도 기존 ReJjaek 관계를 보존하며,
과거 접근 사실로 우회하지 않는다. source hidden은 restore 가능한 노출 제한이고 이 경우 ReJjaek을 자동으로 private 전환하지 않는다.
원문이 hard delete되거나 tombstone되면 개인 다시짹 A는 원문 연결을 끊고 `private_jjaek`으로 전환한다.
이후 다시짹 작성자 본인에게만 보이며 quoted block 위치에는 “원문이 삭제되었습니다.”를 표시한다.
deleted-source A는 원문 종류와 삭제 시각을 보존하고 기존 원문 작성자 이름은 삭제한다.
원문 본문/책 메타/avatar snapshot은 저장하지 않는다. 공개 화면에는 placeholder를 표시하지 않는다.
deleted-source A 자체는 삭제된 Jjaek이 아니므로 작성자는 일반 personal Jjaek과 같은 수정·삭제 lifecycle과
살아 있는 Jjaek에 허용되는 Comment·Like interaction을 계속 사용할 수 있다.
동아리 다시짹 B·C는 원문 연결과 식별 정보를 제거하되 게시물 본문과 독립 댓글·좋아요를 보존한다.
이후 원문 접근 권한 대신 목적지 동아리의 현재 접근 권한과 게시물 자체의 숨김·삭제 상태를 적용하고,
인용 카드에는 원문 삭제 사실만 표시한다.
동일 사용자는 같은 원문을 개인 공간에 한 번, 각 목적지 동아리에 한 번씩 다시짹할 수 있으며,
동일 사용자·원문·목적지 중복 요청은 새 ReJjaek을 만들지 않는다.
다른 사용자가 같은 원문을 ReJjaek하는 것은 허용한다.

---

## 권한 / visibility 구조 (상세는 별도 문서)

현재 구현의 권한 구조와 visibility 상세는 아래 문서를 함께 본다.

- 권한 구조: `docs/architecture/authorization.md`
- visibility 구조: `docs/architecture/jjaek_visibility.md`

---

## 권한 처리 구조

- Pundit policy 사용
- controller → authorize / policy_scope
- view는 결과만 소비

핵심 위치:
- app/policies/*
- UsersController
- JjaeksController

세부 권한 규칙은 `docs/architecture/authorization.md`를 본다.

---

## 데이터 책임 분리

- BookshelfEntry
  - 사용자 책의 현재 책장 배치와 책장 안 순서
  - 목록 화면은 별도로 제공하지 않으며, 대표 서재 화면은 `/users/:user_id/library`를 사용한다

- UserBook
  - 사용자·책별로 유일한 개인 독서 기록
  - 독서 상태와 `UserBookSticker` 연결은 배치를 제거해도 보존하며 다시 담을 때 재사용한다

- Bookshelf
  - 책장 이름 / visibility
  - 기본 책장 여부
  - 기본 책장은 직접 삭제하거나 이름을 변경할 수 없음

- Jjaek
  - 글 / 공개 범위

- BookActivity
  - 책 관련 활동 이벤트 기반

`BookActivity`는 개인 BookshelfEntry 배치를 새로 생성할 때 `added_to_shelf`를 기록한다.
상태·스티커의 실제 변경은 저장 1회당 `bookshelf_entry_updated` 한 건으로 기록하며 무변경·현재 배치 중복 등록·책장 이동은 활동을 생성하지 않는다.
홈·프로필 피드는 연결된 항목의 추가 활동만 표시하고, 책 상세의 `책친구의 독서 활동`은 허용된 상태·스티커 변경도 표시한다.
BookshelfEntry 제거 시 활동 행은 보존하고 배치 연결만 해제한다. 연결이 해제된 활동은 다시 담은 뒤에도 표시하지 않는다.
프로필은 self / accepted book_friend, 홈은 self / 소식받는 accepted book_friend 관계를 유지하며,
다른 사용자의 활동은 연결된 항목의 현재 책장이 public/book_friends인 경우에만 표시한다.
private 변경 또는 private 책장 이동은 과거 추가 활동에도 즉시 적용된다.
책 상세에서는 별도 `책친구의 독서 활동` 영역에 표시한다.
생성·조회·삭제의 canonical 기준은 `docs/specs/book_activity_mvp.md`를 따른다.

→ 현재 상태, 본문 콘텐츠, 피드용 이벤트는 분리된 모델에서 관리한다

---

## 작성 흐름

### 1. accepted 책친구의 타인 프로필에서 짹 작성

UsersController#show
→ Jjaek.new (profile_jjaek)
→ POST /jjaeks
→ JjaeksController#create

---

### 2. 책에서 짹 작성

BooksController#show
→ Jjaek.new (book context)
→ POST /jjaeks
→ JjaeksController#create

---

### 3. 게시물 문맥과 복귀 경로

- `JjaeksHelper`는 기존 문맥 문장에 동아리 배지와 받는 사람·원문 작성자의 프로필 썸네일을 구성한다.
- 게시물 링크와 작성·수정 흐름은 단일 `return_to`를 전달한다. helper에서 허용된 내부 GET route, query key와 현재 Pundit 접근 권한을 검증하고, `JjaeksController`는 개인 작성·수정의 상세 redirect에도 검증된 출처를 유지한다.
- 돌아가기 표현은 `shared/back_link`를 사용한다. 발견·알림, 서재·책 검색 결과도 명시적 허용 경로로 검증한다. 상세에서 시작한 moderation은 `GroupContentReturnContext`의 상세 복귀 문맥을 사용하고 기존 `group_content` 목록 직접 복귀는 유지한다. 삭제 시에는 변경 후 목적지를 다시 검증하여 삭제된 상세로 복귀하지 않는다.
- 세부 표시와 복귀 정책은 `docs/specs/bookjjaek_reboot_spec.md`를 따른다.

---

## 상호작용 / ReJjaek 참고

- 댓글 / 좋아요 권한 상세는 `docs/architecture/authorization.md`를 본다
- ReJjaek visibility 제약 상세는 `docs/architecture/jjaek_visibility.md`를 본다
- A·B·C 공유 경로와 원문 삭제 후 처리 기준은 `docs/specs/group_sharing_requotes.md`를 본다
- ReJjaek 목록 조회 기준은 `docs/specs/requotes_mvp.md`를 본다
- 원본 카드의 통합 다시짹 진입점에는 반복 화살표를 표시한다. 조회 가능한 일반/제한 카드가 있으면 다시짹 횟수도 표시한다. 피드와 상세 카드가 같은 진입점을 사용한다.

Turbo 1차 적용 상태:

- 좋아요는 count/button 영역만 갱신한다.
- 댓글은 상세 페이지와 home/profile/book/group inline comments panel에서 panel과 count/action 영역을 갱신한다.
- 인라인 댓글 수정은 `comment-edit`로 댓글 ID별 Web Lock을 획득한다. 기존 동아리·댓글 행 잠금과 재인가 안에서 `edit_version`을 비교한다. 422 응답은 제출한 폼을 다시 렌더링하고 기존 Web Lock을 이어받는다. 저장 성공은 요청한 패널을 교체하고, 충돌은 공통 flash와 함께 짹 상세로 303 리다이렉트한다.
- 상세 페이지 ReJjaek 목록은 detail panel만 갱신한다.
- flash는 stable wrapper 기반으로 일부 Turbo 성공 응답에서 갱신된다.
- notification badge는 navbar 서버 렌더링 시 표시하며, 미읽음 개수가 0이면 wrapper만 렌더링한다.
- relationships hub의 핵심 관계 action은 탭 건수와 선택 목록을 포함한 `relationships-panel`을 갱신한다. 마지막 페이지 소멸 시 유효한 페이지로 303 redirect한다.
- 책 검색 결과의 `서재에 담기` 성공 케이스는 해당 result card만 갱신한다.
- bookshelf 관련 Turbo화는 현재 HTML fallback 흐름을 유지하며, 구현된 DnD와 별도로 검토한다.

---

## 목록 로딩 (A12 / A04 / A11)

- 홈·프로필 혼합 활동과 `/groups`·동아리 상세·책 상세(개인/동아리)의 Jjaek 목록은
  `FeedPage`를 사용한다. 현재 policy scope에 서명된 timestamp/type/id cursor를 적용하며 소스당 최대 21개,
  화면당 최대 20개만 반환한다. 표시 페이지의 짹만 공통 카드 준비 메서드에 전달해 카드 요약, 독서 상태, 다시짹 횟수를 준비한다.
- `feeds` partial과 `infinite-scroll` Stimulus controller가 IntersectionObserver로 다음 링크를 요청한다.
  GET·cursor·Turbo Stream 형식·`X-Feed-Pagination: true`를 모두 만족할 때만 공통 `feed_page_request?`가
  추가 조회로 판별해 카드 append·로딩 안내 replace를 반환한다. 중복 요청·종료·오류 재시도를 처리한다.
  대상 다섯 화면의 `prepare_feed_response_format`은 나머지 Turbo Stream 형식 요청을 HTML로 렌더한다.
  일반 방문·폼 리다이렉트·HTML 다음 링크는 기존 전체 화면을 제공하며 avatar preload는 유지한다.
- 다시짹 목록은 기존 일반/제한 scope의 ID 합집합을 count·정렬·20개 단위 번호형 페이지 처리한 뒤
  해당 ID만 hydrate한다. 현재 페이지에서 본문을 읽을 수 있는 짹만 공통 카드 준비 메서드에 전달한다.
  index와 detail-only Turbo panel은 같은 페이지 경계를 쓰며 제한 카드 정책을 유지한다.
- 책 검색(A11)은 기존 로컬 DB/Kakao API 페이지별 조회와 이전/다음 링크를 유지한다.
- 정책·cursor의 동시 변경 한계와 검증 기준은 `docs/specs/group_activity_feed.md` A12 및 `docs/specs/requotes_mvp.md` A04를 따른다.

---

## 테스트 구조

- request spec: 사용자 흐름
- model spec: 도메인 규칙
- policy: 권한 검증

관련 문서:
- docs/testing/rspec_strategy.md

---

## 관련 문서

- 작업 규칙: AGENTS.md
- 현재 구현 요약: docs/architecture/current_system.md
- 권한 구조: docs/architecture/authorization.md
- visibility 구조: docs/architecture/jjaek_visibility.md
- 기능 spec: docs/specs/*
- 제품/도메인 기준: docs/specs/bookjjaek_reboot_spec.md
- 과거 리부트 계획: docs/archive/reboot_plan.md (참고용)
- 리팩토링: docs/refactor/*
- 테스트 전략: docs/testing/rspec_strategy.md
