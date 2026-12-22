# 책짹 개발 문서

저장소의 작업 규칙은 [AGENTS.md](../AGENTS.md), 프로젝트 개요와 실행 방법은 [README.md](../README.md)를 참고한다.

## 현재 구현과 권한 구조

- [현재 시스템](architecture/current_system.md)
- [권한 구조](architecture/authorization.md)
- [Jjaek visibility](architecture/jjaek_visibility.md)

## 제품과 기능 명세

`specs/`는 기능별 canonical 정책과 검증 기준을 관리한다. 구현 여부는 각 명세와 현재 시스템 문서에서 확인한다.

- [제품·도메인 기준](specs/bookjjaek_reboot_spec.md)
- [동아리](specs/groups_mvp.md)
- [계정 탈퇴와 Group lifecycle](specs/account_group_lifecycle.md)
- [Moderation](specs/moderation_mvp.md)
- [교실](specs/classrooms.md) — CL-00 기본 정책 확정, 기능 미구현. 교사 자격·교실 운영·Student 계정·콘텐츠·독서 기록·독서 활동·자료 공유의 기본 정책과 후속 개발 계획을 관리한다.

## 검증과 운영

- [RSpec 전략](testing/rspec_strategy.md)
- [운영 문서](ops/)

`archive/`와 `legacy/`는 과거 참고 자료를 보관한다.
