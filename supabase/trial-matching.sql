begin;

create table private.trial_tutor_connection (
  singleton boolean primary key default true check(singleton),
  token_hash text not null check(token_hash ~ '^[0-9a-f]{64}$')
);
create table private.trial_matches (
  id uuid primary key default gen_random_uuid(),
  guest_id uuid not null references private.student_guests(id) on delete cascade,
  tutor_id uuid not null,
  tutor_name text not null check(char_length(tutor_name) between 1 and 100),
  public_profile_id uuid,
  assigned_by uuid not null,
  assigned_at timestamptz not null default now(),
  assignment_note text not null default '' check(char_length(assignment_note)<=500),
  closed_at timestamptz,
  change_closed_at timestamptz,
  guardian_shared_at timestamptz
);
create unique index trial_one_current_per_guest on private.trial_matches(guest_id) where closed_at is null;
create index trial_matches_tutor on private.trial_matches(tutor_id, assigned_at desc) where closed_at is null;

create table private.trial_messages (
  id bigint generated always as identity primary key,
  match_id uuid not null references private.trial_matches(id) on delete cascade,
  client_id uuid not null,
  sender text not null check(sender in ('guest','tutor')),
  body text not null check(char_length(btrim(body)) between 1 and 2000),
  sent_at timestamptz not null default now(),
  unique(match_id,client_id)
);
create index trial_messages_by_match on private.trial_messages(match_id,id desc);

create table private.trial_change_requests (
  id uuid primary key default gen_random_uuid(),
  guest_id uuid not null unique references private.student_guests(id) on delete cascade,
  match_id uuid not null references private.trial_matches(id) on delete cascade,
  reason text not null check(char_length(btrim(reason)) between 1 and 500),
  requested_at timestamptz not null default now(),
  outcome text not null default 'pending' check(outcome in ('pending','approved','declined','closed')),
  handled_at timestamptz,
  handled_by uuid,
  resolution text check(char_length(resolution)<=500)
);

create table private.trial_match_events (
  id bigint generated always as identity primary key,
  match_id uuid not null references private.trial_matches(id) on delete cascade,
  actor_id uuid not null,
  kind text not null check(kind in ('guardian_share','guardian_revoke','close_changes')),
  reason text not null check(char_length(btrim(reason)) between 1 and 500),
  occurred_at timestamptz not null default now()
);

alter table private.trial_tutor_connection enable row level security;
alter table private.trial_matches enable row level security;
alter table private.trial_messages enable row level security;
alter table private.trial_change_requests enable row level security;
alter table private.trial_match_events enable row level security;
revoke all on private.trial_tutor_connection,private.trial_matches,private.trial_messages,
  private.trial_change_requests,private.trial_match_events from public,anon,authenticated;

create function private.check_trial_tutor(p_token text) returns void
language plpgsql stable security definer set search_path='' as $$
begin
  if p_token is null or p_token !~ '^[0-9a-f]{64}$' or not exists (
    select 1 from private.trial_tutor_connection where token_hash=encode(sha256(convert_to(p_token,'UTF8')),'hex')
  ) then raise exception 'Invalid tutor connection' using errcode='28000'; end if;
end $$;

create view private.open_trial_matches as
select m.*,a.name as student_name,a.grade,a.course,a.plan,
       regexp_replace(a.level,'(\+82[ -]?10|01[016789])[ -]?[0-9]{3,4}[ -]?[0-9]{4}','[연락처 숨김]','g') as level,
       a.recent_grade,a.availability,
       a.guardian_contact,g.matching_changes_used
from private.trial_matches m join private.student_guests g on g.id=m.guest_id
join public.applications a on a.id=g.application_id
where m.closed_at is null and g.joined_at is not null and g.status='matching' and g.expires_at>now()
  and not a.hidden and a.status in ('new','contacted');
revoke all on private.open_trial_matches from public,anon,authenticated;

-- An ended application cannot restore an old tutor or open chat on a later restart.
create function private.end_trial_match() returns trigger
language plpgsql security definer set search_path='' as $$
declare target uuid;
begin
  if tg_table_name='student_guests' then
    if new.status='matching' then return new; end if;
    target:=new.id;
  else
    if not new.hidden and new.status in ('new','contacted') then return new; end if;
    select id into target from private.student_guests where application_id=new.id;
  end if;
  update private.trial_matches set closed_at=now(),guardian_shared_at=null where guest_id=target and closed_at is null;
  update private.trial_change_requests set outcome='closed',handled_at=now(),resolution='시범 진행 종료'
    where guest_id=target and outcome='pending';
  return new;
end $$;
create trigger end_guest_trial_match after update of status on private.student_guests
  for each row when(old.status is distinct from new.status) execute function private.end_trial_match();
create trigger end_application_trial_match after update of status,hidden on public.applications
  for each row when(old.status is distinct from new.status or old.hidden is distinct from new.hidden)
  execute function private.end_trial_match();

create function private.trial_chat(m uuid, before_id bigint) returns jsonb
language sql stable set search_path='' as $$
  select jsonb_build_object('messages',coalesce(jsonb_agg(jsonb_build_object('id',q.id,'sender',q.sender,'body',q.body,'sentAt',q.sent_at)
    order by q.id) filter(where q.ix<=50),'[]'::jsonb),'older',case when count(*)>50 then min(q.id) filter(where q.ix<=50) end)
  from (select id,sender,body,sent_at,row_number() over(order by id desc) as ix from private.trial_messages
    where match_id=m and (before_id is null or id<before_id) order by id desc limit 51) q
$$;

create function private.store_trial_message(m uuid, client uuid, who text, content text) returns text
language plpgsql set search_path='' as $$
begin
  if client is null or content is null or char_length(btrim(content)) not between 1 and 2000 then return 'invalid'; end if;
  insert into private.trial_messages(match_id,client_id,sender,body) values(m,client,who,btrim(content))
    on conflict(match_id,client_id) do nothing;
  if found or exists(select 1 from private.trial_messages where match_id=m and client_id=client and sender=who and body=btrim(content)) then
    return 'saved';
  end if;
  return 'changed';
end $$;

create function public.guest_trial_view(p_token text,p_session_hash text,p_match uuid,p_before bigint) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare g uuid; m private.open_trial_matches;
begin
  perform private.check_student_intake(p_token);
  select s.guest_id into g from private.student_guest_sessions s where s.token_hash=p_session_hash and s.expires_at>now();
  select * into m from private.open_trial_matches where guest_id=g and (p_match is null or id=p_match);
  if not found then return null; end if;
  return jsonb_build_object('id',m.id,'tutorName',m.tutor_name,'publicProfileId',m.public_profile_id,
    'canRequest',m.change_closed_at is null and m.matching_changes_used=0,
    'changeOutcome',(select outcome from private.trial_change_requests where guest_id=g and match_id=m.id))
    || case when p_match is not null then private.trial_chat(m.id,p_before) else '{}'::jsonb end;
end $$;

create function public.guest_trial_write(p_token text,p_session_hash text,p_match uuid,p_intent text,p_client uuid,p_body text) returns text
language plpgsql security definer set search_path='' as $$
declare g private.student_guests; m private.trial_matches;
begin
  perform private.check_student_intake(p_token);
  select guest.* into g from private.student_guests guest join private.student_guest_sessions s on s.guest_id=guest.id
    where s.token_hash=p_session_hash and s.expires_at>now() for update of guest;
  if not found or not exists(select 1 from private.student_guest_sessions where guest_id=g.id and token_hash=p_session_hash and expires_at>now()) then return 'unavailable'; end if;
  select * into m from private.trial_matches where id=p_match and guest_id=g.id for update;
  if not found or not exists(select 1 from private.open_trial_matches where id=m.id) then return 'unavailable'; end if;
  if p_intent='message' then return private.store_trial_message(m.id,p_client,'guest',p_body); end if;
  if p_intent='change' then
    if p_body is null or char_length(btrim(p_body)) not between 1 and 500 then return 'invalid'; end if;
    if exists(select 1 from private.trial_change_requests where guest_id=g.id and match_id=m.id and outcome='pending' and reason=btrim(p_body)) then return 'saved'; end if;
    if g.matching_changes_used<>0 or m.change_closed_at is not null then return 'change_unavailable'; end if;
    insert into private.trial_change_requests(guest_id,match_id,reason) values(g.id,m.id,btrim(p_body));
    update private.student_guests set matching_changes_used=matching_changes_used+1,revision=revision+1 where id=g.id;
    return 'saved';
  end if;
  return 'invalid';
end $$;

create function public.tutor_trial_view(p_token text,p_tutor uuid,p_match uuid,p_before bigint) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare m private.open_trial_matches;
begin
  perform private.check_trial_tutor(p_token);
  if p_match is null then
    return (select coalesce(jsonb_agg(jsonb_build_object('id',id,'studentName',student_name,'grade',grade,'course',course,
      'plan',plan,'level',level,'recentGrade',recent_grade,'availability',availability) order by assigned_at desc),'[]'::jsonb)
      from private.open_trial_matches where tutor_id=p_tutor);
  end if;
  select * into m from private.open_trial_matches where id=p_match and tutor_id=p_tutor;
  if not found then return null; end if;
  return jsonb_build_object('id',m.id,'studentName',m.student_name,'grade',m.grade,'course',m.course,'plan',m.plan,'level',m.level,
    'recentGrade',m.recent_grade,'availability',m.availability,
    'guardianContact',case when m.guardian_shared_at is not null then m.guardian_contact end) || private.trial_chat(m.id,p_before);
end $$;

create function public.tutor_trial_send(p_token text,p_tutor uuid,p_match uuid,p_client uuid,p_body text) returns text
language plpgsql security definer set search_path='' as $$
begin
  perform private.check_trial_tutor(p_token);
  perform 1 from private.trial_matches where id=p_match and tutor_id=p_tutor for update;
  if not found or not exists(select 1 from private.open_trial_matches where id=p_match and tutor_id=p_tutor) then return 'unavailable'; end if;
  return private.store_trial_message(p_match,p_client,'tutor',p_body);
end $$;

create function public.lms_trial_overview(p_token text,p_ids uuid[],p_tutors uuid[]) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  perform private.check_lms_connection(p_token);
  if p_ids is null or cardinality(p_ids)>30 then raise exception 'Invalid consultation selection' using errcode='23514'; end if;
  return jsonb_build_object('applications', (select coalesce(jsonb_agg(jsonb_build_object('applicationId',a.id,
    'studentName',a.name,'availability',a.availability,'hasGuardian',nullif(btrim(a.guardian_contact),'') is not null,
    'canAssign',g.joined_at is not null and g.status='matching' and g.expires_at>now() and a.status in ('new','contacted'),
    'match',case when m.id is not null then jsonb_build_object('id',m.id,'tutorId',m.tutor_id,'tutorName',m.tutor_name,
       'guardianShared',m.guardian_shared_at is not null,'changesClosed',m.change_closed_at is not null) end,
    'history',(select coalesce(jsonb_agg(jsonb_build_object('tutorName',h.tutor_name,'assignedAt',h.assigned_at,'assignedBy',h.assigned_by,
      'closedAt',h.closed_at,'reason',h.assignment_note) order by h.assigned_at desc),'[]'::jsonb) from private.trial_matches h where h.guest_id=g.id),
    'request',(select jsonb_build_object('reason',r.reason,'requestedAt',r.requested_at,'outcome',r.outcome,'handledAt',r.handled_at,
      'handledBy',r.handled_by,'resolution',r.resolution) from private.trial_change_requests r where r.guest_id=g.id)
  )),'[]'::jsonb) from private.student_guests g join public.applications a on a.id=g.application_id
    left join private.open_trial_matches m on m.guest_id=g.id where a.id=any(p_ids) and not a.hidden),
  'counts',(select coalesce(jsonb_object_agg(tutor_id,total),'{}'::jsonb) from (
    select tutor_id,count(*) as total from private.open_trial_matches where tutor_id=any(p_tutors) group by tutor_id) totals));
end $$;

create function public.lms_trial_manage(p_token text,p_id uuid,p_expected uuid,p_actor uuid,p_tutor uuid,p_intent text,
    p_reason text,p_name text,p_public_id uuid) returns text
language plpgsql security definer set search_path='' as $$
declare g private.student_guests; m private.trial_matches; detail_reason text:=btrim(coalesce(p_reason,''));
begin
  perform private.check_lms_connection(p_token);
  if p_actor is null or char_length(detail_reason)>500 then return 'invalid'; end if;
  select guest.* into g from private.student_guests guest where application_id=p_id for update;
  if not found or g.joined_at is null or g.status<>'matching' or g.expires_at<=now() then return 'unavailable'; end if;
  -- Coordinate with consultation closure before locking the match.
  perform 1 from public.applications where id=p_id and not hidden and status in ('new','contacted') for share;
  if not found then return 'unavailable'; end if;
  select * into m from private.trial_matches where guest_id=g.id and closed_at is null for update;
  if m.id is distinct from p_expected then return 'changed'; end if;
  if p_intent='assign' then
    if p_tutor is null or p_name is null or char_length(btrim(p_name)) not between 1 and 100 then return 'invalid'; end if;
    if m.tutor_id=p_tutor then return 'changed'; end if;
    if m.id is not null and detail_reason='' then return 'reason_required'; end if;
    if m.id is not null then
      update private.trial_matches set closed_at=now(),guardian_shared_at=null where id=m.id;
      update private.trial_change_requests set outcome='approved',handled_at=now(),handled_by=p_actor,resolution=detail_reason
        where match_id=m.id and outcome='pending';
    end if;
    insert into private.trial_matches(guest_id,tutor_id,tutor_name,public_profile_id,assigned_by,assignment_note,change_closed_at)
      values(g.id,p_tutor,btrim(p_name),p_public_id,p_actor,detail_reason,m.change_closed_at);
    return 'saved';
  end if;
  if m.id is null then return 'unavailable'; end if;
  if detail_reason='' then return 'reason_required'; end if;
  if p_intent='decline' then
    update private.trial_change_requests set outcome='declined',handled_at=now(),handled_by=p_actor,resolution=detail_reason
      where match_id=m.id and outcome='pending';
    if not found then return 'changed'; end if;
    return 'saved';
  end if;
  if p_intent='guardian_share' and m.guardian_shared_at is null
    and exists(select 1 from public.applications where id=p_id and nullif(btrim(guardian_contact),'') is not null) then
    update private.trial_matches set guardian_shared_at=now() where id=m.id;
  elsif p_intent='guardian_revoke' and m.guardian_shared_at is not null then
    update private.trial_matches set guardian_shared_at=null where id=m.id;
  elsif p_intent='close_changes' and m.change_closed_at is null then
    update private.trial_matches set change_closed_at=now() where id=m.id;
    update private.trial_change_requests set outcome='closed',handled_at=now(),handled_by=p_actor,resolution=detail_reason
      where match_id=m.id and outcome='pending';
  else return 'unavailable'; end if;
  insert into private.trial_match_events(match_id,actor_id,kind,reason) values(m.id,p_actor,p_intent,detail_reason);
  return 'saved';
end $$;

revoke execute on function private.check_trial_tutor(text),private.end_trial_match(),private.trial_chat(uuid,bigint),
  private.store_trial_message(uuid,uuid,text,text) from public,anon,authenticated;
revoke execute on function public.guest_trial_view(text,text,uuid,bigint),public.guest_trial_write(text,text,uuid,text,uuid,text),
  public.tutor_trial_view(text,uuid,uuid,bigint),public.tutor_trial_send(text,uuid,uuid,uuid,text),public.lms_trial_overview(text,uuid[],uuid[]),
  public.lms_trial_manage(text,uuid,uuid,uuid,uuid,text,text,text,uuid) from public;
grant execute on function public.guest_trial_view(text,text,uuid,bigint),public.guest_trial_write(text,text,uuid,text,uuid,text),
  public.tutor_trial_view(text,uuid,uuid,bigint),public.tutor_trial_send(text,uuid,uuid,uuid,text),public.lms_trial_overview(text,uuid[],uuid[]),
  public.lms_trial_manage(text,uuid,uuid,uuid,uuid,text,text,text,uuid) to anon,authenticated;

commit;
