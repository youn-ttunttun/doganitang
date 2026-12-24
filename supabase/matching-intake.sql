-- 홍보 Supabase에만 적용합니다.
begin;

create or replace function private.valid_matching_window_set(slots jsonb) returns boolean
language plpgsql immutable set search_path='' as $$
begin
  if jsonb_typeof(slots) is distinct from 'array' then return false; end if;
  if jsonb_array_length(slots) not between 1 and 168 then return false; end if;
  if exists(select 1 from jsonb_array_elements(slots) s
    where jsonb_typeof(s) is distinct from 'object'
       or jsonb_typeof(s->'day') is distinct from 'number'
       or coalesce(s->>'day','') !~ '^[1-7]$'
       or coalesce(s->>'start','') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
       or coalesce(s->>'end','') !~ '^(([01][0-9]|2[0-3]):[0-5][0-9]|24:00)$'
       or s->>'start'>=s->>'end' or (s - array['day','start','end']::text[]) <> '{}'::jsonb) then return false; end if;
  return not exists (
    select 1 from (
      select s->>'start' as begins, max(s->>'end') over (
        partition by s->>'day' order by s->>'start',s->>'end' rows between unbounded preceding and 1 preceding
      ) prior_end from jsonb_array_elements(slots) s
    ) windows where begins<prior_end
  );
end $$;

create or replace function private.valid_matching_base(v jsonb, student boolean) returns boolean
language plpgsql immutable set search_path='' as $$
begin
  if jsonb_typeof(v) is distinct from 'object' or v->'version' is distinct from '1'::jsonb
     or octet_length(v::text)>12000 or jsonb_typeof(v->'allowsLate') is distinct from 'boolean'
     or not private.valid_matching_window_set(v->'availability') then return false; end if;
  if exists(select 1 from jsonb_array_elements(v->'availability') s
     where right(s->>'start',2) not in ('00','30') or right(s->>'end',2) not in ('00','30')
       or (v->'allowsLate'='false'::jsonb and (s->>'start'<'06:00' or s->>'end'>'22:00'))) then return false; end if;
  if jsonb_typeof(v->'answers') is distinct from 'object'
     or ((v->'answers') - array['lessonFocus','whenStuck','followUp']::text[]) <> '{}'::jsonb then return false; end if;
  return
    (coalesce(v->'answers'->>'lessonFocus','') in ('foundation','concept_map','problem_practice') or (student and v->'answers'->>'lessonFocus'='any')) is true
    and (coalesce(v->'answers'->>'whenStuck','') in ('worked_example','guided_hints','review_attempt') or (student and v->'answers'->>'whenStuck'='any')) is true
    and (coalesce(v->'answers'->>'followUp','') in ('clear_checkpoint','small_restart','review_together') or (student and v->'answers'->>'followUp'='any')) is true;
end $$;

revoke all on function private.valid_matching_window_set(jsonb), private.valid_matching_base(jsonb,boolean) from public,anon,authenticated;

create or replace function private.valid_student_matching_profile(v jsonb) returns boolean
language plpgsql immutable security definer set search_path='' as $$
begin
  if not private.valid_matching_base(v,true) then return false; end if;
  if (v - array['version','availability','allowsLate','answers','preferredDays','goal']::text[]) <> '{}'::jsonb
     or coalesce(v->>'goal','') not in ('none','math_study_plan','early_admission_math_planning','cross_subject_time')
     or jsonb_typeof(v->'preferredDays') is distinct from 'array' then return false; end if;
  return (select count(*)=count(distinct d) from jsonb_array_elements(v->'preferredDays') d)
    and not exists(select 1 from jsonb_array_elements(v->'preferredDays') d
      where jsonb_typeof(d) <> 'number' or not exists (
        select 1 from jsonb_array_elements(v->'availability') s where s->'day'=d
      ));
end $$;
revoke all on function private.valid_student_matching_profile(jsonb) from public;
grant execute on function private.valid_student_matching_profile(jsonb) to anon,authenticated;

alter table public.applications add column matching_profile jsonb
  check (matching_profile is null or private.valid_student_matching_profile(matching_profile));

-- 기존 전화 인증 경로가 설치되어 있을 때의 검증 함수도 같은 시간 구간을 받습니다.
create or replace function private.valid_student_availability(p_slots jsonb) returns boolean
language sql immutable security definer set search_path='' as $$
  select private.valid_matching_window_set(p_slots)
$$;
revoke all on function private.valid_student_availability(jsonb) from public;
grant execute on function private.valid_student_availability(jsonb) to anon,authenticated;

create or replace function public.lms_match_request(p_token text,p_id uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  perform private.check_lms_connection(p_token);
  return (select jsonb_build_object('id',a.id,'name',a.name,'course',a.course,'plan',a.plan,
    'availability',coalesce(to_jsonb(a)->'availability', 'null'::jsonb),
    'matchingProfile',a.matching_profile)
    from public.applications a where a.id=p_id and not a.hidden and a.kind in ('trial','consult'));
end $$;
revoke all on function public.lms_match_request(text,uuid) from public;
grant execute on function public.lms_match_request(text,uuid) to anon,authenticated;

-- 시범 예약이 설치된 환경에서만 운영 충돌을 읽습니다.
create or replace function public.lms_matching_trial_blocks(p_token text,p_tutors uuid[]) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
  perform private.check_lms_connection(p_token);
  if coalesce(cardinality(p_tutors),0)>500 then raise exception 'Too many tutors' using errcode='23514'; end if;
  if to_regclass('private.trial_lessons') is null then return '[]'::jsonb; end if;
  execute $query$select coalesce(jsonb_agg(jsonb_build_object(
    'tutor_id',b.tutor_id,'start_at',b.starts_at,'end_at',b.starts_at+make_interval(mins=>b.minutes))),'[]'::jsonb)
    from private.trial_lessons b
    where b.tutor_id=any($1) and b.cancelled_at is null and b.starts_at+make_interval(mins=>b.minutes)>now()
      and b.starts_at<now()+interval '7 days'$query$ into result using p_tutors;
  return result;
end $$;
revoke all on function public.lms_matching_trial_blocks(text,uuid[]) from public;
grant execute on function public.lms_matching_trial_blocks(text,uuid[]) to anon,authenticated;

commit;
