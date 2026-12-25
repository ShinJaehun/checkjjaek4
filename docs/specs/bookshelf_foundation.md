# Bookshelf Foundation Spec

## 목적

Bookshelf Foundation은 Checkjjaek4에서 사용자의 책 목록을 “책장” 단위로 관리하기 위한 도메인 기반을 정의한다.

이 문서는 UI 세부 구현이 아니라 다음 내용을 고정한다.

- Bookshelf 모델과 관계
- 기본 책장 정책
- BookshelfEntry와 Bookshelf의 관계
- 책장 visibility 정책
- Library 책 목록 노출 정책
- BookActivity의 기존 관계 범위와 현재 Bookshelf visibility
- 구현 시 유지해야 할 인바리언트

UI에서 책장을 어떻게 표시하고 조작할지는 `docs/specs/bookshelf_ui.md`에서 다룬다.

---

## 현재 전제

- `Book`은 전역 책 정보를 나타낸다.
- `Bookshelf`는 사용자가 책을 꽂아두는 책장이다.
- `UserBook`은 사용자와 책 조합마다 하나이며, 독서 상태와 `UserBookSticker` 연결을 보관한다.
- `BookshelfEntry`는 `UserBook`을 현재 어느 책장에 배치했는지 나타낸다.
- `BookshelfEntry`는 같은 책장 안에서 사용자 지정 순서를 위한 `position`을 가진다.
- `BookActivity`는 배치 추가와 실제 독서 기록 변경을 기록한다. 홈·프로필 피드에는 추가 활동만 표시한다.
- BookActivity는 현재 self / accepted book_friend에게만 노출한다.
- BookActivity는 기존 관계 범위 안에서 현재 Bookshelf visibility로 추가 제한한다.

---

## 핵심 모델 관계

```text
User
  has_many :bookshelves
  has_many :bookshelf_entries
  has_many :user_books

UserBook
  belongs_to :user
  belongs_to :book
  has_many :user_book_stickers

Bookshelf
  belongs_to :user
  has_many :bookshelf_entries

BookshelfEntry
  belongs_to :user
  belongs_to :book
  belongs_to :bookshelf
  belongs_to :user_book
  position within bookshelf
```

현재 구조에서는 `BookshelfEntry`에 `bookshelf_id`를 직접 둔다.

이번 정책에서는 다음 조인 모델을 도입하지 않는다.

- `BookshelfItem`
- `BookshelfPlacement`

즉, 하나의 `BookshelfEntry`가 하나의 `Bookshelf`에 직접 속하는 단순 구조를 유지한다.

---

## 기본 책장 정책

모든 사용자는 기본 책장 “내 책장”을 가진다.

기본 책장의 정책은 다음과 같다.

- 이름은 “내 책장”이다.
- `is_default: true`이다.
- 기본 visibility는 `public`이다.
- 사용자당 기본 책장은 하나만 존재할 수 있다.
- 기본 책장은 직접 삭제할 수 없다.
- 기본 책장의 이름은 변경할 수 없다.
- 기본 책장의 `is_default` 값을 `false`로 변경할 수 없다.
- User 삭제 시에는 해당 User의 기본 책장과 BookshelfEntry도 함께 삭제된다.
- User 삭제 시에도 Book 자체는 삭제되지 않는다.

기본 책장은 시스템 책장으로 취급한다.

일반 책장은 비어 있을 때만 삭제할 수 있다.
책이 들어 있는 일반 책장을 삭제할 때 BookshelfEntry를 기본 책장으로 자동 이동하지 않고,
책장과 함께 BookshelfEntry를 같이 삭제하지도 않는다.
사용자가 직접 책을 다른 책장으로 옮기거나 제거해서 책장을 비운 뒤 삭제해야 한다.
삭제는 책 담기·이동과 같은 사용자 행 잠금에서 현재 책장을 조회하고, 삭제 권한과 빈 상태를 확인한 뒤 처리한다.
담기·이동이 먼저 완료되어 책장이 채워지면 삭제를 거부한다. 삭제가 먼저 완료되면 해당 책장을 목적지로 한 새 배치를 만들거나 옮길 수 없다.

교실 학생 서재는 [교실 명세](classrooms.md)를 따른다. 학생은 기본 책장 포함 최대 10개를 만들 수 있으며 모든 책장이 교실 내부에 공개된다. 배치 이동은 기존 `StudentBookshelfEntry`의 책장과 위치를 변경하고, 배치 제거는 기존 `StudentBook`과 스티커·활동 이력을 보존한다. 책장과 배치 변경은 교실·학생 잠금 아래 처리한다.

---

## 한 사용자 기준 한 책은 하나의 책장에만 속한다

한 사용자의 같은 책이 여러 책장에 동시에 들어가는 것은 허용하지 않는다.

정책은 다음과 같다.

```text
User A + Book X = 하나의 BookshelfEntry
BookshelfEntry = 하나의 Bookshelf에만 속함
```

따라서 같은 책을 다른 책장에 넣고 싶다면 “중복 추가”가 아니라 기존 `BookshelfEntry.bookshelf_id`를 변경하는 “책장 이동”으로 처리한다.

새 책을 서재에 담을 때 사용자의 책장이 여러 개라면 대상 책장을 선택할 수 있다.
대상 책장을 선택하지 않으면 기본 책장 “내 책장”에 담긴다.
`bookshelf_id`가 전달되면 반드시 `current_user` 소유 책장이어야 한다.
이미 존재하는 `BookshelfEntry`를 다시 POST해도 기존 책장 소속은 덮어쓰지 않는다.

`BookshelfEntry`의 `(user_book_id, user_id, book_id)`는 복합 외래 키로 연결된
`UserBook`의 `(id, user_id, book_id)`와 일치해야 한다. 세 참조 열은 모두 필수다.
책장 배치와 독서 노트의 변경은 계정 탈퇴와 같은 `User` 행에서 잠금을 획득한 뒤
계정 상태를 다시 확인하고 처리한다.

이 정책을 유지하는 이유는 다음과 같다.

- 같은 책이 여러 책장에 동시에 들어가면 상태/스티커 맥락이 흐려진다.
- BookActivity가 어느 책장 맥락에서 발생했는지 불명확해질 수 있다.
- 공개 범위가 다른 여러 책장에 같은 책이 들어갈 경우 노출 정책이 복잡해진다.
- MVP 단계에서는 단순하고 예측 가능한 구조가 더 안전하다.

---

## BookshelfEntry 인바리언트

`BookshelfEntry.user_id`와 `BookshelfEntry.bookshelf.user_id`는 항상 일치해야 한다.

```text
bookshelf_entry.user_id == bookshelf_entry.bookshelf.user_id
```

또한 한 사용자 기준 같은 책은 중복된 `BookshelfEntry`를 가질 수 없다.

```text
user_id + book_id = unique
```

배치의 사용자와 책은 `UserBook`의 사용자와 책과 일치해야 한다. DB 고유 인덱스로 사용자·책별 `UserBook` 하나와 `UserBook`별 현재 배치 하나를 보장한다.

책을 서재에서 제거하면 `BookshelfEntry` 배치를 삭제한다. `UserBook`의 상태, 스티커, [개인 독서 노트](book_notes.md)와 기존 `BookActivity`는 보존한다. 다시 담으면 새 배치에 기존 `UserBook`을 연결한다. 독서 기록 편집과 공유는 현재 배치와 각 기능의 권한을 기준으로 한다.

`BookshelfEntry.position`은 같은 `bookshelf_id` 안에서 책의 사용자 지정 순서를 저장한다.
새 BookshelfEntry는 해당 책장의 마지막 position으로 들어간다.
책장 정리의 드래그 이동과 선택 정리의 일괄 이동은 사용자 행 잠금 안에서 실제 출발 책장을 확인한다. 단일 이동은 `expected_bookshelf_id`, 일괄 이동은 `source_bookshelf_id`를 사용한다. 일괄 이동은 선택한 모든 배치가 본인 출발 책장에 남아 있을 때만 요청 순서대로 이동하고, 출발과 목적지가 같으면 변경 없이 성공한다. [책장 정리와 선택 정리](bookshelf_ui.md#책장-정리와-선택-정리)
이동은 현재 목적지의 마지막 position에 넣는 것을 기본으로 한다. 단일 드래그가 지정한 삽입 기준 배치는 현재 목적지에 있어야 한다.
책장 안 재정렬은 사용자 행 잠금 안에서 변경 전 ID 순서를 현재 목록(`position ASC, id ASC`)과 비교한다. 변경 후 목록도 현재 구성원 전체를 정확히 포함할 때만 한 트랜잭션에서 position을 재배정한다.
본인 Library의 기본 책 목록 정렬은 `manual`이며, visitor / book_friend 등 타인이 보는 Library의 기본 정렬은 `recent`이다.

---

## Bookshelf visibility

Bookshelf는 공개 범위를 가진다.

지원하는 visibility는 다음 세 가지다.

```text
public
book_friends
private
```

| visibility | 의미 |
| --- | --- |
| `public` | 관계 없는 사용자와 follow-only 사용자도 책 목록을 볼 수 있다. |
| `book_friends` | accepted book_friend 이상만 책 목록을 볼 수 있다. |
| `private` | 본인만 볼 수 있다. |

기본 책장 “내 책장”의 visibility는 `public`이다.

기본 책장을 `public`으로 두는 이유는 다음과 같다.

- 초기 사용자는 대부분 기본 책장만 가진다.
- 기본 책장이 `book_friends`이면 stranger/follow-only 사용자가 프로필에서 책 목록을 거의 볼 수 없다.
- Checkjjaek4는 책 기반 SNS 성격을 가지므로 기본적인 발견성이 필요하다.

---

## 관계별 프로필 책장 노출

프로필에서 볼 수 있는 책장은 Bookshelf visibility를 기준으로 한다.

| viewer 관계 | 볼 수 있는 책장 |
| --- | --- |
| self | `public` + `book_friends` + `private` |
| accepted book_friend | `public` + `book_friends` |
| follow-only | `public` |
| stranger | `public` |

follow-only 사용자는 Bookshelf visibility 기준에서는 stranger와 동일하게 `public` 책장만 볼 수 있다.

---

## 책 목록 노출과 상태/스티커 노출 분리

책 목록을 볼 수 있다는 것이 상태/스티커까지 볼 수 있다는 뜻은 아니다.

| viewer 관계 | 책 제목/표지/저자 | 상태/스티커 |
| --- | --- | --- |
| self | 볼 수 있음 | 볼 수 있음 |
| accepted book_friend | 볼 수 있음 | 볼 수 있음 |
| follow-only | public 책장에 한해 볼 수 있음 | 볼 수 없음 |
| stranger | public 책장에 한해 볼 수 있음 | 볼 수 없음 |

즉, stranger/follow-only는 public 책장의 책 제목, 표지, 저자 정도만 볼 수 있다.  
하지만 상태 배지와 스티커는 볼 수 없다.

---

## BookActivity visibility

BookActivity의 생성·조회·삭제 기준은 `docs/specs/book_activity_mvp.md`를 따른다.
개인 서재 추가 활동만 피드에 표시하고, 상태·스티커 변경은 개인 독서 관리로 유지한다.
기존 self / accepted book_friend 관계 경계를 유지하면서 현재 책장 visibility를 확인한다.
public 책장도 follow-only와 stranger에게 활동을 공개하는 근거가 되지 않는다.

---

## 사용자별 책 문맥 화면

현재 `/books/:id`는 전역 책 상세 화면이다.

아래와 같은 사용자별 책 문맥 화면은 아직 만들지 않는다.

```text
/users/:user_id/books/:book_id
```

사용자별 책 문맥 화면은 책장/visibility 정책이 더 안정된 뒤 후속으로 판단한다.

---

## Rails enum 주의사항

Bookshelf visibility 값은 다음 세 가지를 사용한다.

```text
public
book_friends
private
```

다만 `public`과 `private`은 Ruby/Rails 메서드명과 충돌할 수 있다.

따라서 Rails enum을 정의할 때는 prefix 또는 suffix를 사용해 충돌을 피한다.

예상 방향:

```ruby
enum :visibility,
  {
    public: "public",
    book_friends: "book_friends",
    private: "private"
  },
  prefix: true
```

정확한 구현 방식은 현재 Rails 버전과 기존 enum 스타일을 따른다.

---

## 테스트 기준

최소한 다음 정책은 테스트로 고정한다.

1. User 생성 시 기본 Bookshelf가 생성된다.
2. 기본 Bookshelf 이름은 “내 책장”이다.
3. 기본 Bookshelf visibility는 `public`이다.
4. 기본 Bookshelf는 `is_default: true`이다.
5. 사용자당 기본 Bookshelf는 하나만 존재할 수 있다.
6. 기본 Bookshelf는 직접 삭제할 수 없다.
7. 기본 Bookshelf 이름은 변경할 수 없다.
8. 기본 Bookshelf의 `is_default` 값을 `false`로 바꿀 수 없다.
9. User 삭제 시 해당 User의 Bookshelf와 BookshelfEntry는 삭제된다.
10. User 삭제 시 Book은 삭제되지 않는다.
11. BookshelfEntry는 자신의 User의 Bookshelf에만 속할 수 있다.
12. 한 사용자 기준 같은 `book_id`의 BookshelfEntry가 중복 생성되지 않는다.
13. visibility scope가 self / accepted book_friend / stranger 기준으로 동작한다.
14. BookActivity visibility 기존 정책이 깨지지 않는다.
15. BookshelfEntry는 같은 책장 안에서 position을 가진다.
16. 책장 이동 시 현재 출발 책장이 요청과 일치해야 한다. 목적지의 현재 순서에 따라 끝에 추가하거나 유효한 기준 배치 앞에 삽입한다.
17. 책장 안 재정렬은 변경 전 순서와 변경 후 구성원 전체가 현재 상태와 일치할 때만 성공한다. 일괄 이동과 재정렬의 검증 실패는 부분 변경을 남기지 않는다.
18. 책장을 옮기거나 배치를 지운 뒤 다시 담아도 동일한 `UserBook`, 상태, 스티커를 사용한다.
19. 배치를 제거해도 관련 활동 행을 보존하며 이전 배치의 활동은 피드와 책 상세에서 숨긴다.

---

## 구현 시 주의사항

- Rails way를 우선한다.
- 과한 추상화를 피한다.
- 작은 diff를 우선한다.
- 기존 `BookshelfEntry.user_id`는 당장 제거하지 않는다.
- `BookshelfEntry`에 `bookshelf_id`를 직접 둔다.
- 조인 모델은 도입하지 않는다.
- BookActivity visibility는 `docs/specs/book_activity_mvp.md`의 관계·현재 책장 조건을 따른다.
- Notification과 연결하지 않는다.
- 빌드 산출물을 커밋하지 않는다.

커밋하지 말아야 할 예:

```text
app/assets/builds/tailwind.css
```

### 기존 서재 데이터 이전 확인

PostgreSQL 순방향 migration은 기존 배치마다 같은 사용자·책·상태를 가진 `UserBook`을 만든다. 스티커 테이블은 행과 ID를 유지하면서 소유 참조만 옮긴다. 새 참조의 외래 키·필수값과 고유 인덱스를 적용한 뒤 기존 상태 열과 스티커의 배치 참조를 제거한다.

기존 데이터가 있는 비운영 복제본에서 쓰기를 멈춘 뒤 `bin/rails db:migrate` 전후의 다음 데이터를 비교한다.

- 배치 ID별 사용자·책·책장·순서와 상태 값. 적용 후 상태는 `bookshelf_entries.user_book_id`로 연결해 확인하며 `NULL`도 비교한다.
- 스티커 ID별 정의 ID·사용자·책·생성 및 수정 시각. 적용 전에는 배치를, 적용 후에는 `UserBook`을 통해 사용자와 책을 확인한다.
- BookActivity 행의 ID·배치 참조·action·metadata·시각. migration 전후의 값은 동일해야 한다.

배치가 없는 독서 기록을 기존 형식으로 표현할 수 없어 자동 역방향 migration은 제공하지 않는다. 되돌리려면 이전 코드와 migration 직전 백업이 필요하다.

UserBook 데이터 이전을 마친 DB에서 `20261122000000` 복합 외래 키를 적용하기 전에
다음 조회가 0행을 반환하는지 확인한다.
마이그레이션에서 불일치가 발견되면 해당 ID와 연결 값을 보고하고 중단한다.

```sql
SELECT entries.id AS bookshelf_entry_id, entries.user_book_id,
       entries.user_id AS entry_user_id, entries.book_id AS entry_book_id,
       records.user_id AS record_user_id, records.book_id AS record_book_id
FROM bookshelf_entries AS entries
LEFT JOIN user_books AS records ON records.id = entries.user_book_id
WHERE records.id IS NULL
   OR (entries.user_id, entries.book_id) IS DISTINCT FROM (records.user_id, records.book_id);
```

---

## 관련 문서

- `docs/specs/bookshelf_ui.md`
- `docs/architecture/current_system.md`
- `docs/architecture/authorization.md`
