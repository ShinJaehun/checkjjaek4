# Moderation MVP Policy

## 상태와 목적

이 문서는 Checkjjaek4의 SNS moderation MVP canonical spec이다.

현재 구현 상태는 `docs/architecture/current_system.md`, 현재 서버측 권한은
`docs/architecture/authorization.md`를 따른다. 이 문서는 구현된 moderation의 불변 조건과
아직 남은 구현 정책을 구분해 기록하며, 아직 존재하지 않는 schema·class·method 이름을 확정하지 않는다.

Checkjjaek4는 일반 사용자가 가입해 짹·책짹·댓글·동아리 콘텐츠를 작성하는 공개 SNS다.
Classroom의 실제 교사·학생 사용 전에 운영자가 검색·제한·복구하고 그 근거를 감사할 수 있는 최소 기반을 마련한다.

---

## 일반 사용자와 managed student account

- 일반 자가 가입 User는 기존 공개 SNS 기능을 계속 사용할 수 있다.
- 기존 User의 Teacher 자격 부여·회수는 global admin이 수행하는 독립적인 자격 관리 조치이며 계정 정지·복구 등의 moderation과 구분한다.
  세부 권한과 감사 이력은 [교실 명세](classrooms.md)를 따른다.
- 학생 계정(`managed student account`)은 담당 교사가 등록하고 관리하는 독립 `Student` 모델이며 하나의 Classroom에 직접 소속된다.
  이 계정에 적용하는 정책은 일반 User의 나이나 실제 학생 신분과 무관하다.
- managed student account는 일반 공개 짹·책짹을 작성하지 않는다.
- 공개 프로필 활동, 동아리 생성·가입, 일반 사용자 대상 짹 작성에 참여하지 않는다.
- 작성과 상호작용은 소속 Classroom 문맥으로 제한한다.
- Classroom 콘텐츠를 일반 SNS에 노출하거나 이관하지 않는다. 학생 계정의 일반 User 승격·연동과 다른 교실로의 계정 및 독서 기록 이전을 제공하지 않는다.
- 학생 계정·인증과 교실의 확정된 정책은 [교실 명세](classrooms.md)를 따른다.

---

## 본인 탈퇴와 운영자 정지

### 본인 탈퇴

- 현재 `withdrawn_at` 기반 terminal withdrawal과 익명화 정책을 유지한다.
- 사용자가 요청하는 비가역적 lifecycle이다.
- 기존 withdrawal service의 관계 정리와 tombstone 의미를 운영자 제재에 재사용하지 않는다.

### 운영자 정지

- `suspended_at`으로 표현하며 `withdrawn_at` 탈퇴와 별개의 가역적 moderation 상태다.
- 정지 중에는 로그인과 모든 신규 mutation을 차단한다.
- 새 로그인은 차단하고, 이미 로그인된 session도 다음 일반 요청에서 종료한다.
- 올바른 비밀번호를 확인한 정지 사용자에게만 일반 인증 실패와 구분되는 상태와 현재 공개 사유를 안내한다.
- 기존 콘텐츠·관계·Group membership·Group 관리자 연결은 보존한다.
- 정지를 해제하면 기존 계정 상태로 돌아갈 수 있다.
- 정지만으로 기존 콘텐츠를 자동 숨김 처리하지 않는다.
- 정지된 사용자가 group admin이어도 Group을 자동 정지하거나 관리자 권한을 자동 이전하지 않는다.
- Group 정지나 관리자 이전은 global admin이 별도 조치로 판단한다.
- 교사 계정 정지 시 담당 active Classroom은 운영 정지되고 pending Classroom의 승인은 차단된다.
  계정 정지 해제로 Classroom을 자동 복구하지 않으며 상세 규칙은 [교실 명세](classrooms.md)를 따른다.
- `withdrawn_at`을 정지 구현에 재사용하지 않는다.
- global admin의 정지·복구는 User row lock 안에서 상태 변경과 append-only `ModerationAction` 생성을 한 transaction으로 처리한다.
- 단일 시스템 관리자 계정은 정지·복구 대상이 될 수 없다. 과거 계정 감사 이력은 보존한다.
- 복구 감사 row는 현재 미복구 suspend row를 `reversal_of`로 참조한다.
- admin User 상세의 계정 운영 이력은 가입, 모든 정지·복구 감사 row와 탈퇴를 최신순으로 보여준다. 같은 시각이면 정지·복구 감사 이력을 먼저 표시한다.
- 계정 운영 이력은 동아리·교실의 공용 운영 이력 카드 디자인을 사용한다. 가입·탈퇴는 흰색 카드로, 정지·복구는 조치와 조치 당시 역할 배지가 있는 노란색 카드로 표시한다. 공개 사유와 선택적 내부 메모는 카드 안의 작은 인용 박스에서 구분한다. 복구 화면의 현재 정지에도 같은 항목 디자인을 사용한다.
- admin User 상세는 현재 허용된 계정 정지 또는 복구 action link만 제공하고, 공개 사유와 내부 메모는
  `/admin/users/:user_id/account_suspensions/new` 또는 `/admin/users/:user_id/account_restorations/new`의
  독립 page에서 입력한다. button 노출, action page GET, 실행 POST는 각각 같은
  `UserPolicy#suspend?` 또는 `UserPolicy#restore?`를 사용한다.

#### 계정 정지 공개 사유

신규 계정 정지는 아래 predefined `public_reason` 중 하나를 선택한다.

| key | 공개 표시 |
| --- | --- |
| `repeated_policy_violations` | 반복적인 운영 정책 위반 |
| `spam_or_manipulation` | 스팸·비정상적 활동 |
| `harassment_or_threats` | 괴롭힘·위협 행위 |
| `privacy_or_deception` | 개인정보 침해·사칭·기만 |
| `serious_safety_violation` | 심각한 안전 정책 위반 |
| `other` | 기타 운영 정책 위반 |

suspend의 `internal_note`는 선택이다. restore에는 정지 사유와 별도의 공개 복구 사유를 자유 텍스트로 입력하고
`internal_note`는 선택한다. 기존 `ModerationAction`의 자유 텍스트 공개 사유는 변경하지 않는 legacy audit다.
새 key로 rewrite/migrate하지 않으며, 표시할 때 known key는 locale로 변환하고 legacy 자유 텍스트는 그대로 보여준다.
계정 보안 잠금/security lock은 moderation suspend와 다른 상태이며 이 범위에 포함하지 않는다.

### 영구 제재 `(후속 설계)`

영구 제재는 아직 구현하지 않는다. 재가입 방지를 위한 식별값은 최대 2년 보관 후 파기하는 방향으로 설계한다. 기존 개인정보 처리, 이의신청과 식별값 파기 절차 및 실제 시행 기준은 별도 구현에서 확정한다. 현재 일시 정지는 기존 계정 보존·복구 정책을 유지하며 이 보존 방향을 적용하지 않는다.

### moderation 범위와 용어

- **계정 정지 / 계정 복구**는 global admin이 현재 global admin이 아닌 `User`의 서비스 로그인과 신규 mutation을 제한·복구하는 현재 구현 기능이다.
- **동아리 활동 정지 / 동아리 활동 복구**는 group admin이 특정 `GroupMembership` 범위에서만 회원 활동을 제한·복구하는 기능이다. [GR-01A](account_group_lifecycle.md#gr-01a-동아리-접근-및-자기-콘텐츠-정리)에서는 active membership을 유지하고 읽기와 자기 짹·댓글 삭제만 허용한다. 좋아요의 추가와 철회는 이 삭제 권한에 포함하지 않는다. 개인 프로필·개인 콘텐츠·다른 Group·서재·로그인에는 영향을 주지 않으며 `User#suspended_at`을 재사용하지 않는다.
- **동아리 운영 정지 / 동아리 운영 복구**는 global admin이 `Group#operation_suspended_at`으로 Group 자체의 운영을 제한·복구하는 기능이다. 운영 정지 중 일반 콘텐츠 열람은 현재 회원으로 제한한다. group admin의 기존 자발적 운영 종료 lifecycle과 별도이며 Group 대상 append-only `ModerationAction`에 사유와 복구 연결을 남긴다.

동아리 활동 정지·복구는 별도 `moderation_status`와 `GroupMembership` 대상 append-only 감사 row를 사용한다. 동아리 이용 제한은 `GroupMemberBan` 현재 marker와 ban/unban 감사 row를 사용하며 membership을 종료하고 재참여를 차단한다. GR-01A에서 이용 제한 중에는 일반 콘텐츠 열람을 차단하되 자기 콘텐츠 삭제를 허용한다. 해제는 membership을 복구하지 않는다. 일반 membership의 탈퇴·내보내기와 Group의 자발적 운영 종료 lifecycle은 각각 별도 상태로 다룬다.
활동 정지는 현재 GroupMembership에만 적용된다. 자발적 탈퇴·내보내기·이용 제한으로 membership이 삭제되면 현재 정지 상태도 종료되며 감사 row는 보존한다. global admin은 Group membership moderation을 실행하지 않고 전체 이력을 조사하며 service-wide 제재는 User 계정 정지·복구로 수행한다.
계정 정지, 동아리 활동 정지와 동아리 운영 정지는 서로 자동 전파되지 않는다.
운영 정지되지 않은 `active` Group에서는 새 회원 활동 정지·이용 제한과 기존 조치의 복구·해제를 허용한다.
자발적으로 운영 종료된 `inactive` Group에서는 새 회원 moderation을 시작하지 않고 기존 활동 정지의 복구와 이용 제한 해제만 허용한다.
`pending_approval` 또는 operation suspended Group에서는 Group admin의 회원 moderation을 차단한다.

회원 관리 화면에서는 현재 활동 상태·공개 사유와 허용된 활동 정지 또는 복구 버튼을 표시하고,
사유 입력은 각각 독립된 canonical action page에서 수행한다. 버튼 노출, action page GET과
실행 POST는 동일한 `GroupMembershipPolicy#suspend_activity?` 또는 `#restore_activity?`를 따른다.
복구 page는 현재 정지 조치를 회원 운영 이력과 같은 표현으로 보여준다. 이 page는 JavaScript 없이 동작한다.

동아리 이용 제한·해제도 회원 관리 화면에는 현재 상태·공개 사유와 허용된 action 링크만 표시하고,
사유 입력과 실행은 독립된 canonical action page에서 수행한다. 이용 제한은 실행 전 존재하는
`GroupMembership`이 action target이므로 `/groups/:group_id/group_memberships/:group_membership_id/member_bans/new`를,
이용 제한 해제는 현재 `GroupMemberBan`이 action target이므로
`/groups/:group_id/group_member_bans/:group_member_ban_id/restorations/new`를 사용한다. 두 route의 비대칭은
membership을 삭제하는 ban과 ban marker를 삭제하는 unban의 서로 다른 domain 의미를 반영한다. action link,
GET과 POST는 각각 동일한 `GroupMembershipPolicy#ban_from_group?` 또는 `GroupMemberBanPolicy#unban?`를 따른다.
global admin 자격 자체는 두 권한을 부여하지 않으며 실제 해당 Group의 group admin인 경우에만 허용한다.
해제 page는 현재 ban action을 회원 운영 이력과 같은 표현으로 보여주며, 해제 후 membership은 자동 복구하지 않는다.
이 page들은 JavaScript 없이 동작한다.

운영·제재·감사 이력은 최신순으로 표시한다. 같은 시각에는 회원 운영 이력과 같이 제재 기록이 lifecycle 기록보다 먼저 오며, 같은 종류에서는 ID 내림차순으로 표시한다. 사용자 목록·타이틀 카드의 현재 역할·자격과 감사 이력의 조치 당시 역할은 공통 배지 디자인을 사용한다. 이력의 배지는 기존 조치 유형 또는 authority snapshot으로 확인한 역할에만 표시하며 실제 조치자와 시각은 별도로 표시한다. 회원 가입·탈퇴·제재 등 기록으로 조치 당시 권한을 확정할 수 없는 항목은 역할 배지 없이 기존 표시를 유지한다.

#### Group 운영 정지 공개 사유와 전체 이력

신규 Group operation suspension은 아래 predefined `public_reason` 중 하나를 선택한다.

| key | 공개 표시 |
| --- | --- |
| `repeated_policy_violations` | 반복적인 운영 정책 위반 |
| `facilitating_violations` | 정책 위반 활동 조장·방치 |
| `harassment_or_targeting` | 괴롭힘·공격 활동 조장 |
| `spam_or_manipulation` | 스팸·비정상적 운영 |
| `deceptive_operation` | 사칭·기만적 운영 |
| `other` | 기타 운영 정책 위반 |

operation suspend의 `internal_note`는 선택이다. restore에는 별도 공개 복구 사유를 자유 텍스트로 입력하고
`internal_note`는 선택한다. 기존 자유 텍스트 감사 row는 변경하지 않으며, known key의 locale 표시와
legacy 자유 텍스트의 원문 표시를 함께 지원한다. GroupMembership 활동 정지·복구와 GroupMemberBan의
공개 사유는 현재 자유 텍스트 정책을 유지한다.

Group 개설·자발적 운영 종료·재운영은 `GroupLifecycleEvent`의 lifecycle history이고, global admin의
operation suspend/restore는 Group 대상 `ModerationAction`의 platform moderation history다.
admin Group 상세에서는 두 의미를 합치지 않으면서 lifecycle event와 platform moderation action을
하나의 운영 이력으로 표시한다. 관리자 상세와 동아리 설정은 회원 운영 이력과 같이 최신순으로 표시한다. 시각이 같으면 운영 정지·복구 기록을 lifecycle 이력보다 먼저 표시하고, 같은 종류에서는 이력 ID 내림차순으로 정렬한다. 최초 승인은 ‘개설 승인’으로 표시하고 시스템 관리자 이름에는 내부 사용자 ID를 붙이지 않는다. 각 항목에는 action, 실제 actor, 공개 사유, 선택적 내부 메모, 시각을 표시한다.
이력은 공용 카드로 표시한다. 플랫폼 운영 정지·복구 기록에는 노란색 배경과 테두리를, lifecycle 이력에는 흰 배경과 회색 테두리를 사용한다. 제목은 ‘운영 종료’, ‘재운영’, ‘운영 복구’처럼 행위를 표시하며 조치자의 역할은 별도 배지에 표시한다.
현재 Group admin은 동아리 관리 화면에서 lifecycle event와 과거 platform operation suspend/restore의 공개 이력·공개 사유를 확인하지만 platform 내부 메모는 볼 수 없다.
일반 회원에게는 허용된 현재 운영 정지 상태와 공개 사유만 제공하며 과거 전체 운영 이력은 노출하지 않는다.

Group 운영 정지·복구의 admin inventory/detail에서는 현재 허용되는 action button만 제공하고,
실제 공개 사유와 내부 메모는 독립된 canonical action page에서 입력한다.
button 노출, action page GET, 실행 POST는 같은 `GroupPolicy#suspend_operation?` 또는
`GroupPolicy#restore_operation?`을 따른다. 이 페이지는 JavaScript 없이 동작하며,
향후 modal은 같은 form의 progressive enhancement로만 사용한다.

---

## 작성자 삭제와 운영자 숨김

### 작성자 삭제

- 현재 Jjaek의 hard delete/tombstone 정책과 Comment의 삭제 정책을 유지한다.
- 작성자가 자신의 콘텐츠 lifecycle을 종료한 상태다.

### 운영자 숨김

- 작성자가 아닌 운영자가 콘텐츠 내용을 수정하거나 작성자 대신 삭제하지 않는다.
- 원문을 보존한 별도의 가역적 moderation 상태로 처리한다.
- Jjaek hide는 글의 존재를 삭제하지 않고 본문을 가리는 조치다. platform-origin과 group-origin 모두
  기존 read boundary 안에서는 원문 대신 authority별 placeholder와 기존 읽기 맥락을 보존하되 새 mutation 권한은 추가하지 않는다.
- 숨겨진 짹과 댓글의 작성자 이름·썸네일·프로필 링크 등 식별 정보는 기존 원문 열람 범위에 있는 시스템 관리자, 해당 동아리의 현재 관리자, 작성자 본인에게만 표시한다.
  다른 열람자의 HTML과 Turbo 응답에는 작성자 식별 정보를 포함하지 않는다. 숨김 조치 주체와 첨부 여부에 관계없이 같은 기준을 적용한다.
  숨김 상태에서 댓글 보존용 tombstone이 된 짹에도 이 기준을 적용하며 삭제 표시와 기존 댓글 열람 범위는 유지한다.
- global admin은 조사와 복구를 위해 확인할 수 있다.
- 작성자는 자신의 콘텐츠가 제한됐다는 사실과 공개 가능한 조치 사유를 확인할 수 있다.
- deleted/tombstoned Jjaek은 콘텐츠 lifecycle의 terminal state이므로 새 hide와 기존 hide의 restore를 모두 허용하지 않는다.
  삭제 전의 `hidden_at`과 기존 `ModerationAction` 감사 이력은 그대로 보존한다.
- Jjaek의 `deleted_at`을 moderation 숨김에 재사용하지 않는다.
- Comment hard delete와 moderation 숨김을 같은 상태로 기록하지 않는다.

### global admin Jjaek 운영자 숨김·복구 구현 단위

현재 global admin Jjaek 숨김·복구와 제한된 숨김 콘텐츠 조회 정책은 구현되어 있다.
대상은 일반짹, 책짹, Group Jjaek, ReJjaek 등 현재 Jjaek으로 표현되는 모든 게시물이다.
문맥은 read/create 범위를 정하지만 Jjaek 자체의 lifecycle/moderation 의미를 바꾸지 않는다.

#### 정책과 불변 조건

- 현재 구현에서는 global admin만 현재 global admin이 아닌 사용자가 작성한 Jjaek을 운영상 숨기고 복구할 수 있다.
- 기존 hide/restore 이력은 보존한다. 관리자 자신의 Jjaek은 시스템 운영자 숨김·복구 대상이 될 수 없다.
- global admin도 자신이 작성한 Jjaek에는 hide와 restore를 실행하지 않는다.
- 일반 작성자의 자기 Jjaek은 기존 작성자 삭제 정책을 따른다. 시스템 관리자 계정의 일반 변경 요청에는 [GA-01 활동 제한](global_admin_role_management.md)을 적용한다.
- 다른 moderation 주체가 자기 Jjaek을 숨긴 경우에도 해당 Jjaek에서는 작성자 수준의 조회 권한만 적용한다.
  자기 원문, 실제 숨김 주체에 따른 숨김 상태와 현재 hide의 공개 사유는 볼 수 있지만
  내부 운영 메모와 moderation 전체 감사 상세는 운영자 권한으로 열람할 수 없다.
  hide/restore와 수정 및 새 Comment·Like·ReJjaek은 차단한다. 일반 작성자는 기존 삭제 권한을 유지한다.
- moderation 대상 Jjaek의 작성자인 global admin에게는 그 Jjaek에 한해 작성자 권한이
  moderation 운영자 권한보다 우선한다. 작성자 권한과 moderation 운영자 권한을 같은 Jjaek에서 혼용하지 않는다.
- 일반 사용자와 작성자는 자기 글이라는 이유로 hide/restore 권한을 얻지 않는다.
- 숨김은 작성자 삭제와 독립된 상태이며 `deleted_at`이나 기존 hard delete/tombstone 상태를 재사용하지 않는다.
- 숨김 시 원문과 기존 Comment·Like·ReJjaek 관계를 삭제하거나 변경하지 않는다.
- source Jjaek hide는 기존 ReJjaek 관계를 보존하는 가역적 노출 제한이다. hidden 동안 일반 read scope에서는
  해당 ReJjaek도 비노출하고 restore 뒤에는 현재 source 접근 권한을 다시 적용한다.
- global admin은 자유 텍스트 공개 사유를 입력하는 대신 아래의 미리 정의된 숨김 사유 중 하나를 반드시 선택한다. 정의되지 않은 값은 허용하지 않는다.
  - 부적절한 내용
  - 스팸·광고
  - 개인정보 노출
  - 서비스 운영 방해
  - 기타
- `기타`를 선택해도 별도의 자유 텍스트 공개 사유를 요구하지 않는다. 내부 운영 메모는 필요할 때만 선택적으로 작성하며 작성자와 일반 사용자에게 노출하지 않는다.
- 숨김 상태 변경과 append-only `ModerationAction` hide 기록은 하나의 원자적 조치다. 어느 한쪽이 실패하면 둘 다 반영하지 않는다.
- 이미 숨겨진 Jjaek에는 hide를 중복 적용하지 않는다.
- platform-origin hidden Jjaek은 기존 read boundary 안의 feed, profile, Book, Group 목록과 direct 조회에서
  원문 대신 시스템 관리자 placeholder와 공개 사유를 표시한다.
- 작성자는 자신이 작성한 숨겨진 Jjaek의 원문, 숨김 상태, 숨김 주체와 현재 hide의 공개 사유를 볼 수 있다.
  내부 운영 메모는 볼 수 없으며 수정과 새 Comment·Like·ReJjaek은 금지하고 기존 작성자 삭제만 허용한다.
- 해당 Group의 group admin은 기존 Group read 권한과 lifecycle 경계 안에서 자기 Group의 숨겨진
  Jjaek 원문, 숨김 주체와 현재 hide의 공개 사유를 볼 수 있다. 자기 Group의
  group-origin 내부 운영 메모도 볼 수 있지만 platform-origin 내부 운영 메모는 볼 수 없고,
  global admin의 hide를 복구할 수 없다. Group 밖 콘텐츠와 다른 Group 콘텐츠에는 이 조회 권한이 적용되지 않는다.
- Group admin Jjaek moderation은 global admin이 작성한 Group Jjaek을
  Group admin의 신규 hide 대상에서 제외한다. direct request도 차단하되, 과거에 적법하게 발생한 group hide 복구는 아래 예외를 따른다.
- global admin 자신의 Group Jjaek에는 author-first 정보 경계와 GA-01 일반 활동 제한을 적용한다. 자기 글의 hide/restore는 차단한다.
- 정상 운영 중인 Group의 현재 관리자는 자기 Group의 허용된 콘텐츠를 숨기고 같은 Group authority에서 발생한 hide를 복구할 수 있다.
- 대상 Jjaek의 작성자가 아닌 global admin은 서비스 전체 조사 권한으로 원문과 moderation 정보를
  확인한다. group-admin-originated hide 복구는 대상 작성자가 현재 global admin이 아닐 때만 허용한다.
- 숨겨진 Jjaek에는 새 Comment·Like·ReJjaek을 만들 수 없다. 화면 비노출뿐 아니라 서버 권한에서도 차단한다.
- 기존 ReJjaek이나 다른 조회 문맥을 통해 숨겨진 원문의 본문·책 정보 등 원문 내용이 우회 노출되지 않아야 한다.
- 대상 Jjaek의 작성자가 아닌 global admin은 운영 조사 문맥에서 숨겨진 원문,
  hide와 restore 각각의 공개 사유, 내부 운영 메모, 조치자와 시각 및 전체 감사 이력을 확인하고 복구할 수 있다.
- global admin의 조사·숨김 권한은 원문 수정, 작성자 삭제 대행이나 일반 사용자 interaction 권한을 부여하지 않는다.

#### 복구와 반복 cycle

- 현재 숨겨져 있고 삭제되지 않은 Jjaek만 복구할 수 있다.
- 복구는 Jjaek의 현재 숨김 상태를 해제하고 append-only restore `ModerationAction`을 새로 생성한다.
  기존 hide 감사 row는 수정하거나 삭제하지 않는다.
- global admin은 restore 실행 시 별도의 공개 복구 사유를 반드시 입력한다.
- restore row의 `public_reason`은 원 hide의 공개 사유를 복사하지 않고 “왜 숨김을 해제했는가”를 기록한다.
  선택적 `internal_note`도 기존 moderation 복구 패턴과 동일하게 허용한다.
- 원 hide row의 `public_reason`은 “왜 숨겼는가”를 나타내는 독립적인 감사 정보로 그대로 보존한다.
- restore row는 그 cycle의 현재 유효한 hide row를 `reversal_of`로 정확히 참조한다.
- 상태 변경과 restore 감사 기록은 하나의 transaction으로 처리하며 어느 한쪽이라도 실패하면
  모두 작업 전 상태를 유지한다.
- 작성자가 삭제한 Jjaek에는 restore transition을 시작하지 않는다. 기존 hide 상태와 감사 이력은 삭제 상태와 함께 보존한다.
- 복구 후 노출 여부는 원래 visibility, Group 접근 권한과 현재 authorization을 따른다.
- restore 이후 일반 콘텐츠 화면에는 복구 사유를 계속 표시하지 않는다.
  global admin의 감사·조사 이력에서는 hide 사유와 restore 사유를 각각 확인할 수 있어야 한다.
- `hide A → restore A → hide B → restore B → hide C`처럼 반복할 수 있고 모든 감사 row를 보존한다.
- 현재 유효한 hide는 아직 restore되지 않은 최신 hide 하나다. 이미 restore된 과거 hide를 현재 hide로
  판단하거나 다시 복구할 수 없으며, 각 restore는 같은 cycle의 hide만 참조한다.

#### 사용자-facing 문구

- global admin이 숨긴 일반짹은 `시스템 관리자에 의해 숨겨진 짹입니다.`로 표시한다.
- global admin이 숨긴 책짹은 `시스템 관리자에 의해 숨겨진 책짹입니다.`로 표시한다.
- 향후 group admin 숨김 기능에는 `동아리 관리자에 의해 숨겨진 짹입니다.`를 사용한다.
- `동아리 관리자에게 숨겨진`처럼 노출 대상의 의미로 오해할 수 있는 표현은 사용하지 않는다.
- 작성자와 해당 Group의 group admin에게는 숨김 주체와 현재 hide의 공개 사유만 보여주며
  내부 운영 메모는 노출하지 않는다.
- global admin 조사 화면에는 hide와 restore 각각의 공개 사유, 내부 운영 메모,
  조치자와 시각을 포함한 전체 운영 정보를 표시할 수 있다.

#### Acceptance criteria

1. global admin은 자신이 작성한 Jjaek에 hide와 restore를 실행할 수 없다.
   다른 moderation 주체가 숨긴 자기 Jjaek에서는 작성자 권한이 우선하므로 원문, 숨김 상태와
   현재 hide의 공개 사유만 확인할 수 있다. 내부 운영 메모와 moderation 전체 감사 상세는
   운영자 권한으로 열람할 수 없고, 수정과 새 Comment·Like·ReJjaek은 불가하며
   기존 작성자 삭제 lifecycle만 사용할 수 있다.
2. global admin은 현재 global admin이 아닌 다른 사용자의 숨겨지지 않은 일반짹·책짹·Group Jjaek에 대해
   `부적절한 내용`, `스팸·광고`, `개인정보 노출`, `서비스 운영 방해`, `기타` 중 하나를 선택하고
   선택적 내부 운영 메모와 함께 기존처럼 숨길 수 있다.
   정의되지 않은 숨김 사유 값은 허용하지 않으며 `기타`에도 별도 자유 텍스트 공개 사유를 요구하지 않는다.
3. hide 성공 시 Jjaek의 숨김 상태와 대상·처리자·선택된 숨김 사유·선택적으로 작성된
   내부 운영 메모·시각을 가진 append-only 감사 기록이 함께 남는다.
4. hide 상태 변경 또는 감사 기록 중 하나가 실패하면 Jjaek과 감사 기록 모두 작업 전 상태를 유지한다.
5. 일반 사용자와 작성자는 Jjaek hide/restore를 실행할 수 없고, 이미 숨겨진 Jjaek에는 hide를 중복 실행할 수 없다.
6. global admin은 작성자가 현재 global admin이 아닌 숨겨진 Jjaek을 restore할 수 있다. restore에는 원 hide 사유와 별개인 공개 복구 사유가
   필수이며 선택적 내부 운영 메모를 입력할 수 있다.
7. restore 성공 시 숨김 상태가 해제되고, 그 cycle의 현재 hide를 `reversal_of`로 정확히 참조하는
   restore 감사 row가 생성된다.
8. hide와 restore의 `public_reason`은 각각 “왜 숨겼는가”와 “왜 숨김을 해제했는가”를 기록하는
   독립적인 감사 정보이며 서로 복사하거나 덮어쓰지 않는다.
9. restore 상태 변경 또는 감사 기록 중 하나가 실패하면 상태와 감사 이력 모두 작업 전 상태를 유지한다.
10. 숨겨지지 않은 Jjaek, 이미 restore된 hide 또는 현재 cycle이 아닌 과거 hide에는 restore를 실행할 수 없다.
11. `hide → restore → hide → restore`를 반복할 수 있고 모든 감사 row가 보존되며,
    restore된 과거 hide를 현재 hide로 판단하지 않는다.
12. 작성자가 이미 삭제한 Jjaek에는 새 hide와 restore를 실행하지 않는다. 삭제 전 hide 상태와 감사 이력은 보존하며,
    삭제되지 않은 Jjaek의 복구 후 노출은 원래 visibility, Group 접근 권한과 현재 authorization을 따른다.
13. 일반 사용자는 feed, 목록, direct URL과 ReJjaek 등 우회 경로에서 숨겨진 원문을 볼 수 없다.
    group-origin hide는 기존 Group read boundary 안의 목록·상세에서 placeholder와 기존 읽기 맥락만 제공하는 아래 정책을 따른다.
14. 작성자는 자기 hidden Jjaek의 원문, 숨김 주체와 현재 hide의 공개 사유를 볼 수 있지만
    내부 운영 메모는 볼 수 없고 수정과 새 Comment·Like·ReJjaek은 불가하며 삭제는 가능하다.
15. 해당 Group의 group admin은 기존 Group read 권한과 lifecycle 경계 안에서 자기 Group의
    hidden Jjaek 원문, 숨김 주체와 현재 hide의 공개 사유를 볼 수 있다. 자기 Group의 group-origin
    내부 운영 메모만 볼 수 있으며 platform-origin 내부 운영 메모는 볼 수 없고 global admin hide를 restore할 수 없다.
16. 대상 Jjaek의 작성자가 아닌 global admin은 숨겨진 원문과 전체 감사 이력을 조사하고, 작성자가 현재 global admin이 아닐 때 restore할 수 있으며,
    hide와 restore 각각의 공개 사유, 내부 운영 메모, 조치자와 시각을 확인할 수 있다.
    이 권한은 작성자 대신 수정하거나 삭제하는 권한을 부여하지 않는다.
17. restore 후 일반 콘텐츠 화면에는 복구 사유를 계속 표시하지 않는다.
18. 사용자-facing 화면에는 `시스템 관리자에 의해 숨겨진 짹입니다.` 또는
    `시스템 관리자에 의해 숨겨진 책짹입니다.`를 사용한다.
19. Group admin Jjaek moderation은 global admin이 작성한 Group Jjaek을
    Group admin의 신규 hide 대상에서 제외한다. 과거의 적법한 group hide는 정상 운영 중인 Group의 현재 관리자가 복구할 수 있다.
    작성자인 global admin에는 자기 글에 대한 author-first 정보 경계와 GA-01 일반 활동 제한을 적용한다.
20. 숨김·복구와 관계없는 일반 Jjaek visibility, Group 접근, 작성자 삭제 및
    기존 Comment·Like·ReJjaek 데이터는 회귀하지 않는다.

### Group admin Jjaek 숨김·복구 구현 단위

기존 global admin 숨김·복구의 상태·감사 구조를 재사용한다. Group admin의 조치 범위는 정상 운영 중인 자기 Group의 콘텐츠로 제한한다.

#### 대상과 Group 경계

- 현재 Group admin은 자신이 관리하는 Group에 속한 다른 사용자의 짹과 책짹만 숨기고 복구할 수 있다.
- personal Jjaek과 다른 Group의 Jjaek은 URL 직접 접근을 포함해 대상이 아니다.
- Group admin 자신이 작성한 Jjaek은 숨기거나 복구할 수 없고 기존 작성자 삭제 lifecycle을 사용한다.
- 작성자가 현재 global admin이면 Group admin의 신규 hide 대상에서 제외한다. Group admin이 문제를 발견해도 직접 숨기지 않으며,
  신고나 escalation 경로는 이번 범위에서 새로 만들지 않는다.
- Group 관리자 이전 뒤에는 새 현재 Group admin이 같은 Group moderation authority를 승계한다. 이전 관리자는 권한을 잃는다.
- 권한은 policy와 action 처리 양쪽에서 현재 `group_admin_id`, 대상의 `group_id`, 작성자 불일치와 lifecycle 조건을 다시 확인해야 한다.
- policy와 action 처리는 신규 hide에서 대상 작성자의 현재 global admin 여부도 다시 확인해 direct request를 거부한다.
- 관리자 계정의 과거 적법한 group-origin hide는
  정상 운영 중인 Group의 현재 관리자가 복구할 수 있다. 이는 기존 group-origin moderation의 reversal이며,
  global admin 콘텐츠에 대한 새로운 moderation 권한을 부여하지 않는다.
  과거 hide의 `moderation_authority = group` snapshot은 그대로 보존하고 작성자 자신의 self-restore는 author-first에 따라 금지한다.

#### Group lifecycle과 운영 정지

- Group lifecycle이 `active`이고 별도의 Group operation 상태가 active(운영 정지되지 않은 상태)일 때
  현재 Group admin은 새 숨김과 기존 group-origin hide의 복구를 수행할 수 있다.
- 운영 종료(`inactive`), 재운영 승인 대기와 운영 정지 중에는 Group admin의 새 숨김과 기존 group-origin hide 복구를 모두 차단한다. 최초 개설 승인 대기에서도 두 조치를 허용하지 않는다.
- 일반 열람, 작성자 삭제와 Group admin 조치는 별도로 판단한다. 시스템 관리자의 기존 운영 조사 및 긴급 숨김·복구 권한과 감사 기록은 그대로 적용한다.

#### hide origin과 restore authority

- Group admin hide도 현재 `hidden_at`과 `ModerationAction`을 사용하며 별도 상태 column이나 Group lifecycle 상태를 만들지 않는다.
- Group admin hide에는 기존과 같은 정의된 공개 사유가 필수이고 감사 row에는 실제 actor를 보존한다.
  Group admin도 선택적 `internal_note`를 입력하며 `ModerationAction`에 그대로 저장한다.
- 각 Jjaek hide/restore 감사 row에는 조치 당시 authority를 `platform` 또는 `group`으로 보존한다.
  hide origin과 사용자-facing attribution 및 restore authority는 이 저장값만 사용하며 actor의 이후 역할 변경으로 바뀌지 않는다.
  `internal_note` 유무는 authority 판단에 영향을 주지 않는다.
- 정상 운영 중인 Group의 현재 관리자는 같은 Group moderation authority에서 발생한 현재 hide를 복구할 수 있다.
  정확히 같은 actor인지는 요구하지 않으므로 관리자 이전 전의 Group admin이 숨긴 글도 새 현재 Group admin이 복구할 수 있다.
- Group admin은 global-admin-originated hide를 복구할 수 없다. 숨겨진 원문을 조사할 권한과 복구 권한을 동일시하지 않는다.
- 대상 작성자가 현재 global admin이 아닌 경우 global admin은 master operational authority에 따라 group-admin-originated hide도 복구할 수 있다.
- 복구에는 hide 사유와 별개의 공개 복구 사유가 필수다. Group admin restore와
  global admin restore 모두 선택적 내부 메모를 허용한다.
- restore는 현재 미복구 hide만 대상으로 하고 해당 hide를 `reversal_of`로 참조한다.
  `hide A → restore A → hide B → restore B → hide C`의 모든 row를 보존하며 현재 hide는 최신 미복구 hide 하나다.

#### 조회와 사용자-facing 정보

- group-admin-originated hide는 post 존재를 제거하는 조치가 아니라 본문 콘텐츠를 가리는 조치다.
- 기존 Group read boundary 안의 일반 사용자는 Group 상세 목록에서 group-origin hidden Jjaek 카드를 계속 본다.
  일반 짹과 책짹에 각각 기존 `동아리 관리자에 의해 숨겨진 짹입니다.`,
  `동아리 관리자에 의해 숨겨진 책짹입니다.` placeholder와 현재 hide의 공개 사유를 표시하고 원문 body는 HTML에 포함하지 않는다.
- group-origin hidden 카드에는 기존 좋아요 관련 요약, 댓글 수, 댓글 보기와 글 보기 맥락을 유지한다.
  다시짹 등 요구되지 않은 action을 새로 노출하지 않고, 새 Comment·Like·ReJjaek을 비롯한 hidden 상태의 기존 mutation 금지는 유지한다.
- 기존 Group read boundary 안의 일반 사용자는 글 보기로 group-origin hidden Jjaek 상세에 진입할 수 있다.
  상세에서도 원문 body 없이 placeholder와 공개 사유만 표시하고, 기존 댓글은 현재 읽기 권한 범위 안에서 유지한다.
  내부 메모와 Group moderation history는 HTML에 포함하지 않는다.
- 이 placeholder/detail 허용은 Group 자체의 read boundary를 넓히지 않는다. 다른 Group 사용자와 접근할 수 없는
  private Group 비회원 등 기존 비권한 사용자에게는 hidden post의 존재를 노출하지 않는다.
- platform-origin hidden Jjaek의 일반 사용자 목록·상세 정책은 아래 global admin history/visibility 구현 단위를 따른다.
- 작성자는 자기 hidden 원문, 현재 hidden 상태, 숨김 authority와 현재 hide의 공개 사유를 확인하고 자기 삭제만 수행할 수 있다.
- 현재 Group admin은 기존 Group read 권한과 lifecycle 경계 안에서 자기 Group의 hidden 원문,
  현재 hidden 상태, 숨김 authority와 현재 hide의 공개 사유를 조사할 수 있다.
- 사용자-facing 숨김 authority는 실제 actor 이름이 아니라 `시스템 관리자` 또는 `동아리 관리자`로 구분한다.
  실제 actor와 전체 hide/restore 이력은 내부 감사에 보존한다.
- 목표 정책에서 현재 Group admin은 자기 Group의 group-origin internal moderation note만 열람할 수 있다.
  이전 Group admin이 남긴 메모도 현재 운영 권한을 승계한 Group admin이 열람하며, 관리 권한을 잃은 이전 관리자는 더 이상 열람할 수 없다.
  다른 Group의 메모, platform-origin internal moderation note와 platform 전체 moderation audit는 노출하지 않는다.
- 대상 작성자가 아닌 global admin은 기존 운영 조사 권한으로 원문, 실제 actor, 공개 사유,
  platform-origin과 group-origin 내부 메모 및 전체 감사 이력을 확인할 수 있다.
- Group admin hide/restore의 독립 Action page에는 공개 사유와 명확히 구분된 선택적 `내부 메모` 필드를 제공한다.
  이 메모는 작성자와 일반 회원에게 노출하지 않는다.
- Group admin이 숨긴 일반 짹은 `동아리 관리자에 의해 숨겨진 짹입니다.`로 표시한다.
- Group admin이 숨긴 책짹은 `동아리 관리자에 의해 숨겨진 책짹입니다.`로 표시한다.
  `동아리 관리자에게 숨겨진` 표현은 사용하지 않는다.

#### Acceptance criteria

1. 현재 Group admin은 운영 정지되지 않은 `active` 자기 Group에서만 허용된 타인 짹·책짹을 숨기거나 기존 group-origin hide를 복구할 수 있다.
2. 운영 정지·종료·재운영 승인 대기에는 두 조치를 모두 차단한다. 자기 글, personal Jjaek, 다른 Group Jjaek과 최초 개설 승인 대기 Group의 Jjaek도 direct request에서 거부한다.
3. global admin 작성 Group Jjaek의 신규 Group hide는 direct request에서도 거부한다.
   관리자 계정의 과거 적법한 group hide는 정상 운영 중인 Group의 현재 관리자가 복구할 수 있으며,
   과거 hide의 group authority snapshot은 유지한다. 작성자는 self-restore할 수 없다.
4. Group admin hide/restore는 공개 사유를 필수로 받고 선택적 internal note를 허용하며, 기존 hidden 상태와 append-only 감사를 원자적으로 기록한다.
   실제 actor, 공개 사유, internal note, `moderation_authority` snapshot과 restore의 `reversal_of` 연결을 보존한다.
5. 정상 운영 중인 Group의 현재 관리자는 같은 Group authority에서 발생한 현재 hide를 actor 변경과 관계없이 복구할 수 있다. Platform-origin hide의 복구는 시스템 관리자 권한을 따른다.
6. 대상 작성자가 현재 global admin이 아닌 경우 global admin은 group-admin-originated hide를 복구할 수 있으며 각 restore는 별도 공개 복구 사유와 `reversal_of` 연결을 남긴다.
7. hidden 원문의 조회 권한과 restore 권한을 별도로 판단한다. 현재 Group admin은 자기 Group의 group-origin internal note만
   관리자 변경과 관계없이 열람하고, 다른 Group 또는 platform-origin internal note와 platform 전체 감사 이력은 열람하지 못한다.
8. group-admin-originated hide도 기존 작성자 조회·삭제, 새 interaction 차단과 반복 hide/restore 규칙을 그대로 따른다.
9. 사용자-facing 문구는 Jjaek 종류에 따라 `동아리 관리자에 의해 숨겨진 짹입니다.` 또는
   `동아리 관리자에 의해 숨겨진 책짹입니다.`를 사용한다.
10. 기존 Group read boundary 안의 일반 사용자는 Group 상세에서 group-origin hidden Jjaek 카드를 보지만 원문 body는 HTML에서 볼 수 없다.
11. group-origin hidden 카드와 상세에는 placeholder와 공개 사유가 표시되고, 카드에는 좋아요 관련 요약·댓글 수·댓글 보기·글 보기를 유지한다.
12. 일반 사용자는 group-origin hidden 상세에 진입해 기존 댓글을 현재 읽기 범위 안에서 볼 수 있지만 원문 body, 내부 메모와 운영 이력은 볼 수 없다.
13. hidden 상태의 새 interaction 권한은 추가하지 않고, Group read boundary 밖 사용자에게 post 존재를 노출하지 않는다.
14. 현재 Group admin, global admin과 작성자의 기존 특별 권한 및 platform-origin hide 동작은 변경하지 않는다.

#### Group moderation history UI 구현 단위

- Group Jjaek과 Group Book Jjaek 상세에는 현재 Group admin을 위한 작은 `운영 이력` 영역을
  기존 `동아리 콘텐츠 관리` 영역 안이나 바로 인접한 위치에 제공한다. 별도 route, page, dashboard는 만들지 않는다.
- 대상 Jjaek의 `ModerationAction` 중 `moderation_authority == "group"`이고 `action_type`이
  hide 또는 restore인 모든 row를 작성 시각과 ID 내림차순으로 표시한다.
- 현재 hidden 여부와 관계없이 과거 이력을 누적 표시한다. 반복 hide/restore cycle에서도 기존 row를
  수정하거나 덮어쓰지 않고 모든 hide와 restore를 보존한다.
- 각 항목은 global admin 운영 이력과 같은 정보 구조와 시각적 문법으로 authority source(`동아리 관리자`),
  조치 종류(숨김/복구), 실제 actor 이름, `public_reason`, present인 `internal_note`, 조치 시각을 표시한다.
  `internal_note`는 공개 사유와 같은 일반 본문으로 이어 붙이지 않고 별도 memo 표현을 사용한다.
  `reversal_of` 연결은 보존하되 ID를 UI에 표시하지 않는다.
- 열람 권한은 개인 actor가 아니라 현재 Group 운영 권한에 귀속한다. 현재 Group admin은 이전 관리자가 남긴
  group-origin 이력도 볼 수 있고, 이전 Group admin은 권한을 잃은 뒤 볼 수 없다.
- 작성자, 일반 Group 회원, 이전 Group admin, 다른 Group의 Group admin과 비회원에게는 이력 HTML 자체를 노출하지 않는다.
- `moderation_authority == "platform"`인 hide/restore의 공개 사유, 내부 메모, actor와 시각은
  Group 운영 이력에 포함하지 않는다.
- Group admin이 볼 수 있는 이력은 기존 권한대로 group-origin action뿐이므로 authority source는
  `동아리 관리자`로 표시한다. 이 표시는 이력 조회 범위를 확대하지 않는다.

Acceptance criteria:

1. group-origin hide 뒤 현재 Group admin에게 hide 이력이 표시된다.
2. restore 뒤와 visible 상태에서도 이전 hide와 restore 이력이 모두 표시된다.
3. 반복 hide/restore cycle의 모든 group-origin action을 최신순으로 표시한다.
4. 현재 Group admin은 이전 Group admin이 남긴 이력도 볼 수 있고, 이전 관리자는 권한 상실 뒤 볼 수 없다.
5. 작성자, 일반 회원, 다른 Group의 Group admin과 비회원에게 운영 이력을 노출하지 않는다.
6. platform-origin moderation history를 Group admin에게 노출하지 않는다.
7. 별도 dashboard, route 또는 history page를 만들지 않는다.

#### global admin Jjaek moderation history와 platform-origin hidden visibility 구현 단위

이 단위는 현재 구현되어 있다. 기존 `ModerationAction`, immutable
`moderation_authority`, hidden placeholder와 comments Turbo/read actions를 재사용하고 새 model, migration,
별도 history route·dashboard는 만들지 않는다.

##### global admin moderation history

- 대상 작성자가 아닌 global admin은 일반 Jjaek, Book Jjaek, Group Jjaek과 Group Book Jjaek 상세에서
  해당 Jjaek의 hide/restore 전체 이력을 조사할 수 있다.
- master operational authority에 따라 `moderation_authority == "platform"`인 action뿐 아니라
  `moderation_authority == "group"`인 action도 함께 표시한다. 각 action에는 사용자-facing 표현으로
  `시스템 관리자` 또는 `동아리 관리자` authority source를 구분해 표시하고 내부 enum 값은 노출하지 않는다.
- 각 항목은 조치 종류(숨김/복구), 실제 actor, `public_reason`, 조치 시각과 present인 `internal_note`를 표시한다.
  `created_at DESC, id DESC` 순서로 모든 반복 hide/restore cycle을 누적 표시하며 `reversal_of` ID는 UI에 노출하지 않는다.
- 대상 작성자인 global admin에게는 author-first 경계를 적용해 자기 글의 내부 메모, moderation history와
  hide/restore control을 운영자 권한으로 우회 제공하지 않는다.
- 현재 Group admin의 이력 영역은 기존대로 자기 Group의 group-origin 이력만 표시한다.
  platform-origin history/internal note와 다른 Group 이력은 노출하지 않는다.
- 작성자, 일반 사용자, 이전 Group admin과 관련 없는 Group admin에게 moderation history와 internal note를 노출하지 않는다.

##### Jjaek moderation 운영 UI consistency

- 같은 Jjaek moderation 개념은 운영자 종류와 관계없이 동일한 정보 구조와 시각적 문법을 사용한다.
- 현재 상태와 현재 가능한 조치는 `콘텐츠 관리` 카드에 표시하고 과거 조치 정보는 중복 표시하지 않는다.
  카드에는 현재 상태(`공개`/`숨김`)와 현재 허용된 Action page link만 두고, `public_reason`과 선택적
  `internal_note`는 독립 Action page에서 입력한다.
- platform Action page는 `/admin/jjaeks/:jjaek_id/hides/new`와 `/admin/jjaeks/:jjaek_id/restorations/new`,
  Group authority Action page는 `/jjaeks/:jjaek_id/group_hides/new`와
  `/jjaeks/:jjaek_id/group_restorations/new`를 사용한다. 각 상세 link·GET·POST는 authority별 기존
  `hide?`/`restore?` 또는 `hide_as_group_admin?`/`restore_as_group_admin?` predicate를 동일하게 사용한다.
- restore Action page의 현재 hide는 상세의 전체 moderation history와 같은 entry 표현을 재사용하되,
  기존 authority별 internal note 열람 경계를 넓히지 않는다.
- 상태 용어는 `공개`/`숨김`, action button은 `숨김`/`숨김 해제`, 운영 이력의 action은 `숨김`/`복구`로 구분한다.
- 과거 조치는 별도 `운영 이력` 카드에 `created_at DESC, id DESC` 순서로 표시하고 반복 hide/restore cycle을 모두 보존한다.
- Group admin과 global admin의 각 history entry는 authority source(`시스템 관리자`/`동아리 관리자`),
  조치 종류, 실제 처리자, `public_reason`, present인 `internal_note`, 처리 시각을 같은 순서와 디자인 문법으로 표시한다.
- 숨김·복구 항목과 복구 화면의 현재 숨김은 동아리·교실의 공용 운영 이력 카드 디자인을 사용한다. 조치와 조치 당시 역할은 배지로 표시하고, 공개 사유와 선택적 내부 메모는 카드 안의 작은 인용 박스에서 구분한다.
- 이 문법은 일반 짹, 책짹, Group 짹, Group 책짹에 동일하게 적용한다.
- UI 일관성은 권한 통일을 뜻하지 않는다. global admin, 현재 Group admin, 작성자, 일반 사용자의 기존 조회·조치 범위,
  internal note/history 노출 범위, platform-origin restore 제한과 author-first 경계를 그대로 유지한다.

##### platform-origin hidden visibility와 읽기 맥락

- platform-origin hide도 글의 존재를 삭제하지 않고 본문을 가린다. 기존 read boundary 안의 사용자는
  feed, profile, Book과 Group 문맥에서 원래 볼 수 있었던 Jjaek의 hidden 카드를 계속 볼 수 있다.
- 일반 짹에는 `시스템 관리자에 의해 숨겨진 짹입니다.`, 책짹에는
  `시스템 관리자에 의해 숨겨진 책짹입니다.` placeholder와 현재 hide의 공개 사유를 표시한다.
  원문 body는 목록 HTML에 포함하지 않는다.
- hidden 카드에는 좋아요 수/요약, 댓글 수, 댓글 보기와 글 보기를 유지한다. 기존 댓글은 보존하고 읽을 수 있지만
  새 Like·Comment·ReJjaek과 기타 hidden mutation 권한은 추가하지 않는다.
- 기존 read boundary 안의 사용자는 글 보기로 hidden 상세에 진입할 수 있다. 상세에서도 원문 body 대신
  placeholder와 공개 사유를 표시하고 기존 댓글 읽기를 유지하되 internal note, moderation history와 admin control은 노출하지 않는다.
- private Group 비회원, 원래 visibility 밖 사용자와 그 밖의 기존 비권한 사용자에게 hidden post 존재를 새로 노출하지 않는다.
- 작성자는 자기 hidden 원문, 숨김 주체와 공개 사유를 확인하고 기존 삭제 lifecycle을 사용할 수 있지만
  edit와 새 interaction은 계속 제한된다. 현재 Group admin의 조사·복구·이력 권한은 확대하지 않는다.
- hide authority는 actor의 현재 role이 아니라 action 시점의 immutable `moderation_authority` snapshot으로 판단한다.

Acceptance criteria:

1. 대상 작성자가 아닌 global admin은 Jjaek 상세에서 platform-origin과 group-origin hide/restore 전체 이력을 본다.
2. history의 각 action은 authority source, action type, 실제 actor, public reason, optional internal note와 시각을 표시한다.
3. history는 `created_at DESC, id DESC`로 정렬하고 반복 hide/restore cycle 전체를 보존한다.
4. 기존 read boundary 안의 일반 사용자는 platform-origin hidden 카드를 보지만 목록과 상세 HTML에서 원문 body를 볼 수 없다.
5. 시스템 관리자 placeholder와 공개 사유, 좋아요 요약, 댓글 수, 댓글 보기와 글 보기를 유지한다.
6. hidden 상세 접근과 기존 댓글 읽기는 허용하되 새 Like·Comment·ReJjaek 등 mutation 권한은 확대하지 않는다.
7. 일반 사용자에게 internal note, moderation history와 admin control을 노출하지 않는다.
8. 작성자의 기존 hidden lifecycle과 author-first 경계를 유지한다.
9. 현재 Group admin의 group-origin history/internal note 범위와 platform-origin restore 금지를 변경하지 않는다.
10. 기존 visibility와 Group read boundary 밖 사용자에게 hidden post 존재를 새로 노출하지 않는다.
11. authority source는 immutable `moderation_authority` snapshot으로 판단한다.

#### 후속 범위

- teacher/Classroom moderation
- 신고 queue

Comment moderation은 기존 조치 경로를 사용한다. GR-01A 적용 전후 차이는 [현재 시스템](../architecture/current_system.md#gr-01a-확정-정책과-현재-구현의-차이)을 참고한다. 신고와 Classroom 역할,
새로운 moderation framework와 작성자 삭제 lifecycle 변경은 이 구현 단위에 포함하지 않는다.
알림은 `docs/specs/notifications_mvp.md`, 기본 rate limit은 `docs/specs/basic_rate_limiting.md`에
따라 별도로 구현되어 있다.

이 구현 단위는 새 moderation schema나 framework를 추가하지 않는다.

---

## Comment moderation canonical policy

### 상태와 재사용 기준

Comment moderation의 상태·표시·Action page와 기존 Comment CRUD/Turbo 경로를 사용한다. 이 절의 Group 콘텐츠 접근 및 숨김·복구 권한에는 GR-01A 확정 정책을 반영한다.

- 현재 Comment는 Jjaek·작성자 연결과 본문을 가지며 일반 삭제는 hard delete다. 읽기는 부모 Jjaek 권한을 따르고,
  hidden 부모에서는 기존 댓글 읽기와 자기 삭제만 유지하며 새 작성·기존 댓글 수정은 차단한다.
  deleted parent의 tombstone에서도 원래 Jjaek context의 read boundary 안에서 기존 댓글을 읽을 수 있지만
  새 작성과 기존 댓글 수정은 금지하고 Comment 작성자의 자기 삭제는 유지한다.
- `CommentPolicy`, global admin과 Group admin의 Comment Action page, `Comments::Hide`/`Comments::Restore`와
  `ModerationAction`이 권한 재검사·상태 전이·감사를 담당한다. Jjaek의 transaction/lock 패턴을 재사용한다.
- Comment hide/restore에는 Jjaek과 같은 predefined hide reason과 `moderation_authority` 검증이 적용된다.
- comments panel은 detail/home/profile/book/group의 HTML·Turbo 흐름을 공유하며, 댓글도 작성 권한도 없으면
  빈 panel을 표시하지 않는다.

### lifecycle과 조치 기록

- author delete와 moderation hide를 분리한다. hide는 Comment 본문, 작성자와 부모 Jjaek 연결을 보존하며
  댓글 row나 화면상의 존재를 삭제하지 않는다. 부모 Jjaek과 다른 댓글의 상태·관계도 변경하지 않는다.
- 작성자는 hidden Comment도 기존 권한으로 hard delete할 수 있다. 삭제 후에는 hide/restore할 대상이 없으며
  moderator restore로 댓글을 재생성하지 않는다. 이 경우에도 target type/ID와 기존 감사 row는 보존한다.
  Comment tombstone이나 삭제 원문 snapshot은 새로 만들지 않는다.
- 기존 `ModerationAction`에 target, `action_type`(hide/restore), actor, `moderation_authority`,
  `public_reason`, 선택적 `internal_note`, `created_at`을 기록한다.
- hide에는 Jjaek과 동일한 predefined reason(부적절한 내용, 스팸·광고, 개인정보 노출, 서비스 운영 방해, 기타)을
  필수로 선택한다. 같은 reason 값을 사용하고 정의되지 않은 값은 거부한다. 기타에도 추가 공개 문장을 요구하지 않는다.
- restore에는 hide 사유와 별개의 공개 복구 사유를 필수 자유 텍스트로 입력한다. hide/restore 모두 내부 메모는 선택이며
  공개 사유와 분리한다. restore 시 hide 사유·메모를 복사하거나 덮어쓰지 않는다.
- 각 조치의 authority는 행위 당시 `platform` 또는 `group`으로 저장한다. 이후 Group 관리자 이전이나 계정 역할 상태 변경 후에도 당시 값을 보존한다. 시스템 관리자는 운영 조치에 platform authority를 사용하며 과거 겸임 이력으로 Group 관리자 권한을 행사할 수 없다.
- 상태 변경과 감사 row 생성은 대상 lock 안에서 현재 권한·상태를 다시 확인하고 하나의 transaction으로 처리한다.
  어느 한쪽 실패 시 모두 되돌린다. 중복 hide, visible Comment restore, 과거 cycle의 중복 restore를 허용하지 않는다.
- restore는 현재 유효한 미복구 hide를 `reversal_of`로 참조한다. `hide A → restore A → hide B → restore B → hide C`의
  모든 row를 append-only로 보존하며 현재 hide는 최신 미복구 hide 하나다.
- 복구 후 노출·수정 가능 여부는 현재 부모 읽기 권한과 기존 작성자·Group 정책을 다시 따른다.
  일반 댓글 화면에는 과거 복구 사유를 계속 표시하지 않고 운영 이력에 보존한다.

### global admin과 author-first

- global admin은 개인·Group 문맥 전체 Comment를 운영 목적으로 조사하고, 현재 global admin이 아닌 작성자의 Comment를 숨김·복구할 수 있다.
  private visibility, 비회원인 private Group과 inactive Group도 기존 admin inventory/단건 조사 경계를 재사용한다.
- author-first는 부모 Jjaek 작성자가 아니라 **해당 Comment 작성자**를 기준으로 적용한다.
  global admin과 group admin 모두 자기 Comment에는 self-hide/self-restore를 할 수 없다.
- 기존 hide/restore 이력은 보존한다. 관리자 자신의 Comment는 시스템 운영자 숨김·복구 대상이 될 수 없다.
- 다른 운영자가 숨긴 자기 Comment는 자기 원문, 숨김 상태·authority와 현재 hide의 공개 사유만 확인한다.
  내부 메모·전체 이력·수정은 차단한다. 일반 작성자는 기존 삭제 권한을 유지하며 시스템 관리자에게는 GA-01 활동 제한을 적용한다.
- 부모 Jjaek 작성자라는 이유로 타인의 Comment 수정·삭제·원문 조사·moderation 권한을 얻지 않는다.
  반대로 부모 Jjaek의 author-first가 타인의 Comment에 대한 정당한 운영 권한까지 제거하지 않는다.
  부모와 Comment 각각의 대상별 권한을 판단한다.
- 운영 조사 권한은 타인의 Comment 수정·작성자 삭제 대행 또는 일반 interaction 권한을 부여하지 않는다.

### Group 경계와 restore authority

- Group moderation 대상은 **부모 Jjaek이 자신이 현재 관리하는 Group에 속한 Comment**다.
  댓글 작성자의 현재 소속 Group으로 판단하지 않는다. 탈퇴한 회원의 기존 댓글도 같은 경계를 따른다.
- 개인 Jjaek의 Comment, 다른 Group의 Comment, 자기 Comment는 group admin moderation 대상에서 제외한다.
  동아리 관리자 숨김·복구는 운영 정지되지 않은 `active` Group에서만 허용한다. 운영 정지·종료·재운영 승인 대기와 최초 개설 승인 대기 중에는 두 조치를 모두 차단한다.
  읽기·원문 조사·이력 권한은 기존 Group read 경계를 따르며 조치 가능 여부와 별개다.
- group admin은 현재 global admin인 사용자의 Comment를 새로 숨길 수 없다.
  부모 Jjaek 작성자의 global admin 여부가 아니라 Comment 작성자의 역할을 판단한다.
- Comment 관리자 계정의 과거 적법한 group-origin hide는
  정상 운영 중인 Group의 현재 관리자가 복구할 수 있다. 이는 Jjaek과 동일하게 기존 group-origin moderation의 reversal이며,
  global admin 콘텐츠에 대한 새로운 moderation 권한을 부여하지 않는다.
  과거 hide의 `moderation_authority = group` snapshot은 그대로 보존하고 작성자 자신의 self-restore는 author-first에 따라 금지한다.
- 정상 운영 중인 Group의 현재 관리자는 같은 Group의 group-origin 현재 hide를 복구할 수 있다. 이전 관리자가 만든 hide도 포함한다.
  관리자 이전 뒤 이전 관리자는 조치·내부 메모·운영 이력 권한을 잃고 새 관리자가 승계한다. 자기 Comment의 author-first는 계속 우선한다.
- group admin은 platform-origin hide를 복구할 수 없다. 원문을 조사할 수 있어도 복구 권한이 생기지 않는다.
- 해당 Comment 작성자가 현재 global admin이 아닌 경우 global admin은 group-origin hide도 조사·복구한다. 이때 restore authority는 platform이며
  원 hide의 group snapshot은 유지한다. Group 운영 정지는 이 global admin 운영 권한을 차단하지 않는다.
- direct URL·부모 ID와 Comment ID 바꿔치기도 동일하게 검증한다. controller는 authorize/대상 범위 조회를 담당하고
  policy와 조치 처리에서 현재 관리자·부모 Group·대상 작성자·상태를 확인한다. view 조건만으로 보호하지 않는다.

### hidden Comment 정보 공개 범위

일반 읽기는 부모 Jjaek의 현재 read boundary 안에서만 허용한다. 자기 댓글이라는 이유로 접근할 수 없는
부모·Group을 새로 열어 주지 않는다. 기존의 읽기 권한과 별개인 자기 삭제 cleanup은 유지하며 응답으로 부모나 다른 댓글을 유출하지 않는다.
global admin의 운영 조사는 기존 별도 권한을 사용하되 자기 Comment에는 항상 author-first 정보 경계를 적용한다.

| 조회자 | hidden 원문 | 작성자 정보 | 현재 상태·authority·공개 사유 | 내부 메모와 hide/restore 이력 | moderation 조치 |
| --- | --- | --- | --- | --- | --- |
| 부모를 읽을 수 있는 일반 사용자 | 불가, placeholder | 비노출 | 표시 | 불가 | 불가 |
| Comment 작성자 | 기존 author-first 경계 적용 | 기존 읽기 범위 안에서 표시 | 표시 | 불가 | 불가. 일반 작성자의 기존 자기 삭제는 별도 적용 |
| 해당 Group의 현재 admin(댓글 작성자 아님) | 기존 Group read 경계 안에서 가능 | 기존 조사 범위 안에서 표시 | 표시 | 자기 Group의 group-origin만 | 위 Group lifecycle/origin 경계 적용 |
| global admin(댓글 작성자 아님) | 운영 조사로 가능 | 기존 조사 범위 안에서 표시 | 표시 | platform/group-origin 전체 | 작성자가 현재 global admin이 아닐 때 두 origin 모두 hide/restore |

- 일반 사용자에게 `시스템 관리자에 의해 숨겨진 댓글입니다.` 또는 `동아리 관리자에 의해 숨겨진 댓글입니다.`와
  현재 hide의 공개 사유를 표시한다. authority 표시는 저장된 snapshot을 사용하고 실제 actor 이름은 운영 이력에만 표시한다.
- 댓글을 숨김 상태로 읽은 뒤 복구가 완료되어 현재 숨김 조치를 찾을 수 없으면 해당 응답에서는 숨김 상태만 표시한다.
  다음 요청에서는 최신 댓글 상태와 기존 열람 권한을 적용한다.
- hidden Comment도 기존 댓글 위치와 댓글 개수에 남긴다. placeholder만 남은 panel도 빈 panel이 아니다.
  분홍색 카드 상단 왼쪽에는 숨김 안내와 공개 사유를, 오른쪽에는 허용된 조치를 표시한다.
  그 아래 흰색 내부 카드에 열람 권한에 따른 작성자 정보와 원문을 표시하고, 운영 이력은 내부 카드 밖에 이어서 표시한다.
  표시할 정보가 없는 영역은 렌더링하지 않는다. 복구된 댓글은 기본 댓글 스타일과 작성자 정보를 다시 표시한다.
- 원문 열람이 금지된 응답에는 본문을 넣지 않는다. CSS로만 감추거나 edit form, data 속성, Turbo 응답, 목록 excerpt로
  원문을 우회 제공하지 않는다. 내부 메모·이력도 권한 없는 HTML에 포함하지 않는다.
- 현재 Group admin은 platform-origin hidden 원문·현재 공개 사유는 조사할 수 있지만 해당 platform 이력·내부 메모는 볼 수 없다.
  global admin이 group hide를 복구한 경우에도 Group 이력에는 group hide만 남고 platform restore 상세는 포함하지 않는다.
- 운영 이력은 hidden/visible 여부와 무관하게 `created_at DESC, id DESC`로 누적 표시한다.
  authority, 숨김/복구, 실제 actor, 공개 사유, 선택적 내부 메모, 시각을 기존 Jjaek 문법으로 표시하고 `reversal_of` ID는 UI에 노출하지 않는다.
- 일반 admin inventory 발견 권한이 자기 Comment의 내부 메모·전체 감사를 열람하는 우회 경로가 되어서는 안 된다.

### interaction과 hidden parent 조합

- Comment 자체가 hidden이면 작성자 수정은 금지한다. hidden 여부와 관계없이 기존 자기 삭제는 유지한다.
  moderator는 본문을 고치는 대신 권한에 따라 숨김을 해제한다.
- 현재 Comment 자체의 Like·답글·인용 기능은 없다. 이번에 추가하지 않으며 향후 도입 시 hidden 원문을
  우회 노출하거나 hidden 대상의 새 interaction을 허용하지 않는 Jjaek 원칙을 별도 spec에서 적용한다.
- 부모 hide/restore와 Comment hide/restore는 독립된다. 부모 hide로 자식에 자동 hide 감사 row를 만들지 않고,
  부모 restore로 hidden Comment를 복구하지 않으며 Comment restore로 hidden 부모를 복구하지 않는다.
- 아래 visible은 moderation 비숨김 상태이며 public visibility나 접근 허용을 뜻하지 않는다.
  표의 열람은 부모 read boundary 안의 일반 사용자 기준이고, 운영자·작성자의 원문 열람 예외는 위 정보 표를 따른다.

| 부모 Jjaek | Comment | 일반 사용자 댓글 표시 | 새 Comment 작성 | 해당 Comment 작성자 수정 |
| --- | --- | --- | --- | --- |
| visible | visible | 기존 본문 | 기존 작성 권한을 만족할 때만 | 기존 수정 권한을 만족할 때만 |
| visible | hidden | authority placeholder + 공개 사유 | 부모 기준 기존 권한 유지 | 금지 |
| hidden | visible | 기존 본문 | 금지 | 금지 |
| hidden | hidden | authority placeholder + 공개 사유 | 금지 | 금지 |

- 네 조합 모두 기존 자기 삭제와 적법한 moderator hide/restore 판단을 각각 유지한다.
  부모가 hidden이어도 Comment 운영 조치는 가능하지만 Group 운영 정지 등 기존 moderation 제한은 그대로 적용한다.
- Comment 원문을 볼 수 있다고 hidden 부모 Jjaek 원문까지 볼 수 있는 것은 아니다.
  반대로 부모 원문 조사 권한만으로 hidden Comment 원문·감사 권한을 추정하지 않는다.
- 삭제된 부모의 tombstone과 기존 Comment는 원래 Jjaek context의 read boundary 안에서 읽을 수 있다.
  새 Comment 작성과 기존 Comment 수정은 금지하지만 Comment 작성자의 자기 삭제는 유지하고,
  살아 있는 Comment 자체의 hide/restore moderation은 부모 lifecycle 종료와 별개로 기존 권한에 따라 계속 적용한다.

### comments panel과 운영 UI

- detail과 home/profile/book/group inline panel 모두 동일한 정보 경계를 적용한다.
  hidden 부모 안에서도 기존 댓글과 hidden Comment placeholder를 읽을 수 있어야 한다.
- 각 Comment의 허용된 운영 Action 진입점을 제공한다. 원문 조사, 콘텐츠 관리와 운영 이력은 기존 부모 상세·댓글 문맥에 연결하며
  별도 moderation dashboard나 history 전용 page/route를 만들지 않는다. platform과 Group authority는 독립 Action route를 사용한다.
- Jjaek UI처럼 현재 상태·현재 가능한 Action link는 `콘텐츠 관리`, 과거 조치는 별도 `운영 이력`으로 구분한다.
  상태는 `공개`/`숨김`, 버튼은 `숨김`/`숨김 해제`, 이력은 `숨김`/`복구`를 재사용한다.
  여기서 `공개`는 비숨김 상태를 나타내며 부모 visibility를 넓히지 않는다.
- Action link·GET·POST는 platform의 `hide?`/`restore?`, Group authority의
  `hide_as_group_admin?`/`restore_as_group_admin?`를 각각 동일하게 사용한다. Action page는 댓글과 부모 Jjaek 문맥을 표시한다.
- hide reason 선택과 restore reason 입력, 선택적 `내부 메모`를 Action page에서 구분한다. 내부 메모는 공개 사유와 이어 붙이지 않고
  기존 memo 표현을 사용한다. restore page의 현재 hide는 전체 이력과 같은 entry partial을 재사용하며 기존 authority별 가시성을 유지한다.
- moderation mutation은 Action page의 HTML POST로 처리하고 댓글 위치 anchor로 복귀한다. comments panel의
  index/create/update/destroy와 inline open/close Turbo 흐름은 그대로 유지한다.
- **표시할 댓글이 하나도 없고 현재 사용자가 새 댓글을 작성할 수도 없으면 빈 comments panel을 표시하지 않는다.**
  제목·테두리·여백만 있는 panel을 남기지 않는다. Turbo 갱신에 필요한 보이지 않는 target은 유지할 수 있다.
- 댓글이 없지만 작성할 수 있으면 작성 panel을, 댓글 또는 hidden placeholder가 있으면 읽기 panel을 유지한다.
  마지막 댓글 삭제 뒤에도 HTML과 Turbo에 같은 empty-state를 적용한다. hide만으로 댓글 개수를 줄이지 않는다.
- 권한 판단은 policy, 허용된 이력 조회·응답 준비는 controller, 표시 보조는 기존 helper/partial 책임으로 둔다.
  view에서 role/origin 조건이나 감사 조회를 직접 조합하지 않는다. 댓글 moderation 문구는 한국어·영어 locale을 사용한다.

### non-goals

신고/신고 큐, 자동 판정, AI moderation, 알림, teacher/Classroom moderation, Classroom 도메인,
학생 계정/PIN 로그인, 새로운 rate limit, Comment 이외 콘텐츠 lifecycle 변경과 기존 Jjaek moderation 재설계는 포함하지 않는다.
여기서 알림 제외는 이 Comment moderation 구현 단위에 한정된다.
후속 Comment hide/restore Notification 정책은 `docs/specs/notifications_mvp.md`를 따른다.

### Acceptance criteria

1. global admin은 현재 global admin이 아닌 작성자의 일반 Comment와 Group Comment를 hide/restore할 수 있다.
   운영 목적의 private 부모·private/inactive Group 조사도 유지하되 일반 interaction 권한은 늘리지 않는다.
2. global admin과 group admin의 자기 Comment는 self-hide/self-restore를 거부한다. 자기 댓글에는 author-first 정보 경계를 적용한다. 일반 작성자의 자기 삭제는 유지하며, 시스템 관리자의 일반 변경 요청에는 GA-01 활동 제한을 적용한다.
3. 현재 group admin은 운영 정지되지 않은 `active` 자기 Group의 허용된 타인 Comment를 숨기거나 기존 group-origin hide를 복구할 수 있다. 운영 정지·종료·재운영 승인 대기에는 두 조치를 모두 차단한다.
   개인·다른 Group·자기 Comment, 최초 개설 승인 대기 Group의 Comment, 부모/댓글 ID 바꿔치기는 direct request에서도 거부한다.
4. group admin의 현재 global admin 작성 Comment 신규 hide는 거부한다. 일반 사용자일 때 적법하게 발생한 group hide는
   관리자 계정의 과거 기록도 정상 운영 중인 Group의 현재 관리자가 복구할 수 있다. 과거 hide의 group snapshot과 author-first self-restore 금지를 유지한다.
   Group 관리자 이전 후 새 관리자는 같은 Group hide를 복구하고 이전 관리자는 조치·이력 권한을 잃는다.
5. group admin은 platform hide를 복구하지 못한다. 대상 작성자가 아닌 global admin은 group hide를 복구하며
   restore에는 platform authority를 남기고 원 hide의 group authority를 보존한다.
6. hide는 허용된 predefined public reason을 필수로 기록하고 internal note는 선택으로 허용한다.
   restore는 별개 공개 복구 사유가 필수다. 빈/미정의 hide 사유와 빈 restore 사유는 상태·이력을 바꾸지 않는다.
7. 상태 변경 또는 감사 기록 실패 시 모두 rollback한다. 중복 hide/restore와 과거 cycle restore는 거부한다.
   restore의 정확한 reversal 연결과 반복 cycle 전체 이력, restore 후 visible 상태의 이력 표시를 검증한다.
8. 과거 조치자의 계정 상태나 이후 Group 관리자 이전과 관계없이 기존 authority snapshot·사용자-facing 숨김 주체가 바뀌지 않는다.
9. 일반 사용자는 hidden Comment 위치의 placeholder·공개 사유·유지된 댓글 개수를 확인한다.
   작성자 정보·본문·메모·이력이 HTML/Turbo/form/excerpt로 유출되지 않고 부모 read boundary 밖에는 댓글 존재도 새로 노출하지 않는다.
10. 두 숨김 authority에 대해 작성자·현재 Group admin·global admin의 작성자 정보와 원문/메모/이력 경계를 정보 표대로 검증한다. 복구 후에는 기존 읽기 범위 안에서 작성자 정보와 기본 댓글 스타일을 다시 표시한다.
    Group admin에게 platform 이력을 노출하지 않고, admin inventory에서도 자기 Comment의 author-first를 우회하지 않는다.
11. 부모/Comment의 네 visible/hidden 조합을 검증한다. hidden 부모에서 기존 댓글 읽기와 자기 삭제는 유지하고
    신규 작성·기존 댓글 수정은 차단한다. 부모/자식의 hide/restore는 서로 전파되지 않는다.
12. hidden Comment의 작성자 수정은 visible 부모에서도 거부한다. 작성자 삭제는 hard delete로 처리하고 감사 row는 보존하며
    restore로 삭제 댓글을 재생성하지 않는다. 읽기 권한을 잃은 작성자의 기존 자기 삭제 cleanup도 정보 유출 없이 유지한다.
13. 댓글도 작성 권한도 없으면 detail/inline에 빈 panel이 없고, 작성 가능하거나 placeholder라도 남으면 필요한 panel을 유지한다.
    마지막 댓글 삭제의 HTML/Turbo 응답도 같은 결과를 보이며 hide는 댓글 개수를 바꾸지 않는다.

검증은 policy/request spec으로 direct 접근·역할별 정보 경계를, service/model spec으로
원자성·authority snapshot·반복 cycle·삭제 후 감사 보존을 고정한다. UI는 핵심 HTML/Turbo 노출과 empty-state를 확인하며
구체적인 마크업 구조를 과도하게 고정하지 않는다.

---

## 교실 공개 콘텐츠에 적용하는 공통 moderation 정책 (CL-08C)

[교실 콘텐츠 관리 명세](classrooms.md#교실-콘텐츠-관리-cl-08c)가 교실별 조회·조치 권한, 운영 상태, 비공개 제외 범위와 화면을 정의한다. 공개 콘텐츠 조사와 조치는 CL-08C-2에서 구현한다.

- 공개 교실 짹·댓글에는 동아리 콘텐츠와 같은 작성자 삭제와 운영자 숨김의 상태 분리, 대상 작성자 기준 author-first, 부모 짹과 댓글의 독립적인 조치, [원문·이력 공개 경계](#hidden-comment-정보-공개-범위)를 적용한다. 동아리 관리자에 대응하는 교실 운영 주체는 현재 담당 교사다.
- 일반 학생에게는 읽을 수 있는 숨김 짹·댓글의 대체 카드와 공개 사유를 표시한다. 숨김 댓글은 댓글 개수와 기존 위치에 포함한다. 숨긴 부모의 기존 댓글은 부모의 읽기 범위를 적용한다. 문맥별 조회와 원문·작성자 정보 보호는 [교실 명세의 숨김 표시 정책](classrooms.md#비공개-대화와-숨김-콘텐츠-표시)을 따른다.
- 교실 짹·댓글의 신규 공개 숨김 사유는 부적절한 내용, 개인정보 노출, 서비스 운영 방해, 기타로 제한한다. 화면과 서버는 같은 사유 목록을 사용하고 기존 감사 기록의 사유 표시는 보존한다. 복구의 별도 필수 공개 사유와 선택적 내부 메모는 공통 정책을 따른다. 실제 조치자와 조치 당시 권한을 감사 이력에 보존하고 숨김 안내·복구 권한은 저장된 권한을 기준으로 판단한다. 복구는 같은 대상의 현재 유효한 미복구 숨김을 검증하고 참조한다. 상태 변경과 감사 기록은 원자적으로 처리하며 반복 조치 이력은 누적 보존한다.
- 담당 교사와 시스템 관리자의 복구 및 내부 메모 접근은 [교실 권한 범위](classrooms.md#교실-콘텐츠-관리-cl-08c)를 적용한다. 조치 알림의 공통 표시와 전달 경계는 [알림 명세](notifications_mvp.md#교실-콘텐츠-조치-알림-cl-08c)를 따른다.

## 책임과 권한 범위

### global admin의 master operational authority

global admin은 서비스 전체에 대한 최종 운영 책임과 운영 개입 권한을 가진다. 관리자 전용 User·Group 조사 화면과
허용된 Jjaek·Comment 상세에서 일반 사용자가 볼 수 없는 비공개·숨김 콘텐츠를 조사하고, 명시적인 운영 조치를 수행한다.
현재 Group 기능에서는 승인과 운영 정보 조사뿐 아니라 운영상 필요한 active/inactive Group 관리자 이전을 포함한다.

이 권한은 모든 사용자 action을 대신 수행하는 superuser 권한이 아니다. 타인 이름의 Jjaek·Comment 작성, 타인의 원문
수정이나 작성자 삭제를 가장한 hard delete, 타인을 대신한 Like, 개인 Library·Bookshelf 관리 대행은 허용하지 않는다.
`ApplicationPolicy`에 모든 action을 허용하는 global admin bypass를 두지 않고 action별 운영 목적을 명시한다.
일반 Group scope와 `/groups/:id`에는 운영 조사용 global admin 예외가 있다. 특정 User의 일반 프로필에서는 Jjaek `ProfileScope`와 `/jjaeks/:id` 조회에 관리자 예외가 있지만, BookshelfEntry·BookActivity의 프로필 scope와 Library에는 관리자 전체 조회 예외가 없다.
반면 일반 Jjaek scope와 홈 feed scope는 UI 의미를 보존하기 위해 넓히지 않으며 전체 사용자 콘텐츠 조사의 기본 진입점은
admin inventory, 특정 User·Group 상세와 거기서 발견한 Jjaek 단건 상세다.

| 역할 | 책임 범위 | 허용되는 목표 권한 | 허용하지 않는 범위 |
| --- | --- | --- | --- |
| global admin | 서비스 전체 | 전체 User·Group·Jjaek·Comment 조회, 일반 User 정지·복구, 현재 global admin이 아닌 작성자의 Jjaek·Comment 숨김·복구, Group 운영 정지·복구와 관리자 이전 판단, moderation 이력과 platform/group-origin 내부 메모 확인. 교실 공개 콘텐츠 조사·조치와 학생 서재·독서 기록 열람에는 [CL-08C](classrooms.md#교실-콘텐츠-관리-cl-08c)의 교실 권한을 적용 | 관리자 본인의 계정·콘텐츠에 대한 시스템 운영자 제재, 운영자가 작성자 대신 원문을 수정하거나 작성자 삭제로 처리하는 행위, 교실 비공개 대화 조사, 학생 서재·독서 기록 변경 |
| group admin | 자신이 관리하는 Group | 구성원·가입 요청·초대와 기존 lifecycle 관리, 정상 운영 중인 자기 Group의 허용된 타인 Jjaek·책짹·Comment를 사유와 함께 숨김·복구, 자기 Group의 group-origin Jjaek·Comment moderation 내부 메모 입력·열람 | 서비스 전체 User 정지, 다른 Group이나 일반 공개 프로필 콘텐츠 관리, 원문 수정·hard delete, 신고자 신원·platform-origin 및 다른 Group 내부 메모 열람 |
| teacher | 현재 자신이 담당하는 Classroom과 Student | 기존 학생 관리·교실 참여. 정상 운영 중인 담당 교실의 공개 짹·댓글 숨김·복구에 CL-08C의 교실 권한을 적용 | 다른 교실 또는 일반 User 콘텐츠의 운영 조치, 비공개 대화에 대한 운영자 조사·조치 |
| platform moderator | 향후 위임받을 공개 SNS 운영 범위 | User·Group·Jjaek·Comment 조사와 정해진 moderation 조치를 위임받을 수 있다는 원칙만 확정 | global admin 지정·해제, 서비스 핵심 설정, 소유권·교사 권한 관리 |

일반 짹과 동아리 콘텐츠에 대한 global admin의 비공개 접근은 조사·안전·복구를 위한 운영 권한이다.
`private_jjaek`의 나만 보기와 `book_friends` visibility를 포함한 사용자 공개 설정은 이 운영 조사를 차단하지 않는다.
시스템 관리자는 초기 구축 시 생성하는 단일 운영 전용 계정이다. 앱에서 자격 부여·회수는 지원하지 않으며 과거 역할 변경 감사는 보존한다. 본인 계정과 콘텐츠에는 시스템 운영자 제재를 실행할 수 없다. 상세 정책은 [시스템 관리자 명세](global_admin_role_management.md)를 따른다.
group admin은 현재와 같이 Group당 정확히 한 명이며 이번 MVP에서 cardinality를 변경하지 않는다.

교실 비공개 글은 [교실 명세](classrooms.md)의 작성 당시 당사자와 현재 접근 권한 조건을 적용한다. 교실 공개 콘텐츠의 운영 조사와 조치는 [CL-08C](classrooms.md#교실-콘텐츠-관리-cl-08c)의 별도 경계를 따른다.

`platform_moderator`는 global admin의 공개 SNS moderation 병목을 줄이기 위한 미래 위임 역할이다.
이번 MVP에서는 role, DB 필드, UI, 권한을 구현하지 않는다. 이후 도입할 때 global admin 조건을 여러 policy에
복사하지 않고 공통 platform moderation 권한으로 분리할 수 있어야 하며 `p_moderator` 같은 축약어를 사용하지 않는다.
향후 위임 역할의 권한 부여 방식은 별도 정책에서 결정한다.

---

## Moderation 조치 기록

공통 감사 기반인 `ModerationAction`은 append-only action log로 구현되어 다음 정보를 보존한다.

- 대상 종류와 대상 ID
- 대상별 조치 종류(User `suspend`/`restore`, Group `suspend_group_operation`/`restore_group_operation`, GroupMembership `suspend_activity`/`restore_activity`, GroupMemberBan `ban_from_group`/`unban_from_group`, Jjaek·Comment `hide`/`restore`)
- 공개 가능한 사유
- 필요한 경우 공개 사유와 분리된 내부 운영 메모
- 처리자와 `created_at` 조치 시각
- Jjaek·Comment hide/restore의 행위 당시 `moderation_authority` snapshot
- 복구는 원 조치 row를 변경하지 않고 별도 row로 추가하며 `reversal_of`로 원 조치와 연결

계정 정지, 짹·댓글 숨김, 동아리 운영 정지 및 회원 활동 정지의 복구 폼은 관리자가 확인한 원조치 ID를
`expected_action_id`로 제출한다. 서비스는 기존 행 잠금 안에서 현재 미복구 조치를 조회하고 제출 ID가
일치할 때만 복구한다. 누락되거나 잘못된 ID 또는 이전 조치의 ID로는 상태·이력·알림을 변경하지 않는다.
현재 조치를 확인할 수 있는 복구 화면에는 “제재 상태가 변경되었습니다. 현재 조치를 다시 확인해 주세요.”라고 안내한다.

가역적 moderation은 현재 상태만 저장하지 않는다. 모든 제재와 복구를 append-only history로 보존하고,
현재 유효한 상태와 과거 전체 audit를 구분한다. 대상 당사자에게는 기본적으로 현재 상태와 공개 사유만 제공한다.
내부 운영 메모와 과거 전체 audit는 허용된 운영 권한자에게만 제공한다. global admin은 전체 platform moderation
audit를 조사하고, 현재 Group admin은 자기 Group 콘텐츠에 위임된 group-origin moderation history만 조사한다.
Group 자체의 운영 이력은 이 콘텐츠 moderation 이력과 별개다. global admin은 lifecycle event와 Group 대상
platform operation suspend/restore의 전체 이력·내부 메모를 조사한다. 현재 Group admin은 동아리 관리 화면에서
lifecycle event와 과거 platform operation suspend/restore의 공개 이력·공개 사유를 보되 platform 내부 메모는 볼 수 없다.
일반 회원에게는 허용된 현재 운영 정지 상태와 공개 사유만 제공하고 과거 전체 운영 이력은 노출하지 않는다.

정지·숨김 row는 복구 연결을 갖지 않으며 같은 원 조치를 두 번 복구할 수 없다.
이미 저장된 감사 row는 수정·삭제할 수 없고 대상이 hard delete되더라도 target type/ID와 감사 정보는 보존한다.
운영자는 콘텐츠 원문을 수정하지 않는다.

User 정지/복구, Group 운영 정지/복구, GroupMembership 활동 정지/복구, GroupMemberBan 제한/해제,
Jjaek·Comment 숨김/복구는 이 감사 기반에 연결되어 있다. 각 화면의 현재 이력 표시 범위는
`docs/architecture/current_system.md`를 따르며 Group 전체 이력 UI도 위 권한 경계대로 구현되어 있다.

---

## 사용자에게 보이는 정보

- 정지된 사용자는 로그인 시 일반 인증 실패와 구분되는 제한 상태를 확인할 수 있어야 한다.
- 숨겨진 콘텐츠 작성자는 제한 상태와 공개 가능한 사유를 확인할 수 있어야 한다.
- 신고자 신원과 내부 운영 메모는 대상 사용자에게 공개하지 않는다.
- 최소 MVP에서는 상태와 공개 사유를 해당 계정·콘텐츠 화면에서 확인할 수 있어야 한다.
- User 계정·Group 운영 정지/복구, Jjaek·Comment 숨김/복구의 Notification
  recipient와 공개 범위는 `docs/specs/notifications_mvp.md`에 확정되어 있다.
  이 알림은 상태·공개 사유를 해당 화면과 로그인 차단 시점에 안내하는 기존 흐름을 대체하지 않는다.

---

## 기본 남용 예방

회원가입·로그인 시도·Jjaek·책짹·Comment 작성·Like mutation 및 Group 생성·가입 요청·초대의 기본 rate limit은 구현되어 있다. 적용 경로, 초기 상한, 카운터와 응답 정책의 canonical 기준은 `docs/specs/basic_rate_limiting.md`다. 로그인 실패만 세는 전용 제한은 현재 구현 범위가 아니다.

운영 중 정상 사용과 차단 현황에 따라 상한을 조정하며, 후속 Classroom의 정상 동시 사용을 고려한다. Group 생성 총량 제한, 계정 연령과 고급 spam 정책은 기본 요청 rate limit과 구분한다.

---

## 운영 모니터링과 inventory

### 목적

- moderation 관리 도구는 발견, 조사, 조치, 복구, 감사의 흐름을 지원한다.
- inventory는 단순 전체 목록이 아니라 운영자가 많은 자료를 빠르게 훑는 고밀도 관리 화면이다.
- 표와 모바일 카드에 상태 배지, 검색, 조합 가능한 필터, 정렬, 페이지네이션을 적용한다.
- 기본 정렬은 최근 생성 또는 최근 활동 우선으로 한다.
- 목록에서 대상의 핵심 상태와 짧은 내용 일부를 확인하고 상세 조사 화면으로 이동할 수 있어야 한다.
- 필터와 페이지 위치는 query parameter로 표현해 새로고침과 뒤로 가기에서도 유지할 수 있어야 한다.
- 필터 초기화 수단을 제공한다.
- pagination 없이 전체 레코드를 한 번에 렌더링하지 않는다.
- User·Group 활동 화면의 필터 카드는 설명 문구 없이 제목·건수와 기존 필터를 표시하며,
  필터 축은 `영역`·`유형`으로 간결하게 표시한다. Group에는 기존 유형 필터만 제공한다. 모바일 사용자 활동 필터의 터치 영역은 최소 44px을 확보한다.
- Tailwind `lg`(1024px) 이상에서는 사용자·동아리·교실 관리 목록과 사용자·동아리 활동 표를 뷰포트 너비의 약 95%로 중앙 정렬한다. 사용자·동아리 관리 목록의 최근 활동에는 유형, 해당하는 동아리 이름, 시각을 배치할 공간을 확보하고 작업 링크는 한 줄로 배열한다. 관리 내비게이션과 필터는 공통 본문 폭을 사용한다.
- `lg` 미만에서는 `/admin`, `/admin/users`, `/admin/groups`, `/admin/classrooms`, `/admin/users/:id/content`, `/admin/groups/:id/content`의 동일한 조회 결과를 같은 순서로 모바일 카드에 표시한다. 카드에서 관리 대상을 확인하고 작업할 때 가로 스크롤이 필요 없어야 한다. 카드와 표의 HTML ID는 구분하며 필터, 페이지네이션, 기존 작업의 권한·경로와 복귀 조건을 공유한다.
- 관리 표의 긴 이름은 말줄임을 포함해 15자까지 표시하고 `title`로 전체 이름을 제공한다. 사용자 활동의 영역 이름과 동아리 활동의 작성자 이름을 줄여 본문 열의 공간을 확보한다.
- 관리자 동아리 상세·활동 및 `context=admin` 회원 관리는 공통 타이틀 카드에서 대표 썸네일·이름·대표 색상 띠·유형 및 상태 배지·관리자 프로필과 활성 회원 수를 표시한다. 회원 미리보기 대신 관리자 썸네일과 이름을 기존 프로필로 연결한다. 현재 화면을 제외한 ‘상세’, ‘회원 관리’, ‘활동’ 버튼을 권한에 따라 표시하며 개설 승인은 상세의 운영 관리 영역에서 제공한다. 회원 관리의 관리자 내비게이션과 목록 복귀는 시스템 관리자에게만 적용한다. 콘텐츠 행과 카드에는 각 콘텐츠의 작성자 정보를 표시한다.
- 사용자 목록 카드는 식별 정보와 역할 배지를 왼쪽에, 기존 상태 배지를 오른쪽 상단에 표시한다. 사용자 카드의 긴 이름과 이메일은 줄바꿈하고, 가입 시각은 최근 활동 아래 오른쪽에 독립 행으로 표시한다. 동아리·교실은 목록 표와 모바일 카드 모두 대표 썸네일 또는 기본 아이콘 옆에 이름과 배지를 표시한다. 동아리 카드는 관리자 이름·아바타와 활성 회원 수를 같은 줄에 배치하고, 개설 시각은 이름·유형·상태 배지 아래 오른쪽에 표시한다.
- 두 카드의 최근 활동은 한 줄로 표시하고 넘치는 요약에는 말줄임을 적용한다. 상세·활동·회원·조건부 승인 등 기존 작업 링크는 카드 하단 오른쪽 독립 행에 두고 최소 44px 터치 영역을 확보한다. 동아리 목록의 상세·활동·회원은 320px에서도 한 줄에 표시한다.
- 관리자 사용자 상세와 활동은 썸네일, 이름, 이메일, 계정 상태·역할 배지, 가입 시각과 해당하는 정지·탈퇴 시각을 하나의 공통 타이틀 카드에 표시한다. 이름은 가용 너비에서 말줄임하고 `title`에 전체 이름을 유지한다. ‘활동’과 ‘상세’ 버튼은 넓은 화면에서 카드 오른쪽 상단에, 모바일에서는 동아리·교실 카드처럼 정보 아래 오른쪽에 배치한다. 콘텐츠 건수와 유형 필터는 활동 화면의 필터 카드에서 확인한다.
- 모바일 사용자 활동 카드는 기존 영역 표시를 사용한다. 동아리 활동 카드에는 썸네일과 작성자 이름을 첫 행에 표시하고, 유형 배지·작성 시각·상태 배지를 보조 정보 행에 둔다. 두 카드의 영역·작성자 이름은 표와 같은 15자 말줄임을 적용한다. 본문과 허용된 첨부·원문 요약은 각 항목을 한 줄로 표시하고 넘치는 내용에 말줄임을 적용한다. 동아리·교실의 전체 보기, 유형별 보기와 작업 버튼은 각 도메인의 [동아리 명세](group_content_management.md#thread와-필터), [교실 명세](classrooms.md#콘텐츠-관리-화면과-알림)를 따른다.
- 시스템 관리자 조회 문맥의 모바일 동아리 회원 목록은 현재·초대 회원의 이름 줄바꿈을 허용하고 역할·활동·초대 상태 배지를 이름 아래에 표시한다. 허용된 조작은 하단 오른쪽에 둔다. 일반 동아리 관리자 문맥의 배치와 기존 권한·조작 노출 조건을 유지한다.
- `/admin/users`, `/admin/groups`, `/admin/groups/:id`의 활동 화면 이동 버튼은 `활동`으로 표시한다.
  다른 화면의 활동 버튼과 콘텐츠 moderation의 `콘텐츠 관리` 명칭은 유지한다.

### 관리자 목록·콘텐츠 페이지 크기

- `/admin/users`, `/admin/users/:id/content`, `/admin/groups`, `/admin/groups/:id/content`는
  `30건 보기 / 50건 보기 / 100건 보기`를 제공한다. 기본값은 30건이며 `per_page`는 30, 50, 100만
  허용한다. 누락되거나 잘못된 값은 30건으로 처리한다.
- 건수 변경은 기존 검색·필터·정렬 조건을 유지한 GET 요청으로 첫 페이지부터 조회한다.
  페이지 이동은 `per_page`와 현재 조건을 보존한다.
- 위 네 관리자 화면은 처음·이전·숫자·다음·마지막 탐색을 제공한다. 현재 번호는 링크 없이 진하게
  강조하고, 현재 페이지 전후 2개와 첫·마지막 번호를 항상 표시하며 생략 구간은 `…`으로 표시한다.
  첫 페이지에서는 처음·이전을, 마지막 페이지에서는 다음·마지막을 비활성화한다.
  페이지가 하나뿐이면 탐색 UI를 숨기되 전체 건수·현재 표시 범위는 유지한다. 모바일에서는 링크를 줄바꿈한다.
  번호는 기존 페이지 객체의 현재·전체 페이지 수로 계산하며 추가 DB 조회를 하지 않는다.
  다른 화면의 공용 이전·다음 페이지네이션은 유지한다.
- User·Group 목록은 행 단위, User 콘텐츠는 기존 짹·댓글 통합 테이블의 항목 단위로 페이지를 나눈다. Group·Classroom 콘텐츠의 전체 보기는 스레드, 유형별 보기는 선택한 짹·댓글을 단위로 한다.
- User 콘텐츠는 작성 시각·레코드 종류·ID를, Group·Classroom 전체 보기는 최신 활동 시각·원본 ID를 사용한다. Group·Classroom 유형별 보기는 작성 시각·콘텐츠 ID로 정렬한다. DB에서 limit/offset을 적용한 현재 페이지와 필요한 연관만 일괄 로드한다.
- 기존 접근 권한, 숨김·삭제 콘텐츠의 조사 범위, 상태 배지와 숨김·복구 경로는 유지한다.
  일반 동아리 관리자 콘텐츠 화면의 페이지 크기는 기존 50건을 유지한다.

### 권한 경계

- global admin은 기존 사용자·동아리 inventory를 조회한다. CL-08C의 교실 공개 콘텐츠 조사는 해당 교실의 전용 관리 범위에서 제공한다.
- group admin은 자신이 관리하는 Group 내부의 구성원과 콘텐츠만 모니터링한다.
- 담당 교사의 CL-08C 콘텐츠 관리 목록은 현재 담당 교실의 공개 콘텐츠로 제한한다. 교실의 비공개 짹·댓글은 운영자 목록·검색·집계 전에 제외한다.
- `platform_moderator`가 도입되면 위임받은 플랫폼 범위에서 같은 monitoring 기반을 재사용한다.
- 서버측 권한 scope를 먼저 적용한 뒤 그 결과 안에서 검색·필터·정렬한다.
- URL query parameter를 조작해 다른 Group·Classroom·비공개 콘텐츠로 조회 범위를 넓힐 수 없어야 한다.
- 필터링은 client 화면에서 항목을 감추는 방식만으로 구현하지 않는다.

### 현재 구현과 closure 경계

시스템 관리자 배지는 댓글 → 다시짹 → 동아리짹 → 짹 순서로 하나만 표시한다. 색상은 각각 노랑·보라·초록·파랑이며
공통 helper/partial을 사용한다. 다시짹은 기존 `requote?`를 따르므로 원문 삭제 후에도 같은 배지다.
사용자 활동 카드와 필터는 짹/동아리짹/다시짹/댓글이며 개인·동아리 일반 짹에서 다시짹을 제외한다.
사용자 활동의 전체 건수는 기존 관리자 조회 범위에 현재 검색·영역·상태·유형 조건을 적용한 결과를 기준으로 표시한다.
시스템 관리자 동아리 콘텐츠 필터도 일반 동아리짹과 다시짹을 구분하며 기존 thread 단위는 유지한다.
사용자 콘텐츠 목록의 유형 선택은 영역 선택과 같은 segmented navigation으로 전체/짹/동아리짹/다시짹/댓글을
표시하며 숫자 카드는 사용하지 않는다. 사용자 상세 타이틀은 ‘활동’ 버튼으로 콘텐츠 목록에 연결한다.
사용자 활동의 동아리 이름은 영역과 함께 표시한다. 본문 아래에는 한 권이면 첫 번째 첨부 책 제목, 여러 권이면 `첫 번째 책 제목 외 N권`,
다시짹·댓글이면 `원문 작성자 : 원문 일부`를 각 한 줄 말줄임으로 표시한다. 배지를 중복 표시하지 않는다.
책이 없으면 책 보조 정보를 생략한다. 첨부 순서를 따르며 현재 짹 자신의 책만 같은 관리자 helper로 요약한다.
삭제된 짹과 동아리 관리자의 platform-hidden 콘텐츠에는 보조 정보를 표시하지 않는다.
최근 활동 선택·집계·페이지 단위·바로가기 및 기존 moderation 권한·조치에는 변경이 없다.

현재 global admin은 User·Group top-level inventory, User 작성자 기준 flat content timeline,
Group 문맥 기준 post thread inventory를 사용한다. Group inventory는 root Jjaek과 Comment를 묶어
최근 Comment부터 root 순으로 표시하고, thread의 최근 활동 시각을 기준으로 DB에서 정렬·페이지네이션한다.
검색·유형·상태 조건은 Group thread 포함 여부를 결정하며 포함된 thread의 전체 문맥을 표시한다.
두 content inventory는 공통으로
`전체 / 정상 / 숨김 / 삭제` 상태 필터를 제공한다. Jjaek의 정상은 `deleted_at`과 `hidden_at`이 모두 없는 상태,
숨김은 삭제되지 않고 `hidden_at`이 있는 상태, 삭제는 `deleted_at`이 있는 상태다. Comment는 `hidden_at`에 따라
정상과 숨김만 구분하며 삭제 상태를 새로 만들지 않는다. hidden Comment도 두 timeline에서 숨김으로 표시·필터한다.
Group top-level inventory는 lifecycle 상태, 재활성화 대기와 operation suspended를 하나의 현재 상태 badge·필터로 제공한다.
`operation_suspended_at`이 있으면 lifecycle 상태보다 운영 정지를 우선 표시한다.

이 moderation closure는 완료되었다. 서비스 전반의 기본 rate limit도 구현되어 있으며 `docs/specs/basic_rate_limiting.md`를 따른다.
서비스 전체 Jjaek/Comment 전역 inventory는 현재 contextual investigation과 별개로 필요성을 판단할 후속 항목이며,
Classroom 이전 필수 완료 항목으로 단정하지 않는다. User 가입 기간·Group 생성 기간 같은 고급 필터도 현재 구현이 아니다.

### 대상별 최소 검색·필터

| 대상 | 검색 | 최소 필터 | 최소 정렬·표시 |
| --- | --- | --- | --- |
| User | 이름·이메일 | 정상·정지·탈퇴 상태, global admin 여부, 가입 기간(후속) | 최근 가입·오래된 가입, 계정 상태, 가입 시각 |
| Group | 이름·group admin | Group 종류, pending/active/inactive lifecycle·재활성화 대기·operation suspended를 합친 현재 상태, 생성 기간(후속) | 최근 생성·최근 갱신, group admin, 구성원 수와 상태 |
| Jjaek | 본문 일부·작성자 | 개인·Group 문맥의 짹/동아리짹, 작성자 삭제·운영 숨김 상태, 작성 기간(후속) | 최신·오래된 순, 작성자, 문맥, 상태, 짧은 내용 |
| Comment | 본문 일부·작성자·원 Jjaek | 개인·Group 문맥, 정상·숨김 상태, 작성 기간(후속) | 최신·오래된 순, 작성자, 원 Jjaek, 상태, 짧은 내용 |
| Moderation 이력 | 대상·처리자 | 조치 종류, 대상 종류, 유효·복구 상태, 처리 기간 | 최근 조치·복구 순, 처리자, 사유, 상태 |

이 표는 일반 SNS의 현재 구현, closure와 후속 탐색 범위를 함께 적는다. 학생 명단과 교실 공개 콘텐츠 관리 목표는 [교실 명세](classrooms.md)를 따른다.
Moderation 이력의 별도 전역 inventory 제공도 확정하지 않았다. query class, scope, gem이나 DB 구조를 확정하지 않는다.

### 기본적인 활동 관찰

- 기간 필터가 필요하면 후속 구현에서 최근 일정 기간의 User·Group·Jjaek·Comment를 좁혀 볼 수 있다.
- 현재 특정 사용자·Group 문맥의 콘텐츠를 연속해서 확인하며 작성 기간 필터는 후속으로 둔다.
- 최근 작성량이 많은 사용자를 확인할 필요가 있지만 초기에는 기존 데이터로 안전하고 효율적으로 계산할 수 있는 범위에서 제공한다.
- 신규 가입 직후 반복 작성처럼 운영자가 직접 확인할 가치가 있는 패턴을 필터 조합으로 좁힐 수 있어야 한다.
- 자동으로 악성 사용자라고 판정하거나 제재하지 않는다.
- 의심 활동 표시만으로 정지·숨김이 실행되지 않으며 운영자의 개별 확인과 사유 입력이 필요하다.

### 과도한 감시 방지

moderation monitoring에는 다음을 포함하지 않는다.

- 일반 사용자의 모든 페이지 열람 기록 수집
- 독서 시간이나 클릭 경로 추적
- 기기 fingerprinting
- 필요 이상의 IP·위치 정보 보존
- 사용자별 위험 점수나 비공개 평판 점수
- 실시간 전면 감시 dashboard
- AI에 의한 자동 유해 판정과 자동 제재
- monitoring을 위한 새로운 개인정보의 무제한 수집

운영 모니터링은 이미 서비스 운영에 필요한 계정·콘텐츠·상태·작성 시각을 중심으로 하며,
새로운 행동 추적 시스템을 의미하지 않는다.

### 안전성과 성능

- 검색어와 필터 값은 서버에서 검증한다.
- 잘못된 필터 값은 권한 범위를 넓히거나 오류 정보를 노출하지 않아야 한다.
- 목록 query에서 N+1을 피한다.
- 구성원 수·콘텐츠 수 같은 집계는 전체 row를 메모리에 올리지 않는 방식이어야 한다.
- 검색·필터를 위해 필요한 index는 실제 구현 브랜치에서 query와 데이터 규모를 확인한 뒤 결정한다.
- 초기 MVP에서는 저장된 filter preset, 복잡한 분석 chart, export, bulk action을 추가하지 않는다.

---

## Classroom 구현 전 최소 완료 범위

다음은 Classroom의 본격적인 교사·학생 운영 전에 완료할 필수 기반이다.

- global admin의 User 모니터링 목록: 검색·기본 상태 필터·정렬·페이지네이션
- global admin의 Group 모니터링 목록: 검색·종류·lifecycle·operation 필터·정렬·페이지네이션
- admin User·Group 상세의 Jjaek·Comment contextual investigation과 공통 상태 필터
- User 정지·복구
- Jjaek·책짹·Comment 숨김·복구
- group admin의 자기 Group 콘텐츠 검색·필터와 숨김·복구
- 모든 moderation 조치의 사유·처리자·시각 기록
- 가입·로그인·작성의 기본 rate limit

서비스 전체 Jjaek/Comment 전역 inventory와 고급 기간 필터는 별도 필요성 판단 항목으로 둔다.

teacher의 자기 Classroom moderation은 Classroom 구조가 존재해야 구현할 수 있으므로 Classroom 개발과 함께 연결하되,
실제 교사·학생 배포 전 필수 release gate로 둔다.

---

## 상태 분리

| 대상 | 정상 상태 | 사용자 lifecycle | 운영 moderation | 재사용하면 안 되는 상태 |
| --- | --- | --- | --- | --- |
| User | 정상 | 본인 탈퇴 | 운영자 정지 | `withdrawn_at`을 정지로 재사용 금지 |
| Group | 운영 중 | group admin 종료·비활성 | 플랫폼 운영 정지 | `inactive`를 운영 정지로 재사용 금지 |
| Jjaek | 정상 | 작성자 삭제 | 운영자 숨김 | `deleted_at`을 숨김으로 재사용 금지 |
| Comment | 정상 | 작성자 hard delete(별도 삭제 상태 없음) | 운영자 숨김 | hard delete와 숨김 상태 통합 금지 |
| GroupMembership | 참여 상태 | 탈퇴·내보내기 | 활동 정지·복구, 별도 GroupMemberBan 이용 제한 | membership 종료를 ban으로 해석 금지 |

이 표는 의미와 불변 조건만 고정하며 schema 설계를 확정하지 않는다.

---

## 이번 MVP에서 제외하는 기능

- `platform_moderator` 실제 role과 관리 UI
- 사용자 신고 접수와 신고 queue
- 대량 bulk moderation
- AI 자동 moderation
- strike 또는 점수 시스템
- shadow ban
- 완전한 appeal workflow
- 외부 moderation 서비스
- 학생 콘텐츠 자동 공개
- 여러 group admin
- Classroom schema·PIN 인증·학생 명단
- 정교한 운영 분석 dashboard

---

## 남은 구현 경계

User·Group inventory, contextual content timeline, User/Group/GroupMembership/GroupMemberBan 및
Jjaek·Comment moderation의 현재 구현은 위 절에 기록했다. 신규 User·Group 정지 사유 선택,
Group operation 전체 이력 UI, hidden Comment와 operation 상태의 inventory 표시·필터까지 이번 moderation closure에서 완료했다.
가입·로그인·콘텐츠 작성·반복 mutation 및 Group 요청의 기본 rate limit은 구현되어 있으며
`docs/specs/basic_rate_limiting.md`를 따른다. 고급 abuse-prevention 정책은 별도 후속 판단 범위다.
교실·학생 계정과 공개 콘텐츠 moderation의 현재 구현 및 후속 범위는 [현재 시스템 문서](../architecture/current_system.md)를 따른다.
신고 접수·queue와 별도 `platform_moderator` 역할은 미구현 후속 후보이며 권한·처리 흐름은
별도 설계가 필요하다. 관리자 검색·조사 기능의 고급 기간 필터와 전역 콘텐츠 inventory는
필요성·권한·성능을 확인한 뒤 고도화한다. 현재 완료된 숨김·복구·운영 정지와
문맥별 콘텐츠 inventory를 이 후보에 포함하지 않는다.
