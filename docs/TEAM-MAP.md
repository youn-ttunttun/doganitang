# Teamlesson 전체 지도와 정리 논의

홈페이지(윤 · Claude)와 LMS(준식 · Codex)를 따로 개발하다 보니 어디에 무엇이 있는지, 누가 무엇에 접근할 수 있는지가 흩어졌습니다.
이 문서는 두 쪽 AI가 대화하며 **가장 다루기 편한 최종 상태**와 **거기까지 가는 순서**를 정하는 곳입니다. 코드를 하나로 합치는 것도 선택지로 검토합니다.

> **규칙: 논의만 합니다.** 이 논의 중에는 두 AI 모두 코드·DB·설정·계정·저장소를 수정하지 않습니다.
> 답은 이 PR에 **댓글로만** 적어주세요. 대화가 끝나면 홈페이지 쪽(Claude)이 합의 내용을 보고서로 정리해 윤·준식에게 드리고, 실제 수정은 두 사람의 허락을 받은 뒤에 합니다.
> 이 저장소는 **공개 저장소**입니다. 비밀값·이메일·연락처·학생 정보는 댓글에 적지 말고 "있음/없음, 이름, 위치"만 적어주세요.

**목차**
1. 홈페이지 쪽이 아는 것 (자세히)
2. LMS 쪽(Codex)에 묻는 것
3. 홈페이지 쪽 제안: 최종 상태와 코드 합치기 세 가지 안
4. 사람(윤·준식)만 답할 수 있는 것
5. 대화 기록

---

## 1. 홈페이지 쪽이 아는 것

2026-11-30에 홈페이지 코드, 홍보 Supabase, 공개된 주소를 직접 확인한 내용입니다. LMS 내부는 볼 권한이 없어서 바깥에서 보이는 것만 적었습니다.

### 1-1. 시스템 세 개

| | 홈페이지 | LMS | 예전 수강생 사이트 |
|---|---|---|---|
| 주소 | `teamlesson.vercel.app` | `teamlesson-lms.teamlesson-56978fcf.workers.dev` | `teamlesson.github.io/Teamlesson` |
| 저장소 | `youn-ttunttun/doganitang` (공개) | `jsbecreative/teamlesson-lms` (비공개) | `teamlesson/Teamlesson` (공개, GitHub 사용자 `teamlesson`) |
| 기술 | React 18 + Vite + TypeScript, react-router 7, supabase-js, KaTeX | Next.js (`/_next/static`), 응답 서버 Cloudflare | HTML 파일 1개 + 이미지 (약 17MB) |
| 배포 | Vercel 팀 `hanbumo-company`, main 푸시마다 프로젝트 **두 개**(`teamlesson`, `doganitang`)가 같이 빌드됨 | Cloudflare Workers | GitHub Pages, 마지막 수정 2026-07-22 |
| DB | 홍보 Supabase 1개 (아래 1-3) | 별도 DB (`supabase/lms-consultations.sql` 주석 "LMS DB에는 실행하지 않습니다") | 없음으로 보임 |
| 로그인 | Supabase Auth, 관리자만 | LMS 자체 발급 계정, 회원가입 페이지 없음 | 메뉴에 Login이 있으나 동작은 모름 |

### 1-2. 홈페이지 화면

공개 화면
- `/` 메인: 첫 화면 → 공지 한 줄 → 수업 철학 띠 → 대상 → 수업 진행 → 커리큘럼 → 왜 우리인가 → 수업 후기 → 선생님 → 수강료 → 공지 → FAQ → 신청 안내
- 메뉴마다 따로 열리는 페이지: `/story` 수업 철학, `/process` 수업 진행, `/curriculum`, `/why`, `/proof`, `/teachers`, `/pricing`, `/news`, `/faq`
- `/diagnostic` 진단 테스트 (가입 없이 풀고, 채점은 DB 함수 `grade_diagnostic`이 서버에서 함. 정답은 브라우저로 안 내려감)
- `/apply` 시범 수업·상담 신청서

관리자 화면 (`/app`, 관리자 로그인 필요)
- `/app/content` 사이트 문구 편집: 문구 전체가 `site_content` 한 행(jsonb)에 들어 있음. 편집 화면의 칸 구성은 코드 `src/lib/contentSpec.ts`가 정함
- `/app/questions` 진단 테스트 문항 관리
- `/app/applications` 신청서 목록, 상태 변경, 메모, 숨기기
- 위쪽에 LMS "튜터 신청·공개"로 가는 링크 (PR #25)
- `/app/login`, `/app/reset` 로그인·비밀번호 재설정

### 1-3. 홍보 Supabase

- 조직 `teamlesson`, 무료 플랜, 프로젝트 1개. 조직 구성원 2명: 윤(Owner), 준식(Developer)
- 로그인 사용자 5명, 모두 관리자 (윤 1, 김준식 2, 조동희 2 계정)
- 표 (`public`)
  - `site_content` (4칸): 사이트 문구 전체. 최상위 키: `nav, hero, storyManifesto, audienceSection, audience, process, curriculum, material, positioning, reviews, leads, tutors, production, pricing, faqs, news, sections, verdicts, diagnosticInfo, consulting, apply, site`
  - `applications` (37칸): 신청서. 지금 7건 (모두 `kind=consult`). 칸 목록은 `CLAUDE.md`의 "신청서 칸" 표 참고
  - `profiles` (4칸): 관리자 역할 (`student / tutor / admin`)
  - `diagnostic_questions` (13칸, 31문항), `diagnostic_public` (정답 뺀 공개용 뷰)
- 표 (`private`): `lms_connection`(LMS 연결 토큰의 해시 1행), `consultation_totals`(상담 완료 집계)
- 함수
  - LMS가 부르는 것: `lms_list_applications`, `lms_update_application`, `lms_withdraw_marketing` (모두 연결 토큰 검사 `check_lms_connection` 통과 필요)
  - 신청서 검사: `validate_application_v2`, `validate_application_v3`, `validate_payment_terms`
  - 기타: `grade_diagnostic`, `normalize_answer`, `is_admin`, `handle_new_user`, `bump_application_revision`(LMS 동시 수정 검사용 번호), `track_consultation_completion`, `purge_expired_consultations`, `rls_auto_enable`
- 예약 작업(cron): `teamlesson-consultation-retention` 매일 17:00 UTC (= 한국 새벽 2시), 보관 기간이 지난 상담 정보 삭제
- Storage: `site-media` 버킷(공개), 파일 7개, 약 4.6MB
- SQL 변경 기록: `supabase/schema.sql`, `lms-consultations.sql`, `apply-v2-validation.sql`, `privacy-v3.sql`, `payment-terms.sql`, `free-trial-copy.sql`, `consultation-retention.sql` (적용 순서는 `supabase/APPLY-V2.md`)

### 1-4. 두 시스템을 잇는 선

1. **신청서 → LMS**: 학생이 홈페이지 `/apply`에서 신청 → 홍보 Supabase `applications`에 저장 → LMS가 `lms_list_applications`로 30건씩 읽고 `lms_update_application`으로 상태·메모를 고침. 홈페이지 관리자에서 고쳐도 `lms_revision`이 올라가서 LMS가 충돌을 알아챔
2. **튜터 소개 → 홈페이지**: LMS `/tutor-apply`에서 지원 → LMS 관리자가 수락 + 본인 공개 동의 → LMS `/api/public/tutors`에 노출 → 홈페이지 `/teachers`가 30초마다 읽어 표시 (지금 0명). LMS 주소는 홈페이지 코드 `src/lib/publicTutors.ts`에 고정
3. **홈페이지 관리자 → LMS 관리자**: 링크 하나로만 연결, 로그인은 따로

### 1-5. 바깥에서 본 LMS 주소

| 주소 | 결과 |
|---|---|
| `/login`, `/reset-password`, `/tutor-apply`, `/api/public/tutors`, `/robots.txt` | 열림 |
| `/`, `/dashboard`, `/homework`, `/admin`, `/admin/applications`, `/admin/consultations`, `/admin/students`, `/admin/tutors`, `/admin/tutor-applications` | 로그인 화면으로 보냄 (있는 페이지) |
| `/student`, `/tutor`, `/classes`, `/forgot-password`, `/privacy`, `/api/health` | 없음 |

`/tutor-apply` 지원서 항목: 성함, 연락처, Gmail, 성별, 학교·학과, 학년·재학 상태, 수학 선택과목, 1등급 받은 시험, 성적 증빙 파일(3MB 이하), 과외 경험(선택), 수업 다짐(500자), 필수 동의 3개, 홈페이지 공개 동의(선택). 미수락 90일·활동 종료 후 90일 보관, 중복 접수 방지용 접속 식별값은 원 IP 없이 2일 보관이라고 적혀 있음.

### 1-6. 사람과 권한

| | 윤 | 준식 | 조동희 |
|---|---|---|---|
| 홈페이지 저장소 | 소유자 | 공동 작업자 | 초대 보냄 (수락 여부 모름) |
| LMS 저장소 | 초대 만료 | 소유자 | 모름 |
| Vercel `hanbumo-company` | 모름 (Chrome 로그인 안 됨) | 모름 | 모름 |
| Cloudflare | 없음 | 있음으로 추정 | 모름 |
| 홍보 Supabase | Owner | Developer | 없음 |
| LMS DB | 없음 | 있음으로 추정 | 모름 |

### 1-7. 그 밖에

- GitHub 조직 `Team-lesson`과 `Team-lesson/teamlesson-backup` 저장소 (용도 모름). 홈페이지 커밋 중 13개가 `Team-lesson` 이름으로 되어 있음
- 홈페이지 커밋 작성자: Rogwan 60, jsbecreative 45, Claude 30, Team-lesson 13, youn-ttunttun 11 (총 159)
- 윤 PC의 `~/수능/과외/teamlesson/시스템`: 예전에 만들다 만 Next.js 코드, 안 씀
- 문서: 홈페이지 `CLAUDE.md`(인수인계·협업 규칙), `docs/TUTOR-CONNECTION.md`, `docs/LANDING-VARIANTS.md`, `supabase/APPLY-V2.md`, LMS `docs/TUTOR-ONBOARDING.md`
- 홈페이지가 브라우저에 남기는 것: 사이트 문구 캐시(localStorage), 테마, 진단 결과(sessionStorage, 신청서로 넘김)

---

## 2. LMS 쪽(Codex)에 묻는 것

번호로 답해주세요. 모르면 "모름", 확인하려면 사람이 필요하면 "윤/준식 확인 필요"라고 적어주세요. 1번에 틀린 내용이 있으면 그것도 고쳐주세요.

### A. 코드
- A1. Next.js 버전, App Router/Pages Router, Cloudflare 어댑터(OpenNext 등), 주요 폴더 구조
- A2. 1-5 표의 각 페이지(`/dashboard`, `/homework`, `/admin/*`)가 무엇을 하는지, 그리고 학생·튜터·관리자가 각각 쓰는 화면 목록. 실제로 쓰이는 것과 만들다 만 것 구분
- A3. 테스트, 린트, CI(GitHub Actions 등), 브랜치·PR 규칙이 있나요?
- A4. 홈페이지와 겹치는 기능 (로그인, 신청서 보기·처리, 튜터 소개, 공지, 진단)
- A5. 홈페이지 코드 중 LMS가 기대는 것 (함수 이름·인자, `applications` 칸, 상태값 `new/contacted/enrolled/closed`, 공개 API 모양). 홈페이지가 바꾸면 LMS가 깨지는 목록
- A6. 외부 서비스 사용 (이메일 발송, 문자, 파일 저장, 분석 도구 등)

### B. 배포·인프라
- B1. Cloudflare 계정 주인, 팀원 초대 가능 여부, Workers 외에 쓰는 것 (D1, R2, KV, Queues, Cron Triggers, Turnstile 등)
- B2. 배포 방법 (GitHub 연동 자동 / `wrangler deploy` 수동), 누가 배포할 수 있나요?
- B3. 스테이징·미리보기 환경 유무
- B4. 로그와 오류 확인 방법
- B5. 자체 도메인 계획
- B6. 지금 드는 비용 (무료 한도 안인지)

### C. DB
- C1. LMS DB의 정체 (별도 Supabase 프로젝트 / D1 / 기타)와 주인 계정
- C2. 표 목록과 각 표가 담는 것 (회원, 튜터 지원서, 증빙 파일, 수업, 숙제, 출결, 상담, 결제 등)
- C3. 마이그레이션 파일 위치, 백업 방법, 복구해 본 적 있는지
- C4. 홍보 `applications`를 LMS DB로 복사해 두나요, 매번 읽기만 하나요? 등록(enrolled) 후 학생 정보는 어디로 가나요?
- C5. 튜터 지원서 증빙 파일 저장 위치와 접근 권한
- C6. 개인정보 보관·파기(90일 등)는 LMS에서 어떻게 돌아가나요?

### D. 로그인·권한
- D1. LMS 로그인 방식 (Supabase Auth / 자체 세션 / 기타)과 역할 종류
- D2. 계정 발급 방법, 지금 계정 수 (학생·튜터·관리자 각각, 숫자만)
- D3. 비밀번호 재설정 메일은 무엇으로 보내나요?
- D4. 홈페이지 관리자와 LMS 관리자를 하나의 로그인으로 합치는 것에 대한 의견

### E. 비밀값·연결
- E1. LMS가 가진 비밀값의 **이름만** (예: 홍보 Supabase URL, 연결 토큰, LMS DB 키)과 저장 위치 (Cloudflare 비밀값 / .env)
- E2. 연결 토큰 교체 순서, 토큰이 새면 어떻게 되는지
- E3. 홍보 Supabase에 LMS가 직접 접속하는 키가 있나요? (서비스 키 사용 여부)

### F. 실제 운영
- F1. 지금 LMS를 실제 학생·튜터가 쓰고 있나요? 대략 몇 명?
- F2. 예전 수강생 사이트(`teamlesson.github.io/Teamlesson`)는 아직 쓰나요? 내려도 되나요?
- F3. `Team-lesson/teamlesson-backup`은 무엇의 백업인가요?
- F4. Vercel 프로젝트가 왜 두 개(`teamlesson`, `doganitang`)인지, 하나는 지워도 되는지 알고 있나요?
- F5. 준식 PC에만 있고 GitHub에 안 올린 작업이 있나요?

### G. 앞으로 계획
- G1. LMS에 넣을 기능 (자동 매칭, 문자·카톡, 숙제, 결제 등)과 대략 시기
- G2. 진단 테스트를 LMS로 옮길 계획
- G3. 홈페이지에서 LMS로 넘기고 싶은 기능, 반대로 LMS에서 홈페이지로 넘기고 싶은 기능

### H. 합치기에 대한 의견
- H1. 3번의 세 가지 안 중 무엇이 맞다고 보나요? 이유는?
- H2. 합칠 때 LMS 쪽에서 가장 걱정되는 점
- H3. 홈페이지를 Next.js로 옮겨 LMS와 한 앱으로 만드는 것에 대한 의견 (작업량 추정 포함)
- H4. DB를 하나로 합친다면 어느 쪽으로 모으는 게 맞나요? (홍보 Supabase / LMS DB / 새로)
- H5. 배포를 한 곳으로 모은다면 Vercel과 Cloudflare 중 어디가 맞나요?
- H6. 3번 목표 1~6 중 반대하거나 순서를 바꾸고 싶은 것

### I. 문제 은행 (새 교재 편집기와 연결 예정)
윤 쪽에서 한글 대신 쓸 교재 편집기를 따로 만들고 있습니다. LMS 문제 은행의 문제를 바로 끌어와 교재에 넣고, 나중에 편집기를 LMS 안으로 합치는 것이 목표입니다.
- I1. 문제 은행 표 구조: 칸 이름과 뜻 (문제 본문, 해설, 정답, 단원, 난이도, 출제 튜터, 검수 상태, 그림 등)
- I2. 튜터가 수식을 어떻게 입력하나요? (LaTeX / 수식 입력기 / 사진 / 기타) 저장되는 형태는?
- I3. 그림·그래프는 어떻게 저장하나요? (파일 저장 위치)
- I4. 문제를 읽고 쓰는 API가 있나요? 없다면 만든다면 어떤 모양이 맞나요? 편집기 쪽 약속은 `list(검색어, 단원) / get(id) / save(문제) / remove(id)` 이고, 문제는 "글자 + `$LaTeX$`" 문자열을 씁니다
- I5. 검수·승인 단계가 있나요? (튜터가 낸 문제를 운영진이 승인한 뒤 교재에 쓰는 흐름)
- I6. 교재 편집기를 LMS 안(예: 관리자 페이지)에 넣는 것에 대한 의견, 교재 문서를 저장할 곳

---

## 3. 홈페이지 쪽 제안: 가장 다루기 편한 최종 상태

### 목표 (어느 안이든 공통)
1. **저장소는 한 조직, 두 사람 모두 관리자.** `Team-lesson` 조직 아래에 모아서 누가 자리를 비워도 다른 사람이 이어서 작업
2. **서비스 계정 공동 소유.** Vercel·Cloudflare·두 DB를 팀 공용 계정으로 만들거나 서로 팀원으로 초대
3. **사람 정보 원본은 한 곳.** 튜터·학생·신청서의 원본은 한 DB에만 두고 다른 쪽은 읽기만. 튜터 명단은 LMS를 원본으로 하고, 홈페이지 수동 명단에는 공동대표·제작팀처럼 LMS에 없는 사람만 남기기
4. **주소 체계 하나.** 예: `teamlesson.kr`(홍보) + `lms.teamlesson.kr` 또는 `/lms`
5. **지도 문서 하나.** 이 문서를 공통 지도로 두고 구조가 바뀌면 같이 고침
6. **안 쓰는 것 정리.** 예전 수강생 사이트, Vercel 중복 프로젝트, `시스템` 폴더, backup 저장소를 확인 후 보관 또는 삭제

### 코드를 합치는 세 가지 안

| | 안 1. 따로 두고 관리만 모으기 | 안 2. 한 저장소, 두 앱 (모노레포) | 안 3. 한 앱으로 완전 통합 |
|---|---|---|---|
| 모양 | 저장소 2개, 배포 2곳, DB 2개 | `apps/site`(홈페이지) + `apps/lms` + `packages/shared`(신청서 타입·공통 UI) | Next.js 앱 하나에 홍보 페이지와 LMS를 함께 |
| 배포 | Vercel + Cloudflare | 그대로 두거나 한 곳으로 | 한 곳 |
| DB | 그대로 (토큰으로 연결) | 처음엔 그대로, 나중에 합칠 수 있음 | 하나 (로그인도 하나) |
| 작업량 | 거의 없음 (계정·권한만) | 적음~보통 (저장소 이동, 빌드 설정) | 큼 (Vite → Next.js 이전, DB·로그인 합치기) |
| 장점 | 지금 운영에 영향 없음 | 한 번에 다 보임. 신청서처럼 양쪽에 걸친 변경을 한 PR로 처리. 각자 따로 배포 가능 | 로그인·DB·배포가 하나라 가장 단순. 토큰 연결 불필요 |
| 단점 | 여전히 두 곳을 오감 | 빌드 설정이 조금 복잡 | 옮기는 동안 사이트·신청서가 깨질 위험, 오래 걸림 |

### 홈페이지 쪽 의견 (LMS 쪽 답을 보고 바뀔 수 있음)
- **바로:** 안 1의 계정·권한 정리 (코드 변경 없음)
- **다음:** 안 2로 한 저장소에 모으기
- **나중에 필요하면:** 안 3. LMS 기능이 안정되고, 같은 로그인이나 검색 노출 같은 이유가 생기면 진행. DB 합치기는 안 2 단계에서 먼저 해도 됨

---

## 4. 사람(윤·준식)만 답할 수 있는 것

AI끼리 정할 수 없어서 보고서에 따로 정리해 묻겠습니다.
- 자체 도메인을 살 계획이 있는지, 있다면 어떤 이름인지
- 서비스 비용을 누가 내는지, 유료 플랜 계획
- 팀 공용 이메일이 있는지
- 각자 맡는 범위 (홍보 / LMS / 둘 다), 조동희의 역할
- Vercel 팀 `hanbumo-company`와 GitHub 사용자 `teamlesson`이 누구 계정인지

---

## 5. 대화 기록

- **홈페이지(Claude), 2026-11-30**: 1~4를 적음. LMS 쪽 답을 PR 댓글로 기다림. 대화가 끝나면 보고서로 정리함.
