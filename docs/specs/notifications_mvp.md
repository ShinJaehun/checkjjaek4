# Notifications MVP

## 목적

이 문서는 checkjjaek4에서 `Notification` 모델을 도입한 이후의
통합 알림 기준을 정리한다.

이 문서는 Notification의 canonical spec이다.
기존에는 `BookFriendship.pending` 기반 badge로 관계 요청 알림을 처리했지만,
Notification 모델 도입 후에는 `book_friendship_requested` action으로 통합한다.

---

## Notification의 역할

`Notification`은 사용자의 알림 inbox와 읽음 상태를 담당한다.

`Notification`은 각 도메인 객체의 source of truth를 대체하지 않는다.

- `BookFriendship`은 관계 요청과 수락/거절 상태의 source of truth다.
- `Jjaek`은 사용자가 남긴 글과 ReJjaek 문맥의 source of truth다.
- `Comment`는 Jjaek 댓글의 source of truth다.
- `GroupLifecycleEvent`, `GroupMembershipEvent`, `ModerationAction`은 각각의 lifecycle/moderation 사건을 기록하는 source of truth다.

즉, Notification은 "사용자가 확인해야 할 일"의 진입점이며,
도메인 상태 자체를 저장하거나 판정하는 모델이 아니다.
Lifecycle/moderation 알림의 `notifiable`은 가능한 한 User/Group 같은 현재 대상이 아니라
실제 사건을 기록한 audit/event row를 가리킨다. 새 generic event system이나
별도 notification framework는 만들지 않는다.

### 계정 탈퇴와 알림 보존 (NT-FIX-01)

- 발신자가 탈퇴하면 다른 수신자에게 보낸 책친구 신청·수락, 프로필 짹, 댓글, 다시짹 알림 5종을 정리한다.
- 시스템 관리자·동아리·교실의 공식 운영 알림 55종은 다른 수신자의 기록으로 보존한다. 운영 조치·생명주기·관리자 이전과 내부 관리자 인계, 동아리 가입 신청·초대 등 회원 관리 절차를 포함한다. 공지 게시 1종과 교실 비공개 짹·댓글 2종도 기존대로 보존한다.
- 수신자 본인이 탈퇴하면 자신의 수신 알림을 정리한다. 교실 비공개 짹·댓글 알림은 기존 예외로 보존하며 기존 인증·접근 조건을 적용한다.
- 보존된 알림에는 현재 권한과 기존 목적지 대체 규칙을 적용한다. 조치자 정보는 공식 주체 표시 또는 기존 익명·대체 표시를 사용한다. 탈퇴 과정에서 원본 사건이 제거되는 경우에도 알림을 보존하고 기존 대체 문구와 경로를 사용한다.
- 탈퇴한 User에게 새 알림을 만들지 않는다. 전달 시 계정 상태를 확인하며, 수신 제외는 콘텐츠 작성이나 운영 조치의 결과에 영향을 주지 않는다. 정지 User와 Student에는 각 알림 유형의 기존 수신 기준을 적용한다.

---

## 공통 표시와 문구 (NT-00B, NT-00C, NT-00D)

- 사용자 관점의 1인칭을 기본으로 한다. 한국어는 ‘회원님의 짹·댓글’, ‘회원님을’, ‘회원님에게’ 대신 ‘내 짹·댓글’, ‘나를’, ‘나에게’를 사용한다. 개별 콘텐츠는 ‘짹’으로 통일하고 영어도 사용자 관점으로 표현한다.
- 카드 본문에서 열람 권한이 허용하는 인물·동아리·교실의 24px 썸네일을 각 이름 바로 앞에 배치한다. 썸네일만 인라인 블록으로 정렬하고 이름·조사·본문에는 같은 기준선과 일반 줄바꿈을 적용한다. 이름과 조사 사이에는 공백을 추가하지 않는다. ‘나’, ‘내’와 같은 대명사는 텍스트로 표시한다. 본문에 공식 발신 주체의 썸네일이 있으면 그 위치에 한 번만 표시한다. 본문과 별개로 공식 발신 주체를 나타내는 이미지는 카드 왼쪽에 유지한다. 카드 전체에 기존 목적지 링크 하나를 제공하며 시간·읽음 상태·페이지네이션과 Turbo prefetch 차단을 유지한다.
- 소셜 상호작용은 실제 행위자의 표시 이름과 썸네일을 사용한다. 동아리의 공식 운영 조치는 실제 조치자의 이름·썸네일을 공개하지 않고 기존 조회 경계 안에서 동아리 이름과 썸네일을 사용한다. 시스템 관리자 조치는 ‘시스템 관리자’와 책짹 로고를, 시스템 공지는 ‘책짹 운영자’와 책짹 로고를 사용한다. 감사 기록의 실제 조치자는 보존한다.
- 운영 조치의 공개 사유와 동아리 개설·재운영 거절 사유는 카드 안에서 별도 인용 박스로 표시한다. 접근할 수 없는 소셜 콘텐츠와 공지에는 기존 대체 문구를 표시하며 개인·동아리 식별 정보와 콘텐츠 제목을 렌더링하지 않는다. 기존 운영 알림에 이미 제공되던 사건 정보와 안전한 복귀 링크는 이어서 사용하며 현재 열람 권한이 없는 동아리의 썸네일은 표시하지 않는다.
- NT-00B는 소셜·공지를 개선하고 다른 알림에 공통 렌더링을 적용한다. NT-00C는 시스템 관리자의 동아리 콘텐츠 조치, 동아리 개설·재운영 신청과 거절, 관리자 권한 이전의 표시를 정비한다. NT-00D는 공통 카드에 교실 생명주기와 짹·댓글 문구, 교실 썸네일, 공개 사유 표시를 적용한다.

### 소셜 알림 문구

| 사건 | 표시 |
| --- | --- |
| 책친구 신청 | 사용자님이 책친구를 신청했습니다. |
| 책친구 수락 | 사용자님이 책친구 신청을 수락했습니다. |
| 프로필 짹 | 사용자님이 내 프로필에 짹을 남겼습니다. |
| 개인 짹 댓글 | 사용자님이 내 짹에 댓글을 남겼습니다. |
| 동아리 짹 댓글 | 동아리 이름에서 사용자님이 내 짹에 댓글을 남겼습니다. |
| 프로필 대화 댓글 | 사용자님이 프로필 대화에 댓글을 남겼습니다. |
| 개인 다시짹 | 사용자님이 내 짹을 개인 소식에 다시짹했습니다. |
| 동아리 다시짹 | 사용자님이 내 짹을 동아리 이름에 다시짹했습니다. |
| 동아리 안에서 다시짹 | 사용자님이 내 짹을 동아리 이름 안에서 다시짹했습니다. |

사용자와 동아리 이름은 실제 표시 데이터로 치환한다. 동아리 이름 뒤에 ‘동아리’를 덧붙이지 않는다. 프로필 대화 댓글은 수신자가 원글 작성자인지와 관계없이 같은 문구를 사용한다.

---

## 기존 관계 요청 알림과의 관계

기존 받은 책친구 요청 badge는
`BookFriendship.pending` 데이터를 직접 세는 초기 MVP였다.

`Notification` 모델 도입 후에는 받은 책친구 요청도
`Notification`으로 생성한다.

다만 두 상태는 분리한다.

- 알림을 읽음 처리해도 `BookFriendship`의 `pending` 상태는 바뀌지 않는다.
- 책친구 요청 수락/거절은 여전히 `/account/relationships`에서 처리한다.
- 관계 요청 처리 권한은 기존 `BookFriendshipPolicy`와 controller 흐름을 따른다.

---

## 관계 알림의 soft rejection 원칙

상대방이 불쾌하게 느낄 수 있는 관계 이벤트는
상대에게 `Notification`으로 직접 알리지 않는다.

아래 이벤트는 상대방에게 `Notification`을 생성하지 않는다.

- 책친구 요청 거절
- 내가 보낸 책친구 요청 취소
- 책친구 관계 해제
- 소식받기 해제

이 이벤트들은 action을 수행한 현재 사용자에게만 flash로 안내한다.

예:

- "책친구 요청을 거절했습니다."
- "책친구 신청을 취소했습니다."
- "책친구 관계를 해제했습니다."

책친구 요청 수락은 원래 신청자에게 알린다. 수락한 사용자의 이름과
avatar를 표시하고, 클릭하면 수락한 사용자의 프로필로 이동한다.

---

## 현재 구현된 social action 범위

현재 구현된 social `Notification` action은 아래 다섯 가지다.

- `book_friendship_requested`
- `book_friendship_accepted`
- `profile_jjaek_created`
- `comment_created`
- `requote_created`

좋아요, follow, feed성 활동은 이 범위에 포함하지 않는다.

책친구 요청 거절, 보낸 요청 취소, 책친구 관계 해제,
소식받기 해제도 알림 action으로 만들지 않는다.

### 콘텐츠 저장과 책친구 처리 이후의 알림 실패

프로필 짹·다시짹·댓글을 저장한 뒤 기존 권한과 수신자 조건을 충족하면 알림 저장을
시도한다. 알림 저장 호출에서 `ActiveRecord::RecordInvalid`,
`ActiveRecord::RecordNotSaved`, `ActiveRecord::StatementInvalid`가 발생하면
서버 오류 로그에 action, notifiable ID, 예외 클래스만 기록한다.
해당 알림은 누락될 수 있으며, 작성자에게는 기존 콘텐츠 저장 성공 응답을 반환한다.
사용자 경고, 자동 재시도, 백그라운드 작업은 추가하지 않는다.
콘텐츠 저장과 알림 권한 판단에는 기존 오류 처리를 적용한다.

책친구 신청·수락 알림도 관계 변경을 commit한 뒤 전달하며 같은 저장 예외와 오류 로그 기준을 적용한다.
알림 저장에 실패해도 확정된 관계 상태와 기존 성공 응답을 유지한다. 관계 변경 자체의 오류는 기존 흐름에서 처리한다.

### 교실 비공개 콘텐츠

- 비공개 교실 짹과 댓글의 작성은 상대 당사자에게 같은 `Notification` inbox의 알림을 보낸다. User와 Student ID가 같아도 별개의 인증 주체로 처리한다.
- 알림은 User 또는 Student 한 명을 수신자로, User 또는 Student 한 명을 발신자로 저장한다. 같은 인증 주체의 자기 알림을 금지한다. 기존 공지사항은 공지 명세에 따라 수신 범위에 해당하는 게시자에게도 전달한다.
- 알림 저장은 콘텐츠 commit 이후 시도하며 위 저장 실패 정책을 따른다. 교실 자동 종료의 시스템 알림에는 발신자 없음 예외를 유지한다.
- 학생은 자신의 교실 알림만 받는다. 열람 가능한 비공개 짹·댓글만 조회와 페이지네이션, 미확인 개수 및 읽음 처리에 포함한다. 삭제된 짹의 짹 알림은 제외하며 삭제 표시 뒤 보존된 댓글의 알림은 현재 댓글을 열람할 수 있는 당사자에게 표시한다. 권한 상실로 알림을 삭제하지 않는다. 자세한 접근 조건은 [교실 명세](classrooms.md)를 따른다.
- 열람 가능한 카드는 ‘교실 이름에서 발신자님이 내게 짹을 보냈습니다’ 또는 ‘교실 이름에서 발신자님이 내게 댓글을 남겼습니다’로 표시한다. 교사와 학생에게 같은 문장 구조를 쓰고 이름 앞에 교실 타이틀의 기본 이미지와 발신자 썸네일을 각각 배치한다. 학생 발신자는 캐릭터를 사용한다. 교사 발신자는 교사에게는 사용자 프로필 썸네일, 학생에게는 기본 아바타를 표시한다. 접근할 수 없을 때는 기존 대체 처리와 목적지를 사용한다.

### 교실 생명주기 표시

- 교실명은 저장된 이름을 그대로 표시하고 타이틀 카드의 기본 이미지를 24px로 사용한다.
- 직접 개설 신청·취소·종료에는 `ClassroomLifecycleEvent`에 기록된 교사 조치자의 이름과 프로필 썸네일을 사용한다. 조치자를 표시할 수 없으면 사건 중심 문구를 사용한다. 개설 승인·거절과 직접 운영 정지·복구에는 시스템 관리자와 책짹 로고를 표시한다.
- 교사 자격 회수 또는 계정 정지에 따른 운영 정지와 자격 회수 또는 계정 탈퇴에 따른 신청 취소는 `cause`를 기준으로 중립적으로 표현한다. 정기 자동 종료 카드는 교실과 자동 종료 사실을 표시한다.
- 개설 거절, 운영 정지·복구·종료의 공개 사유와 정기 자동 종료의 원인은 공통 인용 박스에 표시한다. 연쇄 취소에서 기존에 공개하던 원인도 여기에 표시한다. 카드 사유는 이 이벤트들의 공개 사유 또는 `detail_label`의 원인 문구로 한정한다.
- 본문과 사유는 이벤트 당시 담당 교사인 수신자와 현재 관리자 상세 열람이 가능한 수신자에게 표시한다. 이 표시 조건은 교실 상세 링크의 현재 접근 권한과 독립적이다. 기존 사건별 조치와 접근 정책은 [교실 명세](classrooms.md)를 따른다.

### 교실 인계와 운영 복구 요청 알림 (CL-09G)

| 사건 | 수신자 |
| --- | --- |
| 인계 요청 | 대상 교사 |
| 인계 완료 | 요청자와, 관리자 인계의 경우 이전 담당 교사 |
| 인계 거절 | 요청자 |
| 직접 취소 | 대상 교사 |
| 자동 취소 | 요청자와 대상 교사 |
| 운영 복구 요청 | 정상 활성 시스템 관리자 전체 |

- 인계 완료의 발신자는 직접 수락한 신규 담당 교사다. 감사 이벤트의 조치자는 인계 요청자로 유지한다. 수락과 함께 자동 운영 재개가 완료되면 신규 담당 교사는 기존 운영 복구 알림을 받는다.
- 실제 사건과 감사 기록이 commit된 뒤 수신자별로 한 번 전달한다. 전달 실패는 운영 기록에 영향을 주지 않는다. 운영 복구 요청은 정지 이벤트마다 한 번 기록하고 전달한다. 자동 취소는 발신자 없는 시스템 알림이며 실제 조치자와 취소 사유는 감사 기록에 보존한다.
- 여섯 유형은 공식 운영 알림으로 보존한다. 발신자 탈퇴나 수신자의 권한 상실 후에도 사건 당시 교실 이름을 표시한다. 정지 중인 수신자에게 인계 결과를 전달하며, 탈퇴한 수신자에게는 신규 알림을 만들지 않는다. 수신자가 탈퇴하면 기존 수신함 정리 정책을 적용한다.
- 교사 주도 인계 및 운영 복구 요청은 교실 공식 아이덴티티로, 관리자 주도 인계와 자동 취소는 책짹 로고로 표시한다. 본문에 사건 당시 교실 이름과 표시 가능한 교사 이름을 넣어 요청·처리 주체를 표현한다. 관리자 인계 요청은 시스템 관리자와 이전 담당 교사를 표시한다. 인계 완료는 신규 담당 교사의 인수를 알리며, 관리자 인계의 이전 담당 교사에게는 신규 담당 교사로의 변경을 알린다. 관리자 수동 취소는 시스템 관리자를 주체로 표시한다. 교사 이름을 사용할 수 없으면 사건과 교실 이름을 담은 대체 문구를 표시한다.
- 한·영 본문에는 교실과 교사 이름 바로 앞에 각각 공용 24px 교실 기본 썸네일과 해당 교사의 썸네일을 배치한다. 교실 공식 아이덴티티는 본문의 교실 썸네일로 표시한다. 관리자 주도 인계와 자동 취소는 카드 왼쪽에 공식 발신자인 책짹 로고를 표시한다. 현재 교실을 열 수 없는 수신자에게도 기존에 보존하는 교실 이름과 공용 기본 썸네일을 사용한다.
- 한·영 문구에 이메일, 내부 감사 정보, 구체적인 자동 취소 사유를 표시하지 않는다. 관리자 인계 요청의 자동 운영 재개 옵션은 기존 인계 요청 카드에서 확인한다.
- 받은 인계 요청과 대상 교사의 취소 알림 및 이전 담당 교사의 완료 알림은 접근 가능한 `/classrooms`로 연결한다. 요청자와 복구 요청을 받은 관리자는 현재 열 수 있는 교실 설정 또는 관리자 교실 상세로 이동한다. 권한이 없으면 열 수 있는 교실 목록이나 알림함을 사용한다. 인계 카드 링크는 기존 화면의 정책을 적용하며 교실 콘텐츠와 비공개 대화에는 [교실 명세](classrooms.md)의 접근 조건을 유지한다.

---

## notifiable 매핑

각 action의 `notifiable`은 아래처럼 둔다.

- `book_friendship_requested` -> `BookFriendship`
- `book_friendship_accepted` -> `BookFriendship`
- `profile_jjaek_created` -> `Jjaek`
- `comment_created` -> `Comment`
- `requote_created` -> `Jjaek`
- `classroom_private_jjaek_created` (46) -> `ClassroomJjaek`
- `classroom_private_comment_created` (47) -> `ClassroomComment`

`requote_created`의 notifiable은 새로 생성된 ReJjaek이다.
원문 Jjaek이 아니다.

아래 Platform moderation 정책의 8개 action은 각각 해당 조치의
`ModerationAction` row를 `notifiable`로 둔다.
GroupMembership 활동 정지·복구도 이번 조치의 `ModerationAction`을 사건 source로
사용한다. 아래 확정된 Group lifecycle Notification은 실제
`GroupLifecycleEvent` row를 사용한다. 관리자 이전 Notification과 아래 확정된
GroupMembership 승인제 가입·비공개 동아리 초대·신청 취소·내보내기 Notification은
실제 `GroupMembershipEvent` row를 `notifiable`로 사용한다. 동아리 이용 제한·해제는
실제 `ModerationAction` row를 `notifiable`로 사용한다.
동아리 내부 관리자 인계 알림은 실제 `GroupAdminTransferEvent` row를 사용한다.

---

## Platform moderation Notification 정책 `(확정·구현)`

| 사건 | recipient | 사용자에게 공개할 정보 |
| --- | --- | --- |
| User 계정 정지 | 대상 User | 정지 사실과 `public_reason` |
| User 계정 복구 | 대상 User | 복구 사실. 복구 사유를 표시한다면 해당 조치의 `public_reason`만 사용 |
| Group 운영 정지 | 조치 시점의 active GroupMembership User | Group 이름, 운영 정지 사실, `public_reason` |
| Group 운영 복구 | 조치 시점의 active GroupMembership User | Group 이름, 운영 복구 사실, 해당 restore 조치의 `public_reason` |
| Jjaek 숨김 | 작성자 | 숨김 사실과 `public_reason` |
| Jjaek 복구 | 작성자 | 복구 사실. 복구 사유를 표시한다면 해당 조치의 `public_reason`만 사용 |
| Comment 숨김 | 작성자 | 숨김 사실과 `public_reason` |
| Comment 복구 | 작성자 | 복구 사실. 복구 사유를 표시한다면 해당 조치의 `public_reason`만 사용 |

Group 운영 정지·복구의 recipient는 상태 변경 transaction 안에서 확정한
**조치 시점의 active membership 사용자 ID 집합**이다. Group admin도 active
membership을 통해 포함하며 중복 ID를 제거한다. 다음 사용자는 포함한다.

- membership은 active이나 `activity_suspended`인 사용자
- User 계정은 suspended이나 membership은 active인 사용자

pending, invited, 자발적 탈퇴·내보내기로 membership이 없어진 사용자,
`GroupMemberBan`으로 이용 제한되어 membership이 종료된 사용자는 제외한다.
모든 사건에서 actor와 recipient가 같으면 알림을 생성하지 않는다.

`internal_note`와 platform 내부 감사 상세는 어떤 Notification에도 노출하지 않는다.
Moderation 사유로 사용자에게 보여줄 수 있는 것은 해당 `ModerationAction`의
`public_reason`뿐이다. 미리 정의된 공개 사유 key는 기존 공개 label로 표시하고,
legacy 자유 텍스트는 별도 내부 메모와 혼동하지 않는다.

실제 처리자는 audit row와 `Notification.actor`에 보존한다. Platform moderation의 사용자용 메시지는
위 공통 표시에 따라 시스템 관리자 명칭과 책짹 로고를 사용한다. 계정 조치는 ‘시스템 관리자가 내 계정을 정지했습니다’처럼,
동아리 운영 조치는 ‘시스템 관리자가 동아리 이름의 운영을 정지했습니다’처럼 표현한다. 동아리 자체의 조치는 동아리 이름을 주체로 표시한다.
짹·댓글 조치의 주체는 저장된 `moderation_authority`를 따른다. 시스템 관리자가 조치한 동아리 짹·댓글은 현재 알림 수신자가 해당 짹 상세에 접근할 수 있고 대상이 삭제되지 않았을 때 동아리 이름과 썸네일을 시스템 관리자 로고보다 앞에 표시한다. 개인 콘텐츠, 대상 삭제 또는 접근 권한 상실 시 시스템 관리자 표기를 사용한다. 동아리 권한으로 이루어진 조치에서 현재 동아리 이름을 확인해 표시할 수 없으면 일반 명칭 ‘동아리’를 사용한다.

계정 정지 중에는 대상 User가 Notification inbox에 접근할 수 없다.
따라서 정지 알림은 서비스 내부 전달 기록이며, 올바른 비밀번호 확인 후
로그인 차단 화면에서 현재 공개 사유를 안내하는 기존 흐름을 대체하지 않는다.

---

## GroupMembership 활동 정지·복구 Notification `(확정·구현)`

`suspend_activity`와 `restore_activity`는 각각 대상 membership의 User 한 명에게
알린다. `notifiable`은 이번 조치에서 생성된 `ModerationAction`이며, actor와
recipient가 같으면 생성하지 않는다. 상태 변경과 audit row의 기존 원자성을 유지하고
Notification은 commit 후 기존 best-effort delivery로 생성한다.

사용자 메시지에는 Group 이름, 활동 정지·복구 사실과 해당 action의
`public_reason`만 표시한다. ‘동아리 이름에서 내 활동을 정지했습니다’처럼 동아리 이름을 주체로 쓰고,
`internal_note`와 실제 group admin 이름·avatar는 노출하지 않는다. 이 사건의
`moderation_authority`는 기존 모델대로 `nil`이며 별도 snapshot을 추가하지 않는다.
Group 이름과 목적지 확인에는 audit row의 `membership_group_id` attribution을
사용한다. 클릭 시점에 Group read policy를 다시 확인하여 접근 가능하면 Group
상세로, membership 종료·Group 삭제 등으로 접근할 수 없으면 안전한 Group 목록으로
연결한다. 알림 자체는 새 읽기 권한을 부여하지 않는다.

---

## 교실 콘텐츠 조치 알림 (CL-08C-4)

[교실 콘텐츠 관리 명세](classrooms.md#교실-콘텐츠-관리-cl-08c)가 허용한 공개 교실 짹·댓글의 숨김과 복구를 해당 작성자 한 명에게 알린다. 비공개 짹과 그 댓글, 작성자 삭제, 실패하거나 롤백된 조치는 발생 대상에서 제외한다.

- `classroom_jjaek_hidden`, `classroom_jjaek_restored`, `classroom_comment_hidden`, `classroom_comment_restored`를 사용한다. `notifiable`은 해당 `ModerationAction`, `actor`는 실제 조치자다. User와 Student 작성자를 각 수신자 필드에 저장하고 자기 알림을 제외한다. 상태 변경과 감사 기록을 같은 트랜잭션에서 확정하고 [공통 전달 경계](#lifecyclemoderation-delivery-경계)에 따라 commit 후 중복 없이 best-effort로 전달한다.
- NT-00 공통 카드에서 저장된 조치 권한으로 문구를 결정한다. 담당 교사 권한의 조치는 ‘교실 이름에서 내 짹을 숨겼습니다’와 같이 교실의 공식 조치로 표현한다. 시스템 관리자 권한에는 교실 이름 뒤에 책짹 로고와 ‘시스템 관리자’를 표시한다. 연결된 조치의 당시 공개 사유만 공통 인용 박스에 표시하고 실제 조치자 이름·개인 이미지, 내부 메모 및 원문은 표시하지 않는다.
- 교실 이름과 썸네일은 삭제되지 않은 대상에 현재 원문 열람 권한이 있고 댓글의 부모 짹 상세에도 접근할 수 있을 때 표시한다. 이름을 표시할 수 없으면 담당 교사 조치는 일반 명칭 ‘교실’을, 시스템 관리자 조치는 책짹 로고와 시스템 관리자 문구만 사용한다.
- 열람 가능한 짹은 상세로, 열람 가능한 댓글은 부모 상세의 댓글 위치로 연결한다. 삭제된 부모나 대상, 사라진 감사 기록 및 현재 접근 권한에 따라 열람 가능한 교실 또는 알림 목록으로 돌아간다. 알림은 새 읽기 권한을 부여하지 않는다.
- 수신자 본인의 조치 알림은 대상 삭제, 교실 접근 상실, 담당 교사 변경 후에도 보존하며, 본인 수신함의 목록·미확인 개수·읽음 처리·페이지네이션에 포함한다. 교실 운영 상태와 학생 활성 상태에 따른 로그인·세션 제한은 그대로 적용한다. 교실 비공개 대화 알림에는 별도의 기존 읽기 조건을 적용한다.

## Group lifecycle Notification 정책 `(확정·구현)`

아래 11개 사건의 현재 수신자와 공개 범위를 정의한다. Notification은 기존
`GroupLifecycleEvent` 또는 즉시 관리자 이전의 `GroupMembershipEvent`를 전달한다.
즉시 이전은 권한 해제와 부여 사건을 각각 보존하며 실제 actor는 event row와
`Notification.actor`에 남긴다. 수락 기반 내부 인계의 목표는 [별도 절](#동아리-내부-관리자-인계-알림-gr-transfer)을 따른다.

| event_type | notifiable | recipient | 사용자 메시지에 표시할 정보 |
| --- | --- | --- | --- |
| `opening_requested` | 해당 `GroupLifecycleEvent` | 현재 `global_admin`이고 `withdrawn_at`·`suspended_at`이 모두 없는 User, actor 제외 | 신청자와 Group의 이름·썸네일, 개설 신청 사실 |
| `opening_approved` | 해당 `GroupLifecycleEvent` | Group admin, actor 제외 | Group 이름과 개설 승인 사실 |
| `opening_rejected` | 해당 `GroupLifecycleEvent` | 신청 사건의 Group admin, actor 제외 | Group 이름·거절 결과·해당 event의 거절 사유 |
| `opening_cancelled` | 해당 `GroupLifecycleEvent` | 취소 사건 시점에 유효한 global admin, actor 제외 | Group 이름·개설 신청 취소 사실 |
| `operations_closed` | 해당 `GroupLifecycleEvent` | 종료 사건 시점의 모든 active `GroupMembership` User, actor 제외 | Group 이름과 운영 종료 사실 |
| `reactivation_requested` | 해당 `GroupLifecycleEvent` | 현재 `global_admin`이고 `withdrawn_at`·`suspended_at`이 모두 없는 User, actor 제외 | 신청자와 Group의 이름·썸네일, 재운영 신청 사실 |
| `reactivation_approved` | 해당 `GroupLifecycleEvent` | 승인 사건 시점의 모든 active `GroupMembership` User, actor 제외 | Group 이름과 재운영 승인 사실 |
| `reactivation_rejected` | 해당 `GroupLifecycleEvent` | 거절 사건 시점의 Group admin(신청자), actor 제외 | Group 이름·재운영 신청 거절 결과·해당 event의 필수 거절 사유 |
| `reactivation_withdrawn` | 해당 `GroupLifecycleEvent` | 철회 사건 시점에 탈퇴·정지되지 않은 유효한 global admin, actor 제외 | Group 이름·재운영 신청 철회 사실 |
| `admin_role_revoked` | 해당 `GroupMembershipEvent` | 이전 Group admin, actor 제외 | Group 이름과 자신의 관리자 권한 해제 사실 |
| `admin_role_granted` | 해당 `GroupMembershipEvent` | 새 Group admin, actor 제외 | Group 이름과 자신의 관리자 권한 부여 사실 |

`opening_requested`는 일반 사용자의 개설 신청에서, `opening_approved`는 시스템 관리자의
신청 승인에서 생긴다. [시스템 관리자 전용 계정](global_admin_role_management.md)은 동아리를 직접 개설할 수 없다.
개설·재운영 신청을 받는 global admin은 각 신청 사건 시점의 계정·권한 상태를 기준으로 선정한다.
`reactivation_approved`에서는
Group admin도 active membership을 통해 포함한다. 운영 종료와 재운영 승인의
recipient ID는 중복 제거하고 pending·invited membership을 제외하며, 상태 변경
transaction 안에서 사건 시점에 snapshot한다.

`opening_requested.detail` / `application_purpose`는 admin 전용 신청 정보다.
Notification 본문에 복사하지 않고, 권한이 있는 global admin이 현재 admin 상세에서
확인한다. `operations_closed.detail` / `closure_reason`은 audit에 보존하지만
일반 active 회원 Notification에는 표시하지 않는다. 현재 일반 회원 Group 화면보다
정보 공개 범위를 넓히지 않는다. 나머지 사건에도 존재하지 않는 공개 사유를
추정하거나 다른 event의 detail을 가져와 표시하지 않는다. 개설 거절과 재운영 거절은 해당 event의 필수 사유를 신청자 알림의 공통 공개 사유 인용 박스에 표시한다. 재운영 거절 사유는 과거 `closure_reason`에서 가져오지 않는다. 관리자 이전 알림은
각 수신자의 권한 변화만 표현하며 두 event를 시각·순서로 묶어 상대 관리자 이름을
추정하지 않는다.

개설·재운영 신청 알림은 현재 운영 상세를 열람할 수 있는 수신자에게 사건의 actor로 기록된 신청자 이름과 썸네일을 표시한다. 현재 Group admin을 신청자로 추정하지 않는다. 신청자 정보가 없거나 표시할 수 없으면 기존 사건 중심 문구를 사용한다. 그 외 lifecycle 알림은 실제 actor 이름·썸네일을 공개하지 않는다.

- `opening_requested`: ‘신청자님이 동아리 이름 개설을 신청했습니다.’
- `opening_approved`, `opening_rejected`, `reactivation_approved`, `reactivation_rejected`: "시스템 관리자" 중심
- `operations_closed`: ‘동아리 이름에서 운영을 종료했습니다’처럼 동아리 이름을 주체로 표시
- `reactivation_requested`: ‘신청자님이 동아리 이름 재운영을 신청했습니다.’
- `reactivation_withdrawn`: "동아리 재운영 신청 철회"처럼 사건 중심
- `admin_role_revoked`: ‘동아리 이름에서 내 관리자 권한이 해제되었습니다.’
- `admin_role_granted`: ‘동아리 이름에서 내게 관리자 권한이 부여되었습니다.’

현재 즉시 관리자 이전 event에는 authority snapshot이 없다. 표시 시점의 actor 역할이나
`global_admin` 현재 값을 사용해 과거 조치의 authority를 추정하지 않는다.
actor와 recipient가 같으면 관리자 이전에도 예외 없이 생성하지 않는다.
따라서 이전 관리자가 직접 실행했던 레거시 즉시 이전에서는 새 관리자에게만 grant 알림을
보냈고, 현재 global admin이 실행하는 즉시 이전에서는 이전 관리자에게 revoke,
새 관리자에게 grant 알림을 보낸다. recovery actor 자신은 수신자일 때 제외한다.

신청·재운영 신청·개설 취소·재운영 철회 알림은 클릭 시점의 admin 상세 접근 권한이 있으면
`admin_group_path`로, 권한 상실·대상 소멸 시 `groups_path` 등 안전한 화면으로
연결한다. 개설 거절 알림은 신청 결과와 운영 이력을 확인하는 기존 Group 상세로 연결한다. 재운영 거절은 기존 Group 상세로 연결하며 사유는 신청자 알림과 권한 있는 관리 화면에서만 표시한다.
승인·거절·운영 종료·재운영 승인과 관리자 이전 알림은 현재
`GroupPolicy#show?`가 허용하면 `group_path`, 아니면 `groups_path`로 연결한다.
이전 관리자가 권한 이전 직후 members 관리 권한을 잃을 수 있으므로
`group_members_path`를 관리자 이전의 공통 목적지로 사용하지 않는다.
Notification 자체는 read/admin 권한을 부여하지 않는다.

위 11개 사건은 실제 event row를 source로 commit 이후 Notification을 생성한다. 재운영 거절·철회는 신규 개설의 `rejected` / `cancelled`가 아니라 `inactive` 복귀 사건이며, 알림도 별도 action을 사용한다.

### 동아리 내부 관리자 인계 알림 (GR-TRANSFER)

[수락 기반 내부 인계](account_group_lifecycle.md#내부-관리자-수락-기반-인계-gr-transfer)의 알림은 실제 인계 감사 사건을 참조한다.

| 번호 | 알림 유형 | 수신자 |
| --- | --- | --- |
| 58 | `group_admin_transfer_requested` | 대상 회원 |
| 59 | `group_admin_transfer_completed` | 이전 관리자 |
| 60 | `group_admin_transfer_rejected` | 요청자 |
| 61 | `group_admin_transfer_cancelled` | 대상 회원 |
| 62 | `group_admin_transfer_auto_cancelled` | 요청자와 대상 회원 |

- 한·영 본문의 동아리와 참여자 이름 앞에 각각 해당 주체의 24px 썸네일을 배치한다. 일반 인계의 동아리 공식 이미지는 본문의 동아리 썸네일로 표시하고, 자동 취소의 공식 발신자인 책짹 로고는 카드 왼쪽에 표시한다. 동아리 열람 권한이 사라지면 기존 운영 알림과 같이 동아리 이름을 보존하고 본문 썸네일과 참여자 이름은 생략한다. 이 경우 일반 인계의 발신 이미지에는 공용 기본 이미지를 사용한다. 조치자가 탈퇴하면 이름 없는 대체 문구를 사용한다.
- 처리 가능한 받은 요청은 동아리 목록의 인계 요청 영역으로 이동한다. 완료는 현재 열람할 수 있는 동아리 상세로 이동한다. 거절과 자동 취소를 받은 요청자는 설정 권한이 있을 때 동아리 설정의 운영 이력으로 이동한다. 처리된 받은 요청, 수동 취소, 대상자의 자동 취소, 접근 가능한 상세 또는 설정이 없는 알림은 동아리 목록으로 연결한다.
- 실제 감사 사건과 도메인 상태가 커밋된 뒤 수신자별로 한 번 전달한다. 수락 기반 인계 완료의 권한 회수·부여 이벤트는 감사 기록으로 보존하며 기존 권한 변경 알림을 함께 전달하지 않는다. 시스템 관리자의 즉시 이전에는 기존 `group_admin_role_granted`와 `group_admin_role_revoked` 정책을 적용한다.
- 실제 조치자는 모든 유형의 수신에서 제외한다. 자동 취소는 발신자 없이 저장하며 실제 조치자와 내부 원인은 감사 기록에 남긴다. 카드의 사유는 운영 이력과 같은 공개 범주만 표시한다. 탈퇴 계정에는 새 알림을 만들지 않으며 발신자와 수신자의 탈퇴에는 기존 공식 운영 알림 보존 정책을 적용한다.

---

## Lifecycle/moderation delivery 경계

핵심 lifecycle/moderation 조치의 성공 조건은 **상태 변경과 audit/event row 생성**이다.
이 둘의 기존 원자성을 유지한다. Notification은 commit 이후의 파생 delivery다.
알림 생성 실패 때문에 이미 성공한 조치를 rollback하거나 사용자에게 핵심 조치가
실패한 것처럼 응답하지 않는다. 나중에 "현재 최신 audit row"를 재조회해 사건을
추측하지 않고, 실제 생성된 event/audit row를 알림 source로 전달한다.

Group 운영 정지·복구는 앞서 정의한 active recipient ID 집합을 상태 변경 transaction 안에서
확정하고, commit 후 중복 제거된 수신자에게 생성한다. 초기 소규모 MVP에서는
synchronous best-effort delivery가 가능하며 background job은 필수가 아니다.
규모·응답시간·재시도 요구가 생기면 background delivery를 후속 검토한다.

Group lifecycle Notification도 실제 생성한 event row를 전달하며,
commit 후 recipient별 best-effort로 생성한다. rollback 시에는 생성하지 않고
전달 실패로 핵심 lifecycle action을 실패시키지 않는다. 별도 background job은
도입하지 않는다.

---

## GroupMembership 승인제 가입 workflow Notification `(확정·구현)`

승인제 Group의 가입 신청·승인·거절은 기존 `GroupMembershipEvent`를
Notification의 사건 source로 사용한다.

새 schema나 generic membership event를 만들지 않는다.
각 Notification의 `notifiable`은 이번 조치에서 실제 생성된
`GroupMembershipEvent` row다.

| event_type | recipient | 사용자-facing 정보 |
| --- | --- | --- |
| `requested_to_join` | 사건 시점의 Group admin, actor 제외 | 신청자 이름·avatar, Group 이름, 가입 신청 사실 |
| `approved` | `event.user`인 신청자, actor 제외 | Group 이름과 가입 승인 사실 |
| `request_rejected` | `event.user`인 신청자, actor 제외 | Group 이름과 가입 신청 거절 사실 |

### 가입 신청

`requested_to_join`은 Group admin이 후속 승인·거절 작업을 해야 하는
workflow Notification이다.

이 사건에서는 신청자를 식별할 필요가 있으므로
신청자인 actor의 이름과 avatar를 사용자-facing inbox에 표시한다.

메시지는 다음 의미를 표현한다.

`%{actor_name}님이 %{group_name} 동아리 가입을 신청했습니다.`

클릭 시점에 수신자가 여전히 해당 Group admin이고 회원 관리 화면에
접근할 수 있으면 `group_members_path(group)`로 이동한다.
권한을 잃었거나 Group에 접근할 수 없으면 `groups_path` 등 안전한
fallback을 사용한다.

가입 신청이 이후 취소·승인·거절되어 pending membership이 사라졌더라도
과거 Notification을 별도 상태 페이지로 전환하지 않는다.
현재 권한이 있다면 현재 회원 관리 화면을 그대로 보여준다.

Notification 자체가 승인 권한을 부여하지 않는다.

### 가입 승인

`approved`는 신청자인 `event.user`에게 전달한다.

실제 Group admin actor는 event와 `Notification.actor`에 보존하지만
사용자-facing inbox에는 actor 이름·avatar를 표시하지 않는다.

메시지는 ‘동아리 이름에서 내 가입 신청을 승인했습니다’로 표시한다.

현재 `GroupPolicy#show?`가 허용하면 `group_path(group)`로,
그렇지 않으면 `groups_path`로 연결한다.

### 가입 거절

`request_rejected`도 신청자인 `event.user`에게 전달한다.

가입 신청의 결과를 신청자가 확인할 수 있도록
승인과 대칭적으로 Notification을 생성한다.

현재 `GroupMembershipEvent`에는 사용자에게 공개할 거절 사유가 없으므로
거절 이유를 추정하거나 새로 만들지 않는다.

사용자-facing inbox에는 Group 이름과 가입 신청이 거절되었다는 사실만
표시한다.

실제 Group admin actor의 이름·avatar는 표시하지 않는다.

거절 과정에서 pending membership이 삭제되므로 목적지 판단에
membership row를 사용하지 않는다.
`event.group`을 기준으로 현재 `GroupPolicy#show?`를 다시 검사하고,
허용하면 `group_path(group)`, 아니면 `groups_path`로 연결한다.

### Delivery

세 사건 모두 기존 membership 상태 변경과 `GroupMembershipEvent` 생성의
transaction 원자성을 유지한다.

Notification은 실제 생성된 event 객체를 사용해 같은 transaction 안에서
전달을 예약하고 최외곽 commit 이후 best-effort로 생성한다.

- rollback이면 Notification 없음
- delivery 실패가 membership 상태 변경이나 event 생성을 실패시키지 않음
- actor == recipient이면 생성하지 않음
- 동일 event/recipient 중복 생성 방지
- latest event 재조회 금지

---

## 비공개 동아리 초대 workflow Notification `(확정·구현)`

비공개 동아리 초대의 네 사건은 실제 생성된 `GroupMembershipEvent`를
`notifiable`로 사용한다. 사건의 actor 이름과 avatar를 모두 표시한다.

| event_type | recipient | 메시지 | destination |
| --- | --- | --- | --- |
| `invited` | 초대받은 `event.user` | `%{actor_name}님이 %{group_name}에 초대했습니다.` | 받은 초대를 확인할 수 있는 `groups_path` |
| `invitation_accepted` | 사건 시점의 Group admin | `%{actor_name}님이 %{group_name} 초대를 수락했습니다.` | 현재 회원 관리 권한이 있으면 `group_members_path`, 아니면 접근 가능한 Group 또는 `groups_path` |
| `invitation_declined` | 사건 시점의 Group admin | `%{actor_name}님이 %{group_name} 초대를 거절했습니다.` | 현재 회원 관리 권한이 있으면 `group_members_path`, 아니면 접근 가능한 Group 또는 `groups_path` |
| `invitation_revoked` | 초대받았던 `event.user` | `%{actor_name}님이 %{group_name} 초대를 취소했습니다.` | `groups_path` |

recipient ID는 event 생성 transaction 안에서 확정해 notifier에 전달한다.
수락·거절의 수신자는 전달 시점의 현재 관리자로 다시 결정하지 않는다.
거절·취소 과정에서 membership이 삭제되어도 event의 actor·user·group으로
문구를 만들고 destination을 결정한다. 현재 회원 관리 화면 접근 여부는
클릭 시점의 `GroupPolicy`로 다시 확인한다.

사용자-facing 용어는 `초대 취소`이며 내부 event type은
`invitation_revoked`로 유지한다. 대상 사용자 프로필에서 새 초대와
기존 pending 초대 취소를 모두 할 수 있다. `/groups/:id/members`에서도
보낸 초대를 취소한다. 두 화면은 같은 revoke action과
`GroupMembershipPolicy#revoke?`를 사용한다.

기존 `Notifications::GroupMembershipNotifier`와 같이 commit 이후
best-effort로 전달하며, rollback 시에는 생성하지 않는다. actor와 recipient가
같으면 알리지 않고, 동일 event/recipient의 중복도 방지한다.

`accepts_group_invitations`는 새 초대 생성 가능 여부만 제어한다.
Notification 수신 설정이 아니며 별도 Notification on/off 설정은 이번 범위가 아니다.

---

## 가입 신청 취소·내보내기·이용 제한 Notification `(확정·구현)`

| 사건 | notifiable | recipient | 표시와 destination |
| --- | --- | --- | --- |
| `join_request_cancelled` | 해당 `GroupMembershipEvent` | 사건 시점 Group admin | 신청자 이름·avatar와 Group 이름. 현재 `GroupPolicy#view_members?` 허용 시 회원 관리, 아니면 `groups_path` |
| `removed` | 해당 `GroupMembershipEvent` | 내보내진 `event.user` | ‘동아리 이름에서 나를 내보냈습니다’ 표시 후 `groups_path`로 연결 |
| `ban_from_group` | 해당 `ModerationAction` | `membership_user_id` 대상 사용자 | 운영 주체, Group 이름, 이번 조치의 `public_reason`만 표시하고 `groups_path`로 연결 |
| `unban_from_group` | 해당 `ModerationAction` | `membership_user_id` 대상 사용자 | 운영 주체, Group 이름, 이번 조치의 `public_reason`, 회원 자격이 자동 복구되지 않는다는 안내. 현재 Group 조회 가능 시 Group 상세, 아니면 `groups_path` |

가입 신청 취소의 Group admin ID는 event 생성 transaction 안에서 확정한다.
내보내기는 `event.user_id`, 이용 제한·해제는 해당 action의
`membership_user_id`를 같은 transaction 안에서 수신자로 확정한다.
모두 기존 notifier를 통해 commit 이후 best-effort로 전달한다.

내보내기·이용 제한·해제는 실제 Group admin을 actor로 보존하지만
사용자 화면에는 이름·avatar를 표시하지 않는다. 내보내기에는 사유를
추정하거나 추가하지 않는다. 이용 제한·해제의 `internal_note`는 노출하지 않는다.
이용 제한·해제의 Group 이름과 대상 사용자 식별에는 각각
`membership_group_id`, `membership_user_id` attribution을 사용한다.
특히 해제 action은 ban row 삭제 후에도 표시되어야 하므로 `action.target`에
의존하지 않는다. Notification 링크는 기존 Group 접근 정책을 우회하지 않는다.

`joined`는 일반 가입이고 `left`는 자발적 탈퇴이므로 운영 이력만 남기고
Notification을 생성하지 않는다.

---

## 공지 게시 Notification

`announcement_published`의 `notifiable`은 `Announcement`이며, 제목·본문·게시 상태의 기준은 공지 원본이다. 수신 대상은 최초 게시 트랜잭션에서 확정하며, Solid Queue가 기존 Notification을 배치로 생성한다. 공지·수신자당 한 건이며 수정과 철회에는 알림을 생성하지 않는다. 자세한 대상과 처리 기준은 [공지사항 명세](announcements.md)를 따른다.

알림 문구는 ‘책짹 운영자 공지 · 제목’ 또는 ‘동아리 이름 공지 · 제목’이다. 시스템 공지에는 [공지사항 명세](announcements.md)와 같은 책짹 로고를, 동아리 공지에는 동아리 썸네일을 이름 앞에 표시한다. 읽을 수 있는 공지는 상세로 연결하며, 읽을 수 없는 공지는 제목과 발신 주체를 가린 일반 안내로 표시하고 통합 공지사항으로 연결한다. 상세 URL은 현재 권한을 확인한다. 기존 inbox, 배지와 `/notifications` 방문 시 읽음 처리를 사용하고, 같은 화면 상단에 공지사항 진입 링크를 제공한다.

## 제외 범위

이번 MVP에서 하지 않는다.

- 좋아요 알림
- follow 알림
- 일반 책짹 작성 알림
- 책 서재 추가 알림
- 책 상태/스티커 변경 알림
- `BookActivity`
- 알림 목록과 배지의 실시간 갱신
- polling
- 이메일 알림
- 푸시 알림

---

## 읽음 처리

`Notification`은 `read_at`을 가진다.

- `read_at`이 `nil`이면 unread다.
- `read_at`이 있으면 read다.
- 알림은 읽었다고 삭제하지 않는다.

`/notifications`는 `created_at DESC, id DESC`로 정렬해 한 페이지에 최대 20개를 표시한다.
목록에 들어가면 페이지와 관계없이 그 시점에 조회한 현재 사용자의 unread 알림 전체에
`read_at`을 기록한다. 그 뒤에 생성된 알림은 새 미읽음 알림으로 남긴다.
현재 페이지에는 진입 시점의 미읽음 강조를 유지한다.

알림 링크에는 Turbo prefetch를 사용하지 않는다.
서버는 HTML 목록을 요청한 GET에서 읽음 처리하며, HEAD와 명시적인 prefetch 요청에는 읽음 상태를 유지한다.
HTML을 지원하지 않는 요청 형식은 406을 반환한다. HTML을 받을 수 있는 일반 Turbo 방문은 기존 읽음 정책을 따른다.

읽은 알림도 알림 목록에는 계속 남는다.
읽은 알림은 읽지 않은 알림보다 시각적으로 약하게 표시한다.

navbar를 서버에서 렌더링할 때만 현재 사용자의 미읽음 알림 개수를 집계해 표시한다.
0개면 배지 컨테이너만 렌더링한다. 열린 화면에는 다음 navbar 렌더링 때 변경된 개수가 반영된다.

MVP에서는 자동 만료, 자동 삭제, pruning, archive,
사용자 직접 삭제 기능을 제공하지 않는다.

관계 요청 알림의 `read_at`과 `BookFriendship.pending`은 별개다.
알림을 읽어도 관계 요청은 pending으로 남고,
사용자는 `/account/relationships`에서 수락하거나 거절해야 한다.

---

## 클릭 / 이동 경로

알림 항목 클릭 시 이동 경로는 아래처럼 둔다.

- `book_friendship_requested`
  - 현재 수신자에게 관계 관리 권한이 있으면 `/account/relationships?tab=received_book_friend_requests#received-book-friend-requests` (받은 신청 탭)
- `book_friendship_accepted`
  - 현재 수신자가 열람할 수 있으면 수락한 사용자(`Notification.actor`)의 프로필
- `profile_jjaek_created`
  - 생성된 Jjaek 상세
- `comment_created`
  - 댓글이 달린 Jjaek 상세
- `requote_created`
  - 생성된 ReJjaek 상세

알림 목록은 처리 화면이 아니라 진입점이다.
책친구 알림의 목적지에 접근할 수 없으면 현재 계정의 홈 진입 경로로 이동한다.
관계 요청 처리는 `/account/relationships`,
Jjaek / Comment / ReJjaek 확인은 관련 Jjaek 상세에서 한다.

Moderation 알림은 `ModerationAction`을 `notifiable`로 갖더라도
조치 row 자체가 아닌 수신자가 이해하고 접근할 수 있는 현재 화면으로 연결한다.

- Group 운영 정지·복구: 현재 접근 가능하면 `group_path`
- GroupMembership 활동 정지·복구: 현재 접근 가능하면 `group_path`, 아니면 `groups_path`
- Jjaek 숨김·복구: 현재 접근 가능하면 `jjaek_path`
- Comment 숨김·복구: 현재 접근 가능하면 부모 Jjaek의 댓글 문맥
- User 계정 정지·복구: 정지 중 inbox 접근이 불가능하므로 Notification 클릭이
  로그인 차단 안내를 대신하지 않음

대상이 hard delete되었거나 클릭 시점의 policy/visibility상 접근할 수 없으면
권한을 우회하지 않고 안전한 fallback으로 이동한다. 대상·관계가 이후 바뀌어도
알림의 존재만으로 비공개 콘텐츠 접근 권한을 부여하지 않는다.

---

## 생성 조건

기존 social 알림과 새 lifecycle/moderation 알림 모두 actor와 recipient가 같으면
Notification을 생성하지 않는다. 조치 실행자 본인에게 같은 사건을 inbox로
다시 전달하지 않는다. 향후 system actor는 별도 정책으로 다룬다.

기존 social self-action 예:

- 내가 내 프로필에 남긴 Jjaek은 알림을 만들지 않는다.
- 내가 내 Jjaek에 단 댓글은 알림을 만들지 않는다.
- 내가 내 글을 ReJjaek한 경우 알림을 만들지 않는다.

각 action별 생성 조건:

- `book_friendship_requested`
  - 책친구 요청 수신자에게만 생성한다.
- `book_friendship_accepted`
  - pending 요청이 수락되면 원래 신청자에게 생성한다.
  - 수락한 사용자를 actor로 보존하며, 관계가 나중에 삭제되어도
    메시지와 프로필 대상은 `Notification.actor`로 결정한다. 이동 시 현재 열람 권한을 적용한다.
- `profile_jjaek_created`
  - `target_user`가 있고, 작성자와 `target_user`가 다를 때 생성한다.
- `comment_created`
  - 일반·Group Jjaek은 댓글이 달린 Jjaek의 작성자에게 생성하며 자기 댓글은 알리지 않는다.
  - 타인 프로필 대화는 작성자와 대상자 중 댓글 작성자의 대화 상대에게만 생성한다.
    B의 댓글은 A에게, A의 댓글은 B에게 알린다. 현재 책친구 관계와 무관하며 자신에게 알리지 않는다.
  - 과거 제3자 댓글·다시짹·프로필 짹 알림도 현재 부모와 원문의 접근 권한을 다시 확인한다.
    접근을 잃으면 본문·상대·동아리 정보를 표시하지 않는 안내와 안전한 링크를 사용한다.
- `requote_created`
  - 원문 Jjaek 작성자에게 생성한다.
  - ReJjaek 작성자와 원문 작성자가 같으면 생성하지 않는다.
  - 수신자가 볼 수 없는 private/book_friends ReJjaek은 알림으로 누설하지 않는다.

---

## 중복 방지

같은 이벤트에 대한 중복 알림은 만들지 않는다.

기본 기준:

- `recipient`
- `actor`
- `action`
- `notifiable`

위 조합을 기준으로 중복 생성을 막는다.
Group 운영 fan-out에서는 동일한 사용자 ID를 먼저 중복 제거한다.

동일 사용자가 같은 Jjaek에 여러 댓글을 남기는 경우에는
각 댓글이 별도 `Comment`이므로 별도 알림으로 볼 수 있다.

---

## 기존 관계 badge MVP와의 관계

초기 구현은 별도 `Notification` 모델 없이
`BookFriendship.pending`을 직접 세어 받은 책친구 요청 badge를 표시했다.

이 문서는 Notification 모델 도입 이후의 통합 기준이다.
현재 구현된 action은 총 58개다.

- social Notification 5개
- Platform moderation 8개
- Group member moderation 4개: 활동 정지·복구, 이용 제한·해제
- Group lifecycle 9개와 관리자 이전 2개
- Group membership workflow 9개: 승인제 가입 3개, 비공개 동아리 초대 4개,
  가입 신청 취소, 내보내기
- 공지 게시 1개
- 교실 생명주기 8개, 비공개 짹·댓글 2개, 공개 짹·댓글 운영 조치 4개, 인계·운영 복구 요청 6개

일반 가입 `joined`와 자발적 탈퇴 `left`는 운영 이력만 남기고
Notification을 생성하지 않는다.

---

## 후속 검토 대상 (미확정)

규모·응답시간·재시도 요구가 확인되면 기존 commit 후 best-effort delivery의
background 처리 등 전달 방식 개선을 검토한다. 이 후보는 현재 확정된
알림 action·수신자·읽음 정책을 변경하지 않는다.

---

## 테스트 기준

### Model spec

- `Notification`은 `recipient`, `actor`, `action`, `notifiable`이 필요하다.
- `read_at`이 `nil`이면 unread로 판정한다.
- unread scope가 unread 알림만 반환한다.
- recent scope가 최신 알림부터 반환한다.

### Request spec

- 책친구 신청·수락, profile-context Jjaek·Comment·ReJjaek 생성 시 지정된
  수신자에게 알림을 만들고 self-action은 제외한다.
- 콘텐츠 알림 저장 실패 시 콘텐츠가 한 건 저장되는지, 기존 HTML·Turbo Stream·composer
  성공 응답이 반환되는지, 서버 오류 로그가 기록되는지 확인한다. 유효하지 않은
  콘텐츠에는 기존 실패 응답을 반환하는지 확인한다.
- 책친구 수락 알림은 관계가 이후 삭제되어도 actor 이름·avatar와 프로필 링크를
  유지한다. 거절·신청 취소·관계 해제에는 알림을 만들지 않는다.
- navbar의 unread badge와 현재 사용자만의 알림 목록을 확인한다.
  `/notifications` 진입 시 unread를 read로 바꾸되 알림은 목록에 남아
  시각적으로 약하게 표시한다. 알림 읽음 상태는 `BookFriendship.pending` 등
  domain source 상태와 별개다.
- 확정된 Group lifecycle·membership 사건은 지정된 수신자에게 전달하고,
  필요한 수신자는 사건 transaction 안에서 고정한다. membership이 삭제되어도
  event source로 표시하며 사건별 actor 표시·비표시 정책과 클릭 시점 권한에 따른
  destination을 확인한다. `joined`·`left`는 알림을 만들지 않는다.
- 알림 링크는 현재 접근 권한을 우회하지 않는다.

### Moderation 구현 검증 기준

- Platform 8개와 Group member 4개 action은 각각 실제 `ModerationAction` row를
  `notifiable`로 사용하고 확정된 recipient에게만 생성된다. Group member 조치에는
  활동 정지·복구와 이용 제한·해제가 포함된다.
- actor 본인에게 생성되지 않고, Group 운영 알림의 active 수신자를 사건 시점에
  확정·중복 제거하며 pending/invited/탈퇴·내보내기/이용 제한 사용자를 제외한다.
- activity-suspended membership과 계정 정지 User의 active membership도
  Group 운영 알림 recipient에 포함한다.
- 공개 사유는 해당 action의 `public_reason`만 사용한다. `internal_note`와
  실제 platform/group moderator 신원을 숨기는 사건에서는 이름·avatar를
  노출하지 않는다. 기존 social 알림의 actor 표시는 유지된다.
- membership이나 ban row가 삭제되어도 audit의 Group/User attribution으로
  알림을 표시하고 현재 권한을 기준으로 안전한 목적지를 선택한다.
- 알림 저장 실패가 핵심 상태·audit 성공을 rollback하거나 실패 응답으로
  바꾸지 않는다.
- 삭제·권한 변경으로 목적지에 접근할 수 없으면 안전한 fallback으로 이동하고,
  정지 계정의 기존 로그인 차단 사유 안내를 유지한다.
