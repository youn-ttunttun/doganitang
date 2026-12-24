begin;

create or replace function private.valid_matching_base(v jsonb, student boolean) returns boolean
language plpgsql immutable set search_path='' as $$
begin
  if jsonb_typeof(v) is distinct from 'object' or v->'version' is distinct from '1'::jsonb
     or octet_length(v::text)>12000 or jsonb_typeof(v->'allowsLate') is distinct from 'boolean'
     or not private.valid_matching_window_set(v->'availability') then return false; end if;
  if exists(select 1 from jsonb_array_elements(v->'availability') s
     where right(s->>'start',2) not in ('00','30') or right(s->>'end',2) not in ('00','30')
       or (v->'allowsLate'='false'::jsonb and (s->>'start'<'06:00' or s->>'end'>'23:00'))) then return false; end if;
  if jsonb_typeof(v->'answers') is distinct from 'object'
     or ((v->'answers') - array['lessonFocus','whenStuck','followUp']::text[]) <> '{}'::jsonb then return false; end if;
  return
    (coalesce(v->'answers'->>'lessonFocus','') in ('foundation','concept_map','problem_practice') or (student and v->'answers'->>'lessonFocus'='any')) is true
    and (coalesce(v->'answers'->>'whenStuck','') in ('worked_example','guided_hints','review_attempt') or (student and v->'answers'->>'whenStuck'='any')) is true
    and (coalesce(v->'answers'->>'followUp','') in ('clear_checkpoint','small_restart','review_together') or (student and v->'answers'->>'followUp'='any')) is true;
end $$;

commit;
