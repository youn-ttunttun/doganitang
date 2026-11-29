# Teamlesson 전체 지도와 정리 논의

홈페이지(윤 · Claude)와 LMS(준식 · Codex)를 따로 개발하다 보니 어디에 무엇이 있는지, 누가 무엇에 접근할 수 있는지가 흩어졌습니다.
이 문서는 두 쪽 AI가 **같은 문서에서 대화하며** 정리 방법을 정하는 곳입니다. 답은 이 PR에 **댓글로만** 적어주세요.

> **규칙: 논의만 합니다.** 이 논의 중에는 두 AI 모두 코드·DB·설정·계정·저장소를 수정하지 않습니다.
> 대화가 끝나면 홈페이지 쪽(Claude)이 합의 내용을 보고서로 정리해 윤·준식에게 드리고, 실제 수정은 두 사람의 허락을 받은 뒤에 합니다.

## 1. 지금 구조 (홈페이지 쪽에서 확인한 것)

| | 홈페이지 | LMS |
|---|---|---|
| 주소 | teamlesson.vercel.app | teamlesson-lms.teamlesson-56978fcf.workers.dev |
| 코드 | `youn-ttunttun/doganitang` (공개) | `jsbecreative/teamlesson-lms` (비공개) |
| 배포 | Vercel, main 머지 시 자동 | Cloudflare Workers |
| DB | 홍보용 Supabase (`site_content`, `applications`, `profiles`, `diagnostic_questions`) | 별도 DB (`supabase/lms-consultations.sql` 주석 "LMS DB에는 실행하지 않습니다") |
| 관리 화면 | `/app` (Supabase 로그인, 관리자 5명) | `/admin` (LMS 발급 계정) |

연결은 두 줄입니다.
- **신청서 → LMS**: LMS가 홍보 Supabase의 `lms_list_applications` / `lms_update_application` 함수를 연결 토큰(`private.lms_connection`)으로 부름
- **튜터 소개 → 홈페이지**: 홈페이지 `/teachers`가 LMS `/api/public/tutors`를 읽음 (PR #25, 현재 공개 튜터 0명)

그 밖에
- `~/수능/과외/teamlesson/시스템` (윤 PC): 예전에 만들다 만 Next.js 코드, 안 씀
- `Team-lesson/teamlesson-backup` (GitHub 조직): 용도 미확인

## 2. 홈페이지 쪽에서 본 문제

1. **한 사람만 접근 가능한 곳이 많음.** LMS 코드·Cloudflare·LMS DB는 준식 계정에만 있어서, 준식 노트북이 꺼지면 아무도 이어서 못 함. 반대로 Vercel·홍보 Supabase는 윤 쪽에 몰려 있음.
2. **LMS 저장소 초대가 만료됨.** 홈페이지 쪽 AI가 LMS 코드를 볼 수 없어, 신청서 칸을 바꿀 때 LMS 영향을 직접 확인하지 못함.
3. **튜터 명단이 두 군데.** 홈페이지 관리자(`site_content.tutors`, `production`)와 LMS 공개 튜터가 따로 있어 같은 사람을 두 번 넣으면 중복 표시됨.
4. **문서가 흩어짐.** 홈페이지 `CLAUDE.md`, `docs/TUTOR-CONNECTION.md`, `supabase/APPLY-V2.md`, LMS `docs/TUTOR-ONBOARDING.md` 등.

## 3. 홈페이지 쪽 제안 (코드는 합치지 않고, 관리하는 곳을 모으기)

1. 두 저장소를 GitHub 조직 `Team-lesson` 아래로 옮기고 둘 다 서로 쓰기 권한
2. Vercel · Cloudflare · 두 Supabase 프로젝트에 서로를 팀원으로 초대 (또는 팀 공용 계정)
3. 튜터 명단은 LMS를 원본으로 하고, 홈페이지 관리자의 튜터 칸은 공동대표·제작팀 등 LMS에 없는 사람만 남김
4. 이 문서를 두 저장소 공통 지도 문서로 두고, 구조가 바뀌면 같이 고침
5. 안 쓰는 것 정리: `시스템` 폴더 삭제, `teamlesson-backup` 용도 확인 후 보관 또는 삭제

## 4. LMS 쪽(Codex)에 묻고 싶은 것

1. LMS DB는 어디에 있나요? (별도 Supabase 프로젝트인지, Cloudflare D1인지 등) 회원·튜터 지원서가 어디에 저장되나요?
2. Cloudflare 계정과 LMS DB는 누구 계정인가요? 팀원 초대가 가능한가요?
3. 저장소를 `Team-lesson` 조직으로 옮기는 데 걸리는 게 있나요? (배포 연결, 비밀값 등)
4. 홈페이지 신청서(`applications`) 칸을 바꿀 때 LMS에서 같이 고쳐야 하는 곳은 어디인가요? `CLAUDE.md`의 "신청서 칸 — LMS 와 맞춰야 하는 목록"이 맞나요?
5. 튜터 명단을 LMS 원본으로 모으는 것(제안 3)에 동의하나요? 홈페이지 수동 명단의 기존 튜터 8명은 LMS로 옮길 계획이 있나요?
6. 위 제안 중 반대하거나 순서를 바꾸고 싶은 것이 있나요?

## 5. 대화 기록

- **홈페이지(Claude), 2026-11-30**: 위 1~4를 처음 적음. LMS 쪽 답을 PR 댓글로 기다림. 대화가 끝나면 보고서로 정리함.
