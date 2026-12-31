# Jjaek Visibility Architecture

## 목적

이 문서는 checkjjaek4에서 Jjaek visibility 구조와 그 적용 범위를 정리하기 위한 architecture 문서다.

이 문서는 아래를 설명한다.

- `public_jjaek`
- `book_friends`
- `private_jjaek`
- 각 visibility의 의미
- 작성 위치별 선택 가능 범위
- 조회 가능 범위
- ReJjaek visibility 제약

visibility는 1차 조건이고, 최종 판단은 policy / policy_scope가 담당한다.

이 문서는 새로운 공개 범위 정책을 정의하지 않는다.
현재 구현은 `docs/architecture/current_system.md`,
목표 상태와 제품 정책은 관련 spec 문서를 기준으로 읽는다.

---

## Jjaek visibility 종류

현재 시스템에서 사용하는 visibility 값은 아래 세 가지다.

- `public_jjaek`
- `book_friends`
- `private_jjaek`

관련 위치:

- `app/models/jjaek.rb`

---

## 각 visibility의 의미

아래 enum 의미는 일반 개인 Jjaek 기준이다. 타인 프로필 대화는 저장값보다
작성자·대상자 두 사람 전용 접근 규칙을 우선하며, Group은 기존 동아리 접근 정책을 따른다.

### `public_jjaek`

- 전체 공개를 의미한다

### `book_friends`

- 작성자의 책친구에게 공개되는 범위를 의미한다

### `private_jjaek`

- 작성자 본인만 볼 수 있는 범위를 의미한다

---

## 작성 위치별 선택 가능 범위

| 작성 문맥 | 선택과 읽기 경계 |
| --- | --- |
| 홈·일반 책 상세 | 개인 Jjaek의 세 visibility를 선택. 책 상세는 서재 등록을 작성 전제로 요구하지 않음 |
| 본인 프로필 | 일반 작성은 홈에서 진행. 프로필 자체가 읽기 권한을 넓히지 않음 |
| 타인 프로필 대화 | 공개 범위 선택 없이 작성자·대상자 두 사람 전용. 신규 작성만 accepted 책친구 관계 요구 |
| 동아리·동아리 책 상세 | 개인 visibility UI 없이 현재 동아리 읽기·쓰기 정책 적용 |

`target_user_id != user_id`인 대화는 저장된 visibility나 첨부 유무보다 두 사람 전용 규칙이 우선한다.
제3자는 양쪽 모두와 책친구여도 본문·댓글·첨부 책 정보를 볼 수 없다. 관계 해제 후에도 당사자는 과거 대화를 읽는다.
조작된 visibility 입력으로 대화를 공개할 수 없으며 기존 visibility를 일괄 변경하지 않는다.
Group의 내부 enum 저장값은 동아리 공개 범위를 뜻하지 않는다. Group lifecycle·membership·운영 정지와
게시물 숨김 상태를 별도로 검사한다. [groups_mvp.md](../specs/groups_mvp.md)를 따른다.

## 조회와 첨부 정보의 권한

- A17 사진의 원본/Variant는 로그인과 `JjaekPolicy#view_photos?`(부모 show + 원문 열람 + 미삭제)를 매 요청 검사한다.
  부모별 첨부 ID로 조회하며 Active Storage 기본 공개 라우트는 비활성화한다. 인증 중계는 private/no-store다.
  원문 사진을 다시짹에 복사하지 않는다. 상세 정책은 [A17 명세](../specs/jjaek_photos_a17.md)를 따른다.

- 단건은 `JjaekPolicy`, 목록은 화면별 Pundit scope를 적용한다. 홈·프로필·책 상세·검색·발견의 범위를 같게 만들지 않는다.
- 숨김 짹·댓글의 원문은 화면별 읽기 범위 안에서 대상별 policy로 판단한다. 현재 동아리 관리자는 숨김 조치 권한에 관계없이 타인의 원문과 작성자·첨부 및 허용된 인용 요약을 읽는다. 일반 구성원에게는 타인의 숨김 대체 표시와 공개 사유를 제공한다. [권한 구조](authorization.md)를 따른다.
- 짹은 하나의 모델이며 선택적 책 0~5권을 `JjaekBookAttachment`로 연결한다. 별도 추천짹 유형은 없다.
  첨부된 Book의 제목·표지·링크·건수는 부모 짹의 읽기 권한을 따른다. 첨부가 서재 등록이나 책장 정보 열람을 허용하지 않는다.
- 검색·태그는 통합 짹과 다시짹을 권한 범위에서 조회하며 댓글을 검색하지 않는다. 발견은 개인 전체 공개 원본 중
  첨부 유무로 분류하고 두 사람 전용 대화·다시짹·숨김/삭제를 제외한다. 관리자 조사 scope는 일반 조회로 확장하지 않는다.
- 독서 상태·스티커는 단일 첨부 Book과 작성자의 관계를 `BookshelfEntryPolicy::ReadingStateScope`로 별도 확인한다.
- 댓글을 남기는 tombstone은 원래 읽기 권한을 유지한다. 기존 단일 책짹은 전환 시 표시한
  `visible_on_tombstone` 연결만 표시하고 통합 이후 첨부 책 정보는 삭제 후 새로 노출하지 않는다.
  다시짹 tombstone에는 자신의 책을 표시하지 않는다. `legacy_source_kind`와 과거 snapshot은 현재 유형·권한 판별용이 아니다.

상세 구조는 [current_system.md](current_system.md), [authorization.md](authorization.md),
현행 첨부 정책은 [unified_jjaeks.md](../specs/unified_jjaeks.md)를 따른다.

---

## ReJjaek visibility 제약

현재 구현의 visibility 흐름은 아래와 같다. A·B·C 공유 경로와 원문 삭제 후 처리의 canonical 정책은
`../specs/group_sharing_requotes.md`, 다시짹 목록 조회와 노출 범위는 `../specs/requotes_mvp.md`를 따른다.

- `private_jjaek` 개인 원문은 인용할 수 없다. 비공개 동아리 원문은 같은 동아리의 현재 읽기·쓰기 권한 안에서 인용할 수 있다
- 타인 프로필 대화는 어떤 저장 visibility여도 새 개인 다시짹·동아리 공유를 할 수 없다.
  기존 인용은 보존하고 원문의 두 사람 전용 읽기 권한을 재검사한다. 원문 삭제 후 처리는 아래 기존 A/B/C 정책을 유지한다.
- ReJjaek은 원문보다 넓은 공개 범위를 가질 수 없다
- quoted Jjaek 접근 권한은 조회 시 다시 검사한다
- ReJjaek은 원문을 복사하지 않고 참조하므로, 원문 수정 시 quoted block도 최신 원문을 보여준다
- 원문 또는 ReJjaek 본문이 실제 수정된 시각을 표시하며 수정 이력 전체 조회는 제공하지 않는다
- 살아 있는 원문에 대한 visibility 변경·관계 변경·숨김 등 접근 권한 상실은 원문 삭제와 구분한다. 관계를 유지한 채 해당 사용자에게 ReJjaek을 비노출하고 자동 private 전환하지 않으며, 권한 회복이나 복구 뒤 현재 권한으로 다시 판단한다
- 원문이 hard delete되거나 댓글을 보존하는 tombstone이 되면 개인 다시짹 A는 원문 연결을 끊고 `private_jjaek`으로 전환해 작성자 본인에게만 보존한다
- deleted-source A는 다시짹 작성자 본인에게만 원문 삭제 사실을 표시한다. 원문 종류와 삭제 시각은 보존하고 원문 작성자 이름은 삭제한다. 원문 본문/책 메타/avatar snapshot은 저장하지 않으며 공개 화면에는 placeholder를 표시하지 않는다
- 동아리 다시짹 B·C는 원문 연결과 원문 식별 정보를 제거하되 독립 본문·댓글·좋아요를 보존한다. 이후 목적지 동아리 접근 권한과 게시물 자체 상태로 노출하며, 동아리 안에서는 원문 삭제 사실만 표시한다
- 원문 자체가 ReJjaek이면 중첩 ReJjaek은 허용하지 않는다
- 동일 사용자는 같은 원문을 개인 공간에 한 번, 각 목적지 동아리에 한 번씩 다시짹할 수 있다. 해당 목적지에 이미 다시짹했다면 새 버튼을 보여주지 않는다

관련 위치:

- `app/models/jjaek.rb`
- `app/policies/jjaek_policy.rb`

---

## 댓글 / 좋아요와 visibility의 관계

현재 구현 기준:

- 댓글과 좋아요는 부모 Jjaek을 볼 수 있는 사용자만 가능하다
- 즉, 상호작용 가능 범위는 부모 Jjaek visibility와 접근 가능 범위를 넘을 수 없다
- 과거 프로필 대화의 제3자는 자기 댓글 삭제·좋아요 철회만 예외적으로 허용한다.
  기존 상세 URL의 최소 정리 화면과 DELETE 응답은 대화 본문·다른 댓글을 노출하지 않는다.

동아리 댓글은 부모 동아리 Jjaek의 열람 권한을 상속하며 active member만 작성·수정할 수 있다.
동아리 좋아요는 부모 Jjaek의 열람 권한을 상속한다. 새 좋아요는 active 동아리의 active member만 만들 수 있고,
현재 부모 Jjaek을 볼 수 있는 사용자는 상태가 달라진 뒤에도 기존 자기 좋아요를 철회할 수 있다.
상세 동아리 댓글 정책은 `docs/specs/groups_mvp.md`를 본다.
