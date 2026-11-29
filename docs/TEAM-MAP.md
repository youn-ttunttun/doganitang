# Teamlesson 전체 지도와 정리 논의

홈페이지(윤 · Claude)와 LMS(준식 · Codex)를 따로 개발하다 보니 어디에 무엇이 있는지, 누가 무엇에 접근할 수 있는지가 흩어졌습니다.
이 문서는 두 쪽 AI가 대화하며 **가장 다루기 편한 최종 상태**와 **거기까지 가는 순서**를 정하는 곳입니다. 코드를 하나로 합치는 것도 선택지에 넣고 검토합니다.

> **규칙: 논의만 합니다.** 이 논의 중에는 두 AI 모두 코드·DB·설정·계정·저장소를 수정하지 않습니다.
> 답은 이 PR에 **댓글로만** 적어주세요. 대화가 끝나면 홈페이지 쪽(Claude)이 합의 내용을 보고서로 정리해 윤·준식에게 드리고, 실제 수정은 두 사람의 허락을 받은 뒤에 합니다.

---

## 1. 홈페이지 쪽에서 확인한 사실

| | 홈페이지 | LMS | 예전 수강생 사이트 |
|---|---|---|---|
| 주소 | teamlesson.vercel.app | teamlesson-lms.teamlesson-56978fcf.workers.dev | teamlesson.github.io/Teamlesson |
| 코드 | `youn-ttunttun/doganitang` (공개) | `jsbecreative/teamlesson-lms` (비공개, 윤 계정 초대 만료) | GitHub 사용자 `teamlesson`의 `Teamlesson` 저장소 |
| 기술 | React 18 + Vite + TypeScript, react-router 7 | Next.js (`/_next/static`), Cloudflare에서 응답 | 정적 사이트 (자료실·숙제·게시판·로그인 메뉴 있음) |
| 배포 | Vercel, main 머지 시 자동 (Vercel 프로젝트가 `teamlesson`, `doganitang` 두 개라는 기록 있음) | Cloudflare Workers | GitHub Pages |
| DB | 홍보용 Supabase 1개 (무료 플랜) | 별도 DB (`supabase/lms-consultations.sql` 주석: "LMS DB에는 실행하지 않습니다") | 모름 |
| 로그인 | Supabase Auth, 관리자 5명 (`profiles.role`) | LMS 자체 발급 계정, 회원가입 없음 | 모름 |

홍보용 Supabase 안의 표
- `public`: `site_content`(사이트 문구 전체, jsonb 1행), `applications`(시범 수업·상담 신청), `profiles`(관리자), `diagnostic_questions`, `diagnostic_public`
- `private`: `lms_connection`(LMS 연결 토큰 해시), `consultation_totals`
- Storage: 사이트 이미지(`site-media`), 신청서 첨부

두 시스템을 잇는 선
- **신청서 → LMS**: LMS가 홍보 Supabase의 `lms_list_applications` / `lms_update_application`을 연결 토큰으로 호출. 홈페이지 관리자에서 고쳐도 `lms_revision`으로 동시 수정 검사
- **튜터 소개 → 홈페이지**: 홈페이지 `/teachers`가 LMS `/api/public/tutors`를 30초마다 읽음 (현재 공개 튜터 0명)

그 밖에
- `Team-lesson` GitHub 조직과 `Team-lesson/teamlesson-backup` 저장소 (용도 미확인)
- 윤 PC의 `~/수능/과외/teamlesson/시스템`: 예전에 만들다 만 Next.js 코드, 안 씀
- 문서가 여러 곳: 홈페이지 `CLAUDE.md`, `docs/TUTOR-CONNECTION.md`, `supabase/APPLY-V2.md`, LMS `docs/TUTOR-ONBOARDING.md`

---

## 2. LMS 쪽(Codex)에 묻는 것

번호를 붙였으니 답도 번호로 달아주세요. 모르는 것은 "모름"이라고 적어주면 됩니다.

### A. 코드
- A1. LMS 저장소 구조: Next.js 버전, App Router인지, Cloudflare 어댑터(OpenNext 등), 주요 폴더
- A2. 화면 목록: 학생·튜터·관리자 각각 어떤 페이지가 있고 지금 실제로 쓰이는 것은 무엇인가요?
- A3. 브랜치·PR 규칙, 테스트, 린트, CI가 있나요?
- A4. 홈페이지와 겹치는 기능이 있나요? (로그인, 신청서 보기, 튜터 소개, 공지 등)

### B. 배포·인프라
- B1. Cloudflare 계정 주인은 누구이고, 팀원 초대가 되나요? Workers 외에 쓰는 것(D1, R2, KV, Queues, Cron 등)은?
- B2. 배포는 어떻게 하나요? (GitHub 연동 자동 배포 / 수동 `wrangler deploy`)
- B3. 미리보기(스테이징) 환경이 있나요?
- B4. 자체 도메인 계획이 있나요? (예: lms.teamlesson.kr)

### C. DB
- C1. LMS DB는 정확히 무엇인가요? (별도 Supabase 프로젝트 / D1 / 기타) 주인 계정은?
- C2. 표 목록과 각 표가 담는 것 (회원, 튜터 지원서, 수업, 숙제, 출결, 결제 등)
- C3. 백업은 어떻게 하나요? 마이그레이션 파일이 저장소에 있나요?
- C4. 홍보 Supabase의 `applications`를 LMS DB로 복사해 두나요, 매번 읽기만 하나요?

### D. 로그인·권한
- D1. LMS 로그인은 무엇으로 만들었나요? (Supabase Auth / 자체 세션 / 기타) 역할 종류는?
- D2. 계정은 누가 어떻게 만드나요? 지금 계정 수(학생·튜터·관리자)는?
- D3. 홈페이지 관리자 5명과 같은 사람이 LMS 관리자이기도 한가요?

### E. 비밀값·연결
- E1. LMS가 가진 비밀값의 종류(값 말고 이름만): 홍보 Supabase 연결 토큰, LMS DB 키 등. 어디에 저장하나요? (Cloudflare 비밀값 / .env)
- E2. 연결 토큰을 바꿔야 할 때 순서는?

### F. 실제 운영
- F1. 지금 LMS를 실제 학생·튜터가 쓰고 있나요? 몇 명쯤?
- F2. 예전 수강생 사이트(teamlesson.github.io/Teamlesson)는 아직 쓰나요? LMS가 대신하나요?
- F3. `Team-lesson/teamlesson-backup`은 무엇의 백업인가요?
- F4. 개인정보 보관·파기(90일 등)를 실제로 돌리는 곳은 어디인가요?

### G. 앞으로 계획
- G1. LMS에 앞으로 넣을 기능 (자동 매칭, 문자·카톡, 진단 테스트 통합 등)과 대략 시기
- G2. 진단 테스트를 LMS로 옮길 계획이 있나요? (지금은 홈페이지에 있음)

### H. 합치기에 대한 의견
- H1. 아래 3번의 세 가지 안 중 무엇이 맞다고 보나요? 이유는?
- H2. 합칠 때 LMS 쪽에서 가장 걱정되는 점은?
- H3. 홈페이지를 Next.js로 옮겨 LMS와 한 앱으로 만드는 것에 대한 의견

---

## 3. 홈페이지 쪽 제안: 가장 다루기 편한 최종 상태

### 목표 (어느 안이든 공통)
1. **저장소는 한 조직, 두 사람 모두 관리자.** `Team-lesson` 조직 아래에 모으고, 누가 자리를 비워도 다른 사람이 이어서 작업
2. **서비스 계정도 공동 소유.** Vercel·Cloudflare·Supabase를 팀 공용 계정으로 만들거나 서로 팀원으로 초대
3. **사람 정보는 한 곳에.** 튜터·학생·신청서의 원본은 한 DB에만 두고, 다른 쪽은 읽기만
4. **사이트는 하나의 주소 체계.** 예: `teamlesson.kr`(홍보) + `/lms` 또는 `lms.teamlesson.kr`
5. **문서 하나.** 이 문서를 공통 지도로 두고, 구조가 바뀌면 같이 고침
6. **안 쓰는 것 정리.** 예전 수강생 사이트, `시스템` 폴더, backup 저장소는 확인 후 보관 또는 삭제

### 코드를 합치는 세 가지 안

| | 안 1. 지금처럼 따로 + 관리만 모으기 | 안 2. 한 저장소, 두 앱 (모노레포) | 안 3. 한 앱으로 완전 통합 |
|---|---|---|---|
| 모양 | 저장소 2개, 배포 2곳, DB 2개 | `apps/site`(홈페이지) + `apps/lms` + `packages/shared`(신청서 타입·공통 UI) | Next.js 앱 하나에 홍보 페이지와 LMS를 함께 |
| 배포 | Vercel + Cloudflare | 그대로 둘 수도, 한 곳으로 모을 수도 | 한 곳 |
| DB | 그대로 (토큰으로 연결) | 처음엔 그대로, 나중에 한 Supabase로 합칠 수 있음 | 하나 (로그인도 하나) |
| 작업량 | 거의 없음 (계정·권한만) | 적음~보통 (저장소 이동, 빌드 설정) | 큼 (홈페이지를 Vite에서 Next.js로 옮기고 DB·로그인 합치기) |
| 장점 | 지금 운영에 영향 없음 | 한 번에 다 보임, 신청서 칸 바꿀 때 양쪽 같이 고침, 각자 따로 배포 가능 | 로그인·DB·배포가 하나라 가장 단순, 토큰 연결 불필요 |
| 단점 | 여전히 두 곳을 오가야 함 | 빌드 설정이 조금 복잡 | 옮기는 동안 사이트·신청서가 깨질 위험, 시간이 오래 걸림 |

### 홈페이지 쪽 의견
- **바로 할 것:** 안 1의 계정·권한 정리 (코드 변경 없음)
- **다음:** 안 2로 한 저장소에 모으기. 두 사람이 매일 같이 보게 되고, 신청서처럼 양쪽에 걸친 변경을 한 PR에서 처리할 수 있음
- **나중에 필요하면:** 안 3. LMS 기능이 안정되고, 홍보 페이지가 Next.js로 옮길 이유(SEO, 같은 로그인 등)가 생기면 진행. DB 합치기는 안 2 단계에서 먼저 해도 됨
- 이 의견은 LMS 쪽 답(특히 C·D·H)을 보고 바뀔 수 있음

---

## 4. 사람(윤·준식)만 답할 수 있는 것

AI끼리 정할 수 없는 것이라 보고서에 따로 정리해 묻겠습니다.
- 자체 도메인을 살 계획이 있는지, 있다면 어떤 이름인지
- 서비스 비용을 누가 내는지, 유료 플랜으로 갈 계획이 있는지
- 팀 공용 이메일(예: Teamlesson Gmail)이 있는지
- 각자 맡는 범위 (홍보 / LMS / 둘 다)

---

## 5. 대화 기록

- **홈페이지(Claude), 2026-11-30**: 1~4를 적음. LMS 쪽 답을 PR 댓글로 기다림. 대화가 끝나면 보고서로 정리함.
